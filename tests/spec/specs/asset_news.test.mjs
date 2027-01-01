// Each task that waits for changed files gets all paths: a game has one task for its packs and one for its levels.
import assert from 'node:assert/strict';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const { assets } = await import(path.join(root, 'platforms/web/www/assets.js'));
const page = new EventTarget();
globalThis.addEventListener = page.addEventListener.bind(page);

const tell = (...paths) => {
  const e = new Event('boink:assets', { cancelable: true });
  e.detail = paths;
  return page.dispatchEvent(e);
};

test('two tasks get the same changed files', async () => {
  const run = assets(new Map(), '', null, null, new AbortController().signal, null, {});
  const task = () => {
    const scope = { conns: [] };
    return { scope, wait: async () => (await run(146, 0, '', new Uint8Array(), { scopes: [scope] }, new AbortController()))[1] };
  };
  const [a, b] = [task(), task()];
  assert.equal(tell('x'), true, 'no task reads the files yet');
  const both = [a.wait(), b.wait()];
  assert.equal(tell('packs.index', 'y.pack'), false);
  assert.deepEqual(await Promise.all(both), ['packs.index\ny.pack', 'packs.index\ny.pack']);
  // While only one task waits, the other finds the paths later.
  const first = a.wait();
  tell('z');
  assert.equal(await first, 'z');
  assert.equal(await b.wait(), 'z');
  for (const end of [...a.scope.conns, ...b.scope.conns]) end();
  assert.equal(tell('x'), true);
});
