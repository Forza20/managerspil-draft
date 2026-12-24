// Dækker kun denne mappe. Henter altid den nyeste side fra nettet og bruger kun den gemte uden forbindelse.
const LAGER = 'oversigt-v1';
const FILER = ['./', 'manifest.webmanifest', 'ikon-192.png'];

self.addEventListener('install', e => {
  self.skipWaiting();
  e.waitUntil(caches.open(LAGER).then(c => c.addAll(FILER)));
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys()
    .then(navne => Promise.all(navne.filter(n => n.startsWith('oversigt-') && n !== LAGER).map(n => caches.delete(n))))
    .then(() => self.clients.claim()));
});

self.addEventListener('fetch', e => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || !url.href.startsWith(self.registration.scope)) return;
  const side = e.request.mode === 'navigate';
  e.respondWith((async () => {
    const lager = await caches.open(LAGER);
    try {
      const svar = await fetch(url.href, { cache: 'no-cache' });
      if (svar.ok) await lager.put(side ? './' : e.request, svar.clone());
      return svar;
    } catch (fejl) {
      const gemt = await lager.match(side ? './' : e.request);
      if (gemt) return gemt;
      throw fejl;
    }
  })());
});

// Beskeder om holdfristen og om bytter. Kommer kun til dem, der selv har slået dem til.
self.addEventListener('push', e => {
  let b = {};
  try { b = e.data.json(); } catch {}
  e.waitUntil(self.registration.showNotification(b.titel || 'Managerspil', { body: b.tekst || '', icon: 'ikon-192.png', badge: 'ikon-192.png', tag: b.slags === 'bytte' ? 'bytte-' + (b.titel || '') : 'frist', data: b.slags === 'bytte' ? './#bytter' : './#mig', lang: 'da' }));
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil((async () => {
    const aabne = await self.clients.matchAll({ type: 'window' });
    const side = e.notification.data || './#mig';
    if (!aabne.length) return self.clients.openWindow(side);
    await aabne[0].focus();
    return aabne[0].navigate(side).catch(() => {});
  })());
});
