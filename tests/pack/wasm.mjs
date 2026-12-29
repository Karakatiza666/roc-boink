// node wasm.mjs PACK.wasm CASES: the wasm decoders give the result of the native ones for each case of
// hostlib/pack/samples_main.zig, also for damaged slices.
import { readFileSync } from 'node:fs';

const [wasm, cases] = process.argv.slice(2);
const x = (await WebAssembly.instantiate(readFileSync(wasm))).instance.exports;
const file = readFileSync(cases);
let at = 0;
const take = (n) => file.subarray(at, (at += n));
let count = 0;
let decoded = 0;
while (at < file.length) {
  const [len, size, want] = [0, 4, 8].map((i) => file.readUInt32LE(at + i));
  at += 12;
  const slice = take(len);
  const to = x.input(len);
  new Uint8Array(x.memory.buffer).set(slice, to);
  const got = x.decode(len, size);
  if (got !== want) throw new Error(`case ${count}: result ${got} on wasm, ${want} native`);
  if (got === 0) {
    const out = Buffer.from(x.memory.buffer, x.output(), size);
    if (!out.equals(take(size))) throw new Error(`case ${count}: other bytes on wasm`);
    decoded++;
  }
  count++;
}
if (decoded === 0 || decoded === count) throw new Error(`${decoded} of ${count} cases decoded: no good or no damaged slice`);
console.log(`pack: ${count} slices give the same result on wasm, ${decoded} of them decoded`);
