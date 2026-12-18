//! Tests of the origin of an item write in the shared engine (SE1, docs/BOINK_SIGNALS.md 4.6):
//! the hot item of an each is the item of the write only in the each that holds it. Three
//! eaches over one list of rows: the first with a write and a drop self in each item, a
//! second with other keys (the row's letter and "z"), a third with the same keys as the
//! first. A write in an item of the first refreshes that item only in the first; the other
//! two refresh as for a write from outside their items. A step keeps the handle of its item
//! (index and generation): a new block at a freed index is not the step. On a host with read
//! and write sets, with the debug check after each step.
//!
//! A fake host: a function is a number, a string a slice. A row is a letter (its key) and a
//! value; an item's hole shows its row's value.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("origin test: a path the test does not use");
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

// Holes: the keys of the rows (their letters), the other keys (letter and "z"; after a drop,
// two more keys: "b" and "y"), a row's value.
const F_KEYS: u32 = 1;
const F_ZKEYS: u32 = 2;
const F_V: u32 = 3;
// Acts of an item: set its row's value; drop self.
const F_SET: u32 = 10;
const F_DROP: u32 = 11;
const NF = 12;

/// <div> {#each rows} <li [click: set] [drop: drop self]>{v}</li> {/each}
///       {#each rows (other keys)} <i>{v}</i> {/each} {#each rows} <b>{v}</b> {/each} </div>
const OPS = [_]TOp{
    .{ .code = compile.EL, .n = 3, .a = .{ .s = "div" } },
    .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.ON, .a = .{ .s = "click /rows" }, .act = F_SET },
    // Drop self: `n` 1.
    .{ .code = compile.ON, .n = 1, .a = .{ .s = "drop /rows" }, .act = F_DROP },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.v" }, .text = F_V },
    .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_ZKEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "i" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.v" }, .text = F_V },
    .{ .code = compile.EACH, .b = .{ .s = "/rows" }, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.v" }, .text = F_V },
};

/// The handlers of an item of the first each.
const H_SET = 0;
const H_DROP = 1;

const LETTERS = "abcdefghijklmnopqrstuvwxyz";
const ZKEYS = "azbzczdzezfz";

