//! NEAR NAME (docs/SCRIPT_MODULE_DESIGN.md 3.4): a definition that looks like a known name
//! and does nothing, and the lines that errors of a near miss get.

const std = @import("std");
const app_pathm = @import("app_path.zig");
const Allocator = std.mem.Allocator;
const parse = @import("parse.zig");
const lex = @import("lex.zig");
const known = @import("known.zig");
const gen = @import("gen.zig");

pub const title = "NEAR NAME";

/// The other files of the app, for a definition of `<script public>`: whether one of them
/// names `module.name`. Without it boink says nothing about public definitions.
pub const AppUses = struct {
    ctx: *anyopaque,
    used: *const fn (ctx: *anyopaque, module: []const u8, name: []const u8) bool,
};

/// One letter more, less or other, or two neighbors in the other order.
pub fn oneEdit(a: []const u8, b: []const u8) bool {
    if (std.mem.eql(u8, a, b)) return false;
    var p: usize = 0;
    while (p < a.len and p < b.len and a[p] == b[p]) p += 1;
    const x = a[p..];
    const y = b[p..];
    if (x.len == y.len) {
        if (std.mem.eql(u8, x[1..], y[1..])) return true;
        return x.len >= 2 and x[0] == y[1] and x[1] == y[0] and std.mem.eql(u8, x[2..], y[2..]);
    }
    if (x.len == y.len + 1) return std.mem.eql(u8, x[1..], y);
    if (y.len == x.len + 1) return std.mem.eql(u8, y[1..], x);
    return false;
}

fn isKnownSomewhere(name: []const u8) bool {
    for (std.enums.values(known.Role)) |r| if (known.isValue(r, name)) return true;
    return false;
}

/// Whether the templates of `dir` belong to the app being checked, so that boink checks
/// their `<script public>`. They do not when the nearest `main.roc` above them is the header
/// of a package, which its consumers use. `app_dir`: the app's directory; null (the language
/// server): the app is the nearest directory with a `main.roc` or an `app.roc`.
pub fn belongs(a: Allocator, io: std.Io, dir: []const u8, app_dir: ?[]const u8) !bool {
    const cwd = try std.process.currentPathAlloc(io, a);
    const app: ?[]const u8 = if (app_dir) |d| try std.fs.path.resolveAlloc(a, &.{ cwd, d }) else null;
    var at: []const u8 = try std.fs.path.resolveAlloc(a, &.{ cwd, dir });
    while (true) {
        const main = try std.fs.path.join(a, &.{ at, "main.roc" });
        const src: ?[]const u8 = std.Io.Dir.cwd().readFileAlloc(io, main, a, .limited(64 << 20)) catch null;
        if (src) |s| if (isPackage(s)) return false;
        if (app) |d| {
            if (std.mem.eql(u8, at, d)) return true;
            // The `main.roc` of another app.
            if (src != null) return false;
        } else {
            if (src != null) return true;
            const other = try std.fs.path.join(a, &.{ at, app_pathm.name });
            if (std.Io.Dir.cwd().access(io, other, .{})) |_| return true else |_| {}
        }
        at = std.fs.path.dirname(at) orelse return false;
    }
}

/// Whether the header of a Roc file is `package`.
pub fn isPackage(src: []const u8) bool {
    var it = std.mem.splitScalar(u8, src, '\n');
    while (it.next()) |l| {
        const t = std.mem.trim(u8, l, " \t\r");
        if (t.len == 0 or t[0] == '#') continue;
        return std.mem.startsWith(u8, t, "package") and (t.len == 7 or !isWord(t[7]));
    }
    return false;
}

pub fn line(a: Allocator, name: []const u8, want: []const u8) ![]const u8 {
    return std.fmt.allocPrint(a, "Nothing uses `{s}`. Is it `{s}`, a name that boink reads here?", .{ name, want });
}

pub const Found = struct {
    pos: u32,
    name: []const u8,
    /// The known name one edit away, or "".
    want: []const u8 = "",
    public: bool,
    message: []const u8,
};

const Def = struct { def: gen.ScriptDef, public: bool };

