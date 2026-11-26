//! Tests of op DERIVE (16, `n` 1) in the shared engine (step K1, docs/BOINK_CONSOLIDATE.md
//! 11.2): the table of a derive, the readers that take their function from it, the place
//! that joins the write, the drop of a table on replace and on block free, and the
//! "derived" line of the check host. The child form (`n` 0, step K2): the child compiled
//! from the first table, its holes calling the current table, the remount on a new shape.
//! A fake host: a function is a number, a string and a table are slices of the test
//! allocator (so a table that is not dropped is a leak).

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("derive test: a path the test does not use");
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
    pub fn incref(t: TTemplate, amount: isize) void {
        if (t.rc) |r| r.* += @intCast(amount);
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

/// Function numbers. A derive function is F_DERIVE + 1 + the value it holds (F_DERIVE:
/// none yet); a reader is F_READ + the value it holds (op 1 the count text, op 2 the flag).
const F_TITLE = 1;
const F_DERIVE = 1000;
const F_READ = 2000;
const F_FLAG = 3000;
/// A derive of the child form: F_CHILD + 1 + the value it holds (F_CHILD: none yet).
const F_CHILD = 4000;

/// The last text function called.
var CALLED: u32 = 0;
/// Node handles cloned (a mount of a child clones its template).
var CLONES: u32 = 0;

/// The model: the derived value is LEFT (a function of the todos), the title is TITLE.
var LEFT: u32 = 2;
var TITLE: []const u8 = "t0";
/// Derive calls, and tables made (each one allocation of the test allocator).
var DERIVES: u32 = 0;
var TABLES: u32 = 0;
/// The last text written at each node handle.
var SHOWN: [64][]const u8 = @splat("");
var BUF: [64][16]u8 = undefined;

/// The engine's allocations, counted (the "no allocation" check).
var ALLOCS: u32 = 0;
const counting = std.mem.Allocator{ .ptr = undefined, .vtable = &.{
    .alloc = cAlloc,
    .resize = cResize,
    .remap = cRemap,
    .free = cFree,
} };
fn cAlloc(_: *anyopaque, len: usize, al: std.mem.Alignment, ra: usize) ?[*]u8 {
    ALLOCS += 1;
    return A.rawAlloc(len, al, ra);
}
fn cResize(_: *anyopaque, m: []u8, al: std.mem.Alignment, n: usize, ra: usize) bool {
    return A.rawResize(m, al, n, ra);
}
fn cRemap(_: *anyopaque, m: []u8, al: std.mem.Alignment, n: usize, ra: usize) ?[*]u8 {
    ALLOCS += 1;
    return A.rawRemap(m, al, n, ra);
}
fn cFree(_: *anyopaque, m: []u8, al: std.mem.Alignment, ra: usize) void {
    A.rawFree(m, al, ra);
}

/// The table of a derive that holds `held` (F_DERIVE: none) as of LEFT: [] for the same value.
fn table(held: u32) TTemplate {
    DERIVES += 1;
    if (held != F_DERIVE and held - F_DERIVE - 1 == LEFT) return .{ .ops = .{} };
    TABLES += 1;
    const ops = A.alloc(TOp, 3) catch @panic("oom");
    ops[0] = .{ .code = compile.DERIVE, .n = 1, .branch = F_DERIVE + 1 + LEFT };
    ops[1] = .{ .code = compile.TEXT_OF, .text = F_READ + LEFT };
    ops[2] = .{ .code = compile.TEXT_OF, .text = F_FLAG + LEFT };
    return made(ops);
}

fn made(ops: []TOp) TTemplate {
    const rc = A.create(u32) catch @panic("oom");
    rc.* = 1;
    return .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len }, .rc = rc };
}

/// The static text of the child form: a new text is a new shape.
var LABEL: []const u8 = "left";

