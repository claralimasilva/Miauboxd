// Node-only test of the PWA update: service worker with simulated Cache API and
// HTTP, and the update notice with a minimal DOM. Fictitious files only.
const vm = require('node:vm');
const fs = require('node:fs');
const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const test = require('node:test');

const root = 'https://miauboxd.vercel.app/';
const chrome = 'Mozilla/5.0 Chrome/140.0.0.0 Safari/537.36';
const sha = (text) => createHash('sha256').update(text).digest('hex');
const hashes = (files) =>
  Object.fromEntries(Object.entries(files).map(([name, text]) => [name, sha(text)]));

class FakeCaches {
  stores = new Map();
  async has(name) { return this.stores.has(name); }
  async keys() { return [...this.stores.keys()]; }
  async delete(name) { return this.stores.delete(name); }
  async open(name) {
    if (!this.stores.has(name)) this.stores.set(name, new Map());
    const store = this.stores.get(name);
    return { put: async (url, response) => { store.set(url, await response.text()); } };
  }
  async match(url, { cacheName }) {
    const text = this.stores.get(cacheName)?.get(url);
    return text === undefined ? undefined : new Response(text);
  }
  names() { return [...this.stores.keys()].filter((key) => key.startsWith('miauboxd-shell-')); }
}

const engines = {
  full: { 'canvaskit/canvaskit.wasm': 'full engine 1' },
  chromium: { 'canvaskit/chromium/canvaskit.wasm': 'chromium engine 1' },
};
const v1 = { 'index.html': 'shell', 'main.dart.js': 'code 1', 'assets/a.png': 'image a' };
const v2 = { ...v1, 'main.dart.js': 'code 2' };

/// One browser profile: storage and tabs shared by successive workers.
function browser({ userAgent = chrome } = {}) {
  const env = { caches: new FakeCaches(), clients: [], requests: [], server: {}, stale: {} };
  const all = () => Object.assign({}, ...Object.values(engines));
  env.deploy = (files) => { env.server = { ...all(), ...files }; };
  env.fetch = async (request) => {
    const url = typeof request === 'string' ? request : request.url;
    const name = url.slice(root.length);
    env.requests.push(name);
    if (env.fail === name) throw new TypeError('network');
    const text = request.cache !== 'reload' && env.stale[name] || env.server[name];
    return text === undefined ? new Response('', { status: 404 }) : new Response(text);
  };
  env.worker = (build, files, registration = {}) => {
    const handlers = {};
    const self = {
      registration: { scope: root, ...registration },
      navigator: { userAgent },
      MIAU_BUILD: build,
      MIAU_PUBLIC_ASSETS: hashes(files),
      MIAU_ENGINES: { full: hashes(engines.full), chromium: hashes(engines.chromium) },
      clients: { matchAll: async () => env.clients, claim: async () => {} },
      skipWaiting: async () => { env.skipped = build; },
      addEventListener(name, handler) { handlers[name] = handler; },
    };
    vm.runInNewContext(fs.readFileSync('web/miau-sw.js', 'utf8'), {
      self, caches: env.caches, fetch: env.fetch, crypto, Request, Response, URL,
      Intl: userAgent === chrome ? { v8BreakIterator() {}, Segmenter() {} } : { Segmenter() {} },
      importScripts() {},
    });
    const fire = async (name, event = {}) => {
      let pending;
      handlers[name]({ ...event, waitUntil(promise) { pending = promise; } });
      await pending;
    };
    return {
      install: () => fire('install'),
      activate: () => fire('activate'),
      message: (data) => fire('message', { data }),
      async get(name, { clientId = 'new', mode = 'no-cors' } = {}) {
        let response;
        handlers.fetch({
          clientId,
          request: { url: root + name, method: 'GET', mode, headers: new Headers() },
          respondWith(promise) { response = promise; },
        });
        return response === undefined ? undefined : (await response).text();
      },
    };
  };
  return env;
}

