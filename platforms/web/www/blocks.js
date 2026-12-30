// blocks.js: a packed picture of core Asset as the blocks of a GPU format. assets.js loads it (the page's
// add-on `blocks`) at the first one. packs.js decodes the tiles of a picture in workers, and compute
// shaders make the mip levels and the blocks here. An app without packed textures loads none of it.
//
// - hostlib/pack/blocks.zig has the same methods for the CPU, and texture.zig the same way through the
//   tiles. A device rounds in its own way, so the blocks are not equal, but their errors are
//   (tests/spec/specs/asset_blocks_web.mjs).
// - The tiles of all uploads of a page go through one queue, which writes up to `BATCH` of them in a frame.
//   While the app draws, it writes as many as take `FRAME_MS` of GPU time, by the time of earlier ones.
//   A device without timestamps takes `UNTIMED_TILES`. A phone of 2023 needs 3 ms for one of them, and 7 ms
//   while its GPU runs at a low clock.
// - Errors are thrown as in assets.js: [status, text].

const TILE = 256;
// The tiles of one worker job.
const JOB_TILES = 4;
const BATCH = 16;
// The tiles in the GPU buffers at once (1.8 MB). The next ones of a frame use the same buffers, because the
// queue does its writes and submits in their order.
const SLOTS = 4;
const FRAME_MS = 4;
const UNTIMED_TILES = 2;
// The decoded tiles that can wait for a frame, of 256 KiB each.
const MOST_WAITING = 48;
// A tile has 8 x 8 texels in this level. The levels under it come from the whole of this one, because a
// block there would have texels of more than one tile.
const LAST_TILE_LEVEL = 5;
// `copyBufferToTexture` takes rows of blocks in steps of 256 bytes.
const ROW_BLOCKS = 16;
const KIND_PICTURE = 2;
const KIND_PIXELS = 3;

const side = (n, level) => Math.max(1, n >> level);
const blocks = (n) => Math.ceil(n / 4);
const rowOf = (width) => Math.ceil(blocks(width) / ROW_BLOCKS) * ROW_BLOCKS;
// The texels that a tile of `n` has in a level of a picture with `whole` texels.
const partOf = (whole, n, level) => (whole <= TILE ? side(whole, level) : n >> level);

// The size of a picture, from the head of its body (hostlib/pack/picture.zig and pixels.zig), and the bytes of
// its texels in all levels. Null for another kind.
export function headOf(bytes) {
  if (bytes.length < 8 || ![KIND_PICTURE, KIND_PIXELS].includes(bytes[0])) return null;
  const v = new DataView(bytes.buffer, bytes.byteOffset);
  const [width, height, levels] = [v.getUint16(2, true), v.getUint16(4, true), bytes[6]];
  let size = 0;
  for (let level = 0; level < levels; level++) size += 4 * side(width, level) * side(height, level);
  return { width, height, levels, size, srgb: (bytes[7] & 1) === 1, exact: bytes[0] === KIND_PIXELS };
}

// Writes the picture `bytes` with the head `head` into the levels `into` = { layer, first, count } of a
// texture with blocks. `tools`: `tiles(bytes, first, count)` gives the texels of tiles, one after another, `budget(n, device)` waits
// for room in the frame, `nextFrame(device)`, `draws()` tells whether the app draws, and `check()` throws
// when the upload must stop.
export async function writeBlocks(env, device, bytes, head, obj, into, tools) {
  const { width, height, levels } = head;
  const size = [side(obj.width, into.first), side(obj.height, into.first)];
  if (width !== size[0] || height !== size[1] || levels !== into.count) throw [9, 'packed: a picture of another size or with other levels'];
  const shaders = await encoderOf(env, device, obj.format);
  const across = Math.ceil(width / TILE);
  const count = across * Math.ceil(height / TILE);
  // One tile makes all of its levels.
  const smaller = count > 1 && levels > LAST_TILE_LEVEL + 1;
  const rest = smaller ? { width: side(width, LAST_TILE_LEVEL), height: side(height, LAST_TILE_LEVEL) } : null;
  if (rest) rest.buffer = await scoped(env, device, () => device.createBuffer({ size: 4 * rest.width * rest.height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.COPY_SRC }));

  const placeOf = (i) => {
    const [x, y] = [(i % across) * TILE, Math.floor(i / across) * TILE];
    return { at: [x, y], w: Math.min(TILE, width - x), h: Math.min(TILE, height - y) };
  };
  const tile = ({ at, w, h }, texels) => {
    const parts = [];
    for (let level = 0; level < (count > 1 ? Math.min(levels, LAST_TILE_LEVEL + 1) : levels); level++) {
      const part = [partOf(width, w, level), partOf(height, h, level)];
      // A narrow tile at the edge has no texel in the smaller levels.
      if (!part[0] || !part[1]) break;
      parts.push({ width: part[0], height: part[1], to: { mipLevel: into.first + level, origin: [at[0] >> level, at[1] >> level, into.layer] } });
    }
    const kept = rest && parts[LAST_TILE_LEVEL] && { ...rest, x: at[0] >> LAST_TILE_LEVEL, y: at[1] >> LAST_TILE_LEVEL };
    return { shaders, obj, srgb: head.srgb, texels, width: w, height: h, parts, kept, check: tools.check };
  };

  const queue = queueOf(device);
  try {
    const jobs = [];
    // An exact picture has no tiles of its own, so each job decodes all of it.
    const most = head.exact ? MOST_WAITING : JOB_TILES;
    for (let first = 0; first < count; first += most) {
      jobs.push((async () => {
        const n = Math.min(most, count - first);
        await queue.room(n);
        try {
          tools.check();
          const got = await tools.tiles(bytes, first, n);
          let from = 0;
          await Promise.all(Array.from({ length: n }, async (_, i) => {
            const place = placeOf(first + i);
            const texels = got.subarray(from, (from += 4 * place.w * place.h));
            await tools.budget(texels.length, device);
            await queue.write(tile(place, texels), tools);
          }));
        } finally {
          queue.leave(n);
        }
      })());
    }
    // All of them end before `rest` goes.
    const failed = (await Promise.allSettled(jobs)).find((r) => r.status === 'rejected');
    if (failed) throw failed.reason;
    if (rest) {
      const parts = [];
      for (let level = LAST_TILE_LEVEL; level < levels; level++) {
        const to = level > LAST_TILE_LEVEL ? { mipLevel: into.first + level, origin: [0, 0, into.layer] } : null;
        parts.push({ width: side(width, level), height: side(height, level), to });
      }
      await queue.write({ shaders, obj, srgb: head.srgb, from: rest.buffer, width: rest.width, height: rest.height, parts, check: tools.check }, tools);
    }
  } finally {
    rest?.buffer.destroy();
  }
}

