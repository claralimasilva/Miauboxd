// Drives the app that opens picked files, through the real Android picker.
// Its WebView is closed to DevTools, so the checks use what anybody could see:
// the fixed words it logs, the picker's own screen and screenshots.
//   CASES=dir ADB_OUT=dir node android_arquivo.cjs
const {execFileSync} = require('child_process');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');

const APP = 'com.clara.miauboxd.viewportarquivo';
const {CASES: cases, ADB_OUT: out} = process.env;
const adb = (...args) => execFileSync('adb', args, {encoding: 'utf8', timeout: 60000}).trim();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const tap = (x, y) => adb('shell', 'input', 'tap', `${x | 0}`, `${y | 0}`);
const said = () => adb('logcat', '-d', '-s', 'flutter').match(/viewportarquivo .*/g)?.map((l) => l.trim().slice(16)) ?? [];
const front = () => adb('shell', 'dumpsys activity activities | grep -m1 -E "topResumedActivity|mResumedActivity" || true');
const shot = (name) => {
  const png = execFileSync('adb', ['exec-out', 'screencap', '-p'], {maxBuffer: 5e7});
  fs.writeFileSync(path.join(out, `arquivo-${name}.png`), png);
  return png;
};
// Middle of the screen, in grey: the system bars never count.
const middle = (png) => execFileSync('ffmpeg', ['-v', 'error', '-i', '-', '-vf',
  'crop=iw:ih*0.7:0:ih*0.15,scale=90:200', '-pix_fmt', 'gray', '-f', 'rawvideo', '-'], {input: png, maxBuffer: 1e8});
const changed = (a, b) => a.reduce((n, v, i) => n + (Math.abs(v - b[i]) > 25), 0) / a.length;

async function until(what, test, seconds = 40) {
  for (const end = Date.now() + seconds * 1000; Date.now() < end;) {
    const found = test();
    if (found) return found;
    await sleep(500);
  }
  shot('falha');
  throw Error(`${what} não aconteceu (${JSON.stringify(said())}; ${front()})`);
}
const nodes = () => {
  try {
    adb('shell', 'uiautomator', 'dump', '/sdcard/tela.xml');
    return adb('shell', 'cat', '/sdcard/tela.xml').match(/<node [^>]*>/g) ?? [];
  } catch (_) {
    return []; // The screen was still moving.
  }
};
const middleOf = (node) => {
  const [x0, y0, x1, y1] = node.match(/bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/).slice(1).map(Number);
  return [(x0 + x1) / 2, (y0 + y1) / 2];
};

let size;
async function openPicker() {
  await until('o app em primeiro plano', () => front().includes(APP));
  await sleep(1000);
  adb('logcat', '-c');
  tap(size[0] / 2, size[1] / 2);
  await until('o seletor do Android', () => /documentsui/i.test(front()));
}
async function choose(name) {
  // One file at a time in the folder: nothing else to scroll past.
  adb('shell', 'rm -f /sdcard/Download/*.epub');
  adb('push', path.join(cases, `${name}.epub`), `/sdcard/Download/${name}.epub`);
  await openPicker();
  const file = await until(`${name}.epub no seletor`, () => nodes().find((n) => n.includes(`text="${name}.epub"`)));
  tap(...middleOf(file));
}

const results = [];
async function check(name, run) {
  try {
    const note = await run();
    results.push({name, ok: true, note});
  } catch (error) {
    results.push({name, ok: false, note: String(error.message).slice(0, 600)});
    // Start clean, so one failure does not become many.
    adb('shell', 'am', 'force-stop', APP);
    adb('shell', 'am', 'start', '-W', '-n', `${APP}/.FileActivity`);
    await sleep(3000);
  }
  const last = results.at(-1);
  console.log(`${last.ok ? 'ok' : 'FALHOU'} - ${name}${last.note ? ` (${last.note})` : ''}`);
}

