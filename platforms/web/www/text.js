// text.js: core TextRaster on the web (packages/core/TextRaster.roc has the wire). `boink build`
// puts it in a site only for an app whose wasm holds "boink:core.TextRaster"
// (zig/boink/src/site.zig), and assets.js with it. runtime.js loads it at the first kind 149.
//
// `text(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: a promise of [status, text, body, num]. `ac.signal` aborts with
// the task. The bytes of a font come from `await streams('assets', 144, FILE, SLICE)`, which answers
// [status, text, bytes]. The pixels of a sheet become a file with `await streams('assets', 143, 1,
// '', bytes)`, which answers [status, text, , file].

export function text() {
  return () => [3, 'core.TextRaster: not on this host yet'];
}
