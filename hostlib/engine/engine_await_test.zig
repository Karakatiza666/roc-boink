//! Tests of op AWAIT (17) in the shared engine (step AW2, docs/BOINK_TASK_WRITES.md 4.3): the
//! pending part and the start of its task at mount, a key change that frees the pending
//! block (the host cancels the task it owns) and starts a new task, the settle that swaps
//! the settled part in, the settle of a block that is not a live pending block (dropped,
//! reported), a settle that calls no hole outside the part, a settled part with a nested
//! await, a settle in an `each` item, and the render law of a page with settled parts
//! (`lawPage`, op 0 of each table), the cache of settled parts by shape (AW2c), and the
//! delayed await (RT14: the timer edges of `delay={ms}`, on a virtual clock). A fake
//! host: a function is a number, a string and a table are slices of the test allocator (a
//! table that is not dropped is a leak).

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("await test: a path the test does not use");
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
        TABLES -= 1;
    }
};

/// Function numbers.
const F_TITLE = 1;
/// The key of the await: KEY, then the env (the item index) in an `each`.
const F_KEY = 2;
/// The start box of the await.
const F_START = 3;
/// The flag of the `show` around the await.
const F_SHOW = 4;
/// The keys of the `each` around the await.
const F_ITEMS = 5;
/// Op 0 of a settled table (its render closure) holding value v: F_RENDER + v.
const F_RENDER = 100;
/// The hole of a settled part holding value v: F_VAL + v ("v<v>/<env>").
const F_VAL = 200;
/// The key and start of a nested await in a settled part.
const F_NKEY = 300;
const F_NSTART = 301;
/// The `count` hole of a settled part (AW5): "c<COUNT>".
const F_COUNT = 400;

/// The model: the title, the key, the items of the `each`, the flag of the `show`.
var TITLE: []const u8 = "t0";
var KEY: []const u8 = "a";
var ITEMS: []const []const u8 = &.{};
var SHOWN_PART = true;
var COUNT: u32 = 0;
/// The functions called, in order (text holes only).
var CALLS: std.ArrayList(u32) = .empty;
/// Live tables (each one allocation of the test allocator).
var TABLES: u32 = 0;

/// The delay of the await in ms (0: the key has no delay, RT14).
var DELAY_MS: u32 = 0;
/// The virtual clock (ms) and the timers of delayed awaits (`H.delayTimer`).
var NOW: u64 = 0;
var TIMERS: std.ArrayList(struct { bh: u64, at: u64 }) = .empty;

/// A start the host saw: the pending block's handle, the key, the start box.
const Start = struct { bh: u64, key: []u8, f: u32 };
var STARTS: std.ArrayList(Start) = .empty;
/// Block handles the engine freed: a task owned by one of them is canceled.
var FREED: std.ArrayList(u64) = .empty;
/// The last text written at each node handle.
var SHOWN: [256][]const u8 = @splat("");
var BUF: [256][32]u8 = undefined;

fn envText(env: List(u64), buf: []u8) []const u8 {
    var w: usize = 0;
    for (env.items()) |x| {
        const s = std.fmt.bufPrint(buf[w..], "/{d}", .{x}) catch unreachable;
        w += s.len;
    }
    return buf[0..w];
}

