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
   perform private.require_active_partner_subscription(pr.seller_id,'seller');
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
