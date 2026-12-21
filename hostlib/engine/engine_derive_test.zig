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
    pub const CallArg = struct { model: usize, env: EnvList, ev: TS, block: u64 };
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

/// The reader mark (`compile.READER_SHIFT`) of reader `j` of derive `d`, `level` blocks with
/// derives up.
fn mark(level: u32, d: u32, j: u32) u32 {
    return (level << 12 | (d + 1) << 8 | j) << compile.READER_SHIFT;
}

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
        .{ .code = compile.TEXT_OF, .n = mark(0, 0, 1), .b = .{ .s = "left" } },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "title" }, .text = F_TITLE },
        .{ .code = compile.SHOW, .n = mark(0, 0, 2), .b = .{ .s = "left" } },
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

/// RV12 (docs/RENDER_VALUE_DESIGN.md 6.1): `anchorPlaces` gives the anchor handle, the pointer and
/// the length of the place (`a` of op 16, child form) of each value slot of the live blocks.
/// The view: a derive with a place, a derive with no place, and a reader derive (`n` 1, whose
/// `a` is a write set, not a place).
fn placeOps(place: []const u8) [7]TOp {
    return .{
        .{ .code = compile.EL, .n = 5, .a = .{ .s = "div" } },
        .{ .code = compile.DERIVE, .n = 1, .a = .{ .s = "left" }, .b = .{ .s = "left" }, .branch = F_DERIVE },
        .{ .code = compile.DERIVE, .a = .{ .s = place }, .branch = F_CHILD },
        .{ .code = compile.DERIVE, .branch = F_CHILD },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT_OF, .n = mark(0, 0, 1), .b = .{ .s = "left" } },
        .{ .code = compile.TEXT, .a = .{ .s = "x" } },
    };
}

test "anchorPlaces: the place of a value slot, by its anchor; none for an empty place or a reader derive; none after the block is freed (RV12)" {
    reset();
    defer cleanup();
    E.CHECK = false;
    defer E.CHECK = true;
    var o = placeOps("Page.boink:14:21");
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    var out: std.ArrayList(usize) = .empty;
    defer out.deinit(A);
    E.anchorPlaces(&out);
    // The slots: 0 the reader derive, 1 the value with a place, 2 the value with none.
    try tt.expectEqual(@as(usize, 3), out.items.len);
    try tt.expectEqual(E.blk(0).base + E.tmpl(root).slots[1].ref, @as(u32, @intCast(out.items[0])));
    const got = @as([*]const u8, @ptrFromInt(out.items[1]))[0..out.items[2]];
    try tt.expectEqualStrings("Page.boink:14:21", got);

    // The block freed: no place of it.
    E.removeRoot();
    out.clearRetainingCapacity();
    E.anchorPlaces(&out);
    try tt.expectEqual(@as(usize, 0), out.items.len);
}

test "anchorPlaces: two value slots each have their own anchor and place (RV12)" {
    reset();
    defer cleanup();
    E.CHECK = false;
    defer E.CHECK = true;
    // Two value slots with different places.
    var o = placeOps("Outer.boink:1:1");
    o[3].a = .{ .s = "Inner.boink:2:2" };
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    var out: std.ArrayList(usize) = .empty;
    defer out.deinit(A);
    E.anchorPlaces(&out);
    try tt.expectEqual(@as(usize, 6), out.items.len);
    // Each anchor has its own place, in slot order.
    try tt.expectEqual(E.blk(0).base + E.tmpl(root).slots[1].ref, @as(u32, @intCast(out.items[0])));
    try tt.expectEqual(E.blk(0).base + E.tmpl(root).slots[2].ref, @as(u32, @intCast(out.items[3])));
    try tt.expectEqualStrings("Outer.boink:1:1", @as([*]const u8, @ptrFromInt(out.items[1]))[0..out.items[2]]);
    try tt.expectEqualStrings("Inner.boink:2:2", @as([*]const u8, @ptrFromInt(out.items[4]))[0..out.items[5]]);
    try tt.expect(out.items[0] != out.items[3]);
}

