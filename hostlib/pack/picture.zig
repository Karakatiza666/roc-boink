//! Kind `picture`: texels with loss, for colours, normals and masks.
//!
//! The picture is cut into tiles of 256 x 256, which a host can decode alone and in any order. A tile
//! has squares of 32, each with one to 16 blocks of a cosine transform. The levels of the blocks are
//! coded with rANS: 4 states take turns, one symbol for each coefficient. The chances are fixed for a
//! picture. Signs and the rest of large values are plain bits in a second stream.
//!
//! The body (little-endian):
//!
//!   u16 width, u16 height, u8 levels, u8 flags: 1 the planes are Y, Co, Cg, A, 2 own tables,
//!       and from 4 on the number of the default tables
//!   u8 coded channels, one bit each
//!   u8 for channels 0 to 3, two bits each: the channel whose texels it repeats, or itself
//!   for each channel: a u8 value for all texels, or when coded the u16 step in 1/8 and the u8 weight of
//!       the highest frequency in 1/16
//!   with own tables: u16 length, tables (`Tables.read`)
//!   for each tile: u32 length
//!   the tiles: u32 length of the words, words, plain bits
const std = @import("std");
const coder = @import("coder.zig");

pub const tile_side = 256;
pub const square = 32;
/// The state of rANS before the first symbol of the encoder.
pub const first_state = 1 << 16;
const max_side = 8192;
const max_levels = 14;

pub const Error = error{Damaged};

/// How the texels of a picture became planes.
pub const Params = struct {
    width: u32,
    height: u32,
    /// The mip levels that the texture has. The picture holds only the first one.
    levels: u32,
    /// The planes are Y, Co, Cg and A of the channels.
    colour: bool,
    coded: [4]bool,
    /// The channel whose texels each channel gets. Another one than itself only without `colour`.
    from: [4]u2 = .{ 0, 1, 2, 3 },
    /// The value of a channel that is not coded.
    value: [4]u8 = @splat(255),
    /// The distance of two levels at the lowest frequency, in 1/8.
    step: [4]u16 = @splat(8),
    /// The factor of `step` at the highest frequency, in 1/16. At least 16.
    weight: [4]u8 = @splat(16),

    pub fn tiles(p: Params) usize {
        return @as(usize, tilesIn(p.width)) * tilesIn(p.height);
    }
    /// The size of tile `i`.
    pub fn tileSize(p: Params, i: usize) struct { u32, u32 } {
        const x: u32 = @intCast(i % tilesIn(p.width));
        const y: u32 = @intCast(i / tilesIn(p.width));
        return .{ @min(tile_side, p.width - x * tile_side), @min(tile_side, p.height - y * tile_side) };
    }
    /// The bytes of all levels as RGBA8.
    pub fn bytes(p: Params) usize {
        var sum: usize = 0;
        for (0..p.levels) |l| sum += @as(usize, side(p.width, l)) * side(p.height, l) * 4;
        return sum;
    }
};
fn tilesIn(n: u32) u32 {
    return (n + tile_side - 1) / tile_side;
}
pub fn side(n: u32, level: usize) u32 {
    return @max(1, n >> @intCast(level));
}

// ---------------------------------------------------------------- order and contexts

fn makeScan(comptime n: usize) [n * n]u16 {
    @setEvalBranchQuota(100000);
    var s: [n * n]u16 = undefined;
    var i: usize = 0;
    for (0..2 * n - 1) |d| {
        for (0..n) |k| {
            const y = if (d % 2 == 0) d -% k else k;
            const x = d -% y;
            if (y < n and x < n) {
                s[i] = @intCast(y * n + x);
                i += 1;
            }
        }
    }
    return s;
}
const scan8 = makeScan(8);
const scan16 = makeScan(16);
const scan32 = makeScan(32);
pub fn scanOf(sz: u2) []const u16 {
    return switch (sz) {
        0 => &scan8,
        1 => &scan16,
        else => &scan32,
    };
}
pub const sum_class: [80]u8 = blk: {
    var t: [80]u8 = undefined;
    for (&t, 0..) |*x, i| x.* = switch (i) {
        0...5 => i,
        6, 7 => 6,
        8, 9 => 7,
        10...13 => 8,
        14...19 => 9,
        20...31 => 10,
        else => 11,
    };
    break :blk t;
};
pub inline fn posClass(d: usize, sz: u2) usize {
    // The diagonal of the same frequency in a block of 32.
    const e = (d << 2) >> sz;
    return switch (e) {
        0...2 => 0,
        3...5 => 1,
        6...9 => 2,
        10...15 => 3,
        16...23 => 4,
        24...31 => 5,
        32...43 => 6,
        else => 7,
    };
}
pub inline fn actClass(v: u32) usize {
    return if (v == 0) 0 else @min(5, 1 + (32 - @as(usize, @clz(v))) / 2);
}

