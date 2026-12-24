
-- Real loans and testing are separate. Default preserves existing supervised test mode;
-- no actual partner funds or live activation are inserted by this migration.
create table if not exists private.loan_launch_control (
 id smallint primary key check(id=1), mode text not null default 'testing' check(mode in ('closed','testing','live')),
 lender_name text, agreement_reference text, regulatory_review_reference text,
 master_terms_id uuid references private.loan_simulation_terms(id),
 savings_terms_id uuid references private.loan_simulation_terms(id),
 asset_terms_id uuid references private.loan_simulation_terms(id),
 verified_by uuid references auth.users(id), verified_at timestamptz
);
insert into private.loan_launch_control(id) values(1) on conflict do nothing;
alter table private.loan_launch_control enable row level security;
revoke all on private.loan_launch_control from public,anon,authenticated;
create table if not exists private.loan_funding_receipts (
 id uuid primary key default gen_random_uuid(), agreement_reference text not null,
 receipt_reference text not null unique, amount_kes numeric(14,2) not null check(amount_kes>0),
 allocated_kes numeric(14,2) not null default 0 check(allocated_kes between 0 and amount_kes),
 verified_by uuid not null references auth.users(id), verified_at timestamptz not null default now()
);
alter table private.loan_funding_receipts enable row level security;
revoke all on private.loan_funding_receipts from public,anon,authenticated;
alter table public.wallet_loan_applications add column if not exists operating_mode text not null default 'testing' check(operating_mode in ('testing','live'));
create table if not exists private.wallet_loan_live_offers (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null unique references public.wallet_loan_applications(id) on delete restrict,
 user_id uuid not null references auth.users(id), terms jsonb not null, snapshot jsonb not null,
 issued_at timestamptz not null default now(), expires_at timestamptz not null,
 decision text check(decision in ('accepted','declined')), decided_at timestamptz,
 loan_id uuid unique references public.wallet_loans(id), disbursed_at timestamptz,
 agreement_reference text not null
);
alter table private.wallet_loan_live_offers enable row level security;
revoke all on private.wallet_loan_live_offers from public,anon,authenticated;
create table if not exists private.wallet_loan_funding_allocations (
 loan_id uuid primary key references public.wallet_loans(id) on delete restrict,
 receipt_id uuid not null references private.loan_funding_receipts(id) on delete restrict,
 amount_kes numeric(14,2) not null check(amount_kes>0), authorized_by uuid not null references auth.users(id),
 created_at timestamptz not null default now()
);
alter table private.wallet_loan_funding_allocations enable row level security;
revoke all on private.wallet_loan_funding_allocations from public,anon,authenticated;
create or replace function private.loan_latest_term(p_product text) returns uuid
language sql stable set search_path='' as $$
 select id from private.loan_simulation_terms where product=p_product and published_at is not null order by published_at desc,id desc limit 1
$$;
revoke all on function private.loan_latest_term(text) from public,anon,authenticated;
create or replace function private.loan_live_ready(p_type text) returns boolean
language sql stable set search_path='' as $$
 select coalesce((select mode='live' and verified_by is not null and verified_at is not null
   and char_length(btrim(lender_name))>=3 and char_length(btrim(agreement_reference))>=3
   and char_length(btrim(regulatory_review_reference))>=3
   and master_terms_id=private.loan_latest_term('master')
   and case p_type when 'savings_history' then savings_terms_id=private.loan_latest_term(p_type)
                   when 'asset_secured' then asset_terms_id=private.loan_latest_term(p_type) else false end
   and exists(select 1 from private.loan_funding_receipts f where f.agreement_reference=c.agreement_reference and f.amount_kes>f.allocated_kes)
   and exists(select 1 from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id where a.function_code='loan_repayment' and p.status='active')
  from private.loan_launch_control c where id=1),false)
$$;
revoke all on function private.loan_live_ready(text) from public,anon,authenticated;
create or replace function public.admin_get_loan_launch_control() returns jsonb
language plpgsql security definer set search_path='' as $$
declare c private.loan_launch_control; f numeric;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 select * into c from private.loan_launch_control where id=1;
 select coalesce(sum(amount_kes-allocated_kes),0) into f from private.loan_funding_receipts where agreement_reference=c.agreement_reference;
 return to_jsonb(c)||jsonb_build_object('unallocated_kes',f,
 'latest_master_terms_id',private.loan_latest_term('master'),'latest_savings_terms_id',private.loan_latest_term('savings_history'),
 'latest_asset_terms_id',private.loan_latest_term('asset_secured'),'savings_ready',private.loan_live_ready('savings_history'),'asset_ready',private.loan_live_ready('asset_secured'));
