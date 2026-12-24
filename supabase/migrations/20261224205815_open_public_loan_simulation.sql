CREATE OR REPLACE FUNCTION private.limit_production_loan_simulation_offer()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_s public.wallet_loan_settings%rowtype;
  v_type text:=new.snapshot->>'loan_type';
begin
  -- Production public testing is restricted by product switches, not QA account IDs.
  -- This function permits only the existing non-spendable simulation workflow.
  if new.rent_application_id is not null
     or v_type is null or v_type not in ('savings_history','asset_secured')
     or new.snapshot->'simulation_only' is distinct from 'true'::jsonb
     or new.application_id is null then
    raise exception 'Only Saving-History and Asset Loan test offers are available';
  end if;
  select * into v_s from public.wallet_loan_settings where id=1 for share;
  if not found or (v_type='savings_history' and not coalesce(v_s.applications_enabled,false))
    or (v_type='asset_secured' and not coalesce(v_s.asset_applications_enabled,false)) then
    raise exception 'Loan service currently not available';
  end if;
  if not exists (
    select 1 from public.wallet_loan_applications a where a.id=new.application_id
      and a.user_id=new.user_id and a.loan_type=v_type
      and a.application_status in ('pending','under_review')
      and a.application_agreement_version='1.0-application-preview'
      and a.application_agreement_accepted_at is not null
      and char_length(btrim(coalesce(a.applicant_agreement_name,''))) between 2 and 150
  ) then
    raise exception 'A valid acknowledged test loan application is required';
  end if;
  return new;
end
$function$;
revoke all on function private.limit_production_loan_simulation_offer() from public,anon,authenticated;

-- Bootstrap only absent published simulation terms using repository V1.0 test terms.
-- Do not overwrite an administrator-published version or impersonate an administrator.
insert into private.loan_simulation_terms(product,version,body,published_at)
select 'master','1.0-public-test',$terms$LEOGO Digital Market operates this development preview. An application, offer, acceptance, simulated balance or certificate creates no credit contract, payment obligation or right to receive money. No lender is represented as verified or licensed in this preview. Use only synthetic identities, evidence and assets in test sessions.

Master terms

1. **Eligibility and obligations.** Applicants must meet the product's identity, legal capacity, membership, affordability and eligibility checks. Information must be accurate and current. LEOGO reviews the application and may request clarification or decline it. A completed application does not guarantee approval.
2. **Individual offer.** The offer records the product, principal, interest method and amount, fees, any applicable taxes, net proceeds, total cost and amount payable, repayment schedule, grace period and any applicable late charges. Actual credit requires those disclosures and verified lender details before acceptance. LEOGO will not infer rates, taxes or other charges from a sample agreement.
3. **Offer and acceptance.** Approval creates an offer. The customer can review, accept or decline it before expiry. The authenticated decision binds the selected offer and its published terms versions to a server timestamp. A revised offer requires a new decision. The customer can retain the accepted document.
4. **Disbursement and repayment.** Simulation events affect a separate test balance. No spendable wallet entry or landlord transfer is created. For any future live product, the authorized lender must disclose the receiving destination and official repayment method, and reconcile verified payments against the disclosed schedule.
5. **Early and partial repayment.** Apply only the terms disclosed in the offer and permitted by applicable law. Show how credits affect the balance and identify any lawful charge before collection. Simulated payments cannot exceed the outstanding test balance.
6. **Grace period and default.** Grace and late-charge settings come from the individual offer. Before recovery, provide a clear account of the balance, the missed obligation, how to correct it and where to dispute it. No automatic asset sale, threats, harassment, public disclosure or contact with unrelated people.
7. **Privacy and security.** Limit identity, financial and collateral data to the purposes for which it is lawfully processed. Restrict access to the borrower and authorized reviewers as needed. Protect documents, record access and honor applicable data rights and retention obligations.
8. **Complaints and disputes.** Use the official LEOGO support channel to raise errors, disputed payments or custody concerns. Provide a complaint reference and a written response. Preserve access to competent regulators, dispute mechanisms and courts under Kenyan law.
9. **Changes, termination and law.** New terms apply to new offers. Retain previous accepted versions. Closing a service does not erase existing rights, records or lawful obligations. Kenyan law applies, including applicable consumer, credit, data-protection and secured-transactions requirements.$terms$,clock_timestamp()
where not exists (select 1 from private.loan_simulation_terms t where t.product='master' and t.published_at is not null)
on conflict(product,version) do nothing;

insert into private.loan_simulation_terms(product,version,body,published_at)
select 'savings_history','1.0-public-test',$terms$Use verified savings and membership history, current product eligibility, affordability and configured lending limits. The approved offer records the applicable term and charges. Savings are not automatically pledged or debited by this simulation.$terms$,clock_timestamp()
where not exists (select 1 from private.loan_simulation_terms t where t.product='savings_history' and t.published_at is not null)
on conflict(product,version) do nothing;

insert into private.loan_simulation_terms(product,version,body,published_at)
select 'asset_secured','1.0-public-test',$terms$Require proof of ownership and the configured photographs. The assigned Pickup Station records receipt, physical inspection, condition, valuation and secure storage. The approved amount cannot exceed the configured loan-to-value and application limits. The simulation may record clearance only after the full test balance is settled. It does not tell Pickup Station staff to release or sell an actual asset.

A future live recovery requires a documented administrative and legal review, any required notices and opportunity to redeem or dispute, and a lawful disposition. Account for sale proceeds and permitted costs, refund surplus to the entitled party, and record any remaining balance. Release the asset with handover evidence once the debt is settled and custody release is authorized.$terms$,clock_timestamp()
where not exists (select 1 from private.loan_simulation_terms t where t.product='asset_secured' and t.published_at is not null)
on conflict(product,version) do nothing;
