//! Stylesheet parsing (docs/gpu/styling-css.md 4.1; CSS M1): style rules with
//! selector lists, CSS Nesting (`&`, implicit `& `, nested `@media`/`@supports`/
//! `@layer`), `@layer` (statements and blocks, dotted names), `@media`, `@supports`
//! (answered at parse), `@property`, and skipped-with-a-line `@keyframes`, `@font-face`,
//! `@import`, `@container`, `@scope` and unknown at-rules.
//!
//! Error recovery per CSS Syntax: a bad declaration drops itself, a bad selector its
//! rule; each is one check line `sheet:line:col: ...`. Declarations keep their tokens;
//! values are parsed at computed-value time (after `var()`).
//!
//! The sheet indexes its rules by the subject compound's id, else a class, else a type
//! (buckets), and keeps the class names that occur in non-subject compounds (a change
//! of such a class restyles the subtree), and whether any selector depends on position
//! or on another element's state.
const std = @import("std");
const tok = @import("tokenizer.zig");
const sel = @import("selector.zig");
const values = @import("values.zig");
const props = @import("properties.zig");
const media = @import("media.zig");
const Token = tok.Token;

pub const NO_LAYER: u16 = 0xffff;

pub const Decl = struct {
    /// Lowercase (custom properties keep their case).
    name: []const u8,
    target: props.Target,
    value: []const Token,
    important: bool,
    at: u32,
};

pub const Rule = struct {
    sel: *const sel.List,
    decls: []const Decl,
    /// Index into `Sheet.layers` (NO_LAYER: unlayered); the rank comes from `layer_rank`.
    layer: u16,
    /// Index into `Sheet.media` (0: none).
    media: u16,
    order: u32,
    at: u32,
};

/// One registered custom property (`@property`).
pub const Registered = struct { name: []const u8, inherits: bool, initial: ?[]const Token };

/// An index entry: rule `rule`, complex selector `cx` of its list.
pub const Entry = struct { rule: u32, cx: u16 };

pub const Sheet = struct {
    arena: std.heap.ArenaAllocator,
    name: []const u8,
    src: []const u8,
    rules: std.ArrayList(Rule) = .empty,
    /// Layer names in first-seen order (dotted for nested layers).
    layers: std.ArrayList([]const u8) = .empty,
    /// Cascade rank of each layer (lower loses); unlayered rules rank above all.
    layer_rank: std.ArrayList(u16) = .empty,
    /// Media conditions: each a conjunction of query lists. Index 0 is "always".
    media: std.ArrayList([]const []const Token) = .empty,
    registered: std.ArrayList(Registered) = .empty,
    by_id: std.StringHashMapUnmanaged(std.ArrayList(Entry)) = .empty,
    by_class: std.StringHashMapUnmanaged(std.ArrayList(Entry)) = .empty,
    by_tag: std.StringHashMapUnmanaged(std.ArrayList(Entry)) = .empty,
    any: std.ArrayList(Entry) = .empty,
    /// Every class in any selector, and those in non-subject compounds.
    classes: std.StringHashMapUnmanaged(void) = .empty,
    nonsubject_classes: std.StringHashMapUnmanaged(void) = .empty,
    /// Attribute names in selectors (an attribute hole restyles only when named here).
    attrs: std.StringHashMapUnmanaged(void) = .empty,
    positional: bool = false,
    /// `:nth-*` or a sibling combinator: the outcome depends on more than first/last.
    sibling: bool = false,
    /// A selector uses `:has()` (matches nothing before M4: a check line per rule).
    has: bool = false,
    other_states: bool = false,
    /// CSS M2: `:hover` in a non-subject compound (`group-hover:`, `peer-hover:`): a
    /// hover change restyles more than the node.
    other_hover: bool = false,
    /// Check lines from parsing, one per line.
    checks: std.ArrayList(u8) = .empty,

    pub fn deinit(s: *Sheet) void {
        s.arena.deinit();
    }

    fn a(s: *Sheet) std.mem.Allocator {
        return s.arena.allocator();
    }

    pub fn check(s: *Sheet, at: u32, comptime fmt: []const u8, args: anytype) void {
        const lc = tok.lineCol(s.src, at);
        s.checks.print(s.a(), "{s}:{d}:{d}: " ++ fmt ++ "\n", .{ s.name, lc[0], lc[1] } ++ args) catch {};
    }

    /// The media conditions of rule `r` hold in `env`.
    pub fn mediaHolds(s: *const Sheet, r: Rule, env: media.Env, uses: *media.Uses) bool {
        if (r.media == 0) return true;
        for (s.media.items[r.media]) |q| if (!media.eval(q, env, uses)) return false;
        return true;
    }

    pub fn rank(s: *const Sheet, r: Rule) u16 {
        return if (r.layer == NO_LAYER) NO_LAYER else s.layer_rank.items[r.layer];
    }
};

