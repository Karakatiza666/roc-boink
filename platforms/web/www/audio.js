// audio.js: core Audio on the web (packages/core/Audio.roc has the wire). `boink build` puts it in
// a site only for an app whose wasm holds "boink:core.Audio.open!" (zig/boink/src/site.zig). The
// policy of that site has `worker-src 'self'`. runtime.js loads it at the first kind 153 to 156.
//
// `audio(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: [status, text, body, num], or a promise of it. `free!` (155) and
// `send!` (156) do not wait: they have no `ac`, and nobody reads their answer. `ac.signal` aborts
// with the task, `signal` when the app ends.
//
// - `open!` puts the host service of port 0x80000001 into the `ports` of game.js ("Host services"
//   there): `const hub = (root[Symbol.for('boink.services')] ??= {})`, then
//   `(hub.ports ??= new Map()).set(0x80000001, { post, fill })`. `post(bytes)` takes the same bytes
//   as `send!`. `fill(fixed)` writes words 192 to 196 (packages/core/Frame.roc `decode`).
// - The bytes of a clip come from `await streams('assets', 144, FILE, SLICE)`, which answers
//   [status, text, bytes].
// - The page, the worklet and the decoder worker are this one file. The scope tells which it is, so
//   nothing at the top level may need a page. A site with this file has its wasm files beside it:
//   `audio.H.js` has `audio.H.mixer.wasm` and `audio.H.decode.wasm`, from the files
//   `audio.mixer.wasm` and `audio.decode.wasm` of this folder. So a URL is
//   `import.meta.url.replace(/js$/, 'mixer.wasm')`.
// - In a single web file `import.meta.url` is the page, and there are no wasm files: `open!` is 3.

export function audio() {
  return () => [3, 'core.Audio: not on this host yet'];
}
