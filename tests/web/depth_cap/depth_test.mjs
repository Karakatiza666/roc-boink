// The element depth cap of 512 on the web (FX3): a view built from data `n` elements deep
// (examples/hydrate_deep_l3, flags = n) in the check wasm (start and the page render) and in the
// release wasm (start), in node with no DOM. Each case has a time limit; it is not a stress test.
//
// | n    | check: the page render                                  | release: start            |
// |------|---------------------------------------------------------|---------------------------|
// | 512  | 511 div and the b                                       | no trap                   |
// | 513  | 512 div, the b left out                                 | no trap                   |
// | 1000 | as 513                                                  | no trap                   |
// | 5000 | as 513 (it was a stack error in start)                  | no trap                   |
// The refused line comes from the engine when the browser mounts the page: the spec hydr_deep_5000 checks it.
// Usage: node tests/web/depth_cap/depth_test.mjs <check.wasm> <release.wasm>
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const [checkPath, releasePath] = process.argv.slice(2);
const LIMIT_MS = 10000;

async function open(path, n) {
  const module = await WebAssembly.compile(readFileSync(path));
  const env = Object.fromEntries(WebAssembly.Module.imports(module).filter((i) => i.kind === 'function').map((i) => [i.name, () => 0]));
  const { exports: x } = await WebAssembly.instantiate(module, { env });
  const b = new TextEncoder().encode(String(n));
  const p = x.js_alloc(b.length);
  new Uint8Array(x.memory.buffer).set(b, p);
  x.start(p, b.length);
  return x;
}

function page(x) {
  const p = x.render_page();
  const len = new Uint32Array(x.memory.buffer, p, 1)[0];
  return new TextDecoder().decode(new Uint8Array(x.memory.buffer, p + 4, len));
}

const count = (s, re) => (s.match(re) ?? []).length;

for (const n of [512, 513, 1000, 5000]) {
  let t = Date.now();
  const x = await open(checkPath, n);
  const html = page(x);
  assert.ok(Date.now() - t < LIMIT_MS, `check ${n}: over ${LIMIT_MS} ms`);
  assert.equal(count(html, /<div>/g), n === 512 ? 511 : 512, `check ${n}: div`);
  assert.equal(html.includes('id="bottom"'), n === 512, `check ${n}: bottom`);
  t = Date.now();
  const r = await open(releasePath, n);
  assert.ok(Date.now() - t < LIMIT_MS, `release ${n}: over ${LIMIT_MS} ms`);
  assert.ok(r.memory.buffer.byteLength > 0);
  console.log(`depth_cap: ${n} ok`);
}
console.log('depth_cap: ok');
