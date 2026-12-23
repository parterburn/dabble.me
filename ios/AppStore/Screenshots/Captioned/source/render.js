// Renders the captioned App Store frames from the plain screenshots:
//   node render.js [set ...]   (reads ../../<set>, writes ../<set>; all sets when none named)
// Needs Playwright's Chromium and network access for the Instrument web fonts.
const { chromium } = require('playwright');
const { readFileSync, mkdirSync } = require('fs');
const { pathToFileURL } = require('url');
const path = require('path');
const here = __dirname;
const captions = JSON.parse(readFileSync(path.join(here, 'captions.json'), 'utf8'));
const all = [['iPhone 6.3in', 1206, 2622, 'iphone'], ['iPad 13in', 2064, 2752, 'ipad'],
  ['iPhone Duo', 2853, 2007, 'duo'], ['iPhone Duo closed', 1398, 2034, 'duo-closed']];
// The iPad's Today shot has a past entry open beside it, so it takes the On This Day caption, and
// there is no separate 04.
const onIpad = { '01-today': captions.find(([n]) => n === '04-on-this-day')[1] };
const sets = process.argv.length > 2 ? all.filter(([d]) => process.argv.includes(d)) : all;
(async () => {
const browser = await chromium.launch();
for (const [dir, w, h, kind] of sets) {
  const out = path.join(here, '..', dir); mkdirSync(out, { recursive: true });
  const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 1 });
  page.on('pageerror', e => { throw e; });
  for (const [name, caption] of captions) {
    if (kind === 'ipad' && name === '04-on-this-day') continue;
    const t = (kind === 'ipad' && onIpad[name]) || caption;
    const s = pathToFileURL(path.join(here, '..', '..', dir, name + '.png')).href;
    const url = pathToFileURL(path.join(here, 'frame.html')).href + '?' + new URLSearchParams({ t, s, w, h, kind });
    await page.goto(url); await page.evaluate(() => document.fonts.ready);
    await page.waitForFunction(() => document.getElementById('s').complete);
    await page.screenshot({ path: path.join(out, name + '.png') });
  }
  await page.close();
}
await browser.close();
})();
