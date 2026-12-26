-- Aftersales safety: preserve every existing case, receipt, ledger entry and charge.
create unique index if not exists marketplace_aftersales_one_open_case_per_item on public.marketplace_aftersales_cases(order_id,order_item_id) where order_item_id is not null and status in ('submitted','in_review','contacted');
create unique index if not exists marketplace_aftersales_one_legacy_open_case_per_order on public.marketplace_aftersales_cases(order_id) where order_item_id is null and status in ('submitted','in_review','contacted');
drop index if exists public.marketplace_aftersales_one_open_case_per_order;

create function private.aftersales_item_has_remedy(p_item uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.marketplace_aftersales_cases c where c.order_item_id=p_item and
  (exists(select 1 from public.aftersales_refund_reviews r where r.case_id=c.id and r.status='paid')
   or exists(select 1 from public.aftersales_exchange_shipments x where x.case_id=c.id and x.status='delivered')))
$$;
create function private.aftersales_case_open(p_case uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.marketplace_aftersales_cases c where c.id=p_case and c.status not in ('resolved','rejected','cancelled'))
$$;
CREATE OR REPLACE FUNCTION private.route_new_aftersales_to_seller()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_seller uuid; v_seller_count integer; v_order_reference text;
begin
  -- Exact-item v2 filing owns routing and notification; legacy trigger must not insert the same row.
  if new.order_item_id is not null then return new;end if;
  select count(distinct so.seller_id),min(so.seller_id::text)::uuid
    into v_seller_count,v_seller
    from public.marketplace_seller_orders so where so.order_id=new.order_id;
  if v_seller_count<>1 or v_seller is null then return new; end if;
  select order_reference into v_order_reference from public.marketplace_orders where id=new.order_id;
  insert into public.marketplace_aftersales_negotiations(case_id,seller_id,stage,admin_comment)
    values(new.id,v_seller,'forwarded','Automatically sent to the seller of this order');
  insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
    values(new.id,new.customer_id,'customer','submitted_to_seller','Customer submitted an Aftersales case');
  return new;
end;$function$
;
CREATE OR REPLACE FUNCTION public.customer_submit_marketplace_aftersales_v2(p_order_id uuid, p_order_item_id uuid, p_issue_type text, p_preferred_solution text, p_details text, p_requested_refund_amount_kes numeric DEFAULT NULL::numeric, p_evidence_path text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_uid uuid:=(select auth.uid());
 v_order public.marketplace_orders%rowtype;
 v_item public.marketplace_order_items%rowtype;
 v_handover timestamptz;
 v_case uuid;
 v_reference text;
begin
 if v_uid is null then raise exception 'Login required';end if;
 if p_order_item_id is null then raise exception 'Choose the exact purchased product for this complaint';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_order_id::text,84231));
 perform pg_advisory_xact_lock(hashtextextended(p_order_item_id::text,0));
 select * into v_order from public.marketplace_orders where id=p_order_id and customer_id=v_uid;
 if not found then raise exception 'Your order was not found';end if;
 select * into v_item from public.marketplace_order_items where id=p_order_item_id and order_id=p_order_id for share;
 if not found or v_item.seller_id is null then raise exception 'Select a valid purchased item with an assigned seller';end if;
 if v_order.order_status<>'delivered' then raise exception 'Aftersales starts after item handover or delivery';end if;
 select max(handed_over_at) into v_handover from public.pickup_station_parcels
 where order_id=p_order_id and handed_over_at is not null;
 v_handover:=coalesce(v_handover,v_order.delivered_at);
 if v_handover is null then raise exception 'Handover timestamp unavailable. Contact LEOGO Customer Care';end if;
 if clock_timestamp()>v_handover+interval '7 days'
   and not exists(select 1 from public.aftersales_deadline_extensions e
     where e.order_id=p_order_id and e.valid_until>=clock_timestamp()) then
   raise exception 'The seven-day aftersales period has expired. Contact LEOGO Customer Care for reactivation';
 end if;
 if length(btrim(coalesce(p_issue_type,'')))<2 or length(p_issue_type)>120 then
   raise exception 'Choose a valid issue type';end if;
 if length(btrim(coalesce(p_preferred_solution,'')))<2 or length(p_preferred_solution)>120 then
   raise exception 'Choose the preferred solution';end if;
 if length(btrim(coalesce(p_details,'')))<5 or length(p_details)>3000 then
   raise exception 'Explain the problem in 5-3000 characters';end if;
 if p_preferred_solution='refund_review' then
   if p_requested_refund_amount_kes is null or p_requested_refund_amount_kes<=0
     or p_requested_refund_amount_kes>v_item.line_total_kes then
     raise exception 'Refund must be within the purchased product value, excluding shipping';end if;
 elsif p_requested_refund_amount_kes is not null then
   raise exception 'Refund amount applies only to a refund request';end if;
 if exists(select 1 from public.marketplace_aftersales_cases c
  where c.order_id=p_order_id and c.customer_id=v_uid and (c.order_item_id=p_order_item_id or c.order_item_id is null)
   and c.status not in ('resolved','rejected','cancelled')) then
   raise exception 'This purchased item already has an active aftersales case';end if;
 if private.aftersales_item_has_remedy(p_order_item_id) then raise exception 'This purchased item already received a completed refund or exchange. Contact LEOGO Customer Care for review';end if;
 if p_evidence_path is not null and btrim(p_evidence_path)<>''
   and (p_evidence_path not like v_uid::text||'/'||p_order_id::text||'/%' or length(p_evidence_path)>500 or not exists(
     select 1 from storage.objects o where o.bucket_id='marketplace-aftersales-evidence' and o.name=p_evidence_path)) then
    raise exception 'Photo proof must belong to the signed-in customer';end if;
 v_reference:='AFS-'||to_char(now(),'YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
 insert into public.marketplace_aftersales_cases
 (case_reference,order_id,order_item_id,customer_id,issue_type,preferred_solution,details,
  evidence_path,requested_refund_amount_kes)
 values (v_reference,p_order_id,p_order_item_id,v_uid,btrim(p_issue_type),
 btrim(p_preferred_solution),btrim(p_details),nullif(btrim(coalesce(p_evidence_path,'')),''),p_requested_refund_amount_kes)
 returning id into v_case;
 insert into public.marketplace_aftersales_negotiations(case_id,seller_id,stage,admin_comment)
 values(v_case,v_item.seller_id,'forwarded','Automatically assigned to the seller of purchased order item');
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(v_case,v_uid,'customer','submitted_to_seller',
  left('Item: '||coalesce(v_item.product_name,'Purchased item')||'; issue: '||btrim(p_issue_type),2000));
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata)
 values(v_uid,'aftersales','Your complaint was sent to the seller',
  'Case '||v_reference||' for '||coalesce(v_item.product_name,'your item')||' was sent directly to the responsible seller.',
  'marketplace_aftersales_case',v_case,'aftersales_submitted_to_seller','aftersales',
  jsonb_build_object('case_reference',v_reference,'order_id',p_order_id,'order_item_id',p_order_item_id));
 perform private.notify_partner(v_item.seller_id,'seller','aftersales_case_received',
  'New product aftersales complaint',
  'Case '||v_reference||' · Order '||v_order.order_reference||' · Product '||coalesce(v_item.product_name,'Purchased item')||
  '. Open Seller Aftersales to review customer evidence and respond.',
  'marketplace_aftersales_case',v_case,'aftersales',
  jsonb_build_object('case_reference',v_reference,'order_id',p_order_id,'order_item_id',p_order_item_id));
 return jsonb_build_object('ok',true,'case_id',v_case,'case_reference',v_reference,
  'order_item_id',p_order_item_id,'seller_id',v_item.seller_id,'status','forwarded');
end;$function$
;