pub const Error = std.mem.Allocator.Error;

const Ctx = struct {
    parent: ?*const sel.List = null,
    layer: u16 = NO_LAYER,
    /// Layer path prefix for nested `@layer`.
    layer_name: []const u8 = "",
    media: u16 = 0,
    /// The media list stack (conjunction).
    media_stack: []const []const Token = &.{},
};

const Parser = struct {
    s: *Sheet,
    toks: []const Token,
    anon: u32 = 0,

    fn a(p: *Parser) std.mem.Allocator {
        return p.s.a();
    }

    /// The end of the block that opens at `i` (`{`): the index after its `}`.
    fn blockEnd(p: *Parser, i: usize) usize {
        var depth: usize = 0;
        var k = i;
        while (k < p.toks.len) : (k += 1) {
            switch (p.toks[k].kind) {
                .lbrace => depth += 1,
                .rbrace => {
                    depth -= 1;
                    if (depth == 0) return k + 1;
                },
                else => {},
            }
        }
        return p.toks.len;
    }

    /// Skip a component value at `i` (a block or function as a whole).
    fn skipComp(p: *Parser, i: usize) usize {
        const t = p.toks[i];
        return switch (t.kind) {
            .lbrace => p.blockEnd(i),
            .function, .lparen => values.closeOf(p.toks, i),
            .lbracket => blk: {
                var k = i;
                var d: usize = 0;
                while (k < p.toks.len) : (k += 1) {
                    if (p.toks[k].kind == .lbracket) d += 1;
                    if (p.toks[k].kind == .rbracket) {
                        d -= 1;
                        if (d == 0) break :blk k + 1;
                    }
                }
                break :blk p.toks.len;
            },
            else => i + 1,
        };
    }

    /// A list of rules in `[i, end)` (top level or the body of a grouping at-rule).
    fn rules(p: *Parser, from: usize, end: usize, ctx: Ctx) Error!void {
        var i = from;
        while (i < end) {
            const t = p.toks[i];
            switch (t.kind) {
                .whitespace, .cdo, .cdc, .semicolon => i += 1,
                .at_keyword => i = try p.atRule(i, end, ctx),
                else => i = try p.qualified(i, end, ctx),
            }
        }
    }

    /// A style rule at `i`: prelude up to `{`, then its block.
    fn qualified(p: *Parser, i: usize, end: usize, ctx: Ctx) Error!usize {
        var k = i;
        while (k < end and p.toks[k].kind != .lbrace) {
            if (p.toks[k].kind == .semicolon and ctx.parent == null) {
                p.s.check(p.toks[i].at, "a rule without a block", .{});
                return k + 1;
            }
            k = p.skipComp(k);
        }
        if (k >= end) {
            p.s.check(p.toks[i].at, "a rule without a block", .{});
            return end;
        }
        const bend = p.blockEnd(k);
        var why: []const u8 = "";
        const list = sel.parse(p.a(), p.toks[i..k], ctx.parent, &why) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Vendor => return bend,
            error.Invalid => {
                var txt: std.ArrayList(u8) = .empty;
                try tok.write(values.trim(p.toks[i..k]), &txt, p.a());
                p.s.check(p.toks[i].at, "bad selector \"{s}\" ({s}): rule dropped", .{ txt.items, why });
                return bend;
            },
        };
        try p.styleBlock(k + 1, bend - 1, list, ctx, p.toks[i].at);
        return bend;
    }

    /// The body of a style rule: declarations and nested rules.
    fn styleBlock(p: *Parser, from: usize, end: usize, list: *const sel.List, ctx: Ctx, at: u32) Error!void {
        var decls: std.ArrayList(Decl) = .empty;
        var nested: std.ArrayList(struct { usize, usize, bool }) = .empty;
        var i = from;
        while (i < end) {
            const t = p.toks[i];
            if (t.kind == .whitespace or t.kind == .semicolon) {
                i += 1;
                continue;
            }
            if (t.kind == .at_keyword) {
                const e = p.atEnd(i, end);
                try nested.append(p.a(), .{ i, e, true });
                i = e;
                continue;
            }
            // A declaration if `;` or the end comes before `{`, else a nested rule.
            var k = i;
            var brace = false;
            const custom = t.kind == .ident and std.mem.startsWith(u8, t.text, "--");
            while (k < end) {
                const kind = p.toks[k].kind;
                if (kind == .semicolon) break;
                if (kind == .lbrace and !custom) {
                    brace = true;
                    break;
                }
                k = p.skipComp(k);
            }
            if (brace) {
                const e = p.blockEnd(k);
                try nested.append(p.a(), .{ i, e, false });
                i = e;
                continue;
            }
            try p.declaration(p.toks[i..@min(k, end)], &decls);
            i = k + 1;
        }
        if (decls.items.len > 0) {
            try p.s.rules.append(p.a(), .{ .sel = list, .decls = decls.items, .layer = ctx.layer, .media = ctx.media, .order = @intCast(p.s.rules.items.len), .at = at });
        }
        // Nested rules come after the parent's declarations (CSS Nesting).
        var cc = ctx;
        cc.parent = list;
        for (nested.items) |n| {
            if (n[2]) {
                _ = try p.atRule(n[0], n[1], cc);
            } else {
                _ = try p.qualified(n[0], n[1], cc);
            }
        }
    }

    /// The end of the at-rule at `i`: after its `;` or its block.
    fn atEnd(p: *Parser, i: usize, end: usize) usize {
        var k = i + 1;
        while (k < end) {
            const kind = p.toks[k].kind;
            if (kind == .semicolon) return k + 1;
            if (kind == .lbrace) return p.blockEnd(k);
            k = p.skipComp(k);
        }
        return end;
    }

    fn declaration(p: *Parser, d: []const Token, out: *std.ArrayList(Decl)) Error!void {
        const t = values.trim(d);
        if (t.len == 0) return;
        if (t[0].kind != .ident) {
            p.bad(t, "bad declaration");
            return;
        }
        var k: usize = 1;
        while (k < t.len and t[k].kind == .whitespace) k += 1;
        if (k >= t.len or t[k].kind != .colon) {
            p.bad(t, "bad declaration");
            return;
        }
        var v = t[k + 1 ..];
        // `!important` at the end.
        var important = false;
        var e = v.len;
        while (e > 0 and v[e - 1].kind == .whitespace) e -= 1;
        if (e >= 2 and v[e - 1].isIdent("important")) {
            var b = e - 2;
            while (b > 0 and v[b].kind == .whitespace) b -= 1;
            if (v[b].isDelim('!')) {
                important = true;
                v = v[0..b];
            }
        }
        const custom = std.mem.startsWith(u8, t[0].text, "--");
        const nm = if (custom) t[0].text else try std.ascii.allocLowerString(p.a(), t[0].text);
        const target = props.lookup(nm);
        switch (target) {
            .unknown => {
                p.bad(t, "unknown property");
                return;
            },
            .vendor => return,
            else => {},
        }
        const val = values.trim(v);
        if (!custom and val.len == 0) {
            p.bad(t, "bad declaration (no value)");
            return;
        }
        // Without `var()`, a value that cannot parse is dropped now (CSS: invalid at
        // parse time). With `var()`, it is checked at computed-value time.
        if (!custom and !values.hasVar(val) and props.wide(val) == null and !parsesAtAll(p.a(), target, val)) {
            // A vendor-prefixed value (`display: -webkit-box`, next to the standard one in
            // Tailwind's `line-clamp-*`) is dropped silently, as browsers that lack it do.
            if (vendorValue(val)) return;
            p.bad(t, "bad value");
            return;
        }
        try out.append(p.a(), .{ .name = nm, .target = target, .value = val, .important = important, .at = t[0].at });
    }

    fn bad(p: *Parser, t: []const Token, what: []const u8) void {
        var txt: std.ArrayList(u8) = .empty;
        tok.write(t, &txt, p.a()) catch return;
        p.s.check(t[0].at, "{s} \"{s}\"", .{ what, txt.items });
    }

    fn layerIndex(p: *Parser, name: []const u8) Error!u16 {
        for (p.s.layers.items, 0..) |l, k| if (std.mem.eql(u8, l, name)) return @intCast(k);
        // Parents first (`a.b` registers `a`).
        if (std.mem.lastIndexOfScalar(u8, name, '.')) |dot| _ = try p.layerIndex(name[0..dot]);
        try p.s.layers.append(p.a(), name);
        return @intCast(p.s.layers.items.len - 1);
    }

    fn layerName(p: *Parser, ctx: Ctx, local: []const u8) Error![]const u8 {
        if (ctx.layer_name.len == 0) return local;
        return std.fmt.allocPrint(p.a(), "{s}.{s}", .{ ctx.layer_name, local });
    }

    fn atRule(p: *Parser, i: usize, end: usize, ctx: Ctx) Error!usize {
        const kw = p.toks[i].text;
        const e = p.atEnd(i, end);
        // Prelude and block.
        var k = i + 1;
        while (k < e and p.toks[k].kind != .lbrace and p.toks[k].kind != .semicolon) k = p.skipComp(k);
        const prelude = values.trim(p.toks[i + 1 .. k]);
        const has_block = k < e and p.toks[k].kind == .lbrace;
        const body_start = k + 1;
        const body_end = if (has_block) e - 1 else e;
        const eq = std.ascii.eqlIgnoreCase;
        const at = p.toks[i].at;
        if (eq(kw, "media")) {
            if (!has_block) return e;
            var cc = ctx;
            var stack: std.ArrayList([]const Token) = .empty;
            try stack.appendSlice(p.a(), ctx.media_stack);
            try stack.append(p.a(), prelude);
            cc.media_stack = stack.items;
            try p.s.media.append(p.a(), stack.items);
            cc.media = @intCast(p.s.media.items.len - 1);
            try p.body(body_start, body_end, cc);
            return e;
        }
        if (eq(kw, "supports")) {
            if (!has_block) return e;
            if (media.supports(prelude, supportedDecl, supportedSel)) try p.body(body_start, body_end, ctx);
            return e;
        }
        if (eq(kw, "layer")) {
            if (!has_block) {
                // `@layer a, b;`: declare the order.
                var start: usize = 0;
                for (prelude, 0..) |t, j| {
                    if (t.kind == .comma) {
                        _ = try p.layerIndex(try p.layerName(ctx, try dotted(p.a(), prelude[start..j])));
                        start = j + 1;
                    }
                }
                if (start < prelude.len) _ = try p.layerIndex(try p.layerName(ctx, try dotted(p.a(), prelude[start..])));
                return e;
            }
            var cc = ctx;
            const local = if (prelude.len == 0) blk: {
                p.anon += 1;
                break :blk try std.fmt.allocPrint(p.a(), "\x00anon{d}", .{p.anon});
            } else try dotted(p.a(), prelude);
            cc.layer_name = try p.layerName(ctx, local);
            cc.layer = try p.layerIndex(cc.layer_name);
            try p.body(body_start, body_end, cc);
            return e;
        }
        if (eq(kw, "property")) {
            if (!has_block or prelude.len != 1 or prelude[0].kind != .ident) {
                p.s.check(at, "bad @property", .{});
                return e;
            }
            var decls: std.ArrayList(Decl) = .empty;
            var j = body_start;
            while (j < body_end) {
                var q = j;
                while (q < body_end and p.toks[q].kind != .semicolon) q = p.skipComp(q);
                const d = values.trim(p.toks[j..q]);
                if (d.len >= 3 and d[0].kind == .ident) {
                    var c: usize = 1;
                    while (c < d.len and d[c].kind == .whitespace) c += 1;
                    if (c < d.len and d[c].kind == .colon) try decls.append(p.a(), .{ .name = d[0].text, .target = .custom, .value = values.trim(d[c + 1 ..]), .important = false, .at = d[0].at });
                }
                j = q + 1;
            }
            var reg = Registered{ .name = prelude[0].text, .inherits = true, .initial = null };
            for (decls.items) |d| {
                if (std.mem.eql(u8, d.name, "inherits")) reg.inherits = !(d.value.len > 0 and d.value[0].isIdent("false"));
                if (std.mem.eql(u8, d.name, "initial-value")) reg.initial = d.value;
            }
            try p.s.registered.append(p.a(), reg);
            return e;
        }
        if (eq(kw, "charset") or eq(kw, "namespace")) return e;
        if (eq(kw, "keyframes") or eq(kw, "-webkit-keyframes")) {
            // Kept for M4 (animations); no line: a keyframes rule draws nothing by itself.
            return e;
        }
        if (eq(kw, "font-face")) {
            p.s.check(at, "@font-face is not supported yet (fonts come from Asset font_face)", .{});
            return e;
        }
        if (eq(kw, "import")) {
            p.s.check(at, "@import is not supported (pass each sheet with Dvui.stylesheet)", .{});
            return e;
        }
        if (std.mem.startsWith(u8, kw, "-")) return e;
        p.s.check(at, "unsupported at-rule @{s}: skipped", .{kw});
        return e;
    }

    /// The body of a grouping at-rule: style rules at the top level, or (nested in a
    /// style rule) declarations too, which apply to the parent selector.
    fn body(p: *Parser, i: usize, end: usize, ctx: Ctx) Error!void {
        if (ctx.parent) |par| {
            // Nested group rule: declarations directly inside apply to `&`.
            const amp = try p.a().alloc(sel.Simple, 1);
            amp[0] = .{ .is = par };
            const comps = try p.a().alloc(sel.Compound, 1);
            comps[0] = .{ .simples = amp };
            var sp: u32 = 0;
            for (par.*) |c| sp = @max(sp, c.spec);
            const cxs = try p.a().alloc(sel.Complex, 1);
            cxs[0] = .{ .compounds = comps, .combs = &.{}, .spec = sp };
            const l = try p.a().create(sel.List);
            l.* = cxs;
            // Declarations apply to `&`; nested rules inside keep nesting under `par`.
            try p.styleBlockWith(i, end, l, ctx);
            return;
        }
        try p.rules(i, end, ctx);
    }

    fn styleBlockWith(p: *Parser, i: usize, end: usize, list: *const sel.List, ctx: Ctx) Error!void {
        var cc = ctx;
        cc.parent = ctx.parent;
        // Declarations go to `list` (= `&`); nested rules nest under the original parent.
        var decls: std.ArrayList(Decl) = .empty;
        var j = i;
        while (j < end) {
            const t = p.toks[j];
            if (t.kind == .whitespace or t.kind == .semicolon) {
                j += 1;
                continue;
            }
            if (t.kind == .at_keyword) {
                const e = p.atEnd(j, end);
                _ = try p.atRule(j, e, cc);
                j = e;
                continue;
            }
            var k = j;
            var brace = false;
            while (k < end) {
                const kind = p.toks[k].kind;
                if (kind == .semicolon) break;
                if (kind == .lbrace) {
                    brace = true;
                    break;
                }
                k = p.skipComp(k);
            }
            if (brace) {
                const e = p.blockEnd(k);
                _ = try p.qualified(j, e, cc);
                j = e;
                continue;
            }
            try p.declaration(p.toks[j..@min(k, end)], &decls);
            j = k + 1;
        }
        if (decls.items.len > 0) {
            try p.s.rules.append(p.a(), .{ .sel = list, .decls = decls.items, .layer = ctx.layer, .media = ctx.media, .order = @intCast(p.s.rules.items.len), .at = if (i < p.toks.len) p.toks[i].at else 0 });
        }
    }
};

