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

// Beskeder om holdfristen, bytter, skader, draften og (til arrangøren) fejlmeldinger. Kommer kun til dem, der selv har slået dem til.
const SIDER = { bytte: './#bytter', skade: './#mig', melding: './#arr' };
self.addEventListener('push', e => {
  let b = {};
  try { b = e.data.json(); } catch {}
  const draft = b.slags === 'draft', link = draft && /^\.\.\/#[0-9a-f]{32}$/.test(b.link || '') ? b.link : SIDER[b.slags] || './#mig';
  // en ny tur i draften erstatter den gamle besked, men ringer igen
  const tag = draft ? 'draft' : SIDER[b.slags] ? b.slags + '-' + (b.titel || '') : 'frist';
  e.waitUntil(self.registration.showNotification(b.titel || 'Managerspil', { body: b.tekst || '', icon: 'ikon-192.png', badge: 'ikon-192.png', tag, renotify: draft, data: link, lang: 'da' }));
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil((async () => {
    const aabne = await self.clients.matchAll({ type: 'window' });
    const side = e.notification.data || './#mig';
    // draften ligger uden for appens mappe, og ikke alle browsere kan føre et åbent vindue derhen
    const vindue = aabne.length ? await aabne[0].navigate(side).catch(() => null) : null;
    return vindue ? vindue.focus() : self.clients.openWindow(side);
  })());
});
