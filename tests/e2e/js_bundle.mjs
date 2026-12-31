// The app tests/js_bundle/app, whose component files import packages, in headless Chromium:
// node js_bundle.mjs <a site directory, or the file of Web.single> [<base>]. Run by scripts/js-bundle.sh.
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [at, base = ''] = process.argv.slice(2);
const single = statSync(at).isFile();
const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.svg': 'image/svg+xml' };
const asked = [];
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  asked.push(p);
  try {
    if (!p.startsWith(`${base}/`)) throw new Error('outside the base');
    const file = single ? at : path.join(at, p === `${base}/` ? 'index.html' : p.slice(base.length));
    const data = readFileSync(file);
    // A slow stylesheet shows whether the component waits for it.
    setTimeout(() => res.writeHead(200, { 'content-type': mime[path.extname(file)] ?? 'text/plain' }).end(data), p.endsWith('.css') ? 300 : 0);
  } catch {
    res.writeHead(404).end();
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(`page: ${e.message}`));
page.on('console', (m) => m.type() !== 'info' && errors.push(m.text()));

let fails = 0;
async function is(what, probe, want) {
  let got;
  for (let i = 0; i < 160; i++) {
    got = await probe().catch((e) => e.message);
    if (JSON.stringify(got) === JSON.stringify(want)) return console.log(`PASS js_bundle: ${what}`);
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL js_bundle: ${what}\n  got  ${JSON.stringify(got)}\n  want ${JSON.stringify(want)}`);
}
const shown = (id) => page.evaluate((x) => document.getElementById(x)?.innerText.trim(), id);
const numbers = async () => [await shown('lines'), await shown('twin')].map((t) => t.replace(/ of \d$/, ''));

await page.goto(`http://127.0.0.1:${server.address().port}${base}/`);
await is('the package draws, from .js and from .ts', numbers, ['lines 1', 'lines 1']);
await is('the two components share the module', async () => [await shown('lines'), await shown('twin')].map((t) => t.slice(-1)).sort(), ['1', '2']);
await is('a file beside runs too', () => shown('plain'), 'plain 1');
await is('a file of its name in a directory runs beside it', () => shown('lib-plain'), 'from lib 1');
await is('a file of a directory', () => page.locator('[title="from lib"]').count(), 1);
await is('the stylesheet has its effect before the start', () => page.locator('.acme-lines').getAttribute('data-width'), '123px');
await page.click('#add');
await is('an update', numbers, ['lines 2', 'lines 2']);
if (!single) await is('a component that is not in the page is not loaded', async () => asked.filter((p) => p.includes('/Late.')), []);
await page.click('#show');
await is('it loads with its CommonJS package', () => shown('late'), 'bare 2');
await is('and with its stylesheet', () => page.locator('#late').evaluate((e) => getComputedStyle(e).color), 'rgb(1, 2, 3)');
await is('no request fails', async () => (single ? asked.slice(1) : asked.filter((p) => !p.startsWith(`${base}/`))), []);
await is('the picture of the stylesheet is there', async () => (single ? true : asked.some((p) => /\/_boink\/dot\.\w+\.svg$/.test(p))), true);
if (single) await is('the licences are text of the page', () => page.evaluate(() => [document.getElementById('npm-licenses').textContent.includes('@acme/lines 1.2.3'), !!document.getElementById('broken')]), [true, false]);
await is('the console says nothing', async () => errors, []);
await browser.close();
server.close();
process.exit(fails ? 1 : 0);
