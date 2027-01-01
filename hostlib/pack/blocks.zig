//! 4 x 4 blocks of the GPU formats from texels: BC7, BC5, ASTC and EAC. Only +, -, *, /, rounding and comparison
//! of f32, so each host makes the same blocks. `platforms/web/www/packed.js` has the same methods as shaders.
//!
//! A block of one line stores two end colours and a place between them for each texel. Two materials in one
//! block, such as a red stem on green grass, do not lie on one line. Such a block gets two lines, and a
//! block with an alpha edge gets a line for the colour and one for alpha.
const std = @import("std");
const F = @Vector(16, f32);
const I = @Vector(16, i32);

/// The texels of a block by channel, 0 to 255.
pub const Texels = [4]F;
pub const Block = [16]u8;

pub const Format = enum { bc7, bc5, astc, eac_rg11 };

pub fn encode(format: Format, t: *const Texels) Block {
    const is_opaque = @reduce(.Min, t[3]) == 255;
    return switch (format) {
        .bc5 => bc4(t[0]) ++ bc4(t[1]),
        .eac_rg11 => eac(t[0]) ++ eac(t[1]),
        .bc7 => if (is_opaque) best(t, .{ bc7Line, bc7Parts }) else best(t, .{ bc7Line, bc7Alpha }),
        .astc => if (is_opaque) best(t, .{ astcLine, astcParts }) else best(t, .{ astcAlphaLine, astcAlpha }),
    };
}

/// A squared error for each texel below which a block of one line looks right.
const good_error = 18;

const Coded = struct { block: Block, err: f32 };

fn best(t: *const Texels, comptime ways: [2]fn (*const Texels) Coded) Block {
    const one = ways[0](t);
    if (one.err < 16 * good_error) return one.block;
    const two = ways[1](t);
    return if (two.err < one.err) two.block else one.block;
}

fn all(x: anytype) F {
    return @splat(x);
}

const Bits = struct {
    v: u128 = 0,
    at: u8 = 0,

    inline fn put(b: *Bits, x: u32, n: u8) void {
        b.v |= @as(u128, x) << @intCast(b.at);
        b.at += n;
    }
    fn block(b: Bits) Block {
        return @bitCast(std.mem.nativeToLittle(u128, b.v));
    }
};

// ---------------------------------------------------------------- lines

const Line = struct { a: [4]f32, b: [4]f32 };

/// The mean and the products of the differences to it of the channels `from` to `to` in the texels of `mask`.
/// The entries of `mask` are 0 or 1.
fn Spread(comptime from: usize, comptime to: usize) type {
    return struct {
        mean: [4]f32,
        d: [4]F,
        products: [4][4]f32,

        fn of(t: *const Texels, mask: F) @This() {
            var s: @This() = .{ .mean = @splat(0), .d = @splat(all(0)), .products = @splat(@splat(0)) };
            const count = @reduce(.Add, mask);
            for (from..to) |c| {
                s.mean[c] = @reduce(.Add, t[c] * mask) / count;
                s.d[c] = (t[c] - all(s.mean[c])) * mask;
            }
            for (from..to) |i| for (i..to) |j| {
                s.products[i][j] = @reduce(.Add, s.d[i] * s.d[j]);
                s.products[j][i] = s.products[i][j];
            };
            return s;
        }
        /// The direction in which the texels differ the most, after `rounds` steps of the power method. Null when
        /// they are equal.
        fn axis(s: *const @This(), rounds: usize) ?[4]f32 {
            var most = from;
            for (from + 1..to) |i| if (s.products[i][i] > s.products[most][most]) {
                most = i;
            };
            if (s.products[most][most] < 0.5) return null;
            var a = s.products[most];
            for (0..rounds) |_| {
                var next: [4]f32 = @splat(0);
                var top: f32 = 0;
                for (from..to) |i| {
                    for (from..to) |j| next[i] += s.products[i][j] * a[j];
                    top = @max(top, @abs(next[i]));
                }
                if (top == 0) break;
                for (from..to) |i| a[i] = next[i] / top;
            }
            return a;
        }
    };
}

