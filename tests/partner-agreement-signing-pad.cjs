const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('js/partner-terms-agreements.js','utf8');
function element(tag){const e={tag,children:[],style:{},handlers:{},value:'',options:[],selectedIndex:0,append(...n){this.children.push(...n);},prepend(n){this.children.unshift(n);},setAttribute(){},removeAttribute(){},add(n){this.options.push(n);if(this.options.length===1)this.value=n.value;},addEventListener(n,f){this.handlers[n]=f;},getBoundingClientRect(){return {left:0,top:0,width:600,height:240};},getContext(){return {clearRect(){},beginPath(){},moveTo(){},lineTo(){},stroke(){},arc(){},fill(){},drawImage(){}};},toDataURL(){return 'data:image/png;base64,drawn';}};return e;}
function flatten(n){return [n,...n.children.flatMap(flatten)];}
(async()=>{
 const parent=element('section'),calls=[];let signature=null;
 const session={user:{id:'admin'}};
 const client={auth:{getSession:async()=>({data:{session}}),onAuthStateChange(){}},rpc:async(name,args)=>{
  calls.push([name,args]);if(name==='leogo_get_partner_terms')return {data:{version:2,terms_text:'Seller agreement test',effective_at:'2026-10-27'}};
  if(name==='leogo_get_seller_agreement_signature')return {data:signature||{can_sign:true,signed:false}};
  if(name==='leogo_admin_sign_seller_agreement'){signature={signed:true,signer_name:args.p_signer_name,signed_at:'2026-12-21'};return {data:{ok:true}};}throw Error(name);
 }};
 const document={querySelector:()=>parent,getElementById:()=>null,createElement:element,createTextNode:t=>({tag:'#text',textContent:t,children:[]})};
 function Option(text,value){this.text=text;this.value=value;}
 vm.runInNewContext(source,{document,location:{pathname:'/admin/'},window:{leogoAdminDb:client},Option,confirm:()=>true,setTimeout(){},setInterval(){},console});
 await new Promise(r=>setImmediate(r));
 const all=flatten(parent),pad=all.find(e=>e.tag==='canvas'),save=all.find(e=>e.textContent==='Sign published agreement'),clear=all.find(e=>e.textContent==='Clear drawing'),name=all.find(e=>e.tag==='input'&&e.type==='text'),preview=all.find(e=>e.tag==='img');
 assert.equal(save.disabled,true);
 const event=(x,y)=>({clientX:x,clientY:y,pointerId:1,button:0,preventDefault(){}});
 pad.handlers.pointerdown(event(20,20));pad.handlers.pointermove(event(100,60));pad.handlers.pointerup(event(100,60));assert.equal(save.disabled,false);assert.equal(preview.src,'data:image/png;base64,drawn');
 clear.handlers.click();assert.equal(save.disabled,true);assert.equal(preview.hidden,true);
 pad.handlers.pointerdown(event(20,20));pad.handlers.pointermove(event(100,60));pad.handlers.pointerup(event(100,60));
 name.value='Authorized signer';await save.handlers.click();assert.ok(calls.some(([op,args])=>op==='leogo_admin_sign_seller_agreement'&&args.p_signature_base64==='drawn'&&args.p_version===2));
 assert.equal(save.disabled,true);assert.equal(clear.disabled,true);
 console.log('Signature pad drawing, clearing, explicit submission and locked state passed');
})().catch(e=>{console.error(e);process.exitCode=1;});
