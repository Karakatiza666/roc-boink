//! Finds the decoder of Opus sounds, `libboink_opus`. On Android and iOS the app is linked with it. Elsewhere it is a
//! file beside `libboink_media`, opened at the first Opus sound.
const std = @import("std");
const builtin = @import("builtin");
const api = @import("decode").opus_api;
const sys = @import("sys.zig");

const linked = builtin.abi.isAndroid() or builtin.os.tag == .ios;
const file_name = switch (builtin.os.tag) {
    .windows => "boink_opus.dll",
    .macos => "libboink_opus.dylib",
    else => "libboink_opus.so",
};

var lock: sys.Lock = .{};
var found: ?*const api.Api = null;

/// Null when the app has none. It looks again at the next call, because `boink dev` can bring the file later.
pub fn find() ?*const api.Api {
    lock.lock();
    defer lock.unlock();
    if (found == null) {
        const t = (if (linked) weak.boink_opus_api else (load() orelse return null).*) orelse return null;
        if (t.version == api.version) found = t;
    }
    return found;
}

const weak = struct {
    extern const boink_opus_api: ?*const api.Api;
};

const Symbol = *const ?*const api.Api;

/// The library stays open until the app ends.
fn load() ?Symbol {
    if (sys.windows) return win.load();
    var here: posix.Info = undefined;
    if (posix.dladdr(&find, &here) == 0) return null;
    const own = std.mem.span(here.file orelse return null);
    const folder = own[0 .. std.mem.lastIndexOfScalar(u8, own, '/') orelse return null];
    var path: [4096]u8 = undefined;
    const p = std.mem.print(path[0 .. path.len - 1], "{s}/" ++ file_name, .{folder}) catch return null;
    path[p.len] = 0;
    const now = 2;
    const library = posix.dlopen(path[0..p.len :0], now) orelse return null;
    return @ptrCast(@alignCast(posix.dlsym(library, "boink_opus_api") orelse return null));
}

const posix = struct {
    const Info = extern struct { file: ?[*:0]const u8, base: ?*anyopaque, name: ?[*:0]const u8, address: ?*anyopaque };
    extern fn dladdr(address: *const anyopaque, info: *Info) c_int;
    extern fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
    extern fn dlsym(library: *anyopaque, name: [*:0]const u8) ?*anyopaque;
};

const win = struct {
    extern "kernel32" fn GetModuleHandleExW(flags: u32, address: *const anyopaque, module: *?*anyopaque) callconv(.winapi) c_int;
    extern "kernel32" fn GetModuleFileNameW(module: ?*anyopaque, name: [*]u16, len: u32) callconv(.winapi) u32;
    extern "kernel32" fn LoadLibraryW(name: [*:0]const u16) callconv(.winapi) ?*anyopaque;
    extern "kernel32" fn GetProcAddress(module: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;
    const from_address = 4;
    const unchanged_count = 2;

    fn load() ?Symbol {
        var own: ?*anyopaque = null;
        if (GetModuleHandleExW(from_address | unchanged_count, &find, &own) == 0) return null;
        var path: [4096]u16 = undefined;
        const len = GetModuleFileNameW(own, &path, path.len);
        const name = std.unicode.utf8ToUtf16LeStringLiteral(file_name);
        const folder = std.mem.lastIndexOfAny(u16, path[0..len], &.{ '\\', '/' }) orelse return null;
        if (folder + 1 + name.len >= path.len) return null;
        @memcpy(path[folder + 1 ..][0..name.len], name);
        path[folder + 1 + name.len] = 0;
        const library = LoadLibraryW(path[0 .. folder + 1 + name.len :0]) orelse return null;
        return @ptrCast(@alignCast(GetProcAddress(library, "boink_opus_api") orelse return null));
    }
};
