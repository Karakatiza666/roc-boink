//! The files of npm packages that an app names by their path (docs/TEMPLATES_DESIGN.md "Files of npm
//! packages"): `src="node_modules/<package>/sun.svg"` in a template, in `www/index.html` or in a stylesheet.
//! boink copies such a file to `_boink/sun.<hash>.svg` of the site and writes its URL in place of the path.
//!
//! | Part    | What it does                                                                               |
//! |---------|--------------------------------------------------------------------------------------------|
//! | `Store` | finds and reads the files, and holds what the site gets                                    |
//! | `lower` | the attributes of a template, before the generator reads them                              |
//! | `html`  | the attributes of `www/index.html`                                                         |
//! | `css`   | `url()` and `@import` in a stylesheet of `www/`, or of a package that ships                 |
//!
//! The rule: a relative path with a part `node_modules` names a file on disk, from the directory of the file
//! that has the path. plugin_path.zig (`packageFile`) says which files boink opens. boink never lists
//! `node_modules/`, except the one directory of a missing file, for a name that is near.
//!
//! | Message     | When                                                                      |
//! |-------------|---------------------------------------------------------------------------|
//! | NPM FILE    | the package or the file is not there                                      |
//! | NPM PATH    | the path is no file of a package, or it is not whole in one string        |
//! | NPM MISSING | the editor: the package is not in `.boink/node_modules/` (a warning)      |
//! | NPM REMOTE  | a stylesheet of a package loads a file from another host (a warning)       |

