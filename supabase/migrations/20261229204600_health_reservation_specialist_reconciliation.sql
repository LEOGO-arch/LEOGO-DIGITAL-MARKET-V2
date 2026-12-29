-- Health-only order-first payment, specialist licensing and exact reconciliation.
-- No existing records, financial settings or payment routes are modified.
alter table public.health_medicine_orders add column if not exists reservation_key uuid,
 add column if not exists reservation_expires_at timestamptz,
 add column if not exists payment_destination jsonb;
alter table public.health_medicine_orders drop constraint health_medicine_orders_payment_status_check;
alter table public.health_medicine_orders add constraint health_medicine_orders_payment_status_check
 check (payment_status in ('awaiting_payment','submitted','verified_paid','cod_due','cod_paid','rejected'));
create unique index health_order_client_reservation_unique on public.health_medicine_orders(customer_id,reservation_key) where reservation_key is not null;
alter table public.health_specialist_bookings add column if not exists reservation_expires_at timestamptz,
 add column if not exists payment_destination jsonb, add column if not exists duration_snapshot_minutes integer,
 add column if not exists refund_status text not null default 'not_required' check(refund_status in ('not_required','pending','recorded')),
 add column if not exists customer_confirmed_at timestamptz, add column if not exists refund_reference text;
alter table public.health_specialist_bookings drop constraint health_specialist_bookings_payment_status_check;
alter table public.health_specialist_bookings add constraint health_specialist_bookings_payment_status_check check(payment_status in ('awaiting_payment','submitted','verified_paid','rejected'));
alter table public.health_specialist_bookings drop constraint health_specialist_bookings_booking_status_check;
alter table public.health_specialist_bookings add constraint health_specialist_bookings_booking_status_check check(booking_status in ('awaiting_payment_verification','requested','accepted','awaiting_customer_confirmation','declined','completed','cancelled'));
create table private.health_specialist_credentials(
 provider_id uuid primary key references public.health_medicine_accounts(user_id),
 registration text not null, regulatory_body text not null, valid_until date not null,
 verified_at timestamptz not null default now(), verified_by uuid not null,
 application_approved_at timestamptz not null, regulatory_document_path text not null,
 qualification_document_path text not null, verification_note text not null, revoked_at timestamptz);
alter table private.health_specialist_credentials enable row level security;
revoke all on private.health_specialist_credentials from public,anon,authenticated;
create table private.health_receipt_reconciliations(
 kind text not null, record_id uuid not null, reference text not null unique,
 amount_kes numeric not null check(amount_kes>0), destination text not null, payer text not null,
 verified_by uuid not null, verified_at timestamptz not null default now(),
 primary key(kind,record_id));
alter table private.health_receipt_reconciliations enable row level security;
revoke all on private.health_receipt_reconciliations from public,anon,authenticated;

