//! Imports by path (docs/design/lib-imports-design.md): `import /lib/ui/Card` in a template or a
//! `.roc` module.
//!
//! The root is the directory of `app.roc`, or of a package's `main.roc`. The key of a module is its
//! path from the root without the extension, always with `/`. Examples are `lib/ui/Card`, and `Card`
//! for a file beside `app.roc`. The key of a route file is the name of its module (`RoutesPostsPage`),
//! because that module is at the root of the copy.
//!
//!   - `parse`, `scan` and `scanTemplate` give the import statements of a text.
//!   - `targetOf`, `bindingsOf` and `resolve` give the key that an import or a tag names. They read no
//!     file.
//!   - `Tree` has the files of a root. `check` finds the problems of one file. `follow` finds every
//!     file that the given files import, and the problems of all of them.
//!   - `record` writes what a build read, and removes the modules that no file imports.
//!   - `watchLines` gives what `boink dev` watches for those files.
//!   - `placeOf` and `placeIn` give the root and the key of a file.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const sortm = @import("sort.zig");
const app_pathm = @import("app_path.zig");
const diagm = @import("diag.zig");
const lex = @import("lex.zig");
const nearm = @import("near.zig");
const parsem = @import("parse.zig");
const schemam = @import("schema.zig");
const scopem = @import("scope.zig");
const eql = std.mem.eql;

pub const E = Allocator.Error;

// ---- the statements ----

pub const Form = enum {
    /// `/lib/ui/Card`: from the root.
    rooted,
    /// `./Card`, `../ui/Card`, `ui/Card`: from the directory of the file.
    relative,
    /// `Card`: beside the file.
    plain,
    /// `core.View`, a module of a package.
    package,
    /// `"data.txt"`, a file.
    file,
    /// Not a path of Roc (`$lib/ui/Card`, `lib.ui.Card`), or a line that roc reports.
    other,
};

pub const Import = struct {
    /// The offset of the word `import`.
    at: u32,
    form: Form,
    /// As written: `/lib/ui/Card`, `core.View`.
    path: []const u8,
    /// The name that it has in the file: after `as`, else the last part of the path.
    name: []const u8,

    pub fn isPath(im: Import) bool {
        return im.form == .rooted or im.form == .relative;
    }
};

/// The import statement `line` (from the word `import`), or null.
pub fn parse(line: []const u8, at: u32) ?Import {
    const word = "import";
    if (!std.mem.startsWith(u8, line, word) or line.len == word.len or (line[word.len] != ' ' and line[word.len] != '\t')) return null;
    const rest = std.mem.trimStart(u8, line[word.len..], " \t\r");
    // The name of a file can have a space.
    if (std.mem.startsWith(u8, rest, "\"")) {
        const end = std.mem.indexOfScalarPos(u8, rest, 1, '"') orelse return null;
        return .{ .at = at, .form = .file, .path = rest[0 .. end + 1], .name = "" };
    }
    var words = std.mem.tokenizeAny(u8, rest, " \t\r");
    const path = words.next() orelse return null;
    const last = lastPart(path);
    const as = if (words.next()) |w| (if (eql(u8, w, "as")) words.next() else null) else null;
    return .{ .at = at, .form = formOf(path), .path = path, .name = as orelse last };
}

fn formOf(path: []const u8) Form {
    if (path[0] == '$') return .other;
    if (path[0] == '/') return .rooted;
    if (std.mem.indexOfScalar(u8, path, '/')) |slash| {
        // Roc takes `./Foo` and `../Foo`, but not `lib.a/Foo`.
        const first = path[0..slash];
        return if (std.mem.indexOfScalar(u8, first, '.') == null or eql(u8, first, ".") or eql(u8, first, "..")) .relative else .other;
    }
    const dot = std.mem.indexOfScalar(u8, path, '.') orelse return if (std.ascii.isUpper(path[0])) .plain else .other;
    if (!std.ascii.isLower(path[0])) return .other;
    return if (dot + 1 < path.len and std.ascii.isUpper(path[dot + 1])) .package else .other;
}

/// `Card` of `/lib/ui/Card` and of `ui.Card`.
pub fn lastPart(path: []const u8) []const u8 {
    return if (std.mem.lastIndexOfAny(u8, path, "/.")) |k| path[k + 1 ..] else path;
}

/// The imports of a Roc text, in source order.
pub fn scan(a: Allocator, src: []const u8) E![]const Import {
    var out: std.ArrayList(Import) = .empty;
    try scanRange(a, src, 0, src.len, &out);
    return out.items;
}

/// The imports of the Roc scripts of a template, in source order. This reads a text that does not
/// parse too. It skips what the parser takes as another thing than a Roc script: a comment, a script
/// of another language and an expression.
pub fn scanTemplate(a: Allocator, src: []const u8) E![]const Import {
    var out: std.ArrayList(Import) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, src, at, "<script") != null) {
        at = std.mem.indexOfAnyPos(u8, src, at, "<{").?;
        const rest = src[at..];
        if (std.mem.startsWith(u8, rest, "<!--")) {
            at = std.mem.indexOfPos(u8, src, at, "-->") orelse break;
        } else if (std.mem.startsWith(u8, rest, "<script")) {
            const start = std.mem.indexOfScalarPos(u8, src, at, '>') orelse break;
            const end = std.mem.indexOfPos(u8, src, start, "</script>") orelse src.len;
            if (std.mem.indexOf(u8, src[at..start], "lang=\"roc\"") != null) try scanRange(a, src, start + 1, end, &out);
            at = end;
        } else if (rest[0] == '{') {
            // After the sigil of a block, because `#` starts a comment of Roc.
            const from = at + 1 + @intFromBool(rest.len > 1 and std.mem.indexOfScalar(u8, "#:/@", rest[1]) != null);
            var unread: u32 = 0;
            const end = if (lex.lexUntilCloser(a, src, from, src.len, &unread)) |r| r.end else |e| switch (e) {
                error.OutOfMemory => return error.OutOfMemory,
                else => src.len,
            };
            at = if (end < src.len) end else from;
        } else at += 1;
    }
    return out.items;
}

fn scanRange(a: Allocator, src: []const u8, start: usize, end: usize, out: *std.ArrayList(Import)) E!void {
    var at = start;
    while (at < end) {
        const nl = std.mem.indexOfScalarPos(u8, src[0..end], at, '\n') orelse end;
        const line = std.mem.trimStart(u8, src[at..nl], " \t");
        if (parse(line, @intCast(nl - line.len))) |im| try out.append(a, im);
        at = nl + 1;
    }
}

/// The name of the module that a text with the imports `ims` calls `name`. With
/// `import /lib/misc/Badge as B`, `B` gives `Badge`.
pub fn moduleName(ims: []const Import, name: []const u8) []const u8 {
    for (ims) |im| if (eql(u8, im.name, name)) return lastPart(im.path);
    return name;
}

// ---- keys ----

/// The directory of a key: `lib/ui` of `lib/ui/Card`, "" at the root.
pub fn dirOf(key: []const u8) []const u8 {
    return if (std.mem.lastIndexOfScalar(u8, key, '/')) |k| key[0..k] else "";
}

/// The key of `name` in the directory `dir`.
pub fn inDir(a: Allocator, dir: []const u8, name: []const u8) E![]const u8 {
    return if (dir.len == 0) name else std.mem.concat(a, u8, &.{ dir, "/", name });
}

/// From the directory of the module `key` to the root: `../../` of `lib/ui/Card`.
pub fn upFrom(a: Allocator, key: []const u8) E![]const u8 {
    const depth = std.mem.count(u8, key, "/");
    const up = try a.alloc(u8, 3 * depth);
    for (up, 0..) |*c, i| c.* = "../"[i % 3];
    return up;
}

pub const Target = union(enum) {
    key: []const u8,
    /// Not a module of this root: a package's, a file, or a form that roc reports.
    none,
    /// `..` goes above the root.
    above,
    /// Roc takes no such name in a path.
    bad_name: []const u8,
};

