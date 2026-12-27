//! The paths that a plugin names (PL1): the files of a transform's `deps`, the file imports of
//! the module that its text makes, the files that it claims, and its own name (a directory of
//! boink's store). A Roc plugin only computes, so such a path must not give it a file from
//! outside the app: it resolves inside the app directory, also after each link is followed.
//! boink reads nothing through a path that this file refuses. The same rule holds for an Exe
//! plugin, for the paths that boink reads or writes for it.
//!
//! Every check of a plugin path goes through this file. `roots` is the one place that says
//! which directories a path may resolve into.
//!
//! A plugin cannot name a hidden file or directory (a name that starts with a dot, as `.env` or
//! `.git/config`), and a link cannot lead it to one: the real path, from its root, passes the
//! same rule. The one exception is `.boink/node_modules/` directly in the app directory; a
//! hidden name below it is refused again.
//!
//! There are two kinds of root (`Root`): the app directory, for a path that a plugin names at
//! run time, and the directory of a package, for the `import "file"` paths of a package of the
//! plugin runner (`moduleImport`, runner.zig; docs/design/plugin-imports-design.md).

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// The real paths of the directories that a plugin may have files of; `app` is the real path
/// of the app directory, and today it is the only one. A later change can add a root here (the
/// real directory of a package under the app's `node_modules/`, which a pnpm link puts
/// outside the app) and no caller changes. Today such a link is refused.
pub fn roots(a: std.mem.Allocator, app: []const u8) ![]const []const u8 {
    return a.dupe([]const u8, &.{app});
}

/// Whether a plugin may have the file at the real path `real`: it is below one of `dirs`
/// (`roots`).
pub fn allowed(real: []const u8, dirs: []const []const u8) bool {
    for (dirs) |dir| if (under(real, dir)) return true;
    return false;
}

/// Whether `real` is below the directory `dir`, at a path boundary (`/a/app2` is not below
/// `/a/app`). The directory itself is not below itself.
fn under(real: []const u8, dir: []const u8) bool {
    return underOn(builtin.os.tag == .windows, real, dir);
}

/// `under` with the separators of Windows (`\` and `/`: a real path there is `C:\a\app`) or
/// of the other systems (`/` only; `\` is a character of a name). The tests of both run on
/// every system. Both paths are real paths from the system, so their case is the same.
fn underOn(windows: bool, real: []const u8, dir: []const u8) bool {
    const base = std.mem.trimEnd(u8, dir, if (windows) "/\\" else "/");
    return real.len > base.len + 1 and std.mem.startsWith(u8, real, base) and isSep(windows, real[base.len]);
}

fn isSep(windows: bool, c: u8) bool {
    return c == '/' or (windows and c == '\\');
}

/// The directory that a path must stay in: the app directory, or the directory of a plugin
/// package (with no `.boink/node_modules/` exception).
pub const Root = struct {
    dir: []const u8,
    kind: enum { app, package } = .app,

    fn leaves(r: Root) []const u8 {
        return if (r.kind == .app) app_leaves else package_leaves;
    }
    fn linkLeaves(r: Root) []const u8 {
        return if (r.kind == .app) app_link_leaves else package_link_leaves;
    }
};

const app_leaves = "is not inside the app directory";
const app_link_leaves = "is a link, or goes through a link, that leaves the app directory";
const package_leaves = "is not inside the package directory";
const package_link_leaves = "is a link, or goes through a link, that leaves the package directory";
const hidden = "names a hidden file or directory (a name that starts with a dot)";
const link_hidden = "is a link, or goes through a link, to a hidden file or directory (a name that starts with a dot)";

/// Whether a part of the path `path` (from the app directory) is hidden: its name starts with
/// a dot. `.` and `..` are not names, and `.boink` before `node_modules` at the top is the one
/// exception. On Windows a real path has `\` between its names.
fn hasHidden(windows: bool, exception: bool, path: []const u8) bool {
    var parts = std.mem.tokenizeAny(u8, path, if (windows) "/\\" else "/");
    var depth: usize = 0;
    while (parts.next()) |p| {
        if (std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..")) {
            depth -|= 1;
            continue;
        }
        if (p[0] == '.') {
            if (!exception or depth != 0 or !std.mem.eql(u8, p, ".boink")) return true;
            var rest = parts;
            const next = while (rest.next()) |n| {
                if (!std.mem.eql(u8, n, ".")) break n;
            } else return true;
            if (!std.mem.eql(u8, next, "node_modules")) return true;
        }
        depth += 1;
    }
    return false;
}

