// The page of the game tests (game_*_web.mjs): a server with no COOP and COEP headers, headless
// Chromium, the canvas stand-in of gpu_present.mjs and the clock of the test.
//
// The clock takes the place of `requestAnimationFrame` and `performance.now`: a frame runs only
// when the test asks for it, 1/60 s after the one before. So a slow picture or a busy machine
// changes no result. `gamepads` puts a stand-in for one gamepad in the page.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';
import { present } from './gpu_present.mjs';

const { chromium } = await import(process.env.PW);
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.wasm': 'application/wasm' };

let fails = 0;
export function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok && process.env.GPU_FAST) process.exit(1);
  if (!ok) fails++;
}
export const done = () => process.exit(fails ? 1 : 0);
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export async function until(probe, ms = 30000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) {
    try {
      if (await probe()) return true;
    } catch {}
  }
  return false;
}

export function clock() {
  let now = 1000;
  let queued = [];
  // For a test that runs the frames at the rate of the screen.
  window.testRaf = window.requestAnimationFrame.bind(window);
  performance.now = () => now;
  window.requestAnimationFrame = (f) => queued.push(f);
  // `n` frames. The page gets a turn of its own loop after each, for the answers of the GPU.
  window.testFrames = async (n) => {
    for (let i = 0; i < n; i++) {
      now += 1000 / 60;
      for (const f of queued.splice(0)) f(now);
      await new Promise((r) => setTimeout(r, 0));
    }
  };
  // Time that passes with no frame, as in a hidden tab.
  window.testPass = (ms) => (now += ms);
}

export function gamepads() {
  let pads = [];
  window.rumbles = [];
  navigator.getGamepads = () => pads;
  window.padConnect = () =>
    (pads = [
      {
        index: 0,
        id: 'DualSense (STANDARD GAMEPAD Vendor: 054c Product: 0ce6)',
        mapping: 'standard',
        connected: true,
        timestamp: 0,
        axes: [0, 0, 0, 0],
        buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0 })),
        vibrationActuator: { playEffect: (_, o) => (window.rumbles.push(o), Promise.resolve()), reset: () => Promise.resolve() },
      },
    ]);
  window.padGone = () => (pads = []);
  window.padButton = (b, down) => (pads[0].buttons[b] = { pressed: down, value: down ? 1 : 0 });
  window.padStick = (x, y) => (pads[0].axes = [x, y, 0, 0]);
}

// Headless Chromium has one tab, which is never hidden. This says so to the page as a browser does:
// the property and then the event. No `blur` comes with it, so the tests see what the page does for
// a hidden tab alone, as when a phone locks its screen.
export function tabs() {
  let hidden = false;
  Object.defineProperty(document, 'hidden', { get: () => hidden });
  Object.defineProperty(document, 'visibilityState', { get: () => (hidden ? 'hidden' : 'visible') });
  window.setHidden = (yes) => {
    hidden = yes;
    document.dispatchEvent(new Event('visibilitychange'));
  };
}

// Serve `files(path)` (a file name or null) and open it.
export async function open(files, { width = 800, height = 600, init = [], args = [], drop = [], context = {} } = {}) {
  const missing = new Set();
  const server = http.createServer((req, res) => {
    const name = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    try {
      const file = files(name);
      const body = Buffer.isBuffer(file) || file?.startsWith?.('//') ? file : readFileSync(file);
      const type = TYPES[path.extname(name.endsWith('/') ? 'index.html' : name)] ?? 'application/octet-stream';
      res.writeHead(200, { 'content-type': type, 'cache-control': 'no-store' }).end(body);
    } catch {
      missing.add(name);
      res.writeHead(404).end('no');
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...args], ignoreDefaultArgs: drop, env: browserEnv() });
  const ctx = await browser.newContext({ viewport: { width, height }, ...context });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !/404/.test(m.text()) && errors.push(m.text()));
  for (const script of [present, ...init]) await page.addInitScript(script);
  const url = `http://127.0.0.1:${server.address().port}/`;
  await page.goto(url);
  return {
    page,
    url,
    errors,
    missing,
    text: (id) => page.evaluate((i) => document.getElementById(i)?.textContent ?? '', id),
    frames: (n) => page.evaluate((n) => window.testFrames(n), n),
    async close() {
      await browser.close();
      server.close();
    },
  };
}
