'use strict';
const assert=require('node:assert/strict');
const {packageVolume,validatePackage,quoteText,durationText}=require('../js/route-delivery.js');
const p={county_code:'001',sub_county_code:'00101',weight_min_kg:1,weight_max_kg:2,length_cm:100,width_cm:50,height_cm:20};
assert.equal(packageVolume(p),0.1);
assert.equal(validatePackage(p).volume_m3,0.1);
assert.throws(()=>validatePackage({...p,weight_max_kg:0.5}),/Maximum weight/);
for(const k of ['length_cm','width_cm','height_cm','weight_min_kg','weight_max_kg']){
 assert.throws(()=>validatePackage({...p,[k]:0}),/positive/);
 assert.throws(()=>validatePackage({...p,[k]:Infinity}),/positive/);
}
assert.throws(()=>validatePackage({...p,county_code:''}),/dispatch/);
assert.match(quoteText({applies:false,reason:'same_county'}),/Existing local delivery/);
assert.match(quoteText({applies:false,reason:'local_delivery'}),/Existing local delivery/);
assert.match(quoteText({applies:true,dispatch_counties:['Nairobi'],delivery_fee_kes:450,min_minutes:1440,max_minutes:2880}),/Dispatch: Nairobi.*KSh 450.*1–2 days/);
assert.equal(quoteText(null),'');
console.log('Route delivery UI: package conversion, validation, local preservation and quote rendering passed.');
assert.equal(durationText(30,60),'30–60 minutes');
assert.equal(durationText(60,180),'1–3 hours');

// The public card renders this before its hidden details and without a buyer location.
const appSource=require('node:fs').readFileSync(require('node:path').join(__dirname,'../js/app.js'),'utf8');
const dispatchLine=appSource.split('\n').find(line=>line.includes('data-product-dispatch-county'));
assert.ok(dispatchLine);
assert.ok(appSource.indexOf(dispatchLine)<appSource.indexOf('data-product-details hidden',appSource.indexOf(dispatchLine)));
const escapeExpression=appSource.match(/const receiptEscape = ([\s\S]*?)\);\n/)[1]+')';
const escapeValue=new Function('return '+escapeExpression)();
const renderDispatch=new Function('product','receiptEscape','return '+dispatchLine.trim().slice(0,-1));
assert.match(renderDispatch({dispatch_county:'Nairobi',seller_registered_county:'Siaya'},escapeValue),/Dispatched from: Nairobi County/);
assert.match(renderDispatch({seller_registered_county:'Siaya'},escapeValue),/Seller location: Siaya County \(dispatch unconfirmed\)/);
assert.match(renderDispatch({},escapeValue),/Dispatch location not specified/);
assert.match(renderDispatch({dispatch_county:'<script>'},escapeValue),/&lt;script&gt;/);
console.log('Public dispatch label: product origin priority, legacy fallback and escaping passed.');

// Product estimates must identify inter-county vs same-county, and must not use
// the text content of an unselected dropdown as a buyer county.
const shippingSource=require('node:fs').readFileSync(require('node:path').join(__dirname,'../js/shipping-moq.js'),'utf8');
const etaHelpers=shippingSource.slice(shippingSource.indexOf('function deliveryCountyValue()'),shippingSource.indexOf('// Admin-range product dates'));
const deliveryApi={zoneEstimate:(_id,zone)=>zone==='inter_county'?{label:'within 2–3 days',minMinutes:2880,maxMinutes:4320}:{label:'within 30–60 mins',minMinutes:30,maxMinutes:60},kenyaDate:(_base,m)=>'date '+m};
const etaTest=new Function('window','norm','$',etaHelpers+'; return {deliveryCountyValue,localProductEtaLabel};')({leogoDeliveryEta:deliveryApi},value=>String(value||'').trim().toLowerCase(),()=>({value:'',textContent:'Siaya Nairobi Kisumu'}));
assert.equal(etaTest.deliveryCountyValue(),'');
assert.match(etaTest.localProductEtaLabel('x','Siaya','',''),/Inter-county delivery estimate: within 2–3 days/);
assert.match(etaTest.localProductEtaLabel('x','Siaya','Siaya',''),/Same-county delivery: choose/);
assert.match(etaTest.localProductEtaLabel('x','Siaya','Siaya','cbd'),/Same-county delivery estimate: within 30–60 mins/);
assert.match(etaTest.localProductEtaLabel('x','Nairobi','Siaya','cbd'),/Inter-county delivery estimate: within 2–3 days/);
assert.match(etaTest.localProductEtaLabel('x','','Siaya','cbd'),/Dispatch county needs confirmation/);
console.log('Delivery detail label, blank dropdown, same-county and inter-county cases passed.');
