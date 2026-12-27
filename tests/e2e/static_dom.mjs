// The static parts of an exported site are right (docs/design/static-export-design.md 11):
// node static_dom.mjs <dist> <live dist> [base], run by scripts/static-dom.sh, in headless Chromium.
// <dist> is the site that `boink build` writes, whose wasm has no static content; <live dist> is the
// same app from `boink build --live`, whose wasm has all of it. For each exported page:
//
//   - the live site, hydrated, has the DOM of the exported file, so the file has what the app shows;
//   - the exported site hydrates with no repair, and has the DOM of the file;
//   - with a query and a fragment in the URL, and after a press of each button and a text in each
//     field, both sites have one DOM: nothing that the user did changes a static part;
//   - static parts that a repair of hydration makes new get their content from the file;
//   - a link to it, Back and Forward give the DOM of its file, with no page load.
//
// It works on any exported site, also as a check of an app's own. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dist, live] = process.argv.slice(2, 4).map((d) => path.resolve(d));
const base = process.argv[4] ?? '';
let fails = 0;
let passed = 0;
function check(ok, what) {
  if (ok) passed++;
  else fails++;
  if (!ok || process.env.VERBOSE) console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
}

// The URLs without the base: each `x.html` with an `x/index.html`, and `/`.
const all = readdirSync(dist, { recursive: true }).filter((f) => f.endsWith('.html'));
const pages = ['/', ...all.filter((f) => all.includes(`${f.slice(0, -5)}/index.html`)).map((f) => `/${f.slice(0, -5)}`)].sort();
// An app with no routes has one page, and no other URL.
const lost = pages.length > 1 ? '/docs/no-such-page' : null;

