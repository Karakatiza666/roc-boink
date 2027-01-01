//! `boink migrate` (docs/SCRIPT_MODULE_DESIGN.md 6.1): rewrites `<script module>` to the
//! new form in place. Known names (known.zig) go to the normal script, the rest of the block
//! is `<script public>`, and an alias that another file names goes to `<script public>`.
//! Only the script blocks are read, so a file with an error in its markup migrates too.
//! A second run changes nothing.

const std = @import("std");
const sortm = @import("sort.zig");
const app_pathm = @import("app_path.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const parse = @import("parse.zig");
const diagm = @import("diag.zig");
const known = @import("known.zig");
const routes = @import("routes.zig");
const runner = @import("runner.zig");

pub const usage_line = "boink migrate [--check] [--library] [DIR ...]";

pub const Kind = enum { boink, roc, plugin };

pub const Input = struct {
    /// The path as the report shows it.
    path: []const u8,
    /// The file on disk (a link's target): a file that several paths name changes once.
    key: []const u8,
    text: []const u8,
    kind: Kind,
};

pub const Options = struct {
    /// `--library`: each alias that is no known type goes to `<script public>`.
    library: bool = false,
};

/// What happened to the export block of a file (the counts of the design, 6.2).
pub const Outcome = enum { none, block_gone, word, new_block };

pub const Changed = struct {
    path: []const u8,
    key: []const u8,
    text: []const u8,
    outcome: Outcome,
    what: []const u8,
};

pub const Result = struct {
    changed: []const Changed,
    /// Clashes, files that were not read, directories with no app.roc: one line each.
    notes: []const []const u8,
    /// Aliases of normal scripts that stay there: private after the switch.
    private_aliases: usize,
};

// ---- script blocks ----

const Block = struct {
    /// `<` of `<script`, `>` of the tag, `<` of `</script>`.
    open: usize,
    gt: usize,
    close: usize,
    module: bool,
    /// The word `module` or `public` in the tag: its offset and length (0 for a normal script).
    word_at: usize = 0,
    word_len: usize = 0,
    component: bool = false,
    model: []const u8 = "Model",
};

/// The attributes of the tag `src[open..gt]`.
fn tagOf(src: []const u8, open: usize, gt: usize, close: usize) Block {
    var b: Block = .{ .open = open, .gt = gt, .close = close, .module = false };
    var p = open + "<script".len;
    while (p < gt) {
        while (p < gt and std.ascii.isWhitespace(src[p])) p += 1;
        const s = p;
        while (p < gt and !std.ascii.isWhitespace(src[p])) p += 1;
        const t = src[s..p];
        if (std.mem.eql(u8, t, "module") or std.mem.eql(u8, t, "public")) {
            b.module = true;
            b.word_at = s;
            b.word_len = t.len;
        } else if (std.mem.eql(u8, t, "component")) {
            b.component = true;
        } else if (std.mem.startsWith(u8, t, "model=\"") and t.len > 8) {
            b.model = t[7 .. t.len - 1];
        }
    }
    if (b.component and std.mem.eql(u8, b.model, "Model")) b.model = "Binds";
    return b;
}

const Blocks = struct { normal: ?Block = null, public: ?Block = null };
const Scanned = union(enum) { ok: Blocks, err: []const u8 };

/// The script blocks of a `.boink` file, read as the language server does (`scanModule`): the
/// text up to the last `</script>` through the parser. When that fails, the line scan.
fn blocksOf(a: Allocator, src: []const u8, kind: Kind) !Scanned {
    if (kind == .boink) boink: {
        const last = std.mem.lastIndexOf(u8, src, "</script>") orelse return .{ .ok = .{} };
        const head = src[0 .. last + "</script>".len];
        var d: diagm.Diag = .{ .gpa = a, .file = "", .src = head };
        var ps: parse.Parser = .{ .src = head, .gpa = a, .diag = &d };
        const file = ps.parseFile() catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => break :boink,
        };
        var out: Blocks = .{};
        for (file.scripts) |s| {
            const open = std.mem.lastIndexOf(u8, src[0..s.body.start], "<script") orelse continue;
            const b = tagOf(src, open, s.body.start - 1, s.body.end);
            if (b.module) out.public = b else out.normal = b;
        }
        return .{ .ok = out };
    }
    return lineScan(src, kind == .plugin);
}

/// Script blocks whose tag starts a line and has `lang="roc"`. Script bodies and HTML
/// comments are skipped; in a plugin's file (markdown) also fenced code blocks.
fn lineScan(src: []const u8, fences: bool) Scanned {
    var out: Blocks = .{};
    var p: usize = 0;
    var fence: ?u8 = null;
    while (p < src.len) {
        const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
        const line = src[p..nl];
        const t = std.mem.trimStart(u8, line, " ");
        if (fences and line.len - t.len < 4 and (std.mem.startsWith(u8, t, "```") or std.mem.startsWith(u8, t, "~~~"))) {
            if (fence == null) fence = t[0] else if (fence.? == t[0]) fence = null;
        } else if (fence == null and std.mem.startsWith(u8, line, "<!--")) {
            const e = std.mem.indexOfPos(u8, src, p, "-->") orelse return .{ .err = "an HTML comment has no `-->`" };
            p = std.mem.indexOfScalarPos(u8, src, e, '\n') orelse src.len;
            p = @min(src.len, p + 1);
            continue;
        } else if (fence == null and std.mem.startsWith(u8, line, "<script") and line.len > 7 and (line[7] == '>' or std.ascii.isWhitespace(line[7]))) {
            const gt = std.mem.indexOfScalarPos(u8, src, p, '>') orelse return .{ .err = "`<script` has no `>`" };
            if (std.mem.indexOf(u8, src[p..gt], "lang=\"roc\"") != null) {
                const close = std.mem.indexOfPos(u8, src, gt, "</script>") orelse return .{ .err = "`<script>` has no `</script>`" };
                const b = tagOf(src, p, gt, close);
                if (b.module) {
                    if (out.public != null) return .{ .err = "a second export script" };
                    out.public = b;
                } else {
                    if (out.normal != null) return .{ .err = "a second `<script>`" };
                    out.normal = b;
                }
                p = std.mem.indexOfScalarPos(u8, src, close, '\n') orelse src.len;
                p = @min(src.len, p + 1);
                continue;
            }
        }
        p = @min(src.len, nl + 1);
    }
    return .{ .ok = out };
}

// ---- the definitions of a script body ----

const LineKind = enum { blank, comment, head, body };
const UnitKind = enum { import, value, annotation, alias, nominal, expect };
const Head = struct { kind: UnitKind, name: []const u8 };

/// A line at the indentation of its script that starts an item (the rule of gen.zig `col0`), else what the line is.
fn classify(raw: []const u8) union(LineKind) { blank, comment, head: Head, body } {
    const line = std.mem.trimEnd(u8, raw, "\r\n");
    if (std.mem.trim(u8, line, " \t").len == 0) return .blank;
    if (line[0] == '#') return .comment;
    if (!(std.ascii.isAlphabetic(line[0]) or line[0] == '_')) return .body;
    var q: usize = 0;
    while (q < line.len and (std.ascii.isAlphanumeric(line[q]) or line[q] == '_' or line[q] == '!')) q += 1;
    // `name!=x` is `name != x`.
    if (q > 0 and q < line.len and line[q - 1] == '!' and line[q] == '=') q -= 1;
    const name = line[0..q];
    if (std.mem.eql(u8, name, "import")) return .{ .head = .{ .kind = .import, .name = name } };
    if (std.mem.eql(u8, name, "expect")) return .{ .head = .{ .kind = .expect, .name = name } };
    const upper = std.ascii.isUpper(line[0]);
    if (upper and q < line.len and line[q] == '(') q = (std.mem.indexOfScalarPos(u8, line, q, ')') orelse return .body) + 1;
    while (q < line.len and (line[q] == ' ' or line[q] == '\t')) q += 1;
    if (q == line.len) return .body;
    if (line[q] == ':') {
        if (!upper) return .{ .head = .{ .kind = .annotation, .name = name } };
        const nominal = q + 1 < line.len and (line[q + 1] == '=' or line[q + 1] == ':');
        return .{ .head = .{ .kind = if (nominal) .nominal else .alias, .name = name } };
    }
    if (line[q] != '=' or upper) return .body;
    if (q + 1 < line.len and (line[q + 1] == '=' or line[q + 1] == '>')) return .body;
    return .{ .head = .{ .kind = .value, .name = name } };
}

const Unit = struct {
    kind: UnitKind,
    name: []const u8,
    /// Line indexes: its blank lines before, its comments above, its head, the end of its
    /// own lines, the end of the comments under it that have a blank line under them.
    pre: usize,
    lead: usize,
    head: usize,
    trail_end: usize,
};

const Body = struct {
    /// The rest of the tag line, with its line end.
    first: []const u8,
    /// The indentation of the script (`parse.indentOf`).
    indent: []const u8,
    lines: []const []const u8,
    /// The text after the last line end, before `</script>`.
    tail: []const u8,
    units: []const Unit,
    /// Lines [0, prefix_end) stand before the first unit and belong to none.
    prefix_end: usize,
    /// The prefix has code that is no item (not a comment).
    prefix_code: bool,

    fn text(b: Body, a: Allocator, from: usize, to: usize) ![]const u8 {
        return std.mem.concat(a, u8, b.lines[from..to]);
    }

    fn unitText(b: Body, a: Allocator, u: Unit) ![]const u8 {
        return b.text(a, u.lead, u.trail_end);
    }

    /// `unitText` with the indentation of the script `to`, and a line end.
    fn unitFor(b: Body, a: Allocator, u: Unit, to: Body, nl: []const u8) ![]const u8 {
        const lines = try a.dupe([]const u8, b.lines[u.lead..u.trail_end]);
        for (lines) |*l| if (classify(l.*) != .blank and std.mem.startsWith(u8, l.*, b.indent)) {
            l.* = try std.mem.concat(a, u8, &.{ to.indent, l.*[b.indent.len..] });
        };
        return withNl(a, try std.mem.concat(a, u8, lines), nl);
    }
};

