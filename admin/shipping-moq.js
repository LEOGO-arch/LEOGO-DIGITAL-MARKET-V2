(() => {
'use strict';
// Fail closed if the verified Admin client could not initialize.
const client=window.leogoAdminDb;
if(!client)return;
const $=(s,r=document)=>r.querySelector(s);
const $$=(s,r=document)=>[...r.querySelectorAll(s)];
const esc=v=>String(v??'').replace(/[&<>"']/g,m=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
const money=v=>'KSh '+Number(v||0).toLocaleString('en-KE',{maximumFractionDigits:2});
const fmt=v=>v?new Date(v).toLocaleString('en-KE',{dateStyle:'medium',timeStyle:'short'}):'—';
let campaigns=[];
const groupGate=window.leogoProtectedAdmin;
const groupPermissions=['orders.read'];
let groupRead=0;
function clearGroupOrders(){groupRead++;campaigns=[];const list=$('#adminGroupOrderList');if(list)list.textContent='Sign in with order access to view Group Orders.';const exceptions=$('#groupOrderPaymentExceptions');if(exceptions)exceptions.textContent='';const summary=$('#groupOrderAdminSummary');if(summary)summary.textContent='';const count=$('#sidebarGroupOrderCount');if(count)count.textContent='0';}
function loadStyle(){if($('#shippingMoqAdminStyle'))return;const l=document.createElement('link');l.id='shippingMoqAdminStyle';l.rel='stylesheet';l.href='../css/shipping-moq.css?v=1';document.head.appendChild(l);}
function ensureUI(){
 const nav=$('.admin-nav');if(nav&&!$('#openGroupOrderAdmin')){const b=document.createElement('button');b.id='openGroupOrderAdmin';b.type='button';b.innerHTML='<i>🌍</i><span>Group / Global Orders</span><em id="sidebarGroupOrderCount">0</em>';const orders=nav.querySelector('[data-admin-view="orders"]');orders?.insertAdjacentElement('afterend',b);if(!orders)nav.appendChild(b);}
 const main=$('.admin-main');if(main&&!$('#groupOrderAdminPanel')){const p=document.createElement('section');p.id='groupOrderAdminPanel';p.className='admin-panel shipping-moq-admin';p.dataset.adminPanel='group_orders';p.hidden=true;p.innerHTML='<div class="section-head"><div><span>ORDERS</span><h2>Group / Global Orders</h2><p>MOQ progress, held payments, shipment stages and refund resolution remain separate from ordinary completed sales.</p></div><button id="refreshAdminGroups" class="primary-button" type="button">↻ Refresh</button></div><div id="groupOrderAdminSummary" class="shipping-admin-summary"></div><div id="groupOrderPaymentExceptions" class="shipping-moq-list"></div><div id="adminGroupOrderList" class="shipping-moq-list"><div class="shipping-moq-status">Loading campaigns…</div></div>';main.appendChild(p);}
 const settings=$('[data-settings-content="delivery"]')||$('[data-settings-content="fees"]');if(settings&&!$('#shippingDefaultsForm')){const f=document.createElement('form');f.id='shippingDefaultsForm';f.className='settings-form shipping-defaults-form';f.innerHTML='<div class="form-section-head"><div><span>🚚</span><div><h3>Default Product Shipping Estimates</h3><p>Fallbacks only. Seller product estimates override these values.</p></div></div><button type="submit">Save Shipping Defaults</button></div><div id="shippingDefaultsGrid" class="shipping-defaults-grid"></div><div id="shippingDefaultsStatus" class="form-status"></div>';settings.prepend(f);}
 $('#openGroupOrderAdmin')?.addEventListener('click',e=>{
  e.preventDefault();
  e.stopPropagation();
  // Group Orders is an additive Admin view. Do not set every existing
  // Admin panel to hidden=true: the core navigation controls them with
  // the active class and must be able to show them again immediately.
  $$('.admin-panel').forEach(x=>x.classList.remove('active'));
  $$('.admin-nav button').forEach(x=>x.classList.remove('active'));
  const panel=$('#groupOrderAdminPanel');
  const button=$('#openGroupOrderAdmin');
  if(panel){panel.hidden=false;panel.classList.add('active');}
  button?.classList.add('active');
  if($('#adminPageTitle'))$('#adminPageTitle').textContent='Group / Global Orders';
  if($('#adminBreadcrumb'))$('#adminBreadcrumb').textContent='ORDERS / MOQ';
  $('#adminSidebar')?.classList.remove('open');
  $('#sidebarScrim')?.classList.remove('open');
  window.scrollTo({top:0,behavior:'smooth'});
  loadGroups();
 });
 $$('.admin-nav [data-admin-view]').forEach(button=>button.addEventListener('click',()=>{
  $('#openGroupOrderAdmin')?.classList.remove('active');
  const panel=$('#groupOrderAdminPanel');
  if(panel){panel.classList.remove('active');panel.hidden=true;}
  // Repair any panels hidden by older cached Group Order code so the
  // requested core Admin view can display without requiring a refresh.
  $$('.admin-panel').forEach(corePanel=>{
    if(corePanel.id!=='groupOrderAdminPanel')corePanel.hidden=false;
  });
 }));
 $('#refreshAdminGroups')?.addEventListener('click',loadGroups);
 $('#shippingDefaultsForm')?.addEventListener('submit',saveDefaults);
}
function defaultField(key,label){return '<fieldset><legend>'+label+'</legend><label>Minimum<input name="'+key+'_min" type="number" min="0" step="0.1" required></label><label>Maximum<input name="'+key+'_max" type="number" min="0" step="0.1" required></label><label>Unit<select name="'+key+'_unit"><option value="minutes">Minutes</option><option value="hours">Hours</option><option value="days">Days</option></select></label></fieldset>';}
async function loadDefaults(){const grid=$('#shippingDefaultsGrid');if(!grid)return;grid.innerHTML=defaultField('local','Local / Same Town')+defaultField('same_county','Same County')+defaultField('inter_county','Inter-County')+defaultField('international','International / Overseas');const {data,error}=await client.rpc('admin_get_shipping_defaults');if(error){$('#shippingDefaultsStatus').textContent=error.message;return;}Object.entries(data||{}).forEach(([k,v])=>{const el=$('[name="'+k+'"]',grid);if(el)el.value=v;});}
async function saveDefaults(e){e.preventDefault();const st=$('#shippingDefaultsStatus'),o={};new FormData(e.currentTarget).forEach((v,k)=>o[k]=k.endsWith('_unit')?v:Number(v));st.textContent='Saving…';const {error}=await client.rpc('admin_save_shipping_defaults',{p_settings:o});st.textContent=error?error.message:'Shipping defaults saved and audited.';}
function adminGroupEta(joinedAt,days){
  const num=Number(days);
  if(!Number.isInteger(num)||num<1||num>365||!joinedAt)return '';
  const parts=Object.fromEntries(new Intl.DateTimeFormat('en-US',{timeZone:'Africa/Nairobi',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date(joinedAt)).filter(p=>p.type!=='literal').map(p=>[p.type,p.value]));
  const result=new Date(Date.UTC(Number(parts.year),Number(parts.month)-1,Number(parts.day)+num));
  return result.toLocaleDateString('en-KE',{timeZone:'UTC',day:'numeric',month:'short',year:'numeric'});
}
async function loadGroups(){
  const token=groupGate?.capture(groupPermissions);if(groupGate&&!token){clearGroupOrders();return;}
  const read=++groupRead;
  const host=$('#adminGroupOrderList');
  if(host)host.innerHTML='<div class="shipping-moq-status">Loading campaigns…</div>';
  const [{data,error},exceptions]=await Promise.all([
    client.rpc('admin_list_group_orders'),client.rpc('admin_list_group_payment_exceptions')
  ]);
  if(read!==groupRead||(groupGate&&!groupGate.current(token,groupPermissions)))return;
  campaigns=error?[]:(Array.isArray(data)?data:[]);
  if(!error){
    const periods=await client.rpc('public_group_delivery_lead_days');
    if(read!==groupRead||(groupGate&&!groupGate.current(token,groupPermissions)))return;
    if(!periods.error){
      const leadMap=new Map((Array.isArray(periods.data)?periods.data:[]).map(x=>[x.campaign_id,x.delivery_lead_days]));
      campaigns.forEach(c=>{if(leadMap.has(c.id))c.delivery_lead_days=leadMap.get(c.id);});
    }else console.warn('[Admin Group Orders] Delivery periods unavailable:',periods.error.message);
  }
  render(error);
  renderPaymentExceptions(exceptions);
}
function groupReviewHtml(c){
  const status=c.group_approval_status||'pending';
  const canReview=['collecting_orders','paused','moq_reached'].includes(c.status)&&!c.closed_at&&Number(c.participant_count||0)===0&&status!=='approved';
  let html='<p class="group-publication-status"><strong>Group publication: '+esc(String(status).replaceAll('_',' '))+'</strong> · Base product '+esc(String(c.product_approval_status||'pending').replaceAll('_',' '))+(c.group_review_notes?' · '+esc(c.group_review_notes):'')+'</p><div><small>Group customer price per unit</small><strong>'+money(c.customer_unit_price_kes)+'</strong></div>';
  if(canReview)html+='<div class="shipping-stage-actions"><button type="button" data-group-review="'+esc(c.id)+'" data-group-decision="approve" '+(c.product_approval_status==='approved'?'':'disabled')+'>Approve Group Order</button><button type="button" data-group-review="'+esc(c.id)+'" data-group-decision="changes_requested">Request changes</button><button type="button" data-group-review="'+esc(c.id)+'" data-group-decision="reject">Reject campaign</button></div>'+(c.product_approval_status!=='approved'?'<small>Approve the base product in Approval Center first.</small>':'');
  return html;
}
function render(error){const host=$('#adminGroupOrderList');if(!host)return;if(error){host.innerHTML='<div class="shipping-moq-empty">'+esc(error.message)+'</div>';return;}const active=campaigns.filter(c=>!['delivered_collected','refunded','cancelled','moq_failed_closed'].includes(c.status)).length,pending=campaigns.reduce((n,c)=>n+(c.participants||[]).filter(x=>x.payment_status==='submitted').length,0),refunds=campaigns.filter(c=>['resolution_required','in_progress'].includes(c.refund_status)).length;$('#sidebarGroupOrderCount').textContent=active;$('#groupOrderAdminSummary').innerHTML='<article><small>Campaigns</small><strong>'+campaigns.length+'</strong></article><article><small>Active</small><strong>'+active+'</strong></article><article><small>Payments to verify</small><strong>'+pending+'</strong></article><article><small>Refund resolution</small><strong>'+refunds+'</strong></article>';if(!campaigns.length){host.innerHTML='<div class="shipping-moq-empty">No Group / Global Orders yet.</div>';return;}host.innerHTML=campaigns.map(c=>{const pct=Math.min(100,Number(c.quantity_committed||0)/Number(c.minimum_quantity||1)*100),origin=c.origin||{};return '<article class="shipping-moq-row admin"><header><div><b>'+esc(c.campaign_reference)+'</b><h3>'+esc(c.product_name)+'</h3><small>'+esc(c.seller_name||'Seller')+' · Ships from '+esc(origin.origin_town_city||origin.origin_county_region||origin.origin_country||'—')+'</small></div><span>'+esc(String(c.status).replaceAll('_',' '))+'</span></header>'+groupReviewHtml(c)+'<div class="shipping-moq-progress"><span style="width:'+pct+'%"></span></div><div class="shipping-moq-row-grid"><div><small>MOQ / Joined</small><strong>'+c.quantity_committed+' / '+c.minimum_quantity+'</strong></div><div><small>Remaining</small><strong>'+c.remaining_quantity+'</strong></div><div><small>Customers</small><strong>'+c.participant_count+'</strong></div><div><small>Committed / Paid</small><strong>'+money(c.amount_committed_kes)+' / '+money(c.amount_paid_kes)+'</strong></div><div><small>Open / Close</small><strong>'+fmt(c.opening_at)+'<br>'+fmt(c.closing_at)+'</strong></div><div><small>Refund</small><strong>'+esc(c.refund_status)+'</strong></div><div><small>Delivery estimate</small><strong>'+(c.delivery_lead_days?esc(c.delivery_lead_days+' calendar days from each customer order'):esc(fmt(c.expected_delivery_from)))+'</strong></div></div><details><summary>Participants & payment verification</summary><div class="shipping-participants">'+(c.participants||[]).map(p=>'<div><span>'+esc(p.customer_name||p.customer_id)+' · Qty '+p.quantity+' · '+money(p.amount_kes)+(c.delivery_lead_days?' · ETA '+esc(adminGroupEta(p.joined_at,c.delivery_lead_days)):'')+' · '+esc(p.payment_method)+' · '+esc(p.payment_reference||'No ref')+(p.receiving_till?' · Expected Till '+esc(p.receiving_till):'')+'</span><b>'+esc(p.payment_status)+'</b><small>'+esc(p.customer_confirmed_at?'Receipt confirmed':'Receipt not confirmed')+'</small>'+(p.payment_status==='submitted'?'<button data-payment="'+p.id+'" data-decision="verify">Verify</button><button data-payment="'+p.id+'" data-decision="reject">Reject</button>':'')+(p.refund_status==='pending'||p.refund_status==='processing'?'<button data-refund="'+p.id+'">Complete Refund</button>':'')+'</div>').join('')+'</div></details><div class="shipping-stage-actions">'+[['pause','Pause'],['resume','Resume'],['extend','Extend'],['close','Close'],['confirm','Confirm Order'],['arrived_destination','Arrived Destination'],['at_sorting_center','At Sorting Center'],['out_for_delivery','Out for Delivery'],['ready_pickup','Ready Pickup'],['delivered_collected','Delivered / Collected'],['cancel','Cancel'],['start_refund','Start Refund']].map(a=>'<button type="button" data-admin-campaign="'+c.id+'" data-action="'+a[0]+'">'+a[1]+'</button>').join('')+'</div></article>';}).join('');}
async function reviewGroupCampaign(id,decision){
 const campaign=campaigns.find(x=>x.id===id);
 if(!campaign)throw new Error('Refresh campaigns before reviewing.');
 if(decision==='approve'&&!confirm('Approve '+campaign.product_name+' for Group Orders at '+money(campaign.customer_unit_price_kes)+' per unit with MOQ '+campaign.minimum_quantity+'?'))return;
 const notes=prompt(decision==='approve'?'Group approval note (optional):':'Explain the required correction or rejection:');if(notes===null)return;
 const {error}=await client.rpc('admin_review_group_campaign',{p_campaign_id:id,p_decision:decision,p_notes:notes});if(error)throw error;await loadGroups();
}
async function manage(id,action){let value=null,notes='';if(action==='extend'){value=prompt('New closing date/time (example 2026-10-15T18:00:00+03:00):');if(!value)return;}if(action==='confirm'){value=prompt('Agreed seller net payment per unit (KSh). Confirm this amount against the seller agreement; it must not exceed the customer unit price.');if(value===null||!value.trim())return;}notes=prompt('Admin note (optional):')||'';if(['cancel','start_refund','close','confirm','delivered_collected'].includes(action)&&!confirm('Confirm '+action.replaceAll('_',' ')+' for this campaign?'))return;const {error}=await client.rpc('admin_manage_group_order',{p_campaign_id:id,p_action:action,p_value:value,p_notes:notes});if(error)throw error;await loadGroups();}
function evidenceTime(label){
  const raw=prompt(label+' (EAT, YYYY-MM-DD HH:mm):');
  if(raw===null)return null;
  if(!/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$/.test(raw.trim()))throw new Error('Enter a valid date/time in EAT.');
  const value=raw.trim().replace(' ','T')+':00+03:00';
  if(!Number.isFinite(Date.parse(value)))throw new Error('Enter a valid date/time.');
  return value;
}
async function reviewPayment(id,decision){
  let notes='';
  if(decision==='verify'){
    const reference=prompt('From the official receiving Till statement, enter the independently verified transaction reference:');if(!reference)return;
    const amount=prompt('Actual amount received (KSh) from the official statement:');if(!amount)return;
    const till_number=prompt('Actual receiving Till number from the official statement:');if(!till_number)return;
    const payer_phone=prompt('Original payer phone from the independently verified receipt:');if(!payer_phone)return;
    const received_at=evidenceTime('Actual transaction time');if(!received_at)return;
    notes=JSON.stringify({reference,amount,till_number,payer_phone,received_at,notes:prompt('Payment review note (optional):')||''});
  }else{notes=prompt('Reason for rejection:');if(notes===null)return;}
  const {error}=await client.rpc('admin_review_group_order_payment',{p_participation_id:id,p_decision:decision,p_notes:notes});if(error)throw error;await loadGroups();
}
async function refund(id){
  const reference=prompt('Enter the independently verified completed refund transfer reference:');if(!reference)return;
  const amount=prompt('Actual amount refunded (KSh):');if(!amount)return;
  const recipient_phone=prompt('Actual refund recipient phone from transfer receipt (must be the original verified payer):');if(!recipient_phone)return;
  const refunded_at=evidenceTime('Actual completed refund time');if(!refunded_at)return;
  if(!confirm('Record this already completed refund? This does not send money.'))return;
  const notes=JSON.stringify({amount,recipient_phone,refunded_at,notes:prompt('Refund note (optional):')||''});
  const {error}=await client.rpc('admin_complete_group_order_refund',{p_participation_id:id,p_reference:reference,p_notes:notes});if(error)throw error;await loadGroups();
}
function renderPaymentExceptions({data,error}){
  const host=$('#groupOrderPaymentExceptions');
  if(!host)return;
  if(error){host.textContent='Group Order payment reports could not be loaded. Refresh to retry.';return;}
  if(!Array.isArray(data)||!data.length){host.textContent='';return;}
  const button=(row,action,label)=>'<button type="button" data-payment-exception="'+esc(row.id)+
    '" data-payment-exception-action="'+action+'">'+label+'</button>';
  host.innerHTML='<h3>Payments reported outside an active reservation</h3>'+data.map(row=>
    '<article class="shipping-moq-row admin"><h4>'+esc(row.product_name)+' · '+esc(row.campaign_reference)+'</h4><p>'+
    esc(row.payment_reference)+' · '+(row.status==='refund_due'?'Verified amount '+money(row.paid_amount_kes):
      'Expected Till '+esc(row.till_number))+'</p>'+
    (row.status==='reported'&&row.can_verify?button(row,'verify','Verify received payment')+button(row,'reject','Reject report'):'')+
    (row.status==='refund_due'&&row.can_refund?button(row,'refund','Record completed refund'):'')+'</article>').join('');
}
async function reviewPaymentException(id,action){
  const evidence={};
  if(action==='reject'){
    evidence.notes=prompt('Reason for rejecting the payment report:');
    if(!evidence.notes?.trim())return;
  }else{
    const refunding=action==='refund';
    evidence.reference=prompt(refunding?'Completed refund transfer reference:':'Payment reference from the independent Till receipt:');
    if(!evidence.reference)return;
    evidence.amount=prompt('Actual '+(refunding?'refunded':'received')+' amount (KSh) on the receipt:');
    if(!evidence.amount)return;
    if(!refunding){
      evidence.till_number=prompt('Actual receiving Till number on the receipt:');
      if(!evidence.till_number)return;
    }
    evidence.phone=prompt(refunding?'Refund recipient number on the transfer receipt (original payer only):':'Original payer number on the Till receipt:');
    if(!evidence.phone)return;
    evidence.at=evidenceTime(refunding?'Completed refund time':'Received payment time');
    if(!evidence.at)return;
    if(refunding&&!confirm('Record this completed refund? This action saves evidence only.'))return;
    evidence.notes=prompt('Review note (optional):')||'';
  }
  const {error}=await client.rpc('admin_review_group_payment_exception',{p_reservation_id:id,p_action:action,p_evidence:evidence});
  if(error)throw error;
  await loadGroups();
}
let authLoaded=false;
async function loadAuthenticatedData(){
  if(authLoaded)return true;
  const {data,error}=await client.auth.getSession();
  if(error||!data?.session?.user)return false;
  authLoaded=true;
  await Promise.all([loadDefaults(),...(groupGate?[]:[loadGroups()])]);
  return true;
}
function watchAdminAuth(){
  loadAuthenticatedData().catch(()=>{});
  if(groupGate)groupGate.watch(groupPermissions,loadGroups,clearGroupOrders);
  client.auth.onAuthStateChange((event,session)=>{
    if(session?.user&&!authLoaded){
      setTimeout(()=>loadAuthenticatedData().catch(()=>{}),0);
    }
    if(!session?.user&&event==='SIGNED_OUT'){authLoaded=false;clearGroupOrders();}
  });
}
const init=()=>{loadStyle();ensureUI();watchAdminAuth();document.addEventListener('click',e=>{const exception=e.target.closest('[data-payment-exception]');if(exception){
  if(exception.disabled)return;
  exception.disabled=true;
  reviewPaymentException(exception.dataset.paymentException,exception.dataset.paymentExceptionAction)
    .catch(err=>alert('Group Order payment review failed: '+(err?.message||'Please retry.')))
    .finally(()=>{exception.disabled=false;});
  return;
}const review=e.target.closest('[data-group-review]');if(review&&!review.disabled){review.disabled=true;reviewGroupCampaign(review.dataset.groupReview,review.dataset.groupDecision).catch(err=>alert('Group publication review failed: '+(err?.message||'Please retry.'))).finally(()=>{review.disabled=false;});return;}const a=e.target.closest('[data-admin-campaign]');if(a)manage(a.dataset.adminCampaign,a.dataset.action).catch(err=>alert('Group Order action failed: '+(err?.message||'Please retry.')));const p=e.target.closest('[data-payment]');if(p)reviewPayment(p.dataset.payment,p.dataset.decision).catch(err=>alert('Payment review failed: '+(err?.message||'Please retry.')));const r=e.target.closest('[data-refund]');if(r)refund(r.dataset.refund).catch(err=>alert('Refund action failed: '+(err?.message||'Please retry.')));});};
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
