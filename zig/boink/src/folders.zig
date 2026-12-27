//! The folders of an app in which a plugin claims files too (`Config.folders` of
//! packages/plugin/BoinkPlugin.roc): `content/boink/getting-started.md` with the folder `content`
//! is the module `BoinkGettingStarted`. A file beside the app file is claimed with or without a
//! folder, and its module is its name.
//!
//! | Part of a path in the folder | In the module name |
//! |---|---|
//! | a letter or a digit | stays; the first letter of each word is a capital (`FAQ` stays `FAQ`) |
//! | `/`, `-`, `_`, `.`, a space, other ASCII punctuation | ends a word and is left out |
//! | the extension | left out |
//! | another character (`é`), or a digit at the start of the whole name | an error |

const std = @import("std");
const Io = std.Io;

/// The directories of an app that are not for plugins: boink and the app use them.
const reserved = [_][]const u8{ "www", "routes" };

/// Why `path` cannot be a folder of a plugin; null when it can. It is names with `/` between
/// them, so it is in the app directory, and each file has one path.
pub fn problem(path: []const u8) ?[]const u8 {
    if (path.len == 0) return "is empty";
    if (path[0] == '/' or std.mem.indexOfAny(u8, path, "\\:") != null) return "is not a path from the app directory";
    var parts = std.mem.splitScalar(u8, path, '/');
    var first = true;
    while (parts.next()) |p| : (first = false) {
        if (p.len == 0) return "has a `/` too many";
        if (p[0] == '.') return "has a name that starts with a dot";
        for (p) |c| if (c < ' ' or c == 0x7f) return "has a control character";
        if (first) for (reserved) |r| if (std.mem.eql(u8, p, r)) return "is in a directory that boink uses for something else";
    }
    return null;
}

/// A folder in the record of the claims (main.zig `writeClaims`): a line `folder .md content`.
pub const Folder = struct { ext: []const u8, path: []const u8 };

pub fn recorded(line: []const u8) ?Folder {
    if (!std.mem.startsWith(u8, line, "folder .")) return null;
    const rest = line["folder ".len..];
    const sp = std.mem.indexOfScalar(u8, rest, ' ') orelse return null;
    // The record may be of an older boink, or changed by hand.
    if (problem(rest[sp + 1 ..]) != null) return null;
    return .{ .ext = rest[0..sp], .path = rest[sp + 1 ..] };
}

/// The path of the file `rel` (from the app directory) in `folder`; null when it is not there.
pub fn within(rel: []const u8, folder: []const u8) ?[]const u8 {
    if (rel.len <= folder.len + 1 or rel[folder.len] != '/' or !std.mem.startsWith(u8, rel, folder)) return null;
    return rel[folder.len + 1 ..];
}

/// The module of the file `path` of a folder (the table above); null when the path gives none.
pub fn moduleName(a: std.mem.Allocator, path: []const u8) !?[]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var start = true;
    for (path[0 .. path.len - std.fs.path.extension(path).len]) |c| {
        if (c < ' ' or c >= 0x7f) return null;
        if (std.ascii.isAlphanumeric(c)) {
            try out.append(a, if (start) std.ascii.toUpper(c) else c);
            start = false;
        } else start = true;
    }
    if (out.items.len == 0 or !std.ascii.isUpper(out.items[0])) return null;
    return out.items;
}

/// The name of the records of the file `rel` (`<name>.key`, `<name>.deps`): the path with its `/`
/// written `%2F`, so two `getting-started.md` have their own. A file beside the app has its name.
pub fn recordName(a: std.mem.Allocator, rel: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, rel, '/') == null) return rel;
    const escaped = try std.mem.replaceOwned(u8, a, rel, "%", "%25");
    const name = try std.mem.replaceOwned(u8, a, escaped, "/", "%2F");
    // A file name has at most 255 bytes.
    return if (name.len <= 200) name else std.fmt.allocPrint(a, "{x:0>16}.path", .{std.hash.Wyhash.hash(0, rel)});
}