fn splitBody(a: Allocator, body: []const u8) !Body {
    var first: []const u8 = "";
    var rest = body;
    if (std.mem.indexOfScalar(u8, body, '\n')) |nl| if (std.mem.trim(u8, body[0..nl], " \t\r").len == 0) {
        first = body[0 .. nl + 1];
        rest = body[nl + 1 ..];
    };
    var lines: std.ArrayList([]const u8) = .empty;
    var p: usize = 0;
    while (std.mem.indexOfScalarPos(u8, rest, p, '\n')) |nl| {
        try lines.append(a, rest[p .. nl + 1]);
        p = nl + 1;
    }
    const n = lines.items.len;
    const indent = if (parse.indentOf(rest, .{ .start = 0, .end = @intCast(rest.len) })) |s| s.text(rest) else "";
    var kinds = try a.alloc(LineKind, n);
    var heads = try a.alloc(?Head, n);
    for (lines.items, 0..) |l, k| switch (classify(if (std.mem.startsWith(u8, l, indent)) l[indent.len..] else l)) {
        .head => |h| {
            kinds[k] = .head;
            heads[k] = h;
        },
        inline else => |_, tag| {
            kinds[k] = tag;
            heads[k] = null;
        },
    };
    var units: std.ArrayList(Unit) = .empty;
    var k: usize = 0;
    var last_end: usize = 0;
    while (k < n) : (k += 1) {
        if (kinds[k] != .head) continue;
        // Comments that touch the head from above.
        var lead = k;
        while (lead > last_end and kinds[lead - 1] == .comment) lead -= 1;
        var pre = lead;
        while (pre > last_end and kinds[pre - 1] == .blank) pre -= 1;
        // The unit before gets the comments with a blank line under them.
        if (units.items.len > 0) {
            const prev = &units.items[units.items.len - 1];
            var t = prev.trail_end;
            var j = prev.trail_end;
            while (j < lead) : (j += 1) if (kinds[j] == .comment) {
                t = j + 1;
            };
            prev.trail_end = t;
            if (pre < t) pre = t;
        }
        // Its own lines: to the last code line before the next head.
        var end = k + 1;
        var j = k + 1;
        while (j < n and kinds[j] != .head) : (j += 1) if (kinds[j] == .body) {
            end = j + 1;
        };
        try units.append(a, .{ .kind = heads[k].?.kind, .name = heads[k].?.name, .pre = pre, .lead = lead, .head = k, .trail_end = end });
        last_end = end;
    }
    // The last unit keeps the comments under it.
    if (units.items.len > 0) {
        const prev = &units.items[units.items.len - 1];
        var j = prev.trail_end;
        while (j < n) : (j += 1) if (kinds[j] == .comment) {
            prev.trail_end = j + 1;
        };
    }
    // An annotation and the definition of its name are one unit.
    var merged: std.ArrayList(Unit) = .empty;
    var u: usize = 0;
    while (u < units.items.len) : (u += 1) {
        var x = units.items[u];
        if (x.kind == .annotation and u + 1 < units.items.len and units.items[u + 1].kind == .value and std.mem.eql(u8, units.items[u + 1].name, x.name)) {
            x.kind = .value;
            x.trail_end = units.items[u + 1].trail_end;
            u += 1;
        }
        try merged.append(a, x);
    }
    const prefix_end = if (merged.items.len > 0) merged.items[0].pre else n;
    var code = false;
    for (kinds[0..prefix_end]) |kk| if (kk == .body) {
        code = true;
    };
    return .{ .first = first, .indent = indent, .lines = lines.items, .tail = rest[p..], .units = merged.items, .prefix_end = prefix_end, .prefix_code = code };
}

/// The body again: the units in `keep`, `imports` after the last kept import (or at the top),
/// and `append` at the end, each after a blank line.
fn rebuild(a: Allocator, b: Body, keep: []const bool, imports: []const u8, append: []const []const u8, nl: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, b.first);
    var last_import: ?usize = null;
    for (b.units, 0..) |u, k| if (keep[k] and u.kind == .import) {
        last_import = k;
    };
    var content = false;
    for (b.lines[0..b.prefix_end]) |l| if (std.mem.trim(u8, l, " \t\r\n").len > 0) {
        content = true;
    };
    var any_kept = false;
    for (keep) |x| any_kept = any_kept or x;
    if (last_import == null and imports.len > 0) {
        try out.appendSlice(a, imports);
        if (content or any_kept or append.len > 0) try out.appendSlice(a, nl);
    }
    try out.appendSlice(a, try b.text(a, 0, b.prefix_end));
    var emitted = false;
    for (b.units, 0..) |u, k| {
        if (!keep[k]) continue;
        const pre_from = if (emitted) u.pre else b.units[0].pre;
        const pre_to = if (emitted) u.lead else b.units[0].lead;
        try out.appendSlice(a, try b.text(a, pre_from, pre_to));
        try out.appendSlice(a, try b.unitText(a, u));
        if (last_import == k) try out.appendSlice(a, imports);
        emitted = true;
        content = true;
    }
    for (append) |c| {
        if (content) try out.appendSlice(a, nl);
        try out.appendSlice(a, c);
        content = true;
    }
    const post = if (b.units.len > 0) b.units[b.units.len - 1].trail_end else b.lines.len;
    try out.appendSlice(a, try b.text(a, @max(post, b.prefix_end), b.lines.len));
    try out.appendSlice(a, b.tail);
    return out.items;
}

fn withNl(a: Allocator, s: []const u8, nl: []const u8) ![]const u8 {
    if (s.len == 0 or s[s.len - 1] == '\n') return s;
    return std.mem.concat(a, u8, &.{ s, nl });
}

/// `Q.A` in code (not in a string or a comment) with `Q` == `module` and `A` in `names`
/// becomes `A`. The count of changes in `n`.
fn unqualify(a: Allocator, text: []const u8, module: []const u8, names: []const []const u8, n: *usize) ![]const u8 {
    if (module.len == 0 or names.len == 0) return text;
    var out: std.ArrayList(u8) = .empty;
    var p: usize = 0;
    while (p < text.len) {
        const c = text[p];
        if (c == '#') {
            const e = std.mem.indexOfScalarPos(u8, text, p, '\n') orelse text.len;
            try out.appendSlice(a, text[p..e]);
            p = e;
        } else if (c == '"') {
            const multi = std.mem.startsWith(u8, text[p..], "\"\"\"");
            var e = p + if (multi) @as(usize, 3) else 1;
            while (e < text.len) {
                if (multi) {
                    if (std.mem.startsWith(u8, text[e..], "\"\"\"")) {
                        e += 3;
                        break;
                    }
                    e += 1;
                } else if (text[e] == '\\') {
                    e += 2;
                } else if (text[e] == '"' or text[e] == '\n') {
                    e += 1;
                    break;
                } else e += 1;
            }
            e = @min(e, text.len);
            try out.appendSlice(a, text[p..e]);
            p = e;
        } else if (isIdent(c) and (p == 0 or !(isIdent(text[p - 1]) or text[p - 1] == '.'))) {
            var e = p;
            while (e < text.len and isIdent(text[e])) e += 1;
            if (std.mem.eql(u8, text[p..e], module) and e + 1 < text.len and text[e] == '.') {
                var f = e + 1;
                while (f < text.len and isIdent(text[f])) f += 1;
                if (inList(names, text[e + 1 .. f])) {
                    try out.appendSlice(a, text[e + 1 .. f]);
                    n.* += 1;
                    p = f;
                    continue;
                }
            }
            try out.appendSlice(a, text[p..e]);
            p = e;
        } else {
            try out.append(a, c);
            p += 1;
        }
    }
    return out.items;
}

