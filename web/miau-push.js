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
  window.miauPush = {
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
      if(!registration && !await prepare())return true;
      const sub=await registration.pushManager.getSubscription();
      return !sub || await sub.unsubscribe();
    }
  };
})();
