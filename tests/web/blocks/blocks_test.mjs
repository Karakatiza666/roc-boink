// The 64-bit block handles of the web host (BL2, H5 and H6): the release wasm of
// tests/web/blocks/app.roc in node, with no DOM. The ops are decoded here (the words of
// platforms/web/host/ops.zig), not applied. A block handle is two words: low, then high.
// Usage: node tests/web/blocks/blocks_test.mjs <app.wasm> (tests/web/blocks/run.sh builds it).
//
// | Case | What it does                                                    | Bound            |
// |------|-----------------------------------------------------------------|------------------|
// | H5   | show and hide the `{#if}` row 5000 times, then click it         | 10 s, 100 MiB    |
// | H6   | mount 2^20 + 2 rows of a 1-node template, click the last row     | 60 s, 1 GiB      |
//
// The design bounds are 1 s and about 0.5 s. The time
// bounds here are wider, so that a loaded machine does not fail them; the measured times are
// printed.
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const wasmPath = process.argv[2];
const bytes = readFileSync(wasmPath);
const module = await WebAssembly.compile(bytes);

const T = 1, CL = 2, TX = 3, AT = 4, PR = 5, BO = 6, ON = 7, MV = 8, RM = 9, SB = 10, UN = 11, IN = 12, LV = 13, RV = 14, FL = 15, LZ = 16;
const dec = new TextDecoder();
const enc = new TextEncoder();

async function app(flags) {
  const env = {};
  for (const i of WebAssembly.Module.imports(module)) {
    if (i.module === 'env' && i.kind === 'function') env[i.name] = () => { throw new Error(`import ${i.name} called`); };
  }
  const { exports: x } = await WebAssembly.instantiate(module, { env });
  const put = (s) => {
    const b = enc.encode(s);
    const p = x.js_alloc(b.length);
    new Uint8Array(x.memory.buffer).set(b, p);
    return [p, b.length];
  };
  // The ON ops (block handle, handler) and the TEXT values of the op list since the last read.
  const ops = () => {
    const w = new Uint32Array(x.memory.buffer, x.cmd_ptr(), x.cmd_len());
    const on = [], texts = [];
    let i = 0;
    const name = () => { i += (w[i] & 3) === 1 ? 1 : 3; };
    const inl = () => { i += 1 + ((w[i] + 3) >> 2); };
    while (i < w.length) {
      const op = w[i++];
      switch (op) {
        case T: i += 3; for (let n = w[i++]; n > 0; n--) i += 1 + w[i]; break;
        case CL: case MV: i += 3; break;
        case TX: i++; texts.push(dec.decode(new Uint8Array(w.buffer, w.byteOffset + (i + 1) * 4, w[i]))); inl(); break;
        case AT: case PR: i++; name(); inl(); break;
        case BO: i++; name(); i++; break;
        case ON: { i++; name(); const lo = w[i++], hi = w[i++], h = w[i++]; on.push({ lo, hi, handler: h & 0x3fffffff }); break; }
        case FL: i += 1; break;
        case LZ: i += 1 + w[i]; break;
        case RM: case IN: case RV: i += 2; break;
        case UN: i += 3; break;
        case LV: i += 4; break;
        case SB: i += 3; name(); inl(); break;
        default: throw new Error(`unknown op ${op} at word ${i - 1}`);
      }
    }
    x.stat_ops(); // the op list was read: it starts again (runtime.js does the same)
    return { on, texts };
  };
  const click = (b) => {
    const [p, l] = put('');
    return x.dispatch(b.lo, b.hi, b.handler, p, l);
  };
  const [fp, fl] = put(flags);
  x.start(fp, fl, 0);
  return { x, ops, click };
}

let fails = 0;
async function check(what, f) {
  const t = performance.now();
  try {
    const note = await f();
    console.log(`blocks: ok   ${what} (${(performance.now() - t).toFixed(0)} ms${note ? `, ${note}` : ''})`);
  } catch (e) {
    fails++;
    console.log(`blocks: FAIL ${what}: ${e.message}`);
  }
}

const MiB = 1 << 20;

await check('H5: a block whose generation is past 2^12 gets its click (dispatch with the high word)', async () => {
  const t0 = performance.now();
  const a = await app('0');
  const mount = a.ops();
  assert.equal(mount.on.length, 1, 'the mount has one ON op (the toggle)');
  const toggle = mount.on[0];
  let row = null;
  for (let k = 0; k < 5000; k++) {
    assert.equal(a.click(toggle), 1, `show ${k}`);
    const shown = a.ops().on;
    assert.equal(shown.length, 1, `show ${k}: one ON op (the row)`);
    row = shown[0];
    assert.equal(a.click(toggle), 1, `hide ${k}`);
  }
  // The row's block is freed again: show it once more, then click it.
  assert.equal(a.click(toggle), 1, 'the last show');
  row = a.ops().on[0];
  assert.ok(row.hi > 4095, `the generation is past 12 bits (high word ${row.hi})`);
  assert.equal(a.click({ lo: row.lo, hi: 0, handler: row.handler }), 0, 'the low word alone is a stale handle');
  assert.equal(a.click(row), 1, 'the click with both words runs the handler');
  assert.deepEqual(a.ops().texts, ['1']);
  const ms = performance.now() - t0, mem = a.x.memory.buffer.byteLength;
  assert.ok(ms < 10000, `under 10 s (${ms.toFixed(0)} ms)`);
  assert.ok(mem < 100 * MiB, `under 100 MiB of wasm memory (${(mem / MiB).toFixed(0)} MiB)`);
  return `generation ${row.hi}, wasm memory ${(mem / MiB).toFixed(0)} MiB`;
});

await check('H6: 2^20 + 2 rows mount, and the last row (index past 2^20) gets its click', async () => {
  const n = (1 << 20) + 2;
  const t0 = performance.now();
  const a = await app(String(n));
  const mount = a.ops();
  assert.equal(mount.on.length, n + 1, 'one ON op for the toggle and one for each row');
  const last = mount.on[n];
  assert.ok(last.lo > 1 << 20, `the index of the last row is past 2^20 (${last.lo})`);
  assert.equal(last.hi, 0, 'a new slot has generation 0');
  assert.equal(a.click(last), 1, 'the click on the last row runs the handler');
  assert.deepEqual(a.ops().texts, ['1']);
  const ms = performance.now() - t0, mem = a.x.memory.buffer.byteLength;
  assert.ok(ms < 60000, `under 60 s (${ms.toFixed(0)} ms)`);
  assert.ok(mem < 1024 * MiB, `under 1 GiB of wasm memory (${(mem / MiB).toFixed(0)} MiB)`);
  return `last index ${last.lo}, wasm memory ${(mem / MiB).toFixed(0)} MiB`;
});

if (fails) {
  console.log(`blocks: ${fails} failed`);
  process.exit(1);
}
console.log('blocks: ok');
