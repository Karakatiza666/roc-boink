//! LD5: loads in templates (docs/LOAD_DESIGN.md 2, 5). A pass between the parse and the
//! generation. It writes lowered text into a tail after the source, with runs in the `Diag` that
//! give the user's place of each piece, so the generator reads one text with one kind of place.
//! `user = users.at(k).from(f)` becomes the function `boink_load_user`, `user(m)` in a function
//! its call, a read of `user` in the markup a call with the model, `{@load user}` a mount node
//! (`<boink:load>`), and `{#await user}` a mount and a `{#match}` on the state (5.2).
const std = @import("std");
const lex = @import("lex.zig");
const parse = @import("parse.zig");
const diagm = @import("diag.zig");
const gen = @import("gen.zig");
const Tok = lex.Tok;
const Span = parse.Span;
const Expr = parse.Expr;
const Node = parse.Node;
const E = error{ Reported, OutOfMemory };
const eql = std.mem.eql;

/// The functions of a load that work on the load (3.2). Without one of them, boink writes `.state()`.
const ops = [_][]const u8{ "state", "ready", "map", "loading", "problem", "reload", "cancel", "update", "set", "key" };

/// The text of the mount node's tag in the tail.
pub const mount_tag = "boink:load";

const Load = struct {
    name: []const u8,
    /// The name token: its place in the source.
    at: u32,
    args: []const []const u8,
    cache: []const Tok,
    key: []const Tok,
    body: []const Tok,
    /// The template names that the load reads, with those of its parents.
    reads: std.StringArrayHashMapUnmanaged(void) = .empty,
    /// The parents that a mount of it mounts too (2.5).
    must: std.StringArrayHashMapUnmanaged(void) = .empty,
    done: enum { no, busy, yes } = .no,
};

/// A name of the template that a load reads, and its type for the load function (5.1 step 5).
pub const Name = struct { name: []const u8, ty: []const u8 };

pub const In = struct {
    a: std.mem.Allocator,
    diag: *diagm.Diag,
    src: []const u8,
    file: *parse.File,
    /// The `<script>` (the private one), if there is one.
    script: ?usize,
    /// Names of the template: fields, binds, props, the layouts, `params`, `route`.
    names: []const Name,
    /// An app: the load functions take the `Model`, and the markup passes `model`.
    app: bool,
    model: []const u8,
};

