// Schedule protected module reads only after Admin identity and access have been verified.
(() => {
  'use strict';
  const state = () => window.leogoAdminAccess?.();
  const capture = (permissions = []) => {
    const access = state();
    if (!access?.active || !access.userId) return null;
    const permitted = ['super_admin', 'admin'].includes(access.role) ||
      (!permissions.length || permissions.some(permission => access.permissions?.includes(permission)));
    return permitted ? { userId: access.userId, epoch: access.epoch } : null;
  };
  const current = (token, permissions = []) => {
    const access = capture(permissions);
    return Boolean(token && access && token.userId === access.userId && token.epoch === access.epoch);
  };
  // Queue startup requests, instead of racing the SDK session bootstrap or
  // launching every extension's reads at once. Explicit refreshes still work.
  let queue = Promise.resolve();
  const watch = (permissions, load, clear = () => {}) => {
    let scheduled = null;
    const changed = () => {
      const token = capture(permissions);
      if (!token) { scheduled = null; clear(); return; }
      if (scheduled && scheduled.userId === token.userId && scheduled.epoch === token.epoch) return;
      scheduled = token;
      queue = queue.then(async () => {
        if (current(token, permissions)) await load();
      }).catch(error => console.warn('Protected Admin module could not refresh:', error));
    };
    document.addEventListener('leogo:admin-access-change', changed);
    changed();
  };
  window.leogoProtectedAdmin = { capture, current, watch };
})();
