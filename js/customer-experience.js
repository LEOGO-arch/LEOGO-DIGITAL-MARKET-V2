// Customer-facing configuration only. Checkout continues to use authoritative server quotes.
(function(root){
  'use strict';
  const neutralReward='Earn Shopping Points on qualifying purchases, excluding delivery. Sign in for current reward terms.';
  const norm=value=>String(value??'').trim().toLowerCase();
  const resolveName=(rows,value)=>rows.find(row=>norm(row.code)===norm(value)||norm(row.name)===norm(value))?.name||'';
  function rewardText(rule){
    if(rule?.reward_minimum_spend_kes==null||rule?.reward_rate==null)return neutralReward;
    const min=Number(rule.reward_minimum_spend_kes),rate=Number(rule.reward_rate);
    if(!Number.isFinite(min)||min<0||!Number.isFinite(rate)||rate<0)return neutralReward;
    return 'Earn '+(rate*100).toLocaleString('en-KE',{maximumFractionDigits:4})+'% on eligible shopping of KSh '+min.toLocaleString('en-KE',{maximumFractionDigits:2})+' or more, excluding delivery.';
  }
  function createLocationDirectory({county,subCounty,status,getClient,onChange,document}){
    let counties=[],subs=[],pending=null,loaded=false;
    function replace(select,rows,prompt,preferred){
      if(!select)return;
      const option=(value,label)=>{const node=document.createElement('option');node.value=value;node.textContent=label;return node;};
      select.replaceChildren(option('',prompt),...rows.map(row=>option(row.name,row.name)));
      select.value=resolveName(rows,preferred);
    }
    function populateSubCounties(preferred=''){
      const selected=counties.find(row=>row.name===county?.value);
      const rows=selected?subs.filter(row=>String(row.county_code)===String(selected.code)):[];
      replace(subCounty,rows,selected?(rows.length?'Select sub-county':'No active sub-counties'):'Choose a county first',preferred);
      if(subCounty)subCounty.disabled=!rows.length;
    }
    async function refresh(){
      if(!county||!subCounty)return false;
      if(pending)return pending;
      const client=getClient();
      if(!client){if(status)status.textContent='Delivery locations are loading. Reopen your cart to retry.';return false;}
      if(status)status.textContent='Loading available delivery locations…';
      pending=(async()=>{
        try{
          const [c,s]=await Promise.all([
            client.from('kenya_counties').select('code,name').eq('is_active',true).order('name'),
            client.from('kenya_subcounties').select('code,county_code,name').eq('is_active',true).order('name')]);
          if(c.error||s.error||!Array.isArray(c.data)||!Array.isArray(s.data))throw new Error('Location directory unavailable');
          const previousCounty=county.value,previousSub=subCounty.value;
          counties=c.data;subs=s.data;loaded=true;
          replace(county,counties,counties.length?'Select county':'No active counties',previousCounty);
          populateSubCounties(previousSub);
          if(status)status.textContent=counties.length?'Choose your county and sub-county for available delivery options.':'Delivery locations are not configured yet.';
          onChange?.();
          return true;
        }catch(_error){
          if(status)status.textContent=loaded?'Could not refresh locations. Reopen your cart to retry.':'Delivery locations could not load. Reopen your cart to retry.';
          return false;
        }
      })().finally(()=>{pending=null;});
      return pending;
    }
    function prefill(countyValue,subValue){
      if(!loaded||!county||!subCounty||county.value)return false;
      const match=resolveName(counties,countyValue);
      if(!match)return false;
      county.value=match;populateSubCounties(subValue);onChange?.();return true;
    }
    return {refresh,populateSubCounties,prefill};
  }
  function deliveryBanner(county){
    const name=String(county||'').trim();
    return name?'Delivery to '+name+': check each item’s estimated arrival':'Delivery times depend on your location. Check estimates when shopping.';
  }
  function createRewardsDisplay({node,getAuth}){
    let sequence=0;
    return async function refresh(){
      const version=++sequence;
      if(!node)return;
      node.textContent=neutralReward;
      const auth=getAuth(),user=auth?.getUser?.();
      if(!user?.id||!auth?.isAuthenticated?.()||!auth.client)return;
      try{
        const {data,error}=await auth.client.from('wallet_settings').select('reward_minimum_spend_kes,reward_rate').eq('id',1).single();
        if(version===sequence&&getAuth()?.getUser?.()?.id===user.id&&!error)node.textContent=rewardText(data);
      }catch(_error){}
    };
  }
  const api={resolveName,rewardText,deliveryBanner,createLocationDirectory,createRewardsDisplay,neutralReward};
  if(typeof module!=='undefined'&&module.exports)module.exports=api;
  else root.leogoCustomerExperience=Object.freeze(api);
})(typeof window==='undefined'?null:window);
