//! Tests of leaving blocks and intros in the shared engine (docs/ANIMATION_DESIGN.md 4.2,
//! 4.3, step A4): a removed block with an outro leaves (removed from the live tree at once,
//! frozen, its nodes kept until the host calls `left`), nested leaves, a leaving block whose
//! parent is removed, the debug check, `devSwap` and `devDeinit` with a leaving block; and
//! revival (4.4, step A5): a leaving `show` part, `switch` branch or `each` item that a
//! refresh mounts again comes back (live, refreshed, `revive`), all under the leak-checking
//! allocator. FLIP (4.5, step A8): one `flip` with the each's anchor before the first insert,
//! removal or move of an each with the mark, with leaving and revived items, and `devSwap`. A fake host: a function is a number, a string is a
//! slice of the test allocator; the ops it gets are a log.

const std = @import("std");
const compile = @import("compile.zig");
const Engine = @import("engine.zig").Engine;

const tt = std.testing;
const A = tt.allocator;
const NONE = compile.NONE;

fn unused() noreturn {
    @panic("anim test: a path the test does not use");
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

/// Function numbers: the flag of the outer show, the keys of the each, an item's text,
/// the part's text, the flag of the inner show (global view), the key of a switch.
const F_SHOW = 1;
const F_KEYS = 2;
const F_ITEM = 3;
const F_TEXT = 4;
const F_INNER = 5;
const F_KEY = 6;

/// One op the host got: its kind and its words.
const Kind = enum { clone, remove, leave, intro, unsub, revive, move, sub, write, flip };
const Got = struct { kind: Kind, a: u32 = 0, b: u32 = 0, c: u32 = 0 };

/// A fake host with animation (`intro`, `leave`, `revive`, `flip`); `id` gives each test its own
/// engine; `with_sets` builds it with read and write sets.
fn Fake(comptime id: u32, comptime with_sets: bool) type {
    return struct {
        pub var SHOW: bool = true;
        pub var INNER: bool = true;
        pub var KEYS: [4]TS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
        pub var NKEYS: usize = 2;
        /// The values of the part's text, of an item's text and of the switch key.
        pub var TEXT: []const u8 = "t";
        pub var ITEM: []const u8 = "x";
        pub var KEY: []const u8 = "p";
        pub var LOG: [128]Got = undefined;
        pub var NLOG: usize = 0;
        /// Hole calls by function.
        pub var CALLS: [8]u32 = @splat(0);
        /// The last text written at each node handle.
        pub var SHOWN: [256][8]u8 = undefined;
        pub var SHOWN_LEN: [256]usize = @splat(0);

        fn log(g: Got) void {
            LOG[NLOG] = g;
            NLOG += 1;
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
            pub const roc_host: u8 = id;
            pub const gpa = A;

            pub const output = compile.Output.html;
            pub const gates = false;
            pub const sets = with_sets;
            pub const debug = true;
            pub const dev = true;
            pub const check_default = true;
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
            pub fn callErased(f: u32, out: anytype, arg: anytype) void {
                if (f < CALLS.len) CALLS[f] += 1;
                if (@TypeOf(out) == *TTemplate) {
                    // A switch branch: the key is in `ev` of the call (K1); the callee consumes it.
                    const key = arg.ev;
                    defer dropStr(key);
                    const ops: []const TOp = if (std.mem.eql(u8, key.s, "q")) &BRANCH_Q else if (std.mem.eql(u8, key.s, "r")) &BRANCH_R else &BRANCH_P;
                    const own = A.dupe(TOp, ops) catch oom();
                    out.* = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
                } else if (@TypeOf(out) == *KeyList) {
                    if (f != F_KEYS) unused();
                    out.* = .{ .elements_ptr = &KEYS, .length = NKEYS, .capacity_or_alloc_ptr = NKEYS };
                } else if (@TypeOf(out) == *TS) {
                    out.* = rocStr(switch (f) {
                        F_SHOW => if (SHOW) "1" else "",
                        F_INNER => if (INNER) "1" else "",
                        F_ITEM => ITEM,
                        F_TEXT => TEXT,
                        F_KEY => KEY,
                        else => unused(),
                    });
                } else unused();
            }
            pub fn oom() noreturn {
                @panic("anim test: out of memory");
            }
            pub fn fail(comptime msg: []const u8) noreturn {
                @panic(msg);
            }

            pub fn lowered(_: TTemplate) void {}
            pub fn dropLowered(t: TTemplate) void {
                A.free(t.ops.items());
            }
            pub fn sendTemplate(_: u32, _: anytype) void {}
            pub fn clone(ti: u32, base: u32, _: u32) void {
                log(.{ .kind = .clone, .a = ti, .b = base });
            }
            pub fn writeHole(node: u32, _: anytype, value: []const u8, _: bool) void {
                @memcpy(SHOWN[node][0..value.len], value);
                SHOWN_LEN[node] = value.len;
                log(.{ .kind = .write, .a = node });
            }
            pub fn writeStyle(_: u32, _: u32, _: anytype) void {}
            pub fn on(_: u32, _: anytype, _: u32) void {}
            pub fn sub(i: u32, _: anytype, k: u32) void {
                log(.{ .kind = .sub, .a = i, .b = k });
            }
            pub fn unsub(i: u32, k: u32) void {
                log(.{ .kind = .unsub, .a = i, .b = k });
            }
            pub fn move(i: u32, before: u32) void {
                log(.{ .kind = .move, .a = i, .b = before });
            }
            pub fn remove(i: u32) void {
                log(.{ .kind = .remove, .a = E.firstNode(i), .b = E.lastNode(i), .c = i });
            }
            pub fn intro(i: u32) void {
                log(.{ .kind = .intro, .a = E.firstNode(i), .b = E.lastNode(i), .c = i });
            }
            pub fn leave(i: u32) void {
                log(.{ .kind = .leave, .a = E.handleOf(i), .b = E.firstNode(i), .c = i });
            }
            pub fn revive(i: u32) void {
                log(.{ .kind = .revive, .a = E.firstNode(i), .b = E.lastNode(i), .c = i });
            }
            pub fn flip(anchor: u32) void {
                log(.{ .kind = .flip, .a = anchor });
            }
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

        /// Mount `ops` (copied to the test heap, as the root op list of a build).
        pub fn start(ops: []const TOp) !TTemplate {
            const own = try A.dupe(TOp, ops);
            const view: TTemplate = .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
            const root = E.addTemplates(view);
            try tt.expectEqual(@as(u32, 0), E.mountBlock(root, NONE, .root, "", 0, NONE));
            return view;
        }

        /// A refresh after a root write, then a select one (nothing changed), which runs
        /// the debug check over the whole tree: no broken promise. A leaving block still
        /// in its slot's kids would be told (the flag of a show, the item count of an each).
        pub fn refresh() !void {
            try refreshDeps(compile.ALL);
        }

        /// `refresh` after a write of the fields of read bits `deps` (a host with sets).
        pub fn refreshDeps(deps: u64) !void {
            NLOG = 0;
            E.writeFrom(0);
            E.DEPS = deps;
            E.refreshAll(.full);
            const n = NLOG;
            E.writeFrom(0);
            E.refreshAll(.select);
            try tt.expectEqual(n, NLOG);
            try tt.expectEqualStrings("", E.REPORT.items);
        }

        pub fn count(k: Kind) usize {
            var n: usize = 0;
            for (LOG[0..NLOG]) |g| n += @intFromBool(g.kind == k);
            return n;
        }

        /// The first op of kind `k` in the log.
        pub fn first(k: Kind) ?Got {
            for (LOG[0..NLOG]) |g| if (g.kind == k) return g;
            return null;
        }

        /// The text shown at the node of hole `hi` of block `i`.
        pub fn shown(i: u32, hi: usize) []const u8 {
            const node = E.blk(i).base + E.tmpl(E.blk(i).tmpl).holes[hi].ref;
            return SHOWN[node][0..SHOWN_LEN[node]];
        }

        /// The kids and the leaving blocks of slot `si` of block `i`.
        pub fn kids(i: u32, si: usize) []const u32 {
            return E.blk(i).slots[si].kids.items;
        }
        pub fn gone(i: u32, si: usize) []const u32 {
            return E.blk(i).slots[si].gone.items;
        }

        /// The host's exit: unmount, free the templates and the engine's lists; nothing leaks.
        pub fn stop(view: TTemplate) !void {
            E.removeRoot();
            try tt.expectEqual(@as(u32, 0), E.LIVE);
            try tt.expectEqual(@as(u32, 0), E.LEAVING);
            // The Roc op lists of the switch branches are the host's.
            for (E.SWITCH.items) |e| if (e.child != NONE) H.dropLowered(e.lowered);
            E.devDeinit();
            A.free(view.ops.items());
            E.BLOCKS.deinit(A);
            E.FREE_BLOCKS.deinit(A);
            E.ENV.deinit(A);
            E.STEPS.deinit(A);
            E.STEP_BYTES.deinit(A);
            E.SEL_OLD.deinit(A);
            E.REPORT.deinit(A);
        }
    };
}

/// The branches of a switch: <p data-boink-t="css">{F_TEXT}</p> (key "p" and any other),
/// <i data-boink-t="css"/> (key "q"), <b data-boink-t="css"/> (key "r").
const BRANCH_P = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.TEXT_OF, .text = F_TEXT },
};
const BRANCH_Q = [_]TOp{
    .{ .code = compile.EL, .n = 0, .a = .{ .s = "i" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
};
const BRANCH_R = [_]TOp{
    .{ .code = compile.EL, .n = 0, .a = .{ .s = "b" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
};

/// <div> {#show F_SHOW} <p data-boink-t="css"> {F_TEXT} every {#each F_KEYS}
/// <li data-boink-out="css">{F_ITEM}</li> {/each} </p> {/show} </div>
const VIEW = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.SHOW, .text = F_SHOW },
    .{ .code = compile.EL, .n = 3, .a = .{ .s = "p" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.TEXT_OF, .text = F_TEXT },
    .{ .code = compile.SUB, .a = .{ .s = "every" }, .b = .{ .s = "10" }, .act = 9 },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-out" }, .b = .{ .s = "css" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

test "compile: the animation bits of a template are those of its own elements" {
    try tt.expectEqual(compile.ANIM_IN | compile.ANIM_OUT, compile.animBits("data-boink-t", "css"));
    try tt.expectEqual(compile.ANIM_OUT | compile.ANIM_GLOBAL_OUT, compile.animBits("data-boink-out", "fade duration=300 global"));
    try tt.expectEqual(compile.ANIM_IN, compile.animBits("data-boink-in", null));
    try tt.expectEqual(compile.ANIM_FLIP, compile.animBits("data-boink-animate", "flip"));
    try tt.expectEqual(@as(u8, 0), compile.animBits("data-boink-tx", "css"));
    try tt.expectEqual(@as(u8, 0), compile.animBits("data-closed", ""));
    // `global` is the last token of a spec.
    try tt.expectEqual(compile.ANIM_IN, compile.animBits("data-boink-in", "global fly"));
    try tt.expectEqual(compile.ANIM_IN, compile.animBits("data-boink-in", "css xglobal"));
    try tt.expectEqual(compile.ANIM_IN | compile.ANIM_OUT | compile.ANIM_GLOBAL_IN | compile.ANIM_GLOBAL_OUT, compile.animBits("data-boink-t", "global"));
    const F = Fake(10, false);
    const view = try F.start(&VIEW);
    // The root template has no mark; the part (`p`) intro and outro; the item (`li`) an outro.
    const part = F.kids(0, 0)[0];
    const item = F.kids(part, 0)[0];
    try tt.expectEqual(@as(u8, 0), F.E.tmpl(F.E.blk(0).tmpl).anim);
    try tt.expectEqual(compile.ANIM_IN | compile.ANIM_OUT, F.E.tmpl(F.E.blk(part).tmpl).anim);
    try tt.expectEqual(compile.ANIM_OUT, F.E.tmpl(F.E.blk(item).tmpl).anim);
    try F.stop(view);
}

test "a leaving block: removed from the live tree at once, frozen, kept until left; its handles not reused before" {
    const F = Fake(11, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(&VIEW);
    // The first mount plays no intro.
    try tt.expectEqual(@as(usize, 0), F.count(.intro));
    const part = F.kids(0, 0)[0];
    const handle = E.handleOf(part);
    try tt.expectEqual(@as(u32, 4), E.LIVE);

    // Hide: the part leaves. No REMOVE, one LEAVE with its handle; its subscription stops.
    F.SHOW = false;
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqual(@as(usize, 0), F.count(.remove));
    try tt.expectEqual(handle, F.first(.leave).?.a);
    try tt.expectEqual(@as(usize, 1), F.count(.unsub));
    try tt.expectEqual(@as(usize, 0), F.kids(0, 0).len);
    try tt.expectEqualSlices(u32, &.{part}, F.gone(0, 0));
    // Not live: the part and its two items. A late event or reply for it is dropped.
    try tt.expectEqual(@as(u32, 1), E.LIVE);
    try tt.expectEqual(@as(u32, 3), E.LEAVING);
    try tt.expectEqual(@as(?u32, null), E.liveBlock(handle));

    // A refresh calls no hole of the leaving block (frozen), and the debug check reports nothing.
    F.CALLS = @splat(0);
    try F.refresh();
    try tt.expectEqual(@as(u32, 0), F.CALLS[F_TEXT] + F.CALLS[F_ITEM] + F.CALLS[F_KEYS]);
    try tt.expectEqual(@as(usize, 0), F.count(.leave) + F.count(.remove));

    // The host says the outro ended: REMOVE of its range, freed. A second `left` is a no-op.
    F.NLOG = 0;
    try tt.expect(E.left(handle));
    try tt.expectEqual(@as(usize, 1), F.count(.remove));
    try tt.expectEqual(part, F.first(.remove).?.c);
    try tt.expectEqual(@as(usize, 0), F.count(.unsub));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try tt.expectEqual(@as(usize, 0), F.gone(0, 0).len);
    try tt.expect(!E.left(handle));

    // Show again after the outro ended: a new part (nothing to revive), and its intro.
    F.SHOW = true;
    try F.refresh();
    const part2 = F.kids(0, 0)[0];
    try tt.expectEqual(@as(usize, 1), F.count(.intro));
    try tt.expectEqual(@as(usize, 0), F.count(.revive));
    try tt.expectEqual(part2, F.first(.intro).?.c);
    try tt.expectEqual(@as(u32, 4), E.LIVE);
    // A live block's handle is not a leaving block.
    try tt.expect(!E.left(E.handleOf(part2)));
    try F.stop(view);
}

test "nested leaves: an item leaves, then its part; either outro can end first" {
    inline for (.{ false, true }) |part_first| {
        const F = Fake(if (part_first) 13 else 12, false);
        const E = F.E;
        F.SHOW = true;
        F.NKEYS = 2;
        const view = try F.start(&VIEW);
        const part = F.kids(0, 0)[0];
        const item_b = F.kids(part, 0)[1];
        const hb = E.handleOf(item_b);

        // Item "b" goes: it leaves (its template has an outro).
        F.NKEYS = 1;
        try F.refresh();
        try tt.expectEqual(@as(usize, 1), F.count(.leave));
        try tt.expectEqual(hb, F.first(.leave).?.a);
        try tt.expectEqualSlices(u32, &.{item_b}, F.gone(part, 0));
        try tt.expectEqual(@as(u32, 3), E.LIVE);

        // The part goes too: it leaves with its leaving item inside.
        const hp = E.handleOf(part);
        F.SHOW = false;
        try F.refresh();
        try tt.expectEqual(@as(usize, 1), F.count(.leave));
        try tt.expectEqual(hp, F.first(.leave).?.a);
        try tt.expectEqual(@as(u32, 1), E.LIVE);
        try tt.expectEqual(@as(u32, 3), E.LEAVING);

        F.NLOG = 0;
        if (part_first) {
            // The part's outro ends first: the item's nodes go first, then the part's.
            try tt.expect(E.left(hp));
            try tt.expectEqual(@as(usize, 2), F.count(.remove));
            try tt.expectEqual(item_b, F.LOG[0].c);
            try tt.expectEqual(part, F.LOG[1].c);
            try tt.expect(!E.left(hb));
        } else {
            try tt.expect(E.left(hb));
            try tt.expectEqual(@as(usize, 1), F.count(.remove));
            try tt.expectEqual(@as(usize, 0), F.gone(part, 0).len);
            try tt.expect(E.left(hp));
            try tt.expectEqual(@as(usize, 2), F.count(.remove));
        }
        try tt.expectEqual(@as(u32, 0), E.LEAVING);
        try tt.expectEqual(@as(u32, 1), E.LIVE);
        try F.stop(view);
    }
}

/// <div> {#show F_SHOW} <section> {F_TEXT} {#each F_KEYS} <li data-boink-out="css">{F_ITEM}</li> {/each} </section> {/show} </div>:
/// the part has no outro.
const PLAIN = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.SHOW, .text = F_SHOW },
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "section" } },
    .{ .code = compile.TEXT_OF, .text = F_TEXT },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-out" }, .b = .{ .s = "css" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

test "a leaving block whose parent is removed: its nodes go first, then the parent's, at once" {
    const F = Fake(14, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(&PLAIN);
    const part = F.kids(0, 0)[0];
    const item_a = F.kids(part, 0)[0];
    const ha = E.handleOf(item_a);
    // The first item leaves (its local outro). The part, which has none, then goes at once.
    F.NKEYS = 1;
    @memcpy(F.KEYS[0..1], &[_]TS{.{ .s = "b" }});
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqualSlices(u32, &.{item_a}, F.gone(part, 0));
    F.SHOW = false;
    try F.refresh();
    try tt.expectEqual(@as(usize, 0), F.count(.leave));
    try tt.expectEqual(@as(usize, 2), F.count(.remove));
    try tt.expectEqual(item_a, F.LOG[0].c);
    try tt.expectEqual(part, F.LOG[1].c);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try tt.expectEqual(@as(u32, 1), E.LIVE);
    // Its outro's end comes late: the block is gone, no op.
    F.NLOG = 0;
    try tt.expect(!E.left(ha));
    try tt.expectEqual(@as(usize, 0), F.NLOG);
    F.KEYS[0] = .{ .s = "a" };
    try F.stop(view);
}

/// <div> {#show F_SHOW} <section> {#show F_INNER} <b data-boink-out="css global"/> {/show} </section> {/show} </div>
const GLOBAL = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.SHOW, .text = F_SHOW },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "section" } },
    .{ .code = compile.SHOW, .text = F_INNER },
    .{ .code = compile.EL, .n = 0, .a = .{ .s = "b" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-in" }, .b = .{ .s = "css global" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-out" }, .b = .{ .s = "css global" } },
};

