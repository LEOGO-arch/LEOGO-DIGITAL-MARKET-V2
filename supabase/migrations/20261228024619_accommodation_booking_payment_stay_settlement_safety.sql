-- Accommodation booking stabilization. No existing record is marked paid; live collection is disabled by default.
alter table public.accommodation_bookings
 add column if not exists payment_status text not null default 'legacy_unverified' check(payment_status in ('legacy_unverified','unpaid','awaiting_payment','submitted','rejected','verified','refund_pending','refunded')),
 add column if not exists hold_expires_at timestamptz,
 add column if not exists payment_reference text,
 add column if not exists payment_verified_at timestamptz,
 add column if not exists checked_in_at timestamptz,
 add column if not exists checked_out_at timestamptz,
 add column if not exists customer_confirmed_at timestamptz,
 add column if not exists refunded_at timestamptz,
 add column if not exists settled_at timestamptz,
 add column if not exists cancellation_policy_snapshot text;
alter table public.accommodation_bookings drop constraint accommodation_bookings_booking_status_check;
alter table public.accommodation_bookings add constraint accommodation_bookings_booking_status_check check(booking_status in ('pending_host','accepted','rejected','cancelled_by_customer','cancelled_by_host','completed','expired'));
create index if not exists accommodation_bookings_active_unit_dates_idx on public.accommodation_bookings(unit_id,check_in,check_out) where booking_status in ('pending_host','accepted');
create table private.accommodation_collection_control(
 id integer primary key check(id=1), enabled boolean not null default false,
 account_id uuid references public.payment_accounts(id), updated_by uuid references auth.users(id),updated_at timestamptz not null default now()
);
insert into private.accommodation_collection_control(id) values(1);
create table private.accommodation_receipts(
 booking_id uuid primary key references public.accommodation_bookings(id),
 account_id uuid not null references public.payment_accounts(id),
 account_snapshot jsonb not null, issued_at timestamptz not null default now(),
 submitted_at timestamptz, received_at timestamptz, payer_phone text,verified_by uuid references auth.users(id),
 refund_reference text,refund_at timestamptz,refund_by uuid references auth.users(id),
 settlement_reference text,settlement_at timestamptz,settlement_by uuid references auth.users(id),settlement_snapshot jsonb
);
create table private.accommodation_payout_accounts(
 id uuid primary key default gen_random_uuid(), host_id uuid not null references public.accommodation_hosts(id),
 account_name text not null,phone text not null,status text not null default 'pending' check(status in('pending','approved','rejected','retired')),
 submitted_at timestamptz not null default now(),reviewed_at timestamptz,reviewed_by uuid references auth.users(id)
);
create unique index accommodation_one_approved_payout on private.accommodation_payout_accounts(host_id) where status='approved';
alter table private.accommodation_collection_control enable row level security;
alter table private.accommodation_receipts enable row level security;
alter table private.accommodation_payout_accounts enable row level security;
revoke all on private.accommodation_collection_control,private.accommodation_receipts,private.accommodation_payout_accounts from public,anon,authenticated;
create or replace function private.accommodation_expire_unit(p_unit uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 update public.accommodation_bookings set booking_status='expired',updated_at=now() where unit_id=p_unit and booking_status in ('pending_host','accepted') and hold_expires_at<=now() and payment_status not in ('verified','refund_pending','refunded','legacy_unverified') and checked_in_at is null;
end$$;
create table private.accommodation_unit_blocks(
 id uuid primary key default gen_random_uuid(),unit_id uuid not null references public.accommodation_units(id),start_date date not null,end_date date not null check(end_date>start_date and end_date-start_date<=60),quantity smallint not null check(quantity>0),reason text not null,created_at timestamptz not null default now(),released_at timestamptz
);
alter table private.accommodation_unit_blocks enable row level security;
revoke all on private.accommodation_unit_blocks from public,anon,authenticated;
create index accommodation_unit_blocks_dates_idx on private.accommodation_unit_blocks(unit_id,start_date,end_date) where released_at is null;
create or replace function private.accommodation_peak_used(p_unit uuid,p_start date,p_end date) returns integer language sql stable security definer set search_path='' as $$
 select coalesce(max((select count(*)::integer from public.accommodation_bookings b where b.unit_id=p_unit and b.booking_status in ('pending_host','accepted') and b.check_in<=d::date and b.check_out>d::date and (b.hold_expires_at is null or b.hold_expires_at>now() or b.payment_status in ('verified','legacy_unverified'))) + (select coalesce(sum(x.quantity),0)::integer from private.accommodation_unit_blocks x where x.unit_id=p_unit and x.released_at is null and x.start_date<=d::date and x.end_date>d::date)),0) from generate_series(p_start,p_end-1,interval '1 day') d
$$;
create or replace function public.public_accommodation_available_units(p_start date,p_end date,p_guests integer default 1) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if p_start is null or p_end is null or p_start<(now() at time zone 'Africa/Nairobi')::date or p_end<=p_start or p_end-p_start>60 or p_guests is null or p_guests not between 1 and 30 then raise exception 'Choose a valid stay date range of up to 60 nights';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('unit_id',u.id,'available',greatest(0,u.inventory_count-private.accommodation_peak_used(u.id,p_start,p_end)))) from public.accommodation_units u join public.accommodation_properties p on p.id=u.property_id where u.approval_status='approved' and u.is_active and p.approval_status='approved' and p.is_published and private.accommodation_host_is_public(p.host_id) and u.max_guests>=p_guests and exists(select 1 from public.accommodation_unit_rates r where r.unit_id=u.id and r.is_active and r.occupancy_pax>=p_guests)),'[]'::jsonb);
end$$;
create or replace function public.accommodation_provider_list_blocks() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 return coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('unit_name',u.unit_name,'property_name',p.property_name) order by x.start_date) from private.accommodation_unit_blocks x join public.accommodation_units u on u.id=x.unit_id join public.accommodation_properties p on p.id=u.property_id join public.accommodation_hosts h on h.id=p.host_id where h.user_id=auth.uid() and x.released_at is null and x.end_date>(now() at time zone 'Africa/Nairobi')::date),'[]'::jsonb);
end$$;
create or replace function public.accommodation_provider_block_dates(p_unit_id uuid,p_start date,p_end date,p_quantity smallint,p_reason text) returns uuid language plpgsql security definer set search_path='' as $$
declare u public.accommodation_units%rowtype;i uuid;
begin
 select x.* into u from public.accommodation_units x join public.accommodation_properties p on p.id=x.property_id join public.accommodation_hosts h on h.id=p.host_id where x.id=p_unit_id and h.user_id=auth.uid() and h.verification_status='approved' for update of x;
 if not found then raise exception 'Room not found';end if;
 if p_start is null or p_end is null or p_start<(now() at time zone 'Africa/Nairobi')::date or p_end<=p_start or p_end-p_start>60 or p_quantity is null or p_quantity<1 or char_length(btrim(coalesce(p_reason,''))) not between 2 and 300 then raise exception 'Enter valid dates, room count and reason';end if;
 if private.accommodation_peak_used(u.id,p_start,p_end)+p_quantity>u.inventory_count then raise exception 'Blocking these rooms would exceed available inventory';end if;
 insert into private.accommodation_unit_blocks(unit_id,start_date,end_date,quantity,reason) values(u.id,p_start,p_end,p_quantity,btrim(p_reason)) returning id into i;return i;
end$$;
create or replace function public.accommodation_provider_release_block(p_block_id uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid;
begin
 select x.unit_id into u from private.accommodation_unit_blocks x join public.accommodation_units v on v.id=x.unit_id join public.accommodation_properties p on p.id=v.property_id join public.accommodation_hosts h on h.id=p.host_id where x.id=p_block_id and h.user_id=auth.uid() and h.verification_status='approved';
 if u is null then raise exception 'Room block not found';end if;
 perform 1 from public.accommodation_units where id=u for update;
 update private.accommodation_unit_blocks set released_at=now() where id=p_block_id and released_at is null;return found;
end$$;
revoke all on function private.accommodation_peak_used(uuid,date,date) from public,anon,authenticated;
revoke all on function public.public_accommodation_available_units(date,date,integer) from public,anon,authenticated;
grant execute on function public.public_accommodation_available_units(date,date,integer) to anon,authenticated;
revoke all on function public.accommodation_provider_list_blocks(),public.accommodation_provider_block_dates(uuid,date,date,smallint,text),public.accommodation_provider_release_block(uuid) from public,anon,authenticated;
grant execute on function public.accommodation_provider_list_blocks(),public.accommodation_provider_block_dates(uuid,date,date,smallint,text),public.accommodation_provider_release_block(uuid) to authenticated;

create or replace function private.accommodation_guard_unit_change() returns trigger language plpgsql security definer set search_path='' as $$
declare peak int;max_pax int;
begin
 if new.property_id<>old.property_id and exists(select 1 from public.accommodation_bookings where unit_id=old.id) then raise exception 'A room with booking history cannot be moved to another property';end if;
 if new.inventory_count<old.inventory_count or new.max_guests<old.max_guests then
   perform private.accommodation_expire_unit(old.id);
   select coalesce(max(occupied),0),coalesce(max(pax),0) into peak,max_pax from (
     select count(*) occupied,max(b.guests) pax from public.accommodation_bookings b cross join lateral generate_series(greatest(b.check_in,(now() at time zone 'Africa/Nairobi')::date), b.check_out-1,interval '1 day') d
     where b.unit_id=old.id and b.booking_status in ('pending_host','accepted') and b.check_out>(now() at time zone 'Africa/Nairobi')::date group by d
   ) s;
   select greatest(peak,coalesce(max(private.accommodation_peak_used(old.id,x.start_date,x.end_date)),0)) into peak from private.accommodation_unit_blocks x where x.unit_id=old.id and x.released_at is null and x.end_date>(now() at time zone 'Africa/Nairobi')::date;
   if new.inventory_count<peak or new.max_guests<max_pax then raise exception 'Room capacity cannot be reduced below existing reservations';end if;
 end if;
 return new;
end$$;
create trigger accommodation_guard_unit_change before update of property_id,inventory_count,max_guests on public.accommodation_units for each row execute function private.accommodation_guard_unit_change();
create or replace function private.accommodation_claim_reference(p_ref text,p_kind text,p_id uuid,p_amount numeric,p_destination jsonb) returns text language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(p_ref);
begin
 if r is null or p_kind not in ('accommodation_payment','accommodation_refund','accommodation_settlement') or p_amount is null or p_amount<=0 then raise exception 'Exact official transaction reference and amount required';end if;
 perform private.marketplace_assert_reference_available(r,p_kind,p_id);
 if exists(select 1 from private.service_reconciled_references x where x.reference=r) or exists(select 1 from private.weekend_payment_evidence x where private.marketplace_reference(x.provider_reference)=r) or exists(select 1 from public.weekend_shopping_refunds x where private.marketplace_reference(x.refund_reference)=r) or exists(select 1 from public.partner_billing_payments x where x.payment_status='confirmed' and private.marketplace_reference_matches(x.payment_reference,r)) or exists(select 1 from public.group_order_participations x where (x.payment_status in ('verified_paid','refunded') and private.marketplace_reference(x.payment_reference)=r) or (x.refund_status='refunded' and private.marketplace_reference(x.refund_reference)=r)) then raise exception 'This transaction reference has already been reconciled';end if;
 insert into private.marketplace_reconciled_references(reference,payment_kind,record_id,amount_kes,account_snapshot,verified_by) values(r,p_kind,p_id,p_amount,p_destination,auth.uid());
 return r;
end$$;
create or replace function private.accommodation_booking_note(b public.accommodation_bookings,p_event text,p_message text) returns void language plpgsql security definer set search_path='' as $$
declare h uuid;
begin
 select ah.user_id into h from public.accommodation_properties p join public.accommodation_hosts ah on ah.id=p.host_id where p.id=b.property_id;
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(b.customer_id,'accommodation','Accommodation booking update',p_message,'accommodation_booking',b.id,'accommodation_'||p_event,'accommodation',jsonb_build_object('booking_id',b.id,'booking_status',b.booking_status,'payment_status',b.payment_status))
 on conflict(user_id,source_type,source_id,event_key) where source_id is not null do update set message=excluded.message,metadata=excluded.metadata,read_at=null,created_at=now();
 perform private.notify_partner(h,'accommodation','booking_'||p_event,'Accommodation booking update',b.booking_reference||': '||p_message,'accommodation_booking',b.id,'bookings',jsonb_build_object('booking_status',b.booking_status,'payment_status',b.payment_status));
end$$;
create or replace function private.accommodation_is_super_admin() returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.admin_users where user_id=auth.uid() and status='active' and role='super_admin')
$$;
create or replace function public.admin_accommodation_collection_control() returns jsonb language plpgsql security definer set search_path='' as $$
declare c private.accommodation_collection_control%rowtype; a jsonb;
begin
 if not private.is_leogo_admin('approvals.read') then raise exception 'Admin access required';end if;
 select * into c from private.accommodation_collection_control where id=1;
 select jsonb_build_object('id',p.id,'name',p.display_name,'business_name',p.business_name,'till_number',p.till_number) into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where x.function_code='marketplace_orders' and p.status='active' and p.account_type='mpesa_till' and nullif(btrim(p.till_number),'') is not null;
 return jsonb_build_object('enabled',c.enabled,'account_id',c.account_id,'current_official_till',a,'can_manage',private.accommodation_is_super_admin(),'ready',c.enabled and c.account_id::text=a->>'id');
