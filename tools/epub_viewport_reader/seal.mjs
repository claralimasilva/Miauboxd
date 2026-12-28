// The sandboxed child inherits the policy of host.html, so the hash of the one
// script it may run is pinned there. Run after editing the reader; --check
// only verifies.
import {createHash} from 'node:crypto';
import {readFileSync, writeFileSync} from 'node:fs';

const at = (path) => new URL(path, import.meta.url);
const read = (path) => readFileSync(at(path), 'utf8');
const script = read('../../web/epub_font_session/transient_font_session.mjs')
  .replace(/^export /gm, '') + '\n' + read('../../assets/epub_viewport/viewport_reader.mjs');
const hash = `'sha256-${createHash('sha256').update(script).digest('base64')}'`;
const host = read('../../assets/epub_viewport/host.html');
const sealed = host.replace(/script-src [^;]*;/, `script-src 'self' ${hash};`);
if (process.argv.includes('--check')) {
  if (host !== sealed) { console.error('host.html: run node seal.mjs'); process.exit(1); }
} else {
  writeFileSync(at('../../assets/epub_viewport/host.html'), sealed);
}
