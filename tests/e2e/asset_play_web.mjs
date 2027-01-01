// core Asset on a page with the layout of a built site (`_boink/` for boink's files, `assets/` beside
// it): loads of 64 MiB during play, and what the specs asset_files.scm and asset_upload.scm cannot
// see. The app is tests/spec/asset_play.roc.
//   node asset_play_web.mjs <www dir> <app.wasm>
// Exit 1 on a failed check. HARDWARE_GPU=1: on the GPU of the machine, not on SwiftShader. A frame
// over 33 ms fails only when the load of the machine is below half of its cores (or FRAMES=1): on a
// busy machine frames are late with no load of assets too.
import http from 'node:http';
import os from 'node:os';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { crc32, deflateRawSync, deflateSync } from 'node:zlib';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const MB = 1 << 20;
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

// 64 MiB in parts of 4 MiB: noise, and words that a deflate stream makes smaller.
const noise = new Uint8Array(64 * MB);
new Uint32Array(noise.buffer).forEach((_, i, words) => (words[i] = Math.imul(i + 1, 2654435761) ^ (i >>> 3)));
const words = new Uint8Array(64 * MB);
new Uint32Array(words.buffer).forEach((_, i, all) => (all[i] = Math.imul(i >>> 2, 40503) & 0xffffff));
const packed = Array.from({ length: 16 }, (_, i) => deflateRawSync(words.subarray(4 * MB * i, 4 * MB * (i + 1)), { level: 1 }));
function png(side, seed) {
  const rows = Buffer.alloc(side * (4 * side + 1));
  for (let y = 0; y < side; y++) for (let x = 0; x < side; x++) rows.writeUInt32LE((((x * seed) ^ y) & 0xffffff) + 0xff000000, y * (4 * side + 1) + 1 + 4 * x);
  const chunk = (name, bytes) => {
    const body = Buffer.concat([Buffer.from(name), bytes]);
    const [length, sum] = [Buffer.alloc(4), Buffer.alloc(4)];
    length.writeUInt32BE(bytes.length);
    sum.writeUInt32BE(crc32(body));
    return Buffer.concat([length, body, sum]);
  };
  const head = Buffer.from([0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0]);
  head.writeUInt32BE(side, 0);
  head.writeUInt32BE(side, 4);
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', head), chunk('IDAT', deflateSync(rows, { level: 1 })), chunk('IEND', Buffer.alloc(0))]);
}
const files = {
  'raw.pack': noise,
  'deflate.pack': Buffer.concat(packed),
  'sizes.txt': packed.map((p) => p.length).join(),
  ...Object.fromEntries([0, 1, 2, 3].map((n) => [`${n}.png`, png(2048, n + 3)])),
};
const html = readFileSync(path.join(dir, 'index.html'), 'utf8').replaceAll("'./", "'/_boink/");

// `/held` answers when `release` runs. A server with a fallback answers a missing file with the page.
let held = null;
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const send = (type, body) => res.writeHead(200, { 'content-type': type, 'cache-control': 'no-store' }).end(body);
  if (p === '/_boink/app.wasm') return void send('application/wasm', readFileSync(wasm));
  if (/^\/_boink\/[a-z-]+\.js$/.test(p)) return void send('text/javascript', readFileSync(path.join(dir, p.slice(8))));
  if (p === '/assets/held') {
    held = { requests: (held?.requests ?? 0) + 1, gone: false };
    return void res.on('close', () => (held.gone = true));
  }
  const file = files[p.replace('/assets/', '')];
  file ? send('application/octet-stream', file) : send('text/html', html);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

