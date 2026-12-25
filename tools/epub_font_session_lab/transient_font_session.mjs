// App-owned document code for an isolated, read-only EPUB renderer.
// This module must only receive sanitized text and validated font candidates
// from the EPUB parser, never the EPUB's own HTML/CSS or remote URLs.
export function embeddingPermission(buffer) {
  if (!(buffer instanceof ArrayBuffer) || buffer.byteLength < 12) return null;
  const view = new DataView(buffer);
  const signature = view.getUint32(0);
  if (signature !== 0x00010000 && signature !== 0x4f54544f) return null;
  const count = view.getUint16(4);
  if (count < 1 || count > 128 || 12 + count * 16 > view.byteLength) return null;
  let permission = null;
  for (let i = 0; i < count; i++) {
    const at = 12 + i * 16;
    if (view.getUint32(at) !== 0x4f532f32) continue; // OS/2
    const offset = view.getUint32(at + 8);
    const length = view.getUint32(at + 12);
    if (permission !== null || offset < 12 + count * 16 ||
        length < 10 || offset + length > view.byteLength) return null;
    permission = view.getUint16(offset + 8);
  }
  return permission;
}

export class TransientFontSession {
  #fontSet;
  #FontFace;
  #faces = new Set();
  #closed = false;
  #started = false;

  constructor(fontSet = document.fonts, FontFaceConstructor = FontFace) {
    this.#fontSet = fontSet;
    this.#FontFace = FontFaceConstructor;
  }

  async open(candidates, allowInstallable = false) {
    if (this.#closed || this.#started || !Array.isArray(candidates) ||
        candidates.length === 0 || candidates.length > 6) return [];
    this.#started = true;
    let budget = 3 * 1024 * 1024;
    const aliases = new Set();
    // Validate the whole manifest before registering anything. License flags
    // here are a second gate, not a replacement for validation of font bytes.
    for (const face of candidates) {
      if (!face || typeof face.alias !== 'string' ||
          !/^MiauFace[0-9]{1,3}$/.test(face.alias) ||
          aliases.has(face.alias) || !(allowInstallable ? [0, 4, 8] : [4, 8]).includes(face.permission) ||
          ![400, 700].includes(face.weight) ||
          !(face.bytes instanceof ArrayBuffer) ||
          face.bytes.byteLength < 12 || face.bytes.byteLength > 1024 * 1024 ||
          face.bytes.byteLength > budget ||
          embeddingPermission(face.bytes) !== face.permission) return [];
      budget -= face.bytes.byteLength;
      aliases.add(face.alias);
    }
    const resolved = await Promise.all(candidates.map(async (item) => {
      // The caller transfers its owned ArrayBuffer; clear it when this decoder
      // finishes, including when close races a font's asynchronous load.
      try {
        if (this.#closed) return null;
        const face = new this.#FontFace(item.alias, item.bytes,
          {weight: String(item.weight)});
        await face.load();
        if (this.#closed) return null;
        this.#fontSet.add(face);
        this.#faces.add(face);
        return item.alias;
      } catch (_) {
        return null;
      } finally {
        new Uint8Array(item.bytes).fill(0);
      }
    }));
    return this.#closed ? [] : resolved.filter((name) => name !== null);
  }

  close() {
    this.#closed = true;
    let removed = true;
    for (const face of this.#faces) {
      removed = this.#fontSet.delete(face) && removed;
    }
    this.#faces.clear();
    // Parent still needs to tear down iframe/WebView, including after errors.
    return removed;
  }
}
