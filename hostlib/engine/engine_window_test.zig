//! Tests of the window move in the shared engine (docs/ANIMATION_DESIGN.md 4.7, MC4): a
//! handler whose acts all have `n` 2 (compile.WINDOW_N, Roc mode bit 16: the scroll and pin
//! handlers of a windowed each) moves the window only, so the rows its refresh mounts or
//! unmounts play no intro, outro or FLIP. A plain handler that inserts or removes a row
//! inside the window plays them, and so does an event with one plain act among window
//! acts. Host neutral: the macOS adapter, the web host and the Blitz adapter all run
//! handlers through `runActs`. FLIP on windowed rows (MC4c): the item of a windowed each is a
//! switch shell and the row is its branch, so the branch's FLIP mark counts for the shell. A
//! fake host: a function is a number, a string is a slice; the ops it gets are a log.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("window test: a path the test does not use");
}

const TS = struct {
    s: []const u8 = "",
    own: bool = false,
    pub fn len(t: TS) usize {
        return t.s.len;
    }
    pub fn incref(_: TS, _: usize) void {}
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

/// Function numbers: the keys of the each, an item's text, an act (it writes nothing: the
/// test sets the keys the next refresh reads).
const F_KEYS: u32 = 1;
const F_ITEM: u32 = 2;
const F_ACT: u32 = 3;
/// The place of a windowed row (Lift's `place`: "r", a row) and its branch (`BRANCH`).
const F_PLACE: u32 = 4;
const F_BRANCH: u32 = 5;
/// The edge keys of a windowed each (MC4b): `EDGES`. Each call counts in `NEDGES`.
const F_EDGES: u32 = 6;
var EDGES: []const u8 = "- -";
var NEDGES: usize = 0;

/// The keys the each shows: the rows of the window.
var KEYS: [8]TS = undefined;
var NKEYS: usize = 0;

const Kind = enum { intro, leave, revive, flip, clone, remove };
/// The block that the last intro, leave or revive named.
var LAST: u32 = NONE;
var LOG: [64]Kind = undefined;
var NLOG: usize = 0;

fn log(k: Kind) void {
    LOG[NLOG] = k;
    NLOG += 1;
}

fn count(k: Kind) usize {
    var n: usize = 0;
    for (LOG[0..NLOG]) |g| n += @intFromBool(g == k);
    return n;
}

/// The keys of the each: `ks`, one letter each.
fn setKeys(comptime ks: []const u8) void {
    inline for (ks, 0..) |_, n| KEYS[n] = .{ .s = ks[n .. n + 1] };
    NKEYS = ks.len;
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
    pub const sets = false;
    pub const debug = false;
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
    pub fn dropKeys(_: KeyList) void {}
    pub fn callErased(f: u32, out: *anyopaque, arg: anytype) void {
        switch (f) {
            F_PLACE => @as(*TS, @ptrCast(@alignCast(out))).* = rocStr("r"),
            F_BRANCH => {
                // The key is in `ev` of the call (K1); the callee consumes it.
                if (@hasField(@TypeOf(arg.*), "ev")) dropStr(arg.ev);
                const own = A.dupe(TOp, BRANCH) catch oom();
                @as(*TTemplate, @ptrCast(@alignCast(out))).* = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
            },
            F_KEYS => @as(*KeyList, @ptrCast(@alignCast(out))).* = .{ .elements_ptr = &KEYS, .length = NKEYS, .capacity_or_alloc_ptr = NKEYS },
            F_ITEM => @as(*TS, @ptrCast(@alignCast(out))).* = rocStr("x"),
            F_ACT => {},
            F_EDGES => {
                NEDGES += 1;
                @as(*TS, @ptrCast(@alignCast(out))).* = rocStr(EDGES);
            },
            else => unused(),
        }
    }
    pub fn oom() noreturn {
        @panic("window test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(t: TTemplate) void {
        A.free(t.ops.items());
    }
    pub fn sendTemplate(_: u32, _: anytype) void {}
    pub fn clone(_: u32, _: u32, _: u32) void {
        log(.clone);
    }
    pub fn writeHole(_: u32, _: anytype, _: []const u8, _: bool) void {}
    pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
    pub fn on(_: u32, _: anytype, _: u32) void {}
    pub fn sub(_: u32, _: anytype, _: u32) void {}
    pub fn unsub(_: u32, _: u32) void {}
    pub fn move(_: u32, _: u32) void {}
    pub fn remove(_: u32) void {
        log(.remove);
    }
    pub fn intro(i: u32) void {
        LAST = i;
        log(.intro);
    }
    pub fn leave(i: u32) void {
        LAST = i;
        log(.leave);
    }
    pub fn revive(i: u32) void {
        LAST = i;
        log(.revive);
    }
    pub fn flip(_: u32) void {
        log(.flip);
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
    pub fn actStart(_: u32, _: anytype) u32 {
        return 0;
    }
    pub fn actEnd(_: u32) void {}
    pub fn refreshed() void {}
    pub fn checked() void {}
};

const E = Engine(H);
const W = compile.WINDOW_N;

/// <div [scroll: a window move] [click: a plain shape write] [focusin: a window act and a
/// plain act]> {#each F_KEYS} <li data-boink-t="css" data-boink-animate="flip">{F_ITEM}</li>
/// {/each} </div>
const OPS = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.ON_SHAPE, .n = W, .a = .{ .s = "scroll" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .a = .{ .s = "click" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .n = W, .a = .{ .s = "focusin" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .a = .{ .s = "focusin" }, .act = F_ACT },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

/// Fire handler `n` of the root block (0 scroll, 1 click, 2 focusin), as a host does.
fn fire(n: u32) void {
    NLOG = 0;
    E.runActs(0, n, .{}, false);
}

test "window move: a scroll mounts and unmounts rows with no intro, leave or flip; a write inside the window plays them (MC4)" {
    var ops = OPS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    setKeys("abc");
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    const hs = E.tmpl(root).handlers;
    try tt.expectEqual(@as(usize, 3), hs.len);
    // Only an event whose acts are all window moves is one.
    try tt.expect(hs[0].window and !hs[1].window and !hs[2].window);

    // A scroll down: row a leaves the window, row d comes in. Its nodes go and come at
    // once: no intro, no leave, no flip.
    setKeys("bcd");
    fire(0);
    try tt.expectEqual(@as(usize, 1), count(.clone));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    try tt.expectEqual(@as(usize, 0), count(.intro) + count(.leave) + count(.flip));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try tt.expect(!E.WINDOW_MOVE);

    // A model write inside the window (a click): the inserted row plays its intro, the
    // each its flip.
    setKeys("bxcd");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.intro));
    try tt.expectEqual(@as(usize, 1), count(.flip));
    // A removal inside the window: the row leaves.
    setKeys("bcd");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.leave));
    try tt.expectEqual(@as(usize, 0), count(.remove));
    try tt.expectEqual(@as(u32, 1), E.LEAVING);

    // A scroll up: d goes, a comes back; no animation.
    setKeys("abc");
    fire(0);
    try tt.expectEqual(@as(usize, 1), count(.clone));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    try tt.expectEqual(@as(usize, 0), count(.intro) + count(.leave) + count(.flip));

    // An event with a plain act among its window acts: it may write the list, so it plays.
    setKeys("bcd");
    fire(2);
    try tt.expectEqual(@as(usize, 1), count(.intro));
    try tt.expectEqual(@as(usize, 1), count(.leave));
    try tt.expectEqual(@as(usize, 1), count(.flip));

    E.removeRoot();
    try tt.expectEqual(@as(u32, 0), E.LIVE);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    E.devDeinit();
    E.BLOCKS.deinit(A);
    E.BLOCKS = .empty;
    E.FREE_BLOCKS.deinit(A);
    E.FREE_BLOCKS = .empty;
    E.ENV.deinit(A);
    E.ENV = .empty;
    E.STEPS.deinit(A);
    E.STEPS = .empty;
    E.STEP_BYTES.deinit(A);
    E.STEP_BYTES = .empty;
    E.SEL_OLD.deinit(A);
    E.SEL_OLD = .empty;
}

// FLIP on windowed rows (MC4c). The rows each of `Lift.each_window` and boink's `window=`:
// {#each F_KEYS} {#switch F_PLACE} BRANCH {/switch} {/each}. The row is the branch.

/// The ops of the row branch of the next test (a branch compiles at the first row mount).
var BRANCH: []const TOp = &ROW_FLIP;
/// <li data-boink-animate="flip">{F_ITEM}</li>
const ROW_FLIP = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};
/// <li>{F_ITEM}</li>: no animate.
const ROW_PLAIN = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};
/// <li data-boink-t="css" data-boink-animate="flip">{F_ITEM}</li>: a local transition and animate.
const ROW_LOCAL = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

