//! Tests of the label context of the templates the engine compiles on its own (LC1,
//! docs/BOINK_WRITES.md 3.2): a switch branch, a settled await part and a derive child (and
//! a switch in a branch) compile in the label context of their slot, so a relative read
//! label and a relative write label resolve under the scope around the slot, as they would
//! inline; a part's `/@part` root stays absolute. A write base (AW14 D2) crosses with the
//! scope: a child's relative write label joins to the base, as inline. A fake host: a function is a number, a
//! string and a table are slices of the test allocator (a table that is not dropped is a leak).

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("context test: a path the test does not use");
}

const TS = struct {
    s: []const u8 = "",
    own: bool = false,
    pub fn len(t: TS) usize {
        return t.s.len;
    }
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
/// `rc`: the references to a table the test made (null: ops the test owns).
const TTemplate = struct {
    ops: List(TOp),
    gates: List(u32) = .{},
    rc: ?*u32 = null,
    pub fn incref(t: TTemplate, n: isize) void {
        if (t.rc) |r| r.* += @intCast(n);
    }
    /// Drop one reference; the last one frees the ops.
    fn drop(t: TTemplate) void {
        const r = t.rc orelse return;
        r.* -= 1;
        if (r.* > 0) return;
        A.free(t.ops.items());
        A.destroy(r);
    }
};

/// Function numbers: text holes (each gives its own number as text).
const F_N = 1; // the root's {n}: box.n
const F_K = 2; // the root's {k}: box.k
const F_SKEY = 3; // the key of the switch (and of the inner switch)
const F_BRANCH = 4; // the branch table of the switch
const F_INNER = 5; // the branch table of the switch in the branch
const F_BK = 6; // {k} in the branch
const F_AKEY = 7; // the await's key
const F_START = 8; // the await's start
const F_RENDER = 9; // op 0 of the settled table
const F_PK = 10; // {k} in the part
const F_PV = 11; // a hole of the part value, under `/@part`
const F_CHILD = 12; // the derive's table (F_CHILD + 1: the next derive, the same value)
const F_DV = 14; // the derive child's hole of its value (no labels)
const F_DK = 15; // {k} in the derive child
const F_EB = 16; // the hole with no labels in the branch of `emptyBranchTable`
const F_EP = 17; // the hole with no labels in `emptyPartTable`
const F_EBRANCH = 18; // the branch table `emptyBranchTable`
const F_ACT = 20; // every handler's act
const F_SBRANCH = 21; // the branch table `slotBranchTable`
const F_SBK = 22; // {k} in the slot content of `slotBranchTable`
const F_SPK = 23; // {k} in the slot content of `slotPartTable`

/// The text holes called, in order.
var CALLS: std.ArrayList(u32) = .empty;
/// The pending blocks of the awaits the host saw start.
var STARTS: std.ArrayList(u32) = .empty;

fn made(ops: []const TOp) TTemplate {
    const o = A.dupe(TOp, ops) catch @panic("oom");
    const rc = A.create(u32) catch @panic("oom");
    rc.* = 1;
    return .{ .ops = .{ .elements_ptr = o.ptr, .length = o.len, .capacity_or_alloc_ptr = o.len }, .rc = rc };
}

fn on(labels: []const u8) TOp {
    return .{ .code = compile.ON, .a = .{ .s = labels }, .act = F_ACT };
}

fn hole(b: []const u8, f: u32) TOp {
    return .{ .code = compile.TEXT_OF, .b = .{ .s = b }, .text = f };
}

fn el(tag: []const u8, n: u32) TOp {
    return .{ .code = compile.EL, .n = n, .a = .{ .s = tag } };
}

/// The branch: `<b on click k>{k} {switch: <i on click n/>}</b>` (relative labels only).
fn branchTable() TTemplate {
    return made(&.{ el("b", 2), on("click k"), hole("k", F_BK), .{ .code = compile.SWITCH, .b = .{ .s = "/key" }, .text = F_SKEY, .branch = F_INNER } });
}

/// The switch in the branch: `<i on click n/>`.
fn innerTable() TTemplate {
    return made(&.{ el("i", 0), on("click n") });
}

/// The settled part: op 0 its render, then `<p on click k>{k} scope("/@part", <u>{v}</u>)</p>`.
fn partTable() TTemplate {
    return made(&.{ .{ .code = compile.TEXT_OF, .text = F_RENDER }, el("p", 2), on("click k"), hole("k", F_PK), .{ .code = compile.KEYED, .a = .{ .s = "\x01/@part" } }, el("u", 1), hole("", F_PV) });
}

/// The derive child: op 0 the next derive, then `<s on click k>{value} {k}</s>`.
fn childTable() TTemplate {
    return made(&.{ .{ .code = compile.DERIVE, .branch = F_CHILD + 1 }, el("s", 2), on("click k"), hole("", F_DV), hole("k", F_DK) });
}

/// A branch with one hole that names nothing: `<b>{""}</b>`.
fn emptyBranchTable() TTemplate {
    return made(&.{ el("b", 1), hole("", F_EB) });
}

/// A settled part with one hole that names nothing: op 0 its render, then `<p>{""}</p>`.
fn emptyPartTable() TTemplate {
    return made(&.{ .{ .code = compile.TEXT_OF, .text = F_RENDER }, el("p", 1), hole("", F_EP) });
}

/// A branch that holds P's slot content: `slot(P, <b on click k>{k}</b>)` (JF7).
fn slotBranchTable() TTemplate {
    return made(&.{ .{ .code = compile.KEYED, .a = .{ .s = "\x03P" } }, el("b", 1), on("click k"), hole("k", F_SBK) });
}

/// A settled part that holds P's slot content: op 0 its render, then `slot(P, <u on click k>{k}</u>)`.
fn slotPartTable() TTemplate {
    return made(&.{ .{ .code = compile.TEXT_OF, .text = F_RENDER }, .{ .code = compile.KEYED, .a = .{ .s = "\x03P" } }, el("u", 1), on("click k"), hole("k", F_SPK) });
}

const H = struct {
    pub const RocStr = TS;
    pub const Callable = u32;
    pub const EnvList = List(u64);
    pub const KeyList = List(TS);
    pub const BoolList = List(bool);
    pub const CallArg = struct { model: usize, env: EnvList, ev: TS, block: u32 };
    pub const PairArg = struct { old: usize, new: usize, env: EnvList, map: EnvList };
    pub const RocTemplate = TTemplate;
    pub const Op = TOp;
    pub const Model = usize;
    pub const no_model: usize = 0;
    pub const no_ev = TS{};
    pub const roc_host: u8 = 0;
    pub const gpa = A;

    pub const output = compile.Output.html;
    pub const gates = false;
    pub const sets = true;
    pub const debug = true;
    pub const dev = true;
    pub const check_default = false;
    pub const style_groups = true;
    pub const mount_writes_false = false;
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
        return .{ .s = A.dupe(u8, key) catch oom(), .own = true };
    }
    pub fn dropStr(s: TS) void {
        if (s.own) A.free(s.s);
    }
    pub fn dropKeys(_: KeyList) void {
        unused();
    }
    pub fn callErased(f: u32, out: anytype, arg: anytype) void {
        if (@TypeOf(out) == *TTemplate) {
            // A branch gets its key in `ev` (the callee owns it).
            dropStr(arg.ev);
            out.* = switch (f) {
                F_BRANCH => branchTable(),
                F_INNER => innerTable(),
                F_EBRANCH => emptyBranchTable(),
                F_SBRANCH => slotBranchTable(),
                F_CHILD => childTable(),
                // The same value: no new table.
                F_CHILD + 1 => .{ .ops = .{} },
                else => unused(),
            };
            return;
        }
        if (@TypeOf(out) != *TS) unused();
        CALLS.append(A, f) catch oom();
        var b: [8]u8 = undefined;
        out.* = rocStr(if (f == F_SKEY or f == F_AKEY) "a" else std.fmt.bufPrint(&b, "{d}", .{f}) catch unreachable);
    }
    pub fn startAwait(bh: u32, _: u32, arg: *CallArg) void {
        STARTS.append(A, bh) catch oom();
        dropStr(arg.ev);
    }
    pub fn dropTable(t: TTemplate) void {
        t.drop();
    }
    pub fn oom() noreturn {
        @panic("context test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(t: TTemplate) void {
        t.drop();
    }
    pub fn sendTemplate(_: u32, _: anytype) void {}
    pub fn clone(_: u32, _: u32, _: u32) void {}
    pub fn writeHole(_: u32, _: anytype, _: []const u8, _: bool) void {}
    pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
    pub fn on(_: u32, _: anytype, _: u32) void {}
    pub fn sub(_: u32, _: anytype, _: u32) void {}
    pub fn unsub(_: u32, _: u32) void {}
    pub fn move(_: u32, _: u32) void {}
    pub fn remove(_: u32) void {}
    pub fn onFree(_: u32) void {}
    pub fn onWriteFrom(_: u32) void {}
    pub fn gateReady() bool {
        return false;
    }
    pub fn increfBefore() void {}
    pub fn beforeModel() usize {
        return 0;
    }
    pub fn actStart(_: u32, _: anytype) u32 {
        return 0;
    }
    pub fn actEnd(_: u32) void {}
    pub fn refreshed() void {}
    pub fn checked() void {}
};

const E = Engine(H);

/// `scope("box", <div on other>{n} {k} {switch} {await: <p/>} {derive}</div>)`: the root
/// holes read box.n and box.k; handler 0 writes `other`, a path no hole reads. The keys of
/// the switches and the await read `key`, the derive `todos`.
fn viewOps() [11]TOp {
    return .{
        .{ .code = compile.KEYED, .a = .{ .s = "\x01box" } },
        el("div", 5),
        on("other /other"),
        el("p", 1),
        hole("n", F_N),
        el("p", 1),
        hole("k", F_K),
        .{ .code = compile.SWITCH, .b = .{ .s = "/key" }, .text = F_SKEY, .branch = F_BRANCH },
        .{ .code = compile.AWAIT, .b = .{ .s = "/key" }, .text = F_AKEY, .act = F_START },
        el("p", 0),
        .{ .code = compile.DERIVE, .b = .{ .s = "/todos" }, .branch = F_CHILD },
    };
}

/// The root's slot `si`: its first kid block.
fn kidOf(i: u32, si: usize) u32 {
    return E.blk(i).slots[si].kids.items[0];
}

/// The text holes a write of handler `h` of block `i` calls, as `runActs` would refresh
/// after its acts (sorted).
fn writeBy(i: u32, h: usize) []u32 {
    CALLS.clearRetainingCapacity();
    E.DEPS = E.Compiler.writeMask(E.tmpl(E.blk(i).tmpl).handlers[h].deps);
    E.writeFrom(i);
    E.refreshAll(.full);
    std.mem.sort(u32, CALLS.items, {}, std.sort.asc(u32));
    return CALLS.items;
}

fn cleanup() void {
    E.removeRoot();
    // The entries keep the tables they were compiled from.
    for (E.SWITCH.items) |e| if (e.child != NONE) e.lowered.drop();
    E.devDeinit();
    if (E.ENV_LIST.elements_ptr != null) E.ENV_LIST.decref(0);
    E.ENV_LIST = .{};
    E.ENV_OK = false;
    inline for (.{ &E.BLOCKS, &E.FREE_BLOCKS, &E.ENV, &E.STEPS, &E.STEP_BYTES, &E.SEL_OLD, &E.REPORT }) |l| {
        l.deinit(A);
        l.* = .empty;
    }
    STARTS.deinit(A);
    STARTS = .empty;
    CALLS.deinit(A);
    CALLS = .empty;
    E.Compiler.freePaths(A);
}

test "label context (LC1): a relative write and read label in a switch branch, a switch in it, a settled await part and a derive child resolve under the scope around the slot; `/@part` stays absolute" {
    defer cleanup();
    var o = viewOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expect(E.settle(STARTS.items[0], partTable()));
    const rt = E.tmpl(root);
    const box_n = rt.holes[0].deps;
    const box_k = rt.holes[1].deps;

    const branch = kidOf(0, 0);
    const inner = kidOf(branch, 0);
    const part = kidOf(0, 1);
    const child = kidOf(0, 2);
    // Each child's relative read `k` is box.k, as the root's {k}.
    try tt.expectEqual(box_k, E.tmpl(E.blk(branch).tmpl).holes[0].deps);
    try tt.expectEqual(box_k, E.tmpl(E.blk(part).tmpl).holes[0].deps);
    try tt.expectEqual(box_k, E.tmpl(E.blk(child).tmpl).holes[1].deps);
    // The part's `/@part` root wins: its hole reads `@part`, no field.
    try tt.expect(E.tmpl(E.blk(part).tmpl).holes[1].deps & (box_n | box_k) == 0);
    // The derive child's hole with no labels reads its value (DERIVE_PLACE), no field.
    try tt.expect(E.tmpl(E.blk(child).tmpl).holes[0].deps & (box_n | box_k) == 0);

    // Each child's `click k` writes box.k: it calls the root's {k} and the children's {k}, not {n}.
    const ks = [_]u32{ F_K, F_BK, F_PK, F_DK };
    try tt.expectEqualSlices(u32, &ks, writeBy(branch, 0));
    try tt.expectEqualSlices(u32, &ks, writeBy(part, 0));
    try tt.expectEqualSlices(u32, &ks, writeBy(child, 0));
    // The switch in the branch: its `click n` writes box.n, the root's {n} only.
    try tt.expectEqualSlices(u32, &.{F_N}, writeBy(inner, 0));
    // A write of a path nothing reads calls nothing.
    try tt.expectEqualSlices(u32, &.{}, writeBy(0, 0));
}

/// `scope("box w", base("k:/w.k", <div on click k>{/box.k} {/w.k} {switch} {await: <p/>} {derive}</div>))`:
/// a component's use (AW14 D2) with one bindable prop `k` (CB1). The scope (its reads) is `box w`,
/// the write base `w.k`: the relative name `k` of the children is the bind's place.
fn baseOps() [12]TOp {
    return .{
        .{ .code = compile.KEYED, .a = .{ .s = "\x01box w" } },
        .{ .code = compile.KEYED, .a = .{ .s = "\x02k:/w.k" } },
        el("div", 5),
        on("click k"),
        el("p", 1),
        hole("/box.k", F_N),
        el("p", 1),
        hole("/w.k", F_K),
        .{ .code = compile.SWITCH, .b = .{ .s = "/key" }, .text = F_SKEY, .branch = F_BRANCH },
        .{ .code = compile.AWAIT, .b = .{ .s = "/key" }, .text = F_AKEY, .act = F_START },
        el("p", 0),
        .{ .code = compile.DERIVE, .b = .{ .s = "/todos" }, .branch = F_CHILD },
    };
}

test "write base (AW14 D2): a handler's relative write label in a switch branch, a settled await part and a derive child joins to the base around the slot, not to the scope" {
    defer cleanup();
    var ops = baseOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expect(E.settle(STARTS.items[0], partTable()));
    const branch = kidOf(0, 0);
    const part = kidOf(0, 1);
    const child = kidOf(0, 2);
    // `click k` writes w.k, inline and in each child: the root's {/w.k} and the children's
    // {k} (they read `box.k w.k`, the scope), not {/box.k}.
    const ks = [_]u32{ F_K, F_BK, F_PK, F_DK };
    try tt.expectEqualSlices(u32, &ks, writeBy(0, 0));
    try tt.expectEqualSlices(u32, &ks, writeBy(branch, 0));
    try tt.expectEqualSlices(u32, &ks, writeBy(part, 0));
    try tt.expectEqualSlices(u32, &ks, writeBy(child, 0));
}

/// `scope("box w", base("k:/w.k", <div on click k><i on other /other/> {switch} {await: <p/>}</div>))`:
/// a component's use with a switch and an await whose children hold a hole that names
/// nothing. Handler 0 writes `w.k`, handler 1 `/other` (a path outside the scope).
fn baseEmptyOps() [9]TOp {
    return .{
        .{ .code = compile.KEYED, .a = .{ .s = "\x01box w" } },
        .{ .code = compile.KEYED, .a = .{ .s = "\x02k:/w.k" } },
        el("div", 3),
        on("click k"),
        el("i", 0),
        on("other /other"),
        .{ .code = compile.SWITCH, .b = .{ .s = "/key" }, .text = F_SKEY, .branch = F_EBRANCH },
        .{ .code = compile.AWAIT, .b = .{ .s = "/key" }, .text = F_AKEY, .act = F_START },
        el("p", 0),
    };
}

test "write base (LC1b): a switch branch and a settled await part under a write base are bounded: their hole with no labels reads the scope around the slot, not all" {
    defer cleanup();
    var ops = baseEmptyOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expect(E.settle(STARTS.items[0], emptyPartTable()));
    // A write of `w.k` is in the scope `box w`: it calls both holes.
    try tt.expectEqualSlices(u32, &.{ F_EB, F_EP }, writeBy(0, 0));
    // A write of `/other` is outside it: unbounded, the holes would read all and be called.
    try tt.expectEqualSlices(u32, &.{}, writeBy(0, 1));
}

/// A component's use in its parent's op list (AW14b, EM1): the parent's label table
/// `title mid`, `<main on click /title>{title} scope("mid", base("n:/mid.n", ...))</main>`, and
/// in the base the component's ops `<p on click n>{n}</p>`, whose hole is the mask `1` (bit
/// 0). `own`: the component's own label table `n` is its first op, as boink writes it;
/// else it has none (the peer's mutant M2f of AW14b step 3).
fn compOps(comptime own: bool) [if (own) 10 else 9]TOp {
    const head = [_]TOp{
        .{ .code = compile.KEYED, .n = compile.LABEL_TABLE, .a = .{ .s = "title mid" } },
        el("main", 2),
        on("click /title"),
        hole("1", F_N),
        .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "mid" } },
        .{ .code = compile.KEYED, .a = .{ .s = "\x02n:/mid.n" } },
    };
    const table = [_]TOp{.{ .code = compile.KEYED, .n = compile.LABEL_TABLE, .a = .{ .s = "n" } }};
    const comp = [_]TOp{ el("p", 1), on("click n"), hole("1", F_K) };
    return head ++ (if (own) table else [_]TOp{}) ++ comp;
}

