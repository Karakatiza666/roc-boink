// The JS components of two Boink packages, `charts` and `maps`, each with a `Chart.js` (WT-P2), in headless
// Chromium. Run by tests/boink/js_package/run.sh with JS_PACKAGE_BROWSER=1:
//   node js_package.mjs site <the site directory>
//   node js_package.mjs dev <the app directory> <boink> <roc> <port>
// Each `Chart.js` writes "<package> chart" into its element, and the `charts/Chart.js` of the app writes
// "own chart", so all run when the texts are on the page; in `boink dev` each comes from `_boink/js/`. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import { spawn } from 'node:child_process';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [mode, at, boink, roc, port] = process.argv.slice(2);
let fails = 0;
let said = '';

async function is(what, probe) {
  for (let i = 0; i < 2400; i++) {
    try {
      if (await probe()) return console.log(`PASS js_package ${mode}: ${what}`);
    } catch {}
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL js_package ${mode}: ${what}\n${said}`);
}

let url;
let stop = () => {};
if (mode === 'site') {
  const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.css': 'text/css' };
  const server = http.createServer((req, res) => {
    const p = new URL(req.url, 'http://x').pathname;
    const file = path.join(at, p === '/' ? 'index.html' : p);
    try {
      res.writeHead(200, { 'content-type': mime[path.extname(file)] ?? 'text/plain' }).end(readFileSync(file));
    } catch {
      res.writeHead(404).end();
    }
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  url = `http://127.0.0.1:${server.address().port}/`;
  stop = () => server.close();
} else {
  const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=280', `${at}/app.roc`]);
  process.on('exit', () => dev.kill('SIGINT'));
  for (const s of [dev.stdout, dev.stderr]) s.on('data', (d) => (said += d));
  await is('the server runs', () => /build 1 ok/.test(said));
  url = said.match(/http:\S+/)?.[0];
  stop = () => dev.kill('SIGINT');
}

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
const asked = [];
page.on('pageerror', (e) => errors.push(`page: ${e.message}`));
page.on('request', (r) => asked.push(new URL(r.url()).pathname));
if (url) await page.goto(url);
for (const [k, name] of [['charts', '_pkg-charts-Chart'], ['maps', '_pkg-maps-Chart'], ['own', 'charts-Chart']]) {
  await is(`the Chart.js of ${k} runs`, async () => (await page.locator(`#${k}`).textContent()) === `${k} chart`);
  const want = mode === 'dev' ? new RegExp(`^/_boink/js/${name}\\.js$`) : new RegExp(`^/_boink/${name}\\.[0-9A-Za-z]{8}\\.js$`);
  await is(`the page loads ${want.source}`, async () => asked.some((p) => want.test(p)));
}
if (errors.length) {
  fails++;
  console.log(`FAIL js_package ${mode}: errors on the page:\n${errors.join('\n')}`);
}
await browser.close();
stop();
process.exit(fails ? 1 : 0);
