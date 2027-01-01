//! The blocks of blocks.zig, read back by the rules of the specifications of BC7, BC5, ASTC and EAC.
const std = @import("std");
const b = @import("blocks.zig");
const testing = std.testing;

const Out = [16][4]u8;

const Get = struct {
    v: u128,
    fn take(g: *Get, n: u7) u32 {
        const r: u32 = @intCast(g.v & ((@as(u128, 1) << n) - 1));
        g.v >>= n;
        return r;
    }
};

fn between(x: u32, y: u32, w: u32) u8 {
    return @intCast((x * (64 - w) + y * w + 32) >> 6);
}

fn readBc7(x: b.Block) !Out {
    const w2 = [4]u32{ 0, 21, 43, 64 };
    const w3 = [8]u32{ 0, 9, 18, 27, 37, 46, 55, 64 };
    const w4 = [16]u32{ 0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64 };
    var g: Get = .{ .v = @bitCast(x) };
    const mode = @ctz(x[0]);
    _ = g.take(@intCast(mode + 1));
    var o: Out = @splat(.{ 0, 0, 0, 255 });
    switch (mode) {
        6 => {
            var e: [2][4]u32 = undefined;
            for (0..4) |c| for (&e) |*k| {
                k[c] = g.take(7) << 1;
            };
            for (&e) |*k| {
                const low = g.take(1);
                for (k) |*v| v.* |= low;
            }
            for (&o, 0..) |*t, i| {
                const w = w4[g.take(if (i == 0) 3 else 4)];
                for (t, e[0], e[1]) |*v, p, q| v.* = between(p, q, w);
            }
        },
        1 => {
            const part = g.take(6);
            var e: [4][3]u32 = undefined;
            for (0..3) |c| for (&e) |*k| {
                k[c] = g.take(6) << 1;
            };
            for (0..2) |half| {
                const low = g.take(1);
                for (e[2 * half ..][0..2]) |*k| for (k) |*v| {
                    v.* |= low;
                    v.* = v.* << 1 | v.* >> 6;
                };
            }
            for (&o, 0..) |*t, i| {
                const half: usize = b.bc7_parts[part] >> @intCast(i) & 1;
                const w = w3[g.take(if (i == 0 or i == b.bc7_anchors[part]) 2 else 3)];
                for (t[0..3], e[2 * half], e[2 * half + 1]) |*v, p, q| v.* = between(p, q, w);
            }
        },
        5 => {
            if (g.take(2) != 0) return error.Rotation;
            var e: [2][4]u32 = undefined;
            for (0..3) |c| for (&e) |*k| {
                const v = g.take(7);
                k[c] = v << 1 | v >> 6;
            };
            for (&e) |*k| k[3] = g.take(8);
            for (&o, 0..) |*t, i| {
                const w = w2[g.take(if (i == 0) 1 else 2)];
                for (0..3) |c| t[c] = between(e[0][c], e[1][c], w);
            }
            for (&o, 0..) |*t, i| t[3] = between(e[0][3], e[1][3], w2[g.take(if (i == 0) 1 else 2)]);
        },
        else => return error.Mode,
    }
    return o;
}

fn readBc4(x: [8]u8) [16]u8 {
    const v = std.mem.readInt(u64, &x, .little);
    const p: u32 = x[0];
    const q: u32 = x[1];
    var o: [16]u8 = undefined;
    for (&o, 0..) |*t, i| {
        const k: u32 = @intCast(v >> @intCast(16 + 3 * i) & 7);
        t.* = @intCast(if (k == 0) p else if (k == 1) q else if (p > q) (p * (8 - k) + q * (k - 1) + 3) / 7 else unreachable);
    }
    return o;
}

fn readEac(x: [8]u8) [16]u8 {
    const v = std.mem.readInt(u64, &x, .big);
    const base: i32 = @intCast(v >> 56);
    const factor: i32 = @intCast(v >> 52 & 15);
    const distances = b.eac_tables[@intCast(v >> 48 & 15)];
    var o: [16]u8 = undefined;
    for (0..16) |i| {
        const d = distances[@intCast(v >> @intCast(45 - 3 * i) & 7)];
        const r = std.math.clamp(base * 8 + 4 + d * factor * 8, 0, 2047);
        o[i % 4 * 4 + i / 4] = @intCast(@divFloor(r * 255 + 1023, 2047));
    }
    return o;
}