/// The module that `im` names in a file of the directory `dir` (`dirOf` of its key).
pub fn targetOf(a: Allocator, dir: []const u8, im: Import) E!Target {
    switch (im.form) {
        .rooted, .relative => {},
        .plain => return .{ .key = try inDir(a, dir, im.path) },
        .package, .file, .other => return .none,
    }
    var parts: std.ArrayList([]const u8) = .empty;
    if (im.form == .relative and dir.len > 0) {
        var it = std.mem.splitScalar(u8, dir, '/');
        while (it.next()) |x| try parts.append(a, x);
    }
    var it = std.mem.splitScalar(u8, if (im.form == .rooted) im.path[1..] else im.path, '/');
    // Roc takes one `./` or some `../`, only at the start.
    var is_up = false;
    var named = false;
    while (it.next()) |x| {
        if (im.form == .relative and !named) {
            if (eql(u8, x, "..")) {
                if (parts.pop() == null) return .above;
                is_up = true;
                continue;
            }
            if (eql(u8, x, ".") and !is_up) {
                named = true;
                continue;
            }
        }
        named = true;
        const is_module = it.peek() == null;
        if (!isName(x) or (is_module and !std.ascii.isUpper(x[0]))) return .{ .bad_name = x };
        try parts.append(a, x);
    }
    return if (named) .{ .key = try std.mem.join(a, "/", parts.items) } else .{ .bad_name = "" };
}

/// Whether roc takes `s` in a path: a letter, then letters, digits and `_`.
fn isName(s: []const u8) bool {
    if (s.len == 0 or !std.ascii.isAlphabetic(s[0])) return false;
    for (s) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    return true;
}

/// Whether a search for modules enters the directory `name`. An import can name such a directory, and
/// the directory is not for npm packages, the site or routes.
pub fn mayHoldModules(name: []const u8) bool {
    for ([_][]const u8{ "node_modules", "www", "dist", "routes" }) |x| if (eql(u8, x, name)) return false;
    return isName(name);
}

/// The name of the directory entry `e` (`Tree.list`) when it is a directory that may hold modules.
fn subdirOf(e: []const u8) ?[]const u8 {
    if (!std.mem.endsWith(u8, e, "/") or !mayHoldModules(e[0 .. e.len - 1])) return null;
    return e[0 .. e.len - 1];
}

/// A name that the imports of a file give to a module. `key` is null for a module of a package.
pub const Binding = struct { name: []const u8, key: ?[]const u8 };

/// The names that `ims` give in the module `from`. The first import of a name counts.
pub fn bindingsOf(a: Allocator, from: []const u8, ims: []const Import) E![]const Binding {
    var out: std.ArrayList(Binding) = .empty;
    for (ims) |im| {
        const key: ?[]const u8 = switch (try targetOf(a, dirOf(from), im)) {
            .key => |k| k,
            .none => if (im.form == .package) null else continue,
            .above, .bad_name => continue,
        };
        if (find(out.items, im.name) == null) try out.append(a, .{ .name = im.name, .key = key });
    }
    return out.items;
}

pub fn find(binds: []const Binding, name: []const u8) ?Binding {
    for (binds) |b| if (eql(u8, b.name, name)) return b;
    return null;
}

/// The key of the module that `name` (a tag, or a name in Roc code) means in the module `from`. An
/// import in `binds` wins over the file beside `from`. Null for a module of a package.
pub fn resolve(a: Allocator, from: []const u8, binds: []const Binding, name: []const u8) E!?[]const u8 {
    if (find(binds, name)) |b| return b.key;
    return try inDir(a, dirOf(from), name);
}

// ---- the files of a root ----

/// What a module can be, in the order in which one name is looked up.
pub const Kind = enum {
    boink,
    roc,
    js,
    ts,

    pub fn ext(k: Kind) []const u8 {
        return switch (k) {
            inline else => |x| "." ++ @tagName(x),
        };
    }
};

pub const Found = union(enum) {
    file: Kind,
    /// boink makes the module: a route file, or the output of a plugin (`Tree.made`).
    made,
    /// The path on disk has other letter cases.
    spelled: []const u8,
    missing,
};

/// A place in a file, and what is wrong there.
pub const Problem = struct { at: u32, title: []const u8, message: []const u8 };

/// A file that `follow` starts at or found.
pub const File = struct {
    key: []const u8,
    /// `boink`: a template, or the text that a plugin made. `roc`: a module.
    kind: Kind,
    /// The path that messages show.
    path: []const u8,
    src: []const u8,
    /// The path of a route file from the root (`routes/posts/Page.boink`).
    route: ?[]const u8 = null,
    /// A plugin made `src`.
    up: ?diagm.Diag.Upstream = null,

    /// The file from the root.
    fn shown(f: File, a: Allocator) E![]const u8 {
        return f.route orelse std.mem.concat(a, u8, &.{ f.key, f.kind.ext() });
    }
};

/// A module that a file names at the offset `at`, by an import or by a tag.
const Use = struct { key: []const u8, at: u32, found: Found };

/// `unread`: the message of the parser for a template that it does not take. Its tags are not in `uses`.
pub const Checked = struct { uses: []const Use, problems: []const Problem, unread: []const u8 = "" };

