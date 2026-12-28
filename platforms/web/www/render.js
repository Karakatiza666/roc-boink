// render.js: the render kinds and the render records of the GPU command list on the web
// (docs/design/gpu-game-design.md 5.2 and 5.4). `boink build` puts it in a site only for an app of
// core Render, `GpuDevice.sampler!` or `GpuDevice.target!`. gpu.js loads it (the page's add-on
// `render`) for kinds 132 to 135, `game(k, num, text, body, ac, env)` with the env of game.js, and
// game.js takes `records` for the ops 0x0101 to 0x010C.
//
//   132 sampler: `text` "FILTER\tWRAP_U\tWRAP_V\tWRAP_W\tCOMPARE\tANISOTROPY\tLOD_MIN\tLOD_MAX\tMARK".
//   133 Target surface: `text` "NAME\tMARK", of a `<canvas data-gpu=NAME>`; `num` the surface,
//       `text` "W\tH\tFORMAT". A name is Storage (128) or Target, not both (9).
//   134 render pipelines: `num` is their count. `body` has for each one the byte length of its
//       WGSL (U32), the byte length of its shape (U32), the WGSL and the shape. The shape is the
//       lines of packages/core/Render.roc (`shape_text`). `body` of the answer has one U32 handle
//       for each. All of them compile at the same time. Equal shapes give one pipeline.
//   135 bind group: `num` the pipeline, `text` the group index, `body` one line for each slot.
//       The owner of pipelines and bind groups is App.
// MARK is the text that `boink build` finds in the wasm (zig/boink/src/site.zig `render_mark`).

const text8 = new TextDecoder();
// Ids of the render kinds: above those of gpu.js (1, 2, ...), in one handle table.
const IDS = 2 ** 30;
const WRAP = { Clamp: 'clamp-to-edge', Repeat: 'repeat', Mirror: 'mirror-repeat' };
const COMPARE = { Less: 'less', LessEqual: 'less-equal', Equal: 'equal', GreaterEqual: 'greater-equal', Greater: 'greater', NotEqual: 'not-equal', Always: 'always', Never: 'never' };
const VERTEX = { F32: 'float32', F32x2: 'float32x2', F32x3: 'float32x3', F32x4: 'float32x4', U32: 'uint32', U8x4: 'uint8x4', U8x4Norm: 'unorm8x4', U16x2: 'uint16x2', U16x2Norm: 'unorm16x2', I16x2Norm: 'snorm16x2', I16x4Norm: 'snorm16x4' };
const TARGET = { Rgba8: 'rgba8unorm', Rgba8Srgb: 'rgba8unorm-srgb', Rgba16Float: 'rgba16float', Rg11b10Float: 'rg11b10ufloat' };
// The slot kinds that take no buffer. Each has the entry of its bind group layout, and the tag and
// the handle kind of its resource.
const SLOT = {
  Texture2d: [{ texture: {} }, 'Tex', 'texture'],
  Texture2dArray: [{ texture: { viewDimension: '2d-array' } }, 'Tex', 'texture'],
  TextureDepth: [{ texture: { sampleType: 'depth' } }, 'Tex', 'texture'],
  Sampler: [{ sampler: {} }, 'Samp', 'sampler'],
  CompareSampler: [{ sampler: { type: 'comparison' } }, 'Samp', 'sampler'],
};
const TOPOLOGY = { Triangles: 'triangle-list', TriangleStrip: 'triangle-strip', Lines: 'line-list', Points: 'point-list' };
const blend = (srcFactor, dstFactor, alphaSrc) => ({ color: { srcFactor, dstFactor }, alpha: { srcFactor: alphaSrc, dstFactor } });
const BLEND = { Alpha: blend('src-alpha', 'one-minus-src-alpha', 'one'), Premultiplied: blend('one', 'one-minus-src-alpha', 'one'), Add: blend('one', 'one', 'one') };
const states = new WeakMap();
const stateOf = (env) => {
  let s = states.get(env.h);
  if (!s) states.set(env.h, (s = { next: IDS, pipes: new Map(), watch: null }));
  return s;
};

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
    r = [9, e?.message || String(e)];
  }
  const scopes = [d.popErrorScope(), d.popErrorScope()];
  r = await Promise.resolve(r).catch((e) => [9, e?.message || String(e)]);
  const [v, m] = await Promise.all(scopes);
  if (m) return [8, m.message];
  return v ? [9, v.message] : r;
}

