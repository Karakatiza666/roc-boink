//! The parts of a vertex whose bits do not lie in one place. The README of `draw` has the whole layout.
//!
//! Bytes 6 and 7 are the high 8 bits of the two numbers of the normal. The word at byte 16 has the
//! material in bits 0 to 11, the low 2 bits of both numbers in bits 12 to 15, the share of the team in
//! bits 16 to 23, and wind or occlusion in bits 24 to 31.
const std = @import("std");

/// A number of a normal goes from -one to one. It is stored as 0 to 2 * one.
pub const one = 511;

/// `more` has the share of the team in its low byte, then wind or occlusion.
pub const Parts = struct { normal: [2]i32, slot: u16, more: u16 };

pub fn get(row: []const u8) Parts {
    const word = std.mem.readInt(u32, row[16..20], .little);
    const high = [2]i32{ row[6], row[7] };
    return .{
        // 1023 is no number of a normal.
        .normal = .{ @min(high[0] * 4 + @as(i32, @intCast(word >> 12 & 3)) - one, one), @min(high[1] * 4 + @as(i32, @intCast(word >> 14 & 3)) - one, one) },
        .slot = @truncate(word & 4095),
        .more = @truncate(word >> 16),
    };
}

pub fn put(row: []u8, p: Parts) void {
    const x: u32 = @intCast(std.math.clamp(p.normal[0] + one, 0, 2 * one));
    const y: u32 = @intCast(std.math.clamp(p.normal[1] + one, 0, 2 * one));
    row[6] = @intCast(x >> 2);
    row[7] = @intCast(y >> 2);
    const word = p.slot & 4095 | (x & 3) << 12 | (y & 3) << 14 | @as(u32, p.more) << 16;
    std.mem.writeInt(u32, row[16..20], word, .little);
}

test "each part comes back from its bits, at both ends of its range" {
    for ([_][2]i32{ .{ -one, one }, .{ one, -one }, .{ 0, -1 }, .{ 2, 255 } }) |normal| for ([_]u16{ 0, 1, 4095 }) |slot| for ([_]u16{ 0xff00, 0x00ff, 0x0907 }) |more| {
        var row: [20]u8 = @splat(0xAA);
        const parts: Parts = .{ .normal = normal, .slot = slot, .more = more };
        put(&row, parts);
        try std.testing.expectEqual(parts, get(&row));
        // The position, the texture coordinates and the colour stay.
        for (0..16) |i| if (i != 6 and i != 7) try std.testing.expectEqual(0xAA, row[i]);
    };
}