const H = struct {
    pub const RocStr = TS;
    pub const Callable = u32;
    pub const EnvList = List(u64);
    pub const KeyList = List(TS);
    pub const BoolList = List(bool);
    pub const CallArg = struct { model: usize, env: EnvList, ev: TS, block: u64 };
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
    pub const check_default = true;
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
    pub fn dropKeys(ks: KeyList) void {
        for (ks.items()) |k| dropStr(k);
        A.free(ks.items());
    }
    pub fn callErased(f: u32, out: anytype, arg: anytype) void {
        if (@TypeOf(out) == *KeyList) {
            if (f != F_ITEMS) unused();
            const ks = A.alloc(TS, ITEMS.len) catch oom();
            for (ITEMS, ks) |k, *o| o.* = rocStr(k);
            out.* = .{ .elements_ptr = ks.ptr, .length = ks.len, .capacity_or_alloc_ptr = ks.len };
            return;
        }
        if (@TypeOf(out) != *TS) unused();
        CALLS.append(A, f) catch oom();
        var b: [64]u8 = undefined;
        var e: [32]u8 = undefined;
        const env = envText(arg.env, &e);
        out.* = rocStr(switch (f) {
            F_TITLE => TITLE,
            F_KEY => if (DELAY_MS > 0)
                std.fmt.bufPrint(&b, "\x04{d}\x04{s}{s}", .{ DELAY_MS, KEY, env }) catch unreachable
            else
                std.fmt.bufPrint(&b, "{s}{s}", .{ KEY, env }) catch unreachable,
            F_SHOW => if (SHOWN_PART) "y" else "",
            F_NKEY => "n",
            F_COUNT => std.fmt.bufPrint(&b, "c{d}", .{COUNT}) catch unreachable,
            else => if (f >= F_VAL) std.fmt.bufPrint(&b, "v{d}{s}", .{ f - F_VAL, env }) catch unreachable else if (f >= F_RENDER)
                // The law render of the part: as its live DOM, with a nested await marked.
                std.fmt.bufPrint(&b, "<b>v{d}{s}</b>{s}", .{ f - F_RENDER, env, if (f - F_RENDER == NESTED_V) "\x02<u>...</u>\x03" else "" }) catch unreachable
            else
                unused(),
        });
    }
    /// The start of an await: the host keeps it; the pending block owns its task.
    pub fn startAwait(bh: u64, f: u32, arg: *CallArg) void {
        STARTS.append(A, .{ .bh = bh, .key = A.dupe(u8, arg.ev.s) catch oom(), .f = f }) catch oom();
        dropStr(arg.ev);
    }
    pub fn dropTable(t: TTemplate) void {
        t.drop();
    }
    /// The timer of a delayed await (RT14): `advance` calls `delayFire` when it is due.
    pub fn delayTimer(bh: u64, ms: u32) void {
        TIMERS.append(A, .{ .bh = bh, .at = NOW + ms }) catch oom();
    }
    pub fn oom() noreturn {
        @panic("await test: out of memory");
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
    pub fn writeHole(handle: u32, _: anytype, value: []const u8, _: bool) void {
        const n = @min(value.len, 32);
        @memcpy(BUF[handle][0..n], value[0..n]);
        SHOWN[handle] = BUF[handle][0..n];
    }
    pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
    pub fn on(_: u32, _: anytype, _: u32) void {}
    pub fn sub(_: u32, _: anytype, _: u32) void {}
    pub fn unsub(_: u32, _: u32) void {}
    pub fn move(_: u32, _: u32) void {}
    pub fn remove(_: u32) void {}
    pub fn onFree(i: u32) void {
        FREED.append(A, E.handleOf(i)) catch oom();
    }
    pub fn onWriteFrom(_: u64) void {}
    pub fn gateReady() bool {
        return false;
    }
    pub fn increfBefore() void {}
    pub fn beforeModel() usize {
        return 0;
    }
    pub fn actStart(_: u64, _: anytype) u32 {
        return 0;
    }
    pub fn actEnd(_: u32) void {}
    pub fn refreshed() void {}
    pub fn checked() void {}
};

const E = Engine(H);

/// The value whose settled part holds a nested await.
var NESTED_V: u32 = NONE;
/// A static text before the hole of a settled part (another shape for each text), or none.
var LABEL: []const u8 = "";

/// The table of the part settled with value `v`: op 0 its render closure, then
/// `<b>{v}</b>` (`<b>{LABEL}{v}</b>` with a LABEL), and for NESTED_V an await `<u>...</u>`
/// after it (in a `<span>`).
fn settledTable(v: u32) TTemplate {
    const nested = v == NESTED_V;
    const ops = A.alloc(TOp, if (nested) 7 else if (LABEL.len > 0) 4 else 3) catch @panic("oom");
    ops[0] = .{ .code = compile.TEXT_OF, .text = F_RENDER + v };
    if (LABEL.len > 0 and !nested) {
        ops[1] = .{ .code = compile.EL, .n = 2, .a = .{ .s = "b" } };
        ops[2] = .{ .code = compile.TEXT, .a = .{ .s = LABEL } };
        ops[3] = .{ .code = compile.TEXT_OF, .text = F_VAL + v };
    } else if (nested) {
        ops[1] = .{ .code = compile.EL, .n = 2, .a = .{ .s = "span" } };
        ops[2] = .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } };
        ops[3] = .{ .code = compile.TEXT_OF, .text = F_VAL + v };
        ops[4] = .{ .code = compile.AWAIT, .text = F_NKEY, .act = F_NSTART };
        ops[5] = .{ .code = compile.EL, .n = 1, .a = .{ .s = "u" } };
        ops[6] = .{ .code = compile.TEXT, .a = .{ .s = "..." } };
    } else {
        ops[1] = .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } };
        ops[2] = .{ .code = compile.TEXT_OF, .text = F_VAL + v };
    }
    const rc = A.create(u32) catch @panic("oom");
    rc.* = 1;
    TABLES += 1;
    return .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len }, .rc = rc };
}

/// <div [handler "set" writes key]> <i>{title}</i> {show F_SHOW: {await key: <p>Loading</p>}} </div>
/// The title hole reads `title`, the key `key`, the show flag `shown`.
fn viewOps() [8]TOp {
    return .{
        .{ .code = compile.EL, .n = 2, .a = .{ .s = "div" } },
        .{ .code = compile.ON, .a = .{ .s = "set key shown" } },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "title" }, .text = F_TITLE },
        .{ .code = compile.SHOW, .b = .{ .s = "shown" }, .text = F_SHOW },
        .{ .code = compile.AWAIT, .b = .{ .s = "key" }, .text = F_KEY, .act = F_START },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT, .a = .{ .s = "Loading" } },
    };
}

