// assets.js: core Asset on the web (packages/core/Asset.roc has the wire). `boink build` puts it in
// a site only for an app whose wasm holds "boink:core.Asset.open!" or "boink:core.TextRaster"
// (zig/boink/src/site.zig). runtime.js loads it at the first kind 143 to 147.
//
// `assets(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: [status, text, body, num], or a promise of it, never a
// rejection. The runtime copies `body` into the wasm memory at once, so it can be a view of a file.
// `ac.signal` aborts with the task. `close!` (147) does not wait: it has no `ac`, and nobody reads
// its answer.
//
// - The files of the app are in `../assets/` from this file (`import.meta.url`): `dist/assets/` of a
//   site. A single web file has no assets, and `open!` answers 7 there.
// - A downloaded file is a Blob, so the browser keeps its bytes outside of the JS heap and only the
//   part in use is read. The open files of one path share one download.
// - `upload!` writes with the queue of gpu.js, whose handle table is `streams['=gpu'].env`. The task
//   gets its answer when the last write is in the queue, so a later command list sees all of it.
//   An upload that is canceled or fails can leave a part of its bytes.
// - The uploads of a page share `FRAME_BYTES` for each display frame with the command lists of
//   game.js, and get at least `LEAST_BYTES`.
// - Other add-ons use the kinds below and nothing else of this file: `await streams('assets', 144,
//   file, slice)` gives [status, text, bytes] for a slice, `streams('assets', 143, 1, '', bytes)`
//   makes a file. A caller must not change or transfer these bytes, because a file made from bytes
//   gives views of them. The last arguments `task` and `ac` are optional.
// - `boink dev` tells of changed files with `dispatchEvent(new CustomEvent('boink:assets', { detail:
//   PATHS, cancelable: true }))` on `window`, PATHS a list of paths in `assets/`. It gives false when
//   a task of the app takes the paths (`changed!`). Otherwise the page must load again.

const inPage = !new URL(import.meta.url).pathname.endsWith('.js');
const folder = inPage ? null : new URL('../assets/', import.meta.url);
// No deflate stream makes more bytes than this from one byte.
const MAX_INFLATE = 1032;
const FRAME_BYTES = 4 << 20;
const LEAST_BYTES = 1 << 18;
// Inflated bytes count twice, because the browser inflates them on the main thread.
const INFLATE_COST = 2;
const INFLATE_BYTES = 1 << 13;
const READ_BYTES = 1 << 18;
// The most bytes of one write.
const PART_BYTES = 1 << 20;
// The bytes of a texel, or of a block of 4x4 texels, as in game.js.
const TEXEL = { r8unorm: 1, rg8unorm: 2, rgba8unorm: 4, 'rgba8unorm-srgb': 4, bgra8unorm: 4, 'bgra8unorm-srgb': 4, rg16float: 4, rgba16float: 8, rg11b10ufloat: 4, r32float: 4, rgba32float: 16, 'bc5-rg-unorm': 16, 'bc7-rgba-unorm': 16, 'bc7-rgba-unorm-srgb': 16, 'astc-4x4-unorm': 16, 'astc-4x4-unorm-srgb': 16 };
const levelSize = (n, level) => Math.max(1, n >> level);