/// Why the text `path` cannot be a path that a plugin names (from the app directory, with `/`);
/// null when its text is good. It reads no file, so it does not see links (`resolve` does).
pub fn textProblem(path: []const u8) ?[]const u8 {
    return formProblem(path) orelse depthProblem(.{ .dir = "" }, path) orelse if (hasHidden(false, true, path)) hidden else null;
}

/// The part of `textProblem` about how the path is written.
fn formProblem(path: []const u8) ?[]const u8 {
    if (path.len == 0) return "is empty";
    for (path) |c| if (c < ' ' or c == 0x7f) return "has a control character";
    if (path[0] == '/') return "is an absolute path";
    // The same text must mean the same file on each system.
    if (std.mem.indexOfScalar(u8, path, '\\') != null) return "has a `\\`; a path has `/` between its names";
    if (path.len > 1 and path[1] == ':' and std.ascii.isAlphabetic(path[0])) return "starts with a drive letter";
    return null;
}

/// The part of `textProblem` about `..` above the root.
fn depthProblem(root: Root, path: []const u8) ?[]const u8 {
    var depth: usize = 0;
    var parts = std.mem.tokenizeScalar(u8, path, '/');
    while (parts.next()) |p| {
        if (std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..")) {
            if (depth == 0) return root.leaves();
            depth -= 1;
        } else depth += 1;
    }
    return if (depth == 0) root.leaves() else null;
}

pub const Resolved = union(enum) {
    /// The path to read: absolute, with each link followed. It may not exist.
    ok: []const u8,
    /// Why boink does not read the path: the end of a sentence that starts with it.
    refused: []const u8,
};

/// The file that the plugin path `path` names in `app_dir`. Read `ok`, not `path`: it is the
/// file that was checked.
pub fn resolve(a: std.mem.Allocator, io: Io, app_dir: []const u8, path: []const u8) !Resolved {
    return resolveIn(a, io, .{ .dir = app_dir }, path);
}

/// `resolve` in any root.
pub fn resolveIn(a: std.mem.Allocator, io: Io, root: Root, path: []const u8) !Resolved {
    return resolveAs(a, io, root, path, path);
}

/// The file that the `import "path"` of the module `module` (its name in the package of
/// `root`, `sub/X.roc`) names: roc takes the path from the directory of the module.
pub fn moduleImport(a: std.mem.Allocator, io: Io, root: Root, module: []const u8, path: []const u8) !Resolved {
    const slash = std.mem.lastIndexOfAny(u8, module, if (builtin.os.tag == .windows) "/\\" else "/");
    const full = if (slash) |at| try std.mem.concat(a, u8, &.{ module[0..at], "/", path }) else path;
    if (builtin.os.tag == .windows and slash != null) std.mem.replaceScalar(u8, @constCast(full[0..slash.?]), '\\', '/');
    return resolveAs(a, io, root, full, path);
}

/// `resolveIn` of a path that boink joined: `path` is from the root, and `named` is the
/// part that the plugin wrote. The hidden names that boink added (the stage `.boink/<app>/`)
/// are not the plugin's; its real target is checked in each case.
pub fn resolveAs(a: std.mem.Allocator, io: Io, root: Root, path: []const u8, named: []const u8) !Resolved {
    const app = root.kind == .app;
    if (formProblem(named) orelse formProblem(path) orelse depthProblem(root, path)) |why| return .{ .refused = why };
    if (hasHidden(false, app, named)) return .{ .refused = hidden };
    const top = try realOf(a, io, if (root.dir.len == 0) "." else root.dir) orelse return .{ .refused = if (app) "cannot be checked: the app directory cannot be read" else "cannot be checked: the package directory cannot be read" };
    // Name by name, as the system does it: `..` after a link is the parent of its target.
    var at: []const u8 = top;
    var missing = false;
    var linked = false;
    var parts = std.mem.tokenizeScalar(u8, path, '/');
    while (parts.next()) |p| {
        if (std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..")) {
            at = std.fs.path.dirname(at) orelse at;
            continue;
        }
        const next = try std.fs.path.join(a, &.{ at, p });
        if (!missing) {
            var buf: [Io.Dir.max_path_bytes]u8 = undefined;
            const is_link = if (Io.Dir.cwd().readLink(io, next, &buf)) |_| true else |_| false;
            if (is_link) linked = true;
            if (try realOf(a, io, next)) |r| {
                at = r;
                continue;
            }
            // A link with no target now may get one outside the app later.
            if (is_link) return .{ .refused = "is a link to a file that is not there" };
            missing = true;
        }
        at = next;
    }
    if (!allowed(at, try roots(a, top))) return .{ .refused = if (linked) root.linkLeaves() else root.leaves() };
    if (hiddenBelow(at, top, app)) return .{ .refused = if (linked) link_hidden else hidden };
    return .{ .ok = at };
}

