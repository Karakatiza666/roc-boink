//! `libboink_media` (files, pictures, uploads, sounds and saves; hostlib/media/api.zig has the
//! contract of its C table) in the engine: where the table is, the service, and the life of the app.
//! The waits of the tasks are in tasks.zig. An app that uses none of core `Asset`, `Audio`, `Saves` and
//! `TextRaster` does not have the library. Its calls of these kinds would answer 3.
const std = @import("std");
const builtin = @import("builtin");
const api = @import("media_api");
const engine = @import("root.zig");
const parts = @import("parts.zig");

/// A test run: no sound device, and uploads do not wait for frames.
const TRACE = @hasDecl(@import("root"), "boink_test_entries");
/// macOS loads the shared library of the app, as it does with the GPU library.
const load = @hasDecl(@import("root"), "boink_gpu_load") and @import("root").boink_gpu_load;

extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;
extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern fn pthread_mutex_lock(m: *std.c.pthread_mutex_t) c_int;
extern fn pthread_mutex_unlock(m: *std.c.pthread_mutex_t) c_int;

var loaded: ?*const api.Api = null;
var missing = false;
var svc: ?*anyopaque = null;
/// What the GPU thread reads (`tookGpu`), under `gpu_lock`. No other lock is taken before it.
var gpu_side: ?*anyopaque = null;
var gpu_lock: std.c.pthread_mutex_t = .{};
var hidden = false;

pub const Media = struct { table: *const api.Api, svc: *anyopaque };

/// The table of the library, or null when the app does not have it.
pub fn table() ?*const api.Api {
    if (loaded) |t| return t;
    if (missing) return null;
    const t = find() orelse {
        missing = true;
        return null;
    };
    if (t.version != api.version) {
        missing = true;
        engine.log("libboink_media has another version than this engine");
        return null;
    }
    loaded = t;
    return t;
}

fn find() ?*const api.Api {
    if (parts.given.media_api) |t| return t;
    if (load) {
        const lib = open() orelse return null;
        return @ptrCast(@alignCast(dlsym(lib, "boink_media_api") orelse return null));
    }
    // A Darwin link does not accept a weak name that no library has, so the host gives the table.
    if (builtin.os.tag.isDarwin()) return null;
    var weak = @extern(?*const api.Api, .{ .name = "boink_media_api", .linkage = .weak, .visibility = .hidden });
    // Volatile, because the optimizer takes an extern for readable and reads it before the null check.
    return @as(*volatile ?*const api.Api, &weak).*;
}

fn open() ?*anyopaque {
    if (TRACE) {
        if (getenv("BOINK_MEDIA_LIB")) |p| return dlopen(p, 2); // RTLD_NOW
    }
    for ([_][*:0]const u8{ "@executable_path/../Frameworks/libboink_media.dylib", "@executable_path/libboink_media.dylib" }) |p| {
        if (dlopen(p, 2)) |lib| return lib;
    }
    return null;
}

/// The service, started at the first call. Null: no library, or no memory. `gpu`: the GPU service that
/// uploads write to, when it runs.
pub fn get(wake: api.Wake, gpu: ?api.Gpu) ?Media {
    const t = table() orelse return null;
    if (svc) |s| return .{ .table = t, .svc = s };
    const p = &parts.given;
    const spec = TRACE and getenv("BOINK_MEDIA_REAL") == null;
    const s = t.start(&.{
        .wake = wake,
        .assets = p.assets,
        .assets_len = p.assets_len,
        .opener = p.opener,
        .saves = p.saves,
        .saves_len = p.saves_len,
        .silent = @intFromBool(spec),
        .unpaced = @intFromBool(spec),
    }) orelse return null;
    svc = s;
    if (hidden) t.hide(s, 1);
    if (gpu) |g| setGpu(g);
    return .{ .table = t, .svc = s };
}

/// The service, if a call started it.
pub fn running() ?Media {
    return .{ .table = loaded orelse return null, .svc = svc orelse return null };
}

/// The GPU service started, or (null) it stops now.
pub fn setGpu(gpu: ?api.Gpu) void {
    const m = running() orelse return;
    if (gpu) |g| {
        setGpuSide(m.svc);
        m.table.gpu(m.svc, &g);
    } else {
        m.table.gpu(m.svc, null);
        setGpuSide(null);
    }
}

fn setGpuSide(s: ?*anyopaque) void {
    _ = pthread_mutex_lock(&gpu_lock);
    gpu_side = s;
    _ = pthread_mutex_unlock(&gpu_lock);
}

/// The GPU thread has an answer: true when it was one of an upload of the library.
pub fn tookGpu(ticket: u64) bool {
    _ = pthread_mutex_lock(&gpu_lock);
    defer _ = pthread_mutex_unlock(&gpu_lock);
    const s = gpu_side orelse return false;
    return loaded.?.gpu_answer(s, ticket) == 1;
}

/// Before the GPU service stops: write the saves and stop the threads.
pub fn stop() void {
    const m = running() orelse return;
    setGpu(null);
    svc = null;
    m.table.stop(m.svc);
}

/// `boink_engine_app`.
pub fn app(what: u32, ms: u32) u32 {
    const m = running();
    switch (what) {
        0, 1 => {
            hidden = what == 1;
            if (m) |x| x.table.hide(x.svc, what);
        },
        2, 3, 4 => if (m) |x| x.table.audio(x.svc, what - 2),
        5 => if (m) |x| return x.table.flush(x.svc, ms),
        else => {},
    }
    return 1;
}
