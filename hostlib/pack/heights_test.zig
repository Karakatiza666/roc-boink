//! What a player and the simulation get from the kind `heights`: the bound of the error, no cracks, and
//! slopes without the lines of the steps.
const std = @import("std");
const pack = @import("pack.zig");
const heights = pack.heights;
const samples = @import("samples.zig");
const testing = std.testing;

const side = 33;

const Cell = struct {
    bytes: [heights.cell_bytes]u8,

    fn word(c: *const Cell, i: usize) u32 {
        return std.mem.readInt(u32, c.bytes[4 * i ..][0..4], .little);
    }
    fn height(c: *const Cell, i: usize, k: usize) f32 {
        return @bitCast(c.word(10 + k * side + i));
    }
    /// The four words of a vertex.
    fn vertex(c: *const Cell, n: usize) [4]u32 {
        const at = 10 + side * side + 2 + 4 * n;
        return .{ c.word(at), c.word(at + 1), c.word(at + 2), c.word(at + 3) };
    }
    /// The slope along x or z, as `slope_of` of terrain.wgsl reads it.
    fn slope(c: *const Cell, i: usize, k: usize, along_z: bool, is_coarse: bool) f64 {
        const both = c.vertex(k * side + i)[if (is_coarse) 3 else 2];
        const e = @as(f64, @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(if (along_z) both >> 16 else both)))))) / 32767;
        return e / (1 - @min(@abs(e), 0.9999));
    }
};

/// All cells of the blocks around the origin at a level: 8 x 8 cells from (-4, -4).
const Level = struct {
    level: u5,
    land: *const heights.Land,
    cells: []Cell,

    fn make(arena: std.mem.Allocator, land: *const heights.Land, level: u5) !Level {
        const cells = try arena.alloc(Cell, 64);
        for ([_]usize{ 0, 4 }) |z| for ([_]usize{ 0, 4 }) |x| {
            const block = try heights.encode(arena, land, level, @as(i32, @intCast(x)) - 4, @as(i32, @intCast(z)) - 4);
            for (0..heights.slices) |n| try samples.decode(arena, block[2 * n ..], &cells[(z + n / 4) * 8 + x + n % 4].bytes);
        };
        return .{ .level = level, .land = land, .cells = cells };
    }
    /// Nobody draws the other cells, and their heights are free.
    fn hasLand(l: Level, x: i32, z: i32) bool {
        const with = l.land.cells(l.level);
        return x >= with.x and x < with.end_x and z >= with.z and z < with.end_z;
    }
    fn at(l: Level, x: i32, z: i32) *const Cell {
        return &l.cells[@as(usize, @intCast(z + 4)) * 8 + @as(usize, @intCast(x + 4))];
    }
};

fn arenaOf() std.heap.ArenaAllocator {
    return .init(testing.allocator);
}

test "each height is within the bound of its level, and the vertices have the same heights" {
    var state = arenaOf();
    defer state.deinit();
    const land = try samples.land(state.allocator());
    const step = @as(f64, @floatFromInt(land.step)) / 65536;
    for ([_]u5{ 0, 1, 2 }) |level| {
        const all: Level = try .make(state.allocator(), &land, level);
        for (all.cells, 0..) |*c, n| {
            const x0 = (@as(i32, @intCast(n % 8)) - 4) * 32;
            const z0 = (@as(i32, @intCast(n / 8)) - 4) * 32;
            var low: f32 = std.math.inf(f32);
            var high: f32 = -std.math.inf(f32);
            for (0..side) |k| for (0..side) |i| {
                const h = c.height(i, k);
                low = @min(low, h);
                high = @max(high, h);
                const vertex = c.vertex(k * side + i);
                try testing.expectEqual(h, @as(f32, @bitCast(vertex[1])));
                try testing.expectEqual(i | k << 6, vertex[0] & 0xffff);
                // Where the source has no texel, the end of the world goes on.
                const u = std.math.clamp(((x0 + @as(i32, @intCast(i))) << level) + 128, 0, 299);
                const v = std.math.clamp(((z0 + @as(i32, @intCast(k))) << level) + 160, 0, 269);
                const past = u != ((x0 + @as(i32, @intCast(i))) << level) + 128 or v != ((z0 + @as(i32, @intCast(k))) << level) + 160;
                if (past) continue;
                const texel: usize = @intCast(v * 300 + u);
                const is_edge = i % 32 == 0 or k % 32 == 0;
                const bound = step / 2 * @as(f64, if (is_edge) 1 else @floatFromInt(@as(u32, 1) << level));
                const true_height = land.low + land.scale * @as(f64, @floatFromInt(land.texels[texel]));
                try testing.expect(@abs(h - true_height) <= bound + 1e-5);
                try testing.expectEqual(@as(u32, land.materials[texel]), vertex[0] >> 16);
            };
            try testing.expectEqual(low, @as(f32, @bitCast(c.word(10 + side * side))));
            try testing.expectEqual(high, @as(f32, @bitCast(c.word(11 + side * side))));
        }
    }
}

