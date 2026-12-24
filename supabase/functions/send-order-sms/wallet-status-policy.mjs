// Withdrawal-only delivery checks. The ordinary order SMS route stays unchanged.
export const isWalletStatusJob = job => String(job?.event_key||"").startsWith("wallet_withdrawal_status:");
export const canDispatchWalletStatus = (job,now=Date.now()) => {
 if(!["pending","failed"].includes(job?.status)||job.sent_at||Number(job.attempt_count||0)>=5)return false;
 if(!job.next_attempt_at)return true;
 const due=Date.parse(job.next_attempt_at);
 return Number.isFinite(due)&&due<=now;
};
export const claimWalletStatus = async (update,job) =>
 await update.eq("status",job.status).eq("attempt_count",job.attempt_count).is("sent_at",null).select("id").maybeSingle();
export const explicitWalletSmsAcceptance = (ok,code) => ok===true&&code===200;
