//! Tests of the sounds in the Opus format: exact times, damaged input, the source files, and the same bytes on each
//! machine.
const std = @import("std");
const slice = @import("slice.zig");
const encode = @import("encode.zig");
const source = @import("source.zig");
const sound = @import("sound.zig");
const measure = @import("measure.zig");
const decode = @import("media_decode");
const testing = std.testing;
const expect = testing.expect;

comptime {
    _ = @import("libm.zig");
    _ = @import("exact.zig");
    _ = @import("resample.zig");
}

/// Tones with a new pitch each tenth of a second, and a click at the start of each. Integers only.
fn melody(arena: std.mem.Allocator, frames: u32, channels: u32, rate: u32) ![]i16 {
    const out = try arena.alloc(i16, frames * channels);
    for (0..frames) |i| {
        const note = i / (rate / 10);
        const in_note: i64 = @intCast(i % (rate / 10));
        const period: i64 = @intCast(rate / (200 + 60 * (note * 5 % 7)));
        for (0..channels) |c| {
            const place = @mod(in_note * (@as(i64, @intCast(c)) + 1), period);
            const triangle = @abs(place * 4 - 2 * period) * 8000;
            out[i * channels + c] = @intCast(@divTrunc(@as(i64, @intCast(triangle)), period) - 8000);
        }
    }
    return out;
}

fn all(arena: std.mem.Allocator, bytes: []const u8) ![]i16 {
    return encode.decodeAll(arena, bytes);
}

/// The distance in frames at which `got` fits best on `want`.
fn shiftOf(want: []const i16, got: []const i16) i32 {
    var best: i32 = 0;
    var best_sum: i64 = std.math.minInt(i64);
    var d: i32 = -400;
    while (d <= 400) : (d += 1) {
        var sum: i64 = 0;
        for (want, 0..) |w, i| {
            const at = @as(i64, @intCast(i)) + d;
            if (at >= 0 and at < got.len) sum += @as(i64, w) * got[@intCast(at)];
        }
        if (sum > best_sum) {
            best_sum = sum;
            best = d;
        }
    }
    return best;
}

test "a sound starts and ends on its frame, for each rate and coder" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]u32{ 8000, 11025, 22050, 44100, 48000 }) |rate| {
        const frames = rate / 2 + 123;
        const samples = try melody(a, frames, 1, rate);
        for ([_]u32{ 8000, 16000, 24000, 48000 }) |coder_rate| for (std.enums.values(encode.Coder)) |coder| {
            // `encode` never makes a sound slower for libopus.
            if (coder_rate * 11 < rate * 10) continue;
            errdefer std.debug.print("rate {d} coder {d} {t}\n", .{ rate, coder_rate, coder });
            const s = try encode.sliceOf(a, .{ .samples = samples, .channels = 1 }, rate, null, .{ .rate = rate, .coder_rate = coder_rate, .coder = coder, .bitrate = 64_000 });
            const got = try all(a, s);
            try testing.expectEqual(frames, got.len);
            // The speech coder is up to an eighth of a ms early.
            const shift = shiftOf(samples, got);
            errdefer std.debug.print("shift {d}\n", .{shift});
            try expect(shift == 0 or (coder == .voice and shift < 0 and -shift * 8000 <= coder_rate));
        };
    }
}

test "the click of a very short sound is at its start, and nothing is before it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var click: [600]i16 = @splat(0);
    for (click[0..40], 0..) |*x, i| x.* = if (i % 8 < 4) 20000 else -20000;
    const made = try encode.encode(a, &click, 1, 24000, null, .normal, .full);
    const got = try all(a, made.bytes);
    try testing.expectEqual(click.len, got.len);
    try testing.expectEqual(0, shiftOf(&click, got));
    try expect(got[1] > 8000);
}

