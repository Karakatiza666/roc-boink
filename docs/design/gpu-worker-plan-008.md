# GPU compute and Roc workers: the plan for 0.0.8 (stage 1)

Row GPU0. Date: 2026-12-22. Status: plan, nothing built.
Source: `docs/design/gpu-worker-design.md` (here "the design"), stage 1 only. Stage 2 (`gpu-game-design.md`) is not scheduled; this plan keeps its frozen parts (kinds, usages, one handle table per host).
Base: `next-008` at e9fa4406. Facts with a file and line were read at that commit.

## TL;DR

- 21 rows, GPU1 to GPU21. Row GPUS0 (spike S0, web GPU, branch `008-gpus0`) runs now; GPU1 turns it into the product.
- Round 1 (web, Blitz, packages, the status 3 answer on every host) and `core.Worker` on every host fit 0.0.8 beside the open rows. Most of it can be proven on this machine. Blitz needs a CI workflow or a Rust toolchain (section 2).
- Round 2 (Android, macOS, DVUI on `wgpu-native`) needs a new external download (section 3) and, for DVUI, a new render module of 700 to 1,000 lines plus a patch of DVUI's SDL backend. Recommendation: DVUI's render module (design 6.11) is a separate decision; 0.0.8 does spike S3 only (question U2).
- The WGSL translator (milestone M3) needs the reify compiler, which this machine does not have and which is not the pinned nightly. Recommendation: 0.0.8 ships hand-written WGSL kernels; the translator comes later (question U3).
- The design has 9 statements that the code now contradicts (section 7). The largest: Blitz and the shared macOS engine (macOS, Android, iOS) also answer status 0 for an unknown kind, and iOS is now an app platform.

## 1. Rows for 0.0.8

Size: S (under a day of agent work), M, L, XL. "Here" is this machine (Linux x64, no cargo). Step names in `code` exist today unless marked "new".

### 1.1 Round 1: web, Blitz, the status 3 answer, the Worker

