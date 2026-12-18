//! Tests of index holes in the shared engine (IX1, docs/BOINK_WRITES.md 3.3 and 3.4): an
//! each with an index mark (`# /rows#`, compile.IX_SELF) refreshes the holes that read its
//! index (`rows#`) in each item whose index changed, on every path: a drop self, edit
//! reports (also a report that does not fit, and an append then a prepend), a plain write that reorders, a shape write that prepends. Only those holes
//! are called (DEPS narrowed to the index bit); an each without the mark visits no item; an
//! inner each marked `# ^` (IX_OUTER) refreshes its items' reads of the outer index. On
//! hosts with and without sets, with the debug check after each step.
//!
//! A fake host: a function is a number, a string a slice of the test allocator. The model is
//! a list of rows (one letter each, its key); an item's holes show its env index and its
//! row's letter. The marks are built by hand (boink emits them in step IX1b).

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("index test: a path the test does not use");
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
        /// The env: a view of the engine's slice, owned by the engine.
        pub fn fromSlice(s: []const T, _: anytype) L {
            return .{ .elements_ptr = @constCast(s.ptr), .length = s.len, .capacity_or_alloc_ptr = s.len };
        }
        pub fn incref(_: L, _: usize) void {}
        pub fn decref(_: L, _: anytype) void {}
    };
}

const TOp = struct { code: u8, n: u32 = 0, a: TS = .{}, b: TS = .{}, text: u32 = 0, keys: u32 = 0, act: u32 = 0, branch: u32 = 0 };
const TTemplate = struct { ops: List(TOp), gates: List(u32) = .{} };

// Holes: the keys of the rows, of the inner list (two tags per row), an item's index, its
// row's letter, an inner item's outer index.
const F_KEYS: u32 = 1;
const F_IKEYS: u32 = 2;
const F_IX: u32 = 3;
const F_N: u32 = 4;
const F_OIX: u32 = 5;
// Acts. Root: swap 0 2, prepend, remove 1 (edit reports); a swap with a report past the end;
// an append and a prepend; a plain swap of the first and last rows; a shape prepend. Item:
// drop self.
const F_SWAP: u32 = 10;
const F_FRONT: u32 = 11;
const F_REMOVE: u32 = 12;
const F_BAD: u32 = 13;
const F_TWICE: u32 = 14;
const F_FLIP: u32 = 15;
const F_UNSHIFT: u32 = 16;
const F_DROP: u32 = 17;
const NF = 18;

const LETTERS = "abcdefghijklmnopqrstuvwxyz";

/// `mark`: the labels of the index mark before the rows' each ("": a plain scope, no mark).
fn rootOps(comptime mark: []const u8) [15]TOp {
    return .{
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
        .{ .code = compile.ON, .a = .{ .s = "swap =/rows" }, .act = F_SWAP },
        .{ .code = compile.ON, .a = .{ .s = "front =/rows" }, .act = F_FRONT },
        .{ .code = compile.ON, .a = .{ .s = "remove =/rows" }, .act = F_REMOVE },
        .{ .code = compile.ON, .a = .{ .s = "bad =/rows" }, .act = F_BAD },
        .{ .code = compile.ON, .a = .{ .s = "twice =/rows" }, .act = F_TWICE },
        .{ .code = compile.ON, .a = .{ .s = "flip /rows" }, .act = F_FLIP },
        .{ .code = compile.ON_SHAPE, .a = .{ .s = "unshift /rows" }, .act = F_UNSHIFT },
        .{ .code = compile.KEYED, .n = if (mark.len > 0) compile.LABEL_SCOPE else 0, .a = .{ .s = mark } },
        .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "=" } },
        .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_KEYS },
        .{ .code = compile.EL, .n = 2, .a = .{ .s = "li" } },
        // Drop self: `n` 1.
        .{ .code = compile.ON, .n = 1, .a = .{ .s = "click /rows" }, .act = F_DROP },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows#" }, .text = F_IX },
        .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.n" }, .text = F_N },
    };
}

/// Handlers of the root, in op order.
const H_SWAP = 0;
const H_FRONT = 1;
const H_REMOVE = 2;
const H_BAD = 3;
const H_TWICE = 4;
const H_FLIP = 5;
const H_UNSHIFT = 6;