/// The files below the directory `root`. Each directory is read once.
pub const Tree = struct {
    a: Allocator,
    io: Io,
    root: []const u8,
    /// The name of the file that roc compiles, for messages. Its directory is the root.
    entry_file: []const u8 = app_pathm.name,
    /// Texts that stand for their files (open buffers of the language server).
    open: []const nearm.Open = &.{},
    /// The keys of the modules that boink makes and that have no file of that name.
    made: std.StringHashMapUnmanaged(void) = .empty,
    /// The language server: plugins of `Build.roc` can make modules at the root, and it does not know
    /// their names. A module there that has no file counts as made.
    plugins: bool = false,
    /// The elements that the templates of the app have.
    schema: *const schemam.Schema = &schemam.html,
    listings: std.StringHashMapUnmanaged([]const []const u8) = .empty,

    /// The sorted entries of `dir`, a path from the root. The name of a directory ends in `/`. A
    /// directory that cannot be read has no entries.
    pub fn list(t: *Tree, dir: []const u8) E![]const []const u8 {
        if (t.listings.get(dir)) |l| return l;
        var out: std.ArrayList([]const u8) = .empty;
        read: {
            const path = try t.pathOf(dir, "");
            var d = Io.Dir.cwd().openDir(t.io, path, .{ .iterate = true }) catch break :read;
            defer d.close(t.io);
            var it = d.iterate();
            while (it.next(t.io) catch break :read) |e| {
                const is_dir = e.kind == .directory or (e.kind == .sym_link and isDir(t.io, d, e.name));
                try out.append(t.a, try std.mem.concat(t.a, u8, &.{ e.name, if (is_dir) "/" else "" }));
            }
        }
        sortm.texts(out.items);
        try t.listings.put(t.a, dir, out.items);
        return out.items;
    }

    fn isDir(io: Io, d: Io.Dir, name: []const u8) bool {
        const st = d.statFile(io, name, .{}) catch return false;
        return st.kind == .directory;
    }

    /// The path of the module `key` with the extension `ext`, as the user names the root.
    pub fn pathOf(t: *Tree, key: []const u8, ext: []const u8) E![]const u8 {
        const rel = try std.mem.concat(t.a, u8, &.{ key, ext });
        if (eql(u8, t.root, ".") and rel.len > 0) return rel;
        return if (rel.len == 0) t.root else std.fs.path.join(t.a, &.{ t.root, rel });
    }

    /// The entry `name` of `dir`, else the one that differs only in letter case. `end` is "/" for a
    /// directory. The result has no `end`.
    fn entry(t: *Tree, dir: []const u8, name: []const u8, end: []const u8) E!?[]const u8 {
        var other: ?[]const u8 = null;
        for (try t.list(dir)) |e| {
            if (e.len != name.len + end.len or !std.mem.endsWith(u8, e, end)) continue;
            const got = e[0..name.len];
            if (eql(u8, got, name)) return got;
            if (std.ascii.eqlIgnoreCase(got, name)) other = got;
        }
        return other;
    }

    /// What the module `key` is. This compares names with the listing of each directory, because macOS
    /// and Windows also open a file by a name with other letter cases.
    pub fn lookUp(t: *Tree, key: []const u8) E!Found {
        if (t.made.contains(key)) return .made;
        var dir: []const u8 = "";
        var rest = key;
        while (std.mem.indexOfScalar(u8, rest, '/')) |slash| {
            dir = try inDir(t.a, dir, try t.entry(dir, rest[0..slash], "/") orelse return .missing);
            rest = rest[slash + 1 ..];
        }
        var other: ?[]const u8 = null;
        for (std.enums.values(Kind)) |k| {
            const want = try std.mem.concat(t.a, u8, &.{ rest, k.ext() });
            const got = try t.entry(dir, want, "") orelse continue;
            const real = try inDir(t.a, dir, got[0..rest.len]);
            if (eql(u8, real, key) and eql(u8, got, want)) return .{ .file = k };
            if (other == null) other = try inDir(t.a, dir, got);
        }
        if (other) |o| return .{ .spelled = o };
        return if (t.plugins and dir.len == 0) .made else .missing;
    }

    /// Whether the root has the first name of `path`, a path from the root. The rest of it can have an error.
    fn hasFirst(t: *Tree, path: []const u8) E!bool {
        if (std.mem.indexOfScalar(u8, path, '/')) |slash| return try t.entry("", path[0..slash], "/") != null;
        return try t.lookUp(path) != .missing;
    }

    /// The key and the file of a module `name` in any directory of the root, for a hint.
    fn elsewhere(t: *Tree, dir: []const u8, name: []const u8, depth: u8) E!?[2][]const u8 {
        const entries = try t.list(dir);
        for (std.enums.values(Kind)) |k| for (entries) |e| {
            const same = std.mem.startsWith(u8, e, name) and eql(u8, e[name.len..], k.ext());
            if (same) return .{ try inDir(t.a, dir, name), try inDir(t.a, dir, e) };
        };
        if (depth == 0) return null;
        for (entries) |e| {
            const sub = try t.ownDir(dir, e) orelse continue;
            if (try t.elsewhere(sub, name, depth - 1)) |found| return found;
        }
        return null;
    }

    /// The directory `e` (an entry of `dir`) when it can hold modules of this root. Another app or package
    /// has its own root.
    fn ownDir(t: *Tree, dir: []const u8, e: []const u8) E!?[]const u8 {
        const sub = try inDir(t.a, dir, subdirOf(e) orelse return null);
        for ([_][]const u8{ app_pathm.name, "main.roc" }) |x| if (try t.entry(sub, x, "") != null) return null;
        return sub;
    }

    fn assets(t: *Tree, dir: []const u8, depth: u8, out: *std.ArrayList([]const u8)) E!void {
        for (try t.list(dir)) |e| {
            const ext = std.fs.path.extension(e);
            for ([_][]const u8{ ".js", ".ts", ".css" }) |x| if (eql(u8, ext, x)) try out.append(t.a, try inDir(t.a, dir, e));
            if (depth > 0) if (try t.ownDir(dir, e)) |sub| try t.assets(sub, depth - 1, out);
        }
    }

    const max_depth = 8;

    fn hint(t: *Tree, name: []const u8) E![]const u8 {
        const found = try t.elsewhere("", name, max_depth) orelse return "";
        return std.mem.concat(t.a, u8, &.{ " There is ", found[1], ": write `import /", found[0], "`." });
    }

    /// The modules that `f` names, and what is wrong with its imports and its component tags.
    pub fn check(t: *Tree, f: File) E!Checked {
        var c: Checker = .{ .t = t, .f = f, .dir = dirOf(f.key) };
        const ims = if (f.kind == .boink) try scanTemplate(t.a, f.src) else try scan(t.a, f.src);
        for (ims) |im| try c.import(im);
        if (f.kind == .boink) try c.tags(try bindingsOf(t.a, f.key, ims)) else try c.exposed();
        return .{ .uses = c.uses.items, .problems = c.problems.items, .unread = c.unread };
    }

    /// The files `first` and each file that they import, directly or through another file.
    pub fn follow(t: *Tree, first: []const File) !Followed {
        var out: Followed = .{};
        for (first) |f| if (!out.index.contains(f.key)) {
            try out.index.put(t.a, f.key, @intCast(out.files.items.len));
            try out.files.append(t.a, f);
        };
        out.first_len = out.files.items.len;
        var i: usize = 0;
        while (i < out.files.items.len) : (i += 1) {
            const f = out.files.items[i];
            const c = try t.check(f);
            try out.uses.append(t.a, c.uses);
            try t.print(f, c.problems, &out);
            try out.unread.appendSlice(t.a, c.unread);
            for (c.uses) |u| switch (u.found) {
                .file => |kind| if (kind == .boink or kind == .roc) try t.add(&out, u.key, kind),
                .made => {},
                .spelled, .missing => try out.missing.append(t.a, u.key),
            };
        }
        return out;
    }

    fn add(t: *Tree, out: *Followed, key: []const u8, kind: Kind) !void {
        if (out.index.contains(key)) return;
        const path = try t.pathOf(key, kind.ext());
        const src = for (t.open) |o| {
            if (eql(u8, o.path, path)) break o.text;
        } else Io.Dir.cwd().readFileAlloc(t.io, path, t.a, .limited(64 << 20)) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return out.errors.print(t.a, "boink: cannot read {s}: {s}\n", .{ path, @errorName(e) }),
        };
        try out.index.put(t.a, key, @intCast(out.files.items.len));
        try out.files.append(t.a, .{ .key = key, .kind = kind, .path = path, .src = src });
    }

    fn print(t: *Tree, f: File, problems: []const Problem, out: *Followed) E!void {
        var d: diagm.Diag = .{ .gpa = t.a, .file = f.path, .src = f.src, .up = f.up };
        for (problems) |p| switch (d.report(p.at, p.title, "{s}", .{p.message})) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => {},
        };
        try out.errors.appendSlice(t.a, d.out.items);
    }

    /// Report the first cycle of the files as IMPORT CYCLE, because the report of roc has no line.
    /// False when there is no cycle.
    pub fn reportCycle(t: *Tree, x: *Followed) E!bool {
        const state = try t.a.alloc(Visit, x.files.items.len);
        @memset(state, .new);
        var stack: std.ArrayList(Step) = .empty;
        for (0..x.files.items.len) |i| if (state[i] == .new) {
            const from = try t.cycleFrom(x, state, &stack, @intCast(i)) orelse continue;
            const p = try t.cycleProblem(x, stack.items[from..]);
            try t.print(x.files.items[stack.items[from].file], &.{p}, x);
            return true;
        };
        return false;
    }

    /// The IMPORT CYCLE at the first of the files, or null when a search from it finds none through it.
    pub fn firstCycle(t: *Tree, x: *const Followed) E!?Problem {
        const state = try t.a.alloc(Visit, x.files.items.len);
        @memset(state, .new);
        var stack: std.ArrayList(Step) = .empty;
        const from = try t.cycleFrom(x, state, &stack, 0) orelse return null;
        return if (from == 0) try t.cycleProblem(x, stack.items) else null;
    }

    const Visit = enum { new, open, done };
    /// A file on the way, and its use that leads to the next one.
    const Step = struct { file: u32, use: Use };

    /// Search depth first from `file`. The result is the index in `stack` where a cycle starts.
    fn cycleFrom(t: *Tree, x: *const Followed, state: []Visit, stack: *std.ArrayList(Step), file: u32) E!?usize {
        state[file] = .open;
        for (x.uses.items[file]) |u| {
            const next = x.index.get(u.key) orelse continue;
            if (state[next] == .done) continue;
            try stack.append(t.a, .{ .file = file, .use = u });
            if (state[next] == .open) {
                for (stack.items, 0..) |s, k| if (s.file == next) return k;
            }
            if (try t.cycleFrom(x, state, stack, next)) |k| return k;
            _ = stack.pop();
        }
        state[file] = .done;
        return null;
    }

    fn cycleProblem(t: *Tree, x: *const Followed, steps: []const Step) E!Problem {
        var each: std.ArrayList(u8) = .empty;
        for (steps, 0..) |s, k| {
            const f = x.files.items[s.file];
            const next = x.files.items[steps[(k + 1) % steps.len].file];
            const sep = if (k == 0) "" else if (k + 1 == steps.len) ", and " else ", ";
            try each.print(t.a, "{s}`{s}` imports `{s}` (line {d})", .{ sep, try f.shown(t.a), try next.shown(t.a), diagm.lineCol(f.src, s.use.at).line });
        }
        const message = try std.mem.concat(t.a, u8, &.{ each.items, ". Roc takes no cycle of imports: move what these files share to another module." });
        return .{ .at = steps[0].use.at, .title = "IMPORT CYCLE", .message = message };
    }
};