| Row | What (design item) | Files | Gates | Depends on | Size | Model | Proven where |
| --- | --- | --- | --- | --- | --- | --- | --- |
| GPUS0 | S0: web GPU spike (running, manager) | `packages/core/{GpuDevice,Gpu}.roc` (local core path), `platforms/web/www/gpu.js`, `runtime.js` branch, a demo app | its own (spike) | - | M | (running) | here, headless Chromium |
| GPU1 | S0 to product: the two modules in `core` (exposes, docs), kinds 120 to 131 on the web, `noWait` for kinds 127, 140, 142 (`host.zig:938` covers only kinds below 96), the kind registry in `docs/gpu/DESIGN.md` 5.3, the shared GPU spec list (design 9.1, GPU part) | `packages/core/{GpuDevice,Gpu,main}.roc`, `platforms/web/{host/host.zig,www/runtime.js,www/gpu.js}`, `tests/spec/specs/gpu_*.scm`, `docs/gpu/DESIGN.md` | `boink-test`, `test-native`, `spec-web-build`, `spec-web`, `e2e-templates-1` to `-4`, `release` (core bundle), new `spec-web-gpu` (the GPU specs, Chromium with WebGPU on SwiftShader) | GPUS0 | M | Sonnet | here (the Playwright headless shell has `libvk_swiftshader.so`; WebGPU on it is unverified, GPUS0 finds out); Safari 26 in `macos.yml` job `safari` |
| GPU2 | D0 on every host that is not the web: status 3 with `not on <host>` for kinds 120 to 149. DVUI (`tasks.zig:2915` default answers 0), Blitz (`tasks.rs:2292` to `:2295` answers 0), the shared engine of macOS, Android, iOS (`macos/engine/tasks.zig:671` to `:675` answers 0) | `platforms/dvui/host/tasks.zig`, `platforms/blitz/host/src/tasks.rs`, `platforms/macos/engine/tasks.zig`, spec `tests/spec/specs/gpu_unsupported.scm` | `spec-dvui-1` to `-3`, `dvui-test-engine`, `macos-linux-test`, `macos-linux-spec`, `android-linux-test`, `ios-core-test`; Blitz: `spec-blitz-1` to `-3` (CI) | GPU1 | S | Haiku | here; Blitz on the workflow of section 2 |
| GPU3 | S1 and the Worker on the web: `core/Worker.roc`, `jobs ?:` in `core.App`, `roc_job` in `web/main.roc` `provides`, new web glue, an exported job entry in `host.zig` (writes the canary first, section 5), `www/jobs.js` (dedicated workers, design 7.4) | `packages/core/{Worker,App,main}.roc`, `platforms/web/{main.roc,host/host.zig,host/roc_platform_abi.zig,www/jobs.js,www/runtime.js}` | `scripts/glue.sh --check web`, `test-native`, `spec-web`, `e2e-templates-1` to `-4`, spec `worker.scm` (a job, a 1 s timeout of a 10 s loop, a cancel, an unknown name) | GPU1 (core files) | M | Sonnet | here |
| GPU4 | `roc_job` on the shared engine: a byte-job module beside `workers.zig` with no import of the macOS root (design 7.2, 7.5), kinds 140 to 142, `roc_job` in the `provides` of macOS, Android and iOS, new glue (iOS must equal macOS byte for byte, `scripts/glue.sh:13`) | `hostlib/jobs/` (new), `platforms/macos/engine/{workers,tasks,root}.zig`, `platforms/{macos,android,ios}/main.roc`, `platforms/macos/engine/roc_platform_abi.zig` | `scripts/glue.sh --check macos android ios`, `macos-linux-test`, `macos-linux-spec`, `android-linux-test`, `android-runtime-test`, `ios-core-test`, `ios-engine`; spec `worker.scm` on the macOS Linux test host | GPU3 | L | Opus (medium) | here (Linux test hosts); the Android emulator; `ios.yml` (simulator) and `macos.yml` (runner) |
| GPU5 | D2: the Worker on DVUI: atomic `live` and `total` (`dvui/host/roc.zig:26` to `:37`), the job hook in `roc_alloc`, `roc_realloc`, `roc_crashed`, `roc_job` in `dvui/main.roc` and its glue, kinds 140 to 142 over GPU4's module | `platforms/dvui/{main.roc,host/roc.zig,host/tasks.zig,host/roc_platform_abi.zig}` | `scripts/glue.sh --check dvui`, `dvui-check`, `dvui-test-engine`, `spec-dvui-1` to `-3`, `dvui-tpl`, `dvui-release` for the 4 targets (`-Ddvui-target`) | GPU4, DV19 merged | M | Sonnet | here (Linux x64); `dvui-targets.yml` jobs `x64mingw-tasks`, `arm64glibc`, `arm64mac` |
| GPU6 | S2: Blitz display spike: feature `custom-widget`, `GpuSurfaceWidget`, `data-gpu` on a canvas, a gradient | `platforms/blitz/host/{Cargo.toml,src/blitzview.rs,src/gpu_surface.rs}` | `blitz-host`, `blitz-window` (Xvfb and lavapipe), a new `scripts/blitz.sh gpu-surface` | section 2 decision | M | Sonnet | section 2 |
| GPU7 | M1: Blitz GPU kinds 120 to 131 on Vello's device, on the main stack (`call_on_main`); a device of its own when no window exists (headless, section 7 item 8) | `platforms/blitz/host/src/{gpu_compute.rs,tasks.rs}` | `blitz-test-1` to `-3`, `spec-blitz-1` to `-3`, `spec-blitz-mutants-1`, `-2`, the GPU specs of GPU1 | GPU1, GPU6 | L | Sonnet | section 2 (lavapipe on a GitHub Linux runner) |
| GPU8 | M2: the Blitz Worker: a per-thread stack guard (`blitz/sched/src/guard.rs:75` to `:86`), a Rust pool that follows `workers.zig`, `roc_job` and the Rust glue | `platforms/blitz/sched/src/{guard,fiber}.rs`, `platforms/blitz/host/src/{roc,jobs}.rs`, `platforms/blitz/main.roc`, `platforms/blitz/host/src/roc_platform_abi.rs` | `scripts/glue.sh --check blitz`, `blitz-test-1` to `-3` (fiberpf), `spec-blitz-1` to `-3`, spec `worker.scm` | GPU3 | L | Opus (medium) | section 2 |

### 1.2 Packages and the app

