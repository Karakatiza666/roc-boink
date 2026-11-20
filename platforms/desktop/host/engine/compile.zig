//! Template compiler of the desktop engine (docs/gpu/DESIGN.md 6.10, phase 7). Forked
//! from platforms/shpadoinkle/host/compile.zig: the same op codes, slots, holes, handler
//! grouping and modes, but the output is **node prototypes** for a retained tree
//! instead of an HTML string with node paths.
//!
//! - Every node of a template is a prototype, numbered in pre-order. A node's ref is
//!   its prototype index, so a block's nodes are `base + 0 .. base + protos.len`.
//! - Kinds: an element (its tag, its attributes in op order), static text, a text
//!   hole (a text node whose text is a cell), an anchor (a slot: `each`, `show`,
//!   `switch`, `keyed`; its children go before it) and a subscription (zero size;
//!   kind `"task"` is a task node). Subscriptions are nodes here, so task nodes have
//!   a place in document order (`TestHost.tasks`).
//! - Attributes stay in op order with their kind (static, or a hole kind), so the
//!   canonical dump prints them as `View.open_tag` does. A hole knows its attribute
//!   index. No style group: each style hole is its own attribute.
//! - Static texts are not joined and the children of an HTML void tag are kept: the
//!   tree is not parsed HTML, and `View.render` prints both that way.
//! - A template always has at least one top-level node (an empty one gets an anchor).

const std = @import("std");
const Allocator = std.mem.Allocator;

// Op codes, as in Template.roc.
pub const EL: u8 = 1;
pub const TEXT: u8 = 2;
pub const TEXT_OF: u8 = 3;
pub const EACH: u8 = 4;
pub const SHOW: u8 = 5;
pub const SWITCH: u8 = 6;
pub const KEYED: u8 = 7;
pub const SUB: u8 = 8;
pub const EACH_SEL: u8 = 9;
pub const STATIC: u8 = 10;
pub const ATTR: u8 = 11;
pub const PROP: u8 = 12;
pub const BOOL: u8 = 13;
pub const STYLE: u8 = 14;
/// An item action outside its list (`remove_if`, `on_list`, `on_select` outside an
/// `each`/`each_sel`, from `Template.lower_checked`): `a` the event, `b` the function. It does nothing; the compiler
/// tells `misplaced` (set by the host) one time per op, in every build.
pub const MISPLACED: u8 = 15;

/// Called for each MISPLACED op: the event and the function name.
pub var misplaced: ?*const fn (event: []const u8, what: []const u8) void = null;
pub const ON: u8 = 20;
pub const ON_UP: u8 = 21;
pub const ON_AT: u8 = 22;
pub const ON_SELECT: u8 = 23;
pub const ON_SHAPE: u8 = 24;

// Hole kinds and slot kinds (as the block host).
pub const HOLE_TEXT: u8 = 0;
pub const HOLE_ATTR: u8 = 1;
pub const HOLE_PROP: u8 = 2;
pub const HOLE_BOOL: u8 = 3;
pub const HOLE_STYLE: u8 = 4;
pub const SLOT_EACH: u8 = 0;
pub const SLOT_SHOW: u8 = 1;
pub const SLOT_SWITCH: u8 = 2;
pub const SLOT_KEYED: u8 = 3;
pub const SLOT_EACH_SEL: u8 = 4;
/// An `each_shared`: op EACH_SEL with `n` 1. Its `text` gives the fingerprint of the shared state.
pub const SLOT_EACH_DEPS: u8 = 5;
/// A gated part (`Lift.focus_eq`): op EACH_SEL with `n` 2 + its gate number before a node that is not an
/// `each`. One child block, refreshed after a full write only when `diff` says the part
/// changed. A gate before an `each` is not a slot of its own: it makes that each slot
/// `gated` with the gate's `diff` (`Lift.each_eq`).
pub const SLOT_GATE: u8 = 6;
/// The least `n` of an EACH_SEL op that is a gate (`n` - GATE_N is its number in `gates`).
pub const GATE_N: u32 = 2;

// Handler modes (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 4.6), as the block host.
pub const MODE_UP: u8 = 1;
pub const MODE_QUIET: u8 = 2;
pub const MODE_SHAPE: u8 = 4;

