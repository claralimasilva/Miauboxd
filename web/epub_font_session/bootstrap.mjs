import {isolatedSectionDocument, mountIsolatedSection} from './section_host.mjs';

const localSource = async (name) => {
  const url = new URL(name, import.meta.url);
  if (url.origin !== location.origin) throw Error('Unexpected renderer origin');
  const response = await fetch(url, {
    credentials: 'same-origin', redirect: 'error', referrerPolicy: 'no-referrer',
  });
  if (!response.ok) throw Error('Missing local renderer asset');
  const source = await response.text();
  if (source.length > 64000) throw Error('Unexpected renderer asset size');
  return source;
};
const androidStyle = Array.from({length: 6}, (_, i) => {
  const alias = 'MiauFace' + (i + 1);
  return '[data-face="' + alias + '"]{font-family:' + alias + ',serif}';
}).join('') +
  ':root{color-scheme:var(--miau-scheme,light dark);background:var(--miau-paper,transparent);color:var(--miau-ink,inherit)}'+
  'body{font-size:var(--miau-font-size,18px);line-height:var(--miau-line-height,1.65);font-family:serif;'+
  'margin:0;padding:var(--miau-top-margin,8px) var(--miau-side-margin,18px) 0;box-sizing:border-box}'+
  '.miau-column{max-width:680px;margin:0 auto}'+
  'p{margin:.45em 0}h2{font-size:var(--miau-heading-size,1.25em);font-weight:400}blockquote{margin:1em;font-style:italic}.bold{font-weight:700}';

const webStyle = Array.from({length: 6}, (_, i) => {
  const alias = 'MiauFace' + (i + 1);
  return '[data-face="' + alias + '"]{font-family:' + alias + '}';
}).join('') +
  ':root{color-scheme:light dark}body{font:18px/1.65 serif;margin:8px 18px 32px}'+
  'p{margin:.45em 0}h2{font-size:1.25em}blockquote{margin:1em}.bold{font-weight:700}';

// Android preview must refuse partially loaded faces. Web's existing
// experimental contract is unchanged unless it explicitly opts in.
export function allRequiredFacesReady(snapshot, result) {
  const expected = snapshot.fonts?.map(face => face.alias) ?? [];
  const loaded = result?.faces;
  return expected.length > 0 && new Set(expected).size === expected.length &&
    Array.isArray(loaded) && new Set(loaded).size === expected.length &&
    loaded.length === expected.length && expected.every(alias => loaded.includes(alias));
}

const sourceDocuments = new Map();
globalThis.miauMountIsolatedEpub = (container, snapshot, onReady, onFallback, onScroll, onSingleTap, strictFaces = false, onReflowResult = null) => {
  let cancelled = false;
  let close;
  container.style.cssText = 'width:100%;height:100%;pointer-events:none';
  const wipeUndelivered = () => {
    if (!strictFaces) return;
    for (const face of snapshot.fonts ?? []) {
      // Transferred buffers are already detached; the child owns and wipes them.
      if (face.bytes instanceof ArrayBuffer && face.bytes.byteLength) {
        new Uint8Array(face.bytes).fill(0);
      }
    }
  };
  const fallback = () => {
    wipeUndelivered();
    if (!cancelled) onFallback();
  };
  if (!sourceDocuments.has(strictFaces)) {
    sourceDocuments.set(strictFaces, Promise.all([
      localSource('transient_font_session.mjs'),
      localSource('section_document.mjs'),
    ]).then(([session, section]) => isolatedSectionDocument(
      session.replace(/^export /gm, '') + '\n' + section,
      strictFaces ? androidStyle : webStyle,
    )));
  }
  sourceDocuments.get(strictFaces).then((doc) => {
    if (cancelled) return;
    close = mountIsolatedSection(container, doc, snapshot, {
      ready: (result) => {
        if (cancelled) return;
        // If an agreed KOSync anchor could not be visibly found, retain
        // Flutter's established reveal behavior instead of guessing a line.
        if ((snapshot.target && !result?.revealed) ||
            (strictFaces && !allRequiredFacesReady(snapshot, result))) {
          close?.();
          fallback();
          return;
        }
        container.style.pointerEvents = 'auto';
        onReady();
      },
      fallback,
      reflowResult: (id, applied) => { if (!cancelled && strictFaces) onReflowResult?.(id, applied); },
      userScroll: () => { if (!cancelled) onScroll(); },
      singleTap: (x, y) => { if (!cancelled) onSingleTap?.(x, y); },
    });
  }).catch(fallback);
  const release = () => {
    cancelled = true;
    container.style.pointerEvents = 'none';
    close?.();
    wipeUndelivered();
  };
  release.reflow = (id, expires, appearance) => strictFaces && !cancelled &&
    (close?.reflow(id, expires, appearance) ?? false);
  return release;
};