| Row | What (design item) | Files | Gates | Depends on | Size | Model | Proven where |
| --- | --- | --- | --- | --- | --- | --- | --- |
| GPU9 | M4: `floatexp` and `bigfloat`, tests against F64 and known digits | `packages/floatexp/`, `packages/bigfloat/` | new `gpu-packages-test` (`roc test` of each package, `--opt=speed` timing of a 1e4-digit product) | - | M | Sonnet | here |
| GPU10 | M5 without M3: `mandelbrot` with hand-written WGSL kernels as `Gpu.Kernel` records, the CPU twin `step` of each kernel, `render!` generic over `g.Compute(p, b, e)`, a CPU fake handle, the two-package `where` fixture | `packages/mandelbrot/`, `tests/unit/where_pkg/` | `gpu-packages-test`; a GPU readback test (GPU against the CPU twin, tolerances from measurement) in `spec-web-gpu` | GPU1, GPU9, U3 | L | Sonnet | here |
| GPU11 | M6: the app on web and Blitz (pan, zoom, progressive passes, orbit reuse); the orbit job on the Worker | `examples/mandelbrot/` (web), `examples/blitz/mandelbrot/` | `web-apps`, `spec-web-gpu` (a spec of the app), Blitz: `spec-blitz` (CI) | GPU3, GPU7, GPU10 | M | Sonnet | here (web); section 2 (Blitz) |
| GPU12 | M3: the `wgsl` translator, `Interp` with loops, differential tests (only if U3 says "in 0.0.8") | `packages/wgsl/` | new `wgsl-test` with the reify compiler | U3 | XL | Opus (medium) | needs the reify nightly (not here) |

### 1.3 Round 2: `wgpu-native` hosts

| Row | What (design item) | Files | Gates | Depends on | Size | Model | Proven where |
| --- | --- | --- | --- | --- | --- | --- | --- |
| GPU13 | `wgpu-native` pin and fetch, license list; `hostlib/gpu/gpu.zig` over `webgpu.h` with its GPU thread, handle table, owners and pipeline cache (design 6.8 placement rule); a Linux x64 compute round trip | `build.zig.zon` (lazy entries) or `scripts/fetch-wgpu.sh`, `hostlib/gpu/`, `build.zig`, `scripts/wgpu-licenses.py` (new, as `accesskit-licenses.py`) | new `gpu-zig-test` (unit tests; a doubling kernel on a Vulkan ICD: the SwiftShader ICD of the Playwright shell here, lavapipe on CI) | U4 | L | Opus (medium) | here (unverified: SwiftShader ICD outside Chromium); a GitHub Linux runner |
| GPU14 | M7: Android: `gpu.zig` in the Android engine, the `gpu-surface` composable (`AndroidExternalSurface`, present in foundation 1.9.4 of the BOM), the `ANativeWindow` through JNI, kinds 120 to 131 | `platforms/android/{engine/jni.zig,engine/root.zig,host/.../Views.kt,host/.../GpuSurface.kt}`, `packages/mobile` schema | `android-linux-test`, `android-runtime-test`, `scripts/apk.sh`; new device group `gpu` of `android-device` | GPU13, GPU2 | L | Sonnet | Android emulator (Vulkan in a headless emulator is unverified); the Pixel (needs approval, U6) |
| GPU15 | M8: macOS: `gpu.zig` in the macOS engine, `ui-gpu-surface` with a `CAMetalLayer` | `platforms/macos/{engine/root.zig,host/Views.swift,host/GpuSurface.swift}` | `macos-linux-test`, `macos-engine-test`; new `macos.yml` job `gpu` | GPU13, GPU14 | M | Sonnet | `macos.yml` on a `macos-ci-*` branch (runner Metal support unverified) |
| GPU16 | S3: DVUI surfaces spike: a `wgpu-native` surface on an SDL window, cleared; Vulkan and GL, X11 and Wayland; D3D12 and WARP; `SDL_Metal_CreateView` | a probe under `.tmp/` and one workflow job; no product change | the spike's pass criteria (design 10.4) | GPU13 | M | Sonnet | here (Xvfb with the SwiftShader ICD, X11 only); `dvui-targets.yml` jobs for Windows and macOS |
| GPU17 | M9: DVUI D1: the render module `dvui/host/wgpu_render.zig`, the `sdl.zig` routing (Boink `.custom` copy or a patch), one surface per window, `Mailbox` or `Immediate`, the `gpu` prop on `Dvui.canvas` (`packages/dvui/Dvui.roc:1292`) and its schema entry, kinds 120 to 131 | `platforms/dvui/host/{wgpu_render.zig,sdl_wgpu.zig,widgets.zig,loop.zig,windows.zig,tasks.zig}`, `build.zig` `addDvui`, `packages/dvui/{Dvui.roc,boink.zon}` | the whole DVUI window suite on the new renderer (`dvui-test-walk -Ddvui`, `spec-dvui-walk -Ddvui`, `dvui-smoke`, `dvui-release-smoke`), screenshots against the SDL renderer, frame times with a ReleaseFast host | GPU16, U2 | XL | Opus (medium) | here partly (Xvfb, SwiftShader ICD); `dvui-targets.yml` |
| GPU18 | M10: DVUI GPU on Windows and macOS, `wgpu-native` in the 4-target DVUI bundle and its licenses | `scripts/{release-dvui,package-dvui}.sh`, `.github/workflows/{dvui-targets,macos}.yml` | `release-dvui` (bundle, check, mutants: a target without `libwgpu_native.a`, without its license section), the workflow jobs | GPU17 | M | Sonnet | `dvui-targets.yml`, `macos.yml` `release-bundle` |

