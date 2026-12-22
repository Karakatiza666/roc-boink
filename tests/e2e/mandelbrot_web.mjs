// The browser spec of examples/mandelbrot (run by scripts/spec-web-gpu.sh), in headless
// Chromium with WebGPU (SwiftShader) and the stand-in canvas context of gpu_present.mjs:
//   node mandelbrot_web.mjs www <www dir> <app.wasm> <twin>   the whole spec
//   node mandelbrot_web.mjs site <dist dir> <twin>            a `boink build` site: open and zoom
// The app opens, zooms, pans and turns the wheel; after each step the pixels are compared with
// the CPU twin of the kernels (tests/mandelbrot/twin.roc, built as <twin>) for the view the app
// shows. A perturbation and a deep view use the worker job, and a pan reuses its orbit. A new
// view during a long render cancels it and frees its buffers. Without WebGPU the app says so.
// Exit 1 on a failed check. GPU_FAST=1 (a mutant run): stop at the first one.
import http from 'node:http';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';
import { present } from './gpu_present.mjs';

const { chromium } = await import(process.env.PW);
const mode = process.argv[2];
const paths = process.argv.slice(3).map((f) => path.resolve(f));
const [dir] = paths;
const wasm = mode === 'www' ? paths[1] : null;
const twin = paths.at(-1);
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' };
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok && process.env.GPU_FAST) process.exit(1);
  if (!ok) fails++;
  return ok;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  let file;
  if (mode === 'site') file = !p.includes('..') && path.join(dir, p === '/' ? 'index.html' : p);
  else file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    res.writeHead(200, { 'content-type': TYPES[path.extname(file || '')] ?? 'text/html', 'cache-control': 'no-store' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

const until = async (probe, ms = 30000) => {
  for (const end = Date.now() + ms; Date.now() < end; ) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 30));
  }
  return false;
};

