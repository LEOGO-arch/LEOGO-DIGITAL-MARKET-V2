-- Group / Global Orders: verified order prepayments, individual receipt and exact refund/settlement evidence.
-- Ordinary marketplace, weekend shopping, savings, lending and rent settings remain unchanged.
-- Refuse rollout if a payment claim appeared after the zero-record audit.
do $$ begin if exists(select 1 from public.group_order_participations) then raise exception 'Existing Group Order claims require individual reconciliation before this migration'; end if; end $$;
alter table public.group_order_participations add column if not exists customer_confirmed_at timestamptz;
create table if not exists private.group_order_receipt_details (
 participation_id uuid primary key references public.group_order_participations(id) on delete restrict,
 account_id uuid not null references public.payment_accounts(id),
 account_snapshot jsonb not null,
 paid_at timestamptz,
 payer_phone text,
 verified_by uuid references auth.users(id),
 check (payer_phone is null or payer_phone ~ '^254[17][0-9]{8}$')
);
create table if not exists private.group_order_settlement_terms (
 campaign_id uuid primary key references public.group_order_campaigns(id) on delete restrict,
 seller_unit_net_kes numeric(18,2) not null check(seller_unit_net_kes>0),
 agreed_by uuid not null references auth.users(id),
 agreed_at timestamptz not null default now()
);
alter table private.group_order_receipt_details enable row level security;
alter table private.group_order_settlement_terms enable row level security;
revoke all on private.group_order_receipt_details, private.group_order_settlement_terms from public,anon,authenticated;
alter table private.marketplace_reconciled_references drop constraint marketplace_reconciled_references_payment_kind_check;
alter table private.marketplace_reconciled_references add constraint marketplace_reconciled_references_payment_kind_check check(payment_kind in ('marketplace_order','cod_upfront','seller_settlement','weekend_payment','weekend_refund','group_payment','group_refund'));
create or replace function public.customer_group_payment_destination()
returns jsonb language sql stable security definer set search_path='' as $$
select jsonb_build_object('id',p.id,'display_name',p.display_name,'business_name',p.business_name,'till_number',p.till_number,'instructions',p.instructions)
from public.payment_account_assignments a join public.payment_accounts p on p.id=a.account_id
where auth.uid() is not null and a.function_code='marketplace_orders' and p.status='active' and p.account_type='mpesa_till'
and nullif(btrim(p.till_number),'') is not null limit 1;
$$;
revoke all on function public.customer_group_payment_destination() from public,anon;
grant execute on function public.customer_group_payment_destination() to authenticated;

create or replace function private.group_normalized_phone(p text)
returns text language sql immutable set search_path='' as $$
select case when v~'^254[17][0-9]{8}$' then v when v~'^0[17][0-9]{8}$' then '254'||substr(v,2) end
from (select regexp_replace(btrim(coalesce(p,'')),'[+[:space:]-]','','g') v) s;
$$;
revoke all on function private.group_normalized_phone(text) from public,anon,authenticated;

