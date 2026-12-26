// render.js: the render kinds and the render records of the GPU command list on the web
// (docs/design/gpu-game-design.md 5.2 and 5.4). `boink build` puts it in a site only for an app of
// core Render, `GpuDevice.sampler!` or `GpuDevice.target!`. gpu.js loads it (the page's add-on
// `render`) for kinds 132 to 135, `game(k, num, text, body, ac, env)` with the env of game.js, and
// game.js takes `records` for the ops 0x0101 to 0x010C.
//
//   132 sampler: `text` "FILTER\tWRAP_U\tWRAP_V\tWRAP_W\tCOMPARE\tANISOTROPY\tLOD_MIN\tLOD_MAX\tMARK".
//   133 Target surface: `text` "NAME\tMARK", of a `<canvas data-gpu=NAME>`; `num` the surface,
//       `text` "W\tH\tFORMAT". A name is Storage (128) or Target, not both (9).
//   134 render pipeline: `num` the contract (1), `text` WGSL, `body` the shape as the lines of
//       packages/core/Render.roc (`shape_bytes`). 135 bind group: `num` the pipeline, `text` the
//       group index, `body` one line per slot. Both App owner, pipelines cached by shape.
// MARK is the text that `boink build` finds in the wasm (zig/boink/src/site.zig `render_mark`).

const text8 = new TextDecoder();
// Ids of the render kinds: above those of gpu.js (1, 2, ...), in one handle table.
const IDS = 2 ** 30;
const WRAP = { Clamp: 'clamp-to-edge', Repeat: 'repeat', Mirror: 'mirror-repeat' };
const COMPARE = { Less: 'less', LessEqual: 'less-equal', Equal: 'equal', GreaterEqual: 'greater-equal', Greater: 'greater', NotEqual: 'not-equal', Always: 'always', Never: 'never' };
const VERTEX = { F32: 'float32', F32x2: 'float32x2', F32x3: 'float32x3', F32x4: 'float32x4', U32: 'uint32', U8x4Norm: 'unorm8x4' };
const TOPOLOGY = { Triangles: 'triangle-list', TriangleStrip: 'triangle-strip', Lines: 'line-list', Points: 'point-list' };
const blend = (srcFactor, dstFactor, alphaSrc) => ({ color: { srcFactor, dstFactor }, alpha: { srcFactor: alphaSrc, dstFactor } });
const BLEND = { Alpha: blend('src-alpha', 'one-minus-src-alpha', 'one'), Add: blend('one', 'one', 'one') };
const states = new WeakMap();
const stateOf = (env) => {
  let s = states.get(env.h);
  if (!s) states.set(env.h, (s = { next: IDS, pipes: new Map(), watch: null }));
  return s;
};

// Run `f()` in a validation and out-of-memory error scope: its answer, or 9 or 8.
async function scoped(d, f) {
  d.pushErrorScope('out-of-memory');
  d.pushErrorScope('validation');
  let r;
  try {
    r = await f();
  } catch (e) {
    r = [9, e?.message || String(e)];
  }
  const v = await d.popErrorScope();
  const m = await d.popErrorScope();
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
    env.h.set(++s.next, ((x.owner = 'app'), (x.id = s.next), x));
    return [200, '', undefined, s.next];
  };
  if (k === 134) return pipeline(d, env, s, add, num, text, body);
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
    for (const f of x.waiters.splice(0)) f();
  });
  try {
    x.ro.observe(canvas, { box: 'device-pixel-content-box' });
  } catch {
    x.ro.observe(canvas);
  }
  const id = ++s.next;
  x.id = id;
  env.h.set(id, x);
  env.names.set(name, id);
  // A surface whose element goes is freed, with what it owns.
  s.watch ??= new MutationObserver(() => {
    for (const sid of [...env.names.values()]) if (!env.h.get(sid).canvas.isConnected) env.free(sid);
  });
  s.watch.observe(env.root, { childList: true, subtree: true });
  return shown(id, x);
}

