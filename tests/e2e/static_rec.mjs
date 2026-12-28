// The exported page of recursive snippets inside `{#each}` (tests/static_rec), in headless
// Chromium: node static_rec.mjs <its dist>. Run by scripts/static-web.sh. The page is hydrated
// with no repair, and a node below the top then reads and writes the item around the render.
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const dist = path.resolve(process.argv[2]);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.svg': 'image/svg+xml', '.ico': 'image/x-icon' };
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const name = p === '/' ? 'index.html' : p;
  let body;
  try {
    body = readFileSync(path.join(dist, name));
  } catch {
    res.writeHead(404).end();
    return;
  }
  res.writeHead(200, { 'content-type': mime[path.extname(name)] ?? 'text/plain' }).end(body);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
// The elements that go from the page while the app starts, and a node of the file two levels down.
await page.addInitScript(() => {
  window.gone = [];
  new MutationObserver((all) => window.app?.hydration || all.forEach((m) => m.removedNodes.forEach((n) => n.nodeType === 1 && gone.push(n.outerHTML)))).observe(document, { childList: true, subtree: true });
  document.addEventListener('DOMContentLoaded', () => (window.parsed = document.querySelector('#one > li:nth-child(2) > ul > li > ul > li > ul > li > button.add')));
});

// Waits for the text of `selector`, then checks it.
async function is(selector, want) {
  let got;
  for (let i = 0; i < 160; i++) {
    got = await page.locator(selector).allTextContents();
    if (got.length === 1 && got[0] === want) break;
    await new Promise((r) => setTimeout(r, 25));
  }
  check(got.length === 1 && got[0] === want, `${selector} is "${want}"${got[0] === want ? '' : ` (${JSON.stringify(got)})`}`);
}

try {
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  await page.waitForFunction(() => !!window.app?.hydration, null, { timeout: 10000 });
  const h = await page.evaluate(() => ({ ...app.hydration, gone }));
  check(h.hydrated && !h.error && h.gone.length === 0, `the page is adopted, with no repair (${JSON.stringify(h)})`);

  // The groups "p" and "q" of #one, each with the nodes r, a, b.
  const p = '#one > li:nth-child(1) > ul';
  const q = '#one > li:nth-child(2) > ul';
  const a = `${q} > li > ul > li`;
  const b = `${a} > ul > li`;
  check(await page.evaluate(() => !!window.parsed && window.parsed === document.querySelector('#one > li:nth-child(2) > ul > li > ul > li > ul > li > button.add')), 'the node of the file two levels down stays');
  await is(`${b} > button.add`, 'b:q:0');
  await page.click(`${b} > button.add`);
  await is(`${b} > button.add`, 'b:q:1');
  await is(`${q} > li > button.add`, 'r:q:1');
  await is(`${p} > li > ul > li > ul > li > button.add`, 'b:p:0');
  await page.fill(`${b} > input`, 'hi');
  await is(`${q} > li > span > i`, 'hi');
  await is(`${p} > li > span > i`, '');
  await page.click(`${b} > span > button`);
  await is(`${q} > li > span > i`, 'hi+');
  await page.click(`${a} > b`);
  await is(`${q} > li > b`, 'r-q1-1-q');
  await is(`${p} > li > ul > li > b`, 'a-p1-0-p');

  // Two eaches around the render and an index: the group "t", the second of "x".
  const t = '#two > li:nth-child(1) > ul > li:nth-child(2) > ul > li';
  await page.click(`${t} > ul > li > button.pair`);
  await is(`${t} > button.pair`, 'r:x:t:1:10');
  await is('#two > li:nth-child(1) > ul > li:nth-child(1) > ul > li > button.pair', 'r:x:s:0:0');

  // The node of the render is the item of the each.
  await page.click('#three > li:nth-child(2) > ul > li > ul > li > button.leaf');
  await is('#three > li:nth-child(2) > ul > li > ul > li > button.leaf', 'a!');
  await is('#three > li:nth-child(1) > ul > li > ul > li > button.leaf', 'a');

  // A component in an each, with a recursive snippet in an each of its own: the second use, "w".
  await page.click('button.box:text-is("w/b/e/1/0")');
  await is('button.box:text-is("w/r/e/1/1")', 'w/r/e/1/1');
  await is('button.box:text-is("w/r/d/0/0")', 'w/r/d/0/0');
  // From the top node and the one below it too.
  await page.click('button.box:text-is("w/r/e/1/1")');
  await is('button.box:text-is("w/b/e/1/2")', 'w/b/e/1/2');
  await page.click('button.box:text-is("w/a/e/1/2")');
  await is('button.box:text-is("w/r/e/1/3")', 'w/r/e/1/3');
  await is('button.box:text-is("w/b/e/1/3")', 'w/b/e/1/3');

  check((await page.evaluate(() => (window.app?.law ? app.law.fails : 0))) === 0, 'the render law holds');
} catch (e) {
  check(false, `ran to its end (${e.message.split('\n')[0]})`);
}
check(errors.length === 0, `no console error (${errors.join('; ')})`);

await browser.close();
server.close();
console.log(fails ? `${fails} failed` : 'static_rec: all passed');
process.exit(fails ? 1 : 0);
