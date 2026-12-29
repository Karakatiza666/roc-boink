//! A sound in an asset pack: Opus packets with the exact times of the sound. An Ogg file has no loop
//! points and about 130 bytes of heads, which is much for an effect of 500 bytes.
//!
//! | Bytes | Content |
//! | --- | --- |
//! | 8 | `magic` |
//! | 4 | CRC-32 of all bytes after it |
//! | 1 | channels, 1 or 2, plus 4 for a loop |
//! | 1 | the rate at which libopus runs, in kHz: 8, 12, 16, 24 or 48 |
//! | 1 | the length of a packet in units of 2.5 ms |
//! | 1 | 0 |
//! | 2 | the frames before the first one of the sound |
//! | 4 | the rate of the sound. It can be another one than that of libopus, which then gets a slower or faster sound |
//! | 4 | the frames of the sound |
//! | 4, 4 | with a loop: its first frame, and the one after its last |
//! | | the length of each packet: a byte, or for 252 and more a byte `252 + n % 4` and a byte `(n - 252) / 4` |
//! | | the packets |
//!
//! Numbers are little endian. The number of packets follows from the times. The decoder is libopus with integers
//! only, so each target gives the same samples.
const std = @import("std");

/// `boink build` and the scripts of the phones look for these bytes in the assets, to ship the decoder.
pub const magic = "\x8eBkOpus\x01";
const head_bytes = 26;
const loop_bytes = 8;
/// The packets that the decoder runs through before a place in the middle, 200 ms. RFC 7845 asks for 80 ms.
const warm_ms = 200;
pub const max_packet_frames = 48 * 120;
pub const max_packet_bytes = 252 + 3 + 4 * 255;

const OpusDecoder = opaque {};
extern fn opus_decoder_create(rate: i32, channels: c_int, code: *c_int) ?*OpusDecoder;
extern fn opus_decoder_destroy(d: *OpusDecoder) void;
extern fn opus_decoder_ctl(d: *OpusDecoder, request: c_int, ...) c_int;
extern fn opus_decode(d: *OpusDecoder, packet: ?[*]const u8, len: i32, out: [*]i16, frames: c_int, fec: c_int) c_int;
extern fn opus_packet_get_nb_samples(packet: [*]const u8, len: i32, rate: i32) c_int;
const reset_state = 4028;

/// The frames of a packet. Null when it is none.
pub fn packetFrames(packet: []const u8, rate: u32) ?u32 {
    if (packet.len == 0) return null;
    const n = opus_packet_get_nb_samples(packet.ptr, @intCast(packet.len), @intCast(rate));
    return if (n > 0) @intCast(n) else null;
}

pub const Error = error{ OutOfMemory, Cut, Damaged, Unsupported };

pub const Loop = struct { start: u32, end: u32 };

pub const Head = struct {
    channels: u32,
    /// Frames per second.
    rate: u32,
    /// The rate at which libopus runs. A packet has as many frames of the sound as of libopus.
    coder_rate: u32,
    packet_frames: u32,
    skip: u32,
    frames: u32,
    loop: ?Loop = null,

    pub fn packets(h: Head) u32 {
        return @intCast((@as(u64, h.skip) + h.frames + h.packet_frames - 1) / h.packet_frames);
    }
};

pub fn isSlice(bytes: []const u8) bool {
    return std.mem.startsWith(u8, bytes, magic);
}

/// The caller frees the slice.
pub fn write(gpa: std.mem.Allocator, h: Head, packets: []const []const u8) std.mem.Allocator.Error![]u8 {
    std.debug.assert(packets.len == h.packets());
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, magic ++ "\x00\x00\x00\x00");
    try out.appendSlice(gpa, &.{ @intCast(h.channels + if (h.loop != null) @as(u32, 4) else 0), @intCast(h.coder_rate / 1000), @intCast(h.packet_frames * 400 / h.coder_rate), 0 });
    try appendInt(gpa, &out, u16, @intCast(h.skip));
    try appendInt(gpa, &out, u32, h.rate);
    try appendInt(gpa, &out, u32, h.frames);
    if (h.loop) |l| for ([_]u32{ l.start, l.end }) |n| try appendInt(gpa, &out, u32, n);
    for (packets) |p| {
        std.debug.assert(p.len > 0 and p.len <= max_packet_bytes);
        if (p.len < 252) try out.append(gpa, @intCast(p.len)) else try out.appendSlice(gpa, &.{ @intCast(252 + p.len % 4), @intCast((p.len - 252) / 4) });
    }
    for (packets) |p| try out.appendSlice(gpa, p);
    std.mem.writeInt(u32, out.items[magic.len..][0..4], std.hash.Crc32.hash(out.items[magic.len + 4 ..]), .little);
    return out.toOwnedSlice(gpa);
}

