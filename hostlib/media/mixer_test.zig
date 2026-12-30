//! Tests of the mixer: commands in, samples out, with no device. The command lists of
//! `sound_golden.txt` are a copy of `packages/sound/golden.txt` of rocconstein, whose tests compare
//! the lists that a game posts with the same file.

const std = @import("std");
const mx = @import("mixer.zig");
const testing = std.testing;
const expect = testing.expect;
const block = mx.block;

const rate = 48000;
const golden = @embedFile("sound_golden.txt");

/// A mixer, a list of commands, and all the samples that it gave.
const Rig = struct {
    arena: std.heap.ArenaAllocator,
    m: *mx.Mixer,
    words: std.ArrayList(u32) = .empty,
    left: std.ArrayList(f32) = .empty,
    right: std.ArrayList(f32) = .empty,

    fn start(options: mx.Options) !Rig {
        const m = try testing.allocator.create(mx.Mixer);
        var rig: Rig = .{ .arena = .init(testing.allocator), .m = m };
        try m.init(rig.arena.allocator(), options);
        return rig;
    }

    fn stop(r: *Rig) void {
        r.arena.deinit();
        testing.allocator.destroy(r.m);
    }

    fn add(r: *Rig, words: []const u32) void {
        if (r.words.items.len == 0) r.words.append(r.arena.allocator(), 1) catch unreachable;
        r.words.appendSlice(r.arena.allocator(), words) catch unreachable;
    }

    fn send(r: *Rig) void {
        r.m.post(std.mem.sliceAsBytes(r.words.items));
        r.words.clearRetainingCapacity();
    }

    fn play(r: *Rig, p: Play) void {
        r.add(&.{ 0x0014_0001, p.voice, p.clip, p.bus, @as(u32, @intFromBool(p.loop)) | if (p.at == null) @as(u32, 2) else 0 });
        r.add(&.{ @truncate(p.start_ns), @truncate(p.start_ns >> 32), p.offset_us });
        const at = p.at orelse [3]f32{ p.pan, 0, 0 };
        for ([_]f32{ p.gain, p.rate, p.lowpass, p.send, p.near, p.far, p.doppler }) |x| r.add(&.{bits(x)});
        r.add(&.{p.priority | p.limit << 16});
        for (at) |x| r.add(&.{bits(x)});
        r.add(&.{p.fade_in_ms});
        r.send();
    }

    fn place(r: *Rig, voice: u32, at: [3]f32, gain: f32, speed: f32) void {
        r.add(&.{ 0x0008_0002, 1, voice, bits(at[0]), bits(at[1]), bits(at[2]), bits(gain), bits(speed) });
    }

    fn end(r: *Rig, voice: u32, ns: u64, fade_ms: u32) void {
        r.add(&.{ 0x0005_0003, voice, @truncate(ns), @truncate(ns >> 32), fade_ms });
        r.send();
    }

    fn bus(r: *Rig, number: u32, gain: f32, lowpass: f32, paused: bool, ramp_ms: u32) void {
        r.add(&.{ 0x0006_0004, number, bits(gain), bits(lowpass), @intFromBool(paused), ramp_ms });
        r.send();
    }

    fn run(r: *Rig, blocks: usize) void {
        for (0..blocks) |_| {
            var l: [block]f32 = undefined;
            var o: [block]f32 = undefined;
            r.m.render(&l, &o);
            r.left.appendSlice(r.arena.allocator(), &l) catch unreachable;
            r.right.appendSlice(r.arena.allocator(), &o) catch unreachable;
        }
    }

    /// Forget the samples so far, and render.
    fn fresh(r: *Rig, blocks: usize) []const f32 {
        r.left.clearRetainingCapacity();
        r.right.clearRetainingCapacity();
        r.run(blocks);
        return r.left.items;
    }

    fn clip(r: *Rig, id: u32, samples: []const i16, channels: u32, speed: u32) void {
        r.m.setClip(id, .{ .frames = @intCast(samples.len / channels), .channels = channels, .rate = speed, .samples = samples.ptr });
        r.m.clipReady(id);
    }

    /// A clip of a sine with whole waves, at half of full scale.
    fn sine(r: *Rig, id: u32, hz: f64, seconds: f64, speed: u32) void {
        r.clip(id, wave(r.arena.allocator(), hz, seconds, speed, 0), 1, speed);
    }

    const Play = struct {
        voice: u32 = 1,
        clip: u32 = 1,
        bus: u32 = 0,
        loop: bool = false,
        /// Null: no position, only `pan`.
        at: ?[3]f32 = null,
        pan: f32 = 0,
        start_ns: u64 = 0,
        offset_us: u32 = 0,
        gain: f32 = 1,
        rate: f32 = 1,
        lowpass: f32 = 0,
        send: f32 = 0,
        near: f32 = 1,
        far: f32 = 50,
        doppler: f32 = 0,
        priority: u32 = 128,
        limit: u32 = 0,
        fade_in_ms: u32 = 0,
    };
};

fn bits(x: f32) u32 {
    return @bitCast(x);
}

fn wave(gpa: std.mem.Allocator, hz: f64, seconds: f64, speed: u32, phase: f64) []i16 {
    const n: usize = @intFromFloat(@round(seconds * @as(f64, @floatFromInt(speed))));
    const out = gpa.alloc(i16, n) catch unreachable;
    for (out, 0..) |*s, i| s.* = @intFromFloat(@round(16384 * @sin(std.math.tau * (hz * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(speed)) + phase))));
    return out;
}

/// The amplitude of the sine of this frequency in `x`, with a Hann window.
fn tone(x: []const f32, hz: f64) f64 {
    var re: f64 = 0;
    var im: f64 = 0;
    const n: f64 = @floatFromInt(x.len);
    for (x, 0..) |s, i| {
        const t: f64 = @floatFromInt(i);
        const w = 1 - @cos(std.math.tau * t / n);
        re += w * s * @cos(std.math.tau * hz * t / rate);
        im += w * s * @sin(std.math.tau * hz * t / rate);
    }
    return 2 * @sqrt(re * re + im * im) / n;
}

/// The frequency of a sine, from its first and its last rise through 0.
fn pitch(x: []const f32) f64 {
    var first: ?f64 = null;
    var last: f64 = 0;
    var waves: f64 = -1;
    for (x[1..], x[0 .. x.len - 1], 0..) |b, a, i| if (a < 0 and b >= 0) {
        last = @as(f64, @floatFromInt(i)) + a / (a - b);
        first = first orelse last;
        waves += 1;
    };
    return waves * rate / (last - first.?);
}

