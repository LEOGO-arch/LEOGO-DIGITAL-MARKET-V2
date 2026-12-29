-- Group checkout reserves capacity before showing the Till. Only joined
-- participations affect MOQ, fulfillment and seller settlement.
begin;

create table private.group_order_payment_reservations (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.group_order_campaigns(id) on delete restrict,
  customer_id uuid not null references auth.users(id),
  product_name text not null,
  quantity numeric not null check (quantity > 0 and quantity = trunc(quantity)),
  amount_kes numeric(18,2) not null check (amount_kes > 0),
  destination jsonb not null,
  created_at timestamptz not null,
  expires_at timestamptz not null check (expires_at > created_at),
  status text not null default 'reserved' check (status in ('reserved','joined','reported','refund_due','refunded','rejected')),
  participation_id uuid references public.group_order_participations(id),
  payment_reference text,
  paid_amount_kes numeric(18,2),
  payer_phone text,
  paid_at timestamptz,
  refund_reference text
);
alter table private.group_order_payment_reservations enable row level security;
revoke all on private.group_order_payment_reservations from public, anon, authenticated;
create index group_payment_hold_capacity on private.group_order_payment_reservations(campaign_id, expires_at)
  where status='reserved';
create index group_payment_hold_customer on private.group_order_payment_reservations(customer_id, created_at desc);
create index group_payment_hold_review on private.group_order_payment_reservations(created_at)
  where status in ('reported','refund_due');