### 1.4 Close

| Row | What | Files | Gates | Depends on | Size | Model | Proven where |
| --- | --- | --- | --- | --- | --- | --- | --- |
| GPU19 | Blitz CI workflow (section 2, option B) | `.github/workflows/blitz-ci.yml` (new) | a green run on a `blitz-ci-*` branch | U1 | S | Sonnet | GitHub `ubuntu-latest` |
| GPU20 | Docs: GUIDE section "GPU compute and workers", RECIPES (no GPU, no WebGPU), `docs/gpu/DESIGN.md` 5.3 and 6.1 (job threads), CHANGELOG lines, the design's corrections of section 7 | `docs/GUIDE.md`, `docs/RECIPES.md`, `docs/gpu/DESIGN.md`, `docs/design/gpu-worker-design.md`, `CHANGELOG.md` | markdown check; `cookbook-files.py check` | the rows that ship | S | Haiku | here |
| GPU21 | Gate: the shared GPU and Worker spec list on each host that ships, sizes (`perf/sizes.tsv`: core, web counter unchanged, Android APK, DVUI bundle) | `perf/*.tsv` | every gate above on one commit | all | M | Sonnet | here and the workflows |

### 1.5 Order and parallel work

| Wave | Rows | Note |
| --- | --- | --- |
| 1 | GPUS0, GPU9, GPU19 | independent of every open row |
| 2 | GPU1, GPU13 | GPU1 after GPUS0; GPU13 after U4 |
| 3 | GPU2, GPU3, GPU6, GPU10, GPU16 | GPU6 after U1 |
| 4 | GPU4, GPU7, GPU8, GPU14 | GPU4 after the open mobile rows that change `macos/engine/tasks.zig` (section 4) |
| 5 | GPU5, GPU11, GPU15 | GPU5 after DV19 |
| 6 | GPU17, GPU18 | only if U2 is "in 0.0.8" |
| 7 | GPU20, GPU21 | last, before DV11 and DV12 |

## 2. Blitz parts (S2, M1, M2) with no Rust toolchain here

Facts: `cargo`, `rustc` and `rustup` are absent here. The Blitz gates (`blitz-host`, `blitz-test-1` to `-3`, `spec-blitz-1` to `-3`, `spec-blitz-mutants-1`, `-2`, `blitz-window`, `blitz-windows`) are `scripts/ci.sh` steps (`ci.sh:269` to `:335`). No GitHub workflow runs them. `blitz-targets.yml` builds the release on `ubuntu-latest` with `rustup` (`blitz-targets.yml:59` to `:65`) and then only smoke-tests the bundle on arm64 Linux and Windows (`scripts/blitz-target-smoke.sh`). The 0.0.8 rows EF0 and EF1+EF2 also left Blitz unbuilt and unspecced for the same reason.

