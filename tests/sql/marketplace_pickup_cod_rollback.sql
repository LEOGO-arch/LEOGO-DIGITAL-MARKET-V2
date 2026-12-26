-- Staging only; synthetic COD pickup and photo metadata. Rollback all rows.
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
insert into public.pickup_stations(id,station_name,county,sub_county,town,address_line) select '97100000-0000-4000-8000-000000000009','QA pickup only',county,sub_county,'QA Town','QA address' from orderqa_dest;
insert into public.pickup_station_partner_accounts(user_id,pickup_station_id,status) values('97100000-0000-4000-8000-000000000005','97100000-0000-4000-8000-000000000009','active');
insert into storage.objects(bucket_id,name) values ('pickup-station-proof','97100000-0000-4000-8000-000000000005/qa-receive.jpg'),('pickup-station-proof','97100000-0000-4000-8000-000000000005/qa-handover.jpg');
create temp table orderqa_refs(ref text);
grant all on orderqa_refs to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
insert into orderqa_ids select 'pickup',(public.customer_create_marketplace_order(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','pickup',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,'97100000-0000-4000-8000-000000000009','cod','')->>'order_id')::uuid;
reset role;
insert into orderqa_refs select order_reference from public.marketplace_orders where id=(select id from orderqa_ids where kind='pickup');
insert into orderqa_ids select 'seller',id from public.marketplace_seller_orders where order_id=(select id from orderqa_ids where kind='pickup');
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
do $$begin
 begin perform public.pickup_partner_receive_parcel((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/qa-receive.jpg','QA early receipt');insert into orderqa_results values('station tries receipt before physical arrival','ACCEPTED');exception when others then insert into orderqa_results values('station tries receipt before physical arrival','BLOCKED: '||sqlerrm);end;
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
select public.customer_submit_cod_delivery_fee_reference((select id from orderqa_ids where kind='pickup'),'QAPICKUP01');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_review_cod_delivery_fee((select id from orderqa_ids where kind='pickup'),true,'Payment notification reference: QAPICKUP01'||E'\nVerified received amount (KSh): '||(public.admin_get_marketplace_payment_review((select id from orderqa_ids where kind='pickup'),'cod_upfront')->>'amount_kes')||E'\nPayment recipient verified: yes');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000003',true);
select public.seller_update_order_status((select id from orderqa_ids where kind='seller'),'received');
select public.seller_update_order_status((select id from orderqa_ids where kind='seller'),'packed_ready');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
insert into orderqa_ids select 'job',(public.admin_assign_rider_to_order((select id from orderqa_ids where kind='pickup'),'97100000-0000-4000-8000-000000000004')->>'delivery_job_id')::uuid;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='job'),'picked_up','QA only',false);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='job'),'arrived_sorting_center','QA only',false);
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_update_sorting_center_status((select id from orderqa_ids where kind='pickup'),'sorting_received');
select public.admin_update_sorting_center_status((select id from orderqa_ids where kind='pickup'),'ready_for_dispatch');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='job'),'on_the_way','QA only',false);
do $$begin
 begin perform public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='job'),'delivered','QA incorrect pickup close',false);insert into orderqa_results values('rider attempts to close pickup delivery directly','ACCEPTED');exception when others then insert into orderqa_results values('rider attempts to close pickup delivery directly','BLOCKED');end;
end $$;
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='job'),'delivered_to_pickup_station','QA arrival',false);
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
do $$begin
 begin perform public.pickup_partner_receive_parcel((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/missing.jpg','QA');insert into orderqa_results values('nonexistent station receipt photo','ACCEPTED');exception when others then insert into orderqa_results values('nonexistent station receipt photo','BLOCKED');end;
end $$;
select public.pickup_partner_receive_parcel((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/qa-receive.jpg','QA synthetic photo metadata');
do $$begin
 begin perform public.pickup_partner_handover_parcel((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/qa-handover.jpg','QA0000','QA old client');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.pickup_partner_handover_parcel_v2((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/qa-handover.jpg','QA0000','QA no confirmation',false);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('legacy and v2 COD station handover require collection confirmation','PASS');
end $$;
select public.pickup_partner_handover_parcel_v2((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/qa-handover.jpg','QA0000','QA synthetic photo metadata',true);
do $$begin
 begin perform public.pickup_partner_handover_parcel((select ref from orderqa_refs),'97100000-0000-4000-8000-000000000005/qa-handover.jpg','QA0000','QA duplicate');insert into orderqa_results values('duplicate station handover','ACCEPTED');exception when others then insert into orderqa_results values('duplicate station handover','BLOCKED');end;
end $$;
reset role;
insert into orderqa_results select 'pickup delivery terminal state',o.order_status||' / '||p.status||' / '||j.status||' / '||o.payment_status from public.marketplace_orders o join public.pickup_station_parcels p on p.order_id=o.id join public.marketplace_delivery_jobs j on j.order_id=o.id where o.id=(select id from orderqa_ids where kind='pickup');
select * from orderqa_results;
rollback;