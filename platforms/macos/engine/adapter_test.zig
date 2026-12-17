//! The T4 replay on the macOS adapter (docs/TEMPLATE_TARGETS.md T13), on Linux.
//!
//! `Adapter(Fake(Fix))` is the adapter of `adapter.zig` with a fake Roc: a function is a
//! number, the model is Zig state, op lists are written by hand as `Template.lower`
//! gives them (as the retired T4 probe did, see docs/TEMPLATE_TARGETS.md). The replayer
//! reads only the op buffer, as the Swift applier will: TEMPLATE with its PROTO,
//! ATTRDEF, HANDLER and SLOT records, then CLONE, the writes, SUB, MOVE, REMOVE. It
//! builds a retained tree and prints a canonical dump, which the test compares with a
//! reference render of the fixture model after each step.
//!
//! Events go the way Swift sends them (C5): a node of the replay tree, an event name,
//! the HANDLER record of the node's proto in its template, the block handle of the
//! node's CLONE: `dispatch(block, handler, data)`. There is no ON record.
//!
//! Gates: counter and todos replays equal the reference after every step; C2 (each
//! list row is the handle range of its CLONE; MOVE and REMOVE stay in it); C5 (1,000
//! todos rows with 3 handlers each: 0 ON records, and the events of row 500 still
//! reach their handlers); stage 1 timers and failed replies; C3 (T13b: the windowed list
//! of `Mac.each_window` over 100 and 100,000 rows, the T4w steps: the table read from
//! the records has the list's length, the window's start index and row count, each
//! mounted row at its index, and no value in px). LW4: the same table checks on the op
//! list that boink gives for `{#each rows as r (r) window={win}}` on the macOS target
//! (tests/boink/target_macos_window/Rows.roc, read when the test compiles).
const std = @import("std");
const adapter = @import("adapter.zig");
const ops = @import("ops.zig");
const compile = adapter.compile;

const tt = std.testing;
const NONE = compile.NONE;
/// Engine and fake Roc allocations (not leak-checked: the state lives to the end, as in a host).
const GPA = std.heap.page_allocator;

var FA_STATE = std.heap.ArenaAllocator.init(std.heap.page_allocator);
const FA = FA_STATE.allocator();

fn oomF() noreturn {
    @panic("adapter test: out of memory");
}
fn dupe(s: []const u8) []const u8 {
    return FA.dupe(u8, s) catch oomF();
}
fn fmt(comptime f: []const u8, args: anytype) []const u8 {
    return std.fmt.allocPrint(FA, f, args) catch oomF();
}

// ---------------------------------------------------------------------------
// Fake Roc values (as the T4 probe)
// ---------------------------------------------------------------------------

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
            const own = FA.dupe(T, s) catch oomF();
            return .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len };
        }
        pub fn incref(_: L, _: usize) void {}
        pub fn decref(_: L, _: anytype) void {}
    };
}

const TOp = struct { code: u8, n: u32 = 0, a: TS = .{}, b: TS = .{}, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
const TTemplate = struct { ops: List(TOp), gates: List(u32) = .{} };

fn tmplOf(o: []const TOp) TTemplate {
    const own = FA.dupe(TOp, o) catch oomF();
    return .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
}

fn keyList(keys: []const []const u8) List(TS) {
    const out = FA.alloc(TS, keys.len) catch oomF();
    for (keys, out) |k, *o| o.* = .{ .s = k };
    return .{ .elements_ptr = out.ptr, .length = out.len, .capacity_or_alloc_ptr = out.len };
}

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
fn on(event: []const u8, mode: u8, f: u32) TOp {
    return .{ .code = compile.ON + mode, .a = .{ .s = event }, .act = f };
}
/// A window act (`Lift.each_window`'s scroll, pin and unpin: Roc mode 16, `n` = compile.WINDOW_N):
/// the engine takes its event as a window move (MC4), so the rows it mounts or unmounts play nothing.
fn onWin(event: []const u8, mode: u8, f: u32) TOp {
    return .{ .code = compile.ON + mode, .n = compile.WINDOW_N, .a = .{ .s = event }, .act = f };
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
const K_REPLY = 500;

/// The fake Roc ABI over fixture `Fix` (`OPS`, `text`, `keys`, `act`; `reply` for timers).
fn Fake(comptime Fix: type) type {
    return struct {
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
        const EMPTY = TS{};
        pub const empty_str = &EMPTY;
        pub const ReplyArg = struct { model: usize, env: List(u64), time: i64 };

        /// Drops of boxed functions (a reply is dropped once, after its call or cancel).
        pub var DROPPED: usize = 0;

        pub fn box(m: usize) usize {
            return m;
        }
        pub fn increfModel(_: usize) void {}
        pub fn slice(s: *const TS) []const u8 {
            return s.s;
        }
        pub fn rocStr(key: []const u8) TS {
            return .{ .s = dupe(key) };
        }
        pub fn dropStr(_: TS) void {}
        pub fn dropKeys(_: List(TS)) void {}
        pub fn dropCallable(_: u32) void {
            DROPPED += 1;
        }
        pub fn dropModel(_: usize) void {}
        pub fn dropTemplate(_: TTemplate) void {}
        pub fn fatal(msg: []const u8) noreturn {
            std.debug.panic("{s}", .{msg});
        }
        pub fn init(_: []const u8) usize {
            return 1;
        }
        pub fn view() TTemplate {
            return tmplOf(&Fix.OPS);
        }
        pub fn render(_: usize) TS {
            return .{ .s = Fix.render() };
        }
        pub fn replyArg(m: usize, env: List(u64), time: i64) ReplyArg {
            return .{ .model = m, .env = env, .time = time };
        }
        pub fn callErased(f: u32, out: *anyopaque, arg: *anyopaque) void {
            switch (f / 100 * 100) {
                K_TEXT => {
                    const a: *CallArg = @ptrCast(@alignCast(arg));
                    const o: *TS = @ptrCast(@alignCast(out));
                    o.* = .{ .s = Fix.text(f, a.env.items()) };
                },
                K_KEYS => {
                    const a: *CallArg = @ptrCast(@alignCast(arg));
                    const o: *List(TS) = @ptrCast(@alignCast(out));
                    o.* = keyList(Fix.keys(f, a.env.items()));
                },
                K_BRANCH => {
                    if (!@hasDecl(Fix, "branch")) std.debug.panic("adapter test: no branch {d}", .{f});
                    const a: *CallArg = @ptrCast(@alignCast(arg));
                    const o: *TTemplate = @ptrCast(@alignCast(out));
                    o.* = tmplOf(Fix.branch(f, a.ev.s));
                },
                K_ACT => {
                    const a: *CallArg = @ptrCast(@alignCast(arg));
                    Fix.act(f, a.block, a.env.items(), a.ev.s);
                },
                K_REPLY => {
                    const a: *ReplyArg = @ptrCast(@alignCast(arg));
                    Fix.reply(f, a.time);
                },
                else => std.debug.panic("adapter test: no function {d}", .{f}),
            }
        }
    };
}

// ---------------------------------------------------------------------------
// The replayer: reads the op buffer only (the T14 applier's view of it)
// ---------------------------------------------------------------------------

const PAttr = struct { code: u32, name: []const u8, value: []const u8 };
const Proto = struct { kind: u32, parent: u32, name: []const u8, attrs: []PAttr };
const Handler = struct { proto: u32, index: u32, event: []const u8 };
const Tmpl = struct { protos: []Proto, handlers: []Handler, list_child: std.ArrayList(u32) = .empty };

const Node = struct {
    kind: u32,
    name: []const u8,
    attrs: []PAttr,
    set: []bool,
    kids: std.ArrayList(u32) = .empty,
    parent: u32,
    /// The CLONE that made it: template, base, block handle.
    tmpl: u32,
    base: u32,
    block: u32,
};

/// A list row (C2): the CLONE of a list's child template, with its handle range.
const Row = struct { base: u32, n: u32, block: u32 };

const Replay = struct {
    tmpls: std.ArrayList(?Tmpl) = .empty,
    /// Templates that are the child of a SLOT with the list flag.
    is_row: std.ArrayList(bool) = .empty,
    nodes: std.ArrayList(?Node) = .empty,
    rows: std.AutoArrayHashMapUnmanaged(u32, Row) = .empty,
    counts: [64]usize = @splat(0),
    total: usize = 0,
    timers: std.ArrayList(u32) = .empty,
    canceled: std.ArrayList(u32) = .empty,
    /// Written values that end in "px" (C3: a table form has none).
    px_values: usize = 0,
    /// SLOT records with the list flag (an `each`): fillers would add one (C3: none).
    lists: usize = 0,
    /// The animation records (INTRO, LEAVE, REVIVE, FLIP) of the batch, in order (T18a).
    anim: std.ArrayList(ops.Op) = .empty,

    fn init() Replay {
        var r = Replay{};
        r.nodes.append(GPA, Node{ .kind = ops.PROTO_ELEMENT, .name = "#root", .attrs = &.{}, .set = &.{}, .parent = NONE, .tmpl = NONE, .base = 0, .block = NONE }) catch oomF();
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
        _ = r.rows.swapRemove(h);
        n.kids.deinit(GPA);
        r.nodes.items[h] = null;
    }

    fn takeRange(r: *Replay, first: u32, last: u32) []u32 {
        const p = r.node(first).parent;
        const i = r.indexIn(p, first);
        const j = r.indexIn(p, last);
        const kids = &r.node(p).kids;
        const out = FA.dupe(u32, kids.items[i .. j + 1]) catch oomF();
        kids.replaceRange(GPA, i, j + 1 - i, &.{}) catch oomF();
        return out;
    }

    /// C2: a MOVE or REMOVE of a row has both ends in the row's handle range.
    fn checkRowRange(r: *Replay, first: u32, last: u32) void {
        const n = r.node(first);
        const row = r.rows.get(n.base) orelse return;
        if (first < row.base or first >= row.base + row.n or last < row.base or last >= row.base + row.n)
            std.debug.panic("C2: range {d}..{d} is not in row {d}..{d}", .{ first, last, row.base, row.base + row.n - 1 });
    }

    /// Apply the whole buffer.
    fn applyAll(r: *Replay, buf: *const ops.Buf) void {
        const o = buf.ops.items;
        var k: usize = 0;
        while (k < o.len) {
            k = r.apply(buf, o, k);
        }
    }

    fn s1(buf: *const ops.Buf, op: ops.Op) []const u8 {
        return dupe(buf.slice(op.s1_off, op.s1_len));
    }
    fn s2(buf: *const ops.Buf, op: ops.Op) []const u8 {
        return dupe(buf.slice(op.s2_off, op.s2_len));
    }

    fn countSub(r: *Replay, code: u32) void {
        r.total += 1;
        r.counts[@min(code, 63)] += 1;
    }

    /// Apply the record at `k`; returns the index of the next one.
    fn apply(r: *Replay, buf: *const ops.Buf, o: []const ops.Op, k0: usize) usize {
        var k = k0;
        const op = o[k];
        r.total += 1;
        r.counts[@min(op.code, 63)] += 1;
        k += 1;
        switch (op.code) {
            ops.TEMPLATE => {
                const protos = FA.alloc(Proto, op.b) catch oomF();
                for (protos) |*p| {
                    const po = o[k];
                    if (po.code != ops.PROTO) std.debug.panic("replay: PROTO expected, got {d}", .{po.code});
                    r.countSub(po.code);
                    k += 1;
                    const attrs = FA.alloc(PAttr, po.c) catch oomF();
                    for (attrs, 0..) |*a, ai| {
                        const ao = o[k];
                        if (ao.code != ops.ATTRDEF or ao.b != ai) std.debug.panic("replay: ATTRDEF expected", .{});
                        r.countSub(ao.code);
                        k += 1;
                        a.* = .{ .code = ao.a, .name = s1(buf, ao), .value = s2(buf, ao) };
                    }
                    p.* = .{ .kind = po.a, .parent = po.b, .name = s1(buf, po), .attrs = attrs };
                }
                const handlers = FA.alloc(Handler, op.c) catch oomF();
                for (handlers) |*h| {
                    const ho = o[k];
                    if (ho.code != ops.HANDLER) std.debug.panic("replay: HANDLER expected", .{});
                    r.countSub(ho.code);
                    k += 1;
                    h.* = .{ .proto = ho.a, .index = ho.b, .event = s1(buf, ho) };
                }
                for (0..op.d) |_| {
                    const so = o[k];
                    if (so.code != ops.SLOT) std.debug.panic("replay: SLOT expected", .{});
                    r.countSub(so.code);
                    k += 1;
                    if (so.d == 1) r.lists += 1;
                    if (so.d == 1 and so.c != NONE) {
                        while (r.is_row.items.len <= so.c) r.is_row.append(GPA, false) catch oomF();
                        r.is_row.items[so.c] = true;
                    }
                }
                while (r.tmpls.items.len <= op.a) r.tmpls.append(GPA, null) catch oomF();
                r.tmpls.items[op.a] = .{ .protos = protos, .handlers = handlers };
            },
            ops.CLONE => {
                const t = r.tmpls.items[op.a] orelse std.debug.panic("replay: CLONE of template {d} before its TEMPLATE", .{op.a});
                if (op.d == NONE) std.debug.panic("C5: CLONE at {d} has no block handle", .{op.b});
                for (t.protos, 0..) |p, pi| {
                    const attrs = FA.dupe(PAttr, p.attrs) catch oomF();
                    const set = FA.alloc(bool, attrs.len) catch oomF();
                    for (attrs, set) |a, *x| x.* = a.code == ops.ATTR_STATIC;
                    const h = op.b + @as(u32, @intCast(pi));
                    r.put(h, .{ .kind = p.kind, .name = p.name, .attrs = attrs, .set = set, .parent = NONE, .tmpl = op.a, .base = op.b, .block = op.d });
                    if (p.parent == NONE) {
                        r.insertBefore(h, op.c);
                    } else {
                        r.node(h).parent = op.b + p.parent;
                        r.node(op.b + p.parent).kids.append(GPA, h) catch oomF();
                    }
                }
                if (op.a < r.is_row.items.len and r.is_row.items[op.a])
                    r.rows.put(GPA, op.b, .{ .base = op.b, .n = @intCast(t.protos.len), .block = op.d }) catch oomF();
            },
            ops.TEXT => {
                r.node(op.a).name = s2(buf, op);
                if (std.mem.endsWith(u8, r.node(op.a).name, "px")) r.px_values += 1;
            },
            ops.ATTR, ops.PROP, ops.STYLE => {
                const n = r.node(op.a);
                n.attrs[op.b].value = s2(buf, op);
                if (std.mem.endsWith(u8, n.attrs[op.b].value, "px")) r.px_values += 1;
                n.set[op.b] = true;
            },
            ops.BOOL => r.node(op.a).set[op.b] = op.c != 0,
            ops.SUB, ops.UNSUB => {},
            ops.INTRO, ops.LEAVE, ops.REVIVE, ops.FLIP => r.anim.append(GPA, op) catch oomF(),
            ops.MOVE => {
                r.checkRowRange(op.a, op.b);
                const range = r.takeRange(op.a, op.b);
                for (range) |h| r.insertBefore(h, op.c);
            },
            ops.REMOVE => {
                r.checkRowRange(op.a, op.b);
                const range = r.takeRange(op.a, op.b);
                for (range) |h| r.drop(h);
            },
            adapter.TIMER => r.timers.append(GPA, op.a) catch oomF(),
            adapter.TIMER_CANCEL => r.canceled.append(GPA, op.a) catch oomF(),
            else => {}, // counted: an unknown code fails the count checks
        }
        return k;
    }

    fn dumpNode(r: *Replay, out: *std.ArrayList(u8), h: u32) void {
        const n = r.node(h);
        switch (n.kind) {
            ops.PROTO_ELEMENT => {
                out.appendSlice(GPA, "<") catch oomF();
                out.appendSlice(GPA, n.name) catch oomF();
                for (n.attrs, n.set) |a, s| {
                    if (!s) continue;
                    out.appendSlice(GPA, " ") catch oomF();
                    if (a.code == ops.ATTR_STYLE) out.appendSlice(GPA, "style:") catch oomF();
                    out.appendSlice(GPA, a.name) catch oomF();
                    if (a.code == ops.ATTR_BOOL) continue;
                    out.appendSlice(GPA, "=\"") catch oomF();
                    out.appendSlice(GPA, a.value) catch oomF();
                    out.appendSlice(GPA, "\"") catch oomF();
                }
                out.appendSlice(GPA, ">") catch oomF();
                for (n.kids.items) |kd| r.dumpNode(out, kd);
                out.appendSlice(GPA, "</") catch oomF();
                out.appendSlice(GPA, n.name) catch oomF();
                out.appendSlice(GPA, ">") catch oomF();
            },
            ops.PROTO_TEXT, ops.PROTO_HOLE_TEXT => out.appendSlice(GPA, n.name) catch oomF(),
            else => {},
        }
    }

    fn dump(r: *Replay) []const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (r.node(0).kids.items) |k| r.dumpNode(&out, k);
        return out.items;
    }

    fn attrOf(n: *const Node, name: []const u8) ?[]const u8 {
        for (n.attrs, n.set) |a, s| if (s and std.mem.eql(u8, a.name, name)) return a.value;
        return null;
    }

    /// The first node in pre-order under `h` (itself included) with tag `tag` and, when
    /// `class` is not empty, that class.
    fn find(r: *Replay, h: u32, tag: []const u8, class: []const u8) ?u32 {
        const n = r.node(h);
        if (n.kind == ops.PROTO_ELEMENT and std.mem.eql(u8, n.name, tag) and
            (class.len == 0 or std.mem.eql(u8, attrOf(n, "class") orelse "", class))) return h;
        for (n.kids.items) |k| if (r.find(k, tag, class)) |x| return x;
        return null;
    }

    /// The text of the first text node under `h`.
    fn textUnder(r: *Replay, h: u32) []const u8 {
        const n = r.node(h);
        if (n.kind == ops.PROTO_TEXT or n.kind == ops.PROTO_HOLE_TEXT) return n.name;
        for (n.kids.items) |k| {
            const t = r.textUnder(k);
            if (t.len > 0) return t;
        }
        return "";
    }

    /// C5 routing: the block handle and handler index of `event` on node `h`, from the
    /// node's CLONE (block handle) and its template's HANDLER records.
    fn route(r: *Replay, h: u32, event: []const u8) struct { block: u32, handler: u32 } {
        const n = r.node(h);
        const t = r.tmpls.items[n.tmpl].?;
        const proto = h - n.base;
        for (t.handlers) |hd| if (hd.proto == proto and std.mem.eql(u8, hd.event, event)) return .{ .block = n.block, .handler = hd.index };
        std.debug.panic("replay: no handler {s} on node {d}", .{ event, h });
    }

    fn reset(r: *Replay) void {
        r.counts = @splat(0);
        r.total = 0;
        r.px_values = 0;
        r.anim.clearRetainingCapacity();
    }
};

/// The adapter over fixture `Fix`, with a replay of its op buffer.
fn Harness(comptime Fix: type) type {
    return struct {
        pub const F = Fake(Fix);
        pub const A = adapter.Adapter(F);
        pub var REPLAY: Replay = undefined;

        /// Apply the buffer of the last entry and clear it (as Swift does).
        fn sync() void {
            REPLAY.reset();
            REPLAY.applyAll(&A.BUF);
            A.opsClear();
        }

        pub fn start() void {
            REPLAY = Replay.init();
            A.start("", true);
            sync();
        }

        /// The event `event` with data `ev` on replay node `h`, routed as Swift routes it.
        pub fn fire(h: u32, event: []const u8, ev: []const u8) !void {
            const rt = REPLAY.route(h, event);
            try tt.expect(A.dispatch(rt.block, rt.handler, ev));
            sync();
        }

        pub fn count(code: u32) usize {
            return REPLAY.counts[code];
        }

        /// The check of the engine's conventions: no report.
        pub fn noReport() !void {
            try tt.expectEqualStrings("", A.report());
        }
    };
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
        el("button", 1),
        on("click", 0, A_DEC),
        txt("-"),
        el("span", 1),
        textOf(F_COUNT),
        el("button", 1),
        on("click", 0, A_INC),
        txt("+"),
    };

    fn text(f: u32, _: []const u64) []const u8 {
        if (f != F_COUNT) unreachable;
        return fmt("{d}", .{COUNT});
    }
    fn keys(_: u32, _: []const u64) []const []const u8 {
        unreachable;
    }
    fn act(f: u32, _: u32, _: []const u64, _: []const u8) void {
        COUNT += if (f == A_INC) 1 else -1;
    }
    fn reply(_: u32, _: i64) void {
        unreachable;
    }
    fn render() []const u8 {
        return fmt("<div><button>-</button><span>{d}</span><button>+</button></div>", .{COUNT});
    }
};

