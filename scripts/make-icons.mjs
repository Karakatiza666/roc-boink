// Make the raster icons from assets/logo/logo-min.svg in headless Chromium.
// Run: PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright tools/node/bin/node scripts/make-icons.mjs
// The output is deterministic: PNG files have no metadata and use zlib level 9.
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync, mkdirSync, copyFileSync } from 'node:fs';
import { deflateSync } from 'node:zlib';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { browserEnv } from './browser-env.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(join(root, 'tools/playwright/package.json'));
const { chromium } = require('playwright');
const out = join(root, 'assets/icons');
const svg = readFileSync(join(root, 'assets/logo/logo-min.svg'), 'utf8');
const NAVY = '#162346';

// Render the logo in a size x size canvas. frac = width of the logo as a part of the canvas;
// bg = fill colour (null: transparent); circle = fit the logo inside a circle of that
// diameter fraction (the logo then uses frac of a square inscribed in it).
async function render(page, size, frac, bg) {
  const b64 = await page.evaluate(async ([svg, size, frac, bg]) => {
    const img = new Image();
    img.src = 'data:image/svg+xml;base64,' + btoa(svg);
    await img.decode();
    const c = document.createElement('canvas');
    c.width = c.height = size;
    const g = c.getContext('2d', { willReadFrequently: true });
    if (bg) { g.fillStyle = bg; g.fillRect(0, 0, size, size); }
    g.imageSmoothingQuality = 'high';
    const s = Math.round(size * frac);
    const o = Math.round((size - s) / 2);
    g.drawImage(img, o, o, s, s);
    const d = g.getImageData(0, 0, size, size).data;
    let bin = '';
    for (let i = 0; i < d.length; i += 8192) bin += String.fromCharCode(...d.subarray(i, i + 8192));
    return btoa(bin);
  }, [svg, size, frac, bg]);
  return Buffer.from(b64, 'base64');
}

const crcTable = new Uint32Array(256).map((_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(buf) {
  let c = 0xffffffff;
  for (const b of buf) c = crcTable[(c ^ b) & 255] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const t = Buffer.concat([Buffer.from(type), data]);
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(t));
  return Buffer.concat([len, t, crc]);
}
// RGBA bytes to PNG; opaque: write RGB (colour type 2, no alpha channel), else RGBA.
function png(rgba, size, opaque) {
  const ch = opaque ? 3 : 4;
  const row = size * ch;
  const raw = Buffer.alloc((row + 1) * size);
  for (let y = 0; y < size; y++) {
    raw[y * (row + 1)] = 0;
    for (let x = 0; x < size; x++) {
      const s = (y * size + x) * 4, d = y * (row + 1) + 1 + x * ch;
      raw[d] = rgba[s]; raw[d + 1] = rgba[s + 1]; raw[d + 2] = rgba[s + 2];
      if (!opaque) raw[d + 3] = rgba[s + 3];
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0); ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; ihdr[9] = opaque ? 2 : 6;
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0)),
  ]);
}
// ICO container with PNG entries.
function ico(pngs, sizes) {
  const head = Buffer.alloc(6 + 16 * pngs.length);
  head.writeUInt16LE(1, 2); head.writeUInt16LE(pngs.length, 4);
  let off = head.length;
  pngs.forEach((p, i) => {
    const e = 6 + 16 * i;
    head[e] = sizes[i]; head[e + 1] = sizes[i]; head.writeUInt16LE(1, e + 4); head.writeUInt16LE(32, e + 6);
    head.writeUInt32LE(p.length, e + 8); head.writeUInt32LE(off, e + 12);
    off += p.length;
  });
  return Buffer.concat([head, ...pngs]);
}
function put(path, buf) {
  const f = join(out, path);
  mkdirSync(dirname(f), { recursive: true });
  writeFileSync(f, buf);
}

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
await page.setContent('<!doctype html><html><body></body></html>');
// icon(size, frac, bg): PNG bytes; bg null = transparent.
const icon = async (size, frac, bg) => png(await render(page, size, frac, bg), size, !!bg);

// Web. The apple-touch icon is opaque white: iOS fills transparency with black, and the logo is dark navy.
mkdirSync(out, { recursive: true });
copyFileSync(join(root, 'assets/logo/logo-min.svg'), join(out, 'favicon.svg'));
const fav = [16, 32, 48];
put('favicon.ico', ico(await Promise.all(fav.map((s) => icon(s, 1, null))), fav));
put('icon-192.png', await icon(192, 1, null));
put('icon-512.png', await icon(512, 1, null));
put('apple-touch-icon.png', await icon(180, 0.8, '#FFFFFF'));

// Android: legacy launcher icons (px), adaptive foreground (108 dp, logo in the 66 dp safe zone).
const dens = { mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 };
for (const [d, k] of Object.entries(dens)) {
  put(`android/mipmap-${d}/ic_launcher.png`, await icon(48 * k, 0.92, null));
  put(`android/mipmap-${d}/ic_launcher_foreground.png`, await icon(108 * k, 66 / 108, null));
}
// Android 12 splash icon: 288 dp canvas, masked by a circle of 192 dp (2/3). The logo is a
// square, so its side is 192 / sqrt(2) dp at most; 0.9 of that leaves a margin.
put('android/drawable-nodpi/splash_icon.png', await icon(576, (192 / Math.SQRT2 / 288) * 0.9, null));

// iOS: AppIcon 1024, opaque (no alpha); launch-screen image at 1x, 2x, 3x (128 pt logo).
put('ios/AppIcon-1024.png', await icon(1024, 0.8, '#FFFFFF'));
for (const k of [1, 2, 3]) put(`ios/LaunchLogo${k === 1 ? '' : '@' + k + 'x'}.png`, await icon(128 * k, 1, null));

await browser.close();
