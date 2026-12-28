// devices.js: core Facts, `Controls.labels!`, and the words of the input block that controls.js does
// not have (packages/core/Controls.roc has their table). `boink build` puts it in a site only for an
// app whose wasm holds "boink:core.Controls+devices" or "boink:core.Facts" (zig/boink/src/site.zig).
//
// `devices(files, prefix, root, module, signal, addon, streams)`, for runtime.js, gives the handler
// `(k, num, text, body, task, ac)` of kinds 157 (labels) and 158 (facts): [status, text] or a
// promise of it.
//
// `service(canvas, root)`, for game.js, makes the host service of port 0x80000002 when a frame loop
// starts: `{ post, fill }` ("Host services" in game.js). `canvas()` is the surface element or null.
// `post(bytes)` takes the rumble and focus records of `Controls.port`. `fill(fixed, vsync, canvas,
// width, height)` runs after controls.js filled words 14 to 36 of `fixed`. Its words are 37 to 182
// (word i of the input block is word 14 + i of `fixed`), and bit 1 and up of word 36.

export function devices() {
  return () => [3, 'core.Facts and Controls.labels!: not on this host yet'];
}

export function service() {
  return { post() {}, fill() {} };
}
