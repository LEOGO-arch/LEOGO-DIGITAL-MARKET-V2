-- Run against staging after installing the simulation-offer migration.
begin;

do $test$
declare
  borrower uuid:=gen_random_uuid(); other_user uuid:=gen_random_uuid(); reviewer uuid;
  application uuid; offer uuid; accepted timestamptz;
begin
  select user_id into strict reviewer from public.admin_users where role='super_admin' and status='active' limit 1;
  insert into auth.users(id,email,aud,role) values
    (borrower,'qa-loan-offer-borrower@example.invalid','authenticated','authenticated'),
    (other_user,'qa-loan-offer-other@example.invalid','authenticated','authenticated');
  insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate)
  values(borrower,'Synthetic QA Borrower','+254179248367','Siaya','Alego Usonga','Synthetic QA');
  insert into public.wallet_loan_applications(user_id,requested_amount_kes,purpose,consent_accepted,
    requested_term_days,eligibility_snapshot_eligible,max_eligible_amount_kes,interest_percent_snapshot,
    processing_fee_percent_snapshot,grace_days_snapshot,overdue_penalty_percent_snapshot,
    identity_type,identity_number,identity_front_path,identity_back_path,applicant_passport_photo_path)
  values(borrower,100,'Synthetic offer test',true,30,true,200,2.5,1,2,0,
    'national_id','QA00000001','test-front','test-back','test-photo') returning id into application;
  perform set_config('request.jwt.claim.sub',reviewer::text,true);
  perform public.review_wallet_loan_application(application,'approved',null,null);
  select id into strict offer from private.wallet_loan_simulation_offers where application_id=application;
  if exists(select 1 from public.wallet_loans where application_id=application)
     or exists(select 1 from public.wallet_ledger_entries where user_id=borrower and entry_type='loan_disbursement')
     then raise exception 'Approval created spendable loan'; end if;
  perform set_config('request.jwt.claim.sub',other_user::text,true);
  if public.customer_list_wallet_loan_simulation_offers()<>'[]'::jsonb then raise exception 'Cross-account listing'; end if;
  begin
    perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
    raise exception 'Cross-account acceptance' using errcode='P1234';
  exception when raise_exception then
    if sqlerrm<>'Offer not found' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',borrower::text,true);
  update private.wallet_loan_simulation_offers set expires_at=now()-interval '1 minute' where id=offer;
  begin
    perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
    raise exception 'Expired acceptance' using errcode='P1234';
  exception when raise_exception then
    if sqlerrm<>'Offer is closed or expired' then raise; end if;
  end;
  update private.wallet_loan_simulation_offers set expires_at=now()+interval '1 minute' where id=offer;
  accepted:=public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
  if accepted is null or accepted is distinct from public.customer_decide_wallet_loan_simulation_offer(offer,'accepted') then
    raise exception 'Acceptance retry not repeatable';
  end if;
  begin
    insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description)
    values(borrower,'loan_disbursement','credit',100,'Synthetic guard test');
    raise exception 'Wallet credit was allowed' using errcode='P1234';
  exception when raise_exception then
    if sqlerrm<>'Wallet loan disbursements are disabled during development' then raise; end if;
  end;
end $test$;
rollback;