fn isIdent(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn inList(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

// ---- files, modules and the uses of aliases ----

const Loc = struct {
    input: usize,
    /// The directory of the app's modules: a route file's app directory, else its own.
    moddir: []const u8,
    module: []const u8,
    template: bool,
    role: known.Role = .app,
    blocks: Blocks = .{},
    /// Aliases of the normal script that are no known type.
    aliases: []const []const u8 = &.{},
    /// Of those, the ones another file names.
    used: []bool = &.{},
};

fn normalize(a: Allocator, path: []const u8) ![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, path, '/');
    var abs = false;
    var first = true;
    while (it.next()) |p| {
        if (first and p.len == 0) abs = true;
        first = false;
        if (p.len == 0 or std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..") and parts.items.len > 0 and !std.mem.eql(u8, parts.items[parts.items.len - 1], "..")) {
            _ = parts.pop();
            continue;
        }
        try parts.append(a, p);
    }
    const j = try std.mem.join(a, "/", parts.items);
    if (abs) return std.mem.concat(a, u8, &.{ "/", j });
    return if (j.len == 0) "." else j;
}

fn dirOf(path: []const u8) []const u8 {
    return std.fs.path.dirname(path) orelse ".";
}

fn stemOf(path: []const u8) []const u8 {
    const base = std.fs.path.basename(path);
    return base[0 .. std.mem.indexOfScalar(u8, base, '.') orelse base.len];
}

/// The package shorthands of an app or package header: `name: "path"` and `name: platform "path"`.
fn shorthands(a: Allocator, src: []const u8) ![]const [2][]const u8 {
    var out: std.ArrayList([2][]const u8) = .empty;
    const open = std.mem.indexOfScalar(u8, src, '{') orelse return out.items;
    const close = std.mem.indexOfScalarPos(u8, src, open, '}') orelse return out.items;
    var it = std.mem.splitScalar(u8, src[open + 1 .. close], ',');
    while (it.next()) |part| {
        const colon = std.mem.indexOfScalar(u8, part, ':') orelse continue;
        const name = std.mem.trim(u8, part[0..colon], " \t\r\n");
        const q1 = std.mem.indexOfScalarPos(u8, part, colon, '"') orelse continue;
        const q2 = std.mem.indexOfScalarPos(u8, part, q1 + 1, '"') orelse continue;
        if (name.len == 0 or std.mem.indexOfAny(u8, name, " #") != null) continue;
        try out.append(a, .{ name, part[q1 + 1 .. q2] });
    }
    return out.items;
}

const Import = struct { dir: []const u8, module: []const u8, as: []const u8, exposing: []const []const u8 };

/// The `import` lines of a text, with the directory of the module that each names. `moddir` is the
/// directory of the text, or that of `app.roc` for a route file.
fn importsOf(a: Allocator, inputs: []const Input, by_path: *const std.StringHashMapUnmanaged(usize), text: []const u8, moddir: []const u8) ![]const Import {
    var out: std.ArrayList(Import) = .empty;
    const root = try nearest(a, by_path, moddir, &.{ app_pathm.name, "main.roc" });
    var heads: ?[]const [2][]const u8 = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!std.mem.startsWith(u8, line, "import ")) continue;
        const after = std.mem.trimStart(u8, line["import ".len..], " \t");
        const target = after[0 .. std.mem.indexOfAny(u8, after, " \t") orelse after.len];
        if (target.len == 0) continue;
        var dir = moddir;
        var module = target;
        if (std.mem.lastIndexOfScalar(u8, target, '/')) |slash| {
            // A path (imports.zig).
            const from = if (target[0] == '/') root orelse continue else moddir;
            module = target[slash + 1 ..];
            dir = try normalize(a, try std.mem.concat(a, u8, &.{ from, "/", target[0..slash] }));
        } else if (std.mem.indexOfScalar(u8, target, '.')) |dot| {
            const lead = target[0..dot];
            module = target[std.mem.lastIndexOfScalar(u8, target, '.').? + 1 ..];
            if (lead.len > 0 and std.ascii.isLower(lead[0])) {
                const top = root orelse continue;
                if (heads == null) heads = try headerOf(a, inputs, by_path, top);
                dir = "";
                for (heads.?) |h| if (std.mem.eql(u8, h[0], lead)) {
                    dir = try normalize(a, dirOf(try std.mem.concat(a, u8, &.{ top, "/", h[1] })));
                };
                if (dir.len == 0) continue;
            } else {
                const mid = target[0..std.mem.lastIndexOfScalar(u8, target, '.').?];
                const sub = try a.dupe(u8, mid);
                std.mem.replaceScalar(u8, sub, '.', '/');
                dir = try normalize(a, try std.mem.concat(a, u8, &.{ moddir, "/", sub }));
            }
        }
        var as = module;
        var exposing: std.ArrayList([]const u8) = .empty;
        const rest = after[target.len..];
        var r = std.mem.tokenizeAny(u8, rest, " \t[],");
        while (r.next()) |t| {
            if (std.mem.eql(u8, t, "as")) {
                as = r.next() orelse as;
            } else if (std.mem.eql(u8, t, "exposing")) {
                while (r.next()) |x| {
                    if (x[0] == '#') break;
                    try exposing.append(a, x);
                }
            }
        }
        try out.append(a, .{ .dir = dir, .module = module, .as = as, .exposing = exposing.items });
    }
    return out.items;
}

fn headerOf(a: Allocator, inputs: []const Input, by_path: *const std.StringHashMapUnmanaged(usize), root: []const u8) ![]const [2][]const u8 {
    for ([_][]const u8{ app_pathm.name, "main.roc" }) |h| {
        const p = try normalize(a, try std.mem.concat(a, u8, &.{ root, "/", h }));
        if (by_path.get(p)) |k| return shorthands(a, inputs[k].text);
    }
    return &.{};
}

/// The role of a template (SCRIPT_MODULE_DESIGN 6.1, "The role of a file").
fn roleOf(path: []const u8, normal: ?Block) known.Role {
    if (routes.appOf(path)) |r| {
        const base = std.fs.path.basename(r.rel);
        if (std.mem.eql(u8, base, "Page.boink")) return .page;
        if (std.mem.eql(u8, base, "Layout.boink")) return if (std.mem.eql(u8, r.rel, "routes/Layout.boink")) .root_layout else .layout;
    }
    if (normal) |n| if (n.component) return .component;
    return .app;
}

fn isTemplate(in: Input) bool {
    return in.kind == .boink or in.kind == .plugin;
}

pub fn migrate(a: Allocator, inputs: []const Input, opts: Options) !Result {
    var notes: std.ArrayList([]const u8) = .empty;
    var by_path: std.StringHashMapUnmanaged(usize) = .empty;
    for (inputs, 0..) |in, k| try by_path.put(a, try normalize(a, in.path), k);

    // The route module names, per app directory.
    var route_mod: std.StringHashMapUnmanaged([]const u8) = .empty;
    {
        var apps: std.StringArrayHashMapUnmanaged(std.ArrayList(routes.Entry)) = .empty;
        for (inputs) |in| {
            if (in.kind != .boink) continue;
            const r = routes.appOf(try normalize(a, in.path)) orelse continue;
            const g = try apps.getOrPut(a, r.app_dir);
            if (!g.found_existing) g.value_ptr.* = .empty;
            try g.value_ptr.append(a, .{ .rel = r.rel, .text = in.text });
        }
        for (apps.keys(), apps.values()) |app_dir, es| {
            const tree = try routes.scan(a, es.items, .{});
            for (tree.files) |f| if (f.module.len > 0)
                try route_mod.put(a, try normalize(a, try std.mem.concat(a, u8, &.{ app_dir, "/", f.rel })), f.module);
        }
    }

    // Each path: its module, and for a template its blocks and aliases.
    var locs = try a.alloc(Loc, inputs.len);
    var skipped = try a.alloc(bool, inputs.len);
    @memset(skipped, false);
    var by_mod: std.StringHashMapUnmanaged(std.ArrayList(usize)) = .empty;
    for (inputs, 0..) |in, k| {
        const path = try normalize(a, in.path);
        const r = routes.appOf(path);
        locs[k] = .{
            .input = k,
            .moddir = if (r) |x| try normalize(a, x.app_dir) else dirOf(path),
            .module = route_mod.get(path) orelse stemOf(path),
            .template = isTemplate(in),
        };
        if (!locs[k].template) continue;
        switch (try blocksOf(a, in.text, in.kind)) {
            .err => |e| {
                try notes.append(a, try std.fmt.allocPrint(a, "{s}: not migrated: {s}.", .{ in.path, e }));
                skipped[k] = true;
                continue;
            },
            .ok => |b| locs[k].blocks = b,
        }
        locs[k].role = roleOf(path, locs[k].blocks.normal);
        if (locs[k].blocks.normal) |n| {
            const body = try splitBody(a, in.text[n.gt + 1 .. n.close]);
            var al: std.ArrayList([]const u8) = .empty;
            for (body.units) |u| if (u.kind == .alias and !known.isType(locs[k].role, u.name, n.model)) try al.append(a, u.name);
            locs[k].aliases = al.items;
            locs[k].used = try a.alloc(bool, al.items.len);
            @memset(locs[k].used, opts.library);
        }
        const key = try std.fmt.allocPrint(a, "{s}\x00{s}", .{ locs[k].moddir, locs[k].module });
        const g = try by_mod.getOrPut(a, key);
        if (!g.found_existing) g.value_ptr.* = .empty;
        try g.value_ptr.append(a, k);
    }

    // The uses: `Q.Alias` in each file, with `Q` a module of its directory or an import.
    if (!opts.library) for (inputs, 0..) |in, gk| {
        const g = locs[gk];
        var quals: std.StringHashMapUnmanaged([]const usize) = .empty;
        var it = by_mod.iterator();
        while (it.next()) |e| {
            const sep = std.mem.indexOfScalar(u8, e.key_ptr.*, 0).?;
            if (std.mem.eql(u8, e.key_ptr.*[0..sep], g.moddir)) try quals.put(a, e.key_ptr.*[sep + 1 ..], e.value_ptr.items);
        }
        for (try importsOf(a, inputs, &by_path, in.text, g.moddir)) |im| {
            const key = try std.fmt.allocPrint(a, "{s}\x00{s}", .{ im.dir, im.module });
            const ts: []const usize = if (by_mod.get(key)) |l| l.items else &.{};
            try quals.put(a, im.as, ts);
            for (ts) |t| if (!std.mem.eql(u8, in.key, inputs[t].key)) for (locs[t].aliases, 0..) |al, i| if (inList(im.exposing, al)) {
                locs[t].used[i] = true;
            };
        }
        const text = in.text;
        var p: usize = 0;
        while (p < text.len) : (p += 1) {
            if (!std.ascii.isUpper(text[p]) or (p > 0 and (isIdent(text[p - 1]) or text[p - 1] == '.'))) continue;
            var e = p;
            while (e < text.len and isIdent(text[e])) e += 1;
            if (e + 1 >= text.len or text[e] != '.' or !std.ascii.isUpper(text[e + 1])) {
                p = e;
                continue;
            }
            var f = e + 1;
            while (f < text.len and isIdent(text[f])) f += 1;
            if (quals.get(text[p..e])) |ts| for (ts) |t| {
                // A name in the file itself is no use (6.1, step 6).
                if (std.mem.eql(u8, inputs[t].key, in.key)) continue;
                for (locs[t].aliases, 0..) |al, i| if (std.mem.eql(u8, al, text[e + 1 .. f])) {
                    locs[t].used[i] = true;
                };
            };
            p = f;
        }
    };

    // One plan per file on disk: a file that several paths name takes the uses of all.
    var changed: std.ArrayList(Changed) = .empty;
    var done: std.StringHashMapUnmanaged(void) = .empty;
    var private_aliases: usize = 0;
    var lib_dirs: std.StringArrayHashMapUnmanaged(usize) = .empty;
    for (inputs, 0..) |in0, k0| {
        if (!locs[k0].template or skipped[k0]) continue;
        if ((try done.getOrPut(a, in0.key)).found_existing) continue;
        // The path that is no link names the file in the report.
        var k = k0;
        for (inputs, 0..) |o, j| if (std.mem.eql(u8, o.key, in0.key) and locs[j].template and !skipped[j] and isOwnPath(o)) {
            k = j;
            break;
        };
        const in = inputs[k];
        var used: std.ArrayList([]const u8) = .empty;
        for (locs[k].aliases, 0..) |al, i| {
            var u = locs[k].used[i];
            for (inputs, 0..) |o, j| if (j != k and std.mem.eql(u8, o.key, in.key) and locs[j].template and !skipped[j]) {
                for (locs[j].aliases, 0..) |al2, ix| if (std.mem.eql(u8, al, al2) and locs[j].used[ix]) {
                    u = true;
                };
            };
            if (u) try used.append(a, al);
        }
        const plan = try planFile(a, in, locs[k], used.items, &notes);
        private_aliases += locs[k].aliases.len - used.items.len;
        if (!opts.library and locs[k].aliases.len > used.items.len and try nearest(a, &by_path, locs[k].moddir, &.{app_pathm.name}) == null) {
            const g = try lib_dirs.getOrPut(a, locs[k].moddir);
            if (!g.found_existing) g.value_ptr.* = 0;
            g.value_ptr.* += locs[k].aliases.len - used.items.len;
        }
        if (plan) |p| try changed.append(a, p);
    }
    std.mem.sort(Changed, changed.items, {}, struct {
        fn lt(_: void, x: Changed, y: Changed) bool {
            return std.mem.lessThan(u8, x.path, y.path);
        }
    }.lt);
    for (lib_dirs.keys(), lib_dirs.values()) |d, n| try notes.append(a, try std.fmt.allocPrint(a, "{s}: no app.roc here or above: {d} alias{s} of its templates {s} private now. `boink migrate --library` keeps them public.", .{ d, n, if (n == 1) "" else "es", if (n == 1) "is" else "are" }));
    return .{ .changed = changed.items, .notes = notes.items, .private_aliases = private_aliases };
}

