// gpu.js: the web host of core GpuDevice and Gpu (kinds 120 to 133 of
// docs/design/gpu-worker-design.md 6.5), on browser WebGPU. An add-on: runtime.js calls the
// page's importer, `await options.addons.gpu()`, the first time a task calls a GPU kind, then
// `gpu(files, prefix, root)`, which returns the handler of the kinds:
// `(k, num, text, body, task, ac)` gives [status] for kind 127 (it does not wait: the plain
// import js_io), else a promise of [status, text, body, num], never a rejection.
// A page without this add-on answers status 3 (runtime.js). `boink build` puts it in a site
// only when the wasm calls `GpuDevice.open!`, so an app with no GPU loads none of it.
//
//   120 open: 200 and the device (1); 3 no WebGPU in this browser; 6 no adapter.
//   121 compute pipeline: `num` the contract (1), `text` WGSL, `body` "ENTRY\nWORKGROUP\n" then
//       "SLOT ACCESS STRIDE\n" per binding (ACCESS r, rw or s). Cached by the whole body and the
//       source (as hostlib/gpu); App owner. 120 gives the adapter in `text`.
//   122 upload: `num` the usage bits, `text` the owner, `body` the bytes. 123 buffer: `num` the
//       size, `text` "USAGE\tOWNER". Owner: "task", "app" or "surface ID".
//   124 write: `num` the buffer, `text` the offset, `body`. 126 read: `num` the buffer, `text`
//       "OFFSET\tLEN"; the bytes come by mapAsync. Offsets and lengths are multiples of 4.
//   125 dispatch: `num` the pipeline, `text` "ID,ID,...\tX[ Y Z]" (the invocations in each
//       dimension; a missing one is 1): ceil(X / WORKGROUP) by Y by Z workgroups; waits for
//       onSubmittedWorkDone.
//   127 free: `num` any handle. A later use of it answers 9.
//   128 surface: `text` the name of a `<canvas data-gpu=NAME>` under the root; waits until it is
//       laid out. 200, `num` the surface, `text` "W\tH" in device pixels. 129 resized: `num` the
//       surface, `text` the size the app knows; waits until the size is another. 130 frame:
//       copies the surface's storage texture to the canvas, then waits for the next frame.
//   131 texture: `num` WIDTH * 2^32 + HEIGHT, `text` "FORMAT\tUSAGE\tMIPS\tOWNER", `body` the bytes.
//   132, 133 (stage 2): 3.
// Statuses: 2 canceled (runtime.js), 8 out of memory, 9 invalid (`text`), 11 device lost.

// The live handle tables of the page, for gpuStats.
const tables = new Set();

