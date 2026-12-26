// Actual Chromium layout/input proof of the standalone Android host assets.
// The only document is a synthetic font/text fixture served from loopback.
// Playwright can inspect the opaque iframe via DevTools; no production bridge.
const assert = require('node:assert/strict');
const {chromium} = require('playwright');
const base = 'http://127.0.0.1:8766';
const near = (actual, expected, label, tolerance = 1) =>
  assert.ok(Math.abs(actual - expected) <= tolerance, label + ': ' + actual + ' != ' + expected);

async function geometry(page, frame, {firstGlyphsVisible = true} = {}) {
  const parent = await page.evaluate(() => {
    function box(node) {
      const r = node.getBoundingClientRect();
      return {top:r.top,left:r.left,width:r.width,height:r.height,bottom:r.bottom};
    }
    const host = document.querySelector('#host');
    const iframe = host.querySelector('iframe');
    return {width:innerWidth,height:innerHeight,host:box(host),frame:box(iframe),
      pointerEvents:getComputedStyle(host).pointerEvents,
      frameVisibility:getComputedStyle(iframe).visibility,
      outerScroll:scrollY};
  });
  assert.ok(parent.height > 260);
  for (const [name, rect] of Object.entries({host:parent.host,iframe:parent.frame})) {
    near(rect.top, 0, name+' top');
    near(rect.left, 0, name+' left');
    near(rect.width, parent.width, name+' width');
    near(rect.height, parent.height, name+' height');
    near(rect.bottom, parent.height, name+' lower edge');
  }
  assert.equal(parent.pointerEvents, 'auto');
  assert.equal(parent.frameVisibility, 'visible');
  assert.equal(parent.outerScroll, 0);
  const child = await frame.evaluate(() => {
    function glyph(selector) {
      const el = document.querySelector(selector);
      const r = document.createRange();
      r.setStart(el.firstChild, 0);
      r.setEnd(el.firstChild, 1);
      const box = r.getBoundingClientRect();
      const css = getComputedStyle(el);
      return {top:box.top,bottom:box.bottom,width:box.width,
        family:css.fontFamily,size:parseFloat(css.fontSize)};
    }
    return {width:innerWidth,height:innerHeight,scrollHeight:document.documentElement.scrollHeight,
      scrollY, paper:getComputedStyle(document.documentElement).backgroundColor,
      faces:[...document.fonts].map(f=>[f.family,f.status]),
      first:glyph('p'), heading:glyph('h2')};
  });
  near(child.height, parent.height, 'actual child viewport height');
  near(child.width, parent.width, 'actual child viewport width', 2);
  assert.equal(child.paper, 'rgb(247, 236, 232)');
  assert.deepEqual(child.faces.map(([name,status])=>[name.replace(/['"]/g,''),status]).sort(),
    [['MiauFace1','loaded'],['MiauFace2','loaded'],['MiauFace3','loaded']]);
  assert.match(child.first.family, /MiauFace1/);
  assert.match(child.heading.family, /MiauFace2/);
  near(child.first.size, 48, 'body size');
  near(child.heading.size, 55.5, 'heading size');
  // Synthetic font metrics are deliberately distinct. Verify a real Range
  // glyph advance rather than merely relying on CSS font-family declarations.
  near(child.first.width, 48*.760, 'loaded first body glyph width');
  near(child.heading.width, 55.5*.640, 'loaded title glyph width');
  if (firstGlyphsVisible) {
    for (const glyph of [child.first,child.heading]) {
      assert.ok(glyph.top >= 0 && glyph.bottom <= child.height + 1, 'initial complete glyph visible');
    }
  }
  return {parent,child};
}

(async()=>{
  const browser = await chromium.launch({headless:true});
  try {
    const context = await browser.newContext({
      viewport:{width:360,height:711},deviceScaleFactor:1,
      isMobile:true,hasTouch:true,
    });
    const page = await context.newPage();
    const pageErrors = [], blocked = [];
    page.on('pageerror', e=>pageErrors.push(String(e)));
    await page.route('**/*', route=>{
      const url = route.request().url();
      if (new URL(url).origin !== base) {
        blocked.push(url);
        return route.abort();
      }
      return route.continue();
    });
    const cdp = await context.newCDPSession(page);
    for (const mode of ['short','long']) {
      const url = base + '/smoke.html?geometry=' + mode;
      await page.goto(url);
      await page.waitForFunction(()=>document.querySelector('#status')?.textContent==='READY geometry');
      const frame = page.frames().find(f=>f.parentFrame()===page.mainFrame());
      assert.ok(frame, 'real opaque renderer iframe exists');
      const initial = await geometry(page,frame);
      console.log(mode+' initial viewport:', initial.parent.height, initial.child.height,
        'title glyph width',initial.child.heading.width);
      if (mode==='short') {
        assert.ok(initial.child.scrollHeight <= initial.child.height + 1);
      } else {
        assert.ok(initial.child.scrollHeight > initial.child.height*2);
        await page.evaluate(()=>{
          window.geometryTrustedScrolls=0;
          const child=document.querySelector('#host iframe').contentWindow;
          addEventListener('message',e=>{
            if(e.source===child && e.origin==='null' && e.data?.type==='miau:userScroll')
              window.geometryTrustedScrolls++;
          });
        });
        // Touch starts well below the broken ~150px viewport. DevTools
        // delivers trusted touch input; no synthetic DOM event or pointer
        // workaround in production.
        const x=initial.parent.width*.5, y=initial.parent.height*.80;
        const touch=(type,points)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:points});
        await touch('touchStart',[{x,y}]);
        for (let i=1;i<=8;i++) {
          await touch('touchMove',[{x,y:y-i*initial.parent.height*.055}]);
          await new Promise(resolve=>setTimeout(resolve,16));
        }
        await touch('touchEnd',[]);
        await frame.waitForFunction(()=>scrollY>100);
        await page.waitForFunction(()=>window.geometryTrustedScrolls>0);
        assert.equal(await page.evaluate(()=>scrollY),0);
        assert.equal(page.url(),url);
        console.log('trusted touch reached child at 80% viewport; child scroll',await frame.evaluate(()=>scrollY));
        // Resize the actual mounted iframe, not a reconstructed HTML copy.
        await page.setViewportSize({width:711,height:360});
        await page.waitForFunction(()=>{
          const r=document.querySelector('#host iframe').getBoundingClientRect();
          return Math.abs(r.height-innerHeight)<1 && Math.abs(r.width-innerWidth)<1;
        });
        await frame.evaluate(()=>scrollTo(0,0));
        const rotated=await geometry(page,frame,{firstGlyphsVisible:false});
        console.log('rotated actual child viewport:',rotated.parent.height,rotated.child.height);
      }
      await page.evaluate(()=>window.finishGeometryFixture());
      await page.waitForFunction(()=>document.querySelector('#status')?.textContent?.startsWith('PASS'));
      assert.equal(await page.locator('#host iframe').count(),0);
    }
    // Existing explicit locator readiness and teardown still works.
    await page.goto(base+'/smoke.html');
    await page.waitForFunction(()=>document.querySelector('#status')?.textContent?.startsWith('PASS'));
    assert.equal(await page.locator('#host iframe').count(),0);
    assert.deepEqual(blocked, []);
    assert.deepEqual(pageErrors, []);
    console.log('PASS actual Android preview viewport, loaded title/body, trusted touch, rotation and teardown');
  } finally { await browser.close(); }
})().catch(error=>{console.error(error);process.exitCode=1});
