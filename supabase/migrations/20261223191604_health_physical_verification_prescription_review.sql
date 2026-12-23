-- Physical pharmacy verification and prescription review before any payment.
-- Additive, no verified pharmacy is created or activated by this migration.
create table if not exists private.health_pharmacy_credentials (
  provider_id uuid primary key references public.health_medicine_accounts(user_id) on delete restrict,
  responsible_name text not null, practitioner_registration text not null, premises_licence text not null,
  valid_until date not null, verified_at timestamptz not null default now(),
  verified_by uuid not null references auth.users(id) on delete restrict,
  application_approved_at timestamptz not null, regulatory_document_path text not null,
  revoked_at timestamptz, revoked_by uuid references auth.users(id) on delete restrict,
  verification_note text not null
);
create table if not exists private.health_prescription_reviews (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete restrict,
  provider_id uuid not null references public.health_medicine_accounts(user_id) on delete restrict,
  items_snapshot jsonb not null, prescription_path text not null,
  status text not null default 'pending' check(status in ('pending','approved','declined','consumed')),
  submitted_at timestamptz not null default now(), expires_at timestamptz not null default (now()+interval '24 hours'),
  reviewed_at timestamptz, reviewed_by uuid references auth.users(id) on delete restrict,
  decision_reason text, credential_verified_at timestamptz, consumed_at timestamptz,
  unique(customer_id,prescription_path)
);
create index if not exists health_rx_review_customer_idx on private.health_prescription_reviews(customer_id,submitted_at desc);
create index if not exists health_rx_review_provider_idx on private.health_prescription_reviews(provider_id,status,submitted_at desc);
alter table private.health_pharmacy_credentials enable row level security;
alter table private.health_prescription_reviews enable row level security;
revoke all on private.health_pharmacy_credentials,private.health_prescription_reviews from public,anon,authenticated;
alter table public.health_medicine_orders add column if not exists prescription_review_id uuid references private.health_prescription_reviews(id) on delete restrict;
create unique index if not exists health_medicine_order_rx_review_unique on public.health_medicine_orders(prescription_review_id) where prescription_review_id is not null;

create or replace function private.health_pharmacist_active(p_provider uuid)
returns boolean language sql stable security definer set search_path='' as $fn$
 select exists(select 1 from private.health_pharmacy_credentials c
 join public.health_medicine_accounts h on h.user_id=c.provider_id
 where c.provider_id=p_provider and c.revoked_at is null
   and c.valid_until >= (now() at time zone 'Africa/Nairobi')::date
   and h.business_type='pharmacy' and h.application_status='approved'
   and h.approved_at=c.application_approved_at
   and h.regulatory_licence_path=c.regulatory_document_path
   and lower(btrim(h.owner_name))=lower(btrim(c.responsible_name)));
$fn$;
revoke all on function private.health_pharmacist_active(uuid) from public,anon,authenticated;