/// Colour has a class for each plane. Other planes have two, because their channels are alike.
pub fn planeClass(p: *const Params, plane: usize) usize {
    return if (p.colour) plane else @min(plane, 1);
}

pub const lanes = 4;
pub const chance_bits = 11;
const M = 1 << chance_bits;
/// 0 to 13 are values, and the others are `escapes`.
pub const symbols = 18;
pub const Escape = struct { extra: u5, base: u16 };
pub const escapes = [4]Escape{ .{ .extra = 2, .base = 14 }, .{ .extra = 4, .base = 18 }, .{ .extra = 7, .base = 34 }, .{ .extra = 14, .base = 162 } };

/// The contexts: levels by plane class, `posClass` and `sum_class`, then the other symbols.
pub const last_ctx = 4 * 8 * 12;
pub const mean_ctx = last_ctx + 4 * 3 * 6;
pub const split_ctx = mean_ctx + 4 * 3;
pub const strength_ctx = split_ctx + 2;
pub const luma_ctx = strength_ctx + 1;
pub const contexts = luma_ctx + 2;
pub const max_tables = 48;

/// The chances of the symbols, and which contexts share them.
pub const Tables = struct {
    pub const Chances = [symbols]u16;

    count: usize,
    map: [contexts]u8,
    /// `map` for the levels, by the sum of the neighbours.
    by_sum: [4][8][80]u8,
    /// For each value of a state: symbol << 23 | chance << 11 | place in the range of the symbol.
    of: [max_tables][M]u32,

    /// Sets table `i`. The chances must add up to `M`.
    pub fn spread(t: *Tables, i: usize, chances: *const Chances) Error!void {
        var at: usize = 0;
        for (chances, 0..) |f, symbol| {
            if (f > M - at) return error.Damaged;
            for (t.of[i][at..][0..f], 0..) |*e, k| e.* = @as(u32, @intCast(symbol)) << 23 | @as(u32, f) << 11 | @as(u32, @intCast(k));
            at += f;
        }
        if (at != M) return error.Damaged;
    }
    /// To call after a change of `map`.
    pub fn ready(t: *Tables) void {
        for (&t.by_sum, 0..) |*a, pc| for (a, 0..) |*b, ps| for (b, 0..) |*x, sum| {
            x.* = t.map[(pc * 8 + ps) * 12 + sum_class[sum]];
        };
    }

    /// The reader and the writer (`c`) of the tables. The reader changes `map` and `chances`.
    pub fn code(c: anytype, count: *u32, map: *[contexts]u8, chances: *[max_tables]Chances) Error!void {
        const Bit = coder.Bit;
        const tree = struct {
            fn f(x: @TypeOf(c), bits: []Bit, comptime n: u5, v: u32) u32 {
                var m: u32 = 1;
                for (0..n) |i| m = m << 1 | x.sym(&bits[m], @truncate(v >> @intCast(n - 1 - i)));
                return m - (1 << n);
            }
        }.f;
        var number: [64]Bit = @splat(.{});
        count.* = tree(c, &number, 6, count.*);
        if (count.* == 0 or count.* > max_tables) return error.Damaged;
        // Neighbours in `map` often have the same table.
        var same: [2]Bit = @splat(.{});
        var last: u8 = 0;
        var was_same: usize = 0;
        for (map) |*m| {
            was_same = c.sym(&same[was_same], @intFromBool(m.* == last));
            m.* = if (was_same == 1) last else @truncate(tree(c, &number, 6, m.*));
            if (m.* >= count.*) return error.Damaged;
            last = m.*;
        }
        // The class of a chance is its number of bits.
        var class: [symbols][16]Bit = @splat(@splat(.{}));
        for (chances[0..count.*]) |*t| {
            var left: u32 = M;
            for (t, 0..) |*f, s| {
                if (s == symbols - 1) {
                    f.* = @intCast(left);
                    break;
                }
                const n = tree(c, &class[s], 4, 32 - @clz(@as(u32, f.*)));
                const v: u32 = if (n <= 1) n else @as(u32, 1) << @intCast(n - 1) | c.rawBits(f.* & ((@as(u32, 1) << @intCast(n - 1)) - 1), @intCast(n - 1));
                if (v > left) return error.Damaged;
                f.* = @intCast(v);
                left -= v;
            }
        }
    }

    pub fn read(t: *Tables, in: []const u8) Error!void {
        var r: BitReader = .{ .d = .init(in) };
        var n: u32 = 0;
        var chances: [max_tables]Chances = @splat(@splat(0));
        t.map = @splat(0);
        try code(&r, &n, &t.map, &chances);
        t.count = n;
        for (chances[0..n], 0..) |*c, i| try t.spread(i, c);
        t.ready();
    }
};
const BitReader = struct {
    d: coder.Decoder,
    fn sym(r: *BitReader, b: *coder.Bit, _: u1) u1 {
        return r.d.bit(b);
    }
    fn rawBits(r: *BitReader, _: u32, n: u5) u32 {
        return r.d.raw(n);
    }
};

