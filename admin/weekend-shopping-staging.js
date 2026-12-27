// LEOGO Weekend Shopping Admin staging queue; separate from production Admin auth.
(()=>{
 'use strict';
 const staging=document.body?.dataset.weekendTest==='admin';
 const gate=window.leogoProtectedAdmin;
 if(!staging&&(!gate||!window.leogoAdminDb))return;
 const url='https://uxikemfrzqatsbqutida.supabase.co';
 const key='sb_publishable_4eMZCkb3NOGEtR664VOpXQ_IkWgDRM1';
 const db=staging?window.supabase?.createClient?.(url,key,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:false,storage:window.sessionStorage,storageKey:'leogo-weekend-admin-staging-auth-v1'}}):window.leogoAdminDb;
 if(!db)return;
 const permissions=['settlements.read','payments.manage','orders.read'];
 const rpc=async(name,args)=>{const token=staging?null:gate.capture(permissions);if(!staging&&!token)return {error:{message:'Verified Admin access required'}};const result=await db.rpc(name,args);return staging||gate.current(token,permissions)?result:{error:{message:'Admin session changed'}};};
 const html=(v)=>String(v??'').replace(/[&<>"']/g,x=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x]));
 const section=document.createElement('section');section.id='weekendAdminStaging';
 section.style.cssText='background:#fff;border:1px solid #d5dfed;border-radius:16px;margin:20px;padding:22px;max-width:1050px;color:#09213e';
 section.innerHTML=`<h2>Weekend Shopping ${staging?'— Staging Review':''}</h2>
 <p>${staging?'Test payment references only. No real money movement.':'Dedicated purchase instalments. Independently verify the exact amount, receiving Till and reference before approval. No funds move automatically.'}</p>
 <div id="weekendAdminLogin" ${staging?'':'hidden'}>
 <label>Staging Admin email <input type="email" id="weekendAdminEmail" autocomplete="username"></label>
 <label>Staging password <input type="password" id="weekendAdminPassword" autocomplete="current-password"></label>
 <button type="button" id="weekendAdminSignIn">Sign in to staging</button>
 <button type="button" id="weekendAdminSignOut">Sign out</button></div>
 <p id="weekendAdminNotice" role="status" aria-live="polite"></p>
 <button type="button" id="weekendAdminRefresh">Refresh pending payments</button>
 <h3>Weekend Shopping receiving account</h3><div id="weekendCollectionState" role="status">Checking collection controls…</div><div id="weekendCollectionControls" hidden><label>Official receiving Till <select id="weekendAccountSelect"></select></label><button type="button" id="weekendAccountAssign">${staging?'Enable test collections':'Activate live collections'}</button><button type="button" id="weekendPauseCollections">Pause new collections</button></div><div id="weekendAdminRows"></div><h3>Weekend Shopping financial reconciliation</h3><p id="weekendAdminSummary">Sign in to see reconciliation totals.</p><h3>Weekend Shopping funding & release</h3><button type="button" id="weekendAdminReadyRefresh">Refresh current prices</button><div id="weekendAdminReadyRows"></div><h3>Released order — rider assignment</h3><p>Use the released Weekend Shopping cycle ID and an active LEOGO rider user ID. Assignment is blocked before the delivery date.</p><input id="weekendRiderCycle" placeholder="Released cycle ID"><input id="weekendRiderUser" placeholder="Rider user ID"><button type="button" id="weekendRiderAssign">Assign rider through marketplace</button><h3>Cancellation and surplus refunds</h3><button type="button" id="weekendRefundRefresh">Refresh refunds</button><div id="weekendRefundRows"></div>`;
 const host=staging?document.querySelector('main'):document.querySelector('[data-admin-panel="weekendshopping"]');if(!host)return;host.append(section);
 const $=id=>document.getElementById(id),say=t=>{$('weekendAdminNotice').textContent=t;};
 const load=async()=>{
   const {data,error}=await rpc('admin_list_weekend_payments');
   if(error){say(error.message);return;}
   if(!Array.isArray(data)||!data.length){$('weekendAdminRows').innerHTML='<p>No pending Weekend Shopping references, or this login has no Admin permissions.</p>';return;}
   $('weekendAdminRows').innerHTML=data.map(p=>`<article style="padding:14px;margin:10px 0;border:1px solid #d5dfed;border-radius:12px">
   <strong>Reference: ${html(p.reference)}</strong>
   <p>Claimed: KSh ${html(p.amount_kes)} · Cycle: ${html(p.cycle_id)}<br>
   Target: KSh ${html(p.target_kes)} · Verified: KSh ${html(p.verified_kes)}<br>
   Delivery date: ${html(p.delivery_date)} · ${html(p.cadence)}<br>Original receiving Till: ${html(p.receiving_name||'Legacy claim — review required')} ${html(p.receiving_till||'')}</p>
   <button type="button" data-weekend-evidence="${html(p.payment_id)}" data-account="${html(p.receiving_account_id||'')}" ${p.receiving_account_id?'':'disabled'}>Record matched receipt evidence</button><button type="button" data-weekend-verify="${html(p.payment_id)}" data-approved="true">Second reviewer: approve payment</button>
   <button type="button" data-weekend-verify="${html(p.payment_id)}" data-approved="false">Reject reference</button>
   </article>`).join('');
 };

 const loadSummary=async()=>{
   const {data,error}=await rpc('admin_weekend_shopping_reconciliation');
   if(error){say(error.message);return;}
   if(!data){$('weekendAdminSummary').textContent='An authorized LEOGO staging Admin login is required.';return;}
   $('weekendAdminSummary').textContent='Cycles: '+data.total_cycles+' · Verified savings: KSh '+data.verified_funding_kes+' · Carried forward: KSh '+data.carried_forward_kes+' · Completed refunds: KSh '+data.refunds_completed_kes+' · Pending claims: KSh '+data.pending_payment_claims_kes+' · Release-ready: '+data.release_ready_cycles+' · Released marketplace orders: '+data.released_cycles+' · Seller subtotals: KSh '+data.released_seller_subtotals_kes;
 };
 let collectionState=null;
 const loadAccounts=async()=>{
   const state=await rpc('admin_weekend_collection_state');
   if(state.error||!state.data||typeof state.data.enabled!=='boolean'){$('weekendCollectionControls').hidden=true;$('weekendCollectionState').textContent=state.error?.message||'Collection controls unavailable.';return;}
   collectionState=state.data;
   $('weekendCollectionState').textContent=(state.data.available?'Collections enabled':'New collections paused')+' · Authorized independent finance reviewers: '+state.data.reviewer_count;
   $('weekendCollectionControls').hidden=!state.data.can_manage;
   if(!state.data.can_manage)return;
   const {data,error}=await rpc('admin_weekend_receiving_accounts');
   if(error){say(error.message);return;}
   const selected=state.data.assigned_account_id||state.data.recommended_account_id;
   $('weekendAccountSelect').innerHTML='<option value="">Choose an active Till</option>'+(data||[]).filter(a=>a.type==='mpesa_till').map(a=>'<option value="'+html(a.id)+'" '+(a.id===selected?'selected':'')+'>'+html(a.name)+'</option>').join('');
   $('weekendAccountAssign').disabled=state.data.available;
   $('weekendPauseCollections').disabled=!state.data.enabled;
 };
 $('weekendAccountAssign').addEventListener('click',async()=>{
   const id=$('weekendAccountSelect').value;if(!id){say('Choose the official receiving Till.');return;}
   if(!confirm(staging?'Confirm the synthetic staging Till and two independent test reviewers. Enable simulated collections?':'Confirm the selected official LEOGO Till receives Weekend Shopping payments and two independent finance reviewers will verify receipts. Activate real customer collections?'))return;
   const {error}=await rpc('admin_set_weekend_collections',{p_enabled:true,p_account_id:id,p_receiver_confirmed:true});
   say(error?error.message:(staging?'Test collections enabled.':'Live Weekend Shopping collections enabled.'));await loadAccounts();
 });
 $('weekendPauseCollections').addEventListener('click',async()=>{
   if(!confirm('Pause new Weekend Shopping plans and new payment claims? Existing verified balances and refunds remain accessible.'))return;
   const {error}=await rpc('admin_set_weekend_collections',{p_enabled:false,p_account_id:null,p_receiver_confirmed:false});
   say(error?error.message:'New collections paused.');await loadAccounts();
 });
 const loadRefunds=async()=>{
   const {data,error}=await rpc('admin_list_weekend_refunds');
   if(error){say(error.message);return;}
   $('weekendRefundRows').innerHTML=(data||[]).map(r=>'<article><p>KSh '+html(r.amount_kes)+' · '+html(r.status)+' · '+html(r.reason)+'</p>'+(r.status==='requested'?'<button data-refund="'+html(r.id)+'" data-action="approve">Approve refund</button>':r.status==='approved'?'<button data-refund="'+html(r.id)+'" data-action="complete" data-amount="'+html(r.amount_kes)+'">Record completed refund</button>':'')+'</article>').join('')||'<p>No refund requests.</p>';
 };
 $('weekendRiderAssign').addEventListener('click',async()=>{
   const cycle=$('weekendRiderCycle').value.trim(),rider=$('weekendRiderUser').value.trim();if(!cycle||!rider)return;
   const {error}=await rpc('admin_assign_weekend_rider',{p_cycle_id:cycle,p_rider_id:rider});
   say(error?error.message:'Existing marketplace rider assignment created.');
 });
 $('weekendRefundRefresh').addEventListener('click',()=>void loadRefunds());
 $('weekendRefundRows').addEventListener('click',async e=>{
   const b=e.target.closest('[data-refund]');if(!b)return;
   const action=b.dataset.action;
   if(!confirm(staging?'This records a staging decision only. Continue?':'This records a verified refund decision, not an automatic transfer. Continue?'))return;
   const ref=action==='complete'?prompt(staging?'Actual refund transaction reference (staging test only)':'Independent refund transaction reference'):null;
   const evidence=action==='complete'?prompt('Independent refund receipt evidence locator'):null;
   const amount=action==='complete'?prompt('Exact amount refunded, KSh (expected '+b.dataset.amount+')'):null;
   const recipient=action==='complete'?confirm('Independently verified that the refund went to the correct customer?'):false;
   if(action==='complete'&&(!ref||!evidence||!amount||!recipient))return;
   const {error}=await rpc('admin_review_weekend_refund_v2',{p_refund_id:b.dataset.refund,p_action:action,p_reference:ref,p_evidence_locator:evidence,p_paid_amount:amount===null?null:Number(amount),p_recipient_verified:recipient});
   say(error?error.message:'Refund record updated.');await loadRefunds();
 });
 const loadReady=async()=>{
   const {data,error}=await rpc('admin_list_weekend_ready');
   if(error){say(error.message);return;}
   if(!Array.isArray(data)||!data.length){$('weekendAdminReadyRows').innerHTML='<p>No open Weekend Shopping cycles.</p>';return;}
   const cards=[];
   for(const c of data){
     const refreshed=await rpc('admin_refresh_weekend_price',{p_cycle_id:c.cycle_id});
     const q=refreshed.data||c;
     const funded=Number(q.verified_paid_kes||0)+Number(q.carried_in_kes||0);
     const remaining=Math.max(0,Number(q.amount_due_kes)-funded);
     cards.push('<article style="padding:14px;border:1px solid #d5dfed;margin:10px 0;border-radius:12px"><strong>'+html(c.customer)+'</strong><p>Delivery: '+html(c.delivery_date)+' · '+html(c.county)+' / '+html(c.delivery_zone)+'</p><p>Target: KSh '+html(q.amount_due_kes)+' · Verified payments: KSh '+html(q.verified_paid_kes)+' · Carried: KSh '+html(q.carried_in_kes||0)+'<br>Remaining: KSh '+html(remaining)+' · Pending: KSh '+html(q.pending_kes??'—')+'</p><p>Status: '+html(q.status)+'</p>'+
      (refreshed.error?'<p role="alert">'+html(refreshed.error.message)+' — payment release unavailable.</p>':'<button type="button" data-prep="'+html(c.cycle_id)+'">Plan advance preparation</button>'+
       (q.status==='funded'&&Number(q.pending_kes)===0?'<button type="button" data-weekend-ready="'+html(c.cycle_id)+'" data-revision="'+html(q.revision)+'">Authorize current-price checkout</button>':q.status==='release_ready'?'Awaiting customer checkout':'Waiting for verified funding'))+'</article>');
   }
   $('weekendAdminReadyRows').innerHTML=cards.join('');
 };
 $('weekendAdminReadyRefresh').addEventListener('click',()=>void loadReady());
 $('weekendAdminReadyRows').addEventListener('click',async(e)=>{
  const prep=e.target.closest('[data-prep]');
  if(prep){
   const date=prompt('Preparation date YYYY-MM-DD');if(!date)return;
   const notes=prompt('Seller stock and delivery preparation notes');if(!notes)return;
   const checked=confirm('Have the preparation arrangements been checked? Cancel records as planned only.');
   const {error}=await rpc('admin_plan_weekend_preparation',{p_cycle_id:prep.dataset.prep,p_preparation_date:date,p_checked:checked,p_notes:notes});
   say(error?error.message:'Preparation record saved. No order dispatched.');await loadReady();return;
  }
  const btn=e.target.closest('[data-weekend-ready]');if(!btn)return;
  if(!confirm('Authorize release only after independently reconciling every installment and confirming the delivery date has arrived. Continue?'))return;
  btn.disabled=true;
  const {error}=await rpc('admin_mark_weekend_release_ready_v2',{p_cycle_id:btn.dataset.weekendReady,p_quote_revision:btn.dataset.revision});
  say(error?error.message:'Released for customer checkout into existing Marketplace order processing.');
  await loadReady();await loadSummary();
  btn.disabled=false;
 });
 $('weekendAdminSignIn').addEventListener('click',async()=>{
   const {error}=await db.auth.signInWithPassword({email:$('weekendAdminEmail').value.trim(),password:$('weekendAdminPassword').value});
   $('weekendAdminPassword').value='';say(error?error.message:'Staging sign-in succeeded.');if(!error){await load();await loadReady();await loadSummary();await loadRefunds();await loadAccounts();}
 });
 $('weekendAdminSignOut').addEventListener('click',async()=>{await db.auth.signOut();$('weekendAdminRows').replaceChildren();$('weekendAdminReadyRows').replaceChildren();$('weekendRefundRows').replaceChildren();$('weekendAdminSummary').textContent='Sign in to see reconciliation totals.';say('Signed out of staging.');});
 $('weekendAdminRefresh').addEventListener('click',()=>{void load();void loadReady();void loadSummary();void loadAccounts();void loadRefunds();});
 $('weekendAdminRows').addEventListener('click',async(e)=>{
   const evidenceButton=e.target.closest('[data-weekend-evidence]');
   if(evidenceButton){
     const account=evidenceButton.dataset.account;if(!account){say('This old claim has no receiving snapshot. Reconcile separately; do not approve an unverified payment.');return;}
     const reference=prompt('Matched provider transaction reference');if(!reference)return;
     const amount=prompt('Amount independently received in KSh');if(!amount)return;
     const received=prompt('Receipt timestamp ISO format, e.g. 2026-11-12T08:00:00+03:00');if(!received)return;
     const locator=prompt('Independent statement or receipt evidence locator');if(!locator)return;
     const {error}=await rpc('admin_record_weekend_payment_evidence',{p_payment_id:evidenceButton.dataset.weekendEvidence,p_account_id:account,p_provider_reference:reference,p_received_amount:Number(amount),p_received_at:received,p_evidence_locator:locator});
     say(error?error.message:'Evidence recorded. A different authorized finance reviewer must approve.');return;
   }
   const button=e.target.closest('[data-weekend-verify]');if(!button)return;
   const approved=button.dataset.approved==='true';
   if(approved&&!confirm(staging?'Have you independently verified this test receipt?':'Have you independently verified the exact receiving Till, amount and official reference? Do not approve a customer-provided reference alone.'))return;
   button.disabled=true;
   const {error}=await rpc('admin_review_weekend_payment',{p_payment_id:button.dataset.weekendVerify,p_approve:approved});
   say(error?error.message:(approved?'Matched reference verified.':'Reference rejected.'));await load();await loadSummary();await loadReady();button.disabled=false;
 });
 const loadAll=async()=>{await loadAccounts();await load();await loadReady();await loadSummary();await loadRefunds();};
 const clear=()=>{$('weekendAdminRows').replaceChildren();$('weekendAdminReadyRows').replaceChildren();$('weekendRefundRows').replaceChildren();$('weekendAdminSummary').textContent='Waiting for verified Admin access.';$('weekendCollectionControls').hidden=true;collectionState=null;$('weekendAccountSelect').replaceChildren();};
 if(staging)db.auth.getSession().then(({data})=>{if(data?.session)void loadAll();});else gate.watch(permissions,loadAll,clear);
})();
