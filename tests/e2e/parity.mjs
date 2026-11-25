// The web half of the animation parity check (docs/ANIMATION_DESIGN.md 8.2, step A3w).
// It runs the shared harness scripts tests/parity/anim/anim_*.txt (the desktop harness's step
// language) against the web build of tests/parity/anim/anim_web.roc in headless Chromium,
// with a virtual animation clock, and fails on the first difference of any script. A line
// "web: <step>" is a step for this host only (the desktop harness skips it).
//
//   node tests/e2e/parity.mjs <anim.wasm> [script.txt...]
//
// Env: BOINK_PLAYWRIGHT (Playwright's index.mjs), PLAYWRIGHT_BROWSERS_PATH, PARITY_LIMIT_MS
// (time limit of the whole run, default 240000). scripts/parity-web.sh builds and runs it.
//
// The media scripts (docs/COLOR_SCHEME_DESIGN.md 8, tests/parity/media/media_*.txt) run the
// same way against examples/scheme.roc: `scheme light|dark` and `motion reduce|no-preference`
// emulate the preference (real `change` events); `expect subs N` checks app.subs();
// `web: resub` replays, in one update, an UNSUB and a SUB of the colour scheme subscription's
// id twice: the engine never gives an id again (a handle has a generation), so only this
// step reaches the `mounted` check of runtime.js for an entry replaced under the same id.
//
// The dialog scripts (docs/ANIMATION_DESIGN.md 8, step A4; tests/parity/dialog/dialog_*.txt)
// run against tests/parity/dialog/dialog_web.roc: a `show` part with `Html.transition(Anim.css)`;
// `expect count SEL N` is the number of elements that match (the leaving nodes stay until
// their outro ended), `expect attr SEL NAME "V"` and `expect noattr SEL NAME` read an
// attribute (the phase attributes of the host).
//
// The nest scripts (A5 follow-up, docs/ANIMATION_DESIGN.md 8.4.4; tests/parity/nest/nest_*.txt)
// run against nest_web.roc. `wait N` is N ms of real time (a task runs), then `advance N`, as
// the desktop harness does.
//
// The builtin scripts (step A7, docs/ANIMATION_DESIGN.md 8.5; tests/parity/builtin/builtin_*.txt)
// run against builtin_web.roc: `expect keyframes N` is the number of built-in specs the host
// registered (`app.keyframes()`; one per spec text, not one per play).
//
// The flip scripts (step A8, docs/ANIMATION_DESIGN.md 8.6; tests/parity/flip/flip_*.txt) run
// against flip_web.roc: `expect rect SEL X Y W H` is the element's border box
// (`getBoundingClientRect`, to 0.5 px), as on the desktop.
//
// The frame scripts (step A9, docs/ANIMATION_DESIGN.md 8.7; tests/parity/frame/frame_*.txt) run
// against frame_web.roc. The page's requestAnimationFrame is the virtual clock's: its callbacks
// run only at an `advance` (one frame for each, after the seek; `advance 0` is a frame at the same
// time), with the virtual time as the time stamp, so a frame handler gets the exact time.
// `expect calls N` is the number of hole calls of the last update (`app.stats.calls`), `expect
// frames N` the number of frame callbacks run since the start; `expect animating` is also true
// while a frame callback is pending.
//
// The test serves its three files itself (Playwright routing, no port): its own page
// (no page style, as the desktop window has none, so scroll offsets match), runtime.js
// and the wasm.
import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const limit = Number(process.env.PARITY_LIMIT_MS ?? 240000);
setTimeout(() => {
  console.error(`parity: time limit of ${limit} ms reached`);
  process.exit(2);
}, limit).unref();

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');
const { chromium } = await import(process.env.BOINK_PLAYWRIGHT ?? join(root, 'tools/playwright/node_modules/playwright/index.mjs'));
const [wasm, ...args] = process.argv.slice(2);
if (!wasm) {
  console.error('usage: node tests/e2e/parity.mjs <anim.wasm> [script.txt...]');
  process.exit(2);
}
const scripts = args.length ? args : ['clock', 'motion', 'starting', 'events', 'mix', 'timing'].map((n) => join(root, 'tests/parity/anim', `anim_${n}.txt`));

