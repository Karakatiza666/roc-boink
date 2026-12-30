// tests/rocl/yard under `boink dev` in headless Chromium with WebGPU (SwiftShader).
//   node tests/rocl/yard.mjs BOINK ROC [PORT]     PW names Playwright (tests/rocl/run.sh)
//
// | Check | Expected |
// | --- | --- |
// | the page | the level is drawn: the middle of the picture is the grey floor |
// | the colour of the floor changes in Yard.rocl | one build, and the picture has the new colour |
// | the size of a wall in Yard.rocl is negative | the build fails, the message names Yard.rocl:LINE, and the page keeps its picture |
// | the size is right again | the picture is back with the new colour |
// The times of the second row go to stdout. SwiftShader draws on the CPU, so a GPU is faster.
import { spawn } from 'node:child_process';
import { cpSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const port = process.argv[4] ?? '8956';
const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
const { present } = await import(path.join(root, 'tests/e2e/gpu_present.mjs'));
const { chromium } = await import(process.env.PW);
// As deep as tests/rocl/yard, because the headers have relative paths.
const app = path.join(root, '.tmp/rocl/yard');
rmSync(app, { recursive: true, force: true });
cpSync(path.join(root, 'tests/rocl/yard'), app, { recursive: true, filter: (p) => !p.includes('.boink') });
const level = path.join(app, 'Yard.rocl');
const floor = 'Thing.wall(12, 0.5, 12).at(0, -0.5, 0)';
const text = readFileSync(level, 'utf8');
if (!text.includes(floor)) throw new Error(`Yard.rocl has no ${floor}`);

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
const builds = () => [...log.matchAll(/build (\d+) (ok|failed) in (\d+) ms/g)].map((m) => ({ n: Number(m[1]), ok: m[2] === 'ok', ms: Number(m[3]) }));
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
try {
  check(await until(() => builds().length === 1, 600000), 'the first build');
  const page = await browser.newPage({ viewport: { width: 700, height: 480 } });
  await page.addInitScript(present);
  await page.goto(`http://localhost:${port}/`);
  const status = () => page.evaluate(() => document.getElementById('status')?.textContent).catch(() => '');
  const middle = () => page.evaluate(async () => (await window.boinkPresented([[0.5, 0.5]]))[0]).catch(() => [0, 0, 0]);
  // The stand-in canvas takes frames faster than SwiftShader draws them. The next page waits for all
  // of them, so this page asks for no more, and the read of a pixel waits for the last one.
  const quiet = async () => {
    await page.evaluate(() => {
      window.old = true;
      window.requestAnimationFrame = () => 0;
    });
    await middle();
  };
  // The format of the canvas is BGRA or RGBA, and both colours are plain in each.
  const grey = ([a, b, c]) => a > 60 && Math.max(a, b, c) - Math.min(a, b, c) < 60;
  const green = ([a, b, c]) => b > 90 && a < b / 2 && c < b / 2;
  check(await until(async () => (await status()) === 'ready', 60000), `the game is ready (${await status()})`);
  check(await until(async () => grey(await middle()), 60000), `the floor is in the middle of the picture (${await middle()})`);
  if (process.env.SHOT) writeFileSync(process.env.SHOT, JSON.stringify(await page.evaluate(() => window.boinkPixels())));

  const painted = text.replace(floor, `${floor}.paint(0xFF20_C020)`);
  await quiet();
  const saved = Date.now();
  const since = () => Date.now() - saved;
  writeFileSync(level, painted);
  await until(() => builds().length === 2, 300000);
  const built = since();
  // The new page has no `old`. Its first frame is the first texture that it asks for.
  const drawn = () => page.evaluate(() => !window.old && window.boinkFrames?.length > 0).catch(() => false);
  await until(drawn, 300000);
  const frame = since();
  check(await until(async () => green(await middle()), 300000), `the picture has the new colour of Yard.rocl (${await middle()})`);
  const all = since();
  const last = builds().at(-1);
  check(builds().length === 2 && last.ok, `one build (${JSON.stringify(builds())})`);
  console.log(`yard: after the save, the build ends at ${built} ms (${last.ms} ms of it in boink build), the first frame starts at ${frame} ms, and its pixels are read at ${all} ms`);

  await quiet();
  writeFileSync(level, painted.replace('Thing.wall(1.2, 0.5, 0.9)', 'Thing.wall(1.2, -0.5, 0.9)'));
  check(await until(() => builds().length === 3, 300000) && !builds()[2].ok && /Yard\.rocl:18:\d+/.test(log), 'a wrong size is an error at Yard.rocl:18');
  check(green(await middle()), 'the page keeps its picture');
  writeFileSync(level, painted);
  check(await until(() => builds().some((b) => b.n === 4 && b.ok), 300000), 'the repaired file builds');
  check((await until(drawn, 60000)) && (await until(async () => green(await middle()), 60000)), 'its picture');
} finally {
  await browser.close();
  dev.kill('SIGTERM');
}
if (fails) console.log(log);
process.exit(fails ? 1 : 0);
