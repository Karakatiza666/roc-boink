//! Adaptive coder for symbols of 4 bits. The frequencies of a `Sym` learn with each symbol, so a
//! small stream needs no tables. Two rANS states take turns, so a processor can work on two symbols
//! at once. Integers only.
//!
//! `Reader`, `Writer` and `Price` have the same functions, so one function describes a format for
//! all three: it passes the value and uses the one that it gets back. `Reader` ignores the value.
const std = @import("std");

const prec = 15;
const total = 1 << prec;
const V = @Vector(16, i16);
/// The least share of a symbol, in 1/32768.
const least = 4;

/// The frequencies of 16 symbols: the mean of an estimate that learns fast and one that learns
/// slowly. Each has the sum of the symbols before `i` at place `i`.
pub const Sym = struct {
    fast: V align(16) = even,
    slow: V align(16) = even,
    n: u8 = 0,

    const even: V = blk: {
        var v: [16]i16 = undefined;
        for (&v, 0..) |*x, i| x.* = @intCast(i * (total / 16));
        break :blk v;
    };
    /// What the sums go to when a symbol comes.
    const goals: [16]V = blk: {
        var g: [16]V = undefined;
        for (0..16) |s| {
            var v: [16]i16 = undefined;
            for (&v, 0..) |*x, i| x.* = @intCast(if (i <= s) i * least else total - (16 - i) * least);
            g[s] = v;
        }
        break :blk g;
    };
    /// By the number of symbols so far.
    const fast_rates: [32]u4 = [_]u4{ 2, 3, 3, 3 } ++ @as([28]u4, @splat(4));
    const slow_rates = [_]u4{ 2, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 5, 5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 7 };

    /// Only the first `count` symbols come.
    pub fn first(count: usize) Sym {
        var v: [16]i16 = undefined;
        const share = (total - (16 - count) * least) / count;
        for (&v, 0..) |*x, i| x.* = @intCast(if (i < count) i * share else total - (16 - i) * least);
        return .{ .fast = v, .slow = v };
    }
    inline fn sums(s: *const Sym) V {
        // Both are below 2^15, so the mean is `slow` and half of the difference.
        return s.slow + ((s.fast - s.slow) >> @splat(1));
    }
    inline fn learn(s: *Sym, x: u4) void {
        const goal = goals[x];
        s.fast += (goal - s.fast) >> @splat(fast_rates[s.n]);
        s.slow += (goal - s.slow) >> @splat(slow_rates[s.n]);
        s.n = @min(s.n + 1, 31);
    }
};

/// The chance of a 1, in 1/32768.
pub const Bit = struct {
    fast: u16 = total / 2,
    slow: u16 = total / 2,
    n: u8 = 0,

    /// Between 1 and 32767.
    inline fn chance(b: *const Bit) u32 {
        return @min(@max((@as(u32, b.fast) + b.slow) >> 1, 24), total - 24);
    }
    inline fn learn(b: *Bit, x: u1) void {
        const f: u4 = @intCast(@min(b.n + 1, 4));
        const s: u4 = @intCast(@min(b.n + 1, 7));
        if (x == 1) {
            b.fast += (total - b.fast) >> f;
            b.slow += (total - b.slow) >> s;
        } else {
            b.fast -= b.fast >> f;
            b.slow -= b.slow >> s;
        }
        b.n = @min(b.n + 1, 7);
    }
};

/// Takes any bytes. After the end it reads zeros.
pub const Reader = struct {
    in: []const u8,
    at: usize,
    state: [2]u32,

    pub fn init(in: []const u8) Reader {
        var r: Reader = .{ .in = in, .at = 0, .state = undefined };
        for (&r.state) |*s| {
            const high: u32 = r.next();
            s.* = high << 16 | r.next();
        }
        return r;
    }
    /// Whether the stream ended exactly here, as the writer ended it.
    pub fn atEnd(r: *const Reader) bool {
        return r.at == r.in.len and r.state[0] == 1 << 16 and r.state[1] == 1 << 16;
    }
    inline fn next(r: *Reader) u16 {
        const at = r.at;
        r.at = at + 2;
        return if (r.in.len >= 2 and at <= r.in.len - 2) std.mem.readInt(u16, r.in[at..][0..2], .little) else 0;
    }
    inline fn step(r: *Reader, start: u32, size: u32) void {
        var x = size *% (r.state[0] >> prec) +% (r.state[0] & (total - 1)) -% start;
        if (x < 1 << 16) x = x << 16 | r.next();
        r.state[0] = r.state[1];
        r.state[1] = x;
    }
    pub noinline fn sym(r: *Reader, s: *Sym, _: u4) u4 {
        const sums = s.sums();
        const x: i16 = @intCast(r.state[0] & (total - 1));
        const below: u16 = @bitCast(sums <= @as(V, @splat(x)));
        const got: u4 = @intCast(@popCount(below) - 1);
        const list: [16]i16 = sums;
        const start: u32 = @intCast(list[got]);
        const end: u32 = if (got == 15) total else @intCast(list[got + 1]);
        r.step(start, end - start);
        s.learn(got);
        return got;
    }
    pub noinline fn bit(r: *Reader, b: *Bit, _: u1) u1 {
        const one = b.chance();
        const got = (r.state[0] & (total - 1)) < one;
        if (got) r.step(0, one) else r.step(one, total - one);
        b.learn(@intFromBool(got));
        return @intFromBool(got);
    }
    /// `n` bits with even chances, 15 at most.
    pub inline fn raw(r: *Reader, n: u4, _: u32) u32 {
        const got = (r.state[0] & (total - 1)) >> (prec - n);
        r.step(got << (prec - n), @as(u32, 1) << (prec - n));
        return got;
    }
};

