// Server-only routing. A route is permitted only after both admin selection
// and provider verification in Edge Function secrets. No automatic resend across providers.
export function officialAlias(data = {}) {
  switch (data.kind) {
    case 'order_created': case 'order_shipped': case 'order_delivered':
    case 'pickup_station_arrived': case 'pickup_station_ready': case 'test': case 'wallet_status':
      return 'notification';
    case 'admin_security': return 'noreply';
    case 'admin_custom':
      if (data.purpose === 'partner_approval') return 'notification';
      return data.purpose === 'promotion' ? 'marketing' : 'support';
    default: return null;
  }
}

export function resolveTransport(data, config, routes, env) {
  const intendedAlias = officialAlias(data);
  const interimSupport = env('LEOGO_TRUEHOST_SUPPORT_INTERIM') === 'true' &&
    ['notification','noreply','support'].includes(intendedAlias);
  const alias = interimSupport ? 'support' : intendedAlias;
  const verified = (env('LEOGO_TRUEHOST_VERIFIED_ALIASES') || '').split(',').map(x => x.trim());
  const user = env('LEOGO_TRUEHOST_SMTP_USER');
  const password = env('LEOGO_TRUEHOST_SMTP_PASSWORD');
  if (env('LEOGO_TRUEHOST_SMTP_ENABLED') === 'true' && alias &&
      Array.isArray(routes) && routes.includes(alias) && verified.includes(alias) &&
      (!interimSupport || user === 'support@leogo.co.ke') &&
      ['support@leogo.co.ke','info@leogo.co.ke','finance@leogo.co.ke'].includes(user) && password) {
    return { provider:'truehost_smtp', sender:alias+'@leogo.co.ke',
      host:'workplace.truehost.cloud', user, password };
  }
  if (config?.sender_email && config?.app_password) {
    return { provider:'gmail_smtp', sender:config.sender_email,
      host:'smtp.gmail.com', user:config.sender_email, password:config.app_password };
  }
  return null;
}