create or replace function public.admin_health_verify_pharmacy(p_provider_id uuid,p_decision text,p_responsible_name text default null,p_practitioner_registration text default null,p_premises_licence text default null,p_valid_until date default null,p_notes text default null)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare h public.health_medicine_accounts%rowtype; v_before jsonb; v_after jsonb;
begin
 if auth.uid() is null or not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
 if p_decision is null or p_decision not in ('verify','revoke') or length(btrim(coalesce(p_notes,'')))<10 then raise exception 'Record a meaningful physical verification or revocation reason'; end if;
 select * into h from public.health_medicine_accounts where user_id=p_provider_id for update;
 if not found or h.business_type<>'pharmacy' then raise exception 'Pharmacy account required'; end if;
 select to_jsonb(c) into v_before from private.health_pharmacy_credentials c where provider_id=p_provider_id;
 if p_decision='verify' then
   if h.application_status<>'approved' or h.approved_at is null or h.regulatory_licence_path is null then raise exception 'First approve the pharmacy and its regulatory document'; end if;
   if lower(btrim(coalesce(p_responsible_name,'')))<>lower(btrim(h.owner_name)) then raise exception 'Verified practitioner must be the named responsible person on this account'; end if;
   if length(btrim(coalesce(p_practitioner_registration,'')))<3 or length(btrim(coalesce(p_premises_licence,'')))<3 or p_valid_until is null or p_valid_until < (now() at time zone 'Africa/Nairobi')::date then raise exception 'Record practitioner registration, premises licence and current expiry'; end if;
   if not exists(select 1 from storage.objects where bucket_id='health-medicine-verification' and name=h.regulatory_licence_path and split_part(name,'/',1)=p_provider_id::text) then raise exception 'Regulatory document is missing from the pharmacy private documents'; end if;
   insert into private.health_pharmacy_credentials(provider_id,responsible_name,practitioner_registration,premises_licence,valid_until,verified_at,verified_by,application_approved_at,regulatory_document_path,verification_note)
   values(p_provider_id,btrim(p_responsible_name),btrim(p_practitioner_registration),btrim(p_premises_licence),p_valid_until,now(),auth.uid(),h.approved_at,h.regulatory_licence_path,btrim(p_notes))
   on conflict(provider_id) do update set responsible_name=excluded.responsible_name,practitioner_registration=excluded.practitioner_registration,premises_licence=excluded.premises_licence,valid_until=excluded.valid_until,verified_at=excluded.verified_at,verified_by=excluded.verified_by,application_approved_at=excluded.application_approved_at,regulatory_document_path=excluded.regulatory_document_path,verification_note=excluded.verification_note,revoked_at=null,revoked_by=null;
 else
   update private.health_pharmacy_credentials set revoked_at=now(),revoked_by=auth.uid(),verification_note=btrim(p_notes) where provider_id=p_provider_id and revoked_at is null;
   if not found then raise exception 'No active verification to revoke'; end if;
 end if;
 select to_jsonb(c) into v_after from private.health_pharmacy_credentials c where provider_id=p_provider_id;
 perform private.write_admin_audit('health.pharmacy_credential.'||p_decision,'health_pharmacy',p_provider_id::text,v_before,v_after,jsonb_build_object('notes',p_notes));
 return jsonb_build_object('ok',true,'active',private.health_pharmacist_active(p_provider_id));
end;
$fn$;

create or replace function public.admin_list_health_pharmacy_verifications()
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 if not private.is_leogo_admin('approvals.read') then raise exception 'Approval permission required'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('provider_id',h.user_id,'responsible_name',h.owner_name,'active',private.health_pharmacist_active(h.user_id),'valid_until',c.valid_until,'verified_at',c.verified_at)) from public.health_medicine_accounts h left join private.health_pharmacy_credentials c on c.provider_id=h.user_id where h.business_type='pharmacy'),'[]'::jsonb);
end;
$fn$;