// ---------------------------------------------------------------- the queue

const queues = new WeakMap();
function queueOf(device) {
  let q = queues.get(device);
  if (!q) queues.set(device, (q = tileQueue(device)));
  return q;
}

// The texels of a tile with all levels, and its blocks with the rows of `ROW_BLOCKS`.
const SLOT_TEXELS = 87552;
const SLOT_BLOCKS = 5888;
const PAR_BYTES = 256;
const MOST_PARS = SLOTS * 9;

function tileQueue(device) {
  const waiting = [];
  const wanting = [];
  let used = 0;
  let running = false;
  let buffers = null;
  const timer = gpuTimer(device);

  // The buffers live as long as tiles come, because a phone has little memory.
  const make = () => {
    const buffer = (size, usage) => device.createBuffer({ size, usage });
    const { STORAGE, COPY_DST, COPY_SRC, UNIFORM } = GPUBufferUsage;
    return {
      texels: buffer(SLOTS * SLOT_TEXELS * 4, STORAGE | COPY_DST | COPY_SRC),
      blocks: buffer(SLOTS * SLOT_BLOCKS * 16, STORAGE | COPY_SRC),
      pars: buffer(MOST_PARS * PAR_BYTES, UNIFORM | COPY_DST),
      groups: new Map(),
    };
  };

  // A frame takes this many more tiles. The first of them do not wait, so a load of many small textures, one
  // after another, does not take a frame for each.
  let left = 0;
  let frame = null;
  let wake = () => {};
  const run = async (tools) => {
    running = true;
    while (waiting.length || frame) {
      if (!frame) {
        left = tools.draws() ? timer.tiles() : BATCH;
        frame = tools.nextFrame(device).then(() => (frame = null));
      }
      if (!waiting.length || !left) {
        await (left ? Promise.race([frame, new Promise((done) => (wake = done))]) : frame);
        continue;
      }
      const batch = [];
      while (waiting.length && batch.length < left) {
        const w = waiting.shift();
        try {
          w.tile.check();
          batch.push(w);
        } catch (e) {
          w.fail(e);
        }
      }
      left -= batch.length;
      while (batch.length) {
        const some = batch.splice(0, SLOTS);
        try {
          buffers ??= make();
          submit(device, buffers, some.map((w) => w.tile), timer);
          for (const w of some) w.done();
        } catch (e) {
          for (const w of some) w.fail(e);
        }
      }
    }
    running = false;
    if (buffers) for (const b of [buffers.texels, buffers.blocks, buffers.pars]) b.destroy();
    buffers = null;
  };

  return {
    // Resolves when `n` more decoded tiles have room.
    room: (n) => new Promise((done) => {
      if (!wanting.length && used + n <= MOST_WAITING) done((used += n));
      else wanting.push({ n, done });
    }),
    leave(n) {
      used -= n;
      while (wanting.length && used + wanting[0].n <= MOST_WAITING) {
        const w = wanting.shift();
        used += w.n;
        w.done();
      }
    },
    write: (tile, tools) => new Promise((done, fail) => {
      waiting.push({ tile, done, fail });
      wake();
      if (!running) run(tools);
    }),
  };
}

function submit(device, buffers, tiles, timer) {
  const pars = new Uint32Array((MOST_PARS * PAR_BYTES) / 4);
  let used = 0;
  // Each part gets its place in the buffers.
  const slots = tiles.map((tile, i) => {
    let texel = i * SLOT_TEXELS;
    let block = i * SLOT_BLOCKS;
    return tile.parts.map((part) => {
      const at = { ...part, texel, block, par: PAR_BYTES * used++ };
      pars.set([part.width, part.height, texel, block, rowOf(part.width)], at.par / 4);
      texel += part.width * part.height;
      block += rowOf(part.width) * blocks(part.height);
      return at;
    });
  });
  device.queue.writeBuffer(buffers.pars, 0, pars, 0, (used * PAR_BYTES) / 4);

  const e = device.createCommandEncoder();
  tiles.forEach((tile, i) => {
    const at = 4 * i * SLOT_TEXELS;
    if (tile.from) e.copyBufferToBuffer(tile.from, 0, buffers.texels, at, 4 * tile.width * tile.height);
    else device.queue.writeBuffer(buffers.texels, at, tile.texels);
  });

  const group = (pipeline) => {
    let g = buffers.groups.get(pipeline);
    if (!g) {
      g = device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [
        { binding: 0, resource: { buffer: buffers.texels } },
        { binding: 1, resource: { buffer: buffers.blocks } },
        { binding: 2, resource: { buffer: buffers.pars, size: 32 } },
      ].filter((x) => x.binding !== 1 || pipeline.label === 'blocks') });
      buffers.groups.set(pipeline, g);
    }
    return g;
  };
  const pass = e.beginComputePass(timer.writes());
  const run = (pipeline, par, w, h) => {
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, group(pipeline), [par]);
    pass.dispatchWorkgroups(Math.ceil(w / 8), Math.ceil(h / 8));
  };
  tiles.forEach(({ shaders, srgb }, i) => {
    slots[i].forEach((part, level) => {
      const next = slots[i][level + 1];
      if (next) run(srgb ? shaders.halveSrgb : shaders.halve, part.par, next.width, next.height);
    });
  });
  tiles.forEach(({ shaders }, i) => {
    for (const part of slots[i]) if (part.to) run(shaders.encode, part.par, blocks(part.width), blocks(part.height));
  });
  pass.end();
  timer.resolve(e, tiles.length);

  tiles.forEach(({ obj, kept }, i) => {
    for (const { to, block, width, height } of slots[i]) {
      if (to) e.copyBufferToTexture({ buffer: buffers.blocks, offset: 16 * block, bytesPerRow: 16 * rowOf(width) }, { texture: obj, ...to }, [4 * blocks(width), 4 * blocks(height)]);
    }
    if (!kept) return;
    const { texel, width, height } = slots[i][LAST_TILE_LEVEL];
    for (let y = 0; y < height; y++) e.copyBufferToBuffer(buffers.texels, 4 * (texel + y * width), kept.buffer, 4 * ((kept.y + y) * kept.width + kept.x), 4 * width);
  });
  device.queue.submit([e.finish()]);
}

