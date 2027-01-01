//! The C table `boink_audio_api`: the mixer of core `Audio`, the sound device and the decoders of sound files
//! (audio.zig). It is a library of its own, `libboink_audio`, so only an app that opens the mixer has it. Its one user
//! is `libboink_media`, which finds it with find.zig.

pub const version: u32 = 1;

pub const Options = extern struct {
    /// 1: do not look for a device. For spec hosts.
    silent: u32 = 0,
    /// Gets what the player hears, on the thread of the device. For tests.
    tap: ?*const fn (ctx: ?*anyopaque, frames: [*]const f32, count: u32) callconv(.c) void = null,
    tap_ctx: ?*anyopaque = null,
};

/// `why` is the text of the status, for as long as the library is open.
pub const Opened = extern struct { status: u32 = 200, why: [*:0]const u8 = "", audio: ?*anyopaque = null };

pub const Clip = extern struct { status: u32 = 200, why: [*:0]const u8 = "", id: u32 = 0, channels: u32 = 0, ns: u64 = 0 };

pub const Mode = enum(u32) { auto = 0, decode = 1, stream = 2, _ };

/// The functions of audio.zig `Audio`, with its rules for threads.
pub const Api = extern struct {
    version: u32 = version,
    /// The tests look for this text in a linked app.
    mark: [*:0]const u8 = "boink:libboink_audio",
    open: *const fn (layout: [*]const u8, len: usize, o: *const Options, out: *Opened) callconv(.c) void,
    close: *const fn (a: *anyopaque) callconv(.c) void,
    post: *const fn (a: *anyopaque, bytes: [*]const u8, len: usize) callconv(.c) void,
    /// The words 192 to 196 of the fixed block of a frame loop.
    state: *const fn (a: *anyopaque, now_ns: u64, out: *[5]u32) callconv(.c) void,
    hide: *const fn (a: *anyopaque, hidden: u32) callconv(.c) void,
    interrupt: *const fn (a: *anyopaque, interrupted: u32) callconv(.c) void,
    open_again: *const fn (a: *anyopaque) callconv(.c) void,
    /// `file` is from `malloc`, and the library frees it, also after an error. It stops when `stop` is not 0.
    load: *const fn (a: *anyopaque, file: [*]u8, len: usize, mode: Mode, stop: *const u8, out: *Clip) callconv(.c) void,
    free: *const fn (a: *anyopaque, id: u32) callconv(.c) void,
};
