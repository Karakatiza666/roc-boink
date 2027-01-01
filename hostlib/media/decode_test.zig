//! Tests of the sound decoders on the files of `testdata/` (make.c says what they hold) and on WAV
//! files made here.

const std = @import("std");
const decode = @import("decode.zig");
const Decoder = decode.Decoder;
const testing = std.testing;
const expect = testing.expect;
const gpa = testing.allocator;

const File = struct { name: []const u8, bytes: []const u8, channels: u32, rate: u32, frames: u64, loss: f64 = 0.03 };
const files = [_]File{
    .{ .name = "tone.ogg", .bytes = @embedFile("testdata/tone.ogg"), .channels = 2, .rate = 44100, .frames = 17640 },
    .{ .name = "long.ogg", .bytes = @embedFile("testdata/long.ogg"), .channels = 1, .rate = 22050, .frames = 264600, .loss = 0.08 },
    .{ .name = "tone.mp3", .bytes = @embedFile("testdata/tone.mp3"), .channels = 2, .rate = 48000, .frames = 19200 },
    .{ .name = "low.mp3", .bytes = @embedFile("testdata/low.mp3"), .channels = 1, .rate = 22050, .frames = 8820 },
};

/// The sine of the test files, 440 Hz or 660 Hz at half of full scale.
fn wave(frame: usize, rate: u32, channel: usize) f64 {
    const hz: f64 = if (channel == 0) 440 else 660;
    return 0.5 * @sin(std.math.tau * hz * @as(f64, @floatFromInt(frame)) / @as(f64, @floatFromInt(rate)));
}

fn all(d: Decoder) ![]i16 {
    const out = try gpa.alloc(i16, (d.frames + 10) * d.channels);
    errdefer gpa.free(out);
    var n: usize = 0;
    // Parts of an odd size, as a stream reads them.
    while (true) {
        const got = try d.read(out[n * d.channels ..][0..@min(1111 * d.channels, out.len - n * d.channels)]);
        if (got == 0) break;
        n += got;
    }
    try testing.expectEqual(d.frames, n);
    return gpa.realloc(out, n * d.channels);
}

/// The largest distance of the samples from the sines.
fn distance(samples: []const i16, d: Decoder) f64 {
    var most: f64 = 0;
    for (samples, 0..) |s, i| most = @max(most, @abs(@as(f64, @floatFromInt(s)) / 32768 - wave(i / d.channels, d.rate, i % d.channels)));
    return most;
}

test "each file gives its sines in place, from the first frame to the last" {
    for (files) |f| {
        errdefer std.debug.print("{s}\n", .{f.name});
        const d = try Decoder.open(f.bytes);
        defer d.close();
        try testing.expectEqual(f.channels, d.channels);
        try testing.expectEqual(f.rate, d.rate);
        try testing.expectEqual(f.frames, d.frames);
        const samples = try all(d);
        defer gpa.free(samples);
        const far = distance(samples, d);
        errdefer std.debug.print("off by {d}\n", .{far});
        try expect(far < f.loss);
    }
}

test "after a seek a file goes on as in one read" {
    for (files) |f| {
        errdefer std.debug.print("{s}\n", .{f.name});
        const d = try Decoder.open(f.bytes);
        defer d.close();
        const samples = try all(d);
        defer gpa.free(samples);
        var part: [1000]i16 = undefined;
        for ([_]u32{ 0, 1, 1234, @intCast(f.frames - 1500), 0, 3000 }) |frame| {
            errdefer std.debug.print("frame {d}\n", .{frame});
            // Also with a decoder of its own, as each voice of a stream has.
            const other = try d.again(f.bytes);
            defer other.close();
            try other.seek(frame);
            try testing.expectEqual(1000 / f.channels, try other.read(&part));
            for (part, samples[frame * f.channels ..][0..1000]) |a, b| try expect(@abs(@as(i32, a) - b) <= 1);
            try d.seek(frame);
            const n = try d.read(&part);
            try testing.expectEqual(1000 / f.channels, n);
            for (part, samples[frame * f.channels ..][0..1000]) |a, b| try expect(@abs(@as(i32, a) - b) <= 1);
        }
    }
}