/// The path is the file itself, not a link to it.
fn isOwnPath(in: Input) bool {
    const p = if (std.mem.startsWith(u8, in.path, "./")) in.path[2..] else in.path;
    return std.mem.eql(u8, in.key, p) or (std.mem.endsWith(u8, in.key, p) and in.key.len > p.len and in.key[in.key.len - p.len - 1] == '/');
}

/// The directory `dir`, or the nearest one above it, that has a file with one of `names` (of the files read).
fn nearest(a: Allocator, by_path: *const std.StringHashMapUnmanaged(usize), dir: []const u8, names: []const []const u8) !?[]const u8 {
    var d = dir;
    while (true) {
        for (names) |name| if (by_path.contains(try normalize(a, try std.mem.concat(a, u8, &.{ d, "/", name })))) return d;
        if (std.mem.eql(u8, d, ".") or d.len == 0) return null;
        d = std.fs.path.dirname(d) orelse ".";
    }
}

const Edit = struct { start: usize, end: usize, text: []const u8 };

fn applyEdits(a: Allocator, src: []const u8, edits: []Edit) ![]const u8 {
    std.mem.sort(Edit, edits, {}, struct {
        fn lt(_: void, x: Edit, y: Edit) bool {
            return x.start < y.start or (x.start == y.start and x.end < y.end);
        }
    }.lt);
    var out: std.ArrayList(u8) = .empty;
    var p: usize = 0;
    for (edits) |e| {
        try out.appendSlice(a, src[p..e.start]);
        try out.appendSlice(a, e.text);
        p = e.end;
    }
    try out.appendSlice(a, src[p..]);
    return out.items;
}

fn isKnown(role: known.Role, model: []const u8, u: Unit) bool {
    return switch (u.kind) {
        .value => known.isValue(role, u.name),
        .alias, .nominal => known.isType(role, u.name, model),
        else => false,
    };
}

fn definesName(b: Body, u: Unit) bool {
    if (u.kind == .import or u.kind == .expect) return false;
    for (b.units) |x| if (x.kind != .import and x.kind != .expect and std.mem.eql(u8, x.name, u.name)) return true;
    return false;
}

fn listText(a: Allocator, names: []const []const u8) ![]const u8 {
    return std.mem.join(a, ", ", names);
}

/// The new text of one template, or null when it does not change.
fn planFile(a: Allocator, in: Input, loc: Loc, used: []const []const u8, notes: *std.ArrayList([]const u8)) !?Changed {
    const src = in.text;
    const nl: []const u8 = if (std.mem.indexOf(u8, src, "\r\n") != null) "\r\n" else "\n";
    const role = loc.role;
    var what: std.ArrayList([]const u8) = .empty;
    var edits: std.ArrayList(Edit) = .empty;
    var outcome: Outcome = .none;

    // Step 6: `P.Todo` in P itself is `Todo`.
    var own: usize = 0;
    var nbody: ?Body = null;
    var nmodel: []const u8 = "Model";
    var ntext: []const u8 = "";
    if (loc.blocks.normal) |n| {
        ntext = try unqualify(a, src[n.gt + 1 .. n.close], loc.module, loc.aliases, &own);
        nbody = try splitBody(a, ntext);
        nmodel = n.model;
    }
    var pbody: ?Body = null;
    var ptext: []const u8 = "";
    if (loc.blocks.public) |p| {
        ptext = try unqualify(a, src[p.gt + 1 .. p.close], loc.module, loc.aliases, &own);
        pbody = try splitBody(a, ptext);
    }
    if (own > 0) try what.append(a, try std.fmt.allocPrint(a, "`{s}.` taken from {d} name{s} of its own", .{ loc.module, own, if (own == 1) "" else "s" }));

    // NAME CLASH (3.3): such a name stays where it is.
    var clash: []bool = &.{};
    if (pbody) |pb| {
        clash = try a.alloc(bool, pb.units.len);
        @memset(clash, false);
        if (nbody) |nb| for (pb.units, 0..) |u, k| if (definesName(nb, u)) {
            var seen = false;
            for (pb.units[0..k]) |x| seen = seen or (x.kind != .import and x.kind != .expect and std.mem.eql(u8, x.name, u.name));
            clash[k] = true;
            if (!seen) try notes.append(a, try std.fmt.allocPrint(a, "{s}: NAME CLASH: `{s}` is a definition of `<script>` and of `<script public>`: rename or remove one.", .{ in.path, u.name }));
        };
    }

    // Aliases that another file names (step 5).
    var alias_keep: []bool = &.{};
    var alias_chunks: std.ArrayList([]const u8) = .empty;
    var alias_names: std.ArrayList([]const u8) = .empty;
    if (nbody) |nb| {
        alias_keep = try a.alloc(bool, nb.units.len);
        @memset(alias_keep, true);
        for (nb.units, 0..) |u, k| if (u.kind == .alias and inList(used, u.name)) {
            alias_keep[k] = false;
            try alias_chunks.append(a, try nb.unitFor(a, u, if (loc.blocks.public != null) pbody.? else nb, nl));
            try alias_names.append(a, u.name);
        };
    }

    // The known names of the export block (step 3), and what else it has.
    var move: []bool = &.{};
    var moved_names: std.ArrayList([]const u8) = .empty;
    var only_rest = true; // nothing but expects, imports and comments stays
    if (pbody) |pb| {
        move = try a.alloc(bool, pb.units.len);
        for (pb.units, 0..) |u, k| {
            move[k] = !clash[k] and isKnown(role, nmodel, u);
            if (move[k]) try moved_names.append(a, u.name) else if (u.kind != .expect and u.kind != .import) {
                only_rest = false;
            }
        }
        if (pb.prefix_code) only_rest = false;
    }

    if (loc.blocks.public) |p| {
        const pb = pbody.?;
        const word = src[p.word_at .. p.word_at + p.word_len];
        if (loc.blocks.normal) |n| {
            const nb = nbody.?;
            // Only expects and comments stay: the block goes, and aliases get a new one.
            const gone = only_rest;
            var to_normal: std.ArrayList([]const u8) = .empty;
            var imports: std.ArrayList(u8) = .empty;
            if (gone) {
                // The block goes away: its comments, expects and imports go too.
                const head = std.mem.trim(u8, try pb.text(a, 0, pb.prefix_end), " \t\r\n");
                if (head.len > 0) try to_normal.append(a, try withNl(a, head, nl));
                for (pb.units) |u| {
                    if (u.kind == .import) {
                        const line = std.mem.trim(u8, pb.lines[u.head], " \t\r\n");
                        var have = false;
                        for (nb.units) |x| if (x.kind == .import and std.mem.eql(u8, std.mem.trim(u8, nb.lines[x.head], " \t\r\n"), line)) {
                            have = true;
                        };
                        if (!have) try imports.appendSlice(a, try pb.unitFor(a, u, nb, nl));
                    } else try to_normal.append(a, try pb.unitFor(a, u, nb, nl));
                }
            } else for (pb.units, 0..) |u, k| if (move[k]) try to_normal.append(a, try pb.unitFor(a, u, nb, nl));
            const new_n = try rebuild(a, nb, alias_keep, imports.items, to_normal.items, nl);
            if (!std.mem.eql(u8, new_n, src[n.gt + 1 .. n.close])) try edits.append(a, .{ .start = n.gt + 1, .end = n.close, .text = new_n });
            if (moved_names.items.len > 0) try what.append(a, try std.fmt.allocPrint(a, "{s} to `<script>`", .{try listText(a, moved_names.items)}));
            if (gone) {
                try edits.append(a, removal(src, p));
                try what.append(a, try std.fmt.allocPrint(a, "`<script {s}>` removed", .{word}));
                outcome = .block_gone;
                if (alias_chunks.items.len > 0) {
                    try edits.append(a, try newPublic(a, n, alias_chunks.items, nl));
                    try what.append(a, try std.fmt.allocPrint(a, "{s} to a new `<script public>`", .{try listText(a, alias_names.items)}));
                    outcome = .new_block;
                }
            } else {
                const keep = try a.alloc(bool, pb.units.len);
                for (keep, 0..) |*x, k| x.* = !move[k];
                const new_p = try rebuild(a, pb, keep, "", alias_chunks.items, nl);
                if (!std.mem.eql(u8, new_p, src[p.gt + 1 .. p.close])) try edits.append(a, .{ .start = p.gt + 1, .end = p.close, .text = new_p });
                if (std.mem.eql(u8, word, "module")) {
                    try edits.append(a, .{ .start = p.word_at, .end = p.word_at + p.word_len, .text = "public" });
                    try what.append(a, "`<script module>` is `<script public>`");
                    outcome = .word;
                }
                if (alias_names.items.len > 0) try what.append(a, try std.fmt.allocPrint(a, "{s} to `<script public>`", .{try listText(a, alias_names.items)}));
            }
        } else if (only_rest) {
            // Step 4: only known names: the block is the normal script.
            var s = p.word_at;
            while (s > p.open and std.ascii.isWhitespace(src[s - 1])) s -= 1;
            try edits.append(a, .{ .start = s, .end = p.word_at + p.word_len, .text = "" });
            try what.append(a, try std.fmt.allocPrint(a, "`<script {s}>` is the normal script", .{word}));
            outcome = .block_gone;
        } else {
            if (moved_names.items.len > 0) {
                var chunks: std.ArrayList([]const u8) = .empty;
                for (pb.units, 0..) |u, k| if (move[k]) try chunks.append(a, try withNl(a, try pb.unitText(a, u), nl));
                var t: std.ArrayList(u8) = .empty;
                try t.print(a, "<script lang=\"roc\">{s}", .{nl});
                for (chunks.items, 0..) |c, k| {
                    if (k > 0) try t.appendSlice(a, nl);
                    try t.appendSlice(a, c);
                }
                try t.print(a, "</script>{s}{s}", .{ nl, nl });
                try edits.append(a, .{ .start = lineStart(src, p.open), .end = lineStart(src, p.open), .text = t.items });
                const keep = try a.alloc(bool, pb.units.len);
                for (keep, 0..) |*x, k| x.* = !move[k];
                try edits.append(a, .{ .start = p.gt + 1, .end = p.close, .text = try rebuild(a, pb, keep, "", &.{}, nl) });
                try what.append(a, try std.fmt.allocPrint(a, "{s} to a new `<script>`", .{try listText(a, moved_names.items)}));
            }
            if (std.mem.eql(u8, word, "module")) {
                try edits.append(a, .{ .start = p.word_at, .end = p.word_at + p.word_len, .text = "public" });
                try what.append(a, "`<script module>` is `<script public>`");
                outcome = .word;
            }
        }
    } else if (loc.blocks.normal) |n| {
        const nb = nbody.?;
        const new_n = try rebuild(a, nb, alias_keep, "", &.{}, nl);
        if (!std.mem.eql(u8, new_n, src[n.gt + 1 .. n.close])) try edits.append(a, .{ .start = n.gt + 1, .end = n.close, .text = new_n });
        if (alias_chunks.items.len > 0) {
            try edits.append(a, try newPublic(a, n, alias_chunks.items, nl));
            try what.append(a, try std.fmt.allocPrint(a, "{s} to a new `<script public>`", .{try listText(a, alias_names.items)}));
            outcome = .new_block;
        }
    }
    if (edits.items.len == 0) return null;
    const text = try applyEdits(a, src, edits.items);
    if (std.mem.eql(u8, text, src)) return null;
    return .{ .path = in.path, .key = in.key, .text = text, .outcome = outcome, .what = try std.mem.join(a, "; ", what.items) };
}

