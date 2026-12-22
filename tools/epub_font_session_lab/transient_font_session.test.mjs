import test from 'node:test';
import assert from 'node:assert/strict';
import {TransientFontSession} from './transient_font_session.mjs';

const fixture = (n, permission) => {
  // Synthetic SFNT directory + OS/2 gate only; the runtime decoder is mocked.
  const bytes = new ArrayBuffer(48);
  const view = new DataView(bytes);
  view.setUint32(0, 0x00010000);
  view.setUint16(4, 1);
  view.setUint32(12, 0x4f532f32);
  view.setUint32(20, 28);
  view.setUint32(24, 20);
  view.setUint16(36, permission);
  return {alias: 'MiauFace' + n, permission, weight: 400, bytes};
};
class Face {
  constructor(alias) { this.alias = alias; }
  async load() {}
}
test('document owns only its temporary faces and releases both on close', async () => {
  const unrelated = new Face('other');
  const fonts = new Set([unrelated]);
  const session = new TransientFontSession(fonts, Face);
  const faces = [fixture(1, 4), fixture(2, 8)];
  assert.deepEqual(await session.open(faces), ['MiauFace1', 'MiauFace2']);
  assert.equal(fonts.size, 3);
  assert(faces.every((f) => new Uint8Array(f.bytes).every((b) => b === 0)));
  assert.equal(session.close(), true);
  assert.deepEqual([...fonts], [unrelated]);
  assert.deepEqual(await session.open([fixture(3, 4)]), []);
});
test('close while decoding cannot re-register on callback', async () => {
  let release;
  const fonts = new Set();
  class Delayed extends Face { load() { return new Promise((ok) => release = ok); } }
  const session = new TransientFontSession(fonts, Delayed);
  const face = fixture(1, 4);
  const opening = session.open([face]);
  session.close();
  release();
  assert.deepEqual(await opening, []);
  assert.equal(fonts.size, 0);
  assert(new Uint8Array(face.bytes).every((b) => b === 0));
});
test('mixed restricted manifest and duplicates never load any face', async () => {
  for (const input of [[fixture(1, 4), fixture(2, 2)], [fixture(1, 4), fixture(1, 8)]]) {
    const fonts = new Set();
    const session = new TransientFontSession(fonts, Face);
    assert.deepEqual(await session.open(input), []);
    assert.equal(fonts.size, 0);
  }
});

test('false permission metadata cannot accept restricted OS/2 bytes', async () => {
  const fonts = new Set();
  const session = new TransientFontSession(fonts, Face);
  assert.deepEqual(await session.open([{...fixture(1, 2), permission: 4}]), []);
  assert.equal(fonts.size, 0);
});