test "T13 counter: the replay of the adapter's records equals the reference after each step" {
    const T = Harness(Counter);
    T.start();
    try tt.expectEqualStrings(Counter.render(), T.REPLAY.dump());
    // Mount: TEMPLATE (7 PROTO, 2 HANDLER, 0 SLOT), one CLONE, the count; no ON (C5).
    try tt.expectEqual(@as(usize, 1), T.count(ops.TEMPLATE));
    try tt.expectEqual(@as(usize, 7), T.count(ops.PROTO));
    try tt.expectEqual(@as(usize, 2), T.count(ops.HANDLER));
    try tt.expectEqual(@as(usize, 1), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 1), T.count(ops.TEXT));
    try tt.expectEqual(@as(usize, 12), T.REPLAY.total);
    const root = T.REPLAY.node(0).kids.items[0];
    const dec = T.REPLAY.node(root).kids.items[0];
    const inc = T.REPLAY.node(root).kids.items[2];
    for ([_]u32{ inc, inc, dec, inc }) |b| {
        try T.fire(b, "click", "");
        try tt.expectEqualStrings(Counter.render(), T.REPLAY.dump());
        try tt.expectEqual(@as(usize, 1), T.REPLAY.total);
        try tt.expectEqual(@as(usize, 1), T.count(ops.TEXT));
    }
    try tt.expectEqual(@as(i64, 2), Counter.COUNT);
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: todos (the TodoMVC row of examples/todomvc_tpl/TodoMvc.boink, as T4)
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
    const A_ADD = K_ACT + 8;

    const OPS = [_]TOp{
        el("div", 3),
        el("input", 0),
        static("class", "new-todo"),
        hole(compile.PROP, "value", F_DRAFT),
        on("input", 0, A_DRAFT),
        el("button", 1),
        static("class", "add"),
        on("click", 0, A_ADD),
        txt("Add"),
        el("ul", 1),
        static("class", "todo-list"),
        each(F_KEYS),
        el("li", 2),
        hole(compile.ATTR, "class", F_LI_CLASS),
        el("div", 3),
        static("class", "view"),
        el("input", 0),
        static("class", "toggle"),
        static("type", "checkbox"),
        hole(compile.BOOL, "checked", F_DONE),
        on("change", 0, A_TOGGLE),
        el("label", 1),
        on("dblclick", 0, A_EDIT),
        textOf(F_TITLE),
        el("button", 0),
        static("class", "destroy"),
        on("click", compile.MODE_UP, A_DESTROY),
        show(F_EDITING),
        el("input", 0),
        static("class", "edit"),
        hole(compile.PROP, "value", F_EDRAFT),
        on("keydown", 0, A_KEY1),
        on("keydown", 0, A_KEY2),
        on("blur", 0, A_BLUR),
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
    /// The draft's number of new todos ("" one).
    var ADD_N: usize = 1;
    fn act(f: u32, _: u32, env: []const u64, ev: []const u8) void {
        switch (f) {
            A_DRAFT => DRAFT = dupe(ev),
            A_ADD => add(ADD_N),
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
    fn reply(_: u32, _: i64) void {
        unreachable;
    }
    fn add(n: usize) void {
        for (0..n) |_| {
            ITEMS.append(GPA, .{ .id = fmt("t{d}", .{NEXT}), .title = fmt("todo {d}", .{NEXT}) }) catch oomF();
            NEXT += 1;
        }
    }
    fn render() []const u8 {
        var out: std.ArrayList(u8) = .empty;
        out.appendSlice(GPA, fmt("<div><input class=\"new-todo\" value=\"{s}\"></input><button class=\"add\">Add</button><ul class=\"todo-list\">", .{DRAFT})) catch oomF();
        for (ITEMS.items) |t| {
            out.appendSlice(GPA, fmt("<li class=\"{s}\"><div class=\"view\"><input class=\"toggle\" type=\"checkbox\"{s}></input><label>{s}</label><button class=\"destroy\"></button></div>", .{ liClass(t), if (t.done) " checked" else "", t.title })) catch oomF();
            if (t.editing) out.appendSlice(GPA, fmt("<input class=\"edit\" value=\"{s}\"></input>", .{t.draft})) catch oomF();
            out.appendSlice(GPA, "</li>") catch oomF();
        }
        out.appendSlice(GPA, "</ul></div>") catch oomF();
        return out.items;
    }
};

const TodosH = Harness(Todos);

/// The row (li) whose label is `title`.
fn rowOf(title: []const u8) u32 {
    const R = &TodosH.REPLAY;
    const ul = R.find(0, "ul", "todo-list").?;
    for (R.node(ul).kids.items) |li| {
        if (R.node(li).kind != ops.PROTO_ELEMENT) continue;
        const label = R.find(li, "label", "").?;
        if (std.mem.eql(u8, R.textUnder(label), title)) return li;
    }
    std.debug.panic("no row {s}", .{title});
}

test "T13 todos: replay equals the reference; C2 rows are handle ranges; C5 1,000 rows with 0 ON" {
    const T = TodosH;
    const R = &T.REPLAY;
    T.start();
    try tt.expectEqualStrings(Todos.render(), R.dump());
    const root = R.node(0).kids.items[0];
    const input = R.node(root).kids.items[0];
    const add = R.node(root).kids.items[1];

    // Type a draft, then add one row through the Add button (handlers of the root).
    try T.fire(input, "input", "milk");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    try T.fire(add, "click", "");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    // The first row sends the row template (with its show slot), then its CLONE.
    try tt.expectEqual(@as(usize, 1), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 3), T.count(ops.HANDLER));

    // C5 gate: 1,000 rows more in one write: 1,000 CLONE, 2,000 hole writes (the row's
    // class and title; a false `checked` is not written), and 0 ON records.
    Todos.ADD_N = 1000;
    try T.fire(add, "click", "");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    try tt.expectEqual(@as(usize, 1000), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 1000), T.count(ops.ATTR));
    try tt.expectEqual(@as(usize, 1000), T.count(ops.TEXT));
    try tt.expectEqual(@as(usize, 3000), R.total);
    var known: usize = 0;
    for (1..ops.LAST + 1) |c| known += R.counts[c];
    try tt.expectEqual(R.total, known); // no record with another code (an ON among them)

    // C2: every row is a CLONE of the list's child template, its handle range holds the
    // li and all its own nodes.
    try tt.expectEqual(@as(usize, 1001), R.rows.count());
    for (R.rows.values()) |row| {
        const li = row.base; // the row template's first proto is its li
        try tt.expectEqualStrings("li", R.node(li).name);
        try tt.expectEqual(row.block, R.node(li).block);
        for (li..li + row.n) |h| try tt.expectEqual(row.base, R.node(@intCast(h)).base);
    }

    // Row 500's events, routed by the HANDLER records and the CLONE's block handle.
    const row = rowOf("todo 500");
    try T.fire(R.find(row, "input", "toggle").?, "change", "true");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    try tt.expectEqual(@as(usize, 2), R.total); // the li class and checked
    try T.fire(R.find(row, "label", "").?, "dblclick", "");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    // The edit part: its TEMPLATE, its CLONE (a block of its own), its value, the li class.
    try tt.expectEqual(@as(usize, 1), T.count(ops.CLONE));
    const edit = R.find(row, "input", "edit").?;
    try tt.expect(R.node(edit).block != R.node(row).block);
    try T.fire(edit, "blur", "");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try T.fire(R.find(rowOf("todo 500"), "button", "destroy").?, "click", "");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(usize, 1000), R.rows.count());

    // Reorder: the last row to the front (a write from the root, one MOVE of a row range).
    const last = Todos.ITEMS.pop().?;
    Todos.ITEMS.insert(GPA, 0, last) catch oomF();
    Todos.ADD_N = 0;
    try T.fire(add, "click", "");
    try tt.expectEqualStrings(Todos.render(), R.dump());
    try tt.expectEqual(@as(usize, 1), T.count(ops.MOVE));
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: stage 1 effects (a timer with a key, a failed effect)
// ---------------------------------------------------------------------------

