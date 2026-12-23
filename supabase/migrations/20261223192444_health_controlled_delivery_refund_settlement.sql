-- Controlled Health fulfilment/reconciliation. No payments are sent; no historic rows are updated.
alter table public.health_medicine_orders
 add column if not exists health_dispatch_state text not null default 'not_dispatched' check(health_dispatch_state in ('not_dispatched','dispatched','proof_recorded','confirmed')),
 add column if not exists health_tracking_reference text,
 add column if not exists health_dispatched_at timestamptz,
 add column if not exists health_delivery_proof_at timestamptz,
 add column if not exists health_customer_received_at timestamptz,
 add column if not exists health_delivery_confirmed_at timestamptz,
 add column if not exists health_cancel_requested_at timestamptz,
 add column if not exists health_refund_status text not null default 'not_required' check(health_refund_status in ('not_required','pending','recorded')),
 add column if not exists health_refund_due_kes numeric not null default 0 check(health_refund_due_kes>=0);
create table if not exists private.health_order_evidence(
 order_id uuid primary key references public.health_medicine_orders(id) on delete restrict,
 dispatch_by uuid references auth.users(id), dispatch_reference text,
 proof_by uuid references auth.users(id), proof_reference text,
 cod_by uuid references auth.users(id), cod_reference text,
 confirmed_by uuid references auth.users(id), confirmation_reference text,
 cancellation_reason text, cancelled_by uuid references auth.users(id)
);
create table if not exists private.health_financial_records(
 id uuid primary key default gen_random_uuid(),
 order_id uuid not null references public.health_medicine_orders(id) on delete restrict,
 kind text not null check(kind in ('refund','settlement','cod_collection')),
 amount_kes numeric not null check(amount_kes>0),
 reference text not null,
 recorded_by uuid not null references auth.users(id), recorded_at timestamptz not null default now(),
 unique(order_id,kind)
);
create unique index if not exists health_financial_record_reference_unique on private.health_financial_records(lower(btrim(reference)));
alter table private.health_order_evidence enable row level security;
alter table private.health_financial_records enable row level security;
revoke all on private.health_order_evidence,private.health_financial_records from public,anon,authenticated;

-- Reject unsupported cross-county Health fees rather than charging a local amount.
create or replace function private.health_location_key(p_name text)
returns text language sql immutable set search_path='' as $fn$
 select lower(btrim(regexp_replace(coalesce(p_name,''),'\s+county\s*$','','i')));
$fn$;
create or replace function private.health_assert_local_delivery(p_provider uuid,p_zone text,p_county text,p_sub_county text,p_pickup_station uuid)
returns void language plpgsql stable security definer set search_path='' as $fn$
declare h public.health_medicine_accounts%rowtype; station public.pickup_stations%rowtype;
begin
 select * into h from public.health_medicine_accounts where user_id=p_provider and application_status='approved' and availability_status<>'closed';
 if not found or private.health_location_key(h.county)='' then raise exception 'Health provider dispatch location is not verified'; end if;
 if p_zone='pickup' then
   select * into station from public.pickup_stations where id=p_pickup_station and is_active=true;
   if not found or private.health_location_key(station.county)<>private.health_location_key(h.county) then raise exception 'Choose an active pickup station in the Health provider county; request a verified quote for other counties before paying'; end if;
 elsif p_zone in ('cbd','estate','outside') then
   if private.health_location_key(p_county)='' or private.health_location_key(p_county)<>private.health_location_key(h.county) then raise exception 'Inter-county Health delivery requires a verified quote before payment. Local zone rates do not apply.'; end if;
   if p_zone in ('cbd','estate') and (private.health_location_key(p_sub_county)='' or private.health_location_key(p_sub_county)<>private.health_location_key(h.sub_county)) then raise exception 'CBD and estate rates apply only in the provider sub-county. Choose an appropriate verified delivery option.'; end if;
 else raise exception 'Choose a supported Health delivery option';
 end if;
