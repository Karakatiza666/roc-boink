// router.js: the web host of the router's port `boink.nav` (RT4, rt-router.md section 8). An
// add-on: runtime.js calls the page's importer, `await options.addons.router()`, the first
// time the app uses the port, then `router(sendPort, root)`, which returns the handler of the
// port's commands (each command waits for the load, so they run in order). It keeps the
// history (`pushState` with the entry index `i`), turns link clicks and Back and Forward into
// events, restores scroll, moves focus and announces the new page.
//
// Commands (`Router.push!` ...), one text each: `start\nBASE\nTRANSITIONS\nPath|Hash`,
// `push\nURL`, `replace\nURL`, `go\nN`, `load\nURL`, `proceed`, `stay`. Events, back to the
// app: `push\nINDEX\nURL`, `replace\nINDEX\nURL`, `pop\nINDEX\nURL`; the URL is what the
// address shows (in Hash mode: the part after `#`).
let off;
export function router(sendPort, root) {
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
    saved[at] = { p: pathOf(url), w: [scrollX, scrollY], e: Object.fromEntries(spots().map((el) => [el.dataset.boinkScroll, [el.scrollLeft, el.scrollTop]])) };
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
  on(window, 'pagehide', mark);

  // The new page: scrolled (to its fragment, else the top; Back restores the entry's offsets),
  // focused (its first `[autofocus]`, else the root, without scrolling) and announced (an
  // `aria-live` region reads the title).
  let live;
  const arrive = (kind, from) => {
    const changed = pathOf(from) !== pathOf(url);
    let target;
    try {
      target = document.getElementById(decodeURIComponent(url.split('#')[1] ?? ''));
    } catch {}
    if (kind === 'pop' && restore()) requestAnimationFrame(restore);
    else if (target) target.scrollIntoView({ behavior: 'instant' });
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
  const deliver = (kind, from) => {
    const run = () => {
      sendPort('boink.nav', `${kind}\n${at}\n${url}`);
      arrive(kind, from);
    };
    if (transitions && document.startViewTransition && pathOf(from) !== pathOf(url)) document.startViewTransition(run);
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
    const to = resolve(u);
    if (!to) return;
    mark();
    const from = url;
    const state = { i: kind === 'push' ? ++at : at };
    if (kind === 'push') for (const k of Object.keys(saved)) if (k >= at) delete saved[k];
    try {
      history[`${kind}State`](state, '', hash ? `#${to}` : to);
    } catch (e) {
      console.error('boink: Router could not change the URL', e);
      return;
    }
    url = here();
    deliver(kind, from);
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
  };

  const command = (text = '') => {
    const [verb, ...rest] = text.split('\n');
    const arg = rest.join('\n');
    if (verb === 'start') start(...rest);
    else if (verb === 'push' || verb === 'replace') move(verb, arg);
    // `go(0)` would reload the page.
    else if (verb === 'go' && Number(arg)) history.go(Number(arg));
    else if (verb === 'load') {
      const t = parse(arg);
      if (t) location.assign(t.href);
    }
  };

  // Back, Forward and `go`: the entry's index is in its state. A hash change that is not an
  // entry of ours (the address typed) comes as the same event.
  const pop = (i) => {
    mark();
    const from = url;
    at = i ?? at;
    url = here();
    deliver('pop', from);
  };
  on(window, 'popstate', (e) => pop(e.state?.i));
  on(window, 'hashchange', () => hash && here() !== url && pop());

  // A click on `<a href>` in the app is a `push`, unless the browser should handle it: another
  // origin, `target`, `download`, `rel=external`, a modifier key or the middle button, a
  // fragment-only link on the same path, or a click an app handler already prevented.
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
    else if (!hash && a.hash && a.pathname === location.pathname && a.search === location.search) return;
    else to = hash ? h : a.pathname + a.search + a.hash;
    e.preventDefault();
    move('push', to);
  });

  // A reload (or a return to this document) keeps the entry: its scroll comes back.
  if (/^(reload|back_forward)$/.test(performance.getEntriesByType('navigation')[0]?.type)) requestAnimationFrame(restore);
  return command;
}
