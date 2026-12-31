//! The app file of a command that takes one (check, build, test, run, dev, site, bundle, plugin
//! pin): the file the arguments give, else `app.roc` of the working directory, else its
//! `src/app.roc`. Each of these commands asks `resolve`, so the names and the two messages are
//! here only.

const std = @import("std");
const Io = std.Io;

/// The app file of a directory.
pub const name = "app.roc";
/// The app file of a project, as `boink new` writes it.
pub const src_name = "src/" ++ name;
/// The files that a command looks for, in this order.
const defaults = [_][]const u8{ name, src_name };

/// The app file of the directory `dir_path`: `app.roc`, `main.roc` (also the one of a package), else a
/// `.roc` file whose header is `app`.
pub fn of(a: std.mem.Allocator, io: Io, dir_path: []const u8) ?[]const u8 {
    var dir = Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return null;
    defer dir.close(io);
    for ([_][]const u8{ name, "main.roc" }) |n| {
        dir.access(io, n, .{}) catch continue;
        return n;
    }
    var it = dir.iterate();
    while (it.next(io) catch null) |e| {
        if (!std.mem.endsWith(u8, e.name, ".roc")) continue;
        const text = dir.readFileAlloc(io, e.name, a, .limited(1 << 20)) catch continue;
        var t = std.mem.trimStart(u8, text, " \t\r\n");
        while (std.mem.startsWith(u8, t, "#")) t = std.mem.trimStart(u8, t[(std.mem.indexOfScalar(u8, t, '\n') orelse t.len)..], " \t\r\n");
        if (std.mem.startsWith(u8, t, "app ") or std.mem.startsWith(u8, t, "app[")) return a.dupe(u8, e.name) catch null;
    }
    return null;
}

pub const Found = struct {
    /// Null: no argument and none of `defaults` in the directory.
    path: ?[]const u8,
    /// What the command says on stderr ("" for a file of the arguments).
    line: []const u8,
};

/// The app file of `boink <cmd>`. `given`: the file of the arguments; `dir`: the working
/// directory.
pub fn resolve(a: std.mem.Allocator, io: Io, dir: Io.Dir, cmd: []const u8, given: ?[]const u8) !Found {
    if (given) |path| return .{ .path = path, .line = "" };
    for (defaults) |path| {
        const st = dir.statFile(io, path, .{}) catch continue;
        if (st.kind == .file)
            return .{ .path = path, .line = try std.fmt.allocPrint(a, "boink {s}: using {s} of the working directory\n", .{ cmd, path }) };
    }
    return .{ .path = null, .line = try std.fmt.allocPrint(a, "boink {s}: no {s} or {s} in the working directory: give the app file\n", .{ cmd, name, src_name }) };
}

/// The roc arguments of `boink <cmd>` that name no app, with `path` added: at the end, and for
/// `run` before `--`, whose words are the app's.
pub fn add(a: std.mem.Allocator, cmd: []const u8, args: []const [:0]const u8, path: []const u8) ![]const [:0]const u8 {
    var at = args.len;
    if (std.mem.eql(u8, cmd, "run")) for (args, 0..) |x, k| if (std.mem.eql(u8, x, "--")) {
        at = k;
        break;
    };
    var all: std.ArrayList([:0]const u8) = .empty;
    try all.appendSlice(a, args[0..at]);
    try all.append(a, try a.dupeSentinel(u8, path, 0));
    try all.appendSlice(a, args[at..]);
    return all.items;
}

test "resolve: the argument, else app.roc of the directory, else src/app.roc, else the error" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const none = try resolve(a, io, tmp.dir, "check", null);
    try std.testing.expect(none.path == null);
    try std.testing.expectEqualStrings("boink check: no app.roc or src/app.roc in the working directory: give the app file\n", none.line);

    // `main.roc` is no default, and a directory is no app file.
    try tmp.dir.writeFile(io, .{ .sub_path = "main.roc", .data = "" });
    try tmp.dir.createDirPath(io, name);
    try std.testing.expect((try resolve(a, io, tmp.dir, "check", null)).path == null);
    try tmp.dir.deleteDir(io, name);

    try tmp.dir.createDirPath(io, "src");
    try tmp.dir.writeFile(io, .{ .sub_path = src_name, .data = "" });
    const nested = try resolve(a, io, tmp.dir, "dev", null);
    try std.testing.expectEqualStrings("src/app.roc", nested.path orelse "");
    try std.testing.expectEqualStrings("boink dev: using src/app.roc of the working directory\n", nested.line);

    // `app.roc` comes first.
    try tmp.dir.writeFile(io, .{ .sub_path = name, .data = "" });
    const found = try resolve(a, io, tmp.dir, "build", null);
    try std.testing.expectEqualStrings("app.roc", found.path.?);
    try std.testing.expectEqualStrings("boink build: using app.roc of the working directory\n", found.line);

    const given = try resolve(a, io, tmp.dir, "run", "x/other.roc");
    try std.testing.expectEqualStrings("x/other.roc", given.path.?);
    try std.testing.expectEqualStrings("", given.line);
}

test "add: the path at the end, for run before --" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { cmd: []const u8, in: []const [:0]const u8, out: []const u8 }{
        .{ .cmd = "build", .in = &.{ "-o", "x" }, .out = "-o x src/app.roc" },
        .{ .cmd = "run", .in = &.{ "--opt=dev", "--", "a" }, .out = "--opt=dev src/app.roc -- a" },
        .{ .cmd = "test", .in = &.{}, .out = "src/app.roc" },
    }) |c| {
        var got: std.ArrayList(u8) = .empty;
        for (try add(a, c.cmd, c.in, src_name), 0..) |x, k| {
            if (k > 0) try got.append(a, ' ');
            try got.appendSlice(a, x);
        }
        try std.testing.expectEqualStrings(c.out, got.items);
    }
}
