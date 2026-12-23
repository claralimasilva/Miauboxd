// Node-only deterministic test of the browser gate and service-worker push.
// No push provider, credentials or real recipients.
const vm = require('node:vm');
const fs = require('node:fs');
const assert = require('node:assert/strict');
const entries = new Map();
const db = {
  close() {},
  transaction() {
    const tx = {
      objectStore() {
        return {
          get(key) {
            const req = { result: entries.get(key) };
            queueMicrotask(() => { req.onsuccess(); tx.oncomplete?.(); });
            return req;
          },
          put(value, key) { entries.set(key, value); },
        };
      },
    };
    return tx;
  },
};
const indexedDB = {
  open() {
    const request = { result: db };
    queueMicrotask(() => request.onsuccess());
    return request;
  },
};
const window = { addEventListener() {} };
vm.runInNewContext(fs.readFileSync('web/miau-push.js', 'utf8'),
  { window, indexedDB, Number, Promise });
let shown = 0;
const handlers = {};
const self = {
  registration: {
    scope: 'https://miauboxd.vercel.app/',
    showNotification: async () => { shown++; },
  },
  MIAU_BUILD: 'test',
  MIAU_PUBLIC_ASSETS: {},
  MIAU_ENGINES: { full: {}, chromium: {} },
  addEventListener(name, handler) { handlers[name] = handler; },
};
vm.runInNewContext(fs.readFileSync('web/miau-sw.js', 'utf8'),
  { self, importScripts() {}, URL, indexedDB, Promise, Object });

async function push() {
  let pending;
  handlers.push({
    data: { json: () => ({ title: 'test', body: 'test' }) },
    waitUntil(promise) { pending = promise; },
  });
  await pending;
}

(async () => {
  await push();
  assert.equal(shown, 0);
  const first = await window.miauPush.deliveryEpoch();
  assert.equal(first, 0);
  assert.equal(await window.miauPush.deliveryEnabled(true, first), true);
  await push();
  assert.equal(shown, 1);
  await window.miauPush.deliveryEnabled(false);
  assert.equal(await window.miauPush.deliveryEnabled(true, first), false);
  await push();
  assert.equal(shown, 1);
  const next = await window.miauPush.deliveryEpoch();
  assert.equal(next, 1);
  assert.equal(await window.miauPush.deliveryEnabled(true, next), true);
  await push();
  assert.equal(shown, 2);
  console.log('PASS: disabled/missing gate, stale lease rejection and fresh lease');
})().catch((error) => { console.error(error); process.exitCode = 1; });