/// The table of a derive of the child form that holds `held` (F_CHILD: none), as of LEFT:
/// [] for the same value, else op 0 the next derive and the child
/// `<p>{"left N"}{LABEL}{show N > 2: <b>{flag}</b>}</p>`.
fn childTable(held: u32) TTemplate {
    DERIVES += 1;
    if (held != F_CHILD and held - F_CHILD - 1 == LEFT) return .{ .ops = .{} };
    TABLES += 1;
    const ops = A.alloc(TOp, 7) catch @panic("oom");
    ops[0] = .{ .code = compile.DERIVE, .branch = F_CHILD + 1 + LEFT };
    ops[1] = .{ .code = compile.EL, .n = 3, .a = .{ .s = "p" } };
    ops[2] = .{ .code = compile.TEXT_OF, .text = F_READ + LEFT };
    ops[3] = .{ .code = compile.TEXT, .a = .{ .s = LABEL } };
    ops[4] = .{ .code = compile.SHOW, .text = F_FLAG + LEFT };
    ops[5] = .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } };
    ops[6] = .{ .code = compile.TEXT_OF, .text = F_READ + LEFT };
    return made(ops);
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
    pub const gpa = counting;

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
    pub fn dropKeys(_: KeyList) void {
        unused();
    }
    pub fn callErased(f: u32, out: anytype, _: anytype) void {
        if (@TypeOf(out) == *TTemplate) {
            if (f >= F_CHILD) {
                out.* = childTable(f);
                return;
            }
            if (f < F_DERIVE or f >= F_READ) unused();
            out.* = table(f);
        } else if (@TypeOf(out) == *TS) {
            var b: [16]u8 = undefined;
            CALLED = f;
            out.* = rocStr(if (f == F_TITLE) TITLE else if (f >= F_FLAG) (if (f - F_FLAG > 2) "y" else "") else std.fmt.bufPrint(&b, "left {d}", .{f - F_READ}) catch unreachable);
        } else unused();
    }
    pub fn dropTable(t: TTemplate) void {
        t.drop();
    }
    pub fn oom() noreturn {
        @panic("derive test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(t: TTemplate) void {
        t.drop();
    }
    pub fn sendTemplate(_: u32, _: anytype) void {}
    pub fn clone(_: u32, _: u32, _: u32) void {
        CLONES += 1;
    }
    pub fn writeHole(handle: u32, _: anytype, value: []const u8, _: bool) void {
        const n = @min(value.len, 16);
        @memcpy(BUF[handle][0..n], value[0..n]);
        SHOWN[handle] = BUF[handle][0..n];
    }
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

/// <div [handlers "add" (writes todos) and "name" (writes title)]> {derive: place `left`, reads `reads`}
///   <p>{reader 1: "left N", reads left}</p> <i>{title, reads title}</i>
///   {show reader 2 (N > 2): <b>more</b>} </div>
fn viewOps(reads: []const u8) [11]TOp {
    return .{
        .{ .code = compile.EL, .n = 4, .a = .{ .s = "div" } },
        .{ .code = compile.ON, .a = .{ .s = "add todos" } },
        .{ .code = compile.ON, .a = .{ .s = "name title" } },
        .{ .code = compile.DERIVE, .n = 1, .a = .{ .s = "left" }, .b = .{ .s = reads }, .branch = F_DERIVE },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT_OF, .n = 256 + 1, .b = .{ .s = "left" } },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "title" }, .text = F_TITLE },
        .{ .code = compile.SHOW, .n = 256 + 2, .b = .{ .s = "left" } },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } },
        .{ .code = compile.TEXT, .a = .{ .s = "more" } },
    };
}

/// Run handler `n` of the root (0 "add", 1 "name") as `runActs` would after its acts.
fn write(root: u32, n: u32) void {
    E.DEPS = E.Compiler.writeMask(E.tmpl(root).handlers[n].deps);
    E.writeFrom(0);
    E.refreshAll(.full);
}

fn handleOf(root: u32, hole: usize) u32 {
    return E.blk(0).base + E.tmpl(root).holes[hole].ref;
}

fn reset() void {
    LEFT = 2;
    TITLE = "t0";
    LABEL = "left";
    DERIVES = 0;
    TABLES = 0;
    E.REPORT.clearRetainingCapacity();
}

