// The bind group cache, the direct writes and the frame loop of the web GPU host (perf-010 W3) in
// headless Chromium with WebGPU (SwiftShader), run by scripts/spec-web-gpu.sh:
//   node binds_web.mjs <www dir> <check app.wasm> <release app.wasm>   (both tests/spec/gpu_frame.roc)
// The first page has no app: it calls the handler of gpu.js with command lists made here. The
// others run the frame loop of the app on a check build and on a release build.
// Exit 1 on a failed check. GPU_FAST=1 (a mutant run): stop at the first one.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';
import { present } from './gpu_present.mjs';

const { chromium } = await import(process.env.PW);
const [dir, checked, release] = process.argv.slice(2, 5).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok && process.env.GPU_FAST) process.exit(1);
  if (!ok) fails++;
  return ok;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  if (p === '/unit') return res.writeHead(200, { 'content-type': 'text/html' }).end('<!doctype html><div id="root"><canvas data-gpu="board" style="width: 64px; height: 64px"></canvas></div>');
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? server.wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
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
    await sleep(50);
  }
  return false;
};

// An init script: the options of each adapter request, the upload copies, and the calls of the
// `frame` export (`turns`, and `asks` of a woken idle loop).
function probe() {
  const p = (window.probe = { adapters: [], copies: 0, turns: 0, asks: 0, told: 0, scopes: 0 });
  const push = GPUDevice.prototype.pushErrorScope;
  GPUDevice.prototype.pushErrorScope = function (f) {
    p.scopes++;
    return push.call(this, f);
  };
  const request = GPU.prototype.requestAdapter;
  GPU.prototype.requestAdapter = function (o) {
    p.adapters.push(o?.powerPreference ?? '');
    return request.call(this, o);
  };
  const copy = GPUCommandEncoder.prototype.copyBufferToBuffer;
  GPUCommandEncoder.prototype.copyBufferToBuffer = function (...a) {
    // The upload buffer has both copy usages; a slab of reads is mapped.
    if (a[0].usage === (GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST)) p.copies++;
    return copy.apply(this, a);
  };
  const real = WebAssembly.instantiate;
  WebAssembly.instantiate = async (m, imports) => {
    const r = await real(m, imports);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const x = r.exports;
    const frame = (v) => {
      if (v === 1) p.asks++;
      if (v > 1) {
        p.turns++;
        // The events list of the turn: `CommandInvalid` (0x8001) of command 0xFFFFFFFF is an
        // error of the device.
        const [, , at, len] = new Uint32Array(x.memory.buffer, v, 4);
        const w = len ? new Uint32Array(x.memory.buffer.slice(at, at + len)) : [];
        for (let i = 1; i < w.length && w[i] >>> 16; i += w[i] >>> 16) if ((w[i] & 0xffff) === 0x8001 && w[i + 1] === 0xffffffff) p.told++;
      }
      return x.frame(v);
    };
    return { exports: { ...x, frame } };
  };
}

// An init script: every bind group of a dispatch is made with no entries, an error of the device.
function broken() {
  const make = GPUDevice.prototype.createBindGroup;
  GPUDevice.prototype.createBindGroup = function (d) {
    return make.call(this, { layout: d.layout, entries: [] });
  };
}

