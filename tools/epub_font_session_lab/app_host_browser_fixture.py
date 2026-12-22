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
script = """
import './epub_font_session/bootstrap.mjs';
const font = base64Decode(FONT);
function base64Decode(s) { return Uint8Array.from(atob(s), c=>c.charCodeAt(0)).buffer; }
const container = document.querySelector('#host');
const result = document.querySelector('#result');
const snapshot = {
  fonts:[{alias:'MiauFace1',permission:4,weight:400,bytes:font}],
  parts:Array.from({length:30},()=>({tag:'p',text:'AAAA',weight:400,alias:'MiauFace1'})),
  target:{block:22,utf16:1},
};
const teardown = window.miauMountIsolatedEpub(container,snapshot,()=>{
  const actual = container.querySelector('iframe');
  if (!actual || font.byteLength !== 0 || document.fonts.size !== 0) {
    result.textContent='FAIL mount ownership';
    teardown();
    return;
  }
  teardown();
  setTimeout(()=>{
    result.textContent=container.querySelector('iframe')
      ? 'FAIL live iframe'
      : 'PASS app bootstrap, licensed face, existing locator, disposal';
  },400);
},()=>{result.textContent='FAIL fallback';},()=>{});
""".replace('FONT', json.dumps(base64.b64encode(mem.getvalue()).decode()))
Path('smoke.html').write_text('<!doctype html><meta charset=utf-8><pre id=result>RUNNING</pre><div id=host></div><script type=module>'+script+'</script>')
