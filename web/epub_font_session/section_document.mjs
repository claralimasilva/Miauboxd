// Child of a dedicated opaque sandbox. The host passes parser output, not HTML.
const session = new TransientFontSession();
let started = false;
let closing = false;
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
    ((theme.effectiveBodySize == null && theme.effectiveHeadingSize == null) ||
      (validScalar(theme.effectiveBodySize, 8, 96) &&
        validScalar(theme.effectiveHeadingSize, 8, 120))) &&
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
    (style.lineHeight == null || validScalar(style.lineHeight, 1.0, 2.2)) &&
    (style.ink == null || validArgb(style.ink)) &&
    (style.paper == null || validArgb(style.paper)));

// The active child exclusively owns the live geometry. No font bytes or text
// are exchanged during an appearance-only update.
let activeTheme = null;
let activeParts = [];
let activeBlocks = [];
const applyTheme = (theme) => {
  const rootStyle = document.documentElement.style;
  rootStyle.setProperty('--miau-scheme', theme.dark ? 'dark' : 'light');
  rootStyle.setProperty('--miau-paper', cssColor(theme.paper));
  rootStyle.setProperty('--miau-ink', cssColor(theme.ink));
  rootStyle.setProperty('--miau-font-size', `${theme.effectiveBodySize ?? theme.fontSize}px`);
  rootStyle.setProperty('--miau-heading-size', theme.effectiveHeadingSize == null
    ? '1.25em' : `${theme.effectiveHeadingSize}px`);
  rootStyle.setProperty('--miau-line-height', String(theme.lineHeight));
  rootStyle.setProperty('--miau-side-margin', `${theme.sideMargin}px`);
  rootStyle.setProperty('--miau-top-margin', `${theme.topMargin}px`);
};
const validAppearancePart = (part, theme) =>
  part && (part.effectiveSize == null || (theme.effectiveBodySize != null &&
    validScalar(part.effectiveSize, 8, 160))) && validBlockStyle(part.style);
const applyPartAppearance = (node, part) => {
  const s = part.style;
  node.style.fontSize = part.effectiveSize == null ? '' : `${part.effectiveSize}px`;
  node.style.textAlign = s?.align ?? '';
  node.style.textIndent = s?.indent > 0 ? `${s.indent}px` : '';
  node.style.margin = s ? `${s.topMargin}px ${s.rightMargin}px ${s.bottomMargin}px ${s.leftMargin}px` : '';
  node.style.lineHeight = s?.lineHeight == null ? '' : String(s.lineHeight);
  node.style.color = s?.ink == null ? '' : cssColor(s.ink);
  node.style.backgroundColor = s?.paper == null ? '' : cssColor(s.paper);
};
const glyphRect = (node, offset) => {
  if (!node || !validOffset(node.data, offset)) return null;
  const range = document.createRange();
  range.setStart(node, offset);
  range.setEnd(node, offset + (node.data.codePointAt(offset) > 0xffff ? 2 : 1));
  return range.getClientRects()[0] ?? null;
};
const visibleGlyph = (rect) => rect && rect.width > 0 && rect.height > 0 &&
  rect.bottom > 0 && rect.top < innerHeight && rect.right > 0 && rect.left < innerWidth;
