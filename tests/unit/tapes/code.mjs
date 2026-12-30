// The code hash of a web tape: of the wasm of the game, also when the page compiles other code
// (the decoder of packs), and what a replay says of a tape with another hash.
//   node tests/unit/tapes/code.mjs
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const web = (name) => readFileSync(new URL(`../../../platforms/web/www/${name}`, import.meta.url), 'utf8');
const hooks = new Function('window', 'sessionStorage', 'WebAssembly', `${web('tape.js')}\n${web('test-tape.js')}`);

// ---- small wasm modules

const section = (id, ...body) => [id, body.length, ...body];
const name = (text) => [text.length, ...Buffer.from(text)];
const HEAD = [0, 0x61, 0x73, 0x6d, 1, 0, 0, 0];
// `frame(p)` gives `p`, so the command list of a turn is its block of words. `js_alloc` gives 4096.
const game = (build) =>
  Uint8Array.from([
    ...HEAD,
    ...section(1, 1, 0x60, 1, 0x7f, 1, 0x7f),
    ...section(3, 2, 0, 0),
    ...section(5, 1, 0, 1),
    ...section(7, 3, ...name('memory'), 2, 0, ...name('frame'), 0, 0, ...name('js_alloc'), 0, 1),
    ...section(10, 2, 4, 0, 0x20, 0, 0x0b, 5, 0, 0x41, 0x80, 0x20, 0x0b),
    ...section(0, ...name('build'), ...Buffer.from(build)),
  ]);
const decoder = Uint8Array.from([...HEAD, ...section(0, ...name('decoder'))]);

const fnv = (bytes) => bytes.reduce((h, b) => Math.imul(h ^ b, 16777619) >>> 0, 0x811c9dc5).toString(16).padStart(8, '0');

// ---- pages

const TURNS = 3;
const DESC = 64;
const WORDS = 1024;

// A page that starts the game, compiles the decoder as packs.js does, and runs `TURNS` turns.
async function page(wasm, given = {}) {
  const window = { tapeAtOnce: true, ...given };
  const engine = { compile: WebAssembly.compile, instantiate: WebAssembly.instantiate };
  hooks(window, { getItem: () => null, removeItem() {} }, engine);
  const { exports } = await engine.instantiate(await engine.compile(wasm), {});
  await engine.instantiate(await engine.compile(decoder), {});
  for (let turn = 0; turn < TURNS; turn++) {
    new Uint32Array(exports.memory.buffer, DESC, 8).set([WORDS, 37 * 4, 0, 0, 0, 0, 0, 0]);
    new Uint32Array(exports.memory.buffer, WORDS, 37).fill(turn);
    exports.frame(DESC);
  }
  return window.testTape;
}

const record = async (wasm) => Buffer.from((await page(wasm)).save(), 'hex');
const play = (wasm, tape, given) => page(wasm, { tapeToPlay: tape.toString('base64'), ...given });
// The tape with another code in its head, as `[4 bytes, U32, str host, str code, ...]`.
function withCode(tape, code) {
  const at = 8 + 1 + tape[8];
  return Buffer.concat([tape.subarray(0, at), Buffer.from([code.length]), Buffer.from(code), tape.subarray(at + 1 + tape[at])]);
}

const [first, second] = [game('first'), game('second')];
const tape = await record(first);
const ended = (t) => [t.turns(), t.left(), t.refused(), t.result()];

const head = (await page(first)).parse(new Uint8Array(tape));
assert.equal(head.code, `app:${fnv(first)}`, 'the code of a tape is the hash of the wasm of the game');

assert.deepEqual(ended(await play(first, tape)), [TURNS, 0, '', ''], 'a tape plays on its own build');

const other = `the tape is of another build of the game (app:${fnv(first)}, this one is app:${fnv(second)})`;
assert.deepEqual(ended(await play(second, tape)), [0, TURNS, other, other], 'a tape of another build is refused, and no turn plays');
// The page of a refused tape makes its own calls, so its tasks go on.
const call = globalThis[Symbol.for('boink.tape')].call(143, async () => 200, {});
assert.equal(await Promise.race([call, new Promise((r) => setTimeout(r, 1000, 'no answer'))]), 200, 'a call on the page of a refused tape');
assert.deepEqual(ended(await play(second, tape, { tapeOfAnyBuild: true })), [TURNS, 0, '', ''], 'a page that asks for it plays the tape of another build');

// Tapes of an older recorder: the hash has no "app:", and with packs it is that of the decoder.
assert.deepEqual(ended(await play(first, withCode(tape, fnv(first)))), [TURNS, 0, '', ''], 'an older tape of a game without packs plays on its own build');
const older = await play(first, withCode(tape, fnv(decoder)));
assert.match(older.refused(), /^the tape is of another build of the game \([0-9a-f]{8}, this one is app:[0-9a-f]{8}\), or an older recorder made it in a game with packs, where the hash is not that of the game: record it again$/, 'an older tape with the hash of the decoder');
assert.deepEqual([older.turns(), older.left()], [0, TURNS], 'and no turn of it plays');

// A tape of another host has no hash to compare.
const native = Buffer.concat([tape.subarray(0, 8), Buffer.from([4]), Buffer.from('dvui'), tape.subarray(12)]);
assert.deepEqual(ended(await play(second, native)), [TURNS, 0, '', ''], 'a tape of another host plays');
console.log('tapes: the code hash is that of the game');
