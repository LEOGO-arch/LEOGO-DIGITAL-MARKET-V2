-- Staging only: voucher-funded refund safety hold.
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

insert into public.pickup_stations(id,station_name,county,sub_county,town,address_line) select '97100000-0000-4000-8000-000000000009','QA aftersales pickup',county,sub_county,'QA Town','QA only' from orderqa_dest;
insert into public.pickup_station_partner_accounts(user_id,pickup_station_id,status) values('97100000-0000-4000-8000-000000000005','97100000-0000-4000-8000-000000000009','active');

insert into public.payment_account_assignments(function_code,account_id,assigned_by) values('transport_payments','97100000-0000-4000-8000-000000000012','97100000-0000-4000-8000-000000000001') on conflict(function_code) do update set account_id=excluded.account_id,assigned_by=excluded.assigned_by;
insert into public.wallet_checkout_activation(id,enabled,custody_partner_approved,atomic_ledger_verified,refund_flow_verified,settlement_reconciliation_verified,partner_name,partner_agreement_reference) values(1,true,true,true,true,true,'QA wallet only','QA only') on conflict(id) do update set enabled=true,custody_partner_approved=true,atomic_ledger_verified=true,refund_flow_verified=true,settlement_reconciliation_verified=true;
insert into public.wallet_accounts(user_id,account_status) values('97100000-0000-4000-8000-000000000002','active') on conflict(user_id) do nothing;
insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,description) values('97100000-0000-4000-8000-000000000002','normal_saving','credit',500,'QA synthetic wallet only');
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$declare k text; v jsonb;begin
 foreach k in array array['single','refund1','refund2','exchange','reject','pre_delivery','expired'] loop
 if k='refund1' then v:=public.customer_create_marketplace_wallet_order(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,gen_random_uuid(),false);
 else v:=public.customer_create_marketplace_order_v3(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA only',null,null,'till','QAAFTER001',false,gen_random_uuid());end if;
 insert into orderqa_ids values(k,(v->>'order_id')::uuid);
 end loop;
end $$;
reset role;
update public.marketplace_orders set order_status='delivered',payment_status='verified_paid',delivered_at=case when id=(select id from orderqa_ids where kind='expired') then now()-interval '8 days' else now() end where id in(select id from orderqa_ids where kind<>'pre_delivery');
update public.marketplace_orders set reward_points_redeemed_kes=10 where id=(select id from orderqa_ids where kind='refund2');
update public.marketplace_seller_orders set fulfilment_status='delivered',delivered_at=now() where order_id in(select id from orderqa_ids where kind<>'pre_delivery');
insert into orderqa_ids select kind||'_item',i.id from orderqa_ids q join public.marketplace_order_items i on i.order_id=q.id;
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$declare v jsonb;k text;begin
 foreach k in array array['pre_delivery','expired'] loop
  begin perform public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind=k),(select id from orderqa_ids where kind=k||'_item'),'damaged_item','refund_review','QA complaint',110,null);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 end loop;
 begin perform public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='single'),(select id from orderqa_ids where kind='single_item'),'damaged_item','refund_review','QA complaint',110,'97100000-0000-4000-8000-000000000002/'||(select id::text from orderqa_ids where kind='single')||'/missing.jpg');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 foreach k in array array['single','refund1','refund2','exchange','reject'] loop
 v:=public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind=k),(select id from orderqa_ids where kind=k||'_item'),'damaged_item',case when k='exchange' then 'replacement' else 'refund_review' end,'QA synthetic complaint',case when k='exchange' then null else 110 end,null);
 insert into orderqa_ids values('case_'||k,(v->>'case_id')::uuid);
 end loop;
 begin perform public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='single'),(select id from orderqa_ids where kind='single_item'),'damaged_item','refund_review','QA duplicate',110,null);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('single-seller complaint success; deadline, missing proof and duplicate filing protected','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
do $$begin
 begin perform public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='single'),(select id from orderqa_ids where kind='single_item'),'damaged_item','refund_review','QA foreign',110,null);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.aftersales_seller_propose_v2((select id from orderqa_ids where kind='case_single'),'return_refund','QA fake seller','QA');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('foreign customer/seller denied','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000003',true);
