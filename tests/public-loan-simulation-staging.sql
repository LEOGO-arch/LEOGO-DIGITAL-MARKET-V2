-- Test the production public test-offer gate on staging, with all changes rolled back.
begin;
alter table private.wallet_loan_simulation_offers disable trigger limit_staging_loan_simulation_offer;
create trigger limit_production_loan_simulation_offer before insert on private.wallet_loan_simulation_offers
 for each row execute function private.limit_production_loan_simulation_offer();
do $test$
declare borrower uuid:=gen_random_uuid(); stranger uuid:=gen_random_uuid(); reviewer uuid;
 app uuid; offer uuid; total numeric; balance numeric; event1 uuid:=gen_random_uuid(); started timestamptz;
begin
 select user_id into strict reviewer from public.admin_users where role='super_admin' and status='active' limit 1;
 insert into auth.users(id,email,aud,role) values
 (borrower,'public-test-'||borrower||'@example.invalid','authenticated','authenticated'),
 (stranger,'public-test-'||stranger||'@example.invalid','authenticated','authenticated');
 if exists(select 1 from private.loan_simulation_staging_testers where user_id=borrower) then raise exception 'Fixture must be an ordinary customer';end if;
 insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate)
 values(borrower,'Synthetic Public Test Customer','+254100020030','Siaya','Alego Usonga','QA');
 insert into public.wallet_loan_applications(user_id,loan_type,requested_amount_kes,purpose,consent_accepted,requested_term_days,
 eligibility_snapshot_eligible,max_eligible_amount_kes,interest_percent_snapshot,processing_fee_percent_snapshot,grace_days_snapshot,overdue_penalty_percent_snapshot,
 identity_type,identity_number,identity_front_path,identity_back_path,applicant_passport_photo_path,
 application_agreement_version,application_agreement_accepted_at,applicant_agreement_name)
 values(borrower,'savings_history',100,'Synthetic approval test',true,30,true,200,2,1,2,0,
 'national_id','SYNTHETIC-QA','qa-front','qa-back','qa-photo','1.0-application-preview',now(),'Synthetic Public Tester') returning id into app;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 update public.wallet_loan_settings set applications_enabled=false where id=1;
 begin perform public.review_wallet_loan_application(app,'approved',null,null);raise exception 'unexpected approval';exception when others then if SQLERRM not like '%Loan service currently not available%' then raise;end if;end;
 update public.wallet_loan_settings set applications_enabled=true where id=1;
 update public.wallet_loan_applications set application_agreement_accepted_at=null where id=app;
 begin perform public.review_wallet_loan_application(app,'approved',null,null);raise exception 'unexpected approval';exception when others then if SQLERRM not like '%valid acknowledged test loan application%' then raise;end if;end;
 update public.wallet_loan_applications set application_agreement_accepted_at=now() where id=app;
 perform public.review_wallet_loan_application(app,'approved',null,null);
 select id,(snapshot->>'total_due_kes')::numeric into strict offer,total from private.wallet_loan_simulation_offers where application_id=app;
 perform set_config('request.jwt.claim.sub',stranger::text,true);
 begin perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');raise exception 'unexpected acceptance';exception when others then if SQLERRM not like '%Offer not found%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 started:=public.admin_start_wallet_loan_simulation(offer);
 if started is null or started is distinct from public.admin_start_wallet_loan_simulation(offer) then raise exception 'duplicate disbursement';end if;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 balance:=public.customer_record_wallet_loan_simulation_repayment(offer,event1,10);
 if balance<>total-10 or public.customer_record_wallet_loan_simulation_repayment(offer,event1,10)<>balance then raise exception 'partial repayment incorrect';end if;
 if public.customer_record_wallet_loan_simulation_repayment(offer,gen_random_uuid(),balance)<>0 then raise exception 'test loan not settled';end if;
 if exists(select 1 from public.wallet_loans where application_id=app) or exists(select 1 from public.wallet_ledger_entries where user_id=borrower and entry_type='loan_disbursement') then raise exception 'test credited normal wallet';end if;
end $test$;
rollback;