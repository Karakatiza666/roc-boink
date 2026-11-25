//! Probes T4 and T4w of docs/TEMPLATE_TARGETS.md 5.2: the macOS op stream on Linux.
//!
//! The shared engine (hostlib/engine, unchanged) with `.tree` output and a recording `H`.
//! A fake Roc: a function is a number, the model is Zig state. Each op the engine gives
//! is one record (TEMPLATE with prototypes, CLONE, TEXT, ATTR, PROP, BOOL, STYLE, ON, SUB,
//! UNSUB, MOVE, REMOVE). A replayer applies the records to a retained tree and prints a
//! canonical dump; the test compares it after each step with a reference render of the
//! fixture model. Results: RESULTS.md next to this file.
//!
//! Fixtures (op lists as Template.lower gives them, written by hand as in
//! hostlib/engine/compile_tree_test.zig):
//! - counter: examples/counter.roc shape (2 buttons, 1 text hole);
//! - todos: the TodoMVC row of examples/todomvc_tpl/TodoMvc.boink:60-70 (3 handlers);
//! - window: Html.each_window (packages/html/Html.roc:376-387 over
//!   packages/core/Lift.roc:279-371), its plan ported from Lift.roc:397-492.
//!
//! Run: experiments/boink-targets/macos-ops/run.sh

const std = @import("std");
const engine = @import("engine");
const compile = engine.compile;
const Engine = engine.Engine;

const tt = std.testing;
const NONE = compile.NONE;
/// Engine allocations (not leak-checked: the engine state lives to the end, as in a host).
const GPA = std.heap.page_allocator;

// ---------------------------------------------------------------------------
// Fake Roc values
// ---------------------------------------------------------------------------

/// Fake Roc strings and lists live in this arena until the end of the test.
var FA_STATE = std.heap.ArenaAllocator.init(std.heap.page_allocator);
const FA = FA_STATE.allocator();

fn oomF() noreturn {
    @panic("macos-ops: out of memory");
}

fn dupe(s: []const u8) []const u8 {
    return FA.dupe(u8, s) catch oomF();
}

fn fmt(comptime f: []const u8, args: anytype) []const u8 {
    return std.fmt.allocPrint(FA, f, args) catch oomF();
}

const TS = struct {
    s: []const u8 = "",
    pub fn len(t: TS) usize {
        return t.s.len;
    }
    pub fn incref(_: TS, _: usize) void {}
    pub fn decref(_: TS, _: anytype) void {}
};

fn List(comptime T: type) type {
    return struct {
        elements_ptr: ?[*]T = null,
        length: usize = 0,
        capacity_or_alloc_ptr: usize = 0,
        const L = @This();
        pub fn items(l: L) []T {
            return if (l.elements_ptr) |p| p[0..l.length] else &.{};
        }
        pub fn len(l: L) usize {
            return l.length;
        }
        pub fn fromSlice(s: []const T, _: anytype) L {
            return .{ .elements_ptr = @constCast(s.ptr), .length = s.len, .capacity_or_alloc_ptr = s.len };
        }
        pub fn incref(_: L, _: usize) void {}
        pub fn decref(_: L, _: anytype) void {}
    };
}