export function assets(files, prefix, root, module, signal, addon, streams) {
  // The open files by id: { len, bytes } of `of_bytes!`, or { len, blob, download } of `open!`.
  const open = new Map();
  let next = 1;
  // The downloads of the open files by path: { path, users, stop, blob } (`blob` a promise).
  const downloads = new Map();
  // Kind 146: the changed paths that no task has read, the tasks that read them, and the calls that wait.
  const changed = new Set();
  const watchers = new Set();
  const waiting = new Set();

  const budget = uploadBudget(addon);
  // The pipelines that make mip levels, by format.
  const mipPipelines = new Map();

  const onChange = (e) => {
    // A file that is open keeps its old bytes. The next `open!` downloads the new ones.
    for (const path of e.detail) downloads.delete(path);
    if (!watchers.size) return;
    e.preventDefault();
    for (const path of e.detail) changed.add(path);
    for (const wake of waiting) wake();
  };
  addEventListener('boink:assets', onChange, { signal });
  signal.addEventListener('abort', () => {
    for (const d of downloads.values()) d.stop.abort();
    open.clear();
  });

  function add(file) {
    const id = next++;
    open.set(id, file);
    return [200, `${file.len}`, undefined, id];
  }

  function leave(d) {
    if (--d.users) return;
    d.stop.abort();
    if (downloads.get(d.path) === d) downloads.delete(d.path);
  }

  async function openPath(path, abort) {
    if (path.split('/').some((name) => !name || name === '.' || name === '..') || /[\\:\x00-\x1f]/.test(path)) throw [9, `"${path}" is not a path in assets/`];
    let d = downloads.get(path);
    if (!d) {
      const stop = new AbortController();
      d = { path, users: 0, stop, blob: download(path, stop.signal) };
      downloads.set(path, d);
    }
    d.users++;
    try {
      const blob = await Promise.race([d.blob, aborted(abort)]);
      const answer = add({ len: blob.size, blob, download: d });
      // A task that is canceled in this moment does not get the id.
      abort.addEventListener('abort', () => close(answer[3]));
      return answer;
    } catch (e) {
      leave(d);
      throw e;
    }
  }

  function close(id) {
    const file = open.get(id);
    open.delete(id);
    if (file?.download) leave(file.download);
  }

  async function changes(task, abort) {
    const scope = task?.scopes.at(-1);
    if (scope && !watchers.has(scope)) {
      watchers.add(scope);
      scope.conns.push(() => watchers.delete(scope));
    }
    if (!changed.size) {
      let wake;
      const woken = new Promise((done) => waiting.add((wake = done)));
      await Promise.race([woken, aborted(abort)]).finally(() => waiting.delete(wake));
    }
    const paths = [...changed].join('\n');
    changed.clear();
    return [200, paths];
  }

  async function run(k, num, text, body, task, abort) {
    // `open!` sends its mark after the last tab. An earlier tab belongs to the path.
    if (k === 143) return num ? add({ len: body.length, bytes: body }) : openPath(text.slice(0, text.lastIndexOf('\t')), abort);
    if (k === 146) return changes(task, abort);
    // Before the look for the file: a free kind is not a stale file.
    if (k > 147) throw [3, `no asset kind ${k}`];
    const file = open.get(num);
    if (!file) throw [9, `stale or wrong file ${num}`];
    const [slice, into = ''] = text.split('\t');
    const s = sliceOf(file, slice);
    if (k === 144) return s.codec === 'picture' ? pixels(s) : [200, '', await bytesOf(s, abort)];
    return upload(s, into, abort);
  }

  async function upload(s, into, abort) {
    const env = streams['=gpu']?.env;
    if (!env) throw [6];
    const device = await env.device();
    if (Array.isArray(device)) throw device;
    const target = targetOf(env, into);
    // The task waited: the handle can be freed, or name another texture after a resize.
    const check = () => {
      if (abort.aborted) throw [2];
      if (env.lost()) throw [11, env.lost()];
      if (env.get(target.handle.id, target.handle.kind)?.obj !== target.obj) throw [9, `stale or wrong handle ${target.handle.id}`];
    };
    check();
    if (s.codec === 'picture') await writePicture(device, s, target, budget, check);
    else await writeBytes(device, s, target, budget, check);
    if (target.mips) await makeMips(device, mipPipelines, target);
    check();
    return [200];
  }

  return (k, num, text, body, task, ac) => {
    if (k === 147) return close(num), [200];
    const abort = ac?.signal ?? new AbortController().signal;
    return run(k, num, text, body, task, abort).catch((e) => {
      if (abort.aborted) return [2];
      if (Array.isArray(e)) return e;
      return e instanceof RangeError ? [8] : [0, msg(e)];
    });
  };
}

