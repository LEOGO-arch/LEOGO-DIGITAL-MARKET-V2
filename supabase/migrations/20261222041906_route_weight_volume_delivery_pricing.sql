-- Route/weight/volume pricing is additive. Existing local pricing, payment methods,
-- seller settlement, stock reservations, subsidies and fulfilment stay authoritative.
-- No active routes means the existing delivery-price path remains in use.
create table public.product_delivery_packages (
 product_id uuid primary key references public.seller_products(id) on delete cascade,
 seller_id uuid not null references auth.users(id),
 county_code text not null references public.kenya_counties(code),
 sub_county_code text not null references public.kenya_subcounties(code),
 weight_min_kg numeric not null check(weight_min_kg > 0 and weight_min_kg <= 100000),
 weight_max_kg numeric not null check(weight_max_kg >= weight_min_kg and weight_max_kg <= 100000),
 length_cm numeric not null check(length_cm > 0 and length_cm <= 100000),
 width_cm numeric not null check(width_cm > 0 and width_cm <= 100000),
 height_cm numeric not null check(height_cm > 0 and height_cm <= 100000),
 volume_m3 numeric generated always as(length_cm*width_cm*height_cm/1000000::numeric) stored,
 updated_at timestamptz not null default now()
);
alter table public.product_delivery_packages enable row level security;
revoke all on public.product_delivery_packages from public,anon,authenticated;
grant select on public.product_delivery_packages to authenticated;
create policy product_package_owner_read on public.product_delivery_packages for select to authenticated
 using(seller_id=(select auth.uid()) or private.is_leogo_admin('delivery.manage'));

create table public.delivery_pricing_routes (
 id uuid primary key default gen_random_uuid(),
 origin_county_code text not null references public.kenya_counties(code),
 destination_county_code text not null references public.kenya_counties(code),
 is_active boolean not null default false,
 min_minutes integer not null check(min_minutes between 1 and 525600),
 max_minutes integer not null check(max_minutes between min_minutes and 525600),
 updated_by uuid references auth.users(id),
 updated_at timestamptz not null default now(),
 unique(origin_county_code,destination_county_code),
 check(origin_county_code<>destination_county_code)
);
create table public.delivery_pricing_bands (
 id uuid primary key default gen_random_uuid(),
 route_id uuid not null references public.delivery_pricing_routes(id) on delete cascade,
 basis text not null check(basis in ('weight','volume')),
 min_value numeric not null check(min_value>=0 and min_value<1000000000),
 max_value numeric not null check(max_value>min_value and max_value<=1000000000),
 charge_kes numeric not null check(charge_kes>=0 and charge_kes<=1000000000),
 unique(route_id,basis,min_value,max_value)
);
create index delivery_pricing_bands_route on public.delivery_pricing_bands(route_id,basis);
alter table public.delivery_pricing_routes enable row level security;
alter table public.delivery_pricing_bands enable row level security;
revoke all on public.delivery_pricing_routes,public.delivery_pricing_bands from public,anon,authenticated;

alter table public.marketplace_orders add column route_delivery_snapshot jsonb;
-- Existing fulfilment records continue linking to the original marketplace order.
-- Its frozen snapshot survives route changes and is shared by sorting/rider/pickup flows.
create function private.immutable_route_delivery_snapshot() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if old.route_delivery_snapshot is distinct from new.route_delivery_snapshot then
  raise exception 'Order delivery pricing snapshot is immutable';
 end if;
 return new;
end $$;
create trigger marketplace_order_route_snapshot_immutable before update of route_delivery_snapshot
 on public.marketplace_orders for each row execute function private.immutable_route_delivery_snapshot();
revoke all on function private.immutable_route_delivery_snapshot() from public,anon,authenticated;

create function public.seller_get_product_package(p_product_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.seller_products p where p.id=p_product_id and p.seller_id=auth.uid()) then
  raise exception 'Only the product seller may view its package profile';
 end if;
 select to_jsonb(d) into v from public.product_delivery_packages d where product_id=p_product_id;
 return v;