pub const Writer = struct {
    gpa: std.mem.Allocator,
    /// The start and the size of each part of the range. The last one is written first.
    parts: std.ArrayList([2]u16) = .empty,

    fn put(w: *Writer, start: u32, size: u32) void {
        // A whole range has no information, and its size does not fit.
        w.parts.append(w.gpa, .{ @intCast(start), @intCast(size) }) catch @panic("no memory");
    }
    pub fn sym(w: *Writer, s: *Sym, x: u4) u4 {
        const list: [16]i16 = s.sums();
        const start: u32 = @intCast(list[x]);
        const end: u32 = if (x == 15) total else @intCast(list[@as(usize, x) + 1]);
        w.put(start, end - start);
        s.learn(x);
        return x;
    }
    pub fn bit(w: *Writer, b: *Bit, x: u1) u1 {
        const one = b.chance();
        if (x == 1) w.put(0, one) else w.put(one, total - one);
        b.learn(x);
        return x;
    }
    pub fn raw(w: *Writer, n: u4, x: u32) u32 {
        w.put(x << (prec - n), @as(u32, 1) << (prec - n));
        return x;
    }
    /// The caller frees the stream.
    pub fn finish(w: *Writer) std.mem.Allocator.Error![]u8 {
        defer w.parts.deinit(w.gpa);
        var words: std.ArrayList(u16) = .empty;
        defer words.deinit(w.gpa);
        var states: [2]u32 = .{ 1 << 16, 1 << 16 };
        var i = w.parts.items.len;
        while (i > 0) {
            i -= 1;
            const start: u32, const size: u32 = w.parts.items[i];
            const s = &states[i & 1];
            if (s.* >= @as(u64, size) << 17) {
                try words.append(w.gpa, @truncate(s.*));
                s.* >>= 16;
            }
            s.* = (s.* / size << prec) + s.* % size + start;
        }
        const out = try w.gpa.alloc(u8, 8 + 2 * words.items.len);
        for (states, 0..) |s, k| {
            std.mem.writeInt(u16, out[4 * k ..][0..2], @intCast(s >> 16), .little);
            std.mem.writeInt(u16, out[4 * k + 2 ..][0..2], @truncate(s), .little);
        }
        for (0..words.items.len) |k| std.mem.writeInt(u16, out[8 + 2 * k ..][0..2], words.items[words.items.len - 1 - k], .little);
        return out;
    }
};

/// Adds up the length of a stream, in 1/256 bit.
pub const Price = struct {
    sum: u64 = 0,
    /// Whether the tables learn. Without it, a writer can compare two ways before it takes one.
    learns: bool = true,

    /// log2(32768 / size) * 256, to about 1/256 bit.
    pub fn of(size: u32) u32 {
        const k: u5 = @intCast(31 - @clz(size));
        const m = (size << (15 - k)) - total;
        // The parabola through both ends and the middle of log2(1 + m).
        const curve = (m * 256 + (m * (total - m) >> 15) * 88) >> 15;
        return (15 - @as(u32, k)) * 256 - curve;
    }
    pub fn sym(p: *Price, s: *Sym, x: u4) u4 {
        const list: [16]i16 = s.sums();
        const start: u32 = @intCast(list[x]);
        const end: u32 = if (x == 15) total else @intCast(list[@as(usize, x) + 1]);
        p.sum += of(end - start);
        if (p.learns) s.learn(x);
        return x;
    }
    pub fn bit(p: *Price, b: *Bit, x: u1) u1 {
        p.sum += of(if (x == 1) b.chance() else total - b.chance());
        if (p.learns) b.learn(x);
        return x;
    }
    pub fn raw(p: *Price, n: u4, x: u32) u32 {
        p.sum += @as(u32, n) * 256;
        return x;
    }
};

/// Signed numbers of up to 31 bits, small ones short.
pub const Num = NumOf(6);

/// `Num` with a table of sizes for each of `n` contexts.
pub fn NumOf(comptime n: usize) type {
    return struct {
        size: [n]Sym,
        /// The sign and the two highest bits after the first one.
        head: [16]Sym,

        pub const contexts = n;
        pub fn reset(m: *@This()) void {
            for (&m.size) |*s| s.* = .{};
            for (&m.head) |*s| s.* = .first(8);
        }
    };
}

