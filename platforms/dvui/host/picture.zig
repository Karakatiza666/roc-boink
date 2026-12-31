//! The pictures that a window can draw. A picture can come from outside the app (a download, a file
//! of the user), so its header is not trusted: DVUI stops the app on a negative side, which a BMP
//! with its top row first has, and a texture over the limit of the GPU makes the whole window blank.
const std = @import("std");

/// The most pixels of a side. The GPU host lowers it to the limit of its device.
pub var max_side: u32 = 16384;
/// The most pixels of a picture, 512 MB of RGBA: a photo of 108 megapixels is under it.
pub const max_pixels = 1 << 27;

/// Whether a picture of this size, as its header gives it, can be drawn.
pub fn drawable(width: i64, height: i64) bool {
    if (width < 1 or height < 1 or width > max_side or height > max_side) return false;
    return width * height <= max_pixels;
}

/// Turn a BMP with its top row first (a negative height) into the same picture with its bottom row
/// first. Other bytes, and a BMP that does not have all its rows, stay as they are.
pub fn turnBmp(bytes: []u8) void {
    // The file header, then the 40 bytes of BITMAPINFOHEADER, which the newer headers start with.
    if (bytes.len < 54 or !std.mem.startsWith(u8, bytes, "BM")) return;
    if (std.mem.readInt(u32, bytes[14..18], .little) < 40) return;
    const height = std.mem.readInt(i32, bytes[22..26], .little);
    if (height >= 0 or height == std.math.minInt(i32)) return;
    const width = std.math.cast(u64, std.mem.readInt(i32, bytes[18..22], .little)) orelse return;

    const first_row: u64 = std.mem.readInt(u32, bytes[10..14], .little);
    const bits_per_pixel: u64 = std.mem.readInt(u16, bytes[28..30], .little);
    // A row fills whole words of 4 bytes.
    const row_bytes = (width * bits_per_pixel + 31) / 32 * 4;
    const rows: u64 = @intCast(-height);
    if (first_row < 54 or first_row > bytes.len) return;
    if (row_bytes == 0 or rows > (bytes.len - first_row) / row_bytes) return;

    const pixels = bytes[@intCast(first_row)..];
    const step: usize = @intCast(row_bytes);
    var top: usize = 0;
    var bottom: usize = @intCast(rows - 1);
    while (top < bottom) : ({
        top += 1;
        bottom -= 1;
    }) {
        for (pixels[top * step ..][0..step], pixels[bottom * step ..][0..step]) |*a, *b| std.mem.swap(u8, a, b);
    }
    std.mem.writeInt(i32, bytes[22..26], -height, .little);
}

/// A BMP of 24 bits, 2 pixels wide, whose rows are `rows` repeated 8 times each.
fn testBmp(comptime height: i32, comptime rows: []const u8) [54 + 8 * rows.len]u8 {
    var b: [54 + 8 * rows.len]u8 = @splat(0);
    b[0..2].* = "BM".*;
    std.mem.writeInt(u32, b[10..14], 54, .little);
    std.mem.writeInt(u32, b[14..18], 40, .little);
    std.mem.writeInt(i32, b[18..22], 2, .little);
    std.mem.writeInt(i32, b[22..26], height, .little);
    std.mem.writeInt(u16, b[28..30], 24, .little);
    for (rows, 0..) |r, i| @memset(b[54 + 8 * i ..][0..8], r);
    return b;
}

test "turnBmp: rows in the other order, an odd and an even number of them" {
    var three = testBmp(-3, "abc");
    turnBmp(&three);
    try std.testing.expectEqualSlices(u8, &testBmp(3, "cba"), &three);
    var two = testBmp(-2, "ab");
    turnBmp(&two);
    try std.testing.expectEqualSlices(u8, &testBmp(2, "ba"), &two);
}

test "turnBmp: leaves what it cannot turn" {
    // The bottom row first, no row, the lowest number, a row too few, a header cut short.
    inline for (.{ testBmp(2, "ab"), testBmp(0, "ab"), testBmp(std.math.minInt(i32), "ab"), testBmp(-3, "ab"), testBmp(-2, "ab")[0..40].* }) |before| {
        var b = before;
        turnBmp(&b);
        try std.testing.expectEqualSlices(u8, &before, &b);
    }
    // The first row past the end, a negative width.
    var far = testBmp(-2, "ab");
    std.mem.writeInt(u32, far[10..14], std.math.maxInt(u32), .little);
    turnBmp(&far);
    try std.testing.expectEqual(-2, std.mem.readInt(i32, far[22..26], .little));
    var narrow = testBmp(-2, "ab");
    std.mem.writeInt(i32, narrow[18..22], -2, .little);
    turnBmp(&narrow);
    try std.testing.expectEqual(-2, std.mem.readInt(i32, narrow[22..26], .little));
}

test "drawable: each limit and one past it" {
    try std.testing.expect(drawable(1, 1) and drawable(16384, 8192) and drawable(8192, 16384));
    try std.testing.expect(!drawable(0, 1) and !drawable(1, 0) and !drawable(1, -1) and !drawable(-1, 1));
    try std.testing.expect(!drawable(16385, 1) and !drawable(1, 16385) and !drawable(16384, 8193));
}