const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.svg': 'image/svg+xml' };
let loads = 0;
const serve = async (dir) => {
  const server = http.createServer((req, res) => {
    const p = decodeURIComponent(new URL(req.url, 'http://x').pathname).slice(base.length);
    if (req.headers['sec-fetch-dest'] === 'document') loads++;
    for (const f of p === '' || p === '/' ? ['index.html'] : [p, `${p}.html`]) {
      let data;
      try {
        data = readFileSync(path.join(dir, f));
      } catch {
        continue;
      }
      // `?repair`: the element `<main>` is not the app's, so hydration makes it and all below it new.
      if (req.url.endsWith('?repair') && f.endsWith('.html')) data = String(data).replace('<main', '<section').replace('</main>', '</section>');
      return void res.writeHead(200, { 'content-type': mime[path.extname(f)] ?? 'text/plain' }).end(data);
    }
    res.writeHead(404, { 'content-type': mime['.html'] }).end(readFileSync(path.join(dir, '404.html')));
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return { server, origin: `http://127.0.0.1:${server.address().port}` };
};
const sites = { exported: await serve(dist), live: await serve(live) };
const browser = await chromium.launch({ env: browserEnv() });

// In the page: `dom(root)`, the nodes as text, a line each. Without comments and the marks of the runtime; texts side
// by side are one, and an empty text is none. `state`: with what the user can change of a control.
const inPage = () => {
  window.gone = [];
  new MutationObserver((ms) => window.app?.hydration || ms.forEach((m) => m.removedNodes.forEach((n) => n.nodeType === 1 && gone.push(n.outerHTML.slice(0, 200))))).observe(document, { childList: true, subtree: true });
  window.dom = (root, state) => {
    const out = [];
    const walk = (n, pad) => {
      let text = '';
      const flush = () => (text && out.push(pad + JSON.stringify(text)), (text = ''));
      for (const c of n.childNodes) {
        if (c.nodeType === 3) text += c.data;
        if (c.nodeType !== 1) continue;
        flush();
        const attrs = [...c.attributes].filter((a) => !['data-boink-static', 'data-boink-pointer'].includes(a.name)).map((a) => `${a.name}=${JSON.stringify(a.value)}`).sort();
        if (state && 'value' in c) attrs.push(`.value=${c.value}`);
        if (state && 'checked' in c) attrs.push(`.checked=${c.checked}`);
        out.push(`${pad}<${[c.namespaceURI.slice(-4) === 'html' ? c.localName : `${c.namespaceURI}:${c.localName}`, ...attrs].join(' ')}>`);
        walk(c, `${pad} `);
      }
      flush();
    };
    walk(root, '');
    return out.join('\n');
  };
  window.fileDom = async (url) => {
    const r = await fetch(url, { cache: 'no-store' });
    const d = new DOMParser().parseFromString(await r.text(), 'text/html');
    return { dom: dom(d.getElementById('app')), title: d.title, parts: d.querySelectorAll('[data-boink-static]').length };
  };
};

// The first line that differs.
function diff(a, b) {
  const [x, y] = [a.split('\n'), b.split('\n')];
  const i = x.findIndex((l, k) => l !== y[k]);
  const at = i < 0 ? x.length : i;
  return `line ${at}: ${(x[at] ?? 'the end').slice(0, 200)} | ${(y[at] ?? 'the end').slice(0, 200)}`;
}
function same(got, want, what) {
  check(got === want, `${what}${got === want ? '' : `: ${diff(got, want)}`}`);
}

async function open(site, url) {
  const page = await (await browser.newContext()).newPage();
  page.errors = [];
  page.on('pageerror', (e) => page.errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !m.text().includes('status of 404') && page.errors.push(m.text()));
  await page.addInitScript(inPage);
  await page.goto(sites[site].origin + base + url);
  await page.waitForFunction(() => !!window.app?.hydration);
  await settle(page);
  return page;
}
// Frames and tasks, so that what an update starts is over.
const settle = (page) => page.evaluate(async () => {
  for (let i = 0; i < 3; i++) await new Promise((r) => requestAnimationFrame(() => setTimeout(r, 0)));
});
const domOf = (page, state = false) => page.evaluate((s) => dom(document.getElementById('app'), s), state);
const end = async (page, what) => {
  check(page.errors.length === 0, `${what}: no error in the console (${page.errors.join('; ').slice(0, 300)})`);
  await page.context().close();
};

// What a user can do on the page, the same in both sites. `n`: each control is used n times.
async function use(page, n) {
  await page.evaluate(async (times) => {
    const root = document.getElementById('app');
    for (let k = 0; k < times; k++) {
      for (const sel of ['button', 'input', 'select', 'textarea']) {
        for (let i = 0; i < root.querySelectorAll(sel).length; i++) {
          const e = root.querySelectorAll(sel)[i];
          if (sel === 'button' || ['checkbox', 'radio'].includes(e.type)) e.click();
          else {
            if (sel === 'select') e.selectedIndex = (e.selectedIndex + 1) % e.options.length;
            else e.value = `typed ${k}`;
            for (const t of ['input', 'change']) e.dispatchEvent(new Event(t, { bubbles: true }));
          }
          await new Promise((r) => setTimeout(r, 0));
        }
      }
    }
  }, n);
  await settle(page);
}

let parts = 0;
const files = {};
for (const url of [...pages, ...(lost ? [lost] : [])]) {
  const both = {};
  for (const site of ['live', 'exported']) {
    const page = await open(site, url);
    const file = await page.evaluate((u) => fileDom(u), base + url);
    const h = await page.evaluate(() => ({ ...app.hydration, gone }));
    // A page behind a guard has no content in its file.
    const shell = !(site === 'live' ? h.hydrated : file.parts > 0 || h.hydrated);
    if (site === 'exported') {
      files[url] = file;
      parts += file.parts;
    }
    if (!shell) check(h.hydrated && !h.error && h.gone.length === 0 && !h.repairs?.length, `${url}, ${site}: adopted with no repair (${JSON.stringify(h).slice(0, 400)})`);
    both[site] = { page, shell, dom: await domOf(page), state: await domOf(page, true) };
  }
  // `404.html` was rendered for another URL than this one, which its live parts can show.
  if (!both.exported.shell && url !== lost) {
    same(both.live.dom, files[url].dom, `${url}: the live app shows what the file has`);
    same(both.exported.dom, files[url].dom, `${url}: the exported page is its file after hydration`);
  }
  same(both.exported.state, both.live.state, `${url}: one DOM at the start`);
  for (const n of [1, 2]) {
    for (const site of ['live', 'exported']) {
      await use(both[site].page, n);
      both[site].state = await domOf(both[site].page, true);
    }
    same(both.exported.state, both.live.state, `${url}: one DOM after a use of each control (${n})`);
  }
  for (const site of ['live', 'exported']) await end(both[site].page, `${url}, ${site}`);

  const query = {};
  for (const site of ['live', 'exported']) {
    const page = await open(site, `${url}?q=1&x=%3Cb%3E#part`);
    await use(page, 1);
    query[site] = await domOf(page, true);
    await end(page, `${url} with a query, ${site}`);
  }
  same(query.exported, query.live, `${url}: one DOM with a query and a fragment`);

  if (files[url].dom.includes('<main') && url !== lost && !both.exported.shell) {
    const page = await open('exported', `${url}?repair`);
    // The page of the live site says what the text of the query is.
    const other = await open('live', `${url}?repair`);
    const want = await domOf(other);
    let got;
    for (let i = 0; i < 100 && (got = await domOf(page)) !== want; i++) await settle(page);
    const n = await page.evaluate(() => gone.length);
    check(n > 0, `${url}: the page was repaired`);
    same(got, want, `${url}: a repaired page has its static parts`);
    await end(other, `${url}, a repair, live`);
    await end(page, `${url}, a repair, exported`);
  }
}

// Links, Back and Forward, in one document that never loads another. A page with no content in its
// file is not visited: its guard sends on.
const open_ = pages.filter((u) => files[u].dom.includes('<'));
if (open_.length > 1) {
  const page = await open('exported', open_[0]);
  loads = 0;
  const go = async (what, f, url) => {
    await f();
    const want = files[url];
    let got;
    for (let i = 0; i < 100; i++) {
      await settle(page);
      got = await domOf(page);
      if (got === want.dom && page.url() === sites.exported.origin + (base + url).replace(/(.)\/$/, '$1')) break;
    }
    same(got, want.dom, `${what} ${url}: the DOM is the file's`);
    check((await page.title()) === want.title, `${what} ${url}: the title (${await page.title()}, not ${want.title})`);
  };
  // A click on an anchor of the page's own is the router's, also when the page has no link to `url`.
  const link = (url) => () => page.evaluate((u) => {
    const a = document.createElement('a');
    a.href = u;
    document.body.append(a);
    const own = [...document.querySelectorAll('#app a')].find((x) => x.getAttribute('href') === u);
    (own ?? document.getElementById('app').appendChild(a)).click();
    a.remove();
  }, (base + url).replace(/(.)\/$/, '$1'));
  const order = [...open_.slice(1), ...open_.filter((_, i) => i % 2 === 0).reverse()];
  const seen = [open_[0]];
  for (const url of order) if (url !== seen.at(-1)) await go('a link to', link(url), url), seen.push(url);
  for (let i = seen.length - 2; i >= 0; i--) await go('Back to', () => page.goBack(), seen[i]);
  for (let i = 1; i < seen.length; i++) await go('Forward to', () => page.goForward(), seen[i]);
  check(loads === 0, `links, Back and Forward load no page (${loads})`);
  await end(page, 'links, Back and Forward');
}

await browser.close();
for (const s of Object.values(sites)) s.server.close();
check(parts > 0, 'the site has static parts');
console.log(`static_dom: ${pages.length} pages and 404.html, ${parts} static elements, ${passed} checks passed, ${fails} failed`);
process.exit(fails ? 1 : 0);