/// Tables for pictures that are too small for their own: colour, normals, masks.
pub const default_tables = [_][]const u8{ @embedFile("tables/colour.bin"), @embedFile("tables/normal.bin"), @embedFile("tables/mask.bin") };

// ---------------------------------------------------------------- transform

fn makeT(comptime n: usize) [n][n]i32 {
    @setEvalBranchQuota(1000000);
    var t: [n][n]i32 = undefined;
    for (0..n) |k| for (0..n) |x| {
        const f = (if (k == 0) @sqrt(1.0 / @as(f64, n)) else @sqrt(2.0 / @as(f64, n))) * @cos(@as(f64, @floatFromInt((2 * x + 1) * k)) * std.math.pi / @as(f64, 2 * n));
        t[k][x] = @intFromFloat(@round(f * 16384));
    };
    return t;
}
const T8 = makeT(8);
const T16 = makeT(16);
const T32 = makeT(32);
pub fn basis(comptime n: usize) *const [n][n]i32 {
    return switch (n) {
        8 => &T8,
        16 => &T16,
        32 => &T32,
        else => unreachable,
    };
}

/// One direction of the transform. Only the first `rows` rows and `cols` columns of `in` are not zero.
/// `out` is transposed.
fn pass(comptime n: usize, in: *const [n * n]i32, out: *[n * n]i32, rows: usize, cols: usize, comptime shift: u5) void {
    const V = @Vector(8, i32);
    const T = basis(n);
    const round: V = @splat(@as(i32, 1) << (shift - 1));
    const sh: @Vector(8, u5) = @splat(shift);
    var c: usize = 0;
    while (c < n) : (c += 8) {
        if (c >= cols) {
            for (0..n) |x| {
                for (0..8) |j| out[(c + j) * n + x] = 0;
            }
            continue;
        }
        var res: [n]V = undefined;
        for (0..n / 2) |x| {
            var e: V = round;
            var o: V = @splat(0);
            var k: usize = 0;
            while (k < rows) : (k += 2) {
                e +%= @as(V, in[k * n + c ..][0..8].*) *% @as(V, @splat(T[k][x]));
                if (k + 1 < rows) o +%= @as(V, in[(k + 1) * n + c ..][0..8].*) *% @as(V, @splat(T[k + 1][x]));
            }
            res[x] = (e +% o) >> sh;
            res[n - 1 - x] = (e -% o) >> sh;
        }
        for (0..n) |x| {
            const r: [8]i32 = res[x];
            for (0..8) |j| out[(c + j) * n + x] = r[j];
        }
    }
}
/// The texels of the coefficients `co`, which are in 1/8 and in rows of one vertical frequency.
pub fn inverse(comptime n: usize, co: *const [n * n]i32, rows: usize, cols: usize, out: *[n * n]i32) void {
    var t: [n * n]i32 = undefined;
    // The first pass keeps 2 more bits, and both together divide by 8.
    pass(n, co, &t, rows, cols, 12);
    pass(n, &t, out, cols, n, 19);
}

/// The factor of a step at the frequencies `u` and `v`, in 1/16.
pub inline fn weightOf(p: *const Params, plane: usize, u: usize, v: usize, n: usize) u32 {
    const f = (u + v) * 32 / n; // 0 to 62
    return 16 + @as(u32, @intCast(f)) * (p.weight[plane] - 16) / 62;
}
/// The factor of a step for each strength of a square, in 1/16.
pub const strengths = [8]u32{ 10, 12, 14, 16, 19, 23, 27, 32 };
/// A level is rebuilt this much nearer to zero, in 1/16, where more of the values are.
pub const bias = 1;

