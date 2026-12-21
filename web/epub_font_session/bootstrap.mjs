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
const style = Array.from({length: 6}, (_, i) => {
  const alias = 'MiauFace' + (i + 1);
  return '[data-face="' + alias + '"]{font-family:' + alias + '}';
}).join('') +
  ':root{color-scheme:light dark}body{font:18px/1.65 serif;margin:8px 18px 32px}'+
  'p{margin:.45em 0}h2{font-size:1.25em}blockquote{margin:1em}.bold{font-weight:700}';

let sourceDocument;
globalThis.miauMountIsolatedEpub = (container, snapshot, onReady, onFallback, onScroll, onSingleTap) => {
  let cancelled = false;
  let close;
  container.style.cssText = 'width:100%;height:100%;pointer-events:none';
  const fallback = () => {
    if (!cancelled) onFallback();
  };
  sourceDocument ??= Promise.all([
    localSource('transient_font_session.mjs'),
    localSource('section_document.mjs'),
  ]).then(([session, section]) => isolatedSectionDocument(
    session.replace(/^export /gm, '') + '\n' + section, style,
  ));
  sourceDocument.then((doc) => {
    if (cancelled) return;
    close = mountIsolatedSection(container, doc, snapshot, {
      ready: (result) => {
        if (cancelled) return;
        // If an agreed KOSync anchor could not be visibly found, retain
        // Flutter's established reveal behavior instead of guessing a line.
        if (snapshot.target && !result?.revealed) {
          close?.();
          fallback();
          return;
        }
        container.style.pointerEvents = 'auto';
        onReady();
      },
      fallback,
      userScroll: () => { if (!cancelled) onScroll(); },
      singleTap: (x, y) => { if (!cancelled) onSingleTap?.(x, y); },
    });
  }).catch(fallback);
  return () => {
    cancelled = true;
    container.style.pointerEvents = 'none';
    close?.();
  };
};