/// Whether the real path `real`, from the real app directory `top`, has a hidden name.
fn hiddenBelow(real: []const u8, top: []const u8, app: bool) bool {
    return under(real, top) and hasHidden(builtin.os.tag == .windows, app, real[top.len..]);
}

/// Why boink gives a plugin no file at `path`, a file that exists or not: its real path leaves
/// the app directory or is hidden. Null when it may (also when the path is not there: reading
/// it is an error of its own). For the files that a plugin claims.
pub fn fileProblem(a: std.mem.Allocator, io: Io, app_dir: []const u8, path: []const u8) !?enum { leaves, hidden } {
    const real = try realOf(a, io, path) orelse return null;
    const top = try realOf(a, io, if (app_dir.len == 0) "." else app_dir) orelse return .leaves;
    if (!allowed(real, try roots(a, top))) return .leaves;
    return if (hiddenBelow(real, top, true)) .hidden else null;
}

/// The real path of `path`; null when it cannot be had.
fn realOf(a: std.mem.Allocator, io: Io, path: []const u8) !?[]const u8 {
    return Io.Dir.cwd().realPathFileAlloc(io, path, a) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => return null,
    };
}

/// Why `name` cannot be the name of a plugin; null when it can. boink makes a directory of
/// its store with this name (`.boink/<app>/plugins/<name>/`), so it is one name of a path.
pub fn nameProblem(name: []const u8) ?[]const u8 {
    if (name.len == 0) return "is empty";
    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return "is a directory name of the system";
    for (name) |c| if (c < ' ' or c == 0x7f or c == '/' or c == '\\' or c == ':') return "has a `/`, a `\\`, a `:` or a control character";
    return null;
}

/// A file import: the path as written, and the place of its `import` word in the module.
pub const FileImport = struct { path: []const u8, at: usize };

/// The file imports (`import "file"`) of the Roc module `src`, into `out`. It
/// takes each `import` word with a string after it, also across lines and comments: more than
/// roc reads is safe. A line of a multiline string (`\\`) is text, not code.
pub fn fileImports(a: std.mem.Allocator, src: []const u8, out: *std.ArrayList(FileImport)) !void {
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, src, p, "import")) |at| {
        p = at + "import".len;
        if (at > 0 and (isIdent(src[at - 1]) or src[at - 1] == '.')) continue;
        if (p < src.len and isIdent(src[p])) continue;
        const line = if (std.mem.lastIndexOfScalar(u8, src[0..at], '\n')) |n| n + 1 else 0;
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, src[line..at], " \t"), "\\\\")) continue;
        var q = p;
        while (q < src.len) {
            if (std.ascii.isWhitespace(src[q])) {
                q += 1;
            } else if (src[q] == '#') {
                q = std.mem.indexOfScalarPos(u8, src, q, '\n') orelse src.len;
            } else break;
        }
        if (q >= src.len or src[q] != '"') continue;
        var end = q + 1;
        while (end < src.len and src[end] != '"' and src[end] != '\n') end += if (src[end] == '\\') 2 else 1;
        try out.append(a, .{ .path = src[q + 1 .. @min(end, src.len)], .at = at });
    }
}

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