end;
$fn$;
revoke all on function private.health_location_key(text),private.health_assert_local_delivery(uuid,text,text,text,uuid) from public,anon,authenticated;

create or replace function public.customer_health_checkout_scope(p_items jsonb,p_zone text,p_county text,p_sub_county text,p_pickup_station uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
declare v_provider uuid; p public.health_medicine_products%rowtype; item jsonb; seen uuid[]:='{}'; qty numeric;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 50 then raise exception 'Health cart is empty';end if;
 for item in select * from jsonb_array_elements(p_items) loop
   qty:=coalesce((item->>'quantity')::numeric,0);
   if qty<=0 or (item->>'product_id')::uuid=any(seen) then raise exception 'Invalid or duplicate Health item'; end if;
   select * into p from public.health_medicine_products where id=(item->>'product_id')::uuid and approval_status='approved' and availability_status='available' and order_mode='cart';
   if not found or p.quantity_available<qty then raise exception 'Health item no longer available';end if;
   if p.product_kind='pharmaceutical' and not private.health_pharmacist_active(p.provider_id) then raise exception 'Pharmacy verification is no longer active';end if;
   if v_provider is null then v_provider=p.provider_id;elsif v_provider<>p.provider_id then raise exception 'Health checkout requires one provider';end if;
   seen=array_append(seen,p.id);
 end loop;
 perform private.health_assert_local_delivery(v_provider,p_zone,p_county,p_sub_county,p_pickup_station);
 return jsonb_build_object('ok',true);
end;
$fn$;
create or replace function private.health_order_location_guard()
returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 perform private.health_assert_local_delivery(new.provider_id,new.delivery_zone,new.county,new.sub_county,new.pickup_station_id);
 return new;
end;
$fn$;
revoke all on function private.health_order_location_guard() from public,anon,authenticated;
drop trigger if exists health_order_location_guard on public.health_medicine_orders;
create trigger health_order_location_guard before insert on public.health_medicine_orders for each row execute function private.health_order_location_guard();

-- Explicit verified delivery receipt, never auto-deliver based only on a partner status.
create or replace function public.customer_confirm_health_delivery(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare o public.health_medicine_orders%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into o from public.health_medicine_orders where id=p_order_id and customer_id=auth.uid() for update;
 if not found or o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'proof_recorded' or o.health_delivery_proof_at is null then raise exception 'Wait for verified Health delivery proof before confirming receipt';end if;
 if o.payment_status not in ('verified_paid','cod_paid') then raise exception 'Payment reconciliation is still pending; contact LEOGO';end if;
 update public.health_medicine_orders set health_dispatch_state='confirmed',health_customer_received_at=now(),health_delivery_confirmed_at=now(),order_status='delivered',delivered_at=now(),updated_at=now() where id=o.id;
 perform private.notify_partner(o.provider_id,'health_medicine','health_received','Health order delivery confirmed','The customer confirmed receipt after LEOGO verified delivery proof. Settlement is now eligible for reconciliation.','health_medicine_order',o.id,'health-orders','{}'::jsonb);
 return jsonb_build_object('ok',true,'status','delivered');
end;
$fn$;

create or replace function public.customer_request_health_cancellation(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare o public.health_medicine_orders%rowtype;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into o from public.health_medicine_orders where id=p_order_id and customer_id=auth.uid() for update;
 if not found or o.order_status not in ('placed','accepted','preparing','ready_for_handover') or o.health_dispatch_state<>'not_dispatched' then raise exception 'Contact Customer Care for orders already handed over or completed';end if;
 if o.health_cancel_requested_at is null then update public.health_medicine_orders set health_cancel_requested_at=now(),updated_at=now() where id=o.id;end if;
 return jsonb_build_object('ok',true,'status','cancellation_requested');
end;
$fn$;

-- Administrative operations record verified facts. No automated money transfer is performed.
create or replace function public.admin_health_order_operation(p_order_id uuid,p_action text,p_reference text default null,p_amount numeric default null,p_notes text default null)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare o public.health_medicine_orders%rowtype; v_ref text:=btrim(coalesce(p_reference,'')); v_notes text:=btrim(coalesce(p_notes,'')); v_due numeric:=0; v_kind text; v_item record;
begin
 if auth.uid() is null or not private.is_leogo_admin('orders.manage') then raise exception 'Health order management permission required';end if;
 if p_action not in ('dispatch','proof','cod_collection','complete_offline','cancel','refund','settlement') or p_action is null then raise exception 'Unsupported Health order action';end if;
 if p_action in ('cod_collection','refund','settlement') and not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 select * into o from public.health_medicine_orders where id=p_order_id for update;
 if not found then raise exception 'Health order not found';end if;
 if p_action<>'cancel' and (length(v_ref)<5 or length(v_ref)>100) then raise exception 'Record a verified tracking, receipt or evidence reference';end if;
 if p_action in ('dispatch','proof','complete_offline','cancel') then
   insert into private.health_order_evidence(order_id) values(o.id) on conflict do nothing;
 end if;

 if p_action='dispatch' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'not_dispatched' or o.payment_status not in ('verified_paid','cod_due','cod_paid') then raise exception 'Health Partner handover and verified payment or COD are required first';end if;
   if o.payment_method='cod' and o.delivery_fee_kes>0 and o.cod_delivery_fee_status<>'verified' then raise exception 'COD delivery fee must be verified';end if;
   if o.health_cancel_requested_at is not null then raise exception 'Resolve the pending cancellation request first';end if;
   update private.health_order_evidence set dispatch_by=auth.uid(),dispatch_reference=v_ref where order_id=o.id;
   update public.health_medicine_orders set health_dispatch_state='dispatched',health_tracking_reference=v_ref,health_dispatched_at=now(),updated_at=now() where id=o.id;
 elsif p_action='proof' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'dispatched' then raise exception 'Record dispatch before delivery proof';end if;
   if length(v_notes)<10 then raise exception 'Record how actual rider or pickup receipt was independently checked';end if;
   update private.health_order_evidence set proof_by=auth.uid(),proof_reference=v_ref where order_id=o.id;
   update public.health_medicine_orders set health_dispatch_state='proof_recorded',health_delivery_proof_at=now(),updated_at=now() where id=o.id;
 elsif p_action='cod_collection' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'proof_recorded' or o.payment_method<>'cod' or o.payment_status<>'cod_due' then raise exception 'Verified delivery proof and outstanding COD balance required';end if;
   if o.delivery_fee_kes>0 and o.cod_delivery_fee_status<>'verified' then raise exception 'COD delivery fee must be verified first';end if;
   v_due:=o.grand_total_kes-case when o.cod_delivery_fee_status='verified' then o.delivery_fee_kes else 0 end;
   if p_amount is null or p_amount<>v_due or v_due<=0 then raise exception 'Enter the exact reconciled COD balance of KSh %',v_due;end if;
   v_kind:='cod_collection';
   insert into private.health_financial_records(order_id,kind,amount_kes,reference,recorded_by) values(o.id,v_kind,v_due,v_ref,auth.uid());
   update public.health_medicine_orders set payment_status='cod_paid',payment_verified_at=now(),payment_verified_by=auth.uid(),updated_at=now() where id=o.id;
 elsif p_action='complete_offline' then
   if o.order_status<>'handed_to_leogo' or o.health_dispatch_state<>'proof_recorded' or o.payment_status not in ('verified_paid','cod_paid') then raise exception 'Verified delivery proof and reconciled payment required';end if;
   if length(v_notes)<10 then raise exception 'Record verified customer receipt or rider/pickup proof of final release';end if;
   update private.health_order_evidence set confirmed_by=auth.uid(),confirmation_reference=v_ref where order_id=o.id;
   update public.health_medicine_orders set health_dispatch_state='confirmed',health_delivery_confirmed_at=now(),order_status='delivered',delivered_at=now(),updated_at=now() where id=o.id;
 elsif p_action='cancel' then
   if o.order_status not in ('placed','accepted','preparing','ready_for_handover') or o.health_dispatch_state<>'not_dispatched' then raise exception 'Only an unhanded Health order can be cancelled here';end if;
   if length(v_notes)<5 then raise exception 'Record cancellation reason and confirmation no items were handed over';end if;
   if o.payment_status in ('submitted','cod_paid') or o.cod_delivery_fee_status='submitted' then raise exception 'Resolve payment evidence before cancellation';end if;
   v_due:=case when o.payment_status='verified_paid' then o.grand_total_kes when o.cod_delivery_fee_status='verified' then o.delivery_fee_kes else 0 end;
   for v_item in select product_id,sum(quantity) as quantity from public.health_medicine_order_items where order_id=o.id group by product_id loop
     update public.health_medicine_products set quantity_available=quantity_available+v_item.quantity,
       availability_status=case when availability_status='out_of_stock' and approval_status='approved' then 'available' else availability_status end,updated_at=now() where id=v_item.product_id;
   end loop;
   update private.health_order_evidence set cancelled_by=auth.uid(),cancellation_reason=v_notes where order_id=o.id;
   update public.health_medicine_orders set order_status='cancelled',cancelled_at=now(),health_refund_due_kes=v_due,health_refund_status=case when v_due>0 then 'pending' else 'not_required' end,updated_at=now() where id=o.id;
 elsif p_action='refund' then
   if o.order_status<>'cancelled' or o.health_refund_status<>'pending' then raise exception 'No pending Health refund exists';end if;
   v_due:=o.health_refund_due_kes;
   if p_amount is null or p_amount<>v_due or v_due<=0 then raise exception 'Enter the exact reconciled refund amount KSh %',v_due;end if;
   v_kind:='refund';
   insert into private.health_financial_records(order_id,kind,amount_kes,reference,recorded_by) values(o.id,v_kind,v_due,v_ref,auth.uid());
   update public.health_medicine_orders set health_refund_status='recorded',updated_at=now() where id=o.id;
 elsif p_action='settlement' then
   if o.order_status<>'delivered' or o.health_dispatch_state<>'confirmed' or o.health_delivery_confirmed_at is null or o.payment_status not in ('verified_paid','cod_paid') then raise exception 'Verified confirmed receipt and reconciled payment required before settlement';end if;
   if o.health_refund_status<>'not_required' then raise exception 'Resolve refund before settlement';end if;
   v_due:=o.items_subtotal_kes;
   if p_amount is null or p_amount<>v_due or v_due<=0 then raise exception 'Confirm exact provider item subtotal KSh %; no payment is initiated here',v_due;end if;
   v_kind:='settlement';
   insert into private.health_financial_records(order_id,kind,amount_kes,reference,recorded_by) values(o.id,v_kind,v_due,v_ref,auth.uid());
 end if;
 perform private.write_admin_audit('health.order.'||p_action,'health_medicine_order',o.id::text,jsonb_build_object('status',o.order_status,'payment_status',o.payment_status,'dispatch_state',o.health_dispatch_state), (select jsonb_build_object('status',order_status,'payment_status',payment_status,'dispatch_state',health_dispatch_state,'refund_status',health_refund_status) from public.health_medicine_orders where id=o.id),jsonb_build_object('reference',nullif(v_ref,''),'notes',nullif(v_notes,''),'recorded_amount',p_amount));
 if p_action<>'settlement' then
   insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
   values(o.customer_id,'order','Health order update','LEOGO has recorded a Health order update. View your order in My Activity.','health_medicine_order',o.id,'health_ops_'||p_action||'_'||o.id::text,'orders','{}'::jsonb);
 end if;
 perform private.notify_partner(o.provider_id,'health_medicine','health_order_'||p_action,'Health order update','LEOGO recorded a Health order workflow update. Check your order status.','health_medicine_order',o.id,'health-orders','{}'::jsonb);
 return jsonb_build_object('ok',true,'action',p_action);
end;
$fn$;

create or replace function public.admin_list_health_order_reconciliation()
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 if auth.uid() is null or not (private.is_leogo_admin('orders.read') or private.is_leogo_admin('orders.payment_verify')) then raise exception 'Admin permission required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('order_id',o.id,'settlement_recorded',exists(select 1 from private.health_financial_records f where f.order_id=o.id and f.kind='settlement'),'refund_status',o.health_refund_status,'refund_due_kes',o.health_refund_due_kes,'settlement_eligible',o.order_status='delivered' and o.health_dispatch_state='confirmed' and o.payment_status in ('verified_paid','cod_paid') and o.health_refund_status='not_required','provider_entitlement_kes',o.items_subtotal_kes)) from public.health_medicine_orders o),'[]'::jsonb);
end;
$fn$;
create or replace function public.health_list_own_settlements()
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('order_id',o.id,'amount_kes',f.amount_kes,'recorded_at',f.recorded_at,'reference',f.reference)) from private.health_financial_records f join public.health_medicine_orders o on o.id=f.order_id where o.provider_id=auth.uid() and f.kind='settlement'),'[]'::jsonb);
end;
$fn$;

