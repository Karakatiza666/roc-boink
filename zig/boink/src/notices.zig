//! The folder `licenses/` of an app: the license texts of the code in it, one file for each part. An
//! author gives the folder to others with the app. A site has it beside index.html, a program beside
//! itself, a .app in Resources, an APK in assets/, an iOS app at its root.
//!
//! | File | When | Written by |
//! | --- | --- | --- |
//! | boink.md | each app: NOTICES.md of the platform (scripts/app-notices.py) | site.zig, `ship`, apk.sh, ios.sh |
//! | wgpu-native.md | the app has wgpu-native | dvuigpu.zig, macosgpu.zig, apk.sh |

const std = @import("std");
const Io = std.Io;
const stage = @import("stage.zig");

pub const dir = "licenses";
/// The file of a platform, beside its main.roc.
pub const platform_file = "NOTICES.md";
/// The same text in an app.
pub const own = "boink.md";

/// Copy the file `from` to `licenses/<name>` of the folder `to`.
pub fn place(a: std.mem.Allocator, io: Io, from: []const u8, to: []const u8, name: []const u8) !void {
    const cwd = Io.Dir.cwd();
    // A missing source makes no folder.
    _ = try cwd.statFile(io, from, .{});
    const folder = try std.fs.path.join(a, &.{ to, dir });
    try cwd.createDirPath(io, folder);
    try cwd.copyFile(from, cwd, try std.fs.path.join(a, &.{ folder, name }), io, .{});
}

/// NOTICES.md of the platform whose main.roc is in `platform`, or in a folder of it such as headless/.
/// Null: a platform of a checkout whose list only its release has, or a release before the file.
pub fn ofPlatform(a: std.mem.Allocator, io: Io, platform: []const u8) !?[]const u8 {
    for ([_][]const u8{ platform, std.fs.path.dirname(platform) orelse platform }) |folder| {
        const path = try std.fs.path.join(a, &.{ folder, platform_file });
        if (Io.Dir.cwd().statFile(io, path, .{})) |_| return path else |_| {}
    }
    return null;
}

/// Put boink.md beside the program `exe` (`.exe` is tried too) of the app file `app`, on the platform
/// `spec` of its header. False: the platform has no NOTICES.md.
pub fn ship(a: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map, app: []const u8, spec: []const u8, exe: []const u8) !bool {
    const cwd = Io.Dir.cwd();
    const file = for ([_][]const u8{ exe, try std.fmt.allocPrint(a, "{s}.exe", .{exe}) }) |p| {
        break cwd.openFile(io, p, .{}) catch continue;
    } else return true;
    defer file.close(io);
    // An archive is an app of a test host, not a program.
    var head: [7]u8 = undefined;
    const n = try file.readPositionalAll(io, &head, 0);
    if (std.mem.eql(u8, head[0..n], "!<arch>")) return true;
    const platform = if (stage.isUrl(spec))
        try stage.cacheDir(a, env, stage.urlHash(spec) orelse return false) orelse return false
    else
        std.fs.path.dirname(try std.fs.path.resolve(a, &.{ try std.process.currentPathAlloc(io, a), std.fs.path.dirname(app) orelse ".", spec })) orelse return false;
    const from = try ofPlatform(a, io, platform) orelse return false;
    try place(a, io, from, std.fs.path.dirname(exe) orelse ".", own);
    return true;
}

test "place and ofPlatform" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const platform = try std.fs.path.join(a, &.{ root, "pf" });
    try tmp.dir.createDirPath(io, "pf/headless");
    try std.testing.expect(try ofPlatform(a, io, platform) == null);
    try std.testing.expectError(error.FileNotFound, place(a, io, try std.fs.path.join(a, &.{ platform, platform_file }), root, own));
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, dir, .{}));
    try tmp.dir.writeFile(io, .{ .sub_path = "pf/" ++ platform_file, .data = "texts" });
    const found = (try ofPlatform(a, io, try std.fs.path.join(a, &.{ platform, "headless" }))).?;
    try std.testing.expectEqualStrings(found, (try ofPlatform(a, io, platform)).?);
    try place(a, io, found, root, own);
    try std.testing.expectEqualStrings("texts", try tmp.dir.readFileAlloc(io, dir ++ "/" ++ own, a, .unlimited));
}

test "ship: the notices of the platform with each program, and an archive has none" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fs.path.join(a, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const app = try std.fs.path.join(a, &.{ root, "app/app.roc" });
    const exe = try std.fs.path.join(a, &.{ root, "out/a" });
    var env = std.process.Environ.Map.init(a);
    for ([_][]const u8{ "app", "pf", "out" }) |d| try tmp.dir.createDirPath(io, d);
    // No program.
    try std.testing.expect(try ship(a, io, &env, app, "../pf/main.roc", exe));
    try tmp.dir.writeFile(io, .{ .sub_path = "out/a", .data = "\x7fELF" });
    try std.testing.expect(!try ship(a, io, &env, app, "../pf/main.roc", exe));
    try tmp.dir.writeFile(io, .{ .sub_path = "pf/" ++ platform_file, .data = "texts" });
    try std.testing.expect(try ship(a, io, &env, app, "../pf/main.roc", exe));
    try std.testing.expectEqualStrings("texts", try tmp.dir.readFileAlloc(io, "out/licenses/" ++ own, a, .unlimited));
    try tmp.dir.deleteTree(io, "out/licenses");
    try tmp.dir.writeFile(io, .{ .sub_path = "out/a", .data = "!<arch>\n" });
    try std.testing.expect(try ship(a, io, &env, app, "../pf/main.roc", exe));
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "out/licenses", .{}));
}