async function download(path, signal) {
  if (inPage) throw [7, `${path}: a single web file has no assets`];
  const r = await fetch(new URL(path.split('/').map(encodeURIComponent).join('/'), folder), { signal });
  // Also for an error: a body that nobody reads keeps the connection in use.
  const blob = await r.blob();
  // Some servers answer a missing path with the page of the app.
  const isPage = r.headers.get('content-type')?.startsWith('text/html') && !/\.html?$/i.test(path);
  if (r.status === 404 || r.status === 410 || (r.ok && isPage)) throw [7, path];
  if (!r.ok) throw [0, `${path}: HTTP ${r.status}`];
  return blob;
}

// A slice from its text, `AT LEN SIZE CODEC`.
function sliceOf(file, text) {
  const [at, len, size] = text.split(' ', 3).map(Number);
  const codec = text.split(' ')[3];
  if (!['raw', 'deflate', 'picture'].includes(codec) || ![at, len, size].every((n) => n >= 0)) throw [9, `slice "${text}"`];
  if (at + len > file.len) throw [9, `slice ${at}+${len} of a file of ${file.len} bytes`];
  if (codec === 'raw' && size !== len) throw [9, `size ${size} of a raw slice of ${len} bytes`];
  if (codec === 'deflate' && size > MAX_INFLATE * len) throw [9, `size ${size} of a deflate slice of ${len} bytes`];
  return { file, at, len, size, codec };
}

const blobOf = ({ file, at, len }) => (file.bytes ? new Blob([file.bytes.subarray(at, at + len)]) : file.blob.slice(at, at + len));

// Reads the decoded bytes of a slice in order. `read(n)` gives exactly the next `n` bytes, and
// `end()` must follow the last one.
const reader = (s) => (s.codec === 'deflate' ? inflated(s) : stored(s));

function stored({ file, at }) {
  return {
    async read(n) {
      const from = at;
      at += n;
      return file.bytes ? file.bytes.subarray(from, at) : new Uint8Array(await file.blob.slice(from, at).arrayBuffer());
    },
    end: async () => {},
    cancel() {},
  };
}

function inflated(s) {
  const source = stored(s);
  let left = s.len;
  let block = new Uint8Array();
  // The browser inflates a whole chunk before it draws the next frame, so the chunks are small.
  const chunks = new ReadableStream(
    {
      async pull(to) {
        if (!block.length) {
          if (!left) return to.close();
          block = await source.read(Math.min(READ_BYTES, left));
          left -= block.length;
        }
        to.enqueue(block.subarray(0, INFLATE_BYTES));
        block = block.subarray(INFLATE_BYTES);
      },
    },
    { highWaterMark: 0 },
  );
  const stream = chunks.pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  let rest = new Uint8Array();
  let got = 0;
  // Makes `rest` the next bytes of the stream. False at its end.
  const fill = async () => {
    try {
      const { done, value } = await stream.read();
      if (!done) rest = value;
      return !done;
    } catch (e) {
      throw [9, `deflate: ${msg(e)}`];
    }
  };
  return {
    async read(n) {
      const out = new Uint8Array(n);
      for (let at = 0; at < n; ) {
        if (!rest.length && !(await fill())) throw [9, `deflate: ${got + at} bytes, not ${s.size}`];
        const part = rest.subarray(0, n - at);
        out.set(part, at);
        at += part.length;
        rest = rest.subarray(part.length);
      }
      got += n;
      return out;
    },
    // The stream checks its own end, so read up to there.
    async end() {
      do if (rest.length) throw [9, `deflate: more than ${s.size} bytes`];
      while (await fill());
    },
    cancel: () => stream.cancel().catch(() => {}),
  };
}

async function bytesOf(s, abort) {
  const from = reader(s);
  try {
    const bytes = await Promise.race([from.read(s.size), aborted(abort)]);
    await Promise.race([from.end(), aborted(abort)]);
    return bytes;
  } finally {
    from.cancel();
  }
}

