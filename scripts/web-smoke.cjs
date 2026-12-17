const { chromium } = require('playwright');
const assert = require('node:assert/strict');
(async () => {
  const browser = await chromium.launch({headless:true});
  try {
    const page = await browser.newPage({viewport:{width:1440,height:900}});
    page.on('pageerror', error => console.error('Browser error:', error.message));
    page.on('console', msg => {
      if (msg.type() === 'error' || msg.type() === 'warning') console.log('Browser:', msg.text());
    });
    page.on('requestfailed', req => console.log('Request failed:', new URL(req.url()).pathname, req.failure()?.errorText));
    const url = 'http://127.0.0.1:8765/';
    async function ready(label) {
      console.log('Validating:', label);
      await page.waitForFunction(()=>window.miauboxdDatabaseReady===true,{},{timeout:60000});
      await page.waitForFunction(()=>!document.getElementById('loading'),{},{timeout:60000});
      assert.equal(await page.title(),'Miauboxd');
      console.log('Passed:', label);
    }
    await page.goto(url,{waitUntil:'domcontentloaded'});
    await ready('initial database startup');
    await page.waitForFunction(()=>!!navigator.serviceWorker.controller,{},{timeout:120000});
    for (const width of [360,1024,1440]) {
      await page.setViewportSize({width,height:900});
      await page.reload({waitUntil:'domcontentloaded'});
      await ready('online reload at '+width+'px');
    }
    await page.context().setOffline(true);
    await page.reload({waitUntil:'domcontentloaded'});
    await ready('offline reload');
    console.log('Database startup, reload, three viewport sizes and offline shell passed.');
  } finally {
    await browser.close();
  }
})().catch(error=>{console.error(error);process.exitCode=1});
