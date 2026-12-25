-- Staging only. All synthetic wallet records roll back.
begin;
insert into public.wallet_settings(id,statement_fee_per_200_kes) values(1,10) on conflict(id) do update set statement_fee_per_200_kes=10;
insert into auth.users(id,email,created_at) values('97000000-0000-4000-8000-000000000001','stmtqa-owner@example.invalid',now()),('97000000-0000-4000-8000-000000000002','stmtqa-outsider@example.invalid',now());
insert into public.wallet_accounts(user_id,account_status) values('97000000-0000-4000-8000-000000000001','active'),('97000000-0000-4000-8000-000000000002','active');
insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description,created_at)
 values ('97000000-0000-4000-8000-000000000001','normal_saving','credit',1000,'QA opening savings','2026-12-01 09:00+03'),('97000000-0000-4000-8000-000000000001','shopping_reward','credit',50,'QA opening voucher','2026-12-01 10:00+03'),('97000000-0000-4000-8000-000000000001','challenge_saving','credit',100,'QA saving','2026-12-02 10:00+03'),('97000000-0000-4000-8000-000000000001','withdrawal','debit',200,'QA withdrawal','2026-12-02 11:00+03'),('97000000-0000-4000-8000-000000000001','purchase','debit',50,'QA purchase','2026-12-03 09:00+03'),('97000000-0000-4000-8000-000000000001','shopping_reward','credit',50,'QA property voucher','2026-12-03 10:00+03'),('97000000-0000-4000-8000-000000000001','reward_redemption','debit',20,'QA voucher use','2026-12-03 11:00+03'),('97000000-0000-4000-8000-000000000001','reward_redemption_restore','credit',10,'QA voucher restore','2026-12-03 12:00+03'),('97000000-0000-4000-8000-000000000001','statement_download_fee','debit',10,'QA historical fee','2026-12-04 10:00+03'),('97000000-0000-4000-8000-000000000002','normal_saving','credit',300,'QA other account','2026-12-02 09:00+03');
create temp table statement_qa_results(step text,passed boolean);
create temp table statement_qa_ids(kind text,id uuid,request_id uuid);
grant all on statement_qa_results,statement_qa_ids to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','97000000-0000-4000-8000-000000000001',true);
do $$declare q jsonb;begin
 q:=public.get_wallet_statement_quote_v3('2026-12-02','2026-12-04','voucher');
 if (q->>'transaction_count')::int<>3 or (q->>'visible_transaction_count')::int<>3 then raise exception 'Voucher quote mismatch: %',q;end if;
 q:=public.get_wallet_statement_quote_v3('2026-12-02','2026-12-04','cash');
 if (q->>'transaction_count')::int<>3 or (q->>'visible_transaction_count')::int<>4 then raise exception 'Cash quote mismatch: %',q;end if;
 q:=public.get_wallet_statement_quote_v3('2026-12-02','2026-12-04','general');
 if (q->>'transaction_count')::int<>6 or (q->>'visible_transaction_count')::int<>7 then raise exception 'General quote mismatch: %',q;end if;
 insert into statement_qa_results values('three categories count exact selected transactions; existing fees not billed',true);
end $$;
do $$declare q jsonb;r jsonb;kind text;request_id uuid;begin
 foreach kind in array array['voucher','cash','general'] loop
   q:=public.get_wallet_statement_quote_v3('2026-12-02','2026-12-04',kind);request_id:=gen_random_uuid();
   r:=public.charge_wallet_statement_download_v3('excel',true,request_id,'2026-12-02','2026-12-04',auth.uid(),(q->>'transaction_count')::int,(q->>'fee_amount_kes')::numeric,kind,(q->>'visible_transaction_count')::int);
   if r->>'success'<>'true' or r->>'code'<>'charged' then raise exception 'Charge failed %: %',kind,r;end if;
   insert into statement_qa_ids values(kind,(r->>'download_id')::uuid,request_id);
 end loop;
 insert into statement_qa_results values('all three authorized downloads charged exact existing tariff',true);
