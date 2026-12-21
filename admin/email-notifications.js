// LEOGO DIGITAL MARKET — Customer Order Email Notifications
// Isolated from admin.js so email configuration cannot block the core Admin Control Center.
(() => {
  'use strict';

  const db = window.leogoAdminDb;
  if (!db) return;

  const $ = (selector, root=document) => root.querySelector(selector);

  const setStatus = (node, message='', type='') => {
    if (!node) return;
    node.textContent = message;
    node.className = 'form-status' + (type ? ' ' + type : '');
  };

  const friendlyError = (error) => {
    const message = String(error?.message || error?.details || error || 'Something went wrong.');
    if (/admin access required/i.test(message)) return 'This Admin account cannot manage email notification settings.';
    if (/failed to fetch|network/i.test(message)) return 'Connection failed. Check the internet connection and try again.';
    return message.replace(/^Error:\s*/i,'');
  };

  const withButtonLock = async (button, label, work) => {
    if (!button) return work();
    const old = button.textContent;
    button.disabled = true;
    button.textContent = label;
    try { return await work(); }
    finally {
      button.disabled = false;
      button.textContent = old;
    }
  };

  const renderSettings = (settings={}) => {
    const form = $('#emailNotificationSettingsForm');
    if (!form) return;

    form.elements.sender_name.value = settings.sender_name || 'LEOGO DIGITAL MARKET';
    form.elements.sender_email.value = settings.sender_email || '';
    form.elements.app_password.value = '';
    form.elements.enabled.checked = Boolean(settings.enabled);

    $('#emailPendingCount').textContent = Number(settings.pending_count || 0);
    $('#emailSentCount').textContent = Number(settings.sent_count || 0);
    $('#emailFailedCount').textContent = Number(settings.failed_count || 0);

    const configured = Boolean(settings.app_password_configured);
    const active = Boolean(settings.enabled && configured && settings.sender_email);
    $('#emailConfigState').textContent = active
      ? 'Active'
      : configured
        ? 'Configured / Off'
        : 'Needs Gmail App Password';
    $('#emailConfigNote').textContent = active
      ? 'Automatic order lifecycle and Pickup Station emails are enabled'
      : configured
        ? 'Sender is configured but automatic emails are disabled'
        : 'Save a Gmail App Password securely to activate sending';
  };

  // Official sender routes are independent of the existing Gmail form.
  // Selecting a route alone does not activate it: the worker also requires
  // verified aliases and authenticated Truehost credentials in server secrets.
  const routeChoices = [
    ['notification','Orders, delivery, partner approvals and test emails'],
    ['noreply','Admin security alerts (not Supabase Auth)'],
    ['support','Customer care messages'],
    ['marketing','Opted-in promotion messages']
  ];
  const renderOfficialRoutes = async () => {
    const existing = $('#emailNotificationSettingsForm');
    if (!existing) return;
    let form = $('#officialEmailRoutingForm');
    if (!form) {
      form = document.createElement('form');
      form.id = 'officialEmailRoutingForm';
      form.className = 'settings-form email-notification-settings';
      form.innerHTML = '<h3>Official LEOGO email routing</h3><p>Choose which existing email categories should use official addresses after provider verification. Unverified routes continue using Gmail. Authentication SMTP is separate.</p><fieldset><legend>Sender routes</legend></fieldset><p data-route-counts></p><button type="submit" disabled>Save official routes</button><p class="form-status" role="status"></p>';
      const fieldset = $('fieldset',form);
      for (const [alias,label] of routeChoices) {
        const row = document.createElement('label');
        row.style.display = 'block';
        const box = document.createElement('input');
        box.type = 'checkbox';
        box.name = 'official_route';
        box.value = alias;
        box.disabled = true;
        row.append(box, document.createTextNode(' '+alias+'@leogo.co.ke — '+label));
        fieldset.append(row);
      }
      existing.after(form);
      form.addEventListener('submit',async event=>{
        event.preventDefault();
        const button = $('button[type="submit"]',form);
        const status = $('.form-status',form);
        await withButtonLock(button,'Saving…',async()=>{
          const routes = Array.from(form.querySelectorAll('input:checked'),box=>box.value);
          const {error} = await db.rpc('admin_save_official_email_routes',{p_routes:routes});
          if (error) throw error;
          setStatus(status,'Route preferences saved. Sending still requires server-side provider verification.','success');
        }).catch(error=>setStatus(status,friendlyError(error),'error'));
      });
    }
    const {data,error} = await db.rpc('admin_get_official_email_routes');
    if (error) {
      form.querySelectorAll('input,button').forEach(node=>node.disabled=true);
      setStatus($('.form-status',form),'Official routing settings are not available: '+friendlyError(error),'error');
      return;
    }
    const selected = Array.isArray(data?.selected) ? data.selected : [];
    form.querySelectorAll('input').forEach(node=>{node.checked=selected.includes(node.value);node.disabled=false;});
    $('button[type="submit"]',form).disabled=false;
    $('[data-route-counts]',form).textContent='Official SMTP: '+Number(data?.official_sent||0)+' sent, '+Number(data?.official_failed||0)+' failed.';
  };

  const loadSettings = async () => {
    const { data, error } = await db.rpc('admin_get_email_notification_settings');
    if (error) throw error;
    renderSettings(data || {});
    await renderOfficialRoutes().catch(()=>{});
    return data || {};
  };

  const saveSettings = async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const button = event.submitter || $('button[type="submit"]', form);

    await withButtonLock(button,'Saving…',async()=>{
      const senderEmail = form.elements.sender_email.value.trim();
      const senderName = form.elements.sender_name.value.trim();
      const appPassword = form.elements.app_password.value.trim();
      const enabled = form.elements.enabled.checked;

      const { data, error } = await db.rpc('admin_save_email_notification_settings',{
        p_enabled: enabled,
        p_sender_name: senderName,
        p_sender_email: senderEmail,
        p_app_password: appPassword || null
      });

      if (error) {
        setStatus($('#emailNotificationSettingsStatus'),friendlyError(error),'error');
        return;
      }

      renderSettings(data || {});
      setStatus(
        $('#emailNotificationSettingsStatus'),
        data?.enabled
          ? 'Customer email notifications are enabled. Order-created, shipped, delivered and Pickup Station events will send automatically.'
          : 'Email sender settings saved. Automatic customer emails are currently switched off.',
        'success'
      );
    }).catch(error=>setStatus($('#emailNotificationSettingsStatus'),'Could not save email settings: '+friendlyError(error),'error'));
  };

  const sendTest = async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const button = event.submitter || $('button[type="submit"]',form);
    const recipient = form.elements.recipient_email.value.trim();

    await withButtonLock(button,'Queuing…',async()=>{
      const { error } = await db.rpc('admin_queue_email_test',{p_recipient_email:recipient});
      if (error) {
        setStatus($('#emailNotificationTestStatus'),friendlyError(error),'error');
        return;
      }
      setStatus($('#emailNotificationTestStatus'),'Test email queued. It should arrive shortly if the selected sender and credentials are valid.','success');
      window.setTimeout(()=>loadSettings().catch(()=>{}),2500);
    }).catch(error=>setStatus($('#emailNotificationTestStatus'),'Could not queue test email: '+friendlyError(error),'error'));
  };

  const bind = () => {
    const settingsForm = $('#emailNotificationSettingsForm');
    const testForm = $('#emailNotificationTestForm');
    if (!settingsForm || !testForm) return;

    settingsForm.addEventListener('submit',saveSettings);
    testForm.addEventListener('submit',sendTest);

    document.querySelectorAll('#settingsTabs [data-settings-panel="email"]').forEach((button)=>{
      button.addEventListener('click',()=>{
        window.setTimeout(()=>{
          loadSettings().catch((error)=>{
            setStatus($('#emailNotificationSettingsStatus'),'Email settings could not load: '+friendlyError(error),'error');
          });
        },80);
      });
    });

    window.setTimeout(()=>{
      db.auth.getSession().then(({data})=>{
        if(data?.session)loadSettings().catch(error=>{
          setStatus($('#emailNotificationSettingsStatus'),'Email settings unavailable: '+friendlyError(error),'error');
        });
      }).catch(error=>setStatus($('#emailNotificationSettingsStatus'),'Could not check Admin session: '+friendlyError(error),'error'));
    },900);
  };

  document.addEventListener('DOMContentLoaded',bind);
})();