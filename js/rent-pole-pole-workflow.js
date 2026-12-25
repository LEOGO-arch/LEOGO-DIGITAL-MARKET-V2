// Customer actions never mark money received or transfer money.
(() => {
 'use strict';
 const db=window.leogoAuth?.client;
 if(!db)return;
 const advanceStagingOnly=location.hostname==='leogo-phase1-staging.vincentozzomondi1997.chatgpt.site';
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const host=document.getElementById('walletTabRent');
 if(!host)return;
 const content=document.createElement('section');content.id='rentWorkflowDetails';host.append(content);
 const notice=document.createElement('p');notice.setAttribute('role','status');content.before(notice);
 const destinationIsUsable=d=>d?.account_type==='mpesa_till'&&/^\d{5,12}$/.test(d.till_number||'')
  ||d?.account_type==='mpesa_paybill'&&/^\d{5,12}$/.test(d.paybill_number||'')&&!!d.account_number;
 let renderEpoch=0;
 const show=async()=>{const epoch=++renderEpoch;content.replaceChildren();
  const user=(await db.auth.getUser()).data?.user;
  if(epoch!==renderEpoch)return;if(!user){content.textContent='Sign in to view rent plans.';return;}
  const {data:apps,error}=await db.from('rent_installment_applications').select('id,estate,county,sub_county,landlord_account,landlord_name,status,monthly_rent,payment_frequency,customer_accepted_at,plan_starts_on,approved_terms_snapshot').eq('customer_id',user.id).order('created_at',{ascending:false}).limit(20);
  if(epoch!==renderEpoch)return;
  if(error){content.textContent='Plan details are unavailable until the workflow database update is deployed.';return;}
  const ids=apps.map(a=>a.id);
  if(!ids.length){content.innerHTML='';return;}
  const payment=window.leogoPayments;
  const destinations=new Map(await Promise.all(apps.map(async a=>{const result=await db.rpc('rent_customer_payment_destination',{p_application:a.id});return [a.id,result.error?null:result.data];})));
  const [schedule,claims,changes,settlements,counties,subcounties,enabledCounties]=await Promise.all([
   db.from('rent_payment_schedule').select('id,application_id,category,due_on,amount').in('application_id',ids).order('due_on'),
   db.from('rent_payment_claims').select('application_id,schedule_id,amount,status,transaction_reference,verified_at').in('application_id',ids),
   db.from('rent_change_requests').select('application_id,status,reason,created_at').in('application_id',ids).order('created_at',{ascending:false}),
   db.from('rent_landlord_settlements').select('application_id,amount,settled_on').in('application_id',ids),
   db.from('kenya_counties').select('code,name').eq('is_active',true).order('name'),
   db.from('kenya_subcounties').select('code,county_code,name').eq('is_active',true).order('name'),
   db.rpc('rent_available_counties')
  ]);
  if([schedule,claims,changes,settlements].some(r=>r.error)){content.textContent='Plan or staging-simulation records are temporarily unavailable.';return;}
  if(epoch!==renderEpoch||(await db.auth.getUser()).data?.user?.id!==user.id||epoch!==renderEpoch)return;
  content.innerHTML=apps.map(a=>{
   const entries=(schedule.data||[]).filter(s=>s.application_id===a.id);
   const paid=(claims.data||[]).filter(c=>c.application_id===a.id);
   const released=(settlements.data||[]).filter(s=>s.application_id===a.id).reduce((n,s)=>n+Number(s.amount),0);
   const pending=(changes.data||[]).some(r=>r.application_id===a.id&&r.status==='pending');
   const availableCodes=new Set((enabledCounties.data||[]).map(c=>c.code));
   const paymentDestination=destinations.get(a.id),canPay=destinationIsUsable(paymentDestination),provider=paymentDestination?.account_type==='mpesa_paybill'?'M-Pesa Paybill':'M-Pesa Till';
   return `<article class="rent-application-item" data-rent-app="${esc(a.id)}"><h4>${esc(a.estate)} • ${esc(a.status.replaceAll('_',' '))}</h4>
    
    ${advanceStagingOnly?'<details><summary><strong>LEOGO Rent Advance Terms &amp; Agreement — V1.0 draft</strong></summary><p>Development simulation only. No binding loan, real disbursement or landlord payment is created.</p><p>Eligibility: at least 12 months membership, two matured rent periods fully paid on time, no overdue unpaid rent, verified landlord and accepted rent plan, and manual Admin approval.</p><p>Any future authorized offer must disclose the lender identity, principal, interest, fees, taxes, repayment schedule, total payable and default terms before separate electronic acceptance.</p><p>Advances are tracked separately from savings. Verified repayments reduce the advance balance. Default does not authorize eviction, seizure, harassment or unauthorized savings deductions. Customers retain privacy, complaint and statutory rights.</p></details>':''}
    <p>Monthly rent: KSh ${Number(a.monthly_rent).toLocaleString('en-KE')} • ${esc(a.payment_frequency)}. Landlord payouts confirmed: KSh ${released.toLocaleString('en-KE')}.</p>
    <p>${pending?'A change request awaits review. Further settlement is paused.':'Only LEOGO-admin-verified payment receipts count toward your schedule.'}</p>
    ${a.status==='active'?`<div class="rent-payment-destination"><strong>Pay LEOGO for rent instalments</strong><p>Use only the dedicated LEOGO rent collection account displayed below. Never send an instalment to an unverified landlord account.</p><div data-rent-payment-guide="${esc(a.id)}"></div>${canPay?'':'<p role="status">Rent collection is currently unavailable. Do not send money. Contact LEOGO about any payment already sent.</p>'}</div>`:''}
    ${a.status==='verified'&&a.approved_terms_snapshot?`<p><strong>Approved terms:</strong> ${esc(a.approved_terms_snapshot.terms)}</p><p>Landlord: ${esc(a.approved_terms_snapshot.landlord_name)} • Verified destination: ${esc(a.approved_terms_snapshot.destination)} • Deposit KSh ${Number(a.approved_terms_snapshot.deposit_amount).toLocaleString('en-KE')}</p><ul>${(a.approved_terms_snapshot.schedule||[]).map(s=>`<li>${esc(s.category)} • ${esc(s.due_on)} • KSh ${Number(s.amount).toLocaleString('en-KE')}</li>`).join('')}</ul><button type="button" data-rent-accept="${esc(a.id)}" ${a.customer_accepted_at?'disabled':''}>${a.customer_accepted_at?'Terms accepted; awaiting activation':'Accept approved 12-month schedule'}</button>`:''}
    <details><summary>Payment schedule and receipts</summary>${entries.length?entries.map(s=>{
     const verified=paid.filter(c=>c.schedule_id===s.id&&c.status==='verified').reduce((n,c)=>n+Number(c.amount),0);
     const reserved=paid.filter(c=>c.schedule_id===s.id&&c.status==='submitted').reduce((n,c)=>n+Number(c.amount),0);
     return `<div class="rent-application-item"><strong>${esc(s.category)} • ${esc(s.due_on)} • KSh ${Number(s.amount).toLocaleString('en-KE')}</strong><span>Verified: KSh ${verified.toLocaleString('en-KE')}</span>
      ${a.status==='active'&&!pending&&canPay&&Number(s.amount)>verified+reserved?`<form data-rent-claim="${esc(a.id)}"><input type="hidden" name="schedule_id" value="${esc(s.id)}"><input type="hidden" name="provider" value="${esc(provider)}"><input type="hidden" name="receiving_destination" value="${esc(paymentDestination.destination)}"><label>M-Pesa transaction code<input name="transaction_reference" required minlength="10" maxlength="10" pattern="[A-Za-z0-9]{10}" placeholder="Enter your genuine 10-character code"></label><label>Amount paid (KSh)<input name="amount" type="number" min="0.01" step="0.01" max="${Math.max(0,Number(s.amount)-verified-reserved)}" required></label><label>Payment date<input name="paid_on" type="date" required></label><button type="submit">Submit M-Pesa payment for verification</button></form>`:''}
      ${paid.filter(c=>c.schedule_id===s.id).map(c=>`<small>${esc(c.transaction_reference)}: ${esc(c.status)}</small>`).join('')}</div>`;
    }).join(''):'Not yet approved.'}</details>
    <details><summary>Request location or landlord detail changes</summary><form data-rent-change="${esc(a.id)}"><p>Enter only fields to change. The landlord must be reverified before settlement resumes.</p>
    <label>County<select name="proposed_county" data-current-county="${esc(a.county)}"><option value="">Keep existing county</option>${(counties.data||[]).filter(c=>availableCodes.has(c.code)).map(c=>`<option value="${esc(c.code)}">${esc(c.name)}</option>`).join('')}</select></label><label>Sub-county<select name="proposed_sub_county"><option value="">Keep existing sub-county</option>${(subcounties.data||[]).map(c=>`<option value="${esc(c.code)}" data-county="${esc(c.county_code)}" ${c.county_code===a.county?'':'hidden disabled'}>${esc(c.name)}</option>`).join('')}</select></label>
    <label>Estate<input name="proposed_estate" maxlength="150" placeholder="${esc(a.estate)}"></label><label>Location pin<input name="proposed_map_pin" maxlength="400"></label>
    <label>Landlord name<input name="proposed_landlord_name" maxlength="150" placeholder="${esc(a.landlord_name||'')}"></label><label>Landlord payment account<input name="proposed_landlord_account" maxlength="180" placeholder="${esc(a.landlord_account||'')}"></label>
    <label>Reason<input name="reason" required minlength="5" maxlength="1000"></label><button type="submit" ${pending?'disabled':''}>${pending?'Change pending':'Request change'}</button></form></details></article>`;
  }).join('');
  content.querySelectorAll('[data-rent-payment-guide]').forEach(el=>{const d=destinations.get(el.dataset.rentPaymentGuide);if(destinationIsUsable(d)&&payment?.renderInstructions)payment.renderInstructions(el,d,'LEOGO Rent Instalment Payment Instructions');});
 };
 content.addEventListener('change',e=>{const county=e.target.closest('select[name=proposed_county]');if(!county)return;const sub=county.form.elements.proposed_sub_county;sub.value='';sub.required=!!county.value&&county.value!==county.dataset.currentCounty;for(const option of sub.options){if(!option.value)continue;option.hidden=option.dataset.county!==(county.value||county.dataset.currentCounty);option.disabled=option.hidden;}});
 content.addEventListener('click',async e=>{
  const btn=e.target.closest('[data-rent-accept]');if(!btn)return;
  if(!confirm('Accept the approved schedule and terms displayed for this application?'))return;
  btn.disabled=true;const {error}=await db.rpc('rent_accept_terms',{p_application:btn.dataset.rentAccept});
  notice.textContent=error?error.message:'Terms accepted; LEOGO Admin can now activate the plan.';await show();
 });
 content.addEventListener('submit',async e=>{
  const form=e.target.closest('[data-rent-change],[data-rent-claim]');if(!form)return;e.preventDefault();
  const fd=new FormData(form),claim=form.hasAttribute('data-rent-claim');
  if(claim){const result=await db.rpc('rent_customer_payment_destination',{p_application:form.dataset.rentClaim});if(!destinationIsUsable(result?.data)||result.data.destination!==fd.get('receiving_destination')){notice.textContent='Rent receiving details changed or collection is unavailable. Contact LEOGO about any payment already sent.';return;}}
  const record=Object.fromEntries([...fd.entries()].filter(([k,v])=>String(v).trim()).map(([k,v])=>[k,String(v).trim()]));
  const app=form.dataset.rentChange||form.dataset.rentClaim;
  record.application_id=app;
  if(claim)record.amount=Number(record.amount);
  const {data:{user}}=await db.auth.getUser();if(!user){notice.textContent='Sign in first.';return;}
  record.customer_id=user.id;const button=form.querySelector('[type=submit]');button.disabled=true;
  const {error}=await db.from(claim?'rent_payment_claims':'rent_change_requests').insert(record);
  notice.textContent=error?error.message:claim?'Receipt submitted for independent payment verification.':'Change requested; LEOGO will reverify the details.';
  if(!error)await show();else button.disabled=false;
 });
 document.querySelector('[data-wallet-tab="rent"]')?.addEventListener('click',show);
 document.addEventListener('leogo:authchange',show);
 show();
})();
