-- Record the published master/product versions acknowledged by each new application.
-- Existing application and accepted offer snapshots are retained unchanged.
alter table public.wallet_loan_applications
 add column if not exists application_master_terms_id uuid references private.loan_simulation_terms(id) on delete restrict,
 add column if not exists application_product_terms_id uuid references private.loan_simulation_terms(id) on delete restrict;

CREATE OR REPLACE FUNCTION public.get_loan_simulation_terms()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'product',t.product,'version',t.version,'body',t.body,'published_at',t.published_at)
    order by t.product),'[]'::jsonb)
  from (select distinct on (product) id,product,version,body,published_at from private.loan_simulation_terms
        where published_at is not null order by product,published_at desc,id desc) t;
$function$;
CREATE OR REPLACE FUNCTION public.admin_save_loan_simulation_terms(p_product text, p_version text, p_body text, p_publish boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  if not private.is_leogo_super_admin() then raise exception 'Super Admin access required'; end if;
  -- Serialize publishing and acknowledgement so a customer cannot accept a stale version.
  perform pg_advisory_xact_lock(627243128,1);
  insert into private.loan_simulation_terms as t(product,version,body,published_at,published_by)
  values(p_product,btrim(p_version),btrim(p_body),case when p_publish then clock_timestamp() end,
    case when p_publish then auth.uid() end)
  on conflict(product,version) do update set body=excluded.body,published_at=excluded.published_at,published_by=excluded.published_by
  where t.published_at is null returning id into v_id;
  if v_id is null then raise exception 'Published versions cannot be edited'; end if;
  perform private.write_admin_audit('loan.simulation.terms.saved','loan_simulation_terms',v_id::text,null,null,
    jsonb_build_object('product',p_product,'version',p_version,'published',coalesce(p_publish,false)));
  return v_id;
end;
$function$;
CREATE OR REPLACE FUNCTION public.submit_wallet_loan_application_v3(p_application jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_master_terms_id uuid;
  v_product_terms_id uuid;
  v_agreement_name text:=btrim(coalesce(p_application->>'applicant_agreement_name',''));
  s public.wallet_loan_settings%rowtype;
  e jsonb;
  v_type text:=btrim(coalesce(p_application->>'loan_type',''));
  v_amount numeric:=coalesce((p_application->>'requested_amount_kes')::numeric,0);
  v_purpose text:=btrim(coalesce(p_application->>'purpose',''));
  v_term integer:=nullif(p_application->>'requested_term_days','')::integer;
  v_identity_type text:=btrim(coalesce(p_application->>'identity_type',''));
  v_identity_number text:=upper(btrim(coalesce(p_application->>'identity_number','')));
  v_front text:=btrim(coalesce(p_application->>'identity_front_path',''));
  v_back text:=btrim(coalesce(p_application->>'identity_back_path',''));
  v_passport_photo text:=btrim(coalesce(p_application->>'applicant_passport_photo_path',''));
  v_asset jsonb:=coalesce(p_application->'asset','{}'::jsonb);
  v_photos text[];
  v_proof text;
  v_station uuid;
  v_id uuid;
  v_collateral uuid;
  v_max numeric:=0;
  v_interest numeric:=0;
  v_fee numeric:=0;
  v_grace integer:=0;
  v_recovery integer:=0;
  v_path text;
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if v_type not in ('savings_history','asset_secured') then raise exception 'Choose a loan type'; end if;
  if coalesce((p_application->>'consent_accepted')::boolean,false) is distinct from true then raise exception 'Loan consent is required'; end if;
  if p_application->>'application_agreement_version' is distinct from '1.0-application-preview'
     or coalesce((p_application->>'application_agreement_accepted')::boolean,false) is distinct from true
     or char_length(v_agreement_name) not between 2 and 150 then
    raise exception 'Read and acknowledge the current loan application agreement before applying';
  end if;
  -- Check the switch before inspecting uploads. Lock the singleton during submission,
  -- so a concurrent Admin switch change and application cannot interleave.
  select * into s from public.wallet_loan_settings where id=1 for share;
  if not found or (v_type='savings_history' and not coalesce(s.applications_enabled,false))
     or (v_type='asset_secured' and not coalesce(s.asset_applications_enabled,false)) then
    raise exception 'Loan service currently not available';
  end if;
  perform pg_advisory_xact_lock(627243128,1);
  select id into v_master_terms_id from private.loan_simulation_terms where product='master' and published_at is not null order by published_at desc,id desc limit 1;
  select id into v_product_terms_id from private.loan_simulation_terms where product=v_type and published_at is not null order by published_at desc,id desc limit 1;
  if v_master_terms_id is null or v_product_terms_id is null
     or p_application->>'application_master_terms_id' is distinct from v_master_terms_id::text
     or p_application->>'application_product_terms_id' is distinct from v_product_terms_id::text then
    raise exception 'The published loan agreement has changed or could not be verified. Refresh and accept the current agreement before applying';
  end if;
  if char_length(v_purpose) not between 10 and 1000 then raise exception 'Explain the loan purpose using at least 10 characters'; end if;
  if v_identity_type not in ('national_id','passport') then raise exception 'Choose National ID or Passport'; end if;
  if v_identity_number !~ '^[A-Z0-9-]{5,30}$' then raise exception 'Enter a valid ID or passport number'; end if;

  perform private.assert_owned_loan_upload('loan-private-documents',v_front);
  perform private.assert_owned_loan_upload('loan-private-documents',v_back);
  perform private.assert_owned_loan_upload('loan-private-documents',v_passport_photo);

  perform private.ensure_wallet_account(v_uid);
  if not exists(select 1 from public.wallet_accounts where user_id=v_uid and account_status='active') then
    raise exception 'Your LEOGO Wallet is not active. Contact LEOGO customer care before applying for a loan';
  end if;

  if exists(select 1 from public.wallet_loans where user_id=v_uid and status in ('active','overdue')) then
    raise exception 'Complete your current loan before applying for another';
  end if;
  if exists(select 1 from public.wallet_loan_applications where user_id=v_uid and application_status in ('pending','under_review')) then
    raise exception 'You already have a loan application awaiting review';
  end if;

  if v_type='savings_history' then
    e:=private.wallet_loan_eligibility(v_uid);
    if not coalesce(s.applications_enabled,false) then raise exception 'Saving-history loan applications are currently closed'; end if;
    if not coalesce((e->>'eligible')::boolean,false) then
      raise exception 'Your verified saving history does not yet meet the current loan eligibility rules';
    end if;
    v_max:=(e->>'max_eligible_amount_kes')::numeric;
    v_interest:=s.interest_percent;
    v_fee:=s.processing_fee_percent;
    v_grace:=s.grace_days;
    v_recovery:=0;
    v_term:=coalesce(v_term,s.default_term_days);
  else
    if not coalesce(s.asset_applications_enabled,false) then raise exception 'Asset loan applications are currently closed'; end if;
    v_max:=s.asset_max_loan_amount_kes;
    v_interest:=s.asset_interest_percent;
    v_fee:=s.asset_processing_fee_percent;
    v_grace:=s.asset_grace_days;
    v_recovery:=s.asset_recovery_after_overdue_days;
    v_term:=coalesce(v_term,s.asset_default_term_days);

    if coalesce((p_application->>'asset_terms_accepted')::boolean,false) is distinct from true then
      raise exception 'Accept the asset custody and default-recovery terms before submitting';
    end if;
    v_station:=nullif(v_asset->>'pickup_station_id','')::uuid;
    if v_station is null or not exists(select 1 from public.pickup_stations where id=v_station and is_active) then
      raise exception 'Choose an active LEOGO Pickup Station for asset inspection and storage';
    end if;
    if char_length(btrim(coalesce(v_asset->>'asset_type','')))<2 or char_length(btrim(coalesce(v_asset->>'asset_name','')))<2 then
      raise exception 'Enter the asset type and item name';
    end if;
    if char_length(btrim(coalesce(v_asset->>'asset_description','')))<10 then
      raise exception 'Describe the asset and its current condition';
    end if;
    select coalesce(array_agg(value),array[]::text[]) into v_photos
    from jsonb_array_elements_text(coalesce(v_asset->'asset_photo_paths','[]'::jsonb));
    if cardinality(v_photos)<4 or cardinality(v_photos)>8 then raise exception 'Upload at least 4 and at most 8 asset pictures'; end if;
    foreach v_path in array v_photos loop
      perform private.assert_owned_loan_upload('loan-asset-media',v_path);
    end loop;
    v_proof:=btrim(coalesce(v_asset->>'ownership_proof_path',''));
    perform private.assert_owned_loan_upload('loan-private-documents',v_proof);
    if coalesce(v_asset->>'ownership_proof_type','') not in ('receipt','police_abstract','other') then
      raise exception 'Choose a valid proof of ownership type';
    end if;
  end if;

  if v_term<1 or v_term>3650 then raise exception 'Choose a valid repayment period'; end if;
  if v_amount<=0 or v_amount>v_max then raise exception 'Requested amount exceeds the current maximum for this loan type'; end if;

  insert into public.wallet_loan_applications(
    user_id,requested_amount_kes,purpose,consent_accepted,loan_type,
    identity_type,identity_number,identity_front_path,identity_back_path,applicant_passport_photo_path,
    confirmed_balance_at_application,total_saved_at_application,confirmed_saving_days_at_application,
    requested_term_days,eligibility_snapshot_eligible,max_eligible_amount_kes,
    interest_percent_snapshot,processing_fee_percent_snapshot,grace_days_snapshot,
    asset_terms_accepted,recovery_after_overdue_days_snapshot,asset_ltv_percent_snapshot,overdue_penalty_percent_snapshot,
    application_agreement_version,application_agreement_accepted_at,applicant_agreement_name,application_master_terms_id,application_product_terms_id
  ) values(
    v_uid,round(v_amount)::bigint,v_purpose,true,v_type,
    v_identity_type,v_identity_number,v_front,v_back,v_passport_photo,
    coalesce((e->>'wallet_balance_kes')::numeric,0),coalesce((e->>'total_saved_kes')::numeric,0),coalesce((e->>'saving_days')::integer,0),
    v_term,true,v_max,v_interest,v_fee,v_grace,
    v_type='asset_secured',v_recovery,
    case when v_type='asset_secured' then s.asset_loan_to_value_percent else null end,
    case when v_type='asset_secured' then s.asset_overdue_penalty_percent else s.overdue_penalty_percent end,
    '1.0-application-preview',now(),v_agreement_name,v_master_terms_id,v_product_terms_id
  ) returning id into v_id;

  if v_type='asset_secured' then
    insert into public.wallet_loan_asset_collateral(
      application_id,user_id,pickup_station_id,asset_type,asset_name,brand,model,serial_number,
      asset_description,declared_value_kes,asset_photo_paths,ownership_proof_type,ownership_proof_path
    ) values(
      v_id,v_uid,v_station,btrim(v_asset->>'asset_type'),btrim(v_asset->>'asset_name'),
      nullif(btrim(coalesce(v_asset->>'brand','')),''),nullif(btrim(coalesce(v_asset->>'model','')),''),
      nullif(btrim(coalesce(v_asset->>'serial_number','')),''),
      btrim(v_asset->>'asset_description'),nullif(v_asset->>'declared_value_kes','')::numeric,
      v_photos,v_asset->>'ownership_proof_type',v_proof
    ) returning id into v_collateral;

    insert into public.wallet_loan_asset_events(collateral_id,event_type,actor_user_id,actor_role,notes,metadata)
    values(v_collateral,'application_submitted',v_uid,'customer',
      'Asset loan simulation application submitted. No real funds or obligation; use test evidence and collateral only.',
      jsonb_build_object('pickup_station_id',v_station));
  end if;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_uid,'wallet_loan',
    case when v_type='asset_secured' then 'Asset loan application submitted' else 'Loan application submitted' end,
    case when v_type='asset_secured'
      then 'Your Asset Loan simulation application is under review. Do not deliver real collateral for a simulation.'
      else 'Your saving-history loan simulation application has been sent to LEOGO Admin for review. No funds were credited.'
    end,
    'wallet_loan_application',v_id,'wallet_loan_application_submitted_'||v_id::text,'wallet',
    jsonb_build_object('loan_type',v_type,'requested_amount_kes',round(v_amount),'collateral_id',v_collateral)
  );

  return jsonb_build_object('ok',true,'application_id',v_id,'loan_type',v_type,'collateral_id',v_collateral,'status','pending');
end
$function$;
revoke all on function public.submit_wallet_loan_application_v3(jsonb) from public,anon;
grant execute on function public.submit_wallet_loan_application_v3(jsonb) to authenticated;
