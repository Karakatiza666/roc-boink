//! slice.zig with the interface of hostlib/media/decode.zig, for audio.opus.wasm (platforms/web/audio/decode.zig).
const std = @import("std");
const slice = @import("slice.zig");

pub const Error = slice.Error;

pub fn message(e: Error) []const u8 {
    return switch (e) {
        error.OutOfMemory => "out of memory",
        error.Cut => "the sound file is cut off",
        error.Damaged => "the sound file is damaged",
    };
}

pub const Decoder = struct {
    slice: *slice.Decoder,
    channels: u32,
    rate: u32,
    frames: u32,

    pub fn open(bytes: []const u8) Error!Decoder {
        return of(try .create(std.heap.c_allocator, bytes));
    }

    /// `bytes` are those of `open`.
    pub fn again(d: Decoder, bytes: []const u8) Error!Decoder {
        _ = bytes;
        return of(try d.slice.again(std.heap.c_allocator));
    }

    fn of(d: *slice.Decoder) Decoder {
        const h = d.head();
        return .{ .slice = d, .channels = h.channels, .rate = h.rate, .frames = h.frames };
    }

    pub fn close(d: Decoder) void {
        d.slice.destroy(std.heap.c_allocator);
    }

    pub fn read(d: Decoder, out: []i16) Error!u32 {
        return d.slice.read(out);
    }

    pub fn seek(d: Decoder, frame: u32) Error!void {
        return d.slice.seek(frame);
    }
};
