// Service worker: offline app shell + map tile cache. API calls always go to the network.
const VERSION = 'tm-v1.0.1';
const SHELL = [
  './',
  './index.html',
  './book.html',
  './manifest.webmanifest',
  './assets/css/app.css',
  './assets/vendor/leaflet/leaflet.css',
  './assets/vendor/leaflet/leaflet.js',
  './assets/js/app.js',
  './assets/js/api.js',
  './assets/js/ctx.js',
  './assets/js/gps.js',
  './assets/js/map.js',
  './assets/js/meter.js',
  './assets/js/search.js',
  './assets/js/tariff.js',
  './assets/js/trip.js',
  './assets/js/util.js',
  './assets/js/book.js',
  './assets/js/views/meter.js',
  './assets/js/views/jobs.js',
  './assets/js/views/routes.js',
  './assets/js/views/trips.js',
  './assets/js/views/reports.js',
  './assets/js/views/more.js',
  './assets/js/views/receipt.js',
  './assets/icons/icon.svg',
  './assets/icons/icon-192.png',
  './assets/icons/apple-touch-icon.png',
];
const TILE_CACHE = 'tm-tiles';
const TILE_LIMIT = 1500;

self.addEventListener('install', e => {
  e.waitUntil(caches.open(VERSION).then(c => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(keys => Promise.all(keys.filter(k => k !== VERSION && k !== TILE_CACHE).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});

async function trimTiles() {
  const c = await caches.open(TILE_CACHE);
  const keys = await c.keys();
  if (keys.length > TILE_LIMIT) await Promise.all(keys.slice(0, keys.length - TILE_LIMIT).map(k => c.delete(k)));
}

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);

  // Map tiles: cache first (lets the map work in tunnels / poor signal).
  if (req.destination === 'image' && /tile|basemaps|\{z\}|\/\d+\/\d+\/\d+(@2x)?\.png/.test(url.href) && url.origin !== location.origin) {
    e.respondWith(caches.open(TILE_CACHE).then(async c => {
      const hit = await c.match(req);
      if (hit) return hit;
      try {
        const res = await fetch(req);
        if (res.ok || res.type === 'opaque') { c.put(req, res.clone()); if (Math.random() < 0.05) trimTiles(); }
        return res;
      } catch {
        return new Response('', { status: 504 });
      }
    }));
    return;
  }

  if (url.origin !== location.origin) return;
  // Never cache API, receipts, installer.
  if (url.pathname.includes('/api/') || url.pathname.endsWith('.php')) return;

  // App shell: network first so updates arrive promptly, cache as fallback.
  e.respondWith(fetch(req).then(res => {
    if (res.ok) { const copy = res.clone(); caches.open(VERSION).then(c => c.put(req, copy)); }
    return res;
  }).catch(async () => {
    const hit = await caches.match(req, { ignoreSearch: true });
    if (hit) return hit;
    if (req.mode === 'navigate') return caches.match(url.pathname.endsWith('book.html') ? './book.html' : './index.html');
    return new Response('Offline', { status: 503 });
  }));
});