fn dotted(a: std.mem.Allocator, t: []const Token) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (values.trim(t)) |x| switch (x.kind) {
        .ident => try out.appendSlice(a, x.text),
        .delim => try out.appendSlice(a, x.text),
        else => {},
    };
    return out.items;
}

fn vendorValue(v: []const Token) bool {
    for (v) |x| if ((x.kind == .ident or x.kind == .function) and x.text.len > 1 and x.text[0] == '-' and x.text[1] != '-') {
        for ([_][]const u8{ "-webkit-", "-moz-", "-ms-", "-o-" }) |pre| if (std.ascii.startsWithIgnoreCase(x.text, pre)) return true;
    };
    return false;
}

/// Whether a declaration value parses at all for its property (with a default context).
fn parsesAtAll(a: std.mem.Allocator, target: props.Target, v: []const Token) bool {
    return switch (target) {
        .long => |p| props.parseLong(a, p, v, .{}) != null,
        .short => |s| props.parseShort(a, s, v, .{}) != null,
        else => true,
    };
}

var supports_arena_buf: [16 * 1024]u8 = undefined;

fn supportedDecl(name: []const u8, v: []const Token) bool {
    var fba = std.heap.FixedBufferAllocator.init(&supports_arena_buf);
    const a = fba.allocator();
    const low = std.ascii.allocLowerString(a, name) catch return false;
    const target = props.lookup(low);
    switch (target) {
        .unknown, .vendor => return false,
        .custom => return true,
        else => {},
    }
    // A color function the engine does not evaluate yet answers false, so a sheet's
    // fallback branch is used (Tailwind's `@supports (color: color-mix(...))`).
    for (v) |t| if (t.kind == .function and values.laterColorFn(t.text)) return false;
    if (values.hasVar(v)) return true;
    return switch (target) {
        .long => |p| props.support(p) != .later and props.support(p) != .ignored and props.parseLong(a, p, v, .{}) != null,
        .short => |s| props.parseShort(a, s, v, .{}) != null,
        else => false,
    };
}