/// The largest bend of the curve: a jump of the level or a corner. A sine of amplitude `a` and
/// angular step `w` has at most `a * w * w`.
fn bend(x: []const f32) f32 {
    var most: f32 = 0;
    for (x[2..], x[1 .. x.len - 1], x[0 .. x.len - 2]) |c, b, a| most = @max(most, @abs(c - 2 * b + a));
    return most;
}

fn peak(x: []const f32) f32 {
    var most: f32 = 0;
    for (x) |s| most = @max(most, @abs(s));
    return most;
}

/// No click in a sine of 440 Hz at half scale, whose own bend is 0.0012 per side. A cut of it bends by up to 0.35.
const smooth = 0.006;
/// The sine itself bends so much where it starts and where it ends.
const start_bend = 0.0204;
/// The delay of the limiter.
const delay = 64;
const side = std.math.sqrt1_2;

fn near(want: f64, got: f64, tolerance: f64) !void {
    if (@abs(want - got) <= tolerance) return;
    std.debug.print("expected {d} +- {d}, found {d}\n", .{ want, tolerance, got });
    return error.TestExpectedApproxEqAbs;
}

fn quieter(limit: f32, got: f32) !void {
    if (got <= limit) return;
    std.debug.print("expected at most {d}, found {d}\n", .{ limit, got });
    return error.TestTooLoud;
}

/// The bytes of a line of the golden file.
fn listOf(name: []const u8, out: []u8) []const u8 {
    var lines = std.mem.tokenizeScalar(u8, golden, '\n');
    while (lines.next()) |line| {
        var parts = std.mem.tokenizeScalar(u8, line, ' ');
        if (!std.mem.eql(u8, parts.next().?, name)) continue;
        var n: usize = 0;
        while (parts.next()) |hex| : (n += 4) _ = std.fmt.hexToBytes(out[n..][0..4], hex) catch unreachable;
        return out[0..n];
    }
    unreachable;
}

// ---------------------------------------------------------------- one voice

test "a clip at its own rate passes unchanged, from the exact frame of its start time" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    const samples = r.m.clips[1].clip.samples.?;
    // Frame 1000 of the mixer lies inside block 7.
    r.play(.{ .start_ns = 1000 * std.time.ns_per_s / rate });
    r.run(20);
    try quieter(0, peak(r.left.items[0 .. 1000 + delay]));
    for (0..1000) |i| {
        const want = @as(f32, @floatFromInt(samples[i])) / 32768 * @as(f32, side);
        try near(want, r.left.items[1000 + delay + i], 1e-6);
        try near(want, r.right.items[1000 + delay + i], 1e-6);
    }
}

test "shots each 100 ms start less than a sample from their times" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    const tick = [_]i16{ 20, 20 };
    r.clip(1, &tick, 1, rate);
    for (0..10) |i| r.play(.{ .voice = @intCast(i + 1), .start_ns = 1 + i * 100_000_000 });
    r.run(400);
    for (0..10) |i| {
        const at = i * 4800 + delay;
        try expect(r.left.items[at] > 0 and (at == 0 or r.left.items[at - 1] == 0));
    }
}

test "the pitch follows the rate of the clip and the rate of the voice" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 2, 44100);
    r.sine(2, 440, 2, 22050);
    r.play(.{ .clip = 1 });
    r.run(300);
    try near(440, pitch(r.left.items[256..]), 0.01);
    try near(0.5 * side, tone(r.left.items[256..], 440), 0.001);
    r.play(.{ .clip = 2, .rate = 1.5 });
    r.run(8);
    try near(660, pitch(r.fresh(300)), 0.01);
}

test "a clip ends at its length, and a loop goes on with no click at the loop point" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    // 0.1 s are 44 whole waves, so the loop fits.
    r.sine(1, 440, 0.1, 44100);
    r.play(.{ .voice = 1 });
    r.run(60);
    try expect(peak(r.left.items[0 .. 4800 + delay]) > 0.3);
    try quieter(1e-4, peak(r.left.items[4800 + delay + 3 ..]));
    try expect(r.m.count == 0);
    try quieter(start_bend, bend(r.left.items));
    r.play(.{ .voice = 1, .loop = true });
    r.run(1);
    const x = r.fresh(1000);
    try near(440, pitch(x), 0.01);
    try quieter(0.0014, bend(x));
    // A loop shorter than a block.
    r.play(.{ .voice = 2, .clip = 2, .loop = true });
    try expect(r.m.count == 1);
    r.sine(2, 1000, 0.001, rate);
    r.end(1, 0, 0);
    r.play(.{ .voice = 2, .clip = 2, .loop = true });
    r.run(8);
    try near(1000, pitch(r.fresh(200)), 0.01);
}

test "a loop in the middle: the start once, then the loop, and without a loop the end too" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    // Each frame knows its number.
    var ramp: [1000]i16 = undefined;
    for (&ramp, 0..) |*x, i| x.* = @intCast(i * 16);
    r.m.setClip(1, .{ .frames = ramp.len, .channels = 1, .rate = rate, .samples = &ramp, .loop = .{ .start = 300, .end = 900 } });
    r.m.clipReady(1);
    const frameAt = struct {
        fn f(rig: *Rig, i: usize) f64 {
            return rig.left.items[i] * 32768 / 16;
        }
    }.f;
    r.play(.{ .voice = 1, .loop = true, .pan = -1 });
    r.run(30);
    for (0..3500) |i| try near(@floatFromInt(if (i < 900) i else 300 + (i - 900) % 600), frameAt(&r, delay + i), 0.01);
    // A start behind the end of the loop is a place in the loop: 1650 is 300 + 750 % 600.
    r.play(.{ .voice = 1, .loop = true, .pan = -1, .offset_us = 34_375 });
    const from = r.left.items.len;
    r.run(8);
    for (500..800) |i| try near(@floatFromInt(300 + (150 + i) % 600), frameAt(&r, from + delay + i), 0.01);
    // A voice without a loop goes on behind frame 900 and ends at frame 1000, where it fades.
    r.play(.{ .voice = 1, .pan = -1 });
    const last = r.left.items.len;
    r.run(12);
    try near(890, frameAt(&r, last + delay + 890), 0.01);
    try expect(frameAt(&r, last + delay + 950) > 300 and frameAt(&r, last + delay + 1000) == 0);
    try expect(r.m.count == 0);
    // A loop that is not inside the clip is the whole clip.
    for ([_]mx.Loop{ .{}, .{ .start = 5, .end = 5 }, .{ .start = 0, .end = 1001 }, .{ .start = 900, .end = 200 } }) |l| try testing.expectEqual(mx.Loop{ .start = 0, .end = 1000 }, l.of(1000));
}

