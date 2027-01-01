// The page side of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D1 and D2). boink's server (devserve.zig)
// adds it to the page as /__boink/dev.js?build=N; a release page does not have it. It listens to
// /__boink/events:
//   hello  {build, error, specs, nokeep, pages, server}  a page of an older build loads again; else show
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
//   assets {paths}                 files of `assets/` changed, with no new build: assets.js gets
//                                  the paths (`boink:assets`). When no task of the app takes
//                                  them, the page loads again
//   mended {}                      a plugin takes its sources again, after a `fail` of assets: the
//                                  report goes
//   ask    {n, line}               `boink ask` (zig/boink/src/ask.zig): the page sends its answer to
//                                  /__boink/answer?n=N, "1" and the bytes, or "0" and why not
//   css    {path}                  a component stylesheet has a new text: its `<link>` loads it again, with
//                                  no reload of the page
//   server {server}                the app server of a full-stack app is ready (number `server`). The
//                                  502 page that the dev server gives while it starts or restarts has
//                                  `down=N` in the URL of this file; it loads again when the number is
//                                  higher. `hello` has the number too
// In a project of many apps the URL of this file has `app=NAME`: the page listens to the events of
// that app only.
// A page of the app server has `ssr=1` in the URL of this file. When its model is kept, the runtime
// replaces the server's render (no node matches the kept render): this file says so at level info.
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
// A crash of the app goes to the terminal too: `the app crashed: <message>` (once for each message of a
// page load), so that an editor that runs `boink dev --stdio` can show it.
// The overlay and the notice are children of <html>, after <body>, so not in the app's DOM.
const build = Number(new URL(import.meta.url).searchParams.get('build'));
let pages = Number(new URL(import.meta.url).searchParams.get('pages'));
// The server number of the 502 page (null: not that page), and whether the app server wrote the page.
const down = new URL(import.meta.url).searchParams.get('down');
const ssr = new URL(import.meta.url).searchParams.has('ssr');
// The app of a project of many apps ("": the one app). Its events and its saved state are its own.
const appName = new URL(import.meta.url).searchParams.get('app') ?? '';
const events = new EventSource(appName ? `/__boink/events?app=${appName}` : '/__boink/events');
let seq = 0;
const KEY = appName ? `boink-dev-keep:${appName}` : 'boink-dev-keep';
const LAZY = appName ? `boink-dev-lazy:${appName}` : 'boink-dev-lazy';
const TOLD = appName ? `boink-dev-told:${appName}` : 'boink-dev-told';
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
  if (fresh) return sessionStorage.removeItem(KEY);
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
    // The check flavor logs the mismatch of hydration once; here it is expected.
    if (ssr) console.info('boink dev: kept model: the server render is replaced');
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

// The runtime prints the message of a crash, and then starts the app again or ends it. `app` counts both.
const tellCrash = (() => {
  let last = '';
  const told = new Set();
  const { log } = console;
  console.log = (...args) => {
    if (typeof args[0] === 'string' && !args[0].startsWith('boink: ')) last = args[0];
    log.apply(console, args);
  };
  return (text = last) => {
    if (told.has(text)) return;
    told.add(text);
    fetch('/__boink/keep', { method: 'POST', body: `the app crashed: ${text}` }).catch(() => {});
  };
})();
// A package tells the author something with `io.eprint!("boink dev: ..")`: the terminal gets it too.
{
  const { error } = console;
  console.error = (...args) => {
    error.apply(console, args);
    const [line] = args;
    if (typeof line === 'string' && line.startsWith('boink dev: ') && !line.startsWith('boink dev: build failed'))
      fetch('/__boink/keep', { method: 'POST', body: line.slice(11) }).catch(() => {});
  };
}

let restarts = 0;
let failures = 0;
setInterval(() => {
  const a = window.app;
  if (!a?.taskFailures) return;
  if (a.restarts > restarts || (a.fatal && restarts !== Infinity)) tellCrash();
  restarts = a.fatal ? Infinity : a.restarts;
  for (; failures < a.taskFailures.length; failures++) tellCrash(a.taskFailures[failures]);
}, 250);

