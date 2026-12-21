//! Probe of the 0.0.8 stateful recursion design (docs/STATEFUL_RECURSION_DESIGN.md, section
//! 17). It tests the riskiest assumption of the design with the shared engine as it is, with
//! no change to it:
//!
//!   A recursive part is one body op list that a switch branch gives again at each level. The
//!   engine compiles it one time for each depth (not for each node). Its relative labels join to
//!   a named write base that grows by `kids[]` at each level, so each depth gets exact paths
//!   (`tree.kids[].kids[].v`). A write in a deep node then refreshes only that node: no hole of
//!   an ancestor, of a descendant or of another branch runs, and no list reconciles.
//!
//! The tree: W kids for each node, L levels (level 0 is the root node). A node's path is the
//! env (the item indexes of the recursive eaches); the fake host finds the node from it, as the
//! generated code will (`boink_rec_get`).
//!
//! Run (from the worktree root):
//!   tools/zig/zig test --dep boink_engine -Mroot=experiments/stateful-recursion/probe_test.zig \
//!     -Mboink_engine=hostlib/engine/root.zig

const std = @import("std");
const be = @import("boink_engine");
const compile = be.compile;
const Engine = be.Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("probe: a path the probe does not use");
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
/// `rc`: the references to a table the probe made (null: ops the probe owns).
const TTemplate = struct {
    ops: List(TOp),
    gates: List(u32) = .{},
    rc: ?*u32 = null,
    pub fn incref(t: TTemplate, n: isize) void {
        if (t.rc) |r| r.* += @intCast(n);
    }
    fn drop(t: TTemplate) void {
        const r = t.rc orelse return;
        r.* -= 1;
        if (r.* > 0) return;
        A.free(t.ops.items());
        A.destroy(r);
    }
};

// Functions: the switch key of the recursive site, the body table, a node's value, a node's
// kid keys, the write of a node's value, the append of a kid.
const F_SKEY: u32 = 1;
const F_BODY: u32 = 2;
const F_V: u32 = 3;
const F_KEYS: u32 = 4;
const F_SET: u32 = 5;
const F_ADD: u32 = 6;
const NF = 7;

const WIDTH = 3;
const LEVELS = 4;
/// Nodes of a full tree: 1 + 3 + 9 + 27, and room for added kids.
const MAXN = 64;

/// The tree: for each node id its value and its kid ids (node 0 is the root).
var VALS: [MAXN]u8 = undefined;
var KIDS: [MAXN][WIDTH + 2]u32 = undefined;
var NKIDS: [MAXN]u32 = undefined;
var NNODES: u32 = 0;
/// The kid keys of each node: a list of its own, so a caller may hold a parent's keys while it
/// calls a kid's (the debug check does).
var KEYBUF: [MAXN][WIDTH + 2]TS = undefined;
var NAMES: [MAXN][4]u8 = undefined;
var CALLS: [NF]u32 = @splat(0);

fn newNode(v: u8) u32 {
    const id = NNODES;
    NNODES += 1;
    VALS[id] = v;
    NKIDS[id] = 0;
    return id;
}

fn build(id: u32, level: u32, width: u32, levels: u32) void {
    if (level + 1 >= levels) return;
    for (0..width) |_| {
        const k = newNode('a');
        KIDS[id][NKIDS[id]] = k;
        NKIDS[id] += 1;
        build(k, level + 1, width, levels);
    }
}

/// The node of an env: the root, then a kid index for each level (`boink_rec_get`).
fn nodeOf(env: []const u64) u32 {
    var id: u32 = 0;
    for (env) |i| id = KIDS[id][@intCast(i)];
    return id;
}

fn made(ops: []const TOp) TTemplate {
    const o = A.dupe(TOp, ops) catch @panic("oom");
    const rc = A.create(u32) catch @panic("oom");
    rc.* = 1;
    return .{ .ops = .{ .elements_ptr = o.ptr, .length = o.len, .capacity_or_alloc_ptr = o.len }, .rc = rc };
}

/// The body of one level, with relative labels only (the same op list at every level):
/// `<li on click n.v, on add n.kids>{n.v} {#each n.kids (stored)} base(n: n.kids[]) {switch: body} {/each}</li>`.
fn bodyTable() TTemplate {
    return made(&.{
        .{ .code = compile.EL, .n = 2, .a = .{ .s = "li" } },
        .{ .code = compile.ON, .a = .{ .s = "click n.v" }, .act = F_SET },
        .{ .code = compile.ON, .a = .{ .s = "add n.kids" }, .act = F_ADD },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "n.v" }, .text = F_V },
        .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "=" } },
        .{ .code = compile.EACH, .b = .{ .s = "n.kids" }, .keys = F_KEYS },
        // The next level: the base of `n` joins `kids[]` (the kid is the new `n`).
        .{ .code = compile.KEYED, .a = .{ .s = "\x02n:n.kids[]" } },
        // The recursive site: a remount switch (`n` 1) whose key reads a path no write names.
        .{ .code = compile.SWITCH, .n = 1, .b = .{ .s = "n.@rec" }, .text = F_SKEY, .branch = F_BODY },
    });
}

