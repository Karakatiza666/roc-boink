//! One or more slices for each row of `pack.decoders`. `pack_test.zig` damages them, and
//! `tests/pack/wasm.mjs` decodes them on wasm and compares the bytes with the native ones.
const std = @import("std");
const pack = @import("pack.zig");
const Allocator = std.mem.Allocator;

pub const Sample = struct {
    name: []const u8,
    slice: []const u8,
    /// The size after the decode.
    size: usize,
};

pub fn make(arena: Allocator) ![]Sample {
    var all: std.ArrayList(Sample) = .empty;
    try addBytes(arena, &all);
    return all.items;
}

fn addBytes(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    // Rows of 20 bytes, as in a mesh: counters, slow curves and noise.
    const rows = try arena.alloc(u8, 6000);
    var prng: std.Random.DefaultPrng = .init(1);
    for (rows, 0..) |*b, i| b.* = switch (i % 20) {
        0 => @truncate(i / 20),
        1...7 => @truncate((i / 20) * (i % 20) >> 2),
        8 => prng.random().int(u8),
        else => @truncate(i / 500),
    };
    const contents = [_]struct { name: []const u8, bytes: []const u8 }{
        .{ .name = "bytes-rows", .bytes = rows },
        .{ .name = "bytes-text", .bytes = "a far match, a near match, a far match, aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" },
        .{ .name = "bytes-one", .bytes = "x" },
        .{ .name = "bytes-none", .bytes = "" },
    };
    for (contents) |c| try all.append(arena, .{ .name = c.name, .slice = try pack.packBytes(arena, c.bytes), .size = c.bytes.len });
}
