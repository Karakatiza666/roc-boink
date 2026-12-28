//! Tests of audio.zig on the silent device, which gives its samples to a `Tape`.

const std = @import("std");
const audio_zig = @import("audio.zig");
const sys = @import("sys.zig");
const Audio = audio_zig.Audio;
const testing = std.testing;
const heap = sys.heap;

const never: std.atomic.Value(bool) = .init(false);

/// What the player hears: the peak of each side since `reset`, and how often it was silent.
const Tape = struct {
    lock: sys.Lock = .{},
    peak: [2]f32 = .{ 0, 0 },
    frames: u64 = 0,
    /// The longest silence after the first sound, in frames.
    gap: u64 = 0,
    quiet: u64 = 0,
    heard: bool = false,

    fn hear(ctx: ?*anyopaque, frames: [*]const f32, count: u32) callconv(.c) void {
        const t: *Tape = @ptrCast(@alignCast(ctx.?));
        t.lock.lock();
        defer t.lock.unlock();
        for (0..count) |i| {
            const left = @abs(frames[2 * i]);
            const right = @abs(frames[2 * i + 1]);
            t.peak = .{ @max(t.peak[0], left), @max(t.peak[1], right) };
            t.quiet = if (@max(left, right) > 0.001) 0 else t.quiet + 1;
            if (t.quiet == 0) t.heard = true;
            if (t.heard) t.gap = @max(t.gap, t.quiet);
        }
        t.frames += count;
    }

    fn reset(t: *Tape) void {
        t.lock.lock();
        defer t.lock.unlock();
        t.* = .{ .lock = t.lock };
    }

    fn read(t: *Tape) Tape {
        t.lock.lock();
        defer t.lock.unlock();
        return t.*;
    }

    /// Wait until a sound is there.
    fn waitForSound(t: *Tape) !void {
        for (0..200) |_| {
            if (t.read().peak[0] > 0.05) return;
            sys.sleepMs(10);
        }
        return error.TestNoSound;
    }

    /// Wait until 50 ms were silent.
    fn waitForSilence(t: *Tape) !void {
        for (0..200) |_| {
            if (t.read().quiet > 2400) return;
            sys.sleepMs(10);
        }
        return error.TestNoSilence;
    }
};

fn openWith(tape: *Tape, layout: []const u8) !*Audio {
    return Audio.open(heap, layout, .{ .silent = true, .tap = &Tape.hear, .tap_ctx = tape });
}

fn loadFile(a: *Audio, file: []const u8, mode: Audio.Mode) !Audio.Loaded {
    return a.load(try heap.dupe(u8, file), mode, &never);
}

/// A play of a clip with voice 5, no position.
fn playBytes(clip: u32, looped: bool, gain: f32) [21 * 4]u8 {
    const one: u32 = @bitCast(@as(f32, 1));
    const words = [21]u32{ 1, 0x0014_0001, 5, clip, 0, if (looped) 3 else 2, 0, 0, 0, @bitCast(gain), one, 0, 0, 0, 0, 0, 128, 0, 0, 0, 0 };
    return @bitCast(words);
}

const stop_all: [16 + 4]u8 = @bitCast([5]u32{ 1, 0x0004_0006, 10, 1, 0x7fffffff });

const tone = @embedFile("testdata/tone.ogg");
const long = @embedFile("testdata/long.ogg");

/// Returns when the device stands.
fn interrupt(a: *Audio) !void {
    a.interrupt(true);
    for (0..500) |_| {
        if (!a.runs.load(.acquire)) return;
        sys.sleepMs(10);
    }
    return error.TestDeviceRuns;
}

fn waitForClips(a: *Audio, count: u32) !void {
    for (0..200) |_| {
        a.clips_lock.lock();
        const now = a.clip_count;
        a.clips_lock.unlock();
        if (now == count) return;
        sys.sleepMs(10);
    }
    return error.TestClipsStay;
}