/// A new `<script public>` after the normal script `n`, with `chunks`.
fn newPublic(a: Allocator, n: Block, chunks: []const []const u8, nl: []const u8) !Edit {
    var t: std.ArrayList(u8) = .empty;
    try t.print(a, "{s}{s}<script public lang=\"roc\">{s}", .{ nl, nl, nl });
    for (chunks, 0..) |c, k| {
        if (k > 0) try t.appendSlice(a, nl);
        try t.appendSlice(a, c);
    }
    try t.appendSlice(a, "</script>");
    const end = n.close + "</script>".len;
    return .{ .start = end, .end = end, .text = t.items };
}

fn lineStart(src: []const u8, p: usize) usize {
    var s = p;
    while (s > 0 and (src[s - 1] == ' ' or src[s - 1] == '\t')) s -= 1;
    return if (s == 0 or src[s - 1] == '\n') s else p;
}

/// The edit that takes the block `b` away, with its line end, and one blank line after it
/// when a blank line (or the start of the file) is before it.
fn removal(src: []const u8, b: Block) Edit {
    const start = lineStart(src, b.open);
    var end = b.close + "</script>".len;
    if (blankAt(src, end)) |e| end = e;
    const at_line = start == 0 or src[start - 1] == '\n';
    if (at_line and end > 0 and src[end - 1] == '\n' and (start == 0 or blankBefore(src, start))) {
        if (blankAt(src, end)) |e| end = e;
    }
    return .{ .start = start, .end = end, .text = "" };
}

/// The end of the line at `at` (after its line end) when the rest of it is blank.
fn blankAt(s: []const u8, at: usize) ?usize {
    var q = at;
    while (q < s.len and (s[q] == ' ' or s[q] == '\t')) q += 1;
    if (q < s.len and s[q] == '\r') q += 1;
    return if (q < s.len and s[q] == '\n') q + 1 else null;
}

/// The line before `start` (a line start) is blank.
fn blankBefore(src: []const u8, start: usize) bool {
    if (start == 0 or src[start - 1] != '\n') return false;
    var q = start - 1;
    if (q > 0 and src[q - 1] == '\r') q -= 1;
    while (q > 0 and (src[q - 1] == ' ' or src[q - 1] == '\t')) q -= 1;
    return q == 0 or src[q - 1] == '\n';
}

// ---- the command ----

const Walker = struct {
    a: Allocator,
    io: Io,
    inputs: std.ArrayList(Input) = .empty,
    seen: std.StringHashMapUnmanaged(void) = .empty,
};

/// The extensions that the plugins of `dir/Build.roc` claim: the `claims: [".md"]` lists of
/// the Roc files of its packages.
fn claimsOf(a: Allocator, io: Io, dir: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    const build = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ dir, runner.build_file }), a, .limited(16 << 20)) catch return out.items;
    for (try runner.headerLocations(a, build)) |loc| {
        if (runner.isUrl(loc)) continue;
        const pdir = dirOf(try std.fs.path.join(a, &.{ dir, loc }));
        var files: std.ArrayList([]const u8) = .empty;
        try runner.rocFiles(a, io, pdir, "", &files);
        for (files.items) |f| {
            const text = Io.Dir.cwd().readFileAlloc(io, try std.fs.path.join(a, &.{ pdir, f }), a, .limited(16 << 20)) catch continue;
            try claimsIn(a, text, &out);
        }
    }
    return out.items;
}

fn claimsIn(a: Allocator, text: []const u8, out: *std.ArrayList([]const u8)) !void {
    var p: usize = 0;
    while (std.mem.indexOfPos(u8, text, p, "claims:")) |at| {
        p = at + 7;
        const open = std.mem.indexOfScalarPos(u8, text, p, '[') orelse return;
        if (std.mem.trim(u8, text[p..open], " \t").len != 0) continue;
        const close = std.mem.indexOfScalarPos(u8, text, open, ']') orelse return;
        var it = std.mem.splitScalar(u8, text[open + 1 .. close], '"');
        var k: usize = 0;
        while (it.next()) |s| : (k += 1) if (k % 2 == 1 and s.len > 1 and s[0] == '.' and !std.mem.eql(u8, s, ".boink") and !std.mem.eql(u8, s, ".roc") and !inList(out.items, s)) try out.append(a, s);
    }
}

