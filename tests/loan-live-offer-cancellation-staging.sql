begin;
do $test$
declare
 reviewer uuid; borrower uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid(); station uuid; pay uuid;
 master_id uuid; savings_id uuid; asset_id uuid; collateral uuid; folder text; app uuid; offer uuid; loan uuid; funding uuid; result jsonb; principal numeric; v_total numeric;
 payload jsonb; ref text:='SYNTHETIC-QA-'||gen_random_uuid()::text;
begin
 select user_id into strict reviewer from public.admin_users where role='super_admin' and status='active' limit 1;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 -- Closed mode is a private control and does not modify product price/rule settings.
 perform public.admin_set_loan_launch_control('closed');
 begin
  perform public.admin_set_loan_launch_control('live','QA Lender','QA Agreement','QA Review',true);
  raise exception 'Unexpected live activation';
 exception when others then if SQLERRM='Unexpected live activation' then raise;end if;end;
 insert into auth.users(id,email,aud,role) values
 (borrower,'synthetic-loan-'||borrower||'@example.invalid','authenticated','authenticated'),
 (outsider,'synthetic-isolation-'||outsider||'@example.invalid','authenticated','authenticated');
 insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate)
 values(borrower,'Synthetic Borrower','+254100025032','Siaya','Alego Usonga','QA'),(outsider,'Synthetic Outsider','+254100025033','Siaya','Alego Usonga','QA');
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 if public.get_loan_operating_state()->>'mode' <> 'closed' then raise exception 'Closed mode not visible';end if;
 if public.get_loan_operating_state() ? 'agreement_reference' then raise exception 'Private reference leaked';end if;
 begin perform public.admin_get_loan_launch_control(); raise exception 'Customer accessed Admin control';
 exception when others then if SQLERRM not like '%Super Admin%' then raise;end if;end;
 begin perform public.admin_record_loan_funding('QA Agreement',ref,100,true);raise exception 'Customer recorded funding';
 exception when others then if SQLERRM not like '%Super Admin%' then raise;end if;end;
 perform private.ensure_wallet_account(borrower);
 update public.wallet_accounts set account_status='active' where user_id=borrower;
 update public.wallet_loan_settings set applications_enabled=true,asset_applications_enabled=true,minimum_total_saved_kes=0,minimum_saving_days=0,max_loan_amount_kes=1000,loan_to_savings_ratio=1,asset_max_loan_amount_kes=1000 where id=1;
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description) values(borrower,'normal_saving','credit',100,'Synthetic savings fixture');
 begin insert into public.wallet_loan_applications(user_id,requested_amount_kes,purpose,consent_accepted) values(borrower,50,'Synthetic test request',true);
 raise exception 'Closed application accepted';exception when others then if SQLERRM not like '%Loan service currently not available%' then raise;end if;end;
 begin insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description) values(borrower,'loan_disbursement','credit',1,'Forbidden synthetic unbacked credit');raise exception 'Unbacked credit accepted';
 exception when others then if SQLERRM not like '%funded live offer%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 -- Stage-only fixtures, intentionally rolled back. Use dummy funding and payment records.
 insert into public.payment_accounts(display_name,account_type,paybill_number,account_number,business_name,status,created_by,updated_by)
 values('Synthetic repayment account','mpesa_paybill','000000','QA-NO-PAYMENT','Synthetic fixture','active',reviewer,reviewer) returning id into pay;
 insert into public.payment_account_assignments(function_code,account_id,assigned_by) values('loan_repayment',pay,reviewer)
 on conflict(function_code) do update set account_id=excluded.account_id;
 master_id:=public.admin_save_loan_simulation_terms('master','qa-live-'||substr(gen_random_uuid()::text,1,8),repeat('Synthetic staging validation agreement. ',8),true);
 savings_id:=public.admin_save_loan_simulation_terms('savings_history','qa-live-'||substr(gen_random_uuid()::text,1,8),repeat('Synthetic savings product validation. ',8),true);
 asset_id:=public.admin_save_loan_simulation_terms('asset_secured','qa-live-'||substr(gen_random_uuid()::text,1,8),repeat('Synthetic collateral product validation. ',8),true);
 begin perform public.admin_set_loan_launch_control('live','QA Lender','QA Agreement','QA Review',true);
 raise exception 'Unfunded activation accepted';exception when others then if SQLERRM not like '%No verified unallocated%' then raise;end if;end;
 funding:=public.admin_record_loan_funding('QA Agreement',ref,150,true);
 begin perform public.admin_record_loan_funding('QA Agreement',lower(ref),150,true);raise exception 'Duplicate funding accepted';exception when others then if SQLERRM not like '%already been recorded%' then raise;end if;end;
 perform public.admin_set_loan_launch_control('live','QA Lender','QA Agreement','QA Review',true);
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 if public.get_loan_operating_state()->>'savings_open'<>'true' then raise exception 'Funded service unavailable';end if;
 insert into public.pickup_stations(station_name,county,sub_county,town,address_line,is_active) values('Synthetic loan station','Siaya','Alego Usonga','Siaya','QA',true) returning id into station;
 folder:=borrower::text||'/qa/';
 insert into storage.objects(bucket_id,name,owner_id) select 'loan-private-documents',folder||x,borrower::text from unnest(array['front','back','photo','proof']) x;
 insert into storage.objects(bucket_id,name,owner_id) select 'loan-asset-media',folder||x,borrower::text from unnest(array['asset1','asset2','asset3','asset4']) x;
 payload:=jsonb_build_object('loan_type','asset_secured','requested_amount_kes',100,'purpose','Synthetic validation request','requested_term_days',30,
 'consent_accepted',true,'application_agreement_accepted',true,'application_agreement_version','1.0-application-preview','applicant_agreement_name','Synthetic Borrower','identity_type','national_id','identity_number','QA12345','identity_front_path',folder||'front','identity_back_path',folder||'back','applicant_passport_photo_path',folder||'photo','application_master_terms_id',master_id,'application_product_terms_id',asset_id,'asset_terms_accepted',true,'asset',jsonb_build_object('pickup_station_id',station,'asset_type','Synthetic item','asset_name','Synthetic item','asset_description','Synthetic asset condition','asset_photo_paths',jsonb_build_array(folder||'asset1',folder||'asset2',folder||'asset3',folder||'asset4'),'ownership_proof_type','receipt','ownership_proof_path',folder||'proof'));
 result:=public.submit_wallet_loan_application_v3(payload);
 app:=(result->>'application_id')::uuid;
 if not exists(select 1 from public.wallet_loan_applications where id=app and operating_mode='live') then raise exception 'Mode not fixed on application';end if;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 begin perform public.review_wallet_loan_application(app,'approved','Synthetic documented review',reviewer);raise exception 'Unstored asset approved';exception when others then if SQLERRM not like '%secure storage%' then raise;end if;end;
 select id into strict collateral from public.wallet_loan_asset_collateral where application_id=app;
 update public.wallet_loan_asset_collateral set custody_status='stored',inspection_value_kes=1000,condition_grade='good',stored_at=now(),station_received_at=now(),inspected_at=now(),received_photo_paths=array[folder||'fake-received'],inspection_photo_paths=array[folder||'fake-inspection1',folder||'fake-inspection2'] where id=collateral;
 perform public.review_wallet_loan_application(app,'approved','Synthetic documented review',reviewer);
 select id into strict offer from private.wallet_loan_live_offers where application_id=app;
 if exists(select 1 from public.wallet_loans where application_id=app) then raise exception 'Loan credited before acceptance';end if;
 begin perform public.admin_disburse_wallet_loan_live_offer(offer,true);raise exception 'Unaccepted disbursement';exception when others then if SQLERRM not like '%accepted live offer%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 if public.customer_list_wallet_loan_live_offers()<>'[]'::jsonb then raise exception 'Other borrower offer exposed';end if;
 begin perform public.customer_decide_wallet_loan_live_offer(offer,'accepted');raise exception 'Other borrower accepted';exception when others then if SQLERRM not like '%Open offer not found%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform public.customer_decide_wallet_loan_live_offer(offer,'accepted');
 begin perform public.admin_disburse_wallet_loan_live_offer(offer,true);raise exception 'Customer disbursed';exception when others then if SQLERRM not like '%Super Admin%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 perform public.admin_cancel_wallet_loan_live_offer(offer,'Synthetic cancellation before funding');
 if not exists(select 1 from private.wallet_loan_live_offers where id=offer and cancelled_at is not null and decision='accepted') then raise exception 'Acceptance history lost';end if;
 if not exists(select 1 from public.wallet_loan_asset_collateral where id=collateral and custody_status='return_required') then raise exception 'Cancelled asset not returnable';end if;
 begin perform public.admin_disburse_wallet_loan_live_offer(offer,true);raise exception 'Cancelled offer funded';exception when others then if SQLERRM not like '%accepted live offer%' then raise;end if;end;
 if exists(select 1 from public.wallet_loans where application_id=app) or (select allocated_kes from private.loan_funding_receipts where id=funding)<>0 then raise exception 'Cancellation changed funds';end if;
end $test$;
rollback;