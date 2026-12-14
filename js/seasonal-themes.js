(() => {
  'use strict';
  const presets = Object.freeze({
    Christmas: { key: 'christmas', message: 'Merry Christmas from LEOGO', symbol: '✦',
      primary: '#123C30', secondary: '#235843', accent: '#A6283B', background: '#F8F5EE' },
    'Jamhuri Day': { key: 'jamhuri', message: 'Happy Jamhuri Day, Kenya!', symbol: '🇰🇪',
      primary: '#171D1B', secondary: '#21543C', accent: '#A42030', background: '#F5F7F2' },
    'New Year': { key: 'new-year', message: 'Happy New Year from LEOGO', symbol: '✧',
      primary: '#181D42', secondary: '#35336A', accent: '#83560B', background: '#F8F6FC' },
    'LEOGO Default': { primary: '#071A3A', secondary: '#123A76', accent: '#FF7800', background: '#F5F7FB' }
  });

  window.leogoSeasonalThemes = {
    presets,
    decorate(container, name, active) {
      if (!container) return;
      const preset = active && Object.hasOwn(presets, name) ? presets[name] : null;
      const label = container.querySelector('[data-season-greeting]');
      if (preset?.key) container.dataset.leogoSeason = preset.key;
      else delete container.dataset.leogoSeason;
      if (!label) return;
      label.hidden = !preset?.key;
      label.textContent = preset?.key ? preset.symbol + ' ' + preset.message : '';
    }
  };
})();