/// <ul> {each F_ITEMS: <li>{await key: <i>...</i>}</li>} </ul>
fn itemOps() [6]TOp {
    return .{
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "ul" } },
        .{ .code = compile.EACH, .keys = F_ITEMS },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
        .{ .code = compile.AWAIT, .text = F_KEY, .act = F_START },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
        .{ .code = compile.TEXT, .a = .{ .s = "..." } },
    };
}

/// A write of the handler "set" of the root (it writes key and shown), as `runActs` would
/// refresh after its acts.
fn write(root: u32) void {
    E.DEPS = E.Compiler.writeMask(E.tmpl(root).handlers[0].deps);
    E.writeFrom(0);
    E.refreshAll(.full);
}

/// The block of the await's part in the root (in the show).
fn awaitKid() u32 {
    const part = E.blk(0).slots[0].kids.items[0];
    return E.blk(part).slots[0].kids.items[0];
}

fn freed(bh: u64) bool {
    return std.mem.indexOfScalar(u64, FREED.items, bh) != null;
}

/// The host's side of a task's end: a task whose owner was freed was canceled, and a
/// canceled task settles nothing. The others settle with value `v`.
fn endTask(n: usize, v: u32) ?bool {
    if (freed(STARTS.items[n].bh)) return null;
    return E.settle(STARTS.items[n].bh, settledTable(v));
}

fn reset() void {
    TITLE = "t0";
    KEY = "a";
    SHOWN_PART = true;
    NESTED_V = NONE;
    LABEL = "";
    ITEMS = &.{};
    COUNT = 0;
    DELAY_MS = 0;
    NOW = 0;
    E.REPORT.clearRetainingCapacity();
}

fn cleanup() void {
    E.removeRoot();
    // The entries of the settled parts keep the table they were compiled from.
    for (E.SWITCH.items) |e| if (e.child != NONE) e.lowered.drop();
    E.devDeinit();
    if (E.ENV_LIST.elements_ptr != null) E.ENV_LIST.decref(0);
    E.ENV_LIST = .{};
    E.ENV_OK = false;
    inline for (.{ &E.BLOCKS, &E.FREE_BLOCKS, &E.ENV, &E.STEPS, &E.STEP_BYTES, &E.SEL_OLD, &E.REPORT }) |l| {
        l.deinit(A);
        l.* = .empty;
    }
    for (STARTS.items) |s| A.free(s.key);
    STARTS.deinit(A);
    STARTS = .empty;
    FREED.deinit(A);
    FREED = .empty;
    CALLS.deinit(A);
    CALLS = .empty;
    TIMERS.deinit(A);
    TIMERS = .empty;
}

fn mountView(o: []TOp) u32 {
    const view: TTemplate = .{ .ops = .{ .elements_ptr = o.ptr, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    return root;
}

test "op AWAIT: a key that changes 3 times gives 2 cancels and 1 settle; the settle calls only the part's holes (AW2)" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountView(&o);
    // The pending part is mounted and its task started with the key, owned by the pending block.
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expectEqualStrings("a", STARTS.items[0].key);
    try tt.expectEqual(E.handleOf(awaitKid()), STARTS.items[0].bh);
    try tt.expectEqual(@as(u32, F_START), STARTS.items[0].f);

    // The key changes to "b", then "c": each change frees the pending block (its task is
    // canceled) and starts a new task with the new key.
    KEY = "b";
    write(root);
    KEY = "c";
    write(root);
    try tt.expectEqual(@as(usize, 3), STARTS.items.len);
    try tt.expectEqualStrings("b", STARTS.items[1].key);
    try tt.expectEqualStrings("c", STARTS.items[2].key);
    var cancels: u32 = 0;
    for (STARTS.items) |s| cancels += @intFromBool(freed(s.bh));
    try tt.expectEqual(@as(u32, 2), cancels);
    // A write that does not change the key starts nothing.
    write(root);
    try tt.expectEqual(@as(usize, 3), STARTS.items.len);

    // The tasks end: the two canceled ones settle nothing, the third one settles.
    var settles: u32 = 0;
    E.STAT_CALLS = 0;
    CALLS.clearRetainingCapacity();
    for (0..3) |n| {
        if (endTask(n, @intCast(n))) |ok| settles += @intFromBool(ok);
    }
    try tt.expectEqual(@as(u32, 1), settles);
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
    // No hole outside the part was called at the settle: only the part's own hole.
    try tt.expectEqual(@as(u32, 1), E.STAT_CALLS);
    try tt.expectEqualSlices(u32, &.{F_VAL + 2}, CALLS.items);
    const kid = awaitKid();
    try tt.expectEqualStrings("v2", SHOWN[E.blk(kid).base + E.tmpl(E.blk(kid).tmpl).holes[0].ref]);
    // The pending block went with the settle (its task ends there, R7).
    try tt.expect(freed(STARTS.items[2].bh));

    // The settled part refreshes as any part: a new key frees it and shows the pending part again.
    KEY = "d";
    write(root);
    try tt.expectEqual(@as(usize, 4), STARTS.items.len);
    try tt.expectEqual(E.tmpl(E.blk(0).tmpl).slots.len, 1);
    try tt.expectEqual(E.blk(awaitKid()).tmpl, E.tmpl(E.blk(E.blk(0).slots[0].kids.items[0]).tmpl).slots[0].child);
}

test "op AWAIT: no settle after a block free; a stale settle is dropped and the check host reports it (AW2)" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountView(&o);
    const live0 = TABLES;
    // The `show` hides the await: its pending block goes, so its task is canceled.
    SHOWN_PART = false;
    write(root);
    try tt.expect(freed(STARTS.items[0].bh));
    try tt.expectEqual(@as(?bool, null), endTask(0, 7));
    try tt.expectEqual(live0, TABLES);
    // A host whose cancel does not work lets the task end: the engine drops its table and
    // says so (the only other guard; the render law cannot see a stale settle).
    try tt.expect(!E.settle(STARTS.items[0].bh, settledTable(7)));
    try tt.expectEqual(live0, TABLES);
    try tt.expect(std.mem.startsWith(u8, E.REPORT.items, "broken promise: await: a settle reached a block that is not the pending part"));
    E.REPORT.clearRetainingCapacity();

    // Shown again: a new pending block and task. The old task's settle reaches a live
    // block that is not that await's pending block: dropped, reported.
    SHOWN_PART = true;
    write(root);
    try tt.expectEqual(@as(usize, 2), STARTS.items.len);
    try tt.expect(!E.settle(E.handleOf(0), settledTable(8)));
    try tt.expect(std.mem.indexOf(u8, E.REPORT.items, "await: a settle reached") != null);
    E.REPORT.clearRetainingCapacity();
    // A settled part is not a pending part: a second settle of the same task is dropped.
    try tt.expectEqual(@as(?bool, true), endTask(1, 9));
    try tt.expect(!E.settle(STARTS.items[1].bh, settledTable(10)));
    try tt.expectEqual(live0 + 1, TABLES);
}

