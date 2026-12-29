// Fixed top document. It owns the only native message port and one sandboxed
// iframe per book. Nothing here is generated from the EPUB.
const MAX_MESSAGE = 6_000_000;
const TO_READER = new Set(['font', 'open', 'chapter', 'look', 'turn', 'go', 'capture', 'close']);
const FROM_READER = new Set(['ready', 'need', 'place', 'tap', 'edge', 'captured', 'failed', 'closed']);

const source = async (name) => {
  const url = new URL(name, location.href);
  if (url.origin !== location.origin) throw Error('Unexpected origin');
  const response = await fetch(url, {redirect: 'error', referrerPolicy: 'no-referrer'});
  if (!response.ok) throw Error('Missing reader asset');
  return response.text();
};
const hash = async (text) => btoa(String.fromCharCode(...new Uint8Array(
  await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)))));

// The child policy allows exactly one script and one stylesheet, by hash. It
// has no network, image, media, frame or font URL source at all.
async function readerDocument() {
  const [session, reader, style] = await Promise.all([
    source('/transient_font_session.mjs'), source('/viewport_reader.mjs'),
    source('/viewport_reader.css'),
  ]);
  const script = session.replace(/^export /gm, '') + '\n' + reader;
  if (/<\/(script|style)/i.test(script + style)) throw Error('Unexpected reader asset');
  const [scriptHash, styleHash] = await Promise.all([hash(script), hash(style)]);
  return '<!doctype html><meta charset=utf-8><meta http-equiv="Content-Security-Policy" '
    + `content="default-src 'none'; script-src 'sha256-${scriptHash}'; style-src 'sha256-${styleHash}'">`
    + `<style>${style}</style><body><script>${script}</script>`;
}

let port = null;
addEventListener('message', async function connect(event) {
  // The native side (or the test page) hands over a port exactly once. The
  // sandboxed child cannot: its origin is opaque and it is not this window.
  if (port || event.data !== 'miau:port' || event.ports.length !== 1 ||
      (event.source !== null && event.source !== window)) return;
  port = event.ports[0];
  removeEventListener('message', connect);
  const reply = (message) => port.postMessage(JSON.stringify(message));
  const waiting = [];
  let child = null;
  const deliver = (message) => {
    // Seen for a frame when the screen turns, before the text is redrawn.
    const paper = message.theme?.paper;
    if (Number.isInteger(paper)) {
      document.documentElement.style.backgroundColor =
        '#' + (paper & 0xffffff).toString(16).padStart(6, '0');
    }
    if (message.type !== 'font') return child.postMessage(message, '*');
    const bytes = Uint8Array.from(atob(message.data), (c) => c.charCodeAt(0)).buffer;
    child.postMessage({type: 'font', face: {
      alias: message.alias, permission: message.permission, weight: 400, bytes,
    }}, '*', [bytes]);
  };
  port.onmessage = ({data}) => {
    try {
      if (typeof data !== 'string' || data.length > MAX_MESSAGE) throw Error('size');
      const message = JSON.parse(data);
      if (!TO_READER.has(message?.type)) throw Error('type');
      if (child) deliver(message); else waiting.push(message);
    } catch (_) {
      reply({type: 'failed', reason: 'message'});
    }
  };
  try {
    const frame = document.createElement('iframe');
    frame.setAttribute('sandbox', 'allow-scripts');
    frame.title = 'Texto do livro';
    frame.srcdoc = await readerDocument();
    addEventListener('message', ({source: from, origin, data}) => {
      if (from !== frame.contentWindow || origin !== 'null') return;
      if (data?.type === 'booted' && !child) {
        child = frame.contentWindow;
        for (const message of waiting.splice(0)) deliver(message);
      } else if (child && FROM_READER.has(data?.type)) {
        reply(data);
        if (data.type === 'closed') frame.remove();
      }
    });
    document.body.append(frame);
  } catch (_) {
    reply({type: 'failed', reason: 'boot'});
  }
});