const Ticks = struct {
    var COUNT: i64 = 0;
    var FAILED: u32 = 0;
    var LAST_TIME: i64 = 0;
    pub var HOST: ?*const fn (u32, []const u8, u64, u32) void = null;
    pub var HOST_FAIL: ?*const fn (u32, u32) void = null;
    const F_COUNT = K_TEXT + 1;
    const A_ARM = K_ACT + 1;
    const A_FAIL = K_ACT + 2;
    const R_TICK = K_REPLY + 1;
    const R_FAIL = K_REPLY + 2;

    const OPS = [_]TOp{
        el("div", 3),
        el("button", 1),
        on("click", 0, A_ARM),
        txt("arm"),
        el("span", 1),
        textOf(F_COUNT),
        el("button", 1),
        on("click", 0, A_FAIL),
        txt("fetch"),
    };

    fn text(_: u32, _: []const u64) []const u8 {
        return fmt("{d}/{d}", .{ COUNT, FAILED });
    }
    fn keys(_: u32, _: []const u64) []const []const u8 {
        unreachable;
    }
    fn act(f: u32, block: u32, _: []const u64, _: []const u8) void {
        switch (f) {
            A_ARM => HOST.?(block, "tick", 1000, R_TICK),
            A_FAIL => HOST_FAIL.?(block, R_FAIL),
            else => unreachable,
        }
    }
    fn reply(f: u32, time: i64) void {
        if (f == R_TICK) {
            COUNT += 1;
            LAST_TIME = time;
        } else FAILED += 1;
    }
    fn render() []const u8 {
        return fmt("<div><button>arm</button><span>{d}/{d}</span><button>fetch</button></div>", .{ COUNT, FAILED });
    }
};

