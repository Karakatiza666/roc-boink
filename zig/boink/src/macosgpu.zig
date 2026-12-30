//! The GPU libraries of a macOS app (GPUREL). The engine loads libboink_gpu.dylib by dlopen at
//! the first GPU kind, from `@executable_path/../Frameworks` or beside the program, and that
//! loads libwgpu_native.dylib. So `boink build` of a macOS program that uses core `GpuDevice`
//! puts both beside the program, and the license list of wgpu-native into `licenses/`. Another program gets nothing.
//!
//! They come from `gpu/` of the URL platform bundle in roc's package cache (release-macos.sh),
//! or for a platform of a repository from `zig-out/macos-gpu` (`zig build -Dgpu macos-gpu`);
//! `GPU_DIR` names another directory, as for scripts/macos.sh.

const std = @import("std");
const Io = std.Io;
const noticesm = @import("notices.zig");
const stage = @import("stage.zig");

/// The mark of `GpuDevice.open!` (as apk.sh and scripts/macos.sh `uses_gpu`).
pub const mark = "boink:core.GpuDevice.open!";
pub const libs = [_][]const u8{ "libboink_gpu.dylib", "libwgpu_native.dylib" };
/// The license list in `licenses/` of the app (every license text in full, scripts/wgpu-licenses.py).
pub const notices = "wgpu-native.md";

/// A Mach-O program or universal file (the Linux test target of the platform is an ar archive).
pub fn isMachO(data: []const u8) bool {
    if (data.len < 4) return false;
    const magic = std.mem.readInt(u32, data[0..4], .little);
    return magic == 0xfeedfacf or magic == 0xbebafeca;
}

pub fn needsLibs(data: []const u8) bool {
    return isMachO(data) and std.mem.indexOf(u8, data, mark) != null;
}

/// The directory of the libraries for the app's platform line `spec`, and whether a release
/// bundle gives it (then a missing file is an error, not a note).
pub fn sourceDir(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app_dir: []const u8, spec: []const u8) !?struct { dir: []const u8, bundle: bool } {
    if (env.get("GPU_DIR")) |d| if (d.len > 0) return .{ .dir = d, .bundle = false };
    if (stage.isUrl(spec)) {
        const hash = stage.urlHash(spec) orelse return null;
        const dir = try stage.cacheDir(a, env, hash) orelse return null;
        return .{ .dir = try std.fs.path.join(a, &.{ dir, "gpu" }), .bundle = true };
    }
    const cwd = try std.process.currentPathAlloc(io, a);
    const file = try std.fs.path.resolve(a, &.{ cwd, app_dir, spec });
    const platform_dir = std.fs.path.dirname(file) orelse return null;
    return .{ .dir = try std.fs.path.resolve(a, &.{ platform_dir, "../../zig-out/macos-gpu" }), .bundle = false };
}

/// Copy the libraries and the license list from `from` into `to`. The first missing file, or
/// null. The repository's step names the list THIRD_PARTY_LICENSES.md.
pub fn place(a: std.mem.Allocator, io: Io, from: []const u8, to: []const u8) !?[]const u8 {
    const cwd = Io.Dir.cwd();
    var list = try std.fs.path.join(a, &.{ from, notices });
    if (cwd.statFile(io, list, .{})) |_| {} else |_| list = try std.fs.path.join(a, &.{ from, "THIRD_PARTY_LICENSES.md" });
    var sources: [libs.len + 1][]const u8 = undefined;
    for (libs, 0..) |f, k| sources[k] = try std.fs.path.join(a, &.{ from, f });
    sources[libs.len] = list;
    for (sources) |s| _ = cwd.statFile(io, s, .{}) catch return s;
    for (sources[0..libs.len], libs) |s, name| {
        const dest = try std.fs.path.join(a, &.{ to, name });
        // A new file, not a write into the old one: macOS keeps the signature of a file it ran.
        cwd.deleteFile(io, dest) catch {};
        try cwd.copyFile(s, cwd, dest, io, .{});
    }
    try noticesm.place(a, io, list, to, notices);
    return null;
}

test "needsLibs: a Mach-O with the mark only" {
    try std.testing.expect(needsLibs("\xcf\xfa\xed\xfe.." ++ mark));
    try std.testing.expect(!needsLibs("\xcf\xfa\xed\xfe.. no mark"));
    try std.testing.expect(!needsLibs("!<arch>\n" ++ mark));
}

test "place: the libraries and the list; nothing when one is missing" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const from = try std.fs.path.join(a, &.{ root, "from" });
    const to = try std.fs.path.join(a, &.{ root, "to" });
    try tmp.dir.createDirPath(io, "from");
    try tmp.dir.createDirPath(io, "to");
    try tmp.dir.writeFile(io, .{ .sub_path = "from/libboink_gpu.dylib", .data = "g" });
    try tmp.dir.writeFile(io, .{ .sub_path = "from/wgpu-native.md", .data = "n" });
    const missing = (try place(a, io, from, to)).?;
    try std.testing.expect(std.mem.endsWith(u8, missing, "libwgpu_native.dylib"));
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "to/libboink_gpu.dylib", .{}));
    try tmp.dir.writeFile(io, .{ .sub_path = "from/libwgpu_native.dylib", .data = "w" });
    try std.testing.expect(try place(a, io, from, to) == null);
    for (libs ++ [_][]const u8{"licenses/" ++ notices}) |f| _ = try tmp.dir.statFile(io, try std.fs.path.join(a, &.{ "to", f }), .{});
}