end$$;
create or replace function public.admin_set_accommodation_collections(p_enabled boolean,p_account_id uuid default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.payment_accounts%rowtype; before_row jsonb;
begin
 if not private.accommodation_is_super_admin() then raise exception 'Only Super Admin can change accommodation collections';end if;
 if p_enabled is null then raise exception 'Choose whether to enable collections';end if;
 select to_jsonb(c) into before_row from private.accommodation_collection_control c where id=1 for update;
 if p_enabled then
  select p.* into a from public.payment_accounts p join public.payment_account_assignments x on x.account_id=p.id where x.function_code='marketplace_orders' and p.id=p_account_id and p.status='active' and p.account_type='mpesa_till' and nullif(btrim(p.till_number),'') is not null;
  if not found then raise exception 'Explicitly select the existing active official LEOGO Till';end if;
 end if;
 update private.accommodation_collection_control set enabled=p_enabled,account_id=case when p_enabled then a.id else account_id end,updated_by=auth.uid(),updated_at=now() where id=1;
 perform private.write_admin_audit('accommodation.collections.set','accommodation_collection_control','1',before_row,(select to_jsonb(c) from private.accommodation_collection_control c where id=1),jsonb_build_object('enabled',p_enabled));
 return public.admin_accommodation_collection_control();
end$$;

alter table private.marketplace_reconciled_references drop constraint marketplace_reconciled_references_payment_kind_check;
alter table private.marketplace_reconciled_references add constraint marketplace_reconciled_references_payment_kind_check check(payment_kind in ('marketplace_order','cod_upfront','seller_settlement','weekend_payment','weekend_refund','group_payment','group_refund','accommodation_payment','accommodation_refund','accommodation_settlement'));
create or replace function public.customer_accommodation_payment_details(p_booking_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; c private.accommodation_collection_control%rowtype; a public.payment_accounts%rowtype; d private.accommodation_receipts%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into b from public.accommodation_bookings where id=p_booking_id and customer_id=auth.uid();
 if not found then raise exception 'Booking not found';end if;
 perform 1 from public.accommodation_units where id=b.unit_id for update;
 perform private.accommodation_expire_unit(b.unit_id);
 select * into b from public.accommodation_bookings where id=p_booking_id and customer_id=auth.uid() for update;
 if b.booking_status<>'accepted' or b.payment_status not in ('awaiting_payment','rejected','submitted') or b.hold_expires_at<=now() then raise exception 'This booking is not available for new payment';end if;
 select * into c from private.accommodation_collection_control where id=1 for share;
 if not c.enabled then raise exception 'Accommodation payments are currently paused. Do not send money';end if;
 if not exists(select 1 from public.accommodation_properties p join public.accommodation_units u on u.property_id=p.id where p.id=b.property_id and u.id=b.unit_id and p.approval_status='approved' and p.is_published and u.approval_status='approved' and u.is_active and private.accommodation_host_is_public(p.host_id)) then raise exception 'The property or room is currently unavailable; do not send money';end if;
 select p.* into a from public.payment_accounts p join public.payment_account_assignments x on x.account_id=p.id where x.function_code='marketplace_orders' and p.id=c.account_id and p.status='active' and p.account_type='mpesa_till' and nullif(btrim(p.till_number),'') is not null;
 if not found then raise exception 'Official accommodation payment destination is unavailable';end if;
 insert into private.accommodation_receipts(booking_id,account_id,account_snapshot) values(b.id,a.id,jsonb_build_object('account_id',a.id,'till_number',a.till_number,'business_name',a.business_name,'display_name',a.display_name)) on conflict(booking_id) do nothing;
 select * into d from private.accommodation_receipts where booking_id=b.id;
 if d.account_id<>a.id or d.account_snapshot->>'till_number' is distinct from a.till_number then raise exception 'Payment destination changed; contact LEOGO before paying';end if;
 return d.account_snapshot||jsonb_build_object('amount_kes',b.customer_total_kes,'pay_by',b.hold_expires_at);
end$$;
create or replace function public.customer_accommodation_submit_payment(p_booking_id uuid,p_reference text) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; d private.accommodation_receipts%rowtype; r text:=private.marketplace_reference(p_reference);
begin
 if r is null then raise exception 'Enter the official transaction reference';end if;
 select * into b from public.accommodation_bookings where id=p_booking_id and customer_id=auth.uid() for update;
 if not found then raise exception 'Booking not found';end if;
 select * into d from private.accommodation_receipts where booking_id=b.id;
 if not found or b.booking_status not in ('accepted','expired','cancelled_by_customer','cancelled_by_host') or b.payment_status not in ('awaiting_payment','rejected','submitted') then raise exception 'No existing authorized payment instructions for this booking';end if;
 if b.payment_status='submitted' then
  if b.payment_reference=r then return jsonb_build_object('status','submitted','duplicate',true);end if;
  raise exception 'Existing payment proof is awaiting Admin review';
 end if;
 update public.accommodation_bookings set payment_status='submitted',payment_reference=r,updated_at=now() where id=b.id returning * into b;
 update private.accommodation_receipts set submitted_at=now() where booking_id=b.id;
 perform private.accommodation_booking_note(b,'payment_submitted','Payment evidence submitted; LEOGO must independently verify it. Do not pay twice.');
 return jsonb_build_object('status','submitted');
end$$;
create or replace function public.admin_accommodation_review_payment(p_booking_id uuid,p_decision text,p_evidence jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; d private.accommodation_receipts%rowtype; r text; payer text; received timestamptz; eligible boolean; before_row jsonb;
begin
 if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 if p_decision is null or p_decision not in ('verify','reject') then raise exception 'Choose verify or reject';end if;
 select * into b from public.accommodation_bookings where id=p_booking_id;
 if not found then raise exception 'Booking not found';end if;
 perform 1 from public.accommodation_units where id=b.unit_id for update;
 perform private.accommodation_expire_unit(b.unit_id);
 select * into b from public.accommodation_bookings where id=p_booking_id for update;
 if b.payment_status<>'submitted' then raise exception 'Payment is not awaiting verification';end if;
 select * into d from private.accommodation_receipts where booking_id=b.id for update;
 if not found then raise exception 'Missing original official payment destination';end if;
 before_row:=to_jsonb(b);
 if p_decision='reject' then
  if char_length(btrim(coalesce(p_evidence->>'notes','')))<3 then raise exception 'Add a reason for rejecting payment evidence';end if;
  update public.accommodation_bookings set payment_status='rejected',updated_at=now() where id=b.id returning * into b;
 else
  r:=private.marketplace_reference(p_evidence->>'reference');payer:=private.group_normalized_phone(p_evidence->>'payer_phone');received:=(p_evidence->>'received_at')::timestamptz;
  if r is null or r is distinct from b.payment_reference or (p_evidence->>'amount')::numeric is distinct from b.customer_total_kes or btrim(p_evidence->>'till_number') is distinct from d.account_snapshot->>'till_number' or payer is null or received is null or received<d.issued_at or received>now()+interval '5 minutes' then raise exception 'Reference, exact amount, official Till, payer and receipt time must match independent evidence';end if;
  r:=private.accommodation_claim_reference(r,'accommodation_payment',b.id,b.customer_total_kes,d.account_snapshot||jsonb_build_object('payer_phone',payer,'received_at',received));
  eligible:=b.booking_status='accepted' and b.hold_expires_at>now() and received<=b.hold_expires_at and b.check_out>(now() at time zone 'Africa/Nairobi')::date and exists(select 1 from public.accommodation_properties p join public.accommodation_units u on u.property_id=p.id where p.id=b.property_id and u.id=b.unit_id and p.approval_status='approved' and p.is_published and u.approval_status='approved' and u.is_active and private.accommodation_host_is_public(p.host_id));
  update private.accommodation_receipts set received_at=received,payer_phone=payer,verified_by=auth.uid() where booking_id=b.id;
  update public.accommodation_bookings set payment_status=case when eligible then 'verified' else 'refund_pending' end,payment_verified_at=now(),booking_status=case when eligible then booking_status when booking_status='accepted' then 'expired' else booking_status end,updated_at=now() where id=b.id returning * into b;
 end if;
 perform private.write_admin_audit('accommodation.payment.'||p_decision,'accommodation_booking',b.id::text,before_row,to_jsonb(b),jsonb_build_object('notes',p_evidence->>'notes'));
 perform private.accommodation_booking_note(b,'payment_'||p_decision,case when b.payment_status='verified' then 'Your accommodation payment was independently verified. Your stay is confirmed.' when b.payment_status='refund_pending' then 'Your funds were verified, but the booking is no longer available. Admin must reconcile a refund.' else 'Payment evidence was rejected. Contact LEOGO or submit corrected proof; do not pay again.' end);
 return jsonb_build_object('payment_status',b.payment_status,'booking_status',b.booking_status);
end$$;
create or replace function public.accommodation_manage_stay(p_booking_id uuid,p_action text,p_notes text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; h public.accommodation_hosts%rowtype; actor uuid:=auth.uid(); admin_ok boolean; before_row jsonb; msg text; localday date:=(now() at time zone 'Africa/Nairobi')::date;
begin
 if actor is null then raise exception 'Sign in required';end if;
 select * into b from public.accommodation_bookings where id=p_booking_id;
 if not found then raise exception 'Booking not found';end if;
 select ah.* into h from public.accommodation_hosts ah join public.accommodation_properties p on p.host_id=ah.id where p.id=b.property_id;
 admin_ok:=private.is_leogo_admin('approvals.manage');
 if actor<>b.customer_id and actor<>h.user_id and not admin_ok then raise exception 'Booking not found';end if;
 perform 1 from public.accommodation_units where id=b.unit_id for update;
 perform private.accommodation_expire_unit(b.unit_id);
 select * into b from public.accommodation_bookings where id=p_booking_id for update;
 before_row:=to_jsonb(b);
 if p_action='cancel' then
  if b.booking_status not in ('pending_host','accepted') or b.checked_in_at is not null or b.payment_status='legacy_unverified' then raise exception 'This booking needs manual reconciliation; it cannot be cancelled here';end if;
  if char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Provide a cancellation reason';end if;
  update public.accommodation_bookings set booking_status=case when actor=b.customer_id then 'cancelled_by_customer' else 'cancelled_by_host' end,payment_status=case when payment_status='verified' then 'refund_pending' else payment_status end,host_response=case when actor<>b.customer_id then left(btrim(p_notes),1000) else host_response end,updated_at=now() where id=b.id returning * into b;
  msg:=case when b.payment_status='refund_pending' then 'Booking cancelled. Admin must independently reconcile and complete the refund under the booking terms.' when b.payment_status='submitted' then 'Booking cancelled. Admin will review your already submitted payment evidence.' else 'Booking cancelled; room inventory released.' end;
 elsif p_action='check_in' then
  if actor<>h.user_id or h.verification_status not in ('approved','suspended') then raise exception 'Only the responsible accommodation provider can record check-in';end if;
  if b.booking_status<>'accepted' or b.payment_status<>'verified' or b.checked_in_at is not null or localday<b.check_in or localday>=b.check_out then raise exception 'Verified payment and a valid stay date are required for check-in';end if;
  update public.accommodation_bookings set checked_in_at=now(),updated_at=now() where id=b.id returning * into b; msg:='Property recorded your check-in.';
 elsif p_action='check_out' then
  if actor<>h.user_id or h.verification_status not in ('approved','suspended') then raise exception 'Only the responsible accommodation provider can record checkout';end if;
  if b.booking_status<>'accepted' or b.payment_status<>'verified' or b.checked_in_at is null or b.checked_out_at is not null or localday<b.check_out then raise exception 'Verified payment, recorded check-in and scheduled checkout date are required';end if;
  update public.accommodation_bookings set checked_out_at=now(),updated_at=now() where id=b.id returning * into b; msg:='Property recorded checkout. Please confirm that your stay was completed.';
 elsif p_action='confirm_completed' then
  if actor<>b.customer_id then raise exception 'Only the booking customer can confirm the completed stay';end if;
  if b.booking_status<>'accepted' or b.payment_status<>'verified' or b.checked_in_at is null or b.checked_out_at is null or b.customer_confirmed_at is not null then raise exception 'Verified payment, check-in and checkout must be recorded first';end if;
  update public.accommodation_bookings set booking_status='completed',customer_confirmed_at=now(),updated_at=now() where id=b.id returning * into b; msg:='Stay confirmed completed. The hotel net is now eligible for independently verified settlement.';
 else raise exception 'Unsupported stay action';end if;
 if admin_ok and actor<>h.user_id and actor<>b.customer_id then perform private.write_admin_audit('accommodation.stay.'||p_action,'accommodation_booking',b.id::text,before_row,to_jsonb(b),jsonb_build_object('notes',p_notes));end if;
 perform private.accommodation_booking_note(b,p_action,msg);
 return jsonb_build_object('status',b.booking_status,'payment_status',b.payment_status);
end$$;
create or replace function public.admin_accommodation_complete_refund(p_booking_id uuid,p_evidence jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; d private.accommodation_receipts%rowtype; r text; sent timestamptz; recipient text; before_row jsonb;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Refund management permission required';end if;
 select * into b from public.accommodation_bookings where id=p_booking_id for update;
 if not found or b.payment_status<>'refund_pending' or b.checked_in_at is not null or b.settled_at is not null then raise exception 'Booking is not eligible for a full verified refund';end if;
 select * into d from private.accommodation_receipts where booking_id=b.id for update;
 if not found or d.received_at is null or d.payer_phone is null then raise exception 'Original verified payment evidence is missing';end if;
 recipient:=private.group_normalized_phone(p_evidence->>'recipient_phone');sent:=(p_evidence->>'sent_at')::timestamptz;
 if recipient is distinct from d.payer_phone or (p_evidence->>'amount')::numeric is distinct from b.customer_total_kes or sent is null or sent<d.received_at or sent>now()+interval '5 minutes' then raise exception 'Refund must match the full received amount, original verified payer and valid transfer time';end if;
 r:=private.accommodation_claim_reference(p_evidence->>'reference','accommodation_refund',b.id,b.customer_total_kes,jsonb_build_object('recipient_phone',recipient,'sent_at',sent));
 before_row:=to_jsonb(b);
 update private.accommodation_receipts set refund_reference=r,refund_at=sent,refund_by=auth.uid() where booking_id=b.id;
 update public.accommodation_bookings set payment_status='refunded',refunded_at=now(),updated_at=now() where id=b.id returning * into b;
 perform private.write_admin_audit('accommodation.refund.completed','accommodation_booking',b.id::text,before_row,to_jsonb(b),jsonb_build_object('reference',r));
 perform private.accommodation_booking_note(b,'refunded','Your full accommodation refund has been independently verified. Reference: '||r);
 return jsonb_build_object('payment_status','refunded');
end$$;

create or replace function public.accommodation_provider_submit_payout_account(p_name text,p_phone text) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid; ph text:=private.group_normalized_phone(p_phone); i uuid;
begin
 select id into h from public.accommodation_hosts where user_id=auth.uid() and verification_status='approved' for update;
 if h is null then raise exception 'Approved Accommodation Provider required';end if;
 if ph is null or char_length(btrim(coalesce(p_name,''))) not between 2 and 120 then raise exception 'Enter the registered M-Pesa name and Kenyan phone';end if;
 if exists(select 1 from private.accommodation_payout_accounts where host_id=h and status='pending') then raise exception 'A payout account is already awaiting Admin verification';end if;
 insert into private.accommodation_payout_accounts(host_id,account_name,phone) values(h,btrim(p_name),ph) returning id into i;
 return jsonb_build_object('id',i,'status','pending');
end$$;
create or replace function public.accommodation_provider_payout_accounts() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'account_name',a.account_name,'phone',a.phone,'status',a.status) order by a.submitted_at desc) from private.accommodation_payout_accounts a join public.accommodation_hosts h on h.id=a.host_id where h.user_id=auth.uid() and a.status in ('pending','approved','rejected')),'[]'::jsonb);
end$$;
create or replace function public.admin_accommodation_payout_accounts() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required';end if;
 return coalesce((select jsonb_agg(to_jsonb(a)||jsonb_build_object('business_name',h.business_name) order by a.submitted_at desc) from private.accommodation_payout_accounts a join public.accommodation_hosts h on h.id=a.host_id where a.status in ('pending','approved')),'[]'::jsonb);
end$$;
create or replace function public.admin_accommodation_review_payout_account(p_account_id uuid,p_decision text,p_verified_name text default null,p_verified_phone text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare a private.accommodation_payout_accounts%rowtype;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required';end if;
 if p_decision is null or p_decision not in ('approve','reject') then raise exception 'Choose approve or reject';end if;
 select * into a from private.accommodation_payout_accounts where id=p_account_id;
 if not found then raise exception 'Payout account not found';end if;
 perform 1 from public.accommodation_hosts where id=a.host_id for update;
 select * into a from private.accommodation_payout_accounts where id=p_account_id for update;
 if a.status<>'pending' then raise exception 'Payout account already reviewed';end if;
 if p_decision='approve' then
  if lower(btrim(coalesce(p_verified_name,''))) is distinct from lower(a.account_name) or private.group_normalized_phone(p_verified_phone) is distinct from a.phone then raise exception 'Independently verify the registered name and number before approval';end if;
  update private.accommodation_payout_accounts set status='retired' where host_id=a.host_id and status='approved';
 end if;
 update private.accommodation_payout_accounts set status=case when p_decision='approve' then 'approved' else 'rejected' end,reviewed_at=now(),reviewed_by=auth.uid() where id=a.id;
 perform private.write_admin_audit('accommodation.payout_account.'||p_decision,'accommodation_payout_account',a.id::text,to_jsonb(a),(select to_jsonb(x) from private.accommodation_payout_accounts x where x.id=a.id),'{}');
 return jsonb_build_object('decision',p_decision);
end$$;
create or replace function public.admin_accommodation_record_settlement(p_booking_id uuid,p_account_id uuid,p_evidence jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; d private.accommodation_receipts%rowtype; a private.accommodation_payout_accounts%rowtype; h uuid; r text; sent timestamptz; recipient text; snap jsonb; before_row jsonb;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required';end if;
 select * into b from public.accommodation_bookings where id=p_booking_id for update;
 if not found or b.booking_status<>'completed' or b.payment_status<>'verified' or b.checked_in_at is null or b.checked_out_at is null or b.customer_confirmed_at is null or b.refunded_at is not null or b.settled_at is not null or b.hotel_net_amount_kes<=0 then raise exception 'Only independently paid, customer-confirmed completed stays are eligible for settlement';end if;
 select host_id into h from public.accommodation_properties where id=b.property_id;
 perform 1 from public.accommodation_hosts where id=h for update;
 select * into a from private.accommodation_payout_accounts where id=p_account_id and host_id=h and status='approved' for update;
 if not found then raise exception 'Choose the approved payout account belonging to this hotel';end if;
 select * into d from private.accommodation_receipts where booking_id=b.id for update;
 if not found or d.received_at is null or d.verified_by is null then raise exception 'Original verified booking payment evidence is missing';end if;
 recipient:=private.group_normalized_phone(p_evidence->>'recipient_phone');sent:=(p_evidence->>'sent_at')::timestamptz;
 if recipient is distinct from a.phone or lower(btrim(coalesce(p_evidence->>'recipient_name',''))) is distinct from lower(a.account_name) or (p_evidence->>'amount')::numeric is distinct from b.hotel_net_amount_kes or sent is null or sent<b.customer_confirmed_at or sent>now()+interval '5 minutes' then raise exception 'Settlement must match the exact hotel net, approved recipient name and number, and valid transfer time';end if;
 snap:=jsonb_build_object('account_id',a.id,'account_name',a.account_name,'phone',a.phone,'sent_at',sent);
 r:=private.accommodation_claim_reference(p_evidence->>'reference','accommodation_settlement',b.id,b.hotel_net_amount_kes,snap);
 before_row:=to_jsonb(b);
 update private.accommodation_receipts set settlement_reference=r,settlement_at=sent,settlement_by=auth.uid(),settlement_snapshot=snap where booking_id=b.id;
 update public.accommodation_bookings set settled_at=now(),updated_at=now() where id=b.id returning * into b;
 perform private.write_admin_audit('accommodation.settlement.completed','accommodation_booking',b.id::text,before_row,to_jsonb(b),jsonb_build_object('reference',r,'amount_kes',b.hotel_net_amount_kes));
 perform private.accommodation_booking_note(b,'settled','Hotel settlement was recorded after independent verification. Reference: '||r);
 return jsonb_build_object('settled_at',b.settled_at);
end$$;
create or replace function private.accommodation_lifecycle_fields(b public.accommodation_bookings) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('booking_status',case when b.booking_status in ('pending_host','accepted') and b.hold_expires_at<=now() and b.payment_status not in ('verified','refund_pending','refunded','legacy_unverified') and b.checked_in_at is null then 'expired' else b.booking_status end,
 'payment_status',b.payment_status,'hold_expires_at',b.hold_expires_at,'payment_reference',b.payment_reference,'payment_verified_at',b.payment_verified_at,'checked_in_at',b.checked_in_at,'checked_out_at',b.checked_out_at,'customer_confirmed_at',b.customer_confirmed_at,'refunded_at',b.refunded_at,'settled_at',b.settled_at,'cancellation_policy_snapshot',b.cancellation_policy_snapshot,
 'payment_instructions_issued',exists(select 1 from private.accommodation_receipts where booking_id=b.id),
 'collections_enabled',coalesce((select c.enabled and exists(select 1 from public.payment_account_assignments x join public.payment_accounts a on a.id=x.account_id where x.function_code='marketplace_orders' and a.id=c.account_id and a.status='active' and a.account_type='mpesa_till') from private.accommodation_collection_control c where c.id=1),false))
$$;
create or replace function public.customer_list_accommodation_bookings_v2() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 return coalesce((select jsonb_agg(to_jsonb(b)||private.accommodation_lifecycle_fields(b)||jsonb_build_object('review_submitted',exists(select 1 from public.accommodation_unit_reviews r where r.booking_id=b.id)) order by b.created_at desc) from public.accommodation_bookings b where customer_id=auth.uid()),'[]'::jsonb);
end$$;
create or replace function public.accommodation_provider_list_bookings_v2() returns jsonb language sql security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(x)||private.accommodation_lifecycle_fields(b)||jsonb_build_object('settlement_reference',d.settlement_reference) order by x.created_at desc),'[]'::jsonb)
 from public.accommodation_provider_list_bookings() x join public.accommodation_bookings b on b.id=x.id left join private.accommodation_receipts d on d.booking_id=b.id
$$;
create or replace function public.admin_list_accommodation_bookings_v2() returns jsonb language sql security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(x)||private.accommodation_lifecycle_fields(b)||jsonb_build_object('receipt_destination',d.account_snapshot,'receipt_payer',d.payer_phone,'receipt_issued_at',d.issued_at,'refund_reference',d.refund_reference,'settlement_reference',d.settlement_reference,'approved_payout_account',case when private.is_leogo_admin('settlements.manage') and a.id is not null then jsonb_build_object('id',a.id,'account_name',a.account_name,'phone',a.phone) else null end) order by x.created_at desc),'[]'::jsonb)
 from public.admin_list_accommodation_bookings() x join public.accommodation_bookings b on b.id=x.id left join private.accommodation_receipts d on d.booking_id=b.id left join private.accommodation_payout_accounts a on a.host_id=x.host_id and a.status='approved'
