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
session=Path('transient_font_session.mjs').read_text().replace('export ', '')
child=session+'\n'+Path('section_document.mjs').read_text()
host=Path('section_host.mjs').read_text().replace('export ', '')
style='[data-face=MiauFace1]{font-family:MiauFace1} p{font-size:24px} .bold{font-weight:700}'
script=host+"""
(async()=>{
 const status=document.querySelector('#result');
 let teardown;
 try {
  const doc=await isolatedSectionDocument(CHILD,STYLE);
  const flags=Uint8Array.from(atob(FONT),x=>x.charCodeAt(0)).buffer;
  const host=document.querySelector('#host');
  teardown=mountIsolatedSection(host,doc,{
   fonts:[{alias:'MiauFace1',weight:400,permission:4,bytes:flags}],
   parts:Array.from({length:16},()=>({tag:'p',text:'AAAA',alias:'MiauFace1'})),
   target:{block:12,utf16:1},
  },{
   ready(detail){
     if(!detail.revealed || detail.faces[0]!=='MiauFace1' ||
         flags.byteLength!==0 || document.fonts.size!==0) {
       status.textContent='FAIL '+JSON.stringify(detail);teardown();return;
     }
     teardown();
     setTimeout(()=>{
       status.textContent=host.querySelector('iframe') ? 'FAIL not detached' : 'PASS isolated host, licensed face, exact DOM range and teardown';
     },400);
   },
   fallback(){status.textContent='FAIL fallback';},
  });
 } catch(e) {status.textContent='FAIL '+e;}
})();
"""
script=script.replace('CHILD',json.dumps(child)).replace('STYLE',json.dumps(style)).replace('FONT',json.dumps(base64.b64encode(mem.getvalue()).decode()))
# A literal closing script inside the parent source terminates the element;
# protect it without altering JavaScript string values.
script=script.replace('</script>',r'<\/script>')
Path('host-smoke.html').write_text('<!doctype html><meta charset=utf-8><body><pre id=result>RUNNING</pre><div id=host></div><script>'+script+'</script>')
