//! How far a decoded sound is from its source, for an ear. `encode.zig` takes the smallest setting whose
//! distance is low enough.
//!
//! The method is the first half of ViSQOL and of PEAQ: both sounds become levels in dB over time and over
//! bands as wide as those of the ear, and the levels are compared, not the samples. So the
//! noise that Opus puts in place of the noise of the source counts as right, which a measure of the
//! waveform would not see. What a louder part next to it hides counts as equal. The two sounds
//! lie on each other to the sample, so the search and the learned part of ViSQOL are not needed.
//!
//! Two lengths of window see different faults: the long one false tones, the short one a noise before an attack.
const std = @import("std");
const exact = @import("exact.zig");
const Allocator = std.mem.Allocator;

/// Bands of one ERB from 50 Hz to 20 kHz.
const max_bands = 42;
/// The level in dB of a sine of full scale, when a player has set a normal loudness.
const full_scale_db = 90;
/// What a quiet living room hides in each band.
const room_db = 15;
/// How far below a part of the sound another one is hidden, in the same band.
const hidden_db = 16;
/// How much less a part hides in the next higher and the next lower band.
const up_db = 9;
const down_db = 22;
/// How fast the hiding ends after a sound, in dB for each ms.
const after_db_ms = 0.35;

pub const Result = struct {
    /// The mean difference of the levels in dB. 0 for equal sounds.
    mean: f64,
    /// The mean of the worst twentieth of the time, but of a tenth of a second at least. An ear does not judge less.
    worst: f64,
    /// The mean of the worst three bands. A treble that is missing shows here.
    band: f64,

    /// One number from the three. It puts nine of the ten pairs of the conformance test of ViSQOL in the order of their
    /// scores there: 0 to 0.3 for a score of 4.7, 0.9 for 4.4, 1.2 for 4.2, 2.1 for 2.4 and 6.4 for 1.4. The glockenspiel
    /// without its highest treble has 2.1 and a score of 4.3: that loss counts more here.
    pub fn total(r: Result) f64 {
        return @max(r.mean, r.worst / 2, r.band / 2.5);
    }
};

/// Both sounds have `channels` interleaved channels, `rate` frames a second and the same length.
pub fn distance(gpa: Allocator, source: []const i16, decoded: []const i16, channels: u32, rate: u32) Allocator.Error!Result {
    std.debug.assert(source.len == decoded.len);
    var out: Result = .{ .mean = 0, .worst = 0, .band = 0 };
    for ([_]f64{ 0.064, 0.012 }) |seconds| {
        const r = try withWindow(gpa, source, decoded, channels, rate, seconds);
        out.mean = @max(out.mean, r.mean);
        out.worst = @max(out.worst, r.worst);
        out.band = @max(out.band, r.band);
    }
    return out;
}

fn withWindow(gpa: Allocator, source: []const i16, decoded: []const i16, channels: u32, rate: u32, seconds: f64) Allocator.Error!Result {
    const rate_f: f64 = @floatFromInt(rate);
    var bits: u5 = 6;
    while (@as(f64, @floatFromInt(@as(u32, 1) << bits)) < seconds * rate_f * 0.75) bits += 1;
    var w = try Window.init(gpa, bits, rate_f);
    defer w.deinit(gpa);
    const hop = w.size / 2;
    const frames = source.len / channels;
    const steps = frames / hop + 1;
    // The error of each step, the mean over its bands that can be heard.
    const errors = try gpa.alloc(f64, steps * channels);
    defer gpa.free(errors);
    var used: usize = 0;
    var band_sum: [max_bands]f64 = @splat(0);
    var band_heard: [max_bands]f64 = @splat(0);
    for (0..channels) |c| {
        var after: [max_bands]f64 = @splat(-100);
        for (0..steps) |i| {
            const at = @as(isize, @intCast(i * hop)) - @as(isize, @intCast(hop));
            var a: [max_bands]f64 = undefined;
            var b: [max_bands]f64 = undefined;
            w.levels(source, channels, c, at, &a);
            w.levels(decoded, channels, c, at, &b);
            var hidden: [max_bands]f64 = undefined;
            const n = w.bands;
            for (hidden[0..n], after[0..n], a[0..n]) |*h, t, x| h.* = @max(t, x - hidden_db);
            for (1..n) |k| hidden[k] = @max(hidden[k], hidden[k - 1] - up_db);
            for (1..n) |k| hidden[n - 1 - k] = @max(hidden[n - 1 - k], hidden[n - k] - down_db);
            const decay = after_db_ms * 1000 * @as(f64, @floatFromInt(hop)) / rate_f;
            for (after[0..n], hidden[0..n]) |*t, h| t.* = h - decay;
            // Only a sound hides its neighbours, and the threshold of hearing does not. It is so high at 20 kHz that it would hide
            // the treble below.
            for (hidden[0..n], w.quiet[0..n]) |*h, q| h.* = @max(h.*, q);
            var sum: f64 = 0;
            var heard: f64 = 0;
            for (0..n) |k| {
                if (@max(a[k], b[k]) <= hidden[k]) continue;
                const e = @abs(above(a[k], hidden[k]) - above(b[k], hidden[k]));
                sum += e;
                heard += 1;
                band_sum[k] += e;
                band_heard[k] += 1;
            }
            if (heard < 1) continue;
            errors[used] = sum / @max(heard, @as(f64, @floatFromInt(n)) / 4);
            used += 1;
        }
    }
    if (used == 0) return .{ .mean = 0, .worst = 0, .band = 0 };
    // A band that is seldom heard counts less.
    const often = @as(f64, @floatFromInt(used)) / 4;
    var bands = band_sum;
    for (&bands, band_heard) |*x, n| x.* /= @max(n, often);
    std.mem.sortUnstable(f64, &bands, {}, std.sort.desc(f64));
    const e = errors[0..used];
    std.mem.sortUnstable(f64, e, {}, std.sort.desc(f64));
    return .{ .mean = meanOf(e), .worst = meanOf(e[0..@min(used, @max(used / 20, rate / 10 / hop + 1))]), .band = meanOf(bands[0..3]) };
}

