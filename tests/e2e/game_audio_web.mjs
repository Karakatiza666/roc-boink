// The sound of examples/dots of the engine: nothing before the first input of the player, music
// after it, silence in a hidden tab and music again after the return, and then `minutes` of music in
// which the mixer skips no frame. Run by game_run.sh:
//   node game_audio_web.mjs <dist of examples/dots> [minutes]
import path from 'node:path';
import { check, done, open, sleep, tabs, until } from './game_page.mjs';

const [dist, minutes = '0.5'] = process.argv.slice(2);
// Puts a recorder between the mixer and the output, and keeps what the mixer tells the page: the
// frame of the context at which it began (`base`), which changes when it skips frames.
const RECORDER = `registerProcessor('recorder', class extends AudioWorkletProcessor {
  constructor() { super(); this.n = 0; this.max = 0; }
  process([input]) {
    for (let i = 0; i < 128; i++) this.max = Math.max(this.max, Math.abs(input[0]?.[i] ?? 0));
    this.n += 128;
    if (this.n >= 2400) { this.port.postMessage([currentFrame + 128 - this.n, this.n, this.max]); this.n = 0; this.max = 0; }
    return true;
  }
});`;
function listen() {
  window.contexts = [];
  // [first frame, frames, loudest sample] of each part of the output.
  window.parts = [];
  window.bases = [];
  // What a player hears before any input, sampled by the page itself: Playwright gives the page a
  // user activation with each `evaluate`, so the test must not ask meanwhile.
  window.samples = [];
  setInterval(() => window.samples.push({ state: window.contexts[0]?.state ?? 'none', active: navigator.userActivation.hasBeenActive, loud: window.parts.some((p) => p[2] > 0), ready: !!document.getElementById('play') }), 100);
  const Context = window.AudioContext;
  window.AudioContext = class extends Context {
    constructor(...a) {
      super(...a);
      window.contexts.push(this);
    }
  };
  const Node = window.AudioWorkletNode;
  window.AudioWorkletNode = class extends Node {
    constructor(context, name, options) {
      super(context, name, options);
      if (name === 'boink-mixer') this.port.addEventListener('message', ({ data }) => 'base' in data && window.bases.push(data.base));
    }
  };
  const { connect } = AudioNode.prototype;
  AudioNode.prototype.connect = function (to, ...rest) {
    if (!(to instanceof AudioDestinationNode)) return connect.call(this, to, ...rest);
    this.context.audioWorklet.addModule('/recorder.js').then(() => {
      const r = new Node(this.context, 'recorder', { outputChannelCount: [2] });
      r.port.onmessage = ({ data }) => window.parts.push(data);
      connect.call(this, r);
      connect.call(r, to);
    });
  };
}
const TOP = path.resolve(dist);
const files = (name) => (name === '/recorder.js' ? Buffer.from(RECORDER) : path.join(TOP, name.endsWith('/') ? `${name}index.html` : name));
const t = await open(files, { width: 960, height: 540, init: [tabs, listen], // Playwright lets a headless page play with no input. A player's browser does not.
  args: ['--autoplay-policy=document-user-activation-required'], drop: ['--autoplay-policy=no-user-gesture-required'] });
const { page } = t;
const audio = () => page.evaluate(() => ({ state: contexts[0]?.state ?? 'none', count: contexts.length, time: contexts[0]?.currentTime ?? 0, rate: contexts[0]?.sampleRate ?? 0, parts: parts.length, bases: bases.length }));
// The loudest sample since part `from`.
const loudest = (from) => page.evaluate((from) => parts.slice(from).reduce((m, p) => Math.max(m, p[2]), 0), from);

// No call into the page while it loads and waits.
await sleep(8000);
const samples = await page.evaluate(() => window.samples);
const waited = samples.filter((s) => s.ready && s.state !== 'none');
check(waited.length >= 20, `the game loads to its title and has a sound context (${waited.length / 10} s)`);
check(samples.every((s) => !s.active), 'the page has no user activation before the first input');
check(samples.every((s) => s.state !== 'running' && !s.loud), `no sound before the first input (the context was ${[...new Set(samples.map((s) => s.state))]})`);
check(!(await page.evaluate(() => crossOriginIsolated)), 'the page needs no COOP and COEP');
check((await page.evaluate(() => contexts.length)) === 1, 'the game opens one audio context');
let a;
await page.keyboard.press('ShiftLeft');
check(await until(async () => (await audio()).state === 'running' && (await loudest(0)) > 0.01, 5000), 'the first key starts the music');
await sleep(2000);
a = await audio();
const before = await loudest(a.parts - 40);

await page.evaluate(() => setHidden(true));
check(await until(async () => (await audio()).state === 'suspended', 3000), 'a hidden tab suspends the sound');
a = await audio();
await sleep(1500);
let b = await audio();
check(b.time === a.time && b.parts - a.parts <= 1, `and nothing plays there (${(b.time - a.time).toFixed(2)} s)`);
await page.evaluate(() => setHidden(false));
check(await until(async () => (await audio()).state === 'running' && (await loudest(b.parts + 1)) > 0.01, 5000), 'the music plays again after the return');
await sleep(2000);
a = await audio();
const after = await loudest(a.parts - 40);
check(after < before * 1.5 && after > before / 3, `once, not twice over (${before.toFixed(3)} before, ${after.toFixed(3)} after)`);

// ---- the long run

// The mixer sets `base` again after the return.
await sleep(1000);
const from = await audio();
const wall = Date.now();
let quiet = 0;
let worst = 0;
let seen = from.parts;
while (Date.now() - wall < Number(minutes) * 60000) {
  await sleep(1000);
  quiet = (await loudest(seen)) > 0.001 ? 0 : quiet + 1;
  worst = Math.max(worst, quiet);
  seen = (await audio()).parts;
}
const to = await audio();
const real = (Date.now() - wall) / 1000;
const gaps = await page.evaluate(([i, j]) => parts.slice(i, j).filter((p, n, all) => n && p[0] !== all[n - 1][0] + all[n - 1][1]).length, [from.parts, to.parts]);
check(to.state === 'running' && worst <= 2, `${(real / 60).toFixed(1)} minutes of music, silent for ${worst} s at most`);
// By how many frames the base moved at each change. On a busy machine Chromium can give one block
// the `currentFrame` of the block before it: -128, then 128, and the mixer rendered each block. A
// skipped block moves the base and does not move it back.
const moves = await page.evaluate(([i, j]) => bases.slice(i, j).map((b, n) => b - bases[i + n - 1]), [from.bases, to.bases]);
const late = moves.every((m, i) => m === (i % 2 ? 128 : -128)) && moves.length % 2 === 0;
check(late, `the mixer skips no frame (its base moved by ${moves.join(' ') || 'nothing'})`);
check(gaps === 0, `its output has no gap (${gaps} in ${to.parts - from.parts} parts)`);
check(Math.abs(to.time - from.time - real) < 1 + real * 0.01, `the context ran ${(to.time - from.time).toFixed(1)} of ${real.toFixed(1)} s`);
check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();
done();
