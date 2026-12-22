// chrome-headless-shell cannot present a WebGPU canvas (tests/e2e/gpu_web.mjs), so the GPU
// browser tests put this stand-in on canvases.
// The stand-in `webgpu` context of a canvas (an init script): `configure`, `unconfigure`, and a
// current texture of the canvas's size; `boinkPresented(at)` reads the RGBA of the last one at
// fractions (fx, fy) of its size, `boinkPixels()` all of it as hex with its size. `boinkFrames`
// holds the time of each frame.
export function present() {
  const real = HTMLCanvasElement.prototype.getContext;
  let last = null;
  HTMLCanvasElement.prototype.getContext = function (type, ...a) {
    if (type !== 'webgpu') return real.call(this, type, ...a);
    const canvas = this;
    return (this.boinkContext ??= {
      canvas,
      configure(c) {
        this.c = c;
      },
      unconfigure() {
        this.c = null;
      },
      getCurrentTexture() {
        (window.boinkFrames ??= []).push(performance.now());
        const { device, format, usage } = this.c;
        if (!this.t || this.t.width !== canvas.width || this.t.height !== canvas.height) this.t = device.createTexture({ size: [canvas.width, canvas.height], format, usage: usage | GPUTextureUsage.COPY_SRC });
        last = { t: this.t, device };
        return this.t;
      },
    });
  };
  window.boinkPresented = async (at) => {
    const { t, device } = last;
    const row = Math.ceil((t.width * 4) / 256) * 256;
    const b = device.createBuffer({ size: row * t.height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const e = device.createCommandEncoder();
    e.copyTextureToBuffer({ texture: t }, { buffer: b, bytesPerRow: row }, [t.width, t.height]);
    device.queue.submit([e.finish()]);
    await b.mapAsync(GPUMapMode.READ);
    const px = new Uint8Array(b.getMappedRange());
    const out = at.map(([fx, fy]) => {
      const o = Math.min(t.height - 1, Math.floor(fy * t.height)) * row + Math.min(t.width - 1, Math.floor(fx * t.width)) * 4;
      return [...px.slice(o, o + 4)];
    });
    b.destroy();
    return out;
  };
  window.boinkPixels = async () => {
    const { t, device } = last;
    const row = Math.ceil((t.width * 4) / 256) * 256;
    const b = device.createBuffer({ size: row * t.height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const e = device.createCommandEncoder();
    e.copyTextureToBuffer({ texture: t }, { buffer: b, bytesPerRow: row }, [t.width, t.height]);
    device.queue.submit([e.finish()]);
    await b.mapAsync(GPUMapMode.READ);
    const px = new Uint8Array(b.getMappedRange());
    const hex = [];
    for (let y = 0; y < t.height; y++) for (let x = 0; x < t.width * 4; x++) hex.push(px[y * row + x].toString(16).padStart(2, '0'));
    b.destroy();
    return { width: t.width, height: t.height, hex: hex.join('') };
  };
}
