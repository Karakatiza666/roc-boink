// assets.js: core Asset on the web (packages/core/Asset.roc has the wire). `boink build` puts it in
// a site only for an app whose wasm holds "boink:core.Asset.open!" or "boink:core.TextRaster"
// (zig/boink/src/site.zig). runtime.js loads it at the first kind 143 to 147.
//
// `assets(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: [status, text, body, num], or a promise of it. The runtime
// copies `body` into the wasm memory at once, so it can be a view of a kept file. `ac.signal` aborts
// with the task. `close!` (147) does not wait: it has no `ac`, and nobody reads its answer.
//
// - The files of the app are in `../assets/` from this file (`import.meta.url`): `dist/assets/` of a
//   site. A single web file has none.
// - `streams['=gpu']?.env` is the handle table of gpu.js for `upload!`: `get(id, 'buffer')` and
//   `get(id, 'texture')` give a handle with `obj`, `device()` the GPUDevice. Undefined: no GPU (6).
// - Other add-ons use the kinds below and nothing else of this file: `await streams('assets', 144,
//   file, slice)` gives the bytes of a slice, `streams('assets', 143, 1, '', bytes)` makes a file.

export function assets() {
  return () => [3, 'core.Asset: not on this host yet'];
}
