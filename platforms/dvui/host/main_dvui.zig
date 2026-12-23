//! The desktop host with DVUI: the root of the two DVUI hosts. Both are compiled once
//! into a static library and linked with each app (`zig cc`). Everything is
//! `main.zig`'s; this root only says which DVUI backend it was built with.
//!
//! - DVUI's testing backend (phase 8, `zig build dvui-test-walk -Ddvui`):
//!   `use_dvui` switches the script driver (`--script`, `script.zig`) to DVUI's testing
//!   backend and the walk (`walk.zig`).
//! - DVUI's SDL3 backend (phase 14, `zig build dvui-run -Ddvui`,
//!   `dvui-test-window`): `<app> [args...]` runs the app in a real window
//!   (`loop.zig`); `--smoke`, `--script` (engine only) and `--run` work as in `main.zig`.
const host = @import("main.zig");
const dvui = @import("dvui");

comptime {
    _ = @import("hosted.zig");
}

pub const use_dvui = true;
/// Built with the SDL3 backend: a real window.
pub const has_window = dvui.backend.kind == .sdl3;
pub const loop = if (has_window) @import("loop.zig") else struct {};
pub const main = host.main;
pub const fiber = host.fiber;
pub const guard = host.guard;
pub const os = host.os;