/// The files of `folder` with an extension of `exts`, with its subdirectories, as sorted paths
/// from the app directory. Names that start with a dot are left out. With `err`: false after a
/// message for a folder that is not there, a link that leaves the app directory, and a link to a
/// directory. With none (boink dev looks for a change), these links are in the list.
pub fn list(a: std.mem.Allocator, io: Io, err: ?*std.ArrayList(u8), app_dir: []const u8, folder: []const u8, exts: []const []const u8, out: *std.ArrayList([]const u8)) !bool {
    const from = out.items.len;
    var w: Walk = .{ .a = a, .io = io, .err = err, .app_dir = app_dir, .exts = exts, .out = out };
    const path = try shown(a, app_dir, folder);
    var dir = Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch {
        if (err) |e| try e.print(a, "boink: {s} is not a directory, and a plugin of Build.roc reads its files from there\n", .{path});
        return err == null;
    };
    defer dir.close(io);
    if (err) |e| if (!try inside(a, io, app_dir, path)) {
        try e.print(a, "boink: {s} is a link that leaves the app directory. A plugin gets files of the app only\n", .{path});
        return false;
    };
    try w.walk(dir, folder);
    std.mem.sort([]const u8, out.items[from..], {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    return !w.failed;
}

/// The path of `rel` (from the app directory) as boink's messages have it.
pub fn shown(a: std.mem.Allocator, app_dir: []const u8, rel: []const u8) ![]const u8 {
    return if (app_dir.len == 0 or std.mem.eql(u8, app_dir, ".")) rel else std.fs.path.join(a, &.{ app_dir, rel });
}

/// Whether the file `path` is in `app_dir` when each link is followed. A path that is not there is:
/// reading it is an error of its own.
pub fn inside(a: std.mem.Allocator, io: Io, app_dir: []const u8, path: []const u8) !bool {
    const real = Io.Dir.cwd().realPathFileAlloc(io, path, a) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => return true,
    };
    const top = Io.Dir.cwd().realPathFileAlloc(io, if (app_dir.len == 0) "." else app_dir, a) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => return false,
    };
    const base = std.mem.trimEnd(u8, top, "/\\");
    return std.mem.startsWith(u8, real, base) and real.len > base.len and std.fs.path.isSep(real[base.len]);
}

const Walk = struct {
    a: std.mem.Allocator,
    io: Io,
    err: ?*std.ArrayList(u8),
    app_dir: []const u8,
    exts: []const []const u8,
    out: *std.ArrayList([]const u8),
    failed: bool = false,

    fn walk(w: *Walk, dir: Io.Dir, rel: []const u8) !void {
        var it = dir.iterate();
        while (try it.next(w.io)) |e| {
            // A README is about its directory, as beside the app file.
            if (e.name.len == 0 or e.name[0] == '.' or @import("plugin.zig").isReadme(e.name)) continue;
            const path = try std.fmt.allocPrint(w.a, "{s}/{s}", .{ rel, e.name });
            const claimed = for (w.exts) |x| {
                if (std.mem.eql(u8, x, std.fs.path.extension(e.name))) break true;
            } else false;
            switch (e.kind) {
                .directory => {
                    var sub = dir.openDir(w.io, e.name, .{ .iterate = true }) catch |x| {
                        // Removed since, or not readable.
                        if (w.err) |err| {
                            try err.print(w.a, "boink: cannot read {s}: {s}\n", .{ try shown(w.a, w.app_dir, path), @errorName(x) });
                            w.failed = true;
                        }
                        continue;
                    };
                    defer sub.close(w.io);
                    try w.walk(sub, path);
                },
                .file => if (claimed) try w.out.append(w.a, path),
                .sym_link => {
                    const is_dir = if (dir.openDir(w.io, e.name, .{})) |d| blk: {
                        d.close(w.io);
                        break :blk true;
                    } else |_| false;
                    if (!claimed and !is_dir) continue;
                    if (w.err) |err| {
                        const full = try shown(w.a, w.app_dir, path);
                        if (is_dir) {
                            try err.print(w.a, "boink: {s} is a link to a directory, which boink does not follow. Move the directory to that place\n", .{full});
                            w.failed = true;
                            continue;
                        }
                        if (!try inside(w.a, w.io, w.app_dir, full)) {
                            try err.print(w.a, "boink: {s} is a link that leaves the app directory. A plugin gets files of the app only\n", .{full});
                            w.failed = true;
                            continue;
                        }
                    }
                    try w.out.append(w.a, path);
                },
                else => {},
            }
        }
    }
};

test "folders: the module of a path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][2][]const u8{
        .{ "boink/getting-started.md", "BoinkGettingStarted" },
        .{ "web/getting-started.md", "WebGettingStarted" },
        .{ "intro.md", "Intro" },
        .{ "FAQ.md", "FAQ" },
        .{ "webSpecs.md", "WebSpecs" },
        .{ "how_to/v1.2 notes.md", "HowToV12Notes" },
        .{ "boink/2-setup.md", "Boink2Setup" },
        .{ "_x.md", "X" },
    }) |c| try std.testing.expectEqualStrings(c[1], (try moduleName(a, c[0])).?);
    for ([_][]const u8{ "2-setup.md", "über.md", "a/é.md", "-.md", "a\n.md" }) |bad| try std.testing.expect(try moduleName(a, bad) == null);
}

