// js-framework-benchmark operations on both hosts, in headless Chromium.
// Joy: platform/tests/apps/jsbench_keyed.roc. Block host: shpadoinkle/examples/jsbench.roc
// (with ?nocheck, so no render law check runs). Each op is timed in the page:
// "script" is the click (host and DOM writes), "total" adds forced style and
// layout. The table gives the median of the runs.
// Correctness: the Joy app has tests/check_jsbench.mjs, the block host app has
// shpadoinkle/tests/e2e/jsbench_test.roc. Here each run only checks the row count.
// Usage (scripts/bench.sh starts the servers): node scripts/bench.mjs <joy url> <shp url>
import { chromium } from '../tools/playwright/node_modules/playwright/index.mjs';

const [joyUrl, shpUrl] = process.argv.slice(2);
const runs = Number(process.env.BENCH_RUNS ?? 10);
const warmup = Number(process.env.BENCH_WARMUP ?? 2);

const rows = 'document.querySelectorAll("tbody > tr").length';
const click = (sel) => `document.querySelector(${JSON.stringify(sel)}).click()`;
const row = (n, link) => `tbody > tr:nth-of-type(${n}) a.${link}`;

// name, setup steps (untimed), timed step, row count after, runs scale
const ops = [
  ['create 1k rows', ['#clear'], '#run', 1000, 1],
  ['replace all 1k rows', ['#clear', '#run'], '#run', 1000, 1],
  ['update every 10th row', ['#clear', '#run'], '#update', 1000, 1],
  ['select row', ['#clear', '#run'], row(2, 'lbl'), 1000, 1],
  ['swap rows', ['#clear', '#run'], '#swaprows', 1000, 1],
  ['remove row', ['#clear', '#run'], row(4, 'remove'), 999, 1],
  ['create 10k rows', ['#clear'], '#runlots', 10000, 0.5],
  ['append 1k rows', ['#clear', '#run'], '#add', 2000, 1],
  ['clear 1k rows', ['#clear', '#run'], '#clear', 0, 1],
];

const median = (xs) => {
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.floor(s.length / 2)];
};

async function host(browser, url) {
  const page = await browser.newPage();
  await page.goto(url);
  await page.waitForFunction(() => document.querySelector('#run') !== null);
  const out = {};
  for (const [name, setup, action, want, scale] of ops) {
    const n = Math.max(3, Math.round(runs * scale));
    const script = [];
    const total = [];
    for (let i = 0; i < warmup + n; i++) {
      for (const s of setup) await page.evaluate(click(s));
      const [s1, t1] = await page.evaluate(`(() => {
        const t0 = performance.now();
        ${click(action)};
        const t1 = performance.now();
        document.body.offsetHeight;
        return [t1 - t0, performance.now() - t0];
      })()`);
      const got = await page.evaluate(rows);
      if (got !== want) throw new Error(`${url} ${name}: ${got} rows, want ${want}`);
      if (i >= warmup) {
        script.push(s1);
        total.push(t1);
      }
    }
    out[name] = { script: median(script), total: median(total) };
  }
  await page.close();
  return out;
}

const browser = await chromium.launch();
const joy = await host(browser, joyUrl);
const shp = await host(browser, shpUrl);
await browser.close();

const f = (x) => x.toFixed(1);
console.log(`| Operation | Joy script | Block script | Joy total | Block total |`);
console.log(`|---|---|---|---|---|`);
for (const [name] of ops) {
  console.log(`| ${name} | ${f(joy[name].script)} | ${f(shp[name].script)} | ${f(joy[name].total)} | ${f(shp[name].total)} |`);
}
console.log(`\nms, median of ${runs} runs (half for 10k rows, at least 3), ${warmup} warmup runs.`);
console.log('script: the click (host and DOM writes). total: script plus forced style and layout.');
