const assert = require('node:assert/strict');
globalThis.self = globalThis;
let seen = 0;
globalThis.consumeSnapshot = (message) => {
  assert.equal(message.parts[0].text, 'Capítulo 🙂');
  assert.equal(message.parts[0].tag, 'h2');
  assert.equal(message.parts[0].alias, 'MiauFace1');
  assert.equal(message.parts[1].tag, 'p');
  assert.deepEqual([message.target.block, message.target.utf16], [0, 9]);
  const face = message.fonts[0];
  assert.equal(face.permission, 4);
  assert.equal(face.weight, 700);
  assert.equal(face.bytes.byteLength, 24);
  assert.equal(new Uint8Array(face.bytes)[0], 91);
  const arrival = structuredClone(message, {transfer:[face.bytes]});
  assert.equal(face.bytes.byteLength, 0);
  assert.equal(new Uint8Array(arrival.fonts[0].bytes)[0], 91);
  seen++;
};
require('./compiled.js');
setTimeout(() => {
  assert.equal(seen, 2);
  console.log('PASS compiled Dart-to-JS payload and repeat transfer ownership');
},0);
