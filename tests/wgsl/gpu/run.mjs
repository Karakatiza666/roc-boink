// Runs each committed .wgsl kernel of tests/wgsl/gpu/cases on WebGPU in headless Chromium
// (SwiftShader when the machine has no GPU), and compares each output buffer with the CPU twin's
// bytes in tests/wgsl/gpu/expected (written by tests/wgsl/gpu/gen.sh with the reify compiler).
// A manifest (cases/NAME.json) gives the kernel's file (`wgsl`, a path from the root), the
// invocations (`dispatch`), and each binding of group 0: `size` bytes, `init` (hex, zeros when
// absent) for an input, or `expect` (a file of the CPU twin's hex, a path from tests/wgsl/gpu)
// for an output. A kernel with several entry points gives `passes` instead of `dispatch`: each
// `{ entry, dispatch, bindings }` runs in order, on the bindings that entry uses. `compare: "set"` with `record` bytes compares the records as a set (an Append
// output, whose order differs by run); the default compares the bytes exactly. Workgroups are as
// the kernel's @workgroup_size; the invocations are ceil(dispatch / size) workgroups.
// Usage: PW=<playwright index.mjs> PLAYWRIGHT_BROWSERS_PATH=<dir> node tests/wgsl/gpu/run.mjs [ROOT]
// ROOT (the repository by default) is where the manifests' paths start; mutants.py runs a copy.
// Exit 1 on a failed output, a compile error or a missing adapter.
import http from 'node:http';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(process.argv[2] ?? path.join(here, '../../..'));
const gpuDir = path.join(root, 'tests/wgsl/gpu');
const { chromium } = await import(process.env.PW);

let problems = 0;
const fail = (what) => { console.log(`FAIL ${what}`); problems++; };

// The manifests, checked here: a bad one fails before any browser starts.
const cases = [];
for (const file of readdirSync(path.join(gpuDir, 'cases')).filter((f) => f.endsWith('.json')).sort()) {
  const name = file.slice(0, -'.json'.length);
  const m = JSON.parse(readFileSync(path.join(gpuDir, 'cases', file), 'utf8'));
  const source = readFileSync(path.join(root, m.wgsl), 'utf8');
  const passes = [];
  for (const p of m.passes ?? [{ entry: 'main', dispatch: m.dispatch, bindings: m.bindings.map((b) => b.binding) }]) {
    const wg = new RegExp(`@workgroup_size\\((\\d+)\\)\\s*fn ${p.entry}\\(`).exec(source);
    if (!wg) { fail(`${name}: no @workgroup_size of ${p.entry} in ${m.wgsl}`); continue; }
    const groups = Math.ceil(p.dispatch / Number(wg[1]));
    if (!(groups >= 1 && groups <= 65535)) { fail(`${name}: ${groups} workgroups (dispatch ${p.dispatch}) is outside 1..65535`); continue; }
    passes.push({ entry: p.entry, groups, bindings: p.bindings });
  }
  if (passes.length === 0) { fail(`${name}: no pass`); continue; }
  const bindings = [];
  for (const b of m.bindings) {
    const at = `${name} binding ${b.binding}`;
    if (!Number.isInteger(b.size) || b.size < 4 || b.size % 4 !== 0) { fail(`${at}: size ${b.size} is not a multiple of 4`); continue; }
    if (b.init !== undefined && b.init.length !== 2 * b.size) { fail(`${at}: init has ${b.init.length / 2} bytes, size is ${b.size}`); continue; }
    let expect = null;
    if (b.expect !== undefined) {
      expect = readFileSync(path.join(gpuDir, b.expect), 'utf8').trim();
      if (expect.length !== 2 * b.size) { fail(`${at}: ${b.expect} has ${expect.length / 2} bytes, size is ${b.size}`); continue; }
    }
    const compare = b.compare ?? 'exact';
    if (compare !== 'exact' && compare !== 'set') { fail(`${at}: compare ${compare} is not exact or set`); continue; }
    if (compare === 'set' && !(Number.isInteger(b.record) && b.record > 0 && b.size % b.record === 0)) { fail(`${at}: set compare needs record bytes that divide the size`); continue; }
    bindings.push({ binding: b.binding, size: b.size, init: b.init ?? null, expect, compare, record: b.record ?? 0 });
  }
  if (bindings.length === 0 || bindings.every((b) => b.expect === null)) { fail(`${name}: no output binding`); continue; }
  cases.push({ name, wgsl: m.wgsl, source, passes, bindings });
}
if (problems > 0) {
  console.log(`wgsl-gpu-test: ${problems} problem(s) in the manifests`);
  process.exit(1);
}

const server = http.createServer((req, res) => res.writeHead(200, { 'content-type': 'text/html' }).end('<!doctype html><title>wgsl-gpu</title>'));
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv(), headless: true });
const page = await browser.newPage();
await page.goto(`http://127.0.0.1:${server.address().port}/`);