const P = struct {
    in: In,
    a: std.mem.Allocator,
    /// The source and the tail.
    out: std.ArrayList(u8),
    loads: std.StringArrayHashMapUnmanaged(Load) = .empty,
    /// The definitions and imports of the scripts: names that are plain Roc (2.1 row 1).
    own: std.StringArrayHashMapUnmanaged(void) = .empty,

    const Where = enum { markup, key, script };

    fn fail(p: *P, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) E {
        return p.in.diag.report(pos, title, fmt, args);
    }
    fn txt(p: *P, t: Tok) []const u8 {
        const b: []const u8 = if (t.end <= p.in.src.len) p.in.src else p.out.items;
        return b[t.start..t.end];
    }
    fn is(p: *P, t: Tok, w: []const u8) bool {
        return eql(u8, p.txt(t), w);
    }
    fn isName(p: *P, n: []const u8) bool {
        for (p.in.names) |x| if (eql(u8, x.name, n)) return true;
        return false;
    }
    /// The name of the template `n`, as a slice that stays (5.3 10: the buffer grows).
    fn stable(p: *P, n: []const u8) ?[]const u8 {
        for (p.in.names) |x| if (eql(u8, x.name, n)) return x.name;
        return null;
    }
    fn s(p: *P, t: []const u8) !void {
        try p.out.appendSlice(p.a, t);
    }
    /// Text of the user, `out[from..to]`, with its run.
    fn user(p: *P, from: u32, to: u32) !void {
        if (to <= from) return;
        try p.in.diag.tail.append(p.a, .{ .at = @intCast(p.out.items.len), .src = p.in.diag.origin(from), .len = to - from });
        try p.out.ensureUnusedCapacity(p.a, to - from);
        p.out.appendSliceAssumeCapacity(p.out.items[from..to]);
    }
    /// The place of the text that follows, until the next piece of the user.
    fn mark(p: *P, src: u32) !void {
        try p.in.diag.tail.append(p.a, .{ .at = @intCast(p.out.items.len), .src = p.in.diag.origin(src), .len = 0 });
    }
    /// Written text with the place `src`: a Roc error that starts there is at the user's name.
    fn wrote(p: *P, src: u32, t: []const u8) !void {
        try p.in.diag.tail.append(p.a, .{ .at = @intCast(p.out.items.len), .src = p.in.diag.origin(src), .len = 1 });
        try p.s(t);
    }
    fn expr(p: *P, start: usize) !Expr {
        var ep: u32 = 0;
        const end = p.out.items.len;
        const toks = lex.lexAll(p.a, p.out.items, start, end, &ep) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return p.fail(start, "LOAD", "boink: the lowered text of a load does not lex. This is a boink bug: please report it.", .{}),
        };
        try p.s("\n");
        return .{ .span = .{ .start = @intCast(start), .end = @intCast(end) }, .toks = toks };
    }
    fn plain(p: *P, at_src: u32, comptime fmt: []const u8, args: anytype) !Expr {
        const at = p.out.items.len;
        try p.mark(at_src);
        try p.out.print(p.a, fmt, args);
        return p.expr(at);
    }

    // ---- the script ----

    /// The load that the definition `d` is, or null for plain Roc (2.1).
    fn load(p: *P, d: []const Tok) E!?Load {
        if (d.len < 4 or d[0].kind != .lower or d[1].kind != .eq) return null;
        const name = p.txt(d[0]);
        var args: std.ArrayList([]const u8) = .empty;
        var h: usize = 2;
        if (d[2].kind == .pipe) {
            h = 3;
            while (h < d.len and d[h].kind != .pipe) : (h += 1) if (d[h].kind == .lower) try args.append(p.a, p.txt(d[h]));
            h += 1;
        }
        if (h + 1 >= d.len) return null;
        const v = d[h..];
        const root = p.txt(v[0]);
        const bound = for (args.items) |x| {
            if (eql(u8, x, root)) break true;
        } else p.own.contains(root) or lex.isKeyword(root);
        const form = "A load is `{s} = cache.at(key).from(load!)`, with nothing around it. Put a choice in the key.";
        const starts = v[0].kind == .lower and !v[0].effect and !bound and v[1].kind == .dot;
        var at: ?usize = null;
        for (v, 0..) |t, i| if (i > 0 and i + 1 < v.len and v[i - 1].kind == .dot and p.is(t, "at") and v[i + 1].kind == .lparen) {
            at = i;
            break;
        };
        if (!starts) {
            // Row 4: `.at(..).from(..)` on a place, inside braces or an `if`.
            const k = at orelse return null;
            const c = lex.matching(v, k + 1) orelse return null;
            if (c + 2 >= v.len or v[c + 1].kind != .dot or !p.is(v[c + 2], "from")) return null;
            for (try lex.freeUses(p.a, p.out.items, d[2..])) |u| if (u.start < v[k].start and p.isName(u.name) and !p.own.contains(u.name))
                return p.fail(d[0].start, "LOAD", "`{s}` is almost a load. " ++ form, .{ name, name });
            return null;
        }
        if (!p.isName(root)) {
            if (at == null) return null;
            return p.fail(v[0].start, "LOAD CACHE", "`{s}` is no cache that this file can write: a load needs a field of the `Model`, a layout's field or a bind, of type `Loaded`.{s}", .{ root, try p.nearest(root) });
        }
        const k = at orelse return p.fail(v[0].start, "LOAD", "`{s}` is a field of the `Model`, which a definition cannot read. For a load write `{s} = cache.at(key).from(load!)`. For another value take the model: `{s} = |m| m.{s}...`.", .{ root, name, name, root });
        for (v[0 .. k - 1], 0..) |t, i| if (t.kind != if (i % 2 == 0) lex.Kind.lower else .dot) return p.fail(t.start, "LOAD", form, .{name});
        const c1 = lex.matching(v, k + 1) orelse return p.fail(v[k].start, "LOAD", form, .{name});
        if (c1 == k + 2) return p.fail(v[k].start, "LOAD", "`.at()` has no key. " ++ form, .{name});
        if (c1 + 3 >= v.len or v[c1 + 1].kind != .dot or !p.is(v[c1 + 2], "from") or v[c1 + 3].kind != .lparen) return p.fail(v[@min(c1 + 1, v.len - 1)].start, "LOAD", "After `.at(key)` comes `.from(load!)`. " ++ form, .{name});
        const c2 = lex.matching(v, c1 + 3) orelse return p.fail(v[k].start, "LOAD", form, .{name});
        if (c2 == c1 + 4) return p.fail(v[c1 + 2].start, "LOAD", "`.from()` has no function that loads. " ++ form, .{name});
        if (c2 + 1 != v.len) return p.fail(v[c2 + 1].start, "LOAD", form, .{name});
        if (p.isName(name)) return p.fail(d[0].start, "NAME CLASH", "`{s}` is a load and a field, a bind or a prop: name the value, not the cache.", .{name});
        return .{ .name = name, .at = d[0].start, .args = args.items, .cache = v[0 .. k - 1], .key = v[k + 2 .. c1], .body = v[c1 + 4 .. c2] };
    }

    /// " Did you mean `root.users`?" in a page, else the nearest name.
    fn nearest(p: *P, root: []const u8) ![]const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (p.in.names) |n| try names.append(p.a, n.name);
        for (p.in.names) |n| if (eql(u8, n.name, "root")) return std.fmt.allocPrint(p.a, " Did you mean `root.{s}`?", .{root});
        return gen.didYouMean(p.a, names.items, root, "", "");
    }

    /// The argument of a load function at a use: the model, or a record of the names it reads.
    fn arg(p: *P, l: *const Load, where: Where) !void {
        if (where == .key) return p.s("boink_l");
        if (p.in.app) return p.s("model");
        try p.s("{ ");
        for (l.reads.keys(), 0..) |r, i| try p.out.print(p.a, "{s}{s}: {s}", .{ if (i > 0) ", " else "", r, r });
        try p.s(" }");
    }

    fn opAt(p: *P, toks: []const Tok, i: usize) bool {
        if (i >= toks.len or toks[i - 1].kind != .dot) return false;
        for (ops) |o| if (p.is(toks[i], o)) return true;
        return false;
    }

    /// Copy `out[start..end]`, whose tokens are `toks`, with each load lowered, and in a key each
    /// template name read through `boink_l` (5.1 step 2). `skip`: names bound around the text.
    fn copy(p: *P, toks: []const Tok, start: u32, end: u32, where: Where, skip: []const []const u8) E!void {
        var free: std.AutoHashMapUnmanaged(u32, void) = .empty;
        outer: for (try lex.freeUses(p.a, p.out.items, toks)) |u| {
            for (skip) |x| if (eql(u8, x, u.name)) continue :outer;
            try free.put(p.a, u.start, {});
        }
        // The `)` of a call of a load: `.state()` after it, when no function of the load follows.
        var close: std.AutoHashMapUnmanaged(usize, void) = .empty;
        var last = start;
        for (toks, 0..) |t, i| {
            if (close.contains(i)) {
                try p.user(last, t.end);
                last = t.end;
                try p.s(".state()");
                continue;
            }
            if (t.kind != .lower) continue;
            const name = p.txt(t);
            // `user = user(m)` (5.3 13): the scan binds the name before the right side.
            const self = where == .script and i >= 2 and toks[i - 1].kind == .eq and p.is(toks[i - 2], name) and i + 1 < toks.len and toks[i + 1].kind == .lparen;
            if (!free.contains(t.start) and !self) continue;
            const next: ?lex.Kind = if (i + 1 < toks.len) toks[i + 1].kind else null;
            // A label after `match {` (5.3 12), which the scan takes for a pattern.
            if (next == .colon and i > 0 and (toks[i - 1].kind == .lbrace or toks[i - 1].kind == .comma)) continue;
            const pun = i > 0 and (toks[i - 1].kind == .lbrace or toks[i - 1].kind == .comma) and (next == .comma or next == .rbrace) and inRecord(toks, i);
            if (p.loads.getPtr(name)) |l| {
                try p.user(last, t.start);
                last = t.end;
                if (pun) try p.out.print(p.a, "{s}: ", .{name});
                const call = next == .lparen and toks[i + 1].start == t.end;
                if (where == .script and !call) return p.fail(t.start, "LOAD NAME", "`{s}` is a load. In a function write `{s}(m)`, with `m` the model.", .{ name, name });
                if (where != .script and (l.args.len > 0) != call) {
                    if (call) return p.fail(t.start, "LOAD ARGUMENTS", "`{s}` takes no argument: write `{s}`.", .{ name, name });
                    return p.fail(t.start, "LOAD ARGUMENTS", "`{s}` needs its argument{s}: `{s}({s})`.", .{ name, if (l.args.len > 1) "s" else "", name, try std.mem.join(p.a, ", ", l.args) });
                }
                if (where == .script and call) {
                    const c = lex.matching(toks, i + 1).?;
                    const given = argCount(toks, i + 1, c);
                    if (given != l.args.len + 1) return p.fail(t.start, "LOAD ARGUMENTS", "`{s}({s})`: the model comes first.", .{ name, try std.mem.join(p.a, ", ", try std.mem.concat(p.a, []const u8, &.{ &.{"m"}, l.args })) });
                }
                try p.wrote(t.start, "boink_load_");
                try p.user(t.start, t.end);
                if (where != .script) {
                    try p.s("(");
                    try p.arg(l, where);
                }
                if (call) {
                    if (where != .script) {
                        try p.s(", ");
                        last = toks[i + 1].end;
                    }
                    const c = lex.matching(toks, i + 1).?;
                    if (!p.opAt(toks, c + 2)) try close.put(p.a, c, {});
                } else {
                    try p.s(")");
                    if (!p.opAt(toks, i + 2)) try p.s(".state()");
                }
            } else if (where == .key and p.isName(name)) {
                try p.user(last, t.start);
                if (pun) try p.out.print(p.a, "{s}: ", .{name});
                try p.wrote(t.start, "boink_l.");
                last = t.start;
            }
        }
        try p.user(last, end);
    }

    /// The arguments of a call `(` at `open` to `)` at `close`.
    fn argCount(toks: []const Tok, open: usize, c: usize) usize {
        if (c == open + 1) return 0;
        var n: usize = 1;
        var d: usize = 0;
        for (toks[open + 1 .. c]) |t| switch (t.kind) {
            .lparen, .lbrace, .lbrack => d += 1,
            .rparen, .rbrace, .rbrack => d -|= 1,
            .comma => if (d == 0) {
                n += 1;
            },
            else => {},
        };
        return n;
    }

    fn inRecord(toks: []const Tok, i: usize) bool {
        var d: usize = 0;
        var j = i;
        while (j > 0) {
            j -= 1;
            switch (toks[j].kind) {
                .rparen, .rbrack, .rbrace => d += 1,
                .lparen, .lbrack, .lbrace => {
                    if (d == 0) return toks[j].kind == .lbrace and lex.isRecord(toks, j) and !(j + 2 < toks.len and toks[j + 2].kind == .rbrace);
                    d -= 1;
                },
                else => {},
            }
        }
        return false;
    }

    /// The reads and the parents of `l`, and LOAD CYCLE and LOAD BODY (2.3, 2.9, 5.1 step 6).
    fn graph(p: *P, l: *Load, from: ?*const Load) E!void {
        if (l.done == .yes) return;
        if (l.done == .busy) return p.fail(from.?.at, "LOAD CYCLE", "The key of `{s}` reads `{s}`, and the key of `{s}` reads `{s}`.", .{ from.?.name, l.name, l.name, from.?.name });
        l.done = .busy;
        try l.reads.put(p.a, p.stable(p.txt(l.cache[0])).?, {});
        // A parent in a branch, a lambda or a `??` is not mounted with it (2.5).
        var branch = false;
        for (l.key) |t| branch = branch or t.kind == .pipe or p.is(t, "if") or p.is(t, "match") or p.is(t, "and") or p.is(t, "or") or p.is(t, "??");
        for (try lex.freeUses(p.a, p.out.items, l.key)) |u| {
            const mine = for (l.args) |x| {
                if (eql(u8, x, u.name)) break true;
            } else false;
            if (mine) continue;
            if (p.loads.getPtr(u.name)) |d| {
                try p.graph(d, l);
                for (d.reads.keys()) |r| try l.reads.put(p.a, r, {});
                if (!branch and d.args.len == 0) try l.must.put(p.a, d.name, {});
            } else if (p.stable(u.name)) |n| try l.reads.put(p.a, n, {});
        }
        for (try lex.freeUses(p.a, p.out.items, l.body)) |u| {
            const arg_ = for (l.args) |x| {
                if (eql(u8, x, u.name)) break true;
            } else false;
            const bad = (p.isName(u.name) or p.loads.contains(u.name) or arg_) and !p.own.contains(u.name);
            if (bad) return p.fail(u.start, "LOAD BODY", "The body of a load reads its key and `io` only: it cannot read `{s}`. Put the value in the key.", .{u.name});
        }
        l.done = .yes;
    }

    /// `boink_load_user : Model -> _` and the function (5.1).
    fn define(p: *P, l: *const Load) E!void {
        try p.out.print(p.a, "boink_load_{s} : ", .{l.name});
        if (p.in.app) try p.s(p.in.model) else {
            try p.s("{ ");
            for (l.reads.keys(), 0..) |r, i| {
                const ty = for (p.in.names) |n| {
                    if (eql(u8, n.name, r)) break n.ty;
                } else "_";
                try p.out.print(p.a, "{s}{s} : {s}", .{ if (i > 0) ", " else "", r, ty });
            }
            try p.s(", .. }");
        }
        for (l.args) |_| try p.s(", _");
        try p.s(" -> _\n");
        try p.wrote(l.at, "boink_load_");
        try p.user(l.at, l.at + @as(u32, @intCast(l.name.len)));
        try p.s(" = |boink_l");
        for (l.args) |x| try p.out.print(p.a, ", {s}", .{x});
        try p.s("| ");
        try p.wrote(l.cache[0].start, "boink_l.");
        try p.user(l.cache[0].start, l.cache[l.cache.len - 1].end);
        const waits = for (l.key) |t| {
            if (p.is(t, "?")) break true;
        } else false;
        try p.s(if (waits) ".entry_try(|| Ok(" else ".entry(");
        try p.copy(l.key, l.key[0].start, l.key[l.key.len - 1].end, .key, l.args);
        try p.s(if (waits) ")).from(" else ").from(");
        try p.copy(l.body, l.body[0].start, l.body[l.body.len - 1].end, .script, &.{});
        try p.s(")");
    }

    /// The tokens of the definition `d` of a script: from its head, with the annotation; null for
    /// text that does not lex (Roc reports it).
    fn defToks(p: *P, d: gen.ScriptDef) E!?[]const Tok {
        var ep: u32 = 0;
        return lex.lexAll(p.a, p.out.items, d.head, d.last, &ep) catch |e| switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => null,
        };
    }

    /// The definition after an annotation: `user : T` then `user = ...`; else all of `t`.
    fn afterAnnotation(p: *P, t: []const Tok) struct { def: []const Tok, annotated: bool } {
        if (t.len < 2 or t[0].kind != .lower or t[1].kind != .colon) return .{ .def = t, .annotated = false };
        for (t[2..], 2..) |x, i| if (x.start > 0 and p.out.items[x.start - 1] == '\n' and p.is(x, p.txt(t[0])) and i + 1 < t.len and t[i + 1].kind == .eq)
            return .{ .def = t[i..], .annotated = true };
        return .{ .def = t, .annotated = false };
    }

    /// The new text of the script `k`: each load lowered in its place, and `user(m)` in each
    /// definition and `expect`. The script then points into the tail.
    fn script(p: *P, k: usize, kinds: []const ?[]const u8, defs: []const gen.ScriptDef) E!void {
        const sc = &p.in.file.scripts[k];
        try p.s("\n");
        const start: u32 = @intCast(p.out.items.len);
        var last = sc.body.start;
        for (defs, 0..) |d, i| {
            if (d.kind != .value and d.kind != .expect) continue;
            const t = (try p.defToks(d)) orelse continue;
            if (t.len == 0) continue;
            if (kinds.len > 0) if (kinds[i]) |name| {
                const l = p.loads.getPtr(name).?;
                try p.user(last, d.head);
                try p.define(l);
                last = d.last;
                continue;
            };
            const def = p.afterAnnotation(t).def;
            // Only a definition that names a load changes.
            const any = for (t) |x| {
                if (x.kind == .lower and p.loads.contains(p.txt(x))) break true;
            } else false;
            if (!any) continue;
            try p.user(last, t[0].start);
            if (d.kind == .expect) {
                try p.copy(t[1..], t[0].start, d.last, .script, &.{});
            } else {
                const from: usize = (@intFromPtr(def.ptr) - @intFromPtr(t.ptr)) / @sizeOf(Tok);
                try p.copy(t[from + 1 ..], t[0].start, d.last, .script, &.{});
            }
            last = d.last;
        }
        try p.user(last, sc.body.end);
        sc.body = .{ .start = start, .end = @intCast(p.out.items.len) };
        try p.s("\n");
    }

    // ---- the markup ----

    fn ex(p: *P, e: Expr) E!Expr {
        const any = for (e.toks) |t| {
            if (t.kind == .lower and p.loads.contains(p.txt(t))) break true;
        } else false;
        if (!any) return e;
        const at = p.out.items.len;
        try p.mark(e.span.start);
        try p.copy(e.toks, e.span.start, e.span.end, .markup, &.{});
        return p.expr(at);
    }

    /// The load that `toks` is, whole: `user` or `member(id)`.
    fn whole(p: *P, toks: []const Tok) ?*Load {
        if (toks.len == 0 or toks[0].kind != .lower) return null;
        const l = p.loads.getPtr(p.txt(toks[0])) orelse return null;
        if (toks.len == 1) return l;
        return if (toks[1].kind == .lparen and lex.matching(toks, 1) == toks.len - 1) l else null;
    }

    /// The mounts of a use: one for the load and one for each parent its key needs (2.5).
    const Item = struct { l: *const Load, toks: []const Tok, open: u32 };
    const Mount = struct { items: std.ArrayList(Item) = .empty, keys: std.ArrayList([]const u8) = .empty, seen: std.StringArrayHashMapUnmanaged(void) = .empty };

    /// The mount of `l` (`toks` its use in the markup, empty for a parent), then those of the
    /// parents that its key needs (2.5).
    fn mount(p: *P, m: *Mount, l: *const Load, toks: []const Tok, open: u32) E!void {
        if (toks.len > 0) try m.keys.append(p.a, try p.callText(l, toks, open));
        if (m.seen.contains(l.name) and toks.len <= 1) return;
        try m.seen.put(p.a, l.name, {});
        try m.items.append(p.a, .{ .l = l, .toks = toks, .open = open });
        for (l.must.keys()) |d| try p.mount(m, p.loads.getPtr(d).?, &.{}, open);
    }

    /// The node of a mount. `at`: its place for the scope walk (a part of a block), else its use.
    fn build(p: *P, it: Item, at: ?u32) E!Node {
        const call = try p.callExpr(it.l, it.toks, at orelse if (it.toks.len > 0) it.toks[0].start else it.open);
        const l = it.l;
        // The cache, as a place of the handler: `users`, `root.users`.
        const c0 = p.out.items.len;
        try p.mark(l.cache[0].start);
        try p.user(l.cache[0].start, l.cache[l.cache.len - 1].end);
        const cache = try p.expr(c0);
        const tag = p.out.items.len;
        try p.mark(it.open);
        try p.s(mount_tag ++ "\n");
        const n = try p.a.create(parse.Load);
        n.* = .{ .e = call, .open = it.open, .cache = cache };
        return .{ .element = .{ .tag = .{ .start = @intCast(tag), .end = @intCast(tag + mount_tag.len) }, .attrs = &.{}, .kids = &.{}, .open = it.open, .load = n } };
    }

    fn buildAll(p: *P, items: []const Item, at: ?u32) E![]Node {
        const out = try p.a.alloc(Node, items.len);
        for (items, out) |it, *o| o.* = try p.build(it, at);
        return out;
    }

    fn callExpr(p: *P, l: *const Load, toks: []const Tok, place_: u32) E!Expr {
        const at = p.out.items.len;
        try p.mark(place_);
        try p.s("boink_load_");
        if (toks.len > 0) try p.user(toks[0].start, toks[0].end) else try p.s(l.name);
        try p.s("(");
        try p.arg(l, .markup);
        if (toks.len > 1) {
            try p.s(", ");
            try p.copy(toks[2 .. toks.len - 1], toks[1].end, toks[toks.len - 1].start, .markup, &.{});
        }
        try p.s(")");
        return p.expr(at);
    }

    fn callText(p: *P, l: *const Load, toks: []const Tok, open: u32) E![]const u8 {
        const e = try p.callExpr(l, toks, if (toks.len > 0) toks[0].start else open);
        return p.a.dupe(u8, e.span.text(p.out.items));
    }

    /// `{#await user}`, `{#await member(id)}`, `{#await { user, team }.Remote}`; null for a task (2.7).
    fn awaited(p: *P, t: []const Tok, open: u32) E!?Mount {
        var m: Mount = .{};
        if (p.whole(t)) |l| {
            if ((l.args.len > 0) != (t.len > 1)) {
                if (t.len > 1) return p.fail(t[0].start, "LOAD ARGUMENTS", "`{s}` takes no argument: write `{s}`.", .{ l.name, l.name });
                return p.fail(t[0].start, "LOAD ARGUMENTS", "`{s}` needs its argument{s}: `{s}({s})`.", .{ l.name, if (l.args.len > 1) "s" else "", l.name, try std.mem.join(p.a, ", ", l.args) });
            }
            try p.mount(&m, l, t, open);
            return m;
        }
        const bad = "`{{#await}}` takes a load itself, `user`, or loads together, `{{ user, team }}.Remote`. For another value write `{{@load user}}` and `{{#match ...}}`.";
        if (t[0].kind == .lower and p.loads.contains(p.txt(t[0]))) return p.fail(t[0].start, "LOAD AWAIT", bad, .{});
        if (t[0].kind != .lbrace) {
            // A script definition that is no function.
            return null;
        }
        const c = lex.matching(t, 0) orelse return null;
        if (c + 2 >= t.len or !p.is(t[c + 2], "Remote")) {
            for (t[0..c]) |x| if (x.kind == .lower and p.loads.contains(p.txt(x))) return p.fail(t[0].start, "LOAD AWAIT", bad, .{});
            return null;
        }
        var i: usize = 1;
        var n: usize = 0;
        while (i < c) : (n += 1) {
            const j = lex.findTop(t[0..c], i, .comma) orelse c;
            const f = if (i + 1 < j and t[i + 1].kind == .colon) t[i + 2 .. j] else t[i..j];
            const l = p.whole(f) orelse return if (n == 0) null else p.fail(if (f.len > 0) f[0].start else t[i].start, "LOAD AWAIT", bad, .{});
            try p.mount(&m, l, f, open);
            i = j + 1;
        }
        if (n == 1) return p.fail(t[0].start, "LOAD AWAIT", "One load needs no record: write `{{#await {s}}}`.", .{p.txt(t[1])});
        if (c + 3 != t.len) return p.fail(t[0].start, "LOAD AWAIT", bad, .{});
        return m;
    }

    /// `{#await LOAD}` as `{#match STATE}` with a case for each part, and a `{#key}` in the
    /// settled part (5.2). `delay=`: the pending part in a short await on a sleep.
    fn lowerAwait(p: *P, x: parse.Await, m: Mount) E!Node {
        if (x.key) |k| return p.fail(k.span.start, "LOAD AWAIT", "A load has its key: change the key in the script.", .{});
        var cases: std.ArrayList(parse.Case) = .empty;
        var pend = try p.body(x.pending);
        if (x.delay) |d| {
            const de = try p.ex(d);
            const at = p.out.items.len;
            try p.mark(d.span.start);
            try p.s("|io| io.sleep!(");
            try p.user(de.span.start, de.span.end);
            try p.s(")");
            pend = try p.a.dupe(Node, &.{.{ .await_ = .{ .task = try p.expr(at), .key = null, .pending = &.{}, .then_ = .{ .name = null, .body = pend, .at = x.open }, .catch_ = null, .short = true, .open = x.open, .tag_end = x.tag_end } }});
        }
        try cases.append(p.a, .{ .pat = try p.plain(x.open, "Idle | Loading", .{}), .guard = null, .body = pend, .at = x.open, .scope_at = x.open });
        const then = x.then_ orelse parse.AwaitPart{ .name = null, .body = &.{}, .at = x.open };
        const keyed = try p.a.dupe(Node, &.{.{ .key = .{ .e = blk: {
            const at = p.out.items.len;
            // Its place is in the settled part, after the name of the value (`scope.scopeAt`).
            try p.mark(partAt(x, then));
            try p.s("Str.inspect((");
            for (m.keys.items, 0..) |k, i| try p.out.print(p.a, "{s}{s}.key", .{ if (i > 0) ", " else "", k });
            try p.s("))");
            break :blk try p.expr(at);
        }, .as_ = null, .body = try p.body(then.body), .open = then.at } }});
        try cases.append(p.a, .{ .pat = try p.pattern("Ready", then.name, then.at), .guard = null, .body = if (then.body.len == 0) &.{} else keyed, .at = then.at, .scope_at = partAt(x, then) });
        const c = x.catch_ orelse parse.AwaitPart{ .name = null, .body = &.{}, .at = x.open };
        try cases.append(p.a, .{ .pat = try p.pattern("Failed", c.name, c.at), .guard = null, .body = try p.body(c.body), .at = c.at, .scope_at = partAt(x, c) });
        return .{ .match_ = .{ .e = try p.ex(x.task), .cases = cases.items, .open = x.open } };
    }

    /// A place in the source inside the part `pt` of `x`, after the name of its value: where the
    /// scope walk of the source (`scope.scopeAt`) has the names that the part has.
    fn partAt(x: parse.Await, pt: parse.AwaitPart) u32 {
        if (pt.name) |nm| return @max(nm.end + 1, x.tag_end + 1);
        return @max(pt.at, x.tag_end + 1);
    }

    fn pattern(p: *P, tag: []const u8, name: ?Span, at_: u32) E!Expr {
        const at = p.out.items.len;
        try p.mark(at_);
        try p.s(tag);
        try p.s("(");
        if (name) |n| {
            const t = n.text(p.out.items);
            if (p.loads.contains(t)) return p.fail(n.start, "NAME CLASH", "`{s}` is a load. Write `{{:{s} {c}}}`.", .{ t, if (eql(u8, tag, "Ready")) "then" else "catch", t[0] });
            try p.user(n.start, n.end);
        } else try p.s("_");
        try p.s(")");
        return p.expr(at);
    }

    fn body(p: *P, ns: []Node) E![]Node {
        return p.nodes(ns, false);
    }

    fn attrs(p: *P, as: []parse.Attr) E!void {
        for (as) |*x| switch (x.value) {
            .expr => |e| x.value = .{ .expr = try p.ex(e) },
            .mixed => |ps| for (ps) |*q| {
                if (q.* == .expr) q.* = .{ .expr = try p.ex(q.expr) };
            },
            else => {},
        };
    }

    /// `{@load ...}`: its mounts, and for `{@load row = member(id)}` the constant `row`.
    fn loadTag(p: *P, l: *const parse.Load, m: *Mount, consts: *std.ArrayList(Node)) E!void {
        const t = l.e.toks;
        if (t.len > 2 and t[0].kind == .lower and t[1].kind == .eq) {
            const w = p.whole(t[2..]) orelse return p.fail(t[2].start, "LOAD NAME", "`{s}` is no load of this file. Declare it in the script: `x = cache.at(key).from(load!)`.", .{p.txt(t[2])});
            const name = p.txt(t[0]);
            if (p.loads.contains(name)) return p.fail(t[0].start, "NAME CLASH", "`{s}` is a load: give the state another name.", .{name});
            if (p.isName(name) or p.own.contains(name)) return p.fail(t[0].start, "NAME CLASH", "`{s}` is a name of the template or the script: give the state another name.", .{name});
            try p.mount(m, w, t[2..], l.open);
            const row: Expr = .{ .span = .{ .start = t[2].start, .end = l.e.span.end }, .toks = t[2..] };
            try consts.append(p.a, .{ .const_ = .{ .name = .{ .start = t[0].start, .end = t[0].end }, .e = try p.ex(row), .open = l.open, .load = true } });
            return;
        }
        var i: usize = 0;
        while (i < t.len) {
            const j = lex.findTop(t, i, .comma) orelse t.len;
            if (j == i) return p.fail(t[@min(i, t.len - 1)].start, "LOAD NAME", "`{{@load}}` names loads, with commas between them: `{{@load user, team}}`.", .{});
            const w = p.whole(t[i..j]) orelse {
                const what = p.txt(t[i]);
                const has_from = for (t[i..j]) |x| {
                    if (p.is(x, "from")) break true;
                } else false;
                if (has_from) return p.fail(t[i].start, "LOAD NAME", "A load is declared in the script: `x = cache.at(key).from(load!)`. Then write `{{@load x}}`.", .{});
                return p.fail(t[i].start, "LOAD NAME", "`{s}` is no load of this file. Declare it in the script: `{s} = cache.at(key).from(load!)`.", .{ what, what });
            };
            if ((w.args.len > 0) != (j - i > 1)) {
                if (j - i > 1) return p.fail(t[i].start, "LOAD ARGUMENTS", "`{s}` takes no argument: write `{s}`.", .{ w.name, w.name });
                return p.fail(t[i].start, "LOAD ARGUMENTS", "`{s}` needs its argument: `{{@load x = {s}({s})}}`.", .{ w.name, w.name, try std.mem.join(p.a, ", ", w.args) });
            }
            try p.mount(m, w, t[i..j], l.open);
            i = j + 1;
        }
    }

    fn nodes(p: *P, ns: []Node, in_element: bool) E![]Node {
        var out: std.ArrayList(Node) = .empty;
        // The mounts of a body, for its root element (2.7).
        var subs: std.ArrayList(Item) = .empty;
        var sub_consts: std.ArrayList(Node) = .empty;
        for (ns) |n0| {
            var n = n0;
            switch (n) {
                .text => {},
                .expr => |e| n = .{ .expr = try p.ex(e) },
                .element => |*e| {
                    if (e.load) |l| {
                        var m: Mount = .{};
                        var consts: std.ArrayList(Node) = .empty;
                        try p.loadTag(l, &m, &consts);
                        if (in_element) {
                            try out.appendSlice(p.a, consts.items);
                            try out.appendSlice(p.a, try p.buildAll(m.items.items, null));
                        } else {
                            try sub_consts.appendSlice(p.a, consts.items);
                            try subs.appendSlice(p.a, m.items.items);
                        }
                        continue;
                    }
                    try p.attrs(e.attrs);
                    e.kids = try p.nodes(e.kids, true);
                },
                .if_ => |*x| {
                    for (x.arms) |*arm| {
                        arm.cond = try p.ex(arm.cond);
                        arm.body = try p.body(arm.body);
                    }
                    if (x.else_) |b| x.else_ = try p.body(b);
                },
                .each => |*x| {
                    x.src = try p.ex(x.src);
                    if (x.key) |k| x.key = try p.ex(k);
                    if (x.select) |k| x.select = try p.ex(k);
                    x.body = try p.body(x.body);
                    if (x.else_) |b| x.else_ = try p.body(b);
                },
                .key => |*x| {
                    x.e = try p.ex(x.e);
                    x.body = try p.body(x.body);
                },
                .const_ => |*x| x.e = try p.ex(x.e),
                .snippet => |*x| x.body = try p.body(x.body),
                .render => |*x| {
                    x.e = try p.ex(x.e);
                    if (x.key) |k| x.key = try p.ex(k);
                    if (x.fallback) |b| x.fallback = try p.body(b);
                },
                .match_ => |*x| {
                    x.e = try p.ex(x.e);
                    for (x.cases) |*c| {
                        if (c.guard) |g| c.guard = try p.ex(g);
                        c.body = try p.body(c.body);
                    }
                },
                .await_ => |*x| {
                    if (try p.awaited(x.task.toks, x.open)) |m| {
                        if (in_element) try out.appendSlice(p.a, try p.buildAll(m.items.items, null)) else try subs.appendSlice(p.a, m.items.items);
                        n = try p.lowerAwait(x.*, m);
                    } else {
                        x.task = try p.ex(x.task);
                        if (x.key) |k| x.key = try p.ex(k);
                        if (x.delay) |k| x.delay = try p.ex(k);
                        x.pending = try p.body(x.pending);
                        if (x.then_) |*c| c.body = try p.body(c.body);
                        if (x.catch_) |*c| c.body = try p.body(c.body);
                    }
                },
            }
            try out.append(p.a, n);
        }
        if (subs.items.len == 0 and sub_consts.items.len == 0) return out.items;
        return p.place(out.items, subs.items, sub_consts.items, null);
    }

    /// The mounts of a body go into its root element, or into each part of a block at its root,
    /// or are the body when it is empty (2.7).
    fn place(p: *P, b: []Node, items: []const Item, consts: []const Node, at: ?u32) E![]Node {
        for (b) |*n| switch (n.*) {
            .text => |x| if (std.mem.trim(u8, x.text(p.out.items), " \t\r\n").len > 0) return p.fail(x.start, "LOAD PLACE", "This part has no element for the load: its root is a text. Put an element around it.", .{}),
            .const_, .snippet => {},
            .key => |*k| {
                k.body = try p.place(k.body, items, consts, at);
                return b;
            },
            .match_ => |*x| {
                for (x.cases) |*c| c.body = try p.place(c.body, items, consts, c.scope_at orelse c.pat.span.end + 1);
                return b;
            },
            .element => |*e| {
                if (e.load != null) continue;
                if (std.ascii.isUpper(p.out.items[e.tag.start])) return p.fail(e.open, "LOAD PLACE", "This part has no element for the load: its root is a component use. Put an element around it.", .{});
                e.kids = try std.mem.concat(p.a, Node, &.{ consts, try p.buildAll(items, at), e.kids });
                return b;
            },
            .await_ => |x| return p.fail(x.open, "LOAD PLACE", "`delay=` needs an element around this `{{#await}}`.", .{}),
            .expr => |x| return p.fail(x.span.start, "LOAD PLACE", "This part has no element for the load: its root is a hole. Put an element around it.", .{}),
            else => return p.fail(nodeOpen(n.*), "LOAD PLACE", "This part has no element for the load: its root is a block. Put an element around it, or around the `{{#await}}`.", .{}),
        };
        return std.mem.concat(p.a, Node, &.{ b, consts, try p.buildAll(items, at) });
    }

    fn nodeOpen(n: Node) u32 {
        return switch (n) {
            .if_ => |x| x.open,
            .each => |x| x.open,
            .render => |x| x.open,
            .await_ => |x| x.open,
            .match_ => |x| x.open,
            .key => |x| x.open,
            else => 0,
        };
    }
};

