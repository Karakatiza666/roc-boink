# Upstream

This directory is a fork of [niclas-ahden/joy](https://github.com/niclas-ahden/joy).

| Item | Value |
|---|---|
| Upstream commit | `48bc95e0b824364104b8731104a2c326da7c414e` (tag 0.34.0 plus README commits, 2026-10-07) |
| Upstream license | UPL-1.0 (`LICENSE`) |

## Changes from upstream

| Change | Reason |
|---|---|
| Host ported from Rust to Zig 0.17 (`host/host.zig`) | One toolchain. The original is kept in `host/rust-reference/` to port upstream fixes |
| ABI from `roc glue` with ZigGlue (`host/roc_platform_abi.zig`) | Replaces the hand-written Rust ABI file |
| Build and test driven by the root `build.zig` | Replaces `build.roc`, `tests.roc`, `watch.roc`, `bundle.roc`, `e2e.roc` and their helpers `Args.roc`, `Util.roc` (they need rustc). `scripts/e2e.sh` replaces `e2e.roc` |
| Playwright 1.64.0 and its headless Chromium in `tools/` | Installed by `scripts/fetch-tools.sh`. Upstream got them from the nix devShell |
| Removed `.github/`, `flake.nix`, `flake.lock` | Not used in this monorepo |
| Roc nightly `2026-10-11-7d256b9`, not the `2026-10-06-c34079d` that `README.md` names | Latest nightly. The generated ABI is the same |
| basic-cli 0.29.0, not 0.28.0, in the e2e tests and the todomvc scripts | 0.28.0 does not type-check on nightly 2026-10-11 |
| Stack canary also works when the linker puts the stack first (`../../hostlib/canary.zig:13`, `writeStackCanary`) | The 2026-10-11 linker puts the stack at address 0 and the data after it. The old floor sum underflowed and no canary was written |
| Shared code moved to `../../hostlib/`: raw memory access, allocator and spans, `roc_*` callbacks, `js_alloc`, `strCopied`/`strFromParts`, stack canary, `WordBuf`, log queue, string interning, the LIS step of `diffChildren` | The block host of `../../platforms/shpadoinkle/` uses the same code. `host/host.zig:14-51` imports it under the old names, and `diffChildren` calls `lib.lis.markStay` (`host/host.zig:1090`). Behavior is the same: 443/443 harness checks and 28/28 browser tests pass. `host.wasm` grew from 32,203 to 32,681 bytes |
| `../../hostlib/alloc.zig` (`roc_alloc`, `roc_realloc`) and `../../hostlib/roc.zig:58` count the bytes Roc allocates (`ROC_BYTES`) | The block host reports it as `stat_write` (copy check). The Joy host does not read it. `host/host.zig` did not change in step 4 |
| `../../hostlib/alloc.zig` counts the live heap bytes (`LIVE_BYTES`) only when the build option `track_live` is set | Only the check host of `../../platforms/shpadoinkle/` sets it (leak check). The Joy host does not count, so it does not pay for it. `host.wasm` is 32,917 bytes now |
| The allocator is a port of the roc-cloudflare-workers allocator (4 KB units with segment tables, size classes per page, best fit for large blocks, runs joined at each free, up to 4 GiB), in place of upstream's size-class free lists over a bump heap, which never reuse the memory of a block grown by realloc. The Joy host builds it with `block_header`: each block keeps the 16-byte header (capacity, seal, requested end) that `lazySame` reads, and an in-place realloc now updates the requested end | Same tests pass. An app is about 6.3 KB larger (counter 26,487 to 32,739 bytes) |

## Not wired yet

| Item | Note |
|---|---|
| `joy_bench` host build | `bench_phase_ms` always returns 0 in the Zig host |
| Platform bundle (`bundle.roc`) | Not needed while apps use the local platform path |

## Port an upstream host change

1. Diff the upstream `host/host.rs` against `host/rust-reference/host.rs`.
2. Apply the same change to `host/host.zig`. Its sections and names follow the Rust file. A change to the allocator, canary, Roc callbacks, buffers or interning goes to `../../hostlib/` (both hosts use it).
3. If the platform types changed, regenerate the ABI:
   `ulimit -s unlimited; tools/roc/roc glue <roc-src>/src/glue/src/ZigGlue.roc platform/host platform/platform/main.roc`
4. Copy the new upstream file to `host/rust-reference/`, then run `zig build test`.
