/* Miauboxd push service worker. No API/credential caching. */
const root = new URL(self.registration.scope);
function destination(raw) {
  try {
    const url = new URL(typeof raw === 'string' ? raw : './',root);
    if (url.origin !== root.origin || url.pathname !== root.pathname || url.hash) return root.href;
    const allowed = ['profile','kind','id','work'];
    if ([...url.searchParams.keys()].some(k=>!allowed.includes(k))) return root.href;
    return url.href;
  } catch (_) { return root.href; }
}
self.addEventListener('push', event => {
  let payload = {};
  try { payload = event.data?.json() || {}; } catch (_) {}
  const title = typeof payload.title === 'string' ? payload.title.slice(0,100) : 'Miauboxd';
  const body = typeof payload.body === 'string' ? payload.body.slice(0,240) : 'Você tem uma nova notificação.';
  event.waitUntil(self.registration.showNotification(title,{
    body, icon:new URL('icons/icon-192.png',root).href,
    tag:typeof payload.tag === 'string' ? payload.tag.slice(0,128) : 'miau-notification',
    data:{url:destination(payload.url)}
  }));
});
self.addEventListener('notificationclick',event=>{
  event.notification.close();
  event.waitUntil((async()=>{
    const url = destination(event.notification.data?.url);
    const windows = await self.clients.matchAll({type:'window',includeUncontrolled:true});
    const existing = windows.find(client=>{const u=new URL(client.url);return u.origin===root.origin&&u.pathname===root.pathname;});
    if(existing){ await existing.navigate(url); return existing.focus(); }
    return self.clients.openWindow(url);
  })());
});
