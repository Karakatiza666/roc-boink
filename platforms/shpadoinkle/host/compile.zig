//! Template compiler (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.2). It reads the
//! flat ops of packages/core/Template.roc one time and gives templates:
//! an HTML string, node refs, holes, handlers, slots and subscriptions.
//! `refs` are node paths from the top of the fragment, as words: the path
//! length, then the steps. `first` and `last` are the refs of the first and
//! last top-level nodes. `lead` is 1 + the slot whose anchor is the first
//! top-level node, or 0. The HTML matches the static backend (packages/core/View.roc).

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
pub const ON: u8 = 20;
pub const ON_UP: u8 = 21;
pub const ON_AT: u8 = 22;
pub const ON_SELECT: u8 = 23;
pub const ON_SHAPE: u8 = 24;

// Hole kinds and slot kinds.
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

// Handler modes (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 4.6). UP: the origin is
// the scope of the list around the item. QUIET: the write changes no list an
// `each` shows, so the refresh skips the items that are not on the origin path.
// SHAPE: the write changes no item that stays in a list, so the refresh
// reconciles the lists and skips the kept items that are not on the origin path.
pub const MODE_UP: u8 = 1;
pub const MODE_QUIET: u8 = 2;
pub const MODE_SHAPE: u8 = 4;

// The mode of one handler op: the code minus 20 (codes 20 to 27).
fn modeOf(code: u8) u8 {
    return code - ON;
}

const ANCHOR = "<!---->";

const VOID = [_][]const u8{ "area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr" };

pub fn isVoid(tag: []const u8) bool {
    for (VOID) |v| if (std.mem.eql(u8, v, tag)) return true;
    return false;
}

