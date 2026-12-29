const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const html=fs.readFileSync('partner/index.html','utf8');
const js=fs.readFileSync('partner/partner.js','utf8');
const dashboard=html.slice(html.indexOf('<section id="sellerDashboard"'),html.indexOf('</main>'));
const stack=[], parents=new Map();
for(const match of dashboard.matchAll(/<section\b[^>]*>|<\/section\s*>/gi)){
  const tag=match[0];
  if(tag.startsWith('</')){stack.pop();continue;}
  const id=tag.match(/\bid="([^"]+)"/)?.[1];
  const view=tag.match(/data-seller-content="([^"]+)"/)?.[1];
  if(view)parents.set(view,[...stack]);
  stack.push(id||view||null);
}
for(const view of ['profile','notifications','subscription','data']){
  assert.deepEqual(parents.get(view),['sellerDashboard'],view+' must be visible even before approval and not nested in another view');
}
for(const view of ['overview','products','orders','aftersales','reviews','flashsale','marketday','earnings','settlements']){
  assert.deepEqual(parents.get(view),['sellerDashboard','sellerApprovedArea'],view+' must remain approval-gated');
}
assert.match(dashboard,/<button id="sellerCorrectRegistration"[^>]*hidden/);
const contacts=html.match(/<details id="partnerDepartmentContacts"[^>]*>([\s\S]*?)<\/details>/);
assert.ok(contacts,'contacts must use a disclosure');
assert.doesNotMatch(contacts[0].split('>')[0],/\bopen\b/);
assert.match(contacts[1],/<summary[^>]*>Contact LEOGO departments<\/summary>/);
assert.equal((contacts[1].match(/href="mailto:/g)||[]).length,9);
const views=[...parents.keys()].map(view=>({dataset:{sellerContent:view},classList:{toggle(_,active){this.active=active;}}}));
const buttons=views.map(v=>({dataset:{sellerView:v.dataset.sellerContent},classList:{toggle(){}}}));
const pending={},reg={},description={},context={
  seller:{application_status:'changes_requested'},sellerPendingArea:pending,sellerReg:reg,sellerDashboard:{},
  $$:s=>s==='[data-seller-content]'?views:buttons,$:()=>description,
  sellerWriteActive:()=>false,readSellerEditor:()=>null,clearSellerEditor(){},rememberSellerEditor(){},rememberSellerNavigation(){},sellerViewDescription:v=>v,mountPartnerSubscription:()=>Promise.resolve(),
  loadSellerReviews:()=>Promise.resolve(),loadSellerEarnings:()=>Promise.resolve(),
  closeSellerSidebar(){},window:{scrollTo(){}},console
};
const nav=js.slice(js.indexOf('function openSellerView('),js.indexOf("$$('[data-seller-view]').forEach(button=>button.addEventListener"));
vm.createContext(context);vm.runInContext(nav,context);
function open(view,expected,hidden){context.openSellerView(view);assert.equal(pending.hidden,hidden);assert.equal(views.find(v=>v.classList.active)?.dataset.sellerContent,expected);}
open('overview','overview',false);
for(const view of ['profile','notifications','subscription','data'])open(view,view,true);
open('products','overview',false);
open('marketday','overview',false);
context.seller.application_status='approved';
open('marketday','marketday',true);
open('products','products',true);
open('data','data',true);
const correction=js.slice(js.indexOf('function openSellerCorrection('),js.indexOf("$('#sellerCorrectRegistration').addEventListener"));
reg.scrollIntoView=()=>{};
vm.runInContext(correction,context);
context.seller.application_status='changes_requested';context.openSellerCorrection();
assert.equal(reg.hidden,false);assert.equal(views.find(v=>v.classList.active).dataset.sellerContent,'profile');
context.openSellerView('notifications');assert.equal(reg.hidden,true);
context.seller.application_status='submitted';context.openSellerCorrection();assert.equal(reg.hidden,true);
console.log('Seller navigation, approval gating and collapsed contacts regression checks passed');
