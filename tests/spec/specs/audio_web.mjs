// core Audio in a browser, on tests/spec/audio.roc with the layout and the policy of a built site.
// A worklet between the mixer and the output records all samples, so the checks are on what a player
// hears: the pitch, the side, the length, and no jump at a start, a stop or a loop point.
//   node audio_web.mjs <www dir> <app.wasm>
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const media = fileURLToPath(new URL('../../../hostlib/media/testdata/', import.meta.url));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

// A WAV file with `sample(i)`, one channel of 16 bits or of 8.
function wav(rate, frames, bits, sample) {
  const wide = bits / 8;
  const b = Buffer.alloc(44 + frames * wide);
  b.write('RIFF', 0);
  b.writeUInt32LE(b.length - 8, 4);
  b.write('WAVEfmt ', 8);
  b.writeUInt32LE(16, 16);
  b.writeUInt16LE(1, 20);
  b.writeUInt16LE(1, 22);
  b.writeUInt32LE(rate, 24);
  b.writeUInt32LE(rate * wide, 28);
  b.writeUInt16LE(wide, 32);
  b.writeUInt16LE(bits, 34);
  b.write('data', 36);
  b.writeUInt32LE(frames * wide, 40);
  if (sample) for (let i = 0; i < frames; i++) b.writeInt16LE(Math.round(sample(i)), 44 + i * wide);
  return b;
}
const files = Object.fromEntries(['tone.ogg', 'tone.mp3', 'long.ogg'].map((f) => [f, readFileSync(media + f)]));
files['tone.wav'] = wav(44100, 17640, 16, (i) => 16384 * Math.sin((2 * Math.PI * 440 * i) / 44100));
for (const kind of ['ogg', 'mp3', 'wav']) files[`cut.${kind}`] = files[`tone.${kind}`].subarray(0, -50);
files['text.txt'] = Buffer.from('no sound');
// 260 MB and 40 MB of samples. A mixer holds 240 MB.
files['huge.wav'] = wav(48000, 130e6, 8);
files['large.wav'] = wav(48000, 20e6, 16);

// A site has its scripts in files. The recorder is a file too, because the policy has no blob:.
const page_ = readFileSync(path.join(dir, 'index.html'), 'utf8');
const inline = /<script type="module">([\s\S]*)<\/script>/.exec(page_)[1].replaceAll("'./", "'/_boink/");
const policy = "script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; object-src 'none'; base-uri 'none'";
const recorder = `registerProcessor('recorder', class extends AudioWorkletProcessor {
  constructor() { super(); this.n = 0; this.b = new Float32Array(2 * 2400); }
  process([input]) {
    for (let i = 0; i < 128; i++) {
      if (this.n === 2400) { this.port.postMessage([currentFrame, this.b]); this.b = new Float32Array(2 * 2400); this.n = 0; }
      this.b[this.n] = input[0]?.[i] ?? 0;
      this.b[2400 + this.n++] = input[1]?.[i] ?? 0;
    }
    return true;
  }
});`;
// A call of Playwright into the page counts as an act of the player. So the page does the steps before
// the first press alone, and sends what it saw to /told.
const steps = `
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const log = () => document.getElementById('log').textContent;
async function run(id) {
  document.getElementById(id).click();
  while (!log()) await wait(20);
  return log();
}
if (location.search === '?alone') {
  const told = { wrong: await run('wrong'), long: await run('long') };
  await wait(400);
  told.state = await run('show');
  told.context = contexts[0].state;
  told.active = navigator.userActivation.hasBeenActive;
  await fetch('/told', { method: 'POST', body: JSON.stringify(told) });
}`;
const scripts = { '/_boink/boot.js': inline + steps, '/recorder.js': recorder };
let told;
const telling = new Promise((r) => (told = r));
const asked = [];
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  asked.push(p);
  const send = (type, body) => res.writeHead(200, { 'content-type': type, 'cache-control': 'no-store', 'content-security-policy': policy }).end(body);
  if (p === '/') return void send('text/html', page_.replace(/<script type="module">[\s\S]*<\/script>/, '<script type="module" src="/_boink/boot.js"></script>'));
  if (p === '/told') {
    let body = '';
    req.on('data', (d) => (body += d));
    return void req.on('end', () => (res.end(), told(JSON.parse(body))));
  }
  if (scripts[p]) return void send('text/javascript', scripts[p]);
  // audio.js under a name that is not its own file, as in a single web file.
  if (p === '/_boink/inlined') return void send('text/javascript', readFileSync(path.join(dir, 'audio.js')));
  const file = files[p.replace('/assets/', '')];
  if (file) return void send('application/octet-stream', file);
  try {
    if (!/^\/_boink\/[a-z.-]+$/.test(p)) throw new Error('no file');
    send(p.endsWith('.wasm') ? 'application/wasm' : 'text/javascript', readFileSync(p === '/_boink/app.wasm' ? wasm : path.join(dir, p.slice(8))));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));

