// Child of a dedicated opaque sandbox. The host passes parser output, not HTML.
const session = new TransientFontSession();
let started = false;
let closing = false;
let markerGeneration;
let parentOrigin;
let lastMarkerRequest = 0;
let scrollIntent = 0;
const blocks = [];
let segmenter;

const nextFrame = () => new Promise(resolve => requestAnimationFrame(resolve));
const viewport = (clip) => {
  const visual = window.visualViewport;
  const root = document.documentElement;
  const left = visual?.offsetLeft ?? 0;
  const top = visual?.offsetTop ?? 0;
  return {
    left: Math.max(left, clip?.left ?? 0),
    top: Math.max(top, clip?.top ?? 0),
    right: Math.min(root.clientWidth, left + (visual?.width ?? innerWidth), clip?.right ?? Infinity),
    bottom: Math.min(root.clientHeight, top + (visual?.height ?? innerHeight), clip?.bottom ?? Infinity),
  };
};
const layout = () => JSON.stringify([
  viewport(), scrollX, scrollY, document.documentElement.scrollHeight,
  document.documentElement.scrollWidth,
]);
async function settledLayout() {
  // Force layout before awaiting any fonts selected by the rendered text.
  layout();
  await document.fonts.ready;
  await nextFrame();
  const previous = layout();
  await nextFrame();
  return document.fonts.status === 'loaded' && layout() === previous;
}

const hasArea = rect => rect.width > 0 && rect.height > 0;
const intersects = (a, b) =>
  a.left < b.right && a.right > b.left && a.top < b.bottom && a.bottom > b.top;
const contained = (rect, clip) =>
  rect.left >= clip.left && rect.right <= clip.right &&
  rect.top >= clip.top && rect.bottom <= clip.bottom;
const whitespace = /^[\p{White_Space}\p{Default_Ignorable_Code_Point}]+$/u;

function glyphRange(range, node, start, end) {
  range.setStart(node, start);
  range.setEnd(node, end);
  return [...range.getClientRects()].filter(hasArea);
}

function glyphRect(range, node, segments, segment) {
  const {index, segment: text} = segment;
  if (whitespace.test(text)) return null;
  const end = index + text.length;
  const boxes = glyphRange(range, node, index, end);
  if (boxes.length !== 1 || /[\ud800-\udfff]/u.test(text)) return null;
  const rect = boxes[0];
  // A split ligature can give two offsets the same box. Reject shared
  // geometry rather than claiming that half of a ligature is a glyph.
  for (const offset of [index - 1, end]) {
    const neighbor = segments.containing(offset);
    if (!neighbor || whitespace.test(neighbor.segment)) continue;
    const neighbors = glyphRange(range, node, neighbor.index, neighbor.index + neighbor.segment.length);
    if (neighbors.some(box => intersects(rect, box))) return null;
  }
  return rect;
}

function isPainted(block) {
  const style = getComputedStyle(block);
  // Android applies the fixed palette or an ARGB color via CSSOM.
  return style.visibility === 'visible' && style.opacity !== '0' &&
    !/^rgba\(.*,\s*0\)$/.test(style.color);
}

function exactMarker(target, clip) {
  const range = document.createRange();
  const first = target ? target.block : 0;
  const last = target ? first + 1 : blocks.length;
  if (!segmenter || !Number.isSafeInteger(first) || first < 0 || last > blocks.length) return null;
  for (let block = first; block < last; block++) {
    const element = blocks[block];
    const node = element.firstChild;
    if (!node || !isPainted(element)) continue;
    // Skip offscreen blocks before segmenting their text.
    if (!target && !intersects(element.getBoundingClientRect(), clip)) continue;
    const segments = segmenter.segment(node.data);
    if (target) {
      if (!validOffset(node.data, target.utf16)) return null;
      const segment = segments.containing(target.utf16);
      if (segment?.index !== target.utf16) return null;
      const rect = glyphRect(range, node, segments, segment);
      return rect ? {marker: target, rect} : null;
    }
    for (const segment of segments) {
      if (whitespace.test(segment.segment)) continue;
      const boxes = glyphRange(range, node, segment.index, segment.index + segment.segment.length);
      if (!boxes.some(box => contained(box, clip))) continue;
      const rect = glyphRect(range, node, segments, segment);
      // The first candidate has ambiguous geometry. Don't substitute a later one.
      return rect ? {marker: {block, utf16: segment.index}, rect} : null;
    }
  }
  return null;
}

