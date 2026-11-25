//! Tests of an unlabelled `each_with` (op EACH_SEL with `n` 1) in the shared engine (C2,
//! docs/BOINK_CONSOLIDATE.md): no fingerprint call; a write that reaches it refreshes every item.
//! A fake host: a function is a number, a string is a slice of the test allocator.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("each_with test: a path the test does not use");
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
        /// The env of an item: a view of the engine's slice, owned by the engine.
        pub fn fromSlice(s: []const T, _: anytype) L {
            return .{ .elements_ptr = @constCast(s.ptr), .length = s.len, .capacity_or_alloc_ptr = s.len };
        }
        pub fn incref(_: L, _: usize) void {}
        pub fn decref(_: L, _: anytype) void {}
    };
}

const TOp = struct { code: u8, n: u32 = 0, a: TS = .{}, b: TS = .{}, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
const TTemplate = struct { ops: List(TOp), gates: List(u32) = .{} };

/// Function numbers: the row text, the keys, the watched hole of the each.
const F_ROW = 1;
const F_KEYS = 2;
const F_WATCH = 3;

/// A fake host; `sets` builds the engine with read and write sets.
fn Fake(comptime with_sets: bool) type {
    return struct {
        /// The shared state that every row shows, and the value of the watched hole.
        pub var SHARED: []const u8 = "a";
        pub var WATCH: []const u8 = "";
        /// The last text written at each node handle.
        pub var SHOWN: [64][]const u8 = @splat("");
        var KEYS = [_]TS{ .{ .s = "r1" }, .{ .s = "r2" }, .{ .s = "r3" } };

        pub const H = struct {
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
            pub const sets = with_sets;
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
            pub fn dropKeys(_: KeyList) void {}
            pub fn callErased(f: u32, out: anytype, _: anytype) void {
                if (@TypeOf(out) == *KeyList) {
                    if (f != F_KEYS) unused();
                    out.* = .{ .elements_ptr = &KEYS, .length = KEYS.len, .capacity_or_alloc_ptr = KEYS.len };
                } else if (@TypeOf(out) == *TS) {
                    out.* = rocStr(switch (f) {
                        F_ROW => SHARED,
                        F_WATCH => WATCH,
                        else => unused(),
                    });
                } else unused();
            }
            pub fn oom() noreturn {
                @panic("each_with test: out of memory");
            }
            pub fn fail(comptime msg: []const u8) noreturn {
                @panic(msg);
            }

            pub fn lowered(_: TTemplate) void {}
            pub fn dropLowered(_: TTemplate) void {}
            pub fn sendTemplate(_: u32, _: anytype) void {}
            pub fn clone(_: u32, _: u32, _: u32) void {}
            pub fn writeHole(handle: u32, h: anytype, _: []const u8, _: bool) void {
                if (h.f == F_ROW) SHOWN[handle] = SHARED;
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
    };
}

/// <ul> an unlabelled `each_with` (keys F_KEYS, watched hole F_WATCH) of <li>{F_ROW}</li> </ul>.
const OPS = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "ul" } },
    .{ .code = compile.EACH_SEL, .n = 1, .keys = F_KEYS, .text = F_WATCH },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.TEXT_OF, .text = F_ROW },
};

/// A row writes the shared state; every row must show the new value.
fn rowWriteOfShared(comptime with_sets: bool) !void {
    const F = Fake(with_sets);
    const E = Engine(F.H);
    var ops = OPS;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &ops, .length = ops.len, .capacity_or_alloc_ptr = ops.len } };
    const root = E.addTemplates(view);
    try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));

    // The row blocks and the handles of their text holes.
    var rows: [3]u32 = undefined;
    var n: usize = 0;
    for (E.BLOCKS.items, 0..) |b, i| if (b.live and b.kind == .item) {
        rows[n] = @intCast(i);
        n += 1;
    };
    try tt.expectEqual(@as(usize, 3), n);
    var handles: [3]u32 = undefined;
    for (rows, &handles) |r, *h| h.* = E.blk(r).base + E.tmpl(E.blk(r).tmpl).holes[0].ref;
    for (handles) |h| try tt.expectEqualStrings("a", F.SHOWN[h]);

    // A handler of row r2 writes the shared state (all: no labels). The watched hole stays "" (no fingerprint).
    F.SHARED = "b";
    E.writeFrom(rows[1]);
    E.refreshAll(.full);
    for (handles) |h| try tt.expectEqualStrings("b", F.SHOWN[h]);

    // The same after a root write.
    F.SHARED = "c";
    E.writeFrom(0);
    E.refreshAll(.full);
    for (handles) |h| try tt.expectEqualStrings("c", F.SHOWN[h]);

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

test "an unlabelled each_with with no sets: a row write of the shared state shows in every row (C2)" {
    try rowWriteOfShared(false);
}

test "an unlabelled each_with with sets (all): a row write of the shared state shows in every row (C2)" {
    try rowWriteOfShared(true);
}