/// The texels and the state of the prediction of one tile.
pub const Tile = struct {
    /// `tile_side` apart.
    px: [4][tile_side * tile_side]i16,
    /// For each 8 texels, with one row and column before the first: how large the levels of the block
    /// are, and its mean in 1/8.
    act: [4][34][34]u32,
    dc: [4][34][34]i32,

    pub fn start(t: *Tile) void {
        @memset(std.mem.asBytes(&t.act), 0);
        @memset(std.mem.asBytes(&t.dc), 0);
    }
    /// The mean that the blocks to the left and above predict. `bx` and `by` count 8 texels.
    pub fn meanOf(t: *const Tile, plane: usize, bx: usize, by: usize) i32 {
        const left = t.dc[plane][by + 1][bx];
        const above = t.dc[plane][by][bx + 1];
        if (bx == 0) return above;
        if (by == 0) return left;
        return @max(@min(left, above), @min(@max(left, above), left +% above -% t.dc[plane][by][bx]));
    }
    pub fn actOf(t: *const Tile, plane: usize, bx: usize, by: usize) usize {
        return actClass((t.act[plane][by + 1][bx] + t.act[plane][by][bx + 1] + 1) >> 1);
    }
    pub fn setBlock(t: *Tile, plane: usize, bx: usize, by: usize, sz: u2, act: u32, mean: i32) void {
        const k = @as(usize, 1) << sz;
        for (by + 1..by + 1 + k) |y| {
            @memset(t.act[plane][y][bx + 1 ..][0..k], act);
            @memset(t.dc[plane][y][bx + 1 ..][0..k], mean);
        }
    }
    pub fn store(t: *Tile, comptime n: usize, plane: usize, x: usize, y: usize, from: *const [n * n]i32) void {
        for (0..n) |j| {
            const row = t.px[plane][(y + j) * tile_side + x ..][0..n];
            for (row, from[j * n ..][0..n]) |*o, v| o.* = @truncate(v);
        }
    }
};
/// The step of a mean, in 1/8.
pub fn meanStep(p: *const Params, plane: usize) i32 {
    return @max(1, @as(i32, p.step[plane]) >> 4);
}

// ---------------------------------------------------------------- reader of a tile

fn Order(comptime n: usize, comptime sz: u2) type {
    return struct {
        // For each place of the scan: the index in the block, the index in the magnitudes, and `posClass`.
        const at: [n * n]u16 = blk: {
            @setEvalBranchQuota(10000);
            var r: [n * n]u16 = undefined;
            for (scanOf(sz), 0..) |p, i| r[i] = p;
            break :blk r;
        };
        const mag: [n * n]u16 = blk: {
            @setEvalBranchQuota(10000);
            var r: [n * n]u16 = undefined;
            for (scanOf(sz), 0..) |p, i| r[i] = p / n * (n + 2) + p % n;
            break :blk r;
        };
        const class: [n * n]u8 = blk: {
            @setEvalBranchQuota(100000);
            var r: [n * n]u8 = undefined;
            for (scanOf(sz), 0..) |p, i| r[i] = posClass(p / n + p % n, sz);
            break :blk r;
        };
    };
}

