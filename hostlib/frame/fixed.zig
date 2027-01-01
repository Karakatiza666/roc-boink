//! The 200 words of `Frame.Raw.fixed` (packages/core/Frame.roc has their table). The input words 14
//! to 182 are those of input.zig. The host gives the audio words 192 to 196.
const std = @import("std");
const Time = @import("clock.zig").Time;

pub const word_count = 200;
pub const byte_count = 4 * word_count;
/// The version of the block (word 0).
const contract = 1;
pub const header_words = 14;
/// Word i of the input block (packages/core/Controls.roc) is word `input_at + i`.
pub const input_at = header_words;
pub const audio_at = 192;

pub const Block = [word_count]u32;

pub const Header = struct {
    /// The number of the vsync turn. An arrival turn has the number of the last vsync turn.
    frame: u64,
    /// 0 for a vsync turn, n for the n-th arrival turn since the last vsync turn.
    turn: u32,
    time: Time,
    /// The surface in device pixels, 0 by 0 with no surface.
    width: u32,
    height: u32,
    /// The device pixels of one CSS pixel.
    scale: f32,
};

/// Write words 0 to 13.
pub fn header(b: *Block, h: Header) void {
    b[0] = contract;
    b[1] = word_count;
    putWide(b[2..4], h.frame);
    putWide(b[4..6], h.time.now_ns);
    putWide(b[6..8], h.time.present_ns);
    putWide(b[8..10], h.time.gap_ns);
    b[10] = h.width;
    b[11] = h.height;
    b[12] = @bitCast(h.scale);
    b[13] = h.turn;
}

/// The words of core `Frame.AudioState`, for `audio_state` of hostlib/media/api.zig.
pub fn audioWords(b: *Block) *[5]u32 {
    return b[audio_at..][0..5];
}

/// The little-endian bytes of `words`. `out` has 4 bytes for each word.
pub fn putBytes(out: []u8, words: []const u32) void {
    for (words, 0..) |w, i| std.mem.writeInt(u32, out[4 * i ..][0..4], w, .little);
}

/// The low word first.
fn putWide(to: *[2]u32, v: u64) void {
    to.* = .{ @truncate(v), @truncate(v >> 32) };
}
