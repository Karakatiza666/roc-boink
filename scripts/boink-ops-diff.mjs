// The release-ops platform flavor against the release flavor (docs/TEMPLATES_DESIGN.md 5.10):
// the same actions on both builds of each template app, then the DOM and the host
// counters (`app.stats`: DOM ops, write bytes, summed over the passes of the step) must be
// equal after each step. Hole calls
// may only fall: release-ops has the read and write sets of the template (5.11), so it
// skips holes that read no written field. Prints the hole calls of both, summed.
// Usage: node boink-ops-diff.mjs <release url> <release-ops url>. Prints one line per app.
import { browserEnv } from './browser-env.mjs';

// ES modules ignore NODE_PATH: the script gets the Playwright module path from the environment.
const { chromium } = await import(process.env.BOINK_PLAYWRIGHT);

const [relUrl, opsUrl] = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Each pass sets `app.stats.ops` and `app.stats.write` to its own counts (runtime.js `apply`).
// A step can run several passes (the replies of its effects), and their order is a race: in
// stress, `slow` replies after 30 ms from its click and `fx`'s debounce and `nap` after 20 ms
// from theirs, so a page that takes over 10 ms between the clicks gets them in another order.
// So the counters are the step's totals: `count` adds each pass to `__step`, `snap` reads and
// clears it. The DOM after the step does not depend on the order.
const count = (page) => page.evaluate(() => {
  window.__step = { ops: app.stats.ops, write: app.stats.write };
  for (const k of ['ops', 'write']) {
    let v = app.stats[k];
    Object.defineProperty(app.stats, k, { get: () => v, set: (x) => ((v = x), (window.__step[k] += x)) });
  }
});
const snap = (page) => page.evaluate(() => {
  const s = window.__step;
  window.__step = { ops: 0, write: 0 };
  return JSON.stringify([document.body.innerHTML, s.ops, s.write]);
});
const calls = (page) => page.evaluate(() => app.stats.calls);

// Each step is a function of a page; it runs on both pages, then they are compared.
const click = (sel, k = 0) => (p) => p.evaluate(([s, k]) => document.querySelectorAll(s)[k].click(), [sel, k]);
const type = (sel, text) => async (p) => { await p.fill(sel, text); await p.press(sel, 'Enter'); };
const port = (name, v) => (p) => p.evaluate(([n, v]) => app.sendPort(n, v), [name, v]);

// Random clicks with a fixed seed, on buttons and tags that start no effect (timers would
// fire at different times on the two pages), and port messages.
function fuzz(n) {
  let seed = 7;
  const rnd = (m) => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff), seed % m);
  const steps = [];
  for (let i = 0; i < n; i++) {
    const r = rnd(1 << 20);
    steps.push((p) => p.evaluate((r) => {
      const bs = [...document.querySelectorAll('button, b.tag')].filter((b) => !/^(slow|fx|nap)$/.test(b.className));
      bs[r % bs.length].click();
    }, r));
    if (rnd(10) === 0) steps.push(port('ping', 'x'));
  }
  return steps;
}

const apps = {
  todomvc: ['.new-todo', [
    type('.new-todo', 'one'), type('.new-todo', 'two'), type('.new-todo', ' three '),
    click('.toggle', 1), click('a[href="#/active"]'), click('a[href="#/completed"]'), click('a[href="#/"]'),
    click('.toggle-all'), click('.toggle-all'), click('.destroy', 0), click('.toggle', 0), click('.clear-completed'),
  ]],
  jsbench: ['#run', [
    click('#run'), click('a.lbl', 1), click('a.lbl', 3), click('#update'), click('#swaprows'),
    click('#add'), click('a.remove', 2), click('#swaprows'), click('#clear'), click('#run'),
  ]],
  stress: ['#add', [
    ...fuzz(300),
    // Effects and a task, then all their replies, in one step: a snapshot between the
    // clicks could see a reply on one page and not yet on the other.
    async (p) => { for (const c of ['slow', 'fx', 'nap']) await click(`li .${c}`, 0)(p); await sleep(400); },
    click('#clear'),
  ]],
};

const browser = await chromium.launch({ env: browserEnv() });
let bad = 0;
// BOINK_DIFF_APPS: the apps to step (default all); BOINK_DIFF_MAX: `name=calls ...`, the most hole
// calls the release-ops page may make in all (scripts/l3-sets.sh, the W2 gate).
const only = (process.env.BOINK_DIFF_APPS ?? '').split(' ').filter(Boolean);
const most = Object.fromEntries((process.env.BOINK_DIFF_MAX ?? '').split(' ').filter(Boolean).map((kv) => kv.split('=')).map(([k, v]) => [k, Number(v)]));
for (const [name, [ready, steps]] of Object.entries(apps).filter(([n]) => only.length === 0 || only.includes(n))) {
  const pages = [];
  for (const base of [relUrl, opsUrl]) {
    const page = await browser.newPage();
    page.on('pageerror', (e) => console.log(`${name}: page error: ${e.message}`));
    await page.goto(`${base}/${name}/`);
    await page.waitForSelector(ready);
    await count(page);
    pages.push(page);
  }
  let fail = (await snap(pages[0])) !== (await snap(pages[1])) ? 'at load' : null;
  const sum = [0, 0];
  for (let k = 0; k < steps.length && !fail; k++) {
    for (const p of pages) await steps[k](p);
    const [a, b] = [await snap(pages[0]), await snap(pages[1])];
    const [ca, cb] = [await calls(pages[0]), await calls(pages[1])];
    sum[0] += ca;
    sum[1] += cb;
    if (a !== b) fail = `after step ${k + 1}: release ${a.slice(-80)} | release-ops ${b.slice(-80)}`;
    else if (cb > ca) fail = `after step ${k + 1}: release-ops called ${cb} holes, release ${ca}`;
  }
  if (!fail && most[name] !== undefined && sum[1] > most[name]) fail = `release-ops called ${sum[1]} holes in all, the limit is ${most[name]}`;
  console.log(fail ? `FAIL ${name}: ${fail}` : `PASS ${name}: ${steps.length} steps, same DOM and counters; hole calls ${sum[0]} -> ${sum[1]}`);
  if (fail) bad++;
  for (const p of pages) await p.close();
}
await browser.close();
process.exit(bad ? 1 : 0);