fn walk(w: *Walker, dir: []const u8, claims_in: []const []const u8) !void {
    const a = w.a;
    var d = Io.Dir.cwd().openDir(w.io, dir, .{ .iterate = true }) catch return;
    defer d.close(w.io);
    var claims = claims_in;
    if (d.statFile(w.io, runner.build_file, .{})) |_| {
        const more = try claimsOf(a, w.io, dir);
        if (more.len > 0) claims = try std.mem.concat(a, []const u8, &.{ claims_in, more });
    } else |_| {}
    const Name = struct { name: []const u8, dir: bool };
    var names: std.ArrayList(Name) = .empty;
    var it = d.iterate();
    while (try it.next(w.io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.' or std.mem.eql(u8, e.name, "zig-out") or std.mem.eql(u8, e.name, "zig-pkg") or std.mem.eql(u8, e.name, "node_modules")) continue;
        const is_dir = switch (e.kind) {
            .directory => true,
            // A link to a directory is not followed.
            .sym_link => blk: {
                var sub = d.openDir(w.io, e.name, .{}) catch break :blk false;
                sub.close(w.io);
                continue;
            },
            .file => false,
            else => continue,
        };
        try names.append(a, .{ .name = try a.dupe(u8, e.name), .dir = is_dir });
    }
    sortm.unique(Name, "name", names.items);
    for (names.items) |e| {
        const path = if (std.mem.eql(u8, dir, ".")) e.name else try std.fs.path.join(a, &.{ dir, e.name });
        if (e.dir) {
            try walk(w, path, claims);
            continue;
        }
        const ext = std.fs.path.extension(e.name);
        var kind: Kind = undefined;
        if (std.mem.eql(u8, ext, ".boink")) {
            kind = .boink;
        } else if (std.mem.eql(u8, ext, ".roc")) {
            // The output of a template beside it is not read.
            const stem = e.name[0 .. e.name.len - 4];
            var output = false;
            for (names.items) |o| if (o.name.len == stem.len + 6 and std.mem.startsWith(u8, o.name, stem) and std.mem.endsWith(u8, o.name, ".boink")) {
                output = true;
            };
            if (output) continue;
            kind = .roc;
        } else if (inList(claims, ext)) {
            kind = .plugin;
        } else continue;
        const key = Io.Dir.cwd().realPathFileAlloc(w.io, path, a) catch continue;
        const text = Io.Dir.cwd().readFileAlloc(w.io, path, a, .limited(16 << 20)) catch continue;
        try w.inputs.append(a, .{ .path = path, .key = key, .text = text, .kind = kind });
    }
}

fn say(io: Io, comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch return;
    Io.File.stdout().writeStreamingAll(io, s) catch {};
}

pub fn main(a: Allocator, io: Io, args: []const [:0]const u8) !u8 {
    var check = false;
    var opts: Options = .{};
    var dirs: std.ArrayList([]const u8) = .empty;
    for (args) |x| {
        if (std.mem.eql(u8, x, "--check")) {
            check = true;
        } else if (std.mem.eql(u8, x, "--library")) {
            opts.library = true;
        } else if (x.len > 0 and x[0] == '-') {
            say(io, "boink migrate: unknown option `{s}`\nusage: {s}\n", .{ x, usage_line });
            return 2;
        } else try dirs.append(a, std.mem.trimEnd(u8, x, "/"));
    }
    if (dirs.items.len == 0) try dirs.append(a, ".");
    var w: Walker = .{ .a = a, .io = io };
    for (dirs.items) |d| {
        var dd = Io.Dir.cwd().openDir(io, d, .{}) catch {
            say(io, "boink migrate: `{s}` is no directory\n", .{d});
            return 2;
        };
        dd.close(io);
        // Claims of a Build.roc above the directory hold too.
        var claims: []const []const u8 = &.{};
        var up = dirOf(d);
        var n: usize = 0;
        while (n < 8) : (n += 1) {
            claims = try std.mem.concat(a, []const u8, &.{ claims, try claimsOf(a, io, up) });
            if (std.mem.eql(u8, up, ".") or std.mem.eql(u8, up, "/")) break;
            up = dirOf(up);
        }
        try walk(&w, d, claims);
    }
    // A path given twice is read once.
    var inputs: std.ArrayList(Input) = .empty;
    var paths: std.StringHashMapUnmanaged(void) = .empty;
    for (w.inputs.items) |in| if (!(try paths.getOrPut(a, try normalize(a, in.path))).found_existing) try inputs.append(a, in);
    const r = try migrate(a, inputs.items, opts);
    var out: std.ArrayList(u8) = .empty;
    var counts = std.enums.EnumArray(Outcome, usize).initFill(0);
    for (r.changed) |c| {
        try out.print(a, "{s}: {s}\n", .{ c.path, if (c.what.len > 0) c.what else "changed" });
        counts.getPtr(c.outcome).* += 1;
    }
    for (r.notes) |l| try out.print(a, "{s}\n", .{l});
    try out.print(a, "{d} file{s} {s}: {d} without the export block, {d} with `<script public>`, {d} with a new `<script public>`, {d} other. {d} alias{s} of normal scripts {s} private.\n", .{
        r.changed.len,
        if (r.changed.len == 1) "" else "s",
        if (check) "would change" else "changed",
        counts.get(.block_gone),
        counts.get(.word),
        counts.get(.new_block),
        counts.get(.none),
        r.private_aliases,
        if (r.private_aliases == 1) "" else "es",
        if (r.private_aliases == 1) "is" else "are",
    });
    try Io.File.stdout().writeStreamingAll(io, out.items);
    if (check) return if (r.changed.len > 0) 1 else 0;
    for (r.changed) |c| {
        Io.Dir.cwd().writeFile(io, .{ .sub_path = c.key, .data = c.text }) catch |e| {
            say(io, "boink migrate: cannot write {s}: {s}\n", .{ c.path, @errorName(e) });
            return 2;
        };
    }
    return 0;
}

// ---- tests ----

const TFile = struct { path: []const u8, text: []const u8, key: ?[]const u8 = null };

fn testKind(path: []const u8) Kind {
    if (std.mem.endsWith(u8, path, ".boink")) return .boink;
    if (std.mem.endsWith(u8, path, ".roc")) return .roc;
    return .plugin;
}

fn testInputs(a: Allocator, files: []const TFile) ![]Input {
    const ins = try a.alloc(Input, files.len);
    for (files, ins) |f, *in| in.* = .{ .path = f.path, .key = f.key orelse f.path, .text = f.text, .kind = testKind(f.path) };
    return ins;
}

/// Migrates `files`, then migrates the result again: the second run changes nothing.
fn testRun(a: Allocator, files: []const TFile, opts: Options) !Result {
    const ins = try testInputs(a, files);
    const r = try migrate(a, ins, opts);
    for (ins) |*in| for (r.changed) |c| if (std.mem.eql(u8, c.key, in.key)) {
        in.text = c.text;
    };
    const r2 = try migrate(a, ins, opts);
    for (r2.changed) |c| std.debug.print("changed again: {s}\n{s}\n", .{ c.path, c.text });
    try std.testing.expectEqual(@as(usize, 0), r2.changed.len);
    return r;
}

fn testText(r: Result, path: []const u8) ?[]const u8 {
    for (r.changed) |c| if (std.mem.eql(u8, c.path, path)) return c.text;
    return null;
}

fn expectText(r: Result, path: []const u8, want: []const u8) !void {
    const got = testText(r, path) orelse {
        std.debug.print("{s} did not change\n", .{path});
        return error.TestUnexpectedResult;
    };
    try std.testing.expectEqualStrings(want, got);
}

fn expectWhat(r: Result, path: []const u8, want: []const u8) !void {
    for (r.changed) |c| if (std.mem.eql(u8, c.path, path)) return std.testing.expectEqualStrings(want, c.what);
    std.debug.print("{s} did not change\n", .{path});
    return error.TestUnexpectedResult;
}

const counter_in =
    \\<script lang="roc">
    \\import core.Ctx
    \\
    \\Model : { n : U64 }
    \\
    \\start : Str -> U64
    \\start = |s| U64.from_str(s) ?? 0
    \\</script>
    \\
    \\<script module lang="roc">
    \\import core.Ctx
    \\import core.Http
    \\
    \\# The first model, from the flags.
    \\init! : Str, Ctx(Model) => Model
    \\init! = |flags, _ctx| {
    \\    n = start(flags)
    \\    { n }
    \\}
    \\# A note with a blank line under it.
    \\
    \\expect start("2") == 2
    \\</script>
    \\
    \\<p>{n}</p>
    \\
;
const counter_out =
    \\<script lang="roc">
    \\import core.Ctx
    \\import core.Http
    \\
    \\Model : { n : U64 }
    \\
    \\start : Str -> U64
    \\start = |s| U64.from_str(s) ?? 0
    \\
    \\# The first model, from the flags.
    \\init! : Str, Ctx(Model) => Model
    \\init! = |flags, _ctx| {
    \\    n = start(flags)
    \\    { n }
    \\}
    \\# A note with a blank line under it.
    \\
    \\expect start("2") == 2
    \\</script>
    \\
    \\<p>{n}</p>
    \\
;

test "migrate step 3: a known name goes to the end of <script> with its annotation and comments; imports join once; expects go; the block goes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try testRun(a, &.{ .{ .path = "c/Counter.boink", .text = counter_in }, .{ .path = "c/app.roc", .text = "app [main] {}\n" } }, .{});
    try expectText(r, "c/Counter.boink", counter_out);
    try expectWhat(r, "c/Counter.boink", "init! to `<script>`; `<script module>` removed");
    try std.testing.expectEqual(Outcome.block_gone, r.changed[0].outcome);
}

test "migrate: CRLF files keep their line ends" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const crlf = struct {
        fn f(al: Allocator, s: []const u8) ![]const u8 {
            return std.mem.replaceOwned(u8, al, s, "\n", "\r\n");
        }
    }.f;
    const r = try testRun(a, &.{.{ .path = "Counter.boink", .text = try crlf(a, counter_in) }}, .{});
    try expectText(r, "Counter.boink", try crlf(a, counter_out));
}

