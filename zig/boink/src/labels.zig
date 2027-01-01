//! The label check of hand-written L3 (docs/BOINK_CONSOLIDATE.md 13, step L1): every
//! label of a `scope("...", view)` and of a `.writes("...")` in an L3 app must name a
//! real path of its `Model` (docs/BOINK_WRITES.md 3.1). `boink check` runs it on the app
//! and its local modules before roc (main.zig).
//!
//! The paths come from `typewalk.modelPaths` (the script scan). The labels come from the
//! P4 lexer (`lex.zig`) on each top-level definition. The scope of a label is the label
//! scopes around it in its definition, after the scopes at the places that use the
//! definition (`view`, the app's view, is at the root):
//!
//!   - `scope("a b", v)` labels `v` (any module's `scope`: `Html.scope`, `Dvui.scope`);
//!     `"/x"` is from the root, `"/"` is the root, `"rows|sel"` a pair, `"@local"` and
//!     `"@shared"` a side of the pair around;
//!   - the branches of `switch(key, f)` compile alone: the root;
//!   - a call `f(v)` of a function `f = |..., x| scope("lit", x)` adds the scope `lit`;
//!     a call of another function that makes a scope is a scope it does not follow.
//!
//! A label that is not a path is an error at its place. A label it cannot read (under a
//! leaf the scan does not open, not a string literal, in a scope it does not know) is
//! "not checked": a note. With more than one place, a label is checked against each, and
//! it passes if one place gives a path.

const std = @import("std");
const Allocator = std.mem.Allocator;
const lex = @import("lex.zig");
const diagm = @import("diag.zig");
const gen = @import("gen.zig");
const tw = @import("typewalk.zig");
const importsm = @import("imports.zig");

pub const Result = struct {
    errors: u32 = 0,
    notes: u32 = 0,
    /// The messages, in the format of diag.zig.
    out: []const u8 = "",
};

/// Check the labels of the app `app_path` and of its local modules.
pub fn checkApp(a: Allocator, loader: tw.Loader, app_path: []const u8) !Result {
    const root = std.fs.path.dirname(app_path);
    var c: Check = .{ .a = a, .root = root, .walker = .{ .a = a, .loader = loader, .root = root orelse "." } };
    const app = c.walker.load(app_path, "") orelse return .{};
    c.model = modelName(app.src);
    c.paths = try tw.modelPaths(&c.walker, app, c.model);
    try c.files.append(a, .{ .path = app_path, .key = std.fs.path.stem(app_path), .src = app.src });
    // The files and their definitions first (a use reads the callee's `wrap`), then
    // the events of each definition.
    var k: usize = 0;
    while (k < c.files.items.len) : (k += 1) try c.scanFile(@intCast(k));
    for (c.defs.items, 0..) |*d, i| d.events = try c.scanDef(@intCast(i));
    try c.solve();
    return c.report();
}

/// A line that starts a definition `name = ...` (not `==` or `=>`): the name, and the
/// text from the `=`.
fn defName(ln: []const u8) ?struct { name: []const u8, rest: []const u8 } {
    if (ln.len == 0 or !(std.ascii.isLower(ln[0]) or ln[0] == '_')) return null;
    var q: usize = 0;
    while (q < ln.len and (std.ascii.isAlphanumeric(ln[q]) or ln[q] == '_' or ln[q] == '!')) q += 1;
    const rest = std.mem.trimStart(u8, ln[q..], " ");
    if (rest.len == 0 or rest[0] != '=' or (rest.len > 1 and (rest[1] == '=' or rest[1] == '>'))) return null;
    return .{ .name = ln[0..q], .rest = rest };
}

/// The model type: the first type name the app provides (`app [Model, ...]`).
fn modelName(src: []const u8) []const u8 {
    const h = tw.appHeader(src);
    const lb = std.mem.indexOfScalar(u8, h, '[') orelse return "Model";
    var it = std.mem.tokenizeAny(u8, h[lb + 1 ..], ", \t\r\n");
    while (it.next()) |n| {
        if (n[0] == ']') break;
        if (std.ascii.isUpper(n[0])) return std.mem.trimEnd(u8, n, "]");
    }
    return "Model";
}

const File = struct {
    path: []const u8,
    /// Its key (imports.zig).
    key: []const u8,
    src: []const u8,
    /// Its local modules by the name it uses (`Auth`, or the `as` name).
    mods: std.StringHashMapUnmanaged(u32) = .empty,
    first_def: u32 = 0,
    defs_end: u32 = 0,
};

/// What wraps a label in its definition.
const Frame = union(enum) {
    /// `scope(text, ...)`; null: not a string literal.
    scope: ?[]const u8,
    /// The branches of a `switch`.
    root,
    /// A call of this function, which makes a scope the check does not follow.
    loose: []const u8,
};

/// What a mark is about: a label word (L1), a lens or a field a handler writes (L2).
const LabelKind = enum { scope, writes, lens, update };

/// The labels a lens use or a handler write must lie under (L2): the label scope
/// around it, or the `.writes(...)` labels of the handler it is in.
const Allowed = union(enum) {
    scope,
    labels: []const u8,
    /// `.writes(x)` with no string literal (L1 notes it).
    unread,
};

/// A path relative to the part at its place (`todos`, `local.qty`).
const Path = []const []const u8;

const Event = union(enum) {
    label: struct { kind: LabelKind, frames: []const Frame, text: ?[]const u8, pos: u32 },
    /// `view`: a lens use to check (not in a function body, not a part of `compose`).
    ref: struct { def: u32, frames: []const Frame, pos: u32 = 0, view: bool = false, allowed: Allowed = .scope },
    /// L2: an inline `Lens.new(...)` at a view place; its field path.
    lens: struct { frames: []const Frame, pos: u32, path: Path, allowed: Allowed },
    /// L2: a field that an inline handler's record update writes.
    update: struct { frames: []const Frame, pos: u32, path: Path, allowed: Allowed },
};

const Def = struct {
    file: u32,
    name: []const u8,
    /// The type block it is in (`Mod :: [].{ name = ... }`), as `Mod.name`; empty: at
    /// the top level.
    block: []const u8 = "",
    toks: []const lex.Tok = &.{},
    events: []const Event = &.{},
    /// What a call of it adds: none, a scope, or a scope it does not follow.
    wrap: union(enum) { none, scope: []const u8, loose } = .none,
    ctxs: std.ArrayList(Ctx) = .empty,
    /// L2: the definition is `Lens.new(...)` with this field path (empty: the identity).
    lens: ?Path = null,
};

/// The label scope at a place.
const Ctx = struct {
    kind: enum { root, scoped, unknown } = .root,
    /// The scope's paths (joined, from the root).
    scope: []const []const u8 = &.{},
    pair: ?[2][]const []const u8 = null,
    /// In a call of this function (a scope the check does not follow).
    loose: ?[]const u8 = null,

    fn eql(x: Ctx, y: Ctx) bool {
        if (x.kind != y.kind or (x.loose == null) != (y.loose == null)) return false;
        if (!same(x.scope, y.scope)) return false;
        if ((x.pair == null) != (y.pair == null)) return false;
        if (x.pair) |p| if (!same(p[0], y.pair.?[0]) or !same(p[1], y.pair.?[1])) return false;
        return true;
    }

    fn same(x: []const []const u8, y: []const []const u8) bool {
        if (x.len != y.len) return false;
        for (x, y) |p, q| if (!std.mem.eql(u8, p, q)) return false;
        return true;
    }
};

/// The verdict of one label word at one place.
const Verdict = union(enum) {
    ok,
    /// Not a path: the joined path and why.
    err: struct { full: []const u8, why: tw.Paths.Lookup },
    /// L2: a lens whose modifier writes another field than its getter reads.
    mismatch: struct { read: []const u8, wrote: []const u8, applies: bool },
    /// L2: a lens or a written field that is not under its labels (`allowed`, entry
    /// paths).
    outside: struct { path: []const u8, allowed: []const []const u8, by_labels: bool },
    note: Note,
};

const Note = union(enum) {
    unread: struct { full: []const u8, at: []const u8, why: tw.Why },
    not_literal,
    unknown_scope,
    /// A definition the P4 lexer cannot read.
    unlexed,
    loose: []const u8,
    /// L2: a `Lens.new` that is not of the form `|m| m.f` and `|m, f| { ..m, f: ... }`.
    lens_form,
    /// L2: a handler's record update the check cannot read.
    update_form,
    /// L2: the written path (or the lens path) ends no path of the model: the part at
    /// that place is not one the check can place.
    no_place: []const u8,
    /// L2: a whole value of a path whose parts the labels name (`rows` with the label
    /// `rows[].n`: a `map` that keeps the list, 3.7); the labels around.
    partial: struct { path: []const u8, allowed: []const []const u8 },
};

/// The best verdict of a label word over its places.
const Mark = struct { file: u32, pos: u32, word: []const u8, kind: LabelKind, v: Verdict };

const max_ctxs = 8;