pub const NONE: u32 = 0xFFFF_FFFF;

pub const ProtoKind = enum(u8) { element, text, hole_text, anchor, sub };

/// What a sink gets for a template (`Sink.template`): its prototypes without the Roc
/// types. Slices borrow the template ops, which live for the whole run.
pub const AttrDesc = struct { code: u8, name: []const u8, value: []const u8 };
pub const ProtoDesc = struct { kind: ProtoKind, parent: u32, name: []const u8, arg: []const u8, attrs: []const AttrDesc };

fn modeOf(code: u8) u8 {
    return code - ON;
}

fn holeKind(code: u8) ?u8 {
    return switch (code) {
        ATTR => HOLE_ATTR,
        PROP => HOLE_PROP,
        BOOL => HOLE_BOOL,
        STYLE => HOLE_STYLE,
        else => null,
    };
}

/// `Op` has the fields code, n, a, b (type `S`) and text, keys, act, branch (type `F`).
/// `gates` are the gates of the ops (`Template.gates_of`): op EACH_SEL with `n` 2 + k uses gates[k].
/// `strOf` gives the bytes of an `S`. Ops must live as long as the templates.
pub fn Compiler(comptime Op: type, comptime S: type, comptime F: type, comptime strOf: fn (*const S) []const u8) type {
    return struct {
        /// A node prototype. `name`: the tag of an element, the text of a static text,
        /// the kind of a subscription; `arg`: the argument of a subscription.
        /// `attr_off`/`attr_len`: the element's attributes in `Template.attrs`.
        pub const Proto = struct { kind: ProtoKind, parent: u32, name: *const S, arg: *const S, attr_off: u32 = 0, attr_len: u32 = 0 };
        /// An attribute in op order: `code` STATIC (`value` is the value) or a hole
        /// code ATTR, PROP, BOOL, STYLE (`hole` is its index in `holes`).
        pub const Attr = struct { code: u8, name: *const S, value: *const S, hole: u32 };
        /// A hole on node `ref`. `attr`: the attribute index within the node (NONE for a text hole).
        pub const Hole = struct { kind: u8, ref: u32, name: *const S, f: F, attr: u32 };
        /// All handlers of one element for one event: `acts[off..off+len]`, run in order.
        pub const Handler = struct { ref: u32, event: *const S, off: u32, len: u32, mode: u8 };
        /// A dynamic child at anchor node `ref`. Fields a kind does not use hold a stub.
        /// `gated`: an `each` with a gate, or a SLOT_GATE; `diff` is the gate.
        pub const Slot = struct { kind: u8, ref: u32, text: F, keys: F, child: u32, key: *const S, branch: F, diff: F, gated: bool = false };
        pub const Sub = struct { ref: u32, kind: *const S, arg: *const S, act: F };

        pub const Template = struct {
            protos: []Proto,
            attrs: []Attr,
            /// Top-level nodes: `first` and `last` (prototype indexes).
            first: u32,
            last: u32,
            /// 1 + the slot whose anchor is the first top-level node, or 0.
            lead: u32,
            holes: []Hole,
            handlers: []Handler,
            acts: []F,
            slots: []Slot,
            subs: []Sub,

            pub fn nrefs(t: *const Template) u32 {
                return @intCast(t.protos.len);
            }

            pub fn deinit(t: *const Template, gpa: Allocator) void {
                inline for (.{ "protos", "attrs", "holes", "handlers", "acts", "slots", "subs" }) |f| gpa.free(@field(t, f));
            }

            /// The prototypes as a sink sees them. The caller frees `descs` and `attrs`.
            pub fn describe(t: *const Template, gpa: Allocator) Allocator.Error!struct { descs: []ProtoDesc, attrs: []AttrDesc } {
                const attrs = try gpa.alloc(AttrDesc, t.attrs.len);
                errdefer gpa.free(attrs);
                for (t.attrs, attrs) |a, *d| d.* = .{ .code = a.code, .name = strOf(a.name), .value = strOf(a.value) };
                const descs = try gpa.alloc(ProtoDesc, t.protos.len);
                for (t.protos, descs) |p, *d| d.* = .{ .kind = p.kind, .parent = p.parent, .name = strOf(p.name), .arg = strOf(p.arg), .attrs = attrs[p.attr_off..][0..p.attr_len] };
                return .{ .descs = descs, .attrs = attrs };
            }
        };

        const Builder = struct {
            protos: std.ArrayList(Proto) = .empty,
            attrs: std.ArrayList(Attr) = .empty,
            holes: std.ArrayList(Hole) = .empty,
            handlers: std.ArrayList(Handler) = .empty,
            acts: std.ArrayList(F) = .empty,
            slots: std.ArrayList(Slot) = .empty,
            subs: std.ArrayList(Sub) = .empty,
        };

        gpa: Allocator,
        ops: []const Op,
        gates: []const F,
        /// Adds a finished template and gives its index.
        sink: *anyopaque,
        add: *const fn (*anyopaque, Template) Allocator.Error!u32,
        /// A stub `S` ("") for prototypes without a name.
        empty: *const S,

        const Self = @This();

        /// Compile the one root node of `ops`. Child templates are added first.
        pub fn compile(gpa: Allocator, ops: []const Op, gates: []const F, empty: *const S, sink: *anyopaque, add: *const fn (*anyopaque, Template) Allocator.Error!u32) Allocator.Error!u32 {
            var c = Self{ .gpa = gpa, .ops = ops, .gates = gates, .sink = sink, .add = add, .empty = empty };
            var p: usize = 0;
            return c.template(&p);
        }

        fn str(c: *Self, i: usize, comptime field: []const u8) []const u8 {
            return strOf(&@field(c.ops[i], field));
        }

        // One template from the node at `p.*`.
        fn template(c: *Self, p: *usize) Allocator.Error!u32 {
            const gpa = c.gpa;
            var b = Builder{};
            try c.node(&b, NONE, p);
            if (b.protos.items.len == 0) try b.protos.append(gpa, .{ .kind = .anchor, .parent = NONE, .name = c.empty, .arg = c.empty });
            var first: u32 = NONE;
            var last: u32 = 0;
            for (b.protos.items, 0..) |pr, k| {
                if (pr.parent != NONE) continue;
                if (first == NONE) first = @intCast(k);
                last = @intCast(k);
            }
            var lead: u32 = 0;
            for (b.slots.items, 0..) |sl, k| {
                if (sl.ref == first) {
                    lead = @intCast(k + 1);
                    break;
                }
            }
            return c.add(c.sink, .{
                .protos = try b.protos.toOwnedSlice(gpa),
                .attrs = try b.attrs.toOwnedSlice(gpa),
                .first = first,
                .last = last,
                .lead = lead,
                .holes = try b.holes.toOwnedSlice(gpa),
                .handlers = try b.handlers.toOwnedSlice(gpa),
                .acts = try b.acts.toOwnedSlice(gpa),
                .slots = try b.slots.toOwnedSlice(gpa),
                .subs = try b.subs.toOwnedSlice(gpa),
            });
        }

        fn proto(c: *Self, b: *Builder, pr: Proto) Allocator.Error!u32 {
            try b.protos.append(c.gpa, pr);
            return @intCast(b.protos.items.len - 1);
        }

        fn node(c: *Self, b: *Builder, parent: u32, p: *usize) Allocator.Error!void {
            const gpa = c.gpa;
            const i = p.*;
            const o = &c.ops[i];
            p.* += 1;
            switch (o.code) {
                // Empty text gives no node.
                TEXT => {
                    if (c.str(i, "a").len == 0) return;
                    _ = try c.proto(b, .{ .kind = .text, .parent = parent, .name = &o.a, .arg = c.empty });
                },
                TEXT_OF => {
                    const r = try c.proto(b, .{ .kind = .hole_text, .parent = parent, .name = c.empty, .arg = c.empty });
                    try b.holes.append(gpa, .{ .kind = HOLE_TEXT, .ref = r, .name = &o.a, .f = o.text, .attr = NONE });
                },
                EL => try c.element(b, parent, i, p),
                EACH, EACH_SEL, SHOW, KEYED, SWITCH => {
                    const r = try c.proto(b, .{ .kind = .anchor, .parent = parent, .name = c.empty, .arg = c.empty });
                    if (o.code == EACH_SEL and o.n >= GATE_N) {
                        if (o.n - GATE_N >= c.gates.len) return error.OutOfMemory; // malformed: the host traps on it
                        const diff = c.gates[o.n - GATE_N];
                        // A gate and the each after it are one gated each slot; a gate before
                        // any other node is a gated part with its own child template.
                        if (p.* < c.ops.len and c.ops[p.*].code == EACH) {
                            const e = &c.ops[p.*];
                            p.* += 1;
                            const child = try c.template(p);
                            try b.slots.append(gpa, .{ .kind = SLOT_EACH, .ref = r, .text = e.text, .keys = e.keys, .child = child, .key = &e.a, .branch = e.branch, .diff = diff, .gated = true });
                        } else {
                            const child = try c.template(p);
                            try b.slots.append(gpa, .{ .kind = SLOT_GATE, .ref = r, .text = o.text, .keys = o.keys, .child = child, .key = &o.a, .branch = o.branch, .diff = diff, .gated = true });
                        }
                        return;
                    }
                    const kind: u8 = switch (o.code) {
                        EACH => SLOT_EACH,
                        EACH_SEL => if (o.n == 1) SLOT_EACH_DEPS else SLOT_EACH_SEL,
                        SHOW => SLOT_SHOW,
                        KEYED => SLOT_KEYED,
                        else => SLOT_SWITCH,
                    };
                    const child = if (o.code == SWITCH) 0 else try c.template(p);
                    try b.slots.append(gpa, .{ .kind = kind, .ref = r, .text = o.text, .keys = o.keys, .child = child, .key = &o.a, .branch = o.branch, .diff = o.branch });
                },
                // A subscription is a zero-size node, so it has a place in document order.
                SUB => {
                    const r = try c.proto(b, .{ .kind = .sub, .parent = parent, .name = &o.a, .arg = &o.b });
                    try b.subs.append(gpa, .{ .ref = r, .kind = &o.a, .arg = &o.b, .act = o.act });
                },
                else => {},
            }
        }

        // The element with its attributes (op order), handlers and children.
        fn element(c: *Self, b: *Builder, parent: u32, i: usize, p: *usize) Allocator.Error!void {
            const gpa = c.gpa;
            const start = p.*;
            while (p.* < c.ops.len and c.ops[p.*].code >= STATIC) p.* += 1;
            const end = p.*;
            const r = try c.proto(b, .{ .kind = .element, .parent = parent, .name = &c.ops[i].a, .arg = c.empty, .attr_off = @intCast(b.attrs.items.len) });
            var nattrs: u32 = 0;
            for (start..end) |k| {
                const a = &c.ops[k];
                if (a.code == MISPLACED) {
                    if (misplaced) |f| f(c.str(k, "a"), c.str(k, "b"));
                    continue;
                } else if (a.code == STATIC) {
                    try b.attrs.append(gpa, .{ .code = STATIC, .name = &a.a, .value = &a.b, .hole = NONE });
                } else if (holeKind(a.code)) |hk| {
                    try b.attrs.append(gpa, .{ .code = a.code, .name = &a.a, .value = c.empty, .hole = @intCast(b.holes.items.len) });
                    try b.holes.append(gpa, .{ .kind = hk, .ref = r, .name = &a.a, .f = a.text, .attr = nattrs });
                } else continue;
                nattrs += 1;
            }
            b.protos.items[r].attr_len = nattrs;
            // Handlers of one event are one handler, at the place of its first one.
            for (start..end) |k| {
                if (!isAct(c.ops[k].code)) continue;
                const event = c.str(k, "a");
                const seen = for (start..k) |j| {
                    if (isAct(c.ops[j].code) and std.mem.eql(u8, c.str(j, "a"), event)) break true;
                } else false;
                if (seen) continue;
                var h = Handler{ .ref = r, .event = &c.ops[k].a, .off = @intCast(b.acts.items.len), .len = 0, .mode = 0 };
                var all: u8 = MODE_UP | MODE_QUIET | MODE_SHAPE;
                for (k..end) |j| {
                    if (!isAct(c.ops[j].code) or !std.mem.eql(u8, c.str(j, "a"), event)) continue;
                    try b.acts.append(gpa, c.ops[j].act);
                    h.len += 1;
                    const m = modeOf(c.ops[j].code);
                    h.mode |= m & MODE_UP;
                    all &= m;
                }
                // Quiet (shape) only when all are quiet (shape) and all have the same origin.
                const one_origin = (all & MODE_UP) == (h.mode & MODE_UP);
                if (one_origin) h.mode |= all & (MODE_QUIET | MODE_SHAPE);
                try b.handlers.append(gpa, h);
            }
            for (0..c.ops[i].n) |_| {
                if (p.* >= c.ops.len) return error.OutOfMemory; // malformed: the host traps on it
                try c.node(b, r, p);
            }
        }

        fn isAct(code: u8) bool {
            return code >= ON and code <= ON + (MODE_UP | MODE_QUIET | MODE_SHAPE);
        }
    };
}