/// The root: the base of `n` at `/tree`, then the site of level 0.
const ROOT = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "ul" } },
    .{ .code = compile.KEYED, .a = .{ .s = "\x02n:/tree" } },
    .{ .code = compile.SWITCH, .n = 1, .b = .{ .s = "n.@rec" }, .text = F_SKEY, .branch = F_BODY },
};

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
    pub const debug = true;
    pub const counters = false;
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
    pub fn callErased(f: u32, out: *anyopaque, arg: *const CallArg) void {
        CALLS[f] += 1;
        const env = arg.env.items();
        switch (f) {
            F_BODY => {
                dropStr(arg.ev);
                @as(*TTemplate, @ptrCast(@alignCast(out))).* = bodyTable();
            },
            F_SKEY => @as(*TS, @ptrCast(@alignCast(out))).* = .{ .s = "r" },
            F_V => {
                const id = nodeOf(env);
                @as(*TS, @ptrCast(@alignCast(out))).* = .{ .s = (&VALS[id])[0..1] };
            },
            F_KEYS => {
                const id = nodeOf(env);
                for (0..NKIDS[id]) |k| {
                    const kid = KIDS[id][k];
                    NAMES[kid] = .{ 'k', '0' + @as(u8, @intCast(kid / 10)), '0' + @as(u8, @intCast(kid % 10)), 0 };
                    KEYBUF[id][k] = .{ .s = NAMES[kid][0..3] };
                }
                @as(*KeyList, @ptrCast(@alignCast(out))).* = .{ .elements_ptr = &KEYBUF[id], .length = NKIDS[id], .capacity_or_alloc_ptr = NKIDS[id] };
            },
            F_SET => VALS[nodeOf(env)] = 'z',
            F_ADD => {
                const id = nodeOf(env);
                const k = newNode('n');
                KIDS[id][NKIDS[id]] = k;
                NKIDS[id] += 1;
            },
            else => unused(),
        }
    }
    pub fn dropTable(t: TTemplate) void {
        t.drop();
    }
    pub fn oom() noreturn {
        @panic("probe: out of memory");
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

const E = Engine(H);

/// The body block of the node at `path` (level 0: the root's switch part).
fn blockOf(path: []const u32) u32 {
    // Root block 0, slot 0: the switch of level 0; its part is the body of the root node.
    var b = E.blk(0).slots[0].kids.items[0];
    for (path) |i| {
        // The body's slot 0 is the each; its item i holds the switch (slot 0), whose part is the body.
        const item = E.blk(b).slots[0].kids.items[i];
        b = E.blk(item).slots[0].kids.items[0];
    }
    return b;
}

fn fire(path: []const u32, h: u32) [NF]u32 {
    CALLS = @splat(0);
    E.runActs(blockOf(path), h, .{}, false);
    return CALLS;
}

/// The debug check over the whole tree: every hole is called again and compared with its
/// cell, and every list's keys with its blocks. "" when nothing is stale.
fn law() []const u8 {
    E.REPORT.clearRetainingCapacity();
    E.CHECK = true;
    defer E.CHECK = false;
    E.writeFrom(0);
    E.refreshAll(.select);
    return E.REPORT.items;
}

/// The read paths of the hole of the body block at `path` (the text of its read set).
fn readsOf(buf: *std.ArrayList(u8), path: []const u32) ![]const u8 {
    buf.clearRetainingCapacity();
    const t = E.tmpl(E.blk(blockOf(path)).tmpl);
    try E.Compiler.readText(A, t.holes[0].deps, buf);
    return buf.items;
}

fn cleanup() void {
    E.removeRoot();
    for (E.SWITCH.items) |e| if (e.child != NONE) e.lowered.drop();
    E.devDeinit();
    if (E.ENV_LIST.elements_ptr != null) E.ENV_LIST.decref(0);
    E.ENV_LIST = .{};
    E.ENV_OK = false;
    inline for (.{ &E.BLOCKS, &E.FREE_BLOCKS, &E.ENV, &E.STEPS, &E.STEP_BYTES, &E.SEL_OLD, &E.REPORT }) |l| {
        l.deinit(A);
        l.* = .empty;
    }
    E.Compiler.freePaths(A);
}

test "stateful recursion probe: one compile per depth, exact paths per depth, a deep write refreshes only its node" {
    defer cleanup();
    NNODES = 0;
    _ = newNode('a');
    build(0, 0, WIDTH, LEVELS);
    try tt.expectEqual(@as(u32, 40), NNODES);

    var o = ROOT;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    CALLS = @splat(0);
    E.STAT_COMPILES = 0;
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);

    // Q1: 40 nodes mount; the body compiles one time for each of the 4 depths, not 40 times.
    try tt.expectEqual(@as(u32, 40), CALLS[F_V]);
    try tt.expectEqual(@as(u32, LEVELS), E.STAT_COMPILES);
    try tt.expectEqual(@as(u32, LEVELS), CALLS[F_BODY]);

    // Q2: the labels of each depth are exact paths.
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(A);
    try tt.expectEqualStrings("tree.v", try readsOf(&buf, &.{}));
    try tt.expectEqualStrings("tree.kids[].v", try readsOf(&buf, &.{1}));
    try tt.expectEqualStrings("tree.kids[].kids[].kids[].v", try readsOf(&buf, &.{ 2, 1, 0 }));

    // Q3: a write of `v` in a node of depth 3: its hole only. No keys call, no other hole.
    const c3 = fire(&.{ 2, 1, 0 }, 0);
    try tt.expectEqual(@as(u32, 1), c3[F_V]);
    try tt.expectEqual(@as(u32, 0), c3[F_KEYS]);
    try tt.expectEqual(@as(u8, 'z'), VALS[nodeOf(&.{ 2, 1, 0 })]);
    try tt.expectEqualStrings("z", E.blk(blockOf(&.{ 2, 1, 0 })).cells[0].text.items);
    try tt.expectEqualStrings("", law());

    // Q4: a write in a node of depth 1, which has 3 + 9 nodes below it: its hole only.
    const c1 = fire(&.{1}, 0);
    try tt.expectEqual(@as(u32, 1), c1[F_V]);
    try tt.expectEqual(@as(u32, 0), c1[F_KEYS]);
    try tt.expectEqualStrings("", law());

    // Q5: a write of the root node's value: its hole only (the paths below it are longer).
    const c0 = fire(&.{}, 0);
    try tt.expectEqual(@as(u32, 1), c0[F_V]);
    try tt.expectEqual(@as(u32, 0), c0[F_KEYS]);
    try tt.expectEqualStrings("", law());

    // Q6: a kid added to a node of depth 2 (a write of its whole list, `n.kids`, with no item
    // segment): the subtree of that node and nothing else. Keys: its list, the lists of its 3
    // kids (the write may have changed them), the new kid's list. Holes: the 3 kids and the new
    // kid; not the node's own `v`, no ancestor, no other branch. The new kid mounts with the
    // cached template of depth 3 (no compile).
    E.STAT_COMPILES = 0;
    const ca = fire(&.{ 0, 2 }, 1);
    try tt.expectEqual(@as(u32, 1 + 3 + 1), ca[F_KEYS]);
    try tt.expectEqual(@as(u32, 3 + 1), ca[F_V]);
    try tt.expectEqual(@as(u32, 0), E.STAT_COMPILES);
    try tt.expectEqual(@as(usize, 4), E.blk(blockOf(&.{ 0, 2 })).slots[0].kids.items.len);
    try tt.expectEqualStrings("", law());

    // Q7: a kid added past the depth of the first mount (depth 4): one new compile.
    const cd = fire(&.{ 0, 2, 3 }, 1);
    try tt.expectEqual(@as(u32, 1), cd[F_V]);
    try tt.expectEqual(@as(u32, 1), E.STAT_COMPILES);
    try tt.expectEqualStrings("tree.kids[].kids[].kids[].kids[].v", try readsOf(&buf, &.{ 0, 2, 3, 0 }));
    try tt.expectEqualStrings("", law());
}