test "global: a part without marks leaves and intros for a global mark under it; a local one does not" {
    const F = Fake(15, false);
    const E = F.E;
    F.SHOW = true;
    F.INNER = true;
    const view = try F.start(&GLOBAL);
    const part = F.kids(0, 0)[0];
    try tt.expectEqual(@as(u8, 0), E.tmpl(E.blk(part).tmpl).anim);
    F.SHOW = false;
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqual(part, F.first(.leave).?.c);
    // Shown again after the outro: the new part's intro (the global `b` under it), one INTRO for the whole mount.
    try tt.expect(E.left(E.handleOf(part)));
    F.SHOW = true;
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.intro));
    try tt.expectEqual(F.kids(0, 0)[0], F.first(.intro).?.c);
    try F.stop(view);

    // The same view with a local mark: the part goes at once.
    const G = Fake(16, false);
    var local = GLOBAL;
    local[5].b = .{ .s = "css" };
    local[6].b = .{ .s = "css" };
    G.SHOW = true;
    G.INNER = true;
    const v2 = try G.start(&local);
    G.SHOW = false;
    try G.refresh();
    try tt.expectEqual(@as(usize, 0), G.count(.leave));
    try tt.expectEqual(@as(usize, 1), G.count(.remove));
    G.SHOW = true;
    try G.refresh();
    try tt.expectEqual(@as(usize, 0), G.count(.intro));
    try G.stop(v2);
}

