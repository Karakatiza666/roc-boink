// `core.Worker` services on the web (platforms/web/www/jobs.js, kinds 150 to 152), run by
// scripts/worker-web.sh: node service_web.mjs <www dir> <app.wasm> (tests/spec/service). It checks
// in headless Chromium:
//   - a service keeps its state between messages, answers in order, and refuses after close;
//   - two services of one name keep two states; each has a worker of its own, ended by close;
//   - a crash is `Lost` and later messages are refused; a failed start and a missing name are `Lost`;
//   - a service whose steps fork gives the answers of the sequential path;
//   - probe PH0: a 16 MB state stepped 400 times in the kept instance, in place, against a
//     control that copies the state each step (the times of the steps in the worker).
// With `--site <dir>` it serves a built site instead and runs one service there (the mark of
// kind 150 puts jobs.js in the site). Exit 1 on a failed check. PROBE_OUT=<file>: the probe
// times as a TSV line too.
import http from 'node:http';
import { existsSync, readFileSync, appendFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const site = process.argv[2] === '--site' ? path.resolve(process.argv[3]) : null;
const [www, wasm] = site ? [] : process.argv.slice(2).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  // A mutant run (worker-web.sh) stops at the first failure.
  if (!ok && process.env.FIRST_FAIL) process.exit(1);
  if (!ok) fails++;
  return ok;
}

const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const server = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  const p = u.pathname === '/' ? '/index.html' : u.pathname;
  const file = site ? path.join(site, p) : p === '/app.wasm' ? wasm : path.join(www, p);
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
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
await page.goto(url);
await page.waitForSelector('#count');
const log = () => page.evaluate(() => document.getElementById('log').textContent);
const stats = () => page.evaluate(async () => (await import('/jobs.js')).jobStats());
// Click `id` and wait for the log line it adds.
async function run(id, line, n = 200) {
  const before = await log();
  await page.click(`#${id}`);
  const want = before ? `${before}, ${line}` : line;
  check(await until(async () => (await log()) === want, n), `${id}: the log gets "${line}" (it is "${await log()}")`);
}

await run('count', 'count: 5 8 8 refused');
if (site) {
  check(errors.length === 0, `site: no page errors (${errors.join('; ')})`);
  await browser.close();
  server.close();
  process.exit(fails ? 1 : 0);
}
let s = await stats();
check(s.services === 0 && s.steps === 3, `close ends the service (${JSON.stringify(s)})`);
check(s.started === 0, 'a service is not a worker of the job pool');
await run('two', 'two: 1 11 2 12');
await run('boom', 'boom: 1 lost: boom in a service refused');
await run('missing', 'missing: lost: no service missing');
await run('picky', 'picky: lost: no start bytes');
// A service whose steps fork (Forks.roc): two phases, no chunks, a crash in a chunk, and the
// answers of `Worker.run_turn` with no host.
await run('fork', 'fork: 6 8 10 zero 12 lost: boom in a chunk refused same');
s = await stats();
check(s.services === 0, `no service is left open (${JSON.stringify(s)})`);

// Probe PH0: the steps' time in the worker, in place and with a copy each step.
const probe = async (id) => {
  const a = await stats();
  const t0 = Date.now();
  await run(id, `${id}: 400`, 1200);
  const b = await stats();
  return { steps: b.steps - a.steps, ms: b.stepMs - a.stepMs, wall: Date.now() - t0, heap: b.heap };
};
const inPlace = await probe('probe');
const copied = await probe('probe_copy');
console.log(`probe PH0 (wasm32, Web Worker, 16 MB state, 400 steps): in place ${inPlace.ms.toFixed(1)} ms in the worker (${inPlace.wall} ms wall), copy control ${copied.ms.toFixed(1)} ms (${copied.wall} ms wall), memory ${(inPlace.heap / 2 ** 20).toFixed(0)} MiB`);
if (process.env.PROBE_OUT) appendFileSync(process.env.PROBE_OUT, `${new Date().toISOString()}\tin_place_ms\t${inPlace.ms.toFixed(1)}\tcopy_ms\t${copied.ms.toFixed(1)}\tin_place_wall\t${inPlace.wall}\tcopy_wall\t${copied.wall}\n`);
check(inPlace.steps === 400 && copied.steps === 400, `the probes stepped 400 times each (${inPlace.steps}, ${copied.steps})`);
// A copy of 16 MB a step is at least about 1 ms; in place, a step sets one item.
check(inPlace.ms * 10 < copied.ms, `the state is updated in place: ${inPlace.ms.toFixed(1)} ms against ${copied.ms.toFixed(1)} ms with copies`);
check(errors.length === 0, `no page errors (${errors.join('; ')})`);

await browser.close();
server.close();
process.exit(fails ? 1 : 0);
