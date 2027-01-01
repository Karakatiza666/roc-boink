// The page side of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D1 and D2). boink's server (devserve.zig)
// adds it to the page as /__boink/dev.js?build=N; a release page does not have it. It listens to
// /__boink/events:
//   hello  {build, error, specs, nokeep}  a page of an older build loads again; else show
//                                  the error, if any, and apply the specs, if any
//   reload {build, nokeep}         a new good build: load the page again (level 1; level 3
//                                  keeps the model, below)
//   fail   {text}                  a build failed: show its report over the page; the page keeps running
//   specs  {build, seq, data}      level 2: new markup with no build. The dev host (`dev_specs`)
//                                  builds the new op list and mounts the view again with its
//                                  model, so the state stays
//   pages  {pages}                 static export (`.export`): only pages have new files, the app is the
//                                  same. The page takes its text from its own file (`fresh` of
//                                  pages.js), with no load, so all of its state stays. `hello` has the
//                                  number too, and so has the URL of this file (none: 0)
// Level 3 (D4d, docs/DEV-MODEL-KEEP.md 7.2): when the page goes (a reload after a build, or
// a refresh), it saves the model (`keep_save`) in sessionStorage as `boink-dev-keep`. The
// next page's runtime.js (served by devserve.zig) gives it to the host before `start`, which runs
// `init!`, then `keep.load`. After the mount this file reads `keep_status` and sends one line
// to the terminal (/__boink/keep): `kept (N bytes)` or `not kept: <reason>; fresh start`.
// A "not kept" also shows a notice at the top of the page, which does not take clicks. It is
// told once: not again for a build with the same standing reason (no codec), nor for a refresh
// (sessionStorage `boink-dev-told`), until a model is kept again.
// The lazy eaches (WN3): the same two moments keep, for each scroll box of a lazy each (the elements with
// `data-boink-lazy`, in document order), the place of the first row in view and the pixels of it
// that are above the box, in sessionStorage as `boink-dev-lazy`, and the next page scrolls each box back
// (`app.lazy(box, place)`, the runtime's hook of the spec runner).
// The overlay and the notice are children of <html>, after <body>, so not in the app's DOM.
const build = Number(new URL(import.meta.url).searchParams.get('build'));
let pages = Number(new URL(import.meta.url).searchParams.get('pages'));
const events = new EventSource('/__boink/events');
let seq = 0;
const KEY = 'boink-dev-keep';
const LAZY = 'boink-dev-lazy';
const TOLD = 'boink-dev-told';
const boxes = () => [...document.querySelectorAll('[data-boink-lazy]')];
// Why the running build has no `keep` (from hello: .boink/<app>.keep), "" when it has one.
let nokeep = null;

// Build 0 is the "building" page of devserve.zig.
const failHead = build ? 'boink dev: the build failed. The page runs the last good build.' : 'boink dev: the build failed. There is no good build yet.';
function show(text, head = failHead) {
  let box = document.getElementById('boink-dev-overlay');
  if (!text) return box?.remove();
  if (!box) {
    box = document.createElement('div');
    box.id = 'boink-dev-overlay';
    box.style.cssText =
      'position:fixed;left:0;right:0;bottom:0;max-height:45vh;overflow:auto;z-index:2147483647;' +
      'margin:0;padding:12px 16px;background:#1e1e1ef2;color:#f4f4f4;border-top:4px solid #e5484d;' +
      'font:13px/1.4 ui-monospace,monospace;white-space:pre-wrap;box-sizing:border-box';
    document.documentElement.appendChild(box);
  }
  box.textContent = `${head}\n\n${text}`;
}

function notice(text) {
  const box = document.createElement('div');
  box.id = 'boink-dev-notice';
  box.style.cssText =
    'position:fixed;top:8px;right:8px;max-width:60vw;z-index:2147483647;pointer-events:none;' +
    'padding:8px 12px;background:#1e1e1ee6;color:#f4f4f4;border-left:4px solid #f5a524;' +
    'font:13px/1.4 ui-monospace,monospace;white-space:pre-wrap;box-sizing:border-box';
  box.textContent = `boink dev: ${text}`;
  document.getElementById('boink-dev-notice')?.remove();
  document.documentElement.appendChild(box);
  setTimeout(() => box.remove(), 15000);
}

// [code, len, text] at `p` (keep_save, keep_status).
function triple(x, p) {
  const [code, len] = new Uint32Array(x.memory.buffer, p, 2);
  return { code, text: new TextDecoder('utf-8', { ignoreBOM: true }).decode(new Uint8Array(x.memory.buffer, p + 8, len)) };
}

// Save the model for the next page (a reload or a refresh).
addEventListener('pagehide', () => {
  const x = window.app?.exports;
  if (!x?.keep_save) return;
  let entry;
  try {
    const r = triple(x, x.keep_save());
    entry = { build, ok: r.code === 1, text: r.text };
  } catch (e) {
    entry = { build, ok: false, text: `keep.save crashed (${e.message})` };
  }
  try {
    sessionStorage.setItem(KEY, JSON.stringify(entry));
  } catch {}
});

// The place of the first row in view of each box and the pixels of it above the box (null: at the top).
const anchors = () =>
  boxes().map((el) => {
    const s = window.app?.lazy?.(el);
    return s?.ael ? [s.va, Math.round(-s.atop)] : null;
  });
