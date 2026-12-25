// LEOGO Admin — Vacant Houses operations V1
(() => {
  'use strict';
  const db=window.leogoAdminDb;
  if(!db)return;
  const gate=window.leogoProtectedAdmin,permissions=['approvals.read','approvals.manage','settings.manage','fees.manage'];
  const $=(s,r=document)=>r.querySelector(s);
  const esc=(v='')=>String(v??'').replace(/[&<>"']/g,m=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
  const money=v=>'KSh '+Number(v||0).toLocaleString('en-KE',{maximumFractionDigits:2});
  const label=v=>String(v||'').replaceAll('_',' ').replace(/\b\w/g,c=>c.toUpperCase());
  const photoUrl=path=>{try{return db.storage.from('vacant-house-public-media').getPublicUrl(path).data.publicUrl||'';}catch{return '';}};
  let state={settings:{},summary:{},listings:[],live_listings:[],viewing_requests:[],payment_accounts:[]};
  let loading=false,loadVersion=0;

  const host=document.createElement('section');
  host.className='admin-panel';
  host.dataset.adminPanel='vacant_houses';
  host.innerHTML=`
    <div class="section-head"><div><span>PROPERTY MARKET</span><h2>Houses &amp; Property</h2><p>Approve property for rent or sale, configure Shopping Vouchers and viewing/access fees, verify payments, and control listing status.</p></div><button id="vhAdminRefresh" class="primary-button" type="button">↻ Refresh Property</button></div>
    <div class="vh-admin-summary">
      <article><span>Pending Listings</span><strong id="vhAdminPending">0</strong><small>Needs review</small></article>
      <article><span>Live Listings</span><strong id="vhAdminLive">0</strong><small>Rent + sale</small><button id="vhAdminManageLiveBtn" type="button">Manage listings ↓</button></article>
      <article><span>Occupied / Sold</span><strong id="vhAdminOccupied">0</strong><small>Hidden from public</small></article>
      <article><span>Payment Review</span><strong id="vhAdminPayments">0</strong><small>Viewing access fees</small></article>
      <article><span>Access Granted</span><strong id="vhAdminGranted">0</strong><small>Verified/waived</small></article>
    </div>
    <section class="content-card vh-live-management">
      <div class="card-head"><div><span>LIVE LISTINGS MANAGEMENT</span><h3>Manage Published Property</h3><p>Find a live property to suspend it, restore a suspended listing, or remove it from customer view while retaining its viewing and payment history.</p></div>
        <select id="vhAdminLiveFilter" aria-label="Filter live property listings"><option value="active">Live listings</option><option value="suspended">Suspended</option><option value="deleted">Removed</option><option value="all">All listings</option></select></div>
      <div id="vhAdminLiveListingList" class="vh-admin-list"><div class="loading-card">Loading live property listings…</div></div>
    </section>
    <section class="content-card vh-admin-settings">
      <div class="card-head"><div><span>ADMIN CONTROLS</span><h3>Property Market Rules</h3><p>The submission reward is credited once as non-withdrawable Shopping Voucher points only after another customer pays for the approved property’s viewing and Admin verifies the actual payment.</p></div></div>
      <form id="vhAdminSettingsForm" class="vh-admin-settings-form">
        <label class="switch-label"><input id="vhAdminEnabled" type="checkbox"><span>Houses &amp; Property module enabled</span></label>
        <label class="switch-label"><input id="vhAdminVoucherEnabled" type="checkbox"><span>Reward the first verified paid viewing</span></label>
        <label><span>Paid-viewing Shopping Voucher (KSh)</span><input id="vhAdminVoucher" type="number" min="0" max="1000000" step="1" required></label>
        <label><span>Viewing / exact-location access fee (KSh)</span><input id="vhAdminFee" type="number" min="0" max="1000000" step="1" required></label>
        <label><span>Viewing fee payment account</span><select id="vhAdminPaymentAccount"><option value="">Select active payment account</option></select></label>
        <button class="primary-button" type="submit">Save Property Settings</button>
      </form>
      <div id="vhAdminSettingsStatus" class="form-status"></div>
    </section>
    <div class="vh-admin-columns">
      <section class="content-card">
        <div class="card-head"><div><span>PROPERTY APPROVALS</span><h3>Submitted Property</h3><p>Exact address and contact are visible here for Admin verification, but never in the public property feed.</p></div><select id="vhAdminListingFilter"><option value="attention">Needs attention</option><option value="all">All listings</option><option value="approved">Approved</option><option value="occupied">Occupied / Sold</option><option value="rejected">Rejected</option></select></div>
        <div id="vhAdminListingList" class="vh-admin-list"><div class="loading-card">Loading property submissions…</div></div>
      </section>
      <section class="content-card">
        <div class="card-head"><div><span>VIEWING PAYMENTS</span><h3>Exact Location Access</h3><p>Verify the submitted payment reference before the customer can receive landlord/agent contact and exact location.</p></div><select id="vhAdminPaymentFilter"><option value="attention">Needs verification</option><option value="all">All requests</option><option value="verified">Verified</option><option value="rejected">Rejected</option></select></div>
        <div id="vhAdminRequestList" class="vh-admin-list"><div class="loading-card">Loading viewing requests…</div></div>
      </section>
    </div>
    <div id="vhAdminStatus" class="form-status"></div>`;
  document.querySelector('.admin-main')?.append(host);

  const setStatus=(message='',type='')=>{const e=$('#vhAdminStatus');if(e){e.textContent=message;e.className='form-status'+(type?' '+type:'');}};
  const setSettingsStatus=(message='',type='')=>{const e=$('#vhAdminSettingsStatus');if(e){e.textContent=message;e.className='form-status'+(type?' '+type:'');}};

  const renderSummary=()=>{
    const s=state.summary||{};
    [['vhAdminPending',s.pending_listings],['vhAdminLive',Number(s.vacant_listings||0)+Number(s.sale_listings||0)],['vhAdminOccupied',s.occupied_listings],['vhAdminPayments',s.pending_payments],['vhAdminGranted',s.verified_access]].forEach(([id,v])=>{const e=$('#'+id);if(e)e.textContent=Number(v||0).toLocaleString('en-KE');});
    const badge=$('#sidebarVacantHouseCount');
    if(badge){const n=Number(s.pending_listings||0)+Number(s.pending_payments||0);badge.textContent=n;badge.hidden=false;}
  };

  const renderSettings=()=>{
    const s=state.settings||{};
    $('#vhAdminEnabled').checked=Boolean(s.is_enabled);
    $('#vhAdminVoucherEnabled').checked=Boolean(s.voucher_enabled);
    $('#vhAdminVoucher').value=Number(s.submission_voucher_kes||0);
    $('#vhAdminFee').value=Number(s.viewing_access_fee_kes||0);
    const select=$('#vhAdminPaymentAccount');
    select.innerHTML='<option value="">Select active payment account</option>'+state.payment_accounts.map(a=>
      '<option value="'+esc(a.id)+'">'+esc(a.display_name||a.account_name||a.business_name||a.account_type)+'</option>'
    ).join('');
    select.value=s.payment_account_id||'';
  };

  const listingMatches=l=>{
    const f=$('#vhAdminListingFilter')?.value||'attention';
    if(f==='all')return true;
    if(f==='attention')return ['pending','under_review'].includes(l.approval_status);
    if(f==='occupied')return ['occupied','sold'].includes(l.availability_status);
    return l.approval_status===f;
  };

  const renderListings=()=>{
    const list=$('#vhAdminListingList');
    const rows=state.listings.filter(listingMatches);
    if(!rows.length){list.innerHTML='<div class="loading-card">No property submissions in this filter.</div>';return;}
    list.innerHTML=rows.map(l=>{
      const img=photoUrl((l.photo_paths||[])[0]);
      const pending=['pending','under_review'].includes(l.approval_status);
      const forSale=l.listing_purpose==='sale';
      const availability=forSale && l.availability_status==='vacant' ? 'Available' : label(l.availability_status);
      const price=forSale?l.sale_price_kes:l.monthly_rent_kes;
      const priceLabel=forSale?'Sale Price':'Monthly Rent';
      const saleDetails=forSale
        ? (l.property_size_text?'<p><b>Property size:</b> '+esc(l.property_size_text)+'</p>':'')+
          (l.ownership_note?'<p><b>Ownership / title:</b> '+esc(l.ownership_note)+'</p>':'')
        : '<p><b>Deposit:</b> '+esc(money(l.deposit_kes))+'</p>';
      const statusButtons=forSale
        ? '<button data-vh-status="'+esc(l.id)+'" data-status="vacant">Mark Available</button><button data-vh-status="'+esc(l.id)+'" data-status="sold">Mark Sold</button><button data-vh-status="'+esc(l.id)+'" data-status="archived">Archive</button>'
        : '<button data-vh-status="'+esc(l.id)+'" data-status="vacant">Mark Vacant</button><button data-vh-status="'+esc(l.id)+'" data-status="occupied">Mark Occupied</button><button data-vh-status="'+esc(l.id)+'" data-status="archived">Archive</button>';
      return '<article class="vh-admin-card">'+
        '<div class="vh-admin-photo">'+(img?'<img src="'+esc(img)+'" alt="'+esc(l.title)+'">':'<span>🏠</span>')+'</div>'+
        '<div class="vh-admin-copy"><div class="vh-admin-card-head"><div><span>'+esc(l.listing_reference)+' · '+(forSale?'FOR SALE':'FOR RENT')+'</span><h4>'+esc(l.title)+'</h4></div><b>'+esc(label(l.approval_status))+' · '+esc(availability)+'</b></div>'+
        '<div class="vh-admin-facts"><span><small>'+priceLabel+'</small>'+esc(money(price))+'</span><span><small>General area</small>'+esc(l.area_estate+', '+l.sub_county+', '+l.county)+'</span><span><small>Submitter</small>'+esc(l.submitter_name||'Customer')+' · '+esc(label(l.submitter_role))+'</span></div>'+
        '<details><summary>Property & private verification details</summary><div class="vh-admin-private">'+saleDetails+'<p><b>Contact:</b> '+esc(l.contact_name||'—')+' · '+esc(l.contact_phone||'—')+'</p><p><b>Exact address:</b> '+esc(l.exact_address||'—')+'</p><p><b>Landmark:</b> '+esc(l.landmark||'—')+'</p><p><b>Coordinates:</b> '+esc(l.latitude??'—')+', '+esc(l.longitude??'—')+'</p>'+(l.maps_link?'<p><a href="'+esc(l.maps_link)+'" target="_blank" rel="noopener">Open submitted map link ↗</a></p>':'')+'<p>'+esc(l.description||'')+'</p>'+(l.video_path?'<div class="vh-admin-video-container"><button type="button" data-vh-video="'+esc(l.id)+'">▶ Preview submitted video</button></div>':'')+'</div></details>'+
        (l.submitter_role==='tenant'?'<p>Tenant permission declaration: '+(l.tenant_authorized_at?'Recorded — verify with landlord':'Not recorded')+'</p>':'')+
        (Number(l.voucher_amount_kes)>0?'<div class="vh-admin-voucher">🎁 '+esc(money(l.voucher_amount_kes))+' Shopping Voucher credited</div>':Number(l.voucher_pending_kes)>0?'<div class="vh-admin-voucher">🎁 '+esc(money(l.voucher_pending_kes))+' awaiting first verified paid viewing</div>':'')+
        '<div class="vh-admin-actions">'+
          (pending?'<button data-vh-review="'+esc(l.id)+'" data-action="approve" class="approve">Approve & Publish</button><button data-vh-review="'+esc(l.id)+'" data-action="under_review">Under Review</button><button data-vh-review="'+esc(l.id)+'" data-action="reject" class="reject">Reject</button>':'')+
          (l.approval_status==='approved'?statusButtons:'')+
        '</div></div></article>';
    }).join('');
  };

  const liveListingMatches=l=>{
    const filter=$('#vhAdminLiveFilter')?.value||'active';
    if(filter==='deleted')return Boolean(l.deleted_at);
    if(filter==='suspended')return l.approval_status==='suspended'&&!l.deleted_at;
    if(filter==='active')return l.approval_status==='approved'&&!l.deleted_at;
    return true;
  };

  const renderLiveListings=()=>{
    const list=$('#vhAdminLiveListingList');
    const rows=(state.live_listings||[]).filter(liveListingMatches);
    if(!rows.length){list.innerHTML='<div class="loading-card">No listings in this filter.</div>';return;}
    list.innerHTML=rows.map(l=>{
      const deleted=Boolean(l.deleted_at);
      const suspended=l.approval_status==='suspended'&&!deleted;
      const sale=l.listing_purpose==='sale';
      const price=sale?money(l.sale_price_kes):money(l.monthly_rent_kes)+' / month';
      const status=deleted?'Removed from customer view':suspended?'Suspended':label(l.availability_status);
      const actions=deleted
        ? '<button data-vh-live-action="restore" data-id="'+esc(l.id)+'" class="approve">Restore Listing</button>'
        : suspended
          ? '<button data-vh-live-action="restore" data-id="'+esc(l.id)+'" class="approve">Restore Listing</button><button data-vh-live-action="delete" data-id="'+esc(l.id)+'" class="reject">Delete Listing</button>'
          : '<button data-vh-live-action="suspend" data-id="'+esc(l.id)+'">Suspend Listing</button><button data-vh-live-action="delete" data-id="'+esc(l.id)+'" class="reject">Delete Listing</button>';
      return '<article class="vh-admin-request"><div class="vh-admin-card-head"><div><span>'+esc(l.listing_reference)+' · '+(sale?'FOR SALE':'FOR RENT')+'</span><h4>'+esc(l.title)+'</h4></div><b>'+esc(status)+'</b></div>'+
        '<p><strong>'+esc(price)+'</strong> · '+esc([l.area_estate,l.sub_county,l.county].filter(Boolean).join(', '))+'</p>'+
        (l.admin_notes?'<p>Admin note: '+esc(l.admin_notes)+'</p>':'')+
        (deleted?'<p>This listing is hidden from customers. Its viewing requests and payment history are retained.</p>':'')+
        '<div class="vh-admin-actions">'+actions+'</div></article>';
    }).join('');
  };

  const requestMatches=r=>{
    const f=$('#vhAdminPaymentFilter')?.value||'attention';
    if(f==='all')return true;
    if(f==='attention')return r.payment_status==='submitted';
    return r.payment_status===f;
  };

  const renderRequests=()=>{
    const list=$('#vhAdminRequestList');
    const rows=state.viewing_requests.filter(requestMatches);
    if(!rows.length){list.innerHTML='<div class="loading-card">No viewing requests in this filter.</div>';return;}
    list.innerHTML=rows.map(r=>
      '<article class="vh-admin-request">'+
        '<div class="vh-admin-card-head"><div><span>'+esc(r.request_reference)+' · '+(r.listing_purpose==='sale'?'FOR SALE':'FOR RENT')+'</span><h4>'+esc(r.title)+'</h4></div><b>'+esc(label(r.payment_status))+'</b></div>'+
        '<p><strong>'+esc(r.customer_name||'Customer')+'</strong> · '+esc(r.customer_phone||'No saved phone')+'</p>'+
        '<div class="vh-admin-payment-ref"><small>Expected fee</small><strong>'+esc(money(r.fee_amount_kes))+'</strong><small>Submitted reference</small><code>'+esc(r.normalized_payment_reference||r.payment_reference||'—')+'</code><small>Receiving account captured on submission</small><strong>'+esc(r.receiving_account_snapshot?[r.receiving_account_snapshot.display_name,r.receiving_account_snapshot.paybill_number,r.receiving_account_snapshot.till_number,r.receiving_account_snapshot.account_number].filter(Boolean).join(' · '):'Not captured — investigate before verification')+'</strong></div>'+
        (r.preferred_viewing_at?'<p>Preferred viewing: '+esc(new Date(r.preferred_viewing_at).toLocaleString('en-KE'))+'</p>':'')+
        (r.customer_message?'<p>Message: '+esc(r.customer_message)+'</p>':'')+
        (r.admin_notes?'<p>Admin note: '+esc(r.admin_notes)+'</p>':'')+
        (r.payment_status==='submitted'?'<div class="vh-admin-actions"><button data-vh-payment="'+esc(r.id)+'" data-action="verify" class="approve">Verify & Unlock Details</button><button data-vh-payment="'+esc(r.id)+'" data-action="reject" class="reject">Reject Payment</button></div>':'')+
      '</article>'
    ).join('');
  };

  const render=()=>{renderSummary();renderSettings();renderListings();renderLiveListings();renderRequests();};

  const load=async()=>{
    const token=gate?.capture(permissions);if(!token||loading)return;
    const version=++loadVersion;loading=true;
    setStatus('Loading property marketplace…');
    try{
      const [{data,error},{data:liveListings,error:liveError}]=await Promise.all([
        db.rpc('admin_get_vacant_house_dashboard'),
        db.rpc('admin_get_vacant_house_live_listings')
      ]);
      if(version!==loadVersion||!gate.current(token,permissions))return;
      if(error)throw error;
      if(liveError)throw liveError;
      state={...state,...(data||{}),live_listings:Array.isArray(liveListings)?liveListings:[]};
      render();
      setStatus('Property marketplace synchronized.','success');
    }catch(e){if(version===loadVersion&&gate.current(token,permissions))setStatus(e.message||'Property marketplace could not load.','error');}
    finally{if(version===loadVersion)loading=false;}
  };

  $('#vhAdminRefresh').addEventListener('click',load);
  $('#vhAdminManageLiveBtn').addEventListener('click',()=>$('#vhAdminLiveListingList').scrollIntoView({behavior:'smooth',block:'center'}));
  $('#vhAdminListingFilter').addEventListener('change',renderListings);
  $('#vhAdminLiveFilter').addEventListener('change',renderLiveListings);
  $('#vhAdminPaymentFilter').addEventListener('change',renderRequests);

  $('#vhAdminLiveListingList').addEventListener('click',async ev=>{
    const button=ev.target.closest('[data-vh-live-action]');
    if(!button)return;
    const action=button.dataset.vhLiveAction;
    const listing=state.live_listings.find(item=>item.id===button.dataset.id);
    if(!listing)return;
    if(action==='delete'&&!window.confirm('Delete "'+listing.title+'" from the customer property marketplace? Its viewing and payment history will be retained.'))return;
    const notes=action==='suspend'?window.prompt('Optional reason for suspending this listing:',''):
      action==='delete'?window.prompt('Optional note for the audit record:',''):'';
    try{
      button.disabled=true;
      const {error}=await db.rpc('admin_manage_vacant_house_listing',{
        p_listing_id:listing.id,p_action:action,p_notes:String(notes||'').trim()||null
      });
      if(error)throw error;
      setStatus(action==='delete'?'Listing removed from customer view. History was retained.':action==='suspend'?'Listing suspended.':'Listing restored.','success');
      await load();
    }catch(error){button.disabled=false;setStatus(error.message||'Could not update this listing.','error');}
  });

  $('#vhAdminSettingsForm').addEventListener('submit',async ev=>{
    ev.preventDefault();
    setSettingsStatus('Saving property settings…');
    try{
      const {error}=await db.rpc('admin_save_vacant_house_settings',{
        p_is_enabled:$('#vhAdminEnabled').checked,
        p_voucher_enabled:$('#vhAdminVoucherEnabled').checked,
        p_submission_voucher_kes:Number($('#vhAdminVoucher').value||0),
        p_viewing_access_fee_kes:Number($('#vhAdminFee').value||0)
      });
      if(error)throw error;
      const account=$('#vhAdminPaymentAccount').value;
      if(account && account!==String(state.settings.payment_account_id||'')){
        const assigned=await db.rpc('admin_assign_payment_account',{p_function_code:'vacant_house_viewing',p_account_id:account});
        if(assigned.error)throw assigned.error;
      }
      setSettingsStatus('Property settings saved.','success');
      await load();
    }catch(e){setSettingsStatus(e.message||'Could not save settings.','error');}
  });

  $('#vhAdminListingList').addEventListener('click',async ev=>{
    const preview=ev.target.closest('[data-vh-video]');
    if(preview){
      const listing=state.listings.find(item=>item.id===preview.dataset.vhVideo);
      if(!listing?.video_path)return;
      preview.disabled=true;
      try{
        const {data,error}=await db.storage.from('vacant-house-videos').createSignedUrl(listing.video_path,600);
        if(error)throw error;
        const video=document.createElement('video');
        video.controls=true;video.playsInline=true;video.preload='metadata';
        video.className='vh-admin-video';video.src=data.signedUrl;
        video.setAttribute('aria-label','Submitted property video for review');
        preview.replaceWith(video);
      }catch(error){preview.disabled=false;setStatus(error.message||'Unable to preview property video.','error');}
      return;
    }
    const review=ev.target.closest('[data-vh-review]');
    const status=ev.target.closest('[data-vh-status]');
    try{
      if(review){
        const action=review.dataset.action;
        const notes=action==='reject'?window.prompt('Reason for rejection:',''):(action==='under_review'?window.prompt('Optional review note:',''):'');
        if(action==='reject' && !String(notes||'').trim())return;
        if(action==='approve'&&!window.confirm('Confirm the property is genuinely available, the photos are correct and the owner/landlord has authorized the contact and location details?'))return;
        review.disabled=true;
        const {error}=await db.rpc('admin_review_vacant_house_listing',{p_listing_id:review.dataset.vhReview,p_decision:action,p_notes:String(notes||'').trim()||null});
        if(error)throw error;
        setStatus(action==='approve'?'House approved and published. Any eligible voucher awaits the first verified paid viewing.':'House review updated.','success');
        await load();
      }
      if(status){
        const next=status.dataset.status;
        const notes=window.prompt('Optional Admin note for '+label(next)+':','');
        status.disabled=true;
        const {error}=await db.rpc('admin_set_vacant_house_availability',{p_listing_id:status.dataset.vhStatus,p_status:next,p_notes:String(notes||'').trim()||null});
        if(error)throw error;
        setStatus('House marked '+label(next)+'.','success');
        await load();
      }
    }catch(e){setStatus(e.message||'Action failed.','error');if(review)review.disabled=false;if(status)status.disabled=false;}
  });

  $('#vhAdminRequestList').addEventListener('click',async ev=>{
    const button=ev.target.closest('[data-vh-payment]');
    if(!button)return;
    const action=button.dataset.action;
    const notes=action==='reject'?window.prompt('Reason payment was not verified:',''):'';
    if(action==='reject'&&!String(notes||'').trim())return;
    try{
      button.disabled=true;
      const {data,error}=await db.rpc('admin_review_vacant_house_viewing_payment',{p_request_id:button.dataset.vhPayment,p_decision:action,p_notes:String(notes||'').trim()||null});
      if(error)throw error;
      setStatus(action==='verify'?'Payment verified. Exact location and contact are now unlocked for this customer.'+(Number(data?.voucher_credited_kes)>0?' '+money(data.voucher_credited_kes)+' Shopping Voucher was credited to the property submitter.':''):'Payment rejected. Customer can correct and resubmit.','success');
      await load();
    }catch(e){setStatus(e.message||'Payment review failed.','error');button.disabled=false;}
  });

  document.querySelectorAll('.admin-nav [data-admin-view="vacant_houses"]').forEach(button=>button.addEventListener('click',()=>setTimeout(load,0)));
  window.leogoVacantHousesAdmin={activate:load};
  gate?.watch(permissions,load,()=>{++loadVersion;loading=false;state={settings:{},summary:{},listings:[],live_listings:[],viewing_requests:[],payment_accounts:[]};render();setStatus('Waiting for verified Admin access…');});
})();