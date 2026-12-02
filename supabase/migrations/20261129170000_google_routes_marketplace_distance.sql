-- Use a server-generated Google Routes estimate for optional Marketplace distance pricing.
-- If no fresh route estimate exists, the existing zone-fee fallback remains in effect.
create table if not exists public.marketplace_route_estimates (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  origin_center_id uuid not null references public.sorting_centers(id) on delete cascade,
  origin_latitude numeric not null check (origin_latitude between -90 and 90),
  origin_longitude numeric not null check (origin_longitude between -180 and 180),
  destination_latitude numeric not null check (destination_latitude between -90 and 90),
  destination_longitude numeric not null check (destination_longitude between -180 and 180),
  distance_km numeric not null check (distance_km > 0),
  duration_seconds integer check (duration_seconds is null or duration_seconds > 0),
  created_at timestamptz not null default now()
);
create index if not exists marketplace_route_estimates_user_created_idx
  on public.marketplace_route_estimates(user_id, created_at desc);
alter table public.marketplace_route_estimates enable row level security;
revoke all on public.marketplace_route_estimates from anon, authenticated;
grant insert, select on public.marketplace_route_estimates to service_role;

create or replace function public.customer_marketplace_delivery_route_context(
  p_county text,p_sub_county text,p_location_link text
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_enabled boolean;
  v_match text[];
  v_lat numeric;
  v_lng numeric;
  v_center public.sorting_centers%rowtype;
begin
  if (select auth.uid()) is null then raise exception 'Sign in required'; end if;
  select s.enabled into v_enabled from public.marketplace_distance_pricing_settings s where s.id=1;
  if not coalesce(v_enabled,false) then
    return jsonb_build_object('enabled',false);
  end if;
  v_match:=regexp_match(coalesce(p_location_link,''),'(-?[0-9]{1,2}(\.[0-9]+)?)(,|%2[Cc])(-?[0-9]{1,3}(\.[0-9]+)?)');
  if v_match is null then return jsonb_build_object('enabled',true,'reason','destination_pin_required'); end if;
  v_lat:=v_match[1]::numeric; v_lng:=v_match[4]::numeric;
  if v_lat not between -90 and 90 or v_lng not between -180 and 180 then
    return jsonb_build_object('enabled',true,'reason','destination_pin_invalid');
  end if;
  select c.* into v_center
  from public.sorting_centers c
  where c.is_active and c.can_dispatch and c.latitude is not null and c.longitude is not null
    and lower(btrim(c.county))=lower(btrim(coalesce(p_county,'')))
    and (c.center_type='county' or lower(btrim(coalesce(c.sub_county,'')))=lower(btrim(coalesce(p_sub_county,''))))
  order by case when lower(btrim(coalesce(c.sub_county,'')))=lower(btrim(coalesce(p_sub_county,''))) and c.sub_county is not null then 0 else 1 end,
           case c.center_type when 'local_town' then 0 when 'sub_county' then 1 else 2 end
  limit 1;
  if not found then return jsonb_build_object('enabled',true,'reason','sorting_center_location_missing'); end if;
  return jsonb_build_object('enabled',true,'origin_center_id',v_center.id,
    'origin_latitude',v_center.latitude,'origin_longitude',v_center.longitude,
    'destination_latitude',v_lat,'destination_longitude',v_lng);
end
$function$;

create or replace function private.marketplace_distance_quote(
  p_county text,p_sub_county text,p_estate text,p_location_link text
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_settings public.marketplace_distance_pricing_settings%rowtype;
  v_center public.sorting_centers%rowtype;
  v_route public.marketplace_route_estimates%rowtype;
  v_match text[];
  v_lat numeric;
  v_lng numeric;
  v_fee numeric;
begin
  select * into v_settings from public.marketplace_distance_pricing_settings where id=1;
  if not found or not v_settings.enabled then
    return jsonb_build_object('applied',false,'enabled',coalesce(v_settings.enabled,false));
  end if;
  v_match:=regexp_match(coalesce(p_location_link,''),'(-?[0-9]{1,2}(\.[0-9]+)?)(,|%2[Cc])(-?[0-9]{1,3}(\.[0-9]+)?)');
  if v_match is null then return jsonb_build_object('applied',false,'enabled',true,'reason','destination_pin_required'); end if;
  v_lat:=v_match[1]::numeric; v_lng:=v_match[4]::numeric;
  if v_lat not between -90 and 90 or v_lng not between -180 and 180 then
    return jsonb_build_object('applied',false,'enabled',true,'reason','destination_pin_invalid');
  end if;
  select c.* into v_center
  from public.sorting_centers c
  where c.is_active and c.can_dispatch and c.latitude is not null and c.longitude is not null
    and lower(btrim(c.county))=lower(btrim(coalesce(p_county,'')))
    and (c.center_type='county' or lower(btrim(coalesce(c.sub_county,'')))=lower(btrim(coalesce(p_sub_county,''))))
  order by case when lower(btrim(coalesce(c.sub_county,'')))=lower(btrim(coalesce(p_sub_county,''))) and c.sub_county is not null then 0 else 1 end,
           case c.center_type when 'local_town' then 0 when 'sub_county' then 1 else 2 end
  limit 1;
  if not found then return jsonb_build_object('applied',false,'enabled',true,'reason','sorting_center_location_missing'); end if;
  select e.* into v_route
  from public.marketplace_route_estimates e
  where e.user_id=(select auth.uid())
    and e.origin_center_id=v_center.id
    and abs(e.origin_latitude-v_center.latitude)<=0.000001
    and abs(e.origin_longitude-v_center.longitude)<=0.000001
    and abs(e.destination_latitude-v_lat)<=0.000001
    and abs(e.destination_longitude-v_lng)<=0.000001
    and e.created_at>=now()-interval '1 hour'
  order by e.created_at desc limit 1;
  if not found then
    return jsonb_build_object('applied',false,'enabled',true,'reason','road_route_required');
  end if;
  v_fee:=round(v_settings.base_amount_kes+(v_route.distance_km*v_settings.per_km_amount_kes),0);
  return jsonb_build_object('applied',true,'enabled',true,'distance_km',v_route.distance_km,
    'route_duration_seconds',v_route.duration_seconds,'distance_source','google_routes_drive',
    'delivery_fee_kes',v_fee,'origin_center_id',v_center.id);
end
$function$;

create or replace function public.customer_marketplace_delivery_route_context(
  p_county text,p_sub_county text,p_estate text,p_location_link text
) returns jsonb language sql security definer set search_path to ''
as $function$
  select public.customer_marketplace_delivery_route_context(p_county,p_sub_county,p_location_link)
$function$;

revoke all on function public.customer_marketplace_delivery_route_context(text,text,text) from public,anon;
grant execute on function public.customer_marketplace_delivery_route_context(text,text,text) to authenticated;
revoke all on function public.customer_marketplace_delivery_route_context(text,text,text,text) from public,anon;
grant execute on function public.customer_marketplace_delivery_route_context(text,text,text,text) to authenticated;
