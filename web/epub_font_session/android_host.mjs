import './bootstrap.mjs';
const container = document.querySelector('#host');
document.documentElement.dataset.miauState = 'loading';
container.style.height = '100vh';
let close;
let closed = false;
let pending = '';
let touch = null;
let reflowId = 0;
let reflowResult = null;
// Only the fixed top document can drain this mailbox; no JS→native bridge.
globalThis.miauTakeLocalTouch = () => {
  const value = touch;
  touch = null;
  return value;
};
// Request/result mailbox owned by the fixed top document. No JS/native bridge.
globalThis.miauRequestLocalReflow = (id, encoded) => {
  if (closed || !close || !Number.isSafeInteger(id) || id <= reflowId ||
      typeof encoded !== 'string' || encoded.length > 240000) return false;
  try {
    const appearance = JSON.parse(encoded);
    reflowId = id;
    reflowResult = null;
    return close.reflow(id, Date.now() + 1000, appearance);
  } catch (_) { return false; }
};
globalThis.miauTakeLocalReflow = (id) => {
  if (closed || id !== reflowId) return null;
  const value = reflowResult;
  reflowResult = null;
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
      () => { if (!closed) document.documentElement.dataset.miauState = 'fallback'; },
      () => {},
      (x, y) => { if (!closed) touch = [x, y]; },
      true, // Android preview only: all requested faces must load.
      (id, applied) => { if (!closed && id === reflowId) reflowResult = applied; },
    );
  } catch (_) {
    document.documentElement.dataset.miauState = 'fallback';
  }
};
globalThis.miauCloseLocalSection = () => {
  closed = true;
  touch = null;
  reflowResult = null;
  pending = '';
  close?.();
  close = null;
};