/// The line through the texels of `mask` whose `steps` + 1 even places are nearest to them.
fn fit(t: *const Texels, comptime from: usize, comptime to: usize, mask: F, comptime steps: f32) Line {
    const s: Spread(from, to) = .of(t, mask);
    var l: Line = .{ .a = s.mean, .b = s.mean };
    const axis = s.axis(3) orelse return l;
    var len: f32 = 0;
    for (from..to) |i| len += axis[i] * axis[i];
    var p = all(0);
    for (from..to) |i| p += s.d[i] * all(axis[i] / len);
    // The mean is on the line, so the texels outside of `mask`, at 0, change neither end.
    const lo = @reduce(.Min, p);
    const hi = @reduce(.Max, p);
    for (from..to) |i| {
        l.a[i] = std.math.clamp(s.mean[i] + axis[i] * lo, 0, 255);
        l.b[i] = std.math.clamp(s.mean[i] + axis[i] * hi, 0, 255);
    }

    // The ends that fit best with the places that these ends give.
    const w = places(t, from, to, &l, steps) / all(steps);
    const v = all(1) - w;
    const aa = @reduce(.Add, v * v * mask);
    const ab = @reduce(.Add, v * w * mask);
    const bb = @reduce(.Add, w * w * mask);
    const det = aa * bb - ab * ab;
    if (det < 0.01) return l;
    for (from..to) |i| {
        const x = @reduce(.Add, v * t[i] * mask);
        const y = @reduce(.Add, w * t[i] * mask);
        l.a[i] = std.math.clamp((x * bb - y * ab) / det, 0, 255);
        l.b[i] = std.math.clamp((y * aa - x * ab) / det, 0, 255);
    }
    return l;
}

/// The nearest of `steps` + 1 even places on the line for each texel.
inline fn places(t: *const Texels, comptime from: usize, comptime to: usize, l: *const Line, comptime steps: f32) F {
    var len: f32 = 0;
    for (from..to) |i| len += (l.b[i] - l.a[i]) * (l.b[i] - l.a[i]);
    if (len < 0.01) return all(0);
    var p = all(0.5);
    for (from..to) |i| p += (t[i] - all(l.a[i])) * all((l.b[i] - l.a[i]) * steps / len);
    return @floor(@min(@max(p, all(0)), all(steps)));
}

/// The squared error of the texels of `mask` at these places.
inline fn errorAt(t: *const Texels, comptime from: usize, comptime to: usize, l: *const Line, place: F, comptime steps: f32, mask: F) f32 {
    var sum = all(0);
    for (from..to) |i| {
        const e = t[i] - all(l.a[i]) - place * all((l.b[i] - l.a[i]) / steps);
        sum += e * e;
    }
    return @reduce(.Add, sum * mask);
}

fn maskOf(bits: u16) F {
    const b: @Vector(16, bool) = @bitCast(bits);
    return @select(f32, b, all(1), all(0));
}

/// The part in two of `parts` that leaves the least error with a line in each half.
fn bestPart(t: *const Texels, parts: []const u16) usize {
    var least: f32 = std.math.floatMax(f32);
    var found: usize = 0;
    for (parts, 0..) |bits, k| {
        var err: f32 = 0;
        for ([_]u16{ bits, ~bits }) |half| {
            const s: Spread(0, 3) = .of(t, maskOf(half));
            const a = s.axis(1) orelse continue;
            // The spread along the axis is a'Pa / a'a. The rest is the error.
            var along: f32 = 0;
            var len: f32 = 0;
            for (0..3) |i| {
                err += s.products[i][i];
                len += a[i] * a[i];
                for (0..3) |j| along += a[i] * s.products[i][j] * a[j];
            }
            err -= along / len;
        }
        if (err < least) {
            least = err;
            found = k;
        }
    }
    return found;
}

// ---------------------------------------------------------------- BC7

const Ends7 = struct { q: [4]u32, low: u32, v: [4]f32 };

/// An end in 7 bits a channel, with the low bit for all four that is nearest.
fn ends7(e: [4]f32) Ends7 {
    var found: Ends7 = undefined;
    var least: f32 = std.math.floatMax(f32);
    for (0..2) |low| {
        const low_f: f32 = @floatFromInt(low);
        var x: Ends7 = .{ .q = undefined, .low = @intCast(low), .v = undefined };
        var err: f32 = 0;
        for (0..4) |i| {
            const q = std.math.clamp(@floor((e[i] - low_f) / 2 + 0.5), 0, 127);
            x.q[i] = @intFromFloat(q);
            x.v[i] = q * 2 + low_f;
            err += (x.v[i] - e[i]) * (x.v[i] - e[i]);
        }
        // An opaque block stays opaque.
        if (e[3] == 255 and low == 0) err += 1e6;
        if (err < least) {
            least = err;
            found = x;
        }
    }
    return found;
}

