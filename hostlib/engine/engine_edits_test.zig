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
// PF1: the stored each with a field table (`ROOT_P`): its keys, and its holes id, lab, tg.
const F_PKEYS: u32 = 8;
const F_PID: u32 = 9;
const F_PLAB: u32 = 10;
const F_PTG: u32 = 11;
const NF = 12;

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

/// ROOT, then a stored each over `rows` with the field table `id lab tg` (PF1):
/// <ul>{#each rows}<li>{r.id} {r.lab} {r.tg}</li>{/each}</ul>; the keys read `rows`, as boink
/// writes the keys of an each (PF3): the key field `id` is a plain path in the table, the other
/// fields are item labels (`/rows[].lab`), which keep the list (`fieldsWake`, `keysMask`).
const ROOT_P = [_]TOp{.{ .code = compile.EL, .n = 4, .a = .{ .s = "div" } }} ++ ROOT[1..4].* ++
    [_]TOp{.{ .code = compile.ON, .a = .{ .s = "patch =/rows" }, .act = F_ACT }} ++ ROOT[4..].* ++ [_]TOp{
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "= /rows.id /rows[].lab /rows[].tg" } },
    .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_PKEYS },
    .{ .code = compile.EL, .n = 3, .a = .{ .s = "li" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.id" }, .text = F_PID },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.lab" }, .text = F_PLAB },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.tg" }, .text = F_PTG },
};

/// ROOT_P whose items also read `/tag`, a path outside the list, in a fourth hole
/// (`class={r.id == selected}`). As boink writes it, an item that reads a field outside its item
/// makes the each an `each_with` of that field (EL1: op EACH_SEL with `n` 1, its keys `/rows`,
/// its watch `/tag`); a plain each whose items read outside the item is not a valid op list
/// (the check host reports a plain write of `/tag` as a broken promise).
const ROOT_W = ROOT_P[0 .. ROOT_P.len - 5].* ++ [_]TOp{
    .{ .code = compile.EACH_SEL, .n = 1, .b = .{ .s = "/rows /tag" }, .keys = F_PKEYS, .text = F_TAG },
    .{ .code = compile.EL, .n = 4, .a = .{ .s = "li" } },
} ++ ROOT_P[ROOT_P.len - 3 ..].* ++ [_]TOp{
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/tag" }, .text = F_TAG },
};

const H_ROWS = 0;
const H_BOTH = 1;
const H_TAG = 2;
const H_PATCH = 3;

/// One edit of the handler: the list (0 rows, 1 cols), the edit, its numbers. The act
/// changes the list and reports, as boink's code does.
/// PF1: `label` and `tg` change a field of item `a` of rows (no report); `patch` reports mask `a`
/// and the indexes `idx` (none: every item); `drop` removes the items `idx` of rows and
/// reports them; `keep` keeps only the items `idx` (in that order, ascending) and reports them.
const Step = struct { list: u8 = 0, op: enum { append, prepend, insert, remove, swap, move, update, tag, label, tg, patch, drop, keep }, a: usize = 0, b: usize = 0, idx: []const usize = &.{} };

const LETTERS = "abcdefghijklmnopqrstuvwxyz";

fn Fake(comptime host: u8) type {
    return FakeOf(host, &ROOT);
}