// RV3b (docs/RENDER_VALUE_DESIGN.md D7): `valueTables` gives the op list of the table that each
// derive of the child form holds (its key and its view), with or without a place, then the table
// of each switch entry of such a derive; nothing of a reader derive.
test "valueTables: the tables of each child derive and of its entries; none of a reader derive (RV3b)" {
    reset();
    defer cleanup();
    E.CHECK = false;
    defer E.CHECK = true;
    var o = placeOps("Page.boink:14:21");
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    var out: std.ArrayList(usize) = .empty;
    defer out.deinit(A);
    E.valueTables(&out);
    // The slots: 0 the reader derive, 1 the value with a place, 2 the value with none.
    var want: [2]usize = undefined;
    for (&want, [_]usize{ 1, 2 }) |*w, k| w.* = @intFromPtr(std.mem.bytesToValue(TTemplate, E.blk(0).slots[k].key.items[0..@sizeOf(TTemplate)]).ops.items().ptr);
    try tt.expectEqualSlices(usize, &want, out.items[0..2]);
    // The entries: one for each child, from the table its derive holds; none of the reader derive.
    try tt.expectEqualSlices(usize, &want, out.items[2..]);

    // The blocks freed: no table in a state; an entry kept for a later mount still holds its table.
    E.removeRoot();
    out.clearRetainingCapacity();
    E.valueTables(&out);
    for (out.items) |p| try tt.expect(p == want[0] or p == want[1]);
}

// ---------------------------------------------------------------------------
// IT2 (.tmp/design/v005/it.md 3.2): the reader marks in the high half of `n`, on any op kind
// (T8), beside the op's own flags in the low half (T9). The view has the shape boink gives an
// iterated `{#each}` in the item of another: a derive for each list (DERIVE_NEW: no cut-off),
// the inner derive a reader of the outer one, and every function that reads an item a reader.
// The own function of each marked op is G_BAD: a call of it fails the test.
// ---------------------------------------------------------------------------

/// A group of the model: its key and its items (an outer item that holds an inner list).
const Group = struct { key: []const u8, items: []const []const u8 };

/// The model: GROUPS (the path `groups`) and SEL (`sel`).
var GROUPS: []const Group = &.{};
var SEL: []const u8 = "s0";
/// The outer lists and the inner lists that the tables hold: a reader function is a number,
/// which names the list of its table by its place here.
var OUTER: std.ArrayList([]const Group) = .empty;
var INNER: std.ArrayList([]const []const u8) = .empty;
/// Calls of the outer derive (its own function) and of the inner derive (its reader).
var OUT_CALLS: u32 = 0;
var IN_CALLS: u32 = 0;
/// Calls of the start box of the await.
var STARTS2: u32 = 0;

const G_BAD = 1;
const G_SEL = 2;
const G_OUT = 3;
const G_EMPTY = 4;
const G_BRANCH = 5;
const G_START = 6;
/// The readers of an outer table (+ the place of its list in OUTER): the keys, the inner
/// derive, the key of the item, the flag (more than one inner item), the switch key, the
/// await key.
const G_OKEYS = 10_000;
const G_OIN = 11_000;
const G_ONAME = 12_000;
const G_OFLAG = 13_000;
const G_OSW = 14_000;
const G_OAW = 15_000;
/// The readers of an inner table (+ the place of its list in INNER): the keys, the item.
const G_IKEYS = 20_000;
const G_IITEM = 21_000;

fn envAt(env: List(u64), k: usize) usize {
    const e = env.items();
    if (k >= e.len) @panic("derive test: no env entry");
    return @intCast(e[k]);
}

fn table2(ops: []const TOp) TTemplate {
    return made(A.dupe(TOp, ops) catch @panic("oom"));
}

/// The outer table of the list GROUPS: op 0 is no next derive (DERIVE_NEW: it gives `[]`),
/// then the readers.
fn outerTable() TTemplate {
    OUT_CALLS += 1;
    const s: u32 = @intCast(OUTER.items.len);
    OUTER.append(A, GROUPS) catch @panic("oom");
    return table2(&.{
        .{ .code = compile.DERIVE, .branch = G_EMPTY },
        .{ .code = compile.EACH, .keys = G_OKEYS + s },
        .{ .code = compile.DERIVE, .branch = G_OIN + s },
        .{ .code = compile.TEXT_OF, .text = G_ONAME + s },
        .{ .code = compile.TEXT_OF, .text = G_OFLAG + s },
        .{ .code = compile.TEXT_OF, .text = G_OSW + s },
        .{ .code = compile.TEXT_OF, .text = G_OAW + s },
    });
}

