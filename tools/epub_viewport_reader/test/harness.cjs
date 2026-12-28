// Stands in for the native side: serves only the allowed assets, owns the
// message port and answers chapter requests with the messages Dart exported.
const fs = require('fs');
const path = require('path');
const {chromium} = require('playwright-core');

const HOST = 'https://miau-viewport.invalid';
const web = path.join(__dirname, '../../../assets/epub_viewport');
const files = {
  '/host.html': [path.join(web, 'host.html'), 'text/html'],
  '/viewport_host.mjs': [path.join(web, 'viewport_host.mjs'), 'text/javascript'],
  '/viewport_reader.mjs': [path.join(web, 'viewport_reader.mjs'), 'text/javascript'],
  '/viewport_reader.css': [path.join(web, 'viewport_reader.css'), 'text/css'],
  '/transient_font_session.mjs': [
    path.join(__dirname, '../../../web/epub_font_session/transient_font_session.mjs'), 'text/javascript'],
};

exports.launch = () => chromium.launch({
  executablePath: process.env.CHROMIUM || undefined, args: ['--hide-scrollbars'],
});

exports.open = async (browser, book, {at, look, delay = 0, size = {width: 411, height: 869}} = {}) => {
  const context = await browser.newContext({
    viewport: size, deviceScaleFactor: 2.625, hasTouch: true, isMobile: true,
  });
  const page = await context.newPage();
  const requests = [], problems = [];
  page.on('pageerror', (error) => problems.push(String(error)));
  page.on('console', (m) => { if (m.type() === 'error') problems.push(m.text()); });
  await context.route('**/*', (route) => {
    const url = new URL(route.request().url());
    requests.push(url.href);
    const file = url.origin === HOST && files[url.pathname];
    if (!file) return route.fulfill({status: 403, body: ''});
    return route.fulfill({contentType: file[1], body: fs.readFileSync(file[0])});
  });
  await page.goto(HOST + '/host.html');
  const open = JSON.parse(book.open);
  if (at) open.at = at;
  if (look) Object.assign(open, JSON.parse(look), {type: 'open'});
  await page.evaluate(({fonts, open, chapters, delay}) => {
    const {port1, port2} = new MessageChannel();
    window.log = [];
    window.delay = delay;
    window.tell = (message) => port1.postMessage(
      typeof message === 'string' ? message : JSON.stringify(message));
    port1.onmessage = ({data}) => {
      const message = JSON.parse(data);
      log.push(message);
      if (message.type === 'need') setTimeout(() => tell(chapters[message.chapter]), window.delay);
    };
    postMessage('miau:port', '*', [port2]);
    fonts.forEach(tell);
    tell(JSON.stringify(open));
  }, {fonts: book.fonts, open, chapters: book.chapters, delay});
  await page.waitForFunction(() => log.some((m) => m.type === 'ready' || m.type === 'failed'), null, {timeout: 8000})
    .catch(async () => { throw Error('sem ready: ' + JSON.stringify({problems, requests, log: await page.evaluate(() => log)})); });
  const frame = page.frames()[1];
  const tell = (message) => page.evaluate((m) => tell(m), message);
  // Wait until the window of neighbours is complete and nothing is moving.
  const idle = async () => {
    await page.evaluate(() => new Promise((r) => setTimeout(r, 30)));
    await frame.waitForFunction(() => !moving && !touching && !owed && !jump &&
      loaded[0].index === span()[0] && loaded.at(-1).index === span()[1]);
  };
  await idle();
  return {context, page, frame, tell, idle, requests, problems,
    log: () => page.evaluate(() => log),
    // Same turn a tap makes, without the animation, awaited to rest.
    turn: async (delta, animate = false) => { await tell({type: 'turn', delta, animate}); await idle(); }};
};
exports.load = (name) => JSON.parse(fs.readFileSync(name));
