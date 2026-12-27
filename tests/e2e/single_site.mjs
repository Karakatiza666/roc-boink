// The one-file site of `Web.single` (RT16c), run by scripts/e2e-web.sh: node single_site.mjs
// <the Path file> <the Hash file>. Both are the routed template (templates/new/web-routes: pages
// `/` and `/about`, a link for each, the not-found page) that `boink build` wrote. In headless
// Chromium:
//   - the Path file, served over HTTP with a history fallback (every path with no "." answers
//     the file): a route URL opened directly shows its page, a link push is a push (no fragment),
//     Back and a reload keep the page;
//   - the Path file opened from `file://`: it mounts, says once that the route is kept after "#",
//     a link click gives `app.html#/about`, Back, Forward and a reload stay on the page;
//   - the Hash file over HTTP and from `file://`: the route is the fragment, no console.info (it
//     is not a Path file opened from disk), an inner `#anchor` link keeps the route;
//   - on every page no console error and no CSP violation (the meta CSP names the module's hash:
//     an inline module that does not match does not run, so a wrong hash fails the first check).
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [pathFile, hashFile] = process.argv.slice(2).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

// The files over HTTP: `/x.html` is the file by name, any other path with no "." the Path file.
const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://x');
  const file = url.pathname === '/hash.html' ? hashFile : /\.[a-z]+$/.test(url.pathname) ? null : pathFile;
  if (!file) return void res.writeHead(404).end('no');
  res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }).end(readFileSync(file));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const origin = `http://127.0.0.1:${server.address().port}`;

const browser = await chromium.launch({ env: browserEnv() });
const until = async (probe) => {
  for (let i = 0; i < 200; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 50));
  }
  return false;
};
// A page with its console: errors (a CSP violation is one) and info lines.
async function open(url) {
  const page = await browser.newPage();
  const log = { errors: [], info: [] };
  page.on('pageerror', (e) => log.errors.push(e.message));
  page.on('console', (m) => (m.type() === 'error' ? log.errors : m.type() === 'info' ? log.info : []).push(m.text()));
  await page.goto(url);
  return { page, log, h1: () => page.evaluate(() => document.querySelector('#app h1')?.textContent ?? null) };
}
const shows = (p, name) => until(async () => (await p.h1()) === name);
const where = (page) => {
  const u = new URL(page.url());
  return u.protocol === 'file:' ? path.basename(u.pathname) + u.hash : u.pathname + u.search + u.hash;
};

// The Path file over HTTP.
{
  const p = await open(`${origin}/about`);
  check(await shows(p, 'About'), 'Path file over HTTP: a route URL opened directly shows its page');
  check(!(await p.page.textContent('#app')).includes('Loading'), 'Path file over HTTP: the text of the shell in #app goes when the app starts');
  await p.page.click('nav a[href="/"]');
  check((await shows(p, 'Home')) && where(p.page) === '/', `Path file over HTTP: a link is a push, no fragment (${where(p.page)})`);
  await p.page.goBack();
  check((await shows(p, 'About')) && where(p.page) === '/about', `Path file over HTTP: Back (${where(p.page)})`);
  await p.page.goto(`${origin}/nope/x`);
  check(await shows(p, 'Not found'), 'Path file over HTTP: an unknown URL shows the not-found page');
  check(p.log.errors.length === 0 && p.log.info.length === 0, `Path file over HTTP: no console error, CSP violation or file notice (${p.log.errors.concat(p.log.info).join('; ')})`);
  await p.page.close();
}

// The Path file from disk: the route is kept in the fragment.
{
  const p = await open(pathToFileURL(pathFile).href);
  check(await shows(p, 'Home'), 'Path file from file://: it mounts');
  check((await p.page.evaluate(() => window.own)) === 'data:', 'Path file from file://: a module of www/ runs from the file');
  check(p.log.info.filter((m) => m.includes('this page is a file')).length === 1, `Path file from file://: one notice that the route is kept after "#" (${p.log.info.join('; ')})`);
  await p.page.click('nav a[href="/about"]');
  check((await shows(p, 'About')) && where(p.page) === `${path.basename(pathFile)}#/about`, `Path file from file://: a link click gives app.html#/about (${where(p.page)})`);
  await p.page.goBack();
  check(await shows(p, 'Home'), 'Path file from file://: Back');
  await p.page.goForward();
  check(await shows(p, 'About'), 'Path file from file://: Forward');
  await p.page.reload();
  check((await shows(p, 'About')) && where(p.page).endsWith('#/about'), 'Path file from file://: a reload stays on the page');
  await p.page.goto(`${pathToFileURL(pathFile).href}#/nope`);
  await p.page.reload();
  check(await shows(p, 'Not found'), 'Path file from file://: an unknown fragment route is the not-found page');
  check(p.log.errors.length === 0, `Path file from file://: no console error or CSP violation (${p.log.errors.join('; ')})`);
  await p.page.close();
}

// The Hash file, over HTTP and from disk.
for (const [name, url] of [['over HTTP', `${origin}/hash.html`], ['from file://', pathToFileURL(hashFile).href]]) {
  const p = await open(`${url}#/about`);
  check(await shows(p, 'About'), `Hash file ${name}: a fragment route opened directly shows its page`);
  await p.page.click('nav a[href="#/"]');
  check((await shows(p, 'Home')) && where(p.page).endsWith('#/'), `Hash file ${name}: a link changes the fragment (${where(p.page)})`);
  await p.page.goBack();
  check(await shows(p, 'About'), `Hash file ${name}: Back`);
  await p.page.reload();
  check(await shows(p, 'About'), `Hash file ${name}: a reload stays on the page`);
  // An inner anchor (`#top`) is the same route and a scroll, never a route of its own.
  await p.page.evaluate(() => {
    const a = document.createElement('a');
    a.id = 'inner';
    a.href = '#top';
    a.textContent = 'top';
    document.querySelector('#app').append(a);
  });
  await p.page.click('#inner');
  check((await shows(p, 'About')) && where(p.page).endsWith('#/about#top'), `Hash file ${name}: an inner #anchor keeps the route (${where(p.page)})`);
  check(p.log.info.length === 0, `Hash file ${name}: no file notice (${p.log.info.join('; ')})`);
  check(p.log.errors.length === 0, `Hash file ${name}: no console error or CSP violation (${p.log.errors.join('; ')})`);
  await p.page.close();
}

// The storage prefix is the file's name (Chromium gives every file: page one storage).
const prefix = (f) => /storagePrefix: '([^']*)'/.exec(readFileSync(f, 'utf8'))?.[1];
check(prefix(pathFile) === `${path.basename(pathFile, '.html')}:` && prefix(hashFile) === `${path.basename(hashFile, '.html')}:`, `the storage prefix is the file's stem (${prefix(pathFile)}, ${prefix(hashFile)})`);

await browser.close();
server.close();
process.exit(fails ? 1 : 0);
