// `core.Worker` on the web (docs/design/gpu-worker-design.md 7.4, spike S1 of 10.2), run by
// scripts/worker-web.sh: node worker_web.mjs <www dir> <app.wasm> (tests/spec/worker). It serves the
// page, runtime.js and jobs.js of the www dir and the wasm, and checks in headless Chromium:
//   - jobs.js is not loaded before the first job;
//   - a job sums a large list in an instance that never ran `roc_init`;
//   - a job that loops with a 1 s timeout answers `Timeout`, and the pool works after it;
//   - a canceled job ends its worker; a `Finish` job runs on; a canceled task cancels its job;
//   - an unknown name and a crash are `Lost`; more jobs than workers wait in a queue;
//   - a page under the Content-Security-Policy of a `Web.single` file runs a job.
// With `--site <dir>` it serves a built site instead and runs one job there.
// Exit 1 on a failed check.
import http from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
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

const fetched = [];
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const server = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x');
  const p = u.pathname === '/' ? '/index.html' : u.pathname;
  fetched.push(p);
  const file = site ? path.join(site, p) : p === '/app.wasm' ? wasm : path.join(www, p);
  if (!existsSync(file)) return res.writeHead(404).end('no');
  let body = readFileSync(file);
  // The policy a `Web.single` file has (zig/boink/src/site.zig), with 'self' for the module files here.
  if (u.searchParams.has('csp')) body = String(body).replace('<head>', `<head><meta http-equiv="Content-Security-Policy" content="script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval'; worker-src blob:; object-src 'none'">`);
  res.writeHead(200, { 'content-type': TYPES[path.extname(p)] ?? 'text/plain', 'cache-control': 'no-store' }).end(body);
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
async function open(query = '') {
  const page = await browser.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await page.goto(url + query);
  await page.waitForSelector('#sum');
  return { page, errors };
}
const log = (page) => page.evaluate(() => document.getElementById('log').textContent);
const jobFiles = () => fetched.filter((f) => /\/jobs(\.[0-9a-f]+)?\.js$/.test(f)).length;
// Click `id` and wait for the log line it adds.
async function job(page, id, line, n) {
  const before = await log(page);
  await page.click(`#${id}`);
  const want = before ? `${before}, ${line}` : line;
  check(await until(async () => (await log(page)) === want, n), `${id}: the log gets "${line}" (it is "${await log(page)}")`);
}

if (site) {
  const { page, errors } = await open();
  check(jobFiles() === 0, 'site: jobs.js is not loaded before the first job');
  await job(page, 'sum', 'sum: 499999500000');
  check(jobFiles() === 1, `site: the first job loaded jobs.js (${jobFiles()})`);
  check(errors.length === 0, `site: no page errors (${errors.join('; ')})`);
} else {
  const { page, errors } = await open();
  check(jobFiles() === 0, 'jobs.js is not loaded before the first job');
  await job(page, 'sum', 'sum: 499999500000');
  check(jobFiles() === 1, 'the first job loaded jobs.js');
  const stats = () => page.evaluate(async () => (await import('/jobs.js')).jobStats());

  let s = await stats();
  const t0 = Date.now();
  await job(page, 'timeout', 'spin: timed out');
  const ms = Date.now() - t0;
  check(ms >= 900 && ms < 8000, `the timeout came after 1 s (${ms} ms)`);
  let now = await stats();
  check(now.terminated === s.terminated + 1 && now.running === 0, `the timeout ended the worker (${JSON.stringify(now)})`);
  await job(page, 'sum', 'sum: 499999500000');

  s = await stats();
  await job(page, 'cancel', 'cancel: canceled', 100);
  now = await stats();
  check(now.terminated === s.terminated + 1 && now.running === 0, `the cancel ended the worker (${JSON.stringify(now)})`);

  s = await stats();
  await job(page, 'finish', 'finish: canceled', 100);
  check(await until(async () => (await stats()).running === 0, 400), 'the Finish job runs to its end');
  now = await stats();
  check(now.terminated === s.terminated, `a Finish cancel ends no worker (${JSON.stringify(now)})`);

  s = await stats();
  await page.click('#latest');
  check(await until(async () => (await stats()).running === 1, 100), 'the latest job runs');
  await page.click('#stop');
  check(await until(async () => (await stats()).running === 0, 100), 'a canceled task cancels its job');
  now = await stats();
  check(now.terminated === s.terminated + 1, `and its worker ends (${JSON.stringify(now)})`);

  await job(page, 'missing', 'missing: lost: no job missing', 100);
  s = await stats();
  await job(page, 'boom', 'boom: lost: boom in a job', 100);
  now = await stats();
  check(now.terminated === s.terminated, `a crash in a job ends no lane: it makes its instance again (${JSON.stringify(now)})`);
  await job(page, 'many', 'many: 45, many: 190, many: 435, many: 780, many: 1225, many: 1770', 100);
  now = await stats();
  const limit = await page.evaluate(() => Math.max(1, Math.min(16, navigator.hardwareConcurrency - 1)));
  check(now.started - now.terminated <= limit && now.queued === 0, `the pool has at most ${limit} workers (${JSON.stringify(now)})`);
  // Lanes keep their instance: more jobs start no new lane (kept instances, F5).
  s = await stats();
  for (let i = 0; i < 4; i++) await job(page, 'many', 'many: 45, many: 190, many: 435, many: 780, many: 1225, many: 1770', 100);
  now = await stats();
  check(now.started === s.started && now.terminated === s.terminated, `24 more jobs start no lane (${JSON.stringify(s)} then ${JSON.stringify(now)})`);
  check(errors.length === 0, `no page errors (${errors.join('; ')})`);

  const csp = await open('?csp');
  await job(csp.page, 'sum', 'sum: 499999500000', 100);
  check(csp.errors.length === 0, `no errors under the policy (${csp.errors.join('; ')})`);
}

await browser.close();
server.close();
process.exit(fails ? 1 : 0);
