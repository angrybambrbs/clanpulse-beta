/* ClanPulse PWA service worker: офлайн-кэш статики и оболочки. Данные Supabase всегда идут в сеть. */
const CACHE = 'clanpulse-beta-shell-v7';
const CACHE_PREFIX = 'clanpulse-beta-shell-';
const LEGACY_PREFIX = 'clanpulse-shell-'; // старые кэши беты до переименования префикса (у прода SW нет)
const INDEX_URL = './index.html';
const ASSETS = ['./', INDEX_URL, './clan.html', './feedback.js', './feedback.css', './favicon.svg', './clanpulse-logo.png', './apple-touch-icon.png', './icon-192.png', './icon-maskable-512.png', './manifest.json'];

self.addEventListener('install', e => {
  e.waitUntil(
    caches.open(CACHE)
      .then(c => Promise.all(ASSETS.map(u =>
        // cache:'reload' — обход HTTP-кэша Pages (max-age=600), чтобы офлайн-оболочка не сохраняла старую версию
        fetch(new Request(u, { cache: 'reload' })).then(r => {
          if (r && r.ok) return c.put(u, r);
          return null;
        }).catch(() => {})
      )))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => (k.startsWith(CACHE_PREFIX) || k.startsWith(LEGACY_PREFIX)) && k !== CACHE).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  let url;
  try { url = new URL(req.url); } catch (err) { return; }
  if (url.origin !== self.location.origin) return; // Supabase, CDN — только сеть

  if (req.mode === 'navigate') {
    const scopePath = new URL('./', self.registration.scope).pathname;
    const isIndex = url.pathname === scopePath || url.pathname === scopePath + 'index.html';
    e.respondWith(
      // no-cache: ревалидация по ETag, чтобы Pages max-age=600 не подсовывал старый index.html после деплоя
      fetch(new Request(req, { cache: 'no-cache' })).then(r => {
        if (r && r.ok && r.type === 'basic') {
          const cp = r.clone();
          e.waitUntil(
            caches.open(CACHE).then(c => c.put(isIndex ? INDEX_URL : req, cp)).catch(() => {})
          );
        }
        return r;
      }).catch(() => caches.match(req).then(hit => hit || caches.match(INDEX_URL)).then(hit => hit || caches.match('./')))
    );
    return;
  }

  // Статика: точное совпадение запроса (с учётом ?v=...), чтобы новая версия пробивала кэш
  e.respondWith(
    caches.match(req).then(hit => {
      if (hit) return hit;
      return fetch(req).then(r => {
        if (r && r.ok && r.type === 'basic') {
          const cp = r.clone();
          e.waitUntil(
            caches.open(CACHE).then(c => c.put(req, cp)).catch(() => {})
          );
        }
        return r;
      });
    })
  );
});