const page0 = `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8" /><title>anim</title></head>
<body><div id="app"></div><script type="module">
  import { mount } from './runtime.js';
  window.app = await mount({ wasm: './app.wasm', root: document.getElementById('app'), flags: '', check: true });
  window.__ready = true;
</script></body></html>`;
const files = {
  '/': async () => [page0, 'text/html'],
  '/runtime.js': async () => [await readFile(join(root, 'platforms/web/www/runtime.js')), 'text/javascript'],
  '/app.wasm': async () => [await readFile(wasm), 'application/wasm'],
};
const EVENTS = ['transitionrun', 'transitionstart', 'transitionend', 'transitioncancel', 'animationstart', 'animationend', 'animationiteration', 'animationcancel'];

// The virtual clock (8.2.1): `page.clock` does not move CSS animations, so each animation is
// paused when first seen and seeked to (vt - its start); past its end it gets finish(), so
// the browser's own end handling (events, fill) applies.
const clockJs = `(() => {
  const EV = ${JSON.stringify(EVENTS)};
  const C = window.__a3w = { vt: 0, start: new Map(), raw: [] };
  const id = (n) => n && n.id ? '#' + n.id : n && n.localName ? n.localName : String(n);
  for (const t of EV) document.addEventListener(t, (e) => {
    C.raw.push(C.vt + ':' + t + ':' + id(e.target) + (e.pseudoElement || '') + ':' + (e.propertyName || e.animationName || ''));
  }, true);
  C.sync = () => { for (const a of document.getAnimations()) if (!C.start.has(a)) { C.start.set(a, C.vt); a.pause(); a.currentTime = 0; } };
  C.seek = () => {
    for (const [a, s] of C.start) {
      if (a.playState === 'idle' || a.playState === 'finished') { if (a.playState === 'idle') C.start.delete(a); continue; }
      const t = C.vt - s, end = a.effect ? a.effect.getComputedTiming().endTime : 0;
      if (t >= end) a.finish(); else a.currentTime = t;
    }
  };
  // The frame clock (A9): the callbacks asked for before a frame run in it, in order.
  const raf = new Map();
  let rafId = 0;
  C.frames = 0;
  window.requestAnimationFrame = (f) => { raf.set(++rafId, f); return rafId; };
  window.cancelAnimationFrame = (id) => { raf.delete(id); };
  C.frame = () => { const fs = [...raf.values()]; raf.clear(); for (const f of fs) { C.frames++; f(C.vt); } };
  C.advance = (ms) => { C.sync(); C.vt += ms; C.seek(); C.frame(); };
  C.animating = () => raf.size > 0 || document.getAnimations().some((a) => a.playState !== 'finished');
  C.count = (sel, subtree) => document.querySelector(sel).getAnimations({ subtree }).length;
})();`;

// The exports the runtime gets are a copy, so `resub` can give it an op list of its own; the
// copy logs each fire as [block, index, data].
const resubJs = `(() => {
  const inst = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...a) => {
    const r = await inst.apply(WebAssembly, a);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const real = r.exports, x = { ...real }, R = window.__resub = { fires: [], ops: null };
    const dec = new TextDecoder();
    x.fire = (b, i, p, l) => { R.fires.push([b, i, dec.decode(new Uint8Array(real.memory.buffer, p, l))]); return real.fire(b, i, p, l); };
    x.cmd_ptr = () => (R.ops ? R.ops[0] : real.cmd_ptr());
    x.cmd_len = () => { if (!R.ops) return real.cmd_len(); const n = R.ops[1]; R.ops = null; return n; };
    R.run = (app, kind) => {
      const f = R.fires.findLast((f) => ['light', 'dark'].includes(f[2]));
      if (!f) return 'no scheme fire';
      const arg = new TextEncoder().encode('prefers-color-scheme\\ndark\\nlight');
      const ptr = real.memory.grow(1) * 65536, k = ptr + 4096;
      new Uint8Array(real.memory.buffer, k, 5).set(new TextEncoder().encode('media'));
      const padded = new Uint8Array(Math.ceil(arg.length / 4) * 4);
      padded.set(arg);
      // SUB block index, kind (a string at k), arg (inline: its length, then its words).
      const sub = [10, f[0], f[1], 0, k, 5, arg.length, ...new Uint32Array(padded.buffer)];
      const w = [11, f[0], f[1], ...sub, 11, f[0], f[1], ...sub];
      new Uint32Array(real.memory.buffer, ptr, w.length).set(w);
      app.devApply(() => { R.ops = [ptr, w.length]; return true; });
      return 'ok';
    };
    return { exports: x };
  };
})();`;

const frames = (page, n = 3) => page.evaluate((n) => new Promise((ok) => { let k = 0; const f = () => (++k >= n ? ok() : setTimeout(f, 16)); f(); }), n);

