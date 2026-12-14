-- Run against staging with the four loan simulation migrations. Fixtures roll back.
begin;
do $test$
declare
 borrower uuid; admin_id uuid; station_login uuid; station_id uuid; application uuid;
 asset uuid; offer uuid; folder text; evidence text[]; cleared timestamptz;
begin
 select id into strict borrower from auth.users where email='leogo-qa-customer-a-1209@example.invalid';
 select user_id into strict admin_id from public.admin_users where role='super_admin' and status='active' limit 1;
 station_login:=gen_random_uuid();
 insert into auth.users(id,email,aud,role) values(station_login,'asset-station-qa@example.invalid','authenticated','authenticated');
 insert into public.pickup_stations(station_name,county,sub_county,town,address_line,is_active)
 values('Synthetic asset QA station','Siaya','Alego Usonga','Siaya','Synthetic staging address',true) returning id into station_id;
 insert into public.pickup_station_partner_accounts(user_id,pickup_station_id,status) values(station_login,station_id,'active');
 insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate)
 values(borrower,'Synthetic QA Borrower','+254179248369','Siaya','Alego Usonga','Synthetic QA')
 on conflict(user_id) do update set county='Siaya',county_code=null;
 insert into public.financial_county_availability(county_code,service,is_enabled)
 select code,'asset_loan',true from public.kenya_counties where name='Siaya'
 on conflict(county_code,service) do update set is_enabled=true;
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 perform public.admin_save_loan_simulation_terms('master','custody-qa','Synthetic master terms for custody QA',true);
 perform public.admin_save_loan_simulation_terms('asset_secured','custody-qa','Synthetic asset terms for custody QA',true);
 insert into public.wallet_loan_applications(user_id,requested_amount_kes,purpose,consent_accepted,loan_type,
   asset_terms_accepted,requested_term_days,max_eligible_amount_kes,interest_percent_snapshot,processing_fee_percent_snapshot,
   grace_days_snapshot,overdue_penalty_percent_snapshot,asset_ltv_percent_snapshot,
   identity_type,identity_number,identity_front_path,identity_back_path,applicant_passport_photo_path)
 values(borrower,100,'Synthetic asset custody regression',true,'asset_secured',true,30,200,2,1,2,0,50,
   'national_id','QA00000001','qa-front','qa-back','qa-photo') returning id into application;
 insert into public.wallet_loan_asset_collateral(application_id,user_id,pickup_station_id,asset_type,asset_name,asset_description,
   asset_photo_paths,ownership_proof_type,ownership_proof_path)
 values(application,borrower,station_id,'electronics','Synthetic test asset','Synthetic evidence only',
   array['qa-one','qa-two','qa-three','qa-four'],'receipt','qa-receipt') returning id into asset;
 begin
   perform public.review_wallet_loan_application(application,'approved',null,null);
   raise exception 'Approval unexpectedly bypassed custody' using errcode='P1234';
 exception when raise_exception then
   if sqlerrm<>'Pickup Station inspection and secure storage must be completed before approving an Asset Loan' then raise; end if;
 end;
 folder:=station_login::text||'/sim-custody-'||gen_random_uuid()::text;
 evidence:=array[folder||'/first.png',folder||'/second.png'];
 insert into storage.objects(bucket_id,name,owner_id) select 'loan-asset-media',x,station_login::text from unnest(evidence) x;
 perform set_config('request.jwt.claim.sub',station_login::text,true);
 perform public.pickup_partner_receive_loan_asset(asset,evidence,'Synthetic receipt');
 perform public.pickup_partner_inspect_loan_asset(asset,500,'good','Synthetic inspection',evidence);
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 perform public.review_wallet_loan_application(application,'approved',null,null);
 select id into strict offer from private.wallet_loan_simulation_offers where application_id=application;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 perform public.admin_start_wallet_loan_simulation(offer);
 begin
   perform public.admin_authorize_simulated_loan_asset_clearance(offer);
   raise exception 'Unpaid clearance unexpectedly granted' using errcode='P1234';
 exception when raise_exception then
   if sqlerrm<>'Settle the full simulation balance before clearance' then raise; end if;
 end;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 if public.customer_record_wallet_loan_simulation_repayment(offer,gen_random_uuid(),103)<>0 then
   raise exception 'Simulated Asset Loan did not settle';
 end if;
 perform set_config('request.jwt.claim.sub',admin_id::text,true);
 cleared:=public.admin_authorize_simulated_loan_asset_clearance(offer);
 if cleared is null or cleared is distinct from public.admin_authorize_simulated_loan_asset_clearance(offer) then
   raise exception 'Simulated clearance not recorded idempotently';
 end if;
 if not exists(select 1 from public.wallet_loan_asset_collateral where id=asset and custody_status='stored' and release_authorized_at is null)
    or exists(select 1 from public.wallet_loans where application_id=application) then
   raise exception 'Simulation affected real custody or lending';
 end if;