// ---------------------------------------------------------------------------
// Tests, on the build machine. A function is a number here.
// ---------------------------------------------------------------------------

const tt = std.testing;
const TS = struct { s: []const u8 };
const TOp = struct { code: u8, n: u32 = 0, a: TS = .{ .s = "" }, b: TS = .{ .s = "" }, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
/// The gates of the test ops: gate k is the number 70 + k.
const TGATES = [_]u32{ 70, 71 };
fn tstr(s: *const TS) []const u8 {
    return s.s;
}
const C = Compiler(TOp, TS, u32, tstr);
const EMPTY = TS{ .s = "" };

const Out = struct {
    list: std.ArrayList(C.Template) = .empty,
    fn add(ctx: *anyopaque, tm: C.Template) Allocator.Error!u32 {
        const o: *Out = @ptrCast(@alignCast(ctx));
        try o.list.append(tt.allocator, tm);
        return @intCast(o.list.items.len - 1);
    }
    fn deinit(o: *Out) void {
        for (o.list.items) |*tm| tm.deinit(tt.allocator);
        o.list.deinit(tt.allocator);
    }
};

fn el(tag: []const u8, n: u32) TOp {
    return .{ .code = EL, .a = .{ .s = tag }, .n = n };
}
fn op(code: u8, a: []const u8, b: []const u8, f: u32) TOp {
    return .{ .code = code, .a = .{ .s = a }, .b = .{ .s = b }, .text = f, .keys = f, .act = f, .branch = f };
}

fn run(out: *Out, ops: []const TOp) !u32 {
    return C.compile(tt.allocator, ops, &TGATES, &EMPTY, out, Out.add);
}

test "prototypes in pre-order; attributes in op order; a text hole is a node" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("p", 4), op(STATIC, "class", "a", 0), op(STYLE, "color", "", 5), op(ATTR, "title", "", 6), op(TEXT, "x", "", 0), op(TEXT, "", "", 0), op(TEXT_OF, "", "", 7), el("b", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 4), tm.protos.len);
    try tt.expectEqual(ProtoKind.element, tm.protos[0].kind);
    try tt.expectEqual(NONE, tm.protos[0].parent);
    try tt.expectEqual(ProtoKind.text, tm.protos[1].kind);
    try tt.expectEqual(ProtoKind.hole_text, tm.protos[2].kind);
    try tt.expectEqual(@as(u32, 0), tm.protos[3].parent);
    try tt.expectEqual(@as(u32, 3), tm.protos[0].attr_len);
    try tt.expectEqual(STATIC, tm.attrs[0].code);
    try tt.expectEqual(STYLE, tm.attrs[1].code);
    try tt.expectEqual(@as(usize, 3), tm.holes.len);
    try tt.expectEqual(@as(u32, 1), tm.holes[0].attr);
    try tt.expectEqual(HOLE_STYLE, tm.holes[0].kind);
    try tt.expectEqual(@as(u32, 2), tm.holes[1].attr);
    try tt.expectEqual(@as(u32, 2), tm.holes[2].ref);
    try tt.expectEqual(NONE, tm.holes[2].attr);
    try tt.expectEqual(@as(u32, 0), tm.first);
    try tt.expectEqual(@as(u32, 0), tm.last);
}