test "a decoded clip and a stream sound, and free gives their memory back" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    for ([_]struct { []const u8, Audio.Mode }{ .{ long, .decode }, .{ long, .stream }, .{ tone, .stream } }) |x| {
        const clip = try loadFile(a, x[0], x[1]);
        try testing.expect(clip.ns > 100 * std.time.ns_per_ms);
        try testing.expect(a.clip_bytes > 0);
        a.post(&playBytes(clip.id, true, 1));
        try tape.waitForSound();
        // It goes on past the end of the file with no gap. A keeper that is late by 1 s would give one.
        sys.sleepMs(@intCast(@min(1500, clip.ns / std.time.ns_per_ms + 200)));
        try testing.expect(tape.read().gap < 480);
        a.free(clip.id);
        a.free(clip.id);
        try tape.waitForSilence();
        try waitForClips(a, 0);
        try testing.expectEqual(0, a.clip_bytes);
        tape.reset();
    }
    // Plays of a clip that is gone, and of none.
    a.post(&playBytes(1, false, 1));
    a.post(&playBytes(0, false, 1));
    a.free(77);
}

test "a one-shot ends" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    for ([_]Audio.Mode{ .auto, .stream }) |mode| {
        const clip = try loadFile(a, tone, mode);
        try testing.expectEqual(@intFromBool(mode == .stream), a.stream_count);
        a.post(&playBytes(clip.id, false, 1));
        try tape.waitForSound();
        try tape.waitForSilence();
        tape.reset();
    }
}

test "sounds that are no sounds" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    try testing.expectError(error.UnknownFormat, loadFile(a, "0123456789ABCDEF", .auto));
    try testing.expectError(error.UnknownFormat, loadFile(a, "", .auto));
    try testing.expectError(error.Cut, loadFile(a, tone[0 .. tone.len - 1], .auto));
    const stop: std.atomic.Value(bool) = .init(true);
    try testing.expectError(error.Stopped, a.load(try heap.dupe(u8, tone), .auto, &stop));
    try testing.expectEqual(0, a.clip_count);
    try testing.expectError(error.BadLayout, Audio.open(heap, "abcd", .{ .silent = true }));
    const large = try heap.alloc(u8, audio_zig.max_post + 1);
    defer heap.free(large);
    try testing.expectError(error.TooLong, Audio.open(heap, large, .{ .silent = true }));
}

test "the budget of the clips, and 4095 clips at once" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    a.clip_bytes = audio_zig.max_clip_bytes - 1000;
    try testing.expectError(error.Full, loadFile(a, tone, .decode));
    try testing.expectError(error.Full, loadFile(a, tone, .stream));
    a.clip_bytes = 0;
    var ids: [4095]u32 = undefined;
    for (&ids) |*id| id.* = (try loadFile(a, wav(), .decode)).id;
    try testing.expectError(error.TooManyClips, loadFile(a, wav(), .decode));
    for (ids) |id| a.free(id);
    try waitForClips(a, 0);
    const again = try loadFile(a, wav(), .decode);
    for (ids) |id| try testing.expect(id != again.id);
    // The next slot is that of a clip that is still there.
    a.made = again.id + 4095;
    const next = try loadFile(a, wav(), .decode);
    try testing.expect(next.id % 4096 != again.id % 4096);
}

/// Four frames of silence.
fn wav() []const u8 {
    return "RIFF\x2c\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x80\xbb\x00\x00\x00\x77\x01\x00\x02\x00\x10\x00data\x08\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00";
}

test "the clock runs evenly with the time of the frames" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    var last: u64 = 0;
    const from = sys.nowNs();
    var first: u64 = 0;
    for (0..40) |i| {
        const now = sys.nowNs();
        const s = a.state(now);
        try testing.expectEqual(2, s[0]);
        try testing.expectEqual(1, s[1]);
        const ns = s[2] | @as(u64, s[3]) << 32;
        try testing.expect(ns >= last);
        last = ns;
        if (i == 10) first = ns -| (now - from);
        if (i > 10) {
            const drift = @as(i64, @intCast(ns -| (now - from))) - @as(i64, @intCast(first));
            try testing.expect(@abs(drift) < 250 * std.time.ns_per_ms);
        }
        sys.sleepMs(10);
    }
    try testing.expect(last > 200 * std.time.ns_per_ms);
}