// Kinds 132 to 135: the answer [status, text, body, num]. Every object has the owner App. The
// entry has the name of game.js's, so gpu.js routes to either with one call.
export async function game(k, num, text, body, ac, env) {
  const s = stateOf(env);
  const d = await env.device();
  if (Array.isArray(d)) return d;
  if (env.lost()) return [11, env.lost()];
  if (k === 133) return target(d, env, s, text.split('\t')[0], ac);
  const add = (x) => {
    env.h.set(++s.next, ((x.owner = 'app'), x));
    return [200, '', undefined, s.next];
  };
  if (k === 134) return pipelines(d, env, s, add, num, body);
  if (k === 135) return group(d, env, add, num, Number(text), body);
  const [filter, u, v, w, compare, aniso, lo, hi] = text.split('\t');
  const f = filter.toLowerCase();
  return scoped(d, () => add({ kind: 'sampler', obj: d.createSampler({ magFilter: f, minFilter: f, mipmapFilter: f, addressModeU: WRAP[u], addressModeV: WRAP[v], addressModeW: WRAP[w], compare: COMPARE[compare], maxAnisotropy: +aniso, lodMinClamp: +lo, lodMaxClamp: +hi }) }));
}

// Kind 133: the canvas itself is the target, so a pass draws into it with no copy. The record
// is a surface of gpu.js with `t` (the format) and no storage texture, so 127 frees it and 129
// waits for a new size. The canvas takes a new size at the next pass that draws into it.
async function target(d, env, s, name, ac) {
  const shown = (id, x) => (x.t ? [200, `${x.w}\t${x.h}\t${x.t}`, undefined, id] : [9, `"${name}" is a Storage surface`]);
  const have = () => env.names.get(name);
  if (have() !== undefined) return shown(have(), env.h.get(have()));
  const find = () => env.root.querySelector(`canvas[data-gpu="${CSS.escape(name)}"]`);
  while (!(find()?.clientWidth > 0 && find().clientHeight > 0)) {
    if (ac.signal.aborted) return [2];
    await new Promise((r) => requestAnimationFrame(r));
  }
  if (have() !== undefined) return shown(have(), env.h.get(have()));
  const canvas = find();
  const ctx = canvas.getContext('webgpu');
  if (!ctx) return [9, `the canvas "${name}" has another context`];
  const t = navigator.gpu.getPreferredCanvasFormat();
  ctx.configure({ device: d, format: t, usage: GPUTextureUsage.RENDER_ATTACHMENT, alphaMode: 'opaque' });
  const r = canvas.getBoundingClientRect();
  const x = { kind: 'surface', name, canvas, ctx, t, w: Math.max(1, Math.round(r.width * devicePixelRatio)), h: Math.max(1, Math.round(r.height * devicePixelRatio)), waiters: [], owned: [], owner: 'app' };
  [canvas.width, canvas.height] = [x.w, x.h];
  x.ro = new ResizeObserver(([e]) => {
    const b = e.devicePixelContentBoxSize?.[0];
    const w = Math.max(1, b ? b.inlineSize : Math.round(e.contentRect.width * devicePixelRatio));
    const h = Math.max(1, b ? b.blockSize : Math.round(e.contentRect.height * devicePixelRatio));
    if (w === x.w && h === x.h) return;
    [x.w, x.h] = [w, h];
    env.fit(x);
    for (const f of x.waiters.splice(0)) f();
  });
  try {
    x.ro.observe(canvas, { box: 'device-pixel-content-box' });
  } catch {
    x.ro.observe(canvas);
  }
  const id = ++s.next;
  env.h.set(id, x);
  env.names.set(name, id);
  // A surface whose element goes is freed, with what it owns.
  s.watch ??= new MutationObserver(() => {
    for (const sid of [...env.names.values()]) if (!env.h.get(sid).canvas.isConnected) env.free(sid);
  });
  s.watch.observe(env.root, { childList: true, subtree: true });
  return shown(id, x);
}

