// blocks.js in Chromium: packed pictures become the blocks of each GPU format that the device has, with
// the shaders of the page. The finished textures are read back and compared with the texels of the
// picture, over each level and in its worst block.
//   node asset_blocks_web.mjs <www dir> <app.wasm> <work dir>
// Exit 1 on a failed check. HARDWARE_GPU=1: on the GPU of the machine, not on SwiftShader. OUT=DIR writes
// level 0 of each texture as raw RGBA.
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const dir = path.resolve(process.argv[2]);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

const pictures = new URL('../asset/pictures/', import.meta.url);
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  if (p === '/') return void res.writeHead(200, { 'content-type': 'text/html' }).end('<title>blocks</title>');
  try {
    const file = p.startsWith('/pictures/') ? new URL(p.slice(10), pictures) : path.join(dir, path.basename(p));
    const type = { '.js': 'text/javascript', '.wasm': 'application/wasm' }[path.extname(p)] ?? 'application/octet-stream';
    res.writeHead(200, { 'content-type': type }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const gpu = process.env.HARDWARE_GPU ? ['--enable-features=Vulkan', '--use-vulkan=native', '--use-angle=vulkan', '--ignore-gpu-blocklist'] : [];
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...gpu], env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && !/favicon|404/.test(m.text()) && errors.push(m.text()));
await page.goto(`http://127.0.0.1:${server.address().port}/`);

// What the encoder for the CPU (hostlib/pack/blocks.zig) reaches with these pictures, level by level: the mean
// squared error of a texel and channel, and the one of the worst block. The shader has the same methods, so it
// must come as near. The half step is for the device: SwiftShader drops the fraction of a texel of BC5, where a
// GPU rounds it.
const cases = [
  { format: 'Bc7', feature: 'texture-compression-bc', picture: 'leaves', channels: 4, mean: [9.0, 27.2, 48.4, 16.8, 4.7, 11.3, 38.9, 24.2, 0.5], worst: [71, 172, 217, 86, 12, 23, 39, 6, 0] },
  { format: 'Astc4x4', feature: 'texture-compression-astc', picture: 'leaves', channels: 4, mean: [11.0, 38.4, 55.0, 18.5, 4.9, 15.0, 38.7, 27.1, 0.3], worst: [80, 172, 223, 91, 14, 30, 39, 7, 0] },
  { format: 'Bc5', feature: 'texture-compression-bc', picture: 'bumps', channels: 2, mean: [2.5, 3.9, 4.0, 6.7, 2.0, 0, 0, 0, 0], worst: [10, 8, 7, 7, 2, 0, 0, 0, 0] },
  { format: 'EacRg11', feature: 'texture-compression-etc2', picture: 'bumps', channels: 2, mean: [2.5, 4.4, 5.5, 6.9, 5.0, 0, 0, 0, 0], worst: [9, 12, 8, 7, 5, 0, 0, 0, 0] },
  // Patches of 5 x 7 texels in 20 colours, a slice with no loss (kind 3). The corners of four colours are its worst blocks.
  { format: 'Bc7', feature: 'texture-compression-bc', picture: 'drawing', channels: 4, mean: [35.0, 187.6, 572.3, 422.7, 166.7, 42.5, 12.5, 0.7, 0.5], worst: [2100, 2338, 1902, 827, 265, 52, 12, 0, 0] },
  { format: 'Astc4x4', feature: 'texture-compression-astc', picture: 'drawing', channels: 4, mean: [35.8, 194.1, 586.8, 425.2, 168.1, 43.4, 14.1, 0.8, 0.3], worst: [2111, 2353, 1902, 829, 266, 53, 14, 0, 0] },
  { format: 'Rgba8', picture: 'leaves', channels: 4 },
];
const near = (got, cpu) => Math.sqrt(got) <= 1.02 * Math.sqrt(cpu) + 0.5;
const [width, height, count] = [300, 260, 9];