$$;
create or replace function public.customer_submit_accommodation_review(p_booking_id uuid,p_rating smallint,p_comment text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.accommodation_bookings%rowtype; i uuid;
begin
 select * into b from public.accommodation_bookings where id=p_booking_id and customer_id=auth.uid();
 if not found or b.booking_status<>'completed' or b.payment_status<>'verified' or b.customer_confirmed_at is null then raise exception 'Only the customer of a verified completed stay can review it';end if;
 if p_rating is null or p_rating not between 1 and 5 or char_length(coalesce(p_comment,''))>1000 then raise exception 'Rating must be 1 to 5; comment maximum 1000 characters';end if;
 insert into public.accommodation_unit_reviews(booking_id,unit_id,customer_id,rating,comment) values(b.id,b.unit_id,b.customer_id,p_rating,nullif(btrim(coalesce(p_comment,'')),'')) returning id into i;
 return jsonb_build_object('id',i,'status','submitted');
end$$;
create or replace function public.admin_accommodation_list_reviews() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not private.is_leogo_admin('approvals.read') then raise exception 'Admin access required';end if;
 return coalesce((select jsonb_agg(to_jsonb(r)||jsonb_build_object('property_name',b.property_name_snapshot,'booking_reference',b.booking_reference) order by r.created_at desc) from public.accommodation_unit_reviews r join public.accommodation_bookings b on b.id=r.booking_id where r.moderation_status='submitted'),'[]'::jsonb);
end$$;
create or replace function public.admin_accommodation_review_rating(p_review_id uuid,p_decision text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required';end if;
 if p_decision is null or p_decision not in ('approve','reject') then raise exception 'Choose approval or rejection';end if;
 update public.accommodation_unit_reviews set moderation_status=case when p_decision='approve' then 'approved' else 'rejected' end,reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() where id=p_review_id and moderation_status='submitted';
 if not found then raise exception 'Review is no longer awaiting moderation';end if;
 return jsonb_build_object('decision',p_decision);
end$$;

create or replace function private.accommodation_check_verification_document(p_uid uuid,p_path text,p_required boolean default false) returns void language plpgsql security definer set search_path='' as $$
begin
 if nullif(btrim(coalesce(p_path,'')),'') is null then
  if p_required then raise exception 'Upload a genuine identification document before approval';end if;return;
 end if;
 if split_part(p_path,'/',1)<>p_uid::text or not exists(select 1 from storage.objects o where o.bucket_id='accommodation-verification' and o.name=p_path) then raise exception 'Verification document must be uploaded to the provider private folder';end if;
end$$;
create or replace function private.accommodation_validate_host_approval() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.verification_status='approved' and (old.verification_status is distinct from new.verification_status or old.business_id_document_path is distinct from new.business_id_document_path or old.passport_photo_path is distinct from new.passport_photo_path or old.business_licence_path is distinct from new.business_licence_path or old.registration_certificate_path is distinct from new.registration_certificate_path or old.other_permit_paths is distinct from new.other_permit_paths) then
  perform private.accommodation_check_verification_document(new.user_id,new.business_id_document_path,true);
  perform private.accommodation_check_verification_document(new.user_id,new.passport_photo_path);
  perform private.accommodation_check_verification_document(new.user_id,new.business_licence_path);
  perform private.accommodation_check_verification_document(new.user_id,new.registration_certificate_path);
  perform private.accommodation_check_verification_document(new.user_id,unnest(new.other_permit_paths));
 end if;return new;
end$$;
create trigger accommodation_validate_host_approval before update on public.accommodation_hosts for each row execute function private.accommodation_validate_host_approval();

CREATE OR REPLACE FUNCTION public.prepare_accommodation_booking()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_property public.accommodation_properties%rowtype;
  v_unit public.accommodation_units%rowtype;
  v_rate public.accommodation_unit_rates%rowtype;
  v_settings public.accommodation_finance_settings%rowtype;
  v_nights integer;
  v_phone text;
  v_hotel_amount integer;
  v_hotel_commission integer;
  v_customer_service_fee integer;
  v_peak_occupancy integer;
begin
  if v_user_id is null then raise exception 'Authentication required.'; end if;
  if new.idempotency_key is null then raise exception 'A booking submission key is required.'; end if;

  if new.check_in is null or new.check_out is null or new.check_in < (now() at time zone 'Africa/Nairobi')::date or new.check_out<=new.check_in or new.check_out-new.check_in>60 then
    raise exception 'Choose valid future check-in and check-out dates (maximum 60 nights).';
  end if;
  select * into v_unit from public.accommodation_units where id=new.unit_id and property_id=new.property_id and is_active and approval_status='approved' for update;
  if not found then raise exception 'This room or unit is not available for booking.'; end if;
  select * into v_property from public.accommodation_properties where id=new.property_id and approval_status='approved' and is_published for share;
  if not found or not private.accommodation_host_is_public(v_property.host_id) then raise exception 'This accommodation is not available for booking.'; end if;
  perform private.accommodation_expire_unit(new.unit_id);
  v_peak_occupancy:=private.accommodation_peak_used(v_unit.id,new.check_in,new.check_out);
  if v_peak_occupancy>=v_unit.inventory_count then raise exception 'No room inventory is available for the selected dates.'; end if;

  if new.rate_id is null then raise exception 'Choose an accommodation rate.'; end if;
  select * into v_rate
  from public.accommodation_unit_rates
  where id=new.rate_id and unit_id=new.unit_id and is_active=true;
  if not found then raise exception 'This accommodation rate is not available.'; end if;


  v_nights:=new.check_out-new.check_in;
  if v_nights>60 then raise exception 'A single booking request cannot exceed 60 nights.'; end if;

  if new.guests<1
     or new.guests>v_unit.max_guests
     or new.guests>v_rate.occupancy_pax then
    raise exception 'The guest count exceeds the selected rate occupancy.';
  end if;

  if char_length(btrim(coalesce(new.guest_name,''))) not between 2 and 120 then
    raise exception 'Enter the guest name.';
  end if;

  v_phone:=regexp_replace(btrim(coalesce(new.guest_phone,'')),'[^0-9+]','','g');
  if v_phone~'^0[17][0-9]{8}$' then
    v_phone:='+254'||substr(v_phone,2);
  elsif v_phone~'^254[17][0-9]{8}$' then
    v_phone:='+'||v_phone;
  elsif v_phone~'^[17][0-9]{8}$' then
    v_phone:='+254'||v_phone;
  end if;
  if v_phone!~'^[+]254[17][0-9]{8}$' then
    raise exception 'Enter a valid Kenyan phone number in +254 format.';
  end if;

  if char_length(btrim(coalesce(new.special_requests,'')))>1000 then
    raise exception 'Special requests are too long.';
  end if;

  select * into v_settings
  from public.accommodation_finance_settings
  where id=1;
  if not found then
    v_settings.id:=1;
    v_settings.hotel_commission_percent:=10;
    v_settings.customer_service_fee_percent:=3;
  end if;

  v_hotel_amount:=v_rate.nightly_price_kes*v_nights;
  v_hotel_commission:=round(v_hotel_amount*v_settings.hotel_commission_percent/100.0)::integer;
  v_customer_service_fee:=round(v_hotel_amount*v_settings.customer_service_fee_percent/100.0)::integer;

  new.id:=gen_random_uuid();
  new.booking_reference:='ACM-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));
  new.customer_id:=v_user_id;
  new.nights:=v_nights;
  new.guest_name:=btrim(new.guest_name);
  new.guest_phone:=v_phone;
  new.special_requests:=nullif(btrim(coalesce(new.special_requests,'')),'');
  new.property_name_snapshot:=v_property.property_name;
  new.unit_name_snapshot:=v_unit.unit_name;
  new.rate_name_snapshot:=v_rate.rate_name;
  new.meal_plan_snapshot:=v_rate.meal_plan;
  new.occupancy_type_snapshot:=v_rate.occupancy_type;
  new.occupancy_pax_snapshot:=v_rate.occupancy_pax;
  new.nightly_price_kes:=v_rate.nightly_price_kes;

  new.hotel_booking_amount_kes:=v_hotel_amount;
  new.hotel_commission_percent:=v_settings.hotel_commission_percent;
  new.hotel_commission_kes:=v_hotel_commission;
  new.customer_service_fee_percent:=v_settings.customer_service_fee_percent;
  new.customer_service_fee_kes:=v_customer_service_fee;
  new.customer_total_kes:=v_hotel_amount+v_customer_service_fee;
  new.hotel_net_amount_kes:=v_hotel_amount-v_hotel_commission;
  new.leogo_revenue_kes:=v_hotel_commission+v_customer_service_fee;
  new.total_amount_kes:=new.customer_total_kes;

  new.booking_status:='pending_host';
  new.payment_status:='unpaid'; new.hold_expires_at:=least(now()+interval '24 hours',(new.check_out::timestamp at time zone 'Africa/Nairobi'));
  new.payment_verified_at:=null; new.checked_in_at:=null; new.checked_out_at:=null; new.customer_confirmed_at:=null; new.refunded_at:=null; new.settled_at:=null; new.payment_reference:=null; new.cancellation_policy_snapshot:=v_property.cancellation_policy;
  new.host_response:=null;
  new.created_at:=now();
  new.updated_at:=now();
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.accommodation_provider_save_unit_with_rates(p_unit_id uuid, p_property_id uuid, p_room_category text, p_unit_name text, p_description text, p_max_guests smallint, p_beds_description text, p_inventory_count smallint, p_unit_image_url text, p_gallery_image_urls text[], p_amenities text[], p_rates jsonb, p_submit boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_host uuid;
  v_id uuid;
  v_existing public.accommodation_units%rowtype;
  v_rate jsonb;
  v_rate_name text;
  v_meal_plan text;
  v_occupancy_type text;
  v_pax integer;
  v_price integer;
  v_base_price integer := null;
  v_has_bed_only boolean := false;
  v_has_bb_1 boolean := false;
  v_has_bb_2 boolean := false;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select id into v_host
  from public.accommodation_hosts
  where user_id=v_uid and verification_status='approved';

  if v_host is null then
    raise exception 'Approved Accommodation Provider account required';
  end if;

  if not exists (
    select 1 from public.accommodation_properties
    where id=p_property_id and host_id=v_host
  ) then
    raise exception 'Property not found';
  end if;

  if char_length(btrim(coalesce(p_room_category,''))) < 2 then
    raise exception 'Room category is required';
  end if;

  if char_length(btrim(coalesce(p_unit_name,''))) < 2 then
    raise exception 'Room / unit name is required';
  end if;

  if coalesce(p_max_guests,0) < 1 then
    raise exception 'Maximum guests must be at least 1';
  end if;

  if coalesce(p_inventory_count,0) < 1 then
    raise exception 'Inventory must be at least 1';
  end if;

  if p_rates is null or jsonb_typeof(p_rates) <> 'array' or jsonb_array_length(p_rates)=0 then
    raise exception 'Add room pricing before submission';
  end if;

  for v_rate in select value from jsonb_array_elements(p_rates)
  loop
    v_rate_name := btrim(coalesce(v_rate->>'rate_name',''));
    v_meal_plan := coalesce(v_rate->>'meal_plan','bed_only');
    v_occupancy_type := coalesce(v_rate->>'occupancy_type','custom');
    v_pax := coalesce((v_rate->>'occupancy_pax')::integer,0);
    v_price := coalesce((v_rate->>'nightly_price_kes')::integer,0);

    if char_length(v_rate_name) < 2 then
      raise exception 'Every rate plan needs a name';
    end if;
    if v_price <= 0 then
      raise exception 'Every rate plan needs a valid nightly price';
    end if;
    if v_pax < 1 or v_pax > p_max_guests then
      raise exception 'Every rate plan must have a valid pax count within the room maximum';
    end if;
    if v_meal_plan not in ('bed_only','bed_breakfast','half_board','full_board','self_catering','other') then
      raise exception 'Unsupported meal plan';
    end if;
    if v_occupancy_type not in ('single','double','triple','family','custom') then
      raise exception 'Unsupported occupancy type';
    end if;

    v_base_price := case when v_base_price is null then v_price else least(v_base_price,v_price) end;
    if v_meal_plan='bed_only' then v_has_bed_only := true; end if;
    if v_meal_plan='bed_breakfast' and v_pax=1 then v_has_bb_1 := true; end if;
    if v_meal_plan='bed_breakfast' and v_pax=2 then v_has_bb_2 := true; end if;
  end loop;

  if not v_has_bed_only then raise exception 'Bed Only price is required'; end if;
  if not v_has_bb_1 then raise exception 'Bed & Breakfast for 1 pax price is required'; end if;
  if p_max_guests >= 2 and not v_has_bb_2 then
    raise exception 'Bed & Breakfast for 2 pax price is required';
  end if;

  if p_unit_id is not null then
    select u.* into v_existing
    from public.accommodation_units u
    join public.accommodation_properties p on p.id=u.property_id
    where u.id=p_unit_id and p.host_id=v_host
    for update;

    if not found then raise exception 'Room / unit not found'; end if;
    if v_existing.approval_status='suspended' then
      raise exception 'This room / unit is suspended. Contact LEOGO Admin';
    end if;

    update public.accommodation_units
    set property_id=p_property_id,
        room_category=btrim(p_room_category),
        unit_name=btrim(p_unit_name),
        description=nullif(btrim(coalesce(p_description,'')),''),
        nightly_price_kes=v_base_price,
        max_guests=p_max_guests,
        beds_description=nullif(btrim(coalesce(p_beds_description,'')),''),
        inventory_count=p_inventory_count,
        unit_image_url=coalesce(nullif(btrim(coalesce(p_unit_image_url,'')),''),unit_image_url),
        gallery_image_urls=case when coalesce(array_length(p_gallery_image_urls,1),0)>0 then p_gallery_image_urls else gallery_image_urls end,
        amenities=coalesce(p_amenities,'{}'),
        approval_status=case when p_submit then 'submitted' else 'draft' end,
        is_active=false,
        submitted_at=case when p_submit then now() else submitted_at end,
        reviewed_at=null,
        reviewed_by=null,
        admin_notes=null,
        updated_at=now()
    where id=p_unit_id
    returning id into v_id;
  else
    insert into public.accommodation_units(
      property_id,room_category,unit_name,description,nightly_price_kes,max_guests,beds_description,
      inventory_count,unit_image_url,gallery_image_urls,amenities,approval_status,is_active,submitted_at
    ) values(
      p_property_id,btrim(p_room_category),btrim(p_unit_name),nullif(btrim(coalesce(p_description,'')),''),
      v_base_price,p_max_guests,nullif(btrim(coalesce(p_beds_description,'')),''),
      p_inventory_count,nullif(btrim(coalesce(p_unit_image_url,'')),''),
      coalesce(p_gallery_image_urls,'{}'),coalesce(p_amenities,'{}'),
      case when p_submit then 'submitted' else 'draft' end,false,
      case when p_submit then now() else null end
    )
    returning id into v_id;
  end if;

  update public.accommodation_unit_rates set is_active=false,updated_at=now() where unit_id=v_id and is_active;
  delete from public.accommodation_unit_rates r where r.unit_id=v_id and not exists(select 1 from public.accommodation_bookings b where b.rate_id=r.id);

  for v_rate in select value from jsonb_array_elements(p_rates)
  loop
    insert into public.accommodation_unit_rates(
      unit_id,rate_name,meal_plan,occupancy_type,occupancy_pax,nightly_price_kes,is_active
    ) values(
      v_id,
      btrim(v_rate->>'rate_name'),
      v_rate->>'meal_plan',
      v_rate->>'occupancy_type',
      (v_rate->>'occupancy_pax')::smallint,
      (v_rate->>'nightly_price_kes')::integer,
      true
    );
  end loop;

  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.accommodation_provider_replace_unit_rates(p_unit_id uuid, p_rates jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_host uuid;
  v_item jsonb;
  v_count int:=0;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  select id into v_host from public.accommodation_hosts where user_id=v_uid and verification_status='approved';
  if v_host is null then raise exception 'Approved Accommodation Provider account required'; end if;
  perform 1 from public.accommodation_units where id=p_unit_id for update;
  if not exists(
    select 1 from public.accommodation_units u
    join public.accommodation_properties p on p.id=u.property_id
    where u.id=p_unit_id and p.host_id=v_host and u.approval_status<>'suspended'
  ) then raise exception 'Room / unit not found'; end if;
  if jsonb_typeof(coalesce(p_rates,'[]'::jsonb))<>'array' then raise exception 'Rates must be a list'; end if;

  update public.accommodation_unit_rates set is_active=false,updated_at=now() where unit_id=p_unit_id and is_active;
  delete from public.accommodation_unit_rates r where r.unit_id=p_unit_id and not exists(select 1 from public.accommodation_bookings b where b.rate_id=r.id);

  for v_item in select value from jsonb_array_elements(coalesce(p_rates,'[]'::jsonb))
  loop
    if char_length(btrim(coalesce(v_item->>'rate_name','')))<2 then raise exception 'Every rate needs a name'; end if;
    if coalesce((v_item->>'nightly_price_kes')::integer,0)<=0 then raise exception 'Every rate needs a valid nightly price'; end if;
    if coalesce((v_item->>'occupancy_pax')::smallint,0)<1 or (v_item->>'occupancy_pax')::smallint>(select max_guests from public.accommodation_units where id=p_unit_id) then raise exception 'Every rate needs a valid occupancy'; end if;

    insert into public.accommodation_unit_rates(
      unit_id,rate_name,meal_plan,occupancy_type,occupancy_pax,nightly_price_kes,is_active
    ) values(
      p_unit_id,
      btrim(v_item->>'rate_name'),
      coalesce(nullif(v_item->>'meal_plan',''),'bed_only'),
      coalesce(nullif(v_item->>'occupancy_type',''),'single'),
      coalesce((v_item->>'occupancy_pax')::smallint,1),
      (v_item->>'nightly_price_kes')::integer,
      coalesce((v_item->>'is_active')::boolean,true)
    );
    v_count:=v_count+1;
  end loop;

  if v_count=0 then raise exception 'Add at least one room / unit rate'; end if;

  update public.accommodation_units u
  set nightly_price_kes=(
    select min(r.nightly_price_kes) from public.accommodation_unit_rates r where r.unit_id=u.id and r.is_active=true
  ),
  approval_status='submitted',is_active=false,submitted_at=now(),reviewed_at=null,reviewed_by=null,admin_notes=null,updated_at=now()
  where u.id=p_unit_id;

  return jsonb_build_object('ok',true,'unit_id',p_unit_id,'rate_count',v_count);
end $function$;

CREATE OR REPLACE FUNCTION public.admin_review_accommodation_unit(p_unit_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_before jsonb; v_after jsonb; v_host_user uuid;
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision is null or p_decision not in ('approve','reject','under_review') then raise exception 'Choose approve, reject or under review'; end if;
  select to_jsonb(u),h.user_id into v_before,v_host_user
  from public.accommodation_units u
  join public.accommodation_properties p on p.id=u.property_id
  join public.accommodation_hosts h on h.id=p.host_id
  where u.id=p_unit_id for update;
  if v_before is null then raise exception 'Accommodation room / unit not found'; end if;

  if p_decision='approve' and not exists(select 1 from public.accommodation_units u join public.accommodation_properties p on p.id=u.property_id join public.accommodation_hosts h on h.id=p.host_id where u.id=p_unit_id and p.approval_status='approved' and p.is_published and h.verification_status='approved' and exists(select 1 from public.accommodation_unit_rates r where r.unit_id=u.id and r.is_active) and not exists(select 1 from public.accommodation_unit_rates r where r.unit_id=u.id and r.is_active and r.occupancy_pax>u.max_guests) and u.nightly_price_kes=(select min(r.nightly_price_kes) from public.accommodation_unit_rates r where r.unit_id=u.id and r.is_active)) then raise exception 'Approve the property and valid active room rates first';end if;
  update public.accommodation_units set
    approval_status=case p_decision when 'approve' then 'approved' when 'reject' then 'rejected' else 'under_review' end,
    is_active=case when p_decision='approve' then true else false end,
    approved_at=case when p_decision='approve' then now() else approved_at end,
    reviewed_at=now(),reviewed_by=auth.uid(),admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
    updated_at=now()
  where id=p_unit_id and approval_status in ('submitted','under_review');
  if not found then raise exception 'Room / unit has already been reviewed'; end if;
  select to_jsonb(u) into v_after from public.accommodation_units u where id=p_unit_id;

  perform private.notify_partner(v_host_user,'accommodation','accommodation_unit_'||p_decision,
    case p_decision when 'approve' then 'Room / unit approved' when 'reject' then 'Room / unit rejected' else 'Room / unit under review' end,
    case p_decision when 'approve' then 'LEOGO Admin approved your accommodation room / unit.'
      when 'reject' then 'LEOGO Admin rejected your accommodation room / unit.' else 'LEOGO Admin is reviewing your accommodation room / unit.' end
      ||case when nullif(btrim(coalesce(p_notes,'')),'') is null then '' else ' Admin note: '||btrim(p_notes) end,
    'accommodation_unit',p_unit_id,'accommodation-properties',
    jsonb_build_object('status',case p_decision when 'approve' then 'approved' when 'reject' then 'rejected' else 'under_review' end)
  );
  perform private.write_admin_audit('approval.accommodation_unit.'||p_decision,'accommodation_unit',p_unit_id::text,v_before,v_after,jsonb_build_object('notes',p_notes));
  return jsonb_build_object('ok',true,'unit_id',p_unit_id,'decision',p_decision);
end $function$;

CREATE OR REPLACE FUNCTION public.accommodation_provider_list_catalogue()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid(); v_host uuid; v_properties jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  select id into v_host from public.accommodation_hosts where user_id=v_uid and verification_status='approved';
  if v_host is null then raise exception 'Approved Accommodation Provider account required'; end if;

  select coalesce(jsonb_agg(
    to_jsonb(p) || jsonb_build_object(
      'units',coalesce((
        select jsonb_agg(
          to_jsonb(u) || jsonb_build_object(
            'rates',coalesce((select jsonb_agg(to_jsonb(r) order by r.nightly_price_kes,r.created_at) from public.accommodation_unit_rates r where r.unit_id=u.id and r.is_active),'[]'::jsonb)
          )
          order by u.created_at desc
        )
        from public.accommodation_units u where u.property_id=p.id
      ),'[]'::jsonb)
    )
    order by p.created_at desc
  ),'[]'::jsonb)
  into v_properties
  from public.accommodation_properties p
  where p.host_id=v_host;

  return jsonb_build_object('host_id',v_host,'properties',v_properties);
end $function$;

CREATE OR REPLACE FUNCTION public.admin_list_accommodation_unit_approvals()
 RETURNS TABLE(kind text, record_id uuid, applicant_id uuid, applicant_name text, applicant_email text, title text, subtitle text, amount_kes numeric, status text, submitted_at timestamp with time zone, payload jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.is_leogo_admin('approvals.read') then
    raise exception 'Admin access required';
  end if;

  return query
  select
    'accommodation_unit'::text,
    u.id,
    h.user_id,
    h.business_name,
    au.email::text,
    'Accommodation Room / Unit'::text,
    p.property_name||' · '||u.room_category||' · '||u.unit_name||' · From KSh '||u.nightly_price_kes::text||'/night',
    u.nightly_price_kes::numeric,
    u.approval_status,
    coalesce(u.submitted_at,u.created_at),
    to_jsonb(u) ||
      jsonb_build_object(
        'property_name',p.property_name,
        'property_status',p.approval_status,
        'host_name',h.business_name,
        'rates',coalesce((
          select jsonb_agg(to_jsonb(r) order by r.nightly_price_kes,r.created_at)
          from public.accommodation_unit_rates r
          where r.unit_id=u.id and r.is_active
        ),'[]'::jsonb)
      )
  from public.accommodation_units u
  join public.accommodation_properties p on p.id=u.property_id
  join public.accommodation_hosts h on h.id=p.host_id
  left join auth.users au on au.id=h.user_id
  where u.approval_status in ('submitted','under_review')
  order by coalesce(u.submitted_at,u.created_at) desc;
end;
$function$;

CREATE OR REPLACE FUNCTION public.accommodation_provider_respond_booking(p_booking_id uuid, p_action text, p_response text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_host_id uuid;
  v_booking public.accommodation_bookings%rowtype;
  v_status text;
  v_message text;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select h.id into v_host_id
  from public.accommodation_hosts h
  where h.user_id=v_uid and h.verification_status='approved';

  if v_host_id is null then
    raise exception 'Approved Accommodation Provider account required';
  end if;

  if p_action='accept' and not private.partner_has_active_subscription(v_uid,'accommodation') then raise exception 'Renew the accommodation subscription before accepting bookings';end if;
  if p_action not in ('accept','reject') then
    raise exception 'Choose accept or reject';
  end if;

  perform 1 from public.accommodation_units u join public.accommodation_bookings b on b.unit_id=u.id join public.accommodation_properties p on p.id=b.property_id where b.id=p_booking_id and p.host_id=v_host_id for update of u;
  perform private.accommodation_expire_unit((select b.unit_id from public.accommodation_bookings b join public.accommodation_properties p on p.id=b.property_id where b.id=p_booking_id and p.host_id=v_host_id));
  select b.* into v_booking
  from public.accommodation_bookings b
  join public.accommodation_properties p on p.id=b.property_id
  where b.id=p_booking_id
    and p.host_id=v_host_id
  for update;

  if not found then raise exception 'Accommodation booking not found'; end if;
  if v_booking.booking_status <> 'pending_host' then
    raise exception 'This booking has already been responded to';
  end if;

  if p_action='reject' and char_length(btrim(coalesce(p_response,''))) < 3 then
    raise exception 'Add a short reason before rejecting the booking';
  end if;

  if char_length(btrim(coalesce(p_response,''))) > 1000 then
    raise exception 'Response is too long';
  end if;

  if v_booking.hold_expires_at is null or v_booking.hold_expires_at<=now() or v_booking.check_out<=(now() at time zone 'Africa/Nairobi')::date then raise exception 'Booking request is expired or needs historical reconciliation';end if;
  if p_action='accept' and not exists(select 1 from public.accommodation_properties p join public.accommodation_units u on u.property_id=p.id where p.id=v_booking.property_id and u.id=v_booking.unit_id and p.approval_status='approved' and p.is_published and u.approval_status='approved' and u.is_active) then raise exception 'Property and room approval must remain active';end if;
  v_status := case when p_action='accept' then 'accepted' else 'rejected' end;

  update public.accommodation_bookings
  set booking_status=v_status,
      host_response=nullif(btrim(coalesce(p_response,'')),''),
      hold_expires_at=case when p_action='accept' then least(now()+interval '3 hours',(v_booking.check_out::timestamp at time zone 'Africa/Nairobi')) else null end,
      payment_status=case when p_action='accept' then 'awaiting_payment' else 'unpaid' end,
      updated_at=now()
  where id=v_booking.id
  returning * into v_booking;

  v_message := case
    when v_status='accepted' then
      'Your booking '||v_booking.booking_reference||' for '||
      v_booking.property_name_snapshot||' · '||v_booking.unit_name_snapshot||
      ' has been accepted by the property. Payment must be independently verified before the stay is confirmed. Do not pay if collection is paused.'
    else
      'Your booking '||v_booking.booking_reference||' for '||
      v_booking.property_name_snapshot||' · '||v_booking.unit_name_snapshot||
      ' was not accepted. '||coalesce(v_booking.host_response,'Please choose another room or date.')
  end;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_booking.customer_id,
    'accommodation',
    case when v_status='accepted' then 'Accommodation booking accepted' else 'Accommodation booking not accepted' end,
    v_message,
    'accommodation_booking',
    v_booking.id,
    'accommodation_booking_'||v_status,
    'accommodation',
    jsonb_build_object(
      'booking_id',v_booking.id,
      'booking_reference',v_booking.booking_reference,
      'booking_status',v_status,
      'property_name',v_booking.property_name_snapshot,
      'room_name',v_booking.unit_name_snapshot
    )
  )
  on conflict(user_id,source_type,source_id,event_key)
  where source_id is not null
  do update set
    title=excluded.title,
    message=excluded.message,
    metadata=excluded.metadata,
    read_at=null,
    created_at=now();

  insert into public.partner_notifications(
    user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
  ) values(
    v_uid,
    'accommodation',
    'booking_'||v_status,
    case when v_status='accepted' then 'Booking accepted' else 'Booking rejected' end,
    v_booking.booking_reference||' · '||v_booking.guest_name||' · '||v_booking.unit_name_snapshot,
    'accommodation_booking',
    v_booking.id,
    'bookings',
    jsonb_build_object(
      'booking_id',v_booking.id,
      'booking_reference',v_booking.booking_reference,
      'booking_status',v_status
    )
  );

  return jsonb_build_object(
    'ok',true,
    'booking_id',v_booking.id,
    'booking_reference',v_booking.booking_reference,
    'booking_status',v_booking.booking_status
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_financial_overview_service_accommodation(p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_from timestamptz := coalesce(p_from, date_trunc('day', now()));
  v_to timestamptz := coalesce(p_to, now());
  v_service_rate numeric := 0.10;
  v_service_request_fees numeric := 0;
  v_service_commission numeric := 0;
  v_accommodation_hotel_commission numeric := 0;
  v_accommodation_service_fees numeric := 0;
  v_accommodation_revenue numeric := 0;
begin
  if not private.is_leogo_admin('dashboard.read') then
    raise exception 'Admin access required';
  end if;
  if v_to <= v_from then
    raise exception 'Invalid reporting range';
  end if;

  select coalesce(referral_commission_rate,0.10)
  into v_service_rate
  from public.service_marketplace_settings
  where id=1;
  v_service_rate := coalesce(v_service_rate,0.10);

  -- Direct-request / quotation fees become LEOGO revenue only after Admin
  -- has verified the submitted service payment.
  select coalesce(sum(
    coalesce(r.direct_request_fee_kes,0) + coalesce(r.quotation_fee_kes,0)
  ),0)
  into v_service_request_fees
  from public.service_requests r
  where r.payment_status='verified'
    and r.payment_verified_at is not null
    and r.payment_verified_at >= v_from
    and r.payment_verified_at < v_to;

  -- Service commission is recognized only after independently verified labour funds.
  select coalesce(sum(e.commission_kes),0) into v_service_commission from private.service_verified_earnings e where e.earned_at>=v_from and e.earned_at<v_to;

  -- Accommodation bookings already snapshot the Admin-controlled hotel
  -- commission and customer service fee at booking time. Pending/rejected/
  -- cancelled bookings are excluded from recognized dashboard revenue.
  select
    coalesce(sum(b.hotel_commission_kes),0),
    coalesce(sum(b.customer_service_fee_kes),0),
    coalesce(sum(b.leogo_revenue_kes),0)
  into
    v_accommodation_hotel_commission,
    v_accommodation_service_fees,
    v_accommodation_revenue
  from public.accommodation_bookings b
  where b.booking_status='completed' and b.payment_status='verified' and b.customer_confirmed_at >= v_from and b.customer_confirmed_at < v_to;

  return jsonb_build_object(
    'range',jsonb_build_object('from',v_from,'to',v_to),
    'service',jsonb_build_object(
      'supported',true,
      'request_fees_kes',round(v_service_request_fees,2),
      'referral_commission_kes',round(v_service_commission,2),
      'referral_commission_rate',v_service_rate,
      'unverified_historical_labour_kes',(select coalesce(sum(coalesce(r.provider_labour_kes,r.provider_quote_kes,0)),0) from public.service_requests r where r.request_status='completed' and r.completed_at>=v_from and r.completed_at<v_to and not exists(select 1 from private.service_verified_earnings e where e.request_id=r.id)),
      'leogo_revenue_kes',round(v_service_request_fees+v_service_commission,2)
    ),
    'accommodation',jsonb_build_object(
      'supported',true,
      'unverified_historical_booking_kes',(select coalesce(sum(b.customer_total_kes),0) from public.accommodation_bookings b where b.payment_status='legacy_unverified' and b.created_at>=v_from and b.created_at<v_to),
      'hotel_commission_kes',round(v_accommodation_hotel_commission,2),
      'customer_service_fee_kes',round(v_accommodation_service_fees,2),
      'leogo_revenue_kes',round(v_accommodation_revenue,2)
    ),
    'total_additional_leogo_revenue_kes',
      round(v_service_request_fees+v_service_commission+v_accommodation_revenue,2)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_generate_report(p_report_code text, p_from date, p_to date, p_status text DEFAULT NULL::text, p_search text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_from timestamptz;
  v_to timestamptz;
  v_rows jsonb := '[]'::jsonb;
begin
  if not private.is_leogo_admin('reports.export') then
    raise exception 'Reports permission required';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 3660 then
    raise exception 'Choose a valid reporting period of no more than 10 years';
  end if;
  v_from := p_from::timestamp at time zone 'Africa/Nairobi';
  v_to := (p_to + 1)::timestamp at time zone 'Africa/Nairobi';

  case p_report_code
    when 'orders' then
      select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'date',o.created_at,'reference',o.order_reference,'customer',o.receiver_name,'phone',o.contact_number,'location',concat_ws(', ',o.estate,o.sub_county,o.county),'payment_method',o.payment_method,'payment_status',o.payment_status,'status',o.order_status,'items_subtotal_kes',o.items_subtotal_kes,'service_fee_kes',o.service_fee_kes,'delivery_fee_kes',o.delivery_fee_kes,'pickup_fee_kes',o.pickup_fee_kes,'total_kes',o.grand_total_kes) order by o.created_at desc),'[]'::jsonb) into v_rows
      from public.marketplace_orders o where o.created_at>=v_from and o.created_at<v_to;
    when 'sales_revenue' then
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date desc),'[]'::jsonb) into v_rows from (
        select o.id::text,o.created_at as date,'Marketplace order'::text as source,o.order_reference as reference,o.order_status as status,o.grand_total_kes as gross_kes,(o.service_fee_kes+o.delivery_fee_kes+o.pickup_fee_kes-coalesce((select sum(p.earnings_amount_kes) from public.pickup_station_parcels p where p.order_id=o.id and p.status='handed_over' and p.earning_source='delivery_fee'),0)) as leogo_revenue_kes,'Order fees less Pickup Station delivery payouts'::text as basis from public.marketplace_orders o where o.created_at>=v_from and o.created_at<v_to and o.order_status<>'cancelled'
        union all select p.id::text,p.coalesce_date,'Premium membership',p.reference,p.status,p.gross_kes,p.revenue_kes,'Confirmed membership payment' from (select id,coalesce(reviewed_at,submitted_at) coalesce_date,payment_reference reference,payment_status status,amount_kes gross_kes,amount_kes revenue_kes from public.premium_membership_payments where coalesce(reviewed_at,submitted_at)>=v_from and coalesce(reviewed_at,submitted_at)<v_to and payment_status in ('confirmed','approved')) p
        union all select b.id::text,b.customer_confirmed_at,'Accommodation',b.booking_reference,b.booking_status,b.customer_total_kes,b.leogo_revenue_kes,'Verified completed stay' from public.accommodation_bookings b where b.customer_confirmed_at>=v_from and b.customer_confirmed_at<v_to and b.booking_status='completed' and b.payment_status='verified'
        union all select t.id::text,t.created_at,'Transport',t.request_reference,t.request_status,t.quote_customer_total_kes,coalesce(t.quote_partner_commission_kes,0)+coalesce(t.quote_customer_service_fee_kes,0),'Partner commission plus customer service fee' from public.transport_requests t where t.created_at>=v_from and t.created_at<v_to and t.request_status<>'cancelled'
        union all select s.id::text,s.created_at,'Service request',s.request_reference,s.request_status,coalesce(s.provider_quote_kes,0)+coalesce(s.quotation_fee_kes,0)+coalesce(s.direct_request_fee_kes,0),coalesce(s.quotation_fee_kes,0)+coalesce(s.direct_request_fee_kes,0),'Quotation and direct-request fees only' from public.service_requests s where s.created_at>=v_from and s.created_at<v_to and s.request_status<>'cancelled'
        union all select w.id::text,w.requested_at,'Wallet statement',w.id::text,'charged',w.fee_amount_kes,w.fee_amount_kes,'Statement download fee only (customer wallet balance excluded)' from public.wallet_statement_downloads w where w.requested_at>=v_from and w.requested_at<v_to
      ) x;
    when 'customers' then
      select coalesce(jsonb_agg(jsonb_build_object('id',c.user_id,'date',c.created_at,'customer',c.full_name,'phone',c.phone,'location',concat_ws(', ',c.estate,c.sub_county,c.county),'status','registered') order by c.created_at desc),'[]'::jsonb) into v_rows from public.customer_profiles c where c.created_at>=v_from and c.created_at<v_to;
    when 'products' then
      select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'date',p.created_at,'product',p.product_name,'seller',s.business_name,'category',c.name,'price_kes',p.price_kes,'quantity',p.quantity_available,'availability',p.availability_status,'status',p.product_approval_status) order by p.created_at desc),'[]'::jsonb) into v_rows from public.seller_products p left join public.seller_accounts s on s.user_id=p.seller_id left join public.product_categories c on c.id=p.category_id where p.created_at>=v_from and p.created_at<v_to;
    when 'sellers' then
      select coalesce(jsonb_agg(jsonb_build_object('id',s.user_id,'date',s.created_at,'business',s.business_name,'owner',s.owner_name,'phone',s.phone,'location',concat_ws(', ',s.town,s.sub_county,s.county),'status',s.application_status,'approved_at',s.approved_at) order by s.created_at desc),'[]'::jsonb) into v_rows from public.seller_accounts s where s.created_at>=v_from and s.created_at<v_to;
    when 'service_providers' then
      select coalesce(jsonb_agg(jsonb_build_object('id',s.user_id,'date',s.created_at,'business',s.business_name,'owner',s.owner_name,'phone',s.phone,'category',coalesce(s.primary_service,s.service_category),'location',concat_ws(', ',s.location_details,s.town,s.sub_county,s.county),'availability',s.availability_status,'status',s.application_status) order by s.created_at desc),'[]'::jsonb) into v_rows from public.service_provider_accounts s where s.created_at>=v_from and s.created_at<v_to;
    when 'service_requests' then
      select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'date',r.created_at,'reference',r.request_reference,'provider',p.business_name,'type',r.request_type,'location',coalesce(r.location_description,r.service_location),'payment_status',r.payment_status,'status',r.request_status,'quotation_fee_kes',r.quotation_fee_kes,'direct_fee_kes',r.direct_request_fee_kes,'provider_quote_kes',r.provider_quote_kes,'provider_labour_kes',r.provider_labour_kes) order by r.created_at desc),'[]'::jsonb) into v_rows from public.service_requests r left join public.service_provider_accounts p on p.user_id=r.provider_id where r.created_at>=v_from and r.created_at<v_to;
    when 'transport' then
      select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'date',r.created_at,'reference',r.request_reference,'service_type',r.service_type,'provider',p.business_name,'route',concat_ws(' → ',r.pickup_location,r.destination_location),'status',r.request_status,'provider_quote_kes',r.provider_quote_kes,'customer_total_kes',r.quote_customer_total_kes,'leogo_commission_kes',r.quote_partner_commission_kes,'service_fee_kes',r.quote_customer_service_fee_kes,'partner_net_kes',r.quote_partner_net_kes) order by r.created_at desc),'[]'::jsonb) into v_rows from public.transport_requests r left join public.transport_provider_accounts p on p.user_id=coalesce(r.assigned_provider_id,r.requested_provider_id) where r.created_at>=v_from and r.created_at<v_to;
    when 'deliveries' then
      select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'date',coalesce(d.assigned_at,o.created_at),'reference',o.order_reference,'customer',o.receiver_name,'rider_id',d.rider_id,'destination',concat_ws(', ',o.estate,o.sub_county,o.county),'status',d.status,'assigned_at',d.assigned_at,'picked_up_at',d.picked_up_at,'delivered_at',d.delivered_at) order by coalesce(d.assigned_at,o.created_at) desc),'[]'::jsonb) into v_rows from public.marketplace_delivery_jobs d join public.marketplace_orders o on o.id=d.order_id where coalesce(d.assigned_at,o.created_at)>=v_from and coalesce(d.assigned_at,o.created_at)<v_to;
    when 'pickup_stations' then
      select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'date',s.created_at,'station',s.station_name,'location',concat_ws(', ',s.address_line,s.town,s.sub_county,s.county),'contact',s.contact_phone,'service_fee_percent',s.service_fee_percent,'shipping_fee_kes',s.shipping_fee_kes,'parcels',(select count(*) from public.pickup_station_parcels p where p.pickup_station_id=s.id),'earnings_kes',(select coalesce(sum(p.earnings_amount_kes),0) from public.pickup_station_parcels p where p.pickup_station_id=s.id and p.status='handed_over'),'status',case when s.is_active then 'active' else 'inactive' end) order by s.created_at desc),'[]'::jsonb) into v_rows from public.pickup_stations s where s.created_at>=v_from and s.created_at<v_to;
    when 'wallet' then
      select coalesce(jsonb_agg(jsonb_build_object('id',a.user_id,'date',a.opened_at,'customer',c.full_name,'phone',c.phone,'status',a.account_status,'confirmed_balance_kes',coalesce((select sum(case when l.direction='credit' then l.amount_kes else -l.amount_kes end) from public.wallet_ledger_entries l where l.user_id=a.user_id),0),'deposits_kes',coalesce((select sum(d.requested_amount_kes) from public.wallet_deposit_requests d where d.user_id=a.user_id and d.request_status='confirmed'),0),'withdrawals_kes',coalesce((select sum(w.requested_amount_kes) from public.wallet_withdrawal_requests w where w.user_id=a.user_id and w.request_status='completed'),0)) order by a.opened_at desc),'[]'::jsonb) into v_rows from public.wallet_accounts a left join public.customer_profiles c on c.user_id=a.user_id where a.opened_at>=v_from and a.opened_at<v_to;
    when 'deposits' then
      select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'date',d.submitted_at,'customer',c.full_name,'kind',d.deposit_kind,'amount_kes',d.requested_amount_kes,'reference',d.payment_reference,'status',d.request_status,'reviewed_at',d.reviewed_at) order by d.submitted_at desc),'[]'::jsonb) into v_rows from public.wallet_deposit_requests d left join public.customer_profiles c on c.user_id=d.user_id where d.submitted_at>=v_from and d.submitted_at<v_to;
    when 'withdrawals' then
      select coalesce(jsonb_agg(jsonb_build_object('id',w.id,'date',w.submitted_at,'customer',c.full_name,'amount_kes',w.requested_amount_kes,'method',w.settlement_method,'account',concat_ws(' · ',w.account_name,w.account_number),'status',w.request_status,'settlement_reference',w.settlement_reference,'completed_at',w.completed_at) order by w.submitted_at desc),'[]'::jsonb) into v_rows from public.wallet_withdrawal_requests w left join public.customer_profiles c on c.user_id=w.user_id where w.submitted_at>=v_from and w.submitted_at<v_to;
    when 'savings' then
      select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'date',c.created_at,'customer',p.full_name,'daily_amount_kes',c.daily_amount_kes,'start_date',c.start_date,'end_date',c.end_date,'period_days',c.period_days,'target_kes',c.daily_amount_kes*c.period_days,'status',c.challenge_status) order by c.created_at desc),'[]'::jsonb) into v_rows from public.wallet_challenges c left join public.customer_profiles p on p.user_id=c.user_id where c.created_at>=v_from and c.created_at<v_to;
    when 'loans' then
      select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'date',l.submitted_at,'customer',c.full_name,'amount_kes',l.requested_amount_kes,'purpose',l.purpose,'wallet_balance_kes',l.confirmed_balance_at_application,'saved_kes',l.total_saved_at_application,'saving_days',l.confirmed_saving_days_at_application,'status',l.application_status,'reviewed_at',l.reviewed_at) order by l.submitted_at desc),'[]'::jsonb) into v_rows from public.wallet_loan_applications l left join public.customer_profiles c on c.user_id=l.user_id where l.submitted_at>=v_from and l.submitted_at<v_to;
    when 'premium' then
      select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'date',p.submitted_at,'customer',c.full_name,'plan',p.plan_name,'amount_kes',p.amount_kes,'duration_hours',p.duration_hours,'reference',p.payment_reference,'status',p.payment_status,'membership_status',m.membership_status,'ends_at',m.ends_at) order by p.submitted_at desc),'[]'::jsonb) into v_rows from public.premium_membership_payments p left join public.customer_profiles c on c.user_id=p.user_id left join public.premium_memberships m on m.user_id=p.user_id where p.submitted_at>=v_from and p.submitted_at<v_to;
    when 'accommodation' then
      select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'date',b.created_at,'reference',b.booking_reference,'guest',b.guest_name,'property',b.property_name_snapshot,'unit',b.unit_name_snapshot,'stay',concat(b.check_in,' → ',b.check_out),'nights',b.nights,'status',b.booking_status,'payment_status',b.payment_status,'customer_total_kes',b.customer_total_kes,'hotel_commission_kes',case when b.booking_status='completed' and b.payment_status='verified' then b.hotel_commission_kes else 0 end,'service_fee_kes',case when b.booking_status='completed' and b.payment_status='verified' then b.customer_service_fee_kes else 0 end,'leogo_revenue_kes',case when b.booking_status='completed' and b.payment_status='verified' then b.leogo_revenue_kes else 0 end,'hotel_net_kes',case when b.booking_status='completed' and b.payment_status='verified' then b.hotel_net_amount_kes else 0 end) order by b.created_at desc),'[]'::jsonb) into v_rows from public.accommodation_bookings b where b.created_at>=v_from and b.created_at<v_to;
    when 'payments' then
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date desc),'[]'::jsonb) into v_rows from (
        select o.id::text,o.created_at as date,'Marketplace'::text as module,o.order_reference as reference,o.receiver_name as party,o.grand_total_kes as amount_kes,o.payment_method as method,o.payment_status as status from public.marketplace_orders o where o.created_at>=v_from and o.created_at<v_to
        union all select p.id::text,p.submitted_at,'Premium',p.payment_reference,c.full_name,p.amount_kes,'Account payment',p.payment_status from public.premium_membership_payments p left join public.customer_profiles c on c.user_id=p.user_id where p.submitted_at>=v_from and p.submitted_at<v_to
        union all select b.id::text,b.created_at,'Accommodation',b.booking_reference,b.guest_name,b.customer_total_kes,'Booking payment',b.payment_status from public.accommodation_bookings b where b.created_at>=v_from and b.created_at<v_to
        union all select c.id::text,c.created_at,'Cyber',c.order_reference,c.item_name,c.total_kes,'Order payment',c.payment_status from public.cyber_orders c where c.created_at>=v_from and c.created_at<v_to
      ) x;
    when 'settlements' then
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date desc),'[]'::jsonb) into v_rows from (
        select s.id::text,s.created_at as date,'Seller'::text as partner_type,a.business_name as partner,s.amount_kes,s.settlement_reference as reference,s.status,s.paid_at from public.seller_settlements s left join public.seller_accounts a on a.user_id=s.seller_id where s.created_at>=v_from and s.created_at<v_to
        union all select s.id::text,s.created_at,'Service Provider',a.business_name,s.amount_kes,s.settlement_reference,s.status,s.paid_at from public.service_provider_settlements s left join public.service_provider_accounts a on a.user_id=s.provider_id where s.created_at>=v_from and s.created_at<v_to
        union all select s.id::text,s.created_at,'Transport Provider',a.business_name,s.amount_kes,s.settlement_reference,s.status,s.paid_at from public.transport_provider_settlements s left join public.transport_provider_accounts a on a.user_id=s.provider_id where s.created_at>=v_from and s.created_at<v_to
        union all select b.id::text,b.settled_at,'Accommodation',h.business_name,b.hotel_net_amount_kes,d.settlement_reference,'paid',b.settled_at from public.accommodation_bookings b join public.accommodation_properties p on p.id=b.property_id join public.accommodation_hosts h on h.id=p.host_id join private.accommodation_receipts d on d.booking_id=b.id where b.settled_at>=v_from and b.settled_at<v_to
        union all select r.id::text,r.submitted_at,'Seller request',a.business_name,r.requested_amount_kes,r.id::text,r.status,null::timestamptz from public.seller_settlement_requests r left join public.seller_accounts a on a.user_id=r.seller_id where r.submitted_at>=v_from and r.submitted_at<v_to
        union all select r.id::text,r.submitted_at,'Service Provider request',a.business_name,r.requested_amount_kes,r.id::text,r.status,null::timestamptz from public.service_provider_settlement_requests r left join public.service_provider_accounts a on a.user_id=r.provider_id where r.submitted_at>=v_from and r.submitted_at<v_to
        union all select r.id::text,r.submitted_at,'Transport Provider request',a.business_name,r.requested_amount_kes,r.id::text,r.status,null::timestamptz from public.transport_provider_settlement_requests r left join public.transport_provider_accounts a on a.user_id=r.provider_id where r.submitted_at>=v_from and r.submitted_at<v_to
        union all select r.id::text,r.submitted_at,'Pickup Station request',s.station_name,r.requested_amount_kes,r.id::text,r.status,r.paid_at from public.pickup_station_withdrawal_requests r left join public.pickup_stations s on s.id=r.pickup_station_id where r.submitted_at>=v_from and r.submitted_at<v_to
      ) x;
    when 'loyalty' then
      select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'date',r.credited_at,'customer',c.full_name,'reference',r.order_reference,'eligible_subtotal_kes',r.eligible_subtotal_kes,'reward_rate',r.reward_rate,'reward_amount_kes',r.reward_amount_kes,'status','credited') order by r.credited_at desc),'[]'::jsonb) into v_rows from public.wallet_shopping_rewards r left join public.customer_profiles c on c.user_id=r.user_id where r.credited_at>=v_from and r.credited_at<v_to;
    when 'approvals' then
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date desc),'[]'::jsonb) into v_rows from (
        select s.user_id::text as id,s.submitted_at as date,'Seller application'::text as type,s.business_name as applicant,s.phone,''::text as amount_or_detail,s.application_status as status from public.seller_accounts s where s.submitted_at>=v_from and s.submitted_at<v_to
        union all select p.user_id::text,p.submitted_at,'Service Provider application',p.business_name,p.phone,p.primary_service,p.application_status from public.service_provider_accounts p where p.submitted_at>=v_from and p.submitted_at<v_to
        union all select t.user_id::text,t.submitted_at,'Transport Provider application',t.business_name,t.phone,concat_ws(', ',t.provider_type,array_to_string(t.services_offered,', ')),t.application_status from public.transport_provider_accounts t where t.submitted_at>=v_from and t.submitted_at<v_to
        union all select d.id::text,d.submitted_at,'Wallet deposit',c.full_name,c.phone,d.requested_amount_kes::text,d.request_status from public.wallet_deposit_requests d left join public.customer_profiles c on c.user_id=d.user_id where d.submitted_at>=v_from and d.submitted_at<v_to
        union all select l.id::text,l.submitted_at,'Wallet loan',c.full_name,c.phone,l.requested_amount_kes::text,l.application_status from public.wallet_loan_applications l left join public.customer_profiles c on c.user_id=l.user_id where l.submitted_at>=v_from and l.submitted_at<v_to
      ) x;
    when 'admin_activity' then
      select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'date',a.created_at,'admin',coalesce(a.actor_email,'System'),'action',a.action,'entity_type',a.entity_type,'reference',a.entity_id,'status','recorded') order by a.created_at desc),'[]'::jsonb) into v_rows from public.admin_audit_log a where a.created_at>=v_from and a.created_at<v_to;
    when 'cyber' then
      select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'date',o.created_at,'reference',o.order_reference,'item_type',o.item_type,'item',o.item_name,'quantity',o.quantity,'fulfilment',o.fulfilment_method,'payment_status',o.payment_status,'status',o.order_status,'subtotal_kes',o.subtotal_kes,'delivery_fee_kes',o.delivery_fee_kes,'total_kes',o.total_kes) order by o.created_at desc),'[]'::jsonb) into v_rows from public.cyber_orders o where o.created_at>=v_from and o.created_at<v_to;
    when 'advertisements' then
      select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'date',a.created_at,'title',a.title,'starts_at',a.starts_at,'ends_at',a.ends_at,'published_at',a.published_at,'status',a.status,'popup',a.popup_on_entry) order by a.created_at desc),'[]'::jsonb) into v_rows from public.advertisements a where a.created_at>=v_from and a.created_at<v_to;
    when 'property_listings' then
      select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'date',p.submitted_at,'reference',p.listing_reference,'title',p.title,'purpose',p.listing_purpose,'property_type',p.house_type,'county',p.county,'location',concat_ws(', ',p.area_estate,p.sub_county,p.county),'monthly_rent_kes',p.monthly_rent_kes,'sale_price_kes',p.sale_price_kes,'voucher_kes',p.voucher_amount_kes,'availability',p.availability_status,'status',p.approval_status) order by p.submitted_at desc),'[]'::jsonb) into v_rows
      from public.vacant_house_listings p where p.submitted_at>=v_from and p.submitted_at<v_to;
    when 'property_viewings' then
      select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'date',r.created_at,'reference',r.request_reference,'property',p.title,'listing_reference',p.listing_reference,'preferred_viewing_at',r.preferred_viewing_at,'fee_kes',r.fee_amount_kes,'payment_status',r.payment_status,'status',r.request_status,'access_granted_at',r.access_granted_at) order by r.created_at desc),'[]'::jsonb) into v_rows
      from public.vacant_house_viewing_requests r left join public.vacant_house_listings p on p.id=r.listing_id
      where r.created_at>=v_from and r.created_at<v_to;
    when 'aftersales' then
      select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'date',c.created_at,'reference',c.case_reference,'order_reference',o.order_reference,'issue_type',c.issue_type,'solution',c.preferred_solution,'refund_requested_kes',c.requested_refund_amount_kes,'resolved_at',c.resolved_at,'status',c.status) order by c.created_at desc),'[]'::jsonb) into v_rows
      from public.marketplace_aftersales_cases c left join public.marketplace_orders o on o.id=c.order_id
      where c.created_at>=v_from and c.created_at<v_to;
    when 'pickup_parcels' then
      select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'date',p.booked_at,'reference',p.parcel_reference,'order_reference',o.order_reference,'station_id',p.pickup_station_id,'status',p.status,'booked_at',p.booked_at,'arrived_at',p.arrived_at,'received_at',p.received_at,'handed_over_at',p.handed_over_at,'station_earnings_kes',p.earnings_amount_kes) order by p.booked_at desc),'[]'::jsonb) into v_rows
      from public.pickup_station_parcels p left join public.marketplace_orders o on o.id=p.order_id
      where p.booked_at>=v_from and p.booked_at<v_to;
    else raise exception 'Unknown report code';
  end case;

  select coalesce(jsonb_agg(e.value),'[]'::jsonb) into v_rows
  from jsonb_array_elements(v_rows) e(value)
  where (nullif(trim(p_status),'') is null or lower(coalesce(e.value->>'status',''))=lower(trim(p_status)))
    and (nullif(trim(p_search),'') is null or e.value::text ilike '%'||trim(p_search)||'%');

  return jsonb_build_object('report_code',p_report_code,'from',p_from,'to',p_to,'generated_at',now(),'record_count',jsonb_array_length(v_rows),'records',v_rows);
