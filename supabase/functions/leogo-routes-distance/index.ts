const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
};

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: corsHeaders });

type Point = { latitude: number; longitude: number };

function validPoint(value: unknown): value is Point {
  if (!value || typeof value !== "object") return false;
  const point = value as Record<string, unknown>;
  return typeof point.latitude === "number" && Number.isFinite(point.latitude) &&
    point.latitude >= -90 && point.latitude <= 90 &&
    typeof point.longitude === "number" && Number.isFinite(point.longitude) &&
    point.longitude >= -180 && point.longitude <= 180;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
  if (request.method !== "POST") return json(405, { error: "POST required" });

  const authorization = request.headers.get("Authorization");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!authorization || !supabaseUrl || !anonKey) {
    return json(401, { error: "Sign in to calculate a route" });
  }

  let user: { id?: string };
  try {
    const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
      headers: { apikey: anonKey, Authorization: authorization },
    });
    if (!userResponse.ok) return json(401, { error: "Sign in to calculate a route" });
    user = await userResponse.json();
    if (!user.id) return json(401, { error: "Sign in to calculate a route" });
  } catch {
    return json(503, { error: "Sign-in verification is temporarily unavailable" });
  }

  const apiKey = Deno.env.get("GOOGLE_MAPS_ROUTES_API_KEY");
  if (!apiKey) return json(503, { error: "Road route service is not configured" });

  let body: Record<string, unknown>;
  try {
    const raw = await request.text();
    if (raw.length > 4096) return json(413, { error: "Route request is too large" });
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return json(400, { error: "Invalid route request" });
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return json(400, { error: "Invalid route request" });
  }

  const kind = body.kind === "marketplace" ? "marketplace" : body.kind === "transport" ? "transport" : "";
  if (!kind) return json(400, { error: "Choose a supported route type" });

  let origin: Point;
  let destination: Point;
  let routeContext: Record<string, unknown> | null = null;
  if (kind === "marketplace") {
    const county = typeof body.county === "string" ? body.county.slice(0, 100) : "";
    const subCounty = typeof body.sub_county === "string" ? body.sub_county.slice(0, 100) : "";
    const estate = typeof body.estate === "string" ? body.estate.slice(0, 100) : "";
    const locationLink = typeof body.location_link === "string" ? body.location_link.slice(0, 1000) : "";
    try {
      const contextResponse = await fetch(`${supabaseUrl}/rest/v1/rpc/customer_marketplace_delivery_route_context`, {
        method: "POST",
        headers: { apikey: anonKey, Authorization: authorization, "Content-Type": "application/json" },
        body: JSON.stringify({
          p_county: county,
          p_sub_county: subCounty,
          p_estate: estate,
          p_location_link: locationLink,
        }),
      });
      if (!contextResponse.ok) return json(422, { error: "A matching pinned sorting center route is unavailable" });
      routeContext = await contextResponse.json();
      if (!routeContext?.enabled || !routeContext.origin_center_id) {
        return json(409, { error: "Marketplace distance pricing is not enabled for this route" });
      }
      origin = { latitude: Number(routeContext.origin_latitude), longitude: Number(routeContext.origin_longitude) };
      destination = { latitude: Number(routeContext.destination_latitude), longitude: Number(routeContext.destination_longitude) };
      if (!validPoint(origin) || !validPoint(destination)) {
        return json(422, { error: "Pin a valid delivery destination and configure the sorting center coordinates" });
      }
    } catch {
      return json(503, { error: "Route context is temporarily unavailable" });
    }
  } else {
    origin = body.origin as Point;
    destination = body.destination as Point;
    if (!validPoint(origin) || !validPoint(destination)) {
      return json(400, { error: "Pin valid origin and destination coordinates" });
    }
  }
  if (origin.latitude === destination.latitude && origin.longitude === destination.longitude) {
    return json(400, { error: "Origin and destination must be different" });
  }

  try {
    const routeResponse = await fetch("https://routes.googleapis.com/directions/v2:computeRoutes", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask": "routes.distanceMeters,routes.duration",
      },
      body: JSON.stringify({
        origin: { location: { latLng: { latitude: origin.latitude, longitude: origin.longitude } } },
        destination: { location: { latLng: { latitude: destination.latitude, longitude: destination.longitude } } },
        travelMode: "DRIVE",
        routingPreference: "TRAFFIC_UNAWARE",
        computeAlternativeRoutes: false,
        languageCode: "en",
        units: "METRIC",
      }),
    });

    if (!routeResponse.ok) {
      console.error("Google Routes request failed:", routeResponse.status);
      return json(502, { error: "Road route could not be calculated" });
    }
    const result = await routeResponse.json();
    const route = Array.isArray(result?.routes) ? result.routes[0] : null;
    const distanceMeters = Number(route?.distanceMeters);
    const durationMatch = typeof route?.duration === "string" ? route.duration.match(/^(\d+(?:\.\d+)?)s$/) : null;
    if (!Number.isFinite(distanceMeters) || distanceMeters <= 0) {
      return json(404, { error: "No driving route was found for these pins" });
    }
    const distanceKm = Math.round((distanceMeters / 1000) * 10) / 10;
    const durationSeconds = durationMatch ? Math.round(Number(durationMatch[1])) : null;

    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!serviceRoleKey) return json(503, { error: "Secure route storage is not configured" });
    const storagePath = kind === "marketplace" ? "marketplace_route_estimates" : "transport_route_estimates";
    const routeRecord: Record<string, unknown> = {
      user_id: user.id,
      origin_latitude: origin.latitude,
      origin_longitude: origin.longitude,
      destination_latitude: destination.latitude,
      destination_longitude: destination.longitude,
      distance_km: distanceKm,
      duration_seconds: durationSeconds,
    };
    if (kind === "marketplace" && routeContext) routeRecord.origin_center_id = routeContext.origin_center_id;
    const saveResponse = await fetch(`${supabaseUrl}/rest/v1/${storagePath}`, {
      method: "POST",
      headers: {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
        "Content-Type": "application/json",
        Prefer: "return=minimal",
      },
      body: JSON.stringify(routeRecord),
    });
    if (!saveResponse.ok) {
      console.error("Could not save verified route estimate:", saveResponse.status);
      return json(502, { error: "Secure route quote could not be saved" });
    }

    return json(200, { distance_km: distanceKm, duration_seconds: durationSeconds, distance_source: "google_routes_drive" });
  } catch {
    return json(502, { error: "Road route service is temporarily unavailable" });
  }
});
