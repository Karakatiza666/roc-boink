//! The sheet of `core.TextRaster`: the boxes packed in rows, the distance field of an alpha picture
//! and the bytes of the wire. The algorithms are those of platforms/web/www/text.js.

const std = @import("std");

pub const max_side = 8192;
pub const max_pixels = 1 << 24;
const far: f64 = 1e20;

pub const Glyph = struct {
    /// The pixels of the box, one byte each, or four (straight alpha). Empty with no ink.
    pixels: []u8 = &.{},
    x: u32 = 0,
    y: u32 = 0,
    w: u32 = 0,
    h: u32 = 0,
    left: i32 = 0,
    top: i32 = 0,
    advance: f32 = 0,
};

/// Give each glyph with a box its place in rows, the highest first, with 1 pixel between two boxes.
/// The result is the size of the sheet, at least 1x1. `order` has room for every glyph.
pub fn pack(glyphs: []Glyph, order: []usize) [2]u32 {
    var n: usize = 0;
    var area: f64 = 0;
    var widest: u32 = 0;
    for (glyphs, 0..) |g, i| {
        if (g.w == 0) continue;
        order[n] = i;
        n += 1;
        area += @as(f64, @floatFromInt(g.w + 1)) * @as(f64, @floatFromInt(g.h + 1));
        widest = @max(widest, g.w);
    }
    std.mem.sort(usize, order[0..n], glyphs, higher);
    const limit = @max(widest, @as(u32, @intFromFloat(@ceil(@sqrt(area)))));
    var x: u32 = 0;
    var y: u32 = 0;
    var row: u32 = 0;
    var size = [2]u32{ 1, 1 };
    for (order[0..n]) |i| {
        const g = &glyphs[i];
        if (x + g.w > limit) {
            x = 0;
            y += row + 1;
            row = 0;
        }
        g.x = x;
        g.y = y;
        x += g.w + 1;
        row = @max(row, g.h);
        size = .{ @max(size[0], g.x + g.w), @max(size[1], g.y + g.h) };
    }
    return size;
}

fn higher(glyphs: []Glyph, a: usize, b: usize) bool {
    return glyphs[a].h > glyphs[b].h;
}

/// The 5 words of the sheet, then 7 for each glyph.
pub fn wire(gpa: std.mem.Allocator, size: [2]u32, ascent: f32, descent: f32, glyphs: []const Glyph) ![]u8 {
    const out = try gpa.alloc(u8, 4 * (5 + 7 * glyphs.len));
    var at: usize = 0;
    for ([_]u32{ size[0], size[1], @bitCast(ascent), @bitCast(descent), @intCast(glyphs.len) }) |w| put(out, &at, w);
    for (glyphs) |g| {
        for ([_]u32{ g.x, g.y, g.w, g.h }) |w| put(out, &at, w);
        for ([_]f32{ @floatFromInt(g.left), @floatFromInt(g.top), g.advance }) |v| put(out, &at, @bitCast(v));
    }
    return out;
}

fn put(out: []u8, at: *usize, word: u32) void {
    std.mem.writeInt(u32, out[at.*..][0..4], word, .little);
    at.* += 4;
}

/// The distance field of an alpha picture: 128 on the outline, more inside, 0 and 255 at `spread`
/// pixels from it. A pixel that the outline crosses has it at the place that its alpha gives. The
/// distances are those of Felzenszwalb and Huttenlocher.
pub fn field(gpa: std.mem.Allocator, alpha: []const u8, width: usize, height: usize, spread: f64, out: []u8) !void {
    const outside = try gpa.alloc(f64, alpha.len);
    defer gpa.free(outside);
    const inside = try gpa.alloc(f64, alpha.len);
    defer gpa.free(inside);
    for (alpha, outside, inside) |byte, *o, *i| {
        const a = @as(f64, @floatFromInt(byte)) / 255.0;
        o.* = if (byte == 255) 0 else if (byte == 0) far else square(@max(0, 0.5 - a));
        i.* = if (byte == 0) 0 else if (byte == 255) far else square(@max(0, a - 0.5));
    }
    const n = @max(width, height);
    const scratch = Scratch{ .line = try gpa.alloc(f64, n), .hull = try gpa.alloc(usize, n), .starts = try gpa.alloc(f64, n + 1) };
    defer {
        gpa.free(scratch.line);
        gpa.free(scratch.hull);
        gpa.free(scratch.starts);
    }
    for ([_][]f64{ outside, inside }) |grid| {
        for (0..width) |x| scratch.pass(grid, x, width, height);
        for (0..height) |y| scratch.pass(grid, y * width, 1, width);
    }
    for (out, outside, inside) |*v, o, i| v.* = @intFromFloat(std.math.clamp(@round(128 - 127 * (@sqrt(o) - @sqrt(i)) / spread), 0, 255));
}

fn square(v: f64) f64 {
    return v * v;
}

/// The parabolas of the lower hull of one line, and where each starts.
const Scratch = struct {
    line: []f64,
    hull: []usize,
    starts: []f64,

    /// Replace each value of a line of `grid` with the least `grid[q] + (distance to q)^2`.
    fn pass(s: Scratch, grid: []f64, first: usize, stride: usize, count: usize) void {
        for (0..count) |i| s.line[i] = grid[first + i * stride];
        var k: usize = 0;
        s.hull[0] = 0;
        s.starts[0] = -far;
        s.starts[1] = far;
        for (1..count) |q| {
            const qf: f64 = @floatFromInt(q);
            // `starts[0]` is below every crossing, so the loop stops there.
            const start = while (true) {
                const pf: f64 = @floatFromInt(s.hull[k]);
                const cross = (s.line[q] + qf * qf - s.line[s.hull[k]] - pf * pf) / (2 * qf - 2 * pf);
                if (cross > s.starts[k]) break cross;
                if (k == 0) break -far;
                k -= 1;
            };
            k += 1;
            s.hull[k] = q;
            s.starts[k] = start;
            s.starts[k + 1] = far;
        }
        var j: usize = 0;
        for (0..count) |q| {
            while (s.starts[j + 1] < @as(f64, @floatFromInt(q))) j += 1;
            const d = @as(f64, @floatFromInt(q)) - @as(f64, @floatFromInt(s.hull[j]));
            grid[first + q * stride] = d * d + s.line[s.hull[j]];
        }
    }
};

test "a field is 128 on the outline and falls over the spread" {
    var alpha: [9]u8 = @splat(0);
    alpha[4] = 255;
    var out: [9]u8 = undefined;
    try field(std.testing.allocator, &alpha, 9, 1, 4, &out);
    try std.testing.expectEqualSlices(u8, &.{ 1, 33, 65, 96, 160, 96, 65, 33, 1 }, &out);
}

test "glyphs are packed without overlap, the highest first" {
    var glyphs = [_]Glyph{ .{ .w = 4, .h = 2 }, .{}, .{ .w = 3, .h = 5 }, .{ .w = 5, .h = 1 } };
    var order: [4]usize = undefined;
    const size = pack(&glyphs, &order);
    try std.testing.expectEqual(0, glyphs[2].x + glyphs[2].y);
    for (glyphs, 0..) |a, i| {
        if (a.w == 0) continue;
        try std.testing.expect(a.x + a.w <= size[0] and a.y + a.h <= size[1]);
        for (glyphs[i + 1 ..]) |b| if (b.w > 0) try std.testing.expect(a.x + a.w < b.x or b.x + b.w < a.x or a.y + a.h < b.y or b.y + b.h < a.y);
    }
}
