//! Ogg Vorbis, MP3 and WAV files to 16-bit samples, for all hosts. The decoders are C (decode.c). The Opus sounds of
//! asset packs too, with a decoder that only the apps with such sounds have (opus_api.zig).
//!
//! The C decoders play what they can of a broken file. `open` walks the whole container first, so a
//! file that is cut or changed gives an error and no strange sound: the checksums of all Ogg pages,
//! the chain of all MP3 frames, and the chunks of a WAV file. The samples of an MP3 or a WAV file
//! have no checksum, so a change inside them is not found.

const std = @import("std");
const builtin = @import("builtin");
pub const opus_api = @import("opus_api.zig");

/// The start of an Opus sound of an asset pack (hostlib/opus/slice.zig).
pub const opus_magic = "\x8eBkOpus\x01";
/// How the host finds the decoder for it. Null in a host that has none.
pub var findOpus: ?*const fn () ?*const opus_api.Api = null;

extern fn boink_ogg_open([*]const u8, c_int, *c_int, *c_uint, *c_uint) ?*anyopaque;
extern fn stb_vorbis_close(*anyopaque) void;
extern fn stb_vorbis_get_error(*anyopaque) c_int;
extern fn stb_vorbis_seek(*anyopaque, c_uint) c_int;
extern fn stb_vorbis_seek_start(*anyopaque) c_int;
extern fn stb_vorbis_get_samples_short_interleaved(*anyopaque, c_int, [*]i16, c_int) c_int;

extern fn boink_mp3_open([*]const u8, usize) ?*anyopaque;
extern fn boink_mp3_trim(*const anyopaque, *c_uint, *c_uint) void;
extern fn boink_mp3_close(*anyopaque) void;
extern fn drmp3_read_pcm_frames_s16(*anyopaque, u64, [*]i16) u64;
extern fn drmp3_seek_to_pcm_frame(*anyopaque, u64) u32;

extern fn boink_wav_open([*]const u8, usize, *c_uint, *c_uint, *c_ulonglong) ?*anyopaque;
extern fn boink_wav_close(*anyopaque) void;
extern fn drwav_read_pcm_frames_s16(*anyopaque, u64, [*]i16) u64;
extern fn drwav_seek_to_pcm_frame(*anyopaque, u64) u32;

pub const Error = error{ OutOfMemory, UnknownFormat, Cut, Damaged, TooManyChannels, Unsupported, NoSamples, NoOpus };

/// The error as the text of a status 9.
pub fn message(e: Error) [:0]const u8 {
    return switch (e) {
        error.OutOfMemory => "out of memory",
        error.UnknownFormat => "not an Ogg Vorbis, MP3 or WAV file",
        error.Cut => "the sound file is cut off",
        error.Damaged => "the sound file is damaged",
        error.TooManyChannels => "a sound file has 1 or 2 channels",
        error.Unsupported => "a form of Ogg, MP3 or WAV that has no decoder here (Ogg must hold one Vorbis stream)",
        error.NoSamples => "the sound file has no samples",
        error.NoOpus => "this app has no decoder for Opus sounds. `boink build` puts libboink_opus beside the program when its assets have one",
    };
}