const Check = struct {
    a: Allocator,
    /// The directory of the app. Null for the current one.
    root: ?[]const u8,
    walker: tw.Walker,
    model: []const u8 = "Model",
    paths: tw.Paths = undefined,
    files: std.ArrayList(File) = .empty,
    defs: std.ArrayList(Def) = .empty,
    marks: std.ArrayList(Mark) = .empty,

    /// The local modules `import X` of file `k` (X.roc next to it or at its path, not a template),
    /// its top-level definitions and their events.
    fn scanFile(c: *Check, k: u32) !void {
        const a = c.a;
        const src = c.files.items[k].src;
        var p: usize = 0;
        while (p < src.len) {
            const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
            const ln = std.mem.trimEnd(u8, src[p..nl], " \t\r");
            p = nl + 1;
            if (!std.mem.startsWith(u8, ln, "import ")) continue;
            const im = importsm.parse(ln, 0) orelse continue;
            const key = switch (try importsm.targetOf(a, importsm.dirOf(c.files.items[k].key), im)) {
                .key => |x| x,
                else => continue,
            };
            const stem = if (c.root) |r| try std.fs.path.join(a, &.{ r, key }) else key;
            if (c.walker.loader.read(c.walker.loader.ctx, try std.fmt.allocPrint(a, "{s}.boink", .{stem})) != null) continue;
            const file = try std.fmt.allocPrint(a, "{s}.roc", .{stem});
            const at: u32 = for (c.files.items, 0..) |f, j| {
                if (std.mem.eql(u8, f.path, file)) break @intCast(j);
            } else blk: {
                const m = c.walker.load(file, "") orelse continue;
                try c.files.append(a, .{ .path = file, .key = key, .src = m.src });
                break :blk @intCast(c.files.items.len - 1);
            };
            try c.files.items[k].mods.put(a, im.name, at);
        }
        // The definitions: `name =` at column 0, to the next line at column 0 that
        // starts a name; and in a type block (`Mod :: [].{` to `}` at column 0), `name =`
        // at the indent of the block, to the next line at that indent that starts a name
        // or the next line at a smaller indent.
        const first: u32 = @intCast(c.defs.items.len);
        var spans: std.ArrayList([2]usize) = .empty;
        var block: ?struct { name: []const u8, indent: ?[]const u8 = null } = null;
        p = 0;
        while (p < src.len) {
            const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
            const ln = std.mem.trimEnd(u8, src[p..nl], "\r");
            p = nl + 1;
            if (block) |*bl| {
                if (ln.len > 0 and ln[0] == '}') {
                    block = null;
                    continue;
                }
                if (std.mem.trim(u8, ln, " \t").len == 0) continue;
                if (bl.indent == null) bl.indent = ln[0 .. ln.len - std.mem.trimStart(u8, ln, " \t").len];
                const ind = bl.indent.?;
                if (ind.len == 0 or !std.mem.startsWith(u8, ln, ind)) continue;
                const q = defName(ln[ind.len..]) orelse continue;
                const body = @intFromPtr(q.rest.ptr) - @intFromPtr(src.ptr) + 1;
                var e = nl;
                while (e < src.len) {
                    const n2 = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
                    const l2 = std.mem.trimEnd(u8, src[e + 1 .. n2], "\r");
                    if (std.mem.trim(u8, l2, " \t").len > 0) {
                        if (!std.mem.startsWith(u8, l2, ind)) break;
                        if (l2.len > ind.len and (std.ascii.isAlphabetic(l2[ind.len]) or l2[ind.len] == '_')) break;
                    }
                    e = n2;
                }
                try c.defs.append(a, .{ .file = k, .name = q.name, .block = bl.name });
                try spans.append(a, .{ body, @min(e, src.len) });
                continue;
            }
            if (ln.len > 0 and std.ascii.isUpper(ln[0])) {
                if (std.mem.endsWith(u8, std.mem.trimEnd(u8, ln, " \t"), ".{") and
                    (std.mem.indexOf(u8, ln, "::") != null or std.mem.indexOf(u8, ln, ":=") != null))
                {
                    var q: usize = 0;
                    while (q < ln.len and (std.ascii.isAlphanumeric(ln[q]) or ln[q] == '_')) q += 1;
                    block = .{ .name = ln[0..q] };
                }
                continue;
            }
            const q = defName(ln) orelse continue;
            const body = @intFromPtr(q.rest.ptr) - @intFromPtr(src.ptr) + 1;
            var e = nl;
            while (e < src.len) {
                const n2 = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
                if (e + 1 < src.len and (std.ascii.isAlphabetic(src[e + 1]) or src[e + 1] == '_')) break;
                e = n2;
            }
            try c.defs.append(a, .{ .file = k, .name = q.name });
            try spans.append(a, .{ body, @min(e, src.len) });
        }
        c.files.items[k].first_def = first;
        c.files.items[k].defs_end = @intCast(c.defs.items.len);
        for (spans.items, first..) |sp, d| {
            var ep: u32 = 0;
            const toks = lex.lexAll(a, src, sp[0], sp[1], &ep) catch |e| switch (e) {
                error.OutOfMemory => return e,
                // A body the lexer cannot read: a note when it has labels.
                else => {
                    const body = src[sp[0]..sp[1]];
                    if (std.mem.indexOf(u8, body, "scope(") != null or std.mem.indexOf(u8, body, ".writes(") != null)
                        try c.marks.append(a, .{ .file = k, .pos = @intCast(sp[0]), .word = c.defs.items[d].name, .kind = .scope, .v = .{ .note = .unlexed } });
                    continue;
                },
            };
            c.defs.items[d].toks = toks;
            c.defs.items[d].wrap = wrapOf(src, toks);
        }
    }

    /// The def named `name` in the type block `block` of file `k` (empty: at the top level).
    fn defIn(c: *Check, k: u32, block: []const u8, name: []const u8) ?u32 {
        const f = c.files.items[k];
        var d = f.first_def;
        while (d < f.defs_end) : (d += 1) if (std.mem.eql(u8, c.defs.items[d].block, block) and std.mem.eql(u8, c.defs.items[d].name, name)) return d;
        return null;
    }

    /// The def that a use `name` in def `di` names: in its type block, else at the top level.
    fn defFrom(c: *Check, di: u32, name: []const u8) ?u32 {
        const d = c.defs.items[di];
        if (d.block.len > 0) if (c.defIn(d.file, d.block, name)) |x| return x;
        return c.defIn(d.file, "", name);
    }

    /// The def that `Mod.name` in file `k` names: in a local module `Mod` (in its type
    /// block, named as the file, else at its top level), or in the type block `Mod` of
    /// file `k`.
    fn defQualified(c: *Check, k: u32, mod: []const u8, name: []const u8) ?u32 {
        if (c.files.items[k].mods.get(mod)) |m| {
            const stem = std.fs.path.stem(c.files.items[m].path);
            return c.defIn(m, stem, name) orelse c.defIn(m, "", name);
        }
        return c.defIn(k, mod, name);
    }

    fn scanDef(c: *Check, di: u32) ![]const Event {
        const a = c.a;
        const k = c.defs.items[di].file;
        const toks = c.defs.items[di].toks;
        const src = c.files.items[k].src;
        var events: std.ArrayList(Event) = .empty;
        const Open = struct { close: usize, frame: Frame };
        var stack: std.ArrayList(Open) = .empty;
        var frames: std.ArrayList(Frame) = .empty;
        // L2: the function literals, and the handler calls around a token.
        const lams = try lambdas(a, src, toks);
        const in_body = try a.alloc(bool, toks.len);
        @memset(in_body, false);
        for (lams) |l| @memset(in_body[l.close + 1 .. l.end], true);
        const Hand = struct { close: usize, allowed: Allowed };
        var hands: std.ArrayList(Hand) = .empty;
        var j: usize = 0;
        while (j < toks.len) : (j += 1) {
            while (stack.items.len > 0 and stack.items[stack.items.len - 1].close < j) {
                _ = stack.pop();
                _ = frames.pop();
            }
            while (hands.items.len > 0 and hands.items[hands.items.len - 1].close < j) _ = hands.pop();
            const t = toks[j];
            const text = src[t.start..t.end];
            const call = j + 1 < toks.len and toks[j + 1].kind == .lparen and !toks[j + 1].virtual;
            const after_dot = j > 0 and toks[j - 1].kind == .dot;
            const qualified = after_dot and j > 1 and toks[j - 2].kind == .upper;
            const allowed: Allowed = if (hands.items.len > 0) hands.items[hands.items.len - 1].allowed else .scope;
            // L2: `Lens.new(get, modify)`: the getter and the modifier agree; at a view
            // place its field is under the labels there.
            if (t.kind == .upper and !after_dot and std.mem.eql(u8, text, "Lens") and j + 3 < toks.len and toks[j + 1].kind == .dot and
                std.mem.eql(u8, src[toks[j + 2].start..toks[j + 2].end], "new") and toks[j + 3].kind == .lparen)
            {
                const close = lex.matching(toks, j + 3) orelse continue;
                const path = try c.lensAt(k, toks, j, close);
                if (j == 0 and close == toks.len - 1) {
                    c.defs.items[di].lens = path;
                } else if (path) |p| if (!in_body[j] and !composePart(src, toks, j, close))
                    try events.append(a, .{ .lens = .{ .frames = try a.dupe(Frame, frames.items), .pos = t.start, .path = p, .allowed = allowed } });
                continue;
            }
            // L2: a handler `on_x(..., |m| { ..m, f: ... }, ...)` and the `.writes(...)`
            // after it: the fields its record updates write.
            if (t.kind == .lower and call and (!after_dot or qualified) and (std.mem.eql(u8, text, "on") or std.mem.startsWith(u8, text, "on_"))) {
                const close = lex.matching(toks, j + 1) orelse continue;
                const hand: Allowed = writesAfter(src, toks, close);
                try hands.append(a, .{ .close = close, .allowed = hand });
                var s = j + 2;
                while (s < close) {
                    const e = lex.findTop(toks[0..close], s, .comma) orelse close;
                    if (toks[s].kind == .pipe) for (lams) |l| if (l.open == s) {
                        try c.handlerWrites(k, toks, lams, l, frames.items, hand, &events);
                    };
                    s = e + 1;
                }
            }
            if (t.kind == .lower and call and (!after_dot or qualified) and (std.mem.eql(u8, text, "scope") or std.mem.eql(u8, text, "switch"))) {
                const close = lex.matching(toks, j + 1) orelse continue;
                if (text[1] == 'c') {
                    const lit = literal(src, toks, j + 2, .comma);
                    try events.append(a, .{ .label = .{ .kind = .scope, .frames = try a.dupe(Frame, frames.items), .text = lit.text, .pos = lit.pos } });
                    try stack.append(a, .{ .close = close, .frame = .{ .scope = lit.text } });
                    try frames.append(a, .{ .scope = lit.text });
                } else {
                    try stack.append(a, .{ .close = close, .frame = .root });
                    try frames.append(a, .root);
                }
                continue;
            }
            if (t.kind == .lower and call and after_dot and !qualified and std.mem.eql(u8, text, "writes")) {
                const lit = literal(src, toks, j + 2, .rparen);
                try events.append(a, .{ .label = .{ .kind = .writes, .frames = try a.dupe(Frame, frames.items), .text = lit.text, .pos = lit.pos } });
                continue;
            }
            if (t.kind != .lower) continue;
            // A use of a definition: `name`, or `Mod.name` of a local module.
            var target: ?u32 = null;
            if (!after_dot) {
                target = c.defFrom(di, text);
            } else if (qualified) {
                target = c.defQualified(k, src[toks[j - 2].start..toks[j - 2].end], text);
            }
            const d = target orelse continue;
            const view = !in_body[j] and !composePart(src, toks, j, j);
            try events.append(a, .{ .ref = .{ .def = d, .frames = try a.dupe(Frame, frames.items), .pos = t.start, .view = view, .allowed = allowed } });
            if (!call) continue;
            const close = lex.matching(toks, j + 1) orelse continue;
            const fr: ?Frame = switch (c.defs.items[d].wrap) {
                .none => null,
                .scope => |s| .{ .scope = s },
                .loose => .{ .loose = c.defs.items[d].name },
            };
            if (fr) |f| {
                try stack.append(a, .{ .close = close, .frame = f });
                try frames.append(a, f);
            }
        }
        return events.items;
    }

    // ---- places ----

    fn solve(c: *Check) !void {
        const a = c.a;
        var work: std.ArrayList(struct { def: u32, ctx: Ctx }) = .empty;
        // The app's view (each name the app provides) is at the root.
        const h = tw.appHeader(c.files.items[0].src);
        if (std.mem.indexOfScalar(u8, h, '[')) |lb| {
            const rb = std.mem.indexOfScalarPos(u8, h, lb, ']') orelse h.len;
            var it = std.mem.tokenizeAny(u8, h[lb + 1 .. rb], ", \t\r\n");
            while (it.next()) |n| if (c.defIn(0, "", n)) |d| try work.append(a, .{ .def = d, .ctx = .{} });
        }
        while (work.pop()) |w| {
            const def = &c.defs.items[w.def];
            var ctx = w.ctx;
            if (def.ctxs.items.len >= max_ctxs) ctx = .{ .kind = .unknown };
            const seen = for (def.ctxs.items) |x| {
                if (x.eql(ctx)) break true;
            } else false;
            if (seen) continue;
            try def.ctxs.append(a, ctx);
            for (def.events) |e| switch (e) {
                .ref => |r| try work.append(a, .{ .def = r.def, .ctx = try c.under(ctx, r.frames) }),
                .label, .lens, .update => {},
            };
        }
        // A definition no place uses: its labels from the root are checked, the others not.
        for (c.defs.items) |*d| if (d.ctxs.items.len == 0) try d.ctxs.append(a, .{ .kind = .unknown });
        for (c.defs.items) |d| for (d.ctxs.items) |ctx| for (d.events) |e| switch (e) {
            .label => |l| {
                const at = try c.under(ctx, l.frames);
                if (l.text) |text| {
                    if (l.kind == .scope) {
                        _ = try c.scopeOf(at, text, .{ .file = d.file, .pos = l.pos });
                    } else try c.writes(at, text, d.file, l.pos);
                } else try c.mark(.{ .file = d.file, .pos = l.pos, .word = "", .kind = l.kind, .v = .{ .note = .not_literal } });
            },
            .ref => |r| if (r.view) if (c.defs.items[r.def].lens) |path|
                try c.placeCheck(.lens, try c.under(ctx, r.frames), path, r.allowed, d.file, r.pos, c.defs.items[r.def].name),
            .lens => |l| try c.placeCheck(.lens, try c.under(ctx, l.frames), l.path, l.allowed, d.file, l.pos, ""),
            .update => |u| try c.placeCheck(.update, try c.under(ctx, u.frames), u.path, u.allowed, d.file, u.pos, ""),
        };
    }

    // ---- L2: lenses and handler writes ----

    /// The `Lens.new(...)` at token `j` (its `(` at `j + 3`, its `)` at `close`): its
    /// field path when the getter and the modifier agree (empty: the identity); null
    /// when it cannot read them (a note) or they do not agree (an error).
    fn lensAt(c: *Check, k: u32, toks: []const lex.Tok, j: usize, close: usize) !?Path {
        const a = c.a;
        const src = c.files.items[k].src;
        const pos = toks[j].start;
        const unread: Mark = .{ .file = k, .pos = pos, .word = "", .kind = .lens, .v = .{ .note = .lens_form } };
        const lp = j + 3;
        const end = if (toks[close - 1].kind == .comma) close - 1 else close;
        const comma = lex.findTop(toks[0..end], lp + 1, .comma) orelse {
            try c.mark(unread);
            return null;
        };
        // The getter: `|m| m` or `|m| m.a.b`.
        const g0 = lp + 1;
        if (comma < g0 + 4 or toks[g0].kind != .pipe or toks[g0 + 1].kind != .lower or toks[g0 + 2].kind != .pipe) {
            try c.mark(unread);
            return null;
        }
        const m = src[toks[g0 + 1].start..toks[g0 + 1].end];
        const read = (try dotted(a, src, toks, g0 + 3, comma, m)) orelse {
            try c.mark(unread);
            return null;
        };
        // The modifier: `|m, f| f(m)`, `|m, f| { ..m, a: f(m.a) }`, `|m, f| { a: f(m.a) }`.
        const m0 = comma + 1;
        if (m0 + 6 > end or toks[m0].kind != .pipe or toks[m0 + 1].kind != .lower or toks[m0 + 2].kind != .comma or toks[m0 + 3].kind != .lower or toks[m0 + 4].kind != .pipe) {
            try c.mark(unread);
            return null;
        }
        const v = src[toks[m0 + 1].start..toks[m0 + 1].end];
        const f = src[toks[m0 + 3].start..toks[m0 + 3].end];
        const b = m0 + 5;
        const read_text = try std.fmt.allocPrint(a, "{s}{s}{s}", .{ m, if (read.len > 0) "." else "", try joinPath(a, read) });
        if (toks[b].kind == .lower and std.mem.eql(u8, src[toks[b].start..toks[b].end], f) and b + 4 == end and toks[b + 1].kind == .lparen and
            toks[b + 2].kind == .lower and std.mem.eql(u8, src[toks[b + 2].start..toks[b + 2].end], v) and toks[b + 3].kind == .rparen)
        {
            if (read.len == 0) return read;
            try c.mark(.{ .file = k, .pos = toks[b].start, .word = "", .kind = .lens, .v = .{ .mismatch = .{ .read = read_text, .wrote = v, .applies = false } } });
            return null;
        }
        if (toks[b].kind != .lbrace or lex.matching(toks, b) != end - 1) {
            try c.mark(unread);
            return null;
        }
        var ws: std.ArrayList(Write) = .empty;
        if (!try readRecord(a, src, toks, b, end - 1, v, &.{}, f, &ws, true) or ws.items.len == 0) {
            try c.mark(unread);
            return null;
        }
        for (ws.items) |w| {
            if (!samePath(w.path, read)) {
                try c.mark(.{ .file = k, .pos = w.pos, .word = "", .kind = .lens, .v = .{ .mismatch = .{ .read = read_text, .wrote = try joinPath(a, w.path), .applies = false } } });
                return null;
            }
            if (w.applied) |ap| if (!samePath(ap, read)) {
                try c.mark(.{ .file = k, .pos = w.pos, .word = "", .kind = .lens, .v = .{ .mismatch = .{ .read = read_text, .wrote = try std.fmt.allocPrint(a, "{s}.{s}", .{ v, try joinPath(a, ap) }), .applies = true } } });
                return null;
            };
        }
        return read;
    }

    /// The fields that the record updates `{ ..p, f: ... }` of a parameter `p` in the
    /// handler function `l` write, as update events.
    fn handlerWrites(c: *Check, k: u32, toks: []const lex.Tok, lams: []const Lam, l: Lam, frames: []const Frame, allowed: Allowed, events: *std.ArrayList(Event)) !void {
        const a = c.a;
        const src = c.files.items[k].src;
        var i = l.close + 1;
        while (i + 3 < l.end) : (i += 1) {
            if (toks[i].kind != .lbrace or toks[i + 1].kind != .dotdot or toks[i + 2].kind != .lower) continue;
            if (toks[i + 3].kind != .comma and toks[i + 3].kind != .rbrace) continue;
            const v = src[toks[i + 2].start..toks[i + 2].end];
            if (!hasName(l.params, v)) continue;
            // A function inside that binds the same name: not this handler's part.
            const shadowed = for (lams) |n| {
                if (n.open > l.open and n.close < i and i < n.end and hasName(n.params, v)) break true;
            } else false;
            if (shadowed) continue;
            const rb = lex.matching(toks, i) orelse return;
            var ws: std.ArrayList(Write) = .empty;
            if (try readRecord(a, src, toks, i, rb, v, &.{}, null, &ws, true)) {
                for (ws.items) |w| try events.append(a, .{ .update = .{ .frames = try a.dupe(Frame, frames), .pos = w.pos, .path = w.path, .allowed = allowed } });
            } else try c.mark(.{ .file = k, .pos = toks[i].start, .word = "", .kind = .update, .v = .{ .note = .update_form } });
            i = rb;
        }
    }

    /// The paths that the labels `allowed` give in `ctx` (entry paths); `all`: no
    /// limit; `skip`: no check, with no note (L1 notes the label).
    const Set = union(enum) { all, skip, note: Note, paths: []const []const u8 };

    fn allowedSet(c: *Check, ctx: Ctx, allowed: Allowed) !Set {
        switch (allowed) {
            .unread => return .skip,
            .scope => {
                if (ctx.loose) |n| return .{ .note = .{ .loose = n } };
                return switch (ctx.kind) {
                    .root => .all,
                    .unknown => .{ .note = .unknown_scope },
                    .scoped => if (try c.entries(ctx.scope)) |ps| .{ .paths = ps } else .skip,
                };
            },
            .labels => |text| {
                var out: std.ArrayList([]const u8) = .empty;
                var it = std.mem.tokenizeScalar(u8, text, ' ');
                while (it.next()) |w0| {
                    var w = w0;
                    if (w[0] == '=') w = w[1..];
                    if (w.len == 0) continue;
                    if (std.mem.eql(u8, w, "*") or std.mem.eql(u8, w, "/")) return .all;
                    if (std.ascii.isDigit(w[0])) return .skip;
                    if (std.mem.eql(u8, w, "@local")) {
                        const local = if (ctx.pair) |p| p[0] else switch (ctx.kind) {
                            .root => return .all,
                            .unknown => return .skip,
                            .scoped => ctx.scope,
                        };
                        try out.appendSlice(c.a, (try c.entries(local)) orelse return .skip);
                        continue;
                    }
                    if (std.mem.eql(u8, w, "@shared")) {
                        if (ctx.pair) |p| {
                            try out.appendSlice(c.a, (try c.entries(p[1])) orelse return .skip);
                            continue;
                        }
                        w = "shared";
                    }
                    const cands = try c.joins(ctx, w);
                    if (try c.verdict(ctx, cands) != .ok) return .skip;
                    for (cands) |p| switch (try c.paths.lookup(c.a, p)) {
                        .found => |e| try out.append(c.a, e),
                        else => {},
                    };
                }
                return .{ .paths = out.items };
            },
        }
    }

    /// The entry paths of label paths; null when one is not a path.
    fn entries(c: *Check, ps: []const []const u8) !?[]const []const u8 {
        const out = try c.a.alloc([]const u8, ps.len);
        for (ps, out) |p, *o| o.* = switch (try c.paths.lookup(c.a, p)) {
            .found => |e| e,
            else => return null,
        };
        return out;
    }

    /// L2: the lens path or the written path `path` (relative to the part at its place)
    /// must lie under the labels `allowed` in `ctx`. The part is not known: the check
    /// passes when some path of the model ends with `path` and lies under a label (and
    /// under the side of the pair, for `local.x` and `shared.x` in a pair scope).
    fn placeCheck(c: *Check, kind: LabelKind, ctx: Ctx, path: Path, allowed: Allowed, file: u32, pos: u32, word: []const u8) !void {
        const set = try c.allowedSet(ctx, allowed);
        const ps = switch (set) {
            .all => return c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .ok }),
            .skip => return,
            .note => |n| return c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .{ .note = n } }),
            .paths => |ps| ps,
        };
        // `local.x` and `shared.x` of a pair part: `x` under that side.
        var base: ?[]const []const u8 = null;
        var rest = path;
        if (ctx.pair) |p| if (path.len > 0) {
            const half: ?usize = if (std.mem.eql(u8, path[0], "local")) 0 else if (std.mem.eql(u8, path[0], "shared")) 1 else null;
            if (half) |sd| {
                base = (try c.entries(p[sd])) orelse return;
                rest = path[1..];
            }
        };
        if (rest.len == 0 and base == null) return c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .ok });
        var any = false;
        var partial = false;
        for (c.paths.entries) |e| {
            if (e.path.len == 0) continue;
            if (base) |bs| {
                const in = for (bs) |b| {
                    if (isUnder(e.path, b)) break true;
                } else false;
                if (!in) continue;
            }
            const hit = if (rest.len == 0) for (base.?) |b| {
                if (isUnder(e.path, b) and std.mem.trimEnd(u8, e.path[b.len..], "[]").len == 0) break true;
            } else false else blk: {
                const opens = switch (e.kind) {
                    .leaf => true,
                    .record => |open| open,
                    else => false,
                };
                for (1..rest.len + 1) |n| if ((n == rest.len or opens) and endsWith(e.path, rest[0..n])) break :blk true;
                break :blk false;
            };
            if (!hit) continue;
            any = true;
            for (ps) |q| {
                if (isUnder(e.path, q)) return c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .ok });
                partial = partial or isUnder(q, e.path);
            }
        }
        const text = try joinPath(c.a, path);
        if (!any) return c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .{ .note = .{ .no_place = text } } });
        if (partial) return c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .{ .note = .{ .partial = .{ .path = text, .allowed = ps } } } });
        try c.mark(.{ .file = file, .pos = pos, .word = word, .kind = kind, .v = .{ .outside = .{ .path = text, .allowed = ps, .by_labels = allowed == .labels } } });
    }

    /// The scope after `frames` in `ctx`.
    fn under(c: *Check, ctx_in: Ctx, frames: []const Frame) !Ctx {
        var ctx = ctx_in;
        for (frames) |f| switch (f) {
            .root => ctx = .{ .loose = ctx.loose },
            .loose => |n| ctx.loose = n,
            .scope => |s| ctx = if (s) |text| try c.scopeOf(ctx, text, null) else .{ .kind = .unknown, .loose = ctx.loose },
        };
        return ctx;
    }

    const At = struct { file: u32, pos: u32 };

    /// The scope inside `scope(text, ...)` in `ctx` (hostlib/engine/compile.zig, op 7).
    /// With `at`, the verdict of each label word is marked.
    fn scopeOf(c: *Check, ctx: Ctx, text: []const u8, at: ?At) !Ctx {
        const half: ?usize = if (std.mem.eql(u8, text, "@local")) 0 else if (std.mem.eql(u8, text, "@shared")) 1 else null;
        if (half) |s| if (ctx.pair) |p| return .{ .kind = .scoped, .scope = p[s], .pair = p, .loose = ctx.loose };
        if (text.len == 0) return .{ .kind = ctx.kind, .scope = ctx.scope, .loose = ctx.loose };
        if (std.mem.eql(u8, text, "@local")) return .{ .kind = ctx.kind, .scope = ctx.scope, .loose = ctx.loose };
        if (std.mem.eql(u8, text, "@shared")) return c.scopeOf(ctx, "shared", if (at) |x| .{ .file = x.file, .pos = x.pos + 1 } else null);
        if (std.mem.indexOfScalar(u8, text, '|')) |bar| {
            const l = try c.side(ctx, text[0..bar], at, 0);
            const r = try c.side(ctx, text[bar + 1 ..], at, bar + 1);
            const ls = l orelse return .{ .kind = .unknown, .loose = ctx.loose };
            const rs = r orelse return .{ .kind = .unknown, .loose = ctx.loose };
            if (ls.len == 0 or rs.len == 0) return .{ .loose = ctx.loose };
            return .{ .kind = .scoped, .scope = try std.mem.concat(c.a, []const u8, &.{ ls, rs }), .pair = .{ ls, rs }, .loose = ctx.loose };
        }
        const s = try c.side(ctx, text, at, 0) orelse return .{ .kind = .unknown, .loose = ctx.loose };
        if (s.len == 0) return .{ .loose = ctx.loose };
        return .{ .kind = .scoped, .scope = s, .loose = ctx.loose };
    }

    /// The paths of the label words of `text` (one side of a scope) joined to `ctx`;
    /// empty: the root (`/`); null: a word that is not a path or not checked.
    fn side(c: *Check, ctx: Ctx, text: []const u8, at: ?At, base: usize) !?[]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        var bad = false;
        var it = std.mem.tokenizeScalar(u8, text, ' ');
        while (it.next()) |w| {
            const pos: u32 = @intCast(base + (@intFromPtr(w.ptr) - @intFromPtr(text.ptr)));
            if (std.mem.eql(u8, w, "/")) return &.{};
            const cands = try c.joins(ctx, w);
            const v = try c.verdict(ctx, cands);
            if (at) |x| try c.mark(.{ .file = x.file, .pos = x.pos + pos, .word = w, .kind = .scope, .v = v });
            if (v != .ok) {
                bad = true;
                continue;
            }
            for (cands) |p| if ((try c.paths.lookup(c.a, p)) == .found) try out.append(c.a, p);
        }
        if (bad) return null;
        return out.items;
    }

    /// The paths a label word names in `ctx` (compile.zig `underScope`, `scopeText`):
    /// null when the scope is not known.
    fn joins(c: *Check, ctx: Ctx, w: []const u8) ![]const []const u8 {
        if (w[0] == '/') return try c.a.dupe([]const u8, &.{w[1..]});
        if (ctx.kind == .root) return try c.a.dupe([]const u8, &.{w});
        if (ctx.kind == .unknown) return &.{};
        for (ctx.scope) |s| if (std.mem.startsWith(u8, w, s) and (w.len == s.len or w[s.len] == '.' or w[s.len] == '[')) return try c.a.dupe([]const u8, &.{w});
        const out = try c.a.alloc([]const u8, ctx.scope.len);
        for (ctx.scope, out) |s, *o| o.* = try std.fmt.allocPrint(c.a, "{s}{s}{s}", .{ s, if (w[0] == '[') "" else ".", w });
        return out;
    }

    /// One of the paths is a path: ok.
    fn verdict(c: *Check, ctx: Ctx, cands: []const []const u8) !Verdict {
        if (cands.len == 0) return .{ .note = .unknown_scope };
        var first_err: ?Verdict = null;
        var unread: ?Verdict = null;
        for (cands) |p| {
            const l = try c.paths.lookup(c.a, p);
            switch (l) {
                .found => return .ok,
                .unread => |u| if (unread == null) {
                    unread = .{ .note = .{ .unread = .{ .full = p, .at = u.at, .why = u.why } } };
                },
                else => if (first_err == null) {
                    first_err = .{ .err = .{ .full = p, .why = l } };
                },
            }
        }
        if (ctx.loose) |n| return .{ .note = .{ .loose = n } };
        return unread orelse first_err.?;
    }

    /// The words of `.writes(text)` in `ctx` (compile.zig `labelsSet`, `underScope`).
    fn writes(c: *Check, ctx: Ctx, text: []const u8, file: u32, pos: u32) !void {
        var it = std.mem.tokenizeScalar(u8, text, ' ');
        while (it.next()) |w0| {
            var w = w0;
            const off: u32 = @intCast(@intFromPtr(w0.ptr) - @intFromPtr(text.ptr));
            if (w[0] == '=') w = w[1..];
            if (w.len == 0 or std.mem.eql(u8, w, "*") or std.mem.eql(u8, w, "/") or std.ascii.isDigit(w[0])) continue;
            if (std.mem.eql(u8, w, "@local")) continue;
            if (std.mem.eql(u8, w, "@shared")) {
                if (ctx.pair != null) continue;
                w = "shared";
            }
            const v = try c.verdict(ctx, try c.joins(ctx, w));
            try c.mark(.{ .file = file, .pos = pos + off + @intFromBool(w0[0] == '='), .word = w0, .kind = .writes, .v = v });
        }
    }

    /// Keep the best verdict of a word: ok over a note over an error.
    fn mark(c: *Check, m: Mark) !void {
        const rank = struct {
            fn of(v: Verdict) u8 {
                return switch (v) {
                    .ok => 2,
                    .note => 1,
                    .err, .mismatch, .outside => 0,
                };
            }
        }.of;
        for (c.marks.items) |*x| if (x.file == m.file and x.pos == m.pos) {
            if (rank(m.v) > rank(x.v)) x.* = m;
            return;
        };
        try c.marks.append(c.a, m);
    }

    // ---- messages ----

    fn report(c: *Check) !Result {
        const a = c.a;
        std.sort.heap(Mark, c.marks.items, {}, struct {
            fn lt(_: void, x: Mark, y: Mark) bool {
                return x.file < y.file or (x.file == y.file and x.pos < y.pos);
            }
        }.lt);
        var res: Result = .{};
        var out: std.ArrayList(u8) = .empty;
        for (c.files.items, 0..) |f, k| {
            var d: diagm.Diag = .{ .gpa = a, .file = f.path, .src = f.src };
            for (c.marks.items) |m| if (m.file == k) switch (m.v) {
                .ok => {},
                .err => |e| {
                    const body = try c.errText(m, e.full, e.why);
                    if (d.report(m.pos, "UNKNOWN LABEL", "{s}", .{body}) == error.OutOfMemory) return error.OutOfMemory;
                },
                .mismatch => |x| {
                    const body = if (x.applies)
                        try std.fmt.allocPrint(a, "The lens reads `{s}`, but its modifier gives the function the value `{s}`. The getter and the modifier of a lens must name the same field, else a write through the lens changes another place than the one it reads.", .{ x.read, x.wrote })
                    else
                        try std.fmt.allocPrint(a, "The lens reads `{s}`, but its modifier writes `{s}`. The getter and the modifier of a lens must name the same field, else a write through the lens changes another place than the one it reads.", .{ x.read, x.wrote });
                    if (d.report(m.pos, "LENS MISMATCH", "{s}", .{body}) == error.OutOfMemory) return error.OutOfMemory;
                },
                .outside => |x| {
                    const title = if (m.kind == .lens)
                        (if (x.by_labels) "LENS OUTSIDE LABELS" else "LENS OUTSIDE SCOPE")
                    else
                        (if (x.by_labels) "WRITE OUTSIDE LABELS" else "WRITE OUTSIDE SCOPE");
                    if (d.report(m.pos, title, "{s}", .{try c.outsideText(m, x.path, x.allowed, x.by_labels)}) == error.OutOfMemory) return error.OutOfMemory;
                },
                .note => |n| try d.warn(m.pos, "NOT CHECKED", "{s}", .{try c.noteText(m, n)}),
            };
            res.errors += d.errors;
            res.notes += d.warnings;
            try out.appendSlice(a, d.out.items);
        }
        res.out = out.items;
        return res;
    }

    fn what(c: *Check, m: Mark) []const u8 {
        _ = c;
        return switch (m.kind) {
            .scope => "label scope",
            .writes => "write label",
            .lens => "lens",
            .update => "write",
        };
    }

    /// `the lens `rows_lens`` or `the lens`; `the handler`.
    fn who(c: *Check, m: Mark) ![]const u8 {
        if (m.kind == .update) return "The handler";
        if (m.word.len == 0) return "The lens";
        return std.fmt.allocPrint(c.a, "The lens `{s}`", .{m.word});
    }

    fn outsideText(c: *Check, m: Mark, path: []const u8, allowed: []const []const u8, by_labels: bool) ![]const u8 {
        const a = c.a;
        var list: std.ArrayList(u8) = .empty;
        for (allowed, 0..) |p, k| try list.print(a, "{s}`{s}`", .{ if (k == 0) "" else ", ", if (p.len == 0) "/" else p });
        const verb = if (m.kind == .lens) "reads" else "writes";
        if (by_labels) return std.fmt.allocPrint(a, "{s} {s} `{s}`, which is not under the write labels of the handler ({s}). Add the field to `.writes(...)`, or correct the field.", .{ try c.who(m), verb, path, list.items });
        if (m.kind == .lens) return std.fmt.allocPrint(a, "{s} reads `{s}`, which is not under the label scope around it ({s}). Correct the scope label, or move the lens into a scope of its field.", .{ try c.who(m), path, list.items });
        return std.fmt.allocPrint(a, "The handler writes `{s}`, which is not under the label scope around it ({s}), and the handler has no `.writes(...)`. Add a write label, or correct the scope label.", .{ path, list.items });
    }

    /// `todos[]` (`Todo`), or the model.
    fn place(c: *Check, at: []const u8) ![]const u8 {
        if (at.len == 0) return std.fmt.allocPrint(c.a, "the model `{s}`", .{c.model});
        const e = c.paths.get(at).?;
        return std.fmt.allocPrint(c.a, "`{s}` (`{s}`)", .{ at, e.ty });
    }

    fn names(c: *Check, full: []const u8, word: []const u8) ![]const u8 {
        const w = if (word.len > 0 and word[0] == '=') word[1..] else word;
        if (std.mem.eql(u8, full, w) or (w.len > 0 and w[0] == '/' and std.mem.eql(u8, full, w[1..]))) return std.fmt.allocPrint(c.a, "`{s}`", .{w});
        return std.fmt.allocPrint(c.a, "`{s}` (here `{s}`)", .{ w, full });
    }

    fn errText(c: *Check, m: Mark, full: []const u8, why: tw.Paths.Lookup) ![]const u8 {
        const a = c.a;
        const n = try c.names(full, m.word);
        return switch (why) {
            .missing => |x| blk: {
                const fields = try c.paths.children(a, x.at);
                var hint = try gen.didYouMean(a, fields, x.name, "", "");
                if (hint.len == 0 and fields.len > 0) {
                    var list: std.ArrayList(u8) = .empty;
                    for (fields, 0..) |f, k| try list.print(a, "{s}`{s}`", .{ if (k == 0) "" else ", ", f });
                    hint = try std.fmt.allocPrint(a, " The fields there are {s}.", .{list.items});
                }
                break :blk std.fmt.allocPrint(a, "The {s} {s} is not a path of `{s}`: {s} has no field `{s}`.{s}", .{ c.what(m), n, c.model, try c.place(x.at), x.name, hint });
            },
            .not_list => |at| std.fmt.allocPrint(a, "The {s} {s} is not a path of `{s}`: {s} is not a list, so it has no `[]`.", .{ c.what(m), n, c.model, try c.place(at) }),
            .no_fields => |at| std.fmt.allocPrint(a, "The {s} {s} is not a path of `{s}`: {s} has no fields.", .{ c.what(m), n, c.model, try c.place(at) }),
            else => unreachable,
        };
    }

    fn noteText(c: *Check, m: Mark, n: Note) ![]const u8 {
        const a = c.a;
        return switch (n) {
            .unread => |u| std.fmt.allocPrint(a, "The {s} {s} is under {s}: {s}, which boink check does not open. The label is not checked.", .{ c.what(m), try c.names(u.full, m.word), try c.place(u.at), u.why.text() }),
            .not_literal => std.fmt.allocPrint(a, "The {s} is not a string literal, so boink check does not check it.", .{c.what(m)}),
            .unlexed => std.fmt.allocPrint(a, "boink check cannot read the definition `{s}`, so its labels are not checked.", .{m.word}),
            .unknown_scope => if (m.kind == .lens or m.kind == .update)
                std.fmt.allocPrint(a, "{s} is in a label scope that boink check does not know (no use of this definition from the view, or a scope around it that is not checked). The {s} is not checked.", .{ try c.who(m), c.what(m) })
            else
                std.fmt.allocPrint(a, "The {s} `{s}` is relative to the label scope around it, and boink check does not know that scope (no use of this definition from the view, or a scope around it that is not checked). The label is not checked.", .{ c.what(m), m.word }),
            .loose => |f| if (m.kind == .lens or m.kind == .update)
                std.fmt.allocPrint(a, "{s} is in a call of `{s}`, which makes a label scope that boink check does not follow. The {s} is not checked.", .{ try c.who(m), f, c.what(m) })
            else
                std.fmt.allocPrint(a, "The {s} `{s}` is in a call of `{s}`, which makes a label scope that boink check does not follow. The label is not checked.", .{ c.what(m), m.word, f }),
            .lens_form => std.fmt.allocPrint(a, "boink check reads a lens of the form `Lens.new(|m| m.f, |m, g| {{ ..m, f: g(m.f) }})`. This lens has another form, so it is not checked.", .{}),
            .update_form => std.fmt.allocPrint(a, "boink check cannot read this record update of the handler's part, so the fields it writes are not checked.", .{}),
            .partial => |p| blk: {
                var list: std.ArrayList(u8) = .empty;
                for (p.allowed, 0..) |q, i| try list.print(a, "{s}`{s}`", .{ if (i == 0) "" else ", ", q });
                break :blk std.fmt.allocPrint(a, "{s} {s} `{s}` as a whole value, and the labels name parts of it ({s}). boink check cannot tell which parts change, so the {s} is not checked.", .{ try c.who(m), if (m.kind == .lens) "reads" else "writes", p.path, list.items, c.what(m) });
            },
            .no_place => |p| std.fmt.allocPrint(a, "{s} {s} `{s}`, and no path of `{s}` ends with it: the part at this place is not one that boink check can find. The {s} is not checked.", .{ try c.who(m), if (m.kind == .lens) "reads" else "writes", p, c.model, c.what(m) }),
        };
    }
};