test "T13 effects: a timer by key replaces the old one; a failed effect replies at the end of the entry" {
    const T = Harness(Ticks);
    Ticks.HOST = &T.A.hostTimer;
    Ticks.HOST_FAIL = &T.A.hostFail;
    T.start();
    const root = T.REPLAY.node(0).kids.items[0];
    const arm = T.REPLAY.node(root).kids.items[0];
    const fetch = T.REPLAY.node(root).kids.items[2];
    try T.fire(arm, "click", "");
    try tt.expectEqual(@as(usize, 1), T.REPLAY.timers.items.len);
    const first = T.REPLAY.timers.items[0];
    // Armed again with the same key: the first is canceled, a new id is given.
    try T.fire(arm, "click", "");
    try tt.expectEqual(@as(usize, 2), T.REPLAY.timers.items.len);
    try tt.expectEqualSlices(u32, &.{first}, T.REPLAY.canceled.items);
    const second = T.REPLAY.timers.items[1];
    try tt.expect(second != first);
    // The canceled id does nothing; the new one runs its reply with the time.
    try tt.expect(!T.A.timer(first, 5));
    try tt.expect(T.A.timer(second, 1234));
    T.sync();
    try tt.expectEqual(@as(i64, 1), Ticks.COUNT);
    try tt.expectEqual(@as(i64, 1234), Ticks.LAST_TIME);
    try tt.expectEqualStrings(Ticks.render(), T.REPLAY.dump());
    // A reply runs once.
    try tt.expect(!T.A.timer(second, 9));
    // A failed effect: its reply ran before the entry returned, and the view shows it.
    try T.fire(fetch, "click", "");
    try tt.expectEqual(@as(u32, 1), Ticks.FAILED);
    try tt.expectEqualStrings(Ticks.render(), T.REPLAY.dump());
    // Every reply was dropped once: the canceled timer, the timer that ran, the failed one.
    try tt.expectEqual(@as(usize, 3), T.F.DROPPED);
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: task nodes (`View.task`, `<boink:effect>`: a subscription of kind "task")
// ---------------------------------------------------------------------------

/// A task node at the top level and one in each row of an each. The fake starter records
/// the block that owns what it starts (`ACT_BLOCK`) and its env; the adapter's `on_free`
/// records the blocks that go (where the task layer cancels their tasks). The starter of a
/// row with `kill` set removes the other `kill` row: both mounted in the same entry, so
/// the start of the other one is still queued.
const TaskNodes = struct {
    const Item = struct { id: []const u8, kill: bool = false };
    const Start = struct { owner: u32, env: []const u64 };
    var ITEMS: std.ArrayList(Item) = .empty;
    var NEXT: u64 = 0;
    var STARTS: std.ArrayList(Start) = .empty;
    var FREED: std.ArrayList(u32) = .empty;
    var ADD_KILL = false;
    pub var ACT: ?*const u32 = null;

    const F_KEYS = K_KEYS + 1;
    const A_ADD = K_ACT + 1;
    const A_DROP = K_ACT + 2;
    const A_START = K_ACT + 3;

    fn task(f: u32) TOp {
        return .{ .code = compile.SUB, .a = .{ .s = "task" }, .b = .{ .s = " " }, .act = f };
    }

    const OPS = [_]TOp{
        el("div", 4),
        el("button", 1),
        on("click", 0, A_ADD),
        txt("add"),
        el("button", 1),
        on("click", 0, A_DROP),
        txt("drop"),
        task(A_START),
        el("ul", 1),
        each(F_KEYS),
        el("li", 1),
        task(A_START),
    };

    fn text(_: u32, _: []const u64) []const u8 {
        unreachable;
    }
    fn keys(f: u32, _: []const u64) []const []const u8 {
        if (f != F_KEYS) unreachable;
        const out = FA.alloc([]const u8, ITEMS.items.len) catch oomF();
        for (ITEMS.items, out) |t, *o| o.* = t.id;
        return out;
    }
    fn add(n: usize) void {
        for (0..n) |_| {
            ITEMS.append(GPA, .{ .id = fmt("t{d}", .{NEXT}), .kill = ADD_KILL }) catch oomF();
            NEXT += 1;
        }
    }
    fn act(f: u32, _: u32, env: []const u64, _: []const u8) void {
        switch (f) {
            A_ADD => add(2),
            A_DROP => _ = ITEMS.orderedRemove(0),
            A_START => {
                STARTS.append(GPA, .{ .owner = ACT.?.*, .env = FA.dupe(u64, env) catch oomF() }) catch oomF();
                if (env.len > 0 and ITEMS.items[env[0]].kill) {
                    for (ITEMS.items, 0..) |t, n| if (t.kill and n != env[0]) {
                        _ = ITEMS.orderedRemove(n);
                        break;
                    };
                }
            },
            else => unreachable,
        }
    }
    fn freed(bh: u32) void {
        FREED.append(GPA, bh) catch oomF();
    }
    fn reply(_: u32, _: i64) void {
        unreachable;
    }
    fn render() []const u8 {
        var out: std.ArrayList(u8) = .empty;
        out.appendSlice(GPA, "<div><button>add</button><button>drop</button><ul>") catch oomF();
        for (ITEMS.items) |_| out.appendSlice(GPA, "<li></li>") catch oomF();
        out.appendSlice(GPA, "</ul></div>") catch oomF();
        return out.items;
    }
};

test "task nodes: each starts at the end of the entry that mounts it, owned by its block, with its env; a removed row's block goes" {
    const T = Harness(TaskNodes);
    const R = &T.REPLAY;
    TaskNodes.ACT = &T.A.ACT_BLOCK;
    T.A.on_free = &TaskNodes.freed;
    TaskNodes.add(2);
    T.start();
    try tt.expectEqualStrings(TaskNodes.render(), R.dump());
    // No SUB record: the hosts know no "task" kind. Three starts: the top node (the root
    // block, no env), then each row's (its row block, its index).
    try tt.expectEqual(@as(usize, 0), T.count(ops.SUB));
    const S = &TaskNodes.STARTS;
    try tt.expectEqual(@as(usize, 3), S.items.len);
    const root = R.node(0).kids.items[0];
    const ul = R.find(root, "ul", "").?;
    var lis: std.ArrayList(u32) = .empty;
    for (R.node(ul).kids.items) |h| if (R.node(h).kind == ops.PROTO_ELEMENT) lis.append(GPA, h) catch oomF();
    try tt.expectEqual(@as(usize, 2), lis.items.len);
    try tt.expectEqual(R.node(root).block, S.items[0].owner);
    try tt.expectEqualSlices(u64, &.{}, S.items[0].env);
    for (0..2) |k| {
        try tt.expectEqual(R.node(lis.items[k]).block, S.items[1 + k].owner);
        try tt.expectEqualSlices(u64, &.{k}, S.items[1 + k].env);
    }
    // Two rows in one write: two starts, at the new rows' indexes (in the engine's mount
    // order); nothing else starts again.
    const add = R.node(root).kids.items[0];
    const drop = R.node(root).kids.items[1];
    try T.fire(add, "click", "");
    try tt.expectEqualStrings(TaskNodes.render(), R.dump());
    try tt.expectEqual(@as(usize, 5), S.items.len);
    try tt.expectEqual(@as(usize, 1), S.items[3].env.len);
    try tt.expectEqual(@as(usize, 1), S.items[4].env.len);
    try tt.expectEqual(@as(u64, 5), S.items[3].env[0] + S.items[4].env[0]);
    try tt.expect(S.items[3].env[0] != S.items[4].env[0]);
    try tt.expectEqual(@as(usize, 0), T.count(ops.SUB));
    // A removed row: its block goes through `on_free` (the task layer cancels its tasks
    // there), with no UNSUB record and no start.
    const first = R.node(lis.items[0]).block;
    TaskNodes.FREED.clearRetainingCapacity();
    try T.fire(drop, "click", "");
    try tt.expectEqualStrings(TaskNodes.render(), R.dump());
    try tt.expectEqualSlices(u32, &.{first}, TaskNodes.FREED.items);
    try tt.expectEqual(@as(usize, 0), T.count(ops.UNSUB));
    try tt.expectEqual(@as(usize, 5), S.items.len);
    // A row that goes in the entry that mounted it, before its start: it never starts.
    // The new row that starts first removes the other, whose start was queued; that
    // row's block goes, and it is not the starter's.
    TaskNodes.ADD_KILL = true;
    TaskNodes.FREED.clearRetainingCapacity();
    try T.fire(add, "click", "");
    try tt.expectEqualStrings(TaskNodes.render(), R.dump());
    try tt.expectEqual(@as(usize, 6), S.items.len);
    try tt.expectEqual(@as(usize, 4), TaskNodes.ITEMS.items.len);
    try tt.expectEqual(@as(usize, 1), TaskNodes.FREED.items.len);
    try tt.expect(TaskNodes.FREED.items[0] != S.items[5].owner);
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: an await node (step M10: `startAwait` makes the pending part's block the owner)
// ---------------------------------------------------------------------------

/// `<div>{await key: <p>Loading</p>}</div>`. The fake starter records `ACT_BLOCK` and the
/// block handle the engine passes for the pending part.
const AwaitNode = struct {
    var ACT: ?*const u32 = null;
    var SEEN: ?u32 = null;
    var PENDING: ?u32 = null;
    const F_KEY = K_TEXT + 1;
    const A_START = K_ACT + 1;
    const OPS = [_]TOp{
        el("div", 1),
        .{ .code = compile.AWAIT, .text = F_KEY, .act = A_START },
        el("p", 1),
        txt("Loading"),
    };
    fn text(_: u32, _: []const u64) []const u8 {
        return "k";
    }
    fn keys(_: u32, _: []const u64) []const []const u8 {
        unreachable;
    }
    fn act(f: u32, block: u32, _: []const u64, _: []const u8) void {
        if (f != A_START) unreachable;
        SEEN = ACT.?.*;
        PENDING = block;
    }
    fn reply(_: u32, _: i64) void {
        unreachable;
    }
    fn render() []const u8 {
        return "<div><p>Loading</p></div>";
    }
};

test "await node: while the start runs, ACT_BLOCK is the pending part's block" {
    const T = Harness(AwaitNode);
    AwaitNode.ACT = &T.A.ACT_BLOCK;
    T.start();
    try tt.expectEqualStrings(AwaitNode.render(), T.REPLAY.dump());
    try tt.expect(AwaitNode.PENDING != null);
    try tt.expect(AwaitNode.PENDING.? != NONE);
    try tt.expectEqual(AwaitNode.PENDING, AwaitNode.SEEN);
    // The set is undone after the start.
    try tt.expectEqual(NONE, T.A.ACT_BLOCK);
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: the windowed list of packages/macos/Mac.roc (`Mac.each_window`, C3, T13b)
// ---------------------------------------------------------------------------

const Pin = union(enum) { none, above: u64, below: u64 };
const Plan = struct { len: u64, start: u64, end: u64, stripe: u64, pin: Pin };
const Role = union(enum) { row: u64, gap: u64, fill };

/// `Mac.each_window` in a vstack with an edit button (a write from the root block): the
/// T4w fixture (the retired macos-ops probe, docs/TEMPLATE_TARGETS.md) in the table form.
/// The `list` has the scroll handler (mode 4); its children are a `list-gap` (its `rows`
/// hole gives the rows before the window), the fillers (none with `stripe` 1), the
/// window's places (a switch: a `row`, or a `list-gap` between a pinned row and the
/// window), and a `list-gap` (the rows after). The plan is packages/core/Lift.roc
/// (`win_plan`, `win_keys`, `win_fill`), as T4w ported it.
const Win = struct {
    const W = struct { top: u64, height: u64, row: u64 = 1, overscan: u64, stripe: u64 = 1, focus: []const u8 = "", focus_at: u64 = 0 };
    var ROWS: std.ArrayList([]const u8) = .empty;
    var WIN: W = undefined;
    /// The text after a gap's row count. `Mac.each_window` drops Lift's "px" (mutant: "px").
    var SUFFIX: []const u8 = "";
    /// The write of the edit button (insert, remove, filter).
    var EDIT: *const fn () void = noEdit;
    fn noEdit() void {}
    /// LW6: the filter of a windowed each over `keep_if` (null: every row), and the
    /// number of times it ran (one pass over the rows for each hole of the plan).
    var KEEP: ?*const fn ([]const u8) bool = null;
    var KEEP_CALLS: usize = 0;
    /// The filter's field (`lo` of Keep.boink): a row "N" is kept when N % 4 >= LO.
    var LO: u64 = 0;

    const F_TOP = K_TEXT + 1;
    const F_ZERO = K_TEXT + 2;
    const F_PLACE = K_TEXT + 3;
    const F_BOTTOM = K_TEXT + 4;
    const F_GAP = K_TEXT + 5;
    const F_ROWTEXT = K_TEXT + 6;
    const F_FILL_KEYS = K_KEYS + 1;
    const F_WIN_KEYS = K_KEYS + 2;
    const B_WIN = K_BRANCH + 1;
    const A_SCROLL = K_ACT + 1;
    const A_PIN = K_ACT + 2;
    const A_UNPIN = K_ACT + 3;
    const A_EDIT = K_ACT + 4;
    const SHAPE = compile.MODE_SHAPE;

    const OPS = [_]TOp{
        el("vstack", 2),
        el("button", 1),
        on("click", 0, A_EDIT),
        txt("edit"),
        el("list", 4),
        onWin("scroll", SHAPE, A_SCROLL),
        el("list-gap", 0),
        hole(compile.ATTR, "rows", F_TOP),
        each(F_FILL_KEYS),
        el("list-gap", 0),
        hole(compile.ATTR, "rows", F_ZERO),
        each(F_WIN_KEYS),
        switchOp(F_PLACE, B_WIN),
        el("list-gap", 0),
        hole(compile.ATTR, "rows", F_BOTTOM),
    };
    /// The row: `Mac.row([], [View.text_of(...)])` with Lift's pin and unpin handlers.
    const ROW = [_]TOp{ el("row", 1), onWin("focusin", SHAPE, A_PIN), onWin("focusout", SHAPE, A_UNPIN), textOf(F_ROWTEXT) };
    const GAP = [_]TOp{ el("list-gap", 0), hole(compile.ATTR, "rows", F_GAP) };

    fn plan() Plan {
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
    fn winKeys(p: Plan) []const []const u8 {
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
            else => @panic("each_window: a gap is not a row"),
        };
    }
    fn rows(n: u64) []const u8 {
        return fmt("{d}{s}", .{ n * WIN.row, SUFFIX });
    }

    fn text(f: u32, env: []const u64) []const u8 {
        return switch (f) {
            F_TOP => rows(firstOf(plan())),
            F_ZERO => rows(0),
            F_BOTTOM => rows(after(plan())),
            F_PLACE => switch (role(plan(), env[env.len - 1])) {
                .row => "r",
                else => "g",
            },
            F_GAP => switch (role(plan(), env[env.len - 1])) {
                .gap => |n| rows(n),
                else => rows(0),
            },
            F_ROWTEXT => ROWS.items[rowAt(env)],
            else => unreachable,
        };
    }
    fn keys(f: u32, _: []const u64) []const []const u8 {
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
    fn act(f: u32, _: u32, env: []const u64, ev: []const u8) void {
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
            A_EDIT => EDIT(),
            else => unreachable,
        }
    }
    fn reply(_: u32, _: i64) void {
        unreachable;
    }
    /// The static render of the model (`View.render` of `Mac.each_window`).
    fn render() []const u8 {
        const p = plan();
        const gap = "<list-gap rows=\"{s}\"></list-gap>";
        var out: std.ArrayList(u8) = .empty;
        out.appendSlice(GPA, "<vstack><button>edit</button><list>") catch oomF();
        out.appendSlice(GPA, fmt(gap, .{rows(firstOf(p))})) catch oomF();
        for (0..fillCount(firstOf(p), WIN.stripe)) |_| out.appendSlice(GPA, fmt(gap, .{rows(0)})) catch oomF();
        for (winKeys(p), 0..) |_, k| switch (role(p, k)) {
            .row => |i| out.appendSlice(GPA, fmt("<row>{s}</row>", .{ROWS.items[i]})) catch oomF(),
            .gap => |n| out.appendSlice(GPA, fmt(gap, .{rows(n)})) catch oomF(),
            .fill => out.appendSlice(GPA, fmt(gap, .{rows(0)})) catch oomF(),
        };
        out.appendSlice(GPA, fmt(gap, .{rows(after(p))})) catch oomF();
        out.appendSlice(GPA, "</list></vstack>") catch oomF();
        return out.items;
    }
    fn reset(n: usize, w: W) void {
        ROWS = .empty;
        for (0..n) |i| ROWS.append(GPA, fmt("r{d}", .{i})) catch oomF();
        WIN = w;
        KEEP = null;
        KEEP_CALLS = 0;
        LO = 0;
    }
    /// The rows "0" to "n - 1" (the `List(U64)` of Keep.boink) with its filter.
    fn resetKeep(n: usize, w: W) void {
        reset(n, w);
        ROWS = .empty;
        for (0..n) |i| ROWS.append(GPA, fmt("{d}", .{i})) catch oomF();
        KEEP = keepLo;
    }
    fn keepLo(r: []const u8) bool {
        KEEP_CALLS += 1;
        return (std.fmt.parseInt(u64, r, 10) catch unreachable) % 4 >= LO;
    }
    fn moreLo() void {
        LO += 1;
    }
};

/// The fixture again as a type of its own, so a second test gets a new adapter.
fn WinAgain(comptime tag: u8) type {
    return struct {
        const TAG = tag;
        const OPS = Win.OPS;
        const text = Win.text;
        const keys = Win.keys;
        const act = Win.act;
        const reply = Win.reply;
        const render = Win.render;
        pub const branch = Win.branch;
    };
}

/// The table that the T14 applier gives an NSTableView, read from the replay tree (so
/// from the op records only): a `list-gap` with `rows="n"` is n rows not mounted, a `row`
/// is one mounted row. A gap whose `rows` is not a whole number fails (C3: no px).
const Table = struct {
    /// The table's row count.
    len: u64 = 0,
    /// The table index of each mounted row, and its text.
    at: std.ArrayList(u64) = .empty,
    ids: std.ArrayList([]const u8) = .empty,
    gaps: usize = 0,

    fn read(R: *Replay, list: u32) !Table {
        var t = Table{};
        for (R.node(list).kids.items) |k| {
            const n = R.node(k);
            if (n.kind != ops.PROTO_ELEMENT) continue; // a slot anchor: no view
            if (std.mem.eql(u8, n.name, "list-gap")) {
                const v = Replay.attrOf(n, "rows") orelse return error.GapWithoutRows;
                t.len += try std.fmt.parseInt(u64, v, 10);
                t.gaps += 1;
            } else if (std.mem.eql(u8, n.name, "row")) {
                t.at.append(FA, t.len) catch oomF();
                t.ids.append(FA, R.textUnder(k)) catch oomF();
                t.len += 1;
            } else return error.NotARowOrGap;
        }
        return t;
    }
};

/// The C3 gate after a step: the replay equals the reference; the table from the records
/// has the list's length, the window's start index and row count, each mounted row at
/// its index; no value ends in "px", no STYLE record, at most 3 gaps (no filler).
fn winCheck(R: *Replay, list: u32) !void {
    try tt.expectEqualStrings(Win.render(), R.dump());
    try tt.expectEqual(@as(usize, 0), R.px_values);
    try tt.expectEqual(@as(usize, 0), R.counts[ops.STYLE]);
    const t = try Table.read(R, list);
    const p = Win.plan();
    try tt.expectEqual(p.len, t.len);
    try tt.expect(t.gaps <= 3);
    var want: std.ArrayList(u64) = .empty;
    switch (p.pin) {
        .above => |i| want.append(FA, i) catch oomF(),
        else => {},
    }
    for (p.start..p.end) |i| want.append(FA, i) catch oomF();
    switch (p.pin) {
        .below => |i| want.append(FA, i) catch oomF(),
        else => {},
    }
    try tt.expectEqualSlices(u64, want.items, t.at.items);
    for (t.at.items, t.ids.items) |i, id| try tt.expectEqualStrings(Win.ROWS.items[i], id);
}

fn winList(R: *Replay) u32 {
    return R.node(R.node(0).kids.items[0]).kids.items[1];
}

/// The mounted row whose text is `id`.
fn winRow(R: *Replay, id: []const u8) u32 {
    for (R.node(winList(R)).kids.items) |k| {
        if (std.mem.eql(u8, R.node(k).name, "row") and std.mem.eql(u8, R.textUnder(k), id)) return k;
    }
    std.debug.panic("no row {s}", .{id});
}

/// The `rows` of the gaps, in order (the strings of the Mac.roc expects).
fn winGaps(R: *Replay) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (R.node(winList(R)).kids.items) |k| {
        const n = R.node(k);
        if (!std.mem.eql(u8, n.name, "list-gap")) continue;
        if (out.items.len > 0) out.append(FA, ' ') catch oomF();
        out.appendSlice(FA, Replay.attrOf(n, "rows").?) catch oomF();
    }
    return out.items;
}

fn editWith(comptime T: type, f: *const fn () void) !void {
    Win.EDIT = f;
    const R = &T.REPLAY;
    try T.fire(R.node(R.node(0).kids.items[0]).kids.items[0], "click", "");
}

test "T13b C3, 100 rows: the gaps of the Mac.roc expects, in rows, no px" {
    const T = Harness(Win);
    const R = &T.REPLAY;
    Win.reset(100, .{ .top = 0, .height = 3, .overscan = 2 });
    T.start();
    const list = winList(R);
    try winCheck(R, list);
    try tt.expectEqualStrings("0 94", winGaps(R));
    try T.fire(list, "scroll", "20 3");
    try winCheck(R, list);
    try tt.expectEqualStrings("18 74", winGaps(R));
    try T.fire(list, "scroll", "21 3");
    try winCheck(R, list);
    try tt.expectEqualStrings("19 73", winGaps(R));
    // A one-row scroll: one place in (the CLONE of its anchor and of its row branch, the
    // row's text), one place out (REMOVE), the two gaps' `rows`.
    try tt.expectEqual(@as(usize, 2), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(usize, 2), T.count(ops.ATTR));
    try tt.expectEqual(@as(usize, 1), T.count(ops.TEXT));
    try tt.expectEqual(@as(usize, 6), T.REPLAY.total);
    // The focused row stays mounted when it scrolls out (packages/macos/Mac.roc expects).
    try T.fire(list, "scroll", "20 3");
    try T.fire(winRow(R, "r20"), "focusin", "");
    try T.fire(list, "scroll", "60 3");
    try winCheck(R, list);
    try tt.expectEqualStrings("20 37 34", winGaps(R));
    try T.fire(list, "scroll", "0 3");
    try winCheck(R, list);
    try tt.expectEqualStrings("0 14 79", winGaps(R));
    try T.fire(winRow(R, "r20"), "focusout", "");
    try winCheck(R, list);
    try tt.expectEqualStrings("0 94", winGaps(R));
    try T.noReport();
}

const Edits = struct {
    var AT: usize = 0;
    fn insertA() void {
        Win.ROWS.insert(GPA, 10, "new-a") catch oomF();
    }
    fn insertB() void {
        Win.ROWS.insert(GPA, AT, "new-b") catch oomF();
    }
    fn removeA() void {
        _ = Win.ROWS.orderedRemove(10);
    }
    fn removeB() void {
        _ = Win.ROWS.orderedRemove(AT);
    }
    fn filter() void {
        var kept: std.ArrayList([]const u8) = .empty;
        for (Win.ROWS.items, 0..) |r, i| if (i % 3 == 0) kept.append(GPA, r) catch oomF();
        Win.ROWS = kept;
    }
};

test "T13b C3, 100,000 rows: the T4w steps give a start index and a row count after each step, no px" {
    const T = Harness(WinAgain(1));
    const R = &T.REPLAY;
    Win.reset(100_000, .{ .top = 0, .height = 30, .overscan = 4 });
    T.start();
    const list = winList(R);
    try winCheck(R, list);
    for ([_][]const u8{ "50000 30", "50001 30", "50005 30", "99970 30" }) |ev| {
        try T.fire(list, "scroll", ev);
        try winCheck(R, list);
    }
    // Insert one row above the window, then one in it; remove them again.
    Edits.AT = @intCast(Win.plan().start + 3);
    for ([_]*const fn () void{ Edits.insertA, Edits.insertB, Edits.removeA, Edits.removeB }) |f| {
        try editWith(T, f);
        try winCheck(R, list);
    }
    // Pin a row, scroll back: the row stays mounted below the window, with a gap.
    try T.fire(winRow(R, Win.ROWS.items[@intCast(Win.plan().start + 2)]), "focusin", "");
    try T.fire(list, "scroll", "50000 30");
    try winCheck(R, list);
    try tt.expect(Win.plan().pin == .below);
    try T.fire(winRow(R, Win.WIN.focus), "focusout", "");
    try winCheck(R, list);
    // Filter: every third row. The window is past the end (T14 A5 clamps it): 0 rows.
    try editWith(T, Edits.filter);
    try winCheck(R, list);
    try tt.expectEqual(@as(u64, 33_334), Win.plan().len);
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: the windowed list of a .boink template (LW4, tests/boink/target_macos_window)
// ---------------------------------------------------------------------------

/// boink's module of tests/boink/target_macos_window/Rows.boink on the macOS target.
const ROWS_ROC = @embedFile("target_macos_window");

/// The op lists of a boink output (`boink_spec_<n>`), read when the test compiles. An op
/// row `{ c, n, a, b, i, j }` becomes a `TOp` as `boink_op` of the output makes it: the
/// function numbers are the hole, keys and handler numbers `i` (`j` for the watched hole
/// of an EACH_SEL and the branch table of a switch) above K_TEXT, K_KEYS, K_ACT,
/// K_BRANCH. The fake runs a hole or handler by its role, which is the comment above its
/// arm in `boink_texts`, `boink_keys` or `boink_acts` ("window top", "scroll, window").
fn BoinkOutOf(comptime source: []const u8) type {
    return struct {
        const src = source;

        fn after(comptime s: []const u8, comptime from: usize, comptime what: []const u8) usize {
            @setEvalBranchQuota(1_000_000);
            return (std.mem.indexOfPos(u8, s, from, what) orelse @compileError("boink output: no " ++ what)) + what.len;
        }
        fn lineAt(comptime s: []const u8, comptime at: usize) []const u8 {
            const end = std.mem.indexOfScalarPos(u8, s, at, '\n') orelse s.len;
            return s[at..end];
        }
        /// The string literal at `at` (no escapes: boink's op strings here have none).
        fn literal(comptime s: []const u8, comptime at: usize) []const u8 {
            @setEvalBranchQuota(1_000_000);
            if (s[at] != '"') @compileError("boink output: a string literal expected");
            const end = std.mem.indexOfScalarPos(u8, s, at + 1, '"').?;
            const v = s[at + 1 .. end];
            if (std.mem.indexOfScalar(u8, v, '\\') != null) @compileError("boink output: an escape in a literal");
            return v;
        }
        /// The value of a field of an op row: a number, a literal, or a name of the output
        /// (`boink_labels`), which is then the literal of its definition.
        fn field(comptime row: []const u8, comptime name: []const u8) []const u8 {
            const at = after(row, 0, " " ++ name ++ ": ");
            if (row[at] == '"') return literal(row, at);
            const end = std.mem.indexOfAnyPos(u8, row, at, ", }").?;
            const v = row[at..end];
            if (v[0] >= '0' and v[0] <= '9') return v;
            return literal(src, after(src, 0, "\n" ++ v ++ " = "));
        }
        fn num(comptime row: []const u8, comptime name: []const u8) u32 {
            return std.fmt.parseInt(u32, field(row, name), 10) catch @compileError("boink output: a number expected");
        }
        /// The op rows of `boink_spec_<n>`.
        fn rows(comptime name: []const u8) []const []const u8 {
            @setEvalBranchQuota(1_000_000);
            var at = after(src, 0, "\n" ++ name ++ " = [\n");
            var out: []const []const u8 = &.{};
            while (src[at] != ']') {
                const l = lineAt(src, at);
                out = out ++ .{std.mem.trim(u8, l, "\t ")};
                at += l.len + 1;
            }
            return out;
        }
        fn opOf(comptime row: []const u8) TOp {
            const c: u8 = @intCast(num(row, "c"));
            const i = num(row, "i");
            const j = num(row, "j");
            var o = TOp{ .code = c, .n = num(row, "n"), .a = .{ .s = field(row, "a") }, .b = .{ .s = field(row, "b") } };
            switch (c) {
                3, 5, 11, 12, 13, 14 => o.text = K_TEXT + i,
                4 => {
                    o.keys = K_KEYS + i;
                    // A windowed each (MC4b): `n` 1, its edges hole in `j`.
                    if (o.n == 1) o.text = K_TEXT + j;
                },
                9 => {
                    o.text = K_TEXT + j;
                    o.keys = K_KEYS + i;
                },
                6 => {
                    o.text = K_TEXT + i;
                    o.branch = K_BRANCH + j;
                },
                8, 20...27 => o.act = K_ACT + i,
                else => {},
            }
            return o;
        }
        fn spec(comptime name: []const u8) [rows(name).len]TOp {
            @setEvalBranchQuota(1_000_000);
            var out: [rows(name).len]TOp = undefined;
            for (rows(name), &out) |r, *o| o.* = opOf(r);
            return out;
        }
        /// The arms of `table` (`boink_texts`): number, role (the comment after the place),
        /// and the arm's first line (its code).
        const Arm = struct { n: u32, role: []const u8, code: []const u8 };
        fn arms(comptime table: []const u8) []const Arm {
            @setEvalBranchQuota(1_000_000);
            var at = after(src, 0, "\n" ++ table ++ " = ");
            var out: []const Arm = &.{};
            var role: ?[]const u8 = null;
            while (true) {
                const l = lineAt(src, at);
                at += l.len + 1;
                const t = std.mem.trim(u8, l, "\t ");
                if (std.mem.startsWith(u8, t, "_ =>")) break;
                if (std.mem.startsWith(u8, t, "# ")) {
                    // "# Rows.boink:15:3 window top": the role follows the place.
                    const sp = std.mem.indexOfScalarPos(u8, t, 2, ' ').?;
                    role = t[sp + 1 ..];
                } else if (role) |r| {
                    const arrow = std.mem.indexOf(u8, t, " => ").?;
                    out = out ++ .{Arm{ .n = std.fmt.parseInt(u32, t[0..arrow], 10) catch unreachable, .role = r, .code = t[arrow + 4 ..] }};
                    role = null;
                }
            }
            return out;
        }
        fn arm(comptime table: []const u8, comptime n: u32) Arm {
            for (arms(table)) |a| if (a.n == n) return a;
            @compileError("boink output: no arm");
        }
        /// The string literals of an arm's code, in order.
        fn literals(comptime code: []const u8) []const []const u8 {
            @setEvalBranchQuota(1_000_000);
            var out: []const []const u8 = &.{};
            var at: usize = 0;
            while (std.mem.indexOfScalarPos(u8, code, at, '"')) |q| {
                const v = literal(code, q);
                out = out ++ .{v};
                at = q + v.len + 2;
            }
            return out;
        }
        /// A switch branch table of `boink_branch`: `N => if (boink_key == "K") A else B`.
        const Branch = struct { table: u32, key: []const u8, yes: []const u8, no: []const u8 };
        fn branches() []const Branch {
            @setEvalBranchQuota(1_000_000);
            var at = after(src, 0, "\nboink_branch = ");
            var out: []const Branch = &.{};
            while (true) {
                const l = lineAt(src, at);
                at += l.len + 1;
                const t = std.mem.trim(u8, l, "\t ");
                if (std.mem.startsWith(u8, t, "_ =>")) break;
                const arrow = std.mem.indexOf(u8, t, " => if (boink_key == ") orelse continue;
                const k = literal(t, arrow + " => if (boink_key == ".len);
                const rest = t[after(t, arrow, ") ")..];
                const e = std.mem.indexOf(u8, rest, " else ").?;
                out = out ++ .{Branch{ .table = std.fmt.parseInt(u32, t[0..arrow], 10) catch unreachable, .key = k, .yes = rest[0..e], .no = rest[e + 6 ..] }};
            }
            return out;
        }
    };
}

const BoinkOut = BoinkOutOf(ROWS_ROC);

/// `Rows.boink` of tests/boink/target_macos_window on the adapter: the op list is boink's,
/// the holes and handlers run by their roles over the plan of packages/core/Lift.roc
/// (`window_keys`, `window_top`, `window_bottom`, `window_is_gap`, `window_gap`,
/// `window_scrolled`), the state is the `Win` fixture's (`ROWS`, `WIN`, `EDIT`). A row's
/// env entry is its index in the list (its indexed key "\x01<index> <key>"); a gap's is
/// above every index. The size of a hole is followed by the literal of its code (the
/// schema's `suffix`, "" on macOS; mutant: "px").
fn BoinkWinOf(comptime Out: type, comptime button: []const u8) type {
    return struct {
        const O = Out;
        const OPS = O.spec("boink_spec_0");
        const SPACER: u64 = 2147483648;
        /// The source indexes of the kept places of the last `plan` (with `Win.KEEP`).
        var KEPT: std.ArrayList(u64) = .empty;
        /// The plan of `Lift.window_keys`, or with `Win.KEEP` the plan of
        /// `Lift.window_kept_keys` (LW6): one pass of the filter over the rows, the places
        /// count the kept rows (the pin is not read there).
        fn plan() Plan {
            const keep = Win.KEEP orelse return Win.plan();
            KEPT = .empty;
            for (Win.ROWS.items, 0..) |r, i| if (keep(r)) KEPT.append(FA, i) catch oomF();
            const w = Win.WIN;
            const len: u64 = KEPT.items.len;
            const row = if (w.row == 0) 1 else w.row;
            const first = w.top / row;
            const shown = (w.height + row - 1) / row + 1;
            return .{ .len = len, .start = @min(first -| w.overscan, len), .end = @min(first + shown + w.overscan, len), .stripe = w.stripe, .pin = .none };
        }
        /// The source index of the row at place `at` of the last `plan`.
        fn src(at: u64) u64 {
            return if (Win.KEEP == null) at else KEPT.items[at];
        }
        /// The function of the rows `Each` (role "window keys").
        const WIN_KEYS = blk: {
            for (O.arms("boink_keys")) |a| if (std.mem.eql(u8, a.role, "window keys")) break :blk K_KEYS + a.n;
            @compileError("Rows.roc: no window keys hole");
        };

        const Part = enum { top, bottom, place, gap, row_text, filler, keys, fill_keys, edges, scroll, pin, unpin, edit };
        fn roleOf(comptime r: []const u8) Part {
            const names = .{ .{ "window top", .top }, .{ "window bottom", .bottom }, .{ "window place", .place }, .{ "window gap", .gap }, .{ "text", .row_text }, .{ "window filler", .filler }, .{ "window keys", .keys }, .{ "window fill", .fill_keys }, .{ "window edges", .edges } };
            inline for (names) |nm| if (comptime std.mem.eql(u8, r, nm[0])) return nm[1];
            if (comptime std.mem.startsWith(u8, r, "scroll,")) return .scroll;
            if (comptime std.mem.startsWith(u8, r, "focusin,")) return .pin;
            if (comptime std.mem.startsWith(u8, r, "focusout,")) return .unpin;
            if (comptime std.mem.startsWith(u8, r, "click,")) return .edit;
            @compileError("adapter test: a hole or handler of an unknown role in Rows.roc: " ++ r);
        }
        /// The size suffix of a size hole: the last literal of its code, or "".
        fn suffixOf(comptime code: []const u8) []const u8 {
            const ls = O.literals(code);
            return if (ls.len == 0) "" else ls[ls.len - 1];
        }
        fn size(n: u64, comptime code: []const u8) []const u8 {
            return fmt("{d}{s}", .{ n * Win.WIN.row, comptime suffixOf(code) });
        }
        fn isGap(env: []const u64) bool {
            return env[env.len - 1] >= SPACER;
        }
        fn text(f: u32, env: []const u64) []const u8 {
            inline for (comptime O.arms("boink_texts")) |a| if (f == K_TEXT + a.n) {
                // Only the plan holes (top, bottom, keys) read the plan, so only they run the filter.
                switch (comptime roleOf(a.role)) {
                    .top => return size(Win.firstOf(plan()), a.code),
                    .bottom => return size(Win.after(plan()), a.code),
                    // `if (Lift.window_is_gap(env, d)) "<gap branch>" else "<row branch>"`
                    .place => {
                        const ls = comptime O.literals(a.code);
                        return if (isGap(env)) ls[0] else ls[1];
                    },
                    .gap => return size(env[env.len - 1] -| SPACER, a.code),
                    // `Lift.window_edges` (MC4b): the rows just above and below the window.
                    .edges => {
                        const p = plan();
                        const a_: ?[]const u8 = if (p.start > 0) Win.ROWS.items[src(p.start - 1)] else null;
                        const z_: ?[]const u8 = if (p.end < p.len) Win.ROWS.items[src(p.end)] else null;
                        return fmt("{s} {s} {s} {s}", .{ if (a_) |x| fmt("{d}", .{x.len}) else "-", if (z_) |x| fmt("{d}", .{x.len}) else "-", a_ orelse "", z_ orelse "" });
                    },
                    // A filler (a schema with `fill`): its constant size.
                    .filler => return comptime O.literals(a.code)[0],
                    .row_text => {
                        if (isGap(env)) @panic("Rows.roc: the row text of a gap");
                        return Win.ROWS.items[env[env.len - 1]];
                    },
                    else => @panic("Rows.roc: a text op on a hole that is not a text"),
                }
            };
            std.debug.panic("adapter test: no text hole {d} in Rows.roc", .{f});
        }
        /// `Lift.window_keys`: the indexed keys of the mounted places.
        fn keys(f: u32, _: []const u64) []const []const u8 {
            inline for (comptime O.arms("boink_keys")) |a| if (f == K_KEYS + a.n) {
                const p = plan();
                switch (comptime roleOf(a.role)) {
                    .keys => {},
                    // `Lift.window_fill_keys` (a schema with `fill`; none with `stripe` 1).
                    .fill_keys => {
                        const n = Win.fillCount(Win.firstOf(p), Win.WIN.stripe);
                        const out = FA.alloc([]const u8, n) catch oomF();
                        for (out, 0..) |*o, i| o.* = fmt("{d}", .{i});
                        return out;
                    },
                    else => @panic("Rows.roc: a keys op on a hole that is not a keys hole"),
                }
                var out: std.ArrayList([]const u8) = .empty;
                const row = struct {
                    fn add(o: *std.ArrayList([]const u8), at: u64) void {
                        const i = src(at);
                        o.append(FA, fmt("\x01{d} {s}", .{ i, Win.ROWS.items[i] })) catch oomF();
                    }
                }.add;
                const gap = struct {
                    fn add(o: *std.ArrayList([]const u8), n: u64, stripe: u64) void {
                        const g = Win.gapCount(n, stripe);
                        if (g == 0) return;
                        o.append(FA, fmt("\x01{d} \x01gap {d}", .{ SPACER + n, n })) catch oomF();
                        for (1..g) |j| o.append(FA, fmt("\x01{d} \x01fill {d}", .{ SPACER, j })) catch oomF();
                    }
                }.add;
                switch (p.pin) {
                    .above => |i| {
                        row(&out, i);
                        gap(&out, p.start - i - 1, p.stripe);
                    },
                    else => {},
                }
                for (p.start..p.end) |i| row(&out, i);
                switch (p.pin) {
                    .below => |i| {
                        gap(&out, i - p.end, p.stripe);
                        row(&out, i);
                    },
                    else => {},
                }
                return out.items;
            };
            std.debug.panic("adapter test: no keys hole {d} in Rows.roc", .{f});
        }
        pub fn branch(f: u32, key: []const u8) []const TOp {
            inline for (comptime O.branches()) |b| if (f == K_BRANCH + b.table) {
                const yes = comptime O.spec(b.yes);
                const no = comptime O.spec(b.no);
                return if (std.mem.eql(u8, key, b.key)) &yes else &no;
            };
            std.debug.panic("adapter test: no branch table {d} in Rows.roc", .{f});
        }
        fn act(f: u32, _: u32, env: []const u64, ev: []const u8) void {
            inline for (comptime O.arms("boink_acts")) |a| if (f == K_ACT + a.n) {
                switch (comptime roleOf(a.role)) {
                    // `Lift.window_scrolled`: "TOP HEIGHT"; a height of 0 keeps the height.
                    .scroll => {
                        var it = std.mem.splitScalar(u8, ev, ' ');
                        const t = std.fmt.parseInt(u64, it.next() orelse return, 10) catch return;
                        Win.WIN.top = t;
                        const h = std.fmt.parseInt(u64, it.next() orelse return, 10) catch return;
                        if (h > 0) Win.WIN.height = h;
                    },
                    // `Lift.window_pinned` and `window_unpinned` (the `pin` of the macos window
                    // entry): the row's env entry is its index in the list.
                    .pin => {
                        const i = env[env.len - 1];
                        Win.WIN.focus = Win.ROWS.items[i];
                        Win.WIN.focus_at = i;
                    },
                    .unpin => if (Win.WIN.focus_at == env[env.len - 1]) {
                        Win.WIN.focus = "";
                    },
                    // The button writes the list or the filter's field (its write set is the
                    // op's `b`); the step's edit stands for the Roc code of the handler.
                    .edit => Win.EDIT(),
                    else => @panic("Rows.roc: a handler op on a hole"),
                }
                return;
            };
            std.debug.panic("adapter test: no handler {d} in Rows.roc", .{f});
        }
        fn reply(_: u32, _: i64) void {
            unreachable;
        }
        /// The static render of the model (`View.render` of `Rows.view`, `Keep.view`).
        fn render() []const u8 {
            const p = plan();
            const gap = "<list-gap rows=\"{d}\"></list-gap>";
            var out: std.ArrayList(u8) = .empty;
            out.appendSlice(GPA, "<vstack><button>" ++ button ++ "</button><list>") catch oomF();
            out.appendSlice(GPA, fmt(gap, .{Win.firstOf(p) * Win.WIN.row})) catch oomF();
            for (keys(WIN_KEYS, &.{})) |k| {
                const sp = std.mem.indexOfScalar(u8, k, ' ').?;
                const e = std.fmt.parseInt(u64, k[1..sp], 10) catch unreachable;
                if (e >= SPACER)
                    out.appendSlice(GPA, fmt(gap, .{(e - SPACER) * Win.WIN.row})) catch oomF()
                else
                    out.appendSlice(GPA, fmt("<row><text>{s}</text></row>", .{Win.ROWS.items[e]})) catch oomF();
            }
            out.appendSlice(GPA, fmt(gap, .{Win.after(p) * Win.WIN.row})) catch oomF();
            out.appendSlice(GPA, "</list></vstack>") catch oomF();
            return out.items;
        }
    };
}

const BoinkWin = BoinkWinOf(BoinkOut, "edit");

/// The fixture again as a type of its own, so a second test gets a new adapter.
fn BoinkWinAgain(comptime tag: u8) type {
    return struct {
        const TAG = tag;
        const OPS = BoinkWin.OPS;
        const text = BoinkWin.text;
        const keys = BoinkWin.keys;
        const act = BoinkWin.act;
        const reply = BoinkWin.reply;
        const render = BoinkWin.render;
        pub const branch = BoinkWin.branch;
    };
}

/// The C3 gate after a step on the boink op list: as `winCheck` (the replay equals the
/// reference, the table from the records, no px, no STYLE record), and the place of
/// each mounted row in the table is its index in the list.
fn boinkWinCheck(R: *Replay, list: u32) !void {
    try boinkWinCheckOf(BoinkWin, R, list);
}

/// `boinkWinCheck` of the fixture `B`: with a filter the table counts the kept rows, and
/// the row at place `k` is the kept row at place `k`.
fn boinkWinCheckOf(comptime B: type, R: *Replay, list: u32) !void {
    try tt.expectEqualStrings(B.render(), R.dump());
    try tt.expectEqual(@as(usize, 0), R.px_values);
    try tt.expectEqual(@as(usize, 0), R.counts[ops.STYLE]);
    const t = try Table.read(R, list);
    const p = B.plan();
    try tt.expectEqual(p.len, t.len);
    try tt.expectEqual(@as(usize, 2), t.gaps);
    try tt.expectEqual(p.end - p.start, @as(u64, t.at.items.len));
    for (t.at.items, 0..) |at, k| try tt.expectEqual(p.start + k, at);
    for (t.at.items, t.ids.items) |i, id| try tt.expectEqualStrings(Win.ROWS.items[B.src(i)], id);
}

test "LW4 C3, 100 rows: the boink op list of a windowed each gives the gaps of the Mac.roc expects" {
    // The op list is boink's: the list's scroll handler (mode 4) and one each, of a switch.
    try tt.expectEqualStrings("list", BoinkWin.OPS[5].a.s);
    const T = Harness(BoinkWin);
    const R = &T.REPLAY;
    Win.reset(100, .{ .top = 0, .height = 3, .overscan = 2 });
    T.start();
    // One list slot: the rows; no filler each (C3).
    try tt.expectEqual(@as(usize, 1), R.lists);
    const list = winList(R);
    try boinkWinCheck(R, list);
    try tt.expectEqualStrings("0 94", winGaps(R));
    try T.fire(list, "scroll", "20 3");
    try boinkWinCheck(R, list);
    try tt.expectEqualStrings("18 74", winGaps(R));
    try T.fire(list, "scroll", "21 3");
    try boinkWinCheck(R, list);
    try tt.expectEqualStrings("19 73", winGaps(R));
    // A one-row scroll: one place in (the CLONE of its anchor and of its row branch, the
    // row's text), one place out (REMOVE), the two gaps' `rows`: 6 records, as T13b.
    try tt.expectEqual(@as(usize, 2), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(usize, 2), T.count(ops.ATTR));
    try tt.expectEqual(@as(usize, 1), T.count(ops.TEXT));
    try tt.expectEqual(@as(usize, 6), T.REPLAY.total);
    // The edit button drops the first row (the Roc code of Rows.boink).
    try editWith(T, struct {
        fn f() void {
            _ = Win.ROWS.orderedRemove(0);
        }
    }.f);
    try boinkWinCheck(R, list);
    try tt.expectEqualStrings("19 72", winGaps(R));
    try T.noReport();
}

test "LW4 C3 pin: the focus handlers of the boink op list keep a focused row mounted below the window" {
    const T = Harness(BoinkWinAgain(2));
    const R = &T.REPLAY;
    Win.reset(100, .{ .top = 0, .height = 3, .overscan = 2 });
    T.start();
    const list = winList(R);
    try T.fire(list, "scroll", "20 3");
    // `focusin` on the row, as the table's cell sends it (M6): it stays mounted out of the window.
    try T.fire(winRow(R, "r20"), "focusin", "");
    try T.fire(list, "scroll", "60 3");
    try tt.expectEqualStrings(BoinkWin.render(), R.dump());
    try tt.expectEqualStrings("20 37 34", winGaps(R));
    try T.fire(list, "scroll", "0 3");
    try tt.expectEqualStrings(BoinkWin.render(), R.dump());
    try tt.expectEqualStrings("0 14 79", winGaps(R));
    try T.fire(winRow(R, "r20"), "focusout", "");
    try tt.expectEqualStrings("0 94", winGaps(R));
    try T.noReport();
}

test "LW4 C3, 100,000 rows: the T4w steps on the boink op list give a start index and a row count, no px" {
    const T = Harness(BoinkWinAgain(1));
    const R = &T.REPLAY;
    Win.reset(100_000, .{ .top = 0, .height = 30, .overscan = 4 });
    T.start();
    const list = winList(R);
    try boinkWinCheck(R, list);
    for ([_][]const u8{ "50000 30", "50001 30", "50005 30", "99970 30" }) |ev| {
        try T.fire(list, "scroll", ev);
        try boinkWinCheck(R, list);
    }
    // Insert one row above the window, then one in it; remove them again.
    Edits.AT = @intCast(Win.plan().start + 3);
    for ([_]*const fn () void{ Edits.insertA, Edits.insertB, Edits.removeA, Edits.removeB }) |f| {
        try editWith(T, f);
        try boinkWinCheck(R, list);
    }
    // Filter: every third row. The window is past the end (T14 A5 clamps it): 0 rows.
    try editWith(T, Edits.filter);
    try boinkWinCheck(R, list);
    try tt.expectEqual(@as(u64, 33_334), Win.plan().len);
    try T.fire(list, "scroll", "100 30");
    try boinkWinCheck(R, list);
    try T.noReport();
}

// ---------------------------------------------------------------------------
// Fixture: the windowed list over `keep_if` of a .boink template (LW6, Keep.boink of
// tests/boink/target_macos_window)
// ---------------------------------------------------------------------------

/// boink's module of tests/boink/target_macos_window/Keep.boink on the macOS target.
const KEEP_ROC = @embedFile("target_macos_window_keep");
const BoinkKeep = BoinkWinOf(BoinkOutOf(KEEP_ROC), "more");

test "LW6 C3: the boink op list of a windowed each over keep_if, a filter step and scrolls, no px" {
    try tt.expectEqualStrings("list", BoinkKeep.OPS[5].a.s);
    const T = Harness(BoinkKeep);
    const R = &T.REPLAY;
    Win.resetKeep(100, .{ .top = 0, .height = 3, .overscan = 2 });
    T.start();
    const list = winList(R);
    try boinkWinCheckOf(BoinkKeep, R, list);
    try tt.expectEqualStrings("0 94", winGaps(R));
    try T.fire(list, "scroll", "20 3");
    try boinkWinCheckOf(BoinkKeep, R, list);
    try tt.expectEqualStrings("18 74", winGaps(R));
    // The filter step: `lo` 1 keeps 75 rows (not 0, 4, 8, ...). The window keeps its place
    // and counts kept rows: kept places 18 to 25 are the rows 25 to 34 without 28 and 32.
    Win.EDIT = Win.moreLo;
    try T.fire(R.node(R.node(0).kids.items[0]).kids.items[0], "click", "");
    try boinkWinCheckOf(BoinkKeep, R, list);
    try tt.expectEqualStrings("18 49", winGaps(R));
    try tt.expectEqualStrings("25 26 27 29 30 31 33 34", try winTexts(R));
    // A one-row scroll after the filter: the same 6 records as without a filter (2 CLONE,
    // 1 TEXT, 1 REMOVE, 2 ATTR). The engine calls the 3 holes of the plan (top, bottom,
    // keys), and each runs the filter once over the rows: 3 times 100 filter calls (R5).
    // The debug check (`CHECK`, on in this harness) calls each hole again after the
    // refresh, so the count is taken with it off, as in a release host.
    const before = Win.KEEP_CALLS;
    T.A.E.CHECK = false;
    try T.fire(list, "scroll", "21 3");
    T.A.E.CHECK = true;
    try tt.expectEqual(@as(usize, 3 * 100), Win.KEEP_CALLS - before);
    try tt.expectEqual(@as(usize, 6), T.REPLAY.total);
    try boinkWinCheckOf(BoinkKeep, R, list);
    try tt.expectEqualStrings("19 48", winGaps(R));
    // A filter step past the end: `lo` 3 keeps 25 rows, the start clamps to the kept
    // length (no row); the list sends its clamped first row (A5) and the last rows mount.
    try T.fire(list, "scroll", "60 3");
    Win.LO = 2;
    try T.fire(R.node(R.node(0).kids.items[0]).kids.items[0], "click", "");
    try boinkWinCheckOf(BoinkKeep, R, list);
    try tt.expectEqualStrings("25 0", winGaps(R));
    try T.fire(list, "scroll", "22 3");
    try boinkWinCheckOf(BoinkKeep, R, list);
    try tt.expectEqualStrings("20 0", winGaps(R));
    try tt.expectEqualStrings("83 87 91 95 99", try winTexts(R));
    try T.noReport();
}

/// The texts of the mounted rows, in order.
fn winTexts(R: *Replay) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (R.node(winList(R)).kids.items) |k| {
        if (!std.mem.eql(u8, R.node(k).name, "row")) continue;
        if (out.items.len > 0) out.append(FA, ' ') catch oomF();
        out.appendSlice(FA, R.textUnder(k)) catch oomF();
    }
    return out.items;
}

test {
    _ = ops;
}

// ---------------------------------------------------------------------------
// T18a: the animation hooks and their records (docs/ANIMATION_DESIGN.md 4.2 to 4.7)
// ---------------------------------------------------------------------------

/// <div on change: the label> <button toggle> {#show F_OPEN} <p in out>hello</p> {/show}
/// <ul on input: the keys> {#each F_KEYS} <li in out animate>{key}{label}</li> {/each} </ul> </div>
const Anim = struct {
    var OPEN: bool = false;
    var KEYS: std.ArrayList([]const u8) = .empty;
    var LABEL: []const u8 = "";
    const SPEC = "tween duration=200 delay=0 easing=linear frames=0%25{opacity:0}";
    const FLIP_SPEC = "tween duration=200 delay=0 easing=outCubic frames=0%25{mx:1;my:1}";

    const F_OPEN = K_TEXT + 1;
    const F_ITEM = K_TEXT + 2;
    const F_KEYS = K_KEYS + 1;
    const A_TOGGLE = K_ACT + 1;
    const A_SET = K_ACT + 2;
    const A_LABEL = K_ACT + 3;

    const OPS = [_]TOp{
        el("div", 3),
        on("change", 0, A_LABEL),
        el("button", 1),
        on("click", 0, A_TOGGLE),
        txt("toggle"),
        show(F_OPEN),
        el("p", 1),
        static("data-boink-in", SPEC),
        static("data-boink-out", SPEC),
        txt("hello"),
        el("ul", 1),
        on("input", 0, A_SET),
        each(F_KEYS),
        el("li", 1),
        static("data-boink-in", SPEC),
        static("data-boink-out", SPEC),
        static("data-boink-animate", FLIP_SPEC),
        textOf(F_ITEM),
    };

    fn text(f: u32, env: []const u64) []const u8 {
        return switch (f) {
            F_OPEN => if (OPEN) "1" else "",
            F_ITEM => fmt("{s}{s}", .{ KEYS.items[env[env.len - 1]], LABEL }),
            else => unreachable,
        };
    }
    fn keys(_: u32, _: []const u64) []const []const u8 {
        return KEYS.items;
    }
    fn act(f: u32, _: u32, _: []const u64, ev: []const u8) void {
        switch (f) {
            A_TOGGLE => OPEN = !OPEN,
            A_SET => setKeys(ev),
            A_LABEL => LABEL = dupe(ev),
            else => unreachable,
        }
    }
    fn setKeys(csv: []const u8) void {
        KEYS = .empty;
        if (csv.len == 0) return;
        var it = std.mem.splitScalar(u8, csv, ',');
        while (it.next()) |k| KEYS.append(GPA, dupe(k)) catch oomF();
    }
    fn reply(_: u32, _: i64) void {
        unreachable;
    }
    fn render() []const u8 {
        return "";
    }
};

/// The fixture again as a type of its own, so a second test gets a new adapter.
fn AnimAgain(comptime tag: u8) type {
    return struct {
        const TAG = tag;
        const OPS = Anim.OPS;
        const text = Anim.text;
        const keys = Anim.keys;
        const act = Anim.act;
        const reply = Anim.reply;
        const render = Anim.render;
    };
}

/// The animation records of the last batch by kind.
fn animCount(R: *const Replay, code: u32) usize {
    var n: usize = 0;
    for (R.anim.items) |o| n += @intFromBool(o.code == code);
    return n;
}

fn animOf(R: *const Replay, code: u32) ops.Op {
    for (R.anim.items) |o| if (o.code == code) return o;
    std.debug.panic("no animation record {d} in the batch", .{code});
}

/// The host's end of an outro: `boink_engine_left`, then the batch it made.
fn left(comptime T: type, bh: u32) bool {
    const ok = T.A.left(bh);
    T.sync();
    return ok;
}

/// The block handle of the LEAVE record in the batch whose first node holds `text`.
fn leaveOf(R: *Replay, text: []const u8) u32 {
    for (R.anim.items) |o| {
        if (o.code == ops.LEAVE and std.mem.eql(u8, R.textUnder(o.b), text)) return o.a;
    }
    std.debug.panic("no LEAVE of {s}", .{text});
}

/// The texts of the items of ul `ul`, in order.
fn itemTexts(R: *Replay, ul: u32) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (R.node(ul).kids.items) |k| {
        if (R.node(k).kind == ops.PROTO_ELEMENT) out.appendSlice(FA, R.textUnder(k)) catch oomF();
    }
    return out.items;
}

fn animButton(R: *Replay) u32 {
    return R.find(0, "button", "").?;
}

test "T18a: the first mount plays nothing; a show part intro, leave, left, and revive before left" {
    const T = Harness(Anim);
    const R = &T.REPLAY;
    Anim.OPEN = false;
    Anim.setKeys("");
    T.start();
    for ([_]u32{ ops.INTRO, ops.LEAVE, ops.REVIVE, ops.FLIP }) |c| try tt.expectEqual(@as(usize, 0), T.count(c));
    try tt.expectEqual(@as(?u32, null), R.find(0, "p", ""));
    const btn = animButton(R);

    // Show: the part is mounted by a refresh, so its intro plays: one INTRO of its one node.
    try T.fire(btn, "click", "");
    const p = R.find(0, "p", "").?;
    try tt.expectEqual(@as(usize, 1), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 1), T.count(ops.INTRO));
    try tt.expectEqual(@as(usize, 0), T.count(ops.LEAVE));
    const intro = animOf(R, ops.INTRO);
    try tt.expectEqual(p, intro.a);
    try tt.expectEqual(p, intro.b);
    try tt.expectEqual(R.node(p).base, intro.d);
    // The spec rides in the template's ATTRDEF records (static `data-boink-in`).
    try tt.expectEqualStrings(Anim.SPEC, Replay.attrOf(R.node(p), "data-boink-in").?);

    // Hide: the block has an outro. It leaves: a LEAVE record, no REMOVE, the node stays.
    try T.fire(btn, "click", "");
    try tt.expectEqual(@as(usize, 1), T.count(ops.LEAVE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.REMOVE));
    try tt.expectEqual(@as(?u32, p), R.find(0, "p", ""));
    const lv = animOf(R, ops.LEAVE);
    try tt.expectEqual(p, lv.b);
    try tt.expectEqual(p, lv.c);
    try tt.expect(!T.A.live(lv.a)); // frozen: not live, not mounted
    try tt.expectEqual(@as(u32, 1), T.A.E.LEAVING);

    // The outro ended: `left` removes its nodes and frees it. Again: a stale handle, no record.
    try tt.expect(left(T, lv.a));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(?u32, null), R.find(0, "p", ""));
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    try tt.expect(!left(T, lv.a));
    try tt.expectEqual(@as(usize, 0), R.total);

    // Revive: show, hide, show again before `left`. The block comes back: a REVIVE of the
    // same nodes and the same block handle, no new CLONE, no INTRO, no REMOVE.
    try T.fire(btn, "click", "");
    const p2 = R.find(0, "p", "").?;
    try T.fire(btn, "click", "");
    const lv2 = animOf(R, ops.LEAVE);
    try T.fire(btn, "click", "");
    try tt.expectEqual(@as(usize, 1), T.count(ops.REVIVE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.INTRO));
    try tt.expectEqual(@as(usize, 0), T.count(ops.REMOVE));
    const rv = animOf(R, ops.REVIVE);
    try tt.expectEqual(p2, rv.a);
    try tt.expectEqual(p2, rv.b);
    try tt.expectEqual(lv2.a, rv.c);
    try tt.expectEqual(@as(?u32, p2), R.find(0, "p", ""));
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    // The outro's late end finds a live block: no record, the node stays.
    try tt.expect(!left(T, lv2.a));
    try tt.expectEqual(@as(usize, 0), R.total);
    try tt.expectEqual(@as(?u32, p2), R.find(0, "p", ""));

    // Hide and leave once more, left: the revived block goes like any other.
    try T.fire(btn, "click", "");
    try tt.expect(left(T, animOf(R, ops.LEAVE).a));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(?u32, null), R.find(0, "p", ""));
    try T.noReport();
}

