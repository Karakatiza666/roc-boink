//! The type walk of boink's script scan (docs/BOINK_CONSOLIDATE.md 13, step L1): the
//! record fields and list items of a type text, through the aliases of its module, of a
//! sibling module (`Auth.State`) and of a package module (`core.Mod`, from the app
//! header). One walk for the language server (`lsp_analyze.zig`: field completion and
//! definition) and for `boink check` (`labels.zig`: the label check of L3 apps).
//!
//! It reads type text, not types: no type check. What it does not open is a leaf with a
//! reason (`Why`): an opaque or nominal type (`:=`, `::`), a tag union, a type variable,
//! a tuple, a function, a builtin other than `List` and the scalars, a type or module it
//! cannot find. A label under such a leaf is "not checked".
//!
//! `modelPaths` gives every path of a model as a flat set (`Paths`). It is the one place
//! that makes the path set: another source (for example `roc glue`, section 13) can give
//! the same `Paths` in its place.

const std = @import("std");
const parse = @import("parse.zig");
const importsm = @import("imports.zig");
const Allocator = std.mem.Allocator;

/// The types of one module: its aliases (column 0 and one tab in a type block), the
/// names of its nominal and opaque types, its imports and the packages of its app.
pub const Mod = struct {
    path: []const u8,
    src: []const u8,
    dir: []const u8,
    aliases: []const parse.Alias = &.{},
    /// `Name :=` and `Name ::` (column 0 or one tab): the walk does not open them.
    nominal: []const []const u8 = &.{},
    /// `import ...` lines.
    imports: []const []const u8 = &.{},
    /// The app header text (`core: "../core/main.roc"`), or "": a package import
    /// `pkg.Mod` finds its file here.
    packages: []const u8 = "",
};

/// The aliases, nominal names and imports of the Roc module text `src`.
pub fn scanMod(a: Allocator, path: []const u8, src: []const u8, packages: []const u8) !Mod {
    var aliases: std.ArrayList(parse.Alias) = .empty;
    var nominal: std.ArrayList([]const u8) = .empty;
    var imports: std.ArrayList([]const u8) = .empty;
    var p: usize = 0;
    while (p < src.len) {
        const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
        const ln = src[p..nl];
        if (std.mem.startsWith(u8, ln, "import ")) try imports.append(a, std.mem.trimEnd(u8, ln, " \t\r"));
        // Column 0, or one tab in a type block (`Auth :: [].{` then `\tState : {...}`).
        const tab = ln.len > 1 and ln[0] == '\t' and std.ascii.isUpper(ln[1]);
        if (tab or (ln.len > 0 and std.ascii.isUpper(ln[0]))) {
            const s: usize = @intFromBool(tab);
            var q = s;
            while (q < ln.len and (std.ascii.isAlphanumeric(ln[q]) or ln[q] == '_')) q += 1;
            const name = ln[s..q];
            if (q < ln.len and ln[q] == '(') {
                while (q < ln.len and ln[q] != ')') q += 1;
                q = @min(q + 1, ln.len);
            }
            const rest = std.mem.trimStart(u8, ln[q..], " ");
            if (rest.len > 1 and rest[0] == ':' and (rest[1] == '=' or rest[1] == ':')) {
                try nominal.append(a, name);
            } else if (rest.len > 0 and rest[0] == ':') {
                // The body runs over the lines indented deeper than the name, and a line
                // at its indent that closes a bracket (`}` of a record on many lines).
                var e = nl;
                while (e + 1 < src.len) {
                    const n2 = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
                    const next = src[e + 1 .. n2];
                    var ind: usize = 0;
                    while (ind < next.len and next[ind] == '\t') ind += 1;
                    const deeper = ind > s or (s == 0 and next.len > 0 and next[0] == ' ');
                    const closer = ind == s and next.len > s and (next[s] == '}' or next[s] == ')' or next[s] == ']');
                    if (!deeper and !closer) break;
                    e = n2;
                    if (closer) break;
                }
                const b0 = @intFromPtr(rest.ptr) - @intFromPtr(src.ptr) + 1;
                try aliases.append(a, .{ .name = ln[s..q], .body = std.mem.trim(u8, src[b0..e], " \t\r\n") });
            }
        }
        p = nl + 1;
    }
    return .{
        .path = path,
        .src = src,
        .dir = std.fs.path.dirname(path) orelse ".",
        .aliases = aliases.items,
        .nominal = nominal.items,
        .imports = imports.items,
        .packages = packages,
    };
}