test "a clip that starts or ends far from 0 gives no click, and a quiet edge stays as it is" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    // A cosine starts and ends at its top.
    r.clip(1, wave(r.arena.allocator(), 440, 0.05, rate, 0.25), 1, rate);
    r.run(2);
    r.play(.{});
    r.run(40);
    try quieter(0.012, bend(r.left.items));
    r.sine(2, 440, 1, rate);
    const cut = r.fresh(1).len;
    // A start in the middle of a wave.
    r.play(.{ .clip = 2, .offset_us = 100_568 });
    r.run(40);
    try expect(cut == block and r.m.count == 1);
    try quieter(0.012, bend(r.left.items));
}

test "stop, replace, stop all and free fade out with no click" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .loop = true });
    r.run(10);
    r.end(1, 0, 0);
    r.run(4);
    try expect(r.m.count == 0);
    try quieter(smooth, bend(r.left.items[200..]));

    r.play(.{ .loop = true });
    r.run(2);
    _ = r.fresh(8);
    // The new voice takes the number, and the old one fades out under it.
    r.play(.{ .loop = true, .clip = 1, .gain = 0.1 });
    try expect(r.m.count == 2);
    r.run(10);
    try expect(r.m.count == 1);
    try near(0.05 * side, tone(r.left.items[r.left.items.len - 512 ..], 440), 0.005);

    r.play(.{ .voice = 7, .loop = true, .fade_in_ms = 10 });
    r.run(10);
    r.add(&.{ 0x0004_0006, 10, 2, 0x7fffffff });
    r.send();
    r.run(5);
    try expect(r.m.count == 1);
    r.m.freeClip(1);
    try expect(r.m.nextFreed() == null);
    r.run(10);
    try expect(r.m.nextFreed().? == 1 and r.m.nextFreed() == null and r.m.count == 0);
    try quieter(2 * smooth, bend(r.left.items));
    // The clip is gone, also for a play that comes late.
    r.play(.{});
    try expect(r.m.count == 0);
}

test "a fade of 100 ms ends after 100 ms, and a stop with a time waits for it" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .loop = true });
    r.end(1, 100_000_000, 100);
    r.run(200);
    const x = r.left.items;
    try near(0.5 * side, peak(x[4800 - 200 ..][0..200]), 0.002);
    // Half way the curve of equal power is at 0.707.
    try near(0.5 * side * side, peak(x[7200 + delay - 55 ..][0..110]), 0.02);
    try expect(peak(x[9600 + delay - 400 ..][0..200]) > 0.005);
    try quieter(0, peak(x[9600 + delay ..]));
    try quieter(0.0014, bend(x[200..]));
}

test "a crossfade of two tracks keeps the power" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.sine(2, 3000, 1, rate);
    r.play(.{ .voice = 1, .clip = 1, .loop = true });
    r.end(1, 200_000_000, 500);
    r.play(.{ .voice = 2, .clip = 2, .loop = true, .start_ns = 200_000_000, .fade_in_ms = 500 });
    r.run(400);
    for ([_]usize{ 5000, 12000, 21000, 30000, 40000 }) |at| {
        var power: f64 = 0;
        for (r.left.items[at..][0..2400]) |s| power += s * s;
        try near(0.0625, power / 2400, 0.004);
    }
}

test "gain and pitch move with no click at 30 changes per second" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .loop = true });
    for (0..30) |i| {
        r.place(1, .{ 0, 0, 0 }, if (i % 2 == 0) 0.2 else 1, 1);
        r.send();
        r.run(12);
    }
    try quieter(0.0025, bend(r.left.items[200..]));
    r.place(1, .{ 0, 0, 0 }, 1, 2);
    r.send();
    r.run(50);
    try near(880, pitch(r.fresh(100)), 0.05);
}

// ---------------------------------------------------------------- places

test "a sound on the right is on the right, also for a turned ear and a moving sound" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .at = .{ 10, 0, 0 }, .far = 1000, .loop = true });
    r.run(20);
    try quieter(1e-6, peak(r.left.items));
    try expect(peak(r.right.items) > 0.48);
    // The ear turns to the right: the sound is ahead of it.
    r.add(&.{ 0x000A_0005, 0, 0, 0, 0, 0, bits(1), bits(1), 0, 0 });
    r.send();
    r.run(40);
    _ = r.fresh(20);
    try near(peak(r.left.items), peak(r.right.items), 0.001);
    r.place(1, .{ 0, 0, -10 }, 1, 1);
    r.send();
    r.run(40);
    _ = r.fresh(20);
    try quieter(0.001, peak(r.right.items));
    try expect(peak(r.left.items) > 0.48);
}

test "the pan of a sound without a position: equal power for one channel, balance for two" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    const flat: [2000]i16 = @splat(16384);
    r.clip(1, &flat, 1, rate);
    r.clip(2, &flat, 2, rate);
    for ([_][5]f32{ .{ -1, 1, 0, 1, 0 }, .{ 0, side, side, 1, 1 }, .{ 0.5, 0.38268, 0.92388, 0.5, 1 }, .{ 1, 0, 1, 0, 1 } }) |row| {
        for ([_]u32{ 1, 2 }) |clip| {
            r.play(.{ .clip = clip, .pan = row[0] });
            _ = r.fresh(4);
            try near(0.5 * row[2 * clip - 1], r.left.items[400], 1e-4);
            try near(0.5 * row[2 * clip], r.right.items[400], 1e-4);
            r.end(1, 0, 0);
            r.run(4);
        }
    }
}

test "the gain falls in a line from near to far, and a stereo clip with a position is one source" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    const flat: [96000]i16 = @splat(16384);
    r.clip(1, &flat, 2, rate);
    for ([_][2]f32{ .{ 0, 1 }, .{ 10, 1 }, .{ 20, 0.75 }, .{ 40, 0.25 }, .{ 50, 0 }, .{ 60, 0 } }) |row| {
        r.play(.{ .at = .{ 0, 0, -row[0] }, .near = 10, .far = 50 });
        const x = r.fresh(4);
        try near(0.5 * row[1] * side, x[400], 1e-4);
        r.end(1, 0, 0);
        r.run(4);
    }
}