test "a place in the middle sounds as it does without a jump" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 60_000, 2, 24000);
    for (std.enums.values(encode.Coder)) |coder| {
        const s = try encode.sliceOf(a, .{ .samples = samples, .channels = 2 }, 24000, null, .{ .rate = 24000, .coder_rate = 24000, .coder = coder, .bitrate = 48_000 });
        const whole = try all(a, s);
        const d = try slice.Decoder.create(testing.allocator, s);
        defer d.destroy(testing.allocator);
        for ([_]u32{ 0, 1, 479, 480, 5000, 30_001, 59_999, 0, 60_000 }) |frame| {
            try d.seek(frame);
            var part: [2 * 700]i16 = undefined;
            const n = try d.read(&part);
            try testing.expectEqual(@min(700, 60_000 - frame), n);
            for (part[0 .. n * 2], whole[frame * 2 ..][0 .. n * 2]) |x, y| {
                errdefer std.debug.print("{t} from {d}: {d}, without a jump {d}\n", .{ coder, frame, x, y });
                try expect(@abs(@as(i32, x) - y) <= 330);
            }
        }
    }
}

test "a loop has no step at its seam" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // 441 periods of 50 frames.
    const samples = try a.alloc(i16, 22_050);
    for (samples, 0..) |*x, i| x.* = @intFromFloat(12000 * @import("exact.zig").sin(std.math.tau * @as(f64, @floatFromInt(i % 50)) / 50));
    for ([_]?slice.Loop{ null, .{ .start = 5000, .end = 22_050 }, .{ .start = 1000, .end = 21_000 } }) |loop| {
        const made = try encode.encode(a, samples, 1, 44100, loop, .normal, .full);
        const got = try all(a, made.bytes);
        const d = try slice.Decoder.create(a, made.bytes);
        const l = d.head().loop orelse slice.Loop{ .start = 0, .end = d.head().frames };
        try testing.expectEqual(loop == null, d.head().loop == null);
        // The step at the seam against the largest one inside.
        var inside: u32 = 0;
        for (got[1000 .. got.len - 1000 - 1], got[1001 .. got.len - 1000]) |x, y| inside = @max(inside, @abs(@as(i32, y) - x));
        const seam = @abs(@as(i32, got[l.start]) - got[l.end - 1]);
        errdefer std.debug.print("seam {d}, inside {d}\n", .{ seam, inside });
        try expect(seam <= inside * 5 / 4);
        // The loop keeps its place and its length.
        const h = d.head();
        if (loop) |want| {
            const start = @as(u64, l.start) * 44100 / h.rate;
            try expect(start + 6 >= want.start and start <= want.start + 6);
            try expect(@abs(@as(i64, l.end - l.start) * 44100 - @as(i64, want.end - want.start) * h.rate) <= 44100);
        }
    }
}

test "each quality keeps its distance, and a better one costs more" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 44_100, 1, 22050);
    var last: usize = 0;
    for ([_]encode.Quality{ .low, .normal, .high }, [_]f64{ 1.8, 1.1, 0.65 }) |q, most| {
        const made = try encode.encode(a, samples, 1, 22050, null, q, .full);
        try expect(made.distance.total() <= most * 1.05);
        try expect(made.bytes.len > last and made.bytes.len < samples.len);
        last = made.bytes.len;
    }
    // Two equal channels cost as one.
    const two = try a.alloc(i16, samples.len * 2);
    for (samples, 0..) |x, i| two[2 * i ..][0..2].* = .{ x, x };
    try testing.expectEqual(last, (try encode.encode(a, two, 2, 22050, null, .high, .full)).bytes.len);
}

/// The rate in the slice of `samples`, or null when no setting is near the source.
fn rateOf(arena: std.mem.Allocator, samples: []const i16, rate: u32) !?u32 {
    const made = try encode.encode(arena, samples, 1, rate, null, .normal, .full);
    return if (made.is_near) made.setting.rate else null;
}

/// `base` with a tone at `hz`. 0 dB is the loudest one.
fn withTone(arena: std.mem.Allocator, base: []const i16, rate: u32, hz: f64, db: f64) ![]i16 {
    const out = try arena.dupe(i16, base);
    for (out, 0..) |*x, i| x.* += @intFromFloat(@round(32767 * std.math.pow(f64, 10, db / 20) * @sin(2 * std.math.pi * hz * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(rate)))));
    return out;
}

