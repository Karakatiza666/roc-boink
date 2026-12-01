// Static render of a Boink app at build time, for hydration (docs 11.7).
// Usage: node scripts/prerender.mjs <app.wasm> <out.html> [flags]
// It runs `start` (init! and the mount, with no DOM) and then `render_static`
// (Html.render of the model). A release build has no static render, so the
// file is empty and the page mounts from the templates. Effects of init! do not run.
import { readFile, writeFile } from 'node:fs/promises';

const [wasm, out, flags = ''] = process.argv.slice(2);
// The wait of a direct-style task (docs 5.3, `js_wait`) is the only import. A task does not run here.
const { instance } = await WebAssembly.instantiate(await readFile(wasm), { env: { js_wait: () => 0 } });
const x = instance.exports;
const put = (s) => {
  const b = new TextEncoder().encode(s);
  const p = x.js_alloc(b.length);
  new Uint8Array(x.memory.buffer).set(b, p);
  return [p, b.length];
};
x.start(...put(flags));
const p = x.render_static();
const len = new Uint32Array(x.memory.buffer, p, 1)[0];
await writeFile(out, new TextDecoder('utf-8', { ignoreBOM: true }).decode(new Uint8Array(x.memory.buffer, p + 4, len)));
