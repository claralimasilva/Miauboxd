// Drives the QA app on a disposable emulator: real touches through adb, real
// WebView state through DevTools. ADB_OUT receives the evidence.
//   BOOK=f.json ADB_OUT=dir node android.cjs
const {execFileSync, spawn} = require('child_process');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const {walk} = require('./walk.cjs');

const APP = 'com.clara.miauboxd.viewportqa';
const out = process.env.ADB_OUT;
const book = JSON.parse(fs.readFileSync(process.env.BOOK));
// The app runs in the dark theme; looks sent from here keep it.
const night = JSON.parse(book.dark);
for (const key of Object.keys(book.looks)) {
  const look = JSON.parse(book.looks[key]);
  Object.assign(look.theme, {ink: night.theme.ink, paper: night.theme.paper, dark: true});
  look.styles.forEach((s) => { s.ink = s.paper = null; });
  book.looks[key] = JSON.stringify(look);
}
const text = book.chapters.map((c) => JSON.parse(c).blocks.map((b) => b[0]).join('')).join('');
const adb = (...args) => execFileSync('adb', args, {encoding: 'utf8', timeout: 60000}).trim();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Only a run that reaches the end can succeed; a lost connection must not.
process.exitCode = 1;
const results = [];
const check = async (name, run) => {
  try {
    const note = await run();
    results.push({name, ok: true, note});
  } catch (error) {
    results.push({name, ok: false, note: String(error.message).slice(0, 600)});
  }
  const last = results.at(-1);
  console.log(`${last.ok ? 'ok' : 'FALHOU'} - ${name}${last.note ? ` (${last.note})` : ''}`);
};

// Screen video while `act` runs, reduced to brightness and text share per
// frame. Only the middle is measured: the system bars never change.
async function record(name, seconds, act) {
  const video = path.join(out, `${name}.mp4`);
  const tape = spawn('adb', ['shell', 'screenrecord', '--time-limit', `${seconds}`, `/sdcard/${name}.mp4`]);
  const ended = new Promise((r) => tape.on('exit', r));
  await sleep(1500);
  await act();
  await ended;
  adb('pull', `/sdcard/${name}.mp4`, video);
  const size = 90 * 200;
  const raw = execFileSync('ffmpeg', ['-v', 'error', '-i', video, '-vf',
    'crop=iw:ih*0.7:0:ih*0.15,scale=90:200', '-fps_mode', 'passthrough', '-pix_fmt', 'gray',
    '-f', 'rawvideo', '-'], {maxBuffer: 1e9});
  const frames = [];
  for (let at = 0; at + size <= raw.length; at += size) {
    let sum = 0, ink = 0;
    for (let i = at; i < at + size; i++) { sum += raw[i]; if (raw[i] > 60) ink++; }
    frames.push({bright: sum / (255 * size), ink: ink / size});
  }
  return frames;
}
const brightest = (frames) => Number(Math.max(...frames.map((f) => f.bright)).toFixed(3));

async function connect() {
  let list = [];
  for (let i = 0; i < 60; i++) {
    const socket = adb('shell', 'cat /proc/net/unix').match(/webview_devtools_remote_\d+/)?.[0];
    if (socket) {
      adb('forward', 'tcp:9333', `localabstract:${socket}`);
      list = await fetch('http://127.0.0.1:9333/json/list').then((r) => r.json()).catch(() => []);
      if (list.some((t) => t.url?.includes('miau-viewport'))) break;
    }
    await sleep(1000);
  }
  const target = list.find((t) => t.url?.includes('miau-viewport'));
  assert.ok(target, 'WebView não apareceu no DevTools');
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((yes, no) => { socket.onopen = yes; socket.onerror = no; });
  const calls = new Map(), contexts = [];
  let id = 0;
  socket.onmessage = ({data}) => {
    const m = JSON.parse(data);
    if (m.id) { calls.get(m.id)?.(m); calls.delete(m.id); }
    // The sandboxed frame may live in this target or in its own child session.
    if (m.method === 'Target.attachedToTarget') {
      call('Runtime.enable', {}, m.params.sessionId);
    }
    if (m.method === 'Runtime.executionContextCreated') {
      contexts.push({id: m.params.context.id, session: m.sessionId});
    }
  };
  socket.onclose = () => {
    console.error('FALHOU - a conexão com o WebView caiu');
    // Says whether the app crashed or Android ended it, and why.
    try {
      console.error(adb('logcat', '-d', '-s', 'ActivityManager:I', 'AndroidRuntime:E', 'libc:F').split('\n')
        .filter((line) => line.includes(APP) || / (E AndroidRuntime|F libc)/.test(line)).slice(-12).join('\n'));
    } catch (_) { /* the evidence still has the whole log */ }
    process.exit(1);
  };
  const call = (method, params = {}, sessionId) => new Promise((yes) => {
    calls.set(++id, yes);
    socket.send(JSON.stringify({id, method, params, sessionId}));
  });
  await call('Target.setAutoAttach', {autoAttach: true, waitForDebuggerOnStart: false, flatten: true});
  await call('Runtime.enable');
  const run = async (context, f, args) => {
    const {result, error} = await call('Runtime.evaluate', {
      expression: `(${f})(...${JSON.stringify(args)})`, contextId: context.id,
      awaitPromise: true, returnByValue: true, allowUnsafeEvalBlockedByCSP: false,
    }, context.session);
    if (error || result.exceptionDetails) {
      throw Error(error?.message ?? result.exceptionDetails.exception?.description ?? 'evaluate');
    }
    return result.result.value;
  };
  for (let i = 0; i < 40; i++) {
    for (const context of contexts) {
      const found = await run(context, () => typeof loaded !== 'undefined' && ready, []).catch(() => false);
      if (found) return (f, ...args) => run(context, f, args);
    }
    await sleep(500);
  }
  throw Error(`leitor não ficou pronto (${contexts.length} contextos)`);
}