const Reader = struct {
    t: *const Tables,
    /// The states. The one of the next symbol is the first.
    s: [lanes]u32,
    words: []const u8,
    word_at: usize,
    bits: []const u8,
    bits_at: usize = 0,
    /// The next `have` plain bits, the first one lowest.
    buf: u64 = 0,
    have: u32 = 0,

    fn init(t: *const Tables, in: []const u8) Reader {
        const rest = in[@min(4, in.len)..];
        const len = if (in.len < 4) 0 else @min(std.mem.readInt(u32, in[0..4], .little), rest.len);
        var r: Reader = .{ .t = t, .s = undefined, .words = rest[0..len], .word_at = 0, .bits = rest[len..] };
        for (&r.s) |*x| {
            const lo: u32 = r.next();
            x.* = @as(u32, r.next()) << 16 | lo;
        }
        return r;
    }
    /// Makes the next state the first. An array literal over its own array would read what it wrote.
    inline fn rotate(r: *Reader) void {
        const first = r.s[0];
        r.s[0] = r.s[1];
        r.s[1] = r.s[2];
        r.s[2] = r.s[3];
        r.s[3] = first;
    }
    /// After the last word come zeros.
    inline fn peek(r: *const Reader) u16 {
        return if (r.word_at + 2 <= r.words.len) std.mem.readInt(u16, r.words[r.word_at..][0..2], .little) else 0;
    }
    inline fn next(r: *Reader) u16 {
        const word = r.peek();
        r.word_at += 2;
        return word;
    }
    /// The next symbol, from the first state. Without a branch, because half of the symbols take a word.
    inline fn step(r: *Reader, table: *const [M]u32) u32 {
        const e = table[r.s[0] & (M - 1)];
        const x = (e >> 11 & 0xfff) * (r.s[0] >> chance_bits) + (e & (M - 1));
        const word: u32 = r.peek();
        const takes = x < 1 << 16;
        r.s[0] = if (takes) x << 16 | word else x;
        r.word_at += 2 * @as(usize, @intFromBool(takes));
        r.rotate();
        return e >> 23;
    }
    /// At least 33 bits are in `buf` after this.
    inline fn refill(r: *Reader) void {
        if (r.have > 32) return;
        const w: u64 = if (r.bits_at + 4 <= r.bits.len) std.mem.readInt(u32, r.bits[r.bits_at..][0..4], .little) else r.tail();
        r.bits_at += 4;
        r.buf |= w << @intCast(r.have);
        r.have += 32;
    }
    fn tail(r: *const Reader) u32 {
        @branchHint(.cold);
        var v: u32 = 0;
        for (r.bits[@min(r.bits_at, r.bits.len)..], 0..) |b, i| v |= @as(u32, b) << @intCast(8 * i);
        return v;
    }
    inline fn plain(r: *Reader, n: u5) u32 {
        r.refill();
        const v: u32 = @truncate(r.buf & ((@as(u64, 1) << n) - 1));
        r.buf >>= n;
        r.have -= n;
        return v;
    }
    fn sym(r: *Reader, ctx: usize) u32 {
        return r.step(&r.t.of[r.t.map[ctx]]);
    }
    /// The value of a symbol.
    inline fn whole(r: *Reader, token: u32) u32 {
        if (token < 14) return token;
        const e = escapes[@min(token - 14, 3)];
        return e.base + r.plain(e.extra);
    }

    /// Whether the last symbol left each state where the encoder started it, and both streams at
    /// their ends. A wrong byte in the words almost always fails this.
    fn ended(r: *const Reader) bool {
        for (r.s) |x| if (x != first_state) return false;
        return r.word_at == r.words.len and (r.bits_at * 8 - r.have + 7) / 8 == r.bits.len;
    }

    /// The coefficients of a block without the mean, in 1/8. `rows` and `cols` hold all that are not zero,
    /// `act` is for the neighbours, and `mean` is the difference to the predicted one in steps.
    /// `q` has the step of each diagonal, in 1/128.
    fn block(r: *Reader, comptime sz: u2, pc: usize, act: usize, q: *const [63]u32, co: []i32) struct { rows: usize, cols: usize, act: u32, mean: i32 } {
        const n = @as(usize, 8) << sz;
        const O = Order(n, sz);
        // The sizes of the levels, with two more rows and columns, so that each has its 5 neighbours.
        const st = n + 2;
        const size: i32 = @intCast(r.whole(r.sym(mean_ctx + pc * 3 + sz)));
        const mean = if (size != 0 and r.plain(1) == 1) -size else size;
        // The place of the last coefficient: its number of bits, then the bits after the first one.
        const last_bits: u5 = @intCast(@min(r.sym(last_ctx + (pc * 3 + sz) * 6 + act), 10));
        const last: usize = if (last_bits <= 1) last_bits else @min((@as(u32, 1) << (last_bits - 1)) | r.plain(last_bits - 1), n * n - 1);
        @memset(co[0 .. n * n], 0);
        if (last == 0) return .{ .rows = 1, .cols = 1, .act = 0, .mean = mean };
        var mags: [34 * 34]u8 = undefined;
        @memset(mags[0 .. st * st], 0);
        const map = &r.t.by_sum[pc];
        var total: u32 = 0;
        var ys: u32 = 1;
        var xs: u32 = 1;
        var i = last;
        // A local copy, which no pointer can reach, stays in registers.
        var l = r.*;
        const tables = &r.t.of;
        while (i > 0) {
            l.refill();
            // Enough for 4 signs. An escape fills the buffer again.
            const group = @min(i, lanes);
            inline for (0..lanes) |g| {
                if (g == group) break;
                const p = mags[O.mag[i]..].ptr;
                const sum = @as(u32, p[1]) + p[2] + p[st] + p[st + 1] + p[2 * st];
                const table = &tables[map[O.class[i]][@min(sum, 79)]];
                const token = l.step(table);
                var a = token;
                if (token >= 14) {
                    @branchHint(.unlikely);
                    a = l.whole(token);
                    l.refill();
                }
                const nz: u32 = @intFromBool(token != 0);
                const neg: i32 = -@as(i32, @intCast(@as(u32, @truncate(l.buf)) & nz));
                l.buf >>= @intCast(nz);
                l.have -= nz;
                const at: usize = O.at[i];
                const y = at / n;
                const x = at % n;
                const mag = @as(i64, a * 16) - bias * @as(i32, @intCast(nz));
                const v: i32 = @truncate((mag * q[x + y] + 128) >> 8);
                co[at] = (v ^ neg) -% neg;
                ys |= nz << @intCast(y);
                xs |= nz << @intCast(x);
                const m: u8 = @intCast(@min(a, 15));
                p[0] = m;
                total += m;
                i -= 1;
            }
        }
        r.* = l;
        return .{ .rows = 32 - @clz(ys), .cols = 32 - @clz(xs), .act = (total * 4) >> (2 * @as(u5, sz)), .mean = mean };
    }
};

