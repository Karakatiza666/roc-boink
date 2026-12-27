// pages.js: the exported pages of a site (docs/design/static-export-design.md 5.3, 5.4, 7.5). An add-on:
// runtime.js loads it with router.js, and only when the boot gives the mount option `pages`.
//
// The path of a URL that has an HTML file matches `site.pages`. A navigation to it (not a change of the
// query or the fragment only) gets the file first, with `aria-busy` on the root; the page shown stays.
// Then, in one step: the history changes, the app gets the event, and the elements with
// `data-boink-static`, which the app made empty, get their content from the file, matched by their
// order. Then the scroll offsets, the title, and the elements with `data-boink-head` in the head. When
// it cannot be done (no answer, not 200, another wasm, other static parts), the browser loads the page.
// The last navigation wins: it drops one that waits for its file.
//
// `site`, from runtime.js: `{ root, pages, inLeave, title }`. `pages(site)` gives the `extend` of
// router.js; `refill(site)` fills the static parts that a mount made empty; `fresh(site)` is for `boink dev`.
const STATIC = '[data-boink-static]';
// A static part can hold others (a component in a component): in the file, and in the page once it is
// filled. The app makes the outermost only, so only those are matched, filled and recorded.
const OUTER = `${STATIC}:not(${STATIC} *)`;
// The last 20 pages by path (a promise of the parsed file each), and the HTML that each filled part
// has from its file: scripts and the reader (`<details>`) may have changed the part since.
const files = new Map();
// How many times the files of the site were new (`fresh`).
let age = 0;
const filled = new WeakMap();
const wasmOf = (d) => d.querySelector('link[as=fetch][href$=".wasm"]')?.getAttribute('href');
const bare = (p) => p.replace(/(.)\/$/, '$1');
const pathOf = (u) => u.replace(/[?#][^]*/, '');
const lacks = (url, why = 'its static parts are not those of the app') => console.error(`boink: ${url} is shown without its static content: ${why}`);

// The file of `path`. `own`: it is the page that the browser itself loaded, so it is taken from the
// HTTP cache, with any status (a host answers an unknown URL with 404.html).
function fileOf(path, own) {
  let p = files.get(path);
  files.delete(path);
  const get = async (cache) => {
    const n = age;
    const r = await fetch(path, { cache });
    // A redirect to another page: only the browser can show it, under its own URL.
    if (!own && (!r.ok || (r.redirected && bare(new URL(r.url).pathname) !== path))) throw Error(`the answer is ${r.status} from ${r.url}`);
    const d = new DOMParser().parseFromString(await r.text(), 'text/html');
    if (n !== age) return get(cache);
    if (wasmOf(d) === wasmOf(document)) return d;
    // The browser's cache can have a page of the build before: ask the host once.
    if (cache !== 'reload') return get('reload');
    throw Error('it is a page of another build of the site');
  };
  p ??= get(own ? 'force-cache' : 'default');
  files.set(path, p);
  p.catch(() => files.get(path) === p && files.delete(path));
  if (files.size > 20) files.delete(files.keys().next().value);
  return p;
}

// The elements of the page shown that `selector` finds: a leaving one is of the page before.
const shown = ({ root, inLeave }, selector) => [...root.querySelectorAll(selector)].filter((e) => !inLeave(e));

// Fill the static parts from `d` (`empty`: only those with no content; no `d`: a page with no file,
// which has no such part). Their attributes are the app's. False when they are not those of the file.
function fill(site, d, empty) {
  const to = shown(site, OUTER);
  const by = d ? [...d.querySelectorAll(OUTER)] : [];
  if (to.length !== by.length || to.some((e, i) => e.localName !== by[i].localName)) return false;
  to.forEach((e, i) => {
    const html = by[i].innerHTML;
    if (empty ? e.firstChild : filled.get(e) === html) return;
    filled.set(e, html);
    e.replaceChildren(...document.importNode(by[i], true).childNodes);
  });
  return true;
}

// The scrolled boxes of the page shown, at, in or around a static part. The function it gives, called
// on the new page, gives the offsets of each to the element with the same tag and text (the n-th such
// element to the n-th), so a sidebar keeps its place when only its active link differs. A static part
// that stays with another text (an article) starts at zero.
function offsets(site) {
  const boxes = () => shown(site, `:is(${STATIC}, ${STATIC} *, :has(${STATIC}))`);
  const twins = (all, tag, text) => all.filter((e) => e.localName === tag && e.textContent === text);
  const jump = (e, left, top) => e.scrollTo({ left, top, behavior: 'instant' });
  const all = boxes();
  const old = all.filter((e) => e.scrollTop || e.scrollLeft).map((e) => {
    const text = e.textContent;
    return { e, text, n: twins(all, e.localName, text).indexOf(e), left: e.scrollLeft, top: e.scrollTop };
  });
  return () => {
    if (!old.length) return;
    const all = boxes();
    for (const { e } of old) if (e.matches(STATIC)) jump(e, 0, 0);
    for (const { e, text, n, left, top } of old) {
      const twin = twins(all, e.localName, text)[n];
      if (twin) jump(twin, left, top);
    }
  };
}

// The title and the tags with `data-boink-head` of the file `d`.
function dress(site, d) {
  const tags = (h) => [...(h?.head.querySelectorAll('[data-boink-head]') ?? [])];
  const old = tags(document), now = tags(d);
  for (const e of old) now.some((n) => n.isEqualNode(e)) || e.remove();
  for (const n of now) old.some((e) => e.isEqualNode(n)) || document.head.append(document.importNode(n, true));
  site.title(d?.title);
}

// The one file of an app with no routes: its URL is the app's own matter.
const oneOf = (site) => typeof site.pages === 'string' && site.pages;

// `boink dev` (dev-client.js): the site has new files, for the same app. Those got before go, and the page
// shown takes its parts, title and head from its own new one. False when they are not those of the app.
export async function fresh(site) {
  age++;
  files.clear();
  // Another page is on its way, from a new file.
  if (site.root.hasAttribute('aria-busy')) return true;
  const one = oneOf(site);
  const path = one || bare(location.pathname);
  const d = await fileOf(path, true);
  if (!one && bare(location.pathname) !== path) return true;
  if (!fill(site, d)) return false;
  dress(site, d);
  return true;
}

// The app mounted with empty static parts (a repair of hydration, a restart): fill them from the
// page's own file. It never loads the page again. After the tasks at hand, so the URL is the app's.
export function refill(site) {
  const one = oneOf(site);
  const path = one || bare(location.pathname);
  fileOf(path, true)
    .then((d) => setTimeout(() => (!one && bare(location.pathname) !== path) || fill(site, d, true) || lacks(path)))
    .catch((e) => lacks(path, e.message));
}

// A restart of the app calls it again.
let ran = false;
export function pages(site) {
  const { root } = site;
  const again = ran;
  ran = true;
  // `loaded`: this document came from `load` below, as this entry, and the reader has done nothing since.
  let loaded = null;
  try {
    loaded = sessionStorage.getItem('boink.load');
    sessionStorage.removeItem('boink.load');
  } catch {}
  // The app has another index, or another page: a restart mounts the page that the document was loaded with.
  const behind = again || (loaded && !history.state);
  if (loaded && !history.state) history.replaceState({ i: Number(loaded) }, '');
  for (const e of root.querySelectorAll(OUTER)) if (e.firstChild) filled.set(e, e.innerHTML);

  return (router) => {
    // `turn` counts the navigations: a file that comes for an earlier one is only kept. `waits`: the
    // kind of the one that waits for its file. `popped`: the entry the browser is at, while a pop waits.
    let turn = 0, waits, popped;
    const drop = () => {
      turn++;
      if (waits) root.removeAttribute('aria-busy');
      waits = 0;
      removeEventListener('beforeunload', drop);
    };
    // Pages that send to each other as they open would load for ever.
    const may = (kind) => kind === 'pop' || !loaded;
    // The browser loads `to`, entry `n`. A guard has let this navigation pass. Without a `kind`, or for
    // a pop, the browser is at the entry already.
    const load = (kind, n, to) => {
      if (kind === 'push') router.forget(n);
      // The offsets of the page shown, unless it is the one that the browser loads now.
      self.closing = !kind;
      router.mark();
      self.closing = true;
      try {
        sessionStorage.setItem('boink.load', n);
      } catch {}
      router.unguard();
      if (kind === 'push') location.assign(to);
      else if (kind === 'replace') location.replace(to);
      else location.reload();
    };
    const hasFile = (u) => site.pages.test(pathOf(u));
    // As the router's: a held navigation drops the one that waits, and the browser goes back to the page shown.
    const holds = (...a) => {
      if (!router.holds(...a)) return false;
      if (popped !== undefined) router.undo(router.now().at - popped);
      popped = undefined;
      drop();
      return true;
    };
    // Perform the navigation `go(show)`: at once, or when the file of `to` is there. `show` completes a
    // page with another path (router.js `deliver`).
    const reach = (kind, n, to, go) => {
      drop();
      const { url } = router.now();
      if (pathOf(to) === pathOf(url)) return go();
      if (!hasFile(to)) return go(complete(kind, url, to));
      const t = turn;
      waits = kind;
      root.setAttribute('aria-busy', 'true');
      // The reader leaves the site.
      addEventListener('beforeunload', drop);
      fileOf(pathOf(to)).then(
        (d) => t === turn && (drop(), go(complete(kind, url, to, d))),
        (e) => t === turn && (drop(), may(kind) ? load(kind, n, to) : go(complete(kind, url, to, undefined, e.message))),
      );
    };
    // The app gets the event of the page `to`, then the page its static parts, title and head from the
    // file `d` (`why`: there is none). False when the browser loads the page.
    const complete = (kind, from, to, d, why) => (tell) => {
      const keep = offsets(site);
      tell();
      if (!fill(site, d)) {
        if (!why && may(kind)) return load(0, router.now().at), false;
        lacks(to, why);
      }
      keep();
      dress(site, d);
      // The page that the browser loaded is not among the kept ones yet. `404.html` is no file of its URL:
      // on the way back the browser loads it again.
      if (hasFile(from) && !document.querySelector('meta[name="boink-404"]')) fileOf(pathOf(from), true).catch(() => {});
      return true;
    };

    const self = {
      closing: false,
      start() {
        if (behind) router.tell('replace');
        if (again) refill(site);
      },
      // `run`: this call again, for a navigation that a guard holds.
      move(kind, to, run) {
        // The browser loads a page: the effects of the one shown start nothing more.
        if (self.closing) return;
        const { at, url } = router.now();
        if (waits && kind === 'replace') {
          // The page shown writes its own URL (a query): that is no new navigation. Its entry is not
          // the browser's while a pop waits. Any other replace takes the place of the one that waits.
          if (pathOf(to) === pathOf(url)) {
            if (waits !== 'pop' && !router.holds(kind, at, to, run)) router.enter(kind, at, to);
            return;
          }
          if (waits === 'push') kind = 'push';
        }
        const n = (popped ?? at) + (kind === 'push');
        const ask = () => holds(kind, n, to, run);
        if (ask()) return;
        const passed = router.pass();
        reach(kind, n, to, (show) => {
          // A guard can have come while the file was on its way.
          if (!passed && ask()) return;
          popped = undefined;
          router.enter(kind, n, to, show);
        });
      },
      pop(i) {
        self.closing = false;
        const { at, url } = router.now();
        const to = location.pathname + location.search + location.hash;
        // Back to the entry that the app still shows, before the file of the other one came.
        if (i === at && popped !== undefined) return (popped = undefined), drop();
        // A move of the browser's own to a fragment has no index: a new entry (router.js `pop`).
        const browser = i === undefined;
        if (browser && to === url) return void history.replaceState({ i: at }, '');
        const n = i ?? (popped ?? at) + 1;
        if (browser) history.replaceState({ i: n }, ''), router.forget(n);
        popped = n;
        const ask = () => !browser && n !== at && holds('pop', n, to, () => history.go(n - at));
        if (ask()) return;
        const passed = router.pass();
        reach('pop', n, to, (show) => {
          if (!passed && ask()) return;
          popped = undefined;
          router.land(browser ? 'push' : 'pop', n, browser, show);
        });
      },
    };
    const on = (type, f, capture) => addEventListener(type, f, { capture, signal: router.signal });
    on('pagehide', drop);
    // The browser shows the document again as it was (bfcache).
    on('pageshow', (e) => e.persisted && (self.closing = false));
    // The reader acts, and can have stopped a page load.
    for (const type of ['click', 'keydown']) on(type, (e) => e.isTrusted && ((loaded = null), (self.closing = false)), true);
    return self;
  };
}
