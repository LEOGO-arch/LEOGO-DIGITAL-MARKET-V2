-- Development offers are isolated from the spendable wallet and existing loans.
create table private.wallet_loan_simulation_offers (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null unique references public.wallet_loan_applications(id),
  user_id uuid not null references auth.users(id),
  snapshot jsonb not null check (jsonb_typeof(snapshot) = 'object'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  decision text check (decision in ('accepted','declined')),
  decided_at timestamptz,
  check ((decision is null) = (decided_at is null))
);
alter table private.wallet_loan_simulation_offers enable row level security;
revoke all on private.wallet_loan_simulation_offers from public, anon, authenticated;
create index wallet_loan_simulation_offers_owner_idx
  on private.wallet_loan_simulation_offers(user_id, created_at desc);

create function private.block_wallet_loan_disbursement()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.entry_type = 'loan_disbursement' then
    raise exception 'Wallet loan disbursements are disabled during development';
  end if;
  return new;
end;
$$;
revoke all on function private.block_wallet_loan_disbursement() from public, anon, authenticated;
create trigger block_wallet_loan_disbursement
before insert or update of entry_type, amount_kes, direction, user_id, loan_id
on public.wallet_ledger_entries for each row
execute function private.block_wallet_loan_disbursement();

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

    update public.wallet_loan_applications set
      application_status='approved',reviewed_at=now(),reviewed_by=auth.uid(),
      partner_notes=nullif(btrim(coalesce(p_partner_notes,'')),''),
      approved_amount_kes=v_principal,approved_term_days=v_term,approved_at=now()
    where id=a.id;

    insert into public.customer_notifications(
      user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
    ) values(
      a.user_id,'wallet_loan','Simulation loan offer ready',
      'Review your simulation loan offer '||v_ref||'. No funds were credited.',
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
$function$;

create function public.customer_list_wallet_loan_simulation_offers()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',o.id,'snapshot',o.snapshot,'expires_at',o.expires_at,
    'decision',o.decision,'decided_at',o.decided_at
  ) order by o.created_at desc),'[]'::jsonb)
  from private.wallet_loan_simulation_offers o
  where o.user_id = (select auth.uid());
$$;

create function public.customer_decide_wallet_loan_simulation_offer(p_offer_id uuid,p_decision text)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare
  o private.wallet_loan_simulation_offers%rowtype;
begin
  if p_decision is null or p_decision not in ('accepted','declined') then
    raise exception 'Choose accept or decline';
  end if;
  select * into o from private.wallet_loan_simulation_offers
  where id=p_offer_id and user_id=(select auth.uid()) for update;
  if not found then raise exception 'Offer not found'; end if;
  if o.decision=p_decision then return o.decided_at; end if;
  if o.decision is not null or o.expires_at<=clock_timestamp() then
    raise exception 'Offer is closed or expired';
  end if;
  update private.wallet_loan_simulation_offers set decision=p_decision, decided_at=clock_timestamp()
  where id=o.id returning decided_at into o.decided_at;
  return o.decided_at;
end;
$$;

revoke all on function public.customer_list_wallet_loan_simulation_offers() from public, anon;
revoke all on function public.customer_decide_wallet_loan_simulation_offer(uuid,text) from public, anon;
grant execute on function public.customer_list_wallet_loan_simulation_offers() to authenticated;
grant execute on function public.customer_decide_wallet_loan_simulation_offer(uuid,text) to authenticated;