const std = @import("std");
const lex = @import("lex.zig");
const parse = @import("parse.zig");
const diagm = @import("diag.zig");
const schemam = @import("schema.zig");
const gen = @import("gen.zig");
const sitem = @import("site.zig");
const bundlem = @import("bundle.zig");
const plugin_pathm = @import("plugin_path.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const E = error{ Reported, OutOfMemory };
const eql = std.mem.eql;
const cat = bundlem.cat;

/// The part of a path that makes it a path of a package.
const part = "node_modules";

/// Whether `text` can name a file of a package. Without it no text changes.
pub fn mayName(text: []const u8) bool {
    return std.mem.indexOf(u8, text, part) != null;
}

pub const Mode = enum {
    /// The URL of a file in `_boink/`.
    site,
    /// A `data:` URL (`Web.single`).
    single,
    /// Only the messages (the language server): boink reads no file and changes no text.
    look,
};

/// A file that the app names, or a stylesheet of a package.
pub const File = struct {
    /// From the app directory, with no `.` and `..`.
    path: []const u8,
    /// `sun.3fa9c12e.svg`, or "" for a file that is not there.
    name: []const u8 = "",
    data: []const u8 = "",
    /// The directory of its package (`plugin_path.PackageFile`).
    package: []const u8 = "",
};

const Fault = struct { title: []const u8, text: []const u8 };
const no_file = "NPM FILE";
const no_path = "NPM PATH";
/// In the editor, which installs nothing.
const not_yet = "NPM MISSING";

/// boink reads a named file whole.
const max_size: u64 = 256 << 20;

pub const Store = struct {
    a: Allocator,
    io: Io,
    app_dir: []const u8,
    mode: Mode,
    /// Each file one time. A file that is not there is here too: `boink dev` waits for it.
    files: std.ArrayList(File) = .empty,
    /// The stylesheets that boink is reading, to find one that imports itself.
    open: std.ArrayList([]const u8) = .empty,
    /// The messages about stylesheets and `www/index.html`, and how many are errors.
    out: std.ArrayList(u8) = .empty,
    errors: u32 = 0,

    pub const Messages = struct { text: []const u8, errors: u32 };

    /// The messages since the last call.
    pub fn take(s: *Store) Messages {
        defer {
            s.out = .empty;
            s.errors = 0;
        }
        return .{ .text = s.out.items, .errors = s.errors };
    }

    /// The directories of the packages with a file in the site, added to `packages`.
    pub fn packages(s: *const Store, first: []const []const u8) ![]const []const u8 {
        var all: bundlem.Names = .{};
        for (first) |p| try all.add(s.a, p);
        for (s.files.items) |f| if (f.name.len > 0) try all.add(s.a, f.package);
        return all.sorted();
    }

    const Taken = union(enum) { file: File, again, bad: Fault };

    /// Read the file `path` (from the app directory). `shown`: the path as the user wrote it.
    fn takeFile(s: *Store, path: []const u8, shown: []const u8) error{OutOfMemory}!Taken {
        for (s.open.items) |p| if (eql(u8, p, path)) return .again;
        for (s.files.items) |f| if (f.name.len > 0 and eql(u8, f.path, path)) return .{ .file = f };
        const found = plugin_pathm.packageFile(s.a, s.io, s.app_dir, path) catch return error.OutOfMemory;
        const ok = switch (found) {
            .ok => |x| x,
            .refused => |why| return s.bad(no_path, &.{ "`", shown, "` ", why, "." }),
            .no_package => |dir| {
                try s.missing(path);
                const name = plugin_pathm.packageName(dir[std.mem.lastIndexOf(u8, dir, part ++ "/").? + part.len + 1 ..]);
                if (s.mode == .look and dir[0] == '.') return s.bad(not_yet, &.{ "The package `", name, "` is not here yet. Run `boink check`." });
                return s.bad(no_file, &.{try bundlem.notInstalled(s.a, s.io, s.app_dir, name, dir[0] == '.')});
            },
            .no_file => |dir| {
                try s.missing(path);
                return .{ .bad = .{ .title = no_file, .text = try s.noFile(path, dir) } };
            },
        };
        const st = Io.Dir.cwd().statFile(s.io, ok.path, .{}) catch return s.bad(no_file, &.{ "boink cannot read `", shown, "`." });
        if (st.kind != .file) return s.bad(no_path, &.{ "`", shown, "` is no file. ", whole_path });
        if (st.size > max_size) return s.bad(no_file, &.{ "`", shown, "` is larger than 256 MiB." });
        if (s.mode == .look) return .{ .file = .{ .path = path, .name = "-", .package = ok.package } };
        var data: []const u8 = Io.Dir.cwd().readFileAlloc(s.io, ok.path, s.a, .limited(max_size + 1)) catch return s.bad(no_file, &.{ "boink cannot read `", shown, "`." });
        if (isCss(path)) {
            try s.open.append(s.a, path);
            data = try s.css(path, data, "", plugin_pathm.packageOf(path).?);
            _ = s.open.pop();
        }
        const f: File = .{ .path = path, .name = try nameOf(s.a, path, data), .data = data, .package = ok.package };
        try s.files.append(s.a, f);
        return .{ .file = f };
    }

    /// Take the file `path`, which an earlier build named `name`. False when its bytes have changed.
    pub fn again(s: *Store, path: []const u8, name: []const u8) !bool {
        const f = try s.takeFile(path, path);
        return f == .file and eql(u8, f.file.name, name);
    }

    fn missing(s: *Store, path: []const u8) !void {
        for (s.files.items) |f| if (eql(u8, f.path, path)) return;
        try s.files.append(s.a, .{ .path = path });
    }

    /// The message for the missing file `path`. `dir`: the real directory that would have it.
    fn noFile(s: *Store, path: []const u8, dir: ?[]const u8) ![]const u8 {
        const package = plugin_pathm.packageOf(path).?;
        const rest = path[package.len + 1 ..];
        var near: []const u8 = "";
        if (dir) |d| {
            var names: std.ArrayList([]const u8) = .empty;
            var x = Io.Dir.cwd().openDir(s.io, d, .{ .iterate = true }) catch return s.noFile(path, null);
            defer x.close(s.io);
            var it = x.iterate();
            while (it.next(s.io) catch null) |e| if (e.name[0] != '.') try names.append(s.a, try s.a.dupe(u8, e.name));
            near = try gen.didYouMean(s.a, names.items, std.fs.path.basenamePosix(path), "", "");
        }
        return cat(s.a, &.{ "The package `", plugin_pathm.packageName(package[std.mem.lastIndexOf(u8, package, part ++ "/").? + part.len + 1 ..]), "` has no file `", rest, "`.", near });
    }

    /// The URL of `f` for a text whose URLs of `_boink/` start with `prefix`. `tail`: the `?query` and
    /// `#fragment` of the reference.
    fn url(s: *Store, f: File, prefix: []const u8, tail: []const u8) ![]const u8 {
        if (s.mode == .site) return cat(s.a, &.{ prefix, f.name, tail });
        // A query would be a part of the data.
        const fragment = tail[find(tail, 0, "#")..];
        return cat(s.a, &.{ try sitem.dataUrl(s.a, .{ .path = f.path, .data = f.data }), fragment });
    }

    fn bad(s: *Store, title: []const u8, parts: []const []const u8) !Taken {
        return .{ .bad = .{ .title = title, .text = try cat(s.a, parts) } };
    }

    fn tell(s: *Store, file: []const u8, src: []const u8, at: usize, warning: bool, f: Fault) !void {
        var d: diagm.Diag = .{ .gpa = s.a, .file = file, .src = src };
        if (warning) try d.warn(at, f.title, "{s}", .{f.text}) else {
            if (d.report(at, f.title, "{s}", .{f.text}) == error.OutOfMemory) return error.OutOfMemory;
            s.errors += 1;
        }
        try s.out.appendSlice(s.a, d.out.items);
    }

    /// The stylesheet `text` with the URLs of the files that it names. `file`: its path from the app
    /// directory. `prefix`: from the stylesheet to `_boink/`. `package`: the directory of its package,
    /// null for a stylesheet of `www/`, where only a path with `node_modules` changes.
    pub fn css(s: *Store, file: []const u8, text: []const u8, prefix: []const u8, package: ?[]const u8) error{OutOfMemory}![]const u8 {
        var out: Splice = .{ .a = s.a, .text = text };
        var refs: CssRefs = .{ .text = text };
        while (refs.next()) |r| {
            const raw = try unescape(s.a, text[r.start..r.end]);
            const new = try s.cssUrl(file, text, r.start, raw, prefix, package) orelse continue;
            try out.put(r.from, r.to, try quoted(s.a, new));
        }
        return out.done();
    }

    /// The URL for the reference `raw` at `at` of a stylesheet. Null: the reference stays.
    fn cssUrl(s: *Store, file: []const u8, text: []const u8, at: usize, raw: []const u8, prefix: []const u8, package: ?[]const u8) !?[]const u8 {
        const r = try Ref.of(s.a, raw);
        if (package != null and isRemote(raw)) {
            const where = try cat(s.a, &.{ "`", file, "` loads `", raw, "` from another host. The browser of each reader asks that host." });
            try s.tell(file, text, at, true, .{ .title = "NPM REMOTE", .text = where });
            return null;
        }
        if (!r.relative or r.path.len == 0 or (package == null and !r.names_package)) return null;
        const path = try joined(s.a, std.fs.path.dirnamePosix(file) orelse "", r.path);
        const taken: Store.Taken = if (package != null and !eql(u8, plugin_pathm.packageOf(path) orelse "", package.?))
            try s.bad(no_path, &.{ "`", raw, "` leaves the package of this stylesheet, and boink ships only files of the same package for it." })
        else
            try s.takeFile(path, raw);
        switch (taken) {
            .again => return empty_css,
            .file => |f| return try s.url(f, prefix, try cssTail(s.a, r.tail)),
            .bad => |f| {
                // Nobody but the author of the package can correct its stylesheet, and a browser goes on
                // without the file.
                try s.tell(file, text, at, package != null and f.title.ptr == no_file.ptr, f);
                return null;
            },
        }
    }
};

const whole_path = "boink finds a file only when its whole path is in one string, not when the path is put together at run time.";
const empty_css = "data:text/css,";

/// The name in `_boink/` of a file with the bytes `data`. It has only letters, digits, `.`, `_` and `-`, so it
/// is the same in a URL, in a Roc string and on each file system.
fn nameOf(a: Allocator, path: []const u8, data: []const u8) ![]const u8 {
    const ext = std.fs.path.extension(path);
    const stem = std.fs.path.stem(path);
    const name = try a.dupe(u8, try cat(a, &.{ stem[0..@min(stem.len, 100)], ".", try sitem.hash8(a, data), ext[0..@min(ext.len, 20)] }));
    for (name) |*c| if (!std.ascii.isAlphanumeric(c.*) and find("._-", 0, &.{c.*}) == 3) {
        c.* = '_';
    };
    // Some hosts do not serve a file whose name starts with a dot.
    if (name[0] == '.') name[0] = '_';
    return name;
}

/// Whether `name` looks like one of `nameOf`: a part after a dot is 8 hex digits.
pub fn isName(name: []const u8) bool {
    var parts = std.mem.splitScalar(u8, name, '.');
    _ = parts.first();
    while (parts.next()) |x| {
        for (x) |c| {
            if (!std.ascii.isHex(c)) break;
        } else if (x.len == 8) return true;
    }
    return false;
}

/// `text` with new text in some places, given in their order.
const Splice = struct {
    a: Allocator,
    text: []const u8,
    out: std.ArrayList(u8) = .empty,
    from: usize = 0,

    fn put(x: *Splice, start: usize, end: usize, new: []const u8) !void {
        try x.out.appendSlice(x.a, x.text[x.from..start]);
        try x.out.appendSlice(x.a, new);
        x.from = end;
    }

    fn done(x: *Splice) ![]const u8 {
        if (x.from == 0) return x.text;
        try x.out.appendSlice(x.a, x.text[x.from..]);
        return x.out.items;
    }
};

fn quoted(a: Allocator, text: []const u8) ![]const u8 {
    return cat(a, &.{ "\"", text, "\"" });
}

fn isCss(path: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(path, ".css");
}

fn isRemote(ref: []const u8) bool {
    return std.mem.startsWith(u8, ref, "//") or std.ascii.startsWithIgnoreCase(ref, "http:") or std.ascii.startsWithIgnoreCase(ref, "https:");
}

fn joined(a: Allocator, dir: []const u8, path: []const u8) ![]const u8 {
    if (dir.len == 0) return std.fs.path.resolvePosix(a, &.{path});
    return std.fs.path.resolvePosix(a, &.{ dir, path });
}

/// A URL reference as a path on disk.
const Ref = struct {
    /// Without percent codes.
    path: []const u8,
    tail: []const u8,
    relative: bool,
    names_package: bool,

    fn of(a: Allocator, ref: []const u8) !Ref {
        const cut = find(ref, 0, "?#");
        const path = std.Uri.percentDecodeInPlace(try a.dupe(u8, ref[0..cut]));
        const slash = find(path, 0, "/");
        const relative = slash > 0 and find(path, 0, ":") >= slash or path.len == 0;
        var parts = std.mem.tokenizeAny(u8, path, "/\\");
        const named = while (parts.next()) |p| {
            if (eql(u8, p, part)) break true;
        } else false;
        return .{ .path = path, .tail = ref[cut..], .relative = relative, .names_package = relative and named };
    }
};

/// `a\ b` as `a b`. A code of hex digits stays, and no path can have its `\`.
fn unescape(a: Allocator, text: []const u8) ![]const u8 {
    if (find(text, 0, "\\") == text.len) return text;
    var out: std.ArrayList(u8) = .empty;
    for (text, 0..) |c, i| if (c != '\\' or i + 1 == text.len or std.ascii.isHex(text[i + 1])) try out.append(a, c);
    return out.items;
}

/// The tail `text` of a reference (after `unescape`) for a CSS string between `"`. A `\` before a hex digit is
/// a code that the string can have too.
fn cssTail(a: Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text, 0..) |c, i| try out.appendSlice(a, switch (c) {
        '"' => "%22",
        '\n', '\r', 0x0c => "%0A",
        '\\' => if (i + 1 < text.len and std.ascii.isHex(text[i + 1])) "\\" else "%5C",
        else => text[i..][0..1],
    });
    return out.items;
}

