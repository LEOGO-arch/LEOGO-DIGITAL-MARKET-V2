(() => {
  "use strict";
  const DISMISSED_KEY = "leogo_pwa_install_dismissed_at";
  const DISMISS_DAYS = 14;
  let installPrompt = null;
  let banner = null;
  let help = null;

  const isStandalone = () =>
    window.matchMedia("(display-mode: standalone)").matches ||
    window.navigator.standalone === true;

  const isIOS = () => /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);

  const wasDismissedRecently = () => {
    try {
      const dismissedAt = Number(localStorage.getItem(DISMISSED_KEY) || 0);
      return dismissedAt && Date.now() - dismissedAt < DISMISS_DAYS * 86400000;
    } catch (_) {
      return false;
    }
  };

  function buildPrompt() {
    if (banner) return;
    banner = document.createElement("aside");
    banner.className = "leogo-install-banner";
    banner.hidden = true;
    banner.setAttribute("aria-label", "Install LEOGO Digital Market");
    banner.innerHTML = '<div class="leogo-install-copy"><strong>Install LEOGO</strong><span>Get quick access from your home screen.</span></div><div class="leogo-install-actions"><button class="leogo-install-button" type="button">Install</button><button class="leogo-install-close" type="button" aria-label="Dismiss install suggestion">×</button></div>';
    document.body.appendChild(banner);
    banner.querySelector(".leogo-install-close").addEventListener("click", dismiss);
    banner.querySelector(".leogo-install-button").addEventListener("click", async () => {
      if (isIOS()) {
        showIOSHelp();
        return;
      }
      if (!installPrompt) return;
      installPrompt.prompt();
      try { await installPrompt.userChoice; } catch (_) {}
      installPrompt = null;
      hideBanner();
    });

    help = document.createElement("div");
    help.className = "leogo-install-help";
    help.hidden = true;
    help.setAttribute("role", "dialog");
    help.setAttribute("aria-modal", "true");
    help.setAttribute("aria-labelledby", "leogo-install-help-title");
    help.innerHTML = '<section class="leogo-install-help-card"><button class="leogo-install-help-close" type="button" aria-label="Close">×</button><h2 id="leogo-install-help-title">Add LEOGO to your Home Screen</h2><p>On your iPhone or iPad:</p><ol><li>Tap the browser’s Share button.</li><li>Choose <strong>Add to Home Screen</strong>.</li><li>Tap <strong>Add</strong> to finish.</li></ol><button class="leogo-install-button" type="button">Got it</button></section>';
    document.body.appendChild(help);
    help.querySelectorAll("button").forEach(button => button.addEventListener("click", () => { help.hidden = true; }));
    help.addEventListener("click", event => { if (event.target === help) help.hidden = true; });
  }

  function showBanner() {
    if (isStandalone() || wasDismissedRecently()) return;
    if (!installPrompt && !isIOS()) return;
    buildPrompt();
    banner.hidden = false;
  }

  function hideBanner() {
    if (banner) banner.hidden = true;
  }

  function dismiss() {
    try { localStorage.setItem(DISMISSED_KEY, String(Date.now())); } catch (_) {}
    hideBanner();
  }

  function showIOSHelp() {
    if (help) help.hidden = false;
  }

  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    installPrompt = event;
    if (!isStandalone() && !wasDismissedRecently()) {
      window.setTimeout(showBanner, 4500);
    }
  });

  window.addEventListener("appinstalled", () => {
    hideBanner();
    try { localStorage.removeItem(DISMISSED_KEY); } catch (_) {}
  });

  if (isIOS() && !isStandalone() && !wasDismissedRecently()) {
    window.setTimeout(showBanner, 6500);
  }

  if ("serviceWorker" in navigator && (location.protocol === "https:" || location.hostname === "localhost")) {
    window.addEventListener("load", () => {
      navigator.serviceWorker.register("/sw.js", { scope: "/" }).catch(error => {
        console.warn("LEOGO app install support could not register its service worker.", error);
      });
    }, { once: true });
  }
})();