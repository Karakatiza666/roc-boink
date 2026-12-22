//! Tests of the writer lists of tasks in the shared engine (step X2b,
//! docs/BOINK_TASK_WRITES.md 3.3): a handler or task node with writer tokens gives the
//! tasks it starts (`ACT_DEPS`) a writer list and the empty own set; a write through
//! writer `k` (tag `k + 1`, as a host reads it from `mode >> 8`) refreshes only the
//! holes that read its place, and a group write refreshes its paths in one refresh.
//! A fake host: a function is a number, a string is a slice of the test allocator.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("writers test: a path the test does not use");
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
        pub fn fromSlice(_: []const T, _: anytype) L {
            unused();
        }
        pub fn incref(_: L, _: usize) void {}
        pub fn decref(_: L, _: anytype) void {}
    };
}

const TOp = struct { code: u8, n: u32 = 0, a: TS = .{}, b: TS = .{}, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
const TTemplate = struct { ops: List(TOp), gates: List(u32) = .{} };

/// Text hole `f` (1 to 4: hits, busy, error, other) gives "v"; CALLED[f] counts its calls.
var CALLED = [5]u32{ 0, 0, 0, 0, 0 };
/// `ACT_DEPS` while the last act ran (the set its tasks keep).
var ACT_SEEN: u64 = 0;
const F_ACT: u32 = 10;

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
    /// Holes 1 to 4 give a string; F_ACT is the act (the model goes back as it was).
    pub fn callErased(f: u32, out: *anyopaque, _: anytype) void {
        if (f >= 1 and f <= 4) {
            CALLED[f] += 1;
            @as(*TS, @ptrCast(@alignCast(out))).* = rocStr("v");
        } else if (f == F_ACT) {
            ACT_SEEN = E.ACT_DEPS;
        } else unused();
    }
    pub fn oom() noreturn {
        @panic("writers test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(_: TTemplate) void {}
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

const E = Engine(H);

/// <div [click: writes busy; starts a task with writers hits, busy, error, busy+error, /]>
///   <p>{hits}</p> <p>{busy}</p> <p>{error}</p> <p>{other}</p>
///   {task node: writers busy, hits+error} </div>
const OPS = [_]TOp{
    .{ .code = compile.EL, .n = 5, .a = .{ .s = "div" } },
    .{ .code = compile.ON, .a = .{ .s = "click busy >hits >busy >error >busy+error >/" }, .act = F_ACT },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "hits" }, .text = 1 },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "busy" }, .text = 2 },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "error" }, .text = 3 },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "other" }, .text = 4 },
    .{ .code = compile.SUB, .a = .{ .s = "task" }, .b = .{ .s = ">busy >hits+error  " }, .act = F_ACT },
};

/// A write of a task that keeps `w`, through writer tag `tag`, as a host applies it
/// (`roc_access`: the set `writerSet(w, tag)`, then its mask and a full refresh).
/// Gives the holes it called: bit f for hole f.
fn taskWrite(w: u64, tag: u32) u32 {
    CALLED = .{ 0, 0, 0, 0, 0 };
    E.DEPS = E.Compiler.writeMask(E.Compiler.writerSet(w, tag));
    E.writeFrom(0);
    E.refreshAll(.full);
    var got: u32 = 0;
    for (CALLED, 0..) |n, f| if (n > 0) {
        got |= @as(u32, 1) << @intCast(f);
    };
    return got;
}

fn reset() void {
    E.removeRoot();
    E.devDeinit();
    E.Compiler.freePaths(A);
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

fn bits(fs: []const u32) u32 {
    var m: u32 = 0;
    for (fs) |f| m |= @as(u32, 1) << @intCast(f);
    return m;
}

test "writers: a `busy` write calls no `hits` hole; a group write is one refresh of both paths; the own set wakes nothing; `>/` refreshes all (X2b)" {
    var ops = OPS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));

    // The click: its own write (`busy`) calls the busy hole only; the tasks it starts
    // keep its writer list (`ACT_DEPS`).
    CALLED = .{ 0, 0, 0, 0, 0 };
    E.runActs(0, 0, .{}, false);
    try tt.expectEqual(bits(&.{2}), taskWrite(E.tmpl(root).handlers[0].deps, 0));
    const w = ACT_SEEN;
    try tt.expectEqual(E.tmpl(root).handlers[0].reply, w);
    try tt.expectEqual(@as(u32, 0), taskWrite(w, 0));
    try tt.expectEqual(bits(&.{1}), taskWrite(w, 1));
    try tt.expectEqual(bits(&.{2}), taskWrite(w, 2));
    try tt.expectEqual(bits(&.{3}), taskWrite(w, 3));
    // One refresh, two holes, each called once.
    try tt.expectEqual(bits(&.{ 2, 3 }), taskWrite(w, 4));
    try tt.expectEqual(@as(u32, 1), CALLED[2]);
    try tt.expectEqual(@as(u32, 2), E.STAT_CALLS);
    try tt.expectEqual(bits(&.{ 1, 2, 3, 4 }), taskWrite(w, 5));

    // The task node: its start act refreshes nothing; its writers as the handler's.
    CALLED = .{ 0, 0, 0, 0, 0 };
    E.runActs(0, 0, .{}, true);
    try tt.expectEqual(@as(u32, 0), E.STAT_CALLS);
    const s = ACT_SEEN;
    try tt.expectEqual(bits(&.{2}), taskWrite(s, 1));
    try tt.expectEqual(bits(&.{ 1, 3 }), taskWrite(s, 2));
    // A tag past its writers: all.
    try tt.expectEqual(bits(&.{ 1, 2, 3, 4 }), taskWrite(s, 3));

    reset();
}

/// Label table "hits busy error other" around <div> [hole per label] and one subscription
/// of `n` (bit 3 and the own write set, E2): the act keeps the scope's set for its replies.
fn replyOfSub(n: u32) !u32 {
    var ops = [_]TOp{
        .{ .code = compile.KEYED, .n = compile.LABEL_TABLE, .a = .{ .s = "hits busy error other" } },
        .{ .code = compile.EL, .n = 5, .a = .{ .s = "div" } },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "hits" }, .text = 1 },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "busy" }, .text = 2 },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "error" }, .text = 3 },
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "other" }, .text = 4 },
        .{ .code = compile.SUB, .n = n, .a = .{ .s = "every" }, .b = .{ .s = "100" }, .act = F_ACT },
    };
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    defer reset();
    E.runActs(0, 0, .{}, true);
    return taskWrite(ACT_SEEN, 0);
}

test "writers: a reply of a subscription writes its label scope, not the handler's own set (EF0)" {
    // Its own write is `hits` (n = 8 | 1 << 4): the reply may write any field.
    try tt.expectEqual(bits(&.{ 1, 2, 3, 4 }), try replyOfSub(8 | 1 << 4));
    // Its own write is nothing (n = 8), as a task node without writers.
    try tt.expectEqual(bits(&.{ 1, 2, 3, 4 }), try replyOfSub(8));
}