/// The references of a stylesheet: each `url(x)`, and `@import "x"`.
const CssRefs = struct {
    text: []const u8,
    at: usize = 0,

    /// `start..end` is the reference. A string in quotes can replace `from..to`.
    const At = struct { start: usize, end: usize, from: usize, to: usize };

    fn next(r: *CssRefs) ?At {
        const t = r.text;
        while (r.at < t.len) {
            const i = r.at;
            switch (t[i]) {
                '/' => r.at = if (std.mem.startsWith(u8, t[i..], "/*")) after(t, i + 2, "*/") else i + 1,
                '"', '\'' => r.at = stringEnd(t, i),
                '\\' => r.at = i + 2,
                '@' => {
                    if (isWordAt(t, i + 1, "namespace")) {
                        // Its URL is a name.
                        r.at = after(t, i, ";");
                    } else if (isWordAt(t, i + 1, "import")) {
                        const q = skipSpace(t, i + 1 + "import".len);
                        r.at = q;
                        if (q < t.len and (t[q] == '"' or t[q] == '\'')) {
                            r.at = stringEnd(t, q);
                            return .{ .start = q + 1, .end = @max(q + 1, r.at -| 1), .from = q, .to = r.at };
                        }
                    } else r.at = i + 1;
                },
                'u', 'U' => {
                    if (!std.ascii.startsWithIgnoreCase(t[i..], "url(") or (i > 0 and isIdent(t[i - 1]))) {
                        r.at = i + 1;
                        continue;
                    }
                    const start = skipSpace(t, i + 4);
                    if (start >= t.len) break;
                    if (t[start] == '"' or t[start] == '\'') {
                        r.at = stringEnd(t, start);
                        return .{ .start = start + 1, .end = @max(start + 1, r.at -| 1), .from = start, .to = r.at };
                    }
                    var end = start;
                    while (end < t.len and t[end] != ')') end += if (t[end] == '\\') 2 else 1;
                    end = @min(end, t.len);
                    r.at = end;
                    const stop = trimmed(t, start, end, spaces);
                    return .{ .start = start, .end = stop, .from = start, .to = stop };
                },
                else => r.at = i + 1,
            }
        }
        r.at = t.len;
        return null;
    }

    fn isIdent(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80;
    }

    fn isWordAt(t: []const u8, at: usize, word: []const u8) bool {
        return std.ascii.startsWithIgnoreCase(t[at..], word) and (at + word.len == t.len or !isIdent(t[at + word.len]));
    }

    fn stringEnd(t: []const u8, open: usize) usize {
        var i = open + 1;
        while (i < t.len and t[i] != t[open] and t[i] != '\n') i += if (t[i] == '\\') 2 else 1;
        return @min(i + 1, t.len);
    }

    fn skipSpace(t: []const u8, at: usize) usize {
        var i = at;
        while (i < t.len) {
            if (std.ascii.isWhitespace(t[i])) i += 1 else if (std.mem.startsWith(u8, t[i..], "/*")) i = after(t, i + 2, "*/") else break;
        }
        return i;
    }
};

const spaces = " \t\r\n\x0c";

/// The first place from `at` with one of `set`, else the end. (`std.mem.indexOfAny` is a new function for
/// each type of `set`.)
fn find(text: []const u8, at: usize, set: []const u8) usize {
    var i = at;
    while (i < text.len) : (i += 1) for (set) |c| if (text[i] == c) return i;
    return text.len;
}

/// The first place from `at` with none of `set`, else the end.
fn skip(text: []const u8, at: usize, set: []const u8) usize {
    var i = at;
    while (i < text.len and find(set, 0, text[i..][0..1]) < set.len) i += 1;
    return i;
}

/// The end of `text[start..end]` without the bytes of `set` at its end.
fn trimmed(text: []const u8, start: usize, end: usize, set: []const u8) usize {
    var i = end;
    while (i > start and find(set, 0, text[i - 1 ..][0..1]) < set.len) i -= 1;
    return i;
}

/// The place after the next `word` of `t`.
fn after(t: []const u8, at: usize, word: []const u8) usize {
    return (std.mem.indexOfPos(u8, t, at, word) orelse return t.len) + word.len;
}

// ---- the attributes ----

/// The attributes with URLs. `srcset` is a list.
fn isUrlAttr(name: []const u8) bool {
    for ([_][]const u8{ "src", "href", "poster", "srcset" }) |x| if (std.ascii.eqlIgnoreCase(x, name)) return true;
    return false;
}

/// Where the paths of a text start, and where the URLs of `_boink/` start for it.
const Base = struct {
    /// The directory of the file, from the app directory.
    dir: []const u8,
    prefix: []const u8,
    /// `Web.single`: a stylesheet named by a `<link>` of `www/index.html` keeps its URL, because site.zig puts
    /// its text into a `<style>`.
    sheet: bool = false,
};

const Changed = union(enum) { same, text: []const u8, bad: Fault };

