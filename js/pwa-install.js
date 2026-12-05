(() => {
  "use strict";
  const DISMISSED_KEY = "leogo_pwa_install_dismissed_at";
  const DISMISS_DAYS = 14;
  let installPrompt = null;
  let banner = null;
  let help = null;
  let manual = null;
  let installed = false;
  const ua = navigator.userAgent;
  const isEmbedded = () => /FBAN|FBAV|FB_IAB|Instagram|TikTok|musical\.ly|Bytedance|Snapchat|; wv\)/i.test(ua);
  const isSafari = () => /Safari/i.test(ua) && !/CriOS|FxiOS|EdgiOS|OPiOS|Chrome|Chromium/i.test(ua) && !isEmbedded();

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
    banner.querySelector(".leogo-install-button").addEventListener("click", requestInstall);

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
    if (installed || isStandalone() || wasDismissedRecently() || isEmbedded()) return;
    if (!installPrompt && !(isIOS() && isSafari())) return;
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

  function showHelp() {
    buildPrompt();
    const card = help.querySelector(".leogo-install-help-card");
    const instructions = isEmbedded() || (isIOS() && !isSafari())
      ? "Open leogo.co.ke directly in Safari on iPhone or Chrome on Android, then use the browser menu to install LEOGO."
      : isIOS()
      ? "Tap Share, choose Add to Home Screen (scroll down if needed), enable Open as Web App if offered, then tap Add."
      : "Open your browser menu and choose Install app or Add to Home screen if available. If missing, try Chrome and revisit LEOGO.";
    card.querySelector("p").textContent = instructions;
    card.querySelector("ol").hidden = true;
    help.hidden = false;
    card.querySelector(".leogo-install-help-close").focus();
  }

  async function requestInstall() {
    if (installed || isStandalone()) return;
    if (!installPrompt || isIOS() || isEmbedded()) { showHelp(); return; }
    const prompt = installPrompt;
    installPrompt = null;
    try {
      await prompt.prompt();
      await prompt.userChoice;
    } catch (_) { showHelp(); }
    hideBanner();
  }

  function addManualOption() {
    if (installed || isStandalone() || manual) return;
    const footer = document.querySelector(".site-footer");
    if (!footer) return;
    manual = document.createElement("button");
    manual.type = "button";
    manual.className = "leogo-install-button";
    manual.textContent = "Install LEOGO";
    manual.addEventListener("click", requestInstall);
    footer.appendChild(manual);
  }
  addManualOption();

  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    installPrompt = event;
    if (!isStandalone() && !wasDismissedRecently()) {
      window.setTimeout(showBanner, 4500);
    }
  });

  window.addEventListener("appinstalled", () => {
    installed = true;
    installPrompt = null;
    if (manual) manual.hidden = true;
    if (help) help.hidden = true;
    hideBanner();
    try { localStorage.removeItem(DISMISSED_KEY); } catch (_) {}
  });

  if (isIOS() && isSafari() && !isStandalone() && !wasDismissedRecently()) {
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