test "T18a: a keyed each with animate: FLIP before the changes, INTRO, LEAVE and REVIVE of items; a hole update plays nothing" {
    const T = Harness(AnimAgain(1));
    const R = &T.REPLAY;
    Anim.OPEN = false;
    Anim.setKeys("a,b,c");
    Anim.LABEL = "";
    T.start();
    for ([_]u32{ ops.INTRO, ops.LEAVE, ops.REVIVE, ops.FLIP }) |c| try tt.expectEqual(@as(usize, 0), T.count(c));
    const ul = R.find(0, "ul", "").?;
    const div = R.node(0).kids.items[0];

    // A pure hole update (the label of every item): no FLIP, no animation record.
    try T.fire(div, "change", "!");
    try tt.expectEqual(@as(usize, 3), T.count(ops.TEXT));
    try tt.expectEqual(@as(usize, 0), R.anim.items.len);

    // A reorder: one FLIP, before its first MOVE, naming the each's anchor (a node of the
    // ul's children after the items); no intro, no outro.
    try T.fire(ul, "input", "c,b,a");
    try tt.expectEqual(@as(usize, 1), T.count(ops.FLIP));
    try tt.expectEqual(@as(usize, 1), R.anim.items.len);
    try tt.expect(T.count(ops.MOVE) > 0);
    const anchor = animOf(R, ops.FLIP).a;
    try tt.expectEqual(ul, R.node(anchor).parent);
    try tt.expectEqual(ops.PROTO_ANCHOR, R.node(anchor).kind);

    // An insert: FLIP and the new item's INTRO.
    try T.fire(ul, "input", "c,b,a,d");
    try tt.expectEqual(@as(usize, 1), T.count(ops.FLIP));
    try tt.expectEqual(@as(usize, 1), T.count(ops.INTRO));
    try tt.expectEqual(@as(usize, 0), T.count(ops.LEAVE));
    const d_item = animOf(R, ops.INTRO).a;
    try tt.expectEqualStrings("d!", R.textUnder(d_item));

    // A removal: FLIP and LEAVE of item b, which stays in the tree; no REMOVE until `left`.
    try T.fire(ul, "input", "c,a,d");
    try tt.expectEqual(@as(usize, 1), T.count(ops.FLIP));
    try tt.expectEqual(@as(usize, 1), T.count(ops.LEAVE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.REMOVE));
    const b_leave = animOf(R, ops.LEAVE);
    try tt.expectEqualStrings("b!", R.textUnder(b_leave.b));
    try tt.expectEqual(ul, R.node(b_leave.b).parent);
    // Two keys leave at once (a and d): two more LEAVE records, still no REMOVE.
    try T.fire(ul, "input", "c");
    try tt.expectEqual(@as(usize, 2), T.count(ops.LEAVE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.REMOVE));
    try tt.expectEqual(@as(u32, 3), T.A.E.LEAVING);
    const a_handle = leaveOf(R, "a!");
    const d_handle = leaveOf(R, "d!");
    // Item a comes back before its outro ended: REVIVE of its nodes, no new CLONE, no INTRO.
    try T.fire(ul, "input", "c,a");
    try tt.expectEqual(@as(usize, 1), T.count(ops.REVIVE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.CLONE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.INTRO));
    try tt.expectEqual(@as(usize, 1), T.count(ops.FLIP));
    try tt.expectEqualStrings("a!", R.textUnder(animOf(R, ops.REVIVE).a));
    try tt.expectEqual(a_handle, animOf(R, ops.REVIVE).c);
    try tt.expectEqual(@as(u32, 2), T.A.E.LEAVING);
    // The outros of b and d end: their nodes go. The late end of a's outro is a no-op.
    try tt.expect(left(T, b_leave.a));
    try tt.expect(left(T, d_handle));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expect(!left(T, a_handle));
    try tt.expectEqual(@as(usize, 0), R.total);
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    try tt.expectEqualStrings("c!a!", itemTexts(R, ul));
    try T.noReport();
}

