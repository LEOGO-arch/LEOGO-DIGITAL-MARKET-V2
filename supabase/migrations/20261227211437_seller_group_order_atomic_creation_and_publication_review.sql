-- Seller-to-Group Order stabilization: atomic product/campaign save, review, and immutable purchased item.
-- The old product and shipping RPCs remain available for normal workflows; group approval is always enforced server-side.
do $$begin if exists(select 1 from public.group_order_participations) then raise exception 'Existing Group Order participations require reconciliation before this migration';end if;end$$;
alter table public.group_order_campaigns add column if not exists group_approval_status text not null default 'pending'
 check(group_approval_status in('pending','approved','rejected','changes_requested'));
alter table public.group_order_campaigns add column if not exists group_reviewed_by uuid references auth.users(id) on delete set null;
alter table public.group_order_campaigns add column if not exists group_reviewed_at timestamptz;
alter table public.group_order_campaigns add column if not exists group_review_notes text;
alter table public.group_order_campaigns add column if not exists approved_item_snapshot jsonb;
-- Only approved campaigns can be joined. Existing empty campaigns require a new review.
create or replace function private.group_campaign_is_active(p_status text)
returns boolean language sql immutable set search_path='' as $$
 select p_status in ('collecting_orders','paused','moq_reached','order_confirmed','seller_preparing','dispatched_origin','in_transit','arrived_destination','at_sorting_center','out_for_delivery','ready_pickup')
$$;
revoke all on function private.group_campaign_is_active(text) from public,anon,authenticated;
create or replace function private.guard_group_campaign_review()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='INSERT' then
   new.group_approval_status:='pending';new.group_reviewed_by:=null;new.group_reviewed_at:=null;new.group_review_notes:=null;new.approved_item_snapshot:=null;
 elsif auth.uid()=old.seller_id and not private.is_leogo_admin('approvals.manage') and
   (new.minimum_quantity is distinct from old.minimum_quantity or new.maximum_quantity is distinct from old.maximum_quantity
    or new.customer_unit_price_kes is distinct from old.customer_unit_price_kes
    or new.opening_at is distinct from old.opening_at or new.closing_at is distinct from old.closing_at
    or new.close_policy is distinct from old.close_policy
    or new.expected_delivery_from is distinct from old.expected_delivery_from or new.expected_delivery_to is distinct from old.expected_delivery_to
    or new.delivery_lead_days is distinct from old.delivery_lead_days
    or (new.expected_dispatch_date is distinct from old.expected_dispatch_date and not exists(select 1 from public.group_order_participations where campaign_id=old.id))) then
   if exists(select 1 from public.group_order_participations where campaign_id=old.id) then raise exception 'Group Order terms are locked after the first customer joins';end if;
   new.group_approval_status:='pending';new.group_reviewed_by:=null;new.group_reviewed_at:=null;new.group_review_notes:=null;new.approved_item_snapshot:=null;
 end if;
 return new;
end$$;
revoke all on function private.guard_group_campaign_review() from public,anon,authenticated;
create trigger group_campaign_review_guard before insert or update on public.group_order_campaigns
for each row execute function private.guard_group_campaign_review();

-- Serialize item changes with joining via the campaign row. Normal products are unaffected.
create or replace function private.guard_group_item_mutation()
returns trigger language plpgsql security definer set search_path='' as $$
declare v_product_id uuid; v_seller uuid; c public.group_order_campaigns%rowtype; changed boolean;
begin
 if tg_table_name='seller_products' then
   if tg_op='DELETE' then v_product_id:=old.id;v_seller:=old.seller_id;else v_product_id:=new.id;v_seller:=new.seller_id;end if;
   if tg_op='UPDATE' then
     changed:=(to_jsonb(new)-array['updated_at','product_submitted_at','product_reviewed_at','product_reviewed_by','product_review_notes','flash_sale_requested','flash_sale_price_kes','flash_sale_quantity','flash_sale_starts_at','flash_sale_ends_at','flash_sale_status','flash_sale_admin_notes','flash_sale_reviewed_at','flash_sale_reviewed_by']) is distinct from (to_jsonb(old)-array['updated_at','product_submitted_at','product_reviewed_at','product_reviewed_by','product_review_notes','flash_sale_requested','flash_sale_price_kes','flash_sale_quantity','flash_sale_starts_at','flash_sale_ends_at','flash_sale_status','flash_sale_admin_notes','flash_sale_reviewed_at','flash_sale_reviewed_by']);
   else changed:=true;end if;
 else
   if tg_op='DELETE' then v_product_id:=old.product_id;else v_product_id:=new.product_id;end if;
   select seller_id into v_seller from public.seller_products where id=v_product_id;
   changed:=tg_op<>'UPDATE';
   if tg_op='UPDATE' then changed:=(to_jsonb(new)-array['updated_at','created_at']) is distinct from (to_jsonb(old)-array['updated_at','created_at']);end if;
 end if;
 if not changed or auth.uid() is distinct from v_seller or private.is_leogo_admin('products.manage') then
   if tg_op='DELETE' then return old;else return new;end if;
 end if;
 select * into c from public.group_order_campaigns where product_id=v_product_id and private.group_campaign_is_active(status) order by created_at desc limit 1 for update;
 if not found then if tg_op='DELETE' then return old;else return new;end if;end if;
 if exists(select 1 from public.group_order_participations where campaign_id=c.id) then
   raise exception 'This Group Order has customer commitments. The purchased item and shipping settings are locked; use the Group Orders dashboard or contact LEOGO Admin';
 end if;
 if tg_table_name='seller_products' and tg_op='UPDATE' then
   if new.has_variants then raise exception 'Use a single clearly identified item per Group Order; remove the empty campaign before enabling variants';end if;
 elsif tg_table_name='seller_product_variants' and tg_op<>'DELETE' then
   raise exception 'Use a single clearly identified item per Group Order; variants remain available for ordinary products';
 end if;
 update public.group_order_campaigns set group_approval_status='pending',group_reviewed_by=null,group_reviewed_at=null,group_review_notes=null,approved_item_snapshot=null
 where id=c.id and group_approval_status<>'pending';
 if tg_op='DELETE' then return old;else return new;end if;