test "devSwap and devDeinit with a leaving block: it goes with the old view, nothing leaks" {
    const F = Fake(17, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(&VIEW);
    const part = F.kids(0, 0)[0];
    const hp = E.handleOf(part);
    F.SHOW = false;
    try F.refresh();
    try tt.expectEqual(@as(u32, 3), E.LEAVING);
    // A level-2 swap to <div>hi</div>: the old root and its leaving part go.
    const BASE = "B10;1,1,0,0,3,0;div5,0,0,0,0,0;1,3,0,0,1,0;p10,0,0,0,12,3;data-boink-tcss3,0,0,0,0,0;8,0,0,0,5,2;every104,0,0,0,0,0;1,1,0,0,2,0;li10,0,0,0,14,3;data-boink-outcss3,0,0,0,0,0;";
    const NEW = "N2;1,1,0,0,3,0;div2,0,0,0,2,0;hi";
    F.NLOG = 0;
    const swapped = E.devSwap(BASE ++ NEW, try dupView(&VIEW));
    try tt.expect(swapped);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try tt.expectEqual(@as(u32, 1), E.LIVE);
    // The leaving part's nodes went before the old root's.
    try tt.expectEqual(part, F.first(.remove).?.c);
    // Its outro ends later: no op.
    try tt.expect(!E.left(hp));
    try F.stop(view);
}

fn dupView(ops: []const TOp) !TTemplate {
    const own = try A.dupe(TOp, ops);
    return .{ .ops = .{ .elements_ptr = own.ptr, .length = own.len, .capacity_or_alloc_ptr = own.len } };
}

// ---------------------------------------------------------------------------
// Revival (docs/ANIMATION_DESIGN.md 4.4, step A5)
// ---------------------------------------------------------------------------

/// The index in the log of the first op of kind `k` for block `i` (field `c`), or null.
fn at(comptime F: type, k: Kind, i: u32) ?usize {
    for (F.LOG[0..F.NLOG], 0..) |g, n| if (g.kind == k and g.c == i) return n;
    return null;
}

/// Show revival on a host with or without sets: the same part comes back, live, with its
/// subscription, its holes refreshed to the current model (every hole called, whatever
/// the write set), its each reconciled; one `revive` after its writes, no clone, no intro.
fn showRevival(comptime F: type, comptime with_sets: bool) !void {
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    F.TEXT = "t";
    const view = try F.start(&VIEW);
    const part = F.kids(0, 0)[0];
    const handle = E.handleOf(part);
    // With sets: the flag of the show reads bit 1, the part's text bit 0, the keys bit 2.
    if (with_sets) {
        E.TMPLS.items[E.blk(0).tmpl].t.slots[0].deps = 2;
        E.TMPLS.items[E.blk(part).tmpl].t.holes[0].deps = 1;
        E.TMPLS.items[E.blk(part).tmpl].t.slots[0].keys_deps = 4;
    }

    F.SHOW = false;
    try F.refreshDeps(2);
    try tt.expectEqualSlices(u32, &.{part}, F.gone(0, 0));
    // Writes while it leaves: a new text and a third item. The frozen part does not see them.
    F.TEXT = "u";
    F.NKEYS = 3;
    try F.refreshDeps(1 | 4);
    try tt.expectEqualStrings("t", F.shown(part, 0));

    // Shown again at 50 %: the leaving part comes back. Only the flag was written.
    F.SHOW = true;
    try F.refreshDeps(2);
    try tt.expectEqualSlices(u32, &.{part}, F.kids(0, 0));
    try tt.expectEqual(@as(usize, 0), F.gone(0, 0).len);
    try tt.expectEqual(handle, E.handleOf(part));
    try tt.expectEqual(@as(?u32, part), E.liveBlock(handle));
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    try tt.expectEqual(part, F.first(.revive).?.c);
    try tt.expectEqual(E.firstNode(part), F.first(.revive).?.a);
    try tt.expectEqual(E.lastNode(part), F.first(.revive).?.b);
    try tt.expectEqual(@as(usize, 0), F.count(.intro));
    try tt.expectEqual(@as(usize, 0), F.count(.leave) + F.count(.remove));
    // Its subscription runs again.
    try tt.expectEqual(@as(usize, 1), F.count(.sub));
    try tt.expectEqual(part, F.first(.sub).?.a);
    // The current model: the new text, and the third item (one clone: the item, not the part).
    try tt.expectEqualStrings("u", F.shown(part, 0));
    try tt.expectEqual(@as(usize, 3), F.kids(part, 0).len);
    try tt.expectEqual(@as(usize, 1), F.count(.clone));
    // The host gets `revive` after the writes of the part.
    try tt.expectEqual(F.NLOG - 1, at(F, .revive, part).?);
    try tt.expectEqual(@as(u32, 5), E.LIVE);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try F.stop(view);
}

test "revival, show: the leaving part comes back, refreshed, with one revive and no clone" {
    try showRevival(Fake(20, false), false);
}

test "revival, show, with sets: every hole of the revived part is called, whatever the write set" {
    try showRevival(Fake(21, true), true);
}

/// <div> {#switch F_KEY} </div>; `once`: a switch whose branch does not read the key (one template).
fn switchView(comptime once: bool) [2]TOp {
    return .{
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
        .{ .code = compile.SWITCH, .n = if (once) 1 else 0, .text = F_KEY, .branch = 7 },
    };
}

test "revival, switch: the same branch comes back; a different branch mounts and does not revive" {
    const F = Fake(22, false);
    const E = F.E;
    F.KEY = "p";
    F.TEXT = "t";
    var ops = switchView(false);
    const view = try F.start(&ops);
    const p = F.kids(0, 0)[0];
    const hp = E.handleOf(p);

    // Branch q: p leaves, q mounts with its intro.
    F.KEY = "q";
    try F.refresh();
    const q = F.kids(0, 0)[0];
    try tt.expect(q != p);
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqual(@as(usize, 1), F.count(.intro));
    try tt.expectEqual(@as(usize, 0), F.count(.revive));
    try tt.expectEqualSlices(u32, &.{p}, F.gone(0, 0));

    // Back to p while it leaves (a new text meanwhile): p comes back, q leaves.
    F.TEXT = "u";
    F.KEY = "p";
    try F.refresh();
    try tt.expectEqualSlices(u32, &.{p}, F.kids(0, 0));
    try tt.expectEqualSlices(u32, &.{q}, F.gone(0, 0));
    try tt.expectEqual(hp, E.handleOf(p));
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    try tt.expectEqual(p, F.first(.revive).?.c);
    try tt.expectEqual(@as(usize, 0), F.count(.clone) + F.count(.intro));
    try tt.expectEqualStrings("u", F.shown(p, 0));

    // Branch r, which is not leaving: p leaves, r mounts (a clone and an intro), nothing revives.
    F.KEY = "r";
    try F.refresh();
    const r = F.kids(0, 0)[0];
    try tt.expect(r != p and r != q);
    try tt.expectEqual(@as(usize, 0), F.count(.revive));
    try tt.expectEqual(@as(usize, 1), F.count(.clone));
    try tt.expectEqual(@as(usize, 1), F.count(.intro));
    try tt.expectEqual(@as(usize, 2), F.gone(0, 0).len);
    try tt.expectEqual(@as(u32, 2), E.LIVE);
    try tt.expectEqual(@as(u32, 2), E.LEAVING);

    // The outros of p and q end: both go.
    F.NLOG = 0;
    try tt.expect(E.left(hp));
    try tt.expect(E.left(E.handleOf(q)));
    try tt.expectEqual(@as(usize, 2), F.count(.remove));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    F.KEY = "p";
    F.TEXT = "t";
    try F.stop(view);
}

test "revival, switch with one template for all keys: a branch comes back only for its own key" {
    const F = Fake(23, false);
    const E = F.E;
    F.KEY = "p";
    var ops = switchView(true);
    const view = try F.start(&ops);
    const p = F.kids(0, 0)[0];
    // Key q: p leaves, a new block of the same template mounts.
    F.KEY = "q";
    try F.refresh();
    const q = F.kids(0, 0)[0];
    try tt.expect(q != p);
    try tt.expectEqual(E.blk(p).tmpl, E.blk(q).tmpl);
    try tt.expectEqual(@as(usize, 0), F.count(.revive));
    // Key p: p comes back (not q, which has the same template).
    F.KEY = "p";
    try F.refresh();
    try tt.expectEqualSlices(u32, &.{p}, F.kids(0, 0));
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    try tt.expectEqual(p, F.first(.revive).?.c);
    // Key r: p leaves; nothing revives (q is leaving, but its key is q).
    F.KEY = "r";
    try F.refresh();
    try tt.expectEqual(@as(usize, 0), F.count(.revive));
    try tt.expectEqual(@as(usize, 1), F.count(.clone));
    try tt.expectEqual(@as(usize, 2), F.gone(0, 0).len);
    F.KEY = "p";
    try F.stop(view);
}

test "revival, keyed each with a reorder: the leaving item comes back at its new place; its handles were not reused" {
    const F = Fake(24, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 3;
    F.ITEM = "x";
    const view = try F.start(&VIEW);
    const part = F.kids(0, 0)[0];
    const a = F.kids(part, 0)[0];
    const b = F.kids(part, 0)[1];
    const c = F.kids(part, 0)[2];
    const hb = E.handleOf(b);

    // Keys a c: b leaves.
    F.KEYS[1] = .{ .s = "c" };
    F.NKEYS = 2;
    try F.refresh();
    try tt.expectEqualSlices(u32, &.{b}, F.gone(part, 0));
    try tt.expectEqualSlices(u32, &.{ a, c }, F.kids(part, 0));
    // Keys a c d: d mounts while b leaves; it does not take b's node handles.
    F.KEYS[2] = .{ .s = "d" };
    F.NKEYS = 3;
    try F.refresh();
    const d = F.kids(part, 0)[2];
    try tt.expect(E.blk(d).base != E.blk(b).base);
    try tt.expectEqual(@as(usize, 0), F.count(.revive));

    // Keys b d a (a new item text meanwhile): b comes back first, c leaves, d and a move.
    F.ITEM = "y";
    F.KEYS[0] = .{ .s = "b" };
    F.KEYS[1] = .{ .s = "d" };
    F.KEYS[2] = .{ .s = "a" };
    try F.refresh();
    try tt.expectEqualSlices(u32, &.{ b, d, a }, F.kids(part, 0));
    try tt.expectEqualSlices(u32, &.{c}, F.gone(part, 0));
    try tt.expectEqual(hb, E.handleOf(b));
    try tt.expectEqual(@as(u32, 0), E.blk(b).index);
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    try tt.expectEqual(b, F.first(.revive).?.c);
    try tt.expectEqual(@as(usize, 0), F.count(.clone));
    // b moves before d, its new next sibling.
    var moved_b = false;
    for (F.LOG[0..F.NLOG]) |g| if (g.kind == .move and g.a == b) {
        try tt.expectEqual(E.firstNode(d), g.b);
        moved_b = true;
    };
    try tt.expect(moved_b);
    try tt.expectEqualStrings("y", F.shown(b, 0));
    try tt.expectEqual(@as(u32, 5), E.LIVE);
    try tt.expectEqual(@as(u32, 1), E.LEAVING);
    // The late end of b's outro: no op.
    F.NLOG = 0;
    try tt.expect(!E.left(hb));
    try tt.expectEqual(@as(usize, 0), F.NLOG);
    try tt.expect(E.left(E.handleOf(c)));
    F.KEYS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
    F.ITEM = "x";
    try F.stop(view);
}

test "revival, left after it: a no-op that returns false; the block can leave again" {
    const F = Fake(25, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(&VIEW);
    const part = F.kids(0, 0)[0];
    const handle = E.handleOf(part);
    F.SHOW = false;
    try F.refresh();
    F.SHOW = true;
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.revive));

    // The cancelled outro's end comes late: false, no op, the part stays.
    F.NLOG = 0;
    try tt.expect(!E.left(handle));
    try tt.expectEqual(@as(usize, 0), F.NLOG);
    try tt.expectEqualSlices(u32, &.{part}, F.kids(0, 0));
    try tt.expectEqual(@as(u32, 4), E.LIVE);

    // It leaves again with the same handle, and goes at `left`.
    F.SHOW = false;
    try F.refresh();
    try tt.expectEqual(handle, F.first(.leave).?.a);
    F.NLOG = 0;
    try tt.expect(E.left(handle));
    try tt.expectEqual(@as(usize, 1), F.count(.remove));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try F.stop(view);
}

test "revival, nested: a leaving item inside a leaving part comes back with it; an item whose outro ended mounts again" {
    inline for (.{ false, true }) |inner_ended| {
        const F = Fake(if (inner_ended) 27 else 26, false);
        const E = F.E;
        F.SHOW = true;
        F.NKEYS = 2;
        const view = try F.start(&VIEW);
        const part = F.kids(0, 0)[0];
        const a = F.kids(part, 0)[0];
        const b = F.kids(part, 0)[1];
        // Item b leaves, then the part (with a frozen in it and b leaving in it).
        F.NKEYS = 1;
        try F.refresh();
        F.SHOW = false;
        try F.refresh();
        try tt.expectEqual(@as(u32, 1), E.LIVE);
        try tt.expectEqual(@as(u32, 3), E.LEAVING);
        if (inner_ended) {
            try tt.expect(E.left(E.handleOf(b)));
            try tt.expectEqual(@as(u32, 2), E.LEAVING);
        }

        // Shown again with both keys.
        F.SHOW = true;
        F.NKEYS = 2;
        try F.refresh();
        try tt.expectEqualSlices(u32, &.{part}, F.kids(0, 0));
        try tt.expectEqual(a, F.kids(part, 0)[0]);
        try tt.expectEqual(@as(u32, 4), E.LIVE);
        try tt.expectEqual(@as(u32, 0), E.LEAVING);
        try tt.expectEqual(@as(usize, 0), F.gone(part, 0).len);
        if (inner_ended) {
            // b went: a new item mounts in the revived part.
            try tt.expectEqual(@as(usize, 1), F.count(.revive));
            try tt.expectEqual(@as(usize, 1), F.count(.clone));
        } else {
            // b comes back too, before the part's own revive.
            try tt.expectEqual(b, F.kids(part, 0)[1]);
            try tt.expectEqual(@as(usize, 2), F.count(.revive));
            try tt.expect(at(F, .revive, b).? < at(F, .revive, part).?);
            try tt.expectEqual(@as(usize, 0), F.count(.clone));
        }
        try F.stop(view);
    }
}

test "revival, devSwap with a revived block: it goes with the old view, nothing leaks" {
    const F = Fake(28, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(&VIEW);
    const part = F.kids(0, 0)[0];
    const hp = E.handleOf(part);
    F.SHOW = false;
    try F.refresh();
    F.SHOW = true;
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    const BASE = "B10;1,1,0,0,3,0;div5,0,0,0,0,0;1,3,0,0,1,0;p10,0,0,0,12,3;data-boink-tcss3,0,0,0,0,0;8,0,0,0,5,2;every104,0,0,0,0,0;1,1,0,0,2,0;li10,0,0,0,14,3;data-boink-outcss3,0,0,0,0,0;";
    const NEW = "N2;1,1,0,0,3,0;div2,0,0,0,2,0;hi";
    F.NLOG = 0;
    try tt.expect(E.devSwap(BASE ++ NEW, try dupView(&VIEW)));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try tt.expectEqual(@as(u32, 1), E.LIVE);
    // One REMOVE: the old root's range holds the revived part.
    try tt.expectEqual(@as(usize, 1), F.count(.remove));
    // Its subscription stops with it.
    try tt.expectEqual(@as(usize, 1), F.count(.unsub));
    try tt.expect(!E.left(hp));
    try F.stop(view);
}

test "revival by a select write: the revived part still reconciles its each (a full refresh of it)" {
    const F = Fake(29, false);
    const E = F.E;
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(&VIEW);
    const part = F.kids(0, 0)[0];
    F.SHOW = false;
    try F.refresh();
    // A third item while it leaves, then a select write shows it again.
    F.NKEYS = 3;
    F.SHOW = true;
    F.NLOG = 0;
    E.writeFrom(0);
    E.refreshAll(.select);
    try tt.expectEqualStrings("", E.REPORT.items);
    try tt.expectEqualSlices(u32, &.{part}, F.kids(0, 0));
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    try tt.expectEqual(@as(usize, 3), F.kids(part, 0).len);
    try F.stop(view);
}

// ---------------------------------------------------------------------------
// FLIP (docs/ANIMATION_DESIGN.md 4.5, step A8)
// ---------------------------------------------------------------------------

/// <div> {#each F_KEYS} <li data-boink-animate="flip ...">{F_ITEM}</li> {/each}
/// {#each F_KEYS} <b>{F_ITEM}</b> {/each} </div>: the first each has the mark, the second not.
const FLIP_VIEW = [_]TOp{
    .{ .code = compile.EL, .n = 2, .a = .{ .s = "div" } },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip duration=200 delay=0 easing=linear" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "b" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

/// <div> {#each F_KEYS} <li data-boink-animate="flip" data-boink-out="css">{F_ITEM}</li> {/each} </div>
const FLIP_OUT_VIEW = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "li" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-animate" }, .b = .{ .s = "flip" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-out" }, .b = .{ .s = "css" } },
    .{ .code = compile.TEXT_OF, .text = F_ITEM },
};

