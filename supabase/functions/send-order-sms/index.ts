import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { isWalletStatusJob, canDispatchWalletStatus, claimWalletStatus, explicitWalletSmsAcceptance } from "./wallet-status-policy.mjs";

const AFRINET_ENDPOINT = "https://bulksms.afrinettelecom.co.ke/api/services/sendsms/";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Connection": "keep-alive" },
  });

const getRequiredEnv = (name: string): string => {
  const value = (Deno.env.get(name) || "").trim();
  if (!value) throw new Error(`Missing required secret: ${name}`);
  return value;
};

const normalizeKenyanMobile = (phone: string): string => {
  const digits = String(phone || "").replace(/\D/g, "");
  if (/^254(7|1)\d{8}$/.test(digits)) return digits;
  if (/^0(7|1)\d{8}$/.test(digits)) return `254${digits.slice(1)}`;
  if (/^(7|1)\d{8}$/.test(digits)) return `254${digits}`;
  throw new Error("Phone number is not a valid Kenyan mobile number");
};

const providerCode = (body: unknown): number | null => {
  if (!body || typeof body !== "object") return null;
  const record = body as Record<string, unknown>;
  const first = Array.isArray(record.responses) && record.responses.length
    ? record.responses[0]
    : record;
  if (!first || typeof first !== "object") return null;
  const item = first as Record<string, unknown>;
  const raw = item["response-code"] ?? item["respose-code"] ?? item.code ?? null;
  const parsed = Number(raw);
  return Number.isFinite(parsed) ? parsed : null;
};

