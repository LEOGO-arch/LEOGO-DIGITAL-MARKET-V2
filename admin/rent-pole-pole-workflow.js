// Manual verification console; actions record externally completed transactions only.
(() => {
 'use strict';
 const db=window.leogoAdminDb,root=document.getElementById('adminRentPolePole');
 const gate=window.leogoProtectedAdmin, permissions=['approvals.read'];
 if(!db||!root)return;
 const advanceStagingOnly=location.hostname==='leogo-phase1-staging.vincentozzomondi1997.chatgpt.site';
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const box=document.createElement('div');box.id='rentAdminWorkflow';root.append(box);
 const controls=document.createElement('section');controls.id='rentOperatingControls';box.before(controls);
 const loadControls=async(token)=>{
  const result=await db.rpc('admin_rent_operating_state');
  if(!gate.current(token,permissions))return;
  if(result.error||!result.data){controls.replaceChildren();return;}
  const d=result.data,c=d.control;
  controls.innerHTML=`<h4>Rent operating controls (Super Admin)</h4><p>Applications open only in enabled counties. Collection stays paused until a verified custody arrangement and dedicated M-Pesa account are recorded.</p>
  <form data-rent-control="county"><label>County <select required name="county">${d.counties.map(k=>`<option value="${esc(k.code)}">${esc(k.name)} — ${k.enabled?'Enabled':'Paused'}</option>`).join('')}</select></label><label>Availability <select name="enabled"><option value="false">Pause</option><option value="true">Enable applications</option></select></label><button>Save county availability</button></form>
  <form data-rent-control="collection"><p>Current collection: <strong>${c.collections_enabled?'Enabled':'Paused'}</strong></p><label>Dedicated M-Pesa receiving account<select name="account"><option value="">Choose an account</option>${d.accounts.map(a=>`<option value="${esc(a.id)}" ${a.id===c.payment_account_id?'selected':''}>${esc(a.display_name)} — ${esc(a.account_type)}</option>`).join('')}</select></label><label>Verified signed custody/collection agreement reference<input name="reference" maxlength="200" value="${esc(c.custody_reference||'')}"></label><label>Collection state<select name="enabled"><option value="false" ${!c.collections_enabled?'selected':''}>Pause collections</option><option value="true" ${c.collections_enabled?'selected':''}>Enable collections</option></select></label><button>Save collection control</button></form>`;
 };
 controls.addEventListener('submit',async e=>{const f=e.target.closest('[data-rent-control]');if(!f)return;e.preventDefault();const token=gate.capture(permissions);if(!token)return;const v=Object.fromEntries(new FormData(f));if(!confirm('Confirm rent operating setting? No funds will be transferred.'))return;const result=f.dataset.rentControl==='county'?await db.rpc('admin_set_rent_county',{p_county:v.county,p_enabled:v.enabled==='true'}):await db.rpc('admin_set_rent_collection',{p_enabled:v.enabled==='true',p_account:v.account||null,p_custody_reference:v.reference||null});if(!gate.current(token,permissions))return;note.textContent=result.error?result.error.message:'Rent operating setting saved.';if(!result.error)await loadControls(token);});
 const note=document.createElement('p');note.setAttribute('role','status');box.before(note);
 const action=async(id,name,payload={})=>{
  const {error}=await db.rpc('rent_admin_action',{p_application:id,p_action:name,p_payload:payload});
  note.textContent=error?'Action failed: '+error.message:'Action recorded. Verify external evidence and audit trail.';
  if(!error)await load({preserveConfirmation:true});
 };
 const load=async({preserveConfirmation=false}={})=>{
  const token=gate?.capture(permissions);if(!token)return;
  if(!preserveConfirmation)note.textContent='Loading rent workflow…';
  await loadControls(token);if(!gate.current(token,permissions))return;
  const {data:apps,error}=await db.from('rent_installment_applications').select('id,full_name,estate,status,landlord_name,landlord_account,verified_account_snapshot,landlord_verified_at,customer_accepted_at,plan_starts_on,monthly_rent,deposit_amount,payment_frequency,identity_verified_at').order('created_at',{ascending:false}).limit(80);
  if(!gate.current(token,permissions))return;
  if(error){note.textContent='Workflow unavailable: '+error.message;return;}
  const ids=apps.map(a=>a.id);if(!ids.length){box.textContent='No applications yet.';if(!preserveConfirmation)note.textContent='Rent workflow up to date.';return;}
  const [requests,claims,settlements]=await Promise.all([
   db.from('rent_change_requests').select('id,application_id,status,reason,proposed_county,proposed_sub_county,proposed_estate,proposed_map_pin,proposed_landlord_name,proposed_landlord_account').in('application_id',ids).eq('status','pending'),
   db.from('rent_payment_claims').select('id,application_id,amount,provider,transaction_reference,paid_on,status,receiving_destination').in('application_id',ids).eq('status','submitted'),
   db.from('rent_landlord_settlements').select('application_id,amount').in('application_id',ids)
  ]);
  if(!gate.current(token,permissions))return;
  if([requests,claims,settlements].some(r=>r.error)){note.textContent='Cannot read rent workflow or staging simulation records. Check admin permissions.';return;}
  box.innerHTML=apps.map(a=>{
   const req=(requests.data||[]).filter(r=>r.application_id===a.id);
   const receipts=(claims.data||[]).filter(c=>c.application_id===a.id);
   const paidOut=(settlements.data||[]).filter(s=>s.application_id===a.id).reduce((n,s)=>n+Number(s.amount),0);
   return `<details class="rent-application-item" data-app="${esc(a.id)}"><summary><strong>${esc(a.full_name)} • ${esc(a.estate)}</strong> • ${esc(a.status)} • ${esc(a.payment_frequency)}</summary>
    <p>Rent KSh ${Number(a.monthly_rent).toLocaleString('en-KE')} per month; deposit KSh ${Number(a.deposit_amount).toLocaleString('en-KE')}. Confirmed external payouts: KSh ${paidOut.toLocaleString('en-KE')}.</p>
    <p>Landlord: ${esc(a.landlord_name||'Not verified')} • Destination: ${esc(a.landlord_account||'Not provided')} • ${a.landlord_verified_at?'Verified':'UNVERIFIED'}. Customer acceptance: ${a.customer_accepted_at?'Yes':'No'}.</p>
    ${advanceStagingOnly?'<p>Rent Advance staging offers and repayments are managed in Loan Management. No actual landlord advance is sent.</p>':''}
    ${req.map(r=>`<div class="rent-application-item"><b>Amendment request</b><p>${esc(r.reason)}</p><p>${['proposed_county','proposed_sub_county','proposed_estate','proposed_map_pin','proposed_landlord_name','proposed_landlord_account'].filter(k=>r[k]).map(k=>`${esc(k.replace('proposed_',''))}: ${esc(r[k])}`).join(' • ')}</p><button data-action="apply_change" data-request="${esc(r.id)}">Apply and require reverification</button><button data-action="reject_change" data-request="${esc(r.id)}">Reject change</button></div>`).join('')}
    ${a.status==='under_review'||a.status==='suspended'?`<form data-action="verify_landlord"><h4>Verify landlord and exact payment destination</h4><label>Verified landlord name<input name="landlord_name" required minlength="2" value="${esc(a.landlord_name||'')}"></label><label>Verified payment destination<input name="account" required minlength="5" value="${esc(a.landlord_account||'')}"></label><label><input name="identity_verified" type="checkbox" value="true" required> I reviewed the applicant’s actual ID/passport and private photograph, and verified the landlord destination.</label><button type="submit">Record verification</button></form>`:''}
    ${a.status==='under_review'&&a.landlord_verified_at?`<form data-action="approve"><label>First due date<input type="date" name="starts_on" value="${esc(a.plan_starts_on||'')}" required></label><button type="submit">Issue 12-month instalment schedule</button></form>`:''}
    ${a.status==='verified'?`<button data-action="activate" ${a.customer_accepted_at?'':'disabled'}>Activate customer-accepted plan</button>`:''}
    ${receipts.map(c=>`<div class="rent-application-item"><p>Unverified claim: ${esc(c.provider)} ${esc(c.transaction_reference)} • KSh ${Number(c.amount).toLocaleString('en-KE')} • ${esc(c.paid_on)}</p><form data-action="verify_payment"><input type="hidden" name="claim_id" value="${esc(c.id)}"><p>Receiving account at claim submission: <strong>${esc(c.receiving_destination||'Unavailable — reject and investigate')}</strong></p><label>Official M-Pesa code<input name="official_reference" minlength="10" maxlength="10" required></label><label>Exact received amount<input name="received_amount" type="number" step="0.01" required></label><label>Official payment date<input name="official_paid_on" type="date" required></label><label>Exact receiving account shown above<input name="received_destination" required></label><label><input name="confirmed_external" type="checkbox" value="true" required> Independently checked the official receiving account, not a customer screenshot.</label><button type="submit" ${c.receiving_destination?'':'disabled'}>Verify reconciled receipt</button></form><button data-action="reject_payment" data-claim="${esc(c.id)}">Reject claim</button></div>`).join('')}
    ${a.status==='active'?`<form data-action="settle"><h4>Record a completed external landlord payout</h4><p>Confirm the verified destination: ${esc(a.verified_account_snapshot)}. This does not transfer funds.</p><label>Amount (KSh)<input name="amount" type="number" min="0.01" step="0.01" required></label><label>External payout reference<input name="external_reference" minlength="5" required></label><label>Payout date<input name="settled_on" type="date" required></label><label>Exact confirmed payout destination<input name="confirmed_destination" required></label><label><input type="checkbox" name="confirmed_external" value="true" required> I verified the completed external payout against the official provider record.</label><button type="submit" ${req.length?'disabled':''}>Record completed settlement</button></form>`:''}
    ${['submitted','needs_information'].includes(a.status)?'<button data-action="review">Start review</button>':''}
    ${['submitted','under_review','needs_information','verified'].includes(a.status)?'<button data-action="reject">Reject application</button>':''}
    ${['active','verified'].includes(a.status)?'<button data-action="suspend">Suspend plan</button>':''}</details>`;
  }).join('');
  if(!preserveConfirmation)note.textContent='Rent workflow up to date.';
 };
 box.addEventListener('submit',async e=>{
  const form=e.target.closest('form[data-action]');if(!form)return;e.preventDefault();
  const id=form.closest('[data-app]').dataset.app,name=form.dataset.action;
  const values=Object.fromEntries(new FormData(form));
  if(!confirm(`Confirm ${name.replaceAll('_',' ')} for this application?`))return;
  await action(id,name,values);
 });
 box.addEventListener('click',async e=>{
  const btn=e.target.closest('button[data-action]');if(!btn)return;
  const id=btn.closest('[data-app]').dataset.app,name=btn.dataset.action;
  if(!confirm(`Confirm ${name.replaceAll('_',' ')}? For payment verification and settlement, evidence MUST already be checked with the PSP/bank.`))return;
  await action(id,name,{request_id:btn.dataset.request,claim_id:btn.dataset.claim});
 });
 document.getElementById('rentAdminRefresh')?.addEventListener('click',()=>load());
 document.querySelector('[data-admin-view="wallet"]')?.addEventListener('click',()=>load());
 gate?.watch(permissions,load,()=>{note.textContent='Waiting for verified Admin access…';box.replaceChildren();controls.replaceChildren();});
})();
