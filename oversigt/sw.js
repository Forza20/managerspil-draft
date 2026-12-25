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
// De seneste 20 gemmes på enheden, så appen kan vise hele teksten. Et tryk åbner den side, beskeden handler om. r=1: kun det rigtige spil
const SIDER = { bytte: '&r=1#bytter', skade: '#mig', melding: '&r=1#arr', frist: '&r=1#mig' };
let sidst = Promise.resolve();
const ret = f => sidst = sidst.then(async () => {
  const lager = await caches.open('beskeder'), r = await lager.match('beskeder.json');
  await lager.put('beskeder.json', new Response(JSON.stringify(f(r ? await r.json() : []).slice(0, 20))));
}).catch(() => {});

self.addEventListener('push', e => {
  let b = {};
  try { b = e.data.json(); } catch {}
  const draft = b.slags === 'draft', slags = draft || SIDER[b.slags] ? b.slags : 'frist';
  const link = draft && /^\.\.\/#[0-9a-f]{32}$/.test(b.link || '') ? b.link : undefined, id = Date.now();
  const titel = b.titel || 'Managerspil', tekst = b.tekst || '';
  // en ny tur i draften erstatter den gamle besked, men ringer igen
  const tag = draft ? 'draft' : slags === 'frist' ? 'frist' : slags + '-' + titel;
  e.waitUntil((async () => {
    await ret(l => [{ id, tid: id, titel, tekst, slags, link }, ...l.filter(x => !draft || x.slags !== 'draft')]);
    await self.registration.showNotification(titel, { body: tekst, icon: 'ikon-192.png', badge: 'ikon-192.png', tag, renotify: draft, data: { id, link, til: link || './?b=' + id + (SIDER[slags] || '#mig') }, lang: 'da' });
    for (const v of await self.clients.matchAll({ type: 'window' })) v.postMessage('besked');
  })());
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil((async () => {
    const d = e.notification.data || {}, side = d.til || (typeof d === 'string' ? d : './#mig');
    if (d.link) await ret(l => l.map(x => x.id === d.id ? { ...x, laest: true } : x));
    const aabne = await self.clients.matchAll({ type: 'window' });
    // draften ligger uden for appens mappe, og ikke alle browsere kan føre et åbent vindue derhen
    const vindue = aabne.length ? await aabne[0].navigate(side).catch(() => null) : null;
    return vindue ? vindue.focus() : self.clients.openWindow(side);
  })());
});
