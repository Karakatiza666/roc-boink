// router.js: the web host of the router's port `boink.nav` (RT4, rt-router.md section 8). An
// add-on: runtime.js calls the page's importer, `await options.addons.router()`, the first
// time the app uses the port, then `router(sendPort, root, site)`, which returns the handler of
// the port's commands (each command waits for the load, so they run in order). It keeps the
// history (`pushState` with the entry index `i`), turns link clicks and Back and Forward into
// events, restores scroll, moves focus and announces the new page.
//
// Commands (`Router.push!` ...), one text each: `start\nBASE\nTRANSITIONS\nPath|Hash`,
// `push\nURL`, `replace\nURL`, `go\nN`, `load\nURL`, `reset\nURL...` (a browser cannot write its
// history: a replace with the last URL), `proceed`, `stay`. Events, back to the
// app: `push\nINDEX\nURL`, `replace\nINDEX\nURL`, `pop\nINDEX\nURL`; the URL is what the
// address shows (in Hash mode: the part after `#`).
//
// Holding (RT11, `<boink:leave>`): `leaves` count the mounted guards by level (0 Path, 1 Query,
// 2 Fragment; runtime.js calls `leave(level)` at a mount, and its result at the unmount). A push, replace or pop that changes a part of the URL at or
// above the finest level with a guard is held: the host does not perform it (a pop is undone at
// once) and sends `held\nKIND\nINDEX\nURL`. `proceed` performs it once without the guard, with its
// own event; `stay` drops it and sends `stay`. Under a Fragment guard, same-path fragment links are
// taken too, so they can be held.
// While any guard is mounted, the browser asks before the page unloads (a tab close, a reload,
// another origin, `Router.load!`).
const leaves = [0, 0, 0];
const unload = (e) => e.preventDefault();
export const leave = (l) => {
  leaves[l]++;
  addEventListener('beforeunload', unload);
  return () => --leaves[l] || leaves.some(Number) || removeEventListener('beforeunload', unload);
};