/// What a call of the function with body `toks` adds: `f = |..., x| scope("lit", x)`
/// adds the scope `lit`; another function that makes a scope or a switch is loose.
fn wrapOf(src: []const u8, toks: []const lex.Tok) @FieldType(Def, "wrap") {
    if (toks.len == 0 or toks[0].kind != .pipe) return .none;
    const close_pipe = for (toks[1..], 1..) |t, i| {
        if (t.kind == .pipe) break i;
    } else return .none;
    var makes = false;
    for (toks[0 .. toks.len - 1], 1..) |t, i| {
        const name = src[t.start..t.end];
        makes = makes or (t.kind == .lower and toks[i].kind == .lparen and (std.mem.eql(u8, name, "scope") or std.mem.eql(u8, name, "switch")));
    }
    if (!makes) return .none;
    // The exact form: `|ps| [Mod.]scope("lit", p)`.
    var j = close_pipe + 1;
    if (j + 1 < toks.len and toks[j].kind == .upper and toks[j + 1].kind == .dot) j += 2;
    if (toks.len - j == 6 and std.mem.eql(u8, src[toks[j].start..toks[j].end], "scope") and toks[j + 1].kind == .lparen) {
        const lit = literal(src, toks, j + 2, .comma);
        const v = toks[j + 4];
        if (lit.text) |s| if (v.kind == .lower and toks[j + 5].kind == .rparen) {
            for (toks[1..close_pipe]) |pt| if (pt.kind == .lower and std.mem.eql(u8, src[pt.start..pt.end], src[v.start..v.end])) return .{ .scope = s };
        };
    }
    return .loose;
}

