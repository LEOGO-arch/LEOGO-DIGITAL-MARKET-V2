(() => {
  'use strict';
  const national = { key: 'jamhuri', symbol: '🇰🇪', primary: '#171D1B', secondary: '#21543C', accent: '#A42030', background: '#F5F7F2' };
  const spring = { key: 'new-year', symbol: '✦', primary: '#2E2546', secondary: '#51466B', accent: '#71520E', background: '#F7F3FB' };
  const green = { key: 'christmas', symbol: '✦', primary: '#173C32', secondary: '#27594B', accent: '#80551D', background: '#F4F8F2' };
  const presets = Object.freeze({
    'Good Friday': { ...spring, message: 'Wishing you a peaceful Good Friday' },
    'Easter Monday': { ...spring, message: 'Happy Easter from LEOGO' },
    'Labour Day': { ...national, message: 'Happy Labour Day, Kenya!' },
    'Madaraka Day': { ...national, message: 'Happy Madaraka Day, Kenya!' },
    'Idd-ul-Fitr': { ...spring, symbol: '☾', message: 'Eid Mubarak from LEOGO' },
    'Idd-ul-Azha': { ...spring, symbol: '☾', message: 'Eid Mubarak from LEOGO' },
    'Mazingira Day': { ...green, symbol: '🌿', message: 'Happy Mazingira Day, Kenya!' },
    'Mashujaa Day': { ...national, message: 'Happy Mashujaa Day, Kenya!' },
    'Diwali': { ...spring, symbol: '✦', message: 'Happy Diwali from LEOGO' },
    'Boxing Day': { ...green, message: 'Happy Boxing Day from LEOGO' },
    Christmas: { key: 'christmas', message: 'Merry Christmas from LEOGO', symbol: '✦',
      primary: '#123C30', secondary: '#235843', accent: '#A6283B', background: '#F8F5EE' },
    'Jamhuri Day': { key: 'jamhuri', message: 'Happy Jamhuri Day, Kenya!', symbol: '🇰🇪',
      primary: '#171D1B', secondary: '#21543C', accent: '#A42030', background: '#F5F7F2' },
    'New Year': { key: 'new-year', message: 'Happy New Year from LEOGO', symbol: '✧',
      primary: '#181D42', secondary: '#35336A', accent: '#83560B', background: '#F8F6FC' },
    'LEOGO Default': { primary: '#071A3A', secondary: '#123A76', accent: '#FF7800', background: '#F5F7FB' }
  });

  const holidayArt = Object.freeze({
    Christmas: ['🎄', '🔔', '🎅', '🔔', '🎄'],
    'New Year': ['✨', '🎆', '✨'],
    'Good Friday': ['✦', '✝', '✦'],
    'Easter Monday': ['🌷', '🐣', '🌷'],
    'Labour Day': ['⚙️', '🛠️', '⚙️'],
    'Madaraka Day': ['🇰🇪', '☀️', '🇰🇪'],
    'Idd-ul-Fitr': ['✦', '☪', '✦'],
    'Idd-ul-Azha': ['✧', '☾', '✧'],
    'Mazingira Day': ['🌱', '🌳', '🌿'],
    'Mashujaa Day': 'flag-raising',
    Diwali: ['✨', '🪔', '✨'],
    'Jamhuri Day': ['✦', '🇰🇪', '✦'],
    'Boxing Day': ['🎁', '🎀', '🎁']
  });

  function decorateArtwork(container, label, holiday) {
    const previous = container.querySelector('[data-season-art]');
    if (previous?.dataset.seasonArt === holiday) return;
    previous?.remove();
    if (!label || !Object.hasOwn(holidayArt, holiday)) return;

    const art = document.createElement('span');
    art.dataset.seasonArt = holiday;
    art.setAttribute('aria-hidden', 'true');
    const symbols = holidayArt[holiday];
    if (symbols === 'flag-raising') {
      art.className = 'season-flag-raising';
      for (const part of ['person', 'person', 'person', 'flag']) {
        const shape = document.createElement('i');
        shape.className = 'season-' + part;
        art.append(shape);
      }
    } else {
      art.textContent = symbols.join('  ');
    }
    label.after(art);
  }

  window.leogoSeasonalThemes = {
    presets,
    decorate(container, name, active, custom = false) {
      if (!container) return;
      const preset = !active ? null : Object.hasOwn(presets, name) ? presets[name]
        : custom ? { key: 'new-year', symbol: '✦', message: name } : null;
      const label = container.querySelector('[data-season-greeting]');
      if (preset?.key) container.dataset.leogoSeason = preset.key;
      else delete container.dataset.leogoSeason;
      container.classList.toggle('season-christmas-art', Boolean(preset?.key && name === 'Christmas'));
      container.classList.toggle('season-mashujaa-art', Boolean(preset?.key && name === 'Mashujaa Day'));
      decorateArtwork(container, label, preset?.key ? name : '');
      if (!label) return;
      label.hidden = !preset?.key;
      label.textContent = preset?.key ? preset.symbol + ' ' + preset.message : '';
    }
  };
})();
