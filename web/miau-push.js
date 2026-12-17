(() => {
  let registration;
  const supported = () => window.isSecureContext && 'serviceWorker' in navigator &&
      'PushManager' in window && 'Notification' in window;
  async function prepare() {
    if (!supported()) return false;
    const scope = new URL('./',document.baseURI);
    registration = await navigator.serviceWorker.register(new URL('miau-sw.js',scope),{scope:scope.href});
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
