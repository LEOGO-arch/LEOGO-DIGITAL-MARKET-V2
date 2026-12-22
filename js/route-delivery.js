/* Route quotes are informational here. Checkout/order RPCs validate the actual charge. */
(function(root){
'use strict';
const fields=['county_code','sub_county_code','weight_min_kg','weight_max_kg','length_cm','width_cm','height_cm'];
function packageVolume(p){return Number(p.length_cm)*Number(p.width_cm)*Number(p.height_cm)/1000000;}
function validatePackage(p){
 if(!p.county_code||!p.sub_county_code)throw new Error('Choose the dispatch county and sub-county.');
 for(const k of fields.slice(2))if(!Number.isFinite(Number(p[k]))||Number(p[k])<=0)throw new Error('Enter positive package weights and dimensions.');
 if(Number(p.weight_max_kg)<Number(p.weight_min_kg))throw new Error('Maximum weight must be at least the minimum weight.');
 return {...p,volume_m3:packageVolume(p)};
}
function durationText(min,max){
 const unit=Number(min)>=1440&&Number(max)>=1440?1440:Number(min)>=60&&Number(max)>=60?60:1;
 const format=n=>(Number(n)/unit).toLocaleString('en-KE',{maximumFractionDigits:2});
 return format(min)+'–'+format(max)+' '+({1440:'days',60:'hours',1:'minutes'}[unit]);
}
function quoteText(q){
 if(!q)return '';
 if(q.quotation_required||q.reason==='quotation_required')return q.message||'Delivery quotation required. LEOGO must confirm the delivery charge and timeline before payment.';
 if(['destination_required','destination_unknown','location_unknown','delivery_location_required'].includes(q.reason))return 'Select your delivery county to see route pricing and expected arrival.';
 if(q.applies===false||q.applied===false)return ['same_county','local_delivery'].includes(q.reason)?'Existing local delivery pricing and timelines apply.':q.message||'Delivery will be confirmed by LEOGO.';
 const origin=(q.dispatch_counties||[]).join(', ')||q.dispatch_county||q.origin_county||'';
 const fee=q.delivery_fee_kes==null||String(q.delivery_fee_kes).trim()===''?NaN:Number(q.delivery_fee_kes);
 const validRange=q.min_minutes!=null&&q.max_minutes!=null&&Number.isFinite(Number(q.min_minutes))&&Number.isFinite(Number(q.max_minutes))&&Number(q.min_minutes)>0&&Number(q.max_minutes)>=Number(q.min_minutes);
 const duration=validRange?durationText(q.min_minutes,q.max_minutes):q.duration_label||'';
 const arrival=q.expected_arrival_from||q.arrival_from||(validRange?new Date(Date.now()+Number(q.min_minutes)*60000):null);
 const arrivalTo=q.expected_arrival_to||q.arrival_to||(validRange?new Date(Date.now()+Number(q.max_minutes)*60000):null);
 const date=v=>new Date(v).toLocaleString('en-KE',{timeZone:'Africa/Nairobi',dateStyle:'medium',timeStyle:'short'});
 return [origin?'Dispatch: '+origin:'',Number.isFinite(fee)&&fee>=0?'Delivery before offers: KSh '+fee.toLocaleString('en-KE',{maximumFractionDigits:2}):'',duration,arrival?'Expected arrival: '+date(arrival)+(arrivalTo?' – '+date(arrivalTo):''):''].filter(Boolean).join(' · ');
}
const api={packageVolume,validatePackage,quoteText,durationText};
if(typeof module==='object'&&module.exports)module.exports=api;
if(!root?.document)return;
root.leogoRouteDelivery=api;
const doc=root.document,$=s=>doc.querySelector(s);
const client=()=>root.leogoPartnerClient||root.leogoAuth?.client;
let locations=[],subcounties=[],editingRequest=0,locationReady=null,packagePending=false;
const input=k=>$('#routePackage_'+k);
function status(message){const node=$('#routePackageStatus');if(node)node.textContent=message;}
function renderQuote(container,data){if(container)container.textContent=quoteText(data);}
api.renderQuote=renderQuote;
const orderRequests=new WeakMap();
api.orderSummary=async(container,orderId,dbOverride)=>{
 if(!container||!orderId)return;
 const db=dbOverride||client();if(!db)return;
 const request={};orderRequests.set(container,request);
 container.hidden=true;container.textContent='';
 try{
  const {data,error}=await db.rpc('order_delivery_pricing_snapshot',{p_order_id:orderId});
  if(orderRequests.get(container)!==request||!container.isConnected)return;
  if(error){container.hidden=false;container.textContent='Recorded delivery details are temporarily unavailable.';return;}
  if(!data?.applies)return;
  container.hidden=false;renderQuote(container,data);
 }catch(_error){
  if(orderRequests.get(container)===request&&container.isConnected){container.hidden=false;container.textContent='Recorded delivery details are temporarily unavailable.';}
 }
};
api.enhanceOrders=(host,db)=>{
 host?.querySelectorAll('[data-route-order-id]').forEach(card=>{
  if(card.querySelector('[data-route-disclosure]')||!card.dataset.routeOrderId)return;
  const disclosure=doc.createElement('details');disclosure.dataset.routeDisclosure='';
  const summary=doc.createElement('summary');summary.textContent='Delivery pricing & dispatch';
  const body=doc.createElement('p');disclosure.append(summary,body);card.append(disclosure);
  disclosure.addEventListener('toggle',()=>{if(disclosure.open)void api.orderSummary(body,card.dataset.routeOrderId,db);});
 });
};
api.sellerPayload=()=>{
 const form=$('#routePackageFields');
 if(!form)return null;
 if(packagePending)throw new Error('Package details are still loading or could not load. Reopen the product before saving.');
 const values=Object.fromEntries(fields.map(k=>[k,input(k).value]));
 fields.slice(2).forEach(k=>values[k]=Number(values[k]));
 return validatePackage(values);
};
function populateSubcounty(value=''){
 const select=input('sub_county_code');if(!select)return;
 select.replaceChildren(new Option('Select sub-county',''));
 subcounties.filter(s=>s.county_code===input('county_code').value).forEach(s=>select.add(new Option(s.name,s.code)));
 select.value=value;
}
async function loadLocations(){
 const db=client();if(!db)return;
 const [counties,subs]=await Promise.all([db.from('kenya_counties').select('code,name').eq('is_active',true).order('name'),db.from('kenya_subcounties').select('code,county_code,name').eq('is_active',true).order('name')]);
 if(counties.error||subs.error){status('Dispatch locations could not load. Refresh before saving.');return;}
 locations=counties.data||[];subcounties=subs.data||[];
 const select=input('county_code');if(!select)return;
 const current=select.value||$('#sellerCounty')?.value||'';
 select.replaceChildren(new Option('Select county',''));
 locations.forEach(c=>select.add(new Option(c.name,c.code)));
 select.value=current;populateSubcounty($('#sellerSubCounty')?.value||'');
}
function showVolume(){
 const values=Object.fromEntries(fields.map(k=>[k,input(k)?.value]));
 const volume=packageVolume(values);
 const out=$('#routePackageVolume');if(out)out.textContent=Number.isFinite(volume)&&volume>0?volume.toLocaleString('en-KE',{maximumFractionDigits:9})+' m³':'Enter packaged dimensions';
}
function sellerInit(){
 const form=$('#sellerProductForm');if(!form||$('#routePackageFields'))return;
 const fieldset=doc.createElement('fieldset');fieldset.id='routePackageFields';
 fieldset.innerHTML='<legend>Dispatch location & packaged item size</legend><p>Use the approximate weight range and dimensions of one packaged unit. LEOGO calculates the cubic volume automatically.</p><div class="form-grid"><label>Dispatch county<select id="routePackage_county_code" required></select></label><label>Dispatch sub-county<select id="routePackage_sub_county_code" required></select></label>'+[['weight_min_kg','Minimum approximate weight (kg)'],['weight_max_kg','Maximum approximate weight (kg)'],['length_cm','Packaged length (cm)'],['width_cm','Packaged width (cm)'],['height_cm','Packaged height (cm)']].map(([k,label])=>'<label>'+label+'<input id="routePackage_'+k+'" type="number" min="0.000001" step="any" required></label>').join('')+'<div><strong>Packaged volume</strong><p id="routePackageVolume">Enter packaged dimensions</p></div></div><p id="routePackageStatus" role="status"></p>';
 form.querySelector('.product-actions')?.before(fieldset);
 if(!fieldset.parentNode)form.append(fieldset);
 input('county_code').addEventListener('change',()=>populateSubcounty());
 fieldset.addEventListener('input',showVolume);
 form.addEventListener('submit',event=>{try{api.sellerPayload();}catch(error){event.preventDefault();event.stopImmediatePropagation();status(error.message);fieldset.scrollIntoView({block:'center'});}},true);
 form.addEventListener('reset',()=>{editingRequest++;packagePending=false;fieldset.disabled=false;setTimeout(()=>{input('county_code').value=$('#sellerCounty')?.value||'';populateSubcounty($('#sellerSubCounty')?.value||'');showVolume();status('');},0);});
 doc.addEventListener('leogo:seller-product-editing',async event=>{
 const request=++editingRequest;packagePending=true;fieldset.disabled=true;status('Loading package details…');
 if(locationReady)await locationReady;
 const {data,error}=await client().rpc('seller_get_product_package',{p_product_id:event.detail.productId});
 if(request!==editingRequest)return;
 if(error){status('Package details could not load: '+error.message);return;}
 packagePending=false;fieldset.disabled=false;
 const p=data||{};fields.forEach(k=>{if(input(k))input(k).value=p[k]??'';});
 populateSubcounty(p.sub_county_code||'');showVolume();status(p.weight_max_kg?'':'Complete package details before saving this product.');
 });
 locationReady=loadLocations();
}
let productRequests=new WeakMap();
async function productQuote(card){
 const details=card?.querySelector('[data-product-details]');if(!details)return;
 let node=details.querySelector('[data-route-delivery-quote]');
 if(!node){node=doc.createElement('p');node.dataset.routeDeliveryQuote='';node.setAttribute('role','status');details.append(node);}
 const request={};productRequests.set(card,request);
 const county=String($('#checkoutCounty')?.value||$('#profileCounty')?.value||'').trim();
 if(!county||/^(?:select|choose)\b/i.test(county)||['unknown','not set','not provided','unspecified','n/a','none','null','undefined','—','--'].includes(county.toLowerCase())){node.textContent='Select your delivery county to see route pricing and expected arrival.';return;}
 const productId=card.dataset.liveProductCard;if(!productId||productId.includes(':'))return;
 node.textContent='Calculating route delivery…';
 try{
 const db=client();if(!db){node.textContent='Delivery quote is loading. Please reopen product details shortly.';return;}
 const selectedZone=$('#checkoutDeliveryZone')?.value;
 const {data,error}=await db.rpc('public_route_delivery_quote',{p_items:[{product_id:productId,quantity:1}],p_county:county,p_delivery_zone:['cbd','estate','outside'].includes(selectedZone)?selectedZone:'outside'});
 if(productRequests.get(card)!==request)return;
 node.textContent=error?'Route delivery quote unavailable. LEOGO will confirm the amount.':quoteText(data);
 }catch(error){if(productRequests.get(card)===request)node.textContent='Delivery quote unavailable. Please retry.';}
}
api.productQuote=productQuote;
function init(){sellerInit();doc.addEventListener('click',event=>{if(event.target.closest('[data-product-details-toggle]')){const card=event.target.closest('[data-live-product-card]');setTimeout(()=>{if(!card?.querySelector('[data-product-details]')?.hidden)productQuote(card);},0);}});doc.addEventListener('change',event=>{if(['checkoutCounty','profileCounty','checkoutDeliveryZone'].includes(event.target.id))doc.querySelectorAll('[data-live-product-card]').forEach(card=>{if(card.querySelector('[data-product-details]')?.hidden===false)productQuote(card);});});}
if(doc.readyState==='loading')doc.addEventListener('DOMContentLoaded',init,{once:true});else init();
})(typeof window==='undefined'?null:window);
