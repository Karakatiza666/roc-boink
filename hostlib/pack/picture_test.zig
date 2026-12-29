//! Tests of the kinds for pictures in the tool, and of the kind `pixels`.
const std = @import("std");
const pack = @import("pack.zig");
const samples = @import("samples.zig");
const tool = @import("tool.zig");
const testing = std.testing;

const ramp = @embedFile("ramp.png");
const ramp_rgba = @embedFile("ramp.png.rgba");
const photo = @embedFile("colors.jpg");
const photo_rgba = @embedFile("colors.jpg.rgba");

const File = struct { channels: u32, bytes: []const u8 };

fn inputOf(arena: std.mem.Allocator, width: u32, height: u32, levels: u32, list: []const File) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var words: std.ArrayList(u32) = .empty;
    try words.appendSlice(arena, &.{ width, height, levels, @intCast(list.len) });
    for (list) |f| try words.appendSlice(arena, &.{ f.channels, @intCast(f.bytes.len) });
    for (words.items) |w| try out.appendSlice(arena, std.mem.asBytes(&std.mem.nativeToLittle(u32, w)));
    for (list) |f| try out.appendSlice(arena, f.bytes);
    return out.items;
}

/// The texels of the first level.
fn texelsOf(arena: std.mem.Allocator, slice: []const u8, width: u32, height: u32, levels: u32) ![]u8 {
    var size: usize = 0;
    for (0..levels) |l| size += @as(usize, @max(1, width >> @intCast(l))) * @max(1, height >> @intCast(l)) * 4;
    const out = try arena.alloc(u8, size);
    try samples.decode(arena, slice, out);
    return out[0 .. @as(usize, width) * height * 4];
}

test "pixels come back, each one" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var prng: std.Random.DefaultPrng = .init(11);
    const random = prng.random();
    for (0..200) |round| {
        const w = random.intRangeAtMost(u32, 1, 90);
        const h = random.intRangeAtMost(u32, 1, 90);
        const rgba = if (round % 2 == 0) try samples.drawing(arena, w, h) else noise: {
            // From two colours to more than the list of colours holds.
            const colours = random.intRangeAtMost(u32, 2, 600);
            const out = try arena.alloc(u8, w * h * 4);
            for (0..w * h) |i| std.mem.writeInt(u32, out[4 * i ..][0..4], random.uintLessThan(u32, colours) *% 0x9E3779B1, .little);
            break :noise out;
        };
        const slice = try pack.packPixels(arena, rgba, w, h, 1, true);
        try testing.expectEqualSlices(u8, rgba, try texelsOf(arena, slice, w, h, 1));
    }
}

test "the smaller levels of pixels are those of a picture" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const rgba = try samples.drawing(arena, 6, 5);
    for ([_]bool{ true, false }) |srgb| {
        const out = try arena.alloc(u8, (30 + 6 + 1) * 4);
        try samples.decode(arena, try pack.packPixels(arena, rgba, 6, 5, 3, srgb), out);
        var second: [24]u8 = undefined;
        pack.picture.halve(rgba, 6, 5, srgb, &second);
        try testing.expectEqualSlices(u8, &second, out[120..144]);
        var third: [4]u8 = undefined;
        pack.picture.halve(&second, 3, 2, srgb, &third);
        try testing.expectEqualSlices(u8, &third, out[144..]);
    }
}

test "repeated parts cost little" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // One tile of noise, and 16 copies of it.
    const side = 32;
    var tile: [side * side][4]u8 = undefined;
    var prng: std.Random.DefaultPrng = .init(12);
    for (&tile) |*t| t.* = .{ prng.random().uintLessThan(u8, 4) * 80, 0, 0, 255 };
    const all = try arena.alloc([4]u8, 16 * tile.len);
    for (all, 0..) |*t, i| t.* = tile[(i / (4 * side)) % side * side + i % side];
    const one = try pack.packPixels(arena, std.mem.sliceAsBytes(&tile), side, side, 1, true);
    const many = try pack.packPixels(arena, std.mem.sliceAsBytes(all), 4 * side, 4 * side, 1, true);
    if (many.len > 3 * one.len) {
        std.debug.print("one tile: {d} bytes, 16 of them: {d}\n", .{ one.len, many.len });
        return error.TooLarge;
    }
}

