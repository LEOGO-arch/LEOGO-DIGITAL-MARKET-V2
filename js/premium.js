// LEOGO DIGITAL MARKET V2 — permanent Premium Customer account and renewable membership foundation.
(() => {
  'use strict';

  const auth = window.leogoAuth;
  const client = auth?.client;
  const consentKey = 'leogo_premium_18_consent';
  const consentOwnerKey = 'leogo_premium_18_consent_owner';
  const hasCurrentConsent = () => Boolean(currentUser && sessionStorage.getItem(consentKey)==='accepted' && sessionStorage.getItem(consentOwnerKey)===currentUser.id);
  const applicationForm = document.getElementById('premiumApplicationForm');
  const paymentForm = document.getElementById('premiumPaymentForm');
  const planList = document.getElementById('premiumPlanList');
  const applicationMessage = document.getElementById('premiumApplicationMessage');
  const paymentMessage = document.getElementById('premiumPaymentMessage');
  const paymentHistory = document.getElementById('premiumPaymentHistory');
  const selectedPlanId = document.getElementById('premiumSelectedPlanId');
  const selectedPlanSummary = document.getElementById('premiumSelectedPlanSummary');
  const applicationStatus = document.getElementById('premiumApplicationStatus');
  const paymentStatus = document.getElementById('premiumPaymentStatus');
  const membershipStatus = document.getElementById('premiumMembershipStatus');
  const membershipExpiry = document.getElementById('premiumMembershipExpiry');
  const membershipRemaining = document.getElementById('premiumMembershipRemaining');
  const headerBadge = document.getElementById('premiumHeaderBadge');
  const applicationToggle = document.getElementById('togglePremiumApplication');
  const setupGrid = document.getElementById('premiumSetupGrid');
  const applicationPlan = document.getElementById('premiumApplicationPlan');
  const applicationPaymentFields = document.getElementById('premiumApplicationPaymentFields');
  const applicationPaymentReference = document.getElementById('premiumApplicationPaymentReference');
  const applicationPaymentPaid = document.getElementById('premiumApplicationPaymentPaid');
  const applicationPaymentDestination = document.getElementById('premiumApplicationPaymentDestination');
  const paymentDestination = document.getElementById('premiumPaymentDestination');
  const meetupCreditForm = document.getElementById('premiumMeetupCreditForm');
  const meetupCreditSummary = document.getElementById('premiumMeetupCreditSummary');
  const meetupCreditMessage = document.getElementById('premiumMeetupCreditMessage');
  const profileDirectory = document.getElementById('premiumProfileDirectory');
  const directoryAccessBadge = document.getElementById('premiumDirectoryAccessBadge');
  let plans = [];
  let currentUser = null;
  let currentCustomer = null;
  let premiumPaymentDestination = null;
  let meetupBilling = null;
  let loadingFor = '';
  let premiumLoadVersion = 0;
  let premiumDirectoryVersion = 0;
  let premiumGalleryPhotos = [];
  let premiumGalleryIndex = 0;
  let premiumGalleryName = '';
  let premiumPeerChatRequestId = null;
  let premiumPeerChatProfile = null;
  let premiumPeerChatTimer = null;
  let premiumPeerChatLoading = false;
  let premiumPeerChatVersion = 0;
  let sharedPremiumProfileId = '';
  let sharedPremiumProfileName = '';

  const fields = {
    realName: document.getElementById('premiumRealName'),
    idNumber: document.getElementById('premiumIdNumber'),
    phone: document.getElementById('premiumPhone'),
    idDocument: document.getElementById('premiumIdDocument'),
    passportPhoto: document.getElementById('premiumPassportPhoto'),
    profilePicture: document.getElementById('premiumProfilePicture'),
    sex: document.getElementById('premiumSex'),
    age: document.getElementById('premiumAge'),
    location: document.getElementById('premiumLocation'),
    ageConsent: document.getElementById('premiumApplicationAgeConsent'),
    responsibilityConsent: document.getElementById('premiumApplicationResponsibilityConsent'),
    privacyConsent: document.getElementById('premiumApplicationPrivacyConsent')
  };

  const escapeHtml = (value = '') => String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#039;');

  const setMessage = (element, message = '', type = '') => {
    if (!element) return;
    element.textContent = message;
    element.classList.toggle('is-error', type === 'error');
    element.classList.toggle('is-success', type === 'success');
  };

  const prettyStatus = (value) => {
    if (!value) return 'Not started';
    return String(value).replaceAll('_', ' ').replace(/\b\w/g, (letter) => letter.toUpperCase());
  };

  const statusClass = (value) => {
    if (['approved', 'active', 'confirmed'].includes(value)) return 'status-approved';
    if (['submitted', 'under_review', 'pending'].includes(value)) return 'status-pending';
    if (['rejected', 'suspended', 'expired'].includes(value)) return 'status-rejected';
    return '';
  };

  const setStatusValue = (element, value, fallback) => {
    if (!element) return;
    element.textContent = value ? prettyStatus(value) : fallback;
    element.className = statusClass(value);
  };

  const formatMoney = (amount) => 'KSh ' + Number(amount || 0).toLocaleString('en-KE');
  const formatDate = (value) => value ? new Intl.DateTimeFormat('en-KE', {
    dateStyle: 'medium', timeStyle: 'short'
  }).format(new Date(value)) : '—';

  const durationLabel = (hours) => {
    const value = Number(hours || 0);
    if (value === 24) return '24 hours';
    if (value % 24 === 0) return `${value / 24} days`;
    return `${value} hours`;
  };

  const renderPremiumPaymentDestination = () => {
    const destination = premiumPaymentDestination;
    const number = window.leogoPayments?.paymentNumber(destination) || '';
    const message = destination && number
      ? `${window.leogoPayments.typeLabel(destination)}: ${number} · ${window.leogoPayments.destinationName(destination)}${destination.instructions ? ` · ${destination.instructions}` : ''}`
      : 'Premium payments are temporarily unavailable because Admin has not assigned an active payment account.';
    [applicationPaymentDestination, paymentDestination].forEach((element) => {
      if (element) {element.textContent = message; window.leogoPayments?.renderInstructions(element.parentElement,destination,'Premium Payment Instructions');}
    });
  };

  const renderMeetupBilling = (activeMembership=false) => {
    if (!meetupCreditSummary) return;
    const amount=Number(meetupBilling?.unit_amount_kes||200);
    const credits=Number(meetupBilling?.credits||0);
    const latest=meetupBilling?.latest_payment||{};
    const nextFree=meetupBilling?.next_free_at&&new Date(meetupBilling.next_free_at)>new Date()
      ? ` Next free meetup: ${formatDate(meetupBilling.next_free_at)}.` : '';
    meetupCreditSummary.textContent=`One accepted meetup per rolling 24 hours is included. Extra meetups cost ${formatMoney(amount)} each. Available paid credits: ${credits}.${nextFree}${latest.payment_status==='pending'?' Your latest payment is awaiting Admin confirmation.':''}`;
    if(meetupCreditForm)meetupCreditForm.hidden=!(activeMembership&&currentCustomer?.application_status==='approved');
  };

  const normalizeKenyanPhone = (value) => {
    const compact = String(value || '').replace(/[\s()-]/g, '');
    if (/^0[17]\d{8}$/.test(compact)) return '+254' + compact.slice(1);
    if (/^254[17]\d{8}$/.test(compact)) return '+' + compact;
    if (/^\+254[17]\d{8}$/.test(compact)) return compact;
    return '';
  };

  const safeExtension = (file) => {
    const byType = {
      'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf'
    };
    return byType[file?.type] || '';
  };

  const runOnce = async (form, label, task) => {
    if (!form || form.dataset.submitting === 'true') return;
    const button = form.querySelector('button[type="submit"]');
    form.dataset.submitting = 'true';
    if (button) {
      button.disabled = true;
      button.dataset.originalText = button.textContent;
      button.textContent = label;
    }
    try {
      await task();
    } finally {
      form.dataset.submitting = 'false';
      if (button) {
        button.disabled = form.dataset.locked === 'true';
        button.textContent = button.dataset.originalText || 'Submit';
      }
    }
  };

  const setApplicationOpen = (open) => {
    if (!applicationForm || !applicationToggle || !setupGrid) return;
    applicationForm.hidden = !open;
    setupGrid.classList.toggle('application-collapsed', !open);
    applicationToggle.setAttribute('aria-expanded', String(open));
    applicationToggle.textContent = open
      ? 'Hide Application Form'
      : (currentCustomer ? 'View My Premium Customer Application' : 'Apply for a Premium Customer Account');
    if (open) window.setTimeout(() => applicationForm.scrollIntoView({ behavior: 'smooth', block: 'start' }), 50);
  };

  const uploadPrivateFile = async (bucket, file, maxBytes) => {
    const extension = safeExtension(file);
    if (!extension) throw new Error('Unsupported file type. Please choose one of the listed formats.');
    if (file.size > maxBytes) throw new Error(`The selected file is larger than ${Math.round(maxBytes / 1048576)} MB.`);
    const path = `${currentUser.id}/${Date.now()}-${crypto.randomUUID()}.${extension}`;
    const { error } = await client.storage.from(bucket).upload(path, file, {
      cacheControl: '3600', contentType: file.type, upsert: false
    });
    if (error) throw error;
    return path;
  };

  const renderPlans = () => {
    if (!planList) return;
    if (!plans.length) {
      planList.innerHTML = '<p>No Premium subscription plan is currently active. Please contact LEOGO support.</p>';
      return;
    }
    planList.innerHTML = '';
    plans.forEach((plan) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'premium-plan-option';
      button.dataset.planId = plan.id;
      button.innerHTML = `<strong>${plan.name}</strong><b>${formatMoney(plan.amount_kes)}</b><span>${plan.description} · ${durationLabel(plan.duration_hours)} from Admin confirmation.</span>`;
      button.addEventListener('click', () => selectPlan(plan));
      planList.appendChild(button);
    });
    if (applicationPlan) {
      const previousValue = applicationPlan.value;
      applicationPlan.innerHTML = '<option value="">Choose later</option>' + plans.map((plan) =>
        `<option value="${plan.id}">${plan.name} — ${formatMoney(plan.amount_kes)} / ${durationLabel(plan.duration_hours)}</option>`
      ).join('');
      if (plans.some((plan) => plan.id === previousValue)) applicationPlan.value = previousValue;
    }
  };

  const loadPlans = async () => {
    if (!client) return;
    const { data, error } = await client.from('premium_plans')
      .select('id, code, name, description, amount_kes, duration_hours')
      .eq('is_active', true).order('display_order');
    if (error) {
      setMessage(paymentMessage, 'Current Premium rates could not be loaded. Please refresh and try again.', 'error');
      return;
    }
    plans = data || [];
    renderPlans();
  };

  const selectPlan = (plan) => {
    if (!currentCustomer || !['submitted', 'under_review', 'changes_requested', 'approved'].includes(currentCustomer.application_status)) {
      setMessage(paymentMessage, 'Submit your Premium Customer application before buying or renewing a plan here. You may also select an optional plan inside the application form.', 'error');
      setApplicationOpen(true);
      return;
    }
    document.querySelectorAll('.premium-plan-option').forEach((button) => {
      button.classList.toggle('active', button.dataset.planId === plan.id);
    });
    selectedPlanId.value = plan.id;
    selectedPlanSummary.textContent = `${plan.name}: ${formatMoney(plan.amount_kes)} for ${durationLabel(plan.duration_hours)}. The access period starts only after Admin confirmation.`;
    paymentForm.hidden = false;
    setMessage(paymentMessage, 'Paste the payment reference after paying, then submit it for Admin confirmation.');
  };

  const renderPaymentHistory = (payments) => {
    if (!paymentHistory) return;
    if (!payments?.length) {
      paymentHistory.innerHTML = '<p>No Premium payment submitted yet.</p>';
      return;
    }
    paymentHistory.innerHTML = payments.map((payment) => `
      <article><strong>${payment.plan_name} · ${formatMoney(payment.amount_kes)}</strong><span class="${statusClass(payment.payment_status)}">${prettyStatus(payment.payment_status)}</span><small>Submitted ${formatDate(payment.submitted_at)}</small></article>
    `).join('');
  };

  const setApplicationEditable = (editable) => {
    if (applicationForm) applicationForm.dataset.locked = editable ? 'false' : 'true';
    applicationForm?.querySelectorAll('input, select, textarea, button[type="submit"]').forEach((control) => {
      control.disabled = !editable;
    });
  };

  const showDirectoryMessage = (icon, title, message) => {
    if (!profileDirectory) return;
    profileDirectory.innerHTML = '';
    const empty = document.createElement('div');
    empty.className = 'premium-directory-empty';
    const iconElement = document.createElement('span');
    iconElement.textContent = icon;
    const titleElement = document.createElement('strong');
    titleElement.textContent = title;
    const messageElement = document.createElement('small');
    messageElement.textContent = message;
    empty.append(iconElement, titleElement, messageElement);
    profileDirectory.appendChild(empty);
  };

  const signedPremiumMediaUrl = async (path) => {
    if (!path) return '';
    const { data, error } = await client.storage.from('premium-profile-media').createSignedUrl(path, 600);
    return error ? '' : (data?.signedUrl || '');
  };

  const premiumPhotoViewer = document.getElementById('premiumPhotoViewer');
  const premiumPhotoViewerImage = document.getElementById('premiumPhotoViewerImage');
  const premiumPhotoViewerTitle = document.getElementById('premiumPhotoViewerTitle');
  const premiumPhotoCount = document.getElementById('premiumPhotoCount');
  const premiumPhotoThumbs = document.getElementById('premiumPhotoThumbs');

  const renderPremiumPhotoViewer = () => {
    if (!premiumGalleryPhotos.length || !premiumPhotoViewerImage) return;
    premiumGalleryIndex = Math.max(0, Math.min(premiumGalleryIndex, premiumGalleryPhotos.length - 1));
    const url = premiumGalleryPhotos[premiumGalleryIndex];
    premiumPhotoViewerImage.src = url;
    premiumPhotoViewerImage.alt = `${premiumGalleryName || 'Premium profile'} photo ${premiumGalleryIndex + 1}`;
    if (premiumPhotoViewerTitle) premiumPhotoViewerTitle.textContent = premiumGalleryName ? `${premiumGalleryName} · Photos` : 'Profile Photos';
    if (premiumPhotoCount) premiumPhotoCount.textContent = `${premiumGalleryIndex + 1} of ${premiumGalleryPhotos.length}`;
    if (premiumPhotoThumbs) {
      premiumPhotoThumbs.innerHTML = '';
      premiumGalleryPhotos.forEach((thumbUrl, index) => {
        const button = document.createElement('button');
        button.type = 'button';
        button.className = index === premiumGalleryIndex ? 'active' : '';
        button.setAttribute('aria-label', `View photo ${index + 1}`);
        const img = document.createElement('img');
        img.src = thumbUrl;
        img.alt = '';
        button.appendChild(img);
        button.addEventListener('click', () => {
          premiumGalleryIndex = index;
          renderPremiumPhotoViewer();
        });
        premiumPhotoThumbs.appendChild(button);
      });
    }
    const multiple = premiumGalleryPhotos.length > 1;
    const prev = document.getElementById('premiumPhotoPrev');
    const next = document.getElementById('premiumPhotoNext');
    if (prev) prev.hidden = !multiple;
    if (next) next.hidden = !multiple;
  };

  const openPremiumPhotoViewer = (profile) => {
    const photos = Array.isArray(profile?.galleryUrls) ? profile.galleryUrls.filter(Boolean) : [];
    if (!photos.length || !premiumPhotoViewer) return;
    premiumGalleryPhotos = photos;
    premiumGalleryIndex = 0;
    premiumGalleryName = profile.display_name || 'Premium Profile';
    premiumPhotoViewer.hidden = false;
    premiumPhotoViewer.setAttribute('aria-hidden', 'false');
    document.body.classList.add('premium-photo-viewer-open');
    renderPremiumPhotoViewer();
  };

  const closePremiumPhotoViewer = () => {
    if (!premiumPhotoViewer) return;
    premiumPhotoViewer.hidden = true;
    premiumPhotoViewer.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('premium-photo-viewer-open');
    if (premiumPhotoViewerImage) premiumPhotoViewerImage.removeAttribute('src');
    if (premiumPhotoThumbs) premiumPhotoThumbs.replaceChildren();
    const title=document.getElementById('premiumPhotoViewerTitle');if(title)title.textContent='Premium photos';
    premiumGalleryPhotos = [];
    premiumGalleryIndex = 0;
    premiumGalleryName = '';
  };

  const movePremiumPhoto = (direction) => {
    if (premiumGalleryPhotos.length < 2) return;
    premiumGalleryIndex = (premiumGalleryIndex + direction + premiumGalleryPhotos.length) % premiumGalleryPhotos.length;
    renderPremiumPhotoViewer();
  };

  document.getElementById('closePremiumPhotoViewer')?.addEventListener('click', closePremiumPhotoViewer);
  premiumPhotoViewer?.querySelectorAll('[data-close-premium-photos]').forEach((element) => element.addEventListener('click', closePremiumPhotoViewer));
  document.getElementById('premiumPhotoPrev')?.addEventListener('click', () => movePremiumPhoto(-1));
  document.getElementById('premiumPhotoNext')?.addEventListener('click', () => movePremiumPhoto(1));
  document.addEventListener('keydown', (event) => {
    if (!premiumPhotoViewer || premiumPhotoViewer.hidden) return;
    if (event.key === 'Escape') closePremiumPhotoViewer();
    if (event.key === 'ArrowLeft') movePremiumPhoto(-1);
    if (event.key === 'ArrowRight') movePremiumPhoto(1);
  });

  const premiumPeerChatModal = document.getElementById('premiumPeerChatModal');
  const premiumPeerMessageList = document.getElementById('premiumPeerMessageList');
  const premiumPeerChatForm = document.getElementById('premiumPeerChatForm');
  const premiumPeerChatMessage = document.getElementById('premiumPeerChatMessage');
  const premiumPeerChatStatus = document.getElementById('premiumPeerChatStatus');
  const premiumPeerPhotoButton = document.getElementById('premiumPeerPhotoButton');
  const premiumPeerPhotoInput = document.getElementById('premiumPeerPhotoInput');
  const premiumPeerPhotoName = document.getElementById('premiumPeerPhotoName');

  const premiumPeerTime = (value) => {
    if (!value) return '';
    try {
      return new Intl.DateTimeFormat('en-KE', {
        timeZone: 'Africa/Nairobi', hour: '2-digit', minute: '2-digit',
        day: '2-digit', month: 'short'
      }).format(new Date(value));
    } catch (_error) { return ''; }
  };

  const premiumPeerSignedChatPhoto = async (path) => {
    if (!path) return '';
    const { data, error } = await client.storage.from('premium-chat-media').createSignedUrl(path, 600);
    return error ? '' : (data?.signedUrl || '');
  };

  const renderPremiumPeerMessages = async (messages=[], isCurrent=()=>true) => {
    if (!premiumPeerMessageList || !isCurrent()) return;
    if (!messages.length) {
      premiumPeerMessageList.innerHTML = '<div class="premium-peer-chat-empty"><span>💬</span><strong>Start the conversation</strong><small>You can chat here before the meetup request is accepted.</small></div>';
      return;
    }
    const enriched=await Promise.all(messages.map(async(message)=>({
      ...message,
      photo_url:message.photo_path?await premiumPeerSignedChatPhoto(message.photo_path):''
    })));
    if(!isCurrent())return;
    premiumPeerMessageList.innerHTML = enriched.map((message) => {
      const mine = message.sender_role === 'customer';
      const body=String(message.body||'');
      const bodyHtml=body&&body!=='[Photo]'?'<p>'+escapeHtml(body).replace(/\n/g,'<br>')+'</p>':'';
      const photoHtml=message.photo_url?'<img class="premium-peer-message-photo" src="'+escapeHtml(message.photo_url)+'" alt="Private chat photo">':'';
      return '<article class="premium-peer-message '+(mine?'mine':'theirs')+'">'+
        '<div><strong>'+(mine?'You':escapeHtml(premiumPeerChatProfile?.display_name||'Premium Profile'))+'</strong><span>'+escapeHtml(premiumPeerTime(message.created_at))+'</span></div>'+
        photoHtml+bodyHtml+
      '</article>';
    }).join('');
  };

  const loadPremiumPeerChat = async ({scroll=false,silent=false}={}) => {
    if (!currentUser || !premiumPeerChatRequestId || premiumPeerChatLoading) return;
    const viewerId=currentUser.id,requestId=premiumPeerChatRequestId,chatVersion=premiumPeerChatVersion;
    const isCurrent=()=>currentUser?.id===viewerId&&premiumPeerChatRequestId===requestId&&premiumPeerChatVersion===chatVersion;
    premiumPeerChatLoading = true;
    if (!silent && premiumPeerChatStatus) premiumPeerChatStatus.textContent = 'Loading chat…';
    try {
      const [openResult,messageResult] = await Promise.all([
        client.rpc('premium_open_chat',{p_request_id:requestId}),
        client.rpc('premium_list_chat_messages',{p_request_id:requestId})
      ]);
      if(!isCurrent())return;
      if (openResult.error) throw openResult.error;
      if (messageResult.error) throw messageResult.error;
      const info=openResult.data||{};
      if (document.getElementById('premiumPeerChatTitle')) document.getElementById('premiumPeerChatTitle').textContent=info.other_name||premiumPeerChatProfile?.display_name||'Premium Profile';
      if (document.getElementById('premiumPeerChatState')) {
        document.getElementById('premiumPeerChatState').textContent=info.contact_released
          ? 'Meetup accepted · Contact access is available under your Premium access rules.'
          : 'Awaiting acceptance · Contact details remain hidden.';
      }
      await renderPremiumPeerMessages(Array.isArray(messageResult.data)?messageResult.data:[],isCurrent);
      if(!isCurrent())return;
      if(premiumPeerChatForm)for(const control of premiumPeerChatForm.querySelectorAll('input,textarea,button'))control.disabled=!info.chat_enabled;
      await client.rpc('premium_mark_chat_read',{p_request_id:requestId});
      if(!isCurrent())return;
      if (premiumPeerChatStatus) premiumPeerChatStatus.textContent='';
      if (scroll && premiumPeerMessageList) {
        window.setTimeout(()=>{premiumPeerMessageList.scrollTop=premiumPeerMessageList.scrollHeight;},20);
      }
    } catch (error) {
      if(!isCurrent())return;
      if(premiumPeerMessageList)premiumPeerMessageList.replaceChildren();
      if(premiumPeerChatForm)for(const control of premiumPeerChatForm.querySelectorAll('input,textarea,button'))control.disabled=true;
      if (premiumPeerChatStatus) premiumPeerChatStatus.textContent=error?.message||'Premium chat could not load.';
    } finally {
      if(isCurrent())premiumPeerChatLoading=false;
    }
  };

  const closePremiumPeerChat = () => {
    if (premiumPeerChatTimer) { clearInterval(premiumPeerChatTimer); premiumPeerChatTimer=null; }
    ++premiumPeerChatVersion;
    premiumPeerChatLoading=false;
    premiumPeerChatRequestId=null;
    premiumPeerChatProfile=null;
    if(premiumPeerMessageList)premiumPeerMessageList.replaceChildren();
    if(premiumPeerChatMessage)premiumPeerChatMessage.value='';
    if(premiumPeerChatStatus)premiumPeerChatStatus.textContent='';
    if(premiumPeerChatForm)for(const control of premiumPeerChatForm.querySelectorAll('input,textarea,button'))control.disabled=true;
    const title=document.getElementById('premiumPeerChatTitle'),state=document.getElementById('premiumPeerChatState'),avatar=document.getElementById('premiumPeerChatAvatar');
    if(title)title.textContent='Premium chat';if(state)state.textContent='';if(avatar)avatar.removeAttribute('src');
    if(premiumPeerPhotoInput)premiumPeerPhotoInput.value='';
    if(premiumPeerPhotoName){premiumPeerPhotoName.hidden=true;premiumPeerPhotoName.textContent='';}
    if (premiumPeerChatModal) {
      premiumPeerChatModal.hidden=true;
      premiumPeerChatModal.setAttribute('aria-hidden','true');
    }
    document.body.classList.remove('premium-peer-chat-open');
  };

  const openPremiumPeerChat = async (profile) => {
    if (!currentUser || !profile?.request_status || !['submitted','accepted'].includes(profile.request_status)) return;
    const viewerId=currentUser.id;
    closePremiumPeerChat();
    const chatVersion=premiumPeerChatVersion;
    const request = await client.rpc('premium_customer_request_meetup',{
      p_profile_user_id:profile.profile_user_id,
      p_message:null
    });
    if(currentUser?.id!==viewerId||premiumPeerChatVersion!==chatVersion)return;
    if (request.error) {
      setMessage(applicationMessage,request.error.message||'Premium chat could not open.','error');
      return;
    }
    premiumPeerChatRequestId=request.data?.request_id||null;
    premiumPeerChatProfile=profile;
    if (!premiumPeerChatRequestId) return;
    if (premiumPeerChatModal) {
      premiumPeerChatModal.hidden=false;
      premiumPeerChatModal.setAttribute('aria-hidden','false');
    }
    document.body.classList.add('premium-peer-chat-open');
    await loadPremiumPeerChat({scroll:true});
    if(currentUser?.id!==viewerId||premiumPeerChatVersion!==chatVersion||!premiumPeerChatRequestId)return;
    if (premiumPeerChatTimer) clearInterval(premiumPeerChatTimer);
    premiumPeerChatTimer=window.setInterval(()=>{
      if (!premiumPeerChatModal?.hidden && document.visibilityState==='visible') {
        loadPremiumPeerChat({scroll:false,silent:true});
      }
    },4000);
  };

  const premiumChatPhotoExtension=(file)=>{
    if(file?.type==='image/png')return 'png';
    if(file?.type==='image/webp')return 'webp';
    return 'jpg';
  };
  const validatePremiumChatPhoto=(file)=>{
    if(!file)return '';
    if(!['image/jpeg','image/png','image/webp'].includes(file.type))return 'Choose one JPG, PNG or WEBP photo.';
    if(file.size>5*1024*1024)return 'The photo must be 5 MB or smaller.';
    return '';
  };

  document.getElementById('closePremiumPeerChat')?.addEventListener('click',closePremiumPeerChat);
  premiumPeerChatModal?.querySelectorAll('[data-close-premium-chat]').forEach((node)=>node.addEventListener('click',closePremiumPeerChat));
  premiumPeerPhotoButton?.addEventListener('click',()=>premiumPeerPhotoInput?.click());
  premiumPeerPhotoInput?.addEventListener('change',()=>{
    const file=premiumPeerPhotoInput.files?.[0]||null;
    const error=validatePremiumChatPhoto(file);
    if(error){
      premiumPeerPhotoInput.value='';
      if(premiumPeerPhotoName){premiumPeerPhotoName.hidden=true;premiumPeerPhotoName.textContent='';}
      if(premiumPeerChatStatus)premiumPeerChatStatus.textContent=error;
      return;
    }
    if(premiumPeerPhotoName){
      premiumPeerPhotoName.hidden=!file;
      premiumPeerPhotoName.textContent=file?'📷 One photo selected: '+file.name:'';
    }
    if(premiumPeerChatStatus)premiumPeerChatStatus.textContent='';
  });
  premiumPeerChatForm?.addEventListener('submit',async(event)=>{
    event.preventDefault();
    const text=premiumPeerChatMessage?.value.trim()||'';
    const photo=premiumPeerPhotoInput?.files?.[0]||null;
    if((!text&&!photo)||!premiumPeerChatRequestId||!currentUser)return;
    const viewerId=currentUser.id,requestId=premiumPeerChatRequestId,chatVersion=premiumPeerChatVersion;
    const stillCurrent=()=>currentUser?.id===viewerId&&premiumPeerChatRequestId===requestId&&premiumPeerChatVersion===chatVersion;
    const photoError=validatePremiumChatPhoto(photo);
    if(photoError){if(premiumPeerChatStatus)premiumPeerChatStatus.textContent=photoError;return;}
    const button=document.getElementById('sendPremiumPeerMessage');
    const original=button?.textContent||'Send';
    let uploadedPath='';
    if (button){button.disabled=true;button.textContent=photo?'Uploading…':'Sending…';}
    try{
      if(photo){
        uploadedPath=viewerId+'/'+requestId+'/'+Date.now()+'-'+crypto.randomUUID()+'.'+premiumChatPhotoExtension(photo);
        const upload=await client.storage.from('premium-chat-media').upload(uploadedPath,photo,{upsert:false,contentType:photo.type,cacheControl:'3600'});
        if(upload.error)throw upload.error;
        if(!stillCurrent())return;
        if(button)button.textContent='Sending…';
      }
      if(!stillCurrent())return;
      const {error}=await client.rpc('premium_send_chat_message',{
        p_request_id:requestId,
        p_body:text,
        p_photo_path:uploadedPath||null,
        p_photo_mime:photo?.type||null
      });
      if(error)throw error;
      if(!stillCurrent())return;
      if(premiumPeerChatMessage)premiumPeerChatMessage.value='';
      if(premiumPeerPhotoInput)premiumPeerPhotoInput.value='';
      if(premiumPeerPhotoName){premiumPeerPhotoName.hidden=true;premiumPeerPhotoName.textContent='';}
      await loadPremiumPeerChat({scroll:true,silent:true});
    }catch(error){
      if(!stillCurrent())return;
      if(uploadedPath)await client.storage.from('premium-chat-media').remove([uploadedPath]).catch(()=>{});
      if(stillCurrent()&&premiumPeerChatStatus)premiumPeerChatStatus.textContent=error?.message||'Message could not be sent.';
    }finally{
      if(stillCurrent()){
        if(button){button.disabled=false;button.textContent=original;}
        premiumPeerChatMessage?.focus();
      }
    }
  });

  const sendPremiumMeetupRequest = async (profile, button) => {
    if (!currentUser || !profile?.profile_user_id) return;
    const original = button?.textContent || 'Send Meetup Request';
    if (button) { button.disabled = true; button.textContent = 'Sending…'; }
    try {
      const { data,error } = await client.rpc('premium_customer_request_meetup', {
        p_profile_user_id: profile.profile_user_id,
        p_message: null
      });
      if (error) throw error;
      setMessage(applicationMessage, data?.access_source==='paid'
        ? 'Extra meetup request sent using one paid credit. The credit will be returned automatically if the Premium Profile rejects the request.'
        : 'Meetup request sent using your included daily meetup. You can chat privately inside LEOGO now; contact details stay hidden until acceptance.', 'success');
      await loadVerifiedProfileDirectory(currentCustomer, true);
    } catch (error) {
      setMessage(applicationMessage, error?.message || 'The meetup request could not be sent.', 'error');
      if (button) { button.disabled = false; button.textContent = original; }
    }
  };

  const loadVerifiedProfileDirectory = async (customer, activePlan) => {
    const directoryVersion = ++premiumDirectoryVersion;
    const viewerId = currentUser?.id;
    if (!currentUser) {
      if (directoryAccessBadge) directoryAccessBadge.textContent = 'Login required';
      showDirectoryMessage('🔒', 'Login required', 'Sign in, accept the Premium 18+ and responsibility consent, then you can view the approved Premium Profile previews.');
      return;
    }
    if (!hasCurrentConsent()) {
      if (directoryAccessBadge) directoryAccessBadge.textContent = '18+ consent required';
      showDirectoryMessage('🔞', 'Premium consent required', 'Accept the Premium age and responsibility consent to view approved Premium Profile previews.');
      return;
    }

    const consentResult = await client.rpc('record_premium_access_consent', {
      p_age_confirmed: true,
      p_responsibility_confirmed: true
    });
    if (directoryVersion !== premiumDirectoryVersion || currentUser?.id !== viewerId) return;
    if (consentResult.error) {
      if (directoryAccessBadge) directoryAccessBadge.textContent = 'Consent could not be confirmed';
      showDirectoryMessage('⚠️', 'Premium consent could not be confirmed', consentResult.error.message || 'Please refresh and try again.');
      return;
    }

    if (directoryAccessBadge) directoryAccessBadge.textContent = activePlan ? 'Full subscriber access' : 'Consent preview';
    showDirectoryMessage('⌛', 'Loading verified profiles…', 'Please wait while LEOGO loads approved profiles.');

    const { data, error } = await client.rpc('premium_customer_profile_directory');
    if (directoryVersion !== premiumDirectoryVersion || currentUser?.id !== viewerId) return;
    if (error) {
      showDirectoryMessage('⚠️', 'Profiles could not be loaded', error?.message || 'Refresh and try again. Your private customer information remains protected.');
      return;
    }

    if (!data?.length) {
      showDirectoryMessage('♡', 'No approved profiles available yet', 'Admin-approved Verified Premium Profiles will appear here when available for meetup.');
      return;
    }

    const profiles = await Promise.all(data.map(async (profile) => {
      const imageUrl = await signedPremiumMediaUrl(profile.profile_picture_path);
      const galleryUrls = profile.access_level === 'full'
        ? (await Promise.all((profile.gallery_paths || []).map(signedPremiumMediaUrl))).filter(Boolean)
        : [];
      return { ...profile, imageUrl, galleryUrls };
    }));

    if (directoryVersion !== premiumDirectoryVersion || currentUser?.id !== viewerId) return;
    const shareTarget=window.leogoPartnerShare?.getTarget?.('premium_profile');
    if(shareTarget){
      const match=profiles.find((profile)=>String(profile.profile_user_id||'')===String(shareTarget.id));
      if(match){
        sharedPremiumProfileId=String(match.profile_user_id);
        sharedPremiumProfileName=shareTarget.name||match.display_name||'Verified Premium Profile';
        window.leogoPartnerShare?.markHandled?.();
      }
    }

    const visibleProfiles=sharedPremiumProfileId
      ? profiles.filter((profile)=>String(profile.profile_user_id||'')===sharedPremiumProfileId)
      : profiles;

    profileDirectory.innerHTML = '';
    if(sharedPremiumProfileId){
      const banner=document.createElement('div');
      banner.className='partner-share-filter-banner';
      banner.innerHTML='<div><strong>'+escapeHtml(sharedPremiumProfileName||'Verified Premium Profile')+'</strong><small>Shared LEOGO Verified Premium Profile</small></div><button type="button" data-clear-premium-share>View all profiles</button>';
      banner.querySelector('[data-clear-premium-share]')?.addEventListener('click',async()=>{
        sharedPremiumProfileId='';
        sharedPremiumProfileName='';
        await loadVerifiedProfileDirectory(currentCustomer, activePlan);
      });
      profileDirectory.appendChild(banner);
    }

    visibleProfiles.forEach((profile) => {
      const fullAccess = profile.access_level === 'full';
      const card = document.createElement('article');
      card.className = 'premium-directory-card' + (fullAccess ? ' full-access' : ' limited-access');

      const image = document.createElement('div');
      image.className = 'premium-directory-photo';
      if (profile.imageUrl) {
        const img = document.createElement('img');
        img.src = profile.imageUrl;
        img.alt = `${profile.display_name} Premium profile`;
        image.appendChild(img);
      } else {
        image.textContent = '👤';
      }

      const body = document.createElement('div');
      body.className = 'premium-directory-body';

      const name = document.createElement('strong');
      name.textContent = profile.display_name;

      const location = document.createElement('span');
      location.className = 'premium-directory-location';
      location.textContent = `📍 ${profile.general_location}`;

      body.append(name, location);

      const meta = document.createElement('span');
      meta.className = 'premium-directory-meta';
      meta.textContent = [profile.gender, profile.age ? `${profile.age} years` : '', fullAccess ? profile.orientation : ''].filter(Boolean).join(' · ');

      const about = document.createElement('p');
      about.textContent = profile.about || '';

      body.append(meta, about);

      const shareButton=document.createElement('button');
      shareButton.type='button';
      shareButton.className='leogo-partner-share-button premium-profile-share-button';
      shareButton.dataset.sharePartner='';
      shareButton.dataset.partnerType='premium_profile';
      shareButton.dataset.partnerId=profile.profile_user_id;
      shareButton.dataset.partnerName=profile.display_name||'Verified Premium Profile';
      shareButton.dataset.partnerShareText='View this verified Premium Profile on LEOGO. Premium age, consent and subscription rules still apply.';
      shareButton.textContent='↗ Share Profile';
      body.appendChild(shareButton);

      if (!fullAccess) {
        const lock = document.createElement('div');
        lock.className = 'premium-limited-note';
        lock.innerHTML = '<b>🔒 Subscriber-only content</b><small>Activate or renew a Premium plan to view the gallery, orientation and send meetup requests.</small>';
        const action = document.createElement('button');
        action.type = 'button';
        action.disabled = true;
        action.textContent = 'Subscribe to unlock gallery & requests';
        body.append(lock, action);
      } else {
        if (profile.galleryUrls?.length) {
          const viewPhotos = document.createElement('button');
          viewPhotos.type = 'button';
          viewPhotos.className = 'premium-view-photos-button';
          viewPhotos.textContent = `View Photos (${profile.galleryUrls.length})`;
          viewPhotos.addEventListener('click', () => openPremiumPhotoViewer(profile));
          body.appendChild(viewPhotos);
        }

        if (['submitted','accepted'].includes(profile.request_status)) {
          const chatButton=document.createElement('button');
          chatButton.type='button';
          chatButton.className='premium-chat-profile-button';
          chatButton.textContent='💬 Chat';
          chatButton.addEventListener('click',()=>openPremiumPeerChat(profile));
          body.appendChild(chatButton);
        }

        if (profile.request_status === 'accepted' && profile.contact_phone) {
          const contact = document.createElement('div');
          contact.className = 'premium-accepted-contact';
          const label = document.createElement('small');
          label.textContent = 'CONTACT RELEASED AFTER ACCEPTANCE';
          const phone = document.createElement('a');
          phone.href = `tel:${profile.contact_phone}`;
          phone.textContent = profile.contact_phone;
          contact.append(label, phone);
          if (profile.profile_response) {
            const response = document.createElement('p');
            response.textContent = profile.profile_response;
            contact.appendChild(response);
          }
          body.appendChild(contact);
        } else {
          const action = document.createElement('button');
          action.type = 'button';
          if (profile.request_status === 'submitted') {
            action.disabled = true;
            action.textContent = 'Request sent · Awaiting acceptance';
          } else {
            action.textContent = profile.request_status === 'rejected' ? 'Send Meetup Request Again' : 'Send Meetup Request';
            action.addEventListener('click', () => sendPremiumMeetupRequest(profile, action));
          }
          body.appendChild(action);
        }
      }

      card.append(image, body);
      profileDirectory.appendChild(card);
    });

    if(sharedPremiumProfileId){
      window.setTimeout(()=>{
        const card=[...profileDirectory.querySelectorAll('.premium-directory-card')][0];
        (card||profileDirectory).scrollIntoView({behavior:'smooth',block:'center'});
      },80);
    }
  };

  const fillExistingCustomer = (customer, privateDetails) => {
    if (!customer) return;
    fields.location.value = customer.location || '';
    fields.sex.value = customer.sex || '';
    fields.age.value = customer.age || '';
    fields.realName.value = privateDetails?.real_name || '';
    fields.idNumber.value = privateDetails?.id_number || '';
    fields.phone.value = privateDetails?.phone || '';
    fields.ageConsent.checked = Boolean(privateDetails?.age_consent);
    fields.responsibilityConsent.checked = Boolean(privateDetails?.responsibility_consent);
    fields.privacyConsent.checked = Boolean(privateDetails?.privacy_consent);
    fields.profilePicture.dataset.existingPath = customer.profile_picture_path || '';
    fields.idDocument.dataset.existingPath = privateDetails?.id_document_path || '';
    fields.passportPhoto.dataset.existingPath = privateDetails?.passport_photo_path || '';
    fields.profilePicture.required = !fields.profilePicture.dataset.existingPath;
    fields.idDocument.required = !fields.idDocument.dataset.existingPath;
    fields.passportPhoto.required = false;
  };

  const resetDashboard = () => {
    closePremiumPeerChat();closePremiumPhotoViewer();
    [applicationForm,paymentForm,meetupCreditForm].forEach(form=>{form?.reset();if(form)form.dataset.submitting='false';});
    for(const field of Object.values(fields)){if(field?.dataset)delete field.dataset.existingPath;}
    if(fields.profilePicture)fields.profilePicture.required=true;
    if(fields.idDocument)fields.idDocument.required=true;
    if(fields.passportPhoto)fields.passportPhoto.required=false;
    if(selectedPlanId)selectedPlanId.value='';
    if(selectedPlanSummary)selectedPlanSummary.textContent='';
    document.querySelectorAll('.premium-plan-option').forEach(node=>node.classList.remove('active'));
    setMessage(paymentMessage);setMessage(meetupCreditMessage);setMessage(applicationMessage);
    if(applicationPaymentFields)applicationPaymentFields.hidden=true;
    if(applicationPaymentReference)applicationPaymentReference.required=false;
    if(applicationPaymentPaid)applicationPaymentPaid.required=false;
    setApplicationEditable(Boolean(currentUser));
    currentCustomer = null;
    premiumPaymentDestination = null;
    meetupBilling = null;
    renderPremiumPaymentDestination();
    setApplicationOpen(false);
    setStatusValue(applicationStatus, '', 'Not started');
    setStatusValue(paymentStatus, '', 'No payment');
    setStatusValue(membershipStatus, '', 'Inactive');
    if (membershipExpiry) membershipExpiry.textContent = '—';
    if (membershipRemaining) membershipRemaining.textContent = 'Choose an active plan';
    if (headerBadge) headerBadge.textContent = '18+ consent required';
    loadVerifiedProfileDirectory(null, false);
    renderPaymentHistory([]);
    if (paymentForm) paymentForm.hidden = true;
    if (meetupCreditForm) meetupCreditForm.hidden = true;
    if (meetupCreditSummary) meetupCreditSummary.textContent='Log in and activate a Premium plan to manage extra meetup credits.';
  };

  const loadPremiumAccount = async (user, force = false) => {
    if (!client || !user) return;
    if (!force && loadingFor === user.id) return;
    const loadVersion = ++premiumLoadVersion;
    loadingFor = user.id;
    setMessage(applicationMessage, 'Loading your Premium application…');
    let destinationResult;
    try {
      destinationResult = window.leogoPayments
        ? await window.leogoPayments.getDestination('premium_payments', { force })
        : { data: null, error: new Error('Payment routing unavailable') };
    } catch (error) { destinationResult = { data: null, error }; }
    if (loadVersion !== premiumLoadVersion || currentUser?.id !== user.id) return;
    premiumPaymentDestination = destinationResult.error ? null : destinationResult.data;
    renderPremiumPaymentDestination();
    let results;
    try {
      results = await Promise.all([
      client.from('premium_customers').select('*').eq('user_id', user.id).maybeSingle(),
      client.from('premium_customer_private_details').select('*').eq('user_id', user.id).maybeSingle(),
      client.from('premium_membership_payments').select('id, plan_name, amount_kes, duration_hours, payment_status, submitted_at, admin_notes').eq('user_id', user.id).order('submitted_at', { ascending: false }).limit(5),
      client.from('premium_memberships').select('*').eq('user_id', user.id).maybeSingle(),
      client.rpc('premium_customer_get_meetup_billing_status')
      ]);
    } catch (error) {
      if (loadVersion === premiumLoadVersion && currentUser?.id === user.id) {
        loadingFor = '';
        setMessage(applicationMessage, 'Your Premium account could not be loaded. Please refresh and try again.', 'error');
      }
      return;
    }
    const [customerResult, privateResult, paymentsResult, membershipResult,meetupBillingResult] = results;
    if (loadVersion !== premiumLoadVersion || currentUser?.id !== user.id) return;
    const firstError = [customerResult, privateResult, paymentsResult, membershipResult,meetupBillingResult].find((result) => result.error)?.error;
    if (firstError) {
      loadingFor = '';
      setMessage(applicationMessage, 'Your Premium account could not be loaded. Please refresh and try again.', 'error');
      return;
    }
    currentCustomer = customerResult.data;
    setApplicationOpen(false);
    const payments = paymentsResult.data || [];
    const membership = membershipResult.data;
    meetupBilling=meetupBillingResult.data||null;
    if (currentCustomer) fillExistingCustomer(currentCustomer, privateResult.data);
    setStatusValue(applicationStatus, currentCustomer?.application_status, 'Not started');
    setStatusValue(paymentStatus, payments[0]?.payment_status, 'No payment');
    const active = membership && membership.membership_status === 'active' && new Date(membership.ends_at) > new Date();
    renderMeetupBilling(active);
    setStatusValue(membershipStatus, active ? 'active' : membership?.membership_status==='active' ? 'expired' : membership?.membership_status, 'Inactive');
    if (membershipExpiry) membershipExpiry.textContent = active ? formatDate(membership.ends_at) : '—';
    if (membershipRemaining) membershipRemaining.textContent = active ? 'Paid access is active' : (currentCustomer ? 'Account remains ready for renewal' : 'Create your customer account');
    if (headerBadge) headerBadge.textContent = active
      ? 'Premium plan active'
      : currentCustomer
        ? `Customer ${prettyStatus(currentCustomer.application_status)} · Preview access`
        : (hasCurrentConsent() ? 'Consent preview access' : '18+ consent required');
    await loadVerifiedProfileDirectory(currentCustomer, active);
    renderPaymentHistory(payments);
    const editable = !currentCustomer || ['draft', 'changes_requested', 'rejected'].includes(currentCustomer.application_status);
    setApplicationEditable(editable);
    setMessage(applicationMessage, currentCustomer
      ? (editable ? 'Update the requested customer details and submit again.' : `Premium Customer application ${prettyStatus(currentCustomer.application_status).toLowerCase()}. This account remains after any plan expires.`)
      : 'Complete the required customer details and upload your private ID document for adult age verification. Passport-size photo is optional.', currentCustomer && !editable ? 'success' : '');
  };

  applicationForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !applicationForm.reportValidity()) return;
    if (!hasCurrentConsent()) {
      setMessage(applicationMessage, 'Complete the Premium 18+ consent before submitting this application.', 'error');
      return;
    }
    runOnce(applicationForm, 'Uploading securely…', async () => {
      const ownerId=currentUser.id;
      const sameOwner=()=>currentUser?.id===ownerId;
      const phone = normalizeKenyanPhone(fields.phone.value);
      if (!phone) {
        setMessage(applicationMessage, 'Enter a valid Kenyan mobile number, for example 0700 192 545.', 'error');
        fields.phone.focus();
        return;
      }
      if (Number(fields.age.value) < 18) {
        setMessage(applicationMessage, 'LEOGO Premium is available only to adults aged 18 or older.', 'error');
        fields.age.focus();
        return;
      }
      const profileFile = fields.profilePicture.files[0];
      const idFile = fields.idDocument.files[0];
      const passportFile = fields.passportPhoto.files[0];
      if (!idFile && !fields.idDocument.dataset.existingPath) {
        setMessage(applicationMessage, 'Upload your private ID document for 18+ verification.', 'error');
        return;
      }
      if (!profileFile && !fields.profilePicture.dataset.existingPath) {
        setMessage(applicationMessage, 'Choose the profile picture that a Verified Premium Profile can review before accepting your request.', 'error');
        return;
      }
      const chosenPlanId = applicationPlan?.value || '';
      const chosenPaymentReference = applicationPaymentReference?.value.trim() || '';
      if (chosenPlanId && !window.leogoPayments?.paymentNumber(premiumPaymentDestination)) {
        setMessage(applicationMessage, 'Premium payments are temporarily unavailable. Choose “Choose later” or contact LEOGO Customer Care.', 'error');
        return;
      }
      if (chosenPlanId && (!chosenPaymentReference || !applicationPaymentPaid?.checked)) {
        setMessage(applicationMessage, 'For a plan submitted with the application, paste the payment reference and confirm that you have paid. Otherwise select “Choose later”.', 'error');
        return;
      }
      try {
        let profilePath = fields.profilePicture.dataset.existingPath;
        let idPath = fields.idDocument.dataset.existingPath;
        let passportPath = fields.passportPhoto.dataset.existingPath;
        if (profileFile) {
          setMessage(applicationMessage, 'Uploading your profile picture securely…');
          profilePath = await uploadPrivateFile('premium-profile-media', profileFile, 5 * 1024 * 1024);
          if(!sameOwner())return;
        }
        if (idFile) {
          setMessage(applicationMessage, 'Uploading your private identity document…');
          idPath = await uploadPrivateFile('premium-verification', idFile, 8 * 1024 * 1024);
          if(!sameOwner())return;
        }
        if (passportFile) {
          setMessage(applicationMessage, 'Uploading your private passport-size photo…');
          passportPath = await uploadPrivateFile('premium-verification', passportFile, 5 * 1024 * 1024);
          if(!sameOwner())return;
        }
        if(!sameOwner())return;
        setMessage(applicationMessage, chosenPlanId ? 'Submitting your customer application and plan payment…' : 'Submitting your Premium Customer application…');
        const { error } = await client.rpc('submit_premium_customer_application', {
          p_location: fields.location.value.trim(),
          p_profile_picture_path: profilePath,
          p_sex: fields.sex.value,
          p_age: Number(fields.age.value),
          p_real_name: fields.realName.value.trim(),
          p_id_number: fields.idNumber.value.trim(),
          p_phone: phone,
          p_id_document_path: idPath || null,
          p_passport_photo_path: passportPath || null,
          p_plan_id: chosenPlanId || null,
          p_payment_reference: chosenPlanId ? chosenPaymentReference : null,
          p_age_consent: fields.ageConsent.checked,
          p_responsibility_consent: fields.responsibilityConsent.checked,
          p_privacy_consent: fields.privacyConsent.checked
        });
        if (error) throw error;
        if(!sameOwner())return;
        setMessage(applicationMessage, chosenPlanId
          ? 'Premium Customer application and plan payment submitted for Admin review and confirmation.'
          : 'Premium Customer application submitted for Admin review. You can choose a plan later using the same permanent account.', 'success');
        loadingFor = '';
        await loadPremiumAccount(currentUser, true);
      } catch (error) {
        if(!sameOwner())return;
        const duplicate = String(error?.message || '').toLowerCase().includes('unique');
        setMessage(applicationMessage, duplicate
          ? 'That ID number or phone number is already registered. Check the information and try again.'
          : (error?.message || 'The Premium Customer application could not be submitted. Please try again.'), 'error');
      }
    });
  });

  paymentForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !paymentForm.reportValidity()) return;
    runOnce(paymentForm, 'Submitting securely…', async () => {
      const plan = plans.find((item) => item.id === selectedPlanId.value);
      if (!plan) {
        setMessage(paymentMessage, 'Select an active Premium plan first.', 'error');
        return;
      }
      if (!window.leogoPayments?.paymentNumber(premiumPaymentDestination)) {
        setMessage(paymentMessage, 'Premium payments are temporarily unavailable because Admin has not assigned an active payment account.', 'error');
        return;
      }
      setMessage(paymentMessage, 'Submitting your payment for Admin confirmation…');
      const { error } = await client.from('premium_membership_payments').insert({
        user_id: currentUser.id,
        plan_id: plan.id,
        payment_reference: document.getElementById('premiumPaymentReference').value.trim()
      });
      if (error) {
        setMessage(paymentMessage, error.message || 'The payment could not be submitted. Please try again.', 'error');
        return;
      }
      paymentForm.reset();
      paymentForm.hidden = true;
      document.querySelectorAll('.premium-plan-option').forEach((button) => button.classList.remove('active'));
      setMessage(paymentMessage, 'Payment submitted successfully. Membership will begin after Admin confirms it.', 'success');
      loadingFor = '';
      await loadPremiumAccount(currentUser, true);
    });
  });

  meetupCreditForm?.addEventListener('submit',(event)=>{
    event.preventDefault();
    if(!currentUser||!meetupCreditForm.reportValidity())return;
    runOnce(meetupCreditForm,'Submitting securely…',async()=>{
      const quantity=Number(document.getElementById('premiumMeetupCreditQuantity')?.value||1);
      const reference=document.getElementById('premiumMeetupCreditReference')?.value.trim()||'';
      setMessage(meetupCreditMessage,'Submitting your extra meetup payment for Admin confirmation…');
      const {error}=await client.rpc('premium_customer_submit_extra_meetup_payment',{p_quantity:quantity,p_payment_reference:reference});
      if(error){setMessage(meetupCreditMessage,error.message||'The extra meetup payment could not be submitted.','error');return;}
      meetupCreditForm.reset();
      if(document.getElementById('premiumMeetupCreditQuantity'))document.getElementById('premiumMeetupCreditQuantity').value='1';
      setMessage(meetupCreditMessage,'Payment submitted. The meetup credit becomes available after Admin confirms it.','success');
      loadingFor='';await loadPremiumAccount(currentUser,true);
    });
  });

  applicationToggle?.addEventListener('click', () => {
    setApplicationOpen(applicationForm?.hidden !== false);
  });

  applicationPlan?.addEventListener('change', () => {
    const hasPlan = Boolean(applicationPlan.value);
    if (applicationPaymentFields) applicationPaymentFields.hidden = !hasPlan;
    if (applicationPaymentReference) applicationPaymentReference.required = hasPlan;
    if (applicationPaymentPaid) applicationPaymentPaid.required = hasPlan;
    if (!hasPlan) {
      if (applicationPaymentReference) applicationPaymentReference.value = '';
      if (applicationPaymentPaid) applicationPaymentPaid.checked = false;
    }
  });

  const handleUser = (user) => {
    ++premiumLoadVersion;
    ++premiumDirectoryVersion;
    const changed=currentUser?.id!==user?.id;
    currentUser = user || null;
    loadingFor = '';
    if(!currentUser || sessionStorage.getItem(consentOwnerKey)!==currentUser.id){
      sessionStorage.removeItem(consentKey);sessionStorage.removeItem(consentOwnerKey);
    }
    if(changed||!currentUser)resetDashboard();
    const shareTarget=window.leogoPartnerShare?.getTarget?.('premium_profile');
    if (!currentUser) {
      setMessage(applicationMessage, 'Log in to start or view your Premium application.');
      if(shareTarget)window.setTimeout(()=>window.leogoOpenCustomerView?.('premiumaccess'),80);
      return;
    }
    const metadata = currentUser.user_metadata || {};
    if (!fields.realName.value) fields.realName.value = metadata.full_name || metadata.name || '';
    if (!fields.phone.value) fields.phone.value = metadata.phone || '';
    if(shareTarget)window.setTimeout(()=>window.leogoOpenCustomerView?.('premiumaccess'),80);
    loadPremiumAccount(currentUser);
  };

  document.addEventListener('leogo:premiumconsentaccepted', async (event) => {
    if (!currentUser || event.detail?.userId!==currentUser.id || !hasCurrentConsent()) return;
    loadingFor = '';
    await loadPremiumAccount(currentUser, true);
  });
  document.addEventListener('leogo:authchange', (event) => handleUser(event.detail?.user));
  if (!client) {
    setMessage(applicationMessage, 'The secure Premium service did not load. Please refresh the page.', 'error');
    return;
  }
  loadPlans();
  handleUser(auth.getUser());
  if(window.leogoPartnerShare?.getTarget?.('premium_profile')){
    window.setTimeout(()=>window.leogoOpenCustomerView?.('premiumaccess'),120);
  }
})();
