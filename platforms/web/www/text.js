// text.js: core TextRaster on the web (packages/core/TextRaster.roc has the wire). `boink build`
// puts it in a site only for an app whose wasm holds "boink:core.TextRaster"
// (zig/boink/src/site.zig), and assets.js with it. runtime.js loads it at the first kind 149.
//
// `text(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: a promise of [status, text, body, num]. `ac.signal` aborts with
// the task. The bytes of a font come from `await streams('assets', 144, FILE, SLICE)`, which answers
// [status, text, bytes]. The pixels of a sheet become a file with `await streams('assets', 143, 1,
// '', bytes)`, which answers [status, text, , file].
//
// A 2D canvas draws the glyphs one at a time on the main thread. After `SLICE_MS` of work the add-on
// waits for a new task of the page, so the page can draw frames during a large sheet.

const SLICE_MS = 4;
// Limits of one sheet.
const MAX_SIDE = 8192;
const MAX_PIXELS = 1 << 24;
const FAR = 1e20;
// The letters of scripts from right to left, as `Script.is_right_to_left` of the engine has them.
const RIGHT_TO_LEFT = /[\u0590-\u08ff\ufb1d-\ufdff\ufe70-\ufefe\u{10800}-\u{10fff}\u{1e800}-\u{1efff}]/u;