fn appendInt(gpa: std.mem.Allocator, out: *std.ArrayList(u8), comptime T: type, n: T) !void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, n, .little);
    try out.appendSlice(gpa, &b);
}

const Layout = struct { head: Head, lengths: usize, packets: usize };

/// Check the whole slice.
fn readLayout(bytes: []const u8) Error!Layout {
    if (!isSlice(bytes)) return error.Damaged;
    if (bytes.len < head_bytes + 2) return error.Cut;
    const flags = bytes[12];
    const looped = flags & 4 != 0;
    const coder_rate = @as(u32, bytes[13]) * 1000;
    var h: Head = .{
        .channels = flags & 3,
        .rate = std.mem.readInt(u32, bytes[18..22], .little),
        .coder_rate = coder_rate,
        .packet_frames = @as(u32, bytes[14]) * coder_rate / 400,
        .skip = std.mem.readInt(u16, bytes[16..18], .little),
        .frames = std.mem.readInt(u32, bytes[22..26], .little),
    };
    // First what a cut file still has, so that the message names the right fault.
    if (flags & ~@as(u8, 7) != 0 or h.channels == 0 or h.channels > 2) return error.Damaged;
    if (std.mem.indexOfScalar(u8, &.{ 8, 12, 16, 24, 48 }, bytes[13]) == null) return error.Damaged;
    if (bytes[14] == 0 or bytes[14] > 48 or bytes[15] != 0) return error.Damaged;
    if (h.rate < 1000 or h.rate > 400_000 or h.frames == 0 or h.frames > std.math.maxInt(i32)) return error.Damaged;
    var at: usize = head_bytes;
    if (looped) {
        at += loop_bytes;
        if (bytes.len < at) return error.Cut;
        h.loop = .{ .start = std.mem.readInt(u32, bytes[26..30], .little), .end = std.mem.readInt(u32, bytes[30..34], .little) };
        if (h.loop.?.start >= h.loop.?.end or h.loop.?.end > h.frames) return error.Damaged;
    }
    const lengths = at;
    var sum: u64 = 0;
    for (0..h.packets()) |_| sum += lengthAt(bytes, &at) orelse return error.Cut;
    if (sum > bytes.len - at) return error.Cut;
    if (sum < bytes.len - at) return error.Damaged;
    if (std.hash.Crc32.hash(bytes[magic.len + 4 ..]) != std.mem.readInt(u32, bytes[magic.len..][0..4], .little)) return error.Damaged;
    return .{ .head = h, .lengths = lengths, .packets = at };
}

/// The length of a packet at `at`, which moves behind it. Null at the end of the bytes.
fn lengthAt(bytes: []const u8, at: *usize) ?usize {
    if (at.* >= bytes.len) return null;
    const first = bytes[at.*];
    at.* += 1;
    if (first < 252) return first;
    if (at.* >= bytes.len) return null;
    defer at.* += 1;
    return @as(usize, first) + 4 * @as(usize, bytes[at.*]);
}

