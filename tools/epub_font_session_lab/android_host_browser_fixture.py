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
payload = base64.b64encode(json.dumps(payload).encode()).decode()
script = """
const status = document.querySelector('#status');
const payload=PAYLOAD;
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
   window.miauCloseLocalSection();
   setTimeout(()=>{
     status.textContent=document.querySelector('iframe')
       ? 'FAIL retained view'
       : 'PASS Android payload bootstrap, locator, and teardown in Chromium';
   },400);
 }
},60);
""".replace("PAYLOAD",json.dumps(payload))
Path("android_smoke.mjs").write_text(script)
Path("smoke.html").write_text(Path("host.html").read_text() + '<pre id=status>RUNNING</pre><script src="/android_smoke.mjs" type="module"></script>')