test "folders: the path of a folder, a file in it, the name of its records" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "content", "docs/content", "my docs" }) |good| try std.testing.expect(problem(good) == null);
    for ([_][]const u8{ "", ".", "..", "../x", "a/../b", "./a", "/a", "a/", "a//b", "a\\b", "C:/a", ".boink", "a/.git", "www", "www/a", "routes", "a\nb" }) |bad| try std.testing.expect(problem(bad) != null);
    try std.testing.expectEqualStrings("a/b.md", within("content/a/b.md", "content").?);
    for ([_][]const u8{ "content", "content/", "contents/b.md", "b.md" }) |bad| try std.testing.expect(within(bad, "content") == null);
    const f = recorded("folder .md my docs").?;
    try std.testing.expectEqualStrings(".md", f.ext);
    try std.testing.expectEqualStrings("my docs", f.path);
    for ([_][]const u8{ ".md markdown", "virtual folder p", "folder .md", "folder .md ../x" }) |bad| try std.testing.expect(recorded(bad) == null);
    try std.testing.expectEqualStrings("Post.md", try recordName(a, "Post.md"));
    try std.testing.expectEqualStrings("content%2Fa%25b.md", try recordName(a, "content/a%b.md"));
    const long: [240]u8 = @splat('x');
    try std.testing.expect((try recordName(a, "content/" ++ long ++ ".md")).len < 40);
}

test "folders: the files, with links that stay in the app and links that leave it" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app_dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    for ([_][]const u8{ "app/content/b/deep", "app/content/.git", "app/empty", "app2" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][]const u8{ "app/content/b/deep/x.md", "app/content/a.md", "app/content/a.txt", "app/content/b/README.md", "app/content/.git/no.md", "app/content/.no.md", "app/Beside.md", "app2/secret.md" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = "x" });
    var err: std.ArrayList(u8) = .empty;
    var out: std.ArrayList([]const u8) = .empty;
    const T = struct {
        fn want(got: []const []const u8, names: []const []const u8) !void {
            try std.testing.expectEqual(names.len, got.len);
            for (names, got) |n, g| try std.testing.expectEqualStrings(n, g);
        }
        fn has(text: []const u8, part: []const u8) !void {
            if (std.mem.indexOf(u8, text, part) == null) {
                std.debug.print("no \"{s}\" in:\n{s}\n", .{ part, text });
                return error.TestUnexpectedResult;
            }
        }
    };
    try std.testing.expect(try list(a, io, &err, app_dir, "content", &.{".md"}, &out));
    try T.want(out.items, &.{ "content/a.md", "content/b/deep/x.md" });
    try std.testing.expect(!try list(a, io, &err, app_dir, "none", &.{".md"}, &out));
    try T.has(err.items, "/app/none is not a directory");
    // A link to a file of the app is a file.
    try tmp.dir.symLink(io, "../Beside.md", "app/content/in.md", .{});
    out.clearRetainingCapacity();
    err.clearRetainingCapacity();
    try std.testing.expect(try list(a, io, &err, app_dir, "content", &.{".md"}, &out));
    try T.want(out.items, &.{ "content/a.md", "content/b/deep/x.md", "content/in.md" });
    // `app2` starts with the name of the app directory and is not in it.
    try tmp.dir.symLink(io, "../../app2/secret.md", "app/content/out.md", .{});
    try tmp.dir.symLink(io, "../../app2", "app/content/dir", .{});
    try tmp.dir.symLink(io, "../app2", "app/far", .{});
    out.clearRetainingCapacity();
    try std.testing.expect(!try list(a, io, &err, app_dir, "content", &.{".md"}, &out));
    try T.want(out.items, &.{ "content/a.md", "content/b/deep/x.md", "content/in.md" });
    try T.has(err.items, "/app/content/out.md is a link that leaves the app directory");
    try T.has(err.items, "/app/content/dir is a link to a directory");
    try std.testing.expect(!try list(a, io, &err, app_dir, "far", &.{".md"}, &out));
    try T.has(err.items, "/app/far is a link that leaves the app directory");
    // boink dev sees the links, so a change of one is a build.
    out.clearRetainingCapacity();
    try std.testing.expect(try list(a, io, null, app_dir, "content", &.{".md"}, &out));
    try T.want(out.items, &.{ "content/a.md", "content/b/deep/x.md", "content/dir", "content/in.md", "content/out.md" });
}