test "the text of a path" {
    for ([_][]const u8{ "a.txt", "sub/a.txt", "./a", "sub/../a", "a..b", "a..", "sub//a", "ab:c" }) |good|
        try std.testing.expect(textProblem(good) == null);
    for ([_][]const u8{ "", ".", "..", "../x", "sub/../../x", "sub/..", "/etc/passwd", "..\\x", "sub\\x", "\\\\host\\x", "C:/x", "c:x", "C:\\x", "a\nb", "a\x00b" }) |bad|
        try std.testing.expect(textProblem(bad) != null);
    for ([_][]const u8{ "md", "a b", "a.b", "..." }) |good| try std.testing.expect(nameProblem(good) == null);
    for ([_][]const u8{ "", ".", "..", "../x", "a/b", "a\\b", "c:", "a\nb" }) |bad| try std.testing.expect(nameProblem(bad) != null);
}

test "allowed: below one of the roots" {
    try std.testing.expect(allowed("/a/app/.boink/node_modules/p/x", &.{"/a/app"}));
    try std.testing.expect(allowed("/store/p/x", &.{ "/a/app", "/store/p" }));
    try std.testing.expect(!allowed("/store/p2/x", &.{ "/a/app", "/store/p" }));
    try std.testing.expect(!allowed("/a/app/x", &.{}));
    // `\` is a separator on Windows only.
    try std.testing.expectEqual(builtin.os.tag == .windows, allowed("/a/app\\x", &.{"/a/app"}));
}

test "hidden names: refused, but .boink/node_modules directly in the app" {
    for ([_][]const u8{ ".env", ".git/config", "a/.secret/b", "a/.env", "sub/../.env", ".secret/../a", "..a", "...", ".boink", ".boink/other/x", ".boink/app/x", "a/.boink/node_modules/p/x", ".boink/x/../node_modules/y", ".boink/node_modules/pkg/.npmrc", ".boink/node_modules/.bin/x", ".boink/node_modules/.boink/node_modules/x" }) |bad|
        try std.testing.expectEqualStrings(hidden, textProblem(bad) orelse "");
    for ([_][]const u8{ "a.txt", "./a", "sub/./a", "sub/../a", "a..b", "a.", ".boink/node_modules/pkg/x.css", "./.boink/./node_modules/p/x", ".boink/node_modules" }) |good|
        try std.testing.expect(textProblem(good) == null);
    // A real path of Windows.
    try std.testing.expect(hasHidden(true, true, "\\a\\.env"));
    try std.testing.expect(!hasHidden(true, true, "\\.boink\\node_modules\\p"));
    try std.testing.expect(!hasHidden(false, true, "a\\.env"));
}

test "underOn: the separators of Windows and of the other systems" {
    // A Windows app directory: a drive, `\`, a `/` from a joined name, a drive root, UNC.
    try std.testing.expect(underOn(true, "C:\\a\\app\\x", "C:\\a\\app"));
    try std.testing.expect(underOn(true, "C:\\a\\app\\sub\\x", "C:\\a\\app\\"));
    try std.testing.expect(underOn(true, "C:\\a\\app/x", "C:\\a\\app"));
    try std.testing.expect(underOn(true, "C:\\x", "C:\\"));
    try std.testing.expect(underOn(true, "\\\\host\\share\\app\\x", "\\\\host\\share\\app"));
    try std.testing.expect(!underOn(true, "C:\\a\\app2\\x", "C:\\a\\app"));
    try std.testing.expect(!underOn(true, "C:\\a\\app", "C:\\a\\app"));
    try std.testing.expect(!underOn(true, "C:\\a\\app\\", "C:\\a\\app"));
    try std.testing.expect(!underOn(true, "D:\\a\\app\\x", "C:\\a\\app"));
    try std.testing.expect(!underOn(true, "C:\\a\\x", "C:\\a\\app"));
    // On the other systems `\` is a character of a name: `/a/app\x` is beside `/a/app`.
    try std.testing.expect(underOn(false, "/a/app/x", "/a/app/"));
    try std.testing.expect(!underOn(false, "/a/app\\x", "/a/app"));
    try std.testing.expect(!underOn(false, "/a/app2/x", "/a/app"));
    try std.testing.expect(underOn(false, "/a/app\\/x", "/a/app\\"));
}

