-- Run in LEOGO staging after applying both wallet simulation migrations.
begin;
do $$ declare admin_id uuid; c uuid; app uuid; offer uuid; token uuid:=gen_random_uuid(); started timestamptz; begin
select user_id into strict admin_id from public.admin_users where role='super_admin' and status='active' limit 1;
select id into strict c from auth.users where email='leogo-qa-customer-a-1209@example.invalid';
perform set_config('request.jwt.claim.sub',admin_id::text,true);
perform public.admin_save_loan_simulation_terms('master','test-1','Synthetic master terms for QA',true);
perform public.admin_save_loan_simulation_terms('savings_history','test-1','Synthetic savings terms for QA',true);
insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,estate)
values(c,'Synthetic QA Borrower','+254179248369','Siaya','Alego Usonga','Synthetic QA')
on conflict(user_id) do update set county='Siaya',county_code=null;
insert into public.financial_county_availability(county_code,service,is_enabled)
select code,'savings_loan',true from public.kenya_counties where name='Siaya'
on conflict(county_code,service) do update set is_enabled=true;
insert into public.wallet_loan_applications(user_id,requested_amount_kes,purpose,consent_accepted) values(c,100,'Synthetic simulation regression',true) returning id into app;
insert into private.wallet_loan_simulation_offers(application_id,user_id,snapshot,expires_at)
values(app,c,'{"loan_type":"savings_history","principal_kes":100,"total_due_kes":105}'::jsonb,now()+interval '1 hour') returning id into offer;
begin
perform public.admin_start_wallet_loan_simulation(offer);
raise exception 'Unexpected start';
exception when raise_exception then if sqlerrm<>'An accepted simulation offer is required' then raise; end if;
end;
perform set_config('request.jwt.claim.sub',c::text,true);
perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
perform set_config('request.jwt.claim.sub',admin_id::text,true);
perform public.admin_save_loan_simulation_terms('master','test-2','New synthetic master terms for QA',true);
if (select snapshot#>>'{master_terms,version}' from private.wallet_loan_simulation_offers where id=offer)<>'test-1' then raise exception 'Snapshot changed'; end if;
started:=public.admin_start_wallet_loan_simulation(offer);
if started is distinct from public.admin_start_wallet_loan_simulation(offer) then raise exception 'Duplicate start'; end if;
perform set_config('request.jwt.claim.sub',c::text,true);
if public.customer_record_wallet_loan_simulation_repayment(offer,token,105)<>0 or public.customer_record_wallet_loan_simulation_repayment(offer,token,105)<>0 then
raise exception 'Settlement or retry failed';
end if;
end $$;
rollback;