// `boink ask`. devserve.zig puts two calls of `hold` into game.js: `hold(t, tick)` before each frame gives the time of
// the frame, or -1 when there is none, and `hold()` says whether the loop stands still.
let paused = false;
let steps = 0;
let ran = 0;
// The picture of the frame at which the loop stands still. A frame for it would run a turn of the game.
let still = null;
// The time of the last frame, 0 before the first one, and the `tick` that waits.
let last = 0;
let next = null;
// Run after the next frame, while its canvas has the picture.
let after = [];
// A tape starts with a new game.
let fresh = false;
const FRAME_MS = 1000 / 60;
globalThis[Symbol.for('boink.hold')] = (t, tick) => {
  if (!tick) return paused;
  if (paused && !steps) return (next = tick), -1;
  if (!paused) last = t;
  else (last += FRAME_MS), steps--, ran++;
  queueMicrotask(() => after.splice(0).forEach((f) => f()));
  return last;
};
function wake() {
  const tick = next;
  next = null;
  if (tick) requestAnimationFrame(tick);
}
// After the next frame: true. False when none comes in `ms`, such as in a game that waits for input.
const frame = (ms) => new Promise((done) => (after.push(() => done(true)), setTimeout(done, ms, false)));
// The largest canvas as a PNG, or null. Only right after a frame it surely has the picture.
const shoot = () => {
  const all = [...document.querySelectorAll('canvas')].sort((a, b) => b.width * b.height - a.width * a.height);
  return new Promise((done) => (all[0] ? all[0].toBlob(done) : done(null)));
};

function game() {
  if (!last) throw new Error('the app has drawn no frame of a game');
}
// The model as text, or nothing when no app runs.
async function model() {
  const x = (await app())?.exports;
  return x?.keep_text ? triple(x, x.keep_text()).text : undefined;
}
// A game of `Kit` (rocconstein) that did not load shows its start values. Its record has `status` just before `told`.
const NOT_LOADED = /\bstatus: (?:Loading\(([^)]*)\)|Failed\("((?:[^"\\]|\\.)*)"\)), told: (?:Nothing|View|Net)\b/;
function loaded(text) {
  const [found, part, why] = NOT_LOADED.exec(text ?? '') ?? [];
  if (!found) return text;
  const how = why === undefined ? `the load is at ${Math.round(100 * part)} %` : `the load failed: ${why}`;
  throw new Error(`the game has not loaded: ${how}. Its state has only start values`);
}
const asks = {
  async state() {
    const text = loaded(await model());
    if (text === undefined) throw new Error('the app does not run');
    return text;
  },
  async picture() {
    loaded(await model());
    if (!paused) await frame(500);
    const png = await (paused ? still : shoot());
    if (!png) throw new Error('the page has no canvas with a picture, and a page cannot take a picture of its text');
    return png;
  },
  async pause() {
    game();
    if (!paused) {
      await frame(500);
      paused = true;
      still = shoot();
    }
    return 'the game stands still';
  },
  async go() {
    game();
    paused = false;
    wake();
    return 'the game goes on';
  },
  async step(n) {
    loaded(await model());
    game();
    if (!paused) throw new Error('the game runs: pause it first');
    steps = Number(n);
    ran = 0;
    wake();
    while (steps && (await frame(1000)));
    steps = 0;
    if (ran) still = shoot();
    return `${ran} frames`;
  },
  async tape(what) {
    if (what === 'start') return (fresh = true), 'the game starts again and records';
    const tape = globalThis[Symbol.for('boink.tape')]?.now;
    if (!tape) throw new Error('no tape runs: ask `tape start`');
    return tape.bytes();
  },
};
events.addEventListener('ask', async (e) => {
  const { n, line } = JSON.parse(e.data);
  const [what, arg] = line.split(' ');
  let body;
  try {
    body = ['1', await asks[what](arg)];
  } catch (why) {
    body = ['0', why.message];
  }
  await fetch(`/__boink/answer?n=${n}`, { method: 'POST', body: new Blob(body) }).catch(() => {});
  if (fresh) location.reload();
});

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

// The link of the component stylesheet `path` (below _boink/css/) loads it again. The old link stays
// until the new one is there, so the page has no frame without the styles.
let sheetSeq = 0;
function swapSheet(path) {
  for (const old of document.querySelectorAll('link[rel=stylesheet]')) {
    const url = new URL(old.href);
    if (!url.pathname.endsWith(`/_boink/css/${path}`)) continue;
    url.searchParams.set('v', ++sheetSeq);
    const next = old.cloneNode();
    next.href = url.href;
    next.onload = next.onerror = () => old.remove();
    old.after(next);
  }
}

// The 502 page loads again when the app server is ready after it.
function serverReady(n) {
  if (down !== null && n > Number(down)) location.reload();
}

events.addEventListener('hello', (e) => {
  const s = JSON.parse(e.data);
  serverReady(s.server);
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
events.addEventListener('css', (e) => swapSheet(JSON.parse(e.data).path));
events.addEventListener('server', (e) => serverReady(JSON.parse(e.data).server));
events.addEventListener('pages', (e) => newPages(JSON.parse(e.data).pages));
events.addEventListener('assets', (e) => {
  const { paths } = JSON.parse(e.data);
  console.info(`boink dev: assets changed with no build: ${paths.join(', ')}`);
  if (dispatchEvent(new CustomEvent('boink:assets', { detail: paths, cancelable: true }))) location.reload();
});
events.addEventListener('mended', () => show(''));
events.addEventListener('specs', (e) => applySpecs(JSON.parse(e.data)));