-- Canonical, independently validated item fingerprint; no client-supplied price/classification is trusted.
create or replace function private.health_rx_cart(p_items jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare item jsonb; p public.health_medicine_products%rowtype; h public.health_medicine_accounts%rowtype; v_provider uuid; v_qty numeric; v_seen uuid[]:='{}'; v_items jsonb:='[]'; any_rx boolean:=false;
begin
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 50 then raise exception 'Invalid Health cart'; end if;
 for item in select * from jsonb_array_elements(p_items) loop
   v_qty:=coalesce((item->>'quantity')::numeric,0);
   if v_qty<=0 or v_qty>10000 or (item->>'product_id')::uuid=any(v_seen) then raise exception 'Invalid or duplicate Health cart item'; end if;
   select * into p from public.health_medicine_products where id=(item->>'product_id')::uuid and approval_status='approved' and availability_status='available' and order_mode='cart';
   if not found or p.quantity_available<v_qty then raise exception 'Health cart item is no longer available'; end if;
   select * into h from public.health_medicine_accounts where user_id=p.provider_id and application_status='approved' and availability_status<>'closed';
   if not found then raise exception 'Health provider is unavailable'; end if;
   if v_provider is null then v_provider=p.provider_id; elsif v_provider<>p.provider_id then raise exception 'Use a single Health Partner per cart'; end if;
   v_seen=array_append(v_seen,p.id);
   any_rx=any_rx or p.requires_prescription;
   v_items=v_items||jsonb_build_array(jsonb_build_object('product_id',p.id,'quantity',v_qty,'name',p.product_name,'unit_price_kes',p.price_kes,'requires_prescription',p.requires_prescription));
 end loop;
 if not any_rx or not private.health_pharmacist_active(v_provider) then raise exception 'Prescription review requires an available physically verified pharmacy'; end if;
 select jsonb_agg(x order by x->>'product_id') into v_items from jsonb_array_elements(v_items) x;
 return jsonb_build_object('provider_id',v_provider,'items',v_items);
end;
$fn$;
revoke all on function private.health_rx_cart(jsonb) from public,anon,authenticated;

create or replace function public.customer_submit_health_prescription_review(p_items jsonb,p_prescription_path text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare v_uid uuid:=auth.uid(); cart jsonb; r private.health_prescription_reviews%rowtype; v_path text:=btrim(coalesce(p_prescription_path,''));
begin
 if v_uid is null then raise exception 'Sign in required'; end if;
 cart:=private.health_rx_cart(p_items);
 if split_part(v_path,'/',1)<>v_uid::text or not exists(select 1 from storage.objects where bucket_id='health-prescriptions' and name=v_path) then raise exception 'Upload your own private prescription first'; end if;
 select * into r from private.health_prescription_reviews where customer_id=v_uid and prescription_path=v_path;
 if found then
   if r.items_snapshot<>cart->'items' then raise exception 'Prescription review cannot be reused for a different cart'; end if;
   return jsonb_build_object('review_id',r.id,'status',case when r.expires_at<=now() then 'expired' else r.status end);
 end if;
 insert into private.health_prescription_reviews(customer_id,provider_id,items_snapshot,prescription_path)
 values(v_uid,(cart->>'provider_id')::uuid,cart->'items',v_path) returning * into r;
 perform private.notify_partner(r.provider_id,'health_medicine','health_prescription_review','Prescription review requested','A customer requested a private prescription review. Review in the Health Partner portal before payment.','health_prescription_review',r.id,'health-orders','{}'::jsonb);
 return jsonb_build_object('review_id',r.id,'status',r.status,'expires_at',r.expires_at);
end;
$fn$;

create or replace function public.customer_health_prescription_review_status(p_items jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare v_uid uuid:=auth.uid(); cart jsonb; r private.health_prescription_reviews%rowtype;
begin
 if v_uid is null then raise exception 'Sign in required'; end if;
 cart:=private.health_rx_cart(p_items);
 select * into r from private.health_prescription_reviews where customer_id=v_uid and provider_id=(cart->>'provider_id')::uuid and items_snapshot=cart->'items' order by submitted_at desc limit 1;
 if not found then return jsonb_build_object('status','not_submitted'); end if;
 if r.expires_at<=now() then return jsonb_build_object('status','expired'); end if;
 if r.status='approved' and not exists(select 1 from private.health_pharmacy_credentials c where c.provider_id=r.provider_id and c.verified_at=r.credential_verified_at and c.revoked_at is null) then return jsonb_build_object('status','expired'); end if;
 return jsonb_build_object('review_id',r.id,'status',r.status,'expires_at',r.expires_at,'decision_reason',r.decision_reason,'prescription_path',case when r.status='approved' then r.prescription_path else null end);
end;
$fn$;

create or replace function public.health_list_own_prescription_reviews()
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if not private.health_pharmacist_active(auth.uid()) then return '[]'::jsonb; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('review_id',r.id,'items',r.items_snapshot,'prescription_path',r.prescription_path,'status',case when r.expires_at<=now() then 'expired' else r.status end,'submitted_at',r.submitted_at,'expires_at',r.expires_at) order by r.submitted_at desc) from private.health_prescription_reviews r where r.provider_id=auth.uid() and r.status in ('pending','approved','declined') and r.expires_at>now()),'[]'::jsonb);
end;
$fn$;