/// Mode 6: one line through red, green, blue and alpha with 16 places.
fn bc7Line(t: *const Texels) Coded {
    const l = fit(t, 0, 4, all(1), 15);
    var a = ends7(l.a);
    var b = ends7(l.b);
    const stored: Line = .{ .a = a.v, .b = b.v };
    const place = places(t, 0, 4, &stored, 15);
    const err = errorAt(t, 0, 4, &stored, place, 15, all(1));
    var index: I = @intFromFloat(place);
    // The first place has 3 bits, so its high bit must be 0.
    if (index[0] >= 8) {
        index = @as(I, @splat(15)) - index;
        std.mem.swap(Ends7, &a, &b);
    }
    var o: Bits = .{};
    o.put(1 << 6, 7);
    for (0..4) |c| {
        o.put(a.q[c], 7);
        o.put(b.q[c], 7);
    }
    o.put(a.low, 1);
    o.put(b.low, 1);
    for (@as([16]i32, index), 0..) |k, i| o.put(@intCast(k), if (i == 0) 3 else 4);
    return .{ .block = o.block(), .err = err };
}

/// Mode 1: two parts, each with a line of 8 places. Opaque.
fn bc7Parts(t: *const Texels) Coded {
    const part = bestPart(t, &bc7_parts);
    const bits = bc7_parts[part];
    const Six = struct { a: [3]u32, b: [3]u32, low: u32 };
    var ends: [2]Six = undefined;
    var index: I = @splat(0);
    var err: f32 = 0;
    for (0..2) |half| {
        const mask = maskOf(if (half == 1) bits else ~bits);
        const l = fit(t, 0, 3, mask, 7);
        var least: f32 = std.math.floatMax(f32);
        var stored: Line = undefined;
        // 6 bits a channel, and one low bit for both ends.
        for (0..2) |low| {
            const low_f: f32 = @floatFromInt(low);
            var x: Six = .{ .a = undefined, .b = undefined, .low = @intCast(low) };
            var v: Line = .{ .a = @splat(0), .b = @splat(0) };
            var off: f32 = 0;
            for (0..3) |c| for ([_]f32{ l.a[c], l.b[c] }, [_]*u32{ &x.a[c], &x.b[c] }, [_]*f32{ &v.a[c], &v.b[c] }) |want, q, got| {
                q.* = @intFromFloat(std.math.clamp(@floor((want * 127 / 255 - low_f) / 2 + 0.5), 0, 63));
                const seven = q.* * 2 + x.low;
                got.* = @floatFromInt(seven << 1 | seven >> 6);
                off += (got.* - want) * (got.* - want);
            };
            if (off < least) {
                least = off;
                ends[half] = x;
                stored = v;
            }
        }
        const place = places(t, 0, 3, &stored, 7);
        err += errorAt(t, 0, 3, &stored, place, 7, mask);
        var half_index: I = @intFromFloat(place);
        // One place of each part has 2 bits, so its high bit must be 0.
        const anchor: usize = if (half == 1) bc7_anchors[part] else 0;
        if (@as([16]i32, half_index)[anchor] >= 4) {
            half_index = @as(I, @splat(7)) - half_index;
            std.mem.swap([3]u32, &ends[half].a, &ends[half].b);
        }
        index = @select(i32, mask > all(0), half_index, index);
    }
    var o: Bits = .{};
    o.put(2, 2);
    o.put(@intCast(part), 6);
    for (0..3) |c| for (ends) |e| {
        o.put(e.a[c], 6);
        o.put(e.b[c], 6);
    };
    for (ends) |e| o.put(e.low, 1);
    const index_of: [16]i32 = index;
    for (index_of, 0..) |k, i| o.put(@intCast(k), if (i == 0 or i == bc7_anchors[part]) 2 else 3);
    return .{ .block = o.block(), .err = err };
}

