-- Preserve existing orders and amounts; enforce verified evidence and canonical handoffs for new actions.
create table private.marketplace_order_payment_destinations(
 order_id uuid primary key references public.marketplace_orders(id) on delete cascade,
 account_id uuid not null references public.payment_accounts(id),
 destination jsonb not null,
 captured_at timestamptz not null default now()
);
create table private.marketplace_order_client_requests(
 user_id uuid not null references auth.users(id),
 client_request_id uuid not null,
 request_hash text not null,
 order_id uuid not null references public.marketplace_orders(id),
 response jsonb not null,
 created_at timestamptz not null default now(),
 primary key(user_id,client_request_id)
);
create table private.marketplace_reconciled_references(
 reference text primary key check(reference ~ '^[A-Z0-9][A-Z0-9/-]{5,40}$'),
 payment_kind text not null check(payment_kind in ('marketplace_order','cod_upfront','seller_settlement')),
 record_id uuid not null,
 amount_kes numeric(14,2) not null check(amount_kes>0),
 account_snapshot jsonb not null,
 verified_by uuid not null references auth.users(id),
 verified_at timestamptz not null default now(),
 unique(payment_kind,record_id)
);
alter table private.marketplace_order_payment_destinations enable row level security;
alter table private.marketplace_order_client_requests enable row level security;
alter table private.marketplace_reconciled_references enable row level security;
revoke all on private.marketplace_order_payment_destinations,private.marketplace_order_client_requests,private.marketplace_reconciled_references from public,anon,authenticated;
create function private.marketplace_capture_payment_destination() returns trigger language plpgsql security definer set search_path='' as $$
declare a public.payment_accounts%rowtype;
begin
 if new.payment_method in ('till','paybill','cod') then
  select p.* into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where x.function_code='marketplace_orders' and p.status='active';
  if found then
   insert into private.marketplace_order_payment_destinations(order_id,account_id,destination) values(new.id,a.id,private.vh_payment_destination(a)) on conflict(order_id) do nothing;
  end if;
 end if;
 return new;
end $$;
create trigger marketplace_capture_payment_destination after insert on public.marketplace_orders for each row execute function private.marketplace_capture_payment_destination();

create function private.marketplace_payment_destination(p_order_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v jsonb; a public.payment_accounts%rowtype;
begin
 select destination||jsonb_build_object('account_id',account_id,'legacy',false) into v from private.marketplace_order_payment_destinations where order_id=p_order_id;
 if found then return v;end if;
 select p.* into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where x.function_code='marketplace_orders' and p.status='active';
 if not found then return null;end if;
 -- Older records were created without a captured account; explicitly disclose that this is the current account.
 return private.vh_payment_destination(a)||jsonb_build_object('account_id',a.id,'legacy',true);
end $$;
create function public.customer_list_marketplace_payment_destinations() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('order_id',d.order_id,'destination',d.destination)), '[]'::jsonb)
 from private.marketplace_order_payment_destinations d join public.marketplace_orders o on o.id=d.order_id
 where o.customer_id=auth.uid() and o.payment_method in ('till','paybill','cod') and o.order_status not in ('delivered','cancelled')
$$;
create function private.marketplace_upfront_fee(o public.marketplace_orders) returns numeric language sql immutable set search_path='' as $$
 select least(greatest(0,coalesce(o.external_amount_due_kes,o.grand_total_kes)),greatest(0,coalesce(o.delivery_fee_kes,0)+case when o.cod_upfront_service_fee_required then coalesce(o.service_fee_kes,0) else 0 end))
$$;
create function private.marketplace_reference(p_text text) returns text language sql immutable set search_path='' as $$
 select case when upper(regexp_replace(btrim(coalesce(p_text,'')),'[[:space:]]+','','g')) ~ '^[A-Z0-9][A-Z0-9/-]{5,40}$' then upper(regexp_replace(btrim(coalesce(p_text,'')),'[[:space:]]+','','g')) end
$$;
create function private.marketplace_reference_matches(p_text text,p_code text) returns boolean language sql immutable set search_path='' as $$
 select coalesce(private.marketplace_reference(p_text)=p_code,false) or coalesce(private.vh_payment_reference(p_text,'mpesa_till')=p_code,false)
