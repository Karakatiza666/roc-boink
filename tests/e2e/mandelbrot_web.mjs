// The browser spec of examples/mandelbrot (run by scripts/spec-web-gpu.sh), in headless
// Chromium with WebGPU (SwiftShader) and the stand-in canvas context of gpu_present.mjs:
//   node mandelbrot_web.mjs www <www dir> <app.wasm> <twin>   the whole spec
//   node mandelbrot_web.mjs site <dist dir> <twin>            a `boink build` site: open and zoom
// The app opens, zooms, pans and turns the wheel; after each step the pixels are compared twice for the
// view the app shows: with the same view drawn from nothing on the same GPU (mandelbrot_fresh.mjs), and
// with the CPU twin of the kernels (tests/mandelbrot/twin.roc, built as <twin>). During a drag and a wheel turn the old picture moves, and its frames do not wait for the
// levels that fill the new parts; a zoom in and back shows the old picture with no GPU work but the
// frames; after a gesture the pixels
// on the same points go on from their states, also those of a render that the drag stopped. A
// perturbation and a deep view use the worker job, and a pan reuses its orbit. A new
// view during a long render cancels it and frees its buffers. At rest the full look gets more samples of
// each pixel: their mean is that of the twin, and a gesture stops them at once. A resting picture with a
// table is checked against rows solved without it. Without WebGPU the app says so.
// HARDWARE_GPU=1 asks for the Vulkan adapter of the machine in place of SwiftShader. The bounds are the same.
// Exit 1 on a failed check. MUTANT_AIM=<regular expression> (a mutant run): only a failed check whose
// text it matches kills the mutant, and ends the run with exit 3. The run goes on after other
// failures. Exit 4: no check with such a text ran.
import http from 'node:http';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';
import { draw } from './mandelbrot_fresh.mjs';
import { present } from './gpu_present.mjs';

// Playwright writes the stderr of Chromium into this file, for `ended`.
const logs = mkdtempSync(path.join(tmpdir(), 'mandelbrot-'));
process.on('exit', () => rmSync(logs, { recursive: true, force: true }));
process.env.DEBUG = 'pw:browser';
process.env.DEBUG_FILE = path.join(logs, 'browser.log');
const { chromium } = await import(process.env.PW);
const mode = process.argv[2];
const paths = process.argv.slice(3).map((f) => path.resolve(f));
const [dir] = paths;
const wasm = mode === 'www' ? paths[1] : null;
const twin = paths.at(-1);
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
const aim = process.env.MUTANT_AIM ? new RegExp(process.env.MUTANT_AIM) : null;
let fails = 0;
let aimed = 0;
let lastCheck = 'none';
function check(ok, what) {
  lastCheck = what;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (aim?.test(what)) {
    aimed++;
    if (!ok) process.exit(3);
  }
  if (!ok) fails++;
  return ok;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  let file;
  if (mode === 'site') file = !p.includes('..') && path.join(dir, p === '/' ? 'index.html' : p);
  else file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    const bytes = readFileSync(file);
    res.writeHead(200, { 'content-type': TYPES[path.extname(file)] ?? 'text/html', 'cache-control': 'no-store' }).end(bytes);
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

// The wait for a render that does nothing, in ms (`works`). A mutant that stops one waits for all of it: less there.
const LONG = aim ? 30000 : 90000;
const until = async (probe, ms = 30000) => {
  for (const end = Date.now() + ms; Date.now() < end; ) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 30));
  }
  return false;
};

