begin;
do $test$
declare borrower uuid:=gen_random_uuid(); stranger uuid:=gen_random_uuid(); reviewer uuid; app uuid; offer uuid; started timestamptz; e1 uuid:=gen_random_uuid(); e2 uuid:=gen_random_uuid(); total numeric; balance numeric;
begin
 select user_id into strict reviewer from public.admin_users where role='super_admin' and status='active' limit 1;
 insert into auth.users(id,email,aud,role) values(borrower,'loan-pilot-'||borrower||'@example.invalid','authenticated','authenticated'),(stranger,'loan-pilot-'||stranger||'@example.invalid','authenticated','authenticated');
 insert into private.loan_simulation_staging_testers(user_id) values(borrower);
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 app:=public.create_staging_savings_loan_qa_application();
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 perform public.review_wallet_loan_application(app,'approved',null,null);
 select id,(snapshot->>'total_due_kes')::numeric into strict offer,total from private.wallet_loan_simulation_offers where application_id=app;
 begin perform public.admin_start_wallet_loan_simulation(offer); raise exception 'unexpected disbursement'; exception when others then if SQLERRM not like '%accepted simulation offer is required%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',stranger::text,true);
 begin perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted'); raise exception 'unexpected acceptance'; exception when others then if SQLERRM not like '%Offer not found%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 perform public.customer_decide_wallet_loan_simulation_offer(offer,'accepted');
 perform set_config('request.jwt.claim.sub',reviewer::text,true);
 started:=public.admin_start_wallet_loan_simulation(offer);
 if started is null or started is distinct from public.admin_start_wallet_loan_simulation(offer) then raise exception 'duplicate disbursement';end if;
 if (select count(*) from private.wallet_loan_simulation_events where offer_id=offer and kind='start')<>1 then raise exception 'wrong disbursement count';end if;
 perform set_config('request.jwt.claim.sub',borrower::text,true);
 balance:=public.customer_record_wallet_loan_simulation_repayment(offer,e1,10);
 if balance<>total-10 or public.customer_record_wallet_loan_simulation_repayment(offer,e1,10)<>balance then raise exception 'partial repayment wrong';end if;
 if public.customer_record_wallet_loan_simulation_repayment(offer,e2,balance)<>0 then raise exception 'full repayment did not settle';end if;
 if exists(select 1 from public.wallet_loans where application_id=app) or exists(select 1 from public.wallet_ledger_entries where user_id=borrower and entry_type='loan_disbursement') then raise exception 'test credited normal wallet';end if;
end $test$;
rollback;