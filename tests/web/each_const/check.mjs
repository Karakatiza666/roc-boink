// usage: node check.mjs <dist-dir>. Serves the built site, loads it in headless Chromium, checks the lists of Page.boink.
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import { createRequire } from 'node:module';
const require = createRequire(path.resolve(import.meta.dirname, '../../../tools/playwright/') + '/');
const { chromium } = require('playwright');
const dir = path.resolve(process.argv[2]);
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.css': 'text/css' };
const srv = http.createServer((q, r) => {
  let p = decodeURIComponent(q.url.split('?')[0]); if (p.endsWith('/')) p += 'index.html';
  const f = path.join(dir, p);
  fs.readFile(f, (e, d) => { if (e) { r.writeHead(404); r.end(); } else { r.writeHead(200, { 'content-type': types[path.extname(f)] || 'application/octet-stream' }); r.end(d); } });
}).listen(0);
const b = await chromium.launch({ headless: true });
const pg = await b.newPage();
const errs = [];
pg.on('pageerror', e => errs.push('pageerror: ' + e.message));
pg.on('console', m => { if (m.type() === 'error') errs.push('console: ' + m.text()); });
await pg.goto(`http://127.0.0.1:${srv.address().port}/`);
await pg.waitForTimeout(2500);
const want = { keyed: 'a|b', indexed: 'a0|b1', lazy: 'a|b', dict: 'k1=v1|k2=v2', set: 's1|s2', mod: 'm1|m2' };
let bad = errs.length;
for (const [id, w] of Object.entries(want)) {
  const t = await pg.$eval('#' + id, e => [...e.children].map(c => c.textContent).filter(x => x).join('|')).catch(() => 'MISSING');
  if (t !== w) { bad++; console.log(`FAIL ${id}: ${t} (want ${w})`); } else console.log(`PASS ${id}`);
}
for (const e of errs) console.log('FAIL ' + e);
await b.close(); srv.close();
process.exit(bad ? 1 : 0);
