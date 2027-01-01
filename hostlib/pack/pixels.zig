//! Kind `pixels`: a picture without loss, for pixel art and drawings.
//!
//! Each texel is first compared with guesses: what came after the same neighbours before, which finds
//! repeated parts, and the neighbours themselves. A texel that no guess tells is one of the colours so far,
//! or a new one, told by the difference to its neighbours. The picture is one stream of `nibble.zig`.
//!
//! The body (little-endian): u16 width, u16 height, u8 levels, u8 flags (1: sRGB), the stream. It holds the
//! first level, and the decoder makes the others.
const std = @import("std");
const nibble = @import("nibble.zig");
const picture = @import("picture.zig");
const Bit = nibble.Bit;
const Num = nibble.Num;

pub const version = 1;
const head_bytes = 6;
const max_side = 8192;
const max_levels = 14;
const max_colours = 256;

/// The texel that came last after some neighbours, and how often it came in a row.
const Seen = extern struct { texel: u32, check: u16, hits: u16 };

const Model = struct {
    /// By the hits of the guess from many and from few neighbours.
    many: [8][8]Bit,
    few: [8][8]Bit,
    /// By the neighbour and by which of them are equal.
    near: [4][64]Bit,
    /// Whether the colour is new.
    new: [3]Bit,
    index: [max_colours]Bit,
    channel: [4]Num,
};
const Work = struct { model: Model, colours: [max_colours]u32 };

/// The places of each of the two tables of guesses, as a power of 2.
fn tableBits(texels: usize) u5 {
    return @intCast(std.math.clamp(std.math.log2_int_ceil(usize, @max(1, texels)) + 1, 6, 14));
}

fn roomFor(texels: usize) usize {
    return std.mem.alignForward(usize, @sizeOf(Work), 16) + (@as(usize, 2) << tableBits(texels)) * @sizeOf(Seen);
}

pub fn scratch(body: []const u8, _: usize) error{Damaged}!usize {
    const h = try Head.read(body);
    return roomFor(@as(usize, h.width) * h.height);
}

const Head = struct {
    width: u32,
    height: u32,
    levels: u8,
    srgb: bool,

    fn read(body: []const u8) error{Damaged}!Head {
        if (body.len < head_bytes) return error.Damaged;
        const h: Head = .{
            .width = std.mem.readInt(u16, body[0..2], .little),
            .height = std.mem.readInt(u16, body[2..4], .little),
            .levels = body[4],
            .srgb = body[5] == 1,
        };
        if (h.width == 0 or h.height == 0 or h.width > max_side or h.height > max_side) return error.Damaged;
        if (h.levels == 0 or h.levels > max_levels or body[5] > 1) return error.Damaged;
        return h;
    }
    fn bytes(h: Head) usize {
        var sum: usize = 0;
        for (0..h.levels) |l| sum += @as(usize, picture.side(h.width, l)) * picture.side(h.height, l) * 4;
        return sum;
    }
};

/// The size, the levels and whether the texels are sRGB, as `picture.Params` has them.
pub fn shapeOf(body: []const u8) error{Damaged}!picture.Params {
    const h = try Head.read(body);
    return .{ .width = h.width, .height = h.height, .levels = h.levels, .colour = h.srgb, .coded = @splat(false) };
}

/// The texels of the first level. The caller frees them.
pub fn first(gpa: std.mem.Allocator, body: []const u8) (std.mem.Allocator.Error || error{Damaged})![]u8 {
    const h = try Head.read(body);
    const count = @as(usize, h.width) * h.height;
    const memory = try gpa.alignedAlloc(u8, .@"16", roomFor(count));
    defer gpa.free(memory);
    const out = try gpa.alloc(u8, 4 * count);
    errdefer gpa.free(out);
    try read(memory, h, body, out);
    return out;
}

fn read(memory: []align(16) u8, h: Head, body: []const u8, out: []u8) error{Damaged}!void {
    var r: nibble.Reader = .init(body[head_bytes..]);
    try code(&r, memory, h.width, out);
    if (!r.atEnd()) return error.Damaged;
}