-- The legacy order-level call may only infer an unambiguous purchased item.
create or replace function public.customer_submit_marketplace_aftersales(p_order_id uuid,p_issue_type text,p_preferred_solution text,p_details text,p_evidence_path text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_item uuid;v_value numeric;v_count integer;
begin
 select count(*),(array_agg(i.id))[1],sum(i.line_total_kes) into v_count,v_item,v_value from public.marketplace_order_items i join public.marketplace_orders o on o.id=i.order_id where o.id=p_order_id and o.customer_id=auth.uid();
 if v_count<>1 then raise exception 'Choose the exact purchased product on the updated Aftersales form';end if;
 return public.customer_submit_marketplace_aftersales_v2(p_order_id,v_item,p_issue_type,p_preferred_solution,p_details,case when p_preferred_solution='refund_review' then v_value end,p_evidence_path);
end $$;
CREATE OR REPLACE FUNCTION public.customer_list_aftersales_order_items(p_order_id uuid)
 RETURNS TABLE(item_id uuid, product_name text, seller_id uuid, item_total numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select i.id,i.product_name,i.seller_id,i.line_total_kes from public.marketplace_order_items i
 join public.marketplace_orders o on o.id=i.order_id
 where i.order_id=p_order_id and o.customer_id=auth.uid() and o.order_status='delivered'
   and not private.aftersales_item_has_remedy(i.id)
   and not exists(select 1 from public.marketplace_aftersales_cases c where c.order_id=o.id and (c.order_item_id=i.id or c.order_item_id is null) and c.status in ('submitted','in_review','contacted'))
 order by i.created_at
$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_forward_to_seller(p_case_id uuid, p_seller_id uuid, p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_case public.marketplace_aftersales_cases%rowtype;v_seller uuid;
begin
 if not private.is_leogo_admin('orders.manage') then raise exception 'Aftersales management permission required';end if;
 if char_length(coalesce(p_comment,''))>2000 then raise exception 'Comment too long';end if;
 select * into v_case from public.marketplace_aftersales_cases where id=p_case_id for update;
 if not found then raise exception 'Case not found';end if;
 if v_case.status in ('resolved','rejected','cancelled') then raise exception 'Case already closed';end if;
 if exists(select 1 from public.marketplace_aftersales_negotiations n where n.case_id=p_case_id and n.stage='customer_accepted') or exists(select 1 from public.pickup_station_return_parcels r where r.aftersales_case_id=p_case_id) or exists(select 1 from public.aftersales_refund_reviews r where r.case_id=p_case_id) or exists(select 1 from public.aftersales_exchange_shipments x where x.case_id=p_case_id) then raise exception 'An accepted or physical resolution cannot be reset by forwarding; review the existing process';end if;
 select i.seller_id into v_seller from public.marketplace_order_items i
 where i.id=v_case.order_item_id and i.order_id=v_case.order_id;
 if v_seller is null then raise exception 'Aftersales case has no verified order item seller; Admin must resolve item linkage first';end if;
 if p_seller_id is distinct from v_seller then raise exception 'Responsible seller must match the purchased item seller';end if;
 insert into public.marketplace_aftersales_negotiations(case_id,seller_id,stage,admin_comment)
 values(p_case_id,v_seller,'forwarded',nullif(btrim(p_comment),''))
 on conflict(case_id) do update set seller_id=excluded.seller_id,stage='forwarded',seller_solution=null,seller_comment=null,
 customer_comment=null,admin_comment=excluded.admin_comment,updated_at=now(),forwarded_at=now();
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(p_case_id,auth.uid(),'admin','forwarded',nullif(btrim(p_comment),''));
 return jsonb_build_object('ok',true,'case_id',p_case_id,'stage','forwarded');
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_seller_respond(p_case_id uuid, p_action text, p_solution text DEFAULT NULL::text, p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.marketplace_aftersales_negotiations%rowtype;
begin
 if not private.aftersales_case_open(p_case_id) then raise exception 'Aftersales case is closed or unavailable';end if;
 select * into v from public.marketplace_aftersales_negotiations where case_id=p_case_id and seller_id=auth.uid() for update;
 if not found then raise exception 'Case not assigned to this seller'; end if;
 if v.stage not in ('forwarded','seller_review','customer_rejected') then raise exception 'Case cannot be updated at this stage'; end if;
 if p_action not in ('review','propose','reject') then raise exception 'Unsupported seller action'; end if;
 if char_length(coalesce(p_comment,''))>2000 or char_length(coalesce(p_solution,''))>2000 then raise exception 'Comment too long'; end if;
 if p_action='propose' and char_length(btrim(coalesce(p_solution,'')))<5 then raise exception 'Describe the proposed solution'; end if;
 if p_action='reject' and char_length(btrim(coalesce(p_comment,'')))<5 then raise exception 'Provide a reason for rejection'; end if;
 update public.marketplace_aftersales_negotiations set
 stage=case p_action when 'review' then 'seller_review' when 'propose' then 'seller_proposed' else 'seller_rejected' end,
 seller_solution=case when p_action='propose' then btrim(p_solution) else seller_solution end,
 seller_comment=nullif(btrim(p_comment),''),
 proposed_at=case when p_action='propose' then now() else proposed_at end,
 response_due_at=case when p_action='propose' then now()+interval '3 days' else response_due_at end,
 updated_at=now() where case_id=p_case_id;
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(p_case_id,auth.uid(),'seller',p_action,coalesce(nullif(btrim(p_solution),''),nullif(btrim(p_comment),'')));

 if p_action in ('propose','reject') then
  insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view)
  select c.customer_id,'aftersales',
  case when p_action='propose' then 'Seller proposed an aftersales solution' else 'Seller rejected aftersales claim' end,
  'Case '||c.case_reference||': '||
  case when p_action='propose' then 'Review your seller solution within 3 days. '
       else 'Review the reason and request LEOGO intervention if needed. ' end||
  left(coalesce(nullif(btrim(p_solution),''),nullif(btrim(p_comment),''),''),500),
  'marketplace_aftersales_case',c.id,'aftersales_seller_'||p_action,'aftersales'
  from public.marketplace_aftersales_cases c where c.id=p_case_id;
 end if;
 return jsonb_build_object('ok',true,'case_id',p_case_id);
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_customer_respond(p_case_id uuid, p_action text, p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.marketplace_aftersales_negotiations%rowtype;
begin
 if not private.aftersales_case_open(p_case_id) then raise exception 'Aftersales case is closed or unavailable';end if;
 select n.* into v from public.marketplace_aftersales_negotiations n
 join public.marketplace_aftersales_cases c on c.id=n.case_id
 where n.case_id=p_case_id and c.customer_id=auth.uid() for update of n;
 if not found then raise exception 'Case not found for customer'; end if;
 if v.stage='seller_proposed' and p_action in ('accept','reject','intervene') and (v.response_due_at is null or clock_timestamp()>v.response_due_at) then
    raise exception 'Three-day response period expired. Contact LEOGO Customer Care for assistance';
 end if;
 if p_action='accept' and v.stage<>'seller_proposed' then raise exception 'No seller solution awaiting acceptance'; end if;
 if p_action='reject' and v.stage<>'seller_proposed' then raise exception 'No seller solution awaiting rejection'; end if;
 if p_action='intervene' and v.stage not in ('seller_proposed','seller_rejected','customer_rejected') then raise exception 'Intervention is not available at this stage'; end if;
 if p_action not in ('accept','reject','intervene') then raise exception 'Unsupported customer action'; end if;
 if char_length(coalesce(p_comment,''))>2000 then raise exception 'Comment too long'; end if;
 update public.marketplace_aftersales_negotiations set
 stage=case p_action when 'accept' then 'customer_accepted' when 'reject' then 'customer_rejected' else 'intervention_requested' end,
 customer_comment=nullif(btrim(p_comment),''),updated_at=now() where case_id=p_case_id;
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(p_case_id,auth.uid(),'customer',p_action,nullif(btrim(p_comment),''));
 return jsonb_build_object('ok',true,'case_id',p_case_id);
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_seller_propose_v2(p_case_id uuid, p_solution_kind text, p_solution text, p_comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_result jsonb;
 v_order_id uuid;
 v_item_id uuid;
 v_seller_id uuid;
 v_item_count integer;
 v_amount numeric;
begin
 if p_solution_kind not in ('return_refund','return_exchange','replacement','other') then
  raise exception 'Select return/refund, return/exchange, replacement or other solution';
 end if;
 if p_solution_kind='return_refund' then
  select c.order_id,c.order_item_id,n.seller_id
   into v_order_id,v_item_id,v_seller_id
  from public.marketplace_aftersales_cases c
  join public.marketplace_aftersales_negotiations n on n.case_id=c.id
  where c.id=p_case_id and n.seller_id=(select auth.uid())
  for update of c;
  if not found then raise exception 'Aftersales case unavailable for this seller'; end if;
  if v_item_id is null then
   select count(*),(array_agg(i.id))[1] into v_item_count,v_item_id
   from public.marketplace_order_items i
   where i.order_id=v_order_id and i.seller_id=v_seller_id;
   if v_item_count<>1 then
    raise exception 'This older Aftersales case cannot identify one purchased product from the order. Contact LEOGO Customer Care to verify the affected item.';
   end if;
   update public.marketplace_aftersales_cases
    set order_item_id=v_item_id
    where id=p_case_id and order_item_id is null;
  end if;
  select i.line_total_kes into v_amount
  from public.marketplace_order_items i
  where i.id=v_item_id and i.order_id=v_order_id and i.seller_id=v_seller_id;
  if not found then raise exception 'The linked product is not part of this seller order'; end if;
 end if;
 select public.aftersales_seller_respond(p_case_id,'propose',p_solution,p_comment) into v_result;
 update public.marketplace_aftersales_negotiations set solution_kind=p_solution_kind
 where case_id=p_case_id and seller_id=(select auth.uid());
 if p_solution_kind='return_refund' then
  update public.marketplace_aftersales_cases
   set requested_refund_amount_kes=least(coalesce(requested_refund_amount_kes,v_amount),v_amount)
   where id=p_case_id and order_item_id=v_item_id;
 end if;
 return v_result;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.customer_choose_aftersales_return_station(p_case_id uuid, p_station_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_item uuid;
begin
 if not private.aftersales_case_open(p_case_id) then raise exception 'Aftersales case is closed';end if;
 select c.id into v_item from public.marketplace_aftersales_cases c
 join public.marketplace_aftersales_negotiations n on n.case_id=c.id
 where c.id=p_case_id and c.customer_id=auth.uid() and n.stage='customer_accepted'
 and n.solution_kind in ('return_refund','return_exchange');
 if not found then raise exception 'Return pickup is available only after accepting an approved return solution'; end if;
 if not exists(select 1 from public.pickup_stations where id=p_station_id and is_active=true) then
  raise exception 'Choose an active LEOGO Pickup Station'; end if;
 perform 1 from public.marketplace_aftersales_cases where id=p_case_id for update;
 if exists(select 1 from public.pickup_station_return_parcels where aftersales_case_id=p_case_id and pickup_station_id<>p_station_id) then raise exception 'Return station is locked after booking; contact LEOGO for a reviewed correction';end if;
 update public.marketplace_aftersales_cases set return_pickup_station_id=p_station_id where id=p_case_id;
 return jsonb_build_object('ok',true,'pickup_station_id',p_station_id);
end;$function$
;
CREATE OR REPLACE FUNCTION public.customer_book_aftersales_return(p_case_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_case public.marketplace_aftersales_cases%rowtype; v_order public.marketplace_orders%rowtype; v_item text; v_return uuid;
begin
 select c.* into v_case from public.marketplace_aftersales_cases c
 join public.marketplace_aftersales_negotiations n on n.case_id=c.id
 where c.id=p_case_id and c.customer_id=auth.uid() and n.stage='customer_accepted'
   and n.solution_kind in ('return_refund','return_exchange') and c.status not in ('resolved','rejected','cancelled') for update of c;
 if not found then raise exception 'The seller return solution must first be accepted'; end if;
 if v_case.return_pickup_station_id is null then raise exception 'Choose a Pickup Station first'; end if;
 if not exists(select 1 from public.pickup_stations where id=v_case.return_pickup_station_id and is_active) then raise exception 'Selected Pickup Station is unavailable'; end if;
 select * into v_order from public.marketplace_orders where id=v_case.order_id;
 select product_name into v_item from public.marketplace_order_items where id=v_case.order_item_id;
 insert into public.pickup_station_return_parcels
 (return_reference,pickup_station_id,original_order_id,original_order_reference,customer_name,customer_phone,item_description,return_reason,status,booked_by,aftersales_case_id)
 values ('AFR-'||substr(replace(p_case_id::text,'-',''),1,12),v_case.return_pickup_station_id,v_order.id,v_order.order_reference,
 v_order.receiver_name,v_order.contact_number,coalesce(v_item,'Aftersales item'),v_case.issue_type,'awaiting_dispatch',auth.uid(),p_case_id)
 on conflict do nothing returning id into v_return;
 if v_return is null then select id into v_return from public.pickup_station_return_parcels where aftersales_case_id=p_case_id; end if;
 return jsonb_build_object('ok',true,'return_id',v_return,'return_reference','AFR-'||substr(replace(p_case_id::text,'-',''),1,12));
end;$function$
;
CREATE OR REPLACE FUNCTION public.customer_set_aftersales_exchange_delivery_preference(p_case_id uuid, p_method text, p_station_id uuid, p_door_address text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_customer uuid;
begin
 select c.customer_id into v_customer from public.marketplace_aftersales_cases c
 join public.marketplace_aftersales_negotiations n on n.case_id=c.id
 where c.id=p_case_id and c.customer_id=auth.uid() and n.stage='customer_accepted' and n.solution_kind in ('return_exchange','replacement') and c.status not in ('resolved','rejected','cancelled');
 if v_customer is null then raise exception 'This exchange is not ready for customer delivery selection';end if;
 if exists(select 1 from public.aftersales_exchange_shipments s where s.case_id=p_case_id and
 (s.status<>'awaiting_pack' or s.packed_at is not null or s.rider_id is not null))
 then raise exception 'Delivery choice is locked: item already ready or dispatched';end if;
 if p_method not in ('pickup_station','door') then raise exception 'Choose Pickup Station or door delivery';end if;
 if p_method='pickup_station' and not exists(select 1 from public.pickup_stations where id=p_station_id and is_active)
 then raise exception 'Choose a registered Pickup Station';end if;
 if p_method='door' and length(btrim(coalesce(p_door_address,'')))<10 then raise exception 'Provide full delivery address and landmark';end if;
 insert into public.aftersales_exchange_delivery_preferences(case_id,customer_id,delivery_method,station_id,door_address)
 values(p_case_id,auth.uid(),p_method,case when p_method='pickup_station' then p_station_id end,
 case when p_method='door' then btrim(p_door_address) end)
 on conflict(case_id) do update set delivery_method=excluded.delivery_method,station_id=excluded.station_id,
 door_address=excluded.door_address,updated_at=now();
 return jsonb_build_object('ok',true,'delivery_method',p_method);
end;$function$
;
CREATE OR REPLACE FUNCTION public.admin_update_pickup_return_status(p_return_id uuid, p_status text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_row public.pickup_station_return_parcels%rowtype; v_partner uuid;
begin
  if not (private.is_leogo_admin('delivery.manage') or private.is_leogo_admin('orders.write')) then raise exception 'Admin access required'; end if;
  if p_status not in ('received_at_station','awaiting_dispatch','dispatched','completed','cancelled') then raise exception 'Invalid return status'; end if;
  select * into v_row from public.pickup_station_return_parcels where id=p_return_id for update;
  if not found then raise exception 'Return parcel not found'; end if;
  if v_row.aftersales_case_id is not null then
    if p_status=v_row.status then return jsonb_build_object('ok',true,'status',v_row.status,'already_set',true);end if;
    if p_status<>'cancelled' or v_row.status<>'awaiting_dispatch' or exists(select 1 from public.aftersales_return_transport_events where return_parcel_id=v_row.id)
       or exists(select 1 from public.aftersales_return_waybills where return_id=v_row.id) or length(btrim(coalesce(p_notes,'')))<5 then
      raise exception 'Use Aftersales Return Operations for verified physical receipt, waybill, dispatch and seller inspection; do not overwrite custody status';
    end if;
  end if;

  update public.pickup_station_return_parcels
  set status=p_status,admin_notes=nullif(btrim(coalesce(p_notes,'')),''),
      dispatched_at=case when p_status='dispatched' then coalesce(dispatched_at,now()) else dispatched_at end,
      updated_at=now()
  where id=p_return_id;

  if p_status='dispatched' then
    insert into public.pickup_station_parcel_events(
      pickup_station_id,return_parcel_id,order_id,event_type,parcel_reference,actor_user_id,notes
    ) values (
      v_row.pickup_station_id,v_row.id,v_row.original_order_id,'return_dispatched',v_row.return_reference,(select auth.uid()),
      coalesce(nullif(btrim(coalesce(p_notes,'')),''),'Return parcel dispatched from Pickup Station.')
    );
  end if;

  select user_id into v_partner from public.pickup_station_partner_accounts
  where pickup_station_id=v_row.pickup_station_id and status='active';
  if v_partner is not null then
    perform private.notify_partner(
      v_partner,'pickup_station','return_status_'||p_status,'Return parcel updated',
      v_row.return_reference||' is now '||replace(p_status,'_',' ')||'.',
      'pickup_station_return',v_row.id,'pickup-returns',
      jsonb_build_object('return_reference',v_row.return_reference,'status',p_status)
    );
  end if;

  perform private.write_admin_audit('pickup.return.status_updated','pickup_station_return',v_row.id::text,to_jsonb(v_row),
    jsonb_build_object('status',p_status),jsonb_build_object('notes',p_notes));
  return jsonb_build_object('ok',true,'status',p_status);
end
$function$
;

create function private.aftersales_require_waybill(p_return_id uuid) returns public.aftersales_return_waybills language plpgsql stable security definer set search_path='' as $$
declare w public.aftersales_return_waybills%rowtype;
begin
 select * into w from public.aftersales_return_waybills where return_id=p_return_id;
 if not found or w.assignee_id is null or w.assignee_type not in ('rider','courier') or w.route_destination not in ('seller','sorting_center') or w.waybill_path is null
 or not exists(select 1 from storage.objects so where so.bucket_id='aftersales-return-waybills' and so.name=w.waybill_path and split_part(so.name,'/',1)=p_return_id::text)
 then raise exception 'Assign the courier, record the route and upload the actual waybill before dispatch';end if;
 return w;
end $$;
create function private.aftersales_require_station_receipt(p_return_id uuid) returns void language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.pickup_station_return_parcels r join public.pickup_station_parcel_events e on e.return_parcel_id=r.id and e.pickup_station_id=r.pickup_station_id where r.id=p_return_id and e.event_type='received') then raise exception 'Pickup Station must record physical receipt before handing over the return';end if;
end $$;
create function private.aftersales_require_seller_custody(p_return_id uuid) returns void language plpgsql stable security definer set search_path='' as $$
declare w public.aftersales_return_waybills%rowtype;
begin
 perform private.aftersales_require_station_receipt(p_return_id);
 w:=private.aftersales_require_waybill(p_return_id);
 if w.route_destination='seller' then
  if not exists(select 1 from public.aftersales_return_transport_events e where e.return_parcel_id=p_return_id and e.step='station_dispatched_to_seller') then raise exception 'Verified station-to-seller dispatch is required';end if;
 else
  if not exists(select 1 from public.aftersales_return_transport_events e where e.return_parcel_id=p_return_id and e.step='station_dispatched_to_sorting')
  or not exists(select 1 from public.aftersales_return_transport_events e where e.return_parcel_id=p_return_id and e.step='sorting_received')
  or not exists(select 1 from public.aftersales_return_transport_events e where e.return_parcel_id=p_return_id and e.step='sorting_dispatched_to_seller') then raise exception 'Return is still in transit or at LEOGO Sorting Center; complete verified sorting and seller dispatch first';end if;
 end if;
 if w.assignee_type='rider' and not exists(select 1 from public.aftersales_rider_receipts r where r.return_id=p_return_id and r.rider_id=w.assignee_id) then raise exception 'Assigned Rider must confirm physical receipt of the returned parcel';end if;
end $$;
CREATE OR REPLACE FUNCTION public.admin_aftersales_route_return(p_return_id uuid, p_step text, p_notes text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.pickup_station_return_parcels%rowtype;v_last text;w public.aftersales_return_waybills%rowtype;
begin
 if not private.is_leogo_admin('delivery.manage') then raise exception 'Delivery management permission required';end if;
 if length(btrim(coalesce(p_notes,'')))<5 or length(p_notes)>1000 then raise exception 'Provide physical handover notes (5-1000 characters)';end if;
 if p_step not in ('station_dispatched_to_sorting','sorting_received','sorting_dispatched_to_seller','station_dispatched_to_seller') then
   raise exception 'Unsupported physical parcel movement';end if;
 select * into v from public.pickup_station_return_parcels where id=p_return_id and aftersales_case_id is not null for update;
 if not found then raise exception 'Aftersales return not found';end if;
 if not private.aftersales_case_open(v.aftersales_case_id) then raise exception 'Case is closed';end if;
 select step into v_last from public.aftersales_return_transport_events where return_parcel_id=p_return_id order by case step when 'sorting_dispatched_to_seller' then 3 when 'sorting_received' then 2 else 1 end desc limit 1;
 if p_step in ('station_dispatched_to_sorting','station_dispatched_to_seller') then
   if v.status<>'received_at_station' or v_last is not null then
     raise exception 'Pickup Station must physically receive the return before first dispatch';end if;
   perform private.aftersales_require_station_receipt(v.id);
   w:=private.aftersales_require_waybill(v.id);
   if (p_step='station_dispatched_to_sorting') is distinct from (w.route_destination='sorting_center') then raise exception 'Physical dispatch route must match the registered waybill';end if;
   update public.pickup_station_return_parcels set status='dispatched',dispatched_at=coalesce(dispatched_at,now()),admin_notes=btrim(p_notes),updated_at=now() where id=v.id;
   perform private.write_admin_audit('aftersales.verified_return_dispatch','pickup_station_return',v.id::text,to_jsonb(v),jsonb_build_object('status','dispatched','step',p_step));
 elsif p_step='sorting_received' then
   w:=private.aftersales_require_waybill(v.id);
   if w.assignee_type='rider' and not exists(select 1 from public.aftersales_rider_receipts r where r.return_id=v.id and r.rider_id=w.assignee_id) then raise exception 'Assigned Rider must confirm receipt before sorting';end if;
   if v_last is distinct from 'station_dispatched_to_sorting' or v.status<>'dispatched' then
     raise exception 'Return must be dispatched to the sorting center first';end if;
 elsif p_step='sorting_dispatched_to_seller' then
   if v_last is distinct from 'sorting_received' or v.status<>'dispatched' then
     raise exception 'Sorting Center must first confirm physical receipt';end if;
 end if;
 insert into public.aftersales_return_transport_events(return_parcel_id,aftersales_case_id,step,notes,actor_id)
 values(v.id,v.aftersales_case_id,p_step,btrim(p_notes),(select auth.uid()));
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(v.aftersales_case_id,(select auth.uid()),'admin','return_'||p_step,left(p_notes,1000));
 return jsonb_build_object('ok',true,'case_id',v.aftersales_case_id,'return_reference',v.return_reference,'route_step',p_step);
end;$function$
;
CREATE OR REPLACE FUNCTION public.pickup_partner_confirm_return_handover(p_return_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.pickup_station_return_parcels%rowtype;w public.aftersales_return_waybills%rowtype;v_step text;
begin
 select * into v from public.pickup_station_return_parcels where id=p_return_id and pickup_station_id=private.pickup_partner_station_id() and aftersales_case_id is not null for update;
 if not found or v.status<>'received_at_station' then raise exception 'Return must be received and not already dispatched';end if;
 if not private.aftersales_case_open(v.aftersales_case_id) then raise exception 'Case is closed';end if;
 perform private.aftersales_require_station_receipt(v.id);
 w:=private.aftersales_require_waybill(v.id);
 v_step:=case when w.route_destination='sorting_center' then 'station_dispatched_to_sorting' else 'station_dispatched_to_seller' end;
 if exists(select 1 from public.aftersales_return_transport_events where return_parcel_id=p_return_id) then raise exception 'Return routing already recorded; refresh';end if;
 update public.pickup_station_return_parcels set status='dispatched',dispatched_at=now(),updated_at=now() where id=p_return_id;
 insert into public.aftersales_return_transport_events(return_parcel_id,aftersales_case_id,step,notes,actor_id)
 values(v.id,v.aftersales_case_id,v_step,'Physical handover to assigned '||w.courier_name||' with waybill proof',auth.uid());
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(v.aftersales_case_id,auth.uid(),'pickup_station','return_handed_to_courier','Return dispatched to '||w.route_destination||' by '||w.courier_name);
 return jsonb_build_object('ok',true,'status','dispatched','return_reference',v.return_reference);
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_seller_receive_return(p_case_id uuid, p_condition text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_seller uuid:=(select auth.uid());v_return public.pickup_station_return_parcels%rowtype;
begin
 if not private.aftersales_case_open(p_case_id) then raise exception 'Case is closed';end if;
 if length(btrim(coalesce(p_condition,'')))<5 or length(p_condition)>2000 then raise exception 'Describe parcel condition (5-2000 characters)';end if;
 if not exists(select 1 from public.marketplace_aftersales_negotiations n
   where n.case_id=p_case_id and n.seller_id=v_seller and n.stage='customer_accepted'
   and n.solution_kind in ('return_refund','return_exchange')) then
   raise exception 'This accepted return does not belong to your seller account';end if;
 select * into v_return from public.pickup_station_return_parcels
 where aftersales_case_id=p_case_id and status in ('dispatched','completed') for update;
 if not found then raise exception 'Return must first be dispatched from pickup station by LEOGO';end if;
 perform private.aftersales_require_seller_custody(v_return.id);
 insert into public.aftersales_seller_inspections(case_id,seller_id,received_at,received_condition)
 values(p_case_id,v_seller,now(),btrim(p_condition))
 on conflict(case_id) do nothing;
 if not found then raise exception 'Seller has already recorded receipt';end if;
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(p_case_id,v_seller,'seller','return_received_for_inspection',left(btrim(p_condition),2000));
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view)
 select c.customer_id,'aftersales','Seller received return for inspection',
 'The seller has received your returned item for case '||c.case_reference||'. Inspection is pending.',
 'marketplace_aftersales_case',c.id,'aftersales_seller_received_return','aftersales'
 from public.marketplace_aftersales_cases c where c.id=p_case_id;
 return jsonb_build_object('ok',true,'case_id',p_case_id,'status','received_for_inspection');
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_seller_record_inspection(p_case_id uuid, p_finding text, p_recommendation text, p_notes text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_seller uuid:=(select auth.uid());
begin
 if not private.aftersales_case_open(p_case_id) then raise exception 'Case is closed';end if;
 if not exists(select 1 from public.pickup_station_return_parcels where aftersales_case_id=p_case_id and status='completed') then raise exception 'Complete verified seller receipt first';end if;
 if p_finding not in ('seller_liability','customer_damage','undetermined') or
 p_recommendation not in ('refund','exchange','replacement','reject') then
   raise exception 'Choose valid inspection result and recommendation';end if;
 if length(btrim(coalesce(p_notes,'')))<10 or length(p_notes)>2000 then
   raise exception 'Provide inspection reasons (10-2000 characters)';end if;
 update public.aftersales_seller_inspections set inspected_at=now(),finding=p_finding,
   recommendation=p_recommendation,inspection_notes=btrim(p_notes),updated_at=now(),
   ready_return_at=null
 where case_id=p_case_id and seller_id=v_seller and received_at is not null and inspected_at is null;
 if not found then raise exception 'You must first receive and inspect this assigned return (or inspection is already recorded)';end if;
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(p_case_id,v_seller,'seller','return_inspected_'||p_recommendation,
 left(p_finding||': '||btrim(p_notes),2000));
 if p_recommendation='reject' then
  update public.marketplace_aftersales_negotiations set stage='seller_rejected',
  seller_comment=btrim(p_notes),updated_at=now() where case_id=p_case_id and seller_id=v_seller;
 end if;
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view)
 select c.customer_id,'aftersales',
 case when p_recommendation='reject' then 'Seller declined after inspection' else 'Seller inspection completed' end,
 'Aftersales '||c.case_reference||' inspection: '||replace(p_recommendation,'_',' ')||'. Reason: '||left(btrim(p_notes),800)||
 case when p_recommendation='reject' then ' You may request LEOGO intervention.' else ' LEOGO will review the recommendation.' end,
 'marketplace_aftersales_case',c.id,'aftersales_seller_inspection_'||p_recommendation,'aftersales'
 from public.marketplace_aftersales_cases c where c.id=p_case_id;
 return jsonb_build_object('ok',true,'case_id',p_case_id,'recommendation',p_recommendation,
  'requires_admin_review',true,'refund_automatically_issued',false);
end;$function$
;
CREATE OR REPLACE FUNCTION public.pickup_partner_receive_aftersales_return(p_return_id uuid, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_station uuid:=private.pickup_partner_station_id(); v_return public.pickup_station_return_parcels%rowtype;
begin
 if v_station is null then raise exception 'Active Pickup Station assignment required'; end if;
 if length(btrim(coalesce(p_note,'')))<5 or length(p_note)>1000 then raise exception 'Describe physical parcel condition (5-1000 characters)'; end if;
 select * into v_return from public.pickup_station_return_parcels
 where id=p_return_id and pickup_station_id=v_station and aftersales_case_id is not null for update;
 if not found then raise exception 'Return not assigned to this Pickup Station'; end if;
 if not private.aftersales_case_open(v_return.aftersales_case_id) then raise exception 'Case is closed';end if;
 if v_return.status<>'awaiting_dispatch' then raise exception 'Return has already been received or processed'; end if;
 update public.pickup_station_return_parcels
   set status='received_at_station',admin_notes='Pickup Station received: '||btrim(p_note),updated_at=now()
   where id=p_return_id;
 insert into public.pickup_station_parcel_events
 (pickup_station_id,return_parcel_id,order_id,event_type,parcel_reference,actor_user_id,notes)
 values(v_station,v_return.id,v_return.original_order_id,'received',v_return.return_reference,auth.uid(),btrim(p_note));
 return jsonb_build_object('ok',true,'status','received_at_station','return_reference',v_return.return_reference);
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_exchange_seller_pack(p_case_id uuid, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.marketplace_aftersales_negotiations%rowtype;i public.aftersales_seller_inspections%rowtype;o public.marketplace_orders%rowtype;x public.aftersales_exchange_shipments%rowtype;
begin
 select * into v from public.marketplace_aftersales_negotiations where case_id=p_case_id and seller_id=auth.uid();
 if not found or v.stage<>'customer_accepted' or v.solution_kind not in ('return_exchange','replacement') or not private.aftersales_case_open(p_case_id) then raise exception 'Customer-approved exchange required';end if;
 select * into i from public.aftersales_seller_inspections where case_id=p_case_id and seller_id=auth.uid();
 if not found or i.inspected_at is null or i.finding<>'seller_liability' or i.recommendation not in ('exchange','replacement') or not exists(select 1 from public.pickup_station_return_parcels where aftersales_case_id=p_case_id and status='completed') then raise exception 'Seller exchange inspection required';end if;
 if length(btrim(coalesce(p_note,'')))<5 then raise exception 'Packing details required';end if;
 select o2.* into o from public.marketplace_orders o2 join public.marketplace_aftersales_cases c on c.order_id=o2.id where c.id=p_case_id;
 insert into public.aftersales_exchange_shipments(case_id,original_order_id,seller_id,pack_note,packed_at,status,pickup_station_id)
 values(p_case_id,o.id,auth.uid(),btrim(p_note),now(),'packed_ready',o.pickup_station_id)
 on conflict(case_id) do update set pack_note=excluded.pack_note,packed_at=excluded.packed_at,status='packed_ready',updated_at=now()
 where public.aftersales_exchange_shipments.status='awaiting_pack'
 returning * into x;
 if not found then raise exception 'Shipment already underway';end if;
 return jsonb_build_object('id',x.id,'reference',x.reference,'status',x.status);
end;$function$
;
CREATE OR REPLACE FUNCTION public.admin_aftersales_exchange_assign(p_case_id uuid, p_rider_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x public.aftersales_exchange_shipments%rowtype;
begin
 if not private.is_leogo_admin('delivery.manage') then raise exception 'Admin required';end if;
 if not exists(select 1 from public.leogo_staff where user_id=p_rider_id and staff_role='rider' and status='active') then raise exception 'Select active registered rider';end if;
 select * into x from public.aftersales_exchange_shipments where case_id=p_case_id for update;
 if not found or x.status<>'packed_ready' or not private.aftersales_case_open(p_case_id) or x.payer is null or not x.payment_verified then raise exception 'Pack exchange and verify delivery-cost responsibility/payment first';end if;
 update public.aftersales_exchange_shipments set rider_id=p_rider_id,status='assigned',assigned_at=now(),updated_at=now() where id=x.id;
 return jsonb_build_object('ok',true);
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_exchange_rider_update(p_shipment_id uuid, p_action text, p_condition text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x public.aftersales_exchange_shipments%rowtype; v_next text;
begin
 select * into x from public.aftersales_exchange_shipments where id=p_shipment_id and rider_id=auth.uid() for update;
 if not found or not exists(select 1 from public.leogo_staff where user_id=auth.uid() and staff_role='rider' and status='active') then raise exception 'Not assigned to an active rider';end if;
 if not private.aftersales_case_open(x.case_id) or not x.payment_verified then raise exception 'Exchange case closed or shipment payment not verified';end if;
 if p_action='pickup' and x.status='assigned' and p_condition in ('good','damaged','tampered','other') and length(btrim(coalesce(p_note,'')))>=5 then
 update public.aftersales_exchange_shipments set status='picked_up',picked_up_at=now(),rider_condition=p_condition,rider_condition_notes=btrim(p_note),updated_at=now() where id=x.id;
 elsif p_action='sorting' and x.status='picked_up' then
 update public.aftersales_exchange_shipments set status='sorting_received',sorting_received_at=now(),updated_at=now() where id=x.id;
 elsif p_action='transit' and x.status in ('picked_up','sorting_received') then
 update public.aftersales_exchange_shipments set status='on_the_way',on_the_way_at=now(),updated_at=now() where id=x.id;
 elsif p_action='arrive_station' and x.status='on_the_way' and x.pickup_station_id is not null then
 update public.aftersales_exchange_shipments set status='at_pickup_station',pickup_station_received_at=now(),updated_at=now() where id=x.id;
 else raise exception 'Invalid exchange delivery transition or missing parcel condition/proof';end if;
 return jsonb_build_object('ok',true);
end;$function$
;
CREATE OR REPLACE FUNCTION public.aftersales_exchange_rider_deliver(p_shipment_id uuid, p_path text, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.aftersales_exchange_shipments%rowtype;
begin
 select * into v from public.aftersales_exchange_shipments where id=p_shipment_id and rider_id=auth.uid() for update;
 if not found or v.status<>'on_the_way' or v.pickup_station_id is not null or not private.aftersales_case_open(v.case_id) or not v.payment_verified or not exists(select 1 from public.leogo_staff where user_id=auth.uid() and staff_role='rider' and status='active') then raise exception 'Only assigned direct-delivery rider can complete this exchange';end if;
 if length(btrim(coalesce(p_note,'')))<5 or not exists(select 1 from storage.objects where bucket_id='aftersales-exchange-rider-proof' and name=p_path and split_part(name,'/',1)=p_shipment_id::text)
 then raise exception 'Delivery proof photo and handover details are required';end if;
 update public.aftersales_exchange_shipments set status='delivered',delivered_at=now(),delivery_proof_note=btrim(p_note),rider_proof_path=p_path,updated_at=now() where id=p_shipment_id;
 return jsonb_build_object('ok',true);
end;$function$
;
CREATE OR REPLACE FUNCTION public.pickup_partner_exchange_handover(p_shipment_id uuid, p_customer_id_last4 text, p_proof_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x public.aftersales_exchange_shipments%rowtype;
begin
 select * into x from public.aftersales_exchange_shipments where id=p_shipment_id and pickup_station_id=private.pickup_partner_station_id() for update;
 if not found or x.status<>'ready_for_collection' or not private.aftersales_case_open(x.case_id) or not x.payment_verified then raise exception 'Exchange not ready for handover';end if;
 if p_customer_id_last4 !~ '^[0-9]{4}$' or p_proof_path is null then raise exception 'Last four ID digits and handover photo required';end if;
 if not exists(select 1 from storage.objects where bucket_id='aftersales-exchange-handover' and name=p_proof_path and split_part(name,'/',1)=p_shipment_id::text) then raise exception 'Handover photo not uploaded';end if;
 update public.aftersales_exchange_shipments set status='delivered',delivered_at=now(),recipient_id_last4=p_customer_id_last4,handover_proof_path=p_proof_path,updated_at=now() where id=x.id;
 return jsonb_build_object('ok',true,'station_commission_kes',0);
end;$function$
;

create table private.aftersales_fee_destinations(
 kind text not null check(kind in ('aftersales_return_shipping','aftersales_exchange_delivery')),
 case_id uuid not null references public.marketplace_aftersales_cases(id),
 account_id uuid not null references public.payment_accounts(id),destination jsonb not null,captured_at timestamptz not null default now(),
 primary key(kind,case_id)
);
create table private.aftersales_reconciled_references(
 reference text primary key check(reference ~ '^[A-Z0-9][A-Z0-9/-]{5,40}$'),
 kind text not null check(kind in ('aftersales_return_shipping','aftersales_exchange_delivery','aftersales_refund')),
 record_id uuid not null,case_id uuid not null references public.marketplace_aftersales_cases(id),
 amount_kes numeric(14,2) not null check(amount_kes>0),account_snapshot jsonb not null,
 verified_by uuid not null references auth.users(id),verified_at timestamptz not null default now(),unique(kind,record_id)
);
alter table private.aftersales_fee_destinations enable row level security;
alter table private.aftersales_reconciled_references enable row level security;
revoke all on private.aftersales_fee_destinations,private.aftersales_reconciled_references from public,anon,authenticated;
create function private.aftersales_capture_fee_destination(p_kind text,p_case uuid) returns void language plpgsql security definer set search_path='' as $$
declare a public.payment_accounts%rowtype;
begin
 if exists(select 1 from private.aftersales_fee_destinations where kind=p_kind and case_id=p_case) then return;end if;
 select p.* into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where x.function_code='transport_payments' and p.status='active';
 if not found then raise exception 'Configure the official LEOGO transport receiving account before issuing a customer fee';end if;
 insert into private.aftersales_fee_destinations(kind,case_id,account_id,destination) values(p_kind,p_case,a.id,private.vh_payment_destination(a)) on conflict do nothing;
end $$;
create function private.aftersales_fee_destination(p_kind text,p_case uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v jsonb;a public.payment_accounts%rowtype;
begin
 select destination||jsonb_build_object('account_id',account_id,'legacy',false) into v from private.aftersales_fee_destinations where kind=p_kind and case_id=p_case;
 if found then return v;end if;
 select p.* into a from public.payment_account_assignments x join public.payment_accounts p on p.id=x.account_id where x.function_code='transport_payments' and p.status='active';
 if not found then return null;end if;
 return private.vh_payment_destination(a)||jsonb_build_object('account_id',a.id,'legacy',true);
end $$;
create function public.customer_get_aftersales_fee_destination(p_case_id uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.marketplace_aftersales_cases where id=p_case_id and customer_id=auth.uid()) then raise exception 'Aftersales case unavailable';end if;
 if p_kind='aftersales_return_shipping' and not exists(select 1 from public.aftersales_return_shipping where case_id=p_case_id and customer_id=auth.uid()) then return null;
 elsif p_kind='aftersales_exchange_delivery' and not exists(select 1 from public.aftersales_exchange_shipments where case_id=p_case_id and payer='customer') then return null;
 elsif p_kind not in ('aftersales_return_shipping','aftersales_exchange_delivery') then raise exception 'Invalid payment kind';end if;
 return private.aftersales_fee_destination(p_kind,p_case_id);
end $$;
create function private.aftersales_fee_review_details(p_case uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_dest jsonb:=private.aftersales_fee_destination(p_kind,p_case);a numeric;s text;rid uuid;
begin
 if p_kind='aftersales_return_shipping' then
  select amount_kes,payment_reference,case_id into a,s,rid from public.aftersales_return_shipping where case_id=p_case;
 elsif p_kind='aftersales_exchange_delivery' then
  select delivery_cost_kes,delivery_payment_reference,id into a,s,rid from public.aftersales_exchange_shipments where case_id=p_case and payer='customer';
 else raise exception 'Unknown aftersales fee';end if;
 if not found then raise exception 'Issue the fee first';end if;
 return jsonb_build_object('amount_kes',round(a,2),'destination',v_dest,'submitted_reference',private.vh_payment_reference(s,coalesce(v_dest->>'account_type','mpesa_till')),'requires_customer_match',true,'record_id',rid);
end $$;
create function public.admin_get_aftersales_fee_review(p_case_id uuid,p_kind text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 return private.aftersales_fee_review_details(p_case_id,p_kind);
end $$;
CREATE OR REPLACE FUNCTION private.marketplace_assert_reference_available(p_code text, p_kind text, p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r text:=private.marketplace_reference(p_code);
begin
 if r is null then raise exception 'Enter one valid official transaction reference';end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.aftersales_reconciled_references x where x.reference=r)
 or exists(select 1 from private.marketplace_reconciled_references x where x.reference=r)
 or exists(select 1 from private.payment_verification_evidence e where private.marketplace_reference_matches(e.notification_reference,r))
 or exists(select 1 from public.marketplace_orders o where ((o.id<>p_id or p_kind<>'marketplace_order') and o.payment_status='verified_paid' and private.marketplace_reference_matches(o.payment_message,r)) or ((o.id<>p_id or p_kind<>'cod_upfront') and o.cod_delivery_fee_status='verified' and private.marketplace_reference_matches(o.cod_delivery_fee_reference,r)))
 or exists(select 1 from public.wallet_deposit_requests d where d.request_status='confirmed' and private.marketplace_reference_matches(d.payment_reference,r))
 or exists(select 1 from public.wallet_loan_repayment_requests q where q.payment_status='verified' and private.marketplace_reference_matches(q.payment_reference,r))
 or exists(select 1 from public.wallet_ledger_entries l where private.marketplace_reference_matches(l.external_reference,r))
 or exists(select 1 from public.wallet_withdrawal_requests w where w.request_status='completed' and private.marketplace_reference_matches(w.settlement_reference,r))
 or exists(select 1 from public.vacant_house_viewing_requests v where v.payment_status='verified' and (private.marketplace_reference_matches(v.verified_payment_reference,r) or private.marketplace_reference_matches(v.payment_reference,r)))
 or exists(select 1 from public.rent_payment_claims q where q.status='verified' and private.marketplace_reference_matches(q.transaction_reference,r))
 or exists(select 1 from public.rent_landlord_settlements q where private.marketplace_reference_matches(q.external_payout_reference,r))
 or exists(select 1 from private.loan_funding_receipts f where f.receipt_reference=r)
 or exists(select 1 from public.seller_settlements s where private.marketplace_reference_matches(s.settlement_reference,r))
 or exists(select 1 from public.service_provider_settlements s where private.marketplace_reference_matches(s.settlement_reference,r))
 or exists(select 1 from public.transport_provider_settlements s where private.marketplace_reference_matches(s.settlement_reference,r))
 then raise exception 'This transaction reference has already been reconciled';end if;
 -- Additional existing module payments include historical confirmed rows without separate evidence.
 if r~'^[A-Z0-9]{10}$' and r~'[A-Z]' and r~'[0-9]' and (private.is_leogo_admin('orders.payment_verify') or private.is_leogo_admin('payments.manage') or private.is_leogo_admin('approvals.manage')) then
   if exists(select 1 from jsonb_array_elements(public.admin_search_payment_reference(r)->'matches') m where lower(coalesce(m->>'status','')) in ('paid','verified','verified_paid','confirmed','approved','completed','settled','released','credit','debit','success','successful','refunded','cod_paid') and not (m->>'record_id'=p_id::text and m->>'module' in ('Marketplace order','Marketplace COD fee'))) then
     raise exception 'This transaction reference has already been reconciled';
   end if;
 end if;
end $function$
;

create function private.aftersales_assert_reference_available(p_code text,p_kind text,p_case uuid,p_record uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform private.marketplace_assert_reference_available(p_code,p_kind,p_record);
 if exists(select 1 from public.aftersales_refund_reviews r where r.status='paid' and private.marketplace_reference_matches(r.payment_reference,p_code))
 or exists(select 1 from public.aftersales_return_shipping s where s.status in ('verified','dispatched','received_by_customer') and private.marketplace_reference_matches(s.payment_reference,p_code))
 or exists(select 1 from public.aftersales_exchange_shipments x where x.payer='customer' and x.payment_verified and private.marketplace_reference_matches(x.delivery_payment_reference,p_code))
 then raise exception 'This transaction reference is already reconciled in Aftersales';end if;
end $$;
create function private.aftersales_guard_payment_evidence() returns trigger language plpgsql security definer set search_path='' as $$
declare r text:=private.marketplace_reference(new.notification_reference);
begin
 if r is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(r,93371));
 if exists(select 1 from private.aftersales_reconciled_references a where a.reference=r and (a.kind<>new.payment_kind or a.record_id<>new.payment_record_id)) then raise exception 'This transaction reference has already been reconciled';end if;
 return new;
end $$;
create trigger aftersales_guard_payment_evidence before insert on private.payment_verification_evidence for each row execute function private.aftersales_guard_payment_evidence();
create function private.aftersales_record_fee_evidence(p_case uuid,p_kind text,p_notes text) returns void language plpgsql security definer set search_path='' as $$
declare d jsonb:=private.aftersales_fee_review_details(p_case,p_kind);v_dest jsonb:=d->'destination';r text;a numeric;rid uuid:=(d->>'record_id')::uuid;
begin
 if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 if v_dest is null or jsonb_typeof(v_dest)='null' then raise exception 'Official transport receiving account unavailable';end if;
 r:=private.marketplace_reference((regexp_match(coalesce(p_notes,''),'^Payment notification reference:[[:blank:]]*([A-Za-z0-9][A-Za-z0-9/-]{5,40})[[:blank:]]*$','im'))[1]);
 a:=((regexp_match(coalesce(p_notes,''),'^Verified received amount \(KSh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1])::numeric;
 if r is null or r is distinct from d->>'submitted_reference' or a is distinct from (d->>'amount_kes')::numeric or coalesce(a,0)<=0 or regexp_match(coalesce(p_notes,''),'^Payment recipient verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Independently verify the exact customer reference, expected amount and receiving account';end if;
 if (v_dest->>'legacy')::boolean and regexp_match(coalesce(p_notes,''),'^Original receiving account verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Confirm the historical original receiving account before approval';end if;
 perform private.aftersales_assert_reference_available(r,p_kind,p_case,rid);
 insert into private.aftersales_reconciled_references(reference,kind,record_id,case_id,amount_kes,account_snapshot,verified_by) values(r,p_kind,rid,p_case,a,v_dest,auth.uid());
 perform private.require_payment_notice(p_kind,rid,p_notes);
end $$;
CREATE OR REPLACE FUNCTION public.admin_aftersales_issue_return_shipping(p_case_id uuid, p_amount_kes numeric, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_customer uuid;v_ref text;
begin
 if not private.is_leogo_admin('orders.manage') then raise exception 'Admin return management required';end if;
 if p_amount_kes is null or p_amount_kes<=0 or p_amount_kes>100000 then raise exception 'Enter a valid return shipping fee';end if;
 if length(btrim(coalesce(p_note,'')))<5 then raise exception 'Document return shipping calculation';end if;
 select c.customer_id,c.case_reference into v_customer,v_ref
 from public.marketplace_aftersales_cases c
 join public.marketplace_aftersales_negotiations n on n.case_id=c.id
 join public.aftersales_seller_inspections i on i.case_id=c.id
 where c.id=p_case_id and n.stage='seller_rejected' and i.recommendation='reject'
 and i.ready_return_at is not null;
 if not private.aftersales_case_open(p_case_id) then raise exception 'Case is closed';end if;
 if v_customer is null then raise exception 'Seller must inspect, reject and repack the product before setting return fee';end if;
 perform private.aftersales_capture_fee_destination('aftersales_return_shipping',p_case_id);
 insert into public.aftersales_return_shipping(case_id,customer_id,amount_kes,due_at,created_by,verification_notes)
 values(p_case_id,v_customer,p_amount_kes,now()+interval '7 days',(select auth.uid()),left(btrim(p_note),2000));
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view)
 values(v_customer,'aftersales','Return shipping fee due',
 'Case '||v_ref||': Pay KSh '||p_amount_kes||' return shipping within 7 days using the LEOGO account shown in your Aftersales page.',
 'marketplace_aftersales_case',p_case_id,'aftersales_return_fee_issued','aftersales');
 return jsonb_build_object('ok',true,'case_id',p_case_id,'fee_kes',p_amount_kes,'due_at',now()+interval '7 days');
end;$function$
;
CREATE OR REPLACE FUNCTION public.admin_aftersales_verify_return_shipping_payment(p_case_id uuid, p_approve boolean, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_customer uuid;v_status text;
begin
 if not private.is_leogo_admin('orders.payment_verify') then raise exception 'Payment verification permission required';end if;
 if length(btrim(coalesce(p_note,'')))<5 then raise exception 'Verification notes required';end if;
 if not private.aftersales_case_open(p_case_id) then raise exception 'Case is closed';end if;
 perform 1 from public.aftersales_return_shipping where case_id=p_case_id and status='payment_submitted' for update;
 if not found then raise exception 'No pending return shipping proof';end if;
 if p_approve then perform private.aftersales_record_fee_evidence(p_case_id,'aftersales_return_shipping',p_note);end if;
 update public.aftersales_return_shipping set status=case when p_approve then 'verified' else 'payment_rejected' end,
 verified_by=(select auth.uid()),verified_at=now(),verification_notes=btrim(p_note),updated_at=now()
 where case_id=p_case_id and status='payment_submitted'
 returning customer_id,status into v_customer,v_status;
 if v_customer is null then raise exception 'No pending return shipping proof';end if;
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view)
 values(v_customer,'aftersales','Return shipping payment updated',
 'LEOGO marked your return shipping payment as '||v_status||'.',
 'marketplace_aftersales_case',p_case_id,'aftersales_return_fee_'||v_status,'aftersales');
 return jsonb_build_object('ok',true,'status',v_status);
end;$function$
;
CREATE OR REPLACE FUNCTION public.admin_aftersales_exchange_decide_cost(p_case_id uuid, p_payer text, p_cost numeric, p_reason text, p_payment_verified boolean DEFAULT false, p_payment_reference text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x public.aftersales_exchange_shipments%rowtype;
begin
 if not private.is_leogo_admin('delivery.manage') then raise exception 'Admin delivery permission required';end if;
 if p_payer not in ('seller','customer','leogo') or p_cost is null or p_cost<0
 or length(btrim(coalesce(p_reason,'')))<10 then raise exception 'Record liable party, delivery cost and reason';end if;
 select * into x from public.aftersales_exchange_shipments where case_id=p_case_id for update;
 if not found or x.status<>'packed_ready' or not private.aftersales_case_open(p_case_id) then raise exception 'Exchange is not ready for cost decision';end if;
 if x.payment_verified then raise exception 'Verified exchange charge is locked; contact LEOGO for reviewed reconciliation';end if;
 if x.delivery_payment_reference is not null and (x.payer is distinct from p_payer or x.delivery_cost_kes is distinct from p_cost) then raise exception 'Payment already submitted: reconcile it before changing the charge';end if;
 if p_payer='customer' and p_cost>0 then
   if p_payment_verified then
      if x.payer is distinct from 'customer' or x.delivery_cost_kes is distinct from p_cost or x.delivery_payment_reference is null then raise exception 'Set the customer fee, receive their reference, then independently verify it';end if;
      perform private.aftersales_record_fee_evidence(p_case_id,'aftersales_exchange_delivery',p_reason);
   else
      perform private.aftersales_capture_fee_destination('aftersales_exchange_delivery',p_case_id);
   end if;
 end if;
 update public.aftersales_exchange_shipments set
  payer=p_payer,delivery_cost_kes=p_cost,responsibility_reason=btrim(p_reason),
  payment_verified=coalesce(p_payment_verified,false),delivery_payment_reference=case when p_payer='customer' and p_cost>0 then x.delivery_payment_reference else null end,
  cost_decided_by=auth.uid(),cost_decided_at=now(),updated_at=now()
 where id=x.id;
 return jsonb_build_object('ok',true);
end;$function$
;
CREATE OR REPLACE FUNCTION public.customer_aftersales_exchange_submit_delivery_payment(p_shipment_id uuid, p_reference text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare x public.aftersales_exchange_shipments%rowtype;
begin
 select s.* into x from public.aftersales_exchange_shipments s
 join public.marketplace_orders o on o.id=s.original_order_id
 where s.id=p_shipment_id and o.customer_id=auth.uid() for update of s;
 if not found or x.status<>'packed_ready' or x.payer<>'customer' or x.delivery_cost_kes<=0
 then raise exception 'No customer-paid exchange delivery charge available';end if;
 if not private.aftersales_case_open(x.case_id) then raise exception 'Case is closed';end if;
 if x.payment_verified then raise exception 'Exchange delivery payment already verified';end if;
 if length(btrim(coalesce(p_reference,'')))<5 or length(btrim(p_reference))>100 then raise exception 'Provide a valid payment reference';end if;
 update public.aftersales_exchange_shipments set delivery_payment_reference=btrim(p_reference),payment_verified=false,updated_at=now()
 where id=p_shipment_id;
 return jsonb_build_object('ok',true,'status','awaiting_admin_verification');
end;$function$
;
CREATE OR REPLACE FUNCTION public.customer_aftersales_submit_return_shipping_payment(p_case_id uuid, p_reference text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not private.aftersales_case_open(p_case_id) then raise exception 'Case is closed';end if;
 if length(btrim(coalesce(p_reference,'')))<5 or length(p_reference)>250 then raise exception 'Provide payment transaction reference';end if;
 update public.aftersales_return_shipping set payment_reference=btrim(p_reference),
  payment_submitted_at=now(),status='payment_submitted',updated_at=now()
 where case_id=p_case_id and customer_id=(select auth.uid())
   and status in ('awaiting_payment','payment_rejected') and due_at>=clock_timestamp()
   and exists(select 1 from public.marketplace_aftersales_negotiations n where n.case_id=p_case_id and n.stage='seller_rejected');
 if not found then raise exception 'Return shipping invoice unavailable or expired';end if;
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment)
 values(p_case_id,(select auth.uid()),'customer','return_shipping_payment_submitted','Payment proof submitted for LEOGO verification');
 return jsonb_build_object('ok',true,'status','payment_submitted');
end;$function$
;

alter table public.aftersales_liability_cases drop constraint aftersales_liability_cases_charge_reason_check;
alter table public.aftersales_liability_cases add constraint aftersales_liability_cases_charge_reason_check check(charge_reason in ('return_station_commission','transport_damage','total_loss','station_damage','station_loss','other','customer_refund'));
alter table public.aftersales_refund_reviews add column refund_method text check(refund_method in ('external','wallet')),
 add column wallet_ledger_entry_id uuid references public.wallet_ledger_entries(id), add column seller_reconciliation text,
 add column reconciliation_reference text;
create unique index aftersales_refund_wallet_ledger_unique on public.aftersales_refund_reviews(wallet_ledger_entry_id) where wallet_ledger_entry_id is not null;

create function private.aftersales_seller_recovery_required(p_case uuid) returns numeric language sql stable security definer set search_path='' as $$
 select round(least(i.line_total_kes,coalesce(r.amount_kes,c.requested_refund_amount_kes,0))*coalesce(i.seller_unit_price_kes,i.unit_price_kes)*i.quantity/nullif(i.line_total_kes,0),2)
 from public.marketplace_aftersales_cases c join public.marketplace_order_items i on i.id=c.order_item_id and i.order_id=c.order_id
 left join public.aftersales_refund_reviews r on r.case_id=c.id where c.id=p_case
$$;
create function private.aftersales_liability_guard(p_case uuid,p_return uuid,p_party text,p_account uuid,p_reason text,p_amount numeric,p_value numeric,p_exclude uuid default null) returns void language plpgsql security definer set search_path='' as $$
declare i public.marketplace_order_items%rowtype;v_fee numeric;v_sum numeric;v_refund numeric;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_case::text,84232));
 if coalesce(p_amount,0)<=0 then raise exception 'Liability amount must be positive';end if;
 select i2.* into i from public.marketplace_aftersales_cases c join public.marketplace_order_items i2 on i2.id=c.order_item_id and i2.order_id=c.order_id where c.id=p_case;
 if not found then raise exception 'Identify the exact purchased item and recorded value before assessing liability';end if;
 if p_reason='return_station_commission' then
  select coalesce(sum(amount_kes),0) into v_fee from public.aftersales_station_commissions where return_id=p_return;
  if v_fee<=0 or p_amount<>v_fee then raise exception 'Commission assessment must match the actual recorded return station fee';end if;
 elsif p_reason='customer_refund' then
  v_refund:=private.aftersales_seller_recovery_required(p_case);
  if p_party<>'seller' or p_account<>i.seller_id or coalesce(v_refund,0)<=0 or p_amount<>v_refund or not exists(select 1 from public.aftersales_refund_reviews r where r.case_id=p_case and r.status in ('inspection_approved','payment_pending')) then raise exception 'Customer refund recovery must match the approved seller share';end if;
 else
  if p_amount>i.line_total_kes or (p_reason in ('total_loss','station_damage','station_loss') and (p_value is null or p_value>i.line_total_kes or p_amount<>p_value)) then raise exception 'Liability cannot exceed the actual purchased item value';end if;
 end if;
 if p_reason<>'return_station_commission' then
   select coalesce(sum(assessed_amount_kes),0) into v_sum from public.aftersales_liability_cases where aftersales_case_id=p_case and charge_reason<>'return_station_commission' and status in ('pending_review','approved') and (p_exclude is null or id<>p_exclude);
   if v_sum+p_amount>i.line_total_kes then raise exception 'Combined active liability exceeds the purchased item value';end if;
 end if;
end $$;
CREATE OR REPLACE FUNCTION public.admin_create_aftersales_liability(p_case_id uuid, p_return_id uuid, p_party text, p_account uuid, p_reason text, p_amount numeric, p_parcel_value numeric, p_evidence text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;v_order uuid;v_seller uuid;v_station uuid;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required';end if;
 if length(btrim(coalesce(p_evidence,'')))<15 then raise exception 'Provide documented findings and evidence';end if;
 select order_id into v_order from public.marketplace_aftersales_cases where id=p_case_id;
 if not found then raise exception 'Aftersales case not found';end if;
 if p_return_id is not null and not exists(select 1 from public.pickup_station_return_parcels where id=p_return_id and aftersales_case_id=p_case_id) then raise exception 'Return is not linked to this Aftersales case';end if;
 if p_party='seller' then
  if not exists(select 1 from public.marketplace_aftersales_negotiations n where n.case_id=p_case_id and n.seller_id=p_account) then raise exception 'Seller does not belong to case';end if;
 elsif p_party='pickup_station' then
  if not exists(select 1 from public.pickup_station_return_parcels r where r.id=p_return_id and r.pickup_station_id=p_account and r.aftersales_case_id=p_case_id) then raise exception 'Pickup Station not linked to return';end if;
 elsif p_party='transport_provider' then
  if not exists(select 1 from public.aftersales_return_waybills w join public.pickup_station_return_parcels r on r.id=w.return_id where r.aftersales_case_id=p_case_id and r.id=p_return_id and w.assignee_id=p_account and w.assignee_type='courier') then raise exception 'Transport provider not assigned to this return';end if;
 elsif p_party='staff_rider' then
  if not exists(select 1 from public.aftersales_return_waybills w where w.return_id=p_return_id and w.assignee_id=p_account and w.assignee_type='rider') then raise exception 'Rider not assigned to return';end if;
 else raise exception 'Invalid liable party';end if;
 if p_reason in ('total_loss','station_damage','station_loss') and (p_parcel_value is null or p_amount>p_parcel_value) then raise exception 'Verify parcel value; liability must not exceed documented parcel value';end if;
 perform private.aftersales_liability_guard(p_case_id,p_return_id,p_party,p_account,p_reason,p_amount,p_parcel_value);
 insert into public.aftersales_liability_cases(aftersales_case_id,return_id,liability_type,liable_account_id,charge_reason,assessed_amount_kes,parcel_value_kes,evidence_notes)
 values(p_case_id,p_return_id,p_party,p_account,p_reason,p_amount,p_parcel_value,btrim(p_evidence)) returning id into v_id;
 return v_id;
end;$function$
;
CREATE OR REPLACE FUNCTION public.admin_decide_aftersales_liability(p_id uuid, p_action text, p_notes text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.aftersales_liability_cases%rowtype;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management permission required';end if;
 if length(btrim(coalesce(p_notes,'')))<10 then raise exception 'Record the justification';end if;
 select * into v from public.aftersales_liability_cases where id=p_id for update;
 if not found then raise exception 'Liability assessment not found';end if;
 if p_action='approve' and v.status='pending_review' then
  perform private.aftersales_liability_guard(v.aftersales_case_id,v.return_id,v.liability_type,v.liable_account_id,v.charge_reason,v.assessed_amount_kes,v.parcel_value_kes,v.id);
  update public.aftersales_liability_cases set status='approved',reviewed_by=auth.uid(),reviewed_at=now(),decision_notes=btrim(p_notes) where id=p_id;
 elsif p_action='reject' and v.status='pending_review' then
  update public.aftersales_liability_cases set status='rejected',reviewed_by=auth.uid(),reviewed_at=now(),decision_notes=btrim(p_notes) where id=p_id;
 elsif p_action='reverse' and v.status='approved' then
  update public.aftersales_liability_cases set status='reversed',reversed_by=auth.uid(),reversed_at=now(),reversal_reason=btrim(p_notes) where id=p_id;
 else raise exception 'Action not permitted for current status';end if;
 return jsonb_build_object('id',p_id,'status',case when p_action='approve' then 'approved' when p_action='reject' then 'rejected' else 'reversed' end,'settlement_recovery','not_yet_applied');
end;$function$
;

create function private.aftersales_close_verified_remedy(p_case uuid,p_actor text,p_reason text) returns void language plpgsql security definer set search_path='' as $$
declare c public.marketplace_aftersales_cases%rowtype;
begin
 select * into c from public.marketplace_aftersales_cases where id=p_case for update;
 if not found or c.status in ('resolved','rejected','cancelled') then return;end if;
 update public.marketplace_aftersales_cases set status='resolved',resolved_at=coalesce(resolved_at,now()),updated_at=now() where id=p_case;
 update public.marketplace_aftersales_negotiations set stage='closed',updated_at=now() where case_id=p_case;
 insert into public.marketplace_aftersales_negotiation_events(case_id,actor_id,actor_role,event_type,comment) values(p_case,auth.uid(),p_actor,'verified_resolution_completed',p_reason);
 insert into public.customer_notifications(user_id,notification_type,title,message,source_type,source_id,event_key,action_view)
 values(c.customer_id,'aftersales','Aftersales resolved',p_reason,'marketplace_aftersales_case',p_case,'aftersales_resolution_completed','aftersales') on conflict do nothing;
end $$;
CREATE OR REPLACE FUNCTION public.admin_aftersales_refund_action(p_case_id uuid, p_action text, p_note text DEFAULT NULL::text, p_reference text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_case public.marketplace_aftersales_cases%rowtype; v_n public.marketplace_aftersales_negotiations%rowtype;
 v_return public.pickup_station_return_parcels%rowtype; v_amount numeric; v_review public.aftersales_refund_reviews%rowtype; o public.marketplace_orders%rowtype; v_item public.marketplace_order_items%rowtype; v_ref text; v_received numeric; v_recovery text; v_wallet public.wallet_checkout_payments%rowtype; v_ledger uuid; v_already numeric; v_voucher numeric;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management authorization required'; end if;
 if p_action not in ('approve_inspection','reject_inspection','record_payment_pending','record_payment_paid','record_wallet_refund') then raise exception 'Invalid action'; end if;
 if length(coalesce(p_note,''))>2000 then raise exception 'Note too long'; end if;
 select * into v_case from public.marketplace_aftersales_cases where id=p_case_id for update;
 if not found then raise exception 'Case not found'; end if;
 if v_case.status in ('resolved','rejected','cancelled') then raise exception 'Case already closed';end if;
 select * into v_n from public.marketplace_aftersales_negotiations where case_id=p_case_id;
 if not found or v_n.stage<>'customer_accepted' or v_n.solution_kind<>'return_refund' then raise exception 'Customer must accept a seller return/refund solution'; end if;
 if v_case.order_item_id is null or v_case.requested_refund_amount_kes is null then raise exception 'Item and refund amount must be recorded'; end if;
 select * into v_item from public.marketplace_order_items where id=v_case.order_item_id and order_id=v_case.order_id;
 v_amount:=v_item.line_total_kes;
 if not found or v_case.requested_refund_amount_kes<=0 or v_case.requested_refund_amount_kes>v_amount then
  raise exception 'Refund must not exceed purchased item price excluding shipping'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_case.order_item_id::text,0));
 select * into o from public.marketplace_orders where id=v_case.order_id and customer_id=v_case.customer_id for update;
 if not found or o.order_status<>'delivered' or o.payment_status<>'verified_paid' then raise exception 'Original order must be delivered and its payment fully reconciled first';end if;
 if private.aftersales_item_has_remedy(v_case.order_item_id) or exists(select 1 from public.aftersales_exchange_shipments where case_id=p_case_id) then raise exception 'This purchased item already received a remedy or has an exchange in progress';end if;
 select coalesce(sum(r.amount_kes),0) into v_already from public.aftersales_refund_reviews r join public.marketplace_aftersales_cases c on c.id=r.case_id where c.order_item_id=v_case.order_item_id and r.case_id<>p_case_id and r.status in ('inspection_approved','payment_pending','paid');
 if v_already+v_case.requested_refund_amount_kes>v_amount then raise exception 'Total refunds cannot exceed the purchased item value';end if;
 select * into v_return from public.pickup_station_return_parcels where aftersales_case_id=p_case_id;
 if not found or v_return.status<>'completed' then raise exception 'Verified physical seller receipt and inspection are required first';end if;
 perform private.aftersales_require_seller_custody(v_return.id);
 insert into public.aftersales_refund_reviews(case_id,amount_kes)
 values(p_case_id,v_case.requested_refund_amount_kes)
 on conflict(case_id) do nothing;
 select * into v_review from public.aftersales_refund_reviews where case_id=p_case_id for update;
 if v_review.status='paid' then raise exception 'Refund already recorded as paid'; end if;
 if v_review.amount_kes is distinct from v_case.requested_refund_amount_kes then raise exception 'Approved refund amount cannot be changed; reconcile existing review';end if;
 if p_action='approve_inspection' then
  if not exists(
    select 1 from public.aftersales_seller_inspections i
    where i.case_id=p_case_id and i.received_at is not null and i.inspected_at is not null
      and i.recommendation='refund' and i.finding='seller_liability'
  ) then
    raise exception 'Assigned seller must physically receive and inspect the product, confirm seller liability, and recommend refund before Admin approval';
  end if;
  if v_review.status not in ('awaiting_inspection','inspection_rejected') then raise exception 'Inspection already processed'; end if;
  if length(btrim(coalesce(p_note,'')))<5 then raise exception 'Inspection notes are required'; end if;
  update public.aftersales_refund_reviews set status='inspection_approved',inspection_note=btrim(p_note),
    inspection_by=auth.uid(),inspection_at=now(),updated_at=now() where case_id=p_case_id;
 elsif p_action='reject_inspection' then
  if v_review.status not in ('awaiting_inspection','inspection_approved') then raise exception 'Inspection cannot be rejected at this stage'; end if;
  if length(btrim(coalesce(p_note,'')))<5 then raise exception 'Reason required'; end if;
  update public.aftersales_refund_reviews set status='inspection_rejected',inspection_note=btrim(p_note),
    inspection_by=auth.uid(),inspection_at=now(),updated_at=now() where case_id=p_case_id;
 elsif p_action='record_payment_pending' then
  if v_review.status<>'inspection_approved' then raise exception 'Inspection approval required'; end if;
  update public.aftersales_refund_reviews set status='payment_pending',payment_note=nullif(btrim(p_note),''),
    updated_at=now() where case_id=p_case_id;
 else
  if v_review.status<>'payment_pending' then raise exception 'Refund must be approved and marked payment pending first'; end if;
  if coalesce(o.reward_points_redeemed_kes,0)>0 or o.payment_method in ('points','lipa_pole_pole','weekend_savings') then raise exception 'Mixed voucher or instalment refunds require a documented source-specific reconciliation. Do not convert noncash voucher value to cash';end if;
  if regexp_match(coalesce(p_note,''),'^Refund settlement reviewed:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Independently reconcile seller settlement and responsibility before finalizing';end if;
  v_recovery:=(regexp_match(coalesce(p_note,''),'^Seller refund responsibility:[[:blank:]]*(seller_recovery|leogo_absorbs)[[:blank:]]*$','im'))[1];
  if v_recovery is null then raise exception 'Choose approved seller recovery or LEOGO absorbs';end if;
  if v_recovery='seller_recovery' and not exists(select 1 from public.aftersales_liability_cases l where l.aftersales_case_id=p_case_id and l.liability_type='seller' and l.liable_account_id=v_item.seller_id and l.charge_reason='customer_refund' and l.status='approved' and l.assessed_amount_kes=private.aftersales_seller_recovery_required(p_case_id)) then raise exception 'Create and approve the exact seller refund liability assessment first';end if;
  if v_recovery='leogo_absorbs' and exists(select 1 from public.aftersales_liability_cases l where l.aftersales_case_id=p_case_id and l.charge_reason='customer_refund' and l.status='approved') then raise exception 'An approved seller refund liability exists; reconcile it before choosing LEOGO absorbs';end if;
  v_ref:=private.marketplace_reference(p_reference);
  if v_ref is null then raise exception 'Enter the actual official transfer or wallet reconciliation reference';end if;
  v_received:=((regexp_match(coalesce(p_note,''),'^Refund verified amount \(KSh\):[[:blank:]]*([0-9]+(\.[0-9]{1,2})?)[[:blank:]]*$','im'))[1])::numeric;
  if v_received is distinct from v_review.amount_kes or regexp_match(coalesce(p_note,''),'^Refund recipient verified:[[:blank:]]*yes[[:blank:]]*$','im') is null then raise exception 'Verify the exact approved refund amount and correct recipient';end if;
  perform private.aftersales_assert_reference_available(v_ref,'aftersales_refund',p_case_id,p_case_id);
  select coalesce(sum(r.amount_kes),0) into v_already from public.aftersales_refund_reviews r join public.marketplace_aftersales_cases c on c.id=r.case_id where c.order_id=o.id and r.status='paid';
  if p_action='record_wallet_refund' then
   if o.payment_method<>'wallet' or not (private.is_leogo_admin('orders.payment_verify') and private.is_leogo_admin('settings.manage')) then raise exception 'Authorized wallet refund review required';end if;
   select * into v_wallet from public.wallet_checkout_payments where order_id=o.id and user_id=o.customer_id for update;
   if not found or v_wallet.status<>'paid' or v_already+v_review.amount_kes>v_wallet.amount_kes then raise exception 'Refund exceeds the original unrefunded wallet payment';end if;
   perform 1 from public.wallet_accounts where user_id=o.customer_id for update;
   if not found then raise exception 'Customer wallet account missing';end if;
   insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,external_reference,description)
   values(o.customer_id,'refund','credit',v_review.amount_kes,'aftersales-wallet-refund:'||p_case_id::text,'Aftersales wallet refund '||v_case.case_reference) returning id into v_ledger;
  else
   if o.payment_method not in ('till','paybill','cod') or v_already+v_review.amount_kes>o.external_amount_due_kes then raise exception 'External refund is not eligible for this original payment method or amount';end if;
  end if;
  insert into private.aftersales_reconciled_references(reference,kind,record_id,case_id,amount_kes,account_snapshot,verified_by)
  values(v_ref,'aftersales_refund',p_case_id,p_case_id,v_review.amount_kes,jsonb_build_object('original_customer_id',o.customer_id,'method',case when v_ledger is not null then 'wallet' else 'external' end,'recipient_verified',true,'seller_responsibility',v_recovery),auth.uid());
  update public.aftersales_refund_reviews set status='paid',payment_reference=v_ref,payment_note=btrim(p_note),paid_by=auth.uid(),paid_at=now(),updated_at=now(),
    refund_method=case when v_ledger is not null then 'wallet' else 'external' end,wallet_ledger_entry_id=v_ledger,seller_reconciliation=v_recovery,reconciliation_reference=v_ref where case_id=p_case_id;
  perform private.write_admin_audit('aftersales.refund.completed','marketplace_aftersales_case',p_case_id::text,to_jsonb(v_review),jsonb_build_object('amount_kes',v_review.amount_kes,'reference',v_ref,'wallet_entry_id',v_ledger,'seller_reconciliation',v_recovery));
  perform private.aftersales_close_verified_remedy(p_case_id,'admin',case when v_ledger is not null then 'Your approved Aftersales refund was credited to your LEOGO Savings Wallet.' else 'LEOGO recorded the independently verified external refund for your Aftersales case.' end); end if;
 return (select to_jsonb(r) from public.aftersales_refund_reviews r where r.case_id=p_case_id);
end;$function$
;
CREATE OR REPLACE FUNCTION public.admin_refund_marketplace_wallet_order(p_order_id uuid, p_refund_request_id uuid, p_reason text, p_reconciliation_reference text, p_settlement_reconciled boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_tx public.wallet_checkout_payments%rowtype;v_order public.marketplace_orders%rowtype;v_ledger_id uuid;
begin
 if not (private.is_leogo_admin('orders.payment_verify') and private.is_leogo_admin('settings.manage'))
 then raise exception 'Wallet refund authorization required'; end if;
 if p_order_id is null or p_refund_request_id is null then raise exception 'Order and unique refund request required'; end if;
 if length(btrim(coalesce(p_reason,'')))<8 or length(coalesce(p_reason,''))>240 then raise exception 'Explain the refund reason'; end if;
 if p_settlement_reconciled is distinct from true or length(btrim(coalesce(p_reconciliation_reference,'')))<6
 then raise exception 'Settlement reconciliation confirmation and reference required'; end if;
 select * into v_tx from public.wallet_checkout_payments where order_id=p_order_id for update;
 if not found then raise exception 'No wallet purchase found'; end if;
 if exists(select 1 from public.aftersales_refund_reviews r join public.marketplace_aftersales_cases c on c.id=r.case_id where c.order_id=p_order_id and r.status='paid') then raise exception 'This order has a completed Aftersales refund; reconcile remaining amount before any full cancellation refund';end if;
 if v_tx.status='refunded' then
  if v_tx.refund_request_id=p_refund_request_id then
   return jsonb_build_object('ok',true,'already_refunded',true,'payment_id',v_tx.id);
  end if;
  raise exception 'This order was already refunded';
 end if;
 select * into v_order from public.marketplace_orders where id=p_order_id for update;
 if v_order.order_status<>'cancelled' then raise exception 'Cancel the order through the approved workflow before refund'; end if;
 -- Every seller portion must receive a documented payout/recovery determination.
 if not exists(select 1 from public.marketplace_seller_orders where order_id=p_order_id) then
   raise exception 'Seller order details are missing; refund review is blocked';
 end if;
 if exists(
   select 1 from public.marketplace_seller_orders so
   left join public.wallet_refund_seller_reviews rr
     on rr.seller_order_id=so.id and rr.order_id=p_order_id and rr.seller_id=so.seller_id
   where so.order_id=p_order_id and rr.id is null
 ) then raise exception 'Complete settlement review for every seller before wallet refund'; end if;
 if exists(
   select 1 from public.wallet_refund_seller_reviews rr
   where rr.order_id=p_order_id
     and rr.seller_paid and rr.liability_treatment not in ('recovered','recovery_pending','leogo_absorbs')
 ) then raise exception 'Seller payout recovery responsibility is unresolved'; end if;
 perform 1 from public.wallet_accounts where user_id=v_tx.user_id for update;
 if not found then raise exception 'Customer wallet account missing'; end if;
 insert into public.wallet_ledger_entries(user_id,entry_type,direction,amount_kes,external_reference,description)
 values(v_tx.user_id,'refund','credit',v_tx.amount_kes,
   'wallet-refund:'||v_tx.order_id::text,'Marketplace refund '||left(v_order.order_reference,100))
 returning id into v_ledger_id;
 update public.wallet_checkout_payments
 set status='refunded',refund_ledger_entry_id=v_ledger_id,
     refunded_at=now(),refund_request_id=p_refund_request_id,
     refund_reason=btrim(p_reason),reconciliation_reference=btrim(p_reconciliation_reference)
 where id=v_tx.id;
 perform private.write_admin_audit('wallet.order.refund','marketplace_order',p_order_id::text,
   to_jsonb(v_tx),jsonb_build_object('refund_ledger_entry_id',v_ledger_id),
   jsonb_build_object('reason',p_reason,'reconciliation_reference',p_reconciliation_reference));
 return jsonb_build_object('ok',true,'already_refunded',false,'payment_id',v_tx.id,
   'amount_refunded_kes',v_tx.amount_kes);
end $function$
;

create function public.admin_get_aftersales_refund_context(p_case_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v jsonb;
begin
 if not private.is_leogo_admin('settlements.manage') then raise exception 'Settlement management authorization required';end if;
 select jsonb_build_object('payment_method',o.payment_method,'paid_status',o.payment_status,'voucher_used_kes',coalesce(o.reward_points_redeemed_kes,0),'approved_amount_kes',coalesce(r.amount_kes,c.requested_refund_amount_kes),'seller_recovery_kes',private.aftersales_seller_recovery_required(c.id),'review_status',r.status,'refund_method',r.refund_method)
 into v from public.marketplace_aftersales_cases c join public.marketplace_orders o on o.id=c.order_id left join public.aftersales_refund_reviews r on r.case_id=c.id where c.id=p_case_id;
 return v;
end $$;
CREATE OR REPLACE FUNCTION public.admin_update_marketplace_aftersales(p_case_id uuid, p_status text, p_admin_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_case public.marketplace_aftersales_cases%rowtype;
  v_order public.marketplace_orders%rowtype;
  v_before jsonb;
  v_title text;
  v_message text;
begin
  if not private.is_leogo_admin('orders.manage') then
    raise exception 'Orders management permission required';
  end if;

  if p_status not in ('submitted','in_review','contacted','resolved','rejected','cancelled') then
    raise exception 'Unsupported Aftersales status';
  end if;

  if char_length(coalesce(p_admin_notes,''))>3000 then
    raise exception 'Admin notes must be 3000 characters or fewer';
  end if;

  select * into v_case
  from public.marketplace_aftersales_cases
  where id=p_case_id
  for update;

  if not found then raise exception 'Aftersales case not found'; end if;
  if v_case.status in ('resolved','rejected','cancelled') then
    if v_case.status=p_status then return jsonb_build_object('ok',true,'already_set',true,'status',p_status);end if;
    raise exception 'Closed cases cannot be reopened by a generic status override';
  end if;
  if p_status in ('resolved','rejected','cancelled') and length(btrim(coalesce(p_admin_notes,'')))<5 then raise exception 'Document the final resolution or closure reason';end if;
  if p_status='resolved' then
    if not (exists(select 1 from public.aftersales_refund_reviews r where r.case_id=p_case_id and r.status='paid' and r.paid_at is not null)
    or exists(select 1 from public.aftersales_exchange_shipments x where x.case_id=p_case_id and x.status='delivered' and x.delivered_at is not null and
       ((x.pickup_station_id is not null and x.handover_proof_path is not null and x.recipient_id_last4 is not null and exists(select 1 from storage.objects so where so.bucket_id='aftersales-exchange-handover' and so.name=x.handover_proof_path))
       or (x.pickup_station_id is null and x.rider_proof_path is not null and exists(select 1 from storage.objects so where so.bucket_id='aftersales-exchange-rider-proof' and so.name=x.rider_proof_path))))
    or (exists(select 1 from public.marketplace_aftersales_negotiations n where n.case_id=p_case_id and n.stage='customer_accepted' and n.solution_kind='other')
       and not exists(select 1 from public.pickup_station_return_parcels r where r.aftersales_case_id=p_case_id)
       and not exists(select 1 from public.aftersales_refund_reviews r where r.case_id=p_case_id)
       and not exists(select 1 from public.aftersales_exchange_shipments x where x.case_id=p_case_id))) then
      raise exception 'Confirm the actual refund, verified exchange handover or documented accepted non-return resolution before closing';
    end if;
  elsif p_status in ('rejected','cancelled') then
    if exists(select 1 from public.pickup_station_return_parcels r where r.aftersales_case_id=p_case_id and r.status<>'cancelled')
       or exists(select 1 from public.aftersales_refund_reviews r where r.case_id=p_case_id)
       or exists(select 1 from public.aftersales_exchange_shipments x where x.case_id=p_case_id)
       or exists(select 1 from public.aftersales_return_shipping r where r.case_id=p_case_id) then
       raise exception 'Use the dedicated return, refund or exchange resolution workflow; outstanding parcel or financial records cannot be bypassed';
    end if;
  end if;

  select * into v_order
  from public.marketplace_orders
  where id=v_case.order_id;

  v_before=to_jsonb(v_case);

  update public.marketplace_aftersales_cases
  set status=p_status,
      admin_notes=nullif(btrim(coalesce(p_admin_notes,'')),''),
      resolved_at=case when p_status='resolved' then coalesce(resolved_at,now()) else resolved_at end,
      updated_at=now()
  where id=p_case_id
  returning * into v_case;

  if p_status in ('resolved','rejected','cancelled') then update public.marketplace_aftersales_negotiations set stage='closed',admin_comment=btrim(p_admin_notes),updated_at=now() where case_id=p_case_id;end if;
  v_title=case p_status
    when 'in_review' then 'Aftersales case under review'
    when 'contacted' then 'LEOGO Customer Care follow-up'
    when 'resolved' then 'Aftersales case resolved'
    when 'rejected' then 'Aftersales case closed'
    when 'cancelled' then 'Aftersales case cancelled'
    else 'Aftersales case updated'
  end;

  v_message=case p_status
    when 'in_review' then 'LEOGO Customer Care is reviewing case '||v_case.case_reference||' for order '||v_order.order_reference||'.'
    when 'contacted' then 'LEOGO Customer Care has moved case '||v_case.case_reference||' to customer follow-up.'
    when 'resolved' then 'Aftersales case '||v_case.case_reference||' for order '||v_order.order_reference||' has been marked resolved.'
    when 'rejected' then 'Aftersales case '||v_case.case_reference||' for order '||v_order.order_reference||' has been closed after review.'
    when 'cancelled' then 'Aftersales case '||v_case.case_reference||' has been cancelled.'
    else 'Aftersales case '||v_case.case_reference||' has been updated.'
  end;

  insert into public.customer_notifications(
    user_id,notification_type,title,message,source_type,source_id,event_key,action_view,metadata
  )
  values(
    v_case.customer_id,'aftersales',v_title,v_message,
    'marketplace_aftersales_case',v_case.id,'aftersales_status_'||p_status,'aftersales',
    jsonb_build_object(
      'case_reference',v_case.case_reference,
      'order_id',v_case.order_id,
      'order_reference',v_order.order_reference,
      'status',p_status
    )
  )
  on conflict(user_id,source_type,source_id,event_key)
  where source_id is not null
  do update set
    title=excluded.title,
    message=excluded.message,
    metadata=excluded.metadata,
    read_at=null,
    created_at=now();

  perform private.write_admin_audit(
    'aftersales.case.'||p_status,
    'marketplace_aftersales_case',
    v_case.id::text,
    v_before,
    to_jsonb(v_case),
    jsonb_build_object('order_reference',v_order.order_reference)
  );

  return jsonb_build_object(
    'ok',true,
    'case_id',v_case.id,
    'case_reference',v_case.case_reference,
    'status',v_case.status
  );
end
$function$
;
CREATE OR REPLACE FUNCTION public.record_aftersales_exchange_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if tg_op='INSERT' or new.status is distinct from old.status then
  insert into public.aftersales_exchange_events(shipment_id,case_id,previous_status,new_status,changed_by)
  values(new.id,new.case_id,case when tg_op='INSERT' then null else old.status end,new.status,auth.uid());
 end if;
 if tg_op='UPDATE' and new.status='delivered' and old.status is distinct from new.status then
   if not new.payment_verified or not exists(select 1 from public.pickup_station_return_parcels r where r.aftersales_case_id=new.case_id and r.status='completed') then raise exception 'Complete verified return and exchange payment responsibility before delivery';end if;
   if new.pickup_station_id is not null then
     if new.handover_proof_path is null or new.recipient_id_last4 is null or not exists(select 1 from storage.objects so where so.bucket_id='aftersales-exchange-handover' and so.name=new.handover_proof_path) then raise exception 'Verified station handover evidence required';end if;
   elsif new.rider_proof_path is null or not exists(select 1 from storage.objects so where so.bucket_id='aftersales-exchange-rider-proof' and so.name=new.rider_proof_path) then raise exception 'Verified direct Rider handover evidence required';end if;
   perform private.aftersales_close_verified_remedy(new.case_id,case when new.pickup_station_id is null then 'rider' else 'pickup_station' end,'Verified exchange handover completed. Your Aftersales case is resolved.');
 end if;
 return new;
end;$function$
;

create function public.customer_list_marketplace_aftersales_cases() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'order_id',c.order_id,'order_item_id',c.order_item_id,'product_name',i.product_name,'case_reference',c.case_reference,'issue_type',c.issue_type,'preferred_solution',c.preferred_solution,'details',c.details,'status',c.status,'admin_notes',c.admin_notes,'created_at',c.created_at,'updated_at',c.updated_at,'resolved_at',c.resolved_at) order by c.created_at desc),'[]'::jsonb)
 from public.marketplace_aftersales_cases c left join public.marketplace_order_items i on i.id=c.order_item_id and i.order_id=c.order_id
 where c.customer_id=auth.uid()
$$;
revoke execute on function private.aftersales_item_has_remedy(uuid),private.aftersales_case_open(uuid),private.aftersales_require_waybill(uuid),private.aftersales_require_station_receipt(uuid),private.aftersales_require_seller_custody(uuid),private.aftersales_capture_fee_destination(text,uuid),private.aftersales_fee_destination(text,uuid),private.aftersales_fee_review_details(uuid,text),private.aftersales_assert_reference_available(text,text,uuid,uuid),private.aftersales_guard_payment_evidence(),private.aftersales_record_fee_evidence(uuid,text,text),private.aftersales_seller_recovery_required(uuid),private.aftersales_liability_guard(uuid,uuid,text,uuid,text,numeric,numeric,uuid),private.aftersales_close_verified_remedy(uuid,text,text) from public,anon,authenticated;
revoke execute on function public.customer_get_aftersales_fee_destination(uuid,text),public.admin_get_aftersales_fee_review(uuid,text),public.admin_get_aftersales_refund_context(uuid),public.customer_list_marketplace_aftersales_cases() from public,anon;
grant execute on function public.customer_get_aftersales_fee_destination(uuid,text),public.admin_get_aftersales_fee_review(uuid,text),public.admin_get_aftersales_refund_context(uuid),public.customer_list_marketplace_aftersales_cases() to authenticated;