// The picture of a slice, with the numbers of the file: straight alpha, no colour conversion.
async function pictureOf(s) {
  try {
    return await createImageBitmap(blobOf(s), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
  } catch (e) {
    throw [9, `picture: ${msg(e)}`];
  }
}

// Kind 144 of a picture. WebGL reads the exact numbers. A 2D canvas would multiply the colours with
// the alpha and round them.
async function pixels(s) {
  const picture = await pictureOf(s);
  const { width, height } = picture;
  const gl = new OffscreenCanvas(1, 1).getContext('webgl2');
  try {
    if (!gl) throw [3, 'pixels: this browser has no WebGL 2'];
    const most = gl.getParameter(gl.MAX_TEXTURE_SIZE);
    if (Math.max(width, height) > most) throw [9, `picture: ${width}x${height} pixels, the most is ${most}x${most}`];
    const rgba = new Uint8Array(4 * width * height);
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, picture);
    gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, gl.getParameter(gl.TEXTURE_BINDING_2D), 0);
    gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, rgba);
    if (gl.getError()) throw [8];
    return [200, '', rgba, width * 2 ** 32 + height];
  } finally {
    picture.close();
    // A page can have only a few contexts.
    gl?.getExtension('WEBGL_lose_context')?.loseContext();
  }
}

// Limits the uploads of the page. The function that it gives waits until this frame has room, then
// takes `n` bytes. The last write of a frame can take more than the room, and the next frames give it back.
function uploadBudget(addon) {
  let room = 0;
  let frame = null;
  let listed = 0;
  // The counters of game.js: the first is the bytes of the command lists so far.
  let counters = null;
  const start = () => {
    const lists = (counters?.[0] ?? 0) - listed;
    listed += lists;
    const most = Math.max(LEAST_BYTES, FRAME_BYTES - lists);
    room = Math.min(room + most, most);
  };
  return async (n, device) => {
    counters ??= await addon('game').then((m) => m.copies, () => [0]);
    for (;;) {
      if (!frame) {
        start();
        frame = nextFrame(device).then(() => (frame = null));
      }
      if (room > 0) break;
      await frame;
    }
    room -= n;
  };
}

// Waits for the next display frame. A hidden page has no frames, so it waits for the GPU there.
function nextFrame(device) {
  if (document.hidden) return device.queue.onSubmittedWorkDone().catch(() => {});
  return new Promise((done) => {
    const end = () => {
      cancelAnimationFrame(id);
      document.removeEventListener('visibilitychange', end);
      done();
    };
    const id = requestAnimationFrame(end);
    document.addEventListener('visibilitychange', end);
  });
}

