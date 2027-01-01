//! Finds the smallest Opus slice (slice.zig) for a sound that is near enough to its source for an ear
//! (measure.zig). It tries rates, both coders of Opus and bit rates, so what a sound is (speech, an effect,
//! music) follows from what works best for it, and nobody has to say it.
//!
//! The same source gives the same bytes on each build machine: libopus runs with integers, and its analysis
//! of the music with the math of exact.zig.
const std = @import("std");
const slice = @import("slice.zig");
const measure = @import("measure.zig");
const resample = @import("resample.zig");
const Allocator = std.mem.Allocator;
const Sound = resample.Sound;

const OpusEncoder = opaque {};
extern fn opus_encoder_create(rate: i32, channels: c_int, application: c_int, code: *c_int) ?*OpusEncoder;
extern fn opus_encoder_destroy(e: *OpusEncoder) void;
extern fn opus_encoder_ctl(e: *OpusEncoder, request: c_int, ...) c_int;
extern fn opus_encode(e: *OpusEncoder, pcm: [*]const i16, frames: c_int, out: [*]u8, len: i32) i32;
const set_bitrate = 4002;
const set_complexity = 4010;
const set_vbr_constraint = 4020;
const get_lookahead = 4027;
const set_lsb_depth = 4036;

pub const Quality = enum {
    low,
    normal,
    high,

    /// The most distance of `measure.Result.total`.
    fn target(q: Quality) f64 {
        return switch (q) {
            .low => 1.8,
            .normal => 1.1,
            .high => 0.65,
        };
    }
};
pub const Effort = enum { quick, full };

/// `music`: the transform coder alone. `voice`: libopus picks the speech coder where it is better.
pub const Coder = enum(c_int) { music = 2053, voice = 2048 };
/// `rate`: of the sound. `coder_rate`: of libopus. `bitrate`: for a second of the sound.
pub const Setting = struct { rate: u32, coder_rate: u32, coder: Coder, bitrate: u32 };

pub const Made = struct {
    bytes: []u8,
    setting: Setting,
    distance: measure.Result,
    /// The distance is what the quality asks for. Else no setting was near enough.
    is_near: bool,
};

pub const Error = Allocator.Error || error{Encoder};

const rates = [_]u32{ 8000, 12000, 16000, 24000, 48000 };
const packet_ms = 20;
const min_bitrate = 2_500;
const max_bitrate = 192_000;
const max_coder_bitrate = 510_000;
/// A longer sound is judged by three parts of it while the search runs.
const piece_seconds = 4;

/// Memory of `arena` holds everything, also the result.
pub fn encode(arena: Allocator, samples: []const i16, source_channels: u32, rate: u32, loop: ?slice.Loop, quality: Quality, effort: Effort) Error!Made {
    const sound = try soundOf(arena, samples, source_channels, loop);
    const target = quality.target();
    const pieces = try piecesOf(arena, sound, rate);

    var best: ?Found = null;
    var tried: u32 = 0;
    // Lower rates first: a sound with no treble needs no more. The last one is above the source.
    for (rates ++ .{ rate, 48_000 }, 0..) |r, i| {
        const is_lower = i < rates.len;
        if (is_lower and (r * 10 > rate * 9 or try lossOfRate(arena, pieces, r) > 0.6 * target)) continue;
        if (i > rates.len and !losesTreble(rate)) continue;
        for (coderRates(r)) |c| {
            const coder_rate = c orelse continue;
            for (std.enums.values(Coder)) |coder| {
                // The speech coder knows the pitch of voices, so it needs the right rate.
                if (coder == .voice and coder_rate > r * 5 / 4) continue;
                const found = try lowest(arena, pieces, .{ .rate = r, .coder_rate = coder_rate, .coder = coder, .bitrate = 0 }, target, effort) orelse continue;
                if (best == null or found.bytes < best.?.bytes) best = found;
            }
        }
        tried += 1;
        if (tried >= @as(u32, if (effort == .quick) 1 else 2) and (is_lower or !losesTreble(rate))) break;
    }
    var setting = if (best) |b| b.setting else Setting{ .rate = rate, .coder_rate = 48_000, .coder = .music, .bitrate = max_bitrate };
    // The parts can be easier than the whole.
    while (true) {
        const bytes = try sliceOf(arena, sound, rate, loop, setting);
        const got = try distanceOf(arena, sound, rate, bytes);
        const is_near = got.total() <= 1.05 * target;
        if (is_near or setting.bitrate == max_bitrate) return .{ .bytes = bytes, .setting = setting, .distance = got, .is_near = is_near };
        setting.bitrate = @min(setting.bitrate * 5 / 4, max_bitrate);
    }
}

