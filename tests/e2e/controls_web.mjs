// The facts of core Controls in the web runtime (controls.js) with real keys and a real mouse, run by
// scripts/spec-web-gpu.sh on tests/spec/controls.roc (no GPU). What the shared spec
// tests/spec/specs/controls.scm cannot do on the web: a held key and its repeat, the release on a
// lost focus, a button held with a second one, and the raw motion under the pointer lock. Then the
// time of the turns, when a frame has an earlier time than the arrival turn before it.
//   node controls_web.mjs <www dir> <app.wasm>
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

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    res.writeHead(200, { 'content-type': { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' }[path.extname(file || '')] ?? 'text/html', 'cache-control': 'no-store' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage({ viewport: { width: 600, height: 420 } });
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
// `turns` has the time, the gap and the arrival number of each turn, from the input block that
// game.js writes: word 0 is the version 1, word 1 the number of words. The frame after an arrival
// turn gets a time 10 us after the frame before it, as on a busy page: earlier than the arrival turn.
await page.addInitScript(() => {
  window.turns = [];
  let last = 0;
  let early = false;
  const request = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = (f) =>
    request((t) => {
      last = early ? last + 0.01 : Math.max(t, last);
      early = false;
      f(last);
    });
  const set = Uint32Array.prototype.set;
  Uint32Array.prototype.set = function (from, at) {
    if (from instanceof Uint32Array && from.length > 20 && from[0] === 1 && from[1] === from.length) {
      const wide = (i) => from[i] + from[i + 1] * 2 ** 32;
      window.turns.push({ now: wide(4), gap: wide(8), arrival: from[13] });
      early = from[13] > 0;
    }
    return set.call(this, from, at);
  };
});
await page.goto(`http://127.0.0.1:${server.address().port}/`);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Two frames of the loop, then the facts that `#show` writes.
const facts = async () => {
  await sleep(120);
  await page.evaluate(() => document.getElementById('show').click());
  return page.evaluate(() => document.getElementById('shown').textContent);
};
const want = async (re, what) => {
  const got = await facts();
  check(re.test(got), `${what} (${got})`);
};
await page.waitForSelector('#show');
await sleep(500);

await page.focus('#keys');
await page.keyboard.down('a');
await want(/^a 1 .* down \[A\] /, 'a held key is down, and pressed once');
await page.keyboard.down('a');
await page.keyboard.down('Shift');
await want(/^a 1 .* down \[ShiftA\] /, 'a repeat of the key is not pressed again');
await page.keyboard.up('a');
await want(/^a 1 .* down \[Shift\] /, 'a released key is up');
await page.evaluate(() => window.dispatchEvent(new Event('blur')));
await want(/^a 1 .* down \[\] /, 'a lost focus releases the keys');
await page.keyboard.up('Shift');
await page.focus('#field');
await page.keyboard.press('a');
await want(/^a 1 /, 'a key in a text field is not the game\'s');
await page.focus('#keys');
await page.evaluate(() => document.getElementById('keys').dispatchEvent(new KeyboardEvent('keydown', { code: 'KeyA', key: 'a', isComposing: true, bubbles: true })));
await want(/^a 1 .* down \[\] /, 'a key of a composition is not the game\'s');

// The canvas is at 100,100 of 200 by 100 CSS px.
await page.mouse.move(200, 150);
await facts();
await page.mouse.move(230, 170);
await want(/ delta 30,20 at 130,70 /, 'the place on the surface and the motion');
await page.mouse.down();
await page.mouse.down({ button: 'right' });
await want(/ delta 30,20 at 130,70 held \[12\] presses 1 /, 'the buttons of a press on the surface are held');
await page.mouse.up({ button: 'right' });
await want(/ held \[1\] /, 'one button released');
await page.evaluate(() => window.dispatchEvent(new Event('blur')));
await want(/ held \[\] presses 1 /, 'a lost focus releases the buttons');
await page.mouse.up();
await page.mouse.move(500, 50);
await page.mouse.down();
await want(/ held \[\] presses 1 /, 'a press off the surface is not the game\'s');
await page.mouse.up();

await page.mouse.click(120, 230);
const locked = await page.waitForFunction(() => document.pointerLockElement, null, { timeout: 5000 }).then(() => true, () => false);
check(locked, 'the press on #lock takes the pointer lock');
if (locked) {
  await facts();
  const before = await facts();
  await page.evaluate(() => window.dispatchEvent(new PointerEvent('pointermove', { isPrimary: true, movementX: 7, movementY: -3, clientX: 1, clientY: 1 })));
  const after = await facts();
  const total = (s) => s.match(/delta (-?\d+),(-?\d+) at (-?\d+),(-?\d+) .* lock (\w+)/).slice(1);
  const [a, b] = [total(before), total(after)];
  check(Number(b[0]) - Number(a[0]) === 7 && Number(b[1]) - Number(a[1]) === -3 && b[2] === a[2] && b[3] === a[3] && b[4] === 'yes', `under the lock the motion is the raw one and the place stays (${before} then ${after})`);
}
// The keys that scroll: the surface keeps them while it has the focus, and only then.
await page.evaluate(() => {
  document.exitPointerLock();
  addEventListener('keydown', (e) => (window.kept = e.defaultPrevented));
});
const kept = async (chord) => {
  await page.keyboard.press(chord);
  return page.evaluate(() => window.kept);
};
await page.focus('canvas');
for (const key of ['ArrowDown', 'ArrowLeft', 'Space', 'PageDown']) check(await kept(key), `the surface keeps ${key} from the page`);
check(!(await kept('a')), 'a key that scrolls nothing stays the page\'s');
check(!(await kept('Control+ArrowDown')), 'a chord stays the browser\'s');
await page.focus('#keys');
check(!(await kept('ArrowDown')), 'with the focus off the surface the arrows are not kept');
// The time of the turns: each `p` posts, and the refusal of its port comes in an arrival turn.
await page.focus('#keys');
for (let i = 0; i < 5; i++) {
  await page.keyboard.press('p', { delay: 60 });
  await sleep(60);
}
const turns = await page.evaluate(() => window.turns);
const wrong = turns.findIndex((t, i) => i > 0 && (t.now < turns[i - 1].now || t.gap !== t.now - turns[i - 1].now));
check(turns.length > 0 && wrong < 0, `the time never goes back, and the gap is the time since the last turn (${JSON.stringify(turns.slice(Math.max(wrong - 1, 0), wrong + 1))})`);
const stood = turns.filter((t, i) => i > 0 && !t.arrival && turns[i - 1].arrival && t.now === turns[i - 1].now).length;
check(stood > 0, `a frame with an earlier time than the arrival turn before it has the time of that turn (${stood})`);
check(errors.length === 0, `no page error (${errors.join('; ')})`);
await browser.close();
server.close();
console.log(fails ? `controls: ${fails} checks failed` : 'controls: all checks passed');
process.exit(fails ? 1 : 0);
