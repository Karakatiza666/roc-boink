# Our anyrender_vello patches

The desktop host renders each window with `anyrender_vello`'s `VelloWindowRenderer` (crates.io,
not part of the Blitz repository; upstream is <https://github.com/dioxuslabs/anyrender>). It is
built **with these patches applied**, as the Blitz crates are (`../blitz/README.md`):
`scripts/desktop.sh blitz` (run by `host`) unpacks the crate named in `source` (from cargo's
registry cache, else from `https://static.crates.io`, checked against the SHA-256 in `source`,
which is crates.io's checksum of the crate), applies `series` with `git apply` in
`.tmp/desktop/anyrender-src/anyrender_vello`, and stamps it; the host's `[patch.crates-io]`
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
- **Without it:** the host does not build. Without the sharing itself (`SHP_SHARED_GPU=0` gives
  the old behaviour), each extra window's renderer takes 30–80 ms instead of 7–11 ms (Wayland) or
  2–4 ms (X11); three windows reach their last first frame in 371–418 ms instead of 273–331 ms on
  Wayland.
- **Touches:** `src/lib.rs` (exports `VelloSharedContext`). `src/window_renderer.rs`: new
  `VelloSharedContext` (`new`, `device_count`); `ActiveRenderState`; the `VelloWindowRenderer`
  struct, `with_options` and the new `with_shared_context`; in `impl RenderContext`,
  `try_register_custom_resource` and `unregister_resource`; in `impl WindowRenderer`, `resume`,
  `complete_resume`, `suspend` and `render`.
- **Covered by:** host build only (`platforms/desktop/host/src/window.rs` uses
  `VelloSharedContext` and `VelloWindowRenderer::with_shared_context`). `scripts/desktop.sh
  windows` (three OS windows open, paint and close; needs a display; CI step `desktop-windows`)
  and the a11y check's windows app run on the shared device, but **no automated test checks that
  the windows share one device**, or the timing. To check by hand: run the windows example with
  `SHP_LOG_TIMING=1`, once with `SHP_SHARED_GPU=0`, and compare the renderer times (the M7 table in
  `docs/gpu/blitz-design.md` 12).
- **Rebase risk:** high. It rewrites much of `window_renderer.rs`: the struct, resume, suspend and
  render. Any anyrender_vello release that changes how a window renderer makes its device or
  surface conflicts.
- **Drop when:** upstream shares devices between window renderers.
- **Look for:** in upstream's `window_renderer.rs`, a way to build a `VelloWindowRenderer` from a
  shared instance, device or `WGPUContext` (a constructor taking one, or a shared context type).
  If upstream's API differs, change `window.rs` to use it when dropping the patch.

## Updating the pin

The version is pinned in two places: `source` (`name version sha256`) and
`platforms/desktop/host/Cargo.toml` (`anyrender_vello = "0.16.0"`). Move it when Blitz moves to
another anyrender_vello version (step 7 of `../blitz/README.md`, "Updating the pin"), or on purpose.
Run builds and tests memory-capped, one at a time, as in that README.

1. **Find the new version's checksum**: the `cksum` of that version in
   `https://index.crates.io/an/yr/anyrender_vello`. It equals the SHA-256 of the `.crate` file.
2. **Rebase the patch** in a scratch repository under `.tmp/desktop/anyrender-dev`:

   ```sh
   ROOT=$PWD; R=.tmp/desktop/anyrender-dev/repo    # OLD.crate, NEW.crate: the two .crate files
   rm -rf $R && mkdir -p $R && tar -xzf OLD.crate -C $R --strip-components=1
   git -C $R init -q && git -C $R add -A && git -C $R commit -qm base && git -C $R branch base
   git -C $R checkout -qb ours
   git -C $R am -q "$ROOT/platforms/desktop/patches/anyrender/0001-Share-the-wgpu-device-and-the-vello-renderer-between.patch"
   git -C $R checkout -qb new base
   git -C $R rm -qr . && tar -xzf NEW.crate -C $R --strip-components=1
   git -C $R add -A && git -C $R commit -qm new
   git -C $R rebase new ours
   ```

   Fix the conflicts. If upstream now shares devices, drop the patch instead (see "Look for").
3. **Write it back**: `git -C $R format-patch --zero-commit --no-signature -o
   "$ROOT/platforms/desktop/patches/anyrender" -1 ours`, replacing the old file; keep `series`.
4. **Move the pin**: write the new `name version sha256` into `source` and the new version into
   the host's `Cargo.toml`.
5. **Apply and test**: `scripts/desktop.sh blitz` (applies both series), `scripts/desktop.sh test`,
   then with a display `scripts/desktop.sh windows` and `scripts/desktop.sh a11y`. Do the timing
   check by hand (above).
6. **Update this README**: the "Upstream version" sentence, the patch's Size and Touches.

To confirm that upstream has landed it: remove the patch from `series`, change `window.rs` to
upstream's API, and run step 5. When `series` is empty, delete the host's
`[patch.crates-io]` entry for `anyrender_vello`.
