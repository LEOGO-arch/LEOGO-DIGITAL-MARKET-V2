-- Additive pinned-distance pricing for Marketplace orders and transport quote guidance.
-- Marketplace distance pricing defaults OFF. When off, the existing zone-fee path remains unchanged.
alter table public.sorting_centers
  add column if not exists latitude numeric,
  add column if not exists longitude numeric;
alter table public.sorting_centers drop constraint if exists sorting_centers_latitude_range;
alter table public.sorting_centers add constraint sorting_centers_latitude_range check (latitude is null or latitude between -90 and 90);
alter table public.sorting_centers drop constraint if exists sorting_centers_longitude_range;
alter table public.sorting_centers add constraint sorting_centers_longitude_range check (longitude is null or longitude between -180 and 180);

alter table public.marketplace_orders
  add column if not exists delivery_distance_km numeric,
  add column if not exists distance_fee_snapshot_kes numeric,
  add column if not exists distance_pricing_applied boolean not null default false,
  add column if not exists distance_origin_center_id uuid references public.sorting_centers(id) on delete set null;

create table if not exists public.marketplace_distance_pricing_settings (
  id integer primary key check (id=1),
  enabled boolean not null default false,
  base_amount_kes numeric not null default 0 check (base_amount_kes>=0),
  per_km_amount_kes numeric not null default 0 check (per_km_amount_kes>=0),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.marketplace_distance_pricing_settings(id,enabled,base_amount_kes,per_km_amount_kes)
values(1,false,0,0) on conflict(id) do nothing;
alter table public.marketplace_distance_pricing_settings enable row level security;
revoke all on public.marketplace_distance_pricing_settings from anon,authenticated;

create table if not exists public.transport_distance_guidance_rates (
  vehicle_type text primary key check (char_length(btrim(vehicle_type)) between 2 and 80),
  base_amount_kes numeric not null default 0 check (base_amount_kes>=0),
  per_km_amount_kes numeric not null default 0 check (per_km_amount_kes>=0),
  is_active boolean not null default true,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.transport_distance_guidance_rates enable row level security;
revoke all on public.transport_distance_guidance_rates from anon,authenticated;

alter table public.transport_requests
  add column if not exists distance_km numeric,
  add column if not exists distance_base_amount_kes numeric,
  add column if not exists distance_per_km_amount_kes numeric,
  add column if not exists distance_guidance_amount_kes numeric;

create or replace function public.leogo_distance_km(
  p_lat_a numeric,p_lng_a numeric,p_lat_b numeric,p_lng_b numeric
) returns numeric language sql immutable security invoker set search_path to ''
as $function$
  select case
    when p_lat_a is null or p_lng_a is null or p_lat_b is null or p_lng_b is null then null
    when p_lat_a not between -90 and 90 or p_lat_b not between -90 and 90
      or p_lng_a not between -180 and 180 or p_lng_b not between -180 and 180 then null
    else round((
      6371.0088 * 2 * asin(sqrt(least(1::double precision,greatest(0::double precision,
        power(sin(radians((p_lat_b-p_lat_a)::double precision)/2),2)
        + cos(radians(p_lat_a::double precision))*cos(radians(p_lat_b::double precision))
        * power(sin(radians((p_lng_b-p_lng_a)::double precision)/2),2)
      ))))
    )::numeric,1)
  end
$function$;

create or replace function private.marketplace_distance_quote(
  p_county text,p_sub_county text,p_estate text,p_location_link text
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_settings public.marketplace_distance_pricing_settings%rowtype;
  v_center public.sorting_centers%rowtype;
  v_match text[];
  v_lat numeric;
  v_lng numeric;
  v_km numeric;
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
  v_km:=public.leogo_distance_km(v_center.latitude,v_center.longitude,v_lat,v_lng);
  if v_km is null then return jsonb_build_object('applied',false,'enabled',true,'reason','distance_unavailable'); end if;
  v_fee:=round(v_settings.base_amount_kes+(v_km*v_settings.per_km_amount_kes),0);
  return jsonb_build_object('applied',true,'enabled',true,'distance_km',v_km,'delivery_fee_kes',v_fee,'origin_center_id',v_center.id);
end
$function$;

create or replace function public.customer_marketplace_delivery_distance_quote(
  p_county text,p_sub_county text,p_estate text,p_location_link text
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Sign in required'; end if;
  return private.marketplace_distance_quote(p_county,p_sub_county,p_estate,p_location_link);
end
$function$;

create or replace function public.admin_get_marketplace_distance_pricing()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_row jsonb;
begin
  if not (private.is_leogo_admin('settings.manage') or private.is_leogo_admin('fees.manage') or private.is_leogo_admin('delivery.manage')) then
    raise exception 'Delivery pricing settings permission required';
  end if;
  select to_jsonb(s) into v_row from public.marketplace_distance_pricing_settings s where id=1;
  return coalesce(v_row,jsonb_build_object('enabled',false,'base_amount_kes',0,'per_km_amount_kes',0));
end
$function$;

create or replace function public.admin_update_marketplace_distance_pricing(
  p_enabled boolean,p_base_amount_kes numeric,p_per_km_amount_kes numeric
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_before jsonb; v_after jsonb;
begin
  if not (private.is_leogo_admin('settings.manage') or private.is_leogo_admin('fees.manage')) then
    raise exception 'Fee settings permission required';
  end if;
  if p_enabled is null or p_base_amount_kes is null or p_base_amount_kes<0 or p_base_amount_kes>100000
    or p_per_km_amount_kes is null or p_per_km_amount_kes<0 or p_per_km_amount_kes>10000 then
    raise exception 'Enter valid non-negative distance pricing amounts';
  end if;
  select to_jsonb(s) into v_before from public.marketplace_distance_pricing_settings s where id=1 for update;
  insert into public.marketplace_distance_pricing_settings(id,enabled,base_amount_kes,per_km_amount_kes,updated_by,updated_at)
  values(1,p_enabled,p_base_amount_kes,p_per_km_amount_kes,(select auth.uid()),now())
  on conflict(id) do update set enabled=excluded.enabled,base_amount_kes=excluded.base_amount_kes,
    per_km_amount_kes=excluded.per_km_amount_kes,updated_by=excluded.updated_by,updated_at=now()
  returning to_jsonb(marketplace_distance_pricing_settings.*) into v_after;
  perform private.write_admin_audit('marketplace.distance_pricing.updated','marketplace_distance_pricing','1',v_before,v_after,'{}'::jsonb);
  return v_after;
end
$function$;

create or replace function public.admin_list_transport_distance_guidance_rates()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_rows jsonb;
begin
  if not (private.is_leogo_admin('settings.manage') or private.is_leogo_admin('fees.manage') or private.is_leogo_admin('delivery.manage')) then
    raise exception 'Transport pricing settings permission required';
  end if;
  select coalesce(jsonb_agg(to_jsonb(r) order by lower(r.vehicle_type)),'[]'::jsonb)
    into v_rows from public.transport_distance_guidance_rates r;
  return v_rows;
end
$function$;

create or replace function public.admin_save_transport_distance_guidance_rate(
  p_vehicle_type text,p_base_amount_kes numeric,p_per_km_amount_kes numeric,p_is_active boolean
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_before jsonb; v_after jsonb; v_type text;
begin
  if not (private.is_leogo_admin('settings.manage') or private.is_leogo_admin('fees.manage') or private.is_leogo_admin('delivery.manage')) then
    raise exception 'Transport pricing settings permission required';
  end if;
  v_type:=lower(btrim(coalesce(p_vehicle_type,'')));
  if char_length(v_type) not between 2 and 80 or p_base_amount_kes is null or p_base_amount_kes<0 or p_base_amount_kes>100000
    or p_per_km_amount_kes is null or p_per_km_amount_kes<0 or p_per_km_amount_kes>10000 or p_is_active is null then
    raise exception 'Enter a vehicle type and valid guidance rates';
  end if;
  select to_jsonb(r) into v_before from public.transport_distance_guidance_rates r where lower(r.vehicle_type)=v_type for update;
  insert into public.transport_distance_guidance_rates(vehicle_type,base_amount_kes,per_km_amount_kes,is_active,updated_by,updated_at)
  values(v_type,p_base_amount_kes,p_per_km_amount_kes,p_is_active,(select auth.uid()),now())
  on conflict(vehicle_type) do update set base_amount_kes=excluded.base_amount_kes,per_km_amount_kes=excluded.per_km_amount_kes,
    is_active=excluded.is_active,updated_by=excluded.updated_by,updated_at=now()
  returning to_jsonb(transport_distance_guidance_rates.*) into v_after;
  perform private.write_admin_audit('transport.distance_guidance_rate.updated','transport_distance_guidance_rate',v_type,v_before,v_after,'{}'::jsonb);
  return v_after;
end
$function$;

create or replace function public.customer_get_transport_distance_guidance(
  p_vehicle_id uuid,p_pickup_latitude numeric,p_pickup_longitude numeric,p_destination_latitude numeric,p_destination_longitude numeric
) returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_vehicle_type text; v_rate public.transport_distance_guidance_rates%rowtype; v_km numeric;
begin
  if (select auth.uid()) is null then raise exception 'Sign in required'; end if;
  if p_vehicle_id is null or not exists(select 1 from public.transport_provider_vehicles v where v.id=p_vehicle_id and v.approval_status='approved') then
    raise exception 'Choose an approved transport vehicle';
  end if;
  v_km:=public.leogo_distance_km(p_pickup_latitude,p_pickup_longitude,p_destination_latitude,p_destination_longitude);
  if v_km is null then return jsonb_build_object('available',false,'reason','both_pins_required'); end if;
  select v.vehicle_type into v_vehicle_type from public.transport_provider_vehicles v where v.id=p_vehicle_id;
  select r.* into v_rate from public.transport_distance_guidance_rates r
    where lower(r.vehicle_type)=lower(btrim(v_vehicle_type)) and r.is_active;
  if not found then return jsonb_build_object('available',true,'distance_km',v_km,'guidance_available',false,'vehicle_type',v_vehicle_type); end if;
  return jsonb_build_object('available',true,'distance_km',v_km,'guidance_available',true,'vehicle_type',v_vehicle_type,
    'base_amount_kes',v_rate.base_amount_kes,'per_km_amount_kes',v_rate.per_km_amount_kes,
    'guidance_amount_kes',round(v_rate.base_amount_kes+v_km*v_rate.per_km_amount_kes,0));
end
$function$;

create or replace function private.set_transport_request_distance_guidance()
returns trigger language plpgsql security definer set search_path to ''
as $function$
declare v_type text; v_rate public.transport_distance_guidance_rates%rowtype;
begin
  new.distance_km:=public.leogo_distance_km(new.pickup_latitude,new.pickup_longitude,new.destination_latitude,new.destination_longitude);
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
create trigger transport_requests_distance_guidance_before_write before insert or update of requested_vehicle_id,pickup_latitude,pickup_longitude,destination_latitude,destination_longitude
on public.transport_requests for each row execute function private.set_transport_request_distance_guidance();

create or replace function private.marketplace_distance_quote(p_county text,p_sub_county text,p_estate text,p_location_link text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_settings public.marketplace_distance_pricing_settings%rowtype;
  v_center public.sorting_centers%rowtype;
  v_match text[];
  v_lat numeric;
  v_lng numeric;
  v_km numeric;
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
  v_km:=public.leogo_distance_km(v_center.latitude,v_center.longitude,v_lat,v_lng);
  if v_km is null then return jsonb_build_object('applied',false,'enabled',true,'reason','distance_unavailable'); end if;
  v_fee:=round(v_settings.base_amount_kes+(v_km*v_settings.per_km_amount_kes),0);
  return jsonb_build_object('applied',true,'enabled',true,'distance_km',v_km,'delivery_fee_kes',v_fee,'origin_center_id',v_center.id);
end
$function$;

create or replace function public.customer_marketplace_delivery_distance_quote(p_county text,p_sub_county text,p_estate text,p_location_link text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
begin
  if (select auth.uid()) is null then raise exception 'Sign in required'; end if;
  return private.marketplace_distance_quote(p_county,p_sub_county,p_estate,p_location_link);
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_sorting_center_save(p_payload jsonb)
 RETURNS sorting_centers
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid; v_before jsonb; v_row public.sorting_centers%rowtype; v_type text;
begin
  if not private.is_leogo_admin('delivery.manage') then raise exception 'Delivery management permission required'; end if;
  v_id:=nullif(p_payload->>'id','')::uuid;
  v_type:=p_payload->>'center_type';
  if v_type is null or v_type not in ('county','sub_county','local_town') then raise exception 'Choose a supported sorting center type'; end if;
  if v_id is not null then select to_jsonb(c) into v_before from public.sorting_centers c where c.id=v_id for update; end if;
  if v_id is not null and v_before is null then raise exception 'Sorting center not found'; end if;
  if v_type='county' and nullif(p_payload->>'parent_center_id','') is not null then raise exception 'County centers cannot have a parent'; end if;
  if v_type='sub_county' and not exists(select 1 from public.sorting_centers p where p.id=nullif(p_payload->>'parent_center_id','')::uuid and p.center_type='county' and p.county=p_payload->>'county') then raise exception 'Sub-county center must be linked to a county center in the same county'; end if;
  if v_type='local_town' and nullif(p_payload->>'parent_center_id','') is not null and not exists(select 1 from public.sorting_centers p where p.id=(p_payload->>'parent_center_id')::uuid and p.center_type in ('county','sub_county') and p.county=p_payload->>'county') then raise exception 'Local center parent must be in the same county'; end if;
  insert into public.sorting_centers(id,center_code,center_name,center_type,parent_center_id,county,county_code,sub_county,sub_county_code,town,estate,physical_address,latitude,longitude,contact_phone,operating_hours,can_receive,can_dispatch,is_active,created_by,updated_by,updated_at)
  values(coalesce(v_id,gen_random_uuid()),upper(btrim(p_payload->>'center_code')),btrim(p_payload->>'center_name'),v_type,nullif(p_payload->>'parent_center_id','')::uuid,btrim(p_payload->>'county'),nullif(p_payload->>'county_code',''),nullif(btrim(p_payload->>'sub_county'),''),nullif(p_payload->>'sub_county_code',''),nullif(btrim(p_payload->>'town'),''),nullif(btrim(p_payload->>'estate'),''),btrim(p_payload->>'physical_address'),nullif(p_payload->>'latitude','')::numeric,nullif(p_payload->>'longitude','')::numeric,nullif(btrim(p_payload->>'contact_phone'),''),coalesce(p_payload->'operating_hours','{}'::jsonb),coalesce((p_payload->>'can_receive')::boolean,true),coalesce((p_payload->>'can_dispatch')::boolean,true),coalesce((p_payload->>'is_active')::boolean,true),coalesce((select auth.uid()),(select auth.uid())),(select auth.uid()),now())
  on conflict(id) do update set center_code=excluded.center_code,center_name=excluded.center_name,center_type=excluded.center_type,parent_center_id=excluded.parent_center_id,county=excluded.county,county_code=excluded.county_code,sub_county=excluded.sub_county,sub_county_code=excluded.sub_county_code,town=excluded.town,estate=excluded.estate,physical_address=excluded.physical_address,latitude=excluded.latitude,longitude=excluded.longitude,contact_phone=excluded.contact_phone,operating_hours=excluded.operating_hours,can_receive=excluded.can_receive,can_dispatch=excluded.can_dispatch,is_active=excluded.is_active,updated_by=(select auth.uid()),updated_at=now()
  returning * into v_row;
  insert into public.admin_audit_log(actor_id,action,entity_type,entity_id,before_data,after_data,metadata)
  values((select auth.uid()),case when v_before is null then 'sorting.center.created' else 'sorting.center.updated' end,'sorting_center',v_row.id::text,v_before,to_jsonb(v_row),jsonb_build_object('center_code',v_row.center_code));
  return v_row;
end
$function$;


CREATE OR REPLACE FUNCTION public.customer_create_marketplace_order(p_items jsonb, p_receiver_name text, p_contact_number text, p_delivery_zone text, p_county text DEFAULT NULL::text, p_sub_county text DEFAULT NULL::text, p_estate text DEFAULT NULL::text, p_landmark text DEFAULT NULL::text, p_location_link text DEFAULT NULL::text, p_pickup_station_id uuid DEFAULT NULL::uuid, p_payment_method text DEFAULT NULL::text, p_payment_message text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_order_id uuid;
  v_ref text;
  v_subtotal numeric:=0;
  v_service numeric:=0;
  v_pickup numeric:=0;
  v_delivery numeric:=0;
  v_distance_quote jsonb:='{}'::jsonb;
  v_distance_km numeric;
  v_distance_fee_snapshot numeric;
  v_distance_pricing_applied boolean:=false;
  v_distance_origin_center uuid;
  v_total numeric:=0;
  v_item jsonb;
  v_product public.seller_products%rowtype;
  v_variant public.seller_product_variants%rowtype;
  v_variant_id uuid;
  v_qty numeric;
  v_unit_price numeric;
  v_seller_unit_price numeric;
  v_flash_active boolean:=false;
  v_flash_cart_qty numeric:=0;
  v_payment_status text;
  v_seller_approved boolean;
  v_delivery_campaign_id uuid;
  v_delivery_funded numeric:=0;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Cart is empty'; end if;
  if p_delivery_zone not in ('pickup','cbd','estate','outside') then raise exception 'Choose a supported delivery zone'; end if;
  if p_payment_method not in ('till','paybill','cod') then raise exception 'Choose a supported payment method'; end if;
  if char_length(btrim(coalesce(p_receiver_name,'')))<2 or char_length(btrim(coalesce(p_contact_number,'')))<7 then
    raise exception 'Receiver name and contact are required';
  end if;
  if p_delivery_zone='pickup' and p_pickup_station_id is null then raise exception 'Choose a pickup station'; end if;

  -- Validate every line and calculate the exact server-side subtotal.
  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_qty:=coalesce((v_item->>'quantity')::numeric,0);
    if v_qty<=0 then raise exception 'Invalid item quantity'; end if;

    select p.* into v_product
    from public.seller_products p
    where p.id=(v_item->>'product_id')::uuid
      and p.product_approval_status='approved'
      and p.listing_status='active'
      and p.availability_status='available'
    for update;

    if not found then raise exception 'A product in your cart is no longer approved or available'; end if;
    if v_product.fulfilment_type='group_order' and not coalesce((select s.local_available from public.product_shipping_profiles s where s.product_id=v_product.id),false) then raise exception 'Use Join Group Order for MOQ products'; end if;

    select exists(
      select 1 from public.seller_accounts s
      where s.user_id=v_product.seller_id and s.application_status='approved'
    ) into v_seller_approved;

    if not v_seller_approved then
      raise exception 'A Seller in your cart is not currently approved';
    end if;

    v_flash_active:=(
      v_product.flash_sale_requested
      and v_product.flash_sale_status='approved'
      and v_product.flash_sale_price_kes is not null
      and v_product.flash_sale_price_kes>0
      and v_product.flash_sale_starts_at<=now()
      and v_product.flash_sale_ends_at>now()
      and coalesce(v_product.flash_sale_quantity,0)>0
    );

    if v_flash_active then
      select coalesce(sum((cart_item->>'quantity')::numeric),0)
      into v_flash_cart_qty
      from jsonb_array_elements(p_items) cart_item
      where (cart_item->>'product_id')::uuid=v_product.id;

      if v_flash_cart_qty>v_product.flash_sale_quantity then
        raise exception 'Only % Flash Sale unit(s) remain for %',
          v_product.flash_sale_quantity,v_product.product_name;
      end if;
    end if;

    v_variant_id:=nullif(v_item->>'variant_id','')::uuid;

    if v_product.has_variants then
      if v_variant_id is null then
        raise exception 'Choose a variant for %',v_product.product_name;
      end if;

      select * into v_variant
      from public.seller_product_variants
      where id=v_variant_id
        and product_id=v_product.id
        and is_active=true
      for update;

      if not found then raise exception 'The selected variant for % is no longer available',v_product.product_name; end if;
      if v_variant.quantity_available < v_qty then
        raise exception '% — % does not have enough stock',v_product.product_name,v_variant.variant_name;
      end if;
      v_seller_unit_price:=case when v_flash_active
        then least(v_variant.price_kes,v_product.flash_sale_price_kes)
        else v_variant.price_kes end;
      v_unit_price:=case when v_flash_active
        then least(v_variant.price_kes,v_product.flash_sale_price_kes) + (coalesce(v_variant.leogo_price_kes,v_variant.price_kes)-v_variant.price_kes)
        else coalesce(v_variant.leogo_price_kes,v_variant.price_kes) end;
    else
      if v_product.quantity_available < v_qty then
        raise exception '% does not have enough stock',v_product.product_name;
      end if;
      v_seller_unit_price:=case when v_flash_active
        then least(v_product.price_kes,v_product.flash_sale_price_kes)
        else v_product.price_kes end;
      v_unit_price:=case when v_flash_active
        then least(v_product.price_kes,v_product.flash_sale_price_kes) + (coalesce(v_product.leogo_price_kes,v_product.price_kes)-v_product.price_kes)
        else coalesce(v_product.leogo_price_kes,v_product.price_kes) end;
      v_variant_id:=null;
    end if;

    if not v_product.has_variants then
      v_unit_price:=private.market_day_checkout_unit_price(v_product.id,v_product.price_kes,v_qty,v_flash_active,false,p_county) + (coalesce(v_product.leogo_price_kes,v_product.price_kes)-v_product.price_kes);
    end if;
    v_subtotal:=v_subtotal+(v_unit_price*v_qty);
  end loop;

  v_service:=round(v_subtotal * case when v_subtotal>=coalesce((select service_fee_threshold_kes from public.order_settings where id=1),3000) then coalesce((select service_fee_at_or_above_percent from public.order_settings where id=1),1.5)/100 else coalesce((select service_fee_below_percent from public.order_settings where id=1),2)/100 end,2);

  if p_delivery_zone in ('cbd','estate','outside') then
    v_delivery:=private.delivery_fee_for_zone(p_delivery_zone);
    v_distance_quote:=private.marketplace_distance_quote(p_county,p_sub_county,p_estate,p_location_link);
    if coalesce((v_distance_quote->>'applied')::boolean,false) then
      v_delivery:=coalesce((v_distance_quote->>'delivery_fee_kes')::numeric,v_delivery);
      v_distance_fee_snapshot:=v_delivery;
      v_distance_km:=(v_distance_quote->>'distance_km')::numeric;
      v_distance_origin_center:=nullif(v_distance_quote->>'origin_center_id','')::uuid;
      v_distance_pricing_applied:=true;
    end if;
  else
    select
      round(v_subtotal*(coalesce(service_fee_percent,0)/100),2),
      coalesce(shipping_fee_kes,0)
      into v_pickup,v_delivery
    from public.pickup_stations
    where id=p_pickup_station_id and is_active=true;

    if not found then raise exception 'Pickup station is not available'; end if;
  end if;

  v_delivery_campaign_id:=private.reserve_leogo_delivery_subsidy(
    v_subtotal,p_county,p_sub_county,p_estate,p_delivery_zone,v_delivery);
  if v_delivery_campaign_id is not null then
    v_delivery_funded:=v_delivery;
    v_delivery:=0;
  end if;
  v_total:=v_subtotal+v_service+v_pickup+v_delivery;
  if p_payment_method='cod' and v_subtotal>=coalesce((select cod_limit_kes from public.order_settings where id=1),10000) then
    raise exception 'Cash on Delivery is available only below KSh %',coalesce((select cod_limit_kes from public.order_settings where id=1),10000);
  end if;
  v_ref:='LEOGO-'||to_char(clock_timestamp(),'YYMMDDHH24MISS')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,4));
  v_payment_status:=case when p_payment_method='cod' then 'cod_due' else 'submitted' end;

  insert into public.marketplace_orders(
    order_reference,customer_id,receiver_name,contact_number,delivery_zone,county,sub_county,estate,landmark,location_link,pickup_station_id,
    items_subtotal_kes,service_fee_kes,pickup_fee_kes,delivery_fee_kes,grand_total_kes,payment_method,payment_status,payment_message,
    delivery_distance_km,distance_fee_snapshot_kes,distance_pricing_applied,distance_origin_center_id
  )
  values(
    v_ref,v_uid,btrim(p_receiver_name),btrim(p_contact_number),p_delivery_zone,
    nullif(btrim(coalesce(p_county,'')),''),
    nullif(btrim(coalesce(p_sub_county,'')),''),
    nullif(btrim(coalesce(p_estate,'')),''),
    nullif(btrim(coalesce(p_landmark,'')),''),
    nullif(btrim(coalesce(p_location_link,'')),''),
    p_pickup_station_id,v_subtotal,v_service,v_pickup,v_delivery,v_total,p_payment_method,v_payment_status,
    nullif(btrim(coalesce(p_payment_message,'')),''),
    v_distance_km,v_distance_fee_snapshot,v_distance_pricing_applied,v_distance_origin_center
  )
  returning id into v_order_id;

  if v_delivery_campaign_id is not null then
    insert into public.leogo_delivery_subsidy_redemptions(order_id,campaign_id,funded_fee_kes)
    values(v_order_id,v_delivery_campaign_id,v_delivery_funded);
  end if;

  -- Create immutable order lines and reserve stock.
  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_qty:=(v_item->>'quantity')::numeric;

    select * into v_product
    from public.seller_products
    where id=(v_item->>'product_id')::uuid
    for update;

    v_flash_active:=(
      v_product.flash_sale_requested
      and v_product.flash_sale_status='approved'
      and v_product.flash_sale_price_kes is not null
      and v_product.flash_sale_price_kes>0
      and v_product.flash_sale_starts_at<=now()
      and v_product.flash_sale_ends_at>now()
      and coalesce(v_product.flash_sale_quantity,0)>0
    );

    v_variant_id:=nullif(v_item->>'variant_id','')::uuid;

    if v_product.has_variants then
      select * into v_variant
      from public.seller_product_variants
      where id=v_variant_id and product_id=v_product.id
      for update;

      v_seller_unit_price:=case when v_flash_active
        then least(v_variant.price_kes,v_product.flash_sale_price_kes)
        else v_variant.price_kes end;
      v_unit_price:=case when v_flash_active
        then least(v_variant.price_kes,v_product.flash_sale_price_kes) + (coalesce(v_variant.leogo_price_kes,v_variant.price_kes)-v_variant.price_kes)
        else coalesce(v_variant.leogo_price_kes,v_variant.price_kes) end;

      insert into public.marketplace_order_items(
        order_id,seller_id,product_id,variant_id,product_name,variant_name,variant_image_path,
        unit_price_kes,quantity,line_total_kes,seller_unit_price_kes,leogo_markup_kes
      )
      values(
        v_order_id,v_product.seller_id,v_product.id,v_variant.id,v_product.product_name,v_variant.variant_name,v_variant.image_path,
        v_unit_price,v_qty,v_unit_price*v_qty,v_seller_unit_price,(v_unit_price-v_seller_unit_price)*v_qty
      );

      update public.seller_product_variants
      set quantity_available=greatest(quantity_available-v_qty,0)
      where id=v_variant.id;

      update public.seller_products p
      set quantity_available=coalesce((
            select sum(v.quantity_available)
            from public.seller_product_variants v
            where v.product_id=p.id and v.is_active
          ),0),
          availability_status=case when coalesce((
            select sum(v.quantity_available)
            from public.seller_product_variants v
            where v.product_id=p.id and v.is_active
          ),0)<=0 then 'out_of_stock' else 'available' end,
          flash_sale_quantity=case when v_flash_active then greatest(coalesce(flash_sale_quantity,0)-v_qty,0) else flash_sale_quantity end,
          flash_sale_status=case when v_flash_active and coalesce(flash_sale_quantity,0)-v_qty<=0 then 'expired' else flash_sale_status end,
          flash_sale_requested=case when v_flash_active and coalesce(flash_sale_quantity,0)-v_qty<=0 then false else flash_sale_requested end,
          updated_at=now()
      where p.id=v_product.id;
    else
      v_seller_unit_price:=case when v_flash_active
        then least(v_product.price_kes,v_product.flash_sale_price_kes)
        else v_product.price_kes end;
      v_unit_price:=case when v_flash_active
        then least(v_product.price_kes,v_product.flash_sale_price_kes) + (coalesce(v_product.leogo_price_kes,v_product.price_kes)-v_product.price_kes)
        else coalesce(v_product.leogo_price_kes,v_product.price_kes) end;

      -- LEOGO-funded Market Day pricing changes the customer amount only.
      -- Preserve seller settlement at the agreed seller unit price and reserve the offer once.
      v_seller_unit_price:=private.market_day_checkout_unit_price(v_product.id,v_product.price_kes,v_qty,v_flash_active,true,p_county);
      v_unit_price:=v_seller_unit_price + (coalesce(v_product.leogo_price_kes,v_product.price_kes)-v_product.price_kes);

      insert into public.marketplace_order_items(
        order_id,seller_id,product_id,product_name,unit_price_kes,quantity,line_total_kes,seller_unit_price_kes,leogo_markup_kes
      )
      values(
        v_order_id,v_product.seller_id,v_product.id,v_product.product_name,v_unit_price,v_qty,v_unit_price*v_qty,v_seller_unit_price,(v_unit_price-v_seller_unit_price)*v_qty
      );

      update public.seller_products
      set quantity_available=greatest(quantity_available-v_qty,0),
          availability_status=case when quantity_available-v_qty<=0 then 'out_of_stock' else availability_status end,
          flash_sale_quantity=case when v_flash_active then greatest(coalesce(flash_sale_quantity,0)-v_qty,0) else flash_sale_quantity end,
          flash_sale_status=case when v_flash_active and coalesce(flash_sale_quantity,0)-v_qty<=0 then 'expired' else flash_sale_status end,
          flash_sale_requested=case when v_flash_active and coalesce(flash_sale_quantity,0)-v_qty<=0 then false else flash_sale_requested end,
          updated_at=now()
      where id=v_product.id;
    end if;
  end loop;

  if abs(coalesce((select sum(i.line_total_kes) from public.marketplace_order_items i
    where i.order_id=v_order_id),0)-v_subtotal)>0.01 then
    raise exception 'Market Day price changed during checkout. Please retry your order.';
  end if;

  insert into public.marketplace_seller_orders(order_id,seller_id,seller_subtotal_kes)
  select v_order_id,seller_id,sum(coalesce(seller_unit_price_kes,unit_price_kes)*quantity)
  from public.marketplace_order_items
  where order_id=v_order_id
  group by seller_id;

  perform private.notify_partner(
    so.seller_id,'seller','new_order','New customer order',
    'A customer placed order '||v_ref||'. Open Orders to receive and prepare it.',
    'marketplace_order',v_order_id,'orders',
    jsonb_build_object('order_reference',v_ref,'seller_subtotal_kes',so.seller_subtotal_kes)
  )
  from public.marketplace_seller_orders so
  where so.order_id=v_order_id;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  values(
    v_uid,'order','Order placed','Your order '||v_ref||' was created successfully.',
    'marketplace_order',v_order_id,'order_placed_'||v_order_id::text,'orders',
    jsonb_build_object('order_reference',v_ref)
  );

  return jsonb_build_object(
    'order_id',v_order_id,
    'order_reference',v_ref,
    'items_subtotal_kes',v_subtotal,
    'service_fee_kes',v_service,
    'pickup_fee_kes',v_pickup,
    'delivery_fee_kes',v_delivery,
    'delivery_distance_km',v_distance_km,
    'distance_fee_snapshot_kes',v_distance_fee_snapshot,
    'distance_pricing_applied',v_distance_pricing_applied,
    'grand_total_kes',v_total,
    'payment_status',v_payment_status
  );
end $function$;


revoke all on function public.customer_marketplace_delivery_distance_quote(text,text,text,text) from public,anon;
grant execute on function public.customer_marketplace_delivery_distance_quote(text,text,text,text) to authenticated;
revoke all on function public.admin_get_marketplace_distance_pricing() from public,anon;
grant execute on function public.admin_get_marketplace_distance_pricing() to authenticated;
revoke all on function public.admin_update_marketplace_distance_pricing(boolean,numeric,numeric) from public,anon;
grant execute on function public.admin_update_marketplace_distance_pricing(boolean,numeric,numeric) to authenticated;
revoke all on function public.admin_list_transport_distance_guidance_rates() from public,anon;
grant execute on function public.admin_list_transport_distance_guidance_rates() to authenticated;
revoke all on function public.admin_save_transport_distance_guidance_rate(text,numeric,numeric,boolean) from public,anon;
grant execute on function public.admin_save_transport_distance_guidance_rate(text,numeric,numeric,boolean) to authenticated;
revoke all on function public.customer_get_transport_distance_guidance(uuid,numeric,numeric,numeric,numeric) from public,anon;
grant execute on function public.customer_get_transport_distance_guidance(uuid,numeric,numeric,numeric,numeric) to authenticated;