/// Lower the loads of a file. Its scripts and its nodes then point into the returned text, the
/// source with a tail; `in.diag` has the runs of the tail. With no load, the source as it is.
pub fn lower(in: In) E![]const u8 {
    in.diag.tail.clearRetainingCapacity();
    in.diag.tail_at = std.math.maxInt(u32);
    var p: P = .{ .in = in, .a = in.a, .out = .empty };
    try p.s(in.src);
    // The definitions and imports of all scripts (2.1 row 1).
    var all: std.ArrayList([]const gen.ScriptDef) = .empty;
    for (in.file.scripts) |sc| {
        const info = try parse.scanScript(p.a, in.src, sc.body);
        for (info.names) |n| try p.own.put(p.a, n.text(in.src), {});
        for (info.imports) |line| {
            const l = std.mem.trimEnd(u8, line, " \t\r");
            if (std.mem.lastIndexOfAny(u8, l, " .")) |k| try p.own.put(p.a, l[k + 1 ..], {});
        }
        try all.append(p.a, try gen.splitDefs(p.a, in.src, info.copy));
    }
    in.diag.tail_at = @intCast(in.src.len);
    // The loads of the `<script>` (2.1).
    const kinds: []?[]const u8 = if (in.script) |k| try p.a.alloc(?[]const u8, all.items[k].len) else &.{};
    if (in.script) |k| for (all.items[k], kinds) |d, *kind| {
        kind.* = null;
        if (d.kind != .value) continue;
        const t = (try p.defToks(d)) orelse continue;
        const aa = p.afterAnnotation(t);
        if (try p.load(aa.def)) |l| {
            if (aa.annotated) return p.fail(t[0].start, "LOAD", "Remove the annotation of `{s}`: boink knows the type of a load.", .{l.name});
            if (p.loads.contains(l.name)) return p.fail(l.at, "NAME CLASH", "A second definition of `{s}`.", .{l.name});
            try p.loads.put(p.a, l.name, l);
            kind.* = l.name;
        }
    };
    if (p.loads.count() == 0) {
        in.diag.tail_at = std.math.maxInt(u32);
        try noLoad(&p, in.file.nodes);
        return in.src;
    }
    for (p.loads.keys()) |n| _ = p.own.swapRemove(n);
    // A load with the name of another definition (2.2).
    for (in.file.scripts, all.items, 0..) |_, defs, k| for (defs, 0..) |d, i| {
        if (d.kind != .value or !p.loads.contains(d.name)) continue;
        if (in.script != null and k == in.script.? and kinds[i] != null) continue;
        const l = p.loads.get(d.name).?;
        return p.fail(@max(d.head, l.at), "NAME CLASH", "`{s}` is a load and another definition: rename one.", .{d.name});
    };
    for (p.loads.values()) |*l| try p.graph(l, null);
    for (in.file.scripts, all.items, 0..) |_, defs, k| try p.script(k, if (in.script != null and k == in.script.?) kinds else &.{}, defs);
    in.file.nodes = try p.nodes(in.file.nodes, false);
    return p.out.items;
}

/// `{@load}` in a file with no load.
fn noLoad(p: *P, ns: []const Node) E!void {
    for (ns) |n| switch (n) {
        .element => |e| {
            if (e.load) |l| return p.fail(l.open, "LOAD NAME", "`{s}` is no load of this file. Declare it in the script: `x = cache.at(key).from(load!)`.", .{l.e.span.text(p.in.src)});
            try noLoad(p, e.kids);
        },
        .if_ => |x| {
            for (x.arms) |arm| try noLoad(p, arm.body);
            if (x.else_) |b| try noLoad(p, b);
        },
        .each => |x| {
            try noLoad(p, x.body);
            if (x.else_) |b| try noLoad(p, b);
        },
        .key => |x| try noLoad(p, x.body),
        .snippet => |x| try noLoad(p, x.body),
        .render => |x| if (x.fallback) |b| try noLoad(p, b),
        .match_ => |x| for (x.cases) |c| try noLoad(p, c.body),
        .await_ => |x| {
            try noLoad(p, x.pending);
            if (x.then_) |c| try noLoad(p, c.body);
            if (x.catch_) |c| try noLoad(p, c.body);
        },
        else => {},
    };
}
