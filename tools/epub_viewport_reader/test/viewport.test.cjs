// Chromium checks for the prototype: BOOK=f.json HUGE=huge.json node --test
const {describe, test, before, after} = require('node:test');
const assert = require('node:assert/strict');
const {launch, open, load} = require('./harness.cjs');
const {walk} = require('./walk.cjs');

const book = load(process.env.BOOK);
const chapters = book.chapters.map((c) => JSON.parse(c).blocks.map((b) => b[0]));
const squeeze = (text) => text.replace(/\s+/g, '');
let browser;
const opts = {timeout: 90000};
const reader = async (t, options) => {
  const r = await open(browser, options?.book ?? book, options);
  t.after(() => r.context.close());
  return r;
};

describe('leitor pelo viewport', {concurrency: 6}, () => {
before(async () => { browser = await launch(); });
after(() => browser.close());

for (const [name, size, look] of [
  ['retrato, padrão', {width: 411, height: 869}, '18/18/pages'],
  ['retrato, letra 34 e margem larga', {width: 411, height: 869}, '34/52/pages'],
  ['paisagem', {width: 869, height: 411}, '24/18/pages'],
  ['tela 320 com letra 60', {width: 320, height: 640}, '60/4/pages'],
]) {
  test(`percorre o livro sem cortar, perder ou repetir texto: ${name}`, opts, async (t) => {
    const r = await reader(t, {size, look: book.looks[look]});
    const seen = await r.frame.evaluate(walk);
    assert.equal(seen.cut, '');
    assert.equal(seen.empty, 0);
    assert.equal(seen.read, squeeze(chapters.flat().join('')));
    assert.ok(seen.most <= 3, `${seen.most} capítulos montados`);
    assert.deepEqual(r.problems, []);
    // And back, one turn per page, to the very first one.
    await r.frame.evaluate(async (pages) => {
      for (let i = 1; i < pages; i++) {
        turn(-1, false);
        while (owed || requested.size) await new Promise((r) => setTimeout(r, 5));
      }
    }, seen.pages);
    assert.deepEqual(await r.frame.evaluate(() => [anchor.chapter, anchor.block, anchor.offset]), [0, 0, 0]);
    t.diagnostic(`${seen.pages} páginas`);
  });
}

test('virar não reconstrói a página nem recarrega fontes', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 0, offset: 0}});
  await r.frame.evaluate(() => {
    window.seen = {fonts: [...document.fonts], loading: 0, inside: 0, sections: 0, resized: 0};
    document.fonts.addEventListener('loading', () => { seen.loading++; });
    new MutationObserver((list) => list.forEach((m) => {
      if (m.target === strip) seen.sections++; else seen.inside++;
    })).observe(strip, {subtree: true, childList: true, characterData: true, attributes: true});
    window.kept = find(1).section;
  });
  const pages = await r.frame.evaluate(() => find(1).pages);
  assert.ok(pages > 8);
  for (let i = 1; i < pages; i++) await r.turn(1, i % 3 === 0);
  const seen = await r.frame.evaluate(() => ({
    ...seen, fonts: seen.fonts.length, same: seen.fonts.every((f) => document.fonts.has(f)),
    size: document.fonts.size, kept: find(1).section === kept, page: shown - find(1).start,
    used: [...document.fonts].every((f) => f.status === 'loaded'),
  }));
  assert.deepEqual(seen, {fonts: 2, loading: 0, inside: 0, sections: 0, resized: 0,
    same: true, size: 2, kept: true, page: pages - 1, used: true});
  // The rest of the book adds chapters, never fonts.
  for (let i = 0; i < 40; i++) await r.turn(1);
  assert.equal(await r.frame.evaluate(() => seen.loading), 0);
  assert.equal(await r.frame.evaluate(() => document.fonts.size), 2);
});