const browser = await chromium.launch({ env: browserEnv(), args: ['--autoplay-policy=document-user-activation-required'] });
const errors = [];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function open(query = '') {
  const page = await browser.newPage();
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !/favicon|404/.test(m.text()) && errors.push(m.text()));
  await page.addInitScript(() => {
    window.heard = [];
    window.contexts = [];
    const { connect } = AudioNode.prototype;
    AudioNode.prototype.connect = function (to, ...rest) {
      if (!(to instanceof AudioDestinationNode)) return connect.call(this, to, ...rest);
      const ctx = this.context;
      contexts.push(ctx);
      ctx.audioWorklet.addModule('/recorder.js').then(() => {
        if (ctx.state === 'closed') return;
        const r = new AudioWorkletNode(ctx, 'recorder', { outputChannelCount: [2], channelCount: 2, channelCountMode: 'explicit' });
        r.port.onmessage = ({ data }) => heard.push(data);
        connect.call(this, r);
        connect.call(r, to);
        // The context of the last part of the test ends before its recorder is there.
      }, () => {});
    };
  });
  await page.goto(`http://127.0.0.1:${server.address().port}/${query}`);
  if (query) await telling;
  await page.waitForSelector('#show');
  const log = () => page.textContent('#log');
  const t = {
    page,
    // `press`: with the mouse, which a browser takes as an act of the player.
    async run(id, press = true) {
      if (press) await page.click(`#${id}`);
      else await page.evaluate((id) => document.getElementById(id).click(), id);
      await page.waitForFunction(() => document.getElementById('log').textContent !== '', null, { timeout: 60000 });
      return log();
    },
    async state() {
      await page.evaluate(() => document.getElementById('show').click());
      await sleep(50);
      const [status, epoch, clock, latency] = (await log()).split(' ');
      return { status, epoch: +epoch, clock: +clock / 1e9, latency: +latency / 1e9 };
    },
    mark: () => page.evaluate(() => heard.length),
    // The samples from a mark on: { left, right, gaps }, `gaps` the parts that do not follow the one before.
    async since(mark) {
      const { rate, at, text } = await page.evaluate(async (mark) => {
        const parts = heard.slice(mark);
        const all = new Float32Array(parts.length * 4800);
        parts.forEach(([, b], i) => all.set(b, i * 4800));
        const url = await new Promise((done) => {
          const r = new FileReader();
          r.onload = () => done(r.result);
          r.readAsDataURL(new Blob([all]));
        });
        return { rate: contexts[0].sampleRate, at: parts.map(([f]) => f), text: url.slice(url.indexOf(',') + 1) };
      }, mark);
      const bytes = Buffer.from(text, 'base64');
      const all = new Float32Array(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length));
      const side = (s) => Float32Array.from({ length: all.length / 2 }, (_, i) => all[Math.floor(i / 2400) * 4800 + s * 2400 + (i % 2400)]);
      return { rate, left: side(0), right: side(1), gaps: at.filter((f, i) => i && Math.abs(f - at[i - 1] - 2400) > 128).length };
    },
  };
  return t;
}

// ---- measures of samples

const peak = (s) => s.reduce((m, v) => Math.max(m, Math.abs(v)), 0);
// The amplitude of one frequency.
function tone(s, hz, rate) {
  let [a, b] = [0, 0];
  s.forEach((v, i) => ((a += v * Math.cos((2 * Math.PI * hz * i) / rate)), (b += v * Math.sin((2 * Math.PI * hz * i) / rate))));
  return (2 * Math.hypot(a, b)) / s.length;
}
// The part with sound: { from, to } in frames.
const sounding = (s) => ({ from: s.findIndex((v) => Math.abs(v) > 0.002), to: s.findLastIndex((v) => Math.abs(v) > 0.002) + 1 });
// The largest change of the slope between two samples. A jump of the level by d gives about d.
const bend = (s) => s.reduce((m, v, i) => (i > 1 ? Math.max(m, Math.abs(v - 2 * s[i - 1] + s[i - 2])) : m), 0);
const f3 = (x) => x.toFixed(3);

// ---- the page before the first press