/// `Op` has the fields code, n, a, b (type `S`) and text, keys, act, branch (type `F`).
/// `gates` are the gates of the ops (`Template.gates_of`): op EACH_SEL with `n` 2 + k uses gates[k].
/// `strOf` gives the bytes of an `S`. Ops must live as long as the templates.
/// `gates` false (the default hosts, no gate engine): a gate op is skipped and its child
/// compiles in its place, so a gated each or part refreshes as an ungated one (a gate only
/// ever skips refreshes, so this is the same page). `gates` is ignored then.
pub fn Compiler(comptime Op: type, comptime S: type, comptime F: type, comptime strOf: fn (*const S) []const u8, comptime use_gates: bool) type {
    return struct {
        /// A hole on a node ref. A boolean hole gives "" for false. The style
        /// holes of an element come last, one after the other.
        pub const Hole = struct { kind: u8, ref: u32, name: *const S, f: F };
        /// All handlers of one element for one event: `acts[off..off+len]`, run in order.
        /// `mode`: MODE_UP when one of them writes the list around its item, MODE_QUIET
        /// (MODE_SHAPE) when all of them are quiet (shape) and have the same origin.
        pub const Handler = struct { ref: u32, event: *const S, off: u32, len: u32, mode: u8 };
        /// A dynamic child at an anchor comment. `child` is the template index
        /// of the item, part or keyed scope. `text` is the flag of a show, the key
        /// of a switch, or the selected key of an each with a selection. Fields a
        /// kind does not use hold a stub.
        /// `gated`: an `each` with a gate, or a SLOT_GATE; `diff` is the gate.
        pub const Slot = struct { kind: u8, ref: u32, text: F, keys: F, child: u32, key: *const S, branch: F, diff: F, gated: bool = false };
        pub const Sub = struct { kind: *const S, arg: *const S, act: F };

        pub const Template = struct {
            html: []u8,
            refs: []u32,
            nrefs: u32,
            first: u32,
            last: u32,
            lead: u32,
            holes: []Hole,
            handlers: []Handler,
            acts: []F,
            slots: []Slot,
            subs: []Sub,
        };

        const Builder = struct {
            html: std.ArrayList(u8) = .empty,
            refs: std.ArrayList(u32) = .empty,
            nrefs: u32 = 0,
            holes: std.ArrayList(Hole) = .empty,
            handlers: std.ArrayList(Handler) = .empty,
            acts: std.ArrayList(F) = .empty,
            slots: std.ArrayList(Slot) = .empty,
            subs: std.ArrayList(Sub) = .empty,
            path: std.ArrayList(u32) = .empty,
        };

        // DOM nodes so far in a child list, and whether the last one is static text.
        const Walk = struct { n: u32 = 0, text: bool = false };

        gpa: Allocator,
        ops: []const Op,
        gates: []const F,
        /// Adds a finished template and gives its index.
        sink: *anyopaque,
        add: *const fn (*anyopaque, Template) Allocator.Error!u32,

        const Self = @This();

        /// Compile the one root node of `ops`. Child templates are added first.
        pub fn compile(gpa: Allocator, ops: []const Op, gates: []const F, sink: *anyopaque, add: *const fn (*anyopaque, Template) Allocator.Error!u32) Allocator.Error!u32 {
            var c = Self{ .gpa = gpa, .ops = ops, .gates = gates, .sink = sink, .add = add };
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
            defer b.path.deinit(gpa);
            var w = Walk{};
            try c.node(&b, &w, p);
            // A template has at least one top-level node, so a block always has a DOM range.
            const count = if (w.n == 0) blk: {
                try b.html.appendSlice(gpa, ANCHOR);
                break :blk 1;
            } else w.n;
            const first = try c.refOf(&b, &.{0});
            const last = try c.refOf(&b, &.{count - 1});
            var lead: u32 = 0;
            for (b.slots.items, 0..) |sl, i| {
                if (pathIs(b.refs.items, sl.ref, &.{0})) {
                    lead = @intCast(i + 1);
                    break;
                }
            }
            return c.add(c.sink, .{
                .html = try b.html.toOwnedSlice(gpa),
                .refs = try b.refs.toOwnedSlice(gpa),
                .nrefs = b.nrefs,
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

        // The ref of the node at `path`. One ref for each node.
        fn refOf(c: *Self, b: *Builder, path: []const u32) Allocator.Error!u32 {
            var at: usize = 0;
            var r: u32 = 0;
            while (at < b.refs.items.len) : (r += 1) {
                const len = b.refs.items[at];
                if (std.mem.eql(u32, b.refs.items[at + 1 .. at + 1 + len], path)) return r;
                at += 1 + len;
            }
            try b.refs.append(c.gpa, @intCast(path.len));
            try b.refs.appendSlice(c.gpa, path);
            b.nrefs += 1;
            return b.nrefs - 1;
        }

        fn pathIs(refs: []const u32, ref: u32, path: []const u32) bool {
            var at: usize = 0;
            var r: u32 = 0;
            while (r < ref) : (r += 1) at += 1 + refs[at];
            return std.mem.eql(u32, refs[at + 1 .. at + 1 + refs[at]], path);
        }

        // The ref of the next node of the current child list.
        fn here(c: *Self, b: *Builder, w: *const Walk) Allocator.Error!u32 {
            try b.path.append(c.gpa, w.n);
            defer _ = b.path.pop();
            return c.refOf(b, b.path.items);
        }

        // Skip the node at `p.*` (the children of a void element).
        fn skip(c: *Self, p: *usize) void {
            const o = &c.ops[p.*];
            p.* += 1;
            switch (o.code) {
                EL => {
                    while (p.* < c.ops.len and c.ops[p.*].code >= STATIC) p.* += 1;
                    for (0..o.n) |_| c.skip(p);
                },
                EACH, EACH_SEL, SHOW, KEYED => c.skip(p),
                else => {},
            }
        }

        fn node(c: *Self, b: *Builder, w: *Walk, p: *usize) Allocator.Error!void {
            const gpa = c.gpa;
            const i = p.*;
            const o = &c.ops[i];
            p.* += 1;
            // Without the gate engine a gate is transparent: its child takes its place.
            if (!use_gates and o.code == EACH_SEL and o.n >= GATE_N) return c.node(b, w, p);
            switch (o.code) {
                // The parser joins adjacent static text into one node. Empty text gives no node.
                TEXT => {
                    const t = c.str(i, "a");
                    if (t.len == 0) return;
                    try escape(gpa, &b.html, t, false);
                    if (!w.text) w.n += 1;
                    w.text = true;
                },
                // A text hole is a comment in the template. The host puts a text node in its place.
                TEXT_OF => {
                    const r = try c.here(b, w);
                    try b.html.appendSlice(gpa, ANCHOR);
                    try b.holes.append(gpa, .{ .kind = HOLE_TEXT, .ref = r, .name = &o.a, .f = o.text });
                    w.* = .{ .n = w.n + 1 };
                },
                EL => {
                    try c.element(b, w, i, p);
                    w.* = .{ .n = w.n + 1 };
                },
                EACH, EACH_SEL, SHOW, KEYED, SWITCH => {
                    const r = try c.here(b, w);
                    try b.html.appendSlice(gpa, ANCHOR);
                    if (use_gates and o.code == EACH_SEL and o.n >= GATE_N) {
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
                        w.* = .{ .n = w.n + 1 };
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
                    w.* = .{ .n = w.n + 1 };
                },
                // A subscription is not a DOM node.
                SUB => try b.subs.append(gpa, .{ .kind = &o.a, .arg = &o.b, .act = o.act }),
                else => {},
            }
        }

        // The open tag with static attributes, holes and handlers, the children and the close tag.
        fn element(c: *Self, b: *Builder, w: *const Walk, i: usize, p: *usize) Allocator.Error!void {
            const gpa = c.gpa;
            const tag = c.str(i, "a");
            const start = p.*;
            while (p.* < c.ops.len and c.ops[p.*].code >= STATIC) p.* += 1;
            const attrs = .{ .start = start, .end = p.* };
            try b.html.append(gpa, '<');
            try b.html.appendSlice(gpa, tag);
            var dynamic = false;
            for (attrs.start..attrs.end) |k| {
                const a = &c.ops[k];
                if (a.code == STATIC) {
                    try b.html.append(gpa, ' ');
                    try b.html.appendSlice(gpa, c.str(k, "a"));
                    try b.html.appendSlice(gpa, "=\"");
                    try escape(gpa, &b.html, c.str(k, "b"), true);
                    try b.html.append(gpa, '"');
                } else dynamic = true;
            }
            try b.html.append(gpa, '>');
            if (dynamic) {
                const r = try c.here(b, w);
                // Style holes go last, so the style holes of an element are one group.
                for ([_]bool{ false, true }) |style| {
                    for (attrs.start..attrs.end) |k| {
                        const a = &c.ops[k];
                        const kind: u8 = switch (a.code) {
                            ATTR => HOLE_ATTR,
                            PROP => HOLE_PROP,
                            BOOL => HOLE_BOOL,
                            STYLE => HOLE_STYLE,
                            else => continue,
                        };
                        if ((kind == HOLE_STYLE) != style) continue;
                        try b.holes.append(gpa, .{ .kind = kind, .ref = r, .name = &a.a, .f = a.text });
                    }
                }
                // Handlers of one event are one handler, at the place of its first one.
                for (attrs.start..attrs.end) |k| {
                    if (!isAct(c.ops[k].code)) continue;
                    const event = c.str(k, "a");
                    const seen = for (attrs.start..k) |j| {
                        if (isAct(c.ops[j].code) and std.mem.eql(u8, c.str(j, "a"), event)) break true;
                    } else false;
                    if (seen) continue;
                    var h = Handler{ .ref = r, .event = &c.ops[k].a, .off = @intCast(b.acts.items.len), .len = 0, .mode = 0 };
                    var all: u8 = MODE_UP | MODE_QUIET | MODE_SHAPE;
                    for (k..attrs.end) |j| {
                        if (!isAct(c.ops[j].code) or !std.mem.eql(u8, c.str(j, "a"), event)) continue;
                        try b.acts.append(gpa, c.ops[j].act);
                        h.len += 1;
                        const m = modeOf(c.ops[j].code);
                        h.mode |= m & MODE_UP;
                        all &= m;
                    }
                    // Quiet (shape) only when all are quiet (shape) and all have the same origin (all up or none up).
                    const one_origin = (all & MODE_UP) == (h.mode & MODE_UP);
                    if (one_origin) h.mode |= all & (MODE_QUIET | MODE_SHAPE);
                    try b.handlers.append(gpa, h);
                }
            }
            const n = c.ops[i].n;
            if (isVoid(tag)) {
                for (0..n) |_| c.skip(p);
                return;
            }
            try b.path.append(gpa, w.n);
            var cw = Walk{};
            for (0..n) |_| try c.node(b, &cw, p);
            _ = b.path.pop();
            try b.html.appendSlice(gpa, "</");
            try b.html.appendSlice(gpa, tag);
            try b.html.append(gpa, '>');
        }

        fn isAct(code: u8) bool {
            return code >= ON and code <= ON + (MODE_UP | MODE_QUIET | MODE_SHAPE);
        }
    };
}

/// Escape text as Html.escape_text does, and `"` too for an attribute value.
fn escape(gpa: Allocator, out: *std.ArrayList(u8), t: []const u8, attr: bool) Allocator.Error!void {
    for (t) |ch| {
        switch (ch) {
            '&' => try out.appendSlice(gpa, "&amp;"),
            '<' => try out.appendSlice(gpa, "&lt;"),
            '>' => try out.appendSlice(gpa, "&gt;"),
            '"' => if (attr) try out.appendSlice(gpa, "&quot;") else try out.append(gpa, ch),
            else => try out.append(gpa, ch),
        }
    }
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
const C = Compiler(TOp, TS, u32, tstr, true);
const CN = Compiler(TOp, TS, u32, tstr, false);

fn OutOf(comptime K: type) type {
    return struct {
        list: std.ArrayList(K.Template) = .empty,
        const O = @This();
        fn add(ctx: *anyopaque, tm: K.Template) Allocator.Error!u32 {
            const o: *O = @ptrCast(@alignCast(ctx));
            try o.list.append(tt.allocator, tm);
            return @intCast(o.list.items.len - 1);
        }
        fn deinit(o: *O) void {
            for (o.list.items) |tm| {
                inline for (.{ "html", "refs", "holes", "handlers", "acts", "slots", "subs" }) |f| tt.allocator.free(@field(tm, f));
            }
            o.list.deinit(tt.allocator);
        }
    };
}
const Out = OutOf(C);
const OutN = OutOf(CN);

fn el(tag: []const u8, n: u32) TOp {
    return .{ .code = EL, .a = .{ .s = tag }, .n = n };
}
fn op(code: u8, a: []const u8, b: []const u8, f: u32) TOp {
    return .{ .code = code, .a = .{ .s = a }, .b = .{ .s = b }, .text = f, .keys = f, .act = f, .branch = f };
}

fn run(out: *Out, ops: []const TOp) !u32 {
    return C.compile(tt.allocator, ops, &TGATES, out, Out.add);
}

test "static attributes go in the HTML; a text hole is a comment with a ref" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("p", 2), op(STATIC, "class", "a\"", 0), op(TEXT, "x < y & \"z\"", "", 0), op(TEXT_OF, "", "", 7) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<p class=\"a&quot;\">x &lt; y &amp; \"z\"<!----></p>", tm.html);
    try tt.expectEqualSlices(u32, &.{ 2, 0, 1, 1, 0 }, tm.refs);
    try tt.expectEqual(@as(usize, 1), tm.holes.len);
    try tt.expectEqual(@as(u32, 0), tm.holes[0].ref);
    try tt.expectEqual(@as(u32, 7), tm.holes[0].f);
    try tt.expectEqual(@as(u32, 1), tm.first);
    try tt.expectEqual(@as(u32, 1), tm.last);
    try tt.expectEqual(@as(u32, 0), tm.lead);
}

test "adjacent static texts are one DOM node, so the hole after them is node 1" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("div", 5), op(TEXT, "a", "", 0), op(TEXT, "", "", 0), op(TEXT, "b", "", 0), op(TEXT_OF, "", "", 1), el("br", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<div>ab<!----><br></div>", tm.html);
    try tt.expectEqualSlices(u32, &.{ 2, 0, 1, 1, 0 }, tm.refs);
}

test "a template without nodes gets one comment" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{op(TEXT, "", "", 0)});
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<!---->", tm.html);
    try tt.expectEqualSlices(u32, &.{ 1, 0 }, tm.refs);
    try tt.expectEqual(@as(u32, 0), tm.first);
}

test "each: a slot at an anchor, with the item as a child template" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("ul", 1), op(EACH, "", "", 3), el("li", 1), op(TEXT_OF, "", "", 4) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<ul><!----></ul>", tm.html);
    try tt.expectEqual(@as(usize, 2), out.list.items.len);
    try tt.expectEqual(@as(u32, 0), tm.slots[0].child);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqualStrings("<li><!----></li>", out.list.items[0].html);
    try tt.expectEqual(@as(usize, 1), out.list.items[0].holes.len);
}