test "a file that is cut at any place gives an error" {
    for (files) |f| {
        for (0..f.bytes.len) |n| {
            // Of a large file each seventh byte, and all ends of a page.
            if (f.bytes.len > 10_000 and n % 7 != 0 and !std.mem.startsWith(u8, f.bytes[n..], "OggS")) continue;
            if (Decoder.open(f.bytes[0..n])) |d| {
                d.close();
                std.debug.print("{s} cut to {d} bytes opens\n", .{ f.name, n });
                return error.TestUnexpectedResult;
            } else |_| {}
        }
    }
}

test "an Ogg file with any changed byte gives an error" {
    const bytes = try gpa.dupe(u8, files[0].bytes);
    defer gpa.free(bytes);
    for (bytes) |*b| {
        b.* ^= 0x10;
        defer b.* ^= 0x10;
        try testing.expectError(error.Damaged, @as(decode.Error!Decoder, Decoder.open(bytes)) catch |e| switch (e) {
            error.Damaged => e,
            // The magic of the file, a length, or the number of the stream.
            error.UnknownFormat, error.Cut, error.Unsupported => error.Damaged,
            else => e,
        });
    }
}

fn joined(parts: []const []const u8) ![]u8 {
    return std.mem.concat(gpa, u8, parts);
}

test "an Ogg file with a lost page, or with a second stream, gives an error" {
    const long = files[1].bytes;
    // The last page, and the one before it.
    const last = std.mem.lastIndexOf(u8, long, "OggS").?;
    const before = std.mem.lastIndexOf(u8, long[0..last], "OggS").?;
    const lost = try joined(&.{ long[0..before], long[last..] });
    defer gpa.free(lost);
    try testing.expectError(error.Damaged, Decoder.open(lost));
    const twice = try joined(&.{ files[0].bytes, files[0].bytes });
    defer gpa.free(twice);
    try testing.expectError(error.Unsupported, Decoder.open(twice));
}

test "an MP3 file whose frames change the rate gives an error" {
    // Both without the first frame, which has the number of the others.
    const tone = files[2].bytes[std.mem.indexOfPos(u8, files[2].bytes, 4, files[2].bytes[0..2]).?..];
    const low = files[3].bytes[std.mem.indexOfPos(u8, files[3].bytes, 4, files[3].bytes[0..2]).?..];
    (try Decoder.open(tone)).close();
    (try Decoder.open(low)).close();
    const both = try joined(&.{ tone, low });
    defer gpa.free(both);
    try testing.expectError(error.Damaged, Decoder.open(both));
}

test "an MP3 file with a changed frame header gives an error, and other changes decode without a fault" {
    const bytes = try gpa.dupe(u8, files[3].bytes);
    defer gpa.free(bytes);
    var refused: u32 = 0;
    for (bytes) |*b| {
        b.* ^= 0x55;
        defer b.* ^= 0x55;
        const d = Decoder.open(bytes) catch {
            refused += 1;
            continue;
        };
        defer d.close();
        var out: [4096]i16 = undefined;
        while (true) if ((d.read(&out) catch break) == 0) break;
    }
    // 18 frames, each with 3 bytes that must be right.
    errdefer std.debug.print("{d} changes were refused\n", .{refused});
    try expect(refused >= 18 * 3);
}

test "random changes with right checksums never read or write out of bounds" {
    var source = std.Random.DefaultPrng.init(11);
    const random = source.random();
    for (files) |f| {
        const bytes = try gpa.alloc(u8, f.bytes.len);
        defer gpa.free(bytes);
        for (0..if (f.bytes.len > 10_000) 60 else 300) |_| {
            @memcpy(bytes, f.bytes);
            for (0..random.intRangeAtMost(u32, 1, 8)) |_| bytes[random.uintLessThan(usize, bytes.len)] = random.int(u8);
            if (f.bytes[0] == 'O') decode.resealOgg(bytes);
            const d = Decoder.open(bytes) catch continue;
            defer d.close();
            var out: [4096]i16 = undefined;
            var left: u32 = 200;
            while (left > 0) : (left -= 1) if ((d.read(&out) catch break) == 0) break;
            d.seek(@intCast(d.frames / 2)) catch continue;
            _ = d.read(&out) catch continue;
        }
    }
}

