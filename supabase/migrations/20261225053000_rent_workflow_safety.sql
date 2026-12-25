
-- Rent remains unavailable until a Super Admin enables specific counties and verifies a dedicated collection arrangement.
create table private.rent_operating_control (
 id integer primary key check(id=1),
 collections_enabled boolean not null default false,
 custody_reference text,
 payment_account_id uuid references public.payment_accounts(id),
 updated_by uuid references auth.users(id), updated_at timestamptz not null default now()
);
insert into private.rent_operating_control(id) values(1);
alter table private.rent_operating_control enable row level security;
revoke all on private.rent_operating_control from public,anon,authenticated;
create table private.rent_enabled_counties (
 county_code text primary key references public.kenya_counties(code),
 enabled boolean not null default false, updated_by uuid references auth.users(id),updated_at timestamptz not null default now()
);
alter table private.rent_enabled_counties enable row level security;
revoke all on private.rent_enabled_counties from public,anon,authenticated;
create function private.rent_county_allowed(p_county text,p_subcounty text) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.rent_enabled_counties r join public.kenya_counties c on c.code=r.county_code and c.is_active join public.kenya_subcounties s on s.county_code=c.code and s.is_active where r.enabled and c.code=p_county and s.code=p_subcounty);
$$;
create function private.rent_collection_allowed(p_county text,p_subcounty text) returns boolean language sql stable security definer set search_path='' as $$
 select private.rent_county_allowed(p_county,p_subcounty) and exists(select 1 from private.rent_operating_control c join public.payment_accounts p on p.id=c.payment_account_id where c.id=1 and c.collections_enabled and length(btrim(c.custody_reference))>=5 and p.status='active' and ((p.account_type='mpesa_till' and p.till_number ~ '^[0-9]{5,12}$') or (p.account_type='mpesa_paybill' and p.paybill_number ~ '^[0-9]{5,12}$' and length(btrim(p.account_number))>0)));
$$;
create function public.rent_available_counties() returns table(code text) language sql stable security definer set search_path='' as $$ select c.code from public.kenya_counties c join private.rent_enabled_counties r on r.county_code=c.code where r.enabled and c.is_active order by c.code $$;
create function public.admin_rent_operating_state() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 return jsonb_build_object('control',(select to_jsonb(c) from private.rent_operating_control c where id=1),'counties',(select coalesce(jsonb_agg(jsonb_build_object('code',k.code,'name',k.name,'enabled',coalesce(r.enabled,false)) order by k.name),'[]'::jsonb) from public.kenya_counties k left join private.rent_enabled_counties r on r.county_code=k.code where k.is_active),'accounts',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'display_name',p.display_name,'account_type',p.account_type) order by p.display_name),'[]'::jsonb) from public.payment_accounts p where p.status='active' and p.account_type in ('mpesa_till','mpesa_paybill')));
end $$;
create function public.admin_set_rent_county(p_county text,p_enabled boolean) returns void language plpgsql security definer set search_path='' as $$
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_enabled is null or not exists(select 1 from public.kenya_counties where code=p_county and is_active) then raise exception 'Select an active county';end if;
 insert into private.rent_enabled_counties(county_code,enabled,updated_by) values(p_county,p_enabled,auth.uid()) on conflict(county_code) do update set enabled=excluded.enabled,updated_by=excluded.updated_by,updated_at=now();
 perform private.write_admin_audit('rent.county_availability','rent_county',p_county,null,null,jsonb_build_object('enabled',p_enabled));