// ---------------------------------------------------------------- a picture

/// The head of a body, with its tables.
pub const Picture = struct {
    p: Params,
    /// The u32 length of each tile, then the tiles.
    lengths: []const u8,
    tiles: []const u8,

    /// Reads the head, and the tables into `tables`.
    pub fn open(in: []const u8, tables: *Tables) Error!Picture {
        var r: Bytes = .{ .in = in };
        var p: Params = undefined;
        p.width = try r.int(u16);
        p.height = try r.int(u16);
        p.levels = try r.int(u8);
        if (p.width == 0 or p.height == 0 or p.width > max_side or p.height > max_side) return error.Damaged;
        if (p.levels == 0 or p.levels > max_levels or @max(p.width, p.height) >> @intCast(p.levels - 1) == 0) return error.Damaged;
        const flags = try r.int(u8);
        p.colour = flags & 1 != 0;
        const coded = try r.int(u8);
        const from = try r.int(u8);
        p.value = @splat(255);
        p.step = @splat(8);
        p.weight = @splat(16);
        for (&p.coded, 0..) |*c, i| {
            c.* = coded >> @intCast(i) & 1 != 0;
            p.from[i] = @truncate(from >> @intCast(2 * i));
            if (c.*) {
                p.step[i] = try r.int(u16);
                p.weight[i] = try r.int(u8);
                if (p.step[i] == 0 or p.weight[i] < 16) return error.Damaged;
            } else p.value[i] = try r.int(u8);
        }
        if (p.colour and (from != 0b11_10_01_00 or !(p.coded[0] and p.coded[1] and p.coded[2]))) return error.Damaged;
        if (flags & 2 != 0) {
            try tables.read(try r.take(try r.int(u16)));
        } else {
            const number = flags >> 2;
            if (number >= default_tables.len) return error.Damaged;
            try tables.read(default_tables[number]);
        }
        const lengths = try r.take(4 * p.tiles());
        return .{ .p = p, .lengths = lengths, .tiles = in[r.at..] };
    }

    /// The bytes of tile `i`. Pass them to `decodeTile`.
    pub fn tile(s: *const Picture, i: usize) Error![]const u8 {
        var at: u64 = 0;
        for (0..i) |k| at += s.length(k);
        const len = s.length(i);
        if (at + len > s.tiles.len) return error.Damaged;
        return s.tiles[@intCast(at)..][0..len];
    }
    fn length(s: *const Picture, i: usize) u32 {
        return std.mem.readInt(u32, s.lengths[4 * i ..][0..4], .little);
    }
};
const Bytes = struct {
    in: []const u8,
    at: usize = 0,
    fn take(r: *Bytes, n: usize) Error![]const u8 {
        if (n > r.in.len - r.at) return error.Damaged;
        defer r.at += n;
        return r.in[r.at..][0..n];
    }
    fn int(r: *Bytes, comptime T: type) Error!T {
        return std.mem.readInt(T, (try r.take(@sizeOf(T)))[0..@sizeOf(T)], .little);
    }
};

/// The planes of a tile of `w` x `h` texels, into `t.px`. With an error `t.px` has some texels.
pub fn decodeTile(t: *Tile, p: *const Params, tables: *const Tables, in: []const u8, w: u32, h: u32) Error!void {
    var d: TileDecoder = .{ .t = t, .p = p, .r = .init(tables, in) };
    t.start();
    d.run(w, h);
    if (!d.r.ended()) return error.Damaged;
}