async function open(at, ...inits) {
  const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
  const page = await browser.newPage({ viewport: { width: 320, height: 420 } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  for (const init of inits) await page.addInitScript(init);
  await page.goto(at);
  return { browser, page, errors };
}

// The handler of gpu.js with no app: the cache over task lists (kind 136).
{
  server.wasm = checked;
  const { browser, page, errors } = await open(`${url}unit`, present, probe);
  const r = await page.evaluate(async () => {
    const { gpu, gpuStats } = await import('/gpu.js');
    const call = gpu(null, '', document.getElementById('root'), null, null, (n) => import(`/${n}.js`));
    const task = { scopes: [{ conns: [] }] };
    const text = (t) => new TextEncoder().encode(t);
    const ask = (k, num, t = '', body = new Uint8Array()) => call(k, num, t, body, task, new AbortController());
    const made = async (k, num, t, body) => {
      const a = await ask(k, num, t, body);
      if (a[0] !== 200) throw new Error(`kind ${k}: ${a[0]} ${a[1]}`);
      return a[3];
    };
    const list = (...records) => new Uint8Array(new Uint32Array([1, ...records.flatMap(([op, ...args]) => [op | ((args.length + 1) << 16), ...args])]).buffer);
    const write = (b, v) => [0x0201, b, 0, 0, 4, v];
    const read = (b) => [0x0208, b, 0, 0, 4, 1, 0, 0];
    const dispatch = (p, ...ids) => [0x0203, p, 1, ids.length, ...ids];
    // The window at `off` of 4 bytes.
    const window_ = (p, b, off) => [0x0205, p, 1, 1, 1, 1, b, off, 0, 4, 0];
    const stats = () => gpuStats().binds;
    // Run a list: [status, the value of its read, groups made, upload copies].
    const run = async (body) => {
      const [before, copies] = [stats().bind_groups_made, window.probe.copies];
      const [status, why, bytes] = await ask(136, 0, '', body);
      const words = status === 200 ? new Uint32Array(bytes.slice().buffer) : [];
      return { status, why, value: words[9], made: stats().bind_groups_made - before, lastMade: stats().last_bind_groups, copies: window.probe.copies - copies };
    };
    await made(120, 0);
    const double = await made(121, 1, '@group(0) @binding(0) var<storage, read_write> v : array<u32>;\n@compute @workgroup_size(1) fn main() { v[0] = v[0] * 2u; }', text('main\n1\n0 rw 4\n'));
    const paint = await made(121, 1, '@group(0) @binding(0) var t : texture_storage_2d<rgba8unorm, write>;\n@compute @workgroup_size(1) fn main() { textureStore(t, vec2u(0, 0), vec4f(1)); }', text('main\n1\n0 s 0\n'));
    const b = await made(123, 16, '1\tapp');
    const out = {};
    out.first = await run(list(write(b, 3), dispatch(double, b), read(b)));
    out.second = await run(list(write(b, 4), dispatch(double, b), read(b)));
    // A write after a use of the same submit goes by the upload buffer, in its place.
    out.ordered = await run(list(write(b, 1), dispatch(double, b), write(b, 10), dispatch(double, b), read(b)));
    await ask(127, b);
    out.freed = await run(list(write(b, 1), dispatch(double, b), read(b)));
    // `cached_groups` is of the end of a list: one with no dispatch.
    await run(list());
    out.freed.cached = stats().cached_groups;

    // A write of a texture that nothing used yet: straight to it, with rows of 12 bytes, at (1, 1).
    const texture = await made(131, 4 * 2 ** 32 + 4, 'Rgba8\t17\t1\tapp\tD2\t1\t1\t1\tFalse', new Uint8Array(0));
    const load = await made(121, 1, '@group(0) @binding(0) var t : texture_2d<f32>;\n@group(0) @binding(1) var<storage, read_write> o : array<u32>;\n@compute @workgroup_size(1) fn main() { o[0] = pack4x8unorm(textureLoad(t, vec2u(2, 2), 0)); }', text('main\n1\n0 s 0\n1 rw 4\n'));
    const texel = await made(123, 16, '1\tapp');
    out.texture = await run(list([0x0202, texture, 1, 1, 2, 2, 12, 20, 0, 0, 0x01010101, 0x02020202, 0x99999999, 0x03030303, 0x04040404], dispatch(load, texture, texel), read(texel)));
    await ask(127, texel);
    await ask(127, texture);

    // A buffer of the task's scope leaves the cache with it.
    const mine = await made(123, 16, '1\ttask');
    await run(list(dispatch(double, mine)));
    const held = stats().cached_groups;
    for (const end of task.scopes[0].conns.splice(0)) end();
    await run(list());
    out.scope = [held, stats().cached_groups];

    // A remade surface texture: a new generation, a new view and group, no error.
    const surface = await made(128, 0, 'board');
    await run(list(dispatch(paint, surface)));
    out.still = await run(list(dispatch(paint, surface)));
    document.querySelector('canvas').style.width = '128px';
    await ask(129, surface, `${Math.round(64 * devicePixelRatio)}\t${Math.round(64 * devicePixelRatio)}`);
    out.resized = await run(list(dispatch(paint, surface)));

    // The bound: 1100 windows, at most 1024 groups; the newest stay.
    const wide = await made(123, 1100 * 256, '1\tapp');
    await run(list(...Array.from({ length: 1100 }, (_, i) => window_(double, wide, 256 * i))));
    out.bound = stats().cached_groups;
    out.newest = await run(list(window_(double, wide, 256 * 1099)));
    out.oldest = await run(list(window_(double, wide, 0)));
    out.adapters = window.probe.adapters;

    // The frame loop of game.js on a stand-in instance of a release build (no `debug_on`): each
    // turn gives `commands`, and `told` has the command numbers of the `CommandInvalid` reports.
    let commands = list();
    let turns = 0;
    let runOn = 1;
    let size = [];
    const told = [];
    const memory = new WebAssembly.Memory({ initial: 256 });
    let top = 1024;
    const x = {
      memory,
      js_alloc: (n) => {
        const at = top + 4;
        top = (at + n + 7) & ~7;
        return at;
      },
      // p 0: the spec (the surface `board`). p 1: no update ran.
      frame: (v) => {
        if (v === 0) return 8;
        if (v === 1) return 0;
        const [, , at, len] = new Uint32Array(memory.buffer, v, 4);
        const w = len ? new Uint32Array(memory.buffer.slice(at, at + len)) : [];
        for (let i = 1; i < w.length && w[i] >>> 16; i += w[i] >>> 16) if ((w[i] & 0xffff) === 0x8001) told.push(w[i + 1]);
        const to = x.js_alloc(commands.length);
        new Uint8Array(memory.buffer, to, commands.length).set(commands);
        size = [...new Uint32Array(memory.buffer, new Uint32Array(memory.buffer, v, 1)[0], 12).slice(10)];
        new Uint32Array(memory.buffer, 16, 5).set([to, commands.length, runOn, 0, 0]);
        turns++;
        return 16;
      },
    };
    const after = async (n) => {
      for (const end = turns + n; turns < end; ) await new Promise((r) => requestAnimationFrame(r));
    };
    const name = text('board');
    new Uint8Array(memory.buffer, 64, name.length).set(name);
    new Uint32Array(memory.buffer, 8, 2).set([64, name.length]);
    const kept = await made(123, 16, '1\tapp');
    const [before, scopes] = [stats().bind_groups_made, window.probe.scopes];
    await call(0, x, (f) => f(), () => {});
    commands = list(dispatch(double, kept));
    await after(10);
    out.loop = { made: stats().bind_groups_made - before, scopes: window.probe.scopes - scopes, told: told.length };
    // The same words after the free: the kept record of the last turn is not used.
    await ask(127, kept);
    await after(10);
    out.stale = [...new Set(told)];

    // The loop goes idle and stops. A new size of its canvas gives one turn, with that size.
    commands = list();
    runOn = 0;
    const frames = async (n) => {
      for (let i = 0; i < n; i++) await new Promise((r) => requestAnimationFrame(r));
    };
    await frames(10);
    const idle = turns;
    await frames(10);
    out.idle = turns - idle;
    document.querySelector('canvas').style.width = '96px';
    await frames(10);
    out.sized = [turns - idle, ...size.map((n) => Math.round(n / devicePixelRatio))];
    return out;
  });
  const is = (got, want) => Object.entries(want).every(([k, v]) => got[k] === v);
  check(is(r.first, { status: 200, value: 6, made: 1, copies: 0 }), `a first list makes its bind group and writes straight to the buffer (${JSON.stringify(r.first)})`);
  check(is(r.second, { status: 200, value: 8, made: 0, lastMade: 0, copies: 0 }), `the same list again makes no bind group (${JSON.stringify(r.second)})`);
  check(is(r.ordered, { status: 200, value: 20, made: 0, copies: 1 }), `a write after a use is copied in its place (${JSON.stringify(r.ordered)})`);
  check(is(r.texture, { status: 200, value: 0x04040404, copies: 0 }), `a texture write goes straight to it, by its rows and place (${JSON.stringify(r.texture)})`);
  check(r.freed.status === 9 && r.freed.cached === 0, `a freed buffer leaves the cache, and a list with it is refused (${JSON.stringify(r.freed)})`);
  check(r.scope[0] === 1 && r.scope[1] === 0, `the end of a scope drops the groups of its buffers (${r.scope})`);
  check(is(r.still, { status: 200, made: 0 }) && is(r.resized, { status: 200, made: 1 }), `a resized surface has a new bind group (${JSON.stringify(r.still)}, ${JSON.stringify(r.resized)})`);
  check(r.bound === 1024 && r.newest.made === 0 && r.oldest.made === 1, `the cache keeps 1024 groups, the oldest used go (${r.bound}, ${r.newest.made}, ${r.oldest.made})`);
  check(r.adapters.join() === '', `an app with no game asks for any adapter (${JSON.stringify(r.adapters)})`);
  check(r.loop.made === 1 && r.loop.scopes === 0 && r.loop.told === 0, `the frame lists of a release build have no error scope (${JSON.stringify(r.loop)})`);
  check(r.stale.join() === '0', `a kept dispatch record goes with a free: the check refuses command 0 (${r.stale})`);
  check(r.idle === 0 && r.sized.join() === '1,96,64', `a new size of the canvas gives an idle loop one turn (${r.idle} before; turns and size ${r.sized})`);
  check(errors.length === 0, `no page error (${errors.join('; ')})`);
  await browser.close();
}

// The frame loop, on both flavors: tests/spec/ReadbackPage.roc, whose turns 1 to 20 send one
// dispatch each.
const WANT = 'reads 20 in order; values ok; frames ok; invalid 0 and 2; read of a list that did not run 9; kept 40';
for (const [what, wasm] of [['a check build', checked], ['a release build', release]]) {
  server.wasm = wasm;
  const { browser, page, errors } = await open(what === 'a release build' ? `${url}?nocheck` : url, present, probe);
  const log = () => page.evaluate(() => document.getElementById('log').textContent);
  await page.click('#start');
  check(await until(async () => (await log()) !== ''), `${what}: the loop ends`);
  check((await log()).startsWith(WANT), `${what}: every answer and report (${await log()})`);
  const s = await page.evaluate(async () => ({ ...(await import('/gpu.js')).gpuStats().binds, ...window.probe }));
  check(s.bind_groups_made === 1 && s.dispatches >= 20 && s.last_bind_groups === 0, `${what}: 20 equal frames make one bind group (${s.bind_groups_made} made, ${s.dispatches} dispatches)`);
  check(s.copies === 0, `${what}: each write of a turn goes straight to its buffer (${s.copies} copies)`);
  check(s.adapters.join() === 'high-performance', `${what}: a game asks for the fast adapter (${JSON.stringify(s.adapters)})`);
  // The loop is `Idle` now: it asks no animation frame, so no call of the export without an update.
  await sleep(300);
  const before = await page.evaluate(() => [window.probe.turns, window.probe.asks]);
  await sleep(500);
  const after = await page.evaluate(() => [window.probe.turns, window.probe.asks]);
  check(before.join() === after.join(), `${what}: an idle loop stops (turns and asks ${before} then ${after})`);
  check(errors.length === 0, `${what}: no page error (${errors.join('; ')})`);
  await browser.close();
}

// An error of the device in a list of a release build, which has no scope: its reads answer 9 and
// `CommandInvalid` names command 0xFFFFFFFF.
{
  server.wasm = release;
  const { browser, page } = await open(`${url}?nocheck`, present, probe, broken);
  const log = () => page.evaluate(() => document.getElementById('log').textContent);
  await page.click('#start');
  check(await until(async () => (await log()) !== ''), 'a list with a device error: the loop ends');
  const [line, told] = [await log(), await page.evaluate(() => window.probe.told)];
  check(line.startsWith('reads 20 in order; values wrong') && told > 0, `a list with a device error is told, and its reads answer (${told} reports; ${line.slice(0, 80)})`);
  await browser.close();
}

server.close();
console.log(fails ? `binds: ${fails} checks failed` : 'binds: all checks passed');
process.exit(fails ? 1 : 0);