test "a lower rate is only for an empty band" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Each tone is above the band of all lower rates. An ear hears less there from 10 kHz on, so the last two are louder.
    for ([_]struct { rate: u32, hz: f64, db: f64, kept: u32 }{
        .{ .rate = 11_025, .hz = 4_800, .db = -70, .kept = 11_025 },
        .{ .rate = 22_050, .hz = 9_500, .db = -70, .kept = 22_050 },
        .{ .rate = 32_000, .hz = 14_500, .db = -30, .kept = 48_000 },
        .{ .rate = 44_100, .hz = 14_500, .db = -30, .kept = 44_100 },
    }) |c| {
        errdefer std.debug.print("rate {d}\n", .{c.rate});
        const silence = try a.alloc(i16, c.rate);
        @memset(silence, 0);
        const bass = try withTone(a, silence, c.rate, 440, -16);
        try testing.expectEqual(8_000, try rateOf(a, bass, c.rate));
        try testing.expectEqual(c.kept, try rateOf(a, try withTone(a, bass, c.rate, c.hz, c.db), c.rate));
    }
}

test "a missing treble counts the same at each rate" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]u32{ 32_000, 44_100, 48_000 }) |rate| {
        errdefer std.debug.print("rate {d}\n", .{rate});
        const silence = try a.alloc(i16, rate);
        @memset(silence, 0);
        const bass = try withTone(a, silence, rate, 440, -16);
        const d = (try measure.distance(a, try withTone(a, bass, rate, 14_500, -30), bass, 1, rate)).total();
        errdefer std.debug.print("distance {d}\n", .{d});
        try expect(d > 1.8);
    }
}

test "noise keeps its band, and at 32 kHz it goes to 48 kHz" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][2]u32{ .{ 11_025, 11_025 }, .{ 22_050, 22_050 }, .{ 32_000, 48_000 }, .{ 44_100, 44_100 } }) |c| {
        errdefer std.debug.print("rate {d}\n", .{c[0]});
        var prng: std.Random.DefaultPrng = .init(1);
        const noise = try a.alloc(i16, c[0]);
        for (noise) |*x| x.* = prng.random().intRangeAtMost(i16, -5000, 5000);
        try testing.expectEqual(c[1], try rateOf(a, noise, c[0]));
    }
}

test "the measure" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 44_100, 1, 22050);
    try testing.expectEqual(0, (try measure.distance(a, samples, samples, 1, 22050)).total());
    var prng: std.Random.DefaultPrng = .init(3);
    var before: f64 = 0;
    // More noise is further away.
    for ([_]i32{ 10, 100, 1000 }) |loud| {
        const noisy = try a.dupe(i16, samples);
        for (noisy) |*x| x.* +|= @intCast(prng.random().intRangeAtMost(i32, -loud, loud));
        const d = (try measure.distance(a, samples, noisy, 1, 22050)).total();
        errdefer std.debug.print("noise {d}: {d}, before {d}\n", .{ loud, d, before });
        try expect(d > before);
        before = d;
    }
    try expect(before > 3);
}

test "the same source gives these bytes on each machine" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var hash: std.hash.Crc32 = .init();
    for ([_]u32{ 11025, 16000, 44100 }, 1..) |rate, i| {
        const samples = try melody(a, rate, @intCast(1 + i % 2), rate);
        const made = try encode.encode(a, samples, @intCast(1 + i % 2), rate, null, .normal, .full);
        hash.update(made.bytes);
        hash.update(std.mem.sliceAsBytes(try all(a, made.bytes)));
    }
    // The lossy source decoders belong to it.
    inline for (.{ "tone.ogg", "long.ogg", "tone.mp3", "low.mp3" }) |name| hash.update(std.mem.sliceAsBytes((try source.read(a, @embedFile(name))).samples));
    // A new version of libopus or of the search changes the number. Then see that the sizes of B14-S are not worse.
    try testing.expectEqual(3599219916, hash.final());
}