/// Sets a record of tables to its start. A constant for that would take room in the program.
pub fn reset(p: anytype) void {
    const T = @typeInfo(@TypeOf(p)).pointer.child;
    switch (@typeInfo(T)) {
        .array => for (p) |*x| reset(x),
        .@"struct" => |s| if (T == Sym or T == Bit) {
            p.* = .{};
        } else if (@hasDecl(T, "reset")) p.reset() else inline for (s.field_names) |f| reset(&@field(p, f)),
        else => @compileError("no table"),
    }
}

/// The number of bits of the size of `v`.
pub inline fn bitsOf(v: i32) u32 {
    return 32 - @clz(@abs(v));
}

/// `m`: a `NumOf`. `ctx`: about how many bits the number has, from its neighbours.
pub noinline fn num(c: anytype, m: anytype, ctx: u32, v: i32) i32 {
    const a: u32 = @abs(v);
    const want = 32 - @clz(a);
    const token: u32 = c.sym(&m.size[@min(ctx, m.size.len - 1)], @intCast(@min(want, 15)));
    if (token == 0) return 0;
    var k = token;
    if (token == 15) k = 15 + @min(c.raw(5, want -% 15 & 31), 16);
    const low: u5 = @intCast(@min(k - 1, 2));
    const rest: u5 = @intCast(k - 1 - low);
    // Below the first bit: `low` bits with the sign, then the rest as plain bits.
    const mask = (@as(u32, 1) << low) - 1;
    const top: u32 = a >> rest & mask;
    const head: u32 = c.sym(&m.head[token], @truncate(top << 1 | @intFromBool(v < 0)));
    var r = @as(u32, 1) << low | (head >> 1 & mask);
    if (rest > 0) {
        const high = rest -| 15;
        if (high > 0) r = r << high | c.raw(@intCast(high), a >> 15 & (@as(u32, 1) << high) - 1);
        const n: u4 = @intCast(rest - high);
        r = r << n | c.raw(n, a & (@as(u32, 1) << n) - 1);
    }
    const s: i32 = @bitCast(r);
    return if (head & 1 == 1) -%s else s;
}

/// A number in parts of 7 bits, the lowest first.
pub fn readVar(in: []const u8, at: *usize) error{Damaged}!u32 {
    var v: u32 = 0;
    for (0..5) |i| {
        if (at.* == in.len) return error.Damaged;
        const b = in[at.*];
        at.* += 1;
        v |= std.math.shlExact(u32, b & 127, @intCast(7 * i)) catch return error.Damaged;
        if (b < 128) return v;
    }
    return error.Damaged;
}

pub fn putVar(gpa: std.mem.Allocator, out: *std.ArrayList(u8), v: usize) std.mem.Allocator.Error!void {
    var x = v;
    while (x > 127) : (x >>= 7) try out.append(gpa, @intCast(x & 127 | 128));
    try out.append(gpa, @intCast(x));
}

/// The whole part of the root. The floating point only finds a start, so each machine has the same result.
pub fn root(x: u64) u64 {
    var r: u64 = @intFromFloat(@sqrt(@as(f64, @floatFromInt(x))));
    r = @min(r, 0xffff_ffff);
    while (r * r > x) r -= 1;
    while (r < 0xffff_ffff and (r + 1) * (r + 1) <= x) r += 1;
    return r;
}

/// Hands out parts of the scratch memory.
pub const Room = struct {
    bytes: []align(16) u8,
    at: usize = 0,

    pub fn take(r: *Room, comptime T: type, n: usize) []T {
        const from = std.mem.alignForward(usize, r.at, 16);
        r.at = from + n * @sizeOf(T);
        return @alignCast(std.mem.bytesAsSlice(T, r.bytes[from..r.at]));
    }
};

test "numbers come back, and the price is the length" {
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(4);
    const random = prng.random();
    var list: [6000]i32 = undefined;
    for (&list, 0..) |*x, i| {
        const n: u5 = @intCast(if (i < 32) i else random.uintAtMost(u32, random.uintAtMost(u32, 31)));
        x.* = @bitCast(random.int(u32) >> 1 >> @intCast(31 - n));
        if (random.boolean()) x.* = -x.*;
    }
    var w: Writer = .{ .gpa = gpa };
    var p: Price = .{};
    inline for (.{ &w, &p }) |c| {
        var m: Num = undefined;
        m.reset();
        for (list, 0..) |x, i| try std.testing.expectEqual(x, num(c, &m, @intCast(i % 7), x));
    }
    const stream = try w.finish();
    defer gpa.free(stream);
    try std.testing.expectApproxEqRel(@as(f64, @floatFromInt(p.sum)) / 2048, @as(f64, @floatFromInt(stream.len)), 0.005);
    var r: Reader = .init(stream);
    var m: Num = undefined;
    m.reset();
    for (list, 0..) |x, i| try std.testing.expectEqual(x, num(&r, &m, @intCast(i % 7), 0));
    try std.testing.expect(r.atEnd());
    var cut: Reader = .init(stream[0 .. stream.len - 1]);
    m.reset();
    for (0..list.len) |i| _ = num(&cut, &m, @intCast(i % 7), 0);
    try std.testing.expect(!cut.atEnd());
}