test "a hidden app stands, and goes on where it was" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    const clip = try loadFile(a, long, .stream);
    a.post(&playBytes(clip.id, true, 1));
    try tape.waitForSound();
    a.hide(true);
    a.hide(true);
    for (0..500) |_| {
        if (!a.runs.load(.acquire)) break;
        sys.sleepMs(10);
    } else return error.TestDeviceRuns;
    const parked = tape.read();
    try testing.expect(parked.quiet > 0);
    const clock = a.state(sys.nowNs());
    sys.sleepMs(100);
    try testing.expectEqual(parked.frames, tape.read().frames);
    try testing.expectEqual(clock, a.state(sys.nowNs()));
    a.hide(false);
    tape.reset();
    try tape.waitForSound();
    try testing.expectEqual(clock[1], a.state(sys.nowNs())[1]);
    // An interruption stops it at once, also while the app is shown.
    try interrupt(a);
    const frames = tape.read().frames;
    sys.sleepMs(60);
    try testing.expectEqual(frames, tape.read().frames);
    a.interrupt(false);
    tape.reset();
    try tape.waitForSound();
    a.openAgain();
    sys.sleepMs(100);
    tape.reset();
    try tape.waitForSound();
}

test "posts that find no place raise the epoch after a reset" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    const clip = try loadFile(a, tone, .decode);
    a.post(&playBytes(clip.id, true, 1));
    try tape.waitForSound();
    // A device that stands reads nothing.
    try interrupt(a);
    const large = try heap.alloc(u8, audio_zig.max_post);
    defer heap.free(large);
    @memset(large, 0);
    a.post(large);
    try testing.expect(!a.lost_posts);
    while (!a.lost_posts) a.post(large[0..4]);
    try testing.expectEqual(1, a.state(sys.nowNs())[1]);
    // A clip that comes now is not lost.
    const other = try loadFile(a, tone, .decode);
    try testing.expect(a.late.items.len == 1);
    a.interrupt(false);
    for (0..200) |_| {
        if (a.state(sys.nowNs())[1] == 2) break;
        sys.sleepMs(10);
    }
    try testing.expectEqual(2, a.state(sys.nowNs())[1]);
    // The reset has ended the loop. The new clip plays.
    try tape.waitForSilence();
    tape.reset();
    a.post(&playBytes(other.id, true, 1));
    try tape.waitForSound();
    a.post(&stop_all);
    try tape.waitForSilence();
    // A post that is too long is no loss.
    const longer = try heap.alloc(u8, audio_zig.max_post + 4);
    defer heap.free(longer);
    a.post(longer);
    try testing.expectEqual(2, a.state(sys.nowNs())[1]);
}

test "a post does not pass a clip that waits for a place" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    try interrupt(a);
    const large = try heap.alloc(u8, audio_zig.max_post);
    defer heap.free(large);
    @memset(large, 0);
    a.post(large);
    // It leaves 24 bytes: enough for a short post, and too few for a clip.
    a.post(large[0 .. large.len - 24]);
    _ = try loadFile(a, tone, .decode);
    try testing.expectEqual(1, a.late.items.len);
    a.post(large[0..4]);
    try testing.expect(a.lost_posts);
}

const Poster = struct {
    a: *Audio,
    seed: u64,

    fn run(p: *Poster) void {
        var prng: std.Random.DefaultPrng = .init(p.seed);
        const random = prng.random();
        for (0..60) |_| {
            const clip = loadFile(p.a, if (random.boolean()) tone else long, random.enumValue(Audio.Mode)) catch continue;
            for (0..random.uintLessThan(u32, 6)) |_| {
                p.a.post(&playBytes(clip.id, random.boolean(), 0.5));
                if (random.uintLessThan(u32, 4) == 0) sys.sleepMs(random.uintLessThan(u32, 12));
            }
            var noise: [400]u8 = undefined;
            random.bytes(&noise);
            noise[0..4].* = .{ 1, 0, 0, 0 };
            p.a.post(noise[0..random.uintAtMost(usize, noise.len)]);
            p.a.hide(random.uintLessThan(u32, 5) == 0);
            p.a.free(clip.id);
            _ = p.a.state(sys.nowNs());
        }
    }
};

test "loads, posts, frees and hides from three threads at once" {
    var tape: Tape = .{};
    const a = try openWith(&tape, "");
    defer a.close();
    var posters: [3]Poster = undefined;
    var threads: [3]sys.Thread = undefined;
    for (&threads, &posters, 1..) |*t, *p, seed| {
        p.* = .{ .a = a, .seed = seed };
        t.* = try .spawn(Poster, Poster.run, p);
    }
    for (threads) |t| t.join();
    a.hide(false);
    try waitForClips(a, 0);
    try testing.expectEqual(0, a.clip_bytes);
    try testing.expectEqual(0, a.stream_count);
}