/// The inner table of the item at place `at` of outer list `s`.
fn innerTable(s: u32, at: usize) TTemplate {
    IN_CALLS += 1;
    const t: u32 = @intCast(INNER.items.len);
    INNER.append(A, OUTER.items[s][at].items) catch @panic("oom");
    return table2(&.{
        .{ .code = compile.DERIVE, .branch = G_EMPTY },
        .{ .code = compile.EACH, .keys = G_IKEYS + t },
        .{ .code = compile.TEXT_OF, .text = G_IITEM + t },
    });
}

/// The branch of the switch (`n` 1: compiled one time): <em>sw</em>.
var BRANCH_OPS = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "em" } },
    .{ .code = compile.TEXT, .a = .{ .s = "sw" } },
};

const H2 = struct {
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
    fn keysOf(names: []const []const u8) KeyList {
        const ks = A.alloc(TS, names.len) catch oom();
        for (names, ks) |k, *o| o.* = rocStr(k);
        return .{ .elements_ptr = ks.ptr, .length = ks.len, .capacity_or_alloc_ptr = ks.len };
    }
    pub fn callErased(f: u32, out: anytype, arg: anytype) void {
        const T = @TypeOf(out);
        if (f == G_BAD) @panic("derive test: a marked op called its own function, not its reader");
        if (T == *KeyList) {
            if (f >= G_IKEYS and f < G_IITEM) {
                out.* = keysOf(INNER.items[f - G_IKEYS]);
            } else if (f >= G_OKEYS and f < G_OIN) {
                const gs = OUTER.items[f - G_OKEYS];
                var names: [8][]const u8 = undefined;
                for (gs, 0..) |g, k| names[k] = g.key;
                out.* = keysOf(names[0..gs.len]);
            } else unused();
        } else if (T == *TTemplate) {
            if (f == G_BRANCH) dropStr(arg.ev);
            out.* = switch (f) {
                G_OUT => outerTable(),
                G_EMPTY => .{ .ops = .{} },
                G_BRANCH => .{ .ops = .{ .elements_ptr = &BRANCH_OPS, .length = BRANCH_OPS.len, .capacity_or_alloc_ptr = BRANCH_OPS.len } },
                else => if (f >= G_OIN and f < G_ONAME) innerTable(f - G_OIN, envAt(arg.env, 0)) else unused(),
            };
        } else if (T == *TS) {
            var b: [32]u8 = undefined;
            out.* = rocStr(if (f == G_SEL)
                SEL
            else if (f >= G_IITEM and f < G_IITEM + 1000)
                INNER.items[f - G_IITEM][envAt(arg.env, 1)]
            else if (f >= G_ONAME and f < G_OFLAG)
                OUTER.items[f - G_ONAME][envAt(arg.env, 0)].key
            else if (f >= G_OFLAG and f < G_OSW)
                (if (OUTER.items[f - G_OFLAG][envAt(arg.env, 0)].items.len > 1) "y" else "")
            else if (f >= G_OSW and f < G_OAW)
                OUTER.items[f - G_OSW][envAt(arg.env, 0)].key
            else if (f >= G_OAW and f < G_OAW + 1000)
                std.fmt.bufPrint(&b, "k{s}", .{OUTER.items[f - G_OAW][envAt(arg.env, 0)].key}) catch unreachable
            else
                unused());
        } else {
            // The start box of the await.
            if (f != G_START) unused();
            STARTS2 += 1;
            dropStr(arg.ev);
        }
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
    pub fn clone(_: u32, _: u32, _: u32) void {}
    pub fn writeHole(_: u32, _: anytype, _: []const u8, _: bool) void {}
    pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
    pub fn on(_: u32, _: anytype, _: u32) void {}
    pub fn sub(_: u32, _: anytype, _: u32) void {}
    pub fn unsub(_: u32, _: u32) void {}
    pub fn move(_: u32, _: u32) void {}
    pub fn remove(_: u32) void {}
    pub fn onFree(_: u32) void {}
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

const E2 = Engine(H2);

/// The place of a derive of IT2: a path that no hole reads.
const IT_PLACE = "/\x02";

/// <div [handlers "add" (writes groups) and "pick" (writes sel)]>
///   {derive 0: the groups (DERIVE_NEW)}
///   {each_with (`n` 1, its items watch `sel`), keys reader 1 of derive 0:
///     <li> {derive 0 of the item: reader 2 of the outer derive, level 1 (past its own block)}
///          {outer key: reader 3, level 1} {sel}
///          {each, keys reader 1 of the inner derive: <i>{item: reader 2}{outer key: reader 3, level 1}</i>}
///          {show, flag reader 4, level 1: <b>many</b>}
///          {switch `n` 1 (once), key reader 5, level 1: <em>sw</em>}
///          {await, key reader 6, level 1: <u>...</u>} </li>}
/// </div>
fn itOps() [20]TOp {
    const new = 1 | compile.DERIVE_NEW;
    return .{
        .{ .code = compile.EL, .n = 2, .a = .{ .s = "div" } },
        .{ .code = compile.ON, .a = .{ .s = "add groups" } },
        .{ .code = compile.ON, .a = .{ .s = "pick sel" } },
        .{ .code = compile.DERIVE, .n = new, .a = .{ .s = IT_PLACE }, .b = .{ .s = "groups" }, .branch = G_OUT },
        .{ .code = compile.EACH_SEL, .n = 1 | mark(0, 0, 1), .b = .{ .s = "groups sel" }, .text = G_BAD, .keys = G_BAD },
        .{ .code = compile.EL, .n = 7, .a = .{ .s = "li" } },
        .{ .code = compile.DERIVE, .n = new | mark(1, 0, 2), .a = .{ .s = IT_PLACE }, .b = .{ .s = "groups" }, .branch = G_BAD },
        .{ .code = compile.TEXT_OF, .n = mark(1, 0, 3), .b = .{ .s = "groups" }, .text = G_BAD },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "sel" }, .text = G_SEL },
        .{ .code = compile.EACH, .n = mark(0, 0, 1), .b = .{ .s = "groups" }, .keys = G_BAD },
        .{ .code = compile.EL, .n = 2, .a = .{ .s = "i" } },
        .{ .code = compile.TEXT_OF, .n = mark(0, 0, 2), .b = .{ .s = "groups" }, .text = G_BAD },
        .{ .code = compile.TEXT_OF, .n = mark(1, 0, 3), .b = .{ .s = "groups" }, .text = G_BAD },
        .{ .code = compile.SHOW, .n = mark(1, 0, 4), .b = .{ .s = "groups" }, .text = G_BAD },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } },
        .{ .code = compile.TEXT, .a = .{ .s = "many" } },
        .{ .code = compile.SWITCH, .n = 1 | mark(1, 0, 5), .b = .{ .s = "groups" }, .text = G_BAD, .branch = G_BRANCH },
        .{ .code = compile.AWAIT, .n = mark(1, 0, 6), .b = .{ .s = "groups" }, .text = G_BAD, .act = G_START },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "u" } },
        .{ .code = compile.TEXT, .a = .{ .s = "..." } },
    };
}

