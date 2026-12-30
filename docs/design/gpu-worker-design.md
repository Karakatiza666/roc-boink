# GPU compute and Roc workers on Boink platforms: a deep-zoom Mandelbrot in pure Roc packages

Third pass. Date: 2026-12-22. Status: proposal, nothing built. Revised 2026-12-23 for the sampler, texture, format, usage and test-list changes; frozen again.
The first pass covered Blitz only. The second pass covered web, Blitz, Android and macOS. This pass makes the document stage 1 of two (see Stages) and gives the GPU base its final form, so that stage 2 (`gpu-game-design.md`) only adds to it. A revision of this pass adds DVUI (sections 1.6, 6.11, 7.5). A second revision compares DVUI renderers and shader languages and replaces the DVUI read-back path with a DVUI renderer on `wgpu-native` (sections 6.11, 6.12). A third revision makes DVUI a supported GPU platform on Linux, Windows and macOS (user decision) and adds adapter and backend selection (section 6.13).
Code paths without a prefix are in the roc-boink checkout `roc-boink-skip` (read only, not run).

## TL;DR

- There is a design fit on web, Blitz, Android, macOS and DVUI (on Linux, Windows and macOS). iOS has an app platform (`platforms/ios/main.roc`, MI2). It gets the Worker, and `Unsupported` for the GPU kinds (U7). Round 1 is web and Blitz. Round 2 is Android, macOS and DVUI: DVUI links the same Zig `gpu.zig` as Android and macOS, and needs a `wgpu-native` render module first (section 1.6).
- Three modules go in `core`, next to `Http`, over `Io.op!` kinds: `GpuDevice` (the device, buffers, textures, samplers, surfaces), `Gpu` (compute pipelines and dispatch) and `Worker`. Every platform implements the kinds, or answers `Unsupported`. A package that needs the GPU does not import `core`: it requires methods with a `where` alias (checked with `roc_check`).
- Keep the structural contract (option C): a kernel is WGSL text, a layout and bytes. No platform depends on the translator. Primary shader language: WGSL; Slang would need its compiler in every host.
- Workers run named, pure `List(U8) -> List(U8)` jobs that the app lists in `main`. This works in a second wasm instance in a dedicated Web Worker, and on native threads. Service Workers do not suit long CPU work.
- This stage freezes the base that games need: the `GpuDevice` module in full, usage flags, handle lifetimes, error values and status codes, the kind registry 120 to 149 with ranges kept for stage 2, the host's shared device, surface modes, and the threading rule (section 6).
- Host side: Blitz uses the `wgpu` crate on Vello's device. Web uses browser WebGPU from `runtime.js`. macOS, Android and DVUI use prebuilt `wgpu-native` through `webgpu.h`, from Zig GPU and job modules that the three hosts share. First spike: web.
- DVUI draws with SDL3's 2D renderer (OpenGL by default on Linux), which no wgpu device can share. The design swaps it for a Boink-owned DVUI render module on `wgpu-native` (section 6.11): DVUI then draws on the one GPU device, as Blitz draws on Vello's. A GPU surface is a texture that DVUI samples: no copy, in stage 1 and in stage 2. SDL stays for windows and input. The DVUI host builds for x64 Linux only today, so it also needs Windows and macOS ports.
- No host forces Vulkan: `wgpu` picks a backend per OS. With no adapter, the user gets a clear error (section 6.13).
- Shader language: WGSL only, on every platform and in both stages (section 6.12). The other DVUI paths need SPIR-V or GLSL, and no WGSL translator links into a Zig host. Stage 1 changes nothing for this: the `contract` field already leaves room for a second language.

## Stages

| Stage | Delivers | Freezes |
| --- | --- | --- |
| 1, `worker` (this document) | `core.GpuDevice`, `core.Gpu`, `core.Worker`; kinds 120 to 131 and 140 to 142 on web and Blitz (round 1), then Android, macOS and DVUI (round 2); the `roc_job` entry; surfaces in `Storage` mode; the WGSL translator for compute; the Mandelbrot packages and app | every name, signature, kind number, status code and handle rule in section 6 and section 7; the whole `GpuDevice` Roc module, also the functions whose kinds (132, 133) answer `Unsupported` until stage 2 |
| 2, `game` (`gpu-game-design.md`) | modules `Render`, `Frame`, `Controls`, `Asset`, `Audio`; kinds 132 to 136 and 143 to 147; `Target` mode surfaces; the `roc_frame` entry and the frame loop; the command list; game state in the model with labeled frame writes | (its own) |

Stage 2 changes no stage 1 kind, signature or status. Section 6.10 lists what stage 2 still adds to stage 1 code, and why.

## 1. Fit analysis per platform

### 1.1 Summary

All platform paths below are under `roc-boink-skip/platforms/`.

| Platform | OS | Host languages | GPU reachable | Display of a compute result | Worker today | Verdict |
| --- | --- | --- | --- | --- | --- | --- |
| web | browsers | Zig in wasm (`web/host/host.zig`), JavaScript (`web/www/runtime.js`) | browser WebGPU (`navigator.gpu`) | a `<canvas>` with a `webgpu` context | none | fit; round 1 |
| blitz | Linux, Windows, macOS | Rust host (`blitz/host/src`), Zig engine (`blitz/engine/engine.zig`) | `wgpu` 30.0.2 under Vello (`blitz/host/Cargo.lock:4839`) | a Blitz custom widget that paints a registered texture | none | fit; round 1 |
| android | Android | Kotlin and Compose (`android/host`), Zig engine over JNI (`android/engine/jni.zig`) | Vulkan (through `wgpu-native`); nothing linked today | Compose `AndroidExternalSurface` | `Worker.roc`, the macOS pool | fit; round 2 |
| macos | macOS | Swift and AppKit (`macos/host`), Zig engine (`macos/engine`) | Metal (through `wgpu-native`); nothing linked today | an `NSView` with a `CAMetalLayer` | `Worker.roc`, `engine/workers.zig` | fit; round 2 |
| dvui | Linux, Windows, macOS (x64 Linux only today) | Zig host (`dvui/host`) over the DVUI library, SDL3 backend (`dvui/host/main_dvui.zig:20`) | `wgpu-native`: Vulkan or OpenGL ES, D3D12, Metal (section 6.13); nothing linked today | a texture of the one device, drawn by a DVUI render module on `wgpu-native` that replaces SDL's renderer | none (DVUI's `jobs.zig` pool runs blocking IO, not Roc) | fit after a renderer swap and host ports; round 2 |
| ios | iOS | Swift test player | (not examined) | (not examined) | none | in 0.0.8: an app platform (`platforms/ios/main.roc`, MI2) on the macOS engine; `core.Worker` (GPU4) and `Unsupported` for the GPU kinds (GPU2) |

### 1.2 Web

- Tasks run through JSPI. `runtime.js:292` detects `WebAssembly.Suspending`. A wait goes through the import `js_wait` (`runtime.js:299` to `:305`). An app with tasks does not start without JSPI (`runtime.js:342`).
- `Io.call!` kind k reaches `ioCall` as kind 100 + k (`runtime.js:2466`). An unknown kind answers status 3 with `not on the web: kind k` (`runtime.js:2571`). This is already the "not here" answer that the GPU modules need.
- In `host.zig`, every kind from 96 up waits by default, except the kinds in `NO_WAIT` (`web/host/host.zig`, line 962 at `e5b00381`). Kinds 127, 140 and 142 do not wait; GPU1 added them, so a GPU or job call does not suspend the wasm stack. `runtime.js` sends every kind above 104 to the stream code, and kinds 120 to 139 and 140 to 142 have their own branches (GPU1, GPU3).
- GPU: WebGPU is exposed on `Window` and on dedicated workers. A canvas context can be configured with `rgba8unorm` and the usages `RENDER_ATTACHMENT` and `COPY_DST`, so a host-owned storage texture can be copied into it. This is from the WebGPU specification, not tested here.
- Browser support (from public release notes, not checked again here): Chromium since 113, Safari since 26, and Firefox on Windows since 141. Linux Chromium may need a flag. `NoGpu` is a normal answer on the web.
- Worker: there is none. The module is compiled once (`runtime.js:322`, `WebAssembly.compile`) and instantiated once per app run (`runtime.js:398`). A `WebAssembly.Module` can be posted to a dedicated worker, which makes its own instance with its own memory. See section 7.4.

### 1.3 Blitz

- Every host operation is one hosted function, `Host.call!` (`blitz/Host.roc:16`). GPU kinds need no new hosted function.
- Tasks are fibers on the main thread (`blitz/host/src/tasks.rs:1`). No wgpu call may run on a fiber stack (`docs/gpu/blitz-design.md:388`). The host uses `sched::call_on_main` (`blitz/sched/src/sched.rs:881`).
- One wgpu device and one Vello renderer serve all windows (`blitz/host/src/window.rs:213`, `patches/anyrender/0001`). The GPU modules use that device.
- Display: the custom-widget path, verified by reading in the first pass (section 6.7). `<canvas src>` is parsed but nothing paints it.
- Worker: added by GPU8 (`blitz/host/src/jobs.rs`, kinds 140 to 142). Before GPU8, Roc ran on the main thread only (`blitz/host/src/roc.rs:13`). `roc_alloc` is glibc `malloc` with atomic counters (`roc.rs:49` to `:61`), which is thread-safe. The stack guard was process-global: `ON_FIBER`, `IN_HOST`, `GUARD_LO` and `GUARD_HI` were statics (`blitz/sched/src/guard.rs:75` to `:81`). GPU8 made them thread-local, with an alternate signal stack for each thread that runs fibers.
- The macOS pool `workers.zig` imports the Zig scheduler and the macOS engine root (`macos/engine/workers.zig:45` to `:47`). Blitz uses a Rust scheduler (`blitz/sched/src/fiber.rs`). So the Blitz pool is new Rust code that follows `workers.zig`, not a copy.

### 1.4 Android

- The host is Kotlin with Compose (`android/host/app/build.gradle.kts:51`, Compose BOM 2025.10.01; `minSdk = 29` at `:17`). Views map tags to composables in one `when` (`android/host/app/src/main/kotlin/dev/boink/host/Views.kt:241` onward). There is no surface or GPU element today (grep finds no `SurfaceView`, `TextureView` or `AndroidExternalSurface`).
- The engine is the macOS Zig engine, staged with an Android root (`android/engine/root.zig:3` to `:7`). So `workers.zig` already runs on Android. A worker thread wakes Kotlin through JNI (`android/engine/jni.zig:141` to `:150`).
- GPU: Vulkan is the API on Android. `wgpu-native` v29.0.1.1 ships `android-aarch64` and `android-x86_64` builds (GitHub release assets, checked 2026-12-22). The pin is now v30.0.0-rb.1, a release of the fork Karakatiza666/wgpu-native (gfx-rs/wgpu-native PR #630 on wgpu-core 30, same six assets), until upstream releases on wgpu-core 30. The engine is Zig, so it can link `wgpu-native` and call `webgpu.h`. Android has no Rust toolchain in its build (no `cargo` in `scripts/android-*.sh`), so a prebuilt library is the low-cost path.
- Display: Compose `AndroidExternalSurface` gives a `Surface`. JNI turns it into an `ANativeWindow`, and `wgpu-native` makes a Vulkan surface from it. Verified (GPU14): the Compose foundation version of this BOM, `foundation-android` 1.9.4, has `AndroidExternalSurface`.
- Worker: present (section 7.2).

### 1.5 macOS

- The host is Swift and AppKit with the Zig engine. Drawing surfaces (`ui-surface`) use Core Graphics only. The Metal renderer of the upstream project (`SurfaceMetal.swift`) was not taken (`macos/host/Drawing.swift:25` to `:28`). `Views.swift:282` creates the `ui-surface` view.
- macOS already has named native sources for surfaces (`macos/host/SurfaceSource.swift:39`). This is a precedent for "a view that shows what a native producer made", but it carries numbers, not textures.
- GPU: Metal. `wgpu-native` ships `macos-aarch64` and `macos-x86_64` builds. The engine is shared with Android, so one Zig GPU service can serve both. A Swift view with a `CAMetalLayer` hands the layer to the engine, and `wgpu-native` makes a surface from it.
- Worker: `macos/Worker.roc` and `macos/engine/workers.zig` (section 7.2).

### 1.6 DVUI

**Status.** DVUI is a supported platform on Linux, Windows and macOS (user decision, 2026-12-22). It is a full GPU platform in both stages. Its work items:

| Item | DVUI changes | Gives | Round |
| --- | --- | --- | --- |
| D0 | `tasks.zig`: kinds 120 to 139 and 143 to 149 answer status 3 with `not on dvui` (`dvui/host/tasks.zig:2031`, GPU2). Before GPU2, a task's unknown kind answered status 0, which no `core` module maps to `Unsupported`. Blitz, macOS, Android and iOS answer status 3 for the same kinds (GPU2, GPU7, GPU14, GPU15) | `Unsupported` for every kind that DVUI does not have yet | 1 |
| D1 | renderer swap and stage 1 GPU kinds (section 6.11): link `wgpu-native` and the shared `gpu.zig` in the `dvui-*` build steps and the release; a Boink-owned DVUI render module on `wgpu-native`; route the render calls of DVUI's SDL backend to it and make no `SDL_Renderer` (a patch to `dvuilib/src/backends/sdl.zig`, or Boink's own copy of it as a `.custom` backend); one wgpu surface per SDL window; a present mode that never blocks; kinds 120 to 131 in `tasks.zig`; a `gpu` prop on `Dvui.canvas` (`packages/dvui/Dvui.roc`, not in 0.0.8: GPU17) and its schema entry; the canvas draws the surface texture | DVUI's whole UI on the one GPU device; the Mandelbrot app on DVUI with no copy | 2 |
| DP | port the host to Windows (x86_64) and macOS (aarch64): fibers and the stack guard for Windows (`fiber.zig:27` to `:28` rejects it); replace the Linux-only calls of `loop.zig` and `decor.zig`; add the `targets` entries, release archives and CI runners | DVUI on three OSes | 2 |
| D2 | stage 1 Worker: `roc_job` in `dvui/main.roc` `provides` and new glue; atomic allocation counters and a job hook in `roc.zig`; kinds 140 to 142 in `tasks.zig` over the shared job pool (section 7.5) | `core.Worker` on DVUI | 2 |
| D3 | stage 2: `roc_frame` in `provides` and new glue; the `frameWrite` forwarder; kinds 132 to 136 and 143 to 147 over the shared `gpu.zig` replay and mixer; a Fifo loop that lifts the 60 per second cap while a frame loop runs (`gpu-game-design.md` 2.5) | games on DVUI | 2 (stage 2) |

**Why round 2.** DVUI shares the Zig engine files and `gpu.zig` with macOS and Android, so it follows their GPU code. The `wgpu-native` render module is its prerequisite (D1). Round 1 does only D0. Without the render module, DVUI has no way to show a GPU surface without a copy.

**Facts read in the source.** `dvui/` means `platforms/dvui/` of the checkout. `dvuilib/` means the DVUI library at the upstream commit that `build.zig.zon:9` to `:10` pins (`david-vanderson/dvui` 9fa2a3f; read in the Zig package cache `roc-shpadoinkle/zig-pkg/dvui-0.6.0-dev-AQFJmZgm...`). `sdllib/` means SDL 3.4.18 from the same cache, and `sdlzig/` its Zig build package.

- Backend. Boink builds DVUI with `.backend = .sdl3` (`build.zig:1953`, `:2497`) and imports `dvui_sdl3` (`build.zig:1965`). That is `dvuilib/src/backends/sdl.zig`, which draws with SDL3's 2D renderer: `SDL_CreateRendererWithProperties` (`dvuilib/src/backends/sdl.zig:346`), then `SDL_RenderGeometryRaw` for every batch of triangles (`:1322`). Boink sets no render driver hint (grep finds none in `dvui/host`), so SDL picks the first driver that works, in the order OpenGL, OpenGL ES 2, Vulkan, SDL_GPU, software (`sdllib/src/render/SDL_render.c:110` to `:149`; the Linux build turns on all four, `sdlzig/src/linux.zig:782` to `:797`). So DVUI draws with OpenGL on a normal Linux desktop. The drivers on Windows and macOS were not read.
- DVUI also has an `sdl3gpu` backend (`dvuilib/src/backends/sdl3gpu.zig`, 2,466 lines), a `.custom` backend that an app supplies (`dvuilib/build.zig:456` to `:466`, `dvuilib/src/enums_backend.zig`), and separate render modules for some backends (section 6.11). Boink uses none of them.
- Boink uses more of `sdl.zig` than drawing: child OS windows (`initWindowSecondary`, `dvuilib/src/backends/sdl.zig:170`; used at `dvui/host/windows.zig:276`) and `readPixels` for screenshots (`sdl.zig:1560`; used at `dvui/host/loop.zig:545`). The host makes about 140 direct SDL calls for windows, decorations and OS hooks (`loop.zig`, `decor.zig`, `oshooks_sdl.zig`).
- Platform scope: four targets, `x64glibc`, `arm64glibc`, `x64mingw` and `arm64mac` (`platforms/dvui/main.roc`, DV16 to DV21). `fiber.zig` and `guard.zig` have Linux, aarch64 macOS and Windows paths (DV18, GPU5). macOS on x86_64 is out of scope: `fiber.zig` rejects it.
- Loop: vsync is off, because a blocked present held canceled tasks on an occluded XWayland window (`dvui/host/loop.zig:719` to `:722`). Frames are on demand, capped at 60 per second (`loop.zig:650`). The wait has millisecond steps (`dvuilib/src/backends/sdl.zig:682`).
- Threads: Roc runs on the UI thread and on the job threads of `core.Worker` (GPU5), which touch only their job's own memory (`docs/gpu/DESIGN.md` 6.1). The stack guard state is thread-local (`dvui/host/guard.zig:67`, `:69`; the comment at `:25` to `:26`), so the Blitz guard problem (section 1.3) does not exist here. `roc_alloc` counts `live` and `total` in atomic counters (`dvui/host/roc.zig:26` to `:37`).
- Shared code: the macOS and Android engine already use DVUI's `sched.zig`, `fiber.zig` and `guard.zig` unchanged (`build.zig:1556` to `:1560`, `:1503` to `:1517`). DVUI's engine instantiates the shared `hostlib` engine (`dvui/host/engine/engine.zig:42`, `:98`, `:104`), as Blitz does.
- Kind 40 is the clipboard read on DVUI too (`docs/gpu/DESIGN.md:847`). Kinds 120 to 149 are free.
- GPU: see section 6.13 for backends. Unverified here: that the `wgpu-native` release builds fit the DVUI targets (the glibc version on Linux, the ABI on Windows).