/// Mount `ops` with the debug check on while it compiles; the report it gave.
fn mountChecked(ops: []TOp) []const u8 {
    const view: TTemplate = .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    E.CHECK = true;
    defer E.CHECK = false;
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    return E.REPORT.items;
}

test "label table (EM1): a component's masks with no table of their own read all, not the parent's names; DEBUG reports it" {
    defer cleanup();
    var ops = compOps(false);
    const report = mountChecked(&ops);
    // Its {n} reruns on any write: the parent's `/title` and the component's `n` (`/mid.n`).
    // Read against the parent's table, bit 0 would be `title` under the base, `/mid.n.title`,
    // which neither handler writes: {n} would stay stale.
    try tt.expectEqualSlices(u32, &.{ F_N, F_K }, writeBy(0, 0));
    try tt.expectEqualSlices(u32, &.{F_K}, writeBy(0, 1));
    // The check is off while the handlers run: the report is still the compile's.
    try tt.expect(std.mem.startsWith(u8, report, "broken promise: label table: 1 mask(s) with no label table around them on the op list: they read all"));
}

test "label table (EM1): a component's own table after its write base names its masks: no report" {
    defer cleanup();
    var ops = compOps(true);
    try tt.expectEqualStrings("", mountChecked(&ops));
    try tt.expectEqualSlices(u32, &.{F_N}, writeBy(0, 0));
    try tt.expectEqualSlices(u32, &.{F_K}, writeBy(0, 1));
}

