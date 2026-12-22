// Public, allowlisted customer contact data. Never query the private business_settings row.
(() => {
  'use strict';
  const endpoint='https://dzdciuqkqixwutvtfotj.supabase.co/rest/v1/rpc/get_public_business_contact';
  const key='sb_publishable_ZErMMEhxPlldeMNGbyEVFA_SdGUmQjF';
  const clean=v=>typeof v==='string'?v.trim():'';
  const number=v=>{
    const raw=clean(v);
    if(!raw||!/^[+\d\s().-]+$/.test(raw))return '';
    let n=raw.replace(/\D/g,'');
    if(n.startsWith('00'))n=n.slice(2);
    if(/^0[17]\d{8}$/.test(n))n='254'+n.slice(1);
    return /^[1-9]\d{7,14}$/.test(n)?n:'';
  };
  const email=v=>/^[A-Z0-9._+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$/i.test(clean(v))?clean(v):'';
  const social=(v,domain)=>{
    try{const u=new URL(clean(v));return u.protocol==='https:'&&!u.username&&!u.password&&(u.hostname===domain||u.hostname.endsWith('.'+domain))?u.href:'';}catch(_){return '';}
  };
  const sanitize=row=>{
    const call=number(row.customer_support_contact)||number(row.primary_phone);
    const alt=number(row.alternative_phone)||number(row.primary_phone);
    return {
      call_phone:call, alternative_phone:alt!==call?alt:'',
      whatsapp_phone:number(row.whatsapp_number),
      primary_email:email(row.primary_email), secondary_email:email(row.secondary_email),
      business_name:clean(row.business_name),
      physical_address:[row.physical_address,row.town,row.county].map(clean).filter(Boolean).join(', '),
      working_hours:clean(row.working_hours),
      ...Object.fromEntries(['facebook','tiktok','instagram'].flatMap(service=>[
        [service+'_name',clean(row[service+'_name'])||service[0].toUpperCase()+service.slice(1)],
        [service+'_url',social(row[service+'_url'],service+'.com')]
      ]))
    };
  };
  let pending;
  const read=()=>{
    if(pending)return pending;
    pending=(async()=>{
      const controller=new AbortController();
      const timer=setTimeout(()=>controller.abort(),8000);
      try{
        const res=await fetch(endpoint,{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:'{}',cache:'no-store',signal:controller.signal});
        if(!res.ok)throw Error('Contact request failed');
        const row=await res.json();
        return row&&typeof row==='object'&&!Array.isArray(row)?sanitize(row):null;
      }catch(_){return null;}
      finally{clearTimeout(timer);}
    })().finally(()=>{pending=null;});
    return pending;
  };
  const displayPhone=n=>n?(n.startsWith('254')&&n.length===12?'0'+n.slice(3):'+'+n):'';
  const render=data=>{
    document.querySelectorAll('[data-public-contact]').forEach(node=>{
      const field=node.dataset.publicContact;
      const link=node.closest('a');
      const optional=node.closest('[data-contact-optional]');
      const value=data?.[field]||'';
      let label=value,href='';
      if(field==='call_phone'||field==='alternative_phone'){
        label=displayPhone(value);href=value?'tel:+'+value:'';
      }else if(field.endsWith('_email'))href=value?'mailto:'+value:'';
      else if(node.dataset.contactSocial)href=data?.[node.dataset.contactSocial+'_url']||'';
      if(node.dataset.contactSocial&&!href)label='';
      if(optional){optional.hidden=!label;optional.style.display=label?'':'none';}
      if(link){
        if(href){link.setAttribute('href',href);link.removeAttribute('aria-disabled');}
        else{link.removeAttribute('href');link.setAttribute('aria-disabled','true');}
      }
      node.textContent=label||'Contact temporarily unavailable';
    });
  };
  const refresh=async()=>render(await read());
  const forPrint=async()=>{
    const d=await read();
    return {phone:displayPhone(d?.call_phone),whatsapp:d?.whatsapp_phone?'+'+d.whatsapp_phone:'',
      email:d?.secondary_email||d?.primary_email||'',generalEmail:d?.primary_email||'', website:'leogo.co.ke'};
  };
  window.leogoPublicContact=Object.freeze({read,refresh,forPrint});
  void refresh();
  window.addEventListener('pageshow',refresh);
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)void refresh();});
  if(document.querySelector('[data-public-contact]'))window.setInterval(()=>{if(!document.hidden)void refresh();},60000);
})();
