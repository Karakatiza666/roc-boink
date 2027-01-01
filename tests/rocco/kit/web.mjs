// The games Dots.roc and Cove.roc on `Kit` in headless Chromium with WebGPU (SwiftShader), on
// check builds of the web host. Run by tests/rocco/web.sh:
//   node web.mjs <app.wasm> <cove_app.wasm> <packs.txt> [dev]
// packs.txt is the output of `roc test` of bake/main.roc.
// Checks of Dots: the load task ends and the game draws, the keys fire, a hit counts, a saved game
// comes back, each frame allocates at most 8 times and the command list keeps its place, and a
// missing pack index gives `Failed` with its path. The load holds nothing that `start` captures.
// Checks of Cove: a missing pack file gives `Failed` with its path, a restart loads it, the model
// of the pack has the colour of its texture, a pack loads while the game runs, and a missing file
// of such a pack is in `fault`.
// With `dev` (--opt=dev builds) the allocations are only logged. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../../..');
const [dots, cove, packs] = process.argv.slice(2, 5).map((p) => path.resolve(p));
const DEV = process.argv[5] === 'dev';
// The files of the packs by their path, and the start of a path that the server does not find.
const files = new Map([...readFileSync(packs, 'utf8').matchAll(/PACK (\S+) ([0-9a-f]*)/g)].map(([, name, hex]) => [`/assets/${name}`, Buffer.from(hex, 'hex')]));
let missing = '/assets/';
const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(root, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
const dir = path.join(root, 'platforms/web/www');
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const server = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  if (u.pathname.startsWith('/assets/')) {
    const body = u.pathname.startsWith(missing) ? null : files.get(u.pathname);
    res.writeHead(body ? 200 : 404, { 'cache-control': 'no-store' }).end(body ?? 'no');
    return;
  }
  const file = u.pathname === '/' ? path.join(dir, 'index.html') : u.pathname === '/app.wasm' ? dots : u.pathname === '/cove.wasm' ? cove : /^\/([a-z.-]+\.js|(audio|packs)\.[a-z]+\.wasm)$/.test(u.pathname) ? path.join(dir, u.pathname.slice(1)) : null;
  try {
    let body = readFileSync(file);
    if (u.pathname === '/') body = body.toString().replace("flags: ''", `flags: '${u.searchParams.get('flags') ?? ''}'`).replace('./app.wasm', `./${u.searchParams.get('app') ?? 'app'}.wasm`);
    res.writeHead(200, { 'content-type': types[path.extname(file)], 'cache-control': 'no-store' }).end(body);
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;
const until = async (probe, ms = 30000) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) {
    try {
      if (await probe()) return true;
    } catch {}
  }
  return false;
};

// An init script: the allocations of each turn, the places of its command list, the number of
// render pipelines, and how many of them the page asked for before the first one was ready.
function probe() {
  const p = (window.probe = { turns: 0, allocs: [], places: [], pipelines: 0, together: 0 });
  const make = GPUDevice.prototype.createRenderPipelineAsync;
  let some = false;
  GPUDevice.prototype.createRenderPipelineAsync = function (d) {
    p.pipelines++;
    if (!some) p.together++;
    return make.call(this, d).finally(() => { some = true; });
  };
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, imports) => {
    const r = await real(m, imports);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const x = r.exports;
    const frame = (v) => {
      const out = x.frame(v);
      if (v > 1) {
        p.turns++;
        p.allocs.push(x.stat_allocs?.() ?? -1);
        if (out) p.places.push(new Uint32Array(x.memory.buffer, out, 1)[0]);
      }
      return out;
    };
    return { exports: { ...x, frame } };
  };
}

const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
const errors = [];
const open = async (query) => {
  const page = await browser.newPage({ viewport: { width: 680, height: 520 } });
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await page.addInitScript(present);
  await page.addInitScript(probe);
  await page.goto(`${url}?${query}`);
  return page;
};
const textIn = (page, id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id);
const score = async (page) => Number((await textIn(page, 'score')).split(' ')[1]);

const page = await open('');
check(await until(async () => (await textIn(page, 'status')) === 'ready'), `the load ends (status "${await textIn(page, 'status')}")`);
const inOneRound = async (p, name, count) => {
  const { pipelines, together } = await p.evaluate(() => window.probe);
  check(pipelines === count && together === count, `${name} asks for its ${count} pipelines at once (${pipelines}, ${together} at once)`);
};
await inOneRound(page, 'Dots', 2);
check(await until(async () => (await page.evaluate(() => window.probe.turns)) > 30), 'the loop runs');
// A rock at (315, 90) and the ship at (320, 340), of a field of 640 by 360.
const at = [[315 / 640, 90 / 360], [320 / 640, 340 / 360], [600 / 640, 200 / 360]];
check(await until(() => page.evaluate(() => window.boinkFrames?.length > 0)), 'the first picture');
const pixels = await page.evaluate((a) => window.boinkPresented(a), at);
const bright = (p) => p.slice(0, 3).reduce((a, b) => a + b, 0);
check(bright(pixels[0]) > 300 && bright(pixels[1]) > 700 && bright(pixels[2]) < 100, `a rock, the ship and the ground (${JSON.stringify(pixels)})`);

