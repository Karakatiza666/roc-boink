// The site that `boink dev` serves (RT16d), run by scripts/dev-web.sh: node dev_site.mjs <url of
// the base> [--no-browser]. The app is the routed template (templates/new/web-routes) with
// `Web.site("dist").base("/docs")` and a `www/` with a subdirectory (img/logo.svg):
//   1. `/` redirects to the base;
//   2. the base path answers the shell, the boot is boink's (`_boink/boot.js`), unhashed;
//   3. a route URL with no file (`/docs/about`, `/docs/nope`) is answered with the shell (200):
//      the history fallback; a path with a file extension that is no file is 404, and so is a
//      path outside the base;
//   4. a file of a `www/` subdirectory is served;
//   5. in a browser: a route URL opened directly shows its page, a link push stays under the
//      base, and the page of an unknown URL is the app's not-found page.
// Exit 1 on a failed check.
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [origin, base] = [process.argv[2], '/docs'];
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}
const get = (p, init) => fetch(origin + p, { redirect: 'manual', ...init });

let r = await get('/');
check(r.status === 302 && r.headers.get('location') === `${base}/`, `/ redirects to ${base}/ (${r.status} ${r.headers.get('location')})`);
r = await get(`${base}/`);
let shell = await r.text();
check(r.status === 200 && shell.includes('id="app"') && shell.includes(`${base}/_boink/boot.js`), 'the base answers the shell, with boink\'s boot under the base');
check(shell.includes('/__boink/dev.js'), 'the shell has the dev client');
r = await get(`${base}/_boink/boot.js`);
const boot = await r.text();
check(r.status === 200 && boot.includes(`${base}/_boink/runtime.js`) && boot.includes(`${base}/_boink/app.wasm`) && boot.includes(`${base}/_boink/router.js`), 'the boot names the unhashed runtime, wasm and router under the base');
for (const f of ['runtime.js', 'router.js', 'app.wasm']) {
  r = await get(`${base}/_boink/${f}`);
  check(r.status === 200, `${base}/_boink/${f} is served (${r.status})`);
}
for (const p of ['/about', '/nope', '/a/b']) {
  r = await get(base + p);
  const text = await r.text();
  check(r.status === 200 && text === shell, `history fallback: ${base}${p} is the shell (${r.status})`);
}
r = await get(`${base}/missing.png`);
check(r.status === 404, `a missing file with an extension is 404 (${r.status})`);
r = await get('/about');
check(r.status === 404, `a path outside the base is 404 (${r.status})`);
r = await get(`${base}/img/logo.svg`);
check(r.status === 200 && r.headers.get('content-type') === 'image/svg+xml' && (await r.text()).includes('<svg'), 'a file of a www/ subdirectory is served');
r = await get(`${base}/style.css`);
check(r.status === 200 && r.headers.get('content-type') === 'text/css', 'a top-level www/ file is served');
r = await get(`${base}/_boink/nope.js`);
check(r.status === 404, '_boink/ serves only boink\'s files');

// scripts/dev-web-mutants.sh: the fetch checks only (a mutant's browser checks fail slowly).
if (process.argv[3] === '--no-browser') process.exit(fails ? 1 : 0);

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
const h1 = () => page.evaluate(() => document.querySelector('#app h1')?.textContent ?? null);
const until = async (probe) => {
  for (let i = 0; i < 600; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 50));
  }
  return false;
};
await page.goto(`${origin}${base}/about`);
check(await until(async () => (await h1()) === 'About'), 'a route URL opened directly shows its page');
await page.goto(`${origin}${base}/nope/x`);
check(await until(async () => (await h1()) === 'Not found'), 'an unknown URL shows the app\'s not-found page');
await page.goto(`${origin}${base}/`);
check(await until(async () => (await h1()) === 'Home'), 'the base shows the home page');
await page.click('nav a[href$="/about"]');
check(await until(async () => (await h1()) === 'About' && new URL(page.url()).pathname === `${base}/about`), `a link push stays under the base (${page.url()})`);
check(errors.length === 0, `no page error or console error (${errors.join('; ')})`);
await browser.close();
process.exit(fails ? 1 : 0);
