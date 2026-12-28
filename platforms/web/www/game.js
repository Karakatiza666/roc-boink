// game.js: the frame loop of core Frame and the GPU command list on the web (docs/design/gpu-game-design.md
// 4.4 and 5.4, contract 1 of core Encoder). gpu.js loads it (the page's add-on `game`) for kinds 136
// and 138 (a command list from a task, and the wait for a sent one), kind 137 (the limits) and the
// frame loop of an app with a `game` (kind 0, from runtime.js), and gives it its handle table:
// `game(k, num, text, body, ac, env)`, env `{ h, get, device, names, free, addon, task, lost,
// root }`. An app with neither loads none of it. The
// render records of a list are checked and encoded by render.js, which only an app that draws has.
//
// A list runs whole or not at all (R12): every record is checked before the first is encoded.
// But the direct writes are not part of the submit: when the GPU library rejects a list that the
// check passed, their bytes still land.
// One list is one command encoder and one submit; with a render pass after a `ReadBuffer` it is
// two (R13): the first ends after the last read before the first pass, and its map starts at
// once, so a read does not wait for the render work. A later record sees the bytes of a
// `WriteBuffer` or `WriteTexture` and an earlier one does not: they go straight to the target
// with the queue when no earlier record of the submit used it, else into one upload buffer and a
// copy at the record's place. Compute bind groups and texture views are cached (gpu.js). A list
// of the frame loop has no error scope in a release build. `ReadBuffer` copies into a slab of the ring (at most 8; a full ring
// answers 12, Refused, and the list still runs); a mapped slab gives its answers in ask order to
// the next turn (`Frame.Raw.readbacks`), and to an arrival turn at once when the last turn asked
// for one (`on_arrival`). The `Post` records of a
// frame go to the services of jobs.js at once, with no GPU; their answers are `Frame.Raw.mail`,
// and arrive as readbacks do. A port that is not open answers 12. jobs.js reports a lost port and
// one that falls behind. A port from 0x80000000 up is a host service ("Host services" below). A pass with a depth texture of another size than its target is skipped
// and reported (`PassInvalid`); a `BeginPass` in an arrival turn is `CommandInvalid` (T5).
// `DispatchIndirect` and the indirect draws need a buffer of the `Indirect` usage. A task's list
// sends no `Post`. The answer of a `TimeSections` comes after those of the reads of its list.
//
// The turn (`frame` in host.zig): x.frame(0) gives the surface name, x.frame(1) whether an update
// ran since the last turn (an `Idle` loop starts again then), x.frame(P) runs one turn with the
// 10 words at P: [ptr, len] of `fixed`, `events`, `readbacks` and `mail`, js_alloc blocks, then
// the ns of the last call (a check host reports them). The call takes the last three lists
// ([0, 0]: empty). `fixed` stays the loop's. An `Idle` loop asks no animation frame until runtime.js tells it
// of an update. The answer: [commands ptr, len, 1 Continue, on_arrival, 1 when the turn refreshed
// the view (`changed`)].
//
// Host services (packages/core/Audio.roc and Controls.roc `port`). `ports` on the object
// `root[Symbol.for('boink.services')]` is a Map from a port, 0x80000000 or above, to
// `{ post, fill }`:
//   post(bytes)  a `Post` of the frame list, of a vsync or an arrival turn. The bytes are the
//                service's own. It gives no mail. A post to a port that is not in the map is ignored.
//   fill(fixed, vsync, canvas, width, height)
//                write the service's words of the 200 of `Frame.Raw.fixed` (a Uint32Array of zeros
//                but for the words of the loop and of controls.js), before each turn. `canvas` is the
//                surface element or null, `width` and `height` its size in device pixels.
//                Edges and motion go to a vsync turn only.
// audio.js puts its service there when the app opens the mixer. The loop makes the one of
// devices.js. With an empty map, `fixed` has its first 37 words only.

const RING = 8;
const READ_BYTES = 4194304;
const READ_RECORDS = 256;
const pad4 = (n) => Math.ceil(n / 4) * 4;
const pow2 = (n) => 2 ** Math.ceil(Math.log2(Math.max(n, 256)));
const wide = (n) => [n % 2 ** 32, Math.floor(n / 2 ** 32)];
const utf8 = new TextEncoder();
// The bytes of a texel, or of a block of 4x4 texels (`blockSide`).
const TEXEL = { r8unorm: 1, rg8unorm: 2, rgba8unorm: 4, 'rgba8unorm-srgb': 4, bgra8unorm: 4, 'bgra8unorm-srgb': 4, rg16float: 4, rgba16float: 8, rg11b10ufloat: 4, r32float: 4, rgba32float: 16, 'bc5-rg-unorm': 16, 'bc7-rgba-unorm': 16, 'bc7-rgba-unorm-srgb': 16, 'astc-4x4-unorm': 16, 'astc-4x4-unorm-srgb': 16 };
const blockSide = (format) => (/^(bc|astc)/.test(format) ? 4 : 1);
// The words of `Frame.Raw.fixed`, and those that a page without host services sends.
const FIXED_WORDS = 200;
const BASE_WORDS = 37;
const DEVICES_PORT = 0x80000002;
// The passes of a list that get times: the most that one query set holds.
const TIMED_PASSES = 2048;
const text8 = new TextDecoder();
// The state of one handle table (one gpu.js instance): the upload buffer, the slab ring, the
// submits whose answers are not given yet (in ask order), the answers, reports and mail kept
// for the next turn, and `wake` (the arrival turn of the loop).
// The render records (BeginPass to SetScissor) of the add-on `render` (render.js); null on a page
// without it: an app with no core Render, `sampler!` or `target!`.
let renderer = null;
// The facts of core Controls, of the add-on `controls` (controls.js); null as `renderer` is.
let reader = null;
// Makes the host service of the devices, of the add-on `devices` (devices.js); null as `renderer` is.
let devices = null;
const states = new WeakMap();
// The bytes at the frame boundary since the page started (perf-010 T7; a test reads them with
// `(await import('/game.js')).copies`): the frame lists given to the replay, bytes of them
// copied (a list kept for a device that is not open yet, the bytes of a post, the rows of a
// texture write repacked, the words of a kept dispatch record), the bytes of `Frame.Raw`
// lists, and bytes copied for them (each answer record from its mapped slab, each list into
// its wasm block). A write from the list's own memory is not counted: the queue copies it.
export const copies = [0, 0, 0, 0];
const stateOf = (env) => {
  let s = states.get(env.h);
  // `n`: the last ticket. `end`: when the last task list ended. `open`: the ends of the task lists
  // in flight, for a lost device.
  if (!s) states.set(env.h, (s = { up: null, slabs: [], times: null, jobs: [], arrived: [], reports: [], mail: [], wake: null, lostSeen: false, n: 0, end: 0, open: new Set() }));
  return s;
};