/// `root`: the ops of the root: ROOT, or one with the stored each with a field table after the
/// two plain ones (ROOT_P, ROOT_W).
fn FakeOf(comptime host: u8, comptime root: []const TOp) type {
    return struct {
        pub var LAB: [26]u8 = @splat(0);
        pub var TG: [26]u8 = @splat(0);
        pub var L: [2][32]u8 = undefined;
        pub var N: [2]usize = .{ 0, 0 };
        pub var TAG: u8 = 'a';
        pub var NEXT: u8 = 'a';
        pub var STEPS: []const Step = &.{};
        pub var KEYS: [32]TS = undefined;
        pub var CALLS: [NF]u32 = @splat(0);

        pub fn set(comptime rows: []const u8, comptime cols: []const u8) void {
            @memcpy(L[0][0..rows.len], rows);
            N[0] = rows.len;
            @memcpy(L[1][0..cols.len], cols);
            N[1] = cols.len;
            NEXT = 'm';
            LAB = @splat(0);
            TG = @splat(0);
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

        /// A report of `head` numbers then the indexes `idx`, as boink's code sends it.
        fn reportList(op: []const u8, head: ?usize, idx: []const usize) void {
            var buf: [256]u8 = undefined;
            var n: usize = 0;
            if (head) |h| n = (std.fmt.bufPrint(&buf, "{d}", .{h}) catch unreachable).len;
            for (idx) |x| n += (std.fmt.bufPrint(buf[n..], " {d}", .{x}) catch unreachable).len;
            E.addEdit(op, std.mem.trim(u8, buf[0..n], " "));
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
                .label => LAB[L[0][s.a] - 'a'] += 1,
                .tg => TG[L[0][s.a] - 'a'] += 1,
                .patch => reportList("patch", s.a, s.idx),
                .drop, .keep => {
                    var w: usize = 0;
                    for (0..N[0]) |r| {
                        const listed = std.mem.indexOfScalar(usize, s.idx, r) != null;
                        if (listed == (s.op == .keep)) {
                            L[0][w] = L[0][r];
                            w += 1;
                        }
                    }
                    N[0] = w;
                    reportList(if (s.op == .keep) "keep" else "remove", null, s.idx);
                },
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
            pub const CallArg = struct { model: usize, env: EnvList, ev: TS, block: u64 };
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
                    F_PKEYS => keysOf(out, 0, env),
                    F_PID => itemOf(out, 0, env),
                    F_PLAB, F_PTG => {
                        const at: usize = @intCast(env[env.len - 1]);
                        const v = if (f == F_PLAB) LAB else TG;
                        const ch: [1]u8 = .{'0' + v[L[0][at] - 'a']};
                        @as(*TS, @ptrCast(@alignCast(out))).* = rocStr(&ch);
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
        pub const E = Engine(H);

        var VIEW: TTemplate = undefined;

        pub fn start() !void {
            const own = try A.dupe(TOp, root);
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

        /// The texts of hole `h` of the items of the each in slot 2 (`ROOT_P`), in order.
        pub fn shownP(buf: []u8, h: usize) []const u8 {
            var at: usize = 0;
            for (E.blk(0).slots[2].kids.items) |kid| {
                const t = E.blk(kid).cells[h].text.items;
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

test "patch reports (PF1): the items named refresh the holes of the fields in the mask only, no keys call; an each without a field table, a key field and a bad mask reconcile in full" {
    const F = FakeOf(4, &ROOT_P);
    var b: [64]u8 = undefined;
    F.set("abcd", "wxyz");
    try F.start();
    try tt.expectEqualStrings("abcd", F.shownP(&b, 0));

    // Z1, Z4: label of items 0 and 2 (entry 1, mask 2): their lab holes only; the each of the
    // table has no keys call. The each without a table (the first) reconciles in full.
    _ = F.fire(H_PATCH, &.{ .{ .op = .label, .a = 0 }, .{ .op = .label, .a = 2 }, .{ .op = .patch, .a = 2, .idx = &.{ 0, 2 } } });
    var c = F.CALLS;
    try tt.expectEqual(@as(u32, 2), c[F_PLAB]);
    try tt.expectEqual(@as(u32, 0), c[F_PID] + c[F_PTG] + c[F_PKEYS]);
    try tt.expectEqual(@as(u32, 1), c[F_KEYS]);
    try tt.expectEqualStrings("1010", F.shownP(&b, 1));
    try tt.expectEqualStrings("", F.law());

    // Z3: mask 2 and no index: every item, lab holes only.
    c = F.fire(H_PATCH, &.{ .{ .op = .label, .a = 1 }, .{ .op = .patch, .a = 2 } });
    try tt.expectEqual(@as(u32, 4), c[F_PLAB]);
    try tt.expectEqual(@as(u32, 0), c[F_PID] + c[F_PTG] + c[F_PKEYS]);
    try tt.expectEqualStrings("1110", F.shownP(&b, 1));
    try tt.expectEqualStrings("", F.law());

    // Z2: entry 0 is the key field: the full reconcile (one keys call), the page right.
    c = F.fire(H_PATCH, &.{.{ .op = .patch, .a = 1, .idx = &.{1} }});
    try tt.expectEqual(@as(u32, 1), c[F_PKEYS]);
    try tt.expectEqualStrings("abcd", F.shownP(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // Z5: a mask bit past the table (entries 0 to 2): the full reconcile.
    c = F.fire(H_PATCH, &.{.{ .op = .patch, .a = 8, .idx = &.{1} }});
    try tt.expectEqual(@as(u32, 1), c[F_PKEYS]);
    try tt.expectEqualStrings("", F.law());

    // The mask and an index past the end: also the full reconcile.
    c = F.fire(H_PATCH, &.{.{ .op = .patch, .a = 2, .idx = &.{9} }});
    try tt.expectEqual(@as(u32, 1), c[F_PKEYS]);
    try tt.expectEqualStrings("", F.law());

    // Z9: two reports in one run: the items of both refresh with the union of the masks
    // (lab and tg), so each of the two items calls both holes.
    c = F.fire(H_PATCH, &.{ .{ .op = .label, .a = 0 }, .{ .op = .tg, .a = 1 }, .{ .op = .patch, .a = 2, .idx = &.{0} }, .{ .op = .patch, .a = 4, .idx = &.{1} } });
    try tt.expectEqual(@as(u32, 2), c[F_PLAB]);
    try tt.expectEqual(@as(u32, 2), c[F_PTG]);
    try tt.expectEqual(@as(u32, 0), c[F_PID] + c[F_PKEYS]);
    try tt.expectEqualStrings("", F.law());

    // Z8: an append, then a patch of an old item: both apply (the patch changes no place);
    // the new item mounts with its holes once, the keys by one range call.
    c = F.fire(H_PATCH, &.{ .{ .op = .append }, .{ .op = .tg, .a = 3 }, .{ .op = .patch, .a = 4, .idx = &.{3} } });
    try tt.expectEqual(@as(u32, 1), c[F_PKEYS]);
    try tt.expectEqual(@as(u32, 1), c[F_PTG] - 1);
    try tt.expectEqualStrings("abcdm", F.shownP(&b, 0));
    try tt.expectEqualStrings("", F.law());

    // A patch and an update report in one run: the items take the full set.
    c = F.fire(H_PATCH, &.{ .{ .op = .label, .a = 0 }, .{ .op = .patch, .a = 2, .idx = &.{0} }, .{ .op = .update, .a = 1 } });
    try tt.expectEqual(@as(u32, 0), c[F_PKEYS]);
    try tt.expect(c[F_PID] >= 2);
    try tt.expectEqualStrings("", F.law());

    // Z10: a hand-written mask that misses a changed field: the check host reports the stale hole.
    _ = F.fire(H_PATCH, &.{ .{ .op = .tg, .a = 2 }, .{ .op = .patch, .a = 2, .idx = &.{2} } });
    try tt.expect(F.law().len > 0);

    try F.stop();
}

/// The list of Fake(host) after `steps` on "abcdefghijklmnopqrstuvwxyz" (rows), and the compaction count.
fn compacted(comptime host: u8, steps: []const Step, out: []u8) ![]const u8 {
    const F = Fake(host);
    var b: [64]u8 = undefined;
    F.set("abcdefghijklmnopqrstuvwxyz", "w");
    try F.start();
    F.E.STAT_COMPACT = 0;
    _ = F.fire(H_ROWS, steps);
    try tt.expectEqualStrings("", F.law());
    try tt.expect(F.indexesRight(0));
    const n = F.E.STAT_COMPACT;
    const got = F.shown(&b, 0);
    @memcpy(out[0..got.len], got);
    // One pass: every block of the each once, whatever the number of indexes.
    try tt.expectEqual(@as(u32, 26), n);
    try F.stop();
    return out[0..got.len];
}

test "remove and keep (PF1): one pass over the kids in any order, a repeated index once, keep with no index keeps nothing" {
    var o1: [64]u8 = undefined;
    var o2: [64]u8 = undefined;
    var o3: [64]u8 = undefined;
    var o4: [64]u8 = undefined;
    // Z6: 13 ascending indexes of 26, then the same in another order with a repeat.
    const odd = [_]usize{ 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25 };
    const mixed = [_]usize{ 25, 1, 13, 3, 21, 5, 19, 7, 17, 9, 15, 11, 23, 3 };
    const evens = [_]usize{ 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24 };
    const a = try compacted(5, &.{.{ .op = .drop, .idx = &odd }}, &o1);
    try tt.expectEqualStrings("acegikmoqsuwy/acegikmoqsuwy", a);
    const m = try compacted(6, &.{.{ .op = .drop, .idx = &mixed }}, &o2);
    try tt.expectEqualStrings(a, m);
    // Z7: keep the complement: the same list.
    const k = try compacted(7, &.{.{ .op = .keep, .idx = &evens }}, &o3);
    try tt.expectEqualStrings(a, k);
    // Keep nothing: an empty list.
    const none = try compacted(8, &.{.{ .op = .keep }}, &o4);
    try tt.expectEqualStrings("/", none);
}

test "keep and remove: the index pass starts at the lowest place that went (LC1), a keep of everything changes nothing" {
    const F = Fake(9);
    var b: [64]u8 = undefined;
    F.set("abcdefgh", "w");
    try F.start();
    // Keep all but item 5: the items after it are visited (2 of 7 left).
    _ = F.fire(H_ROWS, &.{.{ .op = .keep, .idx = &.{ 0, 1, 2, 3, 4, 6, 7 } }});
    try tt.expectEqual(@as(u32, 2), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("abcdegh/abcdegh", F.shown(&b, 0));
    try tt.expect(F.indexesRight(0));
    try tt.expectEqualStrings("", F.law());
    // Keep everything: no item visited.
    _ = F.fire(H_ROWS, &.{.{ .op = .keep, .idx = &.{ 0, 1, 2, 3, 4, 5, 6 } }});
    try tt.expectEqual(@as(u32, 0), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("abcdegh/abcdegh", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    // A keep with an index past the end: the full reconcile (one keys call), the list right.
    const c = F.fire(H_ROWS, &.{.{ .op = .keep, .idx = &.{ 0, 9 } }});
    try expectKeys(c, 0, 1);
    try tt.expectEqualStrings("a/a", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

/// PF3: one step of a handler that reports on `rows` and writes `/tag` too (ROOT_W): every item
/// shows the new tag, not only the reported ones, the labels are right, and the check host finds
/// nothing stale. The reports refresh only their items (`EDIT_UPDATED`); the other items refresh
/// because the each's watch read `/tag` changed (`watchChanged`: `all`, so `every`, in
/// `reconcileKeys`), each skipping its holes by their read sets.
fn outsideWrite(steps: []const Step, lab: []const u8) !void {
    const F = FakeOf(5, &ROOT_W);
    var b: [64]u8 = undefined;
    F.set("abcd", "wxyz");
    F.TAG = 'a';
    try F.start();
    try tt.expectEqualStrings("aaaa", F.shownP(&b, 3));
    _ = F.fire(H_TAG, steps);
    try tt.expectEqualStrings(lab, F.shownP(&b, 1));
    try tt.expectEqualStrings("bbbb", F.shownP(&b, 3));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "a patch report and a write outside the list in one handler (PF3): every item refreshes the holes that read the outside path" {
    // `rows = rows.map(f); tag = x`: f changes the label of item 0 (patch, entry 1).
    try outsideWrite(&.{ .{ .op = .label, .a = 0 }, .{ .op = .patch, .a = 2, .idx = &.{0} }, .{ .op = .tag } }, "1000");
}

test "an update report and a write outside the list in one handler (PF3): every item refreshes the holes that read the outside path" {
    // `rows = rows.update(2, f); tag = x`.
    try outsideWrite(&.{ .{ .op = .label, .a = 2 }, .{ .op = .update, .a = 2 }, .{ .op = .tag } }, "0010");
}