/// <ul> [# /rows#] {#each rows} <li [click: drop self]> {i} [# ^] {#each tags} <i>{outer i}</i> {/each} </li> {/each} </ul>
const NESTED = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "ul" } },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "# /rows#" } },
    .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "li" } },
    .{ .code = compile.ON, .n = 1, .a = .{ .s = "click /rows" }, .act = F_DROP },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows#" }, .text = F_IX },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "# ^" } },
    .{ .code = compile.EACH, .b = .{ .s = "/rows.tags" }, .keys = F_IKEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows#" }, .text = F_OIX },
};

/// A fake host; `host` gives each test its own engine, `with_sets` read and write sets.
fn Fake(comptime host: u8, comptime with_sets: bool) type {
    return struct {
        /// The rows: one letter each.
        pub var ROWS: [16]u8 = undefined;
        pub var NROWS: usize = 0;
        pub var KEYS: [16]TS = undefined;
        pub var IKEYS: [2]TS = .{ .{ .s = "x" }, .{ .s = "y" } };
        pub var NEXT: u8 = 0;
        /// Calls by function.
        pub var CALLS: [NF]u32 = @splat(0);

        pub fn setRows(comptime rs: []const u8) void {
            @memcpy(ROWS[0..rs.len], rs);
            NROWS = rs.len;
            NEXT = 'a' + @as(u8, @intCast(rs.len));
        }

        fn insert(at: usize, ch: u8) void {
            var n = NROWS;
            while (n > at) : (n -= 1) ROWS[n] = ROWS[n - 1];
            ROWS[at] = ch;
            NROWS += 1;
        }

        fn removeAt(at: usize) void {
            for (at..NROWS - 1) |n| ROWS[n] = ROWS[n + 1];
            NROWS -= 1;
        }

        fn swap(x: usize, y: usize) void {
            const t = ROWS[x];
            ROWS[x] = ROWS[y];
            ROWS[y] = t;
        }

        fn fresh() u8 {
            NEXT += 1;
            return NEXT - 1;
        }

        fn letter(ch: u8) []const u8 {
            const k = ch - 'a';
            return LETTERS[k .. k + 1];
        }

        fn num(v: u64) TS {
            var buf: [20]u8 = undefined;
            return H.rocStr(std.fmt.bufPrint(&buf, "{d}", .{v}) catch unreachable);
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
            pub const sets = with_sets;
            pub const debug = true;
            /// The reactivity counters (RT1a): the test of the buckets reads them.
            pub const counters = true;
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
                    // The rows' keys (env: none), or a range (env: at, count).
                    F_KEYS => {
                        const ks: *KeyList = @ptrCast(@alignCast(out));
                        if (env.len == 0) {
                            for (ROWS[0..NROWS], 0..) |ch, n| KEYS[n] = .{ .s = letter(ch) };
                            ks.* = .{ .elements_ptr = &KEYS, .length = NROWS, .capacity_or_alloc_ptr = NROWS };
                            return;
                        }
                        if (env.len != 2) unused();
                        const at: usize = @intCast(env[0]);
                        const k: usize = @intCast(env[1]);
                        var cnt: usize = 0;
                        for (0..k) |j| {
                            if (at + j >= NROWS) break;
                            KEYS[j] = .{ .s = letter(ROWS[at + j]) };
                            cnt += 1;
                        }
                        ks.* = .{ .elements_ptr = &KEYS, .length = cnt, .capacity_or_alloc_ptr = cnt };
                    },
                    F_IKEYS => {
                        if (env.len != 1) unused();
                        @as(*KeyList, @ptrCast(@alignCast(out))).* = .{ .elements_ptr = &IKEYS, .length = 2, .capacity_or_alloc_ptr = 2 };
                    },
                    F_IX => @as(*TS, @ptrCast(@alignCast(out))).* = num(env[env.len - 1]),
                    F_OIX => @as(*TS, @ptrCast(@alignCast(out))).* = num(env[0]),
                    F_N => {
                        const at: usize = @intCast(env[env.len - 1]);
                        @as(*TS, @ptrCast(@alignCast(out))).* = rocStr(if (at < NROWS) letter(ROWS[at]) else "?");
                    },
                    // The acts write the rows and report, as boink's do; the model handle stays.
                    F_SWAP => {
                        swap(0, 2);
                        E.addEdit("swap", "0 2");
                    },
                    F_FRONT => {
                        insert(0, fresh());
                        E.addEdit("prepend", "1");
                    },
                    F_REMOVE => {
                        removeAt(1);
                        E.addEdit("remove", "1");
                    },
                    // The first report fits, the second is past the end: the full path.
                    F_BAD => {
                        swap(0, 2);
                        E.addEdit("swap", "0 2");
                        E.addEdit("remove", "9");
                    },
                    // An append, then a prepend that moves the appended item.
                    F_TWICE => {
                        const x = fresh();
                        const y = fresh();
                        ROWS[NROWS] = x;
                        NROWS += 1;
                        insert(0, y);
                        E.addEdit("append", "1");
                        E.addEdit("prepend", "1");
                    },
                    F_FLIP => swap(0, NROWS - 1),
                    F_UNSHIFT => insert(0, fresh()),
                    F_DROP => removeAt(@intCast(env[env.len - 1])),
                    else => unused(),
                }
            }
            pub fn oom() noreturn {
                @panic("index test: out of memory");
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

        pub fn start(ops: []const TOp) !void {
            const own = try A.dupe(TOp, ops);
            VIEW = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
            const rt = E.addTemplates(VIEW);
            try tt.expectEqual(@as(u32, 0), E.mountBlock(rt, NONE, .root, "", 0, NONE));
        }

        /// What one step called: hole and keys calls, index passes, keys, per function.
        pub const Got = struct { calls: u32, ix: u32, keys: u32, f: [NF]u32 };

        fn got() Got {
            return .{ .calls = E.STAT_CALLS, .ix = E.STAT_IX, .keys = E.STAT_KEYS, .f = CALLS };
        }

        /// Fire handler `n` of the root (a host's event).
        pub fn root(n: u32) Got {
            CALLS = @splat(0);
            E.STAT_REINDEX = 0;
            E.runActs(0, n, .{}, false);
            return got();
        }

        /// Click the drop-self handler of item `k` of the rows.
        pub fn drop(k: usize) Got {
            CALLS = @splat(0);
            E.STAT_REINDEX = 0;
            E.runActs(E.blk(0).slots[0].kids.items[k], 0, .{}, false);
            return got();
        }

        /// The debug check over the whole tree after a select refresh (it calls every hole
        /// and compares it with its cell): the broken promises, "" when none.
        pub fn law() []const u8 {
            E.REPORT.clearRetainingCapacity();
            E.CHECK = true;
            defer E.CHECK = false;
            E.writeFrom(0);
            E.refreshAll(.select);
            return E.REPORT.items;
        }

        /// Hole `hi` of each item of slot `si` of block `b`, joined by a space.
        pub fn shown(buf: []u8, b: u32, si: usize, hi: usize) []const u8 {
            var at: usize = 0;
            for (E.blk(b).slots[si].kids.items, 0..) |kid, n| {
                if (n > 0) {
                    buf[at] = ' ';
                    at += 1;
                }
                const t = E.blk(kid).cells[hi].text.items;
                @memcpy(buf[at..][0..t.len], t);
                at += t.len;
            }
            return buf[0..at];
        }

        pub fn ixs(buf: []u8) []const u8 {
            return shown(buf, 0, 0, 0);
        }
        pub fn rows(buf: []u8) []const u8 {
            return shown(buf, 0, 0, 1);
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
            E.freeCounters();
        }
    };
}

