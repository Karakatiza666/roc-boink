//! Whether a mesh has the look of its source after the coder.
const std = @import("std");
const mesh = @import("mesh.zig");
const rows_of = @import("row.zig");
const samples = @import("samples.zig");
const pack = @import("pack.zig");
const testing = std.testing;

fn get(comptime T: type, b: []const u8, at: usize) T {
    return std.mem.readInt(T, b[at..][0..@sizeOf(T)], .little);
}

/// A corner of a triangle: the place in steps of the model, and the row.
const Corner = struct { at: [3]i32, row: []const u8 };

fn placeOf(row: []const u8, grid: u4) [3]i32 {
    var out: [3]i32 = undefined;
    for (&out, 0..) |*x, i| {
        const v: i32 = get(i16, row, 2 * i);
        const size: i32 = @intCast(@min((@abs(v) + (@as(u32, 1) << grid >> 1)) >> grid, @as(u32, 32767) >> grid));
        x.* = if (v < 0) -size else size;
    }
    return out;
}

/// The triangles that draw something, each from its lowest place on.
fn trianglesOf(arena: std.mem.Allocator, rows: []const u8, indices: []const u8, model: *const mesh.Model) ![][3]Corner {
    const stride: usize = if (model.skinned) 28 else 20;
    var list: std.ArrayList([3]Corner) = .empty;
    for (0..model.indices / 3) |k| {
        var t: [3]Corner = undefined;
        for (&t, 0..) |*c, i| {
            const v = get(u32, indices, 12 * k + 4 * i);
            if (v >= model.vertices) return error.OutsideOfTheModel;
            c.row = rows[v * stride ..][0..stride];
            c.at = placeOf(c.row, model.grid);
        }
        if (std.meta.eql(t[0].at, t[1].at) or std.meta.eql(t[1].at, t[2].at) or std.meta.eql(t[2].at, t[0].at)) continue;
        while (std.mem.order(i32, &t[0].at, &t[1].at) == .gt or std.mem.order(i32, &t[0].at, &t[2].at) == .gt) std.mem.rotate(Corner, &t, 1);
        try list.append(arena, t);
    }
    return list.items;
}

fn before(_: void, a: [3]Corner, b: [3]Corner) bool {
    for (a, b) |x, y| switch (std.mem.order(i32, &x.at, &y.at)) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    };
    return false;
}

fn direction(row: []const u8) @Vector(3, f64) {
    const normal = rows_of.get(row).normal;
    const x = @as(f64, @floatFromInt(normal[0])) / rows_of.one;
    const y = @as(f64, @floatFromInt(normal[1])) / rows_of.one;
    const z = 1 - @abs(x) - @abs(y);
    const v: @Vector(3, f64) = if (z >= 0) .{ x, y, z } else .{ std.math.copysign(1 - @abs(y), x), std.math.copysign(1 - @abs(x), y), z };
    return v / @as(@Vector(3, f64), @splat(@sqrt(@reduce(.Add, v * v))));
}

/// The weight of each joint, in the order of the joints.
fn skinOf(row: []const u8) [4][2]u8 {
    var s: [4][2]u8 = undefined;
    for (&s, row[20..24], row[24..28]) |*x, j, w| x.* = .{ if (w == 0) 0 else j, w };
    std.mem.sort([2]u8, &s, {}, struct {
        fn less(_: void, a: [2]u8, b: [2]u8) bool {
            return std.mem.order(u8, &a, &b) == .lt;
        }
    }.less);
    return s;
}

fn alike(a: *const [3]Corner, b: *const [3]Corner, model: *const mesh.Model) bool {
    // Half a step for the rounding of both numbers, and one step for the coder. The three numbers of the direction
    // change by that, that and the sum, and its length is not below 1 / sqrt(3).
    const turn = @sqrt(3.0 * (1.5 * 1.5 + 0.5 * 0.5 + 2 * 2)) / @as(f64, @floatFromInt((@as(u32, 1) << (model.normal_bits - 1)) - 1));
    for (a, b) |x, y| {
        if (!std.mem.eql(i32, &x.at, &y.at)) return false;
        for ([2]usize{ 8, 10 }, [2]u5{ model.u_bits, model.v_bits }) |at, bits| {
            const far = @abs(@as(i32, get(u16, x.row, at)) - get(u16, y.row, at));
            if (far > 32768 / ((@as(u32, 1) << bits) - 1) + 1) return false;
        }
        const d = direction(x.row) - direction(y.row);
        if (@sqrt(@reduce(.Add, d * d)) > turn) return false;
        const p, const q = .{ rows_of.get(x.row), rows_of.get(y.row) };
        if (p.slot != q.slot or p.more != q.more or !std.mem.eql(u8, x.row[12..16], y.row[12..16])) return false;
        if (model.skinned and !std.meta.eql(skinOf(x.row), skinOf(y.row))) return false;
    }
    return true;
}