test "migrate step 2: other names stay in the block, which gets the word public" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try testRun(a, &.{.{ .path = "P.boink", .text =
        \\<script lang="roc">
        \\Model : { n : U64 }
        \\</script>
        \\
        \\<script module lang="roc">
        \\init! : Str, _ => Model
        \\init! = |_, _| { n: 0 }
        \\
        \\twice : U64 -> U64
        \\twice = |x| x * 2
        \\
        \\expect twice(2) == 4
        \\</script>
        \\
        \\<p>{n}</p>
        \\
    }}, .{});
    try expectText(r, "P.boink",
        \\<script lang="roc">
        \\Model : { n : U64 }
        \\
        \\init! : Str, _ => Model
        \\init! = |_, _| { n: 0 }
        \\</script>
        \\
        \\<script public lang="roc">
        \\twice : U64 -> U64
        \\twice = |x| x * 2
        \\
        \\expect twice(2) == 4
        \\</script>
        \\
        \\<p>{n}</p>
        \\
    );
    try std.testing.expectEqual(Outcome.word, r.changed[0].outcome);
}

test "migrate step 4: an export block alone with known names is the normal script; with other names too, the known names get a new <script>" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try testRun(a, &.{
        .{ .path = "app/routes/about/Page.boink", .text = "<script module lang=\"roc\">\nimport mobile.Mobile\n\nscreen : Mobile.Screen\nscreen = Mobile.sheet\n</script>\n\n<p>About</p>\n" },
        .{ .path = "app/Lib.boink", .text =
        \\<script module lang="roc">
        \\import core.Ctx
        \\
        \\init! : Str, Ctx({}) => {}
        \\init! = |_, _| {}
        \\
        \\helper : U64
        \\helper = 3
        \\</script>
        \\
        \\<p>{helper}</p>
        \\
        },
        .{ .path = "app/Pub.boink", .text = "<script public lang=\"roc\">\ninit! = |_, _| {}\n</script>\n" },
    }, .{});
    try expectText(r, "app/routes/about/Page.boink", "<script lang=\"roc\">\nimport mobile.Mobile\n\nscreen : Mobile.Screen\nscreen = Mobile.sheet\n</script>\n\n<p>About</p>\n");
    try expectText(r, "app/Lib.boink",
        \\<script lang="roc">
        \\init! : Str, Ctx({}) => {}
        \\init! = |_, _| {}
        \\</script>
        \\
        \\<script public lang="roc">
        \\import core.Ctx
        \\
        \\helper : U64
        \\helper = 3
        \\</script>
        \\
        \\<p>{helper}</p>
        \\
    );
    try expectWhat(r, "app/Lib.boink", "init! to a new `<script>`; `<script module>` is `<script public>`");
    // `public` with only a known name in it (5): the word goes too.
    try expectText(r, "app/Pub.boink", "<script lang=\"roc\">\ninit! = |_, _| {}\n</script>\n");
}

test "migrate: the known names of each role (3)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const mod = struct {
        fn f(al: Allocator, defs: []const u8, attrs: []const u8) ![]const u8 {
            return std.fmt.allocPrint(al, "<script lang=\"roc\"{s}>\nModel : {{}}\n</script>\n\n<script module lang=\"roc\">\n{s}</script>\n", .{ attrs, defs });
        }
    }.f;
    const all = "init = |_| {}\nguard = |_, _| Show\nscreen = 1\ntabs = []\ninit! = |_, _| {}\n";
    const r = try testRun(a, &.{
        .{ .path = "a/routes/Layout.boink", .text = try mod(a, all, "") },
        .{ .path = "a/routes/posts/Layout.boink", .text = try mod(a, all, "") },
        .{ .path = "a/routes/posts/Page.boink", .text = try mod(a, all, "") },
        .{ .path = "a/Main.boink", .text = try mod(a, all, "") },
        .{ .path = "a/Card.boink", .text = try mod(a, all, " component") },
    }, .{});
    try expectWhat(r, "a/routes/Layout.boink", "init, guard, tabs to `<script>`; `<script module>` is `<script public>`");
    try expectWhat(r, "a/routes/posts/Layout.boink", "init, guard to `<script>`; `<script module>` is `<script public>`");
    try expectWhat(r, "a/routes/posts/Page.boink", "init, guard, screen to `<script>`; `<script module>` is `<script public>`");
    try expectWhat(r, "a/Main.boink", "init! to `<script>`; `<script module>` is `<script public>`");
    try expectWhat(r, "a/Card.boink", "`<script module>` is `<script public>`");
    // A known type in the export block goes to the normal script too.
    const t = try testRun(a, &.{.{ .path = "T.boink", .text = "<script lang=\"roc\">\nx = 1\n</script>\n\n<script module lang=\"roc\" model=\"S\">\nS : { n : U64 }\nModel : {}\n</script>\n" }}, .{});
    try expectWhat(t, "T.boink", "Model to `<script>`; `<script module>` is `<script public>`");
}

test "migrate step 5 and 6: an alias that another file names goes to <script public>; a name of the file itself does not count and loses `T.`" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const card =
        \\<script lang="roc" component>
        \\# What the card counts.
        \\Counted : { count : U64 }
        \\Props : { c : Counted }
        \\
        \\Other : { x : U64 }
        \\
        \\show : Card.Other -> Str
        \\show = |o| o.x.to_str()
        \\</script>
        \\
        \\<p>{c.count}</p>
        \\
    ;
    const r = try testRun(a, &.{
        .{ .path = "one/Card.boink", .text = card },
        .{ .path = "one/app.roc", .text = "app [main] {}\nimport Card\nModel : { a : Card.Counted }\n" },
        // Two directories with a `Card`: nothing names this one's `Counted`.
        .{ .path = "two/Card.boink", .text = card },
        .{ .path = "two/app.roc", .text = "app [main] {}\nimport Card\nModel : { a : Card.Props }\n" },
        // `import .. as` and `exposing`.
        .{ .path = "three/Box.boink", .text = "<script lang=\"roc\">\nItem : U64\nModel : {}\n</script>\n" },
        .{ .path = "three/Pair.boink", .text = "<script lang=\"roc\">\nDuo : (U64, U64)\nModel : {}\n</script>\n" },
        .{ .path = "three/app.roc", .text = "app [main] {}\nimport Box as B\nimport Pair exposing [Duo]\nx : B.Item\n" },
        // A package: the shorthand of the app header is resolved to its directory.
        .{ .path = "lib/Shared.boink", .text = "<script lang=\"roc\">\nRow : U64\nModel : {}\n</script>\n" },
        .{ .path = "lib/main.roc", .text = "package [Shared] {}\n" },
        .{ .path = "four/app.roc", .text = "app [main] {\n\tsite: \"../lib/main.roc\",\n}\nimport site.Shared\nr : Shared.Row\n" },
        // A route file is named by its module.
        .{ .path = "five/routes/posts/Page.boink", .text = "<script lang=\"roc\">\nPost : U64\nModel : {}\n</script>\n" },
        .{ .path = "five/app.roc", .text = "app [main] {}\np : RoutesPostsPage.Post\n" },
    }, .{});
    try expectText(r, "one/Card.boink",
        \\<script lang="roc" component>
        \\Props : { c : Counted }
        \\
        \\Other : { x : U64 }
        \\
        \\show : Other -> Str
        \\show = |o| o.x.to_str()
        \\</script>
        \\
        \\<script public lang="roc">
        \\# What the card counts.
        \\Counted : { count : U64 }
        \\</script>
        \\
        \\<p>{c.count}</p>
        \\
    );
    try expectWhat(r, "one/Card.boink", "`Card.` taken from 1 name of its own; Counted to a new `<script public>`");
    try std.testing.expectEqual(Outcome.new_block, r.changed[1].outcome);
    try expectWhat(r, "two/Card.boink", "`Card.` taken from 1 name of its own");
    try expectWhat(r, "three/Box.boink", "Item to a new `<script public>`");
    try expectWhat(r, "three/Pair.boink", "Duo to a new `<script public>`");
    try expectWhat(r, "lib/Shared.boink", "Row to a new `<script public>`");
    try expectWhat(r, "five/routes/posts/Page.boink", "Post to a new `<script public>`");
    // Private now: Other (one), Counted and Other (two).
    try std.testing.expectEqual(@as(usize, 3), r.private_aliases);
}

test "migrate: an alias that a file names through an import by path goes to <script public>" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][3][]const u8{
        // The file that names `Card.Tone`, its import, and the name there.
        .{ "src/app.roc", "/lib/ui/Card", "Card" },
        .{ "src/lib/ui/Row.boink", "./Card", "Card" },
        .{ "src/lib/misc/Row.boink", "../ui/Card", "Card" },
        .{ "src/lib/misc/Row.roc", "/lib/ui/Card as Box", "Box" },
        .{ "src/lib/Row.roc", "ui/Card", "Card" },
        .{ "src/routes/posts/Page.boink", "/lib/ui/Card", "Card" },
        // The package `kit` of the app header, from a file below the app.
        .{ "src/lib/misc/Row.roc", "kit.Card", "Card" },
    };
    for (cases) |c| {
        const line = try std.mem.concat(a, u8, &.{ "import ", c[1], "\nt : ", c[2], ".Tone\n" });
        const text = if (std.mem.endsWith(u8, c[0], ".boink")) try std.mem.concat(a, u8, &.{ "<script lang=\"roc\" component>\n", line, "</script>\n" }) else line;
        const card = "<script lang=\"roc\" component>\nTone : [Hi, Lo]\n</script>\n";
        const header = "app [main] { kit: \"../kit/main.roc\" }\n";
        const is_app = std.mem.eql(u8, c[0], "src/app.roc");
        const r = try testRun(a, &.{
            .{ .path = "kit/main.roc", .text = "package [Card] {}\n" },
            .{ .path = "kit/Card.boink", .text = card },
            .{ .path = "src/app.roc", .text = if (is_app) try std.mem.concat(a, u8, &.{ header, line }) else header },
            .{ .path = "src/lib/ui/Card.boink", .text = card },
            // The same name beside `app.roc`, which nothing names.
            .{ .path = "src/Card.boink", .text = card },
            .{ .path = if (is_app) "src/Other.roc" else c[0], .text = if (is_app) "" else text },
        }, .{});
        errdefer std.debug.print("{s}: import {s}\n", .{ c[0], c[1] });
        try std.testing.expectEqual(@as(usize, 1), r.changed.len);
        try std.testing.expectEqualStrings(if (std.mem.startsWith(u8, c[1], "kit.")) "kit/Card.boink" else "src/lib/ui/Card.boink", r.changed[0].path);
    }
}

