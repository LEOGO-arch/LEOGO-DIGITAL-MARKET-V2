const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('partner/partner.js','utf8');
const part=(a,b)=>source.slice(source.indexOf(a),source.indexOf(b,source.indexOf(a)));
(async()=>{
 const storage=new Map();
 const c=vm.createContext({currentUser:{id:'a'},activeRole:'seller',
  sessionStorage:{getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)}});
 vm.runInContext(part('let sellerLoadFlight=null;', 'let sellerBootGeneration='),c);
 c.rememberSellerNavigation('products');assert.equal(c.readSellerNavigation(),'products');
 c.currentUser={id:'b'};assert.equal(c.readSellerNavigation(),'');c.rememberSellerNavigation('orders');
 c.currentUser={id:'a'};assert.equal(c.readSellerNavigation(),'products');
 c.clearSellerNavigation();assert.equal(c.readSellerNavigation(),'');
 c.currentUser={id:'b'};assert.equal(c.readSellerNavigation(),'orders');
 c.activeRole='service_provider';c.rememberSellerNavigation('profile');assert.equal(c.readSellerNavigation(),'orders');
 let boots=0,resolve;const wait=new Promise(r=>resolve=r);
 c.applyPartnerSession=async()=>{boots++;await wait;};
 vm.runInContext(part('let partnerSessionGeneration=', 'async function applyPartnerSession('),c);
 const first=c.handleSession({user:{id:'a'}}),duplicate=c.handleSession({user:{id:'a'}});
 assert.equal(first,duplicate);assert.equal(boots,1);resolve();await first;
 assert.match(source,/if\(currentUser&&readSellerNavigation\(\)\)activeRole='seller'/);
 assert.match(source,/renderSeller\(readSellerNavigation\(\)\|\|previousView\|\|'overview'\)/);
 assert.match(source,/rememberSellerNavigation\(resolved\)/);
 assert.match(source,/function showRolePicker\(\)\{\s*if\(sellerWriteActive\(\)\)return;\s*clearSellerNavigation\(\)/);
 console.log('Seller refresh navigation: account isolation, role exit, concurrent auth events and restored section passed.');
})().catch(e=>{console.error(e);process.exitCode=1;});