test('pesos CSS válidos de um capítulo posterior permitem abrir e virar', opts, async (t) => {
  const r = await reader(t);
  const weights = JSON.parse(book.looks['18/18/pages']).styles.map((s) => s.weight);
  const expected = Array.from({length: 9}, (_, i) => (i + 1) * 100);
  assert.ok(expected.every((weight) => weights.includes(weight)));
  const fonts = await r.frame.evaluate(() => [...document.fonts].map((f) => f.family));
  assert.equal(fonts.length, 2);
  await r.tell({type: 'go', at: {chapter: 6, block: 0, offset: 0}, seq: 1});
  await r.idle();
  const actual = await r.frame.evaluate(() => find(6).blocks
    .filter((block) => block.textContent.startsWith('Peso sintético '))
    .map((block) => Number(getComputedStyle(block).fontWeight)));
  assert.deepEqual(actual, expected);
  await r.turn(1, false);
  assert.deepEqual(await r.frame.evaluate(() => [...document.fonts].map((f) => f.family)), fonts);
  assert.equal((await r.log()).filter((m) => m.type === 'failed').length, 0);
  assert.deepEqual(r.problems, []);
});

test('hifenização e margens independentes mantêm texto, fonte e âncora', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 3, offset: 7}});
  const before = await r.frame.evaluate(() => {
    settle();
    window.keptSection = find(1).section;
    window.keptFonts = [...document.fonts];
    return {at: [anchor.chapter, anchor.block, anchor.offset], text: keptSection.textContent};
  });
  const checkpoint = (await r.log()).length;
  await r.tell(book.hyphenated);
  await r.idle();
  assert.equal((await r.log()).slice(checkpoint).filter(m => m.type === 'place' && m.navigation).length, 0);
  const after = await r.frame.evaluate(() => ({
    at: [anchor.chapter, anchor.block, anchor.offset],
    text: find(1).section.textContent,
    same: find(1).section === keptSection,
    fonts: keptFonts.every(f => document.fonts.has(f)),
    language: document.documentElement.lang,
    top: theme.top, bottom: theme.bottom,
    body: getComputedStyle(find(1).blocks.find(b => b.localName === 'p')).hyphens,
    heading: getComputedStyle(find(1).blocks.find(b => b.localName === 'h2')).hyphens,
  }));
  assert.deepEqual(after, {...before, same: true, fonts: true, language: 'pt-BR',
    top: 8, bottom: 44, body: 'auto', heading: 'none'});
  await r.turn(1, false);
  assert.ok((await r.log()).slice(checkpoint).some(m => m.type === 'place' && m.navigation));
  assert.equal((await r.log()).filter(m => m.type === 'failed').length, 0);
  assert.deepEqual(r.problems, []);
});

test('fonte do livro é usada de verdade e pode ser trocada sem recarregar', opts, async (t) => {
  const r = await reader(t);
  const wide = () => r.frame.evaluate(() => {
    const range = document.createRange();
    range.setStart(loaded[0].blocks[1].firstChild, 0); range.setEnd(loaded[0].blocks[1].firstChild, 12);
    return range.getClientRects()[0].width;
  });
  const own = await wide();
  const look = JSON.parse(book.looks['18/18/pages']);
  look.styles.forEach((s) => { s.face = null; });
  await r.tell(look); await r.idle();
  assert.ok(Math.abs(await wide() - own) > 8);
  await r.tell(book.looks['18/18/pages']); await r.idle();
  assert.equal(await wide(), own);
});

test('justificação mantém a âncora e a virada instantânea não recarrega fontes', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 3, offset: 0}});
  const before = await r.frame.evaluate(() => {
    window.kept = find(1).section;
    window.facesBefore = [...document.fonts];
    window.headingAlign = getComputedStyle(find(1).blocks.find(b => b.localName === 'h2')).textAlign;
    return [anchor.chapter, anchor.block, anchor.offset];
  });
  await r.tell(book.justifiedInstant);
  await r.idle();
  const result = await r.frame.evaluate(() => {
    const original = view.scrollTo.bind(view);
    window.moves = [];
    view.scrollTo = (options) => {
      moves.push(options.behavior);
      return original(options);
    };
    return {
      at: [anchor.chapter, anchor.block, anchor.offset],
      justified: find(1).blocks.some(b => b.localName === 'p' && getComputedStyle(b).textAlign === 'justify'),
      sameHeading: getComputedStyle(find(1).blocks.find(b => b.localName === 'h2')).textAlign === headingAlign,
      page: shown, same: find(1).section === kept,
    };
  });
  assert.deepEqual(result.at, before);
  assert.equal(result.justified, true);
  assert.equal(result.sameHeading, true);
  assert.equal(result.same, true);
  await r.turn(1, true); // App or keyboard may request animation; preference wins.
  assert.deepEqual(await r.frame.evaluate(() => ({
    at: shown, instant: moves.includes('instant') && !moves.includes('smooth'),
    same: find(1).section === kept, fonts: facesBefore.every(f => document.fonts.has(f)),
  })), {at: result.page + 1, instant: true, same: true, fonts: true});
});

