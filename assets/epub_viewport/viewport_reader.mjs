// The one renderer. A book is one document: its fonts are registered once and
// at most three chapters stay laid out side by side. A page turn only moves
// the scroll offset; it never builds, measures again or reloads anything.
const send = (type, detail = {}) => parent.postMessage({type, ...detail}, '*');
const root = document.documentElement;
const session = new TransientFontSession(document.fonts, class {
  // One face serves every weight, so a regular file is never synthesized twice.
  constructor(name, bytes) { return new FontFace(name, bytes, {weight: '1 1000'}); }
});
const faces = [];
const view = document.createElement('div');
const strip = document.createElement('div');
view.id = 'view';
strip.id = 'strip';
view.tabIndex = -1;
view.append(strip);

const number = (v, min, max) => typeof v === 'number' && v >= min && v <= max;
const whole = (v, min, max) => Number.isInteger(v) && number(v, min, max);
const color = (v) => `rgb(${v >>> 16 & 255} ${v >>> 8 & 255} ${v & 255} / ${(v >>> 24) / 255})`;
const TAGS = ['p', 'h2', 'blockquote', 'li'];
const ALIGN = ['left', 'right', 'center', 'justify', 'start', 'end'];
const GENERIC = ['serif', 'sans-serif', 'monospace'];

let opened = false, closed = false, ready = false;
let count = 0, theme = null, styles = [], asked = 'pages', mode = 'pages';
let width = 0, height = 0;
let loaded = [];          // chapters in reading order, always contiguous
const requested = new Set();
let confirmInitial = false;
let anchor = null;        // {chapter, block, offset, top}: the reader's position
let shown = 0;            // global page (pages) or scrollTop (scroll) of anchor
let wanted = null;        // destination page of an animated turn
let wantedScroll = null;  // exact requested scroll offset of an animated step
let owed = 0;             // turns waiting for a chapter that is still arriving
let jump = null;          // destination chapter that is still arriving
let touching = false, moving = false, settleTimer = 0;
let held = [];            // chapters that would shift the page under a finger
let late = 0;             // checks since the last scroll event of a movement
let jumped = 0;           // last jump or look applied, echoed to the app
const rules = [];
const sheet = new CSSStyleSheet();
document.adoptedStyleSheets = [sheet];

const validLook = (t, list) => t && number(t.side, 0, 240) && number(t.top, 0, 160) &&
  number(t.bottom, 0, 160) && number(t.leading, 1, 2.5) && whole(t.ink, 0, 0xffffffff) &&
  whole(t.paper, 0, 0xffffffff) && typeof t.dark === 'boolean' &&
  typeof t.animateTurns === 'boolean' && typeof t.hyphenate === 'boolean' &&
  (t.language === null || (typeof t.language === 'string' &&
    /^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,3}$/.test(t.language))) &&
  Array.isArray(list) && list.length > 0 && list.length <= 4000 &&
  list.every((s) => s && number(s.size, 6, 200) && whole(s.weight, 100, 900) && s.weight % 100 === 0 &&
    (s.face == null || /^MiauFace[1-6]$/.test(s.face)) &&
    (s.generic == null || GENERIC.includes(s.generic)) &&
    typeof s.italic === 'boolean' && typeof s.prose === 'boolean' &&
    (s.align == null || ALIGN.includes(s.align)) &&
    (s.leading == null || number(s.leading, 1, 2.5)) &&
    [s.indent, s.top, s.right, s.bottom, s.left].every((v) => number(v, 0, 240)) &&
    (s.ink == null || whole(s.ink, 0, 0xffffffff)) &&
    (s.paper == null || whole(s.paper, 0, 0xffffffff)));