### 1.7 How Roc work crosses into a worker

The macOS and Android `Worker` sends a **closure**. `Worker.submit!` boxes `|{}| f(input)` and passes the box to the hosted function `Host.work!` (`macos/Worker.roc:44` to `:57`, `macos/Host.roc:86`). A worker thread calls the box on a fiber of its own (`workers.zig:3` to `:6`). This works because the thread shares the process heap. `workers.zig:8` to `:11` says why it is safe: Roc counts references atomically for host-visible values, and `malloc` is thread-safe.

So a closure **can** cross threads in one process; macOS does it today. A closure **cannot** cross into another wasm instance: its code pointer is a table index that is valid there, but its captures and the input are in the first instance's linear memory. Shared wasm memory would need a threads build of the app wasm, `SharedArrayBuffer`, and COOP and COEP headers. Nothing in the web host uses shared memory (grep finds no `SharedArrayBuffer` in `runtime.js`).

One design that works on all four platforms: **a named job with bytes in and bytes out**. The app lists its jobs in `main`. A worker (a thread or a second wasm instance) finds a job by name through one provided entry and runs it on a copy of the input bytes. Section 7 gives the API.

A side benefit: a job gets a fresh copy of its input and returns a fresh list, so no Roc value is shared between threads. The known non-atomic reference-count issue (roc-lang/roc#13629, quoted at `macos/Worker.roc:28` to `:30`) then does not apply to these jobs.

### 1.8 Verdict

- Fit: yes. The `Io.op!` kind channel exists on every in-scope platform, and core already puts a cross-platform API on it (`core/Http.roc:1` to `:8` uses kinds 1 and 105 to 109).
- Where it breaks:
  - The web cannot share closures with a worker. The portable Worker sends names and bytes.
  - Blitz needs a per-thread stack guard before any Roc runs off the main thread.
  - DVUI's renderer cannot share a GPU device with `wgpu-native`. Zero copy needs a renderer swap: a DVUI render module on `wgpu-native` (section 6.11). Windows and macOS need host ports (item DP, section 1.6).
  - macOS and Android link no GPU library today. `wgpu-native` release archives are 14 to 16 MB zipped per target (the linked size is not measured).
  - The kind numbers already collide: kind 40 is the Worker wait on macOS (`macos/Host.roc:84`) and the clipboard read on Blitz (`docs/gpu/DESIGN.md:847`). Section 6.5 gives one registry.
- Round 1: web and Blitz (and D0). Round 2: Android, then macOS (macOS reuses the Zig GPU code of Android), then DVUI (D1, DP, D2; it reuses the same Zig GPU and job modules, and draws its UI with them). Out: iOS.

## 2. Scope and target app

The target app is a deep-zoom Mandelbrot viewer that uses perturbation theory. It runs from the same packages on web, Blitz, Android, macOS and DVUI.

| Part | Where it runs | Precision |
| --- | --- | --- |
| Reference orbit Z_n | CPU, a `Worker` job, once per view | arbitrary precision (big-float), then rounded to floatexp |
| Bilinear approximation (BLA) table | CPU, a `Worker` job, once per orbit | floatexp |
| Per-pixel delta iteration dz_{n+1} = 2 Z_n dz_n + dz_n^2 + dc | GPU, one invocation per pixel | F32, then floatexp below about 1e-38 |
| Zhuoran rebasing (restart at Z_0 when abs(Z_n + dz_n) < abs(dz_n)) | GPU, inside the per-pixel loop | same as above |
| Colouring | GPU, second kernel, into a surface | F32 |

Goals:

1. All math and all GPU kernels are pure Roc in packages. The app calls effects only through `core` and its platform.
2. The kernels are ordinary Roc functions. An `expect` calls them on the CPU.
3. The additions to core and the platforms are generic. Nothing in them names Mandelbrot.
4. One app source runs on every in-scope platform. Only the header and the surface element differ.

Non-goals of this stage: F64 on the GPU (slow on consumer GPUs, and WGSL has no f64), CUDA or HIP, shared-memory wasm threads. Render pipelines, a frame loop, input, assets and audio are stage 2 (`gpu-game-design.md`).

## 3. Reification, in short

- A pure Roc function at a `Code(f)` position is not called. The compiler describes it, and a translator (pure Roc that runs during `roc build`) turns the description into text (`examples/reifying/hello/README.md`, `examples/reifying/glsl/README.md`, in this repository).
- `examples/reifying/glsl/Glsl.roc:146` is the model: `fragment_330 : Code.Inlined(f) -> Try(Fragment, Error)` returns the source and its bindings. A translator declares its cut with `code_primitives` (`Glsl.roc:122`).
- Loops, `var`, `break` and early `return` describe (`roc-reify-proposal.md`, section 10). Recursion does not map to WGSL; the GLSL translator refuses it (`Glsl.roc:373`).
- `examples/reifying/glsl/Interp.roc` evaluates a description on the CPU. This is the differential test we reuse.
- Section 11.2 of the proposal puts GPU kernels in "the platform already owns the executor". This design is that case.
- The translator is pure. It cannot run an external program (`slangc`, `glslc`, `naga`) during `roc build`. This fact decides section 4.

## 4. Shader language and backend

### 4.1 Requirements

1. The translator emits text in pure Roc during `roc build`. No external tool.
2. The output runs on browser WebGPU, on wgpu for Vulkan, Metal and DX12, and on Vulkan for Android.
3. A host ships no shader compiler beyond what its GPU library already has.

### 4.2 Candidates

| Target | Web | Desktop and Android | Emitter in pure Roc | Host cost | Notes |
| --- | --- | --- | --- | --- | --- |
| WGSL | native | wgpu (naga) translates to SPIR-V, MSL, HLSL at pipeline creation | text, close to the GLSL example | none: naga is in wgpu and in `wgpu-native` | no f64; uniformity rules; strict typing helps validation |
| Slang | no (needs `slang-wasm`) | needs `slangc` or the Slang library in the host | text | Slang in every host: the v2026.24.2 release has `slang-2026.24.2-wasm.zip` at 10.8 MB and native archives of 26 to 34 MB (GitHub release assets, checked 2026-12-22) | modules, generics, interfaces, autodiff; targets SPIR-V, WGSL, MSL, HLSL, GLSL, CUDA C++ |
| SPIR-V binary | no (WebGPU takes WGSL only) | wgpu takes it through naga's SPIR-V front end; Metal needs a translation | binary: ids, types, decorations; harder to emit and to read | none on Vulkan | best for a Vulkan-only host |
| GLSL 4.3 compute | no | naga has a GLSL front end (compute support unverified) | text; the existing GLSL example is fragment 330 | none | no gain over WGSL |
| MSL, HLSL | no | one backend each | text | none | one platform each |
| CUDA C | no | NVIDIA only | text | NVRTC or a build step | out of scope; a later second emitter |

### 4.3 Slang, weighed

Real advantages: modules and generics for large kernel libraries, automatic differentiation, and a CUDA target that could later serve CUDA or HIP.

Why they do not help here:

- The Roc kernel is the source, not Slang. Modules, generics and composition come from Roc: the translator inlines or emits helper functions from Roc's own generic code. Autodiff could be a description-level transform in Roc later. It does not need Slang.
- To use Slang, either (a) every host ships the Slang compiler and compiles at run time, which adds 10.8 MB zipped to a web app and tens of MB to native hosts, or (b) the build runs `slangc` outside `roc build`, which breaks "pure Roc, no external tools" and needs a second build tool on every developer machine.
- Slang to WGSL then still goes through naga or the browser. Slang adds a step and gives the same final input.

### 4.4 Recommendation

- **WGSL is the one primary target.** The deciding reason: it is the only text that every in-scope platform accepts with no extra compiler, so the translator's output runs as it is on web, Blitz, Android, macOS and DVUI (on DVUI after its renderer swap, D1; section 6.12 weighs SPIR-V and GLSL for the other DVUI paths).
- Leave room for a second emitter, not a second host format. Split the translator into a front end (description to a small typed kernel IR, with the binding layout) and emitters. WGSL is the first emitter. A CUDA C emitter (or Slang source, for a build step outside roc) can come later and reuse the IR and the layout.
- The `Gpu.Kernel` record has a `contract` number (section 5.3). A second language is a new contract version with a `language` field. Hosts that do not know it answer `Unsupported`.

## 5. Where the API lives and how packages reach it

### 5.1 The structural contract (option C), kept

The first pass compared three placements of the WGSL API: (A) in the platform, (B) in a shared package that platforms import, (C) a structural contract. It chose C. That choice still holds:

- Under A, kernels cannot live in a package, because a package cannot import a platform module.
- Under B, every GPU platform pins the translator's URL and needs the reify compiler.
- Under C, a kernel is a record of `Str`, numbers and lists. The translator and the hosts have no dependency in either direction. Hand-written WGSL works with no translator. roc-ray already takes GLSL as a `Str` this way (`shader-translator-poc.md`, section 1).

### 5.2 The GPU modules belong in `core`

With four platforms, a platform module means four copies of the same Roc code. `core` already solves this for HTTP:

- `Io.op!` (`packages/core/Io.roc:460` to `:461`) is "for platforms": one host operation by kind, through the `call!` field of the task's `Io(s)` value.
- `core/Http.roc:1` to `:8` builds the whole HTTP API on kinds 1 and 105 to 109. Every platform implements those kinds, or answers "not on this host" (`docs/gpu/DESIGN.md:870`, kind 105 on DVUI and macOS).
- Every Boink app already pins `core` to the same URL as its platform.

So `core.GpuDevice`, `core.Gpu` and `core.Worker` are Roc modules over `Io.op!`. A platform adds kinds in its host and nothing in Roc. The structural contract stays: `core` does not depend on the translator.

### 5.3 The structural shapes

`core.Gpu` declares these aliases. The `wgsl` package declares the same shapes under its own names.

```roc
## A compute kernel, ready for the GPU.
Kernel : {
	contract : U32,          # 1 for this shape: WGSL, one bind group, a dispatch of 1 to 3 dimensions
	source : Str,            # WGSL
	entry : Str,             # the @compute entry point
	workgroup : U32,         # @workgroup_size(x): a workgroup of one dimension
	bindings : List(Binding),
}

## One binding of group 0, in binding order.
Binding : {
	slot : U32,
	access : [Read, ReadWrite, Surface],
	stride : U32,            # bytes per item; 0 for a Surface
}
```

Every buffer binding of a compute kernel is `var<storage, read>` or `var<storage, read_write>`. No uniform buffers in contract 1, because the uniform address space needs 16-byte alignment of arrays and structs. A `Surface` binding is a `texture_storage_2d<rgba8unorm, write>`. (Render pipelines in stage 2 have their own shape, with uniforms.)

The translator owns the byte layout. The host checks only that a buffer length is a multiple of `stride`, that a surface matches, and that the source's bindings match `bindings`.

### 5.4 How a pure package drives the GPU

Options:

- **(a) Data only.** The package exports kernels, layouts and packers. App glue calls `Gpu`. Simple, but every app repeats the render loop: chunking, reductions, progressive passes.
- **(b) Generic over a GPU handle.** The package requires methods with a `where` alias. Any value with those methods works: a `core.Gpu(s)` handle, a CPU fake for tests, or a future roc-ray handle.
- (c) The package imports `core.Gpu` directly. This ties the package's release to a `core` release, like the `ws` coupling (`blitz/main.roc:23` to `:25`).

Recommendation: **(b)**, with (a) inside it. Kernels stay plain data. The algorithm that drives them (the Mandelbrot render loop) is generic over the handle. The package imports no platform. From 0.0.9 it imports `core`, for the command list (`core.Encoder`) and the GPU types.

A method resolves in the module of its receiver's type. So the compute handle is the type of the `Gpu` module itself, `Gpu(s)`, made from a device with `Gpu.on(device)` (section 6.4). It has the compute methods and forwards the buffer methods of `GpuDevice`. Checked as one type module with the roc-syntax server's `roc_check` (it passed; compiler version not recorded):

```roc
Kernel : { contract : U32, source : Str }

g.Compute(p, b, e) : where [
	g.upload! : g, List(U8) => Try(b, [Canceled, ..e]),
	g.pipeline! : g, Kernel => Try(p, [Canceled, ..e]),
	g.dispatch! : g, p, List(b), U32 => Try({}, [Canceled, ..e]),
	g.read! : g, b => Try(List(U8), [Canceled, ..e]),
]

double_all! : g, Kernel, List(U8) => Try(List(U8), [Canceled, ..e]) where [g.Compute(p, b, e)]
double_all! = |gpu, kernel, bytes| {
	input = gpu.upload!(bytes)?
	p = gpu.pipeline!(kernel)?
	gpu.dispatch!(p, [input], 4)?
	gpu.read!(input)
}

Gpu(s) :: { device : { id : U64, tag : s } }.{
	# Buffer, Pipeline, Error; on; upload!, pipeline!, dispatch!, read! (stubs)
	run! : { id : U64, tag : s } => Try(List(U8), Gpu.Error)
	run! = |dev| double_all!(Gpu.on(dev), { contract: 1, source: "" }, [1, 2])
}
```

A second check confirmed the device form: a type module `GpuDevice(s) :: { io : ..., id : U64 }.{ ... }` with `open!` returning `GpuDevice(s)` and a method call `d.alloc!(16)` on it (the check used an earlier name, `alloc!`, for `buffer!`).

Findings from the checks:

- The error union in the alias must have a named extension (`..e`). With a closed union, a handle whose method returns one more tag is a type mismatch. With an anonymous `..`, the checker warns "redundant open tag union". The named form passed.
- The buffer and pipeline types are parameters of the alias (`b`, `p`), so the package never names the platform's types.
- `{ device }` alone is a block, not a record: write `{ device: device }`.
- Not checked: the alias across a package boundary, and a binding list that mixes buffers and surfaces through the alias (M5 checks both with a two-package fixture).

## 6. The GPU base (final in this stage)

### 6.1 Module map and the name `GpuDevice`

| Module (in `core`) | Contents | Kinds | Stage |
| --- | --- | --- | --- |
| `GpuDevice` | the device handle `GpuDevice(s)`; buffers, textures, samplers, surfaces; usage flags; owners; errors | 120, 122 to 124, 126 to 133 | 1 (132, 133 answer `Unsupported` until stage 2) |
| `Gpu` | the compute handle `Gpu(s)`; `Kernel`, `Binding`, compute pipelines, `dispatch!` | 121, 125 | 1 |
| `Worker` | named byte jobs | 140 to 142 | 1 |
| `Render`, `Frame`, `Controls`, `Asset`, `Audio` | see `gpu-game-design.md` | 134 to 136, 143 to 147 | 2 |

Why the name `GpuDevice`: the name `Device` must stay free for device features of mobile-native platforms (sensors, haptics and so on). The module also serves compute, not only drawing, so `Graphics` would mislead.

Why a separate resource module: usage is a property of the resource, not of the module that made it. One buffer can be storage for a compute pass and vertex data for a draw. A render-only package depends on `GpuDevice` and `Render`, not on `Gpu`; a compute-only package depends on `GpuDevice` and `Gpu`. The host has one handle table per device; `GpuDevice` is that table in Roc.

### 6.2 Principles

- Every operation is an `Io.op!` kind in the registry of section 6.5. Kinds from 96 up wait on the web without a wasm host change (section 1.2).
- Every wait (pipeline compile, dispatch completion, readback, surface layout, resize, next frame) is a cancellation point and returns `Err(Canceled)`.
- A host with no GPU path answers status 3. The modules map it to `Err(Unsupported(text))`. A host with a GPU path but no adapter answers `NoGpu` (section 6.13). Neither is a crash.
- Threading rule. Roc calls GPU kinds only on the UI thread: from handlers, from tasks, and (stage 2) from `roc_frame`. A `Worker` job never reaches the GPU: it is pure and gets no `Io`. On native hosts, GPU library calls never run on a fiber stack: Blitz runs them on the main stack (`call_on_main`); Android, macOS and DVUI run them on one GPU thread of the shared Zig GPU module from the start, with bytes copied into the thread's queue. On DVUI, DVUI's own drawing and the present run on the UI thread, on its main stack, as SDL's drawing does today; they use the same device as the GPU thread (section 6.11). No Roc value crosses to that thread.
- Shared device. The host owns one device per app and makes it at the first kind 120. `GpuDevice.open!` returns the same device to every caller. Blitz uses Vello's shared device (`window.rs:213`); with `BOINK_SHARED_GPU=0`, the main window's, and a surface in another window answers 3 (6.7, D2); with no window, a device of its own. Web uses one `GPUDevice` per page. Android and macOS make their own. DVUI makes it at start, before the first window, because DVUI draws its UI with it (section 6.11); kind 120 then returns it. Stage 2's `Render` uses the same device and the same handle table.

### 6.3 Status codes, errors and handles

| Status | Meaning | Error value |
| --- | --- | --- |
| 200 | done | |
| 2 | canceled (every waiting kind, as for the existing kinds) | `Canceled` |
| 3 | not on this host (`text` says what) | `Unsupported(Str)` |
| 6 | GPU path present, no adapter | `NoGpu` |
| 7 | job timeout (Worker only) | `Worker.Error` `Timeout` |
| 8 | out of memory | `OutOfMemory` |
| 9 | invalid input (`text`: the WGSL compiler's message, a stride or size mismatch, a stale handle) | `Invalid(Str)` |
| 11 | device or job lost (`text`) | `Lost(Str)` |
| 12 | refused (Worker only: the pool is full) | `Worker.Error` `Refused` |

`GpuDevice.Error : [Unsupported(Str), NoGpu, Invalid(Str), OutOfMemory, Lost(Str), Canceled]` is the one error type of `GpuDevice`, `Gpu` and (stage 2) `Render`.

Handles:

- A handle is a number inside a `core` nominal type. The host keeps one id space per device for every handle kind (buffers, textures, samplers, surfaces, pipelines, and the stage 2 bind groups). Ids stay below 2^32, so a 32-bit word carries one (the stage 2 command list does).
- Owner. Each created resource has an owner, `GpuDevice.Owner : [Task, App, Surface(GpuDevice.Surface)]`. `Task`: freed when the task scope that made it ends, also by cancellation (a render under `latest!`). `Surface(s)`: freed when the element of `s` goes (the Mandelbrot orbit and BLA buffers). `App`: freed by `free!` or with the device. `free!` frees any handle early. A stale handle answers 9, `Invalid`.
- Pipelines are cached by the host by a hash of the source, entry, workgroup and bindings, and belong to the device (`App`).

### 6.4 The modules (final signatures; sketch, not checked as a whole)

```roc
GpuDevice(s) :: { io : Io(s), id : U64 }.{
	Buffer := { id : U64, len : U64 }
	Texture := { id : U64, width : U32, height : U32, format : GpuDevice.Format }
	Sampler := { id : U64 }
	Surface := { id : U64, width : U32, height : U32, mode : GpuDevice.Mode }
	Usage : [Storage, Uniform, Vertex, Index, CopySrc, CopyDst, Indirect]      # Indirect: draw or dispatch arguments
	TextureUsage : [Sampled, StorageWrite, Target, CopySrc, CopyDst, Transient]
	Format : [Rgba8, Rgba8Srgb, Rgba16Float, R32Float, Depth32, R8, Rg8, Rg16Float, Bgra8, Bgra8Srgb, Rgba32Float, Depth24Stencil8]
	Wrap : [Clamp, Repeat, Mirror]
	Compare : [None, Less, LessEqual, Equal, GreaterEqual, Greater, NotEqual, Always, Never]
	Dimension : [D2, D2Array, Cube, D3]
	Mode : [Storage, Target]
	Owner : [Task, App, Surface(GpuDevice.Surface)]
	Error : [Unsupported(Str), NoGpu, Invalid(Str), OutOfMemory, Lost(Str), Canceled]

	## The device of this app. One per app; the host makes it at the first call.
	open! : Io(s) => Try(GpuDevice(s), GpuDevice.Error)                                         # 120

	upload! : GpuDevice(s), { usage : List(GpuDevice.Usage), owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Buffer, GpuDevice.Error)   # 122
	buffer! : GpuDevice(s), { size : U64, usage : List(GpuDevice.Usage), owner : GpuDevice.Owner } => Try(GpuDevice.Buffer, GpuDevice.Error) # 123
	write! : GpuDevice(s), GpuDevice.Buffer, U64, List(U8) => Try({}, GpuDevice.Error)          # 124
	read! : GpuDevice(s), GpuDevice.Buffer, U64, U64 => Try(List(U8), GpuDevice.Error)         # 126
	## Free any handle: a buffer, texture, sampler or pipeline id.
	free! : GpuDevice(s), U64 => {}                                                            # 127

	## The surface of the element named `name`, in `Storage` mode. Waits until it is laid out.
	surface! : GpuDevice(s), Str => Try(GpuDevice.Surface, GpuDevice.Error)                    # 128
	## Wait until the surface's size changes; the new surface.
	resized! : GpuDevice(s), GpuDevice.Surface => Try(GpuDevice.Surface, GpuDevice.Error)      # 129
	## Present a `Storage` surface and wait for the next frame of the display.
	frame! : GpuDevice(s), GpuDevice.Surface => Try({}, GpuDevice.Error)                       # 130
	## Empty bytes: no initial data. Else the byte layout below.
	texture! : GpuDevice(s), { width : U32, height : U32, format : GpuDevice.Format, usage : List(GpuDevice.TextureUsage), dimension ?: GpuDevice.Dimension, layers ?: U32, depth ?: U32, samples ?: U8, mips ?: U32, generate_mips ?: Bool, owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Texture, GpuDevice.Error) # 131
	sampler! : GpuDevice(s), { filter : [Nearest, Linear], wrap : GpuDevice.Wrap, wrap_u ?: GpuDevice.Wrap, wrap_v ?: GpuDevice.Wrap, wrap_w ?: GpuDevice.Wrap, compare ?: GpuDevice.Compare, anisotropy ?: U8, lod_min ?: F32, lod_max ?: F32 } => Try(GpuDevice.Sampler, GpuDevice.Error)        # 132, stage 2
	## The surface of the element named `name`, in `Target` mode: draws go to the screen texture.
	target! : GpuDevice(s), Str => Try(GpuDevice.Surface, GpuDevice.Error)                     # 133, stage 2
	## The error as one line of text, for a status line of the app.
	message : GpuDevice.Error -> Str
	## For the modules over the device (`Gpu`, stage 2 `Render`): one GPU kind on the io of the device; the answer on 200, else its error.
	op! : GpuDevice(s), U32, U64, Str, List(U8) => Try(Io.Answer, GpuDevice.Error)
}

Gpu(s) :: { device : GpuDevice(s) }.{
	Kernel : { ... }                    # section 5.3
	Binding : { ... }                   # section 5.3
	Pipeline := { id : U64 }
	Bind : [Buf(GpuDevice.Buffer), Tex(GpuDevice.Texture), Surf(GpuDevice.Surface)]

	on : GpuDevice(s) -> Gpu(s)
	## Compile once. The host caches pipelines by a hash of the source, entry, workgroup and bindings.
	pipeline! : Gpu(s), Gpu.Kernel => Try(Gpu.Pipeline, GpuDevice.Error)                        # 121
	## Run `items` invocations in one dimension. Waits until the GPU has finished.
	dispatch! : Gpu(s), Gpu.Pipeline, List(Gpu.Bind), U32 => Try({}, GpuDevice.Error)         # 125
	## Run a grid of x by y by z invocations (a 4K surface: { x: 3840, y: 2160, z: 1 }).
	dispatch_grid! : Gpu(s), Gpu.Pipeline, List(Gpu.Bind), { x : U32, y : U32, z : U32 } => Try({}, GpuDevice.Error) # 125
	# Forwarders, so that `Gpu(s)` alone satisfies a package's compute alias:
	# upload!, buffer!, write!, read!, free!, frame! (each calls the GpuDevice function).
}
```

`GpuDevice(s)` is also a method receiver: `device.surface!("fractal")` works. The stage 1 Roc module is complete. Stage 2 adds no function to it.

Notes from the code (GPUS0, GPU1):

| Item | Rule | Why |
| --- | --- | --- |
| `:=` for `Buffer`, `Texture`, `Sampler`, `Surface`, `Pipeline` | the fields are readable outside the module (`b.id`, `sf.width`); `GpuDevice(s)` and `Gpu(s)` stay `::` | a nested `::` type is opaque outside its file: `Gpu.roc` cannot read `x.id` of a `Buffer`, and an app cannot read `sf.width` |
| `message` | kept | an app shows the error in one line (examples/gpu_l3, tests/spec/gpu.roc) |
| `op!` | replaces the spike's `io_of` and `error_of` | `Gpu` (and stage 2 `Render`) send their kinds on the device's io and map the status with the same table, without access to the io field |
| `dispatch_grid!` | `global_invocation_id` covers x by y by z; workgroups `ceil(x / workgroup)` by `y` by `z` | one dimension stops at 65535 workgroups (4.19 M items at 64): a 4K surface (8.3 M pixels) needs two dimensions. A translated kernel counts a grid row by row, so its `Wgsl.Id` is the same in both (8.2) |
| Pipeline cache key | the whole kind 121 `body` (entry, workgroup, bindings) and the source; the same on every host (gpu.js, `hostlib/gpu/table.zig` `pipelineKey`) | one source with two layouts is two pipelines, each checked against its own bindings |
| The kind 120 mark | `open!` sends `text` `boink:core.GpuDevice.open!`; `boink build` puts gpu.js in a site only when the wasm holds that text (section 6.8) | an app with no GPU gets no byte of gpu.js |

The optional fields (`?:`) let a caller omit them. The Roc module reads each one with `??` and sends every value to the host. A `??` default in the signature is not possible, because the compiler allows it only in the record of a nominal type (checked with `roc_check`).

**Sampler fields.**

| Field | Default | Meaning |
| --- | --- | --- |
| `wrap_u`, `wrap_v`, `wrap_w` | `wrap` | the wrap mode of one axis |
| `compare` | `None` | `None`: a normal sampler. Else a comparison sampler with this function |
| `anisotropy` | 1 | the largest anisotropy. A value above 1 needs `filter: Linear` |
| `lod_min`, `lod_max` | 0, 32 | the mip level range |

`filter` applies to magnification, minification and the choice of mip level. A host answers status 3 for a value that it does not support (for example a comparison sampler on a host that has none). It answers 9 for a wrong combination: `anisotropy` 0, `anisotropy` above 1 with `Nearest`, or `lod_min` above `lod_max`.

**Texture fields.**

| Field | Default | Meaning |
| --- | --- | --- |
| `dimension` | `D2` | `D2`, `D2Array`, `Cube` or `D3` |
| `layers` | 1 | `D2Array`: the number of layers. `Cube`: the number of cubes, 6 layers each |
| `depth` | 1 | `D3`: the size on the third axis |
| `samples` | 1 | samples per texel. Above 1: `D2` only, one mip level, no initial data |
| `mips` | 1 | the number of mip levels, from 1 to the full chain of the largest size |
| `generate_mips` | `False` | the bytes hold level 0 only, and the host makes the other levels from it |

A `layers` value other than 1 needs `D2Array` or `Cube`, and a `depth` value other than 1 needs `D3`. Else the host answers 9. It also answers 9 for 0 in a count, for `generate_mips` with empty bytes, and for a byte length that does not match.

**Byte layout of the upload.** An empty list means no initial data. Else the list holds, with no header and no padding:

1. The mip levels in order, level 0 first. With `generate_mips`, level 0 only. Without it, all `mips` levels.
2. In each level, the slices in order. `D2Array`: layer 0 first. `Cube`: cube 0 first, and in each cube the faces +X, -X, +Y, -Y, +Z, -Z. `D3`: z = 0 first. `D2` has one slice.
3. In each slice, the rows from top to bottom, tightly packed. A row is the level width times the bytes per texel. A host adds the row alignment that its GPU library needs.

Level i has the size max(1, size >> i) on each axis. The layer count does not change with the level. The `depth` of a `D3` texture does.

**Formats.** Bytes per texel: `R8` 1; `Rg8` 2; `Rgba8`, `Rgba8Srgb`, `Bgra8`, `Bgra8Srgb`, `Rg16Float` and `R32Float` 4; `Rgba16Float` 8; `Rgba32Float` 16. The depth formats `Depth32` and `Depth24Stencil8` take no initial data. A host answers status 3 for a format and usage pair that the device does not support, for initial data in a depth format, and for `generate_mips` on a format that it cannot filter. Compressed formats (BC, ASTC, ETC2) are left for a later capability kind.

### 6.5 Kind registry (one table for every platform)

The table goes into `docs/gpu/DESIGN.md` 5.3, next to the platform-only kinds. Arguments use the existing `Io.op!` fields: `num`, `text`, `body`.

| Kind | Module | Operation | Arguments | Answer | Waits | Stage |
| --- | --- | --- | --- | --- | --- | --- |
| 120 | `GpuDevice` | open | `text` `boink:core.GpuDevice.open!` (the mark of 6.4; hosts ignore it) | 200 `num` device, `text` the adapter (web: vendor, architecture, description of `GPUAdapterInfo`; native: device and backend); 3; 6 | yes | 1 |
| 121 | `Gpu` | compute pipeline | `num` the contract (1); `text` WGSL; `body` `ENTRY\nWORKGROUP\n`, then a line `SLOT ACCESS STRIDE` per binding (ACCESS `r`, `rw` or `s`), UTF-8 | 200 `num` pipeline; 9 | yes | 1 |
| 122 | `GpuDevice` | upload | `num` usage bits; `text` owner; `body` bytes | 200 `num` buffer; 8 | yes | 1 |
| 123 | `GpuDevice` | buffer | `num` size; `text` `USAGE\tOWNER` | 200 `num` buffer; 8 | yes | 1 |
| 124 | `GpuDevice` | write | `num` buffer; `text` offset; `body` | 200; 9 | yes | 1 |
| 125 | `Gpu` | dispatch | `num` pipeline; `text` `ID,ID,...\tX` or `ID,ID,...\tX Y Z` (the invocations in each dimension; a missing one is 1) | 200; 9 (also: more than the device's workgroups in one dimension) | yes | 1 |
| 126 | `GpuDevice` | read | `num` buffer; `text` `OFFSET\tLEN` | 200 `body` | yes | 1 |
| 127 | `GpuDevice` | free | `num` handle | 200 | no (web: `NO_WAIT` in host.zig, the plain import `js_io`) | 1 |
| 128 | `GpuDevice` | surface (`Storage`) | `text` name | 200 `num` surface, `text` `W\tH` | yes | 1 |
| 129 | `GpuDevice` | resized | `num` surface; `text` `W\tH`, the size the app knows (a resize between two calls is not lost) | as 128 | yes | 1 |
| 130 | `GpuDevice` | frame | `num` surface | 200 | yes | 1 |
| 131 | `GpuDevice` | texture | `num` packed size; `text` `FORMAT\tUSAGE\tMIPS\tOWNER\tDIMENSION\tLAYERS\tDEPTH\tSAMPLES\tGENERATE`; `body` bytes | 200 `num` texture; 3; 8; 9 | yes | 1 |
| 132 | `GpuDevice` | sampler | `text` `FILTER\tWRAP_U\tWRAP_V\tWRAP_W\tCOMPARE\tANISOTROPY\tLOD_MIN\tLOD_MAX` | 200 `num` sampler; 3; 9 | yes | 2 |
| 133 | `GpuDevice` | surface (`Target`) | `text` name | as 128, `text` `W\tH\tFORMAT` | yes | 2 |
| 134, 135 | `Render` | render pipeline; bind group | `gpu-game-design.md` 11.3 | | yes | 2 |
| 136 | `Gpu`, `Render` | submit a command list (`submit!`) | `num` 0; `body` the list | 200 `body` the readbacks, after the GPU; 3; 8; 9; 11 | yes | 2 |
| 136 | `Gpu` | send a command list (`send!`) | `num` `ahead`, 1 to 4; `body` the list | 200 `num` the ticket, from 1, once the list is submitted; 3, 9 or 11 when the list did not run | yes | 3 |
| 137 | `Gpu` | limits | | 200 `text` a line `NAME VALUE` per limit; 3 | yes | 2 |
| 138 | `Gpu` | wait for a sent list (`wait!`) | `num` the ticket | 200 `body` the readbacks, `text` `BUSY_NS\tEXACT` (`EXACT` 1 or 0); 8; 9 (also: unknown ticket); 11 | yes | 3 |
| 139 | | kept free for GPU work | | | | |

Kind 138 and a `num` of 136 above 0 are in the web host, the Blitz host and the GPU service of the Zig hosts (`hostlib/gpu/gpu.zig`: Android, macOS and DVUI), with `EXACT` 1 where the device has GPU timestamps (the time between a timestamp at the start and one at the end of the list), else 0 (the clock). A host without them answers status 3 to kind 138 and runs kind 136 as `submit!` with `num` 0 in the answer; `send!` gives `Unsupported` for that answer.
| 140 to 142 | `Worker` | submit; wait; cancel | section 7.1 | | 140 no, 141 yes, 142 no | 1 |
| 152 | `Worker` | one message to a service, from a task (`call!`) | `num` the port, `body` the message | 200 `body` the answer; 2; 11 `text` why the service crashed; 12 the port is closed or lost | yes | 2 |
| 143 to 145 | `Asset` | texture; sound; bytes | `gpu-game-design.md` 8.1 | | yes | 2 |
| 146, 147 | `Audio` | commands; resume | `gpu-game-design.md` 9.1 | | 146 no, 147 yes | 2 |
| 148, 149 | | kept free | | | | |

A stage 1 host answers status 3 for every stage 2 kind. The web already does this for unknown kinds (`runtime.js:2551` to `:2552`). The usage bits follow the order of the `Usage` and `TextureUsage` tags, low bit first. In the `text` of kinds 131 and 132, a tag is its Roc name, a number is decimal text, and `GENERATE` is 0 or 1. Every field is present, with the defaults of 6.4 filled in.

### 6.6 Surfaces, modes and elements

The API call is the same everywhere: `device.surface!("fractal")`. One element marker serves both modes. The element that carries the name differs per vocabulary:

| Platform | Element in the template | Host object | `Storage` mode (stage 1) | `Target` mode (stage 2) |
| --- | --- | --- | --- | --- |
| web | `<canvas data-gpu="fractal">` | the canvas, `getContext("webgpu")` | configured `rgba8unorm`, usage `RENDER_ATTACHMENT` and `COPY_DST`; each `frame!`: `getCurrentTexture()`, copy the storage texture into it | configured with `getPreferredCanvasFormat()`, usage `RENDER_ATTACHMENT`; passes draw into `getCurrentTexture()` |
| blitz | `<canvas data-gpu="fractal">` | a `GpuSurfaceWidget` (section 6.7) that owns one `Rgba8Unorm` texture | the app writes the texture; Vello paints it | passes draw into the same texture; Vello paints it |
| android | `gpu-surface` with `name="fractal"`, in `Views.kt` | `AndroidExternalSurface`, its `Surface` to an `ANativeWindow` through JNI | a `wgpu-native` Vulkan surface; copy, then present | passes draw into the swapchain texture |
| macos | `ui-gpu-surface`, next to `ui-surface` (`Views.swift:282`) | an `NSView` with a `CAMetalLayer` | a `wgpu-native` Metal surface; copy, then present | passes draw into the swapchain texture |
| dvui | `Dvui.canvas([Dvui.gpu("fractal"), ...], shapes)`, on the wire `<canvas gpu="fractal">` (`Dvui.canvas`: `packages/dvui/Dvui.roc`, not in 0.0.8: GPU17) | the canvas widget and one `Rgba8Unorm` texture per surface, wrapped as a `dvui.Texture` by the render module | the app writes the texture; at `frame!` the canvas draws it in the next DVUI frame (section 6.11) | passes draw into the same texture; DVUI draws it (D3; before D3, kind 133 answers 3) |

Rules:

- The mode of a surface is fixed by the first kind that opens its name (128 or 133). Another mode for the same name answers 9, `Invalid`. So the host configures the canvas or swapchain once, in the right mode.
- In `Storage` mode the host owns one `rgba8unorm` storage texture per surface, sized in device pixels. The app writes it with `Surf(surface)`. The host presents it at `frame!`.
- On Blitz and DVUI, the surface texture has the usages `STORAGE_BINDING`, `RENDER_ATTACHMENT`, `TEXTURE_BINDING` and `COPY_SRC` from stage 1. So `Target` mode reuses the stage 1 texture with no change.
- A resize makes a new texture and wakes `resized!`. The old picture stays, scaled, until the app writes the new one.
- Resources with the owner `Surface(s)` are freed when the element goes.
- The host sets the `width` and `height` attributes of a web `<canvas data-gpu>` (the surface size in device pixels). The render law of the check flavor (runtime.js `canon`) leaves those two attributes out on an element with `data-gpu`, as it leaves out a `details`' `open`.

The HTML templates of web and Blitz share the spelling `<canvas data-gpu>`. The Android, macOS and DVUI vocabularies are not HTML, so they need their own element. DVUI's `canvas` already takes pointer handlers (`Dvui.roc:1260`), and its shapes draw over the GPU picture. Open question 3 asks for one typed helper.

### 6.7 Blitz display path (verified by reading at Blitz rev 6636442, not run)

| Mechanism | State |
| --- | --- |
| `<canvas src=N>` | `mutator.rs:451` calls `load_custom_paint_src` (`mutator.rs:1509`), which stores `CanvasData`. `document.rs:2684` makes the document redraw every frame. Nothing in `blitz-paint` reads `CanvasData`. **Vestigial.** |
| Custom widgets (`Widget` trait, `blitz-dom/src/node/custom_widget.rs:75`) | Live. `blitz-paint/src/lib.rs:54` paints every custom widget. `DocumentMutator::set_custom_widget` is public (`mutator.rs:597`, `document.rs:945`). |
| Feature flags | `custom-widget` of `blitz-dom` and `blitz-paint`. Boink does not enable it (`blitz/host/Cargo.toml:31`). |
| GPU access in a widget | `renderer_specific_context()` gives the wgpu `DeviceHandle` (`anyrender_vello-0.16.0/src/window_renderer.rs:227`). |
| Showing a texture | `try_register_custom_resource(Box<wgpu::Texture>)` (`window_renderer.rs:199`) gives a `ResourceId`; a scene paints it with `Paint::Resource` (`anyrender-0.15.0/src/types.rs:66`). Boink's patch 0001 keeps this path (`texture_handles`). |
| Texture rules | Vello needs `Rgba8Unorm` and `COPY_SRC`, and copies the texture into its atlas each frame (`vello-0.12.0/src/lib.rs:564`). |

Host steps: turn on `custom-widget`; when the DOM layer (`blitz/host/src/blitzview.rs`, `apply_run`) sets `data-gpu` on an element, call `set_custom_widget` with a `GpuSurfaceWidget`; the widget keeps the texture, registers it once per size and returns one rectangle with `Paint::Resource`; `requires_redraw` is true only while the surface is dirty.

M1 (GPU7, `blitz/host/src/gpu_compute.rs`, implemented and run): the rules of the Blitz GPU kinds.

| Item | Rule | Why |
| --- | --- | --- |
| D1: the device | One device per app. A window app: the main window's device (Vello's shared device; with `BOINK_SHARED_GPU=0`, the main window's own). Kind 120 waits until the main window has a device. No window (the spec host, `--boink-run`, `--boink-screenshot`): a device of the GPU module's own, made at the first kind 120 (section 7 item 8). No adapter: 6, `NoGpu` | The handle table, the owners and the pipeline cache stay on one device, as on the other hosts. Vello's device is the one that paints the canvas, so a surface texture needs no copy |
| D2: a surface on another device | Only with `BOINK_SHARED_GPU=0`: a `<canvas data-gpu>` in a window whose device is not the app's is refused, kind 128 answers 3 with the text "the canvas NAME is in window K, which has a GPU device of its own (BOINK_SHARED_GPU=0)" | A copy between two devices goes through the CPU each frame: slow and much code, for a switch that is a fallback for drivers. A clear status is the simplest sound rule. The default (one shared device) has no such case |
| Device identity | A device is its instance and its device: wgpu compares devices by their id in the instance, and two instances give the same first id | found when the D2 check passed with two devices |
| Limits | The adapter's `max_buffer_size` and `max_storage_buffer_binding_size`, as gpu.js and gpu.zig ask: on the module's device, and on the windows' device through anyrender patch 0005 | The states of a 4K kernel are over the default 128 MiB a binding |
| Registry | The surfaces are in a host registry keyed by the `data-gpu` name; the widget reads its name from `attribute_changed` and paints the registry's texture, scaled to its box | The widget is a `Box<dyn Widget>` with no downcast |
| Device outside paint | `window.rs` gives each window's `current_device_handle()` to the module at each frame | Paint is the only place that gets the device from Blitz |
| Resize | Paint, or the end of a task turn with no window, sees a box of another size and wakes `resized!` with a completion. Kind 129 makes the new texture (the old picture copied where it fits) on the main stack of the turn. Paint calls no Roc and makes no texture | Roc runs only in turns |
| Frame | A window: kind 130 asks the canvas's window for a redraw and answers after the canvas painted (Vello copies the texture each frame). No window: one frame of 16 ms | A write to the texture shows only at a redraw |
| Errors | Each call of the module is in a validation, internal and out-of-memory error scope: 9 or 8 with wgpu's text | wgpu panics on an uncaptured error, and the host aborts on a panic |
| Main stack | Every wgpu call is in `call_on_main`. A free from a fiber (kind 127, the end of a task's scope for owner `Task`) moves the object to a list that the main stack drops | Section 6.2 |
| Waits | A dispatch and a read wait on a poll thread (`device.poll` until the submission ended), which pushes a completion; a cancellation point. A canceled wait leaves the GPU work to end; its completion is dropped as stale | The main loop does not block on the GPU |
| Headless paint | `vello_cpu` paints the canvas blank: the texture is on a wgpu device that `vello_cpu` does not have | Screenshots and goldens do not need a GPU |
| Focus (GPU6 finding 7) | A custom widget canvas takes the focus on pointerdown. Not changed; note only | |

### 6.8 Host implementations

| Platform | Code that implements the GPU kinds | GPU library | Device |
| --- | --- | --- | --- |
| web | `runtime.js` dispatch to the add-on file `www/gpu.js`, like `stream.js`; kind 127 answers at once through `js_io`. `boink build` (site and `Web.single`) adds gpu.js only when the wasm holds the kind 120 mark (6.4), so other apps get 0 B more | browser WebGPU | `navigator.gpu.requestAdapter()`, one per page |
| blitz | Rust, a new `host/src/gpu_compute.rs` | `wgpu` 30.0.2 (already linked) | Vello's shared device (`window.rs:213`) |
| android | Zig, a new `gpu.zig` in the shared engine adapter, linked by the Android root; one GPU thread | `wgpu-native` through `webgpu.h` | its own; Kotlin passes the `ANativeWindow` |
| macos | the same `gpu.zig` | `wgpu-native` through `webgpu.h` | its own; Swift passes the `CAMetalLayer` |
| dvui | `gpu.zig` in `window-gpu` (in process, 6.11), and `gpu.zig` in `libboink_gpu` for `--headless` (`dlopen` at the first kind, 6.11) | `wgpu-native` through `webgpu.h` (backends per OS, section 6.13) | its own; `window-gpu` shares it between DVUI's drawing (P) and the GPU kinds (G) |

Why not one Rust crate for all native hosts: Blitz must use Vello's device, so its code is inside the Rust host anyway. macOS, Android and DVUI have no Rust in their build. A prebuilt `wgpu-native` with its C header fits their Zig engine, which they already share. `webgpu.h` follows the same object model as the JavaScript API, so the web and the Zig code read alike. Three implementations of one small kind table is the cost. One shared test list (section 9.1) holds them together.

Each implementation keeps the handle table, the owner lists and the pipeline cache in one place, so stage 2's render kinds and command replay use them without a second table. The pipeline cache key is the same on every host: the whole kind 121 `body` (entry, workgroup, bindings) and the WGSL source (`hostlib/gpu/table.zig` `pipelineKey`, `www/gpu.js` `pipeline`).

Placement rule for `gpu.zig` (added for DVUI): it imports nothing of the macOS engine root and calls no Swift or JNI symbol. It takes its allocator, a wake function (called on the GPU thread when an answer is ready) and the native surface handle from its host. Then the macOS, Android and DVUI hosts link the same file. This changes no kind, signature or status; it fixes only where the file lives (`hostlib/gpu/`, beside `hostlib/engine/`).

### 6.9 Frame budget

- One dispatch should take about 8 ms or less of GPU time, so the UI stays smooth. The app sizes chunks by iterations per dispatch.
- Windows resets the GPU after about 2 s in one submission (TDR). Browsers and Android drivers have similar watchdogs (limits unverified). Chunking avoids them.
- On Blitz, Vello copies the surface texture into its atlas every frame it is drawn. A 4K texture is about 33 MB. Cost unmeasured.

### 6.10 What stage 2 adds to stage 1 code

Stage 2 changes no kind, signature, status code or handle rule of this document. It still adds code in these places, because each needs stage 2 types or a stage 2 decision:

| Place | Addition | Why it cannot be in stage 1 |
| --- | --- | --- |
| each platform's `main.roc` `provides`, and the glue | the entry `roc_frame` | its type uses `Frame` types; a provided entry changes the glue, so the hosts are built from source again (section 9) |
| `core.App` (`core/App.roc:26`) | the optional field `game ?: Frame.Loop(model)` | `Frame` does not exist in stage 1 |
| the Boink engine (`hostlib/engine/engine.zig`, the Blitz engine) | a labeled refresh with no handler (`gpu-game-design.md` 4.5) | it is a Boink core change, not GPU code; it serves only the frame loop |
| the GPU service of each host | kinds 132 to 136 and the command replay, on the same device and handle table | additive: new branches of the same dispatch |
| the hosts' vsync path | a loop that calls `roc_frame` (rAF on the web, `RedrawRequested` on Blitz, Choreographer, display link) | additive |
| the hosts | kinds 143 to 147: asset loaders and a mixer | additive |

DVUI gets these rows with D3 (section 1.6). Before D3, it answers every stage 2 kind with status 3 (`gpu-game-design.md` 2.5).

### 6.11 DVUI renderer and display path

**Facts** (`dvuilib/`, `sdllib/` as in section 1.6):

- DVUI splits a backend into a platform part and a render part. The render part has 10 required functions (`drawClippedTriangles`, `textureCreate`, `textureDestroy`, four `texture*Target` functions, `textureFromTarget`, `textureFromTargetTemp`, `renderTarget`) and 6 optional ones (`begin`, `end`, `renderPresent`, `textureUpdate`, `readPixels`, `textureBlend`) (`dvuilib/src/Backend.zig:19` to `:29`, `:89` to `:230`). `textureUpdateSubRect` stays in the platform part (`Backend.zig:121` to `:124`).
- Upstream render modules: `render/opengl.zig` (378 lines, for the `glfw`, `wio` and `pugl` backends), `render/vulkan.zig` (1,447 lines, `wio` only) and `render/vulkan/renderer.zig` (2,196 lines, `vulkan_external`: it records into the app's command buffer on the app's `VkDevice`) (`dvuilib/build.zig:1369` to `:1406`). The Vulkan modules take only the `wio` or `.custom` backend (`build.zig:188` to `:194`). The `sdl3` backend does not use the split: it draws with its own `SDL_Renderer`.
- No DVUI backend or render module on wgpu exists, upstream or in the community (web search, 2026-12-22).
- `wgpu-native` gives native handles for Metal only, and takes WGSL, SPIR-V or GLSL as input. It has no Vulkan export or import and no call that returns translated shader text (`ffi/wgpu.h` on `trunk`, read 2026-12-22).
- SDL 3.4's 2D renderer has a `gpu` driver over SDL_GPU. It takes an outside `SDL_GPUDevice` (`sdllib/include/SDL3/SDL_render.h:344`; `sdllib/src/render/gpu/SDL_render_gpu.c:1717`), gives its own device (`SDL_render.h:577`) and wraps an outside `SDL_GPUTexture` (`SDL_render.h:831`; `SDL_render_gpu.c:345`). Without the property, each renderer makes its own device (`SDL_render_gpu.c:1761`), so each child window has another one.
- SDL's OpenGL renderer wraps an outside GL texture (`SDL_render.h:821`). It has no property for its GL context; it makes the context current before it draws (`sdllib/src/render/opengl/SDL_render_gl.c:279`). `SDL_FlushRenderer` marks its cached GL state invalid (`sdllib/src/render/SDL_render.c:375` to `:380`).

**Options**

- (a) Read back and upload: the earlier design. The GPU texture is copied to a mapped buffer and uploaded into the canvas's SDL texture at each `frame!`.
- (b) SDL_GPU: (b1) DVUI's `sdl3gpu` backend on a Boink-owned `SDL_GPUDevice` (`dvuilib/src/backends/sdl3gpu.zig:553`); (b2) keep `sdl.zig`, force SDL's `gpu` render driver, run the GPU kinds on its device and wrap their textures. The GPU kinds then run on SDL_GPU, not on `webgpu.h`.
- (c) A DVUI render module on `wgpu-native`, owned by Boink. DVUI draws on the device of `gpu.zig`. SDL keeps the windows and the input.
- (d) Share SDL's OpenGL context: GL 4.3 compute shaders write a GL texture, which SDL wraps.
- (e) Share Vulkan: (e1) SDL's Vulkan render driver on wgpu's `VkDevice`, which wraps wgpu's `VkImage` (`SDL_render.h:348` to `:353`, `:829`, `:830`); (e2) DVUI's `vulkan_external` render module on wgpu's `VkDevice`.
- (f) A child native surface (an X11 child window or a Wayland subsurface) over the canvas.
- (g) DVUI's raylib backend. (h) Dawn in place of `wgpu-native`.

| Option | Zero copy | Shaders | Stage 1 fit | Stage 2 fit | macOS, Linux, Windows | Work (estimate) | Risk | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| (a) | no: 2 to 5 ms per present at 1080p, 8 to 20 ms at 4K, plus one frame of latency (estimate, not measured) | WGSL | good: shared `gpu.zig` | poor: a copy every frame; no vsync | all three | 200 to 400 host lines | low | rejected: the copies stay forever, and stage 2 needs a swap anyway |
| (b1) | yes | SPIR-V, MSL, DXIL | poor: a second GPU service over SDL_GPU | good: depth, vsync, compute in SDL_GPU | all three | the second service, 2,000 to 3,000 lines; child windows, `readPixels`, sub-rect upload and blend modes added to `sdl3gpu.zig` (absent today) | high: two GPU services drift; WGSL cannot reach it | rejected |
| (b2) | yes (main window); child windows need a `sdl.zig` patch to share the device | SPIR-V on Linux | poor: as (b1) | good | all three | the second service; no DVUI change for the main window | high: as (b1) | rejected |
| (c) | yes | WGSL | good: one device, as Blitz | good: `Target` mode, depth, Fifo | all three | render module 700 to 1,000 lines; `sdl.zig` patch 150 to 300 lines (or a 2,400-line copy as a `.custom` backend); a surface per window on each window system | medium: GL surfaces unverified (6.13); present that blocks (below) | **recommended, both stages** |
| (d) | yes | GLSL 4.30 | poor: a second GPU service over GL; no GLSL compute emitter yet | fair: depth and vsync through SDL's context, with state saved around each frame | Linux, Windows; macOS has GL 4.1, no compute | GL service 2,000+ lines; a GLSL compute emitter | high: GL state shared with SDL's cache; driver variance | rejected |
| (e1), (e2) | yes | WGSL | good | good | Linux, Windows | (e2) needs no render module; both need Vulkan handles from wgpu: a fork of `wgpu-native` or a Rust shim over `wgpu-hal` (`as_hal`), so a Rust toolchain in the DVUI build; (e2) also a `.custom` platform backend | high: image layouts and queue order between two users of one `VkDevice` | second choice; reopen if `wgpu-native` exports Vulkan handles |
| (f) | yes | WGSL | poor | poor | Linux | X11 and Wayland paths | high: DVUI cannot draw over the surface | rejected |
| (g) | no gain over (d) | GLSL | as (d) | as (d) | as (d) | as (d), plus a rewrite of the host's SDL code | high | rejected |
| (h) | unverified: Dawn's Vulkan interop API was not read | WGSL | fair | fair | all three | a C++ build of Dawn, and a host unlike Android's and macOS's | high | rejected |

**Recommendation: (c) for stage 1 and stage 2.** The deciding reason: it is the only option with no copy that keeps one shader language (WGSL) and one GPU service (`gpu.zig`). DVUI becomes one more `wgpu-native` host, and its display works like Blitz's: the UI renderer and the GPU kinds share one device. One path serves both stages, so no read-back code is written and then thrown away.

How (c) is built (0.0.9, `window-gpu`):

| Part | As built |
| --- | --- |
| Device | `gpu.zig` makes the device when the GPU host starts (start order in 6.13). Kind 120 returns the same device. wgpu-native is loaded by `dlopen` beside the program (`$BOINK_WGPU_LIB` first) |
| Backend | `platforms/dvui/host/gpu_backend.zig`: a DVUI `.custom` backend over DVUI's `sdl.zig`. The platform part is `sdl.zig` (events, clipboard, cursor, text input, AccessKit, title, child windows). The render part records DVUI's calls into a frame record (`hostlib/gpu/uiframe.zig`, `uirec.zig`). The UI thread never calls wgpu. DVUI's own renderer is a 1x1 software renderer that nothing draws with |
| Frame record | Per window and per frame: the texture creates, updates and destroys; the passes (a DVUI target or the window); the draws (texture or canvas, blend, scissor, vertex and index ranges). Vertices are DVUI's 20-byte `Vertex`. About 0.1 to 0.4 MB at 1080p, in place of the 8.3 MB picture of the read-back path |
| Present thread P | `hostlib/gpu/present.zig`: one thread for all windows. It owns the surfaces (one `WGPUSurface` per SDL window), the DVUI pipeline, the texture and target tables. It draws each record in one pass and presents with Fifo and frame latency 1 |
| Canvas | `<canvas gpu="NAME">` draws the canvas texture of G as a draw of P's pass, under the canvas's shapes. No copy, no swizzle, no upload, no `screen` call |
| Order | A frame list of turn f goes to G. P draws record f only after G has run that list, so the queue order is the app's order. Two record slots per window keep the UI thread from waiting |
| `frame!` (kind 130) | Marks the canvas dirty and answers after P has presented the record that draws it. With no window shown (hidden or occluded), it answers at once |
| Resize | P configures the surface again on a size change, and on `Outdated` or `Lost`. `SuccessSuboptimal` is presented as it is |
| Device lost | G answers the app with status 11. P stops, and the host exits 1 with `[host] GPU device lost: <why>` |

Device lock (wgpu-native v29.0.1.1): wgpu-core 29 holds the device's fence lock across a surface acquire (up to a fixed 1000 ms timeout) and across a present. A submit or poll of G then waits for P: spike DVP0 measured G stalls of up to 2.5 s. P holds `DeviceLock` (`gpu.zig`) around acquire, present, configure, and its create and encode calls. G tries the lock at the start of each round and defers the round when P holds it, so G does not wait for P. Error scopes are one stack per device, so P pushes none, and its calls never overlap G's scopes. The note for wgpu-core 30 (now pinned: the fork release v30.0.0-rb.1; details in docs/design/perf/frame-pipelining.md, step 0): wgpu-core 30 has no fence lock across acquire and present. Present still holds the device's `command_indices` lock across the HAL present, and configure still waits for idle. Error scopes are still one stack per device in wgpu-native. With a wgpu-native release on wgpu-core 30, P keeps the lock only around its creates and encodes. `Present.surfaceHold` in `present.zig` is the one place to change. Not verified here: a real GPU and display (the vsync wait), presents from P on macOS and Windows, and ASan or TSan runs.

Pacing:

| Case | Present | Turns and DVUI frames |
| --- | --- | --- |
| No frame loop | Fifo, latency 1 | On demand (an event, a dirty tree, DVUI's deadline). The cap of 60 frames a second stays |
| Frame loop runs, window shown | Fifo, latency 1 | Each free record slot of the main window is the vsync signal: the next turn and the frame's DVUI draw. The 60 fps cap is off |
| Window hidden, minimized or occluded (SDL events) | No acquire | No turns and no DVUI frames. A show or expose event resumes the loop |
| Record throttled (no texture: the acquire timed out after 1000 ms, or the present failed) | P reports `throttled` | The loop stops and tries again after 250 ms, or at the next show or expose event |

Stage 1 as built (0.0.9): The first build of this stage read the canvas back into an SDL texture (option (a)). Option (c) replaced it in the window host. The read-back stays only in the headless host and the spec hosts:

| Host | Program | GPU kinds 120 to 131 | Display |
| --- | --- | --- | --- |
| `window` | A DVUI window app without the mark `boink:core.GpuDevice.open!` | Status 3, text `core GpuDevice: this program has no GPU host (boink build gives it to an app that uses GpuDevice)`. No wgpu-native and no `libboink_gpu` in the program | SDL_Renderer, as before. The frame loop paces on a 60 Hz timer |
| `window-gpu` | A window app with the mark (`boink build` and `boink dev` pick it) | In process, on wgpu-native (the design above) | No read-back |
| `headless` | A `--headless` tool | `libboink_gpu` loaded by `dlopen` at the first kind (`$BOINK_GPU_LIB` first, else beside the program), with wgpu-native beside it. `Native.none` surfaces | No window. `screen` copies the storage texture to an offscreen texture, read back for `expect picture` and for tools only |

| Part | As built |
| --- | --- |
| Kinds | 120 to 131 on `window-gpu` and `headless`, as on macOS and Android (one GPU thread, the task as the scope, a wait as 141's). 132 to 135 (render), 136 to 138 (command list and sent list, limits, wait) too. 139 and 143 to 149: status 3, `not on dvui` |
| Element | `<canvas gpu="NAME">` (`Dvui.gpu`, prop `gpu`). The canvas gives the surface its content size in device pixels (128, 129). A surface whose canvas is not in the tree after a walk goes |
| Specs | `spec-dvui-gpu -Dgpu`: the shared GPU specs (`gpu_specs` of scripts/spec-driver.sh) on the DVUI spec host (`libboink_gpu`, SwiftShader), with host mutants. `dvui-gpu-window` and `dvui-gpu-window-mutants -Ddvui -Dgpu`: `window-gpu` on SDL's offscreen driver and on an Xvfb swapchain, goldens of the offscreen target, the frame loop (input lines `window hide`, `show`, `turns`, `click SEL`), the failed starts of 6.13, and the test hooks `BOINK_GPU_TEST_SLOW_PRESENT` and `BOINK_GPU_TEST_THROTTLE` (check runs only). `gpu-present-x11` runs P on an X11 window. The CI job `gpu-x64glibc` runs the three steps on Linux x86_64 |

#### Bundle size

The DVUI bundle `roc-boink-dvui-platform` holds the GPU parts of each of its four targets (`scripts/package-dvui.sh`, `gpu_platform`):

| Part | File names in the bundle | Where it is |
| --- | --- | --- |
| Window platform with the GPU host | `gpu.roc` | the root of the bundle |
| GPU host library | `targets/T/libhost-gpu.a` | each target T |
| wgpu-native library | `gpu/T/libwgpu_native.so` (x64glibc, arm64glibc), `gpu/T/wgpu_native.dll` (x64mingw), `gpu/T/libwgpu_native.dylib` (arm64mac) | `gpu/T/` |
| License list | `gpu/wgpu-native.md` | the root of `gpu/` |

| Item | Size |
| --- | --- |
| DVUI bundle before the GPU parts | 19.7 MB |
| DVUI bundle with the GPU parts | 35.9 MB |
| Increase | about 16 MB |

Decision: the user accepted the increase of about 16 MB on the DVUI host artifact on 2026-12-24. The bundle keeps wgpu-native of each target.

Option for later: `boink build` and `boink dev` download wgpu-native on first use, for the target of the app, from the wgpu-native release. They check its sha256 against a value pinned in boink, and they keep the file in the boink cache. The bundle then keeps only the GPU host libraries (about 21 MB).

| Cost of the option | Effect |
| --- | --- |
| Network fetch | The first GPU build or dev run of an app needs the network |
| Pinned hash | Each target has one pinned sha256 in boink, and each wgpu-native release changes them |
| Offline build | A build without the network needs the file in the boink cache already |

### 6.12 Shader language with DVUI

The structural contract says that a kernel is WGSL text, a layout and bytes, and that one pure package runs unchanged on every platform. Only options (b) and (d) of section 6.11 need another language: SPIR-V for SDL_GPU on Linux (MSL and DXIL elsewhere), or GLSL 4.30 for GL. The three choices:

| Choice | What it needs | Verdict |
| --- | --- | --- |
| (i) the host translates WGSL at run time | naga has no C API (web search 2026-12-22: only third-party Dart bindings and a Go port, `gogpu/naga`); a C ABI shim over the Rust crate brings a Rust toolchain into the DVUI build. Tint is part of Dawn, a C++ build. `SDL_shadercross` takes SPIR-V or HLSL, not WGSL. `wgpu-native` contains naga but returns no translated text | rejected: a large dependency for one platform |
| (ii) the kernel carries several sources | a contract 2 `Kernel` with `sources : List({ language : [Wgsl, SpirV, Glsl430], bytes : List(U8) })`; kind 121 takes the language with the bytes; the translator gets a SPIR-V binary emitter or a GLSL compute emitter. Hosts that do not know contract 2 answer `Unsupported`. `Gpu` and `Render` signatures do not change: they take the `Kernel` and `Render.Shape` records | not needed now; stage 1 already reserves it at no cost |
| (iii) WGSL only | option (c) of section 6.11 | **chosen** |

**Decision: (iii), WGSL only.** The deciding reason: the recommended DVUI renderer runs on `wgpu-native`, which compiles WGSL itself, so no platform needs a second language. Stage 1 does not change: section 4.4 already makes a second language a new `contract` version with a `language` field, so choice (ii) only adds, if a future host ever needs it.

### 6.13 Adapter and backend selection

This applies to every `wgpu-native` host (Android, macOS, DVUI) and, where it uses `wgpu`, to Blitz, whose adapter request is in anyrender.

- Do not force Vulkan. Each host allows the backends of its OS and lets `wgpu` choose: Vulkan, then OpenGL ES on Linux (compute needs GLES 3.1); D3D12 on Windows, with WARP (the software adapter) as the fallback adapter; Metal on macOS. Android uses Vulkan. The host sets the allowed set per OS, because `wgpu` may else take Vulkan on Windows (unverified).
- Where Vulkan is missing on Linux: VMs (VirtualBox, VMware; QEMU has it only with virtio-gpu Venus), remote sessions (X forwarding, some VNC and RDP, WSL2), containers and CI runners with no GPU, minimal installs without the Vulkan loader or the Mesa Vulkan drivers, and old hardware (NVIDIA before Turing on nouveau, AMD before GCN, Intel before Haswell). On a real desktop with drivers from the last decade, Vulkan is almost always present.
- CI: Mesa's lavapipe or the SwiftShader ICD of the Playwright headless shell (software Vulkan) on Linux, under Xvfb, with `BOINK_GPU_FALLBACK=1`: the steps `gpu-present-x11`, `dvui-gpu-window` and `dvui-gpu-window-mutants` (job `gpu-x64glibc`). No Windows run of the DVUI GPU host yet. Unverified: a real GPU on Linux, Windows and macOS (the HW row).
- No adapter, DVUI (`window-gpu`, as built): a clear user-facing error, never a window that just does not open. The GPU host runs these checks in order. The first failure writes one line to stderr and exits with code 1. No window shows before step 4.

| Step | Check | Stderr line (with `[host]`) |
| --- | --- | --- |
| 1 | `wgpu-native` loads (`$BOINK_WGPU_LIB`, else beside the program) | `this app draws with the GPU: wgpu-native is missing (<path>: <why>)` |
| 2 | Adapter, on the backends of the OS (Vulkan on Linux; D3D12 then Vulkan on Windows; Metal on macOS) | `this app draws with the GPU and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS): no adapter (<backends>; <why>)` |
| 2 | Device | `... no device (<adapter>; <why>)` |
| 2 | GPU or present thread started | `this app draws with the GPU: ... did not start` |
| 3 | SDL window (hidden) and its surface | `this app draws with the GPU: no surface on the window (<video driver>: <why>)` |
| 4 | First frame handed to P | The window shows |

- A failed start shows an error dialog (`SDL_ShowSimpleMessageBox`, title "<app> cannot start") after the line. No dialog in a check run (`BOINK_CHECK`, `--input`), with `BOINK_NO_DIALOG=1`, or when SDL has no video driver. Checks and specs never see a dialog.
- Software adapters (lavapipe, SwiftShader, WARP) count as no adapter, unless `BOINK_GPU_FALLBACK=1` (CI and tests only). Linux uses Vulkan only; the GPU host has no OpenGL backend.
- A device lost later: the host exits 1 with `[host] GPU device lost: <why>`, because nothing can draw the UI.
- Plain `window` host (no GPU mark): no start checks and no GPU library. Its GPU kinds answer status 3 (6.11).
- A GLES adapter below 3.1 draws the DVUI UI but has no compute: kind 121 answers 3, `Unsupported`.
- Unverified: that `wgpu-native`'s OpenGL backend can make a surface on an SDL window under both X11 and Wayland (open question 9, spike S3).

## 7. The `Worker` API

### 7.1 Shape

```roc
## In core (sketch, not checked).
Worker :: [].{
	## A job that the app lists in `main`. `run` is pure.
	Entry : { name : Str, run : List(U8) -> Try(List(U8), Str) }

	## A typed job: a name, two codecs and the function.
	Job(i, a) :: { name : Str, input : Codec(i), output : Codec(a), entry : Worker.Entry }
	Pending(a) :: { id : U64, output : Codec(a) }

	Spec : { timeout_ms ?: U64, on_cancel ?: [Stop, Finish] }
	Error : [Unsupported(Str), Timeout, Lost(Str), Refused, Encode(Str), Decode(Str), Canceled]

	job : Str, Codec(i), Codec(a), (i -> a) -> Worker.Job(i, a)
	entry : Worker.Job(i, a) -> Worker.Entry

	## Ask for a job and wait. A cancellation point.
	ask! : Io(s), Worker.Spec, Worker.Job(i, a), i => Try(a, Worker.Error)
	## Ask and go on; wait later.
	submit! : Io(s), Worker.Spec, Worker.Job(i, a), i => Try(Worker.Pending(a), Worker.Error)
	await! : Io(s), Worker.Pending(a) => Try(a, Worker.Error)
}
```

The app lists its entries in a new optional field of `core.App` (`core/App.roc:26`): `jobs ?: List(Worker.Entry)`. Every platform provides one entry to the host, `roc_job : List(U8) -> List(U8)`, that finds the job by name in `main.jobs` and runs it (`Worker.run_message`, GPU3). The message is the name, a 0 byte and the input. The answer is 1 and the output, or 0 and the error text. A name that is not there answers the text `no job NAME`, which the host reports as `Lost`. The first form, `Str, List(U8) -> Try(...)`, was dropped: it cost about 230 B for each app.

Message format: the input and output are bytes from a `core.Codec` (`core/Codec.roc:27`): `Codec.msgpack({})` for records, `Codec.bytes(...)` when the job already packs bytes. The Mandelbrot orbit job returns the std430 bytes of the orbit buffer, so the answer goes to `upload!` with no decode.

Kinds (section 6.5): 140 submit (`text` `NAME\tTIMEOUT_MS\tON_CANCEL`, `body` the input; answer `num` the job id), 141 wait (answer 200 `body` the output; 2 canceled, 7 timeout, 11 lost with `text`, 12 refused), 142 cancel. A host with no pool answers 3, `Unsupported`.

Packages stay pure. The `mandelbrot` package exports `reference_orbit : OrbitIn -> List(U8)`. The app wraps it: `orbit_job = Worker.job("orbit", Codec.msgpack({}), Codec.bytes("application/octet-stream"), Mandelbrot.reference_orbit)`, and lists `Worker.entry(orbit_job)` in `main`.

### 7.2 macOS and Android

`workers.zig` keeps its pool, its fibers, its stop at the next allocation, its timeouts and its containment (`workers.zig:13` to `:37`). Kind 140 makes a job whose body calls `roc_job` with a host-owned copy of the input. The answer is a copied `List(U8)`. This byte-job path is a separate module with no import of the macOS engine root, so DVUI links it too (section 7.5).

The closure-based `pf.Worker` (`macos/Worker.roc`) stays as a platform extension: it avoids the copy and the codec, but it does not port to the web. Portable code uses `core.Worker`. An app that needs both imports `pf.Worker as NativeWorker`.

Note: macOS uses `Io.call!` kind 40 for its Worker wait (`macos/Host.roc:84` to `:85`), and kind 40 is the clipboard read on Blitz (`docs/gpu/DESIGN.md:847`). `core.Worker` uses 140 to 142 on every platform. Kind 40 stays for `pf.Worker` (`macos/engine/tasks.zig`). `core.Worker` waits on kind 141, so the two do not share a kind.

### 7.3 Blitz

1. Make the stack guard per-thread: move `ON_FIBER`, `IN_HOST`, `GUARD_LO`, `GUARD_HI` and `TRAP` (`blitz/sched/src/guard.rs:75` to `:86`) into thread-local storage, or skip the guard when the thread is not the fiber thread (`FIBER_TID`, `guard.rs:81`).
2. A Rust pool that follows `workers.zig`: a job runs on a fiber of its worker thread (`blitz/sched/src/fiber.rs`). `roc_alloc` (`roc.rs:49`) checks a thread-local stop flag and switches back to the thread's context, so `on_cancel: Stop` works as on macOS.
3. Add `roc_job` to the platform's `provides` and run `roc glue` again. This changes the host ABI (section 9).

Built in row GPU8:

| Part | Where |
| --- | --- |
| The guard state (on a fiber, the guard, `in_host`, the trap handler) is thread-local; each thread that runs fibers has its own alternate signal stack | `blitz/sched/src/guard.rs` |
| A fiber on any thread, on a stack the caller keeps | `sched::run_on_stack` (`blitz/sched/src/sched.rs`) |
| The pool, the rules of `hostlib/jobs/jobs.zig` | `blitz/host/src/jobs.rs` |
| Stop: `guard::interrupt` leaves Roc code at once, host code at its end. Linux and macOS: SIGUSR2 to the job thread. Windows x86_64: `SuspendThread`, then `SetThreadContext` to the coroutine's trap frame (as DVUI's `guard.zig`; never `TerminateThread`) | `guard.rs`, `jobs.rs` |
| A job's Roc allocations are not in the host's counters (a stopped job leaks them) | `blitz/host/src/roc.rs` |
| Kinds 140 to 142, deadlines on the scheduler's clock, `await-work` and `worker-pool` in specs | `blitz/host/src/tasks.rs`, `specsteps.rs` |

### 7.4 Web: dedicated workers, not Service Workers

**Service Workers do not suit this.** A Service Worker is a network proxy and cache for an origin. It is event-driven, shared by every tab of its scope, and the browser may stop it whenever it has no event to handle. Chrome stops one after about 30 s idle, and may stop one that runs synchronous code and does not answer a ping within 30 s, or whose event takes more than 5 minutes (Chrome documentation for extension service workers; the page-scope rules are similar but not checked one by one). A long orbit computation is exactly this case, and its global state is lost when it stops. Service Workers are still useful for something else: caching the app wasm for offline start. That is not part of this design.

**Dedicated Web Workers do suit this.** The mechanism:

1. The web keeps no instance between jobs. One wasm instance is made for each job, not one for each worker (GPU3), from the compiled `WebAssembly.Module` (from `runtime.js:322`) in a dedicated worker. The pool size of `navigator.hardwareConcurrency - 1` of the first design is not built.
2. Each worker makes its own instance with stub imports: `js_wait` and `js_io` throw, because a pure job calls neither. It does not call `roc_init`.
3. A job: the main thread posts `{ id, name, input }` with the input's `ArrayBuffer` transferred. The worker copies the input into its instance's memory, calls the exported `roc_job`, copies the answer out and posts it back, transferred.
4. Stop and timeout: `worker.terminate()`, then a new worker. This is cleaner than native Stop: the instance and its memory go with it, and nothing leaks.
5. A trap in the job: the worker answers `Lost` with the message and makes a fresh instance.

No `SharedArrayBuffer`, so no COOP and COEP headers. Messages are copies or transfers of byte buffers.

Unverified: whether a fresh instance can run `roc_job` with no initialization beyond the wasm start function. The web host's allocator state is in `host.zig`. Spike S1 checks this first.

Cost: each worker holds one more instance of the app's wasm and its own memory. Not measured.

### 7.5 DVUI

DVUI can reuse the macOS pool's design and most of its code, because both run on the same scheduler files (section 1.6).

- What carries over: the pool, a job on a fiber of its worker thread (`fiber.zig`, the same file), the stop at the next allocation, timeouts, containment and the counters (`macos/engine/workers.zig:13` to `:37`).
- What blocks a plain reuse: `workers.zig` imports the macOS glue and the macOS engine root (`workers.zig:45` to `:47`), calls Swift's `boink_host_work_wake` (`:70`), and runs boxed closures (`Callable`, `:50`). So the byte-job part (kind 140 calls `roc_job` with a host-owned copy, section 7.2) goes into a module that takes its heap, a wake function and the `roc_job` pointer from its host, beside `gpu.zig` (section 6.8). macOS and Android use it with their wake; the closure pool `pf.Worker` stays in `workers.zig`.
- DVUI's wake: a completion on the completion queue, which calls `dvui.refresh` and wakes the window (`docs/gpu/DESIGN.md:950` onward). Kind 141 waits on it as kind 1 waits for HTTP.
- DVUI host changes (D2): the job hook at the entry of `roc_alloc`, `roc_realloc` and `roc_crashed`, as macOS has it (`macos/engine/root.zig:98`, `:114`, `:138`); atomic `live` and `total` counters (`dvui/host/roc.zig:26` to `:37`); `roc_job` in `provides` and new glue; kinds 140 to 142 in `tasks.zig`.
- Windows: a job thread needs the Windows fibers of DP.
- No stack guard change on Linux and macOS: DVUI's guard state is thread-local (`guard.zig:67`, `:69`), and a worker thread registers its job fiber as macOS does. A job stops at its next allocation, or in a pure loop by a signal to its thread (SIGUSR2 on Linux and macOS, a suspend of the thread on Windows; GPU4, GPU5, GPU8). `SIGALRM` targets the UI thread only (`guard.zig:282`).
- DVUI's `jobs.zig` pool (`dvui/host/jobs.zig:4` to `:7`) runs blocking IO with no fiber and no stop, so Roc jobs do not go there.
- `docs/gpu/DESIGN.md` 6.1 says the UI thread is the only one that touches Roc memory (`:945`). D2 adds a row: a job thread touches only its job's copied input, its own allocations and its answer.
- The message format does not change: bytes in, bytes out, `core.Codec`.

## 8. Packages and the Mandelbrot app

### 8.1 Package split

| Package | Depends on | Exports | Needs reify compiler |
| --- | --- | --- | --- |
| `bigfloat` | builtins | `BigFloat` (sign, `List(U64)` limbs, I64 exponent) and its arithmetic | no |
| `floatexp` | builtins | `FloatExp : { m : F32, e : I32 }` and its arithmetic | no |
| `wgsl` | builtins | `Wgsl.map : Code(f) -> Try(Kernel, Error)`, `Wgsl.Buffer(a)`, `Wgsl.Rgba`, `Wgsl.Id`, the std430 packer, `Interp` | yes (an optional package; no Boink package, host or step needs it) |
| `mandelbrot` | `bigfloat`, `floatexp` | `reference_orbit`, `bla_table` (pure, bytes out), the kernels as `Kernel` values over generated `.wgsl` text, `render!` generic over `g.Compute(p, b, e)`, `View` math | no |
| kernel generator | `mandelbrot`'s kernel functions, `wgsl` | an app that writes each kernel's WGSL text and layout to a `.wgsl` file | yes |
| app | `mandelbrot`, `core`, platform | template, handlers, `jobs`, one call to `render!` | no |

The kernels reach the pinned compiler as text, in two stages (user decision, 2026-12-22). The generator app, built with the reify compiler, translates each kernel and writes `step.wgsl` and the others into the `mandelbrot` package, where they are committed. The package imports the text (`import "step.wgsl" as step_source : Str`) into a `Kernel` record, and the pinned compiler builds it and every app. Only a developer who changes a kernel runs the generator. `zig build wgsl-test` is optional and run by hand with `-Dreify-roc`; it is in no gate.

No package imports a platform, and only `mandelbrot` imports `core` (from 0.0.9, for the command list and the GPU types). The same `mandelbrot` release runs on web, Blitz and Android.

`floatexp` needs no WGSL primitive. It uses `F32.to_bits` and `F32.from_bits`, which the translator maps to `bitcast`.

### 8.2 The WGSL translator

The user guide is [docs/gpu/WGSL.md](../gpu/WGSL.md). This section gives the design that the code follows.

- Input: `Code(f)` where `f : Wgsl.Id, Inputs -> Out`. `compile` and `compile_with` use the `graph` view, so helpers become WGSL functions. A helper that takes a `Wgsl.Buffer` becomes one WGSL function for each set of input buffers it is called with. Recursion is refused.
- `Inputs` is a record. Each field is a `Wgsl.Buffer(T)` and becomes one read-only binding, in field order. `T` is `F32`, `I32`, `U32` or `Bool`, or a record or tuple of them at any depth. A `Bool` is a `u32` in the buffer (1 or 0). Every leaf is 4 bytes, so std430 has no padding.
- `Out` is one output or a record of outputs. One plain item or `Wgsl.Own(T)` is the buffer `result`. A record gives one buffer `out_<name>` for each field, in name order, after the inputs. The kinds are `Own`, `Scatter`, `Append` (a counter binding, then the items) and the bins `Sum`, `SumWrap`, `Min`, `Max` and `Or` of `U32` or `I32`. `Wgsl.Rgba` is the surface (a storage texture).
- Grid form: the `Wgsl.Id` of an invocation is `gid.x + gid.y * (num_workgroups.x * W)`, where `W` is the workgroup size: 64 by default, and 32 to 256 in steps of 32 with `compile_with`. A row of the grid is `x` rounded up to whole workgroups. A kernel runs under `dispatch!` and, for more than 65535 * W items, under `dispatch_grid!` with `x` of 4096 and `y` rows.
- The cut: `Wgsl.Buffer.at` (a read of an input) and `Wgsl.own` (an output, the value itself in WGSL). Builtins arrive as `Prim`s and map by a table (`Builtins.roc`).
- Modules of `packages/wgsl`: `Wgsl.roc` (the API), `Walk.roc` (rows and regions to statements), `Interface.roc` (parameters and result to binding slots), `Layout.roc` (the kernel, the slots and the struct names), `Emit.roc` (the source, the helper functions and the entry), `Output.roc` (the writes of each output kind), `Builtins.roc`, `Ident.roc` (WGSL names), `Ty.roc`, `Refusal.roc` (the error type) and `Interp.roc` (the CPU run of the same description).
- Struct names: the short name of a nominal type; `Module_Name` when two types share a short name; `S_` and a hash of the fields for a record with no nominal, and for a tuple. A struct with a `Bool` has a buffer form `Name_s`, and `Name_load` and `Name_store` convert between the two.
- A refusal names the construct. An error at a node carries the row and the node, so `Wgsl.kernel` reports it at its Roc line.
- The CPU twin is `Interp.run_outputs`. `tests/wgsl` compares each kernel with a direct call, checks its golden WGSL, and validates it with naga. `zig build wgsl-test` runs these with `-Dreify-roc`; no default gate needs the reify compiler.
- `Wgsl.render` (vertex and fragment stages) is not in the package yet. Its sketch is in `gpu-game-design.md`.

### 8.3 The kernel

```roc
Pixel : { dzr : F32, dzi : F32, dze : I32, n : U32, k : U32, done : U32 }

Inputs : {
	orbit : Wgsl.Buffer({ zr : F32, zi : F32, ze : I32 }),
	pixels : Wgsl.Buffer(Pixel),
	dc : Wgsl.Buffer({ cr : F32, ci : F32, ce : I32 }),
	params : Wgsl.Buffer({ chunk : U32, limit : U32, orbit_len : U32 }),
}

## Run at most `chunk` iterations for one pixel, with rebasing.
step : Wgsl.Id, Inputs -> Pixel

# In the generator app (reify compiler): a compile-time constant, written to step.wgsl.
step_kernel : Try(Kernel, Wgsl.Error)
step_kernel = Wgsl.map(step)

# In the mandelbrot package (pinned compiler): the committed text.
import "step.wgsl" as step_source : Str
```

The orbit and the BLA table are buffer parameters, not `Code.Bound` captures. A captured value arrives as `List(Code.Value)`, and an orbit of 1e6 points would become 1e6 boxed records (`roc-reify-proposal.md`, 10.1). `Code.Bound` stays useful for small scalars later.

CPU testing: `step` is an ordinary function. An `expect` calls it on a few pixels and compares with a direct F64 iteration. A second `expect`, in the generator app, runs `Interp` on `Code.graph(step)` and compares with `step`. A third runs `render!` with a CPU fake handle that runs `Interp` (section 5.4), so the whole loop is tested with `roc test` and no GPU.

### 8.4 The render loop

`Mandelbrot.render!(gpu, surface, view, orbit)` is generic over `g.Compute(p, b, e)`:

1. Upload the orbit bytes (from the Worker job) and the per-pixel state, with the owner `Surface(surface)`.
2. Each pass: one dispatch of `step` over all pixels, then `colour` into the surface, then `frame!`. A finished pixel returns its state at once.
3. Active count: a reduction as a sequence of map kernels, then a 4-byte read. No atomics.
4. Progressive refinement: a coarse pass (every fourth pixel), then the full grid. A small pan reuses the orbit and BLA buffers and recomputes the uncovered strip.
5. Compaction (prefix scan and scatter) waits until a measurement shows idle invocations cost more than the scan.

As built (M5, `packages/mandelbrot`):

| Item | Built |
| --- | --- |
| Kernels | `direct` (F32), `shallow` (perturbation with Zhuoran rebasing in F32 alone, no table, for a pixel of `2^-60` and more), `perturb` (the same for every depth: floatexp and the bilinear approximation while `dz` is small, F32 turns while it is `2^-50` or more), `colour`, `reduce` (blocks of 16, chained until the CPU can add the rest, 4096 words), for a kept picture and the levels (8.6) `lay`, `carry_direct` and `carry_perturb`, and for the samples at rest (8.5) `flat`, `gather` and `resolve`. Functions in `Math`, WGSL in `*.wgsl`, records in `Kernels`, CPU twins in `Cpu` |
| Generator | `tests/mandelbrot/gen.roc` and `zig build mandelbrot-kernels`. Each kernel uses `Wgsl.compile` (the graph view); the single call of `Math.perturb` is inlined, so its buffer reads are in `main` |
| Orbit | `Orbit.reference(view)` in `BigFloat`, stored as `floatexp.Complex` (12 bytes: `e`, `im`, `re`) |
| `render!` | `render!(gpu, { surface, width, height }, view, orbit, { chunk, coarse, method, offset, table })`; every dispatch is a grid with rows of 4096 (8.2), so a surface holds up to 4096 * 65535 pixels; `Auto` takes `perturb` below a pixel of `2^-16`; returns the passes and the final state buffer. The coarse grid is the first pixel of each block of the full grid, so its work counts for the full grid |
| Smooth count | a pixel has left the disk when `|z|^2 > 256`. Its word is the smooth count `n + 4 - log2(log2 |z|^2)` in 1/65536 (`Paint`, which has its own `log2`), `0` for nothing yet and `0xFFFF_FFFF` for inside. It does not depend on the limit, so a view has the same colours at two limits |
| Paint | `Paint.screen` of `Paint.light`: a smooth palette in Oklab over a cycle of 64 iterations. The full look also reads the 4 neighbours of a pixel in the layer that gave it: the palette is damped where its bands are narrower than a few pixels, a relief light and a glow come from the gradient of the count, light above 0.75 is bent, and a dither hides the 8-bit steps. The page's **Plain picture** button colours each pixel on its own, with no samples; the pixel specs use it |
| Interior | `direct` and `shallow` end a pixel at once when `c` is well inside the main cardioid or the disk of period 2 (`Math.interior`), and `direct` also when `z` comes back to a value it had in the same dispatch (Brent) |
| Series | for `shallow` alone: `dz_n = a dc + b dc^2 + c dc^3` (`Series`, made by the orbit job, one entry every 32 iterations with the radius for which it holds). A pixel starts at iteration `n` of the longest entry that covers the view |
| Limit at rest | `Rest.deepen!` doubles the limit of a finished picture while a round frees more than 1 pixel in 10000, up to 16 times the limit of the depth and 20000. A round asks for a longer orbit where the one there ends first |
| Buffer limits | the perturbation states of 3840 by 2160 are 199 MB, over the default 128 MiB of a binding, so `gpu.js` and `hostlib/gpu/gpu.zig` ask the device for the adapter's buffer limits |
| BLA | `Bla.table(orbit, dc)` (bytes in, bytes out; `Bla.job` for a `core.Worker` job): level `v` holds the `2^v` iterations from index `1 + j * 2^v`, 32 bytes an entry (`A`, `B` as floatexp complex, `r^2`); a level 0 step has `r = 2^-24 |2 Z|`; a merge has `A = Ay Ax`, `B = Ay Bx + By`, `r = min(rx, (ry - |Bx| dc) / |Ax|)`. `Bla.table` stores the levels of 8 iterations and more (`Bla.stored`). `Math.perturb` takes the longest entry that starts at its orbit index and holds, else one iteration. An empty `table` turns it off |

Tolerances, measured (48 by 32 pixels; a pixel differs when its iteration count or colour differs):

| Comparison | Bound | Measured |
| --- | --- | --- |
| GPU states against the CPU twin (Chromium SwiftShader): direct, perturbation at `4e-3`, floatexp at `1e-50` | 0 words | 0 of 6144 and 9216 words |
| CPU twin against a direct F64 iteration: F32 direct | 8 of 1536 | 4 |
| CPU twin against F64: perturbation, three views | 6, 6 of 1536; 14 of 768 | 3, 2, 9 |
| CPU twin against a BigFloat iteration at `1e-50` | 0 of 48 | 0 |

With a table (CPU twin, 48 by 32 pixels, chunk 5; a pixel differs when its colour differs):

| View | Passes, plain and with the table | Differ from the plain twin | Differ from F64 (plain; table) |
| --- | --- | --- | --- |
| `i`, pixel `1e-50` (8 by 6, against BigFloat) | 29; 7 | 0 | 0; 0 |
| `i`, pixel `1e-12` | 23; 19 | 0 | 0; 0 |
| 3000 iterations, pixel `1e-11` | 122; 91 | 11 | 15; 15 |
| 3000 iterations near a seahorse, pixel `1e-11` | 450; 324 | 89 | 106; 104 |

The differences with the plain twin are pixels at the boundary, and the table adds no difference from F64. In the last view 662 of the 1536 pixels hang on the last bits, so its test counts the steady ones only (as `Check.tally`; at least 870 of them) and allows none to differ: any change of the arithmetic moved the count of all pixels by a few. It refuses orbit points that are `2^-20` too long, and steps that hold `2^12` too long, but not steps that hold `2^4` or `2^8` too long (a bound over all pixels did); the expects of `Bla` hold the `2^-24`. The table saves nothing where `dz` is large against `2^-24 |Z|` (a pixel above about `1e-9`), and an orbit point near 0 ends every entry.

The differences with F64 are pixels at the boundary of the set, where the count is chaotic. A real GPU may contract `a * b + c` to one rounding, so the first row holds for SwiftShader only; measure it on hardware before a bound is used there.

### 8.5 The app

`examples/mandelbrot` (web). The page is `Mandelbrot.boink`, the tasks are `Explorer.roc` (only `core` and `mandelbrot`, so a Blitz app can take them), and the pure view logic is `mandelbrot.Camera`.

| Item | Built |
| --- | --- |
| View | center in `BigFloat`, height of the picture in `floatexp`. Drag pans, the wheel zooms about the pointer (a notch is a factor of `2^0.5`, as a glide of about a tenth of a second; notches add up), buttons zoom, go home, and go to two deep places |
| Render | each new view is `ctx.latest!("render", render!)`: the older render stops at its next wait, its job is canceled and its `Task` buffers are freed. What it has drawn stays (8.6). A resize (`resized!`) draws again |
| Motion | `live!`: every frame shows the view as it is now from the levels and the picture there are; `fill!` draws the levels ahead beside it (8.6). A view with no picture yet (a jump) starts with a coarse level |
| Passes | `Render.refine!`: passes of about 30 ms of GPU time (`Paced`, the time from `Gpu.wait!`; the iterations of a pass are one command list, its count and colours a second one, and two passes are on their way: the first one is 240 million turns over all pixels, 80 million in `perturb`; the next ones follow the time of the last, but do not shrink when a shorter pass took as long as the one before: then the time is the wait for another program on the GPU), a count of the unfinished pixels and a present every 80 ms and at the end. A pass is short because a new gesture waits for the two that were sent, and not shorter because at 3728 by 1512 the states alone take 13 ms to read and write. The status lines give the passes and the time by kind of work (`Render.Times`) |
| Samples | `rest!`, the last part of the render, in the full look only: `Sampler.run!` draws up to 15 more samples of each pixel at Halton (2, 3) places inside it and shows the mean of their linear light after 2, 4, 8 and 16. The surface is cut into up to 4 strips, drawn in the tile buffers. A pixel is flat when its 8 neighbours are within a quarter of an iteration, or all in the set: it takes no turns (`flat`), and its samples are its own count. The sum is 3 times 21 bits in 8 bytes, one buffer a strip and one spare, 10 bytes a pixel of the surface in all. `Samples.wanted` takes fewer samples when the first one is slow. The picture stays as it is, so a cancel loses only the samples |
| Check | `checked!`, after the samples, for a `Perturb` picture that skipped iterations (`Check.skips`: a table, or a start of the series): `Check.run!` solves the rows at a quarter, half and three quarters of the height with nothing skipped, in pieces. Boundary pixels differ between any two right computations (6 to 10 % of a spiral view), so it solves them twice more, moved by about 1/256 of a pixel, and counts only the pixels on which the three agree within 1/16 of an iteration. More than 4 of those off by an iteration or more, and more than 1 in 200, is wrong (`Check.wrong`): then `Model.unsound` holds the center of the orbit, the table and the series are not used with it, the picture and the levels are dropped and the view is drawn anew. Measured by `tests/mandelbrot/check.roc` (CPU twins, 1920 by 1080): sound tables and series have at most 1 of 4893, ones that damage the picture 32 to 660. It takes 50 to 100 ms at 1864 by 756 (the GPU of 8.5's table). After such a failure a sample costs as much as the picture; when the picture took over 3 seconds, or the first strips say that the sample will, there is none (`Samples.hopeless`), and the page says "1 of 1" |
| Rounding | near a cycle the rounding errors of an orbit are the same ones over and over, so they add up with the iterations and do not cancel. At a spiral at `2^-342` (13000 iterations) an orbit of nearest F32 points moved the picture by up to 0.26 pixel at its edge, and a table that rounded each merge to F32 by up to 0.29 more: 46 of 4870 steady pixels differed from the same rows with no table, and 134 of 4785 of those rows from F64 (1904 by 756). So the merges are in F64 (`Bla.Wide`) and only the entries are F32, and `Orbit.points` rounds each point so that it takes back the sum of the errors before it. Then none differ, in both comparisons, with no hi and lo pairs and the same kernels |
| Method | by the size of a pixel: F32 down to `2^-16`, perturbation (`shallow`) down to `2^-58` (`Camera.plain_to`), then `perturb` with the table. Until 2026-12-26 that was `2^-52`. Between the two `shallow` takes 8 ns a pixel for 28 (zoom in at 3728 by 1512). 7 to 26% of the pixels have another count there, and against orbits of 160 bits both kernels are wrong about equally often: 73 to 434 of 1500 random pixels for `shallow` in four views down to `2^-57.98`, 86 to 428 for `perturb`. The check finds none of 4727 steady pixels wrong at `2^-58`. Iterations: `300 + 50 * (-e - 8)`, at most 20000 |
| Job | `Camera.orbit_job` on `core.Worker`: the orbit, the same in F32, and the table when the method takes it. The answer is raw bytes (`Camera.pack`): the MessagePack codec read them one by one, 30 to 47 ms on the main thread in a `boink dev` build |
| Orbit reuse | `Camera.fits`: the orbit has the precision and the length of the view (or it left the disk), its center is at most 16384 pixels away, and the radius of the table covers the view and is at most `2^22` times too wide. A new table is `2^widening` times as wide as the view, `widening = clamp(-58 - pixel.e, 2, 20)` (`Camera.widening`): room for 20 octaves of zoom out, never wider than the view at a pixel of `2^-58`. The kernel takes the place of the view as `off_x`, `off_y` in pixels. A moving view asks for a new table when 2 octaves of zoom out are left (`Camera.wants`). When only the table fails, the table job builds another from the same orbit (`Camera.retable`); when the length or the precision fails, the orbit job runs again at the same center. Both keep the states good ("orbit extended") |
| No GPU | `NoGpu` and `Unsupported` become a line of text |

The glow of the samples takes the distance to the set from the gradient of the smooth count. The true derivative (`D' = 2 z D + 1`, `D' = A D + B` through a table entry) was built for the sample tiles and not taken (2026-12-25, branch `009-mp-w8-derivative`). Where the gradient is reliable the two distances agree. Thin filaments looked the same as with the gradient and 16 samples. In dense parts almost every pixel is within a part of a pixel of the set, so a glow from the true distance, which nothing damps there, painted them a flat light grey (also with a radius of 0.2 pixel). On an AMD RDNA 3 iGPU at 1824 by 1080, the step dispatches of the 16 samples took 3 to 25% longer and the tile buffers took 12 MB more.

Bloom (a quarter and an eighth of the size, after the colours) and contrast-adaptive sharpening of moving frames are not taken (2026-12-25). They were tried offline on screenshots of five views from an AMD RDNA 3 iGPU at 1224 by 560, not built as kernels. A soft bloom greyed the black inside of the set and hardly changed the busy views, a strong one burnt the highlights to white and washed out the pale deep view, and one of only the brightest light changed three views by less than half an 8-bit step on average. Sharpening turned the dense parts into speckle; a mild one was hardly visible. The cost, as hand-written WGSL on the same GPU with one submit and wait a dispatch as `gpu.js` does, was 15 ms a present at 1920 by 1080 and 25 to 27 ms at 3728 by 1512 and 4K for the seven dispatches (2 to 4.5 ms in one submit, which core has not), and 14, 37 and 54 MB of buffers.

The reuse of whole rows and columns (the idea of XaoS) was built as a working prototype, `Lines`, and not taken (2026-12-25, commit `92007167` on the branch `009-mp-w11`). One grid has columns and rows at places of their own. The CPU keeps the old lines for the next view and adds new ones, the widest gaps first; the GPU solves the pixels on new lines, weaves them into the next grid, and a frame reads it through a table of places. The ring that a zoom out uncovers must then be solved at the scale of each frame, about `2 ln 2 = 1.39` surfaces an octave, where the ring of a level takes 0.75. Measured on an AMD RDNA 3 iGPU at 1824 by 1080, 4 octaves out in 0.7 s, as the 8 by 8 blocks of moving frames that are more than 10% off the finished picture, at the sea horses, `2^-46` and `2^-142`: with the pixels of the levels of that day (7.1 to 7.5 million) 8.8, 3.1 and 14.2%, against 7.9, 3.3 and 5.4% with the levels. With all the pixels it asks for (8.8 to 11.1 million) 7.1, 1.8 and 8.4%. On the way in and on the way back it was no sharper either. Only a drag was cheaper: 36% less GPU time than with the levels, mostly because its strips need no `lay` of the whole surface.

Until 2026-12-26 a fast zoom out (3 octaves a second) drew its new parts one octave coarser when the GPU has not the time for all of their pixels, and any zoom out only drew what the view came to soon; `Levels.outward` (8.6) has taken the place of both. In the same gesture that was 2.9 to 3.1 million pixels for 7.4, half the time of the step kernel, and 5 to 16% less GPU time with the finished picture included, as the colours of the frames (about 90 ms) and the finished picture cost the same. The price is a coarser edge: 16.9, 13.1 and 14.4% of the blocks are off, for 7.9, 3.3 and 5.4%. With the fine grain kept, drawing only what comes soon took more GPU time than whole rings: each of its many small tiles needed a `lay` of the whole surface.

On Android the template uses the Android vocabulary element in place of `<canvas>`. The Roc code is the same.

Time of a jump to a view, from the click to "done", at the change to the F32 kernels (2026-12-24, before the smooth count, the levels and the samples; the numbers of the app as it is are at the end of 8.6) (headless Chromium, median of 5, AMD Radeon RADV GFX1150, an integrated GPU, on a machine with other work, so single values move by tens of ms). Before: floatexp in every perturbation turn, 200 turns a pass, a count and a present after each pass. The pixel sizes are those of the small canvas; the large one has smaller pixels.

| View, pixel size | 1544 by 630, before | after | 3784 by 2100, before | after |
| --- | --- | --- | --- | --- |
| Sea horses, `2^-20` | 245 ms | 75 ms | 518 ms | 199 ms |
| Sea horses, `2^-30` | 517 ms | 88 ms | 1821 ms | 263 ms |
| Sea horses, `2^-46` | 622 ms | 123 ms | 2100 ms | 422 ms |
| Sea horses, `2^-63` | 90 ms | 84 ms | 172 ms | 154 ms |
| Spiral, `2^-49` | 466 ms | 91 ms | 1344 ms | 274 ms |
| Spiral, `2^-142` | 490 ms | 124 ms | 1370 ms | 308 ms |
| Spiral, `2^-341` | 513 ms | 138 ms | 1416 ms | 304 ms |

On that GPU 1 to 4 % of the pixels near the boundary differ from the CPU twin, with the old kernels and the new ones alike; on SwiftShader none do. With the higher limit at rest it is up to 17 % in a sea horse view, where a pixel spans over 1000 counts. That is rounding, not an error: against an iteration in quad precision the GPU has 83.7 % of those pixels right and the twin 83.1 %, both place half of the pixels within `2^-14` of a pixel, and the picture that the app put together from kept pixels equals one drawn from nothing on the same GPU. So the browser spec compares with that one (`tests/e2e/mandelbrot_fresh.mjs`, every pixel), and with the twin where a move by 1/256 of a pixel does not change the colour (at least 99.95 % on any GPU). A dispatch waits for the GPU by itself, so a pass costs about 5 ms of waits besides its work (`reduce` and the read), and a present waits for the next animation frame.

### 8.6 The kept picture and the octave levels

The end of a pan or a zoom does not draw the picture again, and a frame of a gesture does not wait for any iteration.

**The picture.** `Model.picture` (`Render.Picture`) keeps the state of every pixel (24 bytes: `dz`, the orbit index, the count), twice because a dispatch writes the other one, and the layer under them (4 bytes: what a pixel shows while it has no outcome): 52 bytes a pixel, owned by the surface.

**The levels.** A level `j` (`mandelbrot.Levels`, pure, so `roc test` covers it) is a grid of the size of the surface with pixel step `s0 * 2^j`, and holds only the field word of each pixel, 4 bytes. All levels lie on one lattice, so every point of level `j + 1` is a point of level `j`, whatever the pans between. `Render.slot_count` holds 4 to 6 levels and one spare buffer. When a slot is needed, the level farthest from the step of the view goes. A tile is solved in bands of rows (`Render.band_list`): each pixel runs from its first iteration to its last in one dispatch (`whole_direct`, `whole_shallow`, `whole_perturb`), and only its word is written, into a buffer of its own (`Slots.tile`). One `lay` into the spare buffer, which swaps with the old one, then puts the tile into its level. Where the level has the same grid as before, only the rows that are new are laid, and copied from the spare buffer into that of the level (`Render.lay_rows!`). A zoom in without the table takes a level as one tile, else a tile is at most a quarter of it (`Explorer.tiles_of`). The states are what made a tile slow before: at 1864 by 1078 a view at `2^-30` takes 22 ms of the GPU of 8.5 with words alone, 40 with one dispatch that also writes states and 105 when it is cut into dispatches of 32 turns.

| Time | What runs |
| --- | --- |
| A drag or a wheel turn | `live!`, each frame: a step of the glide and of the inertia, one `colour` dispatch over the levels and the picture there are, and a present. `fill!`, beside it: tiles of the levels. The running render is canceled, for a drag when the button goes down |
| 100 ms after a glide or the inertia | nothing, so that the next notch finds the GPU free; then `render!` (`settle!`). There is no such wait when no level of a grain of 2 or less covers the view |
| Its end (the button goes up; the view rests) | `render!`: a coarse level first when a part of the view has nothing; in F32 the level with the pixels of the view (`Levels.exact_work`), in bands that are shown as they come, up to the highest limit that `Rest` may reach (with an orbit the passes draw them, up to that limit too); `move!` (`lay`, `carry_*`), then `refine!` from the pixels that are kept; `Rest`; the next level out; the samples and the check (8.5) |

A glide ends on the pixels of a level where one has its step (two notches, a factor of 2), so the picture at rest keeps them.

**What a frame shows.** `Levels.order` gives at most 5 layers; at each pixel the first with an outcome wins: the finer ones first, the nearest to the view first, then the coarser ones. When there are more, those go that lie behind others, then the one without which the least of the view is bare (`Levels.order_in`): the plan counts all levels, so a hole that comes from this choice would stay, also in the render that begins with it. So a part that is not drawn yet is coarse, or black on new ground for some frames. The tile that is being drawn (`Model.partial`) comes before the layers, so its finished pixels show after each band; a pixel of it with no outcome shows the layers, so there is no hole. It is left out where a finer level is there (`Levels.finest_there`), as it would hide that.

**What `fill!` draws** (`Levels.next`), in this order:

- **At rest and in a drag:** a coarse cover of the view when a part has nothing at all, then the level with a grain of 1 to 2 where the view sees it, then all of the next level out.
- **In a zoom in** (`Levels.inward`): The rest of the glide says where the view ends (`Levels.bound`), and that view is drawn, the tile nearest the pointer first: with pixels of 4 to 8 of its own (a sixteenth of a surface), then twice as fine, then with its own, then all of the level after it for the next notch. What the GPU has not the time for at this speed is left out (`Levels.finest`). A coarser step takes the slot of a finer one, never the other way round.
- **In a zoom out** (`Levels.outward`): all of it is for the view as it will be when the work is done (`Levels.lead`: 0.1 octaves, and the motion of 0.1 seconds and of the time that the last tiles took from their choice until they showed, `Model.wait`; at most 2.5 octaves), never for that of now. First a coarse cover of that view (a grain of 8 to 16), then what comes into it, as fine as the GPU has the time for (`Levels.dulled`: 0 to 3 octaves coarser than the view, each a quarter of the pixels), the views on the way there, at the end of the glide the level that it rests on, and in the time that is left the view of the end of the glide with finer pixels, step by step. The time is that of the clock (`Explorer.flowed`), not of the GPU, so it has the colours, the layers and the waits in it; a tile is cut to about 100 ms of it, but not for the waits of a busy machine, which a smaller tile does not make shorter. A sliver under 1/64 of the surface waits until it is larger or the view is half the way to it. The new parts of a coarse level are one tile up to a 24th of the surface: strips of some pixels waited as long each as a large tile. No piece takes the buffer of a level that alone has a part of the view as it is when the piece shows; only the cover may, as it has all of that view.

Before 2026-12-26 a zoom out could not get out of its first step. A part with no level at all came first, was drawn for the view of now, and in the 20 to 200 ms that it took the view had a bare edge again: the levels ahead were never drawn, 40 to 99 % of the view had no pixel at the deep views, and more GPU time for the levels did not help. Until 2026-12-27 a view that was covered could get black again for some frames on a busy machine: the first strip of a finer level, or of the next cover, took the buffer of the cover that was there.

No frame waits for a level:

| Rule | How |
| --- | --- |
| The GPU always has the next band | `fill!` sends a band with `Gpu.send!` and waits (`Gpu.wait!`) only while more than one full band is on its way, or three short ones (`Explorer.enough`): the answer of a short list comes late on a busy machine, and with one list at a time the GPU does nothing until then. The rows go from that of the pointer outward |
| The colours of a frame are not waited for | `live!` sends them and waits for those of the frame before. They run behind the bands that were sent, so a band has at most what a frame leaves for two (`Explorer.band_ms`, 2 to 5 ms) |
| The size of a band follows the GPU | the turns of the band before by the GPU time of its list (`Explorer.next_band`): at most 4 times as many, at least half. With the table a pixel counts as a sixteenth of its limit. At most 8 billion turns; with one billion, counted without that sixteenth, a view at `2^-140` comes to about 180 bands, and it was slower than the passes |
| Another kernel starts with a small band | a turn of the table kernel takes up to 20 times as long as one of the F32 orbit, so the size of the last bands holds for their kernel only (`Model.solver`). The first band of another one has 25 million turns at most (`Explorer.paced`), and a band of the old one that ends later does not count (`Explorer.timed`). The time of an octave, by which a zoom out takes its coarseness, is that of the first band of the new kernel alone, and the time by the clock is as many times as long as before (`Model.rated`). Before, the first bands past the change took 36 to 102 ms in a zoom in, and the colours of a frame waited behind them |
| A frame never reads what is being written | a layer is written into the spare buffer, and gets into the model when it is whole. Lists run in the order in which they are sent, so a frame that is sent after a band shows it. The first band of a tile clears its buffer, and is not sent while a frame that has read the model is not (`Model.drawing`); neither is a `lay` |
| One task draws levels at a time | all tiles go through one buffer (`Slots.tile`) and one spare. `render!` cancels `fill!`, but `first!` takes its key only when its task begins, so after a short gesture that may be later: `render!` first takes the last ticket, so that `fill!` waits for the next gesture, and a `live!` that begins late cancels the render. Two at once put a tile of one width into a level as one of another: a pan of a small surface had 5 to 14 % wrong pixels at rest |

A new orbit or table is asked for while the levels go on with the old one (`extend!`), in a zoom in for the view at its end. An orbit has digits for 24 octaves more than its view, and serves a tile of any height in it: a low strip has a small span, and once asked for more digits than the orbit had, which stopped the levels until the view rested.

What `move!` keeps of a pixel of the new view:

| The pixel | Its state | It shows at first |
| --- | --- | --- |
| lies exactly on a pixel of the old picture, same reference center | all of it: a finished pixel is final, another goes on at its iteration, one that reached a lower limit goes on too | the same |
| lies exactly on one, another reference center | the outcome of a finished pixel; an unfinished one starts again (`dz` means nothing without its orbit) | the same |
| lies exactly on a pixel of a level | its outcome, when it has one | the same |
| else | starts | what the last frame showed there, until it has an outcome |

The pixels of two views meet because the explorer moves by whole device pixels, its buttons zoom by 2 about a whole device pixel, a glide ends on the lattice, and pixel `(width // 2, height // 2)` is the view center itself (`Camera.grid_offset`). `Render.locate` checks it in `F64`. The F32 kernel counts from a kept point too, so a pan gives the same `c` to the last bit.

Without a table or a series, a picture that went on is equal to the same view drawn from nothing with the same reference, byte for byte (tests/mandelbrot/app.roc). With them it is right within their error, because they are taken at other iterations.

Not kept: a step from the F32 kernel to perturbation or back starts every state (the old picture is the preview), the levels after a jump to a view that shares nothing with them (a new lattice) or after a resize, and the orbit's own `BigFloat` state (an extended orbit is computed from its start).

**One limit a level.** A pixel that is inside up to a lower limit says nothing of a higher one. A level that takes pixels from another has the lowest limit of the two (`Levels.work`), so a render starts again those that are inside.

**The look is written out.** `Math.look`, which `colour` and `lay` both run, finds the grid of the pixel, then reads its four corners and its four neighbours one after the other through `Math.cell`. Until 2026-12-26 one loop went over all of these, with tests of which one it was at. The same dispatches with both kernels in turn, on the AMD iGPU of 8.5 (medians of 15, load 27 to 35, 1808 by 1078 and 3728 by 1512 pixels, zoom in and out from three depths): `colour` 1.9 to 3.5 ms -> 1.1 to 1.7 and 4.2 to 7.5 -> 2.3 to 4.2; `lay` 0.7 to 2.1 -> 0.6 and 1.8 to 6.4 -> 1.8 to 1.9. All bytes and words are the same. Two limits of the reify compiler (2026-12-17) give the source its form: it cannot follow a buffer read three calls below the kernel, nor one in a function that also reads two fields of a record. So `cell` takes the numbers of the grid one by one, and the kernels in `tests/mandelbrot/gen.roc` call `Math.look` themselves.

**Not built.** Zoom-in points are not taken from the coarser level: a quarter of the pixels, but the others of a workgroup run on, so it saves nothing without a list of what is left. Levels up to the limit of the rest while the view moves slowly were tried and not taken (2026-12-26): no more of the screen was sharp, and frames came later. Motion TAA was not tried: it is only worth it if a slow zoom shimmers, which is not judged yet. The samples at rest do not go into the levels, so the first frame of a gesture has one sample.

**A potential improvement, not built: workgroups of 8 by 8 pixels for `whole_*`.** They are 64 by 1 now (`Wgsl.workgroup_size`). A square has pixels with more alike counts, so fewer of them wait for the longest one. Measured with hand-edited kernels on the AMD iGPU (2026-12-26), with the same output: `whole_perturb` about 20% faster in a view of 1e-11, mostly 0 to 30% elsewhere, and one run 13% slower. It needs a change of the generator. Not for `colour` and `lay`, which were 3 to 12% slower with it.

**Numbers.** Before is `b898d79a`, after is the app as it is (2026-12-25, `--opt=speed`, headless Chromium, the AMD RDNA 3 iGPU of
8.5, 3728 by 1512 pixels, other work on the machine, load 12 to 30). Each cell is before -> after. Jumps, medians of 3; "First complete
picture" is the picture at the normal limit of the depth, and "All samples" exists only after:

| View | First picture ms | First complete picture ms | Done ms | All samples ms | GPU ms | GPU memory MB |
| --- | --- | --- | --- | --- | --- | --- |
| seahorse | 44 -> 81 | 422 -> 653 | 422 -> 3651 | 6407 | 296 -> 4983 | 470 -> 613 |
| b3 | 32 -> 70 | 576 -> 578 | 576 -> 1427 | 3609 | 466 -> 2631 | 470 -> 613 |
| b7 | 58 -> 139 | 360 -> 678 | 360 -> 678 | 5540 | 253 -> 3158 | 471 -> 602 |
| b8 | 44 -> 135 | 407 -> 574 | 407 -> 574 | 3504 (rejected, see below) | 304 -> 19380 | 471 -> 606 |

Gestures, medians over those four views, 3 repetitions:

| Gesture | Frame ms p50 / p95 | Frames over 25 ms | Step invocations, M | Step GPU ms | All GPU ms while moving | End of gesture to done ms |
| --- | --- | --- | --- | --- | --- | --- |
| in | 17 / 21 -> 17 / 20 | 2 % -> 1 % | 3.5 -> 48.0 | 16 -> 167 | 126 -> 416 | 892 -> 2122 |
| out | 17 / 27 -> 17 / 23 | 6 % -> 3 % | 8.2 -> 5.5 | 33 -> 27 | 187 -> 571 | 562 -> 1896 |
| back | 17 / 19 -> 17 / 23 | 0 % -> 4 % | 4.0 -> 1.6 | 24 -> 5 | 124 -> 211 | 617 -> 1030 |
| drag | 17 / 31 -> 17 / 21 | 10 % -> 3 % | 5.7 -> 4.2 | 21 -> 46 | 480 -> 424 | 380 -> 1532 |

So a frame still takes one refresh, and the way out of a zoom solves almost nothing again. The price is GPU time (the levels, the
colours from several layers, the rising limit and the samples), a later "done" and 25 to 35 % more GPU memory. The longest frame of
the way back at the two deep views (`2^-133` and `2^-332`) stayed at 29 ms or less in the last run at 3728 by 1512 and 3840 by 2160
(one earlier run had frames of 37 to 41 ms).

**Open.** At the `2^-332` view the check of 8.5 finds the table wrong (64 of 4780 steady pixels at 1920 by 1080, 183 of 9510 at 3728
by 1512), and the view is drawn again with nothing skipped: it rests after about 26 to 30 s where it took under 1 s. Whether the table
is wrong there or the check is, is not known.

### 8.7 Proposals for core 0.0.9

Three changes to `core.Gpu` and its hosts that the Mandelbrot work did without (2026-12-25). None is designed in detail or built. The numbers are from that work, on one AMD RDNA 3 iGPU in Chromium. `gpu.js` today: each dispatch has its own encoder and submit, two error scopes and a wait for `onSubmittedWorkDone`; a read and a present are their own submits.

**1. Several dispatches in one submit, with one wait.** For example `Gpu.batch!`, a list of dispatches that run in one command encoder in order, with one pair of error scopes, one submit and one wait, and optionally a read of one buffer at its end. A new request kind, or kind 125 with a list; `gpu.js`, `hostlib/gpu` and the specs change.

| Where | Measured without it |
| --- | --- |
| Seven dispatches of a bloom and sharpening (hand-written WGSL, W9) | 15 ms a present at 1920 by 1080 and 25 to 27 ms at 3728 by 1512 and 3840 by 2160, against 2 to 4.5 ms in one submit |
| A pass of `refine!` (step, `reduce`, read) | about 5 ms of waits besides its work |
| The counts of a jump to a view (a chain of `reduce` dispatches) | 15 of about 180 ms |
| `lay` or `carry_*` over 1920 by 1080 | 1 to 3 ms each with its wait; a tile of a level ends with one `lay` of the whole surface |

A cancel then waits for the whole batch, so the caller keeps a batch as short as it keeps a pass now.

**2. GPU timestamps.** Both adapters here have `timestamp-query`. A dispatch (or a batch) would answer with the GPU time of its pass, and `Unsupported` where the feature is missing. The app cuts its passes and the samples by the time of `Gpu.wait!` (`Render.next_chunk`), and the bands of the levels too (`Explorer.next_band`). An earlier version of the pacing cut its passes to 16 turns when another program used the GPU. No gain from timestamps was measured, as core has none to try.

**3. A Display P3 canvas.** A surface option, for example `device.surface!` with a colour space, which `gpu.js` passes to `ctx.configure({ colorSpace: "display-p3" })`; the surface stays `rgba8unorm`. The package would then convert its Oklab palette to P3 primaries, and needs to know what it got, so that an sRGB host is not sent P3 numbers. Blitz and the native hosts would answer sRGB until their surfaces can do more. Nothing was measured: a package cannot try it, as the canvas is configured inside `gpu.js`. The gain is stronger colours on wide-gamut screens only.

## 9. Compiler compatibility

| Fact | Source |
| --- | --- |
| Boink pins `nightly-2026-12-16-0107675` | `roc-boink-skip/.roc-version`, `blitz/main.roc:22`, `web/main.roc:16` |
| The reify branch contains that commit | `git merge-base --is-ancestor 0107675 HEAD` was true in the first pass |
| The latest reify nightly is `nightly-reify-2026-12-17-5d267c7` | project memory; HEAD is `5d267c7d20` |
| A pin on another channel is not a mismatch | `src/base/roc_version.zig:27` and `:157` |
| About 30 upstream PRs between the pin and reify HEAD, some in builtins, glue and boxed values | `git log 0107675..HEAD`, for example #13982, #13984, #13991, #14001 |
| The prebuilt hosts are coupled to compiled Roc through glue | `blitz/host/src/roc_platform_abi.rs`, `web/host/roc_platform_abi.zig`, `macos/engine/roc_platform_abi.zig` are generated by `roc glue` |

What this means:

- A reify compiler can read every platform's Roc sources. The pin gives no warning.
- Whether a reify-compiled app runs against a **prebuilt** host is not verified on any platform. Treat it as a risk.
- The GPU kinds change no hosted function and no `provides` entry. The web GPU spike needs only `runtime.js`, so its glue is untouched.
- The Worker adds the `roc_job` entry, which changes the glue on every platform. Build those hosts from source and diff the regenerated glue: an empty diff for the old entries plus a passing test run is the evidence. Stage 2 adds `roc_frame` the same way.
- On DVUI, `roc_job` changes `dvui/host/roc_platform_abi.zig` (D2). The new Windows and macOS targets (DP) need their own host builds from source.
- Under option C no platform needs the reify compiler. Only apps and packages that import `wgsl` do.

### 9.1 Shared test list

One spec per kind group, run on each platform (GPU part: `tests/spec/specs/gpu_kinds.scm`, `gpu_owners.scm`, `gpu_surface.scm`, `gpu_commands.scm`, `gpu_atomics.scm`, `gpu_send*.scm` on `tests/spec/gpu.roc`, `gpu_readback.scm` on `tests/spec/gpu_frame.roc`; on the web `zig build spec-web-gpu`; a host adds its name to their `hosts`): open, pipeline with a bad source (expect `Invalid`), upload and read round trip, dispatch of a doubling kernel, a stride mismatch, a stale handle (expect `Invalid`), a `Task`-owned buffer freed after a cancel, cancel during a dispatch, surface resize, a second mode for one surface name (expect `Invalid`), every kind of 120 to 149 that the host does not implement (expect status 3, `Unsupported`; for example 132 and 133 in stage 1, and the stage 2 kinds 134 to 136 and 143 to 149; the web answers 136 to 138, so the shared list leaves them out), a `Depth32` texture with the usages `Target` and `Sampled` together (expect success), a job that runs, a job that times out, a canceled job, an unknown job name. On DVUI after D0 and before D1: every kind from 120 to 149 answers `Unsupported`. After DP, the list runs on Linux, Windows and macOS. With no adapter, kind 120 answers `NoGpu` (on the DVUI testing backend). Headless Blitz screenshots use `vello_cpu`, which paints a GPU canvas blank. A headless Blitz run makes a wgpu device of its own (GPU7, `blitz/host/src/gpu_compute.rs`), so the GPU specs read back bytes on Blitz, not pixels from a screenshot.

## 10. Spikes and milestones

### 10.1 Spike S0: web GPU

Why the web first: it proves the most for the least work.

- It needs no host build: GPU kinds 120 to 131 and the job kinds 140 to 142 wait in the wasm host, except 127, 140 and 142 (`NO_WAIT`, `host.zig`), and the change is a new branch in `runtime.js` plus add-on files (GPU1, GPU3). No Rust or Zig compile and no glue change, so the compiler-compatibility risk does not block it.
- WGSL is native in the browser, and browser tools show validation errors. A hand-written kernel in a `Str` runs at once.
- It tests the `core.GpuDevice` and `core.Gpu` Roc modules and the kind table that every other platform will implement.

Steps:

1. `core/GpuDevice.roc` and `core/Gpu.roc` with kinds 120 to 131 (a local `core` path in the spike app).
2. `www/gpu.js`: the device, the handle table with owners, pipelines cached by source, entry, workgroup and bindings, buffers, textures, dispatch with `onSubmittedWorkDone`, read through `mapAsync`, canvas surfaces with a `ResizeObserver` on `devicePixelContentBoxSize`.
3. An example app: `<canvas data-gpu="demo">` above a button. A task dispatches a gradient kernel with the frame number and calls `frame!` in a loop.

Headless presentation (GPUS0, GPU1): chrome-headless-shell gets a WebGPU adapter on SwiftShader (`--enable-unsafe-webgpu`), and compute, storage textures and `mapAsync` work, but the first present of a WebGPU canvas loses the device ("Could not find SharedImageBackingFactory"). So `tests/e2e/gpu_web.mjs` puts a stand-in `webgpu` context on canvases and reads back the texture that `frame!` copied into; `GPU_PRESENT=real` reads a screenshot of the canvas instead, for a browser that can present (a CI job, not here).

Pass criteria: the gradient shows; a resize does not stop it; a click that restarts the task under `latest!` cancels the old loop and frees its `Task` buffers; a browser without WebGPU answers `Unsupported` or `NoGpu`, and the app shows a message.

### 10.2 Spike S1: web Worker

1. Add `roc_job` to `web/main.roc`'s `provides`, and `jobs` to `core.App`. Build the web host from source.
2. `www/jobs.js`: the dedicated worker pool of section 7.4.
3. Check first that a fresh instance runs `roc_job` without `roc_init`.
4. A job that sums a large list, a job that loops for 10 s with a 1 s timeout (expect `Timeout`, and a working pool after), and a canceled job.

### 10.3 Spike S2: Blitz display

The first pass's spike: turn on `custom-widget`, add `GpuSurfaceWidget` with the texture usages of section 6.6, attach it to `data-gpu`, draw a gradient. Pass: HTML above and below paints; resize works; `BOINK_SHARED_GPU=0` and the default both work; two windows work. Record the frame time with and without the canvas (a host measurement, not a Roc compiler measurement).

### 10.4 Spike S3: DVUI surfaces

The first step of D1. Make a `wgpu-native` surface on an SDL window and clear it: Vulkan and OpenGL ES, each under X11 and Wayland. Then D3D12 (and WARP) on Windows, and `SDL_Metal_CreateView` on macOS. Pass: each surface shows the clear colour, or the host shows the error of section 6.13. A GL surface that fails on Wayland or X11 is a finding for the adapter rule.

### 10.5 Milestones

| # | Milestone | Proves |
| --- | --- | --- |
| S0 | web GPU spike | `core.GpuDevice`, `core.Gpu`, the kind table, canvas surfaces |
| S1 | web Worker spike | named jobs in a second instance |
| S2 | Blitz display spike | custom widget, texture registration |
| M1 | Blitz GPU kinds 120 to 131 | waits on fibers, `call_on_main`, Vello's device |
| M2 | Blitz Worker: per-thread guard, Rust pool, `roc_job` | Roc off the main thread on Blitz |
| M3 | `wgsl` package: map kernels, `Interp` with loops, differential tests | the translator, with `roc test` and no platform |
| M4 | `floatexp` and `bigfloat` with tests against F64 and known digits | the numerics |
| M5 | `mandelbrot`: F32 only, then perturbation with an F64 orbit, then floatexp and rebasing, then BLA; `render!` tested on a CPU fake; the two-package `where` fixture | the algorithm |
| M6 | the app on web and Blitz: pan, zoom, progressive passes, orbit reuse; DVUI D0, the status 3 answer | round 1 done |
| M7 | Android: `gpu.zig` over `wgpu-native` on its GPU thread, the surface composable, kinds 140 to 142 over the shared job module | round 2, Vulkan |
| M8 | macOS: the same `gpu.zig`, a `CAMetalLayer` view | round 2, Metal |
| M9 | DVUI D1: spike S3, then the `wgpu-native` render module and the `sdl.zig` routing (the existing window suite passes on it, child windows and screenshots included), then the same `gpu.zig` and the `gpu` canvas on Linux; record frame times against the SDL renderer with a ReleaseFast host | round 2 |
| M10 | DVUI DP and D2: the Windows and macOS ports, the shared job module, kinds 140 to 142; the window suite and the shared test list on all three OSes | round 2; stage 1 done |

## 11. Open questions

1. **Packer mechanism.** A derived `encoder_for` format is the most general way to pack std430 records. With 4-byte fields only, a translator-emitted field list is enough. Which fits Roc's encoder API without lookahead for alignment?
2. **Element marker.** `data-gpu` on a `<canvas>` is a host convention on web and Blitz. Should `html` get a typed `Html.gpu_surface(name)`, and the Android and macOS vocabularies their own, so templates share one call?
3. **Fresh wasm instance.** Does `roc_job` run in an instance that never ran `roc_init`? Is there static state in `host.zig` that a job reaches?
4. **One device per app.** Blitz shares Vello's device. Is a second device on Android and macOS (beside Compose's or AppKit's renderer) a problem on low-end phones?
5. **WGSL loop form.** Confirm that described loops map to WGSL `loop { }` with `var`s and no extra copies. Unverified.
6. **Integer overflow.** Settled (user, 2026-12-22): the translator translates Roc's checked integer `+`, `-` and `*` as WGSL's wrapping operators, so `floatexp` works in a kernel as it is. The CPU crashes on an overflow where the GPU wraps; they agree wherever no checked operation overflows. `plus_wrap` and the other `*_wrap` operations say that wrapping is the intent.
7. **F32 semantics.** WGSL allows fused multiply-add and flushed subnormals. Set test tolerances from measurement.
8. **BLA on the GPU.** Built as designed (M5): the table is made on the CPU (`Bla.job`, a Worker job) and read by the kernel. A GPU build can come later.
9. **GL surfaces.** Can `wgpu-native`'s OpenGL backend make a surface on an SDL window under both X11 and Wayland (section 6.13, spike S3)? If not, a Linux machine with no Vulkan driver gets only the error.
10. **Vulkan handles from `wgpu-native`.** Would the gfx-rs project take a `wgpu-native` call that exports or wraps Vulkan handles, as it has for Metal? That would open option (e2) of section 6.11: DVUI's upstream `vulkan_external` renderer on wgpu's device, with no Boink render module.
11. **Upstream the DVUI render module.** Would the DVUI project take a `render/wgpu.zig` and render-module support in `sdl.zig`? Then Boink keeps its upstream DVUI pin and drops its `.custom` copy (section 6.11).

Resolved in this pass: handle lifetime (owners, section 6.3) and the kind registry (section 6.5).

## 12. Risks

| Risk | Likelihood | Effect | Mitigation |
| --- | --- | --- | --- |
| Prebuilt hosts and reify-compiled apps disagree on ABI | unknown | crashes at link or run time | S0 needs no host build; later spikes build from source and diff glue (section 9) |
| WebGPU absent or behind a flag (Linux, older Safari) | high on some browsers | no GPU on the web | `NoGpu` and `Unsupported` are values; the app shows a message |
| A fresh wasm instance cannot run a job without `roc_init` | medium | no web Worker | S1 checks it first; else add a small `roc_job_init` entry |
| Custom widgets do not work with Boink's shared Vello context or patches | medium | no Blitz display | S2 tests it; `texture_handles` is kept in patch 0001 |
| Vello's per-frame atlas copy is slow at 4K | medium | low frame rate on Blitz | measure in S2; patch anyrender to sample the texture directly |
| The GL fallback on Linux has no compute | medium on old drivers | no fractal on Blitz | report it in the GP1 style (`blitz/host/src/gpu.rs:1`) |
| The Blitz global guard breaks Roc on worker threads | certain until fixed | memory errors or false canary hits | per-thread guard before M2 (section 7.3) |
| `wgpu-native` size on Android, macOS and DVUI | medium | larger apps | link it only into apps that use the GPU modules (DVUI always links it); measure in M7 and M9 |
| Worker reference counts (roc-lang/roc#13629) | low | rare memory errors | `core.Worker` copies bytes in and out; nothing is shared |
| Translator coverage gaps (loops, `Try` from `*_try` conversions) | medium | refused kernels | grow the translator by table entries; write kernels to the covered subset |
| Pure-Roc big-float is too slow for deep orbits | medium | slow first frame at extreme depth | measure in M4 with a ReleaseFast compiler; U128 limb products; orbit reuse |
| Shape drift between `core.Gpu.Kernel` and the `wgsl` package's alias | low | type error at the app | the `contract` field and one shared test |
| A `where` alias across a package boundary behaves unlike the single-file check | low | package API change | check in M5 with a two-package fixture |
| The Windows port of the fibers and the stack guard is harder than expected | medium | DVUI stays on Linux and macOS longer | `CreateFiber` and `SwitchToFiber`, or `std.Io.fiber` with TIB handling (`docs/gpu/STACK-OPTIONS.md` section 10); test it first in DP |
| A Linux machine has no usable adapter | low on desktops, higher in VMs, remote sessions and bare CI | no DVUI UI; no GPU elsewhere | do not force Vulkan (OpenGL ES backend); lavapipe in CI; a clear error, never a silent failure (section 6.13); spike S3 checks GL surfaces |
| A DVUI present still blocks (an occluded XWayland window) | medium | canceled tasks wait, as before vsync was turned off | `Mailbox` or `Immediate` with no game loop; stop the loop on occlusion (section 6.11); test in M9 |
| The DVUI render module draws unlike SDL's renderer | medium | golden screenshots differ | compare the window suite's screenshots in M9 before any GPU kind |
| A worker thread races DVUI's allocation counters | certain until fixed | wrong leak check at exit | atomic counters in D2 (section 7.5) |
| The stage 1 surface rules do not fit `Target` mode | low | a stage 2 change to stage 1 host code | the texture usages and the fixed mode of section 6.6; G0 of stage 2 tests `Target` on the web first |
