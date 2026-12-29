//! The files of a texture as texels of one size.
const std = @import("std");
const image = @import("image");
const heap = @import("heap.zig");
const Allocator = std.mem.Allocator;

pub const max_side = 8192;

/// Writes the channels of `mask` of the picture `file` into `rgba`, which has the texels of `width` x
/// `height`. A picture of another size is scaled with straight lines between its texels. False: `file` is
/// damaged, or no PNG or JPEG.
pub fn add(arena: Allocator, file: []const u8, mask: u4, width: u32, height: u32, rgba: []u8) Allocator.Error!bool {
    heap.arena = arena;
    defer heap.arena = null;
    const p = image.decode(arena, file) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else false;
    defer p.deinit();
    for (0..height) |y| {
        const down = between(p.height, height, y);
        for (0..width) |x| {
            const across = between(p.width, width, x);
            for (0..4) |c| if (mask >> @intCast(c) & 1 == 1) {
                const top = at(&p, across.first, down.first, c) * (256 - across.part) + at(&p, across.second, down.first, c) * across.part;
                const low = at(&p, across.first, down.second, c) * (256 - across.part) + at(&p, across.second, down.second, c) * across.part;
                rgba[4 * (y * width + x) + c] = @intCast((top * (256 - down.part) + low * down.part + 32768) >> 16);
            };
        }
    }
    return true;
}

fn at(p: *const image.Picture, x: usize, y: usize, c: usize) u32 {
    return p.rgba[4 * (y * p.width + x) + c];
}

/// The two texels of `from` around texel `i` of `to`, and the share of the second one in 1/256.
fn between(from: u32, to: u32, i: usize) struct { first: usize, second: usize, part: u32 } {
    // The middle of the texel, in 1/256 of a texel of `from`, half a texel lower.
    const middle = ((2 * i + 1) * from * 128 / to) -| 128;
    const first = middle >> 8;
    return .{ .first = first, .second = @min(first + 1, from - 1), .part = @intCast(middle & 255) };
}
