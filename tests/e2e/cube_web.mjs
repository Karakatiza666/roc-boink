// The G0 cube spike in headless Chromium with WebGPU (SwiftShader), run by
// scripts/spec-web-gpu.sh: tests/spec/gpu_cube.roc (a check build) on the www page files.
//   node cube_web.mjs <www dir> <app.wasm> [frames]
// The canvas has the stand-in context of gpu_present.mjs (the headless shell cannot present a
// WebGPU canvas). The pass criteria of docs/design/gpu-game-design.md 12.1 that this host has:
// the cube is drawn with its depth at the display rate and after a resize; an arrow key turns it
// in the next frame; Pause stops the frames and Resume starts them; after 120 frames of warm-up
// the frames allocate a fixed number of times and the command list keeps its place and length;
// the HUD changes only in labeled refreshes, at most 4 a second, that call the holes of the set
// bits alone, and a label that the step leaves out is reported; with no WebGPU the page says why. The picture mode ends a submission after its read (R13).
// Exit 1 on a failed check. GPU_FAST=1 (a mutant run): stop at the first one.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';
import { present } from './gpu_present.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const FRAMES = Number(process.argv[4] ?? 600);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok && process.env.GPU_FAST) process.exit(1);
  if (!ok) fails++;
  return ok;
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
const url = `http://127.0.0.1:${server.address().port}/`;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (probe, ms = 30000) => {
  for (const end = Date.now() + ms; Date.now() < end; ) {
    try {
      if (await probe()) return true;
    } catch {}
    await sleep(30);
  }
  return false;
};

// An init script: count the turns of the loop (the `frame` export), with the allocations of each,
// the place and length of its command list; and the submits and maps of the queue.
function probe() {
  const p = (window.probe = { turns: 0, allocs: [], lists: new Set(), writes: [], log: [], draws: [], huds: 0, keyAt: -1 });
  // The turns before the last key press.
  addEventListener('keydown', () => (p.keyAt = p.turns), true);
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, imports) => {
    const r = await real(m, imports);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const x = r.exports;
    const frame = (v) => {
      if (v <= 1) return x.frame(v);
      const out = x.frame(v);
      p.turns++;
      p.log.push('turn');
      // The counters of the last update: with a game, of this turn.
      p.allocs.push(x.stat_allocs?.() ?? -1);
      p.writes.push(x.stat_write?.() ?? -1);
      if (out) {
        const [at, len, , , drew] = new Uint32Array(x.memory.buffer, out, 5);
        p.lists.add(`${at}:${len}`);
        // A labeled refresh: its time and its hole calls.
        if (drew) p.draws.push({ at: performance.now(), calls: x.stat_calls() });
      }
      return out;
    };
    return { exports: { ...x, frame } };
  };
  if (window.GPUQueue) {
    const submit = GPUQueue.prototype.submit;
    GPUQueue.prototype.submit = function (...a) {
      p.log.push('submit');
      return submit.apply(this, a);
    };
    const map = GPUBuffer.prototype.mapAsync;
    GPUBuffer.prototype.mapAsync = function (...a) {
      p.log.push('map');
      return map.apply(this, a);
    };
  }
}