do $$declare k text;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop
 perform public.aftersales_seller_propose_v2((select id from orderqa_ids where kind='case_'||k),case when k='exchange' then 'return_exchange' else 'return_refund' end,'Return purchased product for inspection','QA response');
 end loop;
 insert into orderqa_results values('assigned seller proposes remedy','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$declare k text; s uuid;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop
 perform public.aftersales_customer_respond((select id from orderqa_ids where kind='case_'||k),'accept','QA agreement');
 perform public.customer_choose_aftersales_return_station((select id from orderqa_ids where kind='case_'||k),'97100000-0000-4000-8000-000000000009');
 s:=(public.customer_book_aftersales_return((select id from orderqa_ids where kind='case_'||k))->>'return_id')::uuid;
 insert into orderqa_ids values('return_'||k,s);
 end loop;
 insert into orderqa_results values('customer accepts and books return','PASS');
end $$;
select public.customer_set_aftersales_exchange_delivery_preference((select id from orderqa_ids where kind='case_exchange'),'pickup_station','97100000-0000-4000-8000-000000000009',null);
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.admin_update_pickup_return_status((select id from orderqa_ids where kind='return_refund1'),'completed','QA premature override');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_update_marketplace_aftersales((select id from orderqa_ids where kind='case_exchange'),'resolved','QA premature closure');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('generic return override and premature closure denied','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
do $$declare k text;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop perform public.pickup_partner_receive_aftersales_return((select id from orderqa_ids where kind='return_'||k),'QA verified parcel receipt');end loop;
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$declare k text;rid uuid;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop
 rid:=(select id from orderqa_ids where kind='return_'||k);
 perform public.admin_assign_aftersales_registered_courier(rid,'97100000-0000-4000-8000-000000000004','rider');
 perform public.admin_configure_aftersales_return_route(rid,case when k='exchange' then 'sorting_center' else 'seller' end);
 end loop;
 begin perform public.admin_aftersales_route_return((select id from orderqa_ids where kind='return_refund1'),'station_dispatched_to_seller','QA no waybill');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('dispatch requires registered route and waybill','PASS');
end $$;
reset role;
insert into storage.objects(bucket_id,name) select 'aftersales-return-waybills',id::text||'/qa-waybill.pdf' from orderqa_ids where kind like 'return_%';
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
do $$declare k text;rid uuid;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop
 rid:=(select id from orderqa_ids where kind='return_'||k);
 perform public.pickup_partner_submit_aftersales_waybill(rid,rid::text||'/qa-waybill.pdf');
 perform public.pickup_partner_confirm_return_handover(rid);
 end loop;
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000003',true);
do $$begin
 begin perform public.aftersales_seller_receive_return((select id from orderqa_ids where kind='case_refund1'),'QA premature receipt');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('seller receipt waits for assigned rider acknowledgement','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
do $$declare k text;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop perform public.staff_confirm_aftersales_rider_receipt((select id from orderqa_ids where kind='return_'||k),'good','QA parcel condition');end loop;
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_aftersales_route_return((select id from orderqa_ids where kind='return_exchange'),'sorting_received','QA sorting receipt');
select public.admin_aftersales_route_return((select id from orderqa_ids where kind='return_exchange'),'sorting_dispatched_to_seller','QA sorting dispatch');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000003',true);
do $$declare k text;begin
 foreach k in array array['refund1','refund2','reject','exchange'] loop
 perform public.aftersales_seller_receive_return((select id from orderqa_ids where kind='case_'||k),'QA physically received');
 perform public.aftersales_seller_record_inspection((select id from orderqa_ids where kind='case_'||k),case when k='reject' then 'customer_damage' else 'seller_liability' end,case when k='reject' then 'reject' when k='exchange' then 'exchange' else 'refund' end,'QA synthetic inspection');
 end loop;
 insert into orderqa_results values('legitimate custody and inspection complete','PASS');
end $$;
select public.aftersales_seller_mark_repacked((select id from orderqa_ids where kind='case_reject'),'QA packed for return');
insert into orderqa_ids select 'shipment_exchange',(public.aftersales_exchange_seller_pack((select id from orderqa_ids where kind='case_exchange'),'QA packed exchange')->>'id')::uuid;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$declare v uuid;begin
 begin perform public.admin_create_aftersales_liability((select id from orderqa_ids where kind='case_refund1'),(select id from orderqa_ids where kind='return_refund1'),'seller','97100000-0000-4000-8000-000000000003','total_loss',1000,1000,'QA inflated parcel amount');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('inflated parcel liability blocked','PASS');
end $$;
select public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund1'),'approve_inspection','QA approved inspection');
select public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund1'),'record_payment_pending','QA pending refund');
select public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund2'),'approve_inspection','QA approved inspection');
select public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund2'),'record_payment_pending','QA pending refund');
do $$declare n text:=E'QA fully verified\nRefund settlement reviewed: yes\nSeller refund responsibility: leogo_absorbs\nRefund verified amount (KSh): 110.00\nRefund recipient verified: yes';begin
 begin perform public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund1'),'record_payment_paid',replace(n,'110.00','1.00'),'QAREFUND01');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund1'),'record_payment_paid',n,'QAREFUND01');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund1'),'record_wallet_refund',n,'QAREFUND01');
 begin perform public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund2'),'record_payment_paid',n,'qarefund01');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_aftersales_refund_action((select id from orderqa_ids where kind='case_refund2'),'record_payment_paid',n,'QAREFUND02');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%Mixed voucher%' then raise;end if;end;
 insert into orderqa_results values('voucher-funded refund held for source-specific reconciliation','PASS');
 insert into orderqa_results values('wrong refund amount and duplicate reference blocked; verified refunds close','PASS');
end $$;
select public.admin_aftersales_issue_return_shipping((select id from orderqa_ids where kind='case_reject'),50,'QA disclosed return cost');
select public.admin_aftersales_exchange_decide_cost((select id from orderqa_ids where kind='case_exchange'),'customer',75,'QA documented exchange fee',false,null);
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$begin
 begin perform public.customer_submit_marketplace_aftersales_v2((select id from orderqa_ids where kind='refund1'),(select id from orderqa_ids where kind='refund1_item'),'damaged_item','refund_review','QA repeated refund',110,null);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('repeat item refund after completed remedy blocked','PASS');
end $$;
select public.customer_aftersales_submit_return_shipping_payment((select id from orderqa_ids where kind='case_reject'),'QASHIP0001');
select public.customer_aftersales_exchange_submit_delivery_payment((select id from orderqa_ids where kind='shipment_exchange'),'QAEXCHG001');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.admin_aftersales_verify_return_shipping_payment((select id from orderqa_ids where kind='case_reject'),true,E'Payment notification reference: QAINVALID1\nVerified received amount (KSh): 1\nPayment recipient verified: yes');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.admin_aftersales_verify_return_shipping_payment((select id from orderqa_ids where kind='case_reject'),true,E'Payment notification reference: QASHIP0001\nVerified received amount (KSh): 50.00\nPayment recipient verified: yes');
 begin perform public.admin_aftersales_exchange_decide_cost((select id from orderqa_ids where kind='case_exchange'),'customer',75,E'QA charge\nPayment notification reference: QAEXCHG002\nVerified received amount (KSh): 75\nPayment recipient verified: yes',true,'QAEXCHG002');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.admin_aftersales_exchange_decide_cost((select id from orderqa_ids where kind='case_exchange'),'customer',75,E'QA charge\nPayment notification reference: QAEXCHG001\nVerified received amount (KSh): 75\nPayment recipient verified: yes',true,'QAEXCHG001');
 insert into orderqa_results values('return and exchange exact fees reconciled','PASS');
end $$;
select public.admin_aftersales_dispatch_customer_return((select id from orderqa_ids where kind='case_reject'),'QA-RETURN-TRACK');
select public.admin_aftersales_exchange_assign((select id from orderqa_ids where kind='case_exchange'),'97100000-0000-4000-8000-000000000004');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.aftersales_exchange_rider_update((select id from orderqa_ids where kind='shipment_exchange'),'pickup','good','QA condition');
select public.aftersales_exchange_rider_update((select id from orderqa_ids where kind='shipment_exchange'),'sorting',null,'QA sorting');
select public.aftersales_exchange_rider_update((select id from orderqa_ids where kind='shipment_exchange'),'transit',null,'QA transit');
select public.aftersales_exchange_rider_update((select id from orderqa_ids where kind='shipment_exchange'),'arrive_station',null,'QA arrival');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
select public.pickup_partner_exchange_receive((select id from orderqa_ids where kind='shipment_exchange'));
reset role;
insert into storage.objects(bucket_id,name) select 'aftersales-exchange-handover',id::text||'/qa-proof.jpg' from orderqa_ids where kind='shipment_exchange';
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
select public.pickup_partner_exchange_handover((select id from orderqa_ids where kind='shipment_exchange'),'1234',(select id::text||'/qa-proof.jpg' from orderqa_ids where kind='shipment_exchange'));
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
select public.customer_aftersales_confirm_rejected_item_received((select id from orderqa_ids where kind='case_reject'));
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_aftersales_close_rejected_return((select id from orderqa_ids where kind='case_reject'),'QA receipt confirmed closure');
reset role;
do $$begin
 if (select count(*) from public.marketplace_aftersales_cases where status='resolved')<>2 or (select count(*) from public.marketplace_aftersales_cases where status='rejected')<>1 or (select count(*) from public.aftersales_refund_reviews where status='paid')<>1 or (select count(*) from private.aftersales_reconciled_references)<>3 then raise exception 'Terminal outcomes or evidence count mismatch';end if;
 if (select count(*) from public.aftersales_refund_reviews r join public.wallet_ledger_entries l on l.id=r.wallet_ledger_entry_id where r.refund_method='wallet' and r.amount_kes=110 and l.entry_type='refund' and l.direction='credit' and l.amount_kes=110 and l.user_id='97100000-0000-4000-8000-000000000002')<>1 then raise exception 'Wallet refund ledger mismatch';end if;
 insert into orderqa_results values('wallet refund credited once to original wallet; external action rejected','PASS');
 insert into orderqa_results values('refund, exchange and rejected return reach correct terminal outcomes','PASS');
end $$;
select * from orderqa_results;
rollback;