end $$;
revoke all on function public.admin_get_loan_launch_control() from public,anon;
grant execute on function public.admin_get_loan_launch_control() to authenticated;
create or replace function public.admin_record_loan_funding(p_agreement_reference text,p_receipt_reference text,p_amount_kes numeric,p_confirmed boolean) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_id uuid; c private.loan_launch_control; r text:=upper(regexp_replace(btrim(coalesce(p_receipt_reference,'')),'[[:space:]]+','','g'));
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_confirmed is distinct from true or char_length(r) not between 6 and 150
 or char_length(btrim(coalesce(p_agreement_reference,''))) not between 3 and 150
 or p_amount_kes is null or p_amount_kes<=0 or p_amount_kes>1000000000 or p_amount_kes<>round(p_amount_kes,2) then
   raise exception 'Record an independently verified funding receipt with its exact amount and agreement reference';
 end if;
 select * into c from private.loan_launch_control where id=1 for update;
 if c.mode='live' and c.agreement_reference is distinct from btrim(p_agreement_reference) then raise exception 'Pause before recording funds against another agreement';end if;
 insert into private.loan_funding_receipts(agreement_reference,receipt_reference,amount_kes,verified_by)
 values(btrim(p_agreement_reference),r,p_amount_kes,auth.uid()) returning id into v_id;
 perform private.write_admin_audit('loan.funding.received','loan_funding_receipt',v_id::text,null,null,jsonb_build_object('amount_kes',p_amount_kes,'reference',r));
 return v_id;
exception when unique_violation then raise exception 'Funding receipt has already been recorded';
end $$;
revoke all on function public.admin_record_loan_funding(text,text,numeric,boolean) from public,anon;
grant execute on function public.admin_record_loan_funding(text,text,numeric,boolean) to authenticated;
create or replace function public.admin_set_loan_launch_control(p_mode text,p_lender_name text default null,p_agreement_reference text default null,p_regulatory_review_reference text default null,p_confirmed boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c private.loan_launch_control; m uuid; sh uuid; a uuid;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_mode is null or p_mode not in ('closed','testing','live') then raise exception 'Choose closed, testing or live';end if;
 if p_mode='live' then perform pg_advisory_xact_lock(627243128,1);end if;
 select * into c from private.loan_launch_control where id=1 for update;
 if p_mode='live' then
   if p_confirmed is distinct from true or char_length(btrim(coalesce(p_lender_name,''))) not between 3 and 200
   or char_length(btrim(coalesce(p_agreement_reference,''))) not between 3 and 150
   or char_length(btrim(coalesce(p_regulatory_review_reference,''))) not between 3 and 150 then
     raise exception 'Verify the lawful lender, signed partnership agreement, regulatory review and actual received funds first';
   end if;
   m:=private.loan_latest_term('master');sh:=private.loan_latest_term('savings_history');a:=private.loan_latest_term('asset_secured');
   if m is null or sh is null or a is null or exists(select 1 from private.loan_simulation_terms where id in (m,sh,a) and (version ilike '%test%' or version ilike '%draft%' or body ilike '%simulation only%' or body ilike '%no real funds%' or body ilike '%test-only%')) then
     raise exception 'Publish and verify real Master, Saving-History and Asset agreements before activation';
   end if;
   if not exists(select 1 from private.loan_funding_receipts where agreement_reference=btrim(p_agreement_reference) and amount_kes>allocated_kes) then
     raise exception 'No verified unallocated partner funding for this agreement';
   end if;
   if not exists(select 1 from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where x.function_code='loan_repayment' and p.status='active') then
     raise exception 'Assign the verified loan repayment account before activation';
   end if;
   update private.loan_launch_control set mode='live',lender_name=btrim(p_lender_name),agreement_reference=btrim(p_agreement_reference),
     regulatory_review_reference=btrim(p_regulatory_review_reference),master_terms_id=m,savings_terms_id=sh,asset_terms_id=a,verified_by=auth.uid(),verified_at=now() where id=1;
 else update private.loan_launch_control set mode=p_mode where id=1;
 end if;
 perform private.write_admin_audit('loan.launch.mode','loan_launch_control','1',jsonb_build_object('mode',c.mode),jsonb_build_object('mode',p_mode),'{}'::jsonb);
 return public.admin_get_loan_launch_control();
end $$;
revoke all on function public.admin_set_loan_launch_control(text,text,text,text,boolean) from public,anon;
grant execute on function public.admin_set_loan_launch_control(text,text,text,text,boolean) to authenticated;
create or replace function public.get_loan_operating_state() returns jsonb
language plpgsql security definer set search_path='' as $$
declare c private.loan_launch_control; s public.wallet_loan_settings;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 select * into c from private.loan_launch_control where id=1;
 select * into s from public.wallet_loan_settings where id=1;
 return jsonb_build_object('mode',c.mode,
 'savings_open',coalesce(s.applications_enabled,false) and (c.mode='testing' or private.loan_live_ready('savings_history')),
 'asset_open',coalesce(s.asset_applications_enabled,false) and (c.mode='testing' or private.loan_live_ready('asset_secured')));
end $$;
revoke all on function public.get_loan_operating_state() from public,anon;
grant execute on function public.get_loan_operating_state() to authenticated;
create or replace function private.guard_loan_application_mode() returns trigger
language plpgsql security definer set search_path='' as $$
declare c private.loan_launch_control; s public.wallet_loan_settings;
begin
 if tg_op='UPDATE' then
  if new.operating_mode is distinct from old.operating_mode then raise exception 'Loan operating mode is immutable';end if;return new;
 end if;
 select * into s from public.wallet_loan_settings where id=1 for share;
 select * into c from private.loan_launch_control where id=1 for share;
 if c.mode='closed' or (new.loan_type='savings_history' and not s.applications_enabled)
 or (new.loan_type='asset_secured' and not s.asset_applications_enabled) or (c.mode='live' and not private.loan_live_ready(new.loan_type)) then
  raise exception 'Loan service currently not available';
 end if;
 new.operating_mode:=c.mode;
 if c.mode='live' and (new.application_master_terms_id is distinct from c.master_terms_id
 or new.application_product_terms_id is distinct from (case new.loan_type when 'savings_history' then c.savings_terms_id else c.asset_terms_id end)) then
  raise exception 'Review and accept the current published agreement';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(new.user_id::text,99251));
 if exists(select 1 from private.wallet_loan_live_offers o where o.user_id=new.user_id and o.loan_id is null
 and o.decision is distinct from 'declined' and o.expires_at>now()) then raise exception 'Resolve your current loan offer first';end if;
 return new;
