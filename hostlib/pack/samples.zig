//! One or more slices for each row of `pack.decoders`. `pack_test.zig` damages them, and
//! `tests/pack/wasm.mjs` decodes them on wasm and compares the bytes with the native ones.
const std = @import("std");
const pack = @import("pack.zig");
const picture_write = @import("picture_write.zig");
const mesh = @import("mesh.zig");
const rows_of = @import("row.zig");
const motion = @import("motion.zig");
const heights = @import("heights.zig");
const Allocator = std.mem.Allocator;

pub const Sample = struct {
    name: []const u8,
    slice: []const u8,
    /// The size after the decode.
    size: usize,
};

pub fn make(arena: Allocator) ![]Sample {
    var all: std.ArrayList(Sample) = .empty;
    try addBytes(arena, &all);
    try addPictures(arena, &all);
    try addPixels(arena, &all);
    try addMeshes(arena, &all);
    try addMotion(arena, &all);
    try addHeights(arena, &all);
    return all.items;
}

/// Decodes into `out` with scratch memory of exactly the needed size, all bytes 0xaa.
pub fn decode(gpa: Allocator, slice: []const u8, out: []u8) (pack.Error || Allocator.Error)!void {
    const scratch = try gpa.alignedAlloc(u8, pack.scratch_align, try pack.scratchFor(slice, out.len));
    defer gpa.free(scratch);
    @memset(scratch, 0xaa);
    try pack.decode(scratch, slice, out);
}

fn addBytes(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    // Rows of 20 bytes, as in a mesh: counters, slow curves and noise.
    const rows = try arena.alloc(u8, 6000);
    var prng: std.Random.DefaultPrng = .init(1);
    for (rows, 0..) |*b, i| b.* = switch (i % 20) {
        0 => @truncate(i / 20),
        1...7 => @truncate((i / 20) * (i % 20) >> 2),
        8 => prng.random().int(u8),
        else => @truncate(i / 500),
    };
    const contents = [_]struct { name: []const u8, bytes: []const u8 }{
        .{ .name = "bytes-rows", .bytes = rows },
        .{ .name = "bytes-text", .bytes = "a far match, a near match, a far match, aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" },
        .{ .name = "bytes-one", .bytes = "x" },
        .{ .name = "bytes-none", .bytes = "" },
    };
    for (contents) |c| try all.append(arena, .{ .name = c.name, .slice = try pack.packBytes(arena, c.bytes), .size = c.bytes.len });
}

/// Leaves before a sky, with alpha: a smooth ground, sharp edges, fine noise and a clear part.
pub fn leaves(arena: Allocator, width: u32, height: u32) ![]u8 {
    const out = try arena.alloc(u8, @as(usize, width) * height * 4);
    var prng: std.Random.DefaultPrng = .init(2);
    for (0..height) |y| for (0..width) |x| {
        const wave = (x * 5 + y * 3) % 64;
        const is_leaf = wave < 24 + y % 7;
        const noise = prng.random().uintLessThan(u8, 12);
        const texel: [4]u8 = if (y > height * 3 / 4 and !is_leaf)
            .{ 0, 0, 0, 0 }
        else if (is_leaf)
            .{ @truncate(150 + wave * 3), @truncate(40 + x * 60 / width + noise), 30, 255 }
        else
            .{ @truncate(90 + y * 80 / height), @truncate(140 + x * 40 / width), 210, 255 };
        out[4 * (y * width + x) ..][0..4].* = texel;
    };
    return out;
}

/// Bumps, as red and green of a normal map. Blue differs, and the role `normal` does not keep it.
pub fn bumps(arena: Allocator, width: u32, height: u32) ![]u8 {
    const out = try arena.alloc(u8, @as(usize, width) * height * 4);
    for (0..height) |y| for (0..width) |x| {
        const dx = @as(i32, @intCast(x % 32)) - 16;
        const dy = @as(i32, @intCast(y % 32)) - 16;
        const is_bump = dx * dx + dy * dy < 200;
        out[4 * (y * width + x) ..][0..4].* = .{ @intCast(128 + if (is_bump) dx * 6 else 0), @intCast(128 + if (is_bump) dy * 6 else 0), @truncate(x), 255 };
    };
    return out;
}

