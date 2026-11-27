//! Tests of arm tables in the shared engine (step V1, docs/BOINK_RUN_WRITES.md 3.3,
//! 3.4): a handler whose acts report `arm <mask>` (bit 0 the base, bit k + 1 arm k)
//! refreshes only the readers of the sets of the entries that ran; a missing base report
//! or a report past the table gives the static set and turns off the edit reports.
//! A fake host: a function is a number, a string is a slice of the test allocator.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("arms test: a path the test does not use");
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

/// Text hole `f` (1 to 3: a, b, c) gives "v"; CALLED[f] counts its calls.
var CALLED = [4]u32{ 0, 0, 0, 0 };
/// The mask each F_ACT act reports (none when empty).
var REPORT: []const u8 = "";
/// `WPATHS` (the write set of the refresh) when the last hole ran.
var WP_SEEN: u64 = 0;
/// `EDITS` when the F_PEEK act ran.
var EDITS_SEEN: u64 = 0;
const F_ACT: u32 = 10;
const F_PEEK: u32 = 11;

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
            WP_SEEN = E.WPATHS;
            @as(*TS, @ptrCast(@alignCast(out))).* = rocStr("v");
        } else if (f == F_ACT) {
            // An act as boink writes it: its reports, then the model as it was.
            if (REPORT.len > 0) E.addEdit("arm", REPORT);
        } else if (f == F_PEEK) {
            EDITS_SEEN = E.EDITS;
        } else unused();
    }
    pub fn oom() noreturn {
        @panic("arms test: out of memory");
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

/// Labels a b c. <div [click: static a b c, base a, arm 0 b, arm 1 c]
/// [input: static a b c, base nothing, arm 0 b, arm 1 c]
/// [keydown: edits a by report; two acts, each with a table: base nothing, arm 0 a]>
///   <p>{a}</p> <p>{b}</p> <p>{c}</p> </div>
const OPS = [_]TOp{
    .{ .code = compile.KEYED, .n = compile.LABEL_TABLE, .a = .{ .s = "a b c" } },
    .{ .code = compile.EL, .n = 3, .a = .{ .s = "div" } },
    .{ .code = compile.ON, .a = .{ .s = "click" }, .b = .{ .s = "7 #b1 #2 #4" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "input" }, .b = .{ .s = "7 #b0 #2 #4" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "keydown =a" }, .b = .{ .s = "1 #b0 #1" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "keydown =a" }, .b = .{ .s = "1 #b0 #1" }, .act = F_PEEK },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "1" }, .text = 1 },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "2" }, .text = 2 },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "4" }, .text = 3 },
};

/// Run handler `n` of the root with its acts reporting `mask`; gives the holes it
/// called (bit f for hole f).
fn run(n: u32, mask: []const u8) u32 {
    CALLED = .{ 0, 0, 0, 0 };
    REPORT = mask;
    E.runActs(0, n, .{}, false);
    var got: u32 = 0;
    for (CALLED, 0..) |c, f| if (c > 0) {
        got |= @as(u32, 1) << @intCast(f);
    };
    return got;
}

fn bits(fs: []const u32) u32 {
    var m: u32 = 0;
    for (fs) |f| m |= @as(u32, 1) << @intCast(f);
    return m;
}

test "arms: `arm 5` refreshes the readers of the base and arm 1; no base report, a report past the table or a bad mask give the static set; an empty base and no arm call no hole; no base report turns off the edit reports (V1)" {
    var ops = OPS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    const all = bits(&.{ 1, 2, 3 });

    // Base and arm 1 ran: a and c, one set of both (`WPATHS`), b not called.
    try tt.expectEqual(bits(&.{ 1, 3 }), run(0, "5"));
    try tt.expectEqual(@as(usize, 2), E.Compiler.setIds(WP_SEEN).len);
    // The base alone; arm 0 alone with the base: its set, no join.
    try tt.expectEqual(bits(&.{1}), run(0, "1"));
    try tt.expectEqual(bits(&.{ 1, 2 }), run(0, "3"));
    // No base report (`arm 2`), no report, arm 2 of a 2-arm act (`arm 9`), bad masks: static.
    try tt.expectEqual(all, run(0, "2"));
    try tt.expectEqual(all, run(0, ""));
    try tt.expectEqual(all, run(0, "9"));
    try tt.expectEqual(all, run(0, "1x"));
    try tt.expectEqual(all, run(0, "99999999999999999999"));
    // An empty base and no arm ran: nothing wakes, no hole call.
    try tt.expectEqual(@as(u32, 0), run(1, "1"));
    try tt.expectEqual(bits(&.{3}), run(1, "5"));
    // The same mix again makes no new set: the join is the set kept.
    _ = run(0, "5");
    const j = WP_SEEN;
    _ = run(0, "5");
    try tt.expectEqual(j, WP_SEEN);

    // Edits: with the base report the second act still sees the edit set; without it
    // (a host that drops kind 10) the edit reports are off and the lists refresh in full.
    _ = run(2, "1");
    try tt.expect(EDITS_SEEN != 0);
    _ = run(2, "");
    try tt.expectEqual(@as(u64, 0), EDITS_SEEN);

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
