-- Public availability is deliberately false until separate launch approval.
-- The production launch lock still revokes all Weekend Shopping transaction RPCs.
create or replace function public.public_weekend_shopping_available()
returns boolean language sql stable security invoker set search_path='' as $$ select false $$;
revoke all on function public.public_weekend_shopping_available() from public,anon,authenticated;
grant execute on function public.public_weekend_shopping_available() to anon,authenticated;
-- Customer quote must not expose seller cost or internal markup.
create or replace function public.customer_refresh_weekend_price(p_cycle_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare q jsonb; safe_items jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.weekend_shopping_cycles c join public.weekend_shopping_plans p on p.id=c.plan_id where c.id=p_cycle_id and p.customer_id=auth.uid()) then raise exception 'Shopping cycle unavailable';end if;
 q:=private.weekend_refresh_price(p_cycle_id);
 select coalesce(jsonb_agg(x-'seller_unit_kes'),'[]'::jsonb) into safe_items from jsonb_array_elements(q->'items') x;
 return jsonb_set(q,'{items}',safe_items);
end $$;
-- Raw seller unit prices stay in private quote history and the existing Admin pipeline.
revoke select on public.weekend_shopping_items from public,anon,authenticated;
