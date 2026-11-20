//! The cascade (docs/gpu/styling-css.md 4.3, 4.4; CSS M1): for one element, the rules
//! of every sheet that match it (bucket candidates, right-to-left matching, media
//! conditions), plus its inline declarations, sorted by origin and importance, layer,
//! specificity and order; custom properties first (with `@property` initial values and
//! `inherits: false`), then `font-size` (for `em`), then every other longhand,
//! substituting `var()`; a value invalid at computed-value time is `unset`.
//!
//! The result (`Computed`) is the CSS model of the element: one winner per longhand
//! that some declaration set, each with the precedence rank the host needs to put it
//! among the typed props (the inline origin, in attribute order), its custom
//! properties and its font size. Inherited longhands not set on the element are not
//! copied: the host inherits through its own walk (colors and fonts), and reads them
//! from the parent's `Computed` when it needs them (`inherited`).
const std = @import("std");
const tok = @import("tokenizer.zig");
const sel = @import("selector.zig");
const values = @import("values.zig");
const props = @import("properties.zig");
const sheet_mod = @import("sheet.zig");
const Token = tok.Token;
const Sheet = sheet_mod.Sheet;
const Decl = sheet_mod.Decl;
const Prop = props.Prop;
const PV = props.PV;

pub const Origin = enum(u2) { ua, author };

pub const SheetIn = struct {
    sheet: *const Sheet,
    origin: Origin,
    /// One bool per media condition of the sheet (index 0: always true).
    media_ok: []const bool,
    /// The sheet's index among the window's sheets (later wins at equal specificity).
    index: u8,
};

/// An inline declaration and its position among the node's inline items (typed props
/// and inline CSS, statics first, then holes, in attribute order).
pub const InlineDecl = struct { decl: *const Decl, pos: u16 };

/// The rank of a winner among the inline origin: sheet normal declarations are 0,
/// an inline declaration at position p is p + 1, `!important` ones are `IMPORTANT`.
pub const IMPORTANT: u32 = 0xffff_ffff;

pub const Winner = struct {
    prop: Prop,
    /// null: `initial`/`unset` (or invalid at computed-value time).
    pv: ?PV,
    rank: u32,
    /// The declaration (for diagnostics), null for `inherit` copies.
    decl: ?*const Decl,
    /// The sheet it came from (null: inline).
    sheet: ?*const Sheet,
};

/// Custom properties: a flat map, shared with the parent while the node sets none.
pub const Vars = struct {
    map: std.StringHashMapUnmanaged([]const Token) = .empty,

    pub fn get(v: *const Vars, name: []const u8) ?[]const Token {
        return v.map.get(name);
    }
};

pub const Computed = struct {
    winners: []const Winner,
    vars: *const Vars,
    /// The element's font size in px (for `em` of its children).
    font_px: f64,
    /// The root element's font size (`rem` of this element's children).
    rem_px: f64 = 16,
    parent: ?*const Computed,
    /// A viewport unit was used.
    viewport: bool = false,
    /// What matching consulted (for sampling and invalidation).
    deps: sel.Deps = .{},
    /// Rules matched (from sheets other than UA ones).
    author_matched: u32 = 0,

    pub fn get(c: *const Computed, p: Prop) ?*const Winner {
        for (c.winners) |*w| if (w.prop == p) return w;
        return null;
    }

    /// An inherited longhand: this element's winner, else its nearest ancestor's.
    pub fn inherited(c: *const Computed, p: Prop) ?*const Winner {
        var at: ?*const Computed = c;
        while (at) |x| : (at = x.parent) if (x.get(p)) |w| return w;
        return null;
    }
};

pub const Diag = struct {
    ctx: *anyopaque,
    /// A declaration was invalid at computed-value time (var() missing, bad value).
    invalid: *const fn (*anyopaque, *const Decl, ?*const Sheet) void,
};

const Cand = struct { decl: *const Decl, key: u128, rank: u32, sheet: ?*const Sheet };

fn keyOf(level: u128, layer: u128, spec_: u128, sheet: u128, order: u128, di: u128) u128 {
    return (level << 100) | (layer << 84) | (spec_ << 54) | (sheet << 46) | (order << 16) | di;
}