fn supportedSel(t: []const Token) bool {
    var fba = std.heap.FixedBufferAllocator.init(&supports_arena_buf);
    var why: []const u8 = "";
    _ = sel.parse(fba.allocator(), t, null, &why) catch return false;
    return true;
}

/// Layer ranks: a depth-first walk of the layer tree, sub-layers before their parent's
/// own rules, siblings in first-seen order.
fn rankLayers(s: *Sheet) Error!void {
    const n = s.layers.items.len;
    try s.layer_rank.resize(s.a(), n);
    var next: u16 = 0;
    const Walk = struct {
        fn go(sh: *Sheet, prefix: []const u8, nx: *u16) void {
            for (sh.layers.items, 0..) |l, k| {
                const parent = if (std.mem.lastIndexOfScalar(u8, l, '.')) |d| l[0..d] else "";
                if (!std.mem.eql(u8, parent, prefix)) continue;
                go(sh, l, nx);
                sh.layer_rank.items[k] = nx.*;
                nx.* += 1;
            }
        }
    };
    Walk.go(s, "", &next);
}

fn addEntry(s: *Sheet, map: *std.StringHashMapUnmanaged(std.ArrayList(Entry)), key: []const u8, e: Entry) Error!void {
    const g = try map.getOrPut(s.a(), key);
    if (!g.found_existing) g.value_ptr.* = .empty;
    try g.value_ptr.append(s.a(), e);
}