/// The near misses of a template. `scripts` and `infos` are pairs.
pub fn values(a: Allocator, src: []const u8, module: []const u8, role: known.Role, scripts: []const parse.Script, infos: []const parse.ScriptInfo) ![]const Found {
    var defs: std.ArrayList(Def) = .empty;
    var exposed: std.ArrayList(gen.Exposed) = .empty;
    for (scripts, infos) |s, inf| {
        for (try gen.splitDefs(a, src, inf.copy)) |d| try defs.append(a, .{ .def = d, .public = s.module });
        for (inf.imports) |l| try gen.exposedNames(a, l, &exposed);
    }
    var out: std.ArrayList(Found) = .empty;
    for (defs.items, 0..) |d, k| {
        if (d.def.kind != .value) continue;
        const name = d.def.name;
        if (known.isValue(role, name)) continue;
        var want: []const u8 = "";
        for (known.table.get(role).values) |v| {
            if (!oneEdit(name, v) or defined(defs.items, v)) continue;
            want = v;
            break;
        }
        if (want.len == 0 and !isKnownSomewhere(name)) continue;
        if (try used(a, src, module, name, defs.items, k, scripts)) continue;
        try out.append(a, .{
            .pos = d.def.head,
            .name = name,
            .want = want,
            .public = d.public,
            .message = if (want.len > 0) try line(a, name, want) else try std.fmt.allocPrint(a, "Nothing uses `{s}`, and boink does not read it in this kind of file.", .{name}),
        });
    }
    for (exposed.items) |x| {
        if (!known.isValue(role, x.name) or defined(defs.items, x.name)) continue;
        if (try used(a, src, module, x.name, defs.items, null, scripts)) continue;
        var from = x.from;
        if (std.mem.startsWith(u8, from, "import ")) from = from["import ".len..];
        // `import a.Auth` and `import Auth as A` name the module `Auth` and `A`.
        if (std.mem.indexOf(u8, from, " as ")) |at| from = from[at + 4 ..] else if (std.mem.lastIndexOfScalar(u8, from, '.')) |at| from = from[at + 1 ..];
        try out.append(a, .{
            .pos = @intCast(std.mem.indexOf(u8, src, x.from) orelse 0),
            .name = x.name,
            .public = false,
            .message = try std.fmt.allocPrint(a, "`{s}` is imported, so it is not public in this file: write `{s} = {s}.{s}`.", .{ x.name, x.name, from, x.name }),
        });
    }
    return out.items;
}

fn defined(defs: []const Def, name: []const u8) bool {
    for (defs) |d| if (d.def.kind == .value and std.mem.eql(u8, d.def.name, name)) return true;
    return false;
}