test "op AWAIT: a settled part with a nested await starts its task; the render law takes each settled part from its op 0 (AW2)" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountView(&o);
    _ = root;
    NESTED_V = 4;
    try tt.expectEqual(@as(?bool, true), endTask(0, 4));
    // The nested await's pending part is mounted and its task started, owned by its block.
    try tt.expectEqual(@as(usize, 2), STARTS.items.len);
    try tt.expectEqualStrings("n", STARTS.items[1].key);
    try tt.expectEqual(@as(u32, F_NSTART), STARTS.items[1].f);

    // The static render in law mode shows each await's pending part between bytes 2 and 3.
    const static = "<div><i>t0</i>\x02<p>Loading</p>\x03</div>";
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(A);
    E.lawPage(static, &out);
    try tt.expectEqualStrings("<div><i>t0</i><b>v4</b><u>...</u></div>", out.items);

    // The nested await settles too: its part comes from its own op 0.
    try tt.expectEqual(@as(?bool, true), endTask(1, 5));
    out.clearRetainingCapacity();
    E.lawPage(static, &out);
    try tt.expectEqualStrings("<div><i>t0</i><b>v4</b><b>v5</b></div>", out.items);
}

test "op AWAIT: an await in each item starts with the item's env; a settle in an item reads its env (AW2)" {
    reset();
    defer cleanup();
    ITEMS = &.{ "x", "y" };
    var o = itemOps();
    _ = mountView(&o);
    try tt.expectEqual(@as(usize, 2), STARTS.items.len);
    try tt.expectEqualStrings("a/0", STARTS.items[0].key);
    try tt.expectEqualStrings("a/1", STARTS.items[1].key);
    try tt.expectEqual(@as(?bool, true), endTask(1, 3));
    const item = E.blk(0).slots[0].kids.items[1];
    const kid = E.blk(item).slots[0].kids.items[0];
    try tt.expectEqualStrings("v3/1", SHOWN[E.blk(kid).base + E.tmpl(E.blk(kid).tmpl).holes[0].ref]);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(A);
    E.lawPage("<ul><li>\x02<i>...</i>\x03</li><li>\x02<i>...</i>\x03</li></ul>", &out);
    try tt.expectEqualStrings("<ul><li><i>...</i></li><li><b>v3/1</b></li></ul>", out.items);
}

/// The text of the first hole of the await's part in the root.
fn partText() []const u8 {
    const kid = awaitKid();
    return SHOWN[E.blk(kid).base + E.tmpl(E.blk(kid).tmpl).holes[0].ref];
}

/// A new key for the await in the root: its part goes, a new task starts.
fn rekey(root: u32, key: []const u8) void {
    KEY = key;
    write(root);
}

