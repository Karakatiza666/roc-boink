// The site that `boink build` writes for an app with `.export` (docs/design/static-export-design.md
// 4.1, 5.3, 8), as it is, in headless Chromium: node site_export.mjs <the dist of
// tests/boink/site_export/app>. Run by scripts/static-web.sh. Its server is a plain static host:
// `/x` is x.html, and an unknown URL is 404.html with status 404. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const dist = path.resolve(process.argv[2]);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

let log = [];
const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.svg': 'image/svg+xml', '.ico': 'image/x-icon' };
const file = (p) => {
  try {
    return readFileSync(path.join(dist, p));
  } catch {
    return null;
  }
};
const server = http.createServer((req, res) => {
  const p = decodeURIComponent(new URL(req.url, 'http://x').pathname).replace(/^\/site/, '');
  const names = p === '' || p === '/' ? ['index.html'] : [p, `${p}.html`, `${p}/index.html`];
  const name = names.find((n) => file(n));
  if (!path.extname(p)) log.push(`${req.headers['sec-fetch-dest'] === 'document' ? 'load' : 'fetch'} ${p || '/'} ${name ? 200 : 404}`);
  res.writeHead(name ? 200 : 404, { 'content-type': mime[path.extname(name ?? '404.html')] ?? 'text/plain' }).end(file(name ?? '404.html'));
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const origin = `http://127.0.0.1:${server.address().port}`;
const browser = await chromium.launch({ env: browserEnv() });

async function until(probe) {
  for (let i = 0; i < 160; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 25));
  }
  return false;
}

async function test(name, start, f, { js = true, errors = [], init } = {}) {
  log = [];
  const context = await browser.newContext({ javaScriptEnabled: js });
  const page = await context.newPage();
  const seen = [];
  page.on('pageerror', (e) => seen.push(e.message));
  page.on('console', (m) => m.type() === 'error' && seen.push(m.text()));
  if (init) await page.addInitScript(init);
  // The elements that go from the page while the app starts: a hydration that repairs takes some out.
  if (js)
    await page.addInitScript(() => {
      window.gone = [];
      new MutationObserver((all) => window.app?.hydration || all.forEach((m) => m.removedNodes.forEach((n) => n.nodeType === 1 && gone.push(n.outerHTML)))).observe(document, { childList: true, subtree: true });
    });
  const ok = (cond, what) => check(cond, `${name}: ${what}`);
  // What the reader sees.
  const now = async () => ({
    url: page.url().slice(origin.length),
    title: await page.title(),
    h1: await page.locator('h1').allTextContents(),
    about: await page.locator('meta[name=description]').evaluateAll((all) => all.map((m) => m.content)),
    here: await page.locator('.here').allTextContents(),
    canonical: await page.locator('link[rel=canonical]').evaluateAll((all) => all.map((l) => l.getAttribute('href'))),
  });
  const is = async (what, want) => {
    let got;
    const all = await until(async () => ((got = await now()), Object.entries(want).every(([k, v]) => JSON.stringify(got[k]) === JSON.stringify(v))));
    ok(all, `${what}${all ? '' : ` (${JSON.stringify(got)}, not ${JSON.stringify(want)})`}`);
  };
  try {
    await page.goto(origin + start);
    if (js) await until(() => page.evaluate(() => !!window.app?.hydration));
    await f({ page, ok, is });
    if (js) {
      const law = await page.evaluate(() => (window.app?.law ? app.law.fails : 0));
      ok(law === 0, 'the render law holds');
    }
  } catch (e) {
    ok(false, `ran to its end (${e.message.split('\n')[0]})`);
  }
  const left = seen.filter((e) => !errors.some((x) => e.includes(x)));
  ok(left.length === 0, `no console error but those expected (${left.join('; ')})`);
  await context.close();
}

const intro = { url: '/site/docs/intro', title: 'Intro & <start>', h1: ['Intro & <start>'], about: ['About Intro & <start>'], here: ['Intro & <start>'], canonical: ['https://example.com/site/docs/intro'] };
const loads = { url: '/site/docs/loads', title: 'Loads', h1: ['Loads'], about: ['About Loads'], here: ['Loads'], canonical: ['https://example.com/site/docs/loads'] };
const home = { url: '/site', title: 'The site & more', h1: ['Home'], about: ['The site'], here: ['Home'], canonical: ['https://example.com/site/'] };
const missing = 'the server responded with a status of 404';
const adopted = async ({ page, ok }) => {
  const h = await page.evaluate(() => ({ ...app.hydration, gone }));
  ok(h.hydrated && !h.error && h.gone.length === 0, `the page is adopted, with no repair (${JSON.stringify(h)})`);
};

await test('no JavaScript', '/site/docs/intro', async ({ page, is }) => {
  await is('the page', intro);
  await page.click('text=Loads');
  await is('a link', loads);
}, { js: false });

await test('no JavaScript, an unknown URL', '/site/docs/typo', ({ is }) => is('the not-found page', { title: 'Not found', h1: ['Not found'], canonical: [] }), { js: false, errors: [missing] });

await test('first visit', '/site/docs/intro', async (t) => {
  await adopted(t);
  await t.is('the page', intro);
  await t.page.click('#count');
  t.ok((await t.page.textContent('#count')) === '1', 'the page is live');
});

