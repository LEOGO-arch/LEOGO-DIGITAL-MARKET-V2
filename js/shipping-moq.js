(() => {
'use strict';

const PROJECT_URL='https://dzdciuqkqixwutvtfotj.supabase.co';
const PUBLISHABLE_KEY='sb_publishable_ZErMMEhxPlldeMNGbyEVFA_SdGUmQjF';
const client=window.supabase?.createClient(PROJECT_URL,PUBLISHABLE_KEY,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}});
if(!client)return;

const $=(s,r=document)=>r.querySelector(s);
const esc=v=>String(v??'').replace(/[&<>"']/g,m=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
const money=v=>'KSh '+Number(v||0).toLocaleString('en-KE',{maximumFractionDigits:2});
const fmtDate=v=>v?new Date(v).toLocaleDateString('en-KE',{day:'numeric',month:'short',year:'numeric'}):'—';
const fmtDateTime=v=>v?new Date(v).toLocaleString('en-KE',{day:'numeric',month:'short',year:'numeric',hour:'2-digit',minute:'2-digit'}):'—';
const norm=v=>String(v||'').trim().toLowerCase();

let catalogue=[];
let groups=[];
let groupCustomerRead=0, groupCurrentUserId=null;

function loadStyle(){
  if($('#shippingMoqStyle'))return;
  const link=document.createElement('link');
  link.id='shippingMoqStyle';
  link.rel='stylesheet';
  link.href='css/shipping-moq.css?v=product-modes-2';
  document.head.appendChild(link);
}

function locationValue(ids){
  for(const id of ids){
    const element=$(id);
    const value=element&&'value' in element?element.value:element?.textContent;
    if(String(value||'').trim())return String(value).trim();
  }
  return '';
}

function estimateText(min,max,unit){
  if(min==null||max==null||!unit)return '';
  const short=unit==='minutes'?'mins':unit;
  return Number(min)+'–'+Number(max)+' '+short;
}

/* Backward-compatible delivery-time classifier used by existing product detail
   code/tests. Local delivery CHARGES are not taken from this function; they are
   always the platform delivery-rate rules returned with the catalogue. */
function classify(product){
  const shipping=product.shipping_profile||{};
  const defaults=product.shipping_defaults||{};
  const customerCounty=locationValue(['#profileCounty','#checkoutCounty','#customerCounty']);
  const customerTown=locationValue(['#profileEstate','#checkoutTown','#customerTown']);
  const country=shipping.origin_country||'Kenya';
  const county=shipping.origin_county_region||'';
  const town=shipping.origin_town_city||'';

  let key='default',label='Shipping estimate',icon='📦',min,max,unit,route=town||county||country;
  if(shipping.origin_type==='international'||norm(country)!=='kenya'){
    key='international';label='International / Overseas';icon='🌍';
    min=shipping.international_min??defaults.international_min;
    max=shipping.international_max??defaults.international_max;
    unit=shipping.international_unit||defaults.international_unit;
  }else if(customerTown&&town&&norm(customerTown)===norm(town)){
    key='local';label='Local Seller';icon='📍';
    min=shipping.same_town_min??defaults.local_min;
    max=shipping.same_town_max??defaults.local_max;
    unit=shipping.same_town_unit||defaults.local_unit;
  }else if(customerCounty&&county&&norm(customerCounty)===norm(county)){
    key='same_county';label='Local Seller';icon='📍';
    min=shipping.same_county_min??defaults.same_county_min;
    max=shipping.same_county_max??defaults.same_county_max;
    unit=shipping.same_county_unit||defaults.same_county_unit;
  }else if(customerCounty&&county){
    key='inter_county';label='Inter-County';icon='🚚';
    min=shipping.inter_county_min??defaults.inter_county_min;
    max=shipping.inter_county_max??defaults.inter_county_max;
    unit=shipping.inter_county_unit||defaults.inter_county_unit;
    route=(town||county)+' → '+customerCounty;
  }else{
    min=shipping.inter_county_min??defaults.inter_county_min;
    max=shipping.inter_county_max??defaults.inter_county_max;
    unit=shipping.inter_county_unit||defaults.inter_county_unit;
  }
  return {key,label,icon,route,estimate:estimateText(min,max,unit)};
}

function groupExpectedDelivery(campaign,baseDate){
  const days=Number(campaign?.delivery_lead_days);
  if(Number.isInteger(days)&&days>=1&&days<=365){
    const parts=Object.fromEntries(new Intl.DateTimeFormat('en-US',{timeZone:'Africa/Nairobi',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(baseDate?new Date(baseDate):new Date()).filter(p=>p.type!=='literal').map(p=>[p.type,p.value]));
    const date=new Date(Date.UTC(Number(parts.year),Number(parts.month)-1,Number(parts.day)+days));
    return date.toLocaleDateString('en-KE',{timeZone:'UTC',day:'numeric',month:'short',year:'numeric'})+' (about '+days+' days from '+(baseDate?'order date':'today')+')';
  }
  return campaign?.expected_delivery_from?fmtDate(campaign.expected_delivery_from)+(campaign.expected_delivery_to?' – '+fmtDate(campaign.expected_delivery_to):''):'—';
}
async function attachGroupDeliveryPeriods(){
  const {data,error}=await client.rpc('public_group_delivery_lead_days');
  if(error){console.warn('[Group Orders] Relative delivery estimates unavailable:',error.message);return;}
  const leads=new Map((Array.isArray(data)?data:[]).map(row=>[row.campaign_id,row.delivery_lead_days]));
  catalogue.forEach(product=>{if(product.group_campaign?.id && leads.has(product.group_campaign.id))product.group_campaign.delivery_lead_days=leads.get(product.group_campaign.id);});
}

function canJoin(campaign){
  if(!campaign||campaign.closed_at||!['collecting_orders','moq_reached'].includes(campaign.status))return false;
  const now=Date.now();
  const opening=new Date(campaign.opening_at).getTime();
  const closing=new Date(campaign.closing_at).getTime();
  if(!Number.isFinite(opening)||!Number.isFinite(closing)||now<opening||now>=closing)return false;
  const quantity=Number(campaign.quantity_committed||0);
  return !(campaign.close_policy==='moq'&&quantity>=Number(campaign.minimum_quantity))
    && !(campaign.maximum_quantity!=null&&quantity>=Number(campaign.maximum_quantity));
}

function joinButtonHtml(campaign){
  return canJoin(campaign)
    ? '<button class="live-product-cart-start" type="button" data-join-group="'+esc(campaign.id)+'">Join Group Order</button>'
    : '<button class="live-product-cart-start" type="button" disabled>Group joining unavailable</button>';
}

function localDeliveryFeeHtml(product){
  const rates=product.delivery_rates||{};
  if(rates.cbd_fee_kes==null&&rates.estate_fee_kes==null&&rates.outside_town_fee_kes==null)return '';
  const rate=(label,fee,zone,suffix='')=>{
    if(fee==null)return '';
    const duration=window.leogoDeliveryEta?.zoneEstimate?.(product.id,zone);
    return '<b>'+esc(label)+' '+money(fee)+suffix+
      ' <small data-delivery-zone-estimate="'+esc(zone)+'" data-delivery-product-id="'+esc(product.id)+'">'+
      esc(duration?.label||'Estimate loading…')+'</small></b>';
  };
  return '<div class="product-public-rate-strip">'+
    '<span>Local delivery by LEOGO:</span>'+
    rate('CBD',rates.cbd_fee_kes,'cbd')+
    rate('Estate',rates.estate_fee_kes,'estate')+
    rate('Outside town',rates.outside_town_fee_kes,'outside','+')+
  '</div>';
}
// The date below is an advisory estimate, not the route quote or a checkout charge.
function deliveryCountyValue(){
  for(const id of ['#checkoutCounty','#profileCounty','#customerCounty']){
    const el=$(id);
    if(!el)continue;
    const value='value' in el?el.value:el.textContent;
    if(!String(value||'').trim())continue;
    return String(el.selectedOptions?.[0]?.textContent||value).trim();
  }
  return '';
}
function localProductEtaLabel(productId,originCounty,customerCounty,zone,base=new Date()){
  const api=window.leogoDeliveryEta;
  const normCounty=value=>norm(value).replace(/\s+county$/,'');
  if(!customerCounty){
    const estimate=api?.zoneEstimate?.(productId,'inter_county');
    return estimate?'Inter-county delivery estimate: '+estimate.label+' (route dependent). Select your delivery county for dates.':'Select your delivery county for an approximate date.';
  }
  if(!originCounty)return 'Dispatch county needs confirmation before a delivery date can be estimated.';
  const crossCounty=normCounty(originCounty)!==normCounty(customerCounty);
  if(!crossCounty&&!zone)return 'Same-county delivery: choose your delivery area for the expected date.';
  const route=crossCounty?'inter_county':zone;
  const range=api?.zoneEstimate?.(productId,route);
  if(!range||!api?.kenyaDate)return 'Loading LEOGO delivery timeline…';
  const from=api.kenyaDate(base,range.minMinutes),to=api.kenyaDate(base,range.maxMinutes);
  const label=crossCounty?'Inter-county delivery estimate: ':'Same-county delivery estimate: ';
  return label+range.label+' ('+from+(from===to?'':' – '+to)+')'+(crossCounty?' (route dependent)':'');
}
// Admin-range product dates are also refreshed after the delivery configuration loads.
document.addEventListener('leogo:delivery-estimates-ready',()=>{
  document.querySelectorAll('[data-admin-product-eta]').forEach(node=>{
    const county=deliveryCountyValue();
    const zone=locationValue(['#checkoutDeliveryZone']);
    node.textContent=localProductEtaLabel(node.dataset.adminProductEta,node.dataset.dispatchCounty,county,zone);
  });
});
// Update rate labels after Admin timelines arrive, even when product details rendered first.
document.addEventListener('leogo:delivery-estimates-ready',()=>{
  document.querySelectorAll('[data-delivery-zone-estimate]').forEach(node=>{
    const result=window.leogoDeliveryEta?.zoneEstimate?.(node.dataset.deliveryProductId,node.dataset.deliveryZone);
    node.textContent=result?.label||'Estimate unavailable';
  });
});

function detailsHtml(product){
  const profile=product.shipping_profile||{};
  const campaign=product.group_campaign||null;
  const hasProfile=Boolean(profile.product_id||Object.keys(profile).length);
  if(!hasProfile&&!campaign&&(product.fulfilment_type||'normal')==='normal')return '';

  const legacyInternational=product.fulfilment_type==='preorder'||product.fulfilment_type==='group_order'||profile.origin_type==='international';
  const localAvailable=hasProfile ? profile.local_available!==false : product.fulfilment_type==='normal';
  const internationalEnabled=hasProfile ? Boolean(profile.international_order_enabled) : legacyInternational;
  const moqEnabled=hasProfile ? Boolean(profile.moq_enabled) : Boolean(campaign);
  const blocks=[];
  const customerCounty=deliveryCountyValue();
  const zone=locationValue(['#checkoutDeliveryZone']);
  const originCounty=product.dispatch_county||product.seller_registered_county||'';
  const localEta=localProductEtaLabel(product.id,originCounty,customerCounty,zone);

  if(localAvailable){
    const localPrice=profile.local_price_kes??product.price_kes;
    blocks.push(
      '<div class="product-public-mode local">'+
        '<div class="product-public-mode-head"><b>📍 Available Locally</b><strong>'+money(localPrice)+'</strong></div>'+
        ('<small data-admin-product-eta="'+esc(product.id)+'" data-dispatch-county="'+esc(originCounty)+'">'+esc(localEta)+'</small>')+
        localDeliveryFeeHtml(product)+
      '</div>'
    );
  }

  if(internationalEnabled){
    const itemPrice=Number(profile.international_price_kes??product.price_kes??0);
    const centerFee=Number(profile.international_shipping_fee_to_center_kes||0);
    const landed=itemPrice+centerFee;
    const origin=[profile.origin_town_city,profile.origin_county_region,profile.origin_country].filter(Boolean).join(', ');
    blocks.push(
      '<div class="product-public-mode international">'+
        '<div class="product-public-mode-head"><b>🌍 International Order</b><strong>'+money(landed)+'</strong></div>'+
        '<small>Item '+money(itemPrice)+' + freight to '+esc(profile.distribution_center||'LEOGO Distribution Center — Nairobi')+' '+money(centerFee)+'</small>'+
        (origin?'<small>Ships from '+esc(origin)+'</small>':'')+
        (window.leogoDeliveryEta?.estimate(product.id,customerCounty,zone||'outside',new Date(),'international')?'<small>'+esc(window.leogoDeliveryEta.estimate(product.id,customerCounty,zone||'outside',new Date(),'international').label)+'</small>':profile.international_expected_delivery_date?'<small>Legacy estimated date: '+fmtDate(profile.international_expected_delivery_date)+'</small>':'')+
        '<small>Local delivery from LEOGO to you is calculated separately using the system delivery rules.</small>'+
      '</div>'
    );
  }

  if(moqEnabled){
    blocks.push(
      '<div class="product-public-mode moq">'+
        '<div class="product-public-mode-head"><b>📦 MOQ</b><strong>Minimum '+Number(profile.moq_minimum_quantity??campaign?.minimum_quantity??0)+'</strong></div>'+
        (profile.moq_maximum_quantity!=null?'<small>Maximum quantity: '+Number(profile.moq_maximum_quantity)+'</small>':'')+
      '</div>'
    );
  }

  if(campaign){
    const pct=Math.min(100,Number(campaign.quantity_committed||0)/Number(campaign.minimum_quantity||1)*100);
    blocks.push(
      '<div class="product-public-mode group">'+
        '<div class="product-public-mode-head"><b>👥 Group / Global Order</b><strong>'+money(campaign.customer_unit_price_kes)+'</strong></div>'+
        '<small>Payment window: '+fmtDateTime(campaign.opening_at)+' → '+fmtDateTime(campaign.closing_at)+'</small>'+
        '<small>MOQ progress: '+Number(campaign.quantity_committed||0)+' / '+Number(campaign.minimum_quantity||0)+' ('+Math.round(pct)+'%)</small>'+
        (campaign.expected_dispatch_date?'<small>Expected dispatch: '+fmtDate(campaign.expected_dispatch_date)+'</small>':'<small>Dispatch date will be updated after MOQ closes.</small>')+
        (campaign.expected_delivery_from||campaign.delivery_lead_days?'<small>Expected delivery: '+esc(groupExpectedDelivery(campaign))+'</small>':'')+
      '</div>'
    );
  }

  return '<div class="live-product-detail-section product-public-modes" data-product-shipping-info="'+esc(product.id)+'">'+
    '<div class="live-product-detail-label">Selling & Delivery Options</div>'+
    blocks.join('')+
  '</div>';
}

window.leogoShippingMoq={classify,canJoin,joinButtonHtml,detailsHtml};

function ensureUI(){
  if($('#groupOrderMarketplace'))return;
  const host=$('#catalogue')||$('#marketplace')||$('main');
  if(!host)return;

  const section=document.createElement('section');
  section.id='groupOrderMarketplace';
  section.className='shipping-moq-section';
  section.innerHTML=
    '<div class="shipping-moq-head"><div><span>GROUP / GLOBAL ORDERS</span><h2>Join a Group Order</h2><p>Combine quantities with other customers to reach the Seller MOQ. Group payment dates and prices are separate from any local stock offer.</p></div><button id="refreshGroupMarketplace" type="button">↻ Refresh</button></div>'+
    '<div id="groupOrderMarketStatus" class="shipping-moq-status">Loading campaigns…</div>'+
    '<div id="groupOrderMarketGrid" class="shipping-moq-grid"></div>';
  host.insertAdjacentElement('afterend',section);

  const orders=$('[data-customer-panel="orders"]');
  if(orders&&!$('#customerGroupOrders')){
    const box=document.createElement('section');
    box.id='customerGroupOrders';
    box.className='shipping-moq-dashboard';
    box.innerHTML=
      '<div class="shipping-moq-head compact"><div><span>GROUP ORDER / MOQ</span><h3>My Group Orders</h3><p>Separate from ordinary local or pre-order purchases.</p></div><button id="refreshCustomerGroups" type="button">↻ Refresh</button></div>'+
      '<div id="customerGroupReservations"></div>'+
      '<div id="customerGroupOrderList"><div class="shipping-moq-status">Sign in to view your participation.</div></div>';
    orders.appendChild(box);
  }

  const modal=document.createElement('div');
  modal.id='groupJoinModal';
  modal.className='shipping-moq-modal';
  modal.hidden=true;
  modal.innerHTML=
    '<button class="shipping-moq-backdrop" type="button" data-close-group></button>'+
    '<form id="groupJoinForm" class="shipping-moq-dialog">'+
      '<header><div><span>JOIN GROUP ORDER</span><h2 id="groupJoinTitle">Group Order</h2><p id="groupJoinSummary"></p></div><button type="button" data-close-group>×</button></header>'+
      '<input id="groupJoinCampaignId" type="hidden">'+
      '<label>Quantity<input id="groupJoinQuantity" type="number" min="1" step="1" value="1" required></label>'+
      '<p id="groupPaymentDestination" class="shipping-moq-note" role="status">Reserve your units to see the official M-Pesa Till.</p>'+
      '<label id="groupPaymentReferenceField" hidden>Payment reference<input id="groupJoinPaymentReference" maxlength="41" placeholder="Enter the M-Pesa transaction reference"></label>'+
      '<div id="groupJoinTotal" class="shipping-moq-total"></div>'+
      '<p class="shipping-moq-note">Admin verifies payment. Seller settlement stays held until MOQ is reached, the campaign is confirmed, and delivery conditions are satisfied.</p>'+
      '<div id="groupJoinStatus" class="shipping-moq-status"></div>'+
      '<footer><button type="button" data-close-group>Close</button><button id="groupReserveButton" type="button">Reserve units</button><button type="submit" hidden>Submit payment reference</button></footer>'+
    '</form>';
  document.body.appendChild(modal);
}

function renderMarket(){
  const rows=catalogue.filter(product=>product.group_campaign);
  const grid=$('#groupOrderMarketGrid');
  if(!grid)return;

  if(!rows.length){
    grid.innerHTML='<div class="shipping-moq-empty">No active Group / Global Orders are available now.</div>';
    return;
  }

  grid.innerHTML=rows.map(product=>{
    const campaign=product.group_campaign;
    const profile=product.shipping_profile||{};
    const pct=Math.min(100,Number(campaign.quantity_committed||0)/Number(campaign.minimum_quantity||1)*100);
    const remain=Math.max(0,Number(campaign.minimum_quantity)-Number(campaign.quantity_committed||0));
    const origin=[profile.origin_town_city,profile.origin_county_region,profile.origin_country].filter(Boolean).join(', ');

    return '<article class="shipping-moq-card">'+
      '<div class="shipping-moq-badges"><b>GROUP ORDER</b><span>'+esc(profile.international_order_enabled?'🌍 International':'📦 MOQ')+'</span></div>'+
      '<h3>'+esc(product.product_name)+'</h3>'+
      '<strong>'+money(campaign.customer_unit_price_kes)+'</strong>'+
      (origin?'<small>Origin: '+esc(origin)+'</small>':'')+
      (profile.distribution_center?'<small>Distribution center: '+esc(profile.distribution_center)+'</small>':'')+
      '<div class="shipping-moq-progress"><span style="width:'+pct+'%"></span></div>'+
      '<div class="shipping-moq-stats"><b>'+Number(campaign.quantity_committed||0)+'/'+Number(campaign.minimum_quantity||0)+' joined</b><span>'+remain+' remaining</span><span>'+Math.round(pct)+'%</span></div>'+
      '<small>'+esc(String(campaign.status).replaceAll('_',' '))+' · Payments close: '+fmtDateTime(campaign.closing_at)+'</small>'+
      (campaign.expected_dispatch_date?'<small>Expected dispatch: '+fmtDate(campaign.expected_dispatch_date)+'</small>':'<small>Dispatch date will be updated after MOQ closes.</small>')+
      (campaign.expected_delivery_from||campaign.delivery_lead_days?'<small>Expected delivery: '+esc(groupExpectedDelivery(campaign))+'</small>':'')+
      joinButtonHtml(campaign)+
    '</article>';
  }).join('');
}

function renderCustomer(){
  const host=$('#customerGroupOrderList');
  if(!host)return;
  if(!groups.length){
    host.innerHTML='<div class="shipping-moq-empty">No Group Order participation yet.</div>';
    return;
  }

  host.innerHTML=groups.map(item=>{
    const campaign=item.campaign||item;
    const qty=item.quantity??item.participation_quantity??0;
    const amount=item.amount_kes??item.participation_amount_kes??0;
    const pct=Math.min(100,Number(campaign.quantity_committed||0)/Number(campaign.minimum_quantity||1)*100);

    return '<article class="shipping-moq-row">'+
      '<header><div><b>GROUP ORDER / MOQ</b><h4>'+esc(item.product_name||campaign.product_name||'Group Order')+'</h4><small>'+esc(campaign.campaign_reference||item.campaign_reference||'')+'</small></div><span>'+esc(String(campaign.status||item.status||'').replaceAll('_',' '))+'</span></header>'+
      '<div class="shipping-moq-row-grid">'+
        '<div><small>Your quantity</small><strong>'+qty+'</strong></div>'+
        '<div><small>Your amount</small><strong>'+money(amount)+'</strong></div>'+
        '<div><small>Campaign progress</small><strong>'+Number(campaign.quantity_committed||0)+'/'+Number(campaign.minimum_quantity||0)+' ('+Math.round(pct)+'%)</strong></div>'+
        '<div><small>Payment closes</small><strong>'+fmtDateTime(campaign.closing_at)+'</strong></div>'+
        '<div><small>Expected dispatch</small><strong>'+fmtDate(campaign.expected_dispatch_date)+'</strong></div>'+
        '<div><small>Expected delivery</small><strong>'+esc(groupExpectedDelivery({...campaign,delivery_lead_days:item.delivery_lead_days??campaign.delivery_lead_days},item.joined_at))+'</strong></div>'+
        '<div><small>Payment status</small><strong>'+esc(String(item.payment_status||'submitted').replaceAll('_',' '))+'</strong></div>'+
        '<div><small>Refund state</small><strong>'+esc(item.refund_status||campaign.refund_status||'not required')+'</strong></div>'+
        (item.refund_reference?'<div><small>Refund reference</small><strong>'+esc(item.refund_reference)+'</strong></div>':'')+
        (item.origin?.distribution_center?'<div><small>Distribution center</small><strong>'+esc(item.origin.distribution_center)+'</strong></div>':'')+
        '<div><small>Your handover</small><strong>'+esc(item.customer_confirmed_at?'Confirmed '+fmtDateTime(item.customer_confirmed_at):'Not confirmed')+'</strong></div>'+
      '</div>'+
      (campaign.status==='ready_pickup'&&item.payment_status==='verified_paid'&&item.refund_status==='not_required'&&!item.customer_confirmed_at?'<button type="button" data-group-confirm-receipt="'+esc(item.participation_id)+'">Confirm I received my items</button>':'')+
      '<div role="status" data-group-receipt-status="'+esc(item.participation_id)+'"></div>'+
    '</article>';
  }).join('');
}

function refreshEstimates(){
  renderMarket();
  document.querySelectorAll('[data-product-shipping-info]').forEach(element=>{
    const product=catalogue.find(row=>row.id===element.dataset.productShippingInfo);
    if(product)element.outerHTML=detailsHtml(product);
  });
}
document.addEventListener?.('leogo:delivery-estimates-ready',refreshEstimates);

async function loadMarket(){
  const status=$('#groupOrderMarketStatus');
  if(status)status.textContent='Loading campaigns…';
  const {data,error}=await client.rpc('customer_marketplace_catalogue');
  if(error){
    if(status)status.textContent=error.message;
    return;
  }
  catalogue=Array.isArray(data)?data:[];
  await attachGroupDeliveryPeriods();
  if(status)status.textContent='';
  refreshEstimates();
}

let reservations=[];
function renderReservations(error){
  const host=$('#customerGroupReservations');
  if(!host)return;
  if(error){host.textContent='Unable to load your Group Order reservations. Please refresh.';return;}
  const labels={reserved:'Units reserved',expired:'Reservation expired',reported:'Payment reported. Awaiting verification.',
    refund_due:'Payment verified. Refund pending.',refunded:'Refund recorded',rejected:'Payment report rejected. You can correct the reference or contact LEOGO.'};
  host.innerHTML=reservations.map(r=>'<article class="shipping-moq-row"><h4>'+esc(r.product_name)+'</h4><p>'+
    esc(labels[r.status]||r.status)+(r.status==='reserved'?' until '+esc(fmtDateTime(r.expires_at)):'')+' · '+money(r.paid_amount_kes??r.amount_kes)+'</p>'+
    (r.refund_reference?'<p>Refund reference '+esc(r.refund_reference)+'</p>':'')+
    (['reserved','expired','rejected'].includes(r.status)?'<button type="button" data-resume-group="'+esc(r.id)+'">'+
      (r.status==='reserved'?'Continue reservation':r.status==='rejected'?'Correct payment reference':'Report a payment already sent')+'</button>':'')+'</article>').join('');
}
async function loadCustomer(){
  const read=++groupCustomerRead;
  const {data:{user}}=await client.auth.getUser();
  if(read!==groupCustomerRead)return;
  if(!user){
    groups=[];reservations=[];
    renderCustomer();renderReservations();
    return;
  }
  const [{data,error},holds]=await Promise.all([
    client.rpc('customer_list_group_orders'),client.rpc('customer_list_group_payment_reservations')
  ]);
  if(read!==groupCustomerRead)return;
  reservations=Array.isArray(holds.data)?holds.data:[];
  renderReservations(holds.error);
  groups=error?[]:(Array.isArray(data)?data:[]);
  if(error){const host=$('#customerGroupOrderList');if(host)host.textContent='Unable to load your Group Orders. Please refresh.';return;}
  if(!error){
    const result=await client.rpc('customer_group_delivery_lead_days');
    if(read!==groupCustomerRead)return;
    if(result.error)console.warn('[Group Orders] Joined-order estimate lookup unavailable:',result.error.message);
    else{
      const savedDays=new Map((Array.isArray(result.data)?result.data:[]).map(row=>[row.campaign_id,row.delivery_lead_days]));
      groups.forEach(item=>{
        const campaignId=item.campaign_id||item.campaign?.id;
        if(savedDays.has(campaignId))item.delivery_lead_days=savedDays.get(campaignId);
      });
    }
  }
  renderCustomer();
}

let groupReservation=null, groupOpenRequest=0, groupExpiryTimer;
function resetGroupDialog(){
  clearTimeout(groupExpiryTimer);
  groupReservation=null;
  $('#groupJoinQuantity').disabled=false;
  $('#groupJoinQuantity').value='1';
  $('#groupJoinQuantity').max='';
  $('#groupJoinPaymentReference').value='';
  $('#groupJoinPaymentReference').required=false;
  $('#groupPaymentReferenceField').hidden=true;
  $('#groupReserveButton').hidden=false;
  $('#groupReserveButton').disabled=false;
  $('#groupJoinForm button[type="submit"]').hidden=true;
  $('#groupJoinForm button[type="submit"]').disabled=false;
  $('#groupJoinStatus').textContent='';
  $('#groupPaymentDestination').textContent='Reserve your units to see the official M-Pesa Till.';
}
function displayReservation(reservation){
  clearTimeout(groupExpiryTimer);
  groupReservation=reservation;
  const destination=reservation.destination;
  $('#groupJoinQuantity').value=reservation.quantity;
  $('#groupJoinQuantity').disabled=true;
  $('#groupJoinTotal').textContent='Reserved amount: '+money(reservation.amount_kes);
  $('#groupReserveButton').hidden=true;
  $('#groupPaymentReferenceField').hidden=false;
  $('#groupJoinPaymentReference').required=true;
  $('#groupJoinForm button[type="submit"]').hidden=false;
  const message=$('#groupPaymentDestination');
  const stop=()=>{message.textContent='Do not send a new payment. If you already paid, submit the M-Pesa reference for review.';};
  const remaining=Date.parse(reservation.expires_at)-Date.now();
  if(!destination?.till_number||remaining<=0){stop();return;}
  message.textContent='Pay '+money(reservation.amount_kes)+' to '+(destination.display_name||'LEOGO')+
    ' • Till '+destination.till_number+(destination.business_name?' • '+destination.business_name:'')+
    '. Submit the M-Pesa reference by '+fmtDateTime(reservation.expires_at)+'.';
  groupExpiryTimer=setTimeout(stop,remaining);
}
async function openJoin(id){
  const request=++groupOpenRequest;
  if(!catalogue.some(row=>row.group_campaign?.id===id))await loadMarket();
  if(request!==groupOpenRequest)return;
  const product=catalogue.find(row=>row.group_campaign?.id===id);
  if(!product||!canJoin(product.group_campaign))return;
  const campaign=product.group_campaign;
  resetGroupDialog();
  $('#groupJoinCampaignId').value=id;
  $('#groupJoinTitle').textContent=product.product_name;
  $('#groupJoinSummary').textContent=
    'MOQ '+campaign.minimum_quantity+' · '+campaign.quantity_committed+' joined · payments close '+fmtDateTime(campaign.closing_at)+' · Estimated delivery '+groupExpectedDelivery(campaign);
  $('#groupJoinModal').hidden=false;
  updateTotal();
}
function updateTotal(){
  const product=catalogue.find(row=>row.group_campaign?.id===$('#groupJoinCampaignId')?.value);
  const quantity=Number($('#groupJoinQuantity')?.value||0);
  $('#groupJoinTotal').textContent=product
    ? 'Estimated total: '+money(quantity*Number(product.group_campaign.customer_unit_price_kes||0))
    : '';
}
async function reserveUnits(){
  const button=$('#groupReserveButton'), quantity=$('#groupJoinQuantity');
  if(button.disabled||!quantity.reportValidity())return;
  const request=groupOpenRequest;
  button.disabled=true;
  quantity.disabled=true;
  const status=$('#groupJoinStatus');
  status.textContent='Reserving units…';
  try{
    const {data,error}=await client.rpc('customer_reserve_group_order',{
      p_campaign_id:$('#groupJoinCampaignId').value,p_quantity:Number(quantity.value)
    });
    if(request!==groupOpenRequest)return;
    if(error||!data?.id)throw error||new Error('Unable to reserve units. Do not pay.');
    status.textContent='';
    displayReservation(data);
  }catch(error){
    if(request===groupOpenRequest)status.textContent=error?.message||'Unable to reserve units. Do not pay.';
  }finally{
    if(request===groupOpenRequest&&!groupReservation){button.disabled=false;quantity.disabled=false;}
  }
}
async function resumeReservation(id){
  const saved=reservations.find(r=>r.id===id);
  if(!saved)return;
  const request=++groupOpenRequest;
  resetGroupDialog();
  $('#groupJoinCampaignId').value=saved.campaign_id;
  $('#groupJoinTitle').textContent=saved.product_name;
  $('#groupJoinSummary').textContent='';
  $('#groupJoinModal').hidden=false;
  displayReservation(saved);
  if(saved.status==='reserved'){
    const {data,error}=await client.rpc('customer_reserve_group_order',{p_campaign_id:saved.campaign_id,p_quantity:saved.quantity,p_existing_reservation_id:saved.id});
    if(!error&&request===groupOpenRequest&&groupReservation?.id===saved.id&&data?.id===saved.id
       &&!$('#groupJoinForm button[type="submit"]').disabled)displayReservation(data);
  }
}
async function submitJoin(event){
  event.preventDefault();
  const button=$('#groupJoinForm button[type="submit"]');
  if(button.disabled||!groupReservation)return;
  const request=groupOpenRequest;
  const status=$('#groupJoinStatus');
  button.disabled=true;
  status.textContent='Submitting payment reference…';
  try{
    const {data,error}=await client.rpc('customer_submit_group_reservation_payment',{
      p_reservation_id:groupReservation.id,p_payment_reference:$('#groupJoinPaymentReference').value.trim()
    });
    if(request!==groupOpenRequest)return;
    if(error||!data?.status)throw error||new Error('Unable to submit your reference. Please retry.');
    clearTimeout(groupExpiryTimer);
    $('#groupPaymentDestination').textContent='';
    groupReservation=null;
    status.textContent=data.status==='joined'
      ? 'Joined successfully. Your payment is awaiting Admin verification.'
      : 'Your payment report is in My Group Orders. LEOGO will review the receipt.';
    await Promise.allSettled([loadMarket(),loadCustomer()]);
    if(request===groupOpenRequest&&data.status==='joined')$('#groupJoinModal').hidden=true;
  }catch(error){
    if(request===groupOpenRequest)status.textContent=error?.message||'Unable to submit your reference. Please retry.';
  }finally{
    if(request===groupOpenRequest)button.disabled=!groupReservation;
  }
}

const init=()=>{
  loadStyle();
  ensureUI();
  loadMarket().catch(error=>console.warn('[Group Orders] Marketplace load failed:',error));
  loadCustomer().catch(error=>console.warn('[Group Orders] Customer orders load failed:',error));
  client.auth.onAuthStateChange?.((event,session)=>{
    const nextUser=session?.user?.id||null;
    if(nextUser!==groupCurrentUserId||event==='SIGNED_OUT'){
      groupCurrentUserId=nextUser;
      groupCustomerRead++;groupOpenRequest++;clearTimeout(groupExpiryTimer);groupReservation=null;groups=[];reservations=[];renderCustomer();renderReservations();
      const modal=$('#groupJoinModal');if(modal)modal.hidden=true;
      if(session?.user)setTimeout(()=>loadCustomer().catch(()=>{}),0);
    }
  });

  $('#refreshGroupMarketplace')?.addEventListener('click',()=>loadMarket().catch(error=>console.warn('[Group Orders] Refresh failed:',error)));
  $('#refreshCustomerGroups')?.addEventListener('click',()=>loadCustomer().catch(error=>console.warn('[Group Orders] Customer refresh failed:',error)));
  $('#groupJoinQuantity')?.addEventListener('input',updateTotal);
  $('#groupJoinForm')?.addEventListener('submit',submitJoin);
  $('#groupReserveButton')?.addEventListener('click',reserveUnits);

  document.addEventListener('change',event=>{
    if(['profileCounty','profileEstate','checkoutCounty','checkoutEstate','checkoutDeliveryZone'].includes(event.target.id))refreshEstimates();
  });

  document.addEventListener('click',event=>{
    const join=event.target.closest('[data-join-group]');
    if(join)openJoin(join.dataset.joinGroup).catch(error=>{const el=$('#groupPaymentDestination');if(el)el.textContent=error?.message||'Unable to load official payment details. Do not pay.';});
    const resume=event.target.closest('[data-resume-group]');
    if(resume)resumeReservation(resume.dataset.resumeGroup).catch(error=>console.warn('[Group Orders] Reservation unavailable:',error));
    if(event.target.closest('[data-close-group]')){
      groupOpenRequest++;clearTimeout(groupExpiryTimer);groupReservation=null;$('#groupJoinModal').hidden=true;
      loadCustomer().catch(error=>console.warn('[Group Orders] Reservations unavailable:',error));
    }
    const receipt=event.target.closest('[data-group-confirm-receipt]');
    if(receipt&&!receipt.disabled&&confirm('Confirm you have physically received all items for this Group Order participation?')){
      receipt.disabled=true;
      client.rpc('customer_confirm_group_receipt',{p_participation_id:receipt.dataset.groupConfirmReceipt}).then(({error})=>{if(error)throw error;return loadCustomer();}).catch(error=>{alert(error?.message||'Receipt confirmation failed. Please retry.');receipt.disabled=false;});
    }
  });
};

if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});
else init();

})();
