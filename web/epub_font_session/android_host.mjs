import './bootstrap.mjs';
const container = document.querySelector('#host');
document.documentElement.dataset.miauState = 'loading';
container.style.height = '100vh';
let close;
let closed = false;
let pending = '';
let touch = null;
let requestMarker;
let markerResult = null;
const invalidateMarker = () => {
  if (markerResult) markerResult.marker = null;
};
addEventListener('scroll', invalidateMarker, {passive: true});
addEventListener('resize', invalidateMarker);
// A fixed, pull-only mailbox for the opt-in Android preview contract.
globalThis.miauRequestLocalMarker = (generation, requestId, target) => {
  const accepted = requestMarker?.(generation, requestId, target, result => {
    markerResult = result;
  }) === true;
  if (accepted) markerResult = null;
  return accepted;
};
globalThis.miauTakeLocalMarker = (generation, requestId) => {
  if (markerResult?.generation !== generation || markerResult?.requestId !== requestId) return null;
  const result = markerResult;
  markerResult = null;
  return result;
};
// Only the fixed top document can drain this mailbox; no JS→native bridge.
globalThis.miauTakeLocalTouch = () => {
  const value = touch;
  touch = null;
  return value;
};
globalThis.miauAppendLocalSection = (chunk) => {
  if (closed || close || typeof chunk !== 'string' || chunk.length > 49152 ||
      pending.length + chunk.length > 6200000 || !/^[A-Za-z0-9+/=]+$/.test(chunk)) {
    pending = '';
    return false;
  }
  pending += chunk;
  return true;
};
globalThis.miauFinishLocalSection = () => {
  const encoded = pending;
  pending = '';

  if (closed || close) return;
  try {
    const input = Uint8Array.from(atob(encoded), (char) => char.charCodeAt(0));
    const snapshot = JSON.parse(new TextDecoder().decode(input));
    input.fill(0);
    for (const face of snapshot.fonts) {
      face.bytes = Uint8Array.from(atob(face.bytes), (char) => char.charCodeAt(0)).buffer;
    }
    close = globalThis.miauMountIsolatedEpub(
      container, snapshot,
      () => { if (!closed) document.documentElement.dataset.miauState = 'ready'; },
      () => {
        requestMarker = undefined;
        markerResult = null;
        if (!closed) document.documentElement.dataset.miauState = 'fallback';
      },
      invalidateMarker,
      (x, y) => { if (!closed) touch = [x, y]; },
      true, // Android preview only: all requested faces must load.
      Number.isSafeInteger(snapshot.generation) && snapshot.generation > 0
        ? {
          connect: request => { if (!closed) requestMarker = request; },
          invalidate: invalidateMarker,
        }
        : undefined,
    );
  } catch (_) {
    document.documentElement.dataset.miauState = 'fallback';
  }
};
globalThis.miauCloseLocalSection = () => {
  closed = true;
  touch = null;
  requestMarker = undefined;
  markerResult = null;
  pending = '';
  close?.();
  close = null;
};
