(() => {
'use strict';
const isAdmin=location.pathname.includes('/admin/');
const db=()=>isAdmin?window.leogoAdminDb:window.leogoPartnerClient;
const adminParent=document.querySelector('[data-settings-content="agreements"]');
const targets=isAdmin?[['admin',adminParent]]:[['seller',document.getElementById('sellerDashboard')],['service_provider',document.getElementById('providerShell')]];
for(const [panelType,parent] of targets){
if(!parent)continue;
const collapsible=!isAdmin&&panelType==='seller';
const section=document.createElement(collapsible?'details':'section');
if(collapsible){section.id='sellerAgreement';section.hidden=true;}
section.className='leogo-terms-panel';
section.style.cssText='background:#fff;border:1px solid #dbe3ef;border-radius:16px;padding:18px;margin:18px 0;box-shadow:0 6px 18px #07152f0a';
const head=document.createElement(collapsible?'summary':'h3');head.textContent=isAdmin?'Partner Terms & Agreements':panelType==='seller'?'Seller Agreement':'Service Provider Agreement';
head.style.cssText=collapsible?'color:#071b3d;font-weight:800;font-size:16px;cursor:pointer;line-height:1.45;overflow-wrap:anywhere':'color:#071b3d;margin:0 0 6px';
const desc=document.createElement('p');desc.textContent=isAdmin?'Edit the agreement below, then save and publish it to the selected partner portal. Every change creates a new version; earlier signed versions remain unchanged.':panelType==='seller'?'Review the current LEOGO Seller Agreement. You must accept each new version.':'Review the latest LEOGO Service Provider Agreement. New versions are shown here automatically.';
desc.style.cssText='font-size:13px;color:#53677c;line-height:1.5';
const editor=document.createElement('textarea');editor.rows=isAdmin?17:13;editor.readOnly=!isAdmin;
editor.style.cssText='display:block;width:100%;box-sizing:border-box;font:13px/1.65 Arial,sans-serif;padding:13px;border:1px solid #d5dfec;border-radius:10px;resize:vertical;background:#fafbfd;color:#152944';
const status=document.createElement('p');status.setAttribute('role','status');status.style.cssText='font-size:13px;color:#294767;line-height:1.5';
const button=document.createElement('button');button.type='button';button.className='primary-button';
button.textContent=isAdmin?'Save & Publish New Version':'I have read and accept these terms';
button.style.cssText='background:#ff7900;color:#fff;border:0;border-radius:10px;padding:12px 16px;font-weight:bold;min-height:44px';
const download=document.createElement('button');download.type='button';download.className='primary-button';download.textContent='Download Agreement PDF';
download.style.cssText='background:#071b3d;color:#fff;border:0;border-radius:10px;padding:12px 16px;font-weight:bold;min-height:44px;margin-left:8px';
const version=document.createElement('p');version.style.cssText='font-size:12px;font-weight:700;color:#64748b';
const type=document.createElement('select');
if(isAdmin){
 type.style.cssText='width:100%;max-width:430px;padding:12px;margin:10px 0;border-radius:10px;border:1px solid #cbd5e1';
 for(const [v,n] of [['seller','Seller'],['service_provider','Service Provider'],['transport','Transport / Courier'],['pickup_station','Pickup Station'],['accommodation','Accommodation'],['cyber','Cyber Services'],['premium','Premium Partner']])type.add(new Option(n,v));
}
section.append(head,desc);
if(isAdmin)section.append(type);
section.append(version,editor,button,download,status);
let signatureBox,signatureName,signatureFile,signaturePreview,signatureSave,signatureStatus,signatureData='',signatureVersion=null,signatureRead=0;
if(isAdmin){
 signatureBox=document.createElement('section');signatureBox.hidden=true;
 signatureBox.style.cssText='margin-top:16px;border:1px solid #dbe3ef;border-radius:12px;padding:14px';
 const heading=document.createElement('h4');heading.textContent='LEOGO authorized countersignature';heading.style.margin='0';
 const instruction=document.createElement('p');instruction.textContent='Upload a cropped PNG or JPEG signature that you are authorized to use. Signing applies only to the published seller agreement version; a new version requires a new signature.';instruction.style.margin='0';
 const nameLabel=document.createElement('label');nameLabel.textContent='Authorized signer full name';
 signatureName=document.createElement('input');signatureName.type='text';signatureName.maxLength=100;signatureName.autocomplete='off';nameLabel.style.cssText='display:grid;gap:5px;margin:9px 0';nameLabel.append(signatureName);
 const fileLabel=document.createElement('label');fileLabel.textContent='Signature image (PNG/JPEG)';
 signatureFile=document.createElement('input');signatureFile.type='file';signatureFile.accept='image/png,image/jpeg';fileLabel.style.cssText='display:grid;gap:5px;margin:9px 0';fileLabel.append(signatureFile);
 signaturePreview=document.createElement('img');signaturePreview.alt='Signature preview';signaturePreview.hidden=true;signaturePreview.style.cssText='max-width:100%;max-height:100px;object-fit:contain;object-position:left;background:#fff;border:1px solid #dbe3ef;border-radius:6px';
 signatureSave=document.createElement('button');signatureSave.type='button';signatureSave.textContent='Sign published agreement';signatureSave.className='primary-button';signatureSave.style.cssText=button.style.cssText;signatureSave.disabled=true;
 signatureStatus=document.createElement('p');signatureStatus.setAttribute('role','status');signatureStatus.style.cssText='font-size:13px;margin:0;color:#294767';
 signatureBox.append(heading,instruction,nameLabel,fileLabel,signaturePreview,signatureSave,signatureStatus);section.append(signatureBox);
 signatureFile.addEventListener('change',async()=>{
  const token=++signatureRead;signatureData='';signaturePreview.hidden=true;signatureSave.disabled=true;
  const file=signatureFile.files?.[0];if(!file)return;
  if(!['image/png','image/jpeg'].includes(file.type)||file.size>5*1024*1024){signatureStatus.textContent='Choose a PNG or JPEG under 5 MB.';return;}
  let url;
  try{
   url=URL.createObjectURL(file);const image=new Image();image.src=url;
   await new Promise((resolve,reject)=>{image.onload=resolve;image.onerror=reject;if(image.complete&&image.naturalWidth)resolve();});
   const scale=Math.min(1,600/image.naturalWidth,240/image.naturalHeight);
   const canvas=document.createElement('canvas');canvas.width=Math.max(1,Math.round(image.naturalWidth*scale));canvas.height=Math.max(1,Math.round(image.naturalHeight*scale));
   const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(image,0,0,canvas.width,canvas.height);
   const data=canvas.toDataURL('image/png');if(token!==signatureRead)return;
   if(data.length>266690)throw new Error('Signature image is too detailed. Crop it more closely and try again.');
   signatureData=data.split(',')[1];signaturePreview.src=data;signaturePreview.hidden=false;signatureSave.disabled=false;
   signatureStatus.textContent='Preview the signature before signing.';
  }catch(error){if(token===signatureRead)signatureStatus.textContent=error.message||'Could not load the signature image.';}
  finally{if(url)URL.revokeObjectURL(url);}
 });
 signatureSave.addEventListener('click',async()=>{
  if(saving||!current||type.value!=='seller'||signatureVersion!==current.version||!signatureData)return;
  const signer=signatureName.value.trim();if(signer.length<2){signatureStatus.textContent='Enter the authorized signer name.';return;}
  if(editor.value!==current.terms_text){signatureStatus.textContent='Publish or discard unsaved agreement edits before signing.';return;}
  const selectedVersion=current.version;
  if(!confirm('Countersign Seller Agreement version '+selectedVersion+' as '+signer+'? Confirm that you are authorized to use this signature. This signature is permanently tied to this published version.'))return;
  saving=true;signatureSave.disabled=true;signatureStatus.textContent='Saving signature…';
  try{
   const result=await db().rpc('leogo_admin_sign_seller_agreement',{p_version:selectedVersion,p_signer_name:signer,p_signature_base64:signatureData});
   if(result.error)throw result.error;
   clearSignatureInput();saving=false;await load();
  }catch(error){saving=false;signatureStatus.textContent='Unable to sign: '+(error.message||String(error));signatureSave.disabled=false;}
 });
}
function clearSignatureInput(){
 if(!signatureBox)return;
 ++signatureRead;signatureData='';signatureName.value='';signatureFile.value='';signaturePreview.hidden=true;signaturePreview.removeAttribute('src');signatureSave.disabled=true;
}
async function refreshAdminSignature(token,partnerType){
 if(!signatureBox)return;
 signatureBox.hidden=partnerType!=='seller'||!current;
 if(signatureBox.hidden){clearSignatureInput();return;}
 const selectedVersion=current.version;
 if(signatureVersion!==selectedVersion)clearSignatureInput();
 signatureVersion=selectedVersion;signatureSave.disabled=true;signatureName.disabled=true;signatureFile.disabled=true;
 signatureStatus.textContent='Checking signature status…';
 const result=await db().rpc('leogo_get_seller_agreement_signature',{p_version:selectedVersion,p_admin_copy:true});
 if(token!==loadToken||type.value!=='seller'||current?.version!==selectedVersion)return;
 if(result.error){signatureStatus.textContent=result.error.message;return;}
 const state=result.data||{};
 if(state.signed){clearSignatureInput();signatureStatus.textContent='Countersigned by '+state.signer_name+' on '+new Date(state.signed_at).toLocaleString('en-KE')+'. This version is locked.';return;}
 signatureName.disabled=!state.can_sign;signatureFile.disabled=!state.can_sign;signatureSave.disabled=!state.can_sign||!signatureData;
 signatureStatus.textContent=state.can_sign?'This published version is unsigned.':'Only a Super Admin can countersign this version.';
}
if(collapsible){button.style.margin='0 8px 8px 0';download.style.margin='0 0 8px';}
if(isAdmin)parent.prepend(section);else (collapsible?parent.querySelector('.seller-portal-main')||parent:parent).append(section);
let current=null,loadToken=0,saving=false,loadedUser=null;
function resetSellerAgreement(){
 if(!collapsible)return;
 current=null;loadedUser=null;section.hidden=true;section.open=false;editor.value='';download.disabled=true;button.disabled=true;head.textContent='Seller Agreement';
}
function updateSellerDisclosure(previous){
 if(!collapsible)return;
 section.hidden=!current;
 head.textContent=current?'Seller Agreement · v'+current.version+' · '+(current.accepted?'Accepted ✓':'Review & accept required'):'Seller Agreement';
 if(!current){section.open=false;return;}
 if(!previous||previous.version!==current.version||!!previous.accepted!==!!current.accepted){
  section.open=!current.accepted;
 }
}
async function load(){
 if(saving)return;
 const token=++loadToken;
 const client=db();if(!client){status.textContent='Sign in to view partner terms.';return;}
 const {data:{session},error:sessionError}=await client.auth.getSession();
 if(token!==loadToken)return;
 if(sessionError||!session){resetSellerAgreement();current=null;editor.value='';download.disabled=true;status.textContent='Sign in to view these terms.';return;}
 if(collapsible&&loadedUser!==session.user.id){resetSellerAgreement();loadedUser=session.user.id;}
 const partnerType=isAdmin?type.value:panelType;
 const {data,error}=await client.rpc('leogo_get_partner_terms',{p_partner_type:partnerType});
 if(token!==loadToken)return;
 if(error){status.textContent=error.message;return;}
 const previous=current;
 const previousVersion=current?.version;
 current=data||null;
 editor.value=current?.terms_text||'No terms have been published for this partner category.';
 editor.readOnly=!isAdmin;
 version.textContent=current?'Version '+current.version+' · Effective '+new Date(current.effective_at).toLocaleDateString('en-KE'):'No published version';
 download.disabled=!current;
 if(isAdmin){button.disabled=false;status.textContent='Edits publish a new version. PDF downloads use the latest published version, not unsaved edits.';await refreshAdminSignature(token,partnerType);}
 else if(panelType==='seller'){updateSellerDisclosure(previous);button.disabled=!current||!!current.accepted;button.textContent=current?.accepted?'Accepted ✓':'I have read and accept these terms';status.textContent=previousVersion&&previousVersion!==current?.version?'LEOGO has published a new agreement. Please review and accept version '+current.version+'.':current?.accepted?'This version has been accepted on your account.':'Please review this agreement before accepting.';}
 else {button.hidden=true;status.textContent=previousVersion&&previousVersion!==current?.version?'LEOGO has published Service Provider Agreement version '+current.version+'. Please review the changes.':current?'Read and download the current Service Provider agreement. Electronic acceptance will be enabled after its registration checks are verified.':'No Service Provider agreement has been published yet.';}
}
if(isAdmin)type.addEventListener('change',()=>{current=null;download.disabled=true;button.disabled=true;clearSignatureInput();signatureBox.hidden=true;load();});
button.addEventListener('click',async()=>{
 const client=db();if(!client||!current&&!isAdmin)return;
 if(isAdmin&&!confirm('Publish a new '+type.options[type.selectedIndex].text+' terms version? Existing acceptances will remain tied to their original version.'))return;
 button.disabled=true;saving=true;status.textContent=isAdmin?'Publishing new version…':'Saving acceptance…';
 try{
 const result=isAdmin?await client.rpc('leogo_admin_publish_partner_terms',{p_partner_type:type.value,p_terms:editor.value}):await client.rpc('leogo_accept_partner_terms',{p_partner_type:panelType,p_version:current.version});
 if(result.error)throw result.error;
 status.textContent=isAdmin?'New terms version published.':'Terms accepted.';
 if(collapsible&&current){const previous=current;current={...current,accepted:true};updateSellerDisclosure(previous);button.textContent='Accepted ✓';}
  saving=false;
  await load();
 }catch(error){saving=false;status.textContent='Unable to save: '+(error.message||String(error));button.disabled=false;}
});
download.addEventListener('click',async()=>{
 if(!current)return;
 const published={...current};
 const publishedType=isAdmin?type.value:panelType;
 const label=isAdmin?type.options[type.selectedIndex].text:panelType==='seller'?'Seller':'Service Provider';
 const jsPDF=window.jspdf?.jsPDF;
 if(!jsPDF){status.textContent='PDF generator is unavailable. Please reconnect and try again.';return;}
 download.disabled=true;
 try{
  let certification=null;
  if(publishedType==='seller'){
   const result=await db().rpc('leogo_get_seller_agreement_signature',{p_version:published.version,p_admin_copy:isAdmin});
   if(result.error)throw result.error;
   certification=result.data||null;
  }
  const pdf=new jsPDF({unit:'mm',format:'a4'});
  let y=19;
  const logo=new Image();logo.src='../assets/images/leogo-official-logo.jpg';
  try{await new Promise((resolve,reject)=>{logo.onload=resolve;logo.onerror=reject;if(logo.complete&&logo.naturalWidth)resolve();});
   const canvas=document.createElement('canvas');canvas.width=logo.naturalWidth;canvas.height=logo.naturalHeight;canvas.getContext('2d').drawImage(logo,0,0);pdf.addImage(canvas.toDataURL('image/jpeg',.88),'JPEG',82,11,46,46);y=62;
  }catch(_){/* The agreement remains downloadable if its decorative logo fails. */}
  pdf.setTextColor(7,27,61);pdf.setFont('helvetica','bold');pdf.setFontSize(14);
  pdf.text('LEOGO DIGITAL MARKET',105,y,{align:'center'});y+=8;
  pdf.setFontSize(11);pdf.text(label+' Partner Agreement',105,y,{align:'center'});y+=7;
  pdf.setFontSize(9);pdf.setFont('helvetica','normal');pdf.text('Version '+published.version+'  |  Effective '+new Date(published.effective_at).toLocaleDateString('en-KE'),105,y,{align:'center'});y+=10;
  pdf.setDrawColor(255,121,0);pdf.setLineWidth(.8);pdf.line(15,y,195,y);y+=8;
  pdf.setFontSize(9.5);pdf.setTextColor(24,39,62);
  const paragraphs=String(published.terms_text||'').split(/\n/);
  for(const paragraph of paragraphs){
   const lines=pdf.splitTextToSize(paragraph||' ',178);
   for(const line of lines){if(y>279){pdf.addPage();y=18;}pdf.text(line,16,y);y+=5.2;}
   y+=paragraph?2:1;
  }
  if(publishedType==='seller'){
   // Keep the countersignature and evidence on one page, separate from the optional wet-signature block.
   if(y+77>279){pdf.addPage();y=18;}
   y+=6;pdf.setFont('helvetica','bold');pdf.setFontSize(11);pdf.setTextColor(7,27,61);
   pdf.text('LEOGO AUTHORIZED COUNTERSIGNATURE',16,y);y+=8;
   pdf.setFont('helvetica','normal');pdf.setFontSize(9);
   if(certification?.signed&&certification.signature_base64){
    const png='data:image/png;base64,'+certification.signature_base64;
    const dimensions=pdf.getImageProperties(png);const scale=Math.min(76/dimensions.width,23/dimensions.height);
    pdf.addImage(png,'PNG',16,y,dimensions.width*scale,dimensions.height*scale);y+=dimensions.height*scale+5;
    const signerLines=pdf.splitTextToSize('Authorized signer: '+certification.signer_name,178);
    pdf.text(signerLines,16,y);y+=signerLines.length*4.5+2;
    pdf.text('Signed: '+new Date(certification.signed_at).toLocaleString('en-KE',{timeZone:'Africa/Nairobi'})+' EAT',16,y);y+=6;
   }else{pdf.text('LEOGO countersignature not available for this copy.',16,y);y+=6;}
   if(certification?.accepted_at){
    const acceptedLines=pdf.splitTextToSize('Seller: '+(certification.seller_name||'Registered seller'),178);
    pdf.text(acceptedLines,16,y);y+=acceptedLines.length*4.5+2;
    pdf.text('Seller accepted electronically: '+new Date(certification.accepted_at).toLocaleString('en-KE',{timeZone:'Africa/Nairobi'})+' EAT',16,y);y+=6;
   }else{pdf.text('Seller electronic acceptance not recorded on this copy.',16,y);y+=6;}
   pdf.setFontSize(8);pdf.text('Visual signature and account acceptance record; not a certificate-based digital signature.',16,y);y+=6;
  }
  // Keep the entire wet-signature block together on the same printable page.
  if(y+64>283){pdf.addPage();y=18;}
  y+=5;
  pdf.setDrawColor(255,121,0);pdf.setLineWidth(.6);pdf.line(16,y,194,y);y+=8;
  pdf.setFont('helvetica','bold');pdf.setFontSize(11);pdf.setTextColor(7,27,61);
  pdf.text('PHYSICAL SIGNING & OFFICIAL STAMP',16,y);y+=12;
  pdf.setFont('helvetica','normal');pdf.setFontSize(9);pdf.setTextColor(24,39,62);pdf.setDrawColor(95,109,127);pdf.setLineWidth(.3);
  pdf.text('Partner Name:',16,y);pdf.line(51,y+1,125,y+1);y+=13;
  pdf.text('Signature:',16,y);pdf.line(51,y+1,125,y+1);y+=13;
  pdf.text('Date of Signing:',16,y);pdf.line(51,y+1,125,y+1);
  pdf.rect(137,y-30,56,36);
  pdf.setFontSize(8);pdf.setTextColor(105,117,134);pdf.text('PARTNER OFFICIAL STAMP',165,y-24,{align:'center'});
  pdf.save('LEOGO-'+publishedType+'-agreement-v'+published.version+(certification?.signed?'-countersigned':'')+'.pdf');
  status.textContent='Published agreement PDF downloaded.';
 }catch(error){status.textContent='PDF download failed: '+(error.message||String(error));}
 finally{download.disabled=false;}
});
const client=db();
client?.auth?.onAuthStateChange?.((event)=>{if(event==='SIGNED_IN')setTimeout(load,300);if(event==='SIGNED_OUT'){++loadToken;resetSellerAgreement();if(isAdmin){current=null;clearSignatureInput();signatureBox.hidden=true;}}});
if(!isAdmin){
 document.addEventListener('visibilitychange',()=>{if(!document.hidden)load();});
 window.addEventListener('focus',()=>{if(!document.hidden)load();});
 setInterval(()=>{if(!document.hidden)load();},60000);
}
load();
}
})();