/// Mode 5: a line of 4 places for the colour, and one for alpha.
fn bc7Alpha(t: *const Texels) Coded {
    const l = fit(t, 0, 3, all(1), 3);
    var a: [4]u32 = undefined;
    var b: [4]u32 = undefined;
    var stored: Line = undefined;
    for (0..3) |c| for ([_]f32{ l.a[c], l.b[c] }, [_]*u32{ &a[c], &b[c] }, [_]*f32{ &stored.a[c], &stored.b[c] }) |want, q, got| {
        q.* = @intFromFloat(@floor(want * 127 / 255 + 0.5));
        got.* = @floatFromInt(q.* << 1 | q.* >> 6);
    };
    stored.a[3] = @reduce(.Min, t[3]);
    stored.b[3] = @reduce(.Max, t[3]);
    a[3] = @intFromFloat(stored.a[3]);
    b[3] = @intFromFloat(stored.b[3]);
    const colour = places(t, 0, 3, &stored, 3);
    const alpha = places(t, 3, 4, &stored, 3);
    const err = errorAt(t, 0, 3, &stored, colour, 3, all(1)) + errorAt(t, 3, 4, &stored, alpha, 3, all(1));
    var index: [2]I = .{ @intFromFloat(colour), @intFromFloat(alpha) };
    // The first place of each line has 1 bit, so its high bit must be 0.
    if (index[0][0] >= 2) {
        index[0] = @as(I, @splat(3)) - index[0];
        for (0..3) |c| std.mem.swap(u32, &a[c], &b[c]);
    }
    if (index[1][0] >= 2) {
        index[1] = @as(I, @splat(3)) - index[1];
        std.mem.swap(u32, &a[3], &b[3]);
    }
    var o: Bits = .{};
    // The mode, and no exchange of a channel with alpha.
    o.put(1 << 5, 6);
    o.put(0, 2);
    for (0..4) |c| {
        const n: u8 = if (c == 3) 8 else 7;
        o.put(a[c], n);
        o.put(b[c], n);
    }
    for (index) |x| {
        const of: [16]i32 = x;
        for (of, 0..) |k, i| o.put(@intCast(k), if (i == 0) 1 else 2);
    }
    return .{ .block = o.block(), .err = err };
}

/// The 64 parts in two of the specification. Bit i is the half of texel i.
pub const bc7_parts = [64]u16{ 0xcccc, 0x8888, 0xeeee, 0xecc8, 0xc880, 0xfeec, 0xfec8, 0xec80, 0xc800, 0xffec, 0xfe80, 0xe800, 0xffe8, 0xff00, 0xfff0, 0xf000, 0xf710, 0x008e, 0x7100, 0x08ce, 0x008c, 0x7310, 0x3100, 0x8cce, 0x088c, 0x3110, 0x6666, 0x366c, 0x17e8, 0x0ff0, 0x718e, 0x399c, 0xaaaa, 0xf0f0, 0x5a5a, 0x33cc, 0x3c3c, 0x55aa, 0x9696, 0xa55a, 0x73ce, 0x13c8, 0x324c, 0x3bdc, 0x6996, 0xc33c, 0x9966, 0x0660, 0x0272, 0x04e4, 0x4e40, 0x2720, 0xc936, 0x936c, 0x39c6, 0x639c, 0x9336, 0x9cc6, 0x817e, 0xe718, 0xccf0, 0x0fcc, 0x7744, 0xee22 };
/// The texel of the second half whose place has one bit less.
pub const bc7_anchors = [64]u8{ 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 2, 8, 2, 2, 8, 8, 15, 2, 8, 2, 2, 8, 8, 2, 2, 15, 15, 6, 8, 2, 8, 15, 15, 2, 8, 2, 2, 2, 15, 15, 6, 6, 2, 6, 8, 15, 15, 2, 2, 15, 15, 15, 15, 15, 2, 2, 15 };

// ---------------------------------------------------------------- BC5

/// One channel: two ends and 8 places.
fn bc4(x: F) [8]u8 {
    const lo = @reduce(.Min, x);
    const hi = @reduce(.Max, x);
    var v: u64 = @as(u64, @intFromFloat(hi)) | @as(u64, @intFromFloat(lo)) << 8;
    if (hi > lo) {
        const place: [16]i32 = @as(I, @intFromFloat((all(hi) - x) * all(7 / (hi - lo)) + all(0.5)));
        for (place, 0..) |p, i| {
            // Code 0 is the first end and 1 the second. The codes 2 to 7 are the places between them.
            const code: u64 = switch (p) {
                0 => 0,
                7 => 1,
                else => @intCast(p + 1),
            };
            v |= code << @intCast(16 + 3 * i);
        }
    }
    return @bitCast(std.mem.nativeToLittle(u64, v));
}

// ---------------------------------------------------------------- EAC

