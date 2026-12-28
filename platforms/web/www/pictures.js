// pictures.js: the encoded pictures (PNG, JPEG, WebP) and the mip levels of core Asset. assets.js
// loads it (the page's add-on `pictures`) at the first one. An app without them loads none of it.
// A slice `s` is that of `sliceOf` in assets.js. Errors are thrown as there: [status, text].

// The most bytes of one write.
const PART_BYTES = 1 << 20;
const levelSize = (n, level) => Math.max(1, n >> level);
const blobOf = ({ file, at, len }) => (file.bytes ? new Blob([file.bytes.subarray(at, at + len)]) : file.blob.slice(at, at + len));

// The picture of a slice, with the numbers of the file: straight alpha, no colour conversion.
async function pictureOf(s) {
  try {
    return await createImageBitmap(blobOf(s), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
  } catch (e) {
    throw [9, `picture: ${msg(e)}`];
  }
}

// Kind 144 of a picture. WebGL reads the exact numbers. A 2D canvas would multiply the colours with
// the alpha and round them.
export async function pixels(s) {
  const picture = await pictureOf(s);
  const { width, height } = picture;
  const gl = new OffscreenCanvas(1, 1).getContext('webgl2');
  try {
    if (!gl) throw [3, 'pixels: this browser has no WebGL 2'];
    const most = gl.getParameter(gl.MAX_TEXTURE_SIZE);
    if (Math.max(width, height) > most) throw [9, `picture: ${width}x${height} pixels, the most is ${most}x${most}`];
    const rgba = new Uint8Array(4 * width * height);
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, picture);
    gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, gl.getParameter(gl.TEXTURE_BINDING_2D), 0);
    gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, rgba);
    if (gl.getError()) throw [8];
    return [200, '', rgba, width * 2 ** 32 + height];
  } finally {
    picture.close();
    // A page can have only a few contexts.
    gl?.getExtension('WEBGL_lose_context')?.loseContext();
  }
}

// A picture goes through a texture of its own, because a copy from an image needs the usage Target,
// and the texture of the app has only CopyDst.
export async function writePicture(env, device, s, { obj, rect }, budget, check) {
  if (!rect) throw [9, 'a picture goes into a Rect'];
  if (!/^(rgba|bgra)8unorm/.test(obj.format)) throw [9, `a picture into a ${obj.format} texture`];
  const picture = await pictureOf(s);
  let middle;
  try {
    const { width, height } = picture;
    if (width !== rect.w || height !== rect.h) throw [9, `a picture of ${width}x${height} pixels into ${rect.w}x${rect.h}`];
    const step = Math.min(height, Math.max(1, Math.floor(PART_BYTES / (4 * width))));
    middle = await scoped(env, device, () => device.createTexture({ size: [width, step], format: obj.format.replace('-srgb', ''), usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC }));
    for (let y = 0; y < height; y += step) {
      const size = [width, Math.min(step, height - y)];
      await budget(4 * width * size[1], device);
      check();
      device.queue.copyExternalImageToTexture({ source: picture, origin: [0, y] }, { texture: middle, premultipliedAlpha: false }, size);
      const e = device.createCommandEncoder();
      e.copyTextureToTexture({ texture: middle }, { texture: obj, origin: [rect.x, rect.y + y, rect.layer] }, size);
      device.queue.submit([e.finish()]);
    }
  } finally {
    picture.close();
    middle?.destroy();
  }
}

// Each texel is the mean of the 2 by 2 texels under it, clamped at the edge, as `halve` in gpu.js
// makes it. A view of an sRGB format gives and takes linear light.
const MIP_SHADER = `
@group(0) @binding(0) var above : texture_2d<f32>;
@vertex fn vs(@builtin(vertex_index) i : u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0);
}
@fragment fn fs(@builtin(position) at : vec4f) -> @location(0) vec4f {
  let a = vec2u(at.xy) * 2u;
  let b = min(a + 1u, textureDimensions(above) - 1u);
  return (textureLoad(above, a, 0) + textureLoad(above, vec2u(b.x, a.y), 0) + textureLoad(above, vec2u(a.x, b.y), 0) + textureLoad(above, b, 0)) / 4.0;
}`;

// The pipelines that make mip levels: by device, then by format.
const pipelines = new WeakMap();

// Make the levels from 1 of a layer from level 0. They are drawn into a texture of their own, because
// the texture of the app can lack the usage Target.
export function makeMips(env, device, { obj, rect: { layer } }) {
  const { format, width, height, mipLevelCount } = obj;
  if (!pipelines.has(device)) pipelines.set(device, new Map());
  const kept = pipelines.get(device);
  return scoped(env, device, () => {
    let pipeline = kept.get(format);
    if (!pipeline) {
      const module = device.createShaderModule({ code: MIP_SHADER });
      pipeline = device.createRenderPipeline({ layout: 'auto', vertex: { module }, fragment: { module, targets: [{ format }] } });
      kept.set(format, pipeline);
    }
    const levels = device.createTexture({ size: [levelSize(width, 1), levelSize(height, 1)], mipLevelCount: mipLevelCount - 1, format, usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC });
    const e = device.createCommandEncoder();
    let above = obj.createView({ dimension: '2d', baseArrayLayer: layer, arrayLayerCount: 1, mipLevelCount: 1 });
    for (let level = 1; level < mipLevelCount; level++) {
      const view = levels.createView({ baseMipLevel: level - 1, mipLevelCount: 1 });
      const pass = e.beginRenderPass({ colorAttachments: [{ view, loadOp: 'clear', storeOp: 'store' }] });
      pass.setPipeline(pipeline);
      pass.setBindGroup(0, device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [{ binding: 0, resource: above }] }));
      pass.draw(3);
      pass.end();
      e.copyTextureToTexture({ texture: levels, mipLevel: level - 1 }, { texture: obj, mipLevel: level, origin: [0, 0, layer] }, [levelSize(width, level), levelSize(height, level)]);
      above = view;
    }
    device.queue.submit([e.finish()]);
    levels.destroy();
  });
}

// The result of `f`, which does not wait. Throws the status 8 or 9 of an error of the device in it.
async function scoped(env, device, f) {
  const result = await env.scoped(device, f);
  if (Array.isArray(result)) throw result;
  return result;
}
const msg = (e) => (e && e.message ? e.message : String(e));
