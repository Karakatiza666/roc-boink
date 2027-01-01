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
// - Pictures and mip levels are in pictures.js, the decoders of packed slices in packs.js, and the
//   packed pictures for textures with blocks in blocks.js. A page loads each at its first use.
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
// The index of the asset packs of a game (packages/rocco/Kit.roc).
const PACK_INDEX = 'packs.index';

export function assets(files, prefix, root, module, signal, addon, streams) {
  // The open files by id: { len, bytes } of `of_bytes!`, or { len, blob, download } of `open!`.
  const open = new Map();
  let next = 1;
  // The downloads of the open files by path: { path, users, stop, blob } (`blob` a promise).
  const downloads = new Map();
  // Kind 146: the tasks that read changed paths, each with those that it has not read, and the calls that wait.
  const watchers = new Map();
  const waiting = new Set();

  const budget = uploadBudget(addon);

  const onChange = (e) => {
    // A file that is open keeps its old bytes. The next `open!` downloads the new ones.
    for (const path of e.detail) downloads.delete(path);
    if (!watchers.size) return;
    e.preventDefault();
    for (const news of watchers.values()) for (const path of e.detail) news.add(path);
    for (const wake of waiting) wake();
  };
  addEventListener('boink:assets', onChange, { signal });
  signal.addEventListener('abort', () => {
    for (const d of downloads.values()) d.stop.abort();
    open.clear();
  });

  // The packs come after their index, so their decoders and shaders get ready beside it.
  async function warmPacks() {
    addon('packs').then((m) => m.warm()).catch(() => {});
    const env = streams['=gpu']?.env;
    const device = await env?.device();
    if (device && !Array.isArray(device)) (await addon('blocks')).warm(env, device);
  }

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
    if (path === PACK_INDEX) warmPacks().catch(() => {});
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
      watchers.set(scope, new Set());
      scope.conns.push(() => watchers.delete(scope));
    }
    const news = watchers.get(scope) ?? new Set();
    if (!news.size) {
      let wake;
      const woken = new Promise((done) => waiting.add((wake = done)));
      await Promise.race([woken, aborted(abort)]).finally(() => waiting.delete(wake));
    }
    const paths = [...news].join('\n');
    news.clear();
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
    if (k === 144) return s.codec === 'picture' ? (await addon('pictures')).pixels(s) : [200, '', await bytesOf(s, addon, abort)];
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
    if (s.codec === 'packed' && target.levels && target.handle.side > 1) {
      const slice = await stored(s).read(s.len);
      const { headOf, writeBlocks } = await addon('blocks');
      const head = headOf(slice);
      if (head) {
        if (head.size !== s.size) throw [9, `${s.size} bytes for ${head.size} bytes of a picture`];
        const { tiles } = await addon('packs');
        const tools = { tiles: (bytes, first, count) => tiles(bytes, first, count, abort), budget, nextFrame, draws: budget.draws, check };
        await writeBlocks(env, device, slice, head, target.obj, target.levels, tools);
        check();
        return [200];
      }
    }
    const pictures = (s.codec === 'picture' || target.mips) && (await addon('pictures'));
    if (s.codec === 'picture') await pictures.writePicture(env, device, s, target, budget, check);
    else await writeBytes(device, s, target, budget, check, addon, abort);
    if (target.mips) await pictures.makeMips(env, device, target);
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
  if (!['raw', 'deflate', 'picture', 'packed'].includes(codec) || ![at, len, size].every((n) => n >= 0)) throw [9, `slice "${text}"`];
  if (at + len > file.len) throw [9, `slice ${at}+${len} of a file of ${file.len} bytes`];
  if (codec === 'raw' && size !== len) throw [9, `size ${size} of a raw slice of ${len} bytes`];
  if (codec === 'deflate' && size > MAX_INFLATE * len) throw [9, `size ${size} of a deflate slice of ${len} bytes`];
  return { file, at, len, size, codec };
}

// Reads the decoded bytes of a slice in order. `read(n)` gives exactly the next `n` bytes, and
// `end()` must follow the last one.
const reader = (s, addon, abort) => (s.codec === 'deflate' ? inflated(s) : s.codec === 'packed' ? unpacked(s, addon, abort) : stored(s));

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