/// The anchor node of slot `si` of the root block.
fn anchorOf(comptime F: type, si: usize) u32 {
    return F.E.blk(0).base + F.E.tmpl(F.E.blk(0).tmpl).slots[si].ref;
}

/// The index in the log of the first op of kind `k`, or null.
fn firstAt(comptime F: type, k: Kind) ?usize {
    for (F.LOG[0..F.NLOG], 0..) |g, n| if (g.kind == k) return n;
    return null;
}

/// The keys of the each: `ks`, one letter each.
fn setKeys(comptime F: type, ks: []const u8) void {
    const L = [_][]const u8{ "a", "b", "c", "d" };
    for (ks, 0..) |k, n| F.KEYS[n] = .{ .s = L[k - 'a'] };
    F.NKEYS = ks.len;
}

test "FLIP: a reorder, an insert and a removal emit one flip with the each's anchor, before the first such op; only for the each with the mark" {
    const F = Fake(40, false);
    const E = F.E;
    setKeys(F, "abc");
    F.ITEM = "x";
    const view = try F.start(&FLIP_VIEW);
    // The first mount: no flip.
    try tt.expectEqual(@as(usize, 0), F.count(.flip));
    try tt.expect(E.tmpl(E.blk(F.kids(0, 0)[0]).tmpl).anim & compile.ANIM_FLIP != 0);
    try tt.expectEqual(@as(u8, 0), E.tmpl(E.blk(F.kids(0, 1)[0]).tmpl).anim);

    // The same list, and a new item text: holes only, no flip.
    try F.refresh();
    try tt.expectEqual(@as(usize, 0), F.count(.flip));
    F.ITEM = "y";
    try F.refresh();
    try tt.expect(F.count(.write) > 0);
    try tt.expectEqual(@as(usize, 0), F.count(.flip) + F.count(.move));

    // A reorder: both eaches move items; one flip, for the marked each, before every move.
    setKeys(F, "cab");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(anchorOf(F, 0), F.first(.flip).?.a);
    try tt.expectEqual(@as(usize, 2), F.count(.move));
    try tt.expect(firstAt(F, .flip).? < firstAt(F, .move).?);

    // An insert: one flip, before the clone.
    setKeys(F, "cadb");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(anchorOf(F, 0), F.first(.flip).?.a);
    try tt.expect(firstAt(F, .flip).? < firstAt(F, .clone).?);

    // A removal (no outro): one flip, before the remove.
    setKeys(F, "cdb");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expect(firstAt(F, .flip).? < firstAt(F, .remove).?);
    F.KEYS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
    F.ITEM = "x";
    try F.stop(view);
}