const TOp = struct { code: u8, n: u32 = 0, a: TS = .{}, b: TS = .{}, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
const TTemplate = struct { ops: List(TOp), gates: List(u32) = .{} };
const EnvList = List(u64);
const KeyList = List(TS);
const CallArg = struct { model: usize, env: EnvList, ev: TS, block: u32 };

fn tmplOf(ops: []const TOp) TTemplate {
    const own = FA.dupe(TOp, ops) catch oomF();
    return .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
}

fn keyList(keys: []const []const u8) KeyList {
    const out = FA.alloc(TS, keys.len) catch oomF();
    for (keys, out) |k, *o| o.* = .{ .s = k };
    return .{ .elements_ptr = out.ptr, .length = out.len, .capacity_or_alloc_ptr = out.len };
}

// Op builders, as Template.lower makes them.
fn el(tag: []const u8, n: u32) TOp {
    return .{ .code = compile.EL, .a = .{ .s = tag }, .n = n };
}
fn static(name: []const u8, value: []const u8) TOp {
    return .{ .code = compile.STATIC, .a = .{ .s = name }, .b = .{ .s = value } };
}
fn hole(code: u8, name: []const u8, f: u32) TOp {
    return .{ .code = code, .a = .{ .s = name }, .text = f };
}
fn txt(s: []const u8) TOp {
    return .{ .code = compile.TEXT, .a = .{ .s = s } };
}
fn textOf(f: u32) TOp {
    return .{ .code = compile.TEXT_OF, .text = f };
}
/// A handler: code 20 + mode (1 up, 4 shape).
fn on(event: []const u8, mode: u8, f: u32) TOp {
    return .{ .code = compile.ON + mode, .a = .{ .s = event }, .act = f };
}
fn each(keys: u32) TOp {
    return .{ .code = compile.EACH, .keys = keys };
}
fn show(f: u32) TOp {
    return .{ .code = compile.SHOW, .text = f };
}
fn switchOp(f: u32, branch: u32) TOp {
    return .{ .code = compile.SWITCH, .text = f, .branch = branch };
}

/// Function numbers: the hundreds give the kind of call.
const K_TEXT = 100;
const K_KEYS = 200;
const K_BRANCH = 300;
const K_ACT = 400;

// ---------------------------------------------------------------------------
// The op records and the replayer (the T4 sink)
// ---------------------------------------------------------------------------

pub const Code = enum(u8) { TEMPLATE, CLONE, TEXT, ATTR, PROP, BOOL, STYLE, ON, SUB, UNSUB, MOVE, REMOVE };
const NCODES = @intFromEnum(Code.REMOVE) + 1;

/// One op. CLONE: a template, b base, c before. TEXT: a node, s. ATTR..STYLE: a node, b the
/// attribute index, s (BOOL: c the flag). ON: a node, b block handle, c handler index, s
/// event. SUB: a node, b block handle, c index, s kind. UNSUB: b block handle, c index.
/// MOVE: a first, b last, c before. REMOVE: a first, b last.
const Rec = struct { code: Code, a: u32 = 0, b: u32 = 0, c: u32 = 0, s: []const u8 = "" };

const PKind = compile.ProtoKind;
const PAttr = struct { code: u8, name: []const u8, value: []const u8 };
const Proto = struct { kind: PKind, parent: u32, name: []const u8, attrs: []PAttr };

const Node = struct {
    kind: PKind,
    name: []const u8,
    /// Attribute values; null: not written yet (a hole) or false (BOOL).
    attrs: []PAttr,
    set: []bool,
    kids: std.ArrayList(u32) = .empty,
    parent: u32,
    live: bool = true,
};

/// The retained tree that the records build. Node handle 0 is the root container.
const Replay = struct {
    tmpls: std.ArrayList([]Proto) = .empty,
    nodes: std.ArrayList(?Node) = .empty,

    fn init() Replay {
        var r = Replay{};
        r.nodes.append(GPA, Node{ .kind = .element, .name = "#root", .attrs = &.{}, .set = &.{}, .parent = NONE }) catch oomF();
        return r;
    }

    fn node(r: *Replay, h: u32) *Node {
        if (h >= r.nodes.items.len or r.nodes.items[h] == null) std.debug.panic("replay: no node {d}", .{h});
        return &r.nodes.items[h].?;
    }

    fn put(r: *Replay, h: u32, n: Node) void {
        while (r.nodes.items.len <= h) r.nodes.append(GPA, null) catch oomF();
        if (r.nodes.items[h] != null) std.debug.panic("replay: node {d} is in use", .{h});
        r.nodes.items[h] = n;
    }

    fn indexIn(r: *Replay, p: u32, h: u32) usize {
        for (r.node(p).kids.items, 0..) |k, i| if (k == h) return i;
        std.debug.panic("replay: node {d} is not a child of {d}", .{ h, p });
    }

    /// Insert `h` into the parent of `before`, before it (NONE: at the end of the root).
    fn insertBefore(r: *Replay, h: u32, before: u32) void {
        if (before == NONE) {
            r.node(h).parent = 0;
            r.node(0).kids.append(GPA, h) catch oomF();
            return;
        }
        const p = r.node(before).parent;
        const at = r.indexIn(p, before);
        r.node(h).parent = p;
        r.node(p).kids.insert(GPA, at, h) catch oomF();
    }

    fn drop(r: *Replay, h: u32) void {
        const n = r.node(h);
        for (n.kids.items) |k| r.drop(k);
        n.kids.deinit(GPA);
        r.nodes.items[h] = null;
    }

    /// Take the sibling range first..last out of its parent.
    fn takeRange(r: *Replay, first: u32, last: u32) []u32 {
        const p = r.node(first).parent;
        const i = r.indexIn(p, first);
        const j = r.indexIn(p, last);
        const kids = &r.node(p).kids;
        const out = FA.dupe(u32, kids.items[i .. j + 1]) catch oomF();
        kids.replaceRange(GPA, i, j + 1 - i, &.{}) catch oomF();
        return out;
    }

    fn apply(r: *Replay, rec: Rec) void {
        switch (rec.code) {
            .TEMPLATE => {},
            .CLONE => {
                const protos = r.tmpls.items[rec.a];
                for (protos, 0..) |p, k| {
                    const attrs = FA.dupe(PAttr, p.attrs) catch oomF();
                    const set = FA.alloc(bool, attrs.len) catch oomF();
                    for (attrs, set) |a, *s| s.* = a.code == compile.STATIC;
                    const h = rec.b + @as(u32, @intCast(k));
                    r.put(h, .{ .kind = p.kind, .name = p.name, .attrs = attrs, .set = set, .parent = NONE });
                    if (p.parent == NONE) {
                        r.insertBefore(h, rec.c);
                    } else {
                        r.node(h).parent = rec.b + p.parent;
                        r.node(rec.b + p.parent).kids.append(GPA, h) catch oomF();
                    }
                }
            },
            .TEXT => r.node(rec.a).name = rec.s,
            .ATTR, .PROP, .STYLE => {
                const n = r.node(rec.a);
                n.attrs[rec.b].value = rec.s;
                n.set[rec.b] = true;
            },
            .BOOL => r.node(rec.a).set[rec.b] = rec.c != 0,
            .ON, .SUB, .UNSUB => {},
            .MOVE => {
                const range = r.takeRange(rec.a, rec.b);
                for (range) |h| r.insertBefore(h, rec.c);
            },
            .REMOVE => {
                const range = r.takeRange(rec.a, rec.b);
                for (range) |h| r.drop(h);
            },
        }
    }

    fn dumpNode(r: *Replay, out: *std.ArrayList(u8), h: u32) void {
        const n = r.node(h);
        switch (n.kind) {
            .element => {
                out.appendSlice(GPA, "<") catch oomF();
                out.appendSlice(GPA, n.name) catch oomF();
                dumpAttrs(out, n.attrs, n.set);
                out.appendSlice(GPA, ">") catch oomF();
                for (n.kids.items) |k| r.dumpNode(out, k);
                out.appendSlice(GPA, "</") catch oomF();
                out.appendSlice(GPA, n.name) catch oomF();
                out.appendSlice(GPA, ">") catch oomF();
            },
            .text, .hole_text => out.appendSlice(GPA, n.name) catch oomF(),
            else => {},
        }
    }

    fn dump(r: *Replay) []const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (r.node(0).kids.items) |k| r.dumpNode(&out, k);
        return out.items;
    }
};

/// The canonical attribute form: `name="v"`, a STYLE hole `style:name="v"`, a true BOOL `name`.
fn dumpAttrs(out: *std.ArrayList(u8), attrs: []const PAttr, set: []const bool) void {
    for (attrs, set) |a, s| {
        if (!s) continue;
        out.appendSlice(GPA, " ") catch oomF();
        if (a.code == compile.STYLE) out.appendSlice(GPA, "style:") catch oomF();
        out.appendSlice(GPA, a.name) catch oomF();
        if (a.code == compile.BOOL) continue;
        out.appendSlice(GPA, "=\"") catch oomF();
        out.appendSlice(GPA, a.value) catch oomF();
        out.appendSlice(GPA, "\"") catch oomF();
    }
}

// ---------------------------------------------------------------------------
// The recording host. `Fix` is a fixture: `text`, `keys`, `branch`, `act`.
// ---------------------------------------------------------------------------