end $$;
revoke all on function public.seller_get_product_package(uuid) from public,anon;
grant execute on function public.seller_get_product_package(uuid) to authenticated;

create function private.save_product_delivery_package(p_product_id uuid,p_package jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=auth.uid();
begin
 if v_uid is null or not exists(select 1 from public.seller_products p where p.id=p_product_id and p.seller_id=v_uid) then
  raise exception 'Only the product seller may change its package profile';
 end if;
 if jsonb_typeof(p_package) is distinct from 'object' then raise exception 'Product weight, packaged dimensions and dispatch location are required'; end if;
 if not exists(select 1 from public.kenya_counties c join public.kenya_subcounties s on s.county_code=c.code
  where c.code=p_package->>'county_code' and s.code=p_package->>'sub_county_code' and c.is_active and s.is_active) then
  raise exception 'Choose an active dispatch county and its sub-county';
 end if;
 if exists(select 1 from unnest(array['weight_min_kg','weight_max_kg','length_cm','width_cm','height_cm']) k
  where coalesce(p_package->>k,'') !~ '^[0-9]+([.][0-9]+)?$') then raise exception 'Enter valid positive package weights and dimensions'; end if;
 insert into public.product_delivery_packages(product_id,seller_id,county_code,sub_county_code,weight_min_kg,weight_max_kg,length_cm,width_cm,height_cm)
 values(p_product_id,v_uid,p_package->>'county_code',p_package->>'sub_county_code',(p_package->>'weight_min_kg')::numeric,
  (p_package->>'weight_max_kg')::numeric,(p_package->>'length_cm')::numeric,(p_package->>'width_cm')::numeric,(p_package->>'height_cm')::numeric)
 on conflict(product_id) do update set county_code=excluded.county_code,sub_county_code=excluded.sub_county_code,
  weight_min_kg=excluded.weight_min_kg,weight_max_kg=excluded.weight_max_kg,length_cm=excluded.length_cm,
  width_cm=excluded.width_cm,height_cm=excluded.height_cm,updated_at=now();
end $$;
revoke all on function private.save_product_delivery_package(uuid,jsonb) from public,anon,authenticated;

-- Enforce new seller submissions atomically, without touching inventory updates,
-- old product records or the established approval/variant transaction.
do $patch$
declare v_def text; v_anchor text:='  return jsonb_build_object(';
begin
 select pg_get_functiondef('public.seller_save_product_with_variants(uuid,jsonb,jsonb)'::regprocedure) into v_def;
 if position(v_anchor in v_def)=0 or position('v_product_id' in v_def)=0 then raise exception 'Seller product save anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,'  perform private.save_product_delivery_package(v_product_id,p_product->''delivery_package'');'||chr(10)||v_anchor);
 execute v_def;
end $patch$;

create function public.admin_list_delivery_routes() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null or not (private.is_leogo_admin('settings.manage') or private.is_leogo_admin('delivery.manage')) then
  raise exception 'Delivery settings permission required';
 end if;
 return coalesce((select jsonb_agg(to_jsonb(r)||jsonb_build_object('origin_county',o.name,'destination_county',d.name,
  'bands',coalesce((select jsonb_agg(to_jsonb(b) order by b.basis,b.min_value) from public.delivery_pricing_bands b where b.route_id=r.id),'[]'::jsonb))
  order by o.name,d.name) from public.delivery_pricing_routes r
  join public.kenya_counties o on o.code=r.origin_county_code join public.kenya_counties d on d.code=r.destination_county_code),'[]'::jsonb);
end $$;
revoke all on function public.admin_list_delivery_routes() from public,anon;
grant execute on function public.admin_list_delivery_routes() to authenticated;

create function public.admin_save_delivery_route(p_route jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_before jsonb; v_after jsonb; v_band jsonb; v_active boolean;
begin
 if auth.uid() is null or not (private.is_leogo_admin('settings.manage') or private.is_leogo_admin('delivery.manage')) then
  raise exception 'Delivery settings permission required';
 end if;
 if jsonb_typeof(p_route) is distinct from 'object' or jsonb_typeof(p_route->'bands') is distinct from 'array'
  or jsonb_array_length(p_route->'bands') not between 2 and 200 then raise exception 'Supply weight and volume pricing bands'; end if;
 if not exists(select 1 from public.kenya_counties where code=p_route->>'origin_county_code' and is_active)
  or not exists(select 1 from public.kenya_counties where code=p_route->>'destination_county_code' and is_active) then
  raise exception 'Choose active origin and destination counties'; end if;
 if exists(select 1 from jsonb_array_elements(p_route->'bands') b where b->>'basis' not in ('weight','volume')
  or coalesce(b->>'basis','')='' or coalesce(b->>'min_value','') !~ '^[0-9]+([.][0-9]+)?$'
  or coalesce(b->>'max_value','') !~ '^[0-9]+([.][0-9]+)?$'
  or coalesce(b->>'charge_kes','') !~ '^[0-9]+([.][0-9]+)?$') then raise exception 'Invalid route pricing band'; end if;
 if not exists(select 1 from jsonb_array_elements(p_route->'bands') b where b->>'basis'='weight' and (b->>'min_value')::numeric=0)
  or not exists(select 1 from jsonb_array_elements(p_route->'bands') b where b->>'basis'='volume' and (b->>'min_value')::numeric=0) then
  raise exception 'Weight and volume bands must each start at zero'; end if;
 -- Bands use (minimum, maximum], except zero is included in the first band.
 -- Adjacent boundaries are unambiguous; gaps and overlap are rejected.
 if exists(select 1 from (select b->>'basis' basis,(b->>'min_value')::numeric lo,
   lag((b->>'max_value')::numeric) over(partition by b->>'basis' order by (b->>'min_value')::numeric) prev
   from jsonb_array_elements(p_route->'bands') b) x where prev is not null and lo<>prev) then
  raise exception 'Pricing bands must be contiguous without overlaps'; end if;
 v_id:=nullif(p_route->>'id','')::uuid;
 if v_id is not null then
  select to_jsonb(r)||jsonb_build_object('bands',(select jsonb_agg(to_jsonb(b)) from public.delivery_pricing_bands b where b.route_id=r.id))
   into v_before from public.delivery_pricing_routes r where r.id=v_id for update;
  if not found then raise exception 'Delivery route not found'; end if;
 end if;
 v_active:=coalesce((p_route->>'is_active')::boolean,false);
 insert into public.delivery_pricing_routes(id,origin_county_code,destination_county_code,is_active,min_minutes,max_minutes,updated_by)
 values(coalesce(v_id,gen_random_uuid()),p_route->>'origin_county_code',p_route->>'destination_county_code',v_active,
  (p_route->>'min_minutes')::integer,(p_route->>'max_minutes')::integer,auth.uid())
 on conflict(id) do update set origin_county_code=excluded.origin_county_code,destination_county_code=excluded.destination_county_code,
  is_active=excluded.is_active,min_minutes=excluded.min_minutes,max_minutes=excluded.max_minutes,updated_by=auth.uid(),updated_at=now()
 returning id into v_id;
 delete from public.delivery_pricing_bands where route_id=v_id;
 for v_band in select * from jsonb_array_elements(p_route->'bands') loop
  insert into public.delivery_pricing_bands(route_id,basis,min_value,max_value,charge_kes)
  values(v_id,v_band->>'basis',(v_band->>'min_value')::numeric,(v_band->>'max_value')::numeric,(v_band->>'charge_kes')::numeric);
 end loop;
 select to_jsonb(r)||jsonb_build_object('bands',(select jsonb_agg(to_jsonb(b) order by b.basis,b.min_value) from public.delivery_pricing_bands b where b.route_id=r.id))
  into v_after from public.delivery_pricing_routes r where r.id=v_id;
 perform private.write_admin_audit('delivery.route.saved','delivery_pricing_route',v_id::text,v_before,v_after,'{}'::jsonb);
 return v_after;
end $$;
revoke all on function public.admin_save_delivery_route(jsonb) from public,anon;
grant execute on function public.admin_save_delivery_route(jsonb) to authenticated;

-- Private shared engine: weights use the upper end of the seller's range;
-- volume is packaged centimetres converted to m³. Cart quantities aggregate by
-- origin county before band selection; the higher applicable charge always wins.
create function private.route_delivery_quote(p_items jsonb,p_county text,p_delivery_zone text,p_pickup_station_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_destination text; v_destination_name text; v_has_local boolean:=false; v_group record;
 v_weight numeric; v_volume numeric; v_weight_fee numeric; v_volume_fee numeric; v_fee numeric:=0;
 v_min integer:=0; v_max integer:=0; v_route public.delivery_pricing_routes%rowtype;
 v_routes jsonb:='[]'::jsonb; v_dispatch jsonb:='[]'::jsonb; v_local_fee numeric:=0; v_local_minutes integer:=0;
begin
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 100 then raise exception 'Choose a valid cart'; end if;
 if p_delivery_zone is null or p_delivery_zone not in ('cbd','estate','outside','pickup') then raise exception 'Choose delivery zone'; end if;
 if exists(select 1 from jsonb_array_elements(p_items) x where coalesce(x->>'quantity','') !~ '^[0-9]+([.][0-9]+)?$'
   or (x->>'quantity')::numeric<=0 or (x->>'quantity')::numeric>1000000) then raise exception 'Invalid item quantity'; end if;
 if p_delivery_zone='pickup' then
  select county into v_destination_name from public.pickup_stations where id=p_pickup_station_id and is_active;
  if not found then raise exception 'Pickup station unavailable'; end if;
 else v_destination_name:=nullif(btrim(p_county),''); end if;
 select code,name into v_destination,v_destination_name from public.kenya_counties
  where (lower(btrim(name))=lower(btrim(v_destination_name)) or code=v_destination_name) and is_active;
 if v_destination is null then
  return jsonb_build_object('applies',false,'reason','delivery_location_required');
 end if;
 if not exists(select 1 from public.delivery_pricing_routes where is_active) then
  return jsonb_build_object('applies',false,'reason','route_pricing_not_configured');
 end if;
 if exists(select 1 from jsonb_array_elements(p_items) x left join public.seller_products p on p.id=(x->>'product_id')::uuid
  left join public.seller_accounts s on s.user_id=p.seller_id
  where p.id is null or s.user_id is null or p.product_approval_status is distinct from 'approved' or p.listing_status is distinct from 'active' or s.application_status is distinct from 'approved') then
  raise exception 'Product is unavailable'; end if;
 for v_group in
  select coalesce(d.county_code,s.county_code,c.code) origin_code,
   bool_and(d.product_id is not null) packages_complete,
   sum(d.weight_max_kg*(x->>'quantity')::numeric) weight_kg,
   sum(d.volume_m3*(x->>'quantity')::numeric) volume_m3
  from jsonb_array_elements(p_items) x
  join public.seller_products p on p.id=(x->>'product_id')::uuid
  join public.seller_accounts s on s.user_id=p.seller_id
  left join public.product_delivery_packages d on d.product_id=p.id
  left join public.kenya_counties c on lower(btrim(c.name))=lower(btrim(s.county))
  group by coalesce(d.county_code,s.county_code,c.code)
 loop
  if v_group.origin_code is null then raise exception 'Seller dispatch location needs updating before delivery can be priced'; end if;
  v_dispatch:=v_dispatch||jsonb_build_array((select name from public.kenya_counties where code=v_group.origin_code));
  if v_group.origin_code=v_destination then v_has_local:=true;continue;end if;
  if not v_group.packages_complete then raise exception 'Seller must add package weight and dimensions before inter-county delivery'; end if;
  select * into v_route from public.delivery_pricing_routes where origin_county_code=v_group.origin_code and destination_county_code=v_destination and is_active;
  if not found then raise exception 'Delivery route is not yet available for this dispatch county and destination'; end if;
  v_weight:=v_group.weight_kg;v_volume:=v_group.volume_m3;
  select charge_kes into v_weight_fee from public.delivery_pricing_bands where route_id=v_route.id and basis='weight'
   and (v_weight>min_value or min_value=0) and v_weight<=max_value;
  select charge_kes into v_volume_fee from public.delivery_pricing_bands where route_id=v_route.id and basis='volume'
   and (v_volume>min_value or min_value=0) and v_volume<=max_value;
  if v_weight_fee is null or v_volume_fee is null then raise exception 'Parcel exceeds configured route bands; contact LEOGO for a delivery quote'; end if;
  v_fee:=v_fee+greatest(v_weight_fee,v_volume_fee);
  v_min:=greatest(v_min,v_route.min_minutes);v_max:=greatest(v_max,v_route.max_minutes);
  v_routes:=v_routes||jsonb_build_array(jsonb_build_object('route_id',v_route.id,'origin_county_code',v_group.origin_code,
   'origin_county',(select name from public.kenya_counties where code=v_group.origin_code),'destination_county',v_destination_name,
   'weight_kg',v_weight,'volume_m3',v_volume,'weight_charge_kes',v_weight_fee,'volume_charge_kes',v_volume_fee,
   'charge_kes',greatest(v_weight_fee,v_volume_fee),'pricing_basis',case when v_weight_fee>=v_volume_fee then 'weight' else 'volume' end,
   'min_minutes',v_route.min_minutes,'max_minutes',v_route.max_minutes));
 end loop;
 if jsonb_array_length(v_routes)=0 then return jsonb_build_object('applies',false,'reason','local_delivery','dispatch_counties',v_dispatch); end if;
 if v_has_local then
  if p_delivery_zone='pickup' then select shipping_fee_kes into v_local_fee from public.pickup_stations where id=p_pickup_station_id;
  else v_local_fee:=private.delivery_fee_for_zone(p_delivery_zone);end if;
  v_local_minutes:=coalesce((public.public_delivery_eta_settings()->>p_delivery_zone)::integer,0);
  select greatest(v_local_minutes,coalesce(max(t.local_minutes),0)) into v_local_minutes
  from jsonb_array_elements(p_items) x join public.seller_products p on p.id=(x->>'product_id')::uuid
  join public.seller_accounts a on a.user_id=p.seller_id
  left join public.product_delivery_packages d on d.product_id=p.id
  left join public.product_delivery_durations t on t.product_id=p.id
  where coalesce(d.county_code,a.county_code,(select code from public.kenya_counties where lower(btrim(name))=lower(btrim(a.county))))=v_destination;
  v_min:=greatest(v_min,v_local_minutes);v_max:=greatest(v_max,v_local_minutes);
 end if;
 return jsonb_build_object('applies',true,'delivery_fee_kes',round(v_fee+coalesce(v_local_fee,0),2),
  'has_local',v_has_local,'local_component_kes',coalesce(v_local_fee,0),'min_minutes',v_min,'max_minutes',v_max,'dispatch_counties',v_dispatch,'routes',v_routes,
  'expected_arrival_from',now()+make_interval(mins=>v_min),'expected_arrival_to',now()+make_interval(mins=>v_max));
end $$;
revoke all on function private.route_delivery_quote(jsonb,text,text,uuid) from public,anon,authenticated;

create function public.public_route_delivery_quote(p_items jsonb,p_county text,p_delivery_zone text,p_pickup_station_id uuid default null)
returns jsonb language sql stable security definer set search_path='' as $$
 select private.route_delivery_quote(p_items,p_county,p_delivery_zone,p_pickup_station_id);
$$;
revoke all on function public.public_route_delivery_quote(jsonb,text,text,uuid) from public;
grant execute on function public.public_route_delivery_quote(jsonb,text,text,uuid) to anon,authenticated;

-- Preserve the current installed transaction, rather than replace stock/payment
-- logic with a copied historical version. Refuse deployment if anchors changed.
do $patch$
declare v_def text; v_anchor text;
begin
 select pg_get_functiondef('public.customer_create_marketplace_order(jsonb,text,text,text,text,text,text,text,text,uuid,text,text)'::regprocedure) into v_def;
 v_anchor:='  v_delivery_campaign_id:=private.reserve_leogo_delivery_subsidy(';
 if position(v_anchor in v_def)=0 then raise exception 'Authoritative checkout subsidy anchor changed'; end if;
 v_def:=replace(v_def,'  v_distance_quote jsonb:=''{}''::jsonb;','  v_route_quote jsonb:=''{}''::jsonb;'||chr(10)||'  v_distance_quote jsonb:=''{}''::jsonb;');
 if position('v_route_quote jsonb' in v_def)=0 then raise exception 'Authoritative checkout declaration anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,
  '  v_route_quote:=private.route_delivery_quote(p_items,p_county,p_delivery_zone,p_pickup_station_id);'||chr(10)||
  '  if exists(select 1 from public.delivery_pricing_routes where is_active) and v_route_quote->>''reason''=''delivery_location_required'' then raise exception ''Choose a valid delivery county''; end if;'||chr(10)||
  '  if coalesce((v_route_quote->>''applies'')::boolean,false) then'||chr(10)||
  '    if coalesce((v_route_quote->>''has_local'')::boolean,false) then'||chr(10)||
  '      v_route_quote:=v_route_quote||jsonb_build_object(''delivery_fee_kes'',(v_route_quote->>''delivery_fee_kes'')::numeric-(v_route_quote->>''local_component_kes'')::numeric+v_delivery,''local_component_kes'',v_delivery);'||chr(10)||
  '    end if;'||chr(10)||
  '    v_delivery:=(v_route_quote->>''delivery_fee_kes'')::numeric;'||chr(10)||
  '    v_distance_pricing_applied:=false; v_distance_km:=null; v_distance_fee_snapshot:=null; v_distance_origin_center:=null;'||chr(10)||
  '  end if;'||chr(10)||v_anchor);
 v_anchor:='    delivery_distance_km,distance_fee_snapshot_kes,distance_pricing_applied,distance_origin_center_id';
 if position(v_anchor in v_def)=0 then raise exception 'Order snapshot column anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,v_anchor||',route_delivery_snapshot');
 v_anchor:='    v_distance_km,v_distance_fee_snapshot,v_distance_pricing_applied,v_distance_origin_center';
 if position(v_anchor in v_def)=0 then raise exception 'Order snapshot value anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,v_anchor||',case when coalesce((v_route_quote->>''applies'')::boolean,false) then v_route_quote else null end');
 v_def:=replace(v_def,'''grand_total_kes'',v_total,','''route_delivery'',case when coalesce((v_route_quote->>''applies'')::boolean,false) then v_route_quote else null end,'||chr(10)||'    ''grand_total_kes'',v_total,');
 execute v_def;
end $patch$;

-- Read-only checkout quote receives the exact same server-side delivery engine,
-- before checking existing subsidies; pickup service percentages stay unchanged.
do $patch$
declare v_def text;v_anchor text;
begin
 select pg_get_functiondef('public.customer_market_day_checkout_quote(jsonb,text,text,text,text,uuid)'::regprocedure) into v_def;
 v_anchor:='  v_delivery numeric:=0;';
 if position(v_anchor in v_def)=0 then raise exception 'Checkout quote declaration anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,'  v_route_quote jsonb;'||chr(10)||v_anchor);
 v_anchor:='  if p_delivery_zone=''pickup'' then';
 if position(v_anchor in v_def)=0 then raise exception 'Checkout quote delivery anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,'  v_route_quote:=private.route_delivery_quote(p_items,p_county,p_delivery_zone,p_pickup_station_id);'||chr(10)||'  if exists(select 1 from public.delivery_pricing_routes where is_active) and v_route_quote->>''reason''=''delivery_location_required'' then raise exception ''Choose a valid delivery county''; end if;'||chr(10)||v_anchor);
 v_anchor:='    if not found then raise exception ''Pickup station unavailable''; end if;';
 if position(v_anchor in v_def)=0 then raise exception 'Checkout quote pickup anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,v_anchor||chr(10)||'    if coalesce((v_route_quote->>''applies'')::boolean,false) then v_delivery:=(v_route_quote->>''delivery_fee_kes'')::numeric; end if;');
 v_anchor:='    v_delivery:=private.delivery_fee_for_zone(p_delivery_zone);';
 if position(v_anchor in v_def)=0 then raise exception 'Checkout quote fee anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,v_anchor||chr(10)||'    if coalesce((v_route_quote->>''applies'')::boolean,false) then v_delivery:=(v_route_quote->>''delivery_fee_kes'')::numeric; end if;');
 v_def:=replace(v_def,'''leogo_delivery_subsidy_kes'',v_subsidy,','''route_delivery'',case when coalesce((v_route_quote->>''applies'')::boolean,false) then v_route_quote else null end,'||chr(10)||'    ''leogo_delivery_subsidy_kes'',v_subsidy,');
 execute v_def;
end $patch$;

-- Optional pin-aware overload keeps all existing six-argument integrations intact.
-- Its local component uses the same distance quote as authoritative checkout.
do $patch$
declare v_def text; v_anchor text;
begin
 select pg_get_functiondef('public.customer_market_day_checkout_quote(jsonb,text,text,text,text,uuid)'::regprocedure) into v_def;
 v_def:=regexp_replace(v_def,'CREATE OR REPLACE FUNCTION public.customer_market_day_checkout_quote\([^)]*\)',
  'CREATE OR REPLACE FUNCTION public.customer_market_day_checkout_quote(p_items jsonb,p_delivery_zone text,p_county text,p_sub_county text,p_estate text,p_pickup_station_id uuid,p_location_link text)');
 v_def:=replace(v_def,'  v_route_quote jsonb;','  v_distance_quote jsonb;'||chr(10)||'  v_route_quote jsonb;');
 v_anchor:='    v_delivery:=private.delivery_fee_for_zone(p_delivery_zone);';
 if position(v_anchor in v_def)=0 then raise exception 'Pin-aware quote fee anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,v_anchor||chr(10)||
  '    v_distance_quote:=private.marketplace_distance_quote(p_county,p_sub_county,p_estate,p_location_link);'||chr(10)||
  '    if coalesce((v_distance_quote->>''applied'')::boolean,false) then v_delivery:=(v_distance_quote->>''delivery_fee_kes'')::numeric; end if;'||chr(10)||
  '    if coalesce((v_route_quote->>''applies'')::boolean,false) and coalesce((v_route_quote->>''has_local'')::boolean,false) then'||chr(10)||
  '      v_route_quote:=v_route_quote||jsonb_build_object(''delivery_fee_kes'',(v_route_quote->>''delivery_fee_kes'')::numeric-(v_route_quote->>''local_component_kes'')::numeric+v_delivery,''local_component_kes'',v_delivery);'||chr(10)||
  '    end if;');
 execute v_def;
end $patch$;
revoke all on function public.customer_market_day_checkout_quote(jsonb,text,text,text,text,uuid,text) from public,anon;
grant execute on function public.customer_market_day_checkout_quote(jsonb,text,text,text,text,uuid,text) to authenticated;

-- Frozen package-level facts support dispatch/sorting without repricing history.
-- Physical measured weight may still be recorded by the existing sorting flow.
create function private.route_package_snapshot(p_items jsonb) returns jsonb
language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('product_id',d.product_id,'seller_id',d.seller_id,
  'county_code',d.county_code,'sub_county_code',d.sub_county_code,
  'quantity',(x->>'quantity')::numeric,'weight_min_kg',d.weight_min_kg,'weight_max_kg',d.weight_max_kg,
  'length_cm',d.length_cm,'width_cm',d.width_cm,'height_cm',d.height_cm,'volume_m3',d.volume_m3)),'[]'::jsonb)
 from jsonb_array_elements(p_items) x join public.product_delivery_packages d on d.product_id=(x->>'product_id')::uuid;
$$;
revoke all on function private.route_package_snapshot(jsonb) from public,anon,authenticated;
do $patch$
declare v_def text; v_anchor text:='  v_delivery_campaign_id:=private.reserve_leogo_delivery_subsidy(';
begin
 select pg_get_functiondef('public.customer_create_marketplace_order(jsonb,text,text,text,text,text,text,text,text,uuid,text,text)'::regprocedure) into v_def;
 if position(v_anchor in v_def)=0 then raise exception 'Order package snapshot anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,
  '  if coalesce((v_route_quote->>''applies'')::boolean,false) then v_route_quote:=v_route_quote||jsonb_build_object(''packages'',private.route_package_snapshot(p_items)); end if;'||chr(10)||v_anchor);
 execute v_def;
