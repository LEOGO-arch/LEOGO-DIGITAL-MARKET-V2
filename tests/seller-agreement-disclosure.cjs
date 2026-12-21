const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync('js/partner-terms-agreements.js','utf8');
function element(tag){
  return {tag,children:[],style:{},hidden:false,open:false,disabled:false,handlers:{},
    append(...nodes){this.children.push(...nodes);},
    querySelector(){return null;},
    setAttribute(){},
    addEventListener(event,fn){this.handlers[event]=fn;}};
}
(async()=>{
  const parent=element('section'),main=element('div');
  parent.querySelector=()=>main;
  let data={version:2,accepted:true,terms_text:'Agreement',effective_at:'2026-10-27'};
  let session={user:{id:'test-user'}},poll,auth;
  const client={auth:{getSession:async()=>({data:{session}}),onAuthStateChange(fn){auth=fn;}},
    rpc:async(name,args)=>{
      if(name==='leogo_get_partner_terms')return {data:{...data}};
      assert.equal(name,'leogo_accept_partner_terms');assert.equal(args.p_version,data.version);
      data={...data,accepted:true};return {data:{ok:true,version:data.version}};
    }};
  const document={querySelector:()=>null,getElementById:id=>id==='sellerDashboard'?parent:null,createElement:element,addEventListener(){},hidden:false};
  vm.runInNewContext(source,{location:{pathname:'/partner/'},window:{leogoPartnerClient:client,addEventListener(){}},document,setInterval:fn=>poll=fn,setTimeout:fn=>fn(),console});
  const settle=()=>new Promise(resolve=>setImmediate(resolve));
  await settle();
  const section=main.children[0],head=section.children[0],button=section.children.find(n=>n.textContent==='Accepted ✓'),download=section.children.find(n=>n.textContent==='Download Agreement PDF');
  assert.equal(section.tag,'details');assert.equal(section.hidden,false);assert.equal(section.open,false);
  assert.match(head.textContent,/v2.*Accepted/);assert.equal(download.disabled,false);
  section.open=true;poll();await settle();assert.equal(section.open,true,'poll must not close manually opened agreement');
  data={...data,version:3,accepted:false};section.open=false;poll();await settle();assert.equal(section.open,true);assert.match(head.textContent,/v3.*Review/);
  assert.equal(button.disabled,false);await button.handlers.click();assert.equal(section.open,false);assert.match(head.textContent,/v3.*Accepted/);
  session=null;auth('SIGNED_OUT');assert.equal(section.hidden,true);
  console.log('Seller agreement collapse, manual reopening, new version and acceptance checks passed');
})().catch(error=>{console.error(error);process.exitCode=1;});
