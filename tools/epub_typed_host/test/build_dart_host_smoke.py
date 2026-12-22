"""Layer the compiled Dart boundary fixture over the synthetic HTML lab."""
import re
from pathlib import Path

def main():
    host = Path('../epub_font_session_lab/host-smoke.html').read_text()
    a = host.index('  const flags=Uint8Array.from')
    b = host.index('  },{', a)
    old = host[a:b]
    font = re.search(r'atob\((".*?")\)', old).group(1)
    host = host[:a] + f'''  const host=document.querySelector('#host');
  window.syntheticFace=()=>Uint8Array.from(atob({font}),x=>x.charCodeAt(0));
  window.consumeSnapshot=(snapshot)=>{{
  const flags=snapshot.fonts[0].bytes;
  teardown=mountIsolatedSection(host,doc,snapshot,{{''' + host[b+5:]
    original = '  });\n } catch(e)'
    substitute = '''  });
  };
  const dart=document.createElement('script');
  dart.src='test/compiled_browser.js';
  document.head.append(dart);
 } catch(e)'''
    if original not in host:
        raise ValueError('Unexpected fixture version')
    Path('dart-host-smoke.html').write_text(host.replace(original, substitute))

if __name__ == '__main__':
    main()