/// The string literal at token `j` followed by token `next`: its text (no quotes) and
/// the offset of its first letter; a text of null when it is not a plain literal.
fn literal(src: []const u8, toks: []const lex.Tok, j: usize, next: lex.Kind) struct { text: ?[]const u8, pos: u32 } {
    if (j >= toks.len) return .{ .text = null, .pos = if (toks.len > 0) toks[toks.len - 1].start else 0 };
    const t = toks[j];
    const s = src[t.start..t.end];
    const plain = t.kind == .str and s.len >= 2 and s[0] == '"' and s[s.len - 1] == '"' and std.mem.indexOfScalar(u8, s, '\\') == null;
    if (!plain or j + 1 >= toks.len or toks[j + 1].kind != next) return .{ .text = null, .pos = t.start };
    return .{ .text = s[1 .. s.len - 1], .pos = t.start + 1 };
}

// ---- L2: the syntax of lenses and handlers ----

/// A function literal `|params| body`: the tokens of its pipes and the end of its
/// body (the `,` or closer after it, or the end).
const Lam = struct { open: usize, close: usize, end: usize, params: []const []const u8 };

fn lambdas(a: Allocator, src: []const u8, toks: []const lex.Tok) ![]const Lam {
    var out: std.ArrayList(Lam) = .empty;
    for (toks, 0..) |t, i| {
        if (t.kind != .pipe) continue;
        // A `|` that opens a function, not an alternative of a pattern.
        if (i > 0) {
            const p = toks[i - 1];
            const ps = src[p.start..p.end];
            const opens = switch (p.kind) {
                .lparen, .comma, .eq, .lbrack, .lbrace, .fat_arrow, .colon => true,
                .lower => std.mem.eql(u8, ps, "else") or std.mem.eql(u8, ps, "return"),
                .op => std.mem.eql(u8, ps, "->") or std.mem.eql(u8, ps, "|>"),
                else => false,
            };
            if (!opens) continue;
        }
        var params: std.ArrayList([]const u8) = .empty;
        var depth: usize = 0;
        var close: ?usize = null;
        var q = i + 1;
        while (q < toks.len) : (q += 1) {
            const k = toks[q].kind;
            if (k == .pipe and depth == 0) {
                close = q;
                break;
            }
            if (k == .lparen or k == .lbrack or k == .lbrace) depth += 1;
            if (k == .rparen or k == .rbrack or k == .rbrace) {
                if (depth == 0) break;
                depth -= 1;
            }
            if (k == .lower and src[toks[q].start] != '_') try params.append(a, src[toks[q].start..toks[q].end]);
        }
        const cl = close orelse continue;
        var end = cl + 1;
        depth = 0;
        while (end < toks.len) : (end += 1) {
            const k = toks[end].kind;
            if (depth == 0 and (k == .comma or k == .rparen or k == .rbrack or k == .rbrace)) break;
            if (k == .lparen or k == .lbrack or k == .lbrace) depth += 1;
            if (k == .rparen or k == .rbrack or k == .rbrace) depth -= 1;
        }
        try out.append(a, .{ .open = i, .close = cl, .end = end, .params = params.items });
    }
    return out.items;
}