/// The value `text` of an attribute with the URLs of the files that it names.
fn attrText(s: *Store, base: Base, text: []const u8, list: bool) error{OutOfMemory}!Changed {
    var out: Splice = .{ .a = s.a, .text = text };
    var at: usize = 0;
    while (true) {
        at = skip(text, at, if (list) spaces ++ "," else spaces);
        if (at == text.len) break;
        const end = if (list) find(text, at, spaces) else text.len;
        const ref = text[at..trimmed(text, at, end, if (list) "," else spaces)];
        const r = try Ref.of(s.a, ref);
        if (r.names_package) switch (try s.takeFile(try joined(s.a, base.dir, r.path), ref)) {
            .bad => |f| return .{ .bad = f },
            .file => |f| if (s.mode != .look) {
                try out.put(at, at + ref.len, if (base.sheet and isCss(f.path)) try cat(s.a, &.{ base.prefix, f.name }) else try s.url(f, base.prefix, r.tail));
            },
            .again => unreachable,
        };
        if (!list) break;
        // After a URL comes its size, up to the next comma.
        at = if (ref.len < end - at) end else find(text, end, ",");
    }
    return if (out.from == 0) .same else .{ .text = try out.done() };
}

/// `text` as the value of an attribute between `"`.
fn escaped(a: Allocator, text: []const u8) ![]const u8 {
    return sitem.replaceAll(a, try sitem.replaceAll(a, text, "&", "&amp;"), "\"", "&quot;");
}

/// `www/index.html` with the URLs of the files that it names. `file`: its path in messages.
pub fn html(s: *Store, file: []const u8, text: []const u8, prefix: []const u8) error{OutOfMemory}![]const u8 {
    var out: Splice = .{ .a = s.a, .text = text };
    var i: usize = 0;
    while (true) {
        const open = find(text, i, "<");
        if (open == text.len) break;
        if (std.mem.startsWith(u8, text[open..], "<!--")) {
            i = after(text, open + 4, "-->");
            continue;
        }
        i = open + 1;
        while (i < text.len and std.ascii.isAlphanumeric(text[i])) i += 1;
        const tag = text[open + 1 .. i];
        if (tag.len == 0) continue;
        while (nextAttr(text, &i)) |x| {
            if (!isUrlAttr(text[x.name.start..x.name.end])) continue;
            const value = try gen.decode(s.a, text[x.value.start..x.value.end]);
            const base: Base = .{ .dir = "www", .prefix = prefix, .sheet = s.mode == .single and std.ascii.eqlIgnoreCase(tag, "link") };
            switch (try attrText(s, base, value, std.ascii.endsWithIgnoreCase(text[x.name.start..x.name.end], "srcset"))) {
                .same => {},
                .bad => |f| try s.tell(file, text, x.value.start, false, f),
                .text => |new| try out.put(x.from, x.to, try quoted(s.a, try escaped(s.a, new))),
            }
        }
        // The text of these elements has no tags.
        for ([_][]const u8{ "script", "style", "textarea", "title" }) |raw| if (std.ascii.eqlIgnoreCase(tag, raw)) {
            i = std.ascii.findIgnoreCasePos(text, i, try cat(s.a, &.{ "</", raw })) orelse text.len;
        };
    }
    return out.done();
}

/// `from..to` is the value with its quotes.
const HtmlAttr = struct { name: parse.Span, value: parse.Span, from: usize, to: usize };

/// The next attribute with a value of the tag at `i`; null at the end of the tag.
fn nextAttr(text: []const u8, i: *usize) ?HtmlAttr {
    while (true) {
        i.* = skip(text, i.*, spaces ++ "/");
        if (i.* == text.len) return null;
        if (text[i.*] == '>') {
            i.* += 1;
            return null;
        }
        const name = i.*;
        // A `=` at the start is a part of the name.
        const name_end = find(text, name + 1, spaces ++ "/>=");
        i.* = name_end;
        const eq = skip(text, name_end, spaces);
        if (eq == text.len or text[eq] != '=') continue;
        const from = skip(text, eq + 1, spaces);
        if (from == text.len) {
            i.* = from;
            return null;
        }
        const in_quotes = text[from] == '"' or text[from] == '\'';
        const start = if (in_quotes) from + 1 else from;
        const end = find(text, start, if (in_quotes) text[from..start] else spaces ++ ">");
        i.* = if (in_quotes) @min(end + 1, text.len) else end;
        return .{
            .name = .{ .start = @intCast(name), .end = @intCast(name_end) },
            .value = .{ .start = @intCast(start), .end = @intCast(end) },
            .from = from,
            .to = i.*,
        };
    }
}

// ---- the template ----

/// What a template needs to name files of packages.
pub const Files = struct {
    store: *Store,
    /// The directory of the template, or of the file that a plugin made it from, from the app directory.
    dir: []const u8,
    /// Where the URLs of `_boink/` start: `/docs/_boink/`.
    prefix: []const u8,
    /// The template is of a package with templates.
    package: bool = false,
};

pub const In = struct {
    a: Allocator,
    diag: *diagm.Diag,
    src: []const u8,
    file: *parse.File,
    files: Files,
    schema: *const schemam.Schema,
};

/// The attributes `src`, `href`, `poster` and `srcset` of the template with the URLs of the files that they
/// name. Gives the text with the new values in its tail (loads.zig).
pub fn lower(in: In) E![]const u8 {
    if (!mayName(in.src)) return in.src;
    var p: P = .{ .in = in, .a = in.a, .out = .empty };
    try p.out.appendSlice(in.a, in.src);
    const first = in.diag.tail.items.len == 0;
    if (first) in.diag.tail_at = @intCast(in.src.len);
    try p.nodes(in.file.nodes);
    if (first and in.diag.tail.items.len == 0) in.diag.tail_at = std.math.maxInt(u32);
    return if (p.out.items.len == in.src.len) in.src else p.out.items;
}