test "a damaged slice gives an error or the right length" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 12_000, 2, 24000);
    const s = try encode.sliceOf(a, .{ .samples = samples, .channels = 2 }, 24000, .{ .start = 100, .end = 11_000 }, .{ .rate = 24000, .coder_rate = 24000, .coder = .voice, .bitrate = 32_000 });
    for (0..s.len) |n| try testing.expectError(if (n < slice.magic.len) error.Damaged else error.Cut, slice.Decoder.create(testing.allocator, s[0..n]));
    try testing.expectError(error.Damaged, slice.Decoder.create(testing.allocator, try std.mem.concat(a, u8, &.{ s, "x" })));
    var prng: std.Random.DefaultPrng = .init(9);
    const r = prng.random();
    var opened: u32 = 0;
    for (0..4000) |i| {
        const bad = try testing.allocator.dupe(u8, s);
        defer testing.allocator.free(bad);
        for (0..r.intRangeAtMost(usize, 1, 6)) |_| {
            // Half of the changes hit the head.
            const at = r.uintLessThan(usize, if (r.boolean()) 34 else bad.len);
            bad[at] = r.int(u8);
        }
        if (std.mem.eql(u8, bad, s)) continue;
        if (i % 2 == 0) {
            if (slice.Decoder.create(testing.allocator, bad)) |d| {
                d.destroy(testing.allocator);
                return error.DamageNotFound;
            } else |_| continue;
        }
        // With a right checksum the rest of the checks must hold.
        std.mem.writeInt(u32, bad[8..12], std.hash.Crc32.hash(bad[12..]), .little);
        const d = slice.Decoder.create(testing.allocator, bad) catch continue;
        defer d.destroy(testing.allocator);
        opened += 1;
        var part: [999]i16 = undefined;
        var frames: u64 = 0;
        while (true) {
            const n = d.read(&part) catch break;
            if (n == 0) {
                try testing.expectEqual(d.head().frames, frames);
                break;
            }
            frames += n;
        }
        d.seek(r.int(u32)) catch {};
        _ = d.read(&part) catch {};
    }
    try expect(opened > 200);
}

// ---------------------------------------------------------------- the tool

const Reply = struct { form: sound.Form, ns: u64, note: []const u8, bytes: []const u8 };

fn convert(a: std.mem.Allocator, bytes: []const u8, quality: sound.Quality) !Reply {
    const r = try sound.convert(a, bytes, quality, .quick);
    const note = std.mem.readInt(u32, r[12..16], .little);
    return .{ .form = @fromBackingInt(@intCast(std.mem.readInt(u32, r[0..4], .little))), .ns = std.mem.readInt(u64, r[4..12], .little), .note = r[16..][0..note], .bytes = r[16 + note ..] };
}

/// A WAV file with 16-bit samples, and a `smpl` chunk for a loop. `last` is the last frame of the loop.
fn wavFile(a: std.mem.Allocator, samples: []const i16, channels: u16, rate: u32, loop: ?struct { first: u32, last: u32 }) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    const put = struct {
        fn f(o: *std.ArrayList(u8), al: std.mem.Allocator, comptime T: type, x: T) !void {
            var b: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &b, x, .little);
            try o.appendSlice(al, &b);
        }
    }.f;
    const data: u32 = @intCast(samples.len * 2);
    try out.appendSlice(a, "RIFF");
    try put(&out, a, u32, 36 + data + if (loop != null) @as(u32, 68) else 0);
    try out.appendSlice(a, "WAVEfmt ");
    try put(&out, a, u32, 16);
    try put(&out, a, u16, 1);
    try put(&out, a, u16, channels);
    try put(&out, a, u32, rate);
    try put(&out, a, u32, rate * channels * 2);
    try put(&out, a, u16, channels * 2);
    try put(&out, a, u16, 16);
    try out.appendSlice(a, "data");
    try put(&out, a, u32, data);
    for (samples) |x| try put(&out, a, i16, x);
    if (loop) |l| {
        try out.appendSlice(a, "smpl");
        try put(&out, a, u32, 60);
        for ([_]u32{ 0, 0, 0, 60, 0, 0, 0, 1, 0, 0, 0, l.first, l.last, 0, 0 }) |x| try put(&out, a, u32, x);
    }
    return out.items;
}

