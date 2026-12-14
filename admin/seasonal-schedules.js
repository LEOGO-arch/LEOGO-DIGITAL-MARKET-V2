(() => {
  'use strict';
  const themeForm = document.querySelector('#customerThemeForm');
  if (!themeForm) return;

  const editor = document.createElement('form');
  editor.className = 'settings-form';
  editor.innerHTML = `
    <div class="form-section-head"><div><h3>Schedule a holiday theme</h3>
      <p>Set the start and end in Nairobi time. After the end, the storefront returns to the theme published above.</p>
    </div><button type="submit">Save schedule</button></div>
    <div class="form-grid">
      <label class="wide"><span>Saved schedules</span><select name="entry"><option value="">New schedule</option></select></label>
      <label class="wide"><span>Holiday or custom greeting</span><input name="holiday" list="leogoHolidayPresets" maxlength="80" required></label>
      <datalist id="leogoHolidayPresets"></datalist>
      <label><span>Starts (Nairobi time)</span><input name="starts" type="datetime-local" required></label>
      <label><span>Ends (Nairobi time)</span><input name="ends" type="datetime-local" required></label>
      <label class="wide customer-theme-active"><input name="enabled" type="checkbox" checked><span>Enable this schedule</span></label>
    </div>
    <button type="button" data-refresh-schedules>Refresh schedules</button>
    <p class="form-status" role="status"></p>`;
  themeForm.after(editor);
  const { entry, holiday, starts, ends, enabled } = editor.elements;
  const status = editor.querySelector('[role="status"]');
  const list = editor.querySelector('datalist');
  for (const name of Object.keys(window.leogoSeasonalThemes?.presets || {})) {
    if (name !== 'LEOGO Default') list.append(new Option(name));
  }

  const inNairobi = new Intl.DateTimeFormat('sv-SE', {
    timeZone: 'Africa/Nairobi', dateStyle: 'short', timeStyle: 'short'
  });
  const local = value => inNairobi.format(new Date(value)).replace(' ', 'T');
  let schedules = [];
  let busy = false;

  function selectEntry() {
    const row = schedules.find(item => item.id === entry.value);
    holiday.value = row?.name || '';
    starts.value = row ? local(row.starts_at) : '';
    ends.value = row ? local(row.ends_at) : '';
    enabled.checked = row?.enabled ?? true;
  }

  async function rpc(name, args) {
    const db = window.leogoAdminDb;
    if (!db) throw new Error('Admin connection is unavailable.');
    const { data, error } = await db.rpc(name, args);
    if (error) throw new Error(error.message);
    return data;
  }

  async function refresh(selected = entry.value) {
    schedules = await rpc('admin_customer_theme_schedule');
    entry.replaceChildren(new Option('New schedule', ''));
    for (const row of schedules) {
      const text = row.name + ' · ' + local(row.starts_at).replace('T', ' ') + (row.enabled ? '' : ' · Paused');
      entry.append(new Option(text, row.id));
    }
    entry.value = schedules.some(row => row.id === selected) ? selected : '';
    selectEntry();
  }

  async function run(work) {
    if (busy) return;
    busy = true;
    const controls = [...editor.querySelectorAll('button, input, select')];
    controls.forEach(control => { control.disabled = true; });
    status.textContent = '';
    try { await work(); } catch (error) { status.textContent = error.message; }
    finally {
      controls.forEach(control => { control.disabled = false; });
      busy = false;
    }
  }

  entry.addEventListener('change', selectEntry);
  editor.querySelector('[data-refresh-schedules]').addEventListener('click', () => run(refresh));
  editor.addEventListener('submit', event => {
    event.preventDefault();
    run(async () => {
      const id = await rpc('admin_save_customer_theme_schedule', {
        p_id: entry.value || null, p_name: holiday.value.trim(),
        p_start: starts.value, p_end: ends.value, p_enabled: enabled.checked
      });
      status.textContent = 'Schedule saved.';
      await refresh(id);
    });
  });
  const tab = document.querySelector('[data-settings-panel="theme"]');
  tab?.addEventListener('click', () => run(refresh));
})();