export async function game(k, num, text, body, ac, env) {
  renderer ??= await env.addon('render').then((m) => m.records, () => null);
  reader ??= await env.addon('controls').then((m) => m.controls, () => null);
  devices ??= await env.addon('devices').then((m) => m.service, () => null);
  const s = stateOf(env);
  if (!k) return loop(num, text, body, env, s);
  return task(k, num, body, ac, env, s);
}

// A report record of `Frame.Raw.events`: op, then words, then a text with its byte count.
function report(s, op, words, msg) {
  const t = utf8.encode(msg);
  const r = new Uint32Array(2 + words.length + pad4(t.length) / 4);
  r.set([op | (r.length << 16), ...words, t.length]);
  new Uint8Array(r.buffer).set(t, 4 * (2 + words.length));
  s.reports.push(r);
}

// One answer record (CMDS 4.3): length, tag, stamp, frame, status, byte count, the bytes.
function answer(tag, stamp, frame, status, bytes) {
  const n = bytes ? bytes.length : 0;
  copies[3] += n;
  const r = new Uint32Array(8 + pad4(n) / 4);
  r.set([r.length, tag, ...wide(stamp), ...wide(frame), status, n]);
  if (n) new Uint8Array(r.buffer).set(bytes, 32);
  return r;
}

// A list of records with the contract word first.
function listOf(records, make = (n) => new Uint8Array(n)) {
  let n = 4;
  for (const r of records) n += r.byteLength;
  const out = make(n);
  out.set([1, 0, 0, 0]);
  let at = 4;
  for (const r of records) {
    out.set(new Uint8Array(r.buffer, r.byteOffset, r.byteLength), at);
    at += r.byteLength;
  }
  return out;
}

