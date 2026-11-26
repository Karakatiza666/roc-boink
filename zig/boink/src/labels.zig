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

pub const Result = struct {
    errors: u32 = 0,
    notes: u32 = 0,
    /// The messages, in the format of diag.zig.
    out: []const u8 = "",
};

/// Check the labels of the app `app_path` and of its local modules.
pub fn checkApp(a: Allocator, loader: tw.Loader, app_path: []const u8) !Result {
    var c: Check = .{ .a = a, .walker = .{ .a = a, .loader = loader } };
    const app = c.walker.load(app_path, "") orelse return .{};
    c.model = modelName(app.src);
    c.paths = try tw.modelPaths(&c.walker, app, c.model);
    try c.files.append(a, .{ .path = app_path, .src = app.src });
    // The files and their definitions first (a use reads the callee's `wrap`), then
    // the events of each definition.
    var k: usize = 0;
    while (k < c.files.items.len) : (k += 1) try c.scanFile(@intCast(k));
    for (c.defs.items) |*d| d.events = try c.scanDef(d.file, d.toks);
    try c.solve();
    return c.report();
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

const LabelKind = enum { scope, writes };

const Event = union(enum) {
    label: struct { kind: LabelKind, frames: []const Frame, text: ?[]const u8, pos: u32 },
    ref: struct { def: u32, frames: []const Frame },
};

const Def = struct {
    file: u32,
    name: []const u8,
    toks: []const lex.Tok = &.{},
    events: []const Event = &.{},
    /// What a call of it adds: none, a scope, or a scope it does not follow.
    wrap: union(enum) { none, scope: []const u8, loose } = .none,
    ctxs: std.ArrayList(Ctx) = .empty,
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
    note: Note,
};

const Note = union(enum) {
    unread: struct { full: []const u8, at: []const u8, why: tw.Why },
    not_literal,
    unknown_scope,
    /// A definition the P4 lexer cannot read.
    unlexed,
    loose: []const u8,
};

/// The best verdict of a label word over its places.
const Mark = struct { file: u32, pos: u32, word: []const u8, kind: LabelKind, v: Verdict };

const max_ctxs = 8;

const Check = struct {
    a: Allocator,
    walker: tw.Walker,
    model: []const u8 = "Model",
    paths: tw.Paths = undefined,
    files: std.ArrayList(File) = .empty,
    defs: std.ArrayList(Def) = .empty,
    marks: std.ArrayList(Mark) = .empty,

    /// The local modules `import X` of file `k` (X.roc next to it, not a template),
    /// its top-level definitions and their events.
    fn scanFile(c: *Check, k: u32) !void {
        const a = c.a;
        const src = c.files.items[k].src;
        const dir = std.fs.path.dirname(c.files.items[k].path);
        var p: usize = 0;
        while (p < src.len) {
            const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
            const ln = std.mem.trimEnd(u8, src[p..nl], " \t\r");
            p = nl + 1;
            if (!std.mem.startsWith(u8, ln, "import ")) continue;
            var rest = ln["import ".len..];
            if (std.mem.indexOf(u8, rest, " exposing")) |e| rest = rest[0..e];
            var name = rest;
            var as = rest;
            if (std.mem.indexOf(u8, rest, " as ")) |e| {
                name = std.mem.trim(u8, rest[0..e], " ");
                as = std.mem.trim(u8, rest[e + 4 ..], " ");
            }
            if (std.mem.indexOfScalar(u8, name, '.') != null) continue;
            const boink = if (dir) |d| try std.fmt.allocPrint(a, "{s}/{s}.boink", .{ d, name }) else try std.fmt.allocPrint(a, "{s}.boink", .{name});
            if (c.walker.loader.read(c.walker.loader.ctx, boink) != null) continue;
            const file = if (dir) |d| try std.fmt.allocPrint(a, "{s}/{s}.roc", .{ d, name }) else try std.fmt.allocPrint(a, "{s}.roc", .{name});
            const at: u32 = for (c.files.items, 0..) |f, j| {
                if (std.mem.eql(u8, f.path, file)) break @intCast(j);
            } else blk: {
                const m = c.walker.load(file, "") orelse continue;
                try c.files.append(a, .{ .path = file, .src = m.src });
                break :blk @intCast(c.files.items.len - 1);
            };
            try c.files.items[k].mods.put(a, as, at);
        }
        // The definitions: `name =` at column 0, to the next line at column 0 that
        // starts a name.
        const first: u32 = @intCast(c.defs.items.len);
        var spans: std.ArrayList([2]usize) = .empty;
        p = 0;
        while (p < src.len) {
            const nl = std.mem.indexOfScalarPos(u8, src, p, '\n') orelse src.len;
            const ln = src[p..nl];
            if (ln.len > 0 and (std.ascii.isLower(ln[0]) or ln[0] == '_')) {
                var q: usize = 0;
                while (q < ln.len and (std.ascii.isAlphanumeric(ln[q]) or ln[q] == '_' or ln[q] == '!')) q += 1;
                const rest = std.mem.trimStart(u8, ln[q..], " ");
                if (rest.len > 0 and rest[0] == '=' and !(rest.len > 1 and (rest[1] == '=' or rest[1] == '>'))) {
                    const body = @intFromPtr(rest.ptr) - @intFromPtr(src.ptr) + 1;
                    var e = nl;
                    while (e < src.len) {
                        const n2 = std.mem.indexOfScalarPos(u8, src, e + 1, '\n') orelse src.len;
                        if (e + 1 < src.len and (std.ascii.isAlphabetic(src[e + 1]) or src[e + 1] == '_')) break;
                        e = n2;
                    }
                    try c.defs.append(a, .{ .file = k, .name = ln[0..q] });
                    try spans.append(a, .{ body, @min(e, src.len) });
                }
            }
            p = nl + 1;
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

    /// The def named `name` in file `k`, or `Mod.name` of its local module `Mod`.
    fn defIn(c: *Check, k: u32, name: []const u8) ?u32 {
        const f = c.files.items[k];
        var d = f.first_def;
        while (d < f.defs_end) : (d += 1) if (std.mem.eql(u8, c.defs.items[d].name, name)) return d;
        return null;
    }

    fn scanDef(c: *Check, k: u32, toks: []const lex.Tok) ![]const Event {
        const a = c.a;
        const src = c.files.items[k].src;
        var events: std.ArrayList(Event) = .empty;
        const Open = struct { close: usize, frame: Frame };
        var stack: std.ArrayList(Open) = .empty;
        var frames: std.ArrayList(Frame) = .empty;
        var j: usize = 0;
        while (j < toks.len) : (j += 1) {
            while (stack.items.len > 0 and stack.items[stack.items.len - 1].close < j) {
                _ = stack.pop();
                _ = frames.pop();
            }
            const t = toks[j];
            const text = src[t.start..t.end];
            const call = j + 1 < toks.len and toks[j + 1].kind == .lparen and !toks[j + 1].virtual;
            const after_dot = j > 0 and toks[j - 1].kind == .dot;
            const qualified = after_dot and j > 1 and toks[j - 2].kind == .upper;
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
                target = c.defIn(k, text);
            } else if (qualified) {
                if (c.files.items[k].mods.get(src[toks[j - 2].start..toks[j - 2].end])) |m| target = c.defIn(m, text);
            }
            const d = target orelse continue;
            try events.append(a, .{ .ref = .{ .def = d, .frames = try a.dupe(Frame, frames.items) } });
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
            while (it.next()) |n| if (c.defIn(0, n)) |d| try work.append(a, .{ .def = d, .ctx = .{} });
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
                .label => {},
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
            .ref => {},
        };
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
                    .err => 0,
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
        std.mem.sort(Mark, c.marks.items, {}, struct {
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
        return if (m.kind == .scope) "label scope" else "write label";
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
            .unknown_scope => std.fmt.allocPrint(a, "The {s} `{s}` is relative to the label scope around it, and boink check does not know that scope (no use of this definition from the view, or a scope around it that is not checked). The label is not checked.", .{ c.what(m), m.word }),
            .loose => |f| std.fmt.allocPrint(a, "The {s} `{s}` is in a call of `{s}`, which makes a label scope that boink check does not follow. The label is not checked.", .{ c.what(m), m.word, f }),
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
        ""
    ;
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
