//! T1 (docs/RENDER_VALUE_DESIGN.md 14): the derive child form (op DERIVE, `n` 0) on the TREE
//! output that DVUI, macOS, Android and iOS use. `engine_derive_test.zig` runs it on the HTML
//! output only. A recording host (as the macOS adapter records): the first mount, a write that
//! keeps the value, a new value of the same shape (nodes kept), a new shape (the child is
//! removed and mounted again), the drop of the block, and the D15 rule (a static attribute
//! whose name is not a name is left out, and `compile.refused` tells it).
//! A function is a number; a table is a slice of the test allocator (a table that is not
//! dropped is a leak).

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("derive tree test: a path the test does not use");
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
const TTemplate = struct {
    ops: List(TOp),
    gates: List(u32) = .{},
    rc: ?*u32 = null,
    pub fn incref(t: TTemplate, amount: isize) void {
        if (t.rc) |r| r.* += @intCast(amount);
    }
    fn drop(t: TTemplate) void {
        const r = t.rc orelse return;
        r.* -= 1;
        if (r.* > 0) return;
        A.free(t.ops.items());
        A.destroy(r);
    }
};

const F_TITLE = 1;
const F_READ = 2000;
const F_FLAG = 3000;
/// A derive of the child form: F_CHILD + 1 + the value it holds (F_CHILD: none yet).
const F_CHILD = 4000;

/// The model: the derived value is LEFT, the title is TITLE. LABEL is the static text of the child.
var LEFT: u32 = 2;
var TITLE: []const u8 = "t0";
var LABEL: []const u8 = "left";
var DERIVES: u32 = 0;
var TABLES: u32 = 0;
/// The last text written at each node handle.
var SHOWN: [64][]const u8 = @splat("");
var BUF: [64][16]u8 = undefined;
/// The names of the attributes that the host got in TEMPLATE records, and the lines of `refused`.
var ATTRS: std.ArrayList(u8) = .empty;
var REFUSED_N: u32 = 0;
var REFUSED_LAST: [64]u8 = undefined;
var REFUSED_LEN: usize = 0;

/// The records the host got.
const Kind = enum { template, clone, text, remove };
const Ev = struct { kind: Kind, a: u32 = 0 };
var EVS: [512]Ev = undefined;
var NEV: usize = 0;

fn ev(kind: Kind, a: u32) void {
    EVS[NEV] = .{ .kind = kind, .a = a };
    NEV += 1;
}

/// The records of `kind` since record `from`.
fn countSince(from: usize, kind: Kind) usize {
    var n: usize = 0;
    for (EVS[from..NEV]) |e| {
        if (e.kind == kind) n += 1;
    }
    return n;
}

fn childTable(held: u32) TTemplate {
    DERIVES += 1;
    if (held != F_CHILD and held - F_CHILD - 1 == LEFT) return .{ .ops = .{} };
    TABLES += 1;
    const ops = A.alloc(TOp, 9) catch @panic("oom");
    ops[0] = .{ .code = compile.DERIVE, .branch = F_CHILD + 1 + LEFT };
    ops[1] = .{ .code = compile.EL, .n = 3, .a = .{ .s = "p" } };
    ops[2] = .{ .code = compile.STATIC, .a = .{ .s = "class" }, .b = .{ .s = "row" } };
    // The dropped handler of `View.stateless` (D8): a name with spaces.
    ops[3] = .{ .code = compile.STATIC, .a = .{ .s = "onclick left out: {@render} has no state" } };
    ops[4] = .{ .code = compile.TEXT_OF, .text = F_READ + LEFT };
    ops[5] = .{ .code = compile.TEXT, .a = .{ .s = LABEL } };
    ops[6] = .{ .code = compile.SHOW, .text = F_FLAG + LEFT };
    ops[7] = .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } };
    ops[8] = .{ .code = compile.TEXT_OF, .text = F_READ + LEFT };
    const rc = A.create(u32) catch @panic("oom");
    rc.* = 1;
    return .{ .ops = .{ .elements_ptr = ops.ptr, .length = ops.len, .capacity_or_alloc_ptr = ops.len }, .rc = rc };
}