/// <div [scroll: a window move] [click: a plain shape write]> {#each F_KEYS} {#switch F_PLACE} BRANCH {/switch} {/each} </div>
const ROWS = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.ON_SHAPE, .n = W, .a = .{ .s = "scroll" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .a = .{ .s = "click" }, .act = F_ACT },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.SWITCH, .text = F_PLACE, .branch = F_BRANCH },
};

/// Mount the rows view with row branch `row` and keys `abc`; gives the shell template (the each's item).
fn mountRows(ops: *[ROWS.len]TOp, row: []const TOp) !u32 {
    BRANCH = row;
    ops.* = ROWS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    setKeys("abc");
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    return E.tmpl(root).slots[0].child;
}

fn unmountRows() !void {
    E.removeRoot();
    try tt.expectEqual(@as(u32, 0), E.LIVE);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    // The Roc op lists of the switch branches are the host's.
    for (E.SWITCH.items) |e| if (e.child != NONE) H.dropLowered(e.lowered);
    E.devDeinit();
    E.BLOCKS.deinit(A);
    E.BLOCKS = .empty;
    E.FREE_BLOCKS.deinit(A);
    E.FREE_BLOCKS = .empty;
    E.ENV.deinit(A);
    E.ENV = .empty;
    E.STEPS.deinit(A);
    E.STEPS = .empty;
    E.STEP_BYTES.deinit(A);
    E.STEP_BYTES = .empty;
    E.SEL_OLD.deinit(A);
    E.SEL_OLD = .empty;
}