test "a WAV file becomes Opus with its length and its loop" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 33_075, 2, 22050);
    const file = try wavFile(a, samples, 2, 22050, .{ .first = 2000, .last = 29_999 });
    const r = try convert(a, file, .normal);
    try testing.expectEqual(.opus, r.form);
    try testing.expectEqual(1_500_000_000, r.ns);
    try testing.expectEqualStrings("", r.note);
    errdefer std.debug.print("{d} of {d} bytes\n", .{ r.bytes.len, file.len });
    try expect(r.bytes.len * 3 < file.len);
    const h = (try slice.Decoder.create(a, r.bytes)).head();
    // 28,000 frames at the rate of the slice.
    try testing.expectEqual((@as(u64, 28_000) * h.rate + 11_025) / 22_050, h.loop.?.end - h.loop.?.start);

    // `exact` keeps the file, and says that the loop is lost.
    const kept = try convert(a, file, .exact);
    try testing.expectEqual(.file, kept.form);
    try testing.expectEqualSlices(u8, file, kept.bytes);
    try expect(std.mem.indexOf(u8, kept.note, "loop") != null);
    // A loop over the whole sound needs no place in the file.
    const whole = try convert(a, try wavFile(a, samples, 2, 22050, .{ .first = 0, .last = 33_074 }), .exact);
    try testing.expectEqualStrings("", whole.note);
}

test "a sound that is smaller without Opus stays" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // A click of 1.5 ms.
    var prng: std.Random.DefaultPrng = .init(1);
    var noise: [12]i16 = undefined;
    for (&noise) |*x| x.* = prng.random().int(i16);
    const file = try wavFile(a, &noise, 1, 8000, null);
    const r = try convert(a, file, .normal);
    try testing.expectEqual(.file, r.form);
    try testing.expectEqual(1_500_000, r.ns);
    try testing.expectEqualSlices(u8, file, r.bytes);
}

test "a file that is lossy already changes only for a clear gain, with a warning" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var kept: u32 = 0;
    inline for (.{ "tone.ogg", "long.ogg", "tone.mp3", "low.mp3" }) |name| {
        const file = @embedFile(name);
        const r = try convert(a, file, .normal);
        errdefer std.debug.print("{s}: {t}, {d} to {d} bytes, {s}\n", .{ name, r.form, file.len, r.bytes.len, r.note });
        if (r.form == .file) {
            kept += 1;
            try testing.expectEqualSlices(u8, file, r.bytes);
            try testing.expectEqualStrings("", r.note);
        } else {
            try expect(r.bytes.len * 10 <= file.len * 7);
            try expect(std.mem.indexOf(u8, r.note, "compressed before") != null);
        }
        const exact = try convert(a, file, .exact);
        try testing.expectEqual(.file, exact.form);
        try testing.expectEqualSlices(u8, file, exact.bytes);
    }
    try expect(kept < 4);
}

/// An Ogg file with a page for each packet.
fn oggOf(a: std.mem.Allocator, packets: []const []const u8, last: u64) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (packets, 0..) |p, i| {
        const is_last = i + 1 == packets.len;
        var head: [27]u8 = @splat(0);
        head[0..4].* = "OggS".*;
        head[5] = if (i == 0) 2 else if (is_last) 4 else 0;
        std.mem.writeInt(u64, head[6..14], if (i < 2) 0 else last, .little);
        std.mem.writeInt(u32, head[18..22], @intCast(i), .little);
        head[26] = @intCast(p.len / 255 + 1);
        try out.appendSlice(a, &head);
        for (0..p.len / 255) |_| try out.append(a, 255);
        try out.append(a, @intCast(p.len % 255));
        try out.appendSlice(a, p);
    }
    decode.resealOgg(out.items);
    return out.items;
}