/// What `Tree.follow` found.
pub const Followed = struct {
    /// The first files, then the imported ones.
    files: std.ArrayList(File) = .empty,
    first_len: usize = 0,
    /// The keys that a file names and that have no file. `boink dev` builds again when one appears.
    missing: std.ArrayList([]const u8) = .empty,
    /// The messages, as boink prints them.
    errors: std.ArrayList(u8) = .empty,
    /// The messages of `Checked.unread`. The compile of these templates gives them too.
    unread: std.ArrayList(u8) = .empty,
    /// The uses of each of `files`, and the place of each key in it.
    uses: std.ArrayList([]const Use) = .empty,
    index: std.StringHashMapUnmanaged(u32) = .empty,

    pub fn imported(x: Followed) []const File {
        return x.files.items[x.first_len..];
    }

    /// The imported files in directories below the root. The copy has each one at its path.
    pub fn nested(x: Followed, a: Allocator) E![]const File {
        var out: std.ArrayList(File) = .empty;
        for (x.imported()) |f| if (dirOf(f.key).len > 0) try out.append(a, f);
        return out.items;
    }
};

/// The `.js`, `.ts` and `.css` files of the package in `root`, from it: those beside its `main.roc`, and
/// those in each directory that an import can name.
pub fn assetsOf(a: Allocator, io: Io, root: []const u8) E![]const []const u8 {
    var t: Tree = .{ .a = a, .io = io, .root = root };
    var out: std.ArrayList([]const u8) = .empty;
    try t.assets("", Tree.max_depth, &out);
    return out.items;
}

// ---- the record in the copy ----

/// The file in the copy that lists what the last build read below the root. Its lines are:
///
///     file lib/ui/Card.boink     a file that the copy has
///     missing lib/ui/Icon        a module that an import names and that is no file
///     old lib/ui/Row             a module of an earlier build that is in the copy after a failed build,
///                                or whose name differs from that of a module of this one only in case
///
/// The next build that passes removes each listed module that no file imports. `boink dev` can watch
/// the files and the missing modules.
pub const record_name = "imports.list";

const Record = struct {
    /// The keys of the modules that a build wrote.
    written: std.ArrayList([]const u8) = .empty,

    fn read(a: Allocator, text: []const u8) E!Record {
        var r: Record = .{};
        var it = std.mem.tokenizeScalar(u8, text, '\n');
        while (it.next()) |line| {
            if (std.mem.startsWith(u8, line, "file ")) {
                const file = line["file ".len..];
                try r.written.append(a, file[0 .. file.len - std.fs.path.extension(file).len]);
            } else if (std.mem.startsWith(u8, line, "old ")) try r.written.append(a, line["old ".len..]);
        }
        return r;
    }
};

/// The files of the `file` lines of a record.
pub fn recordedFiles(a: Allocator, text: []const u8) E![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |l| if (std.mem.startsWith(u8, l, "file ")) try out.append(a, l["file ".len..]);
    return out.items;
}

/// Write the record of `x` to the directory `copy`. After a build that passed (`done`), remove the
/// modules of earlier builds that `x` does not have. False when the record is empty.
pub fn record(t: *Tree, copy: []const u8, x: Followed, done: bool) !bool {
    const a = t.a;
    const cwd = Io.Dir.cwd();
    const path = try std.fs.path.join(a, &.{ copy, record_name });
    const last = cwd.readFileAlloc(t.io, path, a, .limited(16 << 20)) catch "";
    var text: std.ArrayList(u8) = .empty;
    for (try x.nested(a)) |f| try text.appendSlice(a, try std.mem.concat(a, u8, &.{ "file ", f.key, f.kind.ext(), "\n" }));
    for (x.missing.items) |key| try text.appendSlice(a, try std.mem.concat(a, u8, &.{ "missing ", key, "\n" }));
    for ((try Record.read(a, last)).written.items) |key| {
        if (x.index.contains(key)) continue;
        // On a disk that ignores case, the file of the old name is the one of the new name.
        const same = for (x.files.items) |f| {
            if (std.ascii.eqlIgnoreCase(f.key, key)) break true;
        } else false;
        if (done and !same) removeModule(t, copy, key) else try text.appendSlice(a, try std.mem.concat(a, u8, &.{ "old ", key, "\n" }));
    }
    if (!eql(u8, text.items, last)) try cwd.writeFile(t.io, .{ .sub_path = path, .data = text.items });
    return text.items.len > 0;
}

/// Add to `out` what `boink dev` watches for the files of `x`, one line each (dev.zig `watchOf`):
///
///     template lib/ui/Card.boink   a template below the root of the app, as a path from the root
///     code src/lib/Format.roc      any other file, or the place where a missing module can appear
///
/// `boink dev` sees the files beside `app.roc` without a line, so those get none. The files of a
/// package (`package`) all get a `code` line.
pub fn watchLines(t: *Tree, x: Followed, package: bool, out: *std.ArrayList([]const u8)) E!void {
    const a = t.a;
    for (x.files.items, x.uses.items) |f, uses| {
        if (package or dirOf(f.key).len > 0) {
            try out.append(a, if (f.kind == .boink and !package)
                try std.mem.concat(a, u8, &.{ "template ", f.key, f.kind.ext() })
            else
                try std.mem.concat(a, u8, &.{ "code ", f.path }));
        }
        // The files of `import "file"`, from the directory of the file that has the line.
        for (if (f.kind == .boink) try scanTemplate(a, f.src) else try scan(a, f.src)) |im| {
            if (im.form != .file) continue;
            const name = std.mem.trim(u8, im.path, "\"");
            const dir = std.fs.path.dirname(f.path) orelse ".";
            try out.append(a, try std.mem.concat(a, u8, &.{ "code ", try std.fs.path.join(a, &.{ dir, name }) }));
        }
        // The stylesheet of the component, also when it is not there yet.
        if (f.kind == .boink and f.route == null and f.up == null and (package or dirOf(f.key).len > 0))
            try out.append(a, try std.mem.concat(a, u8, &.{ "code ", try t.pathOf(f.key, ".css") }));
        // The `.js` and `.ts` modules, which `follow` does not read.
        for (uses) |u| switch (u.found) {
            .file => |kind| if ((kind == .js or kind == .ts) and (package or dirOf(u.key).len > 0)) {
                try out.append(a, try std.mem.concat(a, u8, &.{ "code ", try t.pathOf(u.key, kind.ext()) }));
            },
            .made, .spelled, .missing => {},
        };
    }
    for (x.missing.items) |key| {
        if (!package and dirOf(key).len == 0) continue;
        for (std.enums.values(Kind)) |k| try out.append(a, try std.mem.concat(a, u8, &.{ "code ", try t.pathOf(key, k.ext()) }));
    }
}

/// Remove the module `key` of the copy, then each directory on its path that is empty.
fn removeModule(t: *Tree, copy: []const u8, key: []const u8) void {
    var d = Io.Dir.cwd().openDir(t.io, copy, .{}) catch return;
    defer d.close(t.io);
    for ([_][]const u8{ ".roc", ".roc.map" }) |ext| {
        const file = std.mem.concat(t.a, u8, &.{ key, ext }) catch return;
        d.deleteFile(t.io, file) catch {};
    }
    var dir = dirOf(key);
    while (dir.len > 0) : (dir = dirOf(dir)) d.deleteDir(t.io, dir) catch return;
}