// Check every record of `b` (a Uint8Array) on device `d`: the plan, or `{ at, why, status }`
// (9 CommandInvalid, 3 Unsupported) for the first bad record, `at` its index from 0.
// `memo`: the dispatch records of the last list that this caller checked, kept by their place among
// the dispatches. A record with the same words, and no handle freed or remade since, is used again.
function check(b, d, env, arrival, memo) {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  const n = b.byteLength - (b.byteLength % 4);
  const w = (at) => v.getUint32(at, true);
  const big = (at) => w(at) + w(at + 4) * 2 ** 32;
  const plan = [];
  const reports = [];
  // The open render pass: null, or { skip } (a skipped pass is checked, not run).
  let pass = null;
  let reads = 0;
  let readBytes = 0;
  let upload = 0;
  let dispatches = 0;
  // The sections of `TimeSections`: how many, whether the last one is an open run of dispatches,
  // the records in one, and whether the list asks for times.
  let sections = 0;
  let run = false;
  let timedRecords = 0;
  let timed = false;
  const sectionOfDispatch = () => {
    if (!run) sections++;
    run = true;
    timedRecords++;
    return sections - 1;
  };
  if (n < 4 || w(0) !== 1) return { at: 0, why: `contract ${n < 4 ? 'missing' : w(0)}: this host knows contract 1`, status: 9 };
  const max = d.limits;
  let i = 0;
  for (let at = 4; at < n; i++) {
    const bad = (why, status = 9) => ({ at: i, why, status });
    const head = w(at);
    const op = head & 0xffff;
    let len = head >>> 16;
    let a = at + 4;
    if (len === 0) {
      if (at + 8 > n) return bad('the long form has no length');
      len = w(at + 4);
      a += 4;
      if (len < 2) return bad(`the long form length ${len}`);
    }
    const end = at + 4 * len;
    if (end > n) return bad(`${len} words past the end of the list`);
    const dispatch = (op >= 0x0203 && op <= 0x0205) || op === 0x0209;
    let slot = -1;
    if (dispatch && !pass) {
      slot = dispatches++;
      const m = memo?.[slot];
      if (m && m.epoch === env.cache.epoch && m.w.length === (end - at) / 4 && m.w.every((x, j) => x === w(at + 4 * j))) {
        m.r.section = sectionOfDispatch();
        plan.push(m.r);
        at = end;
        continue;
      }
    }
    const start = at;
    const args = (end - a) / 4;
    const arg = (j) => w(a + 4 * j);
    const big2 = (j) => big(a + 4 * j);
    const want = (k) => (args === k ? null : bad(`${args} argument words for ${k}`));
    const buf = (id) => env.get(id, 'buffer');
    const r = { op, i, a };
    // The buffer of the `size` bytes of indirect arguments at `off`, or why it is not one.
    const indirect = (id, off, size) => {
      const t = buf(id);
      if (!t) return `stale or wrong buffer ${id}`;
      if (!(t.obj.usage & GPUBufferUsage.INDIRECT)) return `buffer ${id} has no Indirect usage`;
      return off % 4 || off + size > t.len ? `indirect ${off}+${size} of ${t.len} bytes (offset: a multiple of 4)` : t;
    };
    at = end;
    if (op >> 8 === 1) {
      if (arrival && op === 0x0101) return bad('a render pass in the list of an arrival turn');
      if (!renderer) return bad('render ops without the add-on "render"', 3);
      const c = { op, i, a, r, v, arg, big2, want, bad, buf, indirect, env, pass, reports };
      const e = renderer.check(c);
      if (e) return e;
      pass = c.pass;
      if (op === 0x0101) {
        r.section = sections++;
        run = false;
        timedRecords++;
      }
      if (!pass.skip) plan.push(r);
      if (op === 0x0102) pass = null;
      continue;
    }
    if (pass && op >> 8 === 2) return bad('a compute, write or copy record inside a render pass');
    if (op === 0x0201) {
      const count = arg(3);
      const e = want(4 + pad4(count) / 4);
      if (e) return e;
      const t = buf(arg(0));
      if (!t) return bad(`stale or wrong buffer ${arg(0)}`);
      const off = big2(1);
      if (off % 4 || off + count > t.len) return bad(`write ${off}+${count} of ${t.len} bytes (offset: a multiple of 4)`);
      Object.assign(r, { t, off, count, data: a + 16, up: upload });
      upload += pad4(count);
    } else if (op === 0x0202) {
      const count = arg(6);
      const e = want(9 + pad4(count) / 4);
      if (e) return e;
      const tex = env.get(arg(0), 'texture');
      const t = tex?.obj;
      if (!t) return bad(`stale or wrong texture ${arg(0)}`);
      const [x, y, w, h, bpr, level, layer] = [arg(1), arg(2), arg(3), arg(4), arg(5), arg(7), arg(8)];
      const side = blockSide(t.format);
      // The bytes of a row of texels, or of a row of blocks, and the rows.
      const row = (w / side) * TEXEL[t.format];
      const rows = h / side;
      if (!row || !(t.usage & GPUTextureUsage.COPY_DST) || t.dimension !== '2d' || t.sampleCount !== 1) return bad(`texture ${arg(0)}: a 2D color texture with CopyDst and one sample`);
      if (level >= t.mipLevelCount || layer >= t.depthOrArrayLayers) return bad(`level ${level} and layer ${layer} of a texture with ${t.mipLevelCount} levels and ${t.depthOrArrayLayers} layers`);
      if ([x, y, w, h].some((v) => v % side)) return bad(`write ${x},${y} ${w}x${h}: not in blocks of ${side}x${side} texels`);
      // The last block of a level can go past its edge.
      const [tw, th] = [t.width, t.height].map((v) => Math.ceil(Math.max(1, v >> level) / side) * side);
      if (!h || x + w > tw || y + h > th) return bad(`write ${x},${y} ${w}x${h} of a ${tw}x${th} texture`);
      if (bpr < row || count < bpr * (rows - 1) + row) return bad(`${count} bytes with ${bpr} bytes a row for ${w}x${h} texels`);
      const pitch = Math.ceil(row / 256) * 256;
      const up = Math.ceil(upload / 256) * 256;
      Object.assign(r, { tex, to: { texture: t, mipLevel: level, origin: [x, y, layer] }, w, h, row, rows, bpr, pitch, data: a + 36, up });
      upload = up + pitch * rows;
    } else if (dispatch) {
      const fixed = op === 0x0203 ? 3 : 5;
      const ents = arg(fixed - 1);
      const each = op === 0x0205 || op === 0x0209 ? 5 : 1;
      const e = want(fixed + each * ents);
      if (e) return e;
      const p = env.get(arg(0), 'pipeline');
      if (!p) return bad(`stale or wrong pipeline ${arg(0)}`);
      if (ents !== p.binds.length) return bad(`${ents} entries for ${p.binds.length} bindings`);
      const groups = op === 0x0209 ? [] : op === 0x0203 ? [Math.ceil(arg(1) / p.wg), 1, 1] : op === 0x0204 ? [Math.ceil(arg(1) / p.wg), arg(2), arg(3)] : [arg(1), arg(2), arg(3)];
      if (groups.some((g) => g > max.maxComputeWorkgroupsPerDimension)) return bad(`${groups.join(' by ')} workgroups, over ${max.maxComputeWorkgroupsPerDimension} in one dimension`);
      const entries = [];
      const access = new Map();
      // The resources, and the key of the bind group (gpu.js).
      const uses = [];
      let key = `${p.id}`;
      const bind = (x, resource, off, size) => {
        entries.push({ binding: p.binds[uses.length].slot, resource });
        uses.push(x);
        key += `,${x.id},${x.gen ?? 0},${off},${size}`;
      };
      for (let j = 0; j < ents; j++) {
        const q = fixed + each * j;
        const bnd = p.binds[j];
        const x = env.h.get(arg(q));
        if (!x || !['buffer', 'texture', 'surface'].includes(x.kind)) return bad(`entry ${j}: stale or wrong handle ${arg(q)}`);
        if (x.t) return bad(`entry ${j}: a Target surface is not a kernel resource`);
        if ((bnd.access === 's') !== (x.kind !== 'buffer')) return bad(`entry ${j}: ${x.kind} for access ${bnd.access}`);
        const off = each > 1 ? big2(q + 1) : 0;
        const size0 = each > 1 ? big2(q + 3) : 0;
        if (x.kind !== 'buffer') {
          if (off || size0) return bad(`entry ${j}: a ${x.kind} has offset 0 and size 0`);
          bind(x, env.view(x), 0, 0);
          continue;
        }
        const size = size0 || x.len - off;
        if (off % 256) return bad(`entry ${j}: offset ${off} is not a multiple of 256`);
        if (size <= 0 || size % 4 || off + size > x.len) return bad(`entry ${j}: window ${off}+${size} of ${x.len} bytes`);
        if (size > max.maxStorageBufferBindingSize) return bad(`entry ${j}: ${size} bytes, over the binding limit ${max.maxStorageBufferBindingSize}`);
        if (bnd.stride > 0 && size % bnd.stride) return bad(`entry ${j}: ${size} bytes is not a multiple of the stride ${bnd.stride}`);
        const was = access.get(x);
        if (was && was !== bnd.access) return bad(`entry ${j}: buffer ${arg(q)} is bound r and rw in one dispatch`);
        access.set(x, bnd.access);
        bind(x, each > 1 ? { buffer: x.obj, offset: off, size } : { buffer: x.obj }, off, each > 1 ? size : x.obj.size);
      }
      if (op === 0x0209) {
        const t = indirect(arg(1), big2(2), 12);
        if (typeof t === 'string') return bad(t);
        if (access.get(t) === 'rw') return bad(`the indirect buffer ${arg(1)} is bound rw in this dispatch`);
        Object.assign(r, { t, off: big2(2) });
        uses.push(t);
      }
      Object.assign(r, { p, groups, entries, uses, key, section: sectionOfDispatch() });
      if (memo) memo[slot] = { epoch: env.cache.epoch, w: new Uint32Array(b.slice(start, end).buffer), r }, copies[1] += end - start;
    } else if (op === 0x0206) {
      const e = want(8);
      if (e) return e;
      const [src, dst] = [buf(arg(0)), buf(arg(3))];
      if (!src || !dst) return bad(`stale or wrong buffer ${src ? arg(3) : arg(0)}`);
      const [so, to, count] = [big2(1), big2(4), big2(6)];
      if (so % 4 || to % 4 || count % 4 || so + count > src.len || to + count > dst.len) return bad(`copy ${so}+${count} of ${src.len} bytes to ${to} of ${dst.len} (multiples of 4)`);
      if (src === dst) return bad('a copy from a buffer into itself (WebGPU and wgpu refuse it)');
      Object.assign(r, { src, dst, so, to, count, uses: [src, dst] });
    } else if (op === 0x0207) {
      const e = want(5);
      if (e) return e;
      const t = buf(arg(0));
      if (!t) return bad(`stale or wrong buffer ${arg(0)}`);
      const off = big2(1);
      const count = big2(3) || t.obj.size - off;
      if (off % 4 || count % 4 || off + count > t.obj.size) return bad(`clear ${off}+${count} of ${t.len} bytes (multiples of 4)`);
      Object.assign(r, { t, off, count, uses: [t] });
    } else if (op === 0x0208) {
      const e = want(7);
      if (e) return e;
      const t = buf(arg(0));
      if (!t) return bad(`stale or wrong buffer ${arg(0)}`);
      const [off, count] = [big2(1), arg(3)];
      if (off % 4 || off + count > t.len) return bad(`read ${off}+${count} of ${t.len} bytes (offset: a multiple of 4)`);
      if (++reads > READ_RECORDS || (readBytes += count) > READ_BYTES) return bad(`a list reads at most ${READ_RECORDS} times and ${READ_BYTES} bytes`);
      Object.assign(r, { t, off, count, tag: arg(4), stamp: big2(5), uses: [t] });
    } else if (op === 0x0401) {
      const count = arg(0);
      const e = want(1 + pad4(count) / 4);
      if (e) return e;
      r.label = text8.decode(b.subarray(a + 4, a + 4 + count));
      run = false;
    } else if (op === 0x0402) {
      const e = want(3);
      if (e) return e;
      if (++reads > READ_RECORDS) return bad(`a list reads at most ${READ_RECORDS} times`);
      Object.assign(r, { tag: arg(0), stamp: big2(1) });
      timed = true;
    } else if (op === 0x0601) {
      const count = arg(3);
      const e = want(4 + pad4(count) / 4);
      if (e) return e;
    } else return bad(`unknown op 0x${op.toString(16)}`);
    plan.push(r);
  }
  if (pass) return { at: i, why: 'the list ends inside a render pass', status: 9 };
  // R13: the submit ends after the last read before the first render pass.
  const first = plan.findIndex((r) => r.op === 0x0101);
  const split = first < 0 ? -1 : plan.slice(0, first).findLastIndex((r) => r.op === 0x0208);
  return { plan, upload, readBytes: readBytes + (timed ? 16 * timedRecords : 0), reports, split, sections, timedRecords: timed ? timedRecords : 0 };
}