fn addPictures(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    // Two tiles, and sides that are no multiple of a block.
    const pictures = [_]struct { name: []const u8, width: u32, height: u32, levels: u32, role: picture_write.Role, effort: picture_write.Effort }{
        .{ .name = "picture-colour", .width = 270, .height = 37, .levels = 9, .role = .colour, .effort = .full },
        .{ .name = "picture-quick", .width = 64, .height = 64, .levels = 3, .role = .colour, .effort = .quick },
        .{ .name = "picture-normal", .width = 96, .height = 70, .levels = 7, .role = .normal, .effort = .full },
        .{ .name = "picture-mask", .width = 33, .height = 65, .levels = 1, .role = .mask, .effort = .full },
        .{ .name = "picture-one", .width = 1, .height = 1, .levels = 1, .role = .colour, .effort = .full },
    };
    for (pictures) |p| {
        const rgba = try (if (p.role == .normal) bumps(arena, p.width, p.height) else leaves(arena, p.width, p.height));
        const slice = try pack.packPicture(arena, rgba, p.width, p.height, p.levels, p.role, p.effort);
        try all.append(arena, .{ .name = p.name, .slice = slice, .size = sizeOf(p.width, p.height, p.levels) });
    }
}

/// Drawings: a few colours that repeat every 24 texels, a clear part, a slope with many colours, and noise.
pub fn drawing(arena: Allocator, width: u32, height: u32) ![]u8 {
    const out = try arena.alloc(u8, @as(usize, width) * height * 4);
    var prng: std.Random.DefaultPrng = .init(6);
    for (0..height) |y| for (0..width) |x| {
        const u = x % 24;
        const v = y % 24;
        out[4 * (y * width + x) ..][0..4].* = if (y > 80 and x > 60)
            .{ prng.random().int(u8), 7, prng.random().int(u8), 128 }
        else if (y > 60)
            .{ @truncate(x * 3), @truncate(x + y), @truncate(255 - y), 255 }
        else if (u * v % 7 == 3)
            .{ 20, @truncate(v * 9), 90, 255 }
        else if (u > v)
            .{ 240, 200, 30, 255 }
        else
            .{ 0, 0, 0, 0 };
    };
    return out;
}

fn addPixels(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    for ([_][3]u32{ .{ 100, 90, 7 }, .{ 24, 48, 1 }, .{ 1, 1, 1 } }, [_][]const u8{ "pixels-drawing", "pixels-sprite", "pixels-one" }) |p, name| {
        const slice = try pack.packPixels(arena, try drawing(arena, p[0], p[1]), p[0], p[1], @intCast(p[2]), true);
        try all.append(arena, .{ .name = name, .slice = slice, .size = sizeOf(p[0], p[1], p[2]) });
    }
}

/// The bytes of all levels.
fn sizeOf(width: u32, height: u32, levels: u32) usize {
    var size: usize = 0;
    for (0..levels) |l| size += @as(usize, @max(1, width >> @intCast(l))) * @max(1, height >> @intCast(l)) * 4;
    return size;
}

fn put(comptime T: type, row: []u8, at: usize, v: T) void {
    std.mem.writeInt(T, row[at..][0..@sizeOf(T)], v, .little);
}
fn snorm(x: f64) i16 {
    return @intFromFloat(@round(std.math.clamp(x, -1, 1) * 32767));
}

/// The rows of a pack: vertices, skinned vertices, indices.
pub const Blocks = [3][]const u8;

fn vertex(row: []u8, p: [3]f64, n: [3]f64, uv: [2]f64) void {
    for (p, 0..) |x, i| put(i16, row, 2 * i, snorm(x));
    const sum = @abs(n[0]) + @abs(n[1]) + @abs(n[2]);
    var o: [2]f64 = .{ n[0] / sum, n[1] / sum };
    if (n[2] < 0) o = .{ std.math.copysign(1 - @abs(o[1]), o[0]), std.math.copysign(1 - @abs(o[0]), o[1]) };
    var normal: [2]i32 = undefined;
    for (0..2) |i| {
        normal[i] = @intFromFloat(@round(std.math.clamp(o[i], -1, 1) * rows_of.one));
        put(u16, row, 8 + 2 * i, @intFromFloat(@round(std.math.clamp(uv[i], 0, 1) * 65535)));
    }
    put(u32, row, 12, 0x00ff_ffff);
    rows_of.put(row, .{ .normal = normal, .slot = 0, .more = 0xffff });
}