end $$;
create function public.admin_set_rent_collection(p_enabled boolean,p_account uuid,p_custody_reference text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_enabled is null then raise exception 'Choose a collection state';end if;
 if p_enabled and (length(btrim(coalesce(p_custody_reference,''))) not between 5 and 200 or not exists(select 1 from public.payment_accounts p where p.id=p_account and p.status='active' and ((p.account_type='mpesa_till' and p.till_number ~ '^[0-9]{5,12}$') or (p.account_type='mpesa_paybill' and p.paybill_number ~ '^[0-9]{5,12}$' and length(btrim(p.account_number))>0)))) then raise exception 'Verify the custody agreement and dedicated active M-Pesa collection account first';end if;
 update private.rent_operating_control set collections_enabled=p_enabled,payment_account_id=p_account,custody_reference=nullif(btrim(p_custody_reference),''),updated_at=now(),updated_by=auth.uid() where id=1;
 perform private.write_admin_audit('rent.collection_control','rent_control','1',null,null,jsonb_build_object('enabled',p_enabled,'account_id',p_account));
end $$;
create function private.rent_destination() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('account_id',p.id,'display_name',p.display_name,'account_type',p.account_type,'business_name',p.business_name,'account_name',p.account_name,'till_number',p.till_number,'paybill_number',p.paybill_number,'account_number',p.account_number,'instructions',p.instructions,
 'destination',case when p.account_type='mpesa_till' then 'M-Pesa Till '||p.till_number else 'M-Pesa Paybill '||p.paybill_number||' Account '||p.account_number end)
 from private.rent_operating_control c join public.payment_accounts p on p.id=c.payment_account_id where c.id=1 and c.collections_enabled and length(btrim(c.custody_reference))>=5 and p.status='active' and ((p.account_type='mpesa_till' and p.till_number ~ '^[0-9]{5,12}$') or (p.account_type='mpesa_paybill' and p.paybill_number ~ '^[0-9]{5,12}$' and length(btrim(p.account_number))>0));
$$;
create function public.rent_customer_payment_destination(p_application uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a public.rent_installment_applications;
begin
 select * into a from public.rent_installment_applications where id=p_application and customer_id=auth.uid();
 if not found or a.status<>'active' or not private.rent_collection_allowed(a.county,a.sub_county) or exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then return null;end if;
 return private.rent_destination()-'account_id';
end $$;
alter table public.rent_installment_applications add column identity_verified_at timestamptz,add column identity_verified_by uuid references auth.users(id),add column approved_terms_snapshot jsonb,add column accepted_terms_snapshot jsonb;
alter table public.rent_payment_claims add column receiving_destination text,add column receiving_account_id uuid references public.payment_accounts(id),add column verified_reference text,add column verified_destination text;
create unique index rent_verified_normal_ref_unique on public.rent_payment_claims(upper(regexp_replace(btrim(transaction_reference),'[[:space:]]+','','g'))) where status='verified';
create unique index rent_payout_normal_ref_unique on public.rent_landlord_settlements(upper(regexp_replace(btrim(external_payout_reference),'[[:space:]]+','','g')));
create function private.require_rent_identity(p_application uuid) returns void language plpgsql security definer set search_path='' as $$
declare a public.rent_installment_applications;
begin
 select * into a from public.rent_installment_applications where id=p_application;
 if not found or length(btrim(coalesce(a.identity_number,''))) not between 4 and 35 or not exists(select 1 from storage.objects o where o.bucket_id='rent-applicant-private' and o.name=a.portrait_path and o.name ~ ('^'||a.customer_id::text||'/'||a.id::text||'\.(jpg|png|webp)$')) then raise exception 'Applicant National ID or passport and uploaded passport photograph are required';end if;
end $$;
create function private.rent_terms_snapshot(p_application uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('version','rent-plan-1','monthly_rent',a.monthly_rent,'deposit_amount',a.deposit_amount,'payment_frequency',a.payment_frequency,'county',a.county,'sub_county',a.sub_county,'estate',a.estate,'landlord_name',a.landlord_name,'destination',a.verified_account_snapshot,'schedule',(select coalesce(jsonb_agg(jsonb_build_object('category',s.category,'due_on',s.due_on,'amount',s.amount) order by s.due_on,s.category,s.sequence_no),'[]'::jsonb) from public.rent_payment_schedule s where s.application_id=a.id),'terms','Pay only the designated LEOGO account once collection is available. Only independently verified receipts count. LEOGO records confirmed external landlord settlements; a receipt submission is not proof of settlement. Changes require reverification and acceptance. This is not a loan.') from public.rent_installment_applications a where a.id=p_application;
$$;
create function private.rent_new_application_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is distinct from new.customer_id or new.status<>'submitted' or num_nonnulls(new.portrait_path,new.approved_at,new.approved_by,new.landlord_verified_at,new.landlord_verified_by,new.customer_accepted_at,new.verified_account_snapshot,new.plan_starts_on,new.identity_verified_at,new.identity_verified_by,new.approved_terms_snapshot,new.accepted_terms_snapshot,new.terms_document_path)>0 then raise exception 'Invalid rent application submission';end if;
 if not private.rent_county_allowed(new.county,new.sub_county) then raise exception 'Rent instalments are not available in the selected location';end if;
 if not exists(select 1 from public.rent_house_types where code=new.house_type and is_active) or new.preferred_installment_cadence is null or new.preferred_minimum_installment is null or new.monthly_rent<>round(new.monthly_rent,2) or new.deposit_amount<>round(new.deposit_amount,2) then raise exception 'Choose an available house type and valid instalment preference';end if;
 return new;
end $$;
create trigger rent_new_application_guard before insert on public.rent_installment_applications for each row execute function private.rent_new_application_guard();
create or replace function private.rent_customer_update_guard() returns trigger language plpgsql set search_path='' as $$
begin
 if current_user not in ('authenticated','anon') then return new;end if;
 if old.customer_id is distinct from auth.uid() or old.status not in ('submitted','needs_information') or (to_jsonb(new)-'portrait_path'-'updated_at') is distinct from (to_jsonb(old)-'portrait_path'-'updated_at') or old.portrait_path is not null or new.portrait_path is null or new.portrait_path !~ ('^'||old.customer_id::text||'/'||old.id::text||'\.(jpg|png|webp)$') then raise exception 'Use authorized rent actions; only initial portrait upload is permitted directly';end if;
 new.updated_at=now();return new;
end $$;
create or replace function public.rent_accept_terms(p_application uuid) returns void language plpgsql security definer set search_path='' as $$
declare a public.rent_installment_applications;
begin
 select * into a from public.rent_installment_applications where id=p_application and customer_id=auth.uid() for update;
 if not found or a.status<>'verified' or a.approved_at is null or a.approved_terms_snapshot is null or a.approved_terms_snapshot is distinct from private.rent_terms_snapshot(a.id) or a.identity_verified_at is null or a.landlord_verified_at is null or exists(select 1 from public.rent_change_requests r where r.application_id=a.id and r.status='pending') then raise exception 'Current approved terms unavailable or changes pending';end if;
 if a.accepted_terms_snapshot=a.approved_terms_snapshot and a.customer_accepted_at is not null then return;end if;
 update public.rent_installment_applications set customer_accepted_at=now(),accepted_terms_snapshot=a.approved_terms_snapshot,updated_at=now() where id=a.id;
end $$;
create function private.rent_normalize_reference(p_ref text) returns text language sql immutable set search_path='' as $$ select upper(regexp_replace(btrim(coalesce(p_ref,'')),'[[:space:]]+','','g')) $$;
create function private.rent_reference_available(p_ref text) returns void language plpgsql security definer set search_path='' as $$
declare r text:=private.rent_normalize_reference(p_ref);
begin
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from public.rent_payment_claims c where c.status='verified' and private.rent_normalize_reference(c.transaction_reference)=r) or exists(select 1 from public.rent_landlord_settlements s where private.rent_normalize_reference(s.external_payout_reference)=r) or exists(select 1 from private.payment_verification_evidence e where private.rent_normalize_reference(e.notification_reference)=r) or exists(select 1 from private.loan_funding_receipts f where f.receipt_reference=r) or exists(select 1 from public.wallet_deposit_requests d where d.request_status='confirmed' and private.rent_normalize_reference(d.payment_reference)=r) or exists(select 1 from public.wallet_loan_repayment_requests q where q.payment_status='verified' and private.rent_normalize_reference(q.payment_reference)=r) then raise exception 'Payment or payout reference has already been reconciled';end if;
end $$;
create function private.rent_new_claim_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare a public.rent_installment_applications; s public.rent_payment_schedule; d jsonb; outstanding numeric;
begin
 select * into a from public.rent_installment_applications where id=new.application_id for update;
 if not found or a.status<>'active' or a.customer_id is distinct from auth.uid() or new.customer_id is distinct from auth.uid() or new.status<>'submitted' or num_nonnulls(new.verified_by,new.verified_at,new.verified_reference,new.verified_destination)>0 or not private.rent_collection_allowed(a.county,a.sub_county) or exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then raise exception 'Rent collection unavailable for this application';end if;
 select * into s from public.rent_payment_schedule where id=new.schedule_id and application_id=a.id;
 if not found then raise exception 'Invalid schedule';end if;
 select s.amount-coalesce(sum(amount),0) into outstanding from public.rent_payment_claims where schedule_id=s.id and status in ('submitted','verified');
 d:=private.rent_destination();
 new.transaction_reference:=private.rent_normalize_reference(new.transaction_reference);
 if d is null or new.transaction_reference !~ '^[A-Z0-9]{10}$' or new.transaction_reference !~ '[A-Z]' or new.transaction_reference !~ '[0-9]' or new.paid_on>current_date or new.amount<>round(new.amount,2) or new.amount<=0 or new.amount>outstanding then raise exception 'Enter one genuine 10-character M-Pesa code, valid paid date and amount within the remaining balance';end if;
 perform private.rent_reference_available(new.transaction_reference);
 if exists(select 1 from public.rent_payment_claims where application_id=a.id and transaction_reference=new.transaction_reference and status='submitted') then raise exception 'This receipt is already pending review';end if;
 if new.receiving_destination is distinct from d->>'destination' then raise exception 'The receiving account changed; refresh and contact LEOGO about any payment already sent'; end if;
 new.provider:=case when d->>'account_type'='mpesa_till' then 'M-Pesa Till' else 'M-Pesa Paybill' end;
 new.receiving_destination:=d->>'destination';new.receiving_account_id:=(d->>'account_id')::uuid;
 return new;
end $$;
create trigger rent_new_claim_guard before insert on public.rent_payment_claims for each row execute function private.rent_new_claim_guard();
create function private.rent_verify_receipt(c public.rent_payment_claims,p_payload jsonb) returns void language plpgsql security definer set search_path='' as $$
declare r text:=private.rent_normalize_reference(p_payload->>'official_reference');
begin
 if c.receiving_destination is null or r is distinct from private.rent_normalize_reference(c.transaction_reference) or (p_payload->>'received_amount')::numeric is distinct from c.amount or (p_payload->>'official_paid_on')::date is distinct from c.paid_on or c.paid_on>current_date or btrim(coalesce(p_payload->>'received_destination','')) is distinct from c.receiving_destination or (p_payload->>'confirmed_external')::boolean is distinct from true then raise exception 'Independently reconcile exact official M-Pesa code, amount, date and receiving account';end if;
 perform private.rent_reference_available(r);
 if exists(select 1 from jsonb_array_elements(public.admin_search_payment_reference(r)->'matches') m where lower(coalesce(m->>'status','')) in ('paid','verified','confirmed','approved','completed','settled','released','credit','debit','success','successful','refunded')) then raise exception 'Receipt already appears in another reconciled payment record';end if;
 insert into private.payment_verification_evidence(payment_kind,payment_record_id,verified_by,notification_reference) values('rent_installment',c.id,auth.uid(),r);
end $$;
-- Prevent other payment modules from subsequently using a rent reconciliation reference.
create function private.guard_rent_reconciled_evidence() returns trigger language plpgsql security definer set search_path='' as $$
declare r text:=private.rent_normalize_reference(new.notification_reference);
begin
 if r='' then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from public.rent_payment_claims c where c.status='verified' and private.rent_normalize_reference(c.transaction_reference)=r and not (new.payment_kind='rent_installment' and new.payment_record_id=c.id)) or exists(select 1 from public.rent_landlord_settlements s where private.rent_normalize_reference(s.external_payout_reference)=r) then raise exception 'Reference already reconciled in rent';end if;
 return new;
end $$;
create trigger guard_rent_reconciled_evidence before insert or update on private.payment_verification_evidence for each row execute function private.guard_rent_reconciled_evidence();
CREATE OR REPLACE FUNCTION public.rent_admin_action(p_application uuid, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.rent_installment_applications%rowtype; r public.rent_change_requests%rowtype;
  s public.rent_payment_schedule%rowtype; c public.rent_payment_claims%rowtype;
  v_amount numeric(14,2); v_paid numeric(14,2); v_settled numeric(14,2);
  v_months int; v_n int; v_start date; v_ref text; v_account text;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if p_action='settle' then
   if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement permission required'; end if;
 elsif p_action in ('verify_payment','reject_payment') then
   if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required'; end if;
 elsif not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
 select * into a from public.rent_installment_applications where id=p_application for update;
 if not found then raise exception 'Application not found'; end if;
 if p_action='review' and a.status in ('submitted','needs_information') then
   update public.rent_installment_applications set status='under_review',updated_at=now() where id=a.id;
 elsif p_action='reject' and a.status in ('submitted','under_review','needs_information','verified') then
   update public.rent_installment_applications set status='rejected',updated_at=now() where id=a.id;
 elsif p_action='apply_change' then
   select * into r from public.rent_change_requests where id=(p_payload->>'request_id')::uuid and application_id=a.id and status='pending' for update;
   if not found then raise exception 'Pending change request not found'; end if;
   if a.status in ('rejected','closed') then raise exception 'Application is closed'; end if;
   if exists(select 1 from public.rent_payment_claims where application_id=a.id and status='submitted') then raise exception 'Resolve submitted payment claims before amending the plan'; end if;
   if coalesce(r.proposed_landlord_account,a.landlord_account) is distinct from a.verified_account_snapshot and (select coalesce(sum(amount),0) from public.rent_payment_claims where application_id=a.id and status='verified')>(select coalesce(sum(amount),0) from public.rent_landlord_settlements where application_id=a.id) then raise exception 'Reconcile all received funds before changing the landlord destination';end if;
   if not private.rent_county_allowed(coalesce(r.proposed_county,a.county),coalesce(r.proposed_sub_county,a.sub_county)) then raise exception 'Rent is unavailable in the selected county/sub-county';end if;
   update public.rent_installment_applications set
    county=coalesce(r.proposed_county,a.county), sub_county=coalesce(r.proposed_sub_county,a.sub_county),
    estate=coalesce(r.proposed_estate,a.estate),map_pin=coalesce(r.proposed_map_pin,a.map_pin),
    landlord_name=coalesce(r.proposed_landlord_name,a.landlord_name),landlord_account=coalesce(r.proposed_landlord_account,a.landlord_account),
    landlord_verified_at=null,landlord_verified_by=null,verified_account_snapshot=null,
    customer_accepted_at=null,accepted_terms_snapshot=null,approved_terms_snapshot=null,status='under_review',approved_at=null,approved_by=null,updated_at=now() where id=a.id;
   update public.rent_change_requests set status='applied',reviewed_by=auth.uid(),reviewed_at=now() where id=r.id;
 elsif p_action='reject_change' then
   update public.rent_change_requests set status='rejected',reviewed_by=auth.uid(),reviewed_at=now()
    where id=(p_payload->>'request_id')::uuid and application_id=a.id and status='pending';
   if not found then raise exception 'Pending change request not found'; end if;
 elsif p_action='verify_landlord' and a.status in ('under_review','verified','suspended') then
   perform private.require_rent_identity(a.id);
   if (p_payload->>'identity_verified')::boolean is distinct from true then raise exception 'Confirm actual applicant ID and portrait verification';end if;
   v_account=trim(coalesce(p_payload->>'account',''));
   if length(v_account)<5 or length(trim(coalesce(p_payload->>'landlord_name','')))<2 then raise exception 'Verified landlord name and destination required'; end if;
   update public.rent_installment_applications set landlord_name=trim(p_payload->>'landlord_name'),landlord_account=v_account,
    verified_account_snapshot=v_account,landlord_verified_at=now(),landlord_verified_by=auth.uid(),identity_verified_at=now(),identity_verified_by=auth.uid(),customer_accepted_at=null,accepted_terms_snapshot=null,approved_terms_snapshot=null,
    status='under_review',updated_at=now() where id=a.id;
 elsif p_action='approve' and a.status='under_review' then
   perform private.require_rent_identity(a.id);
   if a.identity_verified_at is null or a.landlord_verified_at is null or a.verified_account_snapshot is null then raise exception 'Verify applicant identity and landlord first'; end if;
   if not private.rent_county_allowed(a.county,a.sub_county) then raise exception 'Rent is unavailable in this county';end if;
   if exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then raise exception 'Resolve customer changes first'; end if;
   v_start=(p_payload->>'starts_on')::date;
   if v_start is null or (v_start<current_date and not exists(select 1 from public.rent_payment_claims where application_id=a.id)) then raise exception 'A current or future plan start date is required for a new schedule'; end if;
   v_months=case a.payment_frequency when 'monthly' then 1 when 'quarterly' then 3 when 'four_months' then 4 when 'half_yearly' then 6 else 12 end;
   if not exists(select 1 from public.rent_payment_claims where application_id=a.id) then
    delete from public.rent_payment_schedule where application_id=a.id;
    for v_n in 0..(12/v_months)-1 loop
     insert into public.rent_payment_schedule(application_id,sequence_no,category,due_on,amount)
      values(a.id,v_n+1,'rent',(v_start+(v_n*v_months||' months')::interval)::date,a.monthly_rent*v_months);
    end loop;
    if a.deposit_amount>0 then insert into public.rent_payment_schedule(application_id,sequence_no,category,due_on,amount)
     values(a.id,0,'deposit',v_start,a.deposit_amount); end if;
   else
    -- Preserve billed periods and reconciled money after a landlord/location amendment.
    if v_start<>a.plan_starts_on then raise exception 'Existing payment history fixes original schedule start'; end if;
   end if;
   update public.rent_installment_applications set status='verified',plan_starts_on=v_start,approved_at=now(),approved_by=auth.uid(),customer_accepted_at=null,accepted_terms_snapshot=null,approved_terms_snapshot=private.rent_terms_snapshot(a.id),updated_at=now() where id=a.id;
 elsif p_action='activate' and a.status='verified' then
   perform private.require_rent_identity(a.id);
   if a.customer_accepted_at is null or a.landlord_verified_at is null or a.identity_verified_at is null or a.approved_terms_snapshot is null or a.accepted_terms_snapshot is distinct from a.approved_terms_snapshot or a.approved_terms_snapshot is distinct from private.rent_terms_snapshot(a.id) then raise exception 'Verified identity, landlord and acceptance of exact approved terms required'; end if;
   if not private.rent_collection_allowed(a.county,a.sub_county) then raise exception 'Rent collection is not enabled for this county';end if;
   if exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then raise exception 'Resolve pending changes'; end if;
   update public.rent_installment_applications set status='active',updated_at=now() where id=a.id;
 elsif p_action='verify_payment' and a.status='active' then
   select * into c from public.rent_payment_claims where id=(p_payload->>'claim_id')::uuid and application_id=a.id and status='submitted' for update;
   if not found then raise exception 'Unreviewed claim not found'; end if;
   select * into s from public.rent_payment_schedule where id=c.schedule_id and application_id=a.id;
   if not found then raise exception 'Schedule mismatch'; end if;
   select coalesce(sum(amount),0) into v_paid from public.rent_payment_claims where schedule_id=s.id and status='verified';
   if v_paid+c.amount>s.amount then raise exception 'Claim exceeds outstanding schedule balance'; end if;
   perform private.rent_verify_receipt(c,p_payload);
   update public.rent_payment_claims set status='verified',verified_by=auth.uid(),verified_at=now(),verified_reference=private.rent_normalize_reference(p_payload->>'official_reference'),verified_destination=c.receiving_destination where id=c.id;
 elsif p_action='reject_payment' and a.status='active' then
   update public.rent_payment_claims set status='rejected',verified_by=auth.uid(),verified_at=now()
    where id=(p_payload->>'claim_id')::uuid and application_id=a.id and status='submitted';
   if not found then raise exception 'Claim not found'; end if;
 elsif p_action='settle' and a.status='active' then
   if a.landlord_verified_at is null or a.verified_account_snapshot is null then raise exception 'Landlord unverified'; end if;
   if exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then raise exception 'Pending change blocks settlement'; end if;
   v_amount=(p_payload->>'amount')::numeric;v_ref=private.rent_normalize_reference(p_payload->>'external_reference');
   if v_amount is null or v_amount<=0 or v_amount<>round(v_amount,2) or v_ref !~ '^[A-Z0-9-]{5,120}
   select coalesce(sum(amount),0) into v_paid from public.rent_payment_claims where application_id=a.id and status='verified';
   select coalesce(sum(amount),0) into v_settled from public.rent_landlord_settlements where application_id=a.id;
   if v_amount>v_paid-v_settled then raise exception 'Insufficient externally verified, unsettled receipts'; end if;
   insert into public.rent_landlord_settlements(application_id,amount,destination_snapshot,external_payout_reference,settled_on,recorded_by)
    values(a.id,v_amount,a.verified_account_snapshot,v_ref,(p_payload->>'settled_on')::date,auth.uid());
 elsif p_action='suspend' and a.status in ('active','verified') then
   update public.rent_installment_applications set status='suspended',updated_at=now() where id=a.id;
 else raise exception 'Invalid action or status transition'; end if;
 perform private.write_admin_audit('rent.'||p_action,'rent_installment_application',a.id::text,null,null,jsonb_build_object('previous_status',a.status,'claim_id',p_payload->>'claim_id','request_id',p_payload->>'request_id'));
 return jsonb_build_object('application_id',a.id,'action',p_action,'ok',true);
end; $function$
 or (p_payload->>'settled_on')::date is null or (p_payload->>'settled_on')::date>current_date or trim(coalesce(p_payload->>'confirmed_destination','')) is distinct from a.verified_account_snapshot or (p_payload->>'confirmed_external')::boolean is distinct from true then raise exception 'Confirm exact completed payout reference, date, amount and verified landlord destination'; end if;
   perform private.rent_reference_available(v_ref);
   select coalesce(sum(amount),0) into v_paid from public.rent_payment_claims where application_id=a.id and status='verified';
   select coalesce(sum(amount),0) into v_settled from public.rent_landlord_settlements where application_id=a.id;
   if v_amount>v_paid-v_settled then raise exception 'Insufficient externally verified, unsettled receipts'; end if;
   insert into public.rent_landlord_settlements(application_id,amount,destination_snapshot,external_payout_reference,settled_on,recorded_by)
    values(a.id,v_amount,a.verified_account_snapshot,v_ref,(p_payload->>'settled_on')::date,auth.uid());
 elsif p_action='suspend' and a.status in ('active','verified') then
   update public.rent_installment_applications set status='suspended',updated_at=now() where id=a.id;
 else raise exception 'Invalid action or status transition'; end if;
 return jsonb_build_object('application_id',a.id,'action',p_action,'ok',true);
end; $function$

CREATE OR REPLACE FUNCTION private.check_rent_advance_simulation(p_application uuid, p_amount numeric, p_note text)
 RETURNS rent_installment_applications
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.rent_installment_applications; v_count integer;
begin
 if to_regclass('public.rent_advance_simulations') is null then
   raise exception 'Rent Advance simulation is available in staging only';
 end if;
 select * into a from public.rent_installment_applications where id=p_application for update;
 if not found or a.status <> 'active' or a.landlord_verified_at is null
   or a.verified_account_snapshot is null or a.customer_accepted_at is null then
   raise exception 'An active accepted plan and verified landlord are required';
 end if;
 if not exists (select 1 from auth.users u where u.id=a.customer_id
   and u.created_at <= now()-interval '1 year') then
   raise exception 'Customer must have been a LEOGO member for at least one year';
 end if;
 if exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then
   raise exception 'Resolve landlord or location changes before simulation';
 end if;
 -- Two different rent periods with verified payments made by their due dates.
 select count(*) into v_count from (select s.id from public.rent_payment_schedule s join public.rent_payment_claims c on c.schedule_id=s.id and c.application_id=s.application_id and c.status='verified' and c.paid_on<=s.due_on where s.application_id=a.id and s.category='rent' and s.due_on<=current_date group by s.id,s.amount having sum(c.amount)>=s.amount) fully_paid;
 if v_count < 2 then raise exception 'At least two matured rent periods fully paid on time are required'; end if;
 -- A currently overdue, incompletely paid rent period is not good payment history.
 if exists(
   select 1 from public.rent_payment_schedule s
   left join public.rent_payment_claims c on c.schedule_id=s.id and c.status='verified'
   where s.application_id=a.id and s.category='rent' and s.due_on<current_date
   group by s.id,s.amount having coalesce(sum(c.amount),0)<s.amount
 ) then raise exception 'Outstanding overdue rent period prevents Rent Advance approval'; end if;
 perform private.require_rent_identity(a.id);
 if a.identity_verified_at is null or a.accepted_terms_snapshot is null or a.accepted_terms_snapshot is distinct from a.approved_terms_snapshot then raise exception 'Identity verification and accepted terms are required';end if;
 if p_amount is null or p_amount<=0 or p_amount>a.monthly_rent then
   raise exception 'Staging simulated advance must be no greater than one month rent';
 end if;
 if length(trim(coalesce(p_note,''))) not between 15 and 1000 then
   raise exception 'Record a 15-1000 character eligibility assessment';
 end if;
 return a;
end;
$function$

revoke execute on function private.rent_county_allowed(text,text),private.rent_collection_allowed(text,text),private.rent_destination(),private.require_rent_identity(uuid),private.rent_terms_snapshot(uuid),private.rent_new_application_guard(),private.rent_new_claim_guard(),private.rent_normalize_reference(text),private.rent_reference_available(text),private.rent_verify_receipt(public.rent_payment_claims,jsonb),private.guard_rent_reconciled_evidence() from public,anon,authenticated;
revoke execute on function public.rent_available_counties(),public.admin_rent_operating_state(),public.admin_set_rent_county(text,boolean),public.admin_set_rent_collection(boolean,uuid,text),public.rent_customer_payment_destination(uuid) from public,anon,authenticated;
grant execute on function public.rent_available_counties() to anon,authenticated;
grant execute on function public.admin_rent_operating_state(),public.admin_set_rent_county(text,boolean),public.admin_set_rent_collection(boolean,uuid,text),public.rent_customer_payment_destination(uuid) to authenticated;
