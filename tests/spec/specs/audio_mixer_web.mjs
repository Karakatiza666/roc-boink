// The wasm build of the mixer and of the decoders, without a browser: the stored samples of
// hostlib/media/mixer_scene.txt, the memory, and the time of 64 voices.
//   node audio_mixer_web.mjs <www dir>
// Exit 1 on a failed check. WRITE=1: write the samples of this build into the scene.
import { readFileSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const media = fileURLToPath(new URL('../../../hostlib/media/', import.meta.url));
const www = path.resolve(process.argv[2]);
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}
const load = (name) => new WebAssembly.Instance(new WebAssembly.Module(readFileSync(path.join(www, name)))).exports;

const words = (list) => new Uint8Array(Uint32Array.from(list, (w) => parseInt(w, 16)).buffer);
function mixerOf(layout) {
  const x = load('audio.mixer.wasm');
  const put = (bytes) => (new Uint8Array(x.memory.buffer).set(bytes, x.scratch(bytes.length)), bytes.length);
  if (x.start(48000, put(layout))) throw new Error('the mixer refused the buses');
  return { x, post: (bytes) => x.post(put(bytes)) };
}
function addClip(x, id, frames, channels, rate, step) {
  const at = x.clip_new(id, frames, channels, rate, 0, frames);
  const samples = new Int16Array(x.memory.buffer, at, frames * channels);
  for (let i = 0; i < samples.length; i++) samples[i] = (((Math.floor(i / channels) * step * ((i % channels) + 1)) % 65536) - 32768) >> 1;
  x.clip_ready(id);
}

const file = path.join(media, 'mixer_scene.txt');
const lines = readFileSync(file, 'utf8').split('\n').filter(Boolean);
const rows = lines.filter((l) => !l.startsWith('#')).map((l) => l.split(' '));
const of = (name) => rows.filter((r) => r[0] === name).map((r) => r.slice(1));
const { x, post } = mixerOf(words(of('layout')[0]));
for (const c of of('clip')) addClip(x, ...c.map(Number));
const before = x.memory.buffer.byteLength;
const posts = of('post');
const got = [];
for (let n = 0; n < 240; n++) {
  for (const [at, ...list] of posts) if (+at === n) post(words(list));
  const out = new Float32Array(x.memory.buffer, x.render(), 256);
  if (n % 5 === 4) got.push([n, ...[0, 43, 86, 127, 128, 171, 214, 255].map((i) => Math.round(out[i] * 32768))]);
}
if (process.env.WRITE) {
  writeFileSync(file, [...lines.filter((l) => !l.startsWith('is ')), ...got.map((g) => `is ${g.join(' ')}`)].join('\n') + '\n');
  console.log('wrote the samples');
} else {
  const want = of('is').map((r) => r.map(Number));
  const far = got.length === want.length ? Math.max(...got.flatMap((g, i) => g.map((v, k) => Math.abs(v - want[i][k])))) : NaN;
  check(far <= 1, `the wasm mixer gives the stored samples (off by ${far} of 32768)`);
  const loud = got.filter((g) => g.slice(1).some((v) => Math.abs(v) > 300)).length;
  check(loud > got.length / 2, `the scene has sound (${loud} of ${got.length} blocks)`);
}
check(x.memory.buffer.byteLength === before, 'render and post do not grow the memory');

{
  const F = (v) => new Uint32Array(new Float32Array([v]).buffer)[0];
  const m = mixerOf(new Uint8Array(0));
  addClip(m.x, 1, 48000, 1, 44100, 601);
  const list = [1];
  for (let v = 1; v <= 64; v++) list.push(0x00140001, v, 1, 0, 1, 0, 0, v * 1000, F(0.1), F(1 + v / 100), F(3000), F(0), F(1), F(100), F(1), 128, F((v % 9) - 4), F(0), F(-2), 0);
  m.post(new Uint8Array(Uint32Array.from(list).buffer));
  const times = [];
  for (let n = 0; n < 6000; n++) {
    const from = performance.now();
    m.x.render();
    times.push(performance.now() - from);
  }
  times.sort((a, b) => a - b);
  const share = (times[3000] / (128 / 48)) * 100;
  check(m.x.voices() === 64, `64 voices play (${m.x.voices()})`);
  check(share < 15, `a block of 64 voices takes ${share.toFixed(1)} % of its time (median, load average ${os.loadavg()[0].toFixed(0)})`);
}

{
  const d = load('audio.decode.wasm');
  const memory = (bytes) => {
    const at = d.bytes_new(bytes.length);
    new Uint8Array(d.memory.buffer).set(bytes, at);
    return at;
  };
  for (const [name, channels, rate, frames] of [['tone.ogg', 2, 44100, 17640], ['tone.mp3', 2, 48000, 19200], ['low.mp3', 1, 22050, 8820]]) {
    const bytes = readFileSync(path.join(media, 'testdata', name));
    const h = d.start(memory(bytes), bytes.length);
    let n = 0;
    let worst = 0;
    for (let k; (k = d.decode_next(h, 4096)) > 0; n += k) {
      const samples = new Int16Array(d.memory.buffer, d.samples(), k * channels);
      samples.forEach((s, i) => {
        const hz = i % channels ? 660 : 440;
        worst = Math.max(worst, Math.abs(s / 32768 - 0.5 * Math.sin((2 * Math.PI * hz * (n + Math.floor(i / channels))) / rate)));
      });
    }
    check(d.channels(h) === channels && d.rate(h) === rate && n === frames && worst < 0.03, `${name}: ${n} frames, off by ${worst.toFixed(3)}`);
    const cut = bytes.subarray(0, bytes.length - 100);
    check(d.start(memory(cut), cut.length) === 0 && d.error_status() === 9, `${name}, cut: status ${d.error_status()}`);
  }
}
process.exit(fails ? 1 : 0);