// The header names every slot kind the engine emits, with the engine's value (non-Zig hosts
// hard-code no number).
fn headerValue(comptime name: []const u8) !u32 {
    const h = @embedFile("boink_engine.h");
    const at = std.mem.indexOf(u8, h, name ++ " = ") orelse return error.NameMissing;
    var i = at + name.len + 3;
    var v: u32 = 0;
    while (i < h.len and h[i] >= '0' and h[i] <= '9') : (i += 1) v = v * 10 + (h[i] - '0');
    return v;
}

test "boink_engine.h: the SLOT kind names equal the engine's" {
    try tt.expectEqual(@as(u32, compile.SLOT_EACH), try headerValue("BOINK_SLOT_EACH"));
    try tt.expectEqual(@as(u32, compile.SLOT_SHOW), try headerValue("BOINK_SLOT_SHOW"));
    try tt.expectEqual(@as(u32, compile.SLOT_SWITCH), try headerValue("BOINK_SLOT_SWITCH"));
    try tt.expectEqual(@as(u32, compile.SLOT_EACH_SEL), try headerValue("BOINK_SLOT_EACH_SEL"));
    try tt.expectEqual(@as(u32, compile.SLOT_EACH_DEPS), try headerValue("BOINK_SLOT_EACH_DEPS"));
    try tt.expectEqual(@as(u32, compile.SLOT_GATE), try headerValue("BOINK_SLOT_GATE"));
    try tt.expectEqual(@as(u32, compile.DERIVE), try headerValue("BOINK_SLOT_DERIVE"));
    try tt.expectEqual(@as(u32, compile.AWAIT), try headerValue("BOINK_SLOT_AWAIT"));
}

