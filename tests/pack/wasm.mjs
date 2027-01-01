// node wasm.mjs PACK.wasm HEIGHTS.wasm CASES: the wasm decoders give the result of the native ones for each case of
// hostlib/pack/samples_main.zig, also for damaged slices.
import { readFileSync } from 'node:fs';

const [most, heights, cases] = process.argv.slice(2);
const load = async (wasm) => (await WebAssembly.instantiate(readFileSync(wasm))).instance.exports;
const files = { most: await load(most), heights: await load(heights) };
const file = readFileSync(cases);
let at = 0;

// The first tile of a picture is the left upper corner of `whole`, its levels.
function checkTile(x, slice, whole) {
  const width = slice.readUInt16LE(2);
  const [w, h] = [width, slice.readUInt16LE(4)].map((n) => Math.min(256, n));
  const result = x.tiles(slice.length, 0, 1);
  if (result !== 0 || x.output_len() !== 4 * w * h) throw new Error(`case ${count}: the tile has the result ${result} and ${x.output_len()} bytes`);
  const tile = Buffer.from(x.memory.buffer, x.output(), 4 * w * h);
  for (let y = 0; y < h; y++) {
    if (!tile.subarray(4 * w * y, 4 * w * (y + 1)).equals(whole.subarray(4 * width * y, 4 * (width * y + w)))) throw new Error(`case ${count}: row ${y} of the tile is not that of the picture`);
  }
  tiles++;
}
const take = (n) => file.subarray(at, (at += n));
let count = 0;
let decoded = 0;
let tiles = 0;
const KIND_PICTURE = 2;
const KIND_HEIGHTS = 7;
let cells = 0;
while (at < file.length) {
  const [len, size, want] = [0, 4, 8].map((i) => file.readUInt32LE(at + i));
  at += 12;
  const slice = take(len);
  // As packs.js chooses.
  const x = slice[0] === KIND_HEIGHTS ? files.heights : files.most;
  const to = x.input(len);
  new Uint8Array(x.memory.buffer).set(slice, to);
  const got = x.decode(len, size);
  if (got !== want) throw new Error(`case ${count}: result ${got} on wasm, ${want} native`);
  if (got === 0) {
    const out = Buffer.from(x.memory.buffer, x.output(), size);
    if (!out.equals(take(size))) throw new Error(`case ${count}: other bytes on wasm`);
    decoded++;
    if (slice[0] === KIND_HEIGHTS) cells++;
    if (slice[0] === KIND_PICTURE) checkTile(x, slice, Buffer.from(out));
  }
  count++;
}
if (tiles === 0 || cells === 0 || decoded === count) throw new Error(`${tiles} pictures, ${cells} cells, ${decoded} of ${count} cases decoded: no picture, no cell or no damaged slice`);
console.log(`pack: ${count} slices give the same result on wasm, ${decoded} of them decoded, ${tiles} also as a tile`);
