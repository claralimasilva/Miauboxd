import { test } from 'node:test';
import assert from 'node:assert/strict';
import { allRequiredFacesReady } from '../../web/epub_font_session/bootstrap.mjs';
import { mountIsolatedSection } from '../../web/epub_font_session/section_host.mjs';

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
    assert.doesNotMatch(frame.srcdoc, /unsafe-inline/);
    assert.equal(messages.at(-1)[0].type,'miau:close');
    assert.deepEqual([...bytes],[0,0,0]);
    callbacks.get('message')({source:frame.contentWindow,origin:'null',
      data:{type:'miau:closed'}});
    close();
  } finally {
    Object.assign(globalThis,original);
  }
});

test('section document applies sanitized theme and block styles and rejects invalid theme', async () => {
  const {readFileSync} = await import('node:fs');
  const vm = await import('node:vm');
  const sessionSrc = readFileSync(
    new URL('../../web/epub_font_session/transient_font_session.mjs', import.meta.url), 'utf8',
  ).replace(/^export /gm, '');
  const docSrc = readFileSync(
    new URL('../../web/epub_font_session/section_document.mjs', import.meta.url), 'utf8',
  );
  const makeFace = (permission) => {
    const bytes = new ArrayBuffer(48);
    const view = new DataView(bytes);
    view.setUint32(0, 0x00010000);
    view.setUint16(4, 1);
    view.setUint32(12, 0x4f532f32);
    view.setUint32(20, 28);
    view.setUint32(24, 20);
    view.setUint16(36, permission);
    return bytes;
  };
  const runChild = async (messageData) => {
    const listeners = new Map();
    const sent = [];
    const rootProps = new Map();
    const bodyChildren = [];
    const parent = {postMessage: (msg) => sent.push(msg)};
    let caret = null;
    const textNodes = new WeakMap();
    const makeNode = (tag) => ({
      tag,
      textContent: '',
      get firstChild() {
        if (!textNodes.has(this)) textNodes.set(this, {data: this.textContent, owner: this});
        return textNodes.get(this);
      },
      className: '',
      dataset: {},
      style: {},
      children: [],
      classList: {set: new Set(), add(c) { this.set.add(c); }},
      append(child) { this.children.push(child); },
    });
    const context = vm.createContext({
      ArrayBuffer, DataView, Uint8Array, Set, Promise, Math, Number, String,
      setTimeout, clearTimeout,
      parent,
      innerWidth: 360,
      innerHeight: 640,
      scrollY: 0,
      scrollTo({top}) { context.scrollY = Math.max(0, top); },
      getSelection: () => ({isCollapsed: true}),
      FontFace: class { async load() {} },
      document: {
        fonts: new Set(),
        documentElement: {style: {setProperty: (k, v) => rootProps.set(k, v)}},
        body: {
          append: (n) => bodyChildren.push(n),
          replaceChildren: () => { bodyChildren.length = 0; },
        },
        createElement: makeNode,
        caretRangeFromPoint: () => caret,
        createRange: () => ({
          setStart(node, offset) { this.node = node; this.offset = offset; },
          setEnd() {},
          getClientRects() {
            const size = Number.parseFloat(this.node.owner.style.fontSize) || 40;
            const top = this.offset * size / 2 - context.scrollY;
            return [{top, bottom: top + size, left: 20, right: 40, width: 20, height: size}];
          },
        }),
      },
      addEventListener: (type, fn) => listeners.set(type, fn),
    });
    vm.runInContext(sessionSrc + '\n' + docSrc, context);
    await listeners.get('message')({source: parent, data: messageData});
    return {sent, rootProps, bodyChildren, context,
      setCaret: (value) => { caret = value; },
      message: (data) => listeners.get('message')({source: parent, data})};
  };

  const ok = await runChild({
    type: 'miau:section',
    theme: {
      fontSize: 22,
      effectiveBodySize: 44,
      effectiveHeadingSize: 50,
      lineHeight: 1.8,
      sideMargin: 26,
      topMargin: 14,
      ink: 0xFF392B21,
      paper: 0xFFF5E8CB,
      dark: false,
    },
    fonts: [
      {alias: 'MiauFace1', permission: 4, weight: 700, bytes: makeFace(4)},
      {alias: 'MiauFace2', permission: 0, weight: 400, bytes: makeFace(0)},
    ],
    parts: [
      {
        tag: 'p',
        text: 'Capítulo 1',
        effectiveSize: 77.5,
        alias: 'MiauFace1',
        genericFamily: 'monospace',
        weight: 700,
        style: {align: 'center', indent: 0, topMargin: 12, rightMargin: 0, bottomMargin: 10, leftMargin: 0, lineHeight: 1},
      },
      {
        tag: 'p',
        text: 'Corpo do capítulo',
        alias: 'MiauFace2',
        weight: 400,
        style: {align: 'left', indent: 20, topMargin: 0, rightMargin: 0, bottomMargin: 8, leftMargin: 0},
      },
    ],
  });
  assert.equal(ok.sent.at(-1).type, 'miau:ready');
  assert.deepEqual([...ok.sent.at(-1).detail.faces], ['MiauFace1', 'MiauFace2']);
  assert.equal(ok.rootProps.get('--miau-font-size'), '44px');
  assert.equal(ok.rootProps.get('--miau-heading-size'), '50px');
  assert.equal(ok.rootProps.get('--miau-side-margin'), '26px');
  assert.equal(ok.rootProps.get('--miau-paper'), 'rgb(245,232,203)');
  const column = ok.bodyChildren[0];
  assert.equal(column.className, 'miau-column');
  assert.equal(column.children[0].dataset.face, 'MiauFace1');
  assert.equal(column.children[0].style.fontFamily, 'MiauFace1, monospace');
  assert.equal(column.children[0].style.textAlign, 'center');
  assert.equal(column.children[0].style.fontSize, '77.5px');
  assert.equal(column.children[0].style.lineHeight, '1');
  assert.equal(column.children[0].style.margin, '12px 0px 10px 0px');
  assert.equal(column.children[1].dataset.face, 'MiauFace2');
  assert.equal(column.children[1].style.textIndent, '20px');

  // Actual isolated child: a user has scrolled down to a measured glyph in
  // the body; change its size and margin without loading faces or replacing DOM.
  const oldBlock = column.children[1];
  ok.context.scrollY = 100;
  ok.setCaret({startContainer: oldBlock.firstChild, startOffset: 10});
  const beforeTop = 10 * 40 / 2 - ok.context.scrollY;
  const theme = {fontSize: 24, effectiveBodySize: 48, effectiveHeadingSize: 54,
    lineHeight: 1.8, sideMargin: 36, topMargin: 14, ink: 0xFF392B21,
    paper: 0xFFF5E8CB, dark: false};
  const changed = [{effectiveSize: 85}, {effectiveSize: 48}];
  await ok.message({type:'miau:reflow', id: 1, expires: Date.now() + 1000, theme, parts: changed});
  assert.equal(ok.sent.at(-1).type, 'miau:reflowResult');
  assert.equal(ok.sent.at(-1).detail.applied, true);
  assert.equal(column.children[1], oldBlock);
  assert.equal(oldBlock.dataset.face, 'MiauFace2');
  assert.equal(10 * 48 / 2 - ok.context.scrollY, beforeTop);
  assert.equal(ok.rootProps.get('--miau-side-margin'), '36px');
  const keepY = ok.context.scrollY;
  ok.setCaret(null);
  await ok.message({type:'miau:reflow', id: 2, expires: Date.now() + 1000,
    theme: {...theme, sideMargin: 50}, parts: changed});
  assert.equal(ok.sent.at(-1).detail.applied, false);
  assert.equal(ok.rootProps.get('--miau-side-margin'), '36px');
  assert.equal(ok.context.scrollY, keepY);
  ok.setCaret({startContainer: oldBlock.firstChild, startOffset: 10});
  await ok.message({type:'miau:reflow', id: 3, expires: Date.now() - 1,
    theme: {...theme, sideMargin: 51}, parts: changed});
  assert.equal(ok.sent.at(-1).detail.applied, false);
  await ok.message({type:'miau:reflow', id: 4, expires: Date.now() + 1000,
    theme, parts: [{effectiveSize: 500}, changed[1]]});
  assert.equal(ok.sent.at(-1).detail.applied, false);
  assert.equal(ok.context.scrollY, keepY);
  assert.equal(oldBlock.style.fontSize, '48px');

  const bad = await runChild({
    type: 'miau:section',
    theme: {fontSize: 999, lineHeight: 1.8, sideMargin: 18, topMargin: 8, ink: 0, paper: 0, dark: false},
    fonts: [{alias: 'MiauFace1', permission: 4, weight: 400, bytes: makeFace(4)}],
    parts: [{tag: 'p', text: 'A', alias: 'MiauFace1', weight: 400}],
  });
  assert.equal(bad.sent.at(-1).type, 'miau:failed');

  for (const sizes of [
    {effectiveBodySize: 44}, // Pair required.
    {effectiveBodySize: 1000, effectiveHeadingSize: 50},
    {effectiveBodySize: 44, effectiveHeadingSize: Infinity},
  ]) {
    const invalidScale = await runChild({
      type: 'miau:section',
      theme: {fontSize: 22, lineHeight: 1.8, sideMargin: 18, topMargin: 8,
        ink: 0, paper: 0, dark: false, ...sizes},
      fonts: [{alias: 'MiauFace1', permission: 4, weight: 400, bytes: makeFace(4)}],
      parts: [{tag: 'p', text: 'A', alias: 'MiauFace1', weight: 400}],
    });
    assert.equal(invalidScale.sent.at(-1).type, 'miau:failed');
  }

  for (const size of [0, 161, NaN, Infinity, '52px']) {
    const rejected = await runChild({
      type: 'miau:section',
      theme: {fontSize: 22, lineHeight: 1.8, sideMargin: 18, topMargin: 8,
        effectiveBodySize: 44, effectiveHeadingSize: 50, ink: 0, paper: 0, dark: false},
      fonts: [{alias: 'MiauFace1', permission: 4, weight: 400, bytes: makeFace(4)}],
      parts: [{tag: 'p', text: 'A', alias: 'MiauFace1', weight: 400, effectiveSize: size}],
    });
    assert.equal(rejected.sent.at(-1).type, 'miau:failed');
  }

  const web = await runChild({
    type: 'miau:section',
    fonts: [{alias: 'MiauFace1', permission: 4, weight: 400, bytes: makeFace(4)}],
    parts: [{tag: 'p', text: 'A', alias: 'MiauFace1', weight: 400}],
  });
  assert.equal(web.sent.at(-1).type, 'miau:ready');
  assert.equal(web.bodyChildren[0].tag, 'p');
  assert.equal(web.rootProps.size, 0);
  const webFs0 = await runChild({
    type: 'miau:section',
    fonts: [{alias: 'MiauFace1', permission: 0, weight: 400, bytes: makeFace(0)}],
    parts: [{tag: 'p', text: 'A', alias: 'MiauFace1', weight: 400}],
  });
  assert.equal(webFs0.sent.at(-1).type, 'miau:failed');
});