test "windowed rows with animate: an insert, a removal and a move inside the window flip; a scroll does not (MC4c)" {
    var ops: [ROWS.len]TOp = undefined;
    const shell = try mountRows(&ops, &ROW_FLIP);
    // The row's FLIP mark counts for the shell, and only that bit.
    try tt.expectEqual(compile.ANIM_FLIP, E.tmpl(shell).anim);

    // An insert inside the window: the kept rows slide.
    setKeys("axbc");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.flip));
    // A row is two clones: the shell and its branch.
    try tt.expectEqual(@as(usize, 2), count(.clone));
    // A removal inside the window.
    setKeys("abc");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.flip));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    // A move inside the window.
    setKeys("bac");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.flip));
    try tt.expectEqual(@as(usize, 0), count(.clone) + count(.remove));
    // A scroll (a window move): rows come and go, no flip (MC4).
    setKeys("acd");
    fire(0);
    try tt.expectEqual(@as(usize, 0), count(.flip));
    try tt.expectEqual(@as(usize, 2), count(.clone));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    try unmountRows();
}

test "windowed rows without animate: no flip (MC4c)" {
    var ops: [ROWS.len]TOp = undefined;
    const shell = try mountRows(&ops, &ROW_PLAIN);
    try tt.expectEqual(@as(u8, 0), E.tmpl(shell).anim);
    setKeys("axbc");
    fire(1);
    setKeys("bac");
    fire(1);
    try tt.expectEqual(@as(usize, 0), count(.flip));
    try unmountRows();
}

/// ROWS with the place switch as the wrapper of a windowed each.
const WRAP_ROWS = blk: {
    var o = ROWS;
    o[4].n = compile.WRAP_N;
    break :blk o;
};

/// Block `i` is a row (a block of the branch template), not its shell.
fn isRow(i: u32, shell: u32) bool {
    return E.blk(i).tmpl != shell and E.blk(E.blk(i).parent).tmpl == shell;
}

