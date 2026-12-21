// Child of a dedicated opaque sandbox. The host passes parser output, not HTML.
const session = new TransientFontSession();
let started = false;
let closing = false;
const send = (type, detail) => parent.postMessage({type, detail}, '*');
const validOffset = (text, offset) =>
  Number.isInteger(offset) && offset >= 0 && offset < text.length &&
  !(offset > 0 && /[\ud800-\udbff]/.test(text[offset - 1]) &&
    /[\udc00-\udfff]/.test(text[offset]));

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
  const {parts, fonts, target} = event.data;
  if (!Array.isArray(parts) || !parts.length || parts.length > 500 ||
      parts.some((part) => !part || typeof part.text !== 'string' ||
        part.text.length > 20000 || !['p', 'h2', 'blockquote'].includes(part.tag)) ||
      parts.reduce((sum, item) => sum + item.text.length, 0) > 24000) {
    send('miau:failed');
    return;
  }
  const available = new Set(await session.open(fonts));
  if (closing) return;
  if (available.size === 0) { send('miau:failed'); return; }
  const blocks = [];
  for (const part of parts) {
    const node = document.createElement(part.tag);
    node.textContent = part.text;
    // Use only loaded aliases and fixed weights, never ebook CSS or URLs.
    if (available.has(part.alias)) node.dataset.face = part.alias;
    if (part.weight === 700) node.classList.add('bold');
    document.body.append(node);
    blocks.push(node);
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