end$$;
revoke all on function private.guard_group_item_mutation() from public,anon,authenticated;
create trigger zz_group_item_identity_guard before update or delete on public.seller_products
for each row execute function private.guard_group_item_mutation();
create trigger zz_group_variant_guard before insert or update or delete on public.seller_product_variants
for each row execute function private.guard_group_item_mutation();
create trigger zz_group_shipping_guard before insert or update or delete on public.product_shipping_profiles
for each row execute function private.guard_group_item_mutation();
create trigger zz_group_package_guard before insert or update or delete on public.product_delivery_packages
for each row execute function private.guard_group_item_mutation();
create trigger zz_group_duration_guard before insert or update or delete on public.product_delivery_durations
for each row execute function private.guard_group_item_mutation();

create or replace function public.admin_review_group_campaign(p_campaign_id uuid,p_decision text,p_notes text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.group_order_campaigns%rowtype;p public.seller_products%rowtype;v_product_id uuid;v_status text;v_before jsonb;v_after jsonb; v_snapshot jsonb;
begin
 if auth.uid() is null or not private.is_leogo_admin('approvals.manage') then raise exception 'Group Order approval permission required';end if;
 if p_decision is null or p_decision not in('approve','reject','changes_requested') then raise exception 'Choose a valid Group Order review decision';end if;
 if p_decision<>'approve' and char_length(btrim(coalesce(p_notes,'')))<3 then raise exception 'Enter a clear reason';end if;
 select product_id into v_product_id from public.group_order_campaigns where id=p_campaign_id;
 if not found then raise exception 'Campaign not found';end if;
 select * into p from public.seller_products where id=v_product_id for update;
 select * into c from public.group_order_campaigns where id=p_campaign_id for update;
 if c.status not in('collecting_orders','paused','moq_reached') or c.closed_at is not null or c.closing_at<=now() then raise exception 'Only an unclosed campaign can be reviewed';end if;
 if exists(select 1 from public.group_order_participations where campaign_id=c.id) then raise exception 'Customers have joined this Group Order; do not remove its approval';end if;
 if p_decision='approve' then
   if p.product_approval_status<>'approved' or p.listing_status<>'active' or p.fulfilment_type<>'group_order' or p.availability_status not in('available','out_of_stock') or not exists(select 1 from public.seller_accounts s where s.user_id=p.seller_id and s.application_status='approved') or not private.partner_has_active_subscription(p.seller_id,'seller') then raise exception 'Approve the base product and confirm its active Seller subscription before approving the Group Order';end if;
   if p.has_variants or exists(select 1 from public.seller_product_variants where product_id=p.id) then raise exception 'Group Orders require one clearly identified item, not variants';end if;
   if c.customer_unit_price_kes<=0 or c.customer_unit_price_kes<>round(c.customer_unit_price_kes,2) or c.minimum_quantity<>trunc(c.minimum_quantity) or c.minimum_quantity<1 or (c.maximum_quantity is not null and (c.maximum_quantity<>trunc(c.maximum_quantity) or c.maximum_quantity<c.minimum_quantity)) or c.delivery_lead_days is null then raise exception 'Correct the positive Group price, whole-unit MOQ and estimated delivery days before approval';end if;
   if not exists(select 1 from public.product_delivery_packages where product_id=p.id) then raise exception 'Product dispatch location and package must be saved before Group Order approval';end if;
   v_snapshot:=jsonb_build_object('name',p.product_name,'main_image_path',p.main_image_path,'product_details',p.product_details,'measurement_unit',p.measurement_unit,'measurement_unit_other',p.measurement_unit_other,'origin',(select jsonb_build_object('origin_country',s.origin_country,'origin_county_region',s.origin_county_region,'origin_town_city',s.origin_town_city,'distribution_center',s.distribution_center) from public.product_shipping_profiles s where s.product_id=p.id));
 end if;
 v_before:=to_jsonb(c);
 v_status:=case p_decision when 'approve' then 'approved' when 'reject' then 'rejected' else 'changes_requested' end;
 update public.group_order_campaigns set group_approval_status=v_status,group_reviewed_by=auth.uid(),group_reviewed_at=now(),group_review_notes=nullif(btrim(coalesce(p_notes,'')),''),approved_item_snapshot=v_snapshot,updated_at=now() where id=c.id returning * into c;
 v_after:=to_jsonb(c);
 perform private.write_admin_audit('group_order.publication.'||p_decision,'group_order_campaign',c.id::text,v_before,v_after,jsonb_build_object('notes',p_notes));
 perform private.notify_partner(c.seller_id,'seller','group_order_review_'||p_decision,'Group Order '||replace(v_status,'_',' '),'Campaign '||c.campaign_reference||' has been '||replace(v_status,'_',' ')||'. '||coalesce(p_notes,''),'group_order_campaign',c.id,'group_orders',jsonb_build_object('campaign_id',c.id,'decision',p_decision));
 return jsonb_build_object('ok',true,'campaign_id',c.id,'group_approval_status',v_status);
end$$;
revoke all on function public.admin_review_group_campaign(uuid,text,text) from public,anon;
grant execute on function public.admin_review_group_campaign(uuid,text,text) to authenticated;
CREATE OR REPLACE FUNCTION public.seller_save_product_shipping(p_product_id uuid, p_shipping jsonb, p_campaign jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid:=(select auth.uid());
  v_product public.seller_products%rowtype;
  v_campaign public.group_order_campaigns%rowtype;
  v_campaign_id uuid;
  v_legacy_type text:=nullif(p_shipping->>'fulfilment_type','');
  v_local boolean;
  v_international boolean;
  v_moq boolean;
  v_group boolean;
  v_local_price numeric;
  v_international_price numeric;
  v_center_fee numeric:=coalesce(nullif(p_shipping->>'international_shipping_fee_to_center_kes','')::numeric,0);
  v_moq_min numeric;
  v_moq_max numeric;
  v_group_price numeric:=nullif(p_campaign->>'customer_unit_price_kes','')::numeric;
  v_opening timestamptz:=nullif(p_campaign->>'opening_at','')::timestamptz;
  v_closing timestamptz:=nullif(p_campaign->>'closing_at','')::timestamptz;
  v_dispatch date:=nullif(p_campaign->>'expected_dispatch_date','')::date;
  v_delivery date;
  v_primary_price numeric;
  v_type text;
  v_participants integer:=0;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;

  select *
  into v_product
  from public.seller_products
  where id=p_product_id and seller_id=v_uid
  for update;

  if not found then raise exception 'Seller product not found'; end if;

  -- New clients send independent switches. Legacy clients that still send
  -- fulfilment_type continue to work during deployment/cache rollover.
  v_local:=case
    when p_shipping ? 'local_available'
      then coalesce(nullif(p_shipping->>'local_available','')::boolean,true)
    when v_legacy_type in ('preorder','group_order')
      then false
    else true
  end;

  v_international:=case
    when p_shipping ? 'international_order_enabled'
      then coalesce(nullif(p_shipping->>'international_order_enabled','')::boolean,false)
    when v_legacy_type in ('preorder','group_order') or coalesce(p_shipping->>'origin_type','')='international'
      then true
    else false
  end;

  v_group:=case
    when p_campaign is not null and p_campaign ? 'enabled'
      then coalesce(nullif(p_campaign->>'enabled','')::boolean,false)
    when v_legacy_type='group_order' and p_campaign is not null
      then true
    else false
  end;

  v_moq:=case
    when p_shipping ? 'moq_enabled'
      then coalesce(nullif(p_shipping->>'moq_enabled','')::boolean,false)
    when v_group and p_campaign is not null and nullif(p_campaign->>'minimum_quantity','') is not null
      then true
    else false
  end;

  v_local_price:=coalesce(
    nullif(p_shipping->>'local_price_kes','')::numeric,
    case when v_local then v_product.price_kes else null end
  );
  v_international_price:=coalesce(
    nullif(p_shipping->>'international_price_kes','')::numeric,
    case when v_international then v_product.price_kes else null end
  );
  v_moq_min:=coalesce(
    nullif(p_shipping->>'moq_minimum_quantity','')::numeric,
    nullif(p_campaign->>'minimum_quantity','')::numeric
  );
  v_moq_max:=coalesce(
    nullif(p_shipping->>'moq_maximum_quantity','')::numeric,
    nullif(p_campaign->>'maximum_quantity','')::numeric
  );
  v_delivery:=coalesce(
    nullif(p_campaign->>'expected_delivery_date','')::date,
    nullif(p_campaign->>'expected_delivery_from','')::date,
    nullif(p_shipping->>'international_expected_delivery_date','')::date,
    nullif(p_shipping->>'expected_delivery_from','')::date,
    nullif(p_shipping->>'local_expected_delivery_date','')::date
  );

  if not v_local and not v_international then
    raise exception 'Choose at least Local availability or International order for this product';
  end if;

  if v_local then
    if v_local_price is null or v_local_price<0 then
      raise exception 'Enter the local selling price';
    end if;
  end if;

  if v_international then
    if v_international_price is null or v_international_price<0 then
      raise exception 'Enter the international item price';
    end if;
    if v_center_fee<0 then
      raise exception 'Enter a valid shipping fee to the LEOGO Distribution Center';
    end if;
    if nullif(btrim(coalesce(p_shipping->>'origin_country','')),'') is null then
      raise exception 'Enter the international origin country';
    end if;
    if (p_shipping ? 'international_order_enabled')
       and coalesce(
         nullif(p_shipping->>'international_expected_delivery_date','')::date,
         nullif(p_shipping->>'expected_delivery_from','')::date,
         nullif(p_campaign->>'expected_delivery_from','')::date
       ) is null then
      raise exception 'Choose the expected international delivery date';
    end if;
  end if;

  if v_moq then
    if coalesce(v_moq_min,0)<=0 then raise exception 'MOQ must be greater than zero'; end if;
    if v_moq_max is not null and v_moq_max<v_moq_min then
      raise exception 'Maximum MOQ quantity cannot be below the minimum MOQ';
    end if;
  end if;

  if v_group then
    if v_product.has_variants or exists(select 1 from public.seller_product_variants where product_id=v_product.id) then raise exception 'Use a single clearly identified item per Group Order; normal products may still have variants';end if;
    if v_moq_min is null or v_moq_min<1 or v_moq_min<>trunc(v_moq_min) or (v_moq_max is not null and v_moq_max<>trunc(v_moq_max)) then raise exception 'Group Order MOQ and maximum quantity must be positive whole units';end if;
    if not v_moq then raise exception 'Enable MOQ before sending this product to Group / Global Orders'; end if;
    if v_opening is null or v_closing is null then
      raise exception 'Set the Group Order payment opening and closing date/time';
    end if;
    if v_closing<=v_opening or v_closing<=now() then
      raise exception 'Group Order payment closing time must be after the opening time and in the future';
    end if;
    if coalesce(v_group_price,0)<=0 or v_group_price<>round(v_group_price,2) then
      raise exception 'Enter a positive Group Order customer price per unit (KSh, up to two decimals)';
    end if;
    if v_delivery is null then
      raise exception 'Choose the expected delivery date before sending the product to Group Orders';
    end if;
  end if;

  -- Save the independent product modes first. Legacy estimate fields remain
  -- available for backward compatibility, but customer local delivery fees are
  -- governed by the platform delivery-rate settings rather than Seller input.
  insert into public.product_shipping_profiles(
    product_id,seller_id,origin_type,origin_country,origin_county_region,origin_town_city,dispatch_details,
    same_town_min,same_town_max,same_town_unit,
    same_county_min,same_county_max,same_county_unit,
    inter_county_min,inter_county_max,inter_county_unit,
    international_min,international_max,international_unit,
    expected_dispatch_date,expected_delivery_from,expected_delivery_to,
    local_available,local_price_kes,local_expected_delivery_date,
    international_order_enabled,international_price_kes,international_shipping_fee_to_center_kes,
    distribution_center,international_expected_delivery_date,
    moq_enabled,moq_minimum_quantity,moq_maximum_quantity,
    updated_at
  )
  values(
    p_product_id,v_uid,
    case when v_international then 'international' else 'local' end,
    nullif(btrim(coalesce(p_shipping->>'origin_country','')),''),
    nullif(btrim(coalesce(p_shipping->>'origin_county_region','')),''),
    nullif(btrim(coalesce(p_shipping->>'origin_town_city','')),''),
    nullif(btrim(coalesce(p_shipping->>'dispatch_details','')),''),
    nullif(p_shipping->>'same_town_min','')::numeric,
    nullif(p_shipping->>'same_town_max','')::numeric,
    nullif(p_shipping->>'same_town_unit',''),
    nullif(p_shipping->>'same_county_min','')::numeric,
    nullif(p_shipping->>'same_county_max','')::numeric,
    nullif(p_shipping->>'same_county_unit',''),
    nullif(p_shipping->>'inter_county_min','')::numeric,
    nullif(p_shipping->>'inter_county_max','')::numeric,
    nullif(p_shipping->>'inter_county_unit',''),
    nullif(p_shipping->>'international_min','')::numeric,
    nullif(p_shipping->>'international_max','')::numeric,
    nullif(p_shipping->>'international_unit',''),
    v_dispatch,
    coalesce(
      nullif(p_shipping->>'international_expected_delivery_date','')::date,
      nullif(p_shipping->>'expected_delivery_from','')::date,
      nullif(p_shipping->>'local_expected_delivery_date','')::date
    ),
    null,
    v_local,v_local_price,
    coalesce(
      nullif(p_shipping->>'local_expected_delivery_date','')::date,
      case when v_local and not v_international then nullif(p_shipping->>'expected_delivery_from','')::date else null end
    ),
    v_international,v_international_price,v_center_fee,
    coalesce(nullif(btrim(coalesce(p_shipping->>'distribution_center','')),''),'LEOGO Distribution Center — Nairobi'),
    coalesce(
      nullif(p_shipping->>'international_expected_delivery_date','')::date,
      case when v_international then nullif(p_shipping->>'expected_delivery_from','')::date else null end,
      case when v_international then nullif(p_campaign->>'expected_delivery_from','')::date else null end
    ),
    v_moq,v_moq_min,v_moq_max,
    now()
  )
  on conflict(product_id) do update set
    origin_type=excluded.origin_type,
    origin_country=excluded.origin_country,
    origin_county_region=excluded.origin_county_region,
    origin_town_city=excluded.origin_town_city,
    dispatch_details=excluded.dispatch_details,
    same_town_min=coalesce(excluded.same_town_min,public.product_shipping_profiles.same_town_min),
    same_town_max=coalesce(excluded.same_town_max,public.product_shipping_profiles.same_town_max),
    same_town_unit=coalesce(excluded.same_town_unit,public.product_shipping_profiles.same_town_unit),
    same_county_min=coalesce(excluded.same_county_min,public.product_shipping_profiles.same_county_min),
    same_county_max=coalesce(excluded.same_county_max,public.product_shipping_profiles.same_county_max),
    same_county_unit=coalesce(excluded.same_county_unit,public.product_shipping_profiles.same_county_unit),
    inter_county_min=coalesce(excluded.inter_county_min,public.product_shipping_profiles.inter_county_min),
    inter_county_max=coalesce(excluded.inter_county_max,public.product_shipping_profiles.inter_county_max),
    inter_county_unit=coalesce(excluded.inter_county_unit,public.product_shipping_profiles.inter_county_unit),
    international_min=coalesce(excluded.international_min,public.product_shipping_profiles.international_min),
    international_max=coalesce(excluded.international_max,public.product_shipping_profiles.international_max),
    international_unit=coalesce(excluded.international_unit,public.product_shipping_profiles.international_unit),
    expected_dispatch_date=excluded.expected_dispatch_date,
    expected_delivery_from=excluded.expected_delivery_from,
    expected_delivery_to=excluded.expected_delivery_to,
    local_available=excluded.local_available,
    local_price_kes=excluded.local_price_kes,
    local_expected_delivery_date=excluded.local_expected_delivery_date,
    international_order_enabled=excluded.international_order_enabled,
    international_price_kes=excluded.international_price_kes,
    international_shipping_fee_to_center_kes=excluded.international_shipping_fee_to_center_kes,
    distribution_center=excluded.distribution_center,
    international_expected_delivery_date=excluded.international_expected_delivery_date,
    moq_enabled=excluded.moq_enabled,
    moq_minimum_quantity=excluded.moq_minimum_quantity,
    moq_maximum_quantity=excluded.moq_maximum_quantity,
    updated_at=now();

  select *
  into v_campaign
  from public.group_order_campaigns
  where product_id=p_product_id
    and status in (
      'collecting_orders','paused','moq_reached','order_confirmed',
      'seller_preparing','dispatched_origin','in_transit',
      'arrived_destination','at_sorting_center','out_for_delivery','ready_pickup'
    )
  order by created_at desc
  limit 1
  for update;

  if found then
    v_campaign_id:=v_campaign.id;
    select count(*)::integer into v_participants
    from public.group_order_participations
    where campaign_id=v_campaign.id;
  end if;

  if v_group then
    if v_campaign_id is null then
      insert into public.group_order_campaigns(
        campaign_reference,product_id,seller_id,
        minimum_quantity,maximum_quantity,customer_unit_price_kes,
        opening_at,closing_at,expected_dispatch_date,
        expected_delivery_from,expected_delivery_to,close_policy
      )
      values(
        private.group_campaign_reference(),p_product_id,v_uid,
        v_moq_min,v_moq_max,v_group_price,
        v_opening,v_closing,v_dispatch,
        v_delivery,null,
        coalesce(nullif(p_campaign->>'close_policy',''),'deadline')
      )
      returning id into v_campaign_id;
    else
      update public.group_order_campaigns
      set
        minimum_quantity=v_moq_min,
        maximum_quantity=v_moq_max,
        customer_unit_price_kes=v_group_price,
        opening_at=v_opening,
        closing_at=v_closing,
        expected_dispatch_date=v_dispatch,
        expected_delivery_from=v_delivery,
        expected_delivery_to=null,
        close_policy=coalesce(nullif(p_campaign->>'close_policy',''),'deadline'),
        updated_at=now()
      where id=v_campaign_id;
    end if;

    v_type:='group_order';
  else
    if v_campaign_id is not null then
      if v_participants>0 then
        raise exception 'Customers have already joined this Group Order. LEOGO Admin must close or cancel it before you remove the product from Group Orders.';
      end if;
      if v_campaign.status not in ('collecting_orders','paused') then
        raise exception 'This Group Order has already progressed. LEOGO Admin must close or cancel it before removal.';
      end if;

      update public.group_order_campaigns
      set status='cancelled',closed_at=now(),updated_at=now()
      where id=v_campaign_id;

      insert into public.group_order_shipment_events(
        campaign_id,status,event_note,actor_user_id,actor_role
      )
      values(
        v_campaign_id,'cancelled','Seller removed product from Group / Global Orders',v_uid,'seller'
      );
    end if;

    v_campaign_id:=null;
    v_type:=case when v_international and not v_local then 'preorder' else 'normal' end;
  end if;

  -- Keep the core price compatible with the already-stable ordinary checkout:
  -- Local price is primary when local stock exists; otherwise international
  -- landed price (item + freight to the Distribution Center) is primary.
  v_primary_price:=case
    when v_local then v_local_price
    when v_international then v_international_price+v_center_fee
    else v_product.price_kes
  end;

  update public.seller_products
  set fulfilment_type=v_type,
      updated_at=now()
  where id=p_product_id;

  if v_primary_price is distinct from v_product.price_kes then
    update public.seller_products
    set price_kes=v_primary_price,
        updated_at=now()
    where id=p_product_id;
  end if;

  return jsonb_build_object(
    'ok',true,
    'product_id',p_product_id,
    'fulfilment_type',v_type,
    'campaign_id',v_campaign_id,
    'local_available',v_local,
    'international_order_enabled',v_international,
    'moq_enabled',v_moq,
    'group_enabled',v_group
  );
end
$function$;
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

  if c.group_approval_status<>'approved' or c.approved_item_snapshot is null then raise exception 'Group Order is awaiting Admin publication approval';end if;
  if exists(select 1 from public.seller_products p where p.id=c.product_id and p.has_variants) or exists(select 1 from public.seller_product_variants where product_id=c.product_id) then raise exception 'This campaign item requires correction before joining';end if;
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
        and g.group_approval_status='approved'
        and g.approved_item_snapshot is not null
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
      and (p.fulfilment_type<>'group_order' or coalesce(ship.local_available,false) or go.id is not null)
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
        and g.group_approval_status='approved'
        and g.approved_item_snapshot is not null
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
      and (p.fulfilment_type<>'group_order' or coalesce(ship.local_available,false) or go.id is not null)
      and p.availability_status in ('available','out_of_stock')
      and c.is_active
      and c.code='alcoholic_leogo_bar'
  ) q;

  return v_result;
end
$function$;
CREATE OR REPLACE FUNCTION public.public_group_delivery_lead_days()
 RETURNS TABLE(campaign_id uuid, delivery_lead_days integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select id, delivery_lead_days
  from public.group_order_campaigns
  where delivery_lead_days is not null and group_approval_status='approved'
    and status in ('collecting_orders','moq_reached','paused');
$function$;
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
    'product_id',sp.id,'product_name',coalesce(c.approved_item_snapshot->>'name',sp.product_name),'main_image_path',coalesce(c.approved_item_snapshot->>'main_image_path',sp.main_image_path),'origin',coalesce(nullif(c.approved_item_snapshot->'origin','null'::jsonb),to_jsonb(ship)),
    'shipment_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at) from public.group_order_shipment_events e where e.campaign_id=c.id),'[]'::jsonb)) order by p.joined_at desc),'[]'::jsonb)
  into v_result from public.group_order_participations p join public.group_order_campaigns c on c.id=p.campaign_id join public.seller_products sp on sp.id=c.product_id left join public.product_shipping_profiles ship on ship.product_id=sp.id where p.customer_id=v_uid;
  return v_result;
end $function$;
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
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'campaign_reference',c.campaign_reference,'seller_id',c.seller_id,'seller_name',sa.business_name,'product_id',c.product_id,'product_name',coalesce(c.approved_item_snapshot->>'name',p.product_name),
    'group_approval_status',c.group_approval_status,'group_review_notes',c.group_review_notes,'product_approval_status',p.product_approval_status,'customer_unit_price_kes',c.customer_unit_price_kes,'delivery_lead_days',c.delivery_lead_days,'close_policy',c.close_policy,'closed_at',c.closed_at,
    'status',c.status,'minimum_quantity',c.minimum_quantity,'maximum_quantity',c.maximum_quantity,'quantity_committed',c.quantity_committed,'remaining_quantity',greatest(c.minimum_quantity-c.quantity_committed,0),
    'progress_percent',least(round(c.quantity_committed/nullif(c.minimum_quantity,0)*100,1),100),'participant_count',c.participant_count,'amount_committed_kes',c.amount_committed_kes,'amount_paid_kes',c.amount_paid_kes,
    'opening_at',c.opening_at,'closing_at',c.closing_at,'expected_dispatch_date',c.expected_dispatch_date,'expected_delivery_from',c.expected_delivery_from,'expected_delivery_to',c.expected_delivery_to,'refund_status',c.refund_status,
    'origin',coalesce(nullif(c.approved_item_snapshot->'origin','null'::jsonb),to_jsonb(s)),'participants',coalesce((select jsonb_agg(jsonb_build_object('id',gp.id,'customer_id',gp.customer_id,'customer_name',cp.full_name,'quantity',gp.quantity,'amount_kes',gp.amount_kes,'payment_method',gp.payment_method,'payment_reference',gp.payment_reference,'payment_status',gp.payment_status,'refund_status',gp.refund_status,'joined_at',gp.joined_at,'customer_confirmed_at',gp.customer_confirmed_at,'receiving_till',(select d.account_snapshot->>'till_number' from private.group_order_receipt_details d where d.participation_id=gp.id)) order by gp.joined_at) from public.group_order_participations gp left join public.customer_profiles cp on cp.user_id=gp.customer_id where gp.campaign_id=c.id),'[]'::jsonb),
    'shipment_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at) from public.group_order_shipment_events e where e.campaign_id=c.id),'[]'::jsonb)) order by c.updated_at desc),'[]'::jsonb)
  into v_result from public.group_order_campaigns c join public.seller_products p on p.id=c.product_id join public.seller_accounts sa on sa.user_id=c.seller_id left join public.product_shipping_profiles s on s.product_id=p.id;
  return v_result;
end $function$;
CREATE OR REPLACE FUNCTION public.seller_list_group_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=(select auth.uid()); v_result jsonb;
begin
  if v_uid is null then raise exception 'Sign in required'; end if;
  perform private.close_expired_group_campaigns();
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'campaign_reference',c.campaign_reference,'product_id',c.product_id,'product_name',coalesce(c.approved_item_snapshot->>'name',p.product_name),'status',c.status,
    'group_approval_status',c.group_approval_status,'group_review_notes',c.group_review_notes,'product_approval_status',p.product_approval_status,'delivery_lead_days',c.delivery_lead_days,
    'minimum_quantity',c.minimum_quantity,'maximum_quantity',c.maximum_quantity,'quantity_committed',c.quantity_committed,'quantity_remaining',greatest(c.minimum_quantity-c.quantity_committed,0),
    'progress_percent',least(round(c.quantity_committed/nullif(c.minimum_quantity,0)*100,1),100),'participant_count',c.participant_count,'amount_committed_kes',c.amount_committed_kes,'amount_paid_kes',c.amount_paid_kes,
    'opening_at',c.opening_at,'closing_at',c.closing_at,'expected_dispatch_date',c.expected_dispatch_date,'expected_delivery_from',c.expected_delivery_from,'expected_delivery_to',c.expected_delivery_to,
    'close_policy',c.close_policy,'refund_status',c.refund_status,'origin',coalesce(nullif(c.approved_item_snapshot->'origin','null'::jsonb),to_jsonb(s)),'shipment_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at) from public.group_order_shipment_events e where e.campaign_id=c.id),'[]'::jsonb)) order by c.updated_at desc),'[]'::jsonb)
  into v_result from public.group_order_campaigns c join public.seller_products p on p.id=c.product_id left join public.product_shipping_profiles s on s.product_id=p.id where c.seller_id=v_uid;
  return v_result;
end $function$;

-- All product, package, images/variant metadata, shipping, campaign and durations persist in one transaction.
create or replace function public.seller_save_product_and_fulfilment(p_product_id uuid,p_product jsonb,p_variants jsonb,p_shipping jsonb,p_campaign jsonb,p_zone_minutes jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=auth.uid();v_product_id uuid;r jsonb;sh jsonb;v_group boolean:=coalesce((p_campaign->>'enabled')::boolean,false);c public.group_order_campaigns%rowtype;v_days integer;
begin
 if v_uid is null or not exists(select 1 from public.seller_accounts where user_id=v_uid and application_status='approved') then raise exception 'Approved Seller account required';end if;
 if jsonb_typeof(p_shipping) is distinct from 'object' or jsonb_typeof(p_campaign) is distinct from 'object' or jsonb_typeof(p_zone_minutes) is distinct from 'object' then raise exception 'Product selling and delivery settings must be supplied together';end if;
 if p_product_id is not null then
   perform 1 from public.seller_products where id=p_product_id and seller_id=v_uid for update;
   if not found then raise exception 'Product not found';end if;
   select * into c from public.group_order_campaigns where product_id=p_product_id and private.group_campaign_is_active(status) order by created_at desc limit 1 for update;
   if found then
     if exists(select 1 from public.group_order_participations where campaign_id=c.id) then raise exception 'This Group Order has customer commitments. The purchased item is locked; use the Group Orders dashboard or contact LEOGO Admin';end if;
     if not v_group then perform public.seller_remove_product_from_group(p_product_id);end if;
   end if;
 end if;
 if v_group then
   if coalesce((p_product->>'has_variants')::boolean,false) or jsonb_array_length(coalesce(p_variants,'[]'::jsonb))>0 then raise exception 'Use a single clearly identified item per Group Order; normal variant products remain available';end if;
   v_days:=(p_campaign->>'delivery_lead_days')::integer;
   if v_days is null or v_days not between 1 and 365 then raise exception 'Enter estimated Group Order delivery days (1–365)';end if;
 end if;
 -- Compatibility date is derived from the existing duration, not a new seller-entered date.
 if v_group and coalesce((p_shipping->>'international_order_enabled')::boolean,false) and nullif(p_shipping->>'international_expected_delivery_date','') is null and nullif(p_campaign->>'expected_delivery_date','') is not null then
   p_shipping:=p_shipping||jsonb_build_object('international_expected_delivery_date',p_campaign->>'expected_delivery_date');
 elsif not v_group and coalesce((p_shipping->>'international_order_enabled')::boolean,false) and nullif(p_shipping->>'international_expected_delivery_date','') is null and nullif(p_shipping->>'international_delivery_minutes','') is not null then
   p_shipping:=p_shipping||jsonb_build_object('international_expected_delivery_date',(now() at time zone 'Africa/Nairobi')::date+ceil((p_shipping->>'international_delivery_minutes')::numeric/1440)::integer);
 end if;
 r:=public.seller_save_product_with_variants(p_product_id,p_product,p_variants);
 v_product_id:=(r->>'product_id')::uuid;
 sh:=public.seller_save_product_shipping(v_product_id,p_shipping,p_campaign);
 perform public.seller_save_product_delivery_durations(v_product_id,
   case when coalesce((p_shipping->>'local_available')::boolean,false) then (p_shipping->>'local_delivery_minutes')::integer end,
   case when coalesce((p_shipping->>'international_order_enabled')::boolean,false) then (p_shipping->>'international_delivery_minutes')::integer end);
 perform public.seller_save_product_zone_durations(v_product_id,p_zone_minutes);
 if v_group then
   perform public.seller_set_group_delivery_lead_days(v_product_id,v_days);
   update public.group_order_campaigns set group_approval_status='pending',group_reviewed_by=null,group_reviewed_at=null,group_review_notes=null,approved_item_snapshot=null,updated_at=now() where id=(sh->>'campaign_id')::uuid and group_approval_status in('rejected','changes_requested');
   select * into c from public.group_order_campaigns where id=(sh->>'campaign_id')::uuid;
   return r||jsonb_build_object('campaign_id',c.id,'group_approval_status',c.group_approval_status);
 end if;
 return r||jsonb_build_object('campaign_id',null,'group_approval_status',null);
end$$;
revoke all on function public.seller_save_product_and_fulfilment(uuid,jsonb,jsonb,jsonb,jsonb,jsonb) from public,anon;
grant execute on function public.seller_save_product_and_fulfilment(uuid,jsonb,jsonb,jsonb,jsonb,jsonb) to authenticated;
