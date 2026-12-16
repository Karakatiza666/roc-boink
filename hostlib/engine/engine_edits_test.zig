//! Tests of several edit reports in one handler (ED1, docs/BOINK_WRITES.md 3.4). The
//! reports are applied in order, each with the indexes of the list at its moment, but a new
//! item's keys and holes read the model after the handler, which has only the final list.
//! So a report that mounts must be the last that inserts, removes or moves; else the each
//! reconciles in full (one keys call). Before ED1 an append then a prepend mounted the
//! appended item with the key and content of the final list at its report's index.
//! Combinations: append then prepend, remove then insert, swap then append, insert then
//! move then swap, two prepends then a remove and an update, append then a report that does
//! not fit, a report plus a plain write of another field, reports on two lists in one
//! handler; one report keeps its one range call. Content and keys are checked by the debug
//! check after each step.
//!
//! A fake host: a function is a number, a string a slice. The model is two lists of letters
//! (`rows`, `cols`) and a letter `tag`; an item's hole shows its row's letter.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("edits test: a path the test does not use");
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

// Holes: the keys of rows and of cols, an item's letter in each, the tag. One act runs the
// steps the test set (`STEPS`).
const F_KEYS: u32 = 1;
const F_CKEYS: u32 = 2;
const F_N: u32 = 3;
const F_CN: u32 = 4;
const F_TAG: u32 = 5;
const F_ACT: u32 = 6;
/// Not a function: the range calls of the keys holes (an edit report that mounts).
const F_RANGE: u32 = 7;
const NF = 8;