test "FLIP: no flip without the mark (a reorder, an insert and a removal of an each without it)" {
    const F = Fake(41, false);
    F.SHOW = true;
    setKeys(F, "abc");
    const view = try F.start(&VIEW);
    setKeys(F, "cab");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.move));
    setKeys(F, "cabd");
    try F.refresh();
    setKeys(F, "cd");
    try F.refresh();
    try tt.expectEqual(@as(usize, 0), F.count(.flip));
    F.KEYS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
    try F.stop(view);
}

test "FLIP with a leaving sibling: the flip comes before the leave; a reorder while it leaves flips again; its end does not" {
    const F = Fake(42, false);
    const E = F.E;
    setKeys(F, "abc");
    F.ITEM = "x";
    const view = try F.start(&FLIP_OUT_VIEW);
    const b = F.kids(0, 0)[1];
    const hb = E.handleOf(b);

    // b goes: one flip, then its leave (no REMOVE).
    setKeys(F, "ac");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(anchorOf(F, 0), F.first(.flip).?.a);
    try tt.expectEqual(@as(usize, 1), F.count(.leave));
    try tt.expectEqual(@as(usize, 0), F.count(.remove));
    try tt.expect(firstAt(F, .flip).? < firstAt(F, .leave).?);
    try tt.expectEqualSlices(u32, &.{b}, F.gone(0, 0));

    // A reorder while b leaves: one flip before the move; b stays leaving where it is.
    setKeys(F, "ca");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(@as(usize, 1), F.count(.move));
    try tt.expect(firstAt(F, .flip).? < firstAt(F, .move).?);
    for (F.LOG[0..F.NLOG]) |g| if (g.kind == .move) try tt.expect(g.a != b);
    try tt.expectEqualSlices(u32, &.{b}, F.gone(0, 0));
    try tt.expectEqual(@as(u32, 1), E.LEAVING);

    // Its outro ends: REMOVE, no flip (the host took it out of the flow when it left).
    F.NLOG = 0;
    try tt.expect(E.left(hb));
    try tt.expectEqual(@as(usize, 1), F.count(.remove));
    try tt.expectEqual(@as(usize, 0), F.count(.flip));
    // A text update while nothing moves: no flip.
    F.ITEM = "z";
    try F.refresh();
    try tt.expectEqual(@as(usize, 0), F.count(.flip));
    F.KEYS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
    F.ITEM = "x";
    try F.stop(view);
}