async function open(args, ...inits) {
  const browser = await chromium.launch({ args, env: browserEnv() });
  const page = await browser.newPage({ viewport: { width: 320, height: 420 } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  for (const init of inits) await page.addInitScript(init);
  await page.goto(url);
  const text = (id) => page.evaluate((id) => document.getElementById(id)?.textContent ?? '', id);
  return { browser, page, errors, text };
}
const hud = async (text) => Object.fromEntries((await text('hud')).match(/(frames|angle|key|center|reads|skipped|invalid) (\S+)/g)?.map((s) => s.split(' ')) ?? []);

const GPU = ['--enable-unsafe-webgpu'];
{
  const { browser, page, errors, text } = await open(GPU, present, probe);
  const turns = () => page.evaluate(() => window.probe.turns);
  await page.click('#start');
  check(await until(async () => (await turns()) > 30), 'the loop draws frames');
  // Display rate: turns against the frames of the page in one second.
  const [ticks, drawn] = await page.evaluate(
    () =>
      new Promise((done) => {
        const [t0, start] = [window.probe.turns, performance.now()];
        let n = 0;
        const tick = () => (performance.now() - start < 1000 ? (n++, requestAnimationFrame(tick)) : done([n, window.probe.turns - t0]));
        requestAnimationFrame(tick);
      }),
  );
  check(drawn >= 0.9 * ticks && drawn <= 1.1 * ticks + 2, `a turn for each frame of the display (${drawn} turns, ${ticks} frames)`);

  // Pause stops the turns; the picture stays.
  await page.click('#pause');
  await sleep(600);
  const stopped = await turns();
  await sleep(500);
  check((await turns()) - stopped === 0 && (await until(async () => (await text('state')) === 'paused', 5000)), 'Pause stops the frames');

  // Depth: the face that faces the eye at the angle of the pause is the one at the center.
  const face = async () => {
    const angle = Number((await hud(text)).angle);
    const [co, si] = [Math.cos(angle), Math.sin(angle)];
    // Front, back, left, right: the one whose normal points most toward the eye.
    const near = [co, -co, -si, si];
    const rgb = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0]][near.indexOf(Math.max(...near))];
    const [center, corner] = await page.evaluate(() => window.boinkPresented([[0.5, 0.5], [0.02, 0.02]]));
    const sure = near.filter((v) => v > Math.max(...near) - 0.1).length === 1;
    const seen = center.slice(0, 3).map((v) => (v > 60 ? 1 : 0));
    return { ok: (!sure || seen.join() === rgb.join()) && corner.slice(0, 3).join() === '0,0,0', what: `angle ${angle.toFixed(2)}: center ${center}, corner ${corner}, face ${rgb}` };
  };
  const still = await face();
  check(still.ok, `the near face covers the far one (${still.what})`);

  // Resume, then a key: applied in the next frame.
  await page.click('#resume');
  check(await until(async () => (await turns()) > stopped + 10 && (await text('state')) === 'running'), 'Resume starts the frames');
  await page.focus('#pad');
  await page.keyboard.press('ArrowRight');
  const next = await page.evaluate(() => String(window.probe.keyAt + 1));
  check(await until(async () => (await hud(text)).key === next, 5000), `an arrow key turns the cube in the next frame (frame ${(await hud(text)).key}, wanted ${next})`);

  // A resize: a new target size and depth texture, and the cube goes on.
  await page.setViewportSize({ width: 480, height: 420 });
  check(await until(() => page.evaluate(() => document.querySelector('canvas').width === 240)), 'the canvas takes its new size');
  const at = await turns();
  check(await until(async () => (await turns()) > at + 30), 'the frames go on after the resize');
  await page.click('#pause');
  await sleep(600);
  const resized = await face();
  const state = await hud(text);
  check(resized.ok && state.invalid === '0', `the resized picture has its depth (${resized.what}, skipped ${state.skipped}, invalid ${state.invalid})`);

  // The HUD changes only in labeled refreshes (design 4.5): count them and its DOM changes.
  await page.evaluate(() => {
    new MutationObserver(() => window.probe.huds++).observe(document.getElementById('hud'), { subtree: true, childList: true, characterData: true });
  });
  await page.click('#resume');
  await sleep(500);
  await page.evaluate(() => Object.assign(window.probe, { draws: [], huds: 0 }));
  await sleep(2000);
  const h = await page.evaluate(() => ({ draws: window.probe.draws, huds: window.probe.huds }));
  const gaps = h.draws.slice(1).map((d, i) => d.at - h.draws[i].at);
  check(h.draws.length >= 3 && h.draws.length <= 9 && gaps.every((g) => g > 200), `at most 4 labeled refreshes a second (${h.draws.length} in 2 s, gaps ${gaps.map(Math.round)})`);
  check(h.huds === h.draws.length, `the HUD changes in labeled refreshes alone (${h.huds} changes, ${h.draws.length} refreshes)`);
  // `angle` and `frames` are the two bits of a turn with no key: two holes, not the seven.
  check(h.draws.every((d) => d.calls === 2), `a refresh calls the holes of its bits alone (${h.draws.map((d) => d.calls)})`);
  await page.click('#pause');
  await sleep(300);

  // Frame counters after a warm-up of 120 frames, with no input.
  await page.click('#resume');
  const start = await turns();
  await until(async () => (await turns()) > start + 120);
  await page.evaluate(() => Object.assign(window.probe, { allocs: [], writes: [], lists: new Set() }));
  const from = await turns();
  check(await until(async () => (await turns()) >= from + FRAMES, FRAMES * 100 + 30000), `${FRAMES} frames after the warm-up`);
  const c = await page.evaluate(() => {
    const p = window.probe;
    const count = (l) => [...l.reduce((m, v) => m.set(v, (m.get(v) ?? 0) + 1), new Map())].sort((a, b) => b[1] - a[1]);
    return { allocs: count(p.allocs), writes: count(p.writes), lists: [...p.lists], n: p.allocs.length };
  });
  console.log(`counters over ${c.n} frames: allocations per frame ${JSON.stringify(c.allocs)}, stat_write per frame ${JSON.stringify(c.writes)}, command lists ${c.lists.length} (${c.lists.slice(0, 3)})`);
  // Frame.Raw's two lists and what `decode` and the step make; the number does not grow.
  const usual = c.allocs[0];
  check(usual[0] >= 0 && usual[0] <= 4 && usual[1] >= 0.99 * c.n, `a frame allocates a fixed, small number of times (${usual[0]} in ${usual[1]} of ${c.n})`);
  check(c.lists.length === 1, `the command list keeps its place and length (${c.lists.length})`);
  check(errors.length === 0, `no page error (${errors.join('; ')})`);
  await browser.close();
}