test "op AWAIT: a settled part of the same shape compiles 0 times, one of a new shape once; each block calls its own table (AW2c)" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountView(&o);
    const live0 = TABLES;
    const c0 = E.STAT_COMPILES;
    try tt.expectEqual(@as(?bool, true), endTask(0, 1));
    try tt.expectEqual(c0 + 1, E.STAT_COMPILES);
    try tt.expectEqualStrings("v1", partText());
    const t1 = E.blk(awaitKid()).tmpl;

    // A new key frees the settled part, which drops its table; the entry keeps its own
    // reference to the table it was compiled from (no stale ops after the block's free).
    rekey(root, "b");
    try tt.expectEqual(live0 + 1, TABLES);
    try tt.expectEqual(@as(u32, 1), E.N_UNUSED);
    // The same shape with another value: no compile, the entry's template, the holes call
    // the new table (v2, not the v1 of the table the entry was compiled from).
    E.STAT_CALLS = 0;
    CALLS.clearRetainingCapacity();
    try tt.expectEqual(@as(?bool, true), endTask(1, 2));
    try tt.expectEqual(c0 + 1, E.STAT_COMPILES);
    try tt.expectEqual(t1, E.blk(awaitKid()).tmpl);
    try tt.expectEqualStrings("v2", partText());
    try tt.expectEqualSlices(u32, &.{F_VAL + 2}, CALLS.items);
    try tt.expectEqual(live0 + 2, TABLES);
    // The render law takes the part from op 0 of its block's table.
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(A);
    E.lawPage("<div><i>t0</i>\x02<p>Loading</p>\x03</div>", &out);
    try tt.expectEqualStrings("<div><i>t0</i><b>v2</b></div>", out.items);
    // A write refreshes the part from its own table.
    CALLS.clearRetainingCapacity();
    write(root);
    try tt.expect(std.mem.indexOfScalar(u32, CALLS.items, F_VAL + 2) != null);
    try tt.expect(std.mem.indexOfScalar(u32, CALLS.items, F_VAL + 1) == null);
    try tt.expectEqualStrings("v2", partText());

    // A new shape (a nested await) compiles once and mounts its own template.
    rekey(root, "c");
    NESTED_V = 3;
    try tt.expectEqual(@as(?bool, true), endTask(2, 3));
    try tt.expectEqual(c0 + 2, E.STAT_COMPILES);
    try tt.expect(E.blk(awaitKid()).tmpl != t1);
    try tt.expectEqual(@as(usize, 4), STARTS.items.len);
    try tt.expectEqualStrings("n", STARTS.items[3].key);
    // A part with a nested await keeps functions of its table (`keepsShape`): the same
    // shape again compiles again, with its own nested await.
    rekey(root, "c2");
    try tt.expectEqual(@as(?bool, true), endTask(4, 3));
    try tt.expectEqual(c0 + 3, E.STAT_COMPILES);
    try tt.expectEqual(@as(usize, 6), STARTS.items.len);
    NESTED_V = NONE;

    // The same codes with another static text are another shape; the same text again is not.
    rekey(root, "d");
    LABEL = "x";
    try tt.expectEqual(@as(?bool, true), endTask(6, 5));
    try tt.expectEqual(c0 + 4, E.STAT_COMPILES);
    rekey(root, "e");
    LABEL = "y";
    try tt.expectEqual(@as(?bool, true), endTask(7, 6));
    try tt.expectEqual(c0 + 5, E.STAT_COMPILES);
    rekey(root, "f");
    LABEL = "x";
    try tt.expectEqual(@as(?bool, true), endTask(8, 7));
    try tt.expectEqual(c0 + 5, E.STAT_COMPILES);
    try tt.expectEqualStrings("v7", partText());

    // Hidden and shown again (every block of the await freed): the plain shape compiles 0 times.
    SHOWN_PART = false;
    write(root);
    SHOWN_PART = true;
    write(root);
    LABEL = "";
    try tt.expectEqual(@as(?bool, true), endTask(9, 8));
    try tt.expectEqual(c0 + 5, E.STAT_COMPILES);
    try tt.expectEqual(t1, E.blk(awaitKid()).tmpl);
    try tt.expectEqualStrings("v8", partText());
    try tt.expectEqualStrings("", E.REPORT.items);
}

test "op AWAIT: settled parts of one shape in two items share one entry, each with its own table (AW2c)" {
    reset();
    defer cleanup();
    ITEMS = &.{ "x", "y" };
    var o = itemOps();
    _ = mountView(&o);
    const c0 = E.STAT_COMPILES;
    try tt.expectEqual(@as(?bool, true), endTask(0, 3));
    try tt.expectEqual(@as(?bool, true), endTask(1, 4));
    try tt.expectEqual(c0 + 1, E.STAT_COMPILES);
    var kids: [2]u32 = undefined;
    for (&kids, 0..) |*k, n| k.* = E.blk(E.blk(0).slots[0].kids.items[n]).slots[0].kids.items[0];
    try tt.expectEqual(E.blk(kids[0]).tmpl, E.blk(kids[1]).tmpl);
    const ref = E.tmpl(E.blk(kids[0]).tmpl).holes[0].ref;
    try tt.expectEqualStrings("v3/0", SHOWN[E.blk(kids[0]).base + ref]);
    try tt.expectEqualStrings("v4/1", SHOWN[E.blk(kids[1]).base + ref]);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(A);
    E.lawPage("<ul><li>\x02<i>...</i>\x03</li><li>\x02<i>...</i>\x03</li></ul>", &out);
    try tt.expectEqualStrings("<ul><li><b>v3/0</b></li><li><b>v4/1</b></li></ul>", out.items);
}

