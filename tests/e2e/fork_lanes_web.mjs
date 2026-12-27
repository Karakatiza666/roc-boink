// The web lanes during a fork (platforms/web/www/jobs.js, docs/design/perf/worker-fork-join.md
// 8 and 13: F5), run by scripts/worker-web.sh: node fork_lanes_web.mjs <www dir> <app.wasm>
// (tests/spec/service_fork/app.roc). With a pool of 2 lanes (`globalThis.BOINK_WORKERS`), the
// `lanes` button starts a fork of slow chunks, then a job that never ends (timeout 3 s). It checks:
//   - the job takes a lane during the fork: that lane is busy, and its chunks run elsewhere
//     (the busy rerun), so the fork answers before the job times out;
//   - the timeout terminates that lane mid-fork; the fork's answer is still right;
//   - after that, the `fork` button gives the answers of the sequential path on the lanes left
//     and the lanes made again.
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
const p = await browser.newPage();
const errs = [];
p.on('pageerror', (e) => errs.push(e.message));
p.on('console', (m) => m.type() === 'error' && errs.push(m.text()));
await p.addInitScript(() => Object.assign(globalThis, { BOINK_WORKERS: 2 }));
await p.goto(url);
await p.waitForSelector('#lanes');
const text = () => p.evaluate(() => document.getElementById('log').textContent);
const st = () => p.evaluate(async () => (await import('/jobs.js')).jobStats());

await p.click('#lanes');
check(await until(async () => /lanes job: /.test(await text()), 400), 'the job ends');
check(await until(async () => /lanes fork: /.test(await text()), 400), 'the fork ends');
const line = await text();
const fork = line.match(/lanes fork: ([^,]*)/)?.[1];
const job = line.match(/lanes job: ([^,]*)/)?.[1];
check(fork === 'long:12', `the fork gives its answer ("${fork}")`);
check(/timed out/.test(job ?? ''), `the job times out ("${job}")`);
check(line.indexOf('lanes fork: ') < line.indexOf('lanes job: '), `the fork answers before the job times out: chunks behind the job ran elsewhere ("${line}")`);
const s = await st();
check(s.terminated >= 1, `the timeout terminated the lane of the job (${JSON.stringify(s)})`);
check(s.remote > 0, `chunks ran on lanes (${JSON.stringify(s)})`);

const mark = (await text()).length;
await p.click('#fork');
check(await until(async () => (await text()).slice(mark).includes('fork: '), 600), 'after the timeout a fork runs');
const after = (await text()).slice(mark).replace(/^, /, '');
check(/^fork: 24:656346208 zero 1:1108 40:737167123 poke:16\/16 4:206556838 lost: boom in a chunk refused same echo 123$/.test(after), `after the timeout the fork gives the answers of the sequential path ("${after}")`);
check(errs.length === 0, `no page errors (${errs.join('; ')})`);

await browser.close();
server.close();
process.exit(fails ? 1 : 0);