// Static export (docs/design/static-export-design.md 5.3, 5.4, 7.5). `site`, from runtime.js when the
// boot gave the mount option `pages`: `{ root, pages, inLeave, title }`. The path of a URL that has an
// HTML file matches `pages`. A navigation to it (not a change of the query or the fragment only) gets
// the file first, with `aria-busy` on the root; the page shown stays. Then, in one step: the history
// changes, the app gets the event, and the elements with `data-boink-static`, which the app made
// empty, get their content from the file, matched by their order. Then the title and the elements with
// `data-boink-head` in the head. When it cannot be done (no answer, not 200, another wasm, other static
// parts), the browser loads the page. The last navigation wins: it drops one that waits for its file.
const STATIC = '[data-boink-static]';
// The last 20 pages by path (a promise of the parsed file each), and the HTML that each filled part
// has from its file: scripts and the reader (`<details>`) may have changed the part since.
const files = new Map();
const filled = new WeakMap();
const wasmOf = (d) => d.querySelector('link[as=fetch][href$=".wasm"]')?.getAttribute('href');
const bare = (p) => p.replace(/(.)\/$/, '$1');
// The file of `path`. `own`: it is the page that the browser itself loaded, so it is taken from the
// HTTP cache, with any status (a host answers an unknown URL with 404.html).
const fileOf = (path, own) => {
  let p = files.get(path);
  files.delete(path);
  const get = async (cache) => {
    const r = await fetch(path, { cache });
    // A redirect to another page: only the browser can show it, under its own URL.
    if (!own && (!r.ok || (r.redirected && bare(new URL(r.url).pathname) !== path))) throw Error(`the answer is ${r.status} from ${r.url}`);
    const d = new DOMParser().parseFromString(await r.text(), 'text/html');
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
};
// Fill the static parts from `d` (`empty`: only those with no content; no `d`: a page with no file,
// which has no such part). False when they are not those of the file. A leaving part is of the old page.
const fill = ({ root, inLeave }, d, empty) => {
  const to = [...root.querySelectorAll(STATIC)].filter((e) => !inLeave(e));
  const by = d ? [...d.querySelectorAll(STATIC)] : [];
  if (to.length !== by.length || to.some((e, i) => e.localName !== by[i].localName)) return false;
  to.forEach((e, i) => {
    const html = by[i].innerHTML;
    if (empty ? e.firstChild : filled.get(e) === html) return;
    filled.set(e, html);
    e.replaceChildren(...document.importNode(by[i], true).childNodes);
  });
  return true;
};
// The app mounted with empty static parts (a repair of hydration, a restart): fill them from the
// page's own file. It never loads the page again. After the tasks at hand, so the URL is the app's.
export const refill = (site) => {
  const path = bare(location.pathname);
  fileOf(path, true)
    .then((d) => setTimeout(() => bare(location.pathname) !== path || fill(site, d, true) || lacks(path)))
    .catch((e) => lacks(path, e.message));
};
const lacks = (url, why = 'its static parts are not those of the app') => console.error(`boink: ${url} is shown without its static content: ${why}`);

let off;
export function router(sendPort, root, site) {
  // A restart of the app calls it again: the listeners of the one before go.
  const again = off;
  off?.abort();
  const { signal } = (off = new AbortController());
  const on = (target, type, f) => target.addEventListener(type, f, { signal });
  // Hash mode: the route is the fragment (`urls(Hash)`; and a Path page opened from a file,
  // where `pushState` to another path throws).
  const file = location.protocol === 'file:';
  let hash = file;
  let transitions = false;
  let started = false;
  const here = () => (hash ? location.hash.slice(1) || '/' : location.pathname + location.search + location.hash);
  const pathOf = (u) => u.replace(/[?#][^]*/, '');
  // The coarsest part of the URL that a move from `url` to `to` changes: 0 the path, 1 the query,
  // 2 the fragment, 3 none. It is held when a guard of that level or a finer one is mounted.
  const part = (to) => (pathOf(to) !== pathOf(url) ? 0 : to.split('#')[0] !== url.split('#')[0] ? 1 : to !== url ? 2 : 3);
  // `held`: the held navigation, which `proceed` runs with `free` set (past the guard once);
  // `undo`: the traversal back of a held pop. A move that is held gives true.
  let held, undo, free;
  const holds = (kind, i, to, run) => {
    if (free || !leaves.some((n, l) => n && l >= part(to))) return false;
    if (spot !== at) (undo = 1), history.go(at - spot), (spot = at);
    sendPort('boink.nav', `held\n${kind}\n${i}\n${to}`);
    return (held = run);
  };
  // `at`, `url`: the entry the app shows. `spot`: the entry the browser is at, another one while a
  // pop waits for its file.
  let url = here();
  // `loaded`: this document came from `load`, as this entry, and the reader has done nothing since.
  let loaded = null;
  try {
    loaded = sessionStorage.getItem('boink.load');
    sessionStorage.removeItem('boink.load');
  } catch {}
  if (loaded) for (const t of ['click', 'keydown']) addEventListener(t, (e) => e.isTrusted && (loaded = null), { signal, capture: true });
  let at = history.state?.i ?? Number(loaded);
  let spot = at;
  history.scrollRestoration = 'manual';
  // The app has another index, or another page: a restart mounts the page that the document was loaded with.
  const behind = site && (again || (loaded && !history.state));
  if (history.state?.i === undefined) history.replaceState({ i: at }, '');

  // Scroll: the window and the elements with `data-boink-scroll="name"`, for each entry, in
  // memory and in sessionStorage (`boink.scroll`; a reload keeps it).
  let saved = {};
  try {
    saved = JSON.parse(sessionStorage.getItem('boink.scroll')) || {};
  } catch {}
  const spots = () => [...root.querySelectorAll('[data-boink-scroll]')];
  const jump = (el, [left, top]) => el.scrollTo({ left, top, behavior: 'instant' });
  const mark = (e) => {
    if (e) drop();
    if (!closing) saved[at] = { p: pathOf(url), w: [scrollX, scrollY], e: Object.fromEntries(spots().map((el) => [el.dataset.boinkScroll, [el.scrollLeft, el.scrollTop]])) };
    try {
      sessionStorage.setItem('boink.scroll', JSON.stringify(saved));
    } catch {}
  };
  const restore = () => {
    const s = saved[at];
    if (s?.p !== pathOf(url)) return false;
    jump(window, s.w);
    for (const el of spots()) if (s.e[el.dataset.boinkScroll]) jump(el, s.e[el.dataset.boinkScroll]);
    return true;
  };
  // The entries from `n` on go (a push).
  const forget = (n) => {
    for (const k in saved) if (k >= n) delete saved[k];
  };

  // Static export. `turn` counts the navigations: a file that comes for an earlier one is only kept.
  // `waits`: the kind of the one that waits for its file. `closing`: the browser loads a page.
  let turn = 0, waits, closing;
  const drop = () => {
    turn++;
    if (waits) root.removeAttribute('aria-busy');
    waits = 0;
  };
  // Pages that send to each other as they open would load for ever.
  const may = (kind) => kind === 'pop' || !loaded;
  // The browser loads `to`, entry `n`. A guard has let this navigation pass. Without a `kind`, or for a
  // pop, the browser is at the entry already.
  const load = (kind, n, to) => {
    if (kind === 'push') forget(n);
    // The offsets of the page shown, unless it is the one that the browser loads now.
    closing = !kind;
    mark();
    closing = true;
    try {
      sessionStorage.setItem('boink.load', n);
    } catch {}
    removeEventListener('beforeunload', unload);
    if (kind === 'push') location.assign(to);
    else if (kind === 'replace') location.replace(to);
    else location.reload();
  };
  const hasFile = (u) => site && !hash && site.pages.test(pathOf(u));
  // Perform the navigation `go(file, why)`: at once, or when the file of `to` is there. `why`: there is none.
  const reach = (kind, n, to, go) => {
    drop();
    if (pathOf(to) === pathOf(url) || !hasFile(to)) return go();
    const t = turn;
    waits = kind;
    root.setAttribute('aria-busy', 'true');
    fileOf(pathOf(to)).then(
      (d) => t === turn && (drop(), go(d)),
      (e) => t === turn && (drop(), may(kind) ? load(kind, n, to) : go(undefined, e.message)),
    );
  };
  // The new page has its event: its static parts, title and head. False when the browser loads it.
  const complete = (kind, from, d, why) => {
    if (!fill(site, d)) {
      if (!why && may(kind)) return load(0, at), false;
      lacks(url, why);
    }
    const tags = (h) => [...(h?.head.querySelectorAll('[data-boink-head]') ?? [])];
    const old = tags(document), now = tags(d);
    for (const e of old) now.some((n) => n.isEqualNode(e)) || e.remove();
    for (const n of now) old.some((e) => e.isEqualNode(n)) || document.head.append(document.importNode(n, true));
    site.title(d?.title);
    // The page that the browser loaded is not among the kept ones yet.
    if (hasFile(from)) fileOf(pathOf(from), true).catch(() => {});
    return true;
  };
  if (site) for (const e of root.querySelectorAll(STATIC)) if (e.firstChild) filled.set(e, e.innerHTML);
  on(window, 'pagehide', mark);
  // The browser shows the document again as it was (bfcache).
  on(window, 'pageshow', (e) => e.persisted && (closing = false));

  // The new page: scrolled (to its fragment, else the top; Back restores the entry's offsets),
  // focused (its first `[autofocus]`, else the root, without scrolling) and announced (an
  // `aria-live` region reads the title).
  let live;
  const arrive = (kind, from, browser) => {
    const changed = pathOf(from) !== pathOf(url);
    let target;
    try {
      target = document.getElementById(decodeURIComponent(url.split('#')[1] ?? ''));
    } catch {}
    // The second restore, one frame later, serves content that lays out late; it keeps a scroll made since the first.
    if (kind === 'pop' && restore()) {
      const y = [scrollX, scrollY] + '', els = spots().map((el) => [el, el.scrollLeft, el.scrollTop]);
      requestAnimationFrame(() => y === [scrollX, scrollY] + '' && els.every(([el, l, t]) => !el.isConnected || (el.scrollLeft === l && el.scrollTop === t)) && restore());
    }
    else if (target && !browser) target.scrollIntoView({ behavior: 'instant' });
    else if (changed) jump(window, [0, 0]);
    if (!changed) return;
    const first = root.querySelector('[autofocus]');
    if (first) first.focus({ preventScroll: true });
    else {
      root.tabIndex = -1;
      root.addEventListener('blur', () => root.removeAttribute('tabindex'), { once: true });
      root.focus({ preventScroll: true });
    }
    if (!live) {
      live = document.createElement('div');
      live.setAttribute('aria-live', 'polite');
      live.style.cssText = 'position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap';
      document.body.append(live);
    }
    live.textContent = '';
    queueMicrotask(() => (live.textContent = document.title || pathOf(url)));
  };

  // Tell the app, in a view transition when the route changes and the page asked for it.
  const deliver = (kind, from, browser, d, why) => {
    const event = `${kind}\n${at}\n${url}`, swap = site && !hash && pathOf(from) !== pathOf(url);
    const run = () => {
      sendPort('boink.nav', event);
      if (!swap || complete(kind, from, d, why)) arrive(kind, from, browser);
    };
    // A newer transition skips this one: its `ready` rejects with an AbortError, which is no failure. A failure of `run` still rejects `updateCallbackDone` and `finished`.
    if (transitions && document.startViewTransition && pathOf(from) !== pathOf(url)) document.startViewTransition(run).ready.catch(() => {});
    else run();
  };

  // The URL of an href, or null: only http and https (and the page's own scheme) are followed.
  const parse = (u) => {
    try {
      const t = new URL(u, location.href);
      if (/^https?:$/.test(t.protocol) || t.protocol === location.protocol) return t;
      console.error(`boink: Router does not follow "${t.protocol}" URLs`);
    } catch {}
    return null;
  };

  // The app URL of a push or replace, none when the page leaves (another origin) or the href is
  // refused. The router writes no trailing slash.
  const resolve = (u) => {
    if (hash && !/^([a-z][a-z\d+.-]*:|\/\/)/i.test(u)) return u.replace(/^#/, '');
    const t = parse(u);
    if (!t) return;
    if (t.origin !== location.origin) return drop(), void location.assign(t.href);
    const p = started && t.pathname.length > 1 && t.pathname.endsWith('/') ? t.pathname.slice(0, -1) : t.pathname;
    return p + t.search + t.hash;
  };

  const move = (kind, u) => {
    // The browser loads a page: the effects of the one shown start nothing more.
    const to = !closing && resolve(u);
    if (!to) return;
    if (waits && kind === 'replace') {
      // The page shown writes its own URL (a query): that is no new navigation. Its entry is not
      // the browser's while a pop waits. Any other replace takes the place of the one that waits.
      if (pathOf(to) === pathOf(url)) {
        if (waits !== 'pop' && !holds(kind, at, to, () => move(kind, u))) enter(kind, at, to);
        return;
      }
      if (waits === 'push') kind = 'push';
    }
    const n = kind === 'push' ? spot + 1 : spot;
    const ask = () => holds(kind, n, to, () => move(kind, u));
    if (ask()) return drop();
    const passed = free;
    free = 0;
    // A guard can have come while the file was on its way.
    reach(kind, n, to, (d, why) => (!passed && ask()) || enter(kind, n, to, d, why));
  };
  // The page `to` is entry `n` now.
  const enter = (kind, n, to, d, why) => {
    if (kind === 'push') forget(n);
    mark();
    const from = url;
    try {
      history[`${kind}State`]({ i: n }, '', hash ? `#${to}` : to);
    } catch (e) {
      console.error('boink: Router could not change the URL', e);
      return;
    }
    at = spot = n;
    url = here();
    deliver(kind, from, 0, d, why);
  };

  const start = (base, t, u) => {
    transitions = t === 'true';
    started = true;
    if (u === 'Hash' || file) {
      hash = true;
      url = here();
      if (u !== 'Hash') console.info('boink: this page is a file, so the route is kept after "#" (app.html#/posts/3); a link opened in a new tab does not work. To open the file from disk, build it with Web.single(...).urls(Hash) in Build.roc.');
    } else if (base !== '/' && base && location.pathname !== base && !location.pathname.startsWith(`${base}/`)) {
      console.error(`boink: this page is at ${location.pathname}, outside the base "${base}" of Web.base in Build.roc`);
    }
    if (!hash && location.pathname.length > 1 && location.pathname.endsWith('/')) {
      history.replaceState({ i: at }, '', location.pathname.slice(0, -1) + location.search + location.hash);
      url = here();
      sendPort('boink.nav', `replace\n${at}\n${url}`);
    }
    if (behind) sendPort('boink.nav', `replace\n${at}\n${url}`), again && refill(site);
  };

  const command = (text = '') => {
    const [verb, ...rest] = text.split('\n');
    const arg = rest.join('\n');
    if (verb === 'start') start(...rest);
    else if (verb === 'push' || verb === 'replace') move(verb, arg);
    else if (verb === 'reset') move('replace', rest.at(-1));
    // `go(0)` would reload the page.
    else if (verb === 'go' && Number(arg)) history.go(Number(arg));
    else if (verb === 'load') {
      const t = parse(arg);
      if (t) drop(), location.assign(t.href);
    } else if (verb === 'proceed') {
      free = held;
      held = 0;
      free?.();
    } else if (verb === 'stay') sendPort('boink.nav', (held = 0) || 'stay');
  };

  // Back, Forward and `go`: the entry's index is in its state. A hash change that is not an
  // entry of ours (the address typed) comes as the same event.
  const pop = (i) => {
    // The traversal back of a held pop: the page never left. A held pop (of an entry of ours) goes
    // back to the page's entry at once.
    if (undo) return void (undo = 0);
    closing = false;
    const to = here();
    // Back to the entry that the app still shows, before the file of the other one came.
    if (i === at && spot !== at) return (spot = at), drop();
    // A move of the browser's own to a fragment (a link left to it, an address typed) has no index: it is a new entry after this one. The browser scrolls to its target, smooth or not.
    const browser = i === undefined && !hash;
    if (browser) {
      // The same URL again: the browser replaced the entry and its state, not added one.
      if (to === url) return void history.replaceState({ i: at }, '');
      history.replaceState({ i: ++spot }, '');
      forget(spot);
    } else spot = i ?? at;
    const n = spot;
    const ask = () => !browser && n !== at && holds('pop', n, to, () => history.go(n - at));
    if (ask()) return drop();
    const passed = free;
    free = 0;
    reach('pop', n, to, (d, why) => {
      if (!passed && ask()) return;
      const from = url;
      if (!browser) mark();
      at = n;
      url = to;
      deliver(browser ? 'push' : 'pop', from, browser, d, why);
    });
  };
  on(window, 'popstate', (e) => pop(e.state?.i));
  on(window, 'hashchange', () => hash && here() !== url && pop());

  // A click on `<a href>` in the app is a `push`, unless the browser should handle it: another
  // origin, `target`, `download`, `rel=external`, a modifier key or the middle button, a
  // fragment-only link on the same path (unless a Fragment guard is mounted: then it is taken, so it
  // can be held), or a click an app handler already prevented.
  on(root, 'click', (e) => {
    // The reader can have stopped a page load.
    closing = false;
    if (e.defaultPrevented || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    // The first `<a href>` on the way up to the root (the path is fixed when the click starts).
    const a = e.composedPath().slice(0, e.composedPath().indexOf(root)).find((n) => n.localName === 'a' && n.hasAttribute('href'));
    if (!a || (a.target && a.target !== '_self') || a.hasAttribute('download')) return;
    if (a.protocol !== 'http:' && a.protocol !== 'https:' && !file) return;
    // The browser follows it: the last navigation.
    if (/\bexternal\b/i.test(a.getAttribute('rel') ?? '') || a.origin !== location.origin) return drop();
    const h = a.getAttribute('href');
    let to;
    if (hash && h.startsWith('#')) to = h.startsWith('#/') ? h.slice(1) : url.replace(/#[^]*/, '') + h;
    else if (hash && !(file && h.startsWith('/'))) return;
    else if (!hash && a.hash && a.pathname === location.pathname && a.search === location.search && !leaves[2]) return mark();
    else to = hash ? h : a.pathname + a.search + a.hash;
    e.preventDefault();
    move('push', to);
  });

  // A reload (or a return to this document) keeps the entry: its scroll comes back.
  if (/^(reload|back_forward)$/.test(performance.getEntriesByType('navigation')[0]?.type)) requestAnimationFrame(restore);
  return command;
}
