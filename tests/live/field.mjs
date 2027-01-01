// tests/live/field under `boink dev` in headless Chromium: the running game takes a changed map.
//   node tests/live/field.mjs BOINK ROC [PORT]     PW names Playwright (tests/live/run.sh)
// GPU=hw takes the graphics card, for the times.
//
// The map has 512 m on each side. The page has as text the percent of the pace in the map, in the grid and in the mesh at
// three points, and the picture of the ground is read from the GPU.
//
// | Change of Field.rocl | Expected |
// | --- | --- |
// | a point of the wood | no build. The picture, the grid and the mesh have the new outline, and the walker goes on |
// | the whole wood goes away and comes back | the meadow shows, and then the same picture as before |
// | another depth of the pond | no build. The bed, the water and the pace in the water change, and the old depth gives the old picture |
// | the pond goes 24 m to the west | the same, with the old bed filled |
// | an outline that crosses itself | no build. The last good map stays, and a report on the page names the line |
// | the outline is right again | no build, and the report goes |
// | many changes, one after the other | the last one shows, the same picture as after a new load of the page |
// | all changes so far | the ground stays in the picture with all of its fine tiles |
// | the pointer over the wood, two clicks | `Survey` says the pace and the layer, and draws |
//
// The times from the save to the picture, and the longest time between two frames, go to stdout.
import { spawn } from 'node:child_process';
import { cpSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { loadavg } from 'node:os';
import path from 'node:path';
import { present } from '../e2e/gpu_present.mjs';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const port = process.argv[4] ?? '8958';
const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
// As deep as tests/live/field, because the headers have relative paths.
const app = path.join(root, '.tmp/live/field');
rmSync(app, { recursive: true, force: true });
cpSync(path.join(root, 'tests/live/field'), app, { recursive: true, filter: (p) => !p.includes('.boink') });
const map = path.join(app, 'Field.rocl');
const first = readFileSync(map, 'utf8');
const WOOD = '[(236, 236), (276, 236), (276, 276), (236, 276)]';
const POND = '[(316, 200), (350, 204), (348, 240), (314, 238)]';
const WEST = '[(292, 200), (326, 204), (324, 240), (290, 238)]';
const save = (outline, pond = POND, depth = 3) => {
  // In one step, as the IDE does: a file with half of the text needs a build.
  const next = `${map}.boink-tmp-field`;
  writeFileSync(next, first.replace(WOOD, outline).replace(POND, pond).replace('depth: 3', `depth: ${depth}`));
  renameSync(next, map);
  return Date.now();
};

let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
  return ok;
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(5)) if (await probe().catch(() => false)) return true;
  return false;
};

