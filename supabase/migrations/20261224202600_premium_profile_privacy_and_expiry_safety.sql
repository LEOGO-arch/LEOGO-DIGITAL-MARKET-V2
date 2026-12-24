-- Premium profile moderation, privacy, entitlement and registration safety.
-- Existing records, prices, requests and payment history are preserved.
-- Legacy direct edits bypass the reviewed profile-change route; keep implementations
-- for historical migrations but make them inaccessible to client roles.
revoke execute on function public.premium_partner_update_public_profile(text,text,integer,text,text,text,text,boolean,text[]) from public, anon, authenticated;
revoke execute on function public.premium_partner_replace_media(text,text) from public, anon, authenticated;

create or replace function private.premium_profile_media_referenced(p_path text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.premium_profiles where profile_picture_path=p_path)
 or exists(select 1 from public.premium_profile_gallery where media_path=p_path)
 or exists(select 1 from public.premium_customers where profile_picture_path=p_path)
 or exists(select 1 from public.partner_profile_change_requests where partner_type='premium' and status in ('submitted','under_review','changes_requested')
 and ((payload->>'profile_picture_path')=p_path or (coalesce(payload->'gallery_paths','[]'::jsonb) ? p_path)));
$$;
revoke all on function private.premium_profile_media_referenced(text) from public, anon, authenticated;
grant execute on function private.premium_profile_media_referenced(text) to authenticated;

alter policy premium_profile_media_delete_own on storage.objects using (
 bucket_id='premium-profile-media' and owner_id=auth.uid()::text and (storage.foldername(name))[1]=auth.uid()::text
 and not private.premium_profile_media_referenced(name));
alter policy premium_profile_media_update_own on storage.objects using (
 bucket_id='premium-profile-media' and owner_id=auth.uid()::text and (storage.foldername(name))[1]=auth.uid()::text
 and not private.premium_profile_media_referenced(name)) with check (
 bucket_id='premium-profile-media' and owner_id=auth.uid()::text and (storage.foldername(name))[1]=auth.uid()::text
 and not private.premium_profile_media_referenced(name));

create or replace function private.premium_owned_media_exists(p_user uuid,p_bucket text,p_path text) returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce((auth.uid()=p_user or private.is_leogo_admin('approvals.manage')) and
 p_bucket in ('premium-profile-media','premium-verification') and
 p_path like p_user::text||'/%' and exists(select 1 from storage.objects o
 where o.bucket_id=p_bucket and o.name=p_path and o.owner_id=p_user::text),false);
$$;
revoke all on function private.premium_owned_media_exists(uuid,text,text) from public, anon, authenticated;
grant execute on function private.premium_owned_media_exists(uuid,text,text) to authenticated;

-- New approvals require private identity evidence; existing approvals/payments are not rewritten.
create or replace function private.enforce_premium_age_approval() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.application_status<>'approved' or (tg_op='UPDATE' and old.application_status='approved') then return new; end if;
 if tg_table_name='premium_customers' then
   if not exists(select 1 from public.premium_customer_private_details i
     where i.user_id=new.user_id and i.age_consent and i.responsibility_consent and i.privacy_consent
       and private.premium_owned_media_exists(new.user_id,'premium-verification',i.id_document_path)
       and new.age between 18 and 100) then
     raise exception 'Verify the adult customer identity document and consent before approval';
   end if;
 else
   if not exists(select 1 from public.premium_identity_details i join public.premium_profile_details d on d.user_id=i.user_id
     where i.user_id=new.user_id and i.age_consent and i.responsibility_consent and i.privacy_consent
       and d.age between 18 and 100
       and private.premium_owned_media_exists(new.user_id,'premium-verification',i.id_document_path)) then
     raise exception 'Verify the adult partner identity document and consent before approval';
   end if;
 end if;
 if not private.premium_owned_media_exists(new.user_id,'premium-profile-media',new.profile_picture_path) then
   raise exception 'Verify the profile photo before approval';
 end if;
 if tg_table_name='premium_profiles' and exists(select 1 from public.premium_profile_gallery g where g.user_id=new.user_id and
     not private.premium_owned_media_exists(new.user_id,'premium-profile-media',g.media_path)) then
   raise exception 'Verify profile gallery photos before approval';
 end if;
 return new;
end
$$;
revoke all on function private.enforce_premium_age_approval() from public, anon, authenticated;
create trigger premium_customer_age_approval_guard before update of application_status on public.premium_customers
for each row execute function private.enforce_premium_age_approval();
create trigger premium_partner_age_approval_guard before update of application_status on public.premium_profiles
for each row execute function private.enforce_premium_age_approval();
CREATE OR REPLACE FUNCTION public.submit_premium_customer_application(p_location text, p_profile_picture_path text, p_sex text, p_age integer, p_real_name text, p_id_number text, p_phone text, p_passport_photo_path text DEFAULT NULL::text, p_id_document_path text DEFAULT NULL::text, p_plan_id uuid DEFAULT NULL::uuid, p_payment_reference text DEFAULT NULL::text, p_age_consent boolean DEFAULT false, p_responsibility_consent boolean DEFAULT false, p_privacy_consent boolean DEFAULT false)
 RETURNS public.premium_customers
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_existing_status text;
  v_customer public.premium_customers;