// Call `f(op, arg, words, at)` for each record of list `b` (`arg(j)` its j-th argument word, `at`
// their byte offset): false when the framing is broken or `f` gives false.
function records(b, f) {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  const n = b.byteLength - (b.byteLength % 4);
  if (n < 4 || v.getUint32(0, true) !== 1) return false;
  for (let at = 4; at < n; ) {
    const head = v.getUint32(at, true);
    let len = head >>> 16;
    let a = at + 4;
    if (!len) {
      len = at + 8 <= n ? v.getUint32(a, true) : 0;
      a += 4;
    }
    const end = at + 4 * len;
    if (end < a || end > n || f(head & 0xffff, (j) => v.getUint32(a + 4 * j, true), (end - a) / 4, a) === false) return false;
    at = end;
  }
  return true;
}

// The reads of a list that did not run: `status` each, in order.
const unrun = (b, frame, status) => {
  const out = [];
  records(b, (op, w, words) => {
    // The tag of `ReadBuffer` and of `TimeSections`; the stamp is after it.
    const tag = op === 0x0208 && words === 7 ? 4 : op === 0x0402 && words === 3 ? 0 : -1;
    if (tag >= 0) out.push(answer(w(tag), w(tag + 1) + w(tag + 2) * 2 ** 32, frame, status));
  });
  return out;
};

// The posts of list `b`, [port, stamp, bytes] each, and whether the GPU has work in it. As on
// the native hosts, none go from a broken list or from a render pass in an arrival list.
function route(b, arrival) {
  const posts = [];
  let gpu = false;
  let pass = false;
  const ok = records(b, (op, w, words, a) => {
    if (op === 0x0601) {
      if (words < 4 || words !== 4 + pad4(w(3)) / 4) return false;
      posts.push([w(0), w(1) + w(2) * 2 ** 32, b.slice(a + 16, a + 16 + w(3))]);
      copies[1] += w(3);
    } else if (op !== 0x0401) {
      if (op !== 0x0402 && (op < 0x0101 || op > 0x0209 || (op > 0x010c && op < 0x0201))) return false;
      gpu = true;
      pass ||= arrival && op === 0x0101;
    }
  });
  return { posts: ok && !pass ? posts : [], gpu: gpu || !ok };
}