/// The header of an app module (`app [...] { ... }`), or "".
pub fn appHeader(src: []const u8) []const u8 {
    if (!std.mem.startsWith(u8, src, "app ")) return "";
    const open = std.mem.indexOfScalar(u8, src, '{') orelse return "";
    var depth: usize = 0;
    for (src[open..], open..) |ch, k| switch (ch) {
        '{' => depth += 1,
        '}' => {
            depth -= 1;
            if (depth == 0) return src[0 .. k + 1];
        },
        else => {},
    };
    return "";
}

/// A type text and the module whose names it uses.
pub const TypeRef = struct { text: []const u8, mod: *const Mod };

/// A record field: its name (`left` of `left ?: U64`), its type text as written
/// (`U16 ?? 8080` keeps its default), and the module of the record.
pub const FieldRef = struct { field: parse.Field, mod: *const Mod, optional: bool = false };

/// Why the walk does not open a type.
pub const Why = enum {
    nominal,
    tags,
    type_var,
    tuple,
    function,
    builtin,
    unknown_type,
    unknown_module,
    open_record,
    too_deep,
    bad,

    pub fn text(w: Why) []const u8 {
        return switch (w) {
            .nominal => "an opaque or nominal type",
            .tags => "a tag union",
            .type_var => "a type variable",
            .tuple => "a tuple",
            .function => "a function",
            .builtin => "a builtin type that the scan does not open",
            .unknown_type => "a type that the scan cannot find",
            .unknown_module => "a type of a module that the scan cannot find",
            .open_record => "an open record (`..`)",
            .too_deep => "a type nested too deep (or recursive)",
            .bad => "a type text that the scan cannot read",
        };
    }
};

pub const Shape = union(enum) {
    record: struct { fields: []const FieldRef, open: bool },
    list: TypeRef,
    /// `Str`, `Bool`, a number: no fields.
    scalar: []const u8,
    leaf: struct { text: []const u8, why: Why, mod: ?*const Mod = null },
};

/// Where the walk gets module text.
pub const Loader = struct {
    ctx: *anyopaque,
    /// The text of file `path`, or null.
    read: *const fn (ctx: *anyopaque, path: []const u8) ?[]const u8,
    /// A sibling module `name` of directory `dir` before its `.roc` file (the language
    /// server's templates), or null for the file.
    sibling: ?*const fn (ctx: *anyopaque, dir: []const u8, name: []const u8) ?*const Mod = null,
};