/// <div [rows] [rows cols] [rows, tag]> {tag} {#each rows}<li>{r.n}</li>{/each} {#each cols}<b>{c.n}</b>{/each} </div>
const ROOT = [_]TOp{
    .{ .code = compile.EL, .n = 3, .a = .{ .s = "div" } },
    .{ .code = compile.ON, .a = .{ .s = "rows =/rows" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "both =/rows =/cols" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "tag =/rows /tag" }, .act = F_ACT },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/tag" }, .text = F_TAG },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "=" } },
    .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.n" }, .text = F_N },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "=" } },
    .{ .code = compile.EACH, .b = .{ .s = "/cols" }, .keys = F_CKEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/cols.n" }, .text = F_CN },
};

const H_ROWS = 0;
const H_BOTH = 1;
const H_TAG = 2;

/// One edit of the handler: the list (0 rows, 1 cols), the edit, its numbers. The act
/// changes the list and reports, as boink's code does.
const Step = struct { list: u8 = 0, op: enum { append, prepend, insert, remove, swap, move, update, tag }, a: usize = 0, b: usize = 0 };

const LETTERS = "abcdefghijklmnopqrstuvwxyz";

fn Fake(comptime host: u8) type {
    return struct {
        pub var L: [2][16]u8 = undefined;
        pub var N: [2]usize = .{ 0, 0 };
        pub var TAG: u8 = 'a';
        pub var NEXT: u8 = 'a';
        pub var STEPS: []const Step = &.{};
        pub var KEYS: [16]TS = undefined;
        pub var CALLS: [NF]u32 = @splat(0);

        pub fn set(comptime rows: []const u8, comptime cols: []const u8) void {
            @memcpy(L[0][0..rows.len], rows);
            N[0] = rows.len;
            @memcpy(L[1][0..cols.len], cols);
            N[1] = cols.len;
            NEXT = 'm';
        }

        fn insert(l: usize, at: usize, ch: u8) void {
            var n = N[l];
            while (n > at) : (n -= 1) L[l][n] = L[l][n - 1];
            L[l][at] = ch;
            N[l] += 1;
        }

        fn fresh() u8 {
            NEXT += 1;
            return NEXT - 1;
        }

        fn letter(ch: u8) []const u8 {
            const k = ch - 'a';
            return LETTERS[k .. k + 1];
        }

        fn report(op: []const u8, comptime fmt: []const u8, args: anytype) void {
            var buf: [32]u8 = undefined;
            E.addEdit(op, std.fmt.bufPrint(&buf, fmt, args) catch unreachable);
        }

        fn run(s: Step) void {
            const l = s.list;
            switch (s.op) {
                .append => {
                    insert(l, N[l], fresh());
                    report("append", "1", .{});
                },
                .prepend => {
                    insert(l, 0, fresh());
                    report("prepend", "1", .{});
                },
                .insert => {
                    insert(l, s.a, fresh());
                    report("insert", "{d} 1", .{s.a});
                },
                .remove => {
                    // Past the end: the list stays (the report does not fit).
                    if (s.a < N[l]) {
                        for (s.a..N[l] - 1) |n| L[l][n] = L[l][n + 1];
                        N[l] -= 1;
                    }
                    report("remove", "{d}", .{s.a});
                },
                .swap => {
                    std.mem.swap(u8, &L[l][s.a], &L[l][s.b]);
                    report("swap", "{d} {d}", .{ s.a, s.b });
                },
                .move => {
                    const ch = L[l][s.a];
                    for (s.a..N[l] - 1) |n| L[l][n] = L[l][n + 1];
                    N[l] -= 1;
                    insert(l, s.b, ch);
                    report("move", "{d} {d}", .{ s.a, s.b });
                },
                // The key is the letter: the item stays as it is; the report refreshes it.
                .update => report("update", "{d}", .{s.a}),
                .tag => TAG += 1,
            }
        }

        fn keysOf(out: *anyopaque, l: usize, env: []const u64) void {
            const ks: *H.KeyList = @ptrCast(@alignCast(out));
            var at: usize = 0;
            var k: usize = N[l];
            if (env.len == 2) {
                at = @intCast(env[0]);
                k = @intCast(env[1]);
                if (at + k > N[l]) k = N[l] -| at;
            } else if (env.len != 0) unused();
            for (0..k) |j| KEYS[j] = .{ .s = letter(L[l][at + j]) };
            ks.* = .{ .elements_ptr = &KEYS, .length = k, .capacity_or_alloc_ptr = k };
        }

        fn itemOf(out: *anyopaque, l: usize, env: []const u64) void {
            const at: usize = @intCast(env[env.len - 1]);
            @as(*TS, @ptrCast(@alignCast(out))).* = H.rocStr(if (at < N[l]) letter(L[l][at]) else "?");
        }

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
            pub const roc_host: u8 = host;
            pub const gpa = A;

            pub const output = compile.Output.html;
            pub const gates = false;
            pub const sets = true;
            pub const debug = true;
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
                    F_KEYS, F_CKEYS => {
                        if (env.len == 2) CALLS[F_RANGE] += 1;
                        keysOf(out, f - F_KEYS, env);
                    },
                    F_N => itemOf(out, 0, env),
                    F_CN => itemOf(out, 1, env),
                    F_TAG => @as(*TS, @ptrCast(@alignCast(out))).* = rocStr(letter(TAG)),
                    F_ACT => for (STEPS) |s| run(s),
                    else => unused(),
                }
            }
            pub fn oom() noreturn {
                @panic("edits test: out of memory");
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
        pub const E = Engine(H);

        var VIEW: TTemplate = undefined;

        pub fn start() !void {
            const own = try A.dupe(TOp, &ROOT);
            VIEW = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
            const rt = E.addTemplates(VIEW);
            try tt.expectEqual(@as(u32, 0), E.mountBlock(rt, NONE, .root, "", 0, NONE));
        }

        /// Run handler `h` of the root with `steps`: the calls by function.
        pub fn fire(h: u32, steps: []const Step) [NF]u32 {
            STEPS = steps;
            CALLS = @splat(0);
            E.STAT_REINDEX = 0;
            E.runActs(0, h, .{}, false);
            return CALLS;
        }

        /// The debug check over the whole tree (every hole and keys call compared with what
        /// is shown): "" when the tree is right.
        pub fn law() []const u8 {
            E.REPORT.clearRetainingCapacity();
            E.CHECK = true;
            defer E.CHECK = false;
            E.writeFrom(0);
            E.refreshAll(.select);
            return E.REPORT.items;
        }

        /// The items of list `l` as shown: their keys, then their letters.
        pub fn shown(buf: []u8, l: usize) []const u8 {
            var at: usize = 0;
            for (E.blk(0).slots[l].kids.items) |kid| {
                @memcpy(buf[at..][0..E.blk(kid).key.items.len], E.blk(kid).key.items);
                at += E.blk(kid).key.items.len;
            }
            buf[at] = '/';
            at += 1;
            for (E.blk(0).slots[l].kids.items) |kid| {
                const t = E.blk(kid).cells[0].text.items;
                @memcpy(buf[at..][0..t.len], t);
                at += t.len;
            }
            return buf[0..at];
        }

        /// Every item of list `l` has its place as its index.
        pub fn indexesRight(l: usize) bool {
            for (E.blk(0).slots[l].kids.items, 0..) |kid, n| if (E.blk(kid).index != n) return false;
            return true;
        }

        pub fn stop() !void {
            E.removeRoot();
            try tt.expectEqual(@as(u32, 0), E.LIVE);
            E.devDeinit();
            A.free(VIEW.ops.items());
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
        }
    };
}