test "the Doppler effect: a sound that comes near is higher, and a jump changes nothing" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 1000, 1, rate);
    r.play(.{ .at = .{ 0, 0, -400 }, .far = 100000, .doppler = 1, .loop = true });
    // 34.3 units per second, in steps of 6 blocks.
    var z: f32 = -400;
    for (0..120) |_| {
        z += 34.3 * 6.0 * block / @as(f32, rate);
        r.place(1, .{ 0, 0, z }, 1, 1);
        r.send();
        r.run(6);
    }
    try near(1000 * 343.0 / (343 - 34.3), pitch(r.left.items[20000..]), 1);
    try quieter(0.009, bend(r.left.items[200..]));
    r.run(100);
    try near(1000, pitch(r.fresh(100)), 0.05);
    r.place(1, .{ 0, 0, 5000 }, 1, 1);
    r.send();
    try near(1000, pitch(r.fresh(100)), 1);
}

test "a sound behind the ear loses its high tones" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 12000, 1, rate);
    r.play(.{ .at = .{ 0, 0, -10 }, .loop = true });
    r.run(8);
    const ahead = tone(r.fresh(40), 12000);
    r.play(.{ .at = .{ 0, 0, 10 }, .loop = true });
    r.run(8);
    const behind = tone(r.fresh(40), 12000);
    try expect(behind < 0.35 * ahead and behind > 0.1 * ahead);
}

test "a sound that goes from the front to behind the ear gives no click" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 200, 1, rate);
    r.play(.{ .at = .{ -10, 0, -0.5 }, .loop = true });
    r.run(8);
    var most: f32 = 0;
    // The low-pass starts at another part of the wave in each turn.
    for (0..20) |i| {
        for ([_]f32{ 0.5, -0.5 }) |z| {
            r.place(1, .{ -10, 0, z }, 1, 1);
            r.send();
            most = @max(most, bend(r.fresh(20 + i % 7)));
        }
    }
    // The wave has a bend of 0.0005. A filter that starts from silence gives 0.4.
    try quieter(0.005, most);
}

test "the low-pass of a voice is 3 dB down at its frequency" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 1000, 1, rate);
    r.sine(2, 8000, 1, rate);
    r.play(.{ .clip = 1, .lowpass = 1000, .loop = true });
    r.run(20);
    try near(0.5 * side * side, tone(r.fresh(40), 1000), 0.005);
    r.play(.{ .clip = 2, .lowpass = 1000, .loop = true });
    r.run(20);
    try quieter(0.01, @floatCast(tone(r.fresh(40), 8000)));
}

// ---------------------------------------------------------------- many voices

fn voiceNumber(m: *mx.Mixer, id: u32) *const mx.Voice {
    return m.find(id).?;
}

test "the best voices are mixed: priority first, then the louder ones, and the others keep their place" {
    var r = try Rig.start(.{ .rate = rate, .mixed = 4 });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    for (1..9) |i| r.play(.{ .voice = @intCast(i), .gain = @as(f32, @floatFromInt(i)) * 0.01, .loop = true, .priority = if (i == 1) 200 else 128 });
    r.run(10);
    for (1..9) |i| try expect((voiceNumber(r.m, @intCast(i)).presence > 0) == (i == 1 or i > 5));
    // All eight have moved by the same time.
    for (2..9) |i| try expect(voiceNumber(r.m, @intCast(i)).place == voiceNumber(r.m, 1).place);
    // A voice comes back when it is loud again, with no click.
    r.place(2, .{ 0, 0, 0 }, 0.3, 1);
    r.send();
    r.run(20);
    try expect(voiceNumber(r.m, 2).presence == 1 and voiceNumber(r.m, 6).presence == 0);
    try quieter(smooth, bend(r.left.items));
}

test "two voices that are almost equal do not take turns" {
    var r = try Rig.start(.{ .rate = rate, .mixed = 1 });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .voice = 1, .gain = 0.5, .loop = true });
    r.run(1);
    r.play(.{ .voice = 2, .gain = 0.5, .loop = true });
    for (0..30) |i| {
        r.place(2, .{ 0, 0, 0 }, if (i % 2 == 0) 0.55 else 0.45, 1);
        r.send();
        r.run(6);
        try expect(voiceNumber(r.m, 1).presence == 1 and voiceNumber(r.m, 2).presence == 0);
    }
}

test "the limit of a clip counts the voices that are mixed, and the newest shot is one of them" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.sine(2, 440, 1, rate);
    r.play(.{ .voice = 100, .clip = 2 });
    for (1..8) |i| {
        r.play(.{ .voice = @intCast(i), .limit = 3 });
        r.run(20);
        try expect(voiceNumber(r.m, @intCast(i)).presence == 1);
        var n: u32 = 0;
        for (1..i + 1) |k| n += @intFromFloat(voiceNumber(r.m, @intCast(k)).presence);
        try expect(n == @min(i, 3));
    }
    try expect(voiceNumber(r.m, 100).presence == 1 and r.m.count == 8);
    // A loop past the limit is heard once it is the louder one: an engine that comes near.
    for (1..8) |i| r.end(@intCast(i), 0, 0);
    r.run(4);
    for (1..5) |i| r.play(.{ .voice = @intCast(i), .limit = 3, .loop = true, .gain = if (i == 4) 0.1 else 0.3 });
    r.run(20);
    try expect(voiceNumber(r.m, 4).presence == 0);
    r.place(4, .{ 0, 0, 0 }, 1, 1);
    r.send();
    r.run(20);
    try expect(voiceNumber(r.m, 4).presence == 1);
}

test "a full table gives up the least voice, and every number is found after many plays and stops" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    for (0..mx.max_voices) |i| r.play(.{ .voice = @intCast(i + 1), .gain = 0.0001 * @as(f32, @floatFromInt(1 + i)), .loop = true });
    r.run(4);
    r.play(.{ .voice = 5000, .loop = true });
    try expect(r.m.count == mx.max_voices and r.m.find(1) == null and r.m.find(2) != null);

    var random = std.Random.DefaultPrng.init(1);
    var live: std.AutoHashMapUnmanaged(u32, void) = .empty;
    r.m.reset();
    r.run(4);
    try expect(r.m.count == 0);
    for (0..20000) |_| {
        const id = random.random().intRangeAtMost(u32, 1, 900);
        if (live.remove(id)) {
            r.end(id, 0, 0);
        } else {
            // It waits, so a stop removes it in the next block.
            r.play(.{ .voice = id, .start_ns = std.math.maxInt(u62) });
            try live.put(r.arena.allocator(), id, {});
        }
        if (random.random().uintLessThan(u32, 50) == 0) {
            r.run(1);
            for (1..901) |k| try expect((r.m.find(@intCast(k)) != null) == live.contains(@intCast(k)));
            try expect(r.m.count == live.count());
        }
        if (!live.contains(id)) r.run(1);
        r.left.clearRetainingCapacity();
        r.right.clearRetainingCapacity();
    }
}

