//! Tests of the lazy slot of the shared engine (WN1, .tmp/design/v005/wn.md 3.2). A lazy each (op LAZY) mounts the rows at places `[start, end)` of
//! its list and the pinned row. The host moves the places (`lazyRange`: a window move, so the
//! rows it mounts or unmounts play no intro, outro or FLIP, MC4), pins the row with the focus
//! (`lazyPin`) and finds a key (`lazyFind`); after each refresh it gets one LAZY record. A
//! model write inside the places plays the rows' intro, outro and FLIP; a row that crosses an
//! edge plays nothing (MC4b, from the header's edge keys). Edit reports (PF) mark the rows
//! they update: a report at a place outside the places calls no row hole. Scroll anchoring:
//! a write that moves the first row in view reports the shift. The dev warning: once for an
//! each that is not lazy with 1,000 rows or more, never for a lazy one, none without `dev`.
//!
//! A fake host: a function is a number, a string is a slice. The model is a list of letters;
//! the keys and header holes read the range from the env, as `Lift.lazy_keys` and
//! `Lift.lazy_header` do.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("lazy test: a path the test does not use");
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

// Functions: the lazy each's keys and header, a row's letter, the act of the handlers (it
// runs the test's steps), the range handler (a subscription), the keys of a plain each.
const F_KEYS: u32 = 1;
const F_HEAD: u32 = 2;
const F_N: u32 = 3;
const F_ACT: u32 = 4;
const F_RANGE: u32 = 5;
const F_BIG: u32 = 6;
const NF = 7;

/// <div [rows: edits by report of rows] [plain: a write of rows] [scroll: a window move]>
/// {stored mark} {#each rows lazy={{ initial: 3, overscan: 1, stripe: 6 }} onrange} (the carrier: options, range handler, item) <li data-boink-t="css" data-boink-animate="flip">{r}</li> {/each} </div>
const ROOT = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.ON, .a = .{ .s = "rows =/rows" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "plain /rows" }, .act = F_ACT },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "=" } },
    .{ .code = compile.LAZY, .b = .{ .s = "/rows /rows" }, .keys = F_KEYS, .text = F_HEAD },
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "3 1 6 0" } },
    .{ .code = compile.SUB, .a = .{ .s = "range" }, .act = F_RANGE },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.n" }, .text = F_N },
};

/// ROOT with the write labels of the range handler as a label scope around its SUB (what boink
/// writes for `onrange={|r| shown = r}`: `Lift.scope`): LAZY, carrier, KEYED, SUB, item.
const ROOT_SCOPED = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.ON, .a = .{ .s = "rows =/rows" }, .act = F_ACT },
    .{ .code = compile.ON, .a = .{ .s = "plain /rows" }, .act = F_ACT },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "=" } },
    .{ .code = compile.LAZY, .b = .{ .s = "/rows /rows" }, .keys = F_KEYS, .text = F_HEAD },
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "3 1 6 0" } },
    .{ .code = compile.KEYED, .n = compile.LABEL_SCOPE, .a = .{ .s = "/shown" } },
    .{ .code = compile.SUB, .a = .{ .s = "range" }, .act = F_RANGE },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.TEXT_OF, .b = .{ .s = "/rows.n" }, .text = F_N },
};

/// <ul> {#each big} <li>{r}</li> {/each} {#each rows lazy} <li>{r}</li> {/each} </ul>: the dev warning.
const BIG_ROOT = [_]TOp{
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "ul" } },
    .{ .code = compile.ON, .a = .{ .s = "plain /rows" }, .act = F_ACT },
    .{ .code = compile.EACH, .keys = F_BIG },
    .{ .code = compile.EL, .n = 0, .a = .{ .s = "li" } },
    .{ .code = compile.LAZY, .b = .{ .s = "/rows /rows" }, .keys = F_KEYS, .text = F_HEAD },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "2000 4 2 0" } },
    .{ .code = compile.EL, .n = 0, .a = .{ .s = "li" } },
};

const H_ROWS = 0;
const H_PLAIN = 1;

/// One step of a handler's act: change the list (`plain`: no report; else the report too).
const Step = struct { op: enum { prepend, insert, remove, update, append, replace }, a: usize = 0, n: usize = 1, plain: bool = false };

