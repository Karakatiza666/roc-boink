// The shared vectors frame_time.txt and frame_route.txt against the frame loop of the web, which is
// the reference: platforms/web/www/game.js runs in Node with a fake display, clock and app.
//   node tests/unit/frame_vectors_web.mjs [GAME_JS]            compare, exit 1 on a difference
//   node tests/unit/frame_vectors_web.mjs [GAME_JS] --update   write what game.js gives
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const args = process.argv.slice(2);
const update = args.includes('--update');
const gameJs = args.find((a) => !a.startsWith('--')) ?? 'platforms/web/www/game.js';
const { game } = await import(pathToFileURL(gameJs));

let clockMs = 0;
let frameRequest = null;
globalThis.devicePixelRatio = 1;
globalThis.requestAnimationFrame = (f) => (frameRequest = f);
performance.now = () => clockMs;

const settle = () => new Promise((r) => setImmediate(r));
const POST = 0x0601;
// A list with one post to port 1. Its answer starts an arrival turn.
const ASK = [1, POST | (5 << 16), 1, 0, 0, 0];

// A frame loop with no surface. `list(turn)` gives the words of the command list of a turn.
async function startLoop(list) {
  const memory = new WebAssembly.Memory({ initial: 2 });
  let top = 64;
  const alloc = (n) => {
    const at = top;
    top += Math.ceil(n / 8) * 8;
    return at;
  };
  const u32 = (at, n) => new Uint32Array(memory.buffer, at, n);
  const loop = { turns: [], posts: [], answers: [], mail: [], gpu: false };
  const instance = {
    memory,
    js_alloc: alloc,
    frame(at) {
      const result = alloc(20);
      // The name of the surface, and whether an update ran since the last turn.
      if (at === 0) return result;
      if (at === 1) return 1;
      const [fixedAt, , , , , , mailAt, mailBytes] = u32(at, 10);
      loop.mail = [...u32(mailAt, mailBytes / 4)];
      const w = [...u32(fixedAt, 14)];
      const wide = (i) => w[i] + w[i + 1] * 2 ** 32;
      loop.turns.push({ frame: wide(2), turn: w[13], now: wide(4), present: wide(6), gap: wide(8) });
      const words = list(w[13]);
      const commands = alloc(4 * words.length);
      u32(commands, words.length).set(words);
      u32(result, 5).set([commands, 4 * words.length, 1, 1, 0]);
      return result;
    },
  };
  const hostPort = (port) => ({ post: (bytes) => loop.posts.push([port, '-', [...bytes]]) });
  const services = {
    ports: { size: 1, get: hostPort, values: () => [] },
    post(port, bytes) {
      loop.posts.push([port, null, [...bytes]]);
      return new Promise((answer) => loop.answers.push(answer));
    },
  };
  const env = {
    h: new Map(),
    names: new Map(),
    root: { [Symbol.for('boink.services')]: services },
    errors: { n: 0, listeners: [] },
    addon: () => Promise.reject(new Error('no add-on')),
    device: () => ((loop.gpu = true), Promise.resolve([3, 'no GPU'])),
    lost: () => '',
  };
  await game(0, instance, (f) => f(), () => {}, null, env);
  // One turn at `ns` on the clock of the display.
  loop.run = async (arrival, ns) => {
    clockMs = ns / 1e6;
    const before = loop.turns.length;
    if (arrival) loop.answers.shift()([200, '', new Uint8Array()]);
    else frameRequest(clockMs);
    await settle();
    if (loop.turns.length !== before + 1) throw new Error(`${loop.turns.length - before} turns at ${ns}`);
    return loop.turns.at(-1);
  };
  return loop;
}

async function timeLines(lines) {
  let loop = null;
  const out = [];
  for (const line of lines) {
    const [kind, source] = line.split('\t');
    if (kind === 'start') loop = await startLoop(() => ASK);
    if (kind !== 'vsync' && kind !== 'arrival') {
      out.push(line);
      continue;
    }
    const t = await loop.run(kind === 'arrival', Number(source));
    out.push([kind, source, t.frame, t.turn, t.now, t.present, t.gap].join('\t'));
  }
  return out;
}

const hex = (bytes) => bytes.map((b) => b.toString(16).padStart(2, '0')).join('');

async function routeLines(lines) {
  const out = [];
  for (const line of lines) {
    const [name, kind, , , list] = line.split('\t');
    if (line.startsWith('#') || !list) {
      out.push(line);
      continue;
    }
    const words = list.split(' ').map((w) => parseInt(w, 16));
    const arrival = kind === 'arrival';
    const loop = await startLoop((turn) => (turn === 0 && arrival ? ASK : words));
    await loop.run(false, 1e9);
    if (arrival) {
      loop.posts = [];
      await loop.run(true, 1.001e9);
    }
    const { gpu, posts: given } = loop;
    const stamps = await stampsOf(loop);
    const posts = given.map(([port, stamp, bytes]) => `${port.toString(16)}:${stamp ?? stamps.shift()}:${hex(bytes)}`);
    out.push([name, kind, gpu ? 'gpu' : '-', posts.join(' ') || '-', list].join('\t'));
  }
  return out;
}

// The stamps of the posts to the services of the app: game.js gives each one back in the answer, which
// is a record of the mail of the next turn: its length, the port, the stamp in two words, and more.
async function stampsOf(loop) {
  const answers = loop.answers.splice(0);
  loop.posts = [];
  if (!answers.length) return [];
  answers.forEach((answer) => answer([200, '', new Uint8Array()]));
  await settle();
  const stamps = [];
  for (let at = 1; at < loop.mail.length; at += loop.mail[at]) stamps.push(loop.mail[at + 2] + loop.mail[at + 3] * 2 ** 32);
  return stamps;
}

let failed = 0;
for (const [file, run] of [['frame_time.txt', timeLines], ['frame_route.txt', routeLines]]) {
  const path = new URL(file, import.meta.url);
  const wanted = readFileSync(path, 'utf8').split('\n');
  const got = await run(wanted);
  if (update) {
    writeFileSync(path, got.join('\n'));
    continue;
  }
  const checked = wanted.filter((l, i) => {
    if (l === got[i]) return true;
    failed++;
    console.log(`FAIL ${file}:${i + 1}\n  wanted ${l}\n  game.js ${got[i]}`);
  });
  console.log(`${file}: ${checked.length} of ${wanted.length} lines agree`);
}
process.exit(failed ? 1 : 0);