test "FLIP after a revival: the flip comes before the revived item's move and revive; a later reorder flips it as any item" {
    const F = Fake(43, false);
    const E = F.E;
    setKeys(F, "abc");
    F.ITEM = "x";
    const view = try F.start(&FLIP_OUT_VIEW);
    const a = F.kids(0, 0)[0];
    const b = F.kids(0, 0)[1];
    const c = F.kids(0, 0)[2];
    setKeys(F, "ac");
    try F.refresh();
    try tt.expectEqualSlices(u32, &.{b}, F.gone(0, 0));

    // b comes back first, while it leaves: one flip, then its move to the front, then its revive.
    setKeys(F, "bac");
    try F.refresh();
    try tt.expectEqualSlices(u32, &.{ b, a, c }, F.kids(0, 0));
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(@as(usize, 1), F.count(.revive));
    try tt.expectEqual(@as(usize, 0), F.count(.clone));
    // The fake logs a move with the block in `a`.
    const mv = for (F.LOG[0..F.NLOG], 0..) |g, n| {
        if (g.kind == .move and g.a == b) break n;
    } else return error.NoMove;
    try tt.expect(firstAt(F, .flip).? < mv);
    try tt.expect(mv < firstAt(F, .revive).?);
    try tt.expectEqual(@as(u32, 0), E.LEAVING);

    // A later reorder: one flip, b moves as a live item.
    setKeys(F, "cba");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expect(firstAt(F, .flip).? < firstAt(F, .move).?);
    try tt.expectEqualSlices(u32, &.{ c, b, a }, F.kids(0, 0));
    // The late end of b's first outro: no op.
    F.NLOG = 0;
    try tt.expect(!E.left(E.handleOf(b)));
    try tt.expectEqual(@as(usize, 0), F.NLOG);
    F.KEYS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
    try F.stop(view);
}

