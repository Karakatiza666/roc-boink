// The web fork pool (platforms/web/www/jobs.js, docs/design/perf/worker-fork-join.md 8), run by
// scripts/worker-web.sh: node fork_web.mjs <www dir> <app.wasm> (tests/spec/service/app_wide.roc).
// Each setting of the globals that jobs.js reads at its start gets a new page in headless
// Chromium. It checks:
//   - pool sizes 1 and 4, shuffle mode and a lane memory bound give the answers of the
//     sequential path (`Worker.run_turn`), and the same bytes for every setting;
//   - with pool 4, chunks run on lanes and in the service worker; copies only for remote chunks;
//   - shuffle mode runs every chunk in the service worker, with no copy;
//   - a lane past its memory bound is made again and asks for the constant bytes (`missing`);
//   - a close in a fork refuses its answer; the lanes live on and serve the next forks.
// Exit 1 on a failed check (FIRST_FAIL=1: at the first one).
import http from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [www, wasm] = process.argv.slice(2).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok && process.env.FIRST_FAIL) process.exit(1);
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

const until = async (probe, n = 200) => {
  for (let i = 0; i < n; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 50));
  }
  return false;
};

const browser = await chromium.launch({ env: browserEnv() });
const WIDE = /^wide: ((?:\d+:\d+ ){6})same$/;
// A page with `globals` set before jobs.js starts; it runs `wide` once.
async function pool(globals) {
  const p = await browser.newPage();
  const errs = [];
  p.on('pageerror', (e) => errs.push(e.message));
  p.on('console', (m) => m.type() === 'error' && errs.push(m.text()));
  await p.addInitScript((g) => Object.assign(globalThis, g), globals);
  await p.goto(url);
  await p.waitForSelector('#wide');
  const text = () => p.evaluate(() => document.getElementById('log').textContent);
  const st = () => p.evaluate(async () => (await import('/jobs.js')).jobStats());
  await p.click('#wide');
  const name = JSON.stringify(globals);
  await until(async () => (await text()).startsWith('wide: '), 600);
  const line = await text();
  check(WIDE.test(line), `${name}: the forks give the answers of the sequential path ("${line}")`);
  return { p, errs, text, st, line, s: await st(), name };
}

const one = await pool({ BOINK_WORKERS: 1 });
check(one.s.started <= 1 && one.s.local > 0, `pool 1: at most 1 lane (${JSON.stringify(one.s)})`);
const four = await pool({ BOINK_WORKERS: 4 });
check(four.line === one.line, `pool 4 gives the bytes of pool 1 (${four.line})`);
check(four.s.started >= 1 && four.s.started <= 4 && four.s.remote > 0 && four.s.local > 0, `pool 4: chunks run on lanes and in the service worker (${JSON.stringify(four.s)})`);
// Each remote chunk and its result are copied once out and once in (F8), plus the shared and
// constant bytes; the page sees none of them.
check(four.s.copied >= four.s.remote * 2, `pool 4: copies only for remote chunks (${four.s.copied} bytes for ${four.s.remote} chunks)`);
const shuffled = await pool({ BOINK_WORKERS: 4, BOINK_FORK_SHUFFLE: 7 });
check(shuffled.line === one.line, `shuffle mode gives the same bytes (${shuffled.line})`);
check(shuffled.s.remote === 0 && shuffled.s.started === 0 && shuffled.s.copied === 0, `shuffle mode: all chunks in the service worker, no copy (${JSON.stringify(shuffled.s)})`);
const tiny = await pool({ BOINK_WORKERS: 4, BOINK_LANE_BYTES: 1 });
check(tiny.line === one.line, `lanes made again after each message give the same bytes (${tiny.line})`);
check(tiny.s.remote === 0 || (tiny.s.resets > 0 && tiny.s.missing > 0), `a lane past its memory bound is made again and asks for the constant bytes (${JSON.stringify(tiny.s)})`);

// A close in a fork: the waiting answer is refused, the lanes live on.
const before = await four.text();
await four.p.click('#slow');
check(await until(async () => (await four.text()).endsWith('slow: open'), 200), 'close in a fork: the slow fork runs');
await four.p.click('#shut');
check(await until(async () => /slow: refused/.test(await four.text()) && /shut/.test(await four.text()), 400), `close in a fork: its answer is refused ("${(await four.text()).slice(before.length)}")`);
let fs = await four.st();
check(fs.services === 0, `close in a fork: the service is closed (${JSON.stringify(fs)})`);
const mark = (await four.text()).length;
await four.p.click('#wide');
check(await until(async () => (await four.text()).slice(mark).includes('wide: '), 600), 'close in a fork: the lanes serve the next forks');
const after = (await four.text()).slice(mark).replace(/^, /, '');
check(after === one.line, `after the close the bytes are the same ("${after}")`);
fs = await four.st();
check(fs.started <= 4 && fs.remote > four.s.remote, `the lanes were kept and took chunks again (${JSON.stringify(fs)})`);
for (const t of [one, four, shuffled, tiny]) {
  check(t.errs.length === 0, `${t.name}: no page errors (${t.errs.join('; ')})`);
  await t.p.close();
}

await browser.close();
server.close();
process.exit(fails ? 1 : 0);
