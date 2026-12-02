/* Minimal PWA worker: enables installation without intercepting or caching LEOGO transactions. */
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim());
});
