-- Run against staging with the four loan simulation migrations. Fixtures roll back.
begin;
alter table private.wallet_loan_simulation_offers disable trigger limit_staging_loan_simulation_offer;
create trigger limit_production_loan_simulation_offer before insert on private.wallet_loan_simulation_offers for each row execute function private.limit_production_loan_simulation_offer();
do $test$
declare
 borrower uuid; admin_id uuid; station_login uuid; station_id uuid; application uuid;
 asset uuid; offer uuid; folder text; evidence text[]; cleared timestamptz;
begin
 borrower:=gen_random_uuid();
 insert into auth.users(id,email,aud,role) values(borrower,'asset-public-'||borrower||'@example.invalid','authenticated','authenticated');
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
   identity_type,identity_number,identity_front_path,identity_back_path,applicant_passport_photo_path,application_agreement_version,application_agreement_accepted_at,applicant_agreement_name)
 values(borrower,100,'Synthetic asset custody regression',true,'asset_secured',true,30,200,2,1,2,0,50,
   'national_id','QA00000001','qa-front','qa-back','qa-photo','1.0-application-preview',now(),'Synthetic Asset Tester') returning id into application;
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
 update public.wallet_loan_settings set asset_applications_enabled=false where id=1;
 begin
   perform public.review_wallet_loan_application(application,'approved',null,null);
   raise exception 'unexpected approval';
 exception when others then
   if SQLERRM not like '%Loan service currently not available%' then raise;end if;
 end;
 update public.wallet_loan_settings set asset_applications_enabled=true where id=1;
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



rollback;