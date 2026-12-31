// gpu.js: the web host of core GpuDevice and Gpu (kinds 120 to 131 of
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
//   131 texture: `num` WIDTH * 2^32 + HEIGHT, `text` "FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\t
//       DEPTH\tSAMPLES\tGENERATE" (tags by their Roc names), `body` the bytes of 6.4: levels, slices,
//       tight rows. core checks the wrong values (9); 3 for a format, usage or sample count that
//       the device does not give, bytes in a depth format, GENERATE on a format with no CPU mips.
//       With a tenth field "SURFACE SCALE" the texture follows the surface. Then `num` is 0 and
//       `text` of the answer is "W\tH". A resize of the surface replaces the texture and keeps its id.
//   132 to 135 (sampler, Target surface, render pipeline, bind group): render.js (the page's
//   add-on `render`); 136 command list, 137 limits and the frame loop of an app with a `game` (0,
//   from runtime.js), 138 wait for a sent list: game.js (the add-on `game`). Both on this table.
// Statuses: 2 canceled (runtime.js), 8 out of memory, 9 invalid (`text`), 11 device lost.

// The live handle tables of the page, and their caches, for gpuStats.
const tables = new Set();

// The most cached bind groups, and the most free staging buffers and their largest size.
const MAX_GROUPS = 1024;
const MAX_STAGED = 8;
const STAGE_BYTES = 4194304;

// The bind group cache of the replay of frame lists (game.js), with the key, invalidation and
// eviction rules of the native hosts (perf-010 P1). `key`: the pipeline id, then for each binding
// the resource id, its generation and the offset and size of the entry. An entry that leaves the
// cache is `dead`, so a plan that holds it looks it up again. `serial` counts the lists, `sub`
// the submissions, `epoch` the frees and remade surface textures (a kept plan needs the same).
function bindCache() {
  const map = new Map();
  // `dead`: game.js keeps the entry on the record.
  const purge = (f) => map.forEach((e) => f(e) && ((e.dead = true), map.delete(e.key)));
  const c = {
    serial: 0,
    sub: 0,
    epoch: 0,
    made: 0,
    dispatches: 0,
    // Of the last list: the two counts, and the groups cached at its end.
    last: [0, 0, 0],
    get: (key) => map.get(key),
    // Keep the group of `key`.
    add(key, group) {
      if (map.size >= MAX_GROUPS) {
        let old;
        for (const e of map.values()) if (!old || e.used < old.used) old = e;
        purge((e) => e === old);
      }
      const e = { key, group, used: c.serial, made: c.serial };
      map.set(key, e);
      c.made++;
      return e;
    },
    // Handle `id` is freed, or its surface texture is made again. A key is the pipeline id, then
    // four numbers for each binding, the first the resource id.
    drop(id) {
      c.epoch++;
      purge((e) => e.key.split(',').some((v, i) => (!i || i % 4 === 1) && +v === id));
    },
    // List `serial` failed: the groups it made may be error objects.
    failed: (serial) => purge((e) => e.made === serial),
    clear: () => purge(() => true),
    end: (made, dispatches) => (c.last = [c.made - made, c.dispatches - dispatches, map.size]),
  };
  return c;
}

// The view of handle `x` for a kernel, made once for its texture. It has the dimension that the app
// declared (`x.dim`). The default dimension of WebGPU depends on the count of layers: it is `2d` for
// an array of one layer.
const view = (x) => (x.view ??= x.obj.createView({ dimension: x.dim }));

// The dimension of that view. WGSL has no storage cube, so a cube that a kernel writes is an array
// of its faces.
const viewDimension = (dim, layers, storage) => ({ D2: '2d', D2Array: '2d-array', D3: '3d' })[dim] ?? (storage ? '2d-array' : layers > 1 ? 'cube-array' : 'cube');