/// One step's keys calls: `ranges` range calls (reports that mount), `full` full calls.
fn expectKeys(c: [NF]u32, ranges: u32, full: u32) !void {
    try tt.expectEqual(ranges, c[F_RANGE]);
    try tt.expectEqual(full, c[F_KEYS] + c[F_CKEYS] - c[F_RANGE]);
}

test "edit reports, several in one handler: a mount that a later report would shift reconciles in full; the content and keys are those of the final list (ED1)" {
    const F = Fake(1);
    var b: [64]u8 = undefined;
    F.set("abcd", "wxyz");
    try F.start();
    try tt.expectEqualStrings("abcd/abcd", F.shown(&b, 0));

    // One report: one range call for the new item, its one hole; no full keys call (O(1)).
    var c = F.fire(H_ROWS, &.{.{ .op = .append }});
    try expectKeys(c, 1, 0);
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqualStrings("abcdm/abcdm", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Append, then prepend: the full reconcile, the appended item at 5 (before ED1 it
    // mounted at 4 with the key and letter of the final list there, "d" again).
    c = F.fire(H_ROWS, &.{ .{ .op = .append }, .{ .op = .prepend } });
    try expectKeys(c, 0, 1);
    try tt.expectEqualStrings("oabcdmn/oabcdmn", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Remove, then insert at the same place: the mount is the last report, so both apply
    // (one range call, the new item's hole).
    c = F.fire(H_ROWS, &.{ .{ .op = .remove, .a = 1 }, .{ .op = .insert, .a = 1 } });
    try expectKeys(c, 1, 0);
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqualStrings("opbcdmn/opbcdmn", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Swap, then append: both apply.
    c = F.fire(H_ROWS, &.{ .{ .op = .swap, .a = 0, .b = 6 }, .{ .op = .append } });
    try expectKeys(c, 1, 0);
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqualStrings("npbcdmoq/npbcdmoq", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Insert, then move the new item and swap it: the full reconcile.
    c = F.fire(H_ROWS, &.{ .{ .op = .insert, .a = 2 }, .{ .op = .move, .a = 2, .b = 0 }, .{ .op = .swap, .a = 0, .b = 8 } });
    try expectKeys(c, 0, 1);
    try tt.expectEqualStrings("qnpbcdmor/qnpbcdmor", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Two prepends, a remove of one of them and an update: the full reconcile.
    c = F.fire(H_ROWS, &.{ .{ .op = .prepend }, .{ .op = .prepend }, .{ .op = .remove, .a = 1 }, .{ .op = .update, .a = 0 } });
    try expectKeys(c, 0, 1);
    try tt.expectEqualStrings("tqnpbcdmor/tqnpbcdmor", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // A prepend, then an update of the new item: an update may follow the mount (the
    // item mounts with the final model; its refresh calls nothing more).
    c = F.fire(H_ROWS, &.{ .{ .op = .prepend }, .{ .op = .update, .a = 0 } });
    try expectKeys(c, 1, 0);
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqualStrings("utqnpbcdmor/utqnpbcdmor", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // An append, then a remove past the end: the full reconcile, with no range call first.
    c = F.fire(H_ROWS, &.{ .{ .op = .append }, .{ .op = .remove, .a = 99 } });
    try expectKeys(c, 0, 1);
    try tt.expectEqualStrings("utqnpbcdmorv/utqnpbcdmorv", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Reports and a plain write of another field: the tag refreshes, the list is right.
    c = F.fire(H_TAG, &.{ .{ .op = .prepend }, .{ .op = .tag }, .{ .op = .swap, .a = 0, .b = 1 } });
    try tt.expectEqual(@as(u32, 1), c[F_TAG]);
    try tt.expectEqualStrings("uwtqnpbcdmorv/uwtqnpbcdmorv", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    // A swap, then an append, with the plain write: the reports apply.
    c = F.fire(H_TAG, &.{ .{ .op = .swap, .a = 0, .b = 1 }, .{ .op = .tag }, .{ .op = .append } });
    try expectKeys(c, 1, 0);
    try tt.expectEqual(@as(u32, 1), c[F_TAG]);
    try tt.expectEqualStrings("wutqnpbcdmorvx/wutqnpbcdmorvx", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());

    try F.stop();
}

test "edit reports on two lists in one handler: a report names no list, so both lists reconcile in full (ED1)" {
    const F = Fake(2);
    var b: [64]u8 = undefined;
    F.set("abc", "wxyz");
    try F.start();
    // Before ED1 each list applied the reports of both: rows took the swap of cols too.
    var c = F.fire(H_BOTH, &.{ .{ .list = 0, .op = .append }, .{ .list = 1, .op = .swap, .a = 0, .b = 3 } });
    try expectKeys(c, 0, 2);
    try tt.expectEqualStrings("abcm/abcm", F.shown(&b, 0));
    try tt.expectEqualStrings("zxyw/zxyw", F.shown(&b, 1));
    try tt.expectEqualStrings("", F.law());
    // Reports that would fit either list: a swap of rows, a remove of cols (before ED1
    // rows took the remove too, and cols the swap).
    c = F.fire(H_BOTH, &.{ .{ .list = 0, .op = .swap, .a = 0, .b = 1 }, .{ .list = 1, .op = .remove, .a = 1 } });
    try expectKeys(c, 0, 2);
    try tt.expectEqualStrings("bacm/bacm", F.shown(&b, 0));
    try tt.expectEqualStrings("zyw/zyw", F.shown(&b, 1));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "the index pass runs from the lowest place a report changed (LC1): update and append visit no item, a remove visits the items from its place, the lowest of several reports counts" {
    const F = Fake(3);
    var b: [64]u8 = undefined;
    F.set("abcdefgh", "wxyz");
    try F.start();
    try tt.expectEqual(@as(u32, 0), F.E.STAT_REINDEX);

    // E1: an update of item 5: its hole only; no item visited.
    var c = F.fire(H_ROWS, &.{.{ .op = .update, .a = 5 }});
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqual(@as(u32, 0), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("abcdefgh/abcdefgh", F.shown(&b, 0));
    try tt.expect(F.indexesRight(0));

    // E2: an append: the new item has index 8; no item visited.
    c = F.fire(H_ROWS, &.{.{ .op = .append }});
    try tt.expectEqual(@as(u32, 0), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("abcdefghm/abcdefghm", F.shown(&b, 0));
    try tt.expect(F.indexesRight(0));
    try tt.expectEqual(@as(u32, 8), F.E.blk(F.E.blk(0).slots[0].kids.items[8]).index);
    try tt.expectEqualStrings("", F.law());

    // E3: a remove of item 3 of 9: the 5 items at places 3..7 left; a hole of the item now at 4 reads its row.
    c = F.fire(H_ROWS, &.{.{ .op = .remove, .a = 3 }});
    try tt.expectEqual(@as(u32, 5), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("abcefghm/abcefghm", F.shown(&b, 0));
    try tt.expect(F.indexesRight(0));
    c = F.fire(H_ROWS, &.{.{ .op = .update, .a = 4 }});
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqualStrings("", F.law());

    // E4: a swap of 6 and 7, then a remove of 1: the lowest is 1; 7 items are left, 6 visited.
    _ = F.fire(H_ROWS, &.{ .{ .op = .swap, .a = 6, .b = 7 }, .{ .op = .remove, .a = 1 } });
    try tt.expectEqual(@as(u32, 6), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("acefgmh/acefgmh", F.shown(&b, 0));
    try tt.expect(F.indexesRight(0));
    try tt.expectEqualStrings("", F.law());

    // E5: a move of 2 to 4, then of 4 to 2: the lowest is 2; 7 items, 5 visited.
    _ = F.fire(H_ROWS, &.{ .{ .op = .move, .a = 2, .b = 4 }, .{ .op = .move, .a = 4, .b = 2 } });
    try tt.expectEqual(@as(u32, 5), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("acefgmh/acefgmh", F.shown(&b, 0));
    try tt.expect(F.indexesRight(0));
    try tt.expectEqualStrings("", F.law());

    // E6: a prepend visits all 8 items, an insert at 4 the 5 items from there.
    _ = F.fire(H_ROWS, &.{.{ .op = .prepend }});
    try tt.expectEqual(@as(u32, 8), F.E.STAT_REINDEX);
    try tt.expect(F.indexesRight(0));
    try tt.expectEqualStrings("", F.law());
    _ = F.fire(H_ROWS, &.{.{ .op = .insert, .a = 4 }});
    try tt.expectEqual(@as(u32, 5), F.E.STAT_REINDEX);
    try tt.expect(F.indexesRight(0));
    try tt.expectEqualStrings("", F.law());

    try F.stop();
}