/// The labels of the handler call that closes at `close`: the `.writes("...")` in the
/// chain of calls after it, else the scope.
fn writesAfter(src: []const u8, toks: []const lex.Tok, close: usize) Allowed {
    var q = close + 1;
    while (q + 2 < toks.len and toks[q].kind == .dot and toks[q + 1].kind == .lower and toks[q + 2].kind == .lparen) {
        if (std.mem.eql(u8, src[toks[q + 1].start..toks[q + 1].end], "writes")) {
            const lit = literal(src, toks, q + 3, .rparen);
            return if (lit.text) |t| .{ .labels = t } else .unread;
        }
        q = (lex.matching(toks, q + 2) orelse return .scope) + 1;
    }
    return .scope;
}

/// The lens at tokens `s..e` is a part of a composed lens (`x.compose(y)`): its path
/// is not the path of the whole.
fn composePart(src: []const u8, toks: []const lex.Tok, s: usize, e: usize) bool {
    const isCompose = struct {
        fn f(sr: []const u8, t: lex.Tok) bool {
            return t.kind == .lower and std.mem.eql(u8, sr[t.start..t.end], "compose");
        }
    }.f;
    if (e + 2 < toks.len and toks[e + 1].kind == .dot and isCompose(src, toks[e + 2])) return true;
    // The call whose arguments hold it.
    var depth: usize = 0;
    var q = s;
    while (q > 0) {
        q -= 1;
        const k = toks[q].kind;
        if (k == .rparen or k == .rbrack or k == .rbrace) depth += 1;
        if (k == .lparen or k == .lbrack or k == .lbrace) {
            if (depth == 0) return k == .lparen and q > 0 and isCompose(src, toks[q - 1]);
            depth -= 1;
        }
    }
    return false;
}