/// The `@part` scope of a settled part (AW5): the label of the part root. "" for the mutant.
var PART_SCOPE: []const u8 = "\x01/@part";

/// The table of a part as boink writes it in AW5: op 0 its render closure, then
/// `scope("/@part", <p>a {v} n={scope("/count", count)} z</p>)`: a hole of the part value
/// (no own scope: it reads only `@part`) and a hole of `count` in its own scope, each between
/// static texts.
fn scopedTable(v: u32) TTemplate {
    const ops = A.alloc(TOp, 9) catch @panic("oom");
    ops[0] = .{ .code = compile.TEXT_OF, .text = F_RENDER + v };
    ops[1] = .{ .code = compile.KEYED, .a = .{ .s = PART_SCOPE } };
    ops[2] = .{ .code = compile.EL, .n = 5, .a = .{ .s = "p" } };
    ops[3] = .{ .code = compile.TEXT, .a = .{ .s = "a " } };
    ops[4] = .{ .code = compile.TEXT_OF, .text = F_VAL + v };
    ops[5] = .{ .code = compile.TEXT, .a = .{ .s = " n=" } };
    ops[6] = .{ .code = compile.KEYED, .a = .{ .s = "\x01/count" } };
    ops[7] = .{ .code = compile.TEXT_OF, .text = F_COUNT };
    ops[8] = .{ .code = compile.TEXT, .a = .{ .s = " z" } };
    const rc = A.create(u32) catch @panic("oom");
    rc.* = 1;
    TABLES += 1;
    return .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len }, .rc = rc };
}

/// <div [set: key shown] [inc: count] [other: other] [all]> {await key: <p>Loading</p>} </div>
fn scopedViewOps() [8]TOp {
    return .{
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
        .{ .code = compile.ON, .a = .{ .s = "set key shown" } },
        .{ .code = compile.ON, .a = .{ .s = "inc count" } },
        .{ .code = compile.ON, .a = .{ .s = "other other" } },
        .{ .code = compile.ON, .a = .{ .s = "all" } },
        .{ .code = compile.AWAIT, .b = .{ .s = "key" }, .text = F_KEY, .act = F_START },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT, .a = .{ .s = "Loading" } },
    };
}

/// A write of handler `k` of the root, as `runActs` would refresh after its acts; the text
/// hole calls of the refresh (the debug check, which calls every hole, is off).
fn writeBy(root: u32, k: usize) []const u32 {
    CALLS.clearRetainingCapacity();
    E.CHECK = false;
    defer E.CHECK = H.check_default;
    E.DEPS = E.Compiler.writeMask(E.tmpl(root).handlers[k].deps);
    E.writeFrom(0);
    E.refreshAll(.full);
    return CALLS.items;
}

test "op AWAIT: label scopes in a settled part (AW5): `@part` and `/count` around text holes between static texts" {
    reset();
    defer cleanup();
    var o = scopedViewOps();
    const root = mountView(&o);
    try tt.expectEqual(@as(?bool, true), E.settle(STARTS.items[0].bh, scopedTable(3)));
    const kid = E.blk(0).slots[0].kids.items[0];
    const t = E.tmpl(E.blk(kid).tmpl);
    // The HTML tree: the scopes make no node; the static texts stay apart, one anchor per hole.
    try tt.expectEqualStrings("<p>a <!----> n=<!----> z</p>", t.html);
    try tt.expectEqual(@as(usize, 2), t.holes.len);
    try tt.expect(t.holes[0].ref != t.holes[1].ref);
    try tt.expectEqualStrings("v3", SHOWN[E.blk(kid).base + t.holes[0].ref]);
    try tt.expectEqualStrings("c0", SHOWN[E.blk(kid).base + t.holes[1].ref]);
    // A write of a field the part does not read calls none of its holes.
    try tt.expectEqualSlices(u32, &.{}, writeBy(root, 2));
    // A write of `count` calls only the `count` hole.
    COUNT = 1;
    try tt.expectEqualSlices(u32, &.{F_COUNT}, writeBy(root, 1));
    try tt.expectEqualStrings("c1", SHOWN[E.blk(kid).base + t.holes[1].ref]);
    try tt.expectEqualStrings("v3", SHOWN[E.blk(kid).base + t.holes[0].ref]);
    // A write of all calls every hole: the key, and both holes of the part.
    COUNT = 2;
    const all = writeBy(root, 3);
    try tt.expectEqual(@as(usize, 3), all.len);
    try tt.expect(std.mem.indexOfScalar(u32, all, F_COUNT) != null and std.mem.indexOfScalar(u32, all, F_VAL + 3) != null and std.mem.indexOfScalar(u32, all, F_KEY) != null);
    try tt.expectEqualStrings("c2", SHOWN[E.blk(kid).base + t.holes[1].ref]);
}

