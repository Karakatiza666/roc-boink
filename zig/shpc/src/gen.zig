//! P5 resolve, P6 analyse, P7 lower, P8 emit (docs/SHPC_DESIGN.md 5.4 to 5.9).

const std = @import("std");
const lex = @import("lex.zig");
const parse = @import("parse.zig");
const diagm = @import("diag.zig");
const Diag = diagm.Diag;
const Allocator = std.mem.Allocator;

pub const version = "0.1.0";

const E = error{ Reported, OutOfMemory };

// ---- text with a line map ----

const Run = struct { at: u32, src: u32, len: u32 };

/// Generated text with the runs copied from the source (for the line map).
const Buf = struct {
    text: std.ArrayList(u8) = .empty,
    runs: std.ArrayList(Run) = .empty,

    fn s(b: *Buf, a: Allocator, str: []const u8) !void {
        try b.text.appendSlice(a, str);
    }
    fn f(b: *Buf, a: Allocator, comptime fmt: []const u8, args: anytype) !void {
        try b.text.print(a, fmt, args);
    }
    /// Copy `src[start..end]` verbatim; one run per line.
    fn copy(b: *Buf, a: Allocator, src: []const u8, start: u32, end: u32, mapped: bool) !void {
        var p = start;
        while (p < end) {
            const nl: u32 = @intCast(std.mem.indexOfScalarPos(u8, src[0..end], p, '\n') orelse end);
            if (mapped and nl > p) try b.runs.append(a, .{ .at = @intCast(b.text.items.len), .src = p, .len = nl - p });
            try b.text.appendSlice(a, src[p..nl]);
            if (nl < end) try b.text.append(a, '\n');
            p = nl + 1;
        }
    }
    fn buf(b: *Buf, a: Allocator, o: Buf) !void {
        const base: u32 = @intCast(b.text.items.len);
        for (o.runs.items) |r| try b.runs.append(a, .{ .at = r.at + base, .src = r.src, .len = r.len });
        try b.text.appendSlice(a, o.text.items);
    }
    fn multiLine(b: Buf) bool {
        return std.mem.indexOfScalar(u8, b.text.items, '\n') != null;
    }
    fn of(a: Allocator, str: []const u8) !Buf {
        var b: Buf = .{};
        try b.s(a, str);
        return b;
    }
};

const MapEntry = struct { gen_line: u32, gen_col: u32, src: u32, len: u32 };

/// The output file: lines with tab indentation, and the line map.
const Out = struct {
    text: std.ArrayList(u8) = .empty,
    map: std.ArrayList(MapEntry) = .empty,
    line: u32 = 1,

    fn raw(o: *Out, a: Allocator, str: []const u8) !void {
        for (str) |c| if (c == '\n') {
            o.line += 1;
        };
        try o.text.appendSlice(a, str);
    }
    /// Write `b` line by line, each non-empty line after `indent` tabs.
    fn lines(o: *Out, a: Allocator, indent: usize, b: Buf) !void {
        const t = b.text.items;
        var p: usize = 0;
        while (true) {
            const nl = std.mem.indexOfScalarPos(u8, t, p, '\n') orelse t.len;
            if (nl > p) try o.text.appendNTimes(a, '\t', indent);
            for (b.runs.items) |r| if (r.at >= p and r.at < nl or (r.at == p and nl == p)) {
                try o.map.append(a, .{ .gen_line = o.line, .gen_col = @intCast(indent + (r.at - p) + 1), .src = r.src, .len = r.len });
            };
            try o.text.appendSlice(a, t[p..nl]);
            try o.text.append(a, '\n');
            o.line += 1;
            if (nl >= t.len) break;
            p = nl + 1;
        }
    }
    fn ln(o: *Out, a: Allocator, indent: usize, str: []const u8) !void {
        try o.lines(a, indent, try Buf.of(a, str));
    }
};

// ---- statements of a handler (4.5) ----

/// A piece of Roc text: in the file (`mapped`) or made by shpc (`bind:`).
const Code = struct {
    buf: []const u8,
    start: u32,
    end: u32,
    toks: []const lex.Tok,
    mapped: bool,
    fn text(c: Code) []const u8 {
        return c.buf[c.start..c.end];
    }
};

const Target = struct { root: []const u8, path: []const []const u8, pos: u32 };

const Stmt = union(enum) {
    write: struct { target: Target, rhs: Code },
    model: Code,
    drop: Target,
    if_: struct { cond: Code, then: []Stmt, else_: ?[]Stmt },
};

// ---- scopes (5.4) ----

const BindKind = union(enum) {
    field: []const u8,
    model,
    item: u32, // each id
    event,
    const_: struct { code: Code, scope_len: usize },
};

const Binding = struct { name: []const u8, kind: BindKind };

const SrcRoot = union(enum) { field: []const u8, item: u32 };

const EachInfo = struct {
    node: *const parse.Each,
    depth: u32,
    item_name: []const u8,
    root: SrcRoot,
    path: []const []const u8, // after the root
    outer: std.ArrayList([]const u8) = .empty,
    used_item: bool = false,
    used_over: bool = false,
    used_drop: bool = false,
    item_type: ?[]const u8 = null,
    list_type: ?[]const u8 = null,
};

const Table = enum { texts, keys, acts };

const Arm = struct {
    loc: u32,
    what: []const u8,
    also: std.ArrayList(u32) = .empty,
    lines: []const Buf,
    result: Buf,
    key: []const u8,
};

// ---- the view IR (5.7) ----

const VNode = union(enum) {
    el: struct { tag: []const u8, attrs: []const []const u8, kids: []VNode },
    text: []const u8, // a rendered `View.text("...")`
    text_of: u32,
    show: struct { hole: u32, kid: *VNode },
    each: struct { keys: u32, fp: ?u32, kid: *VNode },
    switch_: struct { hole: u32, branches: []VNode },
    key: struct { hole: u32, kid: *VNode },
};

const reserved = [_][]const u8{ "model", "event", "ctx", "m", "env", "d", "ev", "i", "c", "f", "mode" };

fn isReserved(n: []const u8) bool {
    for (reserved) |r| if (std.mem.eql(u8, r, n)) return true;
    return false;
}

const bool_attrs = [_][]const u8{ "checked", "disabled", "selected", "hidden", "readonly", "required", "multiple", "autofocus", "open", "novalidate", "inert" };

fn isBoolAttr(n: []const u8) bool {
    for (bool_attrs) |r| if (std.mem.eql(u8, r, n)) return true;
    return false;
}

const shape_ops = [_][]const u8{ "append", "prepend", "concat", "keep_if", "drop_if", "drop_at", "drop_first", "drop_last", "sort_with", "sort_by" };

pub const Options = struct {
    file: []const u8, // TodoMvc.shp
    module: []const u8, // TodoMvc
};

pub const Output = struct { roc: []const u8, map: []const u8 };

