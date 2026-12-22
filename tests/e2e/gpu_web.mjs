// Spike S0 of docs/design/gpu-worker-design.md (10.1), run by scripts/gpu-web.sh: node gpu_web.mjs
// <www dir> <app.wasm> (examples/gpu_l3). It serves the page, runtime.js and gpu.js of the www
// dir and the wasm, and checks in headless Chromium:
//   - with WebGPU (`--enable-unsafe-webgpu`; SwiftShader when no GPU): the gradient shows (the
//     pixels at the corners, the frame number in blue that changes), the buffer kinds round trip,
//     a resize gives the new size to `resized!` and the loop goes on at that size, a click that
//     restarts the task under `latest!` frees the old task's buffer (the handle table of gpu.js);
//   - without an adapter (no flag) the app shows "no GPU"; without navigator.gpu, "unsupported".
// chrome-headless-shell cannot present a WebGPU canvas (its GPU process has no shared image for
// the swap chain: "Could not find SharedImageBackingFactory", then the device is lost). So the
// WebGPU run puts a stand-in `webgpu` context on canvases (`present` below): its current
// texture is a plain texture of the same device, which the test reads back. gpu.js runs as it is.
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [www, wasm] = process.argv.slice(2).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
  return ok;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const [file, type] = p === '/' ? [path.join(www, 'index.html'), 'text/html'] : p === '/app.wasm' ? [wasm, 'application/wasm'] : /^\/[a-z-]+\.js$/.test(p) ? [path.join(www, p.slice(1)), 'text/javascript'] : [];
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

async function open(args, init) {
  const browser = await chromium.launch({ args, env: browserEnv() });
  const page = await browser.newPage({ viewport: { width: 800, height: 600 } });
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
const pixels = (page, at) => page.evaluate((at) => window.boinkPresented(at), at);
const near = (a, b, tol = 12) => Math.abs(a - b) <= tol;
const stats = (page) => page.evaluate(async () => (await import('/gpu.js')).gpuStats());

// ---- with WebGPU
{
  const { browser, page, errors, text } = await open(['--enable-unsafe-webgpu'], present);
  const frames = async () => Number(await text('frames'));
  check(await until(async () => (await text('status')) === 'running' && (await frames()) > 3), `the render loop runs (status "${await text('status')}", frames ${await frames()})`);
  check(await until(async () => (await text('check')) !== ''), 'the self check ends');
  check((await text('check')) === 'read 1,2,3,4,9,9,9,9; stale invalid; sampler unsupported', `upload, write, read, texture, a stale handle, a stage 2 kind: "${await text('check')}"`);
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