fn readTrits(comptime bits: u5, g: *Get, out: []u32) void {
    var i: usize = 0;
    while (i < out.len) : (i += 5) {
        const group = out[i..@min(i + 5, out.len)];
        var shared: u32 = 0;
        for (group, b.trit_bits[0..group.len]) |*v, t| {
            v.* = g.take(bits);
            shared |= g.take(t[1]) << t[0];
        }
        const trits = b.tritsOf(shared);
        for (group, trits[0..group.len]) |*v, t| v.* = b.Trits(bits).value[v.* | t << bits];
    }
}

fn readAstc(x: b.Block) !Out {
    var g: Get = .{ .v = @bitCast(x) };
    var top: Get = .{ .v = @bitReverse(@as(u128, @bitCast(x))) };
    const mode = g.take(11);
    const parts = g.take(2) + 1;
    var ends: [2][2][4]u32 = @splat(@splat(@splat(255)));
    var bits: u16 = 0;
    if (parts == 2) {
        bits = b.astcPart(g.take(10));
        if (g.take(2) != 0 or g.take(4) != b.astc_rgb or mode != b.astc_5_places) return error.Kind;
        for (&ends) |*half| for (0..3) |c| for (half) |*e| {
            const v = g.take(5);
            e[c] = v << 3 | v >> 2;
        };
    } else {
        const channels: usize = if (g.take(4) == b.astc_rgba) 4 else 3;
        var v: [8]u32 = undefined;
        if (mode == b.astc_4_places_twice) readTrits(4, &g, v[0 .. 2 * channels]) else readTrits(6, &g, v[0 .. 2 * channels]);
        for (0..channels) |c| for (0..2) |k| {
            ends[0][k][c] = v[2 * c + k];
        };
    }
    var w: [16][2]u32 = undefined;
    for (&w, 0..) |*t, i| {
        switch (mode) {
            b.astc_16_places => {
                const k = top.take(4);
                t[0] = k << 2 | k >> 2;
            },
            b.astc_8_places => {
                const k = top.take(3);
                t[0] = k << 3 | k;
            },
            b.astc_5_places => {
                if (i % 3 == 0) {
                    const q = b.quintsOf(top.take(if (i == 15) 3 else 7));
                    for (q, 0..) |k, j| if (i + j < 16) {
                        w[i + j][0] = ([5]u32{ 0, 16, 32, 47, 63 })[k];
                    };
                }
            },
            b.astc_4_places_twice => for (t) |*k| {
                const v = top.take(2);
                k.* = v << 4 | v << 2 | v;
            },
            else => return error.Mode,
        }
        if (mode != b.astc_4_places_twice) t[1] = t[0];
    }
    if (mode == b.astc_4_places_twice and @as(u128, @bitCast(x)) >> 62 & 3 != 3) return error.Plane;
    var o: Out = undefined;
    for (&o, w, 0..) |*t, weights, i| {
        const e = &ends[bits >> @intCast(i) & 1];
        var sum: [2]u32 = .{ 0, 0 };
        for (0..2) |k| for (e[k][0..3]) |v| {
            sum[k] += v;
        };
        if (sum[1] < sum[0]) return error.BlueOrder;
        for (t, 0..) |*v, c| {
            var k = weights[if (c == 3) 1 else 0];
            if (k > 32) k += 1;
            v.* = @intCast((e[0][c] * 257 * (64 - k) + e[1][c] * 257 * k + 32) >> 14);
        }
    }
    return o;
}

fn read(format: b.Format, x: b.Block) !Out {
    return switch (format) {
        .bc7 => readBc7(x),
        .astc => readAstc(x),
        .bc5, .eac_rg11 => {
            const r = if (format == .bc5) readBc4(x[0..8].*) else readEac(x[0..8].*);
            const g = if (format == .bc5) readBc4(x[8..16].*) else readEac(x[8..16].*);
            var o: Out = undefined;
            for (&o, r, g) |*t, u, v| t.* = .{ u, v, 0, 255 };
            return o;
        },
    };
}

fn hasTwoChannels(format: b.Format) bool {
    return format == .bc5 or format == .eac_rg11;
}

fn texelsOf(px: *const Out) b.Texels {
    var t: b.Texels = undefined;
    for (&t, 0..) |*v, c| {
        var x: [16]f32 = undefined;
        for (&x, px) |*to, p| to.* = @floatFromInt(p[c]);
        v.* = x;
    }
    return t;
}

/// The mean squared error of a texel of a block, summed over its channels.
fn errorOf(format: b.Format, px: *const Out) !f64 {
    const got = try read(format, b.encode(format, &texelsOf(px)));
    var sum: f64 = 0;
    for (px, got) |p, q| for (0..if (hasTwoChannels(format)) @as(usize, 2) else 4) |c| {
        const e = @as(f64, @floatFromInt(p[c])) - @as(f64, @floatFromInt(q[c]));
        sum += e * e;
    };
    return sum / 16;
}