// Kind 134: every shape of `body`, or the first error in their order.
async function pipelines(d, env, s, add, count, body) {
  const v = new DataView(body.buffer, body.byteOffset, body.byteLength);
  const shapes = [];
  for (let at = 0; at < body.length; ) {
    const [source, layout] = at + 8 <= body.length ? [v.getUint32(at, true), v.getUint32(at + 4, true)] : [body.length, 0];
    const end = at + 8 + source + layout;
    if (end > body.length) return [9, `shape ${shapes.length}: past the end of the body`];
    shapes.push([text8.decode(body.subarray(at + 8, end - layout)), text8.decode(body.subarray(end - layout, end))]);
    at = end;
  }
  if (shapes.length !== count) return [9, `${shapes.length} shapes for ${count}`];
  const answers = await Promise.all(shapes.map(([source, layout]) => cached(d, env, s, add, source, layout)));
  const bad = answers.findIndex((a) => a[0] !== 200);
  if (bad >= 0) return count > 1 ? [answers[bad][0], `shape ${bad}: ${answers[bad][1]}`] : answers[bad];
  return [200, '', new Uint8Array(new Uint32Array(answers.map((a) => a[3])).buffer)];
}

// The pipeline of a shape. `s.pipes` keeps the promise of the answer, so two calls at the same time
// with equal shapes give one pipeline.
async function cached(d, env, s, add, source, layout) {
  const key = `${layout}\0${source}`;
  const old = s.pipes.get(key);
  const have = old && (await old);
  if (have && env.h.has(have[3])) return have;
  if (s.pipes.get(key) !== old) return cached(d, env, s, add, source, layout);
  const made = pipeline(d, add, source, layout);
  s.pipes.set(key, made);
  const answer = await made;
  if (answer[0] !== 200) s.pipes.delete(key);
  return answer;
}

// A render pipeline with explicit bind group layouts (for dynamic offsets).
function pipeline(d, add, source, layout) {
  const o = { buffer: [], target: [], groups: [], samples: [1], bias: [0, 0] };
  for (const line of layout.split('\n')) {
    const [tag, ...v] = line.split('\t');
    if (tag === 'buffer') o.buffer.push(v);
    else if (tag === 'target') o.target.push(v);
    else if (tag === 'group') o.groups.push([]);
    else if (tag === 'slot') o.groups.at(-1).push(v);
    else o[tag] = v;
  }
  if (o.target.some(([format]) => format === 'Rg11b10Float') && !d.features.has('rg11b10ufloat-renderable')) return [3, 'a Rg11b10Float target: not on this device'];
  return scoped(d, () => {
    const module = d.createShaderModule({ code: source });
    const stages = { Vertex: GPUShaderStage.VERTEX, Fragment: GPUShaderStage.FRAGMENT, Both: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT };
    const resource = (kind, size, dynamic) => (kind === 'Uniform' ? { buffer: { type: 'uniform', minBindingSize: +size, hasDynamicOffset: dynamic === '1' } } : kind === 'Storage' ? { buffer: { type: 'read-only-storage', minBindingSize: +size } } : SLOT[kind][0]);
    const layouts = o.groups.map((slots) => d.createBindGroupLayout({ entries: slots.map(([binding, at, ...kind]) => ({ binding: +binding, visibility: stages[at], ...resource(...kind) })) }));
    const [compare, write] = o.depth;
    const bias = o.bias.some(Number) && { depthBias: +o.bias[0], depthBiasSlopeScale: +o.bias[1] };
    const made = d.createRenderPipelineAsync({
      layout: d.createPipelineLayout({ bindGroupLayouts: layouts }),
      vertex: {
        module,
        entryPoint: o.vertex[0],
        buffers: o.buffer.map(([stride, step, list]) => ({ arrayStride: +stride, stepMode: step === 'PerInstance' ? 'instance' : 'vertex', attributes: (list ? list.split(',') : []).map((a) => a.split(':')).map(([location, format, offset]) => ({ shaderLocation: +location, format: VERTEX[format], offset: +offset })) })),
      },
      // A pipeline with an empty entry name draws depth only.
      fragment: o.fragment[0] ? { module, entryPoint: o.fragment[0], targets: o.target.map(([format, mode]) => ({ format: TARGET[format] ?? navigator.gpu.getPreferredCanvasFormat(), blend: BLEND[mode] })) } : undefined,
      primitive: { topology: TOPOLOGY[o.topology[0]], cullMode: o.cull[0].toLowerCase() },
      depthStencil: compare === 'NoDepth' ? undefined : { format: 'depth32float', depthCompare: COMPARE[compare], depthWriteEnabled: write === '1', ...bias },
      multisample: { count: +o.samples[0] },
    });
    // The messages of the WGSL compiler say more than the error of the pipeline.
    const messages = module.getCompilationInfo().then((i) => i.messages.filter((m) => m.type === 'error').map((m) => `${m.lineNum}:${m.linePos}: ${m.message}`));
    return Promise.allSettled([made, messages]).then(([p, m]) => (m.value?.length ? [9, m.value.join('\n')] : p.value ? add({ kind: 'render', obj: p.value, layouts, groups: o.groups }) : [9, p.reason?.message || String(p.reason)]));
  });
}

