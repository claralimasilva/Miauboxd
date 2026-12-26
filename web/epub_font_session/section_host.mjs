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
  const generation = snapshot.generation;
  let lastRequestId = 0;
  let pendingMarker = null;
  const validMarker = (marker) => {
    const {block, utf16} = marker ?? {};
    if (!Number.isSafeInteger(block) || block < 0 ||
        !Number.isSafeInteger(utf16) || utf16 < 0) return false;
    const text = snapshot.parts?.[block]?.text;
    if (typeof text !== 'string' || utf16 >= text.length) return false;
    const scalar = text.codePointAt(utf16);
    return scalar < 0xd800 || scalar > 0xdfff;
  };
  const frameClip = () => {
    const rect = frame.getBoundingClientRect();
    const view = window.visualViewport;
    const root = document.documentElement;
    const left = view?.offsetLeft ?? 0;
    const top = view?.offsetTop ?? 0;
    return {
      left: Math.max(0, left - rect.left),
      top: Math.max(0, top - rect.top),
      right: Math.min(rect.width, root.clientWidth - rect.left,
        left + (view?.width ?? innerWidth) - rect.left),
      bottom: Math.min(rect.height, root.clientHeight - rect.top,
        top + (view?.height ?? innerHeight) - rect.top),
    };
  };
  const requestMarker = (requestGeneration, requestId, target, resolve) => {
    if (!ready || closed || !Number.isSafeInteger(generation) || generation <= 0 ||
        requestGeneration !== generation || !Number.isSafeInteger(requestId) ||
        requestId <= lastRequestId) return false;
    if (target !== null && !validMarker(target)) return false;
    lastRequestId = requestId;
    const clip = frameClip();
    pendingMarker = {requestId, target, clip, resolve};
    frame.contentWindow.postMessage({type: 'miau:marker', generation, requestId, target, clip}, '*');
    return true;
  };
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
    } else if (type === 'miau:ready' && offered && !ready) {
      clearTimeout(guard);
      ready = true;
      frame.style.visibility = 'visible';
      callbacks.ready?.(detail);
    } else if (type === 'miau:markerResult' && ready && pendingMarker) {
      const {requestId, target, clip, resolve} = pendingMarker;
      if (detail?.generation !== generation || detail?.requestId !== requestId) return;
      const marker = detail.marker;
      if (marker !== null && (!validMarker(marker) ||
          (target && (marker.block !== target.block || marker.utf16 !== target.utf16)))) return;
      pendingMarker = null;
      resolve({
        generation, requestId,
        marker: JSON.stringify(clip) === JSON.stringify(frameClip()) ? marker : null,
      });
    } else if (type === 'miau:markerViewportChanged' && ready) {
      callbacks.markerViewportChanged?.();
    } else if (type === 'miau:userScroll' && offered) {
      if (pendingMarker) {
        const {requestId, resolve} = pendingMarker;
        pendingMarker = null;
        resolve({generation, requestId, marker: null});
      }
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
    pendingMarker = null;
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
  callbacks.connectMarkers?.(requestMarker);
  return close;
}