fn expectGot(g: anytype, calls: u32, ix: u32, f_ix: u32, f_n: u32) !void {
    try tt.expectEqual(calls, g.calls);
    try tt.expectEqual(ix, g.ix);
    try tt.expectEqual(f_ix, g.f[F_IX]);
    try tt.expectEqual(f_n, g.f[F_N]);
}

test "index mark (sets): a drop self, edit reports, a report that does not fit, a mount then a move, a plain reorder and a shape prepend call only the index holes of the moved items (IX1)" {
    const F = Fake(1, true);
    var b: [64]u8 = undefined;
    F.setRows("abcd");
    try F.start(&rootOps("# /rows#"));
    try tt.expectEqual(compile.IX_SELF, F.E.tmpl(F.E.blk(0).tmpl).slots[0].ix);
    try tt.expectEqualStrings("0 1 2 3", F.ixs(&b));

    // a. Drop self of item 0 of 4: the one-key range call, then the 3 later items' `{i}`; no `rows.n`.
    var g = F.drop(0);
    try expectGot(g, 4, 3, 3, 0);
    try tt.expectEqual(@as(u32, 1), g.keys);
    // No edit report ran: the index pass of `applyEdits` visited nothing (LC1).
    try tt.expectEqual(@as(u32, 0), F.E.STAT_REINDEX);
    try tt.expectEqualStrings("0 1 2", F.ixs(&b));
    try tt.expectEqualStrings("b c d", F.rows(&b));
    try tt.expectEqualStrings("", F.law());

    // c. Edit reports. A swap of 0 and 2: no keys call; the two items that moved.
    g = F.root(H_SWAP);
    // The index pass starts at place 0 (LC1) and marks only the two items that changed.
    try tt.expectEqual(@as(u32, 3), F.E.STAT_REINDEX);
    try expectGot(g, 2, 2, 2, 0);
    try tt.expectEqual(@as(u32, 0), g.f[F_KEYS]);
    try tt.expectEqualStrings("0 1 2", F.ixs(&b));
    try tt.expectEqualStrings("d c b", F.rows(&b));
    try tt.expectEqualStrings("", F.law());
    // A prepend: the range call and the new item's 2 holes, then every old item's `{i}`.
    g = F.root(H_FRONT);
    try expectGot(g, 6, 3, 4, 1);
    try tt.expectEqualStrings("0 1 2 3", F.ixs(&b));
    try tt.expectEqualStrings("e d c b", F.rows(&b));
    try tt.expectEqualStrings("", F.law());
    // A remove of item 1: the 2 items after it.
    g = F.root(H_REMOVE);
    // From place 1 (LC1): the 2 items left after it.
    try tt.expectEqual(@as(u32, 2), F.E.STAT_REINDEX);
    try expectGot(g, 2, 2, 2, 0);
    try tt.expectEqualStrings("0 1 2", F.ixs(&b));
    try tt.expectEqualStrings("e c b", F.rows(&b));
    try tt.expectEqualStrings("", F.law());
    // A swap that fits, then a report past the end: the full reconcile, which compares each
    // item's index from before this refresh (not its place after the swap) with its new
    // place: the keys, the 3 kept items' `rows.n`, then the 2 moved items' `{i}`.
    g = F.root(H_BAD);
    try expectGot(g, 6, 2, 2, 3);
    try tt.expectEqual(@as(u32, 1), g.f[F_KEYS]);
    try tt.expectEqualStrings("0 1 2", F.ixs(&b));
    try tt.expectEqualStrings("b c e", F.rows(&b));
    try tt.expectEqualStrings("", F.law());
    // An append, then a prepend: a mount that a later report shifts (ED1), so the full
    // reconcile: the keys, the 3 kept items' `rows.n`, the 2 new items' 2 holes, then the
    // 3 moved items' `{i}`.
    g = F.root(H_TWICE);
    try expectGot(g, 11, 3, 5, 5);
    try tt.expectEqual(@as(u32, 1), g.f[F_KEYS]);
    try tt.expectEqualStrings("0 1 2 3 4", F.ixs(&b));
    try tt.expectEqualStrings("g b c e f", F.rows(&b));
    try tt.expectEqualStrings("", F.law());

    // d. A plain write that swaps the first and last rows (the full path): the keys, every
    // kept item's `rows.n`, then the `{i}` of the 2 moved items only.
    g = F.root(H_FLIP);
    try expectGot(g, 8, 2, 2, 5);
    try tt.expectEqualStrings("0 1 2 3 4", F.ixs(&b));
    try tt.expectEqualStrings("f b c e g", F.rows(&b));
    try tt.expectEqualStrings("", F.law());

    // e. A shape write that prepends: the kept items are skipped, but their `{i}` changed.
    g = F.root(H_UNSHIFT);
    try expectGot(g, 8, 5, 6, 1);
    try tt.expectEqualStrings("0 1 2 3 4 5", F.ixs(&b));
    try tt.expectEqualStrings("h f b c e g", F.rows(&b));
    try tt.expectEqualStrings("", F.law());

    try F.stop();
}