async function installed(options) {
  const env = browser(options);
  env.deploy(v1);
  const worker = env.worker('one', v1);
  await worker.install();
  await worker.activate();
  env.requests.length = 0;
  return { env, worker };
}

test('an update downloads only what changed, plus the shell', async () => {
  const { env } = await installed();
  env.deploy(v2);
  const next = env.worker('two', v2);
  await next.install();
  assert.deepEqual(env.requests.sort(), ['index.html', 'main.dart.js']);
  await next.activate();
  assert.deepEqual(env.caches.names(), ['miauboxd-shell-two']);
  assert.equal(await next.get('main.dart.js'), 'code 2');
  assert.equal(await next.get('assets/a.png'), 'image a');
  assert.equal(await next.get('', { mode: 'navigate' }), 'shell');
});

test('a cache without hashes is reused only where its bytes match', async () => {
  const env = browser();
  const legacy = await env.caches.open('miauboxd-shell-legacy');
  await legacy.put(root + 'assets/a.png', new Response('corrupted'));
  await legacy.put(root + 'canvaskit/chromium/canvaskit.wasm', new Response('chromium engine 1'));
  env.deploy(v2);
  const next = env.worker('two', v2);
  await next.install();
  assert.deepEqual(env.requests.sort(), ['assets/a.png', 'index.html', 'main.dart.js']);
  await next.activate();
  assert.equal(await next.get('assets/a.png'), 'image a');
  assert.deepEqual(env.caches.names(), ['miauboxd-shell-two']);
});

test('a partial failure discards the new build and keeps the active one', async () => {
  const { env, worker } = await installed();
  env.deploy(v2);
  env.fail = 'main.dart.js';
  await assert.rejects(env.worker('two', v2).install());
  assert.deepEqual(env.caches.names(), ['miauboxd-shell-one']);
  assert.equal(await worker.get('main.dart.js'), 'code 1');
  // Reinstalling the active build must not delete it either.
  env.fail = 'index.html';
  await assert.rejects(env.worker('one', v1).install());
  assert.equal(await worker.get('main.dart.js'), 'code 1');
  env.fail = null;
  await env.worker('two', v2).install();
});

test('stale HTTP cache is bypassed and a mismatched deploy is refused', async () => {
  const { env } = await installed();
  env.deploy(v2);
  env.stale['main.dart.js'] = 'code 1';
  const next = env.worker('two', v2);
  await next.install();
  await next.activate();
  assert.equal(await next.get('main.dart.js'), 'code 2');
  env.deploy({ ...v2, 'main.dart.js': 'code 4' });
  await assert.rejects(env.worker('three', { ...v2, 'main.dart.js': 'code 3' }).install());
  assert.deepEqual(env.caches.names(), ['miauboxd-shell-two']);
});

test('each browser stores one engine; the other is verified and kept on demand', async () => {
  for (const [userAgent, own, other] of [
    [chrome, 'canvaskit/chromium/canvaskit.wasm', 'canvaskit/canvaskit.wasm'],
    ['Mozilla/5.0 Firefox/150.0', 'canvaskit/canvaskit.wasm', 'canvaskit/chromium/canvaskit.wasm'],
  ]) {
    const { env, worker } = await installed({ userAgent });
    assert.ok(await worker.get(own));
    assert.deepEqual(env.requests, []);
    assert.ok(await worker.get(other));
    assert.ok(await worker.get(other));
    assert.deepEqual(env.requests, [other]);
    // Unlisted files are not intercepted: the browser goes to the network.
    assert.equal(await worker.get('canvaskit/skwasm.wasm'), undefined);
    assert.equal(await worker.get('canvaskit/canvaskit.js.symbols'), undefined);
  }
  const { env, worker } = await installed();
  env.server['canvaskit/canvaskit.wasm'] = 'full engine 2';
  await assert.rejects(worker.get('canvaskit/canvaskit.wasm'));
});