/// `Tree.check` of one file.
const Checker = struct {
    t: *Tree,
    f: File,
    dir: []const u8,
    uses: std.ArrayList(Use) = .empty,
    problems: std.ArrayList(Problem) = .empty,
    unread: []const u8 = "",
    /// The names that the imports before gave.
    names: std.ArrayList(struct { name: []const u8, key: []const u8, is_path: bool }) = .empty,

    fn fail(c: *Checker, at: u32, title: []const u8, message: []const []const u8) E!void {
        try c.problems.append(c.t.a, .{ .at = at, .title = title, .message = try std.mem.concat(c.t.a, u8, message) });
    }

    /// The modules that the header of a package exposes (`package [Card, Icon] { .. }`).
    fn exposed(c: *Checker) E!void {
        const src = c.f.src;
        if (!nearm.isPackage(src)) return;
        var at = std.mem.indexOfScalar(u8, src, '[') orelse return;
        while (at < src.len and src[at] != ']') : (at += 1) {
            if (src[at] == '#') at = std.mem.indexOfScalarPos(u8, src, at, '\n') orelse return;
            if (!std.ascii.isUpper(src[at])) continue;
            const start = at;
            while (at < src.len and (std.ascii.isAlphanumeric(src[at]) or src[at] == '_')) at += 1;
            try c.use(try inDir(c.t.a, c.dir, src[start..at]), @intCast(start), true);
            at -= 1;
        }
    }

    fn import(c: *Checker, im: Import) E!void {
        if (im.form == .other) return c.notRoc(im);
        if (im.form == .relative and c.f.route != null) return c.inRoute(im);
        const key = switch (try targetOf(c.t.a, c.dir, im)) {
            .none => return,
            .key => |k| k,
            .above => return c.fail(im.at, "IMPORT PATH", &.{ "`", im.path, "` goes above the directory of `", c.t.entry_file, "`, and Roc takes no import from there. Code for more than one app goes into a package." }),
            .bad_name => |name| return c.badName(im, name),
        };
        if (im.isPath() and eql(u8, im.name, lastPart(c.f.key)) and !eql(u8, key, c.f.key))
            return c.fail(im.at, "NAME TAKEN", &.{ "`", im.name, "` is the name of this file. Give the import another name: `import ", im.path, " as Other", im.name, "`." });
        for (c.names.items) |n| if (eql(u8, n.name, im.name) and !eql(u8, n.key, key) and (n.is_path or im.isPath()))
            return c.fail(im.at, "NAME TAKEN", &.{ "Another import has the name `", im.name, "` already. Give this one another name: `import ", im.path, " as Other", im.name, "`." });
        try c.names.append(c.t.a, .{ .name = im.name, .key = key, .is_path = im.isPath() });
        try c.use(key, im.at, im.form == .plain and c.dir.len == 0);
    }

    /// Add the module `key` that the text at `at` names. When `quiet`, roc reports a missing module, so
    /// this reports it only when another directory has a module of that name.
    fn use(c: *Checker, key: []const u8, at: u32, quiet: bool) E!void {
        const found = try c.t.lookUp(key);
        try c.uses.append(c.t.a, .{ .key = key, .at = at, .found = found });
        const name = lastPart(key);
        switch (found) {
            .file, .made => {},
            .spelled => |real| {
                const stem = real[0 .. real.len - std.fs.path.extension(real).len];
                if (std.ascii.isUpper(lastPart(stem)[0]))
                    try c.fail(at, "IMPORT CASE", &.{ "The file is `", real, "`, with other upper and lower case letters: on Linux this is another name. Write `import /", stem, "`." })
                else
                    try c.fail(at, "IMPORT CASE", &.{ "The file is `", real, "`, and the name of a module starts with a capital letter: rename the file to `", name, std.fs.path.extension(real), "`." });
            },
            .missing => {
                const hint = try c.t.hint(name);
                if (quiet and hint.len == 0) return;
                const where = if (dirOf(key).len == 0) try std.mem.concat(c.t.a, u8, &.{ "beside `", c.t.entry_file, "`" }) else try std.mem.concat(c.t.a, u8, &.{ "in `", dirOf(key), "/`" });
                try c.fail(at, "IMPORT NOT FOUND", &.{ "There is no ", name, ".boink, ", name, ".js, ", name, ".ts or ", name, ".roc ", where, ".", hint });
            },
        }
    }

    /// Add each component tag that no import names. It means the file beside this one.
    fn tags(c: *Checker, binds: []const Binding) E!void {
        const a = c.t.a;
        var d: diagm.Diag = .{ .gpa = a, .file = c.f.path, .src = c.f.src, .up = c.f.up };
        var ps: parsem.Parser = .{ .src = c.f.src, .gpa = a, .diag = &d, .schema = c.t.schema };
        const file = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => {
                c.unread = d.out.items;
                return;
            },
        };
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (try scopem.componentsUsed(a, c.f.src, file.nodes)) |u| {
            if (find(binds, u.name) != null or (try seen.getOrPut(a, u.name)).found_existing) continue;
            const key = try inDir(a, c.dir, u.name);
            if (!eql(u8, key, c.f.key)) try c.use(key, u.at, c.dir.len == 0);
        }
    }

    /// A form that only looks like a path.
    fn notRoc(c: *Checker, im: Import) E!void {
        const p = im.path;
        const alias = p[0] == '$';
        if (!alias and !(std.ascii.isLower(p[0]) and std.mem.indexOfScalar(u8, p, '.') != null)) return;
        const path = try std.mem.concat(c.t.a, u8, &.{ "/", p[@intFromBool(alias)..] });
        std.mem.replaceScalar(u8, path, '.', '/');
        try c.fail(im.at, "IMPORT PATH", &.{ "`", p, "` is no import of Roc. A path starts with `/`, the directory of `", c.t.entry_file, "`: write `import ", path, "`." });
    }

    fn badName(c: *Checker, im: Import, name: []const u8) E!void {
        if (name.len == 0 or name[0] == '.')
            return c.fail(im.at, "IMPORT PATH", &.{ "`", im.path, "` is no path of Roc: it starts with one `/`, one `./` or some `../`, and then each part is a name." });
        if (isName(name))
            return c.fail(im.at, "IMPORT PATH", &.{ "`", im.path, "` is no module: the name of a module, and of its file, starts with a capital letter." });
        const fixed = try c.t.a.dupe(u8, name);
        for (fixed) |*ch| if (!std.ascii.isAlphanumeric(ch.*)) {
            ch.* = '_';
        };
        const rename = if (isName(fixed)) try std.mem.concat(c.t.a, u8, &.{ ", for example to `", fixed, "`" }) else "";
        try c.fail(im.at, "IMPORT PATH", &.{ "Roc takes no import through `", name, "`: a name in a path starts with a letter, then it has letters, digits and `_`. Rename it", rename, "." });
    }

    /// A relative path in a route file, whose module is at the root of the copy.
    fn inRoute(c: *Checker, im: Import) E!void {
        const a = c.t.a;
        const from_root: Import = .{ .at = im.at, .form = .rooted, .path = try std.mem.concat(a, u8, &.{ "/", im.path }), .name = im.name };
        const key = for ([_]Target{
            try targetOf(a, std.fs.path.dirnamePosix(c.f.route.?) orelse "", im),
            try targetOf(a, "", from_root),
        }) |x| switch (x) {
            .key => |k| if (std.mem.indexOfScalar(u8, k, '[') == null and try c.t.lookUp(k) != .missing) break k,
            else => {},
        } else if (try c.t.elsewhere("", lastPart(im.path), Tree.max_depth)) |found| found[0] else null;
        const as = if (eql(u8, im.name, lastPart(im.path))) "" else try std.mem.concat(a, u8, &.{ " as ", im.name });
        const way = if (key) |k| try std.mem.concat(a, u8, &.{ "write `import /", k, as, "`" }) else "write the path from there, such as `import /lib/ui/Card`";
        try c.fail(im.at, "IMPORT PATH", &.{ "A route file has no relative imports. A path starts with `/`, the directory of `", c.t.entry_file, "`: ", way, "." });
    }
};