// The stale-hole check (design 4.5): the step leaves the label of `frames` out on purpose.
{
  const { browser, page, errors } = await open(GPU, present);
  await page.click('#start');
  await sleep(500);
  check(errors.length === 0, `no report while each label is set (${errors.join('; ')})`);
  await page.click('#omit');
  const told = () => errors.some((e) => e.includes('frame loop: `Frame.Out.changed` left out a label: a hole changed from "frames '));
  check(await until(async () => told(), 5000), `a label left out is reported (${errors[0]?.slice(0, 160)})`);
  await browser.close();
}

// The picture mode: the read comes before the pass, so a turn has two submits, and the map of the
// read starts between them (R13).
{
  const { browser, page, errors, text } = await open(GPU, probe);
  await page.click('#picture');
  check(await until(async () => (await text('seen')) === 'center red'), `the picture has the near face at its center (${await text('seen')})`);
  await page.evaluate(() => (window.probe.log = []));
  await sleep(500);
  const log = await page.evaluate(() => window.probe.log.join(' '));
  const split = log.split('turn').filter((s) => s.includes('submit'));
  check(split.length > 3 && split.every((s) => s.trim().startsWith('submit map submit')), `a turn submits its read, maps it, then submits its pass (${split.slice(1, 3).join('|')})`);
  // Each turn dispatches the reader: after the first one, a frame makes no bind group.
  const binds = () => page.evaluate(async () => (await import('./gpu.js')).gpuStats().binds);
  const from = await binds();
  await sleep(500);
  const to = await binds();
  check(to.dispatches > from.dispatches + 3 && to.bind_groups_made === from.bind_groups_made && to.last_bind_groups === 0, `a steady frame makes no bind group (${to.bind_groups_made - from.bind_groups_made} made in ${to.dispatches - from.dispatches} dispatches)`);
  check(errors.length === 0, `no page error (${errors.join('; ')})`);
  await browser.close();
}

// No WebGPU, and no adapter: the page says why.
for (const [what, init, want] of [
  ['no navigator.gpu', () => Object.defineProperty(Navigator.prototype, 'gpu', { get: () => undefined }), 'unsupported: WebGPU: this browser has no navigator.gpu'],
  ['no adapter', () => (GPU.prototype.requestAdapter = async () => null), 'no GPU'],
]) {
  const { browser, page, text } = await open(GPU, init);
  await page.click('#start');
  check(await until(async () => (await text('note')) === want, 10000), `with ${what} the page says "${await text('note')}"`);
  await browser.close();
}

server.close();
console.log(fails ? `cube: ${fails} checks failed` : 'cube: all checks passed');
process.exit(fails ? 1 : 0);