end $patch$;

alter table public.sorting_parcels add column route_delivery_snapshot jsonb,
 add column declared_package_volume_m3 numeric,
 add column declared_package_weight_kg numeric;
create function private.sorting_parcel_route_pricing_snapshot() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_snapshot jsonb;v_seller uuid;
begin
 select o.route_delivery_snapshot,so.seller_id into v_snapshot,v_seller
 from public.marketplace_orders o join public.marketplace_seller_orders so on so.order_id=o.id
 where o.id=new.order_id and so.id=new.seller_order_id;
 new.route_delivery_snapshot:=v_snapshot;
 select sum((p->>'volume_m3')::numeric*(p->>'quantity')::numeric),sum((p->>'weight_max_kg')::numeric*(p->>'quantity')::numeric) into new.declared_package_volume_m3,new.declared_package_weight_kg
 from jsonb_array_elements(coalesce(v_snapshot->'packages','[]'::jsonb)) p where (p->>'seller_id')::uuid=v_seller;
 return new;
end $$;
create trigger sorting_parcel_capture_route_pricing before insert on public.sorting_parcels
 for each row execute function private.sorting_parcel_route_pricing_snapshot();
revoke all on function private.sorting_parcel_route_pricing_snapshot() from public,anon,authenticated;

create function public.order_delivery_pricing_snapshot(p_order_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_order public.marketplace_orders%rowtype;v_uid uuid:=auth.uid();
begin
 if v_uid is null then raise exception 'Sign in required'; end if;
 select * into v_order from public.marketplace_orders where id=p_order_id;
 if not found then raise exception 'Order not found'; end if;
 if not (v_order.customer_id=v_uid
  or private.is_leogo_admin('orders.read') or private.is_leogo_admin('delivery.manage')
  or exists(select 1 from public.marketplace_seller_orders where order_id=p_order_id and seller_id=v_uid)
  or exists(select 1 from public.marketplace_delivery_jobs d join public.leogo_staff s on s.user_id=d.rider_id
    where d.order_id=p_order_id and d.rider_id=v_uid and s.status='active' and s.staff_role='rider')
  or exists(select 1 from public.sorting_parcels p where p.order_id=p_order_id
    and (private.sorting_center_has_access(p.current_center_id,'read') or private.sorting_center_has_access(p.origin_center_id,'read')))
  or exists(select 1 from public.pickup_station_partner_accounts a where a.user_id=v_uid and a.status='active'
    and a.pickup_station_id=v_order.pickup_station_id)) then raise exception 'Order access required'; end if;
 return v_order.route_delivery_snapshot;
end $$;
revoke all on function public.order_delivery_pricing_snapshot(uuid) from public,anon;
grant execute on function public.order_delivery_pricing_snapshot(uuid) to authenticated;

-- A seller cannot bypass the atomic RPC using a direct REST insert/update.
-- Deferred validation sees the package saved later in the same RPC transaction.
-- Stock-only changes from checkout and existing Admin operations remain intact.
create function private.require_seller_product_package() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is distinct from new.seller_id then return null; end if;
 if tg_op='UPDATE' and (new.product_name,new.price_kes,new.product_details,new.main_image_path,new.has_variants)
  is not distinct from (old.product_name,old.price_kes,old.product_details,old.main_image_path,old.has_variants) then return null; end if;
 if exists(select 1 from public.seller_products where id=new.id)
  and not exists(select 1 from public.product_delivery_packages where product_id=new.id and seller_id=new.seller_id) then
  raise exception 'Product weight, packaged dimensions and dispatch location are required';
 end if;
 return null;
end $$;
create constraint trigger seller_product_package_required after insert or update on public.seller_products
 deferrable initially deferred for each row execute function private.require_seller_product_package();
revoke all on function private.require_seller_product_package() from public,anon,authenticated;