$$;
create function private.marketplace_review_details(p_order_id uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare o public.marketplace_orders%rowtype; v_destination jsonb; v_amount numeric; v_submitted text;
begin
 select * into o from public.marketplace_orders where id=p_order_id;
 if not found then raise exception 'Order not found';end if;
 v_destination:=private.marketplace_payment_destination(p_order_id);
 if p_kind='cod_upfront' then
  if o.payment_method<>'cod' then raise exception 'Not a COD order';end if;
  v_amount:=private.marketplace_upfront_fee(o);v_submitted:=o.cod_delivery_fee_reference;
 elsif p_kind='marketplace_order' then
  if o.payment_method='cod' then
    v_amount:=greatest(0,o.external_amount_due_kes-case when o.cod_delivery_fee_status='verified' then private.marketplace_upfront_fee(o) else 0 end);
    -- Cash collection is asserted by an authorized handoff; independently reconcile its receiving-account transfer here.
    v_submitted:=null;
  elsif o.payment_method in ('till','paybill') then
    v_amount:=o.external_amount_due_kes;v_submitted:=o.payment_message;
  else raise exception 'This payment method is reconciled through its own payment workflow';end if;
 else raise exception 'Unsupported marketplace evidence kind';end if;
 return jsonb_build_object('amount_kes',round(v_amount,2),'destination',v_destination,'submitted_reference',case when v_submitted is not null then private.vh_payment_reference(v_submitted,coalesce(v_destination->>'account_type','mpesa_till')) end,'requires_customer_match',v_submitted is not null or p_kind='cod_upfront' or o.payment_method in ('till','paybill'),'method',o.payment_method);
end $$;
create function public.admin_get_marketplace_payment_review(p_order_id uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 return private.marketplace_review_details(p_order_id,p_kind);
end $$;

-- Same lock namespace as the rent/property reconciliations. Check historical references without altering them.
create function private.marketplace_assert_reference_available(p_code text,p_kind text,p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(p_code);
begin
 if r is null then raise exception 'Enter one valid official transaction reference';end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.marketplace_reconciled_references x where x.reference=r)
 or exists(select 1 from private.payment_verification_evidence e where private.marketplace_reference_matches(e.notification_reference,r))
 or exists(select 1 from public.marketplace_orders o where ((o.id<>p_id or p_kind<>'marketplace_order') and o.payment_status='verified_paid' and private.marketplace_reference_matches(o.payment_message,r)) or ((o.id<>p_id or p_kind<>'cod_upfront') and o.cod_delivery_fee_status='verified' and private.marketplace_reference_matches(o.cod_delivery_fee_reference,r)))
 or exists(select 1 from public.wallet_deposit_requests d where d.request_status='confirmed' and private.marketplace_reference_matches(d.payment_reference,r))
 or exists(select 1 from public.wallet_loan_repayment_requests q where q.payment_status='verified' and private.marketplace_reference_matches(q.payment_reference,r))
 or exists(select 1 from public.wallet_ledger_entries l where private.marketplace_reference_matches(l.external_reference,r))
 or exists(select 1 from public.wallet_withdrawal_requests w where w.request_status='completed' and private.marketplace_reference_matches(w.settlement_reference,r))
 or exists(select 1 from public.vacant_house_viewing_requests v where v.payment_status='verified' and (private.marketplace_reference_matches(v.verified_payment_reference,r) or private.marketplace_reference_matches(v.payment_reference,r)))
 or exists(select 1 from public.rent_payment_claims q where q.status='verified' and private.marketplace_reference_matches(q.transaction_reference,r))
 or exists(select 1 from public.rent_landlord_settlements q where private.marketplace_reference_matches(q.external_payout_reference,r))
 or exists(select 1 from private.loan_funding_receipts f where f.receipt_reference=r)
 or exists(select 1 from public.seller_settlements s where private.marketplace_reference_matches(s.settlement_reference,r))
 or exists(select 1 from public.service_provider_settlements s where private.marketplace_reference_matches(s.settlement_reference,r))
 or exists(select 1 from public.transport_provider_settlements s where private.marketplace_reference_matches(s.settlement_reference,r))
 then raise exception 'This transaction reference has already been reconciled';end if;
 -- Additional existing module payments include historical confirmed rows without separate evidence.
 if r~'^[A-Z0-9]{10}$' and r~'[A-Z]' and r~'[0-9]' and (private.is_leogo_admin('orders.payment_verify') or private.is_leogo_admin('payments.manage') or private.is_leogo_admin('approvals.manage')) then
   if exists(select 1 from jsonb_array_elements(public.admin_search_payment_reference(r)->'matches') m where lower(coalesce(m->>'status','')) in ('paid','verified','verified_paid','confirmed','approved','completed','settled','released','credit','debit','success','successful','refunded','cod_paid') and not (m->>'record_id'=p_id::text and m->>'module' in ('Marketplace order','Marketplace COD fee'))) then
     raise exception 'This transaction reference has already been reconciled';
   end if;
 end if;
end $$;
create function private.marketplace_guard_evidence_reference() returns trigger language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(new.notification_reference);
begin
 if r is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.marketplace_reconciled_references x where x.reference=r and (x.payment_kind<>new.payment_kind or x.record_id<>new.payment_record_id)) then
   raise exception 'This transaction reference has already been reconciled';
 end if;
 return new;
end $$;
create trigger marketplace_guard_evidence_reference before insert on private.payment_verification_evidence for each row execute function private.marketplace_guard_evidence_reference();

create function private.marketplace_record_payment_evidence(p_kind text,p_order_id uuid,p_notes text) returns void language plpgsql security definer set search_path='' as $$
declare d jsonb:=private.marketplace_review_details(p_order_id,p_kind); r text; a numeric; v_dest jsonb:=d->'destination';
begin
 if v_dest is null or jsonb_typeof(v_dest)='null' then raise exception 'No verified official marketplace receiving account is configured';end if;
 r:=private.marketplace_reference((regexp_match(coalesce(p_notes,''),'^Payment notification reference:[[:blank:]]*([A-Za-z0-9][A-Za-z0-9/-]{5,40})[[:blank:]]*$','im'))[1]);
 a:=((regexp_match(coalesce(p_notes,''),'^Verified received amount \(KSh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1])::numeric;
 if r is null or (v_dest->>'account_type' in ('mpesa_till','mpesa_paybill') and (r !~ '^[A-Z0-9]{10}$' or r !~ '[A-Z]' or r !~ '[0-9]')) or a is distinct from (d->>'amount_kes')::numeric or coalesce(a,0)<=0 or regexp_match(coalesce(p_notes,''),'^Payment recipient verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then
  raise exception 'Independently verify the exact official reference, expected received amount and receiving account';
 end if;
 if (d->>'requires_customer_match')::boolean and r is distinct from d->>'submitted_reference' then raise exception 'The official transaction code does not match the customer payment reference';end if;
 if (v_dest->>'legacy')::boolean and regexp_match(coalesce(p_notes,''),'^Original receiving account verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Historical order: independently confirm the original receiving account or request reconciliation';end if;
 perform private.marketplace_assert_reference_available(r,p_kind,p_order_id);
 insert into private.marketplace_reconciled_references(reference,payment_kind,record_id,amount_kes,account_snapshot,verified_by) values(r,p_kind,p_order_id,a,v_dest,auth.uid());
 perform private.require_payment_notice(p_kind,p_order_id,p_notes);
end $$;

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
  v_route_quote jsonb:='{}'::jsonb;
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
  v_cart_qty numeric;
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
  for v_item in select value from jsonb_array_elements(p_items) as cart(value) order by value->>'product_id',coalesce(value->>'variant_id','')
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
      select coalesce(sum((cart_item->>'quantity')::numeric),0) into v_cart_qty
      from jsonb_array_elements(p_items) cart_item
      where (cart_item->>'product_id')::uuid=v_product.id
        and nullif(cart_item->>'variant_id','')::uuid=v_variant.id;
      if v_variant.quantity_available < v_cart_qty then
        raise exception '% — % does not have enough stock',v_product.product_name,v_variant.variant_name;
      end if;
      v_seller_unit_price:=case when v_flash_active
        then least(v_variant.price_kes,v_product.flash_sale_price_kes)
        else v_variant.price_kes end;
      v_unit_price:=case when v_flash_active
        then least(v_variant.price_kes,v_product.flash_sale_price_kes) + (coalesce(v_variant.leogo_price_kes,v_variant.price_kes)-v_variant.price_kes)
        else coalesce(v_variant.leogo_price_kes,v_variant.price_kes) end;
    else
      select coalesce(sum((cart_item->>'quantity')::numeric),0) into v_cart_qty
      from jsonb_array_elements(p_items) cart_item where (cart_item->>'product_id')::uuid=v_product.id;
      if v_product.quantity_available < v_cart_qty then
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

  v_route_quote:=private.route_delivery_quote(p_items,p_county,p_delivery_zone,p_pickup_station_id);
  if exists(select 1 from public.delivery_pricing_routes where is_active) and v_route_quote->>'reason'='delivery_location_required' then raise exception 'Choose a valid delivery county'; end if;
  if coalesce((v_route_quote->>'applies')::boolean,false) then
    if coalesce((v_route_quote->>'has_local')::boolean,false) then
      v_route_quote:=v_route_quote||jsonb_build_object('delivery_fee_kes',(v_route_quote->>'delivery_fee_kes')::numeric-(v_route_quote->>'local_component_kes')::numeric+v_delivery,'local_component_kes',v_delivery);
    end if;
    v_delivery:=(v_route_quote->>'delivery_fee_kes')::numeric;
    v_distance_pricing_applied:=false; v_distance_km:=null; v_distance_fee_snapshot:=null; v_distance_origin_center:=null;
  end if;
  if coalesce((v_route_quote->>'applies')::boolean,false) then v_route_quote:=v_route_quote||jsonb_build_object('packages',private.route_package_snapshot(p_items)); end if;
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
    delivery_distance_km,distance_fee_snapshot_kes,distance_pricing_applied,distance_origin_center_id,route_delivery_snapshot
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
    v_distance_km,v_distance_fee_snapshot,v_distance_pricing_applied,v_distance_origin_center,case when coalesce((v_route_quote->>'applies')::boolean,false) then v_route_quote else null end
  )
  returning id into v_order_id;

  if v_delivery_campaign_id is not null then
    insert into public.leogo_delivery_subsidy_redemptions(order_id,campaign_id,funded_fee_kes)
    values(v_order_id,v_delivery_campaign_id,v_delivery_funded);
  end if;

  -- Create immutable order lines and reserve stock.
  for v_item in select value from jsonb_array_elements(p_items) as cart(value) order by value->>'product_id',coalesce(value->>'variant_id','')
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
    'route_delivery',case when coalesce((v_route_quote->>'applies')::boolean,false) then v_route_quote else null end,
    'grand_total_kes',v_total,
    'payment_status',v_payment_status
  );
end $function$
;
CREATE OR REPLACE FUNCTION public.customer_create_marketplace_order_v2(p_items jsonb, p_receiver_name text, p_contact_number text, p_delivery_zone text, p_county text DEFAULT NULL::text, p_sub_county text DEFAULT NULL::text, p_estate text DEFAULT NULL::text, p_landmark text DEFAULT NULL::text, p_location_link text DEFAULT NULL::text, p_pickup_station_id uuid DEFAULT NULL::uuid, p_payment_method text DEFAULT NULL::text, p_payment_message text DEFAULT NULL::text, p_use_reward_points boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_result jsonb;
  v_points jsonb;
  v_order public.marketplace_orders%rowtype;
  v_order_id uuid;
  v_call_method text;
begin
  if not coalesce(p_use_reward_points,false) and p_payment_method is null then
    raise exception 'Choose a payment method';
  end if;

  if p_payment_method is not null and p_payment_method not in ('till','paybill','cod') then
    raise exception 'Choose Till, Paybill or Cash on Delivery';
  end if;

  -- The existing locked order workflow remains the source of truth for product
  -- validation, stock reservation, fees, Seller sub-orders and notifications.
  -- If points may cover the full total, Till is used only as a temporary internal
  -- placeholder; the order is changed to payment_method=points atomically below.
  v_call_method:=coalesce(p_payment_method,'till');

  v_result:=public.customer_create_marketplace_order(
    p_items,
    p_receiver_name,
    p_contact_number,
    p_delivery_zone,
    p_county,
    p_sub_county,
    p_estate,
    p_landmark,
    p_location_link,
    p_pickup_station_id,
    v_call_method,
    p_payment_message
  );

  v_order_id:=(v_result->>'order_id')::uuid;
  v_points:=private.apply_reward_points_to_marketplace_order(
    v_order_id,
    coalesce(p_use_reward_points,false)
  );

  select * into v_order
  from public.marketplace_orders
  where id=v_order_id
  for update;

  if v_order.external_amount_due_kes>0 and p_payment_method is null then
    raise exception 'Your LEOGO Points do not cover the full order. Choose another payment method for the remaining KSh %',
      v_order.external_amount_due_kes;
  end if;

  if v_order.external_amount_due_kes>0
     and p_payment_method in ('till','paybill')
     and char_length(btrim(coalesce(p_payment_message,'')))<3 then
    raise exception 'Add the required payment confirmation for the remaining amount';
  end if;

  return v_result || jsonb_build_object(
    'reward_points_redeemed_kes',v_order.reward_points_redeemed_kes,
    'external_amount_due_kes',v_order.external_amount_due_kes,
    'payment_method',v_order.payment_method,
    'payment_status',v_order.payment_status
  );
end
$function$
;

-- Public v2 remains for existing clients; the current customer portal uses a persistent request key.
create function public.customer_create_marketplace_order_v3(p_items jsonb,p_receiver_name text,p_contact_number text,p_delivery_zone text,p_county text,p_sub_county text,p_estate text,p_landmark text,p_location_link text,p_pickup_station_id uuid,p_payment_method text,p_payment_message text,p_use_reward_points boolean,p_client_request_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); h text; prior private.marketplace_order_client_requests%rowtype; response jsonb; oid uuid; dest jsonb;
begin
 if u is null or p_client_request_id is null then raise exception 'Sign in and use a secure checkout request identifier';end if;
 h:=md5(jsonb_build_array(p_items,p_receiver_name,p_contact_number,p_delivery_zone,p_county,p_sub_county,p_estate,p_landmark,p_location_link,p_pickup_station_id,p_payment_method,p_payment_message,p_use_reward_points)::text);
 perform pg_advisory_xact_lock(hashtextextended(u::text||':'||p_client_request_id::text,94212));
 select * into prior from private.marketplace_order_client_requests where user_id=u and client_request_id=p_client_request_id;
 if found then
  if prior.request_hash<>h then raise exception 'Checkout request has changed. Refresh the order before submitting again';end if;
  return prior.response||jsonb_build_object('already_processed',true);
 end if;
 response:=public.customer_create_marketplace_order_v2(p_items,p_receiver_name,p_contact_number,p_delivery_zone,p_county,p_sub_county,p_estate,p_landmark,p_location_link,p_pickup_station_id,p_payment_method,p_payment_message,p_use_reward_points);
 oid:=(response->>'order_id')::uuid;
 select destination into dest from private.marketplace_order_payment_destinations where order_id=oid;
 response:=response||jsonb_build_object('payment_destination',dest);
 insert into private.marketplace_order_client_requests(user_id,client_request_id,request_hash,order_id,response) values(u,p_client_request_id,h,oid,response);
 return response;
end $$;

create function public.customer_resubmit_marketplace_payment(p_order_id uuid,p_payment_message text) returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.marketplace_orders%rowtype; d jsonb; r text;
begin
 select * into o from public.marketplace_orders where id=p_order_id and customer_id=auth.uid() for update;
 if not found then raise exception 'Order not found';end if;
 if o.payment_method not in ('till','paybill') or o.payment_status not in ('submitted','rejected') or o.order_status not in ('placed','processing') then raise exception 'Payment proof cannot be changed for this order';end if;
 d:=private.marketplace_payment_destination(o.id);
 r:=private.vh_payment_reference(p_payment_message,coalesce(d->>'account_type','mpesa_till'));
 if r is null or length(p_payment_message)>600 then raise exception 'Enter the official transaction reference or confirmation message';end if;
 update public.marketplace_orders set payment_message=btrim(p_payment_message),payment_status='submitted',payment_verified_at=null,payment_verified_by=null,updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'order_id',o.id);
end $$;

CREATE OR REPLACE FUNCTION public.admin_verify_marketplace_order_payment(p_order_id uuid, p_paid boolean, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_order public.marketplace_orders%rowtype;
begin
  if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required'; end if;
  select * into v_order from public.marketplace_orders where id=p_order_id for update;
  if not found then raise exception 'Order not found'; end if;
  if p_paid is null then raise exception 'Choose verify or reject';end if;
  if v_order.payment_status='verified_paid' then
    if p_paid then return jsonb_build_object('ok',true,'already_verified',true);end if;
    raise exception 'Verified payments cannot be rejected. Use the authorized reconciliation/refund workflow';
  end if;
  if v_order.order_status='cancelled' then raise exception 'Cancelled orders cannot be verified';end if;
  if v_order.payment_method='cod' then
    if not p_paid or v_order.payment_status<>'cod_paid' or v_order.order_status<>'delivered'
       or not exists(select 1 from public.marketplace_delivery_jobs j where j.order_id=v_order.id and j.status='delivered')
       or (v_order.delivery_zone='pickup' and not exists(select 1 from public.pickup_station_parcels p where p.order_id=v_order.id and p.status='handed_over'))
    then raise exception 'Reconcile COD only after authorized completed delivery and cash collection';end if;
  elsif v_order.payment_method not in ('till','paybill') or v_order.payment_status not in ('submitted','rejected') or v_order.order_status not in ('placed','processing') then
    raise exception 'This order payment cannot be changed in its current state';
  end if;
  if not p_paid and length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Provide a reason for rejecting payment';end if;
  if p_paid then perform private.marketplace_record_payment_evidence('marketplace_order',p_order_id,p_notes);end if;
  update public.marketplace_orders
  set payment_status=case when p_paid then 'verified_paid' else 'rejected' end,
      payment_verified_at=now(),payment_verified_by=(select auth.uid()),updated_at=now()
  where id=p_order_id;

  insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
  values(v_order.customer_id,'payment',
    case when p_paid then 'Order payment verified' else 'Order payment rejected' end,
    'Payment for order '||v_order.order_reference||case when p_paid then ' has been verified.' else ' could not be verified.' end,
    'marketplace_order',p_order_id,'order_payment_'||case when p_paid then 'verified' else 'rejected' end,
    'orders',jsonb_build_object('notes',p_notes)) on conflict do nothing;

  perform private.notify_partner(
    so.seller_id,'seller','order_payment_'||case when p_paid then 'verified' else 'rejected' end,
    case when p_paid then 'Order payment verified' else 'Order payment rejected' end,
    'Payment status changed for order '||v_order.order_reference||'.',
    'marketplace_order',p_order_id,'orders',
    jsonb_build_object('payment_status',case when p_paid then 'verified_paid' else 'rejected' end)
  ) from public.marketplace_seller_orders so where so.order_id=p_order_id;

  perform private.write_admin_audit(
    'order.payment.'||case when p_paid then 'verified' else 'rejected' end,
    'marketplace_order',p_order_id::text,to_jsonb(v_order),null,jsonb_build_object('notes',p_notes)
  );
  return jsonb_build_object('ok',true);
end $function$
;
CREATE OR REPLACE FUNCTION public.admin_review_cod_delivery_fee(p_order_id uuid, p_verified boolean, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_order public.marketplace_orders%rowtype; v_next text; v_notes text:=btrim(coalesce(p_notes,''));
begin
  if not private.is_leogo_admin('orders.payment_verify') then
    raise exception 'Payment verification permission required';
  end if;
  select * into v_order from public.marketplace_orders where id=p_order_id for update;
  if not found then raise exception 'Order not found'; end if;
  if p_verified is null or v_order.order_status in ('cancelled','delivered') then raise exception 'Delivery fee cannot be changed for this order';end if;
  if v_order.payment_method<>'cod' or (coalesce(v_order.delivery_fee_kes,0)+case when v_order.cod_upfront_service_fee_required then coalesce(v_order.service_fee_kes,0) else 0 end)<=0 then
    raise exception 'This order has no COD service and delivery-fee payment to review';
  end if;
  if v_order.cod_delivery_fee_status='verified' and p_verified then
    return jsonb_build_object('success',true,'status','verified','already_verified',true);
  end if;
  if v_order.cod_delivery_fee_status<>'submitted' or v_order.cod_delivery_fee_reference is null then
    raise exception 'Customer must submit a COD service and delivery-fee payment reference first';
  end if;
  if not p_verified and length(v_notes)<3 then
    raise exception 'Provide a reason for rejecting the service and delivery-fee payment';
  end if;
  if p_verified then perform private.marketplace_record_payment_evidence('cod_upfront',p_order_id,p_notes);end if;
  v_next:=case when p_verified then 'verified' else 'rejected' end;
  update public.marketplace_orders set
    cod_delivery_fee_status=v_next,
    cod_delivery_fee_reviewed_by=(select auth.uid()),
    cod_delivery_fee_reviewed_at=now(),
    cod_delivery_fee_review_notes=nullif(v_notes,''),
    updated_at=now()
  where id=p_order_id;

  perform private.write_admin_audit(
    case when p_verified then 'order.cod_delivery_fee.verified' else 'order.cod_delivery_fee.rejected' end,
    'marketplace_order',p_order_id::text,
    jsonb_build_object('cod_delivery_fee_status',v_order.cod_delivery_fee_status),
    jsonb_build_object('cod_delivery_fee_status',v_next),
    jsonb_build_object('delivery_fee_kes',v_order.delivery_fee_kes,'notes',v_notes)
  );

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
  values(
    v_order.customer_id,'payment',
    case when p_verified then 'COD upfront fees verified' else 'COD upfront fee proof rejected' end,
    'Order '||v_order.order_reference||': '||
      case when p_verified then 'Your service and delivery fees have been verified. LEOGO can proceed with dispatch.'
      else 'Your upfront-fee payment reference was rejected. '||v_notes||'. Please submit a valid reference.' end,
    'marketplace_order',p_order_id,
    case when p_verified then 'cod_upfront_verified' else 'cod_upfront_rejected' end,
    'orders',jsonb_build_object('notes',v_notes,'status',v_next)
  ) on conflict do nothing;
  return jsonb_build_object('success',true,'status',v_next,'order_id',p_order_id);
end;
$function$
;
CREATE OR REPLACE FUNCTION public.seller_update_order_status(p_seller_order_id uuid, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_so public.marketplace_seller_orders%rowtype;
  v_order public.marketplace_orders%rowtype;
begin
  if p_status not in ('received','packed_ready') then raise exception 'Unsupported Seller status. Rider pickup is controlled by assigned LEOGO staff.'; end if;
  select * into v_so from public.marketplace_seller_orders where id=p_seller_order_id and seller_id=v_uid for update;
  if not found then raise exception 'Seller order not found'; end if;
  select * into v_order from public.marketplace_orders where id=v_so.order_id for update;

  if v_order.order_status in ('cancelled','delivered') then raise exception 'This order is closed';end if;
  if v_order.payment_status not in ('verified_paid','cod_due','cod_paid') then raise exception 'Wait for payment verification before packing this order';end if;
  if p_status='received' and v_so.fulfilment_status<>'new' then raise exception 'Order must be new before receiving it'; end if;
  if p_status='received' and v_order.payment_status not in ('verified_paid','cod_due','cod_paid') then
    raise exception 'Wait for payment verification before receiving this prepaid order';
  end if;
  if p_status='packed_ready' and v_so.fulfilment_status<>'received' then raise exception 'Receive the order before marking it packed and ready'; end if;

  update public.marketplace_seller_orders set fulfilment_status=p_status,
    received_at=case when p_status='received' then now() else received_at end,
    packed_ready_at=case when p_status='packed_ready' then now() else packed_ready_at end,
    updated_at=now()
  where id=p_seller_order_id;

  update public.marketplace_orders set order_status='processing',updated_at=now()
  where id=v_so.order_id and order_status not in ('delivered','cancelled');

  insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
  values(v_order.customer_id,'order','Order update',
    'Order '||v_order.order_reference||' is now '||replace(p_status,'_',' ')||' for one Seller.',
    'marketplace_order',v_order.id,'order_'||p_status,'orders',jsonb_build_object('seller_order_id',p_seller_order_id,'status',p_status)) on conflict do nothing;

  return jsonb_build_object('ok',true,'status',p_status);
end $function$
;
CREATE OR REPLACE FUNCTION public.admin_assign_rider_to_order(p_order_id uuid, p_rider_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_order public.marketplace_orders%rowtype;
  v_rider public.leogo_staff%rowtype;
  v_job uuid;
  v_previous_rider uuid;
  v_previous_status text;
begin
  if not private.is_leogo_admin('delivery.manage')
     and not private.is_leogo_admin('orders.manage') then
    raise exception 'Delivery management permission required';
  end if;

  select *
  into v_order
  from public.marketplace_orders
  where id=p_order_id
  for update;

  if not found then raise exception 'Order not found'; end if;
  if v_order.payment_status not in ('verified_paid','cod_due','cod_paid') then raise exception 'Payment must be verified before assigning a rider';end if;
  if v_order.order_status in ('cancelled','delivered') then
    raise exception 'This order cannot be assigned for delivery';
  end if;

  select *
  into v_rider
  from public.leogo_staff
  where user_id=p_rider_id
    and staff_role='rider'
    and status='active'
    and availability_status<>'off_duty';

  if not found then raise exception 'Choose an active available LEOGO rider'; end if;

  select d.rider_id,d.status
  into v_previous_rider,v_previous_status
  from public.marketplace_delivery_jobs d
  where d.order_id=p_order_id
  for update;

  if v_previous_status not in ('awaiting_assignment','assigned','sorting_received','ready_for_dispatch') and v_previous_status is not null
      and not (exists(select 1 from public.sorting_parcels p where p.order_id=p_order_id and p.status='ready_for_last_mile')
       and not exists(select 1 from public.sorting_parcels p where p.order_id=p_order_id and p.status not in ('ready_for_last_mile','cancelled'))) then
    raise exception 'Rider custody has already started; use the authorized handoff workflow rather than resetting the job';
  end if;
  insert into public.marketplace_delivery_jobs(
    order_id,rider_id,status,assigned_at,assigned_by,updated_at
  )
  values(
    p_order_id,p_rider_id,'assigned',now(),(select auth.uid()),now()
  )
  on conflict(order_id) do update
  set rider_id=excluded.rider_id,
      status='assigned',
      assigned_at=now(),
      assigned_by=(select auth.uid()),
      updated_at=now()
  returning id into v_job;

  if v_previous_rider is distinct from p_rider_id then
    insert into public.partner_notifications(
      user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
    )
    values(
      p_rider_id,'transport','delivery_assigned','Delivery assigned',
      'You have been assigned order '||v_order.order_reference||'. Open Rider Jobs to view pickup and customer delivery details.',
      'marketplace_delivery_job',v_job,'rider_jobs',
      jsonb_build_object('order_id',p_order_id,'order_reference',v_order.order_reference)
    );

    if v_previous_rider is not null then
      insert into public.partner_notifications(
        user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
      )
      values(
        v_previous_rider,'transport','delivery_reassigned','Delivery reassigned',
        'Order '||v_order.order_reference||' has been reassigned by LEOGO Admin and is no longer assigned to you.',
        'marketplace_delivery_job',v_job,'rider_jobs',
        jsonb_build_object('order_id',p_order_id,'order_reference',v_order.order_reference)
      );
    end if;
  end if;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  values(
    v_order.customer_id,'delivery','Rider assigned',
    'LEOGO rider '||v_rider.display_name||' has been assigned to order '||v_order.order_reference||'.',
    'marketplace_delivery_job',v_job,'delivery_assigned','orders',
    jsonb_build_object('rider_name',v_rider.display_name,'rider_id',p_rider_id)
  )
  on conflict(user_id,source_type,source_id,event_key)
  where source_id is not null
  do update set
    title=excluded.title,
    message=excluded.message,
    metadata=excluded.metadata,
    read_at=null,
    created_at=now();

  perform private.notify_partner(
    so.seller_id,'seller','delivery_assigned','Rider assigned',
    'LEOGO rider '||v_rider.display_name||' has been assigned to order '||v_order.order_reference||'.',
    'marketplace_delivery_job',v_job,'orders',
    jsonb_build_object('rider_name',v_rider.display_name,'rider_id',p_rider_id)
  )
  from public.marketplace_seller_orders so
  where so.order_id=p_order_id;

  perform private.write_admin_audit(
    case when v_previous_rider is null then 'delivery.rider.assigned' else 'delivery.rider.reassigned' end,
    'marketplace_delivery_job',
    v_job::text,
    jsonb_build_object('rider_id',v_previous_rider,'status',v_previous_status),
    jsonb_build_object('order_id',p_order_id,'rider_id',p_rider_id,'rider_name',v_rider.display_name)
  );

  return jsonb_build_object(
    'ok',true,
    'delivery_job_id',v_job,
    'rider_name',v_rider.display_name,
    'reassigned',v_previous_rider is not null
  );
end
$function$
;
CREATE OR REPLACE FUNCTION public.rider_update_delivery_status_v3(p_delivery_job_id uuid, p_status text, p_note text DEFAULT NULL::text, p_cod_payment_confirmed boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_job public.marketplace_delivery_jobs%rowtype;
  v_order public.marketplace_orders%rowtype;
  v_parcel public.pickup_station_parcels%rowtype;
  v_station_name text;
  v_title text;
  v_message text;
begin
  if p_status not in ('picked_up','arrived_sorting_center','on_the_way','delivered_to_pickup_station','delivered') then
    raise exception 'Unsupported delivery status';
  end if;

  if not exists(
    select 1
    from public.leogo_staff ls
    where ls.user_id=v_uid
      and ls.staff_role='rider'
      and ls.status='active'
  ) then
    raise exception 'Active LEOGO Rider account required';
  end if;

  select * into v_job
  from public.marketplace_delivery_jobs d
  where d.id=p_delivery_job_id
    and d.rider_id=v_uid
  for update;

  if not found then
    raise exception 'Delivery job not found';
  end if;

  select * into v_order
  from public.marketplace_orders o
  where o.id=v_job.order_id
  for update;

  if v_order.order_status in ('cancelled','delivered') then raise exception 'Order is already closed';end if;
  if v_order.payment_status not in ('verified_paid','cod_due','cod_paid') then raise exception 'Payment is not verified';end if;
  if p_status='picked_up' then
    if v_job.status<>'assigned' then
      raise exception 'Job must be assigned before pickup';
    end if;

    if exists(
      select 1
      from public.marketplace_seller_orders so
      where so.order_id=v_job.order_id
        and so.fulfilment_status not in ('packed_ready','handed_to_rider','delivered')
    ) then
      raise exception 'One or more Seller portions are not packed and ready yet';
    end if;

    update public.marketplace_seller_orders so
    set fulfilment_status='handed_to_rider',
        handed_to_rider_at=coalesce(so.handed_to_rider_at,now()),
        updated_at=now()
    where so.order_id=v_job.order_id
      and so.fulfilment_status='packed_ready';

    v_title := 'Order picked up';
    v_message := 'Order '||v_order.order_reference||' has been picked up from the Seller and is heading to the LEOGO Sorting Center.';

  elsif p_status='arrived_sorting_center' then
    if v_job.status<>'picked_up' then
      raise exception 'Mark the order picked up before arriving at the sorting center';
    end if;

    v_title := 'Order arrived at LEOGO Sorting Center';
    v_message := 'Order '||v_order.order_reference||' has arrived at the LEOGO Sorting Center and is awaiting receipt confirmation.';

  elsif p_status='on_the_way' then
    if v_job.status<>'ready_for_dispatch' then
      raise exception 'Order must be marked ready for dispatch at the LEOGO Sorting Center first';
    end if;

    v_title := 'Order dispatched';
    if v_order.delivery_zone='pickup' then
      v_message := 'Order '||v_order.order_reference||' has left the LEOGO Sorting Center and is on the way to the selected Pickup Station.';
    else
      v_message := 'Order '||v_order.order_reference||' has left the LEOGO Sorting Center and is on the way to the customer.';
    end if;

  elsif p_status='delivered_to_pickup_station' then
    if v_order.delivery_zone<>'pickup' or v_order.pickup_station_id is null then
      raise exception 'This order is not a Pickup Station delivery';
    end if;
    if v_job.status<>'on_the_way' then
      raise exception 'Start delivery before marking arrival at the Pickup Station';
    end if;

    select ps.station_name into v_station_name
    from public.pickup_stations ps
    where ps.id=v_order.pickup_station_id;

    select * into v_parcel
    from public.pickup_station_parcels p
    where p.order_id=v_order.id
    for update;

    if not found then
      raise exception 'Pickup Station parcel record was not found';
    end if;
    if v_parcel.pickup_station_id<>v_order.pickup_station_id then
      raise exception 'Pickup Station assignment does not match the order';
    end if;
    if v_parcel.status in ('received','handed_over') then
      raise exception 'This Pickup Station has already confirmed receipt of the parcel';
    end if;

    update public.pickup_station_parcels p
    set status='arrived_pending_receipt',
        arrived_at=coalesce(p.arrived_at,now()),
        arrived_by_rider_id=v_uid,
        last_notes=coalesce(nullif(btrim(coalesce(p_note,'')),''),p.last_notes),
        updated_at=now()
    where p.id=v_parcel.id
    returning * into v_parcel;

    insert into public.pickup_station_parcel_events(
      pickup_station_id,parcel_id,order_id,event_type,parcel_reference,actor_user_id,notes
    ) values (
      v_order.pickup_station_id,
      v_parcel.id,
      v_order.id,
      'rider_delivered_to_station',
      v_order.order_reference,
      v_uid,
      coalesce(
        nullif(btrim(coalesce(p_note,'')),''),
        'Rider delivered parcel to the Pickup Station. Waiting for Pickup Station Partner receipt confirmation.'
      )
    );

    insert into public.partner_notifications(
      user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
    )
    select
      pa.user_id,
      'pickup_station',
      'parcel_arrived_pending_receipt',
      'Parcel delivered — confirm receipt',
      'Rider delivered order '||v_order.order_reference||' to '||coalesce(v_station_name,'your Pickup Station')||'. Scan or enter the order and confirm receipt with the required parcel photo.',
      'pickup_station_parcel',
      v_parcel.id,
      'parcels',
      jsonb_build_object(
        'order_id',v_order.id,
        'order_reference',v_order.order_reference,
        'parcel_status','arrived_pending_receipt'
      )
    from public.pickup_station_partner_accounts pa
    where pa.pickup_station_id=v_order.pickup_station_id
      and pa.status='active';

    v_title := 'Parcel delivered to Pickup Station';
    v_message := 'Order '||v_order.order_reference||' has been delivered by the Rider to '||coalesce(v_station_name,'the selected Pickup Station')||' and is awaiting the station partner receipt confirmation.';

  else
    if v_order.delivery_zone='pickup' then
      raise exception 'Pickup Station orders are completed by the Pickup Station Partner, not by the Rider';
    end if;
    if v_job.status<>'on_the_way' then
      raise exception 'Mark the order on the way before delivered';
    end if;

    if v_order.payment_method='cod'
       and v_order.payment_status not in ('cod_paid','verified_paid')
       and coalesce(p_cod_payment_confirmed,false)=false then
      raise exception 'Confirm that full COD payment has been collected before handing over the order';
    end if;

    v_title := 'Order delivered';
    v_message := 'Order '||v_order.order_reference||' has been delivered.';
  end if;

  update public.marketplace_delivery_jobs d
  set status=p_status,
      picked_up_at=case when p_status='picked_up' then coalesce(d.picked_up_at,now()) else d.picked_up_at end,
      arrived_sorting_center_at=case when p_status='arrived_sorting_center' then coalesce(d.arrived_sorting_center_at,now()) else d.arrived_sorting_center_at end,
      on_the_way_at=case when p_status='on_the_way' then coalesce(d.on_the_way_at,now()) else d.on_the_way_at end,
      delivered_to_pickup_station_at=case when p_status='delivered_to_pickup_station' then coalesce(d.delivered_to_pickup_station_at,now()) else d.delivered_to_pickup_station_at end,
      delivered_at=case when p_status='delivered' then coalesce(d.delivered_at,now()) else d.delivered_at end,
      rider_notes=coalesce(nullif(btrim(coalesce(p_note,'')),''),d.rider_notes),
      updated_at=now()
  where d.id=p_delivery_job_id;

  update public.marketplace_orders o
  set order_status=case when p_status='delivered' then 'delivered' else 'with_rider' end,
      delivered_at=case when p_status='delivered' then coalesce(o.delivered_at,now()) else o.delivered_at end,
      payment_status=case
        when p_status='delivered' and o.payment_method='cod' then 'cod_paid'
        else o.payment_status
      end,
      updated_at=now()
  where o.id=v_job.order_id;

  if p_status='delivered' then
    update public.marketplace_seller_orders so
    set fulfilment_status='delivered',
        delivered_at=coalesce(so.delivered_at,now()),
        updated_at=now()
    where so.order_id=v_job.order_id
      and so.fulfilment_status<>'cancelled';
  end if;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  values(
    v_order.customer_id,'delivery',v_title,v_message,
    'marketplace_delivery_job',p_delivery_job_id,'delivery_'||p_status,'orders',
    jsonb_build_object('status',p_status)
  )
  on conflict(user_id,source_type,source_id,event_key)
  where source_id is not null
  do update set
    title=excluded.title,
    message=excluded.message,
    metadata=excluded.metadata,
    read_at=null,
    created_at=now();

  perform private.notify_partner(
    so.seller_id,'seller','delivery_'||p_status,v_title,v_message,
    'marketplace_delivery_job',p_delivery_job_id,'orders',
    jsonb_build_object('status',p_status)
  )
  from public.marketplace_seller_orders so
  where so.order_id=v_job.order_id;

  return jsonb_build_object(
    'ok',true,
    'status',p_status,
    'order_id',v_job.order_id,
    'pickup_station_pending_receipt',p_status='delivered_to_pickup_station'
  );
end
$function$
;

-- Old reachable RPC names remain compatible but are routed through the guarded current lifecycle.
create or replace function public.rider_update_delivery_status(p_delivery_job_id uuid,p_status text,p_note text default null) returns jsonb language sql security definer set search_path='' as $$
 select public.rider_update_delivery_status_v3(p_delivery_job_id,p_status,p_note,false)
$$;
create or replace function public.rider_update_delivery_status_v2(p_delivery_job_id uuid,p_status text,p_note text default null,p_cod_payment_confirmed boolean default false) returns jsonb language sql security definer set search_path='' as $$
 select public.rider_update_delivery_status_v3(p_delivery_job_id,p_status,p_note,p_cod_payment_confirmed)
$$;
create or replace function public.customer_confirm_order_delivered(p_order_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.marketplace_orders%rowtype;
begin
 select * into o from public.marketplace_orders where id=p_order_id and customer_id=auth.uid() for update;
 if not found then raise exception 'Order not found';end if;
 if o.order_status<>'delivered' or o.payment_status not in ('verified_paid','cod_paid')
 or not exists(select 1 from public.marketplace_delivery_jobs j where j.order_id=o.id and j.status='delivered')
 or (o.delivery_zone='pickup' and not exists(select 1 from public.pickup_station_parcels p where p.order_id=o.id and p.status='handed_over'))
 or exists(select 1 from public.sorting_parcels p where p.order_id=o.id and p.status not in ('delivered','cancelled')) then
   raise exception 'Await verified Rider or Pickup Station handover before confirming receipt';
 end if;
 -- Confirmation acknowledges existing verified handover: it must never create payment or settlement eligibility.
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(o.customer_id,'order','Delivery confirmed','You confirmed receipt of order '||o.order_reference||'.','marketplace_order',o.id,'customer_receipt_acknowledged','orders','{}'::jsonb) on conflict do nothing;
 return jsonb_build_object('ok',true,'order_id',o.id);
end $$;
CREATE OR REPLACE FUNCTION private.marketplace_pickup_handover(p_code text, p_handover_photo_path text, p_customer_id_number text, p_notes text, p_cod_payment_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_station uuid := private.pickup_partner_station_id();
  v_order_id uuid := private.pickup_resolve_order_for_partner(p_code);
  v_order public.marketplace_orders%rowtype;
  v_parcel public.pickup_station_parcels%rowtype;
  v_station_name text;
  v_earning numeric := private.pickup_handled_parcel_earning();
  v_photo text := nullif(btrim(coalesce(p_handover_photo_path,'')),'');
  v_customer_id text := nullif(btrim(coalesce(p_customer_id_number,'')),'');
begin
  if v_station is null then
    raise exception 'Your account is not assigned to an active Pickup Station';
  end if;
  if v_photo is null then
    raise exception 'A handover photo is required before releasing the parcel';
  end if;
  if v_customer_id is null or char_length(v_customer_id)<4 or char_length(v_customer_id)>40 then
    raise exception 'Enter a valid customer ID number before releasing the parcel';
  end if;
  if not exists(
    select 1
    from storage.objects so
    where so.bucket_id='pickup-station-proof'
      and so.name=v_photo
      and (storage.foldername(so.name))[1]=v_uid::text
  ) then
    raise exception 'The handover photo could not be verified. Take the photo again';
  end if;

  select * into v_order
  from public.marketplace_orders
  where id=v_order_id
  for update;

  select * into v_parcel
  from public.pickup_station_parcels
  where order_id=v_order_id
  for update;

  select station_name into v_station_name
  from public.pickup_stations
  where id=v_station;

  if v_parcel.status='handed_over' then
    raise exception 'This parcel has already been handed over';
  end if;
  if v_parcel.status<>'received' then
    raise exception 'Receive this parcel at the Pickup Station before handing it over';
  end if;
  if v_order.order_status in ('cancelled','delivered') then raise exception 'Order is already closed';end if;
  if v_order.payment_method='cod' and v_order.payment_status='cod_due' and not coalesce(p_cod_payment_confirmed,false) then
    raise exception 'Confirm collection of the remaining COD payment before handover';
  end if;
  if v_order.payment_status not in ('verified_paid','cod_due','cod_paid') then
    raise exception 'Payment is not verified. Do not hand over this parcel yet';
  end if;

  update public.pickup_station_parcels
  set status='handed_over',
      handed_over_at=now(),
      handed_over_by=v_uid,
      handover_photo_path=v_photo,
      handover_customer_id_number=v_customer_id,
      earnings_amount_kes=v_earning,
      last_notes=nullif(btrim(coalesce(p_notes,'')),''),
      updated_at=now()
  where id=v_parcel.id
  returning * into v_parcel;

  update public.marketplace_delivery_jobs
  set status='delivered',
      delivered_at=coalesce(delivered_at,now()),
      updated_at=now()
  where order_id=v_order.id
    and status not in ('cancelled','failed');

  update public.marketplace_orders
  set order_status='delivered',
      delivered_at=coalesce(delivered_at,now()),
      payment_status=case when payment_status='cod_due' then 'cod_paid' else payment_status end,
      updated_at=now()
  where id=v_order.id;

  update public.marketplace_seller_orders
  set fulfilment_status='delivered',
      delivered_at=coalesce(delivered_at,now()),
      updated_at=now()
  where order_id=v_order.id
    and fulfilment_status<>'cancelled';

  insert into public.pickup_station_parcel_events(
    pickup_station_id,parcel_id,order_id,event_type,parcel_reference,actor_user_id,notes
  ) values (
    v_station,v_parcel.id,v_order.id,'handed_over',v_order.order_reference,v_uid,
    coalesce(
      nullif(btrim(coalesce(p_notes,'')),''),
      'Parcel handed over with customer ID and photo evidence. Station earning: KSh '||v_earning::text||'.'
    )
  );

  perform private.pickup_notify_order_parties(
    v_order.id,'handed_over',coalesce(v_station_name,'Pickup Station')
  );

  perform private.write_admin_audit(
    'pickup.parcel.handed_over','marketplace_order',v_order.id::text,
    null,
    jsonb_build_object(
      'order_reference',v_order.order_reference,
      'pickup_station_id',v_station,
      'parcel_status','handed_over',
      'delivery_status','delivered',
      'earnings_amount_kes',v_parcel.earnings_amount_kes,
      'handover_photo_recorded',true,
      'customer_id_recorded',true
    ),
    jsonb_build_object('actor_role','pickup_station_partner')
  );

  return jsonb_build_object(
    'ok',true,
    'order_id',v_order.id,
    'order_reference',v_order.order_reference,
    'status','handed_over',
    'delivery_status','delivered',
    'earnings_amount_kes',v_parcel.earnings_amount_kes,
    'handover_photo_recorded',true,
    'customer_id_recorded',true
  );
end
$function$
;

create or replace function public.pickup_partner_handover_parcel(p_code text,p_handover_photo_path text,p_customer_id_number text,p_notes text default null) returns jsonb language sql security definer set search_path='' as $$
 select private.marketplace_pickup_handover(p_code,p_handover_photo_path,p_customer_id_number,p_notes,false)
$$;
create function public.pickup_partner_handover_parcel_v2(p_code text,p_handover_photo_path text,p_customer_id_number text,p_notes text,p_cod_payment_confirmed boolean) returns jsonb language sql security definer set search_path='' as $$
 select private.marketplace_pickup_handover(p_code,p_handover_photo_path,p_customer_id_number,p_notes,p_cod_payment_confirmed)
$$;
CREATE OR REPLACE FUNCTION public.admin_record_seller_settlement(p_seller_id uuid, p_account_id uuid, p_amount_kes numeric, p_reference text, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_account public.seller_settlement_accounts%rowtype; v_id uuid:=gen_random_uuid(); v_available numeric; v_reference text:=private.marketplace_reference(p_reference); v_destination jsonb;
begin

  -- LEOGO-SETTLEMENT-LOCK-V1: serialize requests and payouts for the same partner
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('LEOGO-SETTLEMENT:seller:'||(p_seller_id)::text,0));  if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required'; end if;
  if coalesce(p_amount_kes,0)<=0 then raise exception 'Settlement amount must be greater than zero'; end if;
  if v_reference is null then raise exception 'Enter the official transfer reference (6–41 characters)';end if;
  select * into v_account from public.seller_settlement_accounts
  where id=p_account_id and seller_id=p_seller_id and status='approved';
  if not found then raise exception 'Choose an approved settlement account for this Seller'; end if;

  v_available:=private.partner_available_balance('seller',p_seller_id);
  if p_amount_kes>v_available then raise exception 'Settlement exceeds available balance of KSh %',to_char(v_available,'FM999,999,999,990.00'); end if;

  perform private.marketplace_assert_reference_available(v_reference,'seller_settlement',v_id);
  v_destination:=to_jsonb(v_account)-'admin_notes'-'reviewed_by'-'created_at'-'updated_at';
  insert into private.marketplace_reconciled_references(reference,payment_kind,record_id,amount_kes,account_snapshot,verified_by) values(v_reference,'seller_settlement',v_id,round(p_amount_kes,2),v_destination,auth.uid());
  insert into public.seller_settlements(
    id,seller_id,settlement_account_id,amount_kes,settlement_reference,status,paid_at,processed_by,notes,destination_snapshot
  ) values(
    v_id,p_seller_id,p_account_id,round(p_amount_kes,2),v_reference,'paid',now(),auth.uid(),
    nullif(btrim(coalesce(p_notes,'')),''),
    jsonb_build_object('account_type',v_account.account_type,'account_name',v_account.account_name,'phone_number',v_account.phone_number,
      'till_number',v_account.till_number,'paybill_number',v_account.paybill_number,'account_number',v_account.account_number,
      'bank_name',v_account.bank_name,'bank_branch',v_account.bank_branch)
  ) returning id into v_id;

  perform private.write_admin_audit('seller.settlement.paid','seller_settlement',v_id::text,null,
    jsonb_build_object('seller_id',p_seller_id,'amount_kes',round(p_amount_kes,2),'reference',btrim(p_reference)),
    jsonb_build_object('settlement_account_id',p_account_id,'manual_admin_settlement',true));
  perform private.notify_partner(p_seller_id,'seller','settlement_paid','Seller settlement completed',
    'LEOGO recorded a Seller settlement of KSh '||to_char(p_amount_kes,'FM999,999,999,990.00')||' with reference '||btrim(p_reference)||'.',
    'seller_settlement',v_id,'settlements',jsonb_build_object('amount_kes',round(p_amount_kes,2),'reference',btrim(p_reference)));
  return v_id;
end $function$
;

-- Prevent direct access to private helpers; only the authenticated portal entry points are callable.
revoke execute on function private.marketplace_capture_payment_destination(),private.marketplace_payment_destination(uuid),private.marketplace_upfront_fee(public.marketplace_orders),private.marketplace_reference(text),private.marketplace_reference_matches(text,text),private.marketplace_review_details(uuid,text),private.marketplace_assert_reference_available(text,text,uuid),private.marketplace_guard_evidence_reference(),private.marketplace_record_payment_evidence(text,uuid,text),private.marketplace_pickup_handover(text,text,text,text,boolean) from public,anon,authenticated;
revoke execute on function public.customer_list_marketplace_payment_destinations(),public.admin_get_marketplace_payment_review(uuid,text),public.customer_create_marketplace_order_v3(jsonb,text,text,text,text,text,text,text,text,uuid,text,text,boolean,uuid),public.customer_resubmit_marketplace_payment(uuid,text),public.pickup_partner_handover_parcel_v2(text,text,text,text,boolean) from public,anon;
grant execute on function public.customer_list_marketplace_payment_destinations(),public.admin_get_marketplace_payment_review(uuid,text),public.customer_create_marketplace_order_v3(jsonb,text,text,text,text,text,text,text,text,uuid,text,text,boolean,uuid),public.customer_resubmit_marketplace_payment(uuid,text),public.pickup_partner_handover_parcel_v2(text,text,text,text,boolean) to authenticated;
