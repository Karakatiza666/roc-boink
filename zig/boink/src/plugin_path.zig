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
//! hidden name below it is refused again. pnpm makes `node_modules/<package>` a link into
//! `node_modules/.pnpm/`: a path through such a link may have a file in the real directory of that
//! package, and nothing else of `.pnpm/` (`pnpmDir`).
//!
//! There are two kinds of root (`Root`): the app directory, for a path that a plugin names at
//! run time, and the directory of a package, for the `import "file"` paths of a package of the
//! plugin runner (`moduleImport`, runner.zig; docs/design/plugin-imports-design.md).
//!
//! `packageFile` has the rule for a file of an npm package that the app itself names (pkgfile.zig).

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// The real paths of the directories that a plugin may have files of; `app` is the real path
/// of the app directory, and it is the only one. A link of `node_modules/` that leaves the app
/// (a pnpm workspace) is refused.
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
    if (app and linked) if (try pnpmDir(a, io, top, path)) |package| if (under(at, package))
        return if (hiddenBelow(at, package, false)) .{ .refused = link_hidden } else .{ .ok = at };
    if (!allowed(at, try roots(a, top))) return .{ .refused = if (linked) root.linkLeaves() else root.leaves() };
    if (hiddenBelow(at, top, app)) return .{ .refused = if (linked) link_hidden else hidden };
    return .{ .ok = at };
}

/// `node_modules/@acme/chart` for `node_modules/@acme/chart/dist/index.js`. Null: a file of the app.
pub fn packageOf(path: []const u8) ?[]const u8 {
    const dir = "node_modules/";
    var end = path.len;
    while (std.mem.lastIndexOf(u8, path[0..end], dir)) |at| : (end = at) {
        if (at > 0 and path[at - 1] != '/') continue;
        const from = at + dir.len;
        return path[0 .. from + packageName(path[from..]).len];
    }
    return null;
}

/// `@acme/chart` for `@acme/chart/lines.css`.
pub fn packageName(path: []const u8) []const u8 {
    var end = std.mem.indexOfScalar(u8, path, '/') orelse return path;
    if (path[0] == '@') end = std.mem.indexOfScalarPos(u8, path, end + 1, '/') orelse return path;
    return path[0..end];
}

/// The two places of the packages of an app.
const package_tops = [_][]const u8{ "node_modules/", ".boink/node_modules/" };

/// `path` (from the app directory) without `.` and `..`, and how long the directory of its
/// package is, `node_modules/@acme/icons`. Null: it is no file below a package of the app.
fn packagePath(a: std.mem.Allocator, path: []const u8) !?struct { path: []const u8, top: []const u8, dir: []const u8 } {
    const plain = try std.fs.path.resolvePosix(a, &.{path});
    for (package_tops) |top| if (std.mem.startsWith(u8, plain, top)) {
        const dir = plain[0 .. top.len + packageName(plain[top.len..]).len];
        return if (dir.len + 1 < plain.len) .{ .path = plain, .top = top, .dir = dir } else null;
    };
    return null;
}

/// The real directory of the package that `path` names, when it is where pnpm puts it:
/// `node_modules/.pnpm/<version>/node_modules/<package>`.
fn pnpmDir(a: std.mem.Allocator, io: Io, top: []const u8, path: []const u8) !?[]const u8 {
    const p = try packagePath(a, path) orelse return null;
    const real = try realIn(a, io, top, p.dir) orelse return null;
    const store = try std.fs.path.resolve(a, &.{ top, p.top, ".pnpm" });
    if (!under(real, store)) return null;
    const rest = try slashed(a, real[store.len + 1 ..]);
    const at = std.mem.indexOf(u8, rest, "/node_modules/") orelse return null;
    if (std.mem.indexOfScalar(u8, rest, '/') != at) return null;
    const name = rest[at + "/node_modules/".len ..];
    return if (packageName(name).len == name.len) real else null;
}