test "migrate --library: every alias that is no known type goes public; without it, a directory with no app.roc gets a line" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const files: []const TFile = &.{.{ .path = "pkg/Card.boink", .text = "<script lang=\"roc\" component>\nProps : { t : Tone }\nTone : [Hi, Lo]\n</script>\n" }};
    const lib = try testRun(a, files, .{ .library = true });
    try expectText(lib, "pkg/Card.boink", "<script lang=\"roc\" component>\nProps : { t : Tone }\n</script>\n\n<script public lang=\"roc\">\nTone : [Hi, Lo]\n</script>\n");
    const plain = try testRun(a, files, .{});
    try std.testing.expectEqual(@as(usize, 0), plain.changed.len);
    try std.testing.expectEqualStrings("pkg: no app.roc here or above: 1 alias of its templates is private now. `boink migrate --library` keeps them public.", plain.notes[0]);
}

test "migrate: `<script module>` in a comment, a string and markup stays; a file with an error in its markup migrates" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const lure =
        \\<!-- <script module lang="roc"> in a comment -->
        \\<script lang="roc">
        \\# Write `<script module lang="roc">` for exports.
        \\Model : { s : Str }
        \\
        \\note = "<script module lang=\"roc\">"
        \\</script>
        \\
        \\<script module lang="roc">
        \\init! = |_, _| { s: note }
        \\</script>
        \\
        \\<p title="<script module lang=&quot;roc&quot;>">{"<script module lang=\"roc\">"}{s}</p>
        \\
    ;
    const want_lure =
        \\<!-- <script module lang="roc"> in a comment -->
        \\<script lang="roc">
        \\# Write `<script module lang="roc">` for exports.
        \\Model : { s : Str }
        \\
        \\note = "<script module lang=\"roc\">"
        \\
        \\init! = |_, _| { s: note }
        \\</script>
        \\
        \\<p title="<script module lang=&quot;roc&quot;>">{"<script module lang=\"roc\">"}{s}</p>
        \\
    ;
    const r = try testRun(a, &.{
        .{ .path = "Lure.boink", .text = lure },
        // An unclosed hole after the scripts, and one between them (the line scan).
        .{ .path = "After.boink", .text = "<script lang=\"roc\">\nModel : {}\n</script>\n\n<script module lang=\"roc\">\ninit! = |_, _| {}\n</script>\n\n<p>{n</p>\n" },
        .{ .path = "Between.boink", .text = "<script lang=\"roc\">\nModel : {}\n</script>\n<p>{n</p>\n<script module lang=\"roc\">\ninit! = |_, _| {}\n</script>\n" },
    }, .{});
    try expectText(r, "Lure.boink", want_lure);
    try expectText(r, "After.boink", "<script lang=\"roc\">\nModel : {}\n\ninit! = |_, _| {}\n</script>\n\n<p>{n</p>\n");
    try expectText(r, "Between.boink", "<script lang=\"roc\">\nModel : {}\n\ninit! = |_, _| {}\n</script>\n<p>{n</p>\n");
}

test "migrate: a markdown file of a plugin: a script in a code block stays" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const md =
        \\---
        \\title: Counter
        \\---
        \\<script lang="roc">
        \\Model : { n : I64 }
        \\</script>
        \\
        \\<script module lang="roc">
        \\init! = |_, _| { n: 0 }
        \\</script>
        \\
        \\# Counter
        \\
        \\```
        \\<script module lang="roc">
        \\init! = |_, _| { n: 0 }
        \\</script>
        \\```
        \\
    ;
    const r = try testRun(a, &.{.{ .path = "Page.md", .text = md }}, .{});
    try expectText(r, "Page.md",
        \\---
        \\title: Counter
        \\---
        \\<script lang="roc">
        \\Model : { n : I64 }
        \\
        \\init! = |_, _| { n: 0 }
        \\</script>
        \\
        \\# Counter
        \\
        \\```
        \\<script module lang="roc">
        \\init! = |_, _| { n: 0 }
        \\</script>
        \\```
        \\
    );
}

test "migrate: NAME CLASH (3.3) is reported, and the name stays where it is" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try testRun(a, &.{
        .{ .path = "Dup.boink", .text = "<script lang=\"roc\">\nModel : {}\nleft = 1\n</script>\n\n<script module lang=\"roc\">\ninit! = |_, _| {}\n\nleft : U64\nleft = 2\n</script>\n" },
        .{ .path = "Init.boink", .text = "<script lang=\"roc\">\nModel : {}\ninit! = |_, _| {}\n</script>\n\n<script module lang=\"roc\">\ninit! = |_, _| {}\n</script>\n" },
    }, .{});
    try expectText(r, "Dup.boink", "<script lang=\"roc\">\nModel : {}\nleft = 1\n\ninit! = |_, _| {}\n</script>\n\n<script public lang=\"roc\">\nleft : U64\nleft = 2\n</script>\n");
    try expectText(r, "Init.boink", "<script lang=\"roc\">\nModel : {}\ninit! = |_, _| {}\n</script>\n\n<script public lang=\"roc\">\ninit! = |_, _| {}\n</script>\n");
    try std.testing.expectEqual(@as(usize, 2), r.notes.len);
    try std.testing.expectEqualStrings("Dup.boink: NAME CLASH: `left` is a definition of `<script>` and of `<script public>`: rename or remove one.", r.notes[0]);
}

test "migrate: a file that two paths name (a link) changes once, under the path that is no link, with the uses of both" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const card = "<script lang=\"roc\" component>\nProps : {}\nItem : U64\n</script>\n\n<script module lang=\"roc\">\nk = 1\n</script>\n";
    const r = try testRun(a, &.{
        .{ .path = "a/Card.boink", .text = card, .key = "/r/lib/Card.boink" },
        .{ .path = "a/app.roc", .text = "app [main] {}\nx : Card.Item\n" },
        .{ .path = "lib/Card.boink", .text = card, .key = "/r/lib/Card.boink" },
        .{ .path = "lib/app.roc", .text = "app [main] {}\n" },
    }, .{});
    try std.testing.expectEqual(@as(usize, 1), r.changed.len);
    try std.testing.expectEqualStrings("lib/Card.boink", r.changed[0].path);
    try expectText(r, "lib/Card.boink", "<script lang=\"roc\" component>\nProps : {}\n</script>\n\n<script public lang=\"roc\">\nk = 1\n\nItem : U64\n</script>\n");
}

test "migrate: the split of a body into definitions gives the body again" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const bodies = [_][]const u8{
        "\n",
        "",
        "\n# only a comment\n",
        "\nimport a.B\n\n# head\n\n# lead\nf : U64\n\nf = 1\n# trail\n\n\n# lead g\ng = |x|\n\tx\n\n\t# inner\n\ty\n}\n\n# end\n\n",
        "\r\nModel : {\r\n\tn : U64,\r\n}\r\nexpect 1 == 1\r\n",
        " x = 1\n",
        "\nf = 1",
        "\n\n\nTone := [A, B]\nPair(a) : (a, a)\n\nweird line\n",
    };
    for (bodies) |b| {
        const body = try splitBody(a, b);
        const keep = try a.alloc(bool, body.units.len);
        @memset(keep, true);
        try std.testing.expectEqualStrings(b, try rebuild(a, body, keep, "", &.{}, "\n"));
    }
    const body = try splitBody(a, bodies[3]);
    try std.testing.expectEqual(@as(usize, 3), body.units.len);
    try std.testing.expectEqualStrings("# lead\nf : U64\n\nf = 1\n# trail\n", try body.unitText(a, body.units[1]));
    try std.testing.expectEqualStrings("# lead g\ng = |x|\n\tx\n\n\t# inner\n\ty\n}\n\n# end\n", try body.unitText(a, body.units[2]));
}

test "migrate: claims of a plugin's Roc source" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.ArrayList([]const u8) = .empty;
    try claimsIn(a, "configure = |opts, _env| Ok(({ claims: [\".md\"], virtual: [] }, opts))\nx = { claims: [\".up\", \".boink\"] }\n", &out);
    try std.testing.expectEqual(@as(usize, 2), out.items.len);
    try std.testing.expectEqualStrings(".md", out.items[0]);
    try std.testing.expectEqualStrings(".up", out.items[1]);
}

test "migrate: indented scripts keep their indentation, and a definition that moves gets that of its new script" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const in =
        \\<script lang="roc">
        \\    import core.Ctx
        \\
        \\    Model : { n : U64 }
        \\</script>
        \\<script module lang="roc">
        \\  import core.Http
        \\
        \\  # The first model.
        \\  init! : Str, Ctx(Model) => Model
        \\  init! = |_, _| {
        \\    { n: 1 }
        \\  }
        \\</script>
        \\<p>{n}</p>
        \\
    ;
    const out =
        \\<script lang="roc">
        \\    import core.Ctx
        \\    import core.Http
        \\
        \\    Model : { n : U64 }
        \\
        \\    # The first model.
        \\    init! : Str, Ctx(Model) => Model
        \\    init! = |_, _| {
        \\      { n: 1 }
        \\    }
        \\</script>
        \\<p>{n}</p>
        \\
    ;
    const r = try testRun(a, &.{ .{ .path = "c/Counter.boink", .text = in }, .{ .path = "c/app.roc", .text = "app [main] {}\n" } }, .{});
    try expectText(r, "c/Counter.boink", out);
}