fn listed(arena: Allocator, tri: []const u32) ![]u8 {
    const out = try arena.alloc(u8, tri.len * 4);
    for (tri, 0..) |v, i| put(u32, out, 4 * i, v);
    return out;
}

/// A ball with smooth normals, a seam of the texture and poles.
pub fn ball(arena: Allocator, columns: u32, rows: u32) !Blocks {
    const v = try arena.alloc(u8, 20 * (columns + 1) * (rows + 1));
    var tri: std.ArrayList(u32) = .empty;
    for (0..rows + 1) |y| for (0..columns + 1) |x| {
        const u = @as(f64, @floatFromInt(x)) / @as(f64, @floatFromInt(columns));
        const w = @as(f64, @floatFromInt(y)) / @as(f64, @floatFromInt(rows));
        const a = 2 * std.math.pi * u;
        const b = std.math.pi * w;
        const n = [3]f64{ @cos(a) * @sin(b), @cos(b), @sin(a) * @sin(b) };
        const at: u32 = @intCast(y * (columns + 1) + x);
        vertex(v[20 * at ..][0..20], .{ n[0] * 0.9, n[1] * 0.9, n[2] * 0.9 }, n, .{ u, w });
        if (x < columns and y < rows) try tri.appendSlice(arena, &.{ at, at + 1, at + columns + 1, at + 1, at + columns + 2, at + columns + 1 });
    };
    return .{ v, "", try listed(arena, tri.items) };
}

/// Models of each sort: smooth, with hard edges, without order, with edges that more than two triangles
/// share, with vertices and triangles that nobody sees, and with a skin.
pub fn meshes(arena: Allocator, random: std.Random, round: usize) !struct { Blocks, []mesh.Model } {
    var rows: [2]std.ArrayList(u8) = .{ .empty, .empty };
    var tri: std.ArrayList(u8) = .empty;
    const models = try arena.alloc(mesh.Model, round % 5);
    for (models, 0..) |*m, i| {
        const pool: usize = @intFromBool((round + i) % 3 == 1);
        const stride: usize = if (pool == 1) 28 else 20;
        var list: std.ArrayList(u32) = .empty;
        const before = rows[pool].items.len;
        const shape = random.uintLessThan(u8, 4);
        if (shape < 2) {
            const b = try ball(arena, random.intRangeAtMost(u32, 3, 14), random.intRangeAtMost(u32, 2, 9));
            for (0..b[0].len / 20) |k| {
                const row = try rows[pool].addManyAsSlice(arena, stride);
                @memset(row, 0);
                @memcpy(row[0..20], b[0][20 * k ..][0..20]);
            }
            for (0..b[2].len / 12) |k| {
                // Some holes, some triangles twice, and some the other way round.
                const t = b[2][12 * k ..][0..12];
                const read = [3]u32{ std.mem.readInt(u32, t[0..4], .little), std.mem.readInt(u32, t[4..8], .little), std.mem.readInt(u32, t[8..12], .little) };
                const what = if (shape == 0) 9 else random.uintLessThan(u8, 12);
                if (what == 0) continue;
                try list.appendSlice(arena, &read);
                if (what == 1) try list.appendSlice(arena, &read);
                if (what == 2) try list.appendSlice(arena, &.{ read[0], read[2], read[1] });
            }
        } else {
            // Any triangles between places on a coarse grid.
            const n = random.intRangeAtMost(u32, 1, 60);
            for (0..n) |_| {
                const row = try rows[pool].addManyAsSlice(arena, stride);
                @memset(row, 0);
                var p: [3]f64 = undefined;
                for (&p) |*x| x.* = @as(f64, @floatFromInt(random.intRangeAtMost(i32, -2, 2))) / 2;
                vertex(row, p, .{ random.float(f64) - 0.5, random.float(f64) - 0.5, random.float(f64) - 0.5001 }, .{ random.float(f64), random.float(f64) });
                var parts = rows_of.get(row);
                parts.slot = random.uintLessThan(u16, 3);
                if (shape == 3) {
                    put(u32, row, 12, random.int(u32));
                    parts.more = random.int(u16);
                }
                rows_of.put(row, parts);
            }
            for (0..random.uintAtMost(usize, 3 * n)) |_| try list.append(arena, random.uintLessThan(u32, n));
            while (list.items.len % 3 != 0) _ = list.pop();
        }
        if (pool == 1) for (0..(rows[1].items.len - before) / 28) |k| {
            const row = rows[1].items[before + 28 * k ..][0..28];
            const w = random.uintAtMost(u8, 255);
            const third = random.uintAtMost(u8, 255 - w);
            row[20..28].* = .{ @intCast(k % 7), random.uintLessThan(u8, 9), @intCast(9 + k % 3), 12, 255 - w - third, w, third, 0 };
        };
        m.* = .{
            .vertices = @intCast((rows[pool].items.len - before) / stride),
            .indices = @intCast(list.items.len),
            .skinned = pool == 1,
            .ordered = random.uintLessThan(u8, 4) == 0,
            .grid = random.uintAtMost(u4, 4),
            .normal_bits = random.intRangeAtMost(u5, 6, 12),
            .u_bits = random.intRangeAtMost(u5, 6, 16),
            .v_bits = random.intRangeAtMost(u5, 6, 16),
            .aspect = random.intRangeAtMost(u32, 32, 2048),
        };
        try tri.appendSlice(arena, try listed(arena, list.items));
    }
    return .{ .{ rows[0].items, rows[1].items, tri.items }, models };
}

