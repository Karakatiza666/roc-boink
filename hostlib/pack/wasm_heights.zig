//! The decoder of heights for a worker of the web platform, with the functions of wasm.zig.
const pack = @import("pack.zig");

pub const pack_kinds: pack.Kinds = .heights;

comptime {
    _ = @import("wasm.zig");
}