pub const Gen = struct {
    a: Allocator,
    src: []const u8,
    opts: Options,
    diag: *Diag,
    model: []const u8 = "Model",
    fields: []parse.Field = &.{},
    aliases: []parse.Alias = &.{},
    scope: std.ArrayList(Binding) = .empty,
    each_stack: std.ArrayList(u32) = .empty,
    eaches: std.ArrayList(EachInfo) = .empty,
    each_counter: u32 = 0,
    source_fields: std.ArrayList([]const u8) = .empty,
    key_fields: std.ArrayList([]const u8) = .empty,
    over_fields: std.ArrayList([]const u8) = .empty,
    texts: std.ArrayList(Arm) = .empty,
    keys: std.ArrayList(Arm) = .empty,
    acts: std.ArrayList(Arm) = .empty,
    table: Table = .texts,
    uses_env: [3]bool = .{ false, false, false },
    uses_ev: bool = false,
    used_str: bool = false,
    used_flag: bool = false,
    used_join: bool = false,
    c_counter: u32 = 0,

    fn fail(g: *Gen, pos: usize, title: []const u8, comptime fmt: []const u8, args: anytype) E {
        return g.diag.report(pos, title, fmt, args);
    }

    fn print(g: *Gen, comptime fmt: []const u8, args: anytype) ![]const u8 {
        return std.fmt.allocPrint(g.a, fmt, args);
    }

    fn locStr(g: *Gen, pos: usize) ![]const u8 {
        const lc = diagm.lineCol(g.src, pos);
        return g.print("{s}:{d}:{d}", .{ g.opts.file, lc.line, lc.col });
    }

    fn fieldType(g: *Gen, name: []const u8) ?[]const u8 {
        for (g.fields) |fl| if (std.mem.eql(u8, fl.name, name)) return fl.ty;
        return null;
    }

    fn isField(g: *Gen, name: []const u8) bool {
        return g.fieldType(name) != null;
    }

    // ---- resolve ----

    fn resolveIn(g: *Gen, name: []const u8, scope_len: usize) ?BindKind {
        var k = scope_len;
        while (k > 0) {
            k -= 1;
            const b = g.scope.items[k];
            if (std.mem.eql(u8, b.name, name)) return b.kind;
        }
        if (std.mem.eql(u8, name, "model")) return .model;
        if (g.isField(name)) return .{ .field = name };
        return null;
    }

    fn resolve(g: *Gen, name: []const u8) ?BindKind {
        return g.resolveIn(name, g.scope.items.len);
    }

    fn uses(g: *Gen, c: Code) ![]lex.Use {
        return lex.freeUses(g.a, c.buf, c.toks);
    }

    fn exprCode(g: *Gen, e: parse.Expr) Code {
        return .{ .buf = g.src, .start = e.span.start, .end = e.span.end, .toks = e.toks, .mapped = true };
    }

    fn synth(g: *Gen, text: []const u8) !Code {
        var ep: u32 = 0;
        const toks = lex.lexAll(g.a, text, 0, text.len, &ep) catch return error.OutOfMemory;
        return .{ .buf = text, .start = 0, .end = @intCast(text.len), .toks = toks, .mapped = false };
    }

    /// The position in the file to report for a use in `c`.
    fn usePos(c: Code, u: lex.Use, fallback: u32) u32 {
        return if (c.mapped) u.start else fallback;
    }

    // ---- statements ----

    fn codeOf(buf: []const u8, toks: []const lex.Tok, mapped: bool) Code {
        return .{ .buf = buf, .start = toks[0].start, .end = toks[toks.len - 1].end, .toks = toks, .mapped = mapped };
    }

    fn isWord(buf: []const u8, t: lex.Tok, w: []const u8) bool {
        return t.kind == .lower and std.mem.eql(u8, buf[t.start..t.end], w);
    }

    fn parseStmts(g: *Gen, buf: []const u8, toks: []const lex.Tok, mapped: bool, pos: u32) E![]Stmt {
        var out: std.ArrayList(Stmt) = .empty;
        var i: usize = 0;
        while (i < toks.len) {
            const semi = lex.findTop(toks, i, .semicolon) orelse toks.len;
            if (semi > i) try out.append(g.a, try g.parseStmt(buf, toks[i..semi], mapped, pos));
            i = semi + 1;
        }
        if (out.items.len == 0) return g.fail(pos, "STATEMENT", "This handler has no statement.", .{});
        return out.toOwnedSlice(g.a);
    }

    fn parseStmt(g: *Gen, buf: []const u8, toks: []const lex.Tok, mapped: bool, pos0: u32) E!Stmt {
        const pos = if (mapped) toks[0].start else pos0;
        if (isWord(buf, toks[0], "if")) {
            const lb = lex.findTop(toks, 1, .lbrace) orelse return g.fail(pos, "STATEMENT", "`if` needs a body in braces: `if c {{ s }}`.", .{});
            if (lb == 1) return g.fail(pos, "STATEMENT", "`if` has no condition.", .{});
            const rb = lex.matching(toks, lb) orelse return g.fail(pos, "STATEMENT", "Unclosed `{{`.", .{});
            const cond = codeOf(buf, toks[1..lb], mapped);
            const then = try g.parseStmts(buf, toks[lb + 1 .. rb], mapped, pos);
            const rest = toks[rb + 1 ..];
            var else_: ?[]Stmt = null;
            if (rest.len > 0) {
                if (!isWord(buf, rest[0], "else") or rest.len < 2) return g.fail(if (mapped) rest[0].start else pos, "STATEMENT", "Expected `else` or the end of the statement.", .{});
                if (isWord(buf, rest[1], "if")) {
                    const one = try g.a.alloc(Stmt, 1);
                    one[0] = try g.parseStmt(buf, rest[1..], mapped, pos);
                    else_ = one;
                } else if (rest[1].kind == .lbrace) {
                    const rb2 = lex.matching(rest, 1) orelse return g.fail(pos, "STATEMENT", "Unclosed `{{`.", .{});
                    if (rb2 != rest.len - 1) return g.fail(if (mapped) rest[rb2 + 1].start else pos, "STATEMENT", "Expected the end of the statement.", .{});
                    else_ = try g.parseStmts(buf, rest[2..rb2], mapped, pos);
                } else return g.fail(if (mapped) rest[1].start else pos, "STATEMENT", "Expected `{{` or `if` after `else`.", .{});
            }
            return .{ .if_ = .{ .cond = cond, .then = then, .else_ = else_ } };
        }
        if (toks.len == 4 and isWord(buf, toks[0], "drop") and toks[1].kind == .lparen and toks[2].kind == .lower and toks[3].kind == .rparen) {
            return .{ .drop = .{ .root = buf[toks[2].start..toks[2].end], .path = &.{}, .pos = if (mapped) toks[2].start else pos } };
        }
        if (lex.findTop(toks, 0, .eq)) |eqi| {
            const t = try g.target(buf, toks[0..eqi], mapped, pos);
            if (eqi + 1 >= toks.len) return g.fail(pos, "STATEMENT", "Nothing after `=`.", .{});
            const rhs = codeOf(buf, toks[eqi + 1 ..], mapped);
            if (std.mem.eql(u8, t.root, "model")) {
                if (t.path.len > 0) return g.fail(pos, "STATEMENT", "Write the field itself: `{s} = ...`.", .{t.path[0]});
                return .{ .model = rhs };
            }
            return .{ .write = .{ .target = t, .rhs = rhs } };
        }
        return g.fail(pos, "STATEMENT", "`{s}`: a handler is statements (`path = expr`, `drop(x)`, `model = expr`, `if`).", .{codeOf(buf, toks, mapped).text()});
    }

    fn target(g: *Gen, buf: []const u8, toks: []const lex.Tok, mapped: bool, pos: u32) E!Target {
        if (toks.len == 0 or toks.len % 2 == 0 or toks[0].kind != .lower)
            return g.fail(pos, "STATEMENT", "The left side of `=` must be a path: `todo.done = ...`.", .{});
        var path: std.ArrayList([]const u8) = .empty;
        var k: usize = 1;
        while (k < toks.len) : (k += 2) {
            if (toks[k].kind != .dot or toks[k + 1].kind != .lower)
                return g.fail(if (mapped) toks[k].start else pos, "STATEMENT", "The left side of `=` must be a path: `todo.done = ...`.", .{});
            try path.append(g.a, buf[toks[k + 1].start..toks[k + 1].end]);
        }
        return .{ .root = buf[toks[0].start..toks[0].end], .path = try path.toOwnedSlice(g.a), .pos = if (mapped) toks[0].start else pos };
    }

    /// The statements of a handler attribute (`on...` or `bind:`).
    fn handlerStmts(g: *Gen, at: *const parse.Attr) E![]Stmt {
        if (at.kind == .bind) {
            const e = at.value.expr;
            const rhs = if (std.mem.eql(u8, at.base, "checked")) "event == \"true\"" else "event";
            const t = try g.target(g.src, e.toks, true, e.span.start);
            const stmts = try g.a.alloc(Stmt, 1);
            stmts[0] = .{ .write = .{ .target = t, .rhs = try g.synth(rhs) } };
            return stmts;
        }
        const e = at.value.expr;
        return g.parseStmts(g.src, e.toks, true, e.span.start);
    }

    fn checkHandlerValue(g: *Gen, at: *const parse.Attr) E!void {
        if (at.value != .expr) return g.fail(at.name.start, "HANDLER", "`{s}` needs statements in braces: `{s}={{...}}`.", .{ at.name.text(g.src), at.name.text(g.src) });
        if (at.kind == .bind and !std.mem.eql(u8, at.base, "value") and !std.mem.eql(u8, at.base, "checked"))
            return g.fail(at.name.start, "BIND", "`bind:{s}`: version 1 has `bind:value` and `bind:checked`.", .{at.base});
    }

    // ---- P5/P6: analyse ----

    /// Note the uses of `c` in the current scope: outer fields of the
    /// enclosing eaches, unknown reserved names.
    fn note(g: *Gen, c: Code, pos: u32) E!void {
        for (try g.uses(c)) |u| try g.noteName(u.name, usePos(c, u, pos));
    }

    fn noteName(g: *Gen, name: []const u8, pos: u32) E!void {
        const b = g.resolve(name) orelse {
            if (isReserved(name)) return g.fail(pos, "RESERVED NAME", "`{s}` is a name of the generated code: it is not bound here.", .{name});
            return;
        };
        switch (b) {
            .model => if (g.each_stack.items.len > 0)
                return g.fail(pos, "MODEL IN AN ITEM", "`model` in an `{{#each}}` item reads everything: name the fields it uses.", .{}),
            .field => |fname| for (g.each_stack.items) |id| {
                const info = &g.eaches.items[id];
                if (info.root == .field and std.mem.eql(u8, info.root.field, fname)) continue;
                for (info.outer.items) |o| {
                    if (std.mem.eql(u8, o, fname)) break;
                } else try info.outer.append(g.a, fname);
            },
            else => {},
        }
    }

    fn noteStmts(g: *Gen, stmts: []const Stmt, pos: u32) E!void {
        for (stmts) |st| switch (st) {
            .write => |w| {
                try g.noteName(w.target.root, w.target.pos);
                try g.note(w.rhs, pos);
            },
            .model => |c| {
                if (g.each_stack.items.len > 0) return g.fail(pos, "MODEL IN AN ITEM", "`model = ...` in an `{{#each}}` item: write a field or the item.", .{});
                try g.note(c, pos);
            },
            .drop => |t| try g.noteName(t.root, t.pos),
            .if_ => |x| {
                try g.note(x.cond, pos);
                try g.noteStmts(x.then, pos);
                if (x.else_) |el| try g.noteStmts(el, pos);
            },
        };
    }

    fn pushEach(g: *Gen, ea: *const parse.Each) E!u32 {
        const id = g.each_counter;
        g.each_counter += 1;
        if (id < g.eaches.items.len) return id; // pass 2: already analysed
        if (ea.index) |ix| return g.fail(ix.start, "VERSION 2", "`{{#each ..., {s}}}`: the index comes in version 2.", .{ix.text(g.src)});
        if (ea.key == null) return g.fail(ea.open, "EACH", "`{{#each}}` needs a key: `{{#each todos as todo (todo.id)}}`.", .{});
        const st = ea.src.toks;
        if (st.len % 2 == 0 or st[0].kind != .lower) return g.fail(ea.src.span.start, "EACH SOURCE", "`{{#each {s}}}`: the source must be a field path, so a write can find the item. Use `{{#if}}` in the item.", .{ea.src.span.text(g.src)});
        var path: std.ArrayList([]const u8) = .empty;
        var k: usize = 1;
        while (k < st.len) : (k += 2) {
            if (st[k].kind != .dot or st[k + 1].kind != .lower)
                return g.fail(ea.src.span.start, "EACH SOURCE", "`{{#each {s}}}`: the source must be a field path, so a write can find the item. Use `{{#if}}` in the item.", .{ea.src.span.text(g.src)});
            try path.append(g.a, g.src[st[k + 1].start..st[k + 1].end]);
        }
        const rname = g.src[st[0].start..st[0].end];
        const root: SrcRoot = switch (g.resolve(rname) orelse return g.fail(st[0].start, "EACH SOURCE", "`{s}` is not a model field or an item.", .{rname})) {
            .field => |fname| .{ .field = fname },
            .item => |j| .{ .item = j },
            else => return g.fail(st[0].start, "EACH SOURCE", "`{s}`: the source must start at a model field or an item.", .{rname}),
        };
        const item_name = ea.item.text(g.src);
        if (g.isField(item_name) or isReserved(item_name) or g.resolve(item_name) != null)
            return g.fail(ea.item.start, "NAME CLASH", "`{s}` is already bound here: name the item differently.", .{item_name});
        var info: EachInfo = .{ .node = ea, .depth = @intCast(g.each_stack.items.len), .item_name = item_name, .root = root, .path = try path.toOwnedSlice(g.a) };
        // Types, when the script declares them.
        var ty: ?[]const u8 = switch (root) {
            .field => |fname| g.fieldType(fname),
            .item => |j| g.eaches.items[j].item_type,
        };
        for (info.path) |seg| ty = if (ty) |t| try g.fieldOfType(t, seg) else null;
        info.list_type = ty;
        if (ty) |t| {
            if (std.mem.startsWith(u8, t, "List(") and t[t.len - 1] == ')') info.item_type = t[5 .. t.len - 1];
        }
        if (root == .field) {
            for (g.source_fields.items) |sf| {
                if (std.mem.eql(u8, sf, root.field)) break;
            } else try g.source_fields.append(g.a, root.field);
        }
        try g.eaches.append(g.a, info);
        return id;
    }

    fn fieldOfType(g: *Gen, ty: []const u8, field: []const u8) !?[]const u8 {
        var t = ty;
        for (g.aliases) |al| if (std.mem.eql(u8, al.name, ty)) {
            t = al.body;
        };
        const fs = (try parse.recordFields(g.a, t)) orelse return null;
        for (fs) |fl| if (std.mem.eql(u8, fl.name, field)) return fl.ty;
        return null;
    }

    fn analyse(g: *Gen, nodes: []const parse.Node) E!void {
        const saved = g.scope.items.len;
        defer g.scope.shrinkRetainingCapacity(saved);
        for (nodes) |*n| switch (n.*) {
            .element => |*el| {
                for (el.attrs) |*at| {
                    switch (at.kind) {
                        .on, .bind => {
                            try g.checkHandlerValue(at);
                            if (at.kind == .bind) try g.note(g.exprCode(at.value.expr), at.value.expr.span.start);
                            try g.scope.append(g.a, .{ .name = "event", .kind = .event });
                            const stmts = try g.handlerStmts(at);
                            try g.noteStmts(stmts, at.value.expr.span.start);
                            g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
                        },
                        else => switch (at.value) {
                            .expr => |e| try g.note(g.exprCode(e), e.span.start),
                            .mixed => |parts| for (parts) |p| if (p == .expr) try g.note(g.exprCode(p.expr), p.expr.span.start),
                            else => {},
                        },
                    }
                }
                try g.analyse(el.kids);
            },
            .text => {},
            .expr => |e| try g.note(g.exprCode(e), e.span.start),
            .if_ => |x| {
                for (x.arms) |arm| {
                    try g.note(g.exprCode(arm.cond), arm.cond.span.start);
                    try g.analyse(arm.body);
                }
                if (x.else_) |el| try g.analyse(el);
            },
            .each => |*ea| {
                const id = try g.pushEach(ea);
                if (ea.else_) |el| try g.analyse(el);
                try g.scope.append(g.a, .{ .name = g.eaches.items[id].item_name, .kind = .{ .item = id } });
                try g.each_stack.append(g.a, id);
                const kc = g.exprCode(ea.key.?);
                try g.note(kc, kc.start);
                for (try g.uses(kc)) |u| if (g.resolve(u.name)) |b| if (b == .field) try g.key_fields.append(g.a, b.field);
                try g.analyse(ea.body);
                _ = g.each_stack.pop();
                g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
            },
            .key => |k| {
                try g.note(g.exprCode(k.e), k.e.span.start);
                try g.analyse(k.body);
            },
            .const_ => |c| {
                const name = c.name.text(g.src);
                if (g.isField(name) or isReserved(name) or g.resolve(name) != null)
                    return g.fail(c.name.start, "NAME CLASH", "`{s}` is already bound here: name the constant differently.", .{name});
                try g.note(g.exprCode(c.e), c.e.span.start);
                try g.scope.append(g.a, .{ .name = name, .kind = .{ .const_ = .{ .code = g.exprCode(c.e), .scope_len = g.scope.items.len } } });
            },
        };
    }

    // ---- P7/P8: code of holes and handlers ----

    const Bound = struct { name: []const u8, kind: BindKind };

    fn addBound(g: *Gen, out: *std.ArrayList(Bound), c: Code, scope_len: usize, exclude: ?[]const u8) E!void {
        for (try g.uses(c)) |u| {
            if (exclude) |x| if (std.mem.eql(u8, x, u.name)) continue;
            const b = g.resolveIn(u.name, scope_len) orelse continue;
            if (b == .const_) try g.addBound(out, b.const_.code, b.const_.scope_len, exclude);
            for (out.items) |o| {
                if (std.mem.eql(u8, o.name, u.name)) break;
            } else try out.append(g.a, .{ .name = u.name, .kind = b });
        }
    }

    fn bindings(g: *Gen, codes: []const Code, exclude: ?[]const u8) E![]Bound {
        var out: std.ArrayList(Bound) = .empty;
        for (codes) |c| try g.addBound(&out, c, g.scope.items.len, exclude);
        return out.toOwnedSlice(g.a);
    }

    fn markEnv(g: *Gen) void {
        g.uses_env[@intFromEnum(g.table)] = true;
    }

    fn itemCall(g: *Gen, id: u32, mv: []const u8) ![]const u8 {
        g.eaches.items[id].used_item = true;
        g.markEnv();
        return g.print("shp_item_{d}({s}, env, d)", .{ id, mv });
    }

    fn prelude(g: *Gen, bs: []const Bound, mv: []const u8) E![]Buf {
        var out: std.ArrayList(Buf) = .empty;
        for (bs) |b| {
            var line: Buf = .{};
            try line.f(g.a, "{s} = ", .{b.name});
            switch (b.kind) {
                .field => |fname| try line.f(g.a, "{s}.{s}", .{ mv, fname }),
                .model => try line.s(g.a, mv),
                .item => |id| try line.s(g.a, try g.itemCall(id, mv)),
                .event => {
                    g.uses_ev = true;
                    try line.s(g.a, "ev");
                },
                .const_ => |c| try line.copy(g.a, c.code.buf, c.code.start, c.code.end, c.code.mapped),
            }
            try out.append(g.a, line);
        }
        return out.toOwnedSlice(g.a);
    }

    fn codeBuf(g: *Gen, c: Code) !Buf {
        var b: Buf = .{};
        try b.copy(g.a, c.buf, c.start, c.end, c.mapped);
        return b;
    }

    /// `wrap(e)`: `shp_str(e)`, `shp_flag(e)`.
    fn wrapped(g: *Gen, w: []const u8, c: Code) !Buf {
        if (std.mem.eql(u8, w, "shp_str")) g.used_str = true;
        if (std.mem.eql(u8, w, "shp_flag")) g.used_flag = true;
        var b: Buf = .{};
        try b.f(g.a, "{s}(", .{w});
        try b.copy(g.a, c.buf, c.start, c.end, c.mapped);
        try b.s(g.a, ")");
        return b;
    }

    fn addArm(g: *Gen, table: *std.ArrayList(Arm), dedup: bool, loc: u32, what: []const u8, lines: []const Buf, result: Buf) E!u32 {
        var key: std.ArrayList(u8) = .empty;
        for (lines) |l| {
            try key.appendSlice(g.a, l.text.items);
            try key.append(g.a, '\n');
        }
        try key.appendSlice(g.a, result.text.items);
        if (dedup) for (table.items, 0..) |*arm, k| if (std.mem.eql(u8, arm.key, key.items)) {
            try arm.also.append(g.a, loc);
            return @intCast(k);
        };
        try table.append(g.a, .{ .loc = loc, .what = what, .lines = lines, .result = result, .key = key.items });
        return @intCast(table.items.len - 1);
    }

    /// A text hole from expressions `codes`, its result built by `result`.
    fn textHole(g: *Gen, loc: u32, what: []const u8, codes: []const Code, result: Buf) E!u32 {
        g.table = .texts;
        const lines = try g.prelude(try g.bindings(codes, null), "m");
        return g.addArm(&g.texts, true, loc, what, lines, result);
    }

    fn simpleHole(g: *Gen, loc: u32, what: []const u8, w: []const u8, e: parse.Expr) E!u32 {
        const c = g.exprCode(e);
        g.table = .texts;
        const r = try g.wrapped(w, c);
        return g.textHole(loc, what, &.{c}, r);
    }

    // Handlers.

    const Block = struct { lines: std.ArrayList(Buf) = .empty, result: Buf = .{} };

    fn asExpr(g: *Gen, b: Block) !Buf {
        if (b.lines.items.len == 0) return b.result;
        var o: Buf = .{};
        try o.s(g.a, "{\n");
        for (b.lines.items) |l| try g.indented(&o, l);
        try g.indented(&o, b.result);
        try o.s(g.a, "}");
        return o;
    }

    /// Append `b` with one more tab on each non-empty line, then a newline.
    fn indented(g: *Gen, o: *Buf, b: Buf) !void {
        const t = b.text.items;
        var p: usize = 0;
        while (true) {
            const nl = std.mem.indexOfScalarPos(u8, t, p, '\n') orelse t.len;
            if (nl > p) try o.s(g.a, "\t");
            const base: u32 = @intCast(o.text.items.len);
            for (b.runs.items) |r| if (r.at >= p and r.at < nl) try o.runs.append(g.a, .{ .at = base + (r.at - @as(u32, @intCast(p))), .src = r.src, .len = r.len });
            try o.s(g.a, t[p..nl]);
            try o.s(g.a, "\n");
            if (nl >= t.len) break;
            p = nl + 1;
        }
    }

    fn usesName(g: *Gen, c: Code, name: []const u8) !bool {
        for (try g.uses(c)) |u| if (std.mem.eql(u8, u.name, name)) return true;
        return false;
    }

    /// `{ ..x, a: { ..x.a, b: rhs } }` for path `a.b` under `x`.
    fn pathUpdate(g: *Gen, x: []const u8, path: []const []const u8, rhs: Buf) error{OutOfMemory}!Buf {
        if (path.len == 0) return rhs;
        var o: Buf = .{};
        try o.f(g.a, "{{ ..{s}, {s}: ", .{ x, path[0] });
        const inner = try g.print("{s}.{s}", .{ x, path[0] });
        try o.buf(g.a, try g.pathUpdate(inner, path[1..], rhs));
        try o.s(g.a, " }");
        return o;
    }

    fn renderStmts(g: *Gen, stmts: []const Stmt, mv0: []const u8) E!Block {
        var mv = mv0;
        var blk: Block = .{};
        for (stmts[0 .. stmts.len - 1], 1..) |st, k| {
            const one = try g.renderStmt(st, mv);
            const name = try g.print("shp_m{d}", .{k});
            var line: Buf = .{};
            try line.f(g.a, "{s} = ", .{name});
            try line.buf(g.a, try g.asExpr(one));
            try blk.lines.append(g.a, line);
            mv = name;
        }
        const last = try g.renderStmt(stmts[stmts.len - 1], mv);
        try blk.lines.appendSlice(g.a, last.lines.items);
        blk.result = last.result;
        return blk;
    }

    fn renderStmt(g: *Gen, st: Stmt, mv: []const u8) E!Block {
        var blk: Block = .{};
        switch (st) {
            .write => |w| {
                const t = w.target;
                const b = g.resolve(t.root) orelse return g.fail(t.pos, "WRITE", "`{s}` is not a model field or an item: a handler writes those.", .{t.root});
                const rhs = try g.codeBuf(w.rhs);
                switch (b) {
                    .field => |fname| {
                        const reads_old = t.path.len > 0 or try g.usesName(w.rhs, fname);
                        const bs = try g.bindings(&.{w.rhs}, fname);
                        try blk.lines.appendSlice(g.a, try g.prelude(bs, mv));
                        if (reads_old) {
                            for (g.over_fields.items) |o| {
                                if (std.mem.eql(u8, o, fname)) break;
                            } else try g.over_fields.append(g.a, fname);
                            try blk.result.f(g.a, "shp_over_{s}({s}, |{s}| ", .{ fname, mv, fname });
                            try blk.result.buf(g.a, try g.pathUpdate(fname, t.path, rhs));
                            try blk.result.s(g.a, ")");
                        } else {
                            try blk.result.f(g.a, "{{ ..{s}, {s}: ", .{ mv, fname });
                            try blk.result.buf(g.a, rhs);
                            try blk.result.s(g.a, " }");
                        }
                    },
                    .item => |id| {
                        const x = g.eaches.items[id].item_name;
                        g.eaches.items[id].used_over = true;
                        g.markEnv();
                        const bs = try g.bindings(&.{w.rhs}, x);
                        try blk.lines.appendSlice(g.a, try g.prelude(bs, mv));
                        const param = if (t.path.len > 0 or try g.usesName(w.rhs, x)) x else "_";
                        try blk.result.f(g.a, "shp_over_{d}({s}, env, d, |{s}| ", .{ id, mv, param });
                        try blk.result.buf(g.a, try g.pathUpdate(x, t.path, rhs));
                        try blk.result.s(g.a, ")");
                    },
                    else => return g.fail(t.pos, "WRITE", "`{s}` is not a model field or an item: a handler writes those.", .{t.root}),
                }
            },
            .model => |c| {
                const bs = try g.bindings(&.{c}, null);
                try blk.lines.appendSlice(g.a, try g.prelude(bs, mv));
                blk.result = try g.codeBuf(c);
            },
            .drop => |t| {
                const b = g.resolve(t.root) orelse return g.fail(t.pos, "DROP", "`drop({s})`: `{s}` is not an `{{#each}}` item.", .{ t.root, t.root });
                if (b != .item) return g.fail(t.pos, "DROP", "`drop({s})`: `{s}` is not an `{{#each}}` item.", .{ t.root, t.root });
                g.eaches.items[b.item].used_drop = true;
                g.markEnv();
                try blk.result.f(g.a, "shp_drop_{d}({s}, env, d)", .{ b.item, mv });
            },
            .if_ => |x| {
                const cname = if (g.c_counter == 0) "c" else try g.print("shp_c{d}", .{g.c_counter});
                g.c_counter += 1;
                const bs = try g.bindings(&.{x.cond}, null);
                var cb: Block = .{};
                try cb.lines.appendSlice(g.a, try g.prelude(bs, mv));
                cb.result = try g.codeBuf(x.cond);
                var line: Buf = .{};
                try line.f(g.a, "{s} = ", .{cname});
                try line.buf(g.a, try g.asExpr(cb));
                try blk.lines.append(g.a, line);
                const then = try g.renderStmts(x.then, mv);
                var els: Block = .{};
                if (x.else_) |el| els = try g.renderStmts(el, mv) else try els.result.s(g.a, mv);
                const te = try g.asExpr(then);
                const ee = try g.asExpr(els);
                if (!te.multiLine() and !ee.multiLine()) {
                    try blk.result.f(g.a, "if ({s}) ", .{cname});
                    try blk.result.buf(g.a, te);
                    try blk.result.s(g.a, " else ");
                    try blk.result.buf(g.a, ee);
                } else {
                    try blk.result.f(g.a, "if {s} {{\n", .{cname});
                    for (then.lines.items) |l| try g.indented(&blk.result, l);
                    try g.indented(&blk.result, then.result);
                    try blk.result.s(g.a, "} else {\n");
                    for (els.lines.items) |l| try g.indented(&blk.result, l);
                    try g.indented(&blk.result, els.result);
                    try blk.result.s(g.a, "}");
                }
            },
        }
        return blk;
    }

    const ModeInfo = struct { mode: u8, word: []const u8 };

    fn written(g: *Gen, stmts: []const Stmt, out: *std.ArrayList(Target), all: *bool) E!void {
        for (stmts) |st| switch (st) {
            .write => |w| try out.append(g.a, w.target),
            .model => all.* = true,
            .drop => |t| try out.append(g.a, t),
            .if_ => |x| {
                try g.written(x.then, out, all);
                if (x.else_) |el| try g.written(el, out, all);
            },
        };
    }

    fn inList(list: []const []const u8, s: []const u8) bool {
        for (list) |x| if (std.mem.eql(u8, x, s)) return true;
        return false;
    }

    /// The write mode of a handler (5.6).
    fn inferMode(g: *Gen, stmts: []const Stmt) E!ModeInfo {
        var ts: std.ArrayList(Target) = .empty;
        var all = false;
        try g.written(stmts, &ts, &all);
        if (g.each_stack.items.len > 0) {
            const id = g.each_stack.items[g.each_stack.items.len - 1];
            const info = g.eaches.items[id];
            for (ts.items) |t| {
                const b = g.resolve(t.root) orelse continue;
                const same_root = switch (info.root) {
                    .field => |fname| b == .field and std.mem.eql(u8, b.field, fname),
                    .item => |j| b == .item and b.item == j,
                };
                if (same_root and t.path.len == info.path.len) {
                    for (t.path, info.path) |p, q| {
                        if (!std.mem.eql(u8, p, q)) break;
                    } else return .{ .mode = 1, .word = "list" };
                }
            }
            return .{ .mode = 0, .word = "item" };
        }
        if (all) return .{ .mode = 0, .word = "full" };
        var quiet = true;
        for (ts.items) |t| {
            const b = g.resolve(t.root) orelse continue;
            if (b != .field) continue;
            if (inList(g.source_fields.items, b.field) or inList(g.key_fields.items, b.field)) quiet = false;
        }
        if (quiet) return .{ .mode = 2, .word = "quiet" };
        // Shape: every statement is `xs = xs.op(args)`, xs an each source.
        for (stmts) |st| {
            if (st != .write) return .{ .mode = 0, .word = "full" };
            const w = st.write;
            if (w.target.path.len != 0 or !inList(g.source_fields.items, w.target.root)) return .{ .mode = 0, .word = "full" };
            const t = w.rhs.toks;
            const buf = w.rhs.buf;
            if (t.len < 5 or !isWord(buf, t[0], w.target.root) or t[1].kind != .dot or t[2].kind != .lower or t[3].kind != .lparen)
                return .{ .mode = 0, .word = "full" };
            if (!inList(&shape_ops, buf[t[2].start..t[2].end])) return .{ .mode = 0, .word = "full" };
            if (lex.matching(t, 3) != t.len - 1) return .{ .mode = 0, .word = "full" };
            if (t.len > 5) {
                const args = codeOf(buf, t[4 .. t.len - 1], w.rhs.mapped);
                if (try g.usesName(args, w.target.root)) return .{ .mode = 0, .word = "full" };
            }
        }
        return .{ .mode = 4, .word = "shape" };
    }

    fn handler(g: *Gen, at: *const parse.Attr, event: []const u8) E![]const u8 {
        try g.scope.append(g.a, .{ .name = "event", .kind = .event });
        defer g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
        const stmts = try g.handlerStmts(at);
        g.table = .acts;
        g.c_counter = 0;
        const blk = try g.renderStmts(stmts, "m");
        var mode: u8 = undefined;
        var what: []const u8 = undefined;
        const directive = if (at.kind == .bind) try g.print("bind:{s} ({s})", .{ at.base, event }) else event;
        switch (at.mode) {
            .none => {
                const mi = try g.inferMode(stmts);
                mode = mi.mode;
                what = try g.print("{s}, {s}", .{ directive, mi.word });
            },
            .shape, .quiet, .full => {
                mode = switch (at.mode) {
                    .shape => 4,
                    .quiet => 2,
                    else => 0,
                };
                what = try g.print("{s}|{s}", .{ directive, @tagName(at.mode) });
            },
        }
        const idx = try g.addArm(&g.acts, false, at.value.expr.span.start, what, blk.lines.items, blk.result);
        return g.print("shp_on(\"{s}\", {d}, {d})", .{ event, mode, idx });
    }

    // ---- lowering ----

    fn lowerAttrs(g: *Gen, el: *const parse.Element) E![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        const tag = el.tag.text(g.src);
        var class_done = false;
        var has_class_dir = false;
        for (el.attrs) |at| if (at.kind == .class) {
            has_class_dir = true;
        };
        for (el.attrs) |*at| {
            const name = at.name.text(g.src);
            switch (at.kind) {
                .on => {
                    try g.checkHandlerValue(at);
                    try out.append(g.a, try g.handler(at, at.base));
                },
                .bind => {
                    try g.checkHandlerValue(at);
                    const e = at.value.expr;
                    const what = try g.print("bind:{s}", .{at.base});
                    if (std.mem.eql(u8, at.base, "value")) {
                        const h = try g.simpleHole(e.span.start, what, "shp_str", e);
                        try out.append(g.a, try g.print("Hole(12, \"value\", shp_t({d}))", .{h}));
                        try out.append(g.a, try g.handler(at, "input"));
                    } else {
                        const h = try g.simpleHole(e.span.start, what, "shp_flag", e);
                        try out.append(g.a, try g.print("Hole(13, \"checked\", shp_t({d}))", .{h}));
                        try out.append(g.a, try g.handler(at, "change"));
                    }
                },
                .style => {
                    const e = switch (at.value) {
                        .expr => |e| e,
                        else => return g.fail(at.name.start, "STYLE", "`style:{s}` needs an expression: `style:{s}={{e}}`.", .{ at.base, at.base }),
                    };
                    const h = try g.simpleHole(e.span.start, name, "shp_str", e);
                    try out.append(g.a, try g.print("Hole(14, \"{s}\", shp_t({d}))", .{ at.base, h }));
                },
                .class, .plain => {
                    const is_class = at.kind == .class or std.mem.eql(u8, name, "class");
                    if (is_class and has_class_dir) {
                        if (class_done) continue;
                        class_done = true;
                        try out.append(g.a, try g.classHole(el));
                        continue;
                    }
                    switch (at.value) {
                        .none => try out.append(g.a, try g.print("Static(\"{s}\", \"\")", .{name})),
                        .text => |t| try out.append(g.a, try g.print("Static(\"{s}\", {s})", .{ name, try g.strLit(try decode(g.a, t.text(g.src))) })),
                        .expr => |e| {
                            var kind: u8 = 11;
                            var w: []const u8 = "shp_str";
                            if (std.mem.eql(u8, name, "value") and (std.mem.eql(u8, tag, "input") or std.mem.eql(u8, tag, "textarea") or std.mem.eql(u8, tag, "select"))) {
                                kind = 12;
                            } else if (isBoolAttr(name)) {
                                kind = 13;
                                w = "shp_flag";
                            }
                            const h = try g.simpleHole(e.span.start, name, w, e);
                            try out.append(g.a, try g.print("Hole({d}, \"{s}\", shp_t({d}))", .{ kind, name, h }));
                        },
                        .mixed => |parts| {
                            var codes: std.ArrayList(Code) = .empty;
                            var r: Buf = .{};
                            try r.s(g.a, "Str.join_with([");
                            for (parts, 0..) |p, k| {
                                if (k > 0) try r.s(g.a, ", ");
                                switch (p) {
                                    .text => |t| try r.s(g.a, try g.strLit(try decode(g.a, t.text(g.src)))),
                                    .expr => |e| {
                                        try codes.append(g.a, g.exprCode(e));
                                        try r.buf(g.a, try g.wrapped("shp_str", g.exprCode(e)));
                                    },
                                }
                            }
                            try r.s(g.a, "], \"\")");
                            const loc = for (parts) |p| {
                                if (p == .expr) break p.expr.span.start;
                            } else at.name.start;
                            const h = try g.textHole(loc, name, codes.items, r);
                            try out.append(g.a, try g.print("Hole(11, \"{s}\", shp_t({d}))", .{ name, h }));
                        },
                    }
                },
            }
        }
        return out.toOwnedSlice(g.a);
    }

    /// One `class` hole from `class="..."` and the `class:x={c}` directives.
    fn classHole(g: *Gen, el: *const parse.Element) E![]const u8 {
        var codes: std.ArrayList(Code) = .empty;
        var r: Buf = .{};
        var what: std.ArrayList(u8) = .empty;
        var loc: ?u32 = null;
        g.used_join = true;
        try r.s(g.a, "shp_join([");
        var first = true;
        for (el.attrs) |at| {
            const name = at.name.text(g.src);
            const is_plain_class = at.kind == .plain and std.mem.eql(u8, name, "class");
            if (at.kind != .class and !is_plain_class) continue;
            if (!first) try r.s(g.a, ", ");
            first = false;
            var at_loc: u32 = at.name.start;
            if (at.kind == .class) {
                const e = switch (at.value) {
                    .expr => |e| e,
                    .none => return g.fail(at.name.start, "CLASS", "`class:{s}` needs a condition: `class:{s}={{c}}`.", .{ at.base, at.base }),
                    else => return g.fail(at.name.start, "CLASS", "`class:{s}` takes an expression in braces.", .{at.base}),
                };
                at_loc = e.span.start;
                const c = g.exprCode(e);
                try codes.append(g.a, c);
                try r.s(g.a, "if (");
                try r.buf(g.a, try g.codeBuf(c));
                try r.f(g.a, ") {s} else \"\"", .{try g.strLit(at.base)});
            } else switch (at.value) {
                .none => try r.s(g.a, "\"\""),
                .text => |t| {
                    at_loc = t.start;
                    try r.s(g.a, try g.strLit(try decode(g.a, t.text(g.src))));
                },
                .expr => |e| {
                    at_loc = e.span.start;
                    try codes.append(g.a, g.exprCode(e));
                    try r.buf(g.a, try g.wrapped("shp_str", g.exprCode(e)));
                },
                .mixed => return g.fail(at.name.start, "CLASS", "Use `class=\"a b\"` with `class:x={{c}}` directives, not holes in the class text.", .{}),
            }
            if (loc == null) {
                loc = at_loc;
                try what.appendSlice(g.a, name);
            } else try what.print(g.a, ", {s} {s}", .{ try g.locStr(at_loc), name });
        }
        try r.s(g.a, "])");
        const h = try g.textHole(loc.?, what.items, codes.items, r);
        return g.print("Hole(11, \"class\", shp_t({d}))", .{h});
    }

    fn strLit(g: *Gen, s: []const u8) ![]const u8 {
        var o: std.ArrayList(u8) = .empty;
        try o.append(g.a, '"');
        for (s) |c| switch (c) {
            '\\' => try o.appendSlice(g.a, "\\\\"),
            '"' => try o.appendSlice(g.a, "\\\""),
            '$' => try o.appendSlice(g.a, "\\$"),
            '\n' => try o.appendSlice(g.a, "\\n"),
            '\t' => try o.appendSlice(g.a, "\\t"),
            '\r' => try o.appendSlice(g.a, "\\r"),
            else => try o.append(g.a, c),
        };
        try o.append(g.a, '"');
        return o.items;
    }

    fn isWs(s: []const u8) bool {
        return std.mem.trim(u8, s, " \t\r\n").len == 0;
    }

    fn lower(g: *Gen, nodes: []const parse.Node, pre: bool) E![]VNode {
        var out: std.ArrayList(VNode) = .empty;
        const saved = g.scope.items.len;
        defer g.scope.shrinkRetainingCapacity(saved);
        for (nodes) |*n| switch (n.*) {
            .element => |*el| {
                const attrs = try g.lowerAttrs(el);
                const tag = el.tag.text(g.src);
                const kids = try g.lower(el.kids, pre or std.mem.eql(u8, tag, "pre") or std.mem.eql(u8, tag, "textarea"));
                try out.append(g.a, .{ .el = .{ .tag = tag, .attrs = attrs, .kids = kids } });
            },
            .text => |t| {
                // As JSX: white space with a newline at the start or the end
                // of a text is layout and goes; other runs become one space.
                var raw = t.text(g.src);
                if (!pre) {
                    const lead = raw.len - std.mem.trimStart(u8, raw, " \t\r\n").len;
                    if (std.mem.indexOfScalar(u8, raw[0..lead], '\n') != null) raw = raw[lead..];
                    const trail = raw.len - std.mem.trimEnd(u8, raw, " \t\r\n").len;
                    if (std.mem.indexOfScalar(u8, raw[raw.len - trail ..], '\n') != null) raw = raw[0 .. raw.len - trail];
                    if (raw.len == 0) continue;
                }
                var s = try decode(g.a, raw);
                if (!pre) s = try collapse(g.a, s);
                try out.append(g.a, .{ .text = try g.print("View.text({s})", .{try g.strLit(s)}) });
            },
            .expr => |e| {
                const h = try g.simpleHole(e.span.start, "text", "shp_str", e);
                try out.append(g.a, .{ .text_of = h });
            },
            .if_ => |x| {
                if (x.arms.len == 1 and x.else_ == null) {
                    const h = try g.simpleHole(x.arms[0].cond.span.start, "{#if}", "shp_flag", x.arms[0].cond);
                    for (try g.lower(x.arms[0].body, pre)) |kid| {
                        const p = try g.a.create(VNode);
                        p.* = kid;
                        try out.append(g.a, .{ .show = .{ .hole = h, .kid = p } });
                    }
                } else {
                    // Switch on "0", "1", ...: one key hole.
                    var codes: std.ArrayList(Code) = .empty;
                    var r: Buf = .{};
                    for (x.arms, 0..) |arm, i| {
                        const c = g.exprCode(arm.cond);
                        try codes.append(g.a, c);
                        if (i > 0) try r.s(g.a, " else ");
                        try r.s(g.a, "if (");
                        try r.buf(g.a, try g.codeBuf(c));
                        try r.f(g.a, ") \"{d}\"", .{i});
                    }
                    try r.f(g.a, " else \"{d}\"", .{x.arms.len});
                    const h = try g.textHole(x.arms[0].cond.span.start, "{#if}", codes.items, r);
                    var branches: std.ArrayList(VNode) = .empty;
                    for (x.arms) |arm| try branches.append(g.a, try g.single(try g.lower(arm.body, pre), x.open, "an `{#if}` branch with `{:else}`"));
                    if (x.else_) |el| try branches.append(g.a, try g.single(try g.lower(el, pre), x.open, "an `{:else}` branch")) else try branches.append(g.a, .{ .text = "View.text(\"\")" });
                    try out.append(g.a, .{ .switch_ = .{ .hole = h, .branches = try branches.toOwnedSlice(g.a) } });
                }
            },
            .each => |*ea| {
                const id = try g.pushEach(ea);
                const info = &g.eaches.items[id];
                // Fingerprint of the outer fields.
                var fp: ?u32 = null;
                if (info.outer.items.len > 0) {
                    var r: Buf = .{};
                    const o = info.outer.items;
                    if (o.len == 1 and std.mem.eql(u8, g.fieldType(o[0]) orelse "", "Str")) {
                        try r.f(g.a, "m.{s}", .{o[0]});
                    } else if (o.len == 1) {
                        try r.f(g.a, "Str.inspect(m.{s})", .{o[0]});
                    } else {
                        try r.s(g.a, "Str.inspect((");
                        for (o, 0..) |fname, i| try r.f(g.a, "{s}m.{s}", .{ if (i > 0) ", " else "", fname });
                        try r.s(g.a, "))");
                    }
                    const what = try g.print("{{#each}} outer fields: {s}", .{try std.mem.join(g.a, ", ", o)});
                    g.table = .texts;
                    fp = try g.addArm(&g.texts, true, ea.open, what, &.{}, r);
                }
                // Keys hole.
                g.table = .keys;
                const list = try g.listExpr(id, "m");
                const kc = g.exprCode(ea.key.?);
                try g.scope.append(g.a, .{ .name = info.item_name, .kind = .{ .item = id } });
                const kb = try g.bindings(&.{kc}, info.item_name);
                g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
                const klines = try g.prelude(kb, "m");
                var kr: Buf = .{};
                try kr.f(g.a, "{s}.map(|{s}| ", .{ list, info.item_name });
                try kr.buf(g.a, try g.wrapped("shp_str", kc));
                try kr.s(g.a, ")");
                const tag_text = g.src[ea.open..ea.tag_end];
                const keys = try g.addArm(&g.keys, false, ea.open, tag_text, klines, kr);
                // Item.
                try g.scope.append(g.a, .{ .name = info.item_name, .kind = .{ .item = id } });
                try g.each_stack.append(g.a, id);
                const body = try g.lower(ea.body, pre);
                _ = g.each_stack.pop();
                g.scope.shrinkRetainingCapacity(g.scope.items.len - 1);
                const kid = try g.a.create(VNode);
                kid.* = try g.single(body, ea.open, "an `{#each}` item");
                try out.append(g.a, .{ .each = .{ .keys = keys, .fp = fp, .kid = kid } });
                if (ea.else_) |el| {
                    g.table = .texts;
                    var r: Buf = .{};
                    g.used_flag = true;
                    try r.f(g.a, "shp_flag({s}.is_empty())", .{try g.listExpr(id, "m")});
                    const h = try g.addArm(&g.texts, true, ea.open, "{#each} {:else}", &.{}, r);
                    for (try g.lower(el, pre)) |e2| {
                        const p = try g.a.create(VNode);
                        p.* = e2;
                        try out.append(g.a, .{ .show = .{ .hole = h, .kid = p } });
                    }
                }
            },
            .key => |kb| {
                const h = try g.simpleHole(kb.e.span.start, "{#key}", "shp_str", kb.e);
                const kid = try g.a.create(VNode);
                kid.* = try g.single(try g.lower(kb.body, pre), kb.open, "a `{#key}` block");
                try out.append(g.a, .{ .key = .{ .hole = h, .kid = kid } });
            },
            .const_ => |c| {
                try g.scope.append(g.a, .{ .name = c.name.text(g.src), .kind = .{ .const_ = .{ .code = g.exprCode(c.e), .scope_len = g.scope.items.len } } });
            },
        };
        return out.toOwnedSlice(g.a);
    }

    fn single(g: *Gen, nodes: []VNode, pos: u32, what: []const u8) E!VNode {
        if (nodes.len == 1) return nodes[0];
        if (nodes.len == 0) return .{ .text = "View.text(\"\")" };
        return g.fail(pos, "ONE ROOT", "The body of {s} must be one element or block (version 1).", .{what});
    }

    /// The list of each `id` read from `mv`: `m.todos`, `shp_item_0(m, env, d).tags`.
    fn listExpr(g: *Gen, id: u32, mv: []const u8) ![]const u8 {
        const info = g.eaches.items[id];
        var o: std.ArrayList(u8) = .empty;
        switch (info.root) {
            .field => |fname| try o.print(g.a, "{s}.{s}", .{ mv, fname }),
            .item => |j| try o.appendSlice(g.a, try g.itemCall(j, mv)),
        }
        for (info.path) |p| try o.print(g.a, ".{s}", .{p});
        return o.items;
    }

    // ---- P8: emit ----

    fn emitTree(g: *Gen, o: *Buf, n: VNode) error{OutOfMemory}!void {
        if (isFlat(n)) return g.flat(o, n);
        switch (n) {
            .el => |el| {
                try o.f(g.a, "View.el(\n\t\"{s}\",\n\t[", .{el.tag});
                try g.attrList(o, el.attrs);
                try o.s(g.a, "],\n\t[\n");
                for (el.kids) |kid| {
                    var kb: Buf = .{};
                    try g.emitTree(&kb, kid);
                    try kb.s(g.a, ",");
                    try g.indentedN(o, kb, 2);
                }
                try o.s(g.a, "\t],\n)");
            },
            .show => |s| try g.call(o, "Show", &.{try g.print("shp_t({d})", .{s.hole})}, s.kid.*),
            .each => |e| if (e.fp) |fp|
                try g.call(o, "EachBy", &.{ "1", try g.print("shp_k({d})", .{e.keys}), try g.print("shp_t({d})", .{fp}) }, e.kid.*)
            else
                try g.call(o, "Each", &.{try g.print("shp_k({d})", .{e.keys})}, e.kid.*),
            .key => |k| {
                try o.f(g.a, "Switch(\n\tshp_t({d}),\n\t|_|\n", .{k.hole});
                var kb: Buf = .{};
                try g.emitTree(&kb, k.kid.*);
                try kb.s(g.a, ",");
                try g.indentedN(o, kb, 2);
                try o.s(g.a, ")");
            },
            .switch_ => |sw| {
                try o.f(g.a, "Switch(\n\tshp_t({d}),\n\t|shp_key|\n", .{sw.hole});
                for (sw.branches, 0..) |br, i| {
                    if (i == 0) try o.s(g.a, "\t\tif shp_key == \"0\" {\n") else if (i + 1 < sw.branches.len) try o.f(g.a, "\t\t}} else if shp_key == \"{d}\" {{\n", .{i}) else try o.s(g.a, "\t\t} else {\n");
                    var kb: Buf = .{};
                    try g.emitTree(&kb, br);
                    try g.indentedN(o, kb, 3);
                }
                try o.s(g.a, "\t\t},\n)");
            },
            .text, .text_of => unreachable,
        }
    }

    fn call(g: *Gen, o: *Buf, name: []const u8, args: []const []const u8, kid: VNode) error{OutOfMemory}!void {
        try o.f(g.a, "{s}(\n", .{name});
        for (args) |x| try o.f(g.a, "\t{s},\n", .{x});
        var kb: Buf = .{};
        try g.emitTree(&kb, kid);
        try kb.s(g.a, ",");
        try g.indented2(o, kb);
        try o.s(g.a, ")");
    }

    fn indented2(g: *Gen, o: *Buf, b: Buf) !void {
        return g.indentedN(o, b, 1);
    }

    fn indentedN(g: *Gen, o: *Buf, b: Buf, n: usize) !void {
        const t = b.text.items;
        var p: usize = 0;
        while (true) {
            const nl = std.mem.indexOfScalarPos(u8, t, p, '\n') orelse t.len;
            if (nl > p) try o.text.appendNTimes(g.a, '\t', n);
            try o.s(g.a, t[p..nl]);
            try o.s(g.a, "\n");
            if (nl >= t.len) break;
            p = nl + 1;
        }
    }

    fn attrList(g: *Gen, o: *Buf, attrs: []const []const u8) !void {
        for (attrs, 0..) |at, i| {
            if (i > 0) try o.s(g.a, ", ");
            try o.s(g.a, at);
        }
    }

    fn flat(g: *Gen, o: *Buf, n: VNode) error{OutOfMemory}!void {
        switch (n) {
            .el => |el| {
                try o.f(g.a, "View.el(\"{s}\", [", .{el.tag});
                try g.attrList(o, el.attrs);
                try o.s(g.a, "], [");
                for (el.kids, 0..) |kid, i| {
                    if (i > 0) try o.s(g.a, ", ");
                    try g.flat(o, kid);
                }
                try o.s(g.a, "])");
            },
            .text => |t| try o.s(g.a, t),
            .text_of => |h| try o.f(g.a, "TextOf(shp_t({d}))", .{h}),
            .show => |s| {
                try o.f(g.a, "Show(shp_t({d}), ", .{s.hole});
                try g.flat(o, s.kid.*);
                try o.s(g.a, ")");
            },
            .each => |e| {
                if (e.fp) |fp| try o.f(g.a, "EachBy(1, shp_k({d}), shp_t({d}), ", .{ e.keys, fp }) else try o.f(g.a, "Each(shp_k({d}), ", .{e.keys});
                try g.flat(o, e.kid.*);
                try o.s(g.a, ")");
            },
            .key => |k| {
                try o.f(g.a, "Switch(shp_t({d}), |_| ", .{k.hole});
                try g.flat(o, k.kid.*);
                try o.s(g.a, ")");
            },
            .switch_ => unreachable,
        }
    }

    fn emitArms(g: *Gen, o: *Out, table: []const Arm) !void {
        for (table, 0..) |arm, k| {
            var c: std.ArrayList(u8) = .empty;
            try c.print(g.a, "# {s} {s}", .{ try g.locStr(arm.loc), arm.what });
            for (arm.also.items) |l| try c.print(g.a, ", also {s}", .{try g.locStr(l)});
            try o.ln(g.a, 2, c.items);
            if (arm.lines.len == 0 and !arm.result.multiLine()) {
                var b: Buf = .{};
                try b.f(g.a, "{d} => ", .{k});
                try b.buf(g.a, arm.result);
                try o.lines(g.a, 2, b);
            } else {
                try o.ln(g.a, 2, try g.print("{d} => {{", .{k}));
                for (arm.lines) |l| try o.lines(g.a, 3, l);
                try o.lines(g.a, 3, arm.result);
                try o.ln(g.a, 2, "}");
            }
        }
    }

    fn emitCopy(g: *Gen, o: *Out, span: parse.Span, indent: usize) !void {
        var b: Buf = .{};
        try b.copy(g.a, g.src, span.start, span.end, true);
        try o.lines(g.a, indent, b);
    }

    pub fn emit(g: *Gen, root: VNode, scripts: []const parse.Script, infos: []const parse.ScriptInfo) !Output {
        const a = g.a;
        var o: Out = .{};
        const hash = std.hash.Wyhash.hash(0, g.src);
        try o.ln(a, 0, try g.print("## Generated by shpc from {s}. Do not edit: edit {s}.", .{ g.opts.file, g.opts.file }));
        try o.ln(a, 0, try g.print("## shpc {s}, source hash {x:0>16}", .{ version, hash }));
        var imports: std.ArrayList([]const u8) = .empty;
        try imports.appendSlice(a, &.{ "import core.View", "import core.Attr" });
        for (infos) |inf| for (inf.imports) |im| {
            if (!inList(imports.items, im)) try imports.append(a, im);
        };
        for (imports.items) |im| try o.ln(a, 0, im);
        var private: ?usize = null;
        var module: ?usize = null;
        for (scripts, 0..) |s, k| if (s.module) {
            module = k;
        } else {
            private = k;
        };
        if (private) |k| {
            const inf = infos[k];
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("# ---- <script lang=\"roc\">, {s}:{d} (verbatim) ----", .{ g.opts.file, diagm.lineCol(g.src, inf.first_line).line }));
            if (inf.copy.end > inf.copy.start) try g.emitCopy(&o, inf.copy, 0);
        }
        try o.ln(a, 0, "");
        try o.ln(a, 0, "# ---- module ----");
        try o.ln(a, 0, try g.print("{s} :: [].{{", .{g.opts.module}));
        if (private) |k| {
            for (infos[k].aliases) |al| try o.ln(a, 1, try g.print("{s} : {s}", .{ al.name, al.name }));
            if (infos[k].aliases.len > 0) try o.ln(a, 0, "");
        }
        if (module) |k| {
            const inf = infos[k];
            try o.ln(a, 1, try g.print("# ---- <script module lang=\"roc\">, {s}:{d} (verbatim, one tab in) ----", .{ g.opts.file, diagm.lineCol(g.src, inf.first_line).line }));
            if (inf.copy.end > inf.copy.start) try g.emitCopy(&o, inf.copy, 1);
            try o.ln(a, 0, "");
        }
        try o.ln(a, 1, try g.print("view : View({s})", .{g.model}));
        try o.ln(a, 1, "view = shp_view");
        try o.ln(a, 0, "}");

        // Helpers.
        if (g.used_str or g.used_flag or g.used_join) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- helpers (later: core.Gen) ----");
            var first = true;
            if (g.used_str) {
                try o.ln(a, 0, "shp_str : a -> Str where [a.to_str : a -> Str]");
                try o.ln(a, 0, "shp_str = |shp_v| shp_v.to_str()");
                first = false;
            }
            if (g.used_flag) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "shp_flag : Bool -> Str");
                try o.ln(a, 0, "shp_flag = |shp_b| if (shp_b) \"1\" else \"\"");
                first = false;
            }
            if (g.used_join) {
                if (!first) try o.ln(a, 0, "");
                try o.ln(a, 0, "shp_join : List(Str) -> Str");
                try o.ln(a, 0, "shp_join = |shp_parts| Str.join_with(shp_parts.keep_if(|shp_p| !shp_p.is_empty()), \" \")");
            }
        }

        // Each accessors. Mark dependencies (a nested accessor uses the outer one).
        var k: usize = g.eaches.items.len;
        while (k > 0) {
            k -= 1;
            const info = g.eaches.items[k];
            if (info.root == .item and (info.used_item or info.used_over or info.used_drop)) {
                const j = info.root.item;
                if (info.used_item) g.eaches.items[j].used_item = true;
                if (info.used_over or info.used_drop) g.eaches.items[j].used_over = true;
            }
        }
        for (g.eaches.items, 0..) |info, id| {
            if (!(info.used_item or info.used_over or info.used_drop)) continue;
            const loc = try g.locStr(info.node.open);
            const crash_ = try g.print("crash \"shpc: stale each index ({s})\"", .{loc});
            const idx = if (info.depth == 0) "env.get(d) ?? 0" else try g.print("env.get(d + {d}) ?? 0", .{info.depth});
            try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("# ---- {s}, {s}, depth {d} ----", .{ g.src[info.node.open..info.node.tag_end], loc, info.depth }));
            var sep = false;
            if (info.used_item) {
                if (info.item_type) |t| try o.ln(a, 0, try g.print("shp_item_{d} : {s}, List(U64), U64 -> {s}", .{ id, g.model, t }));
                try o.ln(a, 0, try g.print("shp_item_{d} = |m, env, d| {s}.get({s}) ?? {s}", .{ id, try g.listExpr(@intCast(id), "m"), idx, crash_ }));
                sep = true;
            }
            if (info.used_over) {
                if (sep) try o.ln(a, 0, "");
                if (info.item_type) |t| try o.ln(a, 0, try g.print("shp_over_{d} : {s}, List(U64), U64, ({s} -> {s}) -> {s}", .{ id, g.model, t, t, g.model }));
                const upd = try g.print(".update({s}, f) ?? {s}", .{ idx, crash_ });
                try o.ln(a, 0, try g.print("shp_over_{d} = |m, env, d, f| {s}", .{ id, try g.listWrite(info, upd) }));
                sep = true;
            }
            if (info.used_drop) {
                if (sep) try o.ln(a, 0, "");
                try o.ln(a, 0, try g.print("shp_drop_{d} : {s}, List(U64), U64 -> {s}", .{ id, g.model, g.model }));
                const upd = try g.print(".drop_at({s})", .{idx});
                try o.ln(a, 0, try g.print("shp_drop_{d} = |m, env, d| {s}", .{ id, try g.listWrite(info, upd) }));
            }
        }

        if (g.over_fields.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- root field writes that read the old value ----");
            for (g.over_fields.items, 0..) |fname, i| {
                if (i > 0) try o.ln(a, 0, "");
                if (g.fieldType(fname)) |t| try o.ln(a, 0, try g.print("shp_over_{s} : {s}, ({s} -> {s}) -> {s}", .{ fname, g.model, t, t, g.model }));
                try o.ln(a, 0, try g.print("shp_over_{s} = |m, f| {{ ..m, {s}: f(m.{s}) }}", .{ fname, fname, fname }));
            }
        }

        const env_t = if (g.uses_env[0]) "env, d" else "_env, _d";
        const env_k = if (g.uses_env[1]) "env, d" else "_env, _d";
        const env_a = if (g.uses_env[2]) "env, d" else "_env, _d";
        if (g.texts.items.len > 0 or g.keys.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- holes ----");
        }
        if (g.texts.items.len > 0) {
            try o.ln(a, 0, try g.print("shp_texts : U64, {s}, List(U64), U64 -> Str", .{g.model}));
            try o.ln(a, 0, try g.print("shp_texts = |i, m, {s}|", .{env_t}));
            try o.ln(a, 1, "match i {");
            try g.emitArms(&o, g.texts.items);
            try o.ln(a, 2, try g.print("_ => crash \"shpc: no text hole ${{i.to_str()}} in {s}\"", .{g.opts.file}));
            try o.ln(a, 1, "}");
        }
        if (g.keys.items.len > 0) {
            if (g.texts.items.len > 0) try o.ln(a, 0, "");
            try o.ln(a, 0, try g.print("shp_keys : U64, {s}, List(U64), U64 -> List(Str)", .{g.model}));
            try o.ln(a, 0, try g.print("shp_keys = |i, m, {s}|", .{env_k}));
            try o.ln(a, 1, "match i {");
            try g.emitArms(&o, g.keys.items);
            try o.ln(a, 2, try g.print("_ => crash \"shpc: no keys hole ${{i.to_str()}} in {s}\"", .{g.opts.file}));
            try o.ln(a, 1, "}");
        }
        if (g.acts.items.len > 0) {
            try o.ln(a, 0, "");
            try o.ln(a, 0, "# ---- handlers ----");
            try o.ln(a, 0, try g.print("shp_acts : U64, {s}, List(U64), U64, Str -> {s}", .{ g.model, g.model }));
            try o.ln(a, 0, try g.print("shp_acts = |i, m, {s}, {s}|", .{ env_a, if (g.uses_ev) "ev" else "_ev" }));
            try o.ln(a, 1, "match i {");
            try g.emitArms(&o, g.acts.items);
            try o.ln(a, 2, try g.print("_ => crash \"shpc: no handler ${{i.to_str()}} in {s}\"", .{g.opts.file}));
            try o.ln(a, 1, "}");
        }

        try o.ln(a, 0, "");
        try o.ln(a, 0, "# ---- tree ----");
        if (g.texts.items.len > 0) {
            try o.ln(a, 0, try g.print("shp_t : U64 -> ({s}, List(U64), U64 -> Str)", .{g.model}));
            try o.ln(a, 0, "shp_t = |i| |m, env, d| shp_texts(i, m, env, d)");
            try o.ln(a, 0, "");
        }
        if (g.keys.items.len > 0) {
            try o.ln(a, 0, try g.print("shp_k : U64 -> ({s}, List(U64), U64 -> List(Str))", .{g.model}));
            try o.ln(a, 0, "shp_k = |i| |m, env, d| shp_keys(i, m, env, d)");
            try o.ln(a, 0, "");
        }
        if (g.acts.items.len > 0) {
            try o.ln(a, 0, try g.print("shp_on : Str, U8, U64 -> Attr({s})", .{g.model}));
            try o.ln(a, 0, "shp_on = |event, mode, i| On(event, mode, Pure(|m, env, d, ev| shp_acts(i, m, env, d, ev)))");
            try o.ln(a, 0, "");
        }
        try o.ln(a, 0, try g.print("shp_view : View({s})", .{g.model}));
        try o.ln(a, 0, "shp_view =");
        var tb: Buf = .{};
        try g.emitTree(&tb, root);
        try o.lines(a, 1, tb);

        // Line map: generated line and column, source line and column, length.
        var m: std.ArrayList(u8) = .empty;
        try m.print(a, "# shpc line map: {s} -> {s}.roc (generated line col, source line col, length)\n", .{ g.opts.file, g.opts.module });
        for (o.map.items) |e| {
            const lc = diagm.lineCol(g.src, e.src);
            try m.print(a, "{d} {d} {d} {d} {d}\n", .{ e.gen_line, e.gen_col, lc.line, lc.col, e.len });
        }
        return .{ .roc = o.text.items, .map = m.items };
    }

    /// The model with the list of `info` changed by `op` (`.update(...)`).
    fn listWrite(g: *Gen, info: EachInfo, op: []const u8) ![]const u8 {
        switch (info.root) {
            .field => |fname| {
                // { ..m, f: { ..m.f, a: m.f.a<op> } }
                var cur = try g.print("m.{s}", .{fname});
                var pre: std.ArrayList(u8) = .empty;
                var post: std.ArrayList(u8) = .empty;
                try pre.print(g.a, "{{ ..m, {s}: ", .{fname});
                try post.appendSlice(g.a, " }");
                for (info.path) |p| {
                    try pre.print(g.a, "{{ ..{s}, {s}: ", .{ cur, p });
                    try post.appendSlice(g.a, " }");
                    cur = try g.print("{s}.{s}", .{ cur, p });
                }
                return g.print("{s}{s}{s}{s}", .{ pre.items, cur, op, post.items });
            },
            .item => |j| {
                var cur: []const u8 = "shp_x";
                var pre: std.ArrayList(u8) = .empty;
                var post: std.ArrayList(u8) = .empty;
                for (info.path) |p| {
                    try pre.print(g.a, "{{ ..{s}, {s}: ", .{ cur, p });
                    try post.appendSlice(g.a, " }");
                    cur = try g.print("{s}.{s}", .{ cur, p });
                }
                return g.print("shp_over_{d}(m, env, d, |shp_x| {s}{s}{s}{s})", .{ j, pre.items, cur, op, post.items });
            },
        }
    }
};