const P = struct {
    in: In,
    a: Allocator,
    out: std.ArrayList(u8),

    fn text(p: *P, s: parse.Span) []const u8 {
        return p.out.items[s.start..s.end];
    }

    fn end(p: *P) u32 {
        return @intCast(p.out.items.len);
    }

    fn nodes(p: *P, ns: []parse.Node) E!void {
        for (ns) |*n| switch (n.*) {
            .element => |*el| {
                for (el.attrs) |*x| if (x.form == .plain and isUrlAttr(p.text(x.arg))) try p.attr(x);
                try p.nodes(el.kids);
            },
            .if_ => |*x| {
                for (x.arms) |arm| try p.nodes(arm.body);
                if (x.else_) |b| try p.nodes(b);
            },
            .each => |*x| {
                try p.nodes(x.body);
                if (x.else_) |b| try p.nodes(b);
            },
            .key => |*x| try p.nodes(x.body),
            .snippet => |*x| try p.nodes(x.body),
            .render => |*x| if (x.fallback) |b| try p.nodes(b),
            .match_ => |*x| for (x.cases) |c| try p.nodes(c.body),
            .await_ => |*x| {
                try p.nodes(x.pending);
                if (x.then_) |c| try p.nodes(c.body);
                if (x.catch_) |c| try p.nodes(c.body);
            },
            .text, .expr, .const_ => {},
        };
    }

    fn attr(p: *P, x: *parse.Attr) E!void {
        const list = eql(u8, p.text(x.arg), "srcset");
        switch (x.value) {
            .none => {},
            .text => |t| {
                const new = try p.changed(t.start, try gen.decode(p.a, p.text(t)), list) orelse return;
                const start = p.end();
                try p.in.diag.addTail(&p.out, t.start, try escaped(p.a, new));
                x.value = .{ .text = .{ .start = start, .end = p.end() } };
                try p.out.append(p.a, '\n');
            },
            .expr => |e| if (try p.expr(e, list)) |new| {
                x.value = .{ .expr = new };
            },
            .mixed => |parts| for (parts) |y| switch (y) {
                .text => |t| if ((try Ref.of(p.a, p.text(t))).names_package) return p.apart(t.start),
                .expr => |e| for (e.toks) |t| if (t.kind == .str and try p.literal(t) != null) return p.apart(t.start),
            },
        }
    }

    fn apart(p: *P, at: u32) E {
        return p.fail(at, no_path, whole_path);
    }

    fn fail(p: *P, at: u32, title: []const u8, why: []const u8) E {
        return p.in.diag.report(at, title, "{s}", .{why});
    }

    /// The text of the string token `t` when it names a file of a package.
    fn literal(p: *P, t: lex.Tok) E!?[]const u8 {
        const raw = std.mem.trim(u8, p.out.items[t.start..t.end], "\"\\");
        var words = std.mem.tokenizeAny(u8, raw, " ,\t");
        while (words.next()) |w| if ((try Ref.of(p.a, w)).names_package) return raw;
        return null;
    }

    /// The value `value` with the URLs; null when it stays.
    fn changed(p: *P, at: u32, value: []const u8, list: bool) E!?[]const u8 {
        const r = try Ref.of(p.a, value);
        if (!r.names_package and !list) return null;
        if (!mayName(value)) return null;
        if (p.in.files.package) return p.fail(at, no_path, "This template is of a package with templates, and boink puts only the files that the app names into a site. Give the URL to the component as a prop.");
        if (p.in.schema != &schemam.html and !eql(u8, p.in.schema.name, schemam.html.name)) return p.fail(at, no_path, "Only a site has the files of npm packages. On this platform, import the file in the `<script>`: `import \"node_modules/...\" as picture : List(U8)`.");
        return switch (try attrText(p.in.files.store, .{ .dir = p.in.files.dir, .prefix = p.in.files.prefix }, value, list)) {
            .same => null,
            .bad => |f| if (f.title.ptr == not_yet.ptr) {
                try p.in.diag.warn(at, f.title, "{s}", .{f.text});
                return null;
            } else p.fail(at, f.title, f.text),
            .text => |new| new,
        };
    }

    /// The expression `e` with new string literals; null when it stays.
    fn expr(p: *P, e: parse.Expr, list: bool) E!?parse.Expr {
        var from = e.span.start;
        var start: ?u32 = null;
        for (e.toks) |t| {
            if (t.kind != .str) continue;
            if (try p.literal(t) == null) continue;
            const s = p.out.items[t.start..t.end];
            // A piece beside a `${...}`, or a line of a multiline string.
            if (s.len < 2 or s[0] != '"' or s[s.len - 1] != '"') return p.apart(t.start);
            const new = try p.changed(t.start, s[1 .. s.len - 1], list) orelse continue;
            if (start == null) start = p.end();
            try p.in.diag.copyTail(&p.out, from, t.start);
            try p.in.diag.addTail(&p.out, t.start, try quoted(p.a, new));
            from = t.end;
        }
        const s = start orelse return null;
        try p.in.diag.copyTail(&p.out, from, e.span.end);
        const stop = p.end();
        var why_at: u32 = 0;
        const toks = lex.lexAll(p.a, p.out.items, s, stop, &why_at) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return p.apart(e.span.start),
        };
        try p.out.append(p.a, '\n');
        return .{ .span = .{ .start = s, .end = stop }, .toks = toks };
    }
};

const TestTree = plugin_pathm.TestTree;

fn testStore(a: Allocator, app: []const u8, mode: Mode) Store {
    return .{ .a = a, .io = std.testing.io, .app_dir = app, .mode = mode };
}

/// The title of the first message of `text`, "" for none.
fn titleIn(text: []const u8) []const u8 {
    for ([_][]const u8{ no_file, no_path, "NPM REMOTE" }) |t| if (std.mem.indexOf(u8, text, t) != null) return t;
    return "";
}

test "the references of a stylesheet" {
    const cases = [_]struct { []const u8, []const []const u8 }{
        .{ "", &.{} },
        .{ "a { background: url(a.png) url( \"b.png\" ) URL('c d.png') }", &.{ "a.png", "b.png", "c d.png" } },
        .{ "@import \"a.css\"; @import url(b.css) print; @IMPORT /* x */ 'c.css';", &.{ "a.css", "b.css", "c.css" } },
        .{ "/* url(a.png) */ b::after { content: \"url(b.png)\"; } @namespace url(c);", &.{} },
        .{ "a { x: my-url(a.png) } @important \"b.css\"; @import-x \"c.css\";", &.{} },
        .{ "a { background: url(a\\)b.png) } b { background: url() url(\"\") }", &.{ "a\\)b.png", "", "" } },
        .{ "a { content: \"\\\"url(a.png)\" }", &.{} },
        // Not complete: no crash, and nothing after the end.
        .{ "a { background: url(", &.{} },
        .{ "a { background: url(\"a.png", &.{"a.pn"} },
        .{ "a { background: url(a.png", &.{"a.png"} },
        .{ "/* url(a.png)", &.{} },
        .{ "@import", &.{} },
        .{ "@import \"", &.{""} },
        .{ "\\", &.{} },
    };
    for (cases) |c| {
        var refs: CssRefs = .{ .text = c[0] };
        for (c[1]) |want| {
            const r = refs.next() orelse {
                std.debug.print("no `{s}` in {s}\n", .{ want, c[0] });
                return error.TestUnexpectedResult;
            };
            try std.testing.expectEqualStrings(want, c[0][r.start..r.end]);
        }
        std.testing.expect(refs.next() == null) catch |e| {
            std.debug.print("one more in {s}\n", .{c[0]});
            return e;
        };
    }
}

