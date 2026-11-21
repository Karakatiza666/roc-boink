# Our anyrender_vello patches

The desktop host renders each window with `anyrender_vello`'s `VelloWindowRenderer` (crates.io,
not part of the Blitz repository; upstream is <https://github.com/dioxuslabs/anyrender>). It is
built **with these patches applied**, as the Blitz crates are (`../blitz/README.md`):
`scripts/desktop.sh blitz` (run by `host`) unpacks the crate named in `source` (from cargo's
registry cache, else from `https://static.crates.io`, checked against the SHA-256 in `source`,
which is crates.io's checksum of the crate), applies `series` with `git apply` in
`.tmp/desktop/anyrender-src/anyrender_vello`, and stamps it; the host's `[patch.crates-io]`
entry points there.

Each patch is one commit written to be sent upstream as one PR (`git format-patch
--zero-commit`; the author line is a placeholder). None is upstream; no issue or PR exists (we
open none: the user decides).

| # | Patch | Size | What / why | Drop when |
|---|---|---|---|---|
| 0001 | `Share-the-wgpu-device-and-the-vello-renderer-between` | +117 −29, 2 files | `VelloSharedContext` and `VelloWindowRenderer::with_shared_context`: the window renderers of one context share one wgpu `Instance`, and per device one `DeviceHandle` and one vello `Renderer` (its compiled pipelines). A window renderer makes a device and a vello renderer only when none of the context can present to its surface; otherwise its resume makes a surface only. Before, every OS window had its own instance, adapter, device and pipelines (milestone M7, `docs/gpu/blitz-design.md` 12). `ActiveRenderState` holds the vello renderer, and the renderer its `WGPUContext`, behind `Rc<RefCell<..>>` (shared or its own); renderers made with `new`/`with_options` behave as before. Checked: the host's suites, the windows check on Wayland and X11, `cargo check` of the host for macOS and Windows. | upstream shares devices between window renderers |
