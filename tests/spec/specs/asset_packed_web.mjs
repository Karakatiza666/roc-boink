// packs.js (the `Packed` slices of core Asset) in Chromium, under the policy of a built site: many
// slices at once, cancels, damaged slices, the file for heights, the end of the workers without work, and `warm`. What an app sees
// is in asset_files.scm.
//   node asset_packed_web.mjs <www dir> <app.wasm> <work dir>
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const dir = path.resolve(process.argv[2]);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

const words = readFileSync(new URL('../asset/assets/words.pack', import.meta.url));
const policy = "default-src 'none'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; connect-src 'self'; worker-src 'self'";
// `/none/` has the script without its wasm.
const asked = [];
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  if (p === '/') return void res.writeHead(200, { 'content-type': 'text/html', 'content-security-policy': policy }).end('<title>packs</title>');
  const name = p.replace(/^\/(none\/)?/, '');
  if (!/^(assets|packs)\.(js|(decode|heights)\.wasm)$/.test(name) || p === '/none/packs.decode.wasm') return void res.writeHead(404).end('no');
  asked.push(name);
  res.writeHead(200, { 'content-type': name.endsWith('js') ? 'text/javascript' : 'application/wasm' }).end(readFileSync(path.join(dir, name)));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
const lines = [];
page.on('console', (m) => lines.push(m.text()));
await page.goto(`http://127.0.0.1:${server.address().port}/`);

const got = await page.evaluate(async (words) => {
  const good = new Uint8Array(words);
  const size = 74;
  const text = 'the bytes of a slice, the bytes of a slice, and the bytes of another slice';
  const { unpack } = await import('/packs.js');
  const read = (bytes, n = size, signal) => unpack(bytes, n, signal).then((b) => new TextDecoder().decode(b), (e) => e.join());
  const all = await Promise.all(Array.from({ length: 200 }, () => read(good)));

  // Each damage gives an error or `size` bytes, and good slices beside them stay right.
  const changed = Array.from({ length: 600 }, (_, i) => {
    const bytes = good.slice(0, i % 5 ? good.length : 1 + (i % good.length));
    bytes[(i * 7) % bytes.length] ^= 1 << (i % 8);
    return i % 3 ? read(bytes, size) : read(good);
  });
  const damaged = await Promise.all(changed);
  const wrong = damaged.filter((t, i) => (i % 3 ? !/^[93],/.test(t) && new TextEncoder().encode(t).length < size : t !== text)).length;

  const stop = new AbortController();
  const stopped = Array.from({ length: 50 }, () => read(good, size, stop.signal));
  const after = read(good);
  stop.abort();

  const { assets } = await import('/assets.js');
  const h = assets(new Map(), '', document.body, null, new AbortController().signal, (name) => import(`/${name}.js`), {});
  const file = (await h(143, 1, '', good))[3];
  const slice = async (t) => { const [status, why, body] = await h(144, file, t); return `${status} ${body ? new TextDecoder().decode(body) : why}`; };
  const none = await import('/none/packs.js');
  const missing = () => none.unpack(good, size).then(() => 'read', (e) => e.join());
  return {
    all: all.every((t) => t === text), wrong, errors: damaged.filter((t) => /^[93],/.test(t)).length,
    stopped: (await Promise.all(stopped)).every((t) => t === '2'), after: (await after) === text,
    slice: await slice(`0 ${good.length} ${size} packed`) === `200 ${text}`, short: await slice(`0 1 ${size} packed`),
    huge: (await read(good, 2 ** 32 + size)), most: await read(good, 2 ** 31 - 1),
    missing: [await missing(), await missing()],
  };
}, [...words]);
check(got.all, '200 slices at once');
check(got.wrong === 0 && got.errors > 0, `damaged slices give an error or a slice of the size, and the others stay right (${got.wrong} wrong, ${got.errors} errors)`);
check(got.stopped && got.after, 'canceled slices answer 2, and the next one is read');
check(got.slice, 'a packed slice through assets.js');
check(got.short.startsWith('9 packed'), `a slice without its head (${got.short})`);
check(got.huge === '8', `a size over 32 bits (${got.huge})`);
check(/^[89]/.test(got.most), `the largest size (${got.most})`);
check(got.missing.every((t) => t === '0,packs.decode.wasm: status 404'), `a site without the wasm (${got.missing.join('; ')})`);
check(!asked.includes('packs.heights.wasm'), 'no file for heights without such a slice');
const heights = await page.evaluate(async () => (await import('/packs.js')).unpack(new Uint8Array([7, 1, 0, 0]), 23940).then(() => 'read', (e) => e.join()));
check(heights.startsWith('9,packed') && asked.includes('packs.heights.wasm'), `a slice of heights has the file with its decoder (${heights})`);
const started = page.workers().filter((w) => !w.url().includes('/none/')).length;
check(started > 0 && started <= 4, `at most 4 workers (${started})`);
await new Promise((r) => setTimeout(r, 6500));
check(page.workers().length === 0, `the workers end without work (${page.workers().length} left)`);
// `warm` starts them before the first slice.
const idle = () => page.waitForTimeout(300).then(() => page.workers().length);
await page.evaluate(() => import('/packs.js').then((m) => (m.warm(), m.warm())));
const warm = await idle();
const word = await page.evaluate((words) => import('/packs.js').then((m) => m.unpack(new Uint8Array(words), 74)).then((b) => b.length), [...words]);
check(warm > 0 && warm <= 4 && word === 74 && (await idle()) === warm, `the slices use the workers of \`warm\` (${warm}, then ${page.workers().length})`);
await page.waitForTimeout(6500);
check(page.workers().length === 0, `they end too (${page.workers().length} left)`);
const newer = await page.evaluate(async () => {
  const { unpack } = await import('/packs.js');
  const read = () => unpack(new Uint8Array([99, 0, 0, 0]), 74).then(() => 'read', (e) => e.join());
  return [await read(), await read()].join('; ');
});
check(newer === Array(2).fill('3,packed: this app is older than the pack').join('; '), `a slice of a newer kind (${newer})`);
const cure = lines.filter((t) => t.startsWith('boink: '));
check(cure.length === 1 && cure[0].includes('packs.decode.wasm is older'), `one line with the cure in the console (${cure.join('; ')})`);
check(errors.length === 0, `no error of the page (${errors.join('; ')})`);

// A module of a single web file has the URL of the page.
const single = await browser.newPage();
await single.setContent(`<script type="module">${readFileSync(path.join(dir, 'packs.js'), 'utf8').replace('export function', 'function')}
unpack(new Uint8Array(2), 1).catch((e) => (window.answer = e.join()));</script>`);
await single.waitForFunction(() => window.answer);
const answer = await single.evaluate(() => window.answer);
check(answer === '3,packed: not in a single web file', `a single web file (${answer})`);

await browser.close();
server.close();
server.closeAllConnections();
console.log(fails ? `packs: ${fails} checks failed` : 'packs: all checks passed');
process.exit(fails ? 1 : 0);