function applyLook() {
  // The document can be a fraction wider than whole pixels. A whole page width
  // keeps every column at an exact multiple, so no error builds up.
  width = Math.floor(innerWidth);
  height = innerHeight;
  const side = Math.round(Math.max(theme.side, (width - 680) / 2));
  const tallest = Math.max(...styles.map((s) => s.size * (s.leading ?? theme.leading)));
  // A line taller than the page cannot be shown whole. Scroll instead of cutting.
  const fits = tallest <= height - theme.top - theme.bottom && width - 2 * side >= 48;
  mode = asked === 'pages' && fits ? 'pages' : 'scroll';
  const set = (name, value) => root.style.setProperty(name, value);
  set('--scheme', theme.dark ? 'dark' : 'light');
  set('--paper', color(theme.paper));
  set('--ink', color(theme.ink));
  set('--leading', String(theme.leading));
  set('--side', `${side}px`);
  set('--top', `${theme.top}px`);
  set('--bottom', `${theme.bottom}px`);
  set('--width', `${width}px`);
  view.style.width = `${width}px`;
  styles.forEach((s, i) => {
    rules[i] ??= sheet.cssRules[sheet.insertRule(`.text>.s${i}{}`, i)];
    const css = rules[i].style;
    css.fontSize = `${s.size}px`;
    css.fontWeight = String(s.weight);
    css.fontStyle = s.italic ? 'italic' : '';
    css.fontFamily = [s.face, s.generic ?? 'serif'].filter(Boolean).join(',');
    css.textAlign = s.align ?? '';
    css.hyphens = theme.hyphenate && theme.language && s.prose ? 'auto' : 'none';
    css.textIndent = `${s.indent}px`;
    css.margin = `${s.top}px ${s.right}px ${s.bottom}px ${s.left}px`;
    css.lineHeight = s.leading == null ? '' : String(s.leading);
    css.color = s.ink == null ? '' : color(s.ink);
    css.backgroundColor = s.paper == null ? '' : color(s.paper);
  });
  root.lang = theme.language ?? '';
  root.dataset.mode = mode;
}

const pageAt = (chapter, rect) =>
  Math.floor((rect.left - chapter.section.getBoundingClientRect().left + .5) / width);

function measure(chapter) {
  if (mode !== 'pages') return;
  const rects = chapter.blocks.at(-1).getClientRects();
  chapter.pages = Math.max(1, pageAt(chapter, rects[rects.length - 1]) + 1);
  chapter.section.style.width = `${chapter.pages * width}px`;
  while (chapter.stops.length > chapter.pages) chapter.stops.pop().remove();
  while (chapter.stops.length < chapter.pages) {
    const stop = document.createElement('i');
    stop.className = 'stop';
    chapter.section.append(stop);
    chapter.stops.push(stop);
  }
  chapter.stops.forEach((stop, i) => { stop.style.left = `${i * width}px`; });
}

function reindex() {
  let start = 0;
  for (const chapter of loaded) {
    chapter.start = start;
    start += chapter.pages;
  }
  return start;
}
const find = (index) => loaded.find((chapter) => chapter.index === index);

// Rectangle of the character at `offset`, or of the next one that is drawn:
// a space swallowed by a line break has no box of its own.
const range = document.createRange();
function glyph(block, offset) {
  const node = block.firstChild;
  for (let at = offset, end = Math.min(node.length, offset + 64); at < end; at++) {
    range.setStart(node, at);
    range.setEnd(node, Math.min(node.length, at + (node.data.codePointAt(at) > 0xffff ? 2 : 1)));
    const rect = range.getClientRects()[0];
    if (rect && rect.height > 0) return rect;
  }
  return null;
}
function search(low, high, test) {
  while (low < high) {
    const middle = (low + high) >> 1;
    if (test(middle)) high = middle; else low = middle + 1;
  }
  return low;
}
// First character whose box passes `test`. Text order and page/line order
// agree, so two binary searches are enough even in a very long chapter.
function first(chapter, test) {
  let at = search(0, chapter.blocks.length, (i) => {
    const rects = chapter.blocks[i].getClientRects();
    return rects.length > 0 && test(rects[rects.length - 1], true);
  });
  if (at === chapter.blocks.length) return null;
  let node = chapter.blocks[at].firstChild;
  let offset = search(0, node.length, (i) => {
    const rect = glyph(chapter.blocks[at], i);
    return !rect || test(rect, false);
  });
  if (offset === node.length || !glyph(chapter.blocks[at], offset)) {
    // Only the tail of a half-hidden line was left: the next block starts it.
    if (++at === chapter.blocks.length) return null;
    offset = 0;
    node = chapter.blocks[at].firstChild;
  }
  if (/[\udc00-\udfff]/.test(node.data[offset]) && offset > 0) offset--;
  return {chapter: chapter.index, block: at, offset, top: glyph(chapter.blocks[at], offset)?.top ?? 0};
}