pub const PackageFile = union(enum) {
    /// The real path of the file, and the directory of its package: from the app directory when it is
    /// inside, else as the path names it.
    ok: struct { path: []const u8, package: []const u8 },
    /// The package is not there: its directory.
    no_package: []const u8,
    /// The package has no such file. The real path of the directory that would have it, when that
    /// is there.
    no_file: ?[]const u8,
    /// The end of a sentence that starts with the path.
    refused: []const u8,
};

/// The file of an npm package that the app names by `path`, from the app directory. The link of the
/// package itself (pnpm) may lead anywhere, because the package manager made it. The file must be
/// inside the real directory of the package.
pub fn packageFile(a: std.mem.Allocator, io: Io, app_dir: []const u8, path: []const u8) !PackageFile {
    if (textProblem(path)) |why| return .{ .refused = why };
    const p = try packagePath(a, path) orelse return .{ .refused = "names no file of a package in `node_modules/` or `.boink/node_modules/` beside `app.roc`" };
    const outer = try realIn(a, io, app_dir, p.dir) orelse return .{ .no_package = p.dir };
    const real = try realIn(a, io, app_dir, p.path) orelse {
        const dir = try realIn(a, io, app_dir, std.fs.path.dirnamePosix(p.path).?) orelse return .{ .no_file = null };
        return .{ .no_file = if (std.mem.eql(u8, dir, outer) or under(dir, outer)) dir else null };
    };
    // A package in the `node_modules/` of another one.
    const named = packageOf(p.path).?;
    const inner = if (named.len == p.dir.len) outer else try realIn(a, io, app_dir, named) orelse return .{ .no_package = named };
    if (!under(real, outer) or !under(real, inner)) return .{ .refused = "is a link, or goes through a link, that leaves its package" };
    if (hiddenBelow(real, outer, false)) return .{ .refused = link_hidden };
    const top = try realOf(a, io, app_dir) orelse return .{ .ok = .{ .path = real, .package = named } };
    if (!under(inner, top)) return .{ .ok = .{ .path = real, .package = named } };
    return .{ .ok = .{ .path = real, .package = try slashed(a, inner[std.mem.trimEnd(u8, top, "/\\").len + 1 ..]) } };
}

/// The real path of `path` in the directory `dir`; null when it is not there.
fn realIn(a: std.mem.Allocator, io: Io, dir: []const u8, path: []const u8) !?[]const u8 {
    return realOf(a, io, try std.fs.path.join(a, &.{ dir, path }));
}