/// A free use of `name` in markup or in a definition other than `defs[own]`. A comment and
/// an `expect` are no use.
fn used(a: Allocator, src: []const u8, module: []const u8, name: []const u8, defs: []const Def, own: ?usize, scripts: []const parse.Script) !bool {
    for (defs, 0..) |d, k| {
        if (own == k) continue;
        // A value, or a nominal type for its methods: the labels of an alias are no uses.
        if (d.def.kind != .value and !(d.def.kind == .type and std.mem.indexOf(u8, src[d.def.head..d.def.last], ":=") != null)) continue;
        var start: usize = d.def.head;
        const end = d.def.last;
        // The body of a value: after the `=` of its definition line, not of its annotation.
        if (d.def.kind == .value) {
            while (start < end) {
                const nl = std.mem.indexOfScalarPos(u8, src[0..end], start, '\n') orelse end;
                const l = src[start..nl];
                if (std.mem.startsWith(u8, l, d.def.name)) if (std.mem.indexOfScalar(u8, l, '=')) |e| {
                    start += e + 1;
                    break;
                };
                start = nl + 1;
            }
            if (start >= end) continue;
        }
        var ep: u32 = 0;
        const toks = lex.lexAll(a, src, start, end, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        if (qualified(src, toks, module, name)) return true;
        if (d.def.kind == .type) {
            // The methods of a nominal type: any bare name.
            for (toks) |t| if (bare(src, t, name)) return true;
        } else for (try lex.freeUses(a, src, toks)) |u| if (std.mem.eql(u8, u.name, name)) return true;
    }
    return markupUses(a, src, module, name, scripts);
}

fn bare(src: []const u8, t: lex.Tok, name: []const u8) bool {
    if (t.kind != .lower or !std.mem.eql(u8, src[t.start..t.end], name)) return false;
    // `x.name` is a field or a method; `..name` is a use.
    return t.start == 0 or src[t.start - 1] != '.' or (t.start >= 2 and src[t.start - 2] == '.');
}

/// `Module.name`.
fn qualified(src: []const u8, toks: []const lex.Tok, module: []const u8, name: []const u8) bool {
    for (toks, 0..) |t, i| {
        if (i < 2 or t.kind != .lower or !std.mem.eql(u8, src[t.start..t.end], name)) continue;
        if (toks[i - 1].kind != .dot) continue;
        if (std.mem.eql(u8, src[toks[i - 2].start..toks[i - 2].end], module)) return true;
    }
    return false;
}

/// A use in the braces of the markup (holes, attribute values, block heads).
fn markupUses(a: Allocator, src: []const u8, module: []const u8, name: []const u8, scripts: []const parse.Script) !bool {
    var p: usize = 0;
    scan: while (p < src.len) {
        for (scripts) |s| if (p >= s.body.start and p < s.body.end) {
            p = s.body.end;
            continue :scan;
        };
        if (std.mem.startsWith(u8, src[p..], "<!--")) {
            p = if (std.mem.indexOfPos(u8, src, p + 4, "-->")) |e| e + 3 else src.len;
            continue;
        }
        if (src[p] != '{') {
            p += 1;
            continue;
        }
        var start = p + 1;
        // `{#if`, `{:case`, `{@render`, `{/each`: `#` would start a Roc comment.
        if (start < src.len and std.mem.indexOfScalar(u8, "#:@/", src[start]) != null) start += 1;
        var ep: u32 = 0;
        const r = lex.lexUntilCloser(a, src, start, src.len, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                p += 1;
                continue;
            },
        };
        if (qualified(src, r.toks, module, name)) return true;
        for (r.toks) |t| if (bare(src, t, name)) return true;
        p = @max(r.end, p + 1);
    }
    return false;
}