// Put the screen where the anchor is. Runs in the same task as the change that
// moved the text, so no intermediate frame can be painted.
function restore() {
  const chapter = find(anchor.chapter);
  const rect = glyph(chapter.blocks[anchor.block], anchor.offset) ??
    chapter.blocks[anchor.block].getClientRects()[0];
  wanted = null;
  wantedScroll = null;
  moving = false;
  clearTimeout(settleTimer);
  if (mode === 'pages') {
    reindex();
    shown = chapter.start + pageAt(chapter, rect);
    view.scrollTo({left: shown * width, top: 0, behavior: 'instant'});
  } else {
    const top = Math.min(Math.max(anchor.top ?? theme.top, -1), Math.max(0, height - rect.height));
    view.scrollTo({left: 0, top: view.scrollTop + rect.top - top, behavior: 'instant'});
    shown = view.scrollTop;
  }
}

// The requested coordinate alone is not evidence of a rendered position.
const segmenter = typeof Intl.Segmenter === 'function'
  ? new Intl.Segmenter(undefined, {granularity: 'grapheme'}) : null;
function visibleAnchor(chapter) {
  const node = chapter?.blocks[anchor.block]?.firstChild;
  if (!node || !segmenter || moving || touching || jump) return false;
  const cluster = segmenter.segment(node.data).containing(anchor.offset);
  if (!cluster || cluster.index !== anchor.offset || !/[^\s\p{C}]/u.test(cluster.segment)) return false;
  range.setStart(node, cluster.index);
  range.setEnd(node, cluster.index + cluster.segment.length);
  const rects = range.getClientRects();
  if (rects.length !== 1) return false;
  const rect = rects[0];
  const bounds = view.getBoundingClientRect();
  return rect.width > 0 && rect.height > 0 &&
    rect.left >= bounds.left && rect.right <= bounds.right &&
    rect.top >= bounds.top && rect.bottom <= bounds.bottom;
}

function report(navigation = false) {
  const chapter = find(anchor.chapter);
  const confirmed = confirmInitial && !navigation && visibleAnchor(chapter);
  confirmInitial = false;
  send('place', {
    seq: jumped, navigation, confirmed,
    chapter: anchor.chapter, block: anchor.block, offset: anchor.offset, mode,
    page: mode === 'pages' ? shown - chapter.start : null,
    pages: mode === 'pages' ? chapter.pages : null,
  });
}

function request(index) {
  if (index < 0 || index >= count || find(index) || requested.has(index) ||
      held.some((item) => item.index === index)) return;
  requested.add(index);
  send('need', {chapter: index});
}

// Chapters worth keeping: the current one and a neighbour on each side. While
// scrolling, short chapters can share the screen, so all visible ones count;
// the screen height itself bounds how many that can be.
function span() {
  let low = anchor.chapter, high = low;
  if (mode === 'scroll') {
    for (const chapter of loaded) {
      const box = chapter.section.getBoundingClientRect();
      if (box.bottom <= 0 || box.top >= height) continue;
      low = Math.min(low, chapter.index);
      high = Math.max(high, chapter.index);
    }
  }
  return [Math.max(0, low - 1), Math.min(count - 1, high + 1)];
}

function tidy() {
  if (touching || moving) return;
  const [low, high] = span();
  loaded = loaded.filter((chapter) => {
    if (chapter.index >= low && chapter.index <= high) return true;
    chapter.section.remove();
    return false;
  });
  for (const item of held.splice(0)) if (item.index === loaded[0].index - 1) insert(item);
  restore();
  request(loaded.at(-1).index + 1 <= high ? loaded.at(-1).index + 1 : -1);
  request(loaded[0].index - 1 >= low ? loaded[0].index - 1 : -1);
}

