/* Only static, versioned app assets. Never cache any navigation URL, Auth,
   Supabase, user content, photos or requests outside this app scope. */
importScripts('offline-assets.js');
const prefix = 'trip-app-offline:' + self.registration.scope + ':';
const cacheName = prefix + self.tripOfflineVersion;
const assets = new Set(self.tripOfflineAssets.map((p) => new URL(p, self.registration.scope).href));
const index = new URL('index.html', self.registration.scope).href;

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName);
    await cache.addAll([...assets].map((url) => new Request(url, {cache: 'reload'})));
    // On the first install, replace any older Flutter-generated worker so
    // users do not have to close the tab in the middle of their download.
    const active = self.registration.active;
    if (!active || active.scriptURL !== self.location.href) await self.skipWaiting();
  })());
});
self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith(prefix) && key !== cacheName) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});
self.addEventListener('message', (event) => {
  if (event.data !== 'trip-offline-ready' || !event.ports[0]) return;
  event.waitUntil((async () => {
    try {
      const cache = await caches.open(cacheName);
      const entries = await cache.keys();
      const readiness = new Set(entries.map((entry) => entry.url));
      event.ports[0].postMessage([...assets].every((url) => readiness.has(url)));
    } catch (_) {
      event.ports[0].postMessage(false);
    }
  })());
});
self.addEventListener('fetch', (event) => {
  const {request} = event;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  const entry = request.mode === 'navigate' &&
    (url.pathname === new URL(self.registration.scope).pathname ||
      url.href === index) && url.origin === self.location.origin;
  if (!entry && !assets.has(url.href)) return;
  event.respondWith((async () => {
    // Serve the current online release whenever it is reachable.
    try {
      return await fetch(request);
    } catch (_) {
      const cache = await caches.open(cacheName);
      return (await cache.match(entry ? index : url.href)) || Response.error();
    }
  })());
});
