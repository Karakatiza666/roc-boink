//! The macOS engine adapter (docs/TEMPLATE_TARGETS.md 3.5, T13): the shared engine
//! (`hostlib/engine`, module `boink_engine`, unchanged) with `.tree` output, its ops
//! written to the op buffer (`ops.zig`) that the Swift backend applies (T14).
//!
//! `Adapter(R)` is generic over the Roc ABI `R`, so the same code runs with the real
//! Roc app (`root.zig`: the ZigGlue types of `roc_platform_abi.zig`, the C ABI
//! `boink_engine_*`) and with the fake Roc of the replay test (`adapter_test.zig`, on
//! Linux). `R` gives the Roc types the engine needs, the Roc calls (`init`, `view`,
//! `render`, `callErased`, the drops), the reply argument, the heap and `fatal`.
//!
//! What the adapter adds to the engine's output (the T4 proposals A1 and the C2 record):
//! - C5 (A1): no ON record. The TEMPLATE record carries the template's handlers
//!   (HANDLER: node proto, index, mode, event), and CLONE carries the block handle in
//!   field `block`. The engine calls `H.on` once per handler per mounted block: the adapter
//!   writes nothing for it (it only fills in the CLONE's block handle).
//! - C2: TEMPLATE also carries its slots (SLOT: anchor, kind, child template, list
//!   flag), so a list row is the CLONE of a list's child template, with the handle
//!   range base .. base + n protos - 1 (ops.zig).
//! - Effects stage 1 (platforms/macos/Host.roc): timers and failed replies. A timer is a
//!   TIMER record (id, ms) in the op buffer; the host calls `timer(id, time)` when it is
//!   due. A new timer with the same key replaces the old one (TIMER_CANCEL of its id).
//!   A failed reply (HTTP, digest, URL until T17) runs at the end of the entry that made
//!   it, with status 0.
//! - Tasks (step M9, decision D6): the adapter gives the task layer (`tasks.zig`, real Roc
//!   only) the block whose acts run (`ACT_BLOCK`), a call for each block that goes
//!   (`on_free`), task writes (`taskWriteCompute`, `taskWriteCommit`, `taskWrite`), envs
//!   and anchors. At the end of every entry it runs the tasks (`run_tasks`), and their
//!   wake is a TIMER record with the reserved id `TASK_TIMER`: when it is due, the host
//!   calls `boink_engine_timer(TASK_TIMER, now)` as for any timer, and that entry runs the
//!   tasks again. So the Swift host and the fake clocks need nothing for tasks.
//! - Task nodes (`View.task`, `View.effect`, `<boink:effect>`: a subscription of kind
//!   "task"): no SUB record. The adapter queues the start of each one that mounts, drops
//!   it when the node goes first (`unsub`), and at the end of the entry runs its starter
//!   (the subscription's acts, as `fire` does), so the node's block owns the task: a
//!   freed block (a removed row, a hidden part) cancels it. So the hosts need nothing.
//! - Awaits (step M10): `startAwait` makes the pending part's block the owner of the
//!   await's task (`ACT_BLOCK`), and `settle` (from `Host.settle!`) swaps the settled
//!   part in. The parts come as ordinary records (a run-time TEMPLATE, CLONE, REMOVE).
//!
//! Engine options: sets on (the labels of `.boink` output), gates off (as the web since
//! C3), the debug check a runtime flag, no style groups (each style hole is its own
//! attribute), the animation hooks (T18a: INTRO, LEAVE, REVIVE and FLIP records, and
//! `left`), and a mount does not write a false boolean
//! hole (a node starts with every boolean false: one write fewer per row, C1).
const std = @import("std");
const shared = @import("boink_engine");
const ops = @import("ops.zig");
const nav = @import("nav.zig");
pub const compile = shared.compile;

pub const NONE = compile.NONE;
/// A block handle (the engine's `Handle`: index in the low 32 bits, generation above).
pub const Handle = u64;
/// No block (the engine's `NO_HANDLE`).
pub const NO_HANDLE: Handle = NONE;

/// Effect records in the op buffer (after the view ops; `boink_engine.h`).
///   TIMER        a=timer id, b=ms low 32 bits, c=ms high 32 bits: call
///                `boink_engine_timer(id, time)` after that delay
///   TIMER_CANCEL a=timer id: the timer will not be called (canceled, or replaced by key)
pub const TIMER: u32 = 32;
pub const TIMER_CANCEL: u32 = 33;

/// The id of the scheduler's wake timer (M9): reply ids never use it (`keep`).
pub const TASK_TIMER: u32 = (1 << 20) - 1;

/// What the task layer asks for at the end of an entry (`run_tasks`).
pub const Wake = union(enum) {
    /// No task waits for time: the wake timer goes.
    none,
    /// Call back after `ms` (0: at the next turn of the run loop). `at` names the
    /// deadline: while the armed timer has the same `at`, no record is written.
    after: struct { at: u64, ms: u64 },
};

