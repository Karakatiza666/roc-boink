//! The files of a texture as texels of one size.
const std = @import("std");
const image = @import("image");
const heap = @import("heap.zig");
const Allocator = std.mem.Allocator;

pub const max_side = 8192;

/// Where the picture of a file goes in the texture, and the channels that it gives, red in the lowest bit. Its outer
/// texels go on for `edge` texels around it. `turned`: alpha gets 255 minus the red of the file.
pub const Place = struct { channels: u4, turned: bool, edge: u4, left: u32, top: u32, width: u32, height: u32 };

/// Writes a picture into the texels `rgba`, which have rows of `row` texels. `to` with its edge is inside of them. A
/// picture of another size is scaled with straight lines between its texels. False: `file` is damaged, or
/// no PNG or JPEG.
pub fn add(arena: Allocator, file: []const u8, to: Place, rgba: []u8, row: u32) Allocator.Error!bool {
    heap.arena = arena;
    defer heap.arena = null;
    const p = image.decode(arena, file) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else false;
    defer p.deinit();
    const edge: usize = to.edge;
    for (0..to.height + 2 * edge) |y| {
        const down = between(p.height, to.height, @min(y -| edge, to.height - 1));
        for (0..to.width + 2 * edge) |x| {
            const across = between(p.width, to.width, @min(x -| edge, to.width - 1));
            for (0..4) |own| if (to.channels >> @intCast(own) & 1 == 1) {
                const is_turned = to.turned and own == 3;
                const c = if (is_turned) 0 else own;
                const top = at(&p, across.first, down.first, c) * (256 - across.part) + at(&p, across.second, down.first, c) * across.part;
                const low = at(&p, across.first, down.second, c) * (256 - across.part) + at(&p, across.second, down.second, c) * across.part;
                const got: u8 = @intCast((top * (256 - down.part) + low * down.part + 32768) >> 16);
                rgba[4 * ((to.top + y - edge) * row + to.left + x - edge) + own] = if (is_turned) 255 - got else got;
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
