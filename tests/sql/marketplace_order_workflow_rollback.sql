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
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$declare v jsonb;k text;code text;begin
 foreach k in array array['regular','duplicate_payment','timestamp_only','legacy_rider','cod_customer'] loop
 code:=case k when 'regular' then 'QAPAY00001' when 'duplicate_payment' then 'QAPAY00001' when 'timestamp_only' then 'QAPAY00003' when 'legacy_rider' then 'QAPAY00004' else '' end;
 v:=public.customer_create_marketplace_order_v3(jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1)),'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA Only',null,null,case when k='cod_customer' then 'cod' else 'till' end,code,false,gen_random_uuid());
 insert into orderqa_ids values(k,(v->>'order_id')::uuid);
 end loop;
 insert into orderqa_results values('checkout creates prepaid and order-first COD', 'PASS');
end $$;
do $$declare a jsonb;b jsonb;rid uuid:=gen_random_uuid();items jsonb:=jsonb_build_array(jsonb_build_object('product_id','97100000-0000-4000-8000-000000000006','quantity',1));begin
 a:=public.customer_create_marketplace_order_v3(items,'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA Only',null,null,'till','QAPAY00005',false,rid);
 b:=public.customer_create_marketplace_order_v3(items,'Synthetic Customer','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA Only',null,null,'till','QAPAY00005',false,rid);
 if a->>'order_id' is distinct from b->>'order_id' or b->>'already_processed' is distinct from 'true' then raise exception 'Checkout retry failed';end if;
 begin perform public.customer_create_marketplace_order_v3(items,'Different name','0700000000','cbd',(select county from orderqa_dest),(select sub_county from orderqa_dest),'QA Estate','QA Only',null,null,'till','QAPAY00005',false,rid);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('same request returns same order; changed request blocked','PASS');
end $$;
reset role;
insert into public.payment_accounts(id,display_name,account_type,till_number,status,created_by,updated_by) values('97100000-0000-4000-8000-000000000013','QA new destination','mpesa_till','999998','active','97100000-0000-4000-8000-000000000001','97100000-0000-4000-8000-000000000001');
update public.payment_account_assignments set account_id='97100000-0000-4000-8000-000000000013' where function_code='marketplace_orders';
insert into orderqa_results select 'original snapshot survives change of payment account',case when destination->>'till_number'='999999' then 'PASS' else 'FAILED' end from private.marketplace_order_payment_destinations where order_id=(select id from orderqa_ids where kind='regular');
insert into orderqa_ids select 'regular_seller',id from public.marketplace_seller_orders where order_id=(select id from orderqa_ids where kind='regular');
insert into orderqa_ids select 'legacy_seller',id from public.marketplace_seller_orders where order_id=(select id from orderqa_ids where kind='legacy_rider');
insert into orderqa_ids select 'cod_seller',id from public.marketplace_seller_orders where order_id=(select id from orderqa_ids where kind='cod_customer');
insert into qa_notes select q.kind,'Payment notification reference: '||case when q.kind in ('regular','duplicate_payment') then 'QAPAY00001' when q.kind='timestamp_only' then 'QAPAY00003' else 'QAPAY00004' end||E'\nVerified received amount (KSh): '||o.external_amount_due_kes||E'\nPayment recipient verified: yes' from orderqa_ids q join public.marketplace_orders o on o.id=q.id where q.kind in ('regular','duplicate_payment','timestamp_only','legacy_rider');
insert into qa_notes select 'cod_fee','Payment notification reference: QAUPFRONT1'||E'\nVerified received amount (KSh): '||private.marketplace_upfront_fee(o)||E'\nPayment recipient verified: yes' from public.marketplace_orders o where id=(select id from orderqa_ids where kind='cod_customer');
insert into qa_notes select 'cod_remainder','Payment notification reference: QAREMAIN01'||E'\nVerified received amount (KSh): '||greatest(0,o.external_amount_due_kes-private.marketplace_upfront_fee(o))||E'\nPayment recipient verified: yes' from public.marketplace_orders o where id=(select id from orderqa_ids where kind='cod_customer');
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000005',true);
do $$begin
 begin perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='regular'),true,(select notes from qa_notes where kind='regular'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.customer_confirm_order_delivered((select id from orderqa_ids where kind='regular'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_get_marketplace_payment_review((select id from orderqa_ids where kind='regular'),'marketplace_order');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.customer_resubmit_marketplace_payment((select id from orderqa_ids where kind='regular'),'QAFOREIGN1');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('non-admin, foreign order and evidence access denied','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$declare notes text:=(select q.notes from qa_notes q where kind='regular');d jsonb;begin
 d:=public.admin_get_marketplace_payment_review((select id from orderqa_ids where kind='regular'),'marketplace_order');
 if d->>'submitted_reference'<>'QAPAY00001' or d->'destination'->>'till_number'<>'999999' or d->'destination'->>'legacy'<>'false' then raise exception 'Snapshot mismatch';end if;
 begin perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='regular'),true,regexp_replace(notes,'received amount \(KSh\): [0-9.]+','received amount (KSh): 1.00'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='regular'),true,replace(notes,'QAPAY00001','QAPAY99999'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='timestamp_only'),true,'Payment notification time (EAT): '||to_char(now() at time zone 'Africa/Nairobi','YYYY-MM-DD HH24:MI'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_assign_rider_to_order((select id from orderqa_ids where kind='timestamp_only'),'97100000-0000-4000-8000-000000000004');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='regular'),true,notes);
 if public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='regular'),true,notes)->>'already_verified'<>'true' then raise exception 'Verification retry not idempotent';end if;
 begin perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='duplicate_payment'),true,(select q.notes from qa_notes q where kind='duplicate_payment'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='legacy_rider'),true,(select q.notes from qa_notes q where kind='legacy_rider'));
 insert into orderqa_results values('incorrect amount/code/time-only, duplicate reference and unpaid rider blocked; exact evidence accepted','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000003',true);
