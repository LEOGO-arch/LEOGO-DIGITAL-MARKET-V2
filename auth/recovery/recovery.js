// Scanner-resistant handoff: do not fetch, render a navigable verification link,
// or consume the token until a person presses Continue.
(function () {
  'use strict';
  const AUTH_ORIGIN = 'https://dzdciuqkqixwutvtfotj.supabase.co';
  const SITE_ORIGIN = 'https://leogo.co.ke';
  const LEGACY_ORIGIN = 'https://leogo-arch.github.io';
  const LEGACY_PREFIX = '/LEOGO-DIGITAL-MARKET-V2';

  function allowedRedirect(value) {
    try {
      const url = new URL(value);
      if (url.username || url.password || url.hash) return false;
      let path = url.pathname;
      if (url.origin === LEGACY_ORIGIN && path.startsWith(LEGACY_PREFIX + '/')) {
        path = path.slice(LEGACY_PREFIX.length);
      } else if (url.origin !== SITE_ORIGIN) return false;
      // These are the four existing recovery routes. No arbitrary redirect targets.
      return ((path === '/' || path === '/partner/') &&
        (url.search === '?mode=reset-password' || (path === '/' && !url.search))) ||
        (path === '/staff/' && url.search === '?recovery=1') ||
        (path === '/admin/recover.html' && !url.search);
    } catch { return false; }
  }

  function parseRecoveryTarget(fragment) {
    try {
      if (typeof fragment !== 'string' || fragment.length > 8192) return null;
      const params = new URLSearchParams(fragment.replace(/^#/, ''));
      if (params.getAll('next').length !== 1 || [...params.keys()].length !== 1) return null;
      const target = new URL(params.get('next'));
      if (target.origin !== AUTH_ORIGIN || target.pathname !== '/auth/v1/verify' ||
          target.username || target.password || target.hash) return null;
      const query = target.searchParams;
      if (query.getAll('type').length !== 1 || query.get('type') !== 'recovery' ||
          query.getAll('token').length !== 1 ||
          !/^[A-Za-z0-9_-]{16,512}$/.test(query.get('token') || '') ||
          query.getAll('redirect_to').length !== 1 ||
          !allowedRedirect(query.get('redirect_to'))) return null;
      return target.href;
    } catch { return null; }
  }

  function init(win, doc) {
    const button = doc.getElementById('continueReset');
    const status = doc.getElementById('recoveryStatus');
    const target = parseRecoveryTarget(win.location.hash);
    // Remove secret from address bar/history; retain only in the closure.
    // A reload therefore requires reopening the original email.
    try {
      win.history.replaceState(null, '', win.location.pathname);
    } catch {
      status.textContent = 'Unable to protect this link in your browser. Reopen the email in another browser.';
      return;
    }
    if (!target) {
      status.textContent = 'This link is missing or invalid. Reopen your original email or request a fresh reset link.';
      return;
    }
    status.textContent = 'Ready. Press Continue to open the secure password reset form.';
    button.disabled = false;
    button.addEventListener('click', (event) => {
      if (!event.isTrusted || button.disabled) return;
      button.disabled = true;
      status.textContent = 'Opening secure password reset…';
      win.location.replace(target);
    });
  }

  if (typeof module !== 'undefined' && module.exports) {
    module.exports = { allowedRedirect, parseRecoveryTarget, init };
  } else {
    init(window, document);
  }
})();
