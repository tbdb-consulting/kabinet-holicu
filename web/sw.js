// Kabinet holičů – oznámení do telefonu (Keksa 14. 12. 2026). Stránky neukládá, jen přijímá oznámení.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (x) { d = {}; }
  const ukoly = [self.registration.showNotification(d.title || 'Kabinet holičů', {
    body: d.body || 'V aplikaci máš novinku.', icon: 'ikony/ikona-192.png', badge: 'ikony/odznak-96.png', tag: 'kabinet-' + (d.tab || 'domu'), renotify: true, data: { tab: d.tab || 'domu' } })];
  if (self.navigator.setAppBadge && +d.pocet > 0) ukoly.push(self.navigator.setAppBadge(+d.pocet).catch(() => {}));
  e.waitUntil(Promise.all(ukoly));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const tab = (e.notification.data || {}).tab || 'domu';
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(okna => {
    const o = okna.find(w => w.url.startsWith(self.registration.scope));
    if (o) { o.postMessage({ kabinetTab: tab }); return o.focus(); }
    return self.clients.openWindow(self.registration.scope);
  }));
});
