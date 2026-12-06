//! RX1: the raw text groups of the shared engine (compile.zig `rawGroup`, docs/BOINK_SPECS.md
//! "Raw text"): the text children of a `style` with a hole among them are one text write.
//! A fake host: a function is a number, a string is a slice of the test allocator.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("raw test: a path the test does not use");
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

/// Text hole `f` gives VALUE[f]; the host keeps the last text write and counts them.
var VALUE = [4][]const u8{ "", "red", "", "" };
var SHOWN: [64]u8 = undefined;
var SHOWN_LEN: usize = 0;
var WRITES: usize = 0;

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
        if (@TypeOf(out) != *TS or f == 0 or f > 3) unused();
        out.* = rocStr(VALUE[f]);
    }
    pub fn oom() noreturn {
        @panic("raw test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(_: TTemplate) void {}
    pub fn sendTemplate(_: u32, _: anytype) void {}
    pub fn clone(_: u32, _: u32, _: u32) void {}
    pub fn writeHole(_: u32, _: anytype, value: []const u8, _: bool) void {
        @memcpy(SHOWN[0..value.len], value);
        SHOWN_LEN = value.len;
        WRITES += 1;
    }
    pub fn writeStyle(_: u32, _: u32, _: anytype) void {
        unused();
    }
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

/// <style>#a { color: {1}{2} }</style>
const OPS = [_]TOp{
    .{ .code = compile.EL, .a = .{ .s = "style" }, .n = 4 },
    .{ .code = compile.TEXT, .a = .{ .s = "#a { color: " } },
    .{ .code = compile.TEXT_OF, .text = 1 },
    .{ .code = compile.TEXT_OF, .text = 2 },
    .{ .code = compile.TEXT, .a = .{ .s = " }" } },
};

test "RX1: the text children of a style with holes are one text, written once, the whole checked" {
    var ops = OPS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    _ = E.mountBlock(E.addTemplates(view), NONE, .root, "", 0, NONE);
    try tt.expectEqualStrings("#a { color: red }", SHOWN[0..SHOWN_LEN]);
    try tt.expectEqual(@as(usize, 1), WRITES);
    // Each hole of the group, then a value that would end the element: the whole text goes.
    for ([_][3][]const u8{
        .{ "red", " !x", "#a { color: red !x }" },
        .{ "blue", " !x", "#a { color: blue !x }" },
        .{ "</STYLE><b>", "", "" },
    }, 2..) |c, n| {
        VALUE = .{ "", c[0], c[1], "" };
        E.writeFrom(0);
        E.refreshAll(.full);
        try tt.expectEqualStrings(c[2], SHOWN[0..SHOWN_LEN]);
        try tt.expectEqual(n, WRITES);
    }

    E.removeRoot();
    E.devDeinit();
    E.BLOCKS.deinit(A);
    E.FREE_BLOCKS.deinit(A);
    E.ENV.deinit(A);
    E.STEPS.deinit(A);
    E.STEP_BYTES.deinit(A);
    E.SEL_OLD.deinit(A);
}