end $$;
revoke all on function private.guard_loan_application_mode() from public,anon,authenticated;
create or replace trigger guard_loan_application_mode before insert or update of operating_mode on public.wallet_loan_applications for each row execute function private.guard_loan_application_mode();
create or replace function private.assert_live_loan_identity(a public.wallet_loan_applications) returns void
language plpgsql security definer set search_path='' as $$
declare p text;
begin
 foreach p in array array[a.identity_front_path,a.identity_back_path,a.applicant_passport_photo_path] loop
   if nullif(btrim(p),'') is null or split_part(p,'/',1)<>a.user_id::text or not exists(
    select 1 from storage.objects where bucket_id='loan-private-documents' and name=p
   ) then raise exception 'Verify all identity documents before proceeding';end if;
 end loop;
end $$;
revoke all on function private.assert_live_loan_identity(public.wallet_loan_applications) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.submit_wallet_loan_application_v3(p_application jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=auth.uid();
  v_mode text;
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
  ) returning id,operating_mode into v_id,v_mode;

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
      case when v_mode='live' then 'Asset Loan application submitted for review.' else 'Asset loan test application submitted. No real funds or obligation.' end,
      jsonb_build_object('pickup_station_id',v_station));
  end if;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  ) values(
    v_uid,'wallet_loan',
    case when v_type='asset_secured' then 'Asset loan application submitted' else 'Loan application submitted' end,
    case when v_mode='live' then 'Your loan application has been received for review. No loan has been disbursed.' when v_type='asset_secured' then 'Your Asset Loan test application is under review. Do not deliver real collateral.' else 'Your test loan application has been received for review. No funds were credited.' end,
    'wallet_loan_application',v_id,'wallet_loan_application_submitted_'||v_id::text,'wallet',
    jsonb_build_object('loan_type',v_type,'requested_amount_kes',round(v_amount),'collateral_id',v_collateral)
  );

  return jsonb_build_object('ok',true,'application_id',v_id,'loan_type',v_type,'collateral_id',v_collateral,'status','pending');
