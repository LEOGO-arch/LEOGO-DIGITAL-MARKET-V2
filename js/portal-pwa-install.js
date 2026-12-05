(() => {
  "use strict";
  const config = document.querySelector('meta[name="leogo-portal-app"]');
  if (!config) return;
  const name = config.content;
  const key = "leogo_portal_install_" + name;
  const ua = navigator.userAgent;
  const ios = /iPhone|iPad|iPod/.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
  const embedded = /FBAN|FBAV|FB_IAB|Instagram|TikTok|Bytedance|Snapchat|; wv\)/i.test(ua);
  const safari = /Safari/i.test(ua) && !/CriOS|FxiOS|EdgiOS|OPiOS|Chrome|Chromium|Edg/i.test(ua) && !embedded;
  const standalone = () => matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;
  if (standalone()) return;
  let pending = null, installed = false;
  const panel = document.createElement("aside");
  panel.className = "leogo-portal-install";
  panel.setAttribute("aria-label", "App installation");
  const button = document.createElement("button");
  button.type = "button";
  button.textContent = "Install " + name;
  button.className = "leogo-portal-install-button";
  const note = document.createElement("span");
  note.setAttribute("role", "status");
  note.hidden = true;
  panel.append(button, note);
  document.body.append(panel);
  function guidance() {
    note.textContent = embedded ? "Open this same portal in Chrome or Safari first."
      : ios ? (safari ? "Tap Share, Add to Home Screen, then Add. Enable Open as Web App if offered." : "Open this portal in Safari and use Share > Add to Home Screen.")
      : safari ? "On supported macOS Safari, choose File > Add to Dock."
      : "In Chrome or Edge, open the browser menu and choose Install app (or Apps > Install this site as an app). On Android choose Add to Home screen if offered.";
    note.hidden = false;
  }
  button.addEventListener("click", async () => {
    if (installed || standalone()) return;
    if (!pending || embedded || ios) { guidance(); return; }
    const prompt = pending;
    pending = null;
    try { await prompt.prompt(); await prompt.userChoice; } catch (_) { guidance(); }
  });
  window.addEventListener("beforeinstallprompt", event => {
    event.preventDefault();
    pending = event;
    if (!embedded && !installed) {
      try {
        if (!sessionStorage.getItem(key)) {
          note.textContent = "Install this portal for quick access from your device.";
          note.hidden = false;
          sessionStorage.setItem(key, "1");
        }
      } catch (_) {}
    }
  });
  window.addEventListener("appinstalled", () => { installed = true; pending = null; panel.hidden = true; });
  if ("serviceWorker" in navigator && location.protocol === "https:") {
    const register = () => navigator.serviceWorker.register("/sw.js", {scope:"/"}).catch(() => {});
    if (document.readyState === "complete") register();
    else window.addEventListener("load", register, {once:true});
  }
})();