export function text(files, prefix, root, module, signal, addon, streams) {
  // The fonts of `font!` by their family.
  const fonts = new Map();
  signal.addEventListener('abort', () => fonts.forEach((face) => document.fonts.delete(face)));

  async function addFont(family, slice, abort) {
    const [file, ...rest] = slice.split(' ');
    const [status, message, bytes] = await streams('assets', 144, Number(file), rest.join(' '));
    if (status !== 200) return [status, message];
    let face;
    try {
      // A copy, because the bytes can be a view of the file.
      face = await new FontFace(family, bytes.slice()).load();
    } catch (e) {
      throw [9, `font: ${msg(e)}`];
    }
    if (abort.aborted) throw [2];
    // With two faces of one family, the browser can draw with either of them.
    if (fonts.has(family)) document.fonts.delete(fonts.get(family));
    document.fonts.add(face);
    fonts.set(family, face);
    return [200];
  }

  async function raster(family, spec, pairs, texts, abort) {
    const [weight, px, spread] = spec.split(' ', 3).map(Number);
    const colour = spec.endsWith(' colour');
    if (!(weight >= 1 && weight <= 1000 && px >= 1 && px <= MAX_SIDE && spread <= MAX_SIDE)) throw [9, `font ${weight} ${px}px, spread ${spread}`];
    const font = `${weight} ${px}px ${family}`;
    const canvas = document.createElement('canvas');
    const context = canvas.getContext('2d', { willReadFrequently: true });
    if (!context) throw [3, 'text: this browser has no 2D canvas'];
    // The canvas ignores a font that it cannot read.
    const other = '900 1234px fantasy';
    context.font = other;
    context.font = font;
    if (context.font === other) throw [9, `font "${font}"`];
    // Draw with the web fonts, not with the fallback that shows while they load.
    await document.fonts.load(font, texts.join(''));

    const set = () => Object.assign(context, { font, fontKerning: 'normal', textAlign: 'left', textBaseline: 'alphabetic', fillStyle: '#fff' });
    const pause = pacer(abort);
    set();
    const height = context.measureText('x');
    // The first letter gives the direction of the whole text.
    const directionOf = (t) => (RIGHT_TO_LEFT.test(t.match(/\p{L}/u)?.[0] ?? '') ? 'rtl' : 'ltr');
    const glyphs = [];
    for (const t of texts) {
      const direction = directionOf(t);
      context.direction = direction;
      const m = context.measureText(t);
      const left = Math.floor(-m.actualBoundingBoxLeft);
      const top = Math.ceil(m.actualBoundingBoxAscent);
      const inkWidth = Math.ceil(m.actualBoundingBoxRight) - left;
      const inkHeight = Math.ceil(m.actualBoundingBoxDescent) + top;
      const inked = inkWidth > 0 && inkHeight > 0;
      // `left` and `top`: from the pen to the sides of the box, y up.
      glyphs.push({ t, direction, advance: m.width, x: 0, y: 0, w: inked ? inkWidth + 2 * spread : 0, h: inked ? inkHeight + 2 * spread : 0, left: inked ? left - spread : 0, top: inked ? top + spread : 0 });
      await pause();
    }

    // The kerning of a pair: its width with kerning, less its width without it.
    const kerns = [];
    for (let i = 0; i + 1 < pairs.length; i += 2) {
      const t = pairs[i] + pairs[i + 1];
      context.direction = directionOf(t);
      const kerned = context.measureText(t).width;
      context.fontKerning = 'none';
      kerns.push(kerned - context.measureText(t).width);
      context.fontKerning = 'normal';
      await pause();
    }

    const [width, rows] = pack(glyphs);
    if (width > MAX_SIDE || rows > MAX_SIDE || width * rows > MAX_PIXELS) throw [9, `a sheet of ${width}x${rows} pixels`];
    const bytes = colour ? 4 : 1;
    const pixels = new Uint8Array(bytes * width * rows);
    for (const g of glyphs) {
      if (!g.w) continue;
      if (canvas.width < g.w || canvas.height < g.h) {
        canvas.width = Math.max(canvas.width, g.w);
        canvas.height = Math.max(canvas.height, g.h);
        set();
      }
      context.clearRect(0, 0, g.w, g.h);
      context.direction = g.direction;
      context.fillText(g.t, -g.left, g.top);
      const image = context.getImageData(0, 0, g.w, g.h).data;
      const drawn = colour ? image : field(image, g.w, g.h, Math.max(spread, 1));
      for (let y = 0; y < g.h; y++) pixels.set(drawn.subarray(bytes * g.w * y, bytes * g.w * (y + 1)), bytes * (width * (g.y + y) + g.x));
      await pause();
    }

    const [status, message, , file] = await streams('assets', 143, 1, '', pixels);
    if (status !== 200) return [status, message];
    const close = () => streams('assets', 147, file);
    if (abort.aborted) return close(), [2];
    abort.addEventListener('abort', close);
    return [200, '', sheetBytes(width, rows, height, glyphs, kerns), file];
  }

  return async (k, num, text, body, task, ac) => {
    if (k !== 149) return [3, `no text kind ${k}`];
    const abort = ac?.signal ?? new AbortController().signal;
    // The last field is the mark of the wasm.
    const [family, spec, , pairs] = text.split('\t');
    // `body` is a view of the wasm memory, so it is read before the first wait.
    const run = num ? addFont(family, spec, abort) : raster(family, spec, pairs?.split('\u0001') ?? [], new TextDecoder().decode(body).split('\0'), abort);
    return run.catch((e) => (abort.aborted ? [2] : Array.isArray(e) ? e : e instanceof RangeError ? [8] : [0, msg(e)]));
  };
}

// A function to call between two pieces of work. It waits for a new task after `SLICE_MS`, and
// throws [2] when `abort` has aborted.
function pacer(abort) {
  let start = performance.now();
  return async () => {
    if (performance.now() - start < SLICE_MS) return;
    // Not `setTimeout`, which a hidden page slows to once a second.
    await new Promise((done) => {
      const { port1, port2 } = new MessageChannel();
      port1.onmessage = () => (port1.close(), done());
      port2.postMessage(0);
    });
    if (abort.aborted) throw [2];
    start = performance.now();
  };
}

