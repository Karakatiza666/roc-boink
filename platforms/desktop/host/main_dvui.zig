//! The desktop host with DVUI (phase 8): the root of the host that `zig build
//! desktop-test-dvui -Ddesktop` compiles once into a static library and links with
//! each app (`zig cc`). Everything is `main.zig`; declaring `use_dvui` switches the
//! script driver (`--script`, `script.zig`) to DVUI's testing backend and the walk
//! (`walk.zig`). Phase 14 adds the SDL3 window loop here.
const host = @import("main.zig");

comptime {
    _ = @import("hosted.zig");
}

pub const use_dvui = true;
pub const main = host.main;
