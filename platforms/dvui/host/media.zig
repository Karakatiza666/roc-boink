//! `libboink_media` (files, pictures, uploads, sounds and saves; hostlib/media/api.zig has the
//! contract of its C table). It is loaded at the first call of an app that needs it, from
//! `$BOINK_MEDIA_LIB` or beside the program, so an app without `Asset`, `Audio` and `Saves` never
//! loads it and need not carry it. Without it those kinds answer 3. The waits of the tasks are in
//! tasks.zig.

const std = @import("std");
const builtin = @import("builtin");
const api = @import("media_api");
const os = @import("os.zig");
const dl = @import("dl.zig");

pub const Answer = api.Answer;

pub const Media = struct {
    table: *const api.Api,
    svc: *anyopaque,
};

var media: ?Media = null;
var missing = false;

const lib_name = switch (builtin.os.tag) {
    .windows => "boink_media.dll",
    .macos => "libboink_media.dylib",
    else => "libboink_media.so",
};

/// The path in `$var`, else `name` beside the program.
fn beside(buf: []u8, comptime env_name: [*:0]const u8, name: []const u8) ?[:0]const u8 {
    if (std.c.getenv(env_name)) |p| if (p[0] != 0) return std.mem.span(p);
    var exe: [4096]u8 = undefined;
    const self = os.selfExe(&exe) orelse return null;
    const dir = std.fs.path.dirname(self) orelse return null;
    return std.fmt.bufPrintSentinel(buf, "{s}{s}{s}", .{ dir, os.sep, name }, 0) catch null;
}

/// `$BOINK_ASSETS`, else `assets` beside the program, else `.boink/<program>/assets` there:
/// `boink build` leaves them there for a program in the app's own folder (zig/boink/src/media.zig).
fn assetsDir(buf: []u8) ?[:0]const u8 {
    const plain = beside(buf, "BOINK_ASSETS", "assets") orelse return null;
    if (std.c.getenv("BOINK_ASSETS") != null or std.c.access(plain.ptr, 0) == 0) return plain;
    var exe: [4096]u8 = undefined;
    const self = os.selfExe(&exe) orelse return null;
    const dir = std.fs.path.dirname(self) orelse return null;
    const stem = std.fs.path.stem(self);
    return std.fmt.bufPrintSentinel(buf, "{s}{s}.boink{s}{s}{s}assets", .{ dir, os.sep, os.sep, stem, os.sep }, 0) catch null;
}

/// Whether the library is there, without loading it: the facts `assets`, `audio` and `saves`.
pub fn available() bool {
    var buf: [4200]u8 = undefined;
    const path = beside(&buf, "BOINK_MEDIA_LIB", lib_name) orelse return false;
    return std.c.access(path.ptr, 0) == 0;
}

/// What `get` needs to start the service.
pub const Start = struct {
    wake: api.Wake,
    /// The folder of the saves of this app, or null (kind 159 answers 3).
    saves: ?[]const u8,
    /// A spec host: no sound device, and uploads do not wait for frames.
    spec: bool,
    /// The GPU service that uploads write to, or null.
    gpu: ?api.Gpu,
};

/// The service, started at the first call. Null: there is no library.
pub fn get(start: Start) ?Media {
    if (media) |m| return m;
    if (missing) return null;
    media = load(start);
    if (media == null) missing = true;
    return media;
}

pub fn loaded() ?Media {
    return media;
}

fn load(start: Start) ?Media {
    var buf: [4200]u8 = undefined;
    const path = beside(&buf, "BOINK_MEDIA_LIB", lib_name) orelse return null;
    const handle = dl.open(path.ptr) orelse return null;
    const symbol = dl.sym(handle, "boink_media_api") orelse return null;
    const table: *const api.Api = @ptrCast(@alignCast(symbol));
    if (table.version != api.version) {
        std.debug.print("[host] {s} has version {d}, this host {d}\n", .{ path, table.version, api.version });
        return null;
    }
    var assets_buf: [4200]u8 = undefined;
    const assets = assetsDir(&assets_buf);
    const options: api.Options = .{
        .wake = start.wake,
        .assets = if (assets) |a| a.ptr else null,
        .assets_len = if (assets) |a| a.len else 0,
        .saves = if (start.saves) |s| s.ptr else null,
        .saves_len = if (start.saves) |s| s.len else 0,
        .silent = @intFromBool(start.spec),
        .unpaced = @intFromBool(start.spec),
    };
    const svc = table.start(&options) orelse return null;
    if (start.gpu) |g| table.gpu(svc, &g);
    return .{ .table = table, .svc = svc };
}

/// Before the GPU service stops: finish the saves and stop the threads. The library stays loaded.
pub fn stop() void {
    const m = media orelse return;
    media = null;
    m.table.gpu(m.svc, null);
    m.table.stop(m.svc);
}
