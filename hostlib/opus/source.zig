//! The samples and the loop of a sound file: WAV, FLAC, MP3, Ogg Vorbis and Ogg Opus.
const std = @import("std");
const decode = @import("media_decode");
const slice = @import("slice.zig");
const Allocator = std.mem.Allocator;

extern fn boink_flac_read(bytes: [*]const u8, len: usize, channels: *c_uint, rate: *c_uint, frames: *c_ulonglong) ?[*]i16;
extern fn boink_flac_free([*]i16) void;

pub const Form = enum { wav, flac, mp3, vorbis };

pub const Source = struct {
    form: Form,
    samples: []const i16,
    channels: u32,
    rate: u32,
    /// Null also for a loop over the whole sound, which each sound can have.
    loop: ?slice.Loop,

    pub fn frames(s: Source) u32 {
        return @intCast(s.samples.len / s.channels);
    }
    /// The coder of the file has taken away parts of the sound.
    pub fn isLossy(s: Source) bool {
        return s.form == .mp3 or s.form == .vorbis;
    }
};

pub const Error = decode.Error || error{ TooLong, BadOpus };

pub fn message(e: Error) []const u8 {
    return switch (e) {
        error.UnknownFormat => "it is not a WAV, FLAC, Ogg or MP3 file",
        error.TooLong => "it is longer than an hour",
        error.BadOpus => "this Opus file cannot go into a pack as it is. Save the sound as WAV or FLAC",
        error.TooManyChannels => "a sound has 1 or 2 channels",
        else => |x| decode.message(x),
    };
}

pub fn read(arena: Allocator, bytes: []const u8) Error!Source {
    if (std.mem.startsWith(u8, bytes, "fLaC")) {
        var channels: c_uint = 0;
        var rate: c_uint = 0;
        var frames: c_ulonglong = 0;
        const samples = boink_flac_read(bytes.ptr, bytes.len, &channels, &rate, &frames) orelse return error.Damaged;
        defer boink_flac_free(samples);
        if (channels == 0 or channels > 2) return error.TooManyChannels;
        if (frames == 0) return error.NoSamples;
        try check(rate, frames);
        // The number of samples in the head of the file, or 0 when its program did not know it.
        const said = if (bytes.len >= 26) std.mem.readInt(u64, bytes[18..26], .big) & 0xf_ffff_ffff else 0;
        if (said != 0 and said != frames) return error.Cut;
        return finish(.flac, try arena.dupe(i16, samples[0..@intCast(frames * channels)]), channels, rate, tagLoop(bytes));
    }
    const d = try decode.Decoder.open(bytes);
    defer d.close();
    try check(d.rate, d.frames);
    const samples = try arena.alloc(i16, @intCast(d.frames * d.channels));
    // An Ogg file can say more than it has.
    const got = try d.read(samples);
    if (got == 0) return error.NoSamples;
    return finish(switch (d.kind) {
        .wav => .wav,
        .mp3 => .mp3,
        .ogg => .vorbis,
        // The tool has no decoder for a slice here.
        .opus => unreachable,
    }, samples[0 .. got * d.channels], d.channels, d.rate, if (d.kind == .wav) wavLoop(bytes) else tagLoop(bytes));
}

fn check(rate: u32, frames: u64) Error!void {
    if (rate < 1000 or rate > 400_000) return error.Unsupported;
    if (frames > 3600 * @as(u64, rate)) return error.TooLong;
}

fn finish(form: Form, samples: []const i16, channels: u32, rate: u32, loop: ?slice.Loop) Source {
    var s: Source = .{ .form = form, .samples = samples, .channels = channels, .rate = rate, .loop = null };
    if (loop) |l| if (l.start < l.end and l.end <= s.frames() and (l.start > 0 or l.end < s.frames())) {
        s.loop = l;
    };
    return s;
}

/// The first loop of the `smpl` chunk, which sound editors write.
fn wavLoop(bytes: []const u8) ?slice.Loop {
    var at: usize = 12;
    while (at + 8 <= bytes.len) {
        const size = std.mem.readInt(u32, bytes[at + 4 ..][0..4], .little);
        const data = bytes[at + 8 ..];
        if (std.mem.eql(u8, bytes[at..][0..4], "smpl") and size >= 60 and data.len >= 60 and std.mem.readInt(u32, data[28..32], .little) > 0) {
            // The last frame of the loop counts as in it.
            return .{ .start = std.mem.readInt(u32, data[44..48], .little), .end = std.mem.readInt(u32, data[48..52], .little) +| 1 };
        }
        at += 8 + @as(usize, size) + (size & 1);
    }
    return null;
}

