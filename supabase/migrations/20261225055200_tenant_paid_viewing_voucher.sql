
-- Existing listing/reward history stays intact. New tenant submissions may earn a single voucher only after independently verified paid access.
alter table public.vacant_house_listings drop constraint vacant_house_listings_submitter_role_check;
alter table public.vacant_house_listings add constraint vacant_house_listings_submitter_role_check check(submitter_role in ('owner','caretaker','agent','other','tenant'));
alter table public.vacant_house_listings add column tenant_authorized_at timestamptz,add column voucher_pending_kes numeric not null default 0 check(voucher_pending_kes>=0),add column voucher_viewing_request_id uuid references public.vacant_house_viewing_requests(id);
alter table public.vacant_house_viewing_requests add column receiving_account_id uuid references public.payment_accounts(id),add column receiving_account_snapshot jsonb,add column normalized_payment_reference text,add column verified_payment_reference text;
create unique index vacant_house_viewing_verified_ref_unique on public.vacant_house_viewing_requests(verified_payment_reference) where verified_payment_reference is not null;
create unique index vacant_house_reward_viewing_unique on public.vacant_house_listings(voucher_viewing_request_id) where voucher_viewing_request_id is not null;
create function private.vh_payment_destination(p public.payment_accounts) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('display_name',p.display_name,'account_type',p.account_type,'business_name',p.business_name,'account_name',p.account_name,'till_number',p.till_number,'paybill_number',p.paybill_number,'account_number',p.account_number,'bank_name',p.bank_name)
$$;
create function private.vh_payment_reference(p_text text,p_type text) returns text language plpgsql immutable set search_path='' as $$
declare r text; matches text[];
begin
 if p_type in ('mpesa_till','mpesa_paybill') then
   select array_agg(distinct m[1]) into matches from regexp_matches(upper(coalesce(p_text,'')),'\m([A-Z0-9]{10})\M','g') m where m[1]~'[A-Z]' and m[1]~'[0-9]';
   if cardinality(matches)=1 then return matches[1];end if;return null;
 end if;
 r:=upper(btrim(coalesce(p_text,'')));if r~'^[A-Z0-9][A-Z0-9/-]{5,40}$' then return r;end if;return null;
end $$;
create function private.vh_reference_available(p_reference text,p_request uuid) returns void language plpgsql security definer set search_path='' as $$
declare r text:=upper(btrim(coalesce(p_reference,'')));
begin
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from public.vacant_house_viewing_requests where payment_status='verified' and id<>p_request and (verified_payment_reference=r or private.vh_payment_reference(payment_reference,'mpesa_paybill')=r or upper(btrim(payment_reference))=r)) or exists(select 1 from private.payment_verification_evidence e where upper(regexp_replace(btrim(e.notification_reference),'[[:space:]]+','','g'))=r) or exists(select 1 from private.loan_funding_receipts where receipt_reference=r) or exists(select 1 from public.wallet_deposit_requests d where d.request_status='confirmed' and upper(regexp_replace(btrim(d.payment_reference),'[[:space:]]+','','g'))=r) or exists(select 1 from public.wallet_loan_repayment_requests q where q.payment_status='verified' and upper(regexp_replace(btrim(q.payment_reference),'[[:space:]]+','','g'))=r) then raise exception 'This transaction reference was already reconciled';end if;
 if r~'^[A-Z0-9]{10}$' and r~'[A-Z]' and r~'[0-9]' and exists(select 1 from jsonb_array_elements(public.admin_search_payment_reference(r)->'matches') m where lower(coalesce(m->>'status','')) in ('paid','verified','confirmed','approved','completed','settled','released','credit','debit','success','successful','refunded')) then raise exception 'This transaction is already recorded in a reconciled payment';end if;
end $$;
create function private.guard_vh_reconciled_evidence() returns trigger language plpgsql security definer set search_path='' as $$
declare r text:=upper(regexp_replace(btrim(coalesce(new.notification_reference,'')),'[[:space:]]+','','g'));
begin
 if r='' then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from public.vacant_house_viewing_requests v where v.payment_status='verified' and v.verified_payment_reference=r and not(new.payment_kind='vacant_house_viewing' and new.payment_record_id=v.id)) then raise exception 'This reference has already paid for property viewing access';end if;
 return new;
