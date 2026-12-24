create or replace function public.admin_disburse_wallet_loan_live_offer(p_offer_id uuid,p_confirmed boolean) returns uuid
language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_live_offers; a public.wallet_loan_applications; c private.loan_launch_control;
 s public.wallet_loan_settings; f private.loan_funding_receipts; v_id uuid; v_principal numeric; v_total numeric;
 v_term integer; v_grace integer; v_due date; v_collateral uuid; v_type text;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_confirmed is distinct from true then raise exception 'Verify identity, accepted terms and allocated partner funds before disbursement';end if;
 select * into o from private.wallet_loan_live_offers where id=p_offer_id for update;
 if not found or o.decision is distinct from 'accepted' then raise exception 'An accepted live offer is required';end if;
 if o.loan_id is not null then return o.loan_id;end if;
 perform pg_advisory_xact_lock(hashtextextended(o.user_id::text,99251));
 select * into a from public.wallet_loan_applications where id=o.application_id for update;
 select * into s from public.wallet_loan_settings where id=1 for share;
 perform pg_advisory_xact_lock(627243128,1);
 select * into c from private.loan_launch_control where id=1 for update;
 v_type:=a.loan_type;
 if a.operating_mode<>'live' or a.application_status<>'approved' or o.expires_at<=now()
 or not private.loan_live_ready(v_type) or o.agreement_reference is distinct from c.agreement_reference
 or (v_type='savings_history' and not s.applications_enabled) or (v_type='asset_secured' and not s.asset_applications_enabled)
 or o.terms#>>'{master_terms,id}' is distinct from private.loan_latest_term('master')::text
 or o.terms#>>'{product_terms,id}' is distinct from private.loan_latest_term(v_type)::text then
  raise exception 'Loan service or accepted offer unavailable';end if;
 if not exists(select 1 from public.wallet_accounts where user_id=o.user_id and account_status='active') then raise exception 'Customer wallet is not active';end if;
 if exists(select 1 from public.wallet_loans where user_id=o.user_id and status in ('active','overdue')) then raise exception 'Customer already has an active loan';end if;
 perform private.assert_live_loan_identity(a);
 v_principal:=(o.snapshot->>'principal_kes')::numeric;v_total:=(o.snapshot->>'total_due_kes')::numeric;
 v_term:=(o.snapshot->>'term_days')::integer;v_grace:=(o.snapshot->>'grace_days')::integer;
 if v_type='asset_secured' then
  select id into v_collateral from public.wallet_loan_asset_collateral
   where application_id=a.id and custody_status='stored'
   and inspection_value_kes*coalesce(a.asset_ltv_percent_snapshot,s.asset_loan_to_value_percent)/100>=v_principal for update;
  if v_collateral is null then raise exception 'Stored inspected collateral is required';end if;
 end if;
 select * into f from private.loan_funding_receipts where agreement_reference=c.agreement_reference
 and amount_kes-allocated_kes>=v_principal order by verified_at,id limit 1 for update;
 if not found then raise exception 'No sufficiently funded verified receipt; do not disburse';end if;
 v_due:=(now() at time zone 'Africa/Nairobi')::date+v_term;
 insert into public.wallet_loans(loan_reference,application_id,user_id,principal_kes,interest_percent,interest_kes,
 processing_fee_percent,processing_fee_kes,overdue_penalty_percent,total_due_kes,outstanding_kes,term_days,approved_at,
 disbursed_at,due_date,grace_until,approved_by,loan_type,collateral_id,recovery_after_overdue_days)
 values(o.snapshot->>'loan_reference',a.id,o.user_id,v_principal,(o.snapshot->>'interest_percent')::numeric,
 (o.snapshot->>'interest_kes')::numeric,(o.snapshot->>'processing_fee_percent')::numeric,(o.snapshot->>'processing_fee_kes')::numeric,
 (o.snapshot->>'overdue_penalty_percent')::numeric,v_total,v_total,v_term,a.approved_at,now(),v_due,v_due+v_grace,
 a.reviewed_by,v_type,v_collateral,coalesce(a.recovery_after_overdue_days_snapshot,0)) returning id into v_id;
 if v_collateral is not null then
  update public.wallet_loan_asset_collateral set loan_id=v_id,updated_at=now() where id=v_collateral and application_id=a.id;
 end if;
 update private.loan_funding_receipts set allocated_kes=allocated_kes+v_principal where id=f.id;
 insert into private.wallet_loan_funding_allocations(loan_id,receipt_id,amount_kes,authorized_by) values(v_id,f.id,v_principal,auth.uid());
 update private.wallet_loan_live_offers set loan_id=v_id,disbursed_at=now() where id=o.id;
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,loan_id,external_reference,description)
 values(o.user_id,'loan_disbursement','credit',v_principal,v_id,o.snapshot->>'loan_reference','Funded loan disbursement');
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(o.user_id,'wallet_loan','Loan disbursed','Your approved loan of KSh '||v_principal::text||' has been credited to your LEOGO Wallet.',
 'wallet_loan',v_id,'wallet_loan_disbursed_'||v_id::text,'wallet',jsonb_build_object('loan_id',v_id,'amount_kes',v_principal));
 perform private.write_admin_audit('loan.live.disbursed','wallet_loan',v_id::text,null,null,jsonb_build_object('amount_kes',v_principal,'funding_receipt_id',f.id,'offer_id',o.id));
 return v_id;
