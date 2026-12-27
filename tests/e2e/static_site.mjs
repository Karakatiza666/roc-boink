// The exported pages in the browser (docs/design/static-export-design.md 5.3, 5.4, 7.5; the add-on
// pages.js, and hydration in runtime.js), run by scripts/static-web.sh: node static_site.mjs
// <the dist of tests/static_site> <the dist of tests/static_flags>. The app writes `data-boink-static` on empty elements by hand. This
// script does what the export will: it renders each page with the check wasm (`render_page`), puts the
// content into the static elements, and gives the boot the options `pages` and `title`. Its server can
// hold, change or refuse a page, and counts the requests. In headless Chromium: hydration, links, Back
// and Forward, guards, queries, fragments, transitions, a restart, and each case that has to end in a
// page load of the browser, once. Each page has to keep the render law and give no console error that
// the check does not name. Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const dist = path.resolve(process.argv[2]);
const flagsDist = path.resolve(process.argv[3]);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

// ---- the files ----

const shell = readFileSync(path.join(dist, 'index.html'), 'utf8');
const wasmName = readdirSync(path.join(dist, '_boink')).find((f) => /^app\..*\.wasm$/.test(f));
const module = await WebAssembly.compile(readFileSync(path.join(dist, '_boink', wasmName)));
// The boot as `boink build` wrote it: a routed app that is not exported.
const built = readFileSync(path.join(dist, '_boink', 'boot.js'), 'utf8');
const boot = built.replace(
  'hydrate: !!f,',
  "hydrate: !!document.getElementById('app').firstElementChild,\n  pages: /^\\/site(\\/form|\\/fade|\\/manual|\\/(docs|guide)\\/[^/]+)?$/,\n  title: 'Site',",
).replace('addons: { ', "addons: { pages: () => import('/site/_boink/pages.js'), ");
if (!boot.includes('pages:')) throw new Error('boot.js has no `hydrate: !!f,` to change');

// The site of the app with no routes, at /flags/: its boot gives a text of its own for `flags`.
const OWN_FLAGS = '/not a URL\n7\nits own';
function flagsFile(name) {
  const data = readFileSync(path.join(flagsDist, name));
  if (name !== '_boink/boot.js') return data;
  const own = data.toString().replace("flags: '',", () => `flags: ${JSON.stringify(OWN_FLAGS)},`);
  if (own === data.toString()) throw new Error("boot.js of static_flags has no `flags: '',` to change");
  return own;
}

// The page render of `url` (the first model), as scripts/prerender.mjs.
async function render(url) {
  const env = Object.fromEntries(WebAssembly.Module.imports(module).filter((i) => i.kind === 'function').map((i) => [i.name, () => 0]));
  const x = (await WebAssembly.instantiate(module, { env })).exports;
  const b = new TextEncoder().encode(`${url}\n0\n`);
  const p = x.js_alloc(b.length);
  new Uint8Array(x.memory.buffer).set(b, p);
  x.start(p, b.length);
  const r = x.render_page();
  return new TextDecoder().decode(new Uint8Array(x.memory.buffer, r + 4, new Uint32Array(x.memory.buffer, r, 1)[0]));
}

const tall = (name) => Array.from({ length: 60 }, (_, i) => `<p>${name} ${i}</p>`).join('');
// A static part in a static part, as a component in another one gives it.
const nested = (t) => `<div data-boink-static class="nested"><p data-boink-static>${t}</p></div>`;
const side = `${nested('side')}<details><summary>Menu</summary><p>Inside</p></details>${tall('side')}`;
const text = (slug) =>
  `<h1>Doc ${slug}</h1>${nested(slug)}<pre>\n\nfirst\n  second</pre><a id="in-b" href="/site/docs/b">b</a>${/^n\d+$/.test(slug) ? `<a id="next" href="/site/docs/n${+slug.slice(1) + 1}">next</a>` : ''}${tall(slug)}<h2 id="part">Part of ${slug}</h2>${tall(slug)}`;
const more = '<x-note><pre>code &amp; more</pre></x-note>';
// The outermost static parts of each page, in order: the layout's, then the page's.
const partsOf = (p) => [side, `Page ${p}${nested(`crumb ${p}`)}`, ...ownParts(p)];
function ownParts(p) {
  const slug = /^\/docs\/(.+)$/.exec(p)?.[1];
  if (p === '/') return ['<h1>Home</h1><p>Welcome</p>'];
  if (p === '/form') return ['<p>Help for the form</p>'];
  if (p === '/fade') return ['<p>Slow text</p>'];
  const guide = /^\/(manual|guide\/(.+))$/.exec(p);
  if (guide) {
    // The active link differs in each page.
    const links = Array.from({ length: 40 }, (_, i) => ['one', 'two', 'manual'][i] ?? `link ${i}`).map((t) => `<li><a href="#"${t === (guide[2] ?? 'manual') ? ' class="here"' : ''}>${t}</a></li>`).join('');
    const code = (t) => `<pre class="code" style="width: 200px; overflow: auto">${`${t} `.repeat(200)}</pre>`;
    return [links, links, `<nav class="inner" style="height: 80px; overflow: auto">${links}</nav>${code(p)}${code('same')}${code('same')}`, tall(p)];
  }
  if (slug === 'mixed') return [text(slug), more];
  return [text(slug)];
}
const titleOf = (p) => (p === '/' ? 'Home' : `Title ${p.slice(p.lastIndexOf('/') + 1)}`);