test "voice 0 gets numbers of the mixer" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .voice = 0 });
    r.play(.{ .voice = 0 });
    try expect(r.m.count == 2 and r.m.find(0x80000000) != null and r.m.find(0x80000001) != null);
    // `Speakers.silence` ends only its own voices.
    r.add(&.{ 0x0004_0006, 0, 1, 0x7fffffff });
    r.send();
    r.run(10);
    try expect(r.m.count == 2);
}

// ---------------------------------------------------------------- buses

const Layout = struct {
    words: [256]u32 = undefined,
    n: usize = 1,

    fn bus(l: *Layout, into: u32, gain: f32, play_on: bool) void {
        l.put(&.{ 0x0008_0010, into, bits(gain), @intFromBool(play_on), 0xffffffff, 0, 0, 0 });
    }

    fn put(l: *Layout, words: []const u32) void {
        l.words[0] = 1;
        @memcpy(l.words[l.n..][0..words.len], words);
        l.n += words.len;
    }

    fn bytes(l: *const Layout) []const u8 {
        return std.mem.sliceAsBytes(l.words[0..l.n]);
    }
};

test "gains of a chain of buses multiply, and a bus record replaces the gain of the mix with a ramp" {
    var l: Layout = .{};
    l.bus(0, 0.5, false);
    l.bus(0, 0.5, false);
    l.bus(1, 0.8, false);
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .bus = 2, .loop = true });
    r.run(4);
    try near(0.5 * side * 0.2, tone(r.fresh(80), 440), 1e-3);
    r.bus(2, 1, 0, false, 50);
    r.run(20);
    try near(0.5 * side * 0.25, tone(r.fresh(80), 440), 1e-3);
    try quieter(0.0014, bend(r.left.items));
    // The numbers of a layout that does not exist go to the master.
    r.play(.{ .voice = 2, .bus = 77, .loop = true });
    try expect(voiceNumber(r.m, 2).bus == 0);
}

test "a paused bus freezes its voices and those of the buses that feed it" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.bus(0, 1, false);
    l.bus(1, 1, false);
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .bus = 2, .loop = true });
    r.run(20);
    r.bus(1, 1, 0, true, 0);
    r.run(20);
    try quieter(0, peak(r.fresh(20)));
    const at = voiceNumber(r.m, 1).place;
    r.run(50);
    try expect(voiceNumber(r.m, 1).place == at);
    r.bus(1, 1, 0, false, 0);
    r.run(20);
    try expect(voiceNumber(r.m, 1).place > at);
    try near(0.5 * side, peak(r.left.items[r.left.items.len - 512 ..]), 0.001);
    try quieter(smooth, bend(r.left.items));
}

test "a clip that is freed while its voices wait is given back once" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .voice = 1, .start_ns = 1_000_000_000 });
    r.play(.{ .voice = 2, .start_ns = 1_000_000_000 });
    r.send();
    try expect(r.m.count == 2);
    r.m.freeClip(1);
    try testing.expectEqual(1, r.m.nextFreed());
    try testing.expectEqual(null, r.m.nextFreed());
}

test "a freed clip is gone also when its voice fades out on a bus that freezes" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .loop = true });
    r.run(8);
    r.end(1, 0, 5000);
    r.bus(0, 1, 0, true, 0);
    r.send();
    r.run(40);
    try expect(r.m.count == 0);
    r.m.freeClip(1);
    r.run(1);
    try testing.expectEqual(1, r.m.nextFreed());
}

test "hidden: a bus with Pause freezes in 100 ms, one that plays on does not, also below a paused one" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.bus(0, 1, true);
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    try expect(r.m.playsHidden());
    r.sine(1, 440, 1, rate);
    r.sine(2, 3000, 1, rate);
    r.play(.{ .voice = 1, .clip = 1, .bus = 0, .loop = true });
    r.play(.{ .voice = 2, .clip = 2, .bus = 1, .loop = true });
    r.run(10);
    r.m.setHidden(true);
    r.run(60);
    const x = r.fresh(80);
    try quieter(1e-4, @floatCast(tone(x, 440)));
    try near(0.5 * side, tone(x, 3000), 0.002);
    r.m.setHidden(false);
    r.run(60);
    try near(0.5 * side, tone(r.fresh(80), 440), 0.002);
}

test "ducking: a bus is 9 dB down while the other one sounds, and comes back" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.bus(0, 1, false);
    l.put(&.{ 0x0008_0010, 0, bits(1), 0, 1, bits(-9), bits(30), bits(200) });
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.sine(2, 3000, 0.3, rate);
    r.play(.{ .voice = 1, .clip = 1, .bus = 2, .loop = true });
    r.run(20);
    r.play(.{ .voice = 2, .clip = 2, .bus = 1 });
    r.run(20);
    try near(0.5 * side * 0.35481, tone(r.fresh(80), 440), 0.002);
    r.run(200);
    try near(0.5 * side, tone(r.fresh(80), 440), 0.002);
}

test "the low-pass and the high-pass of a bus, and the low-pass of a bus record" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.put(&.{ 0x0002_0011, bits(1000) });
    l.bus(0, 1, false);
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    r.sine(1, 1000, 1, rate);
    r.play(.{ .bus = 1, .loop = true });
    r.run(20);
    try near(0.5 * side * side, tone(r.fresh(40), 1000), 0.003);

    var h: Layout = .{};
    h.bus(0, 1, false);
    h.put(&.{ 0x0002_0012, bits(1000) });
    var q = try Rig.start(.{ .rate = rate, .layout = h.bytes() });
    defer q.stop();
    q.sine(1, 1000, 1, rate);
    q.sine(2, 100, 1, rate);
    q.play(.{ .loop = true });
    q.run(20);
    try near(0.5 * side * side, tone(q.fresh(40), 1000), 0.003);
    q.play(.{ .loop = true, .clip = 2 });
    q.run(20);
    try quieter(0.005, @floatCast(tone(q.fresh(100), 100)));

    var p = try Rig.start(.{ .rate = rate });
    defer p.stop();
    p.sine(1, 440, 1, rate);
    p.play(.{ .loop = true });
    p.run(20);
    p.bus(0, 1, 440, false, 100);
    p.run(60);
    try near(0.5 * side * side, peak(p.left.items[p.left.items.len - 512 ..]), 0.003);
    p.bus(0, 1, 0, false, 100);
    p.run(60);
    try near(0.5 * side, peak(p.left.items[p.left.items.len - 512 ..]), 0.001);
    try quieter(smooth, bend(p.left.items[200..]));
}