fn Recorder(comptime Fix: type) type {
    return struct {
        pub var RECS: std.ArrayList(Rec) = .empty;
        pub var REPLAY: Replay = undefined;
        /// The env of the running call (item places, outer first).
        pub var ENVNOW: []const u64 = &.{};

        fn rec(r: Rec) void {
            RECS.append(GPA, r) catch oomF();
        }

        const EMPTY = TS{};

        pub const H = struct {
            pub const RocStr = TS;
            pub const Callable = u32;
            pub const EnvList = List(u64);
            pub const KeyList = List(TS);
            pub const BoolList = List(bool);
            pub const CallArg = struct { model: usize, env: List(u64), ev: TS, block: u32 };
            pub const PairArg = struct { old: usize, new: usize, env: List(u64), map: List(u64) };
            pub const RocTemplate = TTemplate;
            pub const Op = TOp;
            pub const Model = usize;
            pub const no_model: usize = 0;
            pub const no_ev = TS{};
            pub const roc_host: u8 = 0;
            pub const gpa = GPA;

            pub const output = compile.Output.tree;
            pub const gates = false;
            pub const sets = false;
            pub const debug = false;
            pub const check_default = false;
            pub const style_groups = false;
            /// As the DVUI tree host: a mount writes a false boolean hole too.
            pub const mount_writes_false = true;
            pub const empty_str = &EMPTY;
            pub const hint_quiet = "";
            pub const hint_shape = "";
            pub const hint_gate = "";

            pub fn box(m: usize) usize {
                return m;
            }
            pub fn increfModel(_: usize) void {}
            pub fn slice(s: *const TS) []const u8 {
                return s.s;
            }
            pub fn strOf(s: *const TS) []const u8 {
                return s.s;
            }
            pub fn rocStr(key: []const u8) TS {
                return .{ .s = dupe(key) };
            }
            pub fn dropStr(_: TS) void {}
            pub fn dropKeys(_: List(TS)) void {}
            pub fn callErased(f: u32, out: *anyopaque, arg: *anyopaque) void {
                switch (f / 100 * 100) {
                    K_TEXT => {
                        const a: *H.CallArg = @ptrCast(@alignCast(arg));
                        ENVNOW = a.env.items();
                        const o: *TS = @ptrCast(@alignCast(out));
                        o.* = .{ .s = Fix.text(f, a.env.items()) };
                    },
                    K_KEYS => {
                        const a: *H.CallArg = @ptrCast(@alignCast(arg));
                        const o: *List(TS) = @ptrCast(@alignCast(out));
                        const ks = keyList(Fix.keys(f, a.env.items()));
                        o.* = .{ .elements_ptr = ks.elements_ptr, .length = ks.length, .capacity_or_alloc_ptr = ks.capacity_or_alloc_ptr };
                    },
                    K_BRANCH => {
                        const key: *TS = @ptrCast(@alignCast(arg));
                        const o: *TTemplate = @ptrCast(@alignCast(out));
                        o.* = tmplOf(Fix.branch(f, key.s));
                    },
                    K_ACT => {
                        const a: *H.CallArg = @ptrCast(@alignCast(arg));
                        Fix.act(f, a.env.items(), a.ev.s);
                    },
                    else => std.debug.panic("macos-ops: no function {d}", .{f}),
                }
            }
            pub fn oom() noreturn {
                oomF();
            }
            pub fn fail(comptime msg: []const u8) noreturn {
                @panic(msg);
            }

            pub fn lowered(_: TTemplate) void {}
            pub fn sendTemplate(ti: u32, t: *const E.Tmpl) void {
                const d = t.describe(GPA) catch oomF();
                const protos = FA.alloc(Proto, d.descs.len) catch oomF();
                for (d.descs, protos) |pd, *p| {
                    const attrs = FA.alloc(PAttr, pd.attrs.len) catch oomF();
                    for (pd.attrs, attrs) |ad, *a| a.* = .{ .code = ad.code, .name = dupe(ad.name), .value = dupe(ad.value) };
                    p.* = .{ .kind = pd.kind, .parent = pd.parent, .name = dupe(pd.name), .attrs = attrs };
                }
                while (REPLAY.tmpls.items.len <= ti) REPLAY.tmpls.append(GPA, &.{}) catch oomF();
                REPLAY.tmpls.items[ti] = protos;
                rec(.{ .code = .TEMPLATE, .a = ti, .b = @intCast(protos.len) });
            }
            pub fn clone(ti: u32, base: u32, before: u32) void {
                rec(.{ .code = .CLONE, .a = ti, .b = base, .c = before });
            }
            pub fn writeHole(node: u32, h: *const E.Hole, value: []const u8, flag: bool) void {
                const code: Code = switch (h.kind) {
                    compile.HOLE_TEXT => .TEXT,
                    compile.HOLE_ATTR => .ATTR,
                    compile.HOLE_PROP => .PROP,
                    compile.HOLE_BOOL => .BOOL,
                    compile.HOLE_STYLE => .STYLE,
                    else => unreachable,
                };
                rec(.{ .code = code, .a = node, .b = h.attr, .c = @intFromBool(flag), .s = dupe(value) });
            }
            pub fn writeStyle(_: u32, _: u32, _: anytype) void {
                @panic("macos-ops: no style groups on .tree");
            }
            pub fn on(i: u32, hd: *const E.Compiler.Handler, k: u32) void {
                rec(.{ .code = .ON, .a = E.blk(i).base + hd.ref, .b = E.handleOf(i), .c = k, .s = hd.name });
            }
            pub fn sub(i: u32, sb: *const E.Compiler.Sub, k: u32) void {
                rec(.{ .code = .SUB, .a = E.blk(i).base + sb.ref, .b = E.handleOf(i), .c = k, .s = sb.kind.s });
            }
            pub fn unsub(i: u32, k: u32) void {
                rec(.{ .code = .UNSUB, .b = E.handleOf(i), .c = k });
            }
            pub fn move(i: u32, before: u32) void {
                rec(.{ .code = .MOVE, .a = E.firstNode(i), .b = E.lastNode(i), .c = before });
            }
            pub fn remove(i: u32) void {
                rec(.{ .code = .REMOVE, .a = E.firstNode(i), .b = E.lastNode(i) });
            }
            pub fn onFree(_: u32) void {}
            pub fn onWriteFrom(_: u32) void {}
            pub fn gateReady() bool {
                return false;
            }
            pub fn increfBefore() void {}
            pub fn beforeModel() usize {
                return 0;
            }
            pub fn actStart(_: u32, _: u8) u32 {
                return 0;
            }
            pub fn actEnd(_: u32) void {}
            pub fn refreshed() void {}
            pub fn checked() void {}
        };
        pub const E = Engine(H);

        /// The records of the last step.
        pub var FROM: usize = 0;

        pub fn start(ops: []const TOp) void {
            REPLAY = Replay.init();
            FROM = RECS.items.len;
            const root = E.addTemplates(tmplOf(ops));
            E.EPOCH = 1;
            if (E.mountBlock(root, NONE, .root, "", 0, NONE) != 0) @panic("root is not block 0");
            applyNew();
        }

        /// Apply the records of the last step to the replay tree.
        fn applyNew() void {
            for (RECS.items[FROM..]) |r| REPLAY.apply(r);
        }

        /// A write from outside the lists (a root handler), then the refresh.
        pub fn rootWrite(mode: E.Write) void {
            FROM = RECS.items.len;
            E.writeFrom(0);
            E.refreshAll(mode);
            applyNew();
        }

        /// Run the handler for `event` of block `i` (its template's handler list).
        pub fn fire(i: u32, event: []const u8, ev: []const u8) void {
            FROM = RECS.items.len;
            const t = E.tmpl(E.blk(i).tmpl);
            const n: u32 = for (t.handlers, 0..) |hd, k| {
                if (std.mem.eql(u8, hd.name, event)) break @intCast(k);
            } else std.debug.panic("no handler {s} on block {d}", .{ event, i });
            E.runActs(i, n, .{ .s = dupe(ev) }, false);
            applyNew();
        }

        /// The live item block of `key` in an each (any).
        pub fn itemBlock(key: []const u8) u32 {
            for (E.BLOCKS.items, 0..) |b, i| if (b.live and b.kind == .item and std.mem.eql(u8, b.key.items, key)) return @intCast(i);
            std.debug.panic("no item {s}", .{key});
        }

        /// The live part block whose parent is block `p`.
        pub fn partOf(p: u32) u32 {
            for (E.BLOCKS.items, 0..) |b, i| if (b.live and b.kind == .part and b.parent == p) return @intCast(i);
            std.debug.panic("no part under {d}", .{p});
        }

        pub fn count(code: Code) usize {
            var n: usize = 0;
            for (RECS.items[FROM..]) |r| n += @intFromBool(r.code == code);
            return n;
        }

        pub fn counts() [NCODES]usize {
            var c: [NCODES]usize = @splat(0);
            for (RECS.items[FROM..]) |r| c[@intFromEnum(r.code)] += 1;
            return c;
        }

        pub fn total() usize {
            return RECS.items.len - FROM;
        }
    };
}