test "the name of a file in _boink/" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const hash = try sitem.hash8(a, "x");
    for ([_][3][]const u8{
        .{ "node_modules/a/sun.svg", "sun.", ".svg" },
        .{ "node_modules/a/sun 2x é.svg", "sun_2x___.", ".svg" },
        .{ "node_modules/a/inter.min.css", "inter.min.", ".css" },
        .{ "node_modules/a/LICENSE", "LICENSE.", "" },
        .{ "node_modules/a/a\"b\\c.x&y", "a_b_c.", ".x_y" },
        .{ "node_modules/a/" ++ @as([200]u8, @splat('n')) ++ ".svg", @as([100]u8, @splat('n')) ++ ".", ".svg" },
    }) |c| {
        const name = try nameOf(a, c[0], "x");
        try std.testing.expectEqualStrings(try cat(a, &.{ c[1], hash, c[2] }), name);
        try std.testing.expect(isName(name));
    }
    for ([_][]const u8{ "", "boot.js", "app.wasm", "12345678", "a.1234567.svg", "a.1234567g.svg" }) |own| try std.testing.expect(!isName(own));
}

test "a path in an attribute: the file, or the message" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: TestTree = try .make(a, &.{
        "app/node_modules/icons/sun.svg",
        "app/node_modules/icons/a b.svg",
        "app/node_modules/icons/sub/x.svg",
        "app/node_modules/icons/.hidden",
        "app/node_modules/@a/b/x.svg",
        "app/node_modules/other/o.svg",
        "app/.boink/node_modules/own/x.svg",
        "app/secret.txt",
        "node_modules/hoisted/x.svg",
        "secret.txt",
    }, &.{
        .{ "app/node_modules/icons/up.svg", "../../secret.txt" },
        .{ "app/node_modules/icons/other.svg", "../other/o.svg" },
        .{ "app/node_modules/icons/out", "../../.." },
        .{ "app/node_modules/icons/own.svg", "sun.svg" },
        .{ "app/node_modules/icons/dot.svg", ".hidden" },
        .{ "app/node_modules/icons/loop", "loop" },
    });
    defer t.tmp.cleanup();
    // The start of the URL, or the title of the message, or the value itself.
    for ([_][3][]const u8{
        .{ "", "node_modules/icons/sun.svg", "/_boink/sun." },
        .{ "", "./node_modules//icons/./sun.svg", "/_boink/sun." },
        .{ "", " node_modules/icons/sun.svg ", " /_boink/sun." },
        .{ "", "node_modules/icons/a%20b.svg", "/_boink/a_b." },
        .{ "", "node_modules/icons/own.svg", "/_boink/own." },
        .{ "", "node_modules/@a/b/x.svg", "/_boink/x." },
        .{ "", ".boink/node_modules/own/x.svg", "/_boink/x." },
        .{ "routes/a", "../../node_modules/icons/sun.svg", "/_boink/sun." },
        .{ "", "no%64e_modules/icons/sun.svg", "/_boink/sun." },
        // The value of the app.
        .{ "", "sun.svg", "sun.svg" },
        .{ "", "/node_modules/icons/sun.svg", "/node_modules/icons/sun.svg" },
        .{ "", "https://x.org/node_modules/icons/sun.svg", "https://x.org/node_modules/icons/sun.svg" },
        .{ "", "//x.org/node_modules/icons/sun.svg", "//x.org/node_modules/icons/sun.svg" },
        .{ "", "data:text/plain,node_modules/x", "data:text/plain,node_modules/x" },
        .{ "", "my_node_modules/icons/sun.svg", "my_node_modules/icons/sun.svg" },
        .{ "", "a?b=node_modules/icons/sun.svg", "a?b=node_modules/icons/sun.svg" },
        .{ "", "#node_modules/icons", "#node_modules/icons" },
        // Not there.
        .{ "", "node_modules/icons/son.svg", no_file },
        .{ "", "node_modules/none/sun.svg", no_file },
        .{ "", ".boink/node_modules/none/sun.svg", no_file },
        .{ "", "node_modules/icons/sun.svg/x", no_file },
        .{ "", "node_modules/icons/loop", no_file },
        // Not of a package.
        .{ "", "node_modules", no_path },
        .{ "", "node_modules/icons", no_path },
        .{ "", "node_modules/icons/", no_path },
        .{ "", "node_modules/icons/sub", no_path },
        .{ "", "node_modules/../secret.txt", no_path },
        .{ "", "node_modules/icons/../../secret.txt", no_path },
        .{ "", "node_modules/icons/%2e%2e/%2e%2e/secret.txt", no_path },
        .{ "", "../node_modules/hoisted/x.svg", no_path },
        .{ "", "../../../../../../../node_modules/x/y", no_path },
        .{ "", "node_modules\\icons\\sun.svg", no_path },
        .{ "", "node_modules/icons%5Csun.svg", no_path },
        .{ "", "node_modules/icons/sun.svg%00", no_path },
        .{ "", "node_modules/icons/.hidden", no_path },
        .{ "", "x/node_modules/icons/sun.svg", no_path },
        // Links.
        .{ "", "node_modules/icons/up.svg", no_path },
        .{ "", "node_modules/icons/other.svg", no_path },
        .{ "", "node_modules/icons/out/secret.txt", no_path },
        .{ "", "node_modules/icons/dot.svg", no_path },
    }) |c| {
        var s = testStore(a, t.app, .site);
        const got = switch (try attrText(&s, .{ .dir = c[0], .prefix = "/_boink/" }, c[1], false)) {
            .same => c[1],
            .text => |x| x,
            .bad => |f| f.title,
        };
        std.testing.expect(std.mem.startsWith(u8, got, c[2])) catch |e| {
            std.debug.print("{s}: got {s}, want {s}\n", .{ c[1], got, c[2] });
            return e;
        };
    }
}

test "srcset, a query and a fragment, and the modes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: TestTree = try .make(a, &.{ "app/node_modules/i/a.svg", "app/node_modules/i/b.svg" }, &.{});
    defer t.tmp.cleanup();
    const site = struct {
        fn of(al: Allocator, app: []const u8, mode: Mode, text: []const u8, list: bool) ![]const u8 {
            var s = testStore(al, app, mode);
            return switch (try attrText(&s, .{ .dir = "", .prefix = "" }, text, list)) {
                .same => "same",
                .text => |x| x,
                .bad => |f| f.title,
            };
        }
    }.of;
    const x = try nameOf(a, "a.svg", "app/node_modules/i/a.svg");
    const y = try nameOf(a, "b.svg", "app/node_modules/i/b.svg");
    try std.testing.expectEqualStrings(try cat(a, &.{ x, "?v=1#dot" }), try site(a, t.app, .site, "node_modules/i/a.svg?v=1#dot", false));
    try std.testing.expectEqualStrings(try cat(a, &.{ x, " 1x, ", y, " 2x,c.svg 3x" }), try site(a, t.app, .site, "node_modules/i/a.svg 1x, node_modules/i/b.svg 2x,c.svg 3x", true));
    try std.testing.expectEqualStrings(try cat(a, &.{ x, ", ", y }), try site(a, t.app, .site, "node_modules/i/a.svg, node_modules/i/b.svg", true));
    try std.testing.expectEqualStrings(no_file, try site(a, t.app, .site, "node_modules/i/a.svg 1x, node_modules/i/c.svg 2x", true));
    try std.testing.expectEqualStrings("same", try site(a, t.app, .site, "", true));
    try std.testing.expectEqualStrings("same", try site(a, t.app, .site, " , ", true));
    const data = try site(a, t.app, .single, "node_modules/i/a.svg?v=1#dot", false);
    try std.testing.expect(std.mem.startsWith(u8, data, "data:image/svg+xml;base64,") and std.mem.endsWith(u8, data, "#dot"));
    try std.testing.expectEqualStrings("same", try site(a, t.app, .look, "node_modules/i/a.svg", false));
    try std.testing.expectEqualStrings(no_file, try site(a, t.app, .look, "node_modules/i/c.svg", false));
}

