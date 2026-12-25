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

addEventListener('message', async (event) => {
  if (event.source !== parent || !event.data || typeof event.data !== 'object') return;
  if (event.data.type === 'miau:close') {
    closing = true;
    document.body.replaceChildren();
    send('miau:closed', session.close());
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
  if (theme) {
    const rootStyle = document.documentElement.style;
    rootStyle.setProperty('--miau-scheme', theme.dark ? 'dark' : 'light');
    rootStyle.setProperty('--miau-paper', cssColor(theme.paper));
    rootStyle.setProperty('--miau-ink', cssColor(theme.ink));
    rootStyle.setProperty('--miau-font-size', `${theme.effectiveBodySize ?? theme.fontSize}px`);
    if (theme.effectiveHeadingSize != null) {
      rootStyle.setProperty('--miau-heading-size', `${theme.effectiveHeadingSize}px`);
    }
    rootStyle.setProperty('--miau-line-height', String(theme.lineHeight));
    rootStyle.setProperty('--miau-side-margin', `${theme.sideMargin}px`);
    rootStyle.setProperty('--miau-top-margin', `${theme.topMargin}px`);
  }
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
    if (theme && part.effectiveSize != null) node.style.fontSize = `${part.effectiveSize}px`;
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
