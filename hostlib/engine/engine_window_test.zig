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

/// The keys the each shows: the rows of the window.
var KEYS: [8]TS = undefined;
var NKEYS: usize = 0;

const Kind = enum { intro, leave, flip, clone, remove };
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
    pub fn intro(_: u32) void {
        log(.intro);
    }
    pub fn leave(_: u32) void {
        log(.leave);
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

test "windowed rows with a local transition: the shell gets FLIP only, so a row plays no intro or outro of its own (MC4c)" {
    var ops: [ROWS.len]TOp = undefined;
    const shell = try mountRows(&ops, &ROW_LOCAL);
    try tt.expectEqual(compile.ANIM_FLIP, E.tmpl(shell).anim);
    // An insert: the new row's transition is local to its branch, so it plays no intro.
    setKeys("axbc");
    fire(1);
    try tt.expectEqual(@as(usize, 1), count(.flip));
    try tt.expectEqual(@as(usize, 0), count(.intro));
    // A removal: no outro, the row goes at once.
    setKeys("abc");
    fire(1);
    try tt.expectEqual(@as(usize, 0), count(.leave));
    try tt.expectEqual(@as(usize, 1), count(.remove));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try unmountRows();
}
