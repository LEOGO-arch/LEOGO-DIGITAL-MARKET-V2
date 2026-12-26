-- Staging-only wallet fixture, no real balance or payments. All rows rolled back.
begin;
insert into auth.users(id,email,created_at) values
('97100000-0000-4000-8000-000000000001','orderqa-admin@example.invalid',now()),('97100000-0000-4000-8000-000000000002','orderqa-customer@example.invalid',now()),('97100000-0000-4000-8000-000000000003','orderqa-seller@example.invalid',now()),('97100000-0000-4000-8000-000000000004','orderqa-rider@example.invalid',now()),('97100000-0000-4000-8000-000000000005','orderqa-other@example.invalid',now());
insert into public.admin_users(user_id,display_name,role,status) values('97100000-0000-4000-8000-000000000001','Synthetic order QA','super_admin','active');
insert into public.leogo_staff(user_id,display_name,staff_role,status) values('97100000-0000-4000-8000-000000000004','Synthetic rider','rider','active');
insert into public.seller_accounts(user_id,business_name,owner_name,id_number,phone,county,sub_county,town,location_details,application_status,county_code,sub_county_code)
select '97100000-0000-4000-8000-000000000003','Synthetic order seller','Synthetic seller','QATEST0001','+254100000001',c.name,s.name,'QA Town','QA only','approved',c.code,s.code from public.kenya_counties c join public.kenya_subcounties s on s.county_code=c.code where lower(c.name)='siaya' and c.is_active and s.is_active limit 1;
insert into public.partner_billing_payments(id,user_id,partner_type,payment_kind,billing_period,unit_amount_kes,payment_reference,payment_status) values('97100000-0000-4000-8000-000000000007','97100000-0000-4000-8000-000000000003','seller','subscription','monthly',500,'QASTG-BILL-ONLY','confirmed');
insert into public.partner_subscriptions(user_id,partner_type,last_payment_id,subscription_status,starts_at,ends_at) values('97100000-0000-4000-8000-000000000003','seller','97100000-0000-4000-8000-000000000007','active',now()-interval '1 day',now()+interval '30 days') on conflict(user_id,partner_type) do update set last_payment_id=excluded.last_payment_id,subscription_status='active',starts_at=excluded.starts_at,ends_at=excluded.ends_at;
insert into public.seller_products(id,seller_id,product_name,price_kes,leogo_price_kes,quantity_available,availability_status,measurement_unit,product_details,main_image_path,category_id,listing_status,product_approval_status)
select '97100000-0000-4000-8000-000000000006','97100000-0000-4000-8000-000000000003','Synthetic stock test',100,110,3,'available','piece','Synthetic checkout fixture','qa/only.png',id,'active','approved' from public.product_categories where is_active and is_assignable limit 1;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
update public.seller_products set product_approval_status='approved',product_reviewed_at=now(),product_reviewed_by='97100000-0000-4000-8000-000000000001' where id='97100000-0000-4000-8000-000000000006';

insert into public.payment_accounts(id,display_name,account_type,till_number,status,created_by,updated_by) values('97100000-0000-4000-8000-000000000012','QA receiving account only','mpesa_till','999999','active','97100000-0000-4000-8000-000000000001','97100000-0000-4000-8000-000000000001');
insert into public.payment_account_assignments(function_code,account_id,assigned_by) values('marketplace_orders','97100000-0000-4000-8000-000000000012','97100000-0000-4000-8000-000000000001') on conflict(function_code) do update set account_id=excluded.account_id,assigned_by=excluded.assigned_by;
create temp table orderqa_results(step text,result text);
create temp table orderqa_ids(kind text primary key,id uuid);
create temp table orderqa_dest(county text,sub_county text);
insert into orderqa_dest select county,sub_county from public.seller_accounts where user_id='97100000-0000-4000-8000-000000000003';
grant all on orderqa_results,orderqa_ids,orderqa_dest to authenticated;

insert into public.wallet_settings(id,reward_minimum_spend_kes,reward_rate) values(1,1000,0.001) on conflict(id) do update set reward_minimum_spend_kes=excluded.reward_minimum_spend_kes,reward_rate=excluded.reward_rate;
insert into public.wallet_checkout_activation(id,enabled,custody_partner_approved,atomic_ledger_verified,refund_flow_verified,settlement_reconciliation_verified,partner_name,partner_agreement_reference) values(1,true,true,true,true,true,'Synthetic staging QA','QA only') on conflict(id) do update set enabled=true,custody_partner_approved=true,atomic_ledger_verified=true,refund_flow_verified=true,settlement_reconciliation_verified=true;
insert into public.wallet_accounts(user_id,account_status) values('97100000-0000-4000-8000-000000000002','active'),('97100000-0000-4000-8000-000000000005','active') on conflict(user_id) do nothing;
insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description) values('97100000-0000-4000-8000-000000000002','normal_saving','credit',200,'QA synthetic wallet only');
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$declare v jsonb;w jsonb;begin
 v:=public.customer_create_marketplace_wallet_order(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,'97100000-0000-4000-8000-000000000010',false);
 w:=public.customer_create_marketplace_wallet_order(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,'97100000-0000-4000-8000-000000000010',false);
 insert into orderqa_ids values('wallet',(v->>'order_id')::uuid);
 insert into orderqa_results values('wallet same request retry',case when (v->>'order_id')=(w->>'order_id') and w->>'already_processed'='true' then 'PASS' else 'FAILED' end);
 begin perform public.customer_create_marketplace_wallet_order(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,'97100000-0000-4000-8000-000000000011',false);insert into orderqa_results values('wallet retry with new request but insufficient balance','ACCEPTED'); exception when others then insert into orderqa_results values('wallet retry with new request but insufficient balance','BLOCKED: '||sqlerrm);end;
end $$;
reset role;
insert into orderqa_results select 'wallet successful payment matched',case when count(*)=1 then 'PASS' else 'FAILED' end from public.wallet_checkout_payments p join public.wallet_ledger_entries l on l.id=p.purchase_ledger_entry_id join public.marketplace_orders o on o.id=p.order_id where p.order_id=(select id from orderqa_ids where kind='wallet') and l.entry_type='purchase' and l.direction='debit' and l.amount_kes=p.amount_kes and o.payment_status='verified_paid' and o.external_amount_due_kes=0;
insert into orderqa_results select 'only one purchased unit reserved',case when quantity_available=2 then 'PASS' else 'FAILED: '||quantity_available::text end from public.seller_products where id='97100000-0000-4000-8000-000000000006';
select * from orderqa_results;
rollback;