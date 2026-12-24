begin;
do $test$
declare reviewer uuid; borrower uuid:=gen_random_uuid(); app uuid; offer uuid; m uuid; p uuid; folder text; result jsonb; started timestamptz; due numeric; v_before numeric;
begin
 select user_id into strict reviewer from public.admin_users where role='super_admin' and status='active' limit 1;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 perform public.admin_set_loan_launch_control('testing');
 insert into auth.users(id,email,aud,role) values(borrower,'qa-test-loan-'||borrower||'@example.invalid','authenticated','authenticated');
 insert into private.loan_simulation_staging_testers(user_id) values(borrower);
 insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate) values(borrower,'Synthetic Test Loan','+254100025034','Siaya','Alego Usonga','QA');
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform private.ensure_wallet_account(borrower);
 update public.wallet_accounts set account_status='active' where user_id=borrower;
 update public.wallet_loan_settings set applications_enabled=true,minimum_total_saved_kes=0,minimum_saving_days=0,max_loan_amount_kes=1000,loan_to_savings_ratio=1 where id=1;
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description) values(borrower,'normal_saving','credit',100,'Synthetic test savings');
 select sum(amount_kes) into v_before from public.wallet_ledger_entries where user_id=borrower;
 m:=private.loan_latest_term('master');p:=private.loan_latest_term('savings_history');
 folder:=borrower::text||'/qa/';
 insert into storage.objects(bucket_id,name,owner_id) select 'loan-private-documents',folder||x,borrower::text from unnest(array['front','back','photo']) x;
 result:=public.submit_wallet_loan_application_v3(jsonb_build_object('loan_type','savings_history','requested_amount_kes',100,'purpose','Synthetic test request','requested_term_days',30,'consent_accepted',true,'application_agreement_accepted',true,'application_agreement_version','1.0-application-preview','applicant_agreement_name','Synthetic Test Loan','identity_type','national_id','identity_number','QA12345','identity_front_path',folder||'front','identity_back_path',folder||'back','applicant_passport_photo_path',folder||'photo','application_master_terms_id',m,'application_product_terms_id',p));
 app:=(result->>'application_id')::uuid;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 perform public.review_wallet_loan_application(app,'approved','Synthetic review',reviewer);
 select id,(snapshot->>'total_due_kes')::numeric into strict offer,due from private.wallet_loan_simulation_offers where application_id=app;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 perform public.admin_set_loan_launch_control('closed');
 begin perform public.admin_start_wallet_loan_simulation(offer);raise exception 'Closed mode test disbursement allowed';exception when others then if SQLERRM not like '%currently not available%' then raise;end if;end;
 perform public.admin_set_loan_launch_control('testing');
 started:=public.admin_start_wallet_loan_simulation(offer);
 if public.admin_start_wallet_loan_simulation(offer) is distinct from started then raise exception 'Test retry changed start';end if;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform public.customer_record_wallet_loan_simulation_repayment(offer,gen_random_uuid(),due);
 if exists(select 1 from private.wallet_loan_live_offers where application_id=app) or exists(select 1 from public.wallet_loans where application_id=app)
 or (select sum(amount_kes) from public.wallet_ledger_entries where user_id=borrower)<>v_before then raise exception 'Test loan contaminated real wallet';end if;
end $test$;
rollback;