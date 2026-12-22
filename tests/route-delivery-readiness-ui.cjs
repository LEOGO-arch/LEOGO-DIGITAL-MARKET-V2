'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const read=file=>fs.readFileSync(path.join(__dirname,'..',file),'utf8');
const {quoteText}=require('../js/route-delivery.js');
const tick=()=>new Promise(resolve=>setImmediate(resolve));
function node(){return {textContent:'',hidden:false,disabled:false,children:[],append(...children){this.children.push(...children);},replaceChildren(...children){this.children=[...children];},setAttribute(){},style:{}};}

async function shippingLocationChecks(){
 const source=read('js/shipping-moq.js');
 const start=source.indexOf('function locationValue('),end=source.indexOf('function groupExpectedDelivery(',start);
 const elements=new Map([['#profileCounty',{value:'',textContent:'Select county Nairobi Siaya'}],['#checkoutCounty',{value:'',textContent:'Select county Nairobi Siaya'}]]);
 const ctx={$:id=>elements.get(id),norm:value=>String(value||'').trim().toLowerCase()};vm.createContext(ctx);
 vm.runInContext(source.slice(start,end),ctx);
 const product={shipping_profile:{origin_country:'Kenya',origin_county_region:'Nairobi',inter_county_min:2,inter_county_max:3,inter_county_unit:'days'}};
 assert.equal(ctx.locationValue(['#profileCounty','#checkoutCounty']),'');
 const unknown=ctx.classify(product);assert.equal(unknown.key,'default');assert.match(unknown.label,/General/);assert.doesNotMatch(unknown.route,/→/);
 for(const placeholder of ['Select county','Choose location','unknown','not provided','  ','null','—']){
  elements.get('#profileCounty').value=placeholder;
  assert.equal(ctx.locationValue(['#profileCounty']),'');
 }
 elements.get('#profileCounty').value='';elements.get('#checkoutCounty').value='Siaya';
 assert.equal(ctx.classify(product).key,'inter_county');assert.match(ctx.classify(product).route,/Nairobi → Siaya/);
 elements.get('#checkoutCounty').value='Nairobi';assert.equal(ctx.classify(product).key,'same_county');
}

async function etaChecks(){
 const nodes=new Map(),listeners=new Map();
 const parent={append(element){nodes.set('#'+element.id,element);}};
 nodes.set('#checkoutDeliveryFeeValue',{closest(){return {parentElement:parent};}});
 const defaults={local_min:30,local_max:60,local_unit:'minutes',same_county_min:1,same_county_max:2,same_county_unit:'days',inter_county_min:2,inter_county_max:3,inter_county_unit:'days'};
 const result=(name,county='Nairobi')=>({data:name==='public_product_delivery_durations'?[{product_id:'p',seller_county:county,local_minutes:30}]:name==='public_delivery_eta_settings'?{cbd:120,estate:240,outside:1440,inter_county:2880,pickup:1440}:defaults});
 const db={rpc:async name=>result(name)};
 const doc={querySelector:id=>nodes.get(id),createElement:()=>node(),addEventListener(type,callback){listeners.set(type,callback);},dispatchEvent(){}};
 const ctx={window:{leogoAuth:{client:db}},document:doc,Event:class{constructor(type){this.type=type;}},Date,Number,Map,Promise,console};vm.createContext(ctx);vm.runInContext(read('js/delivery-eta.js'),ctx);await tick();
 const api=ctx.window.leogoDeliveryEta;
 for(const unknown of ['',null,'Choose county','Select delivery county','unknown','not set','n/a','—']){
  assert.equal(api.estimate('p',unknown,'cbd'),null);assert.equal(api.productEstimate('p',unknown,'cbd'),null);
  api.showCheckout([{productId:'p'}],unknown,'cbd');assert.match(nodes.get('#checkoutDeliveryEstimate').textContent,/Choose your delivery county/);assert.doesNotMatch(nodes.get('#checkoutDeliveryEstimate').textContent,/Approximate delivery:/);
 }
 assert.equal(api.estimate('p','Nairobi','cbd').crossCounty,false);
 assert.equal(api.estimate('p','Siaya','cbd').crossCounty,true);
 const stale=[];db.rpc=name=>new Promise(resolve=>stale.push(()=>resolve(result(name,'Nairobi'))));
 const old=api.load();assert.equal(api.estimate('p','Nairobi','cbd'),null,'Changing account clears cached destinations immediately');
 db.rpc=async name=>result(name,'Siaya');await api.load();
 stale.forEach(resolve=>resolve());await old;
 assert.equal(api.estimate('p','Siaya','cbd').crossCounty,false,'Late old-account ETA data cannot overwrite current data');
 db.rpc=async()=>{throw new Error('Unavailable');};await api.load();assert.equal(api.estimate('p','Siaya','cbd'),null,'Failed refresh cannot retain a stale delivery promise');
}