/// The other side of `AppUses`: whether the text of another file of the app names
/// `module.name`, or imports `name` from `module`. Comment lines and `expect`s do not count.
pub fn textUses(a: Allocator, text: []const u8, module: []const u8, name: []const u8) !bool {
    var mods: std.ArrayList([]const u8) = .empty;
    try mods.append(a, module);
    var code: std.ArrayList(u8) = .empty;
    var in_expect = false;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |l| {
        const t = std.mem.trim(u8, l, " \t\r");
        if (t.len == 0 or t[0] == '#') continue;
        if (l[0] != ' ' and l[0] != '\t') in_expect = std.mem.startsWith(u8, l, "expect");
        if (in_expect) continue;
        if (std.mem.startsWith(u8, t, "import ")) {
            var w = std.mem.tokenizeAny(u8, t["import ".len..], " \t[],");
            const path = w.next() orelse continue;
            const last = if (std.mem.lastIndexOfScalar(u8, path, '.')) |d| path[d + 1 ..] else path;
            if (!std.mem.eql(u8, last, module)) continue;
            while (w.next()) |x| {
                if (std.mem.eql(u8, x, "as")) {
                    if (w.next()) |alias| try mods.append(a, alias);
                } else if (std.mem.eql(u8, x, name)) return true;
            }
            continue;
        }
        try code.appendSlice(a, l);
        try code.append(a, '\n');
    }
    for (mods.items) |m| {
        const needle = try std.fmt.allocPrint(a, "{s}.{s}", .{ m, name });
        var from: usize = 0;
        while (std.mem.indexOfPos(u8, code.items, from, needle)) |at| {
            from = at + 1;
            const end = at + needle.len;
            if (at > 0 and isWord(code.items[at - 1])) continue;
            if (end < code.items.len and (isWord(code.items[end]) or code.items[end] == '!')) continue;
            return true;
        }
    }
    return false;
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// A file that stands for its text on the disk (an open buffer of the language server).
pub const Open = struct { path: []const u8, text: []const u8 };

/// `AppUses` from the files of the app: the `.boink`, `.roc` and `.md` files of `dir` and
/// of its `routes/`. `self` is the text of the template itself, which `values` reads.
pub const Files = struct {
    a: Allocator,
    io: std.Io,
    dir: []const u8,
    self: []const u8,
    open: []const Open = &.{},

    pub fn uses(f: *Files) AppUses {
        return .{ .ctx = f, .used = usedIn };
    }

    fn usedIn(p: *anyopaque, module: []const u8, name: []const u8) bool {
        const f: *Files = @ptrCast(@alignCast(p));
        // Out of memory or a file boink cannot read: no message.
        return f.walk(f.dir, false, module, name) catch true;
    }

    fn walk(f: *Files, dir: []const u8, deep: bool, module: []const u8, name: []const u8) !bool {
        var d = std.Io.Dir.cwd().openDir(f.io, dir, .{ .iterate = true }) catch return false;
        defer d.close(f.io);
        var it = d.iterate();
        while (try it.next(f.io)) |e| {
            if (e.name.len == 0 or e.name[0] == '.') continue;
            const path = try std.fs.path.join(f.a, &.{ dir, e.name });
            if (e.kind == .directory) {
                if ((deep or std.mem.eql(u8, e.name, "routes")) and try f.walk(path, true, module, name)) return true;
                continue;
            }
            const ext = std.fs.path.extension(e.name);
            if (!std.mem.eql(u8, ext, ".boink") and !std.mem.eql(u8, ext, ".roc") and !std.mem.eql(u8, ext, ".md")) continue;
            // `Foo.roc` beside `Foo.boink` is boink's output.
            if (std.mem.eql(u8, ext, ".roc")) {
                const t = try std.fmt.allocPrint(f.a, "{s}.boink", .{std.fs.path.stem(e.name)});
                if (d.access(f.io, t, .{})) |_| continue else |_| {}
            }
            var text: ?[]const u8 = null;
            for (f.open) |o| if (std.mem.eql(u8, o.path, path)) {
                text = o.text;
            };
            const got = text orelse try d.readFileAlloc(f.io, e.name, f.a, .limited(16 << 20));
            if (std.mem.eql(u8, got, f.self)) continue;
            if (try textUses(f.a, got, module, name)) return true;
        }
        return false;
    }
};

/// The line of an error for a type one edit from a known type of the role that is not
/// defined, or "". `field`: a name that is not in scope, which the alias must declare;
/// null: the error is about the model type.
pub fn typeLine(a: Allocator, role: known.Role, model: []const u8, aliases: []const parse.Alias, field: ?[]const u8) ![]const u8 {
    for (known.table.get(role).types) |k| {
        const is_model = std.mem.eql(u8, k, "Model");
        const want = if (is_model and role != .component) model else k;
        if (field == null and !is_model) continue;
        if (aliasOf(aliases, want) != null) continue;
        for (aliases) |al| {
            if (!oneEdit(al.name, want)) continue;
            const fields = (try parse.recordFields(a, al.body)) orelse continue;
            if (field) |f| {
                for (fields) |x| {
                    if (std.mem.eql(u8, std.mem.trimEnd(u8, x.name, " ?"), f)) break;
                } else continue;
            }
            return std.fmt.allocPrint(a, "\nIs `{s}` the type `{s}`, which boink reads here?", .{ al.name, want });
        }
    }
    return "";
}

fn aliasOf(aliases: []const parse.Alias, name: []const u8) ?usize {
    for (aliases, 0..) |al, i| if (std.mem.eql(u8, al.name, name)) return i;
    return null;
}

test "one edit: a letter more, less or other, or two neighbors swapped" {
    const yes = [_][2][]const u8{ .{ "gaurd", "guard" }, .{ "Modle", "Model" }, .{ "intit!", "init!" }, .{ "init", "init!" }, .{ "Prop", "Props" }, .{ "tab", "tabs" }, .{ "guarf", "guard" }, .{ "xguard", "guard" } };
    for (yes) |p| {
        try std.testing.expect(oneEdit(p[0], p[1]));
        try std.testing.expect(oneEdit(p[1], p[0]));
    }
    const no = [_][2][]const u8{ .{ "guard", "guard" }, .{ "Modal", "Kinds" }, .{ "Binds", "Props" }, .{ "gau", "guard" }, .{ "urgad", "guard" }, .{ "screens!", "screen" }, .{ "abcd", "dbca" } };
    for (no) |p| try std.testing.expect(!oneEdit(p[0], p[1]));
}

test "another file of the app uses `T.name`: imports, not comments or expects" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const yes = [_][]const u8{
        "x = T.gaurd\n",
        "import T as U\nx = U.gaurd(1)\n",
        "import pkg.T exposing [a, gaurd]\n",
        "<p>{T.gaurd}</p>\n",
    };
    for (yes) |t| try std.testing.expect(try textUses(a, t, "T", "gaurd"));
    const no = [_][]const u8{
        "# T.gaurd\n",
        "expect T.gaurd\n",
        "expect {\n    T.gaurd\n}\n",
        "x = XT.gaurd\ny = T.gaurds\nz = T.gaurd!\nw = U.gaurd\nv = r.gaurd\n",
        "import X exposing [gaurd]\n",
    };
    for (no) |t| try std.testing.expect(!try textUses(a, t, "T", "gaurd"));
    // The line after an `expect` counts again.
    try std.testing.expect(try textUses(a, "expect 1\ny = T.gaurd\n", "T", "gaurd"));
}

