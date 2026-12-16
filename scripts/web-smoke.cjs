const { chromium } = require('playwright');
const assert = require('node:assert/strict');
(async () => {
  const browser = await chromium.launch({headless:true});
  try {
    const page = await browser.newPage({viewport:{width:1440,height:900}});
    const url = 'http://127.0.0.1:8765/Miauboxd/';
    for (const width of [1440,360,1024]) {
      await page.setViewportSize({width,height:900});
      await page.goto(url,{waitUntil:'domcontentloaded'});
      await page.waitForFunction(()=>window.miauboxdDatabaseReady===true,{},{timeout:60000});
      await page.waitForFunction(()=>!document.getElementById('loading'),{},{timeout:60000});
      assert.equal(await page.title(),'Miauboxd');
    }
    console.log('Browser database startup, reload and first frame passed at three viewport sizes.');
  } finally {
    await browser.close();
  }
})().catch(error=>{console.error(error);process.exitCode=1});
