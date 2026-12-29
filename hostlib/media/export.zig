//! The root of `libboink_media`: media.zig behind the C table of api.zig.

const std = @import("std");
const builtin = @import("builtin");
const media = @import("media.zig");
const api = @import("api.zig");
const files = @import("files.zig");
const sys = @import("sys.zig");
const Service = media.Service;

/// Zig keeps the signal stack of a thread (256 KiB of zeros) in the file, and bionic has its own. Stack traces and the
/// network of `std.Io` have no use in an app.
pub const std_options: std.Options = if (builtin.abi.isAndroid()) .{ .signal_stack_size = null, .allow_stack_tracing = false, .networking = false } else .{};

/// The standard `Io` for debug output does not compile for iOS, and this library writes nothing.
pub const std_options_debug_io: std.Io = .failing;

/// A service and the texts of its options.
const Host = struct { s: *Service, assets: []u8, saves: []u8 };

fn hostOf(s: *anyopaque) *Host {
    return @ptrCast(@alignCast(s));
}

fn start(o: *const api.Options) callconv(.c) ?*anyopaque {
    return begin(o) catch null;
}

fn begin(o: *const api.Options) error{OutOfMemory}!*Host {
    const h = try sys.heap.create(Host);
    errdefer sys.heap.destroy(h);
    h.assets = try sys.heap.dupe(u8, if (o.assets) |p| p[0..o.assets_len] else "");
    errdefer sys.heap.free(h.assets);
    h.saves = try sys.heap.dupe(u8, if (o.saves) |p| p[0..o.saves_len] else "");
    errdefer sys.heap.free(h.saves);
    h.s = try .start(.{
        .wake = o.wake,
        .ctx = o.ctx,
        .assets = if (o.opener) |x| .{ .opener = .{ .ctx = x.ctx, .open = x.open, .read = x.read, .close = x.close } } else if (h.assets.len > 0) .{ .folder = h.assets } else .none,
        .saves = if (h.saves.len > 0) h.saves else null,
        .audio = .{ .silent = o.silent != 0 },
        .paced = o.unpaced == 0,
    });
    return h;
}

fn stop(s: *anyopaque) callconv(.c) void {
    const h = hostOf(s);
    h.s.stop();
    sys.heap.free(h.assets);
    sys.heap.free(h.saves);
    sys.heap.destroy(h);
}

fn submit(s: *anyopaque, kind: u32, num: u64, text: [*]const u8, text_len: usize, body: [*]const u8, body_len: usize, scope: u64) callconv(.c) u64 {
    return hostOf(s).s.submit(kind, num, text[0..text_len], body[0..body_len], scope) catch 0;
}

fn take(s: *anyopaque, ticket: u64, out: *api.Answer) callconv(.c) u32 {
    const a = hostOf(s).s.take(ticket) orelse return 0;
    out.* = .{ .status = a.status, .num = a.num, .text = a.text.ptr, .text_len = a.text.len, .body = a.body.ptr, .body_len = a.body.len };
    return 1;
}

fn drop(_: *anyopaque, a: *api.Answer) callconv(.c) void {
    const x: media.Answer = .{ .status = a.status, .text = if (a.text) |p| p[0..a.text_len] else &.{}, .body = if (a.body) |p| p[0..a.body_len] else &.{} };
    x.deinit();
    a.* = .{};
}

fn cancel(s: *anyopaque, ticket: u64) callconv(.c) void {
    hostOf(s).s.cancel(ticket);
}

fn endScope(s: *anyopaque, scope: u64) callconv(.c) void {
    hostOf(s).s.endScope(scope);
}

fn tell(s: *anyopaque, kind: u32, num: u64, body: [*]const u8, body_len: usize) callconv(.c) void {
    hostOf(s).s.tell(kind, num, body[0..body_len]);
}

fn setGpu(s: *anyopaque, gpu: ?*const api.Gpu) callconv(.c) void {
    hostOf(s).s.setGpu(if (gpu) |g| g.* else null);
}

fn gpuAnswer(s: *anyopaque, ticket: u64) callconv(.c) u32 {
    return @intFromBool(hostOf(s).s.gpuAnswer(ticket));
}

fn frame(s: *anyopaque, list_bytes: u64) callconv(.c) void {
    hostOf(s).s.frame(list_bytes);
}

fn audioState(s: *anyopaque, now_ns: u64, out: *[5]u32) callconv(.c) void {
    out.* = hostOf(s).s.audioState(now_ns);
}

fn hide(s: *anyopaque, hidden: u32) callconv(.c) void {
    hostOf(s).s.hide(hidden != 0);
}

fn audio(s: *anyopaque, what: u32) callconv(.c) void {
    const a = hostOf(s).s.audio.load(.acquire) orelse return;
    if (what == 2) a.openAgain() else a.interrupt(what == 0);
}

fn flush(s: *anyopaque, ms: u32) callconv(.c) u32 {
    return @intFromBool(hostOf(s).s.flush(ms));
}

fn changed(s: *anyopaque, paths: [*]const u8, paths_len: usize) callconv(.c) u32 {
    return @intFromBool(hostOf(s).s.changed(paths[0..paths_len]));
}

fn hold(s: *anyopaque, held: u32) callconv(.c) void {
    hostOf(s).s.hold(held != 0);
}

pub export const boink_media_api: api.Api = .{
    .version = api.version,
    .start = &start,
    .stop = &stop,
    .submit = &submit,
    .take = &take,
    .drop = &drop,
    .cancel = &cancel,
    .end_scope = &endScope,
    .tell = &tell,
    .gpu = &setGpu,
    .gpu_answer = &gpuAnswer,
    .frame = &frame,
    .audio_state = &audioState,
    .hide = &hide,
    .audio = &audio,
    .flush = &flush,
    .changed = &changed,
    .hold = &hold,
};