/// `v.a.b` in tokens `s..e` (exactly): the path `a`, `b`; empty for `v` alone.
fn dotted(a: Allocator, src: []const u8, toks: []const lex.Tok, s: usize, e: usize, v: []const u8) !?Path {
    if (s >= e or toks[s].kind != .lower or !std.mem.eql(u8, src[toks[s].start..toks[s].end], v)) return null;
    var out: std.ArrayList([]const u8) = .empty;
    var q = s + 1;
    while (q < e) : (q += 2) {
        if (q + 1 >= e or toks[q].kind != .dot or toks[q + 1].kind != .lower) return null;
        try out.append(a, src[toks[q + 1].start..toks[q + 1].end]);
    }
    return out.items;
}

fn joinPath(a: Allocator, p: Path) ![]const u8 {
    return std.mem.join(a, ".", p);
}

fn samePath(x: Path, y: Path) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (!std.mem.eql(u8, p, q)) return false;
    return true;
}

fn hasName(names: []const []const u8, n: []const u8) bool {
    for (names) |x| if (std.mem.eql(u8, x, n)) return true;
    return false;
}

/// The entry path `p` is `q` or under it (`q` empty: the root).
fn isUnder(p: []const u8, q: []const u8) bool {
    if (q.len == 0) return true;
    return std.mem.startsWith(u8, p, q) and (p.len == q.len or p[q.len] == '.' or p[q.len] == '[');
}

