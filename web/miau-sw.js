/* Miauboxd push service worker. No API/credential caching. */
const root = new URL(self.registration.scope);
importScripts('./miau-offline-manifest.js');
const cachePrefix='miauboxd-shell-';
const cacheName=cachePrefix+self.MIAU_BUILD;
const shell=new URL('index.html',root).href;
const stateName='miauboxd-state';
const stateUrl=new URL('miau-state.json',root).href;
const hashes=files=>Object.entries(files).map(([name,hash])=>[new URL(name,root).href,hash]);
// flutter.js picks canvaskit/chromium/ on Blink with ImageDecoder, v8BreakIterator
// and Segmenter. ImageDecoder is not exposed to workers; Blink has it since 94.
// If this guess is ever wrong, the engine is stored when the page first asks for it.
const chromium=typeof Intl.v8BreakIterator!=='undefined'&&typeof Intl.Segmenter!=='undefined'&&
    Number(/Chrom(?:e|ium)\/(\d+)/.exec(self.navigator?.userAgent)?.[1])>=94;
const precache=new Map([...hashes(self.MIAU_PUBLIC_ASSETS),...hashes(self.MIAU_ENGINES[chromium?'chromium':'full'])]);
const onDemand=new Map(hashes(self.MIAU_ENGINES[chromium?'full':'chromium']));

async function sha256(response){
  const digest=await crypto.subtle.digest('SHA-256',await response.arrayBuffer());
  return [...new Uint8Array(digest)].map(byte=>byte.toString(16).padStart(2,'0')).join('');
}
// The decoded body must match the manifest, whatever HTTP cache, CDN or
// compression did. A stale HTTP cache entry gets one full download. Credentials
// match the page's own requests, so Firefox reuses what the page just loaded.
async function download(url,hash){
  for(const cache of ['no-cache','reload']){
    const response=await fetch(new Request(url,{cache,credentials:'same-origin'}));
    if(response.ok&&await sha256(response.clone())===hash)return response;
  }
  throw new Error('Unexpected content: '+url);
}
const shellCaches=async()=>(await caches.keys()).filter(key=>key.startsWith(cachePrefix));

self.addEventListener('install',event=>{
  // Populate an entirely new build before it can serve requests.
  event.waitUntil((async()=>{
    const existed=await caches.has(cacheName);
    const cache=await caches.open(cacheName);
    const sources=[cacheName,...(await shellCaches()).filter(key=>key!==cacheName)];
    // Hash the stored bytes instead of trusting a label. This also reuses caches
    // made by workers that published no hashes.
    async function store([url,hash]){
      // The shell is tiny and carries the security headers: always take it fresh.
      if(url!==shell)for(const name of sources){
        const stored=await caches.match(url,{cacheName:name});
        if(!stored||await sha256(stored.clone())!==hash)continue;
        if(name!==cacheName)await cache.put(url,stored);
        return;
      }
      await cache.put(url,await download(url,hash));
    }
    try{
      const files=[...precache];
      for(let i=0;i<files.length;i+=8){
        // Settle the whole batch, so nothing is written after the cleanup below.
        const failed=(await Promise.allSettled(files.slice(i,i+8).map(store))).find(result=>result.status==='rejected');
        if(failed)throw failed.reason;
      }
    }catch(error){if(!existed)await caches.delete(cacheName);throw error;}
  })());
});

// Tabs opened on an earlier build keep reading that build's cache until they
// reload: `pins` maps their client id to its cache name.
let state;
const readState=()=>state??=caches.match(stateUrl,{cacheName:stateName})
    .then(stored=>stored?.json()).catch(()=>null).then(value=>value||{active:null,pins:{}});
let work=Promise.resolve();
function retire(activating){
  return work=work.catch(()=>{}).then(async()=>{
    const previous=await readState();
    const names=(await shellCaches()).filter(key=>key!==cacheName);
    const windows=await self.clients.matchAll({type:'window',includeUncontrolled:!activating});
    // Workers from before this record existed kept only the active cache, the oldest.
    const last=names.includes(previous.active)?previous.active:names[0];
    const pins={};
    for(const {id} of windows){
      const name=previous.pins[id]||(activating?last:null);
      if(names.includes(name))pins[id]=name;
    }
    state=Promise.resolve({active:cacheName,pins});
    await (await caches.open(stateName)).put(stateUrl,new Response(JSON.stringify({active:cacheName,pins})));
    // A newer build may be filling its cache right now; it cleans up later.
    if(self.registration.installing||self.registration.waiting)return;
    const keep=new Set(Object.values(pins));
    for(const name of names)if(!keep.has(name))await caches.delete(name);
  });
}
self.addEventListener('activate',event=>{
  event.waitUntil(retire(true).then(()=>self.clients.claim()));
});
self.addEventListener('message',event=>{
  if(event.data==='miau-skip-waiting')event.waitUntil(self.skipWaiting());
  if(event.data==='miau-loaded')event.waitUntil(retire(false));
});
self.addEventListener('fetch',event=>{
  const request=event.request;
  if(request.method!=='GET')return;
  const url=new URL(request.url);
  if(url.origin!==root.origin)return;
  // Navigation returns only the public shell; never cache a callback URL.
  if(request.mode==='navigate'&&(url.pathname===root.pathname||url.pathname===root.pathname+'index.html')){
    event.respondWith((async()=>await caches.match(shell,{cacheName})||fetch(request))());
    return;
  }
  const known=precache.has(url.href)||onDemand.has(url.href);
  if(!known&&!url.pathname.startsWith(root.pathname+'assets/')||request.headers.has('Authorization'))return;
  event.respondWith((async()=>{
    const pinned=(await readState()).pins[event.clientId];
    const stored=pinned&&await caches.match(url.href,{cacheName:pinned})||
        known&&await caches.match(url.href,{cacheName});
    if(stored)return stored;
    // Without this build's shell everything comes from the network, consistently.
    if(!onDemand.has(url.href)||!await caches.has(cacheName))return fetch(request);
    const engine=await download(url.href,onDemand.get(url.href));
    await (await caches.open(cacheName)).put(url.href,engine.clone());
    return engine;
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