test "a template without nodes gets one anchor" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{op(TEXT, "", "", 0)});
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 1), tm.protos.len);
    try tt.expectEqual(ProtoKind.anchor, tm.protos[0].kind);
}

test "each: an anchor slot with the item as a child template; a lead slot" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("column", 1), op(EACH, "", "", 3), el("row", 1), op(TEXT_OF, "", "", 4) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 2), out.list.items.len);
    try tt.expectEqual(ProtoKind.anchor, tm.protos[1].kind);
    try tt.expectEqual(@as(u32, 1), tm.slots[0].ref);
    try tt.expectEqual(@as(u32, 0), tm.slots[0].child);
    try tt.expectEqual(@as(u32, 0), tm.lead);
    const top = try run(&out, &.{ op(SHOW, "", "", 1), el("b", 0) });
    try tt.expectEqual(@as(u32, 1), out.list.items[top].lead);
}

test "subscriptions are zero-size nodes; handlers of one event are one handler" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("text_input", 1), op(ON_AT, "input", "", 1), op(ON, "keydown", "", 2), op(ON_SHAPE, "submit", "", 3), op(ON, "keydown", "", 4), op(SUB, "task", "load k", 9) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 2), tm.protos.len);
    try tt.expectEqual(ProtoKind.sub, tm.protos[1].kind);
    try tt.expectEqual(@as(u32, 1), tm.subs[0].ref);
    try tt.expectEqualStrings("load k", tm.subs[0].arg.s);
    try tt.expectEqual(@as(usize, 3), tm.handlers.len);
    try tt.expectEqual(MODE_QUIET, tm.handlers[0].mode);
    try tt.expectEqualSlices(u32, &.{ 2, 4 }, tm.acts[tm.handlers[1].off..][0..tm.handlers[1].len]);
    try tt.expectEqual(MODE_SHAPE, tm.handlers[2].mode);
    try tt.expectEqual(@as(u32, 0), tm.protos[0].attr_len);
}