fn fill(comptime texel: fn (x: usize, y: usize) [4]u8) Out {
    var o: Out = undefined;
    for (&o, 0..) |*t, i| t.* = texel(i % 4, i / 4);
    return o;
}

test "each kind of block keeps its texels" {
    const Case = struct { name: []const u8, px: Out, bc7: f64, astc: f64, bc5: f64, eac: f64 };
    const cases = [_]Case{
        .{ .name = "black", .px = @splat(.{ 0, 0, 0, 255 }), .bc7 = 3, .astc = 1, .bc5 = 0, .eac = 0 },
        .{ .name = "one colour", .px = @splat(.{ 200, 17, 90, 255 }), .bc7 = 3, .astc = 3, .bc5 = 0, .eac = 0 },
        .{ .name = "gradient", .px = fill(struct {
            fn f(x: usize, y: usize) [4]u8 {
                return .{ @intCast(20 + 12 * x), @intCast(40 + 9 * x + 9 * y), 130, 255 };
            }
        }.f), .bc7 = 20, .astc = 40, .bc5 = 10, .eac = 10 },
        .{ .name = "red stem on grass", .px = fill(struct {
            fn f(x: usize, y: usize) [4]u8 {
                return if (x == y or x == y + 1) .{ @intCast(170 + 10 * y), 30, 35, 255 } else .{ @intCast(50 + 5 * x), @intCast(110 + 12 * y), 40, 255 };
            }
        }.f), .bc7 = 40, .astc = 65, .bc5 = 60, .eac = 30 },
        .{ .name = "edge of a leaf", .px = fill(struct {
            fn f(x: usize, y: usize) [4]u8 {
                return .{ @intCast(60 + 6 * y), @intCast(120 + 20 * x), 40, if (x + y > 3) 255 else 0 };
            }
        }.f), .bc7 = 50, .astc = 55, .bc5 = 10, .eac = 3 },
        .{ .name = "clear", .px = @splat(.{ 0, 0, 0, 0 }), .bc7 = 1, .astc = 1, .bc5 = 0, .eac = 0 },
        .{ .name = "glass", .px = fill(struct {
            fn f(x: usize, y: usize) [4]u8 {
                return .{ 90, 140, @intCast(200 - 3 * x), @intCast(100 + 10 * y) };
            }
        }.f), .bc7 = 15, .astc = 20, .bc5 = 1, .eac = 0 },
    };
    // The bounds are just above what these methods reach. A block of one line has a larger error for the stem
    // and the leaf.
    var failed = false;
    for (cases) |c| for (std.enums.values(b.Format), [_]f64{ c.bc7, c.bc5, c.astc, c.eac }) |format, most| {
        const e = try errorOf(format, &c.px);
        if (e > most) {
            std.debug.print("{s} in {t}: {d:.1}, the most is {d}\n", .{ c.name, format, e, most });
            failed = true;
        }
    };
    if (failed) return error.LooksWorse;
}

test "blocks of any texels can be read, and the error is that of the encoder" {
    var prng: std.Random.DefaultPrng = .init(4);
    const random = prng.random();
    for (0..4000) |round| {
        // Few colours, near or far from each other, with and without alpha.
        var palette: [4][4]u8 = undefined;
        const reach = random.intRangeAtMost(u8, 1, 255);
        const base = random.uintAtMost(u8, 255 - reach);
        for (&palette) |*p| for (p, 0..) |*v, c| {
            v.* = if (c == 3 and round % 2 == 0) 255 else base + random.uintAtMost(u8, reach);
        };
        var px: Out = undefined;
        for (&px) |*t| {
            t.* = palette[random.uintLessThan(usize, 1 + round % 4)];
            if (round % 3 == 0) t[0] +|= random.uintAtMost(u8, 9);
        }
        for (std.enums.values(b.Format)) |format| {
            const e = try errorOf(format, &px);
            // The worst block that a line for all of it could leave.
            const spread: f64 = @floatFromInt(@as(u32, reach) + 9);
            try testing.expect(e <= 4 * spread * spread / 4 + 20);
        }
    }
}

const pack = @import("pack.zig");
const picture = @import("picture.zig");
const texture = @import("texture.zig");
const samples = @import("samples.zig");

const TestThread = struct {
    t: std.Thread,

    /// The number of threads that the tests started.
    var count: usize = 0;

    pub fn spawn(comptime T: type, comptime run: fn (*T) void, arg: *T) error{ThreadSpawn}!TestThread {
        count += 1;
        return .{ .t = std.Thread.spawn(.{}, run, .{arg}) catch return error.ThreadSpawn };
    }
    pub fn join(t: TestThread) void {
        t.t.join();
    }
};