/// The blocks of the vertices, the skinned vertices and the indices.
pub const Blocks = [3][]const u8;

/// Each triangle of the source is there once, with its look, and there is no other one.
pub fn check(arena: std.mem.Allocator, source: Blocks, got: Blocks, models: []const mesh.Model) !void {
    var at: [2]usize = .{ 0, 0 };
    var index: usize = 0;
    for (models) |*m| {
        const pool: usize = @intFromBool(m.skinned);
        const size = @as(usize, m.vertices) * @as(usize, if (m.skinned) 28 else 20);
        const list = 4 * @as(usize, m.indices);
        const a = try trianglesOf(arena, source[pool][at[pool]..][0..size], source[2][index..][0..list], m);
        const b = try trianglesOf(arena, got[pool][at[pool]..][0..size], got[2][index..][0..list], m);
        at[pool] += size;
        index += list;
        try testing.expectEqual(a.len, b.len);
        if (!m.ordered) for ([2][][3]Corner{ a, b }) |x| std.mem.sort([3]Corner, x, {}, before);
        var k: usize = 0;
        while (k < a.len) {
            // Triangles at the same places can have another order.
            var end = k + 1;
            if (!m.ordered) while (end < a.len and !before({}, a[k], a[end])) : (end += 1) {};
            for (a[k..end], k..) |*x, i| {
                const other = for (b[i..end], i..) |*y, n| {
                    if (alike(x, y, m)) break n;
                } else return error.AnotherTriangle;
                std.mem.swap([3]Corner, &b[i], &b[other]);
            }
            k = end;
        }
    }
}

/// All three blocks after the coder.
pub fn through(arena: std.mem.Allocator, source: Blocks, z: *const mesh.Slices) !Blocks {
    var got: Blocks = undefined;
    for (&got, source, [_]mesh.Range{ z.vertices, z.skinned, z.indices }) |*g, s, r| {
        const out = try arena.alloc(u8, s.len);
        if (r.len > 0) try samples.decode(arena, z.bytes[r.at..][0..r.len], out) else try testing.expectEqual(0, s.len);
        g.* = out;
    }
    return got;
}

test "a mesh keeps its triangles and their look" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var prng: std.Random.DefaultPrng = .init(9);
    const random = prng.random();
    for (0..40) |round| {
        const source, const models = try samples.meshes(arena, random, round);
        const z = try pack.packMesh(arena, source[0], source[1], source[2], models);
        try check(arena, source, try through(arena, source, &z), models);
        _ = arena_state.reset(.retain_capacity);
    }
}

test "the smooth part of a mesh is small" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = try samples.ball(arena, 60, 40);
    const models = [_]mesh.Model{.{ .vertices = @intCast(source[0].len / 20), .indices = @intCast(source[2].len / 4), .grid = 2 }};
    const z = try pack.packMesh(arena, source[0], source[1], source[2], &models);
    try check(arena, source, try through(arena, source, &z), &models);
    const most = 5000;
    if (z.bytes.len > most) {
        std.debug.print("{d} bytes\n", .{z.bytes.len});
        return error.TooLarge;
    }
}

test "what the coder does not take is an error" {
    const gpa = testing.allocator;
    const row: [28]u8 = @splat(0);
    var list: [12]u8 = @splat(0);
    // Weights without the sum 255.
    try testing.expectError(error.Unfit, pack.packMesh(gpa, "", &row, &list, &.{.{ .vertices = 1, .indices = 3, .skinned = true }}));
    // Rows that no model has.
    try testing.expectError(error.Unfit, pack.packMesh(gpa, row[0..20], "", &list, &.{}));
    try testing.expectError(error.Unfit, pack.packMesh(gpa, row[0..20], "", &list, &.{.{ .vertices = 1, .indices = 4 }}));
    // A vertex that the model does not have.
    list[8] = 1;
    try testing.expectError(error.Unfit, pack.packMesh(gpa, row[0..20], "", &list, &.{.{ .vertices = 1, .indices = 3 }}));
}