end $test$;


do $rent$
declare c uuid; a uuid; app uuid; offer uuid; request_id uuid; s1 uuid; s2 uuid; other_customer uuid;
begin
 select id into strict c from auth.users where email='leogo-qa-customer-a-1209@example.invalid';
 select user_id into strict a from public.admin_users where role='super_admin' and status='active' limit 1;
 insert into public.financial_county_availability(county_code,service,is_enabled)
 select code,'rent_pole_pole',true from public.kenya_counties where name='Siaya'
 on conflict(county_code,service) do update set is_enabled=true;
 insert into public.rent_installment_applications(customer_id,full_name,identity_number,house_type,monthly_rent,payment_frequency,
 county,sub_county,estate,status,landlord_name,landlord_verified_at,verified_account_snapshot,customer_accepted_at,approved_at,approved_by,plan_starts_on)
 values(c,'Synthetic Rent QA','QA-ADVANCE-TEST','single_room',3000,'monthly','Siaya','Alego Usonga','Test Estate','active',
 'Synthetic Landlord',now(),'{"account":"synthetic-only"}'::jsonb,now(),now(),a,current_date) returning id into app;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform public.admin_save_loan_simulation_terms('rent_advance','rent-qa','Synthetic Rent Advance terms for validation',true);
 begin
  perform public.rent_admin_issue_advance_simulation_offer(app,500,'Synthetic eligibility assessment',30);
  raise exception 'Young account accepted' using errcode='P1234';
 exception when raise_exception then
  if sqlerrm<>'Customer must have been a LEOGO member for at least one year' then raise; end if;
 end;
 update auth.users set created_at=now()-interval '13 months' where id=c;
 insert into public.rent_payment_schedule(application_id,sequence_no,category,due_on,amount) values(app,1,'rent',current_date-60,3000) returning id into s1;
 insert into public.rent_payment_schedule(application_id,sequence_no,category,due_on,amount) values(app,2,'rent',current_date-30,3000) returning id into s2;
 insert into public.rent_payment_claims(application_id,schedule_id,customer_id,provider,transaction_reference,amount,paid_on,status)
 values(app,s1,c,'Synthetic QA','QA-ADVANCE-1',3000,current_date-60,'verified'),(app,s2,c,'Synthetic QA','QA-ADVANCE-2',3000,current_date-30,'verified');
 select id into strict other_customer from auth.users where email='leogo-qa-customer-b-1209@example.invalid';
 perform set_config('request.jwt.claim.sub',c::text,true);
 begin
   perform public.request_rent_advance_simulation(app,500,30);
   raise exception 'Request unexpectedly accepted without photograph' using errcode='P1234';
 exception when raise_exception then
   if sqlerrm<>'Upload a passport-style photograph on the rent plan before applying for Rent Advance' then raise; end if;
 end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 update public.rent_installment_applications set portrait_path=c::text||'/'||app::text||'.png' where id=app;
 insert into storage.objects(bucket_id,name,owner_id)
 values('rent-applicant-private',c::text||'/'||app::text||'.png',c::text);
 perform set_config('request.jwt.claim.sub',c::text,true);
 request_id:=public.request_rent_advance_simulation(app,500,30);
 if request_id is distinct from public.request_rent_advance_simulation(app,500,30) then
   raise exception 'Rent Advance request was not idempotent';
 end if;
 perform set_config('request.jwt.claim.sub',other_customer::text,true);
 if public.rent_advance_simulation_request_state(false)->'requests'<>'[]'::jsonb then
   raise exception 'Rent Advance queue exposed another customer request';
 end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 if jsonb_array_length(public.rent_advance_simulation_request_state(true)->'requests')<>1 then
   raise exception 'Pending request missing from Super Admin queue';
 end if;
 perform public.review_rent_advance_simulation_request(request_id,false,'Synthetic QA rejection reason');
 perform set_config('request.jwt.claim.sub',c::text,true);
 request_id:=public.request_rent_advance_simulation(app,500,30);
 perform set_config('request.jwt.claim.sub',a::text,true);
 offer:=public.review_rent_advance_simulation_request(request_id,true,'Synthetic eligibility assessment');
 perform set_config('request.jwt.claim.sub',c::text,true);
 perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform public.admin_start_wallet_loan_simulation(offer);
 perform set_config('request.jwt.claim.sub',c::text,true);
 if public.customer_record_wallet_loan_simulation_repayment(offer,gen_random_uuid(),500)<>0 then raise exception 'Rent simulation did not clear'; end if;
end $rent$;
rollback;