/// The distances to the base of the 16 tables of the specification.
pub const eac_tables = [16][8]i8{
    .{ -3, -6, -9, -15, 2, 5, 8, 14 }, .{ -3, -7, -10, -13, 2, 6, 9, 12 }, .{ -2, -5, -8, -13, 1, 4, 7, 12 }, .{ -2, -4, -6, -13, 1, 3, 5, 12 },
    .{ -3, -6, -8, -12, 2, 5, 7, 11 }, .{ -3, -7, -9, -11, 2, 6, 8, 10 },  .{ -4, -7, -8, -11, 3, 6, 7, 10 }, .{ -3, -5, -8, -11, 2, 4, 7, 10 },
    .{ -2, -6, -8, -10, 1, 5, 7, 9 },  .{ -2, -5, -8, -10, 1, 4, 7, 9 },   .{ -2, -4, -8, -10, 1, 3, 7, 9 },  .{ -2, -5, -7, -10, 1, 4, 6, 9 },
    .{ -3, -4, -7, -10, 2, 3, 6, 9 },  .{ -1, -2, -3, -10, 0, 1, 2, 9 },   .{ -4, -6, -8, -9, 3, 5, 7, 8 },   .{ -3, -5, -7, -9, 2, 4, 6, 8 },
};
/// The tables that `eac` tries. The others gain 0.5 to 1 dB together, and each costs the same time.
const eac_tried = [_]u4{ 15, 11, 2, 0, 13 };

/// One channel: a base, a factor and the nearest of 8 distances for each texel.
fn eac(x: F) [8]u8 {
    // The decoder gives numbers up to 2047.
    const want = x * all(2047.0 / 255.0);
    const lo = @reduce(.Min, want);
    const hi = @reduce(.Max, want);
    var found: u64 = 0;
    var least: f32 = std.math.floatMax(f32);
    inline for (eac_tried) |table| {
        const distances = &eac_tables[table];
        const span: f32 = @floatFromInt(@as(i32, distances[7]) - distances[3]);
        const factor = std.math.clamp(@ceil((hi - lo) / 8 / span - 0.1), 1, 15);
        // The middle of each table is at -0.5.
        const base = std.math.clamp(@floor(((hi + lo) / 2 - 4 + 4 * factor) / 8 + 0.5), 0, 255);
        var errors = all(std.math.floatMax(f32));
        var codes: I = @splat(0);
        for (distances, 0..) |d, code| {
            const e = want - all(std.math.clamp(base * 8 + 4 + @as(f32, @floatFromInt(d)) * factor * 8, 0, 2047));
            const nearer = e * e < errors;
            errors = @select(f32, nearer, e * e, errors);
            codes = @select(i32, nearer, @as(I, @splat(@intCast(code))), codes);
        }
        const err = @reduce(.Add, errors);
        if (err < least) {
            least = err;
            found = @as(u64, @intFromFloat(base)) << 56 | @as(u64, @intFromFloat(factor)) << 52 | @as(u64, table) << 48;
            // The texels go down the columns.
            const of: [16]i32 = codes;
            for (0..16) |i| found |= @as(u64, @intCast(of[i % 4 * 4 + i / 4])) << @intCast(45 - 3 * i);
        }
    }
    return @bitCast(std.mem.nativeToBig(u64, found));
}

// ---------------------------------------------------------------- ASTC