select public.seller_update_order_status((select id from orderqa_ids where kind='regular_seller'),'received');
select public.seller_update_order_status((select id from orderqa_ids where kind='regular_seller'),'packed_ready');
select public.seller_update_order_status((select id from orderqa_ids where kind='legacy_seller'),'received');
select public.seller_update_order_status((select id from orderqa_ids where kind='legacy_seller'),'packed_ready');
select public.seller_update_order_status((select id from orderqa_ids where kind='cod_seller'),'received');
select public.seller_update_order_status((select id from orderqa_ids where kind='cod_seller'),'packed_ready');
insert into orderqa_results values('seller receives and packs verified prepaid/COD orders','PASS');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='timestamp_only'),false,'QA correction required');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
select public.customer_resubmit_marketplace_payment((select id from orderqa_ids where kind='timestamp_only'),'QACORRECT1');
insert into orderqa_results values('customer can correct rejected payment without making another order','PASS');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.admin_assign_rider_to_order((select id from orderqa_ids where kind='cod_customer'),'97100000-0000-4000-8000-000000000004');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('COD assignment before fee verification blocked','PASS');
end $$;
insert into orderqa_ids select 'regular_job',(public.admin_assign_rider_to_order((select id from orderqa_ids where kind='regular'),'97100000-0000-4000-8000-000000000004')->>'delivery_job_id')::uuid;
insert into orderqa_ids select 'legacy_job',(public.admin_assign_rider_to_order((select id from orderqa_ids where kind='legacy_rider'),'97100000-0000-4000-8000-000000000004')->>'delivery_job_id')::uuid;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='regular_job'),'picked_up','QA pickup',false);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='regular_job'),'arrived_sorting_center','QA sorting arrival',false);
select public.rider_update_delivery_status((select id from orderqa_ids where kind='legacy_job'),'picked_up','QA pickup');
do $$begin
 begin perform public.rider_update_delivery_status((select id from orderqa_ids where kind='legacy_job'),'on_the_way','QA skip');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.rider_update_delivery_status_v2((select id from orderqa_ids where kind='legacy_job'),'on_the_way','QA skip',false);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('legacy rider functions cannot skip sorting','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_update_sorting_center_status((select id from orderqa_ids where kind='regular'),'sorting_received');
select public.admin_update_sorting_center_status((select id from orderqa_ids where kind='regular'),'ready_for_dispatch');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='regular_job'),'on_the_way','QA departure',false);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='regular_job'),'delivered','QA synthetic delivery',false);
insert into orderqa_results values('prepaid normal rider workflow with sorting receipt','PASS');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
select public.customer_submit_cod_delivery_fee_reference((select id from orderqa_ids where kind='cod_customer'),'QAUPFRONT1');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
do $$declare notes text:=(select q.notes from qa_notes q where kind='cod_fee');begin
 begin perform public.admin_review_cod_delivery_fee((select id from orderqa_ids where kind='cod_customer'),true,replace(notes,'QAUPFRONT1','QAINVALID1'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.admin_review_cod_delivery_fee((select id from orderqa_ids where kind='cod_customer'),true,notes);
 insert into orderqa_results values('COD upfront requires exact reference and actual amount','PASS');
end $$;
insert into orderqa_ids select 'cod_job',(public.admin_assign_rider_to_order((select id from orderqa_ids where kind='cod_customer'),'97100000-0000-4000-8000-000000000004')->>'delivery_job_id')::uuid;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='cod_job'),'picked_up','QA synthetic',false);
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000002',true);
do $$begin
 begin perform public.customer_confirm_order_delivered((select id from orderqa_ids where kind='cod_customer'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.customer_confirm_order_delivered((select id from orderqa_ids where kind='regular'));
 insert into orderqa_results values('customer cannot complete COD early; acknowledges verified completed receipt','PASS');
end $$;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_update_sorting_center_status((select id from orderqa_ids where kind='cod_customer'),'sorting_received');
select public.admin_update_sorting_center_status((select id from orderqa_ids where kind='cod_customer'),'ready_for_dispatch');
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000004',true);
select public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='cod_job'),'on_the_way','QA departure',false);
do $$begin
 begin perform public.rider_update_delivery_status((select id from orderqa_ids where kind='cod_job'),'delivered','QA no cash confirmation');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 perform public.rider_update_delivery_status_v3((select id from orderqa_ids where kind='cod_job'),'delivered','QA collection',true);
 insert into orderqa_results values('rider must confirm COD collection before delivery','PASS');