const gpu = process.env.HARDWARE_GPU ? ['--enable-features=Vulkan', '--use-vulkan=native', '--use-angle=vulkan', '--ignore-gpu-blocklist'] : [];
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...gpu], env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && !/favicon|404/.test(m.text()) && errors.push(m.text()));
// `seen`: the time of each frame, and the bytes of the uploads in it (not the 64 KiB of the game).
await page.addInitScript(() => {
  window.seen = [];
  const frame = (t) => (seen.push([t, 0]), requestAnimationFrame(frame));
  requestAnimationFrame(frame);
  const count = (n) => n !== 65536 && seen.length && (seen.at(-1)[1] += n);
  const { writeBuffer, copyExternalImageToTexture } = GPUQueue.prototype;
  GPUQueue.prototype.writeBuffer = function (b, at, bytes, ...rest) {
    count(rest[1] ?? bytes.byteLength);
    return writeBuffer.call(this, b, at, bytes, ...rest);
  };
  GPUQueue.prototype.copyExternalImageToTexture = function (from, to, size) {
    count(4 * size[0] * size[1]);
    return copyExternalImageToTexture.call(this, from, to, size);
  };
});
await page.goto(url);
await page.waitForSelector('#raw');
console.log(`ADAPTER ${await page.evaluate(async () => { const { info } = await navigator.gpu.requestAdapter(); return `${info.vendor} ${info.architecture}`; })}`);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// The frames from now until `end` resolves: their number, the longest time between two in ms, the
// times over 33 ms, and the most bytes of uploads in one.
async function framesDuring(end) {
  const from = await page.evaluate(() => seen.length);
  await end();
  return page.evaluate((from) => {
    const part = seen.slice(from);
    const gaps = part.slice(1).map(([t], i) => t - part[i][0]);
    return { frames: gaps.length, longest: Math.round(Math.max(...gaps)), late: gaps.filter((g) => g > 33.4).length, most: Math.max(...part.map(([, n]) => n)), ms: Math.round(part.at(-1)[0] - part[0][0]) };
  }, from);
}
// Clicks the button `id` and waits for a line with `word` in it, also one of an error.
const load = (id, word) => async () => {
  await page.click(`#${id}`);
  await page.waitForFunction((word) => document.getElementById('log').textContent.includes(word), word, { timeout: 120000 });
};
const memory = () => page.evaluate(() => app.exports.memory.buffer.byteLength);
const line = (f) => `${f.frames} frames in ${f.ms} ms, longest ${f.longest} ms, ${f.late} over 33 ms, at most ${(f.most / MB).toFixed(1)} MiB of uploads in one`;

const before = await memory();
await load('raw', 'raw')();
const ends = (bytes) => `[${[...bytes.subarray(-4)].join(', ')}]`;
const last = await page.textContent('#log');
check(last === `raw ${ends(noise)}`, `the last bytes of the raw file are in the buffer (${last})`);
for (const id of ['raw', 'deflate', 'pictures']) {
  const idle = await framesDuring(() => sleep(1500));
  const busy = os.loadavg()[0];
  const f = await framesDuring(load(id, id));
  const text = await page.textContent('#log');
  if (id === 'deflate') check(text === `deflate ${ends(words)}`, `the last bytes of the deflate stream are in the buffer (${text})`);
  console.log(`INFO ${id}: load average ${busy.toFixed(1)}; no assets: ${line(idle)}; with assets: ${line(f)}`);
  // One part of 1 MiB can be over the 4 MiB of a frame.
  check(f.most > 0 && f.most <= 5 * MB, `${id}: a frame uploads at most 5 MiB (${(f.most / MB).toFixed(1)})`);
  if (process.env.FRAMES || busy < os.cpus().length / 2) check(f.late === 0, `${id}: no frame over 33 ms (${f.late}, longest ${f.longest} ms)`);
  else console.log(`SKIP ${id}: the frame times, on a machine with a load of ${busy.toFixed(1)}`);
}
const grown = (await memory()) - before;
check(grown < 2 * MB, `the wasm memory grows by less than 2 MiB during loads of 256 MiB (${grown} bytes)`);

await load('missing', 'found')();
check((await page.textContent('#log')) === 'not found: missing', 'a missing file that the server answers with the page of the app is not found');

// The add-on alone, for what an app cannot see.
const direct = await page.evaluate(async () => {
  const { assets } = await import('/_boink/assets.js');
  const streams = {};
  const h = assets(new Map(), '', document.body, null, new AbortController().signal, () => Promise.reject(new Error('none')), streams);
  const [one, two] = [new AbortController(), new AbortController()];
  const waits = [one, two].map((ac) => h(143, 0, 'held\tmark', undefined, null, ac));
  const pause = () => new Promise((r) => setTimeout(r, 200));
  await pause();
  one.abort();
  const first = (await waits[0])[0];
  await pause();
  window.second = async () => (two.abort(), (await waits[1])[0]);
  const small = (await h(143, 1, '', new Uint8Array(8)))[3];
  // With a file that is open, and with none.
  const free = [(await h(148, small, '0 8 8 raw'))[0], (await h(148, 99, ''))[0], (await h(144, 99, '0 8 8 raw'))[0]].join();
  return { first, free, tooLarge: (await h(144, small, '0 8 4000000000 deflate')).join(), noGpu: (await h(145, (await h(143, 1, '', new Uint8Array(4)))[3], '0 4 4 raw\trange 1 0'))[0] };
});
check(direct.first === 2 && !held.gone && held.requests === 1, `two tasks share a download, and the cancel of one keeps it (status ${direct.first}, ${held.requests} requests)`);
const second = await page.evaluate(() => second());
await sleep(200);
check(second === 2 && held.gone, `the cancel of the last task stops the download (status ${second})`);
check(direct.tooLarge.startsWith('9,size '), `a size that no deflate stream can have takes no memory (${direct.tooLarge})`);
check(direct.free === '3,3,9', `a free kind answers 3, and a stale file 9 (${direct.free})`);
check(direct.noGpu === 6, `an upload with no GPU answers 6 (${direct.noGpu})`);

