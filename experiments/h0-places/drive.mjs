// H0 driver: loads one synthetic app (gen.py) on the check host, clicks the 100 writes of
// its script.json and reads `app.stats.calls` (holes and keys holes of the last update)
// after each one. With the probe host of run.sh it also reads `h0_probe` (read paths).
// Usage: node drive.mjs <base url> <app> <script.json>. Prints one JSON line.
import { readFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.BOINK_PLAYWRIGHT);
const [base, name, scriptPath] = process.argv.slice(2);
const meta = JSON.parse(readFileSync(scriptPath, 'utf8'));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => { if (m.type() === 'error' && errors.length < 20) errors.push('console: ' + m.text()); });
const t0 = Date.now();
await page.goto(`${base}/${name}/`);
try {
  await page.waitForFunction(() => window.app && window.app.exports && document.querySelector('button.f'), null, { timeout: Number(process.env.H0_LOAD_MS ?? 600000) });
} catch (e) {
  const state = await page.evaluate(() => ({ app: !!window.app, exports: !!(window.app && window.app.exports), buttons: document.querySelectorAll('button').length, body: document.body.innerHTML.slice(0, 300) })).catch((x) => String(x));
  console.log(JSON.stringify({ app: name, fail: 'load', ms: Date.now() - t0, state, errors }));
  await browser.close();
  process.exit(1);
}
const loadMs = Date.now() - t0;
const loadCalls = await page.evaluate(() => app.stats.calls);
const per = [];
for (const s of meta.steps) {
  const calls = await page.evaluate(([sel, k]) => {
    const bs = document.querySelectorAll(sel);
    if (!bs[k]) return `missing ${sel}[${k}] of ${bs.length}`;
    bs[k].click();
    return app.stats.calls;
  }, [s.sel, s.k]);
  if (typeof calls === 'string') errors.push(`step ${per.length}: ${calls}`);
  per.push(calls);
}
const out = await page.evaluate(() => {
  const x = app.exports;
  const r = {
    law: app.law ? (app.promises.length > 0 ? 'promises: ' + app.promises.slice(0, 3).join(' | ') : app.law.fails === 0 ? 'ok ' + app.law.checks : JSON.stringify(app.law.first)) : null,
  };
  if (x.h0_probe) r.probe = { readPaths: x.h0_probe(0), bit63: x.h0_probe(1), nread: x.h0_probe(2), kept: x.h0_probe(3), writesAll: x.h0_probe(4), ops: x.h0_probe(5), opsUsed: x.h0_probe(6), rootHoles: x.h0_probe(7), rootHtml: x.h0_probe(8) };
  return r;
});
console.log(JSON.stringify({ app: name, loadMs, loadCalls, per, ...out, errors }));
await browser.close();