test "a slot first at the top level is the lead; show, keyed and switch" {
    var out = Out{};
    defer out.deinit();
    const top = try run(&out, &.{ op(SHOW, "", "", 1), el("b", 0) });
    try tt.expectEqual(@as(u32, 1), out.list.items[top].lead);
    const r = try run(&out, &.{ el("div", 3), op(SHOW, "", "", 1), el("b", 0), op(KEYED, "k", "", 0), op(TEXT_OF, "", "", 2), op(SWITCH, "", "", 3) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(u32, 0), tm.lead);
    try tt.expectEqual(@as(usize, 3), tm.slots.len);
    try tt.expectEqual(SLOT_SHOW, tm.slots[0].kind);
    try tt.expectEqual(SLOT_KEYED, tm.slots[1].kind);
    try tt.expectEqualStrings("k", tm.slots[1].key.s);
    try tt.expectEqual(SLOT_SWITCH, tm.slots[2].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[2].branch);
    try tt.expectEqualStrings("<div><!----><!----><!----></div>", tm.html);
}

test "style holes go last; handlers of one event are one handler" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(STYLE, "color", "", 1), op(ATTR, "value", "", 2), op(ON, "keydown", "", 3), op(ON_UP, "input", "", 4), op(ON, "keydown", "", 5), op(BOOL, "checked", "", 6) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<input>", tm.html);
    try tt.expectEqual(@as(usize, 3), tm.holes.len);
    try tt.expectEqual(HOLE_ATTR, tm.holes[0].kind);
    try tt.expectEqual(HOLE_BOOL, tm.holes[1].kind);
    try tt.expectEqual(HOLE_STYLE, tm.holes[2].kind);
    try tt.expectEqual(@as(usize, 2), tm.handlers.len);
    try tt.expectEqualStrings("keydown", tm.handlers[0].event.s);
    try tt.expectEqualSlices(u32, &.{ 3, 5 }, tm.acts[tm.handlers[0].off..][0..tm.handlers[0].len]);
    try tt.expectEqual(@as(u8, 0), tm.handlers[0].mode);
    try tt.expectEqual(MODE_UP, tm.handlers[1].mode);
}