async function main() {
  fs.mkdirSync(out, {recursive: true});
  adb('shell', 'wm', 'user-rotation', 'lock', '0');
  adb('shell', 'cmd', 'uimode', 'night', 'yes');
  adb('logcat', '-c');
  adb('shell', 'am', 'start', '-W', '-n', `${APP}/.MainActivity`);
  const [w, h] = adb('shell', 'wm', 'size').match(/(\d+)x(\d+)\s*$/).slice(1).map(Number);
  await sleep(5000);
  await check('abrir o livro no escuro não pisca branco', async () => {
    const frames = await record('abertura', 14, async () => {
      adb('shell', 'input', 'tap', `${w / 2 | 0}`, `${h / 2 | 0}`);
    });
    const note = `${frames.length} quadros, brilho máximo ${brightest(frames)}`;
    assert.ok(frames.length >= 3 && brightest(frames) < .4, note);
    return note;
  });
  const page = await connect();
  const idle = async () => {
    await sleep(700);
    for (let i = 0; i < 100; i++) {
      if (await page(() => !moving && !touching && !owed && !jump && !requested.size)) return;
      await sleep(50);
    }
    throw Error('leitor não parou');
  };
  const spot = () => page(() => ({at: [anchor.chapter, anchor.block, anchor.offset], mode,
    page: mode === 'pages' ? shown - find(anchor.chapter).start : null, pages: find(anchor.chapter).pages,
    seen: (() => { const r = glyph(find(anchor.chapter).blocks[anchor.block], anchor.offset);
      return r.left >= 0 && r.right <= width && r.top >= 0 && r.bottom <= height; })()}));
  const go = async (chapter, block, offset = 0) => {
    await page((at) => commands.go({at}), {chapter, block, offset});
    await idle();
  };
  const shot = (name) => fs.writeFileSync(path.join(out, `${name}.png`),
    execFileSync('adb', ['exec-out', 'screencap', '-p'], {maxBuffer: 5e7}));
  await idle();
  console.log(await page(() => navigator.userAgent), await page(() => [innerWidth, innerHeight, devicePixelRatio]));
  shot('1-abertura');

  await check('fontes do livro carregadas uma vez', async () => {
    const fonts = await page(() => {
      window.seen = {loading: 0, inside: 0, view};
      document.fonts.addEventListener('loading', () => { seen.loading++; });
      new MutationObserver((l) => l.forEach((m) => { if (m.target !== strip) seen.inside++; }))
        .observe(strip, {subtree: true, childList: true, characterData: true, attributes: true});
      return [...document.fonts].map((f) => f.status);
    });
    assert.deepEqual(fonts, ['loaded', 'loaded']);
  });

  await check('percorre o livro sem cortar, perder ou repetir texto', async () => {
    const seen = await page(walk);
    assert.equal(seen.cut, '');
    assert.equal(seen.empty, 0);
    assert.ok(seen.read === text.replace(/\s+/g, ''), 'texto diferente do original');
    assert.ok(seen.most <= 3);
    return `${seen.pages} páginas`;
  });

  await check('gesto real vira uma página por vez, sem reconstruir', async () => {
    await go(1, 1);
    const before = await page(() => { window.kept = find(1).section; seen.inside = 0; return shown - find(1).start; });
    for (let i = 1; i <= 6; i++) {
      adb('shell', 'input', 'swipe', `${w * .85 | 0}`, `${h / 2 | 0}`, `${w * .2 | 0}`, `${h / 2 | 0}`, '120');
      await idle();
      assert.equal((await spot()).page, before + i);
    }
    // A tap goes through Flutter and back.
    const from = await page(() => shown);
    adb('shell', 'input', 'tap', `${w * .9 | 0}`, `${h / 2 | 0}`);
    // Give a slow emulator time to deliver it; a lost tap still fails below.
    for (let i = 0; i < 50 && !await page((from) => moving || shown !== from, from); i++) await sleep(100);
    await idle();
    assert.equal((await spot()).page, before + 7);
    assert.deepEqual(await page(() => [seen.inside, seen.loading, find(1).section === kept, document.fonts.size]),
      [0, 0, true, 2]);
  });
  shot('2-pagina');

  await check('girar a tela mantém a posição', async () => {
    const start = await spot();
    for (const [turn, size] of [['1', 'landscape'], ['0', 'portrait']]) {
      adb('shell', 'wm', 'user-rotation', 'lock', turn);
      for (let i = 0; i < 40 && await page(() => innerWidth > innerHeight) !== (size === 'landscape'); i++) await sleep(250);
      assert.equal(await page(() => innerWidth > innerHeight), size === 'landscape',
        `a tela não girou: ${adb('shell', 'dumpsys window displays | grep -m3 -i rotation')}`);
      await idle();
      const now = await spot();
      assert.deepEqual(now.at, start.at);
      assert.ok(now.seen);
      if (turn === '1') shot('3-paisagem');
    }
    assert.deepEqual(await spot(), start);
  });

  await check('letra, margem e modo mantêm a posição', async () => {
    const start = await spot();
    for (const key of ['34/52/pages', '14/4/pages', '24/18/scroll', '24/18/pages']) {
      await page((look) => commands.look(look), JSON.parse(book.looks[key]));
      await idle();
      const now = await spot();
      assert.deepEqual(now.at, start.at, key);
      assert.ok(now.seen, key);
    }
    shot('4-letra-24');
    await page((look) => commands.look(look), JSON.parse(book.looks['18/18/pages']));
    await idle();
    assert.equal((await spot()).page, start.page);
  });

  await check('entre capítulos nenhum quadro gravado fica vazio ou claro', async () => {
    await go(5, 0);
    await page(() => turn(-2, false));
    await idle();
    const frames = await record('viradas', 12, async () => {
      for (let i = 0; i < 4; i++) {
        adb('shell', 'input', 'swipe', `${w * .85 | 0}`, `${h / 2 | 0}`, `${w * .2 | 0}`, `${h / 2 | 0}`, '150');
        await sleep(900);
      }
    });
    assert.equal((await spot()).at[0], 5);
    const inks = frames.map((f) => f.ink).sort((x, y) => x - y);
    const note = `${frames.length} quadros, tinta mínima ${(inks[0] * 100).toFixed(1)}%, `
      + `mediana ${(inks[inks.length >> 1] * 100).toFixed(1)}%, brilho máximo ${brightest(frames)}`;
    assert.ok(frames.length >= 15, note);
    assert.ok(inks[0] > inks[inks.length >> 1] * .3, note);
    assert.ok(brightest(frames) < .4, note);
    return note;
  });

  await check('rolagem contínua atravessa capítulos com o dedo', async () => {
    await page((look) => commands.look(look), JSON.parse(book.looks['18/18/scroll']));
    await go(2, 0);
    for (let i = 0; i < 5; i++) {
      adb('shell', 'input', 'swipe', `${w / 2 | 0}`, `${h * .8 | 0}`, `${w / 2 | 0}`, `${h * .25 | 0}`, '250');
      await idle();
    }
    const now = await spot();
    assert.equal(now.mode, 'scroll');
    assert.ok(now.at[0] >= 4, JSON.stringify(now));
    shot('5-rolagem');
  });

  await check('modo página ignora gesto vertical', async () => {
    await page((look) => commands.look(look), JSON.parse(book.looks['18/18/pages']));
    await go(4, 6);
    const before = await spot();
    adb('shell', 'input', 'swipe', `${w / 2 | 0}`, `${h * .8 | 0}`, `${w / 2 | 0}`, `${h * .25 | 0}`, '200');
    await idle();
    assert.deepEqual(await spot(), before);
    assert.equal(await page(() => view.scrollTop + scrollY), 0);
  });

  await check('EPUB sem rede e sem script', async () => {
    const probe = await page(async () => {
      const attempt = async (f) => { try { await f(); return true; } catch (_) { return false; } };
      return [self.origin, await attempt(() => fetch('https://example.invalid/')),
        await attempt(() => fetch('https://miau-viewport.invalid/host.html')),
        await attempt(() => (0, eval)('1')), await attempt(() => parent.document.body)];
    });
    assert.deepEqual(probe, ['null', false, false, false, false]);
    assert.ok(!adb('shell', 'dumpsys', 'package', APP).includes('android.permission.INTERNET'));
  });

  fs.writeFileSync(path.join(out, 'resultado.json'), JSON.stringify(results, null, 1));
  process.exit(results.every((r) => r.ok) ? 0 : 1);
}
main().catch((error) => { console.error(error); process.exit(1); });