/// The sound with one channel if both are equal, and with what is around it.
fn soundOf(arena: Allocator, samples: []const i16, channels: u32, loop: ?slice.Loop) Allocator.Error!Sound {
    var s: Sound = .{ .samples = samples, .channels = channels };
    if (channels == 2) {
        const is_mono = for (0..samples.len / 2) |i| {
            if (@abs(@as(i32, samples[2 * i]) - samples[2 * i + 1]) > 1) break false;
        } else true;
        if (is_mono) {
            const one = try arena.alloc(i16, samples.len / 2);
            for (one, 0..) |*x, i| x.* = samples[2 * i];
            s = .{ .samples = one, .channels = 1 };
        }
    }
    if (loop) |l| {
        if (l.end == s.frames()) s.after = l.start;
    } else if (endsLoud(s)) {
        // The game may loop it. Then its end and its start are one sound, and else the listener does not hear
        // what is around it.
        s.after = 0;
        s.joined = true;
    }
    return s;
}

/// Is the last hundredth louder than 1/300 of the peak?
fn endsLoud(s: Sound) bool {
    var peak: u32 = 0;
    for (s.samples) |x| peak = @max(peak, @abs(@as(i32, x)));
    var last: u32 = 0;
    for (s.samples[s.samples.len - s.samples.len / 100 ..]) |x| last = @max(last, @abs(@as(i32, x)));
    return last * 300 > peak;
}

const Piece = struct { sound: Sound, rate: u32 };
const Found = struct { setting: Setting, bytes: u64 };

/// The rates of libopus to try for a sound: the next one above it, and higher ones. The windows of the music coder are
/// 20 ms long. For a sound of 11 kHz that runs through it at 48 kHz they last 87 ms, which halves the size of music,
/// because Opus has no longer windows of its own.
fn coderRates(rate: u32) [3]?u32 {
    const next = for (rates) |r| {
        if (r * 11 >= rate * 10) break r;
    } else rates[rates.len - 1];
    return .{ next, if (next < 24_000) 24_000 else null, if (next < 48_000) 48_000 else null };
}

/// libopus drops the top sixth of the band at 48 kHz. A sound of 32 kHz that runs through it at that rate loses all above
/// 13.3 kHz, so it needs a resampling to 48 kHz. At 44.1 kHz the loss starts at 18.4 kHz. Lower rates have a rate of
/// libopus near them that keeps the whole band.
fn losesTreble(rate: u32) bool {
    return rate > 26_400 and rate < 40_000;
}

fn piecesOf(arena: Allocator, sound: Sound, rate: u32) Allocator.Error![]Piece {
    const n = sound.frames();
    const length = piece_seconds * rate;
    if (n <= 3 * length) return arena.dupe(Piece, &.{.{ .sound = sound, .rate = rate }});
    const three = try arena.alloc(Piece, 3);
    for (three, 0..) |*p, i| {
        const from: usize = @intCast((@as(u64, n) - length) * (1 + 2 * i) / 6);
        p.* = .{ .rate = rate, .sound = .{ .samples = sound.samples[from * sound.channels ..][0 .. length * sound.channels], .channels = sound.channels } };
    }
    return three;
}

fn framesAt(frames: u32, from: u32, to: u32) u32 {
    return @intCast(@max(1, (@as(u64, frames) * to + from / 2) / from));
}

/// What is lost when the sound goes to a lower rate and back.
fn lossOfRate(arena: Allocator, pieces: []const Piece, rate: u32) Allocator.Error!f64 {
    var most: f64 = 0;
    for (pieces) |p| {
        const n = framesAt(p.sound.frames(), p.rate, rate);
        const low = try resample.resample(arena, p.sound, 0, p.sound.frames(), n, n);
        most = @max(most, (try distanceTo(arena, p.sound, p.rate, low)).total());
    }
    return most;
}

/// The lowest bit rate that reaches the target. Null when none does.
fn lowest(arena: Allocator, pieces: []const Piece, base: Setting, target: f64, effort: Effort) Error!?Found {
    const steps: u32 = if (effort == .quick) 4 else 7;
    var low: f64 = min_bitrate;
    var high: f64 = max_bitrate;
    var out: ?Found = null;
    for (0..steps) |_| {
        const middle = @sqrt(low * high);
        var s = base;
        s.bitrate = @intFromFloat(middle);
        var worst: f64 = 0;
        var size: u64 = 0;
        for (pieces) |p| {
            const bytes = try sliceOf(arena, p.sound, p.rate, null, s);
            size += bytes.len;
            worst = @max(worst, (try distanceOf(arena, p.sound, p.rate, bytes)).total());
        }
        if (worst <= target) {
            high = middle;
            out = .{ .setting = s, .bytes = size };
        } else low = middle;
    }
    return out;
}