// Where an upload goes, from its text INTO: `size` bytes in `parts`. A part has `size` bytes in units
// of `unit`, and `write(device, at, bytes)` writes whole units from byte `at` of the part.
function targetOf(env, text) {
  const [kind, ...words] = text.split(' ');
  const args = words.map(Number);
  if (args.length !== { range: 2, levels: 4, rect: 7 }[kind] || !args.every((n) => n >= 0)) throw [9, `upload into "${text}"`];
  const handle = env.get(args[0], kind === 'range' ? 'buffer' : 'texture');
  if (!handle) throw [9, `stale or wrong handle ${args[0]}`];
  const { obj } = handle;
  if (kind === 'range') {
    const from = args[1];
    if (from % 4 || from > handle.len) throw [9, `upload at ${from} of ${handle.len} bytes (offset: a multiple of 4)`];
    return { handle, obj, room: handle.len - from, from };
  }
  const { format, width, height, mipLevelCount, depthOrArrayLayers } = obj;
  const texel = TEXEL[format];
  const side = /^(bc|astc)/.test(format) ? 4 : 1;
  if (!texel || !(obj.usage & GPUTextureUsage.COPY_DST) || obj.dimension !== '2d' || obj.sampleCount !== 1) throw [9, `texture ${args[0]}: a 2D colour texture with CopyDst and one sample`];
  const layer = args[1];
  if (layer >= depthOrArrayLayers) throw [9, `layer ${layer} of ${depthOrArrayLayers}`];
  // The last block of a level can go past its edge.
  const whole = (n, level) => Math.ceil(levelSize(n, level) / side) * side;
  const part = (level, x, y, w, h) => {
    const unit = (w / side) * texel;
    const write = (device, at, bytes) =>
      device.queue.writeTexture({ texture: obj, mipLevel: level, origin: [x, y + (at / unit) * side, layer] }, bytes, { bytesPerRow: unit }, [w, (bytes.length / unit) * side]);
    return { unit, size: unit * (h / side), write };
  };
  if (kind === 'levels') {
    const [, , first, count] = args;
    if (!count || first + count > mipLevelCount) throw [9, `levels ${first}+${count} of ${mipLevelCount}`];
    return { handle, obj, parts: Array.from({ length: count }, (_, i) => part(first + i, 0, 0, whole(width, first + i), whole(height, first + i))) };
  }
  const [, , x, y, w, h, mips] = args;
  if ([x, y, w, h].some((n) => n % side)) throw [9, `rect ${x},${y} ${w}x${h}: not in blocks of ${side}x${side} texels`];
  if (!w || !h || x + w > whole(width, 0) || y + h > whole(height, 0)) throw [9, `rect ${x},${y} ${w}x${h} of a ${width}x${height} texture`];
  if (mips && !(obj.usage & GPUTextureUsage.TEXTURE_BINDING)) throw [9, `texture ${args[0]}: mips need the usage Sampled`];
  if (mips && !/8unorm/.test(format)) throw [3, `mips of a ${format} texture: not on the web`];
  return { handle, obj, parts: [part(0, x, y, w, h)], rect: { x, y, w, h, layer }, mips: mips && mipLevelCount > 1 };
}

async function writeBytes(device, s, target, budget, check) {
  const { handle, obj, room, from } = target;
  if (room < s.size) throw [9, `${s.size} bytes at ${from} of ${handle.len}`];
  // The GPU writes 4 bytes at a time, so another end would change the bytes after it.
  if (room > s.size && s.size % 4) throw [9, `${s.size} bytes: a multiple of 4, or up to the end of the buffer`];
  const parts = target.parts ?? [{ unit: 4, size: s.size, write: (d, at, bytes) => d.queue.writeBuffer(obj, from + at, padded(bytes)) }];
  const size = parts.reduce((sum, part) => sum + part.size, 0);
  if (size !== s.size) throw [9, `${s.size} bytes for ${size} bytes of a ${obj.format} texture`];
  const source = reader(s);
  const cost = s.codec === 'deflate' ? INFLATE_COST : 1;
  try {
    for (const part of parts) {
      const step = Math.max(1, Math.floor(PART_BYTES / part.unit)) * part.unit;
      for (let at = 0; at < part.size; at += step) {
        const bytes = await source.read(Math.min(step, part.size - at));
        await budget(cost * bytes.length, device);
        check();
        part.write(device, at, bytes);
      }
    }
    await source.end();
  } finally {
    source.cancel();
  }
}

function padded(bytes) {
  if (bytes.length % 4 === 0) return bytes;
  const out = new Uint8Array(Math.ceil(bytes.length / 4) * 4);
  out.set(bytes);
  return out;
}