test "windowed rows with a local transition: a model write plays the row's own intro and outro, a scroll none (EI1)" {
    var ops: [ROWS.len]TOp = undefined;
    BRANCH = &ROW_LOCAL;
    ops = WRAP_ROWS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    setKeys("abc");
    const root = E.addTemplates(view);
    // The first mount plays no intro.
    NLOG = 0;
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expectEqual(@as(usize, 0), count(.intro));
    const shell = E.tmpl(root).slots[0].child;
    try tt.expect(E.tmpl(shell).slots[0].wrap);
    // The row's IN and OUT marks go up to the shell, with FLIP.
    try tt.expectEqual(compile.ANIM_FLIP | compile.ANIM_IN | compile.ANIM_OUT, E.tmpl(shell).anim);
    // An insert: the new row plays its intro, named by the row (the hosts play the
    // elements of the clone of the block they get).
    setKeys("axbc");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.flip));
    try tt.expectEqual(@as(usize, 1), count(.intro));
    try tt.expect(isRow(LAST, shell));
    // A removal: the row plays its outro; the item leaves.
    setKeys("abc");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.leave));
    try tt.expectEqual(@as(usize, 0), count(.remove));
    // The item and its row freeze.
    try tt.expectEqual(@as(u32, 2), E.LEAVING);
    const row = LAST;
    try tt.expect(isRow(row, shell));
    const item = E.blk(row).parent;
    try tt.expectEqual(item, E.blk(0).slots[0].gone.items[0]);
    // The host ends the outro with the row's handle: the item goes.
    NLOG = 0;
    try tt.expect(E.left(E.handleOf(row)));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    try tt.expectEqual(@as(usize, 0), E.blk(0).slots[0].gone.items.len);
    // A scroll (a window move): rows come and go with no intro or outro (MC4).
    setKeys("bcd");
    fire(0);
    try tt.expectEqual(@as(usize, 0), count(.intro) + count(.leave) + count(.flip));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    try unmountRows();
}

test "windowed rows with a local transition: a leaving row comes back when a write inserts its key again (EI1, revival)" {
    var ops: [ROWS.len]TOp = undefined;
    BRANCH = &ROW_LOCAL;
    ops = WRAP_ROWS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    setKeys("abc");
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    const shell = E.tmpl(root).slots[0].child;
    setKeys("ac");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.leave));
    const row = LAST;
    const item = E.blk(row).parent;
    // b again while it leaves: the same item and row come back, the revive names the row.
    setKeys("abc");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.revive));
    try tt.expectEqual(@as(usize, 0), count(.clone) + count(.intro));
    try tt.expectEqual(row, LAST);
    try tt.expect(isRow(LAST, shell));
    try tt.expect(E.blk(item).live and E.blk(row).live);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    // A late end of the old outro does nothing: the row is live.
    try tt.expect(!E.left(E.handleOf(row)));
    try unmountRows();
}

// Crossing rows of a windowed each (MC4b, docs/ANIMATION_DESIGN.md 4.7): a row that leaves
// or comes into the window only through its edge plays nothing. The fake list is `LIST`,
// one letter for each key; the window is the 3 places from `LO`. The keys hole gives the
// indexed keys of the window ("\x01<index> <key>", as `Lift.window_keys`), the edges hole
// the keys just above and below it (as `Lift.window_edges`).

/// <div [scroll] [click] [focusin: window act] [focusin: plain act]> {~ mark} {#each F_KEYS
/// edges F_EDGES} <li data-boink-t="css" data-boink-animate="flip">{F_ITEM}</li> {/each} </div>
const WOPS = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.ON_SHAPE, .n = W, .a = .{ .s = "scroll" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .a = .{ .s = "click" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .n = W, .a = .{ .s = "focusin" }, .act = F_ACT },
    .{ .code = compile.ON_SHAPE, .a = .{ .s = "focusin" }, .act = F_ACT },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "~" } },
    .{ .code = compile.EACH, .keys = F_KEYS, .text = F_EDGES },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

/// WOPS as `Lift.each_window` makes it (EI1): the item is the place switch, a wrapper
/// (`n` 3), and the row `ROW_LOCAL` is its branch.
const WOPS_WRAP = blk: {
    var o: [WOPS.len]TOp = undefined;
    for (WOPS[0..7], 0..) |x, n| o[n] = x;
    o[7] = .{ .code = compile.SWITCH, .n = compile.WRAP_N, .text = F_PLACE, .branch = F_BRANCH };
    break :blk o;
};

var KEY_BUF: [8][16]u8 = undefined;
var EDGE_BUF: [16]u8 = undefined;

/// The crossing tests run on the rows of `WOPS` and, set, on the wrapped rows of
/// `WOPS_WRAP` (EI1: the same plays).
var WRAPPED = false;