test "the compressor lowers what is above its threshold by its ratio" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.put(&.{ 0x0005_0013, bits(-20), bits(4), bits(1), bits(200) });
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    r.play(.{ .loop = true });
    r.run(200);
    // The peak is at -9.03 dB, so 10.97 dB above the threshold. A quarter of that stays.
    try near(-20 + 10.97 / 4.0, 20 * std.math.log10(tone(r.fresh(100), 440)), 0.5);
    r.play(.{ .gain = 0.1, .loop = true });
    r.run(1000);
    try near(0.05 * side, tone(r.fresh(100), 440), 1e-4);
}

test "a send reaches only the reverb, whose tail falls by 60 dB in its time and then ends" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.bus(0, 1, false);
    l.put(&.{ 0x0003_0014, bits(1), bits(0) });
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    const noise = try r.arena.allocator().alloc(i16, rate);
    var random = std.Random.DefaultPrng.init(3);
    for (noise) |*s| s.* = random.random().intRangeAtMost(i16, -8000, 8000);
    r.clip(1, noise, 1, rate);
    r.play(.{ .send = 0 });
    r.run(100);
    const dry = level(r.fresh(200));
    r.end(1, 0, 0);
    r.run(4);
    try quieter(0, peak(r.fresh(200)));
    r.play(.{ .send = 1 });
    r.run(180);
    const both = level(r.fresh(150));
    const wet = @sqrt(both * both - dry * dry);
    try expect(wet > 0.5 * dry and wet < 2 * dry);
    r.end(1, 0, 0);
    r.run(3);
    const early = level(r.fresh(20));
    r.run(168);
    const later = level(r.fresh(20));
    // 188 blocks are 0.501 s.
    try near(-30, 20 * std.math.log10(later / early), 4);
    r.run(700);
    try quieter(0, peak(r.fresh(10)));
}

fn level(x: []const f32) f64 {
    var sum: f64 = 0;
    for (x) |s| sum += @as(f64, s) * s;
    return @sqrt(sum / @as(f64, @floatFromInt(x.len)));
}

test "the limiter holds loud sums below full scale and leaves the rest unchanged" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    r.sine(1, 440, 1, rate);
    for (1..11) |i| r.play(.{ .voice = @intCast(i), .loop = true });
    r.run(200);
    try quieter(0.9801, peak(r.left.items));
    // It turns the sum down and does not cut its tops: almost no third harmonic.
    const x = r.left.items[r.left.items.len - 9600 ..];
    try expect(tone(x, 1320) < 0.02 * tone(x, 440));
    for (2..11) |i| r.end(@intCast(i), 0, 0);
    r.run(600);
    try near(0.5 * side, peak(r.fresh(20)), 1e-4);
}

fn repeat(comptime words: []const u32, comptime n: usize) [words.len * n]u32 {
    var out: [words.len * n]u32 = undefined;
    for (&out, 0..) |*w, i| w.* = words[i % words.len];
    return out;
}

test "a layout with a mistake is refused" {
    const m = try testing.allocator.create(mx.Mixer);
    defer testing.allocator.destroy(m);
    const gpa = testing.failing_allocator;
    @setEvalBranchQuota(10_000);
    const Case = struct { mx.LayoutError, []const u32 };
    const bus0 = [_]u32{ 0x0008_0010, 0, 0, 0, 0xffffffff, 0, 0, 0 };
    for ([_]Case{
        .{ error.NotALayout, &.{2} },
        .{ error.NotALayout, &.{1} },
        .{ error.NotALayout, &.{ 1, 0x0007_0010, 0, 0, 0, 0, 0, 0 } },
        .{ error.NotALayout, &([_]u32{1} ++ bus0 ++ .{0x0009_0010}) },
        .{ error.NotALayout, &([_]u32{1} ++ bus0 ++ .{0x0001_0011}) },
        .{ error.EffectBeforeBus, &.{ 1, 0x0002_0011, 0 } },
        .{ error.WrongBus, &([_]u32{1} ++ bus0 ++ .{ 0x0008_0010, 1, 0, 0, 0xffffffff, 0, 0, 0 }) },
        .{ error.WrongBus, &([_]u32{1} ++ bus0 ++ .{ 0x0008_0010, 0, 0, 0, 2, 0, 0, 0 }) },
        .{ error.WrongBus, &([_]u32{1} ++ bus0 ++ .{ 0x0008_0010, 0, 0, 0, 1, 0, 0, 0 }) },
        .{ error.TooManyBuses, &([_]u32{1} ++ repeat(&bus0, mx.max_buses + 1)) },
        .{ error.TooManyEffects, &([_]u32{1} ++ bus0 ++ repeat(&.{ 0x0002_0011, 0 }, mx.max_effects + 1)) },
    }) |case| try testing.expectError(case[0], m.init(gpa, .{ .rate = rate, .rings = 0, .layout = std.mem.sliceAsBytes(case[1]) }));
    // A record that a later version adds is skipped.
    try m.init(gpa, .{ .rate = rate, .rings = 0, .layout = std.mem.sliceAsBytes(&([_]u32{1} ++ bus0 ++ .{ 0x0002_0099, 5 })) });
    try expect(m.bus_count == 1);
}

// ---------------------------------------------------------------- the lists of the engine

