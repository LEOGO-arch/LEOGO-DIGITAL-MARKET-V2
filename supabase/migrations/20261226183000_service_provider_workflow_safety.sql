-- Service provider workflow safety. Existing business records and prices are preserved.
alter table public.service_requests add column if not exists service_completion_status text;
alter table public.service_requests add column if not exists service_completion_amount_kes numeric(12,2);
alter table public.service_requests add column if not exists service_commission_rate numeric(8,6);
alter table public.service_requests add column if not exists service_provider_reported_at timestamptz;
alter table public.service_requests add column if not exists service_customer_confirmed_at timestamptz;
create table if not exists private.service_workflow_payments(
 kind text not null check(kind in ('service_request_fee','service_labour','service_subscription')),
 record_id uuid not null,account_id uuid references public.payment_accounts(id),destination jsonb not null,
 submitted_reference text,created_at timestamptz not null default now(),primary key(kind,record_id));
create table if not exists private.service_reconciled_references(
 reference text primary key check(reference~'^[A-Z0-9][A-Z0-9/-]{5,40}$'),kind text not null check(kind in ('service_request_fee','service_labour','service_subscription','service_provider_settlement')),
 record_id uuid not null,amount_kes numeric(12,2) not null check(amount_kes>0),destination jsonb not null,verified_by uuid not null references auth.users(id),
 verified_at timestamptz not null default now(),unique(kind,record_id));
create table if not exists private.service_verified_earnings(
 request_id uuid primary key references public.service_requests(id),provider_id uuid not null references auth.users(id),
 gross_kes numeric(12,2) not null check(gross_kes>0),commission_rate numeric(8,6) not null check(commission_rate between 0 and 1),
 commission_kes numeric(12,2) not null check(commission_kes>=0),net_kes numeric(12,2) not null check(net_kes>=0),
 earned_at timestamptz not null,verified_at timestamptz not null default now(),verified_by uuid not null references auth.users(id),legacy boolean not null default false,
 check(gross_kes=commission_kes+net_kes));
create index if not exists service_verified_earnings_provider_date on private.service_verified_earnings(provider_id,earned_at);
create table if not exists private.service_client_requests(customer_id uuid not null references auth.users(id),client_request_id uuid not null,request_hash text not null,response jsonb not null,created_at timestamptz not null default now(),primary key(customer_id,client_request_id));
alter table private.service_workflow_payments enable row level security;
alter table private.service_reconciled_references enable row level security;
alter table private.service_verified_earnings enable row level security;
alter table private.service_client_requests enable row level security;
revoke all on private.service_workflow_payments,private.service_reconciled_references,private.service_verified_earnings,private.service_client_requests from public,anon,authenticated;
create or replace function private.service_valid_object(p_uid uuid,p_bucket text,p_path text) returns boolean language sql stable security definer set search_path='' as $$
 select p_path is not null and p_path like p_uid::text||'/%' and exists(select 1 from storage.objects o where o.bucket_id=p_bucket and o.name=p_path and (to_jsonb(o)->>'archived_at') is null and not coalesce((to_jsonb(o)->>'is_delete_marker')::boolean,false))
$$;
create or replace function private.service_guard_provider_documents() returns trigger language plpgsql security definer set search_path='' as $$
declare v_path text;
begin
 if tg_op='INSERT' or new.business_id_document_path is distinct from old.business_id_document_path or (new.application_status='approved' and old.application_status<>'approved') then
  if not private.service_valid_object(new.user_id,'service-provider-verification',new.business_id_document_path) then raise exception 'Upload the actual identification document before submitting or approving this provider';end if;
 end if;
 if tg_op='INSERT' or new.business_licence_path is distinct from old.business_licence_path or new.registration_certificate_path is distinct from old.registration_certificate_path or new.professional_licence_path is distinct from old.professional_licence_path or new.other_permit_paths is distinct from old.other_permit_paths then
  foreach v_path in array array_cat(array[new.business_licence_path,new.registration_certificate_path,new.professional_licence_path],coalesce(new.other_permit_paths,'{}'::text[])) loop
   if v_path is not null and not private.service_valid_object(new.user_id,'service-provider-verification',v_path) then raise exception 'Each verification document must be uploaded by this provider';end if;
  end loop;
 end if;
 if (tg_op='INSERT' or new.profile_picture_path is distinct from old.profile_picture_path) and new.profile_picture_path is not null and not private.service_valid_object(new.user_id,'service-provider-public-media',new.profile_picture_path) then raise exception 'Upload the actual profile photo';end if;
 if (tg_op='INSERT' or new.passport_photo_path is distinct from old.passport_photo_path) and new.passport_photo_path is not null and not private.service_valid_object(new.user_id,'service-provider-passport-photo',new.passport_photo_path) then raise exception 'Upload the actual passport photo';end if;
 if tg_op='UPDATE' and old.application_status='approved' and new.application_status='approved' and (new.profile_picture_path is distinct from old.profile_picture_path or new.passport_photo_path is distinct from old.passport_photo_path) and not private.is_leogo_admin('approvals.manage') then raise exception 'Submit profile photo changes for Admin approval';end if;
 if new.shop_map_link is not null and (tg_op='INSERT' or new.shop_map_link is distinct from old.shop_map_link) and new.shop_map_link !~* '^https://[^[:space:]]+$' then raise exception 'Enter a valid HTTPS map link';end if;
 return new;
end $$;
drop trigger if exists service_provider_document_guard on public.service_provider_accounts;
create trigger service_provider_document_guard before insert or update on public.service_provider_accounts for each row execute function private.service_guard_provider_documents();
create or replace function private.service_guard_listing_price() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if to_jsonb(new)->>'service_type'='hire' then return new;end if;
 if tg_op='INSERT' or new.pricing_model is distinct from old.pricing_model or new.price_from_kes is distinct from old.price_from_kes or new.price_to_kes is distinct from old.price_to_kes or (new.approval_status='approved' and old.approval_status<>'approved') then
  if new.pricing_model in ('fixed','from','hourly') and coalesce(new.price_from_kes,0)<=0 then raise exception 'Enter a positive price for fixed, starting-price or hourly services';end if;
  if (new.price_from_kes is not null and (new.price_from_kes<>round(new.price_from_kes,2) or new.price_from_kes>100000000)) or (new.price_to_kes is not null and (new.price_to_kes<>round(new.price_to_kes,2) or new.price_to_kes>100000000)) then raise exception 'Enter a valid price with at most two decimals';end if;
  if new.pricing_model='fixed' and new.price_to_kes is not null and new.price_to_kes<>new.price_from_kes then raise exception 'A fixed-price service cannot have a different maximum price';end if;
 end if;
 return new;
end $$;
drop trigger if exists service_listing_price_guard on public.service_provider_services;
create trigger service_listing_price_guard before insert or update on public.service_provider_services for each row execute function private.service_guard_listing_price();

