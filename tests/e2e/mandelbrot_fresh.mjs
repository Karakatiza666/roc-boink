// A picture of examples/mandelbrot drawn again on the page's own GPU, by the kernels of
// packages/mandelbrot alone: every pixel from nothing, all turns in one dispatch, with none of the app's
// passes, kept pixels and levels. `job`: the lines of `twin ... job` (tests/mandelbrot/twin.roc).
import { readFileSync } from 'node:fs';

const root = new URL('../../packages/mandelbrot/', import.meta.url);

// The pixels as `boinkPixels()` (gpu_present.mjs) gives them. With `words`, not the colours but the
// words of the buffer of that name after the last dispatch.
export async function draw(page, job, width, height, words = null) {
  const lines = job.trim().split('\n');
  const names = [...new Set(lines.filter((l) => l.startsWith('run ')).map((l) => l.split(' ')[1]))];
  const kernels = Object.fromEntries(names.map((n) => [n, readFileSync(new URL(`${n}.wgsl`, root), 'utf8')]));
  return page.evaluate(run, { lines, kernels, width, height, words });
}

async function run({ lines, kernels, width, height, words }) {
  const adapter = await navigator.gpu.requestAdapter();
  const { maxBufferSize, maxStorageBufferBindingSize } = adapter.limits;
  const device = await adapter.requestDevice({ requiredLimits: { maxBufferSize, maxStorageBufferBindingSize } });
  device.pushErrorScope('validation');
  const pipes = {};
  for (const [name, code] of Object.entries(kernels)) pipes[name] = await device.createComputePipelineAsync({ layout: 'auto', compute: { module: device.createShaderModule({ code }) } });
  const surface = device.createTexture({ size: [width, height], format: 'rgba8unorm', usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.COPY_SRC });
  const buffers = {};
  const usage = GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST | GPUBufferUsage.COPY_SRC;
  for (const line of lines) {
    const [name, is, ...rest] = line.split(' ');
    if (is === '=') {
      const bytes = Uint8Array.from(rest[0].match(/../g), (h) => parseInt(h, 16));
      buffers[name] = device.createBuffer({ size: bytes.length, usage });
      device.queue.writeBuffer(buffers[name], 0, bytes);
    } else if (is === ':') {
      buffers[name] = device.createBuffer({ size: +rest[0], usage });
    } else {
      const [items, ...binds] = rest;
      const groups = Math.ceil(items / 64);
      const e = device.createCommandEncoder();
      const pass = e.beginComputePass();
      pass.setPipeline(pipes[is]);
      pass.setBindGroup(0, device.createBindGroup({ layout: pipes[is].getBindGroupLayout(0), entries: binds.map((b, binding) => ({ binding, resource: b === '-' ? surface.createView() : { buffer: buffers[b] } })) }));
      const x = Math.min(groups, 64);
      pass.dispatchWorkgroups(x, Math.ceil(groups / x));
      pass.end();
      device.queue.submit([e.finish()]);
      await device.queue.onSubmittedWorkDone();
    }
  }
  const e = device.createCommandEncoder();
  const row = Math.ceil((width * 4) / 256) * 256;
  const out = device.createBuffer({ size: words ? buffers[words].size : row * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  if (words) e.copyBufferToBuffer(buffers[words], 0, out, 0, out.size);
  else e.copyTextureToBuffer({ texture: surface }, { buffer: out, bytesPerRow: row }, [width, height]);
  device.queue.submit([e.finish()]);
  await out.mapAsync(GPUMapMode.READ);
  const error = await device.popErrorScope();
  if (error) throw new Error(error.message);
  const got = out.getMappedRange();
  const px = new Uint8Array(got);
  const hex = [];
  if (!words) for (let y = 0; y < height; y++) for (let x = 0; x < width * 4; x++) hex.push(px[y * row + x].toString(16).padStart(2, '0'));
  const result = words ? [...new Uint32Array(got)] : { width, height, hex: hex.join('') };
  device.destroy();
  return result;
}