| Option | How | Cost | Proves |
| --- | --- | --- | --- |
| A | The user installs `rustup` here (stable, plus the targets of `blitz-targets.yml`) | about 1.5 GB; `scripts/cargo-deps.sh` downloads the Blitz crates once; each `blitz-host` build is long under the load of parallel rows | every Blitz step except the GPU window steps (no Vulkan driver here; the SwiftShader ICD of the Playwright shell is unverified for wgpu) |
| B | A new workflow `blitz-ci.yml` (GPU19): `ubuntu-latest`, `scripts/fetch-tools.sh`, `scripts/blitz.sh host-deps`, `host`, then the steps above; `apt-get install mesa-vulkan-drivers xvfb` for lavapipe; run by hand and on push of `blitz-ci-*` branches (the user allows temporary branches until 0.0.8 is out) | one Sonnet row (S); 1 to 2 hours of runner time per run | every Blitz step, also the GPU window steps on lavapipe; also the Blitz part of EF0 and EF1+EF2 |
| C | The user's own machine runs `scripts/ci.sh --only` for the Blitz steps before the release | user time | as A, with a real GPU |

Recommendation: B for the rows, C once at the release gate. A is not needed if B works.

## 3. External downloads

### 3.1 `wgpu-native`

Release v29.0.1.1 (2026-06-23, the latest, read with `gh api` on 2026-12-22). License: MIT or Apache-2.0 (the repository has `LICENSE.MIT` and `LICENSE.APACHE`). The zip files have no license file and no list of the Rust crates inside: the release must take both from the source at the tag (its `Cargo.lock`).

| Boink target | Asset | Zip size (B) | Note |
| --- | --- | --- | --- |
| DVUI x64glibc | `wgpu-linux-x86_64-release.zip` | 15,962,605 | built on manylinux_2_28 (glibc 2.28): fits the x64glibc stubs |
| DVUI arm64glibc | `wgpu-linux-aarch64-release.zip` | 15,755,874 | manylinux_2_28 |
| DVUI x64mingw | `wgpu-windows-x86_64-gnu-release.zip` | 15,532,029 | the GNU ABI, as `x64mingw` |
| DVUI and macOS arm64mac | `wgpu-macos-aarch64-release.zip` | 13,733,288 | `MACOSX_DEPLOYMENT_TARGET` 10.13 |
| Android arm64-v8a | `wgpu-android-aarch64-release.zip` | 16,070,672 | built with NDK r29; Boink uses NDK 27.2 (a link check is part of GPU14) |
| Android x86_64 (emulator) | `wgpu-android-x86_64-release.zip` | 16,192,353 | as above |
| iOS (not in 0.0.8) | `wgpu-ios-aarch64-release.zip`, `-simulator-` | 13,593,993, 13,624,882 | for a later row |

Each zip has `include/webgpu/{webgpu.h,wgpu.h}`, `lib/libwgpu_native.a` and the shared library (`Makefile` of the tag, lines 56 to 91). The linked size in a host is not measured: GPU13 measures it.

| Topic | Proposal |
| --- | --- |
| Where pinned | `build.zig.zon`, one lazy entry per asset (URL and Zig package hash), as `dvui` is pinned today. Only the GPU steps fetch them. Alternative: `scripts/fetch-wgpu.sh` with SHA-256 sums, as `scripts/fetch-tools.sh` |
| License files | `scripts/wgpu-licenses.py` (new, on `scripts/crate_licenses.py`): `cargo tree --locked` of the wgpu-native source at the tag, as `accesskit-licenses.py`. It needs `cargo`, so it runs in the release job on `ubuntu-latest`; here a release run lacks the list, as it lacks the AccessKit list today (DV16) |
| DVUI bundle | `targets/<t>/libwgpu_native.a` for the 4 targets, window host only, plus the license section; the license check (`release-dvui.sh`) covers it |
| Android | the `.so` in `jniLibs` of an app that uses `GpuDevice`, loaded by `dlopen` at the first kind 120, so other apps do not grow (design 12, size risk). Proposal; GPU14 decides with a measurement |
| macOS | the same `dlopen` rule from the app bundle; the static archive in the macOS platform bundle only if the user wants no extra file |

### 3.2 Other downloads

| Item | Needed by | Note |
| --- | --- | --- |
| The reify nightly (`nightly-reify-2026-12-17-5d267c7`, design 9) | GPU12 only | not the pin; prebuilt hosts against it are unverified (design 12, first risk) |
| `mesa-vulkan-drivers`, `xvfb` (apt) | GPU19, GPU13, GPU16 on GitHub runners | not here; here the Playwright shell's SwiftShader ICD may serve |
| none | GPU1 to GPU5, GPU9 to GPU11 | no new download |

