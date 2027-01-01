// tests/rocl/shelf under `boink dev` in headless Chromium: what an edit of a `.rocl` file does to the page.
//   node tests/rocl/shelf.mjs BOINK ROC [PORT]     PW names Playwright (tests/rocl/run.sh)
//
// | Edit of Shelf.rocl | Expected |
// | --- | --- |
// | none | the page has the boxes of the file |
// | another size | one build, and the page has the new size |
// | a size below 0 | the build fails, the message names Shelf.rocl:LINE, and the page keeps its text |
// | the right size again | a good build, and the page follows the next edit |
import { spawn } from 'node:child_process';
import { cpSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const port = process.argv[4] ?? '8956';
const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
// As deep as tests/rocl/shelf, because the headers have relative paths.
const app = path.join(root, '.tmp/rocl/shelf');
rmSync(app, { recursive: true, force: true });
cpSync(path.join(root, 'tests/rocl/shelf'), app, { recursive: true, filter: (p) => !p.includes('.boink') });
const file = path.join(app, 'Shelf.rocl');
const text = readFileSync(file, 'utf8');
const box = 'Thing.box(4)';
if (!text.includes(box)) throw new Error(`Shelf.rocl has no ${box}`);
const save = (size) => writeFileSync(file, text.replace(box, `Thing.box(${size})`));

let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 20))) if (await probe()) return true;
  return false;
};

let log = '';
const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=900', path.join(app, 'app.roc')], { cwd: root });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));
const builds = () => [...log.matchAll(/build \d+ (ok|failed) in/g)].map((m) => m[1]).join(' ');
const browser = await chromium.launch({ env: browserEnv() });
try {
  check(await until(() => builds() === 'ok', 300000), 'the first build');
  const page = await browser.newPage();
  await page.goto(`http://localhost:${port}/`);
  const shelf = () => page.evaluate(() => document.getElementById('shelf')?.textContent ?? '').catch(() => '');
  const shows = (size) => until(async () => (await shelf()).startsWith(`14:0 =${size}, 15:0 front=3, 10:1 lid=1`), 60000);
  check(await shows(4), `the page has the boxes of the file (${await shelf()})`);

  save(7);
  check(await until(() => builds() === 'ok ok', 300000), `another size is one build (${builds()})`);
  check(await shows(7), `the page has the new size (${await shelf()})`);

  save(-7);
  check(await until(() => builds() === 'ok ok failed', 300000), `a size below 0 fails the build (${builds()})`);
  check(/Shelf\.rocl:14:\d+/.test(log) && log.includes('the size of a box is above 0'), 'the message names Shelf.rocl:14');
  check(await shows(7), 'the page keeps its text');

  save(8);
  check(await until(() => builds() === 'ok ok failed ok', 300000), `the repaired file builds (${builds()})`);
  check(await shows(8), `the page has the size of the repaired file (${await shelf()})`);
} finally {
  await browser.close();
  dev.kill('SIGTERM');
}
if (fails) console.log(log);
process.exit(fails ? 1 : 0);
