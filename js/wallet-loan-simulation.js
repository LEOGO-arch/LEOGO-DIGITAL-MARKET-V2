(() => {
  'use strict';

  const admin = Boolean(window.leogoAdminDb);
  const client = admin ? window.leogoAdminDb : window.leogoAuth?.client;
  if (!client) return;
  const products = {
    master: 'Master terms', savings_history: 'Saving-History Loan',
    asset_secured: 'Asset Loan', rent_advance: 'Rent Advance Loan'
  };
  let rentRequests;
  const staging = location.hostname === 'leogo-phase1-staging.vincentozzomondi1997.chatgpt.site';
  let panel, status, records, terms, editAgreement, launchControls, introduction, operatingState;
  let revision = 0;
  const repaymentIds = new Map();
  const format=window.leogoLoanAgreementFormat;

  const make = (tag, text) => {
    const node = document.createElement(tag);
    if (text !== undefined) node.textContent = text;
    return node;
  };
  const money = value => new Intl.NumberFormat('en-KE', { style: 'currency', currency: 'KES' }).format(value);
  const when = value => new Intl.DateTimeFormat('en-KE', {
    dateStyle: 'medium', timeStyle: 'short', timeZone: 'Africa/Nairobi'
  }).format(new Date(value));
  async function rpc(name, args) {
    const { data, error } = await client.rpc(name, args);
    if (error) throw new Error(error.message);
    return data;
  }
  function action(label, work) {
    const button = make('button', label);
    button.type = 'button';
    button.addEventListener('click', async () => {
      button.disabled = true;
      status.textContent = '';
      try { await work(); } catch (error) { status.textContent = error.message; }
      finally { button.disabled = false; }
    });
    return button;
  }
  function documentLines(record) {
    const s = record.snapshot, live=s.simulation_only===false;
    const lines = [
      live?'LEOGO Digital Market | Loan Agreement':'LEOGO Digital Market | Test Loan',
      live?'Lender: '+s.lender_name:'For testing only. No real funds or repayment obligation.',
      'Reference: ' + s.loan_reference,
      'Product: ' + (products[s.loan_type] || s.loan_type),
      'Customer: ' + s.customer_name,
      'Contact: ' + s.customer_phone,
      'ID: ' + s.identity_type + ' / ' + s.identity_number,
      'Principal: ' + money(s.principal_kes),
      'Interest: ' + s.interest_percent + '% (' + s.interest_method + ') / ' + money(s.interest_kes),
      'Processing fee: ' + money(s.processing_fee_kes),
      (live?'Net disbursement: ':'Test credit: ') + money(s.net_disbursement_kes??s.simulated_net_disbursement_kes),
      'Total repayment: ' + money(s.total_due_kes),
      'Term: ' + s.term_days + ' days; grace period: ' + s.grace_days + ' days',
      'Configured overdue penalty: ' + s.overdue_penalty_percent + '%',
      'Approved: ' + when(s.approved_at),
      'Accepted: ' + (record.decided_at && record.decision === 'accepted' ? when(record.decided_at) : 'Pending'),
      'Repayment due: ' + (record.due_date || 'Calculated when disbursed')
    ];
    if (s.collateral) lines.push('Collateral: ' + s.collateral.asset_name + ' / ' + money(s.collateral.inspection_value_kes));
    return lines;
  }
  function download(record) {
    const Pdf = window.jspdf?.jsPDF;
    if (!Pdf) throw new Error('The PDF component could not load.');
    const pdf = new Pdf();
    pdf.setFontSize(10);
    let y = 16;
    for (const paragraph of documentLines(record)) {
      for (const line of pdf.splitTextToSize(paragraph, 176)) {
        if (y > 280) { pdf.addPage(); y = 16; }
        pdf.text(line, 16, y);
        y += 5;
      }
    }
    for (const section of [record.snapshot.master_terms,record.snapshot.product_terms]) if(section){
      if(format)y=format.writePdf(pdf,'## Agreement version '+section.version+'\n'+section.body,y+5);
      else for(const line of pdf.splitTextToSize(section.body,176)){if(y>280){pdf.addPage();y=16;}pdf.text(line,16,y);y+=5;}
    }
    pdf.save(record.snapshot.loan_reference + '-agreement.pdf');
  }
  function addRecord(record) {
    const live=record.snapshot.simulation_only===false;
    const cancelled=Boolean(record.cancelled_at), kind=record.snapshot.loan_type;
    const canAct=kind==='rent_advance' ? staging&&!live : operatingState ? operatingState.mode===(live?'live':'testing')&&(kind==='asset_secured'?operatingState.asset_open:operatingState.savings_open) : !live;
    const card = make('article');
    card.className = 'loan-v1-empty';
    const details = make('details');
    details.append(make('summary', record.snapshot.loan_reference + ' · ' + (cancelled?'Withdrawn':record.decision || 'Awaiting decision')));
    const body = make('div');
    body.style.whiteSpace = 'pre-wrap';
    body.textContent = documentLines(record).join('\n');
    for(const section of [record.snapshot.master_terms,record.snapshot.product_terms])if(section){
      const text=make('div');if(format)format.render(text,section.body);else text.textContent=section.body;
      body.append(make('h5','Agreement version '+section.version),text);
    }
    details.append(body);
    card.append(details);
    if(cancelled)card.append(make('p','Offer withdrawn: '+(record.cancel_reason||'Contact customer care.')));
    if (record.decision === 'accepted') card.append(action(live?'Download accepted agreement PDF':'Download test agreement PDF', () => download(record)));
    if (admin && live && canAct && !cancelled && record.decision === 'accepted' && !record.started_at) {
      card.append(action('Disburse funded loan', async () => {
        if(!window.confirm('Confirm verified identity, accepted final agreement and reconciled partner funding. This credits real spendable funds to the customer Wallet.'))return;
        await rpc('admin_disburse_wallet_loan_live_offer',{p_offer_id:record.id,p_confirmed:true});await load();
      }));
    }
    if (admin && !live && canAct && record.decision === 'accepted' && !record.started_at) {
      card.append(action('Disburse test loan', async () => {
        if (!window.confirm('Credit the separate test ledger? No spendable funds or actual debt will be created.')) return;
        const started = await rpc('admin_start_wallet_loan_simulation', { p_offer_id: record.id });
        await load();
        status.textContent = 'Test loan disbursed on ' + when(started) + '. No actual cash moved.';
      }));
    }
    if(admin && live && !cancelled && !record.started_at)card.append(action('Withdraw undisbursed offer',async()=>{const reason=window.prompt('Customer-facing reason for withdrawing this undisbursed offer:');if(!reason||reason.trim().length<5)return;await rpc('admin_cancel_wallet_loan_live_offer',{p_offer_id:record.id,p_reason:reason.trim()});await load();}));
    if (!admin && !cancelled && !record.decision && Date.parse(record.expires_at) > Date.now()) {
      for (const decision of (canAct?['accepted','declined']:['declined'])) {
        card.append(action(decision === 'accepted' ? (live?'Accept loan offer':'Accept test offer') : 'Decline offer', async () => {
          details.open = true;
          if (!window.confirm(decision === 'accepted' ? (live?'Accept the final loan agreement, disclosed charges and repayment obligations?':'Accept this test offer? No funds or repayment obligation will be created.') : 'Decline this offer?')) return;
          await rpc(live?'customer_decide_wallet_loan_live_offer':'customer_decide_wallet_loan_simulation_offer', { p_offer_id: record.id, p_decision: decision });
          await load();
        }));
      }
    }
    if (admin && !live && record.snapshot.loan_type === 'asset_secured' && record.started_at && record.remaining_kes === 0) {
      card.append(action('Authorize simulated collateral clearance', async () => {
        const time = await rpc('admin_authorize_simulated_loan_asset_clearance', { p_offer_id: record.id });
        status.textContent = 'Simulated clearance recorded ' + when(time) + '. Physical custody is unchanged.';
      }));
    }
    if (record.started_at) {
      const principal = Number(record.snapshot.net_disbursement_kes ?? record.snapshot.simulated_net_disbursement_kes ?? record.snapshot.principal_kes);
      const total = Number(record.snapshot.total_due_kes);
      const remaining = Number(record.remaining_kes);
      const receipt = make('section');
      receipt.className = 'loan-v1-terms';
      receipt.append(make('strong', remaining === 0 ? (live?'Loan fully repaid':'Test loan fully repaid') : (live?'Loan disbursed':'Test loan disbursed')),
        make('p', live?'Wallet credit: '+money(principal):'Test credit: ' + money(principal) + ' (not spendable)'),
        make('p', 'Disbursement recorded: ' + when(record.started_at)),
        make('p', 'Total due: ' + money(total) + ' · '+(live?'Repayments recorded: ':'Test repayments recorded: ')+ money(total - remaining)),
        make('p', 'Due date: ' + (record.due_date || 'Not set')));
      card.append(receipt);
      card.append(make('p', (live?'Outstanding: ':record.snapshot.loan_type === 'rent_advance' ? 'Separate Rent Advance test balance: ' : 'Test outstanding: ') + money(record.remaining_kes)));
      if (!admin && !live && record.remaining_kes > 0) {
        const input = make('input');
        input.type = 'number';
        input.min = '0.01';
        input.step = '0.01';
        input.max = String(record.remaining_kes);
        input.setAttribute('aria-label', 'Simulated repayment amount in Kenya shillings');
        card.append(input, action('Submit test repayment', async () => {
          if (!input.value || !input.checkValidity()) throw new Error('Enter an amount within the remaining simulation balance.');
          const amount = Number(input.value);
          const pending = repaymentIds.get(record.id);
          if (pending && pending.amount !== amount) throw new Error('Retry the previous amount before entering a new repayment.');
          const id = pending?.id || crypto.randomUUID();
          repaymentIds.set(record.id, { id, amount });
          await rpc('customer_record_wallet_loan_simulation_repayment', { p_offer_id: record.id, p_event_id: id, p_amount: amount });
          repaymentIds.delete(record.id);
          await load();
        }));
      }
    }
    records.append(card);
  }
  function addTerms(row) {
    const item = make('details');
    const label=(products[row.product]||row.product)+' · '+row.version+(admin?(row.published_at?' — Published':' — Draft'):'');
    item.append(make('summary',label));
    const body = make('div');
    if(format)format.render(body,row.body);else body.textContent=row.body;
    item.append(body);
    if(admin)item.append(action(row.published_at?'Edit as new version':'Edit draft',()=>editAgreement?.(row)));
    terms.append(item);
  }
  function editor() {
    const form = make('form');
    const product = make('select');
    product.setAttribute('aria-label', 'Agreement product');
    for (const [key, label] of Object.entries(products)) {
      const option = make('option', label);
      option.value = key;
      product.append(option);
    }
    const version = make('input');
    version.placeholder = 'Agreement version (e.g. 1.1)';
    version.setAttribute('aria-label', 'Agreement version');
    version.required = true;
    const body = make('textarea');
    body.placeholder = 'Write or edit the loan agreement';
    body.setAttribute('aria-label', 'Loan agreement text');
    body.rows = 10;body.required=true;
    const toolbar=make('div');toolbar.className='loan-agreement-toolbar';toolbar.setAttribute('role','toolbar');toolbar.setAttribute('aria-label','Agreement text formatting');
    for(const [key,label] of [['bold','Bold'],['italic','Italic'],['underline','Underline'],['heading','Heading'],['bullet','Bullet list'],['numbered','Numbered list']]){
      const button=make('button',label);button.type='button';
      button.addEventListener('mousedown',e=>e.preventDefault());
      button.addEventListener('click',()=>format?.apply(body,key));toolbar.append(button);
    }
    const preview=make('div');preview.className='loan-agreement-preview';
    const draw=()=>{if(format)format.render(preview,body.value);else preview.textContent=body.value;};
    body.addEventListener('input',draw);
    editAgreement=row=>{product.value=row.product;version.value=row.published_at?'':row.version;body.value=row.body;draw();form.scrollIntoView({block:'nearest'});version.focus();if(row.published_at)status.textContent='Enter a new version number. Previously accepted versions remain unchanged.';};
    form.addEventListener('submit', event => event.preventDefault());
    form.append(product, version, toolbar, body, make('h5','Formatted preview'),preview);
    for (const publish of [false, true]) {
      form.append(action(publish ? 'Publish agreement' : 'Save draft', async () => {
        if (!form.reportValidity()) return;
        if (publish && !window.confirm('Publish this agreement version to customers? Previously accepted agreements will not change.')) return;
        await rpc('admin_save_loan_simulation_terms', {
          p_product: product.value, p_version: version.value.trim(), p_body: body.value, p_publish: publish
        });
        await load();
        status.textContent=publish?'Agreement published. Customers will see the updated version.':'Draft saved. Customers still see the last published version.';
      }));
    }
    return form;
  }
  async function load() {
    if (!panel) return;
    const current = ++revision;
    const { data } = await client.auth.getSession();
    if (current !== revision) return;
    records.replaceChildren();
    terms.replaceChildren();
    rentRequests?.replaceChildren();
    status.textContent = '';
    if (!data?.session) return;
    try {
      const result = admin ? await rpc('admin_list_loan_simulation_agreements') : {
        offers: await rpc('customer_list_wallet_loan_simulation_offers'),
        terms: await rpc('get_loan_simulation_terms')
      };
      if (current !== revision) return;
      if (staging && !admin) {
        const authorized = await rpc('is_staging_loan_qa_customer');
        if (current !== revision) return;
        if (authorized === true) records.append(action('Create KSh 100 synthetic test application', async () => {
          await rpc('create_staging_savings_loan_qa_application');
          await load();
          status.textContent = 'Test application ready for Admin review. Open the normal Loans section to view it.';
        }));
      }
      const [op,liveResult]=await Promise.all([client.rpc('get_loan_operating_state'),client.rpc(admin?'admin_list_wallet_loan_live_offers':'customer_list_wallet_loan_live_offers')]);
      if(current!==revision)return;
      operatingState=op.data??null;
      const allRecords=[...(result.offers||[]),...(Array.isArray(liveResult.data)?liveResult.data:[])];
      if(admin){for (const row of result.terms || []) addTerms(row);await renderLaunchControls(current);}
      if(current!==revision)return;
      if(!admin){introduction.textContent='Review your offers and download accepted agreements.';panel.hidden=allRecords.length===0;}
      for (const row of allRecords) addRecord(row);
      if (rentRequests) {
        const state = await rpc('rent_advance_simulation_request_state', { p_admin: admin });
        if (current === revision && state.available) renderRentRequests(state);
      }
      if (!records.childElementCount) records.append(make('p', 'No loan offers yet.'));
    } catch (error) {
      if (current === revision) status.textContent = error.message;
    }
  }
  function renderRentRequests(state) {
    rentRequests.append(make('h4', 'Rent Advance simulation'));
    for (const request of state.requests) {
      const card = make('article');
      card.append(make('p', request.estate + ' · ' + money(request.amount) + ' · ' + request.term_days + ' days · ' + request.status));
      if (request.review_note) card.append(make('p', request.review_note));
      if (admin && request.status === 'pending') {
        const note = make('textarea');
        note.setAttribute('aria-label', 'Rent Advance review note');
        note.placeholder = 'Eligibility assessment or rejection reason';
        note.maxLength = 1000;
        card.append(note);
        for (const approve of [true, false]) {
          card.append(action(approve ? 'Issue simulation offer' : 'Reject request', async () => {
            await rpc('review_rent_advance_simulation_request', {
              p_request: request.id, p_approve: approve, p_note: note.value.trim()
            });
            await load();
          }));
        }
      }
      rentRequests.append(card);
    }
    if (admin || !state.plans.length) {
      if (!state.requests.length) rentRequests.append(make('p', admin ? 'No pending requests.' : 'An active, verified rent plan is required.'));
      return;
    }

    const form = make('form');
    const plan = make('select');
    plan.setAttribute('aria-label', 'Verified rent plan');
    for (const row of state.plans) {
      const option = make('option', row.estate + ' · ' + money(row.rent) + ' per month');
      option.value = row.id;
      plan.append(option);
    }
    const amount = make('input');
    amount.type = 'number';
    amount.min = '0.01';
    amount.step = '0.01';
    amount.placeholder = 'Amount (KSh)';
    amount.setAttribute('aria-label', 'Requested simulation amount in Kenya shillings');
    amount.required = true;
    const term = make('input');
    term.type = 'number';
    term.min = '1';
    term.max = '3650';
    term.placeholder = 'Repayment days';
    term.setAttribute('aria-label', 'Requested repayment days');
    term.required = true;
    form.append(plan, amount, term, action('Request simulated Rent Advance', async () => {
      if (!form.reportValidity()) return;
      await rpc('request_rent_advance_simulation', {
        p_plan: plan.value, p_amount: Number(amount.value), p_term_days: Number(term.value)
      });
      await load();
    }));
    form.addEventListener('submit', event => event.preventDefault());
    rentRequests.append(form);
  }

  async function renderLaunchControls(current) {
    if(!launchControls)return;
    const {data,error}=await client.rpc('admin_get_loan_launch_control');
    if(current!==revision)return;
    launchControls.replaceChildren();
    if(error||!data){launchControls.hidden=true;return;}
    launchControls.hidden=false;
    launchControls.className='loan-v2-section';
    launchControls.append(make('h4','Loan operating controls (Super Admin only)'),
      make('p','Current mode: '+data.mode+' · Reconciled unallocated funding: '+money(data.unallocated_kes||0)),
      make('p','Closed pauses new applications and disbursements. Testing uses non-spendable records. Live mode requires signed lawful partnership documents, real published agreements, a verified repayment account and reconciled partner funds.'));
    const field=(name,value='')=>{const label=make('label',name),input=make('input');input.value=value||'';input.maxLength=200;label.append(input);launchControls.append(label);return input;};
    const lender=field('Lawful lender name',data.lender_name),agreement=field('Signed partnership agreement reference',data.agreement_reference),review=field('Regulatory / legal verification reference',data.regulatory_review_reference);
    const receipt=field('Verified funding transaction reference'),amount=field('Amount already received (KSh)');amount.type='number';amount.min='0.01';amount.step='0.01';
    launchControls.append(action('Record reconciled funds', async()=>{
      if(!window.confirm('Confirm that these funds have actually been received and reconciled under the signed lending partnership. This does not send or credit money.'))return;
      await rpc('admin_record_loan_funding',{p_agreement_reference:agreement.value.trim(),p_receipt_reference:receipt.value.trim(),p_amount_kes:Number(amount.value),p_confirmed:true});await load();
    }));
    const buttons=make('div');buttons.className='loan-v1-actions';
    for(const [mode,label] of [['closed','Pause all loans'],['testing','Enable testing'],['live','Activate real lending']]){
      buttons.append(action(label,async()=>{
        if(mode==='live'&&!window.confirm('Activate real loan applications using the legally verified current agreements and reconciled funds? Each real disbursement still requires separate approval.'))return;
        await rpc('admin_set_loan_launch_control',{p_mode:mode,p_lender_name:lender.value.trim(),p_agreement_reference:agreement.value.trim(),p_regulatory_review_reference:review.value.trim(),p_confirmed:mode==='live'});await load();
      }));
    }
    launchControls.append(buttons);
    if(Array.isArray(data.funding_receipts)&&data.funding_receipts.length){const history=make('details');history.append(make('summary','Reconciled funding receipts'));for(const row of data.funding_receipts)history.append(make('p',row.agreement_reference+' · '+row.receipt_reference+' · Received '+money(row.amount_kes)+' · Allocated '+money(row.allocated_kes)));launchControls.append(history);}
  }
  const anchor = document.querySelector(admin ? '#adminLoanModule' : '#walletLoanPortfolio');
  if (!anchor) return;
  panel = make('section');
  panel.className = 'loan-v1-customer';
  status = make('p');
  status.setAttribute('role', 'status');
  records = make('div');
  terms = make('div');
  introduction=make('p',admin?'Test and real loan records are separated. Real disbursements require reconciled funds and a separate approval.':'Review your offers and download accepted agreements.');
  panel.append(make('h4', 'Loan offers & agreements'), introduction, action('Refresh loan records', load), status, terms);
  if (admin) {launchControls=make('section');launchControls.hidden=true;panel.prepend(launchControls);panel.append(editor());}else panel.hidden=true;
  if (staging) {
    rentRequests = make('section');
    panel.append(rentRequests);
  }
  panel.append(records);
  anchor.insertAdjacentElement('afterend', panel);
  client.auth.onAuthStateChange(() => {
    revision++;
    rentRequests?.replaceChildren();
    records.replaceChildren();
    terms.replaceChildren();
    status.textContent = '';
    if(launchControls){launchControls.replaceChildren();launchControls.hidden=true;}
    if(!admin)panel.hidden=true;
    setTimeout(load, 0);
  });
  load();
})();