fn addMeshes(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    var prng: std.Random.DefaultPrng = .init(5);
    for ([_]usize{ 4, 9, 14 }) |round| {
        const source, const models = try meshes(arena, prng.random(), round);
        const z = try pack.packMesh(arena, source[0], source[1], source[2], models);
        for ([3]mesh.Range{ z.vertices, z.skinned, z.indices }, source, [3][]const u8{ "mesh-vertices", "mesh-skinned", "mesh-indices" }) |r, block, name| {
            if (r.len > 0) try all.append(arena, .{ .name = name, .slice = z.bytes[r.at..][0..r.len], .size = block.len });
        }
    }
}

pub const Figure = struct {
    keys: []const u8,
    joints: []const u8,
    skinned: []const u8,
    models: []const motion.Model,
    clips: []const motion.Clip,
};

/// An arm of five joints with a skin, and clips: one that loops, one with full turns, one with jumps and
/// scales, one of a single pose.
pub fn figure(arena: Allocator, round: usize) !Figure {
    const count = 5;
    var prng: std.Random.DefaultPrng = .init(round);
    const random = prng.random();
    const joints = try arena.alloc(u8, 64 * count);
    @memset(joints, 0);
    for (0..count) |j| {
        const row = joints[64 * j ..][0..64];
        put(u32, row, 4, if (j == 0) 0xffff_ffff else @intCast(if (j == 4) 1 else j - 1));
        for ([8]f32{ 1, 0, 0, 0, 1, 0, -0.4 * @as(f32, @floatFromInt(j)), 0 }, 0..) |x, i| put(u32, row, 8 + 4 * i, @bitCast(x));
    }
    const skinned = try arena.alloc(u8, 28 * 300);
    for (0..300) |i| {
        const row = skinned[28 * i ..][0..28];
        const p = [3]f64{ random.float(f64) * 0.2 - 0.1, random.float(f64), random.float(f64) * 0.2 - 0.1 };
        vertex(row, p, p, .{ 0, 0 });
        const j: u8 = @intFromFloat(p[1] * 4);
        const w = random.int(u8);
        // The last joint has no skin.
        row[20..28].* = .{ j, @min(j + 1, 3), 0, 0, w, 255 - w, 0, 0 };
    }
    const models = try arena.dupe(motion.Model, &.{.{ .first_vertex = 0, .vertices = 300, .first_joint = 0, .extent = 1.6 }});
    const clips = try arena.dupe(motion.Clip, &.{
        .{ .samples = 33, .joints = count, .first_joint = 0, .loops = true, .extent = 0.5 },
        .{ .samples = 50, .joints = count, .first_joint = 0, .loops = true, .extent = 0.5 },
        .{ .samples = @intCast(2 + 7 * round), .joints = count, .first_joint = 0, .loops = false, .extent = 0.7 },
        .{ .samples = 1, .joints = count, .first_joint = 0, .loops = false, .extent = 0.5 },
    });
    var keys: std.ArrayList(u8) = .empty;
    for (clips, 0..) |c, number| for (0..c.samples) |i| for (0..count) |j| {
        const last: f64 = @floatFromInt(@max(1, c.samples - 1));
        const t = 2 * std.math.pi * @as(f64, @floatFromInt(i % @max(1, c.samples - @intFromBool(c.loops)))) / last;
        const s = @as(f64, @floatFromInt(j)) + 1;
        const angle = switch (number) {
            0 => 0.4 * @sin(t + s) + 0.05 * @sin(3 * t),
            // A full turn has the other sign at its end.
            1 => if (j == 2) t / 2 else 0,
            else => if (random.uintLessThan(u8, 4) == 0) random.float(f64) * 3 else 0.2 * s,
        };
        const row = try keys.addManyAsSlice(arena, 16);
        const axis = [3]f64{ 0.6, 0, 0.8 };
        for (axis, 0..) |x, k| put(i16, row, 2 * k, snorm(x * @sin(angle)));
        put(i16, row, 6, snorm(@cos(angle)));
        const place = [3]f64{ if (number == 2 and j == 0) 0.3 * @sin(t) else 0, if (j == 0) 0 else 0.4, 0 };
        for (place, 0..) |x, k| put(i16, row, 8 + 2 * k, snorm(x / c.extent));
        put(u16, row, 14, if (number == 2 and i % 5 == 1) 9000 else 8192);
    };
    return .{ .keys = keys.items, .joints = joints, .skinned = skinned, .models = models, .clips = clips };
}