/// Values of an end with `bits` bits and a trit: the code of the nearest one for each number, and the number
/// of a code (specification, 23.13).
pub fn Trits(comptime bits: u5) type {
    return struct {
        pub const count = 3 << bits;
        pub const value: [count]u8 = blk: {
            var v: [count]u8 = undefined;
            for (&v, 0..) |*x, code| {
                const trit: u32 = code >> bits;
                const low: u32 = code & ((1 << bits) - 1);
                const a: u32 = if (low & 1 == 1) 0x1ff else 0;
                const h: u32 = low >> 1;
                const spread: u32 = switch (bits) {
                    6 => h << 4 | h >> 4,
                    4 => h << 6 | h,
                    else => @compileError("no such range here"),
                };
                const factor: u32 = if (bits == 6) 5 else 22;
                x.* = @intCast((a & 0x80) | ((trit * factor + spread) ^ a) >> 2);
            }
            break :blk v;
        };
        const near: [256]u8 = blk: {
            @setEvalBranchQuota(200000);
            var n: [256]u8 = undefined;
            for (&n, 0..) |*c, want| {
                var least: u32 = 1000;
                for (value, 0..) |x, code| {
                    const d = if (x > want) x - want else want - x;
                    if (d < least) {
                        least = d;
                        c.* = @intCast(code);
                    }
                }
            }
            break :blk n;
        };

        /// Writes the codes `v`, in groups of 5 whose trits share 8 bits.
        fn put(o: *Bits, v: []const u8) void {
            var i: usize = 0;
            while (i < v.len) : (i += 5) {
                const group = v[i..@min(i + 5, v.len)];
                var together: usize = 0;
                var unit: usize = 1;
                for (group) |x| {
                    together += (x >> bits) * unit;
                    unit *= 3;
                }
                const coded: u32 = trits[together];
                for (group, trit_bits[0..group.len]) |x, b| {
                    o.put(x & ((1 << bits) - 1), bits);
                    o.put(coded >> b[0] & ((@as(u32, 1) << b[1]) - 1), b[1]);
                }
            }
        }
    };
}
/// The bits of the shared 8 that follow each value: the first one, and how many.
pub const trit_bits = [5][2]u5{ .{ 0, 2 }, .{ 2, 2 }, .{ 4, 1 }, .{ 5, 2 }, .{ 7, 1 } };

/// The 5 trits of 8 bits (ASTC specification, 23.12).
pub fn tritsOf(t: usize) [5]usize {
    const b = struct {
        fn b(v: usize, k: u4) usize {
            return v >> k & 1;
        }
    }.b;
    var c: usize = undefined;
    var r: [5]usize = undefined;
    if (t >> 2 & 7 == 7) {
        c = (t >> 5 & 7) << 2 | (t & 3);
        r[4] = 2;
        r[3] = 2;
    } else {
        c = t & 31;
        if (t >> 5 & 3 == 3) {
            r[4] = 2;
            r[3] = b(t, 7);
        } else {
            r[4] = b(t, 7);
            r[3] = t >> 5 & 3;
        }
    }
    if (c & 3 == 3) {
        r[2] = 2;
        r[1] = b(c, 4);
        r[0] = b(c, 3) << 1 | (b(c, 2) & (1 - b(c, 3)));
    } else if (c >> 2 & 3 == 3) {
        r[2] = 2;
        r[1] = 2;
        r[0] = c & 3;
    } else {
        r[2] = b(c, 4);
        r[1] = c >> 2 & 3;
        r[0] = b(c, 1) << 1 | (b(c, 0) & (1 - b(c, 1)));
    }
    return r;
}

/// 8 bits for 5 trits: the inverse of the table of the specification.
const trits: [243]u8 = blk: {
    @setEvalBranchQuota(200000);
    var out: [243]u8 = undefined;
    var i: usize = 256;
    while (i > 0) {
        i -= 1;
        const r = tritsOf(@intCast(i));
        out[r[0] + 3 * r[1] + 9 * r[2] + 27 * r[3] + 81 * r[4]] = @intCast(i);
    }
    break :blk out;
};

/// The code of the nearest value for each end, with the darker end first: another order tells the decoder that
/// blue is stored in another way.
fn astcEnds(comptime Q: type, comptime channels: usize, l: *const Line) struct { codes: [2 * channels]u8, stored: Line } {
    var e: [2][4]u8 = @splat(@splat(0));
    var v: [2][4]f32 = @splat(@splat(255));
    var sum: [2]f32 = .{ 0, 0 };
    for (0..channels) |c| for (0..2, [_]f32{ l.a[c], l.b[c] }) |k, want| {
        e[k][c] = Q.near[@intFromFloat(want + 0.5)];
        v[k][c] = @floatFromInt(Q.value[e[k][c]]);
        if (c < 3) sum[k] += v[k][c];
    };
    const first: usize = @intFromBool(sum[1] < sum[0]);
    var codes: [2 * channels]u8 = undefined;
    for (0..channels) |c| {
        codes[2 * c] = e[first][c];
        codes[2 * c + 1] = e[1 - first][c];
    }
    return .{ .codes = codes, .stored = .{ .a = v[first], .b = v[1 - first] } };
}

/// The places fill a block from its last bit down.
fn placesFromTop(bits: u128) u128 {
    return @bitReverse(bits);
}