// Decides whether a movement is over. Old WebViews have no scrollend and slow
// frames can be further apart than any timer, so silence is not enough: in page
// mode or programmatic scrolling, the screen must reach its requested
// destination, otherwise a quiet frame would undo an incomplete turn.
function rest(ended = false) {
  clearTimeout(settleTimer);
  if (touching || !ready || closed) return;
  const frame = (then) => requestAnimationFrame(() => { if (moving && !touching) then(); });
  if (mode === 'pages') {
    const at = view.scrollLeft;
    if (Math.abs(at - (wanted ?? Math.round(at / width)) * width) <= 1 || ++late > 8) return settle();
    settleTimer = setTimeout(() => frame(rest), 120);
  } else if (wantedScroll !== null) {
    const target = Math.max(0, Math.min(wantedScroll, view.scrollHeight - view.clientHeight));
    if (Math.abs(view.scrollTop - target) <= 1) return settle();
    // Like a page turn, finish a requested step even when the native
    // smooth animation was interrupted or the device has very slow frames.
    if (++late > 8) {
      view.scrollTo({top: target, behavior: 'instant'});
      return settle();
    }
    settleTimer = setTimeout(() => frame(rest), 120);
  } else if (ended) {
    settle();
  } else {
    const at = view.scrollTop;
    // If it moved, the scroll event has already scheduled another check.
    frame(() => frame(() => { if (view.scrollTop === at) settle(); }));
  }
}

function settle(navigation = true) {
  clearTimeout(settleTimer);
  if (touching || !ready || closed) return;
  const previous = [anchor.chapter, anchor.block, anchor.offset];
  const target = wanted;
  moving = false;
  wanted = null;
  wantedScroll = null;
  late = 0;
  if (mode === 'pages') {
    // A requested turn always ends on its page, even if its animation did not.
    const page = target ?? Math.round(view.scrollLeft / width);
    if (page !== shown) {
      const chapter = loaded.findLast((item) => item.start <= page) ?? loaded[0];
      const local = page - chapter.start;
      anchor = first(chapter, (rect) => pageAt(chapter, rect) >= local) ?? anchor;
      anchor.top = null;
      shown = page;
    }
  } else if (Math.abs(view.scrollTop - shown) > 1) {
    shown = view.scrollTop;
    for (const chapter of loaded) {
      if (chapter.section.getBoundingClientRect().bottom <= 0) continue;
      const line = first(chapter, (rect, whole) => whole ? rect.bottom > 0 : rect.top >= -1);
      if (line) { anchor = line; break; }
    }
  }
  tidy();
  const changed = previous.some((value, i) => value !== [anchor.chapter, anchor.block, anchor.offset][i]);
  report(navigation && changed);
  if (owed) { const delta = owed; owed = 0; turn(delta, false); }
  return changed;
}
view.addEventListener('scroll', () => {
  // Selection near an edge may try to scroll a page vertically.
  if (mode === 'pages' && view.scrollTop) view.scrollTop = 0;
  moving = true;
  late = 0;
  clearTimeout(settleTimer);
  settleTimer = setTimeout(rest, 'onscrollend' in window ? 400 : 120);
}, {passive: true});
view.addEventListener('scrollend', () => rest(true));

function turn(delta, animate) {
  if (!ready || !delta) return;
  const smooth = theme.animateTurns && animate && !matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (mode === 'scroll') {
    const step = Math.max(40, height - theme.top - theme.bottom - 2 * theme.leading * styles[0].size);
    const target = Math.max(0, Math.min((wantedScroll ?? view.scrollTop) + delta * step,
      view.scrollHeight - view.clientHeight));
    if (smooth) {
      wantedScroll = target;
      moving = true;
      late = 0;
      clearTimeout(settleTimer);
      settleTimer = setTimeout(rest, 400);
    }
    view.scrollTo({top: target, behavior: smooth ? 'smooth' : 'instant'});
    if (!smooth) settle();
    return;
  }
  const total = reindex();
  const target = (wanted ?? shown) + delta;
  if (target < 0 || target >= total) {
    const next = target < 0 ? loaded[0].index - 1 : loaded.at(-1).index + 1;
    if (next < 0 || next >= count) return send('edge', {direction: Math.sign(delta)});
    // Never show an empty page: the current one stays until the text arrives.
    owed += delta;
    if (!moving && !touching) tidy();
    return;
  }
  wanted = target;
  if (smooth) {
    moving = true;
    late = 0;
    clearTimeout(settleTimer);
    settleTimer = setTimeout(rest, 400);
  }
  view.scrollTo({left: target * width, behavior: smooth ? 'smooth' : 'instant'});
  if (!smooth) settle();
}