/// `path` with `/` between its names.
fn slashed(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    if (builtin.os.tag != .windows) return path;
    const copy = try a.dupe(u8, path);
    std.mem.replaceScalar(u8, copy, '\\', '/');
    return copy;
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
/// `plugins/claims` is a file of boink (main.zig `writeClaims`), in any case of letters on some systems.
pub fn nameProblem(name: []const u8) ?[]const u8 {
    if (name.len == 0) return "is empty";
    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return "is a directory name of the system";
    if (std.ascii.eqlIgnoreCase(name, "claims")) return "is the name of a file that boink writes there";
    for (name) |c| if (c < ' ' or c == 0x7f or c == '/' or c == '\\' or c == ':') return "has a `/`, a `\\`, a `:` or a control character";
    return null;
}

/// A file import: the path as written, and the place of its `import` word in the module.
pub const FileImport = struct { path: []const u8, at: usize };

/// The file imports (`import "file"`) of the Roc module `src`, into `out`: each `import`
/// word in code with a string after it, also across blank lines and comments. More than roc
/// reads is safe, less is not. So code and text are told apart by the rules of roc's
/// tokenizer (`src/parse/tokenize.zig` of the pinned nightly), which hold for a source that
/// roc refuses too: a string, a `'x'` literal and a comment end where roc ends them, and the
/// inside of `${...}` is code.
pub fn fileImports(a: std.mem.Allocator, src: []const u8, out: *std.ArrayList(FileImport)) !void {
    // The holes around `p`: the string each one is in, and its `{` not closed yet.
    var holes: std.ArrayList(Hole) = .empty;
    defer holes.deinit(a);
    var p: usize = 0;
    while (p < src.len) {
        const c = src[p];
        switch (c) {
            '#' => p = commentEnd(src, p),
            '\'' => p = charEnd(src, p),
            '"' => {
                const lines = std.mem.startsWith(u8, src[p..], "\"\"\"");
                p = try stringEnd(a, &holes, src, p + @as(usize, if (lines) 3 else 1), lines);
            },
            // `\\`: the rest of the line is a string, wherever it starts.
            '\\' => p = if (std.mem.startsWith(u8, src[p..], "\\\\")) try stringEnd(a, &holes, src, p + 2, true) else p + 1,
            '{' => {
                if (holes.items.len > 0) holes.items[holes.items.len - 1].open += 1;
                p += 1;
            },
            '}' => {
                p += 1;
                if (holes.items.len == 0) continue;
                const top = &holes.items[holes.items.len - 1];
                if (top.open > 0) {
                    top.open -= 1;
                } else p = try stringEnd(a, &holes, src, p, holes.pop().?.lines);
            },
            'i' => {
                if (isImport(src, p)) if (importPath(src, p + "import".len)) |path| try out.append(a, .{ .path = path, .at = p });
                p += 1;
            },
            else => p += 1,
        }
    }
}

/// A `${` that is open: whether its string runs to the end of its line (`\\`, `"""`), and the
/// `{` of its code that are not closed.
const Hole = struct { lines: bool, open: u32 = 0 };

/// The place after the text of the string that goes on at `p`: after its closing quote, at
/// the end of its line, or after a `${`, which is put on `holes`.
fn stringEnd(a: std.mem.Allocator, holes: *std.ArrayList(Hole), src: []const u8, from: usize, lines: bool) !usize {
    var p = from;
    while (p < src.len) {
        const c = src[p];
        if (c == '$' and p + 1 < src.len and src[p + 1] == '{') {
            try holes.append(a, .{ .lines = lines });
            return p + 2;
        }
        if (c == '\n') return p;
        if (c == '"' and !lines) return p + 1;
        p += 1;
        if (c == '\\') p = escapeEnd(src, p, '"');
    }
    return p;
}

/// The place after the `'...'` literal at `p`: after the next quote that closes it, or at the
/// end of its line. A `"` in it starts no string.
fn charEnd(src: []const u8, start: usize) usize {
    var p = start + 1;
    if (p >= src.len or src[p] == '\n') return p;
    if (src[p] == '\'') return p + 1;
    p = if (src[p] == '\\') escapeEnd(src, p + 1, '\'') else p + 1;
    while (p < src.len and src[p] != '\n') : (p += 1) if (src[p] == '\'') return p + 1;
    return p;
}

/// The place after the escape whose `\` is before `p`, in a literal closed by `quote`. A byte
/// that makes no escape is not part of it.
fn escapeEnd(src: []const u8, start: usize, quote: u8) usize {
    var p = start;
    if (p >= src.len) return p;
    switch (src[p]) {
        'n', 'r', 't', '\\', '"', '\'', '$' => return p + 1,
        'u' => p += 1,
        else => return p,
    }
    if (p >= src.len or src[p] != '(') return p;
    p += 1;
    while (p < src.len) : (p += 1) {
        if (src[p] == ')') return p + 1;
        if (!std.ascii.isHex(src[p])) break;
    } else return p;
    while (p < src.len and src[p] != ')' and src[p] != '\n' and src[p] != quote) p += 1;
    return if (p < src.len and src[p] == ')') p + 1 else p;
}

/// The end of the comment at `p`: a `\r` ends it, as a `\n` does.
fn commentEnd(src: []const u8, p: usize) usize {
    return std.mem.indexOfAnyPos(u8, src, p, "\r\n") orelse src.len;
}

/// Whether the word `import` is at `p`, not a part of a name and not a field (`a.import`).
fn isImport(src: []const u8, p: usize) bool {
    if (!std.mem.startsWith(u8, src[p..], "import")) return false;
    const end = p + "import".len;
    if (end < src.len and isIdent(src[end])) return false;
    if (p == 0) return true;
    // `..import` is the word after `..`.
    return !isIdent(src[p - 1]) and (src[p - 1] != '.' or (p > 1 and src[p - 2] == '.'));
}

/// The path, as written, of the string after an `import` word that ends at `from`; null when
/// no string follows. To roc each control byte is blank.
fn importPath(src: []const u8, from: usize) ?[]const u8 {
    var q = from;
    while (q < src.len and (src[q] <= ' ' or src[q] == '#')) q = if (src[q] == '#') commentEnd(src, q) else q + 1;
    if (q >= src.len or src[q] != '"') return null;
    var end = q + 1;
    while (end < src.len and src[end] != '"' and src[end] != '\n') {
        end = if (src[end] == '\\') escapeEnd(src, end + 1, '"') else end + 1;
    }
    return src[q + 1 .. end];
}

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

test "the text of a path" {
    for ([_][]const u8{ "a.txt", "sub/a.txt", "./a", "sub/../a", "a..b", "a..", "sub//a", "ab:c" }) |good|
        try std.testing.expect(textProblem(good) == null);
    for ([_][]const u8{ "", ".", "..", "../x", "sub/../../x", "sub/..", "/etc/passwd", "..\\x", "sub\\x", "\\\\host\\x", "C:/x", "c:x", "C:\\x", "a\nb", "a\x00b" }) |bad|
        try std.testing.expect(textProblem(bad) != null);
    for ([_][]const u8{ "md", "a b", "a.b", "...", "assets" }) |good| try std.testing.expect(nameProblem(good) == null);
    for ([_][]const u8{ "", ".", "..", "../x", "a/b", "a\\b", "c:", "a\nb", "claims", "Claims" }) |bad| try std.testing.expect(nameProblem(bad) != null);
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
    try expectImports(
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
    , &.{ "a", "../b", "c", "d", "i" });
}

test "file imports: text that reads like an import is none" {
    // A string that ends with the word: the next quote starts no path (the `)]),` of a site).
    try expectImports(
        \\x = View.el("p", [], [View.text("import")]), View.text("b")])
        \\y = ["the word import", "x"]
        \\z = ("import", "../c")
    , &.{});
    try expectImports(
        \\a = "import \"b\" \\"
        \\b = "${c} import \"d\""
        \\c = "${ { d: "}" } } import \"e\""
        \\d = "${ f("${g} import") } import"
        \\e = """import "h"
        \\f = x(\\import "i"
        \\    )
        \\    \\ import "j" ${k} import "l"
        \\# import "m"
        \\g = 'i' # ' import "n"
        \\h = "\u(41) import"
        \\i = "import" # "o"
    , &.{});
}

test "file imports: no literal or comment hides an import that roc reads" {
    // Each source has one import of `x` in code. Some are not Roc that roc accepts: it
    // still tokenizes them, and the scan follows its tokens.
    const attacks = [_][]const u8{
        // A quote in a `'...'` literal, one that is too long, one not closed.
        "a = '\"'\nimport \"x\" as y : Str",
        "a = ['\"', 1]\nimport \"x\" as y : Str",
        "a = '\"' import \"x\" as y : Str",
        "a = '\\'' import \"x\"",
        "a = 'ab\"' import \"x\"",
        "a = '\"\nimport \"x\"",
        "a = '\\u(22)' import \"x\"",
        "a = '' import \"x\"",
        // A `#` in a string starts no comment; a `"` in a comment starts no string.
        "a = \"#\" import \"x\"",
        "# \"\nimport \"x\"",
        "# '\nimport \"x\"",
        // A comment ends at a `\r`.
        "#\rimport \"x\"",
        "# a\r\nimport \"x\"",
        // A string that is not closed ends with its line.
        "a = \"\nimport \"x\"",
        "a = \"\r\nimport \"x\"",
        "a = \"\\\nimport \"x\"",
        "a = \"\\u(\nimport \"x\"",
        // Escapes: a `\` before the closing quote, escapes that are none.
        "a = \"\\\\\" import \"x\"",
        "a = \"\\q\" import \"x\"",
        "a = \"\\u\" import \"x\"",
        "a = \"\\u(zz\" import \"x\"",
        "a = \"\\u(41\" import \"x\"",
        "a = \"\\u()\" import \"x\"",
        // Holes: braces in a string, a literal or a comment in one; a hole over lines.
        "a = \"${ \"}\" }\" import \"x\"",
        "a = \"${ '}' }\" import \"x\"",
        "a = \"${ # }\n 1 }\" import \"x\"",
        "a = \"${ { b: { c: 1 } } }\" import \"x\"",
        "a = \"${ { b: 1 } import \"x\" }\"",
        "a = \"\\${\" import \"x\"",
        "a = \"$\" import \"x\"",
        // Code in a hole, also of a string of whole lines.
        "a = \"${ import \"x\" }\"",
        "\\\\ a ${ import \"x\" }",
        "\"\"\" a ${\nimport \"x\"\n}",
        "a = \\\\ ${ \"\\\\\" } b\nimport \"x\"",
        // Strings of whole lines end with their line.
        "a = \\\\ \"\nimport \"x\"",
        "a = \"\"\" '\nimport \"x\"",
        "a = \\\\ # ${\n}\nimport \"x\"",
        // A `\` alone is no string; `"""` is not `""` and a quote.
        "a = \\b -> b\nimport \"x\"",
        "a = \"\"\n import \"x\"",
        // Before and after the word.
        "..import \"x\"",
        "}import \"x\"",
        "\xEF\xBB\xBFimport \"x\"",
        "import\t\r\n\x01\x0b\x0c \"x\"",
        "import#\r\"x\"",
        "import # \"y\"\n \"x\"",
        "$a import \"x\"",
    };
    for (attacks) |src| expectImports(src, &.{"x"}) catch |e| {
        std.debug.print("{f}\n", .{std.zig.fmtString(src)});
        return e;
    };
}

fn expectImports(src: []const u8, want: []const []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var out: std.ArrayList(FileImport) = .empty;
    try fileImports(arena.allocator(), src, &out);
    errdefer for (out.items) |i| std.debug.print("found: {s}\n", .{i.path});
    try std.testing.expectEqual(want.len, out.items.len);
    for (want, out.items) |w, g| {
        try std.testing.expectEqualStrings(w, g.path);
        try std.testing.expect(std.mem.startsWith(u8, src[g.at..], "import"));
    }
}

/// A directory with files and links for the tests below: `app/` is the app.
pub const TestTree = struct {
    tmp: std.testing.TmpDir,
    app: []const u8,

    pub fn make(a: std.mem.Allocator, files: []const []const u8, links: []const [2][]const u8) !TestTree {
        const io = std.testing.io;
        var tmp = std.testing.tmpDir(.{});
        for (files) |f| {
            if (std.fs.path.dirname(f)) |d| try tmp.dir.createDirPath(io, d);
            try tmp.dir.writeFile(io, .{ .sub_path = f, .data = f });
        }
        for (links) |l| {
            if (std.fs.path.dirname(l[0])) |d| try tmp.dir.createDirPath(io, d);
            try tmp.dir.symLink(io, l[1], l[0], .{});
        }
        return .{ .tmp = tmp, .app = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path}) };
    }
};

test "packageOf: the directory of the innermost package" {
    for ([_][2][]const u8{
        .{ "node_modules/uplot/dist/a.js", "node_modules/uplot" },
        .{ "node_modules/@acme/chart/a.js", "node_modules/@acme/chart" },
        .{ "node_modules/a/node_modules/@b/c/d.css", "node_modules/a/node_modules/@b/c" },
        .{ "node_modules/.pnpm/a@1/node_modules/a/i.js", "node_modules/.pnpm/a@1/node_modules/a" },
        .{ "node_modules/a/my_node_modules/b.js", "node_modules/a" },
    }) |c| try std.testing.expectEqualStrings(c[1], packageOf(c[0]).?);
    for ([_][]const u8{ "Chart.js", "lib/a.js", "my_node_modules/a/b.js" }) |own| try std.testing.expect(packageOf(own) == null);
}

test "packageName: a path in a package, a package alone, a scope alone" {
    for ([_][2][]const u8{ .{ "a", "a" }, .{ "a/b/c.css", "a" }, .{ "@a/b", "@a/b" }, .{ "@a/b/c", "@a/b" }, .{ "@a", "@a" } }) |c|
        try std.testing.expectEqualStrings(c[1], packageName(c[0]));
}

test "resolve: the package directories of pnpm, and nothing else of .pnpm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    const nm = "app/.boink/node_modules/";
    var t: TestTree = try .make(a, &.{
        nm ++ ".pnpm/icons@1/node_modules/icons/sun.svg",
        nm ++ ".pnpm/icons@1/node_modules/icons/sub/y.svg",
        nm ++ ".pnpm/icons@1/node_modules/icons/.npmrc",
        nm ++ ".pnpm/icons@1/node_modules/dep/x.svg",
        nm ++ ".pnpm/@a+b@1/node_modules/@a/b/x.svg",
        nm ++ ".pnpm/icons@1/other/node_modules/odd/x.svg",
        nm ++ ".pnpm/lock.yaml",
        "app/node_modules/.pnpm/own@1/node_modules/own/x.svg",
        "app/.git/config",
        "store/out/x.svg",
    }, &.{
        .{ nm ++ "icons", ".pnpm/icons@1/node_modules/icons" },
        .{ nm ++ "@a/b", "../.pnpm/@a+b@1/node_modules/@a/b" },
        .{ nm ++ "odd", ".pnpm/icons@1/other/node_modules/odd" },
        .{ nm ++ "all", ".pnpm" },
        .{ nm ++ "one", ".pnpm/icons@1" },
        .{ nm ++ "deps", ".pnpm/icons@1/node_modules" },
        .{ nm ++ "deep", ".pnpm/icons@1/node_modules/icons/sub" },
        .{ nm ++ "git", "../../.git" },
        .{ nm ++ "out", "../../../store/out" },
        .{ nm ++ ".pnpm/icons@1/node_modules/icons/dep.svg", "../dep/x.svg" },
        .{ nm ++ ".pnpm/icons@1/node_modules/icons/rc", ".npmrc" },
        .{ nm ++ ".pnpm/icons@1/node_modules/icons/sub/x", "../sun.svg" },
        .{ "app/node_modules/own", ".pnpm/own@1/node_modules/own" },
        .{ "app/sun.svg", ".boink/node_modules/.pnpm/icons@1/node_modules/icons/sun.svg" },
    });
    defer t.tmp.cleanup();
    for ([_][]const u8{ ".boink/node_modules/icons/sun.svg", ".boink/node_modules/icons/none.svg", ".boink/node_modules/@a/b/x.svg", "node_modules/own/x.svg", "x/../.boink/node_modules/icons/sun.svg" }) |good|
        std.testing.expectEqualStrings("", reason(try resolve(a, io, t.app, good))) catch |e| {
            std.debug.print("{s} is refused\n", .{good});
            return e;
        };
    for ([_][]const u8{
        ".boink/node_modules/.pnpm/icons@1/node_modules/icons/sun.svg",
        ".boink/node_modules/icons/.npmrc",
        ".boink/node_modules/icons/rc",
        ".boink/node_modules/icons/dep.svg",
        ".boink/node_modules/icons/../dep/x.svg",
        ".boink/node_modules/odd/x.svg",
        ".boink/node_modules/all/lock.yaml",
        ".boink/node_modules/one/node_modules/icons/sun.svg",
        ".boink/node_modules/deps/icons/sun.svg",
        ".boink/node_modules/deep/x",
        ".boink/node_modules/deep/y.svg",
        ".boink/node_modules/git/config",
        ".boink/node_modules/out/x.svg",
        "sun.svg",
    }) |bad| if (try resolve(a, io, t.app, bad) != .refused) {
        std.debug.print("{s} is not refused\n", .{bad});
        return error.TestUnexpectedResult;
    };
    // A path that boink joined from its copy of the app, and a package of the runner.
    try std.testing.expect(try resolveAs(a, io, .{ .dir = t.app }, ".boink/app/../../.boink/node_modules/icons/sun.svg", "../../.boink/node_modules/icons/sun.svg") == .ok);
    try std.testing.expect(try resolveIn(a, io, .{ .dir = t.app, .kind = .package }, "node_modules/own/x.svg") == .refused);
}

test "packageFile: a file inside the real directory of its package, and the attacks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var t: TestTree = try .make(a, &.{
        "app/secret",
        "app/node_modules/a/x.svg",
        "app/node_modules/a/.env",
        "app/node_modules/a/node_modules/in/y.svg",
        "app/node_modules/b/x.svg",
        "app/.boink/node_modules/@s/c/x.svg",
        "app/.boink/app/x.svg",
        "app/node_modules/.pnpm/p@1/node_modules/p/x.svg",
        "work/w/x.svg",
    }, &.{
        .{ "app/node_modules/p", ".pnpm/p@1/node_modules/p" },
        .{ "app/node_modules/w", "../../work/w" },
        .{ "app/node_modules/a/other.svg", "../b/x.svg" },
        .{ "app/node_modules/a/secret", "../../secret" },
        .{ "app/node_modules/a/env", ".env" },
        .{ "app/node_modules/a/same.svg", "x.svg" },
        .{ "app/node_modules/a/dir", "../b" },
        .{ "app/node_modules/a/gone", "../../../none" },
        .{ "app/node_modules/a/node_modules/in/up.svg", "../../x.svg" },
        .{ "app/node_modules/a/node_modules/out", "../../../../work/w" },
    });
    defer t.tmp.cleanup();
    for ([_][2][]const u8{
        .{ "node_modules/a/x.svg", "node_modules/a" },
        .{ "node_modules/a/same.svg", "node_modules/a" },
        .{ "routes/../node_modules/./a/x.svg", "node_modules/a" },
        .{ ".boink/node_modules/@s/c/x.svg", ".boink/node_modules/@s/c" },
        .{ "node_modules/a/node_modules/in/y.svg", "node_modules/a/node_modules/in" },
        .{ "node_modules/p/x.svg", "node_modules/.pnpm/p@1/node_modules/p" },
        // A workspace: the link of the package leaves the app.
        .{ "node_modules/w/x.svg", "node_modules/w" },
    }) |c| {
        const r = try packageFile(a, io, t.app, c[0]);
        if (r != .ok) {
            std.debug.print("{s}: {s}\n", .{ c[0], @tagName(r) });
            return error.TestUnexpectedResult;
        }
        try std.testing.expectEqualStrings(c[1], r.ok.package);
    }
    for ([_][]const u8{
        "",
        "/etc/passwd",
        "../node_modules/a/x.svg",
        "node_modules/a/../../secret",
        "node_modules/a\\x.svg",
        "node_modules/a",
        "node_modules/@s",
        "lib/node_modules/a/x.svg",
        "node_modules/a/.env",
        "node_modules/a/env",
        "node_modules/a/other.svg",
        "node_modules/a/secret",
        "node_modules/a/dir/x.svg",
        "node_modules/a/node_modules/out/x.svg",
        "node_modules/a/node_modules/in/up.svg",
        "node_modules/.pnpm/p@1/node_modules/p/x.svg",
        ".boink/app/node_modules/a/x.svg",
    }) |bad| {
        const r = try packageFile(a, io, t.app, bad);
        if (r != .refused) {
            std.debug.print("{s}: {s}\n", .{ bad, @tagName(r) });
            return error.TestUnexpectedResult;
        }
    }
    try std.testing.expectEqualStrings("node_modules/none", (try packageFile(a, io, t.app, "node_modules/none/x.svg")).no_package);
    try std.testing.expect((try packageFile(a, io, t.app, "node_modules/a/none.svg")).no_file != null);
    for ([_][]const u8{ "node_modules/a/none/x.svg", "node_modules/a/gone", "node_modules/a/dir/none.svg" }) |path|
        try std.testing.expect(std.meta.activeTag(try packageFile(a, io, t.app, path)) == .no_file);
    try std.testing.expect((try packageFile(a, io, t.app, "node_modules/a/dir/none.svg")).no_file == null);
}
