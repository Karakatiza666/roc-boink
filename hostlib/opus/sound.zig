//! What the asset plugin gets for a sound file. The program `boink-sound` (main.zig) is this function.
//!
//! The output, little endian: U32 the form (`Form`), U64 the length in nanoseconds, U32 the length of a text, the
//! text in UTF-8, then the bytes for the pack. The text is a warning, or why the file is refused.
const std = @import("std");
const slice = @import("slice.zig");
const encode = @import("encode.zig");
const source = @import("source.zig");
const Allocator = std.mem.Allocator;

pub const Form = enum(u32) { refused, file, opus };

/// `exact`: every sample stays. The others are those of `encode.Quality`.
pub const Quality = enum { low, normal, high, exact };

/// A file that a lossy coder made stays as it is, unless Opus saves this many percent.
const saves_percent = 30;

pub fn convert(arena: Allocator, bytes: []const u8, quality: Quality, effort: encode.Effort) Allocator.Error![]u8 {
    if (source.isOggOpus(bytes)) {
        const s = source.sliceOfOggOpus(arena, bytes) catch |e| return refuse(arena, e);
        // The packets come from another program, so run them once.
        const d = slice.Decoder.create(arena, s) catch |e| return refuse(arena, if (e == error.OutOfMemory) error.OutOfMemory else error.Damaged);
        defer d.destroy(arena);
        var part: [4096]i16 = undefined;
        while ((d.read(&part) catch return refuse(arena, error.Damaged)) > 0) {}
        return reply(arena, .opus, nanoseconds(d.head().frames, d.head().rate), "", s);
    }
    const s = source.read(arena, bytes) catch |e| return refuse(arena, e);
    const length = nanoseconds(s.frames(), s.rate);
    // Only a slice has a place for the loop, and only a decoder on a build machine reads FLAC.
    const lossless = if (s.form == .flac) try wav(arena, s) else bytes;
    if (quality == .exact) return reply(arena, .file, length, if (s.loop != null) "it has a loop in its middle, which a sound with the quality `Exact` cannot have. The whole sound plays" else "", lossless);
    const made = encode.encode(arena, s.samples, s.channels, s.rate, s.loop, switch (quality) {
        .low => .low,
        .normal => .normal,
        .high => .high,
        .exact => unreachable,
    }, effort) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        // Each sound that `read` accepts has a form for Opus.
        error.Encoder => unreachable,
    };
    // A long sound would be too large without Opus, so it goes there with the most bits.
    const is_good = made.is_near or s.frames() > 2 * s.rate;
    const is_small = if (s.isLossy()) made.bytes.len * 100 <= bytes.len * (100 - saves_percent) else made.bytes.len < lossless.len;
    if (!(is_good and is_small) and s.loop == null) return reply(arena, .file, length, "", lossless);
    const note = if (s.isLossy())
        try std.fmt.allocPrint(arena, "it was compressed before, and now again: {d} bytes become {d}. Use the WAV or FLAC file that it was made from, or the quality `Exact`, which keeps this file", .{ bytes.len, made.bytes.len })
    else
        "";
    return reply(arena, .opus, length, note, made.bytes);
}

fn nanoseconds(frames: u64, rate: u64) u64 {
    return frames * std.time.ns_per_s / rate;
}

fn refuse(arena: Allocator, e: source.Error) Allocator.Error![]u8 {
    if (e == error.OutOfMemory) return error.OutOfMemory;
    return reply(arena, .refused, 0, source.message(e), "");
}

fn reply(arena: Allocator, form: Form, length: u64, note: []const u8, bytes: []const u8) Allocator.Error![]u8 {
    const out = try arena.alloc(u8, 16 + note.len + bytes.len);
    std.mem.writeInt(u32, out[0..4], @backingInt(form), .little);
    std.mem.writeInt(u64, out[4..12], length, .little);
    std.mem.writeInt(u32, out[12..16], @intCast(note.len), .little);
    @memcpy(out[16..][0..note.len], note);
    @memcpy(out[16 + note.len ..], bytes);
    return out;
}

/// A WAV file with 16-bit samples.
fn wav(arena: Allocator, s: source.Source) Allocator.Error![]u8 {
    const size: u32 = @intCast(s.samples.len * 2);
    const out = try arena.alloc(u8, 44 + size);
    @memcpy(out[0..4], "RIFF");
    std.mem.writeInt(u32, out[4..8], 36 + size, .little);
    @memcpy(out[8..16], "WAVEfmt ");
    std.mem.writeInt(u32, out[16..20], 16, .little);
    std.mem.writeInt(u16, out[20..22], 1, .little);
    std.mem.writeInt(u16, out[22..24], @intCast(s.channels), .little);
    std.mem.writeInt(u32, out[24..28], s.rate, .little);
    std.mem.writeInt(u32, out[28..32], s.rate * s.channels * 2, .little);
    std.mem.writeInt(u16, out[32..34], @intCast(s.channels * 2), .little);
    std.mem.writeInt(u16, out[34..36], 16, .little);
    @memcpy(out[36..40], "data");
    std.mem.writeInt(u32, out[40..44], size, .little);
    for (s.samples, 0..) |x, i| std.mem.writeInt(i16, out[44 + 2 * i ..][0..2], x, .little);
    return out;
}