/// The path of depth `d` in a chain: `d` zeros.
const ZEROS: [64]u32 = @splat(0);

test "stateful recursion probe, depth: a chain of 48 nodes stays correct past the 63 read bits and the 256-byte path; exact up to there" {
    defer cleanup();
    NNODES = 0;
    _ = newNode('a');
    build(0, 0, 1, 48);
    try tt.expectEqual(@as(u32, 48), NNODES);
    var o = ROOT;
    const view: TTemplate = .{ .ops = .{ .elements_ptr = &o, .length = o.len, .capacity_or_alloc_ptr = o.len } };
    const root = E.addTemplates(view);
    E.STAT_COMPILES = 0;
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    try tt.expectEqual(@as(u32, 48), E.STAT_COMPILES);
    // D1: depth 10 is exact: one hole.
    try tt.expectEqual(@as(u32, 1), fire(ZEROS[0..10], 0)[F_V]);
    try tt.expectEqualStrings("", law());
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(A);
    // D2: the read paths per depth, and where they stop being exact.
    for ([_]usize{ 15, 19, 20, 21, 25, 34, 35, 36, 40, 47 }) |d| {
        const c = fire(ZEROS[0..d], 0);
        std.debug.print("depth {d}: {d} value holes called, {d} keys calls; read set of its hole: {s}\n", .{ d, c[F_V], c[F_KEYS], (try readsOf(&buf, ZEROS[0..d]))[0..@min(buf.items.len, 60)] });
        try tt.expectEqualStrings("", law());
    }
    std.debug.print("read paths of the app: {d}\n", .{E.Compiler.readPaths()});
}
