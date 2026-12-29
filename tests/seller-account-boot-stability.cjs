const assert=require('node:assert/strict');
const {test}=require('node:test');
const fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('partner/partner.js','utf8');
const block=source.slice(source.indexOf('let sellerLoadFlight=null;'),source.indexOf('\nfunction formatDate'));
function deferred(){let resolve;const promise=new Promise(r=>resolve=r);return {resolve,promise};}
function harness(responses){
 const calls=[],timers=new Map(),renders=[],messages=[];
 let time=0,timerId=0;
 const dashboard={hidden:true};
 const context={AbortController,console:{warn(){},error(){}},currentUser:{id:'a'},activeRole:'seller',seller:null,sellerDashboard:dashboard,
 $:()=>({dataset:{sellerContent:'orders'}}),primeSellerLocationOptions(){},showSellerBoot:(...a)=>messages.push(a),hideSellerBoot(){},
 showSellerBootError:e=>messages.push(['error',e.message]),renderSeller:view=>{renders.push([view,context.seller]);dashboard.hidden=!context.seller;},
 client:{rpc(name){calls.push(name);return {abortSignal(signal){const r=responses.shift();return typeof r==='function'?r(signal):Promise.resolve(r);}}}},
 setTimeout(fn,delay){const id=++timerId;timers.set(id,{fn,at:time+delay});return id;},clearTimeout:id=>timers.delete(id),
 mountPartnerSubscription:async()=>{},renderProducts(){},...Object.fromEntries(['loadPartnerNotifications','loadProducts','loadTaxonomy','loadSellerSettlementData','loadSellerEarnings','loadSellerOrders','loadSellerReviews','loadKenyaLocations'].map(k=>[k,async()=>{}]))};
 vm.createContext(context);vm.runInContext(block+';this.load=loadSeller;this.invalidate=invalidateSellerBoot;',context);
 async function advance(ms){time+=ms;for(const [id,t] of [...timers])if(t.at<=time){timers.delete(id);t.fn();}for(let i=0;i<12;i++)await Promise.resolve();}
 return {context,calls,renders,messages,advance,timers};
}
test('one account request survives an 8-second delay and concurrent opens',async()=>{
 const d=deferred(),h=harness([()=>d.promise]);
 const a=h.context.load(),b=h.context.load();assert.equal(a,b);assert.equal(h.calls.length,1);
 await h.advance(9000);assert.equal(h.renders.length,0);assert.ok(!h.messages.some(m=>m[0]==='error'));
 d.resolve({data:{application_status:'approved'},error:null});assert.equal(await a,true);assert.equal(h.renders.length,1);
 assert.equal(h.timers.size,0);
});
test('30-second timeout aborts the old request, automatically retries once',async()=>{
 let signal;const h=harness([s=>{signal=s;return new Promise(()=>{});},{data:{application_status:'approved'},error:null}]);
 const p=h.context.load();await h.advance(30000);assert.equal(signal.aborted,true);await h.advance(800);assert.equal(await p,true);assert.equal(h.calls.length,2);
});
test('permission errors are not retried or interpreted as unregistered',async()=>{
 const h=harness([{error:{message:'permission denied',code:'42501'},status:403}]);
 assert.equal(await h.context.load(),false);assert.equal(h.calls.length,1);assert.equal(h.renders.length,0);
});
test('late response after sign-out or account switch does not render protected data',async()=>{
 const d=deferred(),h=harness([()=>d.promise]);const p=h.context.load();
 h.context.invalidate();h.context.currentUser={id:'b'};d.resolve({data:{application_status:'approved'}});assert.equal(await p,false);assert.equal(h.renders.length,0);
});
test('confirmed empty account opens onboarding; a transient refresh preserves visible dashboard',async()=>{
 const h=harness([{data:null}]);assert.equal(await h.context.load(),true);assert.equal(h.renders[0][1],null);
 const h2=harness([{data:{application_status:'approved'}},{error:{message:'Failed to fetch'},status:0},{error:{message:'Failed to fetch'},status:0}]);
 await h2.context.load();const p=h2.context.load();await h2.advance(0);await h2.advance(800);assert.equal(await p,false);assert.equal(h2.context.sellerDashboard.hidden,false);assert.equal(h2.renders.length,1);
});
test('same seller identity SIGNED_IN and INITIAL_SESSION are handled without reopening role',()=>{
 assert.match(source,/activeRole==='seller'&&s\?\.user&&currentUser\?\.id===s\.user\.id&&\['SIGNED_IN','INITIAL_SESSION'\]\.includes\(event\)/);
});

test('in-progress upload prevents stale account response from re-rendering editor',async()=>{
 const first=deferred(),h=harness([()=>first.promise]);
 const refresh=h.context.load();const form={hidden:false},button={disabled:false,textContent:'Save'};
 const op=h.context.beginSellerWrite(form,button);assert.ok(op);assert.equal(button.disabled,true);
 assert.equal(h.context.beginSellerWrite(form,button),null);
 assert.equal(await h.context.load(),false);assert.equal(h.calls.length,1);
 first.resolve({data:{application_status:'approved'}});
 assert.equal(await refresh,false);assert.equal(h.renders.length,0);
 h.context.endSellerWrite(op);assert.equal(button.disabled,false);
});
test('write cannot continue after account changes',()=>{
 const h=harness([]);const op=h.context.beginSellerWrite({},null);
 h.context.currentUser={id:'other'};assert.throws(()=>h.context.assertSellerWrite(op),/session changed/);
 h.context.endSellerWrite(op);
});
test('seller registration refresh preserves the open form and selected file',()=>{
 const nodes=new Map(),fields=id=>{if(!nodes.has(id))nodes.set(id,{value:'',dataset:{},hidden:false});return nodes.get(id);};
 const reg={hidden:false};const file={name:'permit.pdf'};fields('#sellerBusinessName').value='in progress';fields('#sellerBusinessIdDocument').files=[file];
 const c=vm.createContext({sellerReg:reg,seller:{application_status:'approved',business_name:'old profile'},currentUser:{id:'a'},sellerShell:{classList:{toggle(){}}},sellerDashboard:{},sellerOnboarding:{},approvedArea:{},sellerPendingArea:{},sellerDocsForm:{},
 $:fields,$$:()=>[],hideSellerBoot(){},readSellerEditor:()=>({kind:'registration'}),renderSellerSummary(){},formatDate(){},sellerStatusCopy(){},openSellerView(){},document:{dispatchEvent(){}},CustomEvent:class{}});
 vm.runInContext(source.slice(source.indexOf('function renderSeller('),source.indexOf('function openSellerCorrection(')),c);
 c.renderSeller('profile');assert.equal(reg.hidden,false);assert.equal(fields('#sellerBusinessName').value,'in progress');assert.equal(fields('#sellerBusinessIdDocument').files[0],file);
});