pub fn decode(memory: []align(16) u8, body: []const u8, out: []u8) error{Damaged}!void {
    const h = try Head.read(body);
    if (h.bytes() != out.len) return error.Damaged;
    try read(memory, h, body, out[0 .. @as(usize, h.width) * h.height * 4]);
    var above: usize = 0;
    for (1..h.levels) |l| {
        const w = picture.side(h.width, l - 1);
        const t = picture.side(h.height, l - 1);
        const from = out[above..][0 .. @as(usize, w) * t * 4];
        above += from.len;
        picture.halve(from, w, t, h.srgb, out[above..][0 .. @as(usize, picture.side(h.width, l)) * picture.side(h.height, l) * 4]);
    }
}

/// `rgba` has the texels of the first level. The caller frees the body.
pub fn encode(gpa: std.mem.Allocator, rgba: []const u8, width: u32, height: u32, levels: u8, srgb: bool) std.mem.Allocator.Error![]u8 {
    std.debug.assert(rgba.len == @as(usize, width) * height * 4 and width <= max_side and height <= max_side);
    const memory = try gpa.alignedAlloc(u8, .@"16", roomFor(rgba.len / 4));
    defer gpa.free(memory);
    const copy = try gpa.dupe(u8, rgba);
    defer gpa.free(copy);
    var w: nibble.Writer = .{ .gpa = gpa };
    code(&w, memory, width, copy) catch unreachable;
    const stream = try w.finish();
    defer gpa.free(stream);
    const body = try gpa.alloc(u8, head_bytes + stream.len);
    std.mem.writeInt(u16, body[0..2], @intCast(width), .little);
    std.mem.writeInt(u16, body[2..4], @intCast(height), .little);
    body[4] = levels;
    body[5] = @intFromBool(srgb);
    @memcpy(body[head_bytes..], stream);
    return body;
}

fn get(px: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, px[4 * at ..][0..4], .little);
}

/// Codes all of `px`, or fills it. `c` is a coder of `nibble.zig`, and a writer finds the texels in `px`.
fn code(c: anytype, memory: []align(16) u8, width: u32, px: []u8) error{Damaged}!void {
    const w: usize = width;
    const count = px.len / 4;
    const work: *Work = @ptrCast(memory.ptr);
    const m = &work.model;
    nibble.reset(m);
    const bits = tableBits(count);
    const from = std.mem.alignForward(usize, @sizeOf(Work), 16);
    const tables: []Seen = @alignCast(std.mem.bytesAsSlice(Seen, memory[from..][0 .. (@as(usize, 2) << bits) * @sizeOf(Seen)]));
    @memset(tables, .{ .texel = 0, .check = 0, .hits = 0 });
    const table = [2][]Seen{ tables[0 .. tables.len / 2], tables[tables.len / 2 ..] };
    // A writer needs a fast answer to where a colour is, a reader only the list.
    var known: usize = 0;
    var last_new: usize = 1;

    for (0..count) |at| {
        const x = at % w;
        const up = at >= w;
        // The neighbours: left, above, above left, above right. Outside of the picture they are 0.
        const near = [4]u32{
            if (x > 0) get(px, at - 1) else 0,
            if (up) get(px, at - w) else 0,
            if (x > 0 and up) get(px, at - w - 1) else 0,
            if (x + 1 < w and up) get(px, at - w + 1) else 0,
        };
        const a, const b, const d, const e = near;
        const left2 = if (x > 1) get(px, at - 2) else 0;
        const above2 = if (at >= 2 * w) get(px, at - 2 * w) else 0;
        const few = mix(mix(mix(mix(1, a), b), d), e);
        var many = mix(mix(few, left2), above2);
        many = mix(many, if (x > 2) get(px, at - 3) else 0);
        many = mix(many, if (x + 2 < w and up) get(px, at - w + 2) else 0);
        many = mix(many, if (x > 1 and up) get(px, at - w - 2) else 0);
        const seen = [2]*Seen{ find(table[0], many, bits), find(table[1], few, bits) };

        const want = get(px, at);
        const equal: usize = @as(usize, @intFromBool(a == b)) | @as(usize, @intFromBool(a == d)) << 1 | @as(usize, @intFromBool(b == d)) << 2 |
            @as(usize, @intFromBool(b == e)) << 3 | @as(usize, @intFromBool(a == left2)) << 4 | @as(usize, @intFromBool(b == above2)) << 5;
        const got = found: {
            var tried: [6]u32 = undefined;
            var n: usize = 0;
            const hits = [2]usize{ classOf(seen[0].hits), classOf(seen[1].hits) };
            for (seen, 0..) |s, k| {
                if (s.hits == 0 or (n == 1 and tried[0] == s.texel)) continue;
                const chance = if (k == 0) &m.many[hits[0]][hits[1]] else &m.few[hits[1]][hits[0]];
                if (c.bit(chance, @intFromBool(want == s.texel)) == 1) break :found s.texel;
                tried[n] = s.texel;
                n += 1;
            }
            for (near, 0..) |v, k| {
                if (std.mem.findScalar(u32, tried[0..n], v) != null) continue;
                if (c.bit(&m.near[k][equal], @intFromBool(want == v)) == 1) break :found v;
                tried[n] = v;
                n += 1;
            }
            const place: usize = if (@TypeOf(c) == *nibble.Reader) 0 else place: {
                const i = std.mem.findScalar(u32, work.colours[0..known], want) orelse break :place known;
                var one: nibble.Price = .{ .learns = false };
                var other = one;
                _ = one.bit(&m.new[last_new], 0);
                _ = listed(&one, m, i);
                _ = other.bit(&m.new[last_new], 1);
                _ = byChannels(&other, m, a, b, d, want);
                break :place if (one.sum <= other.sum) i else known;
            };
            const is_new = known == 0 or c.bit(&m.new[last_new], @intFromBool(place == known)) == 1;
            last_new = @intFromBool(is_new);
            if (!is_new) {
                const i = listed(c, m, place);
                if (i >= known) return error.Damaged;
                break :found work.colours[i];
            }
            const v = byChannels(c, m, a, b, d, want);
            if (known < max_colours) {
                work.colours[known] = v;
                known += 1;
            }
            break :found v;
        };
        std.mem.writeInt(u32, px[4 * at ..][0..4], got, .little);
        for (seen, [2]u32{ many, few }) |s, h| {
            if (s.hits > 0 and s.texel == got) s.hits +|= 1 else s.* = .{ .texel = got, .check = @truncate(h), .hits = 1 };
        }
    }
}