const EMPTY_STR = TS{};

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

    pub const output = compile.Output.tree;
    pub const gates = false;
    pub const sets = true;
    pub const debug = true;
    pub const dev = true;
    pub const check_default = true;
    pub const style_groups = false;
    pub const mount_writes_false = false;
    pub const empty_str = &EMPTY_STR;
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
            if (f < F_CHILD) unused();
            out.* = childTable(f);
        } else if (@TypeOf(out) == *TS) {
            var b: [16]u8 = undefined;
            out.* = rocStr(if (f == F_TITLE) TITLE else if (f >= F_FLAG) (if (f - F_FLAG > 2) "y" else "") else std.fmt.bufPrint(&b, "left {d}", .{f - F_READ}) catch unreachable);
        } else unused();
    }
    pub fn dropTable(t: TTemplate) void {
        t.drop();
    }
    pub fn oom() noreturn {
        @panic("derive tree test: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        @panic(msg);
    }

    pub fn lowered(_: TTemplate) void {}
    pub fn dropLowered(t: TTemplate) void {
        t.drop();
    }
    pub fn sendTemplate(ti: u32, t: anytype) void {
        ev(.template, ti);
        for (t.attrs) |*a| {
            ATTRS.appendSlice(A, slice(a.name)) catch oom();
            ATTRS.append(A, ';') catch oom();
        }
    }
    pub fn clone(ti: u32, _: u32, _: u32) void {
        ev(.clone, ti);
    }
    pub fn writeHole(handle: u32, _: anytype, value: []const u8, _: bool) void {
        const n = @min(value.len, 16);
        @memcpy(BUF[handle][0..n], value[0..n]);
        SHOWN[handle] = BUF[handle][0..n];
        ev(.text, handle);
    }
    pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
    pub fn on(_: u32, _: anytype, _: u32) void {}
    pub fn sub(_: u32, _: anytype, _: u32) void {}
    pub fn unsub(_: u32, _: u32) void {}
    pub fn move(_: u32, _: u32) void {}
    pub fn remove(i: u32) void {
        ev(.remove, i);
    }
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

fn tellRefused(what: []const u8, name: []const u8, _: []const u8) void {
    REFUSED_N += 1;
    if (!std.mem.eql(u8, what, "the attribute name")) return;
    REFUSED_LEN = @min(name.len, REFUSED_LAST.len);
    @memcpy(REFUSED_LAST[0..REFUSED_LEN], name[0..REFUSED_LEN]);
}

fn write(root: u32, n: u32) void {
    E.DEPS = E.Compiler.writeMask(E.tmpl(root).handlers[n].deps);
    E.writeFrom(0);
    E.refreshAll(.full);
}

fn reset() void {
    LEFT = 2;
    TITLE = "t0";
    LABEL = "left";
    DERIVES = 0;
    TABLES = 0;
    NEV = 0;
    REFUSED_N = 0;
    REFUSED_LEN = 0;
    ATTRS.clearRetainingCapacity();
    SHOWN = @splat("");
    E.REPORT.clearRetainingCapacity();
}

fn cleanup() void {
    E.removeRoot();
    for (E.SWITCH.items) |e| if (e.child != NONE) e.lowered.drop();
    E.devDeinit();
    E.ENV_OK = false;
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
    E.REPORT.deinit(A);
    E.REPORT = .empty;
    ATTRS.deinit(A);
    ATTRS = .empty;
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

fn kidOf() u32 {
    return E.blk(0).slots[0].kids.items[0];
}

/// The handle of the text node of hole `hole` of the child of the root's derive.
fn childHandle(hole: usize) u32 {
    const kid = kidOf();
    return E.blk(kid).base + E.tmpl(E.blk(kid).tmpl).holes[hole].ref;
}

test "T1: the derive child form on the tree output: mount, same value, same shape, new shape, drop; D15" {
    reset();
    defer cleanup();
    compile.refused = &tellRefused;
    defer compile.refused = null;
    E.CHECK = false;
    defer E.CHECK = true;
    var o = childOps();
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);

    // The first mount: the root and the child are sent and cloned once each.
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    try tt.expectEqual(@as(usize, 2), countSince(0, .template));
    try tt.expectEqual(@as(usize, 2), countSince(0, .clone));
    try tt.expectEqual(@as(usize, 0), countSince(0, .remove));
    try tt.expectEqualStrings("left 2", SHOWN[childHandle(0)]);
    // D15: the child got the class and not the dropped handler, and `refused` told it once.
    try tt.expect(std.mem.indexOf(u8, ATTRS.items, "class;") != null);
    try tt.expect(std.mem.indexOf(u8, ATTRS.items, "onclick") == null);
    try tt.expectEqual(@as(u32, 1), REFUSED_N);
    try tt.expectEqualStrings("onclick left out: {@render} has no state", REFUSED_LAST[0..REFUSED_LEN]);
    const kid0 = kidOf();
    const ct0 = E.blk(kid0).tmpl;
    const compiles = E.STAT_COMPILES;

    // A write that keeps the value: the derive runs, no record at all.
    var at = NEV;
    write(root, 0);
    try tt.expectEqual(@as(u32, 2), DERIVES);
    try tt.expectEqual(at, NEV);

    // A write of the title: only its hole is written.
    TITLE = "t1";
    write(root, 1);
    try tt.expectEqual(at + 1, NEV);
    try tt.expectEqual(Kind.text, EVS[at].kind);

    // The value is 3, the same shape: the child keeps its nodes and template (no compile,
    // no remove); the hole is written, the show part is sent and mounts (one template, one clone).
    LEFT = 3;
    at = NEV;
    write(root, 0);
    try tt.expectEqual(kid0, kidOf());
    try tt.expectEqual(compiles, E.STAT_COMPILES);
    try tt.expectEqual(@as(usize, 0), countSince(at, .remove));
    try tt.expectEqual(@as(usize, 1), countSince(at, .template));
    try tt.expectEqual(@as(usize, 1), countSince(at, .clone));
    try tt.expectEqualStrings("left 3", SHOWN[childHandle(0)]);

    // 4: the part is mounted, so only hole writes.
    LEFT = 4;
    at = NEV;
    write(root, 0);
    try tt.expectEqual(kid0, kidOf());
    try tt.expect(NEV > at);
    try tt.expectEqual(NEV - at, countSince(at, .text));
    try tt.expectEqualStrings("left 4", SHOWN[childHandle(0)]);

    // A new static text is a new shape: the child is removed, compiled and mounted again.
    LABEL = "to do";
    LEFT = 5;
    at = NEV;
    write(root, 0);
    try tt.expectEqual(compiles + 1, E.STAT_COMPILES);
    try tt.expect(ct0 != E.blk(kidOf()).tmpl);
    try tt.expect(countSince(at, .remove) >= 1);
    try tt.expect(countSince(at, .template) >= 1);
    try tt.expect(countSince(at, .clone) >= 2);
    try tt.expectEqualStrings("left 5", SHOWN[childHandle(0)]);
    // The new template is left clean by D15 too.
    try tt.expectEqual(@as(u32, 2), REFUSED_N);

    // The drop: the block and its child are removed and freed (the allocator reports a leak
    // of a table that stays).
    at = NEV;
    E.removeRoot();
    try tt.expect(countSince(at, .remove) >= 1);
    try tt.expectEqual(@as(u32, 0), E.LIVE);
}
