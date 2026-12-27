// The search in a browser: node search-browser-test.mjs [port], after a build. It needs Playwright of
// scripts/fetch-tools.sh, so build.mjs does not run it. It starts serve.mjs itself.
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(new URL('../tools/playwright/', import.meta.url));
let playwright;
try {
  playwright = require('playwright');
} catch {
  playwright = require('playwright-core');
}

const port = process.argv[2] ?? '8791';
const site = `http://127.0.0.1:${port}/roc-boink`;
const server = spawn(process.execPath, [fileURLToPath(new URL('serve.mjs', import.meta.url)), port], { stdio: ['ignore', 'pipe', 'inherit'] });
await new Promise((done) => server.stdout.once('data', done));
const browser = await playwright.chromium.launch({ executablePath: process.env.CHROMIUM });

let faults = 0;
let cases = 0;
const equal = (name, got, wanted) => {
  cases++;
  if (JSON.stringify(got) === JSON.stringify(wanted)) return;
  faults++;
  console.error(`search-browser-test: ${name}\n  wanted ${JSON.stringify(wanted)}\n  got    ${JSON.stringify(got)}`);
};

const wide = { viewport: { width: 1280, height: 800 } };
const narrow = { viewport: { width: 390, height: 844 }, hasTouch: true };

// What a reader sees of the search.
const look = (page) =>
  page.evaluate(() => {
    const list = document.getElementById('search-list');
    return {
      url: location.pathname.slice('/roc-boink'.length) + location.hash,
      shown: !list.parentElement.hidden,
      results: list.children.length,
      chosen: document.activeElement.getAttribute('aria-activedescendant') ?? '',
      focus: document.activeElement.id,
      text: list.parentElement.innerText.trim().split('\n')[0],
    };
  });
const settle = (page) => page.waitForTimeout(500);

async function on(options, path, steps, before) {
  const context = await browser.newContext(options);
  await before?.(context);
  const page = await context.newPage();
  page.on('pageerror', (e) => equal('no error of a script', String(e), ''));
  await page.goto(`${site}${path}`);
  await page.waitForFunction(() => window.app?.onPort);
  await steps(page);
  await context.close();
}

try {
  let loads = 0;
  await on(wide, '/docs/boink/model', async (page) => {
    page.on('request', (r) => (loads += r.url().endsWith('search-index.json')));
    await settle(page);
    equal('the index does not come with the page', loads, 0);
    await page.keyboard.press('/');
    await page.keyboard.type('{#each}');
    await settle(page);
    equal('/ and a query', await look(page), { url: '/docs/boink/model', shown: true, results: 20, chosen: 'search-hit-0', focus: 'search-wide', text: 'Boink' });
    await page.keyboard.press('ArrowUp');
    equal('up from the first is the last', (await look(page)).chosen, 'search-hit-19');
    await page.keyboard.press('ArrowDown');
    await page.keyboard.press('ArrowDown');
    await page.keyboard.press('Enter');
    await settle(page);
    equal('Enter opens the chosen result', await look(page), { url: '/docs/boink/each#index-and-other-sources', shown: false, results: 0, chosen: '', focus: '', text: 'Loading the search index…' });
    equal('one load of the index', loads, 1);
    await page.keyboard.press('Control+k');
    await page.keyboard.type('xqzv');
    await settle(page);
    equal('no result says what was searched', (await look(page)).text, 'No result for “xqzv”.');
    await page.keyboard.press('Escape');
    equal('Escape empties and closes', [(await look(page)).shown, await page.inputValue('#search-wide')], [false, '']);
    await page.keyboard.type('fetch');
    await settle(page);
    await page.keyboard.press('Shift+Tab');
    equal('the focus leaves', (await look(page)).shown, false);
    await page.click('#search-wide');
    equal('and comes back', (await look(page)).shown, true);
    await page.click('#search-hit-0');
    await settle(page);
    equal('a click opens a lesson in place', (await look(page)).url, '/tutorial/web/fetch');
  });

  let fail = true;
  await on(
    narrow,
    '/',
    async (page) => {
      await page.tap('#search');
      await page.keyboard.type('http');
      await settle(page);
      equal('no index', (await look(page)).text, 'The search index could not be loaded. Try again');
      fail = false;
      await page.tap('#search-retry');
      await settle(page);
      equal('a retry', await look(page), { url: '', shown: true, results: 20, chosen: 'search-hit-0', focus: 'search', text: 'Boink' });
      await page.tap('#search-hit-0');
      await settle(page);
      equal('a tap opens', (await look(page)).url, '/docs/boink/http');
    },
    (context) => context.route('**/search-index.json', (r) => (fail ? r.abort() : r.continue())),
  );

  // Typed before the app has mounted: the app's message of the query reaches nobody.
  const early = await browser.newContext(wide);
  await early.route('**/*.wasm', async (r) => {
    await new Promise((done) => setTimeout(done, 1500));
    await r.continue();
  });
  const page = await early.newPage();
  await page.goto(`${site}/docs/boink/model`, { waitUntil: 'commit' });
  await page.click('#search-wide');
  await page.keyboard.type('each');
  await page.waitForTimeout(3000);
  equal('typed before the app mounted', (await look(page)).results, 20);
  await early.close();

  for (const options of [wide, narrow]) {
    const context = await browser.newContext({ ...options, javaScriptEnabled: false });
    const page = await context.newPage();
    await page.goto(`${site}/docs/boink/model`);
    equal(`no field without JavaScript, ${options.viewport.width}px`, [await page.locator('#search').isVisible(), await page.locator('#search-wide').isVisible()], [false, false]);
    await context.close();
  }
} finally {
  await browser.close();
  server.kill();
}
console.log(`search-browser-test: ${cases} cases, ${faults} faults`);
process.exit(faults ? 1 : 0);