// Kind 135: group `index` of pipeline `id`, one line "Buf ID OFFSET SIZE", "Tex ID" or
// "Samp ID" for each slot, in order.
function group(d, env, add, id, index, body) {
  const p = env.get(id, 'render');
  if (!p) return [9, `stale or wrong handle ${id}`];
  const slots = p.groups[index];
  if (!slots) return [9, `the pipeline has no group ${index}`];
  const lines = text8.decode(body).split('\n').filter(Boolean);
  if (lines.length !== slots.length) return [9, `${lines.length} entries for ${slots.length} slots`];
  const entries = [];
  let dynamic = 0;
  for (const [i, [binding, , kind, , dyn]] of slots.entries()) {
    const [tag, handle, offset, size] = lines[i].split('\t');
    const [, want, type] = SLOT[kind] ?? [0, 'Buf', 'buffer'];
    const x = env.get(+handle, type);
    if (tag !== want || !x) return [9, `entry ${i}: ${kind} needs a live ${type}`];
    let resource = () => x.obj;
    if (type === 'texture') resource = () => slotView(kind, x, env);
    else if (type === 'buffer') {
      const n = +size || x.len - +offset;
      if (n <= 0 || +offset + n > x.len) return [9, `entry ${i}: ${offset}+${size} of ${x.len} bytes`];
      const range = { buffer: x.obj, offset: +offset, size: n };
      resource = () => range;
    }
    if (dyn === '1') dynamic++;
    entries.push({ binding: +binding, resource, x });
  }
  // When gpu.js replaces a texture of the group (`follow!`), it sets `obj` to null. The next list
  // that binds the group calls `make`.
  const make = () => d.createBindGroup({ layout: p.layouts[index], entries: entries.map(({ binding, resource }) => ({ binding, resource: resource() })) });
  return scoped(d, () => add({ kind: 'group', obj: make(), make, dynamic, uses: entries.map((e) => e.x) }));
}

// The view of texture `x` for a slot of `kind`. An array slot and a depth slot of a texture with a
// stencil do not take the default view: with one layer it has the dimension 2d, and with a stencil
// it has two aspects.
function slotView(kind, x, env) {
  if (kind === 'Texture2dArray') return x.obj.createView({ dimension: '2d-array' });
  if (kind === 'TextureDepth' && x.obj.format === 'depth24plus-stencil8') return x.obj.createView({ aspect: 'depth-only' });
  return env.view(x);
}

// Flags of `BeginPass`.
const [KEEP_COLOUR, KEEP_DEPTH, DROP_COLOUR, DROP_DEPTH] = [1, 2, 4, 8];

// The view of texture `x` that a pass draws into: level 0 of layer 0.
const targetView = (x, env) => (x.obj.mipLevelCount * x.obj.depthOrArrayLayers === 1 ? env.view(x) : x.obj.createView({ dimension: '2d', mipLevelCount: 1, arrayLayerCount: 1 }));

