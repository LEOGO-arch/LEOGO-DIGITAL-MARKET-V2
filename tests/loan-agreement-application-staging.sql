begin;
do $test$
declare borrower uuid:=gen_random_uuid(); station uuid; master_id uuid; product_id uuid; folder text; result jsonb; app uuid;
begin
 insert into auth.users(id,email,aud,role) values(borrower,'agreement-asset-'||borrower||'@example.invalid','authenticated','authenticated');
 insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate) values(borrower,'Synthetic Agreement Test','+254100025031','Siaya','Alego Usonga','QA');
 insert into public.pickup_stations(station_name,county,sub_county,town,address_line,is_active) values('Synthetic agreement station','Siaya','Alego Usonga','Siaya','QA',true) returning id into station;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform private.ensure_wallet_account(borrower);
 update public.wallet_accounts set account_status='active' where user_id=borrower;
 update public.wallet_loan_settings set asset_applications_enabled=true,asset_max_loan_amount_kes=greatest(asset_max_loan_amount_kes,100) where id=1;
 select id into strict master_id from private.loan_simulation_terms where product='master' and published_at is not null order by published_at desc,id desc limit 1;
 select id into strict product_id from private.loan_simulation_terms where product='asset_secured' and published_at is not null order by published_at desc,id desc limit 1;
 folder:=borrower::text||'/qa/';
 insert into storage.objects(bucket_id,name,owner_id) select 'loan-private-documents',folder||x,borrower::text from unnest(array['front','back','photo','proof']) x;
 insert into storage.objects(bucket_id,name,owner_id) select 'loan-asset-media',folder||x,borrower::text from unnest(array['asset1','asset2','asset3','asset4']) x;
 result:=public.submit_wallet_loan_application_v3(jsonb_build_object('loan_type','asset_secured','requested_amount_kes',100,'purpose','Synthetic agreement test only','requested_term_days',30,'consent_accepted',true,'application_agreement_accepted',true,'application_agreement_version','1.0-application-preview','applicant_agreement_name','Synthetic Agreement Tester','identity_type','national_id','identity_number','QA12345','identity_front_path',folder||'front','identity_back_path',folder||'back','applicant_passport_photo_path',folder||'photo','asset_terms_accepted',true,'application_master_terms_id',master_id,'application_product_terms_id',product_id,'asset',jsonb_build_object('pickup_station_id',station,'asset_type','Test','asset_name','Synthetic item','asset_description','Synthetic asset test only','asset_photo_paths',jsonb_build_array(folder||'asset1',folder||'asset2',folder||'asset3',folder||'asset4'),'ownership_proof_type','receipt','ownership_proof_path',folder||'proof')));
 select id into strict app from public.wallet_loan_applications where user_id=borrower and application_master_terms_id=master_id and application_product_terms_id=product_id and application_agreement_accepted_at is not null;
 if app is null then raise exception 'Application acknowledgement missing';end if;
end $test$;
rollback;