fn printCounts(label: []const u8, c: [NCODES]usize, tot: usize) void {
    std.debug.print("| {s} | {d} |", .{ label, tot });
    for (c) |v| std.debug.print(" {d} |", .{v});
    std.debug.print("\n", .{});
}

fn printHeader(title: []const u8) void {
    std.debug.print("\n{s}\n| Step | Total |", .{title});
    for (0..NCODES) |i| std.debug.print(" {s} |", .{@tagName(@as(Code, @enumFromInt(i)))});
    std.debug.print("\n|---|---|", .{});
    for (0..NCODES) |_| std.debug.print("---|", .{});
    std.debug.print("\n", .{});
}

// ---------------------------------------------------------------------------
// Fixture: counter
// ---------------------------------------------------------------------------

const Counter = struct {
    var COUNT: i64 = 0;
    const F_COUNT = K_TEXT + 1;
    const A_DEC = K_ACT + 1;
    const A_INC = K_ACT + 2;

    const OPS = [_]TOp{
        el("div", 3),
        el("button", 1), on("click", 0, A_DEC), txt("-"),
        el("span", 1),   textOf(F_COUNT),
        el("button", 1), on("click", 0, A_INC), txt("+"),
    };

    fn text(f: u32, _: []const u64) []const u8 {
        if (f != F_COUNT) unreachable;
        return fmt("{d}", .{COUNT});
    }
    fn keys(_: u32, _: []const u64) []const []const u8 {
        unreachable;
    }
    fn branch(_: u32, _: []const u8) []const TOp {
        unreachable;
    }
    fn act(f: u32, _: []const u64, _: []const u8) void {
        COUNT += if (f == A_INC) 1 else -1;
    }
    fn render() []const u8 {
        return fmt("<div><button>-</button><span>{d}</span><button>+</button></div>", .{COUNT});
    }
};

test "T4 counter: the replayed dump equals the reference after each step" {
    const R = Recorder(Counter);
    printHeader("T4 counter: records per step");
    R.start(&Counter.OPS);
    try tt.expectEqualStrings(Counter.render(), R.REPLAY.dump());
    printCounts("mount", R.counts(), R.total());
    for ([_][]const u8{ "inc", "inc", "dec" }) |what| {
        // The handler order on the root: the first button's click is handler 0.
        const ev_block: u32 = 0;
        const t = R.E.tmpl(R.E.blk(ev_block).tmpl);
        const n: u32 = if (std.mem.eql(u8, what, "dec")) 0 else 1;
        R.FROM = R.RECS.items.len;
        R.E.runActs(ev_block, n, .{ .s = "" }, false);
        R.applyNew();
        _ = t;
        try tt.expectEqualStrings(Counter.render(), R.REPLAY.dump());
        printCounts(what, R.counts(), R.total());
    }
    try tt.expectEqual(@as(i64, 1), Counter.COUNT);
}

// ---------------------------------------------------------------------------
// Fixture: todos (TodoMVC row, examples/todomvc_tpl/TodoMvc.boink:60-70)
// ---------------------------------------------------------------------------