test "a file that is larger than the limit is not read" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var t: TestTree = try .make(a, &.{"app/node_modules/i/big.bin"}, &.{});
    defer t.tmp.cleanup();
    // A sparse file: it takes no space.
    const f = try t.tmp.dir.openFile(io, "app/node_modules/i/big.bin", .{ .mode = .read_write });
    try f.setLength(io, max_size + 1);
    f.close(io);
    var s = testStore(a, t.app, .site);
    const got = try s.takeFile("node_modules/i/big.bin", "big");
    try std.testing.expectEqualStrings("`big` is larger than 256 MiB.", got.bad.text);
}

test "the messages about a file that is not there" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: TestTree = try .make(a, &.{ "app/node_modules/@a/i/dist/sun.svg", "app/node_modules/@a/i/dist/moon.svg", "app/package-lock.json" }, &.{});
    defer t.tmp.cleanup();
    for ([_][2][]const u8{
        .{ "node_modules/@a/i/dist/son.svg", "The package `@a/i` has no file `dist/son.svg`. Did you mean `sun.svg`?" },
        .{ "node_modules/@a/i/dist/clouds.svg", "The package `@a/i` has no file `dist/clouds.svg`." },
        .{ "node_modules/@a/i/src/sun.svg", "The package `@a/i` has no file `src/sun.svg`." },
        .{ "node_modules/@a/j/sun.svg", "The package `@a/j` is not installed. Run `npm install @a/j` in the directory of the app." },
        .{ ".boink/node_modules/@a/j/sun.svg", "The package `@a/j` is not installed. Add it to `npm` in `Build.roc`." },
    }) |c| {
        var s = testStore(a, t.app, .site);
        try std.testing.expectEqualStrings(c[1], (try s.takeFile(c[0], c[0])).bad.text);
        // `boink dev` waits for the file.
        try std.testing.expectEqualStrings(c[0], s.files.items[0].path);
        try std.testing.expectEqualStrings("", s.files.items[0].name);
    }
}

test "a stylesheet of a package ships with its files" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var t: TestTree = try .make(a, &.{ "app/node_modules/f/a.woff2", "app/node_modules/f/css/b.svg", "app/node_modules/g/x.svg", "app/www/x.svg" }, &.{});
    defer t.tmp.cleanup();
    const css = struct {
        /// The stylesheet `css/f.css` with the text `text`: its new text, or the title of its message.
        fn of(al: Allocator, tree: *TestTree, s: *Store, text: []const u8) ![]const u8 {
            try tree.tmp.dir.writeFile(io, .{ .sub_path = "app/node_modules/f/css/f.css", .data = text });
            s.* = testStore(al, tree.app, s.mode);
            const f = try s.takeFile("node_modules/f/css/f.css", "f.css");
            const said = titleIn(s.out.items);
            return if (said.len > 0) said else f.file.data;
        }
    }.of;
    var s = testStore(a, t.app, .site);
    const font = try nameOf(a, "a.woff2", "app/node_modules/f/a.woff2");
    try std.testing.expectEqualStrings(try cat(a, &.{ "a{src:url(\"", font, "\") format('woff2')}" }), try css(a, &t, &s, "a{src:url(../a.woff2) format('woff2')}"));
    try std.testing.expectEqual(@as(usize, 2), s.files.items.len);
    // The query and the fragment stay inside the string.
    const pic = try nameOf(a, "b.svg", "app/node_modules/f/css/b.svg");
    for ([_][2][]const u8{
        .{ "url('b.svg#a\"b')", "#a%22b" },
        .{ "url(b.svg?a\\\"b#c)", "?a%22b#c" },
        .{ "url(b.svg#\\22 b)", "#\\22 b" },
        .{ "url('b.svg#a\\\\')", "#a%5C" },
        .{ "url(b.svg#a\nb)", "#a%0Ab" },
        .{ "url(\"b.svg?a'b c\")", "?a'b c" },
    }) |c| try std.testing.expectEqualStrings(try cat(a, &.{ "a{b:url(\"", pic, c[1], "\")}" }), try css(a, &t, &s, try cat(a, &.{ "a{b:", c[0], "}" })));
    // The name has the hash of the new text, so a new font gives a new name.
    try std.testing.expectEqualStrings(try nameOf(a, "f.css", s.files.items[1].data), s.files.items[1].name);
    for ([_][]const u8{ "a{}", "a{b:url(data:x,y)}", "a{b:url(#x)}", "a{b:url(/x.svg)}", "a{b:url()}" }) |same| try std.testing.expectEqualStrings(same, try css(a, &t, &s, same));
    // It imports itself.
    try std.testing.expectEqualStrings("@import \"data:text/css,\";", try css(a, &t, &s, "@import \"./f.css\";"));
    // A warning for what the app cannot correct, an error for a path out of the package.
    for ([_]struct { []const u8, []const u8, u32 }{
        .{ "a{b:url(none.svg)}", no_file, 0 },
        .{ "@import url(https://x.org/a.css);", "NPM REMOTE", 0 },
        .{ "@import \"//x.org/a.css\";", "NPM REMOTE", 0 },
        .{ "a{b:url(../../g/x.svg)}", no_path, 1 },
        .{ "a{b:url(../../../www/x.svg)}", no_path, 1 },
        .{ "a{b:url(..\\\\..\\\\g)}", no_path, 1 },
    }) |c| {
        std.testing.expectEqualStrings(c[1], try css(a, &t, &s, c[0])) catch |e| {
            std.debug.print("{s}\n", .{c[0]});
            return e;
        };
        try std.testing.expectEqual(c[2], s.errors);
        try std.testing.expectEqualStrings(c[0], s.files.items[s.files.items.len - 1].data);
    }
    s.mode = .single;
    try std.testing.expect(std.mem.startsWith(u8, try css(a, &t, &s, "a{src:url(../a.woff2)}"), "a{src:url(\"data:font/woff2;base64,"));
}