/// Card's tree under two frames (JF7): the app's use of P (`scope("name p", base("/p", ...))`),
/// P's use of Mid with content (`base("md" id P)`) and Mid's use of Card with content
/// (`base("c" id Mid)`); in it `<div on other /other>{/p.k} {/p.md.k} {switch} {await: <p/>}</div>`.
/// The switch branch and the settled part hold P's content.
fn slotOps() [13]TOp {
    return .{
        .{ .code = compile.KEYED, .a = .{ .s = "\x01name p" } },
        .{ .code = compile.KEYED, .a = .{ .s = "\x02/p" } },
        .{ .code = compile.KEYED, .a = .{ .s = "\x02md\x00P" } },
        .{ .code = compile.KEYED, .a = .{ .s = "\x02c\x00Mid" } },
        el("div", 4),
        on("other /other"),
        el("p", 1),
        hole("/p.k", F_N),
        el("p", 1),
        hole("/p.md.k", F_K),
        .{ .code = compile.SWITCH, .b = .{ .s = "/key" }, .text = F_SKEY, .branch = F_SBRANCH },
        .{ .code = compile.AWAIT, .b = .{ .s = "/key" }, .text = F_AKEY, .act = F_START },
        el("p", 0),
    };
}

test "slot content (JF7): P's content in a switch branch and a settled await part of Card, under the frames of P and Mid, reads and writes P's state after the run-time compile" {
    defer cleanup();
    var ops = slotOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expect(E.settle(STARTS.items[0], slotPartTable()));
    const branch = kidOf(0, 0);
    const part = kidOf(0, 1);
    // `click k` in the content writes `p.k`: the root's {/p.k} and the content's {k}, not
    // {/p.md.k}. Without the frames in the context the content is opaque: it writes all.
    const ks = [_]u32{ F_N, F_SBK, F_SPK };
    try tt.expectEqualSlices(u32, &ks, writeBy(branch, 0));
    try tt.expectEqualSlices(u32, &ks, writeBy(part, 0));
    // A write outside the content's reads calls nothing.
    try tt.expectEqualSlices(u32, &.{}, writeBy(0, 0));
}