### 3.3 The DVUI render module (design 6.11, D1): in 0.0.8 or not

| Option | Content in 0.0.8 | Cost | Risk to 0.0.8 |
| --- | --- | --- | --- |
| R1 | All of D1 and M10: GPU16, GPU17, GPU18 | XL plus M plus M; 2 Opus rows; the whole DVUI window suite again on a new renderer on 4 targets, while the DVUI ports (DV18 to DV21) are not yet run on Windows and macOS runners; the bundle gains 4 `wgpu-native` archives; DVUI then needs a GPU adapter to open any window (design 6.13) | high: DVUI's release already waits for the Windows port (Q-B4) |
| R2 | None: DVUI answers status 3 for kinds 120 to 133 (GPU2) and gets the Worker (GPU5) | 0 | none |
| R3 | R2 plus spike S3 (GPU16), no product change | M, Sonnet | low: the spike does not block the release |

Recommendation: R3. D1 is a separate decision for 0.0.9, with the spike's findings.

## 4. Conflicts with open rows

### 4.1 Files

| Shared file | Open rows | Rule |
| --- | --- | --- |
| `packages/core/main.roc` (exposes) | EF3, EF4 (Ctx, Io, Writer), K4 (Timeline) | GPU1 and GPU3 add names only; a one-line rebase |
| `packages/core/App.roc` | none known; SR rows may add fields | GPU3 adds `jobs ?:` only; read the `?:` rule at `App.roc:22` to `:25` |
| `packages/core/Io.roc`, `Writer.roc` | EF4 (`Io.placed_access`, `Writer.placed`) | the GPU rows do not change them: the modules use `Io.op!` (`Io.roc:460` to `:461`) as they are |
| `packages/core/Ctx.roc` | EF3 | no GPU change |
| `zig/boink/src/gen.zig` | EF3, EF4, WI rows | no GPU change; a `jobs` field needs no boink change (boink writes `ops` only, DV13) |
| `docs/gpu/DESIGN.md` 5.3 | EF, NV, DV docs | GPU20 adds rows to the kind table only |
| `platforms/web/www/runtime.js`, `host/host.zig` | NV rows (router), EF3 (route specs) | GPUS0 and GPU1 add one branch at `runtime.js:2467` and the `noWait` bits; small rebases |
| `platforms/macos/engine/tasks.zig`, `workers.zig` | MD, MI, NV10 to NV12, K3, K5 (mobile and macOS rows) | GPU2 adds one `120...149` arm; GPU4 waits until the open mobile rows that change these files merge |
| `platforms/{macos,android,ios}/main.roc` and the glue | MD (dev mode), MI | GPU4 after them; iOS glue must equal macOS (`scripts/glue.sh --check ios`) |
| `platforms/android/host/.../Views.kt`, `packages/mobile` schema | NV8, NV11, GP rows | GPU14 adds one `when` arm and one element |
| `platforms/dvui/host/tasks.zig`, `roc.zig`, `main.roc` | DV rows, K6 | GPU2 and GPU5 after DV19 and DV13 |
| `platforms/dvui/host/widgets.zig`, `loop.zig` | DV3, DV15, K6 | only GPU17 (R1) |
| `build.zig` `addDvui`, `scripts/release-dvui.sh` | DV21 (merged), DV12 | only GPU18 (R1) |
| DV11 (DVUI docs) | DV11 | GPU20 writes the DVUI line ("GPU kinds: not on DVUI in 0.0.8") into DV11's text if DV11 is open; else after it |
| DV12 (DVUI gate) | DV12 | GPU2 and GPU5 merge before DV12, so its gate covers them |
| the release (`scripts/release*.sh`, `RELEASING.md`) | DV21, MI6, DV12 | round 1 changes only the core bundle's file list; no release script change without R1 |

### 4.2 Kind numbers 120 to 149