test('confirma o glifo EPUB exato na abertura e ao fechar', opts, async (t) => {
  const text = 'A😺 e\u0301 texto da edição sintética.';
  const first = JSON.parse(book.chapters[0]);
  first.blocks[0][0] = text;
  const synthetic = {
    ...book,
    open: JSON.stringify({...JSON.parse(book.open), confirmInitial: true}),
    chapters: [JSON.stringify(first), ...book.chapters.slice(1)],
  };
  const at = {chapter: 0, block: 0, offset: 1};
  const valid = await reader(t, {book: synthetic, at});
  const receipt = (await valid.log()).find((m) => m.type === 'place');
  assert.equal(receipt.confirmed, true);
  assert.equal(receipt.offset, 1);

  const look = JSON.parse(book.looks['34/52/pages']);
  await valid.tell({...look, seq: 1});
  await valid.page.waitForFunction(() => log.some((m) => m.type === 'place' && m.seq === 1));
  const after = (await valid.log()).find((m) => m.type === 'place' && m.seq === 1);
  assert.deepEqual([after.offset, after.navigation, after.confirmed], [1, false, false]);

  await valid.idle();
  await valid.tell({type: 'capture', id: 1, seq: 0});
  await valid.tell({type: 'capture', id: 2, seq: 1});
  await valid.page.waitForFunction(() => log.some((m) => m.type === 'captured' && m.id === 2));
  const captures = (await valid.log()).filter((m) => m.type === 'captured');
  assert.deepEqual(captures.map((m) => m.at), [null, at]);

  // The accent is inside a grapheme, and the space is not a visible glyph.
  for (const offset of [3, 5]) {
    const ambiguous = await reader(t, {book: synthetic, at: {...at, offset}});
    assert.equal((await ambiguous.log()).find((m) => m.type === 'place').confirmed, false);
    await ambiguous.tell({type: 'capture', id: 1, seq: 0});
    await ambiguous.page.waitForFunction(() => log.some((m) => m.type === 'captured'));
    assert.equal((await ambiguous.log()).find((m) => m.type === 'captured').at, null);
  }
});

test('mantém a mesma posição ao mudar letra, margem, orientação e modo', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 4, block: 11, offset: 40}});
  for (let i = 0; i < 3; i++) await r.turn(1);
  const mark = () => r.frame.evaluate(() => {
    const rect = glyph(find(anchor.chapter).blocks[anchor.block], anchor.offset);
    return {at: [anchor.chapter, anchor.block, anchor.offset], page: shown,
      seen: rect.left >= 0 && rect.right <= width && rect.top >= 0 && rect.bottom <= height};
  });
  const start = await mark();
  assert.ok(start.seen);
  const looks = Object.keys(book.looks);
  for (let i = 0; i < 40; i++) {
    if (i % 4 === 0) {
      await r.page.setViewportSize(i % 8 ? {width: 411, height: 869} : {width: 869, height: 411});
    }
    await r.tell(book.looks[looks[(i * 7) % looks.length]]);
    await r.idle();
    const now = await mark();
    assert.deepEqual(now.at, start.at, looks[(i * 7) % looks.length]);
    assert.ok(now.seen, `âncora fora da tela em ${looks[(i * 7) % looks.length]}`);
  }
  await r.page.setViewportSize({width: 411, height: 869});
  await r.tell(book.looks['18/18/pages']); await r.idle();
  assert.deepEqual(await mark(), start);
});

test('virada pendente recebe confirmação na nova aparência sem gravar reflow', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 10, offset: 0}});
  const look = JSON.parse(book.looks['24/18/pages']);
  await r.frame.evaluate((look) => {
    // Same task: no timer or scrollend can settle the accepted turn first.
    turn(1, true);
    if (wanted === null) throw Error('expected pending page turn');
    commands.look({...look, seq: 91});
  }, look);
  await r.idle();
  const messages = (await r.log()).filter(m => m.type === 'place' && m.seq === 91);
  assert.equal(messages.filter(m => m.navigation === true).length, 1);
  const saved = messages.find(m => m.navigation === true);
  assert.ok(saved);
  const next = JSON.parse(book.looks['18/18/pages']);
  await r.frame.evaluate((look) => commands.look({...look, seq: 92}), next);
  await r.idle();
  const reflow = (await r.log()).filter(m => m.type === 'place' && m.seq === 92);
  assert.ok(reflow.length > 0);
  assert.ok(reflow.every(m => m.navigation === false));
  assert.deepEqual([reflow.at(-1).chapter, reflow.at(-1).block, reflow.at(-1).offset],
    [saved.chapter, saved.block, saved.offset]);
});