fn distanceOf(arena: Allocator, sound: Sound, rate: u32, bytes: []const u8) Error!measure.Result {
    const decoded = decodeAll(arena, bytes) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.Encoder;
    return distanceTo(arena, sound, rate, decoded);
}

/// `got` has the length of the sound, at any rate.
fn distanceTo(arena: Allocator, sound: Sound, rate: u32, got: []const i16) Allocator.Error!measure.Result {
    const n = sound.frames();
    const s: Sound = .{ .samples = got, .channels = sound.channels, .after = if (sound.joined) 0 else null, .joined = sound.joined };
    const same = if (got.len == sound.samples.len) got else try resample.resample(arena, s, 0, s.frames(), n, n);
    return measure.distance(arena, sound.samples, same, sound.channels, rate);
}

pub fn decodeAll(gpa: Allocator, bytes: []const u8) slice.Error![]i16 {
    const d = try slice.Decoder.create(gpa, bytes);
    defer d.destroy(gpa);
    const out = try gpa.alloc(i16, @as(usize, d.head().frames) * d.head().channels);
    errdefer gpa.free(out);
    if (try d.read(out) != d.head().frames) return error.Damaged;
    return out;
}

/// Encode the whole sound with one setting.
pub fn sliceOf(arena: Allocator, sound: Sound, rate: u32, loop: ?slice.Loop, s: Setting) Error![]u8 {
    const n = sound.frames();
    // The loop, or else the whole sound, gets a whole number of frames. This changes the pitch by less than
    // half a frame over that length, and the seam stays exact.
    const from: u32, const to: u32 = if (loop) |l| .{ l.end - l.start, framesAt(l.end - l.start, rate, s.rate) } else .{ n, framesAt(n, rate, s.rate) };
    const frames: u32 = framesAt(n, from, to);
    var head: slice.Head = .{ .channels = sound.channels, .rate = s.rate, .coder_rate = s.coder_rate, .packet_frames = s.coder_rate / 1000 * packet_ms, .skip = 0, .frames = frames };
    if (loop) |l| {
        const start: u32 = @intCast(@as(u64, l.start) * to / from);
        head.loop = .{ .start = start, .end = start + to };
        head.frames = @max(head.frames, start + to);
    }

    var code: c_int = 0;
    const e = opus_encoder_create(@intCast(s.coder_rate), @intCast(sound.channels), @backingInt(s.coder), &code) orelse return error.OutOfMemory;
    defer opus_encoder_destroy(e);
    var lookahead: c_int = 0;
    for ([_]c_int{
        opus_encoder_ctl(e, set_bitrate, @as(c_int, @intCast(@min(max_coder_bitrate, @as(u64, s.bitrate) * s.coder_rate / s.rate)))),
        opus_encoder_ctl(e, set_complexity, @as(c_int, 10)),
        // A hard attack may take many bits. With the constraint that a live stream needs, music is a fifth larger.
        opus_encoder_ctl(e, set_vbr_constraint, @as(c_int, 0)),
        opus_encoder_ctl(e, set_lsb_depth, @as(c_int, 16)),
        opus_encoder_ctl(e, get_lookahead, &lookahead),
    }) |r| if (r != 0) return error.Encoder;

    // Before a joined sound its end sounds, so that the coder is in the middle of the music at frame 0.
    const lead: u32 = if (sound.joined) head.packet_frames else 0;
    head.skip = @as(u32, @intCast(lookahead)) + lead;
    const count = head.packets();
    const step = @as(f64, @floatFromInt(from)) / @as(f64, @floatFromInt(to));
    const pcm = try resample.resample(arena, sound, -@as(f64, @floatFromInt(lead)) * step, from, to, count * head.packet_frames);
    const packets = try arena.alloc([]const u8, count);
    var buffer: [slice.max_packet_bytes]u8 = undefined;
    for (packets, 0..) |*p, i| {
        const len = opus_encode(e, pcm[i * head.packet_frames * sound.channels ..].ptr, @intCast(head.packet_frames), &buffer, buffer.len);
        if (len <= 0) return error.Encoder;
        p.* = try arena.dupe(u8, buffer[0..@intCast(len)]);
    }
    return slice.write(arena, head, packets);
}