// The peak memory of each process of the browsers (Linux), for `ended`.
const peaks = new Map();
function sample() {
  try {
    const all = new Map();
    for (const pid of readdirSync('/proc').filter((d) => /^\d+$/.test(d))) {
      try {
        all.set(pid, readFileSync(`/proc/${pid}/status`, 'utf8'));
      } catch {}
    }
    const mine = (pid) => pid === String(process.pid) || (all.has(pid) && mine(/^PPid:\s*(\d+)/m.exec(all.get(pid))[1]));
    for (const [pid, status] of all) {
      const kb = /^VmHWM:\s*(\d+)/m.exec(status)?.[1];
      if (!kb || pid === String(process.pid) || !mine(pid)) continue;
      const type = /--type=([a-z-]+)/.exec(readFileSync(`/proc/${pid}/cmdline`, 'utf8'))?.[1] ?? 'browser';
      peaks.set(`${type} ${pid}`, Math.round(kb / 1024));
    }
  } catch {}
}
setInterval(sample, 2000).unref();
const began = Date.now();
let told = false;
// Why a browser ended, once: the first reason is the cause.
function ended(why) {
  if (told) return;
  told = true;
  sample();
  console.log(`mandelbrot ${mode}: ${why} after ${Math.round((Date.now() - began) / 1000)} s; the last check was: ${lastCheck}`);
  console.log(`peak memory in MB: ${[...peaks].map(([name, mb]) => `${name}: ${mb}`).join(', ')}`);
  // Without the noise of D-Bus, the stack frames and the registers.
  let lines = [];
  try {
    lines = readFileSync(process.env.DEBUG_FILE, 'utf8').split('\n').filter((line) => /\[err\]/.test(line) && !/dbus|\[err\] +(#\d|\w+: )/.test(line));
  } catch {}
  console.log(`the last lines of Chromium:\n${lines.slice(-20).join('\n')}`);
}
// `timeout` of spec-web-gpu.sh. Before Playwright, which closes the browser at this signal: the test then
// failed with "browser has been closed".
process.on('SIGTERM', () => {
  ended('stopped by a signal (the time limit of the caller)');
  process.exit(1);
});
// A call that fails, as when the GPU process dies and the page stays.
process.on('uncaughtExceptionMonitor', () => ended('an error ended the test'));

async function open(args, init) {
  const browser = await chromium.launch({ args, env: browserEnv() });
  browser.on('disconnected', () => browser.closing || ended('Chromium ended by itself'));
  const page = await browser.newPage({ viewport: { width: 240, height: 200 } });
  const errors = [];
  page.on('crash', () => ended('the page crashed'));
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  if (init) await page.addInitScript(init);
  await page.goto(url);
  const text = (id) => page.evaluate((id) => document.getElementById(id)?.textContent ?? null, id);
  return { browser, page, errors, text };
}

// `boinkHold = true`: the GPU does not end a dispatch of a step kernel (`boinkHeld` of them so
// far) until it is false again. The other dispatches go on. `boinkDeep`: the dispatches so far of the
// step kernels that need an orbit. `boinkLate`: each answer of the GPU comes so many ms late, as on a
// busy machine. `boinkFrame`: no frame comes sooner than so many ms after the app asks for it, as there. `boinkRuns`: the dispatches so far of the step kernels, and of the others.
// `boinkNext = true`: `boinkHold` from the next `carry` on, so that the first pass of the next render is held.
// `boinkHalf`: the colours so far that read the states or the words that the last step kernel wrote, before a `lay` put them into a level. `boinkLays`: the dispatches of `lay` so far. `boinkWork`: the dispatches so far of all kernels.
function hold() {
  window.boinkLate = 0;
  window.boinkFrame = 0;
  const frame = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = (f) => {
    const asked = performance.now();
    return frame(function next(t) {
      if (performance.now() - asked < window.boinkFrame) frame(next);
      else f(t);
    });
  };
  window.boinkRuns = [0, 0];
  window.boinkHalf = 0;
  window.boinkLays = 0;
  const colour = new WeakSet();
  const lay = new WeakSet();
  // The step kernels with no states, for a band of a tile (`boinkBands`: the dispatches of them so far).
  const band = new WeakSet();
  window.boinkBands = 0;
  const carry = new WeakSet();
  const parts = new WeakMap();
  let states = [];
  window.boinkHeld = 0;
  window.boinkDeep = 0;
  window.boinkWork = 0;
  const step = new WeakSet();
  const orbit = new WeakSet();
  // The pipeline of a pass, of its encoder, then of its command buffer.
  const uses = new WeakMap();
  // Those of the submitted dispatches whose wait has not begun. gpu.js asks for its error scopes
  // between the submit and the wait, and another task may dispatch then: the last pipeline that was
  // set is not always that of the wait. The waits begin in the order of the submits.
  const sent = [];
  const [device, encoder, pass, queue] = [GPUDevice.prototype, GPUCommandEncoder.prototype, GPUComputePassEncoder.prototype, GPUQueue.prototype];
  const [shader, pipeline, begin, finish, set, submit, done] = [device.createShaderModule, device.createComputePipelineAsync, encoder.beginComputePass, encoder.finish, pass.setPipeline, queue.submit, queue.onSubmittedWorkDone];
  device.createShaderModule = function (d) {
    const m = shader.call(this, d);
    if (/mandelbrot\.Math\.(whole_)?(direct|shallow|perturb)\b/.test(d.code)) step.add(m);
    if (/mandelbrot\.Math\.whole_/.test(d.code)) band.add(m);
    if (/mandelbrot\.Math\.(whole_)?(shallow|perturb)\b/.test(d.code)) orbit.add(m);
    if (/mandelbrot\.Math\.colour\b/.test(d.code)) colour.add(m);
    if (/mandelbrot\.Math\.lay\b/.test(d.code)) lay.add(m);
    if (/mandelbrot\.Math\.carry_\w+/.test(d.code)) carry.add(m);
    return m;
  };
  device.createComputePipelineAsync = async function (d) {
    const p = await pipeline.call(this, d);
    if (step.has(d.compute.module)) step.add(p);
    if (band.has(d.compute.module)) band.add(p);
    if (orbit.has(d.compute.module)) orbit.add(p);
    if (colour.has(d.compute.module)) colour.add(p);
    if (lay.has(d.compute.module)) lay.add(p);
    if (carry.has(d.compute.module)) carry.add(p);
    return p;
  };
  const owner = new WeakMap();
  encoder.beginComputePass = function (d) {
    const q = begin.call(this, d);
    owner.set(q, this);
    return q;
  };
  pass.setPipeline = function (p) {
    uses.set(owner.get(this), p);
    window.boinkWork++;
    window.boinkRuns[step.has(p) ? 0 : 1]++;
    if (orbit.has(p)) window.boinkDeep++;
    if (band.has(p)) window.boinkBands++;
    if (lay.has(p)) window.boinkLays++;
    if (carry.has(p) && window.boinkNext) [window.boinkNext, window.boinkHold] = [false, true];
    return set.call(this, p);
  };
  const [group, bind] = [device.createBindGroup, pass.setBindGroup];
  device.createBindGroup = function (d) {
    const g = group.call(this, d);
    parts.set(g, [...d.entries].map((e) => e.resource.buffer).filter(Boolean));
    return g;
  };
  pass.setBindGroup = function (i, g, ...rest) {
    const own = parts.get(g) ?? [];
    const now = uses.get(owner.get(this));
    // The states that a step reads and writes are its last two buffers; a band writes words into its last one.
    if (step.has(now)) states = own.slice(band.has(now) ? -1 : -2);
    else if (lay.has(now)) states = [];
    else if (colour.has(now) && own.some((b) => states.includes(b))) window.boinkHalf++;
    return bind.call(this, i, g, ...rest);
  };
  encoder.finish = function (d) {
    const b = finish.call(this, d);
    if (uses.has(this)) uses.set(b, uses.get(this));
    return b;
  };
  queue.submit = function (list) {
    for (const b of list) if (uses.has(b)) sent.push(uses.get(b));
    return submit.call(this, list);
  };
  queue.onSubmittedWorkDone = async function () {
    const held = step.has(sent.shift()) && window.boinkHold;
    await done.call(this);
    if (held) window.boinkHeld++;
    while (held && window.boinkHold) await new Promise((r) => setTimeout(r, 5));
    if (window.boinkLate) await new Promise((r) => setTimeout(r, window.boinkLate));
  };
}

const { browser, page, errors, text } = await open(['--enable-unsafe-webgpu', ...(process.env.HARDWARE_GPU ? ['--enable-features=Vulkan', '--use-vulkan=native', '--use-angle=vulkan', '--ignore-gpu-blocklist'] : [])], `(${present})(); (${hold})();`);
// For `exact`: a page of its own (a 404), as the GPU of the app's page may be held.
const bare = await browser.newPage();
await bare.goto(`${url}bare`);
console.log(`ADAPTER ${await page.evaluate(async () => Object.values(await navigator.gpu.requestAdapter().then(({ info: { vendor, architecture } }) => ({ vendor, architecture }))).join(' '))}`);

// The view that the app shows: the line of `#shot`, with a ninth word in the full look.
const shot = async () => {
  const line = (await text('shot')).split(' ');
  const [width, height, re, im, m, e, limit, kernel, look] = line;
  return { args: line, full: look === 'full', width: +width, height: +height, re: Number(re), im: Number(im), step: new DataView(new Uint32Array([+m]).buffer).getFloat32(0, true) * 2 ** +e, limit: +limit, kernel };
};
// Until `probe`, or until the app did nothing for LONG ms: no dispatch and no word in the status.
// A busy machine makes a render slow, not wrong.
async function works(probe) {
  let last = '';
  for (let end = Date.now() + LONG; Date.now() < end; ) {
    if (await until(probe, 300)) return true;
    const now = await page.evaluate(() => [window.boinkWork, ...['status', 'timing', 'samples', 'checked'].map((id) => document.getElementById(id)?.textContent)].join());
    if (now !== last) end = Date.now() + LONG;
    last = now;
  }
  return false;
}
const stats = () => page.evaluate(async () => (await import('/gpu.js')).gpuStats());
// Until no task has a buffer: also the work after `done` (the levels, the samples, the check) is over.
const idle = () => works(async () => (await text('message')) === 'done' && (await stats()).task.length === 0);
// Run `act`, then wait for the render of the new view to end.
let shown = '';
async function step(what, act) {
  await act();
  const ok = await works(async () => (await text('shot')) !== shown && (await text('message')) === 'done');
  check(ok, `${what}: a new view is drawn (${await text('message')}, ${await text('method')}, ${await text('orbit')})`);
  shown = await text('shot');
  return shot();
}
// From the moment that the text of `id` starts with `start`, the GPU ends no step.
const holdAt = (id, start) => page.evaluate(([id, start]) => {
  window.boinkHeld = 0;
  const seen = new MutationObserver(() => {
    if (!document.getElementById(id).textContent.startsWith(start)) return;
    window.boinkHold = true;
    seen.disconnect();
  });
  seen.observe(document.getElementById(id), { subtree: true, characterData: true, childList: true });
}, [id, start]);
// The GPU holds the next render after its first pass: it is still on its way, however fast the GPU is.
const holdNext = () => page.evaluate(() => {
  window.boinkHeld = 0;
  let started = false;
  const watch = new MutationObserver(() => {
    const passes = Number(document.getElementById('passes').textContent);
    started ||= passes === 0;
    if (!started || passes < 1) return;
    window.boinkHeld = 0;
    window.boinkHold = true;
    watch.disconnect();
  });
  watch.observe(document.getElementById('status').parentElement, { subtree: true, characterData: true, childList: true });
});
const release = () => page.evaluate(() => (window.boinkHold = false));
// A render of a canvas more than `width` pixels wide has done a pass and is on its way.
const drawing = (width) => works(async () => (process.env.HARDWARE_GPU || (await text('message')) === 'drawing') && Number(await text('passes')) >= 1 && Number((await text('shot')).split(' ')[0]) > width);
// The samples of the picture at rest are all there.
async function smooth(what) {
  let shown = 0;
  const ok = await works(async () => {
    const [n, of] = (await text('samples')).split(' of ').map(Number);
    shown = n;
    return n === of && (await text('rest')) === 'still';
  });
  check(ok && shown >= 2, `${what}: the picture gets more samples (${await text('samples')})`);
}
const canvas = () => page.evaluate(() => window.boinkPixels());
// The CPU twin's output for these words.
const twinned = (args) => execFileSync(twin, args, { maxBuffer: 1 << 28, timeout: 120000 }).toString().trim();
// The canvas against the picture `want` (hex RGBA): the share of the pixels that `want` has (alpha
// not 0), and the share of these that are equal, each channel within 2.
function against(got, want) {
  const byte = (h, i) => parseInt(h.substr(i * 2, 2), 16);
  const total = got.width * got.height;
  if (want.length !== total * 8 || got.hex.length !== total * 8) return { steady: 0, equal: 0 };
  let [has, n] = [0, 0];
  for (let p = 0; p < total; p++) {
    if (byte(want, p * 4 + 3) === 0) continue;
    has++;
    if ([0, 1, 2, 3].every((c) => Math.abs(byte(got.hex, p * 4 + c) - byte(want, p * 4 + c)) <= 2)) n++;
  }
  return { steady: has / total, equal: has ? n / has : 0 };
}
// A mutant run leaves out the slow comparisons that it is not aimed at.
const skips = (what) => aim !== null && !aim.test(what);
const percent = (x) => `${(x * 100).toFixed(2)}%`;
// The kernels are right: the canvas against the CPU twin, which has its reference at the view center and
// runs every iteration. The twin leaves out the pixels whose colour changes when they move by 1/256 of
// a pixel; no two right computations agree on those (a GPU may fuse a product and a sum, another
// reference rounds another way). `least`: the share of pixels that must be left to compare. With
// `samples` the twin takes the reference and the samples of the app.
const pixels = async (what, least, samples = false) => {
  if (skips(`${what}: 0% of the steady pixels equal the CPU twin`)) return true;
  const { steady, equal } = against(await canvas(), twinned(samples ? [...(await text('drawn')).split(' '), 'steady'] : (await shot()).args));
  return check(equal >= 0.9995 && steady >= least, `${what}: ${percent(equal)} of the steady pixels equal the CPU twin (at least 99.95%), and ${percent(steady)} are steady (at least ${percent(least)})`);
};
// What the app kept is right: the canvas, whose pixels went on from older pictures and levels, in many
// passes and up to a limit that rose, against the same view (limit, reference, samples) drawn from
// nothing on the same GPU. Every pixel counts, also the chaotic ones, whose counts change with the iterations
// that a series skips: when the app draws without it (its own check found a picture wrong), so does this.
const exact = async (what) => {
  if (skips(`${what}: 0% of the pixels equal the same view drawn from nothing`)) return true;
  const got = await canvas();
  const { equal } = against(got, (await draw(bare, twinned([...(await text('drawn')).split(' '), ...((await text('method')).includes('no skips') ? ['unskipped'] : []), 'job']), got.width, got.height)).hex);
  return check(equal >= 0.9995, `${what}: ${percent(equal)} of the pixels equal the same view drawn from nothing (at least 99.95%)`);
};
// Of the pixels of `now` whose place `from(x, y)` in `old` is inside it, the share that show it.
const moved = (now, old, from) => {
  let n = 0;
  let all = 0;
  for (let y = 0; y < now.height; y++)
    for (let x = 0; x < now.width; x++) {
      const [a, b] = from(x, y);
      if (a < 0 || b < 0 || a >= old.width || b >= old.height) continue;
      all++;
      if (now.hex.substr((y * now.width + x) * 8, 8) === old.hex.substr((b * old.width + a) * 8, 8)) n++;
    }
  return n / all;
};
// During a gesture: the picture is `old` moved, and no pass ran. The last canvas.
async function preview(what, old, from) {
  let share = 0;
  let now = null;
  await until(async () => (share = moved((now = await canvas()), old, from)) === 1, 5000);
  check(share === 1, `${what}: the canvas shows the old picture moved (${(share * 100).toFixed(2)}% of its pixels)`);
  return now;
}
// The last canvas with something in the strip that a drag to the right by 40 pixels uncovers: the
// frames do not wait for it.
const empty = (c) => {
  let black = 0;
  for (let y = 0; y < c.height; y++) for (let x = 0; x < 40; x++) if (c.hex.substr((y * c.width + x) * 8, 8) === '000000ff') black++;
  return black / (40 * c.height);
};
// A strip comes in bands: the one that is returned stays as it is for 300 ms.
async function filled() {
  let now = null;
  await until(async () => empty((now = await canvas())) < 0.9, 10000);
  await until(async () => {
    const before = now;
    await new Promise((done) => setTimeout(done, 300));
    return (now = await canvas()).hex === before.hex;
  }, 10000);
  return now;
}
// The strip of 40 pixels that a drag to the right uncovers has the picture already, of a coarser level:
// near every pixel of it (in `during`) the final picture has that colour.
async function strip(what, during) {
  const end = await canvas();
  let near = 0;
  let black = 0;
  const at = (c, x, y) => c.hex.substr((y * c.width + x) * 8, 8);
  for (let y = 0; y < end.height; y++)
    for (let x = 0; x < 40; x++) {
      const want = at(during, x, y);
      if (want === '000000ff') black++;
      let hit = false;
      for (let v = Math.max(0, y - 8); v <= Math.min(end.height - 1, y + 8) && !hit; v++) for (let u = Math.max(0, x - 8); u <= x + 8 && !hit; u++) hit = at(end, u, v) === want;
      if (hit) near++;
    }
  const all = 40 * end.height;
  check(near / all > 0.97 && black / all < 0.9, `${what}: the strip it uncovers shows a level of the view (${((100 * near) / all).toFixed(1)}% as near by in the final picture, ${((100 * black) / all).toFixed(1)}% black)`);
}
const median = (xs) => [...xs].sort((a, b) => a - b)[xs.length >> 1];
// The median time between the presents since `from`.
const passTime = async (what, from) => {
  const t = await page.evaluate((from) => window.boinkFrames.slice(from), from);
  const gaps = t.slice(1).map((x, i) => x - t[i]);
  console.log(`TIME ${what}: ${await text('passes')} passes in ${await text('ms')} ms (${await text('timing')}), median ${gaps.length ? median(gaps).toFixed(1) : '-'} ms between presents`);
};
const frameCount = () => page.evaluate(() => window.boinkFrames?.length ?? 0);
// The canvas where the mouse can reach it: a click on a button scrolls the page.
const box = async () => {
  await page.evaluate(() => scrollTo(0, 0));
  return page.locator('#fractal').boundingBox();
};
// A drag by `dx` CSS px with a move every 20 ms, in the page, so that the events have these times.
// The pointer goes up `rest` ms after the last move; `then` follows 3 frames later: 'press' (a click
// of 300 ms where the pointer is) or 'wheel' (a notch out about the middle). A frame moves the view on
// by 50 ms at most, so on a slow machine too most of the inertia is left then.
const flick = (dx, rest = 0, then = null) => page.evaluate(async ([dx, rest, then]) => {
  scrollTo(0, 0);
  const el = document.getElementById('fractal');
  const r = el.getBoundingClientRect();
  const [x, y] = [r.left + r.width / 2, r.top + r.height / 2];
  // `time`: the ms since the press that the event has, whatever the machine took.
  const began = performance.now();
  const fire = (type, at, buttons, time) => {
    const e = new PointerEvent(type, { bubbles: true, cancelable: true, composed: true, pointerId: 1, pointerType: 'mouse', isPrimary: true, button: type === 'pointermove' ? -1 : 0, buttons, clientX: at, clientY: y });
    Object.defineProperty(e, 'timeStamp', { value: began + time });
    el.dispatchEvent(e);
  };
  // A busy wait: a timer would be late by as much as a frame.
  const spin = (ms) => { for (const end = performance.now() + ms; performance.now() < end; ); };
  const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
  fire('pointerdown', x, 1, 0);
  for (let i = 1; i <= 4; i++) {
    spin(20);
    fire('pointermove', x + (dx * i) / 4, 1, 20 * i);
  }
  spin(rest);
  fire('pointerup', x + dx, 0, 80 + rest);
  if (!then) return;
  for (const n = window.boinkFrames.length; window.boinkFrames.length < n + 3; ) await new Promise(requestAnimationFrame);
  if (then === 'wheel') {
    el.dispatchEvent(new WheelEvent('wheel', { bubbles: true, cancelable: true, deltaY: 100, clientX: x, clientY: y }));
    return;
  }
  const pressed = performance.now() - began;
  fire('pointerdown', x + dx, 1, pressed);
  await sleep(300);
  fire('pointerup', x + dx, 0, pressed + 300);
}, [dx, rest, then]);
// `during` runs with the button still down, and the pointer rests before it goes up.
async function drag(dx, dy, during) {
  const b = await box();
  const [x, y] = [b.x + b.width / 2, b.y + b.height / 2];
  await page.mouse.move(x, y);
  await page.mouse.down();
  await page.mouse.move(x + dx, y + dy, { steps: 4 });
  await during?.();
  await page.waitForTimeout(120);
  await page.mouse.up();
}

// Open: the whole set with the F32 kernel.
let n = await frameCount();
const home = await step('open', async () => {});
check((await text('method')) === 'F32' && (await text('orbit')) === 'no orbit' && home.kernel === 'direct' && home.re === -0.5 && home.im === 0, `the home view (${home.width}x${home.height}, ${home.limit} iterations)`);
await passTime('home, F32', n);
check(home.full, 'the app opens in the full look');
await smooth('open');
await exact('open, samples');
await pixels('open, samples', 0.94, true);
// The mean is another picture than one sample, at the boundary of the set.
{
  const { equal } = against(await canvas(), twinned([...home.args, ...(await text('drawn')).split(' ').slice(9, 11)]));
  check(equal < 0.97, `the samples change the picture (${percent(equal)} of the pixels as with one)`);
}

// The switch to the plain picture: each pixel is the colour of its own count. The checks of the
// gestures below compare pixels of moved pictures, which only the plain one keeps.
const press = () => step('the look switch', () => page.click('#plain'));
if (mode === 'www') {
  const full = await canvas();
  const plain = await press();
  const share = moved(await canvas(), full, (x, y) => [x, y]);
  check(!plain.full && share < 0.8, `the plain picture is another one (${(share * 100).toFixed(2)}% of its pixels as in the full look)`);
  check((await page.getAttribute('#plain', 'aria-pressed')) === 'true' && /^(99|100)% of the pixels go on$/.test(await text('kept')), `the switch is pressed and every state goes on (${await text('kept')})`);
  await page.waitForTimeout(300);
  check((await text('samples')) === '1 of 1', `the plain picture has one sample (${await text('samples')})`);
  await exact('plain');
  await pixels('plain', 0.97);
}

// A zoom step: half the pixel size, the same center.
const near = await step('zoom in', () => page.click('#in'));
check(Math.abs(near.step / home.step - 0.5) < 1e-6 && near.re === home.re && near.im === home.im, `zoom in halves the pixel size (${home.step} to ${near.step})`);
// (The site is still in the full look, with its samples.)
if (near.full) await smooth('zoom in');
await exact('zoom in');
await pixels('zoom in', near.full ? 0.9 : 0.94, near.full);

if (mode === 'www') {
  // A drag to the right: the center moves left by the same number of pixels.
  let old = await canvas();
  const passes = await text('passes');
  let during = null;
  const panned = await step('pan', () => drag(40, 0, async () => {
    during = await preview('during the drag', old, (x, y) => [x - 40, y]);
    await page.waitForTimeout(400);
    during = await filled();
    check((await text('passes')) === passes && (await text('shot')) === shown && (await text('message')) === 'moving', `no pass runs before the drag ends (${await text('message')})`);
  }));
  await strip('during the drag', during);
  // All but the strip, and what the levels have of that.
  const stays = Number(/(\d+)% of the pixels/.exec(await text('kept'))?.[1] ?? 0);
  check(stays >= Math.round((1 - 40 / near.width) * 100), `the pan keeps what it can (${await text('kept')})`);
  await exact('pan');
  check(Math.abs((near.re - panned.re) / near.step - 40) < 0.5 && Math.abs(panned.im - near.im) < near.step / 2, `a drag of 40 px moves the center by ${((near.re - panned.re) / near.step).toFixed(2)} pixels`);
  await pixels('pan', 0.95);

  // The wheel zooms about the pointer: the point under it stays.
  const b = await box();
  await page.mouse.move(b.x + b.width / 4, b.y + b.height / 4);
  const under = (s) => [s.re - (s.width / 4) * s.step, s.im + (s.height / 4) * s.step];
  n = await frameCount();
  await page.evaluate(() => {
    window.turn = {};
    addEventListener('wheel', () => (window.turn.from = performance.now()), { capture: true, once: true });
    const seen = new MutationObserver(() => {
      if (document.getElementById('message').textContent !== 'drawing') return;
      window.turn.took = performance.now() - window.turn.from;
      seen.disconnect();
    });
    seen.observe(document.getElementById('status'), { subtree: true, characterData: true, childList: true });
  });
  const wheeled = await step('wheel', () => page.mouse.wheel(0, -100));
  const glide = (await frameCount()) - n;
  check(glide >= 5, `the wheel glides: ${glide} frames for a notch`);
  // A notch is 0.5 to go, which falls by e every 170 ms down to 0.01: 665 ms, and 100 ms of rest
  // before the render.
  const took = await page.evaluate(() => window.turn.took ?? 0);
  check(took >= 600 && took < 5000, `the render starts when the glide is over (${took.toFixed(0)} ms after the notch)`);
  await exact('wheel');
  const [a0, a1] = [under(panned), under(wheeled)];
  check(Math.abs(wheeled.step / panned.step - Math.SQRT1_2) < 1e-5 && Math.abs(a0[0] - a1[0]) < panned.step && Math.abs(a0[1] - a1[1]) < panned.step, `the wheel zooms about the pointer (${JSON.stringify(a0)} and ${JSON.stringify(a1)})`);
  await pixels('wheel', 0.95);

  // Notches while the view still glides: the view goes on moving, no pass runs before it rests,
  // and it ends where all of them lead.
  {
    const passed = await page.evaluate(() => {
      window.seen = [];
      const tell = () => window.seen.push([document.getElementById('message').textContent, document.getElementById('shot').textContent]);
      window.watching = new MutationObserver(tell);
      window.watching.observe(document.getElementById('status').parentElement, { subtree: true, characterData: true, childList: true });
      return document.getElementById('shot').textContent;
    });
    n = await frameCount();
    const zoomed = await step('wheel, six notches', async () => {
      for (let i = 0; i < 6; i++) {
        await page.mouse.wheel(0, -100);
        await page.waitForTimeout(40);
      }
      await until(async () => (await text('message')) !== 'done', 5000);
    });
    const seen = await page.evaluate(() => (window.watching.disconnect(), window.seen));
    const shots = [...new Set(seen.map(([, shot]) => shot))].filter((s) => s !== passed);
    const frames = (await frameCount()) - n;
    check(shots.length === 1 && frames >= 6 && Math.abs(zoomed.step / wheeled.step - 0.125) < 1e-5, `six notches are one gesture and zoom by 8 (${shots.length} renders, ${frames} frames, ${(wheeled.step / zoomed.step).toFixed(3)})`);
    await exact('wheel, six notches');
  }

  // Inertia: the view goes on after a drag that is let go while it moves, 40 CSS px at 0.5 px/ms
  // some 100 px more, and then renders once. Not after a rest; a press or a wheel turn stops it.
  {
    const went = async (what, act) => {
      const from = await shot();
      await page.evaluate(() => {
        window.seen = [];
        window.watching = new MutationObserver(() => window.seen.push(document.getElementById('shot').textContent));
        window.watching.observe(document.getElementById('status').parentElement, { subtree: true, characterData: true, childList: true });
      });
      const before = shown;
      const to = await step(what, act);
      const renders = new Set(await page.evaluate(() => (window.watching.disconnect(), window.seen)));
      renders.delete(before);
      return { px: (from.re - to.re) / from.step, renders: renders.size };
    };
    const rested = await went('a drag that rests', () => flick(40, 150));
    check(Math.abs(rested.px - 40) < 0.5, `a pointer that rested gives no inertia (${rested.px.toFixed(2)} pixels for 40)`);
    const flung = await went('a drag that is let go', () => flick(40));
    check(flung.px > 100 && flung.px < 200 && flung.renders === 1, `the view goes on after the release, and renders when it rests (${flung.px.toFixed(2)} pixels for 40, ${flung.renders} renders)`);
    await exact('inertia');
    const caught = await went('a press during the inertia', () => flick(40, 0, 'press'));
    check(caught.px > 40 && caught.px < 40 + 0.75 * (flung.px - 40), `a press stops the inertia (${caught.px.toFixed(2)} pixels, ${flung.px.toFixed(2)} without one)`);
    await exact('caught inertia');
    const turned = await went('a wheel turn during the inertia', () => flick(40, 0, 'wheel'));
    check(turned.px > 40 && turned.px < 40 + 0.75 * (flung.px - 40), `a wheel turn stops the inertia (${turned.px.toFixed(2)} pixels, ${flung.px.toFixed(2)} without one)`);
  }

  // Perturbation: a reference orbit from the worker job; a pan and a zoom reuse it.
  n = await frameCount();
  await step('sea horses', () => page.click('#seahorse'));
  check((await text('method')) === 'perturbation' && (await text('orbit')) === 'new orbit', `the sea horses take perturbation and a new orbit (${await text('method')}, ${await text('orbit')})`);
  check((await text('kept')) === 'nothing kept' && Number(await text('passes')) >= 1, `a jump keeps nothing (${await text('kept')}, ${await text('passes')} passes)`);
  check(/^orbit \d+ ms, iterate \d+ ms \(the last pass: [1-9]\d* turns, 0 pixels left\), count \d+ ms, show \d+ ms, other \d+ ms$/.test(await text('timing')), `the status says where the time went (${await text('timing')})`);
  await passTime('sea horses, perturbation', n);
  await exact('sea horses');
  await pixels('sea horses', 0.83);
  // In by 2 octaves and back, while the GPU ends no step: the levels have the old picture, and the
  // glide ends on its pixels.
  {
    const start = await shot();
    old = await canvas();
    const notches = async (dy, x = 1 / 4, y = 1 / 3) => {
      const b = await box();
      await page.mouse.move(b.x + b.width * x, b.y + b.height * y);
      for (let i = 0; i < 4; i++) {
        await page.mouse.wheel(0, dy);
        await page.waitForTimeout(60);
      }
    };
    // Finer pixels come while the view still moves, also where each answer of the GPU is late: a piece of a level in at
    // least every second frame, or the final pixels are there already when the render begins, right after the glide. The old
    // picture alone gives 22% of them: where the machine shows only a few frames, two pieces would be enough without that.
    const early = (interval) => page.evaluate((interval) => {
      window.early = null;
      window.boinkRuns = [0, 0];
      window.boinkHalf = 0;
      window.boinkLate = 15;
      window.boinkFrame = interval;
      const message = document.getElementById('message');
      const seen = new MutationObserver(() => {
        if (message.textContent !== 'drawing') return;
        seen.disconnect();
        window.boinkLate = 0;
        window.boinkFrame = 0;
        window.early = { half: window.boinkHalf, runs: [...window.boinkRuns], canvas: window.boinkPixels() };
      });
      seen.observe(message, { subtree: true, characterData: true, childList: true });
    }, interval);
    // The first frame after a rest comes at once on any machine, and one quick frame is enough for a build that draws no level when
    // frames are slow: it then had time for a whole tile before the next one.
    await early(25);
    await step('wheel in by 2 octaves', () => notches(-100));
    const seen = await page.evaluate(async () => window.early && { runs: window.early.runs, canvas: await window.early.canvas });
    const share = seen ? moved(seen.canvas, await canvas(), (x, y) => [x, y]) : 0;
    const [pieces, others] = seen?.runs ?? [0, 0];
    check(share >= 0.8 || (share > 0.3 && pieces > 0 && pieces * 2 >= others), `finer pixels come during a zoom in on a busy machine (${pieces} pieces beside ${others} other dispatches, ${percent(share)} of the pixels are final when it ends)`);
    await page.waitForTimeout(500);
    await page.evaluate(() => ((window.boinkHeld = 0), (window.boinkHold = true)));
    await step('wheel back', async () => {
      await notches(100);
      await preview('the way back, with no step done', old, (x, y) => [x, y]);
      await page.evaluate(() => (window.boinkHold = false));
    });
    const end = await shot();
    check(end.args.slice(0, 7).join() === start.args.slice(0, 7).join(), `the glide ends on the pixels of the old view (${end.args.slice(2, 6).join(' ')})`);
    check(/^the finished ones of (99|100)% of the pixels stay$/.test(await text('kept')), `the old view is kept whole (${await text('kept')})`);
    await exact('wheel in and back');
    // A way in with frames as quick as the machine has them: some come between two bands of a tile. It is to another place, as the
    // levels of the first one are still there.
    if (!skips('a frame shows what is finished of a tile that is being drawn')) {
      await early(0);
      await step('wheel in with quick frames', () => notches(-100, 3 / 4, 2 / 3));
      const half = await page.evaluate(() => window.early?.half ?? 0);
      check(half > 0, `a frame shows what is finished of a tile that is being drawn (${half} frames)`);
      await step('wheel back after quick frames', () => notches(100, 3 / 4, 2 / 3));
    }
  }
  old = await canvas();
  await step('pan with the orbit', () => drag(40, 0, async () => {
    await preview('during the drag with the orbit', old, (x, y) => [x - 40, y]);
    during = await filled();
  }));
  await strip('during the drag with the orbit', during);
  check((await text('orbit')) === 'orbit reused', `a pan reuses the orbit (${await text('orbit')})`);
  await pixels('pan with the orbit', 0.73);
  await exact('pan with the orbit');
  // A GPU that does not end a tile of a level: the frames go on without it.
  old = await canvas();
  // Two bands of the tile are on their way at a time, or up to four short ones, as on a slow GPU (`Explorer.enough`). The render
  // still draws levels after `done`: with one of those held too there were more.
  check(await idle(), 'the render before the slow level is over');
  await page.evaluate(() => ((window.boinkHeld = 0), (window.boinkHold = true)));
  await step('pan with a slow level', () => drag(-240, 0, async () => {
    const b = await box();
    check(await until(() => page.evaluate(() => window.boinkHeld > 0), 10000), 'a tile of a level is on its way');
    const from = await frameCount();
    for (let i = 1; i <= 6; i++) {
      const n = await frameCount();
      await page.mouse.move(b.x + b.width / 2 - 240 + i * 40, b.y + b.height / 2);
      if (!(await until(async () => (await frameCount()) > n, 3000))) break;
    }
    const [frames, held] = [(await frameCount()) - from, await page.evaluate(() => window.boinkHeld)];
    check(frames >= 6 && held >= 2 && held <= 4, `the frames of a drag do not wait for the levels (${frames} frames for 6 moves, ${held} dispatches held)`);
    await page.mouse.move(b.x + b.width / 2 + 40, b.y + b.height / 2);
    await preview('with a slow level', old, (x, y) => [x - 40, y]);
    await page.evaluate(() => (window.boinkHold = false));
    check(empty(await filled()) < 0.9, 'the level comes when the GPU ends it');
  }));
  await step('zoom with the orbit', () => page.click('#in'));
  check((await text('orbit')) === 'orbit reused', `a zoom step reuses the orbit (${await text('orbit')})`);
  // A third of this view is chaotic: a pixel spans over 1000 counts there.
  await pixels('zoom with the orbit', 0.62);
  await exact('zoom with the orbit');
  await step('zoom out with the orbit', () => page.click('#out'));
  check((await text('orbit')) === 'orbit reused', `a zoom step out reuses the orbit (${await text('orbit')})`);
  await pixels('zoom out with the orbit', 0.65);
  await exact('zoom out with the orbit');
  // The full look with a reference orbit: the light and the glow come from the neighbours of
  // each pixel, so one chaotic pixel moves five.
  {
    // First the picture alone: the GPU holds the samples.
    await holdAt('message', 'done');
    const lit = await press();
    check(lit.full && (await text('samples')) === '1 of 16', `the full look again, with one sample (${await text('samples')})`);
    await exact('the full look, one sample');
    await pixels('the full look, one sample', 0.69);
    await page.evaluate(() => (window.boinkHold = false));
    await smooth('the full look with the orbit');
    await exact('the full look with the orbit');
    await press();
    // A GPU that does not end a sample: the frames of a wheel turn do not wait for it, no sample comes
    // after the turn began, and the buffers of the samples are freed.
    await holdAt('samples', '2 of');
    await press();
    check(await until(() => page.evaluate(() => window.boinkHeld > 0), 30000), `a sample is held (${await text('samples')})`);
    const from = await frameCount();
    await step('a wheel turn during the samples', async () => {
      await page.evaluate(async () => {
        const { gpuStats } = await import('/gpu.js');
        const held = gpuStats().task;
        window.freed = null;
        window.first = null;
        window.mixed = 0;
        new MutationObserver(() => {
          if (/^(4|8|16) of/.test(document.getElementById('samples').textContent) && document.getElementById('message').textContent === 'moving') window.mixed++;
        }).observe(document.getElementById('samples'), { subtree: true, characterData: true, childList: true });
        const t = performance.now();
        const n = window.boinkFrames.length;
        const look = () => (window.boinkFrames.length > n ? (window.first = window.boinkFrames[n] - t) : setTimeout(look, 1));
        look();
        const el = document.getElementById('fractal');
        const r = el.getBoundingClientRect();
        el.dispatchEvent(new WheelEvent('wheel', { bubbles: true, cancelable: true, deltaY: -100, clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 }));
        // The end of the glide cancels the samples too. That is 14 frames later at least, as a frame
        // moves the view on by 50 ms at most; the turn itself has to do it.
        const watch = () => {
          const stay = gpuStats().task.filter((id) => held.includes(id)).length;
          const frames = window.boinkFrames.length - n;
          if (stay === 0 || frames >= 10) window.freed = { held: held.length, stay, frames };
          else setTimeout(watch, 1);
        };
        watch();
      });
      check(await until(async () => (await frameCount()) >= from + 5, 5000), `the frames of a wheel turn do not wait for a sample (${(await frameCount()) - from} frames, the first after ${(await page.evaluate(() => window.first))?.toFixed(0)} ms)`);
      await until(() => page.evaluate(() => window.freed !== null));
      const freed = await page.evaluate(() => window.freed);
      check(freed?.held > 0 && freed.stay === 0 && freed.frames < 10, `the turn frees the buffers of the samples, with the GPU still at one (${JSON.stringify(freed)})`);
      // Free again, while the view still glides: two more samples would be there soon.
      await page.evaluate(() => (window.boinkHold = false));
      await until(async () => (await text('message')) === 'drawing' || !(await text('samples')).startsWith('2 of'), 5000);
      check((await page.evaluate(() => window.mixed)) === 0, 'no sample is shown after the turn began');
    });
    await smooth('after the wheel turn');
    await exact('samples after a wheel turn');
    const left = (await stats()).task;
    check(await idle(), `the samples leave no buffer behind (${JSON.stringify(left)})`);
    await page.click('#seahorse');
    await until(async () => (await text('message')) === 'done', 30000);
    await press();
  }

  // Deep: floatexp and the approximation table.
  n = await frameCount();
  const deep = await step('deep', () => page.click('#deep'));
  check((await text('method')) === 'perturbation with the approximation table' && (await text('depth')) === '1e30' && deep.limit > 4000, `the deep view takes the table (${await text('method')}, ${await text('depth')}, ${deep.limit})`);
  await passTime('deep, table', n);
  await pixels('deep', 0.99);
  // At rest three rows are solved again without the table (`mandelbrot.Check`): none differs here.
  await works(async () => (await text('checked')) !== '');
  const found = /^(\d+) of (\d+) steady pixels differ$/.exec(await text('checked'));
  check(found && Number(found[1]) === 0 && Number(found[2]) >= 3 * deep.width * 0.99, `the check of the deep view finds the table sound (${await text('checked')}, ${deep.width} wide)`);
  await step('deep pan', () => drag(40, 0));
  check((await text('orbit')) === 'orbit reused', `a deep pan reuses the orbit and the table (${await text('orbit')})`);
  await pixels('deep pan', 0.99);

  // Renders that stop on the way. Most pixels of this view are inside the set and take all 20000 turns, so the canvas is
  // small: a pass has more turns there, and a render still takes several.
  await page.click('#seahorse');
  await works(async () => (await text('message')) === 'done' && (await text('method')) === 'perturbation');
  // A drag there and back stops the render on the way; it goes on from the pass it had reached, so
  // its first pass finishes pixels: from nothing, that pass would finish none of those that were left.
  await page.evaluate(() => {
    window.lefts = [];
    new MutationObserver(() => {
      const at = [Number(document.getElementById('passes').textContent), Number(/(\d+) pixels left/.exec(document.getElementById('timing').textContent)[1])];
      window.lefts.push(at);
    }).observe(document.getElementById('status').parentElement, { subtree: true, characterData: true, childList: true });
  });
  await holdNext();
  await page.setViewportSize({ width: 360, height: 300 });
  check(await drawing(250), `a resize renders again (${await text('shot').then((s) => s.split(' ').slice(0, 2).join('x'))})`);
  check(await works(() => page.evaluate(() => window.lefts.some(([, left]) => left > 0))), 'the render is on its way');
  await drag(9, 0, async () => {
    const b = await box();
    await page.mouse.move(b.x + b.width / 2, b.y + b.height / 2);
    await release();
  });
  check(await works(async () => (await text('message')) === 'done'), 'the render goes on after the drag');
  const lefts = await page.evaluate(() => window.lefts);
  // The render that goes on starts at pass 0.
  const again = lefts.findLastIndex(([pass]) => pass === 0);
  const was = lefts.slice(0, Math.max(again, 0)).findLast(([pass]) => pass > 0)?.[1] ?? 0;
  const goes = lefts.slice(again).find(([pass]) => pass > 0)?.[1] ?? 0;
  check((await text('kept')) === '100% of the pixels go on' && (process.env.HARDWARE_GPU || goes < was), `after a drag there and back every pixel goes on (${await text('kept')}, unfinished ${was}, then ${goes} after a pass)`);
  await exact('resumed');
  // A press stops the render, so that a drag has the GPU; with no drag it goes on.
  check(await idle(), 'the render before the one that a press stops is over');
  await holdNext();
  await page.setViewportSize({ width: 380, height: 310 });
  check(await drawing(310), 'the render that a press stops is on its way');
  await page.mouse.down();
  await page.waitForTimeout(100);
  await release();
  await page.mouse.up();
  check(await works(async () => (await text('message')) === 'done' && / 0 pixels left/.test(await text('timing'))), `the render goes on after a click (${await text('message')}, ${await text('timing')})`);
  await exact('after a click');
  // A drag there and back stops a render that has finished no pixel. What the picture shows then are coarse
  // pixels of a level, near the points and not on them: none of them may get into another level as its own, as
  // the next render takes the pixels of a level as they are.
  check(await idle(), 'the render before the one that a drag stops is over');
  await page.evaluate(() => ((window.boinkHeld = 0), (window.boinkNext = true)));
  await page.setViewportSize({ width: 370, height: 305 });
  check(await until(() => page.evaluate(() => window.boinkHeld > 0), 60000), 'the first pass of a render is held');
  await drag(9, 0, async () => {
    // The first tile is held until the pointer is there: a strip of a coarse level. The levels with the pixels of
    // the view and of the one a step out come after it, from what there is or as tiles: two `lay` for the strips at
    // most, so the fourth is of those. Then the way back.
    check(await until(() => page.evaluate(() => window.boinkHeld > 1), 60000), 'a tile of the drag is held');
    const lays = await page.evaluate(() => ((window.boinkHold = false), window.boinkLays));
    check(await works(() => page.evaluate((lays) => window.boinkLays >= lays + 4, lays)), 'the levels of the drag get pixels');
    const b = await box();
    await page.mouse.move(b.x + b.width / 2, b.y + b.height / 2);
  });
  check(await works(async () => (await text('message')) === 'done' && / 0 pixels left/.test(await text('timing'))), `the render goes on after a drag that stopped it at its start (${await text('message')}, ${await text('timing')})`);
  await exact('stopped at the start');
  // The app checks its picture too, and draws a wrong one again with no skips: that would hide it here.
  check((await idle()) && (await text('method')) === 'perturbation', `the app finds no wrong pixel in its pictures (${await text('method')}, ${await text('checked')})`);
  n = await frameCount();
  // A new view during a long render (a large canvas): the old passes stop and their buffers are freed, and the picture that
  // stays is the new view's. The GPU holds the render, so that it is still on its way when the new view comes.
  await holdNext();
  await page.setViewportSize({ width: 1200, height: 900 });
  check(await until(async () => (process.env.HARDWARE_GPU || (await text('message')) === 'drawing') && Number(await text('passes')) >= 1 && Number((await text('shot')).split(' ')[0]) > 1100), `a larger size renders again (${await text('shot').then((s) => s.split(' ').slice(0, 2).join('x'))})`);
  check(await until(() => page.evaluate(() => window.boinkHeld > 0), 60000), 'a pass of the large render is held');
  const held = (await stats()).task;
  if (!process.env.HARDWARE_GPU) check(held.length > 0, `the long render holds Task buffers (${held.length})`);
  await passTime('sea horses, large', n);
  shown = await text('shot');
  const deepRuns = () => page.evaluate(() => window.boinkDeep);
  const ran = await deepRuns();
  // Of the held render's buffers: the new view has Task buffers of its own.
  const stay = async () => (await stats()).task.filter((id) => held.includes(id));
  await step('a new view during it', async () => {
    await page.click('#home');
    // The GPU holds the old pass until the end of this check: only a cancel that does not wait for it
    // frees them, also when a busy machine takes seconds for it.
    check(await until(async () => (await stay()).length === 0, 15000), `the old buffers are freed at once (${JSON.stringify(await stay())} of ${JSON.stringify(held)})`);
    await page.evaluate(() => (window.boinkHold = false));
  });
  const last = await text('passes');
  // The new render goes on after `done` (the levels at rest), and keeps its buffers until it ends.
  check(await works(async () => (await stats()).task.length === 0), `the new view leaves no buffer behind (${JSON.stringify((await stats()).task)})`);
  await page.waitForTimeout(1500);
  // The status line alone does not tell: a short old render may end before the new one.
  const more = (await deepRuns()) - ran;
  check(more === 0 && (await text('passes')) === last && (await text('method')) === 'F32', `no pass of the old view comes after (${more} passes, ${last} then ${await text('passes')}, ${await text('method')})`);
  await exact('after the cancel');
  await pixels('after the cancel', 0.98);
}
check(errors.length === 0, `no console error (${JSON.stringify(errors.slice(0, 3))})`);
browser.closing = true;
await browser.close();

// Without WebGPU: no adapter (no flag), then no navigator.gpu at all.
if (mode === 'www') {
  for (const [what, args, init, want] of [
    ['no adapter', [], null, /no GPU adapter/],
    ['no navigator.gpu', ['--enable-unsafe-webgpu'], () => delete Navigator.prototype.gpu, /cannot draw on the GPU/],
  ]) {
    const { browser, text, errors } = await open(args, init);
    check(await until(async () => want.test(await text('message'))), `${what}: the app says so ("${await text('message')}")`);
    check((await text('passes')) === '0' && errors.length === 0, `${what}: no pass, no console error (${JSON.stringify(errors.slice(0, 3))})`);
    browser.closing = true;
    await browser.close();
  }
}

server.close();
if (aim) {
  console.log(aimed ? `mandelbrot ${mode}: the ${aimed} checks aimed at the mutant passed, ${fails} others failed` : `mandelbrot ${mode}: no check with the text /${aim.source}/ ran`);
  process.exit(aimed ? 0 : 4);
}
console.log(fails ? `mandelbrot ${mode}: ${fails} check(s) failed` : `mandelbrot ${mode}: all checks passed`);
process.exit(fails ? 1 : 0);