test('mudança de aparência no meio de uma virada não perde a posição', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 10, offset: 0}});
  for (let i = 0; i < 6; i++) {
    await r.page.evaluate(([a, b]) => { tell({type: 'turn', delta: 1, animate: true}); setTimeout(() => tell(i(a, b)), 60); function i(x) { return x; } },
      [book.looks[i % 2 ? '18/18/pages' : '24/18/pages']]);
    await r.page.waitForTimeout(500);
    await r.idle();
    const state = await r.frame.evaluate(() => [view.scrollLeft / width, shown,
      find(anchor.chapter).start + pageAt(find(anchor.chapter), glyph(find(anchor.chapter).blocks[anchor.block], anchor.offset))]);
    assert.equal(state[0], state[1]);
    assert.equal(state[1], state[2]);
  }
});

const swipe = async (r, dx, {dy = 0, steps = 6, wait = 12} = {}) => {
  r.cdp ??= await r.context.newCDPSession(r.page);
  const {width, height} = r.page.viewportSize();
  const x = dx < 0 ? width * .85 : width * .15, y = height * (dy < 0 ? .8 : .5);
  const at = (i) => [{x: x + dx * i / steps, y: y + dy * i / steps}];
  await r.cdp.send('Input.dispatchTouchEvent', {type: 'touchStart', touchPoints: at(0)});
  for (let i = 1; i <= steps; i++) {
    await r.cdp.send('Input.dispatchTouchEvent', {type: 'touchMove', touchPoints: at(i)});
    await r.page.waitForTimeout(wait);
  }
  await r.cdp.send('Input.dispatchTouchEvent', {type: 'touchEnd', touchPoints: []});
};

test('deslizar o dedo vira exatamente uma página, também entre capítulos', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 40, offset: 0}});
  const spot = () => r.frame.evaluate(() => [anchor.chapter, shown - find(anchor.chapter).start, find(anchor.chapter).pages]);
  let [chapter, page, pages] = await spot();
  for (let i = 0; i < 9; i++) {
    await swipe(r, -260);
    await r.page.waitForTimeout(450);
    await r.idle();
    [chapter, page] = page + 1 < pages ? [chapter, page + 1] : [chapter + 1, 0];
    const now = await spot();
    assert.deepEqual(now.slice(0, 2), [chapter, page], `gesto ${i}`);
    pages = now[2];
  }
  assert.ok(chapter > 1);
  await swipe(r, 260);
  await r.page.waitForTimeout(450);
  await r.idle();
  const back = await spot();
  assert.deepEqual(back.slice(0, 2), page ? [chapter, page - 1] : [chapter - 1, back[2] - 1]);
});