test "drop self finds its writer by index; a stale index falls back to the scan (LC1)" {
    const F = Fake(4, true);
    var b: [64]u8 = undefined;
    F.setRows("abcdefgh");
    try F.start(&rootOps("# /rows#"));
    // The index is right: item 5 leaves, the later items move up.
    const g = F.drop(5);
    try tt.expectEqual(@as(u32, 1), g.keys);
    try tt.expectEqualStrings("a b c d e g h", F.rows(&b));
    try tt.expectEqualStrings("0 1 2 3 4 5 6", F.ixs(&b));
    try tt.expectEqualStrings("", F.law());
    // A stale index (forced; the host's act reads it too, so only the engine's side is
    // checked): the writer is still found by the scan, and its block, not the one at the
    // stale place, leaves the kids.
    const kids = F.E.blk(0).slots[0].kids.items;
    const writer = kids[2];
    F.E.blk(writer).index = 4;
    _ = F.drop(2);
    for (F.E.blk(0).slots[0].kids.items) |id| try tt.expect(id != writer);
    try tt.expectEqual(@as(usize, 6), F.E.blk(0).slots[0].kids.items.len);
    try F.stop();
}

test "no index mark (sets): a drop self visits no item, and the later items' `{i}` stay stale (the debug check tells it) (IX1)" {
    const F = Fake(2, true);
    var b: [64]u8 = undefined;
    F.setRows("abcd");
    try F.start(&rootOps(""));
    try tt.expectEqual(@as(u8, 0), F.E.tmpl(F.E.blk(0).tmpl).slots[0].ix);
    const g = F.drop(0);
    try expectGot(g, 1, 0, 0, 0);
    try tt.expectEqualStrings("1 2 3", F.ixs(&b));
    try tt.expect(std.mem.indexOf(u8, F.law(), "a hole changed from \"1\" to \"0\"") != null);
    try F.stop();
}

