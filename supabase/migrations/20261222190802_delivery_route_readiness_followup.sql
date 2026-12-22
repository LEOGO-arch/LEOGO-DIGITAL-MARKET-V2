-- Follow-up to released PR418. No route is activated and no history is repriced.
-- A route's readiness affects only its own origin/destination; unknown prices
-- never become local/free delivery and must not proceed to payment.
create function private.delivery_quotation_required(p_reason text) returns jsonb
language sql immutable set search_path='' as $$
 select jsonb_build_object('applies',false,'quotation_required',true,'checkout_ready',false,
  'reason','quotation_required','quotation_reason',p_reason,
  'message','Delivery quotation required. Contact LEOGO to confirm the delivery charge and timeline before payment.',
  'delivery_fee_kes',null,'min_minutes',null,'max_minutes',null,
  'expected_arrival_from',null,'expected_arrival_to',null);
$$;
revoke all on function private.delivery_quotation_required(text) from public,anon,authenticated;

create or replace function private.route_delivery_quote(p_items jsonb,p_county text,p_delivery_zone text,p_pickup_station_id uuid default null)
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
  if v_group.origin_code is null then return private.delivery_quotation_required('dispatch_location_missing'); end if;
  v_dispatch:=v_dispatch||jsonb_build_array((select name from public.kenya_counties where code=v_group.origin_code));
  if v_group.origin_code=v_destination then v_has_local:=true;continue;end if;
  if not v_group.packages_complete then return private.delivery_quotation_required('package_profile_missing'); end if;
  select * into v_route from public.delivery_pricing_routes where origin_county_code=v_group.origin_code and destination_county_code=v_destination and is_active;
  if not found then return private.delivery_quotation_required('route_not_ready'); end if;
  v_weight:=v_group.weight_kg;v_volume:=v_group.volume_m3;
  select charge_kes into v_weight_fee from public.delivery_pricing_bands where route_id=v_route.id and basis='weight'
   and (v_weight>min_value or min_value=0) and v_weight<=max_value;
  select charge_kes into v_volume_fee from public.delivery_pricing_bands where route_id=v_route.id and basis='volume'
   and (v_volume>min_value or min_value=0) and v_volume<=max_value;
  if v_weight_fee is null or v_volume_fee is null then return private.delivery_quotation_required('band_coverage_exceeded'); end if;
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

-- Preserve the installed pricing, payment and stock functions. Existing clients
-- cannot bypass an unpriced route by skipping the display quote.
do $patch$
declare v_def text;v_signature text;v_anchor text:='  v_route_quote:=private.route_delivery_quote(p_items,p_county,p_delivery_zone,p_pickup_station_id);';
begin
 select pg_get_functiondef('public.customer_create_marketplace_order(jsonb,text,text,text,text,text,text,text,text,uuid,text,text)'::regprocedure) into v_def;
 if position(v_anchor in v_def)=0 then raise exception 'Checkout route anchor changed'; end if;
 v_def:=replace(v_def,v_anchor,v_anchor||chr(10)||
  '  if coalesce((v_route_quote->>''quotation_required'')::boolean,false) then raise exception ''Delivery quotation required. Contact LEOGO before payment.''; end if;'||chr(10)||
  '  if v_route_quote->>''reason''=''delivery_location_required'' then raise exception ''Choose a valid delivery county''; end if;');
 execute v_def;
 foreach v_signature in array array[
  'public.customer_market_day_checkout_quote(jsonb,text,text,text,text,uuid)',
  'public.customer_market_day_checkout_quote(jsonb,text,text,text,text,uuid,text)'] loop
  select pg_get_functiondef(v_signature::regprocedure) into v_def;
  if position(v_anchor in v_def)=0 then raise exception 'Read-only quote route anchor changed'; end if;
  v_def:=replace(v_def,v_anchor,v_anchor||chr(10)||
   '  if coalesce((v_route_quote->>''quotation_required'')::boolean,false) or v_route_quote->>''reason''=''delivery_location_required'' then'||chr(10)||
   '    return jsonb_build_object(''checkout_ready'',false,''quotation_required'',coalesce((v_route_quote->>''quotation_required'')::boolean,false),''route_delivery'',v_route_quote,''delivery_fee_kes'',null,''grand_total_kes'',null);'||chr(10)||
   '  end if;');
  execute v_def;
 end loop;