const Todos = struct {
    const Todo = struct { id: []const u8, title: []const u8, done: bool = false, editing: bool = false, draft: []const u8 = "" };
    var ITEMS: std.ArrayList(Todo) = .empty;
    var DRAFT: []const u8 = "";
    var NEXT: u64 = 0;

    const F_DRAFT = K_TEXT + 1;
    const F_LI_CLASS = K_TEXT + 2;
    const F_DONE = K_TEXT + 3;
    const F_TITLE = K_TEXT + 4;
    const F_EDITING = K_TEXT + 5;
    const F_EDRAFT = K_TEXT + 6;
    const F_KEYS = K_KEYS + 1;
    const A_DRAFT = K_ACT + 1;
    const A_TOGGLE = K_ACT + 2;
    const A_EDIT = K_ACT + 3;
    const A_DESTROY = K_ACT + 4;
    const A_KEY1 = K_ACT + 5;
    const A_KEY2 = K_ACT + 6;
    const A_BLUR = K_ACT + 7;

    const OPS = [_]TOp{
        el("div", 2),
        el("input", 0),     static("class", "new-todo"), hole(compile.PROP, "value", F_DRAFT), on("input", 0, A_DRAFT),
        el("ul", 1),        static("class", "todo-list"),
        each(F_KEYS),
        el("li", 2),        hole(compile.ATTR, "class", F_LI_CLASS),
        el("div", 3),       static("class", "view"),
        el("input", 0),     static("class", "toggle"), static("type", "checkbox"), hole(compile.BOOL, "checked", F_DONE), on("change", 0, A_TOGGLE),
        el("label", 1),     on("dblclick", 0, A_EDIT), textOf(F_TITLE),
        el("button", 0),    static("class", "destroy"), on("click", compile.MODE_UP, A_DESTROY),
        show(F_EDITING),
        el("input", 0),     static("class", "edit"), hole(compile.PROP, "value", F_EDRAFT), on("keydown", 0, A_KEY1), on("keydown", 0, A_KEY2), on("blur", 0, A_BLUR),
    };

    fn at(env: []const u64) *Todo {
        return &ITEMS.items[env[env.len - 1]];
    }
    fn text(f: u32, env: []const u64) []const u8 {
        return switch (f) {
            F_DRAFT => DRAFT,
            F_LI_CLASS => liClass(at(env).*),
            F_DONE => if (at(env).done) "1" else "",
            F_TITLE => at(env).title,
            F_EDITING => if (at(env).editing) "1" else "",
            F_EDRAFT => at(env).draft,
            else => unreachable,
        };
    }
    fn liClass(t: Todo) []const u8 {
        return if (t.done and t.editing) "completed editing" else if (t.done) "completed" else if (t.editing) "editing" else "";
    }
    fn keys(f: u32, _: []const u64) []const []const u8 {
        if (f != F_KEYS) unreachable;
        const out = FA.alloc([]const u8, ITEMS.items.len) catch oomF();
        for (ITEMS.items, out) |t, *o| o.* = t.id;
        return out;
    }
    fn branch(_: u32, _: []const u8) []const TOp {
        unreachable;
    }
    fn act(f: u32, env: []const u64, ev: []const u8) void {
        switch (f) {
            A_DRAFT => DRAFT = dupe(ev),
            A_TOGGLE => at(env).done = !at(env).done,
            A_EDIT => {
                at(env).editing = true;
                at(env).draft = at(env).title;
            },
            A_DESTROY => _ = ITEMS.orderedRemove(env[env.len - 1]),
            A_KEY1, A_KEY2 => {},
            A_BLUR => {
                at(env).editing = false;
                at(env).title = at(env).draft;
            },
            else => unreachable,
        }
    }
    fn add(n: usize) void {
        for (0..n) |_| {
            ITEMS.append(GPA, .{ .id = fmt("t{d}", .{NEXT}), .title = fmt("todo {d}", .{NEXT}) }) catch oomF();
            NEXT += 1;
        }
    }
    fn render() []const u8 {
        var out: std.ArrayList(u8) = .empty;
        out.appendSlice(GPA, fmt("<div><input class=\"new-todo\" value=\"{s}\"></input><ul class=\"todo-list\">", .{DRAFT})) catch oomF();
        for (ITEMS.items) |t| {
            out.appendSlice(GPA, fmt("<li class=\"{s}\"><div class=\"view\"><input class=\"toggle\" type=\"checkbox\"{s}></input><label>{s}</label><button class=\"destroy\"></button></div>", .{ liClass(t), if (t.done) " checked" else "", t.title })) catch oomF();
            if (t.editing) out.appendSlice(GPA, fmt("<input class=\"edit\" value=\"{s}\"></input>", .{t.draft})) catch oomF();
            out.appendSlice(GPA, "</li>") catch oomF();
        }
        out.appendSlice(GPA, "</ul></div>") catch oomF();
        return out.items;
    }
};

/// Mount stats of the records since `from`: clones, hole writes after a clone, writes of a
/// default value ("" or false), handlers.
const MountStats = struct { clone: usize = 0, writes: usize = 0, default_writes: usize = 0, on: usize = 0, total: usize = 0 };

fn mountStats(recs: []const Rec) MountStats {
    var s = MountStats{};
    for (recs) |r| {
        s.total += 1;
        switch (r.code) {
            .CLONE => s.clone += 1,
            .TEXT, .ATTR, .PROP, .STYLE => {
                s.writes += 1;
                if (r.s.len == 0) s.default_writes += 1;
            },
            .BOOL => {
                s.writes += 1;
                if (r.c == 0) s.default_writes += 1;
            },
            .ON => s.on += 1,
            else => {},
        }
    }
    return s;
}

fn printMount(label: []const u8, rows: usize, s: MountStats) void {
    std.debug.print("| {s} | {d} | {d} | {d} | {d} | {d} | {d} | {d:.1} % |\n", .{ label, rows, s.total, s.clone, s.writes, s.default_writes, s.on, @as(f64, @floatFromInt(s.on)) * 100.0 / @as(f64, @floatFromInt(s.total)) });
}

test "T4 todos: ops per mount of one row and of 1,000 rows; replay equals the reference" {
    const R = Recorder(Todos);
    printHeader("T4 todos: records per step");
    R.start(&Todos.OPS);
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("mount (0 rows)", R.counts(), R.total());

    // One row: an add from the root (as the new-todo submit does).
    Todos.add(1);
    R.rootWrite(.shape);
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("add 1 row", R.counts(), R.total());
    const one = mountStats(R.RECS.items[R.FROM..]);

    // 1,000 rows more in one write.
    Todos.add(1000);
    R.rootWrite(.shape);
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("add 1,000 rows", R.counts(), R.total());
    const thousand = mountStats(R.RECS.items[R.FROM..]);

    // Row events: toggle, edit (the show part mounts), blur (it goes), destroy.
    const row = R.itemBlock("t500");
    R.fire(row, "change", "true");
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("toggle row 500", R.counts(), R.total());
    R.fire(row, "dblclick", "");
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("edit row 500 (show mounts)", R.counts(), R.total());
    const edit = mountStats(R.RECS.items[R.FROM..]);
    R.fire(R.partOf(row), "blur", "");
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("blur row 500 (show goes)", R.counts(), R.total());
    R.fire(row, "click", "");
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("destroy row 500", R.counts(), R.total());

    // Reorder: the last row to the front.
    const last = Todos.ITEMS.pop().?;
    Todos.ITEMS.insert(GPA, 0, last) catch oomF();
    R.rootWrite(.full);
    try tt.expectEqualStrings(Todos.render(), R.REPLAY.dump());
    printCounts("move last row to front", R.counts(), R.total());

    std.debug.print("\nT4 todos: mount records (C1, C5)\n| Mount | Rows | Records | CLONE | Hole writes | of them default (\"\" or false) | ON | ON share |\n|---|---|---|---|---|---|---|---|\n", .{});
    printMount("1 row", 1, one);
    printMount("1,000 rows", 1000, thousand);
    printMount("edit part of 1 row", 1, edit);

    try tt.expectEqual(@as(usize, 1), one.clone);
    try tt.expectEqual(@as(usize, 3), one.on);
    try tt.expectEqual(@as(usize, 3000), thousand.on);
}

