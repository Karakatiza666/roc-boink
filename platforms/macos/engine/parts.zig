//! The parts that the host gives with `boink_engine_host` (`boink_host_parts` of boink_engine.h): the
//! tables of static libraries, the folders of files and saves, the text engine, and the calls for
//! motors, the focus and the sound.
const std = @import("std");
const media_api = @import("media_api");
const sockets = @import("sockets.zig");
const text = @import("text.zig");

pub const Parts = extern struct {
    flags: u32 = 0,
    media_api: ?*const media_api.Api = null,
    /// `boink_gpu_api` (hostlib/gpu/api.zig).
    gpu_api: ?*const anyopaque = null,
    assets: ?[*]const u8 = null,
    assets_len: usize = 0,
    saves: ?[*]const u8 = null,
    saves_len: usize = 0,
    opener: ?*const media_api.Opener = null,
    text: ?*const text.Host = null,
    audio_open: ?*const fn () callconv(.c) void = null,
    rumble: ?*const fn (pad: u32, device: u64, low: f32, high: f32, ms: u32) callconv(.c) void = null,
    focus: ?*const fn (action: u32) callconv(.c) void = null,
    /// `pf.WebSocket` (sockets.zig). Null in an app that opens none.
    socket: ?sockets.HostFn = null,

    pub fn hasFiles(p: Parts) bool {
        return p.assets != null or p.opener != null;
    }
};

pub const flag_pads = 1;

/// What the host gave. Its pointers are to copies.
pub var given: Parts = .{};
var opener: media_api.Opener = undefined;
var text_host: text.Host = undefined;

/// The copies live as long as the process, as the libraries that read them do.
pub fn set(gpa: std.mem.Allocator, p: Parts) !void {
    var copy = p;
    if (p.assets) |s| copy.assets = (try gpa.dupe(u8, s[0..p.assets_len])).ptr;
    if (p.saves) |s| copy.saves = (try gpa.dupe(u8, s[0..p.saves_len])).ptr;
    if (p.opener) |o| {
        opener = o.*;
        copy.opener = &opener;
    }
    if (p.text) |t| {
        text_host = t.*;
        copy.text = &text_host;
    }
    given = copy;
}