// Gives each glyph with a box its place `x`, `y` in rows, the highest first, with 1 pixel between
// two boxes. The result is the size of the sheet, at least 1x1.
function pack(glyphs) {
  const boxes = glyphs.filter((g) => g.w).sort((a, b) => b.h - a.h);
  const side = Math.ceil(Math.sqrt(boxes.reduce((area, g) => area + (g.w + 1) * (g.h + 1), 0)));
  const limit = boxes.reduce((widest, g) => Math.max(widest, g.w), side);
  let [x, y, row, width, height] = [0, 0, 0, 1, 1];
  for (const g of boxes) {
    if (x + g.w > limit) [x, y, row] = [0, y + row + 1, 0];
    g.x = x;
    g.y = y;
    x += g.w + 1;
    row = Math.max(row, g.h);
    width = Math.max(width, g.x + g.w);
    height = Math.max(height, g.y + g.h);
  }
  return [width, height];
}

// The distance field of the alpha of an RGBA image: 128 on the outline, more inside, 0 and 255 at
// `spread` pixels from it. A pixel that the outline crosses has it at the place that its alpha gives.
// The distances are those of Felzenszwalb and Huttenlocher.
function field(image, width, height, spread) {
  const size = width * height;
  // The squared distances to the ink and to the space around it.
  const outside = new Float64Array(size);
  const inside = new Float64Array(size);
  for (let i = 0; i < size; i++) {
    const a = image[4 * i + 3] / 255;
    outside[i] = a === 1 ? 0 : a === 0 ? FAR : Math.max(0, 0.5 - a) ** 2;
    inside[i] = a === 0 ? 0 : a === 1 ? FAR : Math.max(0, a - 0.5) ** 2;
  }
  distances(outside, width, height);
  distances(inside, width, height);
  const out = new Uint8ClampedArray(size);
  for (let i = 0; i < size; i++) out[i] = Math.round(128 - (127 * (Math.sqrt(outside[i]) - Math.sqrt(inside[i]))) / spread);
  return out;
}

// Replaces each value of `grid` with the least `grid[q] + (distance to q) ** 2`, first along the
// columns and then along the rows.
function distances(grid, width, height) {
  const n = Math.max(width, height);
  const line = new Float64Array(n);
  // The parabolas of the lower hull, and where each starts.
  const hull = new Int32Array(n);
  const start = new Float64Array(n + 1);
  const pass = (first, stride, count) => {
    for (let i = 0; i < count; i++) line[i] = grid[first + i * stride];
    let k = 0;
    hull[0] = 0;
    start[0] = -FAR;
    start[1] = FAR;
    for (let q = 1; q < count; q++) {
      let s;
      do {
        const p = hull[k];
        s = (line[q] + q * q - line[p] - p * p) / (2 * q - 2 * p);
      } while (s <= start[k] && --k >= 0);
      hull[++k] = q;
      start[k] = s;
      start[k + 1] = FAR;
    }
    for (let q = 0, j = 0; q < count; q++) {
      while (start[j + 1] < q) j++;
      grid[first + q * stride] = (q - hull[j]) ** 2 + line[hull[j]];
    }
  };
  for (let x = 0; x < width; x++) pass(x, width, height);
  for (let y = 0; y < height; y++) pass(y * width, 1, width);
}

// The sheet of the wire: 5 words, 7 for each glyph, and 1 for each pair.
function sheetBytes(width, height, metrics, glyphs, kerns) {
  const view = new DataView(new ArrayBuffer(4 * (5 + 7 * glyphs.length + kerns.length)));
  let at = 0;
  const word = (n) => (view.setUint32(at, n, true), (at += 4));
  const real = (n) => (view.setFloat32(at, n, true), (at += 4));
  word(width);
  word(height);
  real(metrics.fontBoundingBoxAscent);
  real(metrics.fontBoundingBoxDescent);
  word(glyphs.length);
  for (const g of glyphs) {
    [g.x, g.y, g.w, g.h].forEach(word);
    [g.left, g.top, g.advance].forEach(real);
  }
  kerns.forEach(real);
  return new Uint8Array(view.buffer);
}

const msg = (e) => (e && e.message ? e.message : String(e));