pub fn Cascade(comptime E: type) type {
    return struct {
        const C = @This();
        const M = sel.Matcher(E);

        a: std.mem.Allocator,
        e: *const E,
        /// Scratch (reused across elements).
        cands: std.ArrayList(Cand) = .empty,
        seen_rules: std.AutoHashMapUnmanaged(u64, u32) = .empty,
        /// Rule-match tests run (for the timing lines).
        tests: u64 = 0,

        pub fn init(a: std.mem.Allocator, e: *const E) C {
            return .{ .a = a, .e = e };
        }

        pub fn deinit(c: *C) void {
            c.cands.deinit(c.a);
            c.seen_rules.deinit(c.a);
        }

        fn tryEntry(c: *C, m: *M, si: usize, s: SheetIn, en: sheet_mod.Entry, h: u32) !void {
            const r = s.sheet.rules.items[en.rule];
            if (!s.media_ok[r.media]) return;
            c.tests += 1;
            const cx = r.sel.*[en.cx];
            if (!m.matchesComplex(cx, h)) return;
            const key = @as(u64, si) << 32 | en.rule;
            const g = try c.seen_rules.getOrPut(c.a, key);
            if (g.found_existing) {
                g.value_ptr.* = @max(g.value_ptr.*, cx.spec);
            } else g.value_ptr.* = cx.spec;
        }

        /// The matched rules of `h` into `cands` (sheet declarations), and the deps.
        pub fn match(c: *C, h: u32, sheets: []const SheetIn, deps: *sel.Deps, author: *u32) !void {
            c.seen_rules.clearRetainingCapacity();
            var m = M{ .e = c.e };
            const e = c.e;
            for (sheets, 0..) |s, si| {
                const sh = s.sheet;
                if (e.idOf(h)) |id| if (sh.by_id.get(id)) |l| for (l.items) |en| try c.tryEntry(&m, si, s, en, h);
                if (sh.by_class.count() > 0) {
                    var it = e.classes(h);
                    while (it.next()) |cl| if (sh.by_class.get(cl)) |l| for (l.items) |en| try c.tryEntry(&m, si, s, en, h);
                }
                for (e.typeNames(h)) |tn| if (sh.by_tag.get(tn)) |l| for (l.items) |en| try c.tryEntry(&m, si, s, en, h);
                for (sh.any.items) |en| try c.tryEntry(&m, si, s, en, h);
            }
            deps.merge(m.deps);
            var it = c.seen_rules.iterator();
            while (it.next()) |kv| {
                const si: usize = @intCast(kv.key_ptr.* >> 32);
                const ri: u32 = @truncate(kv.key_ptr.*);
                const s = sheets[si];
                const r = &s.sheet.rules.items[ri];
                if (s.origin == .author) author.* += 1;
                const rank = s.sheet.rank(r.*);
                for (r.decls, 0..) |*d, di| {
                    // Levels: UA 0, author 1, inline 2, author !important 4 (layers
                    // reversed), inline !important 5, UA !important 6.
                    const level: u128 = if (!d.important) (if (s.origin == .ua) 0 else 1) else if (s.origin == .ua) 6 else 4;
                    const layer: u128 = if (d.important) 0xffff - @as(u128, rank) else rank;
                    try c.cands.append(c.a, .{ .decl = d, .key = keyOf(level, layer, kv.value_ptr.*, s.index, r.order, di), .rank = if (d.important) IMPORTANT else 0, .sheet = s.sheet });
                }
            }
        }

        /// The computed style of `h`: `sheets` matched (call `match` first is not needed:
        /// `compute` does it), `inl` its inline CSS, `parent` the parent's computed style
        /// (null at a window), `base` the root vars (theme roles) for a window.
        pub fn compute(c: *C, out_a: std.mem.Allocator, h: u32, sheets: []const SheetIn, inl: []const InlineDecl, parent: ?*const Computed, root_vars: ?*const Vars, registered: []const sheet_mod.Registered, ctx0: values.Ctx, diag: ?Diag) !*Computed {
            c.cands.clearRetainingCapacity();
            var deps: sel.Deps = .{};
            var author: u32 = 0;
            try c.match(h, sheets, &deps, &author);
            for (inl) |x| {
                // Element-attached (Cascade 5): inline beats author rules of the same
                // importance, before layers; inline !important beats sheet !important.
                const level: u128 = if (x.decl.important) 5 else 2;
                try c.cands.append(c.a, .{ .decl = x.decl, .key = keyOf(level, 0, 0, 0, x.pos, 0), .rank = if (x.decl.important) IMPORTANT else @as(u32, x.pos) + 1, .sheet = null });
            }
            std.mem.sort(Cand, c.cands.items, {}, struct {
                fn lt(_: void, x: Cand, y: Cand) bool {
                    return x.key < y.key;
                }
            }.lt);
            const res = try out_a.create(Computed);
            res.* = .{ .winners = &.{}, .vars = undefined, .font_px = ctx0.em, .parent = parent, .deps = deps, .author_matched = author };

            // 1. Custom properties.
            const pvars: *const Vars = if (parent) |p| p.vars else (root_vars orelse &empty_vars);
            var sets_custom = false;
            for (c.cands.items) |cd| if (cd.decl.target == .custom) {
                sets_custom = true;
                break;
            };
            var drop_noninherit = false;
            if (parent != null) for (registered) |r| if (!r.inherits and pvars.map.get(r.name) != null) {
                drop_noninherit = true;
                break;
            };
            if (parent == null and root_vars != null) {
                res.vars = root_vars.?;
            } else res.vars = pvars;
            if (sets_custom or drop_noninherit) {
                const v = try out_a.create(Vars);
                v.* = .{};
                var it = pvars.map.iterator();
                while (it.next()) |kv| {
                    var inherit = true;
                    for (registered) |r| if (!r.inherits and std.mem.eql(u8, r.name, kv.key_ptr.*)) {
                        inherit = false;
                    };
                    if (inherit) try v.map.put(out_a, kv.key_ptr.*, kv.value_ptr.*);
                }
                // Raw values, last wins.
                var raw: std.StringArrayHashMapUnmanaged(*const Decl) = .empty;
                defer raw.deinit(c.a);
                for (c.cands.items) |cd| if (cd.decl.target == .custom) try raw.put(c.a, cd.decl.name, cd.decl);
                // Substitute var() inside custom values (computed values), cycles invalid.
                var r_it = raw.iterator();
                while (r_it.next()) |kv| {
                    const val = try resolveCustom(c.a, out_a, kv.key_ptr.*, &raw, v, pvars, registered, 0);
                    if (val) |x| try v.map.put(out_a, kv.key_ptr.*, x) else _ = v.map.remove(kv.key_ptr.*);
                }
                res.vars = v;
            }
            const look = VarLook{ .v = res.vars, .reg = registered };
            const lookup = values.Lookup{ .ctx = &look, .get = VarLook.get };

            // 2. font-size (em of the element), from the last `font-size` or `font`.
            const parent_px = if (parent) |p| p.font_px else ctx0.em;
            var ctx = ctx0;
            ctx.em = parent_px;
            if (parent) |p| ctx.rem = p.rem_px;
            var viewport = false;
            ctx.used_viewport = &viewport;
            res.font_px = parent_px;

            var winners: std.ArrayList(Winner) = .empty;
            const set = struct {
                fn f(ws: *std.ArrayList(Winner), al: std.mem.Allocator, w: Winner) !void {
                    for (ws.items) |*x| if (x.prop == w.prop) {
                        x.* = w;
                        return;
                    };
                    try ws.append(al, w);
                }
            }.f;
            // Two passes: font-size first (`em` depends on it), then the rest.
            for ([_]bool{ true, false }) |font_pass| {
                for (c.cands.items) |cd| {
                    const d = cd.decl;
                    const is_font = switch (d.target) {
                        .long => |p| p == .font_size,
                        .short => |s| s == .font,
                        else => false,
                    };
                    if (is_font != font_pass) continue;
                    if (d.target == .custom) continue;
                    const subst = values.substitute(out_a, d.value, lookup, 0) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        error.Invalid => {
                            if (diag) |dg| dg.invalid(dg.ctx, d, cd.sheet);
                            try c.unset(&winners, out_a, d, cd, parent, set);
                            continue;
                        },
                    };
                    if (props.wide(subst)) |wk| {
                        try c.wideKw(&winners, out_a, d, cd, wk, parent, set);
                        continue;
                    }
                    switch (d.target) {
                        .long => |p| {
                            const v = props.parseLong(out_a, p, subst, ctx) orelse {
                                // Invalid at computed-value time (after var()): `unset`.
                                if (diag) |dg| dg.invalid(dg.ctx, d, cd.sheet);
                                try c.unset(&winners, out_a, d, cd, parent, set);
                                continue;
                            };
                            try set(&winners, out_a, .{ .prop = p, .pv = v, .rank = cd.rank, .decl = d, .sheet = cd.sheet });
                        },
                        .short => |s| {
                            const lv = props.parseShort(out_a, s, subst, ctx) orelse {
                                if (diag) |dg| dg.invalid(dg.ctx, d, cd.sheet);
                                try c.unset(&winners, out_a, d, cd, parent, set);
                                continue;
                            };
                            for (lv) |x| try set(&winners, out_a, .{ .prop = x[0], .pv = x[1], .rank = cd.rank, .decl = d, .sheet = cd.sheet });
                        },
                        else => {},
                    }
                }
                if (font_pass) {
                    for (winners.items) |w| if (w.prop == .font_size) if (w.pv) |v| if (v == .lp) {
                        res.font_px = v.lp.px;
                    };
                    ctx.em = res.font_px;
                    // The root's font size is `rem` for everything under it.
                    res.rem_px = if (parent) |p| p.rem_px else res.font_px;
                }
            }
            std.mem.sort(Winner, winners.items, {}, struct {
                fn lt(_: void, x: Winner, y: Winner) bool {
                    return @intFromEnum(x.prop) < @intFromEnum(y.prop);
                }
            }.lt);
            res.winners = winners.items;
            res.viewport = viewport;
            return res;
        }

        fn unset(c: *C, ws: *std.ArrayList(Winner), al: std.mem.Allocator, d: *const Decl, cd: Cand, parent: ?*const Computed, set: anytype) !void {
            _ = c;
            const lh: []const Prop = switch (d.target) {
                .long => |p| &.{p},
                .short => |s| props.shortLonghands(s),
                else => &.{},
            };
            for (lh) |p| {
                if (props.inherited(p)) {
                    if (parent) |par| if (par.inherited(p)) |w| {
                        try set(ws, al, .{ .prop = p, .pv = w.pv, .rank = cd.rank, .decl = d, .sheet = cd.sheet });
                        continue;
                    };
                }
                try set(ws, al, .{ .prop = p, .pv = null, .rank = cd.rank, .decl = d, .sheet = cd.sheet });
            }
        }

        fn wideKw(c: *C, ws: *std.ArrayList(Winner), al: std.mem.Allocator, d: *const Decl, cd: Cand, wk: props.Wide, parent: ?*const Computed, set: anytype) !void {
            const lh: []const Prop = switch (d.target) {
                .long => |p| &.{p},
                .short => |s| props.shortLonghands(s),
                else => &.{},
            };
            for (lh) |p| {
                const inherit = wk == .inherit or ((wk == .unset or wk == .revert or wk == .revert_layer) and props.inherited(p));
                if (inherit) {
                    const w = if (parent) |par| par.inherited(p) else null;
                    try set(ws, al, .{ .prop = p, .pv = if (w) |x| x.pv else null, .rank = cd.rank, .decl = d, .sheet = cd.sheet });
                } else try set(ws, al, .{ .prop = p, .pv = null, .rank = cd.rank, .decl = d, .sheet = cd.sheet });
            }
            _ = c;
        }
    };
}