test "the header of a package" {
    try std.testing.expect(isPackage("## Doc\n\npackage [A] {}\n"));
    try std.testing.expect(isPackage("package\n[A]\n{}\n"));
    try std.testing.expect(!isPackage("app [Model] {}\n"));
    try std.testing.expect(!isPackage("# package\npackaged = 1\n"));
}

test "the templates of an app and of a package" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "app/ui");
    try tmp.dir.createDirPath(io, "app/routes");
    try tmp.dir.writeFile(io, .{ .sub_path = "app/main.roc", .data = "app [main] {}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "app/ui/main.roc", .data = "package [] {}\n" });
    const app = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    const ui = try std.fs.path.join(a, &.{ app, "ui" });
    for ([_]?[]const u8{ app, null }) |of| {
        try std.testing.expect(try belongs(a, io, app, of));
        try std.testing.expect(try belongs(a, io, try std.fs.path.join(a, &.{ app, "routes" }), of));
        try std.testing.expect(!try belongs(a, io, ui, of));
    }
}

test "the line of a type one edit from a known type that is not defined" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const prop = [_]parse.Alias{.{ .name = "Prop", .body = "{ n : U64 }", .at = 0 }};
    try std.testing.expectEqualStrings("\nIs `Prop` the type `Props`, which boink reads here?", try typeLine(a, .component, "Model", &prop, "n"));
    // Only for a name that is a field of the alias, and only when the known type is missing.
    try std.testing.expectEqualStrings("", try typeLine(a, .component, "Model", &prop, "m"));
    const both = [_]parse.Alias{ prop[0], .{ .name = "Props", .body = "{}", .at = 0 } };
    try std.testing.expectEqualStrings("", try typeLine(a, .component, "Model", &both, "n"));
    // With no field, only the model type; a page has no `Props`.
    try std.testing.expectEqualStrings("", try typeLine(a, .component, "Model", &prop, null));
    try std.testing.expectEqualStrings("", try typeLine(a, .page, "Model", &prop, "n"));
    const state = [_]parse.Alias{.{ .name = "Stat", .body = "{ n : U64 }", .at = 0 }};
    try std.testing.expectEqualStrings("\nIs `Stat` the type `State`, which boink reads here?", try typeLine(a, .app, "State", &state, null));
}
