// game.js: the frame loop of core Frame and the GPU command list on the web (docs/design/gpu-game-design.md
// 4.4 and 5.4, contract 1 of core Encoder). gpu.js loads it (the page's add-on `game`) for kind 136 (a
// command list from a task), kind 137 (the limits) and the frame loop of an app with a `game` (kind 0,
// from runtime.js), and gives it its handle table: `game(k, num, text, body, ac, env)`, env
// `{ h, get, device, lost, root }`. An app with neither loads none of it.
//
// A list runs whole or not at all (R12): every record is checked before the first is encoded.
// One list is one command encoder and one submit; with no render pass the split of R13 has
// nothing to split. `WriteBuffer` bytes go into one upload buffer and a copy at the record's
// place, so a later record sees them and an earlier one does not. `ReadBuffer` copies into a
// slab of the ring (at most 8; a full ring answers 12, Refused, and the list still runs); a
// mapped slab gives its answers in ask order to the next turn (`Frame.Raw.readbacks`), and to an
// arrival turn at once when the last turn asked for one (`on_arrival`). The `Post` records of a
// frame go to the services of jobs.js at once, with no GPU; their answers are `Frame.Raw.mail`,
// and arrive as readbacks do. A port that is not open answers 12. jobs.js reports a lost port and
// one that falls behind. Render ops, `WriteTexture` and `DispatchIndirect` give `Unsupported`; a
// render op in an arrival turn is `CommandInvalid` (T5). A task's list sends no `Post`.
//
// The turn (`frame` in host.zig): x.frame(0) gives the surface name, x.frame(1) whether an update
// ran since the last turn (an `Idle` loop starts again then), x.frame(P) runs one turn with the
// 8 words at P: [ptr, len] of `fixed`, `events`, `readbacks` and `mail`, js_alloc blocks that
// the call takes. Its answer: [commands ptr, len, 1 Continue, on_arrival, changed lo, hi].

const RING = 8;
const READ_BYTES = 4194304;
const READ_RECORDS = 256;
const pad4 = (n) => Math.ceil(n / 4) * 4;
const pow2 = (n) => 2 ** Math.ceil(Math.log2(Math.max(n, 256)));
const wide = (n) => [n % 2 ** 32, Math.floor(n / 2 ** 32)];
const utf8 = new TextEncoder();
const text8 = new TextDecoder();
// The state of one handle table (one gpu.js instance): the upload buffer, the slab ring, the
// submits whose answers are not given yet (in ask order), the answers, reports and mail kept
// for the next turn, and `wake` (the arrival turn of the loop).
const states = new WeakMap();
const stateOf = (env) => {
  let s = states.get(env.h);
  if (!s) states.set(env.h, (s = { up: null, slabs: [], jobs: [], arrived: [], reports: [], mail: [], wake: null, lostSeen: false }));
  return s;
};

export function game(k, num, text, body, ac, env) {
  const s = stateOf(env);
  if (!k) return loop(num, text, env, s);
  return task(k, body, env, s);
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
  const r = new Uint32Array(8 + pad4(n) / 4);
  r.set([r.length, tag, ...wide(stamp), ...wide(frame), status, n]);
  if (n) new Uint8Array(r.buffer).set(bytes, 32);
  return r;
}

// A list of records with the contract word first.
function listOf(records) {
  let n = 4;
  for (const r of records) n += r.byteLength;
  const out = new Uint8Array(n);
  out[0] = 1;
  let at = 4;
  for (const r of records) {
    out.set(new Uint8Array(r.buffer, r.byteOffset, r.byteLength), at);
    at += r.byteLength;
  }
  return out;
}