var empty_vars = Vars{};

const VarLook = struct {
    v: *const Vars,
    reg: []const sheet_mod.Registered,

    fn get(p: *const anyopaque, name: []const u8) ?[]const Token {
        const s: *const VarLook = @ptrCast(@alignCast(p));
        if (s.v.get(name)) |x| return x;
        for (s.reg) |r| if (std.mem.eql(u8, r.name, name)) return r.initial;
        return null;
    }
};

/// The computed value of custom property `name` (its own `var()`s substituted). A
/// cycle or a missing reference without fallback makes it the guaranteed-invalid value
/// (null: the property is unset).
fn resolveCustom(scratch: std.mem.Allocator, out_a: std.mem.Allocator, name: []const u8, raw: *std.StringArrayHashMapUnmanaged(*const Decl), into: *Vars, pvars: *const Vars, reg: []const sheet_mod.Registered, depth: u8) !?[]const Token {
    _ = scratch;
    if (depth > 32) return null;
    const d = raw.get(name) orelse return into.get(name);
    const val = d.value;
    if (props.wide(val)) |wk| {
        return switch (wk) {
            .inherit, .unset, .revert, .revert_layer => pvars.get(name),
            .initial => blk: {
                for (reg) |r| if (std.mem.eql(u8, r.name, name)) break :blk r.initial;
                break :blk null;
            },
        };
    }
    if (!values.hasVar(val)) return val;
    // Resolve the references first (they may be set on this element too).
    const Ctx = struct {
        raw: *std.StringArrayHashMapUnmanaged(*const Decl),
        into: *Vars,
        pvars: *const Vars,
        reg: []const sheet_mod.Registered,
        a: std.mem.Allocator,
        depth: u8,
        self: []const u8,
        fn get(p: *const anyopaque, n: []const u8) ?[]const Token {
            const s: *const @This() = @ptrCast(@alignCast(p));
            if (std.mem.eql(u8, n, s.self)) return null; // a direct cycle
            if (s.raw.get(n) != null) {
                const r = resolveCustom(s.a, s.a, n, s.raw, s.into, s.pvars, s.reg, s.depth + 1) catch return null;
                return r;
            }
            if (s.into.get(n)) |x| return x;
            for (s.reg) |r| if (std.mem.eql(u8, r.name, n)) return r.initial;
            return null;
        }
    };
    var cx = Ctx{ .raw = raw, .into = into, .pvars = pvars, .reg = reg, .a = out_a, .depth = depth, .self = name };
    const r = values.substitute(out_a, val, .{ .ctx = &cx, .get = Ctx.get }, 0) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Invalid => return null,
    };
    return r;
}

