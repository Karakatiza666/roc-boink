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
  const NAV = 'boink.nav';
  const KEY = 'boink.scroll';
  const on = (target, type, f) => target.addEventListener(type, f, { signal });
  // Hash mode: the route is the fragment (`urls(Hash)`; and a Path page opened from a file,
  // where `pushState` to another path throws).
  const file = location.protocol === 'file:';
  let hash = file;
  let base = '';
  let transitions = false;
  let started = false;
  const here = () => (hash ? location.hash.slice(1) || '/' : location.pathname + location.search + location.hash);
  const pathOf = (u) => u.replace(/[?#][^]*/, '');
  const href = (u) => (hash ? `#${u}` : u);
  let url = here();
  let at = history.state?.i ?? 0;
  history.scrollRestoration = 'manual';
  if (history.state?.i === undefined) history.replaceState({ i: at }, '');

  // Scroll: the window and the elements with `data-boink-scroll="name"`, for each entry, in
  // memory and in sessionStorage (a reload keeps it).
  let saved = {};
  try {
    saved = JSON.parse(sessionStorage.getItem(KEY)) || {};
  } catch {}
  const spots = () => root.querySelectorAll('[data-boink-scroll]');
  const mark = () => {
    const e = {};
    for (const el of spots()) e[el.dataset.boinkScroll] = [el.scrollLeft, el.scrollTop];
    saved[at] = { p: pathOf(url), w: [scrollX, scrollY], e };
    try {
      sessionStorage.setItem(KEY, JSON.stringify(saved));
    } catch {}
  };
  const restore = () => {
    const s = saved[at];
    if (s?.p !== pathOf(url)) return false;
    scrollTo({ left: s.w[0], top: s.w[1], behavior: 'instant' });
    for (const el of spots()) if (s.e[el.dataset.boinkScroll]) el.scrollTo({ left: s.e[el.dataset.boinkScroll][0], top: s.e[el.dataset.boinkScroll][1], behavior: 'instant' });
    return true;
  };
  on(window, 'pagehide', mark);

  // The new page: scrolled (to its fragment, else the top; Back restores the entry's offsets),
  // focused (its first `[autofocus]`, else the root, without scrolling) and announced (an
  // `aria-live` region reads the title).
  let live;
  const arrive = (kind, from) => {
    const frag = url.includes('#') ? url.slice(url.indexOf('#') + 1) : '';
    let target = null;
    try {
      target = frag && document.getElementById(decodeURIComponent(frag));
    } catch {}
    const changed = pathOf(from) !== pathOf(url);
    if (kind === 'pop') {
      if (restore()) requestAnimationFrame(restore);
      else if (target) target.scrollIntoView({ behavior: 'instant' });
      else if (changed) scrollTo({ left: 0, top: 0, behavior: 'instant' });
    } else if (target) target.scrollIntoView({ behavior: 'instant' });
    else if (changed) scrollTo({ left: 0, top: 0, behavior: 'instant' });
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
    requestAnimationFrame(() => (live.textContent = document.title || pathOf(url)));
  };

  // Tell the app, in a view transition when the route changes and the page asked for it.
  const deliver = (kind, from) => {
    const run = () => {
      sendPort(NAV, `${kind}\n${at}\n${url}`);
      arrive(kind, from);
    };
    if (transitions && document.startViewTransition && pathOf(from) !== pathOf(url)) document.startViewTransition(run);
    else run();
  };

  // The app URL of a command's href, or null (another origin: a full load; a scheme that is
  // not http or https is refused). The router writes no trailing slash.
  const resolve = (u) => {
    if (hash && !/^([a-z][a-z\d+.-]*:|\/\/)/i.test(u)) return u.startsWith('#') ? u.slice(1) : u;
    let t;
    try {
      t = new URL(u, location.href);
    } catch {
      return null;
    }
    if (t.protocol !== 'http:' && t.protocol !== 'https:') {
      console.error(`boink: Router does not follow "${t.protocol}" URLs`);
      return null;
    }
    if (t.origin !== location.origin) {
      location.assign(t.href);
      return null;
    }
    const p = started && t.pathname.length > 1 && t.pathname.endsWith('/') ? t.pathname.slice(0, -1) : t.pathname;
    return p + t.search + t.hash;
  };

  const move = (kind, u) => {
    const to = resolve(u);
    if (to === null) return;
    mark();
    const from = url;
    try {
      if (kind === 'push') {
        at++;
        for (const k of Object.keys(saved)) if (k >= at) delete saved[k];
        history.pushState({ i: at }, '', href(to));
      } else history.replaceState({ i: at }, '', href(to));
    } catch (e) {
      console.error('boink: Router could not change the URL', e);
      return;
    }
    url = here();
    deliver(kind, from);
  };

  const start = (b, t, u) => {
    base = b === '/' ? '' : b;
    transitions = t === 'true';
    started = true;
    if (u === 'Hash' || file) {
      hash = true;
      url = here();
      if (u !== 'Hash') console.info('boink: this page is a file (file://), so the route is kept after "#" (app.html#/posts/3); links opened in a new tab do not work from a file. For a file that people open from disk, build it with Web.single(...).urls(Hash) in Build.roc.');
    } else if (base && location.pathname !== base && !location.pathname.startsWith(`${base}/`)) {
      console.error(`boink: this page is at ${location.pathname}, outside the base "${base}" of Web.base in Build.roc`);
    }
    if (!hash && location.pathname.length > 1 && location.pathname.endsWith('/')) {
      history.replaceState({ i: at }, '', location.pathname.slice(0, -1) + location.search + location.hash);
      url = here();
      sendPort(NAV, `replace\n${at}\n${url}`);
    }
  };

  const command = (text = '') => {
    const [verb, ...args] = text.split('\n');
    switch (verb) {
      case 'start':
        start(...args);
        break;
      case 'push':
      case 'replace':
        move(verb, args.join('\n'));
        break;
      case 'go':
        // `go(0)` would reload the page.
        if (Number(args[0])) history.go(Number(args[0]));
        break;
      case 'load': {
        // A full document load of any page of the origin (or another), never a script.
        try {
          const t = new URL(args.join('\n'), location.href);
          if (t.protocol === 'http:' || t.protocol === 'https:' || file) location.assign(t.href);
          else console.error(`boink: Router does not follow "${t.protocol}" URLs`);
        } catch {}
        break;
      }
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
    let a;
    for (const n of e.composedPath()) {
      if (n === root) break;
      if (n.localName === 'a' && n.hasAttribute('href')) {
        a = n;
        break;
      }
    }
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
