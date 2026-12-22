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