fn addMotion(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    const s = try figure(arena, 3);
    const slice = try pack.packMotion(arena, s.keys, s.joints, s.skinned, s.models, s.clips, .full);
    try all.append(arena, .{ .name = "motion", .slice = slice, .size = s.keys.len });
}

/// A world of 300 x 270 samples: smooth hills, a cliff, a terrace, noise, and a flat part.
pub fn land(arena: Allocator) !heights.Land {
    const width = 300;
    const height = 270;
    const texels = try arena.alloc(u16, width * height);
    const materials = try arena.alloc(u8, width * height);
    var prng: std.Random.DefaultPrng = .init(8);
    for (0..height) |z| for (0..width) |x| {
        const u = @as(f64, @floatFromInt(x));
        const v = @as(f64, @floatFromInt(z));
        const wave = 9000 + 4000 * @sin(u / 31) * @cos(v / 23) + 20 * u;
        const texel = if (x > 220) 20000 else if (z > 200) wave + 300 * prng.random().float(f64) else if (x + z < 90) wave / 2 else wave;
        texels[z * width + x] = @intFromFloat(texel);
        materials[z * width + x] = if (texel > 11000) 40 else @intCast((x / 9 + z / 14) % 3);
    };
    return .{ .width = width, .height = height, .texels = texels, .materials = materials, .low = -30, .scale = 0.01, .step = 4000, .spacing = 65536, .first_x = -4, .first_z = -5 };
}

fn addHeights(arena: Allocator, all: *std.ArrayList(Sample)) !void {
    const source = try land(arena);
    // The last block lies half outside of the world.
    for ([_]struct { u5, i32, i32, usize }{ .{ 0, -4, -4, 0 }, .{ 0, 0, 0, 6 }, .{ 1, -4, -4, 15 }, .{ 3, 0, 0, 0 } }) |b| {
        const slice = try heights.encode(arena, &source, b[0], b[1], b[2]);
        try all.append(arena, .{ .name = "heights", .slice = slice[2 * b[3] ..], .size = heights.cell_bytes });
        if (b[0] == 0) try all.append(arena, .{ .name = "table of heights", .slice = slice, .size = heights.table_bytes });
    }
}