test "handler modes: quiet only when all handlers of the event are quiet with one origin" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(ON_AT, "input", "", 1), op(ON_SELECT, "click", "", 2), op(ON_AT, "keydown", "", 3), op(ON, "keydown", "", 4), op(ON_AT, "blur", "", 5), op(ON_SELECT, "blur", "", 6), op(ON_UP, "change", "", 7), op(ON_SELECT, "change", "", 8) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 5), tm.handlers.len);
    try tt.expectEqual(MODE_QUIET, tm.handlers[0].mode);
    try tt.expectEqual(MODE_UP | MODE_QUIET, tm.handlers[1].mode);
    try tt.expectEqual(@as(u8, 0), tm.handlers[2].mode);
    try tt.expectEqual(MODE_UP, tm.handlers[3].mode);
    try tt.expectEqual(MODE_UP, tm.handlers[4].mode);
}

test "handler modes: shape only when all handlers of the event are shape" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("input", 0), op(ON_SHAPE, "click", "", 1), op(ON_SHAPE, "keydown", "", 2), op(ON_SHAPE, "keydown", "", 3), op(ON_SHAPE, "blur", "", 4), op(ON, "blur", "", 5), op(ON_SHAPE, "input", "", 6), op(ON_AT, "input", "", 7) });
    const tm = out.list.items[r];
    try tt.expectEqual(@as(usize, 4), tm.handlers.len);
    try tt.expectEqual(MODE_SHAPE, tm.handlers[0].mode);
    try tt.expectEqual(MODE_SHAPE, tm.handlers[1].mode);
    try tt.expectEqual(@as(u8, 0), tm.handlers[2].mode);
    try tt.expectEqual(@as(u8, 0), tm.handlers[3].mode);
}