create or replace function public.health_review_prescription(p_review_id uuid,p_decision text,p_reason text default null)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare r private.health_prescription_reviews%rowtype; cart jsonb; current_credential timestamptz;
begin
 if auth.uid() is null or not private.health_pharmacist_active(auth.uid()) then raise exception 'A physically verified pharmacist account is required'; end if;
 if p_decision is null or p_decision not in ('approved','declined') or (p_decision='declined' and coalesce(p_reason,'') not in ('document_unreadable','requires_clarification','cannot_fulfil')) then raise exception 'Choose a valid review outcome'; end if;
 select * into r from private.health_prescription_reviews where id=p_review_id and provider_id=auth.uid() for update;
 if not found or r.status<>'pending' or r.expires_at<=now() then raise exception 'Review is unavailable or expired'; end if;
 if p_decision='approved' then
   if not exists(select 1 from storage.objects where bucket_id='health-prescriptions' and name=r.prescription_path) then raise exception 'Prescription file is missing'; end if;
   cart:=private.health_rx_cart(r.items_snapshot);
   if cart->'items'<>r.items_snapshot then raise exception 'The requested items changed. Ask customer to submit again'; end if;
 end if;
 select verified_at into current_credential from private.health_pharmacy_credentials where provider_id=auth.uid();
 update private.health_prescription_reviews set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now(),decision_reason=case when p_decision='declined' then p_reason end,credential_verified_at=current_credential where id=r.id;
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(r.customer_id,'order','Prescription review update',case when p_decision='approved' then 'Your prescription review was approved. Return to your Health cart and confirm availability before payment.' else 'Your prescription review needs attention. Return to your Health cart or contact the pharmacy.' end,'health_prescription_review',r.id,'health_rx_review_'||r.id::text,'orders','{}'::jsonb);
 return jsonb_build_object('ok',true,'status',p_decision);
end;
$fn$;

-- Private documents are readable only by their customer, approved specific pharmacy, or existing authorized Admin.
create or replace function private.health_can_read_prescription(p_path text)
returns boolean language sql stable security definer set search_path='' as $fn$
 select auth.uid() is not null and private.health_pharmacist_active(auth.uid()) and exists (
 select 1 from private.health_prescription_reviews r where r.provider_id=auth.uid() and r.prescription_path=p_path
 and (r.status='consumed' or (r.status in ('pending','approved') and r.expires_at>now()))
 );
$fn$;
create or replace function private.health_prescription_is_linked(p_path text)
returns boolean language sql stable security definer set search_path='' as $fn$
 select auth.uid() is not null and (exists(select 1 from private.health_prescription_reviews r where r.customer_id=auth.uid() and r.prescription_path=p_path)
 or exists(select 1 from public.health_medicine_orders o where o.customer_id=auth.uid() and o.prescription_path=p_path));
$fn$;
revoke all on function private.health_can_read_prescription(text),private.health_prescription_is_linked(text) from public,anon;
grant execute on function private.health_can_read_prescription(text),private.health_prescription_is_linked(text) to authenticated;
drop policy if exists health_prescription_read_authorized on storage.objects;
create policy health_prescription_read_authorized on storage.objects for select to authenticated using (
 bucket_id='health-prescriptions' and ((storage.foldername(name))[1]=(select auth.uid())::text or private.health_can_read_prescription(name) or private.is_leogo_admin('orders.read') or private.is_leogo_admin('approvals.read')));
drop policy if exists health_prescription_delete_unsubmitted_own on storage.objects;
create policy health_prescription_delete_unsubmitted_own on storage.objects for delete to authenticated using (
 bucket_id='health-prescriptions' and (storage.foldername(name))[1]=(select auth.uid())::text and not private.health_prescription_is_linked(name));

