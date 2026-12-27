// What stands outside the app: the theme, and the mark of the place in "On this page". It is loaded
// in the head and blocks, so the stored theme is there before the first paint, and the switch works
// before the app has started. With no stored theme the system decides, in app.css.
(() => {
  const html = document.documentElement;
  const key = 'boink-theme';
  try {
    const stored = localStorage.getItem(key);
    if (stored === 'light' || stored === 'dark') html.dataset.theme = stored;
  } catch {}
  document.addEventListener('click', (e) => {
    if (!e.target.closest?.('#theme')) return;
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