test "a gate before an each makes it a gated each slot; before another node, a gated part" {
    var out = Out{};
    defer out.deinit();
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    var gate2 = gate;
    gate2.n = GATE_N + 1;
    const r = try run(&out, &.{ el("column", 3), gate, op(EACH, "", "", 3), el("row", 0), gate2, el("p", 1), op(TEXT_OF, "", "", 4), op(EACH, "", "", 5), el("b", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 3), tm.slots.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[0].kind);
    try tt.expect(tm.slots[0].gated);
    try tt.expectEqual(@as(u32, 70), tm.slots[0].diff);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqual(SLOT_GATE, tm.slots[1].kind);
    try tt.expect(tm.slots[1].gated);
    try tt.expectEqual(@as(u32, 71), tm.slots[1].diff);
    try tt.expectEqual(@as(usize, 1), out.list.items[tm.slots[1].child].holes.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[2].kind);
    try tt.expect(!tm.slots[2].gated);
    // Anchors: the column, then one anchor for each slot.
    try tt.expectEqual(@as(usize, 4), tm.protos.len);
}

var t_misplaced: [64]u8 = undefined;
var t_misplaced_len: usize = 0;
fn tMisplaced(event: []const u8, what: []const u8) void {
    const s = std.fmt.bufPrint(&t_misplaced, "{s} {s}", .{ what, event }) catch unreachable;
    t_misplaced_len = s.len;
}

test "an item action outside its list is no attribute; the host hook is told" {
    var out = Out{};
    defer out.deinit();
    misplaced = &tMisplaced;
    defer misplaced = null;
    const r = try run(&out, &.{ el("button", 0), op(MISPLACED, "click", "remove_if", 0), op(ON, "click", "", 2) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("remove_if click", t_misplaced[0..t_misplaced_len]);
    try tt.expectEqual(@as(u32, 0), tm.protos[0].attr_len);
    try tt.expectEqual(@as(usize, 1), tm.handlers.len);
}
