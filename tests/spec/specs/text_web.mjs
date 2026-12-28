// text.js (core TextRaster, kind 149) in Chromium: through the app tests/spec/text.roc, and the
// add-on alone for its pixels. The boxes, the fields and the advances are those that `text.Book` of
// the engine reads; the widths are rows of packages/text/widths.txt there. The fonts are those of
// the Liberation, DejaVu, FreeFont and IPA packages, and a colour emoji font.
//   node text_web.mjs <www dir> <app.wasm> <work dir>
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

const FONT = '/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf';
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : p === '/assets/font.ttf' ? FONT : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    res.writeHead(200, { 'content-type': { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html' }[path.extname(file || '')] ?? 'application/octet-stream' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const browser = await chromium.launch({ env: browserEnv(), args: ['--enable-unsafe-webgpu', '--enable-features=Vulkan'] });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && !/favicon|404/.test(m.text()) && errors.push(m.text()));
await page.goto(`http://127.0.0.1:${server.address().port}/`);
await page.waitForSelector('#log', { state: 'attached' });

// ---- through the app ----
async function lines(button, count) {
  await page.click(`#${button}`);
  await page.waitForFunction((n) => document.getElementById('log').textContent.split(' | ').filter(Boolean).length >= n, count, { timeout: 60000 });
  return (await page.textContent('#log')).split(' | ');
}
async function reload() {
  await page.reload();
  await page.waitForSelector('#log', { state: 'attached' });
}
const apart = (a, b) => !a.w || !b.w || a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y;
const fit = (width, height, glyphs) => glyphs.every((g, i) => g.x + g.w <= width && g.y + g.h <= height && glyphs.slice(i + 1).every((o) => apart(g, o)));

const drawn = await lines('draw', 2);
for (const [line = '', name, count] of [[drawn[0], 'field', 5], [drawn[1], 'colour', 3]]) {
  const [kind, width, height, ascent, descent, texture, boxes = ''] = line.split(' ');
  const glyphs = boxes.split(';').map((b) => b.split(',').map(Number)).map(([x, y, w, h, left, top, advance]) => ({ x, y, w, h, left, top, advance }));
  check(kind === name && +ascent > 0 && +descent > 0 && texture === 'same', `app: the ${name} sheet in a texture is its file (${line.slice(0, 80)})`);
  check(glyphs.length === count && fit(+width, +height, glyphs), `app: ${count} boxes of the ${name} sheet, apart and inside ${width}x${height}`);
  if (name === 'field') check(glyphs[1]?.w === 0 && glyphs[1].h === 0 && glyphs[1].advance > 10, 'app: a space has no box and an advance');
}
await reload();
const font = (await lines('font', 1))[0];
check(/^advances 60(\.0\d*)? 60(\.0\d*)?$/.test(font), `app: font! gives a font of the assets a family (${font})`);
await reload();
const bad = (await lines('bad', 1))[0];
check(bad === 'font invalid, family invalid, px invalid, large invalid', `app: what is refused (${bad})`);

// ---- the add-on alone ----
await page.evaluate(async () => {
  const [{ text }, { assets }] = await Promise.all([import('/text.js'), import('/assets.js')]);
  const signal = new AbortController().signal;
  const loaded = assets(null, '', null, null, signal, () => Promise.reject(new Error('no add-on')), {});
  window.files = new Set();
  const streams = async (name, k, ...rest) => {
    const answer = await loaded(k, ...rest);
    if (k === 143) window.files.add(answer[3]);
    if (k === 147) window.files.delete(rest[0]);
    return answer;
  };
  const handler = text(null, '', null, null, signal, null, streams);
  window.freeKind = async () => (await handler(148, 0, 'Arial\t400 16 0 mask', new TextEncoder().encode('a')))[0];
  // A sheet as `TextRaster.raster!` asks for it, with the pixels of its file.
  window.raster = async (family, weight, px, spread, ink, texts, ac, boxesOnly, pairs) => {
    const body = new TextEncoder().encode(texts.join('\0'));
    const [status, message, sheet, file] = await handler(149, 0, `${family}\t${weight} ${px} ${spread} ${ink}\tboink:core.TextRaster${pairs ? `\t${pairs.join('\u0001')}` : ''}`, body, null, ac);
    if (status !== 200) return { status, message };
    const view = new DataView(sheet.buffer);
    const u = (i) => view.getUint32(4 * i, true);
    const f = (i) => view.getFloat32(4 * i, true);
    const glyphs = Array.from({ length: u(4) }, (_, i) => {
      const at = 5 + 7 * i;
      return { x: u(at), y: u(at + 1), w: u(at + 2), h: u(at + 3), left: f(at + 4), top: f(at + 5), advance: f(at + 6) };
    });
    const kerns = Array.from({ length: sheet.length / 4 - 5 - 7 * u(4) }, (_, i) => f(5 + 7 * u(4) + i));
    if (boxesOnly) return { status, width: u(0), height: u(1), glyphs, kerns };
    const size = (ink === 'colour' ? 4 : 1) * u(0) * u(1);
    const [, , pixels] = await loaded(144, file, `0 ${size} ${size} raw`);
    return { status, width: u(0), height: u(1), ascent: f(2), descent: f(3), glyphs, kerns, pixels: Array.from(pixels), sheetBytes: sheet.length };
  };
});
const raster = (...args) => page.evaluate((a) => window.raster(...a), args);
const freeKind = await page.evaluate(() => window.freeKind());
check(freeKind === 3, `a free kind answers 3 (${freeKind})`);
const at = (s, g, x, y) => s.pixels[(g.y + y) * s.width + g.x + x];
const sides = (s, g) => {
  let most = 0;
  for (let x = 0; x < g.w; x++) most = Math.max(most, at(s, g, x, 0), at(s, g, x, g.h - 1));
  for (let y = 0; y < g.h; y++) most = Math.max(most, at(s, g, 0, y), at(s, g, g.w - 1, y));
  return most;
};
const peak = (s, g) => {
  let most = 0;
  for (let y = 0; y < g.h; y++) for (let x = 0; x < g.w; x++) most = Math.max(most, at(s, g, x, y));
  return most;
};

// Latin, Arabic, Devanagari, Hebrew, CJK and marks: no ink reaches a side of a box. At `spread` - 0.5
// pixels from the ink, the field of spread 4 is 17.
const scripts = ['Ag', 'W', 'f', 'j', '_', '|', 'Ǻ', 'مرحبا بالعالم', 'नमस्ते दुनिया', 'גלד', '漢', 'é̂'];
for (const family of ['Liberation Sans', 'DejaVu Serif', 'FreeSans']) {
  const s = await raster(family, 700, 40, 4, 'field', scripts);
  check(s.status === 200 && fit(s.width, s.height, s.glyphs) && s.pixels.length === s.width * s.height, `${family}: ${scripts.length} boxes, apart and inside ${s.width}x${s.height}`);
  check(s.sheetBytes === 4 * (5 + 7 * scripts.length), `${family}: 5 words and 7 for each text`);
  const low = s.glyphs.map((g) => sides(s, g));
  check(low.every((v) => v <= 24), `${family}: the field at the sides of the boxes is low (${low})`);
  const peaks = s.glyphs.map((g) => peak(s, g));
  check(peaks.every((v) => v > 140), `${family}: each box has ink (${peaks})`);
}

// The field of the stem of an "I" and the place of its outline: 128 on the outline and 127 steps in
// `spread` texels, as `Tiny` of the engine draws them.
const stem = await raster('Liberation Sans', 700, 100, 4, 'field', ['I']);
const ink = await page.evaluate(() => {
  const c = document.createElement('canvas').getContext('2d');
  c.font = '700 100px Liberation Sans';
  const m = c.measureText('I');
  return { left: -m.actualBoundingBoxLeft, right: m.actualBoundingBoxRight, top: m.actualBoundingBoxAscent };
});
{
  const g = stem.glyphs[0];
  const mid = Math.floor(g.h / 2);
  const row = Array.from({ length: g.w }, (_, x) => at(stem, g, x, mid));
  const rising = row.slice(row.findIndex((v) => v > 20), row.findIndex((v) => v > 110));
  const steps = rising.slice(1).map((v, i) => v - rising[i]);
  check(steps.length >= 2 && steps.every((d) => Math.abs(d - 32) <= 3), `the field rises by 127/4 a texel (${rising})`);
  // The place where the field crosses 128, in texels from the side of the box.
  const crossing = (values, from, step) => {
    let i = from;
    while (values[i + step] < 128) i += step;
    return i + step * ((128 - values[i]) / (values[i + step] - values[i])) + 0.5;
  };
  const leftEdge = g.left + crossing(row, 0, 1);
  const rightEdge = g.left + crossing(row, g.w - 1, -1);
  check(Math.abs(leftEdge - ink.left) <= 1 && Math.abs(rightEdge - ink.right) <= 1, `the outline is that of the stem: ${leftEdge.toFixed(2)} to ${rightEdge.toFixed(2)}, ink ${ink.left} to ${ink.right}`);
  const column = Array.from({ length: g.h }, (_, y) => at(stem, g, Math.floor((leftEdge + rightEdge) / 2 - g.left), y));
  const top = g.top - crossing(column, 0, 1);
  const bottom = g.top - crossing(column, g.h - 1, -1);
  check(Math.abs(bottom) <= 0.6 && Math.abs(top - ink.top) <= 1, `the baseline is at the pen: the stem from ${bottom.toFixed(2)} to ${top.toFixed(2)}, ink to ${ink.top}`);
  check(g.left === Math.floor(ink.left) - 4 && g.top === Math.ceil(ink.top) + 4, 'the box has `spread` around the ink');
}

// Rows of packages/text/widths.txt: the advances in 1/100000 em, at 64 px and weight 400.
const widths = [
  ['Liberation Sans', ['G', 'o', 'l', 'd', ' '], [77783, 55615, 22217, 55615, 27783]],
  ['Liberation Sans', ['e\u0301a\u0308', '😀', '⭐'], [111230, 125000, 125000]],
  ['Liberation Sans', ['👍🏽', '👩‍🚀', '🇯🇵'], [125000, 125000, 125000]],
  ['FreeSans', ['नमस्ते', 'नमस्ते दुनिया'], [213400, 445999]],
  ['DejaVu Sans, FreeSans', ['مرحبا', 'مرحبا بالعالم'], [231201, 527490]],
  ['IPAGothic', ['漢', 'な', '。'], [100000, 100000, 100000]],
];
for (const [family, texts, want] of widths) {
  const s = await raster(family, 400, 64, 6, 'field', texts);
  const got = s.glyphs.map((g) => Math.round((g.advance / 64) * 100000));
  check(want.every((w, i) => Math.abs(got[i] - w) <= 2), `${family}: the advances of ${texts.join(' ')} (${got})`);
}

// Kerning. A whole text is shaped with it, and a pair gives its width with it less its width
// without it, both as the canvas measures them.
const measured = (family, texts, kerning) =>
  page.evaluate(([family, texts, kerning]) => {
    const c = document.createElement('canvas').getContext('2d');
    Object.assign(c, { font: `400 64px ${family}`, fontKerning: kerning });
    return texts.map((t) => ((c.direction = /[\u0590-\u08ff]/.test(t) ? 'rtl' : 'ltr'), c.measureText(t).width));
  }, [family, texts, kerning]);
for (const [family, words, pairs] of [
  ['Liberation Sans', ['AVATAR', 'To. Wa, LT', 'fjord'], [['A', 'V'], ['T', 'o'], ['L', 'T'], ['W', 'a'], ['o', 'o'], [' ', 'T']]],
  ['FreeSans', ['नमस्ते', 'रवि', 'प्रिया', 'विक्रम'], []],
  ['DejaVu Sans, FreeSans', ['مرحبا', 'وائل', 'رؤى', 'لَوْن'], []],
]) {
  const s = await raster(family, 400, 64, 6, 'field', words, undefined, true, pairs.flat());
  const want = await measured(family, words, 'normal');
  check(s.glyphs.every((g, i) => Math.abs(g.advance - want[i]) < 0.01), `${family}: whole words have the kerned advances (${s.glyphs.map((g) => g.advance.toFixed(2))} and ${want.map((w) => w.toFixed(2))})`);
  const on = await measured(family, pairs.map((p) => p.join('')), 'normal');
  const off = await measured(family, pairs.map((p) => p.join('')), 'none');
  check(s.kerns.length === pairs.length && s.kerns.every((k, i) => Math.abs(k - (on[i] - off[i])) < 0.01), `${family}: ${pairs.length} pairs (${s.kerns.map((k) => k.toFixed(2))})`);
  if (pairs.length) check(s.kerns[0] < -2 && s.kerns[1] < -2 && s.kerns[4] === 0, `${family}: "AV" and "To" are closer, "oo" is not (${s.kerns.map((k) => k.toFixed(2))})`);
}

// Emoji keep their colours, and a sheet of colours has 4 bytes for each pixel.
const emoji = await raster('Liberation Sans', 400, 48, 6, 'colour', ['⭐', '👍🏽', 'a']);
{
  const colours = emoji.glyphs.map((g) => {
    const count = { coloured: 0, white: 0, clear: 0 };
    for (let y = 0; y < g.h; y++) {
      for (let x = 0; x < g.w; x++) {
        const from = 4 * ((g.y + y) * emoji.width + g.x + x);
        const [r, gr, b, a] = emoji.pixels.slice(from, from + 4);
        if (a === 0) count.clear++;
        else if (a > 250 && Math.max(r, gr, b) - Math.min(r, gr, b) > 60) count.coloured++;
        else if (a > 250 && Math.min(r, gr, b) > 250) count.white++;
      }
    }
    return count;
  });
  check(emoji.pixels.length === 4 * emoji.width * emoji.height && fit(emoji.width, emoji.height, emoji.glyphs), 'a sheet of colours: the boxes are apart');
  check(colours[0].coloured > 100 && colours[1].coloured > 100 && colours.every((c) => c.clear > 0), `emoji have colours (${JSON.stringify(colours)})`);
  check(colours[2].coloured === 0 && colours[2].white > 0, 'a letter in a sheet of colours is white');
}

const empty = await raster('serif', 400, 32, 4, 'field', ['']);
check(empty.status === 200 && empty.width === 1 && empty.height === 1 && empty.glyphs[0].w === 0, 'no ink gives a sheet of 1x1');

// A large sheet is drawn in pieces, so the page draws frames during it.
const large = await page.evaluate(async () => {
  const texts = Array.from({ length: 2000 }, (_, i) => String.fromCodePoint(0x4e00 + i));
  const long = [];
  const watch = new PerformanceObserver((list) => long.push(...list.getEntries().map((e) => e.duration)));
  watch.observe({ type: 'longtask' });
  let frames = 0;
  let gap = 0;
  let last = performance.now();
  let on = true;
  const frame = () => {
    const now = performance.now();
    gap = Math.max(gap, now - last);
    last = now;
    frames++;
    if (on) requestAnimationFrame(frame);
  };
  requestAnimationFrame(frame);
  const start = performance.now();
  const s = await window.raster('sans-serif', 400, 48, 6, 'field', texts, undefined, true);
  const ms = performance.now() - start;
  on = false;
  await new Promise((done) => setTimeout(done, 100));
  watch.disconnect();
  return { status: s.status, width: s.width, height: s.height, ms: Math.round(ms), frames, gap: Math.round(gap), long };
});
check(large.status === 200 && large.frames > 3 && large.long.length === 0, `2,000 glyphs do not block a frame for long (${JSON.stringify(large)})`);

const canceled = await page.evaluate(async () => {
  const before = window.files.size;
  const ac = new AbortController();
  const texts = Array.from({ length: 2000 }, (_, i) => String.fromCodePoint(0x4e00 + i));
  setTimeout(() => ac.abort(), 20);
  const during = (await window.raster('serif', 400, 64, 6, 'field', texts, ac)).status;
  const late = new AbortController();
  await window.raster('serif', 400, 32, 4, 'field', ['a'], late);
  const made = window.files.size - before;
  late.abort();
  await new Promise((done) => setTimeout(done, 50));
  return { during, made, left: window.files.size - before };
});
check(canceled.during === 2 && canceled.made === 1 && canceled.left === 0, `a canceled task keeps no file (${JSON.stringify(canceled)})`);

check(errors.length === 0, `no page errors (${errors.join('; ')})`);
await browser.close();
server.close();
process.exit(fails ? 1 : 0);