// A custom element that adds a child and an attribute before the app starts keeps them.
await test('a custom element', '/site/login', async (t) => {
  const { page, ok } = t;
  await adopted(t);
  const seen = await page.evaluate(() => {
    const el = document.querySelector('#name');
    const before = [el.value, el.names.join(), el.getAttribute('role'), el.children.length].join('|');
    el.value = 'bob';
    el.dispatchEvent(new Event('input', { bubbles: true }));
    return `${before}|${document.querySelector('#named').textContent}`;
  });
  ok(seen === 'ada|ada,bob|group|1|bob', `its values, its own changes and its bind (${seen})`);
}, {
  init: () => customElements.define('x-name', class extends HTMLElement {
    value = '';
    names = [];
    connectedCallback() {
      this.setAttribute('role', 'group');
      this.append(document.createElement('i'));
    }
  }),
});

await test('links and Back', '/site/docs/intro', async (t) => {
  const { page, is, ok } = t;
  await page.evaluate(() => (window.first = true));
  await page.click('#menu');
  await page.click('text=Loads');
  await is('a link', loads);
  await page.click('#home');
  await is("the page with no description has the site's", home);
  await page.goBack();
  await is('Back', loads);
  await page.goBack();
  await is('Back to the first page', intro);
  ok(await page.evaluate(() => window.first === true && !!document.querySelector('#opened')), 'the document and the state of the layout stay');
  ok(log.filter((l) => l.startsWith('load')).length === 1, `one page load (${log})`);
});

await test('a file of an odd name is not made by a wrong value', '/site/docs/a%20b%2F%C3%BC', (t) => t.is('the not-found page', { title: 'Not found', h1: ['Not found'] }), { errors: [missing] });

await test('an unknown URL', '/site/docs/typo?q=1', async (t) => {
  await t.is('the not-found page stays when the app starts', { url: '/site/docs/typo?q=1', title: 'Not found', h1: ['Not found'], here: [] });
  t.ok((await t.page.textContent('#q')) === 'q=1', "the page has the URL's query");
  await t.page.click('text=Loads');
  await t.is('a link from it', loads);
  await t.page.goBack();
  await t.is('Back to it', { url: '/site/docs/typo?q=1', title: 'Not found', h1: ['Not found'] });
}, { errors: [missing] });

await test('a link to an unknown URL', '/site', async (t) => {
  await adopted(t);
  await t.page.click('#typo');
  await t.is('the not-found page', { url: '/site/docs/typo', title: 'Not found', h1: ['Not found'] });
  await t.page.goBack();
  await t.is('Back', home);
}, { errors: [missing] });

await test('a guarded page', '/site/members', async (t) => {
  // The page's own canonical link, not one of boink's.
  await t.is('the app goes on to the log-in page', { url: '/site/login', title: 'Log in', h1: ['Log in'], canonical: ['https://example.com/site/in'] });
  t.ok(!(await t.page.content()).includes('Wait'), "the shell's text goes");
});

// The app traps and restarts: the fresh instance's `init!` gets the address, not the URL of the load.
// It returns when the fresh instance has mounted: its nodes are new ones.
const trap = async (page) => {
  await page.evaluate(() => {
    document.querySelector('#page').old = true;
    app.devApply(() => { throw Error('test trap'); });
  });
  await until(() => page.evaluate(() => document.querySelector('#page')?.old === undefined));
  // Its router takes over from the old one just after that.
  await new Promise((r) => setTimeout(r, 100));
};

await test('restarts after traps', '/site/docs/intro', async ({ page, is, ok }) => {
  await page.click('text=Loads');
  await is('a link', loads);
  await trap(page);
  await is('the fresh instance shows the page at the address', loads);
  await page.click('#home');
  await is('a link works', home);
  await trap(page);
  await is('a second restart is at the new address', home);
  await page.goBack();
  await is('Back works', loads);
  await page.goForward();
  await is('Forward works', home);
  ok(log.filter((l) => l.startsWith('load')).length === 1, `one page load (${log})`);
}, { errors: ['test trap'] });

// A guard of the first URL would redirect from a fresh instance that started there.
await test('a restart after a guarded first page', '/site/members', async ({ page, is }) => {
  await is('the log-in page', { url: '/site/login' });
  await page.click('#home');
  await is('a link', home);
  await trap(page);
  await is('the page at the address', home);
}, { errors: ['test trap'] });

// `404.html` marks its flags; the mark is of that URL only.
await test('a restart after an unknown first URL', '/site/docs/typo', async ({ page, is }) => {
  await page.click('text=Loads');
  await is('a link', loads);
  await trap(page);
  await is('the page at the address is found', loads);
  await page.goBack();
  await is('Back to the unknown URL', { url: '/site/docs/typo', title: 'Not found', h1: ['Not found'] });
  await trap(page);
  await is('which stays not found after a restart there', { url: '/site/docs/typo', title: 'Not found', h1: ['Not found'] });
}, { errors: [missing, 'test trap'] });

await browser.close();
server.close();
console.log(fails ? `${fails} failed` : 'site_export: all passed');
process.exit(fails ? 1 : 0);