fn meanOf(list: []const f64) f64 {
    var sum: f64 = 0;
    for (list) |x| sum += x;
    return sum / @as(f64, @floatFromInt(list.len));
}

/// The level of a sound together with the threshold `floor`, so that a level near the threshold fades in.
fn above(db: f64, floor: f64) f64 {
    return floor + 10 * exact.log10(1 + exact.exp((db - floor) * (std.math.ln10 / 10.0)));
}

const Window = struct {
    bits: u5,
    size: u32,
    bands: u32,
    shape: []f64,
    /// The cosine and sine of each angle of the transform.
    turns: [][2]f64,
    re: []f64,
    im: []f64,
    /// The first bin of each band, and one after the last band.
    edges: [max_bands + 1]u32,
    /// The level at which a band can be heard in a quiet room.
    quiet: [max_bands]f64,
    scale: f64,

    fn init(gpa: Allocator, bits: u5, rate: f64) Allocator.Error!Window {
        const size = @as(u32, 1) << bits;
        const n: f64 = @floatFromInt(size);
        const shape = try gpa.alloc(f64, size);
        errdefer gpa.free(shape);
        const turns = try gpa.alloc([2]f64, size / 2);
        errdefer gpa.free(turns);
        const re = try gpa.alloc(f64, size);
        errdefer gpa.free(re);
        const im = try gpa.alloc(f64, size);
        for (shape, 0..) |*s, i| s.* = 0.5 - 0.5 * exact.cos(2 * std.math.pi * (@as(f64, @floatFromInt(i)) + 0.5) / n);
        for (turns, 0..) |*t, i| {
            const angle = -2 * std.math.pi * @as(f64, @floatFromInt(i)) / n;
            t.* = .{ exact.cos(angle), exact.sin(angle) };
        }
        var w: Window = .{
            .bits = bits,
            .size = size,
            .bands = 0,
            .shape = shape,
            .turns = turns,
            .re = re,
            .im = im,
            .edges = undefined,
            .quiet = undefined,
            // A sine of full scale has the power (n/4)^2 in its bin with this window, and 1.5 times that with
            // the bins beside it.
            .scale = 1 / (1.5 * n * n / 16),
        };
        // The window spreads a constant offset, which has no sound, into bin 1.
        w.edges[0] = @max(2, @as(u32, @intFromFloat(50 * n / rate + 0.5)));
        var erb: f64 = 1;
        while (w.bands < max_bands) {
            erb += 1;
            const hz = (exact.exp(erb / 9.2645) - 1) / 0.00437;
            const bin: u32 = @intFromFloat(@min(hz * n / rate + 0.5, n / 2));
            if (bin > w.edges[w.bands]) {
                const khz = @as(f64, @floatFromInt(w.edges[w.bands] + bin)) * 0.5 * rate / n / 1000;
                const quiet = 3.64 * exact.pow(khz, -0.8) - 6.5 * exact.exp(-0.6 * (khz - 3.3) * (khz - 3.3)) + 0.001 * khz * khz * khz * khz;
                w.quiet[w.bands] = @max(quiet, room_db);
                w.bands += 1;
                w.edges[w.bands] = bin;
            }
            if (bin >= size / 2 or hz > 20_000) break;
        }
        return w;
    }

    fn deinit(w: *Window, gpa: Allocator) void {
        gpa.free(w.shape);
        gpa.free(w.turns);
        gpa.free(w.re);
        gpa.free(w.im);
    }

    /// The level of each band in dB, in the window that starts at frame `at`. Outside of the sound is silence.
    fn levels(w: *Window, samples: []const i16, channels: u32, channel: usize, at: isize, out: *[max_bands]f64) void {
        const frames: isize = @intCast(samples.len / channels);
        for (0..w.size) |i| {
            const f = at + @as(isize, @intCast(i));
            const x: f64 = if (f < 0 or f >= frames) 0 else @as(f64, @floatFromInt(samples[@as(usize, @intCast(f)) * channels + channel])) / 32768.0;
            const place = @bitReverse(@as(u32, @intCast(i)) << @intCast(32 - @as(u6, w.bits)));
            w.re[place] = x * w.shape[i];
            w.im[place] = 0;
        }
        var half: u32 = 1;
        while (half < w.size) : (half *= 2) {
            const step = w.size / (2 * half);
            var from: u32 = 0;
            while (from < w.size) : (from += 2 * half) for (0..half) |k| {
                const t = w.turns[k * step];
                const p = from + k;
                const q = p + half;
                const re = w.re[q] * t[0] - w.im[q] * t[1];
                const im = w.re[q] * t[1] + w.im[q] * t[0];
                w.re[q] = w.re[p] - re;
                w.im[q] = w.im[p] - im;
                w.re[p] += re;
                w.im[p] += im;
            };
        }
        for (0..w.bands) |b| {
            var power: f64 = 0;
            for (w.edges[b]..w.edges[b + 1]) |k| power += w.re[k] * w.re[k] + w.im[k] * w.im[k];
            out[b] = full_scale_db + 10 * exact.log10(power * w.scale + 1e-20);
        }
    }
};
