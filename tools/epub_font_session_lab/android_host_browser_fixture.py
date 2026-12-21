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

payload = {"parts":[{"tag":"p","text":"AAAA","alias":"MiauFace1","weight":400} for _ in range(30)],"fonts":[{"alias":"MiauFace1","bytes":base64.b64encode(mem.getvalue()).decode(),"permission":4,"weight":400}],"target":{"block":23,"utf16":1}}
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