// A slab of the ring of at least `need` bytes, or null when 8 are in use.
function slabFor(s, d, need) {
  let x = s.slabs.find((t) => !t.busy);
  if (!x && s.slabs.length < RING) s.slabs.push((x = { buf: null, size: 0, busy: false }));
  if (!x) return null;
  if (x.size < need) {
    x.buf?.destroy();
    x.size = pow2(need);
    x.buf = d.createBuffer({ size: x.size, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
  }
  x.busy = true;
  return x;
}

// The times of the passes of one list with `count` timed records at most. `writes(section)`: the
// `timestampWrites` of the next pass. `resolve(e, to, at)` writes the pairs of all passes into
// buffer `to` and gives their byte count; `sum(pairs)` is the answer: the ns of each of `sections`
// sections. Null on a device without timestamps. The query set is kept for the next list.
function passTimes(s, d, count, sections) {
  if (!count || !d.features.has('timestamp-query')) return null;
  const most = Math.min(count, TIMED_PASSES);
  if (!(s.times?.passes >= most)) {
    s.times?.set.destroy();
    s.times?.buf.destroy();
    const passes = Math.min(pow2(most), TIMED_PASSES);
    s.times = { passes, set: d.createQuerySet({ type: 'timestamp', count: 2 * passes }), buf: d.createBuffer({ size: 16 * passes, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC }) };
  }
  const { set, buf } = s.times;
  // The section of each pass so far.
  const passes = [];
  return {
    writes(section) {
      if (passes.length === most) return undefined;
      const i = 2 * (passes.push(section) - 1);
      return { querySet: set, beginningOfPassWriteIndex: i, endOfPassWriteIndex: i + 1 };
    },
    resolve(e, to, at) {
      if (!passes.length) return 0;
      e.resolveQuerySet(set, 0, 2 * passes.length, buf, 0);
      e.copyBufferToBuffer(buf, 0, to, at, 16 * passes.length);
      return 16 * passes.length;
    },
    sum(pairs) {
      const at = new BigUint64Array(pairs.slice().buffer);
      const ns = new BigUint64Array(sections);
      passes.forEach((section, i) => at[2 * i + 1] > at[2 * i] && (ns[section] += at[2 * i + 1] - at[2 * i]));
      return new Uint8Array(ns.buffer);
    },
  };
}

// Encode and submit a checked plan of list `b`, in one submission, or two split after the
// record `c.split` (R13). `take()` gives the slab of one submission to read into (null: a full
// ring), called at its first read. One job for each submission, in order: { done } resolves with
// `{ err, records }` once the GPU and the map are done: the error of the GPU library (or null)
// and the answers, in ask order. `scoped`: with error scopes (a task's list, and every list of a
// check build). Without them `err` stays null, and the reads of a submission after which the
// device told of an error answer 9.
// A write goes straight to its target when no command of the submission used the target before
// it (`sub` of the handle); else into the upload buffer, with a copy at its place.
function encode(s, d, env, b, c, frame, take, scoped, mark) {
  const cache = env.cache;
  const serial = ++cache.serial;
  const { made, dispatches } = cache;
  let sub;
  let up = null;
  const upload = () => {
    if (up) return up;
    if (!s.up || s.up.size < c.upload) {
      const old = s.up;
      s.up = d.createBuffer({ size: pow2(c.upload), usage: GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST });
      if (old) d.queue.onSubmittedWorkDone().then(() => old.destroy());
    }
    return (up = s.up);
  };
  const jobs = [];
  let e = null;
  let pass = null;
  // The section of the open compute pass.
  let section = -1;
  let draw = null;
  const times = passTimes(s, d, c.timedRecords, c.sections);
  // The `TimeSections` records: their answers come from the last submission.
  const asked = [];
  let slab;
  let reads;
  let at;
  const begin = () => {
    if (scoped) {
      d.pushErrorScope('out-of-memory');
      d.pushErrorScope('validation');
    }
    sub = ++cache.sub;
    e = d.createCommandEncoder();
    mark?.(e, 0);
    [slab, reads, at] = [undefined, [], 0];
  };
  const out = () => pass && (pass.end(), (pass = null));
  // Submit, and start the map of this submission's reads at once.
  const submit = () => {
    out();
    mark?.(e, 1);
    const told = env.errors.n;
    d.queue.submit([e.finish()]);
    const scope = scoped ? Promise.all([d.popErrorScope(), d.popErrorScope()]).then(([v, m]) => v || m) : null;
    const [x, list, used] = [slab, reads, at];
    const mapped = x && used ? x.buf.mapAsync(GPUMapMode.READ, 0, used).then(() => true, () => false) : true;
    const done = (async () => {
      const err = scope && (await scope);
      if (err) cache.failed(serial);
      const status = x && !(await mapped) ? 11 : 0;
      const map = x && used && !status;
      const failed = err || env.errors.n !== told;
      const bytes = map && !failed ? new Uint8Array(x.buf.getMappedRange(0, used)) : null;
      // The bytes of the mapped slab go straight into the answer records.
      const records = list.map((r) => {
        const code = status || (failed ? 9 : r.status);
        const read = code === 200 ? bytes?.subarray(r.at, r.at + r.count) : null;
        return answer(r.tag, r.stamp, frame, code, code === 200 && r.times ? r.times.sum(read ?? new Uint8Array()) : read);
      });
      if (map) x.buf.unmap();
      if (x) x.busy = false;
      return { err, records };
    })();
    jobs.push({ done });
  };
  begin();
  for (const [index, r] of c.plan.entries()) {
    r.uses?.forEach((u) => (u.sub = sub));
    if ((r.op >= 0x0203 && r.op <= 0x0205) || r.op === 0x0209) {
      if (times && r.section !== section) out();
      section = r.section;
      pass ??= e.beginComputePass({ timestampWrites: times?.writes(section) });
      pass.setPipeline(r.p.obj);
      let g = r.bound;
      if (!g || g.dead) g = r.bound = cache.get(r.key) ?? cache.add(r.key, d.createBindGroup({ layout: r.p.obj.getBindGroupLayout(0), entries: r.entries }));
      g.used = serial;
      cache.dispatches++;
      pass.setBindGroup(0, g.group);
      if (r.op === 0x0209) pass.dispatchWorkgroupsIndirect(r.t.obj, r.off);
      else if (r.groups.every((g) => g > 0)) pass.dispatchWorkgroups(...r.groups);
    } else if (r.op === 0x0401) {
      (draw ?? pass ?? e).insertDebugMarker(r.label);
    } else if (r.op === 0x0402) {
      asked.push(r);
    } else if (r.op >> 8 === 1) {
      out();
      // For render.js.
      if (r.op === 0x0101) r.time = times?.writes(r.section);
      draw = renderer.encode(e, draw, r);
    } else if (r.op !== 0x0601) {
      out();
      if (r.op === 0x0201) {
        if (!r.count) continue;
        const used = r.t.sub === sub;
        d.queue.writeBuffer(used ? upload() : r.t.obj, used ? r.up : r.off, b.buffer, b.byteOffset + r.data, pad4(r.count));
        if (used) e.copyBufferToBuffer(s.up, r.up, r.t.obj, r.off, pad4(r.count));
      } else if (r.op === 0x0202) {
        if (r.tex.sub !== sub) d.queue.writeTexture(r.to, b, { offset: r.data, bytesPerRow: r.bpr, rowsPerImage: r.rows }, [r.w, r.h]);
        else {
          // Rows of 256-byte steps in the upload buffer, as the copy to a texture needs.
          const rows = new Uint8Array(r.pitch * r.rows);
          for (let y = 0; y < r.rows; y++) rows.set(b.subarray(r.data + y * r.bpr, r.data + y * r.bpr + r.row), y * r.pitch);
          copies[1] += r.row * r.rows;
          d.queue.writeBuffer(upload(), r.up, rows);
          e.copyBufferToTexture({ buffer: s.up, offset: r.up, bytesPerRow: r.pitch }, r.to, [r.w, r.h]);
        }
      } else if (r.op === 0x0206) {
        if (r.count) e.copyBufferToBuffer(r.src.obj, r.so, r.dst.obj, r.to, r.count);
      } else if (r.op === 0x0207) {
        if (r.count) e.clearBuffer(r.t.obj, r.off, r.count);
      } else if (r.op === 0x0208) {
        const size = Math.min(pad4(Math.max(r.count, 4)), r.t.obj.size - r.off);
        slab ??= take();
        reads.push({ tag: r.tag, stamp: r.stamp, at, count: r.count, status: slab ? 200 : 12 });
        if (slab && r.count) e.copyBufferToBuffer(r.t.obj, r.off, slab.buf, at, size);
        if (slab) at += Math.ceil(size / 8) * 8;
        if (index === c.split) {
          submit();
          begin();
        }
      }
    }
  }
  if (asked.length) {
    out();
    if (times) slab ??= take();
    const count = times && slab ? times.resolve(e, slab.buf, at) : 0;
    for (const r of asked) reads.push({ tag: r.tag, stamp: r.stamp, at, count, times, status: times && !slab ? 12 : 200 });
    at += count;
  }
  submit();
  cache.end(made, dispatches);
  return jobs;
}

// The GPU time of a sent list: `mark` puts a timestamp at its start and its end, `ns()` (after
// the submit) gives the time between them, or 0 when the device wrote none.
function timer(d) {
  const q = d.createQuerySet({ type: 'timestamp', count: 2 });
  // QUERY_RESOLVE | COPY_SRC, and MAP_READ | COPY_DST.
  const [a, b] = [516, 9].map((usage) => d.createBuffer({ size: 16, usage }));
  return {
    mark(e, end) {
      e.beginComputePass({ timestampWrites: { querySet: q, [end ? 'endOfPassWriteIndex' : 'beginningOfPassWriteIndex']: end } }).end();
      if (end) e.resolveQuerySet(q, 0, 2, a, 0), e.copyBufferToBuffer(a, 0, b, 0, 16);
    },
    ns: () => b.mapAsync(1).then(() => {
      const [from, to] = new BigUint64Array(b.getMappedRange());
      b.destroy();
      return Number(to - from);
    }, () => 0),
  };
}

// Forget the ticket of a list that nobody waits for: its error is still told.
function drop(m, id) {
  m.get(id)?.p.then(([status, why]) => status === 200 || console.error(`boink: Gpu list not waited for: ${why}`));
  m.delete(id);
}

// Kinds 136 to 138 from a task: the answer [status, text, body, num]. `env.task.sent`: the sent
// lists of the task by ticket, { p: the answer of kind 138, ok: ended, reads, sc: its scope }.
async function task(k, num, body, ac, env, s) {
  const d = await env.device();
  if (Array.isArray(d)) return d;
  if (env.lost()) return [11, env.lost()];
  if (k === 137) {
    const l = d.limits;
    const lines = [['storage_buffers', l.maxStorageBuffersPerShaderStage], ['storage_binding', l.maxStorageBufferBindingSize], ['buffer', l.maxBufferSize], ['storage_offset', 256], ['workgroups', l.maxComputeWorkgroupsPerDimension], ['invocations', l.maxComputeInvocationsPerWorkgroup], ['workgroup_bytes', l.maxComputeWorkgroupStorageSize], ['readback_bytes', READ_BYTES], ['readback_records', READ_RECORDS], ['indirect', 1], ['timestamps', +d.features.has('timestamp-query')], ['bc', +d.features.has('texture-compression-bc')], ['astc', +d.features.has('texture-compression-astc')], ['rg11b10', +d.features.has('rg11b10ufloat-renderable')], ['texture_2d', l.maxTextureDimension2D], ['layers', l.maxTextureArrayLayers]];
    return [200, lines.map((x) => x.join(' ')).join('\n')];
  }
  const m = (env.task.sent ??= new Map());
  if (k === 138) {
    const x = m.get(num);
    if (!x) return [9, `stale or wrong ticket ${num}`];
    const a = await x.p;
    m.delete(num);
    return a;
  }
  // `send!` (`num`: ahead) waits for its place: for the oldest list of `num` unfinished ones.
  let open;
  while (num && !ac.signal.aborted && (open = [...m.values()].filter((x) => !x.ok))[num - 1]) {
    await Promise.race([open[0].p, new Promise((r) => ac.signal.addEventListener('abort', r, { once: true }))]);
  }
  // A canceled task sends nothing (nothing below waits before the submit).
  if (ac.signal.aborted) return [2];
  const c = check(body, d, env, false);
  if (env.lost()) return [11, env.lost()];
  if (!c.plan) return [c.status, `command ${c.at}: ${c.why}`];
  if (c.reports.length) return [9, c.reports[0]];
  // A task's own slab, not one of the ring: the task waits for it.
  const reads = c.plan.some((r) => r.op === 0x0208 || r.op === 0x0402);
  const slab = reads ? { buf: env.staging.take(d, c.readBytes + 8 * READ_RECORDS), busy: true } : null;
  c.split = -1;
  const sent = performance.now();
  const time = num && d.features.has('timestamp-query') ? timer(d) : null;
  const [job] = encode(s, d, env, body, c, 0, () => slab, true, time?.mark);
  const stamped = time?.ns();
  // No wait may stay open on a lost device.
  s.gone ||= d.lost.then(() => s.open.forEach((end) => end([11, env.lost()])));
  const x = { reads };
  x.p = new Promise((end) => {
    s.open.add(end);
    Promise.all([job.done, d.queue.onSubmittedWorkDone(), stamped]).then(([{ err, records }, , gpuNs]) => {
      // With no timestamps, the clock: from the later of the submit and the end of the one before.
      const now = performance.now();
      const ns = ((now - Math.max(sent, s.end)) * 1e6).toFixed();
      s.end = now;
      s.open.delete(end);
      // Unmapped and done: `status` 11 (a lost device) gives the buffer back too, to no harm.
      if (slab) env.staging.give(slab.buf);
      end(err ? [err instanceof GPUOutOfMemoryError ? 8 : 9, `command 4294967295: ${err.message}`] : [200, gpuNs > 0 ? `${gpuNs}\t1` : `${ns}\t0`, listOf(records)]);
    }, () => end([11, env.lost()]));
  });
  // `submit!`: the answer itself. The runtime ends the wait of a canceled task.
  if (!num) return x.p;
  x.p.then(() => {
    x.ok = 1;
    // At most 64 ended lists are kept: the oldest one with no read goes.
    const ended = [...m].filter(([, y]) => y.ok);
    if (ended.length > 64) drop(m, ended.find(([, y]) => !y.reads)?.[0]);
  });
  const sc = (x.sc = env.task.scopes.at(-1));
  m.set(++s.n, x);
  sc.gpu ||= sc.conns.push(() => m.forEach((y, id) => y.sc === sc && drop(m, id)));
  return [200, '', undefined, s.n];
}

// The frame loop of instance exports `x`; `guarded` calls into it (false once it ended), `apply`
// applies the ops of a labeled refresh.
function loop(x, guarded, apply, env, s) {
  const mem = () => x.memory.buffer;
  const spec = guarded(() => x.frame(0));
  if (!spec) return [200];
  const [np, nl] = new Uint32Array(mem(), spec, 2);
  const surface = text8.decode(new Uint8Array(mem(), np, nl));
  const desc = x.js_alloc(40);
  // The block of `Frame.Raw.fixed`.
  const fixedAt = x.js_alloc(4 * FIXED_WORDS);
  const fixed = new Uint32Array(FIXED_WORDS);
  // A check build (the export `debug_on`) keeps the error scopes on its frame lists.
  const scoped = !!x.debug_on;
  const memo = [];
  // The canvas of the surface, kept while it is in the document.
  let node = null;
  const canvas = () => {
    if (surface && !(node?.isConnected && node.dataset.gpu === surface)) node = env.root.querySelector(`canvas[data-gpu="${CSS.escape(surface)}"]`);
    return node;
  };
  const facts = reader?.(canvas);
  // frame: the vsync turns so far. t, tp: the last vsync's time stamp and its performance.now().
  // stopped: an idle loop asks no animation frame; `wake` asks again after an update.
  const L = { frame: 0, arrivals: 0, t: 0, tp: 0, last: 0, gap: 0, cpu: 0, idle: false, stopped: false, want: false, soon: false, d: null, chain: null };
  const nsOf = (ms) => Math.max(1, Math.round(ms * 1e6));
  // jobs.js posts and tells of the ports through this object on the root.
  const hub = (env.root[Symbol.for('boink.services')] ??= {});
  hub.lost = (port, why) => report(s, 0x8006, [port], why);
  hub.behind = (port, depth) => s.reports.push(new Uint32Array([0x38007, port, depth]));
  const ports = (hub.ports ??= new Map());
  if (devices) ports.set(DEVICES_PORT, devices(canvas, env.root));
  // One Post to its service: the answer is mail. With no open port, it is refused. A host service
  // gives no mail.
  const send = (port, stamp, frame, bytes) => {
    if (port >= 0x80000000) return ports.get(port)?.post(bytes);
    const give = ([status, why, data]) => {
      s.mail.push(answer(port, stamp, frame, status, status === 200 ? data : utf8.encode(why)));
      arrive();
    };
    const r = hub.post?.(port, bytes);
    // A refusal comes later too: a turn that posts to it again must not starve the page.
    r?.then ? r.then(give) : setTimeout(give, 0, [12]);
  };
  // An arrival turn, when the last turn asked for one and answers wait.
  const arrive = () => {
    if (L.soon) return;
    L.soon = true;
    queueMicrotask(() => {
      L.soon = false;
      if (L.want && !L.dead && s.arrived.length + s.mail.length) L.dead = !turn(nsOf(L.t + performance.now() - L.tp), ++L.arrivals);
    });
  };
  // A list of `records` (the contract word first), made in the block that Roc gets; [0, 0] when
  // there is none.
  const put = (records) => {
    if (!records.length) return [0, 0];
    const out = listOf(records, (n) => {
      const p = x.js_alloc(n);
      return new Uint8Array(mem(), p, n);
    });
    copies[2] += out.length;
    copies[3] += out.length;
    return [out.byteOffset, out.length];
  };
  // One turn at `at`: arrival `n` (0 a vsync turn). False once the instance ended.
  const turn = (at, n) => {
    // On a busy page the time of a frame can be before the arrival turn that ran last. The time
    // of the game stands still then: a gap below 0 would be a huge U64.
    const ns = Math.max(at, L.last);
    const gap = L.last ? ns - L.last : 0;
    L.last = ns;
    if (!n) L.gap = gap || L.gap;
    const c = canvas();
    // The size of the Target surface (that of its textures) once there is one.
    const target = env.h.get(env.names.get(surface));
    const width = target?.t ? target.w : c ? Math.round(c.clientWidth * devicePixelRatio) : 0;
    const height = target?.t ? target.h : c ? Math.round(c.clientHeight * devicePixelRatio) : 0;
    const words = ports.size ? FIXED_WORDS : BASE_WORDS;
    fixed.fill(0);
    fixed.set([1, words, ...wide(L.frame), ...wide(ns), ...wide(ns + (L.gap || 16666667)), ...wide(gap), width, height, 0, n]);
    new Float32Array(fixed.buffer, 48, 1)[0] = devicePixelRatio;
    facts?.(fixed, !n, c || null, width, height);
    for (const service of ports.values()) service.fill(fixed, !n, c || null, width, height);
    new Uint32Array(mem(), fixedAt, words).set(fixed.subarray(0, words));
    const lists = [[fixedAt, 4 * words], put(s.reports.splice(0)), put(s.arrived.splice(0)), put(s.mail.splice(0))];
    // The view is made after the last js_alloc, which may grow the memory.
    new Uint32Array(mem(), desc, 10).set([...lists.flat(), ...wide(L.cpu)]);
    const called = performance.now();
    const r = guarded(() => x.frame(desc));
    if (r === false) return false;
    L.cpu = Math.round((performance.now() - called) * 1e6);
    const [cp, cl, run, onArrival, drew] = new Uint32Array(mem(), r, 5);
    L.idle = !run;
    L.want = !!onArrival;
    if (cl > 4) submit(new Uint8Array(mem(), cp, cl), n > 0);
    if (drew) apply();
    // An arrival turn can ask for Continue after the loop stopped.
    if (!L.idle) resume();
    return true;
  };
  const resume = () => L.stopped && !L.dead && ((L.stopped = false), requestAnimationFrame(tick));
  // Replay the list of this turn: now when the device is there, else a copy once it is.
  const submit = (b, arrival) => {
    const frame = L.frame;
    const { posts, gpu } = route(b, arrival);
    copies[0] += b.length;
    for (const [port, stamp, bytes] of posts) send(port, stamp, frame, bytes);
    if (!gpu) return;
    if (L.d && !L.chain) return replay(L.d, b, frame, arrival);
    copies[1] += b.length;
    const copy = b.slice();
    const p = (L.chain ?? env.device().then((d) => (L.d = d))).then((d) => (replay(d, copy, frame, arrival), d));
    L.chain = p;
    p.then(() => L.chain === p && (L.chain = null));
  };
  const replay = (d, b, frame, arrival) => {
    if (Array.isArray(d)) {
      if (!L.unsup) report(s, 0x8005, [], d[1]);
      L.unsup = true;
      return s.arrived.push(...unrun(b, frame, 3));
    }
    if (!s.lostSeen) {
      s.lostSeen = true;
      d.lost.then((i) => report(s, 0x8004, [], i.message || 'device lost'));
    }
    if (env.lost()) return s.arrived.push(...unrun(b, frame, 11));
    const c = check(b, d, env, arrival, memo);
    if (!c.plan) {
      report(s, c.status === 3 ? 0x8005 : 0x8001, c.status === 3 ? [] : [c.at], c.status === 3 ? `command ${c.at}: ${c.why}` : c.why);
      return push({ ready: unrun(b, frame, 9) });
    }
    for (const t of c.reports) report(s, 0x8002, [], t);
    for (const job of encode(s, d, env, b, c, frame, () => slabFor(s, d, c.readBytes + 8 * READ_RECORDS), scoped)) {
      push({ done: job.done.then(({ err, records }) => (err && report(s, 0x8001, [0xffffffff], err.message), records)) });
    }
  };
  // Answers in ask order: a submit waits for the ones before it.
  const push = (j) => {
    s.jobs.push(j);
    j.done?.then((r) => ((j.ready = r), flush()));
    flush();
  };
  const flush = () => {
    let got = false;
    while (s.jobs[0]?.ready) (s.arrived.push(...s.jobs.shift().ready), (got = true));
    if (got) arrive();
  };
  const tick = (t) => {
    if (L.dead) return;
    if (L.idle) {
      const woke = guarded(() => x.frame(1));
      if (woke === false) return (L.dead = true);
      if (!woke) return (L.stopped = true);
    }
    L.frame++;
    L.arrivals = 0;
    L.t = t;
    L.tp = performance.now();
    if (!turn(nsOf(t), 0)) return (L.dead = true);
    requestAnimationFrame(tick);
  };
  // runtime.js calls this after each call into the instance and after task work: a stopped
  // loop starts again when an update ran since its last turn.
  env.root[Symbol.for('boink.wake')] = () => {
    // A trapped instance throws.
    try {
      if (L.stopped && !L.dead && x.frame(1)) resume();
    } catch {}
  };
  // Errors outside every scope are those of the frame lists of a release build.
  if (!scoped) env.errors.listeners.push((e) => report(s, 0x8001, [0xffffffff], e.message));
  requestAnimationFrame(tick);
  return [200];
}
