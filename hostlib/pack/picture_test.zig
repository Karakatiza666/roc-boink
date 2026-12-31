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

const File = struct { channels: u32 = 15, edge: u32 = 0, left: u32 = 0, top: u32 = 0, width: u32, height: u32, bytes: []const u8 };
const Texture = struct { width: u32, height: u32, levels: u32 = 1, small: u32 = 0, fill: u32 = 0xffff_ffff };

fn inputOf(arena: std.mem.Allocator, t: Texture, list: []const File) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var words: std.ArrayList(u32) = .empty;
    try words.appendSlice(arena, &.{ t.width, t.height, t.levels, t.small, t.fill, @intCast(list.len) });
    for (list) |f| try words.appendSlice(arena, &.{ f.channels + 16 * f.edge, f.left, f.top, f.width, f.height, @intCast(f.bytes.len) });
    for (words.items) |w| try out.appendSlice(arena, std.mem.asBytes(&std.mem.nativeToLittle(u32, w)));
    for (list) |f| try out.appendSlice(arena, f.bytes);
    return out.items;
}

/// The slices with the small levels and with all levels.
fn slicesOf(output: []const u8) [2][]const u8 {
    const n = std.mem.readInt(u32, output[0..4], .little);
    return .{ output[4..][0..n], output[4 + n ..] };
}

/// The texels of the first level.
fn texelsOf(arena: std.mem.Allocator, slice: []const u8, width: u32, height: u32, levels: u32) ![]u8 {
    var size: usize = 0;
    for (0..levels) |l| size += @as(usize, @max(1, width >> @intCast(l))) * @max(1, height >> @intCast(l)) * 4;
    const out = try arena.alloc(u8, size);
    try samples.decode(arena, slice, out);
    return out[0 .. @as(usize, width) * height * 4];
}

test "a wrong byte in the words of a tile is an error" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const slice = try pack.packPicture(arena, try samples.leaves(arena, 64, 64), 64, 64, 1, .colour, .quick);
    const out = try arena.alloc(u8, 64 * 64 * 4);
    try samples.decode(arena, slice, out);
    const work = try arena.create(pack.picture.Work);
    const opened: pack.picture.Picture = try .open(slice[pack.head_bytes..], &work.tables);
    const tile = try opened.tile(0);
    const words = tile[4..][0..std.mem.readInt(u32, tile[0..4], .little)];
    const at = @intFromPtr(words.ptr) - @intFromPtr(slice.ptr);
    var missed: usize = 0;
    for (0..words.len) |i| {
        const damaged = try arena.dupe(u8, slice);
        damaged[at + i] ^= 0xff;
        if (samples.decode(arena, damaged, out)) |_| missed += 1 else |e| try testing.expectEqual(error.Damaged, e);
    }
    try testing.expectEqual(0, missed);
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

test "the tool puts picture files into a texture" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const exact = slicesOf(try tool.run(arena, &.{ "picture", "pixels" }, try inputOf(arena, .{ .width = 8, .height = 8, .levels = 4 }, &.{.{ .width = 8, .height = 8, .bytes = ramp }})));
    try testing.expectEqual(0, exact[0].len);
    try testing.expectEqualSlices(u8, ramp_rgba, try texelsOf(arena, exact[1], 8, 8, 4));

    // Red from one file and green and blue from another one. Alpha has no file.
    const joined = slicesOf(try tool.run(arena, &.{ "picture", "pixels", "quick" }, try inputOf(arena, .{ .width = 48, .height = 32 }, &.{
        .{ .channels = 1, .width = 48, .height = 32, .bytes = ramp },
        .{ .channels = 6, .width = 48, .height = 32, .bytes = photo },
    })));
    const got = try texelsOf(arena, joined[1], 48, 32, 1);
    for (0..48 * 32) |i| {
        // The decoders of JPEG differ a little.
        for (1..3) |c| try testing.expect(@abs(@as(i32, got[4 * i + c]) - photo_rgba[4 * i + c]) <= 4);
        try testing.expectEqual(255, got[4 * i + 3]);
    }
    // The corners of a scaled picture are those of the file.
    try testing.expectEqual(ramp_rgba[0], got[0]);
    try testing.expectEqual(ramp_rgba[4 * 63], got[4 * (48 * 32 - 1)]);

    // Two pictures side by side with a gap.
    const sheet = slicesOf(try tool.run(arena, &.{ "picture", "pixels" }, try inputOf(arena, .{ .width = 17, .height = 9, .fill = 0x04030201 }, &.{
        .{ .width = 8, .height = 8, .bytes = ramp },
        .{ .left = 9, .top = 1, .width = 8, .height = 8, .bytes = ramp },
    })));
    const texels = try texelsOf(arena, sheet[1], 17, 9, 1);
    for (0..9) |y| for (0..17) |x| {
        const want: *const [4]u8 = if (x < 8 and y < 8) ramp_rgba[4 * (y * 8 + x) ..][0..4] else if (x >= 9 and y >= 1) ramp_rgba[4 * ((y - 1) * 8 + x - 9) ..][0..4] else &.{ 1, 2, 3, 4 };
        try testing.expectEqualSlices(u8, want, texels[4 * (y * 17 + x) ..][0..4]);
    };
}

