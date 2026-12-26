-- Staging only: both cases are synthetic and rolled back.
-- Staging only, synthetic data; no external transfers. All rows rolled back.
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
update public.seller_products set quantity_available=20 where id='97100000-0000-4000-8000-000000000006';
insert into public.seller_settlement_accounts(id,seller_id,account_type,account_name,phone_number,status) values('97100000-0000-4000-8000-000000000008','97100000-0000-4000-8000-000000000003','mpesa_mobile','QA only','+254100000001','approved');

create temp table qa_notes(kind text primary key,notes text);
grant all on qa_notes to authenticated;

insert into public.seller_accounts(user_id,business_name,owner_name,id_number,phone,county,sub_county,town,location_details,application_status,county_code,sub_county_code)
select '97100000-0000-4000-8000-000000000005','QA second seller','QA second seller','QATEST0002','+254100000002',c.name,s.name,'QA Town','QA only','approved',c.code,s.code from public.kenya_counties c join public.kenya_subcounties s on s.county_code=c.code where lower(c.name)='siaya' and c.is_active and s.is_active limit 1;
insert into public.partner_billing_payments(id,user_id,partner_type,payment_kind,billing_period,unit_amount_kes,payment_reference,payment_status) values('97100000-0000-4000-8000-000000000020','97100000-0000-4000-8000-000000000005','seller','subscription','monthly',500,'QASTG-BILL-TWO','confirmed');
insert into public.partner_subscriptions(user_id,partner_type,last_payment_id,subscription_status,starts_at,ends_at) values('97100000-0000-4000-8000-000000000005','seller','97100000-0000-4000-8000-000000000020','active',now()-interval '1 day',now()+interval '30 days') on conflict(user_id,partner_type) do update set last_payment_id=excluded.last_payment_id,subscription_status='active',starts_at=excluded.starts_at,ends_at=excluded.ends_at;
insert into public.seller_products(id,seller_id,product_name,price_kes,leogo_price_kes,quantity_available,availability_status,measurement_unit,product_details,main_image_path,category_id,listing_status,product_approval_status)
select '97100000-0000-4000-8000-000000000021','97100000-0000-4000-8000-000000000005','Synthetic second product',50,60,3,'available','piece','Synthetic checkout fixture','qa/only.png',id,'active','approved' from public.product_categories where is_active and is_assignable limit 1;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
update public.seller_products set product_approval_status='approved',product_reviewed_at=now(),product_reviewed_by='97100000-0000-4000-8000-000000000001' where id='97100000-0000-4000-8000-000000000021';
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
insert into orderqa_ids select 'multi',(public.customer_create_marketplace_order_v3(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1),jsonb_build_object('product_id','97100000-0000-4000-8000-000000000021','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,'till','QAAFTER002',false,gen_random_uuid())->>'order_id')::uuid;
reset role;
update public.marketplace_orders set order_status='delivered',payment_status='verified_paid',delivered_at=now() where id=(select id from orderqa_ids where kind='multi');
update public.marketplace_seller_orders set fulfilment_status='delivered',delivered_at=now() where order_id=(select id from orderqa_ids where kind='multi');
insert into orderqa_ids select 'item_'||case when seller_id='97100000-0000-4000-8000-000000000003' then 'a' else 'b' end,id from public.marketplace_order_items where order_id=(select id from orderqa_ids where kind='multi');
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$declare v jsonb;begin
 begin perform public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='multi'),(select id from orderqa_ids where kind='item_a'),'damaged_item','refund_review','Synthetic damaged item',110,'97100000-0000-4000-8000-000000000002/'||(select id::text from orderqa_ids where kind='multi')||'/missing.jpg');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 v:=public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='multi'),(select id from orderqa_ids where kind='item_a'),'damaged_item','refund_review','Synthetic damaged item',110,null);
 insert into orderqa_ids values('case_a',(v->>'case_id')::uuid);
 v:=public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='multi'),(select id from orderqa_ids where kind='item_b'),'damaged_item','refund_review','Separate affected item',60,null);
 insert into orderqa_ids values('case_b',(v->>'case_id')::uuid);
 if jsonb_array_length(public.customer_list_marketplace_aftersales_cases())<>2 then raise exception 'Separate case visibility failed';end if;
 if exists(select 1 from public.customer_list_aftersales_order_items((select id from orderqa_ids where kind='multi'))) then raise exception 'Active items should not be offered for duplicate filing';end if;
 insert into orderqa_results values('two items can have independent cases; duplicate items omitted and fake evidence blocked','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
do $$begin if jsonb_array_length(public.customer_list_marketplace_aftersales_cases())<>0 then raise exception 'Foreign cases exposed';end if;insert into orderqa_results values('customer case history isolated','PASS');end $$;
reset role;
insert into orderqa_results select 'multi-seller exact-item routing',case when n.seller_id=i.seller_id then 'PASS' else 'FAILED' end from public.marketplace_aftersales_cases c join public.marketplace_aftersales_negotiations n on n.case_id=c.id join public.marketplace_order_items i on i.id=c.order_item_id where c.id=(select id from orderqa_ids where kind='case_a');
select * from orderqa_results;
rollback;