// ---- the root of a file ----

/// The root of a file, as the user names it, and the key of the file in it. `entry`: the file of the
/// root that roc compiles.
pub const Place = struct { root: []const u8, key: []const u8, entry: []const u8 = app_pathm.name };

/// The place of the file `path` with the text `text` (null: the one on the disk). Its root is a
/// directory above it with an app file or a `main.roc`, up to a directory with `.git`: the nearest that
/// has the first name of each `/` import of the text, else the nearest of those that have the most.
/// `lib/main.roc` of an app can be a package too, so the nearest one alone is not always right.
/// Without a root, or when no import can name the path from there, the root is the directory of the file.
pub fn placeOf(a: Allocator, io: Io, path: []const u8, text: ?[]const u8) !Place {
    const stem = std.fs.path.stem(path);
    const own = std.fs.path.dirname(path) orelse ".";
    const cwd = Io.Dir.cwd();
    const here = try std.process.currentPathAlloc(io, a);
    const src = text orelse cwd.readFileAlloc(io, path, a, .limited(16 << 20)) catch "";
    const ims = if (std.mem.endsWith(u8, path, ".roc")) try scan(a, src) else try scanTemplate(a, src);
    var dir: []const u8 = try std.fs.path.resolveAlloc(a, &.{ here, own });
    var key: []const u8 = stem;
    var best: ?Place = null;
    var most: usize = 0;
    while (true) {
        if (app_pathm.of(a, io, dir)) |entry| {
            var t: Tree = .{ .a = a, .io = io, .root = dir };
            var lacks = false;
            var n: usize = 0;
            for (ims) |im| if (im.form == .rooted) {
                if (try t.hasFirst(im.path[1..])) n += 1 else lacks = true;
            };
            if (best == null or n > most) best = .{ .root = dir, .key = key, .entry = entry };
            most = @max(most, n);
            if (!lacks) break;
        }
        if (cwd.access(io, try std.fs.path.join(a, &.{ dir, ".git" }), .{})) |_| break else |_| {}
        const name = std.fs.path.basename(dir);
        if (!isName(name)) break;
        key = try inDir(a, name, key);
        dir = std.fs.path.dirname(dir) orelse break;
    }
    var p = best orelse return .{ .root = own, .key = stem };
    if (p.key.len == stem.len) {
        p.root = own;
    } else if (!std.fs.path.isAbsolute(path)) {
        const rel = try std.fs.path.relativeAlloc(a, here, null, here, p.root);
        p.root = if (rel.len == 0) "." else rel;
    }
    return p;
}

/// The place of the file `path` in the app `app`. Null when no import of the app can name it.
pub fn placeIn(a: Allocator, io: Io, app: []const u8, path: []const u8) !?Place {
    const here = try std.process.currentPathAlloc(io, a);
    const root = std.fs.path.dirname(app) orelse ".";
    const file = try below(a, is_windows, try std.fs.path.resolveAlloc(a, &.{ here, root }), try std.fs.path.resolveAlloc(a, &.{ here, path })) orelse return null;
    const key = file[0 .. file.len - std.fs.path.extension(file).len];
    var it = std.mem.splitScalar(u8, dirOf(key), '/');
    while (it.next()) |name| if (name.len > 0 and !isName(name)) return null;
    return .{ .root = root, .key = key, .entry = std.fs.path.basename(app) };
}

pub const is_windows = builtin.os.tag == .windows;

/// The path of `path` from the directory `dir`, with `/` as a key has. Null when it is not below `dir`.
/// Both are full paths of the system (`windows`: with `\`).
pub fn below(a: Allocator, windows: bool, dir: []const u8, path: []const u8) E!?[]const u8 {
    const seps: []const u8 = if (windows) "/\\" else "/";
    const top = std.mem.trimEnd(u8, dir, seps);
    const n = top.len;
    if (!std.mem.startsWith(u8, path, top) or path.len < n + 2 or std.mem.indexOfScalar(u8, seps, path[n]) == null) return null;
    const rel = try a.dupe(u8, path[n + 1 ..]);
    if (windows) std.mem.replaceScalar(u8, rel, '\\', '/');
    return rel;
}

/// The files below the directory of the module file `entry` (`app.roc`, a package's `main.roc`) that it
/// reaches by its imports or those of its modules.
pub fn nestedOf(a: Allocator, io: Io, entry: []const u8) ![]const File {
    var t: Tree = .{ .a = a, .io = io, .root = std.fs.path.dirname(entry) orelse "." };
    for (try t.list("")) |e| {
        if (subdirOf(e) != null) break;
    } else return &.{};
    const src = Io.Dir.cwd().readFileAlloc(io, entry, a, .limited(64 << 20)) catch return &.{};
    const x = try t.follow(&.{.{ .key = std.fs.path.stem(entry), .kind = .roc, .path = entry, .src = src }});
    return x.nested(a);
}

/// Whether one of `nestedOf` is a template.
pub fn reachesTemplate(a: Allocator, io: Io, entry: []const u8) !bool {
    for (try nestedOf(a, io, entry)) |f| if (f.kind == .boink) return true;
    return false;
}

// ---- tests ----

const testing = std.testing;

/// The result of `targetOf` for `line` in a file of `dir`: a key, `none`, `above` or `bad <name>`.
fn targetText(a: Allocator, dir: []const u8, line: []const u8) ![]const u8 {
    return switch (try targetOf(a, dir, parse(line, 0) orelse return "no import")) {
        .key => |k| k,
        .bad_name => |n| std.mem.concat(a, u8, &.{ "bad ", n }),
        inline else => |_, tag| @tagName(tag),
    };
}

test "targetOf: each form of an import, in a file at the root and in one of lib/ui" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const rows = [_]struct { line: []const u8, at_root: []const u8, in_ui: []const u8 }{
        .{ .line = "import /lib/functions/Foo", .at_root = "lib/functions/Foo", .in_ui = "lib/functions/Foo" },
        .{ .line = "import /Foo", .at_root = "Foo", .in_ui = "Foo" },
        .{ .line = "import ./Foo", .at_root = "Foo", .in_ui = "lib/ui/Foo" },
        .{ .line = "import ././Foo", .at_root = "bad .", .in_ui = "bad ." },
        .{ .line = "import ./../Foo", .at_root = "bad ..", .in_ui = "bad .." },
        .{ .line = "import .././Foo", .at_root = "above", .in_ui = "bad ." },
        .{ .line = "import deep/Q", .at_root = "deep/Q", .in_ui = "lib/ui/deep/Q" },
        .{ .line = "import ../misc/Baz", .at_root = "above", .in_ui = "lib/misc/Baz" },
        .{ .line = "import ../../Foo", .at_root = "above", .in_ui = "Foo" },
        .{ .line = "import ../../../Foo", .at_root = "above", .in_ui = "above" },
        .{ .line = "import Foo", .at_root = "Foo", .in_ui = "lib/ui/Foo" },
        .{ .line = "import\tFoo as Bar", .at_root = "Foo", .in_ui = "lib/ui/Foo" },
        .{ .line = "import core.View", .at_root = "none", .in_ui = "none" },
        .{ .line = "import lib.functions.Foo", .at_root = "none", .in_ui = "none" },
        .{ .line = "import \"lib/data.txt\" as d : Str", .at_root = "none", .in_ui = "none" },
        .{ .line = "import $lib/functions/Foo", .at_root = "none", .in_ui = "none" },
        .{ .line = "import /lib/my-comps/Foo", .at_root = "bad my-comps", .in_ui = "bad my-comps" },
        .{ .line = "import /1a/Foo", .at_root = "bad 1a", .in_ui = "bad 1a" },
        .{ .line = "import /_x/Foo", .at_root = "bad _x", .in_ui = "bad _x" },
        .{ .line = "import /lib/a/foo", .at_root = "bad foo", .in_ui = "bad foo" },
        .{ .line = "import /../Outside", .at_root = "bad ..", .in_ui = "bad .." },
        .{ .line = "import a/../Foo", .at_root = "bad ..", .in_ui = "bad .." },
        .{ .line = "import /", .at_root = "bad ", .in_ui = "bad " },
        .{ .line = "imports Foo", .at_root = "no import", .in_ui = "no import" },
        .{ .line = "import", .at_root = "no import", .in_ui = "no import" },
        .{ .line = "import ", .at_root = "no import", .in_ui = "no import" },
    };
    for (rows) |r| {
        errdefer std.debug.print("in the row `{s}`\n", .{r.line});
        try testing.expectEqualStrings(r.at_root, try targetText(arena.allocator(), "", r.line));
        try testing.expectEqualStrings(r.in_ui, try targetText(arena.allocator(), "lib/ui", r.line));
    }
}

