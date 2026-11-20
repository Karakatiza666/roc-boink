//! Host code shared by the Joy host (reference/joy/host/host.zig) and the block
//! host (platforms/shpadoinkle/host/host.zig). Both link one wasm32 object with a Roc app.
//! A host imports this module and refers to `exports` so that the linker
//! symbols in these files are emitted.

pub const mem = @import("mem.zig");
pub const alloc = @import("alloc.zig");
pub const canary = @import("canary.zig");
pub const roc = @import("roc.zig");
pub const wordbuf = @import("wordbuf.zig");
pub const intern = @import("intern.zig");
/// The engine shared by the block host and the desktop host (hostlib/engine/).
pub const engine = @import("engine/root.zig");
pub const lis = engine.lis;

/// Refer to this from the host so that every export in the shared files is kept.
pub const exports = .{ alloc, canary, roc };

test {
    _ = mem;
    _ = engine;
    _ = wordbuf;
}