begin
  if v_uid is null then
    raise exception 'Authentication is required.';
  end if;

  if p_age is null or p_age not between 18 and 100 then
    raise exception 'Premium Customer accounts are for adults aged 18 or older.';
  end if;

  if not coalesce(p_age_consent and p_responsibility_consent and p_privacy_consent,false) then
    raise exception 'All required Premium Customer consents must be accepted.';
  end if;

  if not private.premium_owned_media_exists(v_uid,'premium-profile-media',p_profile_picture_path) then
    raise exception 'Upload your own profile photo before submitting';
  end if;
  if not private.premium_owned_media_exists(v_uid,'premium-verification',p_id_document_path) then
    raise exception 'Upload your private identity document for adult age verification';
  end if;
  if nullif(btrim(coalesce(p_passport_photo_path,'')),'') is not null and not private.premium_owned_media_exists(v_uid,'premium-verification',p_passport_photo_path) then
    raise exception 'Upload your own private passport photo';
  end if;
  if (p_plan_id is null) <> (nullif(trim(p_payment_reference), '') is null) then
    raise exception 'Choose both a Premium plan and its payment reference, or choose neither.';
  end if;

  select application_status into v_existing_status
  from public.premium_customers
  where user_id = v_uid;

  if v_existing_status is not null
     and v_existing_status not in ('draft','changes_requested','rejected') then
    raise exception 'This Premium Customer application is already locked for review.';
  end if;

  insert into public.premium_customers (
    user_id, location, profile_picture_path, sex, age,
    application_status, submitted_at, approved_at, updated_at
  ) values (
    v_uid, trim(p_location), p_profile_picture_path, trim(p_sex), p_age,
    'draft', null, null, now()
  )
  on conflict (user_id) do update set
    location = excluded.location,
    profile_picture_path = excluded.profile_picture_path,
    sex = excluded.sex,
    age = excluded.age,
    application_status = 'draft',
    submitted_at = null,
    approved_at = null,
    updated_at = now();

  insert into public.premium_customer_private_details (
    user_id, real_name, id_number, phone, passport_photo_path, id_document_path,
    age_consent, responsibility_consent, privacy_consent, updated_at
  ) values (
    v_uid, trim(p_real_name), upper(trim(p_id_number)), p_phone,
    nullif(trim(p_passport_photo_path), ''), nullif(trim(p_id_document_path), ''),
    p_age_consent, p_responsibility_consent, p_privacy_consent, now()
  )
  on conflict (user_id) do update set
    real_name = excluded.real_name,
    id_number = excluded.id_number,
    phone = excluded.phone,
    passport_photo_path = excluded.passport_photo_path,
    id_document_path = excluded.id_document_path,
    age_consent = excluded.age_consent,
    responsibility_consent = excluded.responsibility_consent,
    privacy_consent = excluded.privacy_consent,
    updated_at = now();

  update public.premium_customers
  set application_status = 'submitted', submitted_at = now(), updated_at = now()
  where user_id = v_uid
  returning * into v_customer;

  if p_plan_id is not null then
    insert into public.premium_membership_payments (
      user_id, plan_id, payment_reference
    ) values (
      v_uid, p_plan_id, trim(p_payment_reference)
    );
  end if;

  return v_customer;
