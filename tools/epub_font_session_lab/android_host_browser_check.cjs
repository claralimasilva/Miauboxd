const assert = require('node:assert/strict');
const {chromium} = require('playwright');

async function main() {
  const url = process.argv[2];
  assert.ok(url, 'Pass the fixture URL');
  const browser = await chromium.launch({executablePath: process.env.MIAU_CHROMIUM});
  try {
    const page = await browser.newPage({viewport: {width: 360, height: 420}});
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    for (const suffix of ['', '?disabled']) {
      await page.goto(url + suffix);
      await page.waitForFunction(() => /^(PASS|FAIL)/.test(document.querySelector('#status').textContent));
      const status = await page.locator('#status').textContent();
      assert.match(status, /^PASS/);
      console.log(status + (suffix ? ' (disabled)' : ' (opt-in)'));
    }
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
