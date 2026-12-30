// LEOGO Admin — Health & Medicine V1
(() => {
  'use strict';
  const db=window.leogoAdminDb;
  if(!db)return;
  const $=(selector,root=document)=>root?.querySelector(selector)||null;
  const $$=(selector,root=document)=>root?Array.from(root.querySelectorAll(selector)):[];
  const esc=(value='')=>String(value??'').replace(/[&<>'"]/g,(ch)=>({
    '&':'&amp;','<':'&lt;','>':'&gt;',"'":'&#39;','"':'&quot;'
  })[ch]);
  const typeLabel=(value)=>({
    pharmacy:'Pharmacy / Pharmaceuticals',
    optics:'Optics / Optical',
    medical_supplies:'Medical Equipment & Supplies',
    orthopaedic_rehab:'Orthopaedic & Rehabilitation',
    laboratory_diagnostics:'Laboratory / Diagnostics',
    health_specialist:'Health Specialist / Doctor',
    other_health:'Other Health & Medicine'
  }[value]||String(value||'').replaceAll('_',' '));
  const productTypeLabel=(value)=>({
    pharmaceutical:'Pharmaceutical',
    optical:'Optical',
    medical_supply:'Medical Supply',
    orthopaedic_rehab:'Orthopaedic / Rehabilitation',
    diagnostic_lab:'Laboratory / Diagnostic',
    other_health:'Other Health Item'
  }[value]||String(value||'').replaceAll('_',' '));
  const classificationLabel=(value)=>({
    non_medicine:'Non-medicine',
    otc:'OTC — No prescription required',
    prescription_required:'Prescription Required'
  }[value]||String(value||'').replaceAll('_',' '));
  let network={partners:[],products:[]};
  let orders=[];
  let pharmacyChecks=new Map();
  let pharmacyChecksAvailable=false;
  let healthReconciliation=new Map();

  const render=()=>{
    const partners=Array.isArray(network.partners)?network.partners:[];
    const products=Array.isArray(network.products)?network.products:[];
    $('#adminHealthPartnerTotal').textContent=partners.length;
    $('#adminHealthPartnerApproved').textContent=partners.filter((x)=>x.application_status==='approved').length;
    $('#adminHealthPartnerPending').textContent=partners.filter((x)=>['submitted','under_review','changes_requested'].includes(x.application_status)).length;
    $('#adminHealthProductTotal').textContent=products.length;

    const partnerTable=$('#adminHealthPartnerTable');
    if(partnerTable){
      partnerTable.innerHTML=partners.length?partners.map((row)=>'<tr>'+
        '<td><strong>'+esc(row.business_name||'Health Partner')+'</strong><small>'+esc(row.owner_name||'')+'</small></td>'+
        '<td><span class="admin-health-type">'+esc(typeLabel(row.business_type))+'</span></td>'+
        '<td><strong>'+esc([row.town,row.sub_county,row.county].filter(Boolean).join(' · ')||'—')+'</strong><small>'+esc(row.location_details||'')+'</small></td>'+
        '<td><span class="status-chip '+esc(row.application_status)+'">'+esc(String(row.application_status||'').replaceAll('_',' '))+'</span>'+
        (row.business_type==='pharmacy'&&row.application_status==='approved'?(pharmacyChecksAvailable?'<div class="admin-health-note">'+(pharmacyChecks.get(row.user_id)?.active?'Physical verification valid through '+esc(pharmacyChecks.get(row.user_id).valid_until):'Physical pharmacist verification required')+'</div><div class="admin-health-order-actions"><button type="button" data-pharmacy-verify="'+esc(row.user_id)+'">Record physical verification</button>'+(pharmacyChecks.get(row.user_id)?.active?'<button type="button" data-pharmacy-revoke="'+esc(row.user_id)+'">Revoke verification</button>':'')+'</div>':'<div class="admin-health-note">Verification status unavailable. Refresh.</div>'):'')+(row.business_type==='health_specialist'&&row.application_status==='approved'?'<div class="admin-health-note">'+(row.specialist_verified?'Specialist physical licence verified':'Physical professional verification required')+'</div><div class="admin-health-order-actions"><button type="button" data-specialist-verify="'+esc(row.user_id)+'">Verify specialist licence</button>'+(row.specialist_verified?'<button type="button" data-specialist-revoke="'+esc(row.user_id)+'">Revoke verification</button>':'')+'</div>':'')+'</td>'+
        '<td>'+(row.business_type==='health_specialist'
          ? Number(row.service_count||0)+' service'+(Number(row.service_count||0)===1?'':'s')
          : Number(row.product_count||0)+' product'+(Number(row.product_count||0)===1?'':'s'))+'</td>'+
        '<td><strong>'+esc(row.phone||'')+'</strong><small>'+esc(row.email||'')+'</small></td>'+
      '</tr>').join(''):'<tr><td colspan="6">No Health & Medicine partners registered yet.</td></tr>';
      partnerTable.querySelectorAll('[data-specialist-verify],[data-specialist-revoke]').forEach(b=>b.addEventListener('click',async()=>{
        const verify=Boolean(b.dataset.specialistVerify),id=b.dataset.specialistVerify||b.dataset.specialistRevoke;
        const reg=verify?window.prompt('Physically verified practitioner registration reference:',''):null;
        const body=verify?window.prompt('Verified professional regulatory body:',''):null;
        const expiry=verify?window.prompt('Current licence expiry YYYY-MM-DD:',''):null;
        const notes=window.prompt('Record independent identity and qualification evidence or reason for revocation:','');
        if(!notes||notes.trim().length<10||(verify&&(!reg||!body||!expiry)))return;b.disabled=true;
        try{const {error}=await db.rpc('admin_health_verify_specialist',{p_provider_id:id,p_decision:verify?'verify':'revoke',p_registration:reg,p_regulatory_body:body,p_valid_until:expiry,p_notes:notes});if(error)throw error;await load();}
        catch(e){window.alert(e.message||'Verification failed.');}finally{b.disabled=false;}
      }));
      partnerTable.querySelectorAll('[data-pharmacy-verify],[data-pharmacy-revoke]').forEach(button=>button.addEventListener('click',async()=>{
        const id=button.dataset.pharmacyVerify||button.dataset.pharmacyRevoke;
        const row=partners.find(p=>p.user_id===id);if(!row)return;
        const verify=Boolean(button.dataset.pharmacyVerify);
        let responsible=null,registration=null,licence=null,expiry=null;
        if(verify){
          responsible=window.prompt('Name of the physically verified pharmacist (must match responsible account holder):',row.owner_name||'');if(!responsible)return;
          registration=window.prompt('Verified practitioner registration / practising licence reference:','');if(!registration)return;
          licence=window.prompt('Verified pharmacy premises and online-service licence reference:','');if(!licence)return;
          expiry=window.prompt('Earliest licence validity expiry (YYYY-MM-DD):','');if(!expiry||!/^\d{4}-\d{2}-\d{2}$/.test(expiry))return;
        }
        const notes=window.prompt(verify?'Record physical identity, licence and premises evidence checked.':'Reason for revoking physical verification:','');
        if(!notes||notes.trim().length<10)return;
        if(!window.confirm(verify?'Confirm you physically verified this named licensed pharmacist and lawful premises/online operation. This authorizes only this account to review prescriptions.':'Revoke medicine and prescription authorization? Existing financial records will be retained.'))return;
        const original=button.textContent;button.disabled=true;button.textContent='Saving…';const status=$('#adminHealthPharmacyStatus');
        try{
          const {error}=await db.rpc('admin_health_verify_pharmacy',{p_provider_id:id,p_decision:verify?'verify':'revoke',p_responsible_name:responsible,p_practitioner_registration:registration,p_premises_licence:licence,p_valid_until:expiry,p_notes:notes});
          if(error)throw error;
          if(status){status.textContent=verify?'Physical verification recorded.':'Physical verification revoked.';status.className='form-status success';}
          await load();
        }catch(error){if(status){status.textContent=error.message||'Verification could not be saved.';status.className='form-status error';}}
        finally{button.disabled=false;button.textContent=original;}
      }));
    }

    const filter=$('#adminHealthProductFilter')?.value||'all';
    const visible=filter==='all'?products:products.filter((row)=>row.approval_status===filter);
    const productTable=$('#adminHealthProductTable');
    if(productTable){
      productTable.innerHTML=visible.length?visible.map((row)=>'<tr>'+
        '<td><strong>'+esc(row.product_name||'Health Product')+'</strong>'+(row.brand?'<small>'+esc(row.brand)+'</small>':'')+'</td>'+
        '<td>'+esc(row.provider_name||'Health Partner')+'</td>'+
        '<td>'+esc(productTypeLabel(row.product_kind))+'</td>'+
        '<td>'+esc(classificationLabel(row.medicine_classification))+(row.requires_prescription?'<br><span class="admin-health-prescription">Prescription required</span>':'')+'</td>'+
        '<td>KSh '+Number(row.price_kes||0).toLocaleString('en-KE')+'</td>'+
        '<td><span class="status-chip '+esc(row.approval_status)+'">'+esc(String(row.approval_status||'').replaceAll('_',' '))+'</span>'+(row.admin_notes?'<div class="admin-health-note">'+esc(row.admin_notes)+'</div>':'')+(row.approval_status==='approved'?'<div class="admin-health-order-actions"><button type="button" data-health-safety-rereview="'+esc(row.id)+'">Request Safety Re-review</button></div>':'')+'</td>'+
      '</tr>').join(''):'<tr><td colspan="6">No Health products match this filter.</td></tr>';
      productTable.querySelectorAll('[data-health-safety-rereview]').forEach(button=>button.addEventListener('click',async()=>{
        const notes=(window.prompt('Explain the classification or regulatory concern. This removes the approved listing from the public catalogue until partner correction and re-approval. Existing orders are unchanged.','')||'').trim();
        if(notes.length<3||!window.confirm('Return this listing for safety re-review?'))return;
        const original=button.textContent;button.disabled=true;button.textContent='Saving…';
        const status=$('#adminHealthProductStatus');
        try{
          const {error}=await db.rpc('admin_review_health_medicine_product',{p_record_id:button.dataset.healthSafetyRereview,p_decision:'changes_requested',p_notes:notes});
          if(error)throw error;
          if(status){status.textContent='Listing returned for correction. Past order records were preserved.';status.className='form-status success';}
          await load();
        }catch(error){
          if(status){status.textContent=error?.message||'Could not request safety re-review.';status.className='form-status error';}
        }finally{button.disabled=false;button.textContent=original;}
      }));
    }

    if($('#adminHealthOrderTotal'))$('#adminHealthOrderTotal').textContent=orders.length;
    const orderFilter=$('#adminHealthOrderFilter')?.value||'all';
    let orderRows=orders;
    if(orderFilter==='payment_pending')orderRows=orders.filter((row)=>row.payment_status==='submitted'||(row.payment_method==='cod'&&row.cod_delivery_fee_status==='submitted'));
    if(orderFilter==='active')orderRows=orders.filter((row)=>!['delivered','cancelled'].includes(row.order_status));
    if(orderFilter==='closed')orderRows=orders.filter((row)=>['delivered','cancelled'].includes(row.order_status));
    const orderList=$('#adminHealthOrderList');
    if(orderList){
      orderList.innerHTML=orderRows.length?orderRows.map((row)=>{
        const items=Array.isArray(row.items)?row.items:[];
        const rxRequired=Boolean(row.prescription_required||items.some(item=>item.requires_prescription));
        const clinicalHold=rxRequired&&(!row.prescription_review_id||!pharmacyChecks.get(row.provider_id)?.active);
        const recon=healthReconciliation.get(row.id);const beforeHandover=['placed','accepted','preparing','ready_for_handover'].includes(row.order_status)&&row.health_dispatch_state==='not_dispatched';
        const action=(name,label)=>'<button type="button" data-health-op="'+esc(name)+'" data-health-op-id="'+esc(row.id)+'">'+esc(label)+'</button>';
        const ops=[row.order_status==='handed_to_leogo'&&row.health_dispatch_state==='not_dispatched'&&!row.health_cancel_requested_at?action('dispatch','Record LEOGO dispatch'):'',row.order_status==='handed_to_leogo'&&row.health_dispatch_state==='dispatched'?action('proof','Record verified delivery proof'):'',row.order_status==='handed_to_leogo'&&row.health_dispatch_state==='proof_recorded'&&row.payment_method==='cod'&&row.payment_status==='cod_due'?action('cod_collection','Record verified COD balance'):'',row.order_status==='handed_to_leogo'&&row.health_dispatch_state==='proof_recorded'&&['verified_paid','cod_paid'].includes(row.payment_status)?action('complete_offline','Confirm verified offline receipt'):'',beforeHandover?action('cancel','Cancel unhanded order'):'',row.health_refund_status==='pending'?action('refund','Record completed refund'):'',recon?.settlement_eligible&&!recon?.settlement_recorded?action('settlement','Record manual provider settlement'):''].filter(Boolean).join('');
        return '<article class="admin-health-order-card" data-admin-health-order="'+esc(row.id)+'">'+
          '<header><div><span>'+esc(row.order_reference)+'</span><strong>'+esc(row.provider_name||'Health Partner')+'</strong><small>'+esc(new Date(row.created_at).toLocaleString('en-KE'))+'</small></div><b>KSh '+Number(row.grand_total_kes||0).toLocaleString('en-KE')+'</b></header>'+
          '<div class="admin-health-order-meta"><span><small>Customer</small><strong>'+esc(row.receiver_name||'Customer')+'</strong></span><span><small>Contact</small><strong>'+esc(row.contact_number||'')+'</strong></span><span><small>Payment</small><strong>'+esc(String(row.payment_status||'').replaceAll('_',' '))+'</strong></span><span><small>Order Status</small><strong>'+esc(String(row.order_status||'').replaceAll('_',' '))+'</strong></span></div>'+
          (row.payment_method==='cod'?'<div class="admin-health-order-meta"><span><small>COD Delivery Fee</small><strong>KSh '+Number(row.delivery_fee_kes||0).toLocaleString('en-KE')+'</strong></span><span><small>Fee Status</small><strong>'+esc(String(row.cod_delivery_fee_status||'not_required').replaceAll('_',' '))+'</strong></span></div>':'')+
          '<div class="admin-health-order-items">'+items.map((item)=>'<span>'+esc(item.product_name)+' × '+Number(item.quantity)+' <b>KSh '+Number(item.line_total_kes||0).toLocaleString('en-KE')+'</b></span>').join('')+'</div>'+
          (clinicalHold?'<div class="admin-health-note">Prescription clinical review or current physical verification is missing. Do not authorize preparation or dispatch.</div>':'')+
          '<div class="admin-health-note">Health delivery: '+esc(String(row.health_dispatch_state||'not_dispatched').replaceAll('_',' '))+(row.health_tracking_reference?' · Tracking '+esc(row.health_tracking_reference):'')+(row.health_cancel_requested_at?' · Customer cancellation requested':'')+(row.health_refund_status==='pending'?' · Refund pending KSh '+Number(row.health_refund_due_kes).toLocaleString('en-KE'):'')+(recon?.settlement_recorded?' · Provider settlement recorded':'')+'</div>'+(ops?'<div class="admin-health-order-actions">'+ops+'</div>':'')+
          (row.payment_message?'<div class="admin-health-payment-message"><small>'+(row.payment_method==='cod'?'COD delivery fee confirmation':'Payment confirmation')+'</small><p>'+esc(row.payment_message)+'</p></div>':'')+
          (row.payment_method==='cod'&&row.cod_delivery_fee_status==='submitted'?'<div class="admin-health-order-actions"><button type="button" data-health-cod-fee-action="verify" data-health-cod-fee-order="'+esc(row.id)+'">Verify COD Delivery Fee</button><button type="button" class="danger" data-health-cod-fee-action="reject" data-health-cod-fee-order="'+esc(row.id)+'">Reject Fee Proof</button></div>':'')+
          (row.payment_method==='cod'&&row.cod_delivery_fee_status==='rejected'?'<div class="admin-health-note">COD delivery-fee proof was rejected. Customer must resolve payment before LEOGO handover.</div>':'')+
          (row.payment_status==='submitted'?'<div class="admin-health-order-actions"><button type="button" data-health-payment-action="verify" data-health-payment-order="'+esc(row.id)+'">Verify Payment</button><button type="button" class="danger" data-health-payment-action="reject" data-health-payment-order="'+esc(row.id)+'">Reject Payment</button></div>':'')+
        '</article>';
      }).join(''):'<div class="loading-card">No Health & Medicine orders match this filter.</div>';
      orderList.querySelectorAll('[data-health-op]').forEach(button=>button.addEventListener('click',async()=>{
        const row=orders.find(r=>r.id===button.dataset.healthOpId),op=button.dataset.healthOp;if(!row)return;
        let ref=null,notes=null,amount=null;
        if(op!=='cancel'){ref=window.prompt(op==='dispatch'?'Verified non-sensitive tracking reference for actual LEOGO rider/pickup handoff:':op==='proof'?'Verified final delivery or collection proof reference:':op==='complete_offline'?'Verified recipient, rider or pickup proof of final receipt:':'Actual verified payment / transfer reference (this action will not send money):','');if(!ref||ref.trim().length<5)return;}
        if(['proof','complete_offline','cancel'].includes(op)){notes=window.prompt(op==='cancel'?'Confirm cancellation before handover, no parcel released, and record the reason:':'Record how the actual delivery and recipient receipt was independently verified:','');if(!notes||notes.trim().length<(op==='cancel'?5:10))return;}
        if(['cod_collection','refund','settlement'].includes(op)){
          const expected=op==='refund'?Number(row.health_refund_due_kes):op==='settlement'?Number(row.items_subtotal_kes):Number(row.grand_total_kes)-(row.cod_delivery_fee_status==='verified'?Number(row.delivery_fee_kes):0);
          const entered=window.prompt('Enter actual verified amount (expected KSh '+expected+'). No payment will be initiated:',String(expected));if(entered===null||!Number.isFinite(Number(entered))||Number(entered)!==expected)return;amount=Number(entered);
        }
        if(op==='refund'){notes=window.prompt('Original payer phone independently verified on original receipt and refund transfer (+254…):','');if(!notes)return;}
        if(!window.confirm('Record this verified Health order action? It will not initiate any payment.'))return;
        const original=button.textContent;button.disabled=true;button.textContent='Saving…';const feedback=$('#adminHealthOrderStatus');
        try{const {error}=await db.rpc('admin_health_order_operation',{p_order_id:row.id,p_action:op,p_reference:ref,p_amount:amount,p_notes:notes});if(error)throw error;if(feedback){feedback.textContent='Health order action recorded and audited.';feedback.className='form-status success';}await load();}
        catch(error){if(feedback){feedback.textContent=error.message||'Health order action failed.';feedback.className='form-status error';}}
        finally{button.disabled=false;button.textContent=original;}
      }));
      orderList.querySelectorAll('[data-health-cod-fee-action]').forEach((button)=>button.addEventListener('click',async()=>{
        const decision=button.dataset.healthCodFeeAction;
        const verified=decision==='verify';
        let notes=null;
        if(!verified){
          notes=window.prompt('Reason for rejecting this Health COD delivery-fee payment:','')||'';
          if(notes.trim().length<3)return;
        }
        if(verified&&!window.confirm('Confirm the full Health COD delivery fee arrived in the official LEOGO account? The remaining COD balance stays due at handover.'))return;
        const original=button.textContent;button.disabled=true;button.textContent=verified?'Verifying…':'Rejecting…';
        try{
          const {error}=await db.rpc('admin_review_health_cod_delivery_fee',{
            p_order_id:button.dataset.healthCodFeeOrder,
            p_verified:verified,
            p_notes:notes||null
          });
          if(error)throw error;
          const status=$('#adminHealthOrderStatus');
          if(status){
            status.textContent=verified
              ?'COD delivery fee verified. Handover remains subject to all order safety controls.'
              :'COD delivery-fee proof rejected. Health Partner remains blocked from LEOGO handover.';
            status.className='form-status success';
          }
          await load();
        }catch(error){
          const status=$('#adminHealthOrderStatus');
          if(status){status.textContent=error?.message||'Health COD delivery-fee action failed.';status.className='form-status error';}
        }finally{
          button.disabled=false;button.textContent=original;
        }
      }));
      orderList.querySelectorAll('[data-health-payment-action]').forEach((button)=>button.addEventListener('click',async()=>{
        const decision=button.dataset.healthPaymentAction;
        let notes=null;
        if(decision==='reject'){
          notes=window.prompt('Reason for rejecting this Health order payment:','')||'';
          if(notes.trim().length<3)return;
        }
        const original=button.textContent;button.disabled=true;button.textContent='Saving…';
        try{
          const {error}=await db.rpc('admin_review_health_medicine_order_payment',{
            p_order_id:button.dataset.healthPaymentOrder,
            p_decision:decision,
            p_notes:notes||null
          });
          if(error)throw error;
          const status=$('#adminHealthOrderStatus');
          if(status){status.textContent=decision==='verify'?'Payment verified. Preparation remains subject to all order safety controls.':'Payment rejected and both customer and Health Partner were notified.';status.className='form-status success';}
          await load();
        }catch(error){
          const status=$('#adminHealthOrderStatus');
          if(status){status.textContent=error?.message||'Health order payment action failed.';status.className='form-status error';}
        }finally{
          button.disabled=false;button.textContent=original;
        }
      }));
    }
  };

  let pendingLoad=null;
  let loadGeneration=0;
  const load=async()=>{
    if(pendingLoad)return pendingLoad;
    const generation=++loadGeneration;
    pendingLoad=(async()=>{
      const sessionResult=await db.auth.getSession();
      const userId=sessionResult?.data?.session?.user?.id;
      if(sessionResult.error||!userId){
        // Do not make protected RPCs with an unconfirmed Admin session.
        const message='Sign in to LEOGO Admin to load Health & Medicine records.';
        const orderList=$('#adminHealthOrderList');
        const partnerTable=$('#adminHealthPartnerTable');
        const productTable=$('#adminHealthProductTable');
        if(orderList)orderList.textContent=message;
        if(partnerTable)partnerTable.innerHTML='<tr><td colspan="6">'+esc(message)+'</td></tr>';
        if(productTable)productTable.innerHTML='<tr><td colspan="6">'+esc(message)+'</td></tr>';
        return;
      }
      const results=await Promise.allSettled([
        db.rpc('admin_list_health_medicine_network'),
        db.rpc('admin_list_health_medicine_orders'),
        db.rpc('admin_list_health_pharmacy_verifications'),
        db.rpc('admin_list_health_order_reconciliation')
      ]);
      const latest=await db.auth.getSession();
      if(generation!==loadGeneration || latest?.data?.session?.user?.id!==userId)return;
      const networkResult=results[0].status==='fulfilled'?results[0].value:null;
      const ordersResult=results[1].status==='fulfilled'?results[1].value:null;
      const networkError=results[0].status==='rejected'?results[0].reason:networkResult?.error;
      const ordersError=results[1].status==='rejected'?results[1].reason:ordersResult?.error;
      const directoryValid=!networkError&&Array.isArray(networkResult?.data?.partners)&&Array.isArray(networkResult?.data?.products);
      const ordersValid=!ordersError&&Array.isArray(ordersResult?.data);
      // Clear old account's data if a data source fails instead of presenting stale records.
      network=directoryValid?networkResult.data:{partners:[],products:[]};
      orders=ordersValid?ordersResult.data:[];
      const credentialResult=results[2].status==='fulfilled'?results[2].value:null;
      pharmacyChecksAvailable=!credentialResult?.error&&Array.isArray(credentialResult?.data);
      pharmacyChecks=new Map(pharmacyChecksAvailable?credentialResult.data.map(row=>[row.provider_id,row]):[]);
      const reconciliationResult=results[3].status==='fulfilled'?results[3].value:null;
      healthReconciliation=new Map(!reconciliationResult?.error&&Array.isArray(reconciliationResult?.data)?reconciliationResult.data.map(row=>[row.order_id,row]):[]);
      render();
      if(!directoryValid){
        console.warn('Health partners/products unavailable:',networkError||'Unexpected response');
        const message=esc(networkError?.message||'Health directory could not be loaded. Check access and select Refresh.');
        const partners=$('#adminHealthPartnerTable');
        const products=$('#adminHealthProductTable');
        if(partners)partners.innerHTML='<tr><td colspan="6">'+message+'</td></tr>';
        if(products)products.innerHTML='<tr><td colspan="6">'+message+'</td></tr>';
      }
      if(!ordersValid){
        console.warn('Health medicine orders unavailable:',ordersError||'Unexpected response');
        const node=$('#adminHealthOrderList');
        if(node)node.innerHTML='<div class="loading-card">'+esc(ordersError?.message||'Health orders could not be loaded. Check permissions and retry.')+'</div>';
      }
      const status=$('#adminHealthOrderStatus');
      if(status){
        if(!directoryValid||!ordersValid){
          status.textContent='Some Health & Medicine data could not load. Check Admin permissions or select Refresh.';
          status.className='form-status error';
        }else if(status.classList.contains('error')){
          status.textContent='';
          status.className='form-status';
        }
      }
      document.dispatchEvent(new CustomEvent('leogo:health-orders-refreshed'));
    })();
    const activeLoad=pendingLoad;
    try {await activeLoad;}
    catch(error){
      console.warn('Health & Medicine Admin load failed:',error);
      const status=$('#adminHealthOrderStatus');
      if(status){status.textContent=error?.message||'Health & Medicine could not load. Select Refresh to retry.';status.className='form-status error';}
      const node=$('#adminHealthOrderList');
      if(node && node.textContent.includes('Loading'))node.textContent='Health orders could not load. Select Refresh to retry.';
    }finally{if(pendingLoad===activeLoad)pendingLoad=null;}
  };
  db.auth.onAuthStateChange((event)=>{
    if(event==='SIGNED_OUT'){loadGeneration++;pendingLoad=null;network={partners:[],products:[]};orders=[];pharmacyChecks.clear();pharmacyChecksAvailable=false;healthReconciliation.clear();render();}
  });
  window.leogoLoadHealthMedicineAdmin=load;

  $('#refreshHealthMedicineAdmin')?.addEventListener('click',()=>load().catch(()=>{}));
  $('#adminHealthProductFilter')?.addEventListener('change',render);
  $('#adminHealthOrderFilter')?.addEventListener('change',render);
  $$('[data-admin-view="health"]').forEach((button)=>button.addEventListener('click',()=>window.setTimeout(()=>load().catch(()=>{}),50)));
})();
