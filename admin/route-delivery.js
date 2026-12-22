/* Route administration extends delivery settings; existing local rules stay separate. */
(()=>{
'use strict';
const db=window.leogoAdminDb;if(!db)return;
const $=s=>document.querySelector(s);
let routes=[],counties=[];
const readinessPageSize=50;
let readinessOffset=0,readinessRequest=0,readinessSignedIn=false,readinessAuthRevision=0,routesRequest=0;
const esc=v=>String(v??'').replace(/[&<>"']/g,m=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
const status=text=>{const n=$('#routeDeliveryAdminStatus');if(n)n.textContent=text;};
function clearReadiness(){
 readinessRequest++;readinessOffset=0;
 $('#routePackageReadinessList')?.replaceChildren();
 if($('#routePackageReadinessCount'))$('#routePackageReadinessCount').textContent='';
 if($('#routePackageReadinessStatus'))$('#routePackageReadinessStatus').textContent='Sign in with Admin delivery settings permission to view this report.';
 for(const id of ['routePackageReadinessPrevious','routePackageReadinessNext'])if($('#'+id))$('#'+id).disabled=true;
}
async function loadReadiness(offset=readinessOffset){
 if(!readinessSignedIn)return;
 const request=++readinessRequest;
 const reportStatus=$('#routePackageReadinessStatus'),list=$('#routePackageReadinessList');
 if(!reportStatus||!list)return;
 reportStatus.textContent='Checking existing product package details…';
 $('#routePackageReadinessPrevious').disabled=true;$('#routePackageReadinessNext').disabled=true;
 try{
  const {data,error}=await db.rpc('admin_delivery_package_readiness',{p_limit:readinessPageSize,p_offset:offset});
  if(request!==readinessRequest||!readinessSignedIn)return;
  if(error)throw error;
  if(!data||!Number.isSafeInteger(Number(data.total))||Number(data.total)<0||!Array.isArray(data.products))throw new Error('Invalid report response');
  const total=Number(data.total);
  if(total>0&&offset>=total)return loadReadiness(Math.floor((total-1)/readinessPageSize)*readinessPageSize);
  readinessOffset=offset;list.replaceChildren();
  for(const product of data.products){
   const article=document.createElement('article');article.style.cssText='padding:12px;border:1px solid #dbe4ef;border-radius:9px;margin:8px 0;overflow-wrap:anywhere';
   const title=document.createElement('strong');title.textContent=product.product_name||'Unnamed product';
   const seller=document.createElement('p');seller.textContent='Seller: '+(product.seller_name||'Seller')+' · '+(product.listing_status||'Unknown status');
   const missing=document.createElement('p');
   const labels=[product.missing_weight===true?'weight range':null,product.missing_dimensions===true?'packaged dimensions':null,product.missing_location===true?'dispatch location':null].filter(Boolean);
   missing.textContent='Needs: '+(labels.join(', ')||'package review');
   article.append(title,seller,missing);list.append(article);
  }
  $('#routePackageReadinessCount').textContent=total?'Showing '+(offset+1)+'–'+(offset+data.products.length)+' of '+total+' products needing updates.':'No products are missing package weight or dimensions.';
  reportStatus.textContent='Sellers must supply accurate measurements. This report does not change product records or activate shipping routes.';
  $('#routePackageReadinessPrevious').disabled=offset===0;
  $('#routePackageReadinessNext').disabled=offset+data.products.length>=total;
 }catch(_error){
  if(request!==readinessRequest||!readinessSignedIn)return;
  list.replaceChildren();$('#routePackageReadinessCount').textContent='';
  reportStatus.textContent='Package readiness report unavailable. Refresh or verify your Admin permissions.';
 }
}
function countyOptions(){return '<option value="">Select county</option>'+counties.map(c=>'<option value="'+esc(c.code)+'">'+esc(c.name)+'</option>').join('');}
function addBand(band={}){
 const row=document.createElement('div');row.className='route-delivery-band';
 row.style.cssText='display:flex;gap:8px;flex-wrap:wrap;padding:10px 0;align-items:end;border-bottom:1px solid #ddd';
 row.innerHTML='<label>Band basis<select name="basis"><option value="weight">Weight (kg)</option><option value="volume">Volume (m³)</option></select></label>'+[['min_value','Above (exclusive, except zero)','0'],['max_value','Up to (inclusive)',''],['charge_kes','Charge (KSh)','']].map(([key,label,value])=>'<label>'+label+'<input name="'+key+'" type="number" min="0" step="any" value="'+esc(band[key]??value)+'" required></label>').join('')+'<button type="button" data-remove-route-band>Remove band</button>';
 row.querySelector('[name="basis"]').value=band.basis||'weight';
 row.querySelector('[data-remove-route-band]').addEventListener('click',()=>row.remove());
 $('#routeDeliveryBands').append(row);
}
function editRoute(route={}){
 const f=$('#routeDeliveryForm');f.reset();
 for(const k of ['id','origin_county_code','destination_county_code','min_minutes','max_minutes'])f.elements[k].value=route[k]??'';
 f.elements.is_active.checked=route.is_active===true;
 $('#routeDeliveryBands').replaceChildren();
 const bands=route.bands?.length?route.bands:[{basis:'weight'},{basis:'volume'}];bands.forEach(addBand);
 status('');
}
async function load(){
 const request=++routesRequest;
 const [locationResult,result]=await Promise.all([db.from('kenya_counties').select('code,name').eq('is_active',true).order('name'),db.rpc('admin_list_delivery_routes')]);
 if(request!==routesRequest||!readinessSignedIn)return;
 if(result.error||locationResult.error){status((result.error||locationResult.error).message);return;}
 counties=locationResult.data||[];routes=Array.isArray(result.data)?result.data:[];
 const f=$('#routeDeliveryForm');
 for(const key of ['origin_county_code','destination_county_code']){const previous=f.elements[key].value;f.elements[key].innerHTML=countyOptions();f.elements[key].value=previous;}
 const names=new Map(counties.map(c=>[c.code,c.name]));
 const list=$('#routeDeliveryList');list.replaceChildren();
 if(!routes.length){list.textContent='No inter-county routes configured.';return;}
 routes.forEach(route=>{
 const article=document.createElement('article');article.style.cssText='padding:12px;border:1px solid #dbe4ef;border-radius:9px;margin:8px 0';
 const description=document.createElement('p');description.textContent=(names.get(route.origin_county_code)||route.origin_county_code)+' → '+(names.get(route.destination_county_code)||route.destination_county_code)+' · '+(route.is_active?'Active':'Inactive')+' · '+route.min_minutes+'–'+route.max_minutes+' minutes';article.append(description);
 const summary=document.createElement('p');summary.textContent=(route.bands||[]).map(b=>b.basis+': '+b.min_value+'–'+b.max_value+' '+(b.basis==='weight'?'kg':'m³')+' = KSh '+b.charge_kes).join(' · ');article.append(summary);
 const button=document.createElement('button');button.type='button';button.textContent='Edit route';button.addEventListener('click',()=>{editRoute(route);f.scrollIntoView({block:'start',behavior:'smooth'});});article.append(button);list.append(article);
 });
}
async function save(event){
 event.preventDefault();const f=event.currentTarget,button=f.querySelector('[type="submit"]');
 const p_route={id:f.elements.id.value||null,origin_county_code:f.elements.origin_county_code.value,destination_county_code:f.elements.destination_county_code.value,is_active:f.elements.is_active.checked,min_minutes:Number(f.elements.min_minutes.value),max_minutes:Number(f.elements.max_minutes.value),bands:[...$('#routeDeliveryBands').children].map(row=>({basis:row.querySelector('[name="basis"]').value,min_value:Number(row.querySelector('[name="min_value"]').value),max_value:Number(row.querySelector('[name="max_value"]').value),charge_kes:Number(row.querySelector('[name="charge_kes"]').value)}))};
 if(p_route.origin_county_code===p_route.destination_county_code){status('Choose different counties. Existing local pricing is preserved.');return;}
 if(p_route.max_minutes<p_route.min_minutes||!p_route.bands.some(b=>b.basis==='weight')||!p_route.bands.some(b=>b.basis==='volume')||p_route.bands.some(b=>b.max_value<=b.min_value)){status('Provide valid weight and volume bands, and a maximum duration at least the minimum.');return;}
 button.disabled=true;status('Saving route…');
 try{const {error}=await db.rpc('admin_save_delivery_route',{p_route});if(error)throw error;await load();status('Route saved and audited. Existing orders retain their recorded charges.');}catch(error){status(error.message||'Route could not be saved.');}finally{button.disabled=false;}
}
function init(){
 const host=$('[data-settings-content="delivery"]')||$('[data-settings-content="fees"]');if(!host||$('#routeDeliveryForm'))return;
 const section=document.createElement('section');section.className='settings-form';section.style.marginTop='20px';
 section.innerHTML='<div class="form-section-head"><div><span>🚚</span><div><h3>Inter-County Route, Weight & Volume Pricing</h3><p>The higher applicable weight or volume charge applies. Local delivery fees and timelines remain unchanged.</p></div></div></div><form id="routeDeliveryForm"><input name="id" type="hidden"><div class="form-grid"><label>Dispatch county<select name="origin_county_code" required></select></label><label>Destination county<select name="destination_county_code" required></select></label><label>Minimum delivery minutes<input name="min_minutes" type="number" min="1" step="1" required></label><label>Maximum delivery minutes<input name="max_minutes" type="number" min="1" step="1" required></label><label><span>Route enabled</span><input name="is_active" type="checkbox"></label></div><div style="padding:0 20px"><p>Use consecutive bands without gaps or overlaps. A parcel above the configured bands requires LEOGO review. Routes remain inactive until Admin confirms readiness. Unconfigured routes or incomplete package details require a delivery quotation before payment; enabling one route does not enable others.</p><div id="routeDeliveryBands"></div><button id="routeDeliveryAddBand" type="button">+ Add band</button> <button type="submit">Save Route</button> <button id="routeDeliveryNew" type="button">New Route</button><p id="routeDeliveryAdminStatus" role="status"></p></div></form><div style="padding:20px"><button id="routeDeliveryRefresh" type="button">Refresh Routes</button><div id="routeDeliveryList"></div></div><section aria-label="Product package readiness report" style="padding:20px;border-top:1px solid #dbe4ef"><h3>Products needing weight or package details</h3><p>Existing products are listed for seller follow-up. Measurements are never guessed or filled automatically.</p><button type="button" id="routePackageReadinessRefresh">Refresh Package Report</button><p id="routePackageReadinessCount"></p><p id="routePackageReadinessStatus" role="status"></p><div id="routePackageReadinessList"></div><button type="button" id="routePackageReadinessPrevious" disabled>Previous 50</button> <button type="button" id="routePackageReadinessNext" disabled>Next 50</button></section>';
 host.append(section);$('#routeDeliveryForm').addEventListener('submit',save);$('#routeDeliveryAddBand').addEventListener('click',()=>addBand());$('#routeDeliveryNew').addEventListener('click',()=>editRoute());$('#routeDeliveryRefresh').addEventListener('click',()=>load().catch(e=>status(e.message)));
 editRoute();
 $('#routePackageReadinessRefresh').addEventListener('click',()=>loadReadiness(0));
 $('#routePackageReadinessPrevious').addEventListener('click',()=>loadReadiness(Math.max(0,readinessOffset-readinessPageSize)));
 $('#routePackageReadinessNext').addEventListener('click',()=>loadReadiness(readinessOffset+readinessPageSize));
 clearReadiness();
 const authRevision=readinessAuthRevision;
 db.auth.getSession().then(({data})=>{if(authRevision===readinessAuthRevision&&data?.session){readinessSignedIn=true;load().catch(e=>status(e.message));void loadReadiness(0);}}).catch(()=>clearReadiness());
 db.auth.onAuthStateChange((event,session)=>{if(session&&event==='SIGNED_IN'){readinessAuthRevision++;readinessSignedIn=true;setTimeout(()=>{if(readinessSignedIn){load().catch(e=>status(e.message));void loadReadiness(0);}},0);}if(event==='SIGNED_OUT'){readinessAuthRevision++;routesRequest++;readinessSignedIn=false;clearReadiness();$('#routeDeliveryList').replaceChildren();editRoute();}});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