pub fn Adapter(comptime R: type) type {
    return struct {
        const A = @This();
        const gpa = R.gpa;

        pub var BUF: ops.Buf = .{};

        fn oom() noreturn {
            R.fatal("engine: out of memory");
        }
        fn bstr(v: []const u8) ops.Str {
            return BUF.str(gpa, v) catch oom();
        }
        fn emit(code: u32, n: [4]u32, s1: ops.Str, s2: ops.Str) usize {
            return BUF.push(gpa, code, n, 0, s1, s2) catch oom();
        }
        /// A record that names block handle `bh` (its `block` field).
        fn emitBlock(code: u32, n: [4]u32, bh: Handle, s1: ops.Str, s2: ops.Str) usize {
            return BUF.push(gpa, code, n, bh, s1, s2) catch oom();
        }

        // -------------------------------------------------------------------
        // C5: the block handle of a CLONE. The engine's `H.clone` has no block index,
        // so the CLONE is written with block = NO_HANDLE and filled in by the first hook that
        // has the block: its first handler or subscription, its free, or (for a block
        // with none) the end of the entry.
        // -------------------------------------------------------------------

        const Pending = struct { op: usize, base: u32 };
        var PENDING: std.ArrayList(Pending) = .empty;

        fn resolve(i: u32) void {
            const base = E.blk(i).base;
            var k = PENDING.items.len;
            while (k > 0) {
                k -= 1;
                if (PENDING.items[k].base == base) {
                    BUF.ops.items[PENDING.items[k].op].block = E.handleOf(i);
                    _ = PENDING.orderedRemove(k);
                    return;
                }
            }
        }

        /// The CLONEs whose block had no hook: one pass over the live blocks.
        fn resolveAll() void {
            if (PENDING.items.len == 0) return;
            var by_base: std.AutoHashMapUnmanaged(u32, usize) = .empty;
            defer by_base.deinit(gpa);
            for (PENDING.items) |p| by_base.put(gpa, p.base, p.op) catch oom();
            for (E.BLOCKS.items, 0..) |*b, i| {
                if (!b.live) continue;
                if (by_base.get(b.base)) |op| BUF.ops.items[op].block = E.handleOf(@intCast(i));
            }
            PENDING.clearRetainingCapacity();
        }

        // -------------------------------------------------------------------
        // The engine with the macOS parameters
        // -------------------------------------------------------------------

        pub const H = struct {
            pub const RocStr = R.RocStr;
            pub const Callable = R.Callable;
            pub const EnvList = R.EnvList;
            pub const KeyList = R.KeyList;
            pub const BoolList = R.BoolList;
            pub const CallArg = R.CallArg;
            pub const PairArg = R.PairArg;
            pub const RocTemplate = R.RocTemplate;
            pub const Op = R.Op;
            pub const Model = R.Model;
            pub const no_model = R.no_model;
            pub const no_ev = R.no_ev;
            pub const roc_host = R.roc_host;
            pub const gpa = R.gpa;

            pub const output = compile.Output.tree;
            /// The HANDLER record's mode carries the `|capture`, samples and `|lock` bits (EV7).
            pub const pointer_flags = true;
            pub const gates = false;
            pub const sets = true;
            pub const debug = true;
            pub const check_default = false;
            pub const style_groups = false;
            pub const mount_writes_false = false;
            pub const empty_str = R.empty_str;
            pub const hint_shape = "a .keeps_items() hint";
            pub const hint_gate = "each or focus";
            /// Dev mode level 2 (`devSwap`, `dev.zig`): reached only through `roc_dev`.
            pub const dev = true;

            pub const box = R.box;
            pub const increfModel = R.increfModel;
            pub const slice = R.slice;
            pub const strOf = R.slice;
            pub const rocStr = R.rocStr;
            pub const dropStr = R.dropStr;
            pub const dropKeys = R.dropKeys;
            pub const callErased = R.callErased;
            pub fn oom() noreturn {
                R.fatal("engine: out of memory");
            }
            pub fn fail(comptime msg: []const u8) noreturn {
                R.fatal(msg);
            }

            pub fn lowered(t: R.RocTemplate) void {
                LOWERED.append(R.gpa, t) catch A.oom();
            }
            /// A switch branch the engine freed (E8): its op list goes now. Safe: `emit`
            /// copies every string the records need into the arena.
            pub fn dropLowered(t: R.RocTemplate) void {
                for (LOWERED.items, 0..) |x, k| {
                    if (x.ops.elements_ptr == t.ops.elements_ptr) {
                        _ = LOWERED.swapRemove(k);
                        R.dropTemplate(t);
                        return;
                    }
                }
                R.fatal("engine: dropLowered of an op list that is not kept");
            }

            /// TEMPLATE, then its PROTO (with ATTRDEF), HANDLER and SLOT records.
            pub fn sendTemplate(ti: u32, t: *const E.Tmpl) void {
                _ = emit(ops.TEMPLATE, .{ ti, @intCast(t.protos.len), @intCast(t.handlers.len), @intCast(t.slots.len) }, .{}, .{});
                for (t.protos) |p| {
                    _ = emit(ops.PROTO, .{ @backingInt(p.kind), p.parent, p.attr_len, 0 }, bstr(R.slice(p.name)), bstr(R.slice(p.arg)));
                    for (t.attrs[p.attr_off..][0..p.attr_len], 0..) |a, k| {
                        _ = emit(ops.ATTRDEF, .{ a.code, @intCast(k), 0, 0 }, bstr(R.slice(a.name)), bstr(if (a.code == compile.STATIC) R.slice(a.value) else ""));
                    }
                }
                for (t.handlers, 0..) |hd, k| _ = emit(ops.HANDLER, .{ hd.ref, @intCast(k), hd.modeWord(), 0 }, bstr(hd.name), .{});
                for (t.slots) |sl| _ = emit(ops.SLOT, .{ sl.ref, sl.kind, sl.child, @intFromBool(isList(sl.kind)) }, .{}, .{});
            }
            pub fn clone(ti: u32, base: u32, before: u32) void {
                const k = emitBlock(ops.CLONE, .{ ti, base, before, 0 }, E.NO_HANDLE, .{}, .{});
                PENDING.append(R.gpa, .{ .op = k, .base = base }) catch A.oom();
            }
            pub fn writeHole(node: u32, h: *const E.Hole, value: []const u8, flag: bool) void {
                switch (h.kind) {
                    compile.HOLE_TEXT => _ = emit(ops.TEXT, .{ node, 0, 0, 0 }, .{}, bstr(value)),
                    compile.HOLE_ATTR, compile.HOLE_PROP, compile.HOLE_STYLE => {
                        const code: u32 = switch (h.kind) {
                            compile.HOLE_ATTR => ops.ATTR,
                            compile.HOLE_PROP => ops.PROP,
                            else => ops.STYLE,
                        };
                        _ = emit(code, .{ node, h.attr, 0, 0 }, bstr(R.slice(h.name)), bstr(value));
                    },
                    else => _ = emit(ops.BOOL, .{ node, h.attr, @intFromBool(flag), 0 }, bstr(R.slice(h.name)), .{}),
                }
            }
            pub fn writeStyle(_: u32, _: u32, _: anytype) void {
                R.fatal("engine: no style groups on .tree");
            }
            /// C5: no record. The CLONE of block `i` has its handle, the TEMPLATE its handlers.
            pub fn on(i: u32, _: *const E.Compiler.Handler, k: u32) void {
                if (k == 0) resolve(i);
            }
            pub fn sub(i: u32, sb: *const E.Compiler.Sub, k: u32) void {
                if (k == 0) resolve(i);
                if (isTask(sb)) return queueStart(E.handleOf(i), k);
                if (isNav(sb)) NAV_SUBS.append(R.gpa, .{ .bh = E.handleOf(i), .k = k }) catch A.oom();
                if (isLeave(sb)) {
                    // NV4: a guard in a screen of a stack belongs to its screen (nav.zig `screenLeave`).
                    if (if (nav.mobile) screenOf(i) else null) |sc| nav.screenLeave(E.handleOf(i), k, sc.tab, sc.screen, R.slice(sb.arg)) else nav.leaveChanged(R.slice(sb.arg), true);
                }
                _ = emitBlock(ops.SUB, .{ E.blk(i).base + sb.ref, 0, k, 0 }, E.handleOf(i), bstr(R.slice(sb.kind)), bstr(R.slice(sb.arg)));
            }
            pub fn unsub(i: u32, k: u32) void {
                // A task node that goes before its start does not start. A started task
                // is canceled by its block's free (`on_free`), which comes first.
                if (isTask(&E.tmpl(E.blk(i).tmpl).subs[k])) return dropStart(E.handleOf(i), k);
                if (isNav(&E.tmpl(E.blk(i).tmpl).subs[k])) dropNav(E.handleOf(i), k);
                if (isLeave(&E.tmpl(E.blk(i).tmpl).subs[k]) and !nav.screenLeaveGone(E.handleOf(i), k)) nav.leaveChanged(R.slice(E.tmpl(E.blk(i).tmpl).subs[k].arg), false);
                _ = emitBlock(ops.UNSUB, .{ 0, 0, k, 0 }, E.handleOf(i), .{}, .{});
            }
            pub fn move(i: u32, before: u32) void {
                _ = emit(ops.MOVE, .{ E.firstNode(i), E.lastNode(i), before, 0 }, .{}, .{});
            }
            pub fn remove(i: u32) void {
                _ = emit(ops.REMOVE, .{ E.firstNode(i), E.lastNode(i), 0, 0 }, .{}, .{});
            }
            /// Before its base can go to another block, a CLONE of this entry gets its handle.
            pub fn onFree(i: u32) void {
                if (PENDING.items.len > 0) resolve(i);
                // A frozen (leaving) block had its call at `onLeave`.
                if (E.blk(i).live) if (on_free) |f| f(E.handleOf(i));
            }
            pub fn onWriteFrom(_: Handle) void {}
            /// The start of an await's task (step M10, docs/BOINK_TASK_WRITES.md 4.3, AW2;
            /// the DVUI adapter's hook): while it runs, `ACT_BLOCK` is the pending part's
            /// block `bh`, so `Host.start!` makes that block the task's owner (a freed
            /// block cancels it, R6). The engine sets `ACT_DEPS` to the empty set around
            /// it, so the task keeps no write set (`Io.effects`).
            pub fn startAwait(bh: Handle, f: R.Callable, arg: *R.CallArg) void {
                const before = ACT_BLOCK;
                ACT_BLOCK = bh;
                defer ACT_BLOCK = before;
                R.callErased(f, @ptrCast(&E.MODEL), @ptrCast(arg));
            }
            /// The timer of a delayed await (RT14, `{#await}` `delay={ms}`): a TIMER record whose
            /// reply (kind `delay`) is the engine's `delayFire` for pending block `bh`.
            pub fn delayTimer(bh: Handle, ms: u32) void {
                const id = keep(.{ .block = bh, .f = undefined, .kind = .delay, .deps = 0 });
                _ = emit(TIMER, .{ id, ms, 0, 0 }, .{}, .{});
            }

            // Animation (T18a, docs/ANIMATION_DESIGN.md 4.6; the DVUI adapter's hooks).
            /// A block mounted by a refresh with an intro.
            pub fn intro(i: u32) void {
                _ = emit(ops.INTRO, .{ E.firstNode(i), E.lastNode(i), 0, E.blk(i).base }, .{}, .{});
            }
            /// A removed block with an outro leaves: no REMOVE until `left`.
            pub fn leave(i: u32) void {
                _ = emitBlock(ops.LEAVE, .{ 0, E.firstNode(i), E.lastNode(i), E.blk(i).base }, E.handleOf(i), .{}, .{});
            }
            /// A leaving block was mounted again.
            pub fn revive(i: u32) void {
                _ = emitBlock(ops.REVIVE, .{ E.firstNode(i), E.lastNode(i), 0, E.blk(i).base }, E.handleOf(i), .{}, .{});
            }
            /// A keyed each with `animate` is about to insert, remove or move items.
            pub fn flip(anchor: u32) void {
                _ = emit(ops.FLIP, .{ anchor, 0, 0, 0 }, .{}, .{});
            }
            /// Each block of a leaving subtree, as it freezes. It is not live any more, so
            /// `resolveAll` would skip it: its CLONE gets its handle now. Its tasks are
            /// canceled now, as the DVUI adapter does (R6, R7).
            pub fn onLeave(i: u32) void {
                if (PENDING.items.len > 0) resolve(i);
                if (on_free) |f| f(E.handleOf(i));
            }

            /// The dev warning (WG): an `{#each}` that is not lazy mounted 1000 rows or more: the text of
            /// the web host's warning, from the dev poll (`devBigEach`), to the host log.
            pub fn bigEachLate(text: []const u8) void {
                R.log(text);
            }

            /// A lazy slot was refreshed (WN): its LAZY record, from which the host sizes its table.
            /// The numbers go in the text of `s1`, in the order `ops.zig` names.
            pub fn lazy(r: *const E.LazyOp) void {
                var buf: [96]u8 = undefined;
                const text = std.fmt.bufPrint(&buf, "{d} {d} {d} {d} {d} {d} {d} {d}", .{ r.start, r.end, r.pin, r.shift, r.range, r.initial, r.overscan, r.stripe }) catch unreachable;
                _ = emitBlock(ops.LAZY, .{ 0, r.slot, r.anchor, r.len }, r.block, bstr(text), .{});
            }

            pub fn gateReady() bool {
                return false;
            }
            pub fn increfBefore() void {}
            pub fn beforeModel() R.Model {
                return R.no_model;
            }
            pub fn actStart(_: Handle, _: u8) void {}
            /// The acts ran: a task started after them (from the refresh) has no act.
            pub fn actEnd(_: void) void {
                ACT_BLOCK = NO_HANDLE;
            }
            /// The convention check runs between these two (`refreshAll`): a test
            /// build times it (`CHECK_NS`).
            pub fn refreshed() void {
                if (timed) CHECK_T0 = monoNs();
            }
            pub fn checked() void {
                if (timed) CHECK_NS += monoNs() - CHECK_T0;
            }
        };

        pub const E = shared.Engine(H);

        fn isList(kind: u8) bool {
            return kind == compile.SLOT_EACH or kind == compile.SLOT_EACH_SEL or kind == compile.SLOT_EACH_DEPS or kind == compile.SLOT_LAZY;
        }

        /// A task node: a subscription of kind "task" (`View.task`, `View.effect`).
        fn isTask(sb: *const E.Compiler.Sub) bool {
            return std.mem.eql(u8, R.slice(sb.kind), "task");
        }

        /// The port subscription of the router (RT6, `nav.zig`): `<boink:port name="boink.nav">`.
        fn isNav(sb: *const E.Compiler.Sub) bool {
            return std.mem.eql(u8, R.slice(sb.kind), "port") and std.mem.eql(u8, R.slice(sb.arg), "boink.nav");
        }

        /// A leave guard (RT11, `<boink:leave>`): its argument is its level.
        fn isLeave(sb: *const E.Compiler.Sub) bool {
            return std.mem.eql(u8, R.slice(sb.kind), "leave");
        }

        /// NV4: the index of the `<screen>` of a stack that holds block `i` (an `{#each}` item whose root is
        /// a `screen` element: its index is its entry), or null. NV11: with tabs, the index of the `<tab>` item
        /// around it (its tab); 0 with none.
        fn screenOf(i: u32) ?struct { tab: usize, screen: usize } {
            var b = i;
            var screen: ?usize = null;
            while (b != NONE) : (b = E.blk(b).parent) {
                const x = E.blk(b);
                if (x.kind != .item) continue;
                const t = E.tmpl(x.tmpl);
                if (t.lead != 0 or t.first >= t.protos.len) continue;
                const p = t.protos[t.first];
                if (p.kind != .element) continue;
                if (screen == null and std.mem.eql(u8, R.slice(p.name), "screen")) screen = x.index;
                if (screen != null and std.mem.eql(u8, R.slice(p.name), "tab")) return .{ .tab = x.index, .screen = screen.? };
            }
            return if (screen) |sc| .{ .tab = 0, .screen = sc } else null;
        }

        /// The mounted `boink.nav` subscriptions (block handle, subscription index).
        var NAV_SUBS: std.ArrayList(Start) = .empty;

        fn dropNav(bh: Handle, k: u32) void {
            for (NAV_SUBS.items, 0..) |s, n| if (s.bh == bh and s.k == k) {
                _ = NAV_SUBS.orderedRemove(n);
                return;
            };
        }

        /// The next event of the router's host goes to each `boink.nav` subscription, in mount
        /// order, after the handler that sent the command (never inside it). With no
        /// subscription the app has no router and the event is dropped.
        fn deliverNav() void {
            const ev = nav.take() orelse return;
            defer nav.free(ev);
            const subs = gpa.dupe(Start, NAV_SUBS.items) catch oom();
            defer gpa.free(subs);
            // Each act counts its hole calls from zero: the count of an event is the sum over its subscriptions.
            var calls: @TypeOf(E.STAT_CALLS) = 0;
            for (subs) |s| {
                _ = runAct(s.bh, s.k, ev, true);
                calls += E.STAT_CALLS;
            }
            if (subs.len > 0) E.STAT_CALLS = calls;
        }

        /// The host's own navigation (the Back and Forward keys, the swipe, the Go menu): `n`
        /// entries along the history. True when the history moved; the app gets a `pop`.
        pub fn navGo(n: i64) bool {
            enter("boink_engine_nav_go");
            defer finish();
            return nav.go(n);
        }

        /// The host's own push (a deep link while the app runs, the spec step `navigate`).
        pub fn navPush(url: []const u8) void {
            enter("boink_engine_nav_push");
            defer finish();
            nav.hostPush(url);
        }

        /// The system opened the app with a link (`nav.zig` `link`).
        pub fn navLink(url: []const u8) void {
            enter("boink_engine_nav_link");
            defer finish();
            nav.link(url);
        }

        /// The host's own replace (the first entry of a restored stack).
        pub fn navReplace(url: []const u8) void {
            enter("boink_engine_nav_replace");
            defer finish();
            nav.hostReplace(url);
        }

        /// NV11: the host's own selection of tab `k` (the tab bar). True when the active tab changed; the app gets a `tab`.
        pub fn navTab(k: u32) bool {
            enter("boink_engine_nav_tab");
            defer finish();
            return nav.selectTab(k);
        }

        /// The task nodes mounted in this entry whose task has not started (block handle,
        /// subscription index), in mount order.
        const Start = struct { bh: Handle, k: u32 };
        var STARTS: std.ArrayList(Start) = .empty;

        fn queueStart(bh: Handle, k: u32) void {
            STARTS.append(gpa, .{ .bh = bh, .k = k }) catch oom();
        }
        fn dropStart(bh: Handle, k: u32) void {
            for (STARTS.items, 0..) |s, n| if (s.bh == bh and s.k == k) {
                _ = STARTS.orderedRemove(n);
                return;
            };
        }

        /// Every lowered template (the root and each switch branch), dropped at `deinit`.
        var LOWERED: std.ArrayList(R.RocTemplate) = .empty;

        // -------------------------------------------------------------------
        // Entries. Each one runs on the main thread, is not reentrant, and leaves
        // its ops in BUF.
        // -------------------------------------------------------------------

        var IN_ENGINE = false;
        var STARTED = false;

        /// A test build (a root module that declares `boink_test_entries`: the Linux test
        /// host, the test variant of the Swift library) times the convention check, so
        /// the benchmark's engine time leaves it out (`boink_engine_test_check_ns`). The
        /// release library has none of it.
        const timed = @hasDecl(@import("root"), "boink_test_entries");
        /// ns of the convention check in the current (or last) entry.
        pub var CHECK_NS: u64 = 0;
        var CHECK_T0: u64 = 0;

        fn monoNs() u64 {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(.MONOTONIC, &ts);
            return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
        }

        fn enter(comptime what: []const u8) void {
            if (IN_ENGINE) R.fatal("engine: " ++ what ++ " called while the engine runs (not reentrant)");
            IN_ENGINE = true;
            if (timed) CHECK_NS = 0;
        }

        /// The end of an entry: the task nodes it mounted start and the failed replies it
        /// made run now (they may make more), then the tasks (M9), again while their writes
        /// mount task nodes or make failed replies, then every CLONE gets its block handle.
        fn finish() void {
            runFails();
            if (run_tasks) |f| {
                // `STAT_CALLS` of the entry: its own refresh, its starts' refreshes and its
                // task writes' refreshes.
                var own = E.STAT_CALLS;
                TASK_CALLS = 0;
                defer E.STAT_CALLS = own + TASK_CALLS;
                var wake = f();
                var rounds: u32 = 0;
                while (STARTS.items.len > 0 or FAILS.items.len > 0 or nav.pending()) : (rounds += 1) {
                    if (rounds == 10_000) R.fatal("engine: task starts do not end (a task whose writes mount a new task node each time)");
                    // An act (a start's or an event's) refreshes with a count of its own: the
                    // engine resets it at each act, so each round counts from zero.
                    E.STAT_CALLS = 0;
                    runFails();
                    own += E.STAT_CALLS;
                    wake = f();
                }
                switch (wake) {
                    .none => disarm(),
                    .after => |w| if (!WAKE_ARMED or WAKE_AT != w.at) {
                        disarm();
                        _ = emit(TIMER, .{ TASK_TIMER, @truncate(w.ms), @truncate(w.ms >> 32), 0 }, .{}, .{});
                        WAKE_ARMED = true;
                        WAKE_AT = w.at;
                    },
                }
                runFails();
            }
            resolveAll();
            IN_ENGINE = false;
        }

        /// The queued task starts (`STARTS`, of blocks still live) and the failed replies,
        /// until none is left: a start or a reply may mount more task nodes.
        fn runFails() void {
            var rounds: u32 = 0;
            while (FAILS.items.len > 0 or STARTS.items.len > 0 or nav.pending()) : (rounds += 1) {
                if (rounds == 10_000) R.fatal("engine: failed replies do not end (a reply that makes a failed effect each time)");
                if (nav.pending()) {
                    deliverNav();
                    continue;
                }
                if (STARTS.items.len > 0) {
                    const s = STARTS.orderedRemove(0);
                    _ = runAct(s.bh, s.k, "", true);
                    continue;
                }
                const i = FAILS.orderedRemove(0);
                _ = runReply(i, 0);
            }
        }

        fn disarm() void {
            if (!WAKE_ARMED) return;
            _ = emit(TIMER_CANCEL, .{ TASK_TIMER, 0, 0, 0 }, .{}, .{});
            WAKE_ARMED = false;
        }

        /// `roc_init` with the flags, `roc_view`, compile, mount the root block. `check`:
        /// the debug check of the conventions (its reports: `report`).
        pub fn start(flags: []const u8, check: bool) void {
            enter("boink_engine_start");
            defer finish();
            if (STARTED) R.fatal("engine: boink_engine_start twice");
            STARTED = true;
            E.CHECK = check;
            // MP1: only the test variant reports it (a release library has 0 B of the hook).
            if (timed) compile.misplaced = &misplaced;
            compile.refused = &refused;
            E.DBG_EVENT = "init";
            nav.gpa = gpa;
            nav.reset(nav.fromFlags(flags));
            E.MODEL = R.init(flags);
            const root = E.addTemplates(R.view());
            E.EPOCH = 1;
            E.STAT_CALLS = 0;
            _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
        }

        /// A name or declaration that the compiler leaves out (compile.zig `tell`: D8, D15): a
        /// report line in the check, as the web check host prints it.
        fn refused(what: []const u8, name: []const u8, value: []const u8) void {
            if (!E.CHECK) return;
            E.say("refused ");
            E.say(what);
            E.say(" `");
            E.say(name[0..@min(name.len, 60)]);
            E.say("` (docs/RECIPES.md, \"XSS\")");
            if (value.len > 0) {
                E.say(": ");
                E.say(value[0..@min(value.len, 60)]);
            }
            E.say("\n");
        }

        /// An item action outside its list (`compile.MISPLACED`, from the checked lowering,
        /// MP1): a report line while the check runs (the host adds its `check: ` prefix; the
        /// text is that of every host).
        fn misplaced(event: []const u8, what: []const u8) void {
            if (!E.CHECK) return;
            E.say(what);
            E.say(" (event ");
            E.sayQ(event);
            E.say(") is not in an each item (on_select: an each_sel item), so it does nothing\n");
        }

        /// Run handler `hi` of block handle `bh` with event data `ev`. False when the
        /// block is gone (the event is dropped).
        pub fn dispatch(bh: Handle, hi: u32, ev: []const u8) bool {
            enter("boink_engine_dispatch");
            defer finish();
            return wrote(runAct(bh, hi, ev, false));
        }

        /// Run subscription `si` of block handle `bh` (a SUB record's block and index).
        pub fn fire(bh: Handle, si: u32, ev: []const u8) bool {
            enter("boink_engine_fire");
            defer finish();
            return wrote(runAct(bh, si, ev, true));
        }

        /// Called after a handler, a reply or a task wrote the model (`frame_loop.zig`).
        pub var on_write: ?*const fn () void = null;

        fn wrote(ran: bool) bool {
            if (ran) if (on_write) |f| f();
            return ran;
        }

        fn runAct(bh: Handle, n: u32, ev: []const u8, sub: bool) bool {
            const i = E.liveBlock(bh) orelse return false;
            const t = E.tmpl(E.blk(i).tmpl);
            if (n >= (if (sub) t.subs.len else t.handlers.len)) R.fatal("engine: no such handler");
            // A task that the acts start is owned by this block (`actEnd` clears it).
            ACT_BLOCK = bh;
            E.runActs(i, n, R.rocStr(ev), sub);
            ACT_BLOCK = NO_HANDLE;
            return true;
        }

        /// An entry of the host that is no event of a block: an HTTP answer (M12, `tasks.zig`).
        /// `f` runs on the main thread, then the tasks run as at the end of any entry.
        pub fn external(comptime what: []const u8, f: *const fn (*anyopaque) void, ctx: *anyopaque) void {
            enter(what);
            defer finish();
            E.STAT_CALLS = 0;
            f(ctx);
        }

        /// The outro of leaving block `bh` (a LEAVE record) ended: its nodes go (a REMOVE
        /// record) and it is freed. False, with no record, for any other handle: a live
        /// block, a block under a leaving one, a block that revived, or one freed with a
        /// block around it.
        pub fn left(bh: Handle) bool {
            enter("boink_engine_left");
            defer finish();
            return E.left(bh);
        }

        /// The host's range of lazy slot `si` of block handle `bh` (a LAZY record): it mounts
        /// places `[start, end)`, as a window move; `view` is the place of the first row in view.
        pub fn lazyRange(bh: Handle, si: u32, from: u32, to: u32, view: u32) void {
            enter("boink_engine_lazy_range");
            defer finish();
            E.lazyRange(bh, si, from, to, view);
        }

        /// The row that holds the focus in lazy slot `si` of block handle `bh`: the block handle
        /// of the row (or of a block in it), or NONE.
        pub fn lazyPin(bh: Handle, si: u32, row: Handle) void {
            enter("boink_engine_lazy_pin");
            defer finish();
            E.lazyPin(bh, si, row);
        }

        /// The place of the row with key `key` in lazy slot `si` of block handle `bh`, or NONE.
        pub fn lazyFind(bh: Handle, si: u32, key: []const u8) u32 {
            enter("boink_engine_lazy_find");
            defer finish();
            return E.lazyFind(bh, si, key) orelse NONE;
        }

        /// Timer `id` (a TIMER record) is due: its reply runs with `time` (ms since the
        /// Unix epoch). False when it was canceled or its block is gone.
        pub fn timer(id: u32, time: i64) bool {
            enter("boink_engine_timer");
            defer finish();
            if (id == TASK_TIMER) {
                // The scheduler's wake: `finish` runs the tasks. No refresh of its own.
                WAKE_ARMED = false;
                E.STAT_CALLS = 0;
                return run_tasks != null;
            }
            const i = entry(id) orelse return false;
            if (REPLIES.items[i].kind == .delay) {
                E.DBG_EVENT = "delay";
                E.STAT_CALLS = 0;
                return E.delayFire(take(i).block);
            }
            if (REPLIES.items[i].kind != .timer) return false;
            return runReply(i, time);
        }

        /// An edit report of the running handler (`Host.edit!`, W5). Borrowed strings.
        pub fn addEdit(op: []const u8, nums: []const u8) void {
            if (!STARTED) return;
            E.addEdit(op, nums);
        }

        // -------------------------------------------------------------------
        // Replies (Host.roc stage 1): a boxed function that the adapter calls with
        // { model, env, status, headers, body, time, value } and whose result is the model.
        // -------------------------------------------------------------------

        /// `delay`: the timer of a delayed await (RT14, `H.delayTimer`), with no function.
        const Kind = enum(u8) { timer, fail, delay };
        /// `gen` counts the uses of a table entry: a reply id is `index | gen << ID_BITS`,
        /// so the id of a canceled or replaced timer never names the entry's next reply.
        /// `quiet`: a reply of a `Cmd` (`QUIET_NEXT`): when due it is dropped, with no refresh.
        const Reply = struct { block: Handle, f: R.Callable, kind: Kind, key: []u8 = &.{}, deps: u64, gen: u32 = 0, live: bool = true, quiet: bool = false };
        const ID_BITS = 20;
        const ID_MASK: u32 = (1 << ID_BITS) - 1;
        const GEN_MASK: u32 = (1 << (32 - ID_BITS)) - 1;
        var REPLIES: std.ArrayList(Reply) = .empty;
        var FREE_REPLIES: std.ArrayList(u32) = .empty;
        var FAILS: std.ArrayList(u32) = .empty;
        /// Replies dropped because their block went.
        pub var STAT_DROPPED: u32 = 0;
        /// `Cmd` (the `do` of `<boink:effect>`; `Host.call!` kind 66, `say!` kind 15): the next
        /// reply kept is quiet (docs/EFFECT_DESIGN.md 6).
        pub var QUIET_NEXT = false;

        fn keep(r: Reply) u32 {
            var x = r;
            if (FREE_REPLIES.pop()) |i| {
                x.gen = (REPLIES.items[i].gen + 1) & GEN_MASK;
                REPLIES.items[i] = x;
                return i | (x.gen << ID_BITS);
            }
            // Index ID_MASK stays free: it is `TASK_TIMER`.
            if (REPLIES.items.len >= ID_MASK) R.fatal("engine: too many replies");
            REPLIES.append(gpa, x) catch oom();
            return @intCast(REPLIES.items.len - 1);
        }

        /// The table entry of reply id `id`, or null when the id is stale.
        fn entry(id: u32) ?u32 {
            const i = id & ID_MASK;
            if (i >= REPLIES.items.len) return null;
            const r = REPLIES.items[i];
            if (!r.live or r.gen != id >> ID_BITS) return null;
            return i;
        }

        /// Take reply entry `i` out of the table (the caller owns `f` now).
        fn take(i: u32) Reply {
            const r = REPLIES.items[i];
            REPLIES.items[i].live = false;
            if (r.key.len > 0) gpa.free(r.key);
            REPLIES.items[i].key = &.{};
            FREE_REPLIES.append(gpa, i) catch oom();
            return r;
        }

        fn drop(i: u32) void {
            const r = take(i);
            if (r.kind != .delay) R.dropCallable(r.f);
        }

        /// `Host.timer!`: block, key ("": none), delay, reply (owned).
        pub fn hostTimer(block: Handle, key: []const u8, ms: u64, f: R.Callable) void {
            if (key.len > 0) cancelKey(key);
            const id = keep(.{ .block = block, .f = f, .kind = .timer, .key = gpa.dupe(u8, key) catch oom(), .deps = E.ACT_DEPS, .quiet = QUIET_NEXT });
            QUIET_NEXT = false;
            _ = emit(TIMER, .{ id, @truncate(ms), @truncate(ms >> 32), 0 }, .{}, .{});
        }

        /// `Host.cancel!`: the timer with this key (if any) goes.
        pub fn hostCancel(key: []const u8) void {
            if (key.len > 0) cancelKey(key);
        }

        fn cancelKey(key: []const u8) void {
            for (REPLIES.items, 0..) |r, i| {
                if (r.live and r.kind == .timer and std.mem.eql(u8, r.key, key)) {
                    const id: u32 = @as(u32, @intCast(i)) | (r.gen << ID_BITS);
                    drop(@intCast(i));
                    _ = emit(TIMER_CANCEL, .{ id, 0, 0, 0 }, .{}, .{});
                    return;
                }
            }
        }

        /// `Host.fail!`: an effect this stage does not run. Its reply runs at the end of the entry.
        pub fn hostFail(block: Handle, f: R.Callable) void {
            const id = keep(.{ .block = block, .f = f, .kind = .fail, .deps = E.ACT_DEPS, .quiet = QUIET_NEXT });
            QUIET_NEXT = false;
            FAILS.append(gpa, id & ID_MASK) catch oom();
        }

        /// Call reply entry `i` and refresh, as the web host does (`applyReply`).
        fn runReply(i_reply: u32, time: i64) bool {
            const r = take(i_reply);
            // A reply of a `Cmd` writes nothing: no call, no refresh.
            if (r.quiet) {
                R.dropCallable(r.f);
                return false;
            }
            const i = E.liveBlock(r.block) orelse {
                STAT_DROPPED += 1;
                R.dropCallable(r.f);
                return false;
            };
            E.writeFrom(i);
            E.DBG_EVENT = if (r.kind == .timer) "timer" else "failed effect";
            var arg = R.replyArg(E.MODEL, E.envArg(), time);
            const outer = E.ACT_DEPS;
            E.ACT_DEPS = r.deps;
            R.callErased(r.f, @ptrCast(&E.MODEL), @ptrCast(&arg));
            E.ACT_DEPS = outer;
            R.dropCallable(r.f);
            E.DEPS = E.Compiler.writeMask(r.deps);
            E.refreshAll(.full);
            return wrote(true);
        }

        // -------------------------------------------------------------------
        // Tasks (M9): the engine side of the task layer (`tasks.zig`), as the DVUI
        // adapter's scheduler API (platforms/dvui/host/engine/engine.zig).
        // -------------------------------------------------------------------

        /// The handle of the block whose handler or subscription acts run now (NONE
        /// outside them): a task started there is owned by it.
        pub var ACT_BLOCK: Handle = NO_HANDLE;
        /// Called with the handle of each block about to go (freed, or frozen when it
        /// leaves), while it and its parents are intact.
        pub var on_free: ?*const fn (bh: Handle) void = null;
        /// Called at the end of every entry: run the tasks that can run now.
        pub var run_tasks: ?*const fn () Wake = null;
        var WAKE_ARMED = false;
        var WAKE_AT: u64 = 0;
        /// Hole calls of the task writes of the running entry.
        var TASK_CALLS: u32 = 0;

        /// The write set that a task started now keeps (BOINK_TASK_WRITES 3.3): the
        /// handler's label scope or writer list while its acts run; all outside them.
        pub fn actWrites() u64 {
            return E.ACT_DEPS;
        }

        /// The write set of one write through writer tag `tag` (the `Host.write!` mode
        /// bits from 8 up; 0 no writer) of a task that keeps `writes`.
        pub fn writerSet(writes: u64, tag: u32) u64 {
            return E.Compiler.writerSet(writes, tag);
        }

        /// The env of live block `bh` (item indexes, root first) into `out`.
        pub fn envOf(bh: Handle, out: *std.ArrayList(u64)) bool {
            const i = E.liveBlock(bh) orelse return false;
            out.clearRetainingCapacity();
            var at = i;
            while (at != NONE) : (at = E.blk(at).parent) {
                if (E.blk(at).kind == .item) out.append(gpa, E.blk(at).index) catch oom();
            }
            std.mem.reverse(u64, out.items);
            return true;
        }

        /// The anchor of live block `bh`: its nearest `each` item block at or above it, or
        /// the root block. The anchor holds the key table of the tasks it owns.
        pub fn taskAnchor(bh: Handle) ?Handle {
            var at = E.liveBlock(bh) orelse return null;
            while (E.blk(at).kind != .item and E.blk(at).parent != NONE) at = E.blk(at).parent;
            return E.handleOf(at);
        }

        /// The model now, with one more reference for the caller.
        pub fn modelRef() R.Model {
            R.increfModel(E.MODEL);
            return E.MODEL;
        }

        fn writeArg(bh: Handle, m: R.Model) R.WriteArg {
            var env: std.ArrayList(u64) = .empty;
            defer env.deinit(gpa);
            _ = envOf(bh, &env);
            return R.writeArg(m, env.items);
        }

        /// The first half of a task's write (R14): call `f` (borrowed, `{ model, env } ->
        /// model`) with one more reference to the model, so a crash in it leaves the
        /// engine's model whole. Null (nothing called) when the block is gone. The caller
        /// runs it on the task's fiber, then `taskWriteCommit` on the main stack.
        pub fn taskWriteCompute(bh: Handle, f: R.Callable) ?R.Model {
            _ = E.liveBlock(bh) orelse return null;
            var arg = writeArg(bh, E.MODEL);
            R.increfModel(E.MODEL);
            var out: R.Model = R.no_model;
            R.callErased(f, @ptrCast(&out), @ptrCast(&arg));
            return out;
        }

        /// The second half: `out` (owned) becomes the model, then the refresh with write
        /// set `writes`, as after a handler. False (and `out` dropped) when the block went.
        pub fn taskWriteCommit(bh: Handle, out: R.Model, writes: u64) bool {
            const i = E.liveBlock(bh) orelse {
                R.dropModel(out);
                return false;
            };
            R.dropModel(E.MODEL);
            E.MODEL = out;
            commit(i, writes);
            return true;
        }

        /// A write on the main stack (a defer, a write from a handler's acts): `f`
        /// (borrowed) gets the model, written in place. False when the block is gone.
        pub fn taskWrite(bh: Handle, f: R.Callable, writes: u64) bool {
            const i = E.liveBlock(bh) orelse return false;
            var arg = writeArg(bh, E.MODEL);
            var out: R.Model = R.no_model;
            R.callErased(f, @ptrCast(&out), @ptrCast(&arg));
            E.MODEL = out;
            commit(i, writes);
            return true;
        }

        fn commit(i: u32, writes: u64) void {
            E.DBG_EVENT = "task write";
            E.writeFrom(i);
            E.DEPS = E.Compiler.writeMask(writes);
            E.refreshAll(.full);
            TASK_CALLS += E.STAT_CALLS;
            _ = wrote(true);
        }

        /// The end of an await's task (`Host.settle!`, on the main stack): table `t` (owned)
        /// of the settled part, for the await whose pending part is block handle `bh`. The
        /// part replaces the pending part (its records go to the op buffer). False, with
        /// `t` dropped, when `bh` is not a live pending block (the check reports it).
        pub fn settle(bh: Handle, t: R.RocTemplate) bool {
            E.DBG_EVENT = "settle";
            const ok = E.settle(bh, t);
            if (ok) TASK_CALLS += E.STAT_CALLS;
            return ok;
        }

        /// Hole calls of the last refresh (the task layer's trace in test runs).
        pub fn statCalls() u32 {
            return E.STAT_CALLS;
        }

        /// Bumped by every refresh: a write of the model by a handler, a reply or a task.
        pub fn epoch() u32 {
            return E.EPOCH;
        }

        // -------------------------------------------------------------------
        // Read entries and the end
        // -------------------------------------------------------------------

        pub fn live(bh: Handle) bool {
            return E.liveBlock(bh) != null;
        }

        /// The static render of the model (`View.render_in` in law mode) into `out`, with
        /// each settled await part replaced by the render of its op 0 (`E.lawPage`).
        pub fn render(out: *std.ArrayList(u8)) void {
            enter("boink_engine_render");
            defer IN_ENGINE = false;
            R.increfModel(E.MODEL);
            const s = R.render(E.MODEL);
            defer R.dropStr(s);
            out.clearRetainingCapacity();
            E.lawPage(R.slice(&s), out);
        }

        pub fn opsClear() void {
            if (IN_ENGINE) R.fatal("engine: boink_engine_ops_clear while the engine runs");
            BUF.clear();
        }

        var REPORT_OUT: std.ArrayList(u8) = .empty;

        /// The broken promises the convention check reported since the last call.
        pub fn report() []const u8 {
            if (IN_ENGINE) R.fatal("engine: boink_engine_check_report while the engine runs");
            REPORT_OUT.clearRetainingCapacity();
            REPORT_OUT.appendSlice(gpa, E.REPORT.items) catch oom();
            E.REPORT.clearRetainingCapacity();
            return REPORT_OUT.items;
        }

        /// `E.devDeinit` once a swap ran (`devSwap`), for `deinit`: a call through it is no
        /// reference to the dev code, which only `roc_dev` reaches.
        var DEV_DEINIT: ?*const fn () void = null;

        /// Dev mode level 2 (`dev.zig`): new markup from `boink dev` (the bytes of
        /// zig/boink/src/markup.zig `encode`): a new root op list of this build from
        /// `roc_view`, the specs compiled with its functions, the root mounted again with the
        /// model. True when it swapped (records in the buffer); false: no change.
        pub fn devSwap(s: []const u8) bool {
            enter("boink_engine_dev_poll");
            defer finish();
            E.DBG_EVENT = "dev swap";
            DEV_DEINIT = &E.devDeinit;
            const view = R.view();
            if (!E.devSwap(s, view)) {
                R.dropTemplate(view);
                return false;
            }
            // The engine drops it with `H.dropLowered` at the next swap, else `deinit`.
            LOWERED.append(gpa, view) catch oom();
            return true;
        }

        /// Dev mode (`dev.zig`): the dev warning of an each that is not lazy with thousands of rows.
        pub fn devBigEach() void {
            E.devBigEach();
        }

        /// Unmount everything (REMOVE records) and drop every Roc value the adapter holds.
        pub fn deinit() void {
            enter("boink_engine_deinit");
            defer IN_ENGINE = false;
            E.removeRoot();
            for (REPLIES.items, 0..) |r, i| if (r.live) drop(@intCast(i));
            REPLIES.deinit(gpa);
            FREE_REPLIES.deinit(gpa);
            FAILS.deinit(gpa);
            STARTS.deinit(gpa);
            NAV_SUBS.clearRetainingCapacity();
            R.dropModel(E.MODEL);
            E.MODEL = R.no_model;
            if (E.ENV_LIST.elements_ptr != null) E.ENV_LIST.decref(R.roc_host);
            E.ENV_LIST = .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
            E.ENV_OK = false;
            E.freeAllTemplates();
            // After a swap: its op list, its strings and its view (which leaves LOWERED).
            if (DEV_DEINIT) |f| f();
            DEV_DEINIT = null;
            for (LOWERED.items) |t| R.dropTemplate(t);
            LOWERED.deinit(gpa);
            E.BLOCKS.deinit(gpa);
            E.FREE_BLOCKS.deinit(gpa);
            E.ENV.deinit(gpa);
            E.STEPS.deinit(gpa);
            E.STEP_BYTES.deinit(gpa);
            E.SEL_OLD.deinit(gpa);
            E.REPORT.deinit(gpa);
            REPORT_OUT.deinit(gpa);
            PENDING.deinit(gpa);
            BUF.deinit(gpa);
            // Empty again (a deinit leaves them undefined), so a start can follow: the spec
            // step `reload` (M11) starts the engine again in the same process.
            REPLIES = .empty;
            FREE_REPLIES = .empty;
            FAILS = .empty;
            STARTS = .empty;
            LOWERED = .empty;
            E.BLOCKS = .empty;
            E.FREE_BLOCKS = .empty;
            E.ENV = .empty;
            E.STEPS = .empty;
            E.STEP_BYTES = .empty;
            E.SEL_OLD = .empty;
            E.REPORT = .empty;
            REPORT_OUT = .empty;
            PENDING = .empty;
            BUF = .{};
            STARTED = false;
        }
    };
}