end;
$function$;
CREATE OR REPLACE FUNCTION public.submit_premium_partner_profile(p_display_name text, p_profile_picture_path text, p_gender text, p_general_location text, p_about text, p_orientation text, p_age integer, p_real_name text, p_id_number text, p_phone text, p_id_document_path text, p_gallery_paths text[], p_age_consent boolean, p_responsibility_consent boolean, p_privacy_consent boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_existing_status text;
  v_phone text;
  v_gallery text[];
  v_path text;
  v_index integer:=0;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select application_status into v_existing_status
  from public.premium_profiles
  where user_id=v_uid
  for update;

  if v_existing_status is not null
     and v_existing_status not in ('draft','changes_requested','rejected') then
    raise exception 'This Premium Profile application is not currently editable';
  end if;

  if char_length(btrim(coalesce(p_display_name,''))) not between 2 and 50 then
    raise exception 'Display name must be 2 to 50 characters';
  end if;
  if char_length(btrim(coalesce(p_profile_picture_path,''))) not between 3 and 500 then
    raise exception 'Profile picture is required';
  end if;
  if char_length(btrim(coalesce(p_gender,''))) not between 2 and 40 then
    raise exception 'Choose a valid gender';
  end if;
  if char_length(btrim(coalesce(p_general_location,''))) not between 2 and 100 then
    raise exception 'Enter your general location';
  end if;
  if char_length(btrim(coalesce(p_about,''))) not between 20 and 1000 then
    raise exception 'About must be between 20 and 1000 characters';
  end if;
  if char_length(btrim(coalesce(p_orientation,''))) not between 2 and 60 then
    raise exception 'Enter a valid orientation';
  end if;
  if p_age is null or p_age<18 or p_age>100 then
    raise exception 'Premium Profiles are for adults aged 18 or older';
  end if;
  if char_length(btrim(coalesce(p_real_name,''))) not between 2 and 120 then
    raise exception 'Enter your real name';
  end if;
  if upper(btrim(coalesce(p_id_number,''))) !~ '^[A-Z0-9-]{5,20}$' then
    raise exception 'Enter a valid ID or identification number';
  end if;

  v_phone:=regexp_replace(btrim(coalesce(p_phone,'')),'[^0-9+]','','g');
  if v_phone~'^0[17][0-9]{8}$' then v_phone:='+254'||substr(v_phone,2);
  elsif v_phone~'^254[17][0-9]{8}$' then v_phone:='+'||v_phone;
  elsif v_phone~'^[17][0-9]{8}$' then v_phone:='+254'||v_phone;
  end if;
  if v_phone!~'^[+]254[17][0-9]{8}$' then
    raise exception 'Enter a valid Kenyan phone number in +254 format';
  end if;

  if char_length(btrim(coalesce(p_id_document_path,''))) not between 3 and 500 then
    raise exception 'Identification document is required';
  end if;
  if not coalesce(p_age_consent,false)
     or not coalesce(p_responsibility_consent,false)
     or not coalesce(p_privacy_consent,false) then
    raise exception 'All Premium Profile consent confirmations are required';
  end if;

  if not private.premium_owned_media_exists(v_uid,'premium-profile-media',p_profile_picture_path) then raise exception 'Upload your own profile photo'; end if;
  if not private.premium_owned_media_exists(v_uid,'premium-verification',p_id_document_path) then raise exception 'Upload your own private identity document'; end if;
  v_gallery:=coalesce(p_gallery_paths,array[]::text[]);
  if cardinality(v_gallery)>3 then raise exception 'Maximum 3 gallery photos allowed'; end if;
  if exists(select 1 from unnest(v_gallery) as x(path) where nullif(btrim(path),'') is not null and not private.premium_owned_media_exists(v_uid,'premium-profile-media',path)) then raise exception 'Upload your own gallery photos'; end if;

  insert into public.premium_profiles(
    user_id,display_name,profile_picture_path,gender,general_location,about,
    application_status,submitted_at,approved_at,is_available,created_at,updated_at
  ) values(
    v_uid,btrim(p_display_name),btrim(p_profile_picture_path),btrim(p_gender),
    btrim(p_general_location),btrim(p_about),'submitted',now(),null,false,now(),now()
  )
  on conflict(user_id) do update set
    display_name=excluded.display_name,
    profile_picture_path=excluded.profile_picture_path,
    gender=excluded.gender,
    general_location=excluded.general_location,
    about=excluded.about,
    application_status='submitted',
    submitted_at=now(),
    approved_at=null,
    is_available=false,
    updated_at=now();

  insert into public.premium_profile_details(user_id,orientation,age,created_at,updated_at)
  values(v_uid,btrim(p_orientation),p_age,now(),now())
  on conflict(user_id) do update set
    orientation=excluded.orientation,age=excluded.age,updated_at=now();

  insert into public.premium_identity_details(
    user_id,real_name,id_number,phone,id_document_path,
    age_consent,responsibility_consent,privacy_consent,created_at,updated_at
  ) values(
    v_uid,btrim(p_real_name),upper(btrim(p_id_number)),v_phone,btrim(p_id_document_path),
    true,true,true,now(),now()
  )
  on conflict(user_id) do update set
    real_name=excluded.real_name,
    id_number=excluded.id_number,
    phone=excluded.phone,
    id_document_path=excluded.id_document_path,
    age_consent=true,responsibility_consent=true,privacy_consent=true,
    updated_at=now();

  delete from public.premium_profile_gallery where user_id=v_uid;
  foreach v_path in array v_gallery loop
    if nullif(btrim(v_path),'') is not null then
      v_index:=v_index+1;
      if v_index>3 then exit; end if;
      insert into public.premium_profile_gallery(user_id,media_path,sort_order)
      values(v_uid,btrim(v_path),v_index);
    end if;
  end loop;

  perform private.notify_partner(
    v_uid,'premium','premium_profile_submitted',
    'Premium Profile application submitted',
    'Your Premium Profile application has been sent to LEOGO Admin for review.',
    'premium_profile',v_uid,'premium-profile',
    jsonb_build_object('status','submitted')
  );

  return public.premium_partner_get_own_profile();
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_partner_submit_profile_change(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_profile public.premium_profiles%rowtype;
  v_details public.premium_profile_details%rowtype;
  v_existing jsonb;
  v_merged jsonb;
  v_gallery text[];
  v_path text;
  v_id uuid;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if p_payload is null or jsonb_typeof(p_payload)<>'object' then raise exception 'Profile details are required'; end if;

  select * into v_profile
  from public.premium_profiles
  where user_id=v_uid and application_status='approved';

  if not found then raise exception 'Approved Premium Profile required'; end if;

  select * into v_details
  from public.premium_profile_details
  where user_id=v_uid;

  select r.payload into v_existing
  from public.partner_profile_change_requests r
  where r.partner_type='premium'
    and r.partner_id=v_uid
    and r.status in ('submitted','changes_requested')
  limit 1;

  if v_existing is null then
    select jsonb_build_object(
      'display_name',v_profile.display_name,
      'gender',v_profile.gender,
      'age',v_details.age,
      'orientation',v_details.orientation,
      'general_location',v_profile.general_location,
      'about',v_profile.about,
      'profile_picture_path',v_profile.profile_picture_path,
      'gallery_paths',coalesce((
        select jsonb_agg(g.media_path order by g.sort_order)
        from public.premium_profile_gallery g
        where g.user_id=v_uid
      ),'[]'::jsonb)
    ) into v_existing;
  end if;

  v_merged=v_existing||p_payload;

  if char_length(btrim(coalesce(v_merged->>'display_name',''))) not between 2 and 50 then raise exception 'Display name must be 2 to 50 characters'; end if;
  if char_length(btrim(coalesce(v_merged->>'gender',''))) not between 2 and 40 then raise exception 'Choose a valid gender'; end if;
  if nullif(v_merged->>'age','') is null or (v_merged->>'age')::integer not between 18 and 100 then raise exception 'Age must be between 18 and 100'; end if;
  if char_length(btrim(coalesce(v_merged->>'orientation',''))) not between 2 and 60 then raise exception 'Choose a valid orientation'; end if;
  if char_length(btrim(coalesce(v_merged->>'general_location',''))) not between 2 and 100 then raise exception 'Enter your general location'; end if;
  if char_length(btrim(coalesce(v_merged->>'about',''))) not between 20 and 1000 then raise exception 'About must be between 20 and 1000 characters'; end if;
  if char_length(btrim(coalesce(v_merged->>'profile_picture_path','')))<3 then raise exception 'Profile picture is required'; end if;
  if v_merged->>'profile_picture_path' not like v_uid::text||'/%' then raise exception 'Invalid profile picture path'; end if;

  if jsonb_typeof(coalesce(v_merged->'gallery_paths','[]'::jsonb))<>'array' then
    raise exception 'Gallery photos are invalid';
  end if;

  select coalesce(array_agg(value order by ordinality),array[]::text[])
  into v_gallery
  from jsonb_array_elements_text(coalesce(v_merged->'gallery_paths','[]'::jsonb)) with ordinality as x(value,ordinality);

  if cardinality(v_gallery)>3 then raise exception 'Maximum 3 gallery photos allowed'; end if;

  foreach v_path in array v_gallery loop
    if nullif(btrim(v_path),'') is not null and v_path not like v_uid::text||'/%' then
      raise exception 'Invalid gallery image path';
    end if;
  end loop;

  if not private.premium_owned_media_exists(v_uid,'premium-profile-media',v_merged->>'profile_picture_path') or
     exists(select 1 from unnest(v_gallery) as x(path) where nullif(btrim(path),'') is not null and not private.premium_owned_media_exists(v_uid,'premium-profile-media',path))
  then raise exception 'Upload verified own profile and gallery photos before submitting changes'; end if;

  v_merged=jsonb_build_object(
    'display_name',btrim(v_merged->>'display_name'),
    'gender',btrim(v_merged->>'gender'),
    'age',(v_merged->>'age')::integer,
    'orientation',btrim(v_merged->>'orientation'),
    'general_location',btrim(v_merged->>'general_location'),
    'about',btrim(v_merged->>'about'),
    'profile_picture_path',btrim(v_merged->>'profile_picture_path'),
    'gallery_paths',to_jsonb(v_gallery)
  );

  insert into public.partner_profile_change_requests(
    partner_type,partner_id,payload,status,admin_notes,submitted_at,reviewed_at,reviewed_by,updated_at
  )
  values('premium',v_uid,v_merged,'submitted',null,now(),null,null,now())
  on conflict(partner_type,partner_id) do update set
    payload=excluded.payload,
    status='submitted',
    admin_notes=null,
    submitted_at=now(),
    reviewed_at=null,
    reviewed_by=null,
    updated_at=now()
  returning id into v_id;

  perform private.notify_partner(
    v_uid,'premium','profile_change_submitted',
    'Premium Profile changes sent for approval',
    'Your Premium Profile changes have been sent to LEOGO Admin. Your currently approved public profile remains visible until approval.',
    'partner_profile_change',v_id,'profile',
    jsonb_build_object('status','submitted')
  );

  return jsonb_build_object('ok',true,'change_id',v_id,'status','submitted');
end
$function$;
CREATE OR REPLACE FUNCTION public.admin_review_premium_profile_change(p_change_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_req public.partner_profile_change_requests%rowtype;
  v_profile public.premium_profiles%rowtype;
  v_payload jsonb;
  v_before jsonb;
  v_after jsonb;
  v_old_paths text[]:=array[]::text[];
  v_new_gallery text[]:=array[]::text[];
  v_path text;
  v_index integer:=0;
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision not in ('approve','reject','under_review','changes_requested') then raise exception 'Unsupported profile-change decision'; end if;
  if p_decision in ('reject','changes_requested') and char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'A clear reason is required'; end if;

  select * into v_req
  from public.partner_profile_change_requests
  where id=p_change_id and partner_type='premium'
  for update;

  if not found then raise exception 'Premium profile change request not found'; end if;
  if v_req.status not in ('submitted','under_review','changes_requested') then raise exception 'This profile change has already been reviewed'; end if;

  v_payload=v_req.payload;
  select * into v_profile
  from public.premium_profiles
  where user_id=v_req.partner_id and application_status='approved'
  for update;

  if not found then raise exception 'Approved Premium Profile not found'; end if;

  select coalesce(array_agg(value order by ordinality),array[]::text[])
  into v_new_gallery
  from jsonb_array_elements_text(coalesce(v_payload->'gallery_paths','[]'::jsonb)) with ordinality as x(value,ordinality);

  if p_decision='approve' then
    if not private.premium_owned_media_exists(v_req.partner_id,'premium-profile-media',v_payload->>'profile_picture_path') or
       exists(select 1 from unnest(v_new_gallery) as x(path) where nullif(btrim(path),'') is not null and not private.premium_owned_media_exists(v_req.partner_id,'premium-profile-media',path))
    then raise exception 'The proposed profile media is missing or not owned by this partner'; end if;
    v_before=to_jsonb(v_profile)||jsonb_build_object(
      'details',(select to_jsonb(d) from public.premium_profile_details d where d.user_id=v_req.partner_id),
      'gallery',coalesce((select jsonb_agg(to_jsonb(g) order by g.sort_order) from public.premium_profile_gallery g where g.user_id=v_req.partner_id),'[]'::jsonb)
    );

    if v_profile.profile_picture_path is distinct from v_payload->>'profile_picture_path'
       and nullif(v_profile.profile_picture_path,'') is not null then
      v_old_paths=array_append(v_old_paths,v_profile.profile_picture_path);
    end if;

    select v_old_paths||coalesce(array_agg(g.media_path order by g.sort_order),array[]::text[])
    into v_old_paths
    from public.premium_profile_gallery g
    where g.user_id=v_req.partner_id;

    update public.premium_profiles
    set display_name=v_payload->>'display_name',
        gender=v_payload->>'gender',
        general_location=v_payload->>'general_location',
        about=v_payload->>'about',
        profile_picture_path=v_payload->>'profile_picture_path',
        updated_at=now()
    where user_id=v_req.partner_id;

    update public.premium_profile_details
    set age=(v_payload->>'age')::integer,
        orientation=v_payload->>'orientation',
        updated_at=now()
    where user_id=v_req.partner_id;

    delete from public.premium_profile_gallery where user_id=v_req.partner_id;

    foreach v_path in array v_new_gallery loop
      if nullif(btrim(v_path),'') is not null then
        v_index=v_index+1;
        insert into public.premium_profile_gallery(user_id,media_path,sort_order)
        values(v_req.partner_id,btrim(v_path),v_index);
      end if;
    end loop;

    insert into public.premium_media_cleanup_queue(user_id,media_path)
    select v_req.partner_id,x
    from unnest(coalesce(v_old_paths,array[]::text[])) x
    where nullif(x,'') is not null
      and x<>(v_payload->>'profile_picture_path')
      and not (x=any(v_new_gallery))
    on conflict(user_id,media_path) do nothing;

    select to_jsonb(p)||jsonb_build_object(
      'details',(select to_jsonb(d) from public.premium_profile_details d where d.user_id=v_req.partner_id),
      'gallery',coalesce((select jsonb_agg(to_jsonb(g) order by g.sort_order) from public.premium_profile_gallery g where g.user_id=v_req.partner_id),'[]'::jsonb)
    )
    into v_after
    from public.premium_profiles p
    where p.user_id=v_req.partner_id;
  elsif p_decision='reject' then
    insert into public.premium_media_cleanup_queue(user_id,media_path)
    select v_req.partner_id,x
    from unnest(
      array[v_payload->>'profile_picture_path']||coalesce(v_new_gallery,array[]::text[])
    ) x
    where nullif(x,'') is not null
      and x<>v_profile.profile_picture_path
      and not exists(
        select 1 from public.premium_profile_gallery g
        where g.user_id=v_req.partner_id and g.media_path=x
      )
    on conflict(user_id,media_path) do nothing;
  end if;

  update public.partner_profile_change_requests
  set status=case p_decision
      when 'approve' then 'approved'
      when 'reject' then 'rejected'
      when 'changes_requested' then 'changes_requested'
      else 'under_review'
    end,
    admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
    reviewed_at=case when p_decision in ('approve','reject') then now() else null end,
    reviewed_by=(select auth.uid()),
    updated_at=now()
  where id=p_change_id
  returning * into v_req;

  perform private.notify_partner(
    v_req.partner_id,'premium','profile_change_'||p_decision,
    case p_decision
      when 'approve' then 'Premium Profile changes approved'
      when 'changes_requested' then 'Premium Profile changes need correction'
      when 'reject' then 'Premium Profile changes not approved'
      else 'Premium Profile changes under review'
    end,
    case p_decision
      when 'approve' then 'Your edited Premium Profile has been approved and is now public.'
      when 'changes_requested' then 'LEOGO Admin requested corrections to your Premium Profile changes.'
      when 'reject' then 'Your proposed Premium Profile changes were not approved. Your previous approved profile remains active.'
      else 'LEOGO Admin is reviewing your Premium Profile changes.'
    end||case when nullif(btrim(coalesce(p_notes,'')),'') is null then '' else ' Admin note: '||btrim(p_notes) end,
    'partner_profile_change',v_req.id,'profile',
    jsonb_build_object('decision',p_decision)
  );

  perform private.write_admin_audit(
    'approval.premium_profile_change.'||p_decision,
    'partner_profile_change',
    v_req.id::text,
    v_before,
    coalesce(v_after,v_payload),
    jsonb_build_object('partner_type','premium','partner_id',v_req.partner_id,'notes',nullif(btrim(coalesce(p_notes,'')),''))
  );

  return jsonb_build_object('ok',true,'change_id',v_req.id,'decision',p_decision,'partner_type','premium');
end
$function$;
CREATE OR REPLACE FUNCTION private.premium_has_active_membership(p_user_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(
    select 1
    from public.premium_memberships m
    join public.premium_customers c on c.user_id=m.user_id
    join public.premium_customer_private_details i on i.user_id=c.user_id
    where c.application_status='approved' and c.age between 18 and 100
      and i.age_consent and i.responsibility_consent and i.privacy_consent
      and m.user_id=p_user_id
      and m.membership_status='active'
      and m.starts_at<=now()
      and m.ends_at>now()
  );
$function$;
create or replace function private.premium_chat_access_allowed(p_request_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.premium_meetup_requests r
 join public.premium_profiles p on p.user_id=r.profile_user_id
 where r.id=p_request_id and auth.uid() in (r.customer_id,r.profile_user_id)
 and p.application_status='approved'
 and private.premium_has_active_membership(r.customer_id)
 and private.partner_has_active_subscription(r.profile_user_id,'premium'));
$$;
revoke all on function private.premium_chat_access_allowed(uuid) from public, anon, authenticated;
CREATE OR REPLACE FUNCTION private.current_user_can_read_premium_chat_media(p_object_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists(
    select 1
    from public.premium_chat_messages m
    join public.premium_meetup_requests r on r.id=m.request_id
    where m.photo_path=p_object_name
      and private.premium_chat_access_allowed(r.id)
  );
$function$;
CREATE OR REPLACE FUNCTION private.current_user_can_upload_premium_chat_media(p_object_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    auth.uid() is not null
    and (storage.foldername(p_object_name))[1]=auth.uid()::text
    and exists(
      select 1
      from public.premium_meetup_requests r
      where r.id::text=(storage.foldername(p_object_name))[2]
        and private.premium_chat_access_allowed(r.id)
        and r.status in ('submitted','accepted')
    );
$function$;
CREATE OR REPLACE FUNCTION private.current_user_can_read_premium_profile_media(p_object_name text, p_owner_id text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select
    p_owner_id=auth.uid()::text
    or private.is_leogo_admin('premium.read')
    or private.is_leogo_admin('data.read')
    or (
      private.current_user_has_premium_access_consent()
      and exists(
        select 1
        from public.premium_profiles p
        where p.application_status='approved'
          and p.is_available=true
          and private.partner_has_active_subscription(p.user_id,'premium')
          and p.profile_picture_path=p_object_name
      )
    )
    or (
      private.current_user_has_active_premium_membership()
      and private.current_user_has_premium_access_consent()
      and exists(
        select 1
        from public.premium_profile_gallery g
        join public.premium_profiles p on p.user_id=g.user_id
        where p.application_status='approved'
          and p.is_available=true
          and private.partner_has_active_subscription(p.user_id,'premium')
          and g.media_path=p_object_name
      )
    )
    or exists(
      select 1
      from public.premium_meetup_requests r
      join public.premium_customers c on c.user_id=r.customer_id
      where r.profile_user_id=auth.uid()
        and private.premium_chat_access_allowed(r.id)
        and c.profile_picture_path=p_object_name
    );
$function$;
CREATE OR REPLACE FUNCTION public.premium_open_chat(p_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_request public.premium_meetup_requests%rowtype;
  v_role text;
  v_other_name text;
  v_other_photo text;
  v_unread integer:=0;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select * into v_request
  from public.premium_meetup_requests
  where id=p_request_id;

  if not found then raise exception 'Premium meetup request not found'; end if;
  if not private.premium_chat_access_allowed(v_request.id) then
    raise exception 'Premium conversation paused: both accounts must be approved and subscriptions active';
  end if;

  if v_request.customer_id=v_uid then
    v_role:='customer';
    if not private.premium_has_active_membership(v_uid) then
      raise exception 'An active Premium subscription is required to use Premium chat';
    end if;

    select p.display_name,p.profile_picture_path
    into v_other_name,v_other_photo
    from public.premium_profiles p
    where p.user_id=v_request.profile_user_id;

    select count(*)::integer into v_unread
    from public.premium_chat_messages m
    where m.request_id=v_request.id
      and m.sender_role='profile'
      and (v_request.customer_last_read_at is null or m.created_at>v_request.customer_last_read_at);

  elsif v_request.profile_user_id=v_uid then
    v_role:='profile';
    if not exists(
      select 1 from public.premium_profiles p
      where p.user_id=v_uid and p.application_status='approved'
    ) then
      raise exception 'Approved Premium Profile required';
    end if;

    select concat_ws(' · ','Premium Customer',nullif(c.sex,''),case when c.age is null then null else c.age::text||' years' end),
           c.profile_picture_path
    into v_other_name,v_other_photo
    from public.premium_customers c
    where c.user_id=v_request.customer_id;

    select count(*)::integer into v_unread
    from public.premium_chat_messages m
    where m.request_id=v_request.id
      and m.sender_role='customer'
      and (v_request.profile_last_read_at is null or m.created_at>v_request.profile_last_read_at);
  else
    raise exception 'You are not a participant in this Premium chat';
  end if;

  return jsonb_build_object(
    'request_id',v_request.id,
    'request_status',v_request.status,
    'viewer_role',v_role,
    'other_name',coalesce(v_other_name,'Premium User'),
    'other_photo_path',v_other_photo,
    'chat_enabled',v_request.status in ('submitted','accepted'),
    'contact_released',v_request.status='accepted',
    'unread_count',coalesce(v_unread,0),
    'last_message_at',v_request.last_message_at
  );
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_list_chat_messages(p_request_id uuid)
 RETURNS TABLE(message_id uuid, sender_role text, body text, photo_path text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_request public.premium_meetup_requests%rowtype;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select * into v_request
  from public.premium_meetup_requests
  where id=p_request_id;

  if not found then raise exception 'Premium meetup request not found'; end if;
  if not private.premium_chat_access_allowed(v_request.id) then
    raise exception 'Premium conversation paused: both accounts must be approved and subscriptions active';
  end if;
  if v_uid not in (v_request.customer_id,v_request.profile_user_id) then
    raise exception 'You are not a participant in this Premium chat';
  end if;

  if v_uid=v_request.customer_id
     and not private.premium_has_active_membership(v_uid) then
    raise exception 'An active Premium subscription is required to use Premium chat';
  end if;

  return query
  select m.id,m.sender_role,m.body,m.photo_path,m.created_at
  from (
    select x.*
    from public.premium_chat_messages x
    where x.request_id=p_request_id
    order by x.created_at desc
    limit 300
  ) m
  order by m.created_at asc;
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_send_chat_message(p_request_id uuid, p_body text, p_photo_path text, p_photo_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_request public.premium_meetup_requests%rowtype;
  v_body text:=btrim(coalesce(p_body,''));
  v_photo text:=nullif(btrim(coalesce(p_photo_path,'')),'');
  v_mime text:=lower(btrim(coalesce(p_photo_mime,'')));
  v_role text;
  v_message_id uuid;
  v_profile_name text;
  v_preview text;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if v_body='' and v_photo is null then raise exception 'Write a message or choose one photo'; end if;
  if char_length(v_body)>2000 then raise exception 'Message must be 2000 characters or fewer'; end if;
  if v_photo is not null and v_mime not in ('image/jpeg','image/png','image/webp') then
    raise exception 'Choose a JPG, PNG or WEBP photo';
  end if;

  select * into v_request
  from public.premium_meetup_requests
  where id=p_request_id
  for update;

  if not found then raise exception 'Premium meetup request not found'; end if;
  if not private.premium_chat_access_allowed(v_request.id) then
    raise exception 'Premium conversation paused: both accounts must be approved and subscriptions active';
  end if;
  if v_request.status not in ('submitted','accepted') then
    raise exception 'This Premium chat is closed because the meetup request is no longer active';
  end if;

  if v_request.customer_id=v_uid then
    v_role:='customer';
    if not private.premium_has_active_membership(v_uid) then
      raise exception 'An active Premium subscription is required to use Premium chat';
    end if;
  elsif v_request.profile_user_id=v_uid then
    v_role:='profile';
    if not exists(
      select 1 from public.premium_profiles p
      where p.user_id=v_uid and p.application_status='approved'
    ) then
      raise exception 'Approved Premium Profile required';
    end if;
  else
    raise exception 'You are not a participant in this Premium chat';
  end if;

  if v_photo is not null then
    if (storage.foldername(v_photo))[1]<>v_uid::text
       or (storage.foldername(v_photo))[2]<>v_request.id::text
       or not exists(
         select 1
         from storage.objects so
         where so.bucket_id='premium-chat-media'
           and so.name=v_photo
           and so.owner_id=v_uid::text
       )
    then
      raise exception 'The selected Premium chat photo could not be verified';
    end if;
  end if;

  insert into public.premium_chat_messages(request_id,sender_id,sender_role,body,photo_path)
  values(v_request.id,v_uid,v_role,case when v_body='' then '[Photo]' else v_body end,v_photo)
  returning id into v_message_id;

  v_preview:=case
    when v_photo is not null and v_body='' then '📷 Photo'
    when v_photo is not null then '📷 '||left(v_body,170)
    else left(v_body,180)
  end;

  update public.premium_meetup_requests
  set last_message_at=now(),
      last_message_preview=v_preview,
      customer_last_read_at=case when v_role='customer' then now() else customer_last_read_at end,
      profile_last_read_at=case when v_role='profile' then now() else profile_last_read_at end,
      updated_at=now()
  where id=v_request.id;

  if v_role='customer' then
    perform private.notify_partner(
      v_request.profile_user_id,'premium','premium_chat_message',
      'New Premium chat message',
      case when v_photo is not null then 'A Premium Customer sent you a private photo/message.' else 'You have a new private message from a Premium Customer.' end,
      'premium_meetup_request',v_request.id,'premium-requests',
      jsonb_build_object('request_id',v_request.id,'chat',true,'photo',v_photo is not null)
    );
  else
    select p.display_name into v_profile_name
    from public.premium_profiles p
    where p.user_id=v_request.profile_user_id;

    insert into public.customer_notifications(
      user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
    ) values(
      v_request.customer_id,'premium','New Premium chat message',
      coalesce(v_profile_name,'Premium Profile')||
        case when v_photo is not null then ' sent you a private photo/message.' else ' sent you a private message.' end,
      'premium_meetup_request',v_request.id,'premium_chat_message','premiumaccess',
      jsonb_build_object('request_id',v_request.id,'profile_user_id',v_request.profile_user_id,'chat',true,'photo',v_photo is not null)
    );
  end if;

  return jsonb_build_object(
    'ok',true,
    'message_id',v_message_id,
    'request_id',v_request.id,
    'sender_role',v_role,
    'photo_attached',v_photo is not null
  );
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_mark_chat_read(p_request_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_request public.premium_meetup_requests%rowtype;
begin
  if v_uid is null then return; end if;

  select * into v_request
  from public.premium_meetup_requests
  where id=p_request_id;

  if not found or not private.premium_chat_access_allowed(v_request.id) then return; end if;

  if v_request.customer_id=v_uid then
    update public.premium_meetup_requests set customer_last_read_at=now() where id=p_request_id;
  elsif v_request.profile_user_id=v_uid then
    update public.premium_meetup_requests set profile_last_read_at=now() where id=p_request_id;
  end if;
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_partner_list_meetup_requests()
 RETURNS TABLE(request_id uuid, customer_id uuid, customer_profile_picture_path text, customer_sex text, customer_age smallint, customer_location text, customer_message text, request_status text, profile_response text, customer_phone text, submitted_at timestamp with time zone, responded_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  if not exists(
    select 1 from public.premium_profiles p
    where p.user_id=v_uid and p.application_status='approved'
  ) then
    raise exception 'Approved Premium Profile required';
  end if;

  return query
  select
    r.id,
    r.customer_id,
    case when private.premium_chat_access_allowed(r.id) then c.profile_picture_path else null end,
    case when private.premium_chat_access_allowed(r.id) then c.sex else null end,
    case when private.premium_chat_access_allowed(r.id) then c.age else null end,
    case when private.premium_chat_access_allowed(r.id) then c.location else null end,
    case when private.premium_chat_access_allowed(r.id) then r.customer_message else null end,
    r.status,
    r.profile_response,
    case when r.status='accepted' and private.premium_chat_access_allowed(r.id) then d.phone else null end,
    r.submitted_at,
    r.responded_at
  from public.premium_meetup_requests r
  join public.premium_customers c on c.user_id=r.customer_id
  left join public.premium_customer_private_details d on d.user_id=r.customer_id
  where r.profile_user_id=v_uid
  order by
    case r.status when 'submitted' then 0 when 'accepted' then 1 else 2 end,
    r.submitted_at desc;
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_partner_respond_meetup_request(p_request_id uuid, p_action text, p_response text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid(); v_request public.premium_meetup_requests%rowtype; v_profile_name text; v_status text; v_last timestamptz; v_credit uuid; v_source text;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  select display_name into v_profile_name from public.premium_profiles where user_id=v_uid and application_status='approved';
  if v_profile_name is null then raise exception 'Approved Premium Profile required'; end if;
  if p_action not in ('accept','reject') then raise exception 'Choose accept or reject'; end if;
  if char_length(btrim(coalesce(p_response,'')))>500 then raise exception 'Response is too long'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text,90421));
  select * into v_request from public.premium_meetup_requests where id=p_request_id and profile_user_id=v_uid for update;
  if not found then raise exception 'Premium meetup request not found'; end if;
  if v_request.status<>'submitted' then raise exception 'This request has already been responded to'; end if;
  if p_action='accept' then
    if not private.premium_has_active_membership(v_request.customer_id) then raise exception 'Customer Premium subscription is not active; reject to return any reserved credit'; end if;
    if not private.partner_has_active_subscription(v_uid,'premium') then raise exception 'An active Premium Partner subscription is required to accept requests'; end if;
    select max(responded_at) into v_last from public.premium_meetup_requests where profile_user_id=v_uid and status='accepted';
    if v_last is null or v_last<=now()-interval '24 hours' then v_source:='free'; else
      select payment_id into v_credit from public.premium_acceptance_credits where user_id=v_uid and remaining_quantity>0 order by activated_at,payment_id for update skip locked limit 1;
      if v_credit is null then raise exception 'Your free acceptance is available again at %. Buy an extra acceptance and wait for Admin confirmation to accept now.',to_char(v_last+interval '24 hours','DD Mon YYYY HH24:MI TZ'); end if;
      update public.premium_acceptance_credits set remaining_quantity=remaining_quantity-1,updated_at=now() where payment_id=v_credit; v_source:='paid';
    end if;
  elsif v_request.customer_access_source='paid' and v_request.customer_credit_payment_id is not null then
    update public.premium_customer_meetup_credits set remaining_quantity=least(purchased_quantity,remaining_quantity+1),updated_at=now() where payment_id=v_request.customer_credit_payment_id;
  end if;
  v_status:=case when p_action='accept' then 'accepted' else 'rejected' end;
  update public.premium_meetup_requests set status=v_status,profile_response=nullif(btrim(coalesce(p_response,'')),''),responded_at=now(),updated_at=now() where id=v_request.id returning * into v_request;
  insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
  values(v_request.customer_id,'premium',case when v_status='accepted' then 'Premium meetup request accepted' else 'Premium meetup request not accepted' end,
    case when v_status='accepted' then v_profile_name||' accepted your Premium meetup request. Their contact is now available while your Premium plan is active.' else v_profile_name||' did not accept your Premium meetup request. Any paid extra-meetup credit reserved for this request has been returned.' end,
    'premium_meetup_request',v_request.id,'premium_meetup_'||v_status,'premiumaccess',jsonb_build_object('request_id',v_request.id,'profile_user_id',v_uid,'status',v_status));
  return jsonb_build_object('ok',true,'request_id',v_request.id,'status',v_status,'acceptance_source',v_source);
end; $function$;
CREATE OR REPLACE FUNCTION public.premium_customer_request_meetup(p_profile_user_id uuid, p_message text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid(); v_request public.premium_meetup_requests%rowtype; v_profile_name text; v_source text:='free'; v_credit uuid; v_amount integer; v_free_in_use boolean:=false;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if not exists(select 1 from public.premium_customers where user_id=v_uid and application_status='approved') then raise exception 'Approved Premium Customer account required'; end if;
  if not private.current_user_has_premium_access_consent() then raise exception 'Premium age and responsibility consent required'; end if;
  if not private.premium_has_active_membership(v_uid) then raise exception 'An active Premium subscription is required to send meetup requests'; end if;
  if p_profile_user_id=v_uid then raise exception 'You cannot send a meetup request to your own profile'; end if;
  select display_name into v_profile_name from public.premium_profiles where user_id=p_profile_user_id and application_status='approved' and is_available=true and private.partner_has_active_subscription(user_id,'premium');
  if v_profile_name is null then raise exception 'This Premium Profile is not currently available'; end if;
  if char_length(btrim(coalesce(p_message,'')))>500 then raise exception 'Request message is too long'; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text,55201));
  select * into v_request from public.premium_meetup_requests where profile_user_id=p_profile_user_id and customer_id=v_uid for update;
  if found and v_request.status in ('accepted','submitted') then return jsonb_build_object('ok',true,'request_id',v_request.id,'status',v_request.status,'access_source',v_request.customer_access_source); end if;
  select exists(select 1 from public.premium_meetup_requests r where r.customer_id=v_uid and r.customer_access_source='free' and ((r.status='submitted') or (r.status='accepted' and r.responded_at>now()-interval '24 hours'))) into v_free_in_use;
  if v_free_in_use then
    select payment_id into v_credit from public.premium_customer_meetup_credits where user_id=v_uid and remaining_quantity>0 order by activated_at,payment_id for update skip locked limit 1;
    if v_credit is null then
      select customer_extra_meetup_amount_kes into v_amount from public.partner_subscription_settings where partner_type='premium';
      raise exception 'Your Premium subscription includes one accepted meetup per 24 hours. Pay KSh % for an extra meetup and wait for Admin confirmation.',coalesce(v_amount,200);
    end if;
    update public.premium_customer_meetup_credits set remaining_quantity=remaining_quantity-1,updated_at=now() where payment_id=v_credit;
    v_source:='paid';
  end if;
  insert into public.premium_meetup_requests(profile_user_id,customer_id,customer_message,status,submitted_at,responded_at,updated_at,customer_access_source,customer_credit_payment_id)
  values(p_profile_user_id,v_uid,nullif(btrim(coalesce(p_message,'')),''),'submitted',now(),null,now(),v_source,v_credit)
  on conflict(profile_user_id,customer_id) do update set customer_message=excluded.customer_message,status='submitted',profile_response=null,submitted_at=now(),responded_at=null,updated_at=now(),customer_access_source=excluded.customer_access_source,customer_credit_payment_id=excluded.customer_credit_payment_id
  returning * into v_request;
  perform private.notify_partner(p_profile_user_id,'premium','premium_meetup_request','New Premium meetup request','An active Premium Customer sent you a meetup request. Open Meetup Requests to review it.','premium_meetup_request',v_request.id,'premium-requests',jsonb_build_object('request_id',v_request.id,'customer_id',v_uid));
  return jsonb_build_object('ok',true,'request_id',v_request.id,'status',v_request.status,'access_source',v_source);
end; $function$;
CREATE OR REPLACE FUNCTION public.premium_partner_get_own_profile()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_result jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select jsonb_build_object(
    'profile',to_jsonb(p),
    'subscription_active',private.partner_has_active_subscription(v_uid,'premium'),
    'details',to_jsonb(d),
    'identity',to_jsonb(i),
    'gallery',coalesce((
      select jsonb_agg(to_jsonb(g) order by g.sort_order)
      from public.premium_profile_gallery g
      where g.user_id=v_uid
    ),'[]'::jsonb)
  )
  into v_result
  from public.premium_profiles p
  left join public.premium_profile_details d on d.user_id=p.user_id
  left join public.premium_identity_details i on i.user_id=p.user_id
  where p.user_id=v_uid;

  return v_result;
end;
$function$;
CREATE OR REPLACE FUNCTION public.premium_partner_list_media_cleanup()
 RETURNS text[]
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(array_agg(q.media_path order by q.queued_at),array[]::text[])
  from public.premium_media_cleanup_queue q
  where q.user_id=auth.uid() and not private.premium_profile_media_referenced(q.media_path);
$function$;
