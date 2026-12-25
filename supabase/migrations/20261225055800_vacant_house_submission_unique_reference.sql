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
  v_existing public.vacant_house_listings%rowtype;
begin
  if v_user is null then raise exception 'Sign in to submit a property'; end if;
  if nullif(p_data->>'submission_id','') is not null then
    v_id:=(p_data->>'submission_id')::uuid;
    perform pg_advisory_xact_lock(hashtextextended(v_id::text,98623));
    select * into v_existing from public.vacant_house_listings where id=v_id;
    if found then
      if v_existing.submitter_user_id is distinct from v_user then raise exception 'Property submission reference unavailable';end if;
      return jsonb_build_object('success',true,'listing_id',v_id,'listing_reference',v_existing.listing_reference,'approval_status',v_existing.approval_status,'listing_purpose',v_existing.listing_purpose,'already_exists',true,'voucher_on_paid_viewing_kes',greatest(v_existing.voucher_pending_kes,v_existing.voucher_amount_kes));
    end if;
  end if;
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

  v_reference:='VH-'||upper(replace(v_id::text,'-',''));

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
