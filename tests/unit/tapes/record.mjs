// The recorder platforms/web/www/tape.js against the reader test-tape.js: random turns whose `mail`
// has bodies of answers as hex text, as a game tells the packets of its network.
//   node tests/unit/tapes/record.mjs
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const web = (name) => readFileSync(new URL(`../../../platforms/web/www/${name}`, import.meta.url), 'utf8');
const window = {};
const engine = { compile: async () => ({}), instantiate: async () => ({ exports: { frame: () => 0 } }) };
new Function('window', 'sessionStorage', 'WebAssembly', `${web('tape.js')}\n${web('test-tape.js')}`)(window, { getItem: () => null, removeItem() {} }, engine);
await engine.instantiate(await engine.compile(new Uint8Array()), {});
const R = globalThis[Symbol.for('boink.tape')];

let seed = 1;
const below = (n) => (seed = (Math.imul(seed, 1103515245) + 12345) >>> 0) % 65521 % n;
const bytes = (n) => Uint8Array.from({ length: n }, () => below(256));
const RECEIVE = 24;
// A record of `mail`: its words, its port, and the text.
function record(text) {
  const b = Buffer.alloc(8 + 4 * Math.ceil(text.length / 4));
  b.writeUInt32LE(b.length / 4);
  b.set(text, 8);
  return b;
}

// Some calls end late, and some bodies never come to the game, come twice, or are too short to refer to.
function round(turns) {
  const want = [];
  const open = [];
  const bodies = [];
  for (let t = 0; t < turns; t++) {
    for (let k = below(4); k > 0; k--) open.push(R.now.ask(RECEIVE));
    while (open.length > below(3)) {
      // One in four is a part of the one before.
      const body = below(4) || !bodies.length ? bytes([0, 3, 7, 8, 30, 200, 5000][below(7)]) : bodies.at(-1).slice(2, 40);
      R.now.answer(open.splice(below(open.length), 1)[0], RECEIVE, { status: 200, num: 2, text: '', body });
      bodies.push(body);
    }
    const parts = [Buffer.of(1, 0, 0, 0)];
    for (let k = below(4); k > 0; k--) {
      const text = [Buffer.from(`${t} net:m`)];
      if (bodies.length) text.push(Buffer.from(Buffer.from(bodies[Math.max(0, bodies.length - 1 - below(4))]).toString('hex')));
      if (below(2)) text.push(bytes(below(9)));
      parts.push(record(Buffer.concat(text)));
    }
    const mail = new Uint8Array(Buffer.concat(parts));
    R.now.turn(new Uint32Array(37), [bytes(below(3)), bytes(below(3)), mail], t);
    want.push(Buffer.from(mail).toString('hex'));
  }
  return want;
}
const want = round(400);
const tape = R.now.bytes();
const got = window.testTape.parse(tape);
assert.equal(got.end, 'whole');
const mails = got.records.filter((r) => r.tag === 0).map((r) => Buffer.from(r.lists[2]).toString('hex'));
assert.equal(mails.length, want.length);
// The first difference only: a diff of all takes minutes.
const wrong = want.findIndex((m, t) => m !== mails[t]);
assert.equal(wrong, -1, `turn ${wrong} has the mail ${mails[wrong]?.slice(0, 300)}, not ${want[wrong]?.slice(0, 300)}`);

// A packet is once on the tape: the turn that has it as text is short.
const packet = bytes(300);
const before = R.now.bytes().length;
R.now.answer(R.now.ask(RECEIVE), RECEIVE, { status: 200, num: 2, text: '', body: packet });
const heard = R.now.bytes().length;
R.now.turn(new Uint32Array(37), [bytes(0), bytes(0), new Uint8Array(Buffer.concat([Buffer.alloc(4), record(Buffer.from(`net:m${Buffer.from(packet).toString('hex')}`))]))], 0);
const told = R.now.bytes().length;
assert.ok(heard - before > 300 && told - heard < 80, `a packet of 300 bytes takes ${heard - before} bytes, and its text in the turn ${told - heard}`);
// A mail that differs from the last one in a byte of its middle is short too.
const twice = new Uint8Array(Buffer.concat([Buffer.alloc(4), record(bytes(300))]));
R.now.turn(new Uint32Array(37), [bytes(0), bytes(0), twice], 0);
const first = R.now.bytes().length;
R.now.turn(new Uint32Array(37), [bytes(0), bytes(0), twice.with(150, twice[150] ^ 1)], 0);
assert.ok(R.now.bytes().length - first < 30, `a mail with one new byte takes ${R.now.bytes().length - first} bytes`);

// By source: a turn with nothing takes few bytes.
const sizes = (page) => page.testTape.sizes(0);
const small = {};
for (let k = 0; k < 10; k++) R.now.turn(new Uint32Array(37), [bytes(0), bytes(0), bytes(0)], 0);
const whole = R.now.bytes();
new Function('window', 'sessionStorage', 'WebAssembly', `${web('test-tape.js')}`)(Object.assign(small, { tapeToPlay: Buffer.from(whole).toString('base64') }), { getItem: () => null, removeItem() {} }, engine);
const { turns, net, calls } = sizes(small);
assert.equal(calls, 0);
assert.ok(turns > 0 && net > 300 && turns + net < whole.length && turns + net > whole.length - 40, `${turns} of the turns and ${net} of the network of ${whole.length} bytes`);
console.log('tapes: the recorder writes what the reader reads');
