import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { sendWithdrawalSms } from "./sms.mjs";

const origins = new Set(["https://leogo.co.ke","https://www.leogo.co.ke"]);
const idPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const failures = new Set(["authentication_required","invalid_amount","invalid_settlement_method","invalid_account_name","invalid_account_number","wallet_not_active","pin_not_set","invalid_pin","pin_locked","request_details_changed","verified_phone_required","otp_rate_limited","otp_locked","insufficient_withdrawable_balance","withdrawal_fee_quote_required","withdrawal_fee_changed","withdrawal_tariff_unavailable","withdrawal_amount_outside_bands"]);
Deno.serve(async (req: Request) => {
  const origin=req.headers.get("origin") || "";
  const cors: Record<string,string> = {"Vary":"Origin","Cache-Control":"no-store","Content-Type":"application/json"};
  if(origins.has(origin)) {
    cors["Access-Control-Allow-Origin"]=origin;
    cors["Access-Control-Allow-Headers"]="authorization, apikey, x-client-info, content-type";
    cors["Access-Control-Allow-Methods"]="POST, OPTIONS";
  }
  const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:cors});
  if(req.method==="OPTIONS") return new Response(null,{status:origins.has(origin)?204:403,headers:cors});
  if(origin && !origins.has(origin)) return json({success:false,code:"authentication_required"},403);
  if(req.method!=="POST") return json({success:false,code:"authentication_required"},405);
  try {
    const token=req.headers.get("Authorization")?.match(/^Bearer (\S+)$/i)?.[1];
    const url=Deno.env.get("SUPABASE_URL"), secret=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const apiKey=Deno.env.get("AFRINET_API_KEY"), partner=Deno.env.get("AFRINET_PARTNER_ID"), sender=Deno.env.get("AFRINET_SENDER_ID");
    if(!url || !secret || !apiKey || !partner || !sender) return json({success:false,code:"otp_delivery_unavailable"});
    if(!token || token.length>12000) return json({success:false,code:"authentication_required"},401);
    const supabase=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}});
    const {data: auth,error:authError}=await supabase.auth.getUser(token);
    if(authError || !auth.user || auth.user.is_anonymous) return json({success:false,code:"authentication_required"},401);
    // Claims are read only after Auth explicitly validates the same bearer token.
    const segment=token.split(".")[1].replace(/-/g,"+").replace(/_/g,"/");
    const claims=JSON.parse(atob(segment.padEnd(Math.ceil(segment.length/4)*4,"=")));
    if(claims.sub!==auth.user.id || !idPattern.test(String(claims.session_id||""))) return json({success:false,code:"authentication_required"},401);
    const text=await req.text();
    if(text.length>2000) return json({success:false,code:"invalid_amount"},400);
    const input=JSON.parse(text);
    if(!idPattern.test(String(input.request_id||"")) || typeof input.pin!=="string" || !/^[0-9]{4,6}$/.test(input.pin)
      || typeof input.amount!=="number" || !Number.isFinite(input.amount) || typeof input.method!=="string"
      || typeof input.account_name!=="string" || typeof input.account_number!=="string") return json({success:false,code:"invalid_amount"},400);
    if(typeof input.expected_fee!=='number'||!Number.isFinite(input.expected_fee)||input.expected_fee<0)return json({success:false,code:'withdrawal_fee_quote_required'});
    const {data:issued,error}=await supabase.rpc("wallet_issue_withdrawal_otp",{
      p_user:auth.user.id,p_session:claims.session_id,p_amount:input.amount,p_method:input.method,p_name:input.account_name,
      p_number:input.account_number,p_request:input.request_id,p_pin:input.pin,p_expected_fee:input.expected_fee
    });
    if(error || !issued) return json({success:false,code:"otp_delivery_unavailable"});
    if(!issued.success) return json({success:false,code:failures.has(issued.code)?issued.code:"otp_delivery_unavailable"});
    if(issued.code==="already_submitted") return json({success:true,code:"already_submitted",request_id:issued.request_id});
    if(!idPattern.test(String(issued.challenge_id)) || !/^\d{6}$/.test(String(issued.otp)) || !/^254[17]\d{8}$/.test(String(issued.phone))) return json({success:false,code:"otp_delivery_unavailable"});
    const accepted=await sendWithdrawalSms({apiKey,partner,sender,phone:issued.phone,otp:issued.otp,amount:issued.amount,fee:issued.fee,accountNumber:input.account_number});
    if(!accepted) return json({success:false,code:"otp_delivery_unavailable"});
    const {data:marked,error:markError}=await supabase.rpc("wallet_mark_withdrawal_otp_sent",{p_user:auth.user.id,p_challenge:issued.challenge_id});
    if(markError || marked!==true) return json({success:false,code:"otp_delivery_unavailable"});
    return json({success:true,code:"otp_sent",challenge_id:issued.challenge_id,phone_last4:String(issued.phone).slice(-4),fee:issued.fee,total:issued.total});
  } catch {
    // Do not log payloads, PINs, OTPs, phone numbers, provider responses or authorization tokens.
    return json({success:false,code:"otp_delivery_unavailable"});
  }
});
