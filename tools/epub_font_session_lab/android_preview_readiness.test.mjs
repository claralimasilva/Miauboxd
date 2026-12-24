import { test } from 'node:test';
import assert from 'node:assert/strict';
import { allRequiredFacesReady } from '../../web/epub_font_session/bootstrap.mjs';

test('Android preview requires exactly every face before ready', () => {
  const snapshot = {fonts: [
    {alias: 'MiauFace1'}, {alias: 'MiauFace2'}, {alias: 'MiauFace3'},
  ]};
  assert.equal(allRequiredFacesReady(snapshot, {faces:['MiauFace3','MiauFace1','MiauFace2']}), true);
  for (const faces of [[], ['MiauFace3'], ['MiauFace1','MiauFace2'],
    ['MiauFace1','MiauFace1','MiauFace3'], ['MiauFace1','MiauFace2','MiauFace4']]) {
    assert.equal(allRequiredFacesReady(snapshot,{faces}), false);
  }
  assert.equal(allRequiredFacesReady(snapshot, null), false);
});

test('actual host strict readiness falls back, closes frame and wipes untransferred bytes', async () => {
  const original = {document: globalThis.document, window: globalThis.window,
    location: globalThis.location, fetch: globalThis.fetch};
  const callbacks = new Map();
  const messages = [];
  const frame = {
    style: {}, contentWindow: {postMessage: (...args) => messages.push(args)},
    setAttribute() {}, remove() {},
  };
  try {
    globalThis.document = {createElement: () => frame};
    globalThis.window = {
      addEventListener: (type, fn) => callbacks.set(type, fn),
      removeEventListener: (type) => callbacks.delete(type),
    };
    globalThis.location = new URL('file:///');
    globalThis.fetch = async () => ({ok: true, text: async () => '/* fixture */'});
    const container = {style: {}, append() {}};
    const bytes = new Uint8Array([7, 8, 9]);
    let ready = 0, fallback = 0;
    const snapshot = {fonts: [{alias:'MiauFace1',bytes:bytes.buffer},
      {alias:'MiauFace2',bytes:new ArrayBuffer(1)}]};
    const close = globalThis.miauMountIsolatedEpub(container,snapshot,
      () => ready++, () => fallback++, () => {}, () => {}, true);
    for(let i=0; i<100 && !callbacks.has('message'); i++) {
      await new Promise(resolve => setTimeout(resolve, 5));
    }
    assert.equal(callbacks.has('message'),true);
    callbacks.get('message')({source:frame.contentWindow,origin:'null',
      data:{type:'miau:booted'}});
    callbacks.get('message')({source:frame.contentWindow,origin:'null',
      data:{type:'miau:ready',detail:{faces:['MiauFace1']}}});
    assert.equal(ready,0);
    assert.equal(fallback,1);
    assert.equal(frame.style.visibility,'hidden');
    assert.equal(messages.at(-1)[0].type,'miau:close');
    assert.deepEqual([...bytes],[0,0,0]);
    callbacks.get('message')({source:frame.contentWindow,origin:'null',
      data:{type:'miau:closed'}});
    close();
  } finally {
    Object.assign(globalThis,original);
  }
});
