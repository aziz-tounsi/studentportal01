// Lightweight network-first service worker enabling Desktop PWA installability
// while ensuring updates go live immediately without manual reinstalls.
self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  // Network-first pass-through so app updates and data stay fresh
  if (event.request.method !== 'GET') return;
  event.respondWith(fetch(event.request));
});