const providerDescription = (body: unknown): string => {
  if (!body || typeof body !== "object") return "";
  const record = body as Record<string, unknown>;
  const first = Array.isArray(record.responses) && record.responses.length
    ? record.responses[0]
    : record;
  if (!first || typeof first !== "object") return "";
  const item = first as Record<string, unknown>;
  return String(
    item["response-description"] ??
    item["respose-description"] ??
    item.message ??
    ""
  ).slice(0, 240);
};

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) return json({ error: "Server configuration unavailable" }, 500);

  let payload: { job_id?: string; token?: string } = {};
  try {
    payload = await req.json();
  } catch {
    return json({ error: "Invalid request body" }, 400);
  }

  const jobId = String(payload.job_id || "").trim();
  const token = String(payload.token || "").trim();
  if (!jobId || !token) return json({ error: "Missing SMS job credentials" }, 400);

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: job, error: jobError } = await supabase
    .from("order_sms_outbox")
    .select("*")
    .eq("id", jobId)
    .eq("delivery_token", token)
    .maybeSingle();

  if (jobError || !job) return json({ error: "SMS job not found" }, 404);
  if (job.sent_at || job.status === "sent") return json({ ok: true, duplicate: true });

  const walletStatus=isWalletStatusJob(job);
  if(walletStatus && !canDispatchWalletStatus(job)) return json({ok:true,skipped:true});
  const nextAttemptCount = Number(job.attempt_count || 0) + 1;
  const claimUpdate=supabase.from("order_sms_outbox").update({
    status: "sending",
    attempt_count: nextAttemptCount,
    last_attempt_at: new Date().toISOString(),
    last_error: null,
    updated_at: new Date().toISOString(),
  }).eq("id", job.id);
  if(walletStatus){
    // Status messages are idempotently claimed, so overlapping dispatch and retry cannot both send.
    const {data:claim,error:claimError}=await claimWalletStatus(claimUpdate,job);
    if(claimError)return json({error:"SMS job could not be claimed"},500);
    if(!claim)return json({ok:true,duplicate:true});
  }else{
    // Preserve the existing dispatch behavior for all non-wallet SMS.
    await claimUpdate;
  }

  try {
    if(walletStatus){
      const {data:valid,error:recipientError}=await supabase.rpc("edge_wallet_withdrawal_sms_recipient_valid",{p_job_id:job.id,p_delivery_token:token});
      if(recipientError)throw new Error("Wallet SMS recipient verification unavailable");
      if(valid!==true){
        // A changed/unverified phone is never a destination for withdrawal data; keep an audit record
        // and stop automatic retries. The customer's in-app notification remains available.
        const {error:stopError}=await supabase.from("order_sms_outbox").update({status:"failed",last_error:"Verified withdrawal contact no longer matches; check in-app notification.",next_attempt_at:"infinity",updated_at:new Date().toISOString()}).eq("id",job.id).eq("status","sending");
        if(stopError)return json({error:"SMS recipient suppression could not be recorded"},500);
        return json({ok:false,skipped:true});
      }
    }
    const partnerID = getRequiredEnv("AFRINET_PARTNER_ID");
    const apikey = getRequiredEnv("AFRINET_API_KEY");
    const shortcode = getRequiredEnv("AFRINET_SENDER_ID");
    const mobile = normalizeKenyanMobile(String(job.recipient_phone || ""));
    const message = String(job.message || "").trim().slice(0, 480);
    if (!message) throw new Error("SMS message is empty");

    const response = await fetch(AFRINET_ENDPOINT, {
      method: "POST",
      signal: walletStatus ? AbortSignal.timeout(12000) : undefined,
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        apikey,
        partnerID,
        mobile,
        message,
        shortcode,
        pass_type: "plain",
      }),
    });

    const responseText = await response.text();
    let responseBody: unknown = null;
    try {
      responseBody = responseText ? JSON.parse(responseText) : null;
    } catch {
      responseBody = responseText;
    }

    const code = providerCode(responseBody);
    const description = providerDescription(responseBody);

    if (walletStatus ? !explicitWalletSmsAcceptance(response.ok,code) : (!response.ok || (code !== null && code !== 200))) {
      throw new Error(walletStatus ? "Wallet status SMS provider rejected the request" : description || `Afrinet rejected SMS with HTTP ${response.status}`);
    }

    const providerMessageId =
      responseBody && typeof responseBody === "object"
        ? String(
            ((Array.isArray((responseBody as Record<string, unknown>).responses)
              ? ((responseBody as Record<string, unknown>).responses as unknown[])[0]
              : responseBody) as Record<string, unknown> | undefined)?.["messageid"] ??
            ((Array.isArray((responseBody as Record<string, unknown>).responses)
              ? ((responseBody as Record<string, unknown>).responses as unknown[])[0]
              : responseBody) as Record<string, unknown> | undefined)?.["message-id"] ??
            ""
          )
        : "";

    const {error:sentRecordError}=await supabase.from("order_sms_outbox").update({
      status: "sent",
      sent_at: new Date().toISOString(),
      provider_message_id: providerMessageId || null,
      last_error: null,
      next_attempt_at: null,
      updated_at: new Date().toISOString(),
    }).eq("id", job.id);

    if(walletStatus){
      if(sentRecordError){
        // Provider accepted, but the DB result was uncertain. Keep the claim and never auto-resend an ambiguous payment notice.
        console.error("Wallet status SMS provider accepted but recording failed");
        return json({ok:false,recording_failed:true},500);
      }
      console.log("LEOGO wallet status SMS accepted");
    }else{
      console.log("LEOGO order SMS accepted", {
        jobId: job.id,
        eventKey: job.event_key,
        phoneLast4: mobile.slice(-4),
        providerCode: code ?? 200,
      });
    }

    return json({ ok: true });
  } catch (error) {
    const message = walletStatus ? "Wallet status SMS delivery unavailable" : String((error as Error)?.message || error || "SMS send failed").slice(0, 900);
    const finalFailure = nextAttemptCount >= 5;
    const retryMinutes = Math.min(nextAttemptCount * 3, 15);
    const nextAttempt = finalFailure
      ? null
      : new Date(Date.now() + retryMinutes * 60 * 1000).toISOString();

    await supabase.from("order_sms_outbox").update({
      status: "failed",
      last_error: message,
      next_attempt_at: nextAttempt,
      updated_at: new Date().toISOString(),
    }).eq("id", job.id);

    if(walletStatus){
      console.error("LEOGO wallet status SMS delivery failed",{attempt:nextAttemptCount});
    }else{
      console.error("LEOGO order SMS failed", {
        jobId: job.id,
        eventKey: job.event_key,
        attempt: nextAttemptCount,
        message,
      });
    }
    return json({ ok: false, retry_scheduled: !finalFailure }, 200);
  }
});