create or replace function private.service_capture_destination(p_kind text,p_record uuid,p_account uuid,p_reference text default null)
returns void language plpgsql security definer set search_path='' as $$
declare a public.payment_accounts%rowtype;
begin
 if exists(select 1 from private.service_workflow_payments x where x.kind=p_kind and x.record_id=p_record) then return;end if;
 if p_account is not null then select * into a from public.payment_accounts where id=p_account and status='active';
 else select p.* into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where p.status='active' and ((p_kind='service_subscription' and x.function_code in ('premium_payments','marketplace_orders')) or (p_kind<>'service_subscription' and x.function_code='service_payments')) order by case x.function_code when 'premium_payments' then 0 else 1 end limit 1;end if;
 if not found then raise exception 'LEOGO receiving account is not configured for this payment';end if;
 insert into private.service_workflow_payments(kind,record_id,account_id,destination,submitted_reference) values(p_kind,p_record,a.id,private.vh_payment_destination(a)||jsonb_build_object('legacy',false),private.marketplace_reference(p_reference));
end $$;
create or replace function private.service_guard_request() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.request_type not in ('direct','quotation') then return new;end if;
 if tg_op='INSERT' then
  if new.map_link is not null and new.map_link !~* '^https://[^[:space:]]+$' then raise exception 'Enter a valid HTTPS map link';end if;
  if new.service_pricing_model_snapshot in ('fixed','from','hourly') and coalesce(new.service_price_snapshot_kes,0)<=0 then raise exception 'The provider must correct the service price first';end if;
  select coalesce(referral_commission_rate,.10) into new.service_commission_rate from public.service_marketplace_settings where id=1;
  new.service_commission_rate:=coalesce(new.service_commission_rate,.10);
  if new.payment_status='not_required' then
   perform pg_advisory_xact_lock(hashtextextended(new.customer_id::text||':'||new.service_id::text||':'||new.request_type,94837));
   if exists(select 1 from public.service_requests x where x.customer_id=new.customer_id and x.service_id=new.service_id and x.request_type=new.request_type and x.request_details=new.request_details and x.service_location=new.service_location and x.preferred_date is not distinct from new.preferred_date and x.preferred_time is not distinct from new.preferred_time and x.created_at>=now()-interval '2 minutes' and x.request_status not in ('cancelled','payment_rejected','declined','quote_rejected')) then raise exception 'An identical request was just submitted. Check My Activity';end if;
  end if;
 elsif new.request_status is distinct from old.request_status then
  if new.request_status='dispatched' then
   if new.payment_status not in ('not_required','verified') then raise exception 'Verify the request fee before dispatch';end if;
   if not exists(select 1 from public.service_provider_accounts p join public.service_provider_services s on s.provider_id=p.user_id where p.user_id=new.provider_id and p.application_status='approved' and p.availability_status<>'offline' and s.id=new.service_id and s.approval_status='approved' and s.is_available and private.partner_has_active_subscription(p.user_id,'service_provider')) then raise exception 'The provider or service is no longer available for dispatch';end if;
  end if;
  if new.request_status='quote_accepted' and old.quote_valid_until is not null and old.quote_valid_until<(now() at time zone 'Africa/Nairobi')::date then raise exception 'This quotation has expired. Contact LEOGO for an updated quotation';end if;
  if new.request_status='completed' and not exists(select 1 from private.service_verified_earnings e where e.request_id=new.id) then raise exception 'Customer confirmation and verified labour payment required';end if;
  if new.request_status='cancelled' and old.service_completion_status='awaiting_payment_verification' then raise exception 'Resolve submitted labour payment before cancellation';end if;
 end if;
 return new;
end $$;
drop trigger if exists service_request_safety_guard on public.service_requests;
create trigger service_request_safety_guard before insert or update on public.service_requests for each row execute function private.service_guard_request();
create or replace function private.service_capture_request_payment() returns trigger language plpgsql security definer set search_path='' as $$
begin if new.request_type in ('direct','quotation') and new.quotation_fee_kes+new.direct_request_fee_kes>0 then perform private.service_capture_destination('service_request_fee',new.id,new.quotation_fee_account_id,new.payment_reference);end if;return new;end $$;
drop trigger if exists service_capture_request_payment on public.service_requests;
create trigger service_capture_request_payment after insert on public.service_requests for each row execute function private.service_capture_request_payment();
create or replace function private.service_capture_subscription_payment() returns trigger language plpgsql security definer set search_path='' as $$
begin if new.partner_type='service_provider' and new.payment_kind='subscription' and new.amount_kes>0 and new.payment_status='pending' then perform private.service_capture_destination('service_subscription',new.id,null,new.payment_reference);end if;return new;end $$;
drop trigger if exists service_capture_subscription_payment on public.partner_billing_payments;
create trigger service_capture_subscription_payment after insert on public.partner_billing_payments for each row execute function private.service_capture_subscription_payment();