/// Run handler `n` of the root (0 "add", 1 "pick") as `runActs` would after its acts.
fn write2(root: u32, n: u32) void {
    E2.DEPS = E2.Compiler.writeMask(E2.tmpl(root).handlers[n].deps);
    E2.writeFrom(0);
    E2.refreshAll(.full);
}

/// The text of hole `hole` of block `b`.
fn cell(b: u32, hole: usize) []const u8 {
    return E2.blk(b).cells[hole].text.items;
}

fn kids2(b: u32, slot: usize) []const u32 {
    return E2.blk(b).slots[slot].kids.items;
}

fn cleanup2() void {
    E2.removeRoot();
    E2.devDeinit();
    E2.ENV_OK = false;
    E2.BLOCKS.deinit(A);
    E2.BLOCKS = .empty;
    E2.FREE_BLOCKS.deinit(A);
    E2.FREE_BLOCKS = .empty;
    E2.ENV.deinit(A);
    E2.ENV = .empty;
    E2.STEPS.deinit(A);
    E2.STEPS = .empty;
    E2.STEP_BYTES.deinit(A);
    E2.STEP_BYTES = .empty;
    E2.SEL_OLD.deinit(A);
    E2.SEL_OLD = .empty;
    E2.REPORT.deinit(A);
    E2.REPORT = .empty;
    OUTER.deinit(A);
    OUTER = .empty;
    INNER.deinit(A);
    INNER = .empty;
}