// Kind 134: a render pipeline with explicit bind group layouts (for dynamic offsets).
async function pipeline(d, env, s, add, contract, source, body) {
  if (contract !== 1) return [9, `shape contract ${contract}: not 1`];
  const layout = text8.decode(body);
  const key = `${layout}\0${source}`;
  if (env.h.has(s.pipes.get(key))) return [200, '', undefined, s.pipes.get(key)];
  const o = { buffer: [], target: [], groups: [] };
  for (const line of layout.split('\n')) {
    const [tag, ...v] = line.split('\t');
    if (tag === 'buffer') o.buffer.push(v);
    else if (tag === 'target') o.target.push(v);
    else if (tag === 'group') o.groups.push([]);
    else if (tag === 'slot') o.groups.at(-1).push(v);
    else o[tag] = v;
  }
  const answer = await scoped(d, async () => {
    const module = d.createShaderModule({ code: source });
    const errors = (await module.getCompilationInfo()).messages.filter((m) => m.type === 'error');
    if (errors.length) return [9, errors.map((m) => `${m.lineNum}:${m.linePos}: ${m.message}`).join('\n')];
    const stages = { Vertex: GPUShaderStage.VERTEX, Fragment: GPUShaderStage.FRAGMENT, Both: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT };
    const layouts = o.groups.map((slots) => d.createBindGroupLayout({ entries: slots.map(([binding, at, kind, size, dynamic]) => ({ binding: +binding, visibility: stages[at], ...(kind === 'Uniform' ? { buffer: { type: 'uniform', minBindingSize: +size, hasDynamicOffset: dynamic === '1' } } : kind === 'Storage' ? { buffer: { type: 'read-only-storage', minBindingSize: +size } } : kind === 'Texture2d' ? { texture: {} } : { sampler: {} }) })) }));
    const [compare, write] = o.depth;
    const obj = await d.createRenderPipelineAsync({
      layout: d.createPipelineLayout({ bindGroupLayouts: layouts }),
      vertex: {
        module,
        entryPoint: o.vertex[0],
        buffers: o.buffer.map(([stride, step, list]) => ({ arrayStride: +stride, stepMode: step === 'PerInstance' ? 'instance' : 'vertex', attributes: (list ? list.split(',') : []).map((a) => a.split(':')).map(([location, format, offset]) => ({ shaderLocation: +location, format: VERTEX[format], offset: +offset })) })),
      },
      fragment: { module, entryPoint: o.fragment[0], targets: o.target.map(([format, mode]) => ({ format: format === 'Screen' ? navigator.gpu.getPreferredCanvasFormat() : format === 'Rgba8' ? 'rgba8unorm' : 'rgba16float', blend: BLEND[mode] })) },
      primitive: { topology: TOPOLOGY[o.topology[0]], cullMode: o.cull[0].toLowerCase() },
      depthStencil: compare === 'NoDepth' ? undefined : { format: 'depth32float', depthCompare: COMPARE[compare], depthWriteEnabled: write === '1' },
    });
    return add({ kind: 'render', obj, layouts, groups: o.groups });
  });
  if (answer[0] === 200) s.pipes.set(key, answer[3]);
  return answer;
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
  const uses = [];
  let dynamic = 0;
  for (const [i, [binding, , kind, , dyn]] of slots.entries()) {
    const [tag, handle, offset, size] = lines[i].split('\t');
    const [want, type] = kind === 'Texture2d' ? ['Tex', 'texture'] : kind === 'Sampler' ? ['Samp', 'sampler'] : ['Buf', 'buffer'];
    const x = env.get(+handle, type);
    if (tag !== want || !x) return [9, `entry ${i}: ${kind} needs a live ${type}`];
    let resource = x.obj;
    if (type === 'texture') resource = env.view(x);
    else if (type === 'buffer') {
      const n = +size || x.len - +offset;
      if (n <= 0 || +offset + n > x.len) return [9, `entry ${i}: ${offset}+${size} of ${x.len} bytes`];
      resource = { buffer: x.obj, offset: +offset, size: n };
    }
    if (dyn === '1') dynamic++;
    entries.push({ binding: +binding, resource });
    uses.push(x);
  }
  return scoped(d, () => add({ kind: 'group', obj: d.createBindGroup({ layout: p.layouts[index], entries }), dynamic, uses }));
}

