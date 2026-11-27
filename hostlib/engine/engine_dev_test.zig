//! Tests of dev mode level 2 in the shared engine (engine.zig `devSwap`, D3a): swaps, then
//! the host's exit through `removeRoot` and `devDeinit`, under the leak-checking allocator.
//! A fake host: a function is a number, a string is a slice of the test allocator.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("dev test: a path the test does not use");
}

/// A Roc string: owned by the test allocator when `own`.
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
        pub fn fromSlice(_: []const T, _: anytype) L {
            unused();
        }
        pub fn incref(_: L, _: usize) void {
            unused();
        }
        pub fn decref(_: L, _: anytype) void {
            unused();
        }
    };
}

const TOp = struct { code: u8, n: u32 = 0, a: TS = .{}, b: TS = .{}, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
const TTemplate = struct { ops: List(TOp), gates: List(u32) = .{} };

/// The value of the text hole (function 7) and what the host saw.
var HOLE_VALUE: []const u8 = "one";
var WRITTEN: [16]u8 = undefined;
var WRITTEN_LEN: usize = 0;
var REMOVED: u32 = 0;
/// The starts of await tasks (op 17), and the start box of the last one.
var AW_STARTS: u32 = 0;
var AW_ACT: u32 = 0;

/// The fake host, with or without read and write sets.
fn Host(comptime with_sets: bool) type {
    return HostOf(with_sets, 0);
}

/// `tag`: a distinct host type, so its engine has globals of its own (a test that runs
/// after another engine's lists were freed).
fn HostOf(comptime with_sets: bool, comptime tag: u8) type {
    return struct {
        pub const host_tag = tag;
        pub const sets = with_sets;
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
        pub fn dropKeys(_: KeyList) void {
            unused();
        }
        /// Only the text hole is called here: function 7 gives HOLE_VALUE.
        pub fn callErased(f: u32, out: anytype, _: anytype) void {
            if (@TypeOf(out) != *TS or f != 7) unused();
            out.* = rocStr(HOLE_VALUE);
        }
        pub fn oom() noreturn {
            @panic("dev test: out of memory");
        }
        pub fn fail(comptime msg: []const u8) noreturn {
            @panic(msg);
        }

        pub fn lowered(_: TTemplate) void {}
        /// The engine is done with a root op list (the view of an older swap).
        pub fn dropLowered(t: TTemplate) void {
            dropView(t);
        }
        pub fn sendTemplate(_: u32, _: anytype) void {}
        pub fn clone(_: u32, _: u32, _: u32) void {}
        pub fn writeHole(_: u32, _: anytype, value: []const u8, _: bool) void {
            @memcpy(WRITTEN[0..value.len], value);
            WRITTEN_LEN = value.len;
        }
        pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
        pub fn on(_: u32, _: anytype, _: u32) void {}
        pub fn sub(_: u32, _: anytype, _: u32) void {}
        pub fn unsub(_: u32, _: u32) void {}
        pub fn move(_: u32, _: u32) void {}
        pub fn remove(_: u32) void {
            REMOVED += 1;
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
        /// A real host's start box takes the key (`ev`); here it is dropped.
        pub fn startAwait(_: u32, f: u32, arg: anytype) void {
            AW_STARTS += 1;
            AW_ACT = f;
            dropStr(arg.ev);
        }
        pub fn refreshed() void {}
        pub fn checked() void {}
    };
}

const H = Host(false);
const E = Engine(H);
const ES = Engine(Host(true));
const EA = Engine(HostOf(false, 1));

/// The first root op list: <div>hi<p>{7}</p></div>.
const FIRST = [_]TOp{
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "div" } },
    .{ .code = compile.TEXT, .a = .{ .s = "hi" } },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .text = 7 },
};

/// A root op list of the build, as `roc_view` gives it: on the test heap.
fn makeView() TTemplate {
    const ops = A.dupe(TOp, &FIRST) catch H.oom();
    return .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
}

fn dropView(t: TTemplate) void {
    A.free(t.ops.items());
}

/// The specs as boink dev writes them: the base (FIRST, the text hole is function i = 7),
/// then the new ops.
const BASE = "B4;1,2,0,0,3,0;div2,0,0,0,2,0;hi1,1,0,0,1,0;p3,0,7,0,0,0;";
const NEW1 = "N3;1,2,0,0,7,0;section3,0,7,0,0,0;2,0,0,0,3,0;end";
const NEW2 = "N5;1,2,0,0,2,0;ul1,1,0,0,2,0;li3,0,7,0,0,0;1,1,0,0,2,0;li2,0,0,0,4,0;tail";

fn written() []const u8 {
    return WRITTEN[0..WRITTEN_LEN];
}