/// Block modes of a grid of 4 x 4 places: bits 0, 1 and 4 with bit 9 are the range, bits 5 and 6 the height,
/// 7 and 8 the width, and bit 10 is set for two planes.
pub const astc_16_places = 0b010_0100_0010;
pub const astc_8_places = 0b000_0101_0011;
pub const astc_5_places = 0b000_0101_0010;
pub const astc_4_places_twice = 0b100_0100_0010;
/// The kinds of the ends: two colours, without and with alpha.
pub const astc_rgb = 8;
pub const astc_rgba = 12;

/// One line with 16 places. Opaque.
fn astcLine(t: *const Texels) Coded {
    return astcOneLine(t, 3, 15, astc_16_places, 4);
}
/// One line through colour and alpha with 8 places.
fn astcAlphaLine(t: *const Texels) Coded {
    return astcOneLine(t, 4, 7, astc_8_places, 3);
}
fn astcOneLine(t: *const Texels, comptime channels: usize, comptime steps: f32, mode: u32, comptime bits: u5) Coded {
    const l = fit(t, 0, channels, all(1), steps);
    const e = astcEnds(Trits(6), channels, &l);
    const place = places(t, 0, channels, &e.stored, steps);
    var o: Bits = .{};
    o.put(mode, 11);
    o.put(0, 2);
    o.put(if (channels == 4) astc_rgba else astc_rgb, 4);
    Trits(6).put(&o, &e.codes);
    const index: [16]i32 = @as(I, @intFromFloat(place));
    var w: Bits = .{};
    for (index) |k| w.put(@intCast(k), bits);
    o.v |= placesFromTop(w.v);
    return .{ .block = o.block(), .err = errorAt(t, 0, channels, &e.stored, place, steps, all(1)) };
}

/// A line of 4 places for the colour, and one for alpha.
fn astcAlpha(t: *const Texels) Coded {
    var l = fit(t, 0, 3, all(1), 3);
    l.a[3] = @reduce(.Min, t[3]);
    l.b[3] = @reduce(.Max, t[3]);
    const e = astcEnds(Trits(4), 4, &l);
    const colour = places(t, 0, 3, &e.stored, 3);
    const alpha = places(t, 3, 4, &e.stored, 3);
    var o: Bits = .{};
    o.put(astc_4_places_twice, 11);
    o.put(0, 2);
    o.put(astc_rgba, 4);
    Trits(4).put(&o, &e.codes);
    const c_index: [16]i32 = @as(I, @intFromFloat(colour));
    const a_index: [16]i32 = @as(I, @intFromFloat(alpha));
    var w: Bits = .{};
    for (c_index, a_index) |c, a| {
        w.put(@intCast(c), 2);
        w.put(@intCast(a), 2);
    }
    // Below the places: the second plane is for channel 3.
    o.v |= placesFromTop(w.v) | @as(u128, 3) << (128 - 64 - 2);
    return .{ .block = o.block(), .err = errorAt(t, 0, 3, &e.stored, colour, 3, all(1)) + errorAt(t, 3, 4, &e.stored, alpha, 3, all(1)) };
}

/// Two parts, each with a line of 5 places and ends of 5 bits. Opaque.
fn astcParts(t: *const Texels) Coded {
    const part = bestPart(t, &astc_parts.bits);
    const bits = astc_parts.bits[part];
    var ends: [2][2][3]u32 = undefined;
    var index: I = @splat(0);
    var err: f32 = 0;
    for (0..2) |half| {
        const mask = maskOf(if (half == 1) bits else ~bits);
        const l = fit(t, 0, 3, mask, 4);
        var v: [2][4]f32 = @splat(@splat(0));
        var sum: [2]f32 = .{ 0, 0 };
        for (0..2, [_][4]f32{ l.a, l.b }) |k, want| for (0..3) |c| {
            const five: u32 = @intFromFloat(@floor(want[c] * 31 / 255 + 0.5));
            ends[half][k][c] = five;
            v[k][c] = @floatFromInt(five << 3 | five >> 2);
            sum[k] += v[k][c];
        };
        if (sum[1] < sum[0]) {
            std.mem.swap([3]u32, &ends[half][0], &ends[half][1]);
            std.mem.swap([4]f32, &v[0], &v[1]);
        }
        const stored: Line = .{ .a = v[0], .b = v[1] };
        const place = places(t, 0, 3, &stored, 4);
        err += errorAt(t, 0, 3, &stored, place, 4, mask);
        index = @select(i32, mask > all(0), @as(I, @intFromFloat(place)), index);
    }
    var o: Bits = .{};
    o.put(astc_5_places, 11);
    o.put(1, 2);
    o.put(astc_parts.number[part], 10);
    // Both parts have the same kind of ends.
    o.put(0, 2);
    o.put(astc_rgb, 4);
    for (ends) |e| for (0..3) |c| {
        o.put(e[0][c], 5);
        o.put(e[1][c], 5);
    };
    const of: [16]i32 = index;
    var w: Bits = .{};
    for (0..5) |g| w.put(quints[@intCast(of[3 * g] + 5 * of[3 * g + 1] + 25 * of[3 * g + 2])], 7);
    w.put(@intCast(of[15]), 3);
    o.v |= placesFromTop(w.v);
    return .{ .block = o.block(), .err = err };
}

