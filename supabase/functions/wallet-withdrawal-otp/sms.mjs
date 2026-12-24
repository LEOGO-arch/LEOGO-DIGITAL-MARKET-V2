// Pure transport helper; never logs provider payloads, credentials, phone or code.
export async function sendWithdrawalSms({apiKey,partner,sender,phone,otp,amount,fee=0,accountNumber},fetchImpl=fetch) {
  if(!apiKey||!partner||!sender||!/^254[17]\d{8}$/.test(String(phone))||!/^\d{6}$/.test(String(otp))||!Number.isFinite(Number(amount))||Number(amount)<=0||!Number.isFinite(Number(fee))||Number(fee)<0)return false;
  const suffix=String(accountNumber||"").slice(-4).replace(/[^a-zA-Z0-9]/g,"*");
  if(!suffix)return false;
  try{
    const response=await fetchImpl("https://bulksms.afrinettelecom.co.ke/api/services/sendsms/",{
      method:"POST",headers:{"Content-Type":"application/json"},signal:AbortSignal.timeout(12000),
      body:JSON.stringify({apikey:apiKey,partnerID:partner,mobile:phone,shortcode:sender,pass_type:"plain",
        message:"LEOGO KSh "+Number(amount).toFixed(2)+" withdrawal to account ending "+suffix+(Number(fee)>0?". Fee KSh "+Number(fee).toFixed(2)+", total debit KSh "+(Number(amount)+Number(fee)).toFixed(2):"")+". Code "+otp+". Expires in 5 min. Never share, even with staff."})
    });
    if(!response.ok)return false;
    const provider=await response.json();
    const item=Array.isArray(provider?.responses)?provider.responses[0]:provider;
    return Number(item?.["response-code"]??item?.["respose-code"]??item?.code)===200;
  }catch{return false;}
}