create or replace function private.service_payment_details(p_record uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.service_requests%rowtype;b public.partner_billing_payments%rowtype;s private.service_workflow_payments%rowtype;a public.payment_accounts%rowtype;amt numeric;ref text;dest jsonb;matched boolean:=true;
begin
 select * into s from private.service_workflow_payments x where x.kind=p_kind and x.record_id=p_record;
 if p_kind='service_subscription' then
  select * into b from public.partner_billing_payments where id=p_record and partner_type='service_provider';if not found then raise exception 'Service subscription not found';end if;
  amt:=b.amount_kes;ref:=private.marketplace_reference(b.payment_reference);
 elsif p_kind in ('service_request_fee','service_labour') then
  select * into r from public.service_requests where id=p_record and request_type in ('direct','quotation');if not found then raise exception 'Service request not found';end if;
  if p_kind='service_request_fee' then amt:=r.direct_request_fee_kes+r.quotation_fee_kes;ref:=private.marketplace_reference(r.payment_reference);
  else amt:=coalesce(r.service_completion_amount_kes,r.provider_labour_kes,r.provider_quote_kes);ref:=s.submitted_reference;matched:=r.request_status<>'completed' or ref is not null;end if;
 else raise exception 'Unsupported service payment type';end if;
 if s.destination is not null then dest:=s.destination;
 else
  if p_kind='service_request_fee' then select p.* into a from public.payment_accounts p where p.id=r.quotation_fee_account_id;
  else select p.* into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where p.status='active' and ((p_kind='service_subscription' and x.function_code in ('premium_payments','marketplace_orders')) or (p_kind='service_labour' and x.function_code='service_payments')) order by case x.function_code when 'premium_payments' then 0 else 1 end limit 1;end if;
  if a.id is not null then dest:=private.vh_payment_destination(a)||jsonb_build_object('legacy',true);end if;
 end if;
 return jsonb_build_object('amount_kes',amt,'submitted_reference',ref,'destination',dest,'requires_customer_match',matched);
end $$;
create or replace function public.admin_get_service_payment_review(p_record_id uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not (private.is_leogo_admin('orders.payment_verify') or private.is_leogo_admin('approvals.manage')) then raise exception 'Payment verification permission required';end if;
 if p_kind='service_subscription' and not exists(select 1 from public.partner_billing_payments where id=p_record_id and partner_type='service_provider') then return null;end if;
 return private.service_payment_details(p_record_id,p_kind);
end $$;
create or replace function private.service_claim_reference(p_code text,p_kind text,p_record uuid,p_amount numeric,p_destination jsonb) returns void language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(p_code);
begin
 if r is null or coalesce(p_amount,0)<=0 then raise exception 'Exact transaction reference and amount required';end if;
 perform private.marketplace_assert_reference_available(r,p_kind,p_record);
 if exists(select 1 from private.service_reconciled_references x where x.reference=r)
 or exists(select 1 from public.service_requests x where x.payment_status='verified' and private.marketplace_reference_matches(x.payment_reference,r) and not (p_kind='service_request_fee' and x.id=p_record))
 or exists(select 1 from public.partner_billing_payments x where x.payment_status='confirmed' and private.marketplace_reference_matches(x.payment_reference,r) and not(p_kind='service_subscription' and x.id=p_record)) then raise exception 'This transaction reference has already been reconciled';end if;
 insert into private.service_reconciled_references(reference,kind,record_id,amount_kes,destination,verified_by) values(r,p_kind,p_record,p_amount,p_destination,auth.uid());
end $$;
create or replace function private.service_guard_payment_evidence() returns trigger language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(new.notification_reference);
begin
 if r is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.service_reconciled_references x where x.reference=r and (x.kind<>new.payment_kind or x.record_id<>new.payment_record_id)) then raise exception 'This payment reference was already reconciled by Service Operations';end if;
 return new;
end $$;
drop trigger if exists service_guard_payment_evidence on private.payment_verification_evidence;
create trigger service_guard_payment_evidence before insert on private.payment_verification_evidence for each row execute function private.service_guard_payment_evidence();
create or replace function private.service_verify_receipt(p_record uuid,p_kind text,p_notes text) returns void language plpgsql security definer set search_path='' as $$
declare d jsonb:=private.service_payment_details(p_record,p_kind);r text;amt numeric;dest jsonb:=d->'destination';
begin
 if not (private.is_leogo_admin('orders.payment_verify') or private.is_leogo_admin('approvals.manage')) then raise exception 'Payment verification permission required';end if;
 r:=private.marketplace_reference((regexp_match(coalesce(p_notes,''),'^Payment notification reference:[[:blank:]]*([A-Za-z0-9][A-Za-z0-9/-]{5,40})[[:blank:]]*$','im'))[1]);
 amt:=((regexp_match(coalesce(p_notes,''),'^Verified received amount \(KSh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1])::numeric;
 if r is null or (coalesce((d->>'requires_customer_match')::boolean,true) and r is distinct from d->>'submitted_reference') or amt is distinct from (d->>'amount_kes')::numeric or coalesce(amt,0)<=0 or dest is null or jsonb_typeof(dest)='null' or regexp_match(coalesce(p_notes,''),'^Payment recipient verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Independently verify the exact official reference, amount and receiving account';end if;
 if coalesce((dest->>'legacy')::boolean,false) and regexp_match(coalesce(p_notes,''),'^Original receiving account verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Confirm the historical original receiving account';end if;
 perform private.service_claim_reference(r,p_kind,p_record,amt,dest);
 perform private.require_payment_notice(p_kind,p_record,p_notes);
end $$;
create or replace function public.service_provider_report_completion(p_request_id uuid,p_final_amount_kes numeric default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.service_requests%rowtype;amt numeric;rate numeric;
begin
 select * into r from public.service_requests where id=p_request_id and provider_id=auth.uid() and request_type in ('direct','quotation') for update;
 if not found or not exists(select 1 from public.service_provider_accounts where user_id=auth.uid() and application_status='approved') then raise exception 'Approved assigned Service Provider required';end if;
 if r.request_status<>'in_progress' or r.payment_status not in ('not_required','verified') then raise exception 'Only a paid or fee-free in-progress service can be reported finished';end if;
 if coalesce(r.service_completion_status,'') not in ('','disputed') then return jsonb_build_object('ok',true,'request_status',r.request_status,'completion_status',r.service_completion_status,'final_amount_kes',r.service_completion_amount_kes);end if;
 amt:=case when r.request_type='quotation' then r.provider_quote_kes else p_final_amount_kes end;
 if amt is null or amt<=0 or amt>100000000 or amt<>round(amt,2) then raise exception 'Enter the final agreed labour amount';end if;
 if r.request_type='direct' and r.service_pricing_model_snapshot='fixed' and r.service_price_snapshot_kes is not null and amt<>r.service_price_snapshot_kes then raise exception 'Fixed-price direct service must match the agreed listed price';end if;
 if r.service_flash_sale_applied and r.service_price_snapshot_kes is not null and amt>r.service_price_snapshot_kes then raise exception 'The approved Flash Sale price is locked';end if;
 rate:=r.service_commission_rate;if rate is null then select coalesce(referral_commission_rate,.10) into rate from public.service_marketplace_settings where id=1;end if;rate:=coalesce(rate,.10);
 if rate not between 0 and 1 then raise exception 'Invalid commission configuration';end if;
 perform private.service_capture_destination('service_labour',r.id,null,null);
 update public.service_requests set service_completion_status='awaiting_customer_confirmation',service_completion_amount_kes=amt,service_commission_rate=rate,service_provider_reported_at=now(),service_customer_confirmed_at=null,updated_at=now() where id=r.id;
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(r.customer_id,'service_request','Confirm completed service','The provider reported '||r.request_reference||' finished. Review the work and amount in My Activity before confirming and submitting payment.','service_request',r.id,'service_completion_report_'||r.id||'_'||gen_random_uuid(),'orders',jsonb_build_object('amount_kes',amt));
 return jsonb_build_object('ok',true,'request_status','in_progress','completion_status','awaiting_customer_confirmation','final_amount_kes',amt);
end $$;
create or replace function public.customer_get_service_completion_payment(p_request_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.service_requests where id=p_request_id and customer_id=auth.uid() and request_status='in_progress' and service_completion_status in ('awaiting_customer_confirmation','payment_rejected','awaiting_payment_verification')) then raise exception 'Service payment is not available for this customer';end if;
 return private.service_payment_details(p_request_id,'service_labour');
end $$;
create or replace function public.customer_confirm_service_completion(p_request_id uuid,p_payment_reference text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.service_requests%rowtype;ref text:=private.marketplace_reference(p_payment_reference);
begin
 select * into r from public.service_requests where id=p_request_id and customer_id=auth.uid() for update;
 if not found or r.request_status<>'in_progress' then raise exception 'Service not available for confirmation';end if;
 if r.service_completion_status='awaiting_payment_verification' and exists(select 1 from private.service_workflow_payments where record_id=r.id and kind='service_labour' and submitted_reference=ref) then return jsonb_build_object('ok',true,'completion_status',r.service_completion_status);end if;
 if r.service_completion_status not in ('awaiting_customer_confirmation','payment_rejected') or r.service_completion_status is null or ref is null then raise exception 'Confirm a reported service and enter its official payment reference';end if;
 perform private.service_capture_destination('service_labour',r.id,null,null);
 perform pg_advisory_xact_lock(hashtextextended(ref,93371));
 if exists(select 1 from private.service_reconciled_references x where x.reference=ref) or exists(select 1 from private.payment_verification_evidence e where private.marketplace_reference_matches(e.notification_reference,ref)) or exists(select 1 from private.service_workflow_payments x where x.submitted_reference=ref and (x.kind<>'service_labour' or x.record_id<>r.id)) or exists(select 1 from public.service_requests x where private.marketplace_reference_matches(x.payment_reference,ref)) then raise exception 'This payment reference is already submitted or reconciled';end if;
 update private.service_workflow_payments set submitted_reference=ref where kind='service_labour' and record_id=r.id;
 update public.service_requests set service_completion_status='awaiting_payment_verification',service_customer_confirmed_at=coalesce(service_customer_confirmed_at,now()),updated_at=now() where id=r.id;
 perform private.notify_partner(r.provider_id,'service_provider','service_completion_confirmed','Customer confirmed service','Customer confirmed '||r.request_reference||'. LEOGO must verify labour payment before earnings become available.','service_request',r.id,'provider-jobs','{}'::jsonb);
 return jsonb_build_object('ok',true,'completion_status','awaiting_payment_verification');
end $$;
create or replace function public.customer_dispute_service_completion(p_request_id uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.service_requests%rowtype;
begin
 select * into r from public.service_requests where id=p_request_id and customer_id=auth.uid() for update;
 if not found or r.request_status<>'in_progress' or r.service_completion_status is distinct from 'awaiting_customer_confirmation' then raise exception 'This service is not awaiting your confirmation';end if;
 if char_length(btrim(coalesce(p_reason,'')))<3 or char_length(p_reason)>500 then raise exception 'Enter a brief reason for disputing completion';end if;
 update public.service_requests set service_completion_status='disputed',admin_notes=btrim(p_reason),updated_at=now() where id=r.id;
 perform private.notify_partner(r.provider_id,'service_provider','service_completion_disputed','Service completion disputed','Customer disputed '||r.request_reference||'. Contact LEOGO to resolve before payment.','service_request',r.id,'provider-jobs','{}'::jsonb);
 return jsonb_build_object('ok',true,'completion_status','disputed');
end $$;
create or replace function public.admin_verify_service_labour_payment(p_request_id uuid,p_approved boolean,p_notes text default null,p_legacy_rate numeric default null,p_customer_confirmed boolean default false) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.service_requests%rowtype;legacy boolean;amt numeric;rate numeric;commission numeric;net numeric;
begin
 if not (private.is_leogo_admin('orders.payment_verify') or private.is_leogo_admin('approvals.manage')) then raise exception 'Payment verification permission required';end if;
 select * into r from public.service_requests where id=p_request_id and request_type in ('direct','quotation') for update;
 if not found then raise exception 'Service request not found';end if;
 if exists(select 1 from private.service_verified_earnings e where e.request_id=r.id) then raise exception 'Labour payment and earnings already reconciled';end if;
 legacy:=r.request_status='completed' and r.service_completion_status is null;
 if not legacy and (r.request_status<>'in_progress' or r.service_completion_status is distinct from 'awaiting_payment_verification' or r.service_customer_confirmed_at is null) then raise exception 'Customer confirmation and submitted labour payment required';end if;
 if not p_approved then
  if legacy then raise exception 'Historical record remains unchanged pending reconciliation';end if;
  if char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Enter a payment rejection reason';end if;
  update public.service_requests set service_completion_status='payment_rejected',admin_notes=btrim(p_notes),updated_at=now() where id=r.id;
  insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata) values(r.customer_id,'service_payment','Labour payment not verified','Correct the payment reference for '||r.request_reference||' in My Activity.','service_request',r.id,'service_labour_rejected_'||r.id||'_'||gen_random_uuid(),'orders',jsonb_build_object('reason',btrim(p_notes)));
  return jsonb_build_object('ok',true,'completion_status','payment_rejected');
 end if;
 if legacy and (not coalesce(p_customer_confirmed,false) or p_legacy_rate is null or p_legacy_rate not between 0 and 1 or p_legacy_rate<>round(p_legacy_rate,6) or regexp_match(coalesce(p_notes,''),'^Historical customer confirmation:[[:blank:]]*[^[:space:]].{2,}$','im') is null) then raise exception 'Verify original customer completion and agreed commission before historical payout';end if;
 amt:=case when legacy then coalesce(r.provider_labour_kes,r.provider_quote_kes) else r.service_completion_amount_kes end;
 rate:=case when legacy then p_legacy_rate else r.service_commission_rate end;
 if coalesce(amt,0)<=0 or rate is null or rate not between 0 and 1 then raise exception 'Agreed labour amount and commission required';end if;
 perform private.service_verify_receipt(r.id,'service_labour',p_notes);
 commission:=round(amt*rate,2);net:=amt-commission;
 insert into private.service_verified_earnings(request_id,provider_id,gross_kes,commission_rate,commission_kes,net_kes,earned_at,verified_by,legacy) values(r.id,r.provider_id,amt,rate,commission,net,coalesce(r.completed_at,now()),auth.uid(),legacy);
 if not legacy then update public.service_requests set request_status='completed',service_completion_status='verified',provider_labour_kes=amt,completed_at=now(),updated_at=now() where id=r.id;end if;
 perform private.write_admin_audit('service_request.labour_verified','service_request',r.id::text,null,jsonb_build_object('labour_kes',amt,'commission_rate',rate,'net_kes',net,'legacy',legacy),jsonb_build_object('notes',p_notes,'legacy_customer_confirmed',p_customer_confirmed));
 perform private.notify_partner(r.provider_id,'service_provider','service_labour_verified','Service earnings confirmed','LEOGO verified labour payment for '||r.request_reference||'. Net earnings: KSh '||net::text||'.','service_request',r.id,'provider-earnings',jsonb_build_object('net_kes',net));
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata) values(r.customer_id,'service_payment','Service payment verified','LEOGO verified the labour payment for '||r.request_reference||'. Service completed.','service_request',r.id,'service_labour_verified_'||r.id,'orders',jsonb_build_object('amount_kes',amt)) on conflict do nothing;
 return jsonb_build_object('ok',true,'completion_status','verified','net_kes',net);
end $$;
create or replace function public.customer_retry_service_request_fee(p_request_id uuid,p_payment_reference text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.service_requests%rowtype;ref text:=private.marketplace_reference(p_payment_reference);
begin
 select * into r from public.service_requests where id=p_request_id and customer_id=auth.uid() and request_type in ('direct','quotation') for update;
 if not found or r.request_status not in ('payment_rejected','awaiting_payment_verification') or r.payment_status not in ('rejected','pending_verification') or ref is null then raise exception 'This request fee is not awaiting a corrected reference';end if;
 perform pg_advisory_xact_lock(hashtextextended(ref,93371));
 if exists(select 1 from private.service_reconciled_references x where x.reference=ref) or exists(select 1 from public.service_requests x where x.id<>r.id and private.marketplace_reference_matches(x.payment_reference,ref)) or exists(select 1 from private.payment_verification_evidence x where private.marketplace_reference_matches(x.notification_reference,ref)) then raise exception 'This payment reference has already been submitted or reconciled';end if;
 update private.service_workflow_payments set submitted_reference=ref where kind='service_request_fee' and record_id=r.id;
 update public.service_requests set payment_reference=ref,payment_status='pending_verification',request_status='awaiting_payment_verification',payment_verified_at=null,payment_verified_by=null,admin_notes=null,updated_at=now() where id=r.id;
 return jsonb_build_object('ok',true,'request_status','awaiting_payment_verification');
end $$;
create or replace function public.customer_create_service_request_v2(p_client_request_id uuid,p_service_id uuid,p_request_type text,p_request_details text,p_service_location text,p_nearest_landmark text default null,p_preferred_date date default null,p_payment_reference text default null,p_preferred_time time default null,p_service_county text default null,p_service_sub_county text default null,p_service_town_estate text default null,p_location_description text default null,p_map_link text default null,p_latitude numeric default null,p_longitude numeric default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid();h text;result jsonb;saved private.service_client_requests%rowtype;
begin
 if uid is null or p_client_request_id is null then raise exception 'Sign in and submit a valid request identifier';end if;
 h:=md5(jsonb_build_array(p_service_id,p_request_type,p_request_details,p_service_location,p_nearest_landmark,p_preferred_date,private.marketplace_reference(p_payment_reference),p_preferred_time,p_service_county,p_service_sub_county,p_service_town_estate,p_location_description,p_map_link,p_latitude,p_longitude)::text);
 perform pg_advisory_xact_lock(hashtextextended(uid::text||':'||p_client_request_id::text,94838));
 select * into saved from private.service_client_requests x where x.customer_id=uid and x.client_request_id=p_client_request_id;
 if found then if saved.request_hash<>h then raise exception 'Request identifier already used with different details';end if;return saved.response;end if;
 result:=public.customer_create_service_request(p_service_id,p_request_type,p_request_details,p_service_location,p_nearest_landmark,p_preferred_date,p_payment_reference,p_preferred_time,p_service_county,p_service_sub_county,p_service_town_estate,p_location_description,p_map_link,p_latitude,p_longitude);
 insert into private.service_client_requests(customer_id,client_request_id,request_hash,response) values(uid,p_client_request_id,h,result);
 return result;
end $$;

CREATE OR REPLACE FUNCTION public.service_provider_update_job(p_request_id uuid, p_action text, p_quote_kes numeric DEFAULT NULL::numeric, p_notes text DEFAULT NULL::text, p_quote_valid_until date DEFAULT NULL::date, p_final_amount_kes numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_request public.service_requests%rowtype;
  v_new_status text;
  v_title text;
  v_message text;
  v_quote_reference text;
  v_final_amount numeric;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  select * into v_request from public.service_requests
  where id=p_request_id and provider_id=v_uid for update;
  if not found then raise exception 'Service job not found'; end if;
  if not exists(select 1 from public.service_provider_accounts p where p.user_id=v_uid and p.application_status='approved') then raise exception 'Approved Service Provider account required';end if;
  if p_action in ('accept','quote') and v_request.request_type in ('direct','quotation') then perform private.require_active_partner_subscription(v_uid,'service_provider');end if;
  if p_action='complete' and v_request.request_type in ('direct','quotation') then return public.service_provider_report_completion(p_request_id,p_final_amount_kes);end if;

  if p_action='decline' then
    if v_request.request_status<>'dispatched' then raise exception 'This request can no longer be declined'; end if;
    if char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Enter a reason for declining'; end if;
    v_new_status:='declined';v_title:='Provider declined request';
    v_message:=v_request.request_reference||' was declined by the provider. LEOGO Admin will follow up.';
  elsif p_action='accept' then
    if v_request.request_type<>'direct' or v_request.request_status<>'dispatched' then raise exception 'This direct request cannot be accepted now'; end if;
    v_new_status:='accepted';v_title:='Service request accepted';v_message:='The provider accepted '||v_request.request_reference||'.';
  elsif p_action='quote' then
    if v_request.request_type<>'quotation' or v_request.request_status<>'dispatched' then raise exception 'This quotation request cannot be quoted now'; end if;
    if p_quote_kes is null or p_quote_kes<=0 or p_quote_kes>100000000 then raise exception 'Enter a valid quotation amount'; end if;
    if p_quote_kes<>round(p_quote_kes,2) then raise exception 'Quotation amount may have at most two decimal places'; end if;
    if v_request.service_flash_sale_applied
       and v_request.service_price_snapshot_kes is not null
       and p_quote_kes>v_request.service_price_snapshot_kes then
      raise exception 'This request locked an approved Flash Sale price of KSh %',
        trim(to_char(v_request.service_price_snapshot_kes,'FM999999999990.00'));
    end if;
    if p_quote_valid_until is not null and p_quote_valid_until < (now() at time zone 'Africa/Nairobi')::date then
      raise exception 'Quotation validity date cannot be in the past';
    end if;
    v_new_status:='quoted';v_title:='Your service quotation is ready';
    v_quote_reference:='QT-'||replace(v_request.request_reference,'SR-','');
    v_message:=v_request.request_reference||' has a provider quotation of KSh '||trim(to_char(round(p_quote_kes,2),'FM999999999990.00'))||'. View, download, accept or reject it in My Activity.';
  elsif p_action='start' then
    if not((v_request.request_type='direct' and v_request.request_status='accepted') or (v_request.request_type='quotation' and v_request.request_status='quote_accepted'))
      then raise exception 'This service cannot be started yet'; end if;
    v_new_status:='in_progress';v_title:='Service work started';v_message:=v_request.request_reference||' is now in progress.';
  elsif p_action='complete' then
    if v_request.request_status<>'in_progress' then raise exception 'Only an in-progress service can be completed'; end if;
    if v_request.request_type='direct' then
      if p_final_amount_kes is null or p_final_amount_kes<=0 or p_final_amount_kes>100000000 then
        raise exception 'Enter the final agreed labour amount before completing this direct service';
      end if;
      if p_final_amount_kes<>round(p_final_amount_kes,2) then raise exception 'Final labour amount may have at most two decimal places'; end if;
      v_final_amount:=round(p_final_amount_kes,2);
      if v_request.service_flash_sale_applied
         and v_request.service_price_snapshot_kes is not null
         and v_final_amount>v_request.service_price_snapshot_kes then
        raise exception 'This request locked an approved Flash Sale price of KSh %',
          trim(to_char(v_request.service_price_snapshot_kes,'FM999999999990.00'));
      end if;
    else
      v_final_amount:=v_request.provider_quote_kes;
      if v_final_amount is null or v_final_amount<=0 then raise exception 'This quotation has no valid earning amount'; end if;
    end if;
    v_new_status:='completed';v_title:='Service completed';v_message:=v_request.request_reference||' has been marked completed by the provider.';
  else raise exception 'Unsupported service job action';
  end if;

  update public.service_requests set
    request_status=v_new_status,
    provider_quote_kes=case when p_action='quote' then round(p_quote_kes,2) else provider_quote_kes end,
    provider_labour_kes=case when p_action='complete' then v_final_amount else provider_labour_kes end,
    provider_quote_notes=case when p_action in('quote','decline') then nullif(btrim(coalesce(p_notes,'')),'') else provider_quote_notes end,
    quote_reference=case when p_action='quote' then v_quote_reference else quote_reference end,
    quote_valid_until=case when p_action='quote' then p_quote_valid_until else quote_valid_until end,
    responded_at=case when p_action in('accept','decline','quote') then now() else responded_at end,
    quoted_at=case when p_action='quote' then now() else quoted_at end,
    started_at=case when p_action='start' then now() else started_at end,
    completed_at=case when p_action='complete' then now() else completed_at end,
    updated_at=now()
  where id=p_request_id;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_request.customer_id,'service_request',v_title,v_message,'service_request',p_request_id,
    'service_request_'||v_new_status||'_'||p_request_id::text,'orders',
    jsonb_build_object(
      'request_status',v_new_status,
      'quote_kes',case when p_action='quote' then round(p_quote_kes,2) else v_request.provider_quote_kes end,
      'final_amount_kes',case when p_action='complete' then v_final_amount else null end,
      'quote_reference',v_quote_reference
    )
  );
  return jsonb_build_object('ok',true,'request_status',v_new_status,'quote_reference',v_quote_reference,'final_amount_kes',v_final_amount);
end;
$function$;

CREATE OR REPLACE FUNCTION public.service_provider_list_jobs()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=(select auth.uid()); v_rows jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if not exists(select 1 from public.service_provider_accounts where user_id=v_uid and application_status='approved')
    then raise exception 'Approved Service Provider account required'; end if;
  select coalesce(jsonb_agg(
    to_jsonb(r)-'payment_reference'-'quotation_fee_account_id'-'admin_notes'||
    jsonb_build_object(
      'service_name',s.service_name,'category_name',s.category_name,
      'customer_name',c.full_name,'customer_phone',c.phone,
      'customer_county',c.county,'customer_sub_county',c.sub_county,'customer_estate',c.estate
    ) order by r.created_at desc
  ),'[]'::jsonb) into v_rows
  from public.service_requests r
  join public.service_provider_services s on s.id=r.service_id
  left join public.customer_profiles c on c.user_id=r.customer_id
  where r.provider_id=v_uid and r.dispatched_at is not null and r.request_status in(
    'dispatched','accepted','declined','quoted','quote_accepted','quote_rejected','in_progress','completed','cancelled'
  );
  return v_rows;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_service_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rows jsonb;
begin
  if not private.is_leogo_admin('approvals.read') then raise exception 'Admin access required'; end if;
  select coalesce(jsonb_agg(
    to_jsonb(r) || jsonb_build_object(
      'service_name', s.service_name,
      'service_earnings_verified',exists(select 1 from private.service_verified_earnings e where e.request_id=r.id),
      'category_name', s.category_name,
      'business_name', p.business_name,
      'provider_phone', p.phone,
      'customer_name', c.full_name,
      'customer_phone', c.phone,
      'customer_county', c.county,
      'customer_sub_county', c.sub_county,
      'customer_estate', c.estate
    ) order by r.created_at desc
  ), '[]'::jsonb)
  into v_rows
  from public.service_requests r
  join public.service_provider_services s on s.id = r.service_id
  join public.service_provider_accounts p on p.user_id = r.provider_id
  left join public.customer_profiles c on c.user_id = r.customer_id;
  return v_rows;
end;
$function$;

CREATE OR REPLACE FUNCTION public.service_provider_delete_service(p_service_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if exists(select 1 from public.service_requests where service_id=p_service_id) then
    update public.service_provider_services set is_available=false,updated_at=now() where id=p_service_id and provider_id=v_uid;
    return found;
  end if;
  delete from public.service_provider_services
  where id=p_service_id and provider_id=v_uid;
  return found;
end;
$function$;

CREATE OR REPLACE FUNCTION private.partner_available_balance(p_partner_type text, p_uid uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_earned numeric:=0;
  v_settled numeric:=0;
  v_pending numeric:=0;
  v_rate numeric:=0.10;
begin
  if p_partner_type='seller' then
    select coalesce(sum(so.seller_subtotal_kes),0)
    into v_earned
    from public.marketplace_seller_orders so
    join public.marketplace_orders o on o.id=so.order_id
    where so.seller_id=p_uid
      and so.fulfilment_status='delivered'
      and o.payment_status='verified_paid';

    select coalesce(sum(s.amount_kes),0)
    into v_settled
    from public.seller_settlements s
    where s.seller_id=p_uid and s.status='paid';

    select coalesce(sum(r.requested_amount_kes),0)
    into v_pending
    from public.seller_settlement_requests r
    where r.seller_id=p_uid and r.status in ('pending','under_review');

  elsif p_partner_type='service_provider' then
    select coalesce(referral_commission_rate,0.10)
    into v_rate
    from public.service_marketplace_settings
    where id=1;

    select coalesce(sum(e.net_kes),0) into v_earned from private.service_verified_earnings e where e.provider_id=p_uid;

    select coalesce(sum(s.amount_kes),0)
    into v_settled
    from public.service_provider_settlements s
    where s.provider_id=p_uid and s.status='paid';

    select coalesce(sum(r.requested_amount_kes),0)
    into v_pending
    from public.service_provider_settlement_requests r
    where r.provider_id=p_uid and r.status in ('pending','under_review');
  else
    raise exception 'Earnings are not connected for this partner type yet';
  end if;

  return greatest(round(v_earned-v_settled-v_pending-private.aftersales_liability_total(p_partner_type,p_uid),2),0);
end;
$function$;

CREATE OR REPLACE FUNCTION public.partner_get_earnings_report(p_partner_type text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_today date:=(now() at time zone 'Africa/Nairobi')::date;
  v_from date:=coalesce(p_from,v_today);
  v_to date:=coalesce(p_to,v_today);
  v_rate numeric:=0;
  v_today_net numeric:=0;
  v_period_gross numeric:=0;
  v_period_commission numeric:=0;
  v_period_net numeric:=0;
  v_total_net numeric:=0;
  v_settled numeric:=0;
  v_pending numeric:=0;
  v_available numeric:=0;
  v_entries jsonb:='[]'::jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if v_from>v_to then raise exception 'From date cannot be after To date'; end if;

  if p_partner_type='seller' then
    if not exists(select 1 from public.seller_accounts where user_id=v_uid and application_status='approved') then
      raise exception 'Approved Seller account required';
    end if;

    with eligible as (
      select
        so.id,
        o.order_reference reference,
        'Marketplace order'::text source_label,
        so.seller_subtotal_kes gross_kes,
        0::numeric commission_kes,
        so.seller_subtotal_kes net_kes,
        ((coalesce(so.delivered_at,o.delivered_at) at time zone 'Africa/Nairobi')::date) earning_date,
        coalesce(so.delivered_at,o.delivered_at) earning_at
      from public.marketplace_seller_orders so
      join public.marketplace_orders o on o.id=so.order_id
      where so.seller_id=v_uid
        and so.fulfilment_status='delivered'
        and o.payment_status='verified_paid'
        and coalesce(so.delivered_at,o.delivered_at) is not null
    )
    select
      coalesce(sum(net_kes) filter(where earning_date=v_today),0),
      coalesce(sum(gross_kes) filter(where earning_date between v_from and v_to),0),
      0,
      coalesce(sum(net_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(net_kes),0),
      coalesce(jsonb_agg(jsonb_build_object(
        'id',id,'reference',reference,'source',source_label,'earning_date',earning_date,'earning_at',earning_at,
        'gross_kes',gross_kes,'commission_kes',commission_kes,'net_kes',net_kes
      ) order by earning_at desc) filter(where earning_date between v_from and v_to),'[]'::jsonb)
    into v_today_net,v_period_gross,v_period_commission,v_period_net,v_total_net,v_entries
    from eligible;

    select coalesce(sum(amount_kes),0) into v_settled
    from public.seller_settlements where seller_id=v_uid and status='paid';

    select coalesce(sum(requested_amount_kes),0) into v_pending
    from public.seller_settlement_requests where seller_id=v_uid and status in ('pending','under_review');

  elsif p_partner_type='service_provider' then
    if not exists(select 1 from public.service_provider_accounts where user_id=v_uid and application_status='approved') then
      raise exception 'Approved Service Provider account required';
    end if;

    select coalesce(referral_commission_rate,0.10) into v_rate
    from public.service_marketplace_settings where id=1;

    with eligible as (
      select r.id,r.request_reference reference,case when r.request_type='quotation' then 'Service quotation' else 'Direct service' end source_label,
      e.gross_kes,e.commission_kes,e.net_kes,(e.earned_at at time zone 'Africa/Nairobi')::date earning_date,e.earned_at earning_at
      from private.service_verified_earnings e join public.service_requests r on r.id=e.request_id where e.provider_id=v_uid
    )
    select
      coalesce(sum(net_kes) filter(where earning_date=v_today),0),
      coalesce(sum(gross_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(commission_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(net_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(net_kes),0),
      coalesce(jsonb_agg(jsonb_build_object(
        'id',id,'reference',reference,'source',source_label,'earning_date',earning_date,'earning_at',earning_at,
        'gross_kes',gross_kes,'commission_kes',commission_kes,'net_kes',net_kes
      ) order by earning_at desc) filter(where earning_date between v_from and v_to),'[]'::jsonb)
    into v_today_net,v_period_gross,v_period_commission,v_period_net,v_total_net,v_entries
    from eligible;

    select coalesce(sum(amount_kes),0) into v_settled
    from public.service_provider_settlements where provider_id=v_uid and status='paid';

    select coalesce(sum(requested_amount_kes),0) into v_pending
    from public.service_provider_settlement_requests where provider_id=v_uid and status in ('pending','under_review');
  else
    raise exception 'Earnings are not connected for this partner type yet';
  end if;

  v_available:=case when p_partner_type='service_provider' then private.partner_available_balance('service_provider',v_uid) else greatest(round(v_total_net-v_settled-v_pending,2),0) end;

  return jsonb_build_object(
    'partner_type',p_partner_type,
    'from',v_from,'to',v_to,
    'today_net_kes',round(v_today_net,2),
    'period_gross_kes',round(v_period_gross,2),
    'period_commission_kes',round(v_period_commission,2),
    'period_net_kes',round(v_period_net,2),
    'cumulative_net_kes',round(v_total_net,2),
    'settled_total_kes',round(v_settled,2),
    'pending_settlement_kes',round(v_pending,2),
    'available_balance_kes',round(v_available,2),
    'commission_rate',v_rate,
    'unverified_historical_labour_kes',case when p_partner_type='service_provider' then (select coalesce(sum(coalesce(r.provider_labour_kes,r.provider_quote_kes,0)),0) from public.service_requests r where r.provider_id=v_uid and r.request_status='completed' and not exists(select 1 from private.service_verified_earnings e where e.request_id=r.id)) else 0 end,
    'entries',v_entries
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
  where b.booking_status in ('accepted','completed')
    and b.created_at >= v_from
    and b.created_at < v_to;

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
      'hotel_commission_kes',round(v_accommodation_hotel_commission,2),
      'customer_service_fee_kes',round(v_accommodation_service_fees,2),
      'leogo_revenue_kes',round(v_accommodation_revenue,2)
    ),
    'total_additional_leogo_revenue_kes',
      round(v_service_request_fees+v_service_commission+v_accommodation_revenue,2)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_record_service_provider_settlement(p_provider_id uuid, p_account_id uuid, p_amount_kes numeric, p_reference text, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_account public.service_provider_settlement_accounts%rowtype; v_id uuid; v_available numeric; v_code text; v_proof_amount numeric; v_destination jsonb;
begin

  -- LEOGO-SETTLEMENT-LOCK-V1: serialize requests and payouts for the same partner
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('LEOGO-SETTLEMENT:service_provider:'||(p_provider_id)::text,0));  if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required'; end if;
  if coalesce(p_amount_kes,0)<=0 then raise exception 'Settlement amount must be greater than zero'; end if;
  v_code:=private.marketplace_reference(p_reference);
  v_proof_amount:=((regexp_match(coalesce(p_notes,''),'^Verified sent amount \(KSh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1])::numeric;
  if v_code is null or p_amount_kes<>round(p_amount_kes,2) or v_proof_amount is distinct from p_amount_kes or regexp_match(coalesce(p_notes,''),'^Payout recipient verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Independently verify the actual payout reference, exact sent amount and approved account';end if;
  select * into v_account from public.service_provider_settlement_accounts
  where id=p_account_id and provider_id=p_provider_id and status='approved';
  if not found then raise exception 'Choose an approved settlement account for this Service Provider'; end if;

  v_available:=private.partner_available_balance('service_provider',p_provider_id);
  if p_amount_kes>v_available then raise exception 'Settlement exceeds available balance of KSh %',to_char(v_available,'FM999,999,999,990.00'); end if;

  v_id:=gen_random_uuid();
  v_destination:=jsonb_build_object('account_type',v_account.account_type,'account_name',v_account.account_name,'phone_number',v_account.phone_number,'till_number',v_account.till_number,'paybill_number',v_account.paybill_number,'account_number',v_account.account_number,'bank_name',v_account.bank_name,'bank_branch',v_account.bank_branch);
  perform private.service_claim_reference(v_code,'service_provider_settlement',v_id,p_amount_kes,v_destination);
  insert into public.service_provider_settlements(
    id,provider_id,settlement_account_id,amount_kes,settlement_reference,status,paid_at,processed_by,notes,destination_snapshot
  ) values(
    v_id,p_provider_id,p_account_id,round(p_amount_kes,2),v_code,'paid',now(),auth.uid(),
    nullif(btrim(coalesce(p_notes,'')),''),
    jsonb_build_object('account_type',v_account.account_type,'account_name',v_account.account_name,'phone_number',v_account.phone_number,
      'till_number',v_account.till_number,'paybill_number',v_account.paybill_number,'account_number',v_account.account_number,
      'bank_name',v_account.bank_name,'bank_branch',v_account.bank_branch)
  ) returning id into v_id;

  perform private.write_admin_audit('service_provider.settlement.paid','service_provider_settlement',v_id::text,null,
    jsonb_build_object('provider_id',p_provider_id,'amount_kes',round(p_amount_kes,2),'reference',btrim(p_reference)),
    jsonb_build_object('settlement_account_id',p_account_id,'manual_admin_settlement',true));
  perform private.notify_partner(p_provider_id,'service_provider','settlement_paid','Service Provider settlement completed',
    'LEOGO recorded a Service Provider settlement of KSh '||to_char(p_amount_kes,'FM999,999,999,990.00')||' with reference '||btrim(p_reference)||'.',
    'service_provider_settlement',v_id,'provider-settlements',jsonb_build_object('amount_kes',round(p_amount_kes,2),'reference',btrim(p_reference)));
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_review_partner_billing_payment(p_payment_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_payment public.partner_billing_payments%rowtype; v_start timestamptz; v_end timestamptz; v_before jsonb; v_after jsonb;
begin
  -- Service Provider subscription exact receipt verification is applied after row lock.
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision not in ('approve','reject') then raise exception 'Choose approve or reject'; end if;
  select * into v_payment from public.partner_billing_payments where id=p_payment_id for update;
  if not found then raise exception 'Partner payment not found'; end if;
  if v_payment.payment_status<>'pending' then raise exception 'Payment has already been reviewed'; end if;
  if p_decision='approve' then
    if v_payment.partner_type='service_provider' and v_payment.payment_kind='subscription' and v_payment.amount_kes>0 then perform private.service_verify_receipt(p_payment_id,'service_subscription',p_notes);
    else perform private.require_payment_notice('partner_subscription_or_credit',p_payment_id,p_notes);end if;
  end if;
  v_before:=to_jsonb(v_payment);
  update public.partner_billing_payments set payment_status=case when p_decision='approve' then 'confirmed' else 'rejected' end,
    reviewed_at=now(),reviewed_by=auth.uid(),admin_notes=nullif(btrim(coalesce(p_notes,'')),'') where id=p_payment_id returning * into v_payment;
  if p_decision='approve' and v_payment.payment_kind='subscription' then
    select greatest(now(),coalesce(s.ends_at,now())) into v_start from public.partner_subscriptions s
      where s.user_id=v_payment.user_id and s.partner_type=v_payment.partner_type and s.subscription_status='active' for update;
    v_start:=coalesce(v_start,now());
    v_end:=case when v_payment.billing_period='monthly' then v_start+interval '1 month' else v_start+interval '1 year' end;
    insert into public.partner_subscriptions(user_id,partner_type,last_payment_id,subscription_status,starts_at,ends_at)
    values(v_payment.user_id,v_payment.partner_type,v_payment.id,'active',v_start,v_end)
    on conflict(user_id,partner_type) do update set last_payment_id=excluded.last_payment_id,subscription_status='active',starts_at=excluded.starts_at,ends_at=excluded.ends_at,updated_at=now();
  elsif p_decision='approve' and v_payment.payment_kind='premium_extra_acceptance' then
    insert into public.premium_acceptance_credits(payment_id,user_id,purchased_quantity,remaining_quantity)
    values(v_payment.id,v_payment.user_id,v_payment.quantity,v_payment.quantity);
  end if;
  v_after:=to_jsonb(v_payment);
  perform private.write_admin_audit('approval.partner_billing.'||p_decision,'partner_billing_payment',p_payment_id::text,v_before,v_after,jsonb_build_object('notes',p_notes));
  return jsonb_build_object('ok',true,'payment_id',p_payment_id,'status',v_payment.payment_status);
end; $function$;
do $service_migration$
declare f text; patched text;
begin
 select pg_get_functiondef('public.admin_verify_service_quotation_payment(uuid,boolean,text)'::regprocedure) into f;
 patched:=replace(f,'if (p_approved) then perform private.require_payment_notice(''service_request'',p_request_id,p_notes); end if;','-- Exact receipt verification below, after lock.');
 if patched=f then raise exception 'Unexpected service fee verification function';end if;
 f:=patched;
 patched:=replace(f,'v_fee_label := case','if p_approved then if v_request.request_type in (''direct'',''quotation'') then perform private.service_verify_receipt(p_request_id,''service_request_fee'',p_notes);else perform private.require_payment_notice(''service_request'',p_request_id,p_notes);end if;end if; v_fee_label := case');
 if patched=f then patched:=replace(f,'v_fee_label:=case','if p_approved then if v_request.request_type in (''direct'',''quotation'') then perform private.service_verify_receipt(p_request_id,''service_request_fee'',p_notes);else perform private.require_payment_notice(''service_request'',p_request_id,p_notes);end if;end if; v_fee_label:=case');end if;
 if patched=f then raise exception 'Unexpected service fee label';end if;
 execute patched;
end $service_migration$;
revoke execute on function private.service_valid_object(uuid,text,text),private.service_guard_provider_documents(),private.service_guard_listing_price(),private.service_capture_destination(text,uuid,uuid,text),private.service_guard_request(),private.service_capture_request_payment(),private.service_capture_subscription_payment(),private.service_payment_details(uuid,text),private.service_claim_reference(text,text,uuid,numeric,jsonb),private.service_guard_payment_evidence(),private.service_verify_receipt(uuid,text,text) from public,anon,authenticated;
revoke execute on function public.admin_get_service_payment_review(uuid,text),public.service_provider_report_completion(uuid,numeric),public.customer_get_service_completion_payment(uuid),public.customer_confirm_service_completion(uuid,text),public.customer_dispute_service_completion(uuid,text),public.admin_verify_service_labour_payment(uuid,boolean,text,numeric,boolean),public.customer_retry_service_request_fee(uuid,text),public.customer_create_service_request_v2(uuid,uuid,text,text,text,text,date,text,time,text,text,text,text,text,numeric,numeric) from public,anon;
grant execute on function public.admin_get_service_payment_review(uuid,text),public.service_provider_report_completion(uuid,numeric),public.customer_get_service_completion_payment(uuid),public.customer_confirm_service_completion(uuid,text),public.customer_dispute_service_completion(uuid,text),public.admin_verify_service_labour_payment(uuid,boolean,text,numeric,boolean),public.customer_retry_service_request_fee(uuid,text),public.customer_create_service_request_v2(uuid,uuid,text,text,text,text,date,text,time,text,text,text,text,text,numeric,numeric) to authenticated;

-- Professional service jobs are returned through the scoped RPC, not the raw row (which includes confidential payment evidence).
-- Leave any separately developed hire-specific raw read policy unaffected until that workflow is reviewed.
alter policy "Providers read dispatched service requests" on public.service_requests using ((select auth.uid())=provider_id and request_type not in ('direct','quotation') and dispatched_at is not null and request_status in ('dispatched','accepted','declined','quoted','quote_accepted','quote_rejected','in_progress','completed','cancelled'));