// WebView 113 has no scrollend, and a slow phone can take longer between two
// frames than any fixed wait. Both together undid the turn on Android 14.
const slow = (r) => r.frame.evaluate(() => {
  delete window.onscrollend;
  addEventListener('scrollend', (e) => e.stopImmediatePropagation(), true);
  view.addEventListener('scroll', () => {
    const start = performance.now();
    while (performance.now() - start < 200);
  }, {passive: true});
  return 'onscrollend' in window;
});
test('WebView sem scrollend e com quadros lentos não perde virada nem gesto', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 1, offset: 0}});
  assert.equal(await slow(r), false);
  const page = () => r.frame.evaluate(() => [shown - find(1).start, view.scrollLeft / width - find(1).start]);
  let at = (await page())[0];
  for (const delta of [1, 1, 1, -1]) {
    await r.turn(delta, true);
    at += delta;
    assert.deepEqual(await page(), [at, at]);
  }
  // Two quick taps count twice.
  await r.tell({type: 'turn', delta: 1, animate: true});
  await r.turn(1, true);
  assert.deepEqual(await page(), [at += 2, at]);
  for (const dx of [-260, -260, 260]) {
    await swipe(r, dx);
    await r.page.waitForTimeout(450);
    await r.idle();
    at -= Math.sign(dx);
    assert.deepEqual(await page(), [at, at]);
  }
});
test('rolagem contínua com quadros lentos completa o passo', opts, async (t) => {
  const r = await reader(t, {look: book.looks['18/18/scroll'], at: {chapter: 4, block: 5, offset: 0}});
  await slow(r);
  const [before, step] = await r.frame.evaluate(() => [view.scrollTop,
    Math.max(40, height - theme.top - theme.bottom - 2 * theme.leading * styles[0].size)]);
  // The commanded step must be marked pending synchronously, even before the
  // first scroll event on a slow WebView. Keep the exact pixel assertion.
  const pending = await r.frame.evaluate(() => {
    turn(1, true);
    return {moving, target: wantedScroll};
  });
  assert.equal(pending.moving, true);
  assert.ok(Math.abs(pending.target - before - step) < 2);
  await r.idle();
  const actual = await r.frame.evaluate(() => view.scrollTop);
  assert.ok(Math.abs(actual - before - step) < 2, `expected ${before + step}, got ${actual}`);
});

test('recusa posição inexistente ou no meio de um caractere e resposta não pedida', opts, async (t) => {
  const odd = {...book, chapters: [...book.chapters]};
  const second = JSON.parse(odd.chapters[1]);
  second.blocks[0][0] = 'Um 🐈 gato';
  odd.chapters[1] = JSON.stringify(second);
  const r = await reader(t, {book: odd});
  const go = async (at, seq) => {
    await r.tell({type: 'go', at, seq});
    await r.idle();
    const {chapter, block, offset, seq: echoed} = (await r.log()).findLast((m) => m.type === 'place');
    return [chapter, block, offset, echoed];
  };
  assert.deepEqual(await go({chapter: 1, block: 0, offset: 4}, 1), [0, 0, 0, 1]);
  assert.deepEqual(await go({chapter: 1, block: 0, offset: 99}, 2), [0, 0, 0, 2]);
  assert.deepEqual(await go({chapter: 1, block: 9999, offset: 0}, 3), [0, 0, 0, 3]);
  // Same check when the chapter still has to arrive.
  assert.deepEqual(await go({chapter: 6, block: 9999, offset: 0}, 4), [0, 0, 0, 4]);
  assert.deepEqual(await go({chapter: 1, block: 0, offset: 3}, 5), [1, 0, 3, 5]);
  // A late answer cannot add or replace a chapter.
  const before = await r.frame.evaluate(() => loaded.map((c) => c.index));
  await r.tell(book.chapters[3]);
  await r.tell(book.chapters[1]);
  await r.idle();
  assert.deepEqual(await r.frame.evaluate(() => loaded.map((c) => c.index)), before);
  assert.equal(await r.frame.evaluate(() => find(1).blocks[0].textContent), 'Um 🐈 gato');
  assert.equal((await r.log()).filter((m) => m.type === 'failed').length, 0);
});

test('posição informa a última ordem aplicada, também com capítulo atrasado', opts, async (t) => {
  const r = await reader(t);
  const places = async () => (await r.log()).filter((m) => m.type === 'place');
  await r.tell({...JSON.parse(book.looks['24/18/pages']), seq: 1});
  await r.idle();
  assert.equal((await places()).at(-1).seq, 1);
  await r.page.evaluate(() => { window.delay = 400; });
  const before = (await places()).length;
  await r.tell({type: 'go', at: {chapter: 6, block: 0, offset: 0}, seq: 2});
  await r.tell({...JSON.parse(book.looks['18/18/pages']), seq: 3});
  await r.idle();
  // Until the jump lands, nothing claims to be up to date.
  const seen = (await places()).slice(before).map((m) => [m.seq, m.chapter]);
  assert.ok(seen.some(([, chapter]) => chapter === 0));
  assert.ok(seen.every(([seq, chapter]) => (seq === 3) === (chapter === 6)), JSON.stringify(seen));
  assert.deepEqual(seen.at(-1), [3, 6]);
});

