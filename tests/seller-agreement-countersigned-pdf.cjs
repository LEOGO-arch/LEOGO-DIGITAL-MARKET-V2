const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('js/partner-terms-agreements.js','utf8');
function el(tag){return {tag,children:[],style:{},handlers:{},append(...items){this.children.push(...items);},querySelector(){return null;},setAttribute(){},addEventListener(n,fn){this.handlers[n]=fn;},getContext(){return {drawImage(){}};},toDataURL(){return 'data:image/jpeg;base64,logo';}}}
(async()=>{
 const parent=el('section'),main=el('div');parent.querySelector=()=>main;
 let signature={version:2,signed:true,signature_base64:'signature',signer_name:'Authorized Test Signer',signed_at:'2026-12-21T12:00:00Z',accepted_at:'2026-12-21T13:00:00Z',seller_name:'Test Seller'},pdfs=[];
 const client={auth:{getSession:async()=>({data:{session:{user:{id:'seller'}}}}),onAuthStateChange(){}},rpc:async(name,args)=>{
 if(name==='leogo_get_partner_terms')return {data:{version:2,accepted:true,terms_text:'Test terms',formatting:{default:{font:'times',size:14,color:'#123456',bold:true,italic:true,underline:true},lines:{}},effective_at:'2026-10-27'}};
 assert.equal(name,'leogo_get_seller_agreement_signature');assert.equal(args.p_version,2);assert.equal(args.p_admin_copy,false);return {data:signature};
 }};
 class PDF{constructor(){this.texts=[];this.images=[];this.formats=[];pdfs.push(this);}setTextColor(...v){this.formats.push(['color',...v]);}setFont(...v){this.formats.push(['font',...v]);}setFontSize(...v){this.formats.push(['size',...v]);}getTextWidth(){return 10;}setDrawColor(){}setLineWidth(){}line(){}rect(){}addPage(){}text(s){this.texts.push(String(s));}splitTextToSize(s){return [s];}getImageProperties(){return {width:600,height:200};}addImage(...args){this.images.push(args);}save(filename){this.filename=filename;}}
 class Image{constructor(){this.complete=true;this.naturalWidth=10;this.naturalHeight=10;}}
 const document={querySelector:()=>null,getElementById:id=>id==='sellerDashboard'?parent:null,createElement:el,addEventListener(){},hidden:false};
 vm.runInNewContext(source,{document,location:{pathname:'/partner/'},window:{leogoPartnerClient:client,jspdf:{jsPDF:PDF},addEventListener(){}},Image,setTimeout(){},setInterval(){},console});
 await new Promise(resolve=>setImmediate(resolve));
 const download=main.children[0].children.find(n=>n.textContent==='Download Agreement PDF');
 await download.handlers.click();
 assert.equal(pdfs[0].filename,'LEOGO-seller-agreement-v2-countersigned.pdf');
 assert.ok(pdfs[0].images.some(i=>i[0]==='data:image/png;base64,signature'&&i[1]==='PNG'));
 assert.ok(pdfs[0].texts.some(t=>t.includes('Authorized Test Signer')));
 assert.ok(pdfs[0].texts.some(t=>t.includes('Seller accepted electronically')));
 assert.ok(pdfs[0].formats.some(f=>f.join(',')==='font,times,bolditalic'));assert.ok(pdfs[0].formats.some(f=>f.join(',')==='color,#123456'));assert.ok(pdfs[0].formats.some(f=>f.join(',')==='size,14'));
 signature={version:2,signed:false,accepted_at:null};
 await download.handlers.click();
 assert.equal(pdfs[1].filename,'LEOGO-seller-agreement-v2.pdf');
 assert.ok(!pdfs[1].images.some(i=>i[1]==='PNG'));
 assert.ok(pdfs[1].texts.some(t=>t.includes('countersignature not available')));
 console.log('Signed PDF, acceptance evidence, and unsigned fallback checks passed');
})().catch(error=>{console.error(error);process.exitCode=1;});
