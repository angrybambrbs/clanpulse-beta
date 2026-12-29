/* ClanPulse PWA service worker: офлайн-кэш статики и оболочки. Данные Supabase всегда идут в сеть. */
const CACHE = 'clanpulse-shell-v4';
const ASSETS = ['./', './index.html', './clan.html', './feedback.js', './feedback.css', './favicon.svg', './clanpulse-logo.png', './apple-touch-icon.png', './manifest.json'];

self.addEventListener('install', e => {
  e.waitUntil(
    caches.open(CACHE).then(c => Promise.all(ASSETS.map(u => c.add(u).catch(() => {})))).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  let url;
  try { url = new URL(req.url); } catch (err) { return; }
  if (url.origin !== self.location.origin) return; // Supabase, CDN — только сеть
  if (req.mode === 'navigate') {
    e.respondWith(
      fetch(req).then(r => {
        try { const cp = r.clone(); caches.open(CACHE).then(c => c.put('./index.html', cp)); } catch (err) {}
        return r;
      }).catch(() => caches.match('./index.html').then(hit => hit || caches.match('./')))
    );
    return;
  }
  e.respondWith(
    caches.match(req, { ignoreSearch: true }).then(hit => {
      if (hit) return hit;
      return fetch(req).then(r => {
        if (r && r.ok && r.type === 'basic') { try { const cp = r.clone(); caches.open(CACHE).then(c => c.put(req, cp)); } catch (err) {} }
        return r;
      });
    })
  );
});