/// A fake host with read and write sets; `host` gives each test its own engine.
fn Fake(comptime host: u8) type {
    return struct {
        /// The rows: a letter (the key) and a value each.
        pub var ROWS: [8]u8 = undefined;
        pub var VALS: [8]u8 = undefined;
        pub var NROWS: usize = 0;
        /// A drop self ran: the other keys get two more.
        pub var DROPPED: bool = false;
        pub var KEYS: [10]TS = undefined;
        /// Calls by function.
        pub var CALLS: [NF]u32 = @splat(0);

        pub fn setRows(comptime rs: []const u8) void {
            @memcpy(ROWS[0..rs.len], rs);
            @memset(VALS[0..rs.len], 'x');
            NROWS = rs.len;
            DROPPED = false;
        }

        fn letter(ch: u8) []const u8 {
            const k = ch - 'a';
            return LETTERS[k .. k + 1];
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
                    // The keys (env: none), or a range for a drop self (env: at, count).
                    F_KEYS => {
                        const ks: *KeyList = @ptrCast(@alignCast(out));
                        if (env.len == 0) {
                            for (ROWS[0..NROWS], 0..) |ch, n| KEYS[n] = .{ .s = letter(ch) };
                            ks.* = .{ .elements_ptr = &KEYS, .length = NROWS, .capacity_or_alloc_ptr = NROWS };
                            return;
                        }
                        if (env.len != 2) unused();
                        const at: usize = @intCast(env[0]);
                        const cnt: usize = if (at < NROWS) 1 else 0;
                        if (cnt == 1) KEYS[0] = .{ .s = letter(ROWS[at]) };
                        ks.* = .{ .elements_ptr = &KEYS, .length = cnt, .capacity_or_alloc_ptr = cnt };
                    },
                    F_ZKEYS => {
                        if (env.len != 0) unused();
                        const ks: *KeyList = @ptrCast(@alignCast(out));
                        for (ROWS[0..NROWS], 0..) |ch, n| {
                            const k: usize = (ch - 'a') * 2;
                            KEYS[n] = .{ .s = ZKEYS[k .. k + 2] };
                        }
                        var cnt = NROWS;
                        if (DROPPED) {
                            KEYS[cnt] = .{ .s = "b" };
                            KEYS[cnt + 1] = .{ .s = "y" };
                            cnt += 2;
                        }
                        ks.* = .{ .elements_ptr = &KEYS, .length = cnt, .capacity_or_alloc_ptr = cnt };
                    },
                    F_V => {
                        const at: usize = @intCast(env[env.len - 1]);
                        const v: []const u8 = if (at < NROWS) LETTERS[VALS[at] - 'a' ..][0..1] else "-";
                        @as(*TS, @ptrCast(@alignCast(out))).* = rocStr(v);
                    },
                    F_SET => VALS[@intCast(env[env.len - 1])] = 'z',
                    F_DROP => {
                        const at: usize = @intCast(env[env.len - 1]);
                        for (at..NROWS - 1) |n| {
                            ROWS[n] = ROWS[n + 1];
                            VALS[n] = VALS[n + 1];
                        }
                        NROWS -= 1;
                        DROPPED = true;
                    },
                    else => unused(),
                }
            }
            pub fn oom() noreturn {
                @panic("origin test: out of memory");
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
            const own = try A.dupe(TOp, &OPS);
            VIEW = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
            const rt = E.addTemplates(VIEW);
            try tt.expectEqual(@as(u32, 0), E.mountBlock(rt, NONE, .root, "", 0, NONE));
        }

        /// Fire handler `n` of item `k` of the first each; the calls by function.
        pub fn fire(k: usize, n: u32) [NF]u32 {
            CALLS = @splat(0);
            E.runActs(E.blk(0).slots[0].kids.items[k], n, .{}, false);
            return CALLS;
        }

        /// The debug check over the whole tree after a select refresh: the broken promises, "" when none.
        pub fn law() []const u8 {
            E.REPORT.clearRetainingCapacity();
            E.CHECK = true;
            defer E.CHECK = false;
            E.writeFrom(0);
            E.refreshAll(.select);
            return E.REPORT.items;
        }

        /// The keys, then the values, of the items of each `si`, each item as "key=value".
        pub fn shown(buf: []u8, si: usize) []const u8 {
            var at: usize = 0;
            for (E.blk(0).slots[si].kids.items, 0..) |kid, n| {
                const s = std.fmt.bufPrint(buf[at..], "{s}{s}={s}", .{ if (n > 0) " " else "", E.blk(kid).key.items, E.blk(kid).cells[0].text.items }) catch unreachable;
                at += s.len;
            }
            return buf[0..at];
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

test "origin (SE1): a write in an item refreshes that item in its own each only; a sibling each with other keys or the same keys refreshes its kept items as for a write from outside" {
    const F = Fake(1);
    var b: [96]u8 = undefined;
    F.setRows("abc");
    try F.start();
    try tt.expectEqualStrings("a=x b=x c=x", F.shown(&b, 0));
    try tt.expectEqualStrings("az=x bz=x cz=x", F.shown(&b, 1));

    // A write in item 0 of the first each. The first: its keys and the hot item's hole. The
    // second (other keys) and the third (the same keys): their keys and their 3 kept items.
    const c = F.fire(0, H_SET);
    try tt.expectEqual(@as(u32, 2), c[F_KEYS]);
    try tt.expectEqual(@as(u32, 1), c[F_ZKEYS]);
    try tt.expectEqual(@as(u32, 7), c[F_V]);
    try tt.expectEqualStrings("a=z b=x c=x", F.shown(&b, 0));
    try tt.expectEqualStrings("az=z bz=x cz=x", F.shown(&b, 1));
    try tt.expectEqualStrings("a=z b=x c=x", F.shown(&b, 2));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "origin (SE1): a drop self; the freed index is taken by a new item of the sibling each with the writer's key, and it is not the step (its generation)" {
    const F = Fake(2);
    var b: [96]u8 = undefined;
    F.setRows("abc");
    try F.start();
    const writer = F.E.blk(0).slots[0].kids.items[1];
    const handle = F.E.handleOf(writer);

    // A drop self of item 1 ("b") of the first each: its range call, no keys call of the
    // first. The second gets "b" and "y", past the rows ("-"), mounted from the end: "y" takes
    // the index its own "bz" freed, "b" the writer's. The third removes "b".
    const c = F.fire(1, H_DROP);
    try tt.expectEqual(@as(u32, 2), c[F_KEYS]);
    try tt.expectEqual(@as(u32, 1), c[F_ZKEYS]);
    try tt.expectEqualStrings("a=x c=x", F.shown(&b, 0));
    try tt.expectEqualStrings("az=x cz=x b=- y=-", F.shown(&b, 1));
    try tt.expectEqualStrings("a=x c=x", F.shown(&b, 2));
    // The origin step is the freed writer; the new item "b" of the second each has its index
    // but not its handle.
    try tt.expectEqual(@as(usize, 1), F.E.STEPS.items.len);
    try tt.expectEqual(handle, F.E.STEPS.items[0].id);
    const reused = F.E.blk(0).slots[1].kids.items[2];
    try tt.expectEqual(writer, reused);
    try tt.expect(F.E.handleOf(reused) != handle);
    try tt.expectEqualStrings("", F.law());

    // A write in item 0 after the drop: the hot item of the first each only.
    const d = F.fire(0, H_SET);
    try tt.expectEqualStrings("a=z c=x", F.shown(&b, 0));
    try tt.expectEqualStrings("az=z cz=x b=- y=-", F.shown(&b, 1));
    try tt.expectEqualStrings("a=z c=x", F.shown(&b, 2));
    try tt.expectEqual(@as(u32, 1 + 4 + 2), d[F_V]);
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

// Block handles (BL, option B): the index in the low 32 bits, a 21-bit generation above it.

test "handles (H1): pack and unpack keep the index and the generation; a wrong generation or an index past the blocks is no block" {
    const E = Fake(3).E;
    const two20: u32 = 1 << 20;
    for ([_]u32{ 0, 1, two20, two20 + 1, NONE - 1 }) |i| {
        for ([_]u32{ 0, 1, 1 << 12, E.GEN_MAX }) |g| {
            const h = E.pack(i, g);
            try tt.expectEqual(i, E.indexOf(h));
            try tt.expectEqual(g, E.genOf(h));
            // One exact JS Number: below 2^53.
            try tt.expect(h < (@as(u64, 1) << 53));
        }
    }
    try tt.expectEqual(@as(u32, (1 << 21) - 1), E.GEN_MAX);
    try tt.expect(E.NO_HANDLE != E.pack(0, 0));

    const F = Fake(3);
    F.setRows("abc");
    try F.start();
    const kid = F.E.blk(0).slots[0].kids.items[1];
    const g = F.E.blk(kid).gen;
    try tt.expectEqual(@as(?u32, kid), F.E.unpack(F.E.pack(kid, g)));
    try tt.expectEqual(@as(?u32, kid), F.E.liveBlock(F.E.handleOf(kid)));
    try tt.expectEqual(@as(?u32, null), F.E.unpack(F.E.pack(kid, g + 1)));
    try tt.expectEqual(@as(?u32, null), F.E.liveBlock(F.E.pack(kid, g + (1 << 12))));
    const len: u32 = @intCast(F.E.BLOCKS.items.len);
    try tt.expectEqual(@as(?u32, null), F.E.unpack(F.E.pack(len, 0)));
    try tt.expectEqual(@as(?u32, null), F.E.unpack(F.E.pack(len + two20, 0)));
    try tt.expectEqual(@as(?u32, null), F.E.unpack(F.E.NO_HANDLE));
    try F.stop();
}

test "handles (H2): a slot's generation goes past 12 bits; the old handle is dead" {
    const F = Fake(4);
    var b: [96]u8 = undefined;
    F.setRows("abc");
    try F.start();
    const writer = F.E.blk(0).slots[0].kids.items[1];
    F.E.blk(writer).gen = 4095;
    const old = F.E.handleOf(writer);
    // The drop self frees the writer (generation 4096); "b" of the second each takes its index.
    _ = F.fire(1, H_DROP);
    try tt.expectEqualStrings("az=x cz=x b=- y=-", F.shown(&b, 1));
    const reused = F.E.blk(0).slots[1].kids.items[2];
    try tt.expectEqual(writer, reused);
    try tt.expectEqual(@as(u32, 4096), F.E.blk(reused).gen);
    try tt.expectEqual(F.E.pack(writer, 4096), F.E.handleOf(reused));
    try tt.expectEqual(@as(?u32, null), F.E.liveBlock(old));
    try tt.expectEqual(@as(?u32, reused), F.E.liveBlock(F.E.handleOf(reused)));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "handles (H3): a slot freed at the last generation is retired, not used again" {
    const F = Fake(5);
    var b: [96]u8 = undefined;
    F.setRows("abc");
    try F.start();
    const writer = F.E.blk(0).slots[0].kids.items[1];
    F.E.blk(writer).gen = F.E.GEN_MAX;
    const old = F.E.handleOf(writer);
    _ = F.fire(1, H_DROP);
    try tt.expectEqualStrings("az=x cz=x b=- y=-", F.shown(&b, 1));
    // The generation wrapped to 0: the slot is not in the free list, and no new item has it.
    try tt.expectEqual(@as(u32, 0), F.E.blk(writer).gen);
    try tt.expect(!F.E.blk(writer).live);
    try tt.expect(std.mem.indexOfScalar(u32, F.E.FREE_BLOCKS.items, writer) == null);
    for (F.E.blk(0).slots[1].kids.items) |k| try tt.expect(k != writer);
    try tt.expectEqual(@as(?u32, null), F.E.liveBlock(old));
    try tt.expectEqual(@as(?u32, null), F.E.liveBlock(F.E.pack(writer, 0)));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "handles (H4): node handles past maxInt(u32) do not fit; the mount fails instead of wrapping" {
    const E = Fake(6).E;
    const keep = E.NEXT_HANDLE;
    defer E.NEXT_HANDLE = keep;
    E.NEXT_HANDLE = NONE - 5;
    try tt.expectEqual(@as(?u32, NONE - 5), E.takeNodes(3));
    try tt.expectEqual(NONE - 2, E.NEXT_HANDLE);
    try tt.expectEqual(@as(?u32, null), E.takeNodes(3));
    try tt.expectEqual(NONE - 2, E.NEXT_HANDLE);
    try tt.expectEqual(@as(?u32, NONE - 2), E.takeNodes(2));
    // NONE itself is no node: nothing more fits.
    try tt.expectEqual(@as(?u32, null), E.takeNodes(1));
    try tt.expectEqual(@as(?u32, null), E.takeNodes(NONE));
}
