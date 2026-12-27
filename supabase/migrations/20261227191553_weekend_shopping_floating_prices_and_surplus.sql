-- Weekend Shopping dynamic-price cycle ledger. Production launch lock stays in place.
-- New RPCs inherit access only in an environment where the prior staging RPCs are executable.
alter table public.weekend_shopping_cycles
  drop constraint weekend_shopping_cycles_check,
  add column carried_in_kes numeric(12,2) not null default 0 check(carried_in_kes>=0),
  add column quote_revision uuid;
create table private.weekend_quote_history (
 revision uuid primary key, cycle_id uuid not null references public.weekend_shopping_cycles(id),
 quoted_at timestamptz not null default now(), items jsonb not null,
 target_kes numeric(12,2) not null check(target_kes>0),
 delivery_kes numeric(12,2) not null, service_kes numeric(12,2) not null
);
create index weekend_quote_history_cycle_idx on private.weekend_quote_history(cycle_id,quoted_at desc);
alter table private.weekend_quote_history enable row level security;
revoke all on private.weekend_quote_history from public,anon,authenticated;
create table private.weekend_surplus_dispositions (
 source_cycle_id uuid primary key references public.weekend_shopping_cycles(id),
 target_cycle_id uuid references public.weekend_shopping_cycles(id),
 refund_id uuid unique references public.weekend_shopping_refunds(id),
 amount_kes numeric(12,2) not null check(amount_kes>0),
 created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
 check((target_cycle_id is not null)::int+(refund_id is not null)::int=1),
 check(target_cycle_id is null or target_cycle_id<>source_cycle_id)
);
create index weekend_surplus_target_idx on private.weekend_surplus_dispositions(target_cycle_id);
alter table private.weekend_surplus_dispositions enable row level security;
revoke all on private.weekend_surplus_dispositions from public,anon,authenticated;

-- Protect the ledger via existing shared verified-reference registry, preserving all original kinds.
alter table private.marketplace_reconciled_references drop constraint marketplace_reconciled_references_payment_kind_check;
alter table private.marketplace_reconciled_references add constraint marketplace_reconciled_references_payment_kind_check
 check(payment_kind in('marketplace_order','cod_upfront','seller_settlement','weekend_payment','weekend_refund'));