const TileDecoder = struct {
    t: *Tile,
    p: *const Params,
    r: Reader,
    strength: u3 = 0,
    /// The steps by strength, plane, size and diagonal, in 1/128. `made` has a bit for each strength.
    steps: [8][4][3][63]u32 = undefined,
    made: u8 = 0,

    fn run(d: *TileDecoder, w: u32, h: u32) void {
        var y: usize = 0;
        while (y < h) : (y += square) {
            var x: usize = 0;
            while (x < w) : (x += square) d.squareAt(x, y);
        }
    }
    fn squareAt(d: *TileDecoder, x: usize, y: usize) void {
        const r = &d.r;
        d.strength = @truncate(r.sym(strength_ctx));
        d.makeSteps();
        var from_luma: [4]i32 = @splat(0);
        if (d.p.colour) for (from_luma[1..3], 0..) |*f, i| {
            const v: i32 = @intCast(r.whole(r.sym(luma_ctx + i)));
            f.* = if (v & 1 == 1) -((v + 1) >> 1) else v >> 1;
        };
        if (r.sym(split_ctx) == 0) return d.block(2, x, y, &from_luma);
        for (0..4) |k| {
            const x16 = x + (k & 1) * 16;
            const y16 = y + (k >> 1) * 16;
            if (r.sym(split_ctx + 1) == 0) {
                d.block(1, x16, y16, &from_luma);
            } else for (0..4) |j| d.block(0, x16 + (j & 1) * 8, y16 + (j >> 1) * 8, &from_luma);
        }
    }
    fn makeSteps(d: *TileDecoder) void {
        const bit = @as(u8, 1) << d.strength;
        if (d.made & bit != 0) return;
        d.made |= bit;
        for (0..4) |plane| {
            if (!d.p.coded[plane]) continue;
            const step = @as(u32, d.p.step[plane]) * strengths[d.strength];
            inline for (0..3) |sz| {
                const n = 8 << sz;
                for (0..2 * n - 1) |k| d.steps[d.strength][plane][sz][k] = (step * weightOf(d.p, plane, k, 0, n)) >> 4;
            }
        }
    }
    /// `from_luma`: the part of the coefficients of plane 0 that each plane takes over, in 1/8.
    fn block(d: *TileDecoder, comptime sz: u2, x: usize, y: usize, from_luma: *const [4]i32) void {
        const n = @as(usize, 8) << sz;
        const t = d.t;
        var luma: [n * n]i32 = undefined;
        var luma_rows: usize = 1;
        var luma_cols: usize = 1;
        for (0..4) |plane| {
            if (!d.p.coded[plane]) continue;
            var co: [n * n]i32 = undefined;
            const mean = t.meanOf(plane, x / 8, y / 8);
            const b = d.r.block(sz, planeClass(d.p, plane), t.actOf(plane, x / 8, y / 8), &d.steps[d.strength][plane][sz], &co);
            var rows = b.rows;
            var cols = b.cols;
            if (from_luma[plane] != 0) {
                const V = @Vector(8, i32);
                for (0..luma_rows) |v| {
                    var u: usize = 0;
                    while (u < luma_cols) : (u += 8) {
                        const k = v * n + u;
                        co[k..][0..8].* = @as(V, co[k..][0..8].*) +% ((@as(V, @splat(from_luma[plane])) *% @as(V, luma[k..][0..8].*)) >> @splat(3));
                    }
                }
                rows = @max(rows, luma_rows);
                cols = @max(cols, luma_cols);
            }
            co[0] = (mean +% b.mean *% meanStep(d.p, plane)) *% @as(i32, n);
            t.setBlock(plane, x / 8, y / 8, sz, b.act, @divFloor(co[0], @as(i32, n)));
            var texels: [n * n]i32 = undefined;
            inverse(n, &co, rows, cols, &texels);
            t.store(n, plane, x, y, &texels);
            if (plane == 0) {
                luma = co;
                luma_rows = rows;
                luma_cols = cols;
            }
        }
    }
};

