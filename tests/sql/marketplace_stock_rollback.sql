-- Staging-only fixture: duplicates must not oversell; all rows roll back.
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
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$ declare v jsonb;begin
  v:=public.customer_create_marketplace_order(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',2),jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',2)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,'till','QAORDER0001');
  insert into orderqa_ids values('duplicate_stock',(v->>'order_id')::uuid);
  insert into orderqa_results values('duplicate cart 2+2 against stock 3','ACCEPTED');
exception when others then
  insert into orderqa_results values('duplicate cart 2+2 against stock 3','BLOCKED: '||sqlerrm);
end $$;
reset role;
insert into orderqa_results select 'quantity reserved for duplicated lines',coalesce(sum(quantity),0)::text from public.marketplace_order_items where order_id=(select id from orderqa_ids where kind='duplicate_stock');
do $$begin
 if exists(select 1 from orderqa_results where step like 'duplicate cart%' and result='ACCEPTED') or exists(select 1 from orderqa_ids) or (select quantity_available from public.seller_products where id='97100000-0000-4000-8000-000000000006')<>3 then raise exception 'Duplicate lines oversold stock';end if;
end $$;
select * from orderqa_results;
rollback;