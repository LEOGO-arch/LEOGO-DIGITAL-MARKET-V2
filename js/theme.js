// LEOGO DIGITAL MARKET V2 — safe, Admin-controlled Customer Front colour theme.
(() => {
  'use strict';
  const defaults = { primary: '#071A3A', secondary: '#123A76', accent: '#FF7800', background: '#F5F7FB' };
  const validHex = (value) => /^#[0-9A-F]{6}$/i.test(String(value || ''));
  const applyTheme = (theme) => {
    const selected = theme?.active === false ? defaults : theme || defaults;
    const values = {
      primary: validHex(selected.primary) ? selected.primary : defaults.primary,
      secondary: validHex(selected.secondary) ? selected.secondary : defaults.secondary,
      accent: validHex(selected.accent) ? selected.accent : defaults.accent,
      background: validHex(selected.background) ? selected.background : defaults.background
    };
    window.leogoSeasonalThemes?.decorate(document.querySelector(".top-header"), selected.name, theme?.active !== false, Boolean(selected.scheduled));
    const root = document.documentElement;
    root.style.setProperty('--navy', values.primary);
    root.style.setProperty('--navy2', values.secondary);
    root.style.setProperty('--orange', values.accent);
    root.style.setProperty('--soft', values.background);
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = values.primary;
  };
  let retryTimer = 0;
  let retryCount = 0;
  let loadVersion = 0;
  const loadTheme = async () => {
    const version = ++loadVersion;
    const client = window.leogoAuth?.client;
    if (!client) {
      applyTheme(defaults);
      if (retryCount < 20 && !retryTimer) {
        retryCount += 1;
        retryTimer = window.setTimeout(() => {
          retryTimer = 0;
          loadTheme();
        }, 150);
      }
      return;
    }
    retryCount = 0;
    const [manual, scheduled] = await Promise.allSettled([
      client.rpc('get_public_customer_theme'),
      client.rpc('get_scheduled_customer_theme')
    ]);
    if (version !== loadVersion) return;
    const base = manual.status === 'fulfilled' && !manual.value.error ? manual.value.data || defaults : defaults;
    const schedule = scheduled.status === 'fulfilled' && !scheduled.value.error ? scheduled.value.data : null;
    const presets = window.leogoSeasonalThemes?.presets;
    const colours = schedule && presets && Object.hasOwn(presets, schedule.name) ? presets[schedule.name] : defaults;
    applyTheme(schedule ? { ...colours, ...schedule, scheduled: true } : base);
  };
  loadTheme();
  document.addEventListener('DOMContentLoaded', loadTheme, { once: true });
  document.addEventListener('leogo:authchange', loadTheme);
  window.addEventListener('pageshow', loadTheme);
  window.setInterval(() => { if (!document.hidden) loadTheme(); }, 30000);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) loadTheme(); });
})();