const Kind = enum { intro, leave, revive, flip, clone, remove };

fn Fake(comptime dev_on: bool, comptime host: u8) type {
    return struct {
        pub var L: [2048]u8 = undefined;
        pub var N: usize = 0;
        pub var NEXT: u8 = 'm';
        pub var STEPS: []const Step = &.{};
        pub var CALLS: [NF]u32 = @splat(0);
        pub var KEYS: [2048]TS = undefined;
        pub var KEYBUF: [2048][24]u8 = undefined;
        /// A paged list (MC-S23, `Lift.lazy_paged_keys`): `COUNT` places, the letters at places
        /// `OFFSET` to `OFFSET + N`; null: the places are the letters.
        pub var COUNT: ?usize = null;
        pub var OFFSET: usize = 0;
        pub var BIG_N: usize = 0;
        pub var LOG: [256]Kind = undefined;
        pub var NLOG: usize = 0;
        pub var REC: ?Engine(H).LazyOp = null;
        pub var NREC: usize = 0;
        pub var WARN: usize = 0;
        pub var WARN_N: u32 = 0;

        pub fn set(comptime rows: []const u8) void {
            @memcpy(L[0..rows.len], rows);
            N = rows.len;
            NEXT = 'm';
        }

        fn log(k: Kind) void {
            // The dev warning test mounts thousands of rows: the log keeps the first 256.
            if (NLOG == LOG.len) return;
            LOG[NLOG] = k;
            NLOG += 1;
        }

        pub fn count(k: Kind) usize {
            var n: usize = 0;
            for (LOG[0..NLOG]) |g| n += @intFromBool(g == k);
            return n;
        }

        fn insert(at: usize, ch: u8) void {
            var n = N;
            while (n > at) : (n -= 1) L[n] = L[n - 1];
            L[at] = ch;
            N += 1;
        }

        fn report(op: []const u8, comptime fmt: []const u8, args: anytype) void {
            var buf: [32]u8 = undefined;
            E.addEdit(op, std.fmt.bufPrint(&buf, fmt, args) catch unreachable);
        }

        fn run(s: Step) void {
            switch (s.op) {
                .prepend, .insert, .append => {
                    const at = if (s.op == .prepend) 0 else if (s.op == .append) N else s.a;
                    for (0..s.n) |k| {
                        insert(at + k, NEXT);
                        NEXT += 1;
                    }
                    if (s.plain) return;
                    if (s.op == .insert) report("insert", "{d} {d}", .{ s.a, s.n }) else report(@tagName(s.op), "{d}", .{s.n});
                },
                .remove => {
                    for (s.a..N - 1) |n| L[n] = L[n + 1];
                    N -= 1;
                    if (!s.plain) report("remove", "{d}", .{s.a});
                },
                .update => if (!s.plain) report("update", "{d}", .{s.a}),
                .replace => {
                    L[s.a] = NEXT;
                    NEXT += 1;
                },
            }
        }

        /// The range in the env: start, end (clamped to the length) and the pinned place.
        fn plan(env: []const u64) struct { start: usize, end: usize, pin: ?usize } {
            const len = COUNT orelse N;
            if (env.len < 3) return .{ .start = 0, .end = len, .pin = null };
            const r = env[env.len - 3 ..];
            // A paged find (end NONE) stops at the end of the page.
            const hi = if (COUNT != null and r[1] == NONE) OFFSET + N else r[1];
            const end: usize = @intCast(@min(hi, len));
            const pin: ?usize = if (r[2] > 0 and r[2] - 1 < len) @intCast(r[2] - 1) else null;
            return .{ .start = @intCast(@min(r[0], end)), .end = end, .pin = pin };
        }

        /// The letter at `place`, or null at a place outside the page of a paged list.
        fn letter(place: usize) ?u8 {
            if (place < OFFSET or place - OFFSET >= N) return null;
            return L[place - OFFSET];
        }

        fn key(n: usize, at: usize, place: usize) void {
            const t = if (letter(place)) |ch|
                std.fmt.bufPrint(&KEYBUF[n], "\x01{d} {c}", .{ place - OFFSET, ch }) catch unreachable
            else
                std.fmt.bufPrint(&KEYBUF[n], "\x014294967295 \x02{d}", .{place}) catch unreachable;
            KEYS[at] = .{ .s = t };
        }

        /// The plain key (no index) at `place`, in `buf`.
        fn edge(buf: []u8, place: usize) []const u8 {
            if (letter(place)) |ch| {
                buf[0] = ch;
                return buf[0..1];
            }
            return std.fmt.bufPrint(buf, "\x02{d}", .{place}) catch unreachable;
        }

        fn keysOf(out: *anyopaque, env: []const u64) void {
            const p = plan(env);
            var n: usize = 0;
            if (p.pin) |q| if (q < p.start) {
                key(n, n, q);
                n += 1;
            };
            for (p.start..p.end) |x| {
                key(n, n, x);
                n += 1;
            }
            if (p.pin) |q| if (q >= p.end) {
                key(n, n, q);
                n += 1;
            };
            @as(*H.KeyList, @ptrCast(@alignCast(out))).* = .{ .elements_ptr = &KEYS, .length = n, .capacity_or_alloc_ptr = n };
        }

        fn headOf(out: *anyopaque, env: []const u64) void {
            const p = plan(env);
            const len = COUNT orelse N;
            var kb: [3][16]u8 = undefined;
            const a: ?[]const u8 = if (p.start > 0) edge(&kb[0], p.start - 1) else null;
            const z: ?[]const u8 = if (p.end < len) edge(&kb[1], p.end) else null;
            const q: ?[]const u8 = if (p.pin) |x| edge(&kb[2], x) else null;
            var buf: [96]u8 = undefined;
            var w: usize = (std.fmt.bufPrint(&buf, "{d}", .{len}) catch unreachable).len;
            for ([3]?[]const u8{ a, z, q }) |k| {
                w += ((if (k) |x| std.fmt.bufPrint(buf[w..], " {d}", .{x.len}) else std.fmt.bufPrint(buf[w..], " -", .{})) catch unreachable).len;
            }
            for ([3]?[]const u8{ a, z, q }) |k| {
                w += (std.fmt.bufPrint(buf[w..], " {s}", .{k orelse ""}) catch unreachable).len;
            }
            @as(*TS, @ptrCast(@alignCast(out))).* = H.rocStr(buf[0..w]);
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
            pub const dev = dev_on;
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
            pub fn rocStr(k: []const u8) TS {
                return .{ .s = A.dupe(u8, k) catch oom(), .own = true };
            }
            pub fn dropStr(s: TS) void {
                if (s.own) A.free(s.s);
            }
            pub fn dropKeys(_: KeyList) void {}
            pub fn callErased(f: u32, out: *anyopaque, arg: *const CallArg) void {
                CALLS[f] += 1;
                const env = arg.env.items();
                switch (f) {
                    F_KEYS => keysOf(out, env),
                    F_HEAD => headOf(out, env),
                    F_N => {
                        const at: usize = @intCast(env[env.len - 1]);
                        @as(*TS, @ptrCast(@alignCast(out))).* = rocStr(if (at < N) L[at .. at + 1] else "?");
                    },
                    F_ACT => for (STEPS) |s| run(s),
                    F_RANGE => {},
                    F_BIG => {
                        for (0..BIG_N) |k| KEYS[k] = .{ .s = std.fmt.bufPrint(&KEYBUF[k], "b{d}", .{k}) catch unreachable };
                        @as(*KeyList, @ptrCast(@alignCast(out))).* = .{ .elements_ptr = &KEYS, .length = BIG_N, .capacity_or_alloc_ptr = BIG_N };
                    },
                    else => unused(),
                }
            }
            pub fn oom() noreturn {
                @panic("lazy test: out of memory");
            }
            pub fn fail(comptime msg: []const u8) noreturn {
                @panic(msg);
            }

            pub fn lowered(_: TTemplate) void {}
            pub fn dropLowered(_: TTemplate) void {}
            pub fn sendTemplate(_: u32, _: anytype) void {}
            pub fn clone(_: u32, _: u32, _: u32) void {
                log(.clone);
            }
            pub fn writeHole(_: u32, _: anytype, _: []const u8, _: bool) void {}
            pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
            pub fn on(_: u32, _: anytype, _: u32) void {}
            pub fn sub(_: u32, _: anytype, _: u32) void {}
            pub fn unsub(_: u32, _: u32) void {}
            pub fn move(_: u32, _: u32) void {}
            pub fn remove(_: u32) void {
                log(.remove);
            }
            pub fn intro(_: u32) void {
                log(.intro);
            }
            pub fn leave(_: u32) void {
                log(.leave);
            }
            pub fn revive(_: u32) void {
                log(.revive);
            }
            pub fn flip(_: u32) void {
                log(.flip);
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
            pub fn lazy(r: *const Engine(H).LazyOp) void {
                REC = r.*;
                NREC += 1;
            }
            pub fn bigEach(_: u32, _: u32, n: u32) void {
                WARN += 1;
                WARN_N = n;
            }
        };
        pub const E = Engine(H);

        var VIEW: TTemplate = undefined;

        pub fn start(comptime ops: []const TOp) !void {
            const own = try A.dupe(TOp, ops);
            VIEW = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
            const rt = E.addTemplates(VIEW);
            try tt.expectEqual(@as(u32, 0), E.mountBlock(rt, NONE, .root, "", 0, NONE));
        }

        /// Run handler `h` of the root with `steps`; the log and calls of that update.
        pub fn fire(h: u32, steps: []const Step) [NF]u32 {
            STEPS = steps;
            CALLS = @splat(0);
            NLOG = 0;
            E.runActs(0, h, .{}, false);
            return CALLS;
        }

        /// The host moves the places of the lazy slot (slot `si` of the root).
        pub fn range(si: u32, s: u32, e: u32, view: u32) [NF]u32 {
            CALLS = @splat(0);
            NLOG = 0;
            E.lazyRange(E.handleOf(0), si, s, e, view);
            return CALLS;
        }

        /// The debug check over the whole tree: "" when every hole, key and row is right.
        pub fn law() []const u8 {
            E.REPORT.clearRetainingCapacity();
            E.CHECK = true;
            defer E.CHECK = false;
            E.writeFrom(0);
            E.refreshAll(.select);
            return E.REPORT.items;
        }

        /// The letters of the rows of slot `si` of the root, in order.
        pub fn shown(buf: []u8, si: usize) []const u8 {
            var at: usize = 0;
            for (E.blk(0).slots[si].kids.items) |kid| {
                const t = E.blk(kid).key.items;
                @memcpy(buf[at..][0..t.len], t);
                at += t.len;
            }
            return buf[0..at];
        }

        pub fn stop() !void {
            E.removeRoot();
            try tt.expectEqual(@as(u32, 0), E.LIVE);
            try tt.expectEqual(@as(u32, 0), E.LEAVING);
            if (dev_on) E.devDeinit() else E.freeAllTemplates();
            A.free(VIEW.ops.items());
            inline for (.{ &E.BLOCKS, &E.FREE_BLOCKS, &E.ENV, &E.STEPS, &E.STEP_BYTES, &E.SEL_OLD, &E.REPORT, &E.LAZY_EDGES, &E.LAZY_SEL, &E.BIG_SEEN }) |l| {
                l.deinit(A);
                l.* = .empty;
            }
        }
    };
}

test "lazy slot: the first refresh mounts [0, initial); a range move mounts and unmounts with no intro, outro or FLIP; a write inside the places plays them (MC4)" {
    const F = Fake(true, 1);
    var b: [64]u8 = undefined;
    F.set("abcdefghij");
    try F.start(&ROOT);
    try tt.expectEqualStrings("abc", F.shown(&b, 0));
    // The LAZY record of the mount: the places, the length, the range handler (subscription 0), the options.
    const r0 = F.REC.?;
    try tt.expectEqual(@as(u32, 10), r0.len);
    try tt.expectEqual(@as(u32, 0), r0.start);
    try tt.expectEqual(@as(u32, 3), r0.end);
    try tt.expectEqual(NONE, r0.pin);
    try tt.expectEqual(@as(u32, 0), r0.range);
    try tt.expectEqual(@as(u32, 3), r0.initial);
    try tt.expectEqual(@as(u32, 1), r0.overscan);
    try tt.expectEqual(@as(u32, 6), r0.stripe);
    try tt.expectEqual(@as(u32, 0), r0.slot);
    try tt.expectEqual(F.E.handleOf(0), r0.block);
    try tt.expectEqualStrings("", F.law());

    // A range move: two plan holes (header and keys), the holes of the rows that come in; no animation.
    const c = F.range(0, 2, 5, 2);
    try tt.expectEqualStrings("cde", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 1), c[F_HEAD]);
    try tt.expectEqual(@as(u32, 1), c[F_KEYS]);
    try tt.expectEqual(@as(u32, 2), c[F_N]);
    try tt.expectEqual(@as(usize, 2), F.count(.clone));
    try tt.expectEqual(@as(usize, 2), F.count(.remove));
    try tt.expectEqual(@as(usize, 0), F.count(.intro) + F.count(.leave) + F.count(.flip));
    try tt.expect(!F.E.WINDOW_MOVE);
    try tt.expectEqual(@as(u32, 2), F.REC.?.start);
    try tt.expectEqual(@as(u32, 5), F.REC.?.end);
    try tt.expectEqualStrings("", F.law());

    // A plain write inside the places: an insert at place 3 plays its intro and the flip; the
    // row pushed out through the bottom edge plays nothing (MC4b: it is the new edge row).
    _ = F.fire(H_PLAIN, &.{.{ .op = .insert, .a = 3, .plain = true }});
    try tt.expectEqualStrings("cmd", F.shown(&b, 0));
    try tt.expectEqual(@as(usize, 1), F.count(.intro));
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(@as(usize, 0), F.count(.leave));
    try tt.expectEqual(@as(usize, 1), F.count(.remove));
    try tt.expectEqualStrings("", F.law());

    // A removal inside the places: the row leaves (its outro); the row that comes in through the
    // bottom edge plays no intro.
    _ = F.fire(H_PLAIN, &.{.{ .op = .remove, .a = 3, .plain = true }});
    try tt.expectEqualStrings("cde", F.shown(&b, 0));
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqual(@as(usize, 0), F.count(.intro));
    try tt.expectEqual(@as(u32, 1), F.E.LEAVING);
    try F.stop();
}

