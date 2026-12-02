-- Persist authenticated Google Routes estimates for transport guidance snapshots.
-- Provider quotes and settlement amounts remain unchanged.
create table if not exists public.transport_route_estimates (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  origin_latitude numeric not null check (origin_latitude between -90 and 90),
  origin_longitude numeric not null check (origin_longitude between -180 and 180),
  destination_latitude numeric not null check (destination_latitude between -90 and 90),
  destination_longitude numeric not null check (destination_longitude between -180 and 180),
  distance_km numeric not null check (distance_km > 0),
  duration_seconds integer check (duration_seconds is null or duration_seconds > 0),
  created_at timestamptz not null default now()
);
create index if not exists transport_route_estimates_user_created_idx
  on public.transport_route_estimates(user_id, created_at desc);
alter table public.transport_route_estimates enable row level security;
revoke all on public.transport_route_estimates from anon, authenticated;
grant insert, select on public.transport_route_estimates to service_role;

alter table public.transport_requests
  add column if not exists distance_duration_seconds integer,
  add column if not exists distance_source text;

create or replace function private.set_transport_request_distance_guidance()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare
  v_type text;
  v_rate public.transport_distance_guidance_rates%rowtype;
  v_route public.transport_route_estimates%rowtype;
begin
  select e.* into v_route
  from public.transport_route_estimates e
  where e.user_id=new.customer_id
    and abs(e.origin_latitude-new.pickup_latitude)<=0.000001
    and abs(e.origin_longitude-new.pickup_longitude)<=0.000001
    and abs(e.destination_latitude-new.destination_latitude)<=0.000001
    and abs(e.destination_longitude-new.destination_longitude)<=0.000001
    and e.created_at>=now()-interval '1 hour'
  order by e.created_at desc limit 1;

  if found then
    new.distance_km:=v_route.distance_km;
    new.distance_duration_seconds:=v_route.duration_seconds;
    new.distance_source:='google_routes_drive';
  else
    new.distance_km:=public.leogo_distance_km(new.pickup_latitude,new.pickup_longitude,new.destination_latitude,new.destination_longitude);
    new.distance_duration_seconds:=null;
    new.distance_source:=case when new.distance_km is null then null else 'straight_line_fallback' end;
  end if;
  new.distance_base_amount_kes:=null;
  new.distance_per_km_amount_kes:=null;
  new.distance_guidance_amount_kes:=null;
  if new.distance_km is null then return new; end if;

  select v.vehicle_type into v_type from public.transport_provider_vehicles v where v.id=new.requested_vehicle_id;
  select r.* into v_rate from public.transport_distance_guidance_rates r
    where lower(r.vehicle_type)=lower(btrim(coalesce(v_type,''))) and r.is_active;
  if found then
    new.distance_base_amount_kes:=v_rate.base_amount_kes;
    new.distance_per_km_amount_kes:=v_rate.per_km_amount_kes;
    new.distance_guidance_amount_kes:=round(v_rate.base_amount_kes+new.distance_km*v_rate.per_km_amount_kes,0);
  end if;
  return new;
end
$function$;

drop trigger if exists transport_requests_distance_guidance_before_write on public.transport_requests;
create trigger transport_requests_distance_guidance_before_write
before insert or update of requested_vehicle_id,pickup_latitude,pickup_longitude,destination_latitude,destination_longitude
on public.transport_requests for each row execute function private.set_transport_request_distance_guidance();
