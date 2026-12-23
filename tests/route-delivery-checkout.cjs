'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync(require('node:path').join(__dirname,'../js/app.js'),'utf8');
const helperStart=source.indexOf('  function cartRequiresRouteQuote(');
const helperEnd=source.indexOf('  // Lipa Pole Pole settings',helperStart);
assert.ok(helperStart>0&&helperEnd>helperStart);
const start=source.indexOf('  function renderCartRouteQuote(');
const end=source.indexOf('  [checkoutCounty,checkoutSubCounty,',start);
assert.ok(start>0&&end>start);
function node(){return {hidden:false,textContent:'',dataset:{},setAttribute(k){if(k==='hidden')this.hidden=true;},setAttributeNS(){},append(){}};}
const ids=new Map(['cartShellItems','checkoutRouteDeliverySummary','cartRouteDeliverySummary','checkoutPromotionQuoteStatus','checkoutSubtotalValue','checkoutMarketDaySavingsValue','checkoutLeogoDeliveryOfferValue'].map(k=>[k,node()]));
const context={console,Date,JSON,Number,Math,Promise,
 document:{getElementById:id=>ids.get(id),createElement:()=>node()},
 testCart:[{productId:'a',quantity:3,dispatchCounty:'Nairobi'}],cartItemSource:item=>item?.sourceType==='health_medicine'?'health_medicine':'seller',
 checkoutDeliveryZone:{value:'outside'},checkoutCounty:{value:'Siaya'},checkoutSubCounty:{value:'Alego'},checkoutCoordinates:{value:'-0.1,34.2'},
 checkoutShell:node(),checkoutDeliveryFeeValue:node(),checkoutGrandTotalValue:node(),checkoutServiceFeeValue:node(),checkoutPickupFeeValue:node(),paymentOrderTotal:node(),
 promotionQuoteRequest:0,promotionQuoteKey:'',promotionQuoteValue:null,promotionQuoteAt:0,
 promotionNode:id=>ids.get(id),selectedPickupStation:()=>({id:'station'}),
 deliveryMoney:n=>'KSh '+n,checkoutTotalText:()=>context.checkoutGrandTotalValue.textContent,updateCheckoutPointsTotals(){},
 window:{leogoAuth:{isAuthenticated:()=>true,client:{}},leogoRouteDelivery:{renderQuote:(n,q)=>{n.textContent=q?.dispatch_counties?.join(', ')||'';}}}
};
vm.createContext(context);
vm.runInContext(source.slice(helperStart,helperEnd),context);
vm.runInContext(source.slice(start,end),context);
const quote={items_subtotal_kes:600,service_fee_kes:30,pickup_fee_kes:0,delivery_fee_kes:700,grand_total_kes:1330,route_delivery:{applies:true,dispatch_counties:['Nairobi']}};
(async()=>{
 assert.equal(context.cartRequiresRouteQuote(context.testCart,'Siaya','cbd'),true);
 assert.equal(context.cartRequiresRouteQuote(context.testCart,' Nairobi County ','cbd'),false);
 assert.equal(context.cartRequiresRouteQuote([{sellerRegisteredCounty:'Siaya'}],'Siaya','estate'),false);
 assert.equal(context.cartRequiresRouteQuote([{sellerRegisteredCounty:'Siaya'},{dispatchCounty:'Nairobi'}],'Siaya','cbd'),true);
 assert.equal(context.cartRequiresRouteQuote([{productId:'legacy'}],'Siaya','cbd'),true);
 assert.equal(context.cartRequiresRouteQuote(context.testCart,'Siaya','pickup'),false);
 assert.equal(context.cartRequiresRouteQuote([{sourceType:'health_medicine'}],'Siaya','cbd'),false);
 // Early signed-out initialization must not touch a late cartShellItems binding or call a protected RPC.
 context.window.leogoAuth.isAuthenticated=()=>false;
 context.window.leogoAuth.client.rpc=()=>{throw Error('Quote requested before authentication');};
 await context.refreshMarketplacePromotionQuote();
 assert.match(ids.get('cartRouteDeliverySummary').textContent,/confirmed before payment/);
 context.window.leogoAuth.isAuthenticated=()=>true;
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
 assert.equal(context.checkoutGrandTotalValue.textContent,'Pending quote','A failed cross-county route cannot retain an old total');
 context.window.leogoAuth.client.rpc=async()=>{throw Error('Network interrupted')};
 assert.equal(await context.refreshMarketplacePromotionQuote(),null);
 assert.match(ids.get('cartRouteDeliverySummary').textContent,/Network interrupted/);
 let resolve;
 context.window.leogoAuth.client.rpc=()=>new Promise(r=>{resolve=r;});
 const old=context.refreshMarketplacePromotionQuote();
 context.window.leogoAuth.client.rpc=async()=>({data:{...quote,delivery_fee_kes:900,grand_total_kes:1530}});
 await context.refreshMarketplacePromotionQuote();
 resolve({data:quote});await old;
 assert.equal(context.checkoutDeliveryFeeValue.textContent,'KSh 900','Old location response cannot overwrite latest fee');
 let resolveEmpty;
 context.window.leogoAuth.client.rpc=()=>new Promise(r=>{resolveEmpty=r;});
 const obsolete=context.refreshMarketplacePromotionQuote();
 context.testCart=[];await context.refreshMarketplacePromotionQuote();
 resolveEmpty({data:quote});await obsolete;
 assert.equal(context.promotionQuoteValue,null,'A quote arriving after cart removal must be ignored');
 assert.equal(ids.get('checkoutRouteDeliverySummary').hidden,true);
 const feeStart=source.indexOf('  function updateCheckoutFees()');
 const feeEnd=source.indexOf("  document.addEventListener('leogo:delivery-estimates-ready'",feeStart);
 assert.ok(feeStart>0&&feeEnd>feeStart);
 const feeContext={...context,testCart:[{dispatchCounty:'Siaya',quantity:1}],checkoutCounty:{value:'Siaya'},checkoutDeliveryZone:{value:'cbd'},
  checkoutShell:{dataset:{checkoutOriginalSubtotal:'60'}},checkoutServiceRate:node(),checkoutServiceFeeValue:node(),checkoutPickupFeeRow:node(),checkoutPickupFeeRate:node(),checkoutPickupFeeValue:node(),checkoutDeliveryFeeValue:node(),checkoutGrandTotalValue:node(),
  checkoutServiceRateFor:()=>0.02,deliveryRateSettings:{cbd_fee_kes:50,estate_fee_kes:80,outside_town_fee_kes:200},checkoutDistanceQuote:null,checkoutDistanceQuoteKey:'',checkoutDistanceQuoteKeyForCurrent:()=>'',applyDeliveryRateLabels(){},refreshMarketplacePromotionQuote:async()=>null,selectedPickupStation:()=>({shipping_fee_kes:30,service_fee_percent:5})};
 vm.createContext(feeContext);
 vm.runInContext(source.slice(helperStart,helperEnd),feeContext);
 vm.runInContext(source.slice(feeStart,feeEnd),feeContext);
 feeContext.updateCheckoutFees();
 assert.equal(feeContext.checkoutDeliveryFeeValue.textContent,'KSh 50','Known same-county local fee preserved');
 assert.equal(feeContext.checkoutGrandTotalValue.textContent,'KSh 111.2');
 assert.equal(feeContext.checkoutServiceFeeValue.textContent,'KSh 1.2');
 feeContext.checkoutCounty.value='Nairobi';feeContext.updateCheckoutFees();
 assert.equal(feeContext.checkoutDeliveryFeeValue.textContent,'Awaiting route quote');
 assert.equal(feeContext.checkoutGrandTotalValue.textContent,'Pending quote');
 feeContext.checkoutDeliveryZone.value='pickup';feeContext.updateCheckoutFees();
 assert.equal(feeContext.checkoutDeliveryFeeValue.textContent,'KSh 30','Pickup station pricing unchanged');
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