// A picture goes through a texture of its own, because a copy from an image needs the usage Target,
// and the texture of the app has only CopyDst.
async function writePicture(device, s, { obj, rect }, budget, check) {
  if (!rect) throw [9, 'a picture goes into a Rect'];
  if (!/^(rgba|bgra)8unorm/.test(obj.format)) throw [9, `a picture into a ${obj.format} texture`];
  const picture = await pictureOf(s);
  let middle;
  try {
    const { width, height } = picture;
    if (width !== rect.w || height !== rect.h) throw [9, `a picture of ${width}x${height} pixels into ${rect.w}x${rect.h}`];
    const step = Math.min(height, Math.max(1, Math.floor(PART_BYTES / (4 * width))));
    middle = await scoped(device, () => device.createTexture({ size: [width, step], format: obj.format.replace('-srgb', ''), usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC }));
    for (let y = 0; y < height; y += step) {
      const size = [width, Math.min(step, height - y)];
      await budget(4 * width * size[1], device);
      check();
      device.queue.copyExternalImageToTexture({ source: picture, origin: [0, y] }, { texture: middle, premultipliedAlpha: false }, size);
      const e = device.createCommandEncoder();
      e.copyTextureToTexture({ texture: middle }, { texture: obj, origin: [rect.x, rect.y + y, rect.layer] }, size);
      device.queue.submit([e.finish()]);
    }
  } finally {
    picture.close();
    middle?.destroy();
  }
}

// Each texel is the mean of the 2 by 2 texels under it, clamped at the edge, as `halve` in gpu.js
// makes it. A view of an sRGB format gives and takes linear light.
const MIP_SHADER = `
@group(0) @binding(0) var above : texture_2d<f32>;
@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0);
}
@fragment fn fs(@builtin(position) at : vec4f) -> @location(0) vec4f {
  let a = vec2u(at.xy) * 2u;
  let b = min(a + 1u, textureDimensions(above) - 1u);
  return (textureLoad(above, a, 0) + textureLoad(above, vec2u(b.x, a.y), 0) + textureLoad(above, vec2u(a.x, b.y), 0) + textureLoad(above, b, 0)) / 4.0;
}`;

// Make the levels from 1 of a layer from level 0. They are drawn into a texture of their own, because
// the texture of the app can lack the usage Target.
function makeMips(device, pipelines, { obj, rect: { layer } }) {
  const { format, width, height, mipLevelCount } = obj;
  return scoped(device, () => {
    let pipeline = pipelines.get(format);
    if (!pipeline) {
      const module = device.createShaderModule({ code: MIP_SHADER });
      pipeline = device.createRenderPipeline({ layout: 'auto', vertex: { module }, fragment: { module, targets: [{ format }] } });
      pipelines.set(format, pipeline);
    }
    const levels = device.createTexture({ size: [levelSize(width, 1), levelSize(height, 1)], mipLevelCount: mipLevelCount - 1, format, usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC });
    const e = device.createCommandEncoder();
    let above = obj.createView({ dimension: '2d', baseArrayLayer: layer, arrayLayerCount: 1, mipLevelCount: 1 });
    for (let level = 1; level < mipLevelCount; level++) {
      const view = levels.createView({ baseMipLevel: level - 1, mipLevelCount: 1 });
      const pass = e.beginRenderPass({ colorAttachments: [{ view, loadOp: 'clear', storeOp: 'store' }] });
      pass.setPipeline(pipeline);
      pass.setBindGroup(0, device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [{ binding: 0, resource: above }] }));
      pass.draw(3);
      pass.end();
      e.copyTextureToTexture({ texture: levels, mipLevel: level - 1 }, { texture: obj, mipLevel: level, origin: [0, 0, layer] }, [levelSize(width, level), levelSize(height, level)]);
      above = view;
    }
    device.queue.submit([e.finish()]);
    levels.destroy();
  });
}

// The result of `f`, which does not wait. Throws 8 or 9 for an error of the device in it.
async function scoped(device, f) {
  device.pushErrorScope('out-of-memory');
  device.pushErrorScope('validation');
  let result;
  let thrown;
  try {
    result = f();
  } catch (e) {
    thrown = e;
  }
  const [invalid, memory] = await Promise.all([device.popErrorScope(), device.popErrorScope()]);
  if (thrown) throw thrown;
  if (memory) throw [8];
  if (invalid) throw [9, invalid.message];
  return result;
}

// Rejects when `signal` aborts.
const aborted = (signal) => new Promise((_, no) => (signal.aborted ? no() : signal.addEventListener('abort', () => no(), { once: true })));
const msg = (e) => (e && e.message ? e.message : String(e));