// ---------------------------------------------------------------------------
// The delayed await (RT14, `delay={ms}`): the key hole gives DELAY_MARK, the delay, DELAY_MARK,
// the key. The host's timers run on a virtual clock (`advance`).
// ---------------------------------------------------------------------------

/// The clock moves `ms`: the due timers fire in time order (`E.delayFire`). The fires that
/// changed the view.
fn advance(ms: u64) u32 {
    NOW += ms;
    var fired: u32 = 0;
    while (true) {
        var next: ?usize = null;
        for (TIMERS.items, 0..) |t, n| if (t.at <= NOW and (next == null or t.at < TIMERS.items[next.?].at)) {
            next = n;
        };
        const n = next orelse return fired;
        const t = TIMERS.orderedRemove(n);
        fired += @intFromBool(E.delayFire(t.bh));
    }
}

/// The part of the await in the root (in the show), or null when it shows nothing.
fn shownPart() ?u32 {
    const part = E.blk(0).slots[0].kids.items[0];
    const kids = E.blk(part).slots[0].kids.items;
    return if (kids.len > 0) kids[0] else null;
}

/// The await shows its pending part.
fn showsPending() bool {
    const kid = shownPart() orelse return false;
    const part = E.blk(0).slots[0].kids.items[0];
    return E.blk(kid).tmpl == E.tmpl(E.blk(part).tmpl).slots[0].child;
}

/// The await shows the part settled with value `v`.
fn showsValue(v: []const u8) bool {
    const kid = shownPart() orelse return false;
    if (E.blk(kid).kind != .settled) return false;
    return std.mem.eql(u8, v, SHOWN[E.blk(kid).base + E.tmpl(E.blk(kid).tmpl).holes[0].ref]);
}

/// A delayed view at the start (`o`, the test's op list) that hydrates a server render: the
/// hosts set EPOCH 1 (and the web host HYDRATE) before the root mounts.
fn mountDelayed(ms: u32, o: []TOp) u32 {
    DELAY_MS = ms;
    E.EPOCH = 1;
    E.HYDRATE = true;
    defer E.HYDRATE = false;
    return mountView(o);
}

test "delay (RT14): a hydration shows the pending part at once; a settle before the delay swaps the part in and no pending part mounts" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountDelayed(150, &o);
    // The hydration (as the server page shows it): the pending part, no timer.
    try tt.expect(showsPending());
    try tt.expectEqual(@as(usize, 0), TIMERS.items.len);
    try tt.expectEqualStrings("a", STARTS.items[0].key);
    try tt.expectEqual(@as(?bool, true), endTask(0, 1));
    try tt.expect(showsValue("v1"));

    // A restart: the old part stays, the new task's block is dormant (out of the slot).
    KEY = "b";
    write(root);
    try tt.expectEqual(@as(usize, 2), STARTS.items.len);
    try tt.expectEqualStrings("b", STARTS.items[1].key);
    try tt.expect(showsValue("v1"));
    try tt.expectEqual(@as(usize, 1), TIMERS.items.len);
    // The old part refreshes as any part while the task runs.
    try tt.expectEqual(@as(u32, 0), advance(149));
    try tt.expect(showsValue("v1"));
    // The settle at 149 ms: the part swaps in, the pending part never mounted.
    try tt.expectEqual(@as(?bool, true), endTask(1, 2));
    try tt.expect(showsValue("v2"));
    try tt.expect(freed(STARTS.items[1].bh));
    // The timer of the block that went does nothing.
    try tt.expectEqual(@as(u32, 0), advance(10));
    try tt.expect(showsValue("v2"));
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
}

test "delay (RT14): a settle just after the delay waits until the pending part showed `ms`" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountDelayed(150, &o);
    try tt.expectEqual(@as(?bool, true), endTask(0, 1));
    KEY = "b";
    write(root);
    // At 150 ms the pending part replaces the old part, and the minimum starts.
    try tt.expectEqual(@as(u32, 0), advance(149));
    try tt.expect(showsValue("v1"));
    try tt.expectEqual(@as(u32, 1), advance(1));
    try tt.expect(showsPending());
    // It is the task's own block, filled in: the task's owner did not change.
    try tt.expectEqual(E.handleOf(shownPart().?), STARTS.items[1].bh);
    // The settle at 151 ms waits for the end of the minimum (300 ms).
    try tt.expectEqual(@as(u32, 0), advance(1));
    try tt.expectEqual(@as(?bool, true), endTask(1, 2));
    try tt.expect(showsPending());
    try tt.expectEqual(@as(u32, 0), advance(148));
    try tt.expect(showsPending());
    try tt.expectEqual(@as(u32, 1), advance(1));
    try tt.expect(showsValue("v2"));
    // A settle after the minimum swaps the part in at once.
    KEY = "c";
    write(root);
    _ = advance(150);
    try tt.expect(showsPending());
    _ = advance(150);
    try tt.expect(showsPending());
    try tt.expectEqual(@as(?bool, true), endTask(2, 3));
    try tt.expect(showsValue("v3"));
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
}

