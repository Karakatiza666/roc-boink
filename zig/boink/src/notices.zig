//! The folder `licenses/` of an app: the license texts of the code in it, one file for each part. An
//! author gives the folder to others with the app. A site has it beside index.html, a program beside
//! itself, a .app in Resources, an APK in assets/, an iOS app at its root.
//!
//! | File | When | Written by |
//! | --- | --- | --- |
//! | boink.md | each app: NOTICES.md of the platform (scripts/app-notices.py) | site.zig, media.zig, apk.sh, ios.sh |
//! | boink-packs.md, boink-audio.md, boink-opus.md | the app has that library of `media.Part` | the same |
//! | wgpu-native.md | the app has wgpu-native | dvuigpu.zig, macosgpu.zig, apk.sh, ios.sh |

const std = @import("std");
const Io = std.Io;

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

/// Remove `licenses/<name>` of the folder `to`, which a build before has left.
pub fn remove(a: std.mem.Allocator, io: Io, to: []const u8, name: []const u8) !void {
    Io.Dir.cwd().deleteFile(io, try std.fs.path.join(a, &.{ to, dir, name })) catch {};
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

test "place, remove and ofPlatform" {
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
    try remove(a, io, root, own);
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, dir ++ "/" ++ own, .{}));
}
