//! The messages that a plugin gives (`BoinkPlugin.Diag`), told as boink's own (diag.zig).

const std = @import("std");
const Io = std.Io;
const diagm = @import("diag.zig");
const foldersm = @import("folders.zig");
const pluginm = @import("plugin.zig");
const plugin_pathm = @import("plugin_path.zig");

/// The file of a message that names none: the claimed file, or the place of the plugin in `Build.roc`.
pub const Own = struct {
    /// As the messages have it.
    path: []const u8,
    /// From the app directory, as the plugin names it.
    rel: []const u8 = "",
    src: []const u8,
    /// The place of each message in `src`. Null: the line and column of the message.
    at: ?usize = null,
};

/// Tell `diags` of the plugin `plugin`. A path of a message that leaves the app directory
/// (plugin_path.zig) is told with no line of the file. False: one of them is an error, which stops
/// the build also in the reply of a hook that gave an output.
pub fn tell(a: std.mem.Allocator, io: Io, err: *std.ArrayList(u8), app_dir: []const u8, plugin: []const u8, own: Own, diags: []const pluginm.Diag) !bool {
    var good = true;
    for (diags) |x| {
        const is_own = x.file.len == 0 or std.mem.eql(u8, x.file, own.rel);
        var d: diagm.Diag = .{
            .gpa = a,
            .file = if (is_own) own.path else try foldersm.shown(a, app_dir, x.file),
            .src = if (is_own) own.src else try textOf(a, io, app_dir, x.file),
        };
        const at = if (is_own and own.at != null) own.at.? else diagm.posOf(d.src, x.line, x.col);
        const fmt = "{s}\n\nThe plugin `{s}` reports this.";
        switch (x.severity) {
            .warning => try d.warn(at, x.title, fmt, .{ x.text, plugin }),
            .@"error" => switch (d.report(at, x.title, fmt, .{ x.text, plugin })) {
                error.Reported => good = false,
                else => |e| return e,
            },
        }
        try err.appendSlice(a, d.out.items);
    }
    return good;
}

/// The text of the file `path` of the app; "" for a file that a plugin may not name, one that is
/// not there, and one that is not text.
fn textOf(a: std.mem.Allocator, io: Io, app_dir: []const u8, path: []const u8) ![]const u8 {
    const real = switch (try plugin_pathm.resolve(a, io, app_dir, path)) {
        .ok => |real| real,
        .refused => return "",
    };
    const text = Io.Dir.cwd().readFileAlloc(io, real, a, .limited(16 << 20)) catch return "";
    const is_text = std.mem.indexOfScalar(u8, text, 0) == null and std.unicode.utf8ValidateSlice(text);
    return if (is_text) text else "";
}

test "tell: the claimed file, another file of the app, a binary file, a path out of the app, a warning" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    try tmp.dir.createDirPath(io, "app");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/other.txt", .data = "one\ntwo\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "app/a.bin", .data = "se\x00cret" });
    try tmp.dir.writeFile(io, .{ .sub_path = "out.txt", .data = "secret\n" });
    var err: std.ArrayList(u8) = .empty;
    const own: Own = .{ .path = "app/A.x", .rel = "A.x", .src = "first\nsecond\n" };
    const good = try tell(a, io, &err, app_dir, "p", own, &.{
        .{ .line = 2, .col = 3, .title = "NONE", .text = "x" },
        .{ .line = 2, .col = 1, .title = "SAME", .text = "x", .file = "A.x" },
        .{ .line = 2, .col = 2, .title = "OTHER", .text = "x", .file = "other.txt", .severity = .warning },
        .{ .title = "BINARY", .text = "x", .file = "a.bin" },
        .{ .title = "OUT", .text = "x", .file = "../out.txt" },
    });
    try std.testing.expect(!good);
    try std.testing.expect(try tell(a, io, &err, app_dir, "p", own, &.{.{ .title = "ONLY", .severity = .warning }}));
    const other = try std.fmt.allocPrint(a, "── ○ OTHER ── {s}/other.txt:2:2\n\n2 | two\n", .{app_dir});
    for ([_][]const u8{ "── ● NONE ── app/A.x:2:3\n\n2 | second\n      ^", "── ● SAME ── app/A.x:2:1\n\n2 | second\n", other, "BINARY ── ", "OUT ── ", "The plugin `p` reports this." }) |want|
        try std.testing.expect(std.mem.indexOf(u8, err.items, want) != null);
    try std.testing.expect(std.mem.indexOf(u8, err.items, "cret") == null);
}