test "scanTemplate: the imports of the scripts, not of the markup" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src = "<script lang=\"roc\">\nimport /lib/ui/Card as Panel\n\timport ./Row exposing [x]\n# import No\n</script>\n<p>\nimport No\n</p>\n<script public lang=\"roc\">\nimport core.View\n</script>\n";
    const ims = try scanTemplate(arena.allocator(), src);
    try testing.expectEqual(3, ims.len);
    for (ims, [_][]const u8{ "Panel", "Row", "View" }) |im, name| {
        try testing.expectEqualStrings(name, im.name);
        try testing.expect(std.mem.startsWith(u8, src[im.at..], "import"));
    }
}

test "scanTemplate: no imports of a comment, of a script of another language or of an expression" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const rows = [_][]const u8{
        "<!--\n<script lang=\"roc\">\nimport /lib/Gone\n</script>\n-->\n",
        "<div><script type=\"module\">\nimport Chart from \"https://x.y/chart.js\"\n</script></div>\n",
        "<p>{\n\\\\<script lang=\"roc\">\n\nimport\n}</p>\n",
        "{#if s == \"<!--\"}<p>-</p>{/if}\n",
        // Not closed yet: the text while the author types.
        "<p>{</p>\n",
    };
    const real = "<script lang=\"roc\">\nimport /lib/Card\n</script>\n";
    for (rows) |r| for ([_][2][]const u8{ .{ r, real }, .{ real, r } }) |x| {
        errdefer std.debug.print("in the text {s}{s}\n", .{ x[0], x[1] });
        const src = try std.mem.concat(arena.allocator(), u8, &x);
        const ims = try scanTemplate(arena.allocator(), src);
        try testing.expectEqual(1, ims.len);
        try testing.expectEqualStrings("/lib/Card", ims[0].path);
    };
}

test "resolve: an import wins over the file beside, and a module of a package has no key" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const binds = try bindingsOf(a, "lib/ui/Card", try scan(a, "import ../misc/Badge\nimport /lib/x/Badge\nimport core.View\nimport ../../../Up\n"));
    try testing.expectEqualStrings("lib/misc/Badge", (try resolve(a, "lib/ui/Card", binds, "Badge")).?);
    try testing.expectEqualStrings("lib/ui/Row", (try resolve(a, "lib/ui/Card", binds, "Row")).?);
    try testing.expectEqual(null, try resolve(a, "lib/ui/Card", binds, "View"));
    try testing.expectEqualStrings("Row", (try resolve(a, "Home", &.{}, "Row")).?);
}

test "keys: the directory, and the way up to the root" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    for ([_][3][]const u8{ .{ "Card", "", "" }, .{ "lib/Card", "lib", "../" }, .{ "lib/ui/Card", "lib/ui", "../../" } }) |r| {
        try testing.expectEqualStrings(r[1], dirOf(r[0]));
        try testing.expectEqualStrings(r[2], try upFrom(arena.allocator(), r[0]));
    }
}

/// A directory of files for a test: each has the text `.{ path, text }`.
fn testFiles(a: Allocator, tmp: *testing.TmpDir, files: []const [2][]const u8) ![]const u8 {
    for (files) |f| {
        if (std.fs.path.dirname(f[0])) |d| try tmp.dir.createDirPath(testing.io, d);
        try tmp.dir.writeFile(testing.io, .{ .sub_path = f[0], .data = f[1] });
    }
    return std.mem.concat(a, u8, &.{ ".zig-cache/tmp/", &tmp.sub_path });
}

test "lookUp: .boink before .roc before .js, and other letter cases are no match" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const a = arena.allocator();
    const root = try testFiles(a, &tmp, &.{ .{ "lib/A.boink", "" }, .{ "lib/A.roc", "" }, .{ "lib/B.roc", "" }, .{ "lib/B.js", "" }, .{ "lib/C.ts", "" }, .{ "lib/low.roc", "" } });
    var t: Tree = .{ .a = a, .io = testing.io, .root = root };
    try t.made.put(a, "Route", {});
    try testing.expectEqual(Found{ .file = .boink }, try t.lookUp("lib/A"));
    try testing.expectEqual(Found{ .file = .roc }, try t.lookUp("lib/B"));
    try testing.expectEqual(Found{ .file = .ts }, try t.lookUp("lib/C"));
    try testing.expectEqual(Found.made, try t.lookUp("Route"));
    for ([_][]const u8{ "lib/D", "A", "other/A", "lib" }) |key| try testing.expectEqual(Found.missing, try t.lookUp(key));
    try testing.expectEqualStrings("lib/B.roc", (try t.lookUp("Lib/B")).spelled);
    try testing.expectEqualStrings("lib/low.roc", (try t.lookUp("lib/Low")).spelled);
}

test "lookUp: a module at the root that a plugin can make" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const a = arena.allocator();
    var t: Tree = .{ .a = a, .io = testing.io, .root = try testFiles(a, &tmp, &.{.{ "low.roc", "" }}), .plugins = true };
    try testing.expectEqual(Found.made, try t.lookUp("Intro"));
    try testing.expectEqual(Found.missing, try t.lookUp("lib/Intro"));
    try testing.expectEqualStrings("low.roc", (try t.lookUp("Low")).spelled);
}

test "check: the elements of the schema decide which tags the file has" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: Tree = .{ .a = a, .io = testing.io, .root = ".zig-cache/tmp/none", .schema = &schemam.android };
    // `text-field` has no closing tag, as on a phone.
    const f: File = .{ .key = "lib/ui/Home", .kind = .boink, .path = "Home.boink", .src = "<column>\n<text-field bind:value={n}>\n<Icon />\n</column>\n" };
    const good = try t.check(f);
    try testing.expectEqual(1, good.uses.len);
    try testing.expectEqualStrings("lib/ui/Icon", good.uses[0].key);
    try testing.expectEqualStrings("", good.unread);
    t.schema = &schemam.html;
    const bad = try t.check(f);
    try testing.expectEqual(0, bad.uses.len);
    try testing.expect(std.mem.indexOf(u8, bad.unread, "Home.boink:4:1") != null);
}

test "record: a module whose name changed only in case stays, for a disk that ignores case" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const a = arena.allocator();
    const root = try testFiles(a, &tmp, &.{
        .{ "lib/Card.roc", "" },                                            .{ "copy/lib/CArd.roc", "" }, .{ "copy/lib/Gone.roc", "" },
        .{ "copy/imports.list", "file lib/CArd.roc\nfile lib/Gone.roc\n" },
    });
    const copy = try std.fs.path.join(a, &.{ root, "copy" });
    var t: Tree = .{ .a = a, .io = testing.io, .root = root };
    const with = try t.follow(&.{.{ .key = "app", .kind = .roc, .path = "app.roc", .src = "import /lib/Card\n" }});
    try testing.expect(try record(&t, copy, with, true));
    try tmp.dir.access(testing.io, "copy/lib/CArd.roc", .{});
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "copy/lib/Gone.roc", .{}));
    // Nothing imports the module any more: the file goes, under each name.
    try testing.expect(!try record(&t, copy, try t.follow(&.{.{ .key = "app", .kind = .roc, .path = "app.roc", .src = "" }}), true));
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "copy/lib", .{}));
}