function build({index, blocks}) {
  const section = document.createElement('section');
  const text = document.createElement('div');
  text.className = 'text';
  const nodes = blocks.map(([value, tag, style]) => {
    const node = document.createElement(TAGS[tag] === 'li' ? 'p' : TAGS[tag]);
    // Book text only ever enters as a text node; markup in it stays inert.
    node.append(document.createTextNode(value));
    node.dir = 'auto';
    node.className = `s${style}${TAGS[tag] === 'li' ? ' item' : ''}`;
    return node;
  });
  text.append(...nodes);
  section.append(text);
  return {index, section, blocks: nodes, stops: [], pages: 1, start: 0};
}
function insert(item) {
  const chapter = build(item);
  const at = loaded.findIndex((other) => other.index > item.index);
  strip.insertBefore(chapter.section, at < 0 ? null : loaded[at].section);
  loaded.splice(at < 0 ? loaded.length : at, 0, chapter);
  measure(chapter);
}
const validChapter = ({index, blocks}) => whole(index, 0, count - 1) &&
  Array.isArray(blocks) && blocks.length > 0 && blocks.length <= 20000 &&
  blocks.every((b) => Array.isArray(b) && typeof b[0] === 'string' && b[0].length > 0 &&
    whole(b[1], 0, TAGS.length - 1) && whole(b[2], 0, styles.length - 1)) &&
  blocks.reduce((sum, b) => sum + b[0].length, 0) <= 1_500_000;

// The place must exist in the text and not split a surrogate pair.
const holds = (texts, {block, offset}) => block < texts.length && offset < texts[block].length &&
  !(offset > 0 && /^[\ud800-\udbff][\udc00-\udfff]$/.test(texts[block].slice(offset - 1, offset + 1)));
// Refused: the page on screen stays, and its position is reported again.
function refuse() {
  if (!ready) return send('failed', {reason: 'place'});
  jumped = jump.seq;
  jump = null;
  report();
}

function land() {
  const chapter = find(jump.chapter);
  anchor = {chapter: chapter.index, block: jump.block, offset: jump.offset, top: null};
  jumped = jump.seq;
  jump = null;
  owed = 0;
  touching = false;
  restore();
}
function receive(item) {
  if (!validChapter(item)) return send('failed', {reason: 'chapter'});
  // Not asked for, or an answer that is no longer expected.
  if (!requested.delete(item.index) || find(item.index)) return;
  if (jump?.chapter === item.index) {
    if (!holds(item.blocks.map((b) => b[0]), jump)) return refuse();
    // The old page stays on screen until this very task swaps it.
    loaded = loaded.filter((chapter) => {
      if (Math.abs(chapter.index - item.index) === 1) return true;
      chapter.section.remove();
      return false;
    });
    held = [];
    insert(item);
    const wasReady = ready;
    land();
    if (!ready) {
      ready = true;
      send('ready', {fonts: [...document.fonts].map((face) => face.family)});
    }
    tidy();
    report(wasReady);
    return;
  }
  const before = item.index === loaded[0]?.index - 1;
  if (!before && item.index !== loaded.at(-1)?.index + 1) return; // no longer wanted
  if (before && (touching || moving)) { held.push(item); return; }
  insert(item);
  reindex();
  tidy();
  if (owed && !touching && !moving) { const delta = owed; owed = 0; turn(delta, false); }
}

function relayout() {
  applyLook();
  loaded.forEach(measure);
  if (anchor) restore();
}
addEventListener('resize', () => {
  if (!opened || closed || !theme) return;
  touching = false;
  relayout();
  if (ready) report();
});

const validPlace = (at) => at && whole(at.chapter, 0, count - 1) &&
  whole(at.block, 0, 1e6) && whole(at.offset, 0, 1e8);