fn noteSimples(s: *Sheet, cx: sel.Complex) Error!void {
    for (cx.compounds, 0..) |cp, k| {
        const subject = k == cx.compounds.len - 1;
        for (cp.simples) |x| switch (x) {
            .class => |c| try s.classes.put(s.a(), c, {}),
            .attr => |at| try s.attrs.put(s.a(), at.name, {}),
            .first_child, .last_child, .only_child, .empty => s.positional = true,
            .nth => {
                s.positional = true;
                s.sibling = true;
            },
            .state => |st| if (!subject or !st.sampled()) {
                s.other_states = true;
                if (!subject and st == .hover) s.other_hover = true;
            },
            .has => s.has = true,
            .is, .where, .not => |l| for (l.*) |ic| {
                try noteSimples(s, ic);
                if (!subject and ic.compounds.len > 0) {
                    // A state inside an ancestor's `:is()` is another element's state.
                    for (ic.compounds) |icp| for (icp.simples) |y| if (y == .state) {
                        s.other_states = true;
                        if (y.state == .hover) s.other_hover = true;
                    };
                }
            },
            else => {},
        };
        if (k > 0 and (cx.combs[k - 1] == .next or cx.combs[k - 1] == .subsequent)) {
            s.positional = true;
            s.sibling = true;
        }
    }
    var ns: std.ArrayList([]const u8) = .empty;
    try sel.nonSubjectClasses(cx, &ns, s.a());
    for (ns.items) |c| try s.nonsubject_classes.put(s.a(), c, {});
}