fn listed(c: anytype, m: *Model, place: usize) usize {
    var s: usize = 1;
    for (0..8) |k| s = s << 1 | c.bit(&m.index[s], @truncate(place >> @intCast(7 - k)));
    return s - 256;
}

fn mix(h: u32, v: u32) u32 {
    const x = (h ^ v) *% 0x9E3779B1;
    return x ^ x >> 15;
}

/// The place for a neighbourhood. One of another neighbourhood becomes empty.
fn find(table: []Seen, h: u32, bits: u5) *Seen {
    const s = &table[h >> @intCast(32 - @as(u6, bits))];
    if (s.check != @as(u16, @truncate(h))) s.hits = 0;
    return s;
}

fn classOf(hits: u16) usize {
    return if (hits < 4) hits else if (hits < 8) 4 else if (hits < 32) 5 else if (hits < 256) 6 else 7;
}

/// A colour by its channels: alpha, green, and red and blue with the error of green.
fn byChannels(c: anytype, m: *Model, a: u32, b: u32, d: u32, want: u32) u32 {
    var got: u32 = 0;
    var green: i32 = 0;
    var size: u32 = 0;
    for ([4]u5{ 24, 8, 0, 16 }, &m.channel) |shift, *num| {
        const l: i32 = @intCast(a >> shift & 255);
        const t: i32 = @intCast(b >> shift & 255);
        const lt: i32 = @intCast(d >> shift & 255);
        const plain = std.math.clamp(l + t - lt, @min(l, t), @max(l, t));
        const guess = if (shift == 0 or shift == 16) std.math.clamp(plain + green, 0, 255) else plain;
        const spread = nibble.bitsOf(@max(l, t, lt) - @min(l, t, lt));
        const ctx = if (shift == 0 or shift == 16) size else spread;
        const v: i32 = @intCast(want >> shift & 255);
        const diff: i8 = @truncate(v - guess);
        const back: u8 = @truncate(@as(u32, @bitCast(guess +% nibble.num(c, num, ctx, diff))));
        if (shift == 8) green = @as(i32, back) - plain;
        if (shift == 8 or shift == 0) size = nibble.bitsOf(@as(i8, @truncate(@as(i32, back) - guess)));
        got |= @as(u32, back) << shift;
    }
    return got;
}
