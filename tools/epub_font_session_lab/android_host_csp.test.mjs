import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
import test from 'node:test';

const asset = (name) => readFileSync(
  new URL('../../web/epub_font_session/' + name, import.meta.url), 'utf8',
);
test('Android CSP authorizes only the exact bundled isolated reader script', () => {
  const source = asset('transient_font_session.mjs').replace(/^export /gm, '')
    + '\n' + asset('section_document.mjs');
  const pin = createHash('sha256').update(source).digest('base64');
  const pinDeclaration = /script-src 'self' 'sha256-([^']+)';/.exec(asset('host.html'));
  assert.equal(pinDeclaration?.[1], pin);
});