// The GPU side: one device, each kernel in its own pipeline, one command encoder per case. The
// output bindings are copied to mappable buffers and returned as hex.
const run = await page.evaluate(async (cases) => {
  const adapter = await navigator.gpu.requestAdapter();
  if (!adapter) return { error: 'no WebGPU adapter' };
  const info = adapter.info ? `${adapter.info.vendor} ${adapter.info.architecture} ${adapter.info.description}`.trim() : '';
  const d = await adapter.requestDevice();
  const errors = [];
  d.onuncapturederror = (e) => errors.push(e.error.message);
  const S = GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST;
  const bytesOf = (hex) => Uint8Array.from(hex.match(/../g) ?? [], (h) => parseInt(h, 16));
  const hexOf = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  const out = [];
  for (const c of cases) {
    const r = { name: c.name, compile: [], outputs: {} };
    out.push(r);
    const module = d.createShaderModule({ code: c.source });
    const ci = await module.getCompilationInfo();
    r.compile = ci.messages.filter((m) => m.type === 'error').map((m) => `${m.lineNum}:${m.linePos} ${m.message}`);
    if (r.compile.length) continue;
    d.pushErrorScope('validation');
    const pipelines = [];
    for (const p of c.passes) pipelines.push(await d.createComputePipelineAsync({ layout: 'auto', compute: { module, entryPoint: p.entry } }));
    const verr = await d.popErrorScope();
    if (verr) { r.compile.push(verr.message); continue; }
    const buffers = new Map();
    for (const b of c.bindings) {
      const buffer = d.createBuffer({ size: b.size, usage: S });
      if (b.init !== null) d.queue.writeBuffer(buffer, 0, bytesOf(b.init));
      buffers.set(b.binding, buffer);
    }
    const enc = d.createCommandEncoder();
    const pass = enc.beginComputePass();
    c.passes.forEach((p, i) => {
      const entries = p.bindings.map((binding) => ({ binding, resource: { buffer: buffers.get(binding) } }));
      pass.setPipeline(pipelines[i]);
      pass.setBindGroup(0, d.createBindGroup({ layout: pipelines[i].getBindGroupLayout(0), entries }));
      pass.dispatchWorkgroups(p.groups);
    });
    pass.end();
    const reads = [];
    for (const b of c.bindings.filter((x) => x.expect !== null)) {
      const tmp = d.createBuffer({ size: b.size, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST });
      enc.copyBufferToBuffer(buffers.get(b.binding), 0, tmp, 0, b.size);
      reads.push([b.binding, tmp]);
    }
    d.queue.submit([enc.finish()]);
    for (const [binding, tmp] of reads) {
      await tmp.mapAsync(GPUMapMode.READ);
      r.outputs[binding] = hexOf(new Uint8Array(tmp.getMappedRange().slice(0)));
      tmp.unmap();
    }
  }
  await d.queue.onSubmittedWorkDone();
  return { info, errors, cases: out };
}, cases);

await browser.close();
server.close();

if (run.error) {
  console.log(`FAIL ${run.error}`);
  process.exit(1);
}
console.log(`adapter: ${run.info || '(no name)'}`);
for (const e of run.errors) fail(`a device error: ${e}`);

// The records of a set compare, sorted, as one hex string.
const asSet = (hex, record) => {
  const step = 2 * record;
  const recs = [];
  for (let i = 0; i < hex.length; i += step) recs.push(hex.slice(i, i + step));
  return recs.sort().join('');
};

let outputs = 0;
for (const c of cases) {
  const r = run.cases.find((x) => x.name === c.name);
  if (!r) { fail(`${c.name}: no result`); continue; }
  if (r.compile.length) { fail(`${c.name}: ${r.compile.join('; ')}`); continue; }
  for (const b of c.bindings.filter((x) => x.expect !== null)) {
    const got = r.outputs[b.binding];
    const want = b.expect;
    const at = `${c.name} binding ${b.binding}`;
    if (b.compare === 'set') {
      if (asSet(got, b.record) === asSet(want, b.record)) {
        console.log(`PASS ${at}: ${b.size / b.record} records equal the CPU twin as a set`);
        outputs++;
      } else fail(`${at}: the records differ from the CPU twin as a set`);
      continue;
    }
    if (got === want) {
      console.log(`PASS ${at}: ${b.size} bytes equal the CPU twin`);
      outputs++;
      continue;
    }
    let k = 0;
    while (k < got.length && got[k] === want[k]) k++;
    const at2 = Math.floor(k / 2);
    fail(`${at}: first difference at byte ${at2}: got ${got.slice(2 * at2, 2 * at2 + 2)}, the CPU twin ${want.slice(2 * at2, 2 * at2 + 2)}`);
  }
}
const total = cases.reduce((n, c) => n + c.bindings.filter((x) => x.expect !== null).length, 0);
console.log(`wgsl-gpu-test: ${outputs} of ${total} outputs of ${cases.length} kernels equal the CPU twins`);
process.exit(problems > 0 ? 1 : 0);