let t = await open('?alone');
const first = await telling;
check(!first.active && first.context === 'suspended', `no act of the player yet (${first.context}, ${first.active})`);
check(first.wrong === 'invalid: the buses of the mix are not right', `wrong buses are refused (${first.wrong})`);
check(first.long === 'loop 12000000000 1', `a clip loads before the first press (${first.long})`);
check(/^locked 0 0 \d+$/.test(first.state), `the mixer is locked (${first.state})`);

// ---- a stream, from the press on

await t.page.mouse.click(5, 5);
await t.page.waitForFunction(() => contexts[0].state === 'running', null, { timeout: 10000 });
await sleep(1500);
let s = await t.state();
check(s.status === 'running' && s.epoch === 1, `the press starts the mixer (${JSON.stringify(s)})`);
await t.page.evaluate(() => { const until = performance.now() + 1500; while (performance.now() < until); });
const before = { at: Date.now(), ...(await t.state()) };
await sleep(11500);
const after = { at: Date.now(), ...(await t.state()) };
const drift = after.clock - before.clock - (after.at - before.at) / 1000;
check(Math.abs(drift) < 0.1, `the clock of the mixer keeps time (off by ${f3(drift)} s in 12 s)`);
const moves = await t.page.evaluate(async () => {
  const { fill } = document.getElementById('app')[Symbol.for('boink.services')].ports.get(0x80000001);
  const fixed = new Uint32Array(200);
  const off = [];
  let back = 0;
  for (let i = 0, last = 0; i < 120; i++) {
    const now = (await new Promise(requestAnimationFrame)) * 1e6;
    fixed.set([now % 2 ** 32, now / 2 ** 32], 4);
    fill(fixed);
    const clock = fixed[194] + fixed[195] * 2 ** 32;
    if (clock < last) back++;
    last = clock;
    off.push((clock - now) / 1e6);
  }
  return { back, spread: Math.max(...off) - Math.min(...off) };
});
check(moves.back === 0 && moves.spread < 25, `the clock moves with the frames (${moves.spread.toFixed(1)} ms apart at most, ${moves.back} steps back)`);
check(after.latency > 0 && after.latency < 0.5, `the latency is ${f3(after.latency)} s`);
let h = await t.since(0);
const all = sounding(h.left);
const music = h.left.subarray(all.from + 4800);
check(music.length > 13 * h.rate && h.gaps === 0, `the record has ${f3(music.length / h.rate)} s with no gap`);
let quiet = 0;
let loudest = 0;
for (let i = 0; i + 2400 <= music.length; i += 2400) {
  const a = tone(music.subarray(i, i + 2400), 440, h.rate);
  loudest = Math.max(loudest, a);
  if (a < 0.45) quiet++;
}
check(quiet === 0 && loudest < 0.56, `the stream has 440 Hz in each 50 ms, past its loop point and with a page that hangs for 1.5 s (${quiet} parts are quiet, the loudest is ${f3(loudest)})`);
check(peak(h.right) === 0, `a loop with the pan -1 is on the left only (${f3(peak(h.right))})`);
// The bend of the sine is 0.0017, and libvorbis at its lowest quality adds noise.
check(bend(music) < 0.02, `no jump in the stream (${f3(bend(music))})`);

// ---- a large clip during the music, and the end of a voice

let mark = await t.mark();
let line = await t.run('large');
check(line.startsWith('large.wav 416666666667 1'), `a clip of 40 MB loads (${line})`);
await sleep(1000);
h = await t.since(mark);
quiet = 0;
for (let i = 0; i + 2400 <= h.left.length; i += 2400) if (tone(h.left.subarray(i, i + 2400), 440, h.rate) < 0.4) quiet++;
check(quiet === 0 && h.gaps === 0 && bend(h.left) < 0.02, `the music goes on during the load (${quiet} parts are quiet, ${h.gaps} gaps, bend ${f3(bend(h.left))})`);
mark = await t.mark();
await t.run('end');
await sleep(400);
h = await t.since(mark);
check(bend(h.left) < 0.02 && peak(h.left.subarray(-4800)) === 0, `a stop ends in silence with no jump (${f3(bend(h.left))})`);

// ---- one sound of each format

