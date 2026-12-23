const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync('partner/partner.js','utf8');
const part=(a,b)=>source.slice(source.indexOf(a),source.indexOf(b,source.indexOf(a)));
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
const empty=()=>Promise.resolve();
(async()=>{
 const storage=new Map(),errors=[],requests=[],responses=[];
 const c=vm.createContext({
  currentUser:{id:'seller-a'},activeRole:'seller',seller:null,sellerDashboard:{hidden:true},sellerOnboarding:{hidden:true},sellerReg:{hidden:true},
  sessionStorage:{getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)},
  window:{setTimeout:(fn,ms)=>ms===1000?setTimeout(fn,0):setTimeout(fn,ms)},clearTimeout,AbortController,console,
  client:{rpc(name){assert.equal(name,'seller_get_own_account');return {abortSignal(signal){requests.push(signal);return responses.shift();}}}},
  showSellerBoot(){},hideSellerBoot(){},showSellerBootError:e=>errors.push(e),renderSeller(){c.sellerDashboard.hidden=false;},
  loadPartnerNotifications:empty,loadProducts:empty,loadTaxonomy:empty,loadSellerSettlementData:empty,loadSellerEarnings:empty,loadSellerOrders:empty,loadSellerReviews:empty,loadKenyaLocations:empty,renderProducts(){},
 });
 vm.runInContext(part('let sellerLoadJob=', 'let partnerNotificationRealtimeChannel='),c);
 vm.runInContext(part('function sellerAccountRetryable(', 'function formatDate('),c);
 const pending=deferred();responses.push(pending.promise);
 const first=c.loadSeller(),duplicate=c.loadSeller();
 assert.equal(first,duplicate);assert.equal(requests.length,1);
 pending.resolve({data:{application_status:'approved'}});assert.equal(await first,true);
 assert.equal(c.sellerDashboard.hidden,false);
 responses.push(Promise.resolve({error:{message:'Failed to fetch'},status:0}),Promise.resolve({data:{application_status:'approved'}}));
 assert.equal(await c.loadSeller(),true);assert.equal(requests.length,3);assert.equal(errors.length,0);
 responses.push(Promise.resolve({error:{message:'Network error'}}),Promise.resolve({error:{message:'Network error'}}));
 assert.equal(await c.loadSeller(),false);assert.equal(c.sellerDashboard.hidden,false);assert.equal(errors.length,1);
 const stale=deferred();responses.push(stale.promise);const old=c.loadSeller();c.invalidateSellerLoad();c.currentUser={id:'seller-b'};stale.resolve({data:{application_status:'approved',business_name:'old'}});assert.equal(await old,false);assert.notEqual(c.seller?.business_name,'old');
 responses.push(Promise.resolve({error:{message:'Unauthorized'},status:403}));
 assert.equal(await c.loadSeller(),false);assert.equal(c.sellerDashboard.hidden,true);assert.equal(requests.length,7);
 c.rememberSellerNavigation('products');assert.equal(c.readSellerNavigation(),'products');c.currentUser={id:'seller-a'};assert.equal(c.readSellerNavigation(),'');c.currentUser={id:'seller-b'};c.clearSellerNavigation();assert.equal(c.readSellerNavigation(),'');
 // Concurrent INITIAL_SESSION and login processing must share a single bootstrap.
 let boots=0;const login=deferred();c.currentUser=null;
 c.applyPartnerSession=async session=>{boots++;await login.promise;c.currentUser=session.user;};
 vm.runInContext(part('let partnerSessionJob=', 'async function applyPartnerSession('),c);
 const session={user:{id:'seller-a'}};
 const a=c.handleSession(session),b=c.handleSession(session);assert.equal(a,b);assert.equal(boots,1);
 login.resolve();await a;await c.handleSession({user:{id:'seller-a',email:'updated'}});assert.equal(boots,1);assert.equal(c.currentUser.email,'updated');
 assert.match(source,/openSellerView\(sellerView\)/);
 assert.match(source,/activeRole==='seller'&&s\?\.user&&currentUser\?\.id===s\.user\.id/);
 console.log('Seller stability: deduplicated reads/login, read retry, preserved workspace, auth failure, stale result and account-scoped navigation passed.');
})().catch(error=>{console.error(error);process.exitCode=1;});
