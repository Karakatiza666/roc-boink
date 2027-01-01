// The ports of the host and the input block of a frame loop (game.js "Host services") on
// tests/spec/host_ports.roc, run by scripts/spec-web-gpu.sh (no GPU).
//   node ports_web.mjs <www dir> <app.wasm>
// Exit 1 on a failed check. GPU_FAST=1 (a mutant run): stop at the first one.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok && process.env.GPU_FAST) process.exit(1);
  if (!ok) fails++;
}

// The page has no devices.js, as the site of an app that uses no device: that add-on is a service.
const html = readFileSync(path.join(dir, 'index.html'), 'utf8').replace(", devices: () => import('./devices.js')", '');
if (html.includes('devices')) throw new Error('index.html names devices.js in another way');

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  if (p === '/') return void res.writeHead(200, { 'content-type': 'text/html' }).end(html);
  try {
    res.writeHead(200, { 'content-type': { '.js': 'text/javascript', '.wasm': 'application/wasm' }[path.extname(file || '')] ?? 'text/plain', 'cache-control': 'no-store' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && !/favicon|404/.test(m.text()) && errors.push(m.text()));
// The sizes of the input blocks that game.js writes into the wasm memory: word 0 is the version 1,
// word 1 the number of words. `turns` has the time, the gap and the arrival number of each one.
// Every fourth frame gets a time 10 us after the one before, as on a busy page: the arrival turn
// between the two frames then has a later time than the second frame.
await page.addInitScript(() => {
  window.blocks = new Set();
  window.turns = [];
  const request = window.requestAnimationFrame.bind(window);
  let frames = 0;
  let last = 0;
  window.requestAnimationFrame = (f) => request((t) => f((last = ++frames % 4 ? Math.max(t, last) : last + 0.01)));
  const set = Uint32Array.prototype.set;
  Uint32Array.prototype.set = function (from, at) {
    if (from.length > 20 && from[0] === 1 && from[1] === from.length && this.length === from.length) {
      window.blocks.add(from.length);
      const wide = (i) => from[i] + from[i + 1] * 2 ** 32;
      window.turns.push({ now: wide(4), gap: wide(8), arrival: from[13] });
    }
    return set.call(this, from, at);
  };
});
await page.goto(`http://127.0.0.1:${server.address().port}/`);
await page.waitForSelector('#show');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const facts = async () => {
  await sleep(200);
  await page.evaluate(() => document.getElementById('show').click());
  const text = await page.evaluate(() => document.getElementById('shown').textContent);
  const [, vsyncs, arrivals, refused, other, a, kept, age, audio] = /^vsyncs (\d+) arrivals (\d+) refused (\d+) other (\d+); A (\w+); kept A (\w+)(?: for (\d+))?; audio (.*)$/.exec(text) ?? [];
  return { text, vsyncs: +vsyncs, arrivals: +arrivals, refused: +refused, other: +other, a, kept, age: +age, audio };
};

let f = await facts();
check(f.vsyncs > 3 && f.arrivals > 3 && f.refused > 3, `posts on frame turns and on arrival turns, and the closed port refuses (${f.text})`);
check(f.other === 0, `a post to a host port with no service gives no mail (${f.text})`);
check(f.audio === 'off 0 0 0', `no audio in the short block (${f.text})`);
const blocks = () => page.evaluate(() => [...window.blocks].join());
let sizes = await blocks();
check(sizes === '37', `the block has 37 words with no service (${sizes})`);

await page.focus('#keys');
await page.keyboard.down('a');
f = await facts();
check(f.a === 'yes' && f.kept === 'yes', `the game keeps the controls with A down (${f.text})`);
await page.keyboard.up('a');
f = await facts();
check(f.a === 'no', `A is up in the new controls (${f.text})`);
check(f.kept === 'yes' && f.age > 3, `the kept controls are as they were after more than 3 frames (${f.text})`);

await page.evaluate(() => {
  window.got = [];
  const { ports } = document.getElementById('app')[Symbol.for('boink.services')];
  ports.set(0x80000001, {
    // The bytes are a view of the wasm memory: a service copies what it keeps.
    post: (bytes) => window.got.push(bytes[0]),
    fill: (fixed) => fixed.set([2, 5, 7, 1, 9], 192),
  });
});
f = await facts();
check(f.audio === `running 5 ${7 + 2 ** 32} 9`, `the words of the service are in the input (${f.text})`);
check(f.kept === 'yes' && f.a === 'no', `the kept controls stay as they were with the longer block (${f.text})`);
sizes = await blocks();
check(sizes === '37,200', `the block has 200 words with a service (${sizes})`);
const got = await page.evaluate(() => window.got);
check(got.includes(0) && got.includes(1), `the service gets the posts of both kinds of turns (${got.length})`);
check(f.other === 0, `a post to a service of the host gives no mail (${f.text})`);
const turns = await page.evaluate(() => window.turns);
const wrong = turns.findIndex((t, i) => i > 0 && (t.now < turns[i - 1].now || t.gap !== t.now - turns[i - 1].now));
check(wrong < 0, `the time never goes back, and the gap is the time since the last turn (${JSON.stringify(turns.slice(Math.max(wrong - 1, 0), wrong + 1))})`);
const early = turns.filter((t, i) => i > 0 && !t.arrival && turns[i - 1].arrival && t.now === turns[i - 1].now).length;
check(early > 3, `frames come with a time before that of the arrival turn (${early})`);
check(errors.length === 0, `no page error (${errors.join('; ')})`);
await browser.close();
server.close();
console.log(fails ? `ports: ${fails} checks failed` : 'ports: all checks passed');
process.exit(fails ? 1 : 0);