const scalars = [_][]const u8{ "Str", "Bool", "U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "F32", "F64", "Dec" };

pub const Walker = struct {
    a: Allocator,
    loader: Loader,
    /// The directory that `/` of an import means. Null when the walk does not follow such an import.
    root: ?[]const u8 = null,
    /// Packages for a module that has none (a template of an app).
    packages: []const u8 = "",
    cache: std.StringHashMapUnmanaged(*Mod) = .empty,

    /// The module in file `path` (read once).
    pub fn load(w: *Walker, path: []const u8, packages: []const u8) ?*const Mod {
        if (w.cache.get(path)) |m| return m;
        const src = w.loader.read(w.loader.ctx, path) orelse return null;
        const m = w.a.create(Mod) catch return null;
        m.* = scanMod(w.a, path, src, if (appHeader(src).len > 0) appHeader(src) else packages) catch return null;
        w.cache.put(w.a, path, m) catch return null;
        return m;
    }

    /// The module that `name` (`Auth`, an `as` name, or the last part of `pkg.Mod`)
    /// names in `from`.
    pub fn moduleOf(w: *Walker, from: *const Mod, name: []const u8) ?*const Mod {
        var target: []const u8 = name;
        for (from.imports) |imp| {
            const im = importOf(imp);
            if (std.mem.eql(u8, im.as, name)) {
                target = im.module;
                break;
            }
        }
        const pk = if (from.packages.len > 0) from.packages else w.packages;
        var dir = from.dir;
        if (std.mem.lastIndexOfScalar(u8, target, '/')) |slash| {
            const base = if (target[0] == '/') w.root orelse return null else from.dir;
            dir = std.fs.path.resolvePosix(w.a, &.{ base, std.mem.trimStart(u8, target[0..slash], "/") }) catch return null;
            target = target[slash + 1 ..];
        } else if (std.mem.indexOfScalar(u8, target, '.')) |d| {
            // `pkg.Mod`: the directory of the package's main.roc, from the app header.
            const key = std.fmt.allocPrint(w.a, "{s}: \"", .{target[0..d]}) catch return null;
            const at = std.mem.indexOf(u8, pk, key) orelse return null;
            const q0 = at + key.len;
            const q1 = std.mem.indexOfScalarPos(u8, pk, q0, '"') orelse return null;
            const pdir = std.fs.path.dirname(pk[q0..q1]) orelse ".";
            // The header of the app names its packages from the root.
            const file = std.fmt.allocPrint(w.a, "{s}{s}/{s}.roc", .{ dirPrefix(w.a, w.root orelse from.dir) catch return null, pdir, target[d + 1 ..] }) catch return null;
            return w.load(file, pk);
        }
        if (w.loader.sibling) |f| if (f(w.loader.ctx, dir, target)) |m| return m;
        const file = std.fmt.allocPrint(w.a, "{s}{s}.roc", .{ dirPrefix(w.a, dir) catch return null, target }) catch return null;
        return w.load(file, pk);
    }

    /// The shape of a type: an inline record or list, a scalar, or a named type
    /// through its alias; else a leaf and why.
    pub fn shape(w: *Walker, t: TypeRef) Shape {
        return w.shapeAt(t, 0);
    }

    fn shapeAt(w: *Walker, t: TypeRef, depth: u32) Shape {
        const ty = typeText(t.text);
        if (depth > 16) return leaf(ty, .too_deep);
        if (ty.len == 0) return leaf(ty, .bad);
        if (topArrow(ty)) return leaf(ty, .function);
        if (ty[0] == '{') {
            const fs = recordFields(w.a, ty) catch return leaf(ty, .bad);
            const r = fs orelse return leaf(ty, .bad);
            const out = w.a.alloc(FieldRef, r.fields.len) catch return leaf(ty, .bad);
            for (r.fields, out) |f, *o| o.* = .{ .field = .{ .name = f.name, .ty = f.ty }, .mod = t.mod, .optional = f.optional };
            return .{ .record = .{ .fields = out, .open = r.open } };
        }
        if (std.mem.startsWith(u8, ty, "List(") and ty[ty.len - 1] == ')') return .{ .list = .{ .text = ty[5 .. ty.len - 1], .mod = t.mod } };
        if (ty[0] == '[') return .{ .leaf = .{ .text = ty, .why = .tags, .mod = t.mod } };
        if (ty[0] == '(') return leaf(ty, .tuple);
        if (!std.ascii.isUpper(ty[0])) return leaf(ty, .type_var);
        var name = ty;
        if (std.mem.indexOfScalar(u8, name, '(')) |p| name = std.mem.trim(u8, name[0..p], " ");
        var mod = t.mod;
        if (std.mem.lastIndexOfScalar(u8, name, '.')) |dot| {
            mod = w.moduleOf(t.mod, name[0..dot]) orelse return leaf(ty, .unknown_module);
            name = name[dot + 1 ..];
        } else {
            for (scalars) |s| if (std.mem.eql(u8, name, s)) return .{ .scalar = ty };
        }
        if (aliasNamed(mod.aliases, name)) |al| return w.shapeAt(.{ .text = al.body, .mod = mod }, depth + 1);
        for (mod.nominal) |n| if (std.mem.eql(u8, n, name)) return leaf(ty, .nominal);
        if (mod == t.mod) {
            // `import Auth exposing [State]`: `State` is Auth's.
            for (t.mod.imports) |imp| {
                const im = importOf(imp);
                if (!exposes(im.exposing, name)) continue;
                const m = w.moduleOf(t.mod, im.as) orelse return leaf(ty, .unknown_module);
                return w.shapeAt(.{ .text = name, .mod = m }, depth + 1);
            }
        }
        if (mod != t.mod) for (scalars) |s| if (std.mem.eql(u8, name, s)) return .{ .scalar = ty };
        const builtins = [_][]const u8{ "Dict", "Set", "Box", "Try", "Result" };
        for (builtins) |b| if (std.mem.eql(u8, name, b)) return leaf(ty, .builtin);
        return leaf(ty, .unknown_type);
    }

    /// The record fields of a type, or null (the language server's completion).
    pub fn fieldsOf(w: *Walker, t: TypeRef) ?[]const FieldRef {
        return switch (w.shape(t)) {
            .record => |r| r.fields,
            else => null,
        };
    }

    /// The type of argument `arg` of the tag `tag` in a tag union type, or null (the
    /// language server's hover of a `{:case}` payload).
    pub fn tagArg(w: *Walker, t: TypeRef, tag: []const u8, arg: u32) ?TypeRef {
        const l = switch (w.shape(t)) {
            .leaf => |l| l,
            else => return null,
        };
        if (l.why != .tags) return null;
        const close = closeOf(l.text, 0) orelse return null;
        var it = TopSplit{ .text = l.text[1..close] };
        while (it.next()) |item| {
            const p = std.mem.indexOfScalar(u8, item, '(') orelse continue;
            if (!std.mem.eql(u8, std.mem.trim(u8, item[0..p], " \t\r\n"), tag)) continue;
            const end = closeOf(item, p) orelse return null;
            var args = TopSplit{ .text = item[p + 1 .. end] };
            var k: u32 = 0;
            while (args.next()) |x| : (k += 1) if (k == arg) return .{ .text = x, .mod = l.mod.? };
            return null;
        }
        return null;
    }

    /// The type of the items of a `List(T)`, or null.
    pub fn itemType(w: *Walker, t: TypeRef) ?TypeRef {
        return switch (w.shape(t)) {
            .list => |x| x,
            else => null,
        };
    }
};

/// The index of the bracket that closes the one at `open`.
fn closeOf(text: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    for (text[open..], open..) |c, k| switch (c) {
        '(', '[', '{' => depth += 1,
        ')', ']', '}' => {
            depth -|= 1;
            if (depth == 0) return k;
        },
        else => {},
    };
    return null;
}

/// The comma-separated parts of `text` at bracket depth 0, trimmed; empty parts skipped.
pub const TopSplit = struct {
    text: []const u8,
    i: usize = 0,
    pub fn next(s: *TopSplit) ?[]const u8 {
        while (s.i < s.text.len) {
            const start = s.i;
            var depth: usize = 0;
            while (s.i < s.text.len) : (s.i += 1) switch (s.text[s.i]) {
                '(', '[', '{' => depth += 1,
                ')', ']', '}' => depth -|= 1,
                ',' => if (depth == 0) break,
                else => {},
            };
            const part = std.mem.trim(u8, s.text[start..s.i], " \t\r\n");
            if (s.i < s.text.len) s.i += 1;
            if (part.len > 0) return part;
        }
        return null;
    }
};

/// `dir/`, or "" for the current directory (a file next to `app.roc` is `X.roc`).
fn dirPrefix(a: Allocator, dir: []const u8) ![]const u8 {
    if (std.mem.eql(u8, dir, ".")) return "";
    return std.fmt.allocPrint(a, "{s}/", .{dir});
}

fn leaf(text: []const u8, why: Why) Shape {
    return .{ .leaf = .{ .text = text, .why = why } };
}

/// The type of a field text: `U16` of `U16 ?? 8080`.
fn typeText(text: []const u8) []const u8 {
    var ty = std.mem.trim(u8, text, " \t\r\n");
    var depth: usize = 0;
    for (ty, 0..) |c, k| switch (c) {
        '(', '[', '{' => depth += 1,
        ')', ']', '}' => depth -|= 1,
        '?' => if (depth == 0 and k + 1 < ty.len and ty[k + 1] == '?') {
            ty = std.mem.trim(u8, ty[0..k], " \t\r\n");
            break;
        },
        else => {},
    };
    return ty;
}

/// A `->` or `=>` outside brackets: a function type.
fn topArrow(ty: []const u8) bool {
    var depth: usize = 0;
    for (ty, 0..) |c, k| switch (c) {
        '(', '[', '{' => depth += 1,
        ')', ']', '}' => depth -|= 1,
        '>' => if (depth == 0 and k > 0 and (ty[k - 1] == '-' or ty[k - 1] == '=')) return true,
        else => {},
    };
    return false;
}

pub fn aliasNamed(aliases: []const parse.Alias, name: []const u8) ?parse.Alias {
    for (aliases) |al| {
        if (std.mem.eql(u8, al.name, name)) return al;
        if (al.name.len > name.len and std.mem.startsWith(u8, al.name, name) and al.name[name.len] == '(') return al;
    }
    return null;
}

const Import = struct { module: []const u8, as: []const u8, exposing: []const u8 };

/// `import core.Lens as L exposing [x]`: module `core.Lens`, name `L`, `[x]`.
fn importOf(line: []const u8) Import {
    var rest = std.mem.trim(u8, line["import ".len..], " \t\r");
    var exposing: []const u8 = "";
    if (std.mem.indexOf(u8, rest, " exposing")) |e| {
        exposing = rest[e + " exposing".len ..];
        rest = std.mem.trim(u8, rest[0..e], " ");
    }
    if (std.mem.indexOf(u8, rest, " as ")) |e| return .{ .module = std.mem.trim(u8, rest[0..e], " "), .as = std.mem.trim(u8, rest[e + 4 ..], " "), .exposing = exposing };
    return .{ .module = rest, .as = importsm.lastPart(rest), .exposing = exposing };
}

fn exposes(list: []const u8, name: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, list, "[], \t");
    while (it.next()) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

pub const Field = struct { name: []const u8, ty: []const u8, optional: bool };

/// The fields of a record type text: `{ a : T, b ?: U, c : V ?? d, ..r }`. `open` is
/// true with a `..` part. Null: not a record.
pub fn recordFields(a: Allocator, ty: []const u8) !?struct { fields: []Field, open: bool } {
    const t = std.mem.trim(u8, ty, " \t\r\n");
    if (t.len < 2 or t[0] != '{' or t[t.len - 1] != '}') return null;
    var out: std.ArrayList(Field) = .empty;
    var open = false;
    const inner = t[1 .. t.len - 1];
    var depth: usize = 0;
    var start: usize = 0;
    var k: usize = 0;
    while (k <= inner.len) : (k += 1) {
        const c: u8 = if (k < inner.len) inner[k] else ',';
        switch (c) {
            '(', '[', '{' => depth += 1,
            ')', ']', '}' => depth -|= 1,
            // A comment runs to the end of its line.
            '#' => k = std.mem.indexOfScalarPos(u8, inner, k, '\n') orelse inner.len - 1,
            ',' => if (depth == 0) {
                const part = noComments(inner[start..k]);
                start = k + 1;
                if (part.len == 0) continue;
                if (std.mem.startsWith(u8, part, "..")) {
                    open = true;
                    continue;
                }
                const colon = std.mem.indexOfScalar(u8, part, ':') orelse return null;
                var name = std.mem.trim(u8, part[0..colon], " \t");
                var optional = false;
                if (std.mem.endsWith(u8, name, "?")) {
                    name = std.mem.trim(u8, name[0 .. name.len - 1], " \t");
                    optional = true;
                }
                try out.append(a, .{ .name = name, .ty = std.mem.trim(u8, part[colon + 1 ..], " \t\r\n"), .optional = optional });
            },
            else => {},
        }
    }
    return .{ .fields = try out.toOwnedSlice(a), .open = open };
}

/// A field text without the comment lines before it and the comment after it.
fn noComments(text: []const u8) []const u8 {
    var t = std.mem.trim(u8, text, " \t\r\n");
    while (t.len > 0 and t[0] == '#') {
        const nl = std.mem.indexOfScalar(u8, t, '\n') orelse return "";
        t = std.mem.trim(u8, t[nl + 1 ..], " \t\r\n");
    }
    if (std.mem.indexOfScalar(u8, t, '#')) |h| t = std.mem.trim(u8, t[0..h], " \t\r\n");
    return t;
}

// ---- the path set of a model ----

/// One path of a model: `todos`, `todos[]` (an item), `todos[].title`.
pub const Entry = struct {
    path: []const u8,
    /// The type text as written.
    ty: []const u8,
    kind: union(enum) {
        record: bool, // open
        list,
        scalar,
        leaf: Why,
    },
    /// The path of the parent entry ("" for a root field; the list for an item).
    parent: []const u8,
    /// The last field name ("" for an item).
    name: []const u8,
};

/// Every path of a model, as a flat set. The root is the entry with path "".
pub const Paths = struct {
    model: []const u8,
    entries: []const Entry,
    index: std.StringHashMapUnmanaged(usize),

    pub fn get(p: *const Paths, path: []const u8) ?*const Entry {
        const k = p.index.get(path) orelse return null;
        return &p.entries[k];
    }

    /// The field names under `parent`, in source order.
    pub fn children(p: *const Paths, a: Allocator, parent: []const u8) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (p.entries) |e| if (e.path.len > 0 and e.name.len > 0 and std.mem.eql(u8, e.parent, parent)) try out.append(a, e.name);
        return out.items;
    }

    pub const Lookup = union(enum) {
        /// The path, as an entry path (`todos[].done` for `todos.done`).
        found: []const u8,
        /// No field `name` under `at`.
        missing: struct { at: []const u8, name: []const u8 },
        /// `[]` on a path that is not a list.
        not_list: []const u8,
        /// A field of a scalar.
        no_fields: []const u8,
        /// Under a leaf the walk does not open: not checked.
        unread: struct { at: []const u8, why: Why },
    };

    /// A label path (`todos.done`, `rows[].tags`, `shared.auth`) against the set. A
    /// field of a list is a field of its items (docs/BOINK_WRITES.md 3.7: `[]` is left
    /// out as a place).
    pub fn lookup(p: *const Paths, a: Allocator, label: []const u8) !Lookup {
        var cur: []const u8 = "";
        var it = std.mem.splitScalar(u8, label, '.');
        while (it.next()) |seg_in| {
            var seg = seg_in;
            var items: usize = 0;
            while (std.mem.endsWith(u8, seg, "[]")) {
                seg = seg[0 .. seg.len - 2];
                items += 1;
            }
            // An empty name (`rows.[].n`, `a..b`) is not a path; only a first `[]` has
            // no name before it.
            if (seg.len == 0 and (items == 0 or seg_in.ptr != label.ptr)) return .{ .missing = .{ .at = cur, .name = seg_in } };
            if (seg.len > 0) {
                // Into the items of a list, then the field.
                while (true) {
                    const e = p.get(cur) orelse return .{ .missing = .{ .at = cur, .name = seg } };
                    switch (e.kind) {
                        .list => cur = try std.fmt.allocPrint(a, "{s}[]", .{cur}),
                        .scalar => return .{ .no_fields = cur },
                        .leaf => |why| return .{ .unread = .{ .at = cur, .why = why } },
                        .record => |open| {
                            const next = if (cur.len == 0) seg else try std.fmt.allocPrint(a, "{s}.{s}", .{ cur, seg });
                            if (p.get(next) == null) {
                                if (open) return .{ .unread = .{ .at = cur, .why = .open_record } };
                                return .{ .missing = .{ .at = cur, .name = seg } };
                            }
                            cur = next;
                            break;
                        },
                    }
                }
            }
            for (0..items) |_| {
                const e = p.get(cur).?;
                switch (e.kind) {
                    .list => cur = try std.fmt.allocPrint(a, "{s}[]", .{cur}),
                    .leaf => |why| return .{ .unread = .{ .at = cur, .why = why } },
                    else => return .{ .not_list = cur },
                }
            }
        }
        return .{ .found = cur };
    }
};