test "dev swap: two swaps, the first as the root's generation wraps, refreshes, then removeRoot and devDeinit free all" {
    const first = makeView();
    const root = E.addTemplates(first);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expectEqual(@as(?u32, 0), E.rootBlock());
    try tt.expectEqualStrings("one", written());
    // The generation of the root wraps at its next free (after 4096 swaps): the engine
    // retires such a block, but a swap still mounts its root where the refresh starts.
    E.blk(0).gen = NONE >> 20;

    try tt.expect(E.devSwap(BASE ++ NEW1, makeView()));
    const r1 = E.rootBlock() orelse return error.NoRoot;
    try tt.expectEqual(@as(u32, 1), E.LIVE);
    try tt.expectEqual(@as(u32, 1), REMOVED);

    // A spec whose base is not this build: no change.
    const other = makeView();
    try tt.expect(!E.devSwap("B1;1,0,0,0,3,0;div" ++ NEW1, other));
    dropView(other);
    try tt.expectEqual(@as(?u32, r1), E.rootBlock());

    // A refresh goes from the live root.
    HOLE_VALUE = "two";
    E.refreshAll(.full);
    try tt.expectEqualStrings("two", written());

    try tt.expect(E.devSwap(BASE ++ NEW2, makeView()));
    try tt.expect(E.rootBlock() != null);
    HOLE_VALUE = "three";
    E.refreshAll(.full);
    try tt.expectEqualStrings("three", written());

    // The host's exit: unmount, then free what the engine keeps.
    E.removeRoot();
    try tt.expectEqual(@as(u32, 0), E.LIVE);
    try tt.expectEqual(@as(?u32, null), E.rootBlock());
    try tt.expectEqual(@as(u32, 3), REMOVED);
    E.devDeinit();
    try tt.expectEqual(@as(u32, 0), E.LIVE_TMPLS);
    // The host's part: its first op list and the engine's lists.
    dropView(first);
    E.BLOCKS.deinit(A);
    E.FREE_BLOCKS.deinit(A);
    E.ENV.deinit(A);
    E.STEPS.deinit(A);
    E.STEP_BYTES.deinit(A);
    E.SEL_OLD.deinit(A);
}

test "dev swap keeps the paths and write sets: a write set id made before a swap gives its mask after (H1)" {
    // A template with a handler that writes `x` (not mounted: only its write set is used).
    const ops = A.dupe(TOp, &.{ .{ .code = compile.EL, .a = .{ .s = "b" } }, .{ .code = compile.ON, .a = .{ .s = "click x" } } }) catch H.oom();
    defer A.free(ops);
    const t = ES.addTemplates(.{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len } });
    const w = ES.tmpl(t).handlers[0].deps;
    try tt.expectEqual(@as(usize, 1), ES.Compiler.setIds(w).len);
    const first = makeView();
    defer dropView(first);
    const root = ES.addTemplates(first);
    try tt.expectEqual(@as(u32, 0), ES.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expect(ES.devSwap(BASE ++ NEW1, makeView()));
    // A pending reply or task would hold `w` now: it still names `x`, and nothing reads it.
    try tt.expectEqualStrings("x", ES.Compiler.pathAt(ES.Compiler.setIds(w)[0]));
    try tt.expectEqual(@as(u64, 1) << 63, ES.Compiler.writeMask(w));
    ES.removeRoot();
    ES.devDeinit();
    try tt.expectEqual(@as(u32, 0), ES.LIVE_TMPLS);
    ES.BLOCKS.deinit(A);
    ES.FREE_BLOCKS.deinit(A);
    ES.ENV.deinit(A);
    ES.STEPS.deinit(A);
    ES.STEP_BYTES.deinit(A);
    ES.SEL_OLD.deinit(A);
}

/// A root op list with an await (op 17, AW3): <div>{await 7: start box 9, pending "wait"}</div>.
const FIRST_AW = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.AWAIT, .text = 7, .act = 9 },
    .{ .code = compile.TEXT, .a = .{ .s = "wait" } },
};

fn makeAwaitView() TTemplate {
    const ops = A.dupe(TOp, &FIRST_AW) catch H.oom();
    return .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
}

test "dev swap of a template with an await (AW3): op 17 takes its key hole and its start box from the running build" {
    AW_STARTS = 0;
    HOLE_VALUE = "k";
    const first = makeAwaitView();
    const root = EA.addTemplates(first);
    try tt.expectEqual(@as(u32, 0), EA.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expectEqual(@as(u32, 1), AW_STARTS);
    // The base (boink's await 0, its key hole 7), then a new root with a text before the await.
    const base = "B3;1,1,0,0,3,0;div17,0,7,0,0,0;2,0,0,0,4,0;wait";
    try tt.expect(EA.devSwap(base ++ "N4;1,2,0,0,7,0;section2,0,0,0,1,0;x17,0,7,0,0,0;2,0,0,0,4,0;wait", makeAwaitView()));
    // The new root mounts the pending part and starts the task with the build's start box.
    try tt.expectEqual(@as(u32, 2), AW_STARTS);
    try tt.expectEqual(@as(u32, 9), AW_ACT);
    // An await number the running build does not have: no change.
    const other = makeAwaitView();
    try tt.expect(!EA.devSwap("B3;1,1,0,0,3,0;div17,0,7,1,0,0;2,0,0,0,4,0;wait" ++ "N1;17,0,7,0,0,0;", other));
    dropView(other);
    EA.removeRoot();
    EA.devDeinit();
    try tt.expectEqual(@as(u32, 0), EA.LIVE_TMPLS);
    dropView(first);
    EA.BLOCKS.deinit(A);
    EA.FREE_BLOCKS.deinit(A);
    EA.ENV.deinit(A);
    EA.STEPS.deinit(A);
    EA.STEP_BYTES.deinit(A);
    EA.SEL_OLD.deinit(A);
}
