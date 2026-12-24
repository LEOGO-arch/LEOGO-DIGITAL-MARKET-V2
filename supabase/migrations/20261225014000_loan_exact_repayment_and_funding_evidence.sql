CREATE OR REPLACE FUNCTION public.admin_review_wallet_loan_repayment(p_repayment_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r public.wallet_loan_repayment_requests%rowtype;l public.wallet_loans%rowtype;
  v_before jsonb;v_after jsonb;v_new_repaid numeric(14,2);v_new_outstanding numeric(14,2);v_received_text text;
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
      v_received_text:=(regexp_match(coalesce(p_notes,''),'^Verified received amount \(Ksh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1];
      if v_received_text is null or v_received_text::numeric<>r.amount_kes or coalesce(p_notes,'') !~* '(^|\n)Payment recipient verified:[[:blank:]]*yes([[:blank:]]*\n|$)' then raise exception 'Verify the exact received amount and recipient account for this loan repayment';end if;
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
CREATE OR REPLACE FUNCTION public.admin_record_loan_funding(p_agreement_reference text, p_receipt_reference text, p_amount_kes numeric, p_confirmed boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid; c private.loan_launch_control; r text:=upper(regexp_replace(btrim(coalesce(p_receipt_reference,'')),'[[:space:]]+','','g'));
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_confirmed is distinct from true or char_length(r) not between 6 and 150
 or char_length(btrim(coalesce(p_agreement_reference,''))) not between 3 and 150
 or p_amount_kes is null or p_amount_kes<=0 or p_amount_kes>1000000000 or p_amount_kes<>round(p_amount_kes,2) then
   raise exception 'Record an independently verified funding receipt with its exact amount and agreement reference';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.payment_verification_evidence e where upper(regexp_replace(btrim(e.notification_reference),'[[:space:]]+','','g'))=r)
 or exists(select 1 from public.wallet_deposit_requests d where d.request_status='confirmed' and upper(regexp_replace(btrim(d.payment_reference),'[[:space:]]+','','g'))=r)
 or exists(select 1 from public.wallet_loan_repayment_requests q where q.payment_status='verified' and upper(regexp_replace(btrim(q.payment_reference),'[[:space:]]+','','g'))=r) then raise exception 'This reference was already used for another payment';end if;
 select * into c from private.loan_launch_control where id=1 for update;
 if c.mode='live' and c.agreement_reference is distinct from btrim(p_agreement_reference) then raise exception 'Pause before recording funds against another agreement';end if;
 insert into private.loan_funding_receipts(agreement_reference,receipt_reference,amount_kes,verified_by)
 values(btrim(p_agreement_reference),r,p_amount_kes,auth.uid()) returning id into v_id;
 perform private.write_admin_audit('loan.funding.received','loan_funding_receipt',v_id::text,null,null,jsonb_build_object('amount_kes',p_amount_kes,'reference',r));
 return v_id;
exception when unique_violation then raise exception 'Funding receipt has already been recorded';
end $function$
;

create or replace function private.guard_loan_funding_payment_evidence() returns trigger
language plpgsql security definer set search_path='' as $$
declare r text:=upper(regexp_replace(btrim(coalesce(new.notification_reference,'')),'[[:space:]]+','','g'));
begin
 if r='' then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.loan_funding_receipts where receipt_reference=r) then
  raise exception 'This payment reference was already recorded as dedicated loan funding';
 end if;
 return new;
end $$;
revoke all on function private.guard_loan_funding_payment_evidence() from public,anon,authenticated;
create or replace trigger guard_loan_funding_payment_evidence before insert on private.payment_verification_evidence for each row execute function private.guard_loan_funding_payment_evidence();