pub const Decoder = struct {
    bytes: []const u8,
    layout: Layout,
    opus: *OpusDecoder,

    // The next packet: its number, and the places of its length and of its bytes.
    packet: u32 = 0,
    length_at: usize,
    packet_at: usize,
    /// The frames of the sound that `read` has given.
    given: u32 = 0,
    /// The rest of the last packet: `pcm[from..to]`, in frames.
    from: u32 = 0,
    to: u32 = 0,
    pcm: [2 * max_packet_frames]i16 = undefined,

    /// `bytes` must live as long as the decoder.
    pub fn create(gpa: std.mem.Allocator, bytes: []const u8) Error!*Decoder {
        return start(gpa, bytes, try readLayout(bytes));
    }

    /// A second decoder at the start of the same slice, without the check.
    pub fn again(d: *const Decoder, gpa: std.mem.Allocator) Error!*Decoder {
        return start(gpa, d.bytes, d.layout);
    }

    fn start(gpa: std.mem.Allocator, bytes: []const u8, layout: Layout) Error!*Decoder {
        const d = try gpa.create(Decoder);
        errdefer gpa.destroy(d);
        var code: c_int = 0;
        const opus = opus_decoder_create(@intCast(layout.head.coder_rate), @intCast(layout.head.channels), &code) orelse return error.OutOfMemory;
        // Field by field, because a literal would clear `pcm` through a copy on the stack.
        d.bytes = bytes;
        d.layout = layout;
        d.opus = opus;
        d.rewind();
        d.skip(layout.head.skip) catch |e| {
            opus_decoder_destroy(opus);
            return e;
        };
        return d;
    }

    pub fn destroy(d: *Decoder, gpa: std.mem.Allocator) void {
        opus_decoder_destroy(d.opus);
        gpa.destroy(d);
    }

    pub fn head(d: *const Decoder) Head {
        return d.layout.head;
    }

    /// The next frames, interleaved. Less than `out` holds only at the end.
    pub fn read(d: *Decoder, out: []i16) Error!u32 {
        const channels = d.layout.head.channels;
        const want: u32 = @intCast(@min(out.len / channels, d.layout.head.frames - d.given));
        var got: u32 = 0;
        while (got < want) {
            if (d.from == d.to) try d.next();
            const n = @min(want - got, d.to - d.from);
            @memcpy(out[got * channels ..][0 .. n * channels], d.pcm[d.from * channels ..][0 .. n * channels]);
            d.from += n;
            got += n;
        }
        d.given += got;
        return got;
    }

    /// The next `read` starts at this frame of the sound.
    pub fn seek(d: *Decoder, frame: u32) Error!void {
        const h = d.layout.head;
        const target = h.skip + @min(frame, h.frames);
        const warm = warm_ms * h.coder_rate / 1000 / h.packet_frames;
        const first = (target / h.packet_frames) -| warm;
        d.rewind();
        while (d.packet < first) d.pass();
        try d.skip(target - first * h.packet_frames);
        d.given = @min(frame, h.frames);
    }

    fn rewind(d: *Decoder) void {
        _ = opus_decoder_ctl(d.opus, reset_state);
        d.packet = 0;
        d.length_at = d.layout.lengths;
        d.packet_at = d.layout.packets;
        d.given = 0;
        d.from = 0;
        d.to = 0;
    }

    /// Go behind the next packet without its samples.
    fn pass(d: *Decoder) void {
        d.packet_at += lengthAt(d.bytes, &d.length_at).?;
        d.packet += 1;
    }

    fn skip(d: *Decoder, frames: u32) Error!void {
        var left = frames;
        while (left > 0) {
            if (d.from == d.to) {
                // The frame after the last one of the slice.
                if (d.packet == d.layout.head.packets()) return;
                try d.next();
            }
            const n = @min(left, d.to - d.from);
            d.from += n;
            left -= n;
        }
    }

    fn next(d: *Decoder) Error!void {
        const h = d.layout.head;
        // Only after an error: the caller goes on behind the damaged packet.
        if (d.packet == h.packets()) return error.Damaged;
        const at = d.packet_at;
        d.pass();
        const packet = d.bytes[at..d.packet_at];
        const len: i32 = @intCast(packet.len);
        // The right checksum does not make a right packet.
        if (packetFrames(packet, h.coder_rate) != h.packet_frames) return error.Damaged;
        if (opus_decode(d.opus, packet.ptr, len, &d.pcm, @intCast(h.packet_frames), 0) != h.packet_frames) return error.Damaged;
        d.from = 0;
        d.to = h.packet_frames;
    }
};
