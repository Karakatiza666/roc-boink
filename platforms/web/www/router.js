// router.js: the web host of the router's port `boink.nav` (RT4, rt-router.md section 8). An
// add-on: runtime.js calls the page's importer, `await options.addons.router()`, the first
// time the app uses the port, then `router(sendPort, root, extend)`, which returns the handler of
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
//
// `extend`: only on an exported site, from the add-on pages.js, which gets the file of a page before it
// opens. `extend(parts)` takes the parts of the router that it calls (`site` below) and gives what the
// router calls: `move`, `pop`, `start`, and `closing`, true while the browser loads another page.
const leaves = [0, 0, 0];
const unload = (e) => e.preventDefault();
export const leave = (l) => {
  leaves[l]++;
  addEventListener('beforeunload', unload);
  return () => --leaves[l] || leaves.some(Number) || removeEventListener('beforeunload', unload);
};
let off;
export function router(sendPort, root, extend) {
  // A restart of the app calls it again: the listeners of the one before go.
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
  let held, undo, free, site;
  const holds = (kind, i, to, run) => !free && leaves.some((n, l) => n && l >= part(to)) && (sendPort('boink.nav', `held\n${kind}\n${i}\n${to}`), (held = run));
  let url = here();
  let at = history.state?.i ?? 0;
  history.scrollRestoration = 'manual';
  if (history.state?.i === undefined) history.replaceState({ i: at }, '');

  // Scroll: the window and the elements with `data-boink-scroll="name"`, for each entry, in
  // memory and in sessionStorage (`boink.scroll`; a reload keeps it).
  let saved = {};
  try {
    saved = JSON.parse(sessionStorage.getItem('boink.scroll')) || {};
  } catch {}
  const spots = () => [...root.querySelectorAll('[data-boink-scroll]')];
  const jump = (el, [left, top]) => el.scrollTo({ left, top, behavior: 'instant' });
  const mark = () => {
    if (!site?.closing) saved[at] = { p: pathOf(url), w: [scrollX, scrollY], e: Object.fromEntries(spots().map((el) => [el.dataset.boinkScroll, [el.scrollLeft, el.scrollTop]])) };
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
  on(window, 'pagehide', mark);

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

  // Tell the app, in a view transition when the route changes and the page asked for it. `show(tell)`
  // (pages.js) calls `tell` and completes the page; false when the browser loads it.
  const deliver = (kind, from, browser, show = (tell) => (tell(), true)) => {
    const event = `${kind}\n${at}\n${url}`;
    const run = () => show(() => sendPort('boink.nav', event)) && arrive(kind, from, browser);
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
    if (t.origin !== location.origin) return void location.assign(t.href);
    const p = started && t.pathname.length > 1 && t.pathname.endsWith('/') ? t.pathname.slice(0, -1) : t.pathname;
    return p + t.search + t.hash;
  };

  const move = (kind, u) => {
    const to = resolve(u), n = kind === 'push' ? at + 1 : at, again = () => move(kind, u);
    if (!to) return;
    if (site) return site.move(kind, to, again);
    if (holds(kind, n, to, again)) return;
    free = 0;
    enter(kind, n, to);
  };
  // Make `to` the entry `n`.
  const enter = (kind, n, to, show) => {
    mark();
    const from = url;
    if (kind === 'push') forget(n);
    try {
      history[`${kind}State`]({ i: n }, '', hash ? `#${to}` : to);
    } catch (e) {
      console.error('boink: Router could not change the URL', e);
      return;
    }
    at = n;
    url = here();
    deliver(kind, from, 0, show);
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
    site?.start();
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
      if (t) location.assign(t.href);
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
    if (site) return site.pop(i);
    if (i !== undefined && i !== at && holds('pop', i, here(), () => history.go(i - at))) return void ((undo = 1), history.go(at - i));
    free = 0;
    // A move of the browser's own to a fragment (a link left to it, an address typed) has no index: it is a new entry after this one. The browser scrolls to its target, smooth or not.
    if (i === undefined && !hash) {
      // The same URL again: the browser replaced the entry and its state, not added one.
      if (here() === url) return void history.replaceState({ i: at }, '');
      forget(at + 1);
      history.replaceState({ i: ++at }, '');
      return land('push', at, 1);
    }
    land('pop', i ?? at);
  };
  // The browser is at the entry `n`: show it.
  const land = (kind, n, browser, show) => {
    const from = url;
    if (!browser) mark();
    at = n;
    url = here();
    deliver(kind, from, browser, show);
  };
  on(window, 'popstate', (e) => pop(e.state?.i));
  on(window, 'hashchange', () => hash && here() !== url && pop());

  // A click on `<a href>` in the app is a `push`, unless the browser should handle it: another
  // origin, `target`, `download`, `rel=external`, a modifier key or the middle button, a
  // fragment-only link on the same path (unless a Fragment guard is mounted: then it is taken, so it
  // can be held), or a click an app handler already prevented.
  on(root, 'click', (e) => {
    if (e.defaultPrevented || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    // The first `<a href>` on the way up to the root (the path is fixed when the click starts).
    const a = e.composedPath().slice(0, e.composedPath().indexOf(root)).find((n) => n.localName === 'a' && n.hasAttribute('href'));
    if (!a || (a.target && a.target !== '_self') || a.hasAttribute('download') || /\bexternal\b/i.test(a.getAttribute('rel') ?? '')) return;
    if ((a.protocol !== 'http:' && a.protocol !== 'https:' && !file) || a.origin !== location.origin) return;
    const h = a.getAttribute('href');
    let to;
    if (hash && h.startsWith('#')) to = h.startsWith('#/') ? h.slice(1) : url.replace(/#[^]*/, '') + h;
    else if (hash && !(file && h.startsWith('/'))) return;
    else if (!hash && a.hash && a.pathname === location.pathname && a.search === location.search && !leaves[2]) return mark();
    else to = hash ? h : a.pathname + a.search + a.hash;
    e.preventDefault();
    move('push', to);
  });

  site = extend?.({
    holds, enter, land, forget, mark, signal,
    unguard: () => removeEventListener('beforeunload', unload),
    now: () => ({ at, url }),
    // Past the guard: a navigation that `proceed` runs, once.
    pass: () => [free, (free = 0)][0],
    // The browser goes `n` entries back to the page shown, which is no navigation.
    undo: (n) => ((undo = 1), history.go(n)),
    tell: (kind) => sendPort('boink.nav', `${kind}\n${at}\n${url}`),
  });

  // A reload (or a return to this document) keeps the entry: its scroll comes back.
  if (/^(reload|back_forward)$/.test(performance.getEntriesByType('navigation')[0]?.type)) requestAnimationFrame(restore);
  return command;
}