test "alpha gets 255 minus red of a file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const slice = slicesOf(try tool.run(arena, &.{ "picture", "pixels" }, try inputOf(arena, .{ .width = 8, .height = 8, .fill = 0x04030201 }, &.{.{ .channels = 256 + 8, .width = 8, .height = 8, .bytes = ramp }})))[1];
    const got = try texelsOf(arena, slice, 8, 8, 1);
    for (0..64) |i| try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 255 - ramp_rgba[4 * i] }, got[4 * i ..][0..4]);
}

test "the outer texels of a part go on around it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const args: []const []const u8 = &.{ "picture", "pixels" };
    const texture: Texture = .{ .width = 14, .height = 13, .fill = 0x04030201 };
    const slice = slicesOf(try tool.run(arena, args, try inputOf(arena, texture, &.{.{ .edge = 2, .left = 3, .top = 2, .width = 8, .height = 8, .bytes = ramp }})))[1];
    const got = try texelsOf(arena, slice, 14, 13, 1);
    for (0..13) |y| for (0..14) |x| {
        const near = 8 * @as(usize, @max(2, @min(y, 9)) - 2) + @as(usize, @max(3, @min(x, 10)) - 3);
        const want: *const [4]u8 = if (x >= 1 and x < 13 and y < 12) ramp_rgba[4 * near ..][0..4] else &.{ 1, 2, 3, 4 };
        try testing.expectEqualSlices(u8, want, got[4 * (y * 14 + x) ..][0..4]);
    };
    // An edge that leaves the texture on each of the four sides.
    for ([_][2]u32{ .{ 1, 2 }, .{ 5, 2 }, .{ 3, 1 }, .{ 3, 4 } }) |at|
        try testing.expectError(error.BadInput, tool.run(arena, args, try inputOf(arena, texture, &.{.{ .edge = 2, .left = at[0], .top = at[1], .width = 8, .height = 8, .bytes = ramp }})));
}

test "the small levels are a slice of their own" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const texture: Texture = .{ .width = 48, .height = 32, .levels = 6, .small = 2 };
    const input = try inputOf(arena, texture, &.{.{ .width = 48, .height = 32, .bytes = photo }});
    const both = slicesOf(try tool.run(arena, &.{ "picture", "pixels" }, input));
    const all = try arena.alloc(u8, 4 * (48 * 32 + 24 * 16 + 12 * 8 + 6 * 4 + 3 * 2 + 1));
    try samples.decode(arena, both[1], all);
    const small = try arena.alloc(u8, 4 * (12 * 8 + 6 * 4 + 3 * 2 + 1));
    try samples.decode(arena, both[0], small);
    try testing.expectEqualSlices(u8, all[all.len - small.len ..], small);

    for ([_][]const u8{ "colour", "normal", "mask" }) |role| {
        const output = try tool.run(arena, &.{ "picture", role }, input);
        for (slicesOf(output), [_][]u8{ small, all }) |slice, out| try samples.decode(arena, slice, out);
        try testing.expectEqualSlices(u8, output, try tool.run(arena, &.{ "picture", role, "full" }, input));
    }
}