test "the packets of an Ogg Opus file stay as they are" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 30_000, 1, 48000);
    const s = try encode.sliceOf(a, .{ .samples = samples, .channels = 1 }, 48000, null, .{ .rate = 48000, .coder_rate = 48000, .coder = .music, .bitrate = 150_000 });
    const h = (try slice.Decoder.create(a, s)).head();
    // Take the packets out again.
    var packets: std.ArrayList([]const u8) = .empty;
    var head = "OpusHead\x01\x01\x00\x00\x80\xbb\x00\x00\x00\x00\x00".*;
    std.mem.writeInt(u16, head[10..12], @intCast(h.skip), .little);
    try packets.append(a, &head);
    try packets.append(a, "OpusTags\x00\x00\x00\x00\x01\x00\x00\x00\x0e\x00\x00\x00LOOPSTART=1000\x0f\x00\x00\x00LOOPLENGTH=2000");
    var at: usize = 26;
    var lengths: std.ArrayList(usize) = .empty;
    for (0..h.packets()) |_| {
        const first: usize = s[at];
        at += 1;
        if (first < 252) try lengths.append(a, first) else {
            try lengths.append(a, first + 4 * @as(usize, s[at]));
            at += 1;
        }
    }
    for (lengths.items) |n| {
        try packets.append(a, s[at..][0..n]);
        at += n;
    }
    const file = try oggOf(a, packets.items, h.skip + h.frames);
    const r = try convert(a, file, .low);
    try testing.expectEqual(.opus, r.form);
    try testing.expectEqual(625_000_000, r.ns);
    const d = try slice.Decoder.create(a, r.bytes);
    try testing.expectEqual(slice.Loop{ .start = 1000, .end = 3000 }, d.head().loop.?);
    try testing.expectEqualSlices(i16, try all(a, s), try all(a, r.bytes));

    head[16] = 1;
    const loud = try convert(a, try oggOf(a, packets.items, h.skip + h.frames), .low);
    try testing.expectEqual(.refused, loud.form);
    try expect(std.mem.indexOf(u8, loud.note, "WAV or FLAC") != null);
    for ([_]usize{ 30, 200, file.len / 2, file.len - 1 }) |n| try testing.expectEqual(.refused, (try convert(a, file[0..n], .normal)).form);
    file[file.len / 2] ^= 1;
    try testing.expectEqual(.refused, (try convert(a, file, .normal)).form);
}

/// The CRC of FLAC: highest bit first, from 0.
fn checksum(comptime T: type, polynomial: T, bytes: []const u8) T {
    var crc: T = 0;
    for (bytes) |b| {
        crc ^= @as(T, b) << (@bitSizeOf(T) - 8);
        for (0..8) |_| crc = if (crc >> (@bitSizeOf(T) - 1) == 1) crc << 1 ^ polynomial else crc << 1;
    }
    return crc;
}

/// A FLAC file of whole blocks with samples that are stored as they are.
fn flacFile(a: std.mem.Allocator, samples: []const i16) ![]u8 {
    const block = 192;
    std.debug.assert(samples.len % block == 0);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "fLaC\x80\x00\x00\x22" ++ "\x00\xc0\x00\xc0" ++ "\x00\x00\x00\x00\x00\x00");
    // 20 bits rate, 3 bits channels - 1, 5 bits depth - 1, 36 bits frames.
    var info: [8]u8 = undefined;
    std.mem.writeInt(u64, &info, @as(u64, 24000) << 44 | 15 << 36 | samples.len, .big);
    try out.appendSlice(a, &info);
    try out.appendSlice(a, &(@as([16]u8, @splat(0))));
    for (0..samples.len / block) |i| {
        const from = out.items.len;
        // Block size code 1 (192), rate code 7 (24 kHz), mono, 16 bits.
        try out.appendSlice(a, &.{ 0xff, 0xf8, 0x17, 0x08, @intCast(i) });
        try out.append(a, checksum(u8, 7, out.items[from..]));
        try out.append(a, 2);
        for (samples[i * block ..][0..block]) |x| {
            var b: [2]u8 = undefined;
            std.mem.writeInt(i16, &b, x, .big);
            try out.appendSlice(a, &b);
        }
        var crc: [2]u8 = undefined;
        std.mem.writeInt(u16, &crc, checksum(u16, 0x8005, out.items[from..]), .big);
        try out.appendSlice(a, &crc);
    }
    return out.items;
}