// A frame waits for the GPU, as with a real display. Without this, the software GPU gets more and more frames behind,
// and a read of the picture never ends.
function paced() {
  const [submit, request] = [GPUQueue.prototype.submit, window.requestAnimationFrame.bind(window)];
  let queue = null;
  GPUQueue.prototype.submit = function (...a) {
    queue = this;
    return submit.apply(this, a);
  };
  // One pixel in the middle of each picture: `turns` has the time of each change between wood and meadow. `moves`
  // has the time of each other colour at the place `spot` of the picture.
  let reads = false;
  window.frames = 0;
  window.turns = [];
  window.moves = [];
  window.spot = [0.5, 0.5];
  const look = async () => {
    const at = document.querySelector('canvas')?.boinkContext;
    if (reads || !at?.t) return;
    reads = true;
    const { device } = at.c;
    const b = device.createBuffer({ size: 512, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const e = device.createCommandEncoder();
    e.copyTextureToBuffer({ texture: at.t, origin: [at.t.width >> 1, at.t.height >> 1] }, { buffer: b, bytesPerRow: 256 }, [1, 1]);
    const [u, v] = window.spot;
    e.copyTextureToBuffer({ texture: at.t, origin: [Math.floor(at.t.width * u), Math.floor(at.t.height * v)] }, { buffer: b, offset: 256, bytesPerRow: 256 }, [1, 1]);
    device.queue.submit([e.finish()]);
    await b.mapAsync(GPUMapMode.READ);
    const p = new Uint8Array(b.getMappedRange());
    const dark = p[0] + p[1] + p[2] > 60 && p[0] + p[1] + p[2] < 300;
    const colour = p[256] + p[257] + p[258];
    b.destroy();
    if (Math.abs((window.moves.at(-1)?.colour ?? -99) - colour) > 4) window.moves.push({ colour, at: Date.now() });
    if (window.turns.at(-1)?.dark !== dark) window.turns.push({ dark, at: Date.now() });
    reads = false;
  };
  const frame = (f) => (t) => {
    f(t);
    window.frames++;
    look();
  };
  window.requestAnimationFrame = (f) => void (queue ? queue.onSubmittedWorkDone() : Promise.resolve()).then(() => request(frame(f)));
}

let log = '';
const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=900', path.join(app, 'app.roc')], { cwd: root });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));
const builds = () => [...log.matchAll(/build (\d+) (ok|failed) in (\d+) ms/g)].length;
const card = process.env.GPU === 'hw' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : [];
const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu', ...card], env: browserEnv() });
try {
  if (!(await until(async () => builds() === 1, 600000))) throw new Error('no build');
  const page = await browser.newPage({ viewport: { width: 700, height: 500 } });
  page.on('console', (m) => (log += `page: ${m.text()}\n`));
  await page.addInitScript(present);
  await page.addInitScript(paced);
  await page.goto(`http://localhost:${port}/`);
  const seen = async () => {
    const text = (await page.evaluate(() => document.getElementById('status')?.textContent)) ?? '';
    const [, state, fault, steps, x, middle, west, house, pond, bank, rest, fine, said] = /^(.*?) fault=(.*) steps=(\d+) x=(\S+) middle=(\S+) west=(\S+) house=(\S+) pond=(\S+) bank=(\S+) rest=(\S+) fine=(\d+) said=(.*)$/s.exec(text) ?? [];
    return { text, state, fault, steps: Number(steps), x: Number(x), middle, west, house, pond, bank, rest, fine: Number(fine), said };
  };
  // The page tells its state before its first frame.
  const drawn = async () => (await seen()).state === 'ready' && (await page.evaluate(() => window.boinkFrames?.length > 0));
  // The RGB of the ground in the middle.
  const pixels = async () => (await page.evaluate(() => window.boinkPresented([[0.5, 0.5]])))[0].slice(0, 3);
  const dark = (p) => p[0] + p[1] + p[2] > 60 && p[0] + p[1] + p[2] < 300;
  const picture = async () => (await page.evaluate(() => window.boinkPixels())).hex;
  // The picture when the page has the state `there` and all tiles of it. It counts frames and no time, because a frame
  // can take long. After `rest`, the tiles of the picture need at most 16 frames (6 levels of 64 tiles, 24 in a frame).
  const rests = async (there = () => true) => {
    const whole = async () => {
      const s = await seen();
      return s.state === 'ready' && s.rest === 'yes' && there(s);
    };
    if (!(await until(whole, 60000))) check(false, `the page comes to rest: ${(await seen()).text}`);
    const from = await page.evaluate(() => window.frames);
    if (!(await until(() => page.evaluate((n) => window.frames >= n, from + 20), 60000))) check(false, '20 frames more');
    return picture();
  };

  const ready = await until(async () => (await drawn()) && dark(await pixels()), 120000);
  check(ready, `the wood is in the middle: ${(await seen()).text} ${await pixels()}`);
  const start = await seen();
  console.log(`field: ${await page.evaluate(async () => { const { vendor, architecture, description } = (await navigator.gpu.requestAdapter()).info; return `${vendor} ${architecture} ${description}`; })}`);
  check(start.middle === '60/60/60' && start.west === '100/100/100' && start.house.endsWith('/0'), 'the map, the grid and the mesh agree, and the house stops');
  const old = await rests();
  // The fewest fine tiles of the ground that a turn has from now on.
  await page.evaluate(() => {
    const status = document.getElementById('status');
    const fine = () => Number(/ fine=(\d+)/.exec(status.textContent)[1]);
    window.fine = [fine(), fine()];
    new MutationObserver(() => (window.fine[1] = Math.min(window.fine[1], fine()))).observe(status, { childList: true, characterData: true, subtree: true });
  });
  await page.evaluate(() => (window.same = true));
  const goes = async (what) => check(builds() === 1 && (await page.evaluate(() => window.same === true)), `${what}: no build, the same page`);
  const gaps = () =>
    page.evaluate(() => {
      const f = window.boinkFrames.splice(0);
      return Math.max(0, ...f.slice(1).map((t, i) => t - f[i]));
    });
  const own = () => [...log.matchAll(/values with no build in (\d+) ms/g)].at(-1)?.[1];

  // A point goes 24 m to the west, and the wood with it.
  await gaps();
  let saved = save('[(212, 236), (276, 236), (276, 276), (212, 276)]');
  check(await until(async () => (await seen()).west === '60/60/60', 30000), 'two points of the wood go west: the map, the grid and the mesh have it');
  console.log(`field: the speed ${Date.now() - saved} ms after the save, ${own()} ms of it in boink dev, load ${loadavg()[0].toFixed(0)}`);
  const wide = await rests();
  check(wide !== old, 'and the picture');
  await goes('two points of the wood');
  const later = await seen();
  check(later.steps > start.steps && later.house.endsWith('/0'), `the walker goes on, and the house stays: ${later.text}`);

  const times = [];
  const AWAY = '[(136, 136), (176, 136), (176, 176), (136, 176)]';
  for (let i = 0; i < 6; i++) {
    const away = i % 2 === 0;
    saved = save(away ? AWAY : WOOD);
    const turned = async () => (await page.evaluate(() => window.turns.at(-1))).dark !== away;
    const ok = await until(turned, 30000);
    times.push((await page.evaluate(() => window.turns.at(-1).at)) - saved);
    if (!ok) check(false, `the picture after change ${i}`);
    // The triangles come last, in many frames.
    await until(async () => (await seen()).middle === (away ? '100/100/100' : '60/60/60'), 30000);
    if (i === 0) await gaps();
    await sleep(300);
  }
  check(times.length === 6, 'the wood goes away and comes back in the picture');
  await goes('six moves of the wood');
  console.log(`field: ${times.join(', ')} ms from the save to the picture, load ${loadavg()[0].toFixed(0)}, the longest time between two frames ${(await gaps()).toFixed(0)} ms`);
  check((await rests((s) => s.middle === '60/60/60')) === old, 'the same picture as at the start');

  // The ground: `pond` and `bank` are the depth of the water in cm and the pace in the grid, in the pond and 12 m west of its outline.
  check((await seen()).pond === '300/0' && (await seen()).bank === '0/100', `the pond is deep, and its bank is dry: ${(await seen()).text}`);
  // Their places in the picture, where 1 m is 3.08 pixels and x goes to the left.
  const place = (x, z) => [0.5 - ((x - 256) * 3.08) / 640, 0.5 - ((z - 256) * 3.03) / 360];
  const SPOTS = { pond: place(332, 220), bank: place(303, 220) };
  for (const [what, spot, other, there] of [
    ['another depth', 'pond', [WOOD, POND, 0.6], (s) => s.pond === '60/40' && s.bank === '0/100'],
    ['the pond goes west', 'bank', [WOOD, WEST, 3], (s) => s.bank === '300/0'],
  ]) {
    await page.evaluate((at) => void ((window.spot = at), (window.moves = [])), SPOTS[spot]);
    await sleep(500);
    const waits = [];
    let longest = 0;
    for (let i = 0; i < 6; i++) {
      const away = i % 2 === 0;
      await page.evaluate(() => window.moves.splice(0, window.moves.length - 1));
      await gaps();
      saved = save(...(away ? other : [WOOD]));
      const ok = await until(async () => (await page.evaluate(() => window.moves.length)) > 1, 30000);
      if (!ok) check(false, `${what}: the picture after change ${i}`);
      // Before `rests`, which reads the whole picture and makes long frames itself.
      await sleep(300);
      if (i > 0) longest = Math.max(longest, await gaps());
      // The tiles come one after the other: the last change of the pixel counts.
      const now = await rests(away ? there : (s) => s.pond === '300/0' && s.bank === '0/100');
      waits.push((await page.evaluate(() => window.moves.at(-1).at)) - saved);
      const s = await seen();
      if (away) {
        if (i === 0) check(there(s) && now !== old, `${what}: the water, the pace and the picture: ${s.text}`);
      } else if (i === 1) check(s.pond === '300/0' && s.bank === '0/100' && now === old, `${what}, and back: ${s.text}`);
    }
    console.log(`field: ${what}: ${waits.join(', ')} ms from the save to the picture, load ${loadavg()[0].toFixed(0)}, the longest time between two frames ${longest.toFixed(0)} ms`);
    await goes(what);
  }

  save('[(236, 236), (276, 276), (276, 236), (236, 276)]');
  const report = () => page.evaluate(() => document.getElementById('boink-dev-overlay')?.textContent ?? '');
  check(await until(async () => /Field\.rocl:9: .*crosses itself/s.test(await report()), 30000), `a wrong outline: ${await report()}`);
  check((await seen()).middle === '60/60/60' && (await rests()) === old, 'the last good map stays');
  save(WOOD);
  check(await until(async () => (await report()) === '', 30000), 'the outline is right again, and the report goes');
  await goes('a wrong and a right outline');

  for (let i = 0; i < 20; i++) {
    save(`[(${200 + i}, 230), (${270 + i}, ${240 + i}), (276, 280), (${230 - i}, 276)]`);
    await sleep(40);
  }
  save('[(214, 236), (262, 240), (276, 276), (232, 270)]', POND, 2);
  check(await until(async () => /^60/.test((await seen()).middle) && (await seen()).west === '100/100/100' && (await seen()).pond === '200/0', 30000), 'after many changes the last one counts');
  await goes('many changes');
  const last = await rests();
  const [whole, least] = await page.evaluate(() => window.fine);
  check(whole > 50 && least === whole, `the ground stays whole in all changes: ${least} of ${whole} fine tiles`);
  const state = await seen();
  await page.reload();
  await until(drawn, 60000);
  check((await rests()) === last, 'the same picture as after a new load');
  const fresh = await seen();
  check(fresh.middle === state.middle && fresh.west === state.west && fresh.house === state.house && fresh.pond === state.pond && fresh.pond === '200/0', 'and the same speeds');

  await page.mouse.move(8 + 320, 8 + 180);
  check(await until(async () => /60 % of the full speed \| areas: wood 60 % gives the speed/.test((await seen()).said), 10000), `the ground under the pointer: ${(await seen()).said}`);
  const plain = await rests();
  check(plain !== last, 'the triangles and the sentence are in the picture');
  await page.mouse.click(8 + 220, 8 + 180);
  await page.mouse.click(8 + 460, 8 + 100);
  await page.mouse.move(8 + 320, 8 + 180);
  check((await rests()) !== plain, 'and the way between two clicks');
  if (process.env.SHOT) await page.evaluate(() => window.boinkPixels()).then((p) => writeFileSync(process.env.SHOT, `${p.width} ${p.height}\n${p.hex}`));
} catch (e) {
  check(false, `${e}`);
} finally {
  await browser.close();
  dev.kill('SIGTERM');
}
if (fails) console.log(log);
process.exit(fails ? 1 : 0);
