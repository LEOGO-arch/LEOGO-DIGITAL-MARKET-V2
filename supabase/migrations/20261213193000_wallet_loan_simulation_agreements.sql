-- Development-only terms and a repayment ledger independent of the Wallet.
create table private.loan_simulation_terms (
  id uuid primary key default gen_random_uuid(),
  product text not null check (product in ('master','savings_history','asset_secured','rent_advance')),
  version text not null check (length(btrim(version)) between 1 and 40),
  body text not null check (length(btrim(body)) between 20 and 40000),
  published_at timestamptz,
  published_by uuid references auth.users(id),
  unique (product,version)
);
alter table private.loan_simulation_terms enable row level security;
revoke all on private.loan_simulation_terms from public, anon, authenticated;

create table private.wallet_loan_simulation_events (
  offer_id uuid not null references private.wallet_loan_simulation_offers(id),
  event_id uuid not null,
  kind text not null check (kind in ('start','repayment')),
  amount_kes numeric(14,2) not null check (amount_kes >= 0),
  actor uuid not null references auth.users(id),
  recorded_at timestamptz not null default clock_timestamp(),
  primary key (offer_id,event_id)
);
create unique index wallet_simulation_one_start on private.wallet_loan_simulation_events(offer_id) where kind='start';
alter table private.wallet_loan_simulation_events enable row level security;
revoke all on private.wallet_loan_simulation_events from public, anon, authenticated;

create function public.admin_save_loan_simulation_terms(p_product text,p_version text,p_body text,p_publish boolean default false)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
  if not private.is_leogo_super_admin() then raise exception 'Super Admin access required'; end if;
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
$$;

create function public.get_loan_simulation_terms()
returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('product',t.product,'version',t.version,'body',t.body)
    order by t.product),'[]'::jsonb)
  from (select distinct on (product) product,version,body from private.loan_simulation_terms
        where published_at is not null order by product,published_at desc,id desc) t;
$$;

create function private.snapshot_loan_simulation_terms()
returns trigger language plpgsql security definer set search_path='' as $$
declare master record; product_terms record;
begin
  select id,version,body into master from private.loan_simulation_terms
    where product='master' and published_at is not null order by published_at desc,id desc limit 1;
  select id,version,body into product_terms from private.loan_simulation_terms
    where product=new.snapshot->>'loan_type' and published_at is not null order by published_at desc,id desc limit 1;
  if master.id is null or product_terms.id is null then raise exception 'Publish simulation terms before issuing offers'; end if;
  new.snapshot:=new.snapshot||jsonb_build_object('master_terms',to_jsonb(master),'product_terms',to_jsonb(product_terms));
  return new;
end;
$$;
create trigger snapshot_loan_simulation_terms before insert on private.wallet_loan_simulation_offers
for each row execute function private.snapshot_loan_simulation_terms();

create function private.validate_loan_simulation_acceptance()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if old.decision is null and new.decision='accepted' and (
    (new.snapshot#>>'{master_terms,id}') is distinct from
      (select id::text from private.loan_simulation_terms where product='master' and published_at is not null order by published_at desc,id desc limit 1)
    or (new.snapshot#>>'{product_terms,id}') is distinct from
      (select id::text from private.loan_simulation_terms where product=new.snapshot->>'loan_type' and published_at is not null order by published_at desc,id desc limit 1)
  ) then raise exception 'Offer terms have changed; request a revised offer'; end if;
  return new;
end;
$$;
create trigger validate_loan_simulation_acceptance before update of decision on private.wallet_loan_simulation_offers
for each row execute function private.validate_loan_simulation_acceptance();

create function public.admin_start_wallet_loan_simulation(p_offer_id uuid)
returns timestamptz language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_simulation_offers; started timestamptz;
begin
  if not private.is_leogo_super_admin() then raise exception 'Super Admin access required'; end if;
  select * into o from private.wallet_loan_simulation_offers where id=p_offer_id for update;
  if not found or o.decision is distinct from 'accepted' then raise exception 'An accepted simulation offer is required'; end if;
  select recorded_at into started from private.wallet_loan_simulation_events where offer_id=o.id and kind='start';
  if found then return started; end if;
  if o.snapshot->>'loan_type'='asset_secured' and not exists (
    select 1 from public.wallet_loan_asset_collateral c where c.application_id=o.application_id
    and c.user_id=o.user_id and c.custody_status='stored' and c.inspection_value_kes is not null
  ) then raise exception 'Stored and inspected collateral is required'; end if;
  insert into private.wallet_loan_simulation_events(offer_id,event_id,kind,amount_kes,actor)
    values(o.id,gen_random_uuid(),'start',(o.snapshot->>'principal_kes')::numeric,auth.uid()) returning recorded_at into started;
  perform private.write_admin_audit('loan.simulation.started','loan_simulation_offer',o.id::text,null,null,'{}'::jsonb);
  return started;
end;
$$;

create function public.customer_record_wallet_loan_simulation_repayment(p_offer_id uuid,p_event_id uuid,p_amount numeric)
returns numeric language plpgsql security definer set search_path='' as $$
declare o private.wallet_loan_simulation_offers; remaining numeric; previous numeric;
begin
  if p_event_id is null or p_amount is null or not (p_amount>0 and p_amount<=10000000 and p_amount=round(p_amount,2)) then
    raise exception 'Enter a valid simulated repayment';
  end if;
  select * into o from private.wallet_loan_simulation_offers where id=p_offer_id and user_id=auth.uid() for update;
  if not found or not exists(select 1 from private.wallet_loan_simulation_events where offer_id=o.id and kind='start') then
    raise exception 'Active simulation not found';
  end if;
  select (o.snapshot->>'total_due_kes')::numeric-coalesce(sum(amount_kes),0) into remaining
    from private.wallet_loan_simulation_events where offer_id=o.id and kind='repayment';
  select amount_kes into previous from private.wallet_loan_simulation_events where offer_id=o.id and event_id=p_event_id and kind='repayment';
  if found then
    if previous<>p_amount then raise exception 'Repayment identifier already used'; end if;
    return remaining;
  end if;
  if p_amount>remaining then raise exception 'Amount exceeds the simulation balance'; end if;
  insert into private.wallet_loan_simulation_events(offer_id,event_id,kind,amount_kes,actor)
    values(o.id,p_event_id,'repayment',p_amount,auth.uid());
  return remaining-p_amount;
end;
$$;

revoke all on function private.snapshot_loan_simulation_terms(),private.validate_loan_simulation_acceptance() from public,anon,authenticated;
revoke all on function public.admin_save_loan_simulation_terms(text,text,text,boolean),public.get_loan_simulation_terms(),public.admin_start_wallet_loan_simulation(uuid),public.customer_record_wallet_loan_simulation_repayment(uuid,uuid,numeric) from public,anon;
grant execute on function public.admin_save_loan_simulation_terms(text,text,text,boolean),public.get_loan_simulation_terms(),public.admin_start_wallet_loan_simulation(uuid),public.customer_record_wallet_loan_simulation_repayment(uuid,uuid,numeric) to authenticated;