pub const Decoder = struct {
    kind: union(enum) { ogg, mp3, wav, opus: *const opus_api.Api },
    handle: *anyopaque,
    /// 1 or 2.
    channels: u32,
    /// Frames per second.
    rate: u32,
    /// The length. Of an Ogg file it is what the file says.
    frames: u64,
    /// The part that a loop repeats, for a sound that names one. 0 and 0: the whole sound.
    loop_start: u32 = 0,
    loop_end: u32 = 0,

    /// Start to decode a file. `bytes` must live as long as the decoder.
    pub fn open(bytes: []const u8) Error!Decoder {
        if (bytes.len > std.math.maxInt(i32)) return error.Unsupported;
        const d = if (startsWith(bytes, "OggS"))
            try openOgg(bytes)
        else if (startsWith(bytes, "RIFF"))
            try openWav(bytes)
        else if (startsWith(bytes, opus_magic))
            try openOpus(bytes)
        else
            try openMp3(bytes);
        errdefer d.close();
        if (d.channels == 0 or d.channels > 2) return error.TooManyChannels;
        if (d.rate == 0 or d.frames > std.math.maxInt(i32)) return error.Damaged;
        if (d.frames == 0) return error.NoSamples;
        return d;
    }

    /// A second decoder at the start of the same file, without the check of the whole file.
    pub fn again(d: Decoder, bytes: []const u8) Error!Decoder {
        var code: c_int = 0;
        var rate: c_uint = 0;
        var channels: c_uint = 0;
        var frames: c_ulonglong = 0;
        var other = d;
        other.handle = switch (d.kind) {
            .ogg => boink_ogg_open(bytes.ptr, @intCast(bytes.len), &code, &rate, &channels),
            .mp3 => blk: {
                const music = try withoutTags(bytes);
                break :blk boink_mp3_open(music.ptr, music.len);
            },
            .wav => boink_wav_open(bytes.ptr, bytes.len, &rate, &channels, &frames),
            .opus => |api| api.again(d.handle),
        } orelse return error.OutOfMemory;
        return other;
    }

    pub fn close(d: Decoder) void {
        switch (d.kind) {
            .ogg => stb_vorbis_close(d.handle),
            .mp3 => boink_mp3_close(d.handle),
            .wav => boink_wav_close(d.handle),
            .opus => |api| api.close(d.handle),
        }
    }

    /// The next frames, interleaved. Returns their number, which is less than `out` holds only at
    /// the end.
    pub fn read(d: Decoder, out: []i16) Error!u32 {
        const want: u32 = @intCast(out.len / d.channels);
        var got: u32 = 0;
        while (got < want) {
            const rest = out[got * d.channels ..];
            const n: u32 = switch (d.kind) {
                .ogg => @intCast(@max(0, stb_vorbis_get_samples_short_interleaved(d.handle, @intCast(d.channels), rest.ptr, @intCast(rest.len)))),
                .mp3 => @intCast(drmp3_read_pcm_frames_s16(d.handle, want - got, rest.ptr)),
                .wav => @intCast(drwav_read_pcm_frames_s16(d.handle, want - got, rest.ptr)),
                .opus => |api| std.math.cast(u32, api.read(d.handle, rest.ptr, want - got)) orelse return error.Damaged,
            };
            if (n == 0) {
                if (d.kind == .ogg and stb_vorbis_get_error(d.handle) != 0) return error.Damaged;
                break;
            }
            got += n;
        }
        return got;
    }

    /// The next `read` starts at this frame.
    pub fn seek(d: Decoder, frame: u32) Error!void {
        const ok = switch (d.kind) {
            .ogg => if (frame == 0) stb_vorbis_seek_start(d.handle) != 0 else stb_vorbis_seek(d.handle, frame) != 0,
            .mp3 => drmp3_seek_to_pcm_frame(d.handle, frame) != 0,
            .wav => drwav_seek_to_pcm_frame(d.handle, frame) != 0,
            .opus => |api| api.seek(d.handle, frame) != 0,
        };
        if (!ok) return error.Damaged;
    }
};

fn startsWith(bytes: []const u8, magic: []const u8) bool {
    return std.mem.startsWith(u8, bytes, magic);
}

fn little(comptime T: type, bytes: []const u8, at: usize) T {
    return std.mem.readInt(T, bytes[at..][0..@sizeOf(T)], .little);
}

fn big32(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .big);
}

fn openOpus(bytes: []const u8) Error!Decoder {
    // audio.opus.js decodes these on the web.
    if (builtin.cpu.arch.isWasm()) return error.NoOpus;
    const api = (findOpus orelse return error.NoOpus)() orelse return error.NoOpus;
    var info: opus_api.Info = .{};
    const handle = api.open(bytes.ptr, bytes.len, &info) orelse return switch (info.fault) {
        .memory => error.OutOfMemory,
        .cut => error.Cut,
        else => error.Damaged,
    };
    return .{ .kind = .{ .opus = api }, .handle = handle, .channels = info.channels, .rate = info.rate, .frames = info.frames, .loop_start = info.loop_start, .loop_end = info.loop_end };
}

// ---------------------------------------------------------------- Ogg

/// CRC-32 of Ogg: polynomial 0x04c11db7, highest bit first, no inversion.
const ogg_crc: [256]u32 = table: {
    @setEvalBranchQuota(10_000);
    var t: [256]u32 = undefined;
    for (&t, 0..) |*entry, i| {
        var r: u32 = @as(u32, i) << 24;
        for (0..8) |_| r = (r << 1) ^ (if (r >> 31 == 1) 0x04c11db7 else 0);
        entry.* = r;
    }
    break :table t;
};

fn crcOf(start: u32, bytes: []const u8) u32 {
    var crc = start;
    for (bytes) |b| crc = (crc << 8) ^ ogg_crc[(crc >> 24) ^ b];
    return crc;
}

