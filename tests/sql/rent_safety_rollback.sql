-- Run ONLY against the isolated staging database. Every fixture rolls back.
begin;
insert into auth.users(id,email,created_at) values ('99000000-0000-4000-8000-000000000001','rentqa-admin@example.invalid',now()-interval '2 years'),('99000000-0000-4000-8000-000000000002','rentqa-borrower@example.invalid',now()-interval '2 years'),('99000000-0000-4000-8000-000000000003','rentqa-outsider@example.invalid',now());
insert into public.admin_users(user_id,display_name,role,status) values('99000000-0000-4000-8000-000000000001','Synthetic rent reviewer','super_admin','active');
insert into public.payment_accounts(id,display_name,account_type,till_number,status,created_by,updated_by) values('99000000-0000-4000-8000-000000000004','Synthetic test-only rent account','mpesa_till','99999999','active','99000000-0000-4000-8000-000000000001','99000000-0000-4000-8000-000000000001');
create temporary table rent_qa_results(step text, passed boolean);
grant all on rent_qa_results to authenticated;
create temporary table rent_qa_params as select c.code county,s.code subcounty,(select code from public.rent_house_types where is_active limit 1) house from public.kenya_counties c join public.kenya_subcounties s on s.county_code=c.code where c.is_active and s.is_active limit 1;
grant select on rent_qa_params to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
do $$begin
 begin perform public.admin_set_rent_collection(true,'99000000-0000-4000-8000-000000000004','SYNTHETIC QA ONLY'); raise exception 'UNEXPECTED'; exception when others then if sqlerrm='UNEXPECTED' then raise;end if; end;
 insert into rent_qa_results values('non-admin cannot enable collection',true);
 begin insert into public.rent_installment_applications(id,customer_id,full_name,identity_number,house_type,monthly_rent,deposit_amount,payment_frequency,county,sub_county,estate,preferred_installment_cadence,preferred_minimum_installment) select '99000000-0000-4000-8000-000000000005',auth.uid(),'QA Applicant','TEST1234',house,3000,0,'monthly',county,subcounty,'QA Estate','weekly',750 from rent_qa_params;raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('disabled county blocks new applications',true);
end $$;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.admin_set_rent_county((select county from rent_qa_params),true);
select public.admin_set_rent_collection(true,'99000000-0000-4000-8000-000000000004','SYNTHETIC QA ONLY');
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
insert into public.rent_installment_applications(id,customer_id,full_name,identity_number,house_type,monthly_rent,deposit_amount,payment_frequency,county,sub_county,estate,preferred_installment_cadence,preferred_minimum_installment) select '99000000-0000-4000-8000-000000000005',auth.uid(),'QA Applicant','TEST1234',house,3000,0,'monthly',county,subcounty,'QA Estate','weekly',750 from rent_qa_params;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.rent_admin_action('99000000-0000-4000-8000-000000000005','review');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('incomplete photo cannot enter review',true);
 begin update public.rent_installment_applications set status='active',approved_at=now(),approved_by=auth.uid(),landlord_verified_at=now() where id='99000000-0000-4000-8000-000000000005';raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('direct admin activation denied',true);
 begin perform public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_landlord','{"account":"QA LANDLORD 0001","landlord_name":"QA Landlord","identity_verified":true}');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('missing photo blocks landlord and applicant verification',true);
end $$;
reset role;
-- Stage-only simulated storage metadata, not a real uploaded identity.
insert into storage.objects(bucket_id,name) values('rent-applicant-private','99000000-0000-4000-8000-000000000002/99000000-0000-4000-8000-000000000005.jpg');
set local role authenticated;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
update public.rent_installment_applications set portrait_path='99000000-0000-4000-8000-000000000002/99000000-0000-4000-8000-000000000005.jpg' where id='99000000-0000-4000-8000-000000000005';
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','review');
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_landlord','{"account":"QA LANDLORD 0001","landlord_name":"QA Landlord","identity_verified":true}');
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','approve',jsonb_build_object('starts_on',current_date));
do $$begin
 begin perform public.rent_admin_action('99000000-0000-4000-8000-000000000005','activate');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('activation requires accepted exact terms',true);
end $$;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000003',true);
do $$begin
 if exists(select 1 from public.rent_installment_applications where id='99000000-0000-4000-8000-000000000005') then raise exception 'Outsider has access';end if;
 begin perform public.rent_accept_terms('99000000-0000-4000-8000-000000000005');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('outsider cannot view or accept application',true);
