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
   perform private.require_rent_identity(a.id);
   update public.rent_installment_applications set status='under_review',updated_at=now() where id=a.id;
 elsif p_action='reject' and a.status in ('submitted','under_review','needs_information','verified') then
   update public.rent_installment_applications set status='rejected',updated_at=now() where id=a.id;
 elsif p_action='apply_change' then
   select * into r from public.rent_change_requests where id=(p_payload->>'request_id')::uuid and application_id=a.id and status='pending' for update;
   if not found then raise exception 'Pending change request not found'; end if;
   if a.status in ('rejected','closed') then raise exception 'Application is closed'; end if;
   if exists(select 1 from public.rent_payment_claims where application_id=a.id and status='submitted') then raise exception 'Resolve submitted payment claims before amending the plan'; end if;
   if (coalesce(r.proposed_landlord_account,a.landlord_account) is distinct from a.verified_account_snapshot or coalesce(r.proposed_landlord_name,a.landlord_name) is distinct from a.landlord_name) and (select coalesce(sum(amount),0) from public.rent_payment_claims where application_id=a.id and status='verified')>(select coalesce(sum(amount),0) from public.rent_landlord_settlements where application_id=a.id) then raise exception 'Reconcile all received funds before changing the landlord destination';end if;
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
   if (a.verified_account_snapshot is distinct from v_account or a.landlord_name is distinct from trim(p_payload->>'landlord_name')) and (select coalesce(sum(amount),0) from public.rent_payment_claims where application_id=a.id and status='verified')>(select coalesce(sum(amount),0) from public.rent_landlord_settlements where application_id=a.id) then raise exception 'Reconcile received funds before changing verified landlord details';end if;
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
 elsif p_action='verify_payment' and a.status in ('active','suspended') then
   select * into c from public.rent_payment_claims where id=(p_payload->>'claim_id')::uuid and application_id=a.id and status='submitted' for update;
   if not found then raise exception 'Unreviewed claim not found'; end if;
   select * into s from public.rent_payment_schedule where id=c.schedule_id and application_id=a.id;
   if not found then raise exception 'Schedule mismatch'; end if;
   select coalesce(sum(amount),0) into v_paid from public.rent_payment_claims where schedule_id=s.id and status='verified';
   if v_paid+c.amount>s.amount then raise exception 'Claim exceeds outstanding schedule balance'; end if;
   perform private.rent_verify_receipt(c,p_payload);
   update public.rent_payment_claims set status='verified',verified_by=auth.uid(),verified_at=now(),verified_reference=private.rent_normalize_reference(p_payload->>'official_reference'),verified_destination=c.receiving_destination where id=c.id;
 elsif p_action='reject_payment' and a.status in ('active','suspended') then
   update public.rent_payment_claims set status='rejected',verified_by=auth.uid(),verified_at=now()
    where id=(p_payload->>'claim_id')::uuid and application_id=a.id and status='submitted';
   if not found then raise exception 'Claim not found'; end if;
 elsif p_action='settle' and a.status='active' then
   if a.landlord_verified_at is null or a.verified_account_snapshot is null then raise exception 'Landlord unverified'; end if;
   if exists(select 1 from public.rent_change_requests where application_id=a.id and status='pending') then raise exception 'Pending change blocks settlement'; end if;
   v_amount=(p_payload->>'amount')::numeric;v_ref=private.rent_normalize_reference(p_payload->>'external_reference');
   if v_amount is null or v_amount<=0 or v_amount<>round(v_amount,2) or v_ref !~ '^[A-Z0-9-]{5,120}$' or (p_payload->>'settled_on')::date is null or (p_payload->>'settled_on')::date>current_date or trim(coalesce(p_payload->>'confirmed_destination','')) is distinct from a.verified_account_snapshot or (p_payload->>'confirmed_external')::boolean is distinct from true then raise exception 'Confirm exact completed payout reference, date, amount and verified landlord destination'; end if;
   perform private.rent_reference_available(v_ref);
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
end; $function$;
create function private.rent_new_change_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare a public.rent_installment_applications;
begin
 select * into a from public.rent_installment_applications where id=new.application_id for update;
 if not found or a.customer_id is distinct from auth.uid() or new.customer_id is distinct from auth.uid() or a.status in ('rejected','closed') or new.status<>'pending' or new.reviewed_by is not null or new.reviewed_at is not null then raise exception 'Invalid rent change request';end if;
 if not private.rent_county_allowed(coalesce(new.proposed_county,a.county),coalesce(new.proposed_sub_county,a.sub_county)) then raise exception 'Choose an enabled county and matching sub-county';end if;
 return new;
end $$;
create trigger rent_new_change_guard before insert on public.rent_change_requests for each row execute function private.rent_new_change_guard();
revoke execute on function private.rent_new_change_guard() from public,anon,authenticated;