end $$;
create trigger guard_vh_reconciled_evidence before insert or update on private.payment_verification_evidence for each row execute function private.guard_vh_reconciled_evidence();
CREATE OR REPLACE FUNCTION public.customer_submit_vacant_house(p_data jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := (select auth.uid());
  v_settings public.vacant_house_settings%rowtype;
  v_id uuid := gen_random_uuid();
  v_reference text;
  v_photos text[];
  v_video text;
  v_lat numeric;
  v_lng numeric;
  v_purpose text;
  v_monthly_rent numeric;
  v_sale_price numeric;
begin
  if v_user is null then raise exception 'Sign in to submit a property'; end if;
  select * into v_settings from public.vacant_house_settings where id=1;
  if not coalesce(v_settings.is_enabled,false) then raise exception 'Property submissions are currently unavailable'; end if;

  v_purpose:=coalesce(nullif(btrim(p_data->>'listing_purpose'),''),'rent');
  if p_data->>'submitter_role'='tenant' and (v_purpose<>'rent' or coalesce((p_data->>'tenant_authorized')::boolean,false) is not true) then raise exception 'A departing tenant may list a rental only with landlord permission to share viewing details';end if;
  if v_purpose not in ('rent','sale') then raise exception 'Choose whether the property is for rent or for sale'; end if;

  if v_purpose='rent' then
    v_monthly_rent:=coalesce(nullif(p_data->>'monthly_rent_kes',''),'0')::numeric;
    if v_monthly_rent<=0 or v_monthly_rent>100000000 then raise exception 'Enter a valid monthly rent'; end if;
    v_sale_price:=null;
  else
    v_sale_price:=coalesce(nullif(p_data->>'sale_price_kes',''),'0')::numeric;
    if v_sale_price<=0 or v_sale_price>1000000000000 then raise exception 'Enter a valid property sale price'; end if;
    v_monthly_rent:=null;
  end if;

  v_photos:=coalesce(array(select jsonb_array_elements_text(coalesce(p_data->'photo_paths','[]'::jsonb))),'{}'::text[]);
  if coalesce(array_length(v_photos,1),0)>v_settings.max_photos then raise exception 'Too many property photos'; end if;
  if exists(select 1 from unnest(v_photos) p where split_part(p,'/',1)<>v_user::text or not exists(select 1 from storage.objects o where o.bucket_id='vacant-house-public-media' and o.name=p)) then
    raise exception 'Property photo path is not owned by this customer';
  end if;

  v_video:=nullif(btrim(coalesce(p_data->>'video_path','')),'');
  if v_video is not null then
    if split_part(v_video,'/',1)<>v_user::text
       or array_length(string_to_array(v_video,'/'),1)<>3
       or (right(v_video,4)<>'.mp4' and right(v_video,5)<>'.webm')
       or not exists(select 1 from storage.objects o where o.bucket_id='vacant-house-videos' and o.name=v_video) then
      raise exception 'Property video upload is missing or does not belong to you';
    end if;
  end if;

  if coalesce(array_length(v_photos,1),0)=0 and v_video is null then raise exception 'Add at least one property photo or video'; end if;

  if coalesce((p_data->>'contact_reveal_consent')::boolean,false) is not true then
    raise exception 'Consent is required before LEOGO can reveal contact and exact location to verified interested customers';
  end if;

  if nullif(btrim(coalesce(p_data->>'latitude','')),'') is not null then
    v_lat:=(p_data->>'latitude')::numeric;
    if v_lat not between -90 and 90 then raise exception 'Enter a valid latitude'; end if;
  end if;
  if nullif(btrim(coalesce(p_data->>'longitude','')),'') is not null then
    v_lng:=(p_data->>'longitude')::numeric;
    if v_lng not between -180 and 180 then raise exception 'Enter a valid longitude'; end if;
  end if;

  v_reference:='VH-'||to_char(now(),'YYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,7));

  insert into public.vacant_house_listings(
    id,listing_reference,submitter_user_id,source_type,submitter_role,title,house_type,
    listing_purpose,monthly_rent_kes,sale_price_kes,deposit_kes,property_size_text,ownership_note,
    county,sub_county,area_estate,bedrooms,bathrooms,
    furnished,water_available,electricity_available,parking_available,gated_compound,
    description,available_from,photo_paths,video_path,approval_status,availability_status
  )
  values(
    v_id,v_reference,v_user,'customer',
    coalesce(nullif(btrim(p_data->>'submitter_role'),''),'other'),
    btrim(coalesce(p_data->>'title','')),
    btrim(coalesce(p_data->>'house_type','')),
    v_purpose,v_monthly_rent,v_sale_price,
    case when v_purpose='rent' then coalesce(nullif(p_data->>'deposit_kes',''),'0')::numeric else 0 end,
    nullif(btrim(coalesce(p_data->>'property_size_text','')),''),
    nullif(btrim(coalesce(p_data->>'ownership_note','')),''),
    btrim(coalesce(p_data->>'county','')),
    btrim(coalesce(p_data->>'sub_county','')),
    btrim(coalesce(p_data->>'area_estate','')),
    coalesce(nullif(p_data->>'bedrooms',''),'0')::smallint,
    coalesce(nullif(p_data->>'bathrooms',''),'0')::smallint,
    coalesce((p_data->>'furnished')::boolean,false),
    coalesce((p_data->>'water_available')::boolean,false),
    coalesce((p_data->>'electricity_available')::boolean,false),
    coalesce((p_data->>'parking_available')::boolean,false),
    coalesce((p_data->>'gated_compound')::boolean,false),
    btrim(coalesce(p_data->>'description','')),
    coalesce(nullif(p_data->>'available_from','')::date,current_date),
    v_photos,v_video,'pending','vacant'
  );

  if p_data->>'submitter_role'='tenant' then update public.vacant_house_listings set tenant_authorized_at=now() where id=v_id;end if;
  insert into private.vacant_house_private_details(
    listing_id,contact_name,contact_phone,exact_address,landmark,maps_link,
    latitude,longitude,contact_reveal_consent
  )
  values(
    v_id,
    btrim(coalesce(p_data->>'contact_name','')),
    btrim(coalesce(p_data->>'contact_phone','')),
    btrim(coalesce(p_data->>'exact_address','')),
    nullif(btrim(coalesce(p_data->>'landmark','')),''),
    nullif(btrim(coalesce(p_data->>'maps_link','')),''),
    v_lat,v_lng,true
  );

  return jsonb_build_object(
    'success',true,'listing_id',v_id,'listing_reference',v_reference,
    'listing_purpose',v_purpose,'approval_status','pending',
    'voucher_on_paid_viewing_kes',case when v_settings.voucher_enabled then v_settings.submission_voucher_kes else 0 end
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_vacant_house_listing(p_listing_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row public.vacant_house_listings%rowtype;
  v_settings public.vacant_house_settings%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_status text;
  v_voucher numeric:=0;
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_decision not in ('approve','reject','under_review') then raise exception 'Unsupported decision'; end if;
  if p_decision='reject' and char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Give a clear rejection reason'; end if;

  select * into v_row from public.vacant_house_listings where id=p_listing_id for update;
  if not found then raise exception 'Vacant house listing not found'; end if;
  if v_row.approval_status not in ('pending','under_review') then raise exception 'This house listing has already been reviewed'; end if;

  v_before:=to_jsonb(v_row);
  v_status:=case p_decision when 'approve' then 'approved' when 'reject' then 'rejected' else 'under_review' end;

  if p_decision='approve' then
    select * into v_settings from public.vacant_house_settings where id=1;
    if v_row.submitter_role='tenant' and v_row.tenant_authorized_at is null then raise exception 'Confirm tenant has landlord permission before approval';end if;
    if not exists(select 1 from private.vacant_house_private_details d where d.listing_id=v_row.id and d.contact_reveal_consent) then raise exception 'Verify private contact details and consent before approval';end if;
    if exists(select 1 from unnest(v_row.photo_paths) p where not exists(select 1 from storage.objects o where o.bucket_id='vacant-house-public-media' and o.name=p)) or (v_row.video_path is not null and not exists(select 1 from storage.objects o where o.bucket_id='vacant-house-videos' and o.name=v_row.video_path)) or (coalesce(cardinality(v_row.photo_paths),0)=0 and v_row.video_path is null) then raise exception 'Uploaded property media missing; request a corrected listing';end if;
    if v_settings.voucher_enabled and v_settings.submission_voucher_kes>0 and v_row.source_type='customer' and v_row.voucher_reward_id is null then
      v_voucher:=round(v_settings.submission_voucher_kes,2);
    end if;
  end if;

  update public.vacant_house_listings
  set approval_status=v_status,
      admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
      approved_by=case when p_decision='approve' then (select auth.uid()) else approved_by end,
      approved_at=case when p_decision='approve' then now() else approved_at end,
      voucher_pending_kes=case when p_decision='approve' then v_voucher else voucher_pending_kes end,
      updated_at=now()
  where id=p_listing_id
  returning to_jsonb(vacant_house_listings.*) into v_after;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_row.submitter_user_id,'vacant_house_'||v_status,
    case v_status when 'approved' then 'Vacant house approved' when 'rejected' then 'Vacant house not approved' else 'Vacant house under review' end,
    case v_status
      when 'approved' then '"'||v_row.title||'" is now visible in Vacant Houses.'
        ||case when v_voucher>0 then ' A Shopping Voucher worth KSh '||trim(to_char(v_voucher,'FM999999990.00'))||' will be credited as LEOGO Points after the first independently verified paid viewing by another customer.' else '' end
      when 'rejected' then '"'||v_row.title||'" was not approved. '||coalesce(p_notes,'')
      else '"'||v_row.title||'" is under LEOGO Admin review.'
    end,
    'vacant_house_listing',p_listing_id,
    'vacant_house_'||v_status||'_'||p_listing_id::text||'_'||extract(epoch from now())::bigint::text,
    'wallet',
    jsonb_build_object('listing_id',p_listing_id,'status',v_status,'voucher_pending_kes',v_voucher)
  );

  perform private.write_admin_audit(
    'approval.vacant_house.'||p_decision,'vacant_house_listing',p_listing_id::text,
    v_before,v_after,jsonb_build_object('notes',nullif(btrim(coalesce(p_notes,'')),''),'voucher_pending_kes',v_voucher)
  );

  return jsonb_build_object('success',true,'listing_id',p_listing_id,'approval_status',v_status,'voucher_pending_kes',v_voucher);
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_get_vacant_house_access_quote(p_listing_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := (select auth.uid());
  v_listing public.vacant_house_listings%rowtype;
  v_settings public.vacant_house_settings%rowtype;
  v_existing public.vacant_house_viewing_requests%rowtype;
  v_payment jsonb;
begin
  if v_user is null then raise exception 'Sign in to request house viewing details'; end if;
  select * into v_listing from public.vacant_house_listings
  where id=p_listing_id and approval_status='approved' and availability_status='vacant' and deleted_at is null;
  if found and v_listing.submitter_user_id=v_user then raise exception 'You already own this property submission';end if;
  if not found then raise exception 'This house is no longer available'; end if;

  select * into v_settings from public.vacant_house_settings where id=1;
  if not v_settings.is_enabled then raise exception 'Vacant House viewing access is currently unavailable'; end if;

  select * into v_existing
  from public.vacant_house_viewing_requests r
  where r.listing_id=p_listing_id and r.customer_user_id=v_user;

  select jsonb_build_object(
    'display_name',p.display_name,'account_type',p.account_type,'business_name',p.business_name,
    'account_name',p.account_name,'till_number',p.till_number,'paybill_number',p.paybill_number,
    'account_number',p.account_number,'bank_name',p.bank_name,'instructions',p.instructions
  )
  into v_payment
  from public.payment_account_assignments a
  join public.payment_accounts p on p.id=a.account_id and p.status='active'
  where a.function_code='vacant_house_viewing';

  return jsonb_build_object(
    'listing_id',p_listing_id,'listing_reference',v_listing.listing_reference,
    'title',v_listing.title,'fee_amount_kes',v_settings.viewing_access_fee_kes,
    'payment_account',v_payment,
    'existing_request',case when v_existing.id is null then null else jsonb_build_object(
      'id',v_existing.id,'request_reference',v_existing.request_reference,
      'payment_status',v_existing.payment_status,'request_status',v_existing.request_status,
      'fee_amount_kes',v_existing.fee_amount_kes,'admin_notes',v_existing.admin_notes
    ) end
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_submit_vacant_house_viewing_request(p_listing_id uuid, p_payment_reference text, p_preferred_viewing_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_message text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := (select auth.uid());
  v_listing public.vacant_house_listings%rowtype;
  v_settings public.vacant_house_settings%rowtype;
  v_existing public.vacant_house_viewing_requests%rowtype;
  v_id uuid := gen_random_uuid();
  v_ref text;
  v_fee numeric;
  v_payment_status text;
  v_request_status text;
  v_account public.payment_accounts%rowtype;
  v_payment_code text;
begin
  if v_user is null then raise exception 'Sign in to request house viewing details'; end if;

  select * into v_listing
  from public.vacant_house_listings
  where id=p_listing_id and approval_status='approved' and availability_status='vacant' and deleted_at is null
  for update;
  if not found then raise exception 'This house is no longer available'; end if;
  if v_listing.submitter_user_id=v_user then raise exception 'You already own this house submission'; end if;

  select * into v_settings from public.vacant_house_settings where id=1;
  if not v_settings.is_enabled then raise exception 'Vacant House viewing access is currently unavailable'; end if;
  v_fee:=round(v_settings.viewing_access_fee_kes,2);

  if v_fee>0 then
    select p.* into v_account from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id and p.status='active' where a.function_code='vacant_house_viewing';
    if not found then raise exception 'LEOGO has not configured the Vacant House viewing payment account yet';end if;
    v_payment_code:=private.vh_payment_reference(p_payment_reference,v_account.account_type);
    if v_payment_code is null then raise exception 'Enter one genuine payment transaction code';end if;
    v_payment_status:='submitted';
    v_request_status:='pending_verification';
  else
    v_payment_status:='waived';
    v_request_status:='access_granted';
  end if;

  select * into v_existing
  from public.vacant_house_viewing_requests r
  where r.listing_id=p_listing_id and r.customer_user_id=v_user
  for update;

  if v_existing.id is not null then
    if v_existing.payment_status not in ('rejected') then
      return jsonb_build_object(
        'success',true,'request_id',v_existing.id,'request_reference',v_existing.request_reference,
        'payment_status',v_existing.payment_status,'request_status',v_existing.request_status,
        'already_exists',true
      );
    end if;

    update public.vacant_house_viewing_requests
    set payment_reference=nullif(btrim(coalesce(p_payment_reference,'')),''),
        payment_status=v_payment_status,
        receiving_account_id=case when v_fee>0 then v_account.id else null end, receiving_account_snapshot=case when v_fee>0 then private.vh_payment_destination(v_account) else null end, normalized_payment_reference=v_payment_code,verified_payment_reference=null,
        request_status=v_request_status,
        preferred_viewing_at=p_preferred_viewing_at,
        customer_message=nullif(btrim(coalesce(p_message,'')),''),
        fee_amount_kes=v_fee,
        admin_notes=null,
        verified_by=null,verified_at=null,
        access_granted_at=case when v_request_status='access_granted' then now() else null end,
        updated_at=now()
    where id=v_existing.id;

    return jsonb_build_object(
      'success',true,'request_id',v_existing.id,'request_reference',v_existing.request_reference,
      'payment_status',v_payment_status,'request_status',v_request_status,'resubmitted',true
    );
  end if;

  v_ref:='VHR-'||to_char(now(),'YYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,7));

  insert into public.vacant_house_viewing_requests(
    id,request_reference,listing_id,customer_user_id,preferred_viewing_at,customer_message,
    fee_amount_kes,payment_reference,payment_status,request_status,access_granted_at,receiving_account_id,receiving_account_snapshot,normalized_payment_reference
  )
  values(
    v_id,v_ref,p_listing_id,v_user,p_preferred_viewing_at,
    nullif(btrim(coalesce(p_message,'')),''),
    v_fee,nullif(btrim(coalesce(p_payment_reference,'')),''),
    v_payment_status,v_request_status,
    case when v_request_status='access_granted' then now() else null end,case when v_fee>0 then v_account.id else null end,case when v_fee>0 then private.vh_payment_destination(v_account) else null end,v_payment_code
  );

  return jsonb_build_object(
    'success',true,'request_id',v_id,'request_reference',v_ref,
    'payment_status',v_payment_status,'request_status',v_request_status,'fee_amount_kes',v_fee
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_review_vacant_house_viewing_payment(p_request_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row public.vacant_house_viewing_requests%rowtype;
  v_listing public.vacant_house_listings%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_code text; v_amount numeric; v_reward_id uuid; v_reward_amount numeric:=0;
begin
  if not private.is_leogo_admin('payments.manage')
     and not private.is_leogo_admin('approvals.manage') then
    raise exception 'Payment or approval permission required';
  end if;
  if p_decision not in ('verify','reject') then raise exception 'Unsupported payment decision'; end if;
  if p_decision='reject' and char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Give a clear rejection reason'; end if;

  select l.* into v_listing from public.vacant_house_listings l join public.vacant_house_viewing_requests r on r.listing_id=l.id where r.id=p_request_id for update of l;
  if not found then raise exception 'Viewing request not found';end if;
  select * into v_row from public.vacant_house_viewing_requests where id=p_request_id and listing_id=v_listing.id for update;
  if not found or v_row.payment_status<>'submitted' then raise exception 'This viewing payment has already been reviewed'; end if;
  if p_decision='verify' then
    if v_listing.deleted_at is not null or v_listing.approval_status<>'approved' or v_listing.availability_status<>'vacant' then raise exception 'Listing is no longer available; resolve payment before granting access';end if;
    if v_row.customer_user_id=v_listing.submitter_user_id or v_row.fee_amount_kes<=0 or v_row.receiving_account_snapshot is null or v_row.normalized_payment_reference is null then raise exception 'A distinct paying customer and captured receiving account are required';end if;
    v_code:=upper((regexp_match(coalesce(p_notes,''),'^Payment notification reference:[[:blank:]]*([A-Za-z0-9][A-Za-z0-9/-]{5,40})[[:blank:]]*$','im'))[1]);
    v_amount:=((regexp_match(coalesce(p_notes,''),'^Verified received amount \(KSh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1])::numeric;
    if v_code is distinct from v_row.normalized_payment_reference or v_amount is distinct from v_row.fee_amount_kes or regexp_match(coalesce(p_notes,''),'^Payment recipient verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Independently verify the exact transaction code, expected fee and receiving account';end if;
    perform private.vh_reference_available(v_code,v_row.id);
    perform private.require_payment_notice('vacant_house_viewing',p_request_id,p_notes);
  end if;

  v_before:=to_jsonb(v_row);

  update public.vacant_house_viewing_requests
  set payment_status=case when p_decision='verify' then 'verified' else 'rejected' end,
      request_status=case when p_decision='verify' then 'access_granted' else 'pending_verification' end,
      admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
      verified_by=(select auth.uid()),
      verified_at=now(),
      access_granted_at=case when p_decision='verify' then now() else null end,
      verified_payment_reference=case when p_decision='verify' then v_code else null end,
      updated_at=now()
  where id=p_request_id
  returning to_jsonb(vacant_house_viewing_requests.*) into v_after;

  if p_decision='verify' and v_listing.voucher_reward_id is null and v_listing.source_type='customer' and v_listing.voucher_pending_kes>0 then
    v_reward_amount:=v_listing.voucher_pending_kes;
    v_reward_id:=private.credit_vacant_house_submission_voucher(v_listing.submitter_user_id,v_listing.id,v_reward_amount,auth.uid());
    if v_reward_id is null then raise exception 'Voucher reconciliation failed';end if;
    update public.vacant_house_listings set voucher_reward_id=v_reward_id,voucher_amount_kes=v_reward_amount,voucher_pending_kes=0,voucher_viewing_request_id=v_row.id,updated_at=now() where id=v_listing.id;
    insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
    values(v_listing.submitter_user_id,'vacant_house_voucher_earned','Shopping Voucher ready to use','Your property "'||v_listing.title||'" received its first verified paid viewing. KSh '||trim(to_char(v_reward_amount,'FM999999990.00'))||' was credited as non-withdrawable Shopping Voucher points for marketplace checkout.','vacant_house_listing',v_listing.id,'vacant_house_voucher_paid_viewing_'||v_listing.id::text,'wallet',jsonb_build_object('listing_id',v_listing.id,'voucher_kes',v_reward_amount))
    on conflict do nothing;
  end if;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_row.customer_user_id,
    case when p_decision='verify' then 'vacant_house_access_granted' else 'vacant_house_payment_rejected' end,
    case when p_decision='verify' then 'House viewing details unlocked' else 'House viewing payment needs attention' end,
    case when p_decision='verify'
      then 'Payment for "'||coalesce(v_listing.title,'Vacant House')||'" was verified. Exact location and landlord/agent contact details are now available in your Vacant Houses requests.'
      else 'The viewing/access payment for "'||coalesce(v_listing.title,'Vacant House')||'" was not verified. '||coalesce(p_notes,'Please check the payment reference and resubmit.')
    end,
    'vacant_house_viewing',p_request_id,
    'vacant_house_viewing_'||p_decision||'_'||p_request_id::text||'_'||extract(epoch from now())::bigint::text,
    'dashboard',
    jsonb_build_object('request_id',p_request_id,'listing_id',v_row.listing_id,'decision',p_decision)
  );

  perform private.write_admin_audit(
    'vacant_house.viewing_payment.'||p_decision,'vacant_house_viewing',p_request_id::text,
    v_before,v_after,jsonb_build_object('notes',nullif(btrim(coalesce(p_notes,'')),''))
  );

  return jsonb_build_object(
    'success',true,'request_id',p_request_id,
    'payment_status',case when p_decision='verify' then 'verified' else 'rejected' end,'voucher_credited_kes',v_reward_amount
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_get_my_vacant_house_submissions()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := (select auth.uid());
  v_rows jsonb;
begin
  if v_user is null then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',l.id,'listing_reference',l.listing_reference,'title',l.title,'house_type',l.house_type,
    'listing_purpose',l.listing_purpose,'monthly_rent_kes',l.monthly_rent_kes,'sale_price_kes',l.sale_price_kes,
    'deposit_kes',l.deposit_kes,'property_size_text',l.property_size_text,'ownership_note',l.ownership_note,
    'county',l.county,'sub_county',l.sub_county,'area_estate',l.area_estate,
    'approval_status',l.approval_status,'availability_status',l.availability_status,'admin_notes',l.admin_notes,
    'voucher_amount_kes',l.voucher_amount_kes,'voucher_pending_kes',l.voucher_pending_kes,'photo_paths',l.photo_paths,
    'contact_name',d.contact_name,'contact_phone',d.contact_phone,
    'exact_address',d.exact_address,'landmark',d.landmark,'maps_link',d.maps_link,
    'latitude',d.latitude,'longitude',d.longitude,'submitted_at',l.submitted_at
  ) order by l.submitted_at desc),'[]'::jsonb)
  into v_rows
  from public.vacant_house_listings l
  join private.vacant_house_private_details d on d.listing_id=l.id
  where l.submitter_user_id=v_user;
  return v_rows;
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_vacant_house_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_settings jsonb;
  v_listings jsonb;
  v_requests jsonb;
  v_accounts jsonb;
begin
  if not private.is_leogo_admin('approvals.read')
     and not private.is_leogo_admin('settings.manage')
     and not private.is_leogo_admin('fees.manage') then
    raise exception 'Property Market Admin access required';
  end if;

  select jsonb_build_object(
    'is_enabled',s.is_enabled,'voucher_enabled',s.voucher_enabled,
    'submission_voucher_kes',s.submission_voucher_kes,
    'viewing_access_fee_kes',s.viewing_access_fee_kes,'max_photos',s.max_photos,
    'payment_account_id',(select a.account_id from public.payment_account_assignments a where a.function_code='vacant_house_viewing')
  ) into v_settings
  from public.vacant_house_settings s where s.id=1;

  select coalesce(jsonb_agg(row_data order by (row_data->>'submitted_at')::timestamptz desc),'[]'::jsonb)
  into v_listings
  from (
    select jsonb_build_object(
      'id',l.id,'listing_reference',l.listing_reference,'submitter_user_id',l.submitter_user_id,
      'submitter_name',coalesce(cp.full_name,'LEOGO Customer'),'submitter_profile_phone',cp.phone,
      'submitter_role',l.submitter_role,'title',l.title,'house_type',l.house_type,
      'listing_purpose',l.listing_purpose,'monthly_rent_kes',l.monthly_rent_kes,'sale_price_kes',l.sale_price_kes,
      'deposit_kes',l.deposit_kes,'property_size_text',l.property_size_text,'ownership_note',l.ownership_note,
      'county',l.county,'sub_county',l.sub_county,'area_estate',l.area_estate,
      'bedrooms',l.bedrooms,'bathrooms',l.bathrooms,'furnished',l.furnished,
      'water_available',l.water_available,'electricity_available',l.electricity_available,
      'parking_available',l.parking_available,'gated_compound',l.gated_compound,
      'description',l.description,'available_from',l.available_from,'photo_paths',l.photo_paths,'video_path',l.video_path,
      'approval_status',l.approval_status,'availability_status',l.availability_status,
      'admin_notes',l.admin_notes,'voucher_amount_kes',l.voucher_amount_kes,'voucher_pending_kes',l.voucher_pending_kes,'tenant_authorized_at',l.tenant_authorized_at,
      'submitted_at',l.submitted_at,'approved_at',l.approved_at,
      'contact_name',d.contact_name,'contact_phone',d.contact_phone,'exact_address',d.exact_address,
      'landmark',d.landmark,'maps_link',d.maps_link,'latitude',d.latitude,'longitude',d.longitude
    ) row_data
    from public.vacant_house_listings l
    left join public.customer_profiles cp on cp.user_id=l.submitter_user_id
    join private.vacant_house_private_details d on d.listing_id=l.id
    order by l.submitted_at desc
    limit 300
  ) q;

  select coalesce(jsonb_agg(row_data order by (row_data->>'created_at')::timestamptz desc),'[]'::jsonb)
  into v_requests
  from (
    select jsonb_build_object(
      'id',r.id,'request_reference',r.request_reference,'listing_id',r.listing_id,
      'listing_reference',l.listing_reference,'title',l.title,'listing_purpose',l.listing_purpose,
      'customer_user_id',r.customer_user_id,'customer_name',coalesce(cp.full_name,'LEOGO Customer'),
      'customer_phone',cp.phone,'fee_amount_kes',r.fee_amount_kes,
      'payment_reference',r.payment_reference,'payment_status',r.payment_status,'receiving_account_snapshot',r.receiving_account_snapshot,'normalized_payment_reference',r.normalized_payment_reference,
      'request_status',r.request_status,'preferred_viewing_at',r.preferred_viewing_at,
      'customer_message',r.customer_message,'admin_notes',r.admin_notes,
      'created_at',r.created_at,'verified_at',r.verified_at
    ) row_data
    from public.vacant_house_viewing_requests r
    join public.vacant_house_listings l on l.id=r.listing_id
    left join public.customer_profiles cp on cp.user_id=r.customer_user_id
    order by r.created_at desc
    limit 300
  ) q;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'display_name',p.display_name,'account_type',p.account_type,
    'business_name',p.business_name,'account_name',p.account_name,'till_number',p.till_number,
    'paybill_number',p.paybill_number,'account_number',p.account_number,'bank_name',p.bank_name
  ) order by p.display_name),'[]'::jsonb)
  into v_accounts
  from public.payment_accounts p
  where p.status='active';

  return jsonb_build_object(
    'settings',coalesce(v_settings,'{}'::jsonb),
    'summary',jsonb_build_object(
      'pending_listings',(select count(*) from public.vacant_house_listings where approval_status in ('pending','under_review')),
      'vacant_listings',(select count(*) from public.vacant_house_listings where approval_status='approved' and listing_purpose='rent' and availability_status='vacant'),
      'sale_listings',(select count(*) from public.vacant_house_listings where approval_status='approved' and listing_purpose='sale' and availability_status='vacant'),
      'occupied_listings',(select count(*) from public.vacant_house_listings where approval_status='approved' and availability_status in ('occupied','sold')),
      'pending_payments',(select count(*) from public.vacant_house_viewing_requests where payment_status='submitted'),
      'verified_access',(select count(*) from public.vacant_house_viewing_requests where payment_status in ('verified','waived'))
    ),
    'listings',coalesce(v_listings,'[]'::jsonb),
    'viewing_requests',coalesce(v_requests,'[]'::jsonb),
    'payment_accounts',coalesce(v_accounts,'[]'::jsonb)
  );
end
$function$;

CREATE OR REPLACE FUNCTION private.credit_vacant_house_submission_voucher(p_user_id uuid, p_listing_id uuid, p_reward_amount numeric, p_approved_by uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_reward_id uuid;
  v_reference text;
begin
  if p_user_id is null or p_listing_id is null or coalesce(p_reward_amount,0)<=0 then
    return null;
  end if;

  select e.reward_id into v_reward_id from public.wallet_ledger_entries e where e.user_id=p_user_id and e.external_reference='vacant_house:'||p_listing_id::text and e.entry_type='shopping_reward' and e.direction='credit' and e.reward_id is not null;
  if found then return v_reward_id;end if;
  v_reference:='VH-VOUCHER-'||upper(replace(p_listing_id::text,'-',''));

  insert into public.wallet_accounts(user_id)
  values(p_user_id)
  on conflict(user_id) do nothing;

  insert into public.wallet_shopping_rewards(
    user_id,order_reference,eligible_subtotal_kes,reward_rate,
    reward_amount_kes,approved_by,credit_source
  )
  values(
    p_user_id,v_reference,0,0,round(p_reward_amount,2),
    p_approved_by,'vacant_house_submission'
  )
  on conflict(user_id,order_reference) do nothing
  returning id into v_reward_id;

  if v_reward_id is null then
    select r.id into v_reward_id
    from public.wallet_shopping_rewards r
    where r.user_id=p_user_id and r.order_reference=v_reference;
  end if;

  insert into public.wallet_ledger_entries(
    user_id,entry_type,direction,amount_kes,reward_id,
    external_reference,description
  )
  values(
    p_user_id,'shopping_reward','credit',round(p_reward_amount,2),v_reward_id,
    'vacant_house:'||p_listing_id::text,
    'Vacant House submission Shopping Voucher'
  )
  on conflict(reward_id)
  where reward_id is not null
  do nothing;

  return v_reward_id;
end
$function$;
revoke execute on function private.vh_payment_destination(public.payment_accounts),private.vh_payment_reference(text,text),private.vh_reference_available(text,uuid),private.guard_vh_reconciled_evidence(),private.credit_vacant_house_submission_voucher(uuid,uuid,numeric,uuid) from public,anon,authenticated;