fn openOgg(bytes: []const u8) Error!Decoder {
    const frames = try walkOgg(bytes);
    var code: c_int = 0;
    var rate: c_uint = 0;
    var channels: c_uint = 0;
    const handle = boink_ogg_open(bytes.ptr, @intCast(bytes.len), &code, &rate, &channels) orelse return switch (code) {
        3 => error.OutOfMemory,
        4 => error.Unsupported,
        5 => error.TooManyChannels,
        else => error.Damaged,
    };
    return .{ .kind = .ogg, .handle = handle, .channels = channels, .rate = rate, .frames = frames };
}

/// Check that the file is one whole Vorbis stream. Returns its length in frames.
fn walkOgg(bytes: []const u8) Error!u64 {
    const header = 27;
    var at: usize = 0;
    var pages: u32 = 0;
    var stream: u32 = 0;
    var length: u64 = 0;
    var ended = false;
    while (at < bytes.len) : (pages += 1) {
        const page = bytes[at..];
        if (page.len < header) return error.Cut;
        if (!startsWith(page, "OggS") or page[4] != 0) return error.Damaged;
        const segments = page[26];
        if (page.len < header + @as(usize, segments)) return error.Cut;
        var size: usize = header + @as(usize, segments);
        for (page[header..][0..segments]) |s| size += s;
        if (page.len < size) return error.Cut;
        if (!isOggPage(page[0..size])) return error.Damaged;
        const serial = little(u32, page, 14);
        if (pages == 0) {
            stream = serial;
            if (!startsWith(page[header + segments .. size], "\x01vorbis")) return error.Unsupported;
        }
        // A second stream, beside the first or after it.
        if (serial != stream or ended) return error.Unsupported;
        if (little(u32, page, 18) != pages) return error.Damaged;
        const position = little(u64, page, 6);
        if (position != std.math.maxInt(u64)) length = position;
        ended = page[5] & 4 != 0;
        at += size;
    }
    if (!ended) return error.Cut;
    return length;
}

/// Does the page have its checksum?
pub fn isOggPage(page: []const u8) bool {
    return crcOf(crcOf(crcOf(0, page[0..22]), &.{ 0, 0, 0, 0 }), page[26..]) == little(u32, page, 22);
}

/// Write right checksums into the pages of a changed file, for tests.
pub fn resealOgg(bytes: []u8) void {
    var at: usize = 0;
    while (at + 27 <= bytes.len) {
        const page = bytes[at..];
        var size: usize = 27 + @as(usize, page[26]);
        if (size > page.len) return;
        for (page[27..size]) |s| size += s;
        if (size > page.len) return;
        @memset(page[22..26], 0);
        std.mem.writeInt(u32, page[22..26], crcOf(0, page[0..size]), .little);
        at += size;
    }
}

// ---------------------------------------------------------------- WAV

fn openWav(bytes: []const u8) Error!Decoder {
    if (bytes.len < 12) return error.Cut;
    if (!std.mem.eql(u8, bytes[8..12], "WAVE")) return error.UnknownFormat;
    const end = @as(u64, little(u32, bytes, 4)) + 8;
    // Some programs do not count the last padding byte.
    if (end > bytes.len + 1) return error.Cut;
    var at: usize = 12;
    var has_format = false;
    const samples = while (at + 8 <= bytes.len) {
        const size = little(u32, bytes, at + 4);
        const name = bytes[at..][0..4];
        if (size > bytes.len - at - 8) return error.Cut;
        if (std.mem.eql(u8, name, "fmt ")) {
            if (size < 16) return error.Damaged;
            switch (little(u16, bytes, at + 8)) {
                // PCM, ADPCM, float, A-law, mu-law, IMA ADPCM, extensible.
                1, 2, 3, 6, 7, 0x11, 0xfffe => has_format = true,
                else => return error.Unsupported,
            }
        }
        if (std.mem.eql(u8, name, "data")) break size;
        at += 8 + @as(usize, size) + (size & 1);
    } else return error.Damaged;
    if (!has_format) return error.Damaged;
    if (samples == 0) return error.NoSamples;

    var rate: c_uint = 0;
    var channels: c_uint = 0;
    var frames: c_ulonglong = 0;
    const handle = boink_wav_open(bytes.ptr, bytes.len, &rate, &channels, &frames) orelse return error.Damaged;
    return .{ .kind = .wav, .handle = handle, .channels = channels, .rate = rate, .frames = frames };
}

// ---------------------------------------------------------------- MP3