end $$;
do $$declare d record;rows jsonb;q jsonb;r jsonb;begin
 for d in select * from statement_qa_ids loop
   rows:=public.get_wallet_statement_snapshot_page(d.id,0,500)->'records';
   if d.kind='voucher' and (jsonb_array_length(rows)<>4 or exists(select 1 from jsonb_array_elements(rows) e where e->>'entry_type' not in ('shopping_reward','reward_redemption','reward_redemption_restore'))) then raise exception 'Voucher isolation failed';end if;
   if d.kind='cash' and (jsonb_array_length(rows)<>5 or exists(select 1 from jsonb_array_elements(rows) e where e->>'entry_type' in ('shopping_reward','reward_redemption','reward_redemption_restore'))) then raise exception 'Cash isolation failed';end if;
   if d.kind='general' and jsonb_array_length(rows)<>9 then raise exception 'General ledger missing entries';end if;
   q:=public.get_wallet_statement_quote_v3('2026-12-02','2026-12-04',d.kind);
   r:=public.charge_wallet_statement_download_v3('excel',true,d.request_id,'2026-12-02','2026-12-04',auth.uid(),(q->>'transaction_count')::int,(q->>'fee_amount_kes')::numeric,d.kind,(q->>'visible_transaction_count')::int);
   if r->>'code'<>'already_charged' or (r->>'download_id')::uuid<>d.id then raise exception 'Retry did not recover snapshot';end if;
 end loop;
 insert into statement_qa_results values('scope-specific immutable opening membership, pagination and idempotent recovery',true);
end $$;
do $$declare d record;r jsonb;q jsonb;begin
 select * into d from statement_qa_ids where kind='voucher';q:=public.get_wallet_statement_quote_v3('2026-12-02','2026-12-04','cash');
 r:=public.charge_wallet_statement_download_v3('excel',true,d.request_id,'2026-12-02','2026-12-04',auth.uid(),(q->>'transaction_count')::int,(q->>'fee_amount_kes')::numeric,'cash',(q->>'visible_transaction_count')::int);
 if r->>'code'<>'request_details_changed' then raise exception 'Request type change reused';end if;
 r:=public.charge_wallet_statement_download_v3('pdf',true,gen_random_uuid(),'2026-12-02','2026-12-04',auth.uid(),99,0,'cash',99);
 if r->>'code'<>'statement_quote_changed' then raise exception 'Stale or forged quote charged';end if;
 insert into statement_qa_results values('category change and forged quote rejected without charging',true);
 q:=public.get_wallet_statement_quote_v3('2026-12-04','2026-12-04','cash');
 if (q->>'visible_transaction_count')::int<>1 or (q->>'fee_amount_kes')::numeric<>0 then raise exception 'Fee-only quote not free';end if;
 r:=public.charge_wallet_statement_download_v3('pdf',true,gen_random_uuid(),'2026-12-04','2026-12-04',auth.uid(),0,0,'cash',1);
 if r->>'success'<>'true' then raise exception 'Fee-only statement missing: %',r;end if;
 insert into statement_qa_results values('fee-only date range downloadable without creating another charge',true);
end $$;
select set_config('request.jwt.claim.sub','97000000-0000-4000-8000-000000000002',true);
do $$begin
 if public.get_wallet_statement_snapshot_page((select id from statement_qa_ids where kind='voucher'),0,500)->>'code'<>'statement_not_found' then raise exception 'Outsider saw saved statement';end if;
 if (public.get_wallet_statement_quote_v3(null,null,'voucher')->>'transaction_count')::int<>0 then raise exception 'Outsider reward quote leaked';end if;
 insert into statement_qa_results values('statements isolated to account owner',true);
end $$;
reset role;
do $$begin
 if (select count(*) from public.wallet_ledger_entries where user_id='97000000-0000-4000-8000-000000000001' and entry_type='statement_download_fee' and statement_download_id is not null)<>3 then raise exception 'Duplicate fee';end if;
 if private.available_reward_points('97000000-0000-4000-8000-000000000001')<>90 then raise exception 'Statement fees affected voucher points';end if;
 insert into statement_qa_results values('fees debited exactly once from cash only, voucher balance unchanged',true);
end $$;
-- Tier boundary: synthetic customer has 201 reward entries, no transactions are charged here.
insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description,created_at)
select '97000000-0000-4000-8000-000000000002','shopping_reward','credit',1,'QA tier boundary','2026-12-05 09:00+03' from generate_series(1,201);
set local role authenticated;
select set_config('request.jwt.claim.sub','97000000-0000-4000-8000-000000000002',true);
do $$declare q jsonb;begin
 q:=public.get_wallet_statement_quote_v3('2026-12-05','2026-12-05','voucher');
 if (q->>'transaction_count')::int<>201 or (q->>'fee_amount_kes')::numeric<>20 then raise exception 'Tier boundary incorrect';end if;
 insert into statement_qa_results values('201 eligible transactions charge two KSh10 tiers',true);
end $$;
reset role;
select * from statement_qa_results;
rollback;