create function private.health_payment_destination(p_function text,p_method text default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare d jsonb;
begin
 select jsonb_build_object('id',p.id,'account_type',p.account_type,'business_name',p.business_name,
 'number',case p.account_type when 'mpesa_till' then p.till_number when 'mpesa_paybill' then p.paybill_number end,
 'account_number',case when p.account_type='mpesa_paybill' then p.account_number end,
 'verification_key',case p.account_type when 'mpesa_till' then p.till_number when 'mpesa_paybill' then p.paybill_number||'/'||p.account_number end)
 into d from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id
 where a.function_code=p_function and p.status='active' and p.account_type in ('mpesa_till','mpesa_paybill')
 and (p_method is null or p_method='cod' or (p_method='till' and p.account_type='mpesa_till') or (p_method='paybill' and p.account_type='mpesa_paybill'));
 if d is null or nullif(d->>'verification_key','') is null then raise exception 'Official Health payment destination unavailable; do not pay';end if;
 return d;
end $$;
revoke all on function private.health_payment_destination(text,text) from public,anon,authenticated;

create function private.health_reference(p text) returns text language sql immutable set search_path='' as $$
 select private.marketplace_reference(split_part(regexp_replace(btrim(coalesce(p,'')),'[[:space:]]+',' ','g'),' ',1))
$$;
revoke all on function private.health_reference(text) from public,anon,authenticated;

create function private.health_reconcile_receipt(p_kind text,p_id uuid,p_expected numeric,p_destination jsonb,p_message text,p_notes text) returns void
language plpgsql security definer set search_path='' as $$
declare r text; a text; d text; payer text;
begin
 if auth.uid() is null or not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 r:=private.marketplace_reference((regexp_match(coalesce(p_notes,''),'^Payment notification reference:[[:blank:]]*([^

]+)$','im'))[1]);
 a:=(regexp_match(coalesce(p_notes,''),'^Verified amount KES:[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1];
 d:=btrim((regexp_match(coalesce(p_notes,''),'^Verified destination:[[:blank:]]*([^

]+)$','im'))[1]);
 payer:=btrim((regexp_match(coalesce(p_notes,''),'^Verified original payer:[[:blank:]]*([^

]+)$','im'))[1]);
 if r is null or r is distinct from private.health_reference(p_message) then raise exception 'Independent receipt reference must match the submitted transaction reference';end if;
 if a is null or a::numeric<>p_expected or p_expected<=0 then raise exception 'Exact independently verified amount required: KSh %',p_expected;end if;
 if p_destination is null or d is distinct from p_destination->>'verification_key' then raise exception 'Verify the actual receiving account against the reserved payment destination';end if;
 if payer is null or payer !~ '^\+254[17][0-9]{8}$' then raise exception 'Record independently verified original M-Pesa payer in +254 format';end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.payment_verification_evidence e where private.marketplace_reference(e.notification_reference)=r and (e.payment_kind,e.payment_record_id) is distinct from (p_kind,p_id))
 or exists(select 1 from private.health_financial_records f where private.marketplace_reference(f.reference)=r) or exists(select 1 from public.health_specialist_bookings b where b.refund_reference=r) then raise exception 'This transaction is already reconciled';end if;
 insert into private.health_receipt_reconciliations(kind,record_id,reference,amount_kes,destination,payer,verified_by) values(p_kind,p_id,r,p_expected,d,payer,auth.uid());
 perform private.require_payment_notice(p_kind,p_id,p_notes);
end $$;
revoke all on function private.health_reconcile_receipt(text,uuid,numeric,jsonb,text,text) from public,anon,authenticated;
create function private.guard_health_receipt_reuse() returns trigger language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(new.notification_reference);
begin
 if r is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.health_receipt_reconciliations h where h.reference=r and (h.kind,h.record_id) is distinct from (new.payment_kind,new.payment_record_id)) then raise exception 'Receipt already reconciled by Health';end if;
 return new;
end $$;
revoke all on function private.guard_health_receipt_reuse() from public,anon,authenticated;
create trigger guard_health_receipt_reuse before insert on private.payment_verification_evidence for each row execute function private.guard_health_receipt_reuse();

create function private.health_expire_order(p_id uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare o public.health_medicine_orders%rowtype;i record;
begin
 select * into o from public.health_medicine_orders where id=p_id for update;
 if not found or o.order_status<>'placed' or o.payment_status<>'awaiting_payment' or o.reservation_expires_at is null or o.reservation_expires_at>now() then return false;end if;
 for i in select product_id,sum(quantity) quantity from public.health_medicine_order_items where order_id=o.id group by product_id order by product_id loop
 update public.health_medicine_products set quantity_available=quantity_available+i.quantity,
 availability_status=case when availability_status='out_of_stock' and approval_status='approved' then 'available' else availability_status end,updated_at=now() where id=i.product_id;end loop;
 update public.health_medicine_orders set order_status='cancelled',cancelled_at=now(),updated_at=now() where id=o.id;
 return true;
end $$;
revoke all on function private.health_expire_order(uuid) from public,anon,authenticated;
create function private.health_release_expired_orders() returns void language plpgsql security definer set search_path='' as $$
declare i record;
begin
 if not pg_try_advisory_xact_lock(936301291) then return;end if;
 for i in select id from public.health_medicine_orders where order_status='placed' and payment_status='awaiting_payment' and reservation_expires_at<=now() order by id for update skip locked loop
 perform private.health_expire_order(i.id);end loop;
end $$;
revoke all on function private.health_release_expired_orders() from public,anon,authenticated;

create function public.customer_submit_health_order_payment(p_order_id uuid,p_payment_message text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare o public.health_medicine_orders%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 if private.health_reference(p_payment_message) is null then raise exception 'Enter the official M-Pesa transaction reference or complete message';end if;
 select * into o from public.health_medicine_orders where id=p_order_id and customer_id=auth.uid() for update;
 if not found or o.reservation_key is null then raise exception 'Health reservation not found';end if;
 if o.payment_status not in ('awaiting_payment','rejected') and not (o.payment_method='cod' and o.cod_delivery_fee_status='rejected') then raise exception 'Payment already submitted or reconciled';end if;
 perform private.health_expire_order(o.id);select * into o from public.health_medicine_orders where id=o.id;
 if o.order_status not in ('placed','cancelled') then raise exception 'Reservation cannot accept payment';end if;
 if o.payment_method='cod' and o.delivery_fee_kes<=0 then raise exception 'No upfront payment is required';end if;
 update public.health_medicine_orders set payment_message=btrim(p_payment_message),
 payment_status=case when o.payment_method='cod' then 'cod_due' else 'submitted' end,
 cod_delivery_fee_reference=case when o.payment_method='cod' then btrim(p_payment_message) else null end,
 cod_delivery_fee_status=case when o.payment_method='cod' then 'submitted' else 'not_required' end,
 cod_delivery_fee_submitted_at=case when o.payment_method='cod' then now() else null end,updated_at=now() where id=o.id;
 return jsonb_build_object('ok',true,'expired',o.order_status='cancelled');
end $$;
revoke all on function public.customer_submit_health_order_payment(uuid,text) from public,anon;
grant execute on function public.customer_submit_health_order_payment(uuid,text) to authenticated;

CREATE OR REPLACE FUNCTION public.customer_create_health_medicine_order(p_items jsonb, p_receiver_name text, p_contact_number text, p_delivery_zone text, p_county text DEFAULT NULL::text, p_sub_county text DEFAULT NULL::text, p_estate text DEFAULT NULL::text, p_landmark text DEFAULT NULL::text, p_location_link text DEFAULT NULL::text, p_pickup_station_id uuid DEFAULT NULL::uuid, p_payment_method text DEFAULT NULL::text, p_payment_message text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_order_id uuid;
  v_ref text;
  v_item jsonb;
  v_product public.health_medicine_products%rowtype;
  v_provider uuid:=null;
  v_qty numeric;
  v_subtotal numeric:=0;
  v_service numeric:=0;
  v_pickup numeric:=0;
  v_delivery numeric:=0;
  v_total numeric:=0;
  v_payment_status text;
  v_prescription_required boolean:=false;
  v_review_id uuid;
  v_review private.health_prescription_reviews%rowtype;
  v_rx_cart jsonb;
  v_key uuid:=nullif(p_items->0->>'reservation_key','')::uuid;
  v_dest jsonb;
  v_existing public.health_medicine_orders%rowtype;
  v_seen uuid[]:='{}';
  v_prescription_path text:=nullif(btrim(coalesce(p_items->0->>'prescription_path','')),'');
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if p_payment_message is not null or v_key is null then raise exception 'Reserve your Health order before payment. Refresh the app.';end if;
  perform private.health_release_expired_orders();
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text||v_key::text,93372));
  select * into v_existing from public.health_medicine_orders where customer_id=v_uid and reservation_key=v_key;
  if found then return jsonb_build_object('order_id',v_existing.id,'order_reference',v_existing.order_reference,'payment_status',v_existing.payment_status,'order_source','health_medicine','grand_total_kes',v_existing.grand_total_kes);end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Health cart is empty'; end if;
  if p_delivery_zone not in ('pickup','cbd','estate','outside') then raise exception 'Choose a supported delivery zone'; end if;
  if p_payment_method is null or p_payment_method not in ('till','paybill','cod') then raise exception 'Choose Till, Paybill or Cash on Delivery'; end if;
  if char_length(btrim(coalesce(p_receiver_name,'')))<2 or char_length(btrim(coalesce(p_contact_number,'')))<7 then
    raise exception 'Receiver name and contact are required';
  end if;
  if p_delivery_zone='pickup' and p_pickup_station_id is null then raise exception 'Choose a pickup station'; end if;
  v_dest:=private.health_payment_destination(case when p_payment_method='cod' then 'transport_payments' else 'marketplace_orders' end,p_payment_method);
  for v_item in select value from jsonb_array_elements(p_items) order by value->>'product_id'
  loop
    v_qty:=coalesce((v_item->>'quantity')::numeric,0);
    if v_qty<=0 or (v_item->>'product_id')::uuid=any(v_seen) then raise exception 'Invalid or duplicate Health item quantity'; end if;
    v_seen=array_append(v_seen,(v_item->>'product_id')::uuid);

    select p.* into v_product
    from public.health_medicine_products p
    join public.health_medicine_accounts h on h.user_id=p.provider_id
    where p.id=(v_item->>'product_id')::uuid
      and p.approval_status='approved'
      and p.availability_status='available'
      and p.order_mode='cart'
      and h.application_status='approved'
      and h.availability_status<>'closed'
    for update of p;

    if not found then
      raise exception 'A Health & Medicine item in your cart is no longer approved, available, or eligible for ordering';
    end if;

    if v_product.product_kind='pharmaceutical' and not private.health_pharmacist_active(v_product.provider_id) then raise exception 'Pharmacy physical verification is required before medicine checkout'; end if;
    if v_product.requires_prescription then
      v_prescription_required:=true;
    end if;

    if v_provider is null then
      v_provider:=v_product.provider_id;
    elsif v_provider<>v_product.provider_id then
      raise exception 'Health & Medicine checkout currently supports products from one Health Partner at a time';
    end if;

    if v_product.quantity_available<v_qty then
      raise exception '% does not have enough stock',v_product.product_name;
    end if;

    v_subtotal:=v_subtotal+(v_product.price_kes*v_qty);
  end loop;

  if v_prescription_required then
    v_review_id:=nullif(p_items->0->>'prescription_review_id','')::uuid;
    if v_review_id is null then raise exception 'Verified pharmacist approval is required before payment or placing a prescription order'; end if;
    v_rx_cart:=private.health_rx_cart(p_items);
    select * into v_review from private.health_prescription_reviews where id=v_review_id and customer_id=v_uid and provider_id=v_provider for update;
    if not found or v_review.status<>'approved' or v_review.expires_at<=now() or v_review.items_snapshot<>v_rx_cart->'items' or v_review.prescription_path is distinct from v_prescription_path then raise exception 'Prescription review is not current for this exact cart'; end if;
    if not exists(select 1 from private.health_pharmacy_credentials c where c.provider_id=v_provider and c.verified_at=v_review.credential_verified_at and c.revoked_at is null) then raise exception 'Pharmacist verification changed; new prescription review required'; end if;
    if v_prescription_path is null then
      raise exception 'Upload the doctor prescription before placing this Health & Medicine order';
    end if;
    if split_part(v_prescription_path,'/',1)<>v_uid::text then
      raise exception 'The uploaded prescription does not belong to the signed-in customer';
    end if;
    if not exists(
      select 1
      from storage.objects o
      where o.bucket_id='health-prescriptions'
        and o.name=v_prescription_path
    ) then
      raise exception 'The uploaded prescription could not be verified. Upload it again before checkout';
    end if;
  else
    v_prescription_path:=null;
    v_review_id:=null;
  end if;

  v_service:=round(v_subtotal * case
    when v_subtotal>=coalesce((select service_fee_threshold_kes from public.order_settings where id=1),3000)
      then coalesce((select service_fee_at_or_above_percent from public.order_settings where id=1),1.5)/100
    else coalesce((select service_fee_below_percent from public.order_settings where id=1),2)/100
  end,2);

  if p_delivery_zone in ('cbd','estate','outside') then
    v_delivery:=private.delivery_fee_for_zone(p_delivery_zone);
  else
    select
      round(v_subtotal*(coalesce(service_fee_percent,0)/100),2),
      coalesce(shipping_fee_kes,0)
    into v_pickup,v_delivery
    from public.pickup_stations
    where id=p_pickup_station_id and is_active=true;
    if not found then raise exception 'Pickup station is not available'; end if;
  end if;

  v_total:=v_subtotal+v_service+v_pickup+v_delivery;

  if p_payment_method='cod'
     and v_subtotal>=coalesce((select cod_limit_kes from public.order_settings where id=1),10000) then
    raise exception 'Cash on Delivery is available only below KSh %',
      coalesce((select cod_limit_kes from public.order_settings where id=1),10000);
  end if;

  v_ref:='HLTH-'||to_char(clock_timestamp(),'YYMMDDHH24MISS')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,4));
  v_payment_status:=case when p_payment_method='cod' and v_delivery=0 then 'cod_due' else 'awaiting_payment' end;

  insert into public.health_medicine_orders(
    order_reference,customer_id,provider_id,receiver_name,contact_number,
    delivery_zone,county,sub_county,estate,landmark,location_link,pickup_station_id,
    items_subtotal_kes,service_fee_kes,pickup_fee_kes,delivery_fee_kes,grand_total_kes,
    payment_method,payment_status,payment_message,prescription_required,prescription_path,prescription_review_id,reservation_key,reservation_expires_at,payment_destination
  ) values (
    v_ref,v_uid,v_provider,btrim(p_receiver_name),btrim(p_contact_number),
    p_delivery_zone,nullif(btrim(coalesce(p_county,'')),''),
    nullif(btrim(coalesce(p_sub_county,'')),''),
    nullif(btrim(coalesce(p_estate,'')),''),
    nullif(btrim(coalesce(p_landmark,'')),''),
    nullif(btrim(coalesce(p_location_link,'')),''),
    p_pickup_station_id,v_subtotal,v_service,v_pickup,v_delivery,v_total,
    p_payment_method,v_payment_status,nullif(btrim(coalesce(p_payment_message,'')),''),
    v_prescription_required,v_prescription_path,v_review_id,v_key,now()+interval '15 minutes',v_dest
  ) returning id into v_order_id;

  for v_item in select value from jsonb_array_elements(p_items) order by value->>'product_id'
  loop
    v_qty:=(v_item->>'quantity')::numeric;

    select * into v_product
    from public.health_medicine_products
    where id=(v_item->>'product_id')::uuid
    for update;

    insert into public.health_medicine_order_items(
      order_id,provider_id,product_id,product_name,product_kind,medicine_classification,
      requires_prescription,unit_price_kes,quantity,line_total_kes
    ) values (
      v_order_id,v_product.provider_id,v_product.id,v_product.product_name,v_product.product_kind,
      v_product.medicine_classification,v_product.requires_prescription,v_product.price_kes,v_qty,
      v_product.price_kes*v_qty
    );

    update public.health_medicine_products
    set
      quantity_available=greatest(quantity_available-v_qty,0),
      availability_status=case when quantity_available-v_qty<=0 then 'out_of_stock' else availability_status end,
      updated_at=now()
    where id=v_product.id;
  end loop;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_uid,'order','Health & Medicine order placed',
    'Health order '||v_ref||' reserved. Check My Activity for payment instructions.',
    'health_medicine_order',v_order_id,'health_order_placed_'||v_order_id::text,'orders',
    jsonb_build_object('order_reference',v_ref,'provider_id',v_provider,'prescription_required',v_prescription_required)
  );

  return jsonb_build_object(
    'order_id',v_order_id,
    'order_reference',v_ref,
    'items_subtotal_kes',v_subtotal,
    'service_fee_kes',v_service,
    'pickup_fee_kes',v_pickup,
    'delivery_fee_kes',v_delivery,
    'grand_total_kes',v_total,
    'external_amount_due_kes',v_total,
    'reward_points_redeemed_kes',0,
    'payment_status',v_payment_status,
    'order_source','health_medicine',
    'prescription_required',v_prescription_required
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.customer_list_health_medicine_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_rows jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  perform private.health_release_expired_orders();
  select coalesce(jsonb_agg(
    to_jsonb(o)||jsonb_build_object(
      'provider_name',h.business_name,
      'provider_type',h.business_type,
      'items',coalesce((
        select jsonb_agg(to_jsonb(i) order by i.created_at)
        from public.health_medicine_order_items i where i.order_id=o.id
      ),'[]'::jsonb)
    ) order by o.created_at desc
  ),'[]'::jsonb)
  into v_rows
  from public.health_medicine_orders o
  join public.health_medicine_accounts h on h.user_id=o.provider_id
  where o.customer_id=v_uid;

  return v_rows;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_health_medicine_order_payment(p_order_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_order public.health_medicine_orders%rowtype;
  v_status text;
begin
  if not private.is_leogo_admin('approvals.manage')
     and not private.is_leogo_admin('orders.payment_verify') then
    raise exception 'Payment verification permission required';
  end if;
  if p_decision not in ('verify','reject') then raise exception 'Choose verify or reject'; end if;

  select * into v_order from public.health_medicine_orders where id=p_order_id for update;
  if not found then raise exception 'Health order not found'; end if;
  if v_order.payment_status<>'submitted' then raise exception 'This Health order payment is no longer awaiting verification'; end if;
  if p_decision='reject' and char_length(btrim(coalesce(p_notes,'')))<3 then
    raise exception 'Add a clear rejection reason';
  end if;

  if p_decision='verify' then
    perform private.health_reconcile_receipt('health_medicine_order',v_order.id,v_order.grand_total_kes,v_order.payment_destination,v_order.payment_message,p_notes);
  end if;
  v_status:=case when p_decision='verify' then 'verified_paid' else 'rejected' end;
  update public.health_medicine_orders set
    payment_status=v_status,
    payment_verified_at=case when p_decision='verify' then now() else null end,
    payment_verified_by=case when p_decision='verify' then auth.uid() else null end,
    admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
    updated_at=now()
  where id=p_order_id;

  if p_decision='verify' and v_order.order_status='cancelled' then
    update public.health_medicine_orders set health_refund_status='pending',health_refund_due_kes=v_order.grand_total_kes where id=v_order.id;
    return jsonb_build_object('ok',true,'refund_pending',true);
  end if;
  perform private.notify_partner(
    v_order.provider_id,'health_medicine','health_order_payment_'||v_status,
    case when p_decision='verify' then 'Health order payment verified' else 'Health order payment rejected' end,
    'Payment for Health & Medicine order '||v_order.order_reference||
      case when p_decision='verify' then ' is verified. You can accept and prepare the order.'
      else ' was not verified. Wait for LEOGO guidance before preparing the order.' end,
    'health_medicine_order',v_order.id,'health-orders',
    jsonb_build_object('order_reference',v_order.order_reference,'payment_status',v_status)
  );

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_order.customer_id,'payment',
    case when p_decision='verify' then 'Health order payment verified' else 'Health order payment needs attention' end,
    'Payment for Health & Medicine order '||v_order.order_reference||
      case when p_decision='verify' then ' has been verified.'
      else ' could not be verified. Contact LEOGO Customer Care.' end,
    'health_medicine_order',v_order.id,'health_order_payment_'||v_status||'_'||v_order.id::text,'orders',
    jsonb_build_object('order_reference',v_order.order_reference,'payment_status',v_status)
  );

  perform private.write_admin_audit(
    'health_medicine.order_payment.'||p_decision,'health_medicine_order',p_order_id::text,
    to_jsonb(v_order),
    (select to_jsonb(o) from public.health_medicine_orders o where o.id=p_order_id),
    jsonb_build_object('notes',p_notes)
  );

  return jsonb_build_object('ok',true,'payment_status',v_status);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_health_cod_delivery_fee(p_order_id uuid, p_verified boolean, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_order public.health_medicine_orders%rowtype;
  v_next text;
  v_notes text:=btrim(coalesce(p_notes,''));
begin
  if not private.is_leogo_admin('orders.payment_verify')
     and not private.is_leogo_admin('approvals.manage') then
    raise exception 'Payment verification permission required';
  end if;

  select * into v_order
  from public.health_medicine_orders
  where id=p_order_id
  for update;

  if not found then raise exception 'Health order not found'; end if;
  if v_order.payment_method<>'cod' or coalesce(v_order.delivery_fee_kes,0)<=0 then
    raise exception 'This Health order has no COD delivery-fee payment to review';
  end if;
  if v_order.cod_delivery_fee_status='verified' and p_verified then
    return jsonb_build_object('success',true,'status','verified','already_verified',true);
  end if;
  if v_order.cod_delivery_fee_status<>'submitted'
     or nullif(btrim(coalesce(v_order.cod_delivery_fee_reference,'')),'') is null then
    raise exception 'Customer must submit a COD delivery-fee payment reference first';
  end if;
  if not p_verified and length(v_notes)<3 then
    raise exception 'Provide a reason for rejecting the delivery-fee payment';
  end if;

  if p_verified then
    perform private.health_reconcile_receipt('health_cod_upfront',v_order.id,v_order.delivery_fee_kes,v_order.payment_destination,v_order.cod_delivery_fee_reference,p_notes);
  end if;
  v_next:=case when p_verified then 'verified' else 'rejected' end;

  update public.health_medicine_orders
  set cod_delivery_fee_status=v_next,
      cod_delivery_fee_reviewed_by=(select auth.uid()),
      cod_delivery_fee_reviewed_at=now(),
      cod_delivery_fee_review_notes=nullif(v_notes,''),
      updated_at=now()
  where id=p_order_id;

  if p_verified and v_order.order_status='cancelled' then
    update public.health_medicine_orders set health_refund_status='pending',health_refund_due_kes=v_order.delivery_fee_kes where id=v_order.id;
    return jsonb_build_object('ok',true,'refund_pending',true);
  end if;
  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_order.customer_id,
    'payment',
    case when p_verified then 'Health COD delivery fee verified' else 'Health COD delivery fee needs attention' end,
    case when p_verified
      then 'The delivery fee for Health & Medicine order '||v_order.order_reference||' has been verified. The remaining COD amount is collected at handover.'
      else 'The delivery-fee payment for Health & Medicine order '||v_order.order_reference||' could not be verified. Contact LEOGO Customer Care before dispatch.'
    end,
    'health_medicine_order',
    v_order.id,
    'health_cod_delivery_fee_'||case when p_verified then 'verified' else 'rejected' end||'_'||v_order.id::text,
    'orders',
    jsonb_build_object(
      'order_reference',v_order.order_reference,
      'cod_delivery_fee_status',v_next,
      'delivery_fee_kes',v_order.delivery_fee_kes
    )
  )
  on conflict do nothing;

  perform private.notify_partner(
    v_order.provider_id,
    'health_medicine',
    'health_cod_delivery_fee_'||v_next,
    case when p_verified then 'COD delivery fee verified' else 'COD delivery fee rejected' end,
    case when p_verified
      then 'LEOGO verified the delivery fee for Health order '||v_order.order_reference||'. You may hand it to LEOGO when ready.'
      else 'The delivery-fee proof for Health order '||v_order.order_reference||' was rejected. Do not hand the order to LEOGO until the fee is verified.'
    end,
    'health_medicine_order',
    v_order.id,
    'health-orders',
    jsonb_build_object(
      'order_reference',v_order.order_reference,
      'cod_delivery_fee_status',v_next,
      'delivery_fee_kes',v_order.delivery_fee_kes
    )
  );

  perform private.write_admin_audit(
    case when p_verified then 'health_medicine.cod_delivery_fee.verified' else 'health_medicine.cod_delivery_fee.rejected' end,
    'health_medicine_order',
    p_order_id::text,
    jsonb_build_object('cod_delivery_fee_status',v_order.cod_delivery_fee_status),
    jsonb_build_object('cod_delivery_fee_status',v_next),
    jsonb_build_object('delivery_fee_kes',v_order.delivery_fee_kes,'notes',v_notes)
  );

  return jsonb_build_object(
    'success',true,
    'status',v_next,
    'order_id',p_order_id
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_health_order_operation(p_order_id uuid, p_action text, p_reference text DEFAULT NULL::text, p_amount numeric DEFAULT NULL::numeric, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o public.health_medicine_orders%rowtype; v_ref text:=btrim(coalesce(p_reference,'')); v_notes text:=btrim(coalesce(p_notes,'')); v_due numeric:=0; v_kind text; v_item record;
begin
 if auth.uid() is null or not private.is_leogo_admin('orders.manage') then raise exception 'Health order management permission required';end if;
 if p_action not in ('dispatch','proof','cod_collection','complete_offline','cancel','refund','settlement') or p_action is null then raise exception 'Unsupported Health order action';end if;
 if p_action in ('cod_collection','refund','settlement') and not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 select * into o from public.health_medicine_orders where id=p_order_id for update;
 if not found then raise exception 'Health order not found';end if;
 if p_action<>'cancel' and (length(v_ref)<5 or length(v_ref)>100) then raise exception 'Record a verified tracking, receipt or evidence reference';end if;
 if p_action in ('cod_collection','refund','settlement') then
   v_ref:=private.marketplace_reference(v_ref);
   if v_ref is null then raise exception 'Enter an actual normalized transfer reference';end if;
   perform pg_advisory_xact_lock(hashtextextended(v_ref,93371));
   if exists(select 1 from private.health_receipt_reconciliations h where h.reference=v_ref) or exists(select 1 from private.payment_verification_evidence e where private.marketplace_reference(e.notification_reference)=v_ref) or exists(select 1 from public.health_specialist_bookings b where b.refund_reference=v_ref) then raise exception 'Transaction reference already recorded';end if;
 end if;
 if p_action in ('dispatch','proof','complete_offline','cancel') then
   insert into private.health_order_evidence(order_id) values(o.id) on conflict do nothing;
 end if;

 if p_action in ('dispatch','proof') and exists(select 1 from public.health_medicine_order_items i where i.order_id=o.id and i.product_kind='pharmaceutical') and not private.health_pharmacist_active(o.provider_id) then raise exception 'Current pharmacist verification required before dispatch or proof';end if;
 if p_action='dispatch' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'not_dispatched' or o.payment_status not in ('verified_paid','cod_due','cod_paid') then raise exception 'Health Partner handover and verified payment or COD are required first';end if;
   if o.payment_method='cod' and o.delivery_fee_kes>0 and o.cod_delivery_fee_status<>'verified' then raise exception 'COD delivery fee must be verified';end if;
   if o.health_cancel_requested_at is not null then raise exception 'Resolve the pending cancellation request first';end if;
   update private.health_order_evidence set dispatch_by=auth.uid(),dispatch_reference=v_ref where order_id=o.id;
   update public.health_medicine_orders set health_dispatch_state='dispatched',health_tracking_reference=v_ref,health_dispatched_at=now(),updated_at=now() where id=o.id;
 elsif p_action='proof' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'dispatched' then raise exception 'Record dispatch before delivery proof';end if;
   if length(v_notes)<10 then raise exception 'Record how actual rider or pickup receipt was independently checked';end if;
   update private.health_order_evidence set proof_by=auth.uid(),proof_reference=v_ref where order_id=o.id;
   update public.health_medicine_orders set health_dispatch_state='proof_recorded',health_delivery_proof_at=now(),updated_at=now() where id=o.id;
 elsif p_action='cod_collection' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'proof_recorded' or o.payment_method<>'cod' or o.payment_status<>'cod_due' then raise exception 'Verified delivery proof and outstanding COD balance required';end if;
   if o.delivery_fee_kes>0 and o.cod_delivery_fee_status<>'verified' then raise exception 'COD delivery fee must be verified first';end if;
   v_due:=o.grand_total_kes-case when o.cod_delivery_fee_status='verified' then o.delivery_fee_kes else 0 end;
   if p_amount is null or p_amount<>v_due or v_due<=0 then raise exception 'Enter the exact reconciled COD balance of KSh %',v_due;end if;
   v_kind:='cod_collection';
   insert into private.health_financial_records(order_id,kind,amount_kes,reference,recorded_by) values(o.id,v_kind,v_due,v_ref,auth.uid());
   update public.health_medicine_orders set payment_status='cod_paid',payment_verified_at=now(),payment_verified_by=auth.uid(),updated_at=now() where id=o.id;
 elsif p_action='complete_offline' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'proof_recorded' or o.payment_status not in ('verified_paid','cod_paid') then raise exception 'Verified delivery proof and reconciled payment required';end if;
   if length(v_notes)<10 then raise exception 'Record verified customer receipt or rider/pickup proof of final release';end if;
   update private.health_order_evidence set confirmed_by=auth.uid(),confirmation_reference=v_ref where order_id=o.id;
   update public.health_medicine_orders set health_dispatch_state='confirmed',health_delivery_confirmed_at=now(),order_status='delivered',delivered_at=now(),updated_at=now() where id=o.id;
 elsif p_action='cancel' then
   if o.order_status not in ('placed','accepted','preparing','ready_for_handover') or o.health_dispatch_state<>'not_dispatched' then raise exception 'Only an unhanded Health order can be cancelled here';end if;
   if length(v_notes)<5 then raise exception 'Record cancellation reason and confirmation no items were handed over';end if;
   if o.payment_status in ('submitted','cod_paid') or o.cod_delivery_fee_status='submitted' then raise exception 'Resolve payment evidence before cancellation';end if;
   v_due:=case when o.payment_status='verified_paid' then o.grand_total_kes when o.cod_delivery_fee_status='verified' then o.delivery_fee_kes else 0 end;
   for v_item in select product_id,sum(quantity) as quantity from public.health_medicine_order_items where order_id=o.id group by product_id loop
     update public.health_medicine_products set quantity_available=quantity_available+v_item.quantity,
       availability_status=case when availability_status='out_of_stock' and approval_status='approved' then 'available' else availability_status end,updated_at=now() where id=v_item.product_id;
   end loop;
   update private.health_order_evidence set cancelled_by=auth.uid(),cancellation_reason=v_notes where order_id=o.id;
   update public.health_medicine_orders set order_status='cancelled',cancelled_at=now(),health_refund_due_kes=v_due,health_refund_status=case when v_due>0 then 'pending' else 'not_required' end,updated_at=now() where id=o.id;
 elsif p_action='refund' then
   if o.order_status<>'cancelled' or o.health_refund_status<>'pending' then raise exception 'No pending Health refund exists';end if;
   v_due:=o.health_refund_due_kes;
   if p_amount is null or p_amount<>v_due or v_due<=0 then raise exception 'Enter the exact reconciled refund amount KSh %',v_due;end if;
   if not exists(select 1 from private.health_receipt_reconciliations h where h.record_id=o.id and h.kind in ('health_medicine_order','health_cod_upfront') and h.amount_kes=v_due and h.payer=btrim(v_notes)) then
      raise exception 'Original verified payer and exact receipt must match; legacy receipts need separate manual review';end if;
   v_kind:='refund';
   insert into private.health_financial_records(order_id,kind,amount_kes,reference,recorded_by) values(o.id,v_kind,v_due,v_ref,auth.uid());
   update public.health_medicine_orders set health_refund_status='recorded',updated_at=now() where id=o.id;
 elsif p_action='settlement' then
   if o.order_status<>'delivered' or o.health_dispatch_state<>'confirmed' or o.health_delivery_confirmed_at is null or o.payment_status not in ('verified_paid','cod_paid') then raise exception 'Verified confirmed receipt and reconciled payment required before settlement';end if;
   if o.health_refund_status<>'not_required' then raise exception 'Resolve refund before settlement';end if;
   v_due:=o.items_subtotal_kes;
   if p_amount is null or p_amount<>v_due or v_due<=0 then raise exception 'Confirm exact provider item subtotal KSh %; no payment is initiated here',v_due;end if;
   v_kind:='settlement';
   insert into private.health_financial_records(order_id,kind,amount_kes,reference,recorded_by) values(o.id,v_kind,v_due,v_ref,auth.uid());
 end if;
 perform private.write_admin_audit('health.order.'||p_action,'health_medicine_order',o.id::text,jsonb_build_object('status',o.order_status,'payment_status',o.payment_status,'dispatch_state',o.health_dispatch_state), (select jsonb_build_object('status',order_status,'payment_status',payment_status,'dispatch_state',health_dispatch_state,'refund_status',health_refund_status) from public.health_medicine_orders where id=o.id),jsonb_build_object('reference',nullif(v_ref,''),'notes',nullif(v_notes,''),'recorded_amount',p_amount));
 if p_action<>'settlement' then
   insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
   values(o.customer_id,'order','Health order update','LEOGO has recorded a Health order update. View your order in My Activity.','health_medicine_order',o.id,'health_ops_'||p_action||'_'||o.id::text,'orders','{}'::jsonb);
 end if;
 perform private.notify_partner(o.provider_id,'health_medicine','health_order_'||p_action,'Health order update','LEOGO recorded a Health order workflow update. Check your order status.','health_medicine_order',o.id,'health-orders','{}'::jsonb);
 return jsonb_build_object('ok',true,'action',p_action);
end;
$function$;

create function private.health_specialist_active(p_provider uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.health_specialist_credentials c join public.health_medicine_accounts h on h.user_id=c.provider_id
 where c.provider_id=p_provider and c.revoked_at is null and c.valid_until >= (now() at time zone 'Africa/Nairobi')::date
 and h.application_status='approved' and h.business_type='health_specialist' and h.availability_status<>'closed'
 and h.approved_at=c.application_approved_at and h.regulatory_licence_path=c.regulatory_document_path and h.professional_certificate_path=c.qualification_document_path)
$$;
revoke all on function private.health_specialist_active(uuid) from public,anon,authenticated;
create function public.admin_health_verify_specialist(p_provider_id uuid,p_decision text,p_registration text,p_regulatory_body text,p_valid_until date,p_notes text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare h public.health_medicine_accounts%rowtype; before_row jsonb; after_row jsonb;
begin
 if auth.uid() is null or not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required';end if;
 if p_decision is null or p_decision not in ('verify','revoke') or length(btrim(coalesce(p_notes,'')))<10 then raise exception 'Record physical credential verification or revocation evidence';end if;
 select * into h from public.health_medicine_accounts where user_id=p_provider_id and business_type='health_specialist' for update;
 if not found then raise exception 'Specialist account required';end if;
 select to_jsonb(c) into before_row from private.health_specialist_credentials c where c.provider_id=h.user_id;
 if p_decision='verify' then
 if h.application_status<>'approved' or h.approved_at is null or p_valid_until is null or p_valid_until<(now() at time zone 'Africa/Nairobi')::date or length(btrim(coalesce(p_registration,'')))<3 or length(btrim(coalesce(p_regulatory_body,'')))<3 then raise exception 'Record current independent practitioner licence and regulatory body';end if;
 if not exists(select 1 from storage.objects where bucket_id='health-medicine-verification' and name=h.regulatory_licence_path and split_part(name,'/',1)=h.user_id::text) or not exists(select 1 from storage.objects where bucket_id='health-medicine-verification' and name=h.professional_certificate_path and split_part(name,'/',1)=h.user_id::text) then raise exception 'Both verified private licence and qualification documents required';end if;
 insert into private.health_specialist_credentials(provider_id,registration,regulatory_body,valid_until,verified_by,application_approved_at,regulatory_document_path,qualification_document_path,verification_note)
 values(h.user_id,btrim(p_registration),btrim(p_regulatory_body),p_valid_until,auth.uid(),h.approved_at,h.regulatory_licence_path,h.professional_certificate_path,btrim(p_notes))
 on conflict(provider_id) do update set registration=excluded.registration,regulatory_body=excluded.regulatory_body,valid_until=excluded.valid_until,verified_at=now(),verified_by=auth.uid(),application_approved_at=excluded.application_approved_at,regulatory_document_path=excluded.regulatory_document_path,qualification_document_path=excluded.qualification_document_path,verification_note=excluded.verification_note,revoked_at=null;
 else
 update private.health_specialist_credentials set revoked_at=now(),verification_note=btrim(p_notes) where provider_id=h.user_id and revoked_at is null;if not found then raise exception 'No active specialist verification';end if;
 end if;
 select to_jsonb(c) into after_row from private.health_specialist_credentials c where c.provider_id=h.user_id;
 perform private.write_admin_audit('health.specialist_credentials.'||p_decision,'health_specialist',h.user_id::text,before_row,after_row,jsonb_build_object('notes',p_notes));
 return jsonb_build_object('ok',true,'active',private.health_specialist_active(h.user_id));
end $$;
revoke all on function public.admin_health_verify_specialist(uuid,text,text,text,date,text) from public,anon;
grant execute on function public.admin_health_verify_specialist(uuid,text,text,text,date,text) to authenticated;

create function public.customer_submit_health_specialist_payment(p_booking_id uuid,p_payment_message text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare b public.health_specialist_bookings%rowtype;
begin
 if auth.uid() is null or private.health_reference(p_payment_message) is null then raise exception 'Sign in and enter the actual payment reference';end if;
 select * into b from public.health_specialist_bookings where id=p_booking_id and customer_id=auth.uid() for update;
 if not found or b.reservation_expires_at is null or b.payment_status not in ('awaiting_payment','rejected') then raise exception 'Booking cannot accept payment';end if;
 if b.booking_fee_kes<=0 then raise exception 'No fee due';end if;
 update public.health_specialist_bookings set payment_message=btrim(p_payment_message),payment_status='submitted',
 booking_status=case when b.reservation_expires_at<=now() or b.booking_status='cancelled' or not private.health_specialist_active(b.provider_id) then 'cancelled' else 'awaiting_payment_verification' end,updated_at=now() where id=b.id;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.customer_submit_health_specialist_payment(uuid,text) from public,anon;
grant execute on function public.customer_submit_health_specialist_payment(uuid,text) to authenticated;

create function public.customer_cancel_health_specialist_booking(p_booking_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare b public.health_specialist_bookings%rowtype;
begin
 select * into b from public.health_specialist_bookings where id=p_booking_id and customer_id=auth.uid() for update;
 if auth.uid() is null or not found or b.booking_status not in ('awaiting_payment_verification','requested','accepted') or (b.preferred_date+b.preferred_time)<=(now() at time zone 'Africa/Nairobi') then raise exception 'Booking cannot be cancelled here; contact LEOGO';end if;
 update public.health_specialist_bookings set booking_status='cancelled',refund_status=case when b.payment_status='verified_paid' and b.booking_fee_kes>0 then 'pending' else 'not_required' end,updated_at=now() where id=b.id;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.customer_cancel_health_specialist_booking(uuid) from public,anon;
grant execute on function public.customer_cancel_health_specialist_booking(uuid) to authenticated;
create function public.customer_confirm_health_specialist_completion(p_booking_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 update public.health_specialist_bookings set booking_status='completed',customer_confirmed_at=now(),completed_at=now(),updated_at=now()
 where id=p_booking_id and customer_id=auth.uid() and booking_status='awaiting_customer_confirmation' and payment_status='verified_paid';
 if not found then raise exception 'No service completion awaiting your confirmation';end if;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.customer_confirm_health_specialist_completion(uuid) from public,anon;
grant execute on function public.customer_confirm_health_specialist_completion(uuid) to authenticated;
create function public.admin_record_health_specialist_refund(p_booking_id uuid,p_amount numeric,p_reference text,p_recipient text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare b public.health_specialist_bookings%rowtype; r text:=private.marketplace_reference(p_reference);
begin
 if auth.uid() is null or not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification required';end if;
 select * into b from public.health_specialist_bookings where id=p_booking_id for update;
 if not found or b.booking_status not in ('declined','cancelled') or b.refund_status<>'pending' or p_amount is distinct from b.booking_fee_kes or p_amount<=0 then raise exception 'Exact pending booking fee refund required';end if;
 if r is null or not exists(select 1 from private.health_receipt_reconciliations h where h.kind='health_specialist_booking' and h.record_id=b.id and h.payer=btrim(p_recipient) and h.amount_kes=p_amount) then raise exception 'Verified original payer and transfer reference required';end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.health_receipt_reconciliations where reference=r) or exists(select 1 from private.health_financial_records where private.marketplace_reference(reference)=r) or exists(select 1 from private.payment_verification_evidence where private.marketplace_reference(notification_reference)=r) or exists(select 1 from public.health_specialist_bookings where refund_reference=r) then raise exception 'Transfer reference previously recorded';end if;
 update public.health_specialist_bookings set refund_status='recorded',refund_reference=r,updated_at=now() where id=b.id;
 perform private.write_admin_audit('health.specialist.refund','health_specialist_booking',b.id::text,jsonb_build_object('refund_status',b.refund_status),jsonb_build_object('refund_status','recorded','amount',p_amount,'reference',r),null);
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.admin_record_health_specialist_refund(uuid,numeric,text,text) from public,anon;
grant execute on function public.admin_record_health_specialist_refund(uuid,numeric,text,text) to authenticated;

CREATE OR REPLACE FUNCTION public.admin_list_health_medicine_network()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.is_leogo_admin('approvals.read') then raise exception 'Admin access required'; end if;
  return jsonb_build_object(
    'partners',coalesce((
      select jsonb_agg(to_jsonb(x) order by x.updated_at desc)
      from (
        select h.user_id,h.business_name,h.owner_name,h.phone,h.business_type,h.other_business_type,
          h.county,h.sub_county,h.town,h.location_details,h.application_status,h.availability_status,
          h.submitted_at,h.approved_at,h.updated_at,u.email::text as email,private.health_specialist_active(h.user_id) as specialist_verified,
          (select count(*) from public.health_medicine_products p where p.provider_id=h.user_id) as product_count,
          (select count(*) from public.health_specialist_services s where s.provider_id=h.user_id) as service_count
        from public.health_medicine_accounts h
        left join auth.users u on u.id=h.user_id
      ) x
    ),'[]'::jsonb),
    'products',coalesce((
      select jsonb_agg(to_jsonb(x) order by x.updated_at desc)
      from (
        select p.id,p.provider_id,h.business_name as provider_name,p.product_name,p.product_kind,
          p.medicine_classification,p.requires_prescription,p.brand,p.price_kes,p.quantity_available,
          p.measurement_unit,p.availability_status,p.order_mode,p.approval_status,p.admin_notes,
          p.submitted_at,p.approved_at,p.updated_at
        from public.health_medicine_products p
        join public.health_medicine_accounts h on h.user_id=p.provider_id
      ) x
    ),'[]'::jsonb)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.public_list_health_specialist_services()
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'booking_fee_kes',coalesce((select specialist_booking_fee_kes from public.health_medicine_settings where id=1),50),
    'payment',(
      select jsonb_build_object(
        'display_name',p.display_name,
        'account_type',p.account_type,
        'business_name',p.business_name,
        'account_name',p.account_name,
        'till_number',p.till_number,
        'paybill_number',p.paybill_number,
        'account_number',p.account_number,
        'bank_name',p.bank_name,
        'branch',p.branch,
        'instructions',p.instructions
      )
      from public.payment_account_assignments a
      join public.payment_accounts p on p.id=a.account_id
      where a.function_code='service_payments' and p.status='active'
      limit 1
    ),
    'services',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',s.id,
        'provider_id',s.provider_id,
        'provider_name',h.business_name,
        'specialist_name',h.owner_name,
        'profile_picture_path',h.profile_picture_path,
        'service_name',s.service_name,
        'specialty',s.specialty,
        'description',s.description,
        'consultation_fee_kes',s.consultation_fee_kes,
        'duration_minutes',s.duration_minutes,
        'service_mode',s.service_mode,
        'availability_notes',s.availability_notes,
        'image_path',s.image_path,
        'county',h.county,
        'sub_county',h.sub_county,
        'town',h.town,
        'location_details',h.location_details,
        'shop_map_link',h.shop_map_link
      ) order by s.updated_at desc)
      from public.health_specialist_services s
      join public.health_medicine_accounts h on h.user_id=s.provider_id
      where h.application_status='approved'
        and h.business_type='health_specialist' and private.health_specialist_active(h.user_id)
        and h.availability_status<>'closed'
        and s.approval_status='approved'
        and s.listing_status='active'
    ),'[]'::jsonb)
  );
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_health_specialist_service(p_record_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_before jsonb;v_after jsonb;v_provider uuid;v_status text;v_name text;
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision not in ('approve','reject','under_review','changes_requested') then raise exception 'Unsupported decision'; end if;
  if p_decision in ('reject','changes_requested') and char_length(btrim(coalesce(p_notes,'')))<3 then
    raise exception 'A clear reason is required';
  end if;

  select to_jsonb(s),s.provider_id,s.service_name
  into v_before,v_provider,v_name
  from public.health_specialist_services s
  where s.id=p_record_id for update;
  if v_before is null then raise exception 'Health Specialist service not found'; end if;

  if not exists(
    select 1 from public.health_medicine_accounts h
    where h.user_id=v_provider
      and h.application_status='approved'
      and h.business_type='health_specialist'
  ) then raise exception 'Provider must remain an approved Health Specialist before a service can be approved'; end if;

  if p_decision='approve' and not private.health_specialist_active(v_provider) then raise exception 'Record current physical specialist licence verification first';end if;
  v_status:=case p_decision when 'approve' then 'approved' when 'reject' then 'rejected'
    when 'changes_requested' then 'changes_requested' else 'under_review' end;

  update public.health_specialist_services set
    approval_status=v_status,
    approved_at=case when p_decision='approve' then now() else approved_at end,
    approved_by=case when p_decision='approve' then auth.uid() else approved_by end,
    admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
    updated_at=now()
  where id=p_record_id
    and approval_status in ('pending','under_review','changes_requested');

  if not found then raise exception 'Health Specialist service has already been reviewed'; end if;

  select to_jsonb(s) into v_after from public.health_specialist_services s where s.id=p_record_id;

  perform private.notify_partner(
    v_provider,'health_medicine','health_specialist_service_'||v_status,
    'Health Specialist service '||case p_decision when 'approve' then 'approved'
      when 'changes_requested' then 'needs correction'
      when 'reject' then 'not approved' else 'under review' end,
    coalesce(v_name,'Service')||case p_decision
      when 'approve' then ' is approved and can now receive customer bookings.'
      when 'changes_requested' then ' needs changes before it can be approved.'
      when 'reject' then ' was not approved. Review the Admin note.'
      else ' is being reviewed by LEOGO Admin.' end,
    'health_specialist_service',p_record_id,'health-services',jsonb_build_object('status',v_status)
  );

  perform private.write_admin_audit(
    'approval.health_specialist.service.'||p_decision,'health_specialist_service',p_record_id::text,
    v_before,v_after,jsonb_build_object('notes',p_notes)
  );
  return jsonb_build_object('ok',true,'status',v_status);
end;
$function$;

CREATE OR REPLACE FUNCTION public.customer_create_health_specialist_booking(p_service_id uuid, p_customer_name text, p_customer_phone text, p_preferred_date date, p_preferred_time time without time zone, p_service_mode text, p_customer_notes text, p_payment_message text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_service public.health_specialist_services%rowtype;
  v_provider public.health_medicine_accounts%rowtype;
  v_fee numeric;
  v_payment_id uuid;
  v_payment_type text;
  v_id uuid;
  v_reference text; v_dest jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if char_length(btrim(coalesce(p_customer_name,'')))<2 then raise exception 'Customer name is required'; end if;
  if coalesce(p_customer_phone,'') !~ '^[+]254[17][0-9]{8}$' then raise exception 'Enter a valid Kenyan phone number'; end if;
  if p_preferred_date is null or p_preferred_date<(now() at time zone 'Africa/Nairobi')::date then raise exception 'Choose a valid booking date'; end if;
  if p_preferred_time is null then raise exception 'Choose a preferred booking time'; end if;
  if p_service_mode not in ('in_person','online') then raise exception 'Choose in-person or online service'; end if;
  if p_payment_message is not null then raise exception 'Reserve your appointment before paying. Refresh the app';end if;
  if p_preferred_date+p_preferred_time <= (now() at time zone 'Africa/Nairobi') then raise exception 'Choose a future appointment';end if;

  select * into v_service
  from public.health_specialist_services s
  where s.id=p_service_id and s.approval_status='approved' and s.listing_status='active';
  if not found then raise exception 'This Health Specialist service is not available for booking'; end if;

  select * into v_provider
  from public.health_medicine_accounts h
  where h.user_id=v_service.provider_id
    and h.application_status='approved'
    and h.business_type='health_specialist'
    and h.availability_status<>'closed' for update;
  if not found or not private.health_specialist_active(v_service.provider_id) then raise exception 'Current verified specialist credentials required';end if;

  if v_service.service_mode='in_person' and p_service_mode<>'in_person' then raise exception 'This service is available in person only'; end if;
  if v_service.service_mode='online' and p_service_mode<>'online' then raise exception 'This service is available online only'; end if;

  update public.health_specialist_bookings set booking_status='cancelled',updated_at=now()
  where provider_id=v_service.provider_id and payment_status='awaiting_payment' and reservation_expires_at<=now() and booking_status='awaiting_payment_verification';
  if exists(select 1 from public.health_specialist_bookings b join public.health_specialist_services s on s.id=b.service_id
    where b.provider_id=v_service.provider_id and b.booking_status in ('awaiting_payment_verification','requested','accepted','awaiting_customer_confirmation')
    and tsrange(b.preferred_date+b.preferred_time,b.preferred_date+b.preferred_time+make_interval(mins=>coalesce(b.duration_snapshot_minutes,s.duration_minutes))) &&
    tsrange(p_preferred_date+p_preferred_time,p_preferred_date+p_preferred_time+make_interval(mins=>v_service.duration_minutes))) then raise exception 'This appointment is unavailable; choose another time';end if;
  select specialist_booking_fee_kes into v_fee
  from public.health_medicine_settings where id=1;
  v_fee:=coalesce(v_fee,50);

  select p.id,p.account_type into v_payment_id,v_payment_type
  from public.payment_account_assignments a
  join public.payment_accounts p on p.id=a.account_id
  where a.function_code='service_payments' and p.status='active'
  limit 1;
  if v_payment_id is null then raise exception 'LEOGO booking payment account is not configured. Contact Customer Care.'; end if;
  v_dest:=private.health_payment_destination('service_payments',null);

  v_reference:='LHS-'||to_char(now(),'YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));

  insert into public.health_specialist_bookings(
    booking_reference,customer_id,provider_id,service_id,customer_name,customer_phone,
    preferred_date,preferred_time,service_mode,customer_notes,consultation_fee_kes,
    booking_fee_kes,payment_account_id,payment_method,payment_message,payment_status,booking_status,reservation_expires_at,payment_destination,duration_snapshot_minutes
  ) values (
    v_reference,v_uid,v_service.provider_id,v_service.id,btrim(p_customer_name),btrim(p_customer_phone),
    p_preferred_date,p_preferred_time,p_service_mode,nullif(btrim(coalesce(p_customer_notes,'')),''),
    v_service.consultation_fee_kes,v_fee,v_payment_id,v_payment_type,'',
    case when v_fee=0 then 'verified_paid' else 'awaiting_payment' end,case when v_fee=0 then 'requested' else 'awaiting_payment_verification' end,now()+interval '15 minutes',v_dest,v_service.duration_minutes
  ) returning id into v_id;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_uid,'payment','Health Specialist booking submitted',
    'Booking '||v_reference||' is reserved. Check My Health bookings for payment instructions.',
    'health_specialist_booking',v_id,'health_specialist_booking_submitted_'||v_id::text,'orders',
    jsonb_build_object('booking_reference',v_reference,'booking_fee_kes',v_fee,'payment_status','submitted')
  );

  return jsonb_build_object(
    'ok',true,'booking_id',v_id,'booking_reference',v_reference,
    'booking_fee_kes',v_fee,'payment_status',case when v_fee=0 then 'verified_paid' else 'awaiting_payment' end,'booking_status',case when v_fee=0 then 'requested' else 'awaiting_payment_verification' end
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_health_specialist_booking_payment(p_booking_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_booking public.health_specialist_bookings%rowtype;
begin
  if not private.is_leogo_admin('approvals.manage')
     and not private.is_leogo_admin('orders.payment_verify') then
    raise exception 'Payment verification permission required';
  end if;
  if p_decision not in ('verify','reject') then raise exception 'Choose verify or reject'; end if;
  if p_decision='reject' and char_length(btrim(coalesce(p_notes,'')))<3 then
    raise exception 'Add a clear rejection reason';
  end if;

  select * into v_booking
  from public.health_specialist_bookings
  where id=p_booking_id for update;
  if not found then raise exception 'Health Specialist booking not found'; end if;
  if v_booking.payment_status<>'submitted' then raise exception 'This booking fee is no longer awaiting verification'; end if;

  if p_decision='verify' then
    perform private.health_reconcile_receipt('health_specialist_booking',v_booking.id,v_booking.booking_fee_kes,
    v_booking.payment_destination,v_booking.payment_message,p_notes);
  end if;
  if p_decision='verify' and (v_booking.booking_status='cancelled' or not private.health_specialist_active(v_booking.provider_id) or v_booking.preferred_date+v_booking.preferred_time<=(now() at time zone 'Africa/Nairobi')) then
    update public.health_specialist_bookings set payment_status='verified_paid',booking_status='cancelled',refund_status='pending',payment_verified_at=now(),payment_verified_by=auth.uid(),updated_at=now() where id=v_booking.id;
    return jsonb_build_object('ok',true,'refund_pending',true);
  end if;
  update public.health_specialist_bookings set
    payment_status=case when p_decision='verify' then 'verified_paid' else 'rejected' end,
    booking_status=case when p_decision='verify' then 'requested' else 'cancelled' end,
    payment_verified_at=case when p_decision='verify' then now() else null end,
    payment_verified_by=case when p_decision='verify' then auth.uid() else null end,
    admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
    updated_at=now()
  where id=p_booking_id;

  if p_decision='verify' then
    perform private.notify_partner(
      v_booking.provider_id,'health_medicine','health_specialist_booking_received',
      'New Health Specialist booking',
      'LEOGO verified the booking fee for '||v_booking.booking_reference||'. Open Service Bookings to respond.',
      'health_specialist_booking',v_booking.id,'health-bookings',
      jsonb_build_object('booking_reference',v_booking.booking_reference,'booking_status','requested')
    );
  end if;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_booking.customer_id,'payment',
    case when p_decision='verify' then 'Health Specialist booking fee verified' else 'Health Specialist booking fee rejected' end,
    'Booking '||v_booking.booking_reference||
      case when p_decision='verify'
        then ' has been sent to the Health Specialist for response.'
        else ' could not be verified. Please contact LEOGO Customer Care before making another booking.' end,
    'health_specialist_booking',v_booking.id,
    'health_specialist_booking_payment_'||p_decision||'_'||v_booking.id::text,'orders',
    jsonb_build_object('booking_reference',v_booking.booking_reference,'payment_status',
      case when p_decision='verify' then 'verified_paid' else 'rejected' end)
  );

  perform private.write_admin_audit(
    'health_specialist.booking_payment.'||p_decision,'health_specialist_booking',p_booking_id::text,
    to_jsonb(v_booking),
    (select to_jsonb(b) from public.health_specialist_bookings b where b.id=p_booking_id),
    jsonb_build_object('notes',p_notes)
  );

  return jsonb_build_object(
    'ok',true,
    'payment_status',case when p_decision='verify' then 'verified_paid' else 'rejected' end,
    'booking_status',case when p_decision='verify' then 'requested' else 'cancelled' end
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.health_specialist_update_booking_status(p_booking_id uuid, p_status text, p_provider_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_booking public.health_specialist_bookings%rowtype;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if p_status not in ('accepted','declined','completed') then raise exception 'Unsupported booking status'; end if;

  select * into v_booking
  from public.health_specialist_bookings
  where id=p_booking_id and provider_id=v_uid for update;
  if not found then raise exception 'Health Specialist booking not found'; end if;
  if p_status in ('accepted','completed') and not private.health_specialist_active(v_uid) then raise exception 'Current specialist verification required';end if;
  if v_booking.payment_status<>'verified_paid' then
    raise exception 'LEOGO must verify the booking fee before this booking can be actioned';
  end if;
  if p_status='accepted' and v_booking.preferred_date+v_booking.preferred_time<=(now() at time zone 'Africa/Nairobi') then raise exception 'Appointment time passed; decline for refund review';end if;
  if p_status in ('accepted','declined') and v_booking.booking_status<>'requested' then
    raise exception 'Only a new requested booking can be accepted or declined';
  end if;
  if p_status='completed' and v_booking.preferred_date+v_booking.preferred_time>(now() at time zone 'Africa/Nairobi') then raise exception 'Appointment time has not arrived';end if;
  if p_status='completed' and v_booking.booking_status<>'accepted' then
    raise exception 'Only an accepted booking can be completed';
  end if;

  update public.health_specialist_bookings set
    booking_status=case when p_status='completed' then 'awaiting_customer_confirmation' else p_status end,
    refund_status=case when p_status='declined' and v_booking.booking_fee_kes>0 then 'pending' else refund_status end,
    provider_notes=nullif(btrim(coalesce(p_provider_notes,'')),''),
    responded_at=case when p_status in ('accepted','declined') then now() else responded_at end,
    completed_at=completed_at,
    updated_at=now()
  where id=p_booking_id;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_booking.customer_id,'service',
    case p_status when 'accepted' then 'Health Specialist booking accepted'
      when 'declined' then 'Health Specialist booking declined'
      else 'Confirm receipt of your Health Specialist service' end,
    'Booking '||v_booking.booking_reference||case when p_status='completed' then ' is awaiting your confirmation.' else ' is now '||replace(p_status,'_',' ')||'.' end,
    'health_specialist_booking',v_booking.id,'health_specialist_booking_'||p_status||'_'||v_booking.id::text,'orders',
    jsonb_build_object('booking_reference',v_booking.booking_reference,'booking_status',case when p_status='completed' then 'awaiting_customer_confirmation' else p_status end)
  );

  return jsonb_build_object('ok',true,'booking_status',case when p_status='completed' then 'awaiting_customer_confirmation' else p_status end);
end;
$function$;

CREATE OR REPLACE FUNCTION public.customer_health_checkout_scope(p_items jsonb, p_zone text, p_county text, p_sub_county text, p_pickup_station uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 VOLATILE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_provider uuid; p public.health_medicine_products%rowtype; item jsonb; seen uuid[]:='{}'; qty numeric;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 perform private.health_release_expired_orders();
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 50 then raise exception 'Health cart is empty';end if;
 for item in select * from jsonb_array_elements(p_items) loop
   qty:=coalesce((item->>'quantity')::numeric,0);
   if qty<=0 or (item->>'product_id')::uuid=any(seen) then raise exception 'Invalid or duplicate Health item'; end if;
   select * into p from public.health_medicine_products where id=(item->>'product_id')::uuid and approval_status='approved' and availability_status='available' and order_mode='cart';
   if not found or p.quantity_available<qty then raise exception 'Health item no longer available';end if;
   if p.product_kind='pharmaceutical' and not private.health_pharmacist_active(p.provider_id) then raise exception 'Pharmacy verification is no longer active';end if;
   if v_provider is null then v_provider=p.provider_id;elsif v_provider<>p.provider_id then raise exception 'Health checkout requires one provider';end if;
   seen=array_append(seen,p.id);
 end loop;
 perform private.health_assert_local_delivery(v_provider,p_zone,p_county,p_sub_county,p_pickup_station);
 return jsonb_build_object('ok',true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.health_medicine_update_order_status(p_order_id uuid, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_order public.health_medicine_orders%rowtype;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if p_status not in ('accepted','preparing','ready_for_handover','handed_to_leogo') then
    raise exception 'Unsupported Health order status';
  end if;

  select * into v_order
  from public.health_medicine_orders
  where id=p_order_id and provider_id=v_uid
  for update;
  if not found then raise exception 'Health order not found'; end if;

  if not exists(select 1 from public.health_medicine_accounts h where h.user_id=v_uid and h.application_status='approved' and h.availability_status<>'closed') then raise exception 'Active approved Health partner required';end if;
  if v_order.payment_method='cod' and v_order.delivery_fee_kes>0 and v_order.cod_delivery_fee_status<>'verified' then raise exception 'COD delivery fee must be verified before preparation';end if;
  if v_order.payment_status not in ('verified_paid','cod_due','cod_paid') then
    raise exception 'Wait for LEOGO payment verification before preparing this Health order';
  end if;
  if v_order.order_status in ('delivered','cancelled') then
    raise exception 'This Health order is already closed';
  end if;

  if p_status='accepted' and v_order.order_status<>'placed' then raise exception 'Only a placed order can be accepted'; end if;
  if p_status='preparing' and v_order.order_status not in ('accepted','preparing') then raise exception 'Accept the order before preparing it'; end if;
  if p_status='ready_for_handover' and v_order.order_status not in ('accepted','preparing','ready_for_handover') then raise exception 'Prepare the order before marking it ready'; end if;
  if p_status='handed_to_leogo' and v_order.order_status<>'ready_for_handover' then raise exception 'Mark the order ready before handing it to LEOGO'; end if;

  if p_status='handed_to_leogo'
     and v_order.payment_method='cod'
     and coalesce(v_order.delivery_fee_kes,0)>0
     and v_order.cod_delivery_fee_status<>'verified' then
    raise exception 'COD delivery fee must be verified by LEOGO Admin before handing this Health order to LEOGO';
  end if;

  update public.health_medicine_orders
  set order_status=p_status,
      provider_received_at=case when p_status='accepted' then coalesce(provider_received_at,now()) else provider_received_at end,
      preparing_at=case when p_status='preparing' then coalesce(preparing_at,now()) else preparing_at end,
      ready_for_handover_at=case when p_status='ready_for_handover' then coalesce(ready_for_handover_at,now()) else ready_for_handover_at end,
      handed_to_leogo_at=case when p_status='handed_to_leogo' then coalesce(handed_to_leogo_at,now()) else handed_to_leogo_at end,
      updated_at=now()
  where id=p_order_id;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_order.customer_id,
    'order',
    'Health order update',
    'Health & Medicine order '||v_order.order_reference||' is now '||replace(p_status,'_',' ')||'.',
    'health_medicine_order',
    v_order.id,
    'health_order_status_'||p_status||'_'||v_order.id::text,
    'orders',
    jsonb_build_object('order_reference',v_order.order_reference,'order_status',p_status)
  );

  return jsonb_build_object('ok',true,'order_status',p_status);
end;
$function$;

CREATE OR REPLACE FUNCTION public.public_list_health_medicine()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform private.health_release_expired_orders();
  return jsonb_build_object(
    'providers',coalesce((
      select jsonb_agg(jsonb_build_object(
        'provider_id',h.user_id,
        'business_name',h.business_name,
        'business_type',h.business_type,
        'other_business_type',h.other_business_type,
        'county',h.county,
        'sub_county',h.sub_county,
        'town',h.town,
        'location_details',h.location_details,
        'shop_map_link',h.shop_map_link,
        'business_description',h.business_description,
        'profile_picture_path',h.profile_picture_path,
        'availability_status',h.availability_status,
        'approved_product_count',(select count(*) from public.health_medicine_products p where p.provider_id=h.user_id and p.approval_status='approved' and p.availability_status<>'inactive'),
        'approved_service_count',(select count(*) from public.health_specialist_services s where s.provider_id=h.user_id and s.approval_status='approved' and s.listing_status='active')
      ) order by h.business_name)
      from public.health_medicine_accounts h
      where h.application_status='approved'
        and h.availability_status<>'closed'
        and (h.business_type<>'health_specialist' or private.health_specialist_active(h.user_id))
    ),'[]'::jsonb),
    'products',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',p.id,
        'provider_id',p.provider_id,
        'provider_name',h.business_name,
        'business_type',h.business_type,
        'product_name',p.product_name,
        'product_kind',p.product_kind,
        'medicine_classification',p.medicine_classification,
        'requires_prescription',p.requires_prescription,
        'brand',p.brand,
        'description',p.description,
        'price_kes',p.price_kes,
        'quantity_available',p.quantity_available,
        'measurement_unit',p.measurement_unit,
        'image_path',p.image_path,
        'availability_status',p.availability_status,
        'order_mode',p.order_mode,
        'cart_eligible',(p.order_mode='cart' and p.availability_status='available' and p.quantity_available>0 and (p.product_kind<>'pharmaceutical' or private.health_pharmacist_active(h.user_id))),
        'county',h.county,
        'sub_county',h.sub_county,
        'town',h.town,
        'location_details',h.location_details
      ) order by p.updated_at desc)
      from public.health_medicine_products p
      join public.health_medicine_accounts h on h.user_id=p.provider_id
      where h.application_status='approved'
        and h.availability_status<>'closed'
        and p.approval_status='approved'
        and p.availability_status<>'inactive'
        and (p.product_kind<>'pharmaceutical' or private.health_pharmacist_active(h.user_id))
    ),'[]'::jsonb)
  );
end;
$function$;

create function private.health_verified_document_immutable() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if old.bucket_id='health-medicine-verification' and
 (exists(select 1 from private.health_pharmacy_credentials c where c.regulatory_document_path=old.name and c.revoked_at is null)
 or exists(select 1 from private.health_specialist_credentials c where old.name in (c.regulatory_document_path,c.qualification_document_path) and c.revoked_at is null)) then
 raise exception 'Verified clinical document cannot be overwritten. Submit a new document for physical re-verification';end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
revoke all on function private.health_verified_document_immutable() from public,anon,authenticated;
create trigger health_verified_document_immutable before update or delete on storage.objects for each row execute function private.health_verified_document_immutable();
create index health_unpaid_reservation_expiry_idx on public.health_medicine_orders(reservation_expires_at) where order_status='placed' and payment_status='awaiting_payment';
create index health_specialist_provider_slots_idx on public.health_specialist_bookings(provider_id,preferred_date,preferred_time);
CREATE OR REPLACE FUNCTION public.health_medicine_save_product(p_product_id uuid, p_product_name text, p_product_kind text, p_medicine_classification text, p_brand text, p_description text, p_price_kes numeric, p_quantity_available numeric, p_measurement_unit text, p_image_path text, p_availability_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_business_type text;
  v_id uuid;
  v_requires_prescription boolean:=false;
  v_order_mode text:='cart';
  v_row jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select business_type into v_business_type
  from public.health_medicine_accounts
  where user_id=v_uid and application_status='approved';

  if v_business_type is null then
    raise exception 'Approved Health & Medicine Partner account required';
  end if;

  if char_length(btrim(coalesce(p_product_name,'')))<2 then raise exception 'Product name is required'; end if;
  if p_product_kind not in ('pharmaceutical','optical','medical_supply','orthopaedic_rehab','diagnostic_lab','other_health') then
    raise exception 'Choose a valid Health & Medicine product type';
  end if;

  if v_business_type='pharmacy' and p_product_kind not in ('pharmaceutical','medical_supply','other_health') then
    raise exception 'A Pharmacy profile can list pharmaceuticals, medical supplies and other approved pharmacy items only';
  elsif v_business_type='optics' and p_product_kind not in ('optical','medical_supply') then
    raise exception 'An Optics profile can list optical items and related medical supplies only';
  elsif v_business_type='medical_supplies' and p_product_kind<>'medical_supply' then
    raise exception 'This Medical Supplies profile can list medical supplies only';
  elsif v_business_type='orthopaedic_rehab' and p_product_kind not in ('orthopaedic_rehab','medical_supply') then
    raise exception 'This Orthopaedic / Rehabilitation profile can list orthopaedic, rehabilitation and related medical supplies only';
  elsif v_business_type='laboratory_diagnostics' and p_product_kind not in ('diagnostic_lab','medical_supply') then
    raise exception 'This Laboratory / Diagnostics profile can list diagnostic/lab and related medical supplies only';
  elsif v_business_type='other_health' and p_product_kind<>'other_health' then
    raise exception 'This Other Health profile can list only its approved Other Health items';
  end if;

  if p_product_kind='pharmaceutical' then
    if v_business_type<>'pharmacy' then raise exception 'Only an approved Pharmacy partner can list medicines'; end if;
    if p_medicine_classification not in ('otc','prescription_required') then
      raise exception 'Choose whether this medicine is OTC or Prescription Required';
    end if;
    v_requires_prescription:=p_medicine_classification='prescription_required';
    v_order_mode:='cart';
  else
    p_medicine_classification:='non_medicine';
    v_requires_prescription:=false;
    v_order_mode:='cart';
  end if;

  if coalesce(p_price_kes,-1)<0 then raise exception 'Enter a valid price'; end if;
  if coalesce(p_quantity_available,-1)<0 then raise exception 'Enter a valid quantity'; end if;
  if nullif(btrim(coalesce(p_measurement_unit,'')),'') is null then raise exception 'Measurement unit is required'; end if;
  if nullif(btrim(coalesce(p_image_path,'')),'') is null then raise exception 'Product image is required'; end if;
  if p_availability_status not in ('available','out_of_stock','inactive') then raise exception 'Choose a valid availability status'; end if;

  if p_product_id is null then
    insert into public.health_medicine_products(
      provider_id,product_name,product_kind,medicine_classification,requires_prescription,
      brand,description,price_kes,quantity_available,measurement_unit,image_path,availability_status,
      order_mode,approval_status,admin_notes,submitted_at,approved_at,approved_by,updated_at
    ) values (
      v_uid,btrim(p_product_name),p_product_kind,p_medicine_classification,v_requires_prescription,
      nullif(btrim(coalesce(p_brand,'')),''),nullif(btrim(coalesce(p_description,'')),''),
      p_price_kes,p_quantity_available,btrim(p_measurement_unit),btrim(p_image_path),p_availability_status,
      v_order_mode,'pending',null,now(),null,null,now()
    ) returning id into v_id;
  else
    perform 1 from public.health_medicine_products where id=p_product_id and provider_id=v_uid for update;
    if exists(select 1 from public.health_medicine_order_items i join public.health_medicine_orders o on o.id=i.order_id where i.product_id=p_product_id and o.reservation_key is not null and o.order_status not in ('delivered','cancelled')) then
      raise exception 'Item has an outstanding Health order. Finish or cancel it before editing; existing stock and classification must stay stable';end if;
    update public.health_medicine_products set
      product_name=btrim(p_product_name),product_kind=p_product_kind,
      medicine_classification=p_medicine_classification,requires_prescription=v_requires_prescription,
      brand=nullif(btrim(coalesce(p_brand,'')),''),description=nullif(btrim(coalesce(p_description,'')),''),
      price_kes=p_price_kes,quantity_available=p_quantity_available,measurement_unit=btrim(p_measurement_unit),
      image_path=btrim(p_image_path),availability_status=p_availability_status,
      order_mode=v_order_mode,approval_status='pending',admin_notes=null,submitted_at=now(),
      approved_at=null,approved_by=null,updated_at=now()
    where id=p_product_id and provider_id=v_uid
      and approval_status in ('pending','changes_requested','approved','rejected')
    returning id into v_id;

    if v_id is null then raise exception 'Health & Medicine product not found or locked for review'; end if;
  end if;

  select to_jsonb(p) into v_row from public.health_medicine_products p where p.id=v_id;
  return v_row;
end;
$function$;
CREATE OR REPLACE FUNCTION public.health_medicine_list_own_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_rows jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if not exists(select 1 from public.health_medicine_accounts h where h.user_id=v_uid) then
    raise exception 'Health & Medicine Partner account required';
  end if;

  select coalesce(jsonb_agg(
    to_jsonb(o)||jsonb_build_object(
      'items',coalesce((
        select jsonb_agg(to_jsonb(i) order by i.created_at)
        from public.health_medicine_order_items i where i.order_id=o.id
      ),'[]'::jsonb)
    ) order by o.created_at desc
  ),'[]'::jsonb)
  into v_rows
  from public.health_medicine_orders o
  where o.provider_id=v_uid and o.payment_status<>'awaiting_payment';

  return v_rows;
end;
$function$;

create function public.admin_get_health_payment_review(p_record_id uuid,p_kind text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare o public.health_medicine_orders%rowtype; b public.health_specialist_bookings%rowtype; d jsonb; amt numeric; msg text;
begin
 if auth.uid() is null or not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 if p_kind='health_specialist_booking' then
 select * into b from public.health_specialist_bookings where id=p_record_id and payment_status='submitted';
 if not found then raise exception 'Booking not awaiting verification';end if;
 d:=b.payment_destination;amt:=b.booking_fee_kes;msg:=b.payment_message;
 elsif p_kind in ('health_medicine_order','health_cod_upfront') then
 select * into o from public.health_medicine_orders where id=p_record_id;
 if not found then raise exception 'Health order not found';end if;
 if p_kind='health_cod_upfront' and o.cod_delivery_fee_status='submitted' then d:=o.payment_destination;amt:=o.delivery_fee_kes;msg:=o.cod_delivery_fee_reference;
 elsif p_kind='health_medicine_order' and o.payment_status='submitted' then d:=o.payment_destination;amt:=o.grand_total_kes;msg:=o.payment_message;
 else raise exception 'Health payment not awaiting verification';end if;
 else raise exception 'Unsupported Health payment kind';end if;
 if d is null then raise exception 'Historical payment has no frozen receiving account. Reconcile separately; do not verify against a new assignment';end if;
 return jsonb_build_object('amount_kes',amt,'submitted_reference',private.health_reference(msg),'requires_customer_match',true,'destination',d||jsonb_build_object('till_number',case when d->>'account_type'='mpesa_till' then d->>'number' end,'paybill_number',case when d->>'account_type'='mpesa_paybill' then d->>'number' end),'healthPayment',true);
end $$;
revoke all on function public.admin_get_health_payment_review(uuid,text) from public,anon;
grant execute on function public.admin_get_health_payment_review(uuid,text) to authenticated;

CREATE OR REPLACE FUNCTION public.public_list_health_specialist_services()
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'booking_fee_kes',coalesce((select specialist_booking_fee_kes from public.health_medicine_settings where id=1),50),
    'payment',(
      select jsonb_build_object('account_type',p.account_type,'available',true)
      from public.payment_account_assignments a
      join public.payment_accounts p on p.id=a.account_id
      where a.function_code='service_payments' and p.status='active'
      limit 1
    ),
    'services',coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',s.id,
        'provider_id',s.provider_id,
        'provider_name',h.business_name,
        'specialist_name',h.owner_name,
        'profile_picture_path',h.profile_picture_path,
        'service_name',s.service_name,
        'specialty',s.specialty,
        'description',s.description,
        'consultation_fee_kes',s.consultation_fee_kes,
        'duration_minutes',s.duration_minutes,
        'service_mode',s.service_mode,
        'availability_notes',s.availability_notes,
        'image_path',s.image_path,
        'county',h.county,
        'sub_county',h.sub_county,
        'town',h.town,
        'location_details',h.location_details,
        'shop_map_link',h.shop_map_link
      ) order by s.updated_at desc)
      from public.health_specialist_services s
      join public.health_medicine_accounts h on h.user_id=s.provider_id
      where h.application_status='approved'
        and h.business_type='health_specialist' and private.health_specialist_active(h.user_id)
        and h.availability_status<>'closed'
        and s.approval_status='approved'
        and s.listing_status='active'
    ),'[]'::jsonb)
  );
$function$;