fn cleanup() void {
    E.removeRoot();
    // The entries of the derive children keep a reference to the table they compiled from.
    for (E.SWITCH.items) |e| if (e.child != NONE) e.lowered.drop();
    E.devDeinit();
    E.ENV_OK = false;
    E.BLOCKS.deinit(counting);
    E.BLOCKS = .empty;
    E.FREE_BLOCKS.deinit(counting);
    E.FREE_BLOCKS = .empty;
    E.ENV.deinit(counting);
    E.ENV = .empty;
    E.STEPS.deinit(counting);
    E.STEPS = .empty;
    E.STEP_BYTES.deinit(counting);
    E.STEP_BYTES = .empty;
    E.SEL_OLD.deinit(counting);
    E.SEL_OLD = .empty;
    E.REPORT.deinit(counting);
    E.REPORT = .empty;
}

test "op DERIVE: the table at mount; an equal value calls no reader and allocates nothing; a changed value wakes only its readers; the tables go on free (K1)" {
    reset();
    defer cleanup();
    // No check after each refresh here: it calls the derive again.
    E.CHECK = false;
    defer E.CHECK = true;
    var o = viewOps("todos");
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 1), E.tmpl(root).nderives);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expectEqual(@as(u32, 1), DERIVES);
    try tt.expectEqualStrings("left 2", SHOWN[handleOf(root, 0)]);
    try tt.expectEqualStrings("t0", SHOWN[handleOf(root, 1)]);
    try tt.expectEqual(@as(usize, 0), E.blk(0).slots[1].kids.items.len);

    // "add" writes todos, but the value stays 2: one derive call, no hole call, no allocation.
    E.STAT_CALLS = 0;
    ALLOCS = 0;
    write(root, 0);
    try tt.expectEqual(@as(u32, 2), DERIVES);
    try tt.expectEqual(@as(u32, 1), TABLES);
    try tt.expectEqual(@as(u32, 0), E.STAT_CALLS);
    try tt.expectEqual(@as(u32, 0), ALLOCS);

    // "add" again, and the value is 3: a new table; its two readers wake, the title hole does not.
    LEFT = 3;
    write(root, 0);
    try tt.expectEqual(@as(u32, 3), DERIVES);
    try tt.expectEqual(@as(u32, 2), TABLES);
    try tt.expectEqual(@as(u32, 2), E.STAT_CALLS);
    try tt.expectEqualStrings("left 3", SHOWN[handleOf(root, 0)]);
    try tt.expectEqual(@as(usize, 1), E.blk(0).slots[1].kids.items.len);

    // "name" writes title: no derive call (its read set is todos), only the title hole.
    TITLE = "t1";
    write(root, 1);
    try tt.expectEqual(@as(u32, 3), DERIVES);
    try tt.expectEqual(@as(u32, 1), E.STAT_CALLS);
    try tt.expectEqualStrings("t1", SHOWN[handleOf(root, 1)]);
    // The old table was dropped on replace; the last one goes with the block (the test
    // allocator reports a leak otherwise).
}

test "op DERIVE: the check host says \"derived\" when a derive's read set misses a write that changed it (K1)" {
    reset();
    defer cleanup();
    var o = viewOps("filter");
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    LEFT = 4;
    write(root, 0);
    try tt.expectEqualStrings("left 2", SHOWN[handleOf(root, 0)]);
    try tt.expect(std.mem.startsWith(u8, E.REPORT.items, "broken promise: derived: after the "));
}

/// <div [handlers "add" (writes todos) and "name" (writes title)]>
///   {scope todos: {derive, child form}} <i>{title, reads title}</i> </div>
fn childOps() [7]TOp {
    return .{
        .{ .code = compile.EL, .n = 2, .a = .{ .s = "div" } },
        .{ .code = compile.ON, .a = .{ .s = "add todos" } },
        .{ .code = compile.ON, .a = .{ .s = "name title" } },
        .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "todos" } },
        .{ .code = compile.DERIVE, .branch = F_CHILD },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "title" }, .text = F_TITLE },
    };
}