// The decoders of a packed slice need all of it.
function unpacked(s, addon, abort) {
  let bytes;
  let at = 0;
  return {
    async read(n) {
      bytes ??= await (await addon('packs')).unpack(await stored(s).read(s.len), s.size, abort);
      return bytes.subarray(at, (at += n));
    },
    end: async () => {},
    cancel() {},
  };
}

async function bytesOf(s, addon, abort) {
  const from = reader(s, addon, abort);
  try {
    const bytes = await Promise.race([from.read(s.size), aborted(abort)]);
    await Promise.race([from.end(), aborted(abort)]);
    return bytes;
  } finally {
    from.cancel();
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
  const take = async (n, device) => {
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
  // The app draws with command lists in this time.
  let drawn = 0;
  let last = 0;
  take.draws = () => {
    if (counters && counters[0] !== last) [last, drawn] = [counters[0], performance.now()];
    return performance.now() - drawn < 100;
  };
  return take;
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
  // gpu.js keeps the size of a texel, or of a block of 4x4 texels, on the handle.
  const { px, side } = handle;
  if (!px || !(obj.usage & GPUTextureUsage.COPY_DST) || obj.dimension !== '2d' || obj.sampleCount !== 1) throw [9, `texture ${args[0]}: a 2D colour texture with CopyDst and one sample`];
  const layer = args[1];
  if (layer >= depthOrArrayLayers) throw [9, `layer ${layer} of ${depthOrArrayLayers}`];
  // The last block of a level can go past its edge.
  const whole = (n, level) => Math.ceil(Math.max(1, n >> level) / side) * side;
  const part = (level, x, y, w, h) => {
    const unit = (w / side) * px;
    const write = (device, at, bytes) =>
      device.queue.writeTexture({ texture: obj, mipLevel: level, origin: [x, y + (at / unit) * side, layer] }, bytes, { bytesPerRow: unit }, [w, (bytes.length / unit) * side]);
    return { unit, size: unit * (h / side), write };
  };
  if (kind === 'levels') {
    const [, , first, count] = args;
    if (!count || first + count > mipLevelCount) throw [9, `levels ${first}+${count} of ${mipLevelCount}`];
    return { handle, obj, levels: { layer, first, count }, parts: Array.from({ length: count }, (_, i) => part(first + i, 0, 0, whole(width, first + i), whole(height, first + i))) };
  }
  const [, , x, y, w, h, mips] = args;
  if ([x, y, w, h].some((n) => n % side)) throw [9, `rect ${x},${y} ${w}x${h}: not in blocks of ${side}x${side} texels`];
  if (!w || !h || x + w > whole(width, 0) || y + h > whole(height, 0)) throw [9, `rect ${x},${y} ${w}x${h} of a ${width}x${height} texture`];
  if (mips && !(obj.usage & GPUTextureUsage.TEXTURE_BINDING)) throw [9, `texture ${args[0]}: mips need the usage Sampled`];
  if (mips && !/8unorm/.test(format)) throw [3, `mips of a ${format} texture: not on the web`];
  return { handle, obj, parts: [part(0, x, y, w, h)], rect: { x, y, w, h, layer }, mips: mips && mipLevelCount > 1 };
}

async function writeBytes(device, s, target, budget, check, addon, abort) {
  const { handle, obj, room, from } = target;
  if (room < s.size) throw [9, `${s.size} bytes at ${from} of ${handle.len}`];
  // The GPU writes 4 bytes at a time, so another end would change the bytes after it.
  if (room > s.size && s.size % 4) throw [9, `${s.size} bytes: a multiple of 4, or up to the end of the buffer`];
  const parts = target.parts ?? [{ unit: 4, size: s.size, write: (d, at, bytes) => d.queue.writeBuffer(obj, from + at, padded(bytes)) }];
  const size = parts.reduce((sum, part) => sum + part.size, 0);
  if (size !== s.size) throw [9, `${s.size} bytes for ${size} bytes of a ${obj.format} texture`];
  const source = reader(s, addon, abort);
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

// Rejects when `signal` aborts.
const aborted = (signal) => new Promise((_, no) => (signal.aborted ? no() : signal.addEventListener('abort', () => no(), { once: true })));
const msg = (e) => (e && e.message ? e.message : String(e));