/// A WAV file of the test sine in frames of `bits`, 32 with `float`.
fn wav(bits: u16, float: bool, channels: u16, frames: u32) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    const rate = 8000;
    const wide = bits / 8;
    const size = frames * channels * wide;
    try w.writeAll("RIFF");
    try w.writeInt(u32, 36 + 10 + size, .little);
    try w.writeAll("WAVE");
    // A chunk that the decoder skips, with a padding byte.
    try w.writeAll("LIST\x01\x00\x00\x00x\x00fmt \x10\x00\x00\x00");
    try w.writeInt(u16, if (float) 3 else 1, .little);
    try w.writeInt(u16, channels, .little);
    try w.writeInt(u32, rate, .little);
    try w.writeInt(u32, @as(u32, rate) * channels * wide, .little);
    try w.writeInt(u16, channels * wide, .little);
    try w.writeInt(u16, bits, .little);
    try w.writeAll("data");
    try w.writeInt(u32, size, .little);
    for (0..frames * channels) |i| {
        const x = wave(i / channels, rate, i % channels);
        if (float) {
            try w.writeInt(u32, @bitCast(@as(f32, @floatCast(x))), .little);
        } else if (bits == 8) {
            try w.writeByte(@intFromFloat(@round(x * 127) + 128));
        } else {
            const v: i32 = @intFromFloat(@round(x * 0x7fffffff));
            const b = std.mem.toBytes(v);
            try w.writeAll(b[4 - wide ..]);
        }
    }
    return out.toOwnedSlice();
}

test "WAV files of 8, 16, 24 and 32 bits and of floats" {
    for ([_]struct { u16, bool, u16, f64 }{ .{ 8, false, 1, 0.01 }, .{ 16, false, 2, 1e-4 }, .{ 24, false, 1, 1e-4 }, .{ 32, false, 2, 1e-4 }, .{ 32, true, 1, 1e-4 } }) |row| {
        errdefer std.debug.print("{d} bits, float {}\n", .{ row[0], row[1] });
        const bytes = try wav(row[0], row[1], row[2], 4000);
        defer gpa.free(bytes);
        const d = try Decoder.open(bytes);
        defer d.close();
        try expect(d.frames == 4000 and d.channels == row[2] and d.rate == 8000);
        const samples = try all(d);
        defer gpa.free(samples);
        try expect(distance(samples, d) < row[3]);
        try d.seek(77);
        var one: [2]i16 = undefined;
        _ = try d.read(one[0..row[2]]);
        try testing.expectEqual(samples[77 * row[2]], one[0]);
    }
}

test "a WAV file that is cut, has no samples, too many channels or a wrong header gives an error" {
    const bytes = try wav(16, false, 2, 100);
    defer gpa.free(bytes);
    for (0..bytes.len) |n| try expect(if (Decoder.open(bytes[0..n])) |_| false else |_| true);
    const size_at = bytes.len - 400 - 4;
    for ([_]struct { usize, u8, decode.Error }{
        .{ size_at + 1, 0xff, error.Cut }, // the data chunk
        .{ 4, 0xff, error.Cut }, // the whole file
        .{ 22, 0x77, error.Damaged }, // the name of the format chunk
        .{ size_at - 4, 0, error.Damaged }, // the name of the data chunk
        .{ 30, 9, error.Unsupported }, // a format of no decoder
        .{ 8, 'X', error.UnknownFormat },
    }) |row| {
        const old = bytes[row[0]];
        bytes[row[0]] = row[1];
        defer bytes[row[0]] = old;
        if (Decoder.open(bytes)) |d| {
            d.close();
            std.debug.print("byte {d}\n", .{row[0]});
            return error.TestUnexpectedResult;
        } else |e| try testing.expectEqual(row[2], e);
    }
    const none = try wav(16, false, 1, 0);
    defer gpa.free(none);
    try testing.expectError(error.NoSamples, Decoder.open(none));
    const many = try wav(16, false, 6, 10);
    defer gpa.free(many);
    try testing.expectError(error.TooManyChannels, Decoder.open(many));
}

test "other files are of no known format, and the text of an error says so" {
    for ([_][]const u8{ "", "O", "hello", "\x89PNG\r\n\x1a\n........", "fLaC\x00\x00\x00\x22", "\xff\xfb\x90", "\xff\xfb\x90\x00 and no more", "RIFF\x10\x00\x00\x00AVI ...." }) |bytes| {
        if (Decoder.open(bytes)) |_| return error.TestUnexpectedResult else |e| try testing.expectEqual(error.UnknownFormat, e);
    }
    try expect(std.mem.indexOf(u8, decode.message(error.UnknownFormat), "Ogg Vorbis") != null);
}