async function productQuoteChecks(){
 const quoteNode=node(),county={value:''};let calls=0,resolveQuote;
 const db={rpc:async()=>{calls++;return {data:{applies:true,delivery_fee_kes:500,min_minutes:1440,max_minutes:2880}};}};
 const doc={readyState:'loading',addEventListener(){},querySelector:id=>id==='#checkoutCounty'?county:id==='#profileCounty'?{value:''}:id==='#checkoutDeliveryZone'?{value:'outside'}:null};
 const ctx={window:{document:doc,leogoAuth:{client:db}},console,Date,Map,WeakMap,Number,setTimeout};vm.createContext(ctx);vm.runInContext(read('js/route-delivery.js'),ctx);
 const api=ctx.window.leogoRouteDelivery,details={querySelector:()=>quoteNode},card={dataset:{liveProductCard:'p'},querySelector:()=>details};
 for(const unknown of ['','  ','Select county','unknown','not provided','undefined']){county.value=unknown;await api.productQuote(card);assert.match(quoteNode.textContent,/Select your delivery county/);}
 assert.equal(calls,0,'Unknown destination does not request a priced quote');
 county.value='Nairobi';db.rpc=()=>{calls++;return new Promise(resolve=>{resolveQuote=resolve;});};const pending=api.productQuote(card);
 county.value='';await api.productQuote(card);resolveQuote({data:{applies:true,delivery_fee_kes:500,min_minutes:1440,max_minutes:2880}});await pending;
 assert.match(quoteNode.textContent,/Select your delivery county/,'A cleared destination invalidates the in-flight priced response');
 for(const reason of ['destination_required','delivery_location_required','location_unknown'])assert.doesNotMatch(quoteText({reason,delivery_fee_kes:0,min_minutes:1,max_minutes:1}),/KSh|Expected arrival/);
 assert.doesNotMatch(quoteText({applies:false,quotation_required:true,delivery_fee_kes:0,min_minutes:1,max_minutes:1}),/KSh|Expected arrival/);
 assert.match(quoteText({applies:false,quotation_required:true}),/quotation required/i);
 assert.doesNotMatch(quoteText({applies:true,delivery_fee_kes:null,min_minutes:null,max_minutes:null}),/KSh|Expected arrival/,'Null is not a free delivery quote or an immediate arrival');
}

async function adminReportChecks(){
 const source=read('admin/route-delivery.js');const start=source.indexOf('function clearReadiness('),end=source.indexOf('function countyOptions(',start);
 const ids=['routePackageReadinessStatus','routePackageReadinessList','routePackageReadinessCount','routePackageReadinessPrevious','routePackageReadinessNext'];
 const nodes=new Map(ids.map(id=>['#'+id,node()]));let args;
 const product={product_id:'p',product_name:'<img src=x onerror=alert(1)>',seller_name:'Fixture Seller',listing_status:'active',missing_weight:true,missing_dimensions:true,missing_location:false};
 const db={rpc:async(name,p)=>{assert.equal(name,'admin_delivery_package_readiness');args=p;return {data:{total:51,products:p.p_offset===0?Array.from({length:50},()=>product):[product]}};}};
 const ctx={$:id=>nodes.get(id),document:{createElement:()=>node()},db,Number,Math};vm.createContext(ctx);
 vm.runInContext('const readinessPageSize=50;let readinessOffset=0,readinessRequest=0,readinessSignedIn=true;'+source.slice(start,end)+';globalThis.signout=()=>{readinessSignedIn=false;clearReadiness();};',ctx);
 await ctx.loadReadiness(0);assert.equal(args.p_limit,50);assert.equal(args.p_offset,0);
 assert.equal(nodes.get('#routePackageReadinessList').children.length,50);
 assert.equal(nodes.get('#routePackageReadinessList').children[0].children[0].textContent,product.product_name,'Untrusted product names render as text');
 assert.match(nodes.get('#routePackageReadinessList').children[0].children[2].textContent,/weight range, packaged dimensions/);
 assert.equal(nodes.get('#routePackageReadinessPrevious').disabled,true);assert.equal(nodes.get('#routePackageReadinessNext').disabled,false);
 await ctx.loadReadiness(50);assert.equal(args.p_offset,50);assert.match(nodes.get('#routePackageReadinessCount').textContent,/51–51 of 51/);assert.equal(nodes.get('#routePackageReadinessNext').disabled,true);
 db.rpc=async()=>({error:{message:'Permission denied'}});await ctx.loadReadiness(0);assert.equal(nodes.get('#routePackageReadinessList').children.length,0);assert.match(nodes.get('#routePackageReadinessStatus').textContent,/Admin permissions/);
 let complete;db.rpc=()=>new Promise(resolve=>{complete=resolve;});const pending=ctx.loadReadiness(0);ctx.signout();complete({data:{total:1,products:[product]}});await pending;
 assert.equal(nodes.get('#routePackageReadinessList').children.length,0,'Late privileged report response cannot repopulate after logout');
 assert.match(nodes.get('#routePackageReadinessStatus').textContent,/Sign in/);
}

(async()=>{await shippingLocationChecks();await etaChecks();await productQuoteChecks();await adminReportChecks();console.log('Delivery readiness UI: blank/placeholder locations, general estimates, stale ETA/quote responses, quotation fallback and paginated Admin report passed.');})().catch(error=>{console.error(error);process.exitCode=1;});