/// The field names of the entry path `p` (with no `[]`) end with `names`.
fn endsWith(p: []const u8, names: Path) bool {
    var rest = p;
    var n = names.len;
    while (n > 0) {
        n -= 1;
        rest = std.mem.trimEnd(u8, rest, "[]");
        const dot = std.mem.lastIndexOfScalar(u8, rest, '.');
        const seg = if (dot) |d| rest[d + 1 ..] else rest;
        if (!std.mem.eql(u8, std.mem.trimEnd(u8, seg, "[]"), names[n])) return false;
        if (n == 0) return true;
        rest = if (dot) |d| rest[0..d] else return false;
    }
    return true;
}

/// A field a record update writes: its path, the place of its name, and the path
/// `x` of a value `f(v.x)` (a lens modifier).
const Write = struct { path: Path, pos: u32, applied: ?Path = null };

/// The fields that the record `{ ..v.prefix, a: x, ... }` (tokens `lb..rb`) writes. A
/// field whose value is `{ ..v.prefix.a, ... }` is read in turn. With `top`, a record
/// with no `..` (a whole new value) is read too: a field `a: v.a` there is a copy.
/// With `f`, a value `f(v.x)` gives `x` (a lens modifier). False: it cannot read it.
fn readRecord(a: Allocator, src: []const u8, toks: []const lex.Tok, lb: usize, rb: usize, v: []const u8, prefix: Path, f: ?[]const u8, out: *std.ArrayList(Write), top: bool) !bool {
    var i = lb + 1;
    const update = i < rb and toks[i].kind == .dotdot;
    if (update) {
        const e = lex.findTop(toks[0..rb], i + 1, .comma) orelse rb;
        const base = (try dotted(a, src, toks, i + 1, e, v)) orelse return false;
        if (!samePath(base, prefix)) return false;
        i = e + 1;
    } else if (!top) return false;
    while (i < rb) {
        const t = toks[i];
        if (t.kind != .lower) return false;
        const name = src[t.start..t.end];
        const path = try std.mem.concat(a, []const u8, &.{ prefix, &.{name} });
        if (i + 1 >= rb or toks[i + 1].kind == .comma) {
            // `{ ..v, a }`: the local `a`.
            try out.append(a, .{ .path = path, .pos = t.start });
            i += 2;
            continue;
        }
        if (toks[i + 1].kind != .colon) return false;
        const s = i + 2;
        const e = lex.findTop(toks[0..rb], s, .comma) orelse rb;
        if (s >= e) return false;
        i = e + 1;
        // `a: v.a` in a whole new value: a copy.
        if (!update) if (try dotted(a, src, toks, s, e, v)) |p| if (samePath(p, path)) continue;
        // `a: { ..v.a, b: ... }`: the fields of `a` it writes.
        if (toks[s].kind == .lbrace and lex.matching(toks, s) == e - 1 and e - s > 2 and toks[s + 1].kind == .dotdot) {
            const be = lex.findTop(toks[0 .. e - 1], s + 2, .comma) orelse e - 1;
            if (try dotted(a, src, toks, s + 2, be, v)) |p| if (samePath(p, path)) {
                if (!try readRecord(a, src, toks, s, e - 1, v, path, f, out, false)) return false;
                continue;
            };
        }
        var applied: ?Path = null;
        if (f) |fname| if (toks[s].kind == .lower and std.mem.eql(u8, src[toks[s].start..toks[s].end], fname) and s + 1 < e and toks[s + 1].kind == .lparen and lex.matching(toks, s + 1) == e - 1) {
            applied = try dotted(a, src, toks, s + 2, e - 1, v);
        };
        try out.append(a, .{ .path = path, .pos = t.start, .applied = applied });
    }
    return true;
}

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

fn checkText(a: Allocator, files: []const [2][]const u8) !Result {
    var fs: Files = .{ .files = files };
    return checkApp(a, .{ .ctx = &fs, .read = Files.read }, files[0][0]);
}

const head =
    \\app [Model, init!, view] { pf: platform "p/main.roc" }
    \\
    \\import html.Html exposing [scope, el, each, switch, text]
    \\
    \\Row : { id : Str, n : I64, tags : List(Str) }
    \\Mode := [A, B]
    \\
    \\Model : { rows : List(Row), sel : Str, mode : Mode, draft : Str }
    \\
;

test "labels: correct labels pass (nested, relative, from the root, items, pairs, switch, wrappers)" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        "row = el(\"li\", [Html.on_click(|r| r).writes(\"[].n [].tags\")], [scope(\"[].tags\", each(tl, |t| t, text(\"t\")))])\n" ++
        "\n" ++
        "in_rows = |v| scope(\"/rows\", v)\n" ++
        "\n" ++
        "branch = |key|\n" ++
        "\tscope(\"/rows sel\", el(\"li\", [], [in_rows(el(\"b\", [Html.on_click(|w| w).writes(\"[].n\")], [])), scope(\"/sel\", text(key))]))\n" ++
        "\n" ++
        "view =\n" ++
        "\tel(\"div\", [], [\n" ++
        "\t\tscope(\"draft\", el(\"input\", [Html.on_click(|m| m).writes(\"draft /rows =/rows\")], [])),\n" ++
        "\t\tscope(\"rows\", each(rl, |r| r.id, row)),\n" ++
        "\t\tscope(\"rows|sel\", Html.each_sel(rl, |r| r.id, sl, scope(\"@local\", el(\"i\", [Html.on_click(|r| r).writes(\"@shared\")], [])))),\n" ++
        "\t\tscope(\"mode\", switch(|m| m.mode, branch)),\n" ++
        "\t\tscope(\"mode\", switch(|m| m.mode, |_k| scope(\"draft\", text(\"d\")))),\n" ++
        "\t\tscope(\"rows\", scope(\"rows.n\", text(\"x\"))),\n" ++
        "\t\tin_rows(el(\"b\", [Html.on_click(|m| m).writes(\"[].tags\")], [])),\n" ++
        "\t])\n" ++
        "";
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqualStrings("", r.out);
}

test "labels: a wrong label in a scope and in .writes is an error with a hint" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        \\row = el("li", [Html.on_click(|r| r).writes("[].tagz")], [])
        \\
        \\view = el("div", [], [scope("rowz", text("x")), scope("rows", each(rl, |r| r.id, row)), scope("draft", el("i", [Html.on_click(|m| m).writes("/sell")], []))])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 3), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.out, "`rows[]` (`Row`) has no field `tagz`. Did you mean `tags`?") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The label scope `rowz` is not a path of `Model`: the model `Model` has no field `rowz`. Did you mean `rows`?") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "`sell`") != null);
    // The caret is at the word: `rowz` in line 12.
    try testing.expect(std.mem.indexOf(u8, r.out, "app.roc:11:30") != null);
}

test "labels: not checked under an opaque type, a label that is not a literal, a loose wrapper" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        \\wrap = |v| el("p", [], [scope("rows", v)])
        \\
        \\button = |labels| el("b", [Html.on_click(|m| m).writes(labels)], [])
        \\
        \\view = el("div", [], [scope("mode.all", text("x")), button("sel"), wrap(scope("n", text("y")))])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(u32, 3), r.notes);
    try testing.expect(std.mem.indexOf(u8, r.out, "under `mode` (`Mode`): an opaque or nominal type") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "not a string literal") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "in a call of `wrap`") != null);
}