end;
$function$;

CREATE OR REPLACE FUNCTION public.accommodation_provider_submit_application(p_business_name text, p_owner_name text, p_id_number text, p_phone text, p_email text, p_county_code text, p_county text, p_sub_county_code text, p_sub_county text, p_town text, p_location_details text, p_base_map_link text, p_base_latitude numeric, p_base_longitude numeric, p_business_description text, p_profile_picture_path text, p_passport_photo_path text, p_business_id_document_path text, p_business_licence_path text, p_registration_certificate_path text, p_other_permit_paths text[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_id uuid;
  v_existing public.accommodation_hosts%rowtype;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if char_length(btrim(coalesce(p_business_name,'')))<2 then raise exception 'Business or property operator name is required'; end if;
  if char_length(btrim(coalesce(p_owner_name,'')))<2 then raise exception 'Owner / manager name is required'; end if;
  if char_length(btrim(coalesce(p_id_number,'')))<4 then raise exception 'Identification number is required'; end if;
  if p_phone !~ '^\+254[17][0-9]{8}$' then raise exception 'Enter a valid Kenyan phone number'; end if;
  if char_length(btrim(coalesce(p_county,'')))<2 or char_length(btrim(coalesce(p_sub_county,'')))<2 then raise exception 'County and Sub-County are required'; end if;
  if char_length(btrim(coalesce(p_town,'')))<2 or char_length(btrim(coalesce(p_location_details,'')))<3 then raise exception 'Town and business location are required'; end if;
  if p_base_latitude is null or p_base_longitude is null or p_base_latitude not between -90 and 90 or p_base_longitude not between -180 and 180 then
    raise exception 'Pin a valid accommodation operating location';
  end if;
  if nullif(btrim(coalesce(p_business_id_document_path,'')),'') is null then raise exception 'Business ID / identification document is required'; end if;

  perform private.accommodation_check_verification_document(v_uid,p_business_id_document_path,true);
  perform private.accommodation_check_verification_document(v_uid,p_passport_photo_path);
  perform private.accommodation_check_verification_document(v_uid,p_business_licence_path);
  perform private.accommodation_check_verification_document(v_uid,p_registration_certificate_path);
  perform private.accommodation_check_verification_document(v_uid,unnest(coalesce(p_other_permit_paths,'{}')));
  select * into v_existing from public.accommodation_hosts where user_id=v_uid for update;

  if found then
    if v_existing.verification_status='approved' then raise exception 'Use the approved profile change request';end if;
    if v_existing.verification_status='suspended' then raise exception 'This Accommodation Provider account is suspended. Contact LEOGO Admin'; end if;
    update public.accommodation_hosts set
      business_name=btrim(p_business_name),
      owner_name=btrim(p_owner_name),
      id_number=btrim(p_id_number),
      contact_phone=p_phone,
      contact_email=nullif(btrim(coalesce(p_email,'')),''),
      county_code=nullif(btrim(coalesce(p_county_code,'')),''),
      county=btrim(p_county),
      sub_county_code=nullif(btrim(coalesce(p_sub_county_code,'')),''),
      sub_county=btrim(p_sub_county),
      town=btrim(p_town),
      location_details=btrim(p_location_details),
      base_map_link=nullif(btrim(coalesce(p_base_map_link,'')),''),
      base_latitude=p_base_latitude,
      base_longitude=p_base_longitude,
      business_description=nullif(btrim(coalesce(p_business_description,'')),''),
      profile_picture_path=coalesce(nullif(btrim(coalesce(p_profile_picture_path,'')),''),profile_picture_path),
      passport_photo_path=coalesce(nullif(btrim(coalesce(p_passport_photo_path,'')),''),passport_photo_path),
      business_id_document_path=coalesce(nullif(btrim(coalesce(p_business_id_document_path,'')),''),business_id_document_path),
      business_licence_path=coalesce(nullif(btrim(coalesce(p_business_licence_path,'')),''),business_licence_path),
      registration_certificate_path=coalesce(nullif(btrim(coalesce(p_registration_certificate_path,'')),''),registration_certificate_path),
      other_permit_paths=coalesce(p_other_permit_paths,other_permit_paths,'{}'),
      verification_status='pending',
      submitted_at=now(),
      reviewed_at=null,
      reviewed_by=null,
      admin_notes=null,
      updated_at=now()
    where id=v_existing.id
    returning id into v_id;
  else
    insert into public.accommodation_hosts(
      user_id,business_name,owner_name,id_number,contact_phone,contact_email,
      county_code,county,sub_county_code,sub_county,town,location_details,
      base_map_link,base_latitude,base_longitude,business_description,
      profile_picture_path,passport_photo_path,business_id_document_path,business_licence_path,
      registration_certificate_path,other_permit_paths,verification_status,submitted_at
    ) values (
      v_uid,btrim(p_business_name),btrim(p_owner_name),btrim(p_id_number),p_phone,nullif(btrim(coalesce(p_email,'')),''),
      nullif(btrim(coalesce(p_county_code,'')),''),btrim(p_county),nullif(btrim(coalesce(p_sub_county_code,'')),''),btrim(p_sub_county),
      btrim(p_town),btrim(p_location_details),nullif(btrim(coalesce(p_base_map_link,'')),''),p_base_latitude,p_base_longitude,
      nullif(btrim(coalesce(p_business_description,'')),''),nullif(btrim(coalesce(p_profile_picture_path,'')),''),
      nullif(btrim(coalesce(p_passport_photo_path,'')),''),btrim(p_business_id_document_path),
      nullif(btrim(coalesce(p_business_licence_path,'')),''),nullif(btrim(coalesce(p_registration_certificate_path,'')),''),
      coalesce(p_other_permit_paths,'{}'),'pending',now()
    ) returning id into v_id;
  end if;

  perform private.notify_partner(
    v_uid,'accommodation','accommodation_application_submitted',
    'Accommodation Provider application submitted',
    'Your Accommodation Provider application has been sent to LEOGO Admin for review.',
    'accommodation_host',v_id,'accommodation-profile',
    jsonb_build_object('status','pending')
  );

  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.accommodation_provider_submit_profile_change(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_host public.accommodation_hosts%rowtype;
  v_clean jsonb;
  v_id uuid;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if p_payload is null or jsonb_typeof(p_payload)<>'object' then raise exception 'Profile details are required'; end if;

  select * into v_host
  from public.accommodation_hosts
  where user_id=v_uid and verification_status='approved';

  if not found then raise exception 'Approved Accommodation Provider account required'; end if;

  if char_length(btrim(coalesce(p_payload->>'business_name','')))<2 then raise exception 'Business or operator name is required'; end if;
  if char_length(btrim(coalesce(p_payload->>'owner_name','')))<2 then raise exception 'Owner / manager name is required'; end if;
  if char_length(btrim(coalesce(p_payload->>'id_number','')))<4 then raise exception 'Identification number is required'; end if;
  if coalesce(p_payload->>'phone','') !~ '^\+254[17][0-9]{8}$' then raise exception 'Enter a valid Kenyan phone number'; end if;
  if char_length(btrim(coalesce(p_payload->>'county','')))<2 or char_length(btrim(coalesce(p_payload->>'sub_county','')))<2 then raise exception 'County and Sub-County are required'; end if;
  if char_length(btrim(coalesce(p_payload->>'town','')))<2 or char_length(btrim(coalesce(p_payload->>'location_details','')))<3 then raise exception 'Town and business location are required'; end if;
  if nullif(p_payload->>'base_latitude','') is null or nullif(p_payload->>'base_longitude','') is null then raise exception 'Pin the Accommodation location before submitting changes'; end if;
  if (p_payload->>'base_latitude')::numeric not between -90 and 90 or (p_payload->>'base_longitude')::numeric not between -180 and 180 then raise exception 'Accommodation coordinates are invalid'; end if;
  if nullif(btrim(coalesce(p_payload->>'business_id_document_path','')),'') is null then raise exception 'Business ID / identification document is required'; end if;

  perform private.accommodation_check_verification_document(v_uid,p_payload->>'business_id_document_path',true);
  perform private.accommodation_check_verification_document(v_uid,p_payload->>'passport_photo_path');
  perform private.accommodation_check_verification_document(v_uid,p_payload->>'business_licence_path');
  perform private.accommodation_check_verification_document(v_uid,p_payload->>'registration_certificate_path');
  perform private.accommodation_check_verification_document(v_uid,jsonb_array_elements_text(coalesce(p_payload->'other_permit_paths','[]'::jsonb)));
  v_clean=jsonb_build_object(
    'business_name',btrim(p_payload->>'business_name'),
    'owner_name',btrim(p_payload->>'owner_name'),
    'id_number',btrim(p_payload->>'id_number'),
    'phone',btrim(p_payload->>'phone'),
    'email',nullif(btrim(coalesce(p_payload->>'email','')),''),
    'county_code',nullif(btrim(coalesce(p_payload->>'county_code','')),''),
    'county',btrim(p_payload->>'county'),
    'sub_county_code',nullif(btrim(coalesce(p_payload->>'sub_county_code','')),''),
    'sub_county',btrim(p_payload->>'sub_county'),
    'town',btrim(p_payload->>'town'),
    'location_details',btrim(p_payload->>'location_details'),
    'base_map_link',nullif(btrim(coalesce(p_payload->>'base_map_link','')),''),
    'base_latitude',(p_payload->>'base_latitude')::numeric,
    'base_longitude',(p_payload->>'base_longitude')::numeric,
    'business_description',nullif(btrim(coalesce(p_payload->>'business_description','')),''),
    'profile_picture_path',nullif(p_payload->>'profile_picture_path',''),
    'passport_photo_path',nullif(p_payload->>'passport_photo_path',''),
    'business_id_document_path',p_payload->>'business_id_document_path',
    'business_licence_path',nullif(p_payload->>'business_licence_path',''),
    'registration_certificate_path',nullif(p_payload->>'registration_certificate_path',''),
    'other_permit_paths',coalesce(p_payload->'other_permit_paths','[]'::jsonb)
  );

  insert into public.partner_profile_change_requests(
    partner_type,partner_id,payload,status,admin_notes,submitted_at,reviewed_at,reviewed_by,updated_at
  )
  values('accommodation',v_uid,v_clean,'submitted',null,now(),null,null,now())
  on conflict(partner_type,partner_id) do update set
    payload=excluded.payload,
    status='submitted',
    admin_notes=null,
    submitted_at=now(),
    reviewed_at=null,
    reviewed_by=null,
    updated_at=now()
  returning id into v_id;

  perform private.notify_partner(
    v_uid,'accommodation','profile_change_submitted',
    'Accommodation profile changes sent for approval',
    'Your Accommodation Provider profile changes have been sent to LEOGO Admin. Your current approved profile remains active until approval.',
    'partner_profile_change',v_id,'accommodation-profile',
    jsonb_build_object('status','submitted')
  );

  return jsonb_build_object('ok',true,'change_id',v_id,'status','submitted');
end
$function$;

do $$declare f record;begin for f in select p.oid::regprocedure as sig,n.nspname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='public' and p.proname=any(array['admin_accommodation_collection_control','admin_set_accommodation_collections','customer_accommodation_payment_details','customer_accommodation_submit_payment','admin_accommodation_review_payment','accommodation_manage_stay','admin_accommodation_complete_refund','accommodation_provider_submit_payout_account','accommodation_provider_payout_accounts','admin_accommodation_payout_accounts','admin_accommodation_review_payout_account','admin_accommodation_record_settlement','customer_list_accommodation_bookings_v2','accommodation_provider_list_bookings_v2','admin_list_accommodation_bookings_v2','customer_submit_accommodation_review','admin_accommodation_list_reviews','admin_accommodation_review_rating'])) or (n.nspname='private' and p.proname=any(array['accommodation_expire_unit','accommodation_guard_unit_change','accommodation_claim_reference','accommodation_booking_note','accommodation_is_super_admin','accommodation_lifecycle_fields','accommodation_check_verification_document','accommodation_validate_host_approval'])) loop execute format('revoke all on function %s from public,anon,authenticated',f.sig);if f.nspname='public' then execute format('grant execute on function %s to authenticated',f.sig);end if;end loop;end$$;
revoke select on public.accommodation_unit_reviews from anon,authenticated;
grant select(id,unit_id,rating,comment,moderation_status,created_at) on public.accommodation_unit_reviews to anon,authenticated;