test "delay (RT14): a restart keeps the part that shows; a new key and a hidden await cancel the dormant task" {
    reset();
    defer cleanup();
    var o = viewOps();
    const root = mountDelayed(150, &o);
    try tt.expectEqual(@as(?bool, true), endTask(0, 1));
    // Two restarts in the delay: the first dormant block goes (its task is canceled), the old part stays.
    KEY = "b";
    write(root);
    _ = advance(50);
    KEY = "c";
    write(root);
    try tt.expect(freed(STARTS.items[1].bh));
    try tt.expect(showsValue("v1"));
    try tt.expectEqual(@as(?bool, null), endTask(1, 9));
    // The first timer (at 150 ms) is the canceled block's: nothing changes.
    try tt.expectEqual(@as(u32, 0), advance(100));
    try tt.expect(showsValue("v1"));
    // The second start's own delay ends at 200 ms.
    try tt.expectEqual(@as(u32, 1), advance(50));
    try tt.expect(showsPending());
    // A restart while the pending part shows keeps it until the new delay ends.
    KEY = "d";
    write(root);
    try tt.expect(freed(STARTS.items[2].bh) or showsPending());
    try tt.expect(showsPending());
    _ = advance(150);
    try tt.expect(showsPending());
    try tt.expectEqual(E.handleOf(shownPart().?), STARTS.items[3].bh);
    // Hidden: the await and its task go; its timers do nothing.
    KEY = "e";
    write(root);
    const dormant = STARTS.items[4].bh;
    SHOWN_PART = false;
    write(root);
    try tt.expect(freed(dormant));
    try tt.expectEqual(@as(?bool, null), endTask(4, 9));
    try tt.expectEqual(@as(u32, 0), advance(400));
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
}

test "delay (RT14): a first mount that does not hydrate shows nothing in the delay; a settle in it swaps the part in, else the pending part shows at the delay" {
    reset();
    defer cleanup();
    DELAY_MS = 150;
    E.EPOCH = 1;
    var o = viewOps();
    const root = mountView(&o);
    // Nothing shows; the task runs from its dormant block, and the timer waits.
    try tt.expect(shownPart() == null);
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expectEqual(@as(usize, 1), TIMERS.items.len);
    try tt.expectEqual(@as(u32, 0), advance(100));
    try tt.expectEqual(@as(?bool, true), endTask(0, 1));
    try tt.expect(showsValue("v1"));
    try tt.expectEqual(@as(u32, 0), advance(100));
    try tt.expect(showsValue("v1"));
    _ = root;
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
}

test "delay (RT14): a first mount that does not hydrate shows the pending part at the delay when no settle came" {
    reset();
    defer cleanup();
    DELAY_MS = 150;
    E.EPOCH = 1;
    var o = viewOps();
    _ = mountView(&o);
    try tt.expectEqual(@as(u32, 0), advance(149));
    try tt.expect(shownPart() == null);
    try tt.expectEqual(@as(u32, 1), advance(1));
    try tt.expect(showsPending());
    try tt.expectEqual(E.handleOf(shownPart().?), STARTS.items[0].bh);
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
}

test "delay (RT14): an await mounted by a refresh shows nothing in the delay; the render law skips its span" {
    reset();
    defer cleanup();
    DELAY_MS = 150;
    SHOWN_PART = false;
    E.EPOCH = 1;
    var o = viewOps();
    const root = mountView(&o);
    SHOWN_PART = true;
    write(root);
    try tt.expectEqual(@as(usize, 1), STARTS.items.len);
    try tt.expect(shownPart() == null);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(A);
    E.lawPage("<div><i>t0</i>\x02<p>Loading</p>\x03</div>", &out);
    try tt.expectEqualStrings("<div><i>t0</i></div>", out.items);
    _ = advance(150);
    try tt.expect(showsPending());
    out.clearRetainingCapacity();
    E.lawPage("<div><i>t0</i>\x02<p>Loading</p>\x03</div>", &out);
    try tt.expectEqualStrings("<div><i>t0</i><p>Loading</p></div>", out.items);
    // A delay of 0 (a hole read at the start) is an await without delay.
    DELAY_MS = 0;
    KEY = "b";
    write(root);
    try tt.expect(showsPending());
    try tt.expectEqual(E.handleOf(shownPart().?), STARTS.items[1].bh);
    try tt.expectEqual(@as(usize, 0), E.REPORT.items.len);
}