create or replace function private.weekend_claim_verified_reference(p_ref text,p_kind text,p_id uuid,p_amount numeric,p_snapshot jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(p_ref);
begin
 if r is null or p_kind not in('weekend_payment','weekend_refund') or p_amount<=0 then raise exception 'Invalid Weekend Shopping evidence';end if;
 perform private.marketplace_assert_reference_available(r,p_kind,p_id);
 if exists(select 1 from private.service_reconciled_references x where x.reference=r)
 or exists(select 1 from private.weekend_payment_evidence x where private.marketplace_reference(x.provider_reference)=r and (p_kind<>'weekend_payment' or x.payment_id<>p_id))
 or exists(select 1 from public.weekend_shopping_refunds x where private.marketplace_reference(x.refund_reference)=r and (p_kind<>'weekend_refund' or x.id<>p_id))
 then raise exception 'This transaction reference has already been reconciled';end if;
 insert into private.marketplace_reconciled_references(reference,payment_kind,record_id,amount_kes,account_snapshot,verified_by)
 values(r,p_kind,p_id,p_amount,p_snapshot,auth.uid());
end $$;
revoke all on function private.weekend_claim_verified_reference(text,text,uuid,numeric,jsonb) from public,anon,authenticated;

-- Refresh the saved product quantities from authoritative prices and the existing checkout quote.
-- The old quote remains intact if products/routes are no longer available.
create or replace function private.weekend_refresh_price(p_cycle_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.weekend_shopping_cycles%rowtype; p public.weekend_shopping_plans%rowtype;
 i record; pr public.seller_products%rowtype; vr public.seller_product_variants%rowtype;
 v_cart jsonb; v_quote jsonb; v_lines jsonb:='[]'::jsonb; v_regular numeric; v_seller numeric;
 v_items numeric:=0; v_service numeric; v_delivery numeric; v_pending numeric;
 v_changed boolean:=false; v_revision uuid; v_funded numeric; v_status text;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into c from public.weekend_shopping_cycles where id=p_cycle_id for update;
 if not found then raise exception 'Shopping cycle unavailable';end if;
 select * into p from public.weekend_shopping_plans where id=c.plan_id;
 if p.customer_id<>auth.uid() and not private.is_leogo_admin() then raise exception 'Shopping cycle unavailable';end if;
 if c.status not in('funding','funded','release_ready') or c.released_order_id is not null or c.quote_confirmed_at is null then raise exception 'Shopping cycle is not open for repricing';end if;
 if p.delivery_zone is null then raise exception 'Complete delivery details';end if;
 if exists(select 1 from public.weekend_shopping_items where cycle_id=c.id group by product_id,variant_id having count(*)>1) then
   raise exception 'Duplicate saved lines need review; no money changed';
 end if;
 -- Lock catalogue rows in deterministic order so release prices remain stable inside its transaction.
 perform 1 from public.seller_products x where x.id in(select product_id from public.weekend_shopping_items where cycle_id=c.id) order by x.id for update;
 perform 1 from public.seller_product_variants x where x.id in(select variant_id from public.weekend_shopping_items where cycle_id=c.id) order by x.id for update;
 select jsonb_agg(jsonb_build_object('product_id',product_id,'variant_id',variant_id,'quantity',qty) order by id)
 into v_cart from public.weekend_shopping_items where cycle_id=c.id;
 v_quote:=public.customer_market_day_checkout_quote(v_cart,p.delivery_zone,p.county,p.sub_county,p.estate,p.pickup_station_id,null::text);
 if coalesce((v_quote->>'leogo_delivery_subsidy_kes')::numeric,0)>0 then raise exception 'Temporary free-delivery offers cannot be reserved for Weekend Shopping';end if;
 for i in select * from public.weekend_shopping_items where cycle_id=c.id order by id loop
   select * into pr from public.seller_products where id=i.product_id;
   if not found or pr.seller_id<>i.seller_id then raise exception 'Saved seller or product is unavailable';end if;
   if i.variant_id is not null then
     select * into vr from public.seller_product_variants where id=i.variant_id and product_id=pr.id and is_active;
     if not found then raise exception 'Saved variant unavailable';end if;
     v_seller:=vr.price_kes;v_regular:=coalesce(vr.leogo_price_kes,vr.price_kes);
   else
     if pr.has_variants then raise exception 'Saved product now requires a variant';end if;
     v_seller:=pr.price_kes;v_regular:=coalesce(pr.leogo_price_kes,pr.price_kes);
   end if;
   if v_seller is null or v_seller<0 or v_regular is null or v_regular<=0 then raise exception 'Saved product price unavailable';end if;
   v_items:=v_items+v_regular*i.qty;
   v_changed:=v_changed or v_regular is distinct from i.customer_unit_kes or v_seller is distinct from i.seller_unit_kes;
   v_lines:=v_lines||jsonb_build_array(jsonb_build_object('item_id',i.id,'product_id',i.product_id,'variant_id',i.variant_id,'name',i.product_name,'quantity',i.qty,'seller_unit_kes',v_seller,'customer_unit_kes',v_regular));
 end loop;
 -- Regular marketplace prices are floating; temporary promotions must not promise a future discounted price.
 if round(v_items,2) is distinct from (v_quote->>'items_subtotal_kes')::numeric then raise exception 'Temporary promotion changes this quote; review the cart after the promotion';end if;
 v_service:=(v_quote->>'service_fee_kes')::numeric;
 v_delivery:=(v_quote->>'delivery_fee_kes')::numeric+coalesce((v_quote->>'pickup_fee_kes')::numeric,0);
 if v_items<=0 or v_service is null or v_delivery is null or v_service<0 or v_delivery<0 then raise exception 'Current delivery or product quote unavailable';end if;
 v_items:=round(v_items,2);
 v_changed:=v_changed or c.quote_revision is null or v_items is distinct from c.items_total_kes or v_service is distinct from c.service_fee_kes or v_delivery is distinct from c.delivery_fee_kes;
 v_revision:=c.quote_revision;
 v_funded:=c.verified_paid_kes+c.carried_in_kes;
 select coalesce(sum(amount_kes),0) into v_pending from public.weekend_shopping_payments where cycle_id=c.id and status='pending';
 v_status:=case when v_funded>=v_items+v_service+v_delivery then 'funded' else 'funding' end;
 if not v_changed and c.status='release_ready' and v_status='funded' and v_pending=0 then v_status:='release_ready';end if;
 if v_changed then
   v_revision:=gen_random_uuid();
   update public.weekend_shopping_items w set seller_unit_kes=(x->>'seller_unit_kes')::numeric,customer_unit_kes=(x->>'customer_unit_kes')::numeric
   from jsonb_array_elements(v_lines) x where w.id=(x->>'item_id')::uuid;
   insert into private.weekend_quote_history(revision,cycle_id,items,target_kes,delivery_kes,service_kes)
     values(v_revision,c.id,v_lines,v_items+v_service+v_delivery,v_delivery,v_service);
 end if;
 update public.weekend_shopping_cycles set items_total_kes=v_items,delivery_fee_kes=v_delivery,service_fee_kes=v_service,
 quote_revision=v_revision,quote_confirmed_at=case when v_changed then now() else quote_confirmed_at end,quote_version='floating-v2',
 status=v_status,release_approved_by=case when v_status='release_ready' then release_approved_by else null end,
 release_approved_at=case when v_status='release_ready' then release_approved_at else null end
 where id=c.id;
 return jsonb_build_object('cycle_id',c.id,'revision',v_revision,'items',v_lines,'items_total_kes',v_items,'service_fee_kes',v_service,'delivery_fee_kes',v_delivery,
  'amount_due_kes',v_items+v_service+v_delivery,'verified_paid_kes',c.verified_paid_kes,'carried_in_kes',c.carried_in_kes,
  'funded_kes',v_funded,'pending_kes',v_pending,'remaining_kes',greatest(v_items+v_service+v_delivery-v_funded,0),
  'claimable_kes',greatest(v_items+v_service+v_delivery-v_funded-v_pending,0),'surplus_kes',greatest(v_funded-v_items-v_service-v_delivery,0),
  'status',v_status,'price_changed',v_changed);
end $$;
revoke all on function private.weekend_refresh_price(uuid) from public,anon,authenticated;

create or replace function public.customer_refresh_weekend_price(p_cycle_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not exists(select 1 from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id where c.id=p_cycle_id and p.customer_id=auth.uid()) then raise exception 'Shopping cycle unavailable';end if;
 return private.weekend_refresh_price(p_cycle_id);
end $$;

create or replace function public.admin_refresh_weekend_price(p_cycle_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not private.is_leogo_admin() then raise exception 'Admin permission required';end if;
 return private.weekend_refresh_price(p_cycle_id);
end $$;

-- Use the quote the customer actually saw before making a payment. A price drop
-- while a transfer is in flight must not erase the actual verified receipt.
create or replace function public.customer_submit_weekend_payment_v2(p_cycle_id uuid,p_amount numeric,p_reference text,p_quote_revision uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare c public.weekend_shopping_cycles%rowtype; q private.weekend_quote_history%rowtype; v_pending numeric; v_id uuid; r text:=private.marketplace_reference(p_reference);
begin
 if auth.uid() is null or r is null or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'Valid payment reference and amount required';end if;
 select c0.* into c from public.weekend_shopping_cycles c0 join public.weekend_shopping_plans p on p.id=c0.plan_id
 where c0.id=p_cycle_id and p.customer_id=auth.uid() and p.status='funding' and c0.status in('funding','funded','release_ready') for update of c0;
 if not found then raise exception 'Cycle not accepting payments';end if;
 select * into q from private.weekend_quote_history where cycle_id=c.id and revision=p_quote_revision;
 if not found then raise exception 'Refresh the current shopping quote first';end if;
 select coalesce(sum(amount_kes),0) into v_pending from public.weekend_shopping_payments where cycle_id=c.id and status='pending';
 if p_amount>greatest(q.target_kes-c.verified_paid_kes-c.carried_in_kes-v_pending,0) then raise exception 'Amount exceeds the displayed unclaimed balance';end if;
 if exists(select 1 from public.weekend_shopping_payments x where private.marketplace_reference(x.payment_reference)=r and x.status<>'rejected') then raise exception 'Reference already submitted';end if;
 insert into public.weekend_shopping_payments(cycle_id,customer_id,amount_kes,payment_reference) values(c.id,auth.uid(),p_amount,r) returning id into v_id;
 update public.weekend_shopping_cycles set release_approved_by=null,release_approved_at=null,status=case when verified_paid_kes+carried_in_kes>=amount_due_kes then 'funded' else 'funding' end where id=c.id;
 return v_id;
end $$;

create or replace function public.admin_review_weekend_payment(p_payment_id uuid,p_approve boolean)
returns void language plpgsql security definer set search_path='' as $$
declare w record;c record;e record;
begin
 if auth.uid() is null or not private.is_leogo_admin('settlements.read') or p_approve is null then raise exception 'Finance permission required';end if;
 select * into w from public.weekend_shopping_payments where id=p_payment_id;
 if not found then raise exception 'Payment missing';end if;
 select * into c from public.weekend_shopping_cycles where id=w.cycle_id for update;
 select * into w from public.weekend_shopping_payments where id=p_payment_id for update;
 if w.status<>'pending' then raise exception 'Payment already reviewed';end if;
 if p_approve then
  select * into e from private.weekend_payment_evidence where payment_id=w.id;
  if not found or e.recorded_by=auth.uid() or e.received_amount_kes<>w.amount_kes or private.marketplace_reference(e.provider_reference) is distinct from private.marketplace_reference(w.payment_reference) then raise exception 'Matching evidence and independent second reviewer required';end if;
  if c.status not in('funding','funded','release_ready') or c.quote_confirmed_at is null then raise exception 'Cycle not eligible';end if;
  perform private.weekend_claim_verified_reference(w.payment_reference,'weekend_payment',w.id,w.amount_kes,jsonb_build_object('account_id',e.account_id,'received_at',e.received_at));
  update public.weekend_shopping_cycles set verified_paid_kes=verified_paid_kes+w.amount_kes,
  status=case when verified_paid_kes+carried_in_kes+w.amount_kes>=amount_due_kes then 'funded' else 'funding' end,
  release_approved_by=null,release_approved_at=null where id=c.id;
 end if;
 update public.weekend_shopping_payments set status=case when p_approve then 'verified' else 'rejected' end,verified_at=now(),verified_by=auth.uid() where id=w.id;
end $$;

create or replace function public.admin_mark_weekend_release_ready_v2(p_cycle_id uuid,p_quote_revision uuid)
returns void language plpgsql security definer set search_path='' as $$
declare c public.weekend_shopping_cycles%rowtype; q jsonb;
begin
 if auth.uid() is null or not private.is_leogo_admin() then raise exception 'Admin permission required';end if;
 q:=private.weekend_refresh_price(p_cycle_id);
 if (q->>'revision')::uuid is distinct from p_quote_revision then raise exception 'Prices changed; refresh and review the current amount';end if;
 select * into c from public.weekend_shopping_cycles where id=p_cycle_id for update;
 if c.status not in('funded','release_ready') or c.verified_paid_kes+c.carried_in_kes<c.amount_due_kes or c.delivery_date>(now() at time zone 'Africa/Nairobi')::date then raise exception 'Full verified funding and scheduled date required';end if;
 if (q->>'pending_kes')::numeric>0 then raise exception 'Resolve all payment claims before release';end if;
 update public.weekend_shopping_cycles set status='release_ready',release_approved_by=auth.uid(),release_approved_at=now() where id=c.id;
end $$;

CREATE OR REPLACE FUNCTION public.customer_release_weekend_order_v2(p_cycle_id uuid, p_quote_revision uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_cycle record;v_plan record;v_items jsonb;v_order jsonb;v_order_id uuid;
 v_current jsonb;v_quote jsonb;v_seller_delta numeric;v_total numeric;
begin
 if v_uid is null then raise exception 'Sign in required';end if;
 select c.* into v_cycle from public.weekend_shopping_cycles c where c.id=p_cycle_id for update;
 if not found then raise exception 'Shopping cycle unavailable';end if;
 select * into v_plan from public.weekend_shopping_plans where id=v_cycle.plan_id and customer_id=v_uid;
 if not found then raise exception 'Shopping cycle does not belong to you';end if;
 if v_cycle.status='released' and v_cycle.released_order_id is not null then
 return jsonb_build_object('order_id',v_cycle.released_order_id,'already_released',true);end if;
 v_current:=private.weekend_refresh_price(p_cycle_id);
 if (v_current->>'revision')::uuid is distinct from p_quote_revision or (v_current->>'pending_kes')::numeric>0 then raise exception 'Quote changed or payment review pending; refresh checkout';end if;
 select * into v_cycle from public.weekend_shopping_cycles where id=p_cycle_id for update;
 if v_cycle.status<>'release_ready' or v_cycle.released_order_id is not null
 or v_cycle.verified_paid_kes+v_cycle.carried_in_kes<v_cycle.amount_due_kes or v_cycle.delivery_date>(now() at time zone 'Africa/Nairobi')::date
 or v_cycle.quote_confirmed_at is null or v_cycle.release_approved_by is null
 then raise exception 'Full verified payment and Admin delivery release are required';end if;
 if v_plan.receiver_name is null or v_plan.contact_number is null or v_plan.delivery_zone is null
 then raise exception 'Complete your scheduled delivery details';end if;
 select jsonb_agg(jsonb_build_object('product_id',i.product_id,'variant_id',i.variant_id,'quantity',i.qty)
  order by i.id) into v_items from public.weekend_shopping_items i where i.cycle_id=p_cycle_id;
 if v_items is null then raise exception 'Shopping plan has no items';end if;
 -- Revalidate availability, actual current prices and fees before placing an order.
 v_quote:=public.customer_market_day_checkout_quote(v_items,v_plan.delivery_zone,v_plan.county,
 v_plan.sub_county,v_plan.estate,v_plan.pickup_station_id,null::text);
 v_total:=(v_quote->>'grand_total_kes')::numeric;
 if abs(v_total-v_cycle.amount_due_kes)>0.01 or
 abs((v_quote->>'items_subtotal_kes')::numeric-v_cycle.items_total_kes)>0.01 or
 coalesce((v_quote->>'leogo_delivery_subsidy_kes')::numeric,0)<>0
 then raise exception 'Prices or delivery charges changed. Admin reconciliation required before release';end if;
 -- This existing function controls stock deduction and seller-order creation.
 v_order:=public.customer_create_marketplace_order(v_items,v_plan.receiver_name,v_plan.contact_number,
 v_plan.delivery_zone,v_plan.county,v_plan.sub_county,v_plan.estate,v_plan.landmark,null,
 v_plan.pickup_station_id,'till','Verified Weekend Shopping savings cycle '||p_cycle_id::text);
 v_order_id:=(v_order->>'order_id')::uuid;
 if abs((v_order->>'grand_total_kes')::numeric-v_cycle.amount_due_kes)>0.01 then
 raise exception 'Checkout amount mismatch. All order changes rolled back';end if;
 select coalesce(sum(abs(oi.seller_unit_price_kes-wi.seller_unit_kes)*oi.quantity),0)
 into v_seller_delta from public.marketplace_order_items oi
 join public.weekend_shopping_items wi on wi.cycle_id=p_cycle_id and wi.product_id=oi.product_id
 and wi.variant_id is not distinct from oi.variant_id where oi.order_id=v_order_id;
 if v_seller_delta>0.01 or
 (select count(*) from public.marketplace_order_items where order_id=v_order_id)
 <>(select count(*) from public.weekend_shopping_items where cycle_id=p_cycle_id)
 then raise exception 'Seller prices changed. Admin reconciliation required before release';end if;
 update public.marketplace_orders
 set payment_method='weekend_savings',payment_status='verified_paid',
 payment_verified_at=now(),payment_verified_by=v_cycle.release_approved_by,
 external_amount_due_kes=0,payment_message='Fully funded through independently verified Weekend Shopping references'
 where id=v_order_id;
 update public.weekend_shopping_cycles set status='released',released_order_id=v_order_id
 where id=p_cycle_id;
 return jsonb_build_object('order_id',v_order_id,'order_reference',v_order->>'order_reference',
 'grand_total_kes',v_cycle.amount_due_kes,'payment_method','weekend_savings','status','released','surplus_kes',greatest(v_cycle.verified_paid_kes+v_cycle.carried_in_kes-v_cycle.amount_due_kes,0));
end $function$
;
CREATE OR REPLACE FUNCTION public.customer_cancel_weekend_cycle(p_cycle_id uuid, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c record;v_id uuid;
begin
 if auth.uid() is null or length(btrim(coalesce(p_reason,'')))<3 then raise exception 'Sign in and provide reason';end if;
 select c0.* into c from public.weekend_shopping_cycles c0 join public.weekend_shopping_plans p on p.id=c0.plan_id where c0.id=p_cycle_id and p.customer_id=auth.uid() for update of c0;
 if not found or c.status not in('funding','funded','release_ready') or c.released_order_id is not null then raise exception 'Cycle cannot be cancelled here';end if;
 if exists(select 1 from public.weekend_shopping_payments where cycle_id=c.id and status='pending') then raise exception 'Resolve pending payment claims first';end if;
 update public.weekend_shopping_cycles set status='cancelled' where id=c.id;
 if c.verified_paid_kes+c.carried_in_kes>0 then
 insert into public.weekend_shopping_refunds(cycle_id,customer_id,amount_kes,reason) values(c.id,auth.uid(),c.verified_paid_kes+c.carried_in_kes,btrim(p_reason)) returning id into v_id;
 end if;
 return v_id;
end $function$
;
CREATE OR REPLACE FUNCTION public.customer_generate_next_weekend_cycle(p_plan_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_plan record;v_last record;v_new uuid;v_date date;v_items jsonb;v_quote jsonb;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into v_plan from public.weekend_shopping_plans
 where id=p_plan_id and customer_id=auth.uid() and cadence='weekly' and status='funding' for update;
 if not found then raise exception 'Active weekly plan not found';end if;
 select * into v_last from public.weekend_shopping_cycles where plan_id=p_plan_id order by cycle_no desc limit 1;
 if not found or v_last.cycle_no>=52 then raise exception 'No further cycle available';end if;
 if v_last.status<>'released' then
 raise exception 'Previous cycle must be released first';end if;
 if v_plan.delivery_zone is null then raise exception 'A complete delivery quote is required';end if;
 v_date:=v_last.delivery_date+7;
 while v_date<=(now() at time zone 'Africa/Nairobi')::date loop v_date:=v_date+7;end loop;
 select jsonb_agg(jsonb_build_object('product_id',product_id,'variant_id',variant_id,'quantity',qty))
 into v_items from public.weekend_shopping_items where cycle_id=v_last.id;
 -- New cycle is immediately repriced against the current cart after copying its quantities.
 insert into public.weekend_shopping_cycles(plan_id,cycle_no,delivery_date,items_total_kes,
 delivery_fee_kes,service_fee_kes,quote_confirmed_at,quote_version)
 values(p_plan_id,v_last.cycle_no+1,v_date,v_last.items_total_kes,
 v_last.delivery_fee_kes,v_last.service_fee_kes,now(),'marketplace-v1')
 returning id into v_new;
 insert into public.weekend_shopping_items(cycle_id,product_id,variant_id,seller_id,product_name,qty,seller_unit_kes,customer_unit_kes)
 select v_new,product_id,variant_id,seller_id,product_name,qty,seller_unit_kes,customer_unit_kes
 from public.weekend_shopping_items where cycle_id=v_last.id;
 perform private.weekend_refresh_price(v_new);
 return v_new;
end $function$
;

-- A released cycle's surplus belongs to the customer, not LEOGO revenue.
-- The entire surplus is allocated once: to another owned, later open cycle or to a verified refund.
create or replace function public.customer_dispose_weekend_surplus(p_source_cycle_id uuid,p_target_cycle_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.weekend_shopping_cycles%rowtype;t public.weekend_shopping_cycles%rowtype;v_amount numeric;v_refund uuid;
begin
 if auth.uid() is null or p_source_cycle_id is null then raise exception 'Sign in required';end if;
 select c.* into s from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id
 where c.id=p_source_cycle_id and p.customer_id=auth.uid() for update of c;
 if not found or s.status<>'released' or s.released_order_id is null then raise exception 'Completed checkout required';end if;
 if exists(select 1 from private.weekend_surplus_dispositions where source_cycle_id=s.id) then raise exception 'Surplus already allocated';end if;
 v_amount:=s.verified_paid_kes+s.carried_in_kes-s.amount_due_kes;
 if v_amount<=0 then raise exception 'No surplus available';end if;
 if p_target_cycle_id is null then
  insert into public.weekend_shopping_refunds(cycle_id,customer_id,amount_kes,reason)
   values(s.id,auth.uid(),v_amount,'Weekend Shopping price surplus') returning id into v_refund;
 else
  select c.* into t from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id
  where c.id=p_target_cycle_id and p.customer_id=auth.uid() and c.status in('funding','funded','release_ready') and c.delivery_date>s.delivery_date for update of c;
  if not found or t.quote_confirmed_at is null then raise exception 'Choose your own later open Weekend Shopping cycle';end if;
  update public.weekend_shopping_cycles set carried_in_kes=carried_in_kes+v_amount,
  status=case when verified_paid_kes+carried_in_kes+v_amount>=amount_due_kes then 'funded' else 'funding' end,
  release_approved_at=null,release_approved_by=null where id=t.id;
 end if;
 insert into private.weekend_surplus_dispositions(source_cycle_id,target_cycle_id,refund_id,amount_kes,created_by)
 values(s.id,p_target_cycle_id,v_refund,v_amount,auth.uid());
 return jsonb_build_object('amount_kes',v_amount,'target_cycle_id',p_target_cycle_id,'refund_id',v_refund);
end $$;

create or replace function public.customer_weekend_surplus_status()
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('cycle_id',c.id,'available_kes',
 case when c.status='released' and d.source_cycle_id is null then greatest(c.verified_paid_kes+c.carried_in_kes-c.amount_due_kes,0) else 0 end,
 'allocated_kes',coalesce(d.amount_kes,0),'target_cycle_id',d.target_cycle_id,'refund_id',r.id,'refund_status',r.status,'refund_amount_kes',r.amount_kes)),'[]'::jsonb)
 from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id
 left join private.weekend_surplus_dispositions d on d.source_cycle_id=c.id
 left join public.weekend_shopping_refunds r on r.cycle_id=c.id
 where auth.uid() is not null and p.customer_id=auth.uid();
$$;

create or replace function public.admin_review_weekend_refund_v2(p_refund_id uuid,p_action text,p_reference text default null,p_evidence_locator text default null,p_paid_amount numeric default null,p_recipient_verified boolean default false)
returns void language plpgsql security definer set search_path='' as $$
declare r record;c record;
begin
 if auth.uid() is null or not private.is_leogo_admin('settlements.read') then raise exception 'Finance permission required';end if;
 select * into r from public.weekend_shopping_refunds where id=p_refund_id for update;
 if not found then raise exception 'Refund missing';end if;
 select * into c from public.weekend_shopping_cycles where id=r.cycle_id;
 if (c.status='cancelled' and r.amount_kes=c.verified_paid_kes+c.carried_in_kes)
 or (c.status='released' and exists(select 1 from private.weekend_surplus_dispositions d where d.refund_id=r.id and d.amount_kes=r.amount_kes))
 then null;else raise exception 'Refund does not correspond to the cycle ledger';end if;
 if p_action='approve' and r.status='requested' then
  update public.weekend_shopping_refunds set status='approved',approved_by=auth.uid(),approved_at=now() where id=r.id;
 elsif p_action='complete' and r.status='approved' then
  if r.approved_by=auth.uid() or p_paid_amount is distinct from r.amount_kes or p_recipient_verified is distinct from true or length(btrim(coalesce(p_evidence_locator,'')))<8 then raise exception 'Independent exact amount, customer recipient and refund evidence required';end if;
  perform private.weekend_claim_verified_reference(p_reference,'weekend_refund',r.id,r.amount_kes,jsonb_build_object('customer_id',r.customer_id,'recipient_verified',true));
  update public.weekend_shopping_refunds set status='completed',completed_by=auth.uid(),completed_at=now(),refund_reference=private.marketplace_reference(p_reference),evidence_locator=btrim(p_evidence_locator) where id=r.id;
 else raise exception 'Invalid refund transition';end if;
end $$;

CREATE OR REPLACE FUNCTION public.admin_list_weekend_ready()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when (select auth.uid()) is null or not private.is_leogo_admin() then '[]'::jsonb
 else coalesce(jsonb_agg(jsonb_build_object(
 'cycle_id',c.id,'plan_id',p.id,'customer_id',p.customer_id,'delivery_date',c.delivery_date,
 'customer',p.receiver_name,'delivery_zone',p.delivery_zone,'county',p.county,
 'amount_due_kes',c.amount_due_kes,'verified_paid_kes',c.verified_paid_kes,'carried_in_kes',c.carried_in_kes,'quote_revision',c.quote_revision,
 'status',c.status,'release_approved_at',c.release_approved_at
 ) order by c.delivery_date,c.created_at),'[]'::jsonb) end
 from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id
 where c.status in('funding','funded','release_ready') and p.status='funding'
 and (select private.is_leogo_admin())
$function$
;
CREATE OR REPLACE FUNCTION public.customer_weekend_reminders()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select coalesce(jsonb_agg(jsonb_build_object('cycle_id',c.id,'delivery_date',c.delivery_date,'remaining_kes',greatest(c.amount_due_kes-c.verified_paid_kes-c.carried_in_kes,0),'message',case when c.delivery_date<(now() at time zone 'Africa/Nairobi')::date then 'Your preferred date has passed. Contact LEOGO to review your shopping plan.' when c.status='funding' then 'Your shopping date is approaching. Complete your verified savings before delivery.' else 'Your shopping is fully funded. Check the delivery arrangements with LEOGO.' end) order by c.delivery_date),'[]'::jsonb)
from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id where auth.uid() is not null and p.customer_id=auth.uid() and c.status in('funding','funded','release_ready') and c.delivery_date<=(now() at time zone 'Africa/Nairobi')::date+3
$function$
;
CREATE OR REPLACE FUNCTION public.admin_weekend_shopping_reconciliation()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
select case when not (private.is_leogo_admin('reports.view') or private.is_leogo_admin('settlements.read') or private.is_leogo_admin()) then null
else jsonb_build_object(
 'total_plans',(select count(*) from public.weekend_shopping_plans),
 'total_cycles',(select count(*) from public.weekend_shopping_cycles),
 'total_cycle_targets_kes',(select coalesce(sum(amount_due_kes),0) from public.weekend_shopping_cycles where status<>'cancelled'),
 'verified_funding_kes',(select coalesce(sum(verified_paid_kes),0) from public.weekend_shopping_cycles),
 'carried_forward_kes',(select coalesce(sum(amount_kes),0) from private.weekend_surplus_dispositions where target_cycle_id is not null),
 'refunds_completed_kes',(select coalesce(sum(amount_kes),0) from public.weekend_shopping_refunds where status='completed'),
 'awaiting_funding_kes',(select coalesce(sum(greatest(amount_due_kes-verified_paid_kes-carried_in_kes,0)),0) from public.weekend_shopping_cycles where status='funding'),
 'pending_payment_claims_kes',(select coalesce(sum(amount_kes),0) from public.weekend_shopping_payments where status='pending'),
 'pending_claims_count',(select count(*) from public.weekend_shopping_payments where status='pending'),
 'fully_funded_cycles',(select count(*) from public.weekend_shopping_cycles where status='funded'),
 'release_ready_cycles',(select count(*) from public.weekend_shopping_cycles where status='release_ready'),
 'released_cycles',(select count(*) from public.weekend_shopping_cycles where status='released'),
 'released_order_total_kes',(select coalesce(sum(o.grand_total_kes),0) from public.weekend_shopping_cycles c join public.marketplace_orders o on o.id=c.released_order_id where c.status='released'),
 'released_seller_subtotals_kes',(select coalesce(sum(so.seller_subtotal_kes),0) from public.weekend_shopping_cycles c join public.marketplace_seller_orders so on so.order_id=c.released_order_id where c.status='released'),
 'generated_at',now()
) end
$function$
;

CREATE OR REPLACE FUNCTION public.customer_create_weekend_shopping_quoted(p_items jsonb, p_date date, p_cadence text, p_receiver_name text, p_contact_number text, p_delivery_zone text, p_county text DEFAULT NULL::text, p_sub_county text DEFAULT NULL::text, p_estate text DEFAULT NULL::text, p_landmark text DEFAULT NULL::text, p_pickup_station_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_plan uuid;v_cycle record;v_quote jsonb;v_quoted_subtotal numeric;v_quoted_fee numeric;v_quoted_delivery numeric;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if length(btrim(coalesce(p_receiver_name,'')))<2 or length(btrim(coalesce(p_contact_number,'')))<7 then
 raise exception 'Receiver name and contact number are required';end if;
 if p_delivery_zone not in ('cbd','estate','outside','pickup') then raise exception 'Delivery zone is required';end if;
 if p_delivery_zone='pickup' and p_pickup_station_id is null then raise exception 'Choose a pickup station';end if;
 -- Reuse the exact marketplace quotation for current delivery/service policy.
 v_quote:=public.customer_market_day_checkout_quote(p_items,p_delivery_zone,p_county,p_sub_county,p_estate,p_pickup_station_id);
 if coalesce((v_quote->>'leogo_delivery_subsidy_kes')::numeric,0)>0 then
 raise exception 'Free-delivery campaign not supported for scheduled savings orders';end if;
 v_plan:=public.customer_create_weekend_shopping(p_items,p_date,p_cadence,p_county,p_sub_county,p_estate,p_landmark);
 select * into v_cycle from public.weekend_shopping_cycles where plan_id=v_plan and cycle_no=1 for update;
 v_quoted_subtotal:=(v_quote->>'items_subtotal_kes')::numeric;
 v_quoted_fee:=(v_quote->>'service_fee_kes')::numeric;
 v_quoted_delivery:=(v_quote->>'delivery_fee_kes')::numeric+coalesce((v_quote->>'pickup_fee_kes')::numeric,0);
 -- An active flash/market promotion can expire before delivery; do not pledge a future discount.
 if abs(v_cycle.items_total_kes-v_quoted_subtotal)>0.01 then
 raise exception 'Promotional pricing cannot be locked for this scheduled plan. Choose regularly priced items';end if;
 if v_quoted_fee is null or v_quoted_delivery is null or v_quoted_fee<0 or v_quoted_delivery<0 then
 raise exception 'Delivery quote is unavailable';end if;
 update public.weekend_shopping_plans
 set receiver_name=btrim(p_receiver_name),contact_number=btrim(p_contact_number),delivery_zone=p_delivery_zone,
 pickup_station_id=p_pickup_station_id where id=v_plan;
 update public.weekend_shopping_cycles
 set delivery_fee_kes=v_quoted_delivery,service_fee_kes=v_quoted_fee,quote_confirmed_at=now(),quote_version='marketplace-v1'
 where id=v_cycle.id;
 perform private.weekend_refresh_price(v_cycle.id);
 return v_plan;
end $function$
;

-- Preserve the launch lock: new functions are executable ONLY where the old staging functions were enabled.
do $$
declare enabled boolean:=has_function_privilege('authenticated','public.customer_submit_weekend_payment(uuid,numeric,text)','EXECUTE'); f regprocedure;
begin
 foreach f in array array[
  'public.customer_refresh_weekend_price(uuid)'::regprocedure,
  'public.admin_refresh_weekend_price(uuid)'::regprocedure,
  'public.customer_submit_weekend_payment_v2(uuid,numeric,text,uuid)'::regprocedure,
  'public.admin_mark_weekend_release_ready_v2(uuid,uuid)'::regprocedure,
  'public.customer_release_weekend_order_v2(uuid,uuid)'::regprocedure,
  'public.customer_dispose_weekend_surplus(uuid,uuid)'::regprocedure,
  'public.customer_weekend_surplus_status()'::regprocedure,
  'public.admin_review_weekend_refund_v2(uuid,text,text,text,numeric,boolean)'::regprocedure
 ] loop
  execute format('revoke all on function %s from public,anon,authenticated',f);
  if enabled then execute format('grant execute on function %s to authenticated',f);end if;
 end loop;
 -- Legacy functions that could bypass the new quote, surplus, or refund safeguards.
 revoke execute on function public.customer_create_weekend_shopping(jsonb,date,text,text,text,text,text), public.customer_submit_weekend_payment(uuid,numeric,text), public.admin_mark_weekend_release_ready(uuid), public.customer_release_weekend_order(uuid), public.admin_review_weekend_refund(uuid,text,text,text) from public,anon,authenticated;
end $$;
-- Direct writes must never circumvent approved RPCs, including in staging.
revoke insert,update,delete on public.weekend_shopping_plans,public.weekend_shopping_cycles,public.weekend_shopping_items,public.weekend_shopping_payments,public.weekend_shopping_refunds from public,anon,authenticated;
