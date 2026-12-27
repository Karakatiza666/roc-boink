// The forking physics service of packages/rocco (RoccoWorker.phys, tests/rocco/phys/Pile.roc) in
// headless Chromium on the web fork pool (platforms/web/www/jobs.js), run by tests/rocco/web.sh:
// node web.mjs <www dir> <app.wasm>. Each setting of the globals that jobs.js reads at its start
// gets a new page. It checks:
//   - pool sizes 1 and 4 and shuffle mode give the answers of the sequential path
//     (`Service.step`) at every step, and the same bytes for every setting;
//   - with pool 4, parts run on lanes and in the service worker.
// Exit 1 on a failed check.
import http from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [www, wasm] = process.argv.slice(2).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
  return ok;
}

const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const server = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  const p = u.pathname === '/' ? '/index.html' : u.pathname;
  const file = p === '/app.wasm' ? wasm : path.join(www, p);
  if (!existsSync(file)) return res.writeHead(404).end('no');
  res.writeHead(200, { 'content-type': TYPES[path.extname(p)] ?? 'text/plain', 'cache-control': 'no-store' }).end(readFileSync(file));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

const until = async (probe, n) => {
  for (let i = 0; i < n; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 100));
  }
  return false;
};

const browser = await chromium.launch({ env: browserEnv() });
const LINE = /^phys: 40 same 0 differ, parts 3\/3, hash \d+$/;
// A page with `globals` set before jobs.js starts; it runs `phys` once.
async function pool(globals) {
  const p = await browser.newPage();
  const errs = [];
  p.on('pageerror', (e) => errs.push(e.message));
  p.on('console', (m) => m.type() === 'error' && errs.push(m.text()));
  await p.addInitScript((g) => Object.assign(globalThis, g), globals);
  await p.goto(url);
  await p.waitForSelector('#phys');
  const text = () => p.evaluate(() => document.getElementById('log').textContent);
  await p.click('#phys');
  const name = JSON.stringify(globals);
  await until(async () => (await text()).startsWith('phys: '), 1200);
  const line = await text();
  check(LINE.test(line), `${name}: every step gives the answer of the sequential path, and steps fork ("${line}")`);
  const s = await p.evaluate(async () => (await import('/jobs.js')).jobStats());
  check(errs.length === 0, `${name}: no page errors (${errs.join('; ')})`);
  await p.close();
  return { line, s, name };
}

const one = await pool({ BOINK_WORKERS: 1 });
const four = await pool({ BOINK_WORKERS: 4 });
check(four.line === one.line, `pool 4 gives the bytes of pool 1 (${four.line})`);
check(four.s.remote > 0 && four.s.local > 0, `pool 4: parts run on lanes and in the service worker (${JSON.stringify(four.s)})`);
const shuffled = await pool({ BOINK_WORKERS: 4, BOINK_FORK_SHUFFLE: 7 });
check(shuffled.line === one.line, `shuffle mode gives the same bytes (${shuffled.line})`);
check(shuffled.s.remote === 0 && shuffled.s.local > 0, `shuffle mode: all parts in the service worker (${JSON.stringify(shuffled.s)})`);

await browser.close();
server.close();
process.exit(fails ? 1 : 0);