/// Parse `src` (named `name` in check lines). The sheet owns its memory.
pub fn parse(gpa: std.mem.Allocator, name: []const u8, src: []const u8) Error!*Sheet {
    const s = try gpa.create(Sheet);
    s.* = .{ .arena = .init(gpa), .name = name, .src = src };
    const a = s.a();
    s.name = try a.dupe(u8, name);
    s.src = try a.dupe(u8, src);
    try s.media.append(a, &.{});
    const toks = try tok.tokenize(a, s.src);
    var p = Parser{ .s = s, .toks = toks };
    try p.rules(0, toks.len, .{});
    try rankLayers(s);
    for (s.rules.items, 0..) |r, ri| {
        var rule_has = false;
        for (r.sel.*, 0..) |cx, ci| {
            const e = Entry{ .rule = @intCast(ri), .cx = @intCast(ci) };
            switch (sel.keyOf(cx)) {
                .id => |x| try addEntry(s, &s.by_id, x, e),
                .class => |x| try addEntry(s, &s.by_class, x, e),
                .tag => |x| try addEntry(s, &s.by_tag, x, e),
                .any => try s.any.append(a, e),
            }
            const had = s.has;
            s.has = false;
            try noteSimples(s, cx);
            if (s.has) rule_has = true;
            s.has = had or s.has;
        }
        if (rule_has) s.check(r.at, "unsupported: :has() matches nothing before M4 (docs/gpu/styling-css.md)", .{});
    }
    return s;
}

