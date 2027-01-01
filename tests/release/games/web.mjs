// A built game in headless Chromium with WebGPU (SwiftShader), as a visitor gets it:
//   node tests/release/games/web.mjs GAME SITE [PICTURE]
// GAME: coins, dots or cove. SITE: the folder of the site. PICTURE: a .ppm file for the last
// picture of the game.
// WEBCODECS=0: a browser with no decoder for Opus, so the page needs its own.
// WAIT_MS: how long to wait for a step of the game.
// The game must become ready, take keys and load each of its files. The last lines are the files
// that the page asked for: `FILE path bytes brotli-bytes`. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { brotliCompressSync, constants } from 'node:zlib';
import { gamePage } from './page.mjs';

const [game, site, picture] = process.argv.slice(2);
const wait_ms = Number(process.env.WAIT_MS ?? 90_000);
const fallback = process.env.WEBCODECS === '0';
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${game}: ${what}`);
  if (!ok) fails++;
};

const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.css': 'text/css', '.svg': 'image/svg+xml' };
const asked = new Map();
const missing = [];
const server = http.createServer((req, res) => {
  const { pathname } = new URL(req.url, 'http://x');
  const file = path.posix.normalize(pathname === '/' ? '/index.html' : pathname);
  try {
    const body = readFileSync(path.join(site, file));
    asked.set(file, body);
    res.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream' });
    if (fallback && /audio\.(\w+\.)?decode\.js$/.test(file)) res.write('delete globalThis.AudioDecoder;\n');
    res.end(body);
  } catch {
    missing.push(file);
    res.writeHead(404).end('no');
  }
});
await new Promise((ready) => server.listen(0, '127.0.0.1', ready));

const { browser, page, errors, text } = await gamePage(wait_ms);
const hold = async (key, until) => {
  await page.keyboard.down(key);
  const done = await until();
  await page.keyboard.up(key);
  return done;
};

const plays = {
  coins: async () => {
    check(await text('coins: 0'), 'the game is ready');
    await page.focus('canvas');
    check(await hold('ArrowUp', () => text('coins: 1')), 'the ball takes a coin');
  },
  dots: async () => {
    check(await page.waitForSelector('#play', { timeout: wait_ms }).then(() => true, () => false), 'the game is ready');
    await page.click('#play');
    check(await page.waitForSelector('#play', { state: 'detached', timeout: wait_ms }).then(() => true, () => false), 'the button starts the game');
  },
  cove: async () => {
    check(await text('ready'), 'the game is ready');
    await page.focus('canvas');
    await hold('KeyW', () => page.waitForTimeout(3000));
    check(await text('ready'), 'the game runs after a key');
  },
};
await page.goto(`http://127.0.0.1:${server.address().port}/`);
await plays[game]();
// The sounds load after the first key or click.
const decoder = () => [...asked.keys()].some((f) => (fallback ? /audio\.(\w+\.)?opus\.wasm$/ : /audio\.(\w+\.)?opus\.js$/).test(f));
for (let tries = 0; tries < 100 && !decoder(); tries++) await page.waitForTimeout(100);
check(decoder(), 'the page loads the decoder of the sounds');
check([...asked.keys()].some((f) => /packs\.(\w+\.)?decode\.wasm$/.test(f)), 'the page loads the decoder of the packs');
const { width, height, hex } = await page.evaluate(() => window.boinkPixels());
const blue_first = await page.evaluate(() => navigator.gpu.getPreferredCanvasFormat() === 'bgra8unorm');
const pixels = Buffer.from(hex, 'hex');
const rgb = Buffer.alloc(width * height * 3);
const colours = new Set();
for (let i = 0; i < width * height; i++) {
  for (let c = 0; c < 3; c++) rgb[i * 3 + c] = pixels[i * 4 + (blue_first ? 2 - c : c)];
  colours.add(rgb.readUIntBE(i * 3, 3));
}
check(colours.size > 20, `the picture has ${colours.size} colours`);
if (picture) writeFileSync(picture, Buffer.concat([Buffer.from(`P6 ${width} ${height} 255\n`), rgb]));
check(missing.filter((f) => f !== '/favicon.ico').length === 0, `no file is missing: ${missing.join(' ') || 'none'}`);
check(errors.length === 0, `no error on the page: ${errors.join(' | ') || 'none'}`);
if (fails) console.log(await page.evaluate(() => document.body.innerText));
await browser.close();
server.close();
for (const [file, body] of asked) {
  const brotli = brotliCompressSync(body, { params: { [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_SIZE_HINT]: body.length } });
  console.log(`FILE ${file} ${body.length} ${Math.min(brotli.length, body.length)}`);
}
process.exit(fails ? 1 : 0);
