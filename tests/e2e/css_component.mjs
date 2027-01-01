// The component stylesheets (WT-P3) in headless Chromium. Run by tests/boink/css_component/run.sh with
// CSS_COMPONENT_BROWSER=1:
//   node css_component.mjs site <the site directory>
//   node css_component.mjs dev <the app directory> <boink> <roc> <port>
// `site`: the styles apply, the app's stylesheet wins over the package's and `www/` over both. `dev`:
// an edit of Card.css changes the style of the page with no load of it. Exit 1 on a failed check.
import http from 'node:http';
import { appendFileSync, readFileSync } from 'node:fs';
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
      if (await probe()) return console.log(`PASS css_component ${mode}: ${what}`);
    } catch {}
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL css_component ${mode}: ${what}\n${said}`);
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
page.on('pageerror', (e) => errors.push(`page: ${e.message}`));
if (url) await page.goto(url);
const style = (selector, property) => page.locator(selector).evaluate((e, p) => getComputedStyle(e)[p], property, { timeout: 100 });
const red = (n) => `rgb(${n}, 0, 0)`;
await is("the package's stylesheet applies", async () => (await style('.badge', 'backgroundColor')) === red(1));
await is("the app's stylesheet applies", async () => (await style('.card', 'backgroundColor')) === red(2));
await is("at equal specificity the app's wins over the package's", async () => (await style('.badge', 'color')) === red(2));
await is('www/ wins over a component stylesheet', async () => (await style('.kept', 'color')) === red(3));
if (mode === 'dev') {
  await page.evaluate(() => (window.same = true));
  appendFileSync(`${at}/Card.css`, `.card { background-color: ${red(5)} }\n`);
  await is('an edit of Card.css changes the style', async () => (await style('.card', 'backgroundColor')) === red(5));
  await is('with the same page', () => page.evaluate(() => window.same === true));
  await is('and one link to Card.css', async () => (await page.locator('link[href*="/_boink/css/Card.css"]').count()) === 1);
  appendFileSync(`${at}/Card.css`, `.card { background-color: ${red(6)} }\n`);
  await is('a second edit too', async () => (await style('.card', 'backgroundColor')) === red(6) && (await page.locator('link[href*="/_boink/css/Card.css"]').count()) === 1);
  await is('in its place in the order', async () => (await style('.kept', 'color')) === red(3) && (await style('.badge', 'color')) === red(2));
}
if (errors.length) {
  fails++;
  console.log(`FAIL css_component ${mode}: errors on the page:\n${errors.join('\n')}`);
}
await browser.close();
stop();
process.exit(fails ? 1 : 0);
