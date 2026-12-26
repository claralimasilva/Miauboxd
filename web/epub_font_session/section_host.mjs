// Generator wraps only the fixed app-owned assets; do not accept epub scripts.
export async function isolatedSectionDocument(trustedSource, trustedStyle) {
  const digest = async (value) => {
    const bytes = new TextEncoder().encode(value);
    const hash = await crypto.subtle.digest('SHA-256', bytes);
    return btoa(String.fromCharCode(...new Uint8Array(hash)));
  };
  if (/<\/(script|style)/i.test(trustedSource + trustedStyle)) {
    throw Error('Unexpected bundled renderer content');
  }
  const [scriptHash, styleHash] = await Promise.all([
    digest(trustedSource), digest(trustedStyle),
  ]);
  return '<!doctype html><meta charset=utf-8><meta http-equiv="Content-Security-Policy"'
    + ` content="default-src 'none'; script-src 'sha256-${scriptHash}'; style-src 'sha256-${styleHash}';">`
    + '<style>' + trustedStyle + '</style><body><script>' + trustedSource + '</script>';
}

export function mountIsolatedSection(container, localDocument, snapshot, callbacks) {
  const frame = document.createElement('iframe');
  frame.setAttribute('sandbox', 'allow-scripts');
  frame.setAttribute('title', 'Trecho do EPUB');
  frame.style.cssText = 'width:100%;height:100%;border:0;display:block';
  frame.style.visibility = 'hidden';
  frame.srcdoc = localDocument;
  let offered = false, ready = false, closed = false, removed = false;
  let pendingReflow = null;
  const destroy = () => {
    if (removed) return;
    removed = true;
    clearTimeout(guard);
    window.removeEventListener('message', onMessage);
    frame.remove();
  };
  const onMessage = (event) => {
    if (event.source !== frame.contentWindow || event.origin !== 'null') return;
    const {type, detail} = event.data ?? {};
    if (type === 'miau:closed') {
      if (closed) destroy();
      return;
    }
    if (closed) return;
    if (type === 'miau:booted' && !offered) {
      offered = true;
      const transfer = (snapshot.fonts ?? []).map((face) => face.bytes);
      frame.contentWindow.postMessage({...snapshot, type: 'miau:section'}, '*', transfer);
    } else if (type === 'miau:ready') {
      clearTimeout(guard);
      ready = true;
      frame.style.visibility = 'visible';
      callbacks.ready?.(detail);
    } else if (type === 'miau:reflowResult' && ready) {
      if (pendingReflow !== null && detail?.id === pendingReflow &&
          typeof detail.applied === 'boolean') {
        pendingReflow = null;
        callbacks.reflowResult?.(detail.id, detail.applied);
      }
    } else if (type === 'miau:userScroll' && offered) {
      callbacks.userScroll?.();
    } else if (type === 'miau:singleTap' && ready) {
      const {x, y} = detail ?? {};
      if (Number.isFinite(x) && x >= 0 && x <= 1 &&
          Number.isFinite(y) && y >= 0 && y <= 1) callbacks.singleTap?.(x, y);
    } else if (type === 'miau:failed') {
      close();
      callbacks.fallback?.();
    }
  };
  const close = () => {
    if (closed || removed) return;
    closed = true;
    frame.style.visibility = 'hidden';
    frame.contentWindow?.postMessage({type: 'miau:close'}, '*');
    setTimeout(destroy, 250);
  };
  const guard = setTimeout(() => {
    close();
    callbacks.fallback?.();
  }, 2500);
  window.addEventListener('message', onMessage);
  container.append(frame);
  close.reflow = (id, expires, appearance) => {
    if (closed || !ready || !Number.isSafeInteger(id) || id < 1) return false;
    pendingReflow = id;
    frame.contentWindow.postMessage({type: 'miau:reflow', id, expires,
      theme: appearance.theme, parts: appearance.parts}, '*');
    return true;
  };
  return close;
}
