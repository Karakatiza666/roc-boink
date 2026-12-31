// `boink ask` to the game of Dial.roc under `boink dev`.
//   node tests/ask/ask.mjs BOINK ROC web|blitz|dvui [PORT]     PW names Playwright for `web`, the others need Xvfb
//   node tests/ask/ask.mjs BOINK ROC android SERIAL            a phone that is awake and unlocked, or an emulator
//
// | Ask | Expected |
// | --- | --- |
// | with no `boink dev` | exit code 1 |
// | `state` and `state PATH` | the model, or the part of it |
// | `state --limit=300` | an outline of at most 300 bytes |
// | `pause` | the state and the picture stay the same |
// | `step` | exit code 3 with a question. With its id, once: that many frames of 1/60 s, and the next picture |
// | `picture` | a PNG with the colour of the last frame |
// | `go` | the ticks go on |
// | `tape start`, `tape save` | web: a tape of the new game. The others say that they have none |
// On a phone each ask is a question first.
import { present } from '../e2e/gpu_present.mjs';
import { spawn, spawnSync } from 'node:child_process';
import { cpSync, existsSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { inflateSync } from 'node:zlib';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const host = process.argv[4];
const port = process.argv[5] ?? '8971';
// As deep as tests/ask, because the headers have relative paths.
const dir = path.join(root, `.tmp/ask-${host}`);
rmSync(dir, { recursive: true, force: true });
cpSync(path.join(root, 'tests/ask'), dir, { recursive: true, filter: (p) => path.basename(p) !== '.boink' });
const file = path.join(dir, host === 'web' ? 'app.roc' : `${host}.roc`);
// The platform with the GPU host (run.sh).
const staged = path.join(root, 'zig-out/dvui-ask-platform');
// Beside the app, because `boink dev` watches its folder.
const png = `${dir}.png`;

let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${host}: ${what}`);
  if (!ok) fails++;
};
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 100))) if (await probe()) return true;
  return false;
};
const phone = host === 'android';
const raw = (...words) => {
  const r = spawnSync(boink, ['ask', `--host=${host}`, ...words.filter((w) => w.startsWith('--')), file, ...words.filter((w) => !w.startsWith('--'))], { cwd: root, encoding: 'utf8', timeout: 30000 });
  return { code: r.status, out: r.stdout, err: r.stderr };
};
const idOf = (r) => /yes id: (\w+)/.exec(r.out)?.[1] ?? '';
// With the yes of the person.
const ask = (...words) => {
  const r = raw(...words);
  return r.code === 3 ? raw(`--yes=${idOf(r)}`, ...words) : r;
};
const ticks = () => Number(ask('state', 'game.ticks').out);
const ns = () => Number(ask('state', 'game.ns').out);

// The RGB in the middle of the largest area of one of the two colours of the game, as a letter.
function colour() {
  const b = readFileSync(png);
  if (b.readUInt32BE(0) !== 0x89504e47) return 'no PNG';
  const [w, h, kind] = [b.readUInt32BE(16), b.readUInt32BE(20), b[25]];
  const n = { 2: 3, 6: 4 }[kind];
  const parts = [];
  for (let at = 8; at < b.length; at += 12 + b.readUInt32BE(at)) if (b.toString('latin1', at + 4, at + 8) === 'IDAT') parts.push(b.subarray(at + 8, at + 8 + b.readUInt32BE(at)));
  const rows = inflateSync(Buffer.concat(parts));
  const size = w * n;
  const count = { red: 0, blue: 0 };
  let before = Buffer.alloc(size);
  for (let y = 0; y < h; y++) {
    const how = rows[y * (size + 1)];
    const row = Buffer.from(rows.subarray(y * (size + 1) + 1, (y + 1) * (size + 1)));
    for (let i = 0; i < size; i++) {
      const [l, u, c] = [i < n ? 0 : row[i - n], before[i], i < n ? 0 : before[i - n]];
      const p = l + u - c;
      const [pl, pu, pc] = [Math.abs(p - l), Math.abs(p - u), Math.abs(p - c)];
      row[i] += [0, l, u, (l + u) >> 1, pl <= pu && pl <= pc ? l : pu <= pc ? u : c][how];
    }
    for (let i = 0; i < size; i += n) {
      if (row[i] > 240 && row[i + 1] < 15 && row[i + 2] < 15) count.red++;
      if (row[i] < 15 && row[i + 1] < 15 && row[i + 2] > 240) count.blue++;
    }
    before = row;
  }
  const [most, least] = count.red > count.blue ? ['red', 'blue'] : ['blue', 'red'];
  return count[most] > 10000 && !count[least] ? most : `red ${count.red}, blue ${count.blue} of ${w}x${h}`;
}
const picture = () => {
  rmSync(png, { force: true });
  const r = ask('picture', png);
  return r.code === 0 && existsSync(png) ? colour() : r.err.trim();
};

// The headless browser shows no WebGPU canvas without the graphics card (tests/e2e/gpu_present.mjs), so there `toBlob`
// gives the last texture. The copy is submitted in the call.
function blob() {
  const real = HTMLCanvasElement.prototype.toBlob;
  HTMLCanvasElement.prototype.toBlob = function (done) {
    if (!this.boinkContext) return real.call(this, done);
    const bgra = this.boinkContext.c.format.startsWith('bgra');
    window.boinkPixels().then(({ width, height, hex }) => {
      const px = Uint8ClampedArray.from({ length: hex.length / 2 }, (_, i) => parseInt(hex.substr(2 * (bgra && i % 4 !== 1 && i % 4 !== 3 ? i ^ 2 : i), 2), 16));
      const c = Object.assign(document.createElement('canvas'), { width, height });
      c.getContext('2d').putImageData(new ImageData(px, width, height), 0, 0);
      real.call(c, done);
    });
  };
}

let log = '';
let browser;
let display;
const env = { ...process.env };
if (host === 'blitz' || host === 'dvui') {
  const n = 200 + (process.pid % 700);
  display = spawn('Xvfb', [`:${n}`, '-screen', '0', '1024x768x24', '-nolisten', 'tcp'], { stdio: 'ignore' });
  await until(() => existsSync(`/tmp/.X11-unix/X${n}`), 10000);
  for (const name of ['WAYLAND_DISPLAY', 'WAYLAND_SOCKET', 'XDG_SESSION_TYPE', 'SDL_VIDEODRIVER']) delete env[name];
  Object.assign(env, { DISPLAY: `:${n}`, SDL_VIDEO_DRIVER: 'x11', BOINK_GPU_FALLBACK: '1', BOINK_WGPU_LIB: path.join(staged, 'gpu/x64glibc/libwgpu_native.so'), VK_ICD_FILENAMES: env.VK_ICD_FILENAMES ?? '/usr/share/vulkan/icd.d/lvp_icd.json' });
}
check(raw('state').code === 1, 'with no `boink dev` nothing answers');
const flags = { web: [`--port=${port}`], blitz: ['--host=blitz', '--no-host-build'], dvui: ['--host=dvui', '--replace-dep', path.join(root, 'platforms/dvui/main.roc'), path.join(staged, 'gpu.roc')], android: ['--host=android', `--device=${port}`] }[host];
const dev = spawn(boink, ['dev', `--roc=${roc}`, ...flags, '--max-seconds=900', file], { cwd: root, env });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));

try {
  if (!(await until(() => /build 1 (ok|failed)|failed \(build 1\)/.test(log) || dev.exitCode !== null, 850000)) || !log.includes('build 1 ok')) throw new Error('no first build');
  if (host === 'web') {
    const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
    const { chromium } = await import(process.env.PW);
    const card = process.env.GPU === 'hw' ? ['--use-angle=vulkan', '--enable-features=Vulkan', '--ignore-gpu-blocklist'] : [];
    browser = await chromium.launch({ env: browserEnv(), args: ['--enable-unsafe-webgpu', ...card] });
    const page = await browser.newPage();
    if (!card.length) {
      await page.addInitScript(present);
      await page.addInitScript(blob);
    }
    page.on('console', (m) => (log += `page: ${m.text()}\n`));
    await page.goto(`http://localhost:${port}/`);
  }
  if (phone) await until(() => log.includes('started build 1'), 600000);
  if (host === 'blitz' || host === 'dvui') await until(() => log.includes('started build 1'), 60000);
  await until(() => ticks() > 0 || log.includes('build 1 ended'), 60000);
  if (log.includes('build 1 ended')) throw new Error('the app ended');
  check(ticks() > 0, `the game runs: ${ask('state', 'game.ticks').out} ${ask('state', 'game.fault').out}`);

  if (phone) {
    const first = raw('state', 'game.ticks');
    check(first.code === 3 && first.out.includes('on the phone?'), `an ask to a phone is a question first: ${first.out.split('\n')[0]}`);
  }
  const whole = ask('state').out;
  check(whole.includes('man 40') && whole.includes('ticks'), 'the whole state');
  check(ask('state', 'game.men[1].hp').out.trim() === '2', `a part of the state: ${ask('state', 'game.men[1]').out.trim()}`);
  const gone = ask('state', 'game.women');
  check(gone.code === 1 && gone.err.includes('women'), `a part that is not there: ${gone.err.trim()}`);
  const short = ask('--limit=300', 'state').out;
  check(short.length <= 301 && short.includes('game'), `an outline of ${short.length} bytes`);

  const early = ask('step');
  check(early.code === 1 && early.err.includes('pause it first'), 'no step while the game runs');
  check(ask('pause').code === 0, 'pause');
  const [t, at] = [ticks(), ns()];
  await new Promise((r) => setTimeout(r, 500));
  check(ticks() === t, `the game stands still at tick ${t}`);
  // The last picture is of the tick before or of this one: `out` runs after `step`.
  const colours = ['red', 'blue'];
  const first = picture();
  check(first === colours[t % 2] && picture() === first && ticks() === t, `the picture of tick ${t}: ${first}`);

  const asked = raw('step', '3');
  check(asked.code === 3 && asked.out.startsWith('Run 3 frames of') && ticks() === t, `a step is a question first: ${asked.out.split('\n')[0]}`);
  check(raw(`--yes=${idOf(asked)}`, 'step', '4').code === 3 && raw('--yes', 'step', '3').code !== 0, 'the yes is for these words, and it has an id');
  const again = raw('step', '3');
  const done = raw(`--yes=${idOf(again)}`, 'step', '3');
  check(done.code === 0 && done.out.includes('3 frames') && ticks() === t + 3, `three frames: ${done.out.trim()}${done.err.trim()}, tick ${ticks()}`);
  check(Math.abs(ns() - at - 5e7) < 2e6, `they are 1/60 s each: ${ns() - at} ns`);
  check(raw(`--yes=${idOf(again)}`, 'step', '3').code === 3 && ticks() === t + 3, 'a yes counts once');
  check(picture() === colours[(t + 3) % 2], `the picture after them: ${picture()}`);
  check(ask('step', '121').code === 1, 'no 121 frames');
  check(ask('go').code === 0 && (await until(() => ticks() > t + 10, 10000)), 'go');
  check(colours.includes(picture()), `a picture while it runs: ${picture()}`);

  const tape = `${dir}.tape`;
  rmSync(tape, { force: true });
  if (host === 'web') {
    const before = ticks();
    check(raw('tape', 'start').code === 3 && raw('tape', 'save', tape).code === 1, 'a tape is a question first');
    check(ask('tape', 'start').code === 0 && (await until(() => ticks() > 0, 20000)) && ticks() < before, 'the game starts again');
    check(await until(() => ask('tape', 'save', tape).code === 0 && statSync(tape).size > 100, 10000), `a tape of ${existsSync(tape) ? statSync(tape).size : 0} bytes`);
  } else check(ask('tape', 'start').err.includes('only the web host'), 'no tape here');
} catch (e) {
  check(false, e.stack);
} finally {
  await browser?.close();
  dev.kill('SIGTERM');
  if (dev.exitCode === null) await new Promise((r) => dev.on('exit', r));
  display?.kill();
  writeFileSync(`${dir}.log`, log);
  // Not there after a build that failed.
  if (phone) spawnSync('/opt/android-sdk/platform-tools/adb', ['-s', port, 'uninstall', 'dev.boink.host']);
}
check(raw('state').code === 1, 'and after `boink dev` nothing answers');
if (fails) console.log(`The log: ${dir}.log`);
process.exit(fails ? 1 : 0);
