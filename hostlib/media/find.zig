//! Finds the libraries that only some apps have: `libboink_audio` for `libboink_media`, and `libboink_opus` for
//! `libboink_audio`. On Android and iOS the app is linked with them. Elsewhere each is a file beside the library that
//! needs it, which opens it at the first use.
const std = @import("std");
const builtin = @import("builtin");
const sys = @import("sys.zig");

const linked = builtin.abi.isAndroid() or builtin.os.tag == .ios;

/// `name` is `boink_x`, the library file is `libboink_x` with the suffix of the system, and its table is `boink_x_api`.
/// `api` has `Api` and `version`.
pub fn Library(comptime api: type, comptime name: []const u8) type {
    return struct {
        const file_name = switch (builtin.os.tag) {
            .windows => name ++ ".dll",
            .macos => "lib" ++ name ++ ".dylib",
            else => "lib" ++ name ++ ".so",
        };
        const symbol: [:0]const u8 = name ++ "_api";
        const Symbol = *const ?*const api.Api;

        var lock: sys.Lock = .{};
        var found: ?*const api.Api = null;

        /// Null when the app has none. It looks again at the next call, because `boink dev` can bring the file later.
        pub fn table() ?*const api.Api {
            lock.lock();
            defer lock.unlock();
            if (found == null) {
                const at: Symbol = if (linked) @extern(Symbol, .{ .name = symbol }) else @ptrCast(@alignCast(load(file_name, symbol) orelse return null));
                const t = at.* orelse return null;
                if (t.version == api.version) found = t;
            }
            return found;
        }
    };
}

/// The address of `symbol` in the library `file_name` beside this one. The library stays open until the app ends.
fn load(comptime file_name: []const u8, comptime symbol: [:0]const u8) ?*anyopaque {
    if (sys.windows) return win.load(file_name, symbol);
    var here: posix.Info = undefined;
    if (posix.dladdr(&anchor, &here) == 0) return null;
    const own = std.mem.span(here.file orelse return null);
    const folder = own[0 .. std.mem.lastIndexOfScalar(u8, own, '/') orelse return null];
    var path: [4096]u8 = undefined;
    const p = std.mem.print(path[0 .. path.len - 1], "{s}/" ++ file_name, .{folder}) catch return null;
    path[p.len] = 0;
    const now = 2;
    const library = posix.dlopen(path[0..p.len :0], now) orelse return null;
    return posix.dlsym(library, symbol);
}

/// An address in this library.
fn anchor() void {}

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

    fn load(comptime file_name: []const u8, symbol: [*:0]const u8) ?*anyopaque {
        var own: ?*anyopaque = null;
        if (GetModuleHandleExW(from_address | unchanged_count, &anchor, &own) == 0) return null;
        var path: [4096]u16 = undefined;
        const len = GetModuleFileNameW(own, &path, path.len);
        const name = std.unicode.utf8ToUtf16LeStringLiteral(file_name);
        const folder = std.mem.lastIndexOfAny(u16, path[0..len], &.{ '\\', '/' }) orelse return null;
        if (folder + 1 + name.len >= path.len) return null;
        @memcpy(path[folder + 1 ..][0..name.len], name);
        path[folder + 1 + name.len] = 0;
        const library = LoadLibraryW(path[0 .. folder + 1 + name.len :0]) orelse return null;
        return GetProcAddress(library, symbol);
    }
};