end
$function$
;
CREATE OR REPLACE FUNCTION public.review_wallet_loan_application(p_application_id uuid, p_status text, p_partner_notes text DEFAULT NULL::text, p_reviewed_by uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.wallet_loan_applications%rowtype;
  s public.wallet_loan_settings%rowtype;
  c public.wallet_loan_asset_collateral%rowtype;
  v_principal numeric(14,2);
  v_interest numeric(14,2);
  v_fee numeric(14,2);
  v_total numeric(14,2);
  v_term integer;
  v_loan_id uuid;
  v_ref text;
  v_name text;
  v_phone text;
  v_max numeric(14,2);
  v_penalty numeric(8,4);
begin
  if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required'; end if;
  if p_status not in ('under_review','approved','rejected') then raise exception 'Select a valid loan review status'; end if;

  select * into a from public.wallet_loan_applications where id=p_application_id for update;
  if not found or a.application_status not in ('pending','under_review') then raise exception 'Open loan application not found'; end if;

  if nullif(a.identity_number,'') is null or nullif(a.identity_front_path,'') is null
     or nullif(a.identity_back_path,'') is null or nullif(a.applicant_passport_photo_path,'') is null then
    raise exception 'Identity verification documents are incomplete';
  end if;

  select * into s from public.wallet_loan_settings where id=1;

  if p_status='under_review' then
    update public.wallet_loan_applications set application_status='under_review',reviewed_at=now(),reviewed_by=auth.uid(),
      partner_notes=nullif(btrim(coalesce(p_partner_notes,'')),'') where id=a.id;

  elsif p_status='rejected' then
    if char_length(btrim(coalesce(p_partner_notes,'')))<3 then raise exception 'Add a clear rejection reason'; end if;
    update public.wallet_loan_applications set application_status='rejected',reviewed_at=now(),reviewed_by=auth.uid(),
      partner_notes=btrim(p_partner_notes) where id=a.id;
    if a.loan_type='asset_secured' then
      update public.wallet_loan_asset_collateral
      set custody_status=case when custody_status in ('received','stored') then 'return_required' else custody_status end,
          release_authorized_at=case when custody_status in ('received','stored') then now() else release_authorized_at end,
          updated_at=now()
      where application_id=a.id;
    end if;

  else
    perform pg_advisory_xact_lock(hashtextextended(a.user_id::text,99251));
    perform pg_advisory_xact_lock(627243128,1);
    perform 1 from private.loan_launch_control where id=1 for share;
    if (a.loan_type='savings_history' and not s.applications_enabled) or (a.loan_type='asset_secured' and not s.asset_applications_enabled) then raise exception 'Loan service currently not available';end if;
    if exists(select 1 from public.wallet_loans where user_id=a.user_id and status in ('active','overdue')) then
      raise exception 'Customer already has an active loan';
    end if;

    if a.loan_type='asset_secured' then
      select * into c from public.wallet_loan_asset_collateral where application_id=a.id for update;
      if not found then raise exception 'Asset collateral record is missing'; end if;
      if c.custody_status<>'stored' or c.inspection_value_kes is null then
        raise exception 'Pickup Station inspection and secure storage must be completed before approving an Asset Loan';
      end if;
      v_max:=least(coalesce(a.max_eligible_amount_kes,s.asset_max_loan_amount_kes),round(c.inspection_value_kes*coalesce(a.asset_ltv_percent_snapshot,s.asset_loan_to_value_percent)/100,2));
      if a.requested_amount_kes>v_max then
        raise exception 'Requested amount exceeds the inspected asset lending value of KSh %',v_max;
      end if;
      v_penalty:=coalesce(a.overdue_penalty_percent_snapshot,s.asset_overdue_penalty_percent);
    else
      if a.eligibility_snapshot_eligible is distinct from true then raise exception 'This application does not contain a valid eligibility snapshot'; end if;
      if a.requested_amount_kes>a.max_eligible_amount_kes then raise exception 'Requested amount exceeds the eligibility snapshot'; end if;
      v_penalty:=coalesce(a.overdue_penalty_percent_snapshot,s.overdue_penalty_percent);
    end if;

    if a.interest_percent_snapshot is null or a.processing_fee_percent_snapshot is null
       or a.grace_days_snapshot is null or v_penalty is null then
      raise exception 'The application requires a complete loan policy snapshot';
    end if;
    v_principal:=round(a.requested_amount_kes::numeric,2);
    v_term:=coalesce(a.requested_term_days,case when a.loan_type='asset_secured' then s.asset_default_term_days else s.default_term_days end);
    v_interest:=round(v_principal*coalesce(a.interest_percent_snapshot,0)/100,2);
    v_fee:=round(v_principal*coalesce(a.processing_fee_percent_snapshot,0)/100,2);
    v_total:=v_principal+v_interest+v_fee;
    v_ref:='LOAN-'||to_char(now() at time zone 'Africa/Nairobi','YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));

    select full_name,phone into v_name,v_phone from public.customer_profiles where user_id=a.user_id;
    if nullif(btrim(v_name),'') is null or nullif(btrim(v_phone),'') is null then
      raise exception 'Verified customer name and contact are required';
    end if;

    if a.operating_mode='live' then
      if not private.loan_live_ready(a.loan_type) or a.application_master_terms_id is distinct from private.loan_latest_term('master')
      or a.application_product_terms_id is distinct from private.loan_latest_term(a.loan_type) then raise exception 'Loan service or current agreement unavailable';end if;
      perform private.assert_live_loan_identity(a);
    insert into private.wallet_loan_live_offers(application_id,user_id,snapshot,expires_at,terms,agreement_reference)
    values(a.id,a.user_id,jsonb_build_object(
      'version','1.0-live','loan_reference',v_ref,'loan_type',a.loan_type,
      'customer_name',v_name,'customer_phone',v_phone,'identity_type',a.identity_type,'identity_number',a.identity_number,
      'principal_kes',v_principal,'interest_percent',coalesce(a.interest_percent_snapshot,0),
      'interest_method','flat on principal for the agreed term','interest_kes',v_interest,
      'processing_fee_percent',coalesce(a.processing_fee_percent_snapshot,0),'processing_fee_kes',v_fee,
      'net_disbursement_kes',v_principal,'total_due_kes',v_total,'term_days',v_term,
      'grace_days',coalesce(a.grace_days_snapshot,0),'overdue_penalty_percent',v_penalty,
      'repayment_schedule',jsonb_build_array(jsonb_build_object(
        'due_days_after_disbursement',v_term,'amount_kes',v_total)),
      'collateral',case when c.id is null then null else jsonb_build_object(
        'asset_name',c.asset_name,'inspection_value_kes',c.inspection_value_kes,
        'condition',c.condition_grade,'pickup_station_id',c.pickup_station_id,
        'stored_at',c.stored_at,'ownership_proof_type',c.ownership_proof_type,
        'loan_to_value_percent',coalesce(a.asset_ltv_percent_snapshot,s.asset_loan_to_value_percent)) end,
      'approved_by',auth.uid(),'approved_at',now(),'simulation_only',false,'lender_name',(select lender_name from private.loan_launch_control where id=1)
    ),now()+interval '7 days',
      jsonb_build_object('master_terms',(select jsonb_build_object('id',id,'version',version,'body',body) from private.loan_simulation_terms where id=a.application_master_terms_id),
        'product_terms',(select jsonb_build_object('id',id,'version',version,'body',body) from private.loan_simulation_terms where id=a.application_product_terms_id)),
        (select agreement_reference from private.loan_launch_control where id=1))
    returning id into v_loan_id;


    else
      if (select mode from private.loan_launch_control where id=1) <> 'testing' then raise exception 'Loan service currently not available';end if;
    insert into private.wallet_loan_simulation_offers(application_id,user_id,snapshot,expires_at)
    values(a.id,a.user_id,jsonb_build_object(
      'version','1.0-simulation','loan_reference',v_ref,'loan_type',a.loan_type,
      'customer_name',v_name,'customer_phone',v_phone,'identity_type',a.identity_type,'identity_number',a.identity_number,
      'principal_kes',v_principal,'interest_percent',coalesce(a.interest_percent_snapshot,0),
      'interest_method','flat on principal for the agreed term','interest_kes',v_interest,
      'processing_fee_percent',coalesce(a.processing_fee_percent_snapshot,0),'processing_fee_kes',v_fee,
      'simulated_net_disbursement_kes',v_principal,'total_due_kes',v_total,'term_days',v_term,
      'grace_days',coalesce(a.grace_days_snapshot,0),'overdue_penalty_percent',v_penalty,
      'repayment_schedule',jsonb_build_array(jsonb_build_object(
        'due_days_after_simulation_start',v_term,'amount_kes',v_total)),
      'collateral',case when c.id is null then null else jsonb_build_object(
        'asset_name',c.asset_name,'inspection_value_kes',c.inspection_value_kes,
        'condition',c.condition_grade,'pickup_station_id',c.pickup_station_id,
        'stored_at',c.stored_at,'ownership_proof_type',c.ownership_proof_type,
        'loan_to_value_percent',coalesce(a.asset_ltv_percent_snapshot,s.asset_loan_to_value_percent)) end,
      'approved_by',auth.uid(),'approved_at',now(),'simulation_only',true
    ),now()+interval '7 days')
    returning id into v_loan_id;


    end if;
    update public.wallet_loan_applications set
      application_status='approved',reviewed_at=now(),reviewed_by=auth.uid(),
      partner_notes=nullif(btrim(coalesce(p_partner_notes,'')),''),
      approved_amount_kes=v_principal,approved_term_days=v_term,approved_at=now()
    where id=a.id;

    insert into public.customer_notifications(
      user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
    ) values(
      a.user_id,'wallet_loan',case when a.operating_mode='live' then 'Loan offer ready' else 'Test loan offer ready' end,
      'Review your '||case when a.operating_mode='testing' then 'test ' else '' end||'loan offer '||v_ref||'. No funds were credited.',
      'wallet_loan_application',a.id,'wallet_loan_offer_'||v_loan_id::text,'wallet',
      jsonb_build_object('offer_id',v_loan_id,'loan_type',a.loan_type)
    );
  end if;

  if p_status in ('under_review','rejected') then
    insert into public.customer_notifications(
      user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
    ) values(
      a.user_id,'wallet_loan',
      case when p_status='under_review' then 'Loan application under review' else 'Loan application not approved' end,
      case when p_status='under_review' then 'LEOGO Admin is reviewing your loan application.'
        else 'LEOGO Admin did not approve this loan application.'||
          case when nullif(btrim(coalesce(p_partner_notes,'')),'') is null then '' else ' Reason: '||btrim(p_partner_notes) end
      end,
      'wallet_loan_application',a.id,'wallet_loan_application_'||p_status||'_'||a.id::text,'wallet',
      jsonb_build_object('status',p_status,'loan_type',a.loan_type)
    ) on conflict do nothing;
  end if;

  return p_application_id;
end
$function$
;

create or replace function private.guard_test_loan_start() returns trigger
language plpgsql security definer set search_path='' as $$
declare a public.wallet_loan_applications; s public.wallet_loan_settings; c private.loan_launch_control;
begin
 if new.kind<>'start' then return new;end if;
 select app.* into a from private.wallet_loan_simulation_offers o join public.wallet_loan_applications app on app.id=o.application_id where o.id=new.offer_id;
 if a.id is null then return new;end if;
 select * into s from public.wallet_loan_settings where id=1 for share;
 select * into c from private.loan_launch_control where id=1 for share;
 if c.mode<>'testing' or a.operating_mode<>'testing' or (a.loan_type='savings_history' and not s.applications_enabled)
 or (a.loan_type='asset_secured' and not s.asset_applications_enabled) then raise exception 'Loan service currently not available';end if;
 return new;
end $$;
revoke all on function private.guard_test_loan_start() from public,anon,authenticated;
create or replace trigger guard_test_loan_start before insert on private.wallet_loan_simulation_events for each row execute function private.guard_test_loan_start();
create or replace function public.customer_list_wallet_loan_live_offers() returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 return coalesce((select jsonb_agg((to_jsonb(o)-'agreement_reference'-'user_id'-'terms')||jsonb_build_object('snapshot',o.snapshot||o.terms,
 'started_at',o.disbursed_at,'remaining_kes',l.outstanding_kes,'due_date',l.due_date) order by o.issued_at desc)
 from private.wallet_loan_live_offers o left join public.wallet_loans l on l.id=o.loan_id where o.user_id=auth.uid()),'[]'::jsonb);
end $$;
revoke all on function public.customer_list_wallet_loan_live_offers() from public,anon;
grant execute on function public.customer_list_wallet_loan_live_offers() to authenticated;
create or replace function public.admin_list_wallet_loan_live_offers() returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if not private.is_leogo_admin('approvals.manage') then raise exception 'Approval permission required';end if;
 return coalesce((select jsonb_agg((to_jsonb(o)-'agreement_reference'-'terms')||jsonb_build_object('snapshot',o.snapshot||o.terms,
 'started_at',o.disbursed_at,'remaining_kes',l.outstanding_kes,'due_date',l.due_date) order by o.issued_at desc)
 from private.wallet_loan_live_offers o left join public.wallet_loans l on l.id=o.loan_id),'[]'::jsonb);
end $$;
revoke all on function public.admin_list_wallet_loan_live_offers() from public,anon;
grant execute on function public.admin_list_wallet_loan_live_offers() to authenticated;
create or replace function public.customer_decide_wallet_loan_live_offer(p_offer_id uuid,p_decision text) returns timestamptz
language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_live_offers; s public.wallet_loan_settings; v_type text;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 if p_decision is null or p_decision not in ('accepted','declined') then raise exception 'Choose accept or decline';end if;
 select * into o from private.wallet_loan_live_offers where id=p_offer_id and user_id=auth.uid() for update;
 if not found or o.loan_id is not null then raise exception 'Open offer not found';end if;
 if o.decision=p_decision then return o.decided_at;end if;
 if o.decision is not null or o.expires_at<=now() then raise exception 'Offer already decided or expired';end if;
 v_type:=o.snapshot->>'loan_type';
 select * into s from public.wallet_loan_settings where id=1 for share;
 perform pg_advisory_xact_lock(627243128,1);
 perform 1 from private.loan_launch_control where id=1 for share;
 if p_decision='accepted' and (not private.loan_live_ready(v_type)
  or (v_type='savings_history' and not s.applications_enabled) or (v_type='asset_secured' and not s.asset_applications_enabled)
  or o.terms#>>'{master_terms,id}' is distinct from private.loan_latest_term('master')::text
  or o.terms#>>'{product_terms,id}' is distinct from private.loan_latest_term(v_type)::text
  or o.agreement_reference is distinct from (select agreement_reference from private.loan_launch_control where id=1)) then
  raise exception 'The loan offer is not currently available. Please contact LEOGO customer care';
 end if;
 update private.wallet_loan_live_offers set decision=p_decision,decided_at=now() where id=o.id;
 if p_decision='declined' and v_type='asset_secured' then
   update public.wallet_loan_asset_collateral set custody_status='return_required',release_authorized_at=now(),updated_at=now()
   where application_id=o.application_id and custody_status in ('received','stored');
 end if;
 return now();
end $$;
revoke all on function public.customer_decide_wallet_loan_live_offer(uuid,text) from public,anon;
grant execute on function public.customer_decide_wallet_loan_live_offer(uuid,text) to authenticated;
-- The existing disbursement blocker still rejects everything except one exact
-- credit backed by an accepted real offer and an authorized funding allocation.
create or replace function private.block_wallet_loan_disbursement() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' and old.entry_type='loan_disbursement' then raise exception 'Loan disbursement entries cannot be altered';end if;
 if new.entry_type='loan_disbursement' then
  if tg_op<>'INSERT' or new.direction<>'credit' or not private.is_leogo_super_admin() or not exists(
   select 1 from private.wallet_loan_funding_allocations f join public.wallet_loans l on l.id=f.loan_id
   join private.wallet_loan_live_offers o on o.application_id=l.application_id
   join private.loan_funding_receipts r on r.id=f.receipt_id
   join private.loan_launch_control c on c.id=1
   where f.loan_id=new.loan_id and l.user_id=new.user_id and l.principal_kes=new.amount_kes and f.amount_kes=new.amount_kes
   and f.authorized_by=auth.uid() and o.decision='accepted' and o.loan_id=l.id and o.disbursed_at is not null
   and c.mode='live' and r.agreement_reference=c.agreement_reference and o.agreement_reference=c.agreement_reference
   and new.external_reference=l.loan_reference
  ) then raise exception 'Wallet loan disbursements require an accepted, funded live offer';end if;
 end if;
 return new;
end $$;
revoke all on function private.block_wallet_loan_disbursement() from public,anon,authenticated;
create unique index if not exists wallet_live_loan_single_credit on public.wallet_ledger_entries(loan_id)
 where entry_type='loan_disbursement' and loan_id is not null;
create or replace function public.admin_disburse_wallet_loan_live_offer(p_offer_id uuid,p_confirmed boolean) returns uuid
language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_live_offers; a public.wallet_loan_applications; c private.loan_launch_control;
 s public.wallet_loan_settings; f private.loan_funding_receipts; v_id uuid; v_principal numeric; v_total numeric;
 v_term integer; v_grace integer; v_due date; v_collateral uuid; v_type text;
begin
 if not private.is_leogo_super_admin() then raise exception 'Super Admin access required';end if;
 if p_confirmed is distinct from true then raise exception 'Verify identity, accepted terms and allocated partner funds before disbursement';end if;
 select * into o from private.wallet_loan_live_offers where id=p_offer_id for update;
 if not found or o.decision is distinct from 'accepted' then raise exception 'An accepted live offer is required';end if;
 if o.loan_id is not null then return o.loan_id;end if;
 perform pg_advisory_xact_lock(hashtextextended(o.user_id::text,99251));
 select * into a from public.wallet_loan_applications where id=o.application_id for update;
 select * into s from public.wallet_loan_settings where id=1 for share;
 perform pg_advisory_xact_lock(627243128,1);
 select * into c from private.loan_launch_control where id=1 for update;
 v_type:=a.loan_type;
 if a.operating_mode<>'live' or a.application_status<>'approved' or o.expires_at<=now()
 or not private.loan_live_ready(v_type) or o.agreement_reference is distinct from c.agreement_reference
 or (v_type='savings_history' and not s.applications_enabled) or (v_type='asset_secured' and not s.asset_applications_enabled)
 or o.terms#>>'{master_terms,id}' is distinct from private.loan_latest_term('master')::text
 or o.terms#>>'{product_terms,id}' is distinct from private.loan_latest_term(v_type)::text then
  raise exception 'Loan service or accepted offer unavailable';end if;
 if not exists(select 1 from public.wallet_accounts where user_id=o.user_id and account_status='active') then raise exception 'Customer wallet is not active';end if;
 if exists(select 1 from public.wallet_loans where user_id=o.user_id and status in ('active','overdue')) then raise exception 'Customer already has an active loan';end if;
 perform private.assert_live_loan_identity(a);
 v_principal:=(o.snapshot->>'principal_kes')::numeric;v_total:=(o.snapshot->>'total_due_kes')::numeric;
 v_term:=(o.snapshot->>'term_days')::integer;v_grace:=(o.snapshot->>'grace_days')::integer;
 if v_type='asset_secured' then
  select id into v_collateral from public.wallet_loan_asset_collateral
   where application_id=a.id and custody_status='stored'
   and inspection_value_kes*coalesce(a.asset_ltv_percent_snapshot,s.asset_loan_to_value_percent)/100>=v_principal for update;
  if v_collateral is null then raise exception 'Stored inspected collateral is required';end if;
 end if;
 select * into f from private.loan_funding_receipts where agreement_reference=c.agreement_reference
 and amount_kes-allocated_kes>=v_principal order by verified_at,id limit 1 for update;
 if not found then raise exception 'No sufficiently funded verified receipt; do not disburse';end if;
 v_due:=(now() at time zone 'Africa/Nairobi')::date+v_term;
 insert into public.wallet_loans(loan_reference,application_id,user_id,principal_kes,interest_percent,interest_kes,
 processing_fee_percent,processing_fee_kes,overdue_penalty_percent,total_due_kes,outstanding_kes,term_days,approved_at,
 disbursed_at,due_date,grace_until,approved_by,loan_type,collateral_id,recovery_after_overdue_days)
 values(o.snapshot->>'loan_reference',a.id,o.user_id,v_principal,(o.snapshot->>'interest_percent')::numeric,
 (o.snapshot->>'interest_kes')::numeric,(o.snapshot->>'processing_fee_percent')::numeric,(o.snapshot->>'processing_fee_kes')::numeric,
 (o.snapshot->>'overdue_penalty_percent')::numeric,v_total,v_total,v_term,a.approved_at,now(),v_due,v_due+v_grace,
 a.reviewed_by,v_type,v_collateral,coalesce(a.recovery_after_overdue_days_snapshot,0)) returning id into v_id;
 update private.loan_funding_receipts set allocated_kes=allocated_kes+v_principal where id=f.id;
 insert into private.wallet_loan_funding_allocations(loan_id,receipt_id,amount_kes,authorized_by) values(v_id,f.id,v_principal,auth.uid());
 update private.wallet_loan_live_offers set loan_id=v_id,disbursed_at=now() where id=o.id;
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,loan_id,external_reference,description)
 values(o.user_id,'loan_disbursement','credit',v_principal,v_id,o.snapshot->>'loan_reference','Funded loan disbursement');
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(o.user_id,'wallet_loan','Loan disbursed','Your approved loan of KSh '||v_principal::text||' has been credited to your LEOGO Wallet.',
 'wallet_loan',v_id,'wallet_loan_disbursed_'||v_id::text,'wallet',jsonb_build_object('loan_id',v_id,'amount_kes',v_principal));
 perform private.write_admin_audit('loan.live.disbursed','wallet_loan',v_id::text,null,null,jsonb_build_object('amount_kes',v_principal,'funding_receipt_id',f.id,'offer_id',o.id));
 return v_id;
end $$;
revoke all on function public.admin_disburse_wallet_loan_live_offer(uuid,boolean) from public,anon;
grant execute on function public.admin_disburse_wallet_loan_live_offer(uuid,boolean) to authenticated;
