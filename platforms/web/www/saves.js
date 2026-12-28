// saves.js: core Saves on the web (packages/core/Saves.roc has the wire). `boink build` puts it in a
// site only for an app whose wasm holds "boink:core.Saves" (zig/boink/src/site.zig). runtime.js
// loads it at the first kind 159.
//
// `saves(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: a promise of [status, text, body, num]. `prefix` keeps the names
// of two apps of one origin apart, as for `Stored`. `ac.signal` aborts with the task.

export function saves() {
  return () => [3, 'core.Saves: not on this host yet'];
}
