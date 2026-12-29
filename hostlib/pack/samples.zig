//! One or more slices for each row of `pack.decoders`. `pack_test.zig` damages them, and
//! `tests/pack/wasm.mjs` decodes them on wasm and compares the bytes with the native ones.
const std = @import("std");
const pack = @import("pack.zig");
const picture_write = @import("picture_write.zig");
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
    try addPictures(arena, &all);
    return all.items;
}

/// Decodes into `out` with scratch memory of exactly the needed size, all bytes 0xaa.
pub fn decode(gpa: Allocator, slice: []const u8, out: []u8) (pack.Error || Allocator.Error)!void {
    const scratch = try gpa.alignedAlloc(u8, pack.scratch_align, try pack.scratchFor(slice, out.len));
    defer gpa.free(scratch);
    @memset(scratch, 0xaa);
    try pack.decode(scratch, slice, out);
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

/// Leaves before a sky, with alpha: a smooth ground, sharp edges, fine noise and a clear part.
pub fn leaves(arena: Allocator, width: u32, height: u32) ![]u8 {
    const out = try arena.alloc(u8, @as(usize, width) * height * 4);
    var prng: std.Random.DefaultPrng = .init(2);
    for (0..height) |y| for (0..width) |x| {
        const wave = (x * 5 + y * 3) % 64;
        const is_leaf = wave < 24 + y % 7;
        const noise = prng.random().uintLessThan(u8, 12);
        const texel: [4]u8 = if (y > height * 3 / 4 and !is_leaf)
            .{ 0, 0, 0, 0 }
        else if (is_leaf)
            .{ @truncate(150 + wave * 3), @truncate(40 + x * 60 / width + noise), 30, 255 }
        else
            .{ @truncate(90 + y * 80 / height), @truncate(140 + x * 40 / width), 210, 255 };
        out[4 * (y * width + x) ..][0..4].* = texel;
    };
    return out;
}

/// Bumps, as red and green of a normal map. Blue differs, and the role `normal` does not keep it.
pub fn bumps(arena: Allocator, width: u32, height: u32) ![]u8 {
    const out = try arena.alloc(u8, @as(usize, width) * height * 4);
    for (0..height) |y| for (0..width) |x| {
        const dx = @as(i32, @intCast(x % 32)) - 16;
        const dy = @as(i32, @intCast(y % 32)) - 16;
        const is_bump = dx * dx + dy * dy < 200;
        out[4 * (y * width + x) ..][0..4].* = .{ @intCast(128 + if (is_bump) dx * 6 else 0), @intCast(128 + if (is_bump) dy * 6 else 0), @truncate(x), 255 };
    };
    return out;
}

fn addPictures(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    // Two tiles, and sides that are no multiple of a block.
    const pictures = [_]struct { name: []const u8, width: u32, height: u32, levels: u32, role: picture_write.Role, effort: picture_write.Effort }{
        .{ .name = "picture-colour", .width = 270, .height = 37, .levels = 9, .role = .colour, .effort = .full },
        .{ .name = "picture-quick", .width = 64, .height = 64, .levels = 3, .role = .colour, .effort = .quick },
        .{ .name = "picture-normal", .width = 96, .height = 70, .levels = 7, .role = .normal, .effort = .full },
        .{ .name = "picture-mask", .width = 33, .height = 65, .levels = 1, .role = .mask, .effort = .full },
        .{ .name = "picture-one", .width = 1, .height = 1, .levels = 1, .role = .colour, .effort = .full },
    };
    for (pictures) |p| {
        const rgba = try (if (p.role == .normal) bumps(arena, p.width, p.height) else leaves(arena, p.width, p.height));
        const slice = try pack.packPicture(arena, rgba, p.width, p.height, p.levels, p.role, p.effort);
        var size: usize = 0;
        for (0..p.levels) |l| size += @as(usize, @max(1, p.width >> @intCast(l))) * @max(1, p.height >> @intCast(l)) * 4;
        try all.append(arena, .{ .name = p.name, .slice = slice, .size = size });
    }
}