test "FLIP and devSwap: a swap with a leaving marked item emits no flip, and nothing leaks" {
    const F = Fake(44, false);
    const E = F.E;
    setKeys(F, "abc");
    F.ITEM = "x";
    const view = try F.start(&FLIP_OUT_VIEW);
    const hb = E.handleOf(F.kids(0, 0)[1]);
    setKeys(F, "ca");
    try F.refresh();
    try tt.expectEqual(@as(usize, 1), F.count(.flip));
    try tt.expectEqual(@as(u32, 1), E.LEAVING);
    const BASE = "B6;1,1,0,0,3,0;div4,0,0,0,0,0;1,1,0,0,2,0;li10,0,0,0,18,4;data-boink-animateflip10,0,0,0,14,3;data-boink-outcss3,0,0,0,0,0;";
    const NEW = "N2;1,1,0,0,3,0;div2,0,0,0,2,0;hi";
    F.NLOG = 0;
    try tt.expect(E.devSwap(BASE ++ NEW, try dupView(&FLIP_OUT_VIEW)));
    try tt.expectEqual(@as(usize, 0), F.count(.flip));
    try tt.expectEqual(@as(u32, 0), E.LEAVING);
    try tt.expectEqual(@as(u32, 1), E.LIVE);
    try tt.expect(!E.left(hb));
    F.KEYS = .{ .{ .s = "a" }, .{ .s = "b" }, .{ .s = "c" }, .{ .s = "d" } };
    try F.stop(view);
}