/// Show list `all` with the window at place `lo` (3 places): set the keys and the edges.
fn show(all: []const u8, lo: usize) void {
    const start = @min(lo, all.len);
    const end = @min(lo + 3, all.len);
    for (start..end, 0..) |p, n| KEYS[n] = .{ .s = std.fmt.bufPrint(&KEY_BUF[n], "\x01{d} {c}", .{ p, all[p] }) catch unreachable };
    NKEYS = end - start;
    const a: ?u8 = if (start > 0) all[start - 1] else null;
    const z: ?u8 = if (end < all.len) all[end] else null;
    // As `Lift.window_edges`: "<len A> <len Z> A Z", "-" and an empty key for none.
    var n: usize = 0;
    for ([_]?u8{ a, z }) |e| {
        EDGE_BUF[n] = if (e == null) '-' else '1';
        EDGE_BUF[n + 1] = ' ';
        n += 2;
    }
    for ([_]?u8{ a, z }, 0..) |e, j| {
        if (e) |c| {
            EDGE_BUF[n] = c;
            n += 1;
        }
        if (j == 0) {
            EDGE_BUF[n] = ' ';
            n += 1;
        }
    }
    EDGES = EDGE_BUF[0..n];
}

/// Mount the windowed view with list `all` and the window at `lo`.
fn mountWindow(ops: *[WOPS.len]TOp, all: []const u8, lo: usize) !void {
    ops.* = if (WRAPPED) WOPS_WRAP else WOPS;
    BRANCH = &ROW_LOCAL;
    // The wrapped form has 8 ops, the rest of the array unused.
    const n: usize = if (WRAPPED) 8 else ops.len;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = ops, .length = n, .capacity_or_alloc_ptr = n } };
    show(all, lo);
    NEDGES = 0;
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expect(E.tmpl(root).slots[0].window);
}

/// The intros, leaves and immediate removals of the last event.
fn expectPlays(intro: usize, leave: usize, remove: usize) !void {
    try tt.expectEqual(intro, count(.intro));
    try tt.expectEqual(leave, count(.leave));
    try tt.expectEqual(remove, count(.remove));
}

/// From `a b c d e f g` with the window on `c d e` (A `b`, Z `f`), a click (a model write)
/// shows `all` with the window at `lo`: the intros, leaves and immediate removals.
fn case(all: []const u8, lo: usize, intro: usize, leave: usize, remove: usize) !void {
    var ops: [WOPS.len]TOp = undefined;
    try mountWindow(&ops, "abcdefg", 2);
    show(all, lo);
    fire(1);
    try expectPlays(intro, leave, remove);
    try unmountRows();
}

test "windowed rows: a row that crosses the window edge plays nothing; a row inserted or removed inside plays (MC4b, cases of design 2.8)" {
    // 1: insert x at 0, above the window. e is pushed out (the new Z), b comes in (the old A).
    try case("xabcdefg", 2, 0, 0, 1);
    // 2: insert x at the top of the full window: x plays its intro, e goes at once.
    try case("abxcdefg", 2, 1, 0, 1);
    // 3: insert x just below the window: no row crosses.
    try case("abcdexfg", 2, 0, 0, 0);
    // 4: remove a, above: c goes out (the new A), f comes in (the old Z).
    try case("bcdefg", 2, 0, 0, 1);
    // 5: remove d, inside: d plays its outro, f comes in with no intro.
    try case("abcefg", 2, 0, 1, 0);
    // 6: remove g, below: nothing.
    try case("abcdef", 2, 0, 0, 0);
    // 7: a batch: x at 0, d removed, y after c. d leaves, y plays, e and b cross.
    try case("xabcyefg", 2, 1, 1, 1);
    // 8c: f moved to place 2, from the edge: f comes in with no intro, e goes at once.
    try case("abfcdeg", 2, 0, 0, 1);
    // 10a, 10b: a real removal at the bottom or the top edge plays its outro.
    try case("abcdfg", 2, 0, 1, 0);
    try case("abdefg", 2, 0, 1, 0);
    // 11: insert 3 at the top of the window: c is the new Z, d and e lie beyond it.
    try case("abxyzcdefg", 2, 3, 0, 3);
    // 12: remove c d e: they leave; f (the old Z) and g beyond it come in with no intro.
    try case("abfg", 2, 0, 3, 0);
    // 13: prepend 2: d (the new Z) and e beyond go at once; b (the old A) and a beyond come in.
    try case("yzabcdefg", 2, 0, 0, 2);
}