create or replace function private.group_claim_reference(p_ref text,p_kind text,p_id uuid,p_amount numeric,p_snapshot jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(p_ref);
begin
 if r is null or p_kind not in('group_payment','group_refund') or p_amount<=0 then raise exception 'Invalid group payment evidence'; end if;
 perform private.marketplace_assert_reference_available(r,p_kind,p_id);
 if exists(select 1 from private.service_reconciled_references x where x.reference=r)
 or exists(select 1 from private.weekend_payment_evidence x where private.marketplace_reference(x.provider_reference)=r)
 or exists(select 1 from public.weekend_shopping_refunds x where private.marketplace_reference(x.refund_reference)=r)
 or exists(select 1 from public.group_order_participations x where ((x.id<>p_id or p_kind<>'group_payment') and x.payment_status in ('verified_paid','refunded') and private.marketplace_reference(x.payment_reference)=r) or ((x.id<>p_id or p_kind<>'group_refund') and x.refund_status='refunded' and private.marketplace_reference(x.refund_reference)=r))
 then raise exception 'This transaction reference has already been reconciled'; end if;
 insert into private.marketplace_reconciled_references(reference,payment_kind,record_id,amount_kes,account_snapshot,verified_by)
 values(r,p_kind,p_id,p_amount,p_snapshot,auth.uid());
end; $$;
revoke all on function private.group_claim_reference(text,text,uuid,numeric,jsonb) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.customer_join_group_order_v2(p_campaign_id uuid, p_quantity numeric, p_payment_method text, p_payment_reference text, p_account_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  c public.group_order_campaigns%rowtype;
  v_id uuid;
  v_ref text;
  v_new_qty numeric;
  v_moq_new boolean:=false;
  v_account jsonb;
  v_existing public.group_order_participations%rowtype;
  v_payment_ref text:=private.marketplace_reference(p_payment_reference);
begin
  if v_uid is null then
    raise exception 'Sign in required';
  end if;
  if p_quantity is null or p_quantity<=0 or p_quantity<>trunc(p_quantity) or p_quantity>1000000 then
    raise exception 'Quantity must be a positive whole number';
  end if;
  if p_payment_method is distinct from 'till' or v_payment_ref is null then
    raise exception 'Use the official LEOGO Till and enter a valid transaction reference';
  end if;
  perform private.close_expired_group_campaigns();

  select *
  into c
  from public.group_order_campaigns
  where id=p_campaign_id
  for update;

  if not found then
    raise exception 'Group order not found';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_payment_ref,93371));
  select * into v_existing from public.group_order_participations where private.marketplace_reference(payment_reference)=v_payment_ref and payment_status<>'rejected' limit 1;
  if found then
    if v_existing.customer_id=v_uid and v_existing.campaign_id=c.id and v_existing.quantity=p_quantity and exists(select 1 from private.group_order_receipt_details d where d.participation_id=v_existing.id and d.account_id=p_account_id) then
      return jsonb_build_object('ok',true,'participation_id',v_existing.id,'participation_reference',v_existing.participation_reference,'campaign_id',c.id,'quantity_committed',c.quantity_committed,'minimum_quantity',c.minimum_quantity,'moq_reached_now',false);
    end if;
    raise exception 'This payment reference already has a Group Order claim';
  end if;
  if exists(select 1 from private.marketplace_reconciled_references where reference=v_payment_ref) or exists(select 1 from private.service_reconciled_references where reference=v_payment_ref) or exists(select 1 from private.aftersales_reconciled_references where reference=v_payment_ref) then raise exception 'This payment reference was already reconciled'; end if;
  v_account:=public.customer_group_payment_destination();
  if v_account is null or (v_account->>'id')::uuid is distinct from p_account_id then raise exception 'The official payment destination changed; refresh before paying'; end if;
  if round(c.customer_unit_price_kes*p_quantity,2)<=0 then raise exception 'Group Order amount must be positive'; end if;
  if not exists (
    select 1
    from public.seller_products p
    join public.seller_accounts s on s.user_id=p.seller_id
    where p.id=c.product_id
      and p.seller_id=c.seller_id
      and p.fulfilment_type='group_order'
      and p.product_approval_status='approved'
      and p.listing_status='active'
      and p.availability_status in ('available','out_of_stock')
      and s.application_status='approved'
  ) then
    raise exception 'This Group Order product is not currently available';
  end if;

  if c.status not in ('collecting_orders','moq_reached') then
    raise exception 'This campaign is not accepting new orders';
  end if;
  if now()<c.opening_at then
    raise exception 'This campaign has not opened yet';
  end if;
  if now()>=c.closing_at or c.closed_at is not null then
    raise exception 'This campaign has closed';
  end if;
  if c.close_policy='moq' and c.quantity_committed>=c.minimum_quantity then
    raise exception 'This campaign closed when MOQ was reached';
  end if;

  v_new_qty:=c.quantity_committed+p_quantity;
  if c.maximum_quantity is not null and v_new_qty>c.maximum_quantity then
    raise exception 'Only % units remain available',greatest(c.maximum_quantity-c.quantity_committed,0);
  end if;

  v_ref:='JOIN-'||to_char(clock_timestamp() at time zone 'Africa/Nairobi','YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));

  insert into public.group_order_participations(
    participation_reference,campaign_id,customer_id,quantity,unit_price_kes,amount_kes,
    payment_method,payment_reference,payment_status
  )
  values(
    v_ref,c.id,v_uid,p_quantity,c.customer_unit_price_kes,
    round(p_quantity*c.customer_unit_price_kes,2),
    p_payment_method,
    v_payment_ref,
    'submitted'
  )
  returning id into v_id;
  insert into private.group_order_receipt_details(participation_id,account_id,account_snapshot) values(v_id,p_account_id,v_account);

  perform private.refresh_group_campaign_totals(c.id);
  select * into c from public.group_order_campaigns where id=c.id;

  if c.quantity_committed>=c.minimum_quantity and c.status='collecting_orders' then
    v_moq_new:=true;
    update public.group_order_campaigns
    set status='moq_reached',
        moq_reached_at=now(),
        closed_at=case when close_policy='moq' then now() else closed_at end,
        updated_at=now()
    where id=c.id;

    insert into public.partner_notifications(
      user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
    )
    values(
      c.seller_id,'seller','group_order_moq_reached','Group order MOQ reached',
      'Your campaign reached its MOQ. You may begin preparation after Admin confirms the order.',
      'group_order_campaign',c.id,'group_orders',
      jsonb_build_object('campaign_reference',c.campaign_reference)
    );

    insert into public.customer_notifications(
      user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
    )
    select distinct
      customer_id,'group_order','Group order MOQ reached',
      'The MOQ target has been reached. Follow shipment progress in My Activity.',
      'group_order_campaign',c.id,'group_order_moq_'||c.id::text,'orders',
      jsonb_build_object('campaign_reference',c.campaign_reference)
    from public.group_order_participations
    where campaign_id=c.id
    on conflict do nothing;
  end if;

  insert into public.partner_notifications(
    user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
  )
  values(
    c.seller_id,'seller','group_order_joined','Customer joined group order',
    'A customer committed '||p_quantity||' unit(s) to '||c.campaign_reference||'.',
    'group_order_campaign',c.id,'group_orders',
    jsonb_build_object('participation_id',v_id,'quantity',p_quantity)
  );

  return jsonb_build_object(
    'ok',true,
    'participation_id',v_id,
    'participation_reference',v_ref,
    'campaign_id',c.id,
    'quantity_committed',c.quantity_committed,
    'minimum_quantity',c.minimum_quantity,
    'moq_reached_now',v_moq_new
  );
end
$function$;

revoke all on function public.customer_join_group_order_v2(uuid,numeric,text,text,uuid) from public,anon;
grant execute on function public.customer_join_group_order_v2(uuid,numeric,text,text,uuid) to authenticated;
create or replace function public.customer_join_group_order(p_campaign_id uuid,p_quantity numeric,p_payment_method text,p_payment_reference text default null)
returns jsonb language plpgsql security definer set search_path='' as $$ begin raise exception 'Refresh LEOGO to use secure Group Order payment'; end $$;
CREATE OR REPLACE FUNCTION public.admin_review_group_order_payment(p_participation_id uuid, p_decision text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p public.group_order_participations%rowtype;
  c public.group_order_campaigns%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_terminal_refund boolean:=false;
  d private.group_order_receipt_details%rowtype;
  e jsonb; r text; payer text; received_at timestamptz;
begin
  if not private.is_leogo_admin('orders.payment_verify') then
    raise exception 'Payment verification permission required';
  end if;
  if p_decision is null or p_decision not in ('verify','reject') then
    raise exception 'Unsupported payment decision';
  end if;

  perform private.close_expired_group_campaigns();

  select * into p from public.group_order_participations where id=p_participation_id;

  if not found then
    raise exception 'Participation not found';
  end if;
  if p.payment_status<>'submitted' then
    raise exception 'Payment has already been reviewed';
  end if;

  select *
  into c
  from public.group_order_campaigns
  where id=p.campaign_id
  for update;

  select * into p from public.group_order_participations where id=p_participation_id for update;
  if p.payment_status<>'submitted' then raise exception 'Payment has already been reviewed'; end if;
  if p_decision='verify' then
    select * into d from private.group_order_receipt_details where participation_id=p.id for update;
    if not found or p.payment_method<>'till' then raise exception 'Missing official payment destination snapshot; reconcile manually'; end if;
    begin e:=p_notes::jsonb; exception when others then raise exception 'Refresh LEOGO and enter independently verified payment evidence'; end;
    r:=private.marketplace_reference(e->>'reference'); payer:=private.group_normalized_phone(e->>'payer_phone'); received_at:=(e->>'received_at')::timestamptz;
    if r is null or r is distinct from private.marketplace_reference(p.payment_reference) or (e->>'amount')::numeric is distinct from p.amount_kes
       or btrim(e->>'till_number') is distinct from d.account_snapshot->>'till_number' or payer is null or received_at is null
       or received_at<c.opening_at or received_at>now()+interval '5 minutes' then raise exception 'Reference, exact amount, official Till, payer and received time must match the independent receipt'; end if;
    if received_at>least(c.closing_at,coalesce(c.closed_at,c.closing_at)) and c.status not in ('moq_failed_closed','cancelled','refund_pending') then raise exception 'Receipt is after the payment window; reconcile manually before release';end if;
    perform private.group_claim_reference(r,'group_payment',p.id,p.amount_kes,jsonb_build_object('account_id',d.account_id,'till_number',d.account_snapshot->>'till_number','received_at',received_at,'payer_phone',payer));
    update private.group_order_receipt_details set paid_at=received_at,payer_phone=payer,verified_by=auth.uid() where participation_id=p.id;
  end if;

  if c.status='refunded' then
    raise exception 'This Group Order has already completed refund resolution';
  end if;

  v_before:=to_jsonb(p);
  v_terminal_refund:=c.status in ('moq_failed_closed','cancelled','refund_pending');

  update public.group_order_participations
  set payment_status=case when p_decision='verify' then 'verified_paid' else 'rejected' end,
      payment_verified_at=now(),
      payment_verified_by=(select auth.uid()),
      admin_notes=case when p_decision='verify' then nullif(btrim(e->>'notes'),'') else nullif(btrim(coalesce(p_notes,'')),'') end,
      settlement_status=case
        when p_decision='reject' then 'blocked_refund'
        when c.status='delivered_collected' then 'eligible'
        when v_terminal_refund then 'blocked_refund'
        else 'held'
      end,
      refund_status=case
        when p_decision='verify' and v_terminal_refund then
          case when c.status='refund_pending' then 'processing' else 'pending' end
        else refund_status
      end,
      updated_at=now()
  where id=p.id;

  perform private.refresh_group_campaign_totals(p.campaign_id);
  -- A rejected commitment can invalidate MOQ even after close-at-MOQ.
  if p_decision='reject' then
    perform private.close_expired_group_campaigns();
  end if;

  -- Reviewing the final outstanding proof also finishes refund resolution.
  update public.group_order_campaigns g
  set status='refunded',refund_status='completed',updated_at=now()
  where g.id=p.campaign_id
    and g.status in ('moq_failed_closed','cancelled','refund_pending')
    and exists(select 1 from public.group_order_participations gp
      where gp.campaign_id=g.id and gp.payment_status='refunded')
    and not exists(select 1 from public.group_order_participations gp
      where gp.campaign_id=g.id and gp.payment_status in ('submitted','verified_paid'));

  if p_decision='verify' and v_terminal_refund then
    update public.group_order_campaigns
    set refund_status=case
          when status='refund_pending' then 'in_progress'
          else 'resolution_required'
        end,
        updated_at=now()
    where id=p.campaign_id;
  end if;

  select to_jsonb(x)
  into v_after
  from public.group_order_participations x
  where id=p.id;

  perform private.write_admin_audit(
    'group_order.payment.'||p_decision,
    'group_order_participation',
    p.id::text,
    v_before,
    v_after,
    jsonb_build_object('campaign_id',p.campaign_id,'notes',case when p_decision='verify' then e->>'notes' else p_notes end)
  );

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  values(
    p.customer_id,
    'group_order',
    case when p_decision='verify' then 'Group order payment verified' else 'Group order payment rejected' end,
    case
      when p_decision='verify' and v_terminal_refund
        then 'Your payment was verified after the campaign closed and is queued for Admin refund resolution.'
      when p_decision='verify'
        then 'Your group order payment is verified and remains safely held until campaign conditions are met.'
      else 'Your group order payment proof was rejected. Open My Activity for details.'
    end,
    'group_order_participation',
    p.id,
    'group_order_payment_'||p_decision,
    'orders',
    jsonb_build_object('campaign_id',p.campaign_id)
  );

  return v_after;
end
$function$;
CREATE OR REPLACE FUNCTION public.admin_complete_group_order_refund(p_participation_id uuid, p_reference text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p public.group_order_participations%rowtype;
  v_before jsonb;
  v_after jsonb;
  c public.group_order_campaigns%rowtype; d private.group_order_receipt_details%rowtype; e jsonb; r text; recipient text; refund_time timestamptz;
begin
  if not private.is_leogo_admin('settlements.manage') then
    raise exception 'Refund management permission required';
  end if;
  if char_length(btrim(coalesce(p_reference,'')))<3 then
    raise exception 'Refund reference is required';
  end if;

  select * into p from public.group_order_participations where id=p_participation_id;
  if not found then raise exception 'Participation not found';end if;
  select * into c from public.group_order_campaigns where id=p.campaign_id for update;
  select * into p from public.group_order_participations where id=p_participation_id for update;

  if not found then
    raise exception 'Participation not found';
  end if;
  if p.payment_status<>'verified_paid'
     or p.refund_status not in ('pending','processing') then
    raise exception 'Participation is not eligible for refund completion';
  end if;

  if c.status not in ('moq_failed_closed','cancelled','refund_pending') or p.customer_confirmed_at is not null then raise exception 'This participation is not eligible for a Group Order refund'; end if;
  select * into d from private.group_order_receipt_details where participation_id=p.id;
  if not found or d.paid_at is null or d.payer_phone is null then raise exception 'Original verified payment evidence is missing; reconcile manually'; end if;
  begin e:=p_notes::jsonb; exception when others then raise exception 'Refresh LEOGO and enter the independent refund evidence';end;
  r:=private.marketplace_reference(p_reference); recipient:=private.group_normalized_phone(e->>'recipient_phone'); refund_time:=(e->>'refunded_at')::timestamptz;
  if r is null or (e->>'amount')::numeric is distinct from p.amount_kes or recipient is distinct from d.payer_phone
     or refund_time is null or refund_time<d.paid_at or refund_time>now()+interval '5 minutes' then raise exception 'Refund must match the full verified amount and original payer with a valid transfer time'; end if;
  perform private.group_claim_reference(r,'group_refund',p.id,p.amount_kes,jsonb_build_object('recipient_phone',recipient,'refunded_at',refund_time));
  v_before:=to_jsonb(p);

  update public.group_order_participations
  set payment_status='refunded',
      settlement_status='blocked_refund',
      refund_status='refunded',
      refund_reference=r,
      refunded_at=now(),
      admin_notes=nullif(btrim(e->>'notes'),''),
      updated_at=now()
  where id=p.id;

  perform private.refresh_group_campaign_totals(p.campaign_id);

  if not exists (
    select 1
    from public.group_order_participations
    where campaign_id=p.campaign_id
      and payment_status in ('submitted','verified_paid')
  ) then
    update public.group_order_campaigns
    set refund_status='completed',
        status='refunded',
        updated_at=now()
    where id=p.campaign_id
      and status in ('refund_pending','moq_failed_closed','cancelled');
  end if;

  select to_jsonb(x)
  into v_after
  from public.group_order_participations x
  where id=p.id;

  perform private.write_admin_audit(
    'group_order.refund.completed',
    'group_order_participation',
    p.id::text,
    v_before,
    v_after,
    jsonb_build_object('reference',r,'notes',e->>'notes')
  );

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  values(
    p.customer_id,
    'group_order',
    'Group order refund completed',
    'LEOGO completed your refund. Reference: '||r||'.',
    'group_order_participation',
    p.id,
    'group_order_refunded',
    'orders',
    jsonb_build_object('refund_reference',r)
  );

  return v_after;
end
$function$;
CREATE OR REPLACE FUNCTION public.admin_manage_group_order(p_campaign_id uuid, p_action text, p_value text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.group_order_campaigns%rowtype;
  v_before jsonb;
  v_after jsonb;
  v_status text;
begin
  if not private.is_leogo_admin('orders.manage') then
    raise exception 'Admin order management permission required';
  end if;

  perform private.close_expired_group_campaigns();

  select *
  into c
  from public.group_order_campaigns
  where id=p_campaign_id
  for update;

  if not found then
    raise exception 'Campaign not found';
  end if;

  v_before:=to_jsonb(c);

  if p_action='pause' then
    if c.status not in ('collecting_orders','moq_reached') then
      raise exception 'Only an open Group Order can be paused';
    end if;
    v_status:='paused';

  elsif p_action='resume' then
    if c.status<>'paused' then
      raise exception 'Only a paused Group Order can be resumed';
    end if;
    if c.closing_at<=now() then
      raise exception 'Extend the closing date before resuming this campaign';
    end if;
    v_status:=case
      when c.quantity_committed>=c.minimum_quantity then 'moq_reached'
      else 'collecting_orders'
    end;

  elsif p_action='extend' then
    if c.status not in ('collecting_orders','paused','moq_reached') then
      raise exception 'This Group Order can no longer be extended';
    end if;
    if p_value is null or p_value::timestamptz<=now() then
      raise exception 'Choose a future closing date';
    end if;
    if c.close_policy='moq' and c.quantity_committed>=c.minimum_quantity then
      raise exception 'This campaign is configured to close when MOQ is reached';
    end if;
    update public.group_order_campaigns
    set closing_at=p_value::timestamptz,
        closed_at=null,
        updated_at=now(),
        admin_notes=nullif(btrim(coalesce(p_notes,'')),'')
    where id=c.id;

  elsif p_action='close' then
    if c.status not in ('collecting_orders','paused','moq_reached') then
      raise exception 'This Group Order cannot be manually closed from its current stage';
    end if;
    v_status:=case
      when c.quantity_committed>=c.minimum_quantity then 'moq_reached'
      else 'moq_failed_closed'
    end;

  elsif p_action='confirm' then
    if c.status<>'moq_reached' then
      raise exception 'MOQ must be reached before Admin confirmation';
    end if;
    if c.quantity_committed<c.minimum_quantity then
      raise exception 'MOQ has not been reached';
    end if;
    if exists (
      select 1
      from public.group_order_participations p
      where p.campaign_id=c.id
        and p.payment_status='submitted'
    ) then
      raise exception 'Review all submitted Group Order payments before confirming the order';
    end if;
    if c.close_policy='deadline' and c.closed_at is null and now()<c.closing_at then raise exception 'Close the payment window before confirming the order'; end if;
    if not exists(select 1 from public.seller_accounts s join public.seller_products p on p.seller_id=s.user_id where s.user_id=c.seller_id and s.application_status='approved' and p.id=c.product_id and p.product_approval_status='approved' and p.listing_status='active') or not private.partner_has_active_subscription(c.seller_id,'seller') then raise exception 'Seller or listing is not eligible'; end if;
    if p_value is null or p_value::numeric<=0 or p_value::numeric>c.customer_unit_price_kes or p_value::numeric<>round(p_value::numeric,2) then raise exception 'Enter the agreed Seller net amount per unit (greater than zero and no more than the customer price)'; end if;
    if exists(select 1 from public.group_order_participations p left join private.group_order_receipt_details d on d.participation_id=p.id where p.campaign_id=c.id and p.payment_status='verified_paid' and (d.paid_at is null or d.verified_by is null)) then raise exception 'All paid participations require reconciled evidence';end if;
    insert into private.group_order_settlement_terms(campaign_id,seller_unit_net_kes,agreed_by) values(c.id,p_value::numeric,auth.uid());
    v_status:='order_confirmed';

  elsif p_action='cancel' then
    if c.status in ('delivered_collected','refunded','cancelled') then
      raise exception 'This Group Order is already closed';
    end if;
    if exists(select 1 from public.group_order_participations where campaign_id=c.id and customer_confirmed_at is not null) then raise exception 'A customer already confirmed receipt; resolve any remaining cases individually';end if;
    v_status:='cancelled';

  elsif p_action='start_refund' then
    if c.status not in ('moq_failed_closed','cancelled','refund_pending') then
      raise exception 'Refund resolution is available only for a failed or cancelled Group Order';
    end if;
    if not exists (
      select 1
      from public.group_order_participations p
      where p.campaign_id=c.id
        and p.payment_status='verified_paid'
        and p.refund_status in ('pending','processing','not_required')
    ) then
      raise exception 'There are no verified payments requiring refund';
    end if;
    v_status:='refund_pending';

  elsif p_action='arrived_destination' then
    if c.status<>'in_transit' then
      raise exception 'The Group Order must be In Transit before it can arrive at destination';
    end if;
    v_status:='arrived_destination';

  elsif p_action='at_sorting_center' then
    if c.status<>'arrived_destination' then
      raise exception 'Arrival at destination must be recorded before Sorting Center receipt';
    end if;
    v_status:='at_sorting_center';

  elsif p_action='out_for_delivery' then
    if c.status<>'at_sorting_center' then
      raise exception 'Sorting Center receipt must be recorded before dispatch';
    end if;
    v_status:='out_for_delivery';

  elsif p_action='ready_pickup' then
    if c.status<>'out_for_delivery' then
      raise exception 'Out for Delivery must be recorded before Ready for Pickup';
    end if;
    v_status:='ready_pickup';

  elsif p_action='delivered_collected' then
    if c.status<>'ready_pickup' then
      raise exception 'Ready for Pickup must be recorded before Delivered / Collected';
    end if;
    if not exists(select 1 from private.group_order_settlement_terms t where t.campaign_id=c.id) then raise exception 'Agreed seller settlement terms missing';end if;
    if exists(select 1 from public.group_order_participations where campaign_id=c.id and payment_status='verified_paid' and customer_confirmed_at is null) or not exists(select 1 from public.group_order_participations where campaign_id=c.id and payment_status='verified_paid' and customer_confirmed_at is not null) then raise exception 'Every paid customer must individually confirm receipt before completion';end if;
    v_status:='delivered_collected';

  else
    raise exception 'Unsupported Admin action';
  end if;

  if v_status is not null then
    update public.group_order_campaigns
    set status=v_status,
        closed_at=case
          when p_action='close' then coalesce(closed_at,now())
          when v_status in ('moq_failed_closed','cancelled') then coalesce(closed_at,now())
          else closed_at
        end,
        confirmed_at=case
          when v_status='order_confirmed' then now()
          else confirmed_at
        end,
        refund_status=case
          when v_status='refund_pending' then 'in_progress'
          when v_status in ('moq_failed_closed','cancelled') and amount_paid_kes>0 then 'resolution_required'
          else refund_status
        end,
        admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
        updated_at=now()
    where id=c.id;

    if v_status in ('moq_failed_closed','cancelled','refund_pending') then
      update public.group_order_participations
      set settlement_status='blocked_refund',
          refund_status=case
            when payment_status='verified_paid' then
              case when v_status='refund_pending' then 'processing' else 'pending' end
            else refund_status
          end,
          updated_at=now()
      where campaign_id=c.id
        and payment_status not in ('rejected','refunded');
    end if;

    if v_status='delivered_collected' then
      update public.group_order_participations
      set settlement_status='eligible',
          updated_at=now()
      where campaign_id=c.id
        and payment_status='verified_paid'
        and settlement_status='held';
    end if;

    insert into public.group_order_shipment_events(
      campaign_id,status,event_note,actor_user_id,actor_role
    )
    values(
      c.id,v_status,nullif(btrim(coalesce(p_notes,'')),''),(select auth.uid()),'admin'
    );
  end if;

  select to_jsonb(x)
  into v_after
  from public.group_order_campaigns x
  where id=c.id;

  perform private.write_admin_audit(
    'group_order.'||p_action,
    'group_order_campaign',
    c.id::text,
    v_before,
    v_after,
    jsonb_build_object('value',p_value,'notes',p_notes)
  );

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  select distinct
    customer_id,
    'group_order',
    'Group order status updated',
    'Campaign '||c.campaign_reference||' is now '||
      replace(coalesce(v_status,case when p_action='extend' then 'deadline extended' else 'updated' end),'_',' ')||'.',
    'group_order_campaign',
    c.id,
    'group_order_admin_'||p_action||'_'||extract(epoch from now())::bigint,
    'orders',
    jsonb_build_object('campaign_reference',c.campaign_reference)
  from public.group_order_participations
  where campaign_id=c.id;

  return v_after;
end
$function$;

create or replace function public.customer_confirm_group_receipt(p_participation_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare p public.group_order_participations%rowtype;c public.group_order_campaigns%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into p from public.group_order_participations where id=p_participation_id and customer_id=auth.uid();
 if not found then raise exception 'Your participation was not found';end if;
 select * into c from public.group_order_campaigns where id=p.campaign_id for update;
 select * into p from public.group_order_participations where id=p_participation_id and customer_id=auth.uid() for update;
 if p.customer_confirmed_at is not null then return jsonb_build_object('ok',true,'confirmed_at',p.customer_confirmed_at);end if;
 if c.status<>'ready_pickup' or p.payment_status<>'verified_paid' or p.refund_status<>'not_required' or not exists(select 1 from private.group_order_receipt_details d where d.participation_id=p.id and d.paid_at is not null) then raise exception 'Receipt can only be confirmed after verified payment and ready-for-pickup';end if;
 update public.group_order_participations set customer_confirmed_at=now(),updated_at=now() where id=p.id returning * into p;
 return jsonb_build_object('ok',true,'confirmed_at',p.customer_confirmed_at);
end; $$;
revoke all on function public.customer_confirm_group_receipt(uuid) from public,anon;
grant execute on function public.customer_confirm_group_receipt(uuid) to authenticated;
create or replace view private.group_order_eligible_earnings as
 select p.id,c.seller_id,p.participation_reference reference,round(p.quantity*t.seller_unit_net_kes,2) net_kes,
 p.amount_kes gross_kes,e.earned_at
 from public.group_order_participations p
 join public.group_order_campaigns c on c.id=p.campaign_id
 join private.group_order_settlement_terms t on t.campaign_id=c.id
 join private.group_order_receipt_details d on d.participation_id=p.id and d.paid_at is not null
 join lateral (select max(created_at) earned_at from public.group_order_shipment_events where campaign_id=c.id and status='delivered_collected') e on e.earned_at is not null
 where c.status='delivered_collected' and p.payment_status='verified_paid' and p.customer_confirmed_at is not null and p.settlement_status in('eligible','settled') and p.refund_status='not_required';
revoke all on private.group_order_eligible_earnings from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.admin_list_group_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
  if not private.is_leogo_admin('orders.read') then raise exception 'Admin order access required'; end if;
  perform private.close_expired_group_campaigns();
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'campaign_reference',c.campaign_reference,'seller_id',c.seller_id,'seller_name',sa.business_name,'product_id',c.product_id,'product_name',p.product_name,
    'status',c.status,'minimum_quantity',c.minimum_quantity,'maximum_quantity',c.maximum_quantity,'quantity_committed',c.quantity_committed,'remaining_quantity',greatest(c.minimum_quantity-c.quantity_committed,0),
    'progress_percent',least(round(c.quantity_committed/nullif(c.minimum_quantity,0)*100,1),100),'participant_count',c.participant_count,'amount_committed_kes',c.amount_committed_kes,'amount_paid_kes',c.amount_paid_kes,
    'opening_at',c.opening_at,'closing_at',c.closing_at,'expected_dispatch_date',c.expected_dispatch_date,'expected_delivery_from',c.expected_delivery_from,'expected_delivery_to',c.expected_delivery_to,'refund_status',c.refund_status,
    'origin',to_jsonb(s),'participants',coalesce((select jsonb_agg(jsonb_build_object('id',gp.id,'customer_id',gp.customer_id,'customer_name',cp.full_name,'quantity',gp.quantity,'amount_kes',gp.amount_kes,'payment_method',gp.payment_method,'payment_reference',gp.payment_reference,'payment_status',gp.payment_status,'refund_status',gp.refund_status,'joined_at',gp.joined_at,'customer_confirmed_at',gp.customer_confirmed_at,'receiving_till',(select d.account_snapshot->>'till_number' from private.group_order_receipt_details d where d.participation_id=gp.id)) order by gp.joined_at) from public.group_order_participations gp left join public.customer_profiles cp on cp.user_id=gp.customer_id where gp.campaign_id=c.id),'[]'::jsonb),
    'shipment_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at) from public.group_order_shipment_events e where e.campaign_id=c.id),'[]'::jsonb)) order by c.updated_at desc),'[]'::jsonb)
  into v_result from public.group_order_campaigns c join public.seller_products p on p.id=c.product_id join public.seller_accounts sa on sa.user_id=c.seller_id left join public.product_shipping_profiles s on s.product_id=p.id;
  return v_result;
end $function$;
CREATE OR REPLACE FUNCTION public.customer_list_group_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=(select auth.uid()); v_result jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  perform private.close_expired_group_campaigns();
  select coalesce(jsonb_agg(jsonb_build_object('participation_id',p.id,'participation_reference',p.participation_reference,'quantity',p.quantity,'amount_kes',p.amount_kes,
    'payment_method',p.payment_method,'payment_status',p.payment_status,'settlement_status',p.settlement_status,'refund_status',p.refund_status,'refund_reference',p.refund_reference,'joined_at',p.joined_at,'customer_confirmed_at',p.customer_confirmed_at,
    'campaign_id',c.id,'campaign_reference',c.campaign_reference,'status',c.status,'quantity_committed',c.quantity_committed,'minimum_quantity',c.minimum_quantity,'maximum_quantity',c.maximum_quantity,
    'participant_count',c.participant_count,'closing_at',c.closing_at,'expected_dispatch_date',c.expected_dispatch_date,'expected_delivery_from',c.expected_delivery_from,'expected_delivery_to',c.expected_delivery_to,
    'product_id',sp.id,'product_name',sp.product_name,'main_image_path',sp.main_image_path,'origin',to_jsonb(ship),
    'shipment_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at) from public.group_order_shipment_events e where e.campaign_id=c.id),'[]'::jsonb)) order by p.joined_at desc),'[]'::jsonb)
  into v_result from public.group_order_participations p join public.group_order_campaigns c on c.id=p.campaign_id join public.seller_products sp on sp.id=c.product_id left join public.product_shipping_profiles ship on ship.product_id=sp.id where p.customer_id=v_uid;
  return v_result;
end $function$;
CREATE OR REPLACE FUNCTION private.partner_available_balance(p_partner_type text, p_uid uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_earned numeric:=0;
  v_settled numeric:=0;
  v_pending numeric:=0;
  v_rate numeric:=0.10;
begin
  if p_partner_type='seller' then
    select coalesce(sum(so.seller_subtotal_kes),0)
    into v_earned
    from public.marketplace_seller_orders so
    join public.marketplace_orders o on o.id=so.order_id
    where so.seller_id=p_uid
      and so.fulfilment_status='delivered'
      and o.payment_status='verified_paid';
    v_earned:=v_earned+(select coalesce(sum(net_kes),0) from private.group_order_eligible_earnings where seller_id=p_uid);

    select coalesce(sum(s.amount_kes),0)
    into v_settled
    from public.seller_settlements s
    where s.seller_id=p_uid and s.status='paid';

    select coalesce(sum(r.requested_amount_kes),0)
    into v_pending
    from public.seller_settlement_requests r
    where r.seller_id=p_uid and r.status in ('pending','under_review');

  elsif p_partner_type='service_provider' then
    select coalesce(referral_commission_rate,0.10)
    into v_rate
    from public.service_marketplace_settings
    where id=1;

    select coalesce(sum(e.net_kes),0) into v_earned from private.service_verified_earnings e where e.provider_id=p_uid;

    select coalesce(sum(s.amount_kes),0)
    into v_settled
    from public.service_provider_settlements s
    where s.provider_id=p_uid and s.status='paid';

    select coalesce(sum(r.requested_amount_kes),0)
    into v_pending
    from public.service_provider_settlement_requests r
    where r.provider_id=p_uid and r.status in ('pending','under_review');
  else
    raise exception 'Earnings are not connected for this partner type yet';
  end if;

  return greatest(round(v_earned-v_settled-v_pending-private.aftersales_liability_total(p_partner_type,p_uid),2),0);
end;
$function$;
CREATE OR REPLACE FUNCTION public.admin_get_seller_earnings(p_seller_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_today date := (now() AT TIME ZONE 'Africa/Nairobi')::date;
  v_today_net numeric := 0;
  v_last_30_net numeric := 0;
  v_cumulative_net numeric := 0;
  v_settled numeric := 0;
  v_pending numeric := 0;
BEGIN
  IF NOT private.is_leogo_admin('sellers.read') THEN
    RAISE EXCEPTION 'Admin access required';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.seller_accounts WHERE user_id=p_seller_id) THEN
    RAISE EXCEPTION 'Seller not found';
  END IF;
  SELECT
    COALESCE(SUM(so.seller_subtotal_kes) FILTER (
      WHERE (COALESCE(so.delivered_at,o.delivered_at) AT TIME ZONE 'Africa/Nairobi')::date = v_today
    ),0),
    COALESCE(SUM(so.seller_subtotal_kes) FILTER (
      WHERE (COALESCE(so.delivered_at,o.delivered_at) AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_today-29 AND v_today
    ),0),
    COALESCE(SUM(so.seller_subtotal_kes),0)
  INTO v_today_net,v_last_30_net,v_cumulative_net
  FROM public.marketplace_seller_orders so
  JOIN public.marketplace_orders o ON o.id=so.order_id
  WHERE so.seller_id=p_seller_id
    AND so.fulfilment_status='delivered'
    AND o.payment_status='verified_paid'
    AND COALESCE(so.delivered_at,o.delivered_at) IS NOT NULL;

  SELECT v_today_net+coalesce(sum(net_kes) filter(where (earned_at at time zone 'Africa/Nairobi')::date=v_today),0),
         v_last_30_net+coalesce(sum(net_kes) filter(where (earned_at at time zone 'Africa/Nairobi')::date between v_today-29 and v_today),0),
         v_cumulative_net+coalesce(sum(net_kes),0)
  INTO v_today_net,v_last_30_net,v_cumulative_net FROM private.group_order_eligible_earnings WHERE seller_id=p_seller_id;
  SELECT COALESCE(SUM(amount_kes),0) INTO v_settled
  FROM public.seller_settlements
  WHERE seller_id=p_seller_id AND status='paid';

  SELECT COALESCE(SUM(requested_amount_kes),0) INTO v_pending
  FROM public.seller_settlement_requests
  WHERE seller_id=p_seller_id AND status IN ('pending','under_review');

  RETURN jsonb_build_object(
    'today_net_kes',round(v_today_net,2),
    'last_30_days_net_kes',round(v_last_30_net,2),
    'cumulative_net_kes',round(v_cumulative_net,2),
    'settled_total_kes',round(v_settled,2),
    'pending_settlement_kes',round(v_pending,2),
    'report_date',v_today
  );
END;
$function$;
CREATE OR REPLACE FUNCTION public.partner_get_earnings_report(p_partner_type text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_today date:=(now() at time zone 'Africa/Nairobi')::date;
  v_from date:=coalesce(p_from,v_today);
  v_to date:=coalesce(p_to,v_today);
  v_rate numeric:=0;
  v_today_net numeric:=0;
  v_period_gross numeric:=0;
  v_period_commission numeric:=0;
  v_period_net numeric:=0;
  v_total_net numeric:=0;
  v_settled numeric:=0;
  v_pending numeric:=0;
  v_available numeric:=0;
  v_entries jsonb:='[]'::jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  if v_from>v_to then raise exception 'From date cannot be after To date'; end if;

  if p_partner_type='seller' then
    if not exists(select 1 from public.seller_accounts where user_id=v_uid and application_status='approved') then
      raise exception 'Approved Seller account required';
    end if;

    with eligible as (
      select
        so.id,
        o.order_reference reference,
        'Marketplace order'::text source_label,
        so.seller_subtotal_kes gross_kes,
        0::numeric commission_kes,
        so.seller_subtotal_kes net_kes,
        ((coalesce(so.delivered_at,o.delivered_at) at time zone 'Africa/Nairobi')::date) earning_date,
        coalesce(so.delivered_at,o.delivered_at) earning_at
      from public.marketplace_seller_orders so
      join public.marketplace_orders o on o.id=so.order_id
      where so.seller_id=v_uid
        and so.fulfilment_status='delivered'
        and o.payment_status='verified_paid'
        and coalesce(so.delivered_at,o.delivered_at) is not null
      union all
      select g.id,g.reference,'Group / Global Order',g.net_kes,0::numeric,g.net_kes,
        (g.earned_at at time zone 'Africa/Nairobi')::date,g.earned_at
      from private.group_order_eligible_earnings g where g.seller_id=v_uid
    )
    select
      coalesce(sum(net_kes) filter(where earning_date=v_today),0),
      coalesce(sum(gross_kes) filter(where earning_date between v_from and v_to),0),
      0,
      coalesce(sum(net_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(net_kes),0),
      coalesce(jsonb_agg(jsonb_build_object(
        'id',id,'reference',reference,'source',source_label,'earning_date',earning_date,'earning_at',earning_at,
        'gross_kes',gross_kes,'commission_kes',commission_kes,'net_kes',net_kes
      ) order by earning_at desc) filter(where earning_date between v_from and v_to),'[]'::jsonb)
    into v_today_net,v_period_gross,v_period_commission,v_period_net,v_total_net,v_entries
    from eligible;

    select coalesce(sum(amount_kes),0) into v_settled
    from public.seller_settlements where seller_id=v_uid and status='paid';

    select coalesce(sum(requested_amount_kes),0) into v_pending
    from public.seller_settlement_requests where seller_id=v_uid and status in ('pending','under_review');

  elsif p_partner_type='service_provider' then
    if not exists(select 1 from public.service_provider_accounts where user_id=v_uid and application_status='approved') then
      raise exception 'Approved Service Provider account required';
    end if;

    select coalesce(referral_commission_rate,0.10) into v_rate
    from public.service_marketplace_settings where id=1;

    with eligible as (
      select r.id,r.request_reference reference,case when r.request_type='quotation' then 'Service quotation' else 'Direct service' end source_label,
      e.gross_kes,e.commission_kes,e.net_kes,(e.earned_at at time zone 'Africa/Nairobi')::date earning_date,e.earned_at earning_at
      from private.service_verified_earnings e join public.service_requests r on r.id=e.request_id where e.provider_id=v_uid
    )
    select
      coalesce(sum(net_kes) filter(where earning_date=v_today),0),
      coalesce(sum(gross_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(commission_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(net_kes) filter(where earning_date between v_from and v_to),0),
      coalesce(sum(net_kes),0),
      coalesce(jsonb_agg(jsonb_build_object(
        'id',id,'reference',reference,'source',source_label,'earning_date',earning_date,'earning_at',earning_at,
        'gross_kes',gross_kes,'commission_kes',commission_kes,'net_kes',net_kes
      ) order by earning_at desc) filter(where earning_date between v_from and v_to),'[]'::jsonb)
    into v_today_net,v_period_gross,v_period_commission,v_period_net,v_total_net,v_entries
    from eligible;

    select coalesce(sum(amount_kes),0) into v_settled
    from public.service_provider_settlements where provider_id=v_uid and status='paid';

    select coalesce(sum(requested_amount_kes),0) into v_pending
    from public.service_provider_settlement_requests where provider_id=v_uid and status in ('pending','under_review');
  else
    raise exception 'Earnings are not connected for this partner type yet';
  end if;

  v_available:=private.partner_available_balance(p_partner_type,v_uid);

  return jsonb_build_object(
    'partner_type',p_partner_type,
    'from',v_from,'to',v_to,
    'today_net_kes',round(v_today_net,2),
    'period_gross_kes',round(v_period_gross,2),
    'period_commission_kes',round(v_period_commission,2),
    'period_net_kes',round(v_period_net,2),
    'cumulative_net_kes',round(v_total_net,2),
    'settled_total_kes',round(v_settled,2),
    'pending_settlement_kes',round(v_pending,2),
    'available_balance_kes',round(v_available,2),
    'commission_rate',v_rate,
    'unverified_historical_labour_kes',case when p_partner_type='service_provider' then (select coalesce(sum(coalesce(r.provider_labour_kes,r.provider_quote_kes,0)),0) from public.service_requests r where r.provider_id=v_uid and r.request_status='completed' and not exists(select 1 from private.service_verified_earnings e where e.request_id=r.id)) else 0 end,
    'entries',v_entries
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.customer_marketplace_catalogue()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
  perform private.close_expired_group_campaigns();

  select coalesce(jsonb_agg(row_data order by (row_data->>'updated_at')::timestamptz desc),'[]'::jsonb)
  into v_result
  from (
    select (to_jsonb(p) - 'leogo_price_kes' - 'price_kes' - ARRAY['product_review_notes','product_reviewed_by','product_reviewed_at','flash_sale_admin_notes','flash_sale_reviewed_by','flash_sale_reviewed_at']::text[])||jsonb_build_object(
      'price_kes',coalesce(p.leogo_price_kes,p.price_kes),
      'flash_sale_price_kes',case when p.flash_sale_price_kes is null then null else least(p.price_kes,p.flash_sale_price_kes)+(coalesce(p.leogo_price_kes,p.price_kes)-p.price_kes) end,
      'seller_name',s.business_name,
      'dispatch_county',(select c.name from public.product_delivery_packages d join public.kenya_counties c on c.code=d.county_code where d.product_id=p.id and c.is_active),
      'seller_registered_county',(select c.name from public.kenya_counties c where c.is_active and (c.code=s.county_code or lower(btrim(c.name))=lower(btrim(s.county))) order by (c.code=s.county_code) desc nulls last,c.code limit 1),
      'category_code',c.code,
      'category_name',coalesce(nullif(p.custom_category_name,''),c.name),
      'category_is_aggregator',c.is_aggregator,
      'category_restricted',c.restricted_category,
      'subcategory_name',coalesce(nullif(p.custom_subcategory_name,''),sc.name),
      'shipping_profile',case when ship.product_id is null then null else to_jsonb(ship)-'seller_id'-'created_at'-'updated_at' end,
      'shipping_defaults',(select to_jsonb(d)-'updated_by'-'updated_at' from public.platform_shipping_defaults d where d.id=1),
      'delivery_rates',(select public.public_get_delivery_rate_settings()),
      'group_campaign',case when go.id is null then null else jsonb_build_object(
        'id',go.id,
        'campaign_reference',go.campaign_reference,
        'minimum_quantity',go.minimum_quantity,
        'maximum_quantity',go.maximum_quantity,
        'customer_unit_price_kes',go.customer_unit_price_kes,
        'opening_at',go.opening_at,
        'closing_at',go.closing_at,
        'closed_at',go.closed_at,
        'expected_dispatch_date',go.expected_dispatch_date,
        'expected_delivery_from',go.expected_delivery_from,
        'expected_delivery_to',go.expected_delivery_to,
        'close_policy',go.close_policy,
        'status',go.status,
        'quantity_committed',go.quantity_committed,
        'participant_count',go.participant_count
      ) end,
      'variants',coalesce((
        select jsonb_agg((to_jsonb(v)-'leogo_price_kes'-'price_kes')||jsonb_build_object('price_kes',coalesce(v.leogo_price_kes,v.price_kes)) order by v.display_order,v.created_at)
        from public.seller_product_variants v
        where v.product_id=p.id and v.is_active
      ),'[]'::jsonb),
      'rating_average',coalesce((
        select round(avg(r.rating)::numeric,1)
        from public.marketplace_product_reviews r
        where r.product_id=p.id and r.moderation_status='approved'
      ),0),
      'review_count',(
        select count(*)
        from public.marketplace_product_reviews r
        where r.product_id=p.id and r.moderation_status='approved'
      ),
      'approved_reviews',coalesce((
        select jsonb_agg(review_row order by (review_row->>'created_at')::timestamptz desc)
        from (
          select jsonb_build_object(
            'review_id',r.id,
            'rating',r.rating,
            'comment',r.comment,
            'variant_name',v.variant_name,
            'created_at',r.created_at,
            'verified_purchase',true
          ) review_row
          from public.marketplace_product_reviews r
          left join public.seller_product_variants v on v.id=r.variant_id
          where r.product_id=p.id and r.moderation_status='approved'
          order by r.created_at desc
          limit 8
        ) approved
      ),'[]'::jsonb)
    ) row_data
    from public.seller_products p
    join public.seller_accounts s on s.user_id=p.seller_id
    join public.product_categories c on c.id=p.category_id
    left join public.product_subcategories sc on sc.id=p.subcategory_id
    left join public.product_shipping_profiles ship on ship.product_id=p.id
    left join lateral(
      select g.*
      from public.group_order_campaigns g
      where g.product_id=p.id
        and g.status in (
          'collecting_orders','paused','moq_reached','order_confirmed',
          'seller_preparing','dispatched_origin','in_transit',
          'arrived_destination','at_sorting_center','out_for_delivery','ready_pickup'
        )
      order by g.created_at desc
      limit 1
    ) go on true
    where s.application_status='approved'
      and private.partner_has_active_subscription(s.user_id,'seller')
      and p.product_approval_status='approved'
      and p.listing_status='active'
      and p.availability_status in ('available','out_of_stock')
      and c.is_active
      and c.code<>'alcoholic_leogo_bar'
  ) q;

  return v_result;
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_leogo_bar_catalogue()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
  if auth.uid() is null or not exists(
    select 1 from public.customer_bar_age_declarations d where d.user_id=auth.uid()
  ) then raise exception 'Sign in and confirm you are 18 or older to view LEOGO BAR'; end if;
  perform private.close_expired_group_campaigns();

  select coalesce(jsonb_agg(row_data order by (row_data->>'updated_at')::timestamptz desc),'[]'::jsonb)
  into v_result
  from (
    select (to_jsonb(p) - 'leogo_price_kes' - 'price_kes' - ARRAY['product_review_notes','product_reviewed_by','product_reviewed_at','flash_sale_admin_notes','flash_sale_reviewed_by','flash_sale_reviewed_at']::text[])||jsonb_build_object(
      'price_kes',coalesce(p.leogo_price_kes,p.price_kes), 'flash_sale_price_kes',case when p.flash_sale_price_kes is null then null else least(p.price_kes,p.flash_sale_price_kes)+(coalesce(p.leogo_price_kes,p.price_kes)-p.price_kes) end, 'seller_name',s.business_name,
      'category_code',c.code,
      'category_name',coalesce(nullif(p.custom_category_name,''),c.name),
      'category_is_aggregator',c.is_aggregator,
      'category_restricted',c.restricted_category,
      'subcategory_name',coalesce(nullif(p.custom_subcategory_name,''),sc.name),
      'shipping_profile',case when ship.product_id is null then null else to_jsonb(ship)-'seller_id'-'created_at'-'updated_at' end,
      'shipping_defaults',(select to_jsonb(d)-'updated_by'-'updated_at' from public.platform_shipping_defaults d where d.id=1),
      'delivery_rates',(select public.public_get_delivery_rate_settings()),
      'group_campaign',case when go.id is null then null else jsonb_build_object(
        'id',go.id,
        'campaign_reference',go.campaign_reference,
        'minimum_quantity',go.minimum_quantity,
        'maximum_quantity',go.maximum_quantity,
        'price_kes',coalesce(p.leogo_price_kes,p.price_kes),
        'customer_unit_price_kes',go.customer_unit_price_kes,
        'opening_at',go.opening_at,
        'closing_at',go.closing_at,
        'closed_at',go.closed_at,
        'expected_dispatch_date',go.expected_dispatch_date,
        'expected_delivery_from',go.expected_delivery_from,
        'expected_delivery_to',go.expected_delivery_to,
        'close_policy',go.close_policy,
        'status',go.status,
        'quantity_committed',go.quantity_committed,
        'participant_count',go.participant_count
      ) end,
      'variants',coalesce((
        select jsonb_agg((to_jsonb(v)-'leogo_price_kes'-'price_kes')||jsonb_build_object('price_kes',coalesce(v.leogo_price_kes,v.price_kes)) order by v.display_order,v.created_at)
        from public.seller_product_variants v
        where v.product_id=p.id and v.is_active
      ),'[]'::jsonb),
      'rating_average',coalesce((
        select round(avg(r.rating)::numeric,1)
        from public.marketplace_product_reviews r
        where r.product_id=p.id and r.moderation_status='approved'
      ),0),
      'review_count',(
        select count(*)
        from public.marketplace_product_reviews r
        where r.product_id=p.id and r.moderation_status='approved'
      ),
      'approved_reviews',coalesce((
        select jsonb_agg(review_row order by (review_row->>'created_at')::timestamptz desc)
        from (
          select jsonb_build_object(
            'review_id',r.id,
            'rating',r.rating,
            'comment',r.comment,
            'variant_name',v.variant_name,
            'created_at',r.created_at,
            'verified_purchase',true
          ) review_row
          from public.marketplace_product_reviews r
          left join public.seller_product_variants v on v.id=r.variant_id
          where r.product_id=p.id and r.moderation_status='approved'
          order by r.created_at desc
          limit 8
        ) approved
      ),'[]'::jsonb)
    ) row_data
    from public.seller_products p
    join public.seller_accounts s on s.user_id=p.seller_id
    join public.product_categories c on c.id=p.category_id
    left join public.product_subcategories sc on sc.id=p.subcategory_id
    left join public.product_shipping_profiles ship on ship.product_id=p.id
    left join lateral(
      select g.*
      from public.group_order_campaigns g
      where g.product_id=p.id
        and g.status in (
          'collecting_orders','paused','moq_reached','order_confirmed',
          'seller_preparing','dispatched_origin','in_transit',
          'arrived_destination','at_sorting_center','out_for_delivery','ready_pickup'
        )
      order by g.created_at desc
      limit 1
    ) go on true
    where s.application_status='approved'
      and private.partner_has_active_subscription(s.user_id,'seller')
      and p.product_approval_status='approved'
      and p.listing_status='active'
      and p.availability_status in ('available','out_of_stock')
      and c.is_active
      and c.code='alcoholic_leogo_bar'
  ) q;

  return v_result;
end
$function$;

CREATE OR REPLACE FUNCTION private.refresh_group_campaign_totals(p_campaign_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_total numeric;
  v_people int;
  v_amount numeric;
  v_paid numeric;
  v_campaign public.group_order_campaigns%rowtype;
begin
  select
    coalesce(sum(quantity),0),
    count(distinct customer_id),
    coalesce(sum(amount_kes),0),
    coalesce(sum(amount_kes) filter(where payment_status='verified_paid'),0)
  into v_total,v_people,v_amount,v_paid
  from public.group_order_participations
  where campaign_id=p_campaign_id
    and payment_status not in ('rejected','refunded');

  select *
  into v_campaign
  from public.group_order_campaigns
  where id=p_campaign_id
  for update;

  if not found then
    return;
  end if;

  update public.group_order_campaigns
  set quantity_committed=v_total,
      participant_count=v_people,
      amount_committed_kes=v_amount,
      amount_paid_kes=v_paid,
      status=case
        when status='moq_reached'
          and v_total < minimum_quantity
          and confirmed_at is null
          and now() < closing_at
          and (close_policy='moq' or closed_at is null)
        then 'collecting_orders'
        else status
      end,
      moq_reached_at=case
        when status='moq_reached'
          and v_total < minimum_quantity
          and confirmed_at is null
          and now() < closing_at
          and (close_policy='moq' or closed_at is null)
        then null
        else moq_reached_at
      end,
      closed_at=case
        when status='moq_reached'
          and v_total < minimum_quantity
          and confirmed_at is null
          and now() < closing_at
          and (close_policy='moq' or closed_at is null)
        then null
        else closed_at
      end,
      updated_at=now()
  where id=p_campaign_id;
end
$function$;

CREATE OR REPLACE FUNCTION private.close_expired_group_campaigns()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_campaign record;
begin
  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  select distinct
    p.customer_id,
    'group_order',
    'Group order closing soon',
    'Campaign '||g.campaign_reference||' closes within 24 hours. Current quantity: '||g.quantity_committed||'/'||g.minimum_quantity||'.',
    'group_order_campaign',
    g.id,
    'group_order_closing_soon_'||g.id::text,
    'orders',
    jsonb_build_object('campaign_reference',g.campaign_reference,'closing_at',g.closing_at)
  from public.group_order_campaigns g
  join public.group_order_participations p on p.campaign_id=g.id
  where g.status in ('collecting_orders','moq_reached')
    and g.closing_at>now()
    and g.closing_at<=now()+interval '24 hours'
    and (g.closed_at is null or g.close_policy='deadline')
    and p.payment_status not in ('rejected','refunded')
  on conflict do nothing;

  insert into public.partner_notifications(
    user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
  )
  select
    g.seller_id,
    'seller',
    'group_order_closing_soon',
    'Group order closing soon',
    'Campaign '||g.campaign_reference||' closes within 24 hours at '||g.quantity_committed||'/'||g.minimum_quantity||'.',
    'group_order_campaign',
    g.id,
    'group_orders',
    jsonb_build_object('campaign_reference',g.campaign_reference,'closing_at',g.closing_at)
  from public.group_order_campaigns g
  where g.status in ('collecting_orders','moq_reached')
    and g.closing_at>now()
    and g.closing_at<=now()+interval '24 hours'
    and (g.closed_at is null or g.close_policy='deadline')
    and not exists (
      select 1
      from public.partner_notifications n
      where n.user_id=g.seller_id
        and n.source_type='group_order_campaign'
        and n.source_id=g.id
        and n.event_type='group_order_closing_soon'
    );

  for v_campaign in
    select *
    from public.group_order_campaigns
    where status in ('collecting_orders','paused','moq_reached')
      and (closing_at<=now() or (close_policy='deadline' and closed_at is not null))
      and not (
        status='moq_reached'
        and close_policy='moq'
        and closed_at is not null
        and quantity_committed>=minimum_quantity
      )
    for update skip locked
  loop
    if v_campaign.quantity_committed < v_campaign.minimum_quantity then
      update public.group_order_campaigns
      set status='moq_failed_closed',
          closed_at=coalesce(closed_at,now()),
          refund_status=case
            when amount_paid_kes>0 then 'resolution_required'
            else 'not_required'
          end,
          updated_at=now()
      where id=v_campaign.id;

      update public.group_order_participations
      set settlement_status='blocked_refund',
          refund_status=case
            when payment_status='verified_paid' then 'pending'
            else refund_status
          end,
          updated_at=now()
      where campaign_id=v_campaign.id
        and payment_status not in ('rejected','refunded');

      insert into public.customer_notifications(
        user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
      )
      select distinct
        customer_id,
        'group_order',
        'Group order MOQ was not reached',
        'The campaign closed below its MOQ. LEOGO Admin will resolve any verified payment safely.',
        'group_order_campaign',
        v_campaign.id,
        'group_order_failed_'||v_campaign.id::text,
        'orders',
        jsonb_build_object('campaign_reference',v_campaign.campaign_reference)
      from public.group_order_participations
      where campaign_id=v_campaign.id
      on conflict do nothing;

      insert into public.partner_notifications(
        user_id,partner_type,event_type,title,message,source_type,source_id,action_view,metadata
      )
      select
        v_campaign.seller_id,
        'seller',
        'group_order_moq_failed',
        'Group order MOQ was not reached',
        'The campaign closed below MOQ and has been sent to Admin for resolution.',
        'group_order_campaign',
        v_campaign.id,
        'group_orders',
        jsonb_build_object('campaign_reference',v_campaign.campaign_reference)
      where not exists (
        select 1
        from public.partner_notifications n
        where n.user_id=v_campaign.seller_id
          and n.source_type='group_order_campaign'
          and n.source_id=v_campaign.id
          and n.event_type='group_order_moq_failed'
      );
    else
      update public.group_order_campaigns
      set status='moq_reached',
          moq_reached_at=coalesce(moq_reached_at,now()),
          closed_at=coalesce(closed_at,now()),
          updated_at=now()
      where id=v_campaign.id;
    end if;
  end loop;
end
$function$;