async function settleScroll(page) {
  let last = -1;
  for (let i = 0; i < 100; i++) {
    await page.waitForTimeout(30);
    const y = await page.evaluate(() => scrollY);
    if (y === last) return;
    last = y;
  }
}

async function runScript(browser, path) {
  const name = path.split('/').pop().replace('.txt', '');
  const ctx = await browser.newContext({ viewport: { width: 200, height: 300 }, reducedMotion: 'no-preference', colorScheme: 'light' });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await page.route('http://parity.test/**', async (r) => {
    const f = files[new URL(r.request().url()).pathname];
    if (!f) return r.fulfill({ status: 404 });
    const [body, contentType] = await f();
    r.fulfill({ status: 200, contentType, body });
  });
  await page.clock.install({ time: 0 });
  await page.addInitScript(clockJs);
  await page.addInitScript(resubJs);
  await page.goto('http://parity.test/');
  await page.waitForFunction(() => window.__ready === true, null, { timeout: 30000 });
  await page.evaluate(() => window.__a3w.sync());
  const out = [];
  let bad = 0;
  const advance = async (ms) => {
    await page.evaluate((ms) => window.__a3w.advance(ms), ms);
    await page.clock.runFor(ms);
    await frames(page);
  };
  const check = async (step) => {
    let m;
    if ((m = /^expect css (\S+) (\S+) "(.*)"$/.exec(step))) {
      const got = await page.evaluate(([s, p]) => { const el = document.querySelector(s); return el ? getComputedStyle(el).getPropertyValue(p) : 'NO ELEMENT'; }, [m[1], m[2]]);
      return { want: m[3], got };
    }
    if ((m = /^expect text (\S+) "(.*)"$/.exec(step))) return { want: m[2], got: await page.locator(m[1]).textContent() };
    // Web only: one entry of a ", "-joined log (the event data format of 8.2.4).
    if ((m = /^expect entry (\S+) "(.*)"$/.exec(step))) {
      const text = await page.locator(m[1]).textContent();
      return { want: m[2], got: text.split(', ').includes(m[2]) ? m[2] : `no such entry in "${text}"` };
    }
    if ((m = /^expect animating (true|false)$/.exec(step))) return { want: m[1], got: String(await page.evaluate(() => window.__a3w.animating())) };
    if ((m = /^expect animations (\S+) (\d+)( subtree)?$/.exec(step))) return { want: m[2], got: String(await page.evaluate(([s, sub]) => window.__a3w.count(s, sub), [m[1], !!m[3]])) };
    if ((m = /^expect rect (\S+) (-?[\d.]+) (-?[\d.]+) (-?[\d.]+) (-?[\d.]+)$/.exec(step))) {
      const want = m.slice(2, 6).map(Number);
      const got = await page.evaluate((s) => { const el = document.querySelector(s); if (!el) return null; const r = el.getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }, m[1]);
      if (!got) return { want: m.slice(2, 6).join(' '), got: 'NO ELEMENT' };
      return { want: m.slice(2, 6).join(' '), got: got.every((v, k) => Math.abs(v - want[k]) <= 0.5) ? m.slice(2, 6).join(' ') : got.map((v) => +v.toFixed(1)).join(' ') };
    }
    if ((m = /^expect scroll viewport (\d+) (\d+)$/.exec(step))) return { want: `${m[1]} ${m[2]}`, got: await page.evaluate(() => `${Math.round(scrollX)} ${Math.round(scrollY)}`) };
    if ((m = /^expect keyframes (\d+)$/.exec(step))) return { want: m[1], got: String(await page.evaluate(() => app.keyframes())) };
    if ((m = /^expect subs (\d+)$/.exec(step))) return { want: m[1], got: String(await page.evaluate(() => app.subs())) };
    if ((m = /^expect calls (\d+)$/.exec(step))) return { want: m[1], got: String(await page.evaluate(() => app.stats.calls)) };
    if ((m = /^expect frames (\d+)$/.exec(step))) return { want: m[1], got: String(await page.evaluate(() => window.__a3w.frames)) };
    if ((m = /^expect count (\S+) (\d+)$/.exec(step))) return { want: m[2], got: String(await page.evaluate((s) => document.querySelectorAll(s).length, m[1])) };
    if ((m = /^expect attr (\S+) (\S+) "(.*)"$/.exec(step))) return { want: m[3], got: String(await page.evaluate(([s, a]) => document.querySelector(s)?.getAttribute(a), [m[1], m[2]])) };
    if ((m = /^expect noattr (\S+) (\S+)$/.exec(step))) return { want: 'none', got: await page.evaluate(([s, a]) => { const el = document.querySelector(s); return !el ? 'NO ELEMENT' : el.hasAttribute(a) ? `"${el.getAttribute(a)}"` : 'none'; }, [m[1], m[2]]) };
    if (step === 'expect law') return { want: 'ok', got: await page.evaluate(() => (app.promises.length ? 'promises: ' + app.promises.join(' | ') : app.law.fails === 0 ? 'ok' : JSON.stringify(app.law.first))) };
    return null;
  };
  for (const raw of (await readFile(path, 'utf8')).split('\n')) {
    let step = raw.trim();
    if (step.startsWith('web: ')) step = step.slice(5).trim();
    if (step === '' || step.startsWith('#') || step.startsWith('size ')) continue;
    out.push(`> ${step}`);
    let m;
    if ((m = /^advance (\d+)$/.exec(step))) { await advance(Number(m[1])); continue; }
    // As the desktop harness: real time for a task, then the animation clock.
    if ((m = /^wait (\d+)$/.exec(step))) { await page.waitForTimeout(Number(m[1])); await advance(Number(m[1])); continue; }
    if ((m = /^click (\S+)$/.exec(step))) {
      await page.locator(m[1]).click();
      await page.evaluate(() => window.__a3w.sync());
      if (m[1] === '#jump') await settleScroll(page);
      await frames(page);
      continue;
    }
    // As the desktop harness: type text into an element (it gets the focus), press a key on the focused element.
    if ((m = /^type (\S+) "(.*)"$/.exec(step))) {
      await page.locator(m[1]).pressSequentially(m[2]);
      await page.evaluate(() => window.__a3w.sync());
      await frames(page);
      continue;
    }
    if ((m = /^key (\S+)$/.exec(step))) {
      await page.keyboard.press(m[1]);
      await page.evaluate(() => window.__a3w.sync());
      await frames(page);
      continue;
    }
    if ((m = /^motion (reduce|no-preference)$/.exec(step))) { await page.emulateMedia({ reducedMotion: m[1] }); await frames(page); continue; }
    if ((m = /^scheme (light|dark)$/.exec(step))) { await page.emulateMedia({ colorScheme: m[1] }); await frames(page); continue; }
    if (step === 'resub') {
      const r = await page.evaluate(() => window.__resub.run(app));
      if (r !== 'ok') { bad++; out.push(`  FAIL resub: ${r}`); }
      await frames(page);
      continue;
    }
    if ((m = /^wheel (\S+) (-?\d+)$/.exec(step))) {
      const box = await page.locator(m[1]).boundingBox();
      await page.mouse.move(Math.min(box.x + 10, 190), Math.max(Math.min(box.y + 10, 290), 10));
      await page.mouse.wheel(0, Number(m[2]));
      await settleScroll(page);
      await frames(page);
      continue;
    }
    let r;
    if ((m = /^until (\d+) (expect .*)$/.exec(step))) {
      for (let t = 0; t <= Number(m[1]); t += 16) {
        r = await check(m[2]);
        if (!r || r.want === r.got) break;
        await advance(16);
      }
    } else {
      r = await check(step);
    }
    if (!r) { bad++; out.push('  FAIL: a step the web runner does not know'); continue; }
    if (r.want === r.got) out.push(`  ok ${JSON.stringify(r.got)}`);
    else { bad++; out.push(`  FAIL want ${JSON.stringify(r.want)} got ${JSON.stringify(r.got)}`); }
  }
  const events = await page.evaluate(() => window.__a3w.raw);
  await ctx.close();
  if (errors.length) { bad++; out.push(`  FAIL page errors: ${errors.join(' | ')}`); }
  return { name, out, events, bad };
}

const browser = await chromium.launch({ headless: true });
let fails = 0;
try {
  for (const s of scripts) {
    const r = await runScript(browser, s);
    console.log(`=== ${r.name}: ${r.bad === 0 ? 'ok' : `${r.bad} failed`}`);
    if (r.bad || process.env.PARITY_VERBOSE) {
      for (const l of r.out) console.log(l);
      console.log('  events (vt:kind:target:name):', r.events.join(' | '));
    }
    fails += r.bad;
  }
} finally {
  await browser.close();
}
console.log(fails === 0 ? 'parity web: all scripts passed' : `parity web: ${fails} check(s) failed`);
process.exit(fails === 0 ? 0 : 1);