test "each with a selection: a slot with the selected key hole and the item template" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("ul", 1), op(EACH_SEL, "", "", 3), el("li", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<ul><!----></ul>", tm.html);
    try tt.expectEqual(SLOT_EACH_SEL, tm.slots[0].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].text);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqualStrings("<li></li>", out.list.items[tm.slots[0].child].html);
    // A void element skips an each with a selection as one node.
    const v = try run(&out, &.{ el("p", 2), el("br", 1), op(EACH_SEL, "", "", 3), el("i", 0), op(TEXT_OF, "", "", 4) });
    try tt.expectEqualStrings("<p><br><!----></p>", out.list.items[v].html);
}

test "each with shared state: op EACH_SEL with n 1 gives a deps slot" {
    var out = Out{};
    defer out.deinit();
    var o = op(EACH_SEL, "", "", 3);
    o.n = 1;
    const r = try run(&out, &.{ el("ul", 1), o, el("li", 0) });
    const tm = out.list.items[r];
    try tt.expectEqual(SLOT_EACH_DEPS, tm.slots[0].kind);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].text);
    try tt.expectEqualStrings("<li></li>", out.list.items[tm.slots[0].child].html);
}

test "a subscription is not a DOM node; void children are skipped" {
    var out = Out{};
    defer out.deinit();
    const r = try run(&out, &.{ el("p", 3), op(SUB, "every", "10", 9), op(TEXT_OF, "", "", 1), el("br", 1), op(TEXT, "lost", "", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<p><!----><br></p>", tm.html);
    try tt.expectEqualSlices(u32, &.{ 2, 0, 0, 1, 0 }, tm.refs);
    try tt.expectEqual(@as(usize, 1), tm.subs.len);
    try tt.expectEqualStrings("10", tm.subs[0].arg.s);
}

test "a gate before an each makes it a gated each slot; before another node, a gated part" {
    var out = Out{};
    defer out.deinit();
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    var gate2 = gate;
    gate2.n = GATE_N + 1;
    const r = try run(&out, &.{ el("div", 3), gate, op(EACH, "", "", 3), el("p", 0), gate2, el("p", 1), op(TEXT_OF, "", "", 4), op(EACH, "", "", 5), el("b", 0) });
    const tm = out.list.items[r];
    try tt.expectEqualStrings("<div><!----><!----><!----></div>", tm.html);
    try tt.expectEqual(@as(usize, 3), tm.slots.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[0].kind);
    try tt.expect(tm.slots[0].gated);
    try tt.expectEqual(@as(u32, 70), tm.slots[0].diff);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqual(SLOT_GATE, tm.slots[1].kind);
    try tt.expectEqual(@as(u32, 71), tm.slots[1].diff);
    try tt.expectEqual(@as(usize, 1), out.list.items[tm.slots[1].child].holes.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[2].kind);
    try tt.expect(!tm.slots[2].gated);
}

test "without the gate engine a gate is transparent: its child compiles in its place" {
    var out = OutN{};
    defer out.deinit();
    var gate = op(EACH_SEL, "", "", 0);
    gate.n = GATE_N;
    var gate2 = gate;
    gate2.n = GATE_N + 1;
    const gated = [_]TOp{ el("div", 2), gate, op(EACH, "", "", 3), el("p", 0), gate2, el("p", 1), op(TEXT_OF, "", "", 4) };
    const plain = [_]TOp{ el("div", 2), op(EACH, "", "", 3), el("p", 0), el("p", 1), op(TEXT_OF, "", "", 4) };
    const r = try CN.compile(tt.allocator, &gated, &.{}, &out, OutN.add);
    var out2 = OutN{};
    defer out2.deinit();
    const r2 = try CN.compile(tt.allocator, &plain, &.{}, &out2, OutN.add);
    const tm = out.list.items[r];
    const tm2 = out2.list.items[r2];
    try tt.expectEqualStrings("<div><!----><p><!----></p></div>", tm.html);
    try tt.expectEqualStrings(tm2.html, tm.html);
    try tt.expectEqual(@as(usize, 1), tm.slots.len);
    try tt.expectEqual(SLOT_EACH, tm.slots[0].kind);
    try tt.expect(!tm.slots[0].gated);
    try tt.expectEqual(@as(u32, 3), tm.slots[0].keys);
    try tt.expectEqual(tm2.holes.len, tm.holes.len);
    try tt.expectEqual(out2.list.items.len, out.list.items.len);
}
