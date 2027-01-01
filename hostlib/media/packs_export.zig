//! The root of `libboink_packs`: hostlib/pack and image.zig behind the C table of packs_api.zig.

const std = @import("std");
const builtin = @import("builtin");
const pack = @import("pack");
const api = @import("packs_api.zig");
const image = @import("image.zig");
const sys = @import("sys.zig");
const gpa = sys.heap;

/// As in export.zig.
pub const std_options: std.Options = if (builtin.abi.isAndroid()) .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false } else .{};
pub const std_options_debug_io: std.Io = .failing;

/// `boink build` finds this text in the bytes of the library (hostlib/pack/formats.zig).
export const boink_packs_formats: [pack.formats_mark.len:0]u8 = pack.formats_mark[0..pack.formats_mark.len].*;

fn problem(e: pack.texture.Error) api.Problem {
    return switch (e) {
        error.Damaged => .damaged,
        error.Unknown => .too_new,
        error.OutOfMemory => .no_memory,
        error.WrongSize => .wrong_size,
        error.Stopped => .stopped,
    };
}

fn unpack(in: [*]const u8, len: usize, out: [*]u8, out_len: usize) callconv(.c) api.Problem {
    fill(in[0..len], out[0..out_len]) catch |e| return problem(e);
    return .ok;
}

fn fill(in: []const u8, out: []u8) (pack.Error || error{OutOfMemory})!void {
    const scratch = try gpa.alignedAlloc(u8, pack.scratch_align, try pack.scratchFor(in, out.len));
    defer gpa.free(scratch);
    try pack.decode(scratch, in, out);
}

fn texture(in: [*]const u8, len: usize, shape: *const api.Shape, format: api.Format, stop: *const u8, out: *?[*]u8, out_len: *usize) callconv(.c) api.Problem {
    const to: pack.blocks.Format = switch (format) {
        .bc7 => .bc7,
        .bc5 => .bc5,
        .astc => .astc,
        .eac_rg11 => .eac_rg11,
        _ => return .too_new,
    };
    const blocks = pack.texture.decode(sys.Thread, gpa, in[0..len], .{ .width = shape.width, .height = shape.height, .levels = shape.levels }, to, @ptrCast(stop)) catch |e| return problem(e);
    out.* = blocks.ptr;
    out_len.* = blocks.len;
    return .ok;
}

fn picture(file: [*]const u8, len: usize, out: *api.Picture) callconv(.c) void {
    const p = image.decode(gpa, file[0..len]) catch |e| {
        out.* = .{ .status = switch (e) {
            error.OutOfMemory => 8,
            error.WebP => 3,
            else => 9,
        }, .why = if (e == error.OutOfMemory) "" else image.message(e) };
        return;
    };
    out.* = .{ .width = p.width, .height = p.height, .rgba = p.rgba.ptr };
}

pub const table: api.Api = .{ .unpack = &unpack, .texture = &texture, .picture = &picture };

comptime {
    // As in audio_export.zig, with packs_none.c.
    if (@import("root") == @This()) @export(&pointer, .{ .name = "boink_packs_api" });
}
const pointer: *const api.Api = &table;