end $$;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
select public.rent_accept_terms('99000000-0000-4000-8000-000000000005');
select public.rent_accept_terms('99000000-0000-4000-8000-000000000005');
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','activate');
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
do $$begin
 if public.rent_customer_payment_destination('99000000-0000-4000-8000-000000000005')->>'destination'<>'M-Pesa Till 99999999' then raise exception 'Wrong destination';end if;
 begin insert into public.rent_payment_claims(application_id,schedule_id,customer_id,provider,transaction_reference,amount,paid_on,receiving_destination) select application_id,id,auth.uid(),'M-Pesa Till','QARENT0001',100,current_date+1,'M-Pesa Till 99999999' from public.rent_payment_schedule where application_id='99000000-0000-4000-8000-000000000005' and sequence_no=1;raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('future-dated receipt blocked',true);
end $$;
insert into public.rent_payment_claims(id,application_id,schedule_id,customer_id,provider,transaction_reference,amount,paid_on,receiving_destination) select '99000000-0000-4000-8000-000000000006',application_id,id,auth.uid(),'arbitrary provider',' qarent0001 ',100,current_date,'M-Pesa Till 99999999' from public.rent_payment_schedule where application_id='99000000-0000-4000-8000-000000000005' and sequence_no=1;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_payment','{"claim_id":"99000000-0000-4000-8000-000000000006"}');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('bare payment claim verification blocked',true);
end $$;
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_payment',jsonb_build_object('claim_id','99000000-0000-4000-8000-000000000006','official_reference','QARENT0001','received_amount',100,'official_paid_on',current_date,'received_destination','M-Pesa Till 99999999','confirmed_external',true));
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
do $$begin
 begin insert into public.rent_payment_claims(application_id,schedule_id,customer_id,provider,transaction_reference,amount,paid_on,receiving_destination) select application_id,id,auth.uid(),'OTHER','qa rent0001',100,current_date,'M-Pesa Till 99999999' from public.rent_payment_schedule where application_id='99000000-0000-4000-8000-000000000005' and sequence_no=2;raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('normalized duplicate receipt blocked',true);
end $$;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.rent_admin_action('99000000-0000-4000-8000-000000000005','settle',jsonb_build_object('amount',100,'external_reference','QAPAYOUT01','settled_on',current_date,'confirmed_destination','WRONG ACCOUNT','confirmed_external',true));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('wrong landlord destination blocked',true);
 begin perform public.rent_admin_action('99000000-0000-4000-8000-000000000005','settle',jsonb_build_object('amount',101,'external_reference','QAPAYOUT01','settled_on',current_date,'confirmed_destination','QA LANDLORD 0001','confirmed_external',true));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('payout exceeds verified receipts blocked',true);
end $$;
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','settle',jsonb_build_object('amount',100,'external_reference','QAPAYOUT01','settled_on',current_date,'confirmed_destination','QA LANDLORD 0001','confirmed_external',true));
reset role;
do $$begin
 if (select sum(amount) from public.rent_landlord_settlements where application_id='99000000-0000-4000-8000-000000000005')<>100 then raise exception 'Settlement mismatch';end if;
 if not exists(select 1 from private.payment_verification_evidence where payment_kind='rent_installment' and payment_record_id='99000000-0000-4000-8000-000000000006') then raise exception 'Evidence missing';end if;
 begin perform private.check_rent_advance_simulation('99000000-0000-4000-8000-000000000005',200,'Synthetic eligibility check');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into rent_qa_results values('partial history is ineligible for advance',true),('verified receipt and exact payout recorded in isolated rollback',true);
end $$;
-- Simulate historical dates in the rollback-only fixture, then test a landlord-neutral amendment.
update public.rent_payment_schedule set due_on=due_on-interval '2 months' where application_id='99000000-0000-4000-8000-000000000005';
update public.rent_payment_claims set paid_on=paid_on-interval '2 months' where application_id='99000000-0000-4000-8000-000000000005';
update public.rent_installment_applications set plan_starts_on=(current_date-interval '2 months')::date where id='99000000-0000-4000-8000-000000000005';
update public.rent_installment_applications set approved_terms_snapshot=private.rent_terms_snapshot(id),accepted_terms_snapshot=private.rent_terms_snapshot(id) where id='99000000-0000-4000-8000-000000000005';
set local role authenticated;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
insert into public.rent_change_requests(id,application_id,customer_id,proposed_estate,reason) values('99000000-0000-4000-8000-000000000007','99000000-0000-4000-8000-000000000005',auth.uid(),'QA Updated Estate','Synthetic address correction');
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','apply_change','{"request_id":"99000000-0000-4000-8000-000000000007"}');
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_landlord','{"account":"QA LANDLORD 0001","landlord_name":"QA Landlord","identity_verified":true}');
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','approve',jsonb_build_object('starts_on',(current_date-interval '2 months')::date));
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
select public.rent_accept_terms('99000000-0000-4000-8000-000000000005');
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','activate');
reset role;
do $$begin
 if (select count(*) from public.rent_payment_schedule where application_id='99000000-0000-4000-8000-000000000005')<>12 or (select sum(amount) from public.rent_payment_claims where application_id='99000000-0000-4000-8000-000000000005' and status='verified')<>100 then raise exception 'Existing history lost';end if;
 insert into rent_qa_results values('historical amendment reapproved without altering schedule or receipts',true);
