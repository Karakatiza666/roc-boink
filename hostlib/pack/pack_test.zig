//! `zig build pack-test`: each decoder of the table with good and damaged slices.
const std = @import("std");
const pack = @import("pack.zig");
const samples = @import("samples.zig");
const testing = std.testing;
const fuzz_rounds = @import("options").fuzz_rounds;

test {
    _ = @import("blocks_test.zig");
    _ = @import("heights_test.zig");
    _ = @import("land.zig");
    _ = @import("mesh_test.zig");
    _ = @import("motion_test.zig");
    _ = @import("nibble.zig");
    _ = @import("picture_test.zig");
    _ = @import("row.zig");
    _ = @import("tool.zig");
}

test "bytes come back" {
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    for (0..60) |round| {
        const in = try gpa.alloc(u8, random.uintAtMost(usize, 9000));
        defer gpa.free(in);
        // From noise to long repeats.
        const values = random.intRangeAtMost(u8, 1, 255);
        for (in, 0..) |*b, i| {
            const repeats = round % 3 > 0 and i > 300 and random.uintLessThan(u8, 9) > 0;
            b.* = if (repeats) in[i - 1 - i % (round * 5 + 1)] else random.uintAtMost(u8, values);
        }
        const slice = try pack.packBytes(gpa, in);
        defer gpa.free(slice);
        const out = try gpa.alloc(u8, in.len);
        defer gpa.free(out);
        try samples.decode(gpa, slice, out);
        try testing.expectEqualSlices(u8, in, out);
    }
}

test "each decoder has a sample, and each kind and version one row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const all = try samples.make(arena.allocator());
    for (&pack.decoders, 0..) |*d, i| {
        for (pack.decoders[0..i]) |e| try testing.expect(e.kind != d.kind or e.version != d.version);
        for (all) |s| {
            if ((try pack.open(s.slice)).decoder == d) break;
        } else return error.DecoderWithoutSample;
    }
}

test "a slice of an unknown kind or version, or without a head" {
    try testing.expectError(error.Damaged, pack.open(""));
    try testing.expectError(error.Damaged, pack.open("\x01"));
    try testing.expectError(error.Unknown, pack.open("\x00\x01"));
    try testing.expectError(error.Unknown, pack.open("\x01\x00"));
    try testing.expectError(error.Unknown, pack.open("\xff\x01abc"));
}

test "damaged slices end inside of their memory" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    for (try samples.make(arena.allocator())) |s| for (0..fuzz_rounds) |_| {
        const len = if (random.boolean()) s.slice.len else random.intRangeAtMost(usize, pack.head_bytes, s.slice.len);
        const in = try testing.allocator.dupe(u8, s.slice[0..len]);
        defer testing.allocator.free(in);
        for (0..random.uintAtMost(usize, 5)) |_| if (len > pack.head_bytes) {
            in[random.intRangeLessThan(usize, pack.head_bytes, len)] = random.int(u8);
        };
        const size = if (random.boolean()) s.size else random.uintAtMost(usize, s.size * 2);
        // Room on both sides that the decoder must not touch.
        const margin = 64;
        const room = try testing.allocator.alloc(u8, size + 2 * margin);
        defer testing.allocator.free(room);
        @memset(room, 0xa5);
        // A damaged slice must not ask for much memory.
        if (pack.scratchFor(in, size)) |n| try testing.expect(n <= (1 << 20) + 128 * size) else |_| {}
        samples.decode(testing.allocator, in, room[margin..][0..size]) catch |e| try testing.expectEqual(error.Damaged, e);
        try testing.expect(std.mem.allEqual(u8, room[0..margin], 0xa5) and std.mem.allEqual(u8, room[margin + size ..], 0xa5));
    };
}

test "tiles have the texels of the picture, and damaged ones end inside of their memory" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const w = 300;
    const h = 516;
    const rgba = try samples.leaves(a, w, h);
    try checkTiles(a, try pack.packPicture(a, rgba, w, h, 1, .colour, .quick), w, h);
    try checkTiles(a, try pack.packPixels(a, rgba, w, h, 1, true), w, h);
}

