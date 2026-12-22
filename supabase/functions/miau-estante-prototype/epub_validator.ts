import { Uint8ArrayReader, ZipReader, type FileEntry } from "@zip.js/zip.js";
const MAX_BODY = 32 * 1024 * 1024;
const MAX_TOTAL = 96 * 1024 * 1024;
const MAX_FILE = 24 * 1024 * 1024;
const MAX_MARKUP = 2 * 1024 * 1024;
const types = new Set(["opf","ncx","xml","xhtml","html","htm","svg","css"]);
const forbidden = /\.(?:js|mjs|wasm|exe|dll|sh|bat|cmd|jar|zip|rar|7z|epub|apk|php)$/i;
const active = /<\s*(?:[\w-]+:)?(?:script|iframe|frame|object|embed|foreignObject|form)\b|\bon[a-z]+\s*=|javascript\s*:|<\s*!DOCTYPE(?!\s+html\s*>)|<\s*!ENTITY/i;
const decoding = new TextDecoder("utf-8", {fatal:true});

export async function validateEpub(data: Uint8Array): Promise<boolean> {
  if (data.length < 58 || data.length > MAX_BODY) return false;
  const header = new DataView(data.buffer,data.byteOffset,data.byteLength);
  // EPUB first local header is the uncompressed, unencrypted exact mimetype.
  if (header.getUint32(0,true)!==0x04034b50 ||
      header.getUint16(6,true)!==0 || header.getUint16(8,true)!==0 ||
      header.getUint32(18,true)!==20 || header.getUint32(22,true)!==20 ||
      header.getUint16(26,true)!==8 || header.getUint16(28,true)!==0 ||
      String.fromCharCode(...data.subarray(30,58))!=="mimetypeapplication/epub+zip") return false;
  const zip = new ZipReader(new Uint8ArrayReader(data), {useWebWorkers:false,checkSignature:true});
  try {
    const names = new Set<string>();
    const packages = new Set<string>();
    let container: string | undefined;
    let declared = 0, actual = 0, files = 0;
    for await (const e of zip.getEntriesGenerator()) {
      if (++files > 2048) return false;
      const name = e.filename;
      const fragments = name.replace(/\/$/,"").split("/");
      if (e.encrypted || name.length>384 || /[\\:%\p{Cc}\p{Cf}]/u.test(name) ||
          fragments.some(part=> !part || part==="." || part===".." || /[. ]$/.test(part)) ||
          forbidden.test(name)) return false;
      const normalized = name.normalize("NFC").toLowerCase().replace(/\/$/,"");
      if (names.has(normalized)) return false;
      names.add(normalized);
      if (e.directory) continue;
      const file = e as FileEntry;
      if (!Number.isSafeInteger(file.uncompressedSize) || file.uncompressedSize < 0 ||
          file.uncompressedSize > MAX_FILE || (declared += file.uncompressedSize) > MAX_TOTAL ||
          !Number.isSafeInteger(file.compressedSize) || file.compressedSize < 0 ||
          file.compressedSize > data.length ||
          file.uncompressedSize > Math.max(65536,file.compressedSize*180)) return false;
      const extension = name.split(".").at(-1)?.toLowerCase() ?? "";
      const markup = types.has(extension) || name==="mimetype";
      if (markup && file.uncompressedSize > MAX_MARKUP) return false;
      let size = 0;
      const pieces: Uint8Array[] = [];
      await file.getData(new WritableStream<Uint8Array>({
        write(part) {
          size += part.length;
          actual += part.length;
          if (size > file.uncompressedSize || actual > MAX_TOTAL) throw Error("Archive limit");
          if (markup) pieces.push(part.slice());
        },
      }), {checkSignature:true});
      if (size !== file.uncompressedSize) return false;
      if (markup) {
        const joined = new Uint8Array(size);
        let offset=0;
        for (const piece of pieces) {joined.set(piece,offset); offset+=piece.length;}
        const doc=decoding.decode(joined);
        if (doc.includes("\0") || active.test(doc)) return false;
        if (name==="mimetype" && doc!=="application/epub+zip") return false;
        if (name==="META-INF/container.xml") container=doc;
        if (extension==="opf" && /<\s*(?:[\w-]+:)?package\b/i.test(doc)) packages.add(name);
      }
    }
    if (!names.has("mimetype") || !container || !/<\s*(?:[\w-]+:)?container\b/i.test(container)) return false;
    const root = [...container.matchAll(/<\s*(?:[\w-]+:)?rootfile\b[^>]*\bfull-path\s*=\s*(["'])([^"']+)\1/gi)];
    return root.length>0 && root.every(match=>packages.has(match[2]));
  } catch { return false; } finally { await zip.close(); }
}
