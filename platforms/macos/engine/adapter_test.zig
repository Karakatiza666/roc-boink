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
//! reach their handlers); stage 1 timers and failed replies.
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
        pub const CallArg = struct { model: usize, env: List(u64), ev: TS, block: u64 };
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
        /// The host log: the lines that came, to check the dev warning.
        pub var LOGGED: usize = 0;
        pub var LOG_LAST: [256]u8 = undefined;
        pub var LOG_LEN: usize = 0;
        pub fn log(msg: []const u8) void {
            LOGGED += 1;
            LOG_LEN = @min(msg.len, LOG_LAST.len);
            @memcpy(LOG_LAST[0..LOG_LEN], msg[0..LOG_LEN]);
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
    block: u64,
};

/// A list row (C2): the CLONE of a list's child template, with its handle range.
const Row = struct { base: u32, n: u32, block: u64 };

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
        r.nodes.append(GPA, Node{ .kind = ops.PROTO_ELEMENT, .name = "#root", .attrs = &.{}, .set = &.{}, .parent = NONE, .tmpl = NONE, .base = 0, .block = adapter.NO_HANDLE }) catch oomF();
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
                if (op.block == adapter.NO_HANDLE) std.debug.panic("C5: CLONE at {d} has no block handle", .{op.b});
                for (t.protos, 0..) |p, pi| {
                    const attrs = FA.dupe(PAttr, p.attrs) catch oomF();
                    const set = FA.alloc(bool, attrs.len) catch oomF();
                    for (attrs, set) |a, *x| x.* = a.code == ops.ATTR_STATIC;
                    const h = op.b + @as(u32, @intCast(pi));
                    r.put(h, .{ .kind = p.kind, .name = p.name, .attrs = attrs, .set = set, .parent = NONE, .tmpl = op.a, .base = op.b, .block = op.block });
                    if (p.parent == NONE) {
                        r.insertBefore(h, op.c);
                    } else {
                        r.node(h).parent = op.b + p.parent;
                        r.node(op.b + p.parent).kids.append(GPA, h) catch oomF();
                    }
                }
                if (op.a < r.is_row.items.len and r.is_row.items[op.a])
                    r.rows.put(GPA, op.b, .{ .base = op.b, .n = @intCast(t.protos.len), .block = op.block }) catch oomF();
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
    fn route(r: *Replay, h: u32, event: []const u8) struct { block: u64, handler: u32 } {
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
    fn act(f: u32, _: u64, _: []const u64, _: []const u8) void {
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
    fn act(f: u32, _: u64, env: []const u64, ev: []const u8) void {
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
    pub var HOST: ?*const fn (u64, []const u8, u64, u32) void = null;
    pub var HOST_FAIL: ?*const fn (u64, u32) void = null;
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
    fn act(f: u32, block: u64, _: []const u64, _: []const u8) void {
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
    const Start = struct { owner: u64, env: []const u64 };
    var ITEMS: std.ArrayList(Item) = .empty;
    var NEXT: u64 = 0;
    var STARTS: std.ArrayList(Start) = .empty;
    var FREED: std.ArrayList(u64) = .empty;
    var ADD_KILL = false;
    pub var ACT: ?*const u64 = null;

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
    fn act(f: u32, _: u64, env: []const u64, _: []const u8) void {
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
    fn freed(bh: u64) void {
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
    try tt.expectEqualSlices(u64, &.{first}, TaskNodes.FREED.items);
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
    var ACT: ?*const u64 = null;
    var SEEN: ?u64 = null;
    var PENDING: ?u64 = null;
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
    fn act(f: u32, block: u64, _: []const u64, _: []const u8) void {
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
    fn act(f: u32, _: u64, _: []const u64, ev: []const u8) void {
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
fn left(comptime T: type, bh: u64) bool {
    const ok = T.A.left(bh);
    T.sync();
    return ok;
}

/// The block handle of the LEAVE record in the batch whose first node holds `text`.
fn leaveOf(R: *Replay, text: []const u8) u64 {
    for (R.anim.items) |o| {
        if (o.code == ops.LEAVE and std.mem.eql(u8, R.textUnder(o.b), text)) return o.block;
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
    try tt.expect(!T.A.live(lv.block)); // frozen: not live, not mounted
    try tt.expectEqual(@as(u32, 1), T.A.E.LEAVING);

    // The outro ended: `left` removes its nodes and frees it. Again: a stale handle, no record.
    try tt.expect(left(T, lv.block));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expectEqual(@as(?u32, null), R.find(0, "p", ""));
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    try tt.expect(!left(T, lv.block));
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
    try tt.expectEqual(lv2.block, rv.block);
    try tt.expectEqual(@as(?u32, p2), R.find(0, "p", ""));
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    // The outro's late end finds a live block: no record, the node stays.
    try tt.expect(!left(T, lv2.block));
    try tt.expectEqual(@as(usize, 0), R.total);
    try tt.expectEqual(@as(?u32, p2), R.find(0, "p", ""));

    // Hide and leave once more, left: the revived block goes like any other.
    try T.fire(btn, "click", "");
    try tt.expect(left(T, animOf(R, ops.LEAVE).block));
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
    try tt.expectEqual(a_handle, animOf(R, ops.REVIVE).block);
    try tt.expectEqual(@as(u32, 2), T.A.E.LEAVING);
    // The outros of b and d end: their nodes go. The late end of a's outro is a no-op.
    try tt.expect(left(T, b_leave.block));
    try tt.expect(left(T, d_handle));
    try tt.expectEqual(@as(usize, 1), T.count(ops.REMOVE));
    try tt.expect(!left(T, a_handle));
    try tt.expectEqual(@as(usize, 0), R.total);
    try tt.expectEqual(@as(u32, 0), T.A.E.LEAVING);
    try tt.expectEqualStrings("c!a!", itemTexts(R, ul));
    try T.noReport();
}

test "WG: the dev poll warns once for an each that is not lazy with 1000 rows or more, with the web host's text" {
    const T = Harness(AnimAgain(2));
    const R = &T.REPLAY;
    Anim.OPEN = false;
    var csv: std.ArrayList(u8) = .empty;
    defer csv.deinit(tt.allocator);
    for (0..1000) |n| try csv.print(tt.allocator, "{s}k{d}", .{ if (n == 0) "" else ",", n });
    Anim.setKeys(csv.items[0 .. csv.items.len - 5]);
    T.start();
    // 999 rows: below the threshold.
    T.A.devBigEach();
    try tt.expectEqual(@as(usize, 0), T.F.LOGGED);
    const ul = R.find(0, "ul", "").?;
    try T.fire(ul, "input", csv.items);
    T.A.devBigEach();
    try tt.expectEqual(@as(usize, 1), T.F.LOGGED);
    try tt.expect(std.mem.startsWith(u8, T.F.LOG_LAST[0..T.F.LOG_LEN], "boink: the {#each} of template "));
    try tt.expect(std.mem.endsWith(u8, T.F.LOG_LAST[0..T.F.LOG_LEN], " rows. Add lazy to mount only the rows in view (GUIDE, Lazy lists)."));
    T.A.devBigEach();
    try tt.expectEqual(@as(usize, 1), T.F.LOGGED);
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

test "boink_engine.h: the animation record codes equal ops.zig's, and boink_engine_left is declared" {
    try tt.expectEqual(ops.INTRO, try headerValue("BOINK_OP_INTRO"));
    try tt.expectEqual(ops.LEAVE, try headerValue("BOINK_OP_LEAVE"));
    try tt.expectEqual(ops.REVIVE, try headerValue("BOINK_OP_REVIVE"));
    try tt.expectEqual(ops.FLIP, try headerValue("BOINK_OP_FLIP"));
    try tt.expectEqual(ops.LAZY, try headerValue("BOINK_OP_LAZY"));
    try tt.expectEqual(@as(u32, compile.SLOT_LAZY), try headerValue("BOINK_SLOT_LAZY"));
    for ([_][]const u8{ "boink_engine_lazy_range(", "boink_engine_lazy_pin(", "boink_engine_lazy_find(" }) |f| try tt.expect(std.mem.indexOf(u8, @embedFile("boink_engine.h"), f) != null);
    try tt.expect(std.mem.indexOf(u8, @embedFile("boink_engine.h"), "uint32_t boink_engine_left(uint64_t block);") != null);
}

// ---------------------------------------------------------------------------
// H7: a block handle with a high word (generation) over 0 in the records and the entries
// ---------------------------------------------------------------------------

test "H7: the records and the entries carry the 64-bit block handle; the low word alone is a stale handle" {
    const T = Harness(AnimAgain(7));
    const R = &T.REPLAY;
    Anim.OPEN = false;
    Anim.setKeys("");
    T.start();
    const btn = animButton(R);

    // Show, hide, left: the part's slot is free with generation 1.
    try T.fire(btn, "click", "");
    try T.fire(btn, "click", "");
    const first = animOf(R, ops.LEAVE).block;
    try tt.expect(left(T, first));
    const i = T.A.E.indexOf(first);

    // A generation above 2^20: the next mount of the slot has it in the high word.
    const gen: u32 = (1 << 20) + 5;
    T.A.E.blk(i).gen = gen;
    try T.fire(btn, "click", "");
    try tt.expectEqual(@as(usize, 1), T.count(ops.CLONE));
    // The replay keeps the `block` of the CLONE on each node (it panics on a CLONE with none).
    const bh = R.node(R.find(0, "p", "").?).block;
    try tt.expectEqual(T.A.E.pack(i, gen), bh);
    try tt.expect(bh >> 32 != 0);
    try tt.expect(T.A.live(bh));
    try tt.expect(!T.A.live(bh & 0xFFFF_FFFF)); // cut to 32 bits: generation 0, stale

    // The LEAVE record and `left` take the whole handle; the low word does nothing.
    try T.fire(btn, "click", "");
    const lv = animOf(R, ops.LEAVE);
    try tt.expectEqual(bh, lv.block);
    try tt.expectEqual(@as(u32, 0), lv.a);
    try tt.expect(!left(T, bh & 0xFFFF_FFFF));
    try tt.expect(left(T, bh));
    try tt.expect(!T.A.live(bh));
    try T.noReport();
}
