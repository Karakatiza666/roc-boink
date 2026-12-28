//! Tests of image.zig. The files of testdata/ that end in `.rgba` are what Chromium gives for the
//! picture beside them (`createImageBitmap` with straight alpha and no colour conversion).

const std = @import("std");
const image = @import("image.zig");
const sys = @import("sys.zig");
const fuzz_rounds = @import("options").fuzz_rounds;
const testing = std.testing;
const heap = sys.heap;

const png = @embedFile("testdata/ramp.png");
const jpg = @embedFile("testdata/colors.jpg");

/// The JPEG with an Exif segment that says how to turn it.
fn withTurn(out: []u8, turn: u8, order: std.lang.Endian) []const u8 {
    var tiff: [26]u8 = @splat(0);
    @memcpy(tiff[0..4], if (order == .big) "MM\x00\x2a" else "II\x2a\x00");
    std.mem.writeInt(u32, tiff[4..8], 8, order);
    std.mem.writeInt(u16, tiff[8..10], 1, order);
    std.mem.writeInt(u16, tiff[10..12], 0x0112, order);
    std.mem.writeInt(u16, tiff[12..14], 3, order);
    std.mem.writeInt(u32, tiff[14..18], 1, order);
    std.mem.writeInt(u16, tiff[18..20], turn, order);
    return std.fmt.bufPrint(out, "{s}\xff\xe1\x00\x22Exif\x00\x00{s}{s}", .{ jpg[0..2], tiff, jpg[2..] }) catch unreachable;
}

fn expectPicture(file: []const u8, width: u32, height: u32, rgba: []const u8, tolerance: u8) !void {
    const p = try image.decode(heap, file);
    defer p.deinit();
    try testing.expectEqual(width, p.width);
    try testing.expectEqual(height, p.height);
    try testing.expectEqual(rgba.len, p.rgba.len);
    var most: u8 = 0;
    for (p.rgba, rgba) |a, b| most = @max(most, @max(a, b) - @min(a, b));
    errdefer std.debug.print("{d} from the picture of Chromium\n", .{most});
    try testing.expect(most <= tolerance);
}

test "the pictures are those of Chromium" {
    try expectPicture(png, 8, 8, @embedFile("testdata/ramp.png.rgba"), 0);
    try expectPicture(@embedFile("testdata/deep.png"), 4, 2, @embedFile("testdata/deep.png.rgba"), 0);
    try expectPicture(@embedFile("testdata/palette.png"), 4, 1, &.{ 1, 2, 3, 0, 4, 5, 6, 128, 7, 8, 9, 255, 10, 11, 12, 255 }, 0);
    try expectPicture(@embedFile("testdata/grey1.png"), 8, 1, @embedFile("testdata/grey1.png.rgba"), 0);
    var interlaced: [100]u8 = undefined;
    for (0..25) |i| interlaced[4 * i ..][0..4].* = .{ @intCast(40 * (i % 5)), @intCast(40 * (i / 5)), @intCast(20 * (i % 5 + i / 5)), 255 };
    try expectPicture(@embedFile("testdata/interlaced.png"), 5, 5, &interlaced, 0);
    // The two JPEG decoders round in their own way.
    try expectPicture(jpg, 48, 32, @embedFile("testdata/colors.jpg.rgba"), 4);
}

test "the Exif orientation turns a JPEG" {
    const upright = @embedFile("testdata/colors.jpg.rgba");
    var file: [jpg.len + 100]u8 = undefined;
    for ([_]std.lang.Endian{ .big, .little }) |order| {
        // The corners of the file: top left, top right, bottom left, bottom right.
        const corners = [4]usize{ 0, 47, 31 * 48, 31 * 48 + 47 };
        // Which of them is the top left and the top right corner of the picture.
        const wants = [9][2]usize{ .{ 0, 1 }, .{ 1, 0 }, .{ 3, 2 }, .{ 2, 3 }, .{ 0, 2 }, .{ 2, 0 }, .{ 3, 1 }, .{ 1, 3 }, .{ 0, 1 } };
        for (wants, 1..) |want, turn| {
            const p = try image.decode(heap, withTurn(&file, @intCast(turn), order));
            defer p.deinit();
            const swaps = turn >= 5 and turn <= 8;
            try testing.expectEqual(@as(u32, if (swaps) 32 else 48), p.width);
            try testing.expectEqual(@as(u32, if (swaps) 48 else 32), p.height);
            for ([2]usize{ 0, p.width - 1 }, want) |x, corner| for (0..3) |c| {
                const a: i32 = p.rgba[x * 4 + c];
                const b: i32 = upright[corners[corner] * 4 + c];
                try testing.expect(@abs(a - b) <= 4);
            };
        }
    }
}

test "a cut picture is refused" {
    for (0..png.len) |n| try testing.expect(std.meta.isError(image.decode(heap, png[0..n])));
    for (0..jpg.len) |n| try testing.expect(std.meta.isError(image.decode(heap, jpg[0..n])));
    // Bytes after the end do not matter.
    const more = try image.decode(heap, png ++ "more");
    more.deinit();
    const more2 = try image.decode(heap, jpg ++ "more");
    more2.deinit();
}