test "the tool reads picture files" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const exact = try tool.run(arena, &.{ "picture", "pixels" }, try inputOf(arena, 8, 8, 4, &.{.{ .channels = 15, .bytes = ramp }}));
    try testing.expectEqualSlices(u8, ramp_rgba, try texelsOf(arena, exact, 8, 8, 4));

    // Red from one file and green and blue from another one. Alpha has no file.
    const joined = try tool.run(arena, &.{ "picture", "pixels", "quick" }, try inputOf(arena, 48, 32, 1, &.{ .{ .channels = 1, .bytes = ramp }, .{ .channels = 6, .bytes = photo } }));
    const got = try texelsOf(arena, joined, 48, 32, 1);
    for (0..48 * 32) |i| {
        // The decoders of JPEG differ a little.
        for (1..3) |c| try testing.expect(@abs(@as(i32, got[4 * i + c]) - photo_rgba[4 * i + c]) <= 4);
        try testing.expectEqual(255, got[4 * i + 3]);
    }
    // The corners of a scaled picture are those of the file.
    try testing.expectEqual(ramp_rgba[0], got[0]);
    try testing.expectEqual(ramp_rgba[4 * 63], got[4 * (48 * 32 - 1)]);

    for ([_][]const u8{ "colour", "normal", "mask" }) |role| {
        const whole = try inputOf(arena, 48, 32, 6, &.{.{ .channels = 15, .bytes = photo }});
        const slice = try tool.run(arena, &.{ "picture", role }, whole);
        try testing.expectEqual(@backingInt(pack.Kind.picture), slice[0]);
        _ = try texelsOf(arena, slice, 48, 32, 6);
        try testing.expectEqualSlices(u8, slice, try tool.run(arena, &.{ "picture", role, "full" }, whole));
    }
}

test "a scaled picture has straight lines between its texels" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const slice = try tool.run(arena, &.{ "picture", "pixels" }, try inputOf(arena, 16, 8, 1, &.{.{ .channels = 15, .bytes = ramp }}));
    const got = try texelsOf(arena, slice, 16, 8, 1);
    for (0..8) |y| for (0..7) |x| for (0..4) |c| {
        const a: u32 = ramp_rgba[4 * (y * 8 + x) + c];
        const b: u32 = ramp_rgba[4 * (y * 8 + x + 1) + c];
        try testing.expectEqual((a * 3 + b + 2) / 4, got[4 * (y * 16 + 2 * x + 1) + c]);
        try testing.expectEqual((a + b * 3 + 2) / 4, got[4 * (y * 16 + 2 * x + 2) + c]);
    };
}

test "a damaged file gives no bytes, and a wrong input an error" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const pixels: []const []const u8 = &.{ "picture", "pixels" };
    for ([_][]const u8{ "", "text", ramp[0 .. ramp.len - 9], photo[0..500] }) |file|
        try testing.expectEqualSlices(u8, "", try tool.run(arena, pixels, try inputOf(arena, 8, 8, 1, &.{.{ .channels = 15, .bytes = file }})));

    const good = try inputOf(arena, 8, 8, 4, &.{.{ .channels = 15, .bytes = ramp }});
    for (0..good.len) |n| try testing.expectError(error.BadInput, tool.run(arena, pixels, good[0..n]));
    try testing.expectError(error.BadInput, tool.run(arena, pixels, try std.mem.concat(arena, u8, &.{ good, "x" })));
    for ([_][3]u32{ .{ 0, 8, 1 }, .{ 8, 0, 1 }, .{ 8193, 1, 1 }, .{ 8, 8, 0 }, .{ 8, 8, 5 } }) |s|
        try testing.expectError(error.BadInput, tool.run(arena, pixels, try inputOf(arena, s[0], s[1], s[2], &.{.{ .channels = 15, .bytes = ramp }})));
    try testing.expectError(error.BadInput, tool.run(arena, pixels, try inputOf(arena, 8, 8, 1, &.{.{ .channels = 16, .bytes = ramp }})));
    for ([_][]const []const u8{ &.{"picture"}, &.{ "picture", "photo" }, &.{ "picture", "colour", "fast" } }) |args|
        try testing.expectError(error.Unknown, tool.run(arena, args, good));
}
