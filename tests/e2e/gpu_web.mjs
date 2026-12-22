// GPU compute on the web (docs/design/gpu-worker-design.md 10.1), run by scripts/gpu-web.sh:
//   node gpu_web.mjs www <www dir> <app.wasm>   the page, runtime.js and gpu.js of the www dir
//   node gpu_web.mjs site <dist dir>             a site of `boink build` (Web.site)
//   node gpu_web.mjs single <file.html>          a file of `boink build` (Web.single)
// on examples/gpu_l3, in headless Chromium. Every mode checks, with WebGPU
// (`--enable-unsafe-webgpu`; SwiftShader when no GPU): the gradient shows (the pixels at the
// corners, the frame number in blue that changes), and the self check of the app (the buffer
// kinds, a stale handle, a stage 2 kind, a doubling kernel, one source with two layouts). The www
// mode also checks: a resize gives the new size to `resized!` and the loop goes on at that size;
// a click that restarts the task under `latest!` frees the old task's buffer (the handle table of
// gpu.js); a surface of more than 4.2 M device pixels (a 2-D grid past the 65535 workgroups of
// one dimension); without an adapter (no flag) the app shows "no GPU", without navigator.gpu
// "unsupported".
// chrome-headless-shell cannot present a WebGPU canvas (its GPU process has no shared image for
// the swap chain: "Could not find SharedImageBackingFactory", then the device is lost). So the
// WebGPU runs put a stand-in `webgpu` context on canvases (`present` below): its current
// texture is a plain texture of the same device, which the test reads back. gpu.js runs as it is.
// GPU_PRESENT=real (a browser that can present, such as a full Chromium under Xvfb) uses the real
// context and reads the pixels from a screenshot of the canvas.
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const mode = process.argv[2];
const [dir, wasm] = process.argv.slice(3).map((f) => path.resolve(f));
const real = process.env.GPU_PRESENT === 'real';
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.svg': 'image/svg+xml', '.ico': 'image/x-icon' };
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  // GPU_FAST=1 (a mutant run): stop at the first failed check.
  if (!ok && process.env.GPU_FAST) process.exit(1);
  if (!ok) fails++;
  return ok;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  let file;
  if (mode === 'single') file = p === '/' ? dir : null;
  else if (mode === 'site') file = !p.includes('..') && path.join(dir, p === '/' ? 'index.html' : p);
  else file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  const type = TYPES[path.extname(file || '')] ?? 'text/html';
  try {
    res.writeHead(200, { 'content-type': type, 'cache-control': 'no-store' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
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

async function open(args, init, view = { viewport: { width: 800, height: 600 } }) {
  // PW_CHANNEL and PW_HEADED (a CI job with a full Chromium under Xvfb, GPU_PRESENT=real): that browser, with a window.
  const browser = await chromium.launch({ args, env: process.env.PW_HEADED ? process.env : browserEnv(), channel: process.env.PW_CHANNEL || undefined, headless: !process.env.PW_HEADED });
  const page = await browser.newPage(view);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  if (init) await page.addInitScript(init);
  await page.goto(url);
  const text = (id) => page.evaluate((id) => document.getElementById(id)?.textContent ?? null, id);
  return { browser, page, errors, text };
}

// The stand-in `webgpu` context of a canvas (an init script): `configure`, `unconfigure`, and a
// current texture of the canvas's size; `boinkPresented(at)` reads the RGBA of the last one at
// fractions (fx, fy) of its size.
function present() {
  const real = HTMLCanvasElement.prototype.getContext;
  let last = null;
  HTMLCanvasElement.prototype.getContext = function (type, ...a) {
    if (type !== 'webgpu') return real.call(this, type, ...a);
    const canvas = this;
    return (this.boinkContext ??= {
      canvas,
      configure(c) {
        this.c = c;
      },
      unconfigure() {
        this.c = null;
      },
      getCurrentTexture() {
        const { device, format, usage } = this.c;
        if (!this.t || this.t.width !== canvas.width || this.t.height !== canvas.height) this.t = device.createTexture({ size: [canvas.width, canvas.height], format, usage: usage | GPUTextureUsage.COPY_SRC });
        last = { t: this.t, device };
        return this.t;
      },
    });
  };
  window.boinkPresented = async (at) => {
    const { t, device } = last;
    const row = Math.ceil((t.width * 4) / 256) * 256;
    const b = device.createBuffer({ size: row * t.height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const e = device.createCommandEncoder();
    e.copyTextureToBuffer({ texture: t }, { buffer: b, bytesPerRow: row }, [t.width, t.height]);
    device.queue.submit([e.finish()]);
    await b.mapAsync(GPUMapMode.READ);
    const px = new Uint8Array(b.getMappedRange());
    const out = at.map(([fx, fy]) => {
      const o = Math.min(t.height - 1, Math.floor(fy * t.height)) * row + Math.min(t.width - 1, Math.floor(fx * t.width)) * 4;
      return [...px.slice(o, o + 4)];
    });
    b.destroy();
    return out;
  };
}
// The RGBA at fractions of the canvas: from the stand-in's texture, or (GPU_PRESENT=real) from a
// screenshot of the canvas, decoded in the page.
async function pixels(page, at) {
  if (!real) return page.evaluate((at) => window.boinkPresented(at), at);
  const png = (await page.locator('canvas[data-gpu="demo"]').screenshot()).toString('base64');
  return page.evaluate(async ([png, at]) => {
    const img = await createImageBitmap(await (await fetch(`data:image/png;base64,${png}`)).blob());
    const c = new OffscreenCanvas(img.width, img.height).getContext('2d');
    c.drawImage(img, 0, 0);
    return at.map(([fx, fy]) => [...c.getImageData(Math.min(img.width - 1, Math.floor(fx * img.width)), Math.min(img.height - 1, Math.floor(fy * img.height)), 1, 1).data]);
  }, [png, at]);
}
const init = real ? null : present;
const SELF_CHECK = 'read 1,2,3,4,9,9,9,9; stale invalid; sampler unsupported; doubled 2,0,0,0,4,0,0,0,6,0,0,0; two pipelines, stride invalid';
const near = (a, b, tol = 12) => Math.abs(a - b) <= tol;
const stats = (page) => page.evaluate(async () => (await import('/gpu.js')).gpuStats());

// ---- with WebGPU
{
  const { browser, page, errors, text } = await open(['--enable-unsafe-webgpu'], init);
  const frames = async () => Number(await text('frames'));
  check(await until(async () => (await text('status')) === 'running' && (await frames()) > 3), `the render loop runs (status "${await text('status')}", frames ${await frames()})`);
  check(await until(async () => (await text('check')) !== ''), 'the self check ends');
  check((await text('check')) === SELF_CHECK, `upload, write, read, texture, a stale handle, a stage 2 kind, a kernel, two layouts: "${await text('check')}"`);
  const gradient = async (what) => {
    // Some frames apart: the blue channel (the frame number) changes, red and green stay.
    const a = await pixels(page, [[0, 0], [0.999, 0], [0, 0.999], [0.999, 0.999], [0.5, 0.5]]);
    await page.waitForTimeout(150);
    const b = await pixels(page, [[0.5, 0.5]]);
    const [tl, tr, bl, br, mid] = a;
    const ok = near(tl[0], 0) && near(tl[1], 0) && near(tr[0], 255) && near(tr[1], 0) && near(bl[0], 0) && near(bl[1], 255) && near(br[0], 255) && near(br[1], 255) && near(mid[0], 128) && near(mid[1], 128) && tl[3] === 255;
    check(ok, `${what}: the gradient shows (corners ${JSON.stringify([tl, tr, bl, br])}, middle ${JSON.stringify(mid)})`);
    check(b[0][2] !== mid[2] && near(b[0][0], mid[0]), `${what}: the frame number moves the blue channel (${mid[2]} then ${b[0][2]})`);
  };
  await gradient('first size');
  if (mode !== 'www') {
    check(errors.length === 0, `no console error (${JSON.stringify(errors.slice(0, 3))})`);
    await browser.close();
    server.close();
    console.log(fails ? `gpu-web ${mode}: ${fails} check(s) failed` : `gpu-web ${mode}: all checks passed`);
    process.exit(fails ? 1 : 0);
  }
  const size0 = await text('size');
  const canvas = () => page.evaluate(() => (({ width, height }) => `${width}x${height}`)(document.querySelector('canvas[data-gpu="demo"]')));
  check(size0 === (await canvas()) && size0 !== '', `resized! starts at the canvas size (${size0}, canvas ${await canvas()})`);

  // A resize: the new size reaches resized!, and the loop goes on at it.
  await page.setViewportSize({ width: 600, height: 500 });
  check(await until(async () => (await text('size')) !== size0), `a resize wakes resized! (${size0} to ${await text('size')})`);
  const n0 = await frames();
  check(await until(async () => (await frames()) > n0 + 3 && (await canvas()) === (await text('size'))), `the loop goes on after the resize (frames ${n0} to ${await frames()}, canvas ${await canvas()})`);
  await gradient('after the resize');

  // A restart under latest!: the old loop is canceled and its Task buffer freed.
  const s0 = await stats(page);
  check(s0.task.length === 1, `one Task buffer while the loop runs (${JSON.stringify(s0)})`);
  for (let i = 0; i < 4; i++) {
    await page.click('#restart');
    await page.waitForTimeout(60);
  }
  check(await until(async () => (await text('runs')) === '5'), 'four clicks restart the task');
  const n1 = await frames();
  check(await until(async () => (await frames()) > n1 + 3), 'the restarted loop runs');
  const s1 = await stats(page);
  check(s1.task.length === 1 && !s1.task.includes(s0.task[0]) && s1.handles === s0.handles, `the old Task buffers are freed (before ${JSON.stringify(s0)}, after ${JSON.stringify(s1)})`);
  check(errors.length === 0, `no console error (${JSON.stringify(errors.slice(0, 3))})`);
  await browser.close();
}

// ---- a surface of more than 4.2 M device pixels: 65535 workgroups of 64 in one dimension are
// fewer, so only a grid dispatch fills it (the canvas is 50vw by 30vh, 3 device pixels to a CSS one)
{
  const { browser, page, errors, text } = await open(['--enable-unsafe-webgpu', '--force-device-scale-factor=3'], init, { viewport: { width: 1940, height: 1700 } });
  check(await until(async () => (await text('status')) === 'running' && Number(await text('frames')) > 2, 600), `large surface: the render loop runs (status "${await text('status')}")`);
  const [w, h] = (await text('size')).split('x').map(Number);
  check(w * h > 65535 * 64, `large surface: ${w}x${h} = ${w * h} device pixels, over ${65535 * 64}`);
  const [tl, tr, bl, br] = await pixels(page, [[0, 0], [0.999, 0], [0, 0.999], [0.999, 0.999]]);
  check(near(tr[0], 255) && near(bl[1], 255) && near(br[0], 255) && near(br[1], 255) && tl[3] === 255 && br[3] === 255, `large surface: the gradient reaches the last row (corners ${JSON.stringify([tl, tr, bl, br])})`);
  check(errors.length === 0, `large surface: no console error (${JSON.stringify(errors.slice(0, 3))})`);
  await browser.close();
}

// ---- without WebGPU: no adapter (no flag), then no navigator.gpu at all
for (const [what, args, init, want] of [
  ['no adapter', [], null, /^no GPU$/],
  ['no navigator.gpu', ['--enable-unsafe-webgpu'], () => delete Navigator.prototype.gpu, /^unsupported: /],
]) {
  const { browser, text } = await open(args, init);
  check(await until(async () => want.test(await text('status'))), `${what}: the app shows the error ("${await text('status')}")`);
  check((await text('frames')) === '0', `${what}: no frame`);
  await browser.close();
}

server.close();
console.log(fails ? `gpu-web: ${fails} check(s) failed` : 'gpu-web: all checks passed');
process.exit(fails ? 1 : 0);
