// An app of tests/npm_files, whose files of npm packages are in its site, in headless Chromium:
// node npm_files.mjs <a site directory, or the file of Web.single> [<base>]. Run by scripts/npm-files.sh.
// The base is that of the routed app. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [at, base = ''] = process.argv.slice(2);
const single = statSync(at).isFile();
const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.svg': 'image/svg+xml', '.ttf': 'font/ttf' };
const asked = [];
const missed = [];
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  asked.push(p);
  try {
    if (!p.startsWith(`${base}/`)) throw new Error('outside the base');
    const rel = p.slice(base.length);
    const file = single ? at : path.join(at, rel === '/' ? 'index.html' : path.extname(rel) ? rel : `${rel}.html`);
    res.writeHead(200, { 'content-type': mime[path.extname(file)] ?? 'text/plain' }).end(readFileSync(file));
  } catch {
    missed.push(p);
    if (!res.headersSent) res.writeHead(404);
    res.end();
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(`page: ${e.message}`));
// Chromium loads no data: URL in <use>, and says so for the sprite of Web.single.
page.on('console', (m) => m.type() !== 'info' && !(single && m.text().startsWith('Unsafe attempt to load URL data:')) && errors.push(m.text()));

let fails = 0;
async function is(what, probe, want) {
  let got;
  for (let i = 0; i < 160; i++) {
    got = await probe().catch((e) => e.message);
    if (JSON.stringify(got) === JSON.stringify(want)) return console.log(`PASS npm_files: ${what}`);
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL npm_files: ${what}\n  got  ${JSON.stringify(got)}\n  want ${JSON.stringify(want)}`);
}
// Each picture of the packages has its own width.
const width = (selector) => () => page.locator(selector).evaluate((e) => e.naturalWidth);
const style = (selector, name) => () => page.locator(selector).evaluate((e, n) => getComputedStyle(e)[n], name);
/** The width of the picture that the style `name` of an element names. */
const drawn = (selector, name) => () =>
  page.locator(selector).evaluate(async (e, n) => {
    const image = new Image();
    image.src = getComputedStyle(e)[n].match(/url\("(.*)"\)/)[1];
    await image.decode();
    return image.naturalWidth;
  }, name);
const url = `http://127.0.0.1:${server.address().port}${base}`;

if (base) {
  await page.goto(`${url}/guide`);
  await is('a page below the root', width('#sun'), 11);
  await is('a picture in Markdown', width('article img'), 12);
  await page.goto(`${url}/`);
  await is('the root page', width('#sun'), 11);
} else {
  await page.goto(`${url}/`);
  await is('src', width('#sun'), 11);
  await is('a string in a hole', width('#turn'), 11);
  await page.click('button');
  await is('the other string of the hole', width('#turn'), 12);
  await is('srcset', width('#set'), 12);
  await is('a file of .boink/node_modules', width('#hidden'), 14);
  await is('a prop of a component', width('#card'), 12);
  await is('poster', () => page.locator('#film').evaluate(async (e) => { const i = new Image(); i.src = e.poster; await i.decode(); return i.naturalWidth; }), 12);
  if (!single) await is('a fragment of a sprite', () => page.locator('#sprite use').evaluate((e) => e.getBBox().width), 8);
  await is('the stylesheet of a package, and the one that it imports', style('#type', 'color'), 'rgb(1, 2, 3)');
  await is('its font', () => page.evaluate(async () => (await document.fonts.load('16px "Acme Type"')).map((f) => f.status)), ['loaded']);
  await is('its picture', drawn('#type', 'backgroundImage'), 13);
  await is('a stylesheet of www/', drawn('#own', 'backgroundImage'), 12);
  await is('one in a directory of www/', drawn('#own', 'listStyleImage'), 14);
}
await is('the icon of the page', () => page.evaluate(async () => { const i = new Image(); i.src = document.querySelector('link[rel=icon]').href; await i.decode(); return i.naturalWidth; }), 11);
if (single) {
  await is('one request', async () => asked, ['/']);
  await is('the licences are text of the page', () => page.evaluate(() => [document.getElementById('npm-licenses').textContent.includes('@acme/icons 1.2.0'), !!document.getElementById('broken')]), [true, false]);
}
await is('no request fails', async () => missed, []);
await is('the console says nothing', async () => errors, []);
await browser.close();
server.close();
process.exit(fails ? 1 : 0);