fn checkTiles(a: std.mem.Allocator, slice: []const u8, comptime w: usize, comptime h: usize) !void {
    const whole = try a.alloc(u8, w * h * 4);
    try samples.decode(a, slice, whole);
    const work = try a.create(pack.picture.Work);

    // Six tiles: 256 and 44 texels wide, 256, 256 and 4 high.
    const good: pack.texture.Tiles = try .open(a, &work.tables, slice, .{ .first = 1, .count = 4 });
    const got = try a.alloc(u8, good.bytes());
    try good.write(work, got);
    var at: usize = 0;
    for ([_][4]usize{ .{ 256, 0, 44, 256 }, .{ 0, 256, 256, 256 }, .{ 256, 256, 44, 256 }, .{ 0, 512, 256, 4 } }) |tile| for (0..tile[3]) |y| {
        const row = tile[2] * 4;
        try testing.expectEqualSlices(u8, whole[((tile[1] + y) * w + tile[0]) * 4 ..][0..row], got[at..][0..row]);
        at += row;
    };
    try testing.expectEqual(got.len, at);
    try testing.expectError(error.Damaged, pack.texture.Tiles.open(a, &work.tables, slice, .{ .first = 3, .count = 4 }));
    try testing.expectError(error.Damaged, pack.texture.Tiles.open(a, &work.tables, slice, .{ .first = std.math.maxInt(usize), .count = 2 }));
    try testing.expectError(error.Unknown, pack.texture.Tiles.open(a, &work.tables, try pack.packBytes(a, "text"), null));

    var prng: std.Random.DefaultPrng = .init(4);
    const random = prng.random();
    for (0..fuzz_rounds) |_| {
        const len = if (random.boolean()) slice.len else random.uintAtMost(usize, slice.len);
        // Exactly the bytes of the slice, so that a read past its end fails.
        const in = try testing.allocator.dupe(u8, slice[0..len]);
        defer testing.allocator.free(in);
        // Half of the changes are in the head and the tables.
        for (0..random.uintAtMost(usize, 5)) |_| if (len > pack.head_bytes) {
            in[random.intRangeLessThan(usize, pack.head_bytes, if (random.boolean()) len else @min(len, 200))] = random.int(u8);
        };
        const some = pack.texture.Tiles.open(testing.allocator, &work.tables, in, .{ .first = random.uintLessThan(usize, 6), .count = random.uintLessThan(usize, 3) }) catch continue;
        defer some.deinit(testing.allocator);
        const out = try testing.allocator.alloc(u8, some.bytes());
        defer testing.allocator.free(out);
        some.write(work, out) catch |e| try testing.expectEqual(error.Damaged, e);
    }
}

/// The mean squared error of `channels`, over all texels and in the worst block of 4 x 4. The colour of texels
/// with alpha 0 does not count.
fn errorsOf(want: []const u8, got: []const u8, width: usize, channels: []const usize) struct { mean: f64, worst: f64 } {
    const height = want.len / 4 / width;
    var sum: f64 = 0;
    var worst: f64 = 0;
    for (0..(height + 3) / 4) |by| for (0..(width + 3) / 4) |bx| {
        var block: f64 = 0;
        for (4 * by..@min(4 * by + 4, height)) |y| for (4 * bx..@min(4 * bx + 4, width)) |x| {
            const at = 4 * (y * width + x);
            for (channels) |c| {
                if (c < 3 and want[at + 3] == 0) continue;
                const e = @as(f64, @floatFromInt(want[at + c])) - @as(f64, @floatFromInt(got[at + c]));
                block += e * e;
            }
        };
        sum += block;
        worst = @max(worst, block / 16 / @as(f64, @floatFromInt(channels.len)));
    };
    return .{ .mean = sum / @as(f64, @floatFromInt(want.len / 4 * channels.len)), .worst = worst };
}

test "a picture keeps its look, also in the worst block" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const w = 300;
    const h = 270;
    const colour = try samples.leaves(a, w, h);
    const normal = try samples.bumps(a, w, h);
    const Case = struct { role: pack.picture_write.Role, rgba: []const u8, channels: []const usize, mean: f64, worst: f64 };
    for ([_]Case{
        .{ .role = .colour, .rgba = colour, .channels = &.{ 0, 1, 2 }, .mean = 30, .worst = 120 },
        .{ .role = .colour, .rgba = colour, .channels = &.{3}, .mean = 0.6, .worst = 9 },
        .{ .role = .normal, .rgba = normal, .channels = &.{ 0, 1 }, .mean = 6.5, .worst = 16 },
        .{ .role = .mask, .rgba = colour, .channels = &.{ 0, 1, 2 }, .mean = 11, .worst = 27 },
    }) |c| for (std.enums.values(pack.picture_write.Effort)) |effort| {
        const slice = try pack.packPicture(a, c.rgba, w, h, 1, c.role, effort);
        const out = try a.alloc(u8, c.rgba.len);
        try samples.decode(a, slice, out);
        const e = errorsOf(c.rgba, out, w, c.channels);
        if (e.mean <= c.mean and e.worst <= c.worst) continue;
        std.debug.print("{t} {t}, channel {d}: mean {d:.2}, worst {d:.1}, {d} bytes\n", .{ c.role, effort, c.channels[0], e.mean, e.worst, slice.len });
        return error.LooksWorse;
    };
}