| Check | Result |
| --- | --- |
| `Io.op!` and `Io.call!` kinds in `packages/`, `platforms/*/*.roc` | used: 1, 2, 5, 11, 14, 16 to 20, 30 to 38, 40, 41, 45 to 59, 61 to 65, 85 to 87, 92, 100, 105. None from 110 up |
| host dispatch (`hostlib`, `platforms/*/host`, `platforms/macos/engine`) | kinds above 104: only 105 to 109 (Http transfers): `dvui/host/tasks.zig:1809`, `blitz/host/src/tasks.rs:2291`, `macos/engine/tasks.zig:558` |
| web wait kinds | the web maps `Io` kind k to wait kind 100 + k (`Io.roc:60`, `runtime.js:2459` to `:2467`). GPU kinds become wait kinds 220 to 249; no wait kind from 200 up exists |
| a possible misreading | `docs/gpu/DESIGN.md:3656` says "`Host.wait!` kinds 120 to 128" for the web WebSocket. These are wait kinds, that is `Io` kinds 20 to 28 (`WebSocket.roc:118`). No collision; GPU20 adds "wait" to that sentence |
| Verdict | `Io` kinds 120 to 149 are free on every platform |

## 5. Open questions of the design

| # | Question | Answer | How |
| --- | --- | --- | --- |
| 1 | Packer mechanism | not settled: needs `roc check` of a packer; with 4-byte fields only, a field list from the kernel's record is enough for hand-written kernels | GPU10 |
| 2 | Element marker | a decision, not a code fact; see U7 | user |
| 3 | Fresh wasm instance, static state | Mostly settled. The allocator starts itself at the first allocation (`hostlib/alloc.zig:248` to `:254`, `poolInit`). The stack canary is off until `writeStackCanary` runs (`canary.zig:9` to `:21`; only `start` calls it, `host.zig:448`), so the job entry must call it first. `roc_crashed` traps and keeps the message only with `LOG_CRASH` (`hostlib/roc.zig:47` to `:52`), so the entry sets it. A pure job reaches no engine state (`REPLIES`, `CUR_TASK`, the tasks): it calls no hosted function. The new instance needs a stub for every `env` import (`runtime.js:293` to `:305`). Left for S1: whether compiled Roc code grows memory or keeps state of its own before its first call (`alloc.zig:56`, `KIND_FOREIGN`, "grown by other code (Roc's boxy runtime)") | read; S1 runs one job |
| 4 | One device per app on low-end phones | spike: GPU14 on the emulator and the Pixel | spike |
| 5 | WGSL loop form | needs the translator (GPU12) | spike |
| 6 | Integer overflow | settled (user, 2026-12-22): the translator translates checked integer `+`, `-`, `*` as wrapping WGSL operators; the CPU crashes on an overflow where the GPU wraps. Hand-written WGSL kernels wrap | rule for GPU10, GPU12 |
| 7 | F32 semantics | tolerances from measurement in GPU10 | measure |
| 8 | BLA on the GPU | kept in a Worker job (design) | none |
| 9 | GL surfaces under X11 and Wayland | spike S3 (GPU16) | spike |
| 10, 11 | upstream questions (gfx-rs, DVUI) | ask the maintainers; not code | user |
| new | Compose `AndroidExternalSurface` in the BOM (design 1.4, "unverified") | yes: `foundation-android` 1.9.4 in the Gradle cache has `AndroidExternalSurfaceScope`, `AndroidExternalSurfaceState` | read |
| new | Headless Blitz has no wgpu device (screenshots use `vello_cpu`, `blitz/host/src/ui.rs:1093` to `:1096`) | GPU7 makes a device of its own when no window exists; else every Blitz GPU spec answers `NoGpu` | GPU7 |

## 6. Questions for the user

| # | Question | Recommendation |
| --- | --- | --- |
| U1 | Blitz has no Rust toolchain here. Prove the Blitz rows on a new workflow `blitz-ci.yml` (GitHub, temporary `blitz-ci-*` branches), or install `rustup` here? | The workflow (option B, section 2); your machine once at the release gate |
| U2 | The DVUI render module on `wgpu-native` (design 6.11) is XL and makes every DVUI window need a GPU adapter. In 0.0.8? | No: R3, the spike S3 only; DVUI answers `Unsupported` for GPU kinds and gets the Worker. Decide D1 for 0.0.9 |
| U3 | The WGSL translator needs the reify compiler (not the pin, not here). Ship hand-written WGSL kernels with CPU twins in 0.0.8? | Yes; the translator later, as its own row with the reify nightly |
| U4 | Add `wgpu-native` v29.0.1.1 (MIT or Apache-2.0; 14 to 16 MB zipped per target) as a lazy, hash-pinned download for Android, macOS and DVUI? | Yes, pinned in `build.zig.zon`; license list by `cargo` in the release job |
| U5 | Is all of stage 1 a gate for 0.0.8, or does 0.0.8 ship what passes? | Gate: GPU1 to GPU5, GPU9 to GPU11 and the Blitz rows (GPU6 to GPU8) if U1 gives a runner. Android and macOS GPU (GPU13 to GPU15) ship if green at the gate, else 0.0.9 (as Q-B4). `wgsl-test` (GPU12) is optional and not in the gate: it needs the reify compiler and is run by hand with `-Dreify-roc`. Mandelbrot uses generated `.wgsl` files (two stages, design 8.1) |
| U6 | Pixel runs for a new `android-device` group `gpu` (Vulkan in the headless emulator is unverified)? | Yes |
| U7 | The design keeps iOS out, but iOS is now a platform (`platforms/ios/main.roc`). In 0.0.8: iOS gets `core.Worker` (same engine, same glue as macOS) and answers `Unsupported` for GPU kinds? | Yes |