/// The path set of type `model` of module `m` from the script scan. This is the one
/// source of the paths: another source must give the same `Paths`.
pub fn modelPaths(w: *Walker, m: *const Mod, model: []const u8) !Paths {
    var b: Build = .{ .w = w };
    try b.walk(.{ .text = model, .mod = m }, "", "", "", 0);
    var index: std.StringHashMapUnmanaged(usize) = .empty;
    for (b.out.items, 0..) |e, k| try index.put(w.a, e.path, k);
    return .{ .model = model, .entries = b.out.items, .index = index };
}

const Build = struct {
    w: *Walker,
    out: std.ArrayList(Entry) = .empty,

    fn walk(b: *Build, t: TypeRef, path: []const u8, parent: []const u8, name: []const u8, depth: u32) !void {
        const a = b.w.a;
        const s = if (depth > 16) leaf(t.text, .too_deep) else b.w.shape(t);
        const ty = std.mem.trim(u8, t.text, " \t\r\n");
        switch (s) {
            .scalar => try b.out.append(a, .{ .path = path, .ty = ty, .kind = .scalar, .parent = parent, .name = name }),
            .leaf => |l| try b.out.append(a, .{ .path = path, .ty = ty, .kind = .{ .leaf = l.why }, .parent = parent, .name = name }),
            .list => |item| {
                try b.out.append(a, .{ .path = path, .ty = ty, .kind = .list, .parent = parent, .name = name });
                try b.walk(item, try std.fmt.allocPrint(a, "{s}[]", .{path}), path, "", depth + 1);
            },
            .record => |r| {
                try b.out.append(a, .{ .path = path, .ty = ty, .kind = .{ .record = r.open }, .parent = parent, .name = name });
                for (r.fields) |f| {
                    const p = if (path.len == 0) f.field.name else try std.fmt.allocPrint(a, "{s}.{s}", .{ path, f.field.name });
                    try b.walk(.{ .text = f.field.ty, .mod = f.mod }, p, path, f.field.name, depth + 1);
                }
            },
        }
    }
};

