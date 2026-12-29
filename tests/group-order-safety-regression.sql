-- Rollback-only staging Group Order safety regression. No external payments or notifications.
begin;
set local lock_timeout='3s';
set local statement_timeout='45s';
create temporary table group_qa(scenario text, result text) on commit drop;
create function pg_temp.expect_group_error(q text,fragment text) returns text language plpgsql as $$
begin begin execute q; exception when others then if position(fragment in sqlerrm)>0 then return 'PASS'; end if; return 'UNEXPECTED: '||sqlerrm; end;return 'FAIL: accepted';end $$;
create function pg_temp.reserve_and_join(campaign uuid,quantity numeric,reference text) returns jsonb language plpgsql as $$
declare hold uuid;
begin
  hold:=(public.customer_reserve_group_order(campaign,quantity)->>'id')::uuid;
  return public.customer_submit_group_reservation_payment(hold,reference);
end $$;
do $$
declare prod uuid; seller uuid; c1 uuid;c2 uuid;adm uuid;account uuid;camp uuid;p1 uuid;p2 uuid;r1 jsonb;r2 jsonb;g jsonb;s jsonb;e1 jsonb;e2 jsonb;refund1 jsonb;refund2 jsonb;before_balance numeric;before_net numeric;pk jsonb;hold uuid;late_hold uuid;evidence jsonb;ref1 text:='QA-GROUP-1001';ref2 text:='QA-GROUP-1002';
begin
 select id,seller_id into prod,seller from public.seller_products where product_approval_status='approved' and listing_status='active' and fulfilment_type='normal' and not has_variants and availability_status='available' and private.partner_has_active_subscription(seller_id,'seller') limit 1;
 select user_id into c1 from public.customer_profiles where user_id<>seller limit 1;
 select user_id into c2 from public.customer_profiles where user_id<>seller and user_id<>c1 limit 1;
 select user_id into adm from public.admin_users where status='active' and role='super_admin' limit 1;
 if prod is null or c1 is null or c2 is null or adm is null then raise exception 'Missing isolated staging fixtures';end if;
 insert into public.payment_accounts(display_name,account_type,business_name,till_number,created_by,updated_by) values('STAGING TEST ONLY','mpesa_till','TEST ONLY','999999',adm,adm) returning id into account;
 insert into public.payment_account_assignments(function_code,account_id,assigned_by) values('marketplace_orders',account,adm) on conflict(function_code) do update set account_id=excluded.account_id,assigned_by=excluded.assigned_by;
 perform set_config('request.jwt.claim.sub',seller::text,true);
 select jsonb_build_object('county_code',co.code,'sub_county_code',sc.code,'weight_min_kg',1,'weight_max_kg',2,'length_cm',20,'width_cm',10,'height_cm',10) into pk from public.kenya_counties co join public.kenya_subcounties sc on sc.county_code=co.code where co.is_active and sc.is_active limit 1;
 perform private.save_product_delivery_package(prod,pk);
 s:='{"fulfilment_type":"group_order","origin_type":"international","origin_country":"TEST"}';
 g:=jsonb_build_object('minimum_quantity',3,'maximum_quantity',4,'customer_unit_price_kes',100,'opening_at',now()-interval '1 day','closing_at',now()+interval '1 day','expected_delivery_from',current_date+4,'close_policy','deadline');
 r1:=public.seller_save_product_shipping(prod,s,g);camp:=(r1->>'campaign_id')::uuid;
 perform public.seller_set_group_delivery_lead_days(prod,4);
 perform set_config('request.jwt.claim.sub',adm::text,true);
 perform public.admin_review_group_campaign(camp,'approve','STAGING ONLY');
 perform set_config('request.jwt.claim.sub',c1::text,true);
 r1:=public.customer_reserve_group_order(camp,2);
 hold:=(r1->>'id')::uuid;
 insert into group_qa values('Configured official destination returned on reserve',case when r1->'destination'->>'id'=account::text then 'PASS' else 'FAIL' end);
 insert into group_qa values('Reserved quantity does not count toward MOQ',case when (select quantity_committed from public.group_order_campaigns where id=camp)=0 then 'PASS' else 'FAIL' end);
 insert into group_qa values('Reserve is idempotent',case when public.customer_reserve_group_order(camp,2)->>'id'=hold::text then 'PASS' else 'FAIL' end);
 insert into group_qa values('Cached v2 join blocked',pg_temp.expect_group_error(format('select public.customer_join_group_order_v2(%L,1,''till'',%L,%L)',camp,ref1,account),'reserve your units'));
 insert into group_qa values('Cached legacy join blocked',pg_temp.expect_group_error(format('select public.customer_join_group_order(%L,1,''till'',%L)',camp,ref1),'Refresh'));
 insert into group_qa values('Fractional quantity blocked',pg_temp.expect_group_error(format('select public.customer_reserve_group_order(%L,0.5)',camp),'whole number'));
 perform set_config('request.jwt.claim.sub',c2::text,true);
 insert into group_qa values('Unpaid hold protects the available units',pg_temp.expect_group_error(format('select public.customer_reserve_group_order(%L,3)',camp),'units remain'));
 insert into group_qa values('Foreign hold cannot be submitted',pg_temp.expect_group_error(format('select public.customer_submit_group_reservation_payment(%L,%L)',hold,ref1),'not found'));
 perform set_config('request.jwt.claim.sub',c1::text,true);
 r1:=public.customer_submit_group_reservation_payment(hold,ref1);p1:=(r1->>'participation_id')::uuid;
 r2:=public.customer_submit_group_reservation_payment(hold,lower(ref1));
 insert into group_qa values('Same claim retries idempotently',case when r2->>'participation_id'=p1::text then 'PASS' else 'FAIL' end);
 perform set_config('request.jwt.claim.sub',c2::text,true);
 insert into group_qa values('Reference reuse by second customer rejected',pg_temp.expect_group_error(format('select pg_temp.reserve_and_join(%L,1,%L)',camp,ref1),'already has a Group Order claim'));
 r2:=pg_temp.reserve_and_join(camp,1,ref2);p2:=(r2->>'participation_id')::uuid;
 insert into group_qa select 'Multi-customer MOQ preserved',case when quantity_committed=3 and participant_count=2 and status='moq_reached' then 'PASS' else 'FAIL' end from public.group_order_campaigns where id=camp;
 insert into group_qa values('Maximum quantity enforced',pg_temp.expect_group_error(format('select public.customer_reserve_group_order(%L,2)',camp),'units remain'));
 insert into group_qa values('Foreign participant hidden',case when not exists(select 1 from jsonb_array_elements(public.customer_list_group_orders()) x where x->>'participation_id'=p1::text) then 'PASS' else 'FAIL' end);
 insert into group_qa values('Foreign customer receipt denied',pg_temp.expect_group_error(format('select public.customer_confirm_group_receipt(%L)',p1),'not found'));
 insert into group_qa values('Early customer receipt denied',pg_temp.expect_group_error(format('select public.customer_confirm_group_receipt(%L)',p2),'ready-for-pickup'));
 perform set_config('request.jwt.claim.sub',seller::text,true);
 insert into group_qa values('Seller cannot prepare before approval',pg_temp.expect_group_error(format('select public.seller_update_group_order_status(%L,''seller_preparing'',null)',camp),'Admin must confirm'));
 insert into group_qa values('Campaign price locked',pg_temp.expect_group_error(format('select public.seller_save_product_shipping(%L,%L::jsonb,%L::jsonb)',prod,s,g||'{"customer_unit_price_kes":999}'),'locked'));
 perform set_config('request.jwt.claim.sub',adm::text,true);
 e1:=jsonb_build_object('reference',ref1,'amount',200,'till_number','999999','payer_phone','0700000001','received_at',now()-interval '1 minute','notes','STAGING ONLY');
 e2:=jsonb_build_object('reference',ref2,'amount',100,'till_number','999999','payer_phone','0700000002','received_at',now()-interval '1 minute','notes','STAGING ONLY');
 insert into group_qa values('Missing independent receipt denied',pg_temp.expect_group_error(format('select public.admin_review_group_order_payment(%L,''verify'',null)',p1),'exact amount'));
 insert into group_qa values('Wrong received amount denied',pg_temp.expect_group_error(format('select public.admin_review_group_order_payment(%L,''verify'',%L)',p1,e1||'{"amount":1}'),'exact amount'));
 insert into group_qa values('Wrong receiving Till denied',pg_temp.expect_group_error(format('select public.admin_review_group_order_payment(%L,''verify'',%L)',p1,e1||'{"till_number":"111111"}'),'exact amount'));
 insert into group_qa values('Unrelated reference denied',pg_temp.expect_group_error(format('select public.admin_review_group_order_payment(%L,''verify'',%L)',p1,e1||'{"reference":"QA-UNRELATED"}'),'exact amount'));
 perform public.admin_review_group_order_payment(p1,'verify',e1::text);
 insert into group_qa values('Duplicate proof denied',pg_temp.expect_group_error(format('select public.admin_review_group_order_payment(%L,''verify'',%L)',p2,e2||jsonb_build_object('reference',ref1)),'exact amount'));
 insert into group_qa values('Confirmation requires all proofs',pg_temp.expect_group_error(format('select public.admin_manage_group_order(%L,''confirm'',''80'',null)',camp),'Review all submitted'));
 perform public.admin_review_group_order_payment(p2,'verify',e2::text);
 insert into group_qa values('Deadline must close before confirm',pg_temp.expect_group_error(format('select public.admin_manage_group_order(%L,''confirm'',''80'',null)',camp),'Close the payment window'));
 perform public.admin_manage_group_order(camp,'close',null,null);
 perform set_config('request.jwt.claim.sub',c1::text,true);
 insert into group_qa values('Manual close blocks additional claims',pg_temp.expect_group_error(format('select public.customer_reserve_group_order(%L,1)',camp),'not currently accepting'));
 perform set_config('request.jwt.claim.sub',adm::text,true);
 insert into group_qa values('Invalid seller entitlement denied',pg_temp.expect_group_error(format('select public.admin_manage_group_order(%L,''confirm'',''101'',null)',camp),'Seller net amount'));
 before_balance:=private.partner_available_balance('seller',seller);
 perform public.admin_manage_group_order(camp,'confirm','80','STAGING ONLY');
 perform set_config('request.jwt.claim.sub',seller::text,true);
 perform public.seller_update_group_order_status(camp,'seller_preparing',null);
 perform public.seller_update_group_order_status(camp,'dispatched_origin',null);
 perform public.seller_update_group_order_status(camp,'in_transit',null);
 perform public.seller_update_group_order_status(camp,'arrived_destination',null);
 perform set_config('request.jwt.claim.sub',adm::text,true);
 perform public.admin_manage_group_order(camp,'at_sorting_center',null,null);
 perform public.admin_manage_group_order(camp,'out_for_delivery',null,null);
 perform public.admin_manage_group_order(camp,'ready_pickup',null,null);
 insert into group_qa values('No premature settlement',case when private.partner_available_balance('seller',seller)=before_balance then 'PASS' else 'FAIL' end);
 insert into group_qa values('Bulk completion before individual receipt blocked',pg_temp.expect_group_error(format('select public.admin_manage_group_order(%L,''delivered_collected'',null,null)',camp),'individually confirm'));
 perform set_config('request.jwt.claim.sub',c1::text,true);
 perform public.customer_confirm_group_receipt(p1);perform public.customer_confirm_group_receipt(p1);
 perform set_config('request.jwt.claim.sub',adm::text,true);
 insert into group_qa values('Partial receipt not enough',pg_temp.expect_group_error(format('select public.admin_manage_group_order(%L,''delivered_collected'',null,null)',camp),'individually confirm'));
 insert into group_qa values('Cancellation after any handover blocked',pg_temp.expect_group_error(format('select public.admin_manage_group_order(%L,''cancel'',null,null)',camp),'already confirmed receipt'));
 perform set_config('request.jwt.claim.sub',c2::text,true);
 perform public.customer_confirm_group_receipt(p2);
 perform set_config('request.jwt.claim.sub',adm::text,true);
 perform public.admin_manage_group_order(camp,'delivered_collected',null,null);
 insert into group_qa values('Exact group seller payable increase',case when private.partner_available_balance('seller',seller)=before_balance+240 then 'PASS' else 'FAIL' end);
 insert into group_qa values('Shared registry records both receipts',case when (select count(*) from private.marketplace_reconciled_references where record_id in(p1,p2) and payment_kind='group_payment')=2 then 'PASS' else 'FAIL' end);
 perform set_config('request.jwt.claim.sub',seller::text,true);
 insert into group_qa values('Group earnings in seller report',case when exists(select 1 from jsonb_array_elements(public.partner_get_earnings_report('seller')->'entries') x where x->>'source'='Group / Global Order' and (x->>'net_kes')::numeric in(80,160)) then 'PASS' else 'FAIL' end);
 g:=g||'{"minimum_quantity":10,"maximum_quantity":20}';
 r1:=public.seller_save_product_shipping(prod,s,g);camp:=(r1->>'campaign_id')::uuid;
 perform public.seller_set_group_delivery_lead_days(prod,4);
 perform set_config('request.jwt.claim.sub',adm::text,true);
 perform public.admin_review_group_campaign(camp,'approve','STAGING ONLY');
 perform set_config('request.jwt.claim.sub',c1::text,true);
 ref1:='QA-GROUP-2001';ref2:='QA-GROUP-2002';
 r1:=pg_temp.reserve_and_join(camp,1,ref1);p1:=(r1->>'participation_id')::uuid;
 perform set_config('request.jwt.claim.sub',c2::text,true);
 r2:=pg_temp.reserve_and_join(camp,1,ref2);p2:=(r2->>'participation_id')::uuid;
 late_hold:=(public.customer_reserve_group_order(camp,1)->>'id')::uuid;
 update private.group_order_payment_reservations set created_at=clock_timestamp()-interval '11 minutes',
   expires_at=clock_timestamp()-interval '1 minute' where id=late_hold;
 insert into group_qa values('Late payment report excluded from group quantities',case when
   public.customer_submit_group_reservation_payment(late_hold,'QA-GROUP-LATE')->>'status'='reported'
   and (select quantity_committed from public.group_order_campaigns where id=camp)=2 then 'PASS' else 'FAIL' end);
 insert into group_qa values('Customer cannot review late receipt',pg_temp.expect_group_error(
   format('select public.admin_review_group_payment_exception(%L,''verify'',''{}'')',late_hold),'permission'));
 perform set_config('request.jwt.claim.sub',adm::text,true);
 evidence:=jsonb_build_object('reference','QA-GROUP-LATE','amount',100,'till_number','999999','phone','0700000002','at',clock_timestamp());
 perform public.admin_review_group_payment_exception(late_hold,'verify',evidence);
 evidence:=evidence||jsonb_build_object('reference','QA-GROUP-LATE-REFUND');
 insert into group_qa values('Late refund cannot go to a different payer',pg_temp.expect_group_error(
   format('select public.admin_review_group_payment_exception(%L,''refund'',%L)',late_hold,evidence||'{"phone":"0700000001"}'),'original payer'));
 perform public.admin_review_group_payment_exception(late_hold,'refund',evidence);
 insert into group_qa values('Late refund reconciles independently of group participation',case when
   (select status from private.group_order_payment_reservations where id=late_hold)='refunded'
   and not exists(select 1 from public.group_order_participations where payment_reference='QA-GROUP-LATE')
   then 'PASS' else 'FAIL' end);
 perform set_config('request.jwt.claim.sub',adm::text,true);
 e1:=e1||jsonb_build_object('reference',ref1,'amount',100);e2:=e2||jsonb_build_object('reference',ref2,'amount',100);
 perform public.admin_review_group_order_payment(p1,'verify',e1::text);
 perform public.admin_manage_group_order(camp,'close',null,null);
 perform public.admin_review_group_order_payment(p2,'verify',e2::text);
 refund1:=jsonb_build_object('amount',100,'recipient_phone','0700000001','refunded_at',now());refund2:=jsonb_build_object('amount',100,'recipient_phone','0700000002','refunded_at',now());
 insert into group_qa values('Incorrect refund amount blocked',pg_temp.expect_group_error(format('select public.admin_complete_group_order_refund(%L,''QA-REFUND-1'',%L)',p1,refund1||'{"amount":99}'),'full verified amount'));
 insert into group_qa values('Incorrect recipient blocked',pg_temp.expect_group_error(format('select public.admin_complete_group_order_refund(%L,''QA-REFUND-1'',%L)',p1,refund1||'{"recipient_phone":"0700000002"}'),'original payer'));
 perform public.admin_complete_group_order_refund(p1,'QA-REFUND-1',refund1::text);
 insert into group_qa values('Repeat refund blocked',pg_temp.expect_group_error(format('select public.admin_complete_group_order_refund(%L,''QA-REFUND-2'',%L)',p1,refund1),'not eligible'));
 insert into group_qa values('Reused outgoing transfer blocked',pg_temp.expect_group_error(format('select public.admin_complete_group_order_refund(%L,''QA-REFUND-1'',%L)',p2,refund2),'already been reconciled'));
 perform public.admin_complete_group_order_refund(p2,'QA-REFUND-2',refund2::text);
 insert into group_qa select 'Failed MOQ closes only after all verified refunds',case when status='refunded' and refund_status='completed' then 'PASS' else 'FAIL' end from public.group_order_campaigns where id=camp;
 insert into group_qa values('Refunded group never adds seller earnings',case when private.partner_available_balance('seller',seller)=before_balance+240 then 'PASS' else 'FAIL' end);
end $$;
do $$begin if exists(select 1 from group_qa where result<>'PASS') then raise exception 'Group safety regression failure: %',(select string_agg(scenario||': '||result,'; ') from group_qa where result<>'PASS');end if;end$$;
select * from group_qa;
rollback;
