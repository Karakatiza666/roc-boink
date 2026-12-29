//! Adaptive binary range coder. Integers only, so each target reads the same values.
const std = @import("std");

/// The chance of a 1 bit, in 1/65536. It is the mean of an estimate that adapts fast and one that adapts slowly.
pub const Bit = struct {
    fast: u16 = 1 << 15,
    slow: u16 = 1 << 15,
    n: u16 = 0,

    pub inline fn p(b: Bit) u32 {
        const m = (@as(u32, b.fast) + b.slow) >> 1;
        return @min(@max(m, 48), 65536 - 48);
    }
    pub inline fn learn(b: *Bit, bit: u1) void {
        const rf: u4 = @intCast(@min(b.n + 1, fast_rate));
        const rs: u4 = @intCast(@min(b.n + 1, slow_rate));
        if (b.n < slow_rate) b.n += 1;
        if (bit == 1) {
            b.fast += (65535 - b.fast) >> rf;
            b.slow += (65535 - b.slow) >> rs;
        } else {
            b.fast -= b.fast >> rf;
            b.slow -= b.slow >> rs;
        }
    }
    /// The length of `bit` in the stream, in 1/256 bit.
    pub inline fn cost(b: Bit, bit: u1) u32 {
        const q = if (bit == 1) b.p() else 65536 - b.p();
        return cost_table[q >> 6];
    }
};
pub const fast_rate: u16 = 4;
pub const slow_rate: u16 = 7;

const cost_table: [1025]u16 = blk: {
    @setEvalBranchQuota(100000);
    var t: [1025]u16 = undefined;
    for (&t, 0..) |*x, i| x.* = @intFromFloat(-256.0 * @log2((@as(f64, @floatFromInt(i)) + 0.5) / 1024.5));
    break :blk t;
};

/// Accepts any bytes. After the end of `in`, it reads zeros.
pub const Decoder = struct {
    in: []const u8,
    at: usize,
    range: u32,
    code: u32,

    pub fn init(in: []const u8) Decoder {
        var d: Decoder = .{ .in = in, .at = 0, .range = 0xffffffff, .code = 0 };
        for (0..4) |_| d.code = d.code << 8 | d.next();
        return d;
    }
    inline fn next(d: *Decoder) u8 {
        const x = if (d.at < d.in.len) d.in[d.at] else 0;
        d.at += 1;
        return x;
    }
    pub inline fn bit(d: *Decoder, b: *Bit) u1 {
        const bound = (d.range >> 16) * b.p();
        var x: u1 = undefined;
        if (d.code < bound) {
            d.range = bound;
            x = 1;
        } else {
            d.code -= bound;
            d.range -= bound;
            x = 0;
        }
        b.learn(x);
        d.norm();
        return x;
    }
    inline fn norm(d: *Decoder) void {
        while (d.range < 1 << 24) {
            d.range <<= 8;
            d.code = d.code << 8 | d.next();
        }
    }
    /// `n` bits with even chances, the highest first.
    pub inline fn raw(d: *Decoder, n: u5) u32 {
        var v: u32 = 0;
        for (0..n) |_| {
            d.range >>= 1;
            const x: u32 = @intFromBool(d.code >= d.range);
            if (x == 1) d.code -= d.range;
            v = v << 1 | x;
            d.norm();
        }
        return v;
    }
};

pub const Encoder = struct {
    gpa: std.mem.Allocator,
    out: std.ArrayList(u8) = .empty,
    low: u64 = 0,
    range: u32 = 0xffffffff,
    cache: u8 = 0,
    pending: u64 = 0,
    first: bool = true,
    /// An allocation failed. `finish` returns the error.
    failed: bool = false,

    fn put(e: *Encoder, byte: u8) void {
        e.out.append(e.gpa, byte) catch {
            e.failed = true;
        };
    }
    fn shift(e: *Encoder) void {
        if (e.low < 0xff000000 or e.low >= 1 << 32) {
            const carry: u8 = @intCast(e.low >> 32);
            if (!e.first) e.put(e.cache +% carry);
            e.first = false;
            while (e.pending > 0) : (e.pending -= 1) e.put(0xff +% carry);
            e.cache = @truncate(e.low >> 24);
        } else e.pending += 1;
        e.low = (e.low & 0x00ffffff) << 8;
    }
    pub inline fn bit(e: *Encoder, b: *Bit, x: u1) void {
        const bound = (e.range >> 16) * b.p();
        if (x == 1) e.range = bound else {
            e.low += bound;
            e.range -= bound;
        }
        b.learn(x);
        while (e.range < 1 << 24) {
            e.range <<= 8;
            e.shift();
        }
    }
    pub fn raw(e: *Encoder, v: u32, n: u5) void {
        var i = n;
        while (i > 0) {
            i -= 1;
            e.range >>= 1;
            if (v >> i & 1 == 1) e.low += e.range;
            while (e.range < 1 << 24) {
                e.range <<= 8;
                e.shift();
            }
        }
    }
    /// The stream, without the zeros at its end. The caller frees it.
    pub fn finish(e: *Encoder) std.mem.Allocator.Error![]u8 {
        errdefer e.out.deinit(e.gpa);
        for (0..5) |_| e.shift();
        while (e.out.items.len > 0 and e.out.items[e.out.items.len - 1] == 0) e.out.items.len -= 1;
        if (e.failed) return error.OutOfMemory;
        return e.out.toOwnedSlice(e.gpa);
    }
};