// ---------------------------------------------------------------------------
// Fixture: each_window (T4w)
// ---------------------------------------------------------------------------

const Pin = union(enum) { none, above: u64, below: u64 };
const Plan = struct { len: u64, start: u64, end: u64, stripe: u64, pin: Pin };
const Role = union(enum) { row: u64, gap: u64, fill };

fn Window(comptime variant: u8) type {
    return struct {
        pub const Win = struct { top: u64, height: u64, row: u64, overscan: u64, stripe: u64, focus: []const u8 = "", focus_at: u64 = 0 };
        pub var ROWS: std.ArrayList([]const u8) = .empty;
        pub var WIN: Win = undefined;

        const F_TOP = K_TEXT + 1;
        const F_ZERO = K_TEXT + 2;
        const F_PLACE = K_TEXT + 3;
        const F_BOTTOM = K_TEXT + 4;
        const F_GAP = K_TEXT + 5;
        const F_ROWID = K_TEXT + 6;
        const F_ROWTEXT = K_TEXT + 7;
        const F_FILL_KEYS = K_KEYS + 1;
        const F_WIN_KEYS = K_KEYS + 2;
        const B_WIN = K_BRANCH + 1;
        const A_SCROLL = K_ACT + 1;
        const A_PIN = K_ACT + 2;
        const A_UNPIN = K_ACT + 3;
        const SHAPE = compile.MODE_SHAPE;

        /// Html.each_window([id "box"], ...): the box, its scroll handler (mode 4), the top
        /// spacer, the fillers, the rows (a switch "r" row or "g" gap), the bottom spacer.
        pub const OPS = [_]TOp{
            el("div", 4),  static("id", "box"), on("scroll", SHAPE, A_SCROLL),
            el("div", 0),  static("class", "boink-spacer"), static("aria-hidden", "true"), hole(compile.STYLE, "height", F_TOP),
            each(F_FILL_KEYS),
            el("div", 0),  static("class", "boink-spacer"), static("aria-hidden", "true"), hole(compile.STYLE, "height", F_ZERO),
            each(F_WIN_KEYS),
            switchOp(F_PLACE, B_WIN),
            el("div", 0),  static("class", "boink-spacer"), static("aria-hidden", "true"), hole(compile.STYLE, "height", F_BOTTOM),
        };
        /// The row: `<p id={r}>{r}</p>` with the pin and unpin handlers (Lift.roc:318-339).
        const ROW = [_]TOp{ el("p", 1), hole(compile.ATTR, "id", F_ROWID), on("focusin", SHAPE, A_PIN), on("focusout", SHAPE, A_UNPIN), textOf(F_ROWTEXT) };
        const GAP = [_]TOp{ el("div", 0), static("class", "boink-spacer"), static("aria-hidden", "true"), hole(compile.STYLE, "height", F_GAP) };

        // The plan, ported from packages/core/Lift.roc:397-492.
        pub fn plan() Plan {
            const w = WIN;
            const len: u64 = ROWS.items.len;
            const row = if (w.row == 0) 1 else w.row;
            const first = w.top / row;
            const shown = (w.height + row - 1) / row + 1;
            const start = @min(first -| w.overscan, len);
            const end = @min(first + shown + w.overscan, len);
            const a = w.focus_at;
            var pin: Pin = .none;
            if (!(w.focus.len == 0 or (a >= start and a < end))) {
                if (a < len and std.mem.eql(u8, ROWS.items[a], w.focus)) pin = if (a < start) .{ .above = a } else .{ .below = a };
            }
            return .{ .len = len, .start = start, .end = end, .stripe = w.stripe, .pin = pin };
        }
        fn gapCount(n: u64, stripe: u64) u64 {
            const st = if (stripe == 0) 1 else stripe;
            return if (n == 0) 0 else (n - 1) % st + 1;
        }
        fn fillCount(first: u64, stripe: u64) u64 {
            const st = if (stripe == 0) 1 else stripe;
            return (first + st - 1) % st;
        }
        fn role(p: Plan, k: u64) Role {
            switch (p.pin) {
                .none => return .{ .row = p.start + k },
                .above => |i| {
                    const gap = p.start - i - 1;
                    const g = gapCount(gap, p.stripe);
                    if (k == 0) return .{ .row = i };
                    if (k <= g) return if (k == 1) .{ .gap = gap } else .fill;
                    return .{ .row = p.start + k - 1 - g };
                },
                .below => |i| {
                    const gap = i - p.end;
                    const g = gapCount(gap, p.stripe);
                    const m = p.end - p.start;
                    if (k < m) return .{ .row = p.start + k };
                    if (k < m + g) return if (k == m) .{ .gap = gap } else .fill;
                    return .{ .row = i };
                },
            }
        }
        fn firstOf(p: Plan) u64 {
            return switch (p.pin) {
                .above => |i| i,
                else => p.start,
            };
        }
        fn after(p: Plan) u64 {
            return switch (p.pin) {
                .below => |i| p.len - i - 1,
                else => p.len - p.end,
            };
        }
        pub fn winKeys(p: Plan) []const []const u8 {
            var out: std.ArrayList([]const u8) = .empty;
            const gapKeys = struct {
                fn f(o: *std.ArrayList([]const u8), n: u64, stripe: u64) void {
                    const g = gapCount(n, stripe);
                    if (g == 0) return;
                    o.append(FA, fmt("\x01gap {d}", .{n})) catch oomF();
                    for (1..g) |j| o.append(FA, fmt("\x01fill {d}", .{j})) catch oomF();
                }
            }.f;
            switch (p.pin) {
                .above => |i| {
                    out.append(FA, ROWS.items[i]) catch oomF();
                    gapKeys(&out, p.start - i - 1, p.stripe);
                },
                else => {},
            }
            for (ROWS.items[p.start..p.end]) |r| out.append(FA, r) catch oomF();
            switch (p.pin) {
                .below => |i| {
                    gapKeys(&out, i - p.end, p.stripe);
                    out.append(FA, ROWS.items[i]) catch oomF();
                },
                else => {},
            }
            return out.items;
        }

        fn rowAt(env: []const u64) u64 {
            return switch (role(plan(), env[env.len - 1])) {
                .row => |i| i,
                else => @panic("each_window: a spacer is not a row"),
            };
        }

        /// The px of `n` rows, as Lift.roc writes it; variant 1 (row = 1) gives the row count.
        fn px(n: u64) []const u8 {
            return fmt("{d}px", .{n * WIN.row});
        }

        pub fn text(f: u32, env: []const u64) []const u8 {
            return switch (f) {
                F_TOP => px(firstOf(plan())),
                F_ZERO => "0px",
                F_BOTTOM => px(after(plan())),
                F_PLACE => switch (role(plan(), env[env.len - 1])) {
                    .row => "r",
                    else => "g",
                },
                F_GAP => switch (role(plan(), env[env.len - 1])) {
                    .gap => |n| px(n),
                    else => "0px",
                },
                F_ROWID, F_ROWTEXT => ROWS.items[rowAt(env)],
                else => unreachable,
            };
        }
        pub fn keys(f: u32, _: []const u64) []const []const u8 {
            const p = plan();
            return switch (f) {
                F_WIN_KEYS => winKeys(p),
                F_FILL_KEYS => blk: {
                    const n = fillCount(firstOf(p), WIN.stripe);
                    const out = FA.alloc([]const u8, n) catch oomF();
                    for (out, 0..) |*o, i| o.* = fmt("{d}", .{i});
                    break :blk out;
                },
                else => unreachable,
            };
        }
        pub fn branch(f: u32, key: []const u8) []const TOp {
            if (f != B_WIN) unreachable;
            return if (std.mem.eql(u8, key, "g")) &GAP else &ROW;
        }
        pub fn act(f: u32, env: []const u64, ev: []const u8) void {
            switch (f) {
                A_SCROLL => {
                    var it = std.mem.splitScalar(u8, ev, ' ');
                    const t = std.fmt.parseInt(u64, it.next().?, 10) catch unreachable;
                    const h = std.fmt.parseInt(u64, it.next().?, 10) catch unreachable;
                    WIN.top = t;
                    if (h > 0) WIN.height = h;
                },
                A_PIN => {
                    const i = rowAt(env);
                    WIN.focus = ROWS.items[i];
                    WIN.focus_at = i;
                },
                A_UNPIN => if (WIN.focus_at == rowAt(env)) {
                    WIN.focus = "";
                },
                else => unreachable,
            }
        }

        /// The reference render of the model (the static render of Html.each_window).
        pub fn render() []const u8 {
            const p = plan();
            const sp = "<div class=\"boink-spacer\" aria-hidden=\"true\" style:height=\"{s}\"></div>";
            var out: std.ArrayList(u8) = .empty;
            out.appendSlice(GPA, "<div id=\"box\">") catch oomF();
            out.appendSlice(GPA, fmt(sp, .{px(firstOf(p))})) catch oomF();
            for (0..fillCount(firstOf(p), WIN.stripe)) |_| out.appendSlice(GPA, fmt(sp, .{"0px"})) catch oomF();
            for (winKeys(p), 0..) |_, k| switch (role(p, k)) {
                .row => |i| out.appendSlice(GPA, fmt("<p id=\"{s}\">{s}</p>", .{ ROWS.items[i], ROWS.items[i] })) catch oomF(),
                .gap => |n| out.appendSlice(GPA, fmt(sp, .{px(n)})) catch oomF(),
                .fill => out.appendSlice(GPA, fmt(sp, .{"0px"})) catch oomF(),
            };
            out.appendSlice(GPA, fmt(sp, .{px(after(p))})) catch oomF();
            out.appendSlice(GPA, "</div>") catch oomF();
            return out.items;
        }

        pub fn reset(n: usize, win: Win) void {
            ROWS = .empty;
            for (0..n) |i| ROWS.append(GPA, fmt("r{d}", .{i})) catch oomF();
            WIN = win;
            _ = variant;
        }
    };
}