// ---- tests ----

const testing = std.testing;

const Files = struct {
    files: []const [2][]const u8,
    fn read(ctx: *anyopaque, path: []const u8) ?[]const u8 {
        const f: *const Files = @ptrCast(@alignCast(ctx));
        for (f.files) |x| if (std.mem.eql(u8, x[0], path)) return x[1];
        return null;
    }
};

fn pathsText(a: Allocator, files: []const [2][]const u8) ![]const u8 {
    var fs: Files = .{ .files = files };
    var w: Walker = .{ .a = a, .loader = .{ .ctx = &fs, .read = Files.read } };
    const m = w.load(files[0][0], "").?;
    const ps = try modelPaths(&w, m, "Model");
    var out: std.ArrayList(u8) = .empty;
    for (ps.entries[1..]) |e| {
        try out.print(a, "{s} : {s}", .{ e.path, e.ty });
        switch (e.kind) {
            .leaf => |why| try out.print(a, " <{s}>", .{@tagName(why)}),
            else => {},
        }
        try out.append(a, '\n');
    }
    return out.items;
}

test "model paths: nested records, lists, aliases (TodoMVC)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        "app [Model, init!, view] { pf: platform \"p/main.roc\" }\n" ++
        "\n" ++
        "Todo : { id : Str, title : Str, done : Bool }\n" ++
        "\n" ++
        "Model : {\n" ++
        "\t# The list, with a comment: a, b\n" ++
        "\ttodos : List(Todo),\n" ++
        "\tdraft : Str, # the input\n" ++
        "\tgrid : List(List(U8)),\n" ++
        "}\n" ++
        "\n" ++
        "view = 1\n" ++
        "";
    try testing.expectEqualStrings(
        \\todos : List(Todo)
        \\todos[] : Todo
        \\todos[].id : Str
        \\todos[].title : Str
        \\todos[].done : Bool
        \\draft : Str
        \\grid : List(List(U8))
        \\grid[] : List(U8)
        \\grid[][] : U8
        \\
    , try pathsText(arena.allocator(), &.{.{ "d/app.roc", app }}));
}