test('open tabs keep their own build until they are gone', async () => {
  const { env } = await installed();
  env.clients = [{ id: 'old-tab' }];
  const changed = { ...v2, 'assets/a.png': 'image b' };
  env.deploy(changed);
  const next = env.worker('two', changed);
  await next.install();
  await next.message('miau-skip-waiting');
  assert.equal(env.skipped, 'two');
  await next.activate();
  assert.equal(await next.get('assets/a.png', { clientId: 'old-tab' }), 'image a');
  assert.equal(await next.get('assets/a.png', { clientId: 'new-tab' }), 'image b');
  // The pin survives a worker restart.
  const restarted = env.worker('two', changed);
  assert.equal(await restarted.get('assets/a.png', { clientId: 'old-tab' }), 'image a');
  env.clients = [{ id: 'new-tab' }];
  await restarted.message('miau-loaded');
  assert.deepEqual(env.caches.names(), ['miauboxd-shell-two']);
});

test('activation never deletes the cache another build is filling', async () => {
  const { env } = await installed();
  env.deploy(v2);
  const next = env.worker('two', v2, { installing: {} });
  await next.install();
  await env.caches.open('miauboxd-shell-three');
  await next.activate();
  assert.ok(await env.caches.has('miauboxd-shell-three'));
});

/// Runs miau-push.js in a tab controlled by a worker, with one update waiting.
async function tab({ controller = { postMessage() {} } } = {}) {
  const byId = {};
  const element = (tag) => ({
    tag, children: [], style: {}, attributes: {},
    setAttribute(name, value) { this.attributes[name] = value; },
    addEventListener() {},
    append(...children) {
      this.children.push(...children);
      for (const child of children) if (child.id) byId[child.id] = child;
    },
    remove() { delete byId[this.id]; },
  });
  const listeners = {};
  const page = { reloads: 0, messages: [], timers: [] };
  const waiting = { postMessage: (data) => page.messages.push(data) };
  const registration = { waiting, active: {}, addEventListener() {} };
  let load;
  const window = { isSecureContext: true, addEventListener(_, handler) { load = handler; } };
  const container = {
    controller,
    register: async () => registration,
    addEventListener(name, handler) { listeners[name] = handler; },
    removeEventListener() {},
  };
  const document = {
    baseURI: root, body: element('body'),
    createElement: element, getElementById: (id) => byId[id],
  };
  vm.runInNewContext(fs.readFileSync('web/miau-push.js', 'utf8'), {
    window, document, URL, navigator: { serviceWorker: container },
    location: { reload() { page.reloads++; } },
    setTimeout: (action) => page.timers.push(action),
  });
  load();
  await new Promise(setImmediate);
  page.notice = () => byId['miau-update'];
  page.text = () => page.notice().children[1].textContent;
  page.tap = () => page.notice().children[2].children[0].onclick();
  page.change = () => listeners.controllerchange();
  return page;
}

test('only the tapped tab reloads, and only once', async () => {
  const page = await tab();
  assert.match(page.text(), /Nova versão/);
  assert.deepEqual(page.messages, []);
  page.tap();
  assert.deepEqual(page.messages, ['miau-skip-waiting']);
  assert.equal(page.reloads, 0);
  page.change();
  page.change();
  assert.equal(page.reloads, 1);
});

test('another tab is told, never reloaded by itself', async () => {
  const page = await tab();
  page.change();
  assert.equal(page.reloads, 0);
  assert.match(page.text(), /outra aba/);
  page.tap();
  assert.equal(page.reloads, 1);
});

test('a late activation after the timeout does not reload', async () => {
  const page = await tab();
  page.tap();
  page.timers[0]();
  page.change();
  assert.equal(page.reloads, 0);
});

test('the first installation shows nothing', async () => {
  const page = await tab({ controller: null });
  page.change();
  assert.equal(page.notice(), undefined);
  assert.equal(page.reloads, 0);
});