for (const [id, name, ns, channels, amplitude] of [
  ['ogg', 'tone.ogg', 400000000, 2, [0.5, 0.5]],
  ['mp3', 'tone.mp3', 400000000, 2, [0.5, 0.5]],
  // The pan 1 puts the whole of a clip with one channel on the right side.
  ['wav', 'tone.wav', 400000000, 1, [0, 0.5]],
  // With the pan 0, each side gets the clip at -3 dB.
  ['streamed', 'tone.wav', 400000000, 1, [0.354, 0.354]],
]) {
  mark = await t.mark();
  line = await t.run(id);
  check(line === `${name} ${ns} ${channels}`, `${id}: the clip has its length and channels (${line})`);
  await sleep(900);
  h = await t.since(mark);
  for (const [side, samples, hz] of [['left', h.left, 440], ['right', h.right, channels === 2 ? 660 : 440]]) {
    const want = amplitude[side === 'left' ? 0 : 1];
    if (want === 0) {
      // The cosine of a quarter turn is 4e-8 in an F32.
      check(peak(samples) < 1e-6, `${id}: the ${side} side is silent (${peak(samples)})`);
      continue;
    }
    const { from, to } = sounding(samples);
    const middle = samples.subarray(from + 2400, from + 2400 + 12000);
    const a = tone(middle, hz, h.rate);
    check(Math.abs(a - want) < 0.03 && Math.abs((to - from) / h.rate - 0.4) < 0.01, `${id}: ${hz} Hz on the ${side} side at ${f3(a)} for ${f3((to - from) / h.rate)} s`);
    // The sine starts with a corner of 0.5 * 2 pi 660 / 48000 = 0.043.
    check(bend(samples) < 0.05, `${id}: no jump on the ${side} side (${f3(bend(samples))})`);
  }
}

// ---- a loop in memory, a hidden page, and free!

mark = await t.mark();
await t.run('loop');
await sleep(2500);
h = await t.since(mark);
let from = sounding(h.left).from;
check(bend(h.left.subarray(from + 200)) < 0.003, `a clip in memory loops with no jump (${bend(h.left.subarray(from + 200)).toFixed(4)})`);
const hide = (hidden) => t.page.evaluate((hidden) => {
  Object.defineProperty(document, 'hidden', { get: () => hidden, configurable: true });
  document.dispatchEvent(new Event('visibilitychange'));
}, hidden);
mark = await t.mark();
await hide(true);
await sleep(700);
check((await t.page.evaluate(() => contexts[0].state)) === 'suspended', 'a hidden page suspends the audio');
await hide(false);
await sleep(700);
s = await t.state();
h = await t.since(mark);
check(s.status === 'running' && s.epoch === 1, `a page that is shown again plays on, in the same epoch (${JSON.stringify(s)})`);
check(bend(h.left) < 0.003 && tone(h.left.subarray(-4800), 440, h.rate) > 0.45, `the sound fades out and in with no jump (${bend(h.left).toFixed(4)})`);
mark = await t.mark();
line = await t.run('free');
await sleep(500);
h = await t.since(mark);
check(line === 'freed 7' && bend(h.left) < 0.003 && peak(h.left.subarray(-4800)) === 0, `free! ends the voices of a clip with no jump (${line}, ${bend(h.left).toFixed(4)})`);

// ---- loads that fail

for (const [id, want] of [['cut', 'cut off'], ['cutmp3', 'cut off'], ['cutwav', 'cut off'], ['text', 'not an Ogg'], ['other', 'the mixer is open with other buses'], ['huge', 'memory']]) {
  line = await t.run(id);
  check(line.includes(want), `${id} is refused (${line})`);
}
// 7 clips of 40 MB fit only when free! gives the memory back.
for (let i = 0; i < 7; i++) {
  line = await t.run('large');
  await t.run('free');
  await sleep(700);
  if (!line.startsWith('large.wav 4')) break;
}
check(line.startsWith('large.wav 4'), `free! gives the memory back (${line})`);
check(errors.length === 0, `no error in the console (${errors.join('; ')})`);
await t.page.close();

// ---- the first press of the player is the play itself

t = await open();
line = await t.run('wav');
await sleep(1000);
h = await t.since(0);
const heard = sounding(h.right);
check(Math.abs((heard.to - heard.from) / h.rate - 0.4) < 0.01, `the sound of the first press is heard whole (${f3((heard.to - heard.from) / h.rate)} s, ${line})`);
await t.run('music');
await t.run('loop');
await sleep(300);
check(peak((await t.since(await t.mark().then((n) => n - 2))).right) > 0.4, 'music plays on the right side');
await t.page.evaluate(() => contexts[0].suspend());
await sleep(300);
s = await t.state();
check(s.status === 'locked', `a context that the browser stops is locked (${JSON.stringify(s)})`);
mark = await t.mark();
await t.page.mouse.click(5, 5);
await sleep(1200);
s = await t.state();
h = await t.since(mark);
check(s.status === 'running' && s.epoch === 2 && Math.abs(tone(h.left.subarray(-4800), 440, h.rate) - 0.5) < 0.03, `the next press starts a new epoch, and the loop sounds once (${JSON.stringify(s)}, ${f3(tone(h.left.subarray(-4800), 440, h.rate))})`);
check(peak(h.right.subarray(-4800)) < 1e-6, `the voices of the epoch before are gone (${peak(h.right.subarray(-4800))})`);