test('reflow mailbox accepts only the current opaque child and contains no font or text bytes', () => {
  const original = {document: globalThis.document, window: globalThis.window};
  const messages = [];
  const frame = {style: {}, setAttribute() {}, remove() {},
    contentWindow: {postMessage: (msg) => messages.push(msg)}};
  let listener;
  const replies = [];
  try {
    globalThis.document = {createElement: () => frame};
    globalThis.window = {addEventListener: (_, fn) => listener = fn,
      removeEventListener() {}};
    const close = mountIsolatedSection({append() {}}, 'fixture',
      {fonts: [], parts: [{text:'private'}]}, {
        reflowResult: (id, applied) => replies.push([id, applied]),
      });
    assert.equal(close.reflow(1, Date.now() + 1000, {}), false);
    listener({source:frame.contentWindow, origin:'null', data:{type:'miau:booted'}});
    listener({source:frame.contentWindow, origin:'null', data:{type:'miau:ready'}});
    const appearance = {theme: {fontSize:24}, parts:[{effectiveSize:48}]};
    assert.equal(close.reflow(1, Date.now() + 1000, appearance), true);
    assert.equal(close.reflow(2, Date.now() + 1000, appearance), true);
    const sent = messages.at(-1);
    assert.deepEqual(Object.keys(sent).sort(), ['expires','id','parts','theme','type']);
    assert.equal(JSON.stringify(sent).includes('private'), false);
    const respond = (id, origin='null', source=frame.contentWindow) => listener({
      source, origin, data:{type:'miau:reflowResult', detail:{id,applied:true}},
    });
    respond(1); // stale request
    respond(2, 'https://miau-epub.invalid'); // wrong origin
    respond(2, 'null', {}); // wrong frame
    assert.deepEqual(replies, []);
    respond(2);
    respond(2); // already consumed
    assert.deepEqual(replies, [[2,true]]);
    close();
    assert.equal(close.reflow(3, Date.now()+1000, appearance), false);
    respond(3);
    assert.deepEqual(replies, [[2,true]]);
    listener({source:frame.contentWindow,origin:'null',data:{type:'miau:closed'}});
  } finally {Object.assign(globalThis, original);}
});