test "nested: a drop self in the outer list refreshes the inner items that read the outer index (`# ^`, IX_OUTER); no inner keys call (IX1)" {
    const F = Fake(3, true);
    var b: [64]u8 = undefined;
    F.setRows("abc");
    try F.start(&NESTED);
    const g = F.drop(0);
    // The range call, the 2 moved items' `{i}`, and 2 inner items each.
    try tt.expectEqual(@as(u32, 7), g.calls);
    try tt.expectEqual(@as(u32, 2), g.ix);
    try tt.expectEqual(@as(u32, 2), g.f[F_IX]);
    try tt.expectEqual(@as(u32, 4), g.f[F_OIX]);
    try tt.expectEqual(@as(u32, 0), g.f[F_IKEYS]);
    try tt.expectEqualStrings("0 1", F.ixs(&b));
    const kids = F.E.blk(0).slots[0].kids.items;
    try tt.expectEqualStrings("0 0", F.shown(&b, kids[0], 0, 0));
    try tt.expectEqualStrings("1 1", F.shown(&b, kids[1], 0, 0));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "index mark, no sets: the values are right after a drop self and edits (the reports are ignored: full reconciles) (IX1)" {
    const F = Fake(4, false);
    var b: [64]u8 = undefined;
    F.setRows("abcd");
    try F.start(&rootOps("# /rows#"));
    try tt.expectEqual(compile.IX_SELF, F.E.tmpl(F.E.blk(0).tmpl).slots[0].ix);
    var g = F.drop(0);
    // No read sets: every hole of the 3 moved items.
    try expectGot(g, 7, 3, 3, 3);
    try tt.expectEqualStrings("0 1 2", F.ixs(&b));
    try tt.expectEqualStrings("b c d", F.rows(&b));
    try tt.expectEqualStrings("", F.law());
    for ([_]u32{ H_SWAP, H_FRONT, H_REMOVE, H_BAD, H_FLIP, H_UNSHIFT }) |h| {
        g = F.root(h);
        try tt.expectEqualStrings("", F.law());
    }
    try tt.expectEqualStrings("0 1 2 3", F.ixs(&b));
    try tt.expectEqualStrings("f e c b", F.rows(&b));
    try F.stop();
}

/// The hole buckets since snapshot `since` (`E.holeCounts`), into `buf`.
fn holeLines(comptime F: type, since: []const u64, buf: *std.ArrayList(u8)) []const u8 {
    buf.clearRetainingCapacity();
    F.E.holeCounts(since, buf);
    return buf.items;
}

test "reactivity counters (RT1a): totals and hole buckets by kind and read set; the debug check does not count" {
    const F = Fake(5, true);
    var b: [64]u8 = undefined;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(A);
    F.setRows("abcd");
    try F.start(&rootOps("# /rows#"));
    // The mount: the keys of the rows, and both holes of each of the 4 items.
    var c = F.E.counts();
    try tt.expectEqual(@as(u64, 9), c.calls);
    try tt.expectEqual(@as(u64, 4), c.keys);
    try tt.expectEqual(@as(u64, 0), c.updates);
    try tt.expectEqual(@as(u64, 5), c.blocks);
    try tt.expectEqualStrings("keys rows\t1\ntext rows#\t4\ntext rows.n\t4\n", holeLines(F, &.{}, &buf));

    // The drop self of item 0 of 4 (rt1.md 3.3): the keys range call and the `{i}` of the 3
    // items that moved up, in one update; the counters equal STAT_CALLS, STAT_KEYS, STAT_IX.
    const before = F.E.counts();
    const snap = F.E.snapshot();
    defer A.free(snap);
    const g = F.drop(0);
    try expectGot(g, 4, 3, 3, 0);
    c = F.E.counts();
    try tt.expectEqual(@as(u64, 4), c.calls - before.calls);
    try tt.expectEqual(@as(u64, 1), c.keys - before.keys);
    try tt.expectEqual(@as(u64, 3), c.ix - before.ix);
    try tt.expectEqual(@as(u64, 1), c.updates - before.updates);
    try tt.expectEqual(@as(u64, 4), c.blocks);
    try tt.expectEqual(@as(u64, g.calls), c.calls - F.E.LAST.calls);
    try tt.expectEqual(@as(u64, g.keys), c.keys - F.E.LAST.keys);
    try tt.expectEqualStrings("keys rows\t1\ntext rows#\t3\n", holeLines(F, snap, &buf));
    try tt.expectEqualStrings("0 1 2", F.ixs(&b));

    // The debug check calls every hole again (STAT_CALLS is restored): no count, no bucket.
    const checked = F.E.counts();
    const snap2 = F.E.snapshot();
    defer A.free(snap2);
    try tt.expectEqualStrings("", F.law());
    c = F.E.counts();
    // `law` is a select refresh of the root: one update that calls nothing.
    try tt.expectEqual(checked.calls, c.calls);
    try tt.expectEqual(checked.updates + 1, c.updates);
    try tt.expectEqualStrings("", holeLines(F, snap2, &buf));

    // `holeCountsIn` on fixed buffers (the web check host's, RT1b2): the same text, and the
    // text list given its room up front grows in place, so its capacity is the whole buffer.
    var work: [4096]u8 align(8) = undefined;
    var room: [64]u8 align(8) = undefined;
    var wf = std.heap.FixedBufferAllocator.init(&work);
    var tf = std.heap.FixedBufferAllocator.init(&room);
    var text: std.ArrayList(u8) = .empty;
    text.ensureTotalCapacityPrecise(tf.allocator(), room.len) catch unreachable;
    F.E.holeCountsIn(wf.allocator(), snap, &text, tf.allocator());
    try tt.expectEqualStrings("keys rows\t1\ntext rows#\t3\n", text.items);
    try tt.expectEqual(@intFromPtr(&room), @intFromPtr(text.items.ptr));
    try F.stop();
}

test "reactivity counters (RT1a), no sets: every bucket reads all" {
    const F = Fake(6, false);
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(A);
    F.setRows("abc");
    try F.start(&rootOps("# /rows#"));
    const snap = F.E.snapshot();
    defer A.free(snap);
    const g = F.drop(0);
    try tt.expectEqual(@as(u64, g.calls), F.E.counts().calls - F.E.LAST.calls);
    // The range call and both holes of the 2 moved items.
    try tt.expectEqualStrings("keys all\t1\ntext all\t4\n", holeLines(F, snap, &buf));
    try F.stop();
}