/// `Win` again with the row template marked for animation: `data-boink-in`, `-out`, `-animate`.
fn AnimWin(comptime tag: u8) type {
    return struct {
        const TAG = tag;
        const OPS = Win.OPS;
        const text = Win.text;
        const keys = Win.keys;
        const act = Win.act;
        const reply = Win.reply;
        const render = Win.render;
        const ROW = [_]TOp{
            el("row", 1),
            static("data-boink-in", Anim.SPEC),
            static("data-boink-out", Anim.SPEC),
            static("data-boink-animate", Anim.FLIP_SPEC),
            onWin("focusin", Win.SHAPE, Win.A_PIN),
            onWin("focusout", Win.SHAPE, Win.A_UNPIN),
            textOf(Win.F_ROWTEXT),
        };
        pub fn branch(f: u32, key: []const u8) []const TOp {
            if (f != Win.B_WIN) unreachable;
            return if (std.mem.eql(u8, key, "g")) &Win.GAP else &ROW;
        }
    };
}

// A scroll of a windowed each is a window move (its acts have `n` WINDOW_N, as Lift gives them):
// the rows that it mounts and unmounts play no intro, outro or FLIP (MC4, ANIMATION_DESIGN 4.7),
// also with the row's FLIP mark on the item (MC4c). The rows go at once (REMOVE).
test "T18a: a windowed each emits no animation record, and its rows go with a REMOVE" {
    const T = Harness(AnimWin(1));
    const R = &T.REPLAY;
    Win.reset(100, .{ .top = 0, .height = 3, .overscan = 2 });
    T.start();
    try tt.expectEqual(@as(usize, 0), R.anim.items.len);
    const list = winList(R);
    var cloned: usize = 0;
    var removed: usize = 0;
    for ([_][]const u8{ "20 3", "21 3", "22 3", "60 3", "0 3", "21 3" }) |scroll| {
        try T.fire(list, "scroll", scroll);
        try tt.expectEqual(@as(usize, 0), R.anim.items.len);
        for ([_]u32{ ops.INTRO, ops.LEAVE, ops.REVIVE, ops.FLIP }) |c| try tt.expectEqual(@as(usize, 0), T.count(c));
        cloned += T.count(ops.CLONE);
        removed += T.count(ops.REMOVE);
    }
    try tt.expect(cloned > 0 and removed > 0);
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    try T.noReport();
}