test('fonte que o navegador recusa não é dada como carregada', opts, async (t) => {
  const bad = {...book, fonts: [...book.fonts]};
  const font = JSON.parse(bad.fonts[0]);
  const bytes = Buffer.from(font.data, 'base64');
  for (let at = 12; at < 12 + bytes.readUInt16BE(4) * 16; at += 16) {
    if (bytes.toString('latin1', at, at + 4) !== 'head') continue;
    bytes.fill(0, bytes.readUInt32BE(at + 8), bytes.readUInt32BE(at + 8) + bytes.readUInt32BE(at + 12));
  }
  bad.fonts[0] = JSON.stringify({...font, data: bytes.toString('base64')});
  const r = await reader(t, {book: bad});
  const all = book.fonts.map((f) => JSON.parse(f).alias);
  assert.deepEqual((await r.log()).find((m) => m.type === 'ready').fonts, all.slice(1));
});

test('modo página não rola na vertical', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 5, offset: 0}});
  const before = await r.frame.evaluate(() => [shown, view.scrollLeft]);
  await swipe(r, 0, {dy: -500});
  await r.page.mouse.wheel(0, 900);
  await r.page.waitForTimeout(500);
  await r.idle();
  assert.deepEqual(await r.frame.evaluate(() => [shown, view.scrollLeft]), before);
  assert.deepEqual(await r.frame.evaluate(() => [view.scrollTop, scrollY,
    view.scrollHeight - view.clientHeight]), [0, 0, 0]);
});

test('estilo do livro chega à tela', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 0, offset: 0}});
  const style = () => r.frame.evaluate(() => {
    const of = (b) => { const s = getComputedStyle(b); return [s.fontSize, s.fontStyle, s.textAlign, s.color]; };
    const all = find(1).blocks;
    return [of(all[0]), of(all.find((b) => b.localName === 'p' && getComputedStyle(b).fontStyle === 'italic')),
      of(all.find((b) => b.localName === 'blockquote')), of(all.find((b) => b.className.includes('item')))];
  });
  const [title, italic, quote, item] = await style();
  assert.deepEqual(title.slice(0, 3), ['28.8px', 'normal', 'center']);
  assert.equal(italic[1], 'italic');
  assert.equal(quote[0], '16.2px');
  assert.equal(item[3], 'rgb(122, 31, 61)');
  // Proportions survive a different size; dark paper drops the book colour.
  await r.tell(book.looks['24/18/pages']); await r.idle();
  assert.equal((await style())[0][0], '38.4px');
  await r.tell(book.dark); await r.idle();
  assert.equal((await style())[3][3], 'rgb(222, 222, 222)');
});

// Captures what the compositor really showed while `act` ran.
async function record(r, act) {
  const cdp = await r.context.newCDPSession(r.page);
  const frames = [];
  cdp.on('Page.screencastFrame', ({data, sessionId}) => {
    frames.push(data);
    cdp.send('Page.screencastFrameAck', {sessionId}).catch(() => {});
  });
  await cdp.send('Page.startScreencast', {format: 'png', everyNthFrame: 1});
  await act();
  await cdp.send('Page.stopScreencast');
  // Decode in a separate page, outside the reader's policy.
  const lab = await (await browser.newContext()).newPage();
  const ink = await lab.evaluate(async (list) => {
    const out = [];
    for (const data of list) {
      const image = new Image();
      image.src = 'data:image/png;base64,' + data;
      await image.decode();
      const canvas = new OffscreenCanvas(image.width, image.height);
      const paint = canvas.getContext('2d');
      paint.drawImage(image, 0, 0);
      const px = paint.getImageData(0, 0, image.width, image.height).data;
      let dark = 0;
      for (let i = 0; i < px.length; i += 16) if (px[i] < 128) dark++;
      out.push(dark / (px.length / 16)); // dark share of the frame
    }
    return out;
  }, frames);
  await lab.context().close();
  return ink;
}