// The records of a render pass, for the check and the encode of game.js.
export const records = {
  // `c`: the record (`r` is its plan entry) and the helpers of the check of game.js. Gives the
  // error of `c.bad`, or nothing, and sets `c.pass`: null, or { skip } (checked, not run).
  check(c) {
    const { op, i, a, r, v, arg, big2, want, bad, buf, env, reports } = c;
    if (op > 0x010c) return bad(`op 0x${op.toString(16)}: not on this host yet`, 3);
    let pass = c.pass;
    if (op === 0x0101 ? pass : !pass) return bad(pass ? 'BeginPass inside a pass' : 'a render record outside a pass');
    const float = (j) => v.getFloat32(a + 4 * j, true);
    let e;
    if (op === 0x0101) {
      if ((e = want(8))) return e;
      const x = env.h.get(arg(0));
      const screen = x?.kind === 'surface' && x.t;
      if (!screen && !(x?.kind === 'texture' && x.obj.usage & GPUTextureUsage.RENDER_ATTACHMENT)) return bad(`target ${arg(0)}: not a Target surface or texture`);
      const [w, h] = screen ? [x.w, x.h] : [x.obj.width, x.obj.height];
      let depth = null;
      let deep = null;
      pass = { skip: false };
      if (arg(6)) {
        deep = env.get(arg(6), 'texture');
        depth = deep?.obj;
        if (!depth?.format.startsWith('depth')) return bad(`depth texture ${arg(6)}: not a live depth texture`);
        if (depth.width !== w || depth.height !== h) {
          pass.skip = true;
          reports.push(`command ${i}: a ${depth.width}x${depth.height} depth texture for a ${w}x${h} target`);
        }
      }
      // A texture's view is kept; the one of a surface's current texture is new in each frame.
      Object.assign(r, { x, view: screen ? null : env.view(x), keep: arg(1) === 1, clear: [float(2), float(3), float(4), float(5)], depth, deep, depthView: depth ? env.view(deep) : null, depthClear: float(7) });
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
      Object.assign(r, { index: arg(0), g, offsets: Array.from({ length: arg(2) }, (_, j) => arg(3 + j)) });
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
    c.pass = pass;
  },

  // Encode `r` into the command encoder `e`, with the open render pass `draw`: the pass after it.
  // Each handle that it uses gets the submission `sub` (game.js, the direct writes).
  encode(e, draw, r, sub) {
    if (r.op === 0x0101) {
      // The canvas takes the surface's size here, so the old picture stays until a frame draws.
      const x = r.x;
      if (x.t && (x.canvas.width !== x.w || x.canvas.height !== x.h)) [x.canvas.width, x.canvas.height] = [x.w, x.h];
      const loadOp = r.keep ? 'load' : 'clear';
      const stencil = r.depth?.format === 'depth24plus-stencil8';
      x.sub = sub;
      if (r.deep) r.deep.sub = sub;
      draw = e.beginRenderPass({
        colorAttachments: [{ view: x.t ? x.ctx.getCurrentTexture().createView() : r.view, loadOp, storeOp: 'store', clearValue: r.clear }],
        depthStencilAttachment: r.depth ? { view: r.depthView, depthLoadOp: loadOp, depthStoreOp: 'store', depthClearValue: r.depthClear, ...(stencil && { stencilLoadOp: 'clear', stencilStoreOp: 'discard' }) } : undefined,
      });
    } else if (r.op === 0x0102) {
      draw.end();
      return null;
    } else if (r.op === 0x0103) draw.setPipeline(r.p.obj);
    else if (r.op === 0x0104) {
      for (const u of r.g.uses) u.sub = sub;
      draw.setBindGroup(r.index, r.g.obj, r.offsets);
    } else if (r.op === 0x0105) {
      r.t.sub = sub;
      draw.setVertexBuffer(r.slot, r.t.obj, r.off);
    } else if (r.op === 0x0106) {
      r.t.sub = sub;
      draw.setIndexBuffer(r.t.obj, r.bits === 16 ? 'uint16' : 'uint32', r.off);
    }
    else if (r.op === 0x0107) draw.draw(...r.n);
    else if (r.op === 0x0108) draw.drawIndexed(...r.n);
    else if (r.op === 0x0109) draw.setViewport(...r.n);
    else if (r.op === 0x010a) draw.setScissorRect(...r.n);
    else if (r.op === 0x010b) {
      r.t.sub = sub;
      draw.drawIndirect(r.t.obj, r.off);
    } else if (r.op === 0x010c) {
      r.t.sub = sub;
      draw.drawIndexedIndirect(r.t.obj, r.off);
    }
    return draw;
  },
};