await page.focus('canvas');
await page.keyboard.down('Space');
check(await until(async () => (await score(page)) >= 3), `the shots hit (score ${await score(page)})`);
await page.keyboard.up('Space');
let last = -1;
check(await until(async () => { const n = await score(page); const same = n === last; last = n; if (!same) await page.waitForTimeout(1500); return same; }), 'no shots after the key is up');

await page.evaluate(() => { window.probe.turns = 0; window.probe.allocs = []; window.probe.places = []; });
await until(async () => (await page.evaluate(() => window.probe.turns)) >= 200, 60000);
const { allocs, places } = await page.evaluate(() => window.probe);
const most = Math.max(...allocs);
console.log(`${allocs.length} frames, allocations ${Math.min(...allocs)} to ${most}, places of the list ${new Set(places).size}`);
if (!DEV) {
  check(allocs.length >= 200 && most >= 0 && most <= 8, `at most 8 allocations a frame (${most})`);
  check(new Set(places).size === 1, 'the command list keeps its place');
}

await page.click('#save');
check(await until(async () => (await score(page)) === 100 + (last % 256)), `a saved score comes back (${last}, then ${await score(page)})`);
check(errors.length === 0, `no page error (${errors.slice(0, 3).join('; ')})`);

const held = await open('flags=held');
check(await until(async () => (await textIn(held, 'status')) === 'ready'), 'a game whose `start` captures its world loads');
check(errors.length === 0, `its load shares no list with the model (${errors.slice(0, 1).join().slice(0, 200)})`);
await held.close();

const packed = await open('flags=pack');
check(await until(async () => (await textIn(packed, 'status')).startsWith('failed')), 'a missing pack ends the load');
const why = await textIn(packed, 'status');
check(why.includes('packs.index'), `the status names the file ("${why}")`);

// Each failed load writes one line to the console of the page.
const loads = () => errors.filter((e) => e.includes('404')).length;
errors.length = 0;
missing = '/assets/cove.';
const cave = await open('app=cove');
const status = () => textIn(cave, 'status');
check(await until(async () => (await status()).startsWith('failed')), 'a missing pack file ends the load');
check(/failed: cove\.\w+\.(pack|tex): /.test(await status()), `the status names the file ("${await status()}")`);
missing = '/assets/later.';
await cave.click('#again');
check(await until(async () => (await status()) === 'ready'), `a restart loads the pack (status "${await status()}")`);
// The pixels of the red coins and of the orange player.
const seen = async () => {
  const { width, height, hex } = await cave.evaluate(() => window.boinkPixels().catch(() => ({ width: 0, height: 0, hex: '' })));
  let [red, orange] = [0, 0];
  for (let i = 0; i < width * height; i++) {
    const [r, g, b] = [0, 2, 4].map((k) => parseInt(hex.substr(8 * i + k, 2), 16));
    if (r > 60 && r > 2 * g && g < 1.3 * b + 20) red++;
    if (r > 60 && g > 1.4 * b && g > 0.3 * r) orange++;
  }
  return { red, orange };
};
check(await until(async () => { const { red, orange } = await seen(); return red > 1000 && orange > 100; }), `red coins and an orange player (${JSON.stringify(await seen())})`);
await cave.click('#later');
check(await until(async () => /^later\.\w+\.pack: /.test(await status())), `a missing file of a later pack is the fault ("${await status()}")`);
const before = await textIn(cave, 'score');
await cave.focus('canvas');
await cave.keyboard.down('KeyW');
check(await until(async () => (await textIn(cave, 'score')) !== before), `the game runs on (${before}, then ${await textIn(cave, 'score')})`);
await cave.keyboard.up('KeyW');
check(errors.length === loads() && loads() === 2, `no page error but the two missing files (${errors.join('; ')})`);
missing = '-';
const full = await open('app=cove');
check(await until(async () => (await textIn(full, 'status')) === 'ready'), 'a second page loads');
await inOneRound(full, 'Cove', 18);
await full.click('#later');
check(await until(async () => (await textIn(full, 'status')) === 'ready with later'), `a pack loads while the game runs ("${await textIn(full, 'status')}")`);
if (process.env.SHOT) await full.screenshot({ path: process.env.SHOT });

await browser.close();
server.close();
console.log(fails ? `kit: ${fails} checks failed` : 'kit: all checks passed');
process.exit(fails ? 1 : 0);
