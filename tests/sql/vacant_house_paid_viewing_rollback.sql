-- Staging only. Synthetic data and all changes roll back.
begin;
insert into auth.users(id,email,created_at) values ('98000000-0000-4000-8000-000000000001','vhqa-admin@example.invalid',now()),('98000000-0000-4000-8000-000000000002','vhqa-tenant@example.invalid',now()),('98000000-0000-4000-8000-000000000003','vhqa-viewer1@example.invalid',now()),('98000000-0000-4000-8000-000000000004','vhqa-viewer2@example.invalid',now()),('98000000-0000-4000-8000-000000000005','vhqa-viewer3@example.invalid',now());
insert into public.admin_users(user_id,display_name,role,status) values('98000000-0000-4000-8000-000000000001','Synthetic property reviewer','super_admin','active');
insert into public.payment_accounts(id,display_name,account_type,paybill_number,account_number,status,created_by,updated_by) values('98000000-0000-4000-8000-000000000006','Synthetic stage-only viewing account','mpesa_paybill','999999','VH-QA','active','98000000-0000-4000-8000-000000000001','98000000-0000-4000-8000-000000000001');
insert into storage.objects(bucket_id,name) values ('vacant-house-public-media','98000000-0000-4000-8000-000000000002/qa-a/property.webp'),('vacant-house-public-media','98000000-0000-4000-8000-000000000002/qa-b/property.webp');
create temp table vh_results(step text,passed boolean);
create temp table vh_ids(kind text primary key,id uuid);
grant all on vh_results,vh_ids to authenticated;
create temp table vh_payload(payload jsonb);
insert into vh_payload values(jsonb_build_object('submitter_role','tenant','tenant_authorized',true,'submission_id','98000000-0000-4000-8000-000000000009','listing_purpose','rent','title','Synthetic Vacant Rental','house_type','bedsitter','monthly_rent_kes',3000,'deposit_kes',3000,'county','QA County','sub_county','QA Subcounty','area_estate','QA Estate','description','Synthetic stage-only property test; no real listing.','contact_name','QA Landlord','contact_phone','0000000000','exact_address','Synthetic exact address','contact_reveal_consent',true,'photo_paths',jsonb_build_array('98000000-0000-4000-8000-000000000002/qa-a/property.webp')));
grant select on vh_payload to authenticated;
set local role authenticated;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000001',true);
select public.admin_save_vacant_house_settings(true,true,50,300);
select public.admin_assign_payment_account('vacant_house_viewing','98000000-0000-4000-8000-000000000006');
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000002',true);
do $$begin
 begin perform public.customer_submit_vacant_house((select payload from vh_payload)||'{"tenant_authorized":false}'::jsonb);raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%landlord permission%' then raise;end if;end;
 insert into vh_results values('tenant without landlord authorization blocked',true);
 begin perform public.customer_submit_vacant_house((select payload from vh_payload)||jsonb_build_object('photo_paths',jsonb_build_array('98000000-0000-4000-8000-000000000002/absent.webp')));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%photo path%' then raise;end if;end;
 insert into vh_results values('nonexistent uploaded image rejected',true);
end $$;
insert into vh_ids select 'listing',(public.customer_submit_vacant_house((select payload from vh_payload))->>'listing_id')::uuid;
do $$begin
 if (public.customer_submit_vacant_house((select payload from vh_payload))->>'listing_id')::uuid is distinct from (select id from vh_ids where kind='listing') then raise exception 'Retry duplicated listing';end if;
 if exists(select 1 from public.public_list_vacant_houses(null,null,null,null,null) where id=(select id from vh_ids where kind='listing')) then raise exception 'Pending listing public';end if;
 insert into vh_results values('same uploaded draft retries without duplicate; pending listing stays hidden',true);
end $$;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000001',true);
select public.admin_review_vacant_house_listing((select id from vh_ids where kind='listing'),'approve');
reset role;
do $$begin
 if (select voucher_pending_kes from public.vacant_house_listings where id=(select id from vh_ids where kind='listing'))<>50 or (select count(*) from public.wallet_shopping_rewards where user_id='98000000-0000-4000-8000-000000000002')<>0 then raise exception 'Approval incorrectly issued voucher';end if;
 if not exists(select 1 from public.public_list_vacant_houses(null,null,null,null,null) where id=(select id from vh_ids where kind='listing')) then raise exception 'Approved rental not public';end if;
 insert into vh_results values('approved tenant listing public and pending voucher, no reward on approval',true);
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000002',true);
do $$begin
 begin perform public.customer_get_vacant_house_access_quote((select id from vh_ids where kind='listing'));raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%own this property%' then raise;end if;end;
 begin perform public.customer_submit_vacant_house_viewing_request((select id from vh_ids where kind='listing'),'QAVIEW0001');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%own this house%' then raise;end if;end;
 insert into vh_results values('tenant cannot pay own viewing to earn voucher',true);
end $$;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000003',true);
insert into vh_ids select 'first',(public.customer_submit_vacant_house_viewing_request((select id from vh_ids where kind='listing'),'QAVIEW0001 confirmed KSh300')->>'request_id')::uuid;
do $$declare d jsonb;begin
 select public.customer_get_my_vacant_house_viewing_requests()->0 into d;
 if d->>'contact_phone' is not null or d->>'exact_address' is not null then raise exception 'Unverified viewer saw private details';end if;
 begin perform public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='first'),'verify','Payment notification reference: QAVIEW0001');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%permission required%' then raise;end if;end;
 insert into vh_results values('pending viewing private details and admin approval protected',true);