test "resolve: files of the app, links that stay and links that leave" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    for ([_][]const u8{ "app/sub", "app2", "out/deep" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][]const u8{ "app/a.txt", "app/sub/b.txt", "app2/secret", "out/secret", "out/a.txt" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = f });
    try tmp.dir.symLink(io, "../a.txt", "app/sub/in", .{});
    try tmp.dir.symLink(io, "sub", "app/indir", .{});
    try tmp.dir.symLink(io, "../out/secret", "app/out", .{});
    // `app2` starts with the name of the app directory and is not in it.
    try tmp.dir.symLink(io, "../app2", "app/two", .{});
    try tmp.dir.symLink(io, "../out/deep", "app/deep", .{});
    try tmp.dir.symLink(io, "../out/later", "app/dangling", .{});
    const T = struct {
        fn ok(al: std.mem.Allocator, dir: []const u8, path: []const u8, data: []const u8) !void {
            const r = try resolve(al, std.testing.io, dir, path);
            if (r != .ok) {
                std.debug.print("{s}: {s}\n", .{ path, r.refused });
                return error.TestUnexpectedResult;
            }
            try std.testing.expectEqualStrings(data, try Io.Dir.cwd().readFileAlloc(std.testing.io, r.ok, al, .limited(100)));
        }
    };
    try T.ok(a, app, "a.txt", "app/a.txt");
    try T.ok(a, app, "sub/../a.txt", "app/a.txt");
    try T.ok(a, app, "sub/in", "app/a.txt");
    try T.ok(a, app, "indir/b.txt", "app/sub/b.txt");
    // A file that is not there yet.
    try std.testing.expect(try resolve(a, io, app, "none") == .ok);
    try std.testing.expect(try resolve(a, io, app, "indir/none/x") == .ok);
    for ([_][]const u8{
        "../out/secret",
        "/etc/passwd",
        "out",
        "two/secret",
        "two/none",
        "dangling",
        // The system reads `..` after a link from the target: this is `out/a.txt`.
        "deep/../a.txt",
    }) |bad| {
        const r = try resolve(a, io, app, bad);
        if (r != .refused) {
            std.debug.print("{s} is not refused\n", .{bad});
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expectEqualStrings(app_link_leaves, (try resolve(a, io, app, "out")).refused);
}

test "a package root: resolveIn and moduleImport" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root: Root = .{ .dir = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/pkg", .{tmp.sub_path}), .kind = .package };
    for ([_][]const u8{ "pkg/sub", "pkg/.boink/node_modules" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][]const u8{ "secret", "pkg/in.txt", "pkg/sub/in.txt", "pkg/.boink/node_modules/x", "pkg/.env" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = f });
    try tmp.dir.symLink(io, "../secret", "pkg/out", .{});
    try tmp.dir.symLink(io, "in.txt", "pkg/stays", .{});
    try tmp.dir.symLink(io, ".env", "pkg/env", .{});
    try tmp.dir.symLink(io, "../..", "pkg/sub/up", .{});
    try std.testing.expect(try resolveIn(a, io, root, "in.txt") == .ok);
    try std.testing.expect(try resolveIn(a, io, root, "stays") == .ok);
    try std.testing.expectEqualStrings(package_leaves, reason(try resolveIn(a, io, root, "../secret")));
    try std.testing.expectEqualStrings(package_link_leaves, reason(try resolveIn(a, io, root, "out")));
    try std.testing.expectEqualStrings(package_link_leaves, reason(try resolveIn(a, io, root, "sub/up/secret")));
    try std.testing.expectEqualStrings(package_link_leaves, reason(try resolveIn(a, io, root, "sub/up/../in.txt")));
    // No `node_modules` exception in a package.
    for ([_][]const u8{ ".env", ".boink/node_modules/x", "env" }) |bad| try std.testing.expect(reason(try resolveIn(a, io, root, bad)).len > 0);
    const T = struct {
        fn read(al: std.mem.Allocator, r: Root, module: []const u8, path: []const u8) ![]const u8 {
            const got = try moduleImport(al, std.testing.io, r, module, path);
            return if (got == .ok) try Io.Dir.cwd().readFileAlloc(std.testing.io, got.ok, al, .limited(100)) else got.refused;
        }
    };
    try std.testing.expectEqualStrings("pkg/in.txt", try T.read(a, root, "sub/X.roc", "../in.txt"));
    try std.testing.expectEqualStrings("pkg/sub/in.txt", try T.read(a, root, "sub/X.roc", "in.txt"));
    try std.testing.expectEqualStrings("pkg/in.txt", try T.read(a, root, "X.roc", "in.txt"));
    try std.testing.expectEqualStrings(package_leaves, try T.read(a, root, "sub/X.roc", "../../secret"));
    try std.testing.expectEqualStrings(package_leaves, try T.read(a, root, "X.roc", "../secret"));
    try std.testing.expectEqualStrings("is an absolute path", try T.read(a, root, "sub/X.roc", "/etc/passwd"));
    try std.testing.expectEqualStrings("starts with a drive letter", try T.read(a, root, "sub/X.roc", "C:/x"));
}

/// The reason of a refusal, for the tests; empty for a path that is read.
fn reason(r: Resolved) []const u8 {
    return if (r == .refused) r.refused else "";
}

test "resolve: hidden files, and links to them" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    // The app directory is below a hidden one: only the path from it counts.
    const app = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/.top/app", .{tmp.sub_path});
    for ([_][]const u8{ ".top/app/.boink/node_modules/pkg", ".top/app/.boink/other", ".top/app/.git" }) |d| try tmp.dir.createDirPath(io, d);
    for ([_][]const u8{ ".top/app/.env", ".top/app/a.txt", ".top/app/.git/config", ".top/app/.boink/other/x", ".top/app/.boink/node_modules/pkg/x.css", ".top/app/.boink/node_modules/pkg/.npmrc" }) |f| try tmp.dir.writeFile(io, .{ .sub_path = f, .data = f });
    try tmp.dir.symLink(io, ".env", ".top/app/notes.txt", .{});
    try tmp.dir.symLink(io, ".git", ".top/app/history", .{});
    try tmp.dir.symLink(io, ".boink/node_modules/pkg/.npmrc", ".top/app/rc", .{});
    try tmp.dir.symLink(io, ".boink/node_modules/pkg/x.css", ".top/app/style.css", .{});
    try tmp.dir.symLink(io, "a.txt", ".top/app/in", .{});
    for ([_][]const u8{ "a.txt", "in", "style.css", ".boink/node_modules/pkg/x.css" }) |good|
        try std.testing.expect(try resolve(a, io, app, good) == .ok);
    for ([_][]const u8{ "notes.txt", "history/config", "rc" }) |bad|
        try std.testing.expectEqualStrings(link_hidden, reason(try resolve(a, io, app, bad)));
    for ([_][]const u8{ ".env", ".git/config", ".boink/other/x", ".boink/node_modules/pkg/.npmrc", ".env.local", ".boink/../a.txt" }) |bad|
        try std.testing.expectEqualStrings(hidden, reason(try resolve(a, io, app, bad)));
    // A path from the stage: the `.boink/<app>/` that boink added is not the plugin's name.
    try std.testing.expect(try resolveAs(a, io, .{ .dir = app }, ".boink/app/../../a.txt", "../../a.txt") == .ok);
    try std.testing.expectEqualStrings(hidden, reason(try resolveAs(a, io, .{ .dir = app }, ".boink/app/none", "none")));
    try std.testing.expectEqualStrings(hidden, reason(try resolveAs(a, io, .{ .dir = app }, ".env", ".env")));
    try std.testing.expect((try resolveAs(a, io, .{ .dir = app }, ".boink/app//etc/passwd", "/etc/passwd")) == .refused);
    for ([_][2][]const u8{ .{ "notes.txt", "hidden" }, .{ ".env", "hidden" }, .{ "a.txt", "" }, .{ "none", "" }, .{ "style.css", "" }, .{ "../../x", "leaves" } }) |c| {
        try tmp.dir.writeFile(io, .{ .sub_path = "x", .data = "x" });
        const got = try fileProblem(a, io, app, try std.fs.path.join(a, &.{ app, c[0] }));
        try std.testing.expectEqualStrings(c[1], if (got) |g| @tagName(g) else "");
    }
}

test "the file imports of a module" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList(FileImport) = .empty;
    try fileImports(a,
        \\import "a" as a : Str
        \\  import   "../b" as b : Str
        \\import # why
        \\    "c" as c : Str
        \\x = { import "d" as d : Str
        \\import Foo
        \\x = "import \"e\""
        \\y = imports "f"
        \\z = a.import "g"
        \\    \\import "h"
        \\import"i" as i : Str
    , &out);
    const want = [_][]const u8{ "a", "../b", "c", "d", "i" };
    try std.testing.expectEqual(want.len, out.items.len);
    for (want, out.items) |w, g| try std.testing.expectEqualStrings(w, g.path);
    try std.testing.expectEqual(@as(usize, 0), out.items[0].at);
}