/// The 3 quints of 7 bits (specification, 23.12).
pub fn quintsOf(q: usize) [3]usize {
    const b0 = q & 1;
    const b3 = q >> 3 & 1;
    const b4 = q >> 4 & 1;
    if (q >> 1 & 3 == 3 and q >> 5 & 3 == 0) return .{ 4, 4, b0 << 2 | (b4 & (1 - b0)) << 1 | (b3 & (1 - b0)) };
    var last = q >> 5 & 3;
    var c = q & 31;
    if (q >> 1 & 3 == 3) {
        last = 4;
        c = (q >> 3 & 3) << 3 | (~(q >> 5) & 3) << 1 | b0;
    }
    return if (c & 7 == 5) .{ c >> 3, 4, last } else .{ c & 7, c >> 3, last };
}
/// 7 bits for 3 quints.
const quints: [125]u8 = blk: {
    @setEvalBranchQuota(10000);
    var out: [125]u8 = undefined;
    var i: usize = 128;
    while (i > 0) {
        i -= 1;
        const q = quintsOf(i);
        out[q[0] + 5 * q[1] + 25 * q[2]] = @intCast(i);
    }
    break :blk out;
};

/// Part `number` of the 1024 parts in two for blocks of 4 x 4 (specification, 23.21). Bit i is the half of
/// texel i.
pub fn astcPart(number: u32) u16 {
    const seed = number + 1024;
    var h = seed;
    h ^= h >> 15;
    h -%= h << 17;
    h +%= h << 7;
    h +%= h << 4;
    h ^= h >> 5;
    h +%= h << 16;
    h ^= h >> 7;
    h ^= h >> 3;
    h ^= h << 6;
    h ^= h >> 17;
    var s: [4]u32 = undefined;
    const five_first = seed & 1 == 0;
    const other: u5 = if (seed & 2 != 0) 4 else 5;
    for (&s, 0..) |*x, i| {
        const v = h >> @intCast(4 * i) & 15;
        x.* = v * v >> if ((i % 2 == 0) == five_first) 5 else other;
    }
    var bits: u16 = 0;
    for (0..16) |i| {
        // A small block counts its texels twice.
        const x: u32 = @intCast(i % 4 * 2);
        const y: u32 = @intCast(i / 4 * 2);
        const u = (s[0] * x + s[1] * y + (h >> 14)) & 63;
        const v = (s[2] * x + s[3] * y + (h >> 10)) & 63;
        if (u < v) bits |= @as(u16, 1) << @intCast(i);
    }
    return bits;
}
/// The parts of ASTC that are nearest to those of BC7, each once.
const astc_parts = blk: {
    @setEvalBranchQuota(2000000);
    var parts: [1024]u16 = undefined;
    for (&parts, 0..) |*p, i| p.* = astcPart(i);
    var number: [64]u16 = undefined;
    var bits: [64]u16 = undefined;
    var count: usize = 0;
    for (bc7_parts) |want| {
        var least: u32 = 99;
        var found: usize = 0;
        for (parts, 0..) |p, i| {
            if (p == 0 or p == 0xffff) continue;
            const off = @popCount(p ^ want);
            const d = @min(off, 16 - off);
            if (d < least) {
                least = d;
                found = i;
            }
        }
        const p = parts[found];
        for (bits[0..count]) |b| {
            if (b == p or b == ~p) break;
        } else {
            number[count] = @intCast(found);
            bits[count] = p;
            count += 1;
        }
    }
    const Parts = struct { number: [count]u16, bits: [count]u16 };
    const kept: Parts = .{ .number = number[0..count].*, .bits = bits[0..count].* };
    break :blk kept;
};