test "windowed rows wrapped as each_window makes them: the row's local transitions play as a plain row's, and edge crossers play nothing (EI1, MC4b)" {
    WRAPPED = true;
    defer WRAPPED = false;
    try case("xabcdefg", 2, 0, 0, 1);
    try case("abxcdefg", 2, 1, 0, 1);
    try case("abcdexfg", 2, 0, 0, 0);
    try case("bcdefg", 2, 0, 0, 1);
    try case("abcefg", 2, 0, 1, 0);
    try case("abcdef", 2, 0, 0, 0);
    try case("xabcyefg", 2, 1, 1, 1);
    try case("abfcdeg", 2, 0, 0, 1);
    try case("abcdfg", 2, 0, 1, 0);
    try case("abdefg", 2, 0, 1, 0);
    try case("abxyzcdefg", 2, 3, 0, 3);
    try case("abfg", 2, 0, 3, 0);
    try case("yzabcdefg", 2, 0, 0, 2);
    // A scroll: rows come and go with no intro or outro (MC4).
    var ops: [WOPS.len]TOp = undefined;
    try mountWindow(&ops, "abcdefg", 2);
    show("abcdefg", 4);
    fire(0);
    try expectPlays(0, 0, 2);
    try unmountRows();
}

test "windowed rows: the known differences T1 and T2 of the edge rule (MC4b)" {
    // 8a (T1): c moved to the end, far away: it plays its outro (the exact rule: none).
    try case("abdefgc", 2, 0, 1, 0);
    // 8b (T2): g moved into the window from far away: it plays its intro (the exact rule: none).
    try case("abgcdef", 2, 1, 0, 1);
}

test "windowed rows: a scroll keeps the new edges; a scroll and an insert in one event; a write by a refresh (MC4b, 9a to 9c)" {
    var ops: [WOPS.len]TOp = undefined;
    // 9a then 5: after a scroll to `d e f` (A c, Z g), remove e: g (the new old Z) comes in quiet.
    try mountWindow(&ops, "abcdefg", 2);
    show("abcdefg", 3);
    fire(0);
    try expectPlays(0, 0, 1);
    try tt.expect(!E.WINDOW_MOVE);
    show("abcdfg", 3);
    fire(1);
    try expectPlays(0, 1, 0);
    try unmountRows();
    // 9b: a scroll and an insert in one event: c is the new A and goes at once, x plays.
    try mountWindow(&ops, "abcdefg", 2);
    show("abcdxefg", 3);
    fire(2);
    try expectPlays(1, 0, 1);
    try unmountRows();
    // 9c: case 2 by a refresh of every block (a reply, a task write).
    try mountWindow(&ops, "abcdefg", 2);
    show("abxcdefg", 2);
    NLOG = 0;
    E.refreshAll(.full);
    try expectPlays(1, 0, 1);
    try unmountRows();
}

test "windowed rows: a list shorter than the window, an empty list (MC4b, 16 and 17)" {
    var ops: [WOPS.len]TOp = undefined;
    try mountWindow(&ops, "ab", 0);
    show("xab", 0);
    fire(1);
    try expectPlays(1, 0, 0);
    show("xa", 0);
    fire(1);
    try expectPlays(0, 1, 0);
    show("", 0);
    fire(1);
    try expectPlays(0, 2, 0);
    show("y", 0);
    fire(1);
    try expectPlays(1, 0, 0);
    try unmountRows();
}

test "windowed rows that cannot animate: no edges call (MC4b, 24)" {
    var ops: [WOPS.len]TOp = WOPS;
    // The row without its transition: no intro or outro bits.
    ops[8] = .{ .code = compile.STATIC, .a = .{ .s = "class" }, .b = .{ .s = "row" } };
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    show("abcdefg", 2);
    NEDGES = 0;
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    show("abxcdefg", 2);
    fire(1);
    try tt.expectEqual(@as(usize, 0), NEDGES);
    try expectPlays(0, 0, 1);
    try unmountRows();
}
