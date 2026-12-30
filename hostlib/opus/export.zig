//! The root of `libboink_opus`: slice.zig behind the table of hostlib/media/opus_api.zig.
const std = @import("std");
const slice = @import("slice.zig");
const api = @import("opus_api");
const heap = @import("sys").heap;

/// The standard `Io` for debug output does not compile for iOS, and this library writes nothing.
pub const std_options_debug_io: std.Io = .failing;

fn of(d: *anyopaque) *slice.Decoder {
    return @ptrCast(@alignCast(d));
}

fn open(bytes: [*]const u8, len: usize, info: *api.Info) callconv(.c) ?*anyopaque {
    const d = slice.Decoder.create(heap, bytes[0..len]) catch |e| {
        info.fault = switch (e) {
            error.OutOfMemory => .memory,
            error.Cut => .cut,
            error.Damaged => .damaged,
        };
        return null;
    };
    const h = d.head();
    const loop = h.loop orelse slice.Loop{ .start = 0, .end = h.frames };
    info.* = .{ .channels = h.channels, .rate = h.rate, .frames = h.frames, .loop_start = loop.start, .loop_end = loop.end };
    return d;
}

fn again(d: *anyopaque) callconv(.c) ?*anyopaque {
    return of(d).again(heap) catch null;
}

fn close(d: *anyopaque) callconv(.c) void {
    of(d).destroy(heap);
}

fn read(d: *anyopaque, out: [*]i16, frames: u32) callconv(.c) i32 {
    const n = of(d).read(out[0 .. @as(usize, frames) * of(d).head().channels]) catch return -1;
    return @intCast(n);
}

fn seek(d: *anyopaque, frame: u32) callconv(.c) u32 {
    of(d).seek(frame) catch return 0;
    return 1;
}

const table: api.Api = .{ .open = open, .again = again, .close = close, .read = read, .seek = seek };

/// A pointer, because the static `libboink_media` has a weak null with this name (hostlib/media/opus_none.c).
export const boink_opus_api: *const api.Api = &table;
