-- Portal read models for the isolated Wallet loan simulation.
create function private.wallet_loan_simulation_portal_record(p_offer private.wallet_loan_simulation_offers)
returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object(
    'id',p_offer.id,'snapshot',p_offer.snapshot,'decision',p_offer.decision,
    'decided_at',p_offer.decided_at,'expires_at',p_offer.expires_at,
    'started_at',e.started_at,
    'due_date',case when e.started_at is not null then
      (e.started_at at time zone 'Africa/Nairobi')::date + (p_offer.snapshot->>'term_days')::integer end,
    'remaining_kes',case when e.started_at is not null then
      (p_offer.snapshot->>'total_due_kes')::numeric-e.repaid end
  )
  from (
    select min(recorded_at) filter(where kind='start') started_at,
      coalesce(sum(amount_kes) filter(where kind='repayment'),0) repaid
    from private.wallet_loan_simulation_events where offer_id=p_offer.id
  ) e;
$$;

create or replace function public.customer_list_wallet_loan_simulation_offers()
returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(private.wallet_loan_simulation_portal_record(o) order by o.created_at desc),'[]'::jsonb)
  from private.wallet_loan_simulation_offers o where o.user_id=(select auth.uid());
$$;

create function public.admin_list_loan_simulation_agreements()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if not private.is_leogo_super_admin() then raise exception 'Super Admin access required'; end if;
  return jsonb_build_object(
    'terms',(select coalesce(jsonb_agg(to_jsonb(t) order by t.product,t.published_at desc nulls first),'[]'::jsonb)
      from private.loan_simulation_terms t),
    'offers',(select coalesce(jsonb_agg(private.wallet_loan_simulation_portal_record(o) order by o.created_at desc),'[]'::jsonb)
      from private.wallet_loan_simulation_offers o)
  );
end;
$$;

revoke all on function private.wallet_loan_simulation_portal_record(private.wallet_loan_simulation_offers) from public,anon,authenticated;
revoke all on function public.admin_list_loan_simulation_agreements() from public,anon;
grant execute on function public.admin_list_loan_simulation_agreements() to authenticated;