const visibleAnchor = () => {
  // Only a measured glyph in an existing block is evidence. A caret in blank
  // padding or a stale offset is not. The fixed sample budget is independent
  // of book length; unsupported layouts leave the previous appearance intact.
  if (typeof document.caretRangeFromPoint !== 'function') return null;
  for (const y of [.15, .25, .35, .5, .05, .65, .8, .95]) {
    for (const x of [.5, .25, .75, .1, .9]) {
      const caret = document.caretRangeFromPoint(innerWidth * x, innerHeight * y);
      const node = caret?.startContainer;
      const block = activeBlocks.findIndex(item => item.firstChild === node);
      if (block < 0) continue;
      const offset = caret.startOffset;
      const rect = glyphRect(node, offset);
      if (visibleGlyph(rect)) return {block, offset, top: rect.top};
    }
  }
  return null;
};
const reflow = (theme, parts) => {
  if (!activeTheme || !theme || !validTheme(theme) || theme.effectiveBodySize == null ||
      !Array.isArray(parts) || parts.length !== activeBlocks.length ||
      parts.some(part => !validAppearancePart(part, theme)) ||
      getSelection()?.isCollapsed === false) return false;
  const anchor = visibleAnchor();
  if (!anchor) return false;
  const oldY = scrollY;
  const apply = (nextTheme, nextParts) => {
    applyTheme(nextTheme);
    activeBlocks.forEach((node, i) => applyPartAppearance(node, nextParts[i]));
  };
  try {
    apply(theme, parts);
    const rect = glyphRect(activeBlocks[anchor.block].firstChild, anchor.offset);
    if (!rect || !Number.isFinite(rect.top)) throw Error('Missing anchor');
    scrollTo({top: scrollY + rect.top - anchor.top, behavior: 'instant'});
    const placed = glyphRect(activeBlocks[anchor.block].firstChild, anchor.offset);
    if (!visibleGlyph(placed)) throw Error('Anchor not visible');
    // At a document edge WebView can clamp the scroll offset; the glyph
    // still has to remain visible, rather than claiming a content jump.
    activeTheme = theme;
    activeParts = parts;
    return true;
  } catch (_) {
    apply(activeTheme, activeParts);
    scrollTo({top: oldY, behavior: 'instant'});
    return false;
  }
};
addEventListener('message', async (event) => {
  if (event.source !== parent || !event.data || typeof event.data !== 'object') return;
  if (event.data.type === 'miau:close') {
    closing = true;
    activeTheme = null;
    activeParts = [];
    activeBlocks = [];
    document.body.replaceChildren();
    send('miau:closed', session.close());
    return;
  }
  if (event.data.type === 'miau:reflow') {
    const {id, expires, theme, parts} = event.data;
    if (!Number.isSafeInteger(id) || id < 1 || !Number.isFinite(expires)) return;
    let applied = false;
    if (started && !closing && Date.now() <= expires) {
      try { applied = reflow(theme, parts); } catch (_) { /* previous view kept */ }
    }
    send('miau:reflowResult', {id, applied});
    return;
  }
  if (started || closing || event.data.type !== 'miau:section') return;
  started = true;
  const {parts, fonts, target, theme} = event.data;
  if (!Array.isArray(parts) || !parts.length || parts.length > 500 ||
      !validTheme(theme) ||
      parts.some((part) => !part || typeof part.text !== 'string' ||
        part.text.length > 20000 || !['p', 'h2', 'blockquote'].includes(part.tag) ||
        (part.effectiveSize != null && (!theme || theme.effectiveBodySize == null || !validScalar(part.effectiveSize, 8, 160))) ||
        !validBlockStyle(part.style)) ||
      parts.reduce((sum, item) => sum + item.text.length, 0) > 24000) {
    send('miau:failed');
    return;
  }
  const available = new Set(await session.open(fonts, theme != null));
  if (closing) return;
  if (available.size === 0) { send('miau:failed'); return; }
  if (theme) applyTheme(theme);
  const column = theme ? document.createElement('div') : document.body;
  if (theme) column.className = 'miau-column';
  const blocks = [];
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
    if (theme) applyPartAppearance(node, part);
    column.append(node);
    blocks.push(node);
  }
  if (theme) {
    document.body.append(column);
    activeTheme = theme;
    activeParts = parts.map(({effectiveSize, style}) => ({effectiveSize, style}));
    activeBlocks = blocks;
  }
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
  send('miau:ready', {revealed, faces: [...available]});
});
const markUserScroll = (event) => {
  if (!started || closing || !event.isTrusted) return;
  if (event.type !== 'touchmove') {
    touch = null;
    cancelTap();
  }
  send('miau:userScroll');
};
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
