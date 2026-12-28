// What stands outside the app: the theme, the platform of the docs, and the mark of the place in "On
// this page". It is loaded in the head and blocks, so the stored theme and platform are there before
// the first paint, and the switch works before the app has started. With no stored theme the system
// decides, in app.css; with no stored platform it is web.
(() => {
  const html = document.documentElement;
  // The path of the site, with no `/` at its end: this file is at its root.
  const base = new URL('.', document.currentScript.src).pathname.replace(/\/$/, '');
  const key = 'boink-theme';
  try {
    const stored = localStorage.getItem(key);
    if (stored === 'light' || stored === 'dark') html.dataset.theme = stored;
  } catch {}
  document.addEventListener('click', (e) => {
    if (!e.target.closest?.('[data-theme-switch]')) return;
    const now = html.dataset.theme ?? (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
    html.dataset.theme = now === 'dark' ? 'light' : 'dark';
    try {
      localStorage.setItem(key, html.dataset.theme);
    } catch {}
  });
  // Another tab changed it.
  addEventListener('storage', (e) => {
    if (e.key === key) e.newValue ? (html.dataset.theme = e.newValue) : delete html.dataset.theme;
  });

  // The platform: a page of one, /docs/<platform>/..., chooses it. A page for each platform keeps
  // the choice of this tab, which another tab does not change; a new load takes the last one.
  const platforms = ['web', 'blitz', 'dvui', 'macos', 'mobile'];
  const platformKey = 'boink-platform';
  const choose = () => {
    const own = location.pathname.slice(base.length).match(/^\/docs\/([a-z]+)\//)?.[1];
    if (!platforms.includes(own)) return;
    html.dataset.platform = own;
    try {
      localStorage.setItem(platformKey, own);
    } catch {}
  };
  try {
    const stored = localStorage.getItem(platformKey);
    if (platforms.includes(stored)) html.dataset.platform = stored;
  } catch {}
  choose();
  // The router changes the address with `history`, and Back and Forward change it by themselves.
  for (const name of ['pushState', 'replaceState']) {
    const change = history[name];
    history[name] = function (...args) {
      change.apply(this, args);
      choose();
    };
  }
  addEventListener('popstate', choose);
  // These two have no page of their own: the overview is at the start.
  if (/^\/docs(\/boink)?\/?$/.test(location.pathname.slice(base.length))) location.replace(`${base}/${location.search}${location.hash}`);

  // The files of a lesson (lessons.mjs). They are in the page as coloured code, so a click on a name can
  // show another one at once; editor.js, which only these pages load, then puts an editor in the place
  // of the code. A link to another lesson takes this element away and brings a new one.
  customElements.define('lesson-files', class extends HTMLElement {
    connectedCallback() {
      this.onclick = (e) => {
        const a = e.target.closest('nav a');
        if (!a || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
        e.preventDefault();
        this.show(a.hash.slice(1));
      };
      // On the first page the element is here before its content.
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => this.start(), { once: true });
      else this.start();
    }
    disconnectedCallback() {
      this.near?.disconnect();
      this.editor?.stop();
      this.editor = null;
    }
    show(id) {
      for (const f of this.querySelectorAll('[data-name]')) f.toggleAttribute('data-open', f.id === id);
      for (const a of this.querySelectorAll('nav a')) a.setAttribute('aria-current', a.hash === `#${id}`);
      this.editor?.show();
    }
    start() {
      // A link to one file.
      const id = decodeURIComponent(location.hash.slice(1));
      if (id && this.querySelector(`[data-name][id="${CSS.escape(id)}"]`)) this.show(id);
      // The editor starts when the code comes into view: out of view CodeMirror only guesses its height.
      this.near = new IntersectionObserver((seen) => {
        if (!seen.some((s) => s.isIntersecting)) return;
        this.near.disconnect();
        import('./editor.js').then(({ edit }) => {
          if (this.isConnected && !this.editor) this.editor = edit(this, { readOnly: true });
        }).catch((e) => console.warn('The code has no editor:', e));
      });
      this.near.observe(this);
    }
  });

  // The link of the last heading that has passed the top of the window. The list is static content,
  // which the app leaves alone; a link to another page brings a new one.
  let due = false;
  const mark = () => {
    due = false;
    const links = [...document.querySelectorAll('#contents a')];
    let here = null;
    for (const a of links) if ((document.getElementById(a.hash.slice(1))?.getBoundingClientRect().top ?? 1e9) < 160) here = a;
    // At the end of the page the last headings cannot reach the top: the one that was asked for counts.
    if (innerHeight + scrollY >= html.scrollHeight - 2) here = links.find((a) => a.hash === location.hash) ?? here;
    for (const a of links) {
      if (a === here) a.setAttribute('aria-current', 'location');
      else a.removeAttribute('aria-current');
    }
  };
  const soon = () => due || ((due = true), requestAnimationFrame(mark));
  addEventListener('scroll', soon, { passive: true });
  addEventListener('hashchange', soon);
  addEventListener('DOMContentLoaded', soon);
})();