end $$;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='first'),'verify',E'Payment notification reference: QAVIEW0001\nVerified received amount (KSh): 299\nPayment recipient verified: yes');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%exact transaction code%' then raise;end if;end;
 begin perform public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='first'),'verify',E'Payment notification reference: QAVIEW0002\nVerified received amount (KSh): 300\nPayment recipient verified: yes');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%exact transaction code%' then raise;end if;end;
 insert into vh_results values('incorrect fee or code cannot unlock access or voucher',true);
end $$;
select public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='first'),'verify',E'Payment notification reference: QAVIEW0001\nVerified received amount (KSh): 300.00\nPayment recipient verified: yes');
reset role;
do $$begin
 if (select voucher_amount_kes from public.vacant_house_listings where id=(select id from vh_ids where kind='listing'))<>50 or (select voucher_pending_kes from public.vacant_house_listings where id=(select id from vh_ids where kind='listing'))<>0 or (select count(*) from public.wallet_shopping_rewards where user_id='98000000-0000-4000-8000-000000000002' and credit_source='vacant_house_submission')<>1 or (select private.available_reward_points('98000000-0000-4000-8000-000000000002'))<>50 then raise exception 'Voucher missing';end if;
 if exists(select 1 from public.wallet_ledger_entries where user_id='98000000-0000-4000-8000-000000000002' and entry_type<>'shopping_reward') then raise exception 'Voucher was not isolated from cash';end if;
 insert into vh_results values('verified paid viewing credited KSh50 usable noncash reward once',true);
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000003',true);
do $$begin
 if public.customer_get_my_vacant_house_viewing_requests()->0->>'contact_phone' is null then raise exception 'Verified viewer still locked';end if;
 insert into vh_results values('verified payer unlocks own exact location and contact',true);
end $$;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000004',true);
insert into vh_ids select 'second',(public.customer_submit_vacant_house_viewing_request((select id from vh_ids where kind='listing'),'qaview0001')->>'request_id')::uuid;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000001',true);
do $$begin
 begin perform public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='second'),'verify',E'Payment notification reference: QAVIEW0001\nVerified received amount (KSh): 300\nPayment recipient verified: yes');raise exception 'UNEXPECTED';exception when others then if sqlerrm='UNEXPECTED' or sqlerrm not like '%already reconciled%' then raise;end if;end;
 insert into vh_results values('duplicate paid viewing reference across customers rejected',true);
end $$;
select public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='second'),'reject','Duplicate reference; resubmit a valid transaction');
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000004',true);
select public.customer_submit_vacant_house_viewing_request((select id from vh_ids where kind='listing'),'QAVIEW0002');
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000001',true);
select public.admin_review_vacant_house_viewing_payment((select id from vh_ids where kind='second'),'verify',E'Payment notification reference: QAVIEW0002\nVerified received amount (KSh): 300\nPayment recipient verified: yes');
reset role;
do $$begin
 if (select count(*) from public.wallet_shopping_rewards where user_id='98000000-0000-4000-8000-000000000002' and credit_source='vacant_house_submission')<>1 then raise exception 'Duplicate voucher credited';end if;
 insert into vh_results values('second distinct payer unlocks access but cannot duplicate voucher',true);
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000002',true);
insert into vh_ids select 'free_listing',(public.customer_submit_vacant_house((select payload from vh_payload)||jsonb_build_object('submission_id','98000000-0000-4000-8000-000000000010','title','Second synthetic rental','photo_paths',jsonb_build_array('98000000-0000-4000-8000-000000000002/qa-b/property.webp')))->>'listing_id')::uuid;
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000001',true);
select public.admin_review_vacant_house_listing((select id from vh_ids where kind='free_listing'),'approve');
select public.admin_save_vacant_house_settings(true,true,50,0);
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000005',true);
select public.customer_submit_vacant_house_viewing_request((select id from vh_ids where kind='free_listing'),'');
reset role;
do $$begin
 if (select voucher_pending_kes from public.vacant_house_listings where id=(select id from vh_ids where kind='free_listing'))<>50 or (select count(*) from public.wallet_shopping_rewards where user_id='98000000-0000-4000-8000-000000000002')<>1 then raise exception 'Free viewing created reward';end if;
 insert into vh_results values('waived viewing fee never earns voucher',true);
end $$;
insert into public.marketplace_orders(id,order_reference,customer_id,receiver_name,contact_number,delivery_zone,items_subtotal_kes,grand_total_kes,payment_method,external_amount_due_kes) values('98000000-0000-4000-8000-000000000007','VH-QA-SHOP-001','98000000-0000-4000-8000-000000000002','QA Receiver','0000000000','pickup',200,200,'till',200);
select set_config('request.jwt.claim.sub','98000000-0000-4000-8000-000000000002',true);
do $$declare r jsonb;begin
 r:=private.apply_reward_points_to_marketplace_order('98000000-0000-4000-8000-000000000007',true);
 if (r->>'shopping_voucher_applied_kes')::numeric<>50 or (r->>'external_amount_due_kes')::numeric<>150 or private.available_reward_points('98000000-0000-4000-8000-000000000002')<>0 then raise exception 'Voucher redemption mismatch: %',r;end if;
 insert into vh_results values('tenant voucher redeemable at checkout KSh200 order minus KSh50 = KSh150',true);
end $$;
select * from vh_results;
rollback;