test "labels: a local module's view gets the scope of its use" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        \\app [Model, init!, view] { pf: platform "p/main.roc" }
        \\
        \\import Counter
        \\
        \\Model : { left : Counter.Model, right : Counter.Model }
        \\
        \\view = Html.el("div", [], [Html.scope("left", Counter.view), Html.scope("right", Counter.view)])
        \\
    ;
    const counter =
        \\Model : { count : I64 }
        \\
        \\view = Html.el("b", [Html.on_click(|n| n).writes("count")], [Html.scope("cuont", Html.text("x"))])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{ .{ "app.roc", app }, .{ "Counter.roc", counter } });
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 1), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.out, "Counter.roc:3:74") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "Did you mean `count`?") != null);
}

test "labels: a module that is imported by path, and one that it imports" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        \\app [Model, init!, view] { pf: platform "p/main.roc" }
        \\
        \\import /lib/ui/Counter as Count
        \\
        \\Model : { left : Count.Model }
        \\
        \\view = Html.el("div", [], [Html.scope("left", Count.view)])
        \\
    ;
    const counter =
        \\import ../state/Num
        \\
        \\Model : { count : Num.State }
        \\
        \\view = Html.scope("count", Num.view)
        \\
    ;
    const num =
        \\State : { n : I64 }
        \\
        \\view = Html.scope("m", Html.text("x"))
        \\
    ;
    const r = try checkText(arena.allocator(), &.{ .{ "src/app.roc", app }, .{ "src/lib/ui/Counter.roc", counter }, .{ "src/lib/state/Num.roc", num } });
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 1), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.out, "src/lib/state/Num.roc:3:20") != null);
}

test "labels L2: lenses and handler writes that agree with their labels pass" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        "rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })\n" ++
        "\n" ++
        "tags_lens = Lens.new(|r| r.tags, |r, f| { ..r, tags: f(r.tags) })\n" ++
        "\n" ++
        "same = |{}| Lens.new(|a| a, |a, f| f(a))\n" ++
        "\n" ++
        "row = el(\"li\", [Html.on_click(|r| { ..r, n: r.n + 1 }).writes(\"[].n\"), on_click(|w| w.map(|r| { ..r, sel: 1 }))], [scope(\"[].tags\", each(tags_lens, |t| t, text(\"t\")))])\n" ++
        "\n" ++
        "view =\n" ++
        "\tel(\"div\", [], [\n" ++
        "\t\tscope(\"rows\", each(rows_lens, |r| r.id, row)),\n" ++
        "\t\tscope(\"draft\", el(\"i\", [Html.on_input(|v, m| { ..m, draft: v })], [])),\n" ++
        "\t\tel(\"b\", [Html.on_click(|m| if m.sel == \"\" m else { ..m, sel: \"\", rows: [] }).writes(\"sel /rows\")], []),\n" ++
        "\t\tscope(\"rows\", focus(Lens.new(|m| m.rows, |m, f| { rows: f(m.rows) }), text(\"x\"))),\n" ++
        "\t\tscope(\"rows\", Html.on_edit(rows_lens, \"click\", |_, m| m).writes(\"=rows\")),\n" ++
        "\t\tel(\"b\", [on_click(|m| { ..m, draft: rows_lens.get(m).len() })], []),\n" ++
        "\t\tscope(\"draft\", el(\"i\", [Html.on_click(|m| m.rows.map(|m| { ..m, n: 1 }))], [text_of(|m| rows_lens.get(m).len().to_str())])),\n" ++
        "\t\tscope(\"sel\", focus(Html.Sel.lens({}).compose(Lens.new(|g| g.n, |g, f| { ..g, n: f(g.n) })), text(\"y\"))),\n" ++
        "\t])\n" ++
        "";
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqualStrings("", r.out);
}

test "labels L2: nested updates and pair sides" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        \\app [Model, init!, view] { pf: platform "p/main.roc" }
        \\
        \\Model : { form : { name : Str, age : I64 }, items : List({ id : Str, qty : I64 }), shared : { n : I64 } }
        \\
        \\row = Html.el("li", [Html.on_click(|p| { ..p, local: { ..p.local, qty: 1 } }).writes("@local"), Html.on_click(|p| { ..p, shared: { ..p.shared, n: 2 } }).writes("@shared")], [])
        \\
        \\view = Html.el("div", [Html.on_input(|v, m| { ..m, form: { ..m.form, name: v } }).writes("form.name"), Html.scope("items|shared", Html.each_with(items, |p| p.id, sh, row))], [])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqualStrings("", r.out);
}

test "labels L2: a lens whose getter and modifier disagree, and one outside its scope" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        \\rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, row: f(m.rows) })
        \\
        \\sel_lens = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.draft) })
        \\
        \\draft_lens = Lens.new(|m| m.draft, |m, f| { ..m, draft: f(m.draft) })
        \\
        \\view = el("div", [], [scope("sel", focus(draft_lens, text("x"))), scope("rows", focus(Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) }), text("y")))])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 4), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.out, "LENS MISMATCH ── app.roc:9:48") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The lens reads `m.rows`, but its modifier writes `row`.") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "gives the function the value `m.draft`") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "LENS OUTSIDE SCOPE ── app.roc:15:42") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The lens `draft_lens` reads `draft`, which is not under the label scope around it (`sel`).") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The lens reads `sel`, which is not under the label scope around it (`rows`).") != null);
}

test "labels L2: a handler that writes outside its labels or its scope" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        \\row = el("li", [Html.on_click(|r| { ..r, n: r.n + 1, tags: [] }).writes("[].n")], [])
        \\
        \\view = el("div", [], [scope("rows", each(rl, |r| r.id, row)), scope("draft", el("i", [Html.on_input(|v, m| { ..m, sel: v })], []))])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 2), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.out, "WRITE OUTSIDE LABELS ── app.roc:9:54") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The handler writes `tags`, which is not under the write labels of the handler (`rows[].n`).") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "WRITE OUTSIDE SCOPE") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The handler writes `sel`, which is not under the label scope around it (`draft`)") != null);
}

test "labels L2: not checked: another lens form, a write it cannot place, an unknown scope" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app = head ++
        \\odd = Lens.new(|m| m.rows.first(), |m, f| set(m, f))
        \\
        \\wrap = |v| el("p", [], [scope("rows", v)])
        \\
        \\view = el("div", [], [scope("draft", el("i", [Html.on_click(|m| { ..m, zzz: 1 })], [])), wrap(el("b", [Html.on_click(|m| { ..m, draft: "" })], [])), el("i", [Html.on_click(|m| { ..m, rows: m.rows.map(|r| { ..r, n: 1 }) }).writes("rows[].n")], [])])
        \\
    ;
    const r = try checkText(arena.allocator(), &.{.{ "app.roc", app }});
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(u32, 4), r.notes);
    try testing.expect(std.mem.indexOf(u8, r.out, "The handler writes `rows` as a whole value, and the labels name parts of it (`rows[].n`).") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "This lens has another form") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The handler writes `zzz`, and no path of `Model` ends with it") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "The handler is in a call of `wrap`") != null);
}

test "labels L1b: definitions in a type block get the place of their use" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const app =
        "app [Model, init!, view] { pf: platform \"p/main.roc\" }\n" ++
        "\n" ++
        "import Pane\n" ++
        "\n" ++
        "Model : { left : Pane.Model, right : Pane.Model, title : Str }\n" ++
        "\n" ++
        "## Not `Local.head`: no use.\n" ++
        "head = Html.scope(\"title\", Html.text(\"t\"))\n" ++
        "\n" ++
        "Local :: [].{\n" ++
        "\tbar = Html.el(\"p\", [Html.on_input(|v, m| { ..m, title: v })], [])\n" ++
        "\n" ++
        "\t## A wrong label: `titel` for `title`.\n" ++
        "\thead = Html.scope(\"titel\", Html.text(\"t\"))\n" ++
        "}\n" ++
        "\n" ++
        "view = Html.el(\"div\", [], [Html.scope(\"left\", Pane.view), Html.scope(\"right\", Pane.view), Local.bar, Local.head])\n" ++
        "\n";
    const pane =
        "Pane :: [].{\n" ++
        "\tModel : { count : I64, note : Str }\n" ++
        "\n" ++
        "\tview =\n" ++
        "\t\tHtml.el(\n" ++
        "\t\t\t\"b\",\n" ++
        "\t\t\t[Html.on_click(|m| { ..m, count: m.count + 1 }).writes(\"count\")],\n" ++
        "\t\t\t[Html.scope(\"cuont\", Html.text(\"c\")), row],\n" ++
        "\t\t)\n" ++
        "\n" ++
        "\trow = Html.el(\"i\", [Html.on_input(|v, m| { ..m, note: v })], [])\n" ++
        "}\n" ++
        "\n" ++
        "other = Html.scope(\"zzz\", Html.text(\"x\"))\n" ++
        "\n";
    const r = try checkText(arena.allocator(), &.{ .{ "app.roc", app }, .{ "Pane.roc", pane } });
    errdefer std.debug.print("{s}\n", .{r.out});
    try testing.expectEqual(@as(u32, 2), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.out, "app.roc:14:21") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "Did you mean `title`?") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "Pane.roc:8:17") != null);
    try testing.expect(std.mem.indexOf(u8, r.out, "Did you mean `count`?") != null);
    // `row` (in the block, used as `row`) writes `note` under `left` and `right`;
    // `head` and `other` (at the top level, no use) are notes.
    try testing.expectEqual(@as(u32, 2), r.notes);
}
