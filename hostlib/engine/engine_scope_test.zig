//! Tests of op KEYED with `n` 0 and no label mark in the shared engine (C1,
//! docs/BOINK_CONSOLIDATE.md): a plain scope, no slot and no block of its own.
//! A fake host: a function is a number, a string is a slice of the test allocator.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("scope test: a path the test does not use");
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

/// Text hole `f` (1 or 2) gives VALUE[f]; the host keeps the last write of each in SHOWN[f].
var VALUE = [3][]const u8{ "", "a0", "b0" };
var SHOWN = [3][]const u8{ "", "", "" };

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
    pub const debug = false;
    pub const dev = true;
    pub const check_default = false;
    pub const style_groups = true;
    pub const mount_writes_false = false;
    pub const hint_quiet = "";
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
        if (@TypeOf(out) != *TS or f == 0 or f > 2) unused();
        out.* = rocStr(VALUE[f]);
    }
    pub fn oom() noreturn {
        @panic("scope test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(_: TTemplate) void {}
    pub fn sendTemplate(_: u32, _: anytype) void {}
    pub fn clone(_: u32, _: u32, _: u32) void {}
    pub fn writeHole(_: u32, h: anytype, _: []const u8, _: bool) void {
        SHOWN[h.f] = VALUE[h.f];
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

/// <div> in op 7 "a": <p>{1}</p>, in op 7 "b": <p>{2}</p> </div>; both ops have `n` 0 and no label mark.
const OPS = [_]TOp{
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "div" } },
    .{ .code = compile.KEYED, .a = .{ .s = "a" } },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .text = 1 },
    .{ .code = compile.KEYED, .a = .{ .s = "b" } },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.TEXT_OF, .text = 2 },
};

/// The live block that holds the hole of function `f`.
fn blockOf(f: u32) ?u32 {
    for (E.BLOCKS.items, 0..) |b, i| {
        if (!b.live) continue;
        for (E.tmpl(b.tmpl).holes) |h| if (h.f == f) return @intCast(i);
    }
    return null;
}

test "op KEYED with n 0 and no label mark is a plain scope: no slot, and a write in one such scope refreshes the holes of its sibling (C1)" {
    var ops = OPS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
    try tt.expectEqualStrings("b0", SHOWN[2]);

    // A write from the block of hole 1 (scope "a") reaches hole 2 (scope "b").
    VALUE = .{ "", "a1", "b1" };
    E.writeFrom(blockOf(1) orelse return error.NoBlock);
    E.refreshAll(.full);
    try tt.expectEqualStrings("a1", SHOWN[1]);
    try tt.expectEqualStrings("b1", SHOWN[2]);

    // One template, no slot, one block: the holes are the root's.
    try tt.expectEqual(@as(u32, 1), E.LIVE_TMPLS);
    try tt.expectEqual(@as(usize, 0), E.tmpl(root).slots.len);
    try tt.expectEqual(@as(usize, 2), E.tmpl(root).holes.len);
    try tt.expectEqual(@as(u32, 1), E.LIVE);

    E.removeRoot();
    try tt.expectEqual(@as(u32, 0), E.LIVE);
    E.devDeinit();
    E.BLOCKS.deinit(A);
    E.FREE_BLOCKS.deinit(A);
    E.ENV.deinit(A);
    E.STEPS.deinit(A);
    E.STEP_BYTES.deinit(A);
    E.SEL_OLD.deinit(A);
}
