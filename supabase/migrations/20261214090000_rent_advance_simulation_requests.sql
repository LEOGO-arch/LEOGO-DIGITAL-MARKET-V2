-- The request queue uses existing rent-plan verification and simulation-only offer issuance.
create table private.rent_advance_simulation_requests (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.rent_installment_applications(id),
  customer_id uuid not null references auth.users(id),
  amount numeric(14,2) not null check (amount > 0),
  term_days integer not null check (term_days between 1 and 3650),
  status text not null default 'pending' check (status in ('pending','offered','rejected')),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  review_note text,
  offer_id uuid references private.wallet_loan_simulation_offers(id)
);
create unique index rent_advance_one_pending_request
  on private.rent_advance_simulation_requests(plan_id) where status='pending';
alter table private.rent_advance_simulation_requests enable row level security;
revoke all on private.rent_advance_simulation_requests from public,anon,authenticated;

create function private.is_rent_advance_qa_customer(p_customer uuid)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare v_allowed boolean;
begin
  if to_regclass('public.rent_advance_simulations') is null
     or to_regclass('private.loan_simulation_staging_testers') is null then
    return false;
  end if;
  execute 'select exists(select 1 from private.loan_simulation_staging_testers where user_id=$1)'
    into v_allowed using p_customer;
  return v_allowed;
end $$;
revoke all on function private.is_rent_advance_qa_customer(uuid) from public,anon,authenticated;

create function public.rent_advance_simulation_request_state(p_admin boolean)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_plans jsonb;
declare v_requests jsonb;
begin
  if to_regclass('public.rent_advance_simulations') is null then
    return jsonb_build_object('available',false);
  end if;
  if p_admin is true then
    if not private.is_leogo_super_admin() then
      raise exception 'Super Admin access required' using errcode='42501';
    end if;
  elsif not private.is_rent_advance_qa_customer(auth.uid()) then
    return jsonb_build_object('available',false);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'estate',p.estate,'rent',p.monthly_rent)
    order by p.id),'[]'::jsonb) into v_plans
  from public.rent_installment_applications p
  where p_admin is not true and p.customer_id=auth.uid() and p.status='active'
    and p.landlord_verified_at is not null and p.customer_accepted_at is not null;

  select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'amount',r.amount,'term_days',r.term_days,
    'status',r.status,'review_note',r.review_note,'created_at',r.created_at,'estate',p.estate)
    order by r.created_at desc),'[]'::jsonb) into v_requests
  from private.rent_advance_simulation_requests r
  join public.rent_installment_applications p on p.id=r.plan_id
  where (p_admin is true and r.status='pending') or r.customer_id=auth.uid();
  return jsonb_build_object('available',true,'plans',v_plans,'requests',v_requests);
end $$;

create function public.request_rent_advance_simulation(p_plan uuid,p_amount numeric,p_term_days integer)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_request uuid;
begin
  if not private.is_rent_advance_qa_customer(auth.uid()) then
    raise exception 'A staging Rent Advance QA account is required' using errcode='42501';
  end if;
  if p_amount is null or p_amount<>round(p_amount,2) or p_term_days is null
     or p_term_days not between 1 and 3650 then
    raise exception 'Enter an amount to two decimal places and a repayment term of 1–3650 days';
  end if;
  perform 1 from public.rent_installment_applications
  where id=p_plan and customer_id=auth.uid() for update;
  if not found then raise exception 'Rent plan not found'; end if;
  perform private.check_rent_advance_simulation(p_plan,p_amount,'Staging customer eligibility check');
  if exists(select 1 from private.wallet_loan_simulation_offers where rent_application_id=p_plan) then
    raise exception 'A simulation agreement already exists for this rent plan';
  end if;
  insert into private.rent_advance_simulation_requests(plan_id,customer_id,amount,term_days)
  values(p_plan,auth.uid(),p_amount,p_term_days)
  on conflict(plan_id) where status='pending' do nothing returning id into v_request;
  if v_request is null then
    select id into strict v_request from private.rent_advance_simulation_requests
    where plan_id=p_plan and status='pending' and amount=p_amount and term_days=p_term_days;
  end if;
  return v_request;
exception when no_data_found then
  raise exception 'A request for this plan is already awaiting review';
end $$;

create function public.review_rent_advance_simulation_request(p_request uuid,p_approve boolean,p_note text)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_request private.rent_advance_simulation_requests;
declare v_offer uuid;
declare v_status text;
begin
  if to_regclass('public.rent_advance_simulations') is null or not private.is_leogo_super_admin() then
    raise exception 'Staging Super Admin access required' using errcode='42501';
  end if;
  if p_approve is null or length(trim(coalesce(p_note,''))) not between 15 and 1000 then
    raise exception 'Record a 15–1000 character review note';
  end if;
  select * into v_request from private.rent_advance_simulation_requests where id=p_request;
  if not found then raise exception 'Pending Rent Advance request not found'; end if;
  -- Lock the rent plan before the request in both intake and review.
  perform 1 from public.rent_installment_applications where id=v_request.plan_id for update;
  select * into v_request from private.rent_advance_simulation_requests where id=p_request for update;
  if v_request.status<>'pending' or not private.is_rent_advance_qa_customer(v_request.customer_id) then
    raise exception 'Pending Rent Advance request not found';
  end if;
  if p_approve then
    v_offer:=public.rent_admin_issue_advance_simulation_offer(v_request.plan_id,v_request.amount,p_note,v_request.term_days);
    v_status:='offered';
  else
    v_status:='rejected';
  end if;
  update private.rent_advance_simulation_requests set status=v_status,review_note=btrim(p_note),
    reviewed_at=now(),offer_id=v_offer where id=p_request;
  perform private.write_admin_audit('rent.advance.simulation.request_reviewed','rent_advance_simulation_request',
    p_request::text,null,null,jsonb_build_object('status',v_status,'offer_id',v_offer));
  return v_offer;
end $$;

revoke all on function public.rent_advance_simulation_request_state(boolean),
  public.request_rent_advance_simulation(uuid,numeric,integer),
  public.review_rent_advance_simulation_request(uuid,boolean,text) from public,anon;
grant execute on function public.rent_advance_simulation_request_state(boolean),
  public.request_rent_advance_simulation(uuid,numeric,integer),
  public.review_rent_advance_simulation_request(uuid,boolean,text) to authenticated;