// The mip levels of an odd size, with the levels that gpu.js makes for the same texels.
const levels = await page.evaluate(async () => {
  const none = new AbortController();
  const [{ assets }, { gpu }] = await Promise.all([import('/_boink/assets.js'), import('/_boink/gpu.js')]);
  const root = document.createElement('div');
  const streams = { '=gpu': gpu(new Map(), '', root, null, none.signal) };
  // assets.js asks for pictures.js, which has the mip levels, and for game.js, which this page lacks.
  const addon = (name) => (name === 'pictures' ? import('/_boink/pictures.js') : Promise.reject(new Error('none')));
  const h = assets(new Map(), '', root, null, none.signal, addon, streams);
  const call = (k, n, text, body) => streams['=gpu'](k, n, text, body, null, none);
  await call(120, 0, '', new Uint8Array());
  const { env } = streams['=gpu'];
  const device = await env.device();
  const texels = new Uint8Array(5 * 7 * 4).map((_, i) => (i * 37) % 256);
  const [, , , file] = await h(143, 1, '', texels);
  const read = async (id, layer, level) => {
    const [w, hh] = [5 >> level, 7 >> level];
    const out = device.createBuffer({ size: 256 * hh, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
    const e = device.createCommandEncoder();
    e.copyTextureToBuffer({ texture: env.get(id, 'texture').obj, mipLevel: level, origin: [0, 0, layer] }, { buffer: out, bytesPerRow: 256 }, [w, hh]);
    device.queue.submit([e.finish()]);
    await out.mapAsync(GPUMapMode.READ);
    const bytes = new Uint8Array(out.getMappedRange());
    return Array.from({ length: hh }, (_, y) => [...bytes.subarray(256 * y, 256 * y + 4 * w)]).flat();
  };
  const off = {};
  for (const format of ['Rgba8', 'Rgba8Srgb']) {
    // 25 and 9: the usages Sampled and CopySrc, the first with CopyDst.
    const [, , , mine] = await call(131, 5 * 2 ** 32 + 7, `${format}\t25\t3\tapp\tD2Array\t2\t1\t1\t0`, new Uint8Array());
    const [, , , theirs] = await call(131, 5 * 2 ** 32 + 7, `${format}\t9\t3\tapp\tD2\t1\t1\t1\t1`, texels);
    await h(145, file, `0 140 140 raw\trect ${mine} 1 0 0 5 7 1`);
    for (const level of [0, 1, 2]) {
      const other = await read(theirs, 0, level);
      off[`${format} ${level}`] = Math.max(...(await read(mine, 1, level)).map((v, i) => Math.abs(v - other[i])));
    }
  }
  // A hidden page has no frames.
  Object.defineProperty(document, 'hidden', { get: () => true });
  window.requestAnimationFrame = () => 0;
  const size = 16 * 1048576;
  const [, , , big] = await h(143, 1, '', new Uint8Array(size));
  const [, , , to] = await call(123, size, '32\tapp');
  const hidden = await h(145, big, `0 ${size} ${size} raw\trange ${to} 0`);
  return { off, hidden: hidden[0], errors: env.errors.n };
});
// The two round a mean in another way.
check(Object.values(levels.off).every((n) => n <= 1), `the mip levels are those of generate_mips (${JSON.stringify(levels.off)})`);
check(levels.hidden === 200, `an upload of 16 MiB ends in a hidden page (${levels.hidden})`);
check(levels.errors === 0 && errors.length === 0, `no error of the page or the device (${levels.errors}; ${errors.join('; ')})`);
await browser.close();
server.close();
server.closeAllConnections();
console.log(fails ? `assets: ${fails} checks failed` : 'assets: all checks passed');
process.exit(fails ? 1 : 0);
