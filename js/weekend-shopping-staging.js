// Staging-only Weekend Shopping interface. Not wired to production checkout.
// This module uses a separate staging Supabase session and cannot submit a live payment.
(() => {
  'use strict';
  const staging=document.body?.dataset.weekendTest==='customer';
  if(!staging&&!window.leogoWeekendCartSnapshot)return;
  // Production uses the normal customer session and explicit Super Admin collection control.
  const STAGING_URL='https://uxikemfrzqatsbqutida.supabase.co';
  const STAGING_KEY='sb_publishable_4eMZCkb3NOGEtR664VOpXQ_IkWgDRM1';
  const client=staging?window.supabase?.createClient?.(STAGING_URL,STAGING_KEY,{
    auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:false,
      storageKey:'leogo-weekend-staging-auth-v1'}
  }):window.leogoAuth?.client;
  const shell=document.getElementById('cartShellItems');
  if(!shell||!client)return;
  const esc=(x)=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const money=(n)=>'KSh '+Number(n||0).toLocaleString('en-KE',{minimumFractionDigits:2,maximumFractionDigits:2});
  const box=document.createElement('section');
  box.id='weekendShoppingStage';
  box.className='weekend-stage';
  if(!staging)box.hidden=true;
  box.innerHTML=`
    <div class="weekend-head"><strong>🛍️ Weekend Shopping</strong><span>${staging?'STAGING ONLY':'PAY IN INSTALMENTS'}</span></div>
    <p>Save your shopping cart for your chosen date. Current prices may rise or fall; verified payments stay credited. Any surplus after checkout can be carried forward or refunded after verification.</p>
    <button type="button" id="weekendStageToggle" class="weekend-action">Add cart to Weekend Shopping</button>
    <div id="weekendStageForm" hidden>
      <label>Delivery date <input id="weekendStageDate" type="date" required></label>
      <label>Schedule <select id="weekendStageCadence"><option value="once">One-time order</option><option value="weekly">Repeat every week</option></select></label>
      <label>Receiver name <input id="weekendStageReceiver" required></label><label>Contact phone <input id="weekendStagePhone" type="tel" required></label><label>Delivery zone <select id="weekendStageZone"><option value="cbd">CBD</option><option value="estate">Estate</option><option value="outside">Outside town</option></select></label><label>County <input id="weekendStageCounty" required></label><label>Sub-county <input id="weekendStageSubCounty"></label><label>Estate <input id="weekendStageEstate"></label><label>Landmark <input id="weekendStageLandmark"></label><p class="weekend-hint">Server-calculated delivery and service fees. No automatic payment.</p>
      <button type="button" id="weekendStageCreate" class="weekend-action">Save Weekend Shopping plan</button>
    </div>
    <div id="weekendStageLogin" hidden>
      <label>Staging email <input id="weekendStageEmail" type="email" autocomplete="username"></label>
      <label>Staging password <input id="weekendStagePassword" type="password" autocomplete="current-password"></label>
      <button type="button" id="weekendStageSignIn" class="weekend-action">Sign in to staging</button>
      <button type="button" id="weekendStageSignOut">Sign out of staging</button>
    </div>
    <div id="weekendPaymentInstructions" hidden></div>
    <p role="status" id="weekendStageNotice" aria-live="polite"></p>
    <div id="weekendStageReminders"></div><div id="weekendStagePlans"></div>`;
  const styles=document.createElement('style');
  styles.textContent=`
  .weekend-stage{padding:18px;margin:18px 0;border:1px solid #e3e8ef;border-radius:16px;background:#f8fafc;color:#0a2345}
  .weekend-stage .weekend-head{display:flex;justify-content:space-between;gap:12px;align-items:center}
  .weekend-stage .weekend-head span{font-size:11px;font-weight:800;color:#ab5700}
  .weekend-stage p{line-height:1.5;margin:8px 0}
  .weekend-stage label{display:block;font-weight:600;margin:12px 0}
  .weekend-stage input,.weekend-stage select{display:block;width:100%;max-width:350px;padding:10px;border:1px solid #ccd4df;border-radius:8px;margin-top:5px}
  .weekend-stage .weekend-action{background:#ff8100;border:0;border-radius:9px;color:white;padding:10px 15px;font-weight:800;cursor:pointer}
  .weekend-stage button{margin:6px 6px 6px 0;cursor:pointer}
  .weekend-stage .weekend-hint{font-size:12px;color:#52606f}
  .weekend-stage .weekend-cycle{border-top:1px solid #dce2eb;padding:12px 0}
  `;
  document.head.append(styles);
  shell.insertAdjacentElement('afterend',box);
  const $=(id)=>document.getElementById(id);
  const note=(s)=>{$('weekendStageNotice').textContent=s;};
  let collectionOpen=false;
  const open=()=>{
    $('weekendStageForm').hidden=!collectionOpen;$('weekendStageLogin').hidden=!staging;
    if(!staging){for(const [a,b] of [['weekendStageReceiver','checkoutReceiverName'],['weekendStagePhone','checkoutContactNumber'],['weekendStageCounty','checkoutCounty'],['weekendStageSubCounty','checkoutSubCounty'],['weekendStageEstate','checkoutEstate'],['weekendStageLandmark','checkoutLandmark'],['weekendStageZone','checkoutDeliveryZone']]){const source=$(b),target=$(a);if(source?.value&&target&&!target.value)target.value=source.value;}}
  };
  $('weekendStageToggle').addEventListener('click',async()=>{await ready();open();void load();});
  $('weekendStageDate').min=new Date(Date.now()+86400000).toISOString().slice(0,10);

  const session=async()=>{const {data}=await client.auth.getSession();return data?.session||null;};
  const ready=async()=>{
    const {data,error}=await client.rpc('public_weekend_shopping_available');
    collectionOpen=!error&&data===true;
    let access=collectionOpen;
    if(!access&&!staging&&(await session())){const own=await client.rpc('customer_weekend_shopping_access');access=!own.error&&own.data===true;}
    box.hidden=!staging&&!access;
    $('weekendStageCreate').disabled=!collectionOpen;
    $('weekendStageForm').hidden=!collectionOpen||$('weekendStageForm').hidden;
    if(!collectionOpen){$('weekendPaymentInstructions').hidden=true;note('New Weekend Shopping collections are currently paused. Existing verified plans can still be reviewed.');}
    return staging||access;
  };
  void ready();
  window.addEventListener('focus',()=>{if(!box.hidden&&!$('weekendStageForm').hidden&& !box.contains(document.activeElement))void load();});
  const cartItems=()=>{
    let cart;
    if(staging){const qty=Number(document.getElementById('weekendTestQty')?.value||0);
      if(!Number.isInteger(qty)||qty<1||qty>10)throw Error('Choose 1 to 10 staging test items.');
      cart=[{productId:'3c69be82-a433-4496-b729-58e452f6a0a2',quantity:qty}];
    }else{cart=window.leogoWeekendCartSnapshot();}
    if(!Array.isArray(cart))return [];
    if(cart.some(i=>i?.sourceType==='health_medicine'))throw Error('Health & Medicine items require the existing checkout and cannot be scheduled here.');
    const lines=cart.filter(i=>i.productId&&Number.isInteger(Number(i.quantity))&&Number(i.quantity)>0)
       .map(i=>({product_id:i.productId,variant_id:i.variantId||null,quantity:Number(i.quantity)}));
    if(lines.length!==cart.length||lines.length===0)throw Error('Add regular marketplace products to the cart first.');
    return lines;
  };
  let loadEpoch=0;
  const quoteByCycle=new Map();
  let activePlans=[];
  let paymentAccountReady=staging;
  const load=async()=>{
    const epoch=++loadEpoch;
    const auth=await session();
    if(epoch!==loadEpoch)return;
    if(!auth){quoteByCycle.clear();activePlans=[];note('Sign in to view your Weekend Shopping plans.');$('weekendStagePlans').replaceChildren();$('weekendStageReminders').replaceChildren();return;}
    const owner=auth.user.id;
    if(!await ready())return;
    paymentAccountReady=staging&&collectionOpen;
    if(!staging&&collectionOpen){
      const account=await client.rpc('customer_weekend_payment_destination');
      if(epoch!==loadEpoch)return;
      const host=$('weekendPaymentInstructions');paymentAccountReady=Boolean(collectionOpen&&account?.data&&!account?.error);host.hidden=!paymentAccountReady;
      if(account?.data)window.leogoPayments.renderInstructions(host,account.data,'Weekend Shopping instalment receiving account');
    }
    if(!collectionOpen){paymentAccountReady=false;$('weekendPaymentInstructions').hidden=true;}
    const {data:plans,error}=await client.from('weekend_shopping_plans')
      .select('id,cadence,delivery_date,status,weekend_shopping_cycles(id,cycle_no,delivery_date,items_total_kes,service_fee_kes,delivery_fee_kes,amount_due_kes,verified_paid_kes,carried_in_kes,status,released_order_id,quote_revision)')
      .order('created_at',{ascending:false}).limit(20);
    if(epoch!==loadEpoch||owner!==(await session())?.user?.id)return;
    if(error){note(error.message);return;}
    quoteByCycle.clear();
    const openCycles=(plans||[]).flatMap(p=>p.weekend_shopping_cycles||[]).filter(c=>['funding','funded','release_ready'].includes(c.status));
    for(const c of openCycles){
      const q=await client.rpc('customer_refresh_weekend_price',{p_cycle_id:c.id});
      if(epoch!==loadEpoch)return;
      quoteByCycle.set(c.id,q.error?{error:q.error.message}:q.data);
    }
    const surplus=await client.rpc('customer_weekend_surplus_status');
    const reminders=await client.rpc('customer_weekend_reminders');
    if(epoch!==loadEpoch||owner!==(await session())?.user?.id)return;
    activePlans=plans||[];
    const bySurplus=new Map((surplus.error?[]:surplus.data||[]).map(x=>[x.cycle_id,x]));
    $('weekendStageReminders').innerHTML=reminders.error?'':(reminders.data||[]).map(r=>'<div class="weekend-cycle"><strong>Delivery reminder: '+esc(r.delivery_date)+'</strong><p>'+esc(r.message)+' Remaining: '+money(r.remaining_kes)+'</p></div>').join('');
    const target=$('weekendStagePlans');
    target.innerHTML='<h4>My Weekend Shopping plans</h4><button type="button" data-weekend-refresh>Refresh current prices</button>'+(activePlans.length?'':'<p>No saved shopping plans yet.</p>')+activePlans.map(p=>{
      const cycles=(p.weekend_shopping_cycles||[]).slice().sort((a,b)=>a.cycle_no-b.cycle_no);
      return '<div class="weekend-cycle"><strong>'+esc(p.cadence==='weekly'?'Weekly shopping':'One-time shopping')+'</strong>'+cycles.map(c=>{
        const q=quoteByCycle.get(c.id), current=q&&!q.error?q:c;
        const verified=Number(current.verified_paid_kes||0),carry=Number(current.carried_in_kes||0);
        const due=Number(current.amount_due_kes),remaining=Math.max(0,due-verified-carry);
        const balance=bySurplus.get(c.id);
        const canPay=Boolean(collectionOpen&&paymentAccountReady&&q&&!q.error&&Number(q.claimable_kes)>0);
        const canCheckout=q&&!q.error&&q.status==='release_ready';
        const canCancel=['funding','funded','release_ready'].includes(c.status);
        let out='<article class="weekend-cycle"><strong>Cycle '+esc(c.cycle_no)+' · '+esc(c.delivery_date)+' · '+esc(current.status)+'</strong>';
        out+='<p>Current '+(q?.error?'last confirmed ':'')+'target: <strong>'+money(due)+'</strong><br>Items '+money(current.items_total_kes)+' · Service '+money(current.service_fee_kes)+' · Delivery '+money(current.delivery_fee_kes)+'</p>';
        out+='<p>Verified payments: '+money(verified)+'<br>Carried forward: '+money(carry)+'<br>Remaining: <strong>'+money(remaining)+'</strong>';
        if(q&&!q.error)out+='<br>Pending payment review: '+money(q.pending_kes)+(Number(q.surplus_kes)>0?'<br>Potential surplus after checkout: '+money(q.surplus_kes):'');
        out+='</p>';
        if(q?.error)out+='<p role="alert">'+esc(q.error)+'. Payments and checkout are paused for this cycle until a current quote is available. Verified funds are preserved.</p>';
        if(q&&!q.error&&Array.isArray(q.items))out+='<ul>'+q.items.map(i=>'<li>'+esc(i.name)+' × '+esc(i.quantity)+' — '+money(i.customer_unit_kes)+' each</li>').join('')+'</ul>';
        if(canPay)out+='<div><input aria-label="Partial amount" data-amount="'+esc(c.id)+'" type="number" min="0.01" step="0.01" max="'+esc(q.claimable_kes)+'" placeholder="Amount KSh"><input aria-label="Payment reference" data-reference="'+esc(c.id)+'" placeholder="'+(staging?'Test reference only':'Official payment reference')+'"><button type="button" data-weekend-payment="'+esc(c.id)+'">Submit reference for verification</button></div>';
        if(canCheckout)out+='<button type="button" data-weekend-release="'+esc(c.id)+'">Checkout at current price</button>';
        if(canCancel)out+='<button type="button" data-weekend-cancel="'+esc(c.id)+'">Cancel shopping cycle</button>';
        if(c.released_order_id)out+='<p>Order: '+esc(c.released_order_id)+'</p>';
        if(balance?.refund_status)out+='<p>Refund '+esc(balance.refund_status)+': '+money(balance.refund_amount_kes)+'</p>';
        if(balance?.target_cycle_id)out+='<p>Carried forward '+money(balance.allocated_kes)+' to next cycle.</p>';
        if(Number(balance?.available_kes)>0){
          const options=openCycles.filter(x=>x.delivery_date>c.delivery_date).map(x=>'<option value="'+esc(x.id)+'">'+esc(x.delivery_date)+'</option>').join('');
          out+='<p><strong>Available surplus: '+money(balance.available_kes)+'</strong></p>';
          if(options)out+='<label>Carry to shopping date<select data-surplus-target="'+esc(c.id)+'">'+options+'</select></label><button type="button" data-weekend-carry="'+esc(c.id)+'">Carry forward</button>';
          out+='<button type="button" data-weekend-refund="'+esc(c.id)+'">Request verified refund</button>';
        }
        return out+'</article>';
      }).join('')+(collectionOpen&&p.cadence==='weekly'&&cycles.at(-1)?.status==='released'?'<button type="button" data-weekend-next="'+esc(p.id)+'">Create next weekly cycle</button>':'')+'</div>';
    }).join('');
  };
  $('weekendStageSignIn').addEventListener('click',async()=>{
    const email=$('weekendStageEmail').value.trim(),password=$('weekendStagePassword').value;
    if(!email||!password){note('Enter your staging login details.');return;}
    const {error}=await client.auth.signInWithPassword({email,password});
    $('weekendStagePassword').value='';
    note(error?error.message:'Signed in to staging.');if(!error){await ready();open();void load();}
  });
  $('weekendStageSignOut').addEventListener('click',async()=>{await client.auth.signOut();note('Signed out of staging.');void load();});
  $('weekendStageCreate').addEventListener('click',async(e)=>{
    const b=e.currentTarget;b.disabled=true;
    try{
      if(!await session()){if(!staging)window.leogoAuth?.requireLogin?.('Sign in to save your Weekend Shopping cart.');throw Error('Sign in first.');}
      if(!await ready()||!collectionOpen)throw Error('Weekend Shopping collections are currently paused.');
      const items=cartItems(),date=$('weekendStageDate').value,cadence=$('weekendStageCadence').value;
      if(!date)throw Error('Select a preferred delivery date.');
      const {error}=await client.rpc('customer_create_weekend_shopping_quoted',{p_items:items,p_date:date,p_cadence:cadence,p_receiver_name:$('weekendStageReceiver').value.trim(),p_contact_number:$('weekendStagePhone').value.trim(),p_delivery_zone:$('weekendStageZone').value,p_county:$('weekendStageCounty').value.trim(),p_sub_county:$('weekendStageSubCounty').value.trim(),p_estate:$('weekendStageEstate').value.trim(),p_landmark:$('weekendStageLandmark').value.trim()});
      if(error)throw error;
      note(staging?'Weekend Shopping plan saved in staging. This is not a paid order.':'Cart saved as a Weekend Shopping plan. No payment credited.');
      await load();
    }catch(e){note(e.message);}finally{b.disabled=false;}
  });
  $('weekendStagePlans').addEventListener('click',async(e)=>{
    const pay=e.target.closest('[data-weekend-payment]');
    const next=e.target.closest('[data-weekend-next]');
    const release=e.target.closest('[data-weekend-release]');
    const cancel=e.target.closest('[data-weekend-cancel]');
    const carry=e.target.closest('[data-weekend-carry]'),refund=e.target.closest('[data-weekend-refund]'),refresh=e.target.closest('[data-weekend-refresh]');
    if(refresh){await load();return;}
    if(!pay&&!next&&!release&&!cancel&&!carry&&!refund)return;
    e.target.disabled=true;
    try{
      let error;
      if(pay){
        const id=pay.dataset.weekendPayment;
        const amount=Number(box.querySelector('[data-amount="'+id+'"]')?.value);
        const reference=box.querySelector('[data-reference="'+id+'"]')?.value.trim();
        if(!Number.isFinite(amount)||amount<=0||!reference)throw Error('Enter a positive amount and payment reference.');
        const quote=quoteByCycle.get(id);if(!collectionOpen||!paymentAccountReady||!quote?.revision||quote.error||amount>Number(quote.claimable_kes))throw Error('Refresh the current price and check the amount.');
        ({error}=await client.rpc('customer_submit_weekend_payment_v2',{p_cycle_id:id,p_amount:amount,p_reference:reference,p_quote_revision:quote.revision}));
      }else if(cancel){
        const reason=prompt('Reason for cancellation');if(!reason)return;
        ({error}=await client.rpc('customer_cancel_weekend_cycle',{p_cycle_id:cancel.dataset.weekendCancel,p_reason:reason}));
      }else if(release){
        const id=release.dataset.weekendRelease,quote=quoteByCycle.get(id);if(!quote?.revision||quote.error)throw Error('Refresh current prices.');
        if(!confirm('Checkout using the displayed current price? Any verified surplus remains yours.'))return;
        ({error}=await client.rpc('customer_release_weekend_order_v2',{p_cycle_id:id,p_quote_revision:quote.revision}));
      }else if(carry||refund){
        const id=carry?carry.dataset.weekendCarry:refund.dataset.weekendRefund;
        const target=carry?box.querySelector('[data-surplus-target="'+id+'"]')?.value:null;
        if(carry&&!target)throw Error('Choose your next shopping cycle.');
        if(!confirm(carry?'Carry the verified surplus to this cycle?':'Request an independently verified refund?'))return;
        ({error}=await client.rpc('customer_dispose_weekend_surplus',{p_source_cycle_id:id,p_target_cycle_id:target}));
      }else{
        ({error}=await client.rpc('customer_generate_next_weekend_cycle',{p_plan_id:next.dataset.weekendNext}));
      }
      if(error)throw error;
      note(pay?'Reference sent for Admin verification. No funds credited yet.':release?'Verified marketplace order created.':cancel?'Cycle cancelled. Any verified funds require a manually reviewed refund.':carry?'Surplus carried forward.':refund?'Refund request recorded for independent review.':'Next weekly cycle created.');
      await load();
    }catch(err){note(err.message);}finally{e.target.disabled=false;}
  });
  if(!staging)document.addEventListener('leogo:authchange',()=>{++loadEpoch;quoteByCycle.clear();activePlans=[];paymentAccountReady=false;collectionOpen=false;$('weekendStageForm').hidden=true;$('weekendStagePlans').replaceChildren();$('weekendStageReminders').replaceChildren();$('weekendPaymentInstructions').hidden=true;void ready();});
})();
