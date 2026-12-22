-- Show only county-level dispatch information on currently public marketplace rows.
-- Keep the existing catalogue's approval, access and subscription conditions unchanged.
do $patch$
declare
  v_def text;
  v_anchor constant text := $anchor$      'seller_name',s.business_name,$anchor$;
  v_extra constant text := $extra$
      'dispatch_county',(select c.name from public.product_delivery_packages d join public.kenya_counties c on c.code=d.county_code where d.product_id=p.id and c.is_active),
      'seller_registered_county',(select c.name from public.kenya_counties c where c.is_active and (c.code=s.county_code or lower(btrim(c.name))=lower(btrim(s.county))) order by (c.code=s.county_code) desc nulls last,c.code limit 1),$extra$;
begin
  select pg_get_functiondef('public.customer_marketplace_catalogue()'::regprocedure) into v_def;
  if v_def is null or position(v_anchor in v_def)=0 or
     (length(v_def)-length(replace(v_def,v_anchor,'')))/length(v_anchor)<>1 then
    raise exception 'Marketplace catalogue anchor changed; review before applying dispatch display';
  end if;
  if position('''dispatch_county''' in v_def)>0 or position('''seller_registered_county''' in v_def)>0 then
    raise exception 'Marketplace catalogue already has dispatch fields; review before applying';
  end if;
  execute replace(v_def,v_anchor,v_anchor||v_extra);
end $patch$;