test "www/index.html: the attributes of tags, and no other text" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: TestTree = try .make(a, &.{ "app/node_modules/i/a.svg", "app/node_modules/i/s.css" }, &.{});
    defer t.tmp.cleanup();
    var s = testStore(a, t.app, .site);
    const p = "../node_modules/i/a.svg";
    const url = try cat(a, &.{ "\"_boink/", try nameOf(a, "a.svg", "app/node_modules/i/a.svg"), "\"" });
    for ([_][2][]const u8{
        .{ "<link rel=icon href=\"" ++ p ++ "\">", "<link rel=icon href=@>" },
        .{ "<LINK HREF = '" ++ p ++ "' >", "<LINK HREF = @ >" },
        .{ "<img alt=\"a > b\" src=" ++ p ++ ">", "<img alt=\"a > b\" src=@>" },
        .{ "<img src=" ++ p, "<img src=@" },
        .{ "<img src='" ++ p ++ "#a\"b&amp;c\\'>", "<img src=\"_boink/%#a&quot;b&amp;c\\\">" },
        .{ "<title><img src=" ++ p ++ "></title><img src=" ++ p ++ ">", "<title><img src=" ++ p ++ "></title><img src=@>" },
    }) |c| try std.testing.expectEqualStrings(try sitem.replaceAll(a, try sitem.replaceAll(a, c[1], "@", url), "%", try nameOf(a, "a.svg", "app/node_modules/i/a.svg")), try html(&s, "www/index.html", c[0], "_boink/"));
    for ([_][]const u8{
        "",
        "<",
        "<img",
        "<img src",
        "<img src=",
        "<img src=\"",
        "<!-- <img src=" ++ p ++ "> -->",
        "<!-- <img src=" ++ p ++ ">",
        "<script>'<img src=" ++ p ++ ">'</script>",
        "<style>a{b:url(" ++ p ++ ")}</style>",
        "<p>src=" ++ p ++ "</p>",
        "<img data-src=" ++ p ++ ">",
        "</img src=" ++ p ++ ">",
        "a < b src=" ++ p,
    }) |same| try std.testing.expectEqualStrings(same, try html(&s, "www/index.html", same, "_boink/"));
    try std.testing.expectEqual(@as(u32, 0), s.errors);

    _ = try html(&s, "www/index.html", "<p>\n<img src=../node_modules/i/b.svg>", "_boink/");
    try std.testing.expect(std.mem.indexOf(u8, s.take().text, "NPM FILE ── www/index.html:2:10") != null);
    try std.testing.expectEqual(@as(u32, 0), s.errors);

    // The `<style>` of `Web.single` is made by site.zig.
    s = testStore(a, t.app, .single);
    try std.testing.expect(std.mem.startsWith(u8, try html(&s, "www/index.html", "<link href=../node_modules/i/s.css>", "_boink/"), "<link href=\"_boink/s."));
    try std.testing.expect(std.mem.startsWith(u8, try html(&s, "www/index.html", "<img src=" ++ p ++ ">", "_boink/"), "<img src=\"data:"));
}

test "the attributes of a template" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var t: TestTree = try .make(a, &.{ "app/node_modules/i/a.svg", "app/node_modules/i/a&b.svg" }, &.{});
    defer t.tmp.cleanup();
    const p = "node_modules/i/a.svg";
    const new = try nameOf(a, "a.svg", "app/node_modules/i/a.svg");
    const run = struct {
        /// The template as `lower` gives it, or the title of its message and the place.
        fn of(al: Allocator, app: []const u8, src: []const u8, sc: *const schemam.Schema, package: bool) ![]const u8 {
            var s = testStore(al, app, .site);
            var d: diagm.Diag = .{ .gpa = al, .file = "Page.boink", .src = src };
            var ps: parse.Parser = .{ .src = src, .gpa = al, .diag = &d, .schema = sc };
            var file = try ps.parseFile();
            const out = lower(.{ .a = al, .diag = &d, .src = src, .file = &file, .files = .{ .store = &s, .dir = "", .prefix = "", .package = package }, .schema = sc }) catch |e| switch (e) {
                error.Reported => return std.fmt.allocPrint(al, "{s} {d}:{d}", .{ d.items.items[0].title, d.items.items[0].line, d.items.items[0].col }),
                else => return e,
            };
            const x = file.nodes[0].element.attrs[0].value;
            return switch (x) {
                .text => |v| v.text(out),
                .expr => |v| v.span.text(out),
                else => "",
            };
        }
    }.of;
    for ([_][2][]const u8{
        .{ "<img src=\"" ++ p ++ "\">", "@" },
        .{ "<a href=\"" ++ p ++ "#x\">b</a>", "@#x" },
        .{ "<Card src=\"" ++ p ++ "\" />", "@" },
        .{ "<x-card src=\"" ++ p ++ "\"></x-card>", "@" },
        .{ "<img src={\"" ++ p ++ "\"}>", "\"@\"" },
        .{ "<img src={if dark \"" ++ p ++ "\" else \"x.svg\"}>", "if dark \"@\" else \"x.svg\"" },
        .{ "<img src={[\"" ++ p ++ "\", \"" ++ p ++ "\"].first() ?? \"\"}>", "[\"@\", \"@\"].first() ?? \"\"" },
        .{ "<img srcset=\"" ++ p ++ " 1x\">", "@ 1x" },
        .{ "<img src='" ++ p ++ "#a\"b\\'>", "@#a&quot;b\\" },
        .{ "<img src={\"" ++ p ++ "#a\\\"b\\\\\"}>", "\"@#a\\\"b\\\\\"" },
        // The value stays.
        .{ "<img alt=\"" ++ p ++ "\">", p },
        .{ "<img src={icon}>", "icon" },
        .{ "<img src={\"my_" ++ p ++ "\"}>", "\"my_" ++ p ++ "\"" },
        // The path is not whole.
        .{ "<img src=\"node_modules/i/{name}.svg\">", "NPM PATH 1:11" },
        .{ "<img src={\"node_modules/i/${name}.svg\"}>", "NPM PATH 1:11" },
        .{ "<img src={\"" ++ p ++ "${size}\"}>", "NPM PATH 1:11" },
        .{ "<img src={\\\\" ++ p ++ "\n}>", "NPM PATH 1:11" },
        .{ "<img src={\"node_modules/i/\".concat(name)}>", "NPM PATH 1:11" },
        .{ "<img src=\"node_modules/i/b.svg\">", "NPM FILE 1:11" },
    }) |c| {
        const got = try run(a, t.app, c[0], &schemam.html, false);
        std.testing.expectEqualStrings(try sitem.replaceAll(a, c[1], "@", new), got) catch |e| {
            std.debug.print("{s}\n", .{c[0]});
            return e;
        };
    }
    const amp = try run(a, t.app, "<img src=\"node_modules/i/a&amp;b.svg?x&amp;y\">", &schemam.html, false);
    try std.testing.expect(std.mem.startsWith(u8, amp, "a_b.") and std.mem.endsWith(u8, amp, ".svg?x&amp;y"));
    try std.testing.expectEqualStrings("NPM PATH 1:11", try run(a, t.app, "<img src=\"" ++ p ++ "\">", &schemam.html, true));
    try std.testing.expectEqualStrings("NPM PATH 1:13", try run(a, t.app, "<image src=\"" ++ p ++ "\" />", &schemam.dvui, false));
}
