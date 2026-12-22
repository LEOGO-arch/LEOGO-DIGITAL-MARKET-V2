'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync(require('node:path').join(__dirname,'../js/app.js'),'utf8');
const start=source.indexOf('  function renderCartRouteQuote(');
const end=source.indexOf('  [checkoutCounty,checkoutSubCounty,',start);
assert.ok(start>0&&end>start);
function node(){return {hidden:false,textContent:'',dataset:{},setAttribute(k){if(k==='hidden')this.hidden=true;},setAttributeNS(){},append(){}};}
const ids=new Map(['checkoutRouteDeliverySummary','cartRouteDeliverySummary','checkoutPromotionQuoteStatus','checkoutSubtotalValue','checkoutMarketDaySavingsValue','checkoutLeogoDeliveryOfferValue'].map(k=>[k,node()]));
const context={console,Date,JSON,Number,Math,Promise,
 document:{getElementById:id=>ids.get(id),createElement:()=>node()},
 testCart:[{productId:'a',quantity:3}],cartItemSource:()=> 'seller',cartShellItems:node(),
 checkoutDeliveryZone:{value:'outside'},checkoutCounty:{value:'Siaya'},checkoutSubCounty:{value:'Alego'},checkoutCoordinates:{value:'-0.1,34.2'},
 checkoutShell:node(),checkoutDeliveryFeeValue:node(),checkoutGrandTotalValue:node(),checkoutServiceFeeValue:node(),checkoutPickupFeeValue:node(),paymentOrderTotal:node(),
 promotionQuoteRequest:0,promotionQuoteKey:'',promotionQuoteValue:null,promotionQuoteAt:0,
 promotionNode:id=>ids.get(id),selectedPickupStation:()=>({id:'station'}),
 deliveryMoney:n=>'KSh '+n,checkoutTotalText:()=>context.checkoutGrandTotalValue.textContent,updateCheckoutPointsTotals(){},
 window:{leogoAuth:{isAuthenticated:()=>true,client:{}},leogoRouteDelivery:{renderQuote:(n,q)=>{n.textContent=q?.dispatch_counties?.join(', ')||'';}}}
};
vm.createContext(context);
vm.runInContext(source.slice(start,end),context);
const quote={items_subtotal_kes:600,service_fee_kes:30,pickup_fee_kes:0,delivery_fee_kes:700,grand_total_kes:1330,route_delivery:{applies:true,dispatch_counties:['Nairobi']}};
(async()=>{
 let args;
 context.window.leogoAuth.client.rpc=async(name,p)=>{args=p;assert.equal(name,'customer_market_day_checkout_quote');return {data:quote};};
 await context.refreshMarketplacePromotionQuote();
 assert.equal(args.p_items[0].quantity,3);
 assert.equal(args.p_location_link,'-0.1,34.2');
 assert.equal(context.checkoutDeliveryFeeValue.textContent,'KSh 700');
 assert.equal(context.checkoutShell.dataset.checkoutGrandTotal,'1330');
 assert.equal(ids.get('cartRouteDeliverySummary').textContent,'Nairobi');
 assert.equal(ids.get('checkoutRouteDeliverySummary').hidden,false);
 context.window.leogoAuth.client.rpc=async()=>({error:{message:'Route exceeds configured bands'}});
 assert.equal(await context.refreshMarketplacePromotionQuote(),null);
 assert.equal(context.promotionQuoteValue,null);
 assert.equal(ids.get('checkoutRouteDeliverySummary').hidden,true);
 assert.match(ids.get('cartRouteDeliverySummary').textContent,/exceeds/);
 let resolve;
 context.window.leogoAuth.client.rpc=()=>new Promise(r=>{resolve=r;});
 const old=context.refreshMarketplacePromotionQuote();
 context.window.leogoAuth.client.rpc=async()=>({data:{...quote,delivery_fee_kes:900,grand_total_kes:1530}});
 await context.refreshMarketplacePromotionQuote();
 resolve({data:quote});await old;
 assert.equal(context.checkoutDeliveryFeeValue.textContent,'KSh 900','Old location response cannot overwrite latest fee');
 context.window.leogoAuth.client.rpc=async()=>({data:{checkout_ready:false,quotation_required:true,grand_total_kes:null,route_delivery:{quotation_required:true,message:'Contact LEOGO for a delivery quotation.'}}});
 assert.equal(await context.refreshMarketplacePromotionQuote(),null,'Unpriced routes cannot advance to payment');
 assert.equal(context.promotionQuoteValue,null);
 assert.equal(context.checkoutShell.dataset.checkoutGrandTotal,'0');
 assert.equal(context.checkoutGrandTotalValue.textContent,'Pending delivery quotation');
 assert.match(ids.get('cartRouteDeliverySummary').textContent,/quotation/);
 context.testCart=[];await context.refreshMarketplacePromotionQuote();
 assert.equal(ids.get('checkoutRouteDeliverySummary').hidden,true);
 const snapshotContext={window:{document:{readyState:'loading',addEventListener(){},querySelector(){return null;}}},console,Date,Number,Map,WeakMap};
 vm.createContext(snapshotContext);
 vm.runInContext(fs.readFileSync(require('node:path').join(__dirname,'../js/route-delivery.js'),'utf8'),snapshotContext);
 const api=snapshotContext.window.leogoRouteDelivery,detail={isConnected:true};
 const db={rpc:async(name,p)=>{assert.equal(name,'order_delivery_pricing_snapshot');assert.equal(p.p_order_id,'order-one');return {data:{applies:true,dispatch_counties:['Nairobi'],delivery_fee_kes:700}};}};
 await api.orderSummary(detail,'order-one',db);
 assert.match(detail.textContent,/Nairobi.*700/);
 let resolveSnapshot;
 const stale=api.orderSummary(detail,'old-order',{rpc:()=>new Promise(r=>{resolveSnapshot=r;})});
 await api.orderSummary(detail,'new-order',{rpc:async()=>({data:null})});
 resolveSnapshot({data:{applies:true,dispatch_counties:['Stale county'],delivery_fee_kes:1}});await stale;
 assert.equal(detail.hidden,true,'Changing order cannot reveal old asynchronous pricing');
 assert.equal(detail.textContent,'');
 await api.orderSummary(detail,'denied-order',{rpc:async()=>({error:{message:'Access required'}})});
 assert.match(detail.textContent,/temporarily unavailable/);
 console.log('Route checkout: authoritative fee/totals, cart summary, error gating and stale responses passed.');
})().catch(e=>{console.error(e);process.exitCode=1;});