// EI1 (docs/ANIMATION_DESIGN.md 4.7): an item whose template is the author's own show or
// switch keeps Svelte's local rule: the part mounts and goes with its item, so its local
// intro and outro do not play. Only the library's wrapper (a switch of `n` 3, the place
// switch of `each_window`) is not a block for transitions: there the row plays, named by
// the part (the block whose clone the hosts play).

/// <div> {#each F_KEYS} {#show F_SHOW} <p data-boink-t="css">{F_TEXT}</p> {/show} {/each} </div>
const EACH_SHOW = [_]TOp{
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
    .{ .code = compile.EACH, .keys = F_KEYS },
    .{ .code = compile.SHOW, .text = F_SHOW },
    .{ .code = compile.EL, .n = 1, .a = .{ .s = "p" } },
    .{ .code = compile.STATIC, .a = .{ .s = "data-boink-t" }, .b = .{ .s = "css" } },
    .{ .code = compile.TEXT_OF, .text = F_TEXT },
};

/// <div> {#each F_KEYS} {#switch F_KEY (kind `n`)} BRANCH_P {/switch} {/each} </div>
fn eachSwitch(comptime n: u32) [3]TOp {
    return .{
        .{ .code = compile.EL, .n = 1, .a = .{ .s = "div" } },
        .{ .code = compile.EACH, .keys = F_KEYS },
        .{ .code = compile.SWITCH, .n = n, .text = F_KEY, .branch = 7 },
    };
}

/// Insert item c, then remove it again: (intros, leaves, whether the intro named a part).
fn insertRemove(comptime F: type, ops: []const TOp) ![3]u32 {
    F.KEY = "p";
    F.SHOW = true;
    F.NKEYS = 2;
    const view = try F.start(ops);
    F.NKEYS = 3;
    try F.refresh();
    const intros = F.count(.intro);
    // 1: the intro named a part (a block whose template is not the each's item).
    const item_t = F.E.tmpl(F.E.blk(0).tmpl).slots[0].child;
    const named: u32 = if (F.first(.intro)) |g| @intFromBool(F.E.blk(g.c).tmpl != item_t) else NONE;
    F.NKEYS = 2;
    try F.refresh();
    const leaves = F.count(.leave);
    if (F.first(.leave)) |g| try tt.expect(F.E.left(g.a));
    try F.stop(view);
    return .{ @intCast(intros), @intCast(leaves), named };
}

test "an author's show or switch in an item: its local intro and outro do not play when the item mounts or goes (EI1, as Svelte)" {
    const got_show = try insertRemove(Fake(45, false), &EACH_SHOW);
    try tt.expectEqual(@as(u32, 0), got_show[0]);
    try tt.expectEqual(@as(u32, 0), got_show[1]);
    var sw = eachSwitch(0);
    const got_switch = try insertRemove(Fake(46, false), &sw);
    try tt.expectEqual(@as(u32, 0), got_switch[0]);
    try tt.expectEqual(@as(u32, 0), got_switch[1]);
}

test "the library's wrapper switch in an item (n 3): the part's local intro and outro play, named by the part (EI1)" {
    const F = Fake(47, false);
    var sw = eachSwitch(compile.WRAP_N);
    const got = try insertRemove(F, &sw);
    try tt.expectEqual(@as(u32, 1), got[0]);
    try tt.expectEqual(@as(u32, 1), got[1]);
    try tt.expectEqual(@as(u32, 1), got[2]);
}