-- Keep the existing participation, notification and settlement machinery
-- behind the reservation RPC. Cached callers must refresh before paying.
alter function public.customer_join_group_order_v2(uuid,numeric,text,text,uuid) set schema private;
alter function private.customer_join_group_order_v2(uuid,numeric,text,text,uuid) rename to group_order_join_reserved;
revoke all on function private.group_order_join_reserved(uuid,numeric,text,text,uuid) from public, anon, authenticated;
create function public.customer_join_group_order_v2(p_campaign_id uuid,p_quantity numeric,p_payment_method text,p_payment_reference text,p_account_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  raise exception 'Refresh LEOGO and reserve your units before paying for a Group Order';
end;
$$;
revoke all on function public.customer_join_group_order_v2(uuid,numeric,text,text,uuid) from public, anon;
grant execute on function public.customer_join_group_order_v2(uuid,numeric,text,text,uuid) to authenticated;
-- The old customer script must also fail closed before it can display a Till.
alter function public.customer_group_payment_destination() set schema private;
revoke all on function private.customer_group_payment_destination() from public, anon, authenticated;

-- Replace the single destination lookup in the installed join function.
-- Keep all participation, approval, idempotency, price and notification rules.
do $$
declare definition text;
begin
  select pg_get_functiondef('private.group_order_join_reserved(uuid,numeric,text,text,uuid)'::regprocedure) into definition;
  if strpos(definition,'public.customer_group_payment_destination()')=0
     or strpos(definition,'perform private.close_expired_group_campaigns();')=0 then
    raise exception 'Installed Group Order join function differs from the reviewed definition';
  end if;
  -- The outer RPC runs expiry cleanup before taking the campaign lock.
  execute replace(replace(definition,'public.customer_group_payment_destination()','private.customer_group_payment_destination()'),
    'perform private.close_expired_group_campaigns();','');
end;
$$;

create function private.group_order_payment_open(c public.group_order_campaigns, at_time timestamptz)
returns boolean language sql stable set search_path='' as $$
  select c.group_approval_status='approved' and c.approved_item_snapshot is not null
    and c.status in ('collecting_orders','moq_reached') and c.closed_at is null
    and at_time >= c.opening_at and at_time < c.closing_at
    and exists (
      select 1 from public.seller_products p
      join public.seller_accounts s on s.user_id=p.seller_id
      where p.id=c.product_id and p.seller_id=c.seller_id and p.fulfilment_type='group_order'
        and p.product_approval_status='approved' and p.listing_status='active'
        and p.availability_status in ('available','out_of_stock') and s.application_status='approved'
        and not p.has_variants
        and not exists(select 1 from public.seller_product_variants v where v.product_id=p.id)
    );
$$;
revoke all on function private.group_order_payment_open(public.group_order_campaigns,timestamptz) from public, anon, authenticated;

create function private.group_order_reservation_view(r private.group_order_payment_reservations, include_till boolean default false)
returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('id',r.id,'campaign_id',r.campaign_id,'product_name',r.product_name,
    'quantity',r.quantity,'amount_kes',r.amount_kes,'expires_at',r.expires_at,
    'participation_id',r.participation_id,'status',case when r.status='reserved' and r.expires_at<=statement_timestamp() then 'expired' else r.status end,
    'payment_reference',r.payment_reference,'paid_amount_kes',r.paid_amount_kes,'refund_reference',r.refund_reference)
    || case when include_till then jsonb_build_object('destination',r.destination) else '{}'::jsonb end;
$$;
revoke all on function private.group_order_reservation_view(private.group_order_payment_reservations,boolean) from public, anon, authenticated;

create function public.customer_reserve_group_order(p_campaign_id uuid,p_quantity numeric,p_existing_reservation_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid:=auth.uid();
  c public.group_order_campaigns%rowtype;
  r private.group_order_payment_reservations%rowtype;
  destination jsonb;
  reserved_at timestamptz;
  held numeric;
  capacity numeric;
  amount numeric;
begin
  if uid is null then raise exception 'Sign in required'; end if;
  if p_quantity is null or p_quantity<1 or p_quantity>1000000 or p_quantity<>trunc(p_quantity) then
    raise exception 'Quantity must be a positive whole number';
  end if;
  select * into c from public.group_order_campaigns where id=p_campaign_id for update;
  if not found then raise exception 'Group Order not found'; end if;
  reserved_at:=clock_timestamp();
  if not coalesce(private.group_order_payment_open(c,reserved_at),false) then
    raise exception 'This Group Order is not currently accepting reservations. Do not pay.';
  end if;
  destination:=private.customer_group_payment_destination();
  if destination is null then raise exception 'Official Till unavailable. Do not pay.'; end if;
  amount:=round(c.customer_unit_price_kes*p_quantity,2);
  if amount<=0 then raise exception 'Group Order amount must be positive'; end if;

  select * into r from private.group_order_payment_reservations
    where campaign_id=c.id and customer_id=uid and status='reserved' and expires_at>reserved_at;
  if p_existing_reservation_id is not null and r.id is distinct from p_existing_reservation_id then
    raise exception 'The reservation expired. If you already paid, report your receipt.';
  end if;
  if found then
    if r.quantity<>p_quantity then
      raise exception 'You already have units reserved. Open My Group Orders to continue or wait for the reservation to expire.';
    end if;
    if r.amount_kes<>amount or r.destination->>'id' is distinct from destination->>'id'
       or r.destination->>'till_number' is distinct from destination->>'till_number' then
      raise exception 'Payment terms changed. Do not pay. If you already paid, report your receipt in My Group Orders.';
    end if;
    return private.group_order_reservation_view(r,true);
  end if;

  -- A campaign that closes at MOQ must leave room for all unexpired holds.
  capacity:=least(c.maximum_quantity,case when c.close_policy='moq' then c.minimum_quantity end);
  select coalesce(sum(quantity),0) into held from private.group_order_payment_reservations
    where campaign_id=c.id and status='reserved' and expires_at>reserved_at;
  if capacity is not null and c.quantity_committed+held+p_quantity>capacity then
    raise exception 'Only % units remain available to reserve. Do not pay.',greatest(0,capacity-c.quantity_committed-held);
  end if;
  insert into private.group_order_payment_reservations(campaign_id,customer_id,product_name,quantity,amount_kes,destination,created_at,expires_at)
  values(c.id,uid,coalesce(c.approved_item_snapshot->>'name','Group Order'),p_quantity,amount,destination,reserved_at,
         least(c.closing_at,reserved_at+interval '10 minutes')) returning * into r;
  return private.group_order_reservation_view(r,true);
end;
$$;

create function public.customer_list_group_payment_reservations()
returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(private.group_order_reservation_view(r) order by r.created_at desc),'[]'::jsonb)
  from private.group_order_payment_reservations r
  where r.customer_id=auth.uid() and r.status<>'joined'
    and (r.status<>'reserved' or r.created_at>statement_timestamp()-interval '30 days');
$$;

create function public.customer_submit_group_reservation_payment(p_reservation_id uuid,p_payment_reference text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid:=auth.uid();
  r private.group_order_payment_reservations%rowtype;
  c public.group_order_campaigns%rowtype;
  reference text:=private.marketplace_reference(p_payment_reference);
  current_destination jsonb;
  receipt_time timestamptz;
  result jsonb;
begin
  if uid is null then raise exception 'Sign in required'; end if;
  if reference is null then raise exception 'Enter a valid M-Pesa payment reference'; end if;
  select * into r from private.group_order_payment_reservations where id=p_reservation_id and customer_id=uid;
  if not found then raise exception 'Reservation not found'; end if;
  -- Existing Group Order operations perform expiry cleanup before taking the campaign lock.
  perform private.close_expired_group_campaigns();
  select * into c from public.group_order_campaigns where id=r.campaign_id for update;
  select * into r from private.group_order_payment_reservations where id=p_reservation_id and customer_id=uid for update;
  if r.status='rejected' and r.payment_reference is distinct from reference then
    update private.group_order_payment_reservations set status='reported',payment_reference=reference
      where id=r.id returning * into r;
    return private.group_order_reservation_view(r);
  end if;
  if r.status<>'reserved' then
    if r.payment_reference is distinct from reference then raise exception 'A different reference was already recorded for this reservation'; end if;
    return private.group_order_reservation_view(r);
  end if;
  receipt_time:=clock_timestamp();
  current_destination:=private.customer_group_payment_destination();
  if r.expires_at>receipt_time and private.group_order_payment_open(c,receipt_time)
     and round(c.customer_unit_price_kes*r.quantity,2)=r.amount_kes
     and r.destination->>'id'=current_destination->>'id'
     and r.destination->>'till_number'=current_destination->>'till_number'
     and (c.maximum_quantity is null or c.quantity_committed+r.quantity<=c.maximum_quantity)
     and (c.close_policy<>'moq' or c.quantity_committed+r.quantity<=c.minimum_quantity) then
    result:=private.group_order_join_reserved(c.id,r.quantity,'till',reference,(r.destination->>'id')::uuid);
    update private.group_order_payment_reservations set status='joined',payment_reference=reference,
      participation_id=(result->>'participation_id')::uuid where id=r.id returning * into r;
  else
    -- A late or interrupted checkout remains visible to finance. Reporting a
    -- reference proves no payment and has no effect on campaign quantities.
    update private.group_order_payment_reservations set status='reported',payment_reference=reference
      where id=r.id returning * into r;
  end if;
  return private.group_order_reservation_view(r);
end;
$$;

create function public.admin_list_group_payment_exceptions()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  can_verify boolean:=private.is_leogo_admin('orders.payment_verify');
  can_refund boolean:=private.is_leogo_admin('settlements.manage');
begin
  return coalesce((
    select jsonb_agg(private.group_order_reservation_view(r)
      || jsonb_build_object('till_number',r.destination->>'till_number','campaign_reference',c.campaign_reference,
        'can_verify',can_verify,'can_refund',can_refund) order by r.created_at)
    from (select * from private.group_order_payment_reservations
          where (can_verify or can_refund) and status in ('reported','refund_due')
          order by created_at,id limit 100) r
    join public.group_order_campaigns c on c.id=r.campaign_id
  ),'[]'::jsonb);
end;
$$;

create function public.admin_review_group_payment_exception(p_reservation_id uuid,p_action text,p_evidence jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare
  r private.group_order_payment_reservations%rowtype;
  reference text:=private.marketplace_reference(p_evidence->>'reference');
  amount numeric;
  phone text;
  evidence_time timestamptz;
  reviewed_at timestamptz:=clock_timestamp();
begin
  if p_action='refund' then
    if not coalesce(private.is_leogo_admin('settlements.manage'),false) then raise exception 'Refund management permission required'; end if;
  elsif p_action in ('verify','reject') then
    if not coalesce(private.is_leogo_admin('orders.payment_verify'),false) then raise exception 'Payment verification permission required'; end if;
  else
    raise exception 'Unsupported Group Order payment review action';
  end if;
  select * into r from private.group_order_payment_reservations where id=p_reservation_id for update;
  if not found then raise exception 'Payment report not found'; end if;
  if p_action in ('verify','reject') and r.status<>'reported' then raise exception 'Payment report was already reviewed'; end if;
  if p_action='refund' and r.status<>'refund_due' then raise exception 'Payment report is not eligible for a refund'; end if;
  if p_action in ('verify','refund') then
    amount:=(p_evidence->>'amount')::numeric;
    phone:=private.group_normalized_phone(p_evidence->>'phone');
    evidence_time:=(p_evidence->>'at')::timestamptz;
    if reference is null or amount is null or amount<=0 or amount>9999999999999999.99 or amount<>round(amount,2)
       or phone is null or evidence_time is null or not isfinite(evidence_time) or evidence_time>reviewed_at+interval '5 minutes' then
      raise exception 'Enter valid independent reference, amount, phone and transfer time';
    end if;
  end if;
  if p_action='verify' then
    if reference is distinct from r.payment_reference or btrim(p_evidence->>'till_number') is distinct from r.destination->>'till_number'
       or evidence_time<date_trunc('minute',r.created_at) then
      raise exception 'Receipt must match the reported reference, reserved Till and payment time';
    end if;
    perform private.group_claim_reference(reference,'group_payment',r.id,amount,
      jsonb_build_object('account_id',r.destination->>'id','till_number',r.destination->>'till_number','received_at',evidence_time,'payer_phone',phone));
    update private.group_order_payment_reservations set status='refund_due',paid_amount_kes=amount,payer_phone=phone,paid_at=evidence_time where id=r.id;
  elsif p_action='refund' then
    if amount is distinct from r.paid_amount_kes or phone is distinct from r.payer_phone or evidence_time<r.paid_at then
      raise exception 'Refund must match the full verified amount and original payer with a valid transfer time';
    end if;
    perform private.group_claim_reference(reference,'group_refund',r.id,amount,
      jsonb_build_object('recipient_phone',phone,'refunded_at',evidence_time));
    update private.group_order_payment_reservations set status='refunded',refund_reference=reference where id=r.id;
  else
    if nullif(btrim(p_evidence->>'notes'),'') is null then raise exception 'Record a reason for rejecting the report'; end if;
    update private.group_order_payment_reservations set status='rejected' where id=r.id;
  end if;
  perform private.write_admin_audit('group_order.reservation_payment.'||p_action,'group_order_payment_reservation',r.id::text,
    jsonb_build_object('status',r.status),null,
    jsonb_build_object('campaign_id',r.campaign_id,'reference',reference,'amount_kes',amount,'notes',p_evidence->>'notes'));
end;
$$;

revoke all on function public.customer_reserve_group_order(uuid,numeric,uuid), public.customer_list_group_payment_reservations(),
  public.customer_submit_group_reservation_payment(uuid,text), public.admin_list_group_payment_exceptions(),
  public.admin_review_group_payment_exception(uuid,text,jsonb) from public, anon;
grant execute on function public.customer_reserve_group_order(uuid,numeric,uuid), public.customer_list_group_payment_reservations(),
  public.customer_submit_group_reservation_payment(uuid,text), public.admin_list_group_payment_exceptions(),
  public.admin_review_group_payment_exception(uuid,text,jsonb) to authenticated;

commit;
