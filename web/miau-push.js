(() => {
  let registration;
  const supported = () => window.isSecureContext && 'serviceWorker' in navigator &&
      'PushManager' in window && 'Notification' in window;
  let registering;
  let controlled=false, applying=false;
  function showNotice(message,label,action){
    document.getElementById('miau-update')?.remove();
    const notice=document.createElement('div');
    notice.id='miau-update';notice.setAttribute('role','region');notice.setAttribute('aria-label','Atualização do Miauboxd');
    const style=document.createElement('style');
    style.textContent='#miau-update{position:fixed;z-index:10000;left:12px;right:12px;bottom:calc(12px + env(safe-area-inset-bottom));margin:auto;max-width:520px;box-sizing:border-box;padding:12px;border-radius:12px;background:#432b39;color:#fff;font:16px/1.4 system-ui;box-shadow:0 2px 12px #0004}'+
      '#miau-update p{margin:0 0 8px}#miau-update div{display:flex;flex-wrap:wrap;gap:8px}'+
      '#miau-update button{min-height:48px;min-width:48px;padding:8px 16px;border:1px solid #fff;border-radius:12px;background:transparent;color:#fff;font:inherit;cursor:pointer}'+
      '#miau-update button:first-child{background:#ffdcea;border-color:#ffdcea;color:#432b39;font-weight:600}'+
      '#miau-update button:focus-visible{outline:3px solid #fff;outline-offset:3px}#miau-update button:disabled{opacity:.7}';
    const text=document.createElement('p');text.setAttribute('role','status');
    const actions=document.createElement('div');
    const accept=document.createElement('button');accept.textContent=label;accept.onclick=()=>action(accept,text);
    const close=document.createElement('button');close.textContent='Agora não';
    // Give the keyboard focus back to where it was before entering the notice.
    let previous;
    notice.addEventListener('focusin',event=>{if(event.relatedTarget&&!notice.contains(event.relatedTarget))previous=event.relatedTarget;});
    close.onclick=()=>{notice.remove();previous?.focus();};
    actions.append(accept,close);notice.append(style,text,actions);document.body.append(notice);
    text.textContent=message; // After insertion, so screen readers announce it.
  }
  function updateNotice(reg){
    if(!reg.waiting || !navigator.serviceWorker.controller || document.getElementById('miau-update'))return;
    showNotice('Nova versão do Miauboxd pronta. Salve o que estiver editando antes de atualizar.','Atualizar agora',(button,text)=>{
      // Another tab may have activated it already.
      if(!reg.waiting){location.reload();return;}
      applying=true;button.disabled=true;text.textContent='Atualizando…';
      reg.waiting.postMessage('miau-skip-waiting');
      setTimeout(()=>{applying=false;button.disabled=false;text.textContent='Não foi possível atualizar agora. Tente novamente.';},15000);
    });
  }
  function controllerChanged(){
    const replaced=controlled;controlled=true;
    // Only the tab where the person tapped reloads, once: the flag dies with the page.
    if(applying){applying=false;location.reload();}
    else if(replaced)showNotice('O Miauboxd foi atualizado em outra aba. Salve o que estiver editando e recarregue esta.','Recarregar',()=>location.reload());
  }
  function registerShell(){
    if(!window.isSecureContext || !('serviceWorker' in navigator))return Promise.resolve(null);
    const scope=new URL('./',document.baseURI);
    if(!registering){
      controlled=!!navigator.serviceWorker.controller;
      navigator.serviceWorker.removeEventListener('controllerchange',controllerChanged);
      navigator.serviceWorker.addEventListener('controllerchange',controllerChanged);
      // Lets the worker drop caches kept for tabs that are gone.
      navigator.serviceWorker.controller?.postMessage('miau-loaded');
    }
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
