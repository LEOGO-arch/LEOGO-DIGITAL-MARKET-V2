-- STAGING ONLY: invoke with project_id uxikemfrzqatsbqutida. Never production.
-- Creates only a new UUID-namespaced fixture cohort; no existing user is edited.
-- The returned password is ephemeral. Store the result in an ignored mode-0600 file.
-- Shipping pricing routes are deliberately never activated by this fixture.
do $fixture$
declare
 v_run text:='QA418-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
 v_password text:=encode(extensions.gen_random_bytes(24),'hex');
 v_roles jsonb:='{}'; v_role text; v_id uuid; v_seller uuid; v_admin uuid;
 v_bill uuid:=gen_random_uuid(); v_product uuid:=gen_random_uuid();
 v_center_a uuid:=gen_random_uuid(); v_center_b uuid:=gen_random_uuid();
 v_station uuid:=gen_random_uuid(); v_account uuid:=gen_random_uuid(); v_category uuid;
begin
 select id into v_category from public.product_categories where is_active limit 1;
 if v_category is null then raise exception 'Fixture requires existing active category'; end if;
 foreach v_role in array array['admin','seller','customer','rider','sorter_a','sorter_b','pickup','outsider'] loop
  v_id:=gen_random_uuid();
  insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,
    raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,recovery_token,
    email_change,email_change_token_new,email_change_token_current,phone_change,phone_change_token,reauthentication_token)
  values(v_id,'00000000-0000-0000-0000-000000000000','authenticated','authenticated',
    lower(v_run||'-'||v_role)||'@example.invalid',extensions.crypt(v_password,extensions.gen_salt('bf')),
    now(),jsonb_build_object('provider','email','providers',jsonb_build_array('email'),'qa_fixture',v_run),
    jsonb_build_object('full_name',v_run||' '||v_role),now(),now(),'','','','','','','','');
  insert into auth.identities(id,user_id,provider,provider_id,identity_data,created_at,updated_at)
  values(gen_random_uuid(),v_id,'email',v_id::text,jsonb_build_object('sub',v_id,'email',lower(v_run||'-'||v_role)||'@example.invalid','email_verified',true),now(),now());
  v_roles:=v_roles||jsonb_build_object(v_role,jsonb_build_object('id',v_id,'email',lower(v_run||'-'||v_role)||'@example.invalid'));
 end loop;
 v_seller:=(v_roles->'seller'->>'id')::uuid;v_admin:=(v_roles->'admin'->>'id')::uuid;
 insert into public.admin_users(user_id,display_name,role,status) values(v_admin,v_run||' Admin','super_admin','active');
 insert into public.seller_accounts(user_id,business_name,owner_name,id_number,phone,county,sub_county,
   county_code,sub_county_code,town,location_details,application_status,approved_by)
 values(v_seller,v_run||' Fixture Seller',v_run||' Seller','QA41800001','+254700000418','Nairobi','Westlands','KE047','KE047274','QA Fixture Town',v_run||' isolated staging only','approved',v_admin);
 insert into public.customer_profiles(user_id,full_name,phone,county,sub_county,county_code,sub_county_code,estate)
 values((v_roles->'customer'->>'id')::uuid,v_run||' Customer','+254700000419','Nairobi','Westlands','KE047','KE047274',v_run||' Estate');
 insert into public.partner_billing_payments(id,user_id,partner_type,payment_kind,billing_period,unit_amount_kes,payment_reference,payment_status,reviewed_by)
 values(v_bill,v_seller,'seller','subscription','monthly',1,v_run||'-SUB','confirmed',v_admin);
 insert into public.partner_subscriptions(user_id,partner_type,last_payment_id,subscription_status,starts_at,ends_at)
 values(v_seller,'seller',v_bill,'active',now(),now()+interval '2 days');
 insert into public.seller_products(id,seller_id,product_name,price_kes,leogo_price_kes,quantity_available,measurement_unit,
   product_details,main_image_path,category_id,product_approval_status,listing_status)
 values(v_product,v_seller,v_run||' Package Product',100,120,1000,'piece',v_run||' isolated staging shipping fixture only',v_seller::text||'/qa418-product.jpg',v_category,'approved','active');
 insert into public.product_delivery_packages(product_id,seller_id,county_code,sub_county_code,weight_min_kg,weight_max_kg,length_cm,width_cm,height_cm)
 values(v_product,v_seller,'KE047','KE047274',1,2,10,10,10);
 insert into public.leogo_staff(user_id,display_name,staff_role,status,county_code,sub_county_code)
 values((v_roles->'rider'->>'id')::uuid,v_run||' Rider','rider','active','KE047','KE047274'),
 ((v_roles->'sorter_a'->>'id')::uuid,v_run||' Sorter A','operations','active','KE047','KE047274'),
 ((v_roles->'sorter_b'->>'id')::uuid,v_run||' Sorter B','operations','active','KE047','KE047274');
 insert into public.sorting_centers(id,center_code,center_name,center_type,county,county_code,sub_county,sub_county_code,town,physical_address,created_by)
 values(v_center_a,v_run||'-A',v_run||' Origin','local_town','Nairobi','KE047','Westlands','KE047274','QA Fixture Town',v_run||' Origin staging fixture',v_admin),
 (v_center_b,v_run||'-B',v_run||' Destination','local_town','Nairobi','KE047','Westlands','KE047274','QA Fixture Town',v_run||' Destination staging fixture',v_admin);
 insert into public.sorting_center_staff(center_id,user_id,role,assigned_by)
 select c,u,'manager',v_admin from unnest(array[v_center_a,v_center_b]) c cross join unnest(array[(v_roles->'sorter_a'->>'id')::uuid,(v_roles->'sorter_b'->>'id')::uuid]) u;
 -- A custody route for fixtures only, unrelated to delivery_pricing_routes.
 insert into public.sorting_center_routes(origin_center_id,destination_center_id) values(v_center_a,v_center_b);
 insert into public.pickup_stations(id,station_name,county,sub_county,town,address_line,shipping_fee_kes,service_fee_percent)
 values(v_station,v_run||' Pickup','Nairobi','Westlands','QA Fixture Town',v_run||' staging pickup only',50,2.5);
 insert into public.pickup_station_partner_accounts(user_id,pickup_station_id,display_name,status,assigned_by)
 values((v_roles->'pickup'->>'id')::uuid,v_station,v_run||' Partner','active',v_admin);
 insert into public.seller_settlement_accounts(id,seller_id,account_type,account_name,phone_number,status,is_primary,reviewed_by)
 values(v_account,v_seller,'mpesa_mobile',v_run||' Simulated Payee','+254700000418','approved',true,v_admin);
 perform set_config('qa418.manifest',jsonb_build_object('project_ref','uxikemfrzqatsbqutida','run',v_run,'password',v_password,
  'roles',v_roles,'product_id',v_product,'origin_center_id',v_center_a,'destination_center_id',v_center_b,
  'pickup_station_id',v_station,'settlement_account_id',v_account,'billing_id',v_bill)::text,false);
end $fixture$;
select current_setting('qa418.manifest')::jsonb fixture;