async function open(args, init) {
  const browser = await chromium.launch({ args, env: browserEnv() });
  const page = await browser.newPage({ viewport: { width: 240, height: 200 } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  if (init) await page.addInitScript(init);
  await page.goto(url);
  const text = (id) => page.evaluate((id) => document.getElementById(id)?.textContent ?? null, id);
  return { browser, page, errors, text };
}

const { browser, page, errors, text } = await open(['--enable-unsafe-webgpu'], present);

// The view that the app shows: the line of `#shot`.
const shot = async () => {
  const [width, height, re, im, m, e, limit, kernel] = (await text('shot')).split(' ');
  return { args: [width, height, re, im, m, e, limit, kernel], width: +width, height: +height, re: Number(re), im: Number(im), step: new DataView(new Uint32Array([+m]).buffer).getFloat32(0, true) * 2 ** +e, limit: +limit, kernel };
};
// Run `act`, then wait for the render of the new view to end.
let shown = '';
async function step(what, act) {
  await act();
  const ok = await until(async () => (await text('shot')) !== shown && (await text('message')) === 'done', 90000);
  check(ok, `${what}: a new view is drawn (${await text('message')}, ${await text('method')}, ${await text('orbit')})`);
  shown = await text('shot');
  return shot();
}
// The share of the pixels of the canvas that equal the twin's (each channel within 2).
async function same() {
  const got = await page.evaluate(() => window.boinkPixels());
  const s = await shot();
  if (got.width !== s.width || got.height !== s.height) return 0;
  const want = execFileSync(twin, s.args, { maxBuffer: 1 << 28, timeout: 120000 }).toString().trim();
  let n = 0;
  const total = s.width * s.height;
  const byte = (h, i) => parseInt(h.substr(i * 2, 2), 16);
  for (let p = 0; p < total; p++) {
    if ([0, 1, 2, 3].every((c) => Math.abs(byte(got.hex, p * 4 + c) - byte(want, p * 4 + c)) <= 2)) n++;
  }
  return n / total;
}
const pixels = async (what, share) => {
  const s = await same();
  return check(s >= share, `${what}: ${(s * 100).toFixed(2)}% of the pixels equal the CPU twin (at least ${share * 100}%)`);
};
const median = (xs) => [...xs].sort((a, b) => a - b)[xs.length >> 1];
// The median time between the presents since `from`.
const passTime = async (what, from) => {
  const t = await page.evaluate((from) => window.boinkFrames.slice(from), from);
  const gaps = t.slice(1).map((x, i) => x - t[i]);
  console.log(`TIME ${what}: ${await text('passes')} passes in ${await text('ms')} ms, median ${gaps.length ? median(gaps).toFixed(1) : '-'} ms between presents`);
};
const frameCount = () => page.evaluate(() => window.boinkFrames?.length ?? 0);
// The canvas where the mouse can reach it: a click on a button scrolls the page.
const box = async () => {
  await page.evaluate(() => scrollTo(0, 0));
  return page.locator('#fractal').boundingBox();
};
async function drag(dx, dy) {
  const b = await box();
  const [x, y] = [b.x + b.width / 2, b.y + b.height / 2];
  await page.mouse.move(x, y);
  await page.mouse.down();
  await page.mouse.move(x + dx, y + dy);
  await page.mouse.up();
}

// Open: the whole set with the F32 kernel.
let n = await frameCount();
const home = await step('open', async () => {});
check((await text('method')) === 'F32' && (await text('orbit')) === 'no orbit' && home.kernel === 'direct' && home.re === -0.5 && home.im === 0, `the home view (${home.width}x${home.height}, ${home.limit} iterations)`);
await passTime('home, F32', n);
await pixels('open', 0.999);

// A zoom step: half the pixel size, the same center.
const near = await step('zoom in', () => page.click('#in'));
check(Math.abs(near.step / home.step - 0.5) < 1e-6 && near.re === home.re && near.im === home.im, `zoom in halves the pixel size (${home.step} to ${near.step})`);
await pixels('zoom in', 0.999);

if (mode === 'www') {
  // A drag to the right: the center moves left by the same number of pixels.
  const panned = await step('pan', () => drag(40, 0));
  check(Math.abs((near.re - panned.re) / near.step - 40) < 0.5 && Math.abs(panned.im - near.im) < near.step / 2, `a drag of 40 px moves the center by ${((near.re - panned.re) / near.step).toFixed(2)} pixels`);
  await pixels('pan', 0.999);

  // The wheel zooms about the pointer: the point under it stays.
  const b = await box();
  await page.mouse.move(b.x + b.width / 4, b.y + b.height / 4);
  const under = (s) => [s.re - (s.width / 4) * s.step, s.im + (s.height / 4) * s.step];
  const wheeled = await step('wheel', () => page.mouse.wheel(0, -100));
  const [a0, a1] = [under(panned), under(wheeled)];
  check(Math.abs(wheeled.step / panned.step - 0.5) < 1e-6 && Math.abs(a0[0] - a1[0]) < panned.step && Math.abs(a0[1] - a1[1]) < panned.step, `the wheel zooms about the pointer (${JSON.stringify(a0)} and ${JSON.stringify(a1)})`);
  await pixels('wheel', 0.999);

  // Perturbation: a reference orbit from the worker job; a pan and a zoom reuse it.
  n = await frameCount();
  await step('sea horses', () => page.click('#seahorse'));
  check((await text('method')) === 'perturbation' && (await text('orbit')) === 'new orbit', `the sea horses take perturbation and a new orbit (${await text('method')}, ${await text('orbit')})`);
  await passTime('sea horses, perturbation', n);
  await pixels('sea horses', 0.97);
  // The twin of a reused orbit computes a new one at the new center, which moves single pixels
  // at the boundary of the set (their count is chaotic), so the bound is lower.
  await step('pan with the orbit', () => drag(40, 20));
  check((await text('orbit')) === 'orbit reused', `a pan reuses the orbit (${await text('orbit')})`);
  await pixels('pan with the orbit', 0.9);
  await step('zoom with the orbit', () => page.click('#in'));
  check((await text('orbit')) === 'orbit reused', `a zoom step reuses the orbit (${await text('orbit')})`);
  await pixels('zoom with the orbit', 0.9);

  // Deep: floatexp and the approximation table.
  n = await frameCount();
  const deep = await step('deep', () => page.click('#deep'));
  check((await text('method')) === 'perturbation with the approximation table' && (await text('depth')) === '1e30' && deep.limit > 4000, `the deep view takes the table (${await text('method')}, ${await text('depth')}, ${deep.limit})`);
  await passTime('deep, table', n);
  await pixels('deep', 0.99);
  await step('deep pan', () => drag(40, 0));
  check((await text('orbit')) === 'orbit reused', `a deep pan reuses the orbit and the table (${await text('orbit')})`);
  await pixels('deep pan', 0.99);

  // A new view during a long render (a large canvas): the old passes stop and their buffers
  // are freed, and the picture that stays is the new view's.
  const stats = () => page.evaluate(async () => (await import('/gpu.js')).gpuStats());
  await page.click('#seahorse');
  await until(async () => (await text('message')) === 'done' && (await text('method')) === 'perturbation', 90000);
  n = await frameCount();
  await page.setViewportSize({ width: 1200, height: 900 });
  check(await until(async () => (await text('message')) === 'drawing' && Number(await text('passes')) >= 1 && Number((await text('shot')).split(' ')[0]) > 1000), `a resize renders again (${await text('shot').then((s) => s.split(' ').slice(0, 2).join('x'))})`);
  const old = (await stats()).task;
  check(old.length > 0, `the long render holds Task buffers (${old.length})`);
  await passTime('sea horses, large', n);
  shown = await text('shot');
  await step('a new view during it', () => page.click('#home'));
  const passes = await text('passes');
  check(await until(async () => (await stats()).task.length === 0, 1000), `the old buffers are freed at once (${JSON.stringify((await stats()).task)} of ${JSON.stringify(old)})`);
  await page.waitForTimeout(1500);
  check((await text('passes')) === passes && (await text('method')) === 'F32', `no pass of the old view comes after (${passes} then ${await text('passes')}, ${await text('method')})`);
  await pixels('after the cancel', 0.999);
}
check(errors.length === 0, `no console error (${JSON.stringify(errors.slice(0, 3))})`);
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
    await browser.close();
  }
}

server.close();
console.log(fails ? `mandelbrot ${mode}: ${fails} check(s) failed` : `mandelbrot ${mode}: all checks passed`);
process.exit(fails ? 1 : 0);