test "threads make the same blocks, and one damaged tile or a stop ends them all" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const running: std.atomic.Value(bool) = .init(false);
    const stopped: std.atomic.Value(bool) = .init(true);
    const shape: texture.Shape = .{ .width = 1024, .height = 516, .levels = 11 };
    const rgba = try samples.leaves(a, shape.width, shape.height);
    const slice = try pack.packPicture(a, rgba, shape.width, shape.height, shape.levels, .colour, .quick);
    const want = try texture.decode(texture.NoThread, a, slice, shape, .bc7, &running);
    TestThread.count = 0;
    const got = try texture.decode(TestThread, testing.allocator, slice, shape, .bc7, &running);
    defer testing.allocator.free(got);
    try testing.expectEqual(@as(usize, 2), TestThread.count);
    try testing.expectEqualSlices(u8, want, got);
    // A picture of 2 tiles needs no thread.
    const small: texture.Shape = .{ .width = 512, .height = 256, .levels = 1 };
    const two = try pack.packPicture(a, rgba[0 .. 512 * 256 * 4], small.width, small.height, small.levels, .colour, .quick);
    testing.allocator.free(try texture.decode(TestThread, testing.allocator, two, small, .bc7, &running));
    try testing.expectEqual(@as(usize, 2), TestThread.count);

    try testing.expectError(error.Stopped, texture.decode(TestThread, testing.allocator, slice, shape, .bc7, &stopped));
    // The last tile ends too early.
    const cut = try a.dupe(u8, slice);
    @memset(cut[cut.len - 40 ..], 0xff);
    try testing.expectError(error.Damaged, texture.decode(TestThread, testing.allocator, cut, shape, .bc7, &running));
}

test "a picture as blocks has the texels of the picture in each level" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const running: std.atomic.Value(bool) = .init(false);
    // One tile, tiles with narrow ones at the edges, a size with a last tile of one block, and no small levels.
    for ([_]texture.Shape{
        .{ .width = 64, .height = 32, .levels = 7 },
        .{ .width = 300, .height = 516, .levels = 10 },
        .{ .width = 260, .height = 20, .levels = 9 },
        .{ .width = 512, .height = 256, .levels = 2 },
        .{ .width = 4, .height = 4, .levels = 1 },
    }) |shape| for (std.enums.values(b.Format)) |format| {
        const rgba = if (hasTwoChannels(format)) try samples.bumps(a, shape.width, shape.height) else try samples.leaves(a, shape.width, shape.height);
        const slice = try pack.packPicture(a, rgba, shape.width, shape.height, shape.levels, if (hasTwoChannels(format)) .normal else .colour, .quick);
        const got = try texture.decode(TestThread, testing.allocator, slice, shape, format, &running);
        defer testing.allocator.free(got);
        var texels: usize = 0;
        for (0..shape.levels) |l| texels += @as(usize, picture.side(shape.width, l)) * picture.side(shape.height, l);
        const want = try a.alloc(u8, texels * 4);
        try samples.decode(a, slice, want);

        var level = want;
        var block: usize = 0;
        for (0..shape.levels) |l| {
            const w = picture.side(shape.width, l);
            const h = picture.side(shape.height, l);
            for (0..(h + 3) / 4) |by| for (0..(w + 3) / 4) |bx| {
                const px = try read(format, got[16 * block ..][0..16].*);
                block += 1;
                var sum: f64 = 0;
                for (0..4) |y| for (0..4) |x| {
                    const at = 4 * (@min(4 * by + y, h - 1) * @as(usize, w) + @min(4 * bx + x, w - 1));
                    // The two channels of a normal map, and the colour where a texel is not clear.
                    for (0..if (hasTwoChannels(format)) @as(usize, 2) else 4) |c| {
                        if (!hasTwoChannels(format) and c < 3 and level[at + 3] < 128) continue;
                        const e = @as(f64, @floatFromInt(level[at + c])) - @as(f64, @floatFromInt(px[4 * y + x][c]));
                        sum += e * e;
                    }
                };
                // A block of another place has an error of thousands.
                if (sum / 16 > 1500) {
                    std.debug.print("{t} {d}x{d}, level {d}, block {d},{d}: {d:.0}\n", .{ format, shape.width, shape.height, l, bx, by, sum / 16 });
                    return error.WrongBlock;
                }
            };
            level = level[@as(usize, w) * h * 4 ..];
        }
        try testing.expectEqual(got.len, 16 * block);
    };
}