/// The texels of `row` of a tile as RGBA8. `out` has 4 bytes for each texel.
pub fn colours(t: *const Tile, p: *const Params, row: usize, out: []u8) void {
    // More than any texel, but small enough that the sums below stay in 16 bits.
    const most = 4096;
    const V = @Vector(8, i16);
    const n = out.len / 4;
    var x: usize = 0;
    while (x < n) : (x += 8) {
        var c: [4]V = undefined;
        for (&c, p.from, 0..) |*v, plane, channel| {
            v.* = if (p.coded[plane]) @min(@max(@as(V, t.px[plane][row * tile_side + x ..][0..8].*), @as(V, @splat(-most))), @as(V, @splat(most))) else @splat(p.value[plane]);
            const signed = p.colour and (channel == 1 or channel == 2);
            if (p.coded[plane] and !signed) v.* += @splat(128);
        }
        if (p.colour) {
            const low = c[0] - c[2];
            const red = low + c[1];
            const blue = low - c[1];
            c[1] = c[0] + c[2];
            c[0] = red;
            c[2] = blue;
        }
        var b: [4]@Vector(8, u8) = undefined;
        for (&b, c) |*to, v| to.* = @intCast(@min(@max(v, @as(V, @splat(0))), @as(V, @splat(255))));
        const even = std.simd.interlace(.{ b[0], b[2] });
        const odd = std.simd.interlace(.{ b[1], b[3] });
        const texels: [32]u8 = std.simd.interlace(.{ even, odd });
        const len = @min(32, out.len - 4 * x);
        @memcpy(out[4 * x ..][0..len], texels[0..len]);
    }
}

/// The scratch memory of `decode`.
pub const Work = struct { tables: Tables, tile: Tile };

/// All levels as RGBA8, the largest first.
pub fn decode(work: *Work, in: []const u8, out: []u8) Error!void {
    const s = try Picture.open(in, &work.tables);
    const p = &s.p;
    if (out.len != p.bytes()) return error.Damaged;
    const row_bytes = @as(usize, p.width) * 4;
    for (0..p.tiles()) |i| {
        const w, const h = p.tileSize(i);
        try decodeTile(&work.tile, p, &work.tables, try s.tile(i), w, h);
        const across = tilesIn(p.width);
        const corner = i / across * tile_side * row_bytes + i % across * tile_side * 4;
        for (0..h) |y| colours(&work.tile, p, y, out[corner + y * row_bytes ..][0 .. @as(usize, w) * 4]);
    }
    var above = out[0 .. row_bytes * p.height];
    var rest = out[above.len..];
    for (1..p.levels) |l| {
        const len = @as(usize, side(p.width, l)) * side(p.height, l) * 4;
        halve(above, side(p.width, l - 1), side(p.height, l - 1), p.colour, rest[0..len]);
        above = rest[0..len];
        rest = rest[len..];
    }
}

/// The next mip level: each texel is the mean of four. Past an odd edge, the last one counts twice.
/// `srgb`: the mean of red, green and blue in linear light.
pub fn halve(above: []const u8, width: u32, height: u32, srgb: bool, out: []u8) void {
    const w = @max(1, width / 2);
    for (0..out.len / 4) |i| {
        const x0 = i % w * 2;
        const y0 = i / w * 2;
        const x1 = @min(x0 + 1, width - 1);
        const y1 = @min(y0 + 1, height - 1);
        for (0..4) |c| {
            const four = [4]u8{ above[(y0 * width + x0) * 4 + c], above[(y0 * width + x1) * 4 + c], above[(y1 * width + x0) * 4 + c], above[(y1 * width + x1) * 4 + c] };
            var sum: u32 = 0;
            const linear = srgb and c < 3;
            for (four) |v| sum += if (linear) linear_of[v] else v;
            out[4 * i + c] = if (linear) srgb_of[(sum + 16) >> 5] else @intCast((sum + 2) >> 2);
        }
    }
}
/// 65528 is full light, so that the mean of four has an index of 13 bits.
const linear_of: [256]u32 = table: {
    @setEvalBranchQuota(100000);
    var t: [256]u32 = undefined;
    for (&t, 0..) |*x, i| {
        const c = @as(f64, @floatFromInt(i)) / 255;
        x.* = @intFromFloat(@round(65528 * (if (c <= 0.04045) c / 12.92 else std.math.pow(f64, (c + 0.055) / 1.055, 2.4))));
    }
    break :table t;
};
const srgb_of: [8192]u8 = table: {
    @setEvalBranchQuota(10000000);
    var t: [8192]u8 = undefined;
    for (&t, 0..) |*x, i| {
        const c = @as(f64, @floatFromInt(i)) / 8191;
        x.* = @intFromFloat(@round(255 * (if (c <= 0.0031308) c * 12.92 else 1.055 * std.math.pow(f64, c, 1.0 / 2.4) - 0.055)));
    }
    break :table t;
};