// What a pass can draw or resolve into, by its handle `id`: { x, w, h, format, samples, view }, or
// null. `view` is null for a surface, whose texture is a new one in each frame.
function targetOf(id, env) {
  const x = env.h.get(id);
  if (x?.kind === 'surface' && x.t) return { x, w: x.w, h: x.h, format: x.t, samples: 1, view: null };
  const t = x?.kind === 'texture' && x.obj;
  if (!t || !(t.usage & GPUTextureUsage.RENDER_ATTACHMENT)) return null;
  return { x, w: t.width, h: t.height, format: t.format, samples: t.sampleCount, view: targetView(x, env) };
}

// The words of `BeginPass` are colour, resolve, flags, clear r, g, b, a, depth and depth clear.
// Fills the plan entry `r` and gives { skip }, or a text that says why the record is wrong. `skip`
// is true if two targets have different sizes. The host checks such a pass and does not run it.
function beginPass({ i, r, arg, env, reports }, float) {
  const [colourId, resolveId, flags, depthId] = [arg(0), arg(1), arg(2), arg(7)];
  if (flags > 15) return `pass flags ${flags}`;
  if (!colourId && !depthId) return 'a pass with no colour and no depth';
  if (resolveId && !colourId) return 'a resolve with no colour';
  const colour = colourId ? targetOf(colourId, env) : null;
  if (colourId && (!colour || colour.format.startsWith('depth'))) return `target ${colourId}: not a Target surface or colour texture`;
  const resolve = resolveId ? targetOf(resolveId, env) : null;
  if (resolveId) {
    if (!resolve) return `resolve target ${resolveId}: not a Target surface or texture`;
    if (colour.samples === 1 || resolve.samples !== 1) return `a resolve of ${colour.samples} samples into ${resolve.samples}`;
    if (colour.format !== resolve.format) return `a resolve of ${colour.format} into ${resolve.format}`;
  }
  const depth = depthId ? targetOf(depthId, env) : null;
  if (depthId) {
    if (!depth?.format.startsWith('depth')) return `depth texture ${depthId}: not a live depth texture with the Target usage`;
    if (colour && colour.samples !== depth.samples) return `a depth texture of ${depth.samples} samples for ${colour.samples}`;
  }
  Object.assign(r, { colour, resolve, depth, flags, clear: [float(3), float(4), float(5), float(6)], depthClear: float(8), uses: [colour, resolve, depth].filter(Boolean).map((t) => t.x) });
  const other = colour && [resolve, depth].find((t) => t && (t.w !== colour.w || t.h !== colour.h));
  if (other) reports.push(`command ${i}: a ${other.w}x${other.h} ${other === depth ? 'depth' : 'resolve'} texture for a ${colour.w}x${colour.h} target`);
  return { skip: !!other };
}

// The view of a target for the pass that starts. A new canvas size clears the picture, so the
// canvas takes the size of its surface here and not in the resize callback.
function viewNow({ x, view }) {
  if (view) return view;
  if (x.canvas.width !== x.w || x.canvas.height !== x.h) [x.canvas.width, x.canvas.height] = [x.w, x.h];
  return x.ctx.getCurrentTexture().createView();
}