test "each golden list of the engine does what it says" {
    var bytes: [512]u8 = undefined;
    var r = try Rig.start(.{ .rate = rate, .layout = listOf("mix-standard", &bytes) });
    defer r.stop();
    try expect(r.m.bus_count == 5 and r.m.buses[2].gain.now == @as(f32, @bitCast(@as(u32, 0x3f19999a))));
    r.sine(7, 440, 1, rate);
    r.sine(8, 660, 1, rate);

    r.m.post(listOf("play-loop", &bytes));
    r.run(1);
    var v = voiceNumber(r.m, 1);
    try expect(v.clip == 7 and v.bus == 2 and v.looped and v.placed and v.gain.now == 0.5 and v.rate.now == 2);
    try expect(v.lowpass_hz == 500 and v.send == 0.25 and v.near == 2 and v.far == 40 and v.doppler == 1 and v.priority == 200 and v.limit == 3);
    try testing.expectEqual([3]f32{ 1, 2, 3 }, v.at.now());

    r.m.post(listOf("ear", &bytes));
    r.m.post(listOf("place", &bytes));
    r.run(40);
    v = voiceNumber(r.m, 1);
    try testing.expectEqual([3]f32{ 4, 5, 6 }, v.at.now());
    try expect(v.gain.now == 0.5 and v.rate.now == 2);
    try testing.expectEqual([3]f32{ 1, 2, 10 }, r.m.ear.now());
    try testing.expectEqual([3]f32{ 1, 0, 0 }, r.m.ear_right.now());
    try testing.expectEqual([3]f32{ 0, 0, -1 }, r.m.ear_forward.now());

    r.m.post(listOf("bus", &bytes));
    r.run(40);
    try expect(r.m.buses[3].paused and r.m.buses[3].gain.now == 0.5);
    try near(1000, std.math.exp2(r.m.buses[3].octave.now), 0.1);

    // The cue has the number 1 too, and waits for its time.
    r.m.post(listOf("play-cue", &bytes));
    try expect(voiceNumber(r.m, 1).clip == 8 and voiceNumber(r.m, 1).start_ns == 5_008_000_000 and !voiceNumber(r.m, 1).looped);
    r.m.post(listOf("stop", &bytes));
    r.run(1);
    try expect(r.m.find(1) == null);

    r.m.post(listOf("play-loop", &bytes));
    r.run(10);
    r.m.post(listOf("stop-all", &bytes));
    r.run(36);
    try expect(r.m.count == 1);
    r.run(3);
    try expect(r.m.count == 0);

    // The music starts at 5 s, and changes at 5.5 s with a crossfade of 250 ms.
    r.m.post(listOf("music-start", &bytes));
    r.m.post(listOf("music-cross", &bytes));
    for ([_]struct { u64, [2]?bool }{ .{ 4_900, .{ false, false } }, .{ 5_400, .{ true, false } }, .{ 5_600, .{ true, true } }, .{ 5_800, .{ null, true } } }) |row| {
        while (r.m.clockNs() < row[0] * std.time.ns_per_ms) r.run(1);
        for (row[1], 1..) |playing, id| {
            const found = r.m.find(@intCast(id));
            try expect((found == null) == (playing == null));
            if (playing) |p| try expect((found.?.state == .playing) == p);
        }
    }
}

// ---------------------------------------------------------------- streams

/// Fills the rings as a decoder does, with a sine that knows its frame.
const Decoder = struct {
    serial: u32 = 0,
    at: u64 = 0,

    fn run(d: *Decoder, ring: *mx.Ring, samples: []const i16, most: u32) void {
        const want = ring.request() orelse return;
        if (want.serial != d.serial) {
            d.* = .{ .serial = want.serial, .at = want.from };
            ring.begin(want.serial);
        }
        var n = @min(ring.space(), most);
        while (n > 0) {
            if (d.at == samples.len) {
                if (!want.looped) return ring.end();
                d.at = 0;
            }
            const part = @min(n, samples.len - d.at);
            ring.write(samples[d.at..][0..part], 1);
            d.at += part;
            n -= @intCast(part);
        }
    }
};

test "a stream sounds as the same clip in memory, over many rounds of its ring and its loop" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    const samples = wave(r.arena.allocator(), 441, 1, 44100, 0);
    r.clip(1, samples, 1, 44100);
    r.m.setClip(2, .{ .frames = @intCast(samples.len), .channels = 1, .rate = 44100, .samples = null });
    var d: Decoder = .{};
    r.play(.{ .voice = 1, .clip = 1, .loop = true, .pan = -1 });
    r.play(.{ .voice = 2, .clip = 2, .loop = true, .pan = 1 });
    const ring = &r.m.rings[voiceNumber(r.m, 2).ring.?];
    d.run(ring, samples, 8192);
    for (0..2000) |i| {
        d.run(ring, samples, if (i % 3 == 0) 512 else 4096);
        r.run(1);
    }
    // At the start, only the loop in memory has a frame before its first one.
    for (r.left.items[delay + 2 ..], r.right.items[delay + 2 ..]) |a, b| try near(a, b, 1e-6);
    try expect(peak(r.left.items) > 0.49);
    r.end(2, 0, 0);
    r.run(5);
    try expect(ring.request() == null and !r.m.ring_busy[0]);
}

test "a stream starts at its offset, and ends at its last frame" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    const samples = wave(r.arena.allocator(), 440, 1, rate, 0);
    r.m.setClip(2, .{ .frames = rate, .channels = 1, .rate = rate, .samples = null });
    var d: Decoder = .{};
    r.play(.{ .voice = 2, .clip = 2, .offset_us = 900_000 });
    const ring = &r.m.rings[0];
    try expect(ring.request().?.from == 43200 and !ring.request().?.looped);
    // Nothing sounds before the decoder gave samples.
    r.run(5);
    try quieter(0, peak(r.left.items));
    for (0..60) |_| {
        d.run(ring, samples, 8192);
        r.run(1);
    }
    try quieter(0, peak(r.left.items[5 * block + 4800 + delay ..]));
    try expect(peak(r.left.items[5 * block + 4000 ..]) > 0.3 and r.m.count == 0);
}

test "a stream whose decoder is late fades out and in, and loses no samples" {
    var r = try Rig.start(.{ .rate = rate });
    defer r.stop();
    const samples = wave(r.arena.allocator(), 440, 1, rate, 0);
    r.m.setClip(2, .{ .frames = rate, .channels = 1, .rate = rate, .samples = null });
    var d: Decoder = .{};
    r.play(.{ .voice = 2, .clip = 2, .loop = true });
    d.run(&r.m.rings[0], samples, 6000);
    r.run(100);
    try quieter(0, peak(r.left.items[60 * block ..]));
    const stood = voiceNumber(r.m, 2).place;
    try expect(stood >> 32 > 5000 and stood >> 32 <= 6000);
    d.run(&r.m.rings[0], samples, 20000);
    r.run(100);
    try near(0.5 * side, peak(r.left.items[r.left.items.len - 1000 ..]), 0.001);
    try quieter(smooth, bend(r.left.items[200..]));
}