test "a changed byte of a PNG is refused where it matters" {
    var file: [png.len]u8 = png.*;
    for (0..file.len) |i| {
        file[i] ^= 0x55;
        defer file[i] ^= 0x55;
        try testing.expect(std.meta.isError(image.decode(heap, &file)));
    }
}

/// Write right checksums into the chunks of a changed PNG.
fn reseal(file: []u8) void {
    var at: usize = 8;
    while (at + 12 <= file.len) {
        const len = std.mem.readInt(u32, file[at..][0..4], .big);
        if (len > file.len - at - 12) return;
        std.mem.writeInt(u32, file[at + 8 + len ..][0..4], std.hash.Crc32.hash(file[at + 4 ..][0 .. 4 + len]), .big);
        at += 12 + len;
    }
}

test "a size that the file cannot fill takes no memory" {
    var file: [png.len]u8 = png.*;
    std.mem.writeInt(u32, file[16..20], 8000, .big);
    std.mem.writeInt(u32, file[20..24], 8000, .big);
    reseal(&file);
    try testing.expectError(error.Damaged, image.decode(heap, &file));
    std.mem.writeInt(u32, file[16..20], 16385, .big);
    std.mem.writeInt(u32, file[20..24], 1, .big);
    reseal(&file);
    try testing.expectError(error.TooLarge, image.decode(heap, &file));
    std.mem.writeInt(u32, file[16..20], 0xffffffff, .big);
    std.mem.writeInt(u32, file[20..24], 0xffffffff, .big);
    reseal(&file);
    try testing.expectError(error.TooLarge, image.decode(heap, &file));
    std.mem.writeInt(u32, file[16..20], 0, .big);
    reseal(&file);
    try testing.expectError(error.Damaged, image.decode(heap, &file));

    var big: [jpg.len]u8 = jpg.*;
    const frame = std.mem.find(u8, &big, "\xff\xc0").?;
    std.mem.writeInt(u16, big[frame + 5 ..][0..2], 8000, .big);
    std.mem.writeInt(u16, big[frame + 7 ..][0..2], 8000, .big);
    try testing.expectError(error.Damaged, image.decode(heap, &big));
}

test "other files are refused with a reason" {
    try testing.expectError(error.UnknownFormat, image.decode(heap, ""));
    try testing.expectError(error.UnknownFormat, image.decode(heap, "0123456789ABCDEF"));
    try testing.expectError(error.UnknownFormat, image.decode(heap, "GIF89a\x01\x00\x01\x00"));
    try testing.expectError(error.WebP, image.decode(heap, "RIFF\x00\x00\x00\x00WEBPVP8 "));
}

test "changed pictures give an error or a picture of their size" {
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    const seeds = [_][]const u8{ png, jpg, @embedFile("testdata/deep.png"), @embedFile("testdata/palette.png"), @embedFile("testdata/grey1.png"), @embedFile("testdata/interlaced.png") };
    var buf: [2048]u8 = undefined;
    for (0..fuzz_rounds) |round| {
        const seed = seeds[round % seeds.len];
        const file = buf[0..seed.len];
        @memcpy(file, seed);
        for (0..random.intRangeAtMost(usize, 1, 6)) |_| {
            const at = random.uintLessThan(usize, file.len);
            switch (random.uintLessThan(u8, 3)) {
                0 => file[at] = random.int(u8),
                1 => file[at] ^= @as(u8, 1) << random.int(u3),
                else => {
                    const n = @min(file.len - at, random.uintAtMost(usize, 8));
                    random.bytes(file[at..][0..n]);
                },
            }
        }
        if (random.uintLessThan(u8, 8) > 0) reseal(file);
        const p = image.decode(heap, file) catch continue;
        defer p.deinit();
        try testing.expectEqual(@as(usize, p.width) * p.height * 4, p.rgba.len);
        // Read all of it, for a build with a sanitizer.
        var sum: u32 = 0;
        for (p.rgba) |b| sum +%= b;
        std.mem.doNotOptimizeAway(sum);
    }
}

test "the smaller level is the mean of four pixels" {
    // 3 by 3 becomes 1 by 1 from the first 2 by 2.
    var above: [36]u8 = @splat(200);
    @memcpy(above[0..8], &[8]u8{ 0, 10, 20, 100, 40, 30, 20, 101 });
    @memcpy(above[12..20], &[8]u8{ 0, 10, 20, 102, 40, 30, 20, 103 });
    const one = try image.halve(testing.allocator, &above, 3, 3, false);
    defer testing.allocator.free(one);
    try testing.expectEqualSlices(u8, &.{ 20, 20, 20, 102 }, one);
    // A single row, and linear light: half of 0 and 255 is 188.
    const row = try image.halve(testing.allocator, &.{ 0, 0, 0, 0, 255, 255, 255, 255 }, 2, 1, true);
    defer testing.allocator.free(row);
    try testing.expectEqualSlices(u8, &.{ 188, 188, 188, 128 }, row);
}

test "each level of sRGB stays within 1 through linear light" {
    for (0..256) |v| {
        const b: u8 = @intCast(v);
        const same = try image.halve(testing.allocator, &.{ b, b, b, b }, 1, 1, true);
        defer testing.allocator.free(same);
        try testing.expect(@max(same[0], b) - @min(same[0], b) <= 1);
    }
}