/// `win_rows` and `win_spacers` of packages/html/Html.roc:672-683, on a dump.
fn winRows(dump: []const u8) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.splitSequence(u8, dump, "<p id=\"");
    _ = it.next();
    while (it.next()) |p| {
        if (out.items.len > 0) out.append(FA, ' ') catch oomF();
        out.appendSlice(FA, p[0..std.mem.indexOfScalar(u8, p, '"').?]) catch oomF();
    }
    return out.items;
}
fn winSpacers(dump: []const u8) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.splitSequence(u8, dump, "height=\"");
    _ = it.next();
    while (it.next()) |p| {
        if (out.items.len > 0) out.append(FA, ' ') catch oomF();
        out.appendSlice(FA, p[0..std.mem.indexOfScalar(u8, p, '"').?]) catch oomF();
    }
    return out.items;
}

/// What a table adapter can read from the records of a step, with no px parse: the
/// row items mounted and removed, and the values that carry "px".
const WinStep = struct { px_writes: usize = 0, spacer_clones: usize = 0, row_clones: usize = 0, removes: usize = 0, moves: usize = 0, on: usize = 0, total: usize = 0 };

fn winStep(comptime R: type, row_tmpl: ?u32) WinStep {
    var s = WinStep{};
    for (R.RECS.items[R.FROM..]) |r| {
        s.total += 1;
        switch (r.code) {
            .STYLE => if (std.mem.endsWith(u8, r.s, "px")) {
                s.px_writes += 1;
            },
            .CLONE => {
                if (row_tmpl != null and r.a == row_tmpl.?) s.row_clones += 1 else if (R.REPLAY.tmpls.items[r.a].len == 1 and R.REPLAY.tmpls.items[r.a][0].kind == .element and std.mem.eql(u8, R.REPLAY.tmpls.items[r.a][0].name, "div")) s.spacer_clones += 1;
            },
            .REMOVE => s.removes += 1,
            .MOVE => s.moves += 1,
            .ON => s.on += 1,
            else => {},
        }
    }
    return s;
}

/// The template index of the row branch ("r"): the one template whose root is `p`.
fn rowTemplate(comptime R: type) ?u32 {
    for (R.REPLAY.tmpls.items, 0..) |protos, ti| if (protos.len > 0 and std.mem.eql(u8, protos[0].name, "p")) return @intCast(ti);
    return null;
}

