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
| `test/alloc_driver.zig` | Test driver of the allocator (`tests/alloc/`) |

Who uses which part:

| User | Parts | How |
|---|---|---|
| Web block host (`platforms/web/host/host.zig`) | all | module `hostlib` (wasm32), `lib.engine` |
| Desktop adapter, Blitz (`platforms/desktop/engine/engine.zig`) | `engine/` only | module `boink_engine` (native, `build.zig:737`) |
| DVUI adapter (`platforms/dvui/host/engine/engine.zig`) | `engine/` only | module `boink_engine` (native) |

`zig build test` runs the tests of `hostlib` and of `engine/` (`build.zig:222` to `227`, `590` to `596`).

`mem.zig`, `roc.zig`, `intern.zig`, `wordbuf.zig`, `canary.zig` and `engine/lis.zig` are adapted from Joy (Apache-2.0): [licenses/joy](../licenses/joy/README.md).
