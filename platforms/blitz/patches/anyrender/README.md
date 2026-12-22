# Our anyrender_vello patches

The rule of `../blitz/README.md` applies: we patch actual bugs and missing features only, and accept the library's own choices.

The desktop host renders each window with `anyrender_vello`'s `VelloWindowRenderer` (crates.io,
not part of the Blitz repository; upstream is <https://github.com/dioxuslabs/anyrender>). It is
built **with these patches applied**, as the Blitz crates are (`../blitz/README.md`):
`scripts/blitz.sh sources` (run by `host`) unpacks the crate named in `source` (from cargo's
registry cache, else from `https://static.crates.io`, checked against the SHA-256 in `source`,
which is crates.io's checksum of the crate), applies `series` with `git apply` in
`.tmp/blitz/anyrender-src/anyrender_vello`, and stamps it; the host's `[patch.crates-io]`
entry points there.

**These patches are carried here, not sent upstream** (decided by the user on 2026-11-22). We
open no upstream issue or PR for them; this README documents each one so that it can be carried
through anyrender_vello updates. Each patch is still one self-contained commit (`git
format-patch --zero-commit`; the author line is a placeholder), which keeps rebases easy.
**Upstream version it applies to:** `anyrender_vello 0.16.0` (the version Blitz `6636442` uses).

## 0001 Share the wgpu device and the vello renderer between window renderers

- **File:** `0001-Share-the-wgpu-device-and-the-vello-renderer-between.patch` (+117 −29, 2 files).
- **Milestone:** M7 (`docs/gpu/blitz-design.md` 12, M7 "One GPU device for all windows"; the
  problem was found in M6, deviation 2).
- **What / why:** `VelloSharedContext` and `VelloWindowRenderer::with_shared_context`: the window
  renderers of one context share one wgpu `Instance`, and per device one `DeviceHandle` and one
  vello `Renderer` (its compiled pipelines). A window renderer makes a device and a vello renderer
  only when none of the context can present to its surface; otherwise its resume makes a surface
  only. Before, every OS window had its own instance, adapter, device and pipelines (milestone M7,
  `docs/gpu/blitz-design.md` 12). `ActiveRenderState` holds the vello renderer, and the renderer
  its `WGPUContext`, behind `Rc<RefCell<..>>` (shared or its own); renderers made with
  `new`/`with_options` behave as before. Checked: the host's suites, the windows check on Wayland
  and X11, `cargo check` of the host for macOS and Windows.
- **Without it:** the host does not build. Without the sharing itself (`BOINK_SHARED_GPU=0` gives
  the old behaviour), each extra window's renderer takes 30–80 ms instead of 7–11 ms (Wayland) or
  2–4 ms (X11); three windows reach their last first frame in 371–418 ms instead of 273–331 ms on
  Wayland.
- **Touches:** `src/lib.rs` (exports `VelloSharedContext`). `src/window_renderer.rs`: new
  `VelloSharedContext` (`new`, `device_count`); `ActiveRenderState`; the `VelloWindowRenderer`
  struct, `with_options` and the new `with_shared_context`; in `impl RenderContext`,
  `try_register_custom_resource` and `unregister_resource`; in `impl WindowRenderer`, `resume`,
  `complete_resume`, `suspend` and `render`.
- **Covered by:** the host build (`platforms/blitz/host/src/window.rs` uses
  `VelloSharedContext` and `VelloWindowRenderer::with_shared_context`), and `scripts/blitz.sh
  windows` (needs a display; CI step `blitz-windows`): the windows example opens three OS
  windows, and the host's line at the end, `gpu: N devices, M vello renderers for K windows`
  (counted by patch 0002), must say 1 device and 1 vello renderer for 3 windows; run again
  with `BOINK_SHARED_GPU=0` it must say 3 and 3, so the check sees the difference (measured
  2026-11-22 on Wayland: 1 and 1, and 3 and 3). **Measured again** (2026-11-23, desktop work queue Q3c, with
  `scripts/blitz.sh` touching the unpacked files): `series` without 0002, then empty, made
  the crate again (`anyrender_vello 0.16.0 with 1 patches`, `with 0 patches`) and cargo
  recompiled it each time; the host failed to build both times (without 0002:
  `window_gpu_counts` not found; without both: also `VelloSharedContext` and
  `with_shared_context`), so the M7 claims stand. The a11y check's windows app runs on the shared
  device too. **No automated check of the timing**: run the windows example with
  `BOINK_LOG_TIMING=1`, once with `BOINK_SHARED_GPU=0`, and compare the renderer times (the M7 table
  in `docs/gpu/blitz-design.md` 12).
- **Rebase risk:** high. It rewrites much of `window_renderer.rs`: the struct, resume, suspend and
  render. Any anyrender_vello release that changes how a window renderer makes its device or
  surface conflicts.
- **Drop when:** upstream shares devices between window renderers.
- **Look for:** in upstream's `window_renderer.rs`, a way to build a `VelloWindowRenderer` from a
  shared instance, device or `WGPUContext` (a constructor taking one, or a shared context type).
  If upstream's API differs, change `window.rs` to use it when dropping the patch.

## 0002 Count the wgpu devices and vello renderers that window renderers make

- **File:** `0002-Count-the-wgpu-devices-and-vello-renderers-that-wind.patch` (+27 −9, 2 files).
- **Milestone:** after M7 (`docs/gpu/blitz-design.md` 12, "Allocation gate, patch tests, SDK
  ops flavor, dev quit file"): test support for 0001, as Blitz's 0015 is for 0016–0018.
- **What / why:** `anyrender_vello::window_gpu_counts()`: how many wgpu devices and vello
  `Renderer`s the window renderers of the process have made so far, shared or not (two
  process-wide counters, incremented where `resume` makes a `DeviceHandle` and a vello
  renderer). The host prints them when `--boink-exit-after` ends the app, and
  `scripts/blitz.sh windows` checks that three windows of one `VelloSharedContext` made one
  of each (0001), and three with `BOINK_SHARED_GPU=0`. A `VelloSharedContext`'s own
  `device_count` (0001) cannot see the unshared path.
- **Without it:** the host does not build (`window.rs` calls `window_gpu_counts`). Drop it
  together with 0001, or keep the count in the host some other way.
- **Touches:** `src/lib.rs` (exports `window_gpu_counts`). `src/window_renderer.rs`: the two
  statics and `window_gpu_counts` before `VelloSharedContext`; in `resume`, the device made
  when none is shared and the vello renderer made when none is shared.
- **Covered by:** `scripts/blitz.sh windows` (above), and the host build: **measured**
  (2026-11-23, Q3c) without 0002 the host does not compile (`window_gpu_counts`).
- **Rebase risk:** low on its own, but its context is 0001's code in `resume`: rebase it after
  0001.
- **Drop when:** 0001 is dropped, or upstream exposes a count of devices.
- **Look for:** a counter or a pool of devices in upstream's `window_renderer.rs`.

## 0003 A resume that fails is an error, not a panic

- **File:** `0003-A-resume-that-fails-is-an-error-not-a-panic.patch` (+131 −43, 2 files).
- **Milestone:** GP1 (docs/BOINK_CONSOLIDATE.md; docs/RECIPES.md, "No usable GPU").
- **What / why:** `VelloWindowRenderer::take_resume_error()` and `ResumeError`: when `resume`
  cannot make the surface, the adapter, the device, the surface's configuration or the vello
  renderer, the renderer is suspended again and keeps what and why (wgpu's text). Before, each
  was an `expect` in `resume`, so an app on a machine with no Vulkan driver aborted with a panic
  (exit 134). Errors the device reports on the calling thread while the surface is configured
  and the renderer is made are caught by error scopes, which wgpu otherwise panics on; and a
  `WGPU_ADAPTER_NAME` that names no adapter for the surface is checked first, as wgpu panics on
  it. The async part of `resume` gives a `Result`, which `complete_resume` reads.
- **Not covered:** what wgpu-hal itself panics on: the driver has no memory for the surface
  (`vkCreateXlibSurfaceKHR` and its like have no other failure) or for a pipeline; an error on one
  of vello's own pipeline threads (wgpu's scopes are per thread); and a device lost after the
  resume (`render`, upstream's `expect`s).
- **Without it:** the host does not build (`window.rs`, `gpu.rs`). With the old `expect`s, an
  app with no usable GPU panics.
- **Touches:** `src/lib.rs` (exports `ResumeError`). `src/window_renderer.rs`: `ResumeError`,
  `new_device` and `caught` before `InitOutput`; the channel's type in `RenderState`; the
  `resume_error` field; `resume` (the surface, and the async block, which is now a value) and
  `complete_resume`.
- **Covered by:** `scripts/blitz.sh gpu` (in `window`, CI step `blitz-window`;
  `tests/blitz/gpu`): no driver, no driver and no GL, `WGPU_ADAPTER_NAME`, and a Vulkan layer
  that fails the device or the swapchain or lets no GPU present to the surface, for the first
  window and a later one.
- **Rebase risk:** high, with 0001: its context is 0001's and 0002's code in `resume`.
- **Drop when:** upstream's `resume` reports a failure instead of panicking.
- **Look for:** a `Result` or an error callback in upstream's `WindowRenderer::resume` or
  `complete_resume`.

## 0004 A resize whose configure fails is an error, not a panic

- **File:** `0004-A-resize-whose-configure-fails-is-an-error-not-a-pan.patch` (+15 −1, 1 file).
- **Milestone:** GR1 (docs/BOINK_CONSOLIDATE.md; found in WL1).
- **What / why:** `set_size` configures the surface again inside 0003's error scopes (`caught`,
  run with `pollster::block_on`, as the resume's init is on native). When the device reports an
  error, such as a swapchain that cannot be made ("Invalid surface"), the renderer is suspended
  and `take_resume_error()` gives a `ResumeError::Configure`. Before, wgpu panicked inside
  `Surface::configure` (exit 134). The host reads the error after each `set_size` and ends with
  the same "no usable GPU" line and status 1 as at the start. On wasm32 `set_size` is unchanged.
- **Not covered:** the reconfigure that `render` does for an outdated or lost surface
  (wgpu_context's `acquire_reconfiguring_if_stale`) has no error scope.
- **Without it:** the host builds, and a resize whose swapchain fails panics.
- **Touches:** `src/window_renderer.rs`: the doc of `ResumeError::Configure` and of
  `take_resume_error`, and `set_size`.
- **Covered by:** `scripts/blitz.sh gpu` (CI steps `blitz-window` and `blitz-window-wayland`;
  `tests/blitz/gpu`, the case "no swapchain at a resize": `fail_layer.c` with `FAIL=resize`
  fails each surface's swapchains after its first, and `later.roc grows` resizes the window).
  **Measured** (2026-12-09): without 0004 that case exits 134 with wgpu's panic, on X11 and Wayland.
- **Rebase risk:** low; its context is 0003's `ResumeError` and upstream's `set_size`.
- **Drop when:** upstream's `set_size` reports a failed configure.
- **Look for:** a `Result` or an error callback from upstream's `WindowRenderer::set_size`.

## Updating the pin

The version is pinned in two places: `source` (`name version sha256`) and
`platforms/blitz/host/Cargo.toml` (`anyrender_vello = "0.16.0"`). Move it when Blitz moves to
another anyrender_vello version (step 7 of `../blitz/README.md`, "Updating the pin"), or on purpose.
Run builds and tests memory-capped, one at a time, as in that README.

1. **Find the new version's checksum**: the `cksum` of that version in
   `https://index.crates.io/an/yr/anyrender_vello`. It equals the SHA-256 of the `.crate` file.
2. **Rebase the patch** in a scratch repository under `.tmp/blitz/anyrender-dev`:

   ```sh
   ROOT=$PWD; R=.tmp/blitz/anyrender-dev/repo    # OLD.crate, NEW.crate: the two .crate files
   rm -rf $R && mkdir -p $R && tar -xzf OLD.crate -C $R --strip-components=1
   git -C $R init -q && git -C $R add -A && git -C $R commit -qm base && git -C $R branch base
   git -C $R checkout -qb ours
   for p in $(cat "$ROOT/platforms/blitz/patches/anyrender/series"); do
     git -C $R am -q "$ROOT/platforms/blitz/patches/anyrender/$p"
   done
   git -C $R checkout -qb new base
   git -C $R rm -qr . && tar -xzf NEW.crate -C $R --strip-components=1
   git -C $R add -A && git -C $R commit -qm new
   git -C $R rebase new ours
   ```

   Fix the conflicts. If upstream now shares devices, drop 0001 and 0002 instead (see "Look
   for").
3. **Write them back**: `git -C $R format-patch --zero-commit --no-signature -o
   "$ROOT/platforms/blitz/patches/anyrender" new..ours`, replacing the old files; keep
   `series`.
4. **Move the pin**: write the new `name version sha256` into `source` and the new version into
   the host's `Cargo.toml`.
5. **Apply and test**: `scripts/blitz.sh sources` (applies both series), `scripts/blitz.sh test`,
   then with a display `scripts/blitz.sh windows` and `scripts/blitz.sh a11y`. Do the timing
   check by hand (above).
6. **Update this README**: the "Upstream version" sentence, the patches' Size and Touches.

To confirm that upstream has landed it: remove the patch from `series`, change `window.rs` to
upstream's API, and run step 5. (`scripts/blitz.sh` touches the unpacked files, so cargo
rebuilds the crate when the series shrinks; before 2026-11-23 it did not, the crate's own file
times being older than any build, and a build without a patch kept the patched one.) When `series` is empty, delete the host's
`[patch.crates-io]` entry for `anyrender_vello`.

## 0005 A window's device asks for the adapter's buffer limits

- **File:** `0005-A-window-s-device-asks-for-the-adapter-s-buffer-limi.patch` (+18 −1, 1 file).
- **Milestone:** GPU7 (docs/design/gpu-worker-design.md 6.7, M1: the GPU kinds on Vello's device).
- **What / why:** with no limits in the options, `new_device` asks for wgpu_context's defaults
  (`max_inter_stage_shader_variables` 15, as wgpu_context) with the adapter's `max_buffer_size`
  and `max_storage_buffer_binding_size`. The GPU kinds (`host/src/gpu_compute.rs`) run on the
  window's device, and a 4K kernel's states are over the default 128 MiB a binding. gpu.js and
  `hostlib/gpu` ask for the same two limits on their devices.
- **Without it:** the host builds; a dispatch with a buffer over 128 MiB answers 9 in a window.
- **Touches:** `src/window_renderer.rs`: `new_device`.
- **Covered by:** `scripts/blitz.sh gpu-surface` (the windows open and draw with these limits) and
  the unit test `limits_take_the_adapters_buffer_limits` of `gpu_compute.rs` (the same rule).
- **Rebase risk:** low; its context is the `WGPU_ADAPTER_NAME` check of 0003.
- **Drop when:** the host passes limits through `VelloRendererOptions` after an adapter query.
