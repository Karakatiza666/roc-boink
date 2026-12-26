//! Host code of the block host (platforms/web/host/host.zig), one wasm32 object that
//! is linked with a Roc app. The host imports this module and refers to `exports` so
//! that the linker symbols in these files are emitted.

pub const mem = @import("mem.zig");
pub const alloc = @import("alloc.zig");
pub const canary = @import("canary.zig");
pub const roc = @import("roc.zig");
pub const wordbuf = @import("wordbuf.zig");
pub const intern = @import("intern.zig");
pub const urls = @import("urls.zig");
pub const framestats = @import("framestats.zig");
/// The engine shared by the block host and the desktop host (hostlib/engine/).
pub const engine = @import("engine/root.zig");

/// Refer to this from the host so that every export in the shared files is kept.
pub const exports = .{ alloc, canary, roc };

test {
    _ = mem;
    _ = engine;
    _ = wordbuf;
    _ = urls;
    _ = framestats;
    _ = @import("tables_test.zig");
}