// ------------------------------------------------------------ tests

const tt = std.testing;
const FT = sel.FixtureTree;

/// The fixture tree with the adapter calls the cascade needs.
pub const FixtureE = struct {
    f: FT,
    pub fn parentOf(x: *const FixtureE, h: u32) ?u32 {
        return x.f.parentOf(h);
    }
    pub fn prevOf(x: *const FixtureE, h: u32) ?u32 {
        return x.f.prevOf(h);
    }
    pub fn nextOf(x: *const FixtureE, h: u32) ?u32 {
        return x.f.nextOf(h);
    }
    pub fn isEmpty(x: *const FixtureE, h: u32) bool {
        return x.f.isEmpty(h);
    }
    pub fn isRoot(x: *const FixtureE, h: u32) bool {
        return x.f.isRoot(h);
    }
    pub fn hasType(x: *const FixtureE, h: u32, t: []const u8) bool {
        return x.f.hasType(h, t);
    }
    pub fn idOf(x: *const FixtureE, h: u32) ?[]const u8 {
        return x.f.idOf(h);
    }
    pub fn hasClass(x: *const FixtureE, h: u32, c: []const u8) bool {
        return x.f.hasClass(h, c);
    }
    pub fn attrOf(x: *const FixtureE, h: u32, n: []const u8) ?[]const u8 {
        return x.f.attrOf(h, n);
    }
    pub fn state(x: *const FixtureE, h: u32, s: sel.State) bool {
        return x.f.state(h, s);
    }
    pub fn classes(x: *const FixtureE, h: u32) std.mem.TokenIterator(u8, .scalar) {
        return std.mem.tokenizeScalar(u8, x.f.classes[h], ' ');
    }
    pub fn typeNames(x: *const FixtureE, h: u32) []const []const u8 {
        return x.f.tags[h .. h + 1];
    }
};

