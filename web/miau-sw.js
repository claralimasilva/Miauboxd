/* Miauboxd push service worker. No API/credential caching. */
const root = new URL(self.registration.scope);
importScripts('./miau-offline-manifest.js');
const cachePrefix='miauboxd-shell-';
const cacheName=cachePrefix+self.MIAU_BUILD;
const assetUrls=new Set(self.MIAU_PUBLIC_ASSETS.map(name=>new URL(name,root).href));
const shell=new URL('index.html',root).href;
self.addEventListener('install',event=>{
  // Populate an entirely new build before it can serve requests.
  event.waitUntil((async()=>{
    const cache=await caches.open(cacheName);
    const assets=[...assetUrls];
    try {
      for(let i=0;i<assets.length;i+=8){
        await cache.addAll(assets.slice(i,i+8).map(url=>new Request(url,{cache:'reload',credentials:'omit'})));
      }
    }catch(error){await caches.delete(cacheName);throw error;}
  })());
});
self.addEventListener('activate',event=>{
  event.waitUntil((async()=>{
    for(const key of await caches.keys())if(key.startsWith(cachePrefix)&&key!==cacheName)await caches.delete(key);
    await self.clients.claim();
  })());
});
self.addEventListener('fetch',event=>{
  const request=event.request;
  if(request.method!=='GET')return;
  const url=new URL(request.url);
  if(url.origin!==root.origin)return;
  // Navigation returns only the public shell; never cache a callback URL.
  if(request.mode==='navigate'&&(url.pathname===root.pathname||url.pathname===root.pathname+'index.html')){
    event.respondWith((async()=>{
      const cache=await caches.open(cacheName);
      return await cache.match(shell)||fetch(request);
    })());
    return;
  }
  if(!assetUrls.has(url.href)||request.headers.has('Authorization'))return;
  event.respondWith((async()=>{
    const cache=await caches.open(cacheName);
    return await cache.match(url.href)||fetch(request);
  })());
});
function destination(raw) {
  try {
    const url = new URL(typeof raw === 'string' ? raw : './',root);
    if (url.origin !== root.origin || url.pathname !== root.pathname || url.hash) return root.href;
    const keys = [...url.searchParams.keys()].sort().join(',');
    if (keys === 'u' && /^[a-z0-9_]{3,24}$/.test(url.searchParams.get('u'))) return url.href;
    if (keys === 'k,t,w') {
      const kind=url.searchParams.get('k'), title=url.searchParams.get('t'), id=url.searchParams.get('w');
      const patterns={series:/^(tmdb:tv:[0-9]{1,12}|imdb:tt[0-9]{1,12}|tvmaze:[0-9]{1,12})$/,film:/^(tmdb:movie:[0-9]{1,12}|imdb:tt[0-9]{1,12})$/,anime:/^(mal|anilist):[0-9]{1,12}$/,game:/^rawg:[0-9]{1,12}$/};
      if (Object.hasOwn(patterns,kind) && patterns[kind].test(id) && title.trim() && [...title].length<=160 && !/[\x00-\x1f\x7f]/.test(title)) return url.href;
    }
    return root.href;
  } catch (_) { return root.href; }
}
async function pushDeliveryEnabled() {
  try {
    return await new Promise((resolve,reject)=>{
      const request=indexedDB.open('miauboxd-push-control-v1',1);
      request.onupgradeneeded=()=>request.result.createObjectStore('control');
      request.onerror=()=>reject(request.error);
      request.onsuccess=()=>{
        const db=request.result,tx=db.transaction('control','readonly');
        const read=tx.objectStore('control').get('enabled');
        read.onsuccess=()=>{db.close();resolve(read.result===true)};
        read.onerror=()=>{db.close();reject(read.error)};
      };
    });
  } catch (_) { return false; }
}
self.addEventListener('push', event => {
  let payload = {};
  try { payload = event.data?.json() || {}; } catch (_) {}
  const title = typeof payload.title === 'string' ? payload.title.slice(0,100) : 'Miauboxd';
  const body = typeof payload.body === 'string' ? payload.body.slice(0,240) : 'Você tem uma nova notificação.';
  event.waitUntil((async()=>{if(!await pushDeliveryEnabled())return;
  await self.registration.showNotification(title,{
    body, icon:new URL('icons/icon-192.png',root).href,
    tag:typeof payload.tag === 'string' ? payload.tag.slice(0,128) : 'miau-notification',
    data:{url:destination(payload.url)}
  });})());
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
