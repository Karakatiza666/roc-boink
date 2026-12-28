// The numbers of GPU objects follow the order of the calls, not that of the compiles: the command
// lists of a tape hold them (scripts/tape.sh). A fake device ends the compiles of one kind 134
// call in the reverse order.
import assert from 'node:assert/strict';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const { game } = await import(path.join(root, 'platforms/web/www/render.js'));
globalThis.GPUShaderStage = { VERTEX: 1, FRAGMENT: 2 };
// Node has a `navigator` with no `gpu`.
navigator.gpu = { getPreferredCanvasFormat: () => 'bgra8unorm' };

test('pipelines that compile at once have numbers in the order of the call', async () => {
  const compiles = [];
  const device = {
    features: new Set(),
    createShaderModule: () => ({ getCompilationInfo: async () => ({ messages: [] }) }),
    createPipelineLayout: () => ({}),
    createRenderPipelineAsync: () => new Promise((done) => compiles.push(done)),
  };
  let next = 1;
  const made = [];
  const env = {
    h: new Map(),
    device: async () => device,
    lost: () => '',
    scoped: async (_, f) => f(),
    reserve: () => next++,
    add: (x, _o, _task, id = next++) => (env.h.set(id, x), made.push(id), id),
  };
  const shapes = ['a', 'b', 'c'].map((name) => [`// ${name}`, `vertex\t${name}\nfragment\t\ndepth\tNoDepth\t0\ntopology\tLines\ncull\tNone`]);
  const body = Buffer.concat(
    shapes.map(([source, layout]) => {
      const head = Buffer.alloc(8);
      head.writeUInt32LE(source.length, 0);
      head.writeUInt32LE(layout.length, 4);
      return Buffer.concat([head, Buffer.from(source + layout)]);
    }),
  );
  const answer = game(134, shapes.length, '', new Uint8Array(body), {}, env);
  while (compiles.length < shapes.length) await new Promise((r) => setTimeout(r));
  for (const done of [...compiles].reverse()) {
    done({});
    await new Promise((r) => setTimeout(r));
  }
  const [status, , numbers] = await answer;
  assert.equal(status, 200);
  assert.deepEqual([...new Uint32Array(numbers.buffer)], [1, 2, 3]);
  assert.deepEqual(made, [3, 2, 1]);
});