revoke all on function public.admin_health_verify_pharmacy(uuid,text,text,text,text,date,text),public.admin_list_health_pharmacy_verifications(),public.customer_submit_health_prescription_review(jsonb,text),public.customer_health_prescription_review_status(jsonb),public.health_list_own_prescription_reviews(),public.health_review_prescription(uuid,text,text) from public,anon;
grant execute on function public.admin_health_verify_pharmacy(uuid,text,text,text,text,date,text),public.admin_list_health_pharmacy_verifications(),public.customer_submit_health_prescription_review(jsonb,text),public.customer_health_prescription_review_status(jsonb),public.health_list_own_prescription_reviews(),public.health_review_prescription(uuid,text,text) to authenticated;

-- Replace temporary holds with the exact credential and review gates. No pharmacy receives automatic verification.

create or replace function public.public_list_health_medicine()
returns jsonb
language sql
security definer
set search_path=''
as $function$
  select jsonb_build_object(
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
$function$;
create or replace function public.customer_create_health_medicine_order(
  p_items jsonb,
  p_receiver_name text,
  p_contact_number text,
  p_delivery_zone text,
  p_county text default null,
  p_sub_county text default null,
  p_estate text default null,
  p_landmark text default null,
  p_location_link text default null,
  p_pickup_station_id uuid default null,
  p_payment_method text default null,
  p_payment_message text default null
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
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
  v_seen uuid[]:='{}';
  v_prescription_path text:=nullif(btrim(coalesce(p_items->0->>'prescription_path','')),'');
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Health cart is empty'; end if;
  if p_delivery_zone not in ('pickup','cbd','estate','outside') then raise exception 'Choose a supported delivery zone'; end if;
  if p_payment_method not in ('till','paybill','cod') then raise exception 'Choose Till, Paybill or Cash on Delivery'; end if;
  if char_length(btrim(coalesce(p_receiver_name,'')))<2 or char_length(btrim(coalesce(p_contact_number,'')))<7 then
    raise exception 'Receiver name and contact are required';
  end if;
  if p_delivery_zone='pickup' and p_pickup_station_id is null then raise exception 'Choose a pickup station'; end if;
  if p_payment_method<>'cod' and char_length(btrim(coalesce(p_payment_message,'')))<3 then
    raise exception 'Add the M-Pesa payment confirmation message';
  end if;
  if p_payment_method='cod' and char_length(btrim(coalesce(p_payment_message,'')))<3 then
    raise exception 'Add the Transport & Parcel Delivery payment confirmation for Cash on Delivery';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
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
  v_payment_status:=case when p_payment_method='cod' then 'cod_due' else 'submitted' end;

  insert into public.health_medicine_orders(
    order_reference,customer_id,provider_id,receiver_name,contact_number,
    delivery_zone,county,sub_county,estate,landmark,location_link,pickup_station_id,
    items_subtotal_kes,service_fee_kes,pickup_fee_kes,delivery_fee_kes,grand_total_kes,
    payment_method,payment_status,payment_message,prescription_required,prescription_path,prescription_review_id
  ) values (
    v_ref,v_uid,v_provider,btrim(p_receiver_name),btrim(p_contact_number),
    p_delivery_zone,nullif(btrim(coalesce(p_county,'')),''),
    nullif(btrim(coalesce(p_sub_county,'')),''),
    nullif(btrim(coalesce(p_estate,'')),''),
    nullif(btrim(coalesce(p_landmark,'')),''),
    nullif(btrim(coalesce(p_location_link,'')),''),
    p_pickup_station_id,v_subtotal,v_service,v_pickup,v_delivery,v_total,
    p_payment_method,v_payment_status,nullif(btrim(coalesce(p_payment_message,'')),''),
    v_prescription_required,v_prescription_path,v_review_id
  ) returning id into v_order_id;

  for v_item in select * from jsonb_array_elements(p_items)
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

  perform private.notify_partner(
    v_provider,'health_medicine','new_health_order','New Health & Medicine order',
    'A customer placed Health & Medicine order '||v_ref||
      case when v_prescription_required then ' with a doctor prescription attached.' else '.' end,
    'health_medicine_order',v_order_id,'health-orders',
    jsonb_build_object(
      'order_reference',v_ref,
      'grand_total_kes',v_total,
      'payment_status',v_payment_status,
      'prescription_required',v_prescription_required
    )
  );

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values (
    v_uid,'order','Health & Medicine order placed',
    'Your Health & Medicine order '||v_ref||' was created successfully.',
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
revoke all on function public.customer_create_health_medicine_order(jsonb,text,text,text,text,text,text,text,text,uuid,text,text) from public,anon;
grant execute on function public.customer_create_health_medicine_order(jsonb,text,text,text,text,text,text,text,text,uuid,text,text) to authenticated;
revoke all on function public.public_list_health_medicine() from public;
grant execute on function public.public_list_health_medicine() to anon,authenticated;

create or replace function private.health_prescription_product_review_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
begin
 if new.product_kind='pharmaceutical' and new.approval_status='approved' and not private.health_pharmacist_active(new.provider_id) then
   raise exception 'Admin must physically verify the responsible pharmacist and premises licence before approving medicines';
 end if;
 return new;
end;
$hold$;
drop trigger if exists health_prescription_product_review_hold on public.health_medicine_products;
create trigger health_prescription_product_review_hold before insert or update of approval_status,requires_prescription,product_kind,provider_id on public.health_medicine_products for each row execute function private.health_prescription_product_review_hold();

create or replace function private.health_prescription_intake_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
declare r private.health_prescription_reviews%rowtype;
begin
 if not new.prescription_required then
   if new.prescription_review_id is not null then raise exception 'Unexpected prescription review for non-prescription order'; end if;
   return new;
 end if;
 select * into r from private.health_prescription_reviews where id=new.prescription_review_id and customer_id=new.customer_id and provider_id=new.provider_id for update;
 if not found or r.status<>'approved' or r.expires_at<=now() or r.prescription_path is distinct from new.prescription_path or not private.health_pharmacist_active(new.provider_id)
    or not exists(select 1 from private.health_pharmacy_credentials c where c.provider_id=new.provider_id and c.verified_at=r.credential_verified_at and c.revoked_at is null) then
   raise exception 'A current approved prescription review is required before placing this Health order';
 end if;
 update private.health_prescription_reviews set status='consumed',consumed_at=now() where id=r.id and status='approved';
 return new;
end;
$hold$;

create or replace function private.health_prescription_fulfillment_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
begin
 if new.order_status in ('accepted','preparing','ready_for_handover','handed_to_leogo') and exists(select 1 from public.health_medicine_order_items i where i.order_id=new.id and i.product_kind='pharmaceutical') and not private.health_pharmacist_active(new.provider_id) then raise exception 'Pharmacist physical credential is not current; contact Admin'; end if;
 if new.order_status in ('accepted','preparing','ready_for_handover','handed_to_leogo','delivered')
    and (new.prescription_required or exists(select 1 from public.health_medicine_order_items i where i.order_id=new.id and i.requires_prescription))
    and (not private.health_pharmacist_active(new.provider_id) or not exists(select 1 from private.health_prescription_reviews r join private.health_pharmacy_credentials c on c.provider_id=r.provider_id and c.verified_at=r.credential_verified_at and c.revoked_at is null where r.id=new.prescription_review_id and r.status='consumed' and r.customer_id=new.customer_id and r.provider_id=new.provider_id and r.prescription_path=new.prescription_path)) then
   raise exception 'Prescription approval or physical credential is not valid for this order; contact Admin';
 end if;
 return new;
end;
$hold$;
revoke all on function private.health_prescription_intake_hold(),private.health_prescription_fulfillment_hold(),private.health_prescription_product_review_hold() from public,anon,authenticated;