/// Parse an inline declaration list (`style="..."`), as declarations of no rule.
pub fn parseInline(a: std.mem.Allocator, name: []const u8, src: []const u8, checks: *std.ArrayList(u8)) Error![]const Decl {
    var s = Sheet{ .arena = .init(a), .name = name, .src = src };
    // The decls live in `a` (the caller's arena), not in `s.arena`.
    defer s.arena.deinit();
    const toks = try tok.tokenize(a, src);
    var p = InlineParser{ .a = a, .s = &s, .toks = toks };
    var out: std.ArrayList(Decl) = .empty;
    var i: usize = 0;
    while (i < toks.len) {
        var k = i;
        while (k < toks.len and toks[k].kind != .semicolon) k = p.skip(k);
        try p.decl(toks[i..@min(k, toks.len)], &out);
        i = k + 1;
    }
    try checks.appendSlice(a, s.checks.items);
    return out.items;
}

const InlineParser = struct {
    a: std.mem.Allocator,
    s: *Sheet,
    toks: []const Token,

    fn skip(p: *InlineParser, i: usize) usize {
        const t = p.toks[i];
        return switch (t.kind) {
            .function, .lparen => values.closeOf(p.toks, i),
            else => i + 1,
        };
    }

    fn decl(p: *InlineParser, d: []const Token, out: *std.ArrayList(Decl)) Error!void {
        // Same as a sheet declaration, but the strings live in `p.a`.
        var tmp: std.ArrayList(Decl) = .empty;
        var pp = Parser{ .s = p.s, .toks = p.toks };
        try pp.declaration(d, &tmp);
        for (tmp.items) |x| {
            var y = x;
            y.name = try p.a.dupe(u8, x.name);
            try out.append(p.a, y);
        }
    }
};

