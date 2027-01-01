//! The error of the keys at the skin, measured apart from the encoder.
const std = @import("std");
const motion = @import("motion.zig");
const samples = @import("samples.zig");
const pack = @import("pack.zig");
const testing = std.testing;

const M = [3][4]f64;

fn get(comptime T: type, b: []const u8, at: usize) T {
    return std.mem.readInt(T, b[at..][0..@sizeOf(T)], .little);
}

/// The matrix of a turn x, y, z, w, a scale and a place.
fn matrix(q_in: [4]f64, s: f64, at: [3]f64) M {
    var sum: f64 = 0;
    for (q_in) |x| sum += x * x;
    var q = q_in;
    for (&q) |*x| x.* /= @sqrt(sum);
    const x, const y, const z, const w = q;
    return .{
        .{ s * (1 - 2 * (y * y + z * z)), s * 2 * (x * y - z * w), s * 2 * (x * z + y * w), at[0] },
        .{ s * 2 * (x * y + z * w), s * (1 - 2 * (x * x + z * z)), s * 2 * (y * z - x * w), at[1] },
        .{ s * 2 * (x * z - y * w), s * 2 * (y * z + x * w), s * (1 - 2 * (x * x + y * y)), at[2] },
    };
}
fn times(a: *const M, b: *const M) M {
    var r: M = undefined;
    for (&r, a) |*row, x| for (row, 0..) |*o, i| {
        o.* = x[0] * b[0][i] + x[1] * b[1][i] + x[2] * b[2][i] + if (i == 3) x[3] else 0;
    };
    return r;
}
fn apply(a: *const M, p: [3]f64) [3]f64 {
    var r: [3]f64 = undefined;
    for (&r, a) |*o, x| o.* = x[0] * p[0] + x[1] * p[1] + x[2] * p[2] + x[3];
    return r;
}

/// The matrices of the joints of one pose.
fn poseOf(arena: std.mem.Allocator, keys: []const u8, joints: []const u8, clip: *const motion.Clip) ![]M {
    const out = try arena.alloc(M, clip.joints);
    for (out, 0..) |*m, j| {
        const k = keys[16 * j ..][0..16];
        var q: [4]f64 = undefined;
        for (&q, 0..) |*x, i| x.* = get(i16, k, 2 * i);
        var at: [3]f64 = undefined;
        for (&at, 0..) |*x, i| x.* = @as(f64, get(i16, k, 8 + 2 * i)) / 32767 * clip.extent;
        m.* = matrix(q, @as(f64, get(u16, k, 14)) / 8192, at);
        const parent = get(u32, joints, 64 * (clip.first_joint + j) + 4);
        if (parent < j) m.* = times(&out[parent], m);
    }
    return out;
}

/// The largest way of a vertex between both keys, as a part of the extent of its model. The jump of a loop
/// must be 0.
pub fn worst(gpa: std.mem.Allocator, source: []const u8, got: []const u8, joints: []const u8, skinned: []const u8, models: []const motion.Model, clips: []const motion.Clip) !f64 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var most: f64 = 0;
    var at: usize = 0;
    for (clips) |*c| {
        const size = @as(usize, c.joints) * 16;
        if (c.loops and std.mem.eql(u8, source[at..][0..size], source[at + (c.samples - 1) * size ..][0..size])) {
            try testing.expectEqualSlices(u8, got[at..][0..size], got[at + (c.samples - 1) * size ..][0..size]);
        }
        for (0..c.samples) |_| {
            const a = try poseOf(arena, source[at..][0..size], joints, c);
            const b = try poseOf(arena, got[at..][0..size], joints, c);
            at += size;
            for (models) |*m| if (m.first_joint == c.first_joint) for (0..m.vertices) |v| {
                const row = skinned[28 * (m.first_vertex + v) ..][0..28];
                var p: [3]f64 = undefined;
                for (&p, 0..) |*x, i| x.* = @as(f64, get(i16, row, 2 * i)) / 32767 * m.extent;
                var d: [3]f64 = @splat(0);
                for (row[20..24], row[24..28]) |j, w| if (w > 0) {
                    const r = joints[64 * (c.first_joint + @as(usize, j)) ..][0..64];
                    var f: [8]f64 = undefined;
                    for (&f, 0..) |*x, i| x.* = @as(f32, @bitCast(get(u32, r, 8 + 4 * i)));
                    const local = apply(&matrix(.{ f[1], f[2], f[3], f[0] }, f[4], f[5..8].*), p);
                    for (&d, apply(&a[j], local), apply(&b[j], local)) |*x, y, z| x.* += (y - z) * @as(f64, w) / 255;
                };
                most = @max(most, @sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]) / m.extent);
            };
            _ = arena_state.reset(.retain_capacity);
        }
    }
    return most;
}

test "the skin stays where the clips put it, and a loop has no jump" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (0..6) |round| {
        const s = try samples.figure(arena, round);
        for (std.enums.values(motion.Effort)) |effort| {
            const slice = try pack.packMotion(arena, s.keys, s.joints, s.skinned, s.models, s.clips, effort);
            const got = try arena.alloc(u8, s.keys.len);
            try samples.decode(arena, slice, got);
            const e = try worst(testing.allocator, s.keys, got, s.joints, s.skinned, s.models, s.clips);
            // The rest of the bound is the rounding of the keys themselves.
            if (e > 1.2 / 4096.0) {
                std.debug.print("round {d}, {t}: 1/{d:.0} of the extent, {d} bytes\n", .{ round, effort, 1 / e, slice.len });
                return error.SkinMoves;
            }
        }
    }
}

test "what the coder does not take is an error" {
    const gpa = testing.allocator;
    const key: [16]u8 = @splat(1);
    const joint: [64]u8 = @splat(0);
    const clip: motion.Clip = .{ .samples = 1, .joints = 1, .first_joint = 0, .loops = false, .extent = 1 };
    // A key too many, a joint that is not there, and a clip without poses.
    try testing.expectError(error.Unfit, pack.packMotion(gpa, &(key ++ key), &joint, "", &.{}, &.{clip}, .quick));
    try testing.expectError(error.Unfit, pack.packMotion(gpa, &key, "", "", &.{}, &.{clip}, .quick));
    var none = clip;
    none.samples = 0;
    try testing.expectError(error.Unfit, pack.packMotion(gpa, "", &joint, "", &.{}, &.{none}, .quick));
}