test "lazy slot: an insert above the places shifts the rows across the top edge with no animation, and reports the anchor shift; a short and an empty list" {
    const F = Fake(true, 2);
    var b: [64]u8 = undefined;
    F.set("abcdefghij");
    try F.start(&ROOT);
    // The first row in view is place 3 (d).
    _ = F.range(0, 2, 6, 3);
    try tt.expectEqualStrings("cdef", F.shown(&b, 0));
    // Two rows inserted at 0 (a plain write): the places stay [2, 6) (index stable), so b and a
    // come in through the top edge and e, f go out through the bottom edge: no intro, no leave.
    _ = F.fire(H_PLAIN, &.{.{ .op = .prepend, .n = 2, .plain = true }});
    try tt.expectEqualStrings("abcd", F.shown(&b, 0));
    try tt.expectEqual(@as(usize, 0), F.count(.intro) + F.count(.leave));
    // d, the first row in view, moved from place 3 to 5: the host moves the range by 2.
    try tt.expectEqual(@as(i32, 2), F.REC.?.shift);
    try tt.expectEqualStrings("", F.law());
    _ = F.range(0, 4, 8, 5);
    try tt.expectEqualStrings("cdef", F.shown(&b, 0));
    try tt.expectEqual(@as(i32, 0), F.REC.?.shift);
    // A list shorter than the places: they clamp; the list grows again: the asked places show.
    _ = F.fire(H_PLAIN, &.{ .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true }, .{ .op = .remove, .a = 0, .plain = true } });
    try tt.expectEqual(@as(u32, 2), F.REC.?.len);
    try tt.expectEqual(@as(u32, 2), F.REC.?.start);
    try tt.expectEqual(@as(u32, 2), F.REC.?.end);
    try tt.expectEqualStrings("", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    _ = F.fire(H_PLAIN, &.{.{ .op = .append, .n = 6, .plain = true }});
    try tt.expectEqual(@as(u32, 4), F.REC.?.start);
    try tt.expectEqual(@as(u32, 8), F.REC.?.end);
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "lazy slot: edit reports mark the rows they update; a report outside the places calls no row hole; a remove above the places shifts by key" {
    const F = Fake(true, 3);
    var b: [64]u8 = undefined;
    F.set("abcdefghij");
    try F.start(&ROOT);
    _ = F.range(0, 3, 7, 4);
    try tt.expectEqualStrings("defg", F.shown(&b, 0));
    // An update at place 1 (outside): the header only, no keys call, no row hole.
    var c = F.fire(H_ROWS, &.{.{ .op = .update, .a = 1 }});
    try tt.expectEqual(@as(u32, 0), c[F_KEYS]);
    try tt.expectEqual(@as(u32, 0), c[F_N]);
    // An update at place 5 (inside): that row's hole only.
    c = F.fire(H_ROWS, &.{.{ .op = .update, .a = 5 }});
    try tt.expectEqual(@as(u32, 0), c[F_KEYS]);
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqualStrings("", F.law());
    // A remove at place 1 (above): the places reconcile (header, keys), the row that comes in
    // through the bottom edge mounts (one hole); the rows that stay call nothing. e, the first
    // row in view, moved up one place.
    c = F.fire(H_ROWS, &.{.{ .op = .remove, .a = 1 }});
    try tt.expectEqualStrings("efgh", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 1), c[F_KEYS]);
    try tt.expectEqual(@as(u32, 1), c[F_N]);
    try tt.expectEqual(@as(i32, -1), F.REC.?.shift);
    try tt.expectEqualStrings("", F.law());
    // A remove at place 8 (below the places): header and keys, no row hole.
    c = F.fire(H_ROWS, &.{.{ .op = .remove, .a = 8 }});
    try tt.expectEqualStrings("efgh", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 0), c[F_N]);
    try tt.expectEqual(@as(u32, 8), F.REC.?.len);
    try tt.expectEqualStrings("", F.law());
    // An insert inside the places and an update of a row that stays: the new row mounts, the
    // updated row refreshes, no other row.
    c = F.fire(H_ROWS, &.{ .{ .op = .insert, .a = 5 }, .{ .op = .update, .a = 4 } });
    try tt.expectEqualStrings("efmg", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 2), c[F_N]);
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "lazy slot: the pin keeps the focused row mounted out of the places while its key is at its place; find gives a key's place" {
    const F = Fake(true, 4);
    var b: [64]u8 = undefined;
    F.set("abcdefghij");
    try F.start(&ROOT);
    const kids = F.E.blk(0).slots[0].kids.items;
    // Pin b (place 1), then scroll down: b stays mounted before the places.
    F.E.lazyPin(F.E.handleOf(0), 0, F.E.handleOf(kids[1]));
    try tt.expectEqual(@as(u32, 1), F.REC.?.pin);
    _ = F.range(0, 5, 8, 5);
    try tt.expectEqualStrings("bfgh", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    // Scroll back over it: it is one of the places again, mounted once.
    _ = F.range(0, 0, 3, 0);
    try tt.expectEqualStrings("abc", F.shown(&b, 0));
    _ = F.range(0, 6, 9, 6);
    try tt.expectEqualStrings("bghi", F.shown(&b, 0));
    // A write that puts another key at its place unpins it.
    _ = F.fire(H_PLAIN, &.{.{ .op = .replace, .a = 1, .plain = true }});
    try tt.expectEqual(NONE, F.REC.?.pin);
    try tt.expectEqualStrings("ghi", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    // Pin h (inside the places), scroll up past it: it stays after the places; unpin: it goes.
    F.E.lazyPin(F.E.handleOf(0), 0, F.E.handleOf(F.E.blk(0).slots[0].kids.items[1]));
    _ = F.range(0, 0, 2, 0);
    try tt.expectEqualStrings("amh", F.shown(&b, 0));
    F.NLOG = 0;
    F.E.lazyPin(F.E.handleOf(0), 0, NONE);
    try tt.expectEqualStrings("am", F.shown(&b, 0));
    try tt.expectEqual(@as(usize, 0), F.count(.leave));
    try tt.expectEqualStrings("", F.law());
    // Find: the place of a key, one keys call over every place.
    F.CALLS = @splat(0);
    try tt.expectEqual(@as(?u32, 7), F.E.lazyFind(F.E.handleOf(0), 0, "h"));
    try tt.expectEqual(@as(?u32, null), F.E.lazyFind(F.E.handleOf(0), 0, "z"));
    try tt.expectEqual(@as(u32, 2), F.CALLS[F_KEYS]);
    try F.stop();
}

test "lazy slot: the range handler's write labels are a label scope between the carrier and its SUB: it compiles, and the range handler fires" {
    const F = Fake(true, 6);
    var b: [64]u8 = undefined;
    F.set("abcdefghij");
    try F.start(&ROOT_SCOPED);
    try tt.expectEqualStrings("abc", F.shown(&b, 0));
    // The record names the subscription (0), found after the scope.
    try tt.expectEqual(@as(u32, 0), F.REC.?.range);
    // The handler runs: one call of the range act.
    F.CALLS = @splat(0);
    F.E.runActs(0, F.REC.?.range, .{}, true);
    try tt.expectEqual(@as(u32, 1), F.CALLS[F_RANGE]);
    _ = F.range(0, 2, 5, 2);
    try tt.expectEqualStrings("cde", F.shown(&b, 0));
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}

test "dev warning: once for an each that is not lazy with 1,000 rows or more; never for a lazy each; none without dev" {
    const F = Fake(true, 5);
    F.BIG_N = 999;
    F.N = 1500;
    @memset(F.L[0..1500], 'x');
    try F.start(&BIG_ROOT);
    try tt.expectEqual(@as(usize, 0), F.WARN);
    // The lazy each mounted 1,500 rows (initial 2000): no warning for it.
    try tt.expectEqual(@as(usize, 1500), F.E.blk(0).slots[1].kids.items.len);
    F.BIG_N = 1000;
    _ = F.fire(0, &.{});
    try tt.expectEqual(@as(usize, 1), F.WARN);
    try tt.expectEqual(@as(u32, 1000), F.WARN_N);
    F.BIG_N = 1200;
    _ = F.fire(0, &.{});
    try tt.expectEqual(@as(usize, 1), F.WARN);
    try F.stop();

    const G = Fake(false, 6);
    G.BIG_N = 1200;
    G.N = 0;
    try G.start(&BIG_ROOT);
    _ = G.fire(0, &.{});
    try tt.expectEqual(@as(usize, 0), G.WARN);
    try G.stop();
}

test "lazy slot: a paged list (MC-S23): the length is the count, a place outside the page is a placeholder row, a new page puts its rows in" {
    const F = Fake(true, 7);
    var b: [128]u8 = undefined;
    F.set("abcde");
    F.COUNT = 1_000_000;
    F.OFFSET = 10;
    defer F.COUNT = null;
    defer F.OFFSET = 0;
    try F.start(&ROOT);
    // The mount: places [0, 3), outside the page; the record has the count as its length.
    try tt.expectEqualStrings("\x020\x021\x022", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 1_000_000), F.REC.?.len);
    try tt.expectEqual(@as(u32, 3), F.REC.?.end);
    // A placeholder row reads the index past the page: its text hole gives "?".
    try tt.expectEqual(@as(u32, 4294967295), F.E.blk(F.E.blk(0).slots[0].kids.items[0]).index);
    try tt.expectEqualStrings("", F.law());
    // Places 8 to 12: two placeholders, then a, b and c of the page.
    _ = F.range(0, 8, 13, 8);
    try tt.expectEqualStrings("\x028\x029abc", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 8), F.REC.?.start);
    try tt.expectEqual(@as(u32, 13), F.REC.?.end);
    // Find: a key of the page; the keys of a find stop at the end of the page (15 places, not 1,000,000).
    try tt.expectEqual(@as(?u32, 11), F.E.lazyFind(F.E.handleOf(0), 0, "b"));
    try tt.expectEqual(@as(?u32, null), F.E.lazyFind(F.E.handleOf(0), 0, "z"));
    // Far down the list: every row a placeholder, as many as the places.
    _ = F.range(0, 500_000, 500_004, 500_000);
    try tt.expectEqualStrings("\x02500000\x02500001\x02500002\x02500003", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 1_000_000), F.REC.?.len);
    // The page there lands (a write of the model): its rows replace the placeholders.
    F.OFFSET = 500_002;
    _ = F.fire(H_PLAIN, &.{});
    try tt.expectEqualStrings("\x02500000\x02500001ab", F.shown(&b, 0));
    try tt.expectEqual(@as(u32, 0), F.E.blk(F.E.blk(0).slots[0].kids.items[2]).index);
    try tt.expectEqualStrings("", F.law());
    try F.stop();
}