// The complete file of page `p`.
async function fileOf(p, { parts = partsOf(p), extra = '' } = {}) {
  let k = 0;
  const body = (await render(p === '/' ? '/site' : `/site${p}`)).replace(/(<(\w+)\b[^>]* data-boink-static\b[^>]*>)(<\/\2>)/g, (_, open, tag, close) => open + parts[k++] + close);
  if (k !== parts.length && !extra) throw new Error(`${p}: ${k} static elements, ${parts.length} contents`);
  return shell
    .replace(/<title>[^<]*<\/title>/, () => `<title>${titleOf(p)}</title>\n<meta name="description" content="About ${p}" data-boink-head>\n<script src="/site/early.js"></script>`)
    .replace('<div id="app"></div>', () => `<div id="app">${body}${extra}</div>`);
}

// A script of the site: a custom element, and a change of static content before the app starts.
const early = `
window.noted = [];
customElements.define('x-note', class extends HTMLElement { connectedCallback() { noted.push(this.querySelector('pre')?.textContent); } });
addEventListener('DOMContentLoaded', () => { const i = document.createElement('i'); i.id = 'added'; document.querySelector('#text, #home')?.append(i); });
`;

// ---- the server ----

// Changes of a page by its path: `status`, `body`, `location`, `hold` (a promise the answer waits
// for), `store` (false: the browser keeps no copy).
let rules = {};
let log = [];
const pagesJs = readFileSync(new URL('../../platforms/web/www/pages.js', import.meta.url));
const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.svg': 'image/svg+xml', '.ico': 'image/x-icon' };
const server = http.createServer(async (req, res) => {
  const u = new URL(req.url, 'http://x').pathname;
  if (u.startsWith('/flags/')) {
    const name = u.slice('/flags/'.length) || 'index.html';
    try {
      res.writeHead(200, { 'content-type': mime[path.extname(name)] ?? 'text/plain' }).end(flagsFile(name));
    } catch {
      res.writeHead(404).end();
    }
    return;
  }
  if (u === '/site/early.js') return void res.writeHead(200, { 'content-type': mime['.js'] }).end(early);
  if (u === '/site/_boink/pages.js') return void res.writeHead(200, { 'content-type': mime['.js'] }).end(pagesJs);
  if (u === '/site/_boink/boot.js') return void res.writeHead(200, { 'content-type': mime['.js'] }).end(rules.built ? built : boot);
  if (/\.\w+$/.test(u)) {
    try {
      const data = readFileSync(path.join(dist, u.slice('/site/'.length).replace(/app\.other\.wasm$/, wasmName)));
      res.writeHead(200, { 'content-type': mime[path.extname(u)] ?? 'text/plain', 'cache-control': 'max-age=600' }).end(data);
    } catch {
      res.writeHead(404).end();
    }
    return;
  }
  const p = u.slice('/site'.length).replace(/\/$/, '') || '/';
  const kind = req.headers['sec-fetch-dest'] === 'document' ? 'load' : 'fetch';
  log.push(`${kind} ${p}`);
  const r = { ...rules[p], ...rules[`${kind} ${p}`] };
  await r.hold;
  if (r.drop) return void req.socket.destroy();
  if (r.location) return void res.writeHead(302, { location: r.location }).end();
  const status = r.status ?? 200;
  const body = r.body ?? (status === 404 ? '<!DOCTYPE html><title>404</title><h1 id="host">No such page</h1>' : p === '/live' || rules.built ? shell.replace('<div id="app">', () => `${rules.flags ?? ''}<div id="app">`) : await fileOf(p));
  res.writeHead(status, { 'content-type': mime['.html'], 'cache-control': r.store === false ? 'no-store' : 'max-age=600' }).end(body);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const origin = `http://127.0.0.1:${server.address().port}`;
// A rule whose answer waits: `hold(path)` gives the function that lets it go.
function hold(p, rest = {}) {
  let go;
  rules[p] = { ...rest, hold: new Promise((r) => (go = r)) };
  return go;
}

// ---- the browser ----

const browser = await chromium.launch({ env: browserEnv() });
const pause = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(probe) {
  for (let i = 0; i < 160; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await pause(25);
  }
  return false;
}

// One case in a browser context of its own (its own cache). `s`: the page and what the checks read.
async function test(name, start, f, { errors = [], init } = {}) {
  rules = {};
  log = [];
  const context = await browser.newContext({ viewport: { width: 800, height: 600 } });
  const page = await context.newPage();
  const seen = { errors: [], lines: [], dialogs: 0, loads: 0 };
  page.on('pageerror', (e) => seen.errors.push(`${e.message}`));
  page.on('console', (m) => (m.type() === 'error' ? seen.errors : seen.lines).push(m.text()));
  page.on('domcontentloaded', () => seen.loads++);
  page.on('dialog', (d) => (seen.dialogs++, d.accept()));
  const s = {
    page,
    seen,
    click: (id) => page.click(`#${id}`),
    url: () => page.url().slice(origin.length + '/site'.length) || '/',
    // What a reader sees: the URL, the title, the document, the router's own view of the place.
    now: () =>
      page.evaluate(() => ({
        url: (location.pathname + location.search + location.hash).slice(5) || '/',
        title: document.title,
        about: [...document.querySelectorAll('meta[name=description]')].map((m) => m.content).join('|'),
        text: document.querySelector('main [data-boink-static]')?.firstElementChild?.textContent ?? '',
        where: document.querySelector('#where')?.textContent.replace('/site', ''),
        held: document.querySelector('#held')?.textContent,
        busy: document.querySelector('#app')?.getAttribute('aria-busy'),
        empty: document.querySelectorAll('[data-boink-static]:empty').length,
        same: window.first === true,
        y: scrollY,
      })),
    // Until document `slug` is shown whole.
    doc: (slug) => until(async () => { const n = await s.now(); return n.text === `Doc ${slug}` && n.url.startsWith(`/docs/${slug}`) && !n.busy && !n.empty; }),
    ready: () => until(() => page.evaluate(() => !!window.app?.hydration)),
    asks: (p) => log.filter((l) => l.endsWith(` ${p}`)).length,
  };
  const ok = (cond, what) => check(cond, `${name}: ${what}`);
  try {
    if (init) init();
    await page.goto(`${origin}/site${start === '/' ? '' : start}`);
    await s.ready();
    await page.evaluate(() => (window.first = true));
    await f(s, ok);
    const law = await page.evaluate(() => (window.app?.law ? { fails: app.law.fails, promises: app.promises, restarts: app.restarts } : null));
    ok(!law || (law.fails === 0 && law.promises.length === 0), `the render law holds (${JSON.stringify(law)})`);
  } catch (e) {
    ok(false, `ran to its end (${e.message.split('\n')[0]})`);
  }
  const left = seen.errors.filter((e) => !errors.some((x) => e.includes(x)));
  ok(left.length === 0, `no console error but those expected (${left.join('; ')})`);
  await context.close();
}

await test('hydration', '/docs/mixed?q=1#part', async (s, ok) => {
  const h = await s.page.evaluate(() => ({ ...app.hydration, added: document.querySelectorAll('#text > #added').length, pre: document.querySelector('#text pre').textContent, noted }));
  ok(h.hydrated && !h.error, `the page is adopted (${JSON.stringify(h)})`);
  ok(h.added === 1, 'a change that a script made in a static part stays');
  await s.click('count');
  ok((await s.page.textContent('#count')) === '1' && (await s.page.inputValue('#pick')) === 'two', 'the live parts between the static ones work');
  ok(log.length === 1, `no other request for a page (${log})`);
});

await test('a link', '/docs/a', async (s, ok) => {
  await s.click('inc');
  await s.page.click('#side summary');
  await s.page.evaluate(() => { const e = document.querySelector('#side'); e.scrollTop = 40; e.mine = 1; scrollTo(0, 500); });
  const go = hold('/docs/b');
  await s.page.evaluate(() => document.querySelector('#to-b').click());
  await until(() => s.asks('/docs/b') === 1);
  let n = await s.now();
  ok(n.busy === 'true' && n.url === '/docs/a' && n.text === 'Doc a' && n.title === 'Title a' && n.y === 500, `the old page stays while the file is on its way (${JSON.stringify(n)})`);
  go();
  ok(await s.doc('b'), 'the new page is shown');
  n = await s.now();
  ok(n.same && n.title === 'Title b' && n.about === 'About /docs/b' && n.where === '/docs/b at 1' && n.y === 0 && n.busy === null, `URL, title, head, index and scroll (${JSON.stringify(n)})`);
  const e = await s.page.evaluate(() => ({ count: inc.textContent, mine: side.mine, open: side.querySelector('details').open, top: side.scrollTop, focus: document.activeElement.id, said: document.querySelector('body > [aria-live]').textContent, pre: document.querySelector('#text pre').textContent }));
  ok(e.count === '1' && e.mine === 1 && e.open && e.top === 40, `the header and the equal sidebar live on (${JSON.stringify(e)})`);
  ok(e.focus === 'app' && e.said === 'Title b', 'the focus is on the root and the title is announced');
  ok(e.pre === '\nfirst\n  second', 'the content is the file\'s, white space too');
  await s.click('to-mixed');
  await s.doc('mixed');
  ok((await s.page.evaluate(() => JSON.stringify(noted))) === '["code & more"]', 'a custom element starts once, with its children');
  await s.click('count');
  ok((await s.page.textContent('#count')) === '1' && (await s.page.inputValue('#pick')) === 'two', 'the live parts of the new page work');
});

await test('Back and Forward', '/docs/a', async (s, ok) => {
  await s.page.evaluate(() => scrollTo(0, 700));
  await s.page.evaluate(() => document.querySelector('#to-b').click());
  await s.doc('b');
  await s.page.evaluate(() => scrollTo(0, 300));
  await s.page.evaluate(() => document.querySelector('#to-home').click());
  await until(async () => (await s.now()).text === 'Home');
  const before = log.length;
  await s.page.goBack();
  ok((await s.doc('b')) && (await until(async () => (await s.now()).y === 300)), 'Back, with the scroll');
  await s.page.goBack();
  ok((await s.doc('a')) && (await until(async () => (await s.now()).y === 700)), 'Back to the page the browser loaded, with the scroll');
  await s.page.goForward();
  await s.doc('b');
  const n = await s.now();
  ok(n.same && n.y === 300 && n.where === '/docs/b at 1' && n.title === 'Title b', `Forward (${JSON.stringify(n)})`);
  ok(log.length === before, `no request (${log.slice(before)})`);
});

// The scroll offsets of the guide's boxes. `set` gives them first.
const boxes = (s, set) =>
  s.page.evaluate((set) => {
    const code = [...document.querySelectorAll('.code')];
    const all = { own: document.querySelector('#own'), wrap: document.querySelector('#wrap'), inner: document.querySelector('.inner'), story: document.querySelector('#story') };
    if (set) for (const [k, v] of Object.entries(set)) k === 'code' ? code.forEach((e, i) => (e.scrollLeft = v[i])) : (all[k].scrollTop = v);
    return JSON.stringify({ ...Object.fromEntries(Object.entries(all).map(([k, e]) => [k, e.scrollTop])), code: code.map((e) => e.scrollLeft) });
  }, set);
const at = (s, p) => until(async () => { const n = await s.now(); return n.url === p && !n.busy && !n.empty; });
await test('scroll boxes', '/guide/one', async (s, ok) => {
  await boxes(s, { own: 120, wrap: 60, inner: 90, story: 300, code: [70, 0, 50] });
  await s.click('to-two');
  await at(s, '/guide/two');
  let b = await boxes(s);
  ok(b === '{"own":120,"wrap":60,"inner":90,"story":0,"code":[0,0,50]}', `a sidebar keeps its place when only its active link differs, another article and code block start at zero (${b})`);
  ok((await s.page.evaluate(() => document.querySelector('#own .here').textContent)) === 'two', 'with the link of the new page');
  await boxes(s, { own: 200, wrap: 150, inner: 130, story: 80, code: [40, 0, 0] });
  await s.click('to-manual');
  await at(s, '/manual');
  b = await boxes(s);
  ok(b === '{"own":200,"wrap":150,"inner":130,"story":0,"code":[0,0,0]}', `also when the app makes the boxes new (${b})`);
  await boxes(s, { own: 30, wrap: 20, inner: 10 });
  await s.page.goBack();
  await at(s, '/guide/two');
  b = await boxes(s);
  ok(b === '{"own":30,"wrap":150,"inner":10,"story":0,"code":[0,0,0]}', `Back: the offsets saved for the entry win (${b})`);
});
await test('scroll boxes, page to page with a view transition', '/guide/one', async (s, ok) => {
  await s.click('transitions');
  await boxes(s, { own: 120, inner: 90, story: 300, code: [70, 0, 0] });
  await s.click('to-manual');
  await at(s, '/manual');
  // In a transition the URL changes first, and the page a moment later.
  await until(() => s.page.evaluate(() => !!document.querySelector('#manual')));
  const b = await boxes(s);
  ok(b === '{"own":120,"wrap":0,"inner":90,"story":0,"code":[0,0,0]}', `the same (${b})`);
});

await test('query and fragment', '/docs/a', async (s, ok) => {
  await s.click('query');
  await until(async () => (await s.now()).url === '/docs/a?n=0');
  ok((await s.now()).url === '/docs/a?n=0', 'the query is written');
  await s.page.evaluate(() => { const a = document.createElement('a'); a.id = 'jump'; a.href = '#part'; a.textContent = 'jump'; document.querySelector('#text').prepend(a); });
  await s.click('jump');
  await until(async () => (await s.now()).url === '/docs/a?n=0#part');
  ok(log.length === 1, `a change of the query or the fragment asks for nothing (${log})`);
  await s.page.evaluate(() => document.querySelector('#to-part').click());
  await s.doc('b');
  const top = await s.page.evaluate(() => part.getBoundingClientRect().top);
  ok(Math.abs(top) < 2 && s.url() === '/docs/b#part', `a link to a part of another page scrolls to it (${top})`);
});

// The outermost static parts of the page against those of its file, and the inner marks.
const whole = async (s, p) => {
  const [have, inner] = await s.page.evaluate(() => {
    const all = [...document.querySelectorAll('#app [data-boink-static]')], outer = all.filter((e) => !e.parentElement.closest('[data-boink-static]'));
    return [outer.map((e) => e.innerHTML), all.length - outer.length];
  });
  // As the browser prints them.
  const want = await s.page.evaluate((parts) => parts.map((h) => { const t = document.createElement('template'); t.innerHTML = h; return t.innerHTML; }), partsOf(p));
  return inner >= 6 && JSON.stringify(have) === JSON.stringify(want);
};
await test('static parts in static parts', '/docs/one', async (s, ok) => {
  await s.click('inc');
  await s.click('to-mixed');
  await s.doc('mixed');
  ok(await whole(s, '/docs/mixed'), 'a link fills the outermost parts, each with its own content');
  ok((await s.page.getAttribute('#side', 'data-count')) === '1', 'the attributes of a static part stay the app\'s');
  await s.click('to-b');
  await s.doc('b');
  ok((await whole(s, '/docs/b')) && (await s.page.textContent('#crumb')).startsWith('Page /docs/b'), 'a second link too, in the layout that stays');
  await s.page.goBack();
  await s.doc('mixed');
  ok(await whole(s, '/docs/mixed'), 'and Back');
  await s.page.goBack();
  await s.doc('one');
  ok((await whole(s, '/docs/one')) && (await s.now()).same && s.seen.loads === 1, 'and Back to the first page, with no page load');
});

await test('two quick clicks', '/docs/a', async (s, ok) => {
  const go = hold('/docs/b');
  const length = await s.page.evaluate(() => history.length);
  await s.click('to-b');
  await until(() => s.asks('/docs/b') === 1);
  await s.click('to-mixed');
  ok(await s.doc('mixed'), 'the second is shown');
  go();
  await pause(150);
  const n = await s.now();
  ok(n.text === 'Doc mixed' && n.where === '/docs/mixed at 1' && (await s.page.evaluate(() => history.length)) === length + 1, `the first changes nothing later, and the history has one new entry (${JSON.stringify(n)})`);
  await s.page.goBack();
  ok(await s.doc('a'), 'Back gives the page before');
  await s.page.evaluate(() => { document.querySelector('#to-b').click(); document.querySelector('#to-b').click(); });
  await s.doc('b');
  ok((await s.now()).where === '/docs/b at 1', 'the same link twice is one entry');
});

await test('Back during a fetch', '/docs/a', async (s, ok) => {
  await s.click('to-b');
  await s.doc('b');
  let go = hold('/docs/mixed');
  await s.click('to-mixed');
  await until(() => s.asks('/docs/mixed') === 1);
  await s.page.goBack();
  ok(await s.doc('a'), 'Back wins over the link');
  go();
  await pause(150);
  ok((await s.now()).where === '/docs/a at 0', 'the link changes nothing later');
  await s.page.goForward();
  ok((await s.doc('b')) && (await s.now()).where === '/docs/b at 1', 'Forward gives the entry after');
});

const slowBack = { init: () => (rules['/docs/a'] = { store: false }) };
await test('a Back that waits, then Forward', '/docs/a', async (s, ok) => {
  // The file of the page before is not in the browser's cache, so it is asked for as the page is left.
  let go = hold('/docs/a', { store: false });
  await s.click('to-b');
  await s.doc('b');
  await s.page.goBack();
  await until(async () => (await s.now()).busy);
  let n = await s.now();
  ok(n.url === '/docs/a' && n.text === 'Doc b' && n.busy === 'true', `the page stays while the file is on its way (${JSON.stringify(n)})`);
  await s.page.goForward();
  await until(async () => !(await s.now()).busy);
  go();
  await pause(150);
  n = await s.now();
  ok(n.url === '/docs/b' && n.text === 'Doc b' && n.where === '/docs/b at 1' && n.same, `Forward again: still the same page (${JSON.stringify(n)})`);
}, slowBack);
await test('a Back that waits, then a link', '/docs/a', async (s, ok) => {
  let go = hold('/docs/a', { store: false });
  await s.click('to-b');
  await s.doc('b');
  await s.page.goBack();
  await until(async () => (await s.now()).busy);
  await s.click('to-mixed');
  ok((await s.doc('mixed')) && (await s.now()).where === '/docs/mixed at 1', 'the link wins, after the entry that the browser is at');
  go();
  await s.page.goBack();
  ok((await s.doc('a')) && (await s.now()).where === '/docs/a at 0', 'Back gives the entry before');
}, slowBack);

await test('a guard', '/form', async (s, ok) => {
  await s.page.fill('#draft', 'x');
  await s.click('to-b');
  await until(async () => (await s.now()).held !== 'none');
  let n = await s.now();
  ok(n.held === 'push /site/docs/b' && n.url === '/form' && !n.busy && s.asks('/docs/b') === 0, `it holds before the file is asked for (${JSON.stringify(n)})`);
  await s.click('stay');
  await until(async () => (await s.now()).held === 'none');
  await s.click('to-b');
  await until(async () => (await s.now()).held !== 'none');
  await s.click('proceed');
  ok((await s.doc('b')) && (await s.now()).where === '/docs/b at 1' && (await s.now()).held === 'none', 'Discard: the page is shown, asked once');
});

await test('a guard that comes during the fetch', '/docs/a', async (s, ok) => {
  await s.click('to-form');
  await until(async () => (await s.now()).url === '/form');
  let go = hold('/docs/b');
  await s.click('to-b');
  await until(() => s.asks('/docs/b') === 1);
  await s.page.fill('#draft', 'x');
  go();
  await until(async () => (await s.now()).held !== 'none');
  let n = await s.now();
  ok(n.held === 'push /site/docs/b' && n.url === '/form' && !n.busy, `the link is held (${JSON.stringify(n)})`);
  await s.click('proceed');
  ok((await s.doc('b')) && s.asks('/docs/b') === 1, 'Discard shows it with no second request');
  ok((await s.now()).where === '/docs/b at 2', 'with the next index');
});

await test('a guard that comes during a Back', '/docs/a', async (s, ok) => {
  let go = hold('/docs/a', { store: false });
  await s.click('to-form');
  await until(async () => (await s.now()).url === '/form');
  await s.page.goBack();
  await until(async () => (await s.now()).busy);
  await s.page.fill('#draft', 'x');
  go();
  await until(async () => (await s.now()).held !== 'none' && s.url() === '/form');
  const n = await s.now();
  ok(n.held === 'pop /site/docs/a' && n.url === '/form' && n.where === '/form at 1' && !n.busy, `the browser is at the form again (${JSON.stringify(n)})`);
  await s.click('proceed');
  ok((await s.doc('a')) && (await s.now()).where === '/docs/a at 0', 'Discard goes back');
}, slowBack);

await test('replace', '/docs/a', async (s, ok) => {
  let go = hold('/docs/b');
  await s.click('to-b');
  await until(() => s.asks('/docs/b') === 1);
  await s.click('query');
  await until(async () => (await s.now()).url === '/docs/a?n=0');
  ok((await s.now()).busy === 'true', 'a query that the page shown writes does not stop the link');
  go();
  await s.doc('b');
  await s.page.goBack();
  ok((await s.doc('a')) && s.url() === '/docs/a?n=0', 'and is in the entry of that page');
  const length = await s.page.evaluate(() => history.length);
  await s.click('replace');
  await s.doc('b');
  ok((await s.now()).where === '/docs/b at 0' && (await s.page.evaluate(() => history.length)) === length, 'a replace keeps the entry');
});

const moved = async () => (await fileOf('/docs/a')).replace(/<aside id="side"([^]*?)<\/aside>/, '<nav id="side"$1</nav>');
const movedFile = await moved();
await test('a repaired static part', '/docs/a', async (s, ok) => {
  ok(await until(async () => (await s.now()).empty === 0), 'is filled');
  const n = await s.now();
  ok((await s.page.evaluate(() => document.querySelector('aside')?.textContent.length > 100)) && n.text === 'Doc a', 'with its content');
  ok(s.seen.loads === 1, `no page load (${log})`);
}, { init: () => (rules['load /docs/a'] = { body: movedFile, store: false }) });
await test('a repaired static part that has no file', '/docs/a', async (s, ok) => {
  await until(() => s.seen.errors.length > 0);
  await pause(200);
  ok(s.seen.loads === 1 && s.seen.errors.some((e) => e.includes('/site/docs/a is shown without its static content')), `one console error, no page load (${log})`);
}, { init: () => { rules['load /docs/a'] = { body: movedFile, store: false }; rules['fetch /docs/a'] = { drop: true }; }, errors: ['without its static content', 'Failed to load', 'net::'] });

await test('a restart after a trap', '/docs/a', async (s, ok) => {
  await s.click('to-mixed');
  await s.doc('mixed');
  await s.click('trap');
  await until(() => s.page.evaluate(() => app.restarts === 1));
  ok(await s.doc('mixed'), 'the static parts of the page at the URL are filled again');
  const n = await s.now();
  ok(n.same && n.where === '/docs/mixed at 1', `with no page load (${JSON.stringify(n)})`);
  await s.click('to-b');
  ok(await s.doc('b'), 'links work');
}, { errors: ['trap', 'unreachable', 'RuntimeError'] });

// With no `pages`, only the boot's flags give a fresh instance its URL. `flags`: the page is one that
// a server rendered, with a `boink-flags` element of its first URL (the app mounts, as `#app` is empty).
for (const [kind, flags] of [['a routed app', ''], ['a server-rendered app', `<script type="application/json" id="boink-flags">${JSON.stringify('/docs/a\n0')}</script>`]])
  await test(`${kind}, restarts after traps`, '/docs/a', async (s, ok) => {
    const at = async (what, url, index) => {
      const want = JSON.stringify({ url, where: `${url} at ${index}` });
      let got;
      const all = await until(async () => { const n = await s.now(); return (got = JSON.stringify({ url: n.url, where: n.where })) === want; });
      ok(all, `${what}${all ? '' : ` (${got}, not ${want})`}`);
    };
    // Until the fresh instance has mounted: its nodes are new ones.
    const trap = async () => {
      await s.page.evaluate(() => (document.querySelector('#trap').old = true));
      await s.click('trap');
      await until(() => s.page.evaluate(() => document.querySelector('#trap')?.old === undefined));
      // Its router takes over from the old one just after that.
      await pause(100);
    };
    await s.click('to-mixed');
    await s.click('to-b');
    await s.page.evaluate(() => history.replaceState(history.state, '', '/site/docs/b?q=1#part'));
    await trap();
    await at('the fresh instance is at the address', '/docs/b?q=1#part', 2);
    await s.click('to-other');
    await at('a link works', '/docs/other', 3);
    await trap();
    await at('a second restart is at the new address', '/docs/other', 3);
    await s.page.goBack();
    await at('Back works', '/docs/b?q=1#part', 2);
    await s.page.goForward();
    await at('Forward works', '/docs/other', 3);
    ok(s.seen.loads === 1, `with no page load (${log})`);
  }, { init: () => { rules.built = true; rules.flags = flags; }, errors: ['trap', 'unreachable', 'RuntimeError'] });

// A guard that is mounted at a trap goes with its instance: the fresh one (with an empty draft, so no
// guard) is not held, and a new guard counts from zero, so it lets go when the draft is cleared.
for (const built of [false, true])
  await test(`a trap with a guard mounted${built ? ', with no pages' : ''}`, '/form', async (s, ok) => {
    const at = async (what, url, held = 'none') => {
      const want = JSON.stringify({ url, where: url, held });
      let got;
      const all = await until(async () => { const n = await s.now(); return (got = JSON.stringify({ url: n.url, where: n.where?.split(' at ')[0], held: n.held?.replace('/site', '') })) === want; });
      ok(all, `${what}${all ? '' : ` (${got}, not ${want})`}`);
    };
    await s.click('to-b');
    await at('a link', '/docs/b');
    await s.click('to-form');
    await at('the form', '/form');
    await s.page.fill('#draft', 'x');
    await s.click('to-b');
    await at('the guard holds', '/form', 'push /docs/b');
    await s.click('stay');
    await at('stay', '/form');
    await s.page.evaluate(() => (document.querySelector('#trap').old = true));
    await s.click('trap');
    await until(() => s.page.evaluate(() => document.querySelector('#trap')?.old === undefined));
    // Its router takes over from the old one just after that.
    await pause(100);
    await at('the fresh instance', '/form');
    await s.click('to-b');
    await at('a link is not held', '/docs/b');
    await s.page.goBack();
    await at('Back is not held', '/form');
    await s.page.goForward();
    await at('Forward is not held', '/docs/b');
    await s.page.goBack();
    await at('Back again', '/form');
    await s.page.fill('#draft', 'y');
    await s.click('to-b');
    await at('a new guard holds', '/form', 'push /docs/b');
    await s.click('stay');
    await at('stay', '/form');
    await s.page.fill('#draft', '');
    await s.click('to-b');
    await at('with the draft cleared, a link is not held', '/docs/b');
    ok(await s.page.evaluate(() => dispatchEvent(new Event('beforeunload', { cancelable: true }))), 'and the browser does not ask before an unload');
    ok(s.seen.loads === 1, `no page load (${log})`);
  }, { init: () => { rules.built = built; }, errors: ['trap', 'unreachable', 'RuntimeError'] });

// An app with no routes has its own `flags`, the same at each mount.
{
  const context = await browser.newContext();
  const page = await context.newPage();
  await page.goto(`${origin}/flags/`);
  const shown = () => page.evaluate(() => document.querySelector('#flags')?.textContent);
  await until(async () => (await shown()) === OWN_FLAGS);
  check((await shown()) === OWN_FLAGS, 'an app with no routes: the flags of the mount');
  for (let n = 1; n <= 2; n++) {
    await page.evaluate((n) => {
      history.pushState(null, '', `/flags/?n=${n}`);
      document.querySelector('#flags').old = true;
      app.devApply(() => { throw Error('test trap'); });
    }, n);
    await until(() => page.evaluate(() => document.querySelector('#flags')?.old === undefined));
    const got = await shown();
    check(got === OWN_FLAGS && (await page.evaluate(() => app.restarts)) === n, `an app with no routes: its own flags after restart ${n} (${JSON.stringify(got)})`);
  }
  await context.close();
}

// ---- a page load of the browser ----

await test('a page that is not there', '/docs/a', async (s, ok) => {
  await s.click('to-b');
  await s.doc('b');
  rules['/docs/lost'] = { status: 404 };
  await s.click('to-lost');
  ok((await until(() => s.page.evaluate(() => !!document.querySelector('#host')))) && s.url() === '/docs/lost', 'the host answers it');
  await pause(200);
  ok(s.seen.loads === 2, `with one load (${log})`);
  await s.page.goBack();
  await s.ready();
  ok((await s.doc('b')) && (await s.now()).where === '/docs/b at 1', 'Back gives the app at its entry');
}, { errors: ['404'] });

await test('a failed fetch', '/docs/a', async (s, ok) => {
  await s.page.evaluate(() => scrollTo(0, 400));
  rules['fetch /docs/b'] = { drop: true };
  await s.page.evaluate(() => document.querySelector('#to-part').click());
  await until(async () => (await s.now()).same === false);
  await s.ready();
  ok(await s.doc('b'), 'the browser loads the page');
  await pause(200);
  const n = await s.now();
  const top = await s.page.evaluate(() => part.getBoundingClientRect().top);
  ok(n.where === '/docs/b#part at 1' && s.seen.loads === 2 && Math.abs(top) < 2, `once, at its part, with the next index (${JSON.stringify(n)}, ${top}, ${log})`);
  await s.page.goBack();
  ok((await s.doc('a')) && (await s.now()).where === '/docs/a at 0' && (await until(async () => (await s.now()).y === 400)), `Back, with the scroll (${JSON.stringify(await s.now())})`);
}, { errors: ['Failed to load', 'net::'] });

const other = (await fileOf('/docs/other')).replace(wasmName, 'app.other.wasm');
await test('a site deployed again', '/docs/a', async (s, ok) => {
  rules['/docs/other'] = { body: other };
  await s.click('to-other');
  await until(async () => (await s.now()).same === false);
  await s.ready();
  ok((await s.doc('other')) && s.seen.loads === 2, `the browser loads the page once (${log})`);
  await s.click('to-b');
  await until(() => s.seen.loads === 3);
  await s.ready();
  ok((await s.doc('b')) && s.seen.loads === 3, `the reader can go on (${log})`);
});

await test('a redirect to another page', '/docs/a', async (s, ok) => {
  rules['/docs/b'] = { location: '/site/docs/mixed' };
  await s.click('to-b');
  await until(async () => (await s.now()).same === false);
  await s.ready();
  ok((await s.doc('mixed')) && (await s.now()).where === '/docs/mixed at 1', 'the browser follows it');
});

await test('a guard and a page load', '/form', async (s, ok) => {
  rules['/docs/lost'] = { status: 404 };
  await s.page.fill('#draft', 'x');
  await s.click('to-lost');
  await until(async () => (await s.now()).held !== 'none');
  await s.click('proceed');
  ok((await until(() => s.page.evaluate(() => !!document.querySelector('#host')))) && s.seen.dialogs === 0, 'the browser does not ask again');
}, { errors: ['404'] });

const wrong = Object.fromEntries(await Promise.all(['ping', 'pong'].map(async (p) => [`/docs/${p}`, { body: await fileOf(`/docs/${p}`, { extra: '<b data-boink-static>x</b>' }) }])));
await test('pages with other static parts that send to each other', '/docs/a', async (s, ok) => {
  Object.assign(rules, wrong);
  await s.click('to-ping');
  await until(() => s.seen.errors.length > 0);
  await pause(1000);
  const n = s.seen.loads;
  await pause(500);
  ok(n <= 3 && s.seen.loads === n, `the loads end (${s.seen.loads})`);
  ok(s.seen.errors.some((e) => e.includes('its static parts are not those of the app')), 'the console tells why');
}, { errors: ['without its static content'] });

// ---- the rest ----

await test('a page with no file', '/docs/a', async (s, ok) => {
  await s.click('to-live');
  await until(async () => (await s.now()).url === '/live');
  let n = await s.now();
  ok(n.title === 'Live 0' && n.about === '' && n.same && log.length === 1, `opens with no request, with its own title (${JSON.stringify(n)}, ${log})`);
  await s.click('to-b');
  await s.doc('b');
  ok((await s.now()).title === 'Title b' && (await s.now()).about === 'About /docs/b', 'the title and head of a page with a file come back');
});

await test('a page that leaves with a transition', '/fade', async (s, ok) => {
  await s.click('to-b');
  await until(async () => (await s.now()).url === '/docs/b');
  const n = await s.page.evaluate(() => ({ slow: slow.textContent, inert: !!slow.closest('[inert]'), text: document.querySelector('#text')?.firstElementChild.textContent, side: side.textContent.length }));
  ok(n.slow === 'Slow text' && n.inert && n.text === 'Doc b' && n.side > 100, `keeps its content while the new page is filled (${JSON.stringify(n)})`);
  await s.page.goBack();
  await until(async () => (await s.now()).url === '/fade');
  await pause(600);
  ok((await s.page.evaluate(() => slow.textContent)) === 'Slow text' && (await s.now()).same, 'Back before it has left');
  await s.page.goForward();
  await s.doc('b');
  ok(await until(() => s.page.evaluate(() => !document.querySelector('#slow'))), 'it goes at the end');
});

await test('view transitions', '/docs/a', async (s, ok) => {
  await s.click('transitions');
  await s.page.evaluate(() => { window.shots = []; const f = document.startViewTransition; document.startViewTransition = function (run) { return f.call(document, () => { run(); shots.push(document.querySelector('#text h1')?.textContent); }); }; });
  await s.click('to-b');
  await s.doc('b');
  await s.page.evaluate(() => { document.querySelector('#to-mixed').click(); });
  await s.doc('mixed');
  await s.page.evaluate(() => { history.back(); });
  await s.doc('b');
  ok((await s.page.evaluate(() => shots.join())) === 'Doc b,Doc mixed,Doc b', 'the page is whole when the browser draws it');
  // Two kept pages at once: each event gets its own file.
  await s.page.evaluate(async () => { document.querySelector('#to-mixed').click(); await 0; await 0; await 0; document.querySelector('#to-b').click(); });
  await s.doc('b');
  await pause(300);
  ok((await s.now()).same && (await s.now()).text === 'Doc b', 'a second navigation before the first is drawn');
});

await test('the last 20 pages', '/docs/n1', async (s, ok) => {
  for (let i = 2; i <= 24; i++) {
    await s.page.evaluate(() => document.querySelector('#next').click());
    if (!(await s.doc(`n${i}`))) throw new Error(`no page n${i}`);
  }
  for (const f of Object.keys(rules)) delete rules[f];
  await s.page.context().setOffline(true);
  for (let i = 23; i >= 5; i--) {
    await s.page.goBack();
    if (!(await s.doc(`n${i}`))) throw new Error(`no page n${i}`);
  }
  ok((await s.now()).same, 'Back over 19 pages with no network');
});

await browser.close();
server.close();
console.log(`static-web: ${fails === 0 ? 'all checks pass' : `${fails} failed`}`);
process.exit(fails ? 1 : 0);