test('transição entre capítulos não mostra quadro vazio, mesmo com texto atrasado', opts, async (t) => {
  // Chapters 4 to 7 are full of text; every frame must have plenty of ink.
  const r = await reader(t, {at: {chapter: 4, block: 33, offset: 0}});
  const blocks = chapters[4].length;
  await r.tell({type: 'go', at: {chapter: 4, block: blocks - 1, offset: chapters[4].at(-1).length - 1}});
  await r.idle();
  const still = await r.frame.evaluate(() => find(4).pages - 1 === shown - find(4).start);
  assert.ok(still);
  await r.page.evaluate(() => { window.delay = 700; });
  const ink = await record(r, async () => {
    for (const delta of [1, -1, 1, 1, 1]) {
      await r.tell({type: 'turn', delta, animate: true});
      await r.page.waitForTimeout(450);
    }
    // Far jump: the text takes 700 ms; the current page must stay up.
    await r.tell({type: 'go', at: {chapter: 7, block: 0, offset: 0}});
    await r.page.waitForTimeout(1100);
    await r.tell(book.looks['24/18/pages']);
    await r.page.waitForTimeout(200);
  });
  assert.equal(await r.frame.evaluate(() => anchor.chapter), 7);
  assert.ok(ink.length > 20, `${ink.length} quadros`);
  assert.ok(Math.min(...ink) > .01, `quadro mais vazio: ${Math.min(...ink)}`);
  t.diagnostic(`${ink.length} quadros, tinta mínima ${(Math.min(...ink) * 100).toFixed(1)}%`);
});

test('no escuro nenhum quadro clareia ao virar, saltar, girar ou mudar a letra', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 4, block: 0, offset: 0}, look: book.dark});
  await r.page.evaluate(() => { window.delay = 400; });
  const larger = JSON.parse(book.dark);
  larger.styles.forEach((s) => { s.size *= 1.4; });
  const dark = await record(r, async () => {
    await r.turn(-1, true);
    for (let i = 0; i < 3; i++) await r.turn(1, true);
    await r.tell({type: 'go', at: {chapter: 0, block: 0, offset: 0}});
    await r.page.waitForTimeout(700);
    await r.tell(larger);
    await r.page.waitForTimeout(150);
    await r.page.setViewportSize({width: 869, height: 411});
    await r.page.waitForTimeout(300);
  });
  assert.ok(dark.length > 15, `${dark.length} quadros`);
  assert.ok(Math.min(...dark) > .7, `quadro mais claro: ${Math.min(...dark)}`);
  t.diagnostic(`${dark.length} quadros, o mais claro com ${(Math.min(...dark) * 100).toFixed(1)}% escuro`);
});

test('toques rápidos com capítulos lentos não perdem viradas', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 2, block: 0, offset: 0}, delay: 250});
  for (let i = 0; i < 5; i++) await r.tell({type: 'turn', delta: 1, animate: true});
  await r.page.waitForTimeout(1500);
  await r.idle();
  // Title page, short chapter, then the fourth page of chapter 5.
  assert.deepEqual(await r.frame.evaluate(() => [anchor.chapter, shown - find(anchor.chapter).start]), [4, 3]);
});

test('rolagem contínua mostra o livro inteiro sem salto', opts, async (t) => {
  const r = await reader(t, {look: book.looks['18/18/scroll']});
  const seen = chapters.map((blocks) => blocks.map(() => false));
  const opening = await r.frame.evaluate(() => loaded.flatMap((c) => c.blocks
    .flatMap((b, i) => b.getBoundingClientRect().top < height ? [`${c.index}/${i}`] : [])));
  let most = -9, jumpiest = 0, stuck = 0;
  for (let i = 0; i < 400 && stuck < 3; i++) {
    const step = await r.frame.evaluate(async () => {
      const before = view.scrollTop;
      view.scrollBy({top: height * .8, behavior: 'instant'});
      const probe = loaded.map((c) => c.blocks.find((b) => b.getBoundingClientRect().bottom > height / 2)).find(Boolean);
      const y = probe.getBoundingClientRect().top;
      const moved = view.scrollTop !== before;
      const on = [];
      for (const c of loaded) c.blocks.forEach((b, j) => {
        const box = b.getBoundingClientRect();
        if (box.bottom > 0 && box.top < height) on.push([c.index, j]);
      });
      if (moved) { settle(); }
      await new Promise((done) => setTimeout(done, 40));
      return {on, moved, extra: loaded.length - (span()[1] - span()[0] + 1), drift: Math.abs(probe.getBoundingClientRect().top - y)};
    });
    step.on.forEach(([c, b]) => { seen[c][b] = true; });
    most = Math.max(most, step.extra);
    jumpiest = Math.max(jumpiest, step.drift);
    stuck = step.moved ? 0 : stuck + 1;
  }
  // The opening screen is checked before the first step moves it.
  const missing = seen.flatMap((blocks, c) => blocks.flatMap((ok, b) => ok ? [] : [`${c}/${b}`]));
  assert.deepEqual(missing.filter((id) => !opening.includes(id)), []);
  // Only what is on screen and one neighbour on each side.
  assert.ok(most <= 0, `${most} capítulos além do necessário`);
  assert.ok(jumpiest < 1, `salto de ${jumpiest}px`);
  assert.equal(await r.frame.evaluate(() => anchor.chapter), 7);
});