// Check every record of `b` (a Uint8Array) on device `d`: the plan, or `{ at, why, status }`
// (9 CommandInvalid, 3 Unsupported) for the first bad record, `at` its index from 0.
function check(b, d, env, arrival) {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  const n = b.byteLength - (b.byteLength % 4);
  const w = (at) => v.getUint32(at, true);
  const big = (at) => w(at) + w(at + 4) * 2 ** 32;
  const plan = [];
  let reads = 0;
  let readBytes = 0;
  let upload = 0;
  if (n < 4 || w(0) !== 1) return { at: 0, why: `contract ${n < 4 ? 'missing' : w(0)}: this host knows contract 1`, status: 9 };
  const max = d.limits;
  for (let at = 4, i = 0; at < n; i++) {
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
    const args = (end - a) / 4;
    const arg = (j) => w(a + 4 * j);
    const big2 = (j) => big(a + 4 * j);
    const want = (k) => (args === k ? null : bad(`${args} argument words for ${k}`));
    const buf = (id) => env.get(id, 'buffer');
    const r = { op, i, a };
    at = end;
    if (op >> 8 === 1) {
      if (arrival) return bad('a render pass in the list of an arrival turn');
      return bad('render ops: not on this host yet', 3);
    }
    if (op === 0x0202 || op === 0x0209) return bad(`${op === 0x0202 ? 'WriteTexture' : 'DispatchIndirect'}: not on this host yet`, 3);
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
    } else if (op >= 0x0203 && op <= 0x0205) {
      const fixed = op === 0x0203 ? 3 : 5;
      const ents = arg(fixed - 1);
      const each = op === 0x0205 ? 5 : 1;
      const e = want(fixed + each * ents);
      if (e) return e;
      const p = env.get(arg(0), 'pipeline');
      if (!p) return bad(`stale or wrong pipeline ${arg(0)}`);
      if (ents !== p.binds.length) return bad(`${ents} entries for ${p.binds.length} bindings`);
      const groups = op === 0x0203 ? [Math.ceil(arg(1) / p.wg), 1, 1] : op === 0x0204 ? [Math.ceil(arg(1) / p.wg), arg(2), arg(3)] : [arg(1), arg(2), arg(3)];
      if (groups.some((g) => g > max.maxComputeWorkgroupsPerDimension)) return bad(`${groups.join(' by ')} workgroups, over ${max.maxComputeWorkgroupsPerDimension} in one dimension`);
      const entries = [];
      const access = new Map();
      for (let j = 0; j < ents; j++) {
        const q = fixed + each * j;
        const bnd = p.binds[j];
        const x = env.h.get(arg(q));
        if (!x || !['buffer', 'texture', 'surface'].includes(x.kind)) return bad(`entry ${j}: stale or wrong handle ${arg(q)}`);
        if ((bnd.access === 's') !== (x.kind !== 'buffer')) return bad(`entry ${j}: ${x.kind} for access ${bnd.access}`);
        const off = each > 1 ? big2(q + 1) : 0;
        const size0 = each > 1 ? big2(q + 3) : 0;
        if (x.kind !== 'buffer') {
          if (off || size0) return bad(`entry ${j}: a ${x.kind} has offset 0 and size 0`);
          entries.push({ binding: bnd.slot, resource: x.obj.createView() });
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
        entries.push({ binding: bnd.slot, resource: each > 1 ? { buffer: x.obj, offset: off, size } : { buffer: x.obj } });
      }
      Object.assign(r, { p, groups, entries });
    } else if (op === 0x0206) {
      const e = want(8);
      if (e) return e;
      const [src, dst] = [buf(arg(0)), buf(arg(3))];
      if (!src || !dst) return bad(`stale or wrong buffer ${src ? arg(3) : arg(0)}`);
      const [so, to, count] = [big2(1), big2(4), big2(6)];
      if (so % 4 || to % 4 || count % 4 || so + count > src.len || to + count > dst.len) return bad(`copy ${so}+${count} of ${src.len} bytes to ${to} of ${dst.len} (multiples of 4)`);
      if (src === dst) return bad('a copy from a buffer into itself (WebGPU and wgpu refuse it)');
      Object.assign(r, { src, dst, so, to, count });
    } else if (op === 0x0207) {
      const e = want(5);
      if (e) return e;
      const t = buf(arg(0));
      if (!t) return bad(`stale or wrong buffer ${arg(0)}`);
      const off = big2(1);
      const count = big2(3) || t.obj.size - off;
      if (off % 4 || count % 4 || off + count > t.obj.size) return bad(`clear ${off}+${count} of ${t.len} bytes (multiples of 4)`);
      Object.assign(r, { t, off, count });
    } else if (op === 0x0208) {
      const e = want(7);
      if (e) return e;
      const t = buf(arg(0));
      if (!t) return bad(`stale or wrong buffer ${arg(0)}`);
      const [off, count] = [big2(1), arg(3)];
      if (off % 4 || off + count > t.len) return bad(`read ${off}+${count} of ${t.len} bytes (offset: a multiple of 4)`);
      if (++reads > READ_RECORDS || (readBytes += count) > READ_BYTES) return bad(`a list reads at most ${READ_RECORDS} times and ${READ_BYTES} bytes`);
      Object.assign(r, { t, off, count, tag: arg(4), stamp: big2(5) });
    } else if (op === 0x0401) {
      const count = arg(0);
      const e = want(1 + pad4(count) / 4);
      if (e) return e;
      r.label = text8.decode(b.subarray(a + 4, a + 4 + count));
    } else if (op === 0x0601) {
      const count = arg(3);
      const e = want(4 + pad4(count) / 4);
      if (e) return e;
    } else return bad(`unknown op 0x${op.toString(16)}`);
    plan.push(r);
  }
  return { plan, upload, readBytes };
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
  records(b, (op, w, words) => void (op === 0x0208 && words === 7 && out.push(answer(w(4), w(5) + w(6) * 2 ** 32, frame, status))));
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
    } else if (op !== 0x0401) {
      if (op < 0x0101 || op > 0x0209 || (op > 0x010c && op < 0x0201)) return false;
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

// Encode and submit a checked plan of list `b`. `slab`: the slab to read into (null: no read,
// or a full ring). Gives { reads, done }: `done` resolves with `{ err, records }` once the GPU
// and the map are done: the error of the GPU library (or null) and the answers, in ask order.
function encode(s, d, b, c, frame, slab) {
  if (c.upload && (!s.up || s.up.size < c.upload)) {
    const old = s.up;
    s.up = d.createBuffer({ size: pow2(c.upload), usage: GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST });
    if (old) d.queue.onSubmittedWorkDone().then(() => old.destroy());
  }
  d.pushErrorScope('out-of-memory');
  d.pushErrorScope('validation');
  const e = d.createCommandEncoder();
  let pass = null;
  const out = () => pass && (pass.end(), (pass = null));
  const reads = [];
  let at = 0;
  for (const r of c.plan) {
    if (r.op >= 0x0203 && r.op <= 0x0205) {
      pass ??= e.beginComputePass();
      pass.setPipeline(r.p.obj);
      pass.setBindGroup(0, d.createBindGroup({ layout: r.p.obj.getBindGroupLayout(0), entries: r.entries }));
      if (r.groups.every((g) => g > 0)) pass.dispatchWorkgroups(...r.groups);
      continue;
    }
    if (r.op === 0x0401) {
      (pass ?? e).insertDebugMarker(r.label);
      continue;
    }
    if (r.op === 0x0601) continue;
    out();
    if (r.op === 0x0201) {
      if (!r.count) continue;
      d.queue.writeBuffer(s.up, r.up, b.buffer, b.byteOffset + r.data, pad4(r.count));
      e.copyBufferToBuffer(s.up, r.up, r.t.obj, r.off, pad4(r.count));
    } else if (r.op === 0x0206) {
      if (r.count) e.copyBufferToBuffer(r.src.obj, r.so, r.dst.obj, r.to, r.count);
    } else if (r.op === 0x0207) {
      if (r.count) e.clearBuffer(r.t.obj, r.off, r.count);
    } else if (r.op === 0x0208) {
      const size = Math.min(pad4(Math.max(r.count, 4)), r.t.obj.size - r.off);
      reads.push({ tag: r.tag, stamp: r.stamp, at, count: r.count, status: slab ? 200 : 12 });
      if (slab && r.count) e.copyBufferToBuffer(r.t.obj, r.off, slab.buf, at, size);
      if (slab) at += Math.ceil(size / 8) * 8;
    }
  }
  out();
  d.queue.submit([e.finish()]);
  const scope = Promise.all([d.popErrorScope(), d.popErrorScope()]).then(([v, m]) => v || m);
  const done = (async () => {
    const err = await scope;
    let bytes = null;
    let status = 0;
    if (slab) {
      try {
        if (at) await slab.buf.mapAsync(GPUMapMode.READ, 0, at);
        if (!err && at) bytes = new Uint8Array(slab.buf.getMappedRange(0, at)).slice();
        if (at) slab.buf.unmap();
      } catch {
        status = 11;
      }
      slab.busy = false;
    }
    return { err, records: reads.map((r) => answer(r.tag, r.stamp, frame, status || (err ? 9 : r.status), r.status === 200 && bytes && !status ? bytes.subarray(r.at, r.at + r.count) : null)) };
  })();
  return { reads, done };
}

// Kinds 136 and 137 from a task: the answer [status, text, body].
async function task(k, body, env, s) {
  const d = await env.device();
  if (Array.isArray(d)) return d;
  if (env.lost()) return [11, env.lost()];
  if (k === 137) {
    const l = d.limits;
    const lines = [['storage_buffers', l.maxStorageBuffersPerShaderStage], ['storage_binding', l.maxStorageBufferBindingSize], ['buffer', l.maxBufferSize], ['storage_offset', 256], ['workgroups', l.maxComputeWorkgroupsPerDimension], ['invocations', l.maxComputeInvocationsPerWorkgroup], ['workgroup_bytes', l.maxComputeWorkgroupStorageSize], ['readback_bytes', READ_BYTES], ['readback_records', READ_RECORDS], ['indirect', 0], ['timestamps', 0]];
    return [200, lines.map((x) => x.join(' ')).join('\n')];
  }
  const c = check(body, d, env, false);
  if (!c.plan) return [c.status, `command ${c.at}: ${c.why}`];
  // A task's own slab, not one of the ring: the task waits for it.
  const slab = c.readBytes || c.plan.some((r) => r.op === 0x0208) ? { buf: d.createBuffer({ size: pow2(c.readBytes + 8 * READ_RECORDS), usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST }), busy: true } : null;
  const { err, records } = await encode(s, d, body, c, 0, slab).done;
  slab?.buf.destroy();
  if (err) return [9, `command 4294967295: ${err.message}`];
  return [200, '', listOf(records)];
}

// The frame loop of instance exports `x`; `guarded` calls into it (false once it ended).
function loop(x, guarded, env, s) {
  const mem = () => x.memory.buffer;
  const spec = guarded(() => x.frame(0));
  if (!spec) return [200];
  const [np, nl] = new Uint32Array(mem(), spec, 2);
  const surface = text8.decode(new Uint8Array(mem(), np, nl));
  const desc = x.js_alloc(32);
  // frame: the vsync turns so far. t, tp: the last vsync's time stamp and its performance.now().
  const L = { frame: 0, arrivals: 0, t: 0, tp: 0, last: 0, gap: 0, idle: false, want: false, soon: false, d: null, chain: null };
  const nsOf = (ms) => Math.max(1, Math.round(ms * 1e6));
  // jobs.js posts and tells of the ports through this object on the root.
  const hub = (env.root[Symbol.for('boink.services')] ??= {});
  hub.lost = (port, why) => report(s, 0x8006, [port], why);
  hub.behind = (port, depth) => s.reports.push(new Uint32Array([0x38007, port, depth]));
  // One Post to its service: the answer is mail. With no open port, it is refused.
  const send = (port, stamp, frame, bytes) => {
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
  const put = (bytes) => {
    const p = x.js_alloc(bytes.length);
    new Uint8Array(mem(), p, bytes.length).set(bytes);
    return [p, bytes.length];
  };
  // One turn at `ns`: arrival `n` (0 a vsync turn). False once the instance ended.
  const turn = (ns, n) => {
    const gap = L.last ? ns - L.last : 0;
    L.last = ns;
    if (!n) L.gap = gap || L.gap;
    const c = surface && env.root.querySelector(`canvas[data-gpu="${CSS.escape(surface)}"]`);
    const fixed = new Uint32Array(14);
    fixed.set([1, 14, ...wide(L.frame), ...wide(ns), ...wide(ns + (L.gap || 16666667)), ...wide(gap), c ? Math.round(c.clientWidth * devicePixelRatio) : 0, c ? Math.round(c.clientHeight * devicePixelRatio) : 0, 0, n]);
    new Float32Array(fixed.buffer, 48, 1)[0] = devicePixelRatio;
    const lists = [new Uint8Array(fixed.buffer), listOf(s.reports.splice(0)), listOf(s.arrived.splice(0)), listOf(s.mail.splice(0))];
    lists.forEach((l, i) => new Uint32Array(mem(), desc, 8).set(put(l), 2 * i));
    const r = guarded(() => x.frame(desc));
    if (r === false) return false;
    const [cp, cl, run, onArrival] = new Uint32Array(mem(), r, 4);
    L.idle = !run;
    L.want = !!onArrival;
    if (cl > 4) submit(new Uint8Array(mem(), cp, cl), n > 0);
    return true;
  };
  // Replay the list of this turn: now when the device is there, else a copy once it is.
  const submit = (b, arrival) => {
    const frame = L.frame;
    const { posts, gpu } = route(b, arrival);
    for (const [port, stamp, bytes] of posts) send(port, stamp, frame, bytes);
    if (!gpu) return;
    if (L.d && !L.chain) return replay(L.d, b, frame, arrival);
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
    const c = check(b, d, env, arrival);
    if (!c.plan) {
      report(s, c.status === 3 ? 0x8005 : 0x8001, c.status === 3 ? [] : [c.at], c.status === 3 ? `command ${c.at}: ${c.why}` : c.why);
      return push({ ready: unrun(b, frame, 9) });
    }
    const slab = c.plan.some((r) => r.op === 0x0208) ? slabFor(s, d, c.readBytes + 8 * READ_RECORDS) : null;
    const job = encode(s, d, b, c, frame, slab);
    push({ done: job.done.then(({ err, records }) => (err && report(s, 0x8001, [0xffffffff], err.message), records)) });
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
      if (!woke) return requestAnimationFrame(tick);
    }
    L.frame++;
    L.arrivals = 0;
    L.t = t;
    L.tp = performance.now();
    if (!turn(nsOf(t), 0)) return (L.dead = true);
    requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
  return [200];
}