export function gpu(files, prefix, root, module, signal, addon) {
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
  const bcache = (h.binds = bindCache());
  // Errors of the device outside every error scope (a frame list of a release build): their
  // count, and who is told.
  const errors = { n: 0, listeners: [] };
  // A frame loop opens the device with the fast adapter.
  let game = false;
  // Free MAP_READ buffers for reads, by size.
  const staged = [];
  const staging = {
    take(d, len) {
      const size = 2 ** Math.ceil(Math.log2(Math.max(len, 256)));
      const i = staged.findIndex((b) => b.size === size);
      return i < 0 ? d.createBuffer({ size, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST }) : staged.splice(i, 1)[0];
    },
    // `b` must be unmapped, with no submit that writes it still to run.
    give(b) {
      if (staged.length < MAX_STAGED && b.size <= STAGE_BYTES) staged.push(b);
      else b.destroy();
    },
  };

  async function open() {
    if (!navigator.gpu) return [3, 'WebGPU: this browser has no navigator.gpu'];
    // The kind 0 of a frame loop is asked in the same turn as the first task's kinds: wait for it.
    await null;
    const a = await navigator.gpu.requestAdapter(game ? { powerPreference: 'high-performance' } : {}).catch(() => null);
    if (!a) return [6, 'WebGPU: no adapter'];
    // The adapter's buffer limits: the defaults are 128 MiB a binding, under the states of a 4K kernel.
    const { maxBufferSize, maxStorageBufferBindingSize } = a.limits;
    // `wait!` and `time_sections` need the timestamps. `Render.caps!` tells the app of the others.
    const requiredFeatures = ['timestamp-query', 'texture-compression-bc', 'texture-compression-astc', 'texture-compression-etc2', 'rg11b10ufloat-renderable'].filter((f) => a.features.has(f));
    const d = await a.requestDevice({ requiredFeatures, requiredLimits: { maxBufferSize, maxStorageBufferBindingSize } });
    // The adapter for kind 120's `text` (GPUAdapterInfo; native hosts give theirs too).
    const i = a.info || {};
    adapter = [i.vendor, i.architecture, i.description].filter(Boolean).join(' ') || 'WebGPU';
    d.lost.then((i) => {
      lost = i.message || 'device lost';
      bcache.clear();
    });
    d.addEventListener('uncapturederror', (e) => {
      errors.n++;
      bcache.clear();
      for (const f of errors.listeners) f(e.error);
    });
    return d;
  }

  // A new handle `x` with owner text `o`; a task owner frees it at the end of the task's scope.
  // A pipeline and a surface take their number with `reserve` before the first wait, so the
  // numbers follow the order of the calls and not of what is ready first: a tape needs that.
  const reserve = () => next++;
  function add(x, o, task, id = reserve()) {
    h.set(id, x);
    x.id = id;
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
    bcache.drop(id);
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

  const BUF = [1, 2, 4, 8, 16, 32, 64].map((b, i) => [b, ['STORAGE', 'UNIFORM', 'VERTEX', 'INDEX', 'COPY_SRC', 'COPY_DST', 'INDIRECT'][i]]);
  // An older browser has no `TRANSIENT_ATTACHMENT`: the texture is then an ordinary target.
  const TEX = [1, 2, 4, 8, 16, 32].map((b, i) => [b, ['TEXTURE_BINDING', 'STORAGE_BINDING', 'RENDER_ATTACHMENT', 'COPY_SRC', 'COPY_DST', 'TRANSIENT_ATTACHMENT'][i]]);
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
    if (old) remade(s);
    fit(s);
  }

  // Handle `x` has a new texture and the same id. A new generation gives the bind groups of game.js
  // a new key, and render.js makes its bind groups again (`obj` null).
  function remade(x) {
    x.gen = (x.gen ?? 0) + 1;
    x.view = x.drawn = null;
    bcache.drop(x.id);
    for (const g of h.values()) if (g.kind === 'group' && g.uses.includes(x)) g.obj = null;
  }

  // Replace the textures that follow surface `s`, which has a new size.
  function fit(s) {
    for (const x of s.owned.map((id) => h.get(id))) {
      if (!x?.make) continue;
      const [w, hh] = followed(s, x.scale);
      if (w === x.obj.width && hh === x.obj.height) continue;
      x.obj.destroy();
      x.obj = x.make(w, hh);
      remade(x);
    }
  }

  // Kind 128, and kind 133 of render.js: the surface of the canvas `name`, once it is laid out.
  // `t` is the format of a Target surface. Its canvas is the target of a pass, so it has no storage
  // texture. A Storage surface has no `t`.
  async function surface(d, name, ac, t) {
    if (names.has(name)) {
      const s = h.get(names.get(name));
      if (s.t && !t) return [9, 'Target surface'];
      if (t && !s.t) return [9, `"${name}" is a Storage surface`];
      return shown(s);
    }
    const id = reserve();
    const find = () => root.querySelector(`canvas[data-gpu="${CSS.escape(name)}"]`);
    if (!(await until(() => find()?.clientWidth > 0 && find().clientHeight > 0, ac))) return [2];
    if (names.has(name)) return surface(d, name, ac, t);
    const canvas = find();
    const ctx = canvas.getContext('webgpu');
    if (!ctx) return [9, `the canvas "${name}" has another context`];
    ctx.configure({ device: d, format: t ?? 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | (t ? 0 : GPUTextureUsage.COPY_DST), alphaMode: 'opaque' });
    const pixels = (n) => Math.max(1, Math.round(n * devicePixelRatio));
    const s = { kind: 'surface', name, canvas, ctx, t, obj: null, w: 0, h: 0, waiters: [], owned: [] };
    const size = (w, hh) => {
      if (!t) return sizeTexture(d, s, w, hh);
      [s.w, s.h] = [w, hh];
      fit(s);
    };
    const r = canvas.getBoundingClientRect();
    size(pixels(r.width), pixels(r.height));
    if (t) [canvas.width, canvas.height] = [s.w, s.h];
    // The size in device pixels; a new size makes a new texture, wakes `resized!` and runs an idle
    // frame loop of this surface.
    s.ro = new ResizeObserver(([e]) => {
      const b = e.devicePixelContentBoxSize?.[0];
      const w = b ? Math.max(1, b.inlineSize) : pixels(e.contentRect.width);
      const hh = b ? Math.max(1, b.blockSize) : pixels(e.contentRect.height);
      if (h.get(s.id) !== s || (w === s.w && hh === s.h)) return;
      size(w, hh);
      for (const f of s.waiters.splice(0)) f();
      root[Symbol.for('boink.services')]?.sized?.(name);
    });
    try {
      s.ro.observe(canvas, { box: 'device-pixel-content-box' });
    } catch {
      s.ro.observe(canvas);
    }
    names.set(name, add(s, 'app', undefined, id));
    // A surface whose element goes is freed, with what it owns.
    watch ??= new MutationObserver(() => {
      for (const [, sid] of names) if (!h.get(sid).canvas.isConnected) free(sid);
    });
    watch.observe(root, { childList: true, subtree: true });
    return shown(s);
  }
  const shown = (s) => [200, [s.w, s.h, s.t].filter(Boolean).join('\t'), undefined, s.id];

  async function pipeline(d, contract, source, layout) {
    if (contract !== 1) return [9, `kernel contract ${contract}: not 1`];
    const text = new TextDecoder().decode(layout);
    const [entry, wg, ...lines] = text.split('\n');
    // The key is the whole layout (entry, workgroup, bindings) and the source.
    const key = `${text}\0${source}`;
    if (cache.has(key)) return [200, '', undefined, cache.get(key)];
    const id = reserve();
    return scoped(d, async () => {
      const module = d.createShaderModule({ code: source });
      const errs = (await module.getCompilationInfo()).messages.filter((m) => m.type === 'error');
      if (errs.length) return [9, errs.map((m) => `${m.lineNum}:${m.linePos}: ${m.message}`).join('\n')];
      const obj = await d.createComputePipelineAsync({ layout: 'auto', compute: { module, entryPoint: entry } });
      const binds = lines.filter(Boolean).map((l) => l.split(' ')).map(([slot, access, stride]) => ({ slot: +slot, access, stride: +stride }));
      add({ kind: 'pipeline', obj, key, wg: +wg || 1, binds }, 'app', undefined, id);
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
      if (x.kind === 'buffer' && b.stride > 0 && x.len % b.stride) return [9, `binding ${b.slot}: ${x.len} bytes not a multiple of stride ${b.stride}`];
      entries.push({ binding: b.slot, resource: x.kind === 'buffer' ? { buffer: x.obj } : x.obj && view(x) });
    }
    // The workgroups in each dimension; at most the device's limit in each.
    const groups = [Math.ceil(items[0] / p.wg), items[1] ?? 1, items[2] ?? 1];
    const max = d.limits.maxComputeWorkgroupsPerDimension;
    if (groups.some((g) => g > max)) return [9, `${items.join(' by ')} items: ${groups.join(' by ')} workgroups, over ${max}`];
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
    const tmp = staging.take(d, size);
    let out;
    try {
      const e = d.createCommandEncoder();
      e.copyBufferToBuffer(b.obj, off, tmp, 0, Math.min(size, b.obj.size - off));
      d.queue.submit([e.finish()]);
      await Promise.race([tmp.mapAsync(GPUMapMode.READ, 0, size), aborted(ac)]);
      if (ac.signal.aborted) return [2];
      out = new Uint8Array(tmp.getMappedRange(0, size)).slice(0, len);
      tmp.unmap();
      return [200, '', out];
    } finally {
      // A canceled or failed map may still run: that buffer is not used again.
      if (out) staging.give(tmp);
      else tmp.destroy();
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
    if (!s?.obj) return stale(id);
    // The canvas takes the surface's size here, so the old picture stays until the next frame.
    if (s.canvas.width !== s.w || s.canvas.height !== s.h) [s.canvas.width, s.canvas.height] = [s.w, s.h];
    const e = d.createCommandEncoder();
    e.copyTextureToTexture({ texture: s.obj }, { texture: s.ctx.getCurrentTexture() }, [s.w, s.h]);
    d.queue.submit([e.finish()]);
    await Promise.race([new Promise((r) => requestAnimationFrame(r)), aborted(ac)]);
    return [200];
  }

  function texture(d, num, text, body, task) {
    const [name, usage, mipText, o, dim, ...rest] = text.split('\t');
    const follow = rest[4]?.split(' ').map(Number);
    const s = follow && get(follow[0], 'surface');
    if (follow && !s) return stale(follow[0]);
    if (follow && !(follow[1] > 0)) return [9, `scale ${follow[1]}`];
    const [mips, layers, depth, samples, generate] = [mipText, ...rest.slice(0, 4)].map(Number);
    const [w, hh] = follow ? followed(s, follow[1]) : [Math.floor(num / 2 ** 32), num % 2 ** 32];
    const screen = name === 'Screen' && follow && Object.values(FORMATS).find(([f]) => f === (s.t ?? 'rgba8unorm'));
    const f = screen || FORMATS[name];
    if (!f || ![mips, layers, depth, samples].every((n) => n >= 1) || !['D2', 'D2Array', 'Cube', 'D3'].includes(dim)) return [9, `texture ${text}`];
    const [format, px, can, feature] = f;
    const block = feature?.startsWith('texture') ? 4 : 1;
    if (block > 1 && (!d.features.has(feature) || +usage & 6 || dim === 'D3')) return [3, `a ${name} texture: not on this device`];
    if (name === 'Rg11b10Float' && (+usage & 4 || samples > 1) && !d.features.has(feature)) return [3, 'a Rg11b10Float target: not on this device'];
    if (body.length && !px) return [3, `${name}: no initial data`];
    if (+usage & 2 && !can.includes('s')) return [3, `a ${name} storage texture: not in WebGPU core`];
    if (samples > 1 && (samples !== 4 || !can.includes('m'))) return [3, `${samples} samples of ${name}: WebGPU core has 1 or 4`];
    if (generate && !can.includes('g')) return [3, `generate_mips of ${name}: not on the web`];
    // Slices at level i: the layers, 6 a cube, or the depth of the level (D3).
    const slices = (i) => (dim === 'D3' ? lv(depth, i) : dim === 'D2' ? 1 : dim === 'Cube' ? 6 * layers : layers);
    const sent = generate ? 1 : mips;
    // The texels (or the blocks of a compressed format) on a side of `n` texels at level i.
    const units = (n, i) => Math.ceil(lv(n, i) / block);
    const bytes = (i) => units(w, i) * units(hh, i) * slices(i) * px;
    let len = 0;
    for (let i = 0; i < sent; i++) len += bytes(i);
    if (body.length && body.length !== len) return [9, `${body.length} bytes for a ${name} texture of ${len} bytes`];
    const make = (w, hh) => d.createTexture({ size: [w, hh, slices(0)], dimension: dim === 'D3' ? '3d' : '2d', format, mipLevelCount: mips, sampleCount: samples, usage: bits(+usage, TEX, GPUTextureUsage) | (body.length ? GPUTextureUsage.COPY_DST : 0) });
    const obj = make(w, hh);
    const kernelDim = viewDimension(dim, layers, +usage & 2);
    const levels = [];
    if (body.length) {
      let off = 0;
      for (let i = 0; i < sent; i++) {
        levels.push(body.subarray(off, off + bytes(i)));
        off += bytes(i);
      }
      for (let i = 1; generate && i < mips; i++) levels.push(halve(levels[i - 1], lv(w, i - 1), lv(hh, i - 1), slices(i - 1), dim === 'D3', px, name.endsWith('Srgb')));
      levels.forEach((l, i) => d.queue.writeTexture({ texture: obj, mipLevel: i }, l, { bytesPerRow: units(w, i) * px, rowsPerImage: units(hh, i) }, [units(w, i) * block, units(hh, i) * block, slices(i)]));
    }
    // `px` and `side`: the bytes of a texel or of a block, and its texels on a side.
    const x = { kind: 'texture', obj, dim: kernelDim, px, side: block };
    if (follow) return [200, `${w}\t${hh}`, undefined, add({ ...x, make, scale: follow[1] }, o, task)];
    return [200, '', undefined, add(x, o, task)];
  }

  // What the other add-ons of the page use. game.js and render.js get it with the task of the call,
  // assets.js reads it from the handler.
  const env = { h, get, device, names, add, reserve, surface, scoped, addon, lost: () => lost, root, cache: bcache, view, errors, staging };
  // Kind 127 answers at once (no promise): runtime.js calls it from the plain import js_io.
  const handler = (k, num, text, body, task, ac) => (k === 127 ? (free(num), [200]) : wait(k, num, text, body, task, ac));
  handler.env = env;
  return handler;

  function device() {
    return (dev ??= open().catch((e) => [11, msg(e)]));
  }
  async function wait(k, num, text, body, task, ac) {
    if (!k) game = true;
    if (!k || k > 131 && k < 139) return (await addon(k && k < 136 ? 'render' : 'game')).game(k, num, text, body, ac, Object.create(env, { task: { value: task } }));
    if (k > 131) return [3, `no GPU kind ${k}`];
    const d = await device();
    if (Array.isArray(d)) return d;
    if (k === 120) return [200, adapter, undefined, 1];
    if (lost) return [11, lost];
    if (k === 128) return surface(d, text, ac);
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
  // The bind groups of the replay of the lists, with the counter names of the native hosts
  // (`Service.listStats`): made and dispatched since the page started, both of the last list, and
  // the groups cached at its end.
  const sum = (f) => [...tables].reduce((n, t) => n + f(t.binds), 0);
  out.binds = { bind_groups_made: sum((c) => c.made), dispatches: sum((c) => c.dispatches), last_bind_groups: sum((c) => c.last[0]), last_dispatches: sum((c) => c.last[1]), cached_groups: sum((c) => c.last[2]) };
  return out;
}

// The size of a texture that follows surface `s`.
const followed = (s, scale) => [s.w, s.h].map((n) => Math.max(1, Math.floor(n * scale)));

// Kind 131 formats by Roc name: the WebGPU format, bytes per texel or block (0: depth, no bytes),
// what the device gives besides Sampled and Target (s storage, m 4 samples, g mips made on the CPU),
// and a device feature. A block format always needs its feature, Rg11b10Float only as a target.
const FORMATS = {
  R8: ['r8unorm', 1, 'mg'],
  Rg8: ['rg8unorm', 2, 'mg'],
  Rgba8: ['rgba8unorm', 4, 'smg'],
  Rgba8Srgb: ['rgba8unorm-srgb', 4, 'mg'],
  Bgra8: ['bgra8unorm', 4, 'mg'],
  Bgra8Srgb: ['bgra8unorm-srgb', 4, 'mg'],
  Rg16Float: ['rg16float', 4, 'm'],
  Rgba16Float: ['rgba16float', 8, 'sm'],
  R32Float: ['r32float', 4, 'sm'],
  Rgba32Float: ['rgba32float', 16, 's'],
  Depth32: ['depth32float', 0, 'm'],
  Depth24Stencil8: ['depth24plus-stencil8', 0, 'm'],
  Rg11b10Float: ['rg11b10ufloat', 4, 'm', 'rg11b10ufloat-renderable'],
  Bc5: ['bc5-rg-unorm', 16, '', 'texture-compression-bc'],
  Bc7: ['bc7-rgba-unorm', 16, '', 'texture-compression-bc'],
  Bc7Srgb: ['bc7-rgba-unorm-srgb', 16, '', 'texture-compression-bc'],
  Astc4x4: ['astc-4x4-unorm', 16, '', 'texture-compression-astc'],
  Astc4x4Srgb: ['astc-4x4-unorm-srgb', 16, '', 'texture-compression-astc'],
  EacRg11: ['eac-rg11unorm', 16, '', 'texture-compression-etc2'],
};
// Size n at level i (6.4).
const lv = (n, i) => Math.max(1, Math.floor(n / 2 ** i));
const toLinear = (v) => ((v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
const toSrgb = (v) => 255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * v ** (1 / 2.4) - 0.055);
// The next mip level of 8-bit texels (as hostlib/gpu/table.zig `halve`): each texel the mean of
// the 2 by 2 (D3: 2 by 2 by 2) texels under it, clamped at the edge; sRGB colors in linear light.
function halve(src, w, h, n, volume, px, srgb) {
  const [w2, h2, n2] = [lv(w, 1), lv(h, 1), volume ? lv(n, 1) : n];
  const out = new Uint8Array(w2 * h2 * n2 * px);
  const zs = volume ? 2 : 1;
  for (let z = 0; z < n2; z++)
    for (let y = 0; y < h2; y++)
      for (let x = 0; x < w2; x++)
        for (let c = 0; c < px; c++) {
          const lin = srgb && c < 3;
          let sum = 0;
          for (let dz = 0; dz < zs; dz++)
            for (let dy = 0; dy < 2; dy++)
              for (let dx = 0; dx < 2; dx++) {
                const sz = volume ? Math.min(2 * z + dz, n - 1) : z;
                const v = src[((sz * h + Math.min(2 * y + dy, h - 1)) * w + Math.min(2 * x + dx, w - 1)) * px + c];
                sum += lin ? toLinear(v) : v;
              }
          const m = sum / (4 * zs);
          out[((z * h2 + y) * w2 + x) * px + c] = Math.round(lin ? toSrgb(m) : m);
        }
  return out;
}

// Run `f()` in a validation and out-of-memory error scope: its answer, or 9 or 8. The scopes end
// before the first `await`, so they have only the errors of the calls that `f` makes at once.
// Several `scoped` can run at the same time.
async function scoped(d, f) {
  d.pushErrorScope('out-of-memory');
  d.pushErrorScope('validation');
  let r;
  try {
    r = f();
  } catch (e) {
    r = [9, msg(e)];
  }
  const scopes = [d.popErrorScope(), d.popErrorScope()];
  r = await Promise.resolve(r).catch((e) => [9, msg(e)]);
  const [v, m] = await Promise.all(scopes);
  if (m) return [8, m.message];
  return v ? [9, v.message] : r;
}

const aborted = (ac) => new Promise((r) => (ac.signal.aborted ? r(false) : ac.signal.addEventListener('abort', () => r(false), { once: true })));
const msg = (e) => (e && e.message ? e.message : String(e));