fn isFlat(n: VNode) bool {
    return switch (n) {
        .text, .text_of => true,
        .el => |el| blk: {
            var non_text: usize = 0;
            for (el.kids) |kid| {
                if (kid != .text and kid != .text_of) non_text += 1;
                if (!isFlat(kid)) break :blk false;
            }
            break :blk non_text <= 1;
        },
        .show => |s| isFlat(s.kid.*),
        .each => |e| isFlat(e.kid.*),
        .key => |k| isFlat(k.kid.*),
        .switch_ => false,
    };
}

/// Decode the HTML entities of static text.
pub fn decode(a: Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
    var o: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') {
            if (std.mem.indexOfScalarPos(u8, s, i, ';')) |semi| {
                const name = s[i + 1 .. semi];
                const named = [_]struct { []const u8, []const u8 }{ .{ "amp", "&" }, .{ "lt", "<" }, .{ "gt", ">" }, .{ "quot", "\"" }, .{ "apos", "'" }, .{ "nbsp", "\u{a0}" } };
                var done = false;
                for (named) |nm| if (std.mem.eql(u8, nm[0], name)) {
                    try o.appendSlice(a, nm[1]);
                    done = true;
                };
                if (!done and name.len > 1 and name[0] == '#') {
                    const cp = if (name[1] == 'x' or name[1] == 'X') std.fmt.parseInt(u21, name[2..], 16) catch null else std.fmt.parseInt(u21, name[1..], 10) catch null;
                    if (cp) |c| {
                        var tmp: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(c, &tmp) catch 0;
                        if (n > 0) {
                            try o.appendSlice(a, tmp[0..n]);
                            done = true;
                        }
                    }
                }
                if (done) {
                    i = semi + 1;
                    continue;
                }
            }
        }
        try o.append(a, s[i]);
        i += 1;
    }
    return o.items;
}

