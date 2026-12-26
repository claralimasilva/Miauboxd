import base64, io, json
from pathlib import Path
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

f=FontBuilder(1000,isTTF=True)
f.setupGlyphOrder(['.notdef','A'])
f.setupCharacterMap({65:'A'})
p=TTGlyphPen(None); empty=p.glyph()
p=TTGlyphPen(None)
p.moveTo((0,0)); p.lineTo((720,0)); p.lineTo((720,650)); p.lineTo((0,650)); p.closePath()
f.setupGlyf({'.notdef':empty,'A':p.glyph()})
f.setupHorizontalMetrics({'.notdef':(760,0),'A':(760,0)})
f.setupHorizontalHeader(ascent=900,descent=-200)
f.setupNameTable({'familyName':'MiauLicensedFixture','styleName':'Regular','uniqueFontIdentifier':'MiauLicensedFixture','fullName':'MiauLicensedFixture','psName':'MiauLicensedFixture'})
f.setupOS2(sTypoAscender=900,sTypoDescender=-200,usWinAscent=900,usWinDescent=200,fsType=4)
f.setupPost()
mem=io.BytesIO(); f.save(mem)

texts = ["  😀e\u0301 A", "A " * 1200] + ["AAAA"] * 28
payload = {
    "parts": [
        {"tag": "p", "text": text, "alias": "MiauFace1", "weight": 400}
        for text in texts
    ],
    "fonts": [{
        "alias": "MiauFace1",
        "bytes": base64.b64encode(mem.getvalue()).decode(),
        "permission": 4,
        "weight": 400,
    }],
    "target": {"block": 23, "utf16": 1},
}
def encode(snapshot):
    return base64.b64encode(json.dumps(snapshot).encode()).decode()

script = """
const status = document.querySelector('#status');
const disabled = new URL(location.href).searchParams.has('disabled');
const payload = disabled ? LEGACY : ENABLED;
const generation = 17;
let requestId = 0;
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const assert = (condition, message) => { if (!condition) throw Error(message); };
const equal = (actual, block, utf16, message) =>
  assert(actual?.block === block && actual?.utf16 === utf16,
    message + ' (' + JSON.stringify(actual) + ')');
async function until(read) {
  for (let i = 0; i < 80; i++) {
    const value = read();
    if (value !== null) return value;
    await delay(25);
  }
  throw Error('timed out');
}
function ask(target = null) {
  const id = ++requestId;
  assert(window.miauRequestLocalMarker(generation, id, target), 'request rejected: ' + id);
  return id;
}
async function take(id) {
  const result = await until(() => window.miauTakeLocalMarker(generation, id));
  assert(result.generation === generation && result.requestId === id, 'response identity');
  assert(window.miauTakeLocalMarker(generation, id) === null, 'response was not drained');
  return result.marker;
}

try {
  for (let offset = 0; offset < payload.length; offset += 256) {
    assert(window.miauAppendLocalSection(payload.slice(offset, offset + 256)), 'chunk rejected');
  }
  window.miauFinishLocalSection();
  const state = await until(() => {
    const value = document.documentElement.dataset.miauState;
    return value === 'loading' ? null : value;
  });
  const view = document.querySelector('iframe');
  assert(state === 'ready' && view && document.fonts.size === 0, 'isolated view/font readiness');
  assert(view.getAttribute('sandbox') === 'allow-scripts' && view.contentDocument === null,
    'iframe lost its opaque origin');
  const frameWindow = view.contentWindow;
  if (disabled) {
    assert(!window.miauRequestLocalMarker(generation, 1, null), 'opt-in absent');
  } else {
    const initial = await take(ask());
    assert(initial?.block > 1 && initial.block <= 23, 'original locator was not revealed');

    equal(await take(ask({block: 0, utf16: 2})), 0, 2, 'emoji reveal');
    const capture = ask();
    // Ignore replies from a different window/origin or for the wrong generation/ID.
    for (const [source, origin, gen, id] of [
      [window, 'null', generation, capture],
      [frameWindow, location.origin, generation, capture],
      [frameWindow, 'null', generation + 1, capture],
      [frameWindow, 'null', generation, capture - 1],
    ]) {
      window.dispatchEvent(new MessageEvent('message', {
        source, origin,
        data: {type: 'miau:markerResult', detail: {
          generation: gen, requestId: id, marker: {block: 29, utf16: 0},
        }},
      }));
    }
    equal(await take(capture), 0, 2, 'first complete glyph skips collapsed whitespace');
    assert(!window.miauRequestLocalMarker(generation + 1, requestId + 1, null), 'foreign generation');
    assert(!window.miauRequestLocalMarker(generation, requestId, null), 'duplicate ID');
    assert(!window.miauRequestLocalMarker(generation, 1.5, null), 'fractional ID');
    for (const target of [
      {block: -1, utf16: 0}, {block: 30, utf16: 0}, {block: 0, utf16: -1},
      {block: 0, utf16: 3}, {block: 0, utf16: 8}, {block: 0, utf16: 2.5},
    ]) {
      assert(!window.miauRequestLocalMarker(generation, requestId + 1, target),
        'invalid UTF-16 marker accepted: ' + JSON.stringify(target));
    }
    assert(await take(ask({block: 0, utf16: 0})) === null, 'collapsed whitespace');
    assert(await take(ask({block: 0, utf16: 5})) === null, 'combining mark was treated as a glyph');
    equal(await take(ask({block: 0, utf16: 4})), 0, 4, 'composed grapheme reveal');

    const stale = ask({block: 29, utf16: 0});
    const current = ask({block: 1, utf16: 1400});
    equal(await take(current), 1, 1400, 'intra-block reveal after supersession');
    assert(window.miauTakeLocalMarker(generation, stale) === null, 'stale result survived');
    const wrapped = await take(ask());
    assert(wrapped?.block === 1 && wrapped.utf16 > 0 && wrapped.utf16 <= 1400,
      'capture should find the first fully visible line within the same block');

    equal(await take(ask({block: 29, utf16: 0})), 29, 0, 'end-of-document scroll clamp');
    assert(document.querySelector('iframe') === view && view.contentWindow === frameWindow,
      'revealing replaced the iframe');
    view.style.height = '8px';
    await delay(80);
    assert(await take(ask()) === null, 'partially clipped glyph was captured');
    assert(await take(ask({block: 29, utf16: 0})) === null, 'clipped glyph was reported as revealed');
    const pending = ask();
    window.miauCloseLocalSection();
    assert(window.miauTakeLocalMarker(generation, pending) === null, 'closed mailbox retained result');
  }
  window.miauCloseLocalSection();
  await until(() => document.querySelector('iframe') ? null : true);
  status.textContent = 'PASS Android isolated EPUB marker';
} catch (error) {
  status.textContent = 'FAIL ' + error.message;
}
""".replace("LEGACY", json.dumps(encode(payload))).replace(
    "ENABLED", json.dumps(encode({**payload, "generation": 17})),
)
Path("android_smoke.mjs").write_text(script)
Path("smoke.html").write_text(
    # The disposable fixture is mounted below /android-epub-fixture/ in CI.
    Path("host.html").read_text().replace('src="/android_host.mjs"', 'src="./android_host.mjs"')
    + '<pre id=status>RUNNING</pre><script src="./android_smoke.mjs" type="module"></script>'
)
