// Turns every page inside the frame and returns what was on screen each time:
// every drawn character whose box touches the viewport, noting any that is not
// entirely inside it. Boxes are measured once per mounted chapter; the scroll
// offset is the real one at each turn.
exports.walk = async () => {
  const boxes = new WeakMap();
  const measured = (chapter) => {
    if (boxes.has(chapter)) return boxes.get(chapter);
    const base = chapter.section.getBoundingClientRect(), list = [];
    const range = document.createRange();
    for (const {firstChild: node} of chapter.blocks) {
      for (let i = 0; i < node.length;) {
        const size = node.data.codePointAt(i) > 0xffff ? 2 : 1;
        const char = node.data.substr(i, size);
        range.setStart(node, i); range.setEnd(node, i + size);
        i += size;
        if (!char.trim()) continue;
        const rects = range.getClientRects();
        const r = rects[0];
        list.push(rects.length === 1
          ? [char, r.left - base.left, r.right - base.left, r.top, r.bottom] : [char, NaN]);
      }
    }
    boxes.set(chapter, list);
    return list;
  };
  const out = {read: '', cut: '', empty: 0, pages: 0, most: 0};
  for (;;) {
    const from = out.read.length;
    for (const chapter of loaded) {
      const box = chapter.section.getBoundingClientRect();
      if (box.right <= 0 || box.left >= width) continue;
      for (const [char, left, right, top, bottom] of measured(chapter)) {
        const l = left + box.left, r = right + box.left;
        if (r <= 0 || l >= width) continue;
        out.read += char;
        if (!(l >= 0 && r <= width && top >= 0 && bottom <= height)) out.cut += char;
      }
    }
    out.pages++;
    if (out.read.length === from) out.empty++;
    out.most = Math.max(out.most, loaded.length);
    const last = shown;
    const chapter = anchor.chapter;
    turn(1, false);
    // Only a chapter change waits for the native side.
    for (let i = 0; i < 200 && (owed || requested.size); i++) await new Promise((r) => setTimeout(r, 5));
    if (shown === last && anchor.chapter === chapter) return out;
  }
};