test('rolagem com o dedo atravessa capítulos', opts, async (t) => {
  const r = await reader(t, {look: book.looks['18/18/scroll'], at: {chapter: 2, block: 0, offset: 0}});
  for (let i = 0; i < 5; i++) {
    await swipe(r, 0, {dy: -500});
    await r.page.waitForTimeout(700);
  }
  await r.idle();
  assert.ok(await r.frame.evaluate(() => anchor.chapter) >= 4);
  assert.deepEqual(r.problems, []);
});

test('linha maior que a tela troca para rolagem em vez de cortar', opts, async (t) => {
  const r = await reader(t, {look: book.looks['60/4/pages'], size: {width: 640, height: 140}});
  assert.equal(await r.frame.evaluate(() => mode), 'scroll');
  assert.equal((await r.log()).findLast((m) => m.type === 'place').mode, 'scroll');
});

test('conteúdo do EPUB não executa, não acessa a rede e não alcança o app', opts, async (t) => {
  const r = await reader(t, {at: {chapter: 1, block: 0, offset: 0}});
  assert.ok(r.requests.every((url) => url.startsWith('https://miau-viewport.invalid/')), String(r.requests));
  assert.equal(r.requests.length, 5);
  assert.equal(await r.page.evaluate(() => window.miauHit), undefined);
  const probe = await r.frame.evaluate(async () => {
    const attempt = async (f) => { try { await f(); return 'permitido'; } catch (_) { return 'negado'; } };
    const media = (tag) => new Promise((yes, no) => {
      const node = document.createElement(tag);
      node.onload = yes; node.onerror = no;
      node.src = 'https://example.invalid/x'; document.body.append(node);
    });
    return {
      origin: self.origin, tags: document.querySelectorAll('section script,section img,section iframe').length,
      shown: find(1).blocks.at(-1).textContent,
      fetch: await attempt(() => fetch('https://example.invalid/x')),
      image: await attempt(() => media('img')), script: await attempt(() => media('script')),
      eval: await attempt(() => (0, eval)('1')), parent: await attempt(() => parent.document.body),
      storage: await attempt(() => localStorage.length),
      font: await attempt(() => new FontFace('X', 'url(https://example.invalid/f)').load()),
    };
  });
  assert.deepEqual(probe, {origin: 'null', tags: 0,
    shown: '<img src=x onerror=top.miauHit=1> é só texto.', fetch: 'negado', image: 'negado',
    script: 'negado', eval: 'negado', parent: 'negado', storage: 'negado', font: 'negado'});
  assert.equal(r.requests.length, 5);
});

test('mensagens inválidas são recusadas e fechar limpa tudo', opts, async (t) => {
  const r = await reader(t);
  await r.tell('{"type":"eval"}');
  await r.tell({type: 'chapter', index: 99, blocks: []});
  await r.page.waitForTimeout(50);
  assert.equal((await r.log()).filter((m) => m.type === 'failed').length, 2);
  await r.tell({type: 'close'});
  await r.page.waitForFunction(() => !document.querySelector('iframe'));
});

test('capítulo muito longo continua utilizável', {...opts, skip: !process.env.HUGE}, async (t) => {
  const huge = load(process.env.HUGE);
  const r = await reader(t, {book: huge, at: {chapter: 5, block: 400, offset: 0}});
  const cost = await r.frame.evaluate(async (look) => {
    const time = (f) => { const t0 = performance.now(); f(); return Math.round(performance.now() - t0); };
    return {pages: find(5).pages, chars: find(5).blocks.reduce((n, b) => n + b.textContent.length, 0),
      turn: time(() => { turn(1, false); }), look: time(() => { commands.look(look); })};
  }, JSON.parse(huge.looks['24/18/pages']));
  t.diagnostic(JSON.stringify(cost));
  assert.ok(cost.pages > 400);
  assert.ok(cost.turn < 100);
});
});
