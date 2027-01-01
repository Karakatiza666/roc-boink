# Bind group and texture view cache (perf-010 P1, P14)

Scope: the replay of a frame list on a native host (`hostlib/gpu/gpu.zig`, G thread). Blitz (`game.rs`) and the web (`game.js`, `render.js`) copy these rules. Code: `hostlib/gpu/bindcache.zig`.

## 1. Problem

Before, each `Dispatch` record made a new bind group, and a new texture view for each texture entry. Each render pass made a new view of its color target and of its depth texture. A simulation sends 23 to 70 dispatches per step, so a frame made hundreds of driver objects.

## 2. What is cached

| Object | Key | Value |
| --- | --- | --- |
| Compute bind group (group 0 of a kernel) | see 3 | the bind group, the list serial when it was last used, the list serial when it was made |
| Texture view (default view) | resource id, resource generation | the view |

The texture view cache serves the texture entries of the bind groups (on a miss) and the color and depth attachments of the render passes. A view of a surface that is presented (`getCurrentTexture()` on the web, the swapchain texture) is never cached: it changes each frame.

Render bind groups (`Render.bind_group!`) are app handles already. They are not in this cache.

## 3. The bind group key

The key is a byte string. All numbers are little-endian.

| Part | Size | Value |
| --- | --- | --- |
| pipeline id | u32 | the handle id of the compute pipeline. Ids are never used again, so the id also names the bind group layout. |
| per binding, in the order of the kernel layout | | |
| resource id | u32 | the handle id of the buffer, texture or surface |
| resource generation | u32 | 0 for a buffer or a texture. For a surface: a number that changes each time its storage texture is made again. |
| offset | u64 | the offset of the entry in bytes; 0 for a texture |
| size | u64 | the size that the bind group entry gets, after the host's rules (the window size, or the padded buffer length); 0 for a texture |

Two dispatches with the same key use the same bind group. The binding slot is not in the key: the pipeline id fixes the slots.

The web and Blitz can use the same key. On the web a string of the numbers, joined with `,`, is a good `Map` key.

## 4. The generation counter

The device keeps one counter. Each time an object is made again under a handle id that stays, the object takes the next value of the counter.

| Event | Generation |
| --- | --- |
| buffer or texture made | 0 (its object never changes; a new object gets a new id) |
| surface storage texture made (first size, resize, a new canvas size) | next counter value |
| surface textures dropped | next counter value |

A key with an old generation never matches again. Rule 5 also removes the entry, so it does not keep the old object.

## 5. Invalidation

| Event | Action |
| --- | --- |
| A handle is freed (`free!`, the end of a task scope, the end of a surface and what it owns, the device goes) | Remove each bind group whose key has the id (as the pipeline or as a resource). Remove the views of the id. |
| A surface storage texture is made again (resize) | Bump the generation of the surface. Remove the entries of the surface id, as for a free. |
| A list fails: an error scope gives an error, or the uncaptured-error callback runs while the list is encoded (P7) | Remove the bind groups that this list made (made serial = this list). They may be error objects. |
| Device lost, device released | Remove all. |

A bind group that was set in a command encoder that is not submitted yet can be removed: the encoder keeps its own reference (WebGPU rule), so the release is safe.

## 6. Bound and eviction

| Rule | Value |
| --- | --- |
| Most bind groups | 1024 (`max_groups`) |
| Most views | 256 (`max_views`) |
| When full and a new entry comes | remove the entry with the oldest last-used list serial (a linear scan; it runs only when the cache is full) |
| Steady state | one hash of the key, no allocation, no driver call except `SetBindGroup` |

The key is built in a buffer that the cache keeps, so a hit does not allocate.

## 7. Counters

| Counter | Meaning |
| --- | --- |
| `bind_groups_made` | bind groups made by the replay of frame lists (cache misses) |
| `dispatches` | dispatch records encoded |
| `last_bind_groups`, `last_dispatches` | the same two counts for the last frame list |
| `cached_groups` | the bind groups in the cache at the end of the last list |

`Service.listStats()` gives them on the native hosts. The test "a repeated frame list makes no bind group the second time" of `gpu_test.zig` checks 0 on the second list.

## 8. The errors of command lists (P7)

G pushes no error scope. A device of wgpu-native has one stack of them for all threads, and helpers make pipelines while G works (`hostlib/gpu/pipes.zig`). `Sink` of `gpu.zig` takes the errors of one thread.

| List | Errors |
| --- | --- |
| Frame list, release build | G sets a thread-local sink while it encodes and submits the list. The uncaptured-error callback writes to the sink when it runs on G (wgpu-native calls it in the call that failed). An error before the submission: nothing is submitted, the report is `CommandInvalid(0xFFFFFFFF, text)`, the reads answer 9, the new bind groups of the list go. An error that only the submission finds: the same report and status 9. |
| Frame list, Debug build | The sink ends before the submission. An error of the submission counts in `Service.uncapturedErrors` (`Options.frame_scopes`, null: on in Debug). |
| Task list (kinds 125, 136) | As in a Debug build. |

Errors in the sink do not count in `Service.uncapturedErrors`.

On the web the same rule is: no `pushErrorScope` for a frame list; an `uncapturederror` event while the list is encoded (a flag set around the encode) gives the report.

Web only: the replay writes buffer and texture data with `queue.writeBuffer` and `queue.writeTexture` straight from wasm memory, before the submit. If the GPU library rejects a list that the host check passed, these bytes still land. The list is not all-or-nothing there.

## 9. What to measure later

See `.tmp/perf/measure-later.md` of the perf-010 work: CPU time of the G thread per frame on phys-gpu 3D, before and after.