test "model paths: package modules, aliases in a type block, exposed names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        "app [Model, init!, view] {\n" ++
        "\tcore: \"../pk/core/main.roc\",\n" ++
        "\tpf: platform \"p/main.roc\",\n" ++
        "}\n" ++
        "\n" ++
        "import core.Theme\n" ++
        "import Auth exposing [User]\n" ++
        "import Shop as S\n" ++
        "\n" ++
        "Model : { theme : Theme.Colors, auth : Auth.State, me : User, cart : S.Cart }\n" ++
        "";
    const theme =
        "Theme :: [].{\n" ++
        "\tColors : {\n" ++
        "\t\tfg : Str,\n" ++
        "\t\tbg : Str,\n" ++
        "\t}\n" ++
        "\n" ++
        "\tdark : Colors\n" ++
        "}\n" ++
        "";
    const auth =
        "Auth :: [].{\n" ++
        "\tState : { user : User, token : Str }\n" ++
        "\tUser : { name : Str }\n" ++
        "\tSecret := Str\n" ++
        "}\n" ++
        "";
    const shop = "Cart : { n : U64 }\n";
    try testing.expectEqualStrings(
        \\theme : Theme.Colors
        \\theme.fg : Str
        \\theme.bg : Str
        \\auth : Auth.State
        \\auth.user : User
        \\auth.user.name : Str
        \\auth.token : Str
        \\me : User
        \\me.name : Str
        \\cart : S.Cart
        \\cart.n : U64
        \\
    , try pathsText(arena.allocator(), &.{ .{ "d/app.roc", app }, .{ "d/../pk/core/Theme.roc", theme }, .{ "d/Auth.roc", auth }, .{ "d/Shop.roc", shop } }));
}