async function read(name) {
  await choose(name);
  await until('o livro abrir', () => said().includes('aberto'), 60);
  await sleep(1500);
  const first = middle(shot(`${name}-1`));
  adb('shell', 'input', 'swipe', `${size[0] * .85 | 0}`, `${size[1] / 2 | 0}`, `${size[0] * .2 | 0}`, `${size[1] / 2 | 0}`, '120');
  await sleep(2500);
  const second = middle(shot(`${name}-2`));
  tap(size[0] * .1, size[1] / 2);
  await sleep(2500);
  const back = middle(shot(`${name}-3`));
  const note = `virar mudou ${(changed(first, second) * 100).toFixed(1)}%, voltar ficou a ${(changed(first, back) * 100).toFixed(1)}%`;
  assert.ok(changed(first, second) > .02, note);
  assert.ok(changed(first, back) < .005, note);
  adb('shell', 'input', 'keyevent', 'KEYCODE_BACK');
  await until('o leitor fechar', () => said().includes('fechado'));
  assert.deepEqual(said(), ['aberto', 'fechado']);
  return note;
}

async function main() {
  fs.mkdirSync(out, {recursive: true});
  size = adb('shell', 'wm', 'size').match(/(\d+)x(\d+)\s*$/).slice(1).map(Number);
  adb('shell', 'wm', 'user-rotation', 'lock', '0');
  adb('shell', 'am', 'start', '-W', '-n', `${APP}/.FileActivity`);
  await sleep(5000);
  shot('inicio');

  await check('cancelar o seletor volta ao início', async () => {
    await openPicker();
    // Inside a folder the picker may first go up one level.
    for (let i = 0; i < 6 && !said().includes('cancelado'); i++) {
      if (/documentsui/i.test(front())) adb('shell', 'input', 'keyevent', 'KEYCODE_BACK');
      await sleep(1500);
    }
    assert.deepEqual(said(), ['cancelado']);
  });
  await check('arquivo válido abre, vira a página e fecha', () => read('valido'));
  await check('arquivo de exatos 32 MiB abre', () => read('limite'));
  for (const [name, reason] of [['excesso', 'grande'], ['truncado', 'formato'], ['bomba', 'formato']]) {
    await check(`arquivo recusado: ${name}`, async () => {
      await choose(name);
      await until('a recusa', () => said().length);
      assert.deepEqual(said(), [`recusado ${reason}`]);
      await sleep(800);
      shot(name);
    });
  }
  await check('depois das recusas, o válido ainda abre', () => read('valido'));

  await check('sem rede, acesso guardado, cópia ou depuração', async () => {
    const info = adb('shell', 'dumpsys', 'package', APP);
    assert.ok(!/android\.permission\.(INTERNET|ACCESS_NETWORK_STATE|\w*STORAGE|READ_MEDIA\w*)/.test(info));
    assert.ok(!/flags=\[[^\]]*\bDEBUGGABLE\b/.test(info));
    const grants = adb('shell', 'dumpsys activity permissions || true').split('targetPkg=').slice(1)
      .filter((l) => l.startsWith(APP) && /persisted=0x[1-9a-f]/.test(l));
    assert.deepEqual(grants, []);
    const outside = adb('shell', `find /sdcard/Android/data/${APP} -type f 2>/dev/null || true`);
    assert.equal(outside, '');
    // Android test images keep every WebView open to DevTools, whatever the
    // app asks. Only a normal image can show that this one is closed.
    const socket = adb('shell', 'cat /proc/net/unix').includes(`webview_devtools_remote_${adb('shell', 'pidof', APP)}`);
    const testImage = adb('shell', 'getprop', 'ro.debuggable') === '1';
    if (!testImage) assert.equal(socket, false);
    return testImage ? `depuração: imagem de teste do Android, soquete ${socket ? 'aberto pelo sistema' : 'fechado'}` : 'depuração fechada';
  });

  adb('shell', 'rm -f /sdcard/Download/*.epub /sdcard/tela.xml');
  fs.writeFileSync(path.join(out, 'resultado-arquivo.json'), JSON.stringify(results, null, 1));
  process.exit(results.every((r) => r.ok) ? 0 : 1);
}
main().catch((error) => { console.error(error); process.exit(1); });