test "cells beside each other share the vertices of their border, with the same light" {
    var state = arenaOf();
    defer state.deinit();
    const land = try samples.land(state.allocator());
    for ([_]u5{ 0, 1 }) |level| {
        const all: Level = try .make(state.allocator(), &land, level);
        var z: i32 = -4;
        while (z < 3) : (z += 1) {
            var x: i32 = -4;
            while (x < 3) : (x += 1) for (0..side) |n| {
                if (!all.hasLand(x, z)) continue;
                // The words of the height and of both slopes.
                if (all.hasLand(x + 1, z)) try testing.expectEqualSlices(u32, all.at(x, z).vertex(n * side + 32)[1..], all.at(x + 1, z).vertex(n * side)[1..]);
                if (all.hasLand(x, z + 1)) try testing.expectEqualSlices(u32, all.at(x, z).vertex(32 * side + n)[1..], all.at(x, z + 1).vertex(n)[1..]);
            };
        }
    }
}

test "cells of different levels have equal heights on a border, and nearly equal slopes" {
    var state = arenaOf();
    defer state.deinit();
    const land = try samples.land(state.allocator());
    const fine: Level = try .make(state.allocator(), &land, 0);
    const coarse: Level = try .make(state.allocator(), &land, 1);
    var worst: f64 = 0;
    // The coarse cell (x, z) covers the fine cells from (2x, 2z) on.
    for ([_]i32{ -2, -1, 0, 1 }) |z| for ([_]i32{ -2, -1, 0, 1 }) |x| for (0..side) |n| {
        const k: i32 = @intCast(n / 17);
        const to = 2 * (n - 16 * @as(usize, @intCast(k)));
        const c = coarse.at(x, z);
        const f = fine.at(2 * x, 2 * z + k);
        if (fine.hasLand(2 * x, 2 * z + k)) try testing.expectEqual(c.height(0, n), f.height(0, to));
        const g = fine.at(2 * x + k, 2 * z);
        if (fine.hasLand(2 * x + k, 2 * z)) try testing.expectEqual(c.height(n, 0), g.height(to, 0));
        if (fine.hasLand(2 * x, 2 * z + k)) for ([_]bool{ false, true }) |along_z| {
            const a = c.slope(0, n, along_z, false) - f.slope(0, to, along_z, true);
            worst = @max(worst, @abs(a));
        };
    };
    // Both levels round, by less than a step of level 0 for each metre.
    try testing.expect(worst < 0.0625);
}

test "a gentle hill has no steps in its slopes" {
    var state = arenaOf();
    defer state.deinit();
    const arena = state.allocator();
    const n = 129;
    const texels = try arena.alloc(u16, n * n);
    const gentle = 0.013;
    for (texels, 0..) |*t, i| t.* = @intFromFloat(@round(1000 * gentle * @as(f64, @floatFromInt(i % n + 2 * (i / n)))));
    const land: heights.Land = .{ .width = n, .height = n, .texels = texels, .materials = "", .low = 0, .scale = 0.001, .step = 4096, .spacing = 65536 };
    const block = try heights.encode(arena, &land, 0, 0, 0);
    var c: Cell = undefined;
    try samples.decode(arena, block[2 * 5 ..], &c.bytes);
    // Without the mean of the neighbours, the slopes are 0 or a whole step, 0.031.
    for (0..side) |k| for (0..side) |i| {
        try testing.expect(@abs(c.slope(i, k, false, false) - gentle) < 0.012);
        try testing.expect(@abs(c.slope(i, k, true, false) - 2 * gentle) < 0.012);
    };
}

test "a table has the bits of the heights of each cell of its block" {
    var state = arenaOf();
    defer state.deinit();
    const arena = state.allocator();
    const land = try samples.land(arena);
    const block = try heights.encode(arena, &land, 0, -4, -4);
    const table = try arena.create([heights.table_bytes]u8);
    try samples.decode(arena, block, table);
    const word = struct {
        fn f(all: *const [heights.table_bytes]u8, n: usize) u32 {
            return std.mem.readInt(u32, all[4 * n ..][0..4], .little);
        }
    }.f;
    const step: f32 = @bitCast(word(table, 1));
    var end: usize = 2 + 2 * 64;
    for (0..64) |part| {
        const head = word(table, 2 + 2 * part);
        const low: i32 = @bitCast(word(table, 3 + 2 * part));
        const bits = head >> 26;
        try testing.expectEqual(end, head & 0x3ffffff);
        end += (289 * bits + 31) / 32;
        var c: Cell = undefined;
        const at = [2]usize{ part % 8 * 16, part / 8 * 16 };
        try samples.decode(arena, block[2 * (at[1] / 32 * 4 + at[0] / 32) ..], &c.bytes);
        for (0..17) |k| for (0..17) |i| {
            const bit = (k * 17 + i) * bits;
            const pair = @as(u64, word(table, (head & 0x3ffffff) + bit / 32)) | @as(u64, word(table, (head & 0x3ffffff) + bit / 32 + 1)) << 32;
            const over: i32 = @intCast(pair >> @intCast(bit % 32) & (@as(u64, 1) << @intCast(bits)) - 1);
            try testing.expectEqual(c.height(at[0] % 32 + i, at[1] % 32 + k), @as(f32, @floatFromInt(low + over)) * step);
        };
    }
    try testing.expectEqual(end, word(table, 0));
}