const made = await page.evaluate(async ({ cases, width, height, count, draws }) => {
  const none = new AbortController();
  const [{ assets }, { gpu }, { unpack }] = await Promise.all(['assets', 'gpu', 'packs'].map((n) => import(`/${n}.js`)));
  const root = document.createElement('div');
  const streams = { '=gpu': gpu(new Map(), '', root, null, none.signal) };
  const game = { copies: new Float64Array(1) };
  const addon = (name) => (name === 'game' ? Promise.resolve(game) : import(`/${name}.js`));
  const h = assets(new Map(), '', root, null, none.signal, addon, streams);
  const call = (k, n, text, body = new Uint8Array()) => streams['=gpu'](k, n, text, body, null, none);
  await call(120, 0, '');
  const { env } = streams['=gpu'];
  const device = await env.device();
  const said = [];
  device.addEventListener('uncapturederror', (e) => said.push(e.error.message));
  const side = (n, l) => Math.max(1, n >> l);
  let size = 0;
  for (let l = 0; l < count; l++) size += 4 * side(width, l) * side(height, l);

  const files = {};
  for (const name of ['leaves', 'bumps', 'drawing']) {
    const bytes = new Uint8Array(await (await fetch(`/pictures/${name}.pack`)).arrayBuffer());
    files[name] = { bytes, id: (await h(143, 1, '', bytes))[3], texels: await unpack(bytes, size) };
  }

  // A render pass reads the texels, because a compute shader of SwiftShader gets zeros from a texture with blocks.
  const module = device.createShaderModule({ code: `
@group(0) @binding(0) var above : texture_2d<f32>;
@vertex fn corner(@builtin(vertex_index) i : u32) -> @builtin(position) vec4f { return vec4f(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0); }
@fragment fn texel(@builtin(position) at : vec4f) -> @location(0) vec4f { return textureLoad(above, vec2u(at.xy), 0); }` });
  const reader = device.createRenderPipeline({ layout: 'auto', vertex: { module }, fragment: { module, targets: [{ format: 'rgba8unorm' }] } });
  const read = async (texture, level, layer) => {
    const [w, hh] = [side(width, level), side(height, level)];
    const row = Math.ceil(w / 64) * 256;
    const made = device.createTexture({ format: 'rgba8unorm', size: [w, hh], usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
    const out = device.createBuffer({ size: row * hh, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
    const e = device.createCommandEncoder();
    const pass = e.beginRenderPass({ colorAttachments: [{ view: made.createView(), loadOp: 'clear', storeOp: 'store' }] });
    pass.setPipeline(reader);
    const view = texture.createView({ dimension: '2d', baseMipLevel: level, mipLevelCount: 1, baseArrayLayer: layer, arrayLayerCount: 1 });
    pass.setBindGroup(0, device.createBindGroup({ layout: reader.getBindGroupLayout(0), entries: [{ binding: 0, resource: view }] }));
    pass.draw(3);
    pass.end();
    e.copyTextureToBuffer({ texture: made }, { buffer: out, bytesPerRow: row }, [w, hh]);
    device.queue.submit([e.finish()]);
    await out.mapAsync(GPUMapMode.READ);
    const rows = new Uint8Array(out.getMappedRange());
    const texels = new Uint8Array(4 * w * hh);
    for (let y = 0; y < hh; y++) texels.set(rows.subarray(row * y, row * y + 4 * w), 4 * w * y);
    return texels;
  };

  const results = [];
  // Twice at once into two layers, and with a game that draws.
  for (const c of cases) {
    if (c.feature && !device.features.has(c.feature)) {
      results.push({ skip: true });
      continue;
    }
    const file = files[c.picture];
    // 17: the usages Sampled and CopyDst. A texture of blocks has a size in blocks, so 300 x 260.
    const [status, why, , id] = await call(131, width * 2 ** 32 + height, `${c.format}\t17\t${count}\tapp\tD2Array\t2\t1\t1\t0`);
    if (status !== 200) throw new Error(`${c.format}: ${status} ${why}`);
    if (draws) game.copies[0]++;
    const answers = await Promise.all([0, 1].map((layer) => h(145, file.id, `0 ${file.bytes.length} ${size} packed\tlevels ${id} ${layer} 0 ${count}`)));
    const texture = env.get(id, 'texture').obj;
    const levels = [];
    let at = 0;
    for (let l = 0; l < count; l++) {
      const got = await read(texture, l, 1);
      const [w, hh] = [side(width, l), side(height, l)];
      const want = file.texels.subarray(at, (at += got.length));
      let [sum, worst] = [0, 0];
      for (let y = 0; y < hh; y += 4) for (let x = 0; x < w; x += 4) {
        let block = 0;
        for (let j = y; j < Math.min(y + 4, hh); j++) for (let i = x; i < Math.min(x + 4, w); i++) for (let k = 0; k < c.channels; k++) {
          const p = 4 * (j * w + i);
          // The colour of a clear texel does not show.
          if (c.channels === 4 && k < 3 && want[p + 3] === 0) continue;
          block += (want[p + k] - got[p + k]) ** 2;
        }
        sum += block;
        worst = Math.max(worst, block / 16 / c.channels);
      }
      levels.push({ mean: sum / (w * hh * c.channels), worst });
    }
    results.push({ answers: answers.map((a) => a.slice(0, 2).join(' ')), levels, texels: [...(await read(texture, 0, 0))] });
  }

  // Uploads that do not fit.
  const refused = [];
  const block = cases.find((c) => c.feature && device.features.has(c.feature));
  if (block) {
    const { id, bytes } = files.leaves;
    const [, , , t] = await call(131, 300 * 2 ** 32 + 264, `${block.format}\t17\t9\tapp\tD2Array\t1\t1\t1\t0`);
    for (const [slice, into] of [[`0 ${bytes.length} ${size} packed`, `levels ${t} 0 0 9`], [`0 ${bytes.length} ${size - 4} packed`, `levels ${t} 0 0 9`], [`0 5 ${size} packed`, `levels ${t} 0 0 9`]]) {
      refused.push((await h(145, id, `${slice}\t${into}`)).slice(0, 2).join(' '));
    }
    const [, , , fits] = await call(131, 300 * 2 ** 32 + 260, `${block.format}\t17\t9\tapp\tD2Array\t1\t1\t1\t0`);
    const stop = new AbortController();
    const stopped = h(145, id, `0 ${bytes.length} ${size} packed\tlevels ${fits} 0 0 9`, new Uint8Array(), null, stop);
    stop.abort();
    refused.push((await stopped).join(' '));
    // A cut slice has tiles past its end.
    const [, , , short] = await h(143, 1, '', bytes.slice(0, bytes.length / 2));
    refused.push((await h(145, short, `0 ${bytes.length >> 1} ${size} packed\tlevels ${fits} 0 0 9`)).slice(0, 2).join(' '));
  }
  await device.queue.onSubmittedWorkDone();
  return { results, refused, errors: said.slice(0, 5), adapter: `${device.adapterInfo?.vendor} ${device.adapterInfo?.architecture}` };
}, { cases, width, height, count, draws: true });

console.log(`ADAPTER ${made.adapter}`);
cases.forEach((c, i) => {
  const r = made.results[i];
  if (r.skip) return console.log(`SKIP ${c.format} ${c.picture}: not on this device`);
  check(r.answers.every((a) => a.startsWith('200')), `${c.format} ${c.picture}: two uploads at once (${r.answers.join('; ')})`);
  // RGBA8 has no blocks, and keeps each texel.
  const ok = r.levels.every((l, k) => (c.mean ? near(l.mean, c.mean[k]) && near(l.worst, c.worst[k]) : l.worst === 0));
  check(ok, `${c.format} ${c.picture}: a mean error of ${r.levels.map((l) => l.mean.toFixed(1)).join(', ')}, and in the worst block ${r.levels.map((l) => l.worst.toFixed(0)).join(', ')}`);
  if (process.env.OUT) writeFileSync(path.join(process.env.OUT, `${c.format}.${c.picture}.rgba`), Buffer.concat([Buffer.from(new Uint32Array([width, height]).buffer), Buffer.from(r.texels)]));
});
if (made.refused.length) {
  const [size, count_, head, stopped, cut] = made.refused;
  check(size.startsWith('9 packed: a picture of another size'), `a texture of another size (${size})`);
  check(count_.startsWith('9 '), `a slice of another size (${count_})`);
  check(head.startsWith('9 '), `a slice without its head (${head})`);
  check(stopped === '2', `a canceled upload (${stopped})`);
  check(cut.startsWith('9 packed: the bytes are damaged'), `a cut slice (${cut})`);
}
check(made.errors.length === 0 && errors.length === 0, `no error of the page or the device (${made.errors.join('; ')}; ${errors.join('; ')})`);
await browser.close();
server.close();
server.closeAllConnections();
console.log(fails ? `blocks: ${fails} checks failed` : 'blocks: all checks passed');
process.exit(fails ? 1 : 0);