/// The handle of the text node of hole `hole` of the child of the root's derive.
fn childHandle(hole: usize) u32 {
    const kid = E.blk(0).slots[0].kids.items[0];
    return E.blk(kid).base + E.tmpl(E.blk(kid).tmpl).holes[hole].ref;
}

test "op DERIVE, child form: compiled once from the first table; an equal value calls no hole of the child; a new value with the same shape keeps its nodes and calls the new table; a new shape mounts it again (K2)" {
    reset();
    defer cleanup();
    E.CHECK = false;
    defer E.CHECK = true;
    var o = childOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.tmpl(root).nderives);
    CLONES = 0;
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    // The root and the child (the show is hidden: 2 is not over 2).
    try tt.expectEqual(@as(u32, 2), CLONES);
    try tt.expectEqual(@as(u32, 1), DERIVES);
    try tt.expectEqualStrings("left 2", SHOWN[childHandle(0)]);
    const kid0 = E.blk(0).slots[0].kids.items[0];
    const ct0 = E.blk(kid0).tmpl;
    const compiles = E.STAT_COMPILES;

    // "add" writes todos; the value stays 2: one derive call, no hole call, no allocation.
    E.STAT_CALLS = 0;
    ALLOCS = 0;
    write(root, 0);
    try tt.expectEqual(@as(u32, 2), DERIVES);
    try tt.expectEqual(@as(u32, 0), E.STAT_CALLS);
    try tt.expectEqual(@as(u32, 0), ALLOCS);

    // "name" writes title: no derive call (its read set is the scope, todos), only the title hole.
    TITLE = "t1";
    write(root, 1);
    try tt.expectEqual(@as(u32, 2), DERIVES);
    try tt.expectEqual(@as(u32, 1), E.STAT_CALLS);

    // The value is 3, the same shape: the same child block and template, no compile; its
    // hole calls the function of the new table, and the show mounts its part.
    LEFT = 3;
    CLONES = 0;
    write(root, 0);
    try tt.expectEqual(@as(u32, 3), DERIVES);
    try tt.expectEqual(kid0, E.blk(0).slots[0].kids.items[0]);
    try tt.expectEqual(compiles, E.STAT_COMPILES);
    try tt.expectEqualStrings("left 3", SHOWN[childHandle(0)]);
    try tt.expectEqual(@as(u32, 1), CLONES);
    const part = E.blk(E.blk(0).slots[0].kids.items[0]).slots[0].kids.items[0];
    try tt.expectEqualStrings("left 3", SHOWN[E.blk(part).base + E.tmpl(E.blk(part).tmpl).holes[0].ref]);

    // Back to 2, then 4: the template compiled from the first table serves each.
    LEFT = 4;
    write(root, 0);
    try tt.expectEqualStrings("left 4", SHOWN[childHandle(0)]);
    try tt.expectEqual(F_READ + 4, CALLED);
    try tt.expectEqual(compiles, E.STAT_COMPILES);

    // A new static text is a new shape: the child is compiled and mounted again.
    LABEL = "to do";
    LEFT = 5;
    CLONES = 0;
    write(root, 0);
    try tt.expectEqual(compiles + 1, E.STAT_COMPILES);
    try tt.expect(ct0 != E.blk(E.blk(0).slots[0].kids.items[0]).tmpl);
    try tt.expectEqualStrings("left 5", SHOWN[childHandle(0)]);
    try tt.expectEqual(@as(u32, 2), CLONES);
    // The tables dropped on replace, the last ones with the block and the entries (the test
    // allocator reports a leak otherwise).
}

test "op DERIVE, child form: the check host says \"derived\" when the derive's read set misses a write that changed it (K2)" {
    reset();
    defer cleanup();
    var o = childOps();
    o[3].a = .{ .s = "filter" };
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    LEFT = 4;
    write(root, 0);
    try tt.expectEqualStrings("left 2", SHOWN[childHandle(0)]);
    try tt.expect(std.mem.startsWith(u8, E.REPORT.items, "broken promise: derived: after the "));
}
