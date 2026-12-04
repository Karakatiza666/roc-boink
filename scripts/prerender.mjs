// Static render of a Boink app at build time, for hydration (docs 11.7).
// Usage: node scripts/prerender.mjs <app.wasm> <out.html> [flags]
// It runs `start` (init! and the mount, with no DOM) and then `render_page`
// (Html.render of the model). A release build has no static render, so the
// file is empty and the page mounts from the templates. Effects of init! do not run.
import { readFile, writeFile } from 'node:fs/promises';

const [wasm, out, flags = ''] = process.argv.slice(2);
// No task runs here: each import (`js_wait`, the wait of a direct-style task, docs 5.3; `js_io`,
// the start of an await's task) does nothing, so an await renders its pending part.
const mod = await WebAssembly.compile(await readFile(wasm));
const env = Object.fromEntries(WebAssembly.Module.imports(mod).filter((i) => i.kind === 'function').map((i) => [i.name, () => 0]));
const instance = await WebAssembly.instantiate(mod, { env });
const x = instance.exports;
const put = (s) => {
  const b = new TextEncoder().encode(s);
  const p = x.js_alloc(b.length);
  new Uint8Array(x.memory.buffer).set(b, p);
  return [p, b.length];
};
x.start(...put(flags));
// The page render (`Html.render`, with the region markers of hydration, M9) where the check
// host has it; else the law's.
const p = (x.render_page ?? x.render_static)();
const len = new Uint32Array(x.memory.buffer, p, 1)[0];
await writeFile(out, new TextDecoder('utf-8', { ignoreBOM: true }).decode(new Uint8Array(x.memory.buffer, p + 4, len)));