test "below: with `/`, on each system" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const rows = [_]struct { windows: bool, dir: []const u8, path: []const u8, want: ?[]const u8 }{
        .{ .windows = true, .dir = "C:\\x\\.boink\\app", .path = "C:\\x\\.boink\\app\\lib\\ui\\Card.roc", .want = "lib/ui/Card.roc" },
        .{ .windows = true, .dir = "C:\\", .path = "C:\\app.roc", .want = "app.roc" },
        .{ .windows = true, .dir = "C:\\x", .path = "C:\\xy\\app.roc", .want = null },
        .{ .windows = false, .dir = "/x", .path = "/x/lib/a\\b", .want = "lib/a\\b" },
        .{ .windows = false, .dir = "/", .path = "/app.roc", .want = "app.roc" },
        .{ .windows = false, .dir = "/x", .path = "/x", .want = null },
        .{ .windows = false, .dir = "/x", .path = "/xy/app.roc", .want = null },
    };
    for (rows) |r| {
        errdefer std.debug.print("in the row {s} {s}\n", .{ r.dir, r.path });
        const got = try below(arena.allocator(), r.windows, r.dir, r.path);
        if (r.want) |w| try testing.expectEqualStrings(w, got.?) else try testing.expectEqual(null, got);
    }
}

test "placeOf: the root is the nearest directory with an app or a main.roc that has the names of the imports, not past .git" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const a = arena.allocator();
    const in_lib = "<script lang=\"roc\">\nimport /lib/fns/Nope\n</script>\n";
    const root = try testFiles(a, &tmp, &.{
        .{ "src/app.roc", "" },                                                           .{ "src/lib/ui/Card.boink", "" },
        .{ "src/pk/main.roc", "" },                                                       .{ "src/pk/in/Row.boink", "" },
        .{ "src/my-x/lib/A.boink", "" },                                                  .{ "src/.git/config", "" },
        .{ "repo/.git/config", "" },                                                      .{ "repo/lib/B.boink", "" },
        .{ "src/own/site.roc", "# A site.\napp [main] {}\n" },                            .{ "src/own/lib/Fmt.roc", "" },
        .{ "src/own/lib/ui/C.boink", "" },                                                .{ "src/lib/main.roc", "package [] {}\n" },
        .{ "src/lib/fns/Fmt.roc", "" },                                                   .{ "src/lib/ui/D.boink", in_lib },
        .{ "src/lib/ui/E.boink", "<script lang=\"roc\">\nimport /fns/Fmt\n</script>\n" },
    });
    const rows = [_]struct { file: []const u8, root: []const u8, key: []const u8, entry: []const u8 = "app.roc", text: ?[]const u8 = null }{
        .{ .file = "src/Home.boink", .root = "src", .key = "Home" },
        .{ .file = "src/pk/in/Row.boink", .root = "src/pk", .key = "in/Row", .entry = "main.roc" },
        // An app file of another name.
        .{ .file = "src/own/lib/ui/C.boink", .root = "src/own", .key = "lib/ui/C", .entry = "site.roc" },
        // `lib/` is a package too. The imports say from where the file reads its paths.
        .{ .file = "src/lib/ui/D.boink", .root = "src", .key = "lib/ui/D" },
        .{ .file = "src/lib/ui/E.boink", .root = "src/lib", .key = "ui/E", .entry = "main.roc" },
        .{ .file = "src/lib/ui/E.boink", .root = "src", .key = "lib/ui/E", .text = in_lib },
        .{ .file = "src/lib/ui/Card.boink", .root = "src/lib", .key = "ui/Card", .entry = "main.roc" },
        // No import can name `my-x`, and `repo` has a .git and no app, so the root is the file's directory.
        .{ .file = "src/my-x/lib/A.boink", .root = "src/my-x/lib", .key = "A" },
        .{ .file = "repo/lib/B.boink", .root = "repo/lib", .key = "B" },
    };
    for (rows) |r| {
        errdefer std.debug.print("in the row `{s}`\n", .{r.file});
        const got = try placeOf(a, testing.io, try std.fs.path.join(a, &.{ root, r.file }), r.text);
        try testing.expectEqualStrings(try std.fs.path.join(a, &.{ root, r.root }), got.root);
        try testing.expectEqualStrings(r.key, got.key);
        try testing.expectEqualStrings(r.entry, got.entry);
    }
    const app = try std.fs.path.join(a, &.{ root, "src/app.roc" });
    const card = (try placeIn(a, testing.io, app, try std.fs.path.join(a, &.{ root, "src/lib/ui/Card.boink" }))).?;
    try testing.expectEqualStrings("lib/ui/Card", card.key);
    for ([_][]const u8{ "src/my-x/lib/A.boink", "repo/lib/B.boink" }) |f| try testing.expectEqual(null, try placeIn(a, testing.io, app, try std.fs.path.join(a, &.{ root, f })));
}

test "reachesTemplate: through a module, and not a template that no module imports" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const a = arena.allocator();
    const root = try testFiles(a, &tmp, &.{
        .{ "app.roc", "import /lib/Mid\n" },     .{ "lib/Mid.roc", "import ./ui/Card\n" }, .{ "lib/ui/Card.boink", "<p></p>" },
        .{ "other.roc", "import /lib/Alone\n" }, .{ "lib/Alone.roc", "" },
    });
    try testing.expect(try reachesTemplate(a, testing.io, try std.fs.path.join(a, &.{ root, "app.roc" })));
    try testing.expect(!try reachesTemplate(a, testing.io, try std.fs.path.join(a, &.{ root, "other.roc" })));
    try testing.expect(!try reachesTemplate(a, testing.io, try std.fs.path.join(a, &.{ root, "none.roc" })));
}

fn testWatchLines(a: Allocator, root: []const u8, entry: []const u8, package: bool) ![]const u8 {
    var t: Tree = .{ .a = a, .io = testing.io, .root = root };
    const path = try t.pathOf(entry, "");
    const src = try Io.Dir.cwd().readFileAlloc(testing.io, path, a, .limited(1 << 16));
    const x = try t.follow(&.{.{ .key = std.fs.path.stem(entry), .kind = .roc, .path = path, .src = src }});
    var out: std.ArrayList([]const u8) = .empty;
    try watchLines(&t, x, package, &out);
    // `ROOT` for the temporary directory.
    const text = try std.mem.join(a, "\n", out.items);
    return std.mem.replaceOwned(u8, a, text, root, "ROOT");
}

test "watchLines: templates, modules, `.js`, file imports and missing modules below the root" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const a = arena.allocator();
    const root = try testFiles(a, &tmp, &.{
        .{ "app.roc", "import /lib/Card\nimport /lib/Gone\nimport /lib/Chart\nimport Beside\n" },
        .{ "lib/Card.boink", "<script lang=\"roc\">\nimport ./Fmt\nimport \"my data.txt\" as d : Str\n</script>\n\n<p></p>\n" },
        .{ "lib/Fmt.roc", "import \"../top.txt\" as t : Str\n" },
        .{ "lib/Chart.js", "" },
        .{ "Beside.roc", "" },
    });
    const got = try testWatchLines(a, root, "app.roc", false);
    try testing.expectEqualStrings(
        \\code ROOT/lib/Chart.js
        \\template lib/Card.boink
        \\code ROOT/lib/my data.txt
        \\code ROOT/lib/Card.css
        \\code ROOT/lib/Fmt.roc
        \\code ROOT/lib/../top.txt
        \\code ROOT/lib/Gone.boink
        \\code ROOT/lib/Gone.roc
        \\code ROOT/lib/Gone.js
        \\code ROOT/lib/Gone.ts
    , got);
}

test "watchLines: each file of a package, its template as code" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const a = arena.allocator();
    const root = try testFiles(a, &tmp, &.{
        .{ "main.roc", "import inner/Row\n" },
        .{ "inner/Row.boink", "<p></p>" },
    });
    const got = try testWatchLines(a, root, "main.roc", true);
    try testing.expectEqualStrings("code ROOT/main.roc\ncode ROOT/inner/Row.boink\ncode ROOT/inner/Row.css", got);
}