// Measures the batches, and tells how many tiles take `FRAME_MS`.
function gpuTimer(device) {
  if (!device.features.has('timestamp-query')) return { tiles: () => UNTIMED_TILES, writes: () => ({}), resolve() {} };
  const querySet = device.createQuerySet({ type: 'timestamp', count: 2 });
  const times = device.createBuffer({ size: 16, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
  const read = device.createBuffer({ size: 16, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  let reading = false;
  // The time of one tile in ms. The first batches of a device are small.
  let cost = FRAME_MS / 2;
  return {
    tiles: () => Math.max(1, Math.min(BATCH, Math.floor(FRAME_MS / cost))),
    writes: () => (reading ? {} : { timestampWrites: { querySet, beginningOfPassWriteIndex: 0, endOfPassWriteIndex: 1 } }),
    resolve(e, tiles) {
      if (reading) return;
      reading = true;
      e.resolveQuerySet(querySet, 0, 2, times, 0);
      e.copyBufferToBuffer(times, 0, read, 0, 16);
      // After the submit of this task.
      queueMicrotask(async () => {
        try {
          await read.mapAsync(GPUMapMode.READ);
          const [from, to] = new BigUint64Array(read.getMappedRange());
          read.unmap();
          const now = Number(to - from) / 1e6 / tiles;
          // A device can give wrong times, for example after it slept.
          if (now >= 0 && now < 1000) cost = Math.max(0.01, now > cost ? now : 0.8 * cost + 0.2 * now);
          reading = false;
        } catch {
          // The device is lost.
        }
      });
    },
  };
}

// ---------------------------------------------------------------- the shaders

// The pipelines by device, then by format.
const encoders = new WeakMap();

// Compiles the shaders of a colour picture for a load that comes soon.
export function warm(env, device) {
  const format = device.features.has('texture-compression-bc') ? 'bc7' : device.features.has('texture-compression-astc') ? 'astc-4x4' : null;
  if (format) encoderOf(env, device, format).catch(() => {});
}

function encoderOf(env, device, format) {
  if (!encoders.has(device)) encoders.set(device, new Map());
  const kept = encoders.get(device);
  const kind = format.replace(/-unorm.*|-rgba.*|-rg.*/, '');
  let encoder = kept.get(kind);
  if (!encoder) kept.set(kind, (encoder = make().catch((e) => (kept.delete(kind), Promise.reject(e)))));
  return encoder;

  async function make() {
    const layouts = [false, true].map((blocks) => device.createPipelineLayout({ bindGroupLayouts: [device.createBindGroupLayout({ entries: [
      { binding: 0, visibility: GPUShaderStage.COMPUTE, buffer: { type: blocks ? 'read-only-storage' : 'storage' } },
      ...(blocks ? [{ binding: 1, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'storage' } }] : []),
      { binding: 2, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'uniform', hasDynamicOffset: true, minBindingSize: 32 } },
    ] })] }));
    const pipeline = async (code, blocks) => {
      try {
        return await device.createComputePipelineAsync({ label: blocks ? 'blocks' : 'halve', layout: layouts[+blocks], compute: { module: device.createShaderModule({ code }) } });
      } catch (e) {
        throw [6, `packed: ${e.message}`];
      }
    };
    if (!kept.has('halve')) kept.set('halve', Promise.all([pipeline(halveShader(false), false), pipeline(halveShader(true), false)]));
    const [encode, [halve, halveSrgb]] = await Promise.all([pipeline(encodeShader(kind), true), kept.get('halve')]);
    return { encode, halve, halveSrgb };
  }
}

const PAR = `
// The size of the level in texels, its first texel, its first block, and its blocks from row to row.
struct Par { size : vec2u, texel : u32, block : u32, row : u32 }
@group(0) @binding(2) var<uniform> par : Par;
`;

// The next level, which starts behind the one of \`par\`. Each texel is the mean of four, of linear light for
// sRGB. Past an odd edge, the last one counts twice.
const halveShader = (srgb) => `${PAR}
@group(0) @binding(0) var<storage, read_write> px : array<u32>;
fn linear(c : vec3f) -> vec3f { ${srgb ? 'return select(pow((c + 0.055) / 1.055, vec3f(2.4)), c / 12.92, c <= vec3f(0.04045));' : 'return c;'} }
fn stored(c : vec3f) -> vec3f { ${srgb ? 'return select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, c * 12.92, c <= vec3f(0.0031308));' : 'return c;'} }
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id : vec3u) {
  let size = max(par.size / 2u, vec2u(1u));
  if (any(id.xy >= size)) { return; }
  var sum = vec4f(0);
  for (var i = 0u; i < 4u; i++) {
    let p = min(2u * id.xy + vec2u(i & 1u, i >> 1u), par.size - 1u);
    let c = unpack4x8unorm(px[par.texel + p.y * par.size.x + p.x]);
    sum += vec4f(linear(c.rgb), c.a);
  }
  sum /= 4.0;
  // Some devices round \`pack4x8unorm\` to the wrong side.
  let bytes = vec4u(floor(vec4f(stored(sum.rgb), sum.a) * 255.0 + 0.5));
  px[par.texel + par.size.x * par.size.y + id.y * size.x + id.x] = dot(bytes, vec4u(1u, 1u << 8u, 1u << 16u, 1u << 24u));
}`;

const encodeShader = (kind) => `${PAR}
@group(0) @binding(0) var<storage, read> px : array<u32>;
@group(0) @binding(1) var<storage, read_write> out : array<vec4u>;
// The texels of the block, 0 to 255, its bits, and how many of them are written.
var<private> t : array<vec4f, 16>;
var<private> o : vec4u;
var<private> at : u32;
fn put(v : u32, n : u32) {
  let i = at >> 5u;
  let s = at & 31u;
  o[i] |= v << s;
  if (s + n > 32u) { o[i + 1u] |= v >> (32u - s); }
  at += n;
}
${LINES}
${SHADERS[kind]}
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id : vec3u) {
  if (any(id.xy >= (par.size + 3u) / 4u)) { return; }
  // Past an edge, the last texel repeats.
  for (var i = 0u; i < 16u; i++) {
    let p = min(id.xy * 4u + vec2u(i & 3u, i >> 2u), par.size - 1u);
    t[i] = round(unpack4x8unorm(px[par.texel + p.y * par.size.x + p.x]) * 255.0);
  }
  encode();
  out[par.block + id.y * par.row + id.x] = o;
}`;

// A squared error for the texels of a block below which one line looks right: \`good_error\` in blocks.zig.
const LINES = `
const good_error = 16.0 * 18.0;
const all4 = vec4f(1);
const rgb = vec4f(1, 1, 1, 0);
const alpha = vec4f(0, 0, 0, 1);
struct Line { a : vec4f, b : vec4f }
fn has(mask : u32, i : u32) -> bool { return ((mask >> i) & 1u) == 1u; }
fn isOpaque() -> bool {
  var least = 255.0;
  for (var i = 0u; i < 16u; i++) { least = min(least, t[i].w); }
  return least == 255.0;
}
fn place(i : u32, keep : vec4f, l : Line, steps : f32) -> f32 {
  let d = (l.b - l.a) * keep;
  let len = dot(d, d);
  if (len < 0.01) { return 0.0; }
  return clamp(floor(dot(t[i] - l.a, d) * steps / len + 0.5), 0.0, steps);
}
fn errorAt(i : u32, keep : vec4f, l : Line, p : f32, steps : f32) -> f32 {
  let e = (t[i] - mix(l.a, l.b, p / steps)) * keep;
  return dot(e, e);
}
// The products of the differences to the mean, of the channels in \`keep\` and the texels in \`mask\`.
fn products(mask : u32, keep : vec4f, mean : vec4f) -> mat4x4f {
  var m = mat4x4f();
  for (var i = 0u; i < 16u; i++) {
    if (!has(mask, i)) { continue; }
    let d = (t[i] - mean) * keep;
    m[0] += d * d.x; m[1] += d * d.y; m[2] += d * d.z; m[3] += d * d.w;
  }
  return m;
}
fn meanOf(mask : u32) -> vec4f {
  var sum = vec4f(0);
  var n = 0.0;
  for (var i = 0u; i < 16u; i++) { if (has(mask, i)) { sum += t[i]; n += 1.0; } }
  return sum / n;
}
// The direction in which the texels differ the most, or 0 when they are equal.
fn axisOf(m : mat4x4f, rounds : i32) -> vec4f {
  var axis = m[0];
  var most = m[0].x;
  if (m[1].y > most) { axis = m[1]; most = m[1].y; }
  if (m[2].z > most) { axis = m[2]; most = m[2].z; }
  if (m[3].w > most) { axis = m[3]; most = m[3].w; }
  if (most < 0.5) { return vec4f(0); }
  for (var k = 0; k < rounds; k++) {
    axis = m * axis;
    let size = abs(axis);
    axis /= max(max(max(size.x, size.y), max(size.z, size.w)), 1e-9);
  }
  return axis;
}
// The line through the texels of \`mask\` whose steps + 1 even places are nearest to them.
fn fit(mask : u32, keep : vec4f, steps : f32) -> Line {
  let mean = meanOf(mask);
  let axis = axisOf(products(mask, keep, mean), 3);
  let len = dot(axis, axis);
  if (len == 0.0) { return Line(mean, mean); }
  var lo = 0.0;
  var hi = 0.0;
  for (var i = 0u; i < 16u; i++) {
    if (!has(mask, i)) { continue; }
    let p = dot((t[i] - mean) * keep, axis) / len;
    lo = min(lo, p);
    hi = max(hi, p);
  }
  var l = Line(clamp(mean + axis * lo, vec4f(0), vec4f(255)), clamp(mean + axis * hi, vec4f(0), vec4f(255)));
  // The ends that fit best with the places that these ends give.
  var aa = 0.0; var ab = 0.0; var bb = 0.0;
  var x = vec4f(0); var y = vec4f(0);
  for (var i = 0u; i < 16u; i++) {
    if (!has(mask, i)) { continue; }
    let w = place(i, keep, l, steps) / steps;
    let v = 1.0 - w;
    aa += v * v; ab += v * w; bb += w * w;
    x += v * t[i]; y += w * t[i];
  }
  let det = aa * bb - ab * ab;
  if (det < 0.01) { return l; }
  l.a = clamp((x * bb - y * ab) / det, vec4f(0), vec4f(255));
  l.b = clamp((y * aa - x * ab) / det, vec4f(0), vec4f(255));
  return l;
}
// The lowest and the highest value of a channel.
fn range(c : u32) -> vec2f {
  var r = vec2f(255.0, 0.0);
  for (var i = 0u; i < 16u; i++) { r = vec2f(min(r.x, t[i][c]), max(r.y, t[i][c])); }
  return r;
}
`;

// For the formats with a table `parts`.
const BEST_PART = `
// The error that a line leaves, from the products of the differences to the mean: xx yy zz and xy yz zx.
fn leftBy(own : vec3f, cross : vec3f) -> f32 {
  let m = mat3x3f(own.x, cross.x, cross.z, cross.x, own.y, cross.y, cross.z, cross.y, own.z);
  var axis = m[0];
  var most = own.x;
  if (own.y > most) { axis = m[1]; most = own.y; }
  if (own.z > most) { axis = m[2]; most = own.z; }
  if (most < 0.5) { return 0.0; }
  axis = m * (axis / most);
  return own.x + own.y + own.z - dot(axis, m * axis) / dot(axis, axis);
}
// The part of \`parts\` for which two lines leave the least error, and that error. The sums of one half give
// those of the other, which makes this three times as fast on a phone as two sums.
fn bestPart(count : u32) -> vec2f {
  let mean = meanOf(0xffffu).xyz;
  // The differences to the mean, by channel and by row.
  var x : array<vec4f, 4>;
  var y : array<vec4f, 4>;
  var z : array<vec4f, 4>;
  var own = vec3f(0);
  var cross = vec3f(0);
  for (var i = 0u; i < 16u; i++) {
    let d = t[i].xyz - mean;
    x[i >> 2u][i & 3u] = d.x; y[i >> 2u][i & 3u] = d.y; z[i >> 2u][i & 3u] = d.z;
    own += d * d;
    cross += d * d.yzx;
  }
  var best = vec2f(0.0, 1e30);
  for (var k = 0u; k < count; k++) {
    let mask = parts[k];
    var sum = vec3f(0);
    var own1 = vec3f(0);
    var cross1 = vec3f(0);
    for (var r = 0u; r < 4u; r++) {
      let has = vec4f((vec4u(mask) >> (vec4u(0u, 1u, 2u, 3u) + 4u * r)) & vec4u(1u));
      let a = x[r] * has;
      let b = y[r] * has;
      let c = z[r] * has;
      sum += vec3f(dot(a, has), dot(b, has), dot(c, has));
      own1 += vec3f(dot(a, a), dot(b, b), dot(c, c));
      cross1 += vec3f(dot(a, b), dot(b, c), dot(c, a));
    }
    // The differences of all texels add up to 0, so the other part has the sum -sum.
    let n = f32(countOneBits(mask));
    let err = leftBy(own1 - sum * sum / n, cross1 - sum * sum.yzx / n)
      + leftBy(own - own1 - sum * sum / (16.0 - n), cross - cross1 - sum * sum.yzx / (16.0 - n));
    if (err < best.y) { best = vec2f(f32(k), err); }
  }
  return best;
}
`;

// The parts of BC7 in two, as 16 bits, and the texel of the second half whose place has one bit less.
const BC7_PARTS = `
  cccc 8888 eeee ecc8 c880 feec fec8 ec80 c800 ffec fe80 e800 ffe8 ff00 fff0 f000
  f710 008e 7100 08ce 008c 7310 3100 8cce 088c 3110 6666 366c 17e8 0ff0 718e 399c
  aaaa f0f0 5a5a 33cc 3c3c 55aa 9696 a55a 73ce 13c8 324c 3bdc 6996 c33c 9966 0660
  0272 04e4 4e40 2720 c936 936c 39c6 639c 9336 9cc6 817e e718 ccf0 0fcc 7744 ee22`.trim().split(/\s+/).map((x) => parseInt(x, 16));
const BC7_ANCHORS = `
  15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 2 8 2 2 8 8 15 2 8 2 2 8 8 2 2
  15 15 6 8 2 8 15 15 2 8 2 2 2 15 15 6 6 2 6 8 15 15 2 2 15 15 15 15 15 2 2 15`.trim().split(/\s+/).map(Number);

const list = (type, values) => `array<${type}, ${values.length}>(${values.map((x) => `${x}u`).join(',')})`;
// Bytes in words, and the function \`name\` that reads one.
const byteTable = (name, values) => {
  const words = Array.from({ length: Math.ceil(values.length / 4) }, (_, i) => [0, 1, 2, 3].reduce((w, k) => (w | ((values[4 * i + k] ?? 0) << (8 * k))) >>> 0, 0));
  return `var<private> ${name}_words : array<u32, ${words.length}> = ${list('u32', words)};
fn ${name}(i : u32) -> u32 { return (${name}_words[i >> 2u] >> ((i & 3u) * 8u)) & 255u; }\n`;
};

const BC7 = `
const parts = ${list('u32', BC7_PARTS)};
const anchors = ${list('u32', BC7_ANCHORS)};
${BEST_PART}
struct Ends { q : vec4u, low : u32, v : vec4f }
// An end in 7 bits a channel, with the low bit for all four that is nearest. An opaque block stays opaque.
fn ends7(e : vec4f) -> Ends {
  var found = Ends();
  var least = 1e30;
  for (var low = 0u; low < 2u; low++) {
    let q = clamp(floor((e - f32(low)) / 2.0 + 0.5), vec4f(0), vec4f(127));
    let v = q * 2.0 + f32(low);
    var err = dot(v - e, v - e);
    if (e.w == 255.0 && low == 0u) { err += 1e6; }
    if (err < least) { least = err; found = Ends(vec4u(q), low, v); }
  }
  return found;
}
// Mode 6: one line through red, green, blue and alpha with 16 places.
fn oneLine() -> f32 {
  let l = fit(0xffffu, all4, 15.0);
  var a = ends7(l.a);
  var b = ends7(l.b);
  let stored = Line(a.v, b.v);
  var index : array<u32, 16>;
  var err = 0.0;
  for (var i = 0u; i < 16u; i++) {
    let p = place(i, all4, stored, 15.0);
    err += errorAt(i, all4, stored, p, 15.0);
    index[i] = u32(p);
  }
  // The first place has 3 bits, so its high bit must be 0.
  let turn = index[0] >= 8u;
  if (turn) { let x = a; a = b; b = x; }
  o = vec4u(0); at = 0u;
  put(64u, 7u);
  for (var c = 0u; c < 4u; c++) { put(a.q[c], 7u); put(b.q[c], 7u); }
  put(a.low, 1u); put(b.low, 1u);
  for (var i = 0u; i < 16u; i++) { put(select(index[i], 15u - index[i], turn), select(4u, 3u, i == 0u)); }
  return err;
}
struct Six { a : vec3u, b : vec3u, low : u32, l : Line }
// 6 bits a channel, and one low bit for both ends.
fn ends6(l : Line) -> Six {
  var found = Six();
  var least = 1e30;
  for (var low = 0u; low < 2u; low++) {
    let a = vec3u(clamp(floor((l.a.xyz * 127.0 / 255.0 - f32(low)) / 2.0 + 0.5), vec3f(0), vec3f(63)));
    let b = vec3u(clamp(floor((l.b.xyz * 127.0 / 255.0 - f32(low)) / 2.0 + 0.5), vec3f(0), vec3f(63)));
    let a7 = a * 2u + low;
    let b7 = b * 2u + low;
    let v = Line(vec4f(vec3f((a7 << vec3u(1u)) | (a7 >> vec3u(6u))), 255.0), vec4f(vec3f((b7 << vec3u(1u)) | (b7 >> vec3u(6u))), 255.0));
    let da = (v.a - l.a) * rgb;
    let db = (v.b - l.b) * rgb;
    let err = dot(da, da) + dot(db, db);
    if (err < least) { least = err; found = Six(a, b, low, v); }
  }
  return found;
}
// Mode 1: two parts, each with a line of 8 places. Opaque.
fn twoParts(most : f32) {
  let best = bestPart(64u);
  if (best.y >= most) { return; }
  let part = u32(best.x);
  let mask = parts[part];
  let anchor = anchors[part];
  var ends = array<Six, 2>(ends6(fit(0xffffu ^ mask, rgb, 7.0)), ends6(fit(mask, rgb, 7.0)));
  var index : array<u32, 16>;
  var err = 0.0;
  for (var i = 0u; i < 16u; i++) {
    let l = ends[(mask >> i) & 1u].l;
    let p = place(i, rgb, l, 7.0);
    err += errorAt(i, rgb, l, p, 7.0);
    index[i] = u32(p);
  }
  if (err >= most) { return; }
  // One place of each part has 2 bits, so its high bit must be 0.
  let turn = vec2<bool>(index[0] >= 4u, index[anchor] >= 4u);
  for (var h = 0u; h < 2u; h++) { if (turn[h]) { let x = ends[h].a; ends[h].a = ends[h].b; ends[h].b = x; } }
  o = vec4u(0); at = 0u;
  put(2u, 2u); put(part, 6u);
  for (var c = 0u; c < 3u; c++) { for (var h = 0u; h < 2u; h++) { put(ends[h].a[c], 6u); put(ends[h].b[c], 6u); } }
  put(ends[0].low, 1u); put(ends[1].low, 1u);
  for (var i = 0u; i < 16u; i++) { put(select(index[i], 7u - index[i], turn[(mask >> i) & 1u]), select(3u, 2u, i == 0u || i == anchor)); }
}
// Mode 5: a line of 4 places for the colour, and one for alpha.
fn ownAlpha(most : f32) {
  let l = fit(0xffffu, rgb, 3.0);
  let r = range(3u);
  let a7 = vec3u(floor(l.a.xyz * 127.0 / 255.0 + 0.5));
  let b7 = vec3u(floor(l.b.xyz * 127.0 / 255.0 + 0.5));
  let stored = Line(vec4f(vec3f((a7 << vec3u(1u)) | (a7 >> vec3u(6u))), r.x), vec4f(vec3f((b7 << vec3u(1u)) | (b7 >> vec3u(6u))), r.y));
  var index : array<vec2u, 16>;
  var err = 0.0;
  for (var i = 0u; i < 16u; i++) {
    let c = place(i, rgb, stored, 3.0);
    let w = place(i, alpha, stored, 3.0);
    err += errorAt(i, rgb, stored, c, 3.0) + errorAt(i, alpha, stored, w, 3.0);
    index[i] = vec2u(u32(c), u32(w));
  }
  if (err >= most) { return; }
  // The first place of each line has 1 bit, so its high bit must be 0.
  let turn = index[0] >= vec2u(2u);
  let a = select(vec4u(a7, u32(r.x)), vec4u(b7, u32(r.y)), turn.xxxy);
  let b = select(vec4u(b7, u32(r.y)), vec4u(a7, u32(r.x)), turn.xxxy);
  o = vec4u(0); at = 0u;
  // The mode, and no exchange of a channel with alpha.
  put(32u, 6u); put(0u, 2u);
  for (var c = 0u; c < 4u; c++) { let n = select(7u, 8u, c == 3u); put(a[c], n); put(b[c], n); }
  for (var k = 0u; k < 2u; k++) {
    for (var i = 0u; i < 16u; i++) { put(select(index[i][k], 3u - index[i][k], turn[k]), select(2u, 1u, i == 0u)); }
  }
}
fn encode() {
  let err = oneLine();
  if (err < good_error) { return; }
  if (isOpaque()) { twoParts(err); } else { ownAlpha(err); }
}`;

const BC5 = `
fn channel(c : u32) {
  let r = range(c);
  put(u32(r.y), 8u); put(u32(r.x), 8u);
  for (var i = 0u; i < 16u; i++) {
    var p = 0u;
    if (r.y > r.x) { p = u32((r.y - t[i][c]) * 7.0 / (r.y - r.x) + 0.5); }
    // Code 0 is the first end and 1 the second. The codes 2 to 7 are the places between them.
    put(select(select(p + 1u, 1u, p == 7u), 0u, p == 0u), 3u);
  }
}
fn encode() { o = vec4u(0); at = 0u; channel(0u); channel(1u); }`;

const EAC = `
// The distances to the base of 5 of the 16 tables, and their numbers: \`eac_tried\` in blocks.zig.
const numbers = array<u32, 5>(15u, 11u, 2u, 0u, 13u);
const distances = array<array<f32, 8>, 5>(
  array(-3, -5, -7, -9, 2, 4, 6, 8), array(-2, -5, -7, -10, 1, 4, 6, 9), array(-2, -5, -8, -13, 1, 4, 7, 12),
  array(-3, -6, -9, -15, 2, 5, 8, 14), array(-1, -2, -3, -10, 0, 1, 2, 9));
fn channel(c : u32) -> vec2u {
  // The decoder gives numbers up to 2047.
  let r = range(c) * 2047.0 / 255.0;
  var least = 1e30;
  var found = vec2u(0);
  for (var k = 0u; k < 5u; k++) {
    let span = distances[k][7] - distances[k][3];
    let factor = clamp(ceil((r.y - r.x) / 8.0 / span - 0.1), 1.0, 15.0);
    // The middle of each table is at -0.5.
    let base = clamp(floor(((r.x + r.y) / 2.0 - 4.0 + 4.0 * factor) / 8.0 + 0.5), 0.0, 255.0);
    var values : array<f32, 8>;
    for (var m = 0u; m < 8u; m++) { values[m] = clamp(base * 8.0 + 4.0 + distances[k][m] * factor * 8.0, 0.0, 2047.0); }
    // High word first, as the format has it.
    var bits = vec2u((u32(base) << 24u) | (u32(factor) << 20u) | (numbers[k] << 16u), 0u);
    var err = 0.0;
    for (var i = 0u; i < 16u; i++) {
      // The texels go down the columns.
      let want = t[(i & 3u) * 4u + (i >> 2u)][c] * 2047.0 / 255.0;
      // The values in their order are 3 2 1 0 4 5 6 7, so three steps find the nearest.
      var code = 0u;
      if (want + want > values[0] + values[4]) {
        code = select(4u, 6u, want + want > values[5] + values[6]);
        code += u32(want + want > values[code] + values[code + 1u]);
      } else {
        code = select(0u, 2u, want + want < values[1] + values[2]);
        code += u32(want + want < values[code] + values[code + 1u]);
      }
      let e = want - values[code];
      err += e * e;
      let s = 45u - 3u * i;
      if (s >= 32u) { bits.x |= code << (s - 32u); } else { bits.y |= code << s; if (s > 29u) { bits.x |= code >> (32u - s); } }
    }
    if (err < least) { least = err; found = bits; }
  }
  return found;
}
fn turned(x : u32) -> u32 { return (x >> 24u) | ((x >> 8u) & 0xff00u) | ((x << 8u) & 0xff0000u) | (x << 24u); }
fn encode() { let r = channel(0u); let g = channel(1u); o = vec4u(turned(r.x), turned(r.y), turned(g.x), turned(g.y)); }`;

// ---------------------------------------------------------------- the tables of ASTC (its specification, 23)

// The numbers of the values of an end with \`bits\` bits and a trit, and the nearest value for each number.
function tritValues(bits) {
  const values = Array.from({ length: 3 << bits }, (_, code) => {
    const low = code & ((1 << bits) - 1);
    const a = low & 1 ? 0x1ff : 0;
    const h = low >> 1;
    const x = (code >> bits) * (bits === 6 ? 5 : 22) + (bits === 6 ? (h << 4) | (h >> 4) : (h << 6) | h);
    return (a & 0x80) | ((x ^ a) >> 2);
  });
  const near = Array.from({ length: 256 }, (_, v) => values.reduce((best, x, i) => (Math.abs(x - v) < Math.abs(values[best] - v) ? i : best), 0));
  return { values, near };
}
const bit = (v, k) => (v >> k) & 1;
// The bits for a group of digits: the inverse of \`digitsOf\`, which reads them.
function packings(base, count, codes, digitsOf) {
  const out = Array(base ** count).fill(0);
  for (let code = codes - 1; code >= 0; code--) out[digitsOf(code).reduceRight((n, digit) => n * base + digit, 0)] = code;
  return out;
}
function tritsOf(code) {
  let c = code & 31;
  let r3 = (code >> 5) & 3;
  let r4 = bit(code, 7);
  if (((code >> 2) & 7) === 7) [c, r3, r4] = [((code >> 3) & 28) | (code & 3), 2, 2];
  else if (r3 === 3) [r3, r4] = [bit(code, 7), 2];
  if ((c & 3) === 3) return [(bit(c, 3) << 1) | (bit(c, 2) & ~bit(c, 3)), bit(c, 4), 2, r3, r4];
  if (((c >> 2) & 3) === 3) return [c & 3, 2, 2, r3, r4];
  return [(bit(c, 1) << 1) | (bit(c, 0) & ~bit(c, 1)), (c >> 2) & 3, bit(c, 4), r3, r4];
}
function quintsOf(code) {
  if (((code >> 1) & 3) === 3 && ((code >> 5) & 3) === 0) {
    const not = 1 - bit(code, 0);
    return [4, 4, (bit(code, 0) << 2) | ((bit(code, 4) & not) << 1) | (bit(code, 3) & not)];
  }
  let last = (code >> 5) & 3;
  let c = code & 31;
  if (((code >> 1) & 3) === 3) [last, c] = [4, (code & 24) | ((~(code >> 5) & 3) << 1) | bit(code, 0)];
  return (c & 7) === 5 ? [c >> 3, 4, last] : [c & 7, c >> 3, last];
}
// Part \`number\` of the 1024 parts in two for blocks of 4 x 4, as 16 bits.
function astcPart(number) {
  const seed = number + 1024;
  let h = seed;
  h = Math.imul(h ^ (h >>> 15), 0xeede0891);
  h ^= h >>> 5;
  h += h << 16;
  h ^= h >>> 7;
  h ^= h >>> 3;
  h ^= h << 6;
  h ^= h >>> 17;
  const s = [0, 4, 8, 12].map((k, i) => {
    const v = (h >>> k) & 15;
    return (v * v) >> (i % 2 === (seed & 1) ? 5 : seed & 2 ? 4 : 5);
  });
  let bits = 0;
  for (let i = 0; i < 16; i++) {
    // A small block counts its texels twice.
    const [x, y] = [2 * (i & 3), 2 * (i >> 2)];
    if (((s[0] * x + s[1] * y + (h >>> 14)) & 63) < ((s[2] * x + s[3] * y + (h >>> 10)) & 63)) bits |= 1 << i;
  }
  return bits;
}
// The parts of ASTC that are nearest to those of BC7, each once: [number, bits].
function astcParts() {
  const count = (x) => { let n = 0; for (; x; x &= x - 1) n++; return n; };
  const all = Array.from({ length: 1024 }, (_, i) => astcPart(i));
  const found = new Map();
  for (const want of BC7_PARTS) {
    let least = 99;
    let number = 0;
    all.forEach((bits, i) => {
      if (!bits || bits === 0xffff) return;
      const off = count(bits ^ want);
      if (Math.min(off, 16 - off) < least) [least, number] = [Math.min(off, 16 - off), i];
    });
    found.set(Math.min(all[number], 0xffff ^ all[number]), [number, all[number]]);
  }
  return [...found.values()];
}

const astc = () => {
  const [six, four, parts] = [tritValues(6), tritValues(4), astcParts()];
  return `
${byteTable('value6', six.values)}${byteTable('near6', six.near)}${byteTable('value4', four.values)}${byteTable('near4', four.near)}
${byteTable('trits', packings(3, 5, 256, tritsOf))}${byteTable('quints', packings(5, 3, 128, quintsOf))}
const parts = ${list('u32', parts.map(([number, bits]) => bits))};
const numbers = ${list('u32', parts.map(([number]) => number))};
${BEST_PART}
struct Ends { a : vec4u, b : vec4u, l : Line }
// The nearest ends with \`bits\` bits and a trit, the darker one first: another order tells the decoder that blue
// is stored in another way.
fn ends(l : Line, bits : u32) -> Ends {
  var e = Ends(vec4u(0), vec4u(0), l);
  for (var c = 0u; c < 4u; c++) {
    let a = u32(l.a[c] + 0.5);
    let b = u32(l.b[c] + 0.5);
    if (bits == 6u) {
      e.a[c] = near6(a); e.b[c] = near6(b);
      e.l.a[c] = f32(value6(e.a[c])); e.l.b[c] = f32(value6(e.b[c]));
    } else {
      e.a[c] = near4(a); e.b[c] = near4(b);
      e.l.a[c] = f32(value4(e.a[c])); e.l.b[c] = f32(value4(e.b[c]));
    }
  }
  if (dot(e.l.b, rgb) < dot(e.l.a, rgb)) { return Ends(e.b, e.a, Line(e.l.b, e.l.a)); }
  return e;
}
// The ends in groups of 5 values whose trits share 8 bits.
fn putEnds(e : Ends, channels : u32, bits : u32) {
  let low = (1u << bits) - 1u;
  for (var i = 0u; i < 2u * channels; i += 5u) {
    let n = min(5u, 2u * channels - i);
    var v : array<u32, 5>;
    var together = 0u;
    var unit = 1u;
    for (var k = 0u; k < n; k++) {
      let c = (i + k) >> 1u;
      v[k] = select(e.a[c], e.b[c], ((i + k) & 1u) == 1u);
      together += (v[k] >> bits) * unit;
      unit *= 3u;
    }
    let coded = trits(together);
    // The bits of the shared 8 that follow each value.
    let first = array<u32, 5>(0u, 2u, 4u, 5u, 7u);
    let count = array<u32, 5>(2u, 2u, 1u, 2u, 1u);
    for (var k = 0u; k < n; k++) { put(v[k] & low, bits); put((coded >> first[k]) & ((1u << count[k]) - 1u), count[k]); }
  }
}
// The places fill a block from its last bit down.
fn placesFirst() { o = reverseBits(o.wzyx); at = 0u; }
// One line, of 16 places for an opaque block and of 8 with alpha.
fn oneLine(is_opaque : bool) -> f32 {
  let channels = select(4u, 3u, is_opaque);
  let keep = select(all4, rgb, is_opaque);
  let steps = select(7.0, 15.0, is_opaque);
  let e = ends(fit(0xffffu, keep, steps), 6u);
  o = vec4u(0); at = 0u;
  var err = 0.0;
  for (var i = 0u; i < 16u; i++) {
    let p = place(i, keep, e.l, steps);
    err += errorAt(i, keep, e.l, p, steps);
    put(u32(p), select(3u, 4u, is_opaque));
  }
  placesFirst();
  put(select(${0b00001010011}u, ${0b01001000010}u, is_opaque), 11u); put(0u, 2u); put(select(12u, 8u, is_opaque), 4u);
  putEnds(e, channels, 6u);
  return err;
}
// A line of 4 places for the colour, and one for alpha.
fn ownAlpha(most : f32) {
  var l = fit(0xffffu, rgb, 3.0);
  let r = range(3u);
  l.a.w = r.x; l.b.w = r.y;
  let e = ends(l, 4u);
  let kept = o;
  o = vec4u(0); at = 0u;
  var err = 0.0;
  for (var i = 0u; i < 16u; i++) {
    let c = place(i, rgb, e.l, 3.0);
    let w = place(i, alpha, e.l, 3.0);
    err += errorAt(i, rgb, e.l, c, 3.0) + errorAt(i, alpha, e.l, w, 3.0);
    put(u32(c), 2u); put(u32(w), 2u);
  }
  if (err >= most) { o = kept; return; }
  placesFirst();
  put(${0b10001000010}u, 11u); put(0u, 2u); put(12u, 4u);
  putEnds(e, 4u, 4u);
  // Below the places: the second line is for channel 3.
  o.y |= 3u << 30u;
}
// Two parts, each with a line of 5 places and ends of 5 bits. Opaque.
fn twoParts(most : f32) {
  let best = bestPart(${parts.length}u);
  if (best.y >= most) { return; }
  let part = u32(best.x);
  let mask = parts[part];
  var a : array<vec3u, 2>;
  var b : array<vec3u, 2>;
  var lines : array<Line, 2>;
  for (var h = 0u; h < 2u; h++) {
    let l = fit(select(mask, 0xffffu ^ mask, h == 0u), rgb, 4.0);
    a[h] = vec3u(floor(l.a.xyz * 31.0 / 255.0 + 0.5));
    b[h] = vec3u(floor(l.b.xyz * 31.0 / 255.0 + 0.5));
    lines[h] = Line(vec4f(vec3f((a[h] << vec3u(3u)) | (a[h] >> vec3u(2u))), 255.0), vec4f(vec3f((b[h] << vec3u(3u)) | (b[h] >> vec3u(2u))), 255.0));
    if (dot(lines[h].b, rgb) < dot(lines[h].a, rgb)) {
      lines[h] = Line(lines[h].b, lines[h].a);
      let x = a[h]; a[h] = b[h]; b[h] = x;
    }
  }
  var index : array<u32, 16>;
  var err = 0.0;
  for (var i = 0u; i < 16u; i++) {
    let l = lines[(mask >> i) & 1u];
    let p = place(i, rgb, l, 4.0);
    err += errorAt(i, rgb, l, p, 4.0);
    index[i] = u32(p);
  }
  if (err >= most) { return; }
  o = vec4u(0); at = 0u;
  for (var g = 0u; g < 15u; g += 3u) { put(quints(index[g] + 5u * index[g + 1u] + 25u * index[g + 2u]), 7u); }
  put(index[15], 3u);
  placesFirst();
  // Both parts have the same kind of ends.
  put(${0b00001010010}u, 11u); put(1u, 2u); put(numbers[part], 10u); put(0u, 2u); put(8u, 4u);
  for (var h = 0u; h < 2u; h++) { for (var c = 0u; c < 3u; c++) { put(a[h][c], 5u); put(b[h][c], 5u); } }
}
fn encode() {
  let is_opaque = isOpaque();
  let err = oneLine(is_opaque);
  if (err < good_error) { return; }
  if (is_opaque) { twoParts(err); } else { ownAlpha(err); }
}`;
};

const SHADERS = { bc7: BC7, bc5: BC5, eac: EAC, get 'astc-4x4'() { return astc(); } };

// The result of `f`, which does not wait. Throws the status 8 or 9 of an error of the device in it.
async function scoped(env, device, f) {
  const result = await env.scoped(device, f);
  if (Array.isArray(result)) throw result;
  return result;
}