/// `AnimWin` with the place switch as `Lift.each_window` gives it: kind 3, a wrapper (EI1).
fn AnimWinWrap(comptime tag: u8) type {
    return struct {
        const B = AnimWin(tag);
        const TAG = tag;
        const OPS = blk: {
            var o = Win.OPS;
            for (&o) |*x| if (x.code == compile.SWITCH) {
                x.n = compile.WRAP_N;
            };
            break :blk o;
        };
        const text = Win.text;
        const keys = Win.keys;
        const act = Win.act;
        const reply = Win.reply;
        const render = Win.render;
        pub const branch = B.branch;
    };
}

// EI1 (ANIMATION_DESIGN 4.7): a model write that inserts or removes a row inside the window
// plays the row's own intro and outro. The records name the row (the branch of the place
// switch), not its item: the range ends at the row element and `base` is the row's clone,
// so the host plays the row's own elements. `boink_engine_left` with the LEAVE's handle ends
// the item's leave. A scroll still plays nothing.
test "EI1: a windowed row inserted or removed by a model write plays its own intro and outro; LEAVE names the row" {
    const T = Harness(AnimWinWrap(2));
    const R = &T.REPLAY;
    Win.reset(100, .{ .top = 0, .height = 3, .overscan = 2 });
    T.start();
    try tt.expectEqual(@as(usize, 0), R.anim.items.len);
    Edits.AT = 1;
    try editWith(T, Edits.insertB);
    try tt.expectEqual(@as(usize, 1), T.count(ops.INTRO));
    const in = animOf(R, ops.INTRO);
    try tt.expectEqualStrings("row", R.node(in.b).name);
    try editWith(T, Edits.removeB);
    try tt.expectEqual(@as(usize, 1), T.count(ops.LEAVE));
    try tt.expectEqual(@as(usize, 0), T.count(ops.REMOVE));
    const lv = animOf(R, ops.LEAVE);
    // The range of the row's clone: its last node is the row element, not the item's anchor.
    try tt.expectEqualStrings("row", R.node(lv.c).name);
    try tt.expectEqual(ops.PROTO_ELEMENT, R.node(lv.c).kind);
    try tt.expectEqual(@as(u32, 2), T.A.E.LEAVING);
    try tt.expect(left(T, lv.a));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    // A scroll: no animation record.
    try T.fire(winList(R), "scroll", "20 3");
    try tt.expectEqual(@as(usize, 0), R.anim.items.len);
    try T.noReport();
}

test "boink_engine.h: the animation record codes equal ops.zig's, and boink_engine_left is declared" {
    try tt.expectEqual(ops.INTRO, try headerValue("BOINK_OP_INTRO"));
    try tt.expectEqual(ops.LEAVE, try headerValue("BOINK_OP_LEAVE"));
    try tt.expectEqual(ops.REVIVE, try headerValue("BOINK_OP_REVIVE"));
    try tt.expectEqual(ops.FLIP, try headerValue("BOINK_OP_FLIP"));
    try tt.expectEqual(ops.LAZY, try headerValue("BOINK_OP_LAZY"));
    try tt.expectEqual(@as(u32, compile.SLOT_LAZY), try headerValue("BOINK_SLOT_LAZY"));
    for ([_][]const u8{ "boink_engine_lazy_range(", "boink_engine_lazy_pin(", "boink_engine_lazy_find(" }) |f| try tt.expect(std.mem.indexOf(u8, @embedFile("boink_engine.h"), f) != null);
    try tt.expect(std.mem.indexOf(u8, @embedFile("boink_engine.h"), "uint32_t boink_engine_left(uint32_t block);") != null);
}