end $$;
-- Complete the two matured rent periods via synthetic receipt fixtures.
set local role authenticated;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
insert into public.rent_payment_claims(id,application_id,schedule_id,customer_id,provider,transaction_reference,amount,paid_on,receiving_destination) select '99000000-0000-4000-8000-000000000008',application_id,id,auth.uid(),'M-Pesa Till','QARENT0002',2900,due_on,'M-Pesa Till 99999999' from public.rent_payment_schedule where application_id='99000000-0000-4000-8000-000000000005' and sequence_no=1;
insert into public.rent_payment_claims(id,application_id,schedule_id,customer_id,provider,transaction_reference,amount,paid_on,receiving_destination) select '99000000-0000-4000-8000-000000000009',application_id,id,auth.uid(),'M-Pesa Till','QARENT0003',3000,due_on,'M-Pesa Till 99999999' from public.rent_payment_schedule where application_id='99000000-0000-4000-8000-000000000005' and sequence_no=2;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_payment',jsonb_build_object('claim_id','99000000-0000-4000-8000-000000000008','official_reference','QARENT0002','received_amount',2900,'official_paid_on',(select paid_on from public.rent_payment_claims where id='99000000-0000-4000-8000-000000000008'),'received_destination','M-Pesa Till 99999999','confirmed_external',true));
select public.rent_admin_action('99000000-0000-4000-8000-000000000005','verify_payment',jsonb_build_object('claim_id','99000000-0000-4000-8000-000000000009','official_reference','QARENT0003','received_amount',3000,'official_paid_on',(select paid_on from public.rent_payment_claims where id='99000000-0000-4000-8000-000000000009'),'received_destination','M-Pesa Till 99999999','confirmed_external',true));
reset role;
do $$begin
 perform private.check_rent_advance_simulation('99000000-0000-4000-8000-000000000005',200,'Synthetic eligibility check');
 insert into rent_qa_results values('two matured fully paid periods qualify for separate staging advance',true);
end $$;
insert into private.loan_simulation_staging_testers(user_id) values('99000000-0000-4000-8000-000000000002');
create temporary table rent_qa_offer(id uuid);
grant all on rent_qa_offer to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
insert into rent_qa_offer select public.request_rent_advance_simulation('99000000-0000-4000-8000-000000000005',1000,90);
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.review_rent_advance_simulation_request((select id from rent_qa_offer),true,'Synthetic eligibility verified with two fully paid matured periods');
reset role;
delete from rent_qa_offer;
insert into rent_qa_offer select id from private.wallet_loan_simulation_offers where rent_application_id='99000000-0000-4000-8000-000000000005';
set local role authenticated;
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
select public.customer_decide_wallet_loan_simulation_offer((select id from rent_qa_offer),'accepted');
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000001',true);
select public.admin_start_wallet_loan_simulation((select id from rent_qa_offer));
select set_config('request.jwt.claim.sub','99000000-0000-4000-8000-000000000002',true);
select public.customer_record_wallet_loan_simulation_repayment((select id from rent_qa_offer),'99000000-0000-4000-8000-000000000010',400);
select public.customer_record_wallet_loan_simulation_repayment((select id from rent_qa_offer),'99000000-0000-4000-8000-000000000010',400);
select public.customer_record_wallet_loan_simulation_repayment((select id from rent_qa_offer),'99000000-0000-4000-8000-000000000011',600);
reset role;
do $$begin
 if (select coalesce(sum(amount_kes),0) from private.wallet_loan_simulation_events where offer_id=(select id from rent_qa_offer) and kind='repayment')<>1000 then raise exception 'Simulation repayment mismatch';end if;
 insert into rent_qa_results values('staging offer accepted, started and repaid without duplicate event or actual wallet credit',true);
end $$;
select * from rent_qa_results;
rollback;