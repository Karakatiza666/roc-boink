// The site that `boink dev` serves (RT16d), run by scripts/dev-web.sh: node dev_site.mjs <url of
// the base> <app directory>. The app is the routed template (templates/new/web-routes) with
// `Web.site("dist").base("/docs")` and a `www/` with a subdirectory (img/logo.svg):
//   1. `/` redirects to the base;
//   2. the base path answers the shell, the boot is boink's (`_boink/boot.js`), unhashed;
//   3. a route URL with no file (`/docs/about`, `/docs/nope`) is answered with the shell (200):
//      the history fallback; a path with a file extension that is no file is 404, and so is a
//      path outside the base;
//   4. a file of a `www/` subdirectory is served;
//   5. in a browser: a route URL opened directly shows its page, a link push stays under the
//      base, and the page of an unknown URL is the app's not-found page;
//   6. the default icons are served; a page shows a file that it imports; a transition
//      that turns round does not jump; a change of a file in a
//      `www/` subdirectory loads the page again.
// Exit 1 on a failed check.
import { writeFileSync } from 'node:fs';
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
for (const [f, type] of [['favicon.svg', 'image/svg+xml'], ['favicon.ico', 'image/x-icon']]) {
  r = await get(`${base}/${f}`);
  check(r.status === 200 && r.headers.get('content-type') === type, `the default ${f} is served (${r.status} ${r.headers.get('content-type')})`);
}
r = await get(`${base}/_boink/nope.js`);
check(r.status === 404, '_boink/ serves only boink\'s files');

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
check((await page.textContent('#app i')) === 'from about.txt', 'the page shows the file that its script imports');
// A closing slide (its easing is not linear) that opens again after 320 of its 800 ms.
const [shut, open] = await page.evaluate(async () => {
  const frame = () => new Promise(requestAnimationFrame);
  const button = document.querySelector('#app button');
  const at = async (ms) => {
    const el = document.querySelector('#slide');
    const [a] = el.getAnimations();
    a.pause();
    a.currentTime = ms;
    await frame();
    return el.getBoundingClientRect().height;
  };
  button.click();
  await frame();
  document.querySelector('#slide').getAnimations()[0].finish();
  await frame();
  button.click();
  await frame();
  const before = await at(320);
  button.click();
  await frame();
  return [before, await at(0)];
});
check(shut > 5 && shut < 195 && Math.abs(shut - open) < 1, `a slide that turns round half way starts where it is (${shut} px, then ${open} px)`);
await page.evaluate(() => (window.before = true));
writeFileSync(`${process.argv[3]}/www/img/logo.svg`, '<svg xmlns="http://www.w3.org/2000/svg"/>\n');
check(await until(async () => (await page.evaluate(() => !window.before)) && (await h1()) === 'About'), 'a change of a file in a www/ subdirectory loads the page again');
check(errors.length === 0, `no page error or console error (${errors.join('; ')})`);
await browser.close();
process.exit(fails ? 1 : 0);