/// The header of a frame of layer III.
const Mp3Header = struct {
    /// MPEG 1, 2 or 2.5, as the two bits of the header.
    version: u2,
    rate: u32,
    channels: u32,
    frames: u32,
    size: usize,
    /// The bytes between the header and the Xing tag of a first frame that has one.
    side: usize,

    fn read(bytes: []const u8) ?Mp3Header {
        if (bytes.len < 4) return null;
        const h = big32(bytes, 0);
        if (h >> 21 != 0x7ff) return null;
        const version: u2 = @truncate(h >> 19);
        const layer: u2 = @truncate(h >> 17);
        const bitrate_at: u4 = @truncate(h >> 12);
        const rate_at: u2 = @truncate(h >> 10);
        const padding: u1 = @truncate(h >> 9);
        // Version 1 and rate 3 are not used, layer 1 is layer III. Bit rate 0 is the free format.
        if (version == 1 or layer != 1 or rate_at == 3 or bitrate_at == 0 or bitrate_at == 15) return null;
        const first = version == 3;
        const kbits: u32 = if (first)
            ([_]u16{ 0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320 })[bitrate_at]
        else
            ([_]u16{ 0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160 })[bitrate_at];
        const rate = ([_]u32{ 44100, 48000, 32000 })[rate_at] / @as(u32, if (first) 1 else if (version == 2) 2 else 4);
        const mono = h >> 6 & 3 == 3;
        const checksum: usize = if (h >> 16 & 1 == 0) 2 else 0;
        const side_info: usize = if (first) (if (mono) 17 else 32) else (if (mono) 9 else 17);
        return .{
            .version = version,
            .rate = rate,
            .channels = if (mono) 1 else 2,
            .frames = if (first) 1152 else 576,
            .size = @as(u32, if (first) 144 else 72) * 1000 * kbits / rate + padding,
            .side = checksum + side_info,
        };
    }
};

/// The bytes between the tags of the programs that write MP3 files.
fn withoutTags(bytes: []const u8) Error![]const u8 {
    var rest = bytes;
    while (startsWith(rest, "ID3")) {
        if (rest.len < 10) return error.Cut;
        var size: usize = 0;
        for (rest[6..10]) |b| size = size << 7 | (b & 0x7f);
        size += if (rest[5] & 0x10 != 0) 20 else 10;
        if (size > rest.len) return error.Cut;
        rest = rest[size..];
    }
    while (true) {
        if (rest.len >= 128 and startsWith(rest[rest.len - 128 ..], "TAG")) {
            rest = rest[0 .. rest.len - 128];
        } else if (rest.len >= 32 and startsWith(rest[rest.len - 32 ..], "APETAGEX")) {
            const foot = rest[rest.len - 32 ..];
            const size = @as(u64, little(u32, foot, 12)) + @as(u64, if (little(u32, foot, 20) >> 31 == 1) 32 else 0);
            if (size > rest.len) return error.Damaged;
            rest = rest[0..@intCast(rest.len - size)];
        } else return rest;
    }
}

fn openMp3(file: []const u8) Error!Decoder {
    const bytes = try withoutTags(file);
    const first = Mp3Header.read(bytes) orelse return if (bytes.len != file.len) error.Damaged else error.UnknownFormat;
    var at: usize = 0;
    var count: u64 = 0;
    while (at < bytes.len) : (count += 1) {
        const h = Mp3Header.read(bytes[at..]) orelse {
            // Two bytes of any file can look like the start of a frame.
            if (count == 1) return error.UnknownFormat;
            return if (bytes.len - at < 4) error.Cut else error.Damaged;
        };
        if (h.version != first.version or h.rate != first.rate or h.channels != first.channels) return error.Damaged;
        if (h.size > bytes.len - at) return if (count == 0) error.UnknownFormat else error.Cut;
        at += h.size;
    }
    // The first frame can be a tag that knows the number of the others.
    const tag = bytes[@min(4 + first.side, first.size)..first.size];
    if (tag.len >= 12 and (startsWith(tag, "Xing") or startsWith(tag, "Info"))) {
        count -= 1;
        if (tag[7] & 1 != 0) {
            const said = big32(tag, 8);
            if (said > count) return error.Cut;
            if (said < count) return error.Damaged;
        }
    }

    const handle = boink_mp3_open(bytes.ptr, bytes.len) orelse return error.Damaged;
    var start: c_uint = 0;
    var end: c_uint = 0;
    boink_mp3_trim(handle, &start, &end);
    return .{ .kind = .mp3, .handle = handle, .channels = first.channels, .rate = first.rate, .frames = (count * first.frames) -| start -| end };
}

test {
    _ = @import("decode_test.zig");
}