// Scroll each box back to its anchor (a level 2 swap mounts the view again, a reload the page).
function scrollBack(a, at) {
  boxes().forEach((el, i) => {
    if (!at?.[i]) return;
    a.lazy(el, at[i][0]);
    el.scrollTop += at[i][1];
  });
}
addEventListener('pagehide', () => {
  try {
    sessionStorage.setItem(LAZY, JSON.stringify(anchors()));
  } catch {}
});

// After the mount: the lazy eaches scroll back.
async function restoreLazy() {
  let at = null;
  try {
    at = JSON.parse(sessionStorage.getItem(LAZY) ?? 'null');
    sessionStorage.removeItem(LAZY);
  } catch {}
  const a = at && (await app(4000));
  if (a?.lazy) scrollBack(a, at);
}

// The address of this load, read before the router can write it. Without a trailing slash, as the
// router writes it.
const address = new URL(location.href);
if (address.pathname.length > 1) address.pathname = address.pathname.replace(/\/$/, '');

// A kept model has the route of the build before. With `Model : Routes.Model` the generated `load`
// takes the address (keep.zig `keepAddress`). For any other model, such as a record with
// `Routes.Model` in it, the router hears of the address of this load here, as of a Back or Forward:
// the address wins, and the page state stays only for the same route. Such a model mounts the page of
// the kept route for a moment. This function undoes what that page writes to the address, but not a
// history entry that it adds.
async function arrive() {
  let file;
  for (let k = 0; k < 200 && !file; k++) {
    file = performance.getEntriesByType('resource').find((e) => e.name.endsWith('/router.js'));
    if (!file) await new Promise((r) => setTimeout(r, 5));
  }
  if (!file) return; // no router
  // The app's own import of it is first, so the router listens after one more task.
  await import(file.name);
  await new Promise((r) => setTimeout(r));
  history.replaceState(history.state, '', address);
  dispatchEvent(new PopStateEvent('popstate', { state: history.state }));
}

// After the mount: what became of the saved model, in the terminal and over the page.
async function report() {
  let entry = null;
  try {
    entry = JSON.parse(sessionStorage.getItem(KEY) ?? 'null');
  } catch {}
  if (!entry) return; // the first page: nothing was saved
  const x = (await app(4000))?.exports;
  if (!x?.keep_status) return;
  const s = triple(x, x.keep_status());
  let line;
  if (s.code === 1) {
    line = `kept (${new TextEncoder().encode(entry.text).length} bytes)`;
    sessionStorage.removeItem(TOLD);
  } else {
    const why = nokeep || (s.code === 2 ? s.text : entry.ok ? 'the host did not load it' : entry.text);
    line = `not kept: ${why}; fresh start`;
    // A build with no `keep` says it once; another reason once for each build.
    const cause = nokeep || `${build} ${why}`;
    if (sessionStorage.getItem(TOLD) === cause) return;
    sessionStorage.setItem(TOLD, cause);
    notice(line);
  }
  console.info(`boink dev: ${line}`);
  fetch('/__boink/keep', { method: 'POST', body: line }).catch(() => {});
  if (s.code === 1) arrive();
}

// The page's app (index.html sets window.app when its mount is done). Before that,
// window.app is the element with id "app" (the root), so wait for `exports`.
async function app(tries = 400) {
  for (let k = 0; k < tries && !window.app?.exports; k++) await new Promise((r) => setTimeout(r, 5));
  return window.app?.exports ? window.app : undefined;
}

async function applySpecs(s) {
  if (!s || s.build !== build || s.seq <= seq) return;
  seq = s.seq;
  const a = await app();
  if (!a?.devApply || !a.exports.dev_specs) {
    // Not the dev host (another platform): load the page again, as level 1.
    location.reload();
    return;
  }
  const bytes = new TextEncoder().encode(s.data);
  const at = anchors();
  const ok = a.devApply((x) => {
    const p = x.js_alloc(bytes.length);
    new Uint8Array(x.memory.buffer, p, bytes.length).set(bytes);
    return x.dev_specs(p, bytes.length);
  });
  if (ok) {
    scrollBack(a, at);
    show('');
    console.info(`boink dev: markup ${s.seq} applied with no build (level 2)`);
  } else {
    show('The new markup does not fit the running build. Save the file again after a change of code, or restart boink dev.', 'boink dev: level 2 failed.');
  }
}

// The files of the pages are those of build step `n`.
async function newPages(n) {
  if ((n ?? pages) === pages) return;
  pages = n;
  show('');
  const site = (await app(4000))?.site;
  // pages.js is beside the wasm, and the same module as the app's.
  const wasm = document.querySelector('link[as=fetch][href$=".wasm"]')?.href;
  try {
    if (!site || !wasm || !(await (await import(new URL('pages.js', wasm).href)).fresh(site))) return location.reload();
  } catch {
    return location.reload();
  }
  console.info(`boink dev: pages ${n}: new text, the same app`);
}

events.addEventListener('hello', (e) => {
  const s = JSON.parse(e.data);
  if (s.build !== build) location.reload();
  else {
    if (nokeep === null) {
      nokeep = s.nokeep ?? '';
      report();
      restoreLazy();
    }
    newPages(s.pages);
    show(s.error);
    applySpecs(s.specs);
  }
});
events.addEventListener('reload', (e) => {
  // A new build, or a file of www/ (the same build). The stream starts with `hello`, so this
  // page did not load what the event tells of.
  location.reload();
});
events.addEventListener('fail', (e) => {
  const { text } = JSON.parse(e.data);
  console.error(`boink dev: build failed\n${text}`);
  show(text);
});
events.addEventListener('pages', (e) => newPages(JSON.parse(e.data).pages));
events.addEventListener('specs', (e) => applySpecs(JSON.parse(e.data)));
