//! The root of `libboink_audio`: audio.zig behind the C table of audio_api.zig.

const std = @import("std");
const builtin = @import("builtin");
const api = @import("audio_api.zig");
const decode = @import("decode");
const find = @import("find.zig");
const sys = @import("sys.zig");
const Audio = @import("audio.zig").Audio;

/// As in export.zig.
pub const std_options: std.Options = if (builtin.abi.isAndroid()) .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false } else .{};
pub const std_options_debug_io: std.Io = .failing;

fn of(a: *anyopaque) *Audio {
    return @ptrCast(@alignCast(a));
}

fn open(layout: [*]const u8, len: usize, o: *const api.Options, out: *api.Opened) callconv(.c) void {
    decode.findOpus = find.Library(decode.opus_api, "boink_opus").table;
    const a = Audio.open(sys.heap, layout[0..len], .{ .silent = o.silent != 0, .tap = o.tap, .tap_ctx = o.tap_ctx }) catch |e| {
        out.* = switch (e) {
            error.OutOfMemory => .{ .status = 8 },
            error.TooLong => .{ .status = 9, .why = "the buses are too many bytes" },
            error.BadLayout => .{ .status = 9, .why = "the buses of the mix are not right" },
        };
        return;
    };
    out.* = .{ .audio = a };
}

fn close(a: *anyopaque) callconv(.c) void {
    of(a).close();
}

fn post(a: *anyopaque, bytes: [*]const u8, len: usize) callconv(.c) void {
    of(a).post(bytes[0..len]);
}

fn state(a: *anyopaque, now_ns: u64, out: *[5]u32) callconv(.c) void {
    out.* = of(a).state(now_ns);
}

fn hide(a: *anyopaque, hidden: u32) callconv(.c) void {
    of(a).hide(hidden != 0);
}

fn interrupt(a: *anyopaque, interrupted: u32) callconv(.c) void {
    of(a).interrupt(interrupted != 0);
}

fn openAgain(a: *anyopaque) callconv(.c) void {
    of(a).openAgain();
}

fn load(a: *anyopaque, file: [*]u8, len: usize, mode: api.Mode, stop: *const u8, out: *api.Clip) callconv(.c) void {
    const how: Audio.Mode = switch (mode) {
        .decode => .decode,
        .stream => .stream,
        else => .auto,
    };
    const clip = of(a).load(file[0..len], how, @ptrCast(stop)) catch |e| {
        out.* = switch (e) {
            error.Stopped => .{ .status = 2 },
            error.OutOfMemory, error.Full => .{ .status = 8 },
            error.TooManyClips => .{ .status = 8, .why = "too many clips" },
            else => |x| .{ .status = 9, .why = decode.message(x) },
        };
        return;
    };
    out.* = .{ .id = clip.id, .channels = clip.channels, .ns = clip.ns };
}

fn free(a: *anyopaque, id: u32) callconv(.c) void {
    of(a).free(id);
}

pub const table: api.Api = .{
    .open = &open,
    .close = &close,
    .post = &post,
    .state = &state,
    .hide = &hide,
    .interrupt = &interrupt,
    .open_again = &openAgain,
    .load = &load,
    .free = &free,
};

comptime {
    // A pointer, because the static `libboink_media` has a weak null with this name (audio_none.c). The unit tests use `table`.
    if (@import("root") == @This()) @export(&pointer, .{ .name = "boink_audio_api" });
}
const pointer: *const api.Api = &table;