/// Runs of white space become one space.
fn collapse(a: Allocator, s: []const u8) ![]const u8 {
    var o: std.ArrayList(u8) = .empty;
    var ws = false;
    for (s) |c| {
        if (c == ' ' or c == '\t' or c == '\n' or c == '\r') {
            if (!ws) try o.append(a, ' ');
            ws = true;
        } else {
            try o.append(a, c);
            ws = false;
        }
    }
    return o.items;
}

/// Compile one `.shp` source. Errors are in `diag`.
pub fn compile(a: Allocator, src: []const u8, opts: Options, diag: *Diag) E!Output {
    var ps: parse.Parser = .{ .src = src, .gpa = a, .diag = diag };
    const file = try ps.parseFile();
    var g: Gen = .{ .a = a, .src = src, .opts = opts, .diag = diag };
    var infos: std.ArrayList(parse.ScriptInfo) = .empty;
    var private: ?usize = null;
    for (file.scripts, 0..) |s, k| {
        try infos.append(a, try parse.scanScript(a, src, s.body));
        if (!s.module) {
            private = k;
            g.model = s.model;
        }
    }
    const pk = private orelse return diag.report(0, "NO MODEL", "There is no `<script lang=\"roc\">` with the model type `Model`.", .{});
    const pinfo = infos.items[pk];
    g.aliases = pinfo.aliases;
    for (pinfo.aliases) |al| {
        if (std.mem.eql(u8, al.name, g.model)) {
            g.fields = (try parse.recordFields(a, al.body)) orelse return diag.report(file.scripts[pk].body.start, "MODEL", "`{s}` is not a record type.", .{g.model});
            break;
        }
    } else return diag.report(file.scripts[pk].body.start, "NO MODEL", "`<script>` has no type alias `{s} : {{ ... }}`.", .{g.model});
    // Name clashes (4.4).
    for (infos.items) |inf| for (inf.names) |n| {
        const name = n.text(src);
        if (g.isField(name)) return diag.report(n.start, "NAME CLASH", "`{s}` is a field of `{s}` and a definition in `<script>`: rename one.", .{ name, g.model });
        if (isReserved(name)) return diag.report(n.start, "NAME CLASH", "`{s}` is a name of the generated code: rename it.", .{name});
        if (std.mem.startsWith(u8, name, "shp_")) return diag.report(n.start, "NAME CLASH", "Names starting with `shp_` are for the generated code.", .{});
    };
    // One root node.
    var roots: std.ArrayList(*const parse.Node) = .empty;
    for (file.nodes) |*n| {
        if (n.* == .text and Gen.isWs(n.text.text(src))) continue;
        try roots.append(a, n);
    }
    if (roots.items.len != 1) return diag.report(if (roots.items.len > 1) nodeStart(roots.items[1].*) else 0, "ONE ROOT", "The markup must have one root element (version 1).", .{});
    const root_nodes = try a.alloc(parse.Node, 1);
    root_nodes[0] = roots.items[0].*;
    try g.analyse(root_nodes);
    g.each_counter = 0;
    const lowered = try g.lower(root_nodes, false);
    if (lowered.len != 1) return diag.report(nodeStart(root_nodes[0]), "ONE ROOT", "The markup must have one root element (version 1).", .{});
    // A name clash between items and script names.
    for (g.eaches.items) |info| for (infos.items) |inf| for (inf.names) |n| {
        if (std.mem.eql(u8, n.text(src), info.item_name)) return diag.report(info.node.item.start, "NAME CLASH", "`{s}` is an item and a definition in `<script>` ({f}): rename one.", .{ info.item_name, diag.loc(n.start) });
    };
    return g.emit(lowered[0], file.scripts, infos.items);
}

fn nodeStart(n: parse.Node) u32 {
    return switch (n) {
        .element => |e| e.open,
        .text => |t| t.start,
        .expr => |e| e.span.start,
        .if_ => |x| x.open,
        .each => |x| x.open,
        .key => |x| x.open,
        .const_ => |x| x.open,
    };
}
