# hostlib

Host code in Zig. The web block host uses all of it, the native hosts use the engine and the store. The entry is `hostlib/root.zig`.

| File | Content |
|---|---|
| `engine/` | The shared engine: template compiler, blocks, precompiled hole tracking, keyed reconcile, LIS. See [engine/README.md](engine/README.md) |
| `alloc.zig` | The wasm32 allocator (a port of the roc-cloudflare-workers allocator). Units of 4 KB, heap up to 4 GiB |
| `roc.zig` | Roc runtime callbacks, the host context for erased-callable calls, the console log queue, `RocStr` values from JS bytes |
| `mem.zig` | Raw memory access and the Roc string layout on wasm32 |
| `intern.zig` | String interning for names in a command protocol |
| `wordbuf.zig` | Growable `u32` word buffers: the command buffer, the effect queue, the log queue |
| `canary.zig` | Stack overflow canary. `STACK_SIZE` must equal `--wasm-stack-size` in the build |
| `store.zig` | Storage (local and session areas) and picked files of a native host, with its `Hooks` (allocator, write-back, fatal). Not in `root.zig`: module `store` of the macOS adapter (`build.zig`, `hostStore`); its tests run in `zig build test-native` |
| `anim/` | The animation specs of the mobile hosts: `spec.zig` (parser, limits, the values at a time, the track sum of the oracle), `curve.zig` (Bezier, spring), `c.zig` and `boink_anim.h` (the C entry `boink_anim_parse`, `boink_anim_reason`; static libraries for both Android ABIs and for iOS and its simulator). Not in `root.zig`: module `anim_spec` of the macOS test host; its tests are `zig build anim-test` |
| `gpu/` | The GPU kinds 120 to 131 of the native hosts on `wgpu-native` (`docs/design/gpu-worker-design.md` 6.8): `gpu.zig` (the GPU thread, `Service`: `start`, `submit`, `take`, `wait`, `cancel`, `free`, `endScope`, `surfaceReady`, `surfaceResized`, `surfaceGone`, `stop`), `table.zig` (the handle table, owners, pipeline cache, wire forms), `licenses/` (texts for `scripts/wgpu-licenses.py`). Not in `root.zig`; its tests are `zig build -Dgpu gpu-zig-test` |
| `media/` | Files, uploads, sounds and saves (the kinds 143 to 147, 153 to 156 and 159) of the native hosts: `libboink_media` with the C table of `api.zig` over `media.zig`. The mixer, the sound device and the decoders of sounds are a library of their own, `libboink_audio` (`audio_api.zig` over `audio.zig`), which `libboink_media` finds in an app that calls `Audio.open!`. The decoders of `pack/` and of PNG and JPEG are `libboink_packs` (`packs_api.zig` over `packs_export.zig`), for an app that calls `Asset.open!`. `mixer.zig` and `decode.zig` are also the audio wasm of the web platform. Not in `root.zig`; its tests are `zig build media-test`, and `zig build media-libs` builds them for each target |
| `pack/` | The codecs of the engine for the slices of asset packs. `pack.zig` has the table of the decoders, by kind and version, and says how to add one. `texture.zig` makes a packed picture into the texels or the GPU blocks of a texture, with the encoders of `blocks.zig`. `wasm.zig` is for a worker of the web platform. Not in `root.zig`. Its tests are `zig build pack-test` |
| `test/alloc_driver.zig` | Test driver of the allocator (`tests/alloc/`) |

Who uses which part:

| User | Parts | How |
|---|---|---|
| Web block host (`platforms/web/host/host.zig`) | all | module `hostlib` (wasm32), `lib.engine` |
| Desktop adapter, Blitz (`platforms/blitz/engine/engine.zig`) | `engine/` only | module `boink_engine` (native, `build.zig:737`) |
| DVUI adapter (`platforms/dvui/host/engine/engine.zig`) | `engine/` only | module `boink_engine` (native) |

`zig build test` runs the tests of `hostlib` and of `engine/` (`build.zig:222` to `227`, `590` to `596`).

`mem.zig`, `roc.zig`, `intern.zig`, `wordbuf.zig` and `canary.zig` are adapted from Joy (Apache-2.0): [licenses/joy](../licenses/joy/README.md).