end $$;
reset role;
do $$begin
 if (select payment_status from public.marketplace_orders where id=(select id from orderqa_ids where kind='cod_customer'))<>'cod_paid' then raise exception 'COD state mismatch';end if;
 if private.partner_available_balance('seller','97100000-0000-4000-8000-000000000003')<>100 then raise exception 'COD credited seller before reconciliation';end if;
 insert into orderqa_results values('COD collected but seller balance waits for Admin reconciliation','PASS');
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','97100000-0000-4000-8000-000000000001',true);
select public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='cod_customer'),true,(select notes from qa_notes where kind='cod_remainder'));
do $$begin
 perform public.admin_record_seller_settlement('97100000-0000-4000-8000-000000000003','97100000-0000-4000-8000-000000000008',10,'QA-SETTLEMENT-001','Synthetic rollback only');
 begin perform public.admin_record_seller_settlement('97100000-0000-4000-8000-000000000003','97100000-0000-4000-8000-000000000008',10,'qa-settlement-001','Synthetic rollback only');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_record_seller_settlement('97100000-0000-4000-8000-000000000003','97100000-0000-4000-8000-000000000008',10,'QAPAY00001','Synthetic rollback only');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 begin perform public.admin_verify_marketplace_order_payment((select id from orderqa_ids where kind='regular'),false,'QA rejection after delivery');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' then raise;end if;end;
 insert into orderqa_results values('payout reference uniqueness; cannot reject verified delivered order','PASS');
end $$;
reset role;
do $$begin
 if private.partner_available_balance('seller','97100000-0000-4000-8000-000000000003')<>190 then raise exception 'Seller balance mismatch';end if;
 if (select count(*) from private.marketplace_reconciled_references where verified_by='97100000-0000-4000-8000-000000000001')<>5 then raise exception 'Exact evidence count mismatch';end if;
 insert into orderqa_results values('seller entitlement exactly reconciles after COD and one settlement','PASS');
end $$;
select * from orderqa_results;
rollback;