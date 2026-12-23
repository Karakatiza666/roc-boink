//! The spec host of the DVUI platform (docs/BOINK_SPECS.md 6.2, step SP3): `main.zig` with
//! the spec driver (`specsteps.zig`, `<app> --boink-spec FILE`), for `zig build spec-dvui`
//! only (the runner `dvui`; `main_walk_spec.zig` is the walk's, `dvui-walk`). The spec
//! driver is test-only code: the release hosts (`main.zig`, `main_dvui.zig`) do not declare
//! `spec_steps`, so they do not compile it and pay 0 B for it.
const host = @import("main.zig");

comptime {
    _ = @import("hosted.zig");
}

pub const spec_steps = true;
pub const main = host.main;
pub const fiber = host.fiber;
pub const guard = host.guard;
pub const os = host.os;
