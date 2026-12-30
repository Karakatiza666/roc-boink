// Tests of the allocator (hostlib/alloc.zig) through its wasm driver
// (hostlib/test/alloc_driver.zig), with and without block headers.
// Usage: node tests/alloc/alloc_test.mjs <dir of the drivers> (zig build test passes it)
// Codes: 1 content, 2 header, 3 out of memory, 4 too many moves, 5 double free not caught,
// 6 a block given twice, 7 live count, 8 miss count,
// 9 Roc's realloc counters (ROC_ALLOCS, ROC_BYTES), 10 a block of Roc by its header, 11 its data start, 100 + c: table check c (alloc.zig CHECK_*).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const dir = process.argv[2];
if (!dir) throw new Error('usage: node tests/alloc/alloc_test.mjs <dir of the drivers>');

async function driver(name) {
  const { instance } = await WebAssembly.instantiate(readFileSync(`${dir}/${name}.wasm`), {});
  return instance.exports;
}

for (const name of ['alloc_driver_hdr', 'alloc_driver']) {
  test(`${name}: churn with a table check every 97 steps`, async () => {
    for (const s of [1, 2, 3]) {
      const x = await driver(name);
      x.seed(s);
      assert.equal(x.churn(60_000, 97), 0, `seed ${s}`);
      assert.equal(x.live_bytes(), 0);
    }
  });

  test(`${name}: long churn`, async () => {
    const x = await driver(name);
    x.seed(9);
    assert.equal(x.churn(1_000_000, 50_000), 0);
  });

  test(`${name}: a list grown by realloc to 64 MiB`, async () => {
    const x = await driver(name);
    assert.equal(x.grow_list(64 << 20), 0);
    assert.equal(x.live_bytes(), 0);
  });

  test(`${name}: blocks larger than a segment`, async () => {
    const x = await driver(name);
    assert.equal(x.big_blocks(), 0);
  });

  test(`${name}: a block at the top grows in place across segments`, async () => {
    const x = await driver(name);
    assert.equal(x.top_growth(), 0);
  });

  test(`${name}: a block grown in place at the top, then moved, keeps all its bytes`, async () => {
    const x = await driver(name);
    assert.equal(x.top_growth_then_move(), 0);
  });

  test(`${name}: every realloc is counted, in place, fitting or moved`, async () => {
    const x = await driver(name);
    assert.equal(x.realloc_counts(), 0);
  });

  test(`${name}: memory grown by other code`, async () => {
    const x = await driver(name);
    x.seed(4);
    assert.equal(x.foreign_growth(), 0);
  });

  test(`${name}: double free, pointers past the data start, misses`, async () => {
    const x = await driver(name);
    assert.equal(x.frees(), 0);
  });
}

test('the heap grows to 4 GiB', async () => {
  const x = await driver('alloc_driver');
  const mib = x.fill_memory(64 << 20);
  // 4 GiB less the memory below the pool, one wasm page, and the segment tables.
  assert.ok(mib >= 4000, `reached ${mib} MiB`);
});