// The records of a render pass, for the check and the encode of game.js.
export const records = {
  // `c`: the record (`r` is its plan entry) and the helpers of the check of game.js. Gives the
  // error of `c.bad`, or nothing, and sets `c.pass`: null, or the { skip } of `beginPass`.
  check(c) {
    const { op, i, a, r, v, arg, big2, want, bad, buf, env, reports } = c;
    if (op > 0x010c) return bad(`op 0x${op.toString(16)}: not on this host yet`, 3);
    let pass = c.pass;
    if (op === 0x0101 ? pass : !pass) return bad(pass ? 'BeginPass inside a pass' : 'a render record outside a pass');
    const float = (j) => v.getFloat32(a + 4 * j, true);
    let e;
    if (op === 0x0101) {
      if ((e = want(9))) return e;
      pass = beginPass(c, float);
      if (typeof pass === 'string') return bad(pass);
    } else if (op === 0x0102) {
      if ((e = want(0))) return e;
    } else if (op === 0x0103) {
      if ((e = want(1))) return e;
      if (!(r.p = env.get(arg(0), 'render'))) return bad(`stale or wrong pipeline ${arg(0)}`);
    } else if (op === 0x0104) {
      if ((e = want(3 + arg(2)))) return e;
      const g = env.get(arg(1), 'group');
      if (!g) return bad(`stale or wrong bind group ${arg(1)}`);
      if (arg(2) !== g.dynamic) return bad(`${arg(2)} dynamic offsets for ${g.dynamic}`);
      Object.assign(r, { index: arg(0), g, offsets: Array.from({ length: arg(2) }, (_, j) => arg(3 + j)), uses: g.uses });
    } else if (op === 0x0105 || op === 0x0106) {
      if ((e = want(4))) return e;
      const index = op === 0x0106;
      const t = buf(arg(index ? 0 : 1));
      if (!t) return bad(`stale or wrong buffer ${arg(index ? 0 : 1)}`);
      const off = big2(2);
      if (off % 4 || off > t.len) return bad(`offset ${off} of ${t.len} bytes (a multiple of 4)`);
      if (index && arg(1) !== 16 && arg(1) !== 32) return bad(`an index of ${arg(1)} bits`);
      Object.assign(r, { t, off, slot: arg(0), bits: arg(1) });
    } else if (op === 0x0107 || op === 0x010a) {
      if ((e = want(4))) return e;
      r.n = [arg(0), arg(1), arg(2), arg(3)];
    } else if (op === 0x0108) {
      if ((e = want(5))) return e;
      r.n = [arg(0), arg(1), arg(2), v.getInt32(a + 12, true), arg(4)];
    } else if (op === 0x010b || op === 0x010c) {
      if ((e = want(3))) return e;
      const t = c.indirect(arg(0), big2(1), op === 0x010b ? 16 : 20);
      if (typeof t === 'string') return bad(t);
      Object.assign(r, { t, off: big2(1) });
    } else if (op === 0x0109) {
      if ((e = want(6))) return e;
      r.n = [0, 1, 2, 3, 4, 5].map(float);
    }
    // The buffer of a vertex, index or indirect record.
    if (r.t) r.uses = [r.t];
    c.pass = pass;
  },

  // Encode `r` into the command encoder `e`, with the open render pass `draw`: the pass after it.
  encode(e, draw, r) {
    if (r.op === 0x0101) {
      const { colour, resolve, depth, flags } = r;
      const store = (drop) => (flags & drop ? 'discard' : 'store');
      const depthLoadOp = flags & KEEP_DEPTH ? 'load' : 'clear';
      const stencil = depth?.format === 'depth24plus-stencil8' && { stencilLoadOp: 'clear', stencilStoreOp: 'discard' };
      draw = e.beginRenderPass({
        colorAttachments: colour ? [{ view: viewNow(colour), resolveTarget: resolve ? viewNow(resolve) : undefined, loadOp: flags & KEEP_COLOUR ? 'load' : 'clear', storeOp: store(DROP_COLOUR), clearValue: r.clear }] : [],
        depthStencilAttachment: depth ? { view: viewNow(depth), depthLoadOp, depthStoreOp: store(DROP_DEPTH), depthClearValue: r.depthClear, ...stencil } : undefined,
        // Set by game.js when the list asks for the times of its sections.
        timestampWrites: r.time,
      });
    } else if (r.op === 0x0102) {
      draw.end();
      return null;
    } else if (r.op === 0x0103) draw.setPipeline(r.p.obj);
    else if (r.op === 0x0104) draw.setBindGroup(r.index, (r.g.obj ??= r.g.make()), r.offsets);
    else if (r.op === 0x0105) draw.setVertexBuffer(r.slot, r.t.obj, r.off);
    else if (r.op === 0x0106) draw.setIndexBuffer(r.t.obj, r.bits === 16 ? 'uint16' : 'uint32', r.off);
    else if (r.op === 0x0107) draw.draw(...r.n);
    else if (r.op === 0x0108) draw.drawIndexed(...r.n);
    else if (r.op === 0x0109) draw.setViewport(...r.n);
    else if (r.op === 0x010a) draw.setScissorRect(...r.n);
    else if (r.op === 0x010b) draw.drawIndirect(r.t.obj, r.off);
    else if (r.op === 0x010c) draw.drawIndexedIndirect(r.t.obj, r.off);
    return draw;
  },
};
