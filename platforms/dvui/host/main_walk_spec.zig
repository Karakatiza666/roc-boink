//! The walk spec host of the DVUI platform (docs/BOINK_SPECS.md 6.4, step SP3c): the walk
//! host of `dvui-test-walk` (`main_dvui.zig` on DVUI's testing backend: real widgets,
//! synthetic input, no window) with the spec driver (`specsteps.zig`, `<app> --boink-spec
//! FILE`), for `zig build spec-dvui-walk -Ddvui` only: the runner `dvui-walk`. Test-only:
//! the release hosts do not declare `spec_steps`, so they do not compile the spec driver.
const host = @import("main.zig");

comptime {
    _ = @import("hosted.zig");
}

/// `script.zig`'s DVUI driver (the walk), on the testing backend this host is built with.
pub const use_dvui = true;
pub const spec_steps = true;
pub const main = host.main;
pub const fiber = host.fiber;
pub const guard = host.guard;
pub const os = host.os;