export function gpu(files, prefix, root) {
  // The device (a promise of the GPUDevice, or of an answer when there is none), its loss.
  let dev = null;
  let lost = '';
  let adapter = '';
  // Handles: id -> { kind, obj, owner, ... }. One id space for every kind.
  const h = new Map();
  let next = 1;
  // Pipelines by entry and source: the id.
  const cache = new Map();
  // Surfaces by element name: the id.
  const names = new Map();
  let watch = null;
  tables.add(h);

  async function open() {
    if (!navigator.gpu) return [3, 'WebGPU: this browser has no navigator.gpu'];
    const a = await navigator.gpu.requestAdapter().catch(() => null);
    if (!a) return [6, 'WebGPU: no adapter'];
    // The adapter's buffer limits: the defaults are 128 MiB a binding, under the states of a 4K kernel.
    const { maxBufferSize, maxStorageBufferBindingSize } = a.limits;
    const d = await a.requestDevice({ requiredLimits: { maxBufferSize, maxStorageBufferBindingSize } });
    // The adapter for kind 120's `text` (GPUAdapterInfo; native hosts give theirs too).
    const i = a.info || {};
    adapter = [i.vendor, i.architecture, i.description].filter(Boolean).join(' ') || 'WebGPU';
    d.lost.then((i) => (lost = i.message || 'device lost'));
    return d;
  }

  // Run `f(device)` in a validation and out-of-memory error scope: its answer, or 9 or 8.
  async function scoped(d, f) {
    d.pushErrorScope('out-of-memory');
    d.pushErrorScope('validation');
    let r;
    try {
      r = await f(d);
    } catch (e) {
      r = [9, msg(e)];
    }
    const v = await d.popErrorScope();
    const m = await d.popErrorScope();
    if (m) return [8, m.message];
    if (v) return [9, v.message];
    return r;
  }

  // A new handle `x` with owner text `o`; a task owner frees it at the end of the task's scope.
  function add(x, o, task) {
    const id = next++;
    h.set(id, x);
    x.owner = o.split(' ')[0];
    if (x.owner === 'task' && task) task.scopes.at(-1)?.conns.push(() => free(id));
    else if (x.owner === 'surface') h.get(+o.split(' ')[1])?.owned?.push(id);
    else x.owner = 'app';
    return id;
  }

  function free(id) {
    const x = h.get(id);
    if (!x) return;
    h.delete(id);
    if (x.kind === 'pipeline') cache.delete(x.key);
    if (x.kind === 'surface') {
      names.delete(x.name);
      x.ro.disconnect();
      x.ctx.unconfigure();
      for (const o of x.owned) free(o);
      for (const w of x.waiters) w();
    }
    x.obj?.destroy?.();
  }

  const get = (id, kind) => {
    const x = h.get(id);
    return x && x.kind === kind ? x : null;
  };
  const stale = (id) => [9, `stale or wrong handle ${id}`];

  // Wait for `f()` to be true, once per animation frame, until `ac` aborts.
  async function until(f, ac) {
    while (!f()) {
      if (ac.signal.aborted) return false;
      await new Promise((r) => requestAnimationFrame(r));
    }
    return true;
  }

  const BUF = [1, 2, 4, 8, 16, 32].map((b, i) => [b, ['STORAGE', 'UNIFORM', 'VERTEX', 'INDEX', 'COPY_SRC', 'COPY_DST'][i]]);
  const TEX = [1, 2, 4, 8, 16].map((b, i) => [b, ['TEXTURE_BINDING', 'STORAGE_BINDING', 'RENDER_ATTACHMENT', 'COPY_SRC', 'COPY_DST'][i]]);
  const bits = (n, table, flags) => table.reduce((u, [b, name]) => (n & b ? u | flags[name] : u), 0);
  const pad4 = (n) => Math.ceil(n / 4) * 4;

  function newBuffer(d, size, usage, o, task) {
    const obj = d.createBuffer({ size: pad4(Math.max(size, 4)), usage: bits(usage, BUF, GPUBufferUsage) | GPUBufferUsage.COPY_DST | GPUBufferUsage.COPY_SRC });
    return add({ kind: 'buffer', obj, len: size }, o, task);
  }

  // The storage texture of surface `s` at its size; the old one's picture is kept where it fits.
  function sizeTexture(d, s, w, hh) {
    const old = s.obj;
    s.obj = d.createTexture({ size: [w, hh], format: 'rgba8unorm', usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC | GPUTextureUsage.COPY_DST | GPUTextureUsage.RENDER_ATTACHMENT });
    if (old) {
      const e = d.createCommandEncoder();
      e.copyTextureToTexture({ texture: old }, { texture: s.obj }, [Math.min(s.w, w), Math.min(s.h, hh)]);
      d.queue.submit([e.finish()]);
      old.destroy();
    }
    s.w = w;
    s.h = hh;
  }

  async function surface(d, name, task, ac) {
    if (names.has(name)) {
      const s = h.get(names.get(name));
      return [200, `${s.w}\t${s.h}`, undefined, names.get(name)];
    }
    const find = () => root.querySelector(`canvas[data-gpu="${CSS.escape(name)}"]`);
    if (!(await until(() => find()?.clientWidth > 0 && find().clientHeight > 0, ac))) return [2];
    if (names.has(name)) return surface(d, name, task, ac);
    const canvas = find();
    const ctx = canvas.getContext('webgpu');
    if (!ctx) return [9, `the canvas "${name}" has another context`];
    ctx.configure({ device: d, format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_DST, alphaMode: 'opaque' });
    const r = canvas.getBoundingClientRect();
    const s = { kind: 'surface', name, canvas, ctx, obj: null, w: 0, h: 0, waiters: [], owned: [] };
    sizeTexture(d, s, Math.max(1, Math.round(r.width * devicePixelRatio)), Math.max(1, Math.round(r.height * devicePixelRatio)));
    // The size in device pixels; a new size makes a new texture and wakes `resized!`.
    s.ro = new ResizeObserver(([e]) => {
      const b = e.devicePixelContentBoxSize?.[0];
      const w = Math.max(1, b ? b.inlineSize : Math.round(e.contentRect.width * devicePixelRatio));
      const hh = Math.max(1, b ? b.blockSize : Math.round(e.contentRect.height * devicePixelRatio));
      if (h.get(id) !== s || (w === s.w && hh === s.h)) return;
      sizeTexture(d, s, w, hh);
      for (const f of s.waiters.splice(0)) f();
    });
    try {
      s.ro.observe(canvas, { box: 'device-pixel-content-box' });
    } catch {
      s.ro.observe(canvas);
    }
    const id = add(s, 'app');
    names.set(name, id);
    // A surface whose element goes is freed, with what it owns.
    watch ??= new MutationObserver(() => {
      for (const [, sid] of names) if (!h.get(sid).canvas.isConnected) free(sid);
    });
    watch.observe(root, { childList: true, subtree: true });
    return [200, `${s.w}\t${s.h}`, undefined, id];
  }

  async function pipeline(d, contract, source, layout) {
    if (contract !== 1) return [9, `kernel contract ${contract}: this host knows contract 1`];
    const text = new TextDecoder().decode(layout);
    const [entry, wg, ...lines] = text.split('\n');
    // The key is the whole layout (entry, workgroup, bindings) and the source.
    const key = `${text}\0${source}`;
    if (cache.has(key)) return [200, '', undefined, cache.get(key)];
    return scoped(d, async () => {
      const module = d.createShaderModule({ code: source });
      const errs = (await module.getCompilationInfo()).messages.filter((m) => m.type === 'error');
      if (errs.length) return [9, errs.map((m) => `${m.lineNum}:${m.linePos}: ${m.message}`).join('\n')];
      const obj = await d.createComputePipelineAsync({ layout: 'auto', compute: { module, entryPoint: entry } });
      const binds = lines.filter(Boolean).map((l) => l.split(' ')).map(([slot, access, stride]) => ({ slot: +slot, access, stride: +stride }));
      const id = add({ kind: 'pipeline', obj, key, wg: +wg || 1, binds }, 'app');
      cache.set(key, id);
      return [200, '', undefined, id];
    });
  }

  async function dispatch(d, pid, text, ac) {
    const p = get(pid, 'pipeline');
    if (!p) return stale(pid);
    const [list, n] = text.split('\t');
    const ids = list ? list.split(',').map(Number) : [];
    const items = n.split(' ').map(Number);
    if (ids.length !== p.binds.length) return [9, `${ids.length} resources for ${p.binds.length} bindings`];
    const entries = [];
    for (let i = 0; i < ids.length; i++) {
      const b = p.binds[i];
      const x = h.get(ids[i]);
      if (!x || !['buffer', 'texture', 'surface'].includes(x.kind)) return stale(ids[i]);
      if ((b.access === 's') !== (x.kind !== 'buffer')) return [9, `binding ${b.slot}: ${x.kind} for access ${b.access}`];
      if (x.kind === 'buffer' && b.stride > 0 && x.len % b.stride) return [9, `binding ${b.slot}: ${x.len} bytes is not a multiple of the stride ${b.stride}`];
      entries.push({ binding: b.slot, resource: x.kind === 'buffer' ? { buffer: x.obj } : x.obj.createView() });
    }
    // The workgroups in each dimension; at most the device's limit in each.
    const groups = [Math.ceil(items[0] / p.wg), items[1] ?? 1, items[2] ?? 1];
    const max = d.limits.maxComputeWorkgroupsPerDimension;
    if (groups.some((g) => g > max)) return [9, `${items.join(' by ')} items need ${groups.join(' by ')} workgroups, over ${max} in one dimension`];
    const r = await scoped(d, () => {
      const e = d.createCommandEncoder();
      const pass = e.beginComputePass();
      pass.setPipeline(p.obj);
      pass.setBindGroup(0, d.createBindGroup({ layout: p.obj.getBindGroupLayout(0), entries }));
      if (groups.every((g) => g > 0)) pass.dispatchWorkgroups(...groups);
      pass.end();
      d.queue.submit([e.finish()]);
      return [200];
    });
    if (r[0] !== 200) return r;
    await Promise.race([d.queue.onSubmittedWorkDone(), aborted(ac)]);
    return r;
  }

  async function read(d, id, text, ac) {
    const b = get(id, 'buffer');
    if (!b) return stale(id);
    const [off, len] = text.split('\t').map(Number);
    if (off % 4 || off + len > b.len) return [9, `read ${off}+${len} of ${b.len} bytes (offset: a multiple of 4)`];
    const size = pad4(Math.max(len, 4));
    const tmp = d.createBuffer({ size, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
    try {
      const e = d.createCommandEncoder();
      e.copyBufferToBuffer(b.obj, off, tmp, 0, Math.min(size, b.obj.size - off));
      d.queue.submit([e.finish()]);
      await Promise.race([tmp.mapAsync(GPUMapMode.READ), aborted(ac)]);
      if (ac.signal.aborted) return [2];
      return [200, '', new Uint8Array(tmp.getMappedRange()).slice(0, len)];
    } finally {
      tmp.destroy();
    }
  }

  function write(d, id, off, body) {
    const b = get(id, 'buffer');
    if (!b) return stale(id);
    if (off % 4 || off + body.length > b.len) return [9, `write ${off}+${body.length} of ${b.len} bytes (offset: a multiple of 4)`];
    const data = new Uint8Array(pad4(body.length));
    data.set(body);
    d.queue.writeBuffer(b.obj, off, data, 0, Math.min(data.length, b.obj.size - off));
    return [200];
  }

  async function frame(d, id, ac) {
    const s = get(id, 'surface');
    if (!s) return stale(id);
    // The canvas takes the surface's size here, so the old picture stays until the next frame.
    if (s.canvas.width !== s.w || s.canvas.height !== s.h) [s.canvas.width, s.canvas.height] = [s.w, s.h];
    const e = d.createCommandEncoder();
    e.copyTextureToTexture({ texture: s.obj }, { texture: s.ctx.getCurrentTexture() }, [s.w, s.h]);
    d.queue.submit([e.finish()]);
    await Promise.race([new Promise((r) => requestAnimationFrame(r)), aborted(ac)]);
    return [200];
  }

  function texture(d, num, text, body, task) {
    const [format, usage, mips, o] = text.split('\t');
    const w = Math.floor(num / 2 ** 32);
    const hh = num % 2 ** 32;
    const px = { rgba8unorm: 4, 'rgba8unorm-srgb': 4, rgba16float: 8, r32float: 4 }[format];
    if (body.length && (!px || body.length !== w * hh * px)) return [9, `${body.length} bytes for a ${w}x${hh} ${format} texture`];
    const obj = d.createTexture({ size: [w, hh], format, mipLevelCount: mips === '1' ? Math.floor(Math.log2(Math.max(w, hh))) + 1 : 1, usage: bits(+usage, TEX, GPUTextureUsage) | (body.length ? GPUTextureUsage.COPY_DST : 0) });
    if (body.length) d.queue.writeTexture({ texture: obj }, body, { bytesPerRow: w * px }, [w, hh]);
    return [200, '', undefined, add({ kind: 'texture', obj }, o, task)];
  }

  // Kind 127 answers at once (no promise): runtime.js calls it from the plain import js_io.
  return (k, num, text, body, task, ac) => (k === 127 ? (free(num), [200]) : wait(k, num, text, body, task, ac));

  async function wait(k, num, text, body, task, ac) {
    if (k > 131) return [3, `not in this stage of the GPU kinds: kind ${k}`];
    const d = await (dev ??= open().catch((e) => [11, msg(e)]));
    if (Array.isArray(d)) return d;
    if (k === 120) return [200, adapter, undefined, 1];
    if (lost) return [11, lost];
    if (k === 128) return surface(d, text, task, ac);
    if (k === 129) {
      const s = get(num, 'surface');
      if (!s) return stale(num);
      const [w, hh] = text.split('\t').map(Number);
      if (w === s.w && hh === s.h && !(await Promise.race([new Promise((r) => s.waiters.push(() => r(true))), aborted(ac)]))) return [2];
      return h.get(num) === s ? [200, `${s.w}\t${s.h}`, undefined, num] : stale(num);
    }
    if (k === 130) return frame(d, num, ac);
    if (k === 121) return pipeline(d, num, text, body);
    if (k === 125) return dispatch(d, num, text, ac);
    if (k === 126) return read(d, num, text, ac);
    if (k === 124) return write(d, num, Number(text), body);
    return scoped(d, () => {
      if (k === 131) return texture(d, num, text, body, task);
      const [usage, o] = k === 122 ? [num, text] : text.split('\t');
      const id = newBuffer(d, k === 122 ? body.length : num, +usage, o, task);
      if (k === 122 && body.length) write(d, id, 0, body);
      return [200, '', undefined, id];
    });
  }
}

// The live handles of the page by kind and owner (a test hook: `(await import('./gpu.js')).gpuStats()`).
export function gpuStats() {
  const out = { handles: 0, buffer: 0, texture: 0, pipeline: 0, surface: 0, task: [] };
  for (const t of tables) for (const [id, x] of t) (out.handles++, out[x.kind]++, x.owner === 'task' && out.task.push(id));
  return out;
}

const aborted = (ac) => new Promise((r) => (ac.signal.aborted ? r(false) : ac.signal.addEventListener('abort', () => r(false), { once: true })));
const msg = (e) => (e && e.message ? e.message : String(e));
