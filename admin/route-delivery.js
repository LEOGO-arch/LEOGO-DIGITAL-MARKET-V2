/* Route administration extends delivery settings; existing local rules stay separate. */
(()=>{
'use strict';
const db=window.leogoAdminDb;if(!db)return;
const $=s=>document.querySelector(s);
let routes=[],counties=[];
const esc=v=>String(v??'').replace(/[&<>"']/g,m=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
const status=text=>{const n=$('#routeDeliveryAdminStatus');if(n)n.textContent=text;};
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
 const [locationResult,result]=await Promise.all([db.from('kenya_counties').select('code,name').eq('is_active',true).order('name'),db.rpc('admin_list_delivery_routes')]);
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
 section.innerHTML='<div class="form-section-head"><div><span>🚚</span><div><h3>Inter-County Route, Weight & Volume Pricing</h3><p>The higher applicable weight or volume charge applies. Local delivery fees and timelines remain unchanged.</p></div></div></div><form id="routeDeliveryForm"><input name="id" type="hidden"><div class="form-grid"><label>Dispatch county<select name="origin_county_code" required></select></label><label>Destination county<select name="destination_county_code" required></select></label><label>Minimum delivery minutes<input name="min_minutes" type="number" min="1" step="1" required></label><label>Maximum delivery minutes<input name="max_minutes" type="number" min="1" step="1" required></label><label><span>Route enabled</span><input name="is_active" type="checkbox"></label></div><div style="padding:0 20px"><p>Use consecutive bands without gaps or overlaps. A parcel above the configured bands requires LEOGO review. Activate routes only after sellers complete package profiles and required routes are configured. Once any route is active, inter-county checkout requires a matching active route and complete package details.</p><div id="routeDeliveryBands"></div><button id="routeDeliveryAddBand" type="button">+ Add band</button> <button type="submit">Save Route</button> <button id="routeDeliveryNew" type="button">New Route</button><p id="routeDeliveryAdminStatus" role="status"></p></div></form><div style="padding:20px"><button id="routeDeliveryRefresh" type="button">Refresh Routes</button><div id="routeDeliveryList"></div></div>';
 host.append(section);$('#routeDeliveryForm').addEventListener('submit',save);$('#routeDeliveryAddBand').addEventListener('click',()=>addBand());$('#routeDeliveryNew').addEventListener('click',()=>editRoute());$('#routeDeliveryRefresh').addEventListener('click',()=>load().catch(e=>status(e.message)));
 editRoute();
 db.auth.getSession().then(({data})=>{if(data?.session)load().catch(e=>status(e.message));});
 db.auth.onAuthStateChange((event,session)=>{if(session&&event==='SIGNED_IN')setTimeout(()=>load().catch(e=>status(e.message)),0);if(event==='SIGNED_OUT'){$('#routeDeliveryList').replaceChildren();editRoute();}});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