async function handleMarker({generation, requestId, target, clip: outerClip}) {
  if (closing || generation !== markerGeneration || !Number.isSafeInteger(requestId) ||
      requestId <= lastMarkerRequest || !outerClip ||
      !['left', 'top', 'right', 'bottom'].every(key => Number.isFinite(outerClip[key]))) return;
  lastMarkerRequest = requestId;
  const intent = scrollIntent;
  const current = () => !closing && requestId === lastMarkerRequest && intent === scrollIntent;
  let marker = null;
  if (await settledLayout() && current()) {
    const clip = viewport(outerClip);
    let found = exactMarker(target, clip);
    if (target && found && !contained(found.rect, clip) && clip.left < clip.right &&
        clip.top < clip.bottom) {
      scrollTo({
        top: scrollY + found.rect.top - (clip.top + clip.bottom) / 2,
        left: scrollX + found.rect.left - (clip.left + clip.right) / 2,
        behavior: 'instant',
      });
      found = await settledLayout() && current() ? exactMarker(target, viewport(outerClip)) : null;
    }
    if (found && contained(found.rect, viewport(outerClip))) marker = found.marker;
  }
  if (!closing && requestId === lastMarkerRequest) {
    send('miau:markerResult', {generation, requestId, marker: current() ? marker : null});
  }
}
const send = (type, detail) => parent.postMessage({type, detail}, '*');
const validOffset = (text, offset) =>
  Number.isInteger(offset) && offset >= 0 && offset < text.length &&
  !(offset > 0 && /[\ud800-\udbff]/.test(text[offset - 1]) &&
    /[\udc00-\udfff]/.test(text[offset]));

const validScalar = (value, min, max) =>
  typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max;
const validArgb = (value) =>
  Number.isInteger(value) && value >= 0 && value <= 0xffffffff;
const cssColor = (argb) => {
  const rgb = argb & 0xffffff;
  const alpha = ((argb >>> 24) & 0xff) / 255;
  const r = (rgb >>> 16) & 0xff;
  const g = (rgb >>> 8) & 0xff;
  const b = rgb & 0xff;
  return alpha >= 1 ? `rgb(${r},${g},${b})` : `rgba(${r},${g},${b},${alpha.toFixed(4)})`;
};
const validTheme = (theme) =>
  theme == null || (typeof theme === 'object' &&
    validScalar(theme.fontSize, 14, 34) &&
    validScalar(theme.lineHeight, 1.2, 2.2) &&
    validScalar(theme.sideMargin, 0, 240) &&
    validScalar(theme.topMargin, 0, 72) &&
    validArgb(theme.ink) &&
    validArgb(theme.paper) &&
    typeof theme.dark === 'boolean');
const validBlockStyle = (style) =>
  style == null || (typeof style === 'object' &&
    (style.align == null || ['left', 'right', 'center', 'justify', 'start', 'end'].includes(style.align)) &&
    validScalar(style.indent, 0, 240) &&
    validScalar(style.topMargin, 0, 96) &&
    validScalar(style.rightMargin, 0, 48) &&
    validScalar(style.bottomMargin, 0, 96) &&
    validScalar(style.leftMargin, 0, 48) &&
    (style.lineHeight == null || validScalar(style.lineHeight, 1.2, 2.2)) &&
    (style.ink == null || validArgb(style.ink)) &&
    (style.paper == null || validArgb(style.paper)));