end $$;
revoke all on function public.admin_disburse_wallet_loan_live_offer(uuid,boolean) from public,anon;
grant execute on function public.admin_disburse_wallet_loan_live_offer(uuid,boolean) to authenticated;
CREATE OR REPLACE FUNCTION public.admin_review_wallet_loan_repayment(p_repayment_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r public.wallet_loan_repayment_requests%rowtype;l public.wallet_loans%rowtype;
  v_before jsonb;v_after jsonb;v_new_repaid numeric(14,2);v_new_outstanding numeric(14,2);
begin

  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision not in ('verify','reject') then raise exception 'Choose verify or reject'; end if;
  if p_decision='reject' and char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Add a rejection reason'; end if;
  select * into r from public.wallet_loan_repayment_requests where id=p_repayment_id for update;
  if not found or r.payment_status<>'pending' then raise exception 'Pending repayment not found'; end if;
  select * into l from public.wallet_loans where id=r.loan_id for update;
  if not found then raise exception 'Loan not found'; end if;
  if p_decision='verify' then
    perform private.require_payment_notice('wallet_loan_repayment',p_repayment_id,p_notes);
    if exists(select 1 from private.wallet_loan_live_offers where loan_id=l.id) then
      if not exists(select 1 from private.payment_verification_evidence e where e.payment_kind='wallet_loan_repayment' and e.payment_record_id=r.id and upper(btrim(e.notification_reference))=upper(btrim(r.payment_reference))) then
        raise exception 'The verified payment notification reference must match the customer repayment reference';end if;
      if exists(select 1 from private.payment_verification_evidence e where upper(btrim(e.notification_reference))=upper(btrim(r.payment_reference)) and (e.payment_kind<>'wallet_loan_repayment' or e.payment_record_id<>r.id))
        or exists(select 1 from private.loan_funding_receipts f where f.receipt_reference=upper(regexp_replace(btrim(r.payment_reference),'[[:space:]]+','','g')))
        or exists(select 1 from public.wallet_deposit_requests d where d.request_status='confirmed' and upper(btrim(d.payment_reference))=upper(btrim(r.payment_reference))) then
        raise exception 'Payment evidence already used for another transaction';end if;
    end if;
  end if;
  v_before:=to_jsonb(r);
  if p_decision='reject' then
    update public.wallet_loan_repayment_requests set payment_status='rejected',reviewed_at=now(),reviewed_by=auth.uid(),
      admin_notes=btrim(p_notes),updated_at=now() where id=r.id;
  else
    if r.amount_kes>l.outstanding_kes then raise exception 'Repayment exceeds the current outstanding balance'; end if;
    v_new_repaid:=round(l.amount_repaid_kes+r.amount_kes,2);
    v_new_outstanding:=greatest(0,round(l.total_due_kes-v_new_repaid,2));
    update public.wallet_loan_repayment_requests set payment_status='verified',reviewed_at=now(),reviewed_by=auth.uid(),
      admin_notes=nullif(btrim(coalesce(p_notes,'')),''),updated_at=now() where id=r.id;
    update public.wallet_loans set amount_repaid_kes=v_new_repaid,outstanding_kes=v_new_outstanding,
      status=case when v_new_outstanding<=0 then 'paid' else status end,
      paid_at=case when v_new_outstanding<=0 then now() else paid_at end,updated_at=now() where id=l.id;

    if v_new_outstanding<=0 and l.loan_type='asset_secured' and l.collateral_id is not null then
      update public.wallet_loan_asset_collateral
      set custody_status=case
            when custody_status in ('stored','recovery_review','sale_authorized') then 'release_ready'
            else custody_status
          end,
          release_authorized_at=case
            when custody_status in ('stored','recovery_review','sale_authorized') then now()
            else release_authorized_at
          end,
          updated_at=now()
      where id=l.collateral_id and custody_status<>'sold';
      if found then
        insert into public.wallet_loan_asset_events(collateral_id,event_type,actor_user_id,actor_role,notes,metadata)
        values(l.collateral_id,'release_authorized',auth.uid(),'admin','Loan fully repaid before asset sale. Asset authorized for return to customer.',
          jsonb_build_object('loan_id',l.id));
        insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
        values(l.user_id,'wallet_loan','Asset ready for return',
          'Your Asset Loan is fully paid. The held asset is now authorized for release by the Pickup Station.',
          'wallet_loan_asset',l.collateral_id,'wallet_loan_asset_release_ready_'||l.collateral_id::text,'wallet','{}'::jsonb)
        on conflict do nothing;
      end if;
    end if;
  end if;
  select to_jsonb(x) into v_after from public.wallet_loan_repayment_requests x where id=r.id;
  perform private.write_admin_audit('wallet_loan.repayment.'||p_decision,'wallet_loan_repayment',r.id::text,v_before,v_after,
    jsonb_build_object('loan_id',r.loan_id,'notes',nullif(btrim(coalesce(p_notes,'')),''))
  );
  insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
  values(r.user_id,'wallet_loan',
    case when p_decision='verify' then 'Loan repayment verified' else 'Loan repayment rejected' end,
    case when p_decision='verify' then 'Your repayment of KSh '||to_char(r.amount_kes,'FM999G999G990D00')||' has been applied to loan '||l.loan_reference||'.'
      else 'Your loan repayment was rejected.'||case when nullif(btrim(coalesce(p_notes,'')),'') is null then '' else ' Reason: '||btrim(p_notes) end end,
    'wallet_loan_repayment',r.id,'wallet_loan_repayment_'||p_decision||'_'||r.id::text,'wallet',
    jsonb_build_object('loan_id',r.loan_id,'amount_kes',r.amount_kes)
  );
  return jsonb_build_object('ok',true,'decision',p_decision,'repayment_id',r.id);
end
$function$
;
CREATE OR REPLACE FUNCTION public.submit_wallet_loan_repayment(p_loan_id uuid, p_amount_kes numeric, p_payment_reference text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  l public.wallet_loans%rowtype;
  s public.wallet_loan_settings%rowtype;
  v_id uuid;
  v_ref text;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  perform private.refresh_wallet_loan_statuses();

  select * into l from public.wallet_loans
  where id=p_loan_id and user_id=v_uid for update;
  if not found then raise exception 'Loan not found'; end if;
  if l.status not in ('active','overdue') or l.outstanding_kes<=0 then
    raise exception 'This loan does not have an outstanding balance';
  end if;

  select * into s from public.wallet_loan_settings where id=1;
  if p_amount_kes is null or p_amount_kes<=0 or p_amount_kes>l.outstanding_kes-(select coalesce(sum(amount_kes),0) from public.wallet_loan_repayment_requests where loan_id=l.id and payment_status='pending') then
    raise exception 'Amount exceeds the outstanding balance after pending repayments (KSh %)',l.outstanding_kes;
  end if;
  if p_amount_kes<>round(p_amount_kes,2) then raise exception 'Loan repayment amount may have at most two decimal places'; end if;
  if not s.allow_partial_repayment and p_amount_kes<l.outstanding_kes then
    raise exception 'Partial repayment is not enabled for loans';
  end if;
  if char_length(btrim(coalesce(p_payment_reference,''))) not between 6 and 120 then
    raise exception 'Enter a valid repayment transaction reference';
  end if;
  if not exists(
    select 1 from public.payment_account_assignments a
    join public.payment_accounts p on p.id=a.account_id
    where a.function_code='loan_repayment' and p.status='active'
  ) then
    raise exception 'Loan repayment payment destination is being configured';
  end if;

  v_ref:='LRP-'||to_char(now() at time zone 'Africa/Nairobi','YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  insert into public.wallet_loan_repayment_requests(
    repayment_reference,loan_id,user_id,amount_kes,payment_reference
  ) values(
    v_ref,l.id,v_uid,round(p_amount_kes,2),upper(btrim(p_payment_reference))
  ) returning id into v_id;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_uid,'wallet_loan','Loan repayment submitted',
    'Your repayment for '||l.loan_reference||' is waiting for Admin verification.',
    'wallet_loan_repayment',v_id,'wallet_loan_repayment_submitted_'||v_id::text,'wallet',
    jsonb_build_object('loan_id',l.id,'amount_kes',round(p_amount_kes,2))
  );

  return jsonb_build_object('ok',true,'repayment_id',v_id,'repayment_reference',v_ref,'status','pending');
exception when unique_violation then
  raise exception 'This repayment transaction reference has already been submitted';
end
$function$
;
