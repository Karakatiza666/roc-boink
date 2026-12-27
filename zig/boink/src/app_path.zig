//! The app file of a command that takes one (check, build, test, run, dev, site): the file the
//! arguments give, else `app.roc` of the working directory. Each of these commands asks
//! `resolve`, so the name and the two messages are here only.

const std = @import("std");
const Io = std.Io;

/// The app file of a directory, as `boink new` writes it.
pub const name = "app.roc";

pub const Found = struct {
    /// Null: no argument and no `name` in the directory.
    path: ?[]const u8,
    /// What the command says on stderr ("" for a file of the arguments).
    line: []const u8,
};

/// The app file of `boink <cmd>`. `given`: the file of the arguments; `dir`: the working
/// directory.
pub fn resolve(a: std.mem.Allocator, io: Io, dir: Io.Dir, cmd: []const u8, given: ?[]const u8) !Found {
    if (given) |path| return .{ .path = path, .line = "" };
    const st = dir.statFile(io, name, .{}) catch null;
    if (st != null and st.?.kind == .file)
        return .{ .path = name, .line = try std.fmt.allocPrint(a, "boink {s}: using {s} of the working directory\n", .{ cmd, name }) };
    return .{ .path = null, .line = try std.fmt.allocPrint(a, "boink {s}: no {s} in the working directory: give the app file\n", .{ cmd, name }) };
}

/// The roc arguments of `boink <cmd>` that name no app, with `name` added: at the end, and for
/// `run` before `--`, whose words are the app's.
pub fn add(a: std.mem.Allocator, cmd: []const u8, args: []const [:0]const u8) ![]const [:0]const u8 {
    var at = args.len;
    if (std.mem.eql(u8, cmd, "run")) for (args, 0..) |x, k| if (std.mem.eql(u8, x, "--")) {
        at = k;
        break;
    };
    var all: std.ArrayList([:0]const u8) = .empty;
    try all.appendSlice(a, args[0..at]);
    try all.append(a, name);
    try all.appendSlice(a, args[at..]);
    return all.items;
}

test "resolve: the argument, else app.roc of the directory, else the error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const none = try resolve(a, io, tmp.dir, "check", null);
    try std.testing.expect(none.path == null);
    try std.testing.expectEqualStrings("boink check: no app.roc in the working directory: give the app file\n", none.line);

    // `main.roc` is no default, and a directory is no app file.
    try tmp.dir.writeFile(io, .{ .sub_path = "main.roc", .data = "" });
    try tmp.dir.createDirPath(io, name);
    try std.testing.expect((try resolve(a, io, tmp.dir, "check", null)).path == null);
    try tmp.dir.deleteDir(io, name);

    try tmp.dir.writeFile(io, .{ .sub_path = name, .data = "" });
    const found = try resolve(a, io, tmp.dir, "build", null);
    try std.testing.expectEqualStrings("app.roc", found.path.?);
    try std.testing.expectEqualStrings("boink build: using app.roc of the working directory\n", found.line);

    const given = try resolve(a, io, tmp.dir, "run", "x/other.roc");
    try std.testing.expectEqualStrings("x/other.roc", given.path.?);
    try std.testing.expectEqualStrings("", given.line);
}

test "add: at the end, for run before --" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { cmd: []const u8, in: []const [:0]const u8, out: []const u8 }{
        .{ .cmd = "build", .in = &.{ "-o", "x" }, .out = "-o x app.roc" },
        .{ .cmd = "run", .in = &.{ "--opt=dev", "--", "a" }, .out = "--opt=dev app.roc -- a" },
        .{ .cmd = "test", .in = &.{}, .out = "app.roc" },
    }) |c| {
        var got: std.ArrayList(u8) = .empty;
        for (try add(a, c.cmd, c.in), 0..) |x, k| {
            if (k > 0) try got.append(a, ' ');
            try got.appendSlice(a, x);
        }
        try std.testing.expectEqualStrings(c.out, got.items);
    }
}
