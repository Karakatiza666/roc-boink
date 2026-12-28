// The parser of platforms/web/www/test-tape.js on good and damaged tapes.
//   node tests/spec/specs/tape_parse.test.mjs
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const window = {};
new Function('window', 'WebAssembly', readFileSync(new URL('../../../platforms/web/www/test-tape.js', import.meta.url), 'utf8'))(window, {});
const { parse } = window.testTape;

const bytes = (words) => new Uint8Array(new Uint32Array(words).buffer);
// The head (no flags) and one turn: the version and the length of the input block, 5 bytes of
// events and one word of mail.
const head = [0x65706174, 1, 16, 0];
const turn = [28 + 16 + 8 + 4, 2, 5, 0, 4, 77, 0, 0, 1, 1, 37, 0x04030201, 0x05, 9];
const next = [28, 0, 0, 0, 0, 78, 1];
const good = parse(bytes([...head, ...turn, ...next]));
assert.equal(good.length, 2);
assert.deepEqual([...good[0].lists[0]], [1, 2, 3, 4, 5]);
assert.equal(good[1].fixed.length, 37);
assert.equal(good[1].hash, 78);

const refused = (words, why) => assert.match(parse(bytes(words)), why);
refused([], /not a tape/);
refused([1, 1, 16, 0], /not a tape/);
refused([0x65706174, 2, 16, 0], /contract 2/);
refused([0x65706174, 1, 12, 0], /head/);
refused([0x65706174, 1, 18, 0, 0], /head/);
refused([0x65706174, 1, 400, 0], /head/);
refused([0x65706174, 1, 16, 100], /head/);
refused([...head, ...turn.slice(0, 5)], /turn 0: cut/);
refused([...head, ...turn.slice(0, -1)], /turn 0: its size/);
refused([...head, 32, ...turn.slice(1)], /turn 0: its size/);
refused([...head, turn[0], 0x20000000, ...turn.slice(2)], /turn 0: its size/);
refused([...head, turn[0], 2, 0xfffffff0, ...turn.slice(3)], /turn 0: its size/);
refused([...head, ...turn.slice(0, 7), 200, 1, ...turn.slice(9)], /turn 0: no input word 200/);
refused([...head, ...turn.slice(0, 10), 38, ...turn.slice(11)], /turn 0: no input block/);
refused([...head, ...next], /turn 0: it has the number 1/);
refused([...head, ...turn, ...turn], /turn 1: it has the number 0/);
assert.equal(window.testTape.load('zz'), 'not a tape');
console.log('tape parser: ok');
