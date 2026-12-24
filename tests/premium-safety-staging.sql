-- STAGING ONLY. Synthetic UUIDs and metadata, no actual image, money, SMS or email.
-- A subtransaction is always rolled back.
do $test$
declare
 c uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); stranger uuid:=gen_random_uuid(); trial uuid:=gen_random_uuid();
 rq uuid:=gen_random_uuid(); cp uuid; pp uuid; pl uuid; ref text:=substr(replace(gen_random_uuid()::text,'-',''),1,16);
 image_path text; chat_path text; pending_path text; denied boolean; got int;
begin
 begin
  if has_function_privilege('authenticated','public.premium_partner_update_public_profile(text,text,integer,text,text,text,text,boolean,text[])','execute')
    or has_function_privilege('authenticated','public.premium_partner_replace_media(text,text)','execute')
    or has_function_privilege('anon','public.premium_partner_replace_media(text,text)','execute') then raise exception 'legacy edit still exposed'; end if;
  if exists(select 1 from storage.buckets where id in ('premium-profile-media','premium-chat-media','premium-verification') and public) then raise exception 'premium storage public';end if;
  insert into auth.users(id,email,raw_app_meta_data,raw_user_meta_data) values(c,'qa-prem-c-'||ref||'@example.invalid','{}','{}'),(p,'qa-prem-p-'||ref||'@example.invalid','{}','{}'),(stranger,'qa-prem-s-'||ref||'@example.invalid','{}','{}'),(trial,'qa-prem-t-'||ref||'@example.invalid','{}','{}');
  image_path:=p::text||'/qa.jpg';chat_path:=c::text||'/'||rq::text||'/qa.jpg';pending_path:=p::text||'/pending.jpg';
  insert into public.premium_profiles(user_id,display_name,profile_picture_path,gender,general_location,about,application_status,is_available) values(p,'QA profile',image_path,'Example','Test town','Synthetic profile for security tests','approved',true);
  insert into public.premium_profile_details(user_id,orientation,age) values(p,'Example',30);
  insert into public.premium_identity_details(user_id,real_name,id_number,phone,id_document_path,age_consent,responsibility_consent,privacy_consent)
    values(p,'Synthetic QA','QA'||ref,'+254700000001',p||'/qa.pdf',true,true,true);
  insert into public.premium_customers(user_id,location,profile_picture_path,sex,age,application_status) values(c,'Test town',c||'/qa.jpg','Example',30,'approved'),(trial,'Test town',trial||'/qa.jpg','Example',30,'submitted');
  insert into public.premium_customer_private_details(user_id,real_name,id_number,phone,id_document_path,age_consent,responsibility_consent,privacy_consent)
    values(c,'Synthetic QA','C'||ref,'+254700000002',c||'/qa.pdf',true,true,true),(trial,'Synthetic QA','T'||ref,'+254700000003',null,true,true,true);
  perform set_config('request.jwt.claim.sub',trial::text,true);
  denied:=false;begin update public.premium_customers set application_status='approved' where user_id=trial;exception when others then if sqlerrm like '%Verify the adult customer%' then denied:=true;else raise;end if;end;
  if not denied then raise exception 'approval without age document allowed';end if;
  insert into storage.objects(bucket_id,name,owner_id) values('premium-profile-media',image_path,p::text),('premium-profile-media',pending_path,p::text),('premium-profile-media',c||'/qa.jpg',c::text),('premium-chat-media',chat_path,c::text),('premium-verification',p||'/qa.pdf',p::text),('premium-verification',c||'/qa.pdf',c::text);
  insert into public.partner_profile_change_requests(partner_type,partner_id,payload,status) values('premium',p,jsonb_build_object('profile_picture_path',pending_path,'gallery_paths','[]'::jsonb),'submitted');
  if not private.premium_profile_media_referenced(image_path) or not private.premium_profile_media_referenced(pending_path) or private.premium_profile_media_referenced(p||'/unused.jpg') then raise exception 'media reference guard incorrect';end if;
  insert into public.premium_plans(code,name,description,amount_kes,duration_hours,is_active) values('qa_'||ref,'QA plan','Synthetic stage-only fixture',300,24,true) returning id into pl;
  insert into public.partner_subscription_settings(partner_type,monthly_amount_kes,yearly_amount_kes,extra_acceptance_amount_kes,customer_extra_meetup_amount_kes) values('premium',500,5000,200,200) on conflict(partner_type) do nothing;
  perform set_config('request.jwt.claim.sub',c::text,true);
  insert into public.premium_membership_payments(user_id,plan_id,payment_reference) values(c,pl,'QA-C-'||ref) returning id into cp;
  insert into public.premium_memberships(user_id,plan_id,last_payment_id,membership_status,starts_at,ends_at) values(c,pl,cp,'active',now()-interval '1 day',now()+interval '1 day');
  perform set_config('request.jwt.claim.sub',p::text,true);
  insert into public.partner_billing_payments(user_id,partner_type,payment_kind,billing_period,unit_amount_kes,payment_reference) values(p,'premium','subscription','monthly',500,'QA-P-'||ref) returning id into pp;
  insert into public.partner_subscriptions(user_id,partner_type,last_payment_id,subscription_status,starts_at,ends_at) values(p,'premium',pp,'active',now()-interval '1 day',now()+interval '1 day');
  insert into public.premium_access_consents(user_id,age_confirmed,responsibility_confirmed) values(c,true,true);
  insert into public.premium_meetup_requests(id,profile_user_id,customer_id,status) values(rq,p,c,'accepted');
  insert into public.premium_chat_messages(request_id,sender_id,sender_role,body,photo_path) values(rq,c,'customer','Synthetic test only',chat_path);
  perform set_config('request.jwt.claim.sub',c::text,true);
  if not private.premium_chat_access_allowed(rq) or not private.current_user_can_read_premium_chat_media(chat_path) then raise exception 'active participant blocked';end if;
  select count(*) into got from public.premium_customer_profile_directory() where profile_user_id=p;
  if got<>1 then raise exception 'active approved profile absent';end if;
  perform set_config('request.jwt.claim.sub',stranger::text,true);
  if private.premium_chat_access_allowed(rq) or private.current_user_can_read_premium_chat_media(chat_path) then raise exception 'nonparticipant allowed';end if;
  perform set_config('request.jwt.claim.sub',p::text,true);
  if not private.premium_chat_access_allowed(rq) then raise exception 'active partner blocked';end if;
  update public.premium_memberships set ends_at=now()-interval '1 second' where user_id=c;
  if private.premium_chat_access_allowed(rq) or private.current_user_can_read_premium_chat_media(chat_path) then raise exception 'expired customer chat accessible';end if;
  select count(*) into got from public.premium_partner_list_meetup_requests() where request_id=rq and customer_phone is not null;
  if got<>0 then raise exception 'expired customer contact exposed';end if;
  update public.premium_memberships set ends_at=now()+interval '1 day' where user_id=c;
  update public.partner_subscriptions set ends_at=now()-interval '1 second' where user_id=p and partner_type='premium';
  perform set_config('request.jwt.claim.sub',c::text,true);
  if private.premium_chat_access_allowed(rq) or private.current_user_can_read_premium_chat_media(chat_path) or private.current_user_can_read_premium_profile_media(image_path,p::text) then raise exception 'expired partner media/chat exposed';end if;
  select count(*) into got from public.premium_customer_profile_directory() where profile_user_id=p;
  if got<>0 then raise exception 'expired partner listed';end if;
  denied:=false;begin perform public.premium_open_chat(rq);exception when others then if sqlerrm like '%Premium conversation paused%' then denied:=true;else raise;end if;end;
  if not denied then raise exception 'expired conversation opened';end if;
  raise sqlstate 'ZX001' using message='All synthetic checks passed; rollback';
 exception when sqlstate 'ZX001' then null;
 end;
end $test$;
select 'PASS: approval guard, private media, legacy mutation denial, ownership and expiry gates; synthetic fixtures rolled back' result;