/// Item `li` of the outer list: its key, its inner items (each with the outer key), its show.
fn expectItem(li: u32, key: []const u8, items: []const []const u8, many: bool) !void {
    try tt.expectEqualStrings(key, cell(li, 0));
    try tt.expectEqualStrings(SEL, cell(li, 1));
    const inner = kids2(li, 1);
    try tt.expectEqual(items.len, inner.len);
    for (inner, items) |b, it| {
        try tt.expectEqualStrings(it, cell(b, 0));
        try tt.expectEqualStrings(key, cell(b, 1));
    }
    try tt.expectEqual(@as(usize, if (many) 1 else 0), kids2(li, 2).len);
    // The switch key and the await key are in the slot states.
    try tt.expectEqualStrings(key, E2.blk(li).slots[3].key.items);
    try tt.expect(std.mem.endsWith(u8, E2.blk(li).slots[4].key.items, key));
}

test "IT2 marks (T9): the low half of `n` keeps each op's own flags beside a reader mark" {
    defer cleanup2();
    var o = itOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E2.addTemplates(view);
    const rs = E2.tmpl(root).slots;
    // The root: its derive (`n` 1 + DERIVE_NEW) and the each_with (`n` 1 and a mark).
    try tt.expectEqual(@as(u32, 1), E2.tmpl(root).nderives);
    try tt.expectEqual(compile.DERIVE, rs[0].kind);
    try tt.expectEqual(compile.SLOT_EACH_DEPS, rs[1].kind);
    // The item: its derive (DERIVE_NEW and a mark) counts, and the switch (`n` 1 and a mark) is `once`.
    const is = E2.tmpl(rs[1].child).slots;
    try tt.expectEqual(@as(u32, 1), E2.tmpl(rs[1].child).nderives);
    try tt.expectEqual(compile.DERIVE, is[0].kind);
    try tt.expectEqual(compile.SLOT_EACH, is[1].kind);
    try tt.expectEqual(compile.SLOT_SHOW, is[2].kind);
    try tt.expectEqual(compile.SLOT_SWITCH, is[3].kind);
    try tt.expect(is[3].once);
    try tt.expectEqual(compile.AWAIT, is[4].kind);
}

test "IT2 readers (T8): keys, holes, a show, a switch key and an await key call their reader; a level-1 reader passes the block of an inner derive; an inner derive is a reader of the outer one" {
    defer cleanup2();
    GROUPS = &.{ .{ .key = "a", .items = &.{ "x", "y" } }, .{ .key = "b", .items = &.{"z"} } };
    SEL = "s0";
    OUT_CALLS = 0;
    IN_CALLS = 0;
    STARTS2 = 0;
    var o = itOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E2.addTemplates(view);
    _ = E2.mountBlock(root, NONE, .root, "", 0, NONE);
    // One outer derive; one inner derive in each item, from the outer table.
    try tt.expectEqual(@as(u32, 1), OUT_CALLS);
    try tt.expectEqual(@as(u32, 2), IN_CALLS);
    try tt.expectEqual(@as(u32, 2), STARTS2);
    var items = kids2(0, 1);
    try tt.expectEqual(@as(usize, 2), items.len);
    try expectItem(items[0], "a", &.{ "x", "y" }, true);
    try expectItem(items[1], "b", &.{"z"}, false);

    // A write of `groups`: one new outer table, the kept item `b` moves to place 0 and makes its
    // inner table again from the new outer table (its env entry is 0 now), `c` mounts.
    GROUPS = &.{ .{ .key = "b", .items = &.{ "z", "w" } }, .{ .key = "c", .items = &.{"q"} } };
    write2(root, 0);
    try tt.expectEqual(@as(u32, 2), OUT_CALLS);
    try tt.expectEqual(@as(u32, 4), IN_CALLS);
    items = kids2(0, 1);
    try tt.expectEqual(@as(usize, 2), items.len);
    try expectItem(items[0], "b", &.{ "z", "w" }, true);
    try expectItem(items[1], "c", &.{"q"}, false);
    try tt.expectEqual(@as(usize, 0), E2.REPORT.items.len);

    // A write of `sel`: no derive runs, and only the `sel` holes are called.
    SEL = "s1";
    E2.STAT_CALLS = 0;
    write2(root, 1);
    try tt.expectEqual(@as(u32, 2), OUT_CALLS);
    try tt.expectEqual(@as(u32, 4), IN_CALLS);
    try tt.expectEqual(@as(u32, 2), E2.STAT_CALLS);
    try expectItem(items[0], "b", &.{ "z", "w" }, true);
    try tt.expectEqual(@as(usize, 0), E2.REPORT.items.len);
}
