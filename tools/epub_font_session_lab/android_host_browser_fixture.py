import base64, io, json
from pathlib import Path
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

def synthetic_face(label, permission, advance):
    f=FontBuilder(1000,isTTF=True)
    f.setupGlyphOrder(['.notdef','A'])
    f.setupCharacterMap({65:'A'})
    p=TTGlyphPen(None); empty=p.glyph()
    p=TTGlyphPen(None)
    p.moveTo((0,0)); p.lineTo((advance-40,0)); p.lineTo((advance-40,650)); p.lineTo((0,650)); p.closePath()
    f.setupGlyf({'.notdef':empty,'A':p.glyph()})
    f.setupHorizontalMetrics({'.notdef':(advance,0),'A':(advance,0)})
    f.setupHorizontalHeader(ascent=900,descent=-200)
    f.setupNameTable({'familyName':label,'styleName':'Regular','uniqueFontIdentifier':label,'fullName':label,'psName':label})
    f.setupOS2(sTypoAscender=900,sTypoDescender=-200,usWinAscent=900,usWinDescent=200,fsType=permission)
    f.setupPost()
    mem=io.BytesIO(); f.save(mem)
    return base64.b64encode(mem.getvalue()).decode()

# Two temporary chapter-label faces plus an editable body face. The nonlinear
# sizes have already been resolved by Flutter; the Android host uses CSS px.
fonts = [
    {"alias": f"MiauFace{i}", "bytes": synthetic_face(f"MiauSynthetic{i}", permission, advance),
     "permission": permission, "weight": 400}
    for i, permission, advance in [(1,4,760), (2,4,640), (3,8,520)]
]
parts = [{"tag":"p","text":"AAAA","alias":f"MiauFace{i}","weight":400} for i in (1,2)]
parts += [{"tag":"h2","text":"AAAA","alias":"MiauFace2","weight":400}]
parts += [{"tag":"p","text":"AAAA","alias":"MiauFace3","weight":400} for _ in range(30)]
payload = {
    "parts": parts, "fonts": fonts, "target": {"block":23,"utf16":1},
    "theme": {"fontSize":24,"effectiveBodySize":48,"effectiveHeadingSize":55.5,
              "lineHeight":1.8,"sideMargin":18,"topMargin":8,"ink":0xff000000,
              "paper":0xffffffff,"dark":False},
}
def encoded(data):
    return base64.b64encode(json.dumps(data).encode()).decode()

# Preserve the locator/teardown smoke, plus two synthetic geometry fixtures
# without a target so the first body/title glyphs are visible.
geometry = {**payload, "target": None, "theme": {**payload["theme"], "paper": 0xfff7ece8}}
geometry_short = {**geometry, "parts": parts[:3]}
payload = encoded(payload)
geometry = encoded(geometry)
geometry_short = encoded(geometry_short)
script = """
const status = document.querySelector('#status');
const mode=new URL(location.href).searchParams.get('geometry');
const payload=mode==='long' ? GEOMETRY_LONG : mode==='short' ? GEOMETRY_SHORT : PAYLOAD;
for(let offset=0;offset<payload.length;offset+=256) {
 if(!window.miauAppendLocalSection(payload.slice(offset,offset+256))) throw Error('chunk rejected');
}
window.miauFinishLocalSection();
const check=setInterval(()=>{
 const state=document.documentElement.dataset.miauState;
 if(state==='fallback') { clearInterval(check); status.textContent='FAIL fallback'; }
 if(state==='ready') {
   clearInterval(check);
   const view = document.querySelector('iframe');
   if(!view || document.fonts.size !== 0) {
     status.textContent='FAIL missing isolated view';
     return;
   }
   const finish = () => {
     window.miauCloseLocalSection();
     setTimeout(()=>{
       status.textContent=document.querySelector('iframe')
         ? 'FAIL retained view'
         : 'PASS Android payload bootstrap, locator, and teardown in Chromium';
     },400);
   };
   if (mode==='long' || mode==='short') {
     // Fixture only: the actual opaque iframe stays mounted for Playwright's
     // direct geometry and trusted input probes. No new reader message type.
     status.textContent='READY geometry';
     window.finishGeometryFixture=finish;
   } else finish();
 }
},60);
""".replace("PAYLOAD",json.dumps(payload)).replace("GEOMETRY_LONG",json.dumps(geometry)).replace("GEOMETRY_SHORT",json.dumps(geometry_short))
Path("android_smoke.mjs").write_text(script)
Path("smoke.html").write_text(Path("host.html").read_text() + '<pre id=status style="position:fixed;top:0;left:0;pointer-events:none;visibility:hidden">RUNNING</pre><script src="/android_smoke.mjs" type="module"></script>')