/// The comments LOOPSTART and LOOPLENGTH (or LOOPEND) that game tools write into Ogg and FLAC files.
fn tagLoop(bytes: []const u8) ?slice.Loop {
    const head = bytes[0..@min(bytes.len, 64 << 10)];
    const start = tag(head, "LOOPSTART=") orelse return null;
    if (tag(head, "LOOPLENGTH=")) |n| return .{ .start = start, .end = start +| n };
    return .{ .start = start, .end = tag(head, "LOOPEND=") orelse return null };
}

fn tag(head: []const u8, name: []const u8) ?u32 {
    const at = std.ascii.findIgnoreCase(head, name) orelse return null;
    const digits = head[at + name.len ..];
    const len = for (digits, 0..) |c, i| {
        if (!std.ascii.isDigit(c)) break i;
    } else digits.len;
    return std.fmt.parseInt(u32, digits[0..len], 10) catch null;
}

/// Does an Ogg file hold Opus?
pub fn isOggOpus(bytes: []const u8) bool {
    return std.mem.startsWith(u8, bytes, "OggS") and bytes.len > 36 and std.mem.startsWith(u8, bytes[27 + @as(usize, bytes[26]) ..][0..@min(8, bytes.len - 27 -| bytes[26])], "OpusHead");
}

/// The packets of an Ogg Opus file as a slice. They stay as they are.
pub fn sliceOfOggOpus(arena: Allocator, bytes: []const u8) Error![]u8 {
    var packets: std.ArrayList([]const u8) = .empty;
    var part: std.ArrayList(u8) = .empty;
    var last: u64 = 0;
    var ended = false;
    var at: usize = 0;
    while (at < bytes.len) {
        const page = bytes[at..];
        if (page.len < 27 or page.len < 27 + @as(usize, page[26])) return error.Cut;
        if (!std.mem.startsWith(u8, page, "OggS") or ended) return error.Damaged;
        const lengths = page[27..][0..page[26]];
        var from: usize = 27 + lengths.len;
        for (lengths) |n| {
            if (from + n > page.len) return error.Cut;
            try part.appendSlice(arena, page[from..][0..n]);
            from += n;
            if (n < 255) try packets.append(arena, try part.toOwnedSlice(arena));
        }
        if (!decode.isOggPage(page[0..from])) return error.Damaged;
        const position = std.mem.readInt(u64, page[6..14], .little);
        if (position != std.math.maxInt(u64)) last = position;
        ended = page[5] & 4 != 0;
        at += from;
    }
    if (!ended) return error.Cut;
    if (packets.items.len < 3) return error.NoSamples;
    const head = packets.items[0];
    if (head.len < 19 or !std.mem.startsWith(u8, head, "OpusHead")) return error.Damaged;
    const channels = head[9];
    // A gain or another order of the channels has no place in a slice.
    if (channels == 0 or channels > 2 or head[18] != 0 or std.mem.readInt(u16, head[16..18], .little) != 0) return error.BadOpus;
    const skip = std.mem.readInt(u16, head[10..12], .little);
    if (last <= skip) return error.NoSamples;
    const frames = last - skip;
    try check(48_000, frames);
    const all = packets.items[2..];
    const packet_frames = slice.packetFrames(all[0], 48_000) orelse return error.Damaged;
    for (all) |p| if (p.len > slice.max_packet_bytes or slice.packetFrames(p, 48_000) != packet_frames) return error.BadOpus;
    var h: slice.Head = .{ .channels = channels, .rate = 48_000, .coder_rate = 48_000, .packet_frames = packet_frames, .skip = skip, .frames = @intCast(frames) };
    if (h.packets() > all.len) return error.Cut;
    if (tagLoop(bytes)) |l| if (l.start < l.end and l.end <= h.frames) {
        h.loop = l;
    };
    return slice.write(arena, h, all[0..h.packets()]);
}