test "a texture with few colours has no loss" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts: [64]File = undefined;
    for (&parts, 0..) |*p, i| p.* = .{ .left = @intCast(i % 8 * 32), .top = @intCast(i / 8 * 32), .width = 8, .height = 8, .bytes = ramp };
    const input = try inputOf(arena, .{ .width = 256, .height = 256 }, &parts);
    for ([_][]const u8{ "colour", "normal", "mask" }) |role| {
        const slice = slicesOf(try tool.run(arena, &.{ "picture", role }, input))[1];
        try testing.expectEqual(@backingInt(pack.Kind.pixels), slice[0]);
        const got = try texelsOf(arena, slice, 256, 256, 1);
        for (0..64) |i| {
            const at = 4 * (i / 8 * 256 + i % 8);
            const kept: usize = if (std.mem.eql(u8, role, "normal")) 2 else 4;
            try testing.expectEqualSlices(u8, ramp_rgba[4 * i ..][0..kept], got[at..][0..kept]);
        }
        try testing.expectEqual(@backingInt(pack.Kind.picture), slicesOf(try tool.run(arena, &.{ "picture", role, "quick" }, input))[1][0]);
    }
}

test "a scaled picture has straight lines between its texels" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const output = try tool.run(arena, &.{ "picture", "pixels" }, try inputOf(arena, .{ .width = 16, .height = 8 }, &.{.{ .width = 16, .height = 8, .bytes = ramp }}));
    const got = try texelsOf(arena, slicesOf(output)[1], 16, 8, 1);
    for (0..8) |y| for (0..7) |x| for (0..4) |c| {
        const a: u32 = ramp_rgba[4 * (y * 8 + x) + c];
        const b: u32 = ramp_rgba[4 * (y * 8 + x + 1) + c];
        try testing.expectEqual((a * 3 + b + 2) / 4, got[4 * (y * 16 + 2 * x + 1) + c]);
        try testing.expectEqual((a + b * 3 + 2) / 4, got[4 * (y * 16 + 2 * x + 2) + c]);
    };
}

test "a damaged file gives its number, and a wrong input an error" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const pixels: []const []const u8 = &.{ "picture", "pixels" };
    const texture: Texture = .{ .width = 8, .height = 8, .levels = 4 };
    for ([_][]const u8{ "", "text", ramp[0 .. ramp.len - 9], photo[0..500] }) |file|
        try testing.expectEqualSlices(u8, &.{ 1, 0, 0, 0 }, try tool.run(arena, pixels, try inputOf(arena, texture, &.{ .{ .width = 8, .height = 8, .bytes = ramp }, .{ .width = 8, .height = 8, .bytes = file } })));

    const whole: File = .{ .width = 8, .height = 8, .bytes = ramp };
    const good = try inputOf(arena, texture, &.{whole});
    for (0..good.len) |n| try testing.expectError(error.BadInput, tool.run(arena, pixels, good[0..n]));
    try testing.expectError(error.BadInput, tool.run(arena, pixels, try std.mem.concat(arena, u8, &.{ good, "x" })));
    for ([_]Texture{
        .{ .width = 0, .height = 8 },
        .{ .width = 8, .height = 0 },
        .{ .width = 8193, .height = 1 },
        .{ .width = 8, .height = 8, .levels = 0 },
        .{ .width = 8, .height = 8, .levels = 5 },
        .{ .width = 8, .height = 8, .levels = 4, .small = 4 },
    }) |t| try testing.expectError(error.BadInput, tool.run(arena, pixels, try inputOf(arena, t, &.{})));
    for ([_]File{
        .{ .channels = 16, .width = 8, .height = 8, .bytes = ramp },
        .{ .left = 1, .width = 8, .height = 8, .bytes = ramp },
        .{ .top = 1, .width = 8, .height = 8, .bytes = ramp },
        .{ .left = 9, .width = 0, .height = 8, .bytes = ramp },
        .{ .left = 0xffff_ffff, .width = 2, .height = 8, .bytes = ramp },
    }) |f| try testing.expectError(error.BadInput, tool.run(arena, pixels, try inputOf(arena, texture, &.{f})));
    for ([_][]const []const u8{ &.{"picture"}, &.{ "picture", "photo" }, &.{ "picture", "colour", "fast" } }) |args|
        try testing.expectError(error.Unknown, tool.run(arena, args, good));
    try testing.expectEqualSlices(u8, try tool.run(arena, pixels, good), try tool.run(arena, &.{ "picture", "v1", "pixels" }, good));
    for ([_][]const []const u8{ &.{ "picture", "v0", "pixels" }, &.{ "picture", "v2", "pixels" }, &.{ "mesh", "v2" } }) |args|
        try testing.expectError(error.OtherForm, tool.run(arena, args, good));
}
