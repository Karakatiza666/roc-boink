// The search, outside the app (Search.roc): it loads the index at the first use of a search field,
// matches (search-match.js) and answers on the port `search`. It also does what a template cannot:
// the keys that open the search, Enter on the chosen result, and to see the focus leave.
import { prepare, search } from './search-match.js';

const base = new URL('.', import.meta.url).pathname.replace(/\/$/, '');
const fields = 'input[data-search]';
/** The field of this width. */
const field = () => [...document.querySelectorAll(fields)].find((f) => f.checkVisibility({ visibilityProperty: true }));
let sections = null;
let loading = null;
let query = '';
// Where the window was when a key brought the reader to the field.
let back = null;

// `boink build` puts the app in `window.app` when it has mounted. Before that, the name is the
// element with the id "app".
const app = new Promise((done) => {
  const look = () => (window.app?.onPort ? done(window.app) : setTimeout(look, 50));
  look();
});
const tell = (...lines) => app.then((a) => a.sendPort('search', lines.join('\n')));

function load() {
  loading ??= fetch(`${base}/search-index.json`)
    .then((r) => {
      if (!r.ok) throw new Error(`${r.url}: ${r.status}`);
      return r.json();
    })
    .then((index) => (sections = prepare(index, base)))
    .catch((e) => {
      loading = null;
      throw e;
    });
  return loading;
}

async function answer() {
  const hits = search(sections, query, document.documentElement.dataset.platform ?? 'web').map((h) => [h.href, h.group, h.title, h.heading, h.text].join('\t'));
  await tell('done', query, ...hits);
  // The first result of this list is the chosen one.
  document.getElementById('search-list')?.parentElement.scrollTo(0, 0);
}

// Answers the query, after the index has loaded.
function run() {
  if (sections) return answer();
  tell('loading', query);
  load().then(answer, (e) => {
    console.warn('The search has no index:', e);
    tell('failed', query);
  });
}

app.then((a) => {
  a.onPort('search', (text) => {
    query = text;
    // Out of the update that sent it.
    queueMicrotask(run);
  });
  // A query that was typed before this: the app sent it to nobody.
  query = field()?.value ?? '';
  if (query) run();
});

// An error of this load shows at the first query, which tries again.
const early = () => load().catch(() => {});

const inSearch = (el) => !!el?.closest?.('[data-search]');
const typing = (el) => el?.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(el?.tagName);

document.addEventListener('focusin', (e) => e.target.matches?.(fields) && early());
document.addEventListener('focusout', (e) => {
  if (!inSearch(e.target) || inSearch(e.relatedTarget)) return;
  back = null;
  tell('leave', '');
});
// A press on the list keeps the focus in the field, so the list stays.
document.addEventListener('pointerdown', (e) => e.target.closest?.('[data-search] [role="listbox"], #search-retry') && e.preventDefault());

// "Try again", and a click that opens a result: then the field is done. The app empties it.
document.addEventListener('click', (e) => {
  if (e.target.closest?.('#search-retry')) {
    // The button goes with the message: the focus is in the field before that.
    field()?.focus();
    return run();
  }
  if (!e.target.closest?.('[data-search] [role="option"]')) return;
  back = null;
  setTimeout(() => document.activeElement?.matches?.(fields) && document.activeElement.blur());
  // Before the app sees the click: it takes the result out of the page.
}, true);

document.addEventListener('keydown', (e) => {
  if (e.isComposing) return;
  const opens = (e.key === '/' && !e.ctrlKey && !e.metaKey && !e.altKey) || (e.key?.toLowerCase() === 'k' && (e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey);
  if (opens && !typing(e.target) && !document.querySelector('dialog:modal')) {
    const to = field();
    if (!to) return;
    e.preventDefault();
    early();
    back = scrollY;
    to.focus();
    to.select();
    return;
  }
  if (!e.target.matches?.(fields)) return;
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault();
    // After the app has drawn the new choice.
    requestAnimationFrame(() => document.querySelector('#search-list [aria-selected="true"]')?.scrollIntoView({ block: 'nearest' }));
  } else if (e.key === 'Enter') {
    e.preventDefault();
    const retry = document.getElementById('search-retry');
    if (retry?.checkVisibility()) return retry.click();
    const id = e.target.getAttribute('aria-activedescendant');
    if (id) document.getElementById(id)?.click();
  } else if (e.key === 'Escape') {
    // Also keeps the browser from its own emptying of the field, which the app does.
    e.preventDefault();
    if (back !== null) scrollTo(0, back);
    back = null;
  }
});