test "cascade: specificity, order, layers, important, inline, var, inherit" {
    var arena = std.heap.ArenaAllocator.init(tt.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const src =
        \\@layer base, utilities;
        \\@layer utilities { .p { padding: 2px; color: green !important } }
        \\@layer base { .p { padding: 9px; color: red !important } }
        \\row { padding: 1px; --gap: 3px; --twice: calc(var(--gap) * 2) }
        \\.todo { gap: var(--twice); margin: var(--nope) }
        \\row.todo { padding: 5px }
        \\.todo { padding: 6px }
        \\label { font-size: 20px; padding: 0.5em; color: inherit; --tw: 1px }
        \\:root { color: blue; font-size: 10px }
        \\.x { opacity: var(--tw-o) }
        \\@property --tw-o { syntax: "*"; inherits: false; initial-value: 0.25 }
        \\@media (width >= 4000px) { label { color: yellow } }
    ;
    const s = try sheet_mod.parse(tt.allocator, "c.css", src);
    defer {
        s.deinit();
        tt.allocator.destroy(s);
    }
    const ok = try a.alloc(bool, s.media.items.len);
    for (ok, 0..) |*o, k| {
        var u = @import("media.zig").Uses{};
        o.* = s.mediaHolds(.{ .sel = undefined, .decls = &.{}, .layer = 0, .media = @intCast(k), .order = 0, .at = 0 }, .{ .width = 800 }, &u);
    }
    const fe = FixtureE{ .f = .{
        .tags = &.{ "window", "row", "label", "row" },
        .ids = &.{ "", "", "", "" },
        .classes = &.{ "", "todo p", "x", "" },
        .parents = &.{ -1, 0, 1, 0 },
    } };
    var cas = Cascade(FixtureE).init(a, &fe);
    const ins = [_]SheetIn{.{ .sheet = s, .origin = .author, .media_ok = ok, .index = 0 }};
    const root = try cas.compute(a, 0, &ins, &.{}, null, null, s.registered.items, .{}, null);
    try tt.expectEqual(@as(f64, 10), root.font_px);
    const row = try cas.compute(a, 1, &ins, &.{}, root, null, s.registered.items, .{}, null);
    // Unlayered `.todo { padding: 6px }` beats layered rules and `row.todo` (order).
    // ... `row.todo` (0,1,1) beats `.todo` (0,1,0): 5px.
    try tt.expectEqual(@as(f64, 5), row.get(.padding_top).?.pv.?.lp.px);
    // !important: layers reversed: base beats utilities.
    try tt.expectEqual([4]u8{ 255, 0, 0, 255 }, row.get(.color).?.pv.?.color.rgba);
    try tt.expectEqual(cascadeRankImportant(), row.get(.color).?.rank);
    try tt.expectEqual(@as(f64, 6), row.get(.row_gap).?.pv.?.lp.px);
    // margin: var(--nope) is invalid at computed time: unset.
    try tt.expect(row.get(.margin_top).?.pv == null);
    // Inline: beats the sheet; position p ranks p + 1.
    var inl_checks: std.ArrayList(u8) = .empty;
    const inl = try sheet_mod.parseInline(a, "style", "padding: 7px; gap: calc(var(--gap) + 1px)", &inl_checks);
    const ind = [_]InlineDecl{ .{ .decl = &inl[0], .pos = 3 }, .{ .decl = &inl[1], .pos = 3 } };
    const row2 = try cas.compute(a, 1, &ins, &ind, root, null, s.registered.items, .{}, null);
    try tt.expectEqual(@as(f64, 7), row2.get(.padding_top).?.pv.?.lp.px);
    try tt.expectEqual(@as(u32, 4), row2.get(.padding_top).?.rank);
    try tt.expectEqual(@as(f64, 4), row2.get(.column_gap).?.pv.?.lp.px);
    // em: the label's own font size; inherit: the nearest ancestor's color (the row's).
    const label = try cas.compute(a, 2, &ins, &.{}, row, null, s.registered.items, .{}, null);
    try tt.expectEqual(@as(f64, 10), label.get(.padding_top).?.pv.?.lp.px);
    try tt.expectEqual([4]u8{ 255, 0, 0, 255 }, label.get(.color).?.pv.?.color.rgba);
    // @property initial value for an unset registered property.
    try tt.expectEqual(@as(f64, 0.25), label.get(.opacity).?.pv.?.num);
    try tt.expect(label.vars.get("--tw") != null and label.vars.get("--gap") != null);
}

fn cascadeRankImportant() u32 {
    return IMPORTANT;
}