// Positions carry the number of the last order applied, so the app can tell the
// obsolete ones. While a jump is still arriving, only its landing confirms it.
function applied(seq) {
  if (!whole(seq, 0, 1e9)) return;
  if (jump) jump.seq = seq; else jumped = seq;
}
const commands = {
  font({face}) { if (!opened && faces.length < 6) faces.push(face); },
  async open(m) {
    if (opened) return;
    opened = true;
    if (!whole(m.count, 1, 400) || !validLook(m.theme, m.styles) ||
        !['pages', 'scroll'].includes(m.mode)) return send('failed', {reason: 'open'});
    ({count, theme, styles, mode: asked} = m);
    if (!validPlace(m.at)) return send('failed', {reason: 'open'});
    confirmInitial = m.confirmInitial === true;
    if (faces.length) await session.open(faces, true);
    if (closed) return;
    document.body.append(view);
    applyLook();
    jump = {...m.at, seq: jumped};
    request(jump.chapter);
  },
  chapter: receive,
  look(m) {
    if (!theme || !validLook(m.theme, m.styles) || m.styles.length !== styles.length ||
        !['pages', 'scroll'].includes(m.mode)) return send('failed', {reason: 'look'});
    // A real page turn that was already accepted must not disappear when
    // changing the appearance before its animation settles. Layout-only
    // movement does not qualify. Confirm it under the new sequence/mode.
    let navigated = false;
    if (ready) {
      const turning = wanted !== null && !jump;
      touching = false;
      navigated = settle(false) === true && turning;
    }
    ({theme, styles, mode: asked} = m);
    applied(m.seq);
    relayout();
    if (ready) report(navigated);
  },
  turn(m) { if (whole(m.delta, -1, 1)) turn(m.delta, m.animate === true); },
  go(m) {
    if (!ready || !validPlace(m.at)) return;
    jump = {...m.at, seq: whole(m.seq, 0, 1e9) ? m.seq : jumped};
    const chapter = find(jump.chapter);
    if (!chapter) return request(jump.chapter);
    if (!holds(chapter.blocks.map((b) => b.firstChild.data), jump)) return refuse();
    land(); tidy(); report(true);
  },
  capture({id, seq}) {
    if (!whole(id, 1, 1e9) || !whole(seq, 0, 1e9)) return;
    const settled = mode === 'pages'
      ? Math.abs(view.scrollLeft - shown * width) <= 1
      : Math.abs(view.scrollTop - shown) <= 1;
    const at = ready && seq === jumped && settled && wanted === null && wantedScroll === null && !owed &&
      visibleAnchor(find(anchor.chapter))
      ? {chapter: anchor.chapter, block: anchor.block, offset: anchor.offset}
      : null;
    send('captured', {id, seq, at});
  },
  close() {
    closed = true;
    clearTimeout(settleTimer);
    loaded = held = [];
    document.body.replaceChildren();
    session.close();
    send('closed');
  },
};
addEventListener('message', ({source, data}) => {
  if (source !== parent || closed || !Object.hasOwn(commands, data?.type)) return;
  commands[data.type](data);
});

let selecting = false;
const selected = () => getSelection()?.isCollapsed === false;
addEventListener('touchstart', () => { touching = true; }, {passive: true});
// A dragging finger takes over from an animated turn; a tap does not.
addEventListener('touchmove', () => { wanted = null; wantedScroll = null; }, {passive: true});
for (const type of ['touchend', 'touchcancel']) {
  addEventListener(type, (event) => {
    if (event.touches.length) return;
    touching = false;
    // A finger that stopped exactly on a page produces no further scroll event.
    if (moving) { clearTimeout(settleTimer); settleTimer = setTimeout(rest, 400); }
    else if (held.length) settle();
  }, {passive: true});
}
addEventListener('pointerdown', () => { selecting = selected(); }, {passive: true});
addEventListener('click', (event) => {
  if (event.isTrusted && ready && !selecting && !selected()) {
    send('tap', {x: event.clientX / innerWidth, y: event.clientY / innerHeight});
  }
});
addEventListener('keydown', (event) => {
  const delta = {ArrowRight: 1, PageDown: 1, ' ': 1, ArrowLeft: -1, PageUp: -1}[event.key];
  if (!delta || mode !== 'pages') return;
  event.preventDefault();
  turn(delta, true);
});
send('booted');
