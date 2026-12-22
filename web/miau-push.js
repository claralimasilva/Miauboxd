(() => {
  let registration;
  const supported = () => window.isSecureContext && 'serviceWorker' in navigator &&
      'PushManager' in window && 'Notification' in window;
  let registering;
  function updateNotice(reg){
    if(!reg.waiting || !navigator.serviceWorker.controller || document.getElementById('miau-update'))return;
    const notice=document.createElement('div');
    notice.id='miau-update';notice.setAttribute('role','status');
    notice.style.cssText='position:fixed;z-index:10000;left:12px;right:12px;bottom:12px;margin:auto;max-width:520px;padding:12px;border-radius:12px;background:#432b39;color:white;font:14px system-ui;box-shadow:0 2px 12px #0004';
    notice.textContent='Nova versão pronta. Feche todas as abas do Miauboxd e abra novamente para atualizar.';
    const close=document.createElement('button');close.textContent='Fechar aviso';close.style.cssText='margin-left:8px;padding:6px;border-radius:6px';close.onclick=()=>notice.remove();notice.append(close);document.body.append(notice);
  }
  function registerShell(){
    if(!window.isSecureContext || !('serviceWorker' in navigator))return Promise.resolve(null);
    const scope=new URL('./',document.baseURI);
    registering ??= navigator.serviceWorker.register(new URL('miau-sw.js',scope),{scope:scope.href,updateViaCache:'none'})
      .then(value=>{
        registration=value;updateNotice(value);
        value.addEventListener('updatefound',()=>{const worker=value.installing;worker?.addEventListener('statechange',()=>{if(worker.state==='installed')updateNotice(value);});});
        return value;
      })
      .catch(error=>{registering=null;throw error;});
    return registering;
  }
  window.addEventListener('load',()=>{registerShell().catch(()=>{});},{once:true});
  async function prepare() {
    if (!supported()) return false;
    registration = await registerShell();
    if(!registration)return false;
    if (!registration.active) {
      const worker = registration.installing || registration.waiting;
      if (!worker) return false;
      await new Promise((resolve,reject)=>{
        const check=()=>{if(worker.state==='activated')resolve();else if(worker.state==='redundant')reject(new Error('worker unavailable'));};
        worker.addEventListener('statechange',check); check();
      });
    }
    return !!registration.active;
  }
  function gateTransaction(mode, action) {
    return new Promise((resolve,reject)=>{
      const request=indexedDB.open('miauboxd-push-control-v1',1);
      request.onupgradeneeded=()=>request.result.createObjectStore('control');
      request.onerror=()=>reject(request.error);
      request.onsuccess=()=>{
        const db=request.result, tx=db.transaction('control',mode);
        const store=tx.objectStore('control'), read=store.get('epoch');
        let outcome;
        read.onsuccess=()=>{outcome=action(store,Number.isSafeInteger(read.result)?read.result:0);};
        tx.oncomplete=()=>{db.close();resolve(outcome)};
        tx.onerror=()=>{db.close();reject(tx.error)};
        tx.onabort=()=>{db.close();reject(tx.error)};
      };
    });
  }
  function deliveryEpoch() {
    return gateTransaction('readonly',(_store,epoch)=>epoch);
  }
  function deliveryEnabled(enabled, expectedEpoch) {
    return gateTransaction('readwrite',(store,epoch)=>{
      if(enabled===true && expectedEpoch!==epoch)return false;
      if(enabled!==true)store.put(epoch+1,'epoch');
      store.put(enabled===true,'enabled');
      return true;
    });
  }
  window.miauPush = {
    deliveryEnabled, deliveryEpoch,
    prepare,
    async current() {
      if (!registration) return '';
      const sub=await registration.pushManager.getSubscription();
      return sub?JSON.stringify(sub.toJSON()):'';
    },
    async subscribe(key) {
      if (!registration?.active || !supported()) throw new Error('not ready');
      const bytes = Uint8Array.from(atob(key.replace(/-/g,'+').replace(/_/g,'/')+'='.repeat((4-key.length%4)%4)),c=>c.charCodeAt(0));
      if(bytes.length!==65 || bytes[0]!==4)throw new Error('invalid public key');
      // Called directly from an explicit click; no network await before subscribe.
      const sub=await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:bytes});
      return JSON.stringify(sub.toJSON());
    },
    async unsubscribe() {
      // Even when unsubscribing fails offline, the new worker must stop
      // delivery immediately. Clear already displayed notifications too.
      await deliveryEnabled(false);
      if(!registration && !await prepare())return true;
      for(const notice of await registration.getNotifications()) notice.close();
      const sub=await registration.pushManager.getSubscription();
      return !sub || await sub.unsubscribe();
    }
  };
})();
