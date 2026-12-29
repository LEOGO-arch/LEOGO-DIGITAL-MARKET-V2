// LEOGO DIGITAL MARKET V2 — Phase 1(A) visual foundation interactions.
(() => {
  'use strict';

  const partnerShareTarget=(()=>{
    try{
      const params=new URLSearchParams(window.location.search);
      const type=String(params.get('partner_type')||'').trim();
      const id=String(params.get('partner_id')||'').trim();
      const name=String(params.get('partner_name')||'').trim();
      return type&&id?{type,id,name,handled:false}:null;
    }catch(_error){return null;}
  })();

  const sharedProductTarget=(()=>{
    try{
      const params=new URLSearchParams(window.location.search);
      const id=String(params.get('product_id')||'').trim();
      const category=String(params.get('product_category')||'').trim();
      return id?{id,category,handled:false}:null;
    }catch(_error){return null;}
  })();
  const shareProduct=async({id,name,category,price})=>{
    if(!id)return false;
    const url=new URL(window.location.href);
    url.search='';
    url.hash='';
    url.searchParams.set('product_id',String(id));
    if(category)url.searchParams.set('product_category',String(category));
    const title=String(name||'LEOGO product');
    const text='See '+title+(price?' at '+price:'')+' on LEOGO DIGITAL MARKET.';
    try{
      if(navigator.share){await navigator.share({title,text,url:url.toString()});return true;}
    }catch(error){if(error?.name==='AbortError')return false;}
    try{
      await navigator.clipboard.writeText(url.toString());
      window.alert('LEOGO product link copied. You can now share it.');
    }catch(_error){window.prompt('Copy this LEOGO product link:',url.toString());}
    return true;
  };

  const buildPartnerShareUrl=({type,id,name=''})=>{
    const url=new URL(window.location.href);
    url.hash='';
    url.search='';
    url.searchParams.set('partner_type',String(type||''));
    url.searchParams.set('partner_id',String(id||''));
    if(name)url.searchParams.set('partner_name',String(name).slice(0,100));
    else url.searchParams.delete('partner_name');
    return url.toString();
  };

  const sharePartnerStorefront=async({type,id,name='LEOGO Partner',label=''})=>{
    if(!type||!id)return false;
    const url=buildPartnerShareUrl({type,id,name});
    const title='View '+name+' on LEOGO';
    const text=label||('See approved products or services from '+name+' on LEOGO Digital Market.');
    try{
      if(navigator.share){
        await navigator.share({title,text,url});
        return true;
      }
    }catch(error){
      if(error?.name==='AbortError')return false;
    }
    try{
      await navigator.clipboard.writeText(url);
      window.alert('LEOGO partner link copied. You can now share it.');
      return true;
    }catch(_error){
      window.prompt('Copy this LEOGO partner link:',url);
      return true;
    }
  };

  window.leogoPartnerShare={
    share:sharePartnerStorefront,
    buildUrl:buildPartnerShareUrl,
    getTarget:(type='')=>{
      if(!partnerShareTarget||partnerShareTarget.handled)return null;
      return !type||partnerShareTarget.type===type?partnerShareTarget:null;
    },
    markHandled:()=>{if(partnerShareTarget)partnerShareTarget.handled=true;}
  };

  document.addEventListener('click',(event)=>{
    const productButton=event.target.closest?.('[data-share-product]');
    if(productButton){
      event.preventDefault();
      void shareProduct({
        id:productButton.dataset.productId,
        name:productButton.dataset.productName,
        category:productButton.dataset.productCategory,
        price:productButton.dataset.productPrice
      });
      return;
    }
    const button=event.target.closest?.('[data-share-partner]');
    if(!button)return;
    event.preventDefault();
    sharePartnerStorefront({
      type:button.dataset.partnerType||'',
      id:button.dataset.partnerId||'',
      name:button.dataset.partnerName||'LEOGO Partner',
      label:button.dataset.partnerShareText||''
    }).catch(()=>{});
  });

  // Initialize shared customer cart state before any auth/data events can call
  // checkout helpers. Keeping this above event registration prevents temporal
  // dead-zone failures during fast session restoration on mobile.
  const testCartStorageKey = 'leogo_marketplace_cart_v1';
  let testCart = [];
  try {
    const savedCart = JSON.parse(localStorage.getItem(testCartStorageKey) || '[]');
    testCart = Array.isArray(savedCart) ? savedCart : [];
  } catch {
    testCart = [];
  }
  // Weekend Shopping gets only product IDs and quantities, never browser prices.
  window.leogoWeekendCartSnapshot=()=>testCart.map(item=>({productId:item.productId,variantId:item.variantId||null,quantity:item.quantity,sourceType:item.sourceType}));
  const cartItemSource=(item)=>item?.sourceType==='health_medicine'?'health_medicine':'seller';
  const cartHasSource=(source)=>testCart.some((item)=>cartItemSource(item)===source);
  // Local estimates require a known Seller origin matching the buyer.
  function cartRequiresRouteQuote(items,destination,zone){
    if(zone==='pickup')return false;
    const sellerItems=(items||[]).filter(item=>cartItemSource(item)==='seller');
    if(!sellerItems.length)return false;
    const norm=value=>String(value||'').trim().toLowerCase().replace(/\s+county$/,'');
    const buyer=norm(destination);
    return !buyer||sellerItems.some(item=>{
      const origin=norm(item.dispatchCounty||item.sellerRegisteredCounty);
      return !origin||origin!==buyer;
    });
  }
  function updateCartDispatchMetadata(item,product){
    const dispatch=String(product?.dispatch_county||'');
    const registered=String(product?.seller_registered_county||'');
    const changed=item.dispatchCounty!==dispatch||item.sellerRegisteredCounty!==registered;
    item.dispatchCounty=dispatch;item.sellerRegisteredCounty=registered;
    return changed;
  }

  // Lipa Pole Pole settings can finish loading while the page is still restoring
  // the customer session. Use a harmless placeholder until the full renderer is assigned.
  let renderLppAccounts = () => {};

  // Official LEOGO V2 logo presentation. This overrides the earlier temporary
  // recreated-logo styling without disturbing the locked project foundation.
  const style = document.createElement('style');
  style.textContent = `
    .official-header-logo{width:48px;height:48px;object-fit:cover;border-radius:12px;display:block}
    .visual-card{background:#fff!important;padding:18px!important;display:flex!important;align-items:center!important;justify-content:center!important}
    .visual-card>.official-hero-logo{display:block!important;width:100%!important;height:100%!important;object-fit:contain!important;border-radius:18px}
    @media(max-width:600px){.official-header-logo{width:40px;height:40px}.brand strong{display:none}.visual-card{padding:10px!important}}
  `;
  document.head.appendChild(style);

  const searchForm = document.getElementById('searchForm');
  const searchInput = document.getElementById('searchInput');
  const headerSearch = document.getElementById('headerSearch');
  const headerSearchInput = document.getElementById('headerSearchInput');
  const globalSearchResults = document.getElementById('globalSearchResults');
  const requestModal = document.getElementById('requestModal');
  const openRequestForm = document.getElementById('openRequestForm');
  const requestForm = document.getElementById('customerRequestForm');
  const requestPinButton = document.getElementById('pinRequestLocation');
  const requestPinStatus = document.getElementById('requestPinStatus');
  const requestCoordinates = document.getElementById('requestCoordinates');
  const requestFormStatus = document.getElementById('requestFormStatus');
  const publicLookingRequestList = document.getElementById('publicLookingRequestList');
  let publicLookingRequests = [];

  const closeRequestModal = () => {
    if (!requestModal) return;
    requestModal.classList.remove('is-open');
    requestModal.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('request-modal-open');
    openRequestForm?.focus();
  };

  const showRequestModal = () => {
    if (!requestModal) return;
    const user=window.leogoAuth?.getUser?.();
    const fullName=user?.user_metadata?.full_name||'';
    const phone=user?.user_metadata?.phone||'';
    const nameField=document.getElementById('requestName');
    const phoneField=document.getElementById('requestPhone');
    if(nameField&&!nameField.value&&fullName)nameField.value=fullName;
    if(phoneField&&!phoneField.value&&phone)phoneField.value=phone;
    requestModal.classList.add('is-open');
    requestModal.setAttribute('aria-hidden', 'false');
    document.body.classList.add('request-modal-open');
    requestFormStatus.textContent = '';
    window.setTimeout(() => document.getElementById('requestName')?.focus(), 50);
  };

  openRequestForm?.addEventListener('click', showRequestModal);
  requestModal?.querySelectorAll('[data-close-request-modal]').forEach((button) => {
    button.addEventListener('click', closeRequestModal);
  });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && requestModal?.classList.contains('is-open')) closeRequestModal();
  });

  requestPinButton?.addEventListener('click', () => {
    if (!navigator.geolocation) {
      requestPinStatus.textContent = 'Location pinning is not supported on this device.';
      return;
    }
    requestPinButton.disabled = true;
    requestPinStatus.textContent = 'Getting your location…';
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => {
        requestCoordinates.value = coords.latitude.toFixed(6) + ',' + coords.longitude.toFixed(6);
        requestPinStatus.textContent = '✓ Location pinned. It will remain private for administrators.';
        requestPinButton.disabled = false;
      },
      () => {
        requestPinStatus.textContent = 'Location could not be pinned. You can continue without it or paste a location link.';
        requestPinButton.disabled = false;
      },
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 60000 }
    );
  });

  const renderPublicLookingRequests=()=>{
    if(!publicLookingRequestList)return;
    const rows=publicLookingRequests.slice(0,8);
    publicLookingRequestList.innerHTML=rows.length?rows.map((item)=>{
      const urgency=String(item.urgency||'normal').replaceAll('_',' ');
      const icon=item.urgency==='very_urgent'?'🚨':item.urgency==='urgent'?'⚡':'🔎';
      const budget=Number(item.budget_kes||0)>0?' · Budget KSh '+Number(item.budget_kes).toLocaleString('en-KE',{maximumFractionDigits:0}):'';
      return '<div class="clip-row">'+
        '<span class="clip-icon">'+icon+'</span>'+
        '<div><b>'+String(item.public_title||((item.public_name||'Customer')+' needs '+item.request_details)).replace(/[&<>"']/g,(m)=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]))+'</b>'+
        '<small>'+urgency.replace(/\\b\\w/g,(m)=>m.toUpperCase())+budget+'</small></div>'+
        '<span class="clip-tag">APPROVED</span>'+
      '</div>';
    }).join(''):'<div class="customer-empty-state compact"><span>🔎</span><h4>No approved requests yet</h4><p>Customer requests will appear here after LEOGO Admin approval.</p></div>';
  };

  const loadPublicLookingRequests=async()=>{
    const client=window.leogoAuth?.client;
    if(!client||!publicLookingRequestList)return;
    const {data,error}=await client.rpc('customer_public_looking_requests');
    if(error){
      publicLookingRequestList.innerHTML='<div class="customer-empty-state compact"><span>⚠️</span><h4>Requests could not load</h4><p>Please refresh and try again.</p></div>';
      return;
    }
    publicLookingRequests=Array.isArray(data)?data:[];
    renderPublicLookingRequests();
  };

  requestForm?.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!requestForm.reportValidity()) return;

    const client=window.leogoAuth?.client;
    const user=window.leogoAuth?.getUser?.();
    if(!client||!user){
      requestFormStatus.textContent='Please log in before submitting a request.';
      window.leogoAuth?.requireLogin?.('Please log in before submitting what you are looking for.');
      return;
    }

    const submitButton=requestForm.querySelector('button[type="submit"]');
    const originalText=submitButton?.textContent||'Submit for Approval';
    const coordinates=String(requestCoordinates?.value||'').split(',').map((v)=>Number(v.trim()));
    const hasCoordinates=coordinates.length===2&&coordinates.every(Number.isFinite);

    try{
      if(submitButton){submitButton.disabled=true;submitButton.textContent='Submitting…';}
      requestFormStatus.textContent='Sending your request securely to LEOGO Admin…';
      const budgetRaw=document.getElementById('requestBudget').value;
      const {error}=await client.rpc('customer_submit_looking_request',{
        p_requester_name:document.getElementById('requestName').value.trim(),
        p_phone:document.getElementById('requestPhone').value.trim(),
        p_location:document.getElementById('requestLocation').value.trim(),
        p_request_details:document.getElementById('requestDetails').value.trim(),
        p_urgency:document.getElementById('requestUrgency').value,
        p_budget_kes:budgetRaw?Number(budgetRaw):null,
        p_location_link:document.getElementById('requestLocationLink').value.trim()||null,
        p_latitude:hasCoordinates?coordinates[0]:null,
        p_longitude:hasCoordinates?coordinates[1]:null
      });
      if(error)throw error;
      requestFormStatus.textContent='✓ Submitted successfully. LEOGO Admin must approve it before it appears publicly.';
      requestForm.reset();
      if(requestCoordinates)requestCoordinates.value='';
      if(requestPinStatus)requestPinStatus.textContent='';
      window.setTimeout(()=>closeRequestModal(),1600);
    }catch(error){
      requestFormStatus.textContent=error?.message||'Your request could not be submitted. Please try again.';
    }finally{
      if(submitButton){submitButton.disabled=false;submitButton.textContent=originalText;}
    }
  });

  window.setTimeout(()=>loadPublicLookingRequests().catch(()=>{}),700);

  const sellingModal = document.getElementById('sellingModal');
  const openSellingForm = document.getElementById('openSellingForm');
  const sellingForm = document.getElementById('customerSellingForm');
  const sellingItemImage = document.getElementById('sellingItemImage');
  const sellingItemImageName = document.getElementById('sellingItemImageName');
  const sellingProof = document.getElementById('sellingProof');
  const ownershipFileName = document.getElementById('ownershipFileName');
  const sellingFormStatus = document.getElementById('sellingFormStatus');

  const safeUploadExtension = (file, fallback = 'jpg') => {
    const name = String(file?.name || '');
    const ext = name.includes('.') ? name.split('.').pop().toLowerCase().replace(/[^a-z0-9]/g,'') : '';
    return ext || fallback;
  };

  const personalSaleEligibility = async () => {
    const client = window.leogoAuth?.client;
    const user = window.leogoAuth?.getUser?.();
    if (!client || !user) return { authenticated:false, eligible:true, is_seller:false };
    const { data, error } = await client.rpc('customer_personal_sale_eligibility');
    if (error) throw error;
    return data || { authenticated:true, eligible:true, is_seller:false };
  };

  const refreshPersonalSaleEligibility = async () => {
    if (!openSellingForm) return;
    try {
      const eligibility = await personalSaleEligibility();
      openSellingForm.hidden = Boolean(eligibility?.is_seller);
      openSellingForm.dataset.sellerRestricted = eligibility?.is_seller ? 'true' : 'false';
    } catch (error) {
      console.warn('Personal sale eligibility check failed:', error);
      openSellingForm.hidden = false;
    }
  };

  const closeSellingModal = () => {
    if (!sellingModal) return;
    sellingModal.classList.remove('is-open');
    sellingModal.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('selling-modal-open');
    openSellingForm?.focus();
  };

  const showSellingModal = async () => {
    if (!sellingModal) return;

    if (window.leogoAuth?.isAuthenticated?.()) {
      try {
        const eligibility = await personalSaleEligibility();
        if (!eligibility?.eligible) {
          sellingFormStatus.textContent = eligibility?.reason || 'Registered Sellers must use the LEOGO Partner Portal.';
          return;
        }
      } catch (error) {
        console.warn('Could not verify personal-sale eligibility:', error);
      }
    }

    const user = window.leogoAuth?.getUser?.();
    const fullName = user?.user_metadata?.full_name || '';
    const phone = user?.user_metadata?.phone || '';
    const nameField = document.getElementById('sellingName');
    const phoneField = document.getElementById('sellingPhone');
    if (nameField && !nameField.value && fullName) nameField.value = fullName;
    if (phoneField && !phoneField.value && phone) phoneField.value = phone;

    sellingModal.classList.add('is-open');
    sellingModal.setAttribute('aria-hidden', 'false');
    document.body.classList.add('selling-modal-open');
    sellingFormStatus.textContent = '';
    window.setTimeout(() => document.getElementById('sellingName')?.focus(), 50);
  };

  openSellingForm?.addEventListener('click', showSellingModal);
  sellingModal?.querySelectorAll('[data-close-selling-modal]').forEach((button) => {
    button.addEventListener('click', closeSellingModal);
  });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && sellingModal?.classList.contains('is-open')) closeSellingModal();
  });

  sellingItemImage?.addEventListener('change', () => {
    sellingItemImageName.textContent = sellingItemImage.files?.[0]?.name || 'No item picture selected';
  });
  sellingProof?.addEventListener('change', () => {
    ownershipFileName.textContent = sellingProof.files?.[0]?.name || 'No document selected';
  });

  sellingForm?.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!sellingForm.reportValidity()) return;

    const client = window.leogoAuth?.client;
    const user = window.leogoAuth?.getUser?.();
    if (!client || !user) {
      sellingFormStatus.textContent = 'Please log in before submitting your item.';
      window.leogoAuth?.requireLogin?.('Please log in before submitting an item for sale.');
      return;
    }

    const submitButton = sellingForm.querySelector('button[type="submit"]');
    const originalText = submitButton?.textContent || 'Submit for Approval';
    const uploaded = [];

    try {
      if (submitButton) {
        submitButton.disabled = true;
        submitButton.textContent = 'Checking account…';
      }
      sellingFormStatus.textContent = 'Checking that this is a non-Seller customer account…';

      const eligibility = await personalSaleEligibility();
      if (!eligibility?.eligible) {
        throw new Error(eligibility?.reason || 'Registered Sellers must use the LEOGO Partner Portal.');
      }

      const itemFile = sellingItemImage?.files?.[0];
      const proofFile = sellingProof?.files?.[0] || null;
      if (!itemFile) throw new Error('Add a clear picture of the item you are selling.');
      if (!['image/jpeg','image/png','image/webp'].includes(itemFile.type)) {
        throw new Error('Item picture must be JPG, PNG or WebP.');
      }

      if (submitButton) submitButton.textContent = 'Uploading item…';
      sellingFormStatus.textContent = 'Uploading your item picture securely…';

      const itemPath = user.id+'/'+crypto.randomUUID()+'.'+safeUploadExtension(itemFile);
      const itemUpload = await client.storage.from('customer-sale-media').upload(itemPath,itemFile,{upsert:false,contentType:itemFile.type});
      if (itemUpload.error) throw itemUpload.error;
      uploaded.push({bucket:'customer-sale-media',path:itemPath});

      let proofPath = null;
      if (proofFile) {
        if (submitButton) submitButton.textContent = 'Uploading proof…';
        proofPath = user.id+'/'+crypto.randomUUID()+'.'+safeUploadExtension(proofFile, proofFile.type === 'application/pdf' ? 'pdf' : 'jpg');
        const proofUpload = await client.storage.from('customer-sale-verification').upload(proofPath,proofFile,{upsert:false,contentType:proofFile.type});
        if (proofUpload.error) throw proofUpload.error;
        uploaded.push({bucket:'customer-sale-verification',path:proofPath});
      }

      if (submitButton) submitButton.textContent = 'Sending to Admin…';
      sellingFormStatus.textContent = 'Sending your personal item to LEOGO Admin for approval…';

      const { data, error } = await client.rpc('customer_submit_personal_sale',{
        p_seller_name: document.getElementById('sellingName').value.trim(),
        p_id_number: document.getElementById('sellingIdNumber').value.trim(),
        p_phone: document.getElementById('sellingPhone').value.trim(),
        p_location: document.getElementById('sellingLocation').value.trim(),
        p_item_name: document.getElementById('sellingItem').value.trim(),
        p_marked_price_kes: Number(document.getElementById('sellingPrice').value),
        p_item_image_path: itemPath,
        p_ownership_proof_path: proofPath
      });
      if (error) throw error;

      sellingFormStatus.textContent = '✓ Submitted successfully. LEOGO Admin must approve the item before it appears publicly.';
      sellingForm.reset();
      sellingItemImageName.textContent = 'No item picture selected';
      ownershipFileName.textContent = 'No document selected';

      window.setTimeout(() => closeSellingModal(), 1600);
    } catch (error) {
      for (const file of uploaded) {
        try { await client.storage.from(file.bucket).remove([file.path]); } catch (_) {}
      }
      sellingFormStatus.textContent = error?.message || 'Your item could not be submitted. Please try again.';
    } finally {
      if (submitButton) {
        submitButton.disabled = false;
        submitButton.textContent = originalText;
      }
    }
  });

  document.addEventListener('leogo:authchange', refreshPersonalSaleEligibility);
  // Service/request refresh is registered later, after those loaders are initialized.
  window.setTimeout(refreshPersonalSaleEligibility, 700);

  const openLeogoBar = document.getElementById('openLeogoBar');
  const barConsentModal = document.getElementById('barConsentModal');
  const barAgeConsent = document.getElementById('barAgeConsent');
  const enterLeogoBar = document.getElementById('enterLeogoBar');
  const barConsentStatus = document.getElementById('barConsentStatus');
  const barSection = document.getElementById('leogo-bar');
  const reviewBarWarning = document.getElementById('reviewBarWarning');
  const barConsentKey = 'leogo_bar_18_consent';

  const closeBarConsent = () => {
    if (!barConsentModal) return;
    barConsentModal.classList.remove('is-open');
    barConsentModal.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('bar-consent-open');
  };

  const showBarConsent = () => {
    if (!barConsentModal) return;
    barConsentModal.classList.add('is-open');
    barConsentModal.setAttribute('aria-hidden', 'false');
    document.body.classList.add('bar-consent-open');
    barConsentStatus.textContent = '';
    window.setTimeout(() => barAgeConsent?.focus(), 50);
  };

  const revealLeogoBar = () => {
    if (!barSection) return;
    barSection.hidden = false;
    closeBarConsent();
    window.setTimeout(() => barSection.scrollIntoView({ behavior: 'smooth', block: 'start' }), 40);
  };

  openLeogoBar?.addEventListener('click', async (event) => {
    event.preventDefault();
    const client=window.leogoAuth?.client;
    if(!window.leogoAuth?.isAuthenticated?.() || !client){
      showBarConsent();
      barConsentStatus.textContent='Sign in to your LEOGO customer account before entering the 18+ Bar.';
      return;
    }
    const {data,error}=await client.rpc('customer_bar_declaration_status');
    if(!error&&data===true){
      sessionStorage.setItem(barConsentKey,'accepted');
      revealLeogoBar();
      await loadBarProducts();
    }else showBarConsent();
  });

  reviewBarWarning?.addEventListener('click', showBarConsent);
  barConsentModal?.querySelectorAll('[data-close-bar-consent]').forEach((button) => {
    button.addEventListener('click', closeBarConsent);
  });
  barAgeConsent?.addEventListener('change', () => {
    enterLeogoBar.disabled = !barAgeConsent.checked;
    barConsentStatus.textContent = '';
  });
  enterLeogoBar?.addEventListener('click', async () => {
    if (!barAgeConsent.checked) {
      barConsentStatus.textContent = 'You must confirm that you are 18 years or older before entering.';
      return;
    }
    const client=window.leogoAuth?.client;
    if(!window.leogoAuth?.isAuthenticated?.()||!client){
      barConsentStatus.textContent='Sign in to your LEOGO customer account before confirming adult access.';
      return;
    }
    enterLeogoBar.disabled=true;
    const {error}=await client.rpc('customer_confirm_bar_adult');
    if(error){
      barConsentStatus.textContent='Adult declaration could not be recorded: '+error.message;
      enterLeogoBar.disabled=false;
      return;
    }
    sessionStorage.setItem(barConsentKey,'accepted');
    revealLeogoBar();
    await loadBarProducts();
  });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && barConsentModal?.classList.contains('is-open')) closeBarConsent();
  });

  const openPremiumConsent = document.getElementById('openPremiumConsent');
  const premiumConsentModal = document.getElementById('premiumConsentModal');
  const premiumAgeConsent = document.getElementById('premiumAgeConsent');
  const premiumResponsibilityConsent = document.getElementById('premiumResponsibilityConsent');
  const enterPremiumArea = document.getElementById('enterPremiumArea');
  const premiumConsentStatus = document.getElementById('premiumConsentStatus');
  const premiumEntryStatus = document.getElementById('premiumEntryStatus');
  const dashboardPremiumStatus = document.getElementById('dashboardPremiumStatus');
  const premiumConsentKey = 'leogo_premium_18_consent';
  const premiumConsentOwnerKey = 'leogo_premium_18_consent_owner';
  const premiumConsentOwner = () => window.leogoAuth?.getUser?.()?.id || 'guest';
  const premiumConsentIsCurrent = () => sessionStorage.getItem(premiumConsentKey)==='accepted' && sessionStorage.getItem(premiumConsentOwnerKey)===premiumConsentOwner();

  const updateDashboardPremiumStatus = () => {
    if (!dashboardPremiumStatus) return;
    const accepted = premiumConsentIsCurrent();
    dashboardPremiumStatus.textContent = accepted
      ? '✓ Consent accepted for this browser session.'
      : 'Consent not completed for this session.';
    dashboardPremiumStatus.classList.toggle('is-accepted', accepted);
  };

  const closePremiumConsent = () => {
    if (!premiumConsentModal) return;
    premiumConsentModal.classList.remove('is-open');
    premiumConsentModal.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('premium-consent-open');
  };

  const showPremiumConsent = () => {
    if (!premiumConsentModal) return;
    premiumConsentModal.classList.add('is-open');
    premiumConsentModal.setAttribute('aria-hidden', 'false');
    document.body.classList.add('premium-consent-open');
    premiumConsentStatus.textContent = '';
    window.setTimeout(() => premiumAgeConsent?.focus(), 50);
  };

  const updatePremiumConsentButton = () => {
    enterPremiumArea.disabled = !(premiumAgeConsent.checked && premiumResponsibilityConsent.checked);
    premiumConsentStatus.textContent = '';
  };

  openPremiumConsent?.addEventListener('click', () => {
    if (premiumConsentIsCurrent()) {
      premiumEntryStatus.textContent = '✓ Consent accepted for this session. Opening your Premium area…';
      window.leogoOpenCustomerView?.('premiumaccess');
      return;
    }
    showPremiumConsent();
  });
  premiumAgeConsent?.addEventListener('change', updatePremiumConsentButton);
  premiumResponsibilityConsent?.addEventListener('change', updatePremiumConsentButton);
  premiumConsentModal?.querySelectorAll('[data-close-premium-consent]').forEach((button) => {
    button.addEventListener('click', closePremiumConsent);
  });
  enterPremiumArea?.addEventListener('click', async () => {
    if (!(premiumAgeConsent.checked && premiumResponsibilityConsent.checked)) {
      premiumConsentStatus.textContent = 'Both confirmations are required before entering Premium.';
      return;
    }
    const owner=premiumConsentOwner();
    sessionStorage.setItem(premiumConsentKey, 'accepted');
    sessionStorage.setItem(premiumConsentOwnerKey,owner);
    try {
      const premiumClient = window.leogoAuth?.client;
      const user = window.leogoAuth?.getUser?.() || null;
      if (premiumClient && user) {
        await premiumClient.rpc('record_premium_access_consent', {
          p_age_confirmed: true,
          p_responsibility_confirmed: true
        });
      }
    } catch (error) {
      console.warn('Premium consent persistence deferred:', error);
    }
    if(premiumConsentOwner()!==owner||!premiumConsentIsCurrent())return;
    document.dispatchEvent(new CustomEvent('leogo:premiumconsentaccepted', {
      detail: { accepted: true,userId:owner==='guest'?null:owner }
    }));
    updateDashboardPremiumStatus();
    closePremiumConsent();
    premiumEntryStatus.textContent = '✓ Consent accepted for this session.';
    window.leogoOpenCustomerView?.('premiumaccess');
  });
  document.addEventListener('leogo:authchange',(event)=>{
    const owner=event.detail?.user?.id||'guest';
    if(sessionStorage.getItem(premiumConsentOwnerKey)!==owner){
      sessionStorage.removeItem(premiumConsentKey);sessionStorage.removeItem(premiumConsentOwnerKey);
      if(premiumAgeConsent)premiumAgeConsent.checked=false;
      if(premiumResponsibilityConsent)premiumResponsibilityConsent.checked=false;
      if(enterPremiumArea)enterPremiumArea.disabled=true;
      closePremiumConsent();
      if(premiumEntryStatus)premiumEntryStatus.textContent='Confirm Premium age and responsibility consent for this account.';
    }
    updateDashboardPremiumStatus();
  });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && premiumConsentModal?.classList.contains('is-open')) closePremiumConsent();
  });
  updateDashboardPremiumStatus();

  const openAdvertRequest = document.getElementById('openAdvertRequest');
  const advertRequestModal = document.getElementById('advertRequestModal');
  const advertRequestForm = document.getElementById('advertRequestForm');
  const advertRequestStatus = document.getElementById('advertRequestStatus');
  const activeAdvertisementCard = document.getElementById('activeAdvertisementCard');
  const advertisementPoster = document.getElementById('advertisementPoster');
  const advertisementTitle = document.getElementById('advertisementTitle');
  const advertisementBody = document.getElementById('advertisementBody');
  const advertisementPeriod = document.getElementById('advertisementPeriod');
  let advertisementLightbox = null;
  let advertisementLightboxImage = null;
  let advertisementLightboxVideo = null;
  let advertisementVideoPlayButton = null;
  let advertisementVideoNotice = null;
  const isVideoAdvertisement = (path='') => /\.(mp4|webm)(?:[?#]|$)/i.test(String(path));
  let advertisementLightboxClose = null;
  let advertisementLightboxCountdown = null;
  let advertisementAutoCloseTimer = null;

  const ensureAdvertisementLightbox = () => {
    if (advertisementLightbox) return advertisementLightbox;

    const overlay = document.createElement('div');
    overlay.id = 'advertisementLightbox';
    overlay.className = 'advertisement-lightbox';
    overlay.hidden = true;
    overlay.setAttribute('role', 'dialog');
    overlay.setAttribute('aria-modal', 'true');
    overlay.setAttribute('aria-label', 'Full advertisement poster');

    overlay.innerHTML = '<button type="button" class="advertisement-lightbox-backdrop" data-close-advert-lightbox aria-label="Close full advertisement poster"></button>'+
      '<div class="advertisement-lightbox-countdown" aria-live="polite" hidden></div>'+
      '<div class="advertisement-lightbox-dialog">'+
        '<button type="button" class="advertisement-lightbox-close" data-close-advert-lightbox aria-label="Close">×</button>'+
        '<img class="advertisement-lightbox-image" alt="Full advertisement poster">'+
        '<video class="advertisement-lightbox-video advertisement-lightbox-image" controls playsinline preload="none" hidden></video>'+
        '<button type="button" class="advertisement-video-play" hidden>▶ Play advertisement video</button>'+
        '<p class="advertisement-video-notice" role="status" hidden></p>'+
      '</div>';

    document.body.appendChild(overlay);
    advertisementLightbox = overlay;
    advertisementLightboxImage = overlay.querySelector('img.advertisement-lightbox-image');
    advertisementLightboxVideo = overlay.querySelector('video.advertisement-lightbox-video');
    advertisementVideoPlayButton = overlay.querySelector('.advertisement-video-play');
    advertisementVideoNotice = overlay.querySelector('.advertisement-video-notice');
    advertisementVideoPlayButton.addEventListener('click', async () => {
      const source = advertisementVideoPlayButton.dataset.source;
      if (!source) return;
      advertisementVideoPlayButton.hidden = true;
      advertisementVideoNotice.hidden = false;
      advertisementVideoNotice.textContent = 'Loading video…';
      advertisementLightboxVideo.hidden = false;
      if (advertisementLightboxVideo.src !== source) advertisementLightboxVideo.src = source;
      try {
        await advertisementLightboxVideo.play();
        advertisementVideoNotice.hidden = true;
      } catch {
        advertisementVideoNotice.textContent = 'Video could not start. Tap to try again.';
        advertisementVideoPlayButton.textContent = '↻ Retry video';
        advertisementVideoPlayButton.hidden = false;
      }
    });
    advertisementLightboxVideo.addEventListener('error', () => {
      if (advertisementLightbox?.hidden) return;
      advertisementVideoNotice.hidden = false;
      advertisementVideoNotice.textContent = 'Video unavailable or unsupported on this device.';
      advertisementVideoPlayButton.textContent = '↻ Retry video';
      advertisementVideoPlayButton.hidden = false;
    });
    advertisementLightboxVideo.addEventListener('playing', () => {
      advertisementVideoNotice.hidden = true;
    });
    advertisementLightboxClose = overlay.querySelector('.advertisement-lightbox-close');
    advertisementLightboxCountdown = overlay.querySelector('.advertisement-lightbox-countdown');

    overlay.querySelectorAll('[data-close-advert-lightbox]').forEach((node) => {
      node.addEventListener('click', closeAdvertisementLightbox);
    });

    return overlay;
  };

  function closeAdvertisementLightbox({restoreFocus=true}={}) {
    if (advertisementAutoCloseTimer) {
      window.clearInterval(advertisementAutoCloseTimer);
      advertisementAutoCloseTimer = null;
    }
    if (!advertisementLightbox) return;
    advertisementLightbox.hidden = true;
    document.body.classList.remove('advertisement-lightbox-open');
    if (advertisementLightboxImage) advertisementLightboxImage.removeAttribute('src');
    if (advertisementVideoPlayButton) {
      advertisementVideoPlayButton.hidden = true;
      delete advertisementVideoPlayButton.dataset.source;
    }
    if (advertisementVideoNotice) advertisementVideoNotice.hidden = true;
    if (advertisementLightboxVideo) {
      advertisementLightboxVideo.pause();
      advertisementLightboxVideo.removeAttribute('src');
      advertisementLightboxVideo.load();
      advertisementLightboxVideo.hidden = true;
    }
    if (advertisementLightboxCountdown) {
      advertisementLightboxCountdown.hidden = true;
      advertisementLightboxCountdown.textContent = '';
    }
    if (restoreFocus) advertisementPoster?.focus({ preventScroll: true });
  }

  const waitForAdvertisementImage = async (image,timeoutMs=12000) => {
    if (!image?.src) return false;
    if (image.complete && image.naturalWidth > 0) {
      try { await image.decode?.(); } catch {}
      return true;
    }

    const loaded = await new Promise((resolve) => {
      let settled = false;
      const finish = (ok) => {
        if (settled) return;
        settled = true;
        window.clearTimeout(timer);
        image.removeEventListener('load',onLoad);
        image.removeEventListener('error',onError);
        resolve(ok);
      };
      const onLoad = () => finish(true);
      const onError = () => finish(false);
      const timer = window.setTimeout(() => finish(image.complete && image.naturalWidth > 0),timeoutMs);
      image.addEventListener('load',onLoad,{once:true});
      image.addEventListener('error',onError,{once:true});
    });

    if (loaded) {
      try { await image.decode?.(); } catch {}
    }
    return loaded;
  };

  const openAdvertisementLightbox = async ({autoCloseSeconds=0}={}) => {
    const media = advertisementPoster?.querySelector('img, video');
    if (!media?.src) return false;
    const isVideo = media.tagName === 'VIDEO';
    ensureAdvertisementLightbox();

    if (advertisementAutoCloseTimer) {
      window.clearInterval(advertisementAutoCloseTimer);
      advertisementAutoCloseTimer = null;
    }

    const source = media.currentSrc || media.src;
    advertisementLightboxImage.hidden = isVideo;
    if (isVideo) {
      // Muted inline playback is allowed by mobile autoplay policies. The
      // visitor can unmute using native controls once the advert starts.
      advertisementLightboxVideo.hidden = false;
      advertisementLightboxVideo.muted = true;
      advertisementLightboxVideo.playsInline = true;
      advertisementVideoPlayButton.dataset.source = source;
      advertisementVideoPlayButton.textContent = '▶ Play advertisement video';
      advertisementVideoPlayButton.hidden = true;
      advertisementVideoNotice.textContent = 'Loading advertisement video…';
      advertisementVideoNotice.hidden = false;
    } else {
      advertisementLightboxVideo.hidden = true;
      advertisementLightboxImage.src = source;
      advertisementLightboxImage.alt = media.alt || 'Full advertisement poster';
    }

    // Do not start the visible countdown while the poster is still loading.
    // The overlay opens only after the full poster image is ready to render.
    const ready = isVideo ? true : await waitForAdvertisementImage(advertisementLightboxImage);
    if (!ready) return false;

    advertisementLightbox.hidden = false;
    document.body.classList.add('advertisement-lightbox-open');
    if (isVideo) {
      advertisementLightboxVideo.src = source;
      advertisementLightboxVideo.play().then(() => {
        if (!advertisementLightbox.hidden) advertisementVideoNotice.hidden = true;
      }).catch(() => {
        if (advertisementLightbox.hidden) return;
        advertisementVideoNotice.textContent = 'Autoplay unavailable. Tap Play to watch.';
        advertisementVideoPlayButton.hidden = false;
      });
    }

    const seconds = Number(autoCloseSeconds) === 5 ? 5 : 0;
    if (seconds && advertisementLightboxCountdown) {
      let remaining = seconds;
      advertisementLightboxCountdown.hidden = false;
      advertisementLightboxCountdown.textContent = 'Closing in ' + remaining + 's';
      advertisementAutoCloseTimer = window.setInterval(() => {
        remaining -= 1;
        if (remaining <= 0) {
          closeAdvertisementLightbox({restoreFocus:false});
          return;
        }
        if (advertisementLightboxCountdown) {
          advertisementLightboxCountdown.textContent = 'Closing in ' + remaining + 's';
        }
      },1000);
    } else if (advertisementLightboxCountdown) {
      advertisementLightboxCountdown.hidden = true;
      advertisementLightboxCountdown.textContent = '';
      window.setTimeout(() => advertisementLightboxClose?.focus(), 0);
    }
    return true;
  };

  // Show each pushed advertisement once per page load, rather than once per
  // browser/device. Closing and reopening the website (or refreshing it)
  // starts a new visit and allows the active advertisement to display again.
  const pushedAdvertisementsOpenedThisPage = new Set();

  const maybeOpenPushedAdvertisement = (advertisement) => {
    if (!advertisement?.id || !advertisement.popup_on_entry || !advertisement.poster_path) return;
    const key = String(advertisement.id) + '_' + String(advertisement.popup_revision || 0);
    if (pushedAdvertisementsOpenedThisPage.has(key)) return;
    // Reserve the slot before waiting, to prevent duplicate asynchronous opens.
    pushedAdvertisementsOpenedThisPage.add(key);

    // Start almost immediately. The lightbox itself waits for the poster to be
    // fully loaded before it becomes visible and before the 5-second timer begins.
    window.setTimeout(async () => {
      const configuredSeconds = Number(advertisement.popup_auto_close_seconds || 0);
      const autoCloseSeconds = isVideoAdvertisement(advertisement.poster_path) ? 0 : (configuredSeconds === 5 || configuredSeconds === 3 ? 5 : 0);
      const opened = await openAdvertisementLightbox({autoCloseSeconds});
      if (!opened) pushedAdvertisementsOpenedThisPage.delete(key);
    }, 75);
  };

  advertisementPoster?.addEventListener('click', (event) => {
    if (advertisementPoster.querySelector('video')) return;
    openAdvertisementLightbox();
  });
  advertisementPoster?.addEventListener('keydown', (event) => {
    if (event.key !== 'Enter' && event.key !== ' ') return;
    if (!advertisementPoster.classList.contains('has-live-poster') || advertisementPoster.querySelector('video')) return;
    event.preventDefault();
    openAdvertisementLightbox();
  });

  const advertisementFallback = {
    poster: advertisementPoster?.innerHTML || '',
    title: advertisementTitle?.textContent || 'Promote your business to customers across Kenya',
    body: advertisementBody?.innerHTML || '',
    period: advertisementPeriod?.textContent || '✓ Poster and written information'
  };

  const sanitizePublicAdvertisementHtml = (html = '') => {
    const template = document.createElement('template');
    template.innerHTML = String(html || '');
    const allowed = new Set(['B','STRONG','I','EM','U','BR','P','DIV','UL','OL','LI','A']);
    Array.from(template.content.querySelectorAll('*')).forEach((node) => {
      if (!allowed.has(node.tagName)) {
        node.replaceWith(...Array.from(node.childNodes));
        return;
      }
      Array.from(node.attributes).forEach((attr) => {
        if (node.tagName === 'A' && attr.name.toLowerCase() === 'href') {
          const href = String(attr.value || '').trim();
          if (!/^(https?:|mailto:|tel:)/i.test(href)) node.removeAttribute(attr.name);
        } else {
          node.removeAttribute(attr.name);
        }
      });
      if (node.tagName === 'A' && node.getAttribute('href')) {
        node.setAttribute('target', '_blank');
        node.setAttribute('rel', 'noopener noreferrer');
      }
    });
    return template.innerHTML.trim();
  };

  const renderAdvertisementFallback = () => {
    if (advertisementPoster) {
      advertisementPoster.classList.remove('has-live-poster');
      advertisementPoster.removeAttribute('role');
      advertisementPoster.removeAttribute('tabindex');
      advertisementPoster.removeAttribute('aria-label');
      advertisementPoster.innerHTML = advertisementFallback.poster;
    }
    closeAdvertisementLightbox();
    if (advertisementTitle) advertisementTitle.textContent = advertisementFallback.title;
    if (advertisementBody) advertisementBody.innerHTML = advertisementFallback.body;
    if (advertisementPeriod) advertisementPeriod.textContent = advertisementFallback.period;
    activeAdvertisementCard?.classList.remove('is-live-advertisement');
  };

  const renderActiveAdvertisement = (advertisement, client) => {
    if (!advertisement?.id) {
      renderAdvertisementFallback();
      return;
    }
    if (advertisementTitle) advertisementTitle.textContent = advertisement.title || 'Featured on LEOGO';
    if (advertisementBody) advertisementBody.innerHTML = sanitizePublicAdvertisementHtml(advertisement.body_html || '');

    if (advertisementPoster) {
      if (advertisement.poster_path) {
        const publicUrl = client.storage.from('advertisement-media').getPublicUrl(String(advertisement.poster_path)).data?.publicUrl || '';
        advertisementPoster.innerHTML = '';
        const video = isVideoAdvertisement(advertisement.poster_path);
        const media = document.createElement(video ? 'video' : 'img');
        if (video) {
          media.src = publicUrl;
          media.controls = true;
          media.preload = 'metadata';
          media.playsInline = true;
          media.setAttribute('aria-label', advertisement.title ? advertisement.title + ' advertisement video' : 'Advertisement video');
        } else {
          media.src = publicUrl;
          media.alt = advertisement.title ? advertisement.title + ' advertisement poster' : 'Advertisement poster';
          media.loading = advertisement.popup_on_entry ? 'eager' : 'lazy';
          media.decoding = 'async';
          if (advertisement.popup_on_entry) media.fetchPriority = 'high';
        }
        advertisementPoster.appendChild(media);
        advertisementPoster.classList.add('has-live-poster');
        if (video) {
          advertisementPoster.setAttribute('role','group');
          advertisementPoster.removeAttribute('tabindex');
          advertisementPoster.setAttribute('aria-label','Advertisement video player');
        } else {
          advertisementPoster.setAttribute('role','button');
          advertisementPoster.setAttribute('tabindex','0');
          advertisementPoster.setAttribute('aria-label','Open full advertisement poster');
        }
      } else {
        advertisementPoster.classList.remove('has-live-poster');
        advertisementPoster.removeAttribute('role');
        advertisementPoster.removeAttribute('tabindex');
        advertisementPoster.removeAttribute('aria-label');
        advertisementPoster.innerHTML = '<span class="advertisement-poster-icon">📣</span><strong>FEATURED ADVERTISEMENT</strong><small>Selected and published by LEOGO Admin</small>';
      }
    }

    if (advertisementPeriod) {
      const end = new Date(advertisement.ends_at || '');
      advertisementPeriod.textContent = Number.isNaN(end.getTime())
        ? '✓ Published by LEOGO'
        : '✓ Live until ' + new Intl.DateTimeFormat('en-KE', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Africa/Nairobi' }).format(end);
    }
    activeAdvertisementCard?.classList.add('is-live-advertisement');
  };

  const loadActiveAdvertisement = async () => {
    const client = window.leogoAuth?.client;
    if (!client) return;
    const { data, error } = await client.rpc('public_get_active_advertisement');
    if (error) {
      console.warn('Advertisement could not load:', error);
      return;
    }
    const activeAdvertisement = data && Object.keys(data).length ? data : null;
    renderActiveAdvertisement(activeAdvertisement, client);
    window.dispatchEvent(new CustomEvent('leogo-active-advertisement',{
      detail:{id:activeAdvertisement?.id||null}
    }));
    maybeOpenPushedAdvertisement(activeAdvertisement);
  };

  // Fetch adverts without waiting for every customer image/font asset to finish loading.
  const startAdvertisementRefresh = () => {
    loadActiveAdvertisement().catch((error) => console.warn('Advertisement refresh failed:', error));
    window.setInterval(() => loadActiveAdvertisement().catch(() => {}), 60000);
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', startAdvertisementRefresh, { once:true });
  else window.setTimeout(startAdvertisementRefresh, 0);

  const closeAdvertRequest = () => {
    if (!advertRequestModal) return;
    advertRequestModal.classList.remove('is-open');
    advertRequestModal.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('advert-request-open');
    openAdvertRequest?.focus();
  };

  const showAdvertRequest = () => {
    if (!advertRequestModal) return;
    const user=window.leogoAuth?.getUser?.();
    const nameField=document.getElementById('advertRequestName');
    const phoneField=document.getElementById('advertRequestPhone');
    if(nameField&&!nameField.value&&user?.user_metadata?.full_name)nameField.value=user.user_metadata.full_name;
    if(phoneField&&!phoneField.value&&user?.user_metadata?.phone)phoneField.value=user.user_metadata.phone;
    advertRequestModal.classList.add('is-open');
    advertRequestModal.setAttribute('aria-hidden', 'false');
    document.body.classList.add('advert-request-open');
    advertRequestStatus.textContent = '';
    window.setTimeout(() => nameField?.focus(), 50);
  };

  openAdvertRequest?.addEventListener('click', showAdvertRequest);
  advertRequestModal?.querySelectorAll('[data-close-advert-request]').forEach((button) => {
    button.addEventListener('click', closeAdvertRequest);
  });
  advertRequestForm?.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!advertRequestForm.reportValidity()) return;

    const client=window.leogoAuth?.client;
    const user=window.leogoAuth?.getUser?.();
    if(!client||!user){
      advertRequestStatus.textContent='Please log in before submitting an advertisement request.';
      window.leogoAuth?.requireLogin?.('Please log in before submitting an advertisement request.');
      return;
    }

    const submitButton=advertRequestForm.querySelector('button[type="submit"]');
    const originalText=submitButton?.textContent||'Submit Request';
    try{
      if(submitButton){submitButton.disabled=true;submitButton.textContent='Submitting…';}
      advertRequestStatus.textContent='Sending your request securely to LEOGO Admin…';
      const {error}=await client.rpc('customer_submit_advertisement_request',{
        p_requester_name:document.getElementById('advertRequestName').value.trim(),
        p_requester_phone:document.getElementById('advertRequestPhone').value.trim(),
        p_request_details:document.getElementById('advertRequestDetails').value.trim()
      });
      if(error)throw error;
      advertRequestStatus.textContent='✓ Request submitted. LEOGO Admin will review it and contact you.';
      advertRequestForm.reset();
      window.setTimeout(()=>closeAdvertRequest(),1600);
    }catch(error){
      advertRequestStatus.textContent=error?.message||'Your advertisement request could not be submitted. Please try again.';
    }finally{
      if(submitButton){submitButton.disabled=false;submitButton.textContent=originalText;}
    }
  });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && advertisementLightbox && !advertisementLightbox.hidden) {
      closeAdvertisementLightbox();
      return;
    }
    if (event.key === 'Escape' && advertRequestModal?.classList.contains('is-open')) closeAdvertRequest();
  });

  const customerShellModal = document.getElementById('customerShellModal');
  const customerShellViews = customerShellModal?.querySelectorAll('[data-customer-panel]');
  const customerShellNavButtons = customerShellModal?.querySelectorAll('.customer-shell-nav [data-customer-view]');
  const authPreviewTabs = customerShellModal?.querySelectorAll('[data-auth-tab]');
  const authPreviewPanels = customerShellModal?.querySelectorAll('[data-auth-panel]');
  const authPreviewStatus = document.getElementById('authPreviewStatus');

  const customerCareAgentName=document.getElementById('customerCareAgentName');
  const customerCareAgentStatus=document.getElementById('customerCareAgentStatus');
  const customerCareAssignment=document.getElementById('customerCareAssignment');
  const customerCareMessageList=document.getElementById('customerCareMessageList');
  const customerCareChatForm=document.getElementById('customerCareChatForm');
  const customerCareMessage=document.getElementById('customerCareMessage');
  const customerCareChatStatus=document.getElementById('customerCareChatStatus');
  const refreshCustomerCareChat=document.getElementById('refreshCustomerCareChat');
  const customerCareNewConversation=document.getElementById('customerCareNewConversation');
  const customerCareHistoryWrap=document.getElementById('customerCareHistoryWrap');
  const customerCareConversationHistory=document.getElementById('customerCareConversationHistory');
  const mobileChatUnread=document.getElementById('mobileChatUnread');

  let customerCareThread=null;
  let customerCareThreads=[];
  let customerCareMessages=[];
  let customerCareMessageReceipts={};
  let customerCarePollTimer=null;
  let customerCareLoading=false;
  let customerCareLoadSequence=0;
  let customerCareQueuedLoad=null;

  const customerChatFormatTime=(value)=>{
    if(!value) return '';
    const date=new Date(value);
    if(Number.isNaN(date.getTime())) return '';
    return new Intl.DateTimeFormat('en-KE',{
      day:'numeric',month:'short',hour:'2-digit',minute:'2-digit',
      timeZone:'Africa/Nairobi'
    }).format(date);
  };

  const renderCustomerCareChat=()=>{
    if(customerCareAgentName){
      customerCareAgentName.textContent=customerCareThread?.assigned_staff_name||'LEOGO Customer Care';
    }
    if(customerCareAgentStatus){
      customerCareAgentStatus.textContent=!customerCareThread
        ? 'Start a conversation'
        : customerCareThread?.assigned_staff_name
          ? (customerCareThread.status==='closed'?'Conversation closed':'Assigned Customer Care Officer')
          : 'Waiting for Customer Care assignment';
    }
    if(customerCareNewConversation){
      customerCareNewConversation.textContent=!customerCareThread
        ? '＋ Start a conversation'
        : customerCareThread.status==='closed'
          ? '＋ Start a new conversation'
          : '＋ New conversation';
    }
    if(customerCareChatForm){
      customerCareChatForm.hidden=!customerCareThread||customerCareThread.status==='closed';
    }
    if(customerCareHistoryWrap&&customerCareConversationHistory){
      customerCareHistoryWrap.hidden=customerCareThreads.length<1;
      customerCareConversationHistory.innerHTML=customerCareThreads.map((thread,index)=>{
        const title=thread.last_message_preview
          ? thread.last_message_preview.slice(0,72)
          : (thread.status==='closed'?'Closed conversation':'New conversation');
        const date=customerChatFormatTime(thread.last_message_at||thread.created_at);
        const selected=thread.thread_id===customerCareThread?.thread_id?' selected':'';
        return '<option value="'+receiptEscape(thread.thread_id)+'"'+selected+'>Conversation '+
          (customerCareThreads.length-index)+(date?' · '+receiptEscape(date):'')+' · '+receiptEscape(title)+'</option>';
      }).join('');
    }
    if(customerCareAssignment){
      if(!customerCareThread){
        customerCareAssignment.innerHTML='💬 Send your first message to start a private conversation with <strong>LEOGO Customer Care</strong>.';
      }else if(customerCareThread?.assigned_staff_name){
        customerCareAssignment.innerHTML='✓ <strong>'+receiptEscape(customerCareThread.assigned_staff_name)+'</strong> is assigned to this private conversation.';
      }else{
        customerCareAssignment.innerHTML='⏳ Your message is in the <strong>LEOGO Customer Care queue</strong>. An available Customer Support Officer will be assigned here.';
      }
    }
    if(mobileChatUnread){
      const unread=Number(customerCareThread?.unread_count||0);
      mobileChatUnread.textContent=String(unread);
      mobileChatUnread.hidden=unread<1;
    }
    if(!customerCareMessageList) return;
    if(!customerCareMessages.length){
      customerCareMessageList.innerHTML='<div class="customer-care-chat-empty"><span>💬</span><strong>Start a conversation</strong><p>Send a message and LEOGO Customer Care will respond here.</p></div>';
      return;
    }
    customerCareMessageList.innerHTML=customerCareMessages.map((message)=>{
      const mine=message.sender_role==='customer';
      const receipt=customerCareMessageReceipts[message.message_id]||{};
      const receiptLabel=receipt.read_at
        ? 'Read · '+receiptEscape(customerChatFormatTime(receipt.read_at))
        : receipt.delivered_at?'Delivered · Unread':'Sent';
      const receiptClass=receipt.read_at?'read':receipt.delivered_at?'unread':'sent';
      return '<article class="customer-care-message '+(mine?'customer':'staff')+'">'+
        '<div class="customer-care-message-meta"><strong>'+(mine?'You':'LEOGO Customer Care')+'</strong><span>'+receiptEscape(customerChatFormatTime(message.created_at))+'</span></div>'+
        '<p>'+receiptEscape(message.body).replace(/\n/g,'<br>')+'</p>'+
        (mine?'<small class="customer-care-message-receipt '+receiptClass+'">'+receiptLabel+'</small>':'')+
      '</article>';
    }).join('');
  };

  async function loadCustomerSupportChat({scroll=true,silent=false,markRead=false,threadId=null}={}){
    if(customerCareLoading){if(threadId)customerCareQueuedLoad={scroll,silent,markRead,threadId};return;}
    if(!window.leogoAuth?.isAuthenticated?.()) return;
    const client=window.leogoAuth?.client;
    if(!client) return;
    customerCareLoading=true;
    const activeUserId=window.leogoAuth?.getUser?.()?.id;
    const loadSequence=++customerCareLoadSequence;
    if(!silent&&customerCareChatStatus) customerCareChatStatus.textContent='Connecting to LEOGO Customer Care…';
    try{
      const selectedThreadId=threadId||customerCareThread?.thread_id||null;
      const threadResult=selectedThreadId
        ? await client.rpc('customer_get_support_chat_thread',{p_thread_id:selectedThreadId})
        : await client.rpc('customer_open_support_chat');
      if(threadResult.error) throw threadResult.error;
      const resolvedThread=threadResult.data?.exists===false?null:(threadResult.data||null);
      const [messageResult,historyResult,receiptResult]=await Promise.all([
        resolvedThread
          ? client.rpc('customer_list_support_messages_for_thread',{p_thread_id:resolvedThread.thread_id})
          : Promise.resolve({data:[],error:null}),
        client.rpc('customer_list_support_chat_threads'),
        resolvedThread
          ? client.rpc('customer_list_support_message_receipts',{p_thread_id:resolvedThread.thread_id})
          : Promise.resolve({data:[],error:null})
      ]);
      if(messageResult.error) throw messageResult.error;
      if(historyResult.error) throw historyResult.error;
      if(receiptResult.error) throw receiptResult.error;
      if(loadSequence!==customerCareLoadSequence || window.leogoAuth?.getUser?.()?.id!==activeUserId) return;
      customerCareThread=resolvedThread;
      customerCareMessages=Array.isArray(messageResult.data)?messageResult.data:[];
      customerCareMessageReceipts=Object.fromEntries((Array.isArray(receiptResult.data)?receiptResult.data:[]).map((receipt)=>[receipt.message_id,receipt]));
      customerCareThreads=Array.isArray(historyResult.data)?historyResult.data:[];
      renderCustomerCareChat();
      const chatIsVisible=customerShellModal?.classList.contains('is-open')
        && customerShellModal?.querySelector('[data-customer-panel="chat"]')?.classList.contains('active')
        && document.visibilityState==='visible';
      if(markRead && chatIsVisible){
        const readResult=customerCareThread
          ? await client.rpc('customer_mark_support_chat_thread_read',{p_thread_id:customerCareThread.thread_id})
          : {error:null};
        if(readResult.error) throw readResult.error;
        if(loadSequence!==customerCareLoadSequence || window.leogoAuth?.getUser?.()?.id!==activeUserId) return;
        if(customerCareThread){
          customerCareThread.unread_count=0;
          const refreshedReceipts=await client.rpc('customer_list_support_message_receipts',{p_thread_id:customerCareThread.thread_id});
          if(refreshedReceipts.error) throw refreshedReceipts.error;
          customerCareMessageReceipts=Object.fromEntries((Array.isArray(refreshedReceipts.data)?refreshedReceipts.data:[]).map((receipt)=>[receipt.message_id,receipt]));
          renderCustomerCareChat();
        }
      }
      if(customerCareChatStatus) customerCareChatStatus.textContent='';
      if(scroll&&customerCareMessageList){
        window.setTimeout(()=>{customerCareMessageList.scrollTop=customerCareMessageList.scrollHeight;},20);
      }
    }catch(error){
      if(loadSequence===customerCareLoadSequence&&customerCareChatStatus) customerCareChatStatus.textContent=error?.message||'Customer Care chat could not load.';
    }finally{
      if(loadSequence===customerCareLoadSequence){
        customerCareLoading=false;
        if(customerCareQueuedLoad){const queued=customerCareQueuedLoad;customerCareQueuedLoad=null;loadCustomerSupportChat(queued);}
      }
    }
  }

  const stopCustomerCarePolling=()=>{
    if(customerCarePollTimer){
      window.clearInterval(customerCarePollTimer);
      customerCarePollTimer=null;
    }
  };

  const startCustomerCarePolling=()=>{
    stopCustomerCarePolling();
    customerCarePollTimer=window.setInterval(()=>{
      const chatOpen=customerShellModal?.classList.contains('is-open')
        && customerShellModal?.querySelector('[data-customer-panel="chat"]')?.classList.contains('active');
      if(chatOpen&&document.visibilityState==='visible') loadCustomerSupportChat({scroll:false,silent:true,markRead:true});
    },4500);
  };

  customerCareChatForm?.addEventListener('submit',async(event)=>{
    event.preventDefault();
    const text=customerCareMessage?.value.trim()||'';
    if(!text) return;
    const client=window.leogoAuth?.client;
    if(!client||!window.leogoAuth?.isAuthenticated?.()){
      window.leogoAuth?.requireLogin?.('Please log in to chat with LEOGO Customer Care.');
      return;
    }
    const button=document.getElementById('sendCustomerCareMessage');
    const original=button?.textContent||'Send';
    if(button){button.disabled=true;button.textContent='Sending…';}
    if(customerCareChatStatus) customerCareChatStatus.textContent='';
    try{
      const {data,error}=await client.rpc('customer_send_support_message_to_thread',{p_thread_id:customerCareThread?.thread_id,p_body:text});
      if(error) throw error;
      if(data?.error) throw new Error(data.error);
      if(customerCareMessage) customerCareMessage.value='';
      await loadCustomerSupportChat({scroll:true,silent:true,markRead:true});
    }catch(error){
      if(customerCareChatStatus) customerCareChatStatus.textContent=error?.message||'Message could not be sent.';
    }finally{
      if(button){button.disabled=false;button.textContent=original;}
      customerCareMessage?.focus();
    }
  });

  customerCareNewConversation?.addEventListener('click',async()=>{
    const client=window.leogoAuth?.client;
    if(!client||!window.leogoAuth?.isAuthenticated?.()){
      window.leogoAuth?.requireLogin?.('Please log in to start a private Customer Care conversation.');
      return;
    }
    if(customerCareThread&&customerCareThread.status!=='closed'
      &&!window.confirm('Start a separate private conversation? Your current chat and its messages will remain saved.'))return;
    const button=customerCareNewConversation;
    button.disabled=true;
    const previous=button.textContent;
    button.textContent='Starting…';
    if(customerCareChatStatus)customerCareChatStatus.textContent='';
    try{
      const {data,error}=await client.rpc('customer_start_support_chat');
      if(error)throw error;
      if(!data?.thread_id)throw Error('Customer Care could not start a new conversation.');
      customerCareThread=data;
      customerCareMessages=[];
      customerCareMessageReceipts={};
      renderCustomerCareChat();
      await loadCustomerSupportChat({threadId:data.thread_id,scroll:true,markRead:true});
    }catch(error){
      if(customerCareChatStatus)customerCareChatStatus.textContent=error?.message||'A new conversation could not be started.';
    }finally{
      button.disabled=false;
      button.textContent=previous;
      renderCustomerCareChat();
    }
  });

  customerCareConversationHistory?.addEventListener('change',()=>{
    const threadId=customerCareConversationHistory.value;
    if(threadId)loadCustomerSupportChat({threadId,scroll:true,markRead:true});
  });

  refreshCustomerCareChat?.addEventListener('click',()=>loadCustomerSupportChat({scroll:true,markRead:true}));
  document.addEventListener('leogo:authchange',()=>{
    window.setTimeout(()=>{
      if(window.leogoAuth?.isAuthenticated?.()) loadCustomerSupportChat({scroll:false,silent:true,markRead:false});
      else{
        customerCareLoadSequence++;
        customerCareLoading=false;
        customerCareThread=null;
        customerCareThreads=[];
        customerCareMessages=[];
        customerCareMessageReceipts={};
        renderCustomerCareChat();
      }
    },120);
  });
  document.addEventListener('leogo:customer-data-refresh',()=>{
    if(!window.leogoAuth?.isAuthenticated?.()) return;
    const chatOpen=customerShellModal?.classList.contains('is-open')
      && customerShellModal?.querySelector('[data-customer-panel="chat"]')?.classList.contains('active');
    loadCustomerSupportChat({scroll:false,silent:true,markRead:chatOpen});
  });

  const refreshCustomerCareSummary=async()=>{
    if(!window.leogoAuth?.isAuthenticated?.()){
      customerCareThread=null;
      if(mobileChatUnread){mobileChatUnread.textContent='0';mobileChatUnread.hidden=true;}
      return;
    }
    const client=window.leogoAuth?.client;
    if(!client) return;
    const userId=window.leogoAuth?.getUser?.()?.id;
    const {data,error}=await client.rpc('customer_support_chat_summary');
    if(window.leogoAuth?.getUser?.()?.id!==userId||!window.leogoAuth?.isAuthenticated?.())return;
    if(error) return;
    if(!data?.exists){
      if(mobileChatUnread){mobileChatUnread.textContent='0';mobileChatUnread.hidden=true;}
      return;
    }
    if(!customerCareThread||customerCareThread.thread_id===data.thread_id){
      customerCareThread={...(customerCareThread||{}),...data};
    }
    if(mobileChatUnread){
      const unread=Number(data.unread_count||0);
      mobileChatUnread.textContent=String(unread);
      mobileChatUnread.hidden=unread<1;
    }
  };

  document.addEventListener('leogo:authchange',()=>window.setTimeout(refreshCustomerCareSummary,80));
  document.addEventListener('leogo:customer-data-refresh',()=>window.setTimeout(refreshCustomerCareSummary,80));
  window.addEventListener('focus',()=>refreshCustomerCareSummary());
  window.setTimeout(refreshCustomerCareSummary,700);

  const showCustomerView = (viewName) => {
    customerShellViews?.forEach((panel) => panel.classList.toggle('active', panel.dataset.customerPanel === viewName));
    customerShellNavButtons?.forEach((button) => button.classList.toggle('active', button.dataset.customerView === viewName));
    customerShellModal?.querySelector('.customer-shell-content')?.scrollTo({ top: 0, behavior: 'instant' });
  };

  const closeCustomerShell = () => {
    if (!customerShellModal) return;
    customerShellModal.classList.remove('is-open');
    customerShellModal.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('customer-shell-open');
    stopCustomerCarePolling();
  };

  const protectedCustomerViews = new Set(['dashboard', 'orders', 'chat', 'aftersales', 'wallet', 'lipapolepole', 'accommodation', 'addresses', 'lookingrequests', 'premiumaccess', 'account']);
  const openCustomerShell = (viewName = 'dashboard', options = {}) => {
    if (!customerShellModal) return;
    const needsLogin = protectedCustomerViews.has(viewName);
    if (!options.skipAuthGuard && needsLogin && !window.leogoAuth?.isAuthenticated()) {
      viewName = 'auth';
      window.setTimeout(() => {
        if (authPreviewStatus && !authPreviewStatus.textContent) {
          authPreviewStatus.textContent = 'Please log in or create an account to open this customer section.';
          authPreviewStatus.classList.add('is-error');
        }
      }, 0);
    }
    if (viewName === 'premiumaccess') updateDashboardPremiumStatus();
    if (viewName === 'cart') window.setTimeout(async()=>{await refreshCheckoutLocations();if(window.leogoAuth?.isAuthenticated?.())await prefillCheckoutFromPrimaryProfile();},0);
    showCustomerView(viewName);
    customerShellModal.classList.add('is-open');
    customerShellModal.setAttribute('aria-hidden', 'false');
    document.body.classList.add('customer-shell-open');
    if(viewName==='chat'&&window.leogoAuth?.isAuthenticated?.()){
      loadCustomerSupportChat({scroll:true,markRead:true});
      startCustomerCarePolling();
    }else{
      stopCustomerCarePolling();
    }
  };
  window.leogoOpenCustomerView = openCustomerShell;

  document.querySelectorAll('[data-open-customer-view]').forEach((trigger) => {
    trigger.addEventListener('click', (event) => {
      event.preventDefault();
      openCustomerShell(trigger.dataset.openCustomerView);
    });
  });
  customerShellModal?.querySelectorAll('[data-customer-view]').forEach((button) => {
    button.addEventListener('click', () => openCustomerShell(button.dataset.customerView));
  });
  customerShellModal?.querySelectorAll('[data-close-customer-shell]').forEach((button) => {
    button.addEventListener('click', closeCustomerShell);
  });
  document.getElementById('openRequestFromDashboard')?.addEventListener('click', () => {
    closeCustomerShell();
    showRequestModal();
  });
  document.getElementById('openPremiumFromDashboard')?.addEventListener('click', () => {
    if (premiumConsentIsCurrent()) {
      premiumEntryStatus.textContent = '✓ Consent accepted for this session.';
      updateDashboardPremiumStatus();
      return;
    }
    closeCustomerShell();
    showPremiumConsent();
  });
  authPreviewTabs?.forEach((tab) => {
    tab.addEventListener('click', () => {
      authPreviewTabs.forEach((item) => item.classList.toggle('active', item === tab));
      authPreviewPanels?.forEach((panel) => panel.classList.toggle('active', panel.dataset.authPanel === tab.dataset.authTab));
      authPreviewStatus.textContent = '';
    });
  });
  // Customer profile location controls are owned by auth.js.
  const checkoutCounty = document.getElementById('checkoutCounty');
  const checkoutSubCounty = document.getElementById('checkoutSubCounty');
  const checkoutDeliveryZone = document.getElementById('checkoutDeliveryZone');
  const checkoutAddressFieldset = customerShellModal?.querySelector('.checkout-address');
  const checkoutShell = customerShellModal?.querySelector('.checkout-shell');
  const checkoutServiceRate = document.getElementById('checkoutServiceRate');
  const checkoutServiceFeeValue = document.getElementById('checkoutServiceFeeValue');
  const checkoutDeliveryFeeValue = document.getElementById('checkoutDeliveryFeeValue');
  const checkoutGrandTotalValue = document.getElementById('checkoutGrandTotalValue');
  const checkoutPickupStationWrap = document.getElementById('checkoutPickupStationWrap');
  const checkoutPickupStation = document.getElementById('checkoutPickupStation');
  const checkoutPickupStationDetails = document.getElementById('checkoutPickupStationDetails');
  const checkoutPickupStationStatus = document.getElementById('checkoutPickupStationStatus');
  const checkoutPickupFeeRow = document.getElementById('checkoutPickupFeeRow');
  const checkoutPickupFeeRate = document.getElementById('checkoutPickupFeeRate');
  const checkoutPickupFeeValue = document.getElementById('checkoutPickupFeeValue');
  const checkoutPinLocation = document.getElementById('checkoutPinLocation');
  const checkoutPinStatus = document.getElementById('checkoutPinStatus');
  const checkoutCoordinates = document.getElementById('checkoutCoordinates');
  const checkoutDistanceGuidance = document.getElementById('checkoutDistanceGuidance');
  let checkoutDistanceQuote=null;
  let checkoutDistanceQuoteKey='';
  let checkoutDistanceQuoteRequest=0;
  let pickupStations = [];
  let deliveryRateSettings = { cbd_fee_kes:50, estate_fee_kes:80, outside_town_fee_kes:200, standard_max_weight_kg:50, standard_max_area_sqm:1, rate_note:'' };
  let orderSettings = { cod_limit_kes:10000, service_fee_threshold_kes:3000, service_fee_below_percent:2, service_fee_at_or_above_percent:1.5 };
  let lipaPolePoleSettings = { cancellation_deduction_percent:25, overdue_refund_deduction_percent:25, overdue_interest_percent:5, reminder_days_before_due:3 };
  let checkoutRewardPointsBalance = 0;
  let checkoutRewardMaxShare = 0.5;
  let updateCheckoutReadiness = () => {};
  const deliveryMoney=(value)=>'KSh '+Number(value||0).toLocaleString('en-KE',{maximumFractionDigits:2});

  const applyDeliveryRateLabels = () => {
    const cbd=Number(deliveryRateSettings.cbd_fee_kes??50);
    const estate=Number(deliveryRateSettings.estate_fee_kes??80);
    const outside=Number(deliveryRateSettings.outside_town_fee_kes??200);
    const weight=Number(deliveryRateSettings.standard_max_weight_kg??50);
    const area=Number(deliveryRateSettings.standard_max_area_sqm??1);
    const cbdOption=checkoutDeliveryZone?.querySelector('option[value="cbd"]');
    const estateOption=checkoutDeliveryZone?.querySelector('option[value="estate"]');
    const outsideOption=checkoutDeliveryZone?.querySelector('option[value="outside"]');
    const routePreview=cartRequiresRouteQuote(testCart,checkoutCounty?.value,checkoutDeliveryZone?.value);
    if(cbdOption)cbdOption.textContent=routePreview?'Destination CBD — route quote':'Same local town — CBD ('+deliveryMoney(cbd)+')';
    if(estateOption)estateOption.textContent=routePreview?'Destination estate — route quote':'Local estate ('+deliveryMoney(estate)+')';
    if(outsideOption)outsideOption.textContent=routePreview?'Outside town — route quote':'Outside town (from '+deliveryMoney(outside)+')';
    const note=document.querySelector('.checkout-zone-wrap[data-admin-managed="delivery-fee-rules"] p');
    if(note)note.textContent=routePreview?'Delivery depends on the dispatch county, destination and packaged item. LEOGO will confirm the route fee before payment.':deliveryRateSettings.rate_note||
      ('Standard '+deliveryMoney(cbd)+'/'+deliveryMoney(estate)+' rates apply to parcels below '+
       weight.toLocaleString('en-KE')+' kg and up to '+area.toLocaleString('en-KE')+
       ' m². Far locations, heavier or oversized parcels are sent to LEOGO Admin/Staff for delivery-price negotiation.');
  };

  const loadDeliveryRateSettings = async () => {
    const client=window.leogoAuth?.client;
    if(!client)return;
    const {data,error}=await client.rpc('public_get_delivery_rate_settings');
    if(error||!data)return;
    deliveryRateSettings={...deliveryRateSettings,...data};
    applyDeliveryRateLabels();
    updateCheckoutFees();
  };

  const checkoutServiceRateFor=(subtotal)=>{
    const threshold=Number(orderSettings.service_fee_threshold_kes??3000);
    const percent=Number(subtotal)>=threshold
      ? Number(orderSettings.service_fee_at_or_above_percent??1.5)
      : Number(orderSettings.service_fee_below_percent??2);
    return percent/100;
  };
  const applyOrderSettingLabels=()=>{
    const threshold=Number(orderSettings.service_fee_threshold_kes??3000);
    const low=Number(orderSettings.service_fee_below_percent??2);
    const high=Number(orderSettings.service_fee_at_or_above_percent??1.5);
    const cod=Number(orderSettings.cod_limit_kes??10000);
    const lowLimit=Math.max(0,threshold-1);
    const lowNode=document.getElementById('checkoutServiceRuleLow');
    const highNode=document.getElementById('checkoutServiceRuleHigh');
    const codLabel=document.getElementById('checkoutCodLimitLabel');
    const codRule=document.getElementById('checkoutCodRuleText');
    if(lowNode)lowNode.innerHTML='Orders up to KSh '+lowLimit.toLocaleString('en-KE')+': <b>'+low.toLocaleString('en-KE')+'%</b>';
    if(highNode)highNode.innerHTML='Orders from KSh '+threshold.toLocaleString('en-KE')+': <b>'+high.toLocaleString('en-KE')+'%</b>';
    if(codLabel)codLabel.textContent='Available below KSh '+cod.toLocaleString('en-KE');
    if(codRule)codRule.textContent='Cash on Delivery is only available for orders below KSh '+cod.toLocaleString('en-KE')+'. The customer must pay the LEOGO service fee and Transport & Parcel Delivery fee first. Admin must verify both before dispatch.';
    if(checkoutShell)checkoutShell.dataset.codLimit=String(cod);
  };
  const loadOrderSettings=async()=>{
    const client=window.leogoAuth?.client;if(!client)return;
    const {data,error}=await client.rpc('public_get_order_settings');
    if(error||!data)return;
    orderSettings={...orderSettings,...data};
    applyOrderSettingLabels();
    updateCheckoutFees();
  };

  const lppCancellationPercent=()=>Number(lipaPolePoleSettings.cancellation_deduction_percent??25);
  const lppCancellationRate=()=>lppCancellationPercent()/100;
  const lppOverdueRefundPercent=()=>Number(lipaPolePoleSettings.overdue_refund_deduction_percent??25);
  const lppInterestPercent=()=>Number(lipaPolePoleSettings.overdue_interest_percent??5);
  const applyLipaPolePoleSettingLabels=()=>{
    const cancellation=lppCancellationPercent();
    const overdue=lppOverdueRefundPercent();
    const interest=lppInterestPercent();
    const cancelRule=document.getElementById('lppCancellationRuleText');
    const overdueRule=document.getElementById('lppOverdueRuleText');
    if(cancelRule)cancelRule.textContent='If the customer cancels, LEOGO refunds the amount paid less a '+cancellation.toLocaleString('en-KE')+'% cancellation deduction.';
    if(overdueRule)overdueRule.textContent='If the deadline is missed, the account may be refunded less '+overdue.toLocaleString('en-KE')+'% or receive an additional charge equal to '+interest.toLocaleString('en-KE')+'% of the total payable amount.';
  };
  const loadLipaPolePoleSettings=async()=>{
    const client=window.leogoAuth?.client;if(!client)return;
    const {data,error}=await client.rpc('public_get_lipa_pole_pole_settings');
    if(error||!data)return;
    lipaPolePoleSettings={...lipaPolePoleSettings,...data};
    applyLipaPolePoleSettingLabels();
    if(typeof renderLppAccounts==='function')renderLppAccounts();
  };
  const escapePickupText = (value) => String(value ?? '').replace(/[&<>"']/g, (character) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#039;'
  })[character]);

  const selectedPickupStation = () => pickupStations.find((station) => station.id === checkoutPickupStation?.value) || null;
  const pickupStationAddress = (station) => station ? [
    station.county,
    station.sub_county,
    station.town,
    station.address_line,
    station.door_number ? 'Door No ' + station.door_number : ''
  ].filter(Boolean).join(', ') : '';

  const renderSelectedPickupStation = () => {
    const station = selectedPickupStation();
    if (!checkoutPickupStationDetails) return;
    checkoutPickupStationDetails.hidden = !station;
    checkoutPickupStationDetails.innerHTML = station
      ? '<strong>' + escapePickupText(station.station_name) + '</strong><span>' + escapePickupText(pickupStationAddress(station)) + '</span>' +
        (station.latitude!=null&&station.longitude!=null?'<span>Coordinates: <b>'+escapePickupText(station.latitude)+', '+escapePickupText(station.longitude)+'</b></span>':'') +
        (station.map_link?'<span><a href="'+escapePickupText(station.map_link)+'" target="_blank" rel="noopener noreferrer">📍 Open Pickup Station Location ↗</a></span>':'') +
        '<span>Shipping fee to this Pickup Station: <b>' + deliveryMoney(station.shipping_fee_kes??0) + '</b></span>' +
        '<span>Pickup service fee: <b>' + Number(station.service_fee_percent || 0).toLocaleString() + '%</b> of the items subtotal</span>'
      : '';
  };

  const populatePickupStations = () => {
    if (!checkoutPickupStation) return;
    checkoutPickupStation.replaceChildren();
    const prompt = document.createElement('option');
    prompt.value = '';
    prompt.textContent = pickupStations.length ? 'Select pickup station' : 'No active pickup station available';
    checkoutPickupStation.appendChild(prompt);
    pickupStations.forEach((station) => {
      const option = document.createElement('option');
      option.value = station.id;
      option.textContent = station.station_name + ' — ' + station.town + ' — Shipping ' + deliveryMoney(station.shipping_fee_kes??0);
      checkoutPickupStation.appendChild(option);
    });
    checkoutPickupStation.disabled = pickupStations.length === 0;
    renderSelectedPickupStation();
  };

  const loadPickupStations = async (user) => {
    pickupStations = [];
    populatePickupStations();
    if (!user || !window.leogoAuth?.client) {
      if (checkoutPickupStationStatus) checkoutPickupStationStatus.textContent = 'Sign in to load active pickup stations.';
      updateCheckoutFees();
      updateCheckoutReadiness();
      return;
    }
    if (checkoutPickupStationStatus) checkoutPickupStationStatus.textContent = 'Loading active pickup stations…';
    const { data, error } = await window.leogoAuth.client
      .from('pickup_stations')
      .select('id,station_name,county,sub_county,town,address_line,landmark,door_number,service_fee_percent,shipping_fee_kes,display_order,latitude,longitude,map_link')
      .eq('is_active', true)
      .order('display_order', { ascending: true })
      .order('station_name', { ascending: true });
    if (error) {
      if (checkoutPickupStationStatus) checkoutPickupStationStatus.textContent = 'Pickup stations could not be loaded. Please try again.';
      updateCheckoutFees();
      updateCheckoutReadiness();
      return;
    }
    pickupStations = Array.isArray(data) ? data : [];
    populatePickupStations();
    if (checkoutPickupStationStatus) checkoutPickupStationStatus.textContent = pickupStations.length
      ? 'Pickup Station shipping fees and service fees are managed by authorized LEOGO Admin/Staff.'
      : 'No active pickup station is available. Please choose another delivery zone.';
    updateCheckoutFees();
    updateCheckoutReadiness();
  };

  const customerExperience=window.leogoCustomerExperience;
  const renderQuickDeliveryBanner=()=>{
    const node=document.getElementById('quickDeliveryEstimate');
    if(node&&customerExperience)node.textContent=customerExperience.deliveryBanner(checkoutCounty?.value);
  };
  const checkoutLocationDirectory=customerExperience?.createLocationDirectory({
    county:checkoutCounty,subCounty:checkoutSubCounty,status:document.getElementById('checkoutLocationStatus'),
    getClient:()=>window.leogoAuth?.client,document,
    onChange:()=>{renderQuickDeliveryBanner();updateCheckoutFees();updateCheckoutReadiness();}
  });
  const refreshCheckoutLocations=()=>checkoutLocationDirectory?.refresh();
  checkoutCounty?.addEventListener('change',()=>{
    checkoutLocationDirectory?.populateSubCounties();
    renderQuickDeliveryBanner();
    updateCheckoutFees();
  });
  const refreshRewardTerms=customerExperience?.createRewardsDisplay({
    node:document.getElementById('publicShoppingPointsTerms'),getAuth:()=>window.leogoAuth
  });
  document.addEventListener('leogo:authchange',()=>void refreshRewardTerms?.());
  document.addEventListener('DOMContentLoaded',()=>{void refreshCheckoutLocations();void refreshRewardTerms?.();},{once:true});
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)void refreshRewardTerms?.();});

  const prefillCheckoutFromPrimaryProfile = async () => {
    const client=window.leogoAuth?.client;
    const user=window.leogoAuth?.getUser?.();
    if(!client||!user)return;
    const {data:profile,error}=await client.from('customer_profiles')
      .select('full_name,phone,county,sub_county,estate,nearest_landmark')
      .eq('user_id',user.id).maybeSingle();
    if(error||!profile||window.leogoAuth?.getUser?.()?.id!==user.id)return;
    const receiver=document.getElementById('checkoutReceiverName');
    const contact=document.getElementById('checkoutContactNumber');
    const estate=document.getElementById('checkoutEstate');
    const landmark=document.getElementById('checkoutLandmark');
    if(receiver&&!receiver.value.trim())receiver.value=profile.full_name||'';
    if(contact&&!contact.value.trim())contact.value=profile.phone||'';
    const prefilled=checkoutLocationDirectory?.prefill(profile.county,profile.sub_county);
    if(prefilled){
      if(estate&&!estate.value.trim())estate.value=profile.estate||'';
      if(landmark&&!landmark.value.trim())landmark.value=profile.nearest_landmark||'';
    }
    updateCheckoutReadiness();
  };

  function updateCheckoutPointsTotals() {
    const total=Number(checkoutShell?.dataset.checkoutGrandTotal||0);
    const balance=Math.max(0,Number(checkoutRewardPointsBalance||0));
    const maxShare=Math.min(0.5,Math.max(0,Number(checkoutRewardMaxShare||0.5)));
    const healthOnlyCart=testCart.length>0&&testCart.every((item)=>cartItemSource(item)==='health_medicine');
    const eligible=!healthOnlyCart&&balance>0&&total>balance;
    const toggle=document.getElementById('checkoutUsePoints');
    if(toggle){
      toggle.disabled=!eligible;
      if(!eligible)toggle.checked=false;
    }
    const useVoucher=Boolean(toggle?.checked)&&eligible;
    const maxByRule=Math.round(total*maxShare*100)/100;
    const applied=useVoucher?Math.min(balance,maxByRule):0;
    const due=Math.max(0,Math.round((total-applied)*100)/100);
    if(checkoutShell){
      checkoutShell.dataset.checkoutPointsApplied=String(applied);
      checkoutShell.dataset.checkoutExternalAmountDue=String(due);
    }
    const appliedNode=document.getElementById('checkoutPointsApplied');
    const dueNode=document.getElementById('checkoutAmountDue');
    const paymentPoints=document.getElementById('paymentPointsUsed');
    const paymentDue=document.getElementById('paymentAmountDue');
    const availableNode=document.getElementById('checkoutPointsAvailable');
    const rewardsSummary=document.getElementById('checkoutRewardsSummary');
    if(rewardsSummary)rewardsSummary.textContent=balance>0
      ? 'Available Shopping Voucher: '+deliveryMoney(balance)+' · can be combined with an eligible payment'
      : 'No Shopping Voucher available yet · view wallet rewards';
    const panel=document.getElementById('checkoutPointsPanel');
    if(appliedNode)appliedNode.textContent=deliveryMoney(applied);
    if(dueNode)dueNode.textContent=deliveryMoney(due);
    if(paymentPoints)paymentPoints.textContent=deliveryMoney(applied);
    if(paymentDue)paymentDue.textContent=deliveryMoney(due);
    if(availableNode){
      availableNode.textContent=healthOnlyCart
        ? 'Shopping Voucher is not yet available for Health & Medicine checkout.'
        : balance<=0
          ? 'You do not have a Shopping Voucher balance yet.'
          : total>0&&total<=balance
            ? 'Voucher balance '+deliveryMoney(balance)+'. Checkout must be above '+deliveryMoney(balance)+' to use it.'
            : 'Shopping Voucher balance '+deliveryMoney(balance)+' · covers up to 50% of eligible checkout.';
    }
    panel?.classList.toggle('is-active',applied>0);
    panel?.classList.remove('is-covered');
  }

  const checkoutDistanceQuoteKeyForCurrent=()=>JSON.stringify({
    zone:checkoutDeliveryZone?.value||'',county:checkoutCounty?.value||'',subCounty:checkoutSubCounty?.value||'',
    estate:document.getElementById('checkoutEstate')?.value.trim()||'',
    locationLink:document.getElementById('checkoutLocationLink')?.value.trim()||''
  });
  async function refreshCheckoutDistanceQuote(){
    const client=window.leogoAuth?.client;
    const zone=checkoutDeliveryZone?.value||'';
    const key=checkoutDistanceQuoteKeyForCurrent();
    const request=++checkoutDistanceQuoteRequest;
    checkoutDistanceQuote=null;checkoutDistanceQuoteKey='';
    if(checkoutDistanceGuidance)checkoutDistanceGuidance.hidden=true;
    if(!client||!window.leogoAuth?.isAuthenticated?.()||!['cbd','estate','outside'].includes(zone)||cartRequiresRouteQuote(testCart,checkoutCounty?.value,zone)){
      updateCheckoutFees();return null;
    }
    const locationLink=document.getElementById('checkoutLocationLink')?.value.trim()||'';
    const pin=checkoutCoordinates?.value.trim()||locationLink;
    try{
      const {data,error}=await client.rpc('customer_marketplace_delivery_distance_quote',{
        p_county:checkoutCounty?.value||null,p_sub_county:checkoutSubCounty?.value||null,
        p_estate:document.getElementById('checkoutEstate')?.value.trim()||null,p_location_link:locationLink||pin||null
      });
      if(error)throw error;
      if(request!==checkoutDistanceQuoteRequest)return null;
      if(data?.applied){
        checkoutDistanceQuote=data;checkoutDistanceQuoteKey=key;
        if(checkoutDistanceGuidance){
          checkoutDistanceGuidance.textContent='Approx. '+Number(data.distance_km).toLocaleString('en-KE',{maximumFractionDigits:1})+' km from '+(data.origin_center_name||'the matching LEOGO Sorting Center')+' · distance fee '+deliveryMoney(data.delivery_fee_kes)+'. Approximate straight-line estimate.';
          checkoutDistanceGuidance.hidden=false;
        }
      }else if(data?.enabled&&checkoutDistanceGuidance){
        const messages={destination_pin_required:'Pin the delivery destination to calculate the distance amount. Current zone fee is shown until a valid pin is available.',sorting_center_location_missing:'A matching Sorting Center still needs map coordinates. The current zone fee remains in use.',destination_pin_invalid:'The destination pin could not be read. The current zone fee remains in use.'};
        checkoutDistanceGuidance.textContent=messages[data.reason]||'Distance pricing is enabled, but a matching pin/center is not ready. The current zone fee remains in use.';
        checkoutDistanceGuidance.hidden=false;
      }
    }catch(error){
      if(request===checkoutDistanceQuoteRequest&&checkoutDistanceGuidance){
        checkoutDistanceGuidance.textContent='Distance quote is temporarily unavailable. The existing zone fee remains shown.';
        checkoutDistanceGuidance.hidden=false;
      }
      console.warn('Marketplace distance quote unavailable:',error);
    }
    if(request===checkoutDistanceQuoteRequest)updateCheckoutFees();
    return checkoutDistanceQuote;
  }
  function updateCheckoutFees() {
    applyDeliveryRateLabels();
    window.leogoDeliveryEta?.showCheckout(testCart,checkoutCounty?.value,checkoutDeliveryZone?.value);
    const subtotal = Number(checkoutShell?.dataset.checkoutOriginalSubtotal || checkoutShell?.dataset.checkoutSubtotal || 0);
    const serviceRate = checkoutServiceRateFor(subtotal);
    const serviceFee = subtotal * serviceRate;
    const deliveryRules = {
      cbd: { amount: Number(deliveryRateSettings.cbd_fee_kes??50), label: deliveryMoney(deliveryRateSettings.cbd_fee_kes??50) },
      estate: { amount: Number(deliveryRateSettings.estate_fee_kes??80), label: deliveryMoney(deliveryRateSettings.estate_fee_kes??80) },
      outside: { amount: Number(deliveryRateSettings.outside_town_fee_kes??200), label: 'From ' + deliveryMoney(deliveryRateSettings.outside_town_fee_kes??200) },
      quote: { amount: null, label: 'Admin quote' },
      pickup: { amount: Number(selectedPickupStation()?.shipping_fee_kes??0), label: selectedPickupStation() ? deliveryMoney(selectedPickupStation()?.shipping_fee_kes??0) : 'Select pickup station' }
    };
    let delivery = deliveryRules[checkoutDeliveryZone?.value];
    const currentDistanceKey=checkoutDistanceQuoteKeyForCurrent();
    if(checkoutDistanceQuote?.applied&&checkoutDistanceQuoteKey===currentDistanceKey){
      const amount=Number(checkoutDistanceQuote.delivery_fee_kes);
      delivery={amount,label:deliveryMoney(amount)};
    }
    if(cartRequiresRouteQuote(testCart,checkoutCounty?.value,checkoutDeliveryZone?.value)){
      delivery={amount:null,label:checkoutCounty?.value?'Awaiting route quote':'Select delivery county'};
    }
    const station = checkoutDeliveryZone?.value === 'pickup' ? selectedPickupStation() : null;
    const pickupRate = Number(station?.service_fee_percent || 0);
    const pickupFee = subtotal * (pickupRate / 100);
    if (checkoutServiceRate) checkoutServiceRate.textContent = '(' + (serviceRate * 100) + '%)';
    if (checkoutServiceFeeValue) checkoutServiceFeeValue.textContent = deliveryMoney(serviceFee);
    if (checkoutPickupFeeRow) checkoutPickupFeeRow.hidden = checkoutDeliveryZone?.value !== 'pickup';
    if (checkoutPickupFeeRate) checkoutPickupFeeRate.textContent = '(' + pickupRate.toLocaleString() + '%)';
    if (checkoutPickupFeeValue) checkoutPickupFeeValue.textContent = deliveryMoney(pickupFee);
    if (checkoutDeliveryFeeValue) checkoutDeliveryFeeValue.textContent = delivery?.label || 'Select zone';
    const grandTotal=delivery?.amount===null
      ? null
      : Math.round((subtotal + serviceFee + pickupFee + (delivery?.amount || 0))*100)/100;
    if(checkoutShell)checkoutShell.dataset.checkoutGrandTotal=grandTotal===null?'0':String(grandTotal);
    if (checkoutGrandTotalValue) {
      checkoutGrandTotalValue.textContent = grandTotal===null
        ? 'Pending quote'
        : deliveryMoney(grandTotal);
    }
    updateCheckoutPointsTotals();
    void refreshMarketplacePromotionQuote();
  }
  document.addEventListener('leogo:delivery-estimates-ready',()=>{
    window.leogoDeliveryEta?.showCheckout(testCart,checkoutCounty?.value,checkoutDeliveryZone?.value);
  });
  let promotionQuoteRequest=0;
  let promotionQuoteKey='';
  let promotionQuoteValue=null;
  let promotionQuoteAt=0;
  const promotionNode=(id)=>document.getElementById(id);
  function renderCartRouteQuote(quote,message=''){
    const cartContainer=promotionNode('cartShellItems');
    if(!cartContainer)return;
    let node=promotionNode('cartRouteDeliverySummary');
    if(!node){node=document.createElement('p');node.id='cartRouteDeliverySummary';node.setAttribute('role','status');cartContainer.append(node);}
    if(message){node.hidden=false;node.textContent=message;return;}
    node.hidden=!quote?.applies;
    window.leogoRouteDelivery?.renderQuote(node,quote);
  }
  function showPendingRouteQuote(){
    if(checkoutDeliveryFeeValue)checkoutDeliveryFeeValue.textContent='Awaiting route quote';
    if(checkoutGrandTotalValue)checkoutGrandTotalValue.textContent='Pending quote';
    if(checkoutShell)checkoutShell.dataset.checkoutGrandTotal='0';
    updateCheckoutPointsTotals();
  }
  async function refreshMarketplacePromotionQuote(force=false) {
    const request=++promotionQuoteRequest;
    const client=window.leogoAuth?.client;
    if(!client||!window.leogoAuth?.isAuthenticated?.()||!testCart.length||
       testCart.some(item=>cartItemSource(item)!=='seller')||!checkoutDeliveryZone?.value||
       (checkoutDeliveryZone.value!=='pickup'&&!checkoutCounty?.value)){
      promotionQuoteKey='';promotionQuoteValue=null;
      promotionNode('checkoutMarketDaySavingsRow')?.setAttribute('hidden','');
      promotionNode('checkoutLeogoDeliveryOfferRow')?.setAttribute('hidden','');
      promotionNode('checkoutRouteDeliverySummary')?.setAttribute('hidden','');
      const status=promotionNode('checkoutPromotionQuoteStatus');
      const pending=cartRequiresRouteQuote(testCart,checkoutCounty?.value,checkoutDeliveryZone?.value);
      if(status)status.textContent=pending&&checkoutCounty?.value?(window.leogoAuth?.isAuthenticated?.()?'Select a delivery area for a verified route quote.':'Sign in for a verified delivery quote.'):'';
      renderCartRouteQuote(null,pending&&checkoutCounty?.value?'Delivery fee will be confirmed before payment.':'');
      return null;
    }
    const args={
      p_items:testCart.map(item=>({product_id:item.productId,variant_id:item.variantId||null,quantity:item.quantity})),
      p_delivery_zone:checkoutDeliveryZone.value,p_county:checkoutCounty?.value||null,
      p_sub_county:checkoutSubCounty?.value||null,
      p_estate:promotionNode('checkoutEstate')?.value.trim()||null,
      p_location_link:promotionNode('checkoutLocationLink')?.value.trim()||checkoutCoordinates?.value.trim()||null,
      p_pickup_station_id:checkoutDeliveryZone.value==='pickup'?selectedPickupStation()?.id||null:null
    };
    if(args.p_delivery_zone==='pickup'&&!args.p_pickup_station_id){promotionQuoteKey='';promotionQuoteValue=null;return null;}
    const key=JSON.stringify(args);
    const routePending=cartRequiresRouteQuote(testCart,checkoutCounty?.value,checkoutDeliveryZone?.value);
    if(routePending&&key!==promotionQuoteKey)showPendingRouteQuote();
    // Always re-check server prices: stock, market schedules and delivery
    // campaign budgets can change while a customer has the checkout open.
    const quoteStatus=promotionNode('checkoutPromotionQuoteStatus');
    if(quoteStatus)quoteStatus.textContent='Checking current Market Day and delivery offers…';
    let data,error;
    try{({data,error}=await client.rpc('customer_market_day_checkout_quote',args));}catch(cause){error=cause;}
    if(request!==promotionQuoteRequest||!window.leogoAuth?.isAuthenticated?.())return null;
    if(error||!data){
      promotionQuoteKey='';promotionQuoteValue=null;
      if(routePending)showPendingRouteQuote();
      if(quoteStatus)quoteStatus.textContent=error?.message||'Live checkout total is temporarily unavailable. Please retry before paying.';
      promotionNode('checkoutRouteDeliverySummary')?.setAttribute('hidden','');
      renderCartRouteQuote(null,error?.message||'Delivery quote unavailable. Select a delivery location and retry before payment.');
      return null;
    }
    promotionQuoteKey=key;promotionQuoteValue=data;promotionQuoteAt=Date.now();
    let routeSummary=promotionNode('checkoutRouteDeliverySummary');
    if(!routeSummary&&data.route_delivery?.applies){
      routeSummary=document.createElement('div');
      routeSummary.id='checkoutRouteDeliverySummary';
      routeSummary.setAttribute('role','status');
      routeSummary.style.cssText='padding:10px 12px;border-radius:10px;background:#eef7ff;color:#173760;overflow-wrap:anywhere';
      checkoutDeliveryFeeValue?.closest('.checkout-total-row')?.parentElement?.append(routeSummary);
    }
    if(routeSummary){
      routeSummary.hidden=!data.route_delivery?.applies;
      window.leogoRouteDelivery?.renderQuote(routeSummary,data.route_delivery);
    }
    renderCartRouteQuote(data.route_delivery);
    const savings=Math.max(0,Number(data.discount_kes||0));
    const subsidy=Math.max(0,Number(data.leogo_delivery_subsidy_kes||0));
    const show=(id,on)=>{const n=promotionNode(id);if(n)n.hidden=!on;};
    show('checkoutMarketDaySavingsRow',savings>0);
    show('checkoutLeogoDeliveryOfferRow',subsidy>0);
    if(promotionNode('checkoutMarketDaySavingsValue'))promotionNode('checkoutMarketDaySavingsValue').textContent='−'+deliveryMoney(savings);
    if(promotionNode('checkoutLeogoDeliveryOfferValue'))promotionNode('checkoutLeogoDeliveryOfferValue').textContent=deliveryMoney(subsidy)+' saved';
    if(promotionNode('checkoutSubtotalValue'))promotionNode('checkoutSubtotalValue').textContent=deliveryMoney(data.items_subtotal_kes);
    if(checkoutServiceFeeValue)checkoutServiceFeeValue.textContent=deliveryMoney(data.service_fee_kes);
    if(checkoutPickupFeeValue)checkoutPickupFeeValue.textContent=deliveryMoney(data.pickup_fee_kes);
    if(checkoutDeliveryFeeValue)checkoutDeliveryFeeValue.textContent=subsidy>0?'FREE — LEOGO offer':deliveryMoney(data.delivery_fee_kes);
    if(checkoutGrandTotalValue)checkoutGrandTotalValue.textContent=deliveryMoney(data.grand_total_kes);
    if(checkoutShell){
      checkoutShell.dataset.checkoutSubtotal=String(data.items_subtotal_kes);
      checkoutShell.dataset.checkoutGrandTotal=String(data.grand_total_kes);
    }
    if(quoteStatus)quoteStatus.textContent=savings>0||subsidy>0
      ? '✓ Approved LEOGO promotions applied. Offers and stock are reconfirmed when you place the order.'
      : '✓ Current server-calculated checkout total.';
    updateCheckoutPointsTotals();
    if(paymentOrderTotal)paymentOrderTotal.textContent=checkoutTotalText();
    return data;
  }
  [checkoutCounty,checkoutSubCounty,promotionNode('checkoutEstate'),checkoutPickupStation].forEach(field=>{
    field?.addEventListener('change',()=>{void refreshMarketplacePromotionQuote(true);});
    if(field?.id==='checkoutEstate')field.addEventListener('blur',()=>{void refreshMarketplacePromotionQuote(true);});
  });
  checkoutDeliveryZone?.addEventListener('change', () => {
    const isPickup = checkoutDeliveryZone.value === 'pickup';
    if (checkoutPickupStationWrap) checkoutPickupStationWrap.hidden = !isPickup;
    if (checkoutAddressFieldset) checkoutAddressFieldset.hidden = isPickup;
    updateCheckoutFees();
    updateCheckoutReadiness();
  });
  checkoutPickupStation?.addEventListener('change', () => {
    renderSelectedPickupStation();
    updateCheckoutFees();
    updateCheckoutReadiness();
  });
  document.addEventListener('leogo:authchange', (event) => {
    updateCheckoutFees();
    loadPickupStations(event.detail?.user || null);
    loadDeliveryRateSettings();
    loadOrderSettings();
    loadLipaPolePoleSettings();
  });
  window.setTimeout(loadDeliveryRateSettings,700);
  window.setTimeout(loadOrderSettings,720);
  window.setTimeout(loadLipaPolePoleSettings,740);
  applyDeliveryRateLabels();
  applyOrderSettingLabels();
  applyLipaPolePoleSettingLabels();
  updateCheckoutFees();

  checkoutPinLocation?.addEventListener('click', () => {
    if (!navigator.geolocation) {
      checkoutPinStatus.textContent = 'Location pinning is not supported on this device.';
      return;
    }
    checkoutPinLocation.disabled = true;
    checkoutPinStatus.textContent = 'Getting your current location…';
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => {
        const latitude = coords.latitude.toFixed(6);
        const longitude = coords.longitude.toFixed(6);
        const mapsLink = 'https://www.google.com/maps?q=' + latitude + ',' + longitude;
        checkoutCoordinates.value = latitude + ',' + longitude;
        const checkoutLocationLink = document.getElementById('checkoutLocationLink');
        if (checkoutLocationLink) checkoutLocationLink.value = mapsLink;
        checkoutPinStatus.textContent = '✓ Location pinned and the Google Maps link was added automatically.';
        checkoutPinLocation.disabled = false;
        void refreshCheckoutDistanceQuote();
      },
      () => {
        checkoutPinStatus.textContent = 'Location could not be pinned. Paste a location link or continue with the written address.';
        checkoutPinLocation.disabled = false;
      },
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 60000 }
    );
  });

  document.getElementById('checkoutLocationLink')?.addEventListener('change',()=>void refreshCheckoutDistanceQuote());
  [checkoutCounty,checkoutSubCounty,checkoutDeliveryZone,document.getElementById('checkoutEstate')].forEach((input)=>input?.addEventListener('change',()=>void refreshCheckoutDistanceQuote()));
  const checkoutDetailsStep = document.getElementById('checkoutDetailsStep');
  const checkoutPaymentStep = document.getElementById('checkoutPaymentStep');
  const continueToPayment = document.getElementById('continueToPayment');
  const backToCheckoutDetails = document.getElementById('backToCheckoutDetails');
  const paymentMethodButtons = customerShellModal?.querySelectorAll('[data-payment-method]');
  const walletCheckoutPanel = document.getElementById('walletCheckoutPanel');
  const walletCheckoutPayButton = document.getElementById('walletCheckoutPayButton');
  const walletCheckoutStatus = document.getElementById('walletCheckoutStatus');
  let walletCheckoutReady = false;
  let walletCheckoutRequestId = null;
  let marketplaceCheckoutRequest = null;
  async function getMarketplaceCheckoutRequest(args) {
    if(!globalThis.crypto?.randomUUID||!globalThis.crypto?.subtle) throw new Error('Secure checkout unavailable. Try an updated browser.');
    const user=window.leogoAuth?.getUser?.()||(await window.leogoAuth.client.auth.getSession()).data?.session?.user;
    if(!user?.id)throw new Error('Sign in before placing an order.');
    const digest=await globalThis.crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(args)));
    const key='leogo-order-request:'+user.id+':'+Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join('');
    let id=null;
    try{id=sessionStorage.getItem(key);}catch(_){}
    if(!id&&marketplaceCheckoutRequest?.key===key)id=marketplaceCheckoutRequest.id;
    if(!id){id=globalThis.crypto.randomUUID();try{sessionStorage.setItem(key,id);}catch(_){}}
    marketplaceCheckoutRequest={key,id};
    return id;
  }
  function clearMarketplaceCheckoutRequest(){
    if(marketplaceCheckoutRequest){try{sessionStorage.removeItem(marketplaceCheckoutRequest.key);}catch(_){}marketplaceCheckoutRequest=null;}
  }
  const checkoutWalletRewards = document.getElementById('checkoutWalletRewards');
  const paymentRuleNotice = checkoutPaymentStep?.querySelector('[data-admin-managed="cod-payment-rules"]');
  const paymentOrderSummary = checkoutPaymentStep?.querySelector('.payment-order-summary');
  const codOrderFirstNote = document.getElementById('codOrderFirstNote');
  const codFeeCreatedOrderForm = document.getElementById('codFeeCreatedOrderForm');
  const lppDepositForm = document.getElementById('lppDepositForm');
  const standardPaymentProof = document.getElementById('standardPaymentProof');
  const standardPaymentActions = document.getElementById('standardPaymentActions');
  const paymentProofLabel = document.getElementById('paymentProofLabel');
  const mpesaPaymentMessage = document.getElementById('mpesaPaymentMessage');
  const healthPrescriptionPanel = document.getElementById('healthPrescriptionPanel');
  const healthPrescriptionFile = document.getElementById('healthPrescriptionFile');
  const healthPrescriptionFileName = document.getElementById('healthPrescriptionFileName');
  const markPaymentPaid = document.getElementById('markPaymentPaid');
  const markPaymentPaidLabel = document.getElementById('markPaymentPaidLabel');
  const paymentStepStatus = document.getElementById('paymentStepStatus');
  const paymentOrderTotal = document.getElementById('paymentOrderTotal');
  const checkoutUsePoints = document.getElementById('checkoutUsePoints');
  const checkoutPointsAvailable = document.getElementById('checkoutPointsAvailable');
  const selectedPaymentLabel = document.getElementById('selectedPaymentLabel');
  const selectedPaymentStatus = document.getElementById('selectedPaymentStatus');
  const makeCheckoutOrder = document.getElementById('makeCheckoutOrder');
  const orderCreatedPanel = document.getElementById('orderCreatedPanel');
  const createdOrderReference = document.getElementById('createdOrderReference');
  const downloadOrderReceipt = document.getElementById('downloadOrderReceipt');
  const sendOrderWhatsApp = document.getElementById('sendOrderWhatsApp');
  const checkoutTillNumber = customerShellModal?.querySelector('[data-admin-managed="mpesa-till-number"]');
  const checkoutPaybillNumber = customerShellModal?.querySelector('[data-admin-managed="mpesa-paybill-number"]');
  const checkoutPaybillAccountNumber = document.getElementById('checkoutPaybillAccountNumber');
  const checkoutPaymentDestinationDetails = document.getElementById('checkoutPaymentDestinationDetails');
  const checkoutTillButton = customerShellModal?.querySelector('[data-payment-method="till"]');
  const checkoutPaybillButton = customerShellModal?.querySelector('[data-payment-method="paybill"]');
  const checkoutPaymentDestination = document.getElementById('checkoutAdminPaymentDestination');
  const checkoutPaymentDestinationTitle = document.getElementById('checkoutPaymentDestinationTitle');
  const checkoutPaymentDestinationName = document.getElementById('checkoutPaymentDestinationName');
  const checkoutPaymentDestinationNumber = document.getElementById('checkoutPaymentDestinationNumber');
  const checkoutPaymentDestinationInstructions = document.getElementById('checkoutPaymentDestinationInstructions');
  const copyCheckoutPaymentDestination = document.getElementById('copyCheckoutPaymentDestination');
  let selectedCheckoutPayment = '';
  let codOrderFirstReady = false;
  let codFeeStatusRpcUnavailable = false;
  let previewOrderReference = '';
  let marketplacePaymentDestination = null;

  const checkoutTotalText = () => checkoutGrandTotalValue?.textContent || 'KSh 0';
  const checkoutSubtotal = () => Number(checkoutShell?.dataset.checkoutSubtotal || 0);
  const checkoutGrandTotalNumber = () => Number(checkoutShell?.dataset.checkoutGrandTotal || 0);
  const checkoutPointsAppliedNumber = () => Number(checkoutShell?.dataset.checkoutPointsApplied || 0);
  const checkoutExternalAmountDueNumber = () => Number(checkoutShell?.dataset.checkoutExternalAmountDue || checkoutGrandTotalNumber());
  const healthCartRequiresPrescription = () =>
    testCart.some((item) => cartItemSource(item)==='health_medicine' && item.requiresPrescription===true);
  // Pharmacist review must match the exact cart and current customer before payment.
  let rxReview=null;let rxSubmitting=false;
  const rxItems=()=>testCart.filter(item=>cartItemSource(item)==='health_medicine').map(item=>({product_id:item.healthProductId,quantity:item.quantity}));
  const rxKey=()=>JSON.stringify(rxItems().sort((a,b)=>String(a.product_id).localeCompare(String(b.product_id))));
  const rxOwner=()=>window.leogoAuth?.getUser?.()?.id||null;
  const rxMatch=()=>Boolean(rxReview&&rxOwner()&&rxReview.owner===rxOwner()&&rxReview.key===rxKey()&&new Date(rxReview.expires_at).getTime()>Date.now());
  const rxCurrent=()=>Boolean(rxMatch()&&rxReview.status==='approved'&&rxReview.review_id&&rxReview.prescription_path);
  const rxStatusNode=document.getElementById('healthPrescriptionReviewStatus');
  const rxSubmit=document.getElementById('submitHealthPrescriptionReview');
  const rxRefresh=document.getElementById('refreshHealthPrescriptionReview');
  const syncHealthPrescriptionPanel=()=>{
    const required=healthCartRequiresPrescription();
    if(healthPrescriptionPanel)healthPrescriptionPanel.hidden=!required;
    if(healthPrescriptionFile){healthPrescriptionFile.required=false;healthPrescriptionFile.disabled=!required;}
    const reviewChanged=rxReview&&(rxReview.key!==rxKey()||rxReview.owner!==rxOwner());
    if(!required||reviewChanged){
      rxReview=null;
      if(healthPrescriptionFile)healthPrescriptionFile.value='';
      if(healthPrescriptionFileName)healthPrescriptionFileName.textContent='PDF, JPG, PNG or WEBP · maximum 8 MB';
      if(rxStatusNode)rxStatusNode.textContent='Submit your prescription before payment.';
    }
    if(rxSubmit)rxSubmit.disabled=!required||rxSubmitting||Boolean(rxMatch()&&['pending','approved'].includes(rxReview.status));
  };
  const reviewMessage=message=>{if(rxStatusNode)rxStatusNode.textContent=message;};
  const refreshRxReview=async()=>{
    if(!healthCartRequiresPrescription()||!rxOwner())return false;
    const key=rxKey(),owner=rxOwner();
    const {data,error}=await window.leogoAuth.client.rpc('customer_health_prescription_review_status',{p_items:rxItems()});
    if(key!==rxKey()||owner!==rxOwner())return false;
    if(error){rxReview=null;reviewMessage(error.message||'Could not check review. Do not pay.');updateCheckoutReadiness();return false;}
    rxReview={...data,key,owner};
    reviewMessage(data.status==='approved'?'Pharmacist review approved. Continue to verified payment.':data.status==='pending'?'Waiting for pharmacist review. Do not pay yet.':data.status==='declined'?'The pharmacy could not approve this request. Contact the licensed pharmacy for clarification; no payment is required.':data.status==='expired'?'Review expired or credentials changed. Submit a new review.':'Submit your private prescription before payment.');
    syncHealthPrescriptionPanel();updateCheckoutReadiness();return rxCurrent();
  };
  rxRefresh?.addEventListener('click',async()=>{
    if(!healthCartRequiresPrescription())return;
    if(!rxOwner()){window.leogoAuth?.requireLogin?.('Sign in to review your prescription request.');return;}
    rxRefresh.disabled=true;
    try{await refreshRxReview();}catch(error){rxReview=null;reviewMessage(error.message||'Review could not load. Do not pay.');updateCheckoutReadiness();}
    finally{rxRefresh.disabled=false;}
  });
  rxSubmit?.addEventListener('click',async()=>{
    if(rxSubmitting||!healthCartRequiresPrescription())return;
    if(!rxOwner()){window.leogoAuth?.requireLogin?.('Sign in before submitting your private prescription.');return;}
    const file=healthPrescriptionFile?.files?.[0];
    if(!file){reviewMessage('Select your doctor prescription first.');return;}
    if(!['application/pdf','image/jpeg','image/png','image/webp'].includes(file.type)||file.size>8*1024*1024){reviewMessage('Choose PDF, JPG, PNG or WEBP, at most 8 MB.');return;}
    const key=rxKey(),owner=rxOwner();rxSubmitting=true;rxSubmit.disabled=true;
    try{
      await refreshRxReview();
      if(rxMatch()&&['approved','pending'].includes(rxReview.status))return;
      if(key!==rxKey()||owner!==rxOwner())throw new Error('Your account or cart changed. Retry.');
      const ext=(file.name.split('.').pop()||'file').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,8)||'file';
      const unique=globalThis.crypto?.randomUUID?.()||Math.random().toString(36).slice(2);
      const path=owner+'/prescription-'+Date.now()+'-'+unique+'.'+ext;
      reviewMessage('Uploading prescription securely…');
      const {error:uploadError}=await window.leogoAuth.client.storage.from('health-prescriptions').upload(path,file,{contentType:file.type,upsert:false});
      if(uploadError)throw uploadError;
      if(key!==rxKey()||owner!==rxOwner())throw new Error('Your cart or account changed; submit a fresh request.');
      const {error}=await window.leogoAuth.client.rpc('customer_submit_health_prescription_review',{p_items:rxItems(),p_prescription_path:path});
      if(error)throw error;
      healthPrescriptionFile.value='';await refreshRxReview();
    }catch(error){reviewMessage(error.message||'Review could not be submitted. Do not pay.');}
    finally{rxSubmitting=false;syncHealthPrescriptionPanel();}
  });
  healthPrescriptionFile?.addEventListener('change',()=>{
    const file=healthPrescriptionFile.files?.[0]||null;
    if(healthPrescriptionFileName)healthPrescriptionFileName.textContent=file?file.name+' · '+Math.max(1,Math.round(file.size/1024))+' KB':'PDF, JPG, PNG or WEBP · maximum 8 MB';
  });

  const loadCheckoutRewardPoints = async () => {
    if (!window.leogoAuth?.isAuthenticated?.() || !window.leogoAuth?.client) {
      checkoutRewardPointsBalance=0;
      checkoutRewardMaxShare=0.5;
      updateCheckoutPointsTotals();
      syncSelectedPaymentPresentation();
      return 0;
    }

    const {data,error}=await window.leogoAuth.client.rpc('get_my_reward_points_balance');
    if(error||!data?.success){
      checkoutRewardPointsBalance=0;
      checkoutRewardMaxShare=0.5;
      const available=document.getElementById('checkoutPointsAvailable');
      if(available)available.textContent='Shopping Voucher could not be loaded. Refresh and try again.';
      updateCheckoutPointsTotals();
      syncSelectedPaymentPresentation();
      return 0;
    }

    checkoutRewardPointsBalance=Math.max(0,Number(data.shopping_voucher_balance_kes??data.points_value_kes??data.points??0));
    checkoutRewardMaxShare=Math.min(0.5,Math.max(0,Number(data.max_checkout_cover_percent??50)/100));
    updateCheckoutPointsTotals();
    syncSelectedPaymentPresentation();
    return checkoutRewardPointsBalance;
  };

  const refreshWalletCheckoutReadiness = async () => {
    walletCheckoutReady = false;
    if(walletCheckoutPayButton){walletCheckoutPayButton.disabled=true;walletCheckoutPayButton.textContent='Partner Activation Required';}
    if(walletCheckoutStatus)walletCheckoutStatus.textContent='Wallet cash checkout is awaiting LEOGO activation and settlement verification.';
    if(!window.leogoAuth?.isAuthenticated?.())return false;
    try{
      const {data,error}=await window.leogoAuth.client.rpc('customer_wallet_checkout_readiness');
      walletCheckoutReady=!error && data===true;
    }catch(_error){walletCheckoutReady=false;}
    if(walletCheckoutPayButton){walletCheckoutPayButton.disabled=!walletCheckoutReady;walletCheckoutPayButton.textContent=walletCheckoutReady?'Pay securely from Savings Wallet':'Partner Activation Required';}
    if(walletCheckoutStatus)walletCheckoutStatus.textContent=walletCheckoutReady
      ? 'LEOGO will deduct the confirmed order balance from your verified savings and settle the seller after delivery.'
      : 'Wallet cash checkout is awaiting LEOGO activation and settlement verification.';
    return walletCheckoutReady;
  };

  let healthReservationKey=null,healthReservationFingerprint=null;
  function syncSelectedPaymentPresentation() {
    const healthOnly=cartHasSource('health_medicine')&&!cartHasSource('seller');
    paymentMethodButtons?.forEach(b=>{b.querySelectorAll('small').forEach(n=>{if(n.querySelector('[data-admin-managed="mpesa-till-number"],[data-admin-managed="mpesa-paybill-number"],#checkoutPaybillAccountNumber')){n.hidden=healthOnly;n.style.display=healthOnly?'none':'';}});});
    if(healthOnly){
      if(lppDepositForm)lppDepositForm.hidden=true;
      if(walletCheckoutPanel)walletCheckoutPanel.hidden=true;
      if(standardPaymentProof)standardPaymentProof.hidden=true;
      if(checkoutPaymentDestination)checkoutPaymentDestination.hidden=true;
      if(paymentRuleNotice)paymentRuleNotice.hidden=true;
      if(codOrderFirstNote)codOrderFirstNote.hidden=true;
      if(paymentOrderSummary)paymentOrderSummary.hidden=true;
      if(makeCheckoutOrder){makeCheckoutOrder.hidden=!['till','paybill','cod'].includes(selectedCheckoutPayment);makeCheckoutOrder.textContent='Reserve Health Order';}
      if(standardPaymentActions)standardPaymentActions.hidden=false;
      if(selectedPaymentStatus)selectedPaymentStatus.textContent='Reserve before paying';
      return;
    }
    if(makeCheckoutOrder&&!makeCheckoutOrder.disabled)makeCheckoutOrder.textContent='Make Order';
    const due=checkoutExternalAmountDueNumber();

    if(!selectedCheckoutPayment){
      if(lppDepositForm)lppDepositForm.hidden=true;
      if(walletCheckoutPanel)walletCheckoutPanel.hidden=true;
      if(standardPaymentProof)standardPaymentProof.hidden=true;
      if(checkoutPaymentDestination)checkoutPaymentDestination.hidden=marketplacePaymentDestination?.account_type !== 'bank';
      if(paymentRuleNotice)paymentRuleNotice.hidden=true;
      if(codOrderFirstNote)codOrderFirstNote.hidden=true;
      if(paymentOrderSummary)paymentOrderSummary.hidden=true;
      if(makeCheckoutOrder)makeCheckoutOrder.hidden=true;
      if(standardPaymentActions)standardPaymentActions.hidden=false;
      if(selectedPaymentLabel)selectedPaymentLabel.textContent='Not selected';
      if(selectedPaymentStatus)selectedPaymentStatus.textContent='Waiting';
      syncHealthPrescriptionPanel();
      return;
    }

    const labels={till:'M-Pesa Till',paybill:'M-Pesa Paybill',cod:'Cash on Delivery',lipapolepole:'Lipa Pole Pole',wallet:'LEOGO Savings Wallet'};
    if(selectedPaymentLabel)selectedPaymentLabel.textContent=labels[selectedCheckoutPayment]||selectedCheckoutPayment;
    if(selectedPaymentStatus)selectedPaymentStatus.textContent=checkoutPointsAppliedNumber()>0
      ? 'Shopping Voucher applied · remaining payment pending'
      : 'Waiting for confirmation';

    const isLipaPolePole=selectedCheckoutPayment==='lipapolepole';
    const isWallet=selectedCheckoutPayment==='wallet';
    const isCodOrderFirst=selectedCheckoutPayment==='cod' && codOrderFirstReady && !cartHasSource('health_medicine');
    if(lppDepositForm)lppDepositForm.hidden=!isLipaPolePole;
    if(walletCheckoutPanel)walletCheckoutPanel.hidden=!isWallet;
    if(standardPaymentProof)standardPaymentProof.hidden=isLipaPolePole||isWallet||isCodOrderFirst;
    if(codOrderFirstNote)codOrderFirstNote.hidden=!isCodOrderFirst;
    if(checkoutPaymentDestination)checkoutPaymentDestination.hidden=!['till','paybill'].includes(selectedCheckoutPayment);
    if(paymentRuleNotice)paymentRuleNotice.hidden=selectedCheckoutPayment!=='cod';
    if(paymentOrderSummary)paymentOrderSummary.hidden=false;
    if(makeCheckoutOrder)makeCheckoutOrder.hidden=isLipaPolePole||isWallet;
    if(standardPaymentActions)standardPaymentActions.hidden=false; // Keep Back accessible in all modes.
    if(isWallet && checkoutWalletRewards)checkoutWalletRewards.open=true;
    syncHealthPrescriptionPanel();

    if(isLipaPolePole){
      openLppDepositForm();
    }else if(isWallet){
      if(selectedPaymentStatus)selectedPaymentStatus.textContent=walletCheckoutReady?'Wallet checkout ready for verified payment':'Wallet cash checkout pending activation · vouchers remain available';
      const walletOrderTotal=document.getElementById('walletCheckoutOrderTotal');
      if(walletOrderTotal)walletOrderTotal.textContent=deliveryMoney(due);
    }else if(selectedCheckoutPayment==='cod'){
      if(isCodOrderFirst && selectedPaymentStatus)selectedPaymentStatus.textContent='Service and delivery fees required before dispatch';
      paymentProofLabel.textContent='Paste M-Pesa confirmation for LEOGO service and transport fees';
      markPaymentPaidLabel.textContent=checkoutPointsAppliedNumber()>0
        ? 'I understand that LEOGO service and transport fees must be paid and verified before dispatch. My Shopping Voucher has been applied and the remaining COD balance is due on delivery.'
        : 'I understand that LEOGO service and transport fees must be paid and Admin-verified before dispatch. The remaining balance is due on delivery.';
    }else{
      const destinationNumber=window.leogoPayments?.paymentNumber(marketplacePaymentDestination)||'';
      paymentProofLabel.textContent=destinationNumber
        ? 'Paste M-Pesa payment message after paying '+destinationNumber
        : 'Paste M-Pesa payment message';
      markPaymentPaidLabel.textContent=checkoutPointsAppliedNumber()>0
        ? 'I confirm that I paid the remaining '+deliveryMoney(due)+' after my Shopping Voucher was applied.'
        : 'I confirm that I prepaid this order to the Admin-assigned payment account and want to mark the payment as paid.';
    }
  }

  const clearUnavailableMarketplaceSelection = () => {
    if (!['till','paybill'].includes(selectedCheckoutPayment)) return;
    const requiredType = selectedCheckoutPayment === 'till' ? 'mpesa_till' : 'mpesa_paybill';
    if (marketplacePaymentDestination?.account_type === requiredType) return;
    selectedCheckoutPayment = '';
    paymentMethodButtons?.forEach((item) => {
      item.classList.remove('active');
      item.setAttribute('aria-pressed','false');
    });
    if (selectedPaymentLabel) selectedPaymentLabel.textContent = 'Not selected';
    if (selectedPaymentStatus) selectedPaymentStatus.textContent = 'Waiting';
  };

  const renderMarketplacePaymentDestination = (destination, error = null) => {
    marketplacePaymentDestination = destination || null;
    const accountType = destination?.account_type || '';
    const number = window.leogoPayments?.paymentNumber(destination) || '';
    const name = window.leogoPayments?.destinationName(destination) || '';
    const typeLabel = window.leogoPayments?.typeLabel(destination) || 'Order Payment Account';

    const tillAvailable = accountType === 'mpesa_till' && Boolean(destination?.till_number);
    const paybillAvailable = accountType === 'mpesa_paybill' && Boolean(destination?.paybill_number) && Boolean(destination?.account_number);

    if (checkoutTillNumber) checkoutTillNumber.textContent = tillAvailable ? destination.till_number : 'Not assigned';
    if (checkoutPaybillNumber) checkoutPaybillNumber.textContent = paybillAvailable ? destination.paybill_number : 'Not assigned';
    if (checkoutPaybillAccountNumber) checkoutPaybillAccountNumber.textContent = paybillAvailable ? destination.account_number : 'Not assigned';

    if (checkoutTillButton) {
      checkoutTillButton.classList.toggle('is-disabled', !tillAvailable);
      checkoutTillButton.setAttribute('aria-disabled', String(!tillAvailable));
      checkoutTillButton.dataset.paymentUnavailableMessage = tillAvailable ? '' : 'M-Pesa Till is not the active Admin-assigned account for Order Payments.';
    }
    if (checkoutPaybillButton) {
      checkoutPaybillButton.classList.toggle('is-disabled', !paybillAvailable);
      checkoutPaybillButton.setAttribute('aria-disabled', String(!paybillAvailable));
      checkoutPaybillButton.dataset.paymentUnavailableMessage = paybillAvailable ? '' : 'M-Pesa Paybill is not the active Admin-assigned account for Order Payments.';
    }

    if (checkoutPaymentDestinationTitle) {
      checkoutPaymentDestinationTitle.textContent = destination
        ? `${typeLabel} — ${destination.display_name || 'LEOGO Payment'}`
        : 'Order payment account unavailable';
    }
    if (checkoutPaymentDestinationName) {
      checkoutPaymentDestinationName.textContent = destination ? name : '';
    }
    if (checkoutPaymentDestinationNumber) {
      if (accountType === 'bank') {
        checkoutPaymentDestinationNumber.textContent = destination.account_number || 'Account number not configured';
      } else {
        checkoutPaymentDestinationNumber.textContent = number || '—';
      }
    }
    if (checkoutPaymentDestinationDetails) {
      const fields = accountType === 'mpesa_paybill'
        ? [['Business Number', destination?.paybill_number], ['Account Number', destination?.account_number]]
        : accountType === 'bank'
          ? [['Bank Name', destination?.bank_name], ['Account Name', destination?.account_name], ['Account Number', destination?.account_number]]
          : accountType === 'mpesa_till'
            ? [['Till Number', destination?.till_number], ['Account Name', destination?.account_name || destination?.business_name]]
            : [];
      checkoutPaymentDestinationDetails.replaceChildren();
      fields.forEach(([label, value]) => {
        const row = document.createElement('div');
        const heading = document.createElement('strong');
        const content = document.createElement('span');
        heading.textContent = label + ':';
        content.textContent = value || 'Not configured by Admin';
        row.className = 'checkout-payment-detail-row';
        row.append(heading, content);
        if (value && ['Business Number', 'Account Number', 'Till Number'].includes(label)) {
          const copyButton = document.createElement('button');
          copyButton.type = 'button';
          copyButton.className = 'checkout-payment-field-copy';
          copyButton.textContent = 'Copy';
          copyButton.setAttribute('aria-label', 'Copy ' + label);
          copyButton.addEventListener('click', async () => {
            try {
              await navigator.clipboard.writeText(String(value));
              copyButton.textContent = 'Copied!';
              window.setTimeout(() => { if (copyButton.isConnected) copyButton.textContent = 'Copy'; }, 1400);
            } catch {
              if (paymentStepStatus) paymentStepStatus.textContent = label + ': ' + value + '. Select and copy this number manually.';
            }
          });
          row.appendChild(copyButton);
        }
        checkoutPaymentDestinationDetails.appendChild(row);
      });
      checkoutPaymentDestinationDetails.hidden = fields.length === 0;
    }
    if (checkoutPaymentDestinationInstructions) {
      checkoutPaymentDestinationInstructions.textContent = error
        ? 'The Admin payment account could not be loaded. Refresh and try again before paying.'
        : destination
          ? (destination.instructions || 'Use this Admin-assigned account for this order payment.')
          : 'Admin has not assigned an active account to Order Payments. Do not send payment until one is assigned.';
    }
    if (copyCheckoutPaymentDestination) copyCheckoutPaymentDestination.disabled = !number;

    window.leogoPayments?.renderInstructions(checkoutPaymentDestinationDetails,destination,'Marketplace Payment Instructions');
    clearUnavailableMarketplaceSelection();
    syncSelectedPaymentPresentation();
  };

  const loadMarketplacePaymentDestination = async (force = false) => {
    if (!window.leogoAuth?.isAuthenticated?.()) {
      renderMarketplacePaymentDestination(null);
      return null;
    }
    if (!window.leogoPayments) {
      renderMarketplacePaymentDestination(null, new Error('Payment routing is not ready.'));
      return null;
    }
    if (checkoutPaymentDestinationTitle) checkoutPaymentDestinationTitle.textContent = 'Loading Admin payment account…';
    const { data, error } = await window.leogoPayments.getDestination('marketplace_orders', { force });
    renderMarketplacePaymentDestination(data, error);
    return data;
  };

  const updateCashOnDeliveryAvailability = () => {
    const limit = Number(orderSettings.cod_limit_kes ?? checkoutShell?.dataset.codLimit ?? 10000);
    const codButton = customerShellModal?.querySelector('[data-payment-method="cod"]');
    const unavailable = checkoutSubtotal() >= limit;
    codButton?.classList.toggle('is-disabled', unavailable);
    codButton?.setAttribute('aria-disabled', String(unavailable));
    if (unavailable && selectedCheckoutPayment === 'cod') {
      selectedCheckoutPayment = '';
      codButton?.classList.remove('active');
      codButton?.setAttribute('aria-pressed','false');
      if(paymentStepStatus)paymentStepStatus.textContent='Cash on Delivery is not available for this order total. Choose another payment method.';
      syncSelectedPaymentPresentation();
    }
  };

  const showCheckoutStep = (step) => {
    const payment = step === 'payment';
    checkoutDetailsStep.hidden = payment;
    checkoutPaymentStep.hidden = !payment;
    checkoutDetailsStep.classList.toggle('active', !payment);
    checkoutPaymentStep.classList.toggle('active', payment);
    if (payment) {
      paymentOrderTotal.textContent = checkoutTotalText();
      updateCheckoutPointsTotals();
      syncSelectedPaymentPresentation();
      updateCashOnDeliveryAvailability();
    }
  };
  const checkoutReadinessMessage = document.getElementById('checkoutReadinessMessage');
  const deliveryAddressFields = [
    checkoutCounty,
    checkoutSubCounty,
    document.getElementById('checkoutEstate'),
    document.getElementById('checkoutLandmark')
  ];
  const checkoutBaseFields = [
    document.getElementById('checkoutReceiverName'),
    document.getElementById('checkoutContactNumber'),
    checkoutDeliveryZone
  ];
  const checkoutObservedFields = [...checkoutBaseFields, ...deliveryAddressFields, checkoutPickupStation];
  updateCheckoutReadiness = () => {
    const isPickup = checkoutDeliveryZone?.value === 'pickup';
    deliveryAddressFields.forEach((field) => {
      if (field) field.required = !isPickup;
    });
    const requiredFields = isPickup
      ? [...checkoutBaseFields, checkoutPickupStation]
      : [...checkoutBaseFields, ...deliveryAddressFields];
    const shippingPhone = document.getElementById('checkoutContactNumber');
    const compactPhone = String(shippingPhone?.value || '').replace(/[\s()-]/g, '');
    const validShippingPhone = /^(?:0[17]\d{8}|(?:\+?254)[17]\d{8})$/.test(compactPhone);
    if (shippingPhone) {
      shippingPhone.setCustomValidity(shippingPhone.value.trim() && !validShippingPhone
        ? 'Enter a valid Kenyan mobile number for delivery or pickup.'
        : '');
    }
    const detailsComplete = requiredFields.every((field) => field && field.value.trim() !== '') && validShippingPhone;
    const cartReady = typeof testCart !== 'undefined' && testCart.length > 0;
    const healthPrescriptionHold=cartReady&&healthCartRequiresPrescription()&&!rxCurrent();
    syncHealthPrescriptionPanel();
    const ready = detailsComplete && cartReady && !healthPrescriptionHold;
    if (continueToPayment) {
      continueToPayment.disabled = !ready;
      continueToPayment.classList.toggle('is-ready', ready);
      continueToPayment.setAttribute('aria-disabled', String(!ready));
    }
    if (checkoutReadinessMessage) {
      checkoutReadinessMessage.classList.toggle('is-ready', ready);
      checkoutReadinessMessage.textContent = healthPrescriptionHold ? 'Submit your prescription and wait for pharmacist approval before payment. Refresh the review status here.' : ready
        ? '✓ All required details are complete. Continue to payment.'
        : cartReady
          ? isPickup
            ? 'Complete receiver name, valid phone number and choose an active pickup station.'
            : 'Complete receiver name, valid phone number, County, Sub-County, Estate, landmark and delivery zone.'
          : 'Add an item to the cart and complete all required delivery details.';
    }
  };
  checkoutObservedFields.forEach((field) => {
    field?.addEventListener('input', updateCheckoutReadiness);
    field?.addEventListener('change', updateCheckoutReadiness);
  });

  const checkCodOrderFirstCapability = async () => {
    codOrderFirstReady = false;
    if(!window.leogoAuth?.isAuthenticated?.()) return false;
    try{
      const {data,error}=await window.leogoAuth.client.rpc('customer_cod_order_first_ready');
      codOrderFirstReady = !error && data === true;
    }catch(_error){codOrderFirstReady=false;}
    syncSelectedPaymentPresentation();
    return codOrderFirstReady;
  };
  const checkHealthDeliveryScope=async(statusNode)=>{
    if(!cartHasSource('health_medicine'))return true;
    if(!window.leogoAuth?.isAuthenticated?.()){window.leogoAuth?.requireLogin?.('Sign in before verifying Health delivery.');return false;}
    try{
      const pickup=checkoutDeliveryZone?.value==='pickup'?selectedPickupStation():null;
      const {data,error}=await window.leogoAuth.client.rpc('customer_health_checkout_scope',{p_items:rxItems(),p_zone:checkoutDeliveryZone?.value,p_county:checkoutCounty?.value||null,p_sub_county:checkoutSubCounty?.value||null,p_pickup_station:pickup?.id||null});
      if(error||!data?.ok){if(statusNode)statusNode.textContent=error?.message||'Health delivery is not verified. Do not pay.';return false;}return true;
    }catch(error){if(statusNode)statusNode.textContent='Health delivery could not be verified. Do not pay. Retry or contact LEOGO.';return false;}
  };
  continueToPayment?.addEventListener('click', async () => {
    if(healthCartRequiresPrescription()&&!await refreshRxReview().catch(()=>false)){if(checkoutReadinessMessage)checkoutReadinessMessage.textContent='A current approved pharmacist review is required before payment. Do not pay yet.';return;}
    if (!testCart.length) {
      openCustomerShell('cart');
      return;
    }
    if(!await checkHealthDeliveryScope(checkoutReadinessMessage))return;
    if(testCart.every(item=>cartItemSource(item)==='seller')){
      if(!window.leogoAuth?.isAuthenticated?.()){
        window.leogoAuth?.requireLogin?.('Sign in to get your verified delivery quote and continue to payment. Your cart is saved on this browser.');
        return;
      }
      const quote=await refreshMarketplacePromotionQuote(true);
      if(!quote){
        if(checkoutReadinessMessage)checkoutReadinessMessage.textContent='Please wait for a verified checkout total before continuing to payment.';
        return;
      }
    }
    showCheckoutStep('payment');
    await Promise.all([
      loadMarketplacePaymentDestination(true),
      loadCheckoutRewardPoints(),
      checkCodOrderFirstCapability(),
      refreshWalletCheckoutReadiness()
    ]);
  });
  backToCheckoutDetails?.addEventListener('click', () => showCheckoutStep('details'));

  paymentMethodButtons?.forEach((button) => {
    button.addEventListener('click', () => {
      if (button.getAttribute('aria-disabled') === 'true') {
        paymentStepStatus.textContent = button.dataset.paymentUnavailableMessage || 'This payment method is not currently available.';
        return;
      }
      selectedCheckoutPayment = button.dataset.paymentMethod;
      paymentMethodButtons.forEach((item) => {
        item.classList.toggle('active', item === button);
        item.setAttribute('aria-pressed', String(item === button));
      });
      paymentStepStatus.textContent = '';
      syncSelectedPaymentPresentation();
    });
  });

  checkoutUsePoints?.addEventListener('change',()=>{
    updateCheckoutPointsTotals();
    syncSelectedPaymentPresentation();
  });

  copyCheckoutPaymentDestination?.addEventListener('click', async () => {
    const number = window.leogoPayments?.paymentNumber(marketplacePaymentDestination) || '';
    if (!number) return;
    try {
      await navigator.clipboard.writeText(number);
      copyCheckoutPaymentDestination.textContent = 'Copied';
      window.setTimeout(() => { copyCheckoutPaymentDestination.textContent = 'Copy'; }, 1400);
    } catch {
      if (paymentStepStatus) paymentStepStatus.textContent = `Payment number: ${number}. Press and hold the number to copy it.`;
    }
  });

  walletCheckoutPayButton?.addEventListener('click',()=>{
    if(!walletCheckoutReady || selectedCheckoutPayment!=='wallet' || walletCheckoutPayButton.disabled)return;
    makeCheckoutOrder?.click();
  });

  makeCheckoutOrder?.addEventListener('click', async () => {
    if(cartHasSource('health_medicine')&&!cartHasSource('seller')){
      if(makeCheckoutOrder.disabled)return;
      makeCheckoutOrder.disabled=true;
      try{
        if(!['till','paybill','cod'].includes(selectedCheckoutPayment))throw new Error('Choose the official payment method.');
        if(healthCartRequiresPrescription()&&!await refreshRxReview().catch(()=>false))throw new Error('A current pharmacist review is required before reservation.');
        const pickup=checkoutDeliveryZone?.value==='pickup'?selectedPickupStation():null;
        const items=rxItems().map((item,index)=>({...item,...(index===0&&rxCurrent()?{prescription_path:rxReview.prescription_path,prescription_review_id:rxReview.review_id}:{})}));
        const args={p_items:items,p_receiver_name:document.getElementById('checkoutReceiverName')?.value.trim(),p_contact_number:document.getElementById('checkoutContactNumber')?.value.trim(),p_delivery_zone:checkoutDeliveryZone?.value,p_county:checkoutCounty?.value||null,p_sub_county:checkoutSubCounty?.value||null,p_estate:document.getElementById('checkoutEstate')?.value.trim()||null,p_landmark:document.getElementById('checkoutLandmark')?.value.trim()||null,p_location_link:document.getElementById('checkoutLocationLink')?.value.trim()||null,p_pickup_station_id:pickup?.id||null,p_payment_method:selectedCheckoutPayment,p_payment_message:null};
        const fingerprint=JSON.stringify([rxOwner(),args]);
        if(fingerprint!==healthReservationFingerprint){
          const hash=await globalThis.crypto?.subtle?.digest('SHA-256',new TextEncoder().encode(fingerprint));
          const digest=hash?Array.from(new Uint8Array(hash),v=>v.toString(16).padStart(2,'0')).join(''):null;
          let stored=null;try{stored=JSON.parse(sessionStorage.getItem('leogo-health-reservation-v1')||'null');}catch(_error){}
          healthReservationKey=digest&&stored?.digest===digest?stored.key:globalThis.crypto?.randomUUID?.();healthReservationFingerprint=fingerprint;
          try{if(digest&&healthReservationKey)sessionStorage.setItem('leogo-health-reservation-v1',JSON.stringify({digest,key:healthReservationKey}));}catch(_error){}
        }
        if(!healthReservationKey)throw new Error('Secure reservation requires an updated browser.');
        args.p_items[0].reservation_key=healthReservationKey;
        const {data,error}=await window.leogoAuth.client.rpc('customer_create_health_medicine_order',args);
        if(error||!data?.order_id)throw error||new Error('Reservation not confirmed. Do not pay.');
        testCart=[];saveTestCart();rxReview=null;healthReservationKey=null;healthReservationFingerprint=null;try{sessionStorage.removeItem('leogo-health-reservation-v1');}catch(_error){}renderTestCart();
        await loadCustomerMarketplaceOrders();showCustomerOrderInActivity(data.order_id,{updates:true});
      }catch(e){if(paymentStepStatus)paymentStepStatus.textContent=e.message||'Reservation failed. Do not pay.';}
      finally{makeCheckoutOrder.disabled=false;}
      return;
    }
    if(!await checkHealthDeliveryScope(paymentStepStatus))return;
    if(healthCartRequiresPrescription()&&!await refreshRxReview().catch(()=>false)){if(paymentStepStatus)paymentStepStatus.textContent='Prescription review changed or expired. Do not pay. Contact Customer Care if you already paid.';return;}
    if(testCart.length&&testCart.every(item=>cartItemSource(item)==='seller')){
      const oldTotal=Number(promotionQuoteValue?.grand_total_kes);
      const quote=await refreshMarketplacePromotionQuote(true);
      if(!quote){if(paymentStepStatus)paymentStepStatus.textContent='Unable to verify your promotional total. Please retry.';return;}
      if(Number.isFinite(oldTotal)&&Math.abs(oldTotal-Number(quote.grand_total_kes))>0.01){
        if(paymentStepStatus)paymentStepStatus.textContent='Your checkout total changed. Review the new total before paying or placing the order.';
        return;
      }
    }
    paymentStepStatus.textContent = '';
    updateCheckoutPointsTotals();

    if (!testCart.length) {
      paymentStepStatus.textContent = 'Your cart is empty. Add a Seller product or an approved OTC/non-prescription Health item before making an order.';
      return;
    }
    if (!window.leogoAuth?.isAuthenticated?.()) {
      window.leogoAuth?.requireLogin?.('Please sign in before placing your order.');
      return;
    }

    const hasHealthCart=cartHasSource('health_medicine');
    const hasSellerCart=cartHasSource('seller');
    if(hasHealthCart&&hasSellerCart){
      paymentStepStatus.textContent='Health & Medicine items and ordinary Seller items must be checked out separately.';
      return;
    }
    const healthCheckout=hasHealthCart&&!hasSellerCart;
    const usePoints=Boolean(checkoutUsePoints?.checked);
    if(healthCheckout&&usePoints){
      paymentStepStatus.textContent='Shopping Voucher is not yet connected to Health & Medicine checkout. Untick the voucher and use Till, Paybill or Cash on Delivery.';
      return;
    }
    const previewDue=checkoutExternalAmountDueNumber();

    if (usePoints && checkoutGrandTotalNumber()<=checkoutRewardPointsBalance) {
      paymentStepStatus.textContent='Shopping Voucher can only be used when your checkout total is greater than your available voucher balance.';
      return;
    }
    if (!selectedCheckoutPayment) {
      paymentStepStatus.textContent = 'Select a payment method for the remaining amount.';
      return;
    }
    if (!['till','paybill','cod','wallet'].includes(selectedCheckoutPayment)) {
      paymentStepStatus.textContent = 'For the remaining amount, use Till, Paybill or Cash on Delivery.';
      return;
    }
    const walletPayment=selectedCheckoutPayment==='wallet';
    if(walletPayment && (!walletCheckoutReady || healthCheckout)){
      paymentStepStatus.textContent='Savings Wallet payments are not active for this checkout.';
      return;
    }
    const isCodOrderFirst = selectedCheckoutPayment==='cod' && codOrderFirstReady && !healthCheckout;
    if (!walletPayment && !isCodOrderFirst && !mpesaPaymentMessage.value.trim()) {
      paymentStepStatus.textContent = selectedCheckoutPayment === 'cod'
        ? 'Paste the M-Pesa confirmation for LEOGO service and delivery fees.'
        : 'Paste the complete M-Pesa payment confirmation message for the remaining amount.';
      mpesaPaymentMessage.focus();
      return;
    }
    if (!walletPayment && !isCodOrderFirst && !markPaymentPaid.checked) {
      paymentStepStatus.textContent = 'Tick the payment confirmation box before making the order.';
      markPaymentPaid.focus();
      return;
    }

    const unsupported = healthCheckout
      ? testCart.find(item => !item.healthProductId || !item.providerId)
      : testCart.find(item => !item.productId || !item.sellerId);
    if (unsupported) {
      paymentStepStatus.textContent = healthCheckout
        ? 'Your Health cart contains an old or unavailable item. Remove it and add the approved Health product again.'
        : 'Your cart contains an old preview item. Remove it and add the current Seller product again.';
      return;
    }

    const prescriptionRequired=healthCheckout&&healthCartRequiresPrescription();
    if(prescriptionRequired&&!rxCurrent()){paymentStepStatus.textContent='Current pharmacist approval is required. Do not pay.';return;}

    const button = makeCheckoutOrder;
    const original = button.textContent;
    if(walletPayment && walletCheckoutPayButton)walletCheckoutPayButton.disabled=true;
    button.disabled = true;
    button.textContent = healthCheckout?'Creating Health Order…':'Creating Order…';
    paymentStepStatus.textContent = healthCheckout
      ? 'Creating your Health & Medicine order and sending it to the Health Partner…'
      : usePoints
        ? 'Applying your Shopping Voucher and creating the order…'
        : 'Creating your order and sending it to the Seller…';

    const uploadedPrescriptionPath=prescriptionRequired?rxReview.prescription_path:'';
    const approvedRxReviewId=prescriptionRequired?rxReview.review_id:null;
    try {
      const pickupStation = checkoutDeliveryZone?.value === 'pickup' ? selectedPickupStation() : null;

      const commonOrderArgs={
        p_receiver_name: document.getElementById('checkoutReceiverName')?.value.trim(),
        p_contact_number: document.getElementById('checkoutContactNumber')?.value.trim(),
        p_delivery_zone: checkoutDeliveryZone?.value,
        p_county: checkoutCounty?.value || null,
        p_sub_county: checkoutSubCounty?.value || null,
        p_estate: document.getElementById('checkoutEstate')?.value.trim() || null,
        p_landmark: document.getElementById('checkoutLandmark')?.value.trim() || null,
        p_location_link: document.getElementById('checkoutLocationLink')?.value.trim() || null,
        p_pickup_station_id: pickupStation?.id || null,
        p_payment_method: selectedCheckoutPayment,
        p_payment_message: isCodOrderFirst ? '' : mpesaPaymentMessage.value.trim()
      };
      if(walletPayment && !walletCheckoutRequestId){
        walletCheckoutRequestId=globalThis.crypto?.randomUUID?.()||null;
        if(!walletCheckoutRequestId)throw new Error('Secure checkout request identifier unavailable. Try an updated browser.');
      }
      const marketplaceArgs=(!healthCheckout&&!walletPayment)?{
        ...commonOrderArgs,
        p_items:testCart.map(item=>({product_id:item.productId,variant_id:item.variantId||null,quantity:item.quantity})),
        p_use_reward_points:usePoints
      }:null;
      if(marketplaceArgs)marketplaceArgs.p_client_request_id=await getMarketplaceCheckoutRequest(marketplaceArgs);
      const orderRequest=walletPayment
        ? await window.leogoAuth.client.rpc('customer_create_marketplace_wallet_order',{
            p_items:testCart.map(item=>({product_id:item.productId,variant_id:item.variantId||null,quantity:item.quantity})),
            p_receiver_name:commonOrderArgs.p_receiver_name,
            p_contact_number:commonOrderArgs.p_contact_number,
            p_delivery_zone:commonOrderArgs.p_delivery_zone,
            p_county:commonOrderArgs.p_county,
            p_sub_county:commonOrderArgs.p_sub_county,
            p_estate:commonOrderArgs.p_estate,
            p_landmark:commonOrderArgs.p_landmark,
            p_location_link:commonOrderArgs.p_location_link,
            p_pickup_station_id:commonOrderArgs.p_pickup_station_id,
            p_client_request_id:walletCheckoutRequestId,
            p_use_reward_points:usePoints
          })
        : healthCheckout
        ? await window.leogoAuth.client.rpc('customer_create_health_medicine_order',{
            ...commonOrderArgs,
            p_items:testCart.map((item,index)=>({
              product_id:item.healthProductId,
              quantity:item.quantity,
              ...(index===0&&uploadedPrescriptionPath?{prescription_path:uploadedPrescriptionPath,prescription_review_id:approvedRxReviewId}:{})
            }))
          })
        : await window.leogoAuth.client.rpc('customer_create_marketplace_order_v3',marketplaceArgs);
      const {data,error}=orderRequest;
      if (error) throw error;

      if(walletPayment && data?.ok!==true)throw new Error('Wallet payment confirmation was not received. Please retry with the same cart.');
      if(marketplaceArgs&&!data?.order_id)throw new Error('Order confirmation was not received. Retry with the same cart and payment details.');
      previewOrderReference = data?.order_reference || (walletPayment?String(data?.order_id||''):'');
      createdOrderReference.textContent = previewOrderReference;

      const actualPoints=Number(data?.reward_points_redeemed_kes||0);
      const actualDue=walletPayment?Number(data?.amount_paid_kes||0):Number(data?.external_amount_due_kes??data?.grand_total_kes??0);
      const feeAdvance=isCodOrderFirst?Math.min(actualDue,Math.max(0,Number(data?.delivery_fee_kes||0))+Math.max(0,Number(data?.service_fee_kes||0))):0;
      const handoverDue=Math.max(0,Math.round((actualDue-feeAdvance)*100)/100);
      selectedPaymentStatus.textContent = walletPayment
        ? 'Savings Wallet payment confirmed — '+deliveryMoney(actualDue)
        : selectedCheckoutPayment === 'cod'
        ? (isCodOrderFirst?'COD created · '+deliveryMoney(feeAdvance)+' service + delivery fees to verify before dispatch · '+deliveryMoney(handoverDue)+' at handover':'COD — '+deliveryMoney(actualDue)+' remaining')
        : 'Payment submitted — '+deliveryMoney(actualDue)+' awaiting Admin verification';
      paymentStepStatus.textContent = walletPayment
        ? 'Wallet payment confirmed. LEOGO will settle the Seller following verified delivery and reconciliation.'
        : isCodOrderFirst
        ? 'Order created. Pay '+deliveryMoney(feeAdvance)+' service and delivery fees for LEOGO Admin to verify before rider assignment. Remaining COD on handover: '+deliveryMoney(handoverDue)+'.'
        : actualPoints>0
          ? 'Order created successfully. '+deliveryMoney(actualPoints)+' from your Shopping Voucher was applied; '+deliveryMoney(actualDue)+' remains on '+(selectedCheckoutPayment==='cod'?'Cash on Delivery':'your selected payment method')+'.'
        : healthCheckout
          ? 'Health & Medicine order created successfully and sent to the Health Partner.'
          : 'Order created successfully and sent to the Seller.';

      orderCreatedPanel.hidden = false;
      if(codFeeCreatedOrderForm){
        const requiresCodFee=isCodOrderFirst && (Number(data?.delivery_fee_kes||0)+Number(data?.service_fee_kes||0))>0;
        codFeeCreatedOrderForm.hidden=!requiresCodFee;
        codFeeCreatedOrderForm.dataset.codOrderId=requiresCodFee ? String(data.order_id||'') : '';
        if(requiresCodFee){
          const feeNode=document.getElementById('codFeeCreatedAmount');
          if(feeNode)feeNode.textContent='Pay '+deliveryMoney(feeAdvance)+' service and delivery fees before your rider can be assigned. Remaining '+deliveryMoney(handoverDue)+' is collected at handover.';
          const destinationNode=document.getElementById('codFeeCreatedDestination');
          const orderDestination=data?.payment_destination||marketplacePaymentDestination;
          const destinationNumber=window.leogoPayments?.paymentNumber(orderDestination)||'';
          if(destinationNode)destinationNode.textContent=destinationNumber
            ? 'LEOGO '+(window.leogoPayments?.typeLabel(orderDestination)||'payment account')+': '+destinationNumber+' — use the Admin-assigned details only.'
            : 'Ask LEOGO Customer Care for the current order-payment Till or Paybill before paying.';
        }
      }
      if(walletPayment)walletCheckoutRequestId=null;
      if(marketplaceArgs)clearMarketplaceCheckoutRequest();
      testCart = [];
      saveTestCart();
      if(healthPrescriptionFile)healthPrescriptionFile.value='';
      if(healthPrescriptionFileName)healthPrescriptionFileName.textContent='PDF, JPG, PNG or WEBP · maximum 8 MB';
      syncHealthPrescriptionPanel();
      if(checkoutUsePoints)checkoutUsePoints.checked=false;
      renderTestCart();
      await Promise.all([
        loadCustomerMarketplaceOrders(),
        loadCheckoutRewardPoints()
      ]);
      if(healthCheckout)window.dispatchEvent(new CustomEvent('leogo:healthordersrefresh'));
      window.dispatchEvent(new CustomEvent('leogo:walletrefresh'));
      orderCreatedPanel.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
    } catch (error) {
      paymentStepStatus.textContent = error?.message || 'Order could not be created. Please try again.';
      await loadCheckoutRewardPoints().catch(()=>{});
    } finally {
      button.disabled = false;
      button.textContent = original;
      if(walletPayment && walletCheckoutPayButton)walletCheckoutPayButton.disabled=!walletCheckoutReady;
    }
  });

  // Both the immediate order confirmation and My Activity submit through the same
  // customer-owned RPC. A reference never marks the fee verified by itself.
  document.addEventListener('submit',async(event)=>{
    const form=event.target?.closest?.('form[data-marketplace-payment-correction]');
    if(!form)return;
    event.preventDefault();
    const feedback=form.querySelector('[data-payment-correction-feedback]');
    const button=form.querySelector('button[type="submit"]');
    const reference=form.elements.payment_reference.value.trim();
    if(!reference||button.disabled)return;
    button.disabled=true;feedback.textContent='Submitting corrected reference…';
    try{
      const {error}=await window.leogoAuth.client.rpc('customer_resubmit_marketplace_payment',{p_order_id:form.dataset.orderId,p_payment_message:reference});
      if(error)throw error;
      feedback.textContent='Corrected reference submitted. Awaiting verification.';
      await loadCustomerMarketplaceOrders();
    }catch(error){feedback.textContent=error?.message||'Correction could not be submitted. Try again.';}
    finally{button.disabled=false;}
  });
  document.addEventListener('submit',async (event)=>{
    const form=event.target?.closest?.('form[data-cod-fee-form]');
    if(!form)return;
    event.preventDefault();
    const orderId=form.dataset.codOrderId;
    const reference=form.querySelector('[name="cod_fee_reference"]')?.value.trim()||'';
    const status=form.querySelector('[data-cod-fee-feedback]');
    const button=form.querySelector('[type="submit"]');
    if(!orderId || reference.length<8){
      if(status)status.textContent='Enter a valid payment reference for this COD order.';
      return;
    }
    if(button)button.disabled=true;
    if(status)status.textContent='Sending delivery fee reference to LEOGO Admin…';
    try{
      const {error}=await window.leogoAuth.client.rpc('customer_submit_cod_delivery_fee_reference',{
        p_order_id:orderId,p_payment_reference:reference
      });
      if(error)throw error;
      if(status)status.textContent='Reference submitted. Wait for LEOGO Admin verification before dispatch.';
      form.querySelector('textarea')?.setAttribute('readonly','readonly');
      await loadCustomerMarketplaceOrders();
    }catch(error){
      if(status)status.textContent=error?.message||'Delivery fee proof could not be submitted. Try again.';
    }finally{if(button)button.disabled=false;}
  });

  const receiptEscape = (value) => String(value ?? '').replace(/[&<>"']/g, (character) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#039;'
  })[character]);

  const getReceiptLogoDataUrl = async () => {
    try {
      const logoUrl = new URL('assets/images/leogo-official-logo.jpg', window.location.href).href;
      const response = await fetch(logoUrl);
      if (!response.ok) throw new Error('Logo unavailable');
      const blob = await response.blob();
      return await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(reader.result);
        reader.onerror = reject;
        reader.readAsDataURL(blob);
      });
    } catch {
      return '';
    }
  };

  const buildBrandedReceiptHtml = async () => {
    const logoDataUrl = await getReceiptLogoDataUrl();
    const care = await window.leogoPublicContact?.forPrint() || {};
    const careLine = [care.phone && "Call: "+care.phone, care.whatsapp && "WhatsApp: "+care.whatsapp].filter(Boolean).join(" · ");
    const careEmails = [...new Set([care.generalEmail,care.email].filter(Boolean))].join(" · ");
    const receiver = document.getElementById('checkoutReceiverName')?.value || 'Customer';
    const contact = document.getElementById('checkoutContactNumber')?.value || 'Not provided';
    const locationLink = document.getElementById('checkoutLocationLink')?.value || '';
    const pickupStation = checkoutDeliveryZone?.value === 'pickup' ? selectedPickupStation() : null;
    const writtenDeliveryAddress = [
      checkoutCounty?.value,
      checkoutSubCounty?.value,
      document.getElementById('checkoutEstate')?.value,
      document.getElementById('checkoutLandmark')?.value
    ].filter(Boolean).join(', ') || 'Not provided';
    const deliveryAddress = pickupStation ? pickupStationAddress(pickupStation) : writtenDeliveryAddress;
    const subtotal = testCartSubtotal();
    const serviceRate = checkoutServiceRateFor(subtotal);
    const serviceFee = Math.round(subtotal * serviceRate);
    const pickupRate = Number(pickupStation?.service_fee_percent || 0);
    const pickupFee = Math.round(subtotal * (pickupRate / 100));
    const deliveryFee = checkoutDeliveryFeeValue?.textContent || 'Not selected';
    const itemsRows = testCart.map((item) => `
      <tr>
        <td><strong>${receiptEscape(item.name)}</strong></td>
        <td class="number">${item.quantity}</td>
        <td class="number">${receiptEscape(money(item.price))}</td>
        <td class="number"><strong>${receiptEscape(money(item.price * item.quantity))}</strong></td>
      </tr>`).join('');
    const logoMarkup = logoDataUrl
      ? '<img src="' + logoDataUrl + '" alt="LEOGO logo">'
      : '<div class="logo-fallback">LEO<span>GO</span></div>';
    const mapMarkup = !pickupStation && locationLink
      ? '<a class="map-link" href="' + receiptEscape(locationLink) + '">Open pinned delivery location</a>'
      : pickupStation
        ? '<span class="muted">Customer collection at the selected LEOGO pickup station</span>'
        : '<span class="muted">No location link supplied</span>';
    const pickupFeeMarkup = pickupStation
      ? '<div><span>Pickup station fee (' + receiptEscape(pickupRate.toLocaleString()) + '%)</span><strong>' + receiptEscape(money(pickupFee)) + '</strong></div>'
      : '';

    return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${receiptEscape(previewOrderReference)} — LEOGO Receipt</title>
<style>
*{box-sizing:border-box}body{margin:0;padding:28px;background:#edf2f8;color:#07152f;font-family:Arial,Helvetica,sans-serif}.receipt{max-width:820px;margin:auto;background:#fff;border-radius:20px;overflow:hidden;box-shadow:0 18px 55px rgba(7,21,47,.14)}.top{display:flex;justify-content:space-between;gap:24px;align-items:center;padding:26px 30px;background:#071b3d;color:#fff}.brand{display:flex;gap:14px;align-items:center}.brand img{width:74px;height:74px;object-fit:cover;border-radius:14px;background:#fff}.logo-fallback{font-size:28px;font-weight:900}.logo-fallback span{color:#ff7200}.brand h1{margin:0;font-size:24px}.brand p{margin:5px 0 0;color:#c8d5e7;font-size:13px}.receipt-title{text-align:right}.receipt-title span{color:#ff963c;font-size:11px;font-weight:800;letter-spacing:.13em}.receipt-title h2{margin:5px 0 0;font-size:20px}.content{padding:28px 30px}.preview{margin-bottom:20px;padding:10px 13px;border:1px solid #ffd5b3;border-radius:10px;background:#fff7ef;color:#8a480e;font-size:12px}.meta{display:grid;grid-template-columns:1fr 1fr;gap:18px;margin-bottom:24px}.box{padding:15px;border:1px solid #e1e7f0;border-radius:12px}.box h3{margin:0 0 10px;color:#ff7200;font-size:11px;text-transform:uppercase;letter-spacing:.08em}.box p{margin:5px 0;font-size:13px;line-height:1.45}.muted{color:#758096}.map-link{color:#e35f00;font-weight:700;text-decoration:none}table{width:100%;border-collapse:collapse;margin:8px 0 22px}th{padding:11px 9px;background:#f1f5fa;color:#5a687d;text-align:left;font-size:11px;text-transform:uppercase}td{padding:13px 9px;border-bottom:1px solid #e7ebf1;font-size:13px}.number{text-align:right}.totals{width:min(100%,370px);margin-left:auto}.totals div{display:flex;justify-content:space-between;gap:20px;padding:8px 0;color:#536075;font-size:13px}.totals .grand{margin-top:5px;padding:13px 0;border-top:2px solid #071b3d;color:#07152f;font-size:18px;font-weight:900}.payment{display:grid;grid-template-columns:1fr 1fr;gap:12px;margin-top:24px;padding:16px;border-radius:13px;background:#f2f6fb}.payment div{font-size:12px}.payment strong{display:block;margin-top:4px;font-size:14px}.footer{padding:20px 30px;background:#071b3d;color:#d6e1ef;text-align:center;font-size:11px;line-height:1.65}.footer strong{color:#fff}.print{display:block;margin:22px auto 0;border:0;border-radius:10px;padding:11px 18px;background:#ff7200;color:#fff;font-weight:800;cursor:pointer}@media(max-width:620px){body{padding:0}.receipt{border-radius:0}.top,.meta,.payment{grid-template-columns:1fr;display:grid}.receipt-title{text-align:left}.content{padding:20px}.top{padding:22px}.number{white-space:nowrap}}@media print{body{padding:0;background:#fff}.receipt{box-shadow:none}.print,.preview{display:none}}
</style>
</head>
<body>
<main class="receipt">
  <header class="top">
    <div class="brand">${logoMarkup}<div><h1>LEOGO DIGITAL MARKET</h1><p>Everything You Need. Delivered.</p></div></div>
    <div class="receipt-title"><span>ORDER RECEIPT</span><h2>${receiptEscape(previewOrderReference)}</h2></div>
  </header>
  <section class="content">
    <div class="preview">Phase 1(A) test receipt — permanent verified receipts will be generated after the Supabase order system is connected.</div>
    <div class="meta">
      <div class="box"><h3>Customer</h3><p><strong>${receiptEscape(receiver)}</strong></p><p>${receiptEscape(contact)}</p><p class="muted">${receiptEscape(new Date().toLocaleString('en-KE'))}</p></div>
      <div class="box"><h3>${pickupStation ? 'Pickup Station' : 'Delivery Address'}</h3><p>${pickupStation ? '<strong>' + receiptEscape(pickupStation.station_name) + '</strong><br>' : ''}${receiptEscape(deliveryAddress)}</p><p>${mapMarkup}</p></div>
    </div>
    <table>
      <thead><tr><th>Item</th><th class="number">Qty</th><th class="number">Unit price</th><th class="number">Total</th></tr></thead>
      <tbody>${itemsRows}</tbody>
    </table>
    <div class="totals">
      <div><span>Items subtotal</span><strong>${receiptEscape(money(subtotal))}</strong></div>
      <div><span>Service fee (${serviceRate * 100}%)</span><strong>${receiptEscape(money(serviceFee))}</strong></div>
      ${pickupFeeMarkup}
      <div><span>Delivery fee</span><strong>${receiptEscape(deliveryFee)}</strong></div>
      <div class="grand"><span>Grand total</span><strong>${receiptEscape(checkoutTotalText())}</strong></div>
    </div>
    <div class="payment">
      <div>Payment method<strong>${receiptEscape(selectedPaymentLabel?.textContent || 'Not selected')}</strong></div>
      <div>Payment status<strong>${receiptEscape(selectedPaymentStatus?.textContent || 'Waiting')}</strong></div>
    </div>
    <button class="print" onclick="window.print()">Print / Save as PDF</button>
  </section>
  <footer class="footer"><strong>LEOGO Customer Care</strong><br>${receiptEscape(careLine || "Contact details at leogo.co.ke")}<br>${receiptEscape(careEmails || "leogo.co.ke")}</footer>
</main>
</body>
</html>`;
  };

  downloadOrderReceipt?.addEventListener('click', async () => {
    if (!previewOrderReference) return;
    downloadOrderReceipt.disabled = true;
    downloadOrderReceipt.textContent = 'Preparing receipt…';
    const receiptHtml = await buildBrandedReceiptHtml();
    const blob = new Blob([receiptHtml], { type: 'text/html;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = previewOrderReference + '-LEOGO-receipt.html';
    link.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    downloadOrderReceipt.disabled = false;
    downloadOrderReceipt.textContent = '⬇ Download Receipt';
  });
  sendOrderWhatsApp?.addEventListener('click', () => {
    if (!previewOrderReference) return;
    const receiver = document.getElementById('checkoutReceiverName')?.value.trim() || 'Not provided';
    const contact = document.getElementById('checkoutContactNumber')?.value.trim() || 'Not provided';
    const county = checkoutCounty?.value || 'Not provided';
    const subCounty = checkoutSubCounty?.value || 'Not provided';
    const estate = document.getElementById('checkoutEstate')?.value.trim() || 'Not provided';
    const landmark = document.getElementById('checkoutLandmark')?.value.trim() || 'Not provided';
    const locationLink = document.getElementById('checkoutLocationLink')?.value.trim() || 'Not provided';
    const pickupStation = checkoutDeliveryZone?.value === 'pickup' ? selectedPickupStation() : null;
    const itemLines = testCart.map((item, index) =>
      (index + 1) + '. ' + item.name + ' × ' + item.quantity + ' — ' + money(item.price * item.quantity)
    );
    const message = [
      '🛍️ *LEOGO DIGITAL MARKET*',
      '*NEW CUSTOMER ORDER*',
      '',
      '🧾 *ORDER DETAILS*',
      'Order No: ' + previewOrderReference,
      'Date: ' + new Date().toLocaleString('en-KE'),
      '',
      '👤 *CUSTOMER*',
      'Name: ' + receiver,
      'Phone: ' + contact,
      '',
      '📦 *ITEMS*',
      ...itemLines,
      '',
      '💰 *ORDER SUMMARY*',
      'Items subtotal: ' + (document.getElementById('checkoutSubtotalValue')?.textContent || 'KSh 0'),
      'Service fee: ' + (checkoutServiceFeeValue?.textContent || 'KSh 0'),
      ...(pickupStation ? ['Pickup station fee ' + (checkoutPickupFeeRate?.textContent || '') + ': ' + (checkoutPickupFeeValue?.textContent || 'KSh 0')] : []),
      'Delivery fee: ' + (checkoutDeliveryFeeValue?.textContent || 'Not selected'),
      '*Grand total: ' + checkoutTotalText() + '*',
      '',
      '💳 *PAYMENT*',
      'Method: ' + selectedPaymentLabel.textContent,
      'Status: ' + selectedPaymentStatus.textContent,
      '',
      pickupStation ? '📍 *PICKUP STATION*' : '📍 *DELIVERY LOCATION*',
      ...(pickupStation ? [
        'Station: ' + pickupStation.station_name,
        'Address: ' + pickupStationAddress(pickupStation)
      ] : [
        'County: ' + county,
        'Sub-County: ' + subCounty,
        'Estate / Area: ' + estate,
        'Nearest landmark: ' + landmark,
        'Map link: ' + locationLink
      ]),
      '',
      'Please review and confirm this order.',
      '_LEOGO — Everything You Need. Delivered._'
    ].join('\n');
    if(window.leogoWhatsApp)window.leogoWhatsApp.open(message);
    else window.alert('WhatsApp contact settings are still loading. Please try again.');
  });

  const headerCartCount = document.getElementById('headerCartCount');
  const cartShellCount = document.getElementById('cartShellCount');
  const cartShellItems = document.getElementById('cartShellItems');
  const testCartFeedback = document.getElementById('testCartFeedback');

  const money = (value) => 'KSh ' + Number(value || 0).toLocaleString();
  const testCartCount = () => testCart.reduce((total, item) => total + item.quantity, 0);
  const testCartSubtotal = () => testCart.reduce((total, item) => total + (item.price * item.quantity), 0);
  const saveTestCart = () => localStorage.setItem(testCartStorageKey, JSON.stringify(testCart));

  const renderTestCart = () => {
    const count = testCartCount();
    const subtotal = testCartSubtotal();
    if (headerCartCount) headerCartCount.textContent = count;
    if (cartShellCount) cartShellCount.textContent = count + (count === 1 ? ' item' : ' items');
    if (checkoutShell){checkoutShell.dataset.checkoutOriginalSubtotal=String(subtotal);checkoutShell.dataset.checkoutSubtotal=String(subtotal);}
    const healthOnlyCart=testCart.length>0&&testCart.every((item)=>cartItemSource(item)==='health_medicine');
    syncHealthPrescriptionPanel();
    if(checkoutUsePoints){
      checkoutUsePoints.disabled=healthOnlyCart;
      if(healthOnlyCart)checkoutUsePoints.checked=false;
    }
    const pointsPanel=document.getElementById('checkoutPointsPanel');
    if(pointsPanel)pointsPanel.classList.toggle('health-points-unavailable',healthOnlyCart);
    const subtotalValue = document.getElementById('checkoutSubtotalValue');
    if (subtotalValue) subtotalValue.textContent = money(subtotal);

    if (cartShellItems) {
      if (!testCart.length) {
        cartShellItems.innerHTML = '<div class="customer-empty-state compact"><span>🛒</span><h4>Your cart is empty</h4><p>Add an approved Seller product or cart-eligible Health & Medicine item.</p><button type="button" data-close-customer-shell>Browse Products</button></div>';
        cartShellItems.querySelector('[data-close-customer-shell]')?.addEventListener('click', closeCustomerShell);
      } else {
        cartShellItems.innerHTML = testCart.map((item) => `
          <article class="test-cart-item" data-cart-item="${item.id}">
            <span class="test-cart-item-icon">${item.icon}</span>
            <div class="test-cart-item-info"><strong>${item.name}</strong><small>${money(item.price)} each · ${money(item.price * item.quantity)}${item.requiresPrescription?' · Doctor prescription required':''}</small></div>
            <div class="test-cart-item-controls">
              <button type="button" data-cart-action="decrease" aria-label="Reduce ${item.name}">−</button>
              <b>${item.quantity}</b>
              <button type="button" data-cart-action="increase" aria-label="Add another ${item.name}">＋</button>
              <button type="button" data-cart-action="remove" aria-label="Remove ${item.name}">×</button>
            </div>
          </article>`).join('') + '<p class="test-cart-summary-note">Your cart is saved on this browser.</p>';
      }
    }
    updateCheckoutFees();
    updateCashOnDeliveryAvailability();
    updateCheckoutReadiness();
    if (paymentOrderTotal) paymentOrderTotal.textContent = checkoutTotalText();
  };

  window.leogoAddHealthOtcToCart=(product)=>{
    if(!product||!product.id)return {ok:false,message:'Health product is unavailable.'};
    if(product.order_mode!=='cart'||product.cart_eligible===false){
      return {ok:false,message:'This Health & Medicine item is not available for cart checkout.'};
    }
    const stock=Number(product.quantity_available||0);
    if(product.availability_status!=='available'||stock<=0){
      return {ok:false,message:'This Health & Medicine item is currently out of stock.'};
    }
    if(cartHasSource('seller')){
      return {ok:false,message:'Health & Medicine items and ordinary Seller items use separate checkout. Complete or clear the Seller cart first.'};
    }
    const otherProvider=testCart.find((item)=>cartItemSource(item)==='health_medicine'&&String(item.providerId)!==String(product.provider_id));
    if(otherProvider){
      return {ok:false,message:'For Health & Medicine safety, checkout one Health Partner at a time. Complete or clear the current Health cart first.'};
    }
    const cartId='health:'+String(product.id);
    const existing=testCart.find((item)=>item.id===cartId);
    if(existing){
      if(Number(existing.quantity||0)>=stock)return {ok:false,message:'Maximum available stock is already in your cart.'};
      existing.quantity+=1;
      existing.stock=stock;
    }else{
      testCart.push({
        id:cartId,
        sourceType:'health_medicine',
        healthProductId:product.id,
        providerId:product.provider_id,
        providerName:product.provider_name||'Health & Medicine Partner',
        name:product.product_name,
        productName:product.product_name,
        price:Number(product.price_kes||0),
        stock,
        icon:'⚕️',
        quantity:1,
        medicineClassification:product.medicine_classification||'non_medicine',
        requiresPrescription:Boolean(product.requires_prescription)
      });
    }
    saveTestCart();
    renderTestCart();
    const feedback=document.getElementById('testCartFeedback');
    if(feedback)feedback.textContent=product.product_name+' added to Health & Medicine cart.';
    return {ok:true,message:product.product_name+' added to cart.'};
  };

  const sellerMarketplaceList = document.getElementById('sellerMarketplaceList');
  const exploreCategoryGrid = document.getElementById('exploreCategoryGrid');
  const liveProductGrid = document.getElementById('liveProductGrid');
  const liveCatalogueTitle = document.getElementById('liveCatalogueTitle');
  const liveCatalogueSubtitle = document.getElementById('liveCatalogueSubtitle');
  const liveCatalogueStatus = document.getElementById('liveCatalogueStatus');
  const showAllLiveProducts = document.getElementById('showAllLiveProducts');
  const marketplaceCategoryShortcuts = document.getElementById('marketplaceCategoryShortcuts');
  const viewAllProductCategories = document.getElementById('viewAllProductCategories');
  const personalSalesSeeMore = document.getElementById('personalSalesSeeMore');
  const customerFlashSaleGrid = document.getElementById('customerFlashSaleGrid');
  const popularNearYouSellerGrid = document.getElementById('popularNearYouSellerGrid');
  const featuredLocalSellerRow = document.getElementById('featuredLocalSellerRow');
  const popularNearYouViewAll = document.getElementById('popularNearYouViewAll');
  const featuredLocalSellersViewAll = document.getElementById('featuredLocalSellersViewAll');
  const quickDeliveryShopNow = document.getElementById('quickDeliveryShopNow');
  const quickDeliveryViewMarket = document.getElementById('quickDeliveryViewMarket');

  let marketplaceProducts = [];
  let barProducts = [];
  let selectedBarDrink = 'all';
  let healthMarketplaceProducts = [];
  let marketplaceCategories = [];
  let personalSaleListings = [];
  let customerFlashSales = [];
  let nearbySellerRows = [];
  let selectedMarketplaceCategory = 'all';
  let selectedMarketplaceSellerId = '';
  let selectedMarketplaceSellerName = '';
  const MARKETPLACE_BATCH_SIZE = 12;
  let marketplaceVisibleCount = MARKETPLACE_BATCH_SIZE;
  const resetMarketplaceVisibleCount = () => { marketplaceVisibleCount = MARKETPLACE_BATCH_SIZE; };

  const barDrinkLabels={beer:'Beer',wine:'Wine',spirits:'Spirits',cider:'Cider & Ready-to-Drink',all:'All Bar Drinks'};
  const matchesBarDrink=(product,type)=>{
    if(type==='all')return true;
    const sub=String(product.subcategory_name||'').toLowerCase();
    return ({
      beer:/beer|lager|stout|ale/,
      wine:/wine/,
      spirits:/spirit|gin|vodka|whisk|rum|brandy|liqueur/,
      cider:/cider|ready.to.drink|cocktail|mixed.drink/
    }[type]||/^$/).test(sub);
  };
  // Keep the approved BAR catalogue in memory for this signed-in session.
  // A shared promise prevents rapid card taps from generating duplicate RPC calls.
  const BAR_CATALOGUE_CACHE_MS=120000;
  let barCatalogLoadedAt=0;
  let barCatalogRequest=null;
  let barCatalogGeneration=0;
  const invalidateBarCatalogue=()=>{
    barCatalogGeneration++;
    barCatalogLoadedAt=0;
    barCatalogRequest=null;
    barProducts=[];
  };
  const loadBarProducts=async()=>{
    const client=window.leogoAuth?.client;
    if(!client||!window.leogoAuth?.isAuthenticated?.()||sessionStorage.getItem(barConsentKey)!=='accepted')return false;
    if(barCatalogLoadedAt&&Date.now()-barCatalogLoadedAt<BAR_CATALOGUE_CACHE_MS)return true;
    if(barCatalogRequest)return barCatalogRequest;
    const generation=barCatalogGeneration;
    const request=(async()=>{
      const note=barSection?.querySelector('.bar-menu-note');
      if(note)note.textContent='Loading approved LEOGO BAR products…';
      try{
        const {data,error}=await client.rpc('customer_leogo_bar_catalogue');
        if(generation!==barCatalogGeneration||!window.leogoAuth?.isAuthenticated?.())return false;
        if(error)throw error;
        barProducts=Array.isArray(data)?data:[];
        marketplaceProducts=marketplaceProducts.filter(p=>p.category_code!=='alcoholic_leogo_bar').concat(barProducts);
        barCatalogLoadedAt=Date.now();
        if(note)note.textContent=barProducts.length
          ? barProducts.length+' approved LEOGO BAR product'+(barProducts.length===1?'':'s')+' available. Select a card to view them.'
          : 'No approved LEOGO BAR products are currently available.';
        window.setTimeout(openSharedProductIfReady,0);
        return true;
      }catch(error){
        if(generation===barCatalogGeneration&&note)note.textContent='Bar products could not load: '+(error?.message||'Please try again.');
        return false;
      }finally{
        if(generation===barCatalogGeneration)barCatalogRequest=null;
      }
    })();
    barCatalogRequest=request;
    return request;
  };

  const categoryIcon = (code) => ({
    food_drinks: '🍔',
    groceries: '🛒',
    health_medicine: '⚕️',
    pharmacy: '💊',
    dry_goods: '📦',
    bookshop: '📚',
    hardware: '🧰',
    marketplace: '🛍️',
    second_hand_market: '♻️',
    garments_clothes_footwear: '👕',
    jewelry: '💍',
    alcoholic_leogo_bar: '🍺',
    vehicles: '🚗',
    other: '🧩'
  }[code] || '🛍️');

  const categoryDisplayName = (name = '') => String(name)
    .toLowerCase()
    .replace(/\b\w/g, (letter) => letter.toUpperCase())
    .replace('Footwares', 'Footwears')
    .replace('Market Place', 'Market Place');

  let publicProductImageDerivatives=new Map();
  const sellerPublicImagePath=(path,mode='detail')=>{
    if(!path)return '';
    const derived=publicProductImageDerivatives.get(String(path));
    return (mode==='thumbnail'?derived?.thumbnail_path:derived?.optimized_path)||String(path);
  };
  const sellerProductMediaUrl = (path) => {
    const client = window.leogoAuth?.client;
    if (!client || !path) return '';
    return client.storage.from('seller-product-media').getPublicUrl(String(path)).data?.publicUrl || '';
  };

  const personalSaleMediaUrl = (path) => {
    const client = window.leogoAuth?.client;
    if (!client || !path) return '';
    return client.storage.from('customer-sale-media').getPublicUrl(String(path)).data?.publicUrl || '';
  };

  const healthMarketplaceMediaUrl = (path) => {
    const client = window.leogoAuth?.client;
    if (!client || !path) return '';
    return client.storage.from('health-medicine-public-media').getPublicUrl(String(path)).data?.publicUrl || '';
  };

  const sellerFlashActive=(product)=>{
    if(!product||product.fulfilment_type==='group_order')return false;
    const now=Date.now();
    const start=new Date(product.flash_sale_starts_at||0).getTime();
    const end=new Date(product.flash_sale_ends_at||0).getTime();
    return product.flash_sale_requested===true
      && product.flash_sale_status==='approved'
      && Number(product.flash_sale_price_kes||0)>0
      && Number(product.flash_sale_quantity||0)>0
      && Number.isFinite(start)&&Number.isFinite(end)&&start<=now&&end>now;
  };
  const sellerEffectivePrice=(product,normalPrice)=>{
    const normal=Number(normalPrice??product?.price_kes??0);
    return sellerFlashActive(product)?Math.min(normal,Number(product.flash_sale_price_kes||normal)):normal;
  };
  const sellerEffectiveStock=(product,normalStock)=>{
    const stock=Math.max(0,Number(normalStock||0));
    return sellerFlashActive(product)?Math.min(stock,Math.max(0,Number(product.flash_sale_quantity||0))):stock;
  };
  const flashSaleMediaUrl=(item)=>{
    const client=window.leogoAuth?.client;
    if(!client||!item?.image_path||!item?.media_bucket)return '';
    return client.storage.from(String(item.media_bucket)).getPublicUrl(String(item.image_path)).data?.publicUrl||'';
  };
  const flashSaleActionHtml=(item)=>{
    if(item.partner_type==='seller')return '<button type="button" data-flash-product="'+receiptEscape(item.item_id)+'">Shop Deal</button>';
    if(item.partner_type==='service_provider')return '<button type="button" data-request-service="'+receiptEscape(item.item_id)+'" data-request-type="direct">Request Service</button>';
    return '<button type="button" data-flash-cyber-service="'+receiptEscape(item.item_id)+'">View Cyber Deal</button>';
  };
  const renderCustomerFlashSales=()=>{
    if(!customerFlashSaleGrid)return;
    // Offers can expire while a customer keeps the page open.
    // Final prices and inventory are still validated by the server at checkout.
    const now=Date.now();
    const liveSales=customerFlashSales.filter((item)=>{
      const start=Date.parse(item.starts_at||'');
      const end=Date.parse(item.ends_at||'');
      return Number.isFinite(start)&&Number.isFinite(end)
        && start<=now&&end>now
        && Number(item.flash_price_kes)>0
        && Number(item.normal_price_kes)>Number(item.flash_price_kes)
        && (item.remaining_quantity==null||Number(item.remaining_quantity)>0);
    });
    if(!liveSales.length){
      customerFlashSaleGrid.innerHTML='<article class="flash-item flash-loading-item"><div class="flash-img">⚡</div><div class="flash-body"><h3>No live Flash Sales right now</h3><span class="flash-seller">New Admin-approved offers will appear here automatically.</span></div></article>';
      return;
    }
    customerFlashSaleGrid.innerHTML=liveSales.map((item)=>{
      const normal=Number(item.normal_price_kes||0);
      const flash=Number(item.flash_price_kes||0);
      const save=Math.max(0,normal-flash);
      const percent=normal>0?Math.round((save/normal)*100):0;
      const image=flashSaleMediaUrl(item);
      const icon=item.partner_type==='seller'?'🛍️':item.partner_type==='service_provider'?'🛠️':'🖥️';
      return '<article class="flash-item" data-customer-flash-item="'+receiptEscape(item.item_id)+'">'+
        '<span class="flash-badge">'+(percent?'-'+percent+'%':'FLASH')+'</span>'+
        '<div class="flash-img">'+(image?'<img src="'+receiptEscape(image)+'" alt="'+receiptEscape(item.item_name)+'" loading="lazy">':icon)+'</div>'+
        '<div class="flash-body"><h3>'+receiptEscape(item.item_name)+'</h3>'+
          '<span class="flash-price">'+money(flash)+'</span><span class="flash-old">'+money(normal)+'</span>'+
          '<span class="flash-save">Save '+money(save)+'</span>'+
          '<span class="flash-seller">'+receiptEscape(item.partner_name||'LEOGO Partner')+' · '+receiptEscape(String(item.partner_type||'').replaceAll('_',' '))+'</span>'+
          (item.remaining_quantity!=null?'<small class="flash-qty">'+Number(item.remaining_quantity||0)+' deal unit(s) left</small>':'')+
          '<small class="flash-until">Ends '+receiptEscape(customerOrderFormatDate(item.ends_at,true))+'</small>'+
          '<div class="flash-action">'+flashSaleActionHtml(item)+'</div>'+
        '</div></article>';
    }).join('');
  };

  // Recheck existing cards periodically without adding another catalogue fetch.
  if(customerFlashSaleGrid)window.setInterval(()=>{
    if(!document.hidden)renderCustomerFlashSales();
  },30000);

  const filteredMarketplaceProducts = () => {
    let rows = marketplaceProducts;
    if (selectedMarketplaceCategory === 'all' || selectedMarketplaceCategory === 'marketplace') {
      rows = rows.filter((product) => product.category_code !== 'alcoholic_leogo_bar');
    } else {
      rows = rows.filter((product) => product.category_code === selectedMarketplaceCategory);
    }
    if(selectedMarketplaceCategory==='alcoholic_leogo_bar'){
      rows=rows.filter(product=>matchesBarDrink(product,selectedBarDrink));
    }
    if (selectedMarketplaceSellerId) {
      rows = rows.filter((product) => String(product.seller_id) === String(selectedMarketplaceSellerId));
    }
    return rows;
  };

  const liveSellerSummaries = () => {
    const sellers = new Map();
    marketplaceProducts.forEach((product) => {
      const sellerId = String(product.seller_id || '');
      if (!sellerId) return;
      let seller = sellers.get(sellerId);
      if (!seller) {
        seller = {
          seller_id: sellerId,
          seller_name: product.seller_name || 'LEOGO Seller',
          products: [],
          review_count: 0,
          weighted_rating_total: 0,
          image_path: '',
          category_code: product.category_code || 'marketplace'
        };
        sellers.set(sellerId, seller);
      }
      seller.products.push(product);
      const reviews = Number(product.review_count || 0);
      const rating = Number(product.rating_average || 0);
      seller.review_count += reviews;
      seller.weighted_rating_total += rating * reviews;
      if (!seller.image_path && product.main_image_path) seller.image_path = product.main_image_path;
      if ((!seller.category_code || seller.category_code === 'marketplace') && product.category_code) seller.category_code = product.category_code;
    });
    return [...sellers.values()].map((seller) => ({
      ...seller,
      product_count: seller.products.length,
      rating_average: seller.review_count ? seller.weighted_rating_total / seller.review_count : 0
    }));
  };

  const sellerHomeImage = (seller) => {
    const url = sellerProductMediaUrl(seller.image_path);
    return url
      ? '<img src="'+receiptEscape(url)+'" alt="'+receiptEscape(seller.seller_name)+'" loading="lazy">'
      : '<span>'+categoryIcon(seller.category_code)+'</span>';
  };

  const renderFeaturedLocalSellers = () => {
    if (!featuredLocalSellerRow) return;
    const sellers = liveSellerSummaries()
      .sort((a,b) => b.review_count-a.review_count || b.product_count-a.product_count || a.seller_name.localeCompare(b.seller_name))
      .slice(0,6);
    if (!sellers.length) {
      featuredLocalSellerRow.innerHTML='<div class="customer-empty-state compact"><span>🏪</span><h4>No live Seller listings yet</h4><p>Approved Sellers will appear here when their marketplace products are active.</p></div>';
      return;
    }
    featuredLocalSellerRow.innerHTML=sellers.map((seller) =>
      '<article class="home-featured-seller-card" role="button" tabindex="0" data-home-seller-id="'+receiptEscape(seller.seller_id)+'" data-home-seller-name="'+receiptEscape(seller.seller_name)+'">'+
        '<span class="home-featured-seller-image">'+sellerHomeImage(seller)+'</span>'+
        '<strong>'+receiptEscape(seller.seller_name)+'</strong>'+
        '<small>'+(seller.review_count
          ? '★ '+seller.rating_average.toFixed(1)+' · '+seller.review_count+' review'+(seller.review_count===1?'':'s')
          : seller.product_count+' live product'+(seller.product_count===1?'':'s'))+'</small>'+
      '</article>'
    ).join('');
  };

  const renderPopularNearYou = () => {
    if (!popularNearYouSellerGrid) return;
    const sellersById = new Map(liveSellerSummaries().map((seller) => [String(seller.seller_id), seller]));
    const user = window.leogoAuth?.getUser?.() || null;
    if (!user) {
      popularNearYouSellerGrid.innerHTML='<div class="customer-empty-state compact home-seller-empty"><span>📍</span><h4>Sign in to see Sellers near you</h4><p>LEOGO matches live approved Sellers using the county and sub-county saved in your customer profile.</p></div>';
      return;
    }
    const rows = nearbySellerRows
      .map((nearby) => ({ nearby, seller:sellersById.get(String(nearby.seller_id)) }))
      .filter((entry) => entry.seller)
      .sort((a,b) => {
        const proximityA=a.nearby.proximity==='same_subcounty'?0:1;
        const proximityB=b.nearby.proximity==='same_subcounty'?0:1;
        return proximityA-proximityB || b.seller.review_count-a.seller.review_count || b.seller.product_count-a.seller.product_count;
      })
      .slice(0,6);
    if (!rows.length) {
      popularNearYouSellerGrid.innerHTML='<div class="customer-empty-state compact home-seller-empty"><span>📍</span><h4>No live Sellers near your saved location yet</h4><p>Check your customer profile county/sub-county, or open the full Marketplace to shop from all active Sellers.</p></div>';
      return;
    }
    popularNearYouSellerGrid.innerHTML=rows.map(({nearby,seller}) => {
      const location=[nearby.town,nearby.sub_county,nearby.county].filter(Boolean).join(' · ');
      const proximity=nearby.proximity==='same_subcounty'?'In your sub-county':'In your county';
      return '<article class="seller-card home-live-seller-card" role="button" tabindex="0" data-home-seller-id="'+receiptEscape(seller.seller_id)+'" data-home-seller-name="'+receiptEscape(seller.seller_name)+'">'+
        '<div class="seller-photo home-live-seller-photo">'+sellerHomeImage(seller)+'</div>'+
        '<strong>'+receiptEscape(seller.seller_name)+'</strong>'+
        '<span>'+(seller.review_count?'★ '+seller.rating_average.toFixed(1)+' ('+seller.review_count+')':seller.product_count+' live product'+(seller.product_count===1?'':'s'))+'</span>'+
        '<small>'+receiptEscape(proximity+(location?' · '+location:''))+'</small>'+
      '</article>';
    }).join('');
  };

  const loadHomeSellerSections = async () => {
    renderFeaturedLocalSellers();
    nearbySellerRows=[];
    const client=window.leogoAuth?.client;
    let user=window.leogoAuth?.getUser?.()||null;
    if(!user && client){
      const session=await client.auth.getSession();
      user=session.data?.session?.user||null;
    }
    if(user && client){
      const {data,error}=await client.rpc('customer_nearby_sellers');
      if(!error) nearbySellerRows=Array.isArray(data)?data:[];
    }
    renderPopularNearYou();
  };

  const openSellerMarketplace = (sellerId,sellerName='LEOGO Seller') => {
    selectedMarketplaceSellerId=String(sellerId||'');
    selectedMarketplaceSellerName=String(sellerName||'LEOGO Seller');
    selectedMarketplaceCategory='all';
    resetMarketplaceVisibleCount();
    renderLiveCatalogue();
    document.getElementById('live-product-catalogue')?.scrollIntoView({behavior:'smooth',block:'start'});
  };

  const bindHomeSellerGrid = (container) => {
    if(!container)return;
    const activate=(target)=>{
      const card=target.closest?.('[data-home-seller-id]');
      if(!card)return;
      openSellerMarketplace(card.dataset.homeSellerId,card.dataset.homeSellerName);
    };
    container.addEventListener('click',(event)=>activate(event.target));
    container.addEventListener('keydown',(event)=>{
      if(!['Enter',' '].includes(event.key))return;
      const card=event.target.closest?.('[data-home-seller-id]');
      if(!card)return;
      event.preventDefault();
      openSellerMarketplace(card.dataset.homeSellerId,card.dataset.homeSellerName);
    });
  };

  // Keep the homepage compact, while retaining every Admin-managed category.
  // Shuffle once per page load; refreshing creates a new six-card selection.
  let homeCategoriesShuffled = false;
  const shuffleHomeCategories = () => {
    if (!exploreCategoryGrid || homeCategoriesShuffled) return;
    const cards = Array.from(exploreCategoryGrid.querySelectorAll(':scope > .category-card'));
    if (!cards.length) return;
    for (let i = cards.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [cards[i], cards[j]] = [cards[j], cards[i]];
    }
    cards.forEach((card) => exploreCategoryGrid.appendChild(card));
    homeCategoriesShuffled = true;
  };
  const toggleHomeCategories = (event) => {
    event?.preventDefault?.();
    if (!exploreCategoryGrid) return;
    const expanded = exploreCategoryGrid.dataset.compact === 'false';
    exploreCategoryGrid.dataset.compact = expanded ? 'true' : 'false';
    if (viewAllProductCategories) {
      viewAllProductCategories.textContent = expanded ? 'View all' : 'Show less';
      viewAllProductCategories.setAttribute('aria-expanded', String(!expanded));
    }
    if (expanded) document.getElementById('explore-leogo')?.scrollIntoView({behavior:'smooth',block:'start'});
  };

  const syncCustomerCategoryCards = () => {
    if (!exploreCategoryGrid || !marketplaceCategories.length) return;
    const firstSystemCard = exploreCategoryGrid.querySelector('[data-system-category]');

    marketplaceCategories.forEach((category) => {
      let card = exploreCategoryGrid.querySelector('[data-product-category-code="'+CSS.escape(category.code)+'"]');
      if (!card) {
        card = document.createElement('a');
        card.className = 'category-card';
        card.href = category.code === 'alcoholic_leogo_bar' ? '#leogo-bar' : '#live-product-catalogue';
        card.dataset.productCategoryCode = category.code;
        card.innerHTML = '<span>'+categoryIcon(category.code)+'</span><strong></strong>';
        exploreCategoryGrid.insertBefore(card, firstSystemCard || null);
      }

      const strong = card.querySelector('strong');
      if (strong) strong.textContent = categoryDisplayName(category.name);
      card.dataset.categoryId = category.id;

      if (category.code !== 'alcoholic_leogo_bar') card.href = '#live-product-catalogue';
    });
    shuffleHomeCategories();
  };

  const productRatingStars = (rating) => {
    const rounded=Math.max(0,Math.min(5,Math.round(Number(rating||0))));
    return '★'.repeat(rounded)+'☆'.repeat(5-rounded);
  };

  const publicProductReviewsHtml = (product) => {
    const reviews=Array.isArray(product.approved_reviews)?product.approved_reviews:[];
    if(!reviews.length) return '<div class="live-product-reviews"><p>No approved reviews yet.</p></div>';
    return '<div class="live-product-reviews">'+
      reviews.map((review)=>'<article><div><strong>'+productRatingStars(review.rating)+'</strong><span>'+Number(review.rating)+'/5</span></div>'+
        (review.variant_name?'<small>Variant: '+receiptEscape(review.variant_name)+'</small>':'')+
        (review.comment?'<p>'+receiptEscape(review.comment)+'</p>':'<p>Rating only.</p>')+
        '<footer><b>✓ Verified Purchase</b><span>'+receiptEscape(customerOrderFormatDate(review.created_at,false))+'</span></footer></article>').join('')+
      '</div>';
  };

  const renderSellerProductCard = (product) => {
    const shipping=product.shipping_profile||{};
    const groupCampaign=product.group_campaign||null;
    const hasGroupOrder=Boolean(groupCampaign);
    const hasShippingProfile=Boolean(shipping.product_id||Object.keys(shipping).length);
    const localAvailable=hasShippingProfile
      ? shipping.local_available!==false
      : product.fulfilment_type!=='group_order';
    const internationalEnabled=hasShippingProfile
      ? Boolean(shipping.international_order_enabled)
      : ['preorder','group_order'].includes(product.fulfilment_type);
    const ordinaryOrderAvailable=localAvailable||!hasGroupOrder;

    const variants = Array.isArray(product.variants) ? product.variants : [];
    const activeVariants = variants.filter((variant) => variant.is_active !== false);
    const hasVariants = Boolean(ordinaryOrderAvailable && product.has_variants && activeVariants.length);
    const variantStock = activeVariants.reduce((sum, variant) => sum + Number(variant.quantity_available || 0), 0);
    const flashActive=sellerFlashActive(product);
    const flashRemaining=flashActive?Number(product.flash_sale_quantity||0):null;
    const effectiveVariantStock=flashActive?Math.min(variantStock,flashRemaining):variantStock;
    const effectiveProductStock=sellerEffectiveStock(product,product.quantity_available);
    const available = ordinaryOrderAvailable
      && product.availability_status === 'available'
      && (hasVariants ? effectiveVariantStock > 0 : effectiveProductStock > 0);
    const imageUrl = sellerProductMediaUrl(sellerPublicImagePath(product.main_image_path));
    const thumbnailUrl = sellerProductMediaUrl(publicProductImageDerivatives.get(String(product.main_image_path||''))?.thumbnail_path || window.leogoPublicImages?.thumbPath(product.main_image_path)) || imageUrl;
    const galleryPaths=Array.isArray(product.gallery_image_paths)?product.gallery_image_paths.filter(Boolean):[];
    const galleryImages=[product.main_image_path,...galleryPaths]
      .filter(Boolean)
      .filter((path,index,rows)=>rows.indexOf(path)===index)
      .map((path)=>({path,url:sellerProductMediaUrl(sellerPublicImagePath(path))}))
      .filter((image)=>image.url);
    const galleryMarkup=galleryImages.length>1
      ? '<div class="live-product-detail-section live-product-gallery-section">'+
          '<div class="live-product-detail-label">Product Gallery</div>'+
          '<div class="live-product-gallery">'+
            galleryImages.map((image,index)=>'<button type="button" class="live-product-gallery-thumb '+(index===0?'active':'')+'" data-product-gallery-image="'+receiptEscape(image.url)+'" aria-label="View product photo '+(index+1)+'">'+
              '<img src="'+receiptEscape(image.url)+'" alt="'+receiptEscape(product.product_name)+' photo '+(index+1)+'" loading="lazy" decoding="async">'+
            '</button>').join('')+
          '</div>'+
        '</div>'
      : '';
    const reviewCount=Number(product.review_count||0);
    const rating=Number(product.rating_average||0);

    const localPrice=Number(shipping.local_price_kes??product.price_kes??0);
    const internationalLanded=Number(shipping.international_price_kes??product.price_kes??0)+Number(shipping.international_shipping_fee_to_center_kes||0);
    const groupPrice=Number(groupCampaign?.customer_unit_price_kes??0);
    const cardPrice=localAvailable
      ? sellerEffectivePrice(product,localPrice)
      : hasGroupOrder
        ? groupPrice
        : internationalLanded||Number(product.price_kes||0);

    const modeBadges=[
      localAvailable?'<span class="live-product-mode-badge local">📍 Local</span>':'',
      internationalEnabled?'<span class="live-product-mode-badge international">🌍 International</span>':'',
      shipping.moq_enabled?'<span class="live-product-mode-badge moq">📦 MOQ '+Number(shipping.moq_minimum_quantity||groupCampaign?.minimum_quantity||0)+'</span>':'',
      hasGroupOrder?'<span class="live-product-mode-badge group">👥 Group Order</span>':''
    ].filter(Boolean).join('');

    const variantMarkup = hasVariants
      ? '<div class="live-product-variant-picker"><small>Choose variant</small><div class="live-product-variants">'+activeVariants.map((variant) => {
          const variantEffectiveStock=sellerEffectiveStock(product,variant.quantity_available);
          const variantAvailable = variantEffectiveStock > 0;
          const variantImage = sellerProductMediaUrl(sellerPublicImagePath(variant.image_path));
          const variantEffectivePrice=sellerEffectivePrice(product,variant.price_kes);
          return '<button type="button" class="live-product-variant-option" data-product-variant="'+receiptEscape(variant.id)+'" data-product-id="'+receiptEscape(product.id)+'" data-variant-name="'+receiptEscape(variant.variant_name)+'" data-variant-price="'+Number(variantEffectivePrice || 0)+'" data-variant-stock="'+Number(variantEffectiveStock || 0)+'" data-variant-image="'+receiptEscape(variantImage)+'" '+(variantAvailable?'':'disabled')+'>'+
            (variantImage?'<img src="'+receiptEscape(variantImage)+'" alt="" loading="lazy" decoding="async">':'')+
            '<span><b>'+receiptEscape(variant.variant_name)+'</b><small>'+money(variantEffectivePrice)+(flashActive?' <s>'+money(variant.price_kes)+'</s>':'')+'</small></span>'+
          '</button>';
        }).join('')+'</div><p class="live-variant-selection-note" data-variant-selection-note>Select one variant before adding to cart.</p></div>'
      : '';

    const ordinaryButton=ordinaryOrderAvailable
      ? '<button type="button" class="live-product-cart-start" data-live-cart-start data-product-id="'+receiptEscape(product.id)+'" '+(available?'':'disabled')+'>'+
          (available
            ? (!localAvailable&&internationalEnabled?'Pre-Order':'Add to Cart')
            : 'Out of Stock')+
        '</button>'
      : '';

    const groupButton=hasGroupOrder
      ? (window.leogoShippingMoq?.joinButtonHtml(groupCampaign) || '<button type="button" disabled>Group Order unavailable</button>')
      : '';

    return '<article class="live-product-card live-product-card-compact" data-live-product-card="'+receiptEscape(product.id)+'" data-has-variants="'+(hasVariants?'true':'false')+'">'+
      '<div class="live-product-image" data-live-product-image>'+
        (imageUrl
          ? '<img src="'+receiptEscape(thumbnailUrl)+'" data-full-image="'+receiptEscape(imageUrl)+'" alt="'+receiptEscape(product.product_name)+'" loading="lazy" decoding="async">'
          : '<span>'+categoryIcon(product.category_code)+'</span>')+
      '</div>'+
      '<div class="live-product-body">'+
        '<h3>'+receiptEscape(product.product_name)+'</h3>'+
        '<p class="live-product-seller" data-product-dispatch-county>'+(product.dispatch_county?'Dispatched from: '+receiptEscape(product.dispatch_county)+' County':product.seller_registered_county?'Seller location: '+receiptEscape(product.seller_registered_county)+' County (dispatch unconfirmed)':'Dispatch location not specified')+'</p>'+
        (modeBadges?'<div class="live-product-mode-badges">'+modeBadges+'</div>':'')+
        (flashActive?'<span class="live-flash-sale-badge">⚡ FLASH SALE</span>':'')+
        '<div class="live-product-compact-price"><strong data-live-product-price>'+money(cardPrice)+'</strong>'+(flashActive?'<del>'+money(localPrice)+'</del>':'')+'</div>'+
        '<div class="live-product-rating live-product-rating-compact"><strong>'+productRatingStars(rating)+'</strong><span>'+rating.toFixed(1)+(reviewCount?' · '+reviewCount+' review'+(reviewCount===1?'':'s'):'')+'</span></div>'+
        '<div class="live-product-primary-actions">'+
          ordinaryButton+
          groupButton+
          '<button type="button" class="live-product-details-toggle" data-product-details-toggle aria-expanded="false">View Details</button>'+
        '</div>'+
        (hasVariants
          ? '<div class="live-product-variant-panel" data-product-variant-panel hidden>'+
              variantMarkup+
              '<button type="button" class="live-product-add-cart" data-live-add-cart data-product-id="'+receiptEscape(product.id)+'" disabled>Add Selected Variant</button>'+
            '</div>'
          : '')+
        '<div class="live-product-details" data-product-details hidden>'+
          '<div class="live-product-details-head"><span>'+receiptEscape(categoryDisplayName(product.category_name || product.category_code || 'Marketplace'))+
            (product.subcategory_name ? ' · '+receiptEscape(product.subcategory_name) : '')+'</span>'+
            '<small>Seller: '+receiptEscape(product.seller_name || 'LEOGO Seller')+'</small>'+
            '<button type="button" class="leogo-partner-share-button" data-share-product data-product-id="'+receiptEscape(product.id)+'" data-product-name="'+receiptEscape(product.product_name)+'" data-product-category="'+receiptEscape(product.category_code||'')+'" data-product-price="'+receiptEscape(money(cardPrice))+'">↗ Share Product</button></div>'+
          (ordinaryOrderAvailable
            ? '<div class="live-product-detail-stock"><small>Availability</small><strong>'+(available?'Available':'Out of Stock')+'</strong></div>'
            : '')+
          (window.leogoShippingMoq?.detailsHtml(product) || '')+
          galleryMarkup+
          (product.product_details?'<div class="live-product-detail-section"><div class="live-product-detail-label">Description</div><p class="live-product-description">'+receiptEscape(String(product.product_details || ''))+'</p></div>':'')+
          (reviewCount
            ? '<div class="live-product-detail-section live-product-review-section"><div class="live-product-detail-label">Reviews & Ratings ('+reviewCount+')</div>'+publicProductReviewsHtml(product)+'</div>'
            : '<div class="live-product-detail-section live-product-no-reviews"><span>No approved reviews yet.</span></div>')+
          '<a class="return-policy-product-card" href="/return-policy/"><span class="return-policy-product-icon" aria-hidden="true">↩</span><span class="return-policy-product-copy"><strong>Returns, refunds &amp; support</strong><small>Read our return policy, eligibility, and how to contact LEOGO support.</small></span><span class="return-policy-product-arrow" aria-hidden="true">›</span></a>'+
        '</div>'+
      '</div>'+
    '</article>';
  };
  const renderPersonalSaleCard = (listing) => {
    const imageUrl = personalSaleMediaUrl(listing.item_image_path);
    return '<article class="live-product-card live-product-card-compact personal-sale-market-card" data-personal-sale-card="'+receiptEscape(listing.id)+'">'+
      '<div class="live-product-image">'+
        (imageUrl ? '<img src="'+receiptEscape(imageUrl)+'" alt="'+receiptEscape(listing.item_name)+'">' : '<span>🏷️</span>')+
      '</div>'+
      '<div class="live-product-body">'+
        '<div class="live-product-category">PERSONAL MARKETPLACE LISTING</div>'+
        '<h3>'+receiptEscape(listing.public_title || ((listing.public_name || 'Customer')+' is Selling '+listing.item_name))+'</h3>'+
        '<p class="live-product-seller">Admin-approved one-off customer sale</p>'+
        '<div class="live-product-price-row"><strong>'+money(listing.marked_price_kes)+'</strong><span>1 item</span></div>'+
        '<p class="live-product-description">This is a personal item listing from a LEOGO customer, not a registered Seller business.</p>'+
        '<div class="personal-sale-public-badge">✓ Approved by LEOGO Admin</div>'+
        '<button type="button" class="personal-interest-button" data-personal-interest="'+receiptEscape(listing.id)+'">♥ I’m Interested</button>'+
      '</div>'+
    '</article>';
  };

  const healthProductKindLabel = (value) => ({
    pharmaceutical:'Pharmaceutical',
    optical:'Optical',
    medical_supply:'Medical Supply',
    orthopaedic_rehab:'Orthopaedic / Rehabilitation',
    diagnostic_lab:'Laboratory / Diagnostic',
    other_health:'Other Health Item'
  }[value] || String(value || 'Health & Medicine').replaceAll('_',' '));

  const healthClassificationLabel = (value) => ({
    otc:'OTC — No prescription required',
    prescription_required:'Prescription Required',
    non_medicine:'Non-medicine'
  }[value] || String(value || '').replaceAll('_',' '));

  const renderHealthMarketplaceCard = (product) => {
    const imageUrl=healthMarketplaceMediaUrl(product.image_path);
    const canAdd=Boolean(product.cart_eligible && product.availability_status==='available' && Number(product.quantity_available||0)>0);
    const classification=product.product_kind==='pharmaceutical'
      ? healthClassificationLabel(product.medicine_classification)
      : healthProductKindLabel(product.product_kind);
    const location=[product.town,product.county].filter(Boolean).join(', ') || 'Kenya';
    const action=canAdd
      ? '<button type="button" class="live-product-cart-start health-market-cart" data-health-market-add="'+receiptEscape(product.id)+'">Add to Cart</button>'
      : product.cart_eligible
        ? '<button type="button" class="live-product-cart-start" disabled>Out of Stock</button>'
        : '<button type="button" class="health-market-enquiry" data-health-market-enquiry="'+receiptEscape(product.id)+'">Ask LEOGO</button>';

    return '<article class="live-product-card live-product-card-compact health-marketplace-product-card" data-live-product-card="health:'+receiptEscape(product.id)+'">'+
      '<div class="live-product-image" data-live-product-image>'+
        (imageUrl?'<img src="'+receiptEscape(imageUrl)+'" alt="'+receiptEscape(product.product_name)+'">':'<span>⚕️</span>')+
      '</div>'+
      '<div class="live-product-body">'+
        '<h3>'+receiptEscape(product.product_name)+'</h3>'+
        '<div class="live-product-mode-badges"><span class="live-product-mode-badge health">⚕️ Health &amp; Medicine</span>'+
          (product.requires_prescription?'<span class="live-product-mode-badge prescription">Prescription</span>':'')+
        '</div>'+
        '<div class="live-product-compact-price"><strong>'+money(product.price_kes)+'</strong></div>'+
        '<p class="health-marketplace-provider">'+receiptEscape(product.provider_name||'LEOGO Health Partner')+'</p>'+
        '<div class="live-product-primary-actions">'+action+
          '<button type="button" class="live-product-details-toggle" data-product-details-toggle aria-expanded="false">View Details</button>'+
        '</div>'+
        '<div class="live-product-details" data-product-details hidden>'+
          '<div class="live-product-details-head"><span>'+receiptEscape(healthProductKindLabel(product.product_kind))+'</span>'+
            '<small>Health Partner: '+receiptEscape(product.provider_name||'LEOGO Health Partner')+'</small>'+
            '<button type="button" class="leogo-partner-share-button" data-share-partner data-partner-type="health_medicine" data-partner-id="'+receiptEscape(product.provider_id||'')+'" data-partner-name="'+receiptEscape(product.provider_name||'LEOGO Health Partner')+'">↗ Share Health Partner</button></div>'+
          '<div class="live-product-detail-stock"><small>Availability</small><strong>'+receiptEscape(product.availability_status==='available'?'Available':'Unavailable')+
            ''+'</strong></div>'+
          '<div class="live-product-detail-section"><div class="live-product-detail-label">Health classification</div><p class="live-product-description">'+receiptEscape(classification)+'</p></div>'+
          (product.description?'<div class="live-product-detail-section"><div class="live-product-detail-label">Description</div><p class="live-product-description">'+receiptEscape(product.description)+'</p></div>':'')+
          '<div class="live-product-detail-section"><div class="live-product-detail-label">Location</div><p class="live-product-description">📍 '+receiptEscape(location)+'</p></div>'+
          (product.requires_prescription?'<div class="health-marketplace-safety-note">Prescription review by a verified pharmacist is required before payment.</div>':'')+
        '</div>'+
      '</div>'+
    '</article>';
  };

  const marketplaceShortcutRows = () => {
    const rows=[{code:'all',name:'All',icon:'❤'},{code:'health_medicine',name:'Health & Medicine',icon:'⚕️'}];
    marketplaceCategories.forEach((category)=>{
      if(!category?.code || ['marketplace','alcoholic_leogo_bar'].includes(category.code)) return;
      if(rows.some((item)=>item.code===category.code)) return;
      rows.push({code:category.code,name:categoryDisplayName(category.name||category.code),icon:categoryIcon(category.code)});
    });
    return rows;
  };

  const renderMarketplaceShortcuts = (expanded) => {
    if(!marketplaceCategoryShortcuts) return;
    if(!expanded || selectedMarketplaceSellerId){
      marketplaceCategoryShortcuts.hidden=true;
      marketplaceCategoryShortcuts.innerHTML='';
      return;
    }
    marketplaceCategoryShortcuts.hidden=false;
    marketplaceCategoryShortcuts.innerHTML=marketplaceShortcutRows().map((item)=>
      '<button type="button" class="'+(selectedMarketplaceCategory===item.code || (item.code==='all'&&selectedMarketplaceCategory==='marketplace')?'active':'')+'" data-marketplace-shortcut="'+receiptEscape(item.code)+'">'+
        '<span>'+item.icon+'</span><small>'+receiptEscape(item.name)+'</small>'+
      '</button>'
    ).join('');
  };

  const renderLiveCatalogue = () => {
    if (!liveProductGrid || !liveCatalogueStatus) return;

    const category = marketplaceCategories.find((item) => item.code === selectedMarketplaceCategory);
    const sellerFiltered = Boolean(selectedMarketplaceSellerId);
    const barOnly = !sellerFiltered && selectedMarketplaceCategory === 'alcoholic_leogo_bar';
    const healthOnly = !sellerFiltered && selectedMarketplaceCategory === 'health_medicine';
    const allProducts = !sellerFiltered && (selectedMarketplaceCategory === 'all' || selectedMarketplaceCategory === 'marketplace');
    const sellerProducts = healthOnly ? [] : filteredMarketplaceProducts();
    const healthProducts = sellerFiltered
      ? []
      : (allProducts || healthOnly ? healthMarketplaceProducts : []);

    if (liveCatalogueTitle) {
      liveCatalogueTitle.textContent = sellerFiltered
        ? selectedMarketplaceSellerName
        : healthOnly
          ? 'Health & Medicine'
          : allProducts
            ? 'LEOGO Marketplace'
            : categoryDisplayName(category?.name || selectedMarketplaceCategory.replaceAll('_',' '));
    }
    if (liveCatalogueSubtitle) {
      liveCatalogueSubtitle.textContent = sellerFiltered
        ? 'Live Admin-approved products from '+selectedMarketplaceSellerName+'.'
        : healthOnly
          ? 'Approved Health & Medicine products. Existing Health cart and prescription safety rules remain in force.'
          : allProducts
            ? 'Admin-approved Seller products, Health & Medicine products and approved personal customer listings available on LEOGO.'
            : 'Admin-approved Seller products in '+categoryDisplayName(category?.name || selectedMarketplaceCategory.replaceAll('_',' '))+'.';
    }

    if(barOnly){
      if(liveCatalogueTitle)liveCatalogueTitle.textContent='LEOGO BAR — '+(barDrinkLabels[selectedBarDrink]||'All Bar Drinks');
      if(liveCatalogueSubtitle)liveCatalogueSubtitle.textContent='Approved alcoholic drinks for signed-in customers who confirmed they are 18 or older.';
    }

    let combined;
    if(allProducts){
      combined=[];
      const groups=[
        sellerProducts.map((item)=>({type:'seller',item})),
        healthProducts.map((item)=>({type:'health',item})),
        personalSaleListings.map((item)=>({type:'personal',item}))
      ];
      const length=Math.max(...groups.map((group)=>group.length),0);
      for(let index=0;index<length;index+=1){
        groups.forEach((group)=>{ if(group[index]) combined.push(group[index]); });
      }
    }else if(healthOnly){
      combined=healthProducts.map((item)=>({type:'health',item}));
    }else{
      combined=sellerProducts.map((item)=>({type:'seller',item}));
    }

    const expanded = marketplaceVisibleCount > MARKETPLACE_BATCH_SIZE;
    renderMarketplaceShortcuts(expanded);

    if (!combined.length) {
      liveCatalogueStatus.textContent = healthOnly
        ? 'No approved Health & Medicine products are available yet.'
        : allProducts
          ? 'No approved Marketplace listings are available yet.'
          : barOnly ? 'No approved drinks in this Bar section. Try All Bar Drinks or ask the seller to classify the product.' : 'No approved Seller products are available in this category yet.';
      liveProductGrid.innerHTML = '<div class="customer-empty-state live-catalogue-empty"><span>'+categoryIcon(selectedMarketplaceCategory)+'</span><h4>No approved listings yet</h4><p>Listings appear here only after LEOGO Admin approves them.</p></div>';
      if (showAllLiveProducts) {
        showAllLiveProducts.hidden = !expanded;
        showAllLiveProducts.textContent = '← Back to Categories';
      }
      return;
    }

    const visibleEntries = combined.slice(0, marketplaceVisibleCount);
    liveCatalogueStatus.textContent = expanded
      ? combined.length+' approved listing'+(combined.length === 1 ? '' : 's')+' shown.'
      : 'Showing '+visibleEntries.length+' of '+combined.length+' approved listing'+(combined.length === 1 ? '' : 's')+'.';

    if (showAllLiveProducts) {
      showAllLiveProducts.hidden = !expanded && combined.length <= MARKETPLACE_BATCH_SIZE;
      showAllLiveProducts.textContent = expanded ? '← Back to Categories' : 'See More';
      showAllLiveProducts.setAttribute(
        'aria-label',
        expanded ? 'Return to Explore LEOGO shortcut categories' : 'Show all '+combined.length+' marketplace listings and category shortcuts'
      );
    }

    liveProductGrid.innerHTML = visibleEntries.map((entry) => {
      if(entry.type==='personal') return renderPersonalSaleCard(entry.item);
      if(entry.type==='health') return renderHealthMarketplaceCard(entry.item);
      return renderSellerProductCard(entry.item);
    }).join('');
  };

  const renderMarketplacePreview = () => {
    if (!sellerMarketplaceList) return;
    const preview = personalSaleListings.slice(0, 8);

    sellerMarketplaceList.innerHTML = preview.length ? preview.map((listing) => {
      const imageUrl = personalSaleMediaUrl(listing.item_image_path);
      return '<div class="clip-row personal-sale-preview-row">'+
        '<span class="personal-sale-preview-image">'+
          (imageUrl ? '<img src="'+receiptEscape(imageUrl)+'" alt="'+receiptEscape(listing.item_name)+'">' : '🏷️')+
        '</span>'+
        '<div><b>'+receiptEscape(listing.public_title || ((listing.public_name || 'Customer')+' is Selling '+listing.item_name))+'</b>'+
          '<small>Personal item · Admin approved</small></div>'+
        '<span class="clip-price">'+money(listing.marked_price_kes)+'</span>'+
        '<button type="button" class="personal-interest-mini" data-personal-interest="'+receiptEscape(listing.id)+'">Interested</button>'+
      '</div>';
    }).join('')
      : '<div class="customer-empty-state compact"><span>🏷️</span><h4>No approved personal items yet</h4><p>Customer one-off items will appear here after Admin approval.</p></div>';
  };

  const openSharedProductIfReady=()=>{
    if(!sharedProductTarget||sharedProductTarget.handled)return;
    const isBar=sharedProductTarget.category==='alcoholic_leogo_bar';
    if(isBar&&(!window.leogoAuth?.isAuthenticated?.()||sessionStorage.getItem(barConsentKey)!=='accepted')){
      // Never reveal a restricted product before its authenticated adult declaration.
      if(!barConsentModal?.classList.contains('is-open'))openLeogoBar?.click();
      return;
    }
    const product=marketplaceProducts.find(row=>String(row.id)===sharedProductTarget.id);
    if(!product)return;
    if(product.category_code==='alcoholic_leogo_bar'&&!isBar)return;
    selectedMarketplaceSellerId='';
    selectedMarketplaceSellerName='';
    selectedMarketplaceCategory=product.category_code||'all';
    selectedBarDrink='all';
    marketplaceVisibleCount=Number.MAX_SAFE_INTEGER;
    renderLiveCatalogue();
    const card=liveProductGrid?.querySelector('[data-live-product-card="'+CSS.escape(sharedProductTarget.id)+'"]');
    if(!card)return;
    sharedProductTarget.handled=true;
    const toggle=card.querySelector('[data-product-details-toggle]');
    if(toggle&&toggle.getAttribute('aria-expanded')==='false')toggle.click();
    window.setTimeout(()=>card.scrollIntoView({behavior:'smooth',block:'center'}),80);
  };

  const loadMarketplaceProducts = async () => {
    const client = window.leogoAuth?.client;
    if (!client) return;

    if (liveCatalogueStatus) liveCatalogueStatus.textContent = 'Loading approved marketplace listings…';

    const [categoryResult,productResult,personalSaleResult,flashSaleResult,derivativeResult] = await Promise.all([
      client.rpc('customer_product_categories'),
      client.rpc('customer_marketplace_catalogue'),
      client.rpc('customer_public_personal_sales'),
      client.rpc('customer_public_partner_flash_sales'),
      client.rpc('public_catalogue_image_derivatives')
    ]);
    publicProductImageDerivatives=derivativeResult.error?new Map():new Map(
      (Array.isArray(derivativeResult.data)?derivativeResult.data:[])
        .filter(r=>r&&typeof r.source_path==='string')
        .map(r=>[r.source_path,r])
    );

    if (categoryResult.error) {
      if (liveCatalogueStatus) liveCatalogueStatus.textContent = 'Product categories could not load: '+categoryResult.error.message;
    } else {
      marketplaceCategories = Array.isArray(categoryResult.data) ? categoryResult.data : [];
      syncCustomerCategoryCards();
    }

    if (productResult.error) {
      if (liveCatalogueStatus) liveCatalogueStatus.textContent = 'Seller products could not load: '+productResult.error.message;
      marketplaceProducts = [];
    } else {
      marketplaceProducts = Array.isArray(productResult.data) ? productResult.data : [];
      if(barProducts.length&&window.leogoAuth?.isAuthenticated?.())marketplaceProducts=marketplaceProducts.concat(barProducts);
      let cartDispatchChanged=false;
      testCart.filter(item=>cartItemSource(item)==='seller').forEach(item=>{
        const product=marketplaceProducts.find(row=>String(row.id)===String(item.productId));
        if(product&&updateCartDispatchMetadata(item,product))cartDispatchChanged=true;
      });
      if(cartDispatchChanged){saveTestCart();updateCheckoutFees();}
    }

    if (personalSaleResult.error) {
      if (sellerMarketplaceList) {
        sellerMarketplaceList.innerHTML = '<div class="customer-empty-state compact"><span>⚠️</span><h4>Personal listings could not load</h4><p>'+receiptEscape(personalSaleResult.error.message)+'</p></div>';
      }
      personalSaleListings = [];
    } else {
      personalSaleListings = Array.isArray(personalSaleResult.data) ? personalSaleResult.data : [];
    }

    customerFlashSales=!flashSaleResult.error&&Array.isArray(flashSaleResult.data)?flashSaleResult.data:[];
    renderCustomerFlashSales();
    renderMarketplacePreview();

    const sellerShareTarget=window.leogoPartnerShare?.getTarget?.('seller');
    if(sellerShareTarget){
      const sellerProduct=marketplaceProducts.find((row)=>String(row.seller_id||'')===String(sellerShareTarget.id));
      if(sellerProduct){
        selectedMarketplaceSellerId=String(sellerShareTarget.id);
        selectedMarketplaceSellerName=sellerShareTarget.name||sellerProduct.seller_name||'LEOGO Seller';
        selectedMarketplaceCategory='all';
        marketplaceVisibleCount=Number.MAX_SAFE_INTEGER;
        window.leogoPartnerShare?.markHandled?.();
      }
    }

    renderLiveCatalogue();
    openSharedProductIfReady();
    await loadHomeSellerSections();

    if(selectedMarketplaceSellerId){
      window.setTimeout(()=>document.getElementById('live-product-catalogue')?.scrollIntoView({behavior:'smooth',block:'start'}),80);
    }
  };

  const addLiveProductToCart = (button) => {
    if (!button || button.disabled) return;
    const product = marketplaceProducts.find((item) => item.id === button.dataset.productId);
    if (!product) return;
    if(cartHasSource('health_medicine')){
      const feedback=document.getElementById('testCartFeedback');
      if(feedback)feedback.textContent='Health & Medicine items and ordinary Seller items use separate checkout. Complete or clear the Health cart first.';
      return;
    }
    const shipping=product.shipping_profile||{};
    const hasShippingProfile=Boolean(shipping.product_id||Object.keys(shipping).length);
    const localAvailable=hasShippingProfile ? shipping.local_available!==false : product.fulfilment_type!=='group_order';
    if (product.fulfilment_type === 'group_order' && !localAvailable) return;

    const card = button.closest('[data-live-product-card]');
    const hasVariants = card?.dataset.hasVariants === 'true';
    const selectedVariantId = card?.dataset.selectedVariantId || '';
    const variants = Array.isArray(product.variants) ? product.variants : [];
    const variant = selectedVariantId ? variants.find((item) => item.id === selectedVariantId) : null;

    if (hasVariants && !variant) {
      const note = card?.querySelector('[data-variant-selection-note]');
      if (note) note.textContent = 'Choose a variant first.';
      button.textContent = 'Choose Variant';
      return;
    }

    const baseStock=Number(variant ? variant.quantity_available : product.quantity_available || 0);
    const alreadyInCartForProduct=testCart
      .filter((item)=>item.productId===product.id && item.id!==(variant ? product.id+':'+variant.id : product.id))
      .reduce((sum,item)=>sum+Number(item.quantity||0),0);
    const flashRemaining=sellerFlashActive(product)?Math.max(0,Number(product.flash_sale_quantity||0)-alreadyInCartForProduct):null;
    const stock=sellerFlashActive(product)?Math.min(baseStock,flashRemaining):baseStock;
    if (stock <= 0) {
      button.textContent = 'Out of Stock';
      button.disabled = true;
      return;
    }

    const cartId = variant ? product.id+':'+variant.id : product.id;
    const existing = testCart.find((item) => item.id === cartId);

    if (existing) {
      if (existing.quantity >= stock) {
        const note = card?.querySelector('[data-variant-selection-note]');
        if (note) note.textContent = 'Maximum available stock already in your cart.';
        return;
      }
      existing.quantity += 1;
      existing.stock = stock;
      updateCartDispatchMetadata(existing,product);
    } else {
      testCart.push({
        id: cartId,
        productId: product.id,
        variantId: variant?.id || null,
        variantName: variant?.variant_name || null,
        sellerId: product.seller_id,
        sellerName: product.seller_name,
        dispatchCounty:product.dispatch_county||'',
        sellerRegisteredCounty:product.seller_registered_county||'',
        name: variant ? product.product_name+' — '+variant.variant_name : product.product_name,
        productName: product.product_name,
        price: Number(sellerEffectivePrice(product,variant ? variant.price_kes : product.price_kes)),
        stock,
        deposit: Number(product.lipa_pole_pole_first_deposit_kes || 0),
        lppDays: Number(product.lipa_pole_pole_max_days || 0),
        icon: categoryIcon(product.category_code),
        quantity: 1
      });
    }

    saveTestCart();
    renderTestCart();

    const feedback = document.getElementById('testCartFeedback');
    if (feedback) feedback.textContent = (variant ? product.product_name+' — '+variant.variant_name : product.product_name) + ' added to cart.';
    const original = button.textContent;
    button.textContent = '✓ Added';

    if(variant && card){
      const panel=card.querySelector('[data-product-variant-panel]');
      const start=card.querySelector('[data-live-cart-start]');
      window.setTimeout(()=>{
        if(panel) panel.hidden=true;
        if(start) start.textContent='Add to Cart';
      },700);
    }

    window.setTimeout(() => {
      if (button.isConnected) button.textContent = original;
    }, 900);
  };

  customerFlashSaleGrid?.addEventListener('click',(event)=>{
    const productButton=event.target.closest('[data-flash-product]');
    if(productButton){
      selectedMarketplaceSellerId='';
      selectedMarketplaceSellerName='';
      selectedMarketplaceCategory='all';
      marketplaceVisibleCount = Number.MAX_SAFE_INTEGER;
      renderLiveCatalogue();
      const card=liveProductGrid?.querySelector('[data-live-product-card="'+CSS.escape(productButton.dataset.flashProduct)+'"]');
      (card||liveProductGrid)?.scrollIntoView({behavior:'smooth',block:'center'});
      return;
    }
    const cyberButton=event.target.closest('[data-flash-cyber-service]');
    if(cyberButton){
      (document.getElementById('cyberMarketplace')||document.getElementById('services'))?.scrollIntoView({behavior:'smooth',block:'start'});
    }
  });

  liveProductGrid?.addEventListener('click', (event) => {
    const healthAddButton=event.target.closest('[data-health-market-add]');
    if(healthAddButton){
      const product=healthMarketplaceProducts.find((item)=>String(item.id)===String(healthAddButton.dataset.healthMarketAdd));
      if(!product) return;
      if(typeof window.leogoAddHealthOtcToCart!=='function'){
        liveCatalogueStatus.textContent='Health cart is still loading. Try again in a moment.';
        return;
      }
      const result=window.leogoAddHealthOtcToCart(product);
      if(result?.message) liveCatalogueStatus.textContent=result.message;
      if(result?.ok){
        const original=healthAddButton.textContent;
        healthAddButton.textContent='✓ Added';
        window.setTimeout(()=>{if(healthAddButton.isConnected)healthAddButton.textContent=original;},900);
      }
      return;
    }

    const healthEnquiryButton=event.target.closest('[data-health-market-enquiry]');
    if(healthEnquiryButton){
      const product=healthMarketplaceProducts.find((item)=>String(item.id)===String(healthEnquiryButton.dataset.healthMarketEnquiry));
      if(!product) return;
      const user=window.leogoAuth?.getUser?.()||null;
      if(!user){
        window.leogoAuth?.requireLogin?.('Please log in to ask LEOGO about this Health & Medicine item.');
        return;
      }
      const chatButton=document.querySelector('[data-customer-view="chat"]')||document.querySelector('[data-open-customer-view="chat"]');
      chatButton?.click();
      window.setTimeout(()=>{
        const message=document.getElementById('customerCareMessage');
        if(message){
          message.value='Health & Medicine enquiry: '+product.product_name+' from '+(product.provider_name||'LEOGO Health Partner')+' ('+[product.town,product.county].filter(Boolean).join(', ')+'). Please assist me with availability and the correct ordering process.';
          message.focus();
        }
      },120);
      return;
    }
    const galleryButton=event.target.closest('[data-product-gallery-image]');
    if(galleryButton){
      const card=galleryButton.closest('[data-live-product-card]');
      const imageWrap=card?.querySelector('[data-live-product-image]');
      const image=imageWrap?.querySelector('img');
      if(image){
        image.src=galleryButton.dataset.productGalleryImage;
        card.querySelectorAll('[data-product-gallery-image]').forEach((button)=>button.classList.toggle('active',button===galleryButton));
      }
      return;
    }

    const cartStart=event.target.closest('[data-live-cart-start]');
    if(cartStart){
      if(cartStart.disabled) return;
      const card=cartStart.closest('[data-live-product-card]');
      if(!card) return;

      if(card.dataset.hasVariants!=='true'){
        addLiveProductToCart(cartStart);
        return;
      }

      const panel=card.querySelector('[data-product-variant-panel]');
      const details=card.querySelector('[data-product-details]');
      const detailsButton=card.querySelector('[data-product-details-toggle]');
      if(!panel) return;

      liveProductGrid.querySelectorAll('[data-live-product-card]').forEach((otherCard)=>{
        if(otherCard===card) return;
        const otherPanel=otherCard.querySelector('[data-product-variant-panel]');
        const otherDetails=otherCard.querySelector('[data-product-details]');
        const otherDetailsButton=otherCard.querySelector('[data-product-details-toggle]');
        if(otherPanel) otherPanel.hidden=true;
        if(otherDetails) otherDetails.hidden=true;
        if(otherDetailsButton){
          otherDetailsButton.setAttribute('aria-expanded','false');
          otherDetailsButton.textContent='View Details';
        }
      });

      if(details) details.hidden=true;
      if(detailsButton){
        detailsButton.setAttribute('aria-expanded','false');
        detailsButton.textContent='View Details';
      }

      panel.hidden=!panel.hidden;
      cartStart.textContent=panel.hidden?'Add to Cart':'Hide Variants';
      return;
    }

    const detailsButton=event.target.closest('[data-product-details-toggle]');
    if(detailsButton){
      const card=detailsButton.closest('[data-live-product-card]');
      const details=card?.querySelector('[data-product-details]');
      if(!details) return;

      const opening=details.hidden;
      liveProductGrid.querySelectorAll('[data-live-product-card]').forEach((otherCard)=>{
        if(otherCard===card) return;
        const otherDetails=otherCard.querySelector('[data-product-details]');
        const otherButton=otherCard.querySelector('[data-product-details-toggle]');
        const otherPanel=otherCard.querySelector('[data-product-variant-panel]');
        const otherCartStart=otherCard.querySelector('[data-live-cart-start]');
        if(otherDetails) otherDetails.hidden=true;
        if(otherPanel) otherPanel.hidden=true;
        if(otherButton){
          otherButton.setAttribute('aria-expanded','false');
          otherButton.textContent='View Details';
        }
        if(otherCartStart && otherCard.dataset.hasVariants==='true') otherCartStart.textContent='Add to Cart';
      });

      const ownPanel=card.querySelector('[data-product-variant-panel]');
      const ownCartStart=card.querySelector('[data-live-cart-start]');
      if(ownPanel) ownPanel.hidden=true;
      if(ownCartStart && card.dataset.hasVariants==='true') ownCartStart.textContent='Add to Cart';

      details.hidden=!opening;
      if(opening){const image=card.querySelector('[data-live-product-image] img[data-full-image]');if(image?.dataset.fullImage)image.src=image.dataset.fullImage;}
      detailsButton.setAttribute('aria-expanded',String(opening));
      detailsButton.textContent=opening?'Hide Details':'View Details';
      return;
    }

    const variantButton = event.target.closest('[data-product-variant]');
    if (variantButton) {
      const product = marketplaceProducts.find((item) => item.id === variantButton.dataset.productId);
      const card = variantButton.closest('[data-live-product-card]');
      if (!product || !card || variantButton.disabled) return;

      card.querySelectorAll('[data-product-variant]').forEach((item) => item.classList.toggle('selected', item === variantButton));
      card.dataset.selectedVariantId = variantButton.dataset.productVariant;

      const price = card.querySelector('[data-live-product-price]');
      const stock = card.querySelector('[data-live-product-stock]');
      const note = card.querySelector('[data-variant-selection-note]');
      const addButton = card.querySelector('[data-live-add-cart]');
      const imageWrap = card.querySelector('[data-live-product-image]');

      if (price) price.textContent = money(Number(variantButton.dataset.variantPrice || 0));
      if (stock) stock.textContent = 'Available';
      if (note) note.textContent = 'Selected: '+variantButton.dataset.variantName;
      if (addButton) {
        addButton.disabled=false;
        addButton.textContent = 'Add Selected Variant';
      }

      const variantImage = variantButton.dataset.variantImage;
      if (variantImage && imageWrap) {
        imageWrap.innerHTML = '<img src="'+receiptEscape(variantImage)+'" alt="'+receiptEscape(product.product_name+' '+variantButton.dataset.variantName)+'">';
      }
      return;
    }

    addLiveProductToCart(event.target.closest('[data-live-add-cart]'));
  });

  const barCards=barSection?.querySelector('.bar-menu-grid');
  let barCardSelectionGeneration=0;
  const openBarDrink=async(card)=>{
    if(!card)return;
    if(!window.leogoAuth?.isAuthenticated?.()||sessionStorage.getItem(barConsentKey)!=='accepted'){
      showBarConsent();
      barConsentStatus.textContent='Sign in and confirm that you are 18 or older to view Bar products.';
      return;
    }
    const selection=++barCardSelectionGeneration;
    const drink=card.dataset.barDrink||'all';
    // The latest tap wins, even if an earlier catalogue request completes later.
    if(!await loadBarProducts()||selection!==barCardSelectionGeneration)return;
    selectedMarketplaceSellerId='';
    selectedMarketplaceSellerName='';
    selectedMarketplaceCategory='alcoholic_leogo_bar';
    selectedBarDrink=drink;
    resetMarketplaceVisibleCount();
    renderLiveCatalogue();
    document.getElementById('live-product-catalogue')?.scrollIntoView({behavior:'smooth',block:'start'});
  };
  barCards?.addEventListener('click',event=>{void openBarDrink(event.target.closest('[data-bar-drink]'));});
  barCards?.addEventListener('keydown',event=>{
    if(!['Enter',' '].includes(event.key))return;
    const card=event.target.closest('[data-bar-drink]');
    if(!card)return;
    event.preventDefault();
    void openBarDrink(card);
  });

  marketplaceCategoryShortcuts?.addEventListener('click',(event)=>{
    const shortcut=event.target.closest('[data-marketplace-shortcut]');
    if(!shortcut) return;
    selectedMarketplaceSellerId='';
    selectedMarketplaceSellerName='';
    selectedMarketplaceCategory=shortcut.dataset.marketplaceShortcut||'all';
    marketplaceVisibleCount=Number.MAX_SAFE_INTEGER;
    renderLiveCatalogue();
    document.getElementById('live-product-catalogue')?.scrollIntoView({behavior:'smooth',block:'start'});
  });

  exploreCategoryGrid?.addEventListener('click', (event) => {
    const card = event.target.closest('[data-product-category-code]');
    if (!card) return;
    const code = card.dataset.productCategoryCode;
    if (code === 'alcoholic_leogo_bar') return;

    event.preventDefault();
    selectedMarketplaceSellerId='';
    selectedMarketplaceSellerName='';
    selectedMarketplaceCategory = code === 'marketplace' ? 'all' : code;
    resetMarketplaceVisibleCount();
    renderLiveCatalogue();
    document.getElementById('live-product-catalogue')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  });

  const openGeneralMarketplace = (event) => {
    event?.preventDefault?.();
    selectedMarketplaceSellerId='';
    selectedMarketplaceSellerName='';
    selectedMarketplaceCategory = 'all';
    resetMarketplaceVisibleCount();
    renderLiveCatalogue();
    document.getElementById('live-product-catalogue')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };

  const showMoreMarketplace = (event) => {
    event?.preventDefault?.();

    if (marketplaceVisibleCount > MARKETPLACE_BATCH_SIZE) {
      selectedMarketplaceSellerId='';
      selectedMarketplaceSellerName='';
      selectedMarketplaceCategory='all';
      resetMarketplaceVisibleCount();
      renderLiveCatalogue();
      document.getElementById('explore-leogo')?.scrollIntoView({ behavior:'smooth', block:'start' });
      return;
    }

    marketplaceVisibleCount = Number.MAX_SAFE_INTEGER;
    renderLiveCatalogue();
  };

  bindHomeSellerGrid(popularNearYouSellerGrid);
  bindHomeSellerGrid(featuredLocalSellerRow);
  showAllLiveProducts?.addEventListener('click', showMoreMarketplace);
  viewAllProductCategories?.addEventListener('click', toggleHomeCategories);
  personalSalesSeeMore?.addEventListener('click', openGeneralMarketplace);
  popularNearYouViewAll?.addEventListener('click', openGeneralMarketplace);
  featuredLocalSellersViewAll?.addEventListener('click', openGeneralMarketplace);
  quickDeliveryShopNow?.addEventListener('click', openGeneralMarketplace);
  quickDeliveryViewMarket?.addEventListener('click', openGeneralMarketplace);

  document.addEventListener('leogo:health-marketplace-updated',(event)=>{
    healthMarketplaceProducts=Array.isArray(event.detail?.products)?event.detail.products:[];
    renderLiveCatalogue();
  });
  document.addEventListener('leogo:authchange', () => {
    invalidateBarCatalogue();
    barCardSelectionGeneration++;
    if(!window.leogoAuth?.isAuthenticated?.()){
      barProducts=[];
      marketplaceProducts=marketplaceProducts.filter(p=>p.category_code!=='alcoholic_leogo_bar');
      sessionStorage.removeItem(barConsentKey);
      if(barSection)barSection.hidden=true;
      if(selectedMarketplaceCategory==='alcoholic_leogo_bar')selectedMarketplaceCategory='all';
    }
    loadMarketplaceProducts();
  });
  document.addEventListener('leogo:customer-data-refresh', () => {
    invalidateBarCatalogue();
    loadMarketplaceProducts();
  });
  window.setTimeout(loadMarketplaceProducts, 500);
  window.setTimeout(()=>{
    const existing=window.leogoHealthMarketplace?.getProducts?.();
    if(Array.isArray(existing)){
      healthMarketplaceProducts=existing;
      renderLiveCatalogue();
    }
  },900);

  const personalInterestModal = document.getElementById('personalInterestModal');
  const personalInterestForm = document.getElementById('personalInterestForm');
  const personalInterestListingId = document.getElementById('personalInterestListingId');
  const personalInterestItemSummary = document.getElementById('personalInterestItemSummary');
  const personalInterestName = document.getElementById('personalInterestName');
  const personalInterestPhone = document.getElementById('personalInterestPhone');
  const personalInterestMessage = document.getElementById('personalInterestMessage');
  const personalInterestStatus = document.getElementById('personalInterestStatus');

  const closePersonalInterest = () => {
    if (!personalInterestModal) return;
    personalInterestModal.classList.remove('is-open');
    personalInterestModal.setAttribute('aria-hidden','true');
    document.body.classList.remove('selling-modal-open');
  };

  const openPersonalInterest = (listingId) => {
    const listing=personalSaleListings.find((item)=>item.id===listingId);
    if(!listing) return;

    if(!window.leogoAuth?.isAuthenticated?.()){
      window.leogoAuth?.requireLogin?.('Please log in to send an interest request through LEOGO.');
      return;
    }

    const user=window.leogoAuth?.getUser?.();
    if(personalInterestListingId) personalInterestListingId.value=listing.id;
    if(personalInterestItemSummary) personalInterestItemSummary.innerHTML=
      '<strong>'+receiptEscape(listing.public_title || listing.item_name)+'</strong><span>'+money(listing.marked_price_kes)+'</span>';
    if(personalInterestName && !personalInterestName.value) personalInterestName.value=user?.user_metadata?.full_name || '';
    if(personalInterestPhone && !personalInterestPhone.value) personalInterestPhone.value=user?.user_metadata?.phone || '';
    if(personalInterestMessage) personalInterestMessage.value='';
    if(personalInterestStatus) personalInterestStatus.textContent='';

    personalInterestModal?.classList.add('is-open');
    personalInterestModal?.setAttribute('aria-hidden','false');
    document.body.classList.add('selling-modal-open');
    window.setTimeout(()=>personalInterestName?.focus(),50);
  };

  document.addEventListener('click',(event)=>{
    const button=event.target.closest?.('[data-personal-interest]');
    if(!button) return;
    event.preventDefault();
    openPersonalInterest(button.dataset.personalInterest);
  });

  personalInterestModal?.querySelectorAll('[data-close-personal-interest]').forEach((button)=>{
    button.addEventListener('click',closePersonalInterest);
  });
  document.addEventListener('keydown',(event)=>{
    if(event.key==='Escape' && personalInterestModal?.classList.contains('is-open')) closePersonalInterest();
  });

  personalInterestForm?.addEventListener('submit',async(event)=>{
    event.preventDefault();
    if(!personalInterestForm.reportValidity()) return;
    const client=window.leogoAuth?.client;
    const listingId=personalInterestListingId?.value;
    if(!client || !listingId){
      personalInterestStatus.textContent='This request could not be prepared. Refresh and try again.';
      return;
    }

    const button=personalInterestForm.querySelector('button[type="submit"]');
    const original=button?.textContent || 'Send Interest Through LEOGO';
    try{
      if(button){button.disabled=true;button.textContent='Sending…';}
      personalInterestStatus.textContent='Sending your interest securely through LEOGO…';
      const {error}=await client.rpc('customer_submit_personal_sale_interest',{
        p_listing_id:listingId,
        p_buyer_name:personalInterestName.value.trim(),
        p_buyer_phone:personalInterestPhone.value.trim(),
        p_message:personalInterestMessage.value.trim() || null
      });
      if(error) throw error;
      personalInterestStatus.textContent='✓ Interest sent. LEOGO Admin will coordinate contact between you and the item owner.';
      loadCustomerNotifications().catch(()=>{});
      window.setTimeout(closePersonalInterest,1800);
    }catch(error){
      personalInterestStatus.textContent=error?.message || 'Your interest request could not be sent. Please try again.';
    }finally{
      if(button){button.disabled=false;button.textContent=original;}
    }
  });

  const openNotifications = document.getElementById('openNotifications');
  const closeNotifications = document.getElementById('closeNotifications');
  const customerNotificationPanel = document.getElementById('customerNotificationPanel');
  const customerNotificationScrim = document.getElementById('customerNotificationScrim');
  const customerNotificationList = document.getElementById('customerNotificationList');
  const headerNotificationCount = document.getElementById('headerNotificationCount');
  const notificationUnreadText = document.getElementById('notificationUnreadText');
  const markAllNotificationsRead = document.getElementById('markAllNotificationsRead');
  let customerNotifications = [];

  const renderCustomerNotifications = () => {
    const unread = customerNotifications.filter((item)=>!item.read_at).length;
    if(headerNotificationCount) headerNotificationCount.textContent=String(unread);
    if(notificationUnreadText) notificationUnreadText.textContent=unread+' unread';
    if(!customerNotificationList) return;

    if(!window.leogoAuth?.isAuthenticated?.()){
      customerNotificationList.innerHTML='<div class="customer-notification-empty">Sign in to see your LEOGO notifications.</div>';
      return;
    }

    customerNotificationList.innerHTML=customerNotifications.length
      ? customerNotifications.map((item)=>'<article class="customer-notification-item'+(item.read_at?'':' unread')+'">'+
          '<button type="button" class="customer-notification-open" data-customer-notification-id="'+receiptEscape(item.id)+'">'+
            '<span class="customer-notification-icon">'+(item.read_at?'✓':'●')+'</span>'+
            '<span class="customer-notification-copy">'+
              '<strong>'+receiptEscape(item.title)+'</strong>'+
              '<span>'+receiptEscape(item.message)+'</span>'+
              '<small>'+new Date(item.created_at).toLocaleString('en-KE',{dateStyle:'medium',timeStyle:'short',timeZone:'Africa/Nairobi'})+'</small>'+
            '</span>'+
            (item.read_at?'':'<i aria-label="Unread"></i>')+
          '</button>'+
        '</article>').join('')
      : '<div class="customer-notification-empty">No notifications yet.</div>';
  };

  const loadCustomerNotifications = async () => {
    const client=window.leogoAuth?.client;
    if(!client || !window.leogoAuth?.isAuthenticated?.()){
      customerNotifications=[];
      renderCustomerNotifications();
      return;
    }
    const {data,error}=await client.from('customer_notifications')
      .select('id,notification_type,title,message,source_type,source_id,action_view,metadata,read_at,created_at')
      .order('created_at',{ascending:false})
      .limit(30);
    if(error){console.warn('Customer notifications could not load:',error);return;}
    customerNotifications=Array.isArray(data)?data:[];
    renderCustomerNotifications();
  };

  const closeCustomerNotifications = () => {
    customerNotificationPanel?.classList.remove('open');
    customerNotificationScrim?.classList.remove('open');
    if(customerNotificationPanel) customerNotificationPanel.hidden=true;
    if(customerNotificationScrim) customerNotificationScrim.hidden=true;
    openNotifications?.setAttribute('aria-expanded','false');
  };

  const showCustomerNotifications = async () => {
    if(!window.leogoAuth?.isAuthenticated?.()){
      window.leogoAuth?.requireLogin?.('Please log in to view your LEOGO notifications.');
      return;
    }
    await loadCustomerNotifications();
    if(customerNotificationPanel) customerNotificationPanel.hidden=false;
    if(customerNotificationScrim) customerNotificationScrim.hidden=false;
    requestAnimationFrame(()=>{
      customerNotificationPanel?.classList.add('open');
      customerNotificationScrim?.classList.add('open');
    });
    openNotifications?.setAttribute('aria-expanded','true');
  };

  openNotifications?.addEventListener('click',()=>{
    if(customerNotificationPanel?.hidden) showCustomerNotifications();
    else closeCustomerNotifications();
  });
  closeNotifications?.addEventListener('click',closeCustomerNotifications);
  customerNotificationScrim?.addEventListener('click',closeCustomerNotifications);

  customerNotificationList?.addEventListener('click',async(event)=>{
    const button=event.target.closest('[data-customer-notification-id]');
    if(!button) return;
    const item=customerNotifications.find((row)=>row.id===button.dataset.customerNotificationId);
    if(!item || item.read_at) return;
    const {error}=await window.leogoAuth.client.rpc('mark_customer_notification_read',{p_notification_id:item.id});
    if(!error) await loadCustomerNotifications();
  });

  markAllNotificationsRead?.addEventListener('click',async()=>{
    if(!window.leogoAuth?.isAuthenticated?.()) return;
    const {error}=await window.leogoAuth.client.rpc('mark_all_customer_notifications_read');
    if(!error) await loadCustomerNotifications();
  });

  document.addEventListener('leogo:authchange',()=>loadCustomerNotifications());
  window.setTimeout(loadCustomerNotifications,800);
  window.setInterval(()=>{ if(window.leogoAuth?.isAuthenticated?.()) loadCustomerNotifications(); },60000);

  cartShellItems?.addEventListener('click', (event) => {
    const button = event.target.closest('[data-cart-action]');
    const row = event.target.closest('[data-cart-item]');
    if (!button || !row) return;
    const index = testCart.findIndex((item) => item.id === row.dataset.cartItem);
    if (index < 0) return;
    if (button.dataset.cartAction === 'increase') {
      const maxStock = Number(testCart[index].stock || 0);
      if (!maxStock || testCart[index].quantity < maxStock) testCart[index].quantity += 1;
    }
    if (button.dataset.cartAction === 'decrease') {
      testCart[index].quantity -= 1;
      if (testCart[index].quantity <= 0) testCart.splice(index, 1);
    }
    if (button.dataset.cartAction === 'remove') testCart.splice(index, 1);
    saveTestCart();
    renderTestCart();
  });

  renderTestCart();

  const lppStorageKey = 'leogo_phase1_lipa_pole_pole';
  const lppDepositItem = document.getElementById('lppDepositItem');
  const lppDepositTotal = document.getElementById('lppDepositTotal');
  const lppDepositRequired = document.getElementById('lppDepositRequired');
  const lppDepositPeriod = document.getElementById('lppDepositPeriod');
  const lppDepositMessage = document.getElementById('lppDepositMessage');
  const lppDepositPaidCheck = document.getElementById('lppDepositPaidCheck');
  const lppRulesAccepted = document.getElementById('lppRulesAccepted');
  const lppDepositStatus = document.getElementById('lppDepositStatus');
  const lppAccountList = document.getElementById('lppAccountList');
  let lppPlans = [];
  try {
    const savedPlans = JSON.parse(localStorage.getItem(lppStorageKey) || '[]');
    lppPlans = Array.isArray(savedPlans) ? savedPlans : [];
  } catch {
    lppPlans = [];
  }
  lppPlans = lppPlans.map((plan) => {
    const maxDays = Number(plan.maxDays || sampleSellerPeriods[plan.itemId] || 30);
    const createdAt = plan.createdAt || plan.payments?.[0]?.submittedAt || new Date().toISOString();
    const deadline = plan.deadline || new Date(new Date(createdAt).getTime() + (maxDays * 86400000)).toISOString();
    return { ...plan, maxDays, createdAt, deadline };
  });
  const saveLppPlans = () => localStorage.setItem(lppStorageKey, JSON.stringify(lppPlans));
  const approvedLppTotal = (plan) => (plan.payments || []).filter((payment) => payment.status === 'approved').reduce((sum, payment) => sum + Number(payment.amount || 0), 0);
  const pendingLppTotal = (plan) => (plan.payments || []).filter((payment) => payment.status === 'pending').reduce((sum, payment) => sum + Number(payment.amount || 0), 0);

  const populateLppCartItems = () => {
    if (!lppDepositItem) return;
    const selected = lppDepositItem.value;
    lppDepositItem.innerHTML = '<option value="">Select an item from your cart</option>' + testCart.map((item) =>
      '<option value="' + receiptEscape(item.id) + '">' + receiptEscape(item.name) + ' — deposit ' + receiptEscape(money((item.deposit || 0) * item.quantity)) + ' · ' + receiptEscape(item.lppDays || 0) + ' days</option>'
    ).join('');
    if (testCart.some((item) => item.id === selected)) lppDepositItem.value = selected;
  };
  const updateLppDepositValues = () => {
    const item = testCart.find((entry) => entry.id === lppDepositItem?.value);
    if (lppDepositTotal) lppDepositTotal.textContent = item ? money(item.price * item.quantity) : 'KSh 0';
    if (lppDepositRequired) lppDepositRequired.textContent = item ? money((item.deposit || 0) * item.quantity) : 'KSh 0';
    if (lppDepositPeriod) lppDepositPeriod.textContent = item ? (item.lppDays + ' days') : 'Select item';
  };
  const openLppDepositForm = () => {
    populateLppCartItems();
    updateLppDepositValues();
    if (lppDepositStatus) lppDepositStatus.textContent = '';
  };
  lppDepositItem?.addEventListener('change', updateLppDepositValues);

  const formatLppDate = (value) => new Date(value).toLocaleDateString('en-KE', { year: 'numeric', month: 'short', day: 'numeric' });
  const lppDaysRemaining = (deadline) => Math.ceil((new Date(deadline).getTime() - Date.now()) / 86400000);
  renderLppAccounts = () => {
    const activeCount = lppPlans.length;
    const allApproved = lppPlans.reduce((sum, plan) => sum + approvedLppTotal(plan), 0);
    const allPending = lppPlans.reduce((sum, plan) => sum + pendingLppTotal(plan), 0);
    const allBalance = lppPlans.reduce((sum, plan) => sum + Math.max(0, Number(plan.total) - approvedLppTotal(plan)), 0);
    const setText = (id, value) => { const element = document.getElementById(id); if (element) element.textContent = value; };
    setText('lppDashboardCount', activeCount);
    setText('lppActiveAccounts', activeCount);
    setText('lppTotalApproved', money(allApproved));
    setText('lppTotalPending', money(allPending));
    setText('lppTotalBalance', money(allBalance));
    if (!lppAccountList) return;
    if (!lppPlans.length) {
      lppAccountList.innerHTML = '<div class="customer-empty-state compact"><span>🪙</span><h4>No Lipa Pole Pole account yet</h4><p>Select Lipa Pole Pole during checkout to submit a seller-set first deposit.</p><button type="button" data-customer-view="cart">Open Cart</button></div>';
      lppAccountList.querySelector('[data-customer-view="cart"]')?.addEventListener('click', () => showCustomerView('cart'));
      return;
    }
    lppAccountList.innerHTML = lppPlans.map((plan) => {
      const paid = approvedLppTotal(plan);
      const pending = pendingLppTotal(plan);
      const balance = Math.max(0, Number(plan.total) - paid);
      const progress = plan.total ? Math.min(100, (paid / Number(plan.total)) * 100) : 0;
      return `<article class="lpp-plan-card" data-lpp-plan="${receiptEscape(plan.id)}">
        <div class="lpp-plan-head"><div><span>${receiptEscape(plan.orderRef)}</span><h4>${receiptEscape(plan.itemName)}</h4><small>Seller-set deposit: ${receiptEscape(money(plan.depositRequired))}</small></div><b class="lpp-status">${plan.cancellation?.status === 'pending' ? 'CANCELLATION PENDING' : (plan.cancellation?.status === 'approved' ? 'CANCELLED' : (balance <= 0 ? 'PAID IN FULL' : (lppDaysRemaining(plan.deadline) < 0 ? 'PAYMENT OVERDUE' : (pending > 0 ? 'PENDING CONFIRMATION' : 'ACTIVE'))))}</b></div>
        <div class="lpp-plan-terms"><div><span>Maximum Period</span><strong>${receiptEscape(plan.maxDays)} days</strong></div><div><span>Payment Deadline</span><strong>${receiptEscape(formatLppDate(plan.deadline))}</strong></div><div><span>Time Remaining</span><strong>${balance <= 0 ? 'Completed' : (lppDaysRemaining(plan.deadline) >= 0 ? lppDaysRemaining(plan.deadline) + ' days' : Math.abs(lppDaysRemaining(plan.deadline)) + ' days overdue')}</strong></div></div>
        <div class="lpp-plan-money"><div><span>Total Amount</span><strong>${money(plan.total)}</strong></div><div><span>Deposit Paid</span><strong>${money(paid)}</strong></div><div><span>Total Paid</span><strong>${money(paid)}</strong></div><div><span>Total Balance</span><strong>${money(balance)}</strong></div></div>
        <div class="lpp-progress"><i style="width:${progress}%"></i></div>
        ${pending > 0 ? '<p class="lpp-pending-note">⏳ ' + money(pending) + ' submitted and waiting for Admin/Staff confirmation. Pending payments do not reduce the balance.</p>' : ''}
        <p class="lpp-collection-lock ${lppDaysRemaining(plan.deadline) < 0 && balance > 0 ? 'lpp-deadline-warning' : ''}">${balance <= 0 ? '✓ Full payment completed. Item collection can be released after final confirmation.' : (lppDaysRemaining(plan.deadline) < 0 ? '⚠ Deadline missed: subject to a '+lppOverdueRefundPercent().toLocaleString('en-KE')+'% refund deduction or a '+lppInterestPercent().toLocaleString('en-KE')+'% charge on the total payable amount.' : '🔒 Item collection remains locked until the full amount is paid and confirmed.')}</p>
        ${plan.cancellation?.status === 'pending' ? '<p class="lpp-cancellation-pending">Cancellation requested. Estimated refund: <strong>' + money(plan.cancellation.estimatedRefund) + '</strong> after a '+lppCancellationPercent().toLocaleString('en-KE')+'% deduction, subject to Admin/Staff confirmation and payment verification.</p>' : ''}
        <div class="lpp-plan-actions">
          <button type="button" data-lpp-pay="${receiptEscape(plan.id)}" ${balance <= 0 || plan.cancellation ? 'disabled' : ''}>Do Payment</button>
          <button class="lpp-cancel-button" type="button" data-lpp-cancel="${receiptEscape(plan.id)}" ${plan.cancellation || balance <= 0 ? 'disabled' : ''}>Cancel Lipa Pole Pole Order</button>
        </div>
        <form class="lpp-cancel-form" data-lpp-cancel-form="${receiptEscape(plan.id)}" hidden>
          <h5>Cancel Lipa Pole Pole Order</h5>
          <div class="lpp-refund-preview"><div><span>Submitted/approved payments</span><strong>${money(paid + pending)}</strong></div><div><span>${lppCancellationPercent().toLocaleString('en-KE')}% cancellation deduction</span><strong>− ${money(Math.round((paid + pending) * lppCancellationRate()))}</strong></div><div><span>Estimated refund</span><strong>${money(Math.round((paid + pending) * (1-lppCancellationRate())))}</strong></div></div>
          <label><span>Reason for cancellation</span><select name="reason" required><option value="">Select reason</option><option>Changed my mind</option><option>Unable to complete payments</option><option>Seller or item concern</option><option>Other reason</option></select></label>
          <label><span>Additional information <small>(optional)</small></span><textarea name="details" rows="3" placeholder="Explain the cancellation request"></textarea></label>
          <label class="payment-paid-check"><input name="acceptDeduction" type="checkbox"><span>I understand that an approved cancellation refund is subject to a ${lppCancellationPercent().toLocaleString('en-KE')}% deduction from verified payments.</span></label>
          <button type="submit">Submit Cancellation Request</button>
          <p class="payment-step-status" data-lpp-cancel-status></p>
        </form>
        <form class="lpp-topup-form" data-lpp-topup-form="${receiptEscape(plan.id)}" hidden>
          <label><span>Payment amount</span><input name="amount" type="number" min="1" max="${balance}" placeholder="Enter amount" required></label>
          <label><span>Paste M-Pesa message/reference</span><textarea name="message" rows="3" placeholder="Paste the complete payment message" required></textarea></label>
          <label class="payment-paid-check"><input name="paid" type="checkbox"><span>I have paid this amount and request Admin/Staff confirmation.</span></label>
          <button type="submit">Submit Payment for Confirmation</button>
          <p class="payment-step-status" data-lpp-topup-status></p>
        </form>
      </article>`;
    }).join('');
  };

  lppDepositForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    const item = testCart.find((entry) => entry.id === lppDepositItem?.value);
    if (!item) {
      lppDepositStatus.textContent = 'Select an eligible item from the cart.';
      return;
    }
    if (!lppDepositMessage.value.trim()) {
      lppDepositStatus.textContent = 'Paste the M-Pesa deposit message/reference.';
      return;
    }
    if (!lppDepositPaidCheck.checked) {
      lppDepositStatus.textContent = 'Tick “I have paid” before submitting.';
      return;
    }
    if (!lppRulesAccepted.checked) {
      lppDepositStatus.textContent = 'Read and accept the Lipa Pole Pole rules before submitting.';
      return;
    }
    const total = item.price * item.quantity;
    const depositRequired = (item.deposit || 0) * item.quantity;
    const reference = 'LPP-' + Date.now().toString().slice(-8);
    lppPlans.push({
      id: reference,
      orderRef: reference,
      itemId: item.id,
      itemName: item.name + (item.quantity > 1 ? ' × ' + item.quantity : ''),
      total,
      depositRequired,
      maxDays: item.lppDays,
      createdAt: new Date().toISOString(),
      deadline: new Date(Date.now() + (item.lppDays * 86400000)).toISOString(),
      rulesAccepted: true,
      payments: [{ id: 'PAY-' + Date.now(), amount: depositRequired, message: lppDepositMessage.value.trim(), type: 'deposit', status: 'pending', submittedAt: new Date().toISOString() }]
    });
    saveLppPlans();
    renderLppAccounts();
    lppDepositStatus.textContent = 'Deposit submitted. It is pending Admin/Staff confirmation.';
    selectedPaymentStatus.textContent = 'Deposit pending Admin confirmation';
    window.setTimeout(() => showCustomerView('lipapolepole'), 700);
  });

  lppAccountList?.addEventListener('click', (event) => {
    const payButton = event.target.closest('[data-lpp-pay]');
    if (payButton) {
      const form = lppAccountList.querySelector('[data-lpp-topup-form="' + payButton.dataset.lppPay + '"]');
      if (form) form.hidden = !form.hidden;
      return;
    }
    const cancelButton = event.target.closest('[data-lpp-cancel]');
    if (cancelButton) {
      const form = lppAccountList.querySelector('[data-lpp-cancel-form="' + cancelButton.dataset.lppCancel + '"]');
      if (form) form.hidden = !form.hidden;
    }
  });
  lppAccountList?.addEventListener('submit', (event) => {
    const form = event.target.closest('[data-lpp-topup-form]');
    if (!form) return;
    event.preventDefault();
    const plan = lppPlans.find((entry) => entry.id === form.dataset.lppTopupForm);
    const status = form.querySelector('[data-lpp-topup-status]');
    const amount = Number(form.elements.amount.value);
    const message = form.elements.message.value.trim();
    if (!plan || !amount || amount <= 0) {
      status.textContent = 'Enter a valid payment amount.';
      return;
    }
    if (amount > Math.max(0, plan.total - approvedLppTotal(plan))) {
      status.textContent = 'Payment cannot be higher than the outstanding balance.';
      return;
    }
    if (!message) {
      status.textContent = 'Paste the M-Pesa payment message/reference.';
      return;
    }
    if (!form.elements.paid.checked) {
      status.textContent = 'Tick “I have paid” before submitting.';
      return;
    }
    plan.payments.push({ id: 'PAY-' + Date.now(), amount, message, type: 'instalment', status: 'pending', submittedAt: new Date().toISOString() });
    saveLppPlans();
    renderLppAccounts();
  });
  lppAccountList?.addEventListener('submit', (event) => {
    const form = event.target.closest('[data-lpp-cancel-form]');
    if (!form) return;
    event.preventDefault();
    const plan = lppPlans.find((entry) => entry.id === form.dataset.lppCancelForm);
    const status = form.querySelector('[data-lpp-cancel-status]');
    if (!plan) return;
    const reason = form.elements.reason.value;
    if (!reason) {
      status.textContent = 'Select a reason for cancelling the order.';
      return;
    }
    if (!form.elements.acceptDeduction.checked) {
      status.textContent = 'Confirm that you understand the '+lppCancellationPercent().toLocaleString('en-KE')+'% cancellation deduction.';
      return;
    }
    const verifiedOrSubmitted = approvedLppTotal(plan) + pendingLppTotal(plan);
    plan.cancellation = {
      status: 'pending',
      reason,
      details: form.elements.details.value.trim(),
      requestedAt: new Date().toISOString(),
      paymentBase: verifiedOrSubmitted,
      deduction: Math.round(verifiedOrSubmitted * lppCancellationRate()),
      estimatedRefund: Math.round(verifiedOrSubmitted * (1-lppCancellationRate()))
    };
    saveLppPlans();
    renderLppAccounts();
  });
  renderLppAccounts();


  let customerMarketplaceOrders = [];
  const customerSortingTrackingByOrder = new Map();
  let customerDeliveryDurationsByProduct = new Map();
  let customerDeliveryEtaSettings = null;
  let customerActivityFilter = 'all';
  const customerOrderFormatDate = (value, withTime = true) => {
    if(!value) return '—';
    const date=new Date(value);
    if(Number.isNaN(date.getTime())) return '—';
    return new Intl.DateTimeFormat('en-KE',withTime
      ? {dateStyle:'medium',timeStyle:'short',timeZone:'Africa/Nairobi'}
      : {dateStyle:'medium',timeZone:'Africa/Nairobi'}).format(date);
  };
  const customerOrderStatusText = (status) => ({
    placed:'Order placed',
    accepted:'Health Partner accepted',
    preparing:'Health Partner preparing',
    ready_for_handover:'Ready for LEOGO handover',
    handed_to_leogo:'Handed to LEOGO',
    processing:'Seller preparing order',
    with_rider:'Delivery in progress',
    delivered:'Delivered',
    cancelled:'Cancelled'
  }[status] || String(status || '').replaceAll('_',' '));
  const customerPaymentText = (status) => ({
    awaiting_payment:'Reserved • awaiting payment',
    submitted:'Payment submitted — verifying',verified_paid:'Paid',cod_due:'COD — due on delivery',cod_paid:'Paid on delivery',rejected:'Payment rejected'
  }[status] || String(status || '').replaceAll('_',' '));
  const customerDeliveryStatusText = (status) => ({
    awaiting_assignment:'Awaiting Rider assignment',
    assigned:'Rider assigned',
    picked_up:'Picked up from Seller',
    arrived_sorting_center:'Arrived at LEOGO Sorting Center',
    sorting_received:'Order Received at LEOGO Sorting Center',
    ready_for_dispatch:'Ready for Dispatch',
    on_the_way:'On the way',
    delivered_to_pickup_station:'Delivered to Pickup Station — awaiting station receipt',
    ready_for_pickup:'Pickup Station received — Ready for Pickup',
    accepted:'Health Partner accepted',
    preparing:'Health Partner preparing',
    ready_for_handover:'Ready for LEOGO handover',
    handed_to_leogo:'Handed to LEOGO',
    delivered:'Delivered',
    failed:'Delivery issue',
    cancelled:'Cancelled'
  }[status] || String(status || '').replaceAll('_',' '));
  const customerAftersalesStatusText = (status) => ({
    submitted:'Submitted',
    in_review:'Under review',
    contacted:'Customer contacted',
    resolved:'Resolved',
    rejected:'Closed — not approved',
    cancelled:'Cancelled'
  }[status] || String(status || '').replaceAll('_',' '));

  const customerCodAmountToCollect=(order)=>{
    const due=Number(order?.external_amount_due_kes??order?.grand_total_kes??0);
    const feeAdvance=order?.cod_delivery_fee?.status==='verified'
      ? Math.min(due,Number(order?.cod_delivery_fee?.amount_kes??order?.delivery_fee_kes??0)):0;
    return Math.max(0,Math.round((due-feeAdvance)*100)/100);
  };
  const customerPointsOrderSummaryHtml=(order)=>{
    const points=Number(order?.reward_points_redeemed_kes||0);
    if(points<=0)return '';
    const due=Number(order?.external_amount_due_kes??Math.max(0,Number(order?.grand_total_kes||0)-points));
    const codVerified=order.payment_method==='cod' && order.cod_delivery_fee?.status==='verified';
    return '<div class="customer-order-points-summary"><span><small>LEOGO Points used</small><strong>'+money(points)+'</strong></span><span><small>Other payment amount</small><strong>'+money(due)+'</strong></span>'+
      (codVerified?'<span><small>Already paid upfront COD fees</small><strong>'+money(Math.min(due,Number((order.cod_delivery_fee?.amount_kes??order.delivery_fee_kes??0))))+'</strong></span><span><small>COD to collect at handover</small><strong>'+money(customerCodAmountToCollect(order))+'</strong></span>':'')+'</div>';
  };

  const customerOrderHistory = (order) => {
    const events = [];
    const add=(label,at,detail='')=>{ if(at) events.push({label,at,detail}); };
    add('Order placed',order.created_at,'Order '+order.order_reference+' was created.');
    if(Number(order.reward_points_redeemed_kes||0)>0){
      add('LEOGO Points applied',order.created_at,
        money(order.reward_points_redeemed_kes)+' in points reduced the other payment amount to '+money(order.external_amount_due_kes||0)+'.');
    }
    if(order.payment_verified_at){
      add('Payment verified',order.payment_verified_at,customerPaymentText(order.payment_status));
    }else if(order.payment_status==='submitted'){
      add('Payment submitted',order.created_at,'Payment is awaiting LEOGO verification.');
    }else if(order.payment_status==='cod_due'){
      add('Cash on Delivery selected',order.created_at,'Payment will be collected before customer handover.');
    }

    if(order.order_source==='health_medicine'){
      const provider=order.provider_name||'Health & Medicine Partner';
      add(provider+' accepted the order',order.provider_received_at,'The Health Partner accepted your order.');
      add(provider+' is preparing the order',order.preparing_at,'Your approved OTC / non-prescription items are being prepared.');
      add('Ready for LEOGO handover',order.ready_for_handover_at,'The Health Partner marked the order ready for LEOGO.');
      add('Handed to LEOGO',order.handed_to_leogo_at,'The Health Partner handed the order to LEOGO for onward delivery.');
    }

    (Array.isArray(order.seller_fulfilments)?order.seller_fulfilments:[]).forEach((seller)=>{
      const name=seller.seller_name||'Seller';
      add(name+' received the order',seller.received_at,'Seller accepted this order portion.');
      add(name+' packed & ready',seller.packed_ready_at,'Order portion prepared for Rider pickup.');
    });

    add('Rider assigned',order.delivery_assigned_at,order.rider_name?order.rider_name+' was assigned to the order.':'LEOGO Rider assigned.');
    add('Picked up from Seller',order.delivery_picked_up_at,'Rider collected the order from the Seller.');
    add('Arrived at LEOGO Sorting Center',order.arrived_sorting_center_at,'Rider arrived with the order at the Sorting Center.');
    add('Order Received at LEOGO Sorting Center',order.sorting_received_at,'LEOGO staff confirmed physical receipt.');
    add('Ready for Dispatch',order.ready_for_dispatch_at,'Order cleared for final delivery from the Sorting Center.');
    add('On the way to you',order.on_the_way_at,'Rider left the Sorting Center for final delivery.');
    add('Delivered',order.delivery_delivered_at||order.delivered_at,'Order delivery was completed.');
    const sortingEvents=customerSortingTrackingByOrder.get(order.id)||[];
    sortingEvents.forEach((event)=>{
      const destination=event.to_center||event.from_center||'';
      const manifest=event.shipment_tracking_number?' Shipment '+event.shipment_tracking_number+'.':'';
      const stages={
        seller_handover:['Parcel handed over for collection','Seller confirmed parcel handover.'],
        center_received:['Parcel received at '+(destination||'LEOGO Sorting Center'),'LEOGO staff confirmed physical receipt.'],
        sorted:['Parcel sorted for onward delivery','LEOGO staff prepared the parcel for the next stage.'],
        shipment_created:['Parcel packed into a consolidated shipment',''],
        shipment_dispatched:['Parcel dispatched from '+(event.from_center||'sorting center')+' to '+(event.to_center||'next center'),event.route_expected_at?'Approximate arrival at next center: '+new Intl.DateTimeFormat('en-KE',{day:'numeric',month:'short',year:'numeric',timeZone:'Africa/Nairobi'}).format(new Date(event.route_expected_at))+'.':''],
        shipment_received:['Parcel received at '+(destination||'next sorting center'),'LEOGO staff confirmed the shipment receipt.'],
        last_mile_assigned:['Assigned for last-mile delivery','Parcel was assigned for local delivery.'],
        out_for_delivery:['Out for delivery','The parcel is with the delivery agent.'],
        pickup_station_arrived:['Arrived at '+(event.pickup_station_name||'Pickup Station'),'Rider recorded arrival; the station must confirm physical receipt.'],
        pickup_station_received:['Received at '+(event.pickup_station_name||'Pickup Station'),'Pickup Station staff confirmed receipt with photo evidence.'],
        delivered:['Delivered to customer','Delivery was verified.']
      }[event.event_type];
      if(stages)add(stages[0],event.created_at,stages[1]+manifest);
    });
    return events.sort((a,b)=>new Date(a.at)-new Date(b.at));
  };

  const customerOrderEstimatedDate = (order) => {
    const items=Array.isArray(order?.items)?order.items:[];
    const international=items.some((item)=>{
      const duration=customerDeliveryDurationsByProduct.get(item.product_id);
      return duration?.seller_county&&order.county&&duration.seller_county.toLowerCase()!==String(order.county).toLowerCase();
    });
    const zone=international?'inter_county':(['cbd','estate','outside','pickup'].includes(order.delivery_zone)?order.delivery_zone:'outside');
    let minutes=0;
    for(const item of items){
      const duration=customerDeliveryDurationsByProduct.get(item.product_id);
      const configured=Number(duration?.zone_minutes?.[zone]||0);
      const legacy=international?Number(duration?.international_minutes||0):Number(duration?.local_minutes||0);
      minutes=Math.max(minutes,configured||legacy);
    }
    minutes=minutes||Number(customerDeliveryEtaSettings?.[zone]||0);
    if(!minutes||!order.created_at)return '';
    let estimate=new Date(new Date(order.created_at).getTime()+minutes*60000);
    const sortingEvents=customerSortingTrackingByOrder.get(order.id)||[];
    const lastDispatch=[...sortingEvents].reverse().find((event)=>event.event_type==='shipment_dispatched'&&event.route_expected_at);
    const receivedAfterDispatch=lastDispatch&&sortingEvents.some((event)=>event.event_type==='shipment_received'&&event.shipment_tracking_number===lastDispatch.shipment_tracking_number&&new Date(event.created_at)>=new Date(lastDispatch.created_at));
    if(lastDispatch&&!receivedAfterDispatch&&new Date(lastDispatch.route_expected_at)>estimate)estimate=new Date(lastDispatch.route_expected_at);
    return new Intl.DateTimeFormat('en-KE',{day:'numeric',month:'short',year:'numeric',timeZone:'Africa/Nairobi'}).format(estimate);
  };

  const customerOrderTimelineHtml = (order,compact=false) => {
    const events=customerOrderHistory(order);
    if(!events.length) return '';
    const visible=compact?events.slice(-4):events;
    return '<div class="customer-order-history '+(compact?'compact':'')+'">'+
      (customerOrderEstimatedDate(order)?'<div class="customer-order-estimate"><strong>Approximate delivery</strong><span>'+receiptEscape(customerOrderEstimatedDate(order))+'</span><small>Based on the seller’s configured delivery time and the delivery area.</small></div>':'')+
      visible.map((event,index)=>'<div class="customer-order-history-event done">'+
        '<i></i><div><strong>'+receiptEscape(event.label)+'</strong>'+
        '<small>'+receiptEscape(customerOrderFormatDate(event.at))+'</small>'+
        (!compact&&event.detail?'<span>'+receiptEscape(event.detail)+'</span>':'')+
        '</div></div>').join('')+
      '</div>';
  };

  const customerReviewStars = (rating) => '★'.repeat(Number(rating||0))+'☆'.repeat(Math.max(0,5-Number(rating||0)));
  const productReviewStatusText = (status) => ({
    submitted:'Pending Admin approval',
    approved:'Approved · Public on product',
    rejected:'Not published'
  }[status]||'Not reviewed');

  const orderHasProductReviews = (order) =>
    (Array.isArray(order?.items)?order.items:[]).some((item)=>item.review);

  const customerReviewBoxHtml = (order) => {
    const items=Array.isArray(order.items)?order.items:[];
    return '<div class="customer-order-review-box customer-product-review-box" data-order-review-box hidden>'+
      '<div class="customer-product-review-intro"><strong>Review purchased products</strong><span>Each product is reviewed separately. Reviews are sent to LEOGO Admin and appear publicly only after approval.</span></div>'+
      (items.length?items.map((item)=>{
        const review=item.review||null;
        const options=[5,4,3,2,1].map((rating)=>'<option value="'+rating+'" '+(Number(review?.rating)===rating?'selected':'')+'>'+rating+' / 5 — '+customerReviewStars(rating)+'</option>').join('');
        const status=review?.moderation_status||null;
        const statusHtml=review
          ? '<div class="customer-product-review-state status-'+receiptEscape(status)+'"><strong>'+receiptEscape(productReviewStatusText(status))+'</strong>'+
              (status==='rejected'&&review.admin_notes?'<span>Admin note: '+receiptEscape(review.admin_notes)+'</span>':'')+
              (status==='approved'?'<span>Your rating is included in this product’s public rating.</span>':'')+
              (status==='submitted'?'<span>LEOGO Admin will review this before it appears publicly.</span>':'')+
            '</div>'
          : '<div class="customer-product-review-state"><strong>Not reviewed yet</strong><span>Only verified purchases can be reviewed.</span></div>';
        return '<form data-product-review-form data-order-item-id="'+receiptEscape(item.order_item_id||'')+'" class="customer-product-review-form">'+
          '<div class="customer-product-review-product"><strong>'+receiptEscape(item.product_name)+'</strong>'+
            (item.variant_name?'<span>Variant: '+receiptEscape(item.variant_name)+'</span>':'')+
            '<small>Verified purchase · '+receiptEscape(order.order_reference)+'</small></div>'+
          statusHtml+
          '<label><span>Your rating</span><select name="rating" required>'+options+'</select></label>'+
          '<label><span>Product review <small>(optional)</small></span><textarea name="comment" maxlength="1500" rows="3" placeholder="What did you think about this product?">'+receiptEscape(review?.comment||'')+'</textarea></label>'+
          (review?.moderation_status==='approved'?'<p class="customer-review-edit-note">Editing an approved review sends the updated version back to Admin for approval.</p>':'')+
          '<button type="submit">'+(review?'Update Product Review':'Submit Product Review')+'</button>'+
          '<div class="customer-order-action-status" data-review-status></div>'+
        '</form>';
      }).join(''):'<p>No reviewable product items were found in this order.</p>')+
    '</div>';
  };

  const renderCustomerAftersalesCases = () => {
    const container=document.getElementById('customerAftersalesCaseList');
    if(!container) return;
    const cases=customerMarketplaceOrders
      .flatMap(order=>(Array.isArray(order.aftersales_cases)?order.aftersales_cases:order.aftersales_case?[order.aftersales_case]:[]).map(item=>({order,case:item})))
      .sort((a,b)=>new Date(b.case.created_at||0)-new Date(a.case.created_at||0));

    if(!cases.length){
      container.innerHTML='<div class="customer-dashboard-order-empty">No Aftersales cases yet.</div>';
      return;
    }

    container.innerHTML=cases.map(({order,case:item})=>
      '<article class="customer-aftersales-case-card" data-aftersales-case-reference="'+receiptEscape(item.case_reference)+'">'+
        '<div class="customer-aftersales-case-top"><div><small>CASE</small><strong>'+receiptEscape(item.case_reference)+'</strong><span>Order '+receiptEscape(order.order_reference)+'</span></div>'+
          '<b class="status-'+receiptEscape(item.status)+'">'+receiptEscape(customerAftersalesStatusText(item.status))+'</b></div>'+
        '<div class="customer-aftersales-case-grid">'+
          '<div><small>Purchased item</small><strong>'+receiptEscape(item.product_name||'Purchased item')+'</strong></div>'+
          '<div><small>Issue</small><strong>'+receiptEscape(String(item.issue_type||'').replaceAll('_',' '))+'</strong></div>'+
          '<div><small>Preferred solution</small><strong>'+receiptEscape(String(item.preferred_solution||'').replaceAll('_',' '))+'</strong></div>'+
          '<div><small>Submitted</small><strong>'+receiptEscape(customerOrderFormatDate(item.created_at))+'</strong></div>'+
          '<div><small>Last updated</small><strong>'+receiptEscape(customerOrderFormatDate(item.updated_at||item.created_at))+'</strong></div>'+
        '</div>'+
        '<div class="customer-aftersales-case-details"><small>Your explanation</small><p>'+receiptEscape(item.details||'—')+'</p></div>'+
        (item.admin_notes?'<div class="customer-aftersales-admin-note"><small>LEOGO Customer Care update</small><p>'+receiptEscape(item.admin_notes)+'</p></div>':'')+
        (item.status==='resolved'&&item.resolved_at?'<div class="customer-aftersales-resolved">✓ Resolved '+receiptEscape(customerOrderFormatDate(item.resolved_at))+'</div>':'')+
        (()=>{const updates=window.leogoAftersalesActivityByCase?.get(item.case_reference)||[];
          if(!updates.length)return '<p class="customer-aftersales-history-note">Full case activity will appear here when available.</p>';
          return '<details class="customer-aftersales-activity-timeline"><summary>Aftersales Activity History ('+updates.length+' updates)</summary><ol>'+
            updates.map(event=>'<li><small>'+receiptEscape(customerOrderFormatDate(event.created_at))+' · '+receiptEscape(String(event.actor_role||'LEOGO').replaceAll('_',' '))+'</small><strong>'+receiptEscape(String(event.event_type||'Case update').replaceAll('_',' '))+'</strong>'+(event.comment?'<p>'+receiptEscape(event.comment)+'</p>':'')+'</li>').join('')+'</ol></details>';
        })()+
      '</article>'
    ).join('');
  };

  document.addEventListener('leogo:customer-aftersales-activity-loaded',renderCustomerAftersalesCases);
  const populateCustomerAftersalesOrders = () => {
    const select=document.getElementById('aftersalesOrderId');
    if(!select) return;
    const current=select.value;
    const delivered=customerMarketplaceOrders.filter((order)=>order.order_status==='delivered'&&order.order_source!=='health_medicine');
    select.innerHTML='<option value="">Select a delivered order</option>'+delivered.map((order)=>
      '<option value="'+receiptEscape(order.id)+'">'+receiptEscape(order.order_reference)+' · '+receiptEscape(customerOrderFormatDate(order.delivered_at||order.delivery_delivered_at||order.created_at))+'</option>'
    ).join('');
    if(current&&delivered.some((order)=>order.id===current)) select.value=current;
  };

  const renderCustomerDashboardOrders = () => {
    const container=document.getElementById('customerDashboardOrders');
    if(!container) return;
    const rows=customerMarketplaceOrders.slice(0,3);
    if(!rows.length){
      container.innerHTML='<div class="customer-dashboard-order-empty">Your latest product orders will appear here.</div>';
      return;
    }
    container.innerHTML=rows.map((order)=>{
      const completed=order.order_status==='delivered';
      return '<article class="customer-dashboard-order-card">'+
        '<div class="customer-dashboard-order-top"><div><small>ORDER</small><strong>'+receiptEscape(order.order_reference)+'</strong><span>'+receiptEscape(customerOrderFormatDate(order.created_at))+'</span></div>'+
        '<b class="'+(completed?'complete':'active')+'">'+receiptEscape(customerDeliveryStatusText(order.delivery_status||order.order_status))+'</b></div>'+
        customerOrderTimelineHtml(order,true)+
        '<div class="customer-dashboard-order-bottom"><strong>'+receiptEscape(money(order.grand_total_kes))+'</strong><div>'+
          '<button type="button" data-view-order-history="'+receiptEscape(order.id)+'">View History</button>'+
          (completed&&order.order_source!=='health_medicine'?'<button type="button" data-review-order="'+receiptEscape(order.id)+'">'+(orderHasProductReviews(order)?'Product Reviews':'Review Products')+'</button><button type="button" class="secondary" data-aftersales-order="'+receiptEscape(order.id)+'">'+(order.aftersales_case?'Aftersales':'Aftersales')+'</button>':'')+
        '</div></div>'+
      '</article>';
    }).join('');
  };

  let customerOrderLoadPromise = null;
  const renderCustomerMarketplaceOrders = () => {
    const container = document.getElementById('customerMarketplaceOrders');
    const empty = document.getElementById('customerActivityEmpty');

    const active = customerMarketplaceOrders.filter(o=>!['delivered','cancelled'].includes(o.order_status)).length;
    const openAftersales=customerMarketplaceOrders.flatMap(order=>Array.isArray(order.aftersales_cases)?order.aftersales_cases:order.aftersales_case?[order.aftersales_case]:[]).filter(item=>['submitted','in_review','contacted'].includes(item.status)).length;
    const latest = customerMarketplaceOrders[0] || null;
    const ac=document.getElementById('customerActiveOrderCount');
    if(ac) ac.textContent=active;
    const at=document.getElementById('customerActiveOrderText');
    if(at) at.textContent=active
      ? active+' order(s) in progress'
      : latest
        ? 'Latest: '+customerDeliveryStatusText(latest.delivery_status||latest.order_status)
        : 'No active orders';
    const pc=document.getElementById('customerProductOrderCount');
    if(pc) pc.textContent=customerMarketplaceOrders.length;
    renderCustomerServiceRequests();
    const afc=document.getElementById('customerAftersalesCount');
    if(afc) afc.textContent=openAftersales;
    const aft=document.getElementById('customerAftersalesText');
    if(aft) aft.textContent=openAftersales?openAftersales+' case(s) open':'No open cases';

    renderCustomerDashboardOrders();
    populateCustomerAftersalesOrders();
    renderCustomerAftersalesCases();

    if (!container) return;
    let rows = customerMarketplaceOrders;
    if (customerActivityFilter === 'active') rows = rows.filter(o => !['delivered','cancelled'].includes(o.order_status));
    if (customerActivityFilter === 'completed') rows = rows.filter(o => o.order_status === 'delivered');
    if (customerActivityFilter === 'cancelled') rows = rows.filter(o => o.order_status === 'cancelled');
    if (['services','transport'].includes(customerActivityFilter)) rows = [];
    if (customerActivityFilter === 'products') rows = customerMarketplaceOrders;

    container.innerHTML = rows.map(order => {
      const orderItems=Array.isArray(order.items)?order.items:[];
      const items=orderItems.map(i=>'<li>'+receiptEscape(i.product_name)+(i.variant_name?' — <b>'+receiptEscape(i.variant_name)+'</b>':'')+' × '+Number(i.quantity)+' <strong>'+money(i.line_total_kes)+'</strong></li>').join('');
      const sellers=order.order_source==='health_medicine'
        ? '<span>'+receiptEscape(order.provider_name||'Health & Medicine Partner')+' — <b>'+receiptEscape(customerOrderStatusText(order.order_status))+'</b></span>'
        : (Array.isArray(order.seller_fulfilments)?order.seller_fulfilments:[]).map(s=>'<span>'+receiptEscape(s.seller_name)+' — <b>'+receiptEscape(String(s.fulfilment_status).replaceAll('_',' '))+'</b></span>').join('');
      const rider = order.order_source==='health_medicine'
        ? '<div class="customer-order-delivery"><span><small>Health Partner</small><strong>'+receiptEscape(order.provider_name||'Health & Medicine Partner')+'</strong></span><span><small>Order status</small><strong>'+receiptEscape(customerOrderStatusText(order.order_status))+'</strong></span></div>'
        : order.rider_name ? '<div class="customer-order-delivery"><span><small>LEOGO Rider</small><strong>'+receiptEscape(order.rider_name)+'</strong></span><span><small>Delivery status</small><strong>'+receiptEscape(customerDeliveryStatusText(order.delivery_status||'awaiting_assignment'))+'</strong></span></div>' : '<div class="customer-order-delivery"><span><small>LEOGO Rider</small><strong>Awaiting assignment</strong></span><span><small>Delivery status</small><strong>'+receiptEscape(customerDeliveryStatusText(order.delivery_status||'awaiting_assignment'))+'</strong></span></div>';
      const firstItem=orderItems[0];
      const itemSummary=firstItem
        ? receiptEscape(firstItem.product_name)+(firstItem.variant_name?' · '+receiptEscape(firstItem.variant_name):'')+' × '+Number(firstItem.quantity)+(orderItems.length>1?' · +'+(orderItems.length-1)+' more':'')
        : 'Order items';
      const completed=order.order_status==='delivered';
      const fee=order.order_source==='health_medicine'?null:order.cod_delivery_fee;
      const feeStatus=fee?.status||'not_required';
      const orderDestination=order.marketplace_payment_destination||marketplacePaymentDestination;
      const codAccountNumber=window.leogoPayments?.paymentNumber(orderDestination)||'';
      const codAccountType=window.leogoPayments?.typeLabel(orderDestination)||'LEOGO order account';
      const codAccountInfo=codAccountNumber
        ? '<p>Pay to '+receiptEscape(codAccountType)+': <strong>'+receiptEscape(codAccountNumber)+'</strong>. Use only this Admin-assigned account.</p>'
        : '<p>Ask LEOGO Customer Care for the official order-payment Till or Paybill before sending money.</p>';
      const feeForm=['awaiting_payment','rejected'].includes(feeStatus)
        ? '<form class="cod-fee-activity-form" data-cod-fee-form data-cod-order-id="'+receiptEscape(order.id)+'">'+
            '<strong>Pay '+money(fee.amount_kes)+' service + delivery fees before dispatch</strong>'+codAccountInfo+
            (feeStatus==='rejected'?'<p>Earlier payment proof rejected: '+receiptEscape(fee.review_notes||'Please submit a valid payment reference.')+'</p>':'')+
            '<label>Payment reference<textarea name="cod_fee_reference" rows="2" minlength="8" maxlength="600" required placeholder="Paste confirmed M-Pesa message"></textarea></label>'+
            '<button type="submit">Submit fee for Admin verification</button><p data-cod-fee-feedback role="status"></p></form>'
        : feeStatus==='submitted'
          ? '<div class="cod-fee-activity-status">Upfront COD fee reference received. Awaiting LEOGO Admin verification before dispatch.</div>'
          : feeStatus==='verified'
            ? '<div class="cod-fee-activity-status">✓ COD service and delivery fees verified — dispatch permitted when Seller is ready.</div>'
            : '';
      const paymentCorrectionForm=order.order_source!=='health_medicine'&&['till','paybill'].includes(order.payment_method)&&['submitted','rejected'].includes(order.payment_status)&&['placed','processing'].includes(order.order_status)
        ? '<form class="cod-fee-activity-form" data-marketplace-payment-correction data-order-id="'+receiptEscape(order.id)+'"><strong>'+ (order.payment_status==='rejected'?'Correct rejected payment proof':'Correct submitted payment proof')+'</strong><p>Use the reference from your original payment. Do not pay again just to correct a reference.</p><label>Official payment reference or confirmation<textarea name="payment_reference" rows="2" minlength="6" maxlength="600" required></textarea></label><button type="submit">Submit corrected reference</button><p data-payment-correction-feedback role="status"></p></form>':'';
      const healthOrder=order.order_source==='health_medicine';
      const healthReceiptOpen=healthOrder&&order.reservation_key&&(['awaiting_payment','rejected'].includes(order.payment_status)||order.cod_delivery_fee_status==='rejected')&&Number(order.payment_method==='cod'?order.delivery_fee_kes:order.grand_total_kes)>0;
      const healthExpired=order.order_status==='cancelled'||(order.reservation_expires_at&&new Date(order.reservation_expires_at)<=new Date());
      const hDest=order.payment_destination||{};
      const healthPaymentForm=healthReceiptOpen?'<form class="cod-fee-activity-form" data-health-receipt="'+receiptEscape(order.id)+'"><strong>'+ (healthExpired?'Reservation closed • report payment already sent':'Reserved until '+receiptEscape(customerOrderFormatDate(order.reservation_expires_at)))+'</strong><p>'+ (healthExpired?'Do not pay. If you already paid, report the original receipt for refund review.':'Pay '+money(order.payment_method==='cod'?order.delivery_fee_kes:order.grand_total_kes)+' to '+receiptEscape(hDest.account_type==='mpesa_paybill'?'Paybill':'Till')+' '+receiptEscape(hDest.number||'')+(hDest.account_number?' / account '+receiptEscape(hDest.account_number):'')+'. Use only this reserved payment destination.')+'</p><label>Original M-Pesa reference or message<textarea name="payment_reference" required minlength="6" maxlength="1000"></textarea></label><button type="submit">Submit payment for verification</button><p data-health-receipt-status role="status"></p></form>':'';
      const canConfirmHealth=healthOrder&&order.order_status==='handed_to_leogo'&&order.health_dispatch_state==='proof_recorded'&&['verified_paid','cod_paid'].includes(order.payment_status);
      const canCancelHealth=healthOrder&&['placed','accepted','preparing','ready_for_handover'].includes(order.order_status)&&!order.health_cancel_requested_at&&order.health_dispatch_state==='not_dispatched';
      const healthDetails=healthOrder?'<div class="cod-fee-activity-status">Health delivery: '+receiptEscape(String(order.health_dispatch_state||'not_dispatched').replaceAll('_',' '))+(order.health_tracking_reference?' · Tracking '+receiptEscape(order.health_tracking_reference):'')+(order.health_cancel_requested_at?' · Cancellation requested':'')+(order.health_refund_status==='pending'?' · Refund pending reconciliation: '+money(order.health_refund_due_kes):order.health_refund_status==='recorded'?' · Refund recorded by Admin':'')+'</div><p data-health-customer-feedback role="status"></p>':'';
      const actionButtons=(canConfirmHealth?'<button type="button" data-health-confirm-receipt="'+receiptEscape(order.id)+'">Confirm Health Order Received</button>':'')+(canCancelHealth?'<button type="button" class="secondary" data-health-cancel-request="'+receiptEscape(order.id)+'">Request Cancellation</button>':'')+
        '<button type="button" class="customer-order-update-toggle" data-toggle-order-updates="'+receiptEscape(order.id)+'" aria-expanded="false">View Order Updates <span>⌄</span></button>'+
        (completed&&order.order_source!=='health_medicine'?'<button type="button" data-review-order="'+receiptEscape(order.id)+'">'+(orderHasProductReviews(order)?'Product Reviews':'Review Products')+'</button>'+
          '<button type="button" class="secondary" data-aftersales-order="'+receiptEscape(order.id)+'">'+(order.aftersales_case?'Aftersales · '+receiptEscape(customerAftersalesStatusText(order.aftersales_case.status)):'Apply for Aftersales')+'</button>':'');

      return '<article class="customer-order-card customer-order-card-compact" data-customer-order-id="'+receiptEscape(order.id)+'">'+
        '<header><div><strong>'+receiptEscape(order.order_reference)+'</strong><small>'+customerOrderFormatDate(order.created_at)+'</small></div><div><b>'+receiptEscape(customerOrderStatusText(order.order_status))+'</b><small>'+receiptEscape(customerPaymentText(order.payment_status))+'</small></div></header>'+
        '<div class="customer-order-compact-body"><div><small>ITEM</small><strong>'+itemSummary+'</strong></div><div><small>TOTAL</small><strong>'+money(order.grand_total_kes)+'</strong>'+(Number(order.reward_points_redeemed_kes||0)>0?'<span>'+money(order.reward_points_redeemed_kes)+' points · '+money(order.external_amount_due_kes)+' other payment</span>':'')+'</div></div>'+
        '<div class="customer-order-compact-actions">'+actionButtons+'</div>'+healthDetails+
        '<div class="customer-order-expanded" data-order-expanded hidden>'+
          '<div class="customer-order-expanded-head"><span>ORDER DETAILS & UPDATES</span><small>'+customerOrderHistory(order).length+' updates</small></div>'+
          '<ul>'+items+'</ul>'+feeForm+paymentCorrectionForm+healthPaymentForm+customerPointsOrderSummaryHtml(order)+'<div class="customer-order-sellers">'+sellers+'</div>'+rider+
          '<div class="customer-order-history-wrap"><div class="customer-order-history-title"><span>ORDER HISTORY</span><strong>'+customerOrderHistory(order).length+' updates</strong></div>'+customerOrderTimelineHtml(order,false)+'</div>'+
          (completed&&order.order_source!=='health_medicine' ? customerReviewBoxHtml(order) : '')+
        '</div>'+
      '</article>';
    }).join('');
    if (empty) empty.hidden = rows.length > 0 || filteredCustomerServiceRequests().length > 0;
  };

  async function loadCustomerMarketplaceOrders(){
    if(customerOrderLoadPromise) return customerOrderLoadPromise;
    customerOrderLoadPromise=(async()=>{
      const auth=window.leogoAuth;
      const client=auth?.client;
      if(!client) return;

      let user=auth.getUser?.()||null;
      if(!user){
        const sessionResult=await client.auth.getSession();
        user=sessionResult.data?.session?.user||null;
      }
      if(!user){
        customerMarketplaceOrders=[];
        renderCustomerMarketplaceOrders();
      renderCustomerTransportRequests();
        return;
      }

      const [marketResult,healthResult,codFeeResult,destinationsResult,aftersalesCasesResult]=await Promise.all([
        client.rpc('customer_list_marketplace_orders_v3'),
        client.rpc('customer_list_health_medicine_orders'),
        codFeeStatusRpcUnavailable?Promise.resolve({data:[],error:null}):client.rpc('customer_list_cod_delivery_fee_status'),
        Promise.resolve(client.rpc('customer_list_marketplace_payment_destinations')).catch(()=>({data:[],error:true})),
        Promise.resolve(client.rpc('customer_list_marketplace_aftersales_cases')).catch(()=>({data:[],error:true}))
      ]);
      if(codFeeResult.error && (codFeeResult.error.code==='PGRST202'||codFeeResult.error.status===404))codFeeStatusRpcUnavailable=true;
      const error=marketResult.error||healthResult.error;
      if(error){
        console.error('LEOGO customer orders could not load:',error.message||error);
        const empty=document.getElementById('customerActivityEmpty');
        if(empty && !customerMarketplaceOrders.length){
          const title=document.getElementById('activityEmptyTitle');
          const text=document.getElementById('activityEmptyText');
          if(title) title.textContent='Orders could not refresh';
          if(text) text.textContent='Your order history is safe. Check your connection and reopen My Activity to try again.';
          empty.hidden=false;
        }
        return;
      }
      // On the old backend the fee-status RPC does not exist; treat that as no
      // order-first feature rather than interrupting existing customer orders.
      const feeStates=new Map((Array.isArray(codFeeResult.data)?codFeeResult.data:[]).map(item=>[item.order_id,item]));
      if(!marketplacePaymentDestination && [...feeStates.values()].some(item=>['awaiting_payment','rejected'].includes(item.status)) && window.leogoPayments){
        const {data:feeAccount}=await window.leogoPayments.getDestination('marketplace_orders');
        marketplacePaymentDestination=feeAccount||null;
      }
      const paymentDestinations=new Map((Array.isArray(destinationsResult.data)?destinationsResult.data:[]).map(d=>[d.order_id,d.destination]));
      const allAftersales=Array.isArray(aftersalesCasesResult.data)&&!aftersalesCasesResult.error?aftersalesCasesResult.data:null;
      const marketRows=(Array.isArray(marketResult.data)?marketResult.data:[]).map((row)=>({
        ...row,order_source:row.order_source||'marketplace',
        cod_delivery_fee:feeStates.get(row.id)||null,
        marketplace_payment_destination:paymentDestinations.get(row.id)||null,
        aftersales_cases:allAftersales?allAftersales.filter(item=>item.order_id===row.id):row.aftersales_case?[row.aftersales_case]:[]
      }));
      const healthRows=(Array.isArray(healthResult.data)?healthResult.data:[]).map((row)=>({
        ...row,
        order_source:'health_medicine',
        delivery_status:row.order_status,
        seller_fulfilments:[],
        items:(Array.isArray(row.items)?row.items:[]).map((item)=>({...item,order_item_id:item.id}))
      }));
      try{
        const [durationsResult,etaResult]=await Promise.all([client.rpc('public_product_delivery_durations'),client.rpc('public_delivery_eta_settings')]);
        if(!durationsResult.error)customerDeliveryDurationsByProduct=new Map((Array.isArray(durationsResult.data)?durationsResult.data:[]).map(row=>[row.product_id,row]));
        if(!etaResult.error)customerDeliveryEtaSettings=etaResult.data||null;
      }catch(_deliveryEstimateUnavailable){}
      customerSortingTrackingByOrder.clear();
      await Promise.all(marketRows.slice(0,50).map(async(order)=>{
        try{
          const {data,error}=await client.rpc('customer_list_sorting_order_tracking',{p_order_id:order.id});
          if(!error&&Array.isArray(data?.events))customerSortingTrackingByOrder.set(order.id,data.events.filter(event=>event.verified));
        }catch(_sortingTrackingUnavailable){}
      }));
      customerMarketplaceOrders=[...marketRows,...healthRows].sort((a,b)=>new Date(b.created_at||0)-new Date(a.created_at||0));
      renderCustomerMarketplaceOrders();
    })().finally(()=>{customerOrderLoadPromise=null;});
    return customerOrderLoadPromise;
  }

  const refreshCustomerOrdersSoon=()=>window.setTimeout(()=>loadCustomerMarketplaceOrders(),40);
  document.addEventListener('leogo:authchange',refreshCustomerOrdersSoon);
  document.addEventListener('leogo:customer-data-refresh',refreshCustomerOrdersSoon);
  window.addEventListener('leogo:healthordersrefresh',refreshCustomerOrdersSoon);
  document.addEventListener('click',(event)=>{
    if(event.target.closest?.('[data-customer-view="dashboard"],[data-open-customer-view="dashboard"],[data-customer-view="orders"],[data-open-customer-view="orders"]')){
      refreshCustomerOrdersSoon();
      window.setTimeout(()=>{loadCustomerServiceRequests();loadCustomerTransportRequests();},45);
    }
  });
  window.addEventListener('focus',()=>{ if(window.leogoAuth?.getUser?.()) loadCustomerMarketplaceOrders(); });
  document.addEventListener('visibilitychange',()=>{
    if(document.visibilityState==='visible' && window.leogoAuth?.getUser?.()) loadCustomerMarketplaceOrders();
  });
  window.setTimeout(loadCustomerMarketplaceOrders,500);

  const showCustomerOrderInActivity = (orderId,{review=false,updates=false}={}) => {
    customerActivityFilter='all';
    activityFilterButtons?.forEach((button)=>{
      const selected=button.dataset.activityFilter==='all';
      button.classList.toggle('active',selected);
      button.setAttribute('aria-pressed',String(selected));
    });
    renderCustomerMarketplaceOrders();
    openCustomerShell('orders');
    window.setTimeout(()=>{
      const card=[...document.querySelectorAll('[data-customer-order-id]')].find((item)=>item.dataset.customerOrderId===orderId);
      if(!card) return;
      card.scrollIntoView({behavior:'smooth',block:'start'});
      if(review||updates){
        const expanded=card.querySelector('[data-order-expanded]');
        const toggle=card.querySelector('[data-toggle-order-updates]');
        if(expanded) expanded.hidden=false;
        if(toggle){
          toggle.setAttribute('aria-expanded','true');
          toggle.innerHTML='Hide Order Updates <span>⌃</span>';
        }
      }
      if(review){
        const box=card.querySelector('[data-order-review-box]');
        if(box){box.hidden=false;box.querySelector('select')?.focus();}
      }
    },100);
  };

  const prepareAftersalesOrder = (orderId) => {
    const order=customerMarketplaceOrders.find((item)=>item.id===orderId);
    const select=document.getElementById('aftersalesOrderId');
    const form=document.getElementById('marketplaceAftersalesForm');
    const status=document.getElementById('aftersalesPreviewStatus');
    if(select) select.value=orderId||'';
    if(status){
      status.classList.remove('is-error','is-success');
      status.textContent=order?'Choose an eligible purchased item for order '+order.order_reference+'. Existing cases are shown separately in My Cases.':'';
    }
    const submit=form?.querySelector('button[type="submit"]');
    if(submit) submit.disabled=true;
    loadAftersalesItems(orderId);
  };

  customerShellModal?.addEventListener('submit',async(event)=>{
    const form=event.target.closest?.('[data-health-receipt]');if(!form)return;event.preventDefault();
    const button=form.querySelector('button');button.disabled=true;const fb=form.querySelector('[data-health-receipt-status]');
    try{const {data,error}=await window.leogoAuth.client.rpc('customer_submit_health_order_payment',{p_order_id:form.dataset.healthReceipt,p_payment_message:form.elements.payment_reference.value.trim()});if(error)throw error;fb.textContent=data?.expired?'Receipt reported for refund review. Do not pay again.':'Payment evidence submitted.';await loadCustomerMarketplaceOrders();}
    catch(e){fb.textContent=e.message||'Submission failed. Do not pay again.';}finally{button.disabled=false;}
  });
  customerShellModal?.addEventListener('click',async(event)=>{
    const healthAction=event.target.closest?.('[data-health-confirm-receipt],[data-health-cancel-request]');
    if(healthAction){
      const confirmed=Boolean(healthAction.dataset.healthConfirmReceipt),id=healthAction.dataset.healthConfirmReceipt||healthAction.dataset.healthCancelRequest;
      if(!window.confirm(confirmed?'Confirm that you personally received this Health order after verified delivery.':'Request cancellation before handover? Admin must reconcile any payment before closing the order.'))return;
      healthAction.disabled=true;const feedback=healthAction.closest('[data-customer-order-id]')?.querySelector('[data-health-customer-feedback]');
      try{const {error}=await window.leogoAuth.client.rpc(confirmed?'customer_confirm_health_delivery':'customer_request_health_cancellation',{p_order_id:id});if(error)throw error;if(feedback)feedback.textContent=confirmed?'Receipt confirmed.':'Cancellation requested.';await loadCustomerMarketplaceOrders();}
      catch(error){if(feedback)feedback.textContent=error.message||'Health order action failed.';}
      finally{healthAction.disabled=false;}return;
    }
    const toggleButton=event.target.closest?.('[data-toggle-order-updates]');
    if(toggleButton){
      const card=toggleButton.closest('[data-customer-order-id]');
      const expanded=card?.querySelector('[data-order-expanded]');
      if(!expanded) return;
      const willOpen=expanded.hidden;
      expanded.hidden=!willOpen;
      toggleButton.setAttribute('aria-expanded',String(willOpen));
      toggleButton.innerHTML=willOpen?'Hide Order Updates <span>⌃</span>':'View Order Updates <span>⌄</span>';
      if(willOpen&&customerMarketplaceOrders.find(row=>row.id===card.dataset.customerOrderId)?.order_source!=='health_medicine'){
        let routeDetail=expanded.querySelector('[data-order-route-pricing]');
        if(!routeDetail){routeDetail=document.createElement('p');routeDetail.dataset.orderRoutePricing='';expanded.prepend(routeDetail);}
        void window.leogoRouteDelivery?.orderSummary(routeDetail,card.dataset.customerOrderId);
      }
      if(willOpen) window.setTimeout(()=>expanded.scrollIntoView({behavior:'smooth',block:'nearest'}),40);
      return;
    }
    const historyButton=event.target.closest?.('[data-view-order-history]');
    if(historyButton){
      showCustomerOrderInActivity(historyButton.dataset.viewOrderHistory,{updates:true});
      return;
    }
    const reviewButton=event.target.closest?.('[data-review-order]');
    if(reviewButton){
      showCustomerOrderInActivity(reviewButton.dataset.reviewOrder,{review:true});
      return;
    }
    const aftersalesButton=event.target.closest?.('[data-aftersales-order]');
    if(aftersalesButton){
      openCustomerShell('aftersales');
      prepareAftersalesOrder(aftersalesButton.dataset.aftersalesOrder);
    }
  });

  document.addEventListener('submit',async(event)=>{
    const form=event.target.closest?.('[data-product-review-form]');
    if(!form) return;
    event.preventDefault();
    const orderItemId=form.dataset.orderItemId;
    const button=form.querySelector('button[type="submit"]');
    const status=form.querySelector('[data-review-status]');
    const original=button?.textContent||'Submit Product Review';
    if(button){button.disabled=true;button.textContent='Sending to Admin…';}
    if(status){
      status.textContent='';
      status.classList.remove('is-error','is-success');
    }
    try{
      const {data,error}=await window.leogoAuth.client.rpc('customer_submit_product_review',{
        p_order_item_id:orderItemId,
        p_rating:Number(form.elements.rating.value),
        p_comment:form.elements.comment.value.trim()||null
      });
      if(error) throw error;
      if(data?.error) throw new Error(data.error);
      if(status){
        status.textContent='✓ Product review sent to LEOGO Admin. It will appear publicly after approval.';
        status.classList.add('is-success');
      }
      await Promise.all([loadCustomerMarketplaceOrders(),loadMarketplaceProducts()]);
    }catch(error){
      if(status){
        status.textContent=error?.message||'Product review could not be submitted.';
        status.classList.add('is-error');
      }
    }finally{
      if(button){button.disabled=false;button.textContent=original;}
    }
  });

  const activityFilterButtons = customerShellModal?.querySelectorAll('[data-activity-filter]');
  const activityEmptyIcon = document.getElementById('activityEmptyIcon');
  const activityEmptyTitle = document.getElementById('activityEmptyTitle');
  const activityEmptyText = document.getElementById('activityEmptyText');
  const activityEmptyMessages = {
    all: ['🧾', 'No previous activity yet', 'Your product orders, service requests and Transport & Parcel Delivery bookings will appear here automatically, including their dates, payment and completion status.'],
    products: ['📦', 'No product orders yet', 'Your current and previous product orders will appear here when the ordering system is connected.'],
    services: ['🛠️', 'No service activity yet', 'Your requested, quoted, active and completed service jobs will appear here.'],
    transport: ['🚚', 'No Transport & Parcel Delivery bookings yet', 'Your Transport & Parcel Delivery bookings will appear here when the records are connected.'],
    active: ['⏳', 'No active activity', 'Orders, services and Transport & Parcel Delivery bookings currently in progress will appear here.'],
    completed: ['✅', 'No completed activity', 'Completed orders, services and Transport & Parcel Delivery bookings will be stored here for your history.'],
    cancelled: ['⊘', 'No cancelled activity', 'Any cancelled order, service request or Transport & Parcel Delivery booking will appear here with its reason and date.']
  };
  activityFilterButtons?.forEach((button) => {
    button.addEventListener('click', () => {
      activityFilterButtons.forEach((item) => {
        const selected = item === button;
        item.classList.toggle('active', selected);
        item.setAttribute('aria-pressed', String(selected));
      });
      customerActivityFilter = button.dataset.activityFilter;
      const message = activityEmptyMessages[customerActivityFilter] || activityEmptyMessages.all;
      activityEmptyIcon.textContent = message[0];
      activityEmptyTitle.textContent = message[1];
      activityEmptyText.textContent = message[2];
      renderCustomerMarketplaceOrders();
      renderCustomerTransportRequests();
    });
  });

  const activityShortcutTargets = {
    products: 'customerMarketplaceOrders',
    services: 'customerServiceRequests',
    transport: 'customerTransportRequests'
  };
  const activateActivityShortcut = (shortcut) => {
    const filterButton = customerShellModal?.querySelector('[data-activity-filter="'+shortcut+'"]');
    if (!filterButton) return;
    filterButton.click();
    window.setTimeout(() => {
      const targetId = activityShortcutTargets[shortcut];
      const target = targetId ? document.getElementById(targetId) : null;
      (target || filterButton).scrollIntoView({ behavior: 'smooth', block: 'start' });
    }, 40);
  };
  customerShellModal?.querySelectorAll('[data-activity-shortcut]').forEach((card) => {
    card.addEventListener('click', () => activateActivityShortcut(card.dataset.activityShortcut));
    card.addEventListener('keydown', (event) => {
      if (event.key !== 'Enter' && event.key !== ' ') return;
      event.preventDefault();
      activateActivityShortcut(card.dataset.activityShortcut);
    });
  });

  const aftersalesPreviewForm = document.getElementById('marketplaceAftersalesForm');
  const aftersalesPreviewStatus = document.getElementById('aftersalesPreviewStatus');
  const aftersalesOrderSelect = document.getElementById('aftersalesOrderId');

  const aftersalesItemSelect = document.getElementById('aftersalesOrderItemId');
  const aftersalesRefundRow = document.getElementById('aftersalesRefundAmountRow');
  const aftersalesRefundInput = document.getElementById('aftersalesRefundAmountKes');
  const aftersalesSolutionSelect = document.getElementById('aftersalesPreferredSolution');
  let eligibleAftersalesItems = [];
  let aftersalesItemLoadVersion = 0;
  const updateAftersalesRefundForm = () => {
    const isRefund = aftersalesSolutionSelect?.value === 'refund_review';
    if (aftersalesRefundRow) aftersalesRefundRow.hidden = !isRefund;
    if (aftersalesRefundInput) {
      aftersalesRefundInput.required = isRefund;
      const item=eligibleAftersalesItems.find(x=>x.item_id===aftersalesItemSelect?.value);
      if(item)aftersalesRefundInput.max=String(item.item_total);
      else aftersalesRefundInput.removeAttribute('max');
      if(!isRefund)aftersalesRefundInput.value='';
    }
  };
  async function loadAftersalesItems(orderId){
    const version=++aftersalesItemLoadVersion;
    eligibleAftersalesItems=[];
    if(!aftersalesItemSelect)return;
    aftersalesItemSelect.innerHTML='<option value="">Loading items…</option>';
    if(!orderId||!window.leogoAuth?.client){aftersalesItemSelect.innerHTML='<option value="">Choose an order first</option>';return;}
    const {data,error}=await window.leogoAuth.client.rpc('customer_list_aftersales_order_items',{p_order_id:orderId});
    if(version!==aftersalesItemLoadVersion)return;
    if(error){aftersalesItemSelect.innerHTML='<option value="">Could not load items</option>';return;}
    eligibleAftersalesItems=Array.isArray(data)?data:[];
    aftersalesItemSelect.innerHTML='<option value="">Select purchased item</option>'+eligibleAftersalesItems.map(item=>
      '<option value="'+receiptEscape(item.item_id)+'">'+receiptEscape(item.product_name)+' — KSh '+Number(item.item_total||0).toLocaleString('en-KE')+'</option>'
    ).join('');
    if(eligibleAftersalesItems.length===1)aftersalesItemSelect.value=eligibleAftersalesItems[0].item_id;
    const submit=aftersalesPreviewForm?.querySelector('button[type="submit"]');
    if(submit)submit.disabled=eligibleAftersalesItems.length===0;
    if(!eligibleAftersalesItems.length)aftersalesItemSelect.innerHTML='<option value="">No eligible items (check existing cases)</option>';
    updateAftersalesRefundForm();
  };
  aftersalesOrderSelect?.addEventListener('change',()=>{
    prepareAftersalesOrder(aftersalesOrderSelect.value);
  });
  aftersalesItemSelect?.addEventListener('change',updateAftersalesRefundForm);
  aftersalesSolutionSelect?.addEventListener('change',updateAftersalesRefundForm);

  aftersalesPreviewForm?.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!aftersalesPreviewForm.reportValidity()) return;
    const orderId=aftersalesOrderSelect?.value;
    const order=customerMarketplaceOrders.find((item)=>item.id===orderId);
    if(!order||order.order_status!=='delivered'){
      aftersalesPreviewStatus.textContent='Select a completed product order first.';
      aftersalesPreviewStatus.classList.add('is-error');
      return;
    }
    if(!aftersalesItemSelect?.value||!eligibleAftersalesItems.some(item=>item.item_id===aftersalesItemSelect.value)){aftersalesPreviewStatus.textContent='Select the affected eligible purchased item.';aftersalesPreviewStatus.classList.add('is-error');return;}
    if(aftersalesSolutionSelect?.value==='refund_review' && !aftersalesRefundInput?.reportValidity())return;
    const file=document.getElementById('aftersalesEvidenceFile')?.files?.[0]||null;
    const allowed=new Set(['image/jpeg','image/png','image/webp','application/pdf']);
    if(file&&!allowed.has(file.type)){
      aftersalesPreviewStatus.textContent='Evidence must be JPG, PNG, WEBP or PDF.';
      aftersalesPreviewStatus.classList.add('is-error');
      return;
    }
    if(file&&file.size>10*1024*1024){
      aftersalesPreviewStatus.textContent='Evidence file must be 10 MB or smaller.';
      aftersalesPreviewStatus.classList.add('is-error');
      return;
    }

    const submit=aftersalesPreviewForm.querySelector('button[type="submit"]');
    const original=submit.textContent;
    let evidencePath=null,requestAttempted=false;
    submit.disabled=true;
    submit.textContent='Submitting…';
    aftersalesPreviewStatus.classList.remove('is-error','is-success');
    aftersalesPreviewStatus.textContent='Submitting your Aftersales case to LEOGO Customer Care…';

    try{
      if(file){
        const user=window.leogoAuth.getUser?.();
        if(!user) throw new Error('Login required');
        const ext=file.type==='application/pdf'?'pdf':file.type==='image/png'?'png':file.type==='image/webp'?'webp':'jpg';
        evidencePath=user.id+'/'+orderId+'/'+Date.now()+'-'+(crypto.randomUUID?.()||'evidence')+'.'+ext;
        const upload=await window.leogoAuth.client.storage.from('marketplace-aftersales-evidence').upload(evidencePath,file,{
          upsert:false,
          contentType:file.type
        });
        if(upload.error) throw upload.error;
      }

      requestAttempted=true;
      const {data,error}=await window.leogoAuth.client.rpc('customer_submit_marketplace_aftersales_v2',{
        p_order_item_id:aftersalesItemSelect?.value,
        p_requested_refund_amount_kes:aftersalesSolutionSelect?.value==='refund_review' ? Number(aftersalesRefundInput?.value) : null,
        p_order_id:orderId,
        p_issue_type:document.getElementById('aftersalesIssueType').value,
        p_preferred_solution:document.getElementById('aftersalesPreferredSolution').value,
        p_details:document.getElementById('aftersalesDetails').value.trim(),
        p_evidence_path:evidencePath
      });
      if(error) throw error;
      if(data?.error) throw new Error(data.error);

      aftersalesPreviewStatus.textContent='✓ Aftersales case '+data.case_reference+' submitted successfully. LEOGO Customer Care will review it.';
      aftersalesPreviewStatus.classList.add('is-success');
      document.getElementById('aftersalesIssueType').value='';
      document.getElementById('aftersalesPreferredSolution').value='';
      if(aftersalesRefundInput)aftersalesRefundInput.value='';
      updateAftersalesRefundForm();
      document.getElementById('aftersalesDetails').value='';
      document.getElementById('aftersalesEvidenceFile').value='';
      await loadCustomerMarketplaceOrders();
      prepareAftersalesOrder(orderId);
    }catch(error){
      if(evidencePath&&!requestAttempted){
        try{await window.leogoAuth.client.storage.from('marketplace-aftersales-evidence').remove([evidencePath]);}catch(_){}
      }
      aftersalesPreviewStatus.textContent=error?.message||'Aftersales case could not be submitted.';
      aftersalesPreviewStatus.classList.add('is-error');
    }finally{
      submit.disabled=false;
      submit.textContent=original;
      if(!eligibleAftersalesItems.length)submit.disabled=true;
    }
  });


  const publicServiceProviderList=document.getElementById('publicServiceProviderList');
  const publicTransportProviderList=document.getElementById('publicTransportProviderList');
  const publicPartnerReviewsModal=document.getElementById('publicPartnerReviewsModal');
  const publicPartnerReviewsList=document.getElementById('publicPartnerReviewsList');
  const serviceReviewModal=document.getElementById('serviceReviewModal');
  const serviceReviewForm=document.getElementById('serviceReviewForm');
  const serviceRequestModal=document.getElementById('serviceRequestModal');
  const serviceRequestForm=document.getElementById('serviceRequestForm');
  const transportRequestModal=document.getElementById('transportRequestModal');
  const transportRequestForm=document.getElementById('transportRequestForm');
  let customerPublicServices=[];
  let customerPublicTransportVehicles=[];
  let selectedPublicServiceProviderId='';
  let selectedPublicServiceProviderName='';
  let selectedPublicTransportProviderId='';
  let selectedPublicTransportProviderName='';
  let customerPublicServiceReviews=[];
  let customerOwnServiceReviews=[];
  let customerServiceConfig={direct_request_fee_kes:50,quotation_fee_kes:50,payment_destination:null};
  let customerServiceRequests=[];
  let customerTransportRequests=[];
  let serviceLocationCounties=[];
  let serviceLocationSubCounties=[];

  const serviceFlashActive=(item)=>item?.pricing_model==='fixed'&&Number(item?.flash_sale_price_kes||0)>0;
  const servicePriceText=(item)=>{
    if(item.pricing_model==='quote')return 'Price after quotation';
    const from=serviceFlashActive(item)?Number(item.flash_sale_price_kes):Number(item.price_from_kes||0);
    const to=Number(item.price_to_kes||0);
    if(item.pricing_model==='fixed')return money(from)+(item.unit_label?' · '+item.unit_label:'');
    if(item.pricing_model==='hourly')return money(from)+' / hour';
    if(item.pricing_model==='from')return 'From '+money(from)+(to?' – '+money(to):'')+(item.unit_label?' · '+item.unit_label:'');
    return from?money(from):'Contact for price';
  };
  const serviceRequestStatusText=(value)=>({
    submitted:'Waiting for Admin dispatch',awaiting_payment_verification:'Service fee verification',
    payment_verified:'Payment verified · ready for dispatch',payment_rejected:'Service fee not verified',
    dispatched:'Sent to provider',accepted:'Provider accepted',declined:'Provider declined',
    quoted:'Quotation ready',quote_accepted:'Quotation accepted',quote_rejected:'Quotation declined',
    in_progress:'Service in progress',completed:'Completed',cancelled:'Cancelled'
  }[value]||String(value||'').replaceAll('_',' '));
  const serviceReviewStatusText=(value)=>({
    submitted:'Awaiting LEOGO Admin approval',
    approved:'Approved & public',
    rejected:'Not published — you can edit and resubmit'
  }[value]||String(value||'').replaceAll('_',' '));
  const serviceReviewStars=(rating)=>'★'.repeat(Math.max(0,Math.min(5,Number(rating)||0)))+'☆'.repeat(Math.max(0,5-(Number(rating)||0)));
  const serviceReviewSummaryText=(average,count)=>{
    const total=Number(count||0);
    return total?('★ '+Number(average||0).toFixed(1)+' · '+total+' review'+(total===1?'':'s')):'No approved reviews yet';
  };
  const servicePaymentDestinationHtml=(payment)=>{
    if(!payment)return '<div class="service-payment-destination"><strong>Payment account unavailable</strong><span>Please try again shortly or contact LEOGO Customer Care.</span></div>';
    let number=payment.till_number||payment.paybill_number||payment.account_number||'';
    let label=payment.till_number?'Till Number':payment.paybill_number?'PayBill':payment.account_number?'Account Number':'Payment details';
    return '<div class="service-payment-destination"><span>'+receiptEscape(payment.display_name||'LEOGO Payment Account')+'</span><strong>'+receiptEscape(label+(number?' · '+number:''))+'</strong>'+(payment.business_name?'<small>'+receiptEscape(payment.business_name)+'</small>':'')+(payment.instructions?'<small>'+receiptEscape(payment.instructions)+'</small>':'')+'</div>';
  };

  const loadServiceLocationDirectory=async()=>{
    const client=window.leogoAuth?.client;
    if(!client)return;
    if(serviceLocationCounties.length&&serviceLocationSubCounties.length)return;
    const [countiesResult,subsResult]=await Promise.all([
      client.from('kenya_counties').select('code,name').eq('is_active',true).order('name'),
      client.from('kenya_subcounties').select('code,county_code,name').eq('is_active',true).order('name')
    ]);
    if(countiesResult.error||subsResult.error)throw countiesResult.error||subsResult.error;
    serviceLocationCounties=countiesResult.data||[];
    serviceLocationSubCounties=subsResult.data||[];
  };
  const renderServiceLocationCounties=()=>{
    const county=document.getElementById('serviceRequestCounty');
    if(!county)return;
    county.innerHTML='<option value="">Select county</option>'+serviceLocationCounties.map((item)=>'<option value="'+receiptEscape(item.code)+'">'+receiptEscape(item.name)+'</option>').join('');
  };
  const renderServiceLocationSubCounties=(preferred='')=>{
    const county=document.getElementById('serviceRequestCounty');
    const sub=document.getElementById('serviceRequestSubCounty');
    if(!county||!sub)return;
    const options=serviceLocationSubCounties.filter((item)=>item.county_code===county.value);
    sub.disabled=!county.value;
    sub.innerHTML=county.value
      ? '<option value="">Select sub-county</option>'+options.map((item)=>'<option value="'+receiptEscape(item.code)+'">'+receiptEscape(item.name)+'</option>').join('')
      : '<option value="">Choose a county first</option>';
    if(preferred&&options.some((item)=>item.code===preferred))sub.value=preferred;
  };
  document.getElementById('serviceRequestCounty')?.addEventListener('change',()=>renderServiceLocationSubCounties());

  const serviceCoordinatesFromLink=(value='')=>{
    const text=String(value).trim();
    const direct=text.match(/^\s*(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)\s*$/);
    if(direct)return {lat:Number(direct[1]),lng:Number(direct[2])};
    const maps=text.match(/(?:@|q=|query=)(-?\d{1,2}(?:\.\d+)?)[,%2C\s]+(-?\d{1,3}(?:\.\d+)?)/i);
    if(maps)return {lat:Number(maps[1]),lng:Number(maps[2])};
    return null;
  };
  document.getElementById('serviceRequestMapLink')?.addEventListener('change',(event)=>{
    const coords=serviceCoordinatesFromLink(event.currentTarget.value);
    if(!coords)return;
    document.getElementById('serviceRequestLatitude').value=coords.lat.toFixed(7);
    document.getElementById('serviceRequestLongitude').value=coords.lng.toFixed(7);
    document.getElementById('serviceLocationStatus').textContent='✓ Coordinates detected from the shared location.';
  });
  document.getElementById('useServiceCurrentLocation')?.addEventListener('click',()=>{
    const target=document.getElementById('serviceLocationStatus');
    if(!navigator.geolocation){target.textContent='Location sharing is not supported by this browser.';return;}
    target.textContent='Getting your current location…';
    navigator.geolocation.getCurrentPosition((position)=>{
      const lat=Number(position.coords.latitude);
      const lng=Number(position.coords.longitude);
      document.getElementById('serviceRequestLatitude').value=lat.toFixed(7);
      document.getElementById('serviceRequestLongitude').value=lng.toFixed(7);
      document.getElementById('serviceRequestMapLink').value='https://www.google.com/maps?q='+lat.toFixed(7)+','+lng.toFixed(7);
      target.textContent='✓ Location pinned. Accuracy approximately '+Math.round(position.coords.accuracy)+' metres.';
      target.classList.add('success');
    },(error)=>{
      target.textContent=error.code===1?'Location permission was not granted. You can paste a Google Maps link or enter coordinates instead.':'Current location could not be retrieved. You can paste a Google Maps link or enter coordinates.';
      target.classList.remove('success');
    },{enableHighAccuracy:true,timeout:15000,maximumAge:30000});
  });

  const createPublicServiceCard=(item)=>{
    const photo=item.profile_picture_path
      ? window.leogoAuth?.client?.storage.from('service-provider-public-media').getPublicUrl(item.profile_picture_path)?.data?.publicUrl
      : '';
    const directFee=Number(customerServiceConfig.direct_request_fee_kes??50);
    const quotationFee=Number(customerServiceConfig.quotation_fee_kes??50);
    const card=document.createElement('article');
    card.className='leogo-compact-partner-card leogo-compact-service-card';
    card.innerHTML='<div class="leogo-compact-partner-photo">'+(photo?'<img src="'+receiptEscape(photo)+'" alt="'+receiptEscape(item.business_name||'Service Provider')+'" loading="lazy">':'<span>🛠️</span>')+'</div>'+
      '<div class="leogo-compact-partner-body">'+
        '<div class="leogo-compact-partner-top"><span class="leogo-compact-approved">✓ LEOGO Approved</span><span class="leogo-compact-rating">'+receiptEscape(serviceReviewSummaryText(item.rating_average,item.rating_count))+'</span></div>'+
        '<h3>'+receiptEscape(item.service_name||'Professional Service')+'</h3>'+
        '<b>'+receiptEscape(item.business_name||'Service Provider')+'</b>'+
        '<p class="leogo-compact-description">'+receiptEscape(item.description||'Approved professional service available through LEOGO.')+'</p>'+
        '<small class="leogo-compact-location">'+receiptEscape([item.service_area,item.town,item.county].filter(Boolean).join(' · ')||'Kenya')+'</small>'+
        (serviceFlashActive(item)?'<span class="service-flash-sale-badge">⚡ FLASH SALE</span>':'')+
        '<strong class="leogo-compact-price">'+receiptEscape(servicePriceText(item))+'</strong>'+
        (serviceFlashActive(item)?'<small class="service-flash-old">Normal '+receiptEscape(money(item.normal_price_kes||item.price_from_kes))+' · Ends '+receiptEscape(customerOrderFormatDate(item.flash_sale_ends_at,true))+'</small>':'')+
        '<div class="leogo-compact-actions">'+
          '<button class="direct" type="button" data-request-service="'+receiptEscape(item.service_id)+'" data-request-type="direct">Request Service · '+receiptEscape(money(directFee))+'</button>'+
          '<button class="reviews" type="button" data-view-public-reviews="service_provider" data-review-provider-id="'+receiptEscape(item.provider_id||'')+'" data-review-service-id="'+receiptEscape(item.service_id||'')+'" data-review-title="'+receiptEscape(item.business_name||'Service Provider')+'">Reviews</button>'+
          '<button class="leogo-partner-share-button" type="button" data-share-partner data-partner-type="service_provider" data-partner-id="'+receiptEscape(item.provider_id||'')+'" data-partner-name="'+receiptEscape(item.business_name||'Service Provider')+'">↗ Share Provider</button>'+
          '<button class="quote" type="button" data-request-service="'+receiptEscape(item.service_id)+'" data-request-type="quotation">Request Quotation · '+receiptEscape(money(quotationFee))+'</button>'+
        '</div>'+
      '</div>';
    return card;
  };

  const transportReviewForVehicle=(item)=>customerOwnServiceReviews.find((review)=>
    review.partner_type==='transport'&&review.provider_id===item.provider_id&&
    ((review.vehicle_id||null)===(item.vehicle_id||null))
  )||null;

  const createPublicTransportCard=(item)=>{
    const photo=item.vehicle_profile_picture_path
      ? window.leogoAuth?.client?.storage.from('transport-public-media').getPublicUrl(item.vehicle_profile_picture_path)?.data?.publicUrl
      : '';
    const card=document.createElement('article');
    card.className='leogo-compact-partner-card leogo-compact-transport-card';
    card.innerHTML='<div class="leogo-compact-partner-photo">'+(photo?'<img src="'+receiptEscape(photo)+'" alt="'+receiptEscape(item.provider_name||'Transport Provider')+'" loading="lazy">':'<span>🚚</span>')+'</div>'+
      '<div class="leogo-compact-partner-body">'+
        '<div class="leogo-compact-partner-top"><span class="leogo-compact-approved">✓ LEOGO Approved Transport</span><span class="leogo-compact-rating">'+receiptEscape(serviceReviewSummaryText(item.rating_average,item.rating_count))+'</span></div>'+
        '<h3>'+receiptEscape(item.vehicle_type||'Transport Vehicle')+(item.registration_number?' · '+receiptEscape(item.registration_number):'')+'</h3>'+
        '<b>'+receiptEscape(item.provider_name||'Transport Provider')+'</b>'+
        '<p class="leogo-compact-description">'+receiptEscape([item.make_model,item.colour,item.capacity_description].filter(Boolean).join(' · ')||'Approved Transport & Parcel vehicle')+'</p>'+
        '<small class="leogo-compact-location">'+receiptEscape([item.service_area,item.town,item.county].filter(Boolean).join(' · ')||'Kenya')+'</small>'+
        '<small class="leogo-compact-services">'+receiptEscape((item.service_types||item.services_offered||[]).map(v=>String(v).replaceAll('_',' ')).join(', ')||'Transport & Parcel Delivery')+'</small>'+
        '<small class="leogo-compact-review-note">Complete a LEOGO booking to leave a verified review.</small>'+
        '<div class="leogo-compact-actions">'+
          '<button class="direct" type="button" data-request-transport="'+receiptEscape(item.vehicle_id||'')+'">Request Transport</button>'+
          '<button class="reviews" type="button" data-view-public-reviews="transport" data-review-provider-id="'+receiptEscape(item.provider_id||'')+'" data-review-vehicle-id="'+receiptEscape(item.vehicle_id||'')+'" data-review-title="'+receiptEscape(item.provider_name||'Transport Provider')+'">Reviews</button>'+
          '<button class="leogo-partner-share-button" type="button" data-share-partner data-partner-type="transport" data-partner-id="'+receiptEscape(item.provider_id||'')+'" data-partner-name="'+receiptEscape(item.provider_name||'Transport Provider')+'">↗ Share Provider</button>'+
          '<button class="quote" type="button" data-view-transport-vehicle="'+receiptEscape(item.vehicle_id||'')+'">View Vehicle Details</button>'+
        '</div>'+
      '</div>';
    return card;
  };

  const closePublicPartnerReviews=()=>{
    if(!publicPartnerReviewsModal)return;
    publicPartnerReviewsModal.classList.remove('open');
    publicPartnerReviewsModal.setAttribute('aria-hidden','true');
    document.body.style.overflow='';
  };

  const openPublicPartnerReviews=(button)=>{
    if(!publicPartnerReviewsModal||!publicPartnerReviewsList)return;
    const partnerType=button.dataset.viewPublicReviews||'service_provider';
    const providerId=button.dataset.reviewProviderId||'';
    const serviceId=button.dataset.reviewServiceId||'';
    const vehicleId=button.dataset.reviewVehicleId||'';
    const title=button.dataset.reviewTitle||'Customer Reviews';

    let rows=customerPublicServiceReviews.filter((review)=>review.partner_type===partnerType);
    if(providerId)rows=rows.filter((review)=>String(review.provider_id||'')===String(providerId));
    if(partnerType==='service_provider'&&serviceId){
      const exact=rows.filter((review)=>String(review.service_id||'')===String(serviceId));
      if(exact.length)rows=exact;
    }
    if(partnerType==='transport'&&vehicleId){
      const exact=rows.filter((review)=>String(review.vehicle_id||'')===String(vehicleId));
      if(exact.length)rows=exact;
    }

    document.getElementById('publicPartnerReviewsTitle').textContent=title+' Reviews';
    document.getElementById('publicPartnerReviewsContext').textContent=rows.length
      ? rows.length+' customer review'+(rows.length===1?'':'s')+' from completed LEOGO bookings.'
      : 'No customer reviews have been published for this '+(partnerType==='transport'?'Transport Provider / vehicle':'Service Provider')+' yet.';

    publicPartnerReviewsList.innerHTML=rows.length?rows.map((review)=>{
      const context=review.service_name||review.vehicle_label||(partnerType==='transport'?'Transport & Parcel':'Service Provider');
      const verified=review.verified_completed_service
        ? '<span class="verified-service-review">✓ Completed through LEOGO</span>'
        : '<span class="verified-service-review neutral">LEOGO moderated review</span>';
      return '<article class="public-service-review-card">'+
        '<header><div><strong>'+receiptEscape(review.provider_name||title)+'</strong><small>'+receiptEscape(context)+'</small></div><b>'+receiptEscape(serviceReviewStars(review.rating))+' '+receiptEscape(review.rating)+'/5</b></header>'+
        '<p>'+receiptEscape(review.comment||'Customer rated this service.')+'</p>'+
        '<footer><span>'+receiptEscape(review.customer_name||'LEOGO Customer')+' · '+receiptEscape(customerOrderFormatDate(review.created_at))+'</span>'+verified+'</footer>'+
      '</article>';
    }).join(''):'<div class="service-provider-public-empty">No customer reviews yet.</div>';

    publicPartnerReviewsModal.classList.add('open');
    publicPartnerReviewsModal.setAttribute('aria-hidden','false');
    document.body.style.overflow='hidden';
  };


  const loadPublicServices=async()=>{
    if(!publicServiceProviderList)return;
    try{
      const client=window.leogoAuth?.client;
      if(!client)throw new Error('Customer connection is not ready.');

      let signedIn=false;
      try{
        let user=window.leogoAuth?.getUser?.()||null;
        if(!user){
          const session=await client.auth.getSession();
          user=session.data?.session?.user||null;
        }
        signedIn=Boolean(user);
      }catch(_error){}

      const requests=[
        client.rpc('customer_public_services'),
        client.rpc('customer_service_marketplace_config'),
        client.rpc('public_list_transport_vehicles'),
        client.rpc('customer_public_service_reviews',{p_partner_type:null,p_provider_id:null,p_service_id:null}),
        client.rpc('customer_public_service_flash_sales')
      ];
      if(signedIn)requests.push(client.rpc('customer_list_own_service_reviews'));

      const results=await Promise.all(requests);
      const servicesResult=results[0],configResult=results[1],transportResult=results[2],reviewsResult=results[3],flashResult=results[4];
      const ownReviewsResult=signedIn?results[5]:null;
      if(servicesResult.error)throw servicesResult.error;
      if(configResult.error)throw configResult.error;
      if(transportResult.error)throw transportResult.error;
      if(reviewsResult.error)throw reviewsResult.error;
      if(flashResult.error)throw flashResult.error;
      if(ownReviewsResult?.error)throw ownReviewsResult.error;

      const flashByService=new Map((Array.isArray(flashResult.data)?flashResult.data:[]).map((row)=>[String(row.service_id),row]));
      customerPublicServices=(Array.isArray(servicesResult.data)?servicesResult.data:[]).map((service)=>{
        const flash=flashByService.get(String(service.service_id));
        return flash?{...service,normal_price_kes:flash.normal_price_kes,flash_sale_price_kes:flash.flash_sale_price_kes,flash_sale_starts_at:flash.flash_sale_starts_at,flash_sale_ends_at:flash.flash_sale_ends_at}:service;
      });
      customerServiceConfig=configResult.data||customerServiceConfig;
      customerPublicTransportVehicles=Array.isArray(transportResult.data)?transportResult.data:[];
      customerPublicServiceReviews=Array.isArray(reviewsResult.data)?reviewsResult.data:[];
      customerOwnServiceReviews=Array.isArray(ownReviewsResult?.data)?ownReviewsResult.data:[];

      const serviceShareTarget=window.leogoPartnerShare?.getTarget?.('service_provider');
      if(serviceShareTarget){
        const match=customerPublicServices.find((item)=>String(item.provider_id||'')===String(serviceShareTarget.id));
        if(match){
          selectedPublicServiceProviderId=String(serviceShareTarget.id);
          selectedPublicServiceProviderName=serviceShareTarget.name||match.business_name||'Service Provider';
          window.leogoPartnerShare?.markHandled?.();
        }
      }
      const transportShareTarget=window.leogoPartnerShare?.getTarget?.('transport');
      if(transportShareTarget){
        const match=customerPublicTransportVehicles.find((item)=>String(item.provider_id||'')===String(transportShareTarget.id));
        if(match){
          selectedPublicTransportProviderId=String(transportShareTarget.id);
          selectedPublicTransportProviderName=transportShareTarget.name||match.provider_name||'Transport Provider';
          window.leogoPartnerShare?.markHandled?.();
        }
      }

      const visibleServices=selectedPublicServiceProviderId
        ? customerPublicServices.filter((item)=>String(item.provider_id||'')===selectedPublicServiceProviderId)
        : customerPublicServices;
      publicServiceProviderList.innerHTML='';
      if(selectedPublicServiceProviderId){
        publicServiceProviderList.insertAdjacentHTML('beforeend','<div class="partner-share-filter-banner"><div><strong>'+receiptEscape(selectedPublicServiceProviderName)+'</strong><small>Shared LEOGO Service Provider · approved services</small></div><button type="button" data-clear-service-provider-share>View all providers</button></div>');
      }
      if(!visibleServices.length){
        publicServiceProviderList.insertAdjacentHTML('beforeend','<div class="service-provider-public-empty">No services are currently available. Please check back soon.</div>');
      }else{
        visibleServices.forEach((item)=>publicServiceProviderList.appendChild(createPublicServiceCard(item)));
      }

      if(publicTransportProviderList){
        const visibleTransport=selectedPublicTransportProviderId
          ? customerPublicTransportVehicles.filter((item)=>String(item.provider_id||'')===selectedPublicTransportProviderId)
          : customerPublicTransportVehicles;
        publicTransportProviderList.innerHTML='';
        if(selectedPublicTransportProviderId){
          publicTransportProviderList.insertAdjacentHTML('beforeend','<div class="partner-share-filter-banner"><div><strong>'+receiptEscape(selectedPublicTransportProviderName)+'</strong><small>Shared LEOGO Transport Provider · approved vehicles</small></div><button type="button" data-clear-transport-provider-share>View all providers</button></div>');
        }
        if(!visibleTransport.length){
          publicTransportProviderList.insertAdjacentHTML('beforeend','<div class="service-provider-public-empty">Approved Transport & Parcel Providers will appear here after Admin approves their vehicles.</div>');
        }else{
          visibleTransport.forEach((item)=>publicTransportProviderList.appendChild(createPublicTransportCard(item)));
        }
      }

      if(selectedPublicServiceProviderId){
        window.setTimeout(()=>publicServiceProviderList.scrollIntoView({behavior:'smooth',block:'start'}),80);
      }else if(selectedPublicTransportProviderId&&publicTransportProviderList){
        window.setTimeout(()=>publicTransportProviderList.scrollIntoView({behavior:'smooth',block:'start'}),80);
      }
    }catch(error){
      console.warn('Public Services could not load:',error);
      publicServiceProviderList.innerHTML='<div class="service-provider-public-empty">Approved services are temporarily unavailable.</div>';
      if(publicTransportProviderList)publicTransportProviderList.innerHTML='<div class="service-provider-public-empty">Approved Transport Providers are temporarily unavailable.</div>';
    }
  };

  publicServiceProviderList?.addEventListener('click',(event)=>{
    if(!event.target.closest('[data-clear-service-provider-share]'))return;
    selectedPublicServiceProviderId='';
    selectedPublicServiceProviderName='';
    loadPublicServices().catch(()=>{});
  });
  publicTransportProviderList?.addEventListener('click',(event)=>{
    if(!event.target.closest('[data-clear-transport-provider-share]'))return;
    selectedPublicTransportProviderId='';
    selectedPublicTransportProviderName='';
    loadPublicServices().catch(()=>{});
  });

  /* Customer global search: products, services and registered locations */
  const globalSearchTypeMeta={
    product:{label:'Product',icon:'🛍️'},
    service:{label:'Service',icon:'🛠️'},
    transport:{label:'Transport',icon:'🚚'},
    accommodation:{label:'Accommodation',icon:'🏨'},
    cyber_service:{label:'Cyber Service',icon:'🖥️'},
    cyber_product:{label:'Cyber Shop Item',icon:'🖨️'},
    health_product:{label:'Health Product',icon:'⚕️'},
    health_partner:{label:'Health Partner',icon:'⚕️'},
    personal_sale:{label:'Personal Sale',icon:'🏷️'}
  };
  let globalSearchRows=[];
  let globalSearchTimer=null;
  let globalSearchSerial=0;
  const globalSearchCache=new Map();

  const globalSearchImageUrl=(row)=>{
    if(row?.image_url)return String(row.image_url);
    if(!row?.image_path||!row?.media_bucket)return '';
    const client=window.leogoAuth?.client;
    if(!client)return '';
    return client.storage.from(String(row.media_bucket)).getPublicUrl(String(row.image_path)).data?.publicUrl||'';
  };

  const globalSearchPrice=(row)=>{
    const value=Number(row?.price_kes||0);
    if(!value)return '';
    if(row.type==='accommodation')return 'From '+money(value);
    if(row.type==='service')return 'From '+money(value);
    return money(value);
  };

  const showGlobalSearchPanel=()=>{
    if(globalSearchResults)globalSearchResults.hidden=false;
  };
  const hideGlobalSearchPanel=()=>{
    if(globalSearchResults)globalSearchResults.hidden=true;
  };

  const renderGlobalSearchResults=(rows=[],query='')=>{
    if(!globalSearchResults)return;
    globalSearchRows=rows;
    showGlobalSearchPanel();
    if(!rows.length){
      globalSearchResults.innerHTML='<div class="global-search-empty">No active LEOGO products, services or registered listings matched <strong>'+receiptEscape(query)+'</strong>. Try a product name, business, town or county.</div>';
      return;
    }
    globalSearchResults.innerHTML=
      '<div class="global-search-summary"><strong>'+rows.length+' match'+(rows.length===1?'':'es')+' for “'+receiptEscape(query)+'”</strong><small>Products • Services • Locations</small></div>'+
      '<div class="global-search-list">'+rows.map((row,index)=>{
        const meta=globalSearchTypeMeta[row.type]||{label:'LEOGO',icon:'🔎'};
        const image=globalSearchImageUrl(row);
        const location=String(row.location||'').trim()||'Kenya';
        const price=globalSearchPrice(row);
        const flash=row.is_flash_sale?'<em class="global-search-flash">⚡ Flash Sale</em>':'';
        return '<button type="button" class="global-search-card" data-global-search-index="'+index+'">'+
          '<span class="global-search-card-icon">'+(image?'<img src="'+receiptEscape(image)+'" alt="">':meta.icon)+'</span>'+
          '<span class="global-search-card-copy">'+
            '<span>'+receiptEscape(meta.label+(row.category?' · '+row.category:''))+'</span>'+
            '<strong>'+receiptEscape(row.title||'LEOGO listing')+'</strong>'+
            '<small>'+receiptEscape(row.subtitle||'LEOGO Partner')+'</small>'+
            '<em>📍 '+receiptEscape(location)+'</em>'+
            flash+
          '</span>'+
          (price?'<b class="global-search-price">'+receiptEscape(price)+'</b>':'')+
        '</button>';
      }).join('')+'</div>';
  };

  const markGlobalSearchTarget=(element)=>{
    if(!element)return;
    element.scrollIntoView({behavior:'smooth',block:'center'});
    element.classList.add('global-search-target');
    window.setTimeout(()=>element.classList.remove('global-search-target'),1900);
  };

  const openGlobalSearchResult=async(row)=>{
    if(!row)return;
    hideGlobalSearchPanel();

    if(row.type==='product'){
      selectedMarketplaceCategory='all';
      selectedMarketplaceSellerId='';
      selectedMarketplaceSellerName='';
      marketplaceVisibleCount = Number.MAX_SAFE_INTEGER;
      renderLiveCatalogue();
      window.setTimeout(()=>{
        const card=liveProductGrid?.querySelector('[data-live-product-card="'+CSS.escape(String(row.id))+'"]');
        markGlobalSearchTarget(card||document.getElementById('live-product-catalogue'));
      },30);
      return;
    }

    if(row.type==='personal_sale'){
      selectedMarketplaceCategory='all';
      selectedMarketplaceSellerId='';
      selectedMarketplaceSellerName='';
      marketplaceVisibleCount = Number.MAX_SAFE_INTEGER;
      renderLiveCatalogue();
      window.setTimeout(()=>{
        const card=liveProductGrid?.querySelector('[data-personal-sale-card="'+CSS.escape(String(row.id))+'"]');
        markGlobalSearchTarget(card||document.getElementById('live-product-catalogue'));
      },30);
      return;
    }

    if(row.type==='service'){
      if(!customerPublicServices.length)await loadPublicServices().catch(()=>{});
      const button=publicServiceProviderList?.querySelector('[data-request-service="'+CSS.escape(String(row.id))+'"]');
      markGlobalSearchTarget(button?.closest('.leogo-compact-partner-card')||document.getElementById('services'));
      return;
    }

    if(row.type==='transport'){
      if(!customerPublicTransportVehicles.length)await loadPublicServices().catch(()=>{});
      const button=publicTransportProviderList?.querySelector('[data-request-transport="'+CSS.escape(String(row.id))+'"]');
      markGlobalSearchTarget(button?.closest('.leogo-compact-partner-card')||document.getElementById('verifiedTransportProviders'));
      return;
    }

    if(row.type==='accommodation'){
      const section=document.getElementById('accommodation');
      section?.scrollIntoView({behavior:'smooth',block:'start'});
      window.setTimeout(()=>{
        const button=document.querySelector('[data-accommodation-property="'+CSS.escape(String(row.id))+'"]');
        if(button){
          markGlobalSearchTarget(button.closest('.leogo-stay-card-v3')||button);
          window.setTimeout(()=>button.click(),250);
        }
      },180);
      return;
    }

    if(row.type==='health_product'||row.type==='health_partner'){
      const section=document.getElementById('health-medicine');
      section?.scrollIntoView({behavior:'smooth',block:'start'});
      window.setTimeout(()=>{
        const selector=row.type==='health_product'
          ? '[data-health-product-id="'+CSS.escape(String(row.id))+'"]'
          : '[data-health-provider-id="'+CSS.escape(String(row.provider_id||row.id))+'"]';
        const target=document.querySelector(selector);
        markGlobalSearchTarget(target||section);
      },180);
      return;
    }

    if(row.type==='cyber_service'||row.type==='cyber_product'){
      const section=document.getElementById('cyberMarketplace');
      section?.scrollIntoView({behavior:'smooth',block:'start'});
      const shopButton=document.querySelector('[data-open-cyber-shop="'+CSS.escape(String(row.provider_id||''))+'"]');
      shopButton?.click();
      window.setTimeout(()=>{
        if(row.type==='cyber_product')document.getElementById('showCyberProducts')?.click();
        else document.getElementById('showCyberServices')?.click();
        window.setTimeout(()=>{
          const selector=row.type==='cyber_product'
            ? '[data-order-cyber-product="'+CSS.escape(String(row.id))+'"]'
            : '[data-order-cyber-service="'+CSS.escape(String(row.id))+'"]';
          const action=document.querySelector(selector);
          markGlobalSearchTarget(action?.closest('.cyber-item-card')||section);
        },80);
      },80);
      return;
    }

    document.getElementById(row.section_id||'home')?.scrollIntoView({behavior:'smooth',block:'start'});
  };

  const runGlobalSearch=async(rawQuery,{force=false}={})=>{
    const query=String(rawQuery||'').trim();
    if(!globalSearchResults)return;
    if(query.length<2){
      globalSearchRows=[];
      if(force){
        showGlobalSearchPanel();
        globalSearchResults.innerHTML='<div class="global-search-empty">Type at least 2 letters. You can search a product, service, business or location such as <strong>Kisumu</strong>.</div>';
      }else hideGlobalSearchPanel();
      return;
    }

    const key=query.toLowerCase();
    const cached=globalSearchCache.get(key);
    if(cached){
      renderGlobalSearchResults(cached,query);
      return;
    }

    const serial=++globalSearchSerial;
    showGlobalSearchPanel();
    globalSearchResults.innerHTML='<div class="global-search-empty">🔎 Searching LEOGO for <strong>'+receiptEscape(query)+'</strong>…</div>';
    try{
      const client=window.leogoAuth?.client;
      if(!client)throw new Error('Search connection is not ready.');
      const [mainResult,healthResult]=await Promise.all([
        client.rpc('customer_global_search',{p_query:query,p_limit:24}),
        client.rpc('public_search_health_medicine',{p_query:query,p_limit:12})
      ]);
      if(mainResult.error)throw mainResult.error;
      if(healthResult.error)throw healthResult.error;
      if(serial!==globalSearchSerial)return;
      const mainRows=Array.isArray(mainResult.data)?mainResult.data:[];
      const healthRows=Array.isArray(healthResult.data)?healthResult.data:[];
      const queryLower=query.toLowerCase();
      const score=(row)=>{
        const title=String(row.title||'').toLowerCase();
        const location=String(row.location||'').toLowerCase();
        if(title===queryLower)return 120;
        if(title.startsWith(queryLower))return 110;
        if(title.includes(queryLower))return 100;
        if(location.includes(queryLower))return 90;
        return Number(row.score||70);
      };
      const rows=[...mainRows,...healthRows]
        .sort((a,b)=>score(b)-score(a))
        .slice(0,30);
      globalSearchCache.set(key,rows);
      if(globalSearchCache.size>30)globalSearchCache.delete(globalSearchCache.keys().next().value);
      renderGlobalSearchResults(rows,query);
    }catch(error){
      if(serial!==globalSearchSerial)return;
      globalSearchRows=[];
      globalSearchResults.innerHTML='<div class="global-search-empty">Search is temporarily unavailable. Please try again. '+receiptEscape(error?.message||'')+'</div>';
    }
  };

  headerSearchInput?.addEventListener('input',()=>{
    window.clearTimeout(globalSearchTimer);
    const query=headerSearchInput.value.trim();
    if(query.length<2){hideGlobalSearchPanel();return;}
    globalSearchTimer=window.setTimeout(()=>runGlobalSearch(query),170);
  });
  headerSearchInput?.addEventListener('focus',()=>{
    const query=headerSearchInput.value.trim();
    if(query.length>=2)runGlobalSearch(query);
  });
  headerSearch?.addEventListener('submit',(event)=>{
    event.preventDefault();
    window.clearTimeout(globalSearchTimer);
    runGlobalSearch(headerSearchInput?.value||'',{force:true});
  });
  searchForm?.addEventListener('submit',(event)=>{
    event.preventDefault();
    const query=searchInput?.value.trim()||'';
    if(!query){searchInput?.focus();return;}
    if(headerSearchInput)headerSearchInput.value=query;
    window.scrollTo({top:0,behavior:'smooth'});
    window.setTimeout(()=>runGlobalSearch(query,{force:true}),180);
  });
  globalSearchResults?.addEventListener('click',(event)=>{
    const button=event.target.closest?.('[data-global-search-index]');
    if(!button)return;
    const index=Number(button.dataset.globalSearchIndex);
    openGlobalSearchResult(globalSearchRows[index]).catch((error)=>console.warn('Global search result could not open:',error));
  });
  document.addEventListener('keydown',(event)=>{
    if(event.key==='Escape'&&!globalSearchResults?.hidden)hideGlobalSearchPanel();
  });
  document.addEventListener('click',(event)=>{
    if(globalSearchResults?.hidden)return;
    if(event.target.closest?.('#headerSearch')||event.target.closest?.('#globalSearchResults'))return;
    hideGlobalSearchPanel();
  });

  const closeServiceReviewModal=()=>{
    if(!serviceReviewModal)return;
    serviceReviewModal.classList.remove('open');
    serviceReviewModal.setAttribute('aria-hidden','true');
    document.body.style.overflow='';
  };
  const paintServiceReviewStars=(rating)=>{
    const selected=Number(rating||0);
    document.querySelectorAll('[data-service-review-rating]').forEach((button)=>{
      const active=Number(button.dataset.serviceReviewRating)<=selected;
      button.classList.toggle('active',active);
      button.setAttribute('aria-checked',String(Number(button.dataset.serviceReviewRating)===selected));
    });
  };
  const openServiceReviewModal=async(options={})=>{
    let user=window.leogoAuth?.getUser?.()||null;
    if(!user){
      const session=await window.leogoAuth?.client?.auth.getSession();
      user=session?.data?.session?.user||null;
    }
    if(!user){openCustomerShell('auth');return;}

    const {
      partnerType='service_provider',requestId='',providerId='',vehicleId='',
      title='Rate this service',context='',rating='',comment='',adminNote=''
    }=options;

    document.getElementById('serviceReviewPartnerType').value=partnerType;
    document.getElementById('serviceReviewRequestId').value=requestId||'';
    document.getElementById('serviceReviewProviderId').value=providerId||'';
    document.getElementById('serviceReviewVehicleId').value=vehicleId||'';
    document.getElementById('serviceReviewRating').value=rating||'';
    document.getElementById('serviceReviewComment').value=comment||'';
    document.getElementById('serviceReviewModalTitle').textContent=title;
    document.getElementById('serviceReviewContext').textContent=context||'Your review will be sent to LEOGO Admin before it becomes public.';
    const note=document.getElementById('serviceReviewAdminNote');
    if(note){note.hidden=!adminNote;note.textContent=adminNote?'Previous Admin note: '+adminNote:'';}
    const statusBox=document.getElementById('serviceReviewStatus');
    if(statusBox){statusBox.textContent='';statusBox.className='service-review-status';}
    paintServiceReviewStars(rating);
    serviceReviewModal.classList.add('open');
    serviceReviewModal.setAttribute('aria-hidden','false');
    document.body.style.overflow='hidden';
  };

  document.querySelectorAll('[data-service-review-rating]').forEach((button)=>button.addEventListener('click',()=>{
    const rating=Number(button.dataset.serviceReviewRating);
    document.getElementById('serviceReviewRating').value=String(rating);
    paintServiceReviewStars(rating);
  }));
  serviceReviewModal?.querySelectorAll('[data-close-service-review]').forEach((button)=>button.addEventListener('click',closeServiceReviewModal));

  serviceReviewForm?.addEventListener('submit',async(event)=>{
    event.preventDefault();
    const rating=Number(document.getElementById('serviceReviewRating').value||0);
    const statusBox=document.getElementById('serviceReviewStatus');
    if(rating<1||rating>5){
      statusBox.textContent='Choose a rating from 1 to 5 stars.';
      statusBox.className='service-review-status error';
      return;
    }
    const button=document.getElementById('submitServiceReview');
    const original=button.textContent;button.disabled=true;button.textContent='Sending…';
    try{
      const partnerType=document.getElementById('serviceReviewPartnerType').value;
      const comment=document.getElementById('serviceReviewComment').value.trim()||null;
      let result;
      if(partnerType==='transport'){
        result=await window.leogoAuth.client.rpc('customer_submit_transport_review',{
          p_request_id:document.getElementById('serviceReviewRequestId').value,
          p_rating:rating,
          p_comment:comment
        });
      }else{
        result=await window.leogoAuth.client.rpc('customer_submit_service_provider_review',{
          p_request_id:document.getElementById('serviceReviewRequestId').value,
          p_rating:rating,
          p_comment:comment
        });
      }
      if(result.error)throw result.error;
      statusBox.textContent='✓ Review submitted. LEOGO Admin will review it before it appears publicly.';
      statusBox.className='service-review-status success';
      await Promise.all([loadCustomerServiceRequests(),loadCustomerTransportRequests(),loadPublicServices()]);
      window.setTimeout(closeServiceReviewModal,1100);
    }catch(error){
      statusBox.textContent=error?.message||'Your service review could not be submitted.';
      statusBox.className='service-review-status error';
    }finally{button.disabled=false;button.textContent=original;}
  });

  document.addEventListener('click',(event)=>{
    const serviceButton=event.target.closest?.('[data-rate-service-request]');
    if(serviceButton){
      const item=customerServiceRequests.find((row)=>row.id===serviceButton.dataset.rateServiceRequest);
      if(item)openServiceReviewModal({
        partnerType:'service_provider',
        requestId:item.id,
        providerId:item.provider_id,
        title:'Rate '+(item.service_name||'this service'),
        context:(item.service_name||'Service')+' · '+(item.business_name||'Approved Service Provider')+'. Only Admin-approved reviews are shown publicly.',
        rating:item.review_rating||'',
        comment:item.review_comment||'',
        adminNote:item.review_status==='rejected'?item.review_admin_notes||'':''
      });
    }
    const transportButton=event.target.closest?.('[data-rate-transport-request]');
    if(transportButton){
      const item=customerTransportRequests.find((row)=>row.id===transportButton.dataset.rateTransportRequest);
      if(item)openServiceReviewModal({
        partnerType:'transport',
        requestId:item.id,
        providerId:item.assigned_provider_id||'',
        vehicleId:item.assigned_vehicle_id||'',
        title:'Rate Transport & Parcel Service',
        context:(item.assigned_provider_name||'Transport Provider')+(item.assigned_vehicle_label?' · '+item.assigned_vehicle_label:'')+'. This review is linked to completed booking '+(item.request_reference||'')+' and will be published only after LEOGO Admin approval.',
        rating:item.review_rating||'',
        comment:item.review_comment||'',
        adminNote:item.review_status==='rejected'?item.review_admin_notes||'':''
      });
    }
  });


  const closeServiceRequestModal=()=>{
    serviceRequestModal?.classList.remove('open');
    serviceRequestModal?.setAttribute('aria-hidden','true');
    document.body.style.overflow='';
  };
  const openServiceRequestModal=async(serviceId,requestType)=>{
    let user=window.leogoAuth?.getUser?.()||null;
    if(!user){
      const session=await window.leogoAuth?.client?.auth.getSession();
      user=session?.data?.session?.user||null;
    }
    if(!user){openCustomerShell('auth');return;}
    const item=customerPublicServices.find((row)=>row.service_id===serviceId);
    if(!item)return;
    serviceRequestForm?.reset();
    document.getElementById('serviceLocationStatus').textContent='';
    try{
      await loadServiceLocationDirectory();
      renderServiceLocationCounties();
      const profileResult=await window.leogoAuth.client.from('customer_profiles').select('county,sub_county,county_code,sub_county_code,estate,nearest_landmark').eq('user_id',user.id).maybeSingle();
      const profile=profileResult.data||null;
      if(profile){
        const countyCode=profile.county_code||serviceLocationCounties.find((row)=>row.name===profile.county)?.code||'';
        document.getElementById('serviceRequestCounty').value=countyCode;
        renderServiceLocationSubCounties(profile.sub_county_code||serviceLocationSubCounties.find((row)=>row.county_code===countyCode&&row.name===profile.sub_county)?.code||'');
        document.getElementById('serviceRequestTownEstate').value=profile.estate||'';
        document.getElementById('serviceRequestLandmark').value=profile.nearest_landmark||'';
      }
    }catch(error){
      console.warn('Service location directory could not prefill:',error);
    }
    document.getElementById('serviceRequestServiceId').value=serviceId;
    document.getElementById('serviceRequestType').value=requestType;
    document.getElementById('serviceRequestTitle').textContent=requestType==='quotation'?'Request a Quotation':'Request Service';
    document.getElementById('serviceRequestProvider').textContent=(item.service_name||'Service')+' · '+(item.business_name||'Approved Provider')+
      (serviceFlashActive(item)?' · FLASH SALE '+money(item.flash_sale_price_kes):'');
    const payment=document.getElementById('serviceQuotationPayment');
    const fee=requestType==='direct'
      ? Number(customerServiceConfig.direct_request_fee_kes??50)
      : Number(customerServiceConfig.quotation_fee_kes??50);
    const flashPriceNote=serviceFlashActive(item)
      ? ' The approved Flash Sale service price of '+money(item.flash_sale_price_kes)+' is locked into this request while the offer is active.'
      : '';
    document.getElementById('serviceRequestSummary').textContent=(fee>0
      ? (requestType==='quotation'
        ? 'Pay the quotation fee, submit the payment reference, then LEOGO Admin verifies and dispatches your request.'
        : 'Pay the direct service request fee, submit the payment reference, then LEOGO Admin verifies and dispatches your request.')
      : 'No request fee is currently required. LEOGO Admin will review and dispatch your request.')+flashPriceNote;
    payment.hidden=fee<=0;
    document.getElementById('serviceRequestFeeLabel').textContent=requestType==='direct'?'DIRECT REQUEST SERVICE FEE':'REQUEST QUOTATION FEE';
    document.getElementById('serviceRequestFeeAmount').textContent=money(fee);
    document.getElementById('serviceRequestFeeDescription').textContent=requestType==='direct'
      ? 'This fee pays for processing and dispatching your direct service request. It is separate from the provider’s service charge.'
      : 'This fee pays for preparing and processing your quotation. It is separate from the provider’s quoted service price.';
    document.getElementById('serviceQuotationDestination').innerHTML=servicePaymentDestinationHtml(customerServiceConfig.payment_destination);
    window.leogoPayments?.renderInstructions(document.getElementById('serviceQuotationDestination'),customerServiceConfig.payment_destination,'Service Request Payment Instructions');
    document.getElementById('serviceQuotationReference').required=fee>0;
    document.getElementById('submitServiceRequest').textContent=fee>0
      ? (requestType==='quotation'?'Submit Paid Quotation Request':'Submit Paid Service Request')
      : (requestType==='quotation'?'Submit Quotation Request':'Submit Service Request');
    const preferred=document.getElementById('serviceRequestPreferredDate');
    preferred.min=new Date().toISOString().slice(0,10);
    const status=document.getElementById('serviceRequestStatus');status.textContent='';status.className='service-request-status';
    serviceRequestModal.classList.add('open');serviceRequestModal.setAttribute('aria-hidden','false');document.body.style.overflow='hidden';
  };
  document.addEventListener('click',(event)=>{
    const button=event.target.closest?.('[data-request-service]');
    if(button)openServiceRequestModal(button.dataset.requestService,button.dataset.requestType);
    const reviewButton=event.target.closest?.('[data-view-public-reviews]');
    if(reviewButton)openPublicPartnerReviews(reviewButton);
    if(event.target.closest?.('[data-close-public-partner-reviews]'))closePublicPartnerReviews();
    if(event.target.closest?.('[data-close-service-request]'))closeServiceRequestModal();
  });
  serviceRequestForm?.addEventListener('submit',async(event)=>{
    event.preventDefault();
    if(!serviceRequestForm.reportValidity())return;
    const submit=document.getElementById('submitServiceRequest');
    const original=submit.textContent;submit.disabled=true;submit.textContent='Submitting…';
    const target=document.getElementById('serviceRequestStatus');target.textContent='';target.className='service-request-status';
    try{
      const requestType=document.getElementById('serviceRequestType').value;
      const args={
        p_service_id:document.getElementById('serviceRequestServiceId').value,
        p_request_type:requestType,
        p_request_details:document.getElementById('serviceRequestDetails').value.trim(),
        p_service_location:document.getElementById('serviceRequestLocation').value.trim(),
        p_nearest_landmark:document.getElementById('serviceRequestLandmark').value.trim()||null,
        p_preferred_date:document.getElementById('serviceRequestPreferredDate').value||null,
        p_payment_reference:document.getElementById('serviceQuotationReference').value.trim()||null,
        p_preferred_time:document.getElementById('serviceRequestPreferredTime').value||null,
        p_service_county:document.getElementById('serviceRequestCounty').selectedOptions[0]?.textContent||null,
        p_service_sub_county:document.getElementById('serviceRequestSubCounty').selectedOptions[0]?.textContent||null,
        p_service_town_estate:document.getElementById('serviceRequestTownEstate').value.trim()||null,
        p_location_description:document.getElementById('serviceRequestLocationDescription').value.trim()||null,
        p_map_link:document.getElementById('serviceRequestMapLink').value.trim()||null,
        p_latitude:document.getElementById('serviceRequestLatitude').value===''?null:Number(document.getElementById('serviceRequestLatitude').value),
        p_longitude:document.getElementById('serviceRequestLongitude').value===''?null:Number(document.getElementById('serviceRequestLongitude').value)
      };
      const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(args)));
      const attemptKey='leogo-service-request-'+(window.leogoAuth?.getUser?.()?.id||'session')+'-'+Array.from(new Uint8Array(digest),n=>n.toString(16).padStart(2,'0')).join('');
      let attempt;try{attempt=JSON.parse(sessionStorage.getItem(attemptKey)||'null');}catch(_){}
      if(!attempt||Date.now()-attempt.at>120000){attempt={id:crypto.randomUUID(),at:Date.now()};try{sessionStorage.setItem(attemptKey,JSON.stringify(attempt));}catch(_){}}
      const {data,error}=await window.leogoAuth.client.rpc('customer_create_service_request_v2',{...args,p_client_request_id:attempt.id});
      if(error)throw error;
      target.textContent='✓ Request '+data.request_reference+' submitted successfully.';target.classList.add('success');
      await loadCustomerServiceRequests();
      window.setTimeout(()=>{closeServiceRequestModal();openCustomerShell('orders');},900);
    }catch(error){target.textContent=error?.message||'Service request could not be submitted.';target.classList.add('error');}
    finally{submit.disabled=false;submit.textContent=original;}
  });

  const loadCustomerServiceRequests=async()=>{
    const client=window.leogoAuth?.client;if(!client)return;
    let user=window.leogoAuth?.getUser?.()||null;
    if(!user){const s=await client.auth.getSession();user=s.data?.session?.user||null;}
    if(!user){customerServiceRequests=[];renderCustomerServiceRequests();return;}
    const {data,error}=await client.rpc('customer_list_service_requests');
    if(error){console.error('Service requests could not load:',error);return;}
    customerServiceRequests=Array.isArray(data)?data:[];
    renderCustomerServiceRequests();
  };
  const filteredCustomerServiceRequests=()=>{
    let rows=customerServiceRequests;
    if(customerActivityFilter==='products'||customerActivityFilter==='transport')return [];
    if(customerActivityFilter==='active')rows=rows.filter(r=>!['completed','cancelled','declined','quote_rejected','payment_rejected'].includes(r.request_status));
    if(customerActivityFilter==='completed')rows=rows.filter(r=>r.request_status==='completed');
    if(customerActivityFilter==='cancelled')rows=rows.filter(r=>['cancelled','declined','quote_rejected','payment_rejected'].includes(r.request_status));
    return rows;
  };
  const customerServiceReviewActionHtml=(item)=>{
    if(item.request_status!=='completed')return '';
    if(!item.review_id){
      return '<div class="customer-service-review-action"><button type="button" data-rate-service-request="'+receiptEscape(item.id)+'">★ Rate Service</button><small>Your rating will be sent to LEOGO Admin before publication.</small></div>';
    }
    if(item.review_status==='submitted'){
      return '<div class="customer-service-review-state pending"><strong>'+receiptEscape(serviceReviewStars(item.review_rating))+' '+receiptEscape(item.review_rating)+'/5</strong><small>Review awaiting LEOGO Admin approval.</small></div>';
    }
    if(item.review_status==='approved'){
      return '<div class="customer-service-review-state approved"><strong>'+receiptEscape(serviceReviewStars(item.review_rating))+' '+receiptEscape(item.review_rating)+'/5</strong><small>Approved and visible in Service Reviews.</small></div>';
    }
    return '<div class="customer-service-review-state rejected"><strong>Review not published</strong><small>'+receiptEscape(item.review_admin_notes||'Review the feedback and resubmit when ready.')+'</small><button type="button" data-rate-service-request="'+receiptEscape(item.id)+'">Edit & Resubmit Review</button></div>';
  };
  const serviceQuoteExpired=item=>Boolean(item.quote_valid_until&&item.quote_valid_until<new Date().toLocaleDateString('sv-SE',{timeZone:'Africa/Nairobi'}));
  const serviceCompletionHtml=item=>{
    const id=receiptEscape(item.id);
    if(item.service_completion_status==='awaiting_customer_confirmation'||item.service_completion_status==='payment_rejected'){
      return '<div class="customer-service-quote-actions"><p><strong>Provider reported work finished: '+receiptEscape(money(item.service_completion_amount_kes))+'</strong><br>Confirm the completed work and agreed amount. Pay LEOGO only using the official account shown below. Request fees are separate.</p><button type="button" data-service-completion-details="'+id+'">View official payment instructions</button><div data-service-completion-instructions="'+id+'"></div><form data-service-completion-form="'+id+'" hidden><label><input type="checkbox" name="confirmed" required> I confirm the work is completed and the displayed amount is agreed.</label><label>Payment reference <input type="text" name="reference" minlength="6" maxlength="41" required autocomplete="off"></label><button type="submit">Confirm work &amp; submit payment</button></form>'+ (item.service_completion_status==='awaiting_customer_confirmation'?'<button class="reject" type="button" data-service-completion-dispute="'+id+'">Report a problem</button>':'<small>Previous payment could not be verified. Submit the corrected official reference.</small>')+'</div>';
    }
    if(item.service_completion_status==='awaiting_payment_verification')return '<p><strong>Work confirmed · awaiting LEOGO labour payment verification</strong></p>';
    if(item.service_completion_status==='disputed')return '<p><strong>Completion disputed · LEOGO will review before payment.</strong></p>';
    return '';
  };
  const renderCustomerServiceRequests=()=>{
    const target=document.getElementById('customerServiceRequests');
    const rows=filteredCustomerServiceRequests();
    const count=document.getElementById('customerServiceRequestCount');if(count)count.textContent=customerServiceRequests.length;
    const active=customerServiceRequests.filter(r=>!['completed','cancelled','declined','quote_rejected','payment_rejected'].includes(r.request_status)).length;
    const dashCount=document.getElementById('customerServiceRequestDashboardCount');if(dashCount)dashCount.textContent=active;
    const dashText=document.getElementById('customerServiceRequestDashboardText');if(dashText)dashText.textContent=active?active+' open request(s)':'No open requests';
    if(target)target.innerHTML=rows.map((item)=>
      '<article class="customer-service-request-card" data-customer-service-request="'+receiptEscape(item.id)+'"><header><div><strong>'+receiptEscape(item.request_reference)+'</strong><small>'+receiptEscape(customerOrderFormatDate(item.created_at))+' · '+receiptEscape(item.service_name||'Service')+'</small></div><b>'+receiptEscape(serviceRequestStatusText(item.request_status))+'</b></header>'+
      '<div class="customer-service-request-meta"><div><small>PROVIDER</small><strong>'+receiptEscape(item.business_name||'Approved Provider')+'</strong></div><div><small>REQUEST TYPE</small><strong>'+(item.request_type==='quotation'?'Quotation':'Direct service')+'</strong></div><div><small>'+(item.provider_quote_kes?'PROVIDER QUOTE':'LOCATION')+'</small><strong>'+receiptEscape(item.provider_quote_kes?money(item.provider_quote_kes):item.service_location)+'</strong></div></div>'+
      '<small><strong>Preferred schedule:</strong> '+receiptEscape((item.preferred_date||'Flexible date')+(item.preferred_time?' · '+String(item.preferred_time).slice(0,5):''))+'</small>'+
      ((item.request_type==='direct'?Number(item.direct_request_fee_kes||0):Number(item.quotation_fee_kes||0))>0?'<small>'+(item.request_type==='direct'?'Direct request fee: ':'Quotation fee: ')+receiptEscape(money(item.request_type==='direct'?item.direct_request_fee_kes:item.quotation_fee_kes))+' · '+receiptEscape(String(item.payment_status||'').replaceAll('_',' '))+'</small>':'')+
      (item.provider_quote_notes?'<p>'+receiptEscape(item.provider_quote_notes)+'</p>':'')+
      (item.admin_notes?'<p><strong>Admin note:</strong> '+receiptEscape(item.admin_notes)+'</p>':'')+
      (item.provider_quote_kes?'<div class="customer-service-quote-download"><button class="download-quote" type="button" data-download-service-quote="'+receiptEscape(item.id)+'">⬇ Download LEOGO Quotation PDF</button>'+(item.quote_reference?'<small>'+receiptEscape(item.quote_reference)+(item.quote_valid_until?' · Valid until '+receiptEscape(item.quote_valid_until):'')+'</small>':'')+'</div>':'')+
      (item.request_status==='quoted'?'<div class="customer-service-quote-actions">'+(serviceQuoteExpired(item)?'<p>Quotation expired. Contact LEOGO for an updated quotation.</p>':'<button type="button" data-service-quote-decision="'+receiptEscape(item.id)+'" data-accept="true">Accept '+receiptEscape(money(item.provider_quote_kes))+'</button>')+'<button class="reject" type="button" data-service-quote-decision="'+receiptEscape(item.id)+'" data-accept="false">Reject Quotation</button></div>':'')+
      (['payment_rejected','awaiting_payment_verification'].includes(item.request_status)?'<button type="button" data-service-fee-correction="'+receiptEscape(item.id)+'">Correct request fee reference</button>':'')+serviceCompletionHtml(item)+
      customerServiceReviewActionHtml(item)+
      '</article>'
    ).join('');
    const productContainer=document.getElementById('customerMarketplaceOrders');
    const productVisible=productContainer&&productContainer.innerHTML.trim();
    const empty=document.getElementById('customerActivityEmpty');
    if(empty)empty.hidden=Boolean(rows.length||productVisible);
  };
  document.addEventListener('click',async event=>{
    const details=event.target.closest?.('[data-service-completion-details]');
    const dispute=event.target.closest?.('[data-service-completion-dispute]');
    const fee=event.target.closest?.('[data-service-fee-correction]');
    const b=details||dispute||fee;if(!b)return;
    b.disabled=true;
    try{
      const rpc=window.leogoAuth.client;
      if(details){
        const id=b.dataset.serviceCompletionDetails;
        const {data,error}=await rpc.rpc('customer_get_service_completion_payment',{p_request_id:id});if(error)throw error;
        if(!data?.destination)throw new Error('Official LEOGO payment destination is not available. Contact Customer Care before paying.');
        const panel=document.querySelector('[data-service-completion-instructions="'+id+'"]');
        panel.innerHTML=servicePaymentDestinationHtml(data.destination);
        window.leogoPayments?.renderInstructions(panel,data.destination,'Service Labour Payment Instructions');
        const form=document.querySelector('[data-service-completion-form="'+id+'"]');if(form)form.hidden=false;
      }else if(dispute){
        const reason=window.prompt('What problem remains with the service? Do not pay until resolved.','');
        if(reason===null)return;
        const {error}=await rpc.rpc('customer_dispute_service_completion',{p_request_id:b.dataset.serviceCompletionDispute,p_reason:reason.trim()});if(error)throw error;
        await loadCustomerServiceRequests();
      }else{
        const reference=window.prompt('Enter the corrected official payment reference. Do not pay again if you already paid.','');
        if(reference===null)return;
        const {error}=await rpc.rpc('customer_retry_service_request_fee',{p_request_id:b.dataset.serviceFeeCorrection,p_payment_reference:reference.trim()});if(error)throw error;
        await loadCustomerServiceRequests();
      }
    }catch(error){window.alert(error?.message||'Service action could not be saved.');}finally{b.disabled=false;}
  });
  document.addEventListener('submit',async event=>{
    const form=event.target.closest?.('[data-service-completion-form]');if(!form)return;
    event.preventDefault();if(!form.reportValidity())return;
    const button=form.querySelector('button[type="submit"]');button.disabled=true;
    try{
      const {error}=await window.leogoAuth.client.rpc('customer_confirm_service_completion',{p_request_id:form.dataset.serviceCompletionForm,p_payment_reference:form.elements.reference.value.trim()});
      if(error)throw error;await loadCustomerServiceRequests();
    }catch(error){window.alert(error?.message||'Confirmation could not be recorded.');}finally{button.disabled=false;}
  });
  const serviceQuoteLocationText=(item)=>[
    item.service_location,
    item.service_town_estate,
    item.service_sub_county,
    item.service_county
  ].filter(Boolean).join(', ');

  const downloadServiceQuotationPdf=async(item,button)=>{
    if(!item?.provider_quote_kes)return;
    const JsPdf=window.jspdf?.jsPDF;
    if(!JsPdf){
      window.alert('PDF generator is still loading. Refresh the page and try again.');
      return;
    }
    const original=button?.textContent;
    if(button){button.disabled=true;button.textContent='Preparing PDF…';}
    try{
      const doc=new JsPdf({unit:'mm',format:'a4'});
      const pageW=210;
      const margin=15;
      const navy=[7,21,47],orange=[255,114,0],muted=[92,105,124],light=[244,247,251];

      doc.setFillColor(...navy);doc.rect(0,0,pageW,41,'F');
      doc.setFillColor(...orange);doc.rect(0,41,pageW,3,'F');

      const logo=await getReceiptLogoDataUrl();
      if(logo){
        doc.setFillColor(255,255,255);doc.roundedRect(margin,8,27,25,3,3,'F');
        try{doc.addImage(logo,'JPEG',margin+2,10,23,21,undefined,'FAST');}catch(_error){}
      }
      doc.setTextColor(255,255,255);doc.setFont('helvetica','bold');doc.setFontSize(15);
      doc.text('LEOGO DIGITAL MARKET',48,17);
      doc.setFont('helvetica','normal');doc.setFontSize(9);doc.text('Any market to your Door Step.',48,24);
      doc.setTextColor(...orange);doc.setFont('helvetica','bold');doc.setFontSize(10);doc.text('SERVICE QUOTATION',195,16,{align:'right'});
      doc.setTextColor(255,255,255);doc.setFontSize(9);doc.text(item.quote_reference||('QT-'+item.request_reference),195,24,{align:'right'});

      let y=54;
      const sectionTitle=(title)=>{
        doc.setTextColor(...orange);doc.setFont('helvetica','bold');doc.setFontSize(8);doc.text(title.toUpperCase(),margin,y);
        y+=4;
        doc.setDrawColor(222,228,238);doc.line(margin,y,pageW-margin,y);y+=6;
      };
      const field=(label,value,x,w)=>{
        doc.setTextColor(...muted);doc.setFont('helvetica','bold');doc.setFontSize(7);doc.text(label.toUpperCase(),x,y);
        doc.setTextColor(...navy);doc.setFont('helvetica','normal');doc.setFontSize(9);
        const lines=doc.splitTextToSize(String(value||'—'),w);
        doc.text(lines,x,y+5);
        return Math.max(10,lines.length*4.2+7);
      };
      const twoFields=(aLabel,aValue,bLabel,bValue)=>{
        const h=Math.max(field(aLabel,aValue,margin,82),field(bLabel,bValue,110,85));
        y+=h;
      };

      sectionTitle('Quotation Details');
      twoFields('Quotation No.',item.quote_reference||('QT-'+item.request_reference),'Date Issued',item.quoted_at?new Date(item.quoted_at).toLocaleDateString('en-KE'):'—');
      twoFields('Service Request',item.request_reference,'Valid Until',item.quote_valid_until||'Not specified');

      sectionTitle('Customer & Service');
      twoFields('Customer',item.customer_name||'LEOGO Customer','Phone',item.customer_phone||'—');
      twoFields('Requested Service',item.service_name||'Service','Preferred Schedule',(item.preferred_date||'Flexible date')+(item.preferred_time?' · '+String(item.preferred_time).slice(0,5):''));

      sectionTitle('Service Location');
      const loc=serviceQuoteLocationText(item)||'Not provided';
      y+=field('Service Location',loc,margin,180);
      if(item.nearest_landmark)y+=field('Nearest Landmark',item.nearest_landmark,margin,180);
      if(item.location_description)y+=field('Location Description',item.location_description,margin,180);
      const coords=(item.latitude!=null&&item.longitude!=null)?String(item.latitude)+', '+String(item.longitude):'';
      if(coords)y+=field('Coordinates',coords,margin,180);

      sectionTitle('Service Provider');
      twoFields('Provider / Business',item.business_name||'LEOGO Service Provider','Provider Location',item.provider_location||'—');

      if(y>210){doc.addPage();y=20;}
      sectionTitle('Quotation');
      doc.setFillColor(...light);doc.roundedRect(margin,y,180,27,3,3,'F');
      doc.setTextColor(...muted);doc.setFont('helvetica','bold');doc.setFontSize(8);doc.text('TOTAL QUOTED AMOUNT',margin+8,y+9);
      doc.setTextColor(...navy);doc.setFontSize(19);doc.text(money(item.provider_quote_kes),margin+8,y+20);
      y+=36;
      if(item.provider_quote_notes){
        sectionTitle('Scope / Notes / Conditions');
        doc.setTextColor(...navy);doc.setFont('helvetica','normal');doc.setFontSize(9);
        const lines=doc.splitTextToSize(item.provider_quote_notes,180);
        if(y+lines.length*4.2>270){doc.addPage();y=20;}
        doc.text(lines,margin,y);y+=lines.length*4.2+8;
      }

      if(y>245){doc.addPage();y=20;}
      doc.setFillColor(255,247,237);doc.roundedRect(margin,y,180,22,3,3,'F');
      doc.setTextColor(118,76,20);doc.setFontSize(8);doc.setFont('helvetica','normal');
      const note='This quotation was generated through LEOGO DIGITAL MARKET from the quotation submitted by the service provider. Acceptance is recorded through the customer account.';
      doc.text(doc.splitTextToSize(note,166),margin+7,y+7);

      const mapUrl=coords?'https://www.google.com/maps?q='+encodeURIComponent(coords):(/^https:\/\/[^\s]+$/i.test(item.map_link||'')?item.map_link:'');
      if(mapUrl){
        y+=29;doc.setTextColor(13,90,167);doc.setFont('helvetica','bold');doc.setFontSize(8);
        doc.textWithLink('Open pinned service location in Google Maps',margin,y,{url:mapUrl});
      }

      const pages=doc.getNumberOfPages();
      for(let page=1;page<=pages;page++){
        doc.setPage(page);
        doc.setFillColor(...navy);doc.rect(0,287,210,10,'F');
        doc.setTextColor(255,255,255);doc.setFont('helvetica','normal');doc.setFontSize(7);
        doc.text('LEOGO DIGITAL MARKET · Service Quotation · '+(item.quote_reference||item.request_reference),15,293);
        doc.text('Page '+page+' of '+pages,195,293,{align:'right'});
      }

      doc.save((item.quote_reference||item.request_reference||'LEOGO-quotation')+'-service-quotation.pdf');
    }catch(error){
      console.error('Quotation PDF error:',error);
      window.alert(error?.message||'Quotation PDF could not be created.');
    }finally{
      if(button){button.disabled=false;button.textContent=original;}
    }
  };

  document.addEventListener('click',(event)=>{
    const button=event.target.closest?.('[data-download-service-quote]');
    if(!button)return;
    const item=customerServiceRequests.find((row)=>row.id===button.dataset.downloadServiceQuote);
    if(item)downloadServiceQuotationPdf(item,button);
  });

  document.addEventListener('click',async(event)=>{
    const button=event.target.closest?.('[data-service-quote-decision]');if(!button)return;
    button.disabled=true;
    try{
      const accept=button.dataset.accept==='true';
      const {error}=await window.leogoAuth.client.rpc('customer_decide_service_quote',{p_request_id:button.dataset.serviceQuoteDecision,p_accept:accept});
      if(error)throw error;
      await loadCustomerServiceRequests();
    }catch(error){window.alert(error?.message||'Quotation decision could not be saved.');button.disabled=false;}
  });
  const transportVehicleDetailsModal=document.getElementById('transportVehicleDetailsModal');
  let activeTransportVehicleDetail=null;
  const closeTransportVehicleDetails=()=>{
    if(!transportVehicleDetailsModal)return;
    transportVehicleDetailsModal.classList.remove('open');
    transportVehicleDetailsModal.setAttribute('aria-hidden','true');
    document.body.style.overflow='';
    activeTransportVehicleDetail=null;
  };
  const openTransportVehicleDetails=(vehicleId)=>{
    const item=customerPublicTransportVehicles.find((row)=>String(row.vehicle_id)===String(vehicleId));
    if(!item||!transportVehicleDetailsModal)return;
    activeTransportVehicleDetail=item;
    document.getElementById('transportVehicleDetailsTitle').textContent=(item.vehicle_type||'Transport Vehicle')+(item.registration_number?' · '+item.registration_number:'');
    document.getElementById('transportVehicleDetailsProvider').textContent=item.provider_name||'Approved Transport Provider';
    const mapLink=item.waiting_point_map_link||((item.waiting_point_latitude!=null&&item.waiting_point_longitude!=null)?('https://www.google.com/maps?q='+item.waiting_point_latitude+','+item.waiting_point_longitude):'');
    document.getElementById('transportVehicleDetailsBody').innerHTML=
      '<div class="customer-service-request-meta">'+
        '<div><small>MAKE / MODEL</small><strong>'+receiptEscape(item.make_model||'—')+'</strong></div>'+
        '<div><small>COLOUR</small><strong>'+receiptEscape(item.colour||'—')+'</strong></div>'+
        '<div><small>CAPACITY</small><strong>'+receiptEscape(item.capacity_description||'—')+'</strong></div>'+
      '</div>'+
      '<p><strong>Services:</strong> '+receiptEscape((item.service_types||item.services_offered||[]).map((v)=>String(v).replaceAll('_',' ')).join(', ')||'Transport & Parcel Delivery')+'</p>'+
      '<p><strong>Service area:</strong> '+receiptEscape(item.service_area||[item.town,item.county].filter(Boolean).join(', ')||'—')+'</p>'+
      '<div class="service-location-box"><div class="service-location-heading"><div><span>📍 WAITING POINT / STAGE</span><strong>'+receiptEscape(item.waiting_point_name||'Waiting point not provided')+'</strong><small>This is the public stage/waiting point submitted for this vehicle.</small></div></div>'+
      '<div class="customer-service-request-meta"><div><small>LATITUDE</small><strong>'+receiptEscape(item.waiting_point_latitude??'—')+'</strong></div><div><small>LONGITUDE</small><strong>'+receiptEscape(item.waiting_point_longitude??'—')+'</strong></div></div>'+
      (mapLink?'<p><a class="download-quote" href="'+receiptEscape(mapLink)+'" target="_blank" rel="noopener noreferrer">📍 Open Waiting Point in Google Maps ↗</a></p>':'')+
      '</div>'+
      '<p><strong>Customer rating:</strong> '+receiptEscape(serviceReviewSummaryText(item.rating_average,item.rating_count))+'</p>'+
      '<button type="button" class="leogo-partner-share-button" data-share-partner data-partner-type="transport" data-partner-id="'+receiptEscape(item.provider_id||'')+'" data-partner-name="'+receiptEscape(item.provider_name||'Transport Provider')+'">↗ Share this Transport Provider</button>';
    transportVehicleDetailsModal.classList.add('open');
    transportVehicleDetailsModal.setAttribute('aria-hidden','false');
    document.body.style.overflow='hidden';
  };
  document.addEventListener('click',(event)=>{
    const viewButton=event.target.closest?.('[data-view-transport-vehicle]');
    if(viewButton)openTransportVehicleDetails(viewButton.dataset.viewTransportVehicle);
    if(event.target.closest?.('[data-close-transport-vehicle-details]'))closeTransportVehicleDetails();
  });
  document.getElementById('transportVehicleDetailsRequestButton')?.addEventListener('click',()=>{
    const vehicleId=activeTransportVehicleDetail?.vehicle_id;
    closeTransportVehicleDetails();
    if(vehicleId)openTransportRequestModal(vehicleId);
  });

  const transportRequestStatusText=(value)=>({
    submitted:'Waiting for Admin assignment',
    assigned:'Assigned · waiting for transport price',
    quoted:'Price received · your approval required',
    accepted:'Price accepted · provider may start',
    declined:'Provider declined · waiting for reassignment',
    picked_up:'Picked up',
    in_transit:'In transit',
    completed:'Completed',
    cancelled:'Cancelled'
  }[value]||String(value||'').replaceAll('_',' '));

  const transportCoordinatesFromLink=(value='')=>{
    const text=String(value||'').trim();
    const direct=text.match(/^\s*(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)\s*$/);
    if(direct)return {lat:Number(direct[1]),lng:Number(direct[2])};
    const maps=text.match(/(?:@|q=|query=)(-?\d{1,2}(?:\.\d+)?)[,%2C\s]+(-?\d{1,3}(?:\.\d+)?)/i);
    return maps?{lat:Number(maps[1]),lng:Number(maps[2])}:null;
  };
  let activeTransportDistanceVehicle=null;
  let transportDistanceGuidanceRequest=0;
  const refreshTransportDistanceGuidancePreview=async()=>{
    const target=document.getElementById('transportDistanceGuidancePreview');
    if(!target)return;
    const request=++transportDistanceGuidanceRequest;
    const pickup=transportCoordinatesFromLink(document.getElementById('transportPickupMapLink')?.value);
    const destination=transportCoordinatesFromLink(document.getElementById('transportDestinationMapLink')?.value);
    if(!pickup||!destination||!activeTransportDistanceVehicle?.vehicle_id){
      target.textContent='Pin both points to see the approximate distance and mode-specific base guide. The provider quote remains the actual transport charge.';
      return;
    }
    target.textContent='Calculating approximate distance and guidance…';
    try{
      const {data,error}=await window.leogoAuth.client.rpc('customer_get_transport_distance_guidance',{
        p_vehicle_id:activeTransportDistanceVehicle.vehicle_id,
        p_pickup_latitude:pickup.lat,p_pickup_longitude:pickup.lng,
        p_destination_latitude:destination.lat,p_destination_longitude:destination.lng
      });
      if(error)throw error;
      if(request!==transportDistanceGuidanceRequest)return;
      if(!data?.available){target.textContent='Pin both points to see the distance estimate.';return;}
      const km=Number(data.distance_km||0).toLocaleString('en-KE',{maximumFractionDigits:1});
      target.textContent=data.guidance_available
        ? 'Approx. '+km+' km · '+String(data.vehicle_type||'Selected transport means')+' base guide: '+money(data.guidance_amount_kes)+'. Guidance only; the provider’s quote remains the actual price for your approval. Approximate straight-line distance.'
        : 'Approx. '+km+' km. No base guide is configured for this transport means yet; the provider’s quote will be the actual price for your approval. Approximate straight-line distance.';
    }catch(error){
      if(request===transportDistanceGuidanceRequest)target.textContent='Distance guidance is temporarily unavailable. The provider will still submit the actual quote for your approval.';
    }
  };
  const setTransportPinnedLocation=(type,lat,lng)=>{
    const latitude=Number(lat),longitude=Number(lng);
    const isPickup=type==='pickup';
    const input=document.getElementById(isPickup?'transportPickupMapLink':'transportDestinationMapLink');
    const statusTarget=document.getElementById(isPickup?'transportPickupPinStatus':'transportDestinationPinStatus');
    if(!Number.isFinite(latitude)||latitude<-90||latitude>90||!Number.isFinite(longitude)||longitude<-180||longitude>180){
      if(statusTarget)statusTarget.textContent='Invalid coordinates. Try pinning again or paste a valid Maps link.';
      return false;
    }
    const link='https://www.google.com/maps?q='+latitude.toFixed(7)+','+longitude.toFixed(7);
    if(input)input.value=link;
    if(statusTarget)statusTarget.textContent='✓ Pinned: '+latitude.toFixed(7)+', '+longitude.toFixed(7);
    void refreshTransportDistanceGuidancePreview();
    return true;
  };

  const pinTransportCustomerLocation=(type)=>{
    const isPickup=type==='pickup';
    const statusTarget=document.getElementById(isPickup?'transportPickupPinStatus':'transportDestinationPinStatus');
    if(!navigator.geolocation){
      if(statusTarget)statusTarget.textContent='This browser cannot access location. Paste a Maps link or coordinates instead.';
      return;
    }
    if(statusTarget)statusTarget.textContent='Getting your current location…';
    navigator.geolocation.getCurrentPosition((position)=>{
      setTransportPinnedLocation(type,position.coords.latitude,position.coords.longitude);
    },(error)=>{
      if(statusTarget)statusTarget.textContent=error.code===1
        ? 'Location permission was not granted. Allow location access or paste a Maps link.'
        : 'Your location could not be detected. Try again or paste a Maps link.';
    },{enableHighAccuracy:true,timeout:15000,maximumAge:10000});
  };

  document.getElementById('pinTransportPickupLocation')?.addEventListener('click',()=>pinTransportCustomerLocation('pickup'));
  document.getElementById('pinTransportDestinationLocation')?.addEventListener('click',()=>pinTransportCustomerLocation('destination'));
  document.getElementById('transportPickupMapLink')?.addEventListener('change',(event)=>{
    const coords=transportCoordinatesFromLink(event.currentTarget.value);
    if(coords)setTransportPinnedLocation('pickup',coords.lat,coords.lng);
  });
  document.getElementById('transportDestinationMapLink')?.addEventListener('change',(event)=>{
    const coords=transportCoordinatesFromLink(event.currentTarget.value);
    if(coords)setTransportPinnedLocation('destination',coords.lat,coords.lng);
    else void refreshTransportDistanceGuidancePreview();
  });
  document.getElementById('transportPickupMapLink')?.addEventListener('input',()=>void refreshTransportDistanceGuidancePreview());
  document.getElementById('transportDestinationMapLink')?.addEventListener('input',()=>void refreshTransportDistanceGuidancePreview());

  const closeTransportRequestModal=()=>{
    if(!transportRequestModal)return;
    transportRequestModal.classList.remove('open');
    transportRequestModal.setAttribute('aria-hidden','true');
    document.body.style.overflow='';
    activeTransportDistanceVehicle=null;
    transportDistanceGuidanceRequest++;
  };

  const renderTransportPickupSubCounties=(preferred='')=>{
    const county=document.getElementById('transportPickupCounty');
    const sub=document.getElementById('transportPickupSubCounty');
    if(!county||!sub)return;
    const options=serviceLocationSubCounties.filter((item)=>item.county_code===county.value);
    sub.disabled=!county.value;
    sub.innerHTML=county.value
      ? '<option value="">Select sub-county</option>'+options.map((item)=>'<option value="'+receiptEscape(item.code)+'">'+receiptEscape(item.name)+'</option>').join('')
      : '<option value="">Choose a county first</option>';
    if(preferred&&options.some((item)=>item.code===preferred))sub.value=preferred;
  };
  document.getElementById('transportPickupCounty')?.addEventListener('change',()=>renderTransportPickupSubCounties());

  const openTransportRequestModal=async(vehicleId)=>{
    const client=window.leogoAuth?.client;
    if(!client)return;
    let user=window.leogoAuth?.getUser?.()||null;
    if(!user){const session=await client.auth.getSession();user=session.data?.session?.user||null;}
    if(!user){openCustomerShell('auth');return;}
    const item=customerPublicTransportVehicles.find((row)=>String(row.vehicle_id)===String(vehicleId));
    if(!item)return;
    activeTransportDistanceVehicle=item;
    transportRequestForm?.reset();
    document.getElementById('transportRequestProviderId').value=item.provider_id||'';
    document.getElementById('transportRequestVehicleId').value=item.vehicle_id||'';
    document.getElementById('transportRequestProvider').textContent=(item.provider_name||'Approved Transport Provider')+' · '+(item.vehicle_type||'Vehicle')+(item.registration_number?' · '+item.registration_number:'');
    const services=Array.from(new Set([...(item.service_types||[]),...(item.services_offered||[])]));
    document.getElementById('transportRequestServiceType').innerHTML='<option value="">Choose service</option>'+services.map((value)=>'<option value="'+receiptEscape(value)+'">'+receiptEscape(String(value).replaceAll('_',' '))+'</option>').join('');
    try{
      await loadServiceLocationDirectory();
      const county=document.getElementById('transportPickupCounty');
      county.innerHTML='<option value="">Select county</option>'+serviceLocationCounties.map((row)=>'<option value="'+receiptEscape(row.code)+'">'+receiptEscape(row.name)+'</option>').join('');
      const profileResult=await client.from('customer_profiles').select('county,sub_county,county_code,sub_county_code,estate').eq('user_id',user.id).maybeSingle();
      const profile=profileResult.data||null;
      if(profile){
        const countyCode=profile.county_code||serviceLocationCounties.find((row)=>row.name===profile.county)?.code||'';
        county.value=countyCode;
        renderTransportPickupSubCounties(profile.sub_county_code||serviceLocationSubCounties.find((row)=>row.county_code===countyCode&&row.name===profile.sub_county)?.code||'');
        document.getElementById('transportPickupTownEstate').value=profile.estate||'';
      }
    }catch(error){console.warn('Transport pickup location could not prefill:',error);}
    const date=document.getElementById('transportPreferredDate');if(date)date.min=new Date().toISOString().slice(0,10);
    const target=document.getElementById('transportRequestStatus');if(target){target.textContent='';target.className='service-request-status';}
    void refreshTransportDistanceGuidancePreview();
    transportRequestModal.classList.add('open');
    transportRequestModal.setAttribute('aria-hidden','false');
    document.body.style.overflow='hidden';
  };

  document.addEventListener('click',(event)=>{
    const request=event.target.closest?.('[data-request-transport]');
    if(request)openTransportRequestModal(request.dataset.requestTransport);
    if(event.target.closest?.('[data-close-transport-request]'))closeTransportRequestModal();
  });

  transportRequestForm?.addEventListener('submit',async(event)=>{
    event.preventDefault();
    if(!transportRequestForm.reportValidity())return;
    const submit=document.getElementById('submitTransportRequest');
    const target=document.getElementById('transportRequestStatus');
    const original=submit.textContent;submit.disabled=true;submit.textContent='Submitting…';
    if(target){target.textContent='';target.className='service-request-status';}
    try{
      const pickupCoords=transportCoordinatesFromLink(document.getElementById('transportPickupMapLink').value);
      const destinationCoords=transportCoordinatesFromLink(document.getElementById('transportDestinationMapLink').value);
      const county=document.getElementById('transportPickupCounty');
      const sub=document.getElementById('transportPickupSubCounty');
      const {data,error}=await window.leogoAuth.client.rpc('customer_create_transport_request',{
        p_provider_id:document.getElementById('transportRequestProviderId').value,
        p_vehicle_id:document.getElementById('transportRequestVehicleId').value,
        p_service_type:document.getElementById('transportRequestServiceType').value,
        p_pickup_location:document.getElementById('transportPickupLocation').value.trim(),
        p_destination_location:document.getElementById('transportDestinationLocation').value.trim(),
        p_preferred_date:document.getElementById('transportPreferredDate').value||null,
        p_preferred_time:document.getElementById('transportPreferredTime').value||null,
        p_pickup_county:county?.selectedOptions?.[0]?.textContent||null,
        p_pickup_sub_county:sub?.selectedOptions?.[0]?.textContent||null,
        p_pickup_town_estate:document.getElementById('transportPickupTownEstate').value.trim()||null,
        p_pickup_map_link:document.getElementById('transportPickupMapLink').value.trim()||null,
        p_pickup_latitude:pickupCoords?.lat??null,
        p_pickup_longitude:pickupCoords?.lng??null,
        p_destination_map_link:document.getElementById('transportDestinationMapLink').value.trim()||null,
        p_destination_latitude:destinationCoords?.lat??null,
        p_destination_longitude:destinationCoords?.lng??null,
        p_parcel_description:document.getElementById('transportParcelDescription').value.trim()||null,
        p_parcel_weight_kg:document.getElementById('transportParcelWeight').value?Number(document.getElementById('transportParcelWeight').value):null,
        p_passenger_count:document.getElementById('transportPassengerCount').value?Number(document.getElementById('transportPassengerCount').value):null,
        p_customer_notes:document.getElementById('transportCustomerNotes').value.trim()||null
      });
      if(error)throw error;
      target.textContent='✓ Transport request '+data.request_reference+' submitted to LEOGO Admin.';
      target.classList.add('success');
      await loadCustomerTransportRequests();
      window.setTimeout(()=>{closeTransportRequestModal();openCustomerShell('orders');},700);
    }catch(error){
      target.textContent=error?.message||'Transport request could not be submitted.';
      target.classList.add('error');
    }finally{submit.disabled=false;submit.textContent=original;}
  });

  const filteredCustomerTransportRequests=()=>{
    let rows=customerTransportRequests;
    if(customerActivityFilter==='products'||customerActivityFilter==='services')return [];
    if(customerActivityFilter==='active')rows=rows.filter((r)=>!['completed','cancelled'].includes(r.request_status));
    if(customerActivityFilter==='completed')rows=rows.filter((r)=>r.request_status==='completed');
    if(customerActivityFilter==='cancelled')rows=rows.filter((r)=>r.request_status==='cancelled');
    return rows;
  };
  const renderCustomerTransportRequests=()=>{
    const target=document.getElementById('customerTransportRequests');
    const rows=filteredCustomerTransportRequests();
    const active=customerTransportRequests.filter((r)=>!['completed','cancelled'].includes(r.request_status)).length;
    const dash=document.getElementById('customerTransportDashboardCount');if(dash)dash.textContent=active;
    const dashText=document.getElementById('customerTransportDashboardText');if(dashText)dashText.textContent=active?active+' active booking(s)':'No active bookings';
    const activityCount=document.getElementById('customerTransportActivityCount');if(activityCount)activityCount.textContent=customerTransportRequests.length;
    if(target)target.innerHTML=rows.map((item)=>
      '<article class="customer-service-request-card" data-customer-transport-request="'+receiptEscape(item.id)+'"><header><div><strong>'+receiptEscape(item.request_reference)+'</strong><small>'+receiptEscape(customerOrderFormatDate(item.created_at))+' · '+receiptEscape(String(item.service_type||'Transport').replaceAll('_',' '))+'</small></div><b>'+receiptEscape(transportRequestStatusText(item.request_status))+'</b></header>'+
      '<div class="customer-service-request-meta"><div><small>PROVIDER</small><strong>'+receiptEscape(item.assigned_provider_name||item.requested_provider_name||'Waiting for Admin')+'</strong></div><div><small>VEHICLE</small><strong>'+receiptEscape(item.assigned_vehicle_label||item.requested_vehicle_label||'To be assigned')+'</strong></div><div><small>ROUTE</small><strong>'+receiptEscape(item.pickup_location)+' → '+receiptEscape(item.destination_location)+'</strong></div></div>'+
      (item.distance_km!=null?'<p><strong>Approx. distance:</strong> '+receiptEscape(Number(item.distance_km).toLocaleString('en-KE',{maximumFractionDigits:1}))+' km'+(item.distance_guidance_amount_kes!=null?' · <strong>Mode base guide:</strong> '+money(item.distance_guidance_amount_kes)+' (guidance only)':'')+'. The provider’s quoted price remains the actual charge for approval.</p>':'')+
      '<small><strong>Preferred schedule:</strong> '+receiptEscape((item.preferred_date||'Flexible date')+(item.preferred_time?' · '+String(item.preferred_time).slice(0,5):''))+'</small>'+
      (item.assigned_provider_phone?'<small><strong>Provider phone:</strong> '+receiptEscape(item.assigned_provider_phone)+'</small>':'')+
      (item.provider_quote_kes!=null?'<div class="customer-service-request-meta transport-customer-quote"><div><small>TRANSPORT COST</small><strong>'+money(item.provider_quote_kes)+'</strong></div><div><small>LEOGO SERVICE FEE</small><strong>'+money(item.quote_customer_service_fee_kes||0)+' ('+receiptEscape(item.quote_customer_service_fee_percent||0)+'%)</strong></div><div><small>TOTAL TO CUSTOMER</small><strong>'+money(item.quote_customer_total_kes||0)+'</strong></div></div>':'')+
      (item.provider_quote_kes!=null?'<p><strong>Transport quote:</strong> Provider cost '+money(item.provider_quote_kes)+' + LEOGO service fee '+money(item.quote_customer_service_fee_kes||0)+' = <strong>'+money(item.quote_customer_total_kes||0)+'</strong>.</p>':'')+
      (item.request_status==='quoted'
        ? '<div class="customer-service-quote-actions transport-price-decision"><button type="button" data-transport-quote-decision="'+receiptEscape(item.id)+'" data-accept="true">Accept Total '+receiptEscape(money(item.quote_customer_total_kes||0))+'</button><button class="reject" type="button" data-transport-quote-decision="'+receiptEscape(item.id)+'" data-accept="false">Decline Price</button><small>The Transport Provider cannot start the job until you accept this price.</small></div>'
        : '')+
      (item.provider_notes?'<p><strong>Provider update:</strong> '+receiptEscape(item.provider_notes)+'</p>':'')+
      (item.admin_notes?'<p><strong>Admin note:</strong> '+receiptEscape(item.admin_notes)+'</p>':'')+
      (item.request_status==='completed'
        ? (!item.review_id
          ? '<div class="customer-service-review-action"><button type="button" data-rate-transport-request="'+receiptEscape(item.id)+'">★ Rate Transport Service</button><small>Verified completed LEOGO booking. Your review goes to Admin before publication.</small></div>'
          : item.review_status==='submitted'
            ? '<div class="customer-service-review-state pending"><strong>'+receiptEscape(serviceReviewStars(item.review_rating))+' '+receiptEscape(item.review_rating)+'/5</strong><small>Transport review awaiting LEOGO Admin approval.</small></div>'
            : item.review_status==='approved'
              ? '<div class="customer-service-review-state approved"><strong>'+receiptEscape(serviceReviewStars(item.review_rating))+' '+receiptEscape(item.review_rating)+'/5</strong><small>Approved and visible in Service Reviews.</small></div>'
              : '<div class="customer-service-review-state rejected"><strong>Review not published</strong><small>'+receiptEscape(item.review_admin_notes||'Review the Admin feedback and resubmit.')+'</small><button type="button" data-rate-transport-request="'+receiptEscape(item.id)+'">Edit & Resubmit Review</button></div>')
        : '')+
      '</article>'
    ).join('');
    const empty=document.getElementById('customerActivityEmpty');
    const products=document.getElementById('customerMarketplaceOrders')?.innerHTML.trim();
    const services=document.getElementById('customerServiceRequests')?.innerHTML.trim();
    if(empty)empty.hidden=Boolean(rows.length||products||services);
  };
  document.addEventListener('click',async(event)=>{
    const button=event.target.closest?.('[data-transport-quote-decision]');
    if(!button)return;
    const requestId=button.dataset.transportQuoteDecision;
    const accept=button.dataset.accept==='true';
    const item=customerTransportRequests.find((row)=>String(row.id)===String(requestId));
    if(!item)return;
    const confirmed=window.confirm(accept
      ? 'Accept the total transport price of '+money(item.quote_customer_total_kes||0)+'? The Transport Provider will then be allowed to start the job.'
      : 'Decline this transport price? The Transport Provider will be asked to submit a revised cost.');
    if(!confirmed)return;
    const original=button.textContent;
    button.disabled=true;
    button.textContent=accept?'Accepting…':'Declining…';
    try{
      const {error}=await window.leogoAuth.client.rpc('customer_decide_transport_quote',{
        p_request_id:requestId,
        p_accept:accept
      });
      if(error)throw error;
      await loadCustomerTransportRequests();
    }catch(error){
      window.alert(error?.message||'Your transport price decision could not be saved.');
    }finally{
      button.disabled=false;
      button.textContent=original;
    }
  });

  async function loadCustomerTransportRequests(){
    const client=window.leogoAuth?.client;if(!client)return;
    let user=window.leogoAuth?.getUser?.()||null;
    if(!user){const s=await client.auth.getSession();user=s.data?.session?.user||null;}
    if(!user){customerTransportRequests=[];renderCustomerTransportRequests();return;}
    const {data,error}=await client.rpc('customer_list_transport_requests');
    if(error){console.error('Transport requests could not load:',error);return;}
    customerTransportRequests=Array.isArray(data)?data:[];
    renderCustomerTransportRequests();
  }

  document.addEventListener('leogo:authchange',()=>window.setTimeout(()=>{loadPublicServices();loadCustomerServiceRequests();loadCustomerTransportRequests();},60));
  document.addEventListener('leogo:customer-data-refresh',()=>{loadCustomerServiceRequests();loadCustomerTransportRequests();});
  window.setTimeout(()=>{loadPublicServices();loadCustomerServiceRequests();loadCustomerTransportRequests();},550);

  const customerMobileMenu=document.getElementById('customerMobileMenu');
  const customerMobileMenuScrim=document.getElementById('customerMobileMenuScrim');
  const openCustomerMobileMenu=document.getElementById('openCustomerMobileMenu');
  const closeCustomerMobileMenu=document.getElementById('closeCustomerMobileMenu');

  const hideCustomerMobileMenu=({restoreFocus=false}={})=>{
    if(!customerMobileMenu) return;
    customerMobileMenu.classList.remove('open');
    customerMobileMenu.setAttribute('aria-hidden','true');
    customerMobileMenuScrim?.classList.remove('open');
    customerMobileMenuScrim?.setAttribute('aria-hidden','true');
    openCustomerMobileMenu?.setAttribute('aria-expanded','false');
    document.body.classList.remove('customer-mobile-menu-open');
    if(restoreFocus) openCustomerMobileMenu?.focus();
  };

  const showCustomerMobileMenu=()=>{
    if(!customerMobileMenu) return;
    closeCustomerNotifications?.();
    customerMobileMenu.classList.add('open');
    customerMobileMenu.setAttribute('aria-hidden','false');
    customerMobileMenuScrim?.classList.add('open');
    customerMobileMenuScrim?.setAttribute('aria-hidden','false');
    openCustomerMobileMenu?.setAttribute('aria-expanded','true');
    document.body.classList.add('customer-mobile-menu-open');
    window.setTimeout(()=>closeCustomerMobileMenu?.focus(),40);
  };

  openCustomerMobileMenu?.addEventListener('click',(event)=>{
    event.preventDefault();
    if(customerMobileMenu?.classList.contains('open')) hideCustomerMobileMenu({restoreFocus:true});
    else showCustomerMobileMenu();
  });
  closeCustomerMobileMenu?.addEventListener('click',()=>hideCustomerMobileMenu({restoreFocus:true}));
  customerMobileMenuScrim?.addEventListener('click',()=>hideCustomerMobileMenu({restoreFocus:true}));
  customerMobileMenu?.addEventListener('click',(event)=>{
    if(event.target.closest?.('[data-mobile-menu-close]')){
      hideCustomerMobileMenu();
    }
  });

  window.addEventListener('resize',()=>{
    if(window.innerWidth>900 && customerMobileMenu?.classList.contains('open')){
      hideCustomerMobileMenu();
    }
  });

  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && customerMobileMenu?.classList.contains('open')) {
      hideCustomerMobileMenu({restoreFocus:true});
      return;
    }
    if (event.key === 'Escape' && customerShellModal?.classList.contains('is-open')) closeCustomerShell();
  });

})();