const tt = std.testing;

test "sheet: rules, nesting, layers, media, supports, recovery, @property" {
    const src =
        \\@layer theme, base, utilities;
        \\.a { color: red; colr: blue; padding: 4px }
        \\row:frobnicate { color: red }
        \\@layer utilities { .p-4 { padding: calc(var(--spacing) * 4) } }
        \\@layer base { row { gap: 2px } }
        \\.card { color: blue; &:hover { color: green } > label { color: gray } @media (width >= 40rem) { padding: 8px } }
        \\@supports (color: color-mix(in lab, red, red)) { .mix { color: red } }
        \\@supports (display: flex) and (not (display: frob)) { .ok { display: flex } }
        \\@property --tw-shadow { syntax: "*"; inherits: false; initial-value: 0 0 #0000; }
        \\@media (prefers-color-scheme: dark) { @media (hover: hover) { .d:hover { color: white } } }
        \\@keyframes spin { to { transform: rotate(360deg) } }
        \\.w-1\/2 { width: 50% !important }
        \\@frob x;
    ;
    const s = try parse(tt.allocator, "t.css", src);
    defer {
        s.deinit();
        tt.allocator.destroy(s);
    }
    try tt.expect(std.mem.indexOf(u8, s.checks.items, "t.css:2:18: unknown property \"colr: blue\"") != null);
    try tt.expect(std.mem.indexOf(u8, s.checks.items, "bad selector \"row:frobnicate\"") != null);
    try tt.expect(std.mem.indexOf(u8, s.checks.items, "@frob") != null);
    // Layers: theme < base < utilities < unlayered.
    try tt.expectEqual(@as(usize, 3), s.layers.items.len);
    try tt.expectEqual(@as(u16, 2), s.layer_rank.items[2]);
    var by: std.ArrayList(u8) = .empty;
    defer by.deinit(tt.allocator);
    // Rules: .a, .p-4, row, .card, .card:hover, .card > label, .card@media, .mix (CSS M2:
    // color-mix() is supported), .ok, .d:hover, .w-1/2.
    try tt.expectEqual(@as(usize, 11), s.rules.items.len);
    try tt.expect(s.by_class.get("w-1/2") != null);
    try tt.expect(s.rules.items[10].decls[0].important);
    try tt.expect(s.by_class.get("mix") != null);
    try tt.expect(s.by_class.get("ok") != null);
    try tt.expectEqual(@as(usize, 1), s.registered.items.len);
    try tt.expect(!s.registered.items[0].inherits);
    // The nested media rule: media index > 0, two-level media stack for `.d:hover`.
    try tt.expect(s.rules.items[6].media != 0);
    try tt.expectEqual(@as(usize, 2), s.media.items[s.rules.items[9].media].len);
    try tt.expect(s.nonsubject_classes.get("card") != null);
}