## 7. Statements of the design that the code contradicts

| # | Design | Code | Effect on the plan |
| --- | --- | --- | --- |
| 1 | 1.1, 1.8: iOS has no app platform (`platforms/ios` has only `host/`) | `platforms/ios/main.roc:1` to `:13` (MI2, e5b6540c): an app platform on the macOS engine; glue equal to macOS (`scripts/glue.sh:13`) | `roc_job` on macOS changes iOS too (GPU4); GPU2 covers iOS |
| 2 | 1.6 D0: only DVUI answers status 0 for an unknown kind | Blitz `tasks.rs:2292` to `:2295` and the shared engine `macos/engine/tasks.zig:671` to `:675` (macOS, Android, iOS) answer 0 too | GPU2 covers all of them in round 1 |
| 3 | 1.2: kinds from 120 up need no change in the wasm host | true for waiting kinds; the no-wait kinds 127, 140, 142 (and 146 in stage 2) suspend, because `noWait` covers only kinds below 96 (`host.zig:938` to `:942`) | GPU1 widens `noWait` |
| 4 | TL;DR, 1.6, DP: the DVUI host builds for x64 Linux only | DV16 to DV21: `platforms/dvui/main.roc` has `x64glibc`, `arm64glibc`, `x64mingw`, `arm64mac`; Windows fibers in `fiber.zig` (DV18); `os.zig` (DV17) | item DP is done except runner proof; 7.5 "Windows needs the fibers of DP" is done |
| 5 | 1.3: the Blitz guard statics are plain statics | `guard.rs:75` to `:81` are atomics; still one per process | no change: the guard must still become per-thread (GPU8) |
| 6 | 1.2: `runtime.js:2464`, `:2551` to `:2552`; `host.zig:936` to `:941` | now `runtime.js:2467`, `:2555`; `host.zig:935` to `:942` | line drift only |
| 7 | 1.6: `tasks.zig:1794` (kinds 105 to 109), `:1911` to `:1913` (default); `Dvui.roc:1257`; `loop.zig:624` to `:627` | now `tasks.zig:1807` to `:1809`, default `:2915`; `Dvui.roc:1292`; `loop.zig:719` to `:722` | line drift only |
| 8 | 9.1: headless Blitz GPU specs read back bytes | headless Blitz has no wgpu device at all (`ui.rs:1093` to `:1096`, `vello_cpu`) | GPU7 adds a device for the headless host |
| 9 | 1.4: `AndroidExternalSurface` in the BOM unverified | present in `foundation-android` 1.9.4 | none |

## 8. Risk to the 0.0.8 date

| Scope | Risk | Why |
| --- | --- | --- |
| Round 1 and the Worker (GPU1 to GPU5, GPU9 to GPU11) | low to medium | no new download, most gates run here; GPU4 is the one hard row (threads on the shared engine of three platforms) |
| Blitz rows (GPU6 to GPU8) | medium | no proof here; depends on U1 and runner time |
| Android and macOS GPU (GPU13 to GPU15) | medium to high | new download, new native code on two hosts, device and runner proof only; macOS runners often have no capacity |
| DVUI render module (GPU17, GPU18) | high | XL on 4 targets while the DVUI ports wait for their first runner proof |

With U2 as R3 and U5 as recommended, the GPU rows do not move the 0.0.8 date.
