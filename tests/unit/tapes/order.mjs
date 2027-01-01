// The replay of platforms/web/www/test-tape.js when two tasks make their calls in another order than in
// the recording: a receive and then a send on the tape, the send first in the replay.
//   node tests/unit/tapes/order.mjs
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const web = (name) => readFileSync(new URL(`../../../platforms/web/www/${name}`, import.meta.url), 'utf8');
const [NOW, SEND, RECEIVE] = [18, 22, 24];
// A page with the recorder and the hook. With `tape` it plays that.
async function page(tape) {
  const window = { tapeToPlay: tape && Buffer.from(tape).toString('base64'), tapeOfAnyBuild: true };
  const engine = { compile: async () => ({}), instantiate: async () => ({ exports: { frame: () => 0 } }) };
  new Function('window', 'sessionStorage', 'WebAssembly', `${web('tape.js')}\n${web('test-tape.js')}`)(window, { getItem: () => null, removeItem() {} }, engine);
  await engine.instantiate(await engine.compile(new Uint8Array()), {});
  return { R: globalThis[Symbol.for('boink.tape')], test: window.testTape };
}

const list = Uint8Array.of(1, 2, 3);
const { R } = await page();
const t = R.now;
const turn = () => t.turn(new Uint32Array(37), [new Uint8Array(), new Uint8Array(), new Uint8Array()], R.fnv(list));
const ends = (number, kind, status) => t.answer(number, kind, { status, num: 0, text: '', body: new Uint8Array() });
turn();
const receive = t.ask(RECEIVE);
turn();
ends(t.ask(SEND), SEND, 201);
turn();
ends(receive, RECEIVE, 202);
turn();
const bytes = t.bytes();

// A replay: `turn()` runs a frame, and `call` makes a call whose own answer has the status 1.
async function replay() {
  const { R, test } = await page(bytes);
  let end = 1024;
  const real = { memory: new WebAssembly.Memory({ initial: 1 }), js_alloc: (n) => (end += (n + 7) & ~7) - ((n + 7) & ~7) };
  const own = [];
  const call = (kind, sync, task = 1) => R.call(kind, () => (own.push(kind), 1), { sync, task, text: '', num: 0, read: (status) => ({ status }), write: (r) => r.status, ask: async () => ({}) });
  const turn = async () => {
    new Uint32Array(real.memory.buffer, 0, 1)[0] = 256;
    R.frame({ at: 0 }, () => [128, list], real);
    // The answers of the tape and their tasks.
    for (let k = 0; k < 5; k++) await new Promise((done) => setImmediate(done));
  };
  return { test, call, turn, own };
}

const a = await replay();
await a.turn();
assert.equal(a.call(SEND, true), 201, 'the early send has the answer of the tape');
const got = a.call(RECEIVE, false);
for (let k = 0; k < 6; k++) await a.turn();
assert.equal(await Promise.race([got, 'no answer']), 202, 'the receive has its own answer');
assert.deepEqual([a.test.result(), a.test.left(), a.own], ['', 0, []], 'all turns play, and no call reaches the network');

// Outside a task nothing moves a call, so an early one is a fault.
const b = await replay();
await b.turn();
b.call(SEND, true, -1);
assert.match(b.test.result(), /is not at its place on the tape/);
// So is a call that no task of the recording made.
const c = await replay();
await c.turn();
c.call(NOW, true);
assert.match(c.test.result(), /a call of kind 18, and the tape has none/);
console.log('order: ok');
