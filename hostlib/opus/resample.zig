//! Another rate for a sound, with a windowed sinc. The bits are the same on each build machine.
const std = @import("std");
const exact = @import("exact.zig");
const Allocator = std.mem.Allocator;

/// The zero crossings of the sinc on each side, and the points between two of them.
const half_width = 32;
const phases = 512;
/// The part of the band that stays. The rest is the slope of the filter.
const pass = 0.955;

/// A sound with what the coder gets before and behind it. Nobody hears that, unless the sound is in a loop. Without a
/// loop it is the mirror of the sound: after silence, a hard start or end would cost many bits.
pub const Sound = struct {
    samples: []const i16,
    channels: u32,
    /// Frame `frames() + i` sounds as frame `after + i`. Null: the mirror.
    after: ?u32 = null,
    /// Frame `-1 - i` sounds as frame `frames() - 1 - i`. False: the mirror.
    joined: bool = false,

    pub fn frames(s: Sound) u32 {
        return @intCast(s.samples.len / s.channels);
    }

    pub fn at(s: Sound, frame: i64, channel: usize) i16 {
        const n: i64 = s.frames();
        var f = frame;
        if (f < 0 and s.joined) f = @mod(f, n);
        if (f >= n) if (s.after) |start| {
            f = start + @mod(f - n, n - start);
        };
        if (f < 0 or f >= n) {
            f = @mod(f, 2 * n);
            if (f >= n) f = 2 * n - 1 - f;
        }
        return s.samples[@as(usize, @intCast(f)) * s.channels + channel];
    }
};

/// `frames` frames of samples from place `first`, for a scale at which `from` frames become `to`.
pub fn resample(gpa: Allocator, sound: Sound, first: f64, from: u32, to: u32, frames: u32) Allocator.Error![]i16 {
    const out = try gpa.alloc(i16, @as(usize, frames) * sound.channels);
    errdefer gpa.free(out);
    if (from == to and first == @floor(first)) {
        for (0..frames) |i| for (0..sound.channels) |c| {
            out[i * sound.channels + c] = sound.at(@as(i64, @intCast(i)) + @as(i64, @intFromFloat(first)), c);
        };
        return out;
    }
    const table = try gpa.alloc(f64, half_width * phases + 2);
    defer gpa.free(table);
    for (table, 0..) |*t, i| {
        const x = @as(f64, @floatFromInt(i)) / phases;
        // The window of Blackman and Harris, 92 dB down.
        const a = std.math.pi * @min(x / half_width, 1);
        const window = 0.35875 + 0.48829 * exact.cos(a) + 0.14128 * exact.cos(2 * a) + 0.01168 * exact.cos(3 * a);
        const p = std.math.pi * x * pass;
        t.* = window * if (i == 0) 1 else exact.sin(p) / p;
    }
    // A step of the output in frames of the source, and the stretch of the sinc for a lower rate.
    const step = @as(f64, @floatFromInt(from)) / @as(f64, @floatFromInt(to));
    const stretch = @max(step, 1);
    const reach: i64 = @intFromFloat(@ceil(half_width * stretch));
    for (0..frames) |i| {
        const place = first + @as(f64, @floatFromInt(i)) * step;
        const middle: i64 = @intFromFloat(@floor(place));
        var sum: [2]f64 = .{ 0, 0 };
        var weight: f64 = 0;
        var k = middle - reach + 1;
        while (k <= middle + reach) : (k += 1) {
            const x = @abs(place - @as(f64, @floatFromInt(k))) / stretch * phases;
            const j: usize = @intFromFloat(@min(x, half_width * phases));
            const part = x - @as(f64, @floatFromInt(j));
            const w = if (x >= half_width * phases) 0 else table[j] + (table[j + 1] - table[j]) * part;
            weight += w;
            for (0..sound.channels) |c| sum[c] += w * @as(f64, @floatFromInt(sound.at(k, c)));
        }
        for (0..sound.channels) |c| out[i * sound.channels + c] = @intFromFloat(std.math.clamp(@floor(sum[c] / weight + 0.5), -32768, 32767));
    }
    return out;
}

test "a sine at another rate is the sine of that rate, and a loop has no seam" {
    const gpa = std.testing.allocator;
    const n = 4410;
    var source: [n]i16 = undefined;
    // 100 periods of 1 kHz at 44.1 kHz.
    for (&source, 0..) |*s, i| s.* = @intFromFloat(20000 * exact.sin(2 * std.math.pi * 100 * @as(f64, @floatFromInt(i)) / n));
    for ([_]u32{ 48000, 24000, 8000, 44100 }) |rate| {
        const m = n * (rate / 100) / 441;
        const got = try resample(gpa, .{ .samples = &source, .channels = 1, .after = 0, .joined = true }, 0, n, m, m);
        defer gpa.free(got);
        for (got, 0..) |g, i| {
            const want = 20000 * exact.sin(2 * std.math.pi * 100 * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(m)));
            try std.testing.expect(@abs(want - @as(f64, @floatFromInt(g))) < 3);
        }
    }
}