revoke all on function public.customer_health_checkout_scope(jsonb,text,text,text,uuid),public.customer_confirm_health_delivery(uuid),public.customer_request_health_cancellation(uuid),public.admin_health_order_operation(uuid,text,text,numeric,text),public.admin_list_health_order_reconciliation(),public.health_list_own_settlements() from public,anon;
grant execute on function public.customer_health_checkout_scope(jsonb,text,text,text,uuid),public.customer_confirm_health_delivery(uuid),public.customer_request_health_cancellation(uuid),public.admin_health_order_operation(uuid,text,text,numeric,text),public.admin_list_health_order_reconciliation(),public.health_list_own_settlements() to authenticated;

-- Freeze preparation/handover if cancellation is requested; do not prevent
-- recording a verified receipt after physical handover, even if credential expires.
create or replace function private.health_prescription_fulfillment_hold()
returns trigger language plpgsql security definer set search_path='' as $hold$
begin
 if new.order_status in ('accepted','preparing','ready_for_handover','handed_to_leogo') and new.health_cancel_requested_at is not null then raise exception 'Resolve pending customer cancellation before preparation or handover';end if;
 if new.order_status in ('accepted','preparing','ready_for_handover','handed_to_leogo') and exists(select 1 from public.health_medicine_order_items i where i.order_id=new.id and i.product_kind='pharmaceutical') and not private.health_pharmacist_active(new.provider_id) then raise exception 'Pharmacist physical credential is not current; contact Admin';end if;
 if new.order_status in ('accepted','preparing','ready_for_handover','handed_to_leogo') and (new.prescription_required or exists(select 1 from public.health_medicine_order_items i where i.order_id=new.id and i.requires_prescription))
 and (not private.health_pharmacist_active(new.provider_id) or not exists(select 1 from private.health_prescription_reviews r join private.health_pharmacy_credentials c on c.provider_id=r.provider_id and c.verified_at=r.credential_verified_at and c.revoked_at is null where r.id=new.prescription_review_id and r.status='consumed' and r.customer_id=new.customer_id and r.provider_id=new.provider_id and r.prescription_path=new.prescription_path)) then raise exception 'Prescription approval or physical credential is not valid for this order; contact Admin';end if;
 if new.order_status='delivered' and (new.health_dispatch_state<>'confirmed' or new.health_delivery_confirmed_at is null or new.payment_status not in ('verified_paid','cod_paid')) then raise exception 'Verified receipt and reconciled payment required';end if;
 return new;
end;
$hold$;
revoke all on function private.health_prescription_fulfillment_hold() from public,anon,authenticated;
