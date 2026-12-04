// The model a dev build of an app saves: `start`, then keep_save of the check host
// (as tests/keep/keep_test.mjs). Prints `<code> <text>`: code 1 is Ok (the keep flavor
// called the app's `keep`), 0 is Err ("no keep" on the plain flavor).
// Usage: node save.mjs <app.wasm>
import { readFile } from 'node:fs/promises';

const { instance } = await WebAssembly.instantiate(await readFile(process.argv[2]), { env: { js_wait: () => 0, js_io: () => { throw new Error('js_io: not in a keep save') } } });
const x = instance.exports;
const b = new TextEncoder().encode('2');
const p = x.js_alloc(b.length);
new Uint8Array(x.memory.buffer).set(b, p);
x.start(p, b.length);
const r = x.keep_save();
const [code, len] = new Uint32Array(x.memory.buffer, r, 2);
console.log(`${code} ${new TextDecoder().decode(new Uint8Array(x.memory.buffer, r + 8, len))}`);