// ---- the add-on alone

const alone = await t.page.evaluate(async () => {
  const none = () => Promise.reject(new Error('none'));
  const root = document.createElement('div');
  const end = new AbortController();
  const make = async (url, signal) => (await import(url)).audio(new Map(), '', root, null, signal, none, none);
  const inlined = await (await make('/_boink/inlined', end.signal))(153, 0, '', new Uint8Array(), null, new AbortController());
  const tone = new Uint8Array(await (await fetch('/assets/tone.wav')).arrayBuffer());
  const h = (await import('/_boink/audio.js')).audio(new Map(), '', root, null, end.signal, none, async () => [200, '', tone]);
  const early = await h(154, 4, '0 1 1 raw\t0', new Uint8Array(), null, new AbortController());
  const opened = await h(153, 0, '', new Uint8Array(), null, new AbortController());
  const free = (await h(157, 0, '', new Uint8Array(), null, new AbortController()))[0];
  const again = await h(153, 0, '', new Uint8Array(), null, new AbortController());
  const [, , , clip] = await h(154, 4, '0 1 1 raw\t1', new Uint8Array(), null, new AbortController());
  // The loudest sample on the right side after a play that comes `ms` before the context runs. The
  // app itself is silent there.
  const F = (v) => new Uint32Array(new Float32Array([v]).buffer)[0];
  const pause = (ms) => new Promise((r) => setTimeout(r, ms));
  const playOf = (id) => new Uint8Array(Uint32Array.of(1, 0x00140001, 0, id, 0, 2, 0, 0, 0, F(1), F(1), 0, 0, 0, 0, 0, 128, F(1), 0, 0, 0).buffer);
  const playBefore = async (ms) => {
    const ctx = contexts.at(-1);
    await ctx.suspend();
    await pause(100);
    const from = heard.length;
    h(156, 0x80000001, '', playOf(clip));
    await pause(ms);
    await ctx.resume();
    await pause(600);
    return Math.max(...heard.slice(from).map(([, b]) => b.subarray(2400).reduce((m, v) => Math.max(m, v), 0)));
  };
  const soon = await playBefore(20);
  const late = await playBefore(600);
  // The samples of a clip reach the worklet before the page tells of the clip: they wait for it.
  const { postMessage } = MessagePort.prototype;
  MessagePort.prototype.postMessage = function (m, ...rest) {
    if (m?.clip) setTimeout(() => postMessage.call(this, m, ...rest), 300);
    else postMessage.call(this, m, ...rest);
  };
  const [, , , slow] = await h(154, 4, '0 1 1 raw\t1', new Uint8Array(), null, new AbortController());
  MessagePort.prototype.postMessage = postMessage;
  await pause(500);
  const from = heard.length;
  h(156, 0x80000001, '', playOf(slow));
  await pause(800);
  const ahead = heard.slice(from).reduce((n, [, b]) => n + b.subarray(2400).filter((v) => Math.abs(v) > 0.01).length, 0) / contexts.at(-1).sampleRate;
  const { ports } = root[Symbol.for('boink.services')];
  const had = ports.has(0x80000001);
  end.abort();
  await new Promise((r) => setTimeout(r, 200));
  return { free, soon, late, ahead, inlined, early: early[0], opened, again, had, has: ports.has(0x80000001), state: contexts.at(-1).state };
});
check(alone.inlined[0] === 3, `a single web file has no audio (${alone.inlined})`);
check(alone.free === 3, `a free kind answers 3 after open! (${alone.free})`);
check(alone.early === 3, `load! before open! is refused (${alone.early})`);
check(alone.opened[0] === 200 && alone.opened[3] === 0x80000001 && alone.again[3] === 0x80000001, `open! gives the port, also a second time (${alone.opened[3]})`);
check(alone.soon > 0.4 && alone.late < 1e-6, `a play just before the start is heard, and one of 600 ms before is not (${f3(alone.soon)}, ${f3(alone.late)})`);
check(alone.ahead > 0.38 && alone.ahead < 0.4, `a clip whose samples come before the message of the page plays whole (${f3(alone.ahead)} s of 0.4 s are over 0.01)`);
check(alone.had && !alone.has && alone.state === 'closed', `the end of the app closes the context and the port (${alone.state})`);
check(errors.length === 0, `no error in the console (${errors.join('; ')})`);
await browser.close();
server.close();
server.closeAllConnections();
console.log(fails ? `audio: ${fails} checks failed` : 'audio: all checks passed');
process.exit(fails ? 1 : 0);