test "a FLAC file becomes Opus, or a WAV file with the same samples" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const samples = try melody(a, 192 * 100, 1, 24000);
    const file = try flacFile(a, samples);
    const r = try convert(a, file, .normal);
    errdefer std.debug.print("{s}\n", .{r.note});
    try testing.expectEqual(.opus, r.form);
    try testing.expectEqual(800_000_000, r.ns);
    const exact = try convert(a, file, .exact);
    try testing.expectEqual(.file, exact.form);
    try testing.expectEqualSlices(u8, try wavFile(a, samples, 1, 24000, null), exact.bytes);
    // A cut file.
    try testing.expectEqual(.refused, (try convert(a, file[0 .. file.len / 2], .normal)).form);
}

test "other files are refused with a reason" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][2][]const u8{
        .{ "", "not a WAV" },
        .{ "\x89PNG\r\n\x1a\n and more", "not a WAV" },
        .{ "fLaC", "damaged" },
        .{ "OggS", "cut off" },
        .{ try wavFile(a, &.{}, 1, 8000, null), "no samples" },
        .{ try wavFile(a, &(@as([12]i16, @splat(1))), 3, 8000, null), "1 or 2 channels" },
    }) |c| {
        const r = try convert(a, c[0], .normal);
        errdefer std.debug.print("{s}: {s}\n", .{ c[1], r.note });
        try testing.expectEqual(.refused, r.form);
        try expect(std.mem.indexOf(u8, r.note, c[1]) != null);
    }
}

/// A click at one frame of each channel. It is the loudest sample also after the coder.
fn clickSlice(arena: std.mem.Allocator, channels: u32, setting: encode.Setting, clicks: []const u32) ![]const u8 {
    const samples = try arena.alloc(i16, 720 * channels);
    @memset(samples, 0);
    for (clicks, 0..) |frame, c| for ([_]i16{ 6000, 14000, 24000, 14000, 6000 }, 0..) |x, i| {
        samples[(frame - 2 + i) * channels + c] = x;
    };
    return encode.sliceOf(arena, .{ .samples = samples, .channels = channels }, setting.rate, null, setting);
}

test "the probes of audio.opus.js are clicks at the frames that it names" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var want: std.ArrayList(u8) = .empty;
    const rows = [_]struct { channels: u32, setting: encode.Setting, clicks: []const u32 }{
        .{ .channels = 2, .setting = .{ .rate = 48000, .coder_rate = 48000, .coder = .music, .bitrate = 24000 }, .clicks = &.{ 300, 433 } },
        .{ .channels = 1, .setting = .{ .rate = 16000, .coder_rate = 16000, .coder = .voice, .bitrate = 12000 }, .clicks = &.{601} },
    };
    try want.appendSlice(arena, "const PROBES = [\n");
    for (rows) |row| {
        const bytes = try clickSlice(arena, row.channels, row.setting, row.clicks);
        const d = try slice.Decoder.create(testing.allocator, bytes);
        defer d.destroy(testing.allocator);
        const out = try arena.alloc(i16, 720 * row.channels);
        try testing.expectEqual(720, try d.read(out));
        for (row.clicks, 0..) |frame, c| {
            var top: usize = 0;
            for (0..720) |i| if (@abs(@as(i32, out[i * row.channels + c])) > @abs(@as(i32, out[top * row.channels + c]))) {
                top = i;
            };
            try testing.expectEqual(frame, top);
        }
        const text = try arena.alloc(u8, std.base64.standard.Encoder.calcSize(bytes.len));
        try want.print(arena, "  ['{s}'", .{std.base64.standard.Encoder.encode(text, bytes)});
        for (row.clicks) |frame| try want.print(arena, ", {d}", .{frame});
        try want.appendSlice(arena, "],\n");
    }
    try want.appendSlice(arena, "];\n");
    if (std.mem.indexOf(u8, @embedFile("audio.opus.js"), want.items) == null) {
        std.debug.print("audio.opus.js needs these lines:\n{s}", .{want.items});
        return error.TestOldProbes;
    }
}