test "more streams than rings: a voice waits for a free ring" {
    var r = try Rig.start(.{ .rate = rate, .rings = 1 });
    defer r.stop();
    r.m.setClip(1, .{ .frames = rate, .channels = 1, .rate = rate, .samples = null });
    r.play(.{ .voice = 1 });
    r.play(.{ .voice = 2 });
    r.run(2);
    try expect(voiceNumber(r.m, 1).ring != null and voiceNumber(r.m, 2).ring == null);
    r.end(1, 0, 0);
    r.run(2);
    try expect(voiceNumber(r.m, 2).ring != null);
}

// ---------------------------------------------------------------- the host side

test "a play waits for a clip that is not ready, and reset ends all voices and commands" {
    var l: Layout = .{};
    l.bus(0, 0.5, false);
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes() });
    defer r.stop();
    const samples = wave(r.arena.allocator(), 440, 1, rate, 0);
    r.m.setClip(1, .{ .frames = rate, .channels = 1, .rate = rate, .samples = samples.ptr });
    r.play(.{});
    r.run(5);
    try quieter(0, peak(r.left.items));
    r.m.clipReady(1);
    r.run(5);
    try expect(peak(r.left.items) > 0.1);
    r.bus(0, 1, 500, true, 0);
    r.m.reset();
    r.run(20);
    try expect(r.m.count == 0 and !r.m.buses[0].paused and r.m.buses[0].gain.now == 0.5 and r.m.buses[0].octave.now == r.m.openOctave());
}

test "the clock counts the frames, at 44100 too" {
    var r = try Rig.start(.{ .rate = 44100 });
    defer r.stop();
    r.run(1000);
    try expect(r.m.clockNs() == 128000 * @as(u64, std.time.ns_per_s) / 44100);
}

test "random and cut lists never read past their end, and the samples stay finite" {
    var l: Layout = .{};
    l.bus(0, 1, false);
    l.put(&.{ 0x0003_0014, bits(0.5), bits(0.5) });
    l.bus(0, 1, true);
    l.put(&.{ 0x0005_0013, bits(-20), bits(4), bits(1), bits(200) });
    var r = try Rig.start(.{ .rate = rate, .layout = l.bytes(), .mixed = 16 });
    defer r.stop();
    r.sine(1, 440, 0.1, rate);
    r.sine(2, 5000, 0.001, 22050);
    r.m.setClip(3, .{ .frames = rate, .channels = 2, .rate = rate, .samples = null });
    var source = std.Random.DefaultPrng.init(7);
    const random = source.random();
    const lengths = [_]u32{ 0, 0x14, 8, 5, 6, 10, 4, 2 };
    const odd = [_]f32{ 0, 1, -1, 0.5, 1e30, -1e30, std.math.nan(f32), std.math.inf(f32), 1e-30, 440 };
    for (0..6000) |_| {
        for (0..random.uintLessThan(usize, 6)) |_| {
            const op = random.uintLessThan(u32, 8);
            const length = if (random.uintLessThan(u32, 20) == 0) random.uintLessThan(u32, 30) else lengths[op];
            r.add(&.{op | length << 16});
            for (1..@max(length, 1)) |k| r.add(&.{switch (random.uintLessThan(u32, 4)) {
                0 => bits(odd[random.uintLessThan(usize, odd.len)]),
                1 => random.int(u32),
                else => if (k < 5) random.uintLessThan(u32, 5) else bits(random.float(f32) * 4),
            }});
        }
        if (r.words.items.len > 0) {
            const bytes = std.mem.sliceAsBytes(r.words.items);
            // An own allocation, so that a read past the end is found.
            const copy = try testing.allocator.dupe(u8, bytes[0 .. bytes.len - random.uintLessThan(usize, 5)]);
            defer testing.allocator.free(copy);
            r.m.post(copy);
            r.words.clearRetainingCapacity();
        }
        if (random.uintLessThan(u32, 100) == 0) r.m.setHidden(random.boolean());
        r.run(1);
    }
    for (r.left.items, r.right.items) |a, b| try expect(@abs(a) <= 1 and @abs(b) <= 1);
    r.m.setHidden(false);
    r.m.reset();
    r.run(2000);
    try expect(r.m.count == 0);
    try quieter(0, peak(r.fresh(5)));
}

// ---------------------------------------------------------------- stored samples

test "the scene of mixer_scene.txt gives its stored samples" {
    const scene = @embedFile("mixer_scene.txt");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = try a.create(mx.Mixer);
    var left: [240][block]f32 = undefined;
    var right: [240][block]f32 = undefined;
    var done: u32 = 0;
    var checked: u32 = 0;
    var lines = std.mem.tokenizeScalar(u8, scene, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const name = fields.next().?;
        if (name[0] == '#') continue;
        if (std.mem.eql(u8, name, "layout")) {
            try m.init(a, .{ .rate = rate, .layout = try hexWords(a, &fields) });
        } else if (std.mem.eql(u8, name, "clip")) {
            var n: [5]u32 = undefined;
            for (&n) |*x| x.* = try std.fmt.parseInt(u32, fields.next().?, 10);
            const id, const frames, const channels, const clip_rate, const step = n;
            const samples = try a.alloc(i16, frames * channels);
            for (samples, 0..) |*s, i| s.* = @intCast(@divFloor(@as(i32, @intCast(i / channels * step * (i % channels + 1) % 65536)) - 32768, 2));
            m.setClip(id, .{ .frames = frames, .channels = channels, .rate = clip_rate, .samples = samples.ptr });
            m.clipReady(id);
        } else if (std.mem.eql(u8, name, "post")) {
            const at = try std.fmt.parseInt(u32, fields.next().?, 10);
            try expect(done <= at);
            while (done < at) : (done += 1) m.render(&left[done], &right[done]);
            m.post(try hexWords(a, &fields));
        } else {
            while (done < left.len) : (done += 1) m.render(&left[done], &right[done]);
            const n = try std.fmt.parseInt(u32, fields.next().?, 10);
            for ([_]*const [block]f32{ &left[n], &right[n] }) |samples| for ([_]usize{ 0, 43, 86, 127 }) |i| {
                const want = try std.fmt.parseFloat(f32, fields.next().?);
                try testing.expectApproxEqAbs(want, samples[i] * 32768, 1.5);
                checked += 1;
            };
        }
    }
    try testing.expectEqual(48 * 8, checked);
}

fn hexWords(a: std.mem.Allocator, fields: *std.mem.TokenIterator(u8, .scalar)) ![]const u8 {
    var words: std.ArrayList(u32) = .empty;
    while (fields.next()) |f| try words.append(a, try std.fmt.parseInt(u32, f, 16));
    return std.mem.sliceAsBytes(words.items);
}