test "model paths: optional and default fields, leaves the walk does not open" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        \\app [Model] { pf: platform "p/main.roc" }
        \\
        \\Mode := [All, Active]
        \\Pair(a) : { x : a, y : a }
        \\
        \\Model : { left ?: U64, port : U16 ?? 8080, mode : Mode, tag : [On, Off(Str)], pair : (Str, U64), poly : Pair(Str), f : Str -> Str, d : Dict(Str, U64), ext : { a : Str, ..r }, gone : Missing.T }
        \\
    ;
    try testing.expectEqualStrings(
        \\left : U64
        \\port : U16 ?? 8080
        \\mode : Mode <nominal>
        \\tag : [On, Off(Str)] <tags>
        \\pair : (Str, U64) <tuple>
        \\poly : Pair(Str)
        \\poly.x : a <type_var>
        \\poly.y : a <type_var>
        \\f : Str -> Str <function>
        \\d : Dict(Str, U64) <builtin>
        \\ext : { a : Str, ..r }
        \\ext.a : Str
        \\gone : Missing.T <unknown_module>
        \\
    , try pathsText(arena.allocator(), &.{.{ "d/app.roc", app }}));
}

test "path lookup: list items, `[]`, missing fields, leaves" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app =
        \\app [Model] { pf: platform "p/main.roc" }
        \\
        \\Model : { rows : List({ n : I64, tags : List(Str) }), sel : Str, mode : [A, B], ext : { a : Str, ..r } }
        \\
    ;
    var fs: Files = .{ .files = &.{.{ "app.roc", app }} };
    var w: Walker = .{ .a = a, .loader = .{ .ctx = &fs, .read = Files.read } };
    const ps = try modelPaths(&w, w.load("app.roc", "").?, "Model");
    try testing.expectEqualStrings("rows[].n", (try ps.lookup(a, "rows.n")).found);
    try testing.expectEqualStrings("rows[].n", (try ps.lookup(a, "rows[].n")).found);
    try testing.expectEqualStrings("rows[].tags[]", (try ps.lookup(a, "rows[].tags[]")).found);
    try testing.expectEqualStrings("rows[]", (try ps.lookup(a, "rows[]")).found);
    try testing.expectEqualStrings("[]", (try ps.lookup(a, "rows.[].n")).missing.name);
    const miss = (try ps.lookup(a, "rows.m")).missing;
    try testing.expectEqualStrings("rows[]", miss.at);
    try testing.expectEqualStrings("m", miss.name);
    try testing.expectEqualStrings("sel", (try ps.lookup(a, "sel[]")).not_list);
    try testing.expectEqualStrings("sel", (try ps.lookup(a, "sel.x")).no_fields);
    try testing.expectEqual(Why.tags, (try ps.lookup(a, "mode.x")).unread.why);
    try testing.expectEqual(Why.open_record, (try ps.lookup(a, "ext.b")).unread.why);
    try testing.expectEqualStrings("ext.a", (try ps.lookup(a, "ext.a")).found);
    try testing.expectEqualStrings("", (try ps.lookup(a, "nope")).missing.at);
    try testing.expectEqualDeep(@as([]const []const u8, &.{ "rows", "sel", "mode", "ext" }), try ps.children(a, ""));
}