addEventListener('message', async (event) => {
  if (event.source !== parent || !event.data || typeof event.data !== 'object') return;
  if (event.data.type === 'miau:marker') {
    if (markerGeneration && event.origin === parentOrigin) await handleMarker(event.data);
    return;
  }
  if (event.data.type === 'miau:close') {
    closing = true;
    document.body.replaceChildren();
    send('miau:closed', session.close());
    return;
  }
  if (started || closing || event.data.type !== 'miau:section') return;
  started = true;
  const {parts, fonts, target, theme, generation} = event.data;
  if (!Array.isArray(parts) || !parts.length || parts.length > 500 ||
      !validTheme(theme) ||
      parts.some((part) => !part || typeof part.text !== 'string' ||
        part.text.length > 20000 || !['p', 'h2', 'blockquote'].includes(part.tag) ||
        !validBlockStyle(part.style)) ||
      parts.reduce((sum, item) => sum + item.text.length, 0) > 24000) {
    send('miau:failed');
    return;
  }
  const available = new Set(await session.open(fonts, theme != null));
  if (closing) return;
  if (available.size === 0) { send('miau:failed'); return; }
  if (theme) {
    const rootStyle = document.documentElement.style;
    rootStyle.setProperty('--miau-scheme', theme.dark ? 'dark' : 'light');
    rootStyle.setProperty('--miau-paper', cssColor(theme.paper));
    rootStyle.setProperty('--miau-ink', cssColor(theme.ink));
    rootStyle.setProperty('--miau-font-size', `${theme.fontSize}px`);
    rootStyle.setProperty('--miau-line-height', String(theme.lineHeight));
    rootStyle.setProperty('--miau-side-margin', `${theme.sideMargin}px`);
    rootStyle.setProperty('--miau-top-margin', `${theme.topMargin}px`);
  }
  const column = theme ? document.createElement('div') : document.body;
  if (theme) column.className = 'miau-column';
  for (const part of parts) {
    const node = document.createElement(part.tag);
    node.textContent = part.text;
    // Use only loaded aliases and fixed weights, never ebook CSS or URLs.
    const loadedFace = available.has(part.alias);
    if (loadedFace) node.dataset.face = part.alias;
    if (['serif', 'sans-serif', 'monospace'].includes(part.genericFamily)) {
      node.style.fontFamily = loadedFace
        ? `${part.alias}, ${part.genericFamily}` : part.genericFamily;
    }
    if (part.weight === 700) node.classList.add('bold');
    if (theme && part.style) {
      const s = part.style;
      if (s.align) node.style.textAlign = s.align;
      if (s.indent > 0) node.style.textIndent = `${s.indent}px`;
      node.style.margin = `${s.topMargin}px ${s.rightMargin}px ${s.bottomMargin}px ${s.leftMargin}px`;
      if (s.lineHeight != null) node.style.lineHeight = String(s.lineHeight);
      if (s.ink != null) node.style.color = cssColor(s.ink);
      if (s.paper != null) node.style.backgroundColor = cssColor(s.paper);
    }
    column.append(node);
    blocks.push(node);
  }
  if (theme) document.body.append(column);
  let revealed = false;
  if (target && Number.isInteger(target.block) && blocks[target.block]) {
    const node = blocks[target.block].firstChild;
    if (node && validOffset(node.data, target.utf16)) {
      const range = document.createRange();
      range.setStart(node, target.utf16);
      range.setEnd(node, target.utf16 +
        (node.data.codePointAt(target.utf16) > 0xffff ? 2 : 1));
      const rect = range.getClientRects()[0];
      if (rect) {
        scrollTo({top: scrollY + rect.top - innerHeight * .15});
        revealed = true;
      }
    }
  }
  if (Number.isSafeInteger(generation) && generation > 0) {
    parentOrigin = event.origin;
    if (typeof Intl.Segmenter === 'function') {
      segmenter = new Intl.Segmenter(undefined, {granularity: 'grapheme'});
    }
    markerGeneration = generation;
  }
  send('miau:ready', {revealed, faces: [...available]});
});
const markUserScroll = (event) => {
  if (!started || closing || !event.isTrusted) return;
  if (event.type !== 'touchmove') {
    touch = null;
    cancelTap();
  }
  scrollIntent++;
  send('miau:userScroll');
};
const markerViewportChanged = () => {
  if (markerGeneration && !closing) send('miau:markerViewportChanged');
};
addEventListener('scroll', markerViewportChanged, {passive: true});
addEventListener('resize', markerViewportChanged);
globalThis.visualViewport?.addEventListener('scroll', markerViewportChanged, {passive: true});
globalThis.visualViewport?.addEventListener('resize', markerViewportChanged);
addEventListener('wheel', markUserScroll, {passive:true});
addEventListener('touchmove', markUserScroll, {passive:true});
addEventListener('keydown', (event) => {
  if (['ArrowUp','ArrowDown','PageUp','PageDown','Home','End',' '].includes(event.key)) {
    markUserScroll(event);
  }
});
// A DOM event inside the opaque reader never propagates to Flutter. Offer
// only a trusted, stationary, single touch without an active selection.
let touch = null;
let pendingTap = null;
const hasSelection = () => getSelection()?.isCollapsed === false;
const cancelTap = () => {
  clearTimeout(pendingTap);
  pendingTap = null;
};
const slop = (event) =>
  Math.hypot(event.clientX - touch.x, event.clientY - touch.y);
addEventListener('pointerdown', (event) => {
  if (!event.isTrusted || event.pointerType !== 'touch') return;
  const secondTap = pendingTap !== null;
  cancelTap();
  if (secondTap || !event.isPrimary || !started || closing || hasSelection()) {
    touch = null;
    return;
  }
  touch = {id: event.pointerId, x: event.clientX, y: event.clientY, time: event.timeStamp};
}, {passive:true});
addEventListener('pointermove', (event) => {
  if (touch && event.pointerId === touch.id && slop(event) > 10) touch = null;
}, {passive:true});
addEventListener('pointercancel', () => {
  touch = null;
  cancelTap();
}, {passive:true});
addEventListener('selectionchange', () => {
  if (hasSelection()) {
    touch = null;
    cancelTap();
  }
});
addEventListener('pointerup', (event) => {
  if (!touch || !event.isTrusted || event.pointerId !== touch.id) return;
  const elapsed = event.timeStamp - touch.time;
  const moved = slop(event) > 10;
  touch = null;
  if (closing || hasSelection() || elapsed < 0 || elapsed > 240 || moved) return;
  const x = event.clientX / innerWidth;
  const y = event.clientY / innerHeight;
  pendingTap = setTimeout(() => {
    pendingTap = null;
    if (!closing && !hasSelection()) send('miau:singleTap', {x, y});
  }, 280);
}, {passive:true});
send('miau:booted');