end $patch$;

-- Registration and direct REST writes must reference existing active geography.
-- Legacy calls supplying canonical names are normalized to the existing codes.
-- Unrelated status/stock updates on existing accounts are unaffected.
create function private.validate_seller_registration_location() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_county public.kenya_counties%rowtype;v_sub public.kenya_subcounties%rowtype;
begin
 select * into v_county from public.kenya_counties c where c.is_active and
  (case when nullif(btrim(new.county_code),'') is not null then c.code=new.county_code
   else lower(btrim(c.name))=lower(btrim(new.county)) end);
 if not found then raise exception 'Select an active seller registration county'; end if;
 select * into v_sub from public.kenya_subcounties s where s.is_active and s.county_code=v_county.code and
  (case when nullif(btrim(new.sub_county_code),'') is not null then s.code=new.sub_county_code
   else lower(btrim(s.name))=lower(btrim(new.sub_county)) end);
 if not found then raise exception 'Select a seller registration sub-county belonging to the chosen county'; end if;
 new.county_code:=v_county.code;new.county:=v_county.name;
 new.sub_county_code:=v_sub.code;new.sub_county:=v_sub.name;
 return new;
end $$;
revoke all on function private.validate_seller_registration_location() from public,anon,authenticated;
create trigger seller_registration_location_required
 before insert or update of county,sub_county,county_code,sub_county_code on public.seller_accounts
 for each row execute function private.validate_seller_registration_location();

-- Bounded Admin-only inventory readiness report. No customer/private contact data.
create function public.admin_delivery_package_readiness(p_limit integer default 50,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_rows jsonb;v_total bigint;
begin
 if auth.uid() is null or not (private.is_leogo_admin('delivery.manage') or private.is_leogo_admin('settings.manage')) then
  raise exception 'Delivery management permission required';
 end if;
 if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset not between 0 and 1000000 then
  raise exception 'Invalid readiness report page';
 end if;
 select count(*) into v_total from public.seller_products p
 left join public.product_delivery_packages d on d.product_id=p.id
 where d.product_id is null or d.weight_min_kg is null or d.weight_max_kg is null
  or d.weight_min_kg<=0 or d.weight_max_kg<d.weight_min_kg
  or d.length_cm is null or d.width_cm is null or d.height_cm is null
  or d.length_cm<=0 or d.width_cm<=0 or d.height_cm<=0;
 select coalesce(jsonb_agg(to_jsonb(q)),'[]'::jsonb) into v_rows from (
  select p.id product_id,p.product_name,s.business_name seller_name,p.listing_status,
   (d.product_id is null or d.weight_min_kg is null or d.weight_max_kg is null or d.weight_min_kg<=0 or d.weight_max_kg<d.weight_min_kg) missing_weight,
   (d.product_id is null or d.length_cm is null or d.width_cm is null or d.height_cm is null or d.length_cm<=0 or d.width_cm<=0 or d.height_cm<=0) missing_dimensions,
   (d.product_id is null or not exists(select 1 from public.kenya_counties c join public.kenya_subcounties sc on sc.county_code=c.code
    where c.code=d.county_code and sc.code=d.sub_county_code and c.is_active and sc.is_active)) missing_location
  from public.seller_products p join public.seller_accounts s on s.user_id=p.seller_id
  left join public.product_delivery_packages d on d.product_id=p.id
  where d.product_id is null or d.weight_min_kg is null or d.weight_max_kg is null
   or d.weight_min_kg<=0 or d.weight_max_kg<d.weight_min_kg
   or d.length_cm is null or d.width_cm is null or d.height_cm is null
   or d.length_cm<=0 or d.width_cm<=0 or d.height_cm<=0
  order by p.id limit p_limit offset p_offset
 ) q;
 return jsonb_build_object('total',v_total,'products',v_rows,'limit',p_limit,'offset',p_offset);
end $$;
revoke all on function public.admin_delivery_package_readiness(integer,integer) from public,anon;
grant execute on function public.admin_delivery_package_readiness(integer,integer) to authenticated;