test "T4w window, 100 rows: the replay gives the rows and spacers of the Html.roc expects" {
    const W = Window(0);
    const R = Recorder(W);
    W.reset(100, .{ .top = 0, .height = 30, .row = 10, .overscan = 2, .stripe = 2 });
    R.start(&W.OPS);
    var d = R.REPLAY.dump();
    try tt.expectEqualStrings(W.render(), d);
    // packages/html/Html.roc:684-697.
    try tt.expectEqualStrings("r0 r1 r2 r3 r4 r5", winRows(d));
    try tt.expectEqualStrings("0px 0px 940px", winSpacers(d));
    R.fire(0, "scroll", "200 30");
    d = R.REPLAY.dump();
    try tt.expectEqualStrings(W.render(), d);
    try tt.expectEqualStrings("r18 r19 r20 r21 r22 r23 r24 r25", winRows(d));
    try tt.expectEqualStrings("180px 0px 740px", winSpacers(d));
    R.fire(0, "scroll", "210 30");
    d = R.REPLAY.dump();
    try tt.expectEqualStrings(W.render(), d);
    try tt.expectEqualStrings("r19 r20 r21 r22 r23 r24 r25 r26", winRows(d));
    try tt.expectEqualStrings("190px 730px", winSpacers(d));
    // Html.roc:700-705: a one-row scroll gives 7 writes (TestHost counts the spacer and row writes).
    // Html.roc:707-726: the focused row is pinned when it scrolls out.
    R.fire(R.partOf(R.itemBlock("r20")), "focusin", "");
    R.fire(0, "scroll", "600 30");
    d = R.REPLAY.dump();
    try tt.expectEqualStrings(W.render(), d);
    try tt.expectEqualStrings("r20 r58 r59 r60 r61 r62 r63 r64 r65", winRows(d));
    try tt.expectEqualStrings("200px 0px 370px 340px", winSpacers(d));
    R.fire(0, "scroll", "0 30");
    d = R.REPLAY.dump();
    try tt.expectEqualStrings(W.render(), d);
    try tt.expectEqualStrings("r0 r1 r2 r3 r4 r5 r20", winRows(d));
    try tt.expectEqualStrings("0px 0px 140px 0px 790px", winSpacers(d));
    R.fire(R.partOf(R.itemBlock("r20")), "focusout", "");
    d = R.REPLAY.dump();
    try tt.expectEqualStrings(W.render(), d);
    try tt.expectEqualStrings("r0 r1 r2 r3 r4 r5", winRows(d));
    try tt.expectEqualStrings("0px 0px 940px", winSpacers(d));
}

/// The 100,000-row probe: one step, its records, and the check against the reference.
fn winProbe(comptime variant: u8, comptime title: []const u8, win: Window(variant).Win, scrolls: []const []const u8) !void {
    const W = Window(variant);
    const R = Recorder(W);
    W.reset(100_000, win);
    std.debug.print("\n{s}\n| Step | start | count (rows in sight) | len | Records | CLONE row | CLONE spacer or filler | REMOVE | MOVE | ON | STYLE px writes | top spacer | bottom spacer |\n|---|---|---|---|---|---|---|---|---|---|---|---|---|\n", .{title});
    const Show = struct {
        fn step(label: []const u8) !void {
            const d = R.REPLAY.dump();
            try tt.expectEqualStrings(W.render(), d);
            const p = W.plan();
            const s = winStep(R, rowTemplate(R));
            const sp = winSpacers(d);
            var it = std.mem.splitScalar(u8, sp, ' ');
            const top = it.next() orelse "";
            var bottom: []const u8 = top;
            while (it.next()) |b| bottom = b;
            std.debug.print("| {s} | {d} | {d} | {d} | {d} | {d} | {d} | {d} | {d} | {d} | {d} | {s} | {s} |\n", .{ label, p.start, p.end - p.start, p.len, s.total, s.row_clones, s.spacer_clones, s.removes, s.moves, s.on, s.px_writes, top, bottom });
            // The row count in sight equals the row blocks the replay holds.
            var rows: usize = 0;
            var spl = std.mem.splitSequence(u8, d, "<p id=");
            _ = spl.next();
            while (spl.next()) |_| rows += 1;
            const pinned: usize = if (p.pin == .none) 0 else 1;
            try tt.expectEqual(@as(usize, @intCast(p.end - p.start)) + pinned, rows);
        }
    };
    R.start(&W.OPS);
    try Show.step("mount");
    for (scrolls) |ev| {
        R.fire(0, "scroll", ev);
        try Show.step(fmt("scroll {s}", .{ev}));
    }
    // Insert one row above the window (index 10), then one in the window.
    const p0 = W.plan();
    W.ROWS.insert(GPA, 10, "new-a") catch oomF();
    R.rootWrite(.full);
    try Show.step("insert at 10 (above)");
    W.ROWS.insert(GPA, @intCast(p0.start + 3), "new-b") catch oomF();
    R.rootWrite(.full);
    try Show.step(fmt("insert at {d} (in sight)", .{p0.start + 3}));
    // Remove one row above, one in the window.
    _ = W.ROWS.orderedRemove(10);
    R.rootWrite(.full);
    try Show.step("remove at 10 (above)");
    _ = W.ROWS.orderedRemove(@intCast(p0.start + 3));
    R.rootWrite(.full);
    try Show.step(fmt("remove at {d} (in sight)", .{p0.start + 3}));
    // Pin a row, scroll it out.
    R.fire(R.partOf(R.itemBlock(W.ROWS.items[@intCast(W.plan().start + 2)])), "focusin", "");
    R.fire(0, "scroll", scrolls[0]);
    try Show.step("focusin, then scroll back (pinned)");
    R.fire(R.partOf(R.itemBlock(W.WIN.focus)), "focusout", "");
    try Show.step("focusout");
    // Filter: keep every third row.
    var kept: std.ArrayList([]const u8) = .empty;
    for (W.ROWS.items, 0..) |r, i| if (i % 3 == 0) kept.append(GPA, r) catch oomF();
    W.ROWS = kept;
    R.rootWrite(.full);
    try Show.step("filter: every 3rd row");
}

test "T4w window, 100,000 rows of 10 px (Html.each_window today)" {
    try winProbe(2, "T4w today: 100,000 rows of 10 px, box 300 px, overscan 4, stripe 2", .{ .top = 0, .height = 300, .row = 10, .overscan = 4, .stripe = 2 }, &.{ "500000 300", "500010 300", "500050 300", "999700 300" });
}

test "T4w variant: row = 1 and stripe = 1 (the scroll event in rows): spacers give the start index and the count after" {
    try winProbe(1, "T4w variant: 100,000 rows, row = 1, box 30 rows, overscan 4, stripe 1", .{ .top = 0, .height = 30, .row = 1, .overscan = 4, .stripe = 1 }, &.{ "50000 30", "50001 30", "50005 30", "99970 30" });
}
