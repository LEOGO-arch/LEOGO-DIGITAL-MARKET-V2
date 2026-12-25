// LEOGO DIGITAL MARKET V2 — Supabase-backed savings wallet ledger.
(() => {
  'use strict';

  const auth = window.leogoAuth;
  const client = auth?.client;
  if (!client) return;

  const elements = {
    badge: document.getElementById('walletConnectionBadge'),
    available: document.getElementById('walletAvailableBalance'),
    dashboard: document.getElementById('walletDashboardBalance'),
    checkout: document.getElementById('checkoutWalletBalance'),
    checkoutAvailable: document.getElementById('walletCheckoutAvailable'),
    totalSaved: document.getElementById('walletTotalSaved'),
    streak: document.getElementById('walletSavingStreak'),
    eligibility: document.getElementById('walletLoanEligibility'),
    withdrawable: document.getElementById('walletWithdrawableBalance'),
    reservedWithdrawals: document.getElementById('walletReservedWithdrawals'),
    withdrawalCardBalance: document.getElementById('walletWithdrawalCardBalance'),
    withdrawalToggle: document.getElementById('walletWithdrawalToggle'),
    withdrawalForm: document.getElementById('walletWithdrawalForm'),
    withdrawalStatus: document.getElementById('walletWithdrawalStatus'),
    withdrawalOtpForm: document.getElementById('walletWithdrawalOtpForm'),
    withdrawalOtpStatus: document.getElementById('walletWithdrawalOtpStatus'),
    withdrawalOtpSummary: document.getElementById('walletWithdrawalOtpSummary'),
    withdrawalList: document.getElementById('walletWithdrawalList'),
    pointsEarned: document.getElementById('walletPointsEarned'),
    maintenanceFee: document.getElementById('walletMaintenanceFee'),
    pinStatus: document.getElementById('walletPinStatus'),
    pinToggle: document.getElementById('walletPinToggle'),
    pinForm: document.getElementById('walletPinForm'),
    pinFormStatus: document.getElementById('walletPinFormStatus'),
    currentPinWrap: document.getElementById('walletCurrentPinWrap'),
    statementStatus: document.getElementById('walletStatementStatus'),
    statementKind: document.getElementById('walletStatementKind'),
    statementRule: document.querySelector('.wallet-statement-rule'),
    statementHistory: document.getElementById('walletStatementHistory'),
    statementTransactionCount: document.getElementById('walletStatementTransactionCount'),
    statementFee: document.getElementById('walletStatementFee'),
    statementConsent: document.getElementById('walletStatementConsent'),
    statementConsentText: document.getElementById('walletStatementConsentText'),
    statementFrom: document.getElementById('walletStatementFrom'),
    statementTo: document.getElementById('walletStatementTo'),
    downloadExcel: document.getElementById('walletDownloadExcel'),
    downloadPdf: document.getElementById('walletDownloadPdf'),
    transactions: document.getElementById('walletTransactionList'),
    savingForm: document.getElementById('walletSavingPreviewForm'),
    savingStatus: document.getElementById('walletSavingStatus'),
    challengeForm: document.getElementById('walletChallengeForm'),
    challengeStatus: document.getElementById('walletChallengeStatus'),
    challengeSummary: document.getElementById('walletChallengeSummary'),
    challengeCalendar: document.getElementById('walletChallengeCalendar'),
    challengePaymentForm: document.getElementById('walletChallengePaymentForm'),
    challengePaymentStatus: document.getElementById('walletChallengePaymentStatus'),
    savingsTillNumber: document.getElementById('walletSavingsTillNumber'),
    savingsTillName: document.getElementById('walletSavingsTillName'),
    copySavingsTill: document.getElementById('copyWalletSavingsTill'),
    depositPaymentLabel: document.getElementById('walletDepositPaymentLabel'),
    depositPaymentNumber: document.getElementById('walletDepositPaymentNumber'),
    depositPaymentName: document.getElementById('walletDepositPaymentName'),
    copyDepositPayment: document.getElementById('copyWalletDepositPayment'),
    submitChallengePayment: document.getElementById('submitWalletChallengePayment'),
    loanForm: document.getElementById('walletLoanPreviewForm'),
    loanStatus: document.getElementById('walletLoanStatus')
  };

  let currentUser = null;
  let currentChallenge = null;
  let challengeHistory = [];
  let challengeStreak = 0;
  let walletReady = false;
  let statementBusy = false;
  let statementQuote = null;
  let statementHistory = [];
  let depositRequests = [];
  let ledgerEntries = [];
  let loanApplications = [];
  let withdrawalRequests = [];
  let withdrawalOtp = null;
  let withdrawalQuote=null, withdrawalQuoteVersion=0;
  let walletSettings = { maintenance_fee_kes: 100, reward_minimum_spend_kes: 500, reward_rate: 0.001, statement_fee_per_200_kes: 10 };
  let walletDepositDestination = null;
  let savingsChallengeDestination = null;
  let walletSecurity = { pin_is_set: false, pin_locked_until: null };
  let walletSummary = { balance: 0, withdrawable: 0, reserved: 0, total_saved: 0, points: 0, statement_transaction_count: 0, statement_download_fee: 0 };
  let rewardCreditSources = new Map();
  const rewardLedgerTypes = new Set(['shopping_reward','reward_redemption','reward_redemption_restore']);
  const rewardSourceLabel = (entry) => {
    if(entry.entry_type==='reward_redemption')return 'Shopping Voucher used at checkout';
    if(entry.entry_type==='reward_redemption_restore')return 'Shopping Voucher restored after cancellation';
    if(entry.entry_type!=='shopping_reward')return entry.description||'Savings Wallet transaction';
    const source=entry.credit_source||rewardCreditSources.get(entry.reward_id)||'';
    return ({
      automatic_delivery:'Loyalty points earned from completed order',
      manual_admin:'Admin-approved loyalty points added',
      referral_referrer:'Referral Shopping Voucher credited',
      referral_welcome:'Welcome Shopping Voucher credited',
      vacant_house_submission:'Property listing Shopping Voucher credited'
    })[source]||entry.description||'Loyalty points / Shopping Voucher credited';
  };
  let loadVersion = 0;

  const numberFormat = (value) => Number(value || 0).toLocaleString('en-KE', {
    minimumFractionDigits: Number(value || 0) % 1 === 0 ? 0 : 2,
    maximumFractionDigits: 2
  });
  const money = (value) => `KSh ${numberFormat(value)}`;
  const kenyaDateTime = (value) => new Intl.DateTimeFormat('en-KE', {
    dateStyle: 'medium',
    timeStyle: 'short',
    timeZone: 'Africa/Nairobi'
  }).format(new Date(value));
  const localDateKey = (date = new Date()) => new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Africa/Nairobi',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit'
  }).format(date);
  // The saving period ends after the end date in Kenya. An old active DB row
  // still supports optional missed-day catch-up until the customer starts a new goal.
  const challengePeriodEnded = (challenge, today = localDateKey()) =>
    Boolean(challenge?.end_date && challenge.end_date < today);
  const dateFromKey = (key) => new Date(`${key}T12:00:00+03:00`);
  const addDays = (key, count) => {
    const date = dateFromKey(key);
    date.setUTCDate(date.getUTCDate() + count);
    return date.toISOString().slice(0, 10);
  };
  const prettyStatus = (value) => String(value || '').replaceAll('_', ' ').replace(/\b\w/g, (letter) => letter.toUpperCase());

  const setMessage = (element, message = '', type = '') => {
    if (!element) return;
    element.textContent = message;
    element.classList.toggle('is-error', type === 'error');
    element.classList.toggle('is-success', type === 'success');
  };

  const setBadge = (text, type = '') => {
    if (!elements.badge) return;
    elements.badge.textContent = text;
    elements.badge.classList.toggle('is-live', type === 'live');
    elements.badge.classList.toggle('is-loading', type === 'loading');
  };

  const friendlyError = (error) => {
    const message = String(error?.message || error || '');
    const lower = message.toLowerCase();
    if (lower.includes('already been submitted') || lower.includes('duplicate key')) return 'This payment reference has already been submitted.';
    if (lower.includes('already have an active')) return 'You already have an active saving challenge. Complete it before starting another.';
    if (lower.includes('already have a loan')) return 'You already have a loan application awaiting review.';
    if (lower.includes('exceeds your available withdrawable balance')) return 'This amount is higher than your available withdrawable balance.';
    if (lower.includes('phone number')) return 'Add a phone number to your customer profile before requesting a withdrawal.';
    if (lower.includes('wallet account is not active')) return 'Your wallet account is not active. Please contact LEOGO customer care.';
    if (lower.includes('authentication required') || lower.includes('jwt')) return 'Please log in again before continuing.';
    if (lower.includes('network') || lower.includes('fetch')) return 'The wallet service could not be reached. Check your connection and try again.';
    return message || 'The wallet request could not be completed. Please try again.';
  };

  const walletCodeMessage = (code) => ({
    authentication_required: 'Please log in again before continuing.',
    invalid_format: 'Use a PIN containing only 4–6 digits.',
    weak_pin: 'Choose a less predictable PIN. Avoid repeated or sequential numbers.',
    invalid_current_pin: 'The current withdrawal PIN is incorrect.',
    pin_not_set: 'Create your withdrawal PIN before submitting a withdrawal.',
    invalid_pin: 'The withdrawal PIN is incorrect.',
    pin_locked: 'PIN changes and withdrawals are locked for 30 minutes after five incorrect attempts.',
    wallet_not_active: 'Your wallet account is not active. Please contact LEOGO customer care.',
    withdrawal_fee_quote_required: 'Refresh LEOGO and review the withdrawal charge before authorizing.',
    withdrawal_fee_changed: 'The withdrawal charge changed. Review the updated amount and fee before authorizing.',
    withdrawal_tariff_unavailable: 'Withdrawal fee settings are unavailable. Contact customer care; no funds were reserved.',
    withdrawal_amount_outside_bands: 'This amount is outside the configured withdrawal transaction limits. Enter an eligible amount.',
    otp_required: 'Refresh LEOGO to use secure SMS withdrawal authorization.',
    verified_phone_required: 'Verify your registered mobile number in My Profile and make sure it matches your contact number. Newly verified or changed numbers have a 24-hour security waiting period.',
    otp_rate_limited: 'Wait at least 60 seconds before requesting another code. A maximum of five codes can be sent per hour.',
    otp_locked: 'Too many incorrect SMS codes. Withdrawal authorization is locked for 30 minutes.',
    invalid_otp: 'That SMS code is incorrect. Check the latest message and try again.',
    otp_expired: 'This SMS code is no longer valid. Request a new code using your withdrawal PIN.',
    otp_delivery_unavailable: 'The SMS code could not be sent safely. No withdrawal was submitted. Please try again later.',
    profile_phone_required: 'Add a phone number to your customer profile before requesting a withdrawal.',
    invalid_amount: 'Enter a valid withdrawal amount.',
    insufficient_withdrawable_balance: 'This amount is higher than your available withdrawable balance.',
    consent_required: 'Tick the confirmation box before downloading your statement.',
    no_transactions: 'There are no confirmed wallet transactions available for a statement.',
    insufficient_statement_balance: 'Your available wallet balance is not enough to pay the statement download charge.',
    invalid_statement_kind: 'Choose a wallet statement type.',
    invalid_statement_period: 'The statement start date must be before the end date.',
    statement_quote_changed: 'The statement price or transaction count changed. Review the new quote before authorizing.',
    request_details_changed: 'The previous request used different details. Review your history before making another request.',
    refresh_required: 'Refresh LEOGO to use the secure statement download.',
    statement_not_found: 'The saved statement is unavailable for this account.',
    legacy_statement: 'This is an older statement request. Contact customer care before paying again.',
    wallet_settings_unavailable: 'Wallet statement fees are not configured. Contact LEOGO customer care; no charge was made.'
  }[code] || 'The secure wallet request could not be completed. Please try again.');

  const runOnce = async (form, task) => {
    if (!form || form.dataset.submitting === 'true') return;
    const button = form.querySelector('button[type="submit"]');
    form.dataset.submitting = 'true';
    if (button) {
      button.disabled = true;
      button.dataset.originalText = button.textContent;
      button.textContent = 'Please wait…';
    }
    try {
      await task();
    } finally {
      form.dataset.submitting = 'false';
      if (button) {
        button.disabled = false;
        button.textContent = button.dataset.originalText || 'Submit';
      }
    }
  };

  const calculateTotals = () => {
    const confirmedChallengeDates = new Set(
      depositRequests
        .filter((request) => request.deposit_kind === 'daily_challenge' && request.request_status === 'confirmed')
        .map((request) => request.challenge_date)
    );
    let cursor = localDateKey();
    if (!confirmedChallengeDates.has(cursor)) cursor = addDays(cursor, -1);
    let streak = 0;
    while (confirmedChallengeDates.has(cursor)) {
      streak += 1;
      cursor = addDays(cursor, -1);
    }
    return {
      balance: Number(walletSummary.balance || 0),
      withdrawable: Number(walletSummary.withdrawable || 0),
      reserved: Number(walletSummary.reserved || 0),
      points: Number(walletSummary.points || 0),
      totalSaved: Number(walletSummary.total_saved || 0),
      streak: challengeStreak
    };
  };

  const renderSummary = () => {
    const totals = calculateTotals();
    if (elements.available) elements.available.textContent = money(totals.balance);
    [elements.dashboard,elements.checkout,elements.checkoutAvailable].forEach(element=>{
      if(element)element.textContent=money(totals.withdrawable);
    });
    if (elements.totalSaved) elements.totalSaved.textContent = money(totals.totalSaved);
    if (elements.withdrawable) elements.withdrawable.textContent = money(totals.withdrawable);
    if (elements.withdrawalCardBalance) elements.withdrawalCardBalance.textContent = money(totals.withdrawable);
    if (elements.reservedWithdrawals) elements.reservedWithdrawals.textContent = money(totals.reserved);
    if (elements.pointsEarned) elements.pointsEarned.textContent = money(totals.points);
    if (elements.maintenanceFee) elements.maintenanceFee.textContent = `${money(walletSettings.maintenance_fee_kes)} / month`;
    if (elements.streak) elements.streak.textContent = `${totals.streak} ${totals.streak === 1 ? 'day' : 'days'}`;
    const openLoan = loanApplications.find((loan) => ['pending', 'under_review'].includes(loan.application_status));
    if (elements.eligibility) {
      elements.eligibility.textContent = openLoan ? 'Under review' : (totals.totalSaved > 0 ? 'History building' : 'Not assessed');
    }
    const transactionCount = Number(statementQuote?.count || 0);
    const visibleCount = Number(statementQuote?.visibleCount || 0);
    const statementFee = Number(statementQuote?.fee || 0);
    if(elements.statementRule)elements.statementRule.textContent=`${money(walletSettings.statement_fee_per_200_kes)} per group of up to 200 billable transactions. Loyalty points and Shopping Vouchers remain non-withdrawable; cash and reward movements are reported separately.`;
    if (elements.statementTransactionCount) {
      elements.statementTransactionCount.textContent = `${numberFormat(transactionCount)} ${transactionCount === 1 ? 'transaction' : 'transactions'}`;
    }
    if (elements.statementFee) elements.statementFee.textContent = money(statementFee);
    if (elements.statementConsentText) {
      elements.statementConsentText.textContent = visibleCount
        ? `I authorize LEOGO to deduct ${money(statementFee)} from my savings cash balance before this statement is downloaded (never from Shopping Vouchers).`
        : 'No confirmed transactions of this type in the selected period.';
    }
    const canDownload = Boolean(currentUser && walletReady && statementQuote && !statementBusy && visibleCount > 0 && elements.statementConsent?.checked);
    if (elements.statementConsent) elements.statementConsent.disabled = !currentUser || !walletReady || !statementQuote || statementBusy || visibleCount === 0;
    if (elements.downloadExcel) elements.downloadExcel.disabled = !canDownload;
    if (elements.downloadPdf) elements.downloadPdf.disabled = !canDownload;
  };

  const renderPinSecurity = () => {
    if (!elements.pinStatus || !elements.pinToggle) return;
    const lockedUntil = walletSecurity.pin_locked_until ? new Date(walletSecurity.pin_locked_until) : null;
    const locked = lockedUntil && lockedUntil > new Date();
    elements.pinStatus.classList.toggle('is-secure', walletSecurity.pin_is_set && !locked);
    elements.pinStatus.textContent = locked
      ? `Locked until ${kenyaDateTime(lockedUntil)}`
      : (walletSecurity.pin_is_set ? 'PIN active' : 'Not created');
    elements.pinToggle.textContent = walletSecurity.pin_is_set ? 'Change PIN' : 'Create PIN';
    if (elements.currentPinWrap) elements.currentPinWrap.hidden = !walletSecurity.pin_is_set;
    elements.pinToggle.disabled = Boolean(currentUser && (!walletReady || locked));
    if (elements.withdrawalToggle) {
      elements.withdrawalToggle.textContent = walletSecurity.pin_is_set ? 'Request Withdrawal' : 'Create PIN to Withdraw';
      elements.withdrawalToggle.disabled = Boolean(currentUser && (!walletReady || locked));
    }
  };

  const renderWithdrawals = () => {
    if (!elements.withdrawalList) return;
    elements.withdrawalList.replaceChildren();
    if (!withdrawalRequests.length) {
      const empty = document.createElement('p');
      empty.textContent = currentUser ? 'No withdrawal requests yet.' : 'Log in to view your withdrawal requests.';
      elements.withdrawalList.append(empty);
      return;
    }

    withdrawalRequests.slice(0, 25).forEach((request) => {
      const row = document.createElement('div');
      row.className = 'wallet-withdrawal-row';
      const copy = document.createElement('div');
      const title = document.createElement('strong');
      title.textContent = `${money(request.requested_amount_kes)} · ${prettyStatus(request.settlement_method)}`;
      const account = document.createElement('small');
      const accountNumber = String(request.account_number || '');
      const masked = accountNumber.length > 4 ? `••••${accountNumber.slice(-4)}` : accountNumber;
      account.textContent = `${request.account_name} · ${masked} · Requested ${kenyaDateTime(request.submitted_at)}`;
      const detail = document.createElement('small');
      if (request.request_status === 'pending_call') detail.textContent = 'Awaiting Admin/Staff phone confirmation and approval.';
      if (request.request_status === 'approved_processing') detail.textContent = `Approved and debited. Payout target: ${kenyaDateTime(request.scheduled_completion_at)}. Awaiting confirmed transfer; this is not a completed payout.`;
      if (request.request_status === 'completed') detail.textContent = `Actual payout confirmed ${kenyaDateTime(request.completed_at)}. Reference: ${request.settlement_reference||'Contact LEOGO for reference'}.`;
      if (request.request_status === 'rejected') detail.textContent = request.admin_notes || 'Request was not approved. Reserved funds are available again.';
      const feeLine=document.createElement('small');const fee=Number(request.withdrawal_fee_kes||0);feeLine.textContent='Transaction charge: '+money(fee)+' · Total wallet debit: '+money(Number(request.requested_amount_kes)+fee);
      copy.append(title, account, feeLine, detail);
      const status = document.createElement('b');
      status.className = `is-${request.request_status.replaceAll('_', '-')}`;
      status.textContent = prettyStatus(request.request_status);
      row.append(copy, status);
      elements.withdrawalList.append(row);
    });
  };

  const transactionRecord = ({ title, detail, status, date, amount, direction = '' }) => ({ title, detail, status, date, amount, direction });

  const renderTransactions = () => {
    if (!elements.transactions) return;
    const records = [];
    ledgerEntries.forEach((entry) => records.push(transactionRecord({
      title: rewardSourceLabel(entry),
      detail: rewardLedgerTypes.has(entry.entry_type)?'Non-withdrawable loyalty & voucher rewards':prettyStatus(entry.entry_type),
      status: 'Confirmed',
      date: entry.created_at,
      amount: `${entry.direction === 'credit' ? '+' : '−'} ${money(entry.amount_kes)}`,
      direction: entry.direction
    })));
    depositRequests.filter((request) => request.request_status !== 'confirmed').forEach((request) => records.push(transactionRecord({
      title: request.deposit_kind === 'daily_challenge' ? `Daily challenge — ${request.challenge_date}` : 'Normal saving submission',
      detail: request.request_status === 'rejected' && request.admin_notes ? request.admin_notes : 'Awaiting payment verification',
      status: prettyStatus(request.request_status),
      date: request.reviewed_at || request.submitted_at,
      amount: money(request.requested_amount_kes)
    })));
    loanApplications.forEach((loan) => records.push(transactionRecord({
      title: `Loan application — ${money(loan.requested_amount_kes)}`,
      detail: `Saving history snapshot: ${money(loan.total_saved_at_application)}`,
      status: prettyStatus(loan.application_status),
      date: loan.reviewed_at || loan.submitted_at,
      amount: ''
    })));
    records.sort((a, b) => new Date(b.date) - new Date(a.date));
    elements.transactions.replaceChildren();
    if (!records.length) {
      const empty = document.createElement('p');
      empty.textContent = currentUser ? 'No wallet transactions yet.' : 'Log in to view your secure wallet transactions.';
      elements.transactions.append(empty);
      return;
    }
    records.slice(0, 100).forEach((record) => {
      const row = document.createElement('div');
      row.className = 'wallet-transaction-row';
      const copy = document.createElement('div');
      const title = document.createElement('strong');
      title.textContent = record.title;
      const date = document.createElement('small');
      date.textContent = `${kenyaDateTime(record.date)}${record.detail ? ` · ${record.detail}` : ''}`;
      copy.append(title, date);
      if (record.amount) {
        const amount = document.createElement('small');
        amount.className = `wallet-transaction-amount ${record.direction}`;
        amount.textContent = record.amount;
        copy.append(amount);
      }
      const status = document.createElement('b');
      status.className = `is-${String(record.status).toLowerCase().replaceAll(' ', '-')}`;
      status.textContent = record.status;
      row.append(copy, status);
      elements.transactions.append(row);
    });
  };

  const destinationNumber = (destination) => window.leogoPayments?.paymentNumber(destination) || '';
  const destinationLabel = (destination) => window.leogoPayments?.typeLabel(destination) || 'Payment Account';
  const destinationName = (destination) => window.leogoPayments?.destinationName(destination) || 'LEOGO DIGITAL MARKET';

  const renderSavingsTill = () => {
    const challengeNumber = destinationNumber(savingsChallengeDestination);
    const depositNumber = destinationNumber(walletDepositDestination);
    if (elements.savingsTillNumber) elements.savingsTillNumber.textContent = challengeNumber || 'Payment unavailable';
    if (elements.savingsTillName) elements.savingsTillName.textContent = savingsChallengeDestination
      ? `${destinationName(savingsChallengeDestination)} · ${destinationLabel(savingsChallengeDestination)}` +
        (savingsChallengeDestination.account_type === 'mpesa_paybill'
          ? ` · Paybill Account Number: ${savingsChallengeDestination.account_number || 'Not configured'}` : '')
      : 'Admin has not assigned a Savings Challenge account.';
    if (elements.copySavingsTill) {
      elements.copySavingsTill.disabled = !challengeNumber || (savingsChallengeDestination?.account_type === 'mpesa_paybill' && !savingsChallengeDestination?.account_number);
      elements.copySavingsTill.textContent = challengeNumber ? 'Copy' : 'Unavailable';
    }
    if (elements.depositPaymentLabel) elements.depositPaymentLabel.textContent = walletDepositDestination
      ? destinationLabel(walletDepositDestination)
      : 'Wallet deposit account';
    if (elements.depositPaymentNumber) elements.depositPaymentNumber.textContent = depositNumber || 'Payment unavailable';
    if (elements.depositPaymentName) elements.depositPaymentName.textContent = walletDepositDestination
      ? destinationName(walletDepositDestination) + (walletDepositDestination.account_type === 'mpesa_paybill' ? ' · Paybill Account Number: ' + (walletDepositDestination.account_number || 'Not configured') : '')
      : 'Admin has not assigned a Wallet / SACCO deposit account.';
    if (elements.copyDepositPayment) {
      elements.copyDepositPayment.disabled = !depositNumber;
      elements.copyDepositPayment.textContent = depositNumber ? 'Copy' : 'Unavailable';
    }
    window.leogoPayments?.renderInstructions(elements.savingsTillName?.closest('.wallet-till-box')?.parentElement, savingsChallengeDestination, 'Savings Challenge Payment Instructions');
    window.leogoPayments?.renderInstructions(elements.depositPaymentName?.closest('.wallet-till-box')?.parentElement, walletDepositDestination, 'Wallet Deposit Payment Instructions');
    if (elements.submitChallengePayment) {
      elements.submitChallengePayment.disabled = !challengeNumber || (savingsChallengeDestination?.account_type === 'mpesa_paybill' && !savingsChallengeDestination?.account_number);
      elements.submitChallengePayment.title = challengeNumber ? '' : 'Admin must assign an active Savings Challenge payment account first.';
    }
  };

  const selectChallengeDate = (key, shouldScroll = false) => {
    if (!currentChallenge || !key || !elements.challengePaymentForm) return;
    document.getElementById('walletSelectedChallengeKey').value = key;
    document.getElementById('walletSelectedChallengeDate').textContent = new Intl.DateTimeFormat('en-KE', {
      dateStyle: 'long', timeZone: 'Africa/Nairobi'
    }).format(dateFromKey(key));
    document.getElementById('walletSelectedChallengeAmount').textContent = money(currentChallenge.daily_amount_kes);
    setMessage(elements.challengePaymentStatus);
    elements.challengePaymentForm.hidden = false;
    if (shouldScroll) elements.challengePaymentForm.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
  };

  const renderChallenge = () => {
    if (!elements.challengeCalendar || !elements.challengeSummary) return;
    elements.challengeCalendar.replaceChildren();
    const today = localDateKey();
    const historyHost=document.getElementById('walletChallengeHistory');
    if(historyHost){
      historyHost.replaceChildren();
      if(challengeHistory.length){
        const title=document.createElement('h5');title.textContent='Recent challenge goals';historyHost.append(title);
        for(const c of challengeHistory){
          const row=document.createElement('p');
          const progress=Number(c.covered||0);
          const status=c.challenge_status==='cancelled'?'Cancelled':progress===Number(c.period_days)?'Goal reached':
            c.challenge_status==='active'&&!challengePeriodEnded(c,today)?'Active':'Ended';
          row.textContent=`${c.start_date} to ${c.end_date} · ${status} · ${progress}/${c.period_days} covered · ${money(progress*Number(c.daily_amount_kes))} verified of ${money(Number(c.period_days)*Number(c.daily_amount_kes))}`;
          historyHost.append(row);
        }
      }
    }
    if (!currentChallenge) {
      if (elements.challengePaymentForm) elements.challengePaymentForm.hidden = true;
      elements.challengeSummary.textContent = currentUser
        ? 'Create a challenge to display the calendar.'
        : 'Log in to create and track a daily saving challenge.';
      return;
    }
    const paymentByDate = new Map((currentChallenge.days || []).map(request=>[request.challenge_date,request]));
    const periodEnded = challengePeriodEnded(currentChallenge,today);
    let covered = 0;
    let pending = 0;
    let missed = 0;
    const payableDates = [];
    for (let index = 0; index < Number(currentChallenge.period_days); index += 1) {
      const key = addDays(currentChallenge.start_date, index);
      const payment = paymentByDate.get(key);
      let state = 'upcoming';
      let label = money(currentChallenge.daily_amount_kes);
      if (payment?.request_status === 'confirmed') {
        state = 'covered';
        label = 'Covered';
        covered += 1;
      } else if (payment?.request_status === 'pending') {
        state = 'pending';
        label = 'Pending';
        pending += 1;
      } else if (key < today) {
        state = 'missed';
        label = `− ${money(currentChallenge.daily_amount_kes)}`;
        missed += 1;
      } else if (key === today) {
        state = 'due';
        label = `Pay ${money(currentChallenge.daily_amount_kes)}`;
      }
      const canPay = (state === 'missed' || state === 'due') && payment?.request_status !== 'pending';
      if (canPay) payableDates.push(key);
      const button = document.createElement('button');
      button.type = 'button';
      button.className = `wallet-calendar-day is-${state}${canPay ? ' can-pay' : ''}`;
      button.dataset.walletChallengeDate = key;
      button.disabled = !canPay;
      const day = document.createElement('strong');
      day.textContent = String(dateFromKey(key).getDate());
      const dateLabel = document.createElement('small');
      dateLabel.textContent = new Intl.DateTimeFormat('en-KE', { month: 'short', weekday: 'short', timeZone: 'Africa/Nairobi' }).format(dateFromKey(key));
      const stateLabel = document.createElement('b');
      stateLabel.textContent = label;
      button.append(day, dateLabel, stateLabel);
      elements.challengeCalendar.append(button);
    }
    const endedLabel = periodEnded ? 'Challenge period ended. Missed days can still be covered before starting a new challenge. ' : '';
    elements.challengeSummary.textContent = endedLabel + `${money(currentChallenge.daily_amount_kes)} daily for ${currentChallenge.period_days} days · Covered: ${covered} · Pending: ${pending} · Missed: ${missed} (${money(missed * Number(currentChallenge.daily_amount_kes))} of target not saved; not a debt)`;
    const selectedKey = document.getElementById('walletSelectedChallengeKey')?.value;
    const defaultKey = payableDates.includes(today) ? today : payableDates[0];
    if (defaultKey) {
      selectChallengeDate(payableDates.includes(selectedKey) ? selectedKey : defaultKey);
    } else if (elements.challengePaymentForm) {
      elements.challengePaymentForm.hidden = true;
    }
  };

  const resetWalletForms=()=>{
    [elements.savingForm,elements.challengeForm,elements.challengePaymentForm,elements.pinForm,elements.withdrawalForm].forEach(form=>form?.reset());
    if(elements.pinForm)elements.pinForm.hidden=true;
    if(elements.withdrawalForm)elements.withdrawalForm.hidden=true;
    withdrawalOtp=null;withdrawalQuote=null;++withdrawalQuoteVersion;
    const feeHost=document.getElementById('walletWithdrawalFeeQuote');if(feeHost)feeHost.textContent='Enter an amount to see its withdrawal charge and total wallet debit.';
    if(elements.withdrawalOtpForm){elements.withdrawalOtpForm.reset();elements.withdrawalOtpForm.hidden=true;}
    if(elements.withdrawalOtpSummary)elements.withdrawalOtpSummary.textContent='';
    setMessage(elements.withdrawalOtpStatus);
    if(elements.withdrawalForm)delete elements.withdrawalForm.dataset.requestId;
    if(elements.statementKind)elements.statementKind.value='general';
    if(elements.statementFrom)elements.statementFrom.value='';
    if(elements.statementTo)elements.statementTo.value='';
    const start=document.getElementById('walletChallengeStart');if(start)start.value=localDateKey();
    [elements.savingStatus,elements.challengeStatus,elements.challengePaymentStatus,elements.pinFormStatus,elements.withdrawalStatus,elements.statementStatus].forEach(e=>setMessage(e));
  };
  const renderStatementHistory=()=>{
    const host=elements.statementHistory;if(!host)return;
    host.replaceChildren();
    const heading=document.createElement('h5');heading.textContent='Previously requested statements';host.append(heading);
    if(!statementHistory.length){const msg=document.createElement('p');msg.textContent=currentUser?'No saved statement requests yet.':'Sign in to view previous statements.';host.append(msg);return;}
    for(const record of statementHistory){
      const row=document.createElement('div');row.className='wallet-statement-preview-row';
      const info=document.createElement('div');const title=document.createElement('strong');title.textContent=statementKindLabel(record.statement_kind)+' · '+String(record.statement_format).toUpperCase()+' · '+(record.statement_from||'Account opening')+' to '+(record.statement_to||'Present');
      const detail=document.createElement('small');detail.textContent=kenyaDateTime(record.requested_at)+' · Prior fee '+money(record.fee_amount_kes);
      info.append(title,detail);
      const action=document.createElement('button');action.type='button';action.textContent='Recover without new fee';
      action.addEventListener('click',async()=>{
        if(!currentUser||statementBusy)return;
        const ownerId=currentUser.id;
        const context={ownerId,customer:currentUser.user_metadata?.full_name||currentUser.user_metadata?.name||currentUser.email||'LEOGO Customer',fromValue:record.statement_from||'',toValue:record.statement_to||'',kind:record.statement_kind||'general',feeAmount:Number(record.fee_amount_kes||0),issuedAt:record.requested_at};
        statementBusy=true;action.disabled=true;renderSummary();
        try{
          const rows=await fetchStatementSnapshot(record.id,ownerId);
          if(!rows.length)throw new Error('This older statement has no recoverable saved snapshot. Contact LEOGO customer care; no new fee was charged.');
          assertStatementOwner(ownerId);
          if(record.statement_format==='excel')downloadStatementExcel(rows,context);
          else await downloadStatementPdf(rows,null,context);
          if(currentUser?.id===ownerId)setMessage(elements.statementStatus,'Previous statement recovered. No new fee was charged.','success');
        }catch(error){if(currentUser?.id===ownerId)setMessage(elements.statementStatus,friendlyError(error),'error');}
        finally{statementBusy=false;action.disabled=false;renderSummary();}
      });
      row.append(info,action);host.append(row);
    }
  };
  const clearWallet = () => {
    walletReady=false;
    statementQuote=null;
    statementHistory=[];
    challengeHistory=[];
    challengeStreak=0;
    currentChallenge = null;
    depositRequests = [];
    ledgerEntries = [];
    loanApplications = [];
    withdrawalRequests = [];
    walletSettings = { maintenance_fee_kes: 100, reward_minimum_spend_kes: 500, reward_rate: 0.001, statement_fee_per_200_kes: 10 };
    walletDepositDestination = null;
    savingsChallengeDestination = null;
    walletSecurity = { pin_is_set: false, pin_locked_until: null };
    walletSummary = { balance: 0, withdrawable: 0, reserved: 0, total_saved: 0, points: 0, statement_transaction_count: 0, statement_download_fee: 0 };
    rewardCreditSources = new Map();
    if (elements.statementConsent) elements.statementConsent.checked = false;
    setBadge('SIGN IN REQUIRED');
    renderSummary();
    renderTransactions();
    renderStatementPreview();
    renderStatementHistory();
    renderChallenge();
    renderWithdrawals();
    renderPinSecurity();
    renderSavingsTill();
  };

  const loadWallet = async (user) => {
    if (!user?.id) {
      ++loadVersion;
      ++statementQuoteVersion;
      currentUser = null;
      resetWalletForms();
      clearWallet();
      return;
    }
    if(currentUser?.id!==user.id){
      ++statementQuoteVersion;
      currentUser=null;
      resetWalletForms();
      clearWallet();
    }
    currentUser = user;
    walletReady=false;
    statementQuote=null;
    renderSummary();
    const version = ++loadVersion;
    setBadge('LOADING SECURE DATA', 'loading');
    let accountResults;
    try {
      accountResults = await Promise.all([
      client.from('wallet_accounts').select('user_id,account_status,opened_at').eq('user_id', user.id).maybeSingle(),
      client.rpc('get_my_wallet_challenge_progress'),
      client.from('wallet_deposit_requests').select('*').eq('user_id', user.id).order('submitted_at', { ascending: false }).limit(200),
      client.from('wallet_ledger_entries').select('*').eq('user_id', user.id).order('created_at', { ascending: false }).limit(200),
      client.from('wallet_loan_applications').select('*').eq('user_id', user.id).order('submitted_at', { ascending: false }).limit(50),
      client.from('wallet_withdrawal_requests').select('*').eq('user_id', user.id).order('submitted_at', { ascending: false }).limit(50),
      client.from('wallet_settings').select('maintenance_fee_kes,reward_minimum_spend_kes,reward_rate,statement_fee_per_200_kes').eq('id', 1).single(),
      client.rpc('get_wallet_security_status'),
      client.rpc('get_my_wallet_summary'),
      client.from('wallet_statement_downloads').select('id,statement_format,statement_from,statement_to,requested_at,fee_amount_kes,statement_kind').eq('user_id',user.id).order('requested_at',{ascending:false}).limit(20)
      ]);
    } catch (error) {
      if (version === loadVersion && currentUser?.id === user.id) {
        clearWallet();
        setBadge('CONNECTION ERROR');
        setMessage(elements.savingStatus, friendlyError(error), 'error');
      }
      return;
    }
    const [accountsResult, challengesResult, depositsResult, ledgerResult, loansResult, withdrawalsResult, settingsResult, securityResult, summaryResult, historyResult] = accountResults;
    if (version !== loadVersion || currentUser?.id !== user.id) return;
    const error = [accountsResult, challengesResult, depositsResult, ledgerResult, loansResult, withdrawalsResult, settingsResult, securityResult, summaryResult].find((result) => result.error)?.error;
    if (error) {
      clearWallet();
      setBadge('CONNECTION ERROR');
      setMessage(elements.savingStatus, friendlyError(error), 'error');
      return;
    }
    if(!challengesResult.data?.success || !summaryResult.data?.success || !securityResult.data?.success){
      clearWallet();setBadge('CONNECTION ERROR');return;
    }
    const account = accountsResult.data;
    challengeHistory=challengesResult.data.challenges||[];
    challengeStreak=Number(challengesResult.data.streak||0);
    const activeChallenges = challengeHistory.filter((challenge) => challenge.challenge_status === 'active');
    const today = localDateKey();
    // Prioritize an in-period goal, while preserving existing catch-up behavior for expired rows.
    currentChallenge = activeChallenges.find((challenge) => !challengePeriodEnded(challenge,today)) || activeChallenges[0] || null;
    depositRequests = depositsResult.data || [];
    ledgerEntries = ledgerResult.data || [];
    loanApplications = loansResult.data || [];
    withdrawalRequests = withdrawalsResult.data || [];
    walletSettings = settingsResult.data || walletSettings;
    if (window.leogoPayments) {
      let paymentDestinations;
      try {
        paymentDestinations = await Promise.all([
        window.leogoPayments.getDestination('wallet_sacco_deposits', { force: true }),
        window.leogoPayments.getDestination('savings_challenge', { force: true })
        ]);
      } catch (error) {
        paymentDestinations = [{ error }, { error }];
      }
      const [depositDestinationResult, challengeDestinationResult] = paymentDestinations;
      if (version !== loadVersion || currentUser?.id !== user.id) return;
      walletDepositDestination = depositDestinationResult.error ? null : depositDestinationResult.data;
      savingsChallengeDestination = challengeDestinationResult.error ? null : challengeDestinationResult.data;
    }
    // Source labels are display-only. Failures never block saving/withdrawal history.
    try{
      const rewardResult=await client.from('wallet_shopping_rewards')
        .select('id,credit_source').eq('user_id',user.id)
        .order('credited_at',{ascending:false}).limit(1000);
      if(version!==loadVersion||currentUser?.id!==user.id)return;
      if(!rewardResult.error)rewardCreditSources=new Map((rewardResult.data||[]).map(row=>[row.id,row.credit_source]));
    }catch(_){if(version!==loadVersion||currentUser?.id!==user.id)return;}
    statementHistory=historyResult.error?[]:(historyResult.data||[]);
    walletReady=true;
    walletSecurity = securityResult.data?.success ? securityResult.data : { pin_is_set: false, pin_locked_until: null };
    walletSummary = summaryResult.data?.success ? summaryResult.data : walletSummary;
    setBadge(account?.account_status === 'frozen' ? 'ACCOUNT FROZEN' : 'LIVE & SECURE', account?.account_status === 'frozen' ? '' : 'live');
    renderSummary();
    renderTransactions();
    renderStatementPreview();
    renderStatementHistory();
    renderChallenge();
    renderWithdrawals();
    renderPinSecurity();
    renderSavingsTill();
    await refreshStatementQuote();
  };

  elements.savingForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !walletReady || !elements.savingForm.reportValidity()) return;
    runOnce(elements.savingForm, async () => {
      const operationOwner=currentUser.id;
      if (!destinationNumber(walletDepositDestination) || (walletDepositDestination?.account_type==='mpesa_paybill'&&!walletDepositDestination.account_number)) {
        setMessage(elements.savingStatus, 'Wallet deposits are temporarily unavailable because Admin has not assigned an active payment account.', 'error');
        return;
      }
      const amount = Number(document.getElementById('walletSavingAmount')?.value || 0);
      const reference = document.getElementById('walletSavingReference')?.value.trim();
      const paid = document.getElementById('walletSavingPaid')?.checked;
      if (!paid) {
        setMessage(elements.savingStatus, 'Confirm that you have paid before submitting.', 'error');
        return;
      }
      setMessage(elements.savingStatus, 'Submitting your saving for secure verification…');
      const { error } = await client.rpc('submit_wallet_deposit', {
        p_amount_kes: amount,
        p_payment_reference: reference
      });
      if(currentUser?.id!==operationOwner)return;
      if (error) {
        setMessage(elements.savingStatus, friendlyError(error), 'error');
        return;
      }
      elements.savingForm.reset();
      setMessage(elements.savingStatus, 'Saving submitted. It will increase your available balance only after Admin/SACCO confirmation.', 'success');
      await loadWallet(currentUser);
    });
  });

  elements.challengeForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !walletReady || !elements.challengeForm.reportValidity()) return;
    runOnce(elements.challengeForm, async () => {
      const operationOwner=currentUser.id;
      const amount = Number(document.getElementById('walletChallengeAmount')?.value || 0);
      const startDate = document.getElementById('walletChallengeStart')?.value;
      const days = Number(document.getElementById('walletChallengeDays')?.value || 0);
      setMessage(elements.challengeStatus, 'Creating your secure saving challenge…');
      const { error } = await client.rpc('start_wallet_challenge', {
        p_daily_amount_kes: amount,
        p_start_date: startDate,
        p_period_days: days
      });
      if(currentUser?.id!==operationOwner)return;
      if (error) {
        setMessage(elements.challengeStatus, friendlyError(error), 'error');
        return;
      }
      setMessage(elements.challengeStatus, 'Challenge created. Today and missed dates can be covered from the calendar.', 'success');
      await loadWallet(currentUser);
    });
  });

  elements.challengeCalendar?.addEventListener('click', (event) => {
    const day = event.target.closest('[data-wallet-challenge-date]');
    if (!day || day.disabled || !currentChallenge) return;
    selectChallengeDate(day.dataset.walletChallengeDate, true);
  });

  elements.copySavingsTill?.addEventListener('click', async () => {
    const till = destinationNumber(savingsChallengeDestination);
    if (!till) return;
    try {
      await navigator.clipboard.writeText(till);
      elements.copySavingsTill.textContent = 'Copied';
      window.setTimeout(() => { elements.copySavingsTill.textContent = 'Copy Till'; }, 1600);
    } catch {
      setMessage(elements.challengePaymentStatus, `Till number: ${till}. Press and hold the number to copy it.`, 'error');
    }
  });

  elements.copyDepositPayment?.addEventListener('click', async () => {
    const number = destinationNumber(walletDepositDestination);
    if (!number) return;
    try {
      await navigator.clipboard.writeText(number);
      elements.copyDepositPayment.textContent = 'Copied';
      window.setTimeout(() => { elements.copyDepositPayment.textContent = 'Copy'; }, 1600);
    } catch {
      setMessage(elements.savingStatus, `Payment number: ${number}. Press and hold the number to copy it.`, 'error');
    }
  });

  elements.challengePaymentForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !walletReady || !currentChallenge || !elements.challengePaymentForm.reportValidity()) return;
    runOnce(elements.challengePaymentForm, async () => {
      const operationOwner=currentUser.id;
      if (!destinationNumber(savingsChallengeDestination) || (savingsChallengeDestination?.account_type==='mpesa_paybill'&&!savingsChallengeDestination.account_number)) {
        setMessage(elements.challengePaymentStatus, 'Savings Challenge payments are temporarily unavailable because Admin has not assigned an active payment account.', 'error');
        return;
      }
      const challengeDate = document.getElementById('walletSelectedChallengeKey')?.value;
      const reference = document.getElementById('walletChallengePaymentReference')?.value.trim();
      const paid = document.getElementById('walletChallengePaymentPaid')?.checked;
      if (!paid) {
        setMessage(elements.challengePaymentStatus, 'Confirm that you paid this challenge amount.', 'error');
        return;
      }
      setMessage(elements.challengePaymentStatus, 'Submitting this challenge day for verification…');
      const { error } = await client.rpc('submit_wallet_challenge_payment', {
        p_challenge_id: currentChallenge.id,
        p_challenge_date: challengeDate,
        p_payment_reference: reference
      });
      if(currentUser?.id!==operationOwner)return;
      if (error) {
        setMessage(elements.challengePaymentStatus, friendlyError(error), 'error');
        return;
      }
      document.getElementById('walletChallengePaymentReference').value = '';
      document.getElementById('walletChallengePaymentPaid').checked = false;
      setMessage(elements.challengePaymentStatus, 'Day saving submitted. The date will turn green after Admin/SACCO confirmation.', 'success');
      await loadWallet(currentUser);
    });
  });

  elements.loanForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !walletReady || !elements.loanForm.reportValidity()) return;
    runOnce(elements.loanForm, async () => {
      const operationOwner=currentUser.id;
      const amount = Number(document.getElementById('walletLoanAmount')?.value || 0);
      const purpose = document.getElementById('walletLoanPurpose')?.value.trim();
      const consent = document.getElementById('walletLoanConsent')?.checked;
      if (!consent) {
        setMessage(elements.loanStatus, 'Accept the review conditions before submitting.', 'error');
        return;
      }
      setMessage(elements.loanStatus, 'Submitting your application with a verified saving-history snapshot…');
      const { error } = await client.rpc('submit_wallet_loan_application', {
        p_requested_amount_kes: amount,
        p_purpose: purpose,
        p_consent_accepted: true
      });
      if(currentUser?.id!==operationOwner)return;
      if (error) {
        setMessage(elements.loanStatus, friendlyError(error), 'error');
        return;
      }
      elements.loanForm.reset();
      setMessage(elements.loanStatus, 'Application submitted for Admin and authorized SACCO-partner review. This is not a loan approval.', 'success');
      await loadWallet(currentUser);
    });
  });

  elements.pinToggle?.addEventListener('click', () => {
    if (!currentUser) {
      document.querySelector('[data-customer-view="auth"]')?.click();
      return;
    }
    elements.pinForm.hidden = !elements.pinForm.hidden;
    setMessage(elements.pinFormStatus);
    if (!elements.pinForm.hidden) {
      const firstInput = walletSecurity.pin_is_set
        ? document.getElementById('walletCurrentPin')
        : document.getElementById('walletNewPin');
      firstInput?.focus();
    }
  });

  elements.pinForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !walletReady || !elements.pinForm.reportValidity()) return;
    runOnce(elements.pinForm, async () => {
      const operationOwner=currentUser.id;
      const currentPin = document.getElementById('walletCurrentPin')?.value || null;
      const newPin = document.getElementById('walletNewPin')?.value || '';
      const confirmPin = document.getElementById('walletConfirmPin')?.value || '';
      if (walletSecurity.pin_is_set && !currentPin) {
        setMessage(elements.pinFormStatus, 'Enter your current PIN before changing it.', 'error');
        return;
      }
      if (newPin !== confirmPin) {
        setMessage(elements.pinFormStatus, 'The new PIN and confirmation do not match.', 'error');
        return;
      }
      setMessage(elements.pinFormStatus, 'Saving your encrypted withdrawal PIN…');
      const { data, error } = await client.rpc('set_wallet_withdrawal_pin', {
        p_new_pin: newPin,
        p_current_pin: currentPin
      });
      if(currentUser?.id!==operationOwner)return;
      if (error) {
        setMessage(elements.pinFormStatus, friendlyError(error), 'error');
        return;
      }
      if (!data?.success) {
        elements.pinForm.reset();
        if(data?.code==='pin_locked')await loadWallet(currentUser);
        setMessage(elements.pinFormStatus, walletCodeMessage(data?.code), 'error');
        return;
      }
      elements.pinForm.reset();
      setMessage(elements.pinFormStatus, walletSecurity.pin_is_set ? 'Withdrawal PIN changed securely.' : 'Withdrawal PIN created securely.', 'success');
      await loadWallet(currentUser);
      elements.pinForm.hidden = true;
    });
  });

  const clearWithdrawalOtp = () => {
    withdrawalOtp=null;
    elements.withdrawalOtpForm?.reset();
    if(elements.withdrawalOtpForm)elements.withdrawalOtpForm.hidden=true;
    if(elements.withdrawalOtpSummary)elements.withdrawalOtpSummary.textContent='';
    setMessage(elements.withdrawalOtpStatus);
  };
  const withdrawalCompleted = async (ownerId) => {
    if(currentUser?.id!==ownerId)return;
    try{localStorage.removeItem('leogo-wallet-withdrawal-v2:'+ownerId);}catch(_){}
    clearWithdrawalOtp();
    elements.withdrawalForm.reset();
    withdrawalQuote=null;++withdrawalQuoteVersion;const feeHost=document.getElementById('walletWithdrawalFeeQuote');if(feeHost)feeHost.textContent='Enter an amount to see its withdrawal charge and total wallet debit.';
    delete elements.withdrawalForm.dataset.requestId;
    elements.withdrawalForm.hidden=false;
    setMessage(elements.withdrawalStatus,'Withdrawal authorized and requested. Check your verified email and in-app notifications. Admin/Staff will verify your identity and payout details; an SMS confirms approval, not actual payout.','success');
    await loadWallet(currentUser);
  };
  elements.withdrawalToggle?.addEventListener('click', () => {
    if (!currentUser) {
      document.querySelector('[data-customer-view="auth"]')?.click();
      return;
    }
    if(elements.withdrawalForm?.dataset.submitting==='true'||elements.withdrawalOtpForm?.dataset.submitting==='true')return;
    if (!walletSecurity.pin_is_set) {
      elements.pinForm.hidden = false;
      setMessage(elements.pinFormStatus, 'Create your withdrawal PIN before opening the withdrawal form.');
      document.getElementById('walletNewPin')?.focus();
      return;
    }
    const open=!elements.withdrawalForm.hidden||!elements.withdrawalOtpForm.hidden;
    clearWithdrawalOtp();
    elements.withdrawalForm.hidden = open;
    elements.withdrawalToggle.textContent = open ? 'Request Withdrawal' : 'Close Withdrawal Form';
    document.getElementById('walletWithdrawalPin').value='';
    setMessage(elements.withdrawalStatus);
    if(!open)document.getElementById('walletWithdrawalAmount')?.focus();
  });

  const refreshWithdrawalQuote=async()=>{
    const host=document.getElementById('walletWithdrawalFeeQuote'),amount=Number(document.getElementById('walletWithdrawalAmount')?.value||0);
    const ownerId=currentUser?.id,version=++withdrawalQuoteVersion;
    withdrawalQuote=null;
    const consent=document.getElementById('walletWithdrawalConsent');if(consent)consent.checked=false;
    if(!host)return;
    if(!ownerId||!Number.isFinite(amount)||amount<=0){host.textContent='Enter an amount to see its withdrawal charge and total wallet debit.';return;}
    host.textContent='Calculating withdrawal transaction charge…';
    try{
      const {data,error}=await client.rpc('get_wallet_withdrawal_fee_quote',{p_amount:amount});
      if(currentUser?.id!==ownerId||version!==withdrawalQuoteVersion||Number(document.getElementById('walletWithdrawalAmount')?.value)!==amount)return;
      if(error||!data?.success){host.textContent=walletCodeMessage(data?.code||'withdrawal_tariff_unavailable');return;}
      const fee=Number(data.fee),total=Number(data.total);
      if(!Number.isFinite(fee)||fee<0||!Number.isFinite(total)||Math.abs(total-(amount+fee))>0.001){host.textContent=walletCodeMessage('withdrawal_tariff_unavailable');return;}
      withdrawalQuote={ownerId,amount,fee,total};
      host.textContent='Payout: '+money(amount)+' · Transaction charge: '+money(fee)+' · Total wallet debit: '+money(total);
    }catch(_){if(version===withdrawalQuoteVersion&&currentUser?.id===ownerId)host.textContent=walletCodeMessage('withdrawal_tariff_unavailable');}
  };
  document.getElementById('walletWithdrawalAmount')?.addEventListener('input',refreshWithdrawalQuote);

  elements.withdrawalForm?.addEventListener('submit', (event) => {
    event.preventDefault();
    if (!currentUser || !walletReady || !elements.withdrawalForm.reportValidity()) return;
    runOnce(elements.withdrawalForm, async () => {
      const amount = Number(document.getElementById('walletWithdrawalAmount')?.value || 0);
      const method = document.getElementById('walletSettlementMethod')?.value;
      const accountName = document.getElementById('walletSettlementName')?.value.trim();
      const accountNumber = document.getElementById('walletSettlementNumber')?.value.trim();
      const pinField=document.getElementById('walletWithdrawalPin');
      const pin = pinField?.value;
      const consent = document.getElementById('walletWithdrawalConsent')?.checked;
      if (!consent) {
        setMessage(elements.withdrawalStatus, 'Confirm the payout details and independent callback requirement before continuing.', 'error');
        return;
      }
      if(!withdrawalQuote||withdrawalQuote.ownerId!==currentUser.id||withdrawalQuote.amount!==amount){await refreshWithdrawalQuote();setMessage(elements.withdrawalStatus,'Review the current withdrawal fee and tick the confirmation box before continuing.','error');return;}
      const acceptedQuote=withdrawalQuote;
      if (acceptedQuote.total > calculateTotals().withdrawable) {
        setMessage(elements.withdrawalStatus, 'The payout amount plus transaction charge exceeds your verified available balance.', 'error');
        return;
      }
      const ownerId=currentUser.id;
      const retryKey='leogo-wallet-withdrawal-v2:'+ownerId;
      let cachedId=null;try{cachedId=localStorage.getItem(retryKey);}catch(_){}
      const requestId=cachedId||elements.withdrawalForm.dataset.requestId||crypto.randomUUID();
      elements.withdrawalForm.dataset.requestId=requestId;
      try{localStorage.setItem(retryKey,requestId);}catch(_){}
      setMessage(elements.withdrawalStatus,'Verifying PIN and requesting an SMS code…');
      pinField.value='';
      try {
        const {data,error}=await client.functions.invoke('wallet-withdrawal-otp',{body:{amount,method,account_name:accountName,account_number:accountNumber,request_id:requestId,pin,expected_fee:acceptedQuote.fee}});
        if(currentUser?.id!==ownerId)return;
        if(error){setMessage(elements.withdrawalStatus,walletCodeMessage('otp_delivery_unavailable'),'error');return;}
        if(!data?.success){
          if(data?.code==='request_details_changed'){
            try{localStorage.removeItem(retryKey);}catch(_){}
            delete elements.withdrawalForm.dataset.requestId;
            await loadWallet(currentUser);
          }else if(data?.code==='pin_locked')await loadWallet(currentUser);
          else if(data?.code==='withdrawal_fee_changed'||data?.code==='withdrawal_fee_quote_required')await refreshWithdrawalQuote();
          setMessage(elements.withdrawalStatus,walletCodeMessage(data?.code),'error');return;
        }
        if(data.code==='already_submitted'){await withdrawalCompleted(ownerId);return;}
        if(data.code!=='otp_sent'||!data.challenge_id){setMessage(elements.withdrawalStatus,walletCodeMessage('otp_delivery_unavailable'),'error');return;}
        withdrawalOtp={ownerId,challengeId:data.challenge_id};
        elements.withdrawalForm.hidden=true;
        elements.withdrawalOtpForm.hidden=false;
        elements.withdrawalOtpSummary.textContent=money(amount)+' to '+method.toUpperCase()+' account ending '+accountNumber.slice(-4)+'. Transaction charge '+money(acceptedQuote.fee)+'; total wallet debit '+money(acceptedQuote.total)+'. SMS sent to your verified mobile number ending '+data.phone_last4+'.';
        setMessage(elements.withdrawalOtpStatus,'Enter the six-digit code within five minutes.'); 
        document.getElementById('walletWithdrawalOtpCode')?.focus();
      }catch(_){if(currentUser?.id===ownerId)setMessage(elements.withdrawalStatus,walletCodeMessage('otp_delivery_unavailable'),'error');}
    });
  });
  document.getElementById('walletWithdrawalOtpRestart')?.addEventListener('click',()=>{
    if(elements.withdrawalOtpForm.dataset.submitting==='true')return;
    clearWithdrawalOtp();
    elements.withdrawalForm.hidden=false;
    setMessage(elements.withdrawalStatus,'Enter your PIN to request a fresh code. The earlier code expires when a new one is issued.');
    document.getElementById('walletWithdrawalPin')?.focus();
  });
  elements.withdrawalOtpForm?.addEventListener('submit',event=>{
    event.preventDefault();
    if(!currentUser||!walletReady||!withdrawalOtp||withdrawalOtp.ownerId!==currentUser.id||!elements.withdrawalOtpForm.reportValidity())return;
    runOnce(elements.withdrawalOtpForm,async()=>{
      const {ownerId,challengeId}=withdrawalOtp;
      const field=document.getElementById('walletWithdrawalOtpCode');
      const code=field.value;
      field.value='';
      setMessage(elements.withdrawalOtpStatus,'Authorizing your withdrawal…');
      try{
        const {data,error}=await client.rpc('confirm_wallet_withdrawal_otp',{p_challenge:challengeId,p_code:code});
        if(currentUser?.id!==ownerId||withdrawalOtp?.challengeId!==challengeId)return;
        if(error){setMessage(elements.withdrawalOtpStatus,'Authorization could not be confirmed. Retry the same code or check withdrawal history before starting again.','error');return;}
        if(!data?.success){setMessage(elements.withdrawalOtpStatus,walletCodeMessage(data?.code),'error');return;}
        await withdrawalCompleted(ownerId);
      }catch(_){if(currentUser?.id===ownerId)setMessage(elements.withdrawalOtpStatus,'Authorization could not be confirmed. Check withdrawal history or retry.','error');}
    });
  });

  const assertStatementOwner=(ownerId)=>{
    if(currentUser?.id!==ownerId)throw new Error('Wallet session changed. Sign in and retry.');
  };
  const fetchStatementSnapshot = async (downloadId,ownerId) => {
    const entries=[];
    const pageSize=500;
    for(let offset=0;;offset+=pageSize){
      assertStatementOwner(ownerId);
      const {data,error}=await client.rpc('get_wallet_statement_snapshot_page',{p_download_id:downloadId,p_offset:offset,p_limit:pageSize});
      assertStatementOwner(ownerId);
      if(error)throw error;
      if(!data?.success)throw new Error(walletCodeMessage(data?.code));
      const rows=data.records||[];
      entries.push(...rows);
      if(rows.length<pageSize)break;
    }
    return entries;
  };

  let statementQuoteVersion = 0;
  const statementKindLabel=kind=>({cash:'Savings & Withdrawal Statement',voucher:'Shopping Voucher & Loyalty Statement',general:'General Wallet Statement'}[kind]||'General Wallet Statement');
  const statementPeriod=()=>({fromValue:elements.statementFrom?.value||'',toValue:elements.statementTo?.value||'',kind:elements.statementKind?.value||'general'});
  const refreshStatementQuote = async () => {
    if(!currentUser||!walletReady)return;
    const ownerId=currentUser.id;
    const period=statementPeriod();
    const version=++statementQuoteVersion;
    statementQuote=null;
    if(elements.statementConsent)elements.statementConsent.checked=false;
    renderSummary();
    if(elements.statementTransactionCount)elements.statementTransactionCount.textContent='Calculating…';
    if(elements.statementFee)elements.statementFee.textContent='Calculating…';
    try{
      const {data,error}=await client.rpc('get_wallet_statement_quote_v3',{p_statement_from:period.fromValue||null,p_statement_to:period.toValue||null,p_statement_kind:period.kind});
      if(version!==statementQuoteVersion||currentUser?.id!==ownerId)return;
      if(error||!data?.success)throw error||new Error(walletCodeMessage(data?.code));
      statementQuote={ownerId,...period,count:Number(data.transaction_count||0),visibleCount:Number(data.visible_transaction_count??data.transaction_count??0),fee:Number(data.fee_amount_kes||0)};
      setMessage(elements.statementStatus);
    }catch(error){
      if(version!==statementQuoteVersion||currentUser?.id!==ownerId)return;
      setMessage(elements.statementStatus,friendlyError(error),'error');
    }
    renderSummary();
  };

  const statementData = (statementEntries,period=null) => {
    const kind=period?.kind||document.getElementById('walletStatementKind')?.value||'general';
    const fromValue=period?period.fromValue:document.getElementById('walletStatementFrom')?.value;
    const toValue=period?period.toValue:document.getElementById('walletStatementTo')?.value;
    const fromDate=fromValue?new Date(`${fromValue}T00:00:00+03:00`):null;
    const toDate=toValue?new Date(`${toValue}T23:59:59.999+03:00`):null;
    if(fromDate&&toDate&&fromDate>toDate)throw new Error('Statement start date must precede end date.');
    const all=[...statementEntries].sort((a,b)=>
      new Date(a.created_at)-new Date(b.created_at)||String(a.id).localeCompare(String(b.id)));
    let cash=0,rewards=0,openingCash=0,openingRewards=0;
    const rows=[];
    for(const entry of all){
      const date=new Date(entry.created_at);
      const value=(entry.direction==='credit'?1:-1)*Number(entry.amount_kes||0);
      const reward=rewardLedgerTypes.has(entry.entry_type);
      if((kind==='voucher'&&!reward)||(kind==='cash'&&reward))continue;
      if(fromDate&&date<fromDate){
        if(reward)rewards+=value;else cash+=value;
        openingCash=cash;openingRewards=rewards;
        continue;
      }
      if(toDate&&date>toDate)continue;
      if(reward)rewards+=value;else cash+=value;
      rows.push({
        ...entry,statement_label:rewardSourceLabel(entry),
        cash_credit:!reward&&value>0?value:0,
        cash_debit:!reward&&value<0?-value:0,
        rewards_credit:reward&&value>0?value:0,
        rewards_debit:reward&&value<0?-value:0,
        running_cash_balance:Math.round(cash*100)/100,
        running_rewards_balance:Math.round(rewards*100)/100
      });
    }
    return {kind,rows,openingCash,openingRewards,closingCash:cash,closingRewards:rewards,fromValue,toValue,feeAmount:period?.feeAmount??null,issuedAt:period?.issuedAt||null};
  };

  const renderStatementPreview = () => {
    const host=document.getElementById('walletStatementPreview');
    if(!host)return;
    host.replaceChildren();
    if(!currentUser){host.textContent='Sign in to view your statement.';return;}
    let statement;
    try{statement=statementData(ledgerEntries);}
    catch(error){host.textContent=error?.message||'Choose valid statement dates.';return;}
    const rows=statement.rows.slice(-20).reverse();
    if(!rows.length){host.textContent='No entries in the recent preview for these dates. The quoted download covers the full selected period.';return;}
    const heading=document.createElement('p');
    heading.textContent=(statement.kind!=='voucher'?'Current verified savings cash: '+money(walletSummary.cash_balance??walletSummary.balance):'')+(statement.kind==='general'?' · ':'')+(statement.kind!=='cash'?'Current loyalty & Shopping Vouchers: '+Number(walletSummary.points||0).toFixed(2)+' points':'');
    host.append(heading);
    for(const entry of rows){
      const row=document.createElement('div');
      row.className='wallet-statement-preview-row';
      const info=document.createElement('div');
      const title=document.createElement('strong');
      title.textContent=entry.statement_label||prettyStatus(entry.entry_type);
      const when=document.createElement('small');
      when.textContent=kenyaDateTime(entry.created_at);
      info.append(title,when);
      const value=document.createElement('div');
      const isReward=rewardLedgerTypes.has(entry.entry_type);
      const change=(entry.direction==='credit'?'+':'−')+
        Number(entry.amount_kes).toFixed(2)+(isReward?' points':' KSh');
      const amount=document.createElement('strong');
      amount.textContent=change;
      const balance=document.createElement('small');
      balance.textContent=isReward
        ?'Non-withdrawable loyalty / voucher movement'
        :'Verified savings cash movement';
      value.append(amount,balance);
      row.append(info,value);
      host.append(row);
    }
    const note=document.createElement('small');
    note.textContent='Preview shows up to 20 entries from your latest 200 records. Account totals above are current; download Excel/PDF for full-period running balances.';
    host.append(note);
  };

  const saveDownload = (blob, filename) => {
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = filename;
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  };

  const xmlEscape = (value) => String(value ?? '')
    .replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;').replaceAll("'", '&apos;');

  const downloadStatementExcel = (statementEntries,context) => {
    assertStatementOwner(context.ownerId);
    const statement=statementData(statementEntries,context);
    if(!statement.rows.length)throw new Error('There are no confirmed wallet transactions in the selected period.');
    const customer=context.customer;
    const cols=['Date','Type','Description / source','Reference',...(statement.kind!=='voucher'?['Cash credit (KSh)','Cash debit (KSh)']:[]),...(statement.kind!=='cash'?['Rewards credit (points)','Rewards debit (points)']:[]),...(statement.kind!=='voucher'?['Cash balance (KSh)']:[]),...(statement.kind!=='cash'?['Loyalty + voucher balance (points)']:[])];
    const number=n=>`<Cell><Data ss:Type="Number">${Number(n||0)}</Data></Cell>`;
    const str=v=>`<Cell><Data ss:Type="String">${xmlEscape(v)}</Data></Cell>`;
    const rows=statement.rows.map(e=>`<Row>${[
      str(kenyaDateTime(e.created_at)),str(prettyStatus(e.entry_type)),
      str(e.statement_label),str(e.external_reference||''),
      ...(statement.kind!=='voucher'?[number(e.cash_credit),number(e.cash_debit)]:[]),...(statement.kind!=='cash'?[number(e.rewards_credit),number(e.rewards_debit)]:[]),...(statement.kind!=='voucher'?[number(e.running_cash_balance)]:[]),...(statement.kind!=='cash'?[number(e.running_rewards_balance)]:[])
    ].join('')}</Row>`).join('');
    const banner=v=>`<Row><Cell ss:MergeAcross="${cols.length-1}"><Data ss:Type="String">${xmlEscape(v)}</Data></Cell></Row>`;
    const workbook=`<?xml version="1.0"?><Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet"><Styles><Style ss:ID="Header"><Font ss:Bold="1"/><Interior ss:Color="#D9E7F7" ss:Pattern="Solid"/></Style></Styles><Worksheet ss:Name="Wallet Statement"><Table>${banner('LEOGO DIGITAL MARKET — '+statementKindLabel(statement.kind).toUpperCase())}${banner('Customer: '+customer)}${banner('Period: '+(statement.fromValue||'Account opening')+' to '+(statement.toValue||'Present'))}${statement.kind!=='voucher'?banner('Opening cash: '+money(statement.openingCash)+' | Closing cash: '+money(statement.closingCash)):''}${statement.kind!=='cash'?banner('Opening loyalty + vouchers: '+statement.openingRewards.toFixed(2)+' points | Closing: '+statement.closingRewards.toFixed(2)+' points')+banner('Loyalty points and vouchers share one non-withdrawable reward balance. 1 point = KSh 1 for eligible shopping.'):''}${statement.feeAmount!=null?banner('Statement fee: '+money(statement.feeAmount)+' charged to savings cash, not voucher points.'):''}`+
      `<Row ss:StyleID="Header">${cols.map(str).join('')}</Row>${rows}</Table></Worksheet></Workbook>`;
    saveDownload(new Blob([workbook],{type:'application/vnd.ms-excel;charset=utf-8'}),`LEOGO-${statement.kind}-Statement-${localDateKey()}.xls`);
  };

  const pdfEscape = (value) => String(value ?? '').replace(/[^\x20-\x7E]/g, '?').replaceAll('\\', '\\\\').replaceAll('(', '\\(').replaceAll(')', '\\)');

  const downloadStatementPdf = async (statementEntries, financialSnapshot,context) => {
    assertStatementOwner(context.ownerId);
    const statement=statementData(statementEntries,context);
    if(!statement.rows.length)throw new Error('There are no confirmed wallet transactions in the selected period.');
    const customer=context.customer;
    if(window.leogoWalletStatementPdf?.generate){
      const blob=await window.leogoWalletStatementPdf.generate({statement,customer,prettyStatus,kenyaDateTime,financialSnapshot});
      assertStatementOwner(context.ownerId);
      saveDownload(blob,`LEOGO-${statement.kind}-Statement-${localDateKey()}.pdf`);
      return;
    }
    const lines=[
      'LEOGO DIGITAL MARKET - '+statementKindLabel(statement.kind).toUpperCase(),
      'Customer: '+customer,
      'Period: '+(statement.fromValue||'Account opening')+' to '+(statement.toValue||'Present'),
      ...(statement.kind!=='voucher'?['Cash: '+money(statement.openingCash)+' opening; '+money(statement.closingCash)+' closing.']:[]),
      ...(statement.kind!=='cash'?['Loyalty + Shopping Voucher points: '+statement.openingRewards.toFixed(2)+' opening; '+statement.closingRewards.toFixed(2)+' closing.']:[]),
      ...(statement.feeAmount!=null?['Statement fee: '+money(statement.feeAmount)+' charged to savings cash.']:[]),
      'One non-withdrawable rewards balance. 1 point = KSh 1 for eligible shopping.',
      'Reward points NEVER increase withdrawable savings cash.',
      '',
      statement.kind==='voucher'?'DATE        TYPE                POINTS +/-  POINTS BAL':statement.kind==='cash'?'DATE        TYPE                CASH +/-    CASH BAL':'DATE        TYPE                CASH +/-   POINTS +/-   CASH BAL   POINTS BAL',
      '--------------------------------------------------------------------------'
    ];
    for(const entry of statement.rows){
      const date=new Intl.DateTimeFormat('en-KE',{dateStyle:'short',timeZone:'Africa/Nairobi'})
        .format(new Date(entry.created_at));
      const type=prettyStatus(entry.entry_type).slice(0,19).padEnd(19);
      const cashDelta=entry.cash_credit-entry.cash_debit;
      const rewardsDelta=entry.rewards_credit-entry.rewards_debit;
      const delta=(v)=>v===0?'-':(v>0?'+':'')+Number(v).toFixed(2);
      lines.push(date.padEnd(12)+type+' '+(statement.kind==='voucher'?delta(rewardsDelta).padStart(12)+' '+Number(entry.running_rewards_balance).toFixed(2).padStart(10):statement.kind==='cash'?delta(cashDelta).padStart(10)+' '+Number(entry.running_cash_balance).toFixed(2).padStart(10):delta(cashDelta).padStart(10)+' '+delta(rewardsDelta).padStart(12)+' '+Number(entry.running_cash_balance).toFixed(2).padStart(10)+' '+Number(entry.running_rewards_balance).toFixed(2).padStart(10)));
      lines.push('  '+String(entry.statement_label||entry.description||'').slice(0,76));
      if(entry.external_reference)lines.push('  Ref: '+String(entry.external_reference).slice(0,65));
    }
    const care = await window.leogoPublicContact?.forPrint() || {};
    lines.push('','Statement generated by LEOGO DIGITAL MARKET.',
      'Customer care: '+[care.phone,care.email].filter(Boolean).join(' | ')+(care.phone||care.email?'':'leogo.co.ke'));
    const pages=[];
    for(let i=0;i<lines.length;i+=48)pages.push(lines.slice(i,i+48));
    const objects=[];
    objects[1]='<< /Type /Catalog /Pages 2 0 R >>';
    const kids=pages.map((_,i)=>`${4+i*2} 0 R`).join(' ');
    objects[2]=`<< /Type /Pages /Kids [${kids}] /Count ${pages.length} >>`;
    objects[3]='<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>';
    pages.forEach((pageLines,index)=>{
      const number=4+index*2;
      const contentNumber=number+1;
      const stream=`BT /F1 9 Tf 42 800 Td ${pageLines.map((line,i)=>
        `${i?'0 -15 Td ':''}(${pdfEscape(line)}) Tj`).join(' ')} ET`;
      objects[number]=`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents ${contentNumber} 0 R >>`;
      objects[contentNumber]=`<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`;
    });
    let pdf='%PDF-1.4\n';
    const offsets=[0];
    for(let i=1;i<objects.length;i++){
      offsets[i]=pdf.length;
      pdf+=`${i} 0 obj\n${objects[i]}\nendobj\n`;
    }
    const xref=pdf.length;
    pdf+=`xref\n0 ${objects.length}\n0000000000 65535 f \n`;
    for(let i=1;i<objects.length;i++)pdf+=`${String(offsets[i]).padStart(10,'0')} 00000 n \n`;
    pdf+=`trailer\n<< /Size ${objects.length} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
    assertStatementOwner(context.ownerId);
    saveDownload(new Blob([pdf],{type:'application/pdf'}),`LEOGO-${statement.kind}-Statement-${localDateKey()}.pdf`);
  };

  const runStatementDownload = async (button, format) => {
    if(!currentUser||!walletReady||statementBusy)return;
    if(!elements.statementConsent?.checked){setMessage(elements.statementStatus,walletCodeMessage('consent_required'),'error');return;}
    const quote=statementQuote;
    const ownerId=currentUser.id;
    const period=statementPeriod();
    if(!quote||quote.ownerId!==ownerId||quote.fromValue!==period.fromValue||quote.toValue!==period.toValue||quote.kind!==period.kind){await refreshStatementQuote();return;}
    const context={...period,ownerId,customer:currentUser.user_metadata?.full_name||currentUser.user_metadata?.name||currentUser.email||'LEOGO Customer'};
    const retryKey='leogo-wallet-statement-v2:'+ownerId+':'+format+':'+period.fromValue+':'+period.toValue+(period.kind==='general'?'':':'+period.kind);
    let cachedId=null;try{cachedId=localStorage.getItem(retryKey);}catch(_){}
    const signature=format+'|'+ownerId+'|'+period.fromValue+'|'+period.toValue+'|'+period.kind;
    if(button.dataset.requestSignature!==signature)delete button.dataset.requestId;
    const requestId=cachedId||button.dataset.requestId||crypto.randomUUID();
    button.dataset.requestId=requestId;button.dataset.requestSignature=signature;
    try{localStorage.setItem(retryKey,requestId);}catch(_){}
    statementBusy=true;
    if(elements.statementKind)elements.statementKind.disabled=true;
    if(elements.statementFrom)elements.statementFrom.disabled=true;
    if(elements.statementTo)elements.statementTo.disabled=true;
    renderSummary();
    const originalText=button.textContent;button.textContent='Preparing…';
    let charged=false;
    try{
      setMessage(elements.statementStatus,'Confirming the authorized statement quote…');
      assertStatementOwner(ownerId);
      const {data,error}=await client.rpc('charge_wallet_statement_download_v3',{
        p_statement_format:format,p_consent_confirmed:true,p_client_request_id:requestId,
        p_statement_from:period.fromValue||null,p_statement_to:period.toValue||null,
        p_expected_user_id:ownerId,p_expected_count:quote.count,p_expected_fee:quote.fee,p_statement_kind:period.kind,p_expected_visible_count:quote.visibleCount
      });
      assertStatementOwner(ownerId);
      if(error)throw error;
      if(!data?.success){
        if(data?.code==='statement_quote_changed'){
          await refreshStatementQuote();
          setMessage(elements.statementStatus,walletCodeMessage(data.code),'error');return;
        }
        throw new Error(walletCodeMessage(data?.code));
      }
      charged=true;
      context.feeAmount=Number(data.fee_amount_kes||0);context.issuedAt=data.requested_at||null;
      const entries=await fetchStatementSnapshot(data.download_id,ownerId);
      const financialSnapshot=null;
      assertStatementOwner(ownerId);
      if(format==='excel')downloadStatementExcel(entries,context);
      else await downloadStatementPdf(entries,financialSnapshot,context);
      try{localStorage.removeItem(retryKey);}catch(_){}
      delete button.dataset.requestId;delete button.dataset.requestSignature;
      if(currentUser?.id===ownerId){
        elements.statementConsent.checked=false;
        await loadWallet(currentUser);
        if(currentUser?.id!==ownerId)return;
        setMessage(elements.statementStatus,format.toUpperCase()+' statement downloaded. '+(data.code==='already_charged'?'The previous charge was reused; no new deduction.':money(data.fee_amount_kes)+' was deducted.'),'success');
      }
    }catch(error){
      if(currentUser?.id===ownerId)setMessage(elements.statementStatus,charged?'Statement charge recorded. Retry the same statement type, format and dates to recover it without another deduction. '+friendlyError(error):friendlyError(error),'error');
    }finally{
      statementBusy=false;
      if(elements.statementKind)elements.statementKind.disabled=false;
      if(elements.statementFrom)elements.statementFrom.disabled=false;
      if(elements.statementTo)elements.statementTo.disabled=false;
      button.textContent=originalText;renderSummary();
    }
  };

  elements.statementConsent?.addEventListener('change', () => {
    setMessage(elements.statementStatus);
    renderSummary();
  });

  elements.statementKind?.addEventListener('change',()=>{renderStatementPreview();refreshStatementQuote();});
  elements.statementFrom?.addEventListener('change',()=>{renderStatementPreview();refreshStatementQuote();});
  elements.statementTo?.addEventListener('change',()=>{renderStatementPreview();refreshStatementQuote();});

  elements.downloadExcel?.addEventListener('click', () => {
    runStatementDownload(elements.downloadExcel, 'excel');
  });

  elements.downloadPdf?.addEventListener('click', () => {
    runStatementDownload(elements.downloadPdf, 'pdf');
  });

  const challengeStart = document.getElementById('walletChallengeStart');
  if (challengeStart) {
    const today = localDateKey();
    challengeStart.min = today;
    challengeStart.max = addDays(today, 30);
    if (!challengeStart.value) challengeStart.value = today;
  }

  // Customer wallet navigation only. Existing wallet forms, IDs and Supabase operations stay unchanged.
  const walletTabButtons = [...document.querySelectorAll('[data-wallet-tab]')];
  const walletTabPanels = [...document.querySelectorAll('[data-wallet-tab-panel]')];

  const selectWalletTab = (tabName, options = {}) => {
    const target = String(tabName || 'overview');
    const matchingButton = walletTabButtons.find((button) => button.dataset.walletTab === target);
    const matchingPanel = walletTabPanels.find((panel) => panel.dataset.walletTabPanel === target);
    if (!matchingButton || !matchingPanel) return;

    walletTabButtons.forEach((button) => {
      const selected = button === matchingButton;
      button.classList.toggle('active', selected);
      button.setAttribute('aria-selected', selected ? 'true' : 'false');
      button.tabIndex = selected ? 0 : -1;
    });

    walletTabPanels.forEach((panel) => {
      const selected = panel === matchingPanel;
      panel.classList.toggle('active', selected);
      panel.hidden = !selected;
    });

    if (options.focus) matchingButton.focus({ preventScroll: true });
    if (options.scroll) matchingPanel.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };

  walletTabButtons.forEach((button, index) => {
    button.addEventListener('click', () => selectWalletTab(button.dataset.walletTab));
    button.addEventListener('keydown', (event) => {
      if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return;
      event.preventDefault();
      let nextIndex = index;
      if (event.key === 'ArrowLeft') nextIndex = (index - 1 + walletTabButtons.length) % walletTabButtons.length;
      if (event.key === 'ArrowRight') nextIndex = (index + 1) % walletTabButtons.length;
      if (event.key === 'Home') nextIndex = 0;
      if (event.key === 'End') nextIndex = walletTabButtons.length - 1;
      selectWalletTab(walletTabButtons[nextIndex]?.dataset.walletTab, { focus: true });
    });
  });

  document.querySelectorAll('[data-wallet-tab-target]').forEach((button) => {
    button.addEventListener('click', () => selectWalletTab(button.dataset.walletTabTarget, { scroll: true }));
  });

  selectWalletTab('overview');

  document.addEventListener('leogo:authchange', (event) => loadWallet(event.detail?.user || null));
  window.addEventListener('leogo:walletrefresh', () => {
    if(currentUser)loadWallet(currentUser);
  });
  client.auth.getSession()
    .then(({ data, error }) => {
      if (error) throw error;
      return loadWallet(data?.session?.user || null);
    })
    .catch((error) => {
      ++loadVersion;
      currentUser = null;
      clearWallet();
      setBadge('CONNECTION ERROR');
      setMessage(elements.savingStatus, friendlyError(error), 'error');
    });
  clearWallet();
})();
