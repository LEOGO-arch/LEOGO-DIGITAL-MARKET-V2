// LEOGO DIGITAL MARKET — public Health & Medicine marketplace V1
(() => {
  'use strict';
  const $=(selector,root=document)=>root?.querySelector(selector)||null;
  const $$=(selector,root=document)=>root?Array.from(root.querySelectorAll(selector)):[];
  const client=window.leogoAuth?.client;
  const section=$('#health-medicine');
  if(!client||!section){
    const message='Health & Medicine is unable to connect. Refresh the page and try again.';
    const status=document.getElementById('healthMarketStatus');
    if(status)status.textContent=message;
    const partners=document.getElementById('healthPartnerGrid');
    const products=document.getElementById('healthProductGrid');
    if(partners)partners.textContent=message;
    if(products)products.textContent=message;
    return;
  }

  let providers=[];
  let products=[];
  let sharedProviderId='';
  let sharedProviderName='';
  let healthLoadGeneration=0;

  const esc=(value='')=>String(value??'').replace(/[&<>'"]/g,(ch)=>({
    '&':'&amp;','<':'&lt;','>':'&gt;',"'":'&#39;','"':'&quot;'
  })[ch]);
  const typeLabel=(value)=>({
    pharmacy:'Pharmacy / Pharmaceuticals',
    optics:'Optics / Optical',
    medical_supplies:'Medical Equipment & Supplies',
    orthopaedic_rehab:'Orthopaedic & Rehabilitation',
    laboratory_diagnostics:'Laboratory / Diagnostics',
    health_specialist:'Health Specialist / Doctor',
    other_health:'Other Health & Medicine'
  }[value]||String(value||'').replaceAll('_',' '));
  const productKindLabel=(value)=>({
    pharmaceutical:'Pharmaceutical',
    optical:'Optical',
    medical_supply:'Medical Supply',
    orthopaedic_rehab:'Orthopaedic / Rehabilitation',
    diagnostic_lab:'Laboratory / Diagnostic',
    other_health:'Other Health Item'
  }[value]||String(value||'').replaceAll('_',' '));
  const classificationLabel=(value)=>({
    otc:'OTC — No prescription required',
    prescription_required:'Prescription Required',
    non_medicine:'Non-medicine'
  }[value]||String(value||'').replaceAll('_',' '));
  const money=(value)=>'KSh '+Number(value||0).toLocaleString('en-KE');
  const imageUrl=(path)=>path?client.storage.from('health-medicine-public-media').getPublicUrl(path).data?.publicUrl||'':'';

  const publishMarketplaceProducts=()=>{
    window.leogoHealthMarketplace=window.leogoHealthMarketplace||{};
    window.leogoHealthMarketplace.getProducts=()=>products.slice();
    window.leogoHealthMarketplace.imageUrl=imageUrl;
    document.dispatchEvent(new CustomEvent('leogo:health-marketplace-updated',{
      detail:{products:products.slice()}
    }));
  };

  const filtered=()=>{
    const type=$('#healthMarketTypeFilter')?.value||'';
    const query=$('#healthMarketSearch')?.value.trim().toLowerCase()||'';
    const baseProviders=sharedProviderId?providers.filter((row)=>String(row.provider_id)===sharedProviderId):providers;
    const baseProducts=sharedProviderId?products.filter((row)=>String(row.provider_id)===sharedProviderId):products;
    const providerIds=new Set(baseProviders.filter((row)=>{
      if(type&&row.business_type!==type)return false;
      if(!query)return true;
      return [row.business_name,row.business_type,row.other_business_type,row.county,row.sub_county,row.town,row.location_details,row.business_description]
        .filter(Boolean).join(' ').toLowerCase().includes(query);
    }).map((row)=>String(row.provider_id)));

    const filteredProducts=baseProducts.filter((row)=>{
      if(type&&row.business_type!==type)return false;
      if(!query)return true;
      return [row.product_name,row.brand,row.description,row.product_kind,row.medicine_classification,row.provider_name,row.county,row.sub_county,row.town,row.location_details]
        .filter(Boolean).join(' ').toLowerCase().includes(query);
    });
    filteredProducts.forEach((row)=>providerIds.add(String(row.provider_id)));
    return {
      providers:providers.filter((row)=>providerIds.has(String(row.provider_id))),
      products:filteredProducts
    };
  };

  const render=()=>{
    const rows=filtered();
    const status=$('#healthMarketStatus');
    if(status)status.textContent=sharedProviderId
      ? 'Shared Health Partner: '+sharedProviderName+' · '+rows.products.length+' approved product'+(rows.products.length===1?'':'s')
      : rows.providers.length+' approved Health partner'+(rows.providers.length===1?'':'s')+' · '+rows.products.length+' approved product'+(rows.products.length===1?'':'s');

    const partnerGrid=$('#healthPartnerGrid');
    if(partnerGrid){
      const sharedBanner=sharedProviderId
        ? '<div class="partner-share-filter-banner"><div><strong>'+esc(sharedProviderName)+'</strong><small>Shared LEOGO Health Partner</small></div><button type="button" data-clear-health-partner-share>View all Health partners</button></div>'
        : '';
      partnerGrid.innerHTML=sharedBanner+(rows.providers.length?rows.providers.map((row)=>{
        const image=imageUrl(row.profile_picture_path);
        return '<article class="health-partner-card" data-health-provider-id="'+esc(row.provider_id)+'">'+
          '<div class="health-partner-photo">'+(image?'<img src="'+esc(image)+'" alt="'+esc(row.business_name)+'">':'⚕️')+'</div>'+
          '<div class="health-partner-copy"><span>'+esc(typeLabel(row.business_type))+'</span><strong>'+esc(row.business_name)+'</strong>'+
          '<small>📍 '+esc([row.location_details,row.town,row.sub_county,row.county].filter(Boolean).join(' · '))+'</small>'+
          '<em>'+(row.business_type==='health_specialist'
            ? Number(row.approved_service_count||0)+' approved professional service'+(Number(row.approved_service_count||0)===1?'':'s')
            : Number(row.approved_product_count||0)+' approved Health product'+(Number(row.approved_product_count||0)===1?'':'s'))+'</em>'+
          '<button type="button" class="leogo-partner-share-button" data-share-partner data-partner-type="health_medicine" data-partner-id="'+esc(row.provider_id)+'" data-partner-name="'+esc(row.business_name)+'">↗ Share Partner</button></div>'+
        '</article>';
      }).join(''):'<div class="health-market-empty">No approved Health & Medicine partners match this filter yet.</div>');
    }

    const productGrid=$('#healthProductGrid');
    if(productGrid){
      productGrid.innerHTML=rows.products.length?rows.products.map((row)=>{
        const image=imageUrl(row.image_path);
        const classification=row.product_kind==='pharmaceutical'?classificationLabel(row.medicine_classification):productKindLabel(row.product_kind);
        const canAdd=Boolean(!row.requires_prescription&&row.cart_eligible&&row.availability_status==='available'&&Number(row.quantity_available||0)>0);
        return '<article class="health-public-product" data-health-product-id="'+esc(row.id)+'">'+
          '<div class="health-public-product-photo">'+(image?'<img src="'+esc(image)+'" alt="'+esc(row.product_name)+'">':'⚕️')+'</div>'+
          '<div class="health-public-product-body"><span>'+esc(productKindLabel(row.product_kind))+'</span><h4>'+esc(row.product_name)+'</h4>'+
          '<small>'+esc(row.provider_name)+' · 📍 '+esc([row.town,row.county].filter(Boolean).join(', ')||'Kenya')+'</small>'+
          (row.description?'<p>'+esc(row.description)+'</p>':'')+
          '<div class="health-public-badges"><em>'+esc(classification)+'</em>'+
            (row.requires_prescription?'<em class="prescription">Prescription required</em><em>Prescription checkout temporarily paused — clinical review pending</em>':'')+
            (!row.requires_prescription&&row.cart_eligible?'<em>Can add to cart</em>':'')+
          '</div><b>'+money(row.price_kes)+'</b>'+
          (row.requires_prescription?'<button class="health-public-enquiry" type="button" disabled>Prescription checkout paused</button>':canAdd
            ? '<button class="health-public-enquiry health-public-cart" type="button" data-health-add-cart="'+esc(row.id)+'">Add to Cart</button>'
            : row.order_mode==='cart'
              ? '<button class="health-public-enquiry" type="button" disabled>Out of Stock</button>'
              : '<button class="health-public-enquiry" type="button" data-health-enquiry="'+esc(row.id)+'">Ask LEOGO about this item</button>')+
          '<button type="button" class="leogo-partner-share-button" data-share-partner data-partner-type="health_medicine" data-partner-id="'+esc(row.provider_id)+'" data-partner-name="'+esc(row.provider_name||'Health Partner')+'">↗ Share Provider</button>'+
          '</div>'+
        '</article>';
      }).join(''):'<div class="health-market-empty">No approved Health & Medicine products match this filter yet.</div>';
    }

    $$('[data-health-add-cart]',productGrid).forEach((button)=>button.addEventListener('click',()=>{
      const item=products.find((row)=>String(row.id)===String(button.dataset.healthAddCart));
      if(!item||!item.cart_eligible)return;
      if(typeof window.leogoAddHealthOtcToCart!=='function'){
        const status=$('#healthMarketStatus');
        if(status)status.textContent='Cart is still loading. Try again in a moment.';
        return;
      }
      const result=window.leogoAddHealthOtcToCart(item);
      const status=$('#healthMarketStatus');
      if(status&&result?.message)status.textContent=result.message;
      if(result?.ok){
        const original=button.textContent;
        button.textContent='✓ Added';
        window.setTimeout(()=>{if(button.isConnected)button.textContent=original;},900);
      }
    }));

    $$('[data-health-enquiry]',productGrid).forEach((button)=>button.addEventListener('click',()=>{
      const item=products.find((row)=>String(row.id)===String(button.dataset.healthEnquiry));
      if(!item)return;
      const user=window.leogoAuth?.getUser?.()||null;
      if(!user){
        document.getElementById('openLoginShell')?.click();
        return;
      }
      const chatButton=document.querySelector('[data-customer-view="chat"]')||document.querySelector('[data-open-customer-view="chat"]');
      chatButton?.click();
      window.setTimeout(()=>{
        const message=$('#customerCareMessage');
        if(message){
          message.value='Health & Medicine enquiry: '+item.product_name+' from '+item.provider_name+' ('+[item.town,item.county].filter(Boolean).join(', ')+'). Please assist me with availability and the correct ordering process.';
          message.focus();
        }
      },120);
    }));
  };

  const load=async()=>{
    const generation=++healthLoadGeneration;
    const status=$('#healthMarketStatus');
    if(status)status.textContent='Loading approved Health & Medicine partners…';
    try{
      const {data,error}=await client.rpc('public_list_health_medicine');
      if(generation!==healthLoadGeneration)return;
      if(error)throw error;
      if(!Array.isArray(data?.providers)||!Array.isArray(data?.products))throw new Error('Invalid Health marketplace response');
      providers=Array.isArray(data?.providers)?data.providers:[];
      products=Array.isArray(data?.products)?data.products:[];
      const target=window.leogoPartnerShare?.getTarget?.('health_medicine');
      if(target){
        const match=providers.find((row)=>String(row.provider_id)===String(target.id));
        if(match){
          sharedProviderId=String(target.id);
          sharedProviderName=target.name||match.business_name||'Health Partner';
          const typeFilter=$('#healthMarketTypeFilter'); if(typeFilter)typeFilter.value='';
          const search=$('#healthMarketSearch'); if(search)search.value='';
          window.leogoPartnerShare?.markHandled?.();
        }
      }
      publishMarketplaceProducts();
      render();
      if(sharedProviderId)window.setTimeout(()=>section.scrollIntoView({behavior:'smooth',block:'start'}),80);
    }catch(error){
      if(generation!==healthLoadGeneration)return;
      // Clear previously shared product data: checkout must never use stale eligibility.
      providers=[];
      products=[];
      publishMarketplaceProducts();
      console.warn('Health & Medicine marketplace could not load:',error);
      if(status)status.textContent='Health & Medicine listings are temporarily unavailable.';
      $('#healthPartnerGrid').innerHTML='<div class="health-market-empty">Approved Health partners could not be loaded right now.</div>';
      $('#healthProductGrid').innerHTML='<div class="health-market-empty">Approved Health products could not be loaded right now.</div>';
    }
  };

  $('#healthPartnerGrid')?.addEventListener('click',(event)=>{
    if(!event.target.closest('[data-clear-health-partner-share]'))return;
    sharedProviderId='';
    sharedProviderName='';
    render();
  });
  $('#healthMarketTypeFilter')?.addEventListener('change',render);
  $('#healthMarketSearch')?.addEventListener('input',render);
  document.addEventListener('leogo:authchange',()=>load().catch(()=>{}));
  window.setTimeout(()=>load().catch(()=>{}),450);
})();
