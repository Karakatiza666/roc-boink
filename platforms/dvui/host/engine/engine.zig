//! The desktop engine (docs/gpu/DESIGN.md 6.10): the engine shared with the block host
//! (`hostlib/engine/engine.zig`, module `boink_engine`; rule 6.6 and 4.6 of
//! docs/BOINK_SIGNALS.md) instantiated for 64-bit native code, with its
//! output going to a comptime `Sink` (the retained tree, `tree.zig`) and its templates
//! compiled to node prototypes (`compile.zig`, `.tree` output).
//!
//! Shared with the block host: templates compiled once, blocks with a cell per hole and
//! the child blocks of their slots, handles with generations, the env of `each` items,
//! the refresh after a write (only the cells that changed are written; the read and
//! write sets skip the holes whose labels a write misses, C4b), the keyed
//! reconcile with one LIS, the handler modes (`up`, select, `shape`), the equality
//! gates of `Lift.each_eq`/`focus_eq` with the wide gate (docs/gpu/improve-A-model.md 1.4),
//! dispatch, and the debug check of the conventions (unique keys, the select write,
//! shape hints, gates), which runs in every build here (`CHECK`).
//!
//! This file has what is the desktop's own: the Roc ABI through `roc.zig`, the sink
//! calls, the model before a write (R9's `KEEP_BEFORE` and the gates), the scheduler's
//! API (task writes, anchors, envs, the block-free callback), the report printing,
//! misplaced item actions, and `deinit` (0 live Roc allocations at exit). No style
//! groups (the tree keeps each style hole), subscriptions are nodes, no model capture
//! check yet (needs allocator headers; DESIGN.md 6.14 puts it last).
//!
//! Sink calls (each with node handles; a block's nodes are `base + proto index`):
//! `template(ti, descs, attrs)` once per template before its first clone,
//! `clone(ti, base, before)`, `text(node, bytes)`, `attr(node, attr, hole kind, name,
//! bytes, flag)`, `on(node, event, block, handler)`, `sub(node, block, index, kind,
//! arg)`, `unsub(block, index)`, `move(first, last, before)`, `remove(first, last)`.
//! `before` NONE means the end of the root container.
//!
//! Animation (E8, `dvui.Tween`; docs/ANIMATION_DESIGN.md 4.2 to 4.4): the hooks `intro`,
//! `leave` and `revive` of the shared engine go to the sink as `intro(first, last, base)`,
//! `leave(block, first, last, base)` and `revive(block, first, last, base)`; the sink's
//! player calls back `on_left(block)` when a leaving block's outro ended (`Core.left`, in
//! process). A leaving block's tasks are canceled when it leaves (`onLeave`, while the
//! model before the write is kept for R9), not when it is freed. FLIP (E8e, 4.5): the hook
//! `flip(anchor)` goes to the sink as `flip(anchor)` (the sink keeps the places of the marked
//! items before the anchor; its next walk plays the moves).
const std = @import("std");
const file = @This();
const roc = @import("../roc.zig");
const abi = roc.abi;
const shared = @import("boink_engine");
const devmod = @import("../dev.zig");
const navhost = @import("../nav.zig");
pub const compile = shared.compile;

const RocStr = abi.RocStr;
const Callable = abi.RocErasedCallable;
const EnvList = abi.RocListWith(u64, false);
const KeyList = abi.RocList(RocStr);
// Op layout, derived from the entry point types, so a change in Template.roc fails here.
const RocTemplate = abi.Template;
const Op = std.meta.Child(std.meta.Child(@FieldType(@FieldType(abi.Template, "ops"), "elements_ptr")));
// The one argument of a boxed hole, handler or subscription (Template.Call).
const CallArg = abi.__AnonStruct_67bc5834d04a4014;
// The argument of a gate (Template.Pair) and its result.
const PairArg = abi.__AnonStruct_e035cbf1eb8ca6c7;
const BoolList = abi.RocListWith(bool, false);
comptime {
    if (@typeInfo(@TypeOf(abi.roc_view)).@"fn".return_type.? != RocTemplate) @compileError("roc_view does not give a Template");
    if (@FieldType(RocTemplate, "ops") != abi.RocList(Op)) @compileError("Template.ops is not a list of ops");
    for (.{ "a", "b" }) |f| if (@FieldType(Op, f) != RocStr) @compileError("op field " ++ f);
    if (@FieldType(RocTemplate, "gates") != abi.RocList(Callable)) @compileError("Template.gates is not a list of boxed functions");
    for (.{ "text", "keys", "act", "branch" }) |f| if (@FieldType(Op, f) != Callable) @compileError("op field " ++ f);
    if (@FieldType(PairArg, "old") != abi.RocBox or @FieldType(PairArg, "new") != abi.RocBox or
        @FieldType(PairArg, "env") != EnvList or @FieldType(PairArg, "map") != EnvList) @compileError("Template.Pair layout");
    if (@typeInfo(@TypeOf(abi.roc_drop_diff)).@"fn".param_types[0].? != Callable) @compileError("roc_drop_diff");
    if (@FieldType(Op, "code") != u8 or @FieldType(Op, "n") != u32) @compileError("op code or n");
    if (@FieldType(CallArg, "model") != abi.RocBox or @FieldType(CallArg, "env") != EnvList or
        @FieldType(CallArg, "ev") != RocStr or @FieldType(CallArg, "block") != u64) @compileError("Template.Call layout");
}

const HOLE_TEXT = compile.HOLE_TEXT;

pub const NONE = compile.NONE;

fn strOf(s: *const RocStr) []const u8 {
    return s.asSlice();
}

/// A small (inline) empty string: `asSlice` of a heap string with no bytes would cast null.
const EMPTY_STR = RocStr.empty();

const gpa = std.heap.c_allocator;

fn trap(msg: []const u8) noreturn {
    roc.guard.fatal(msg);
}
fn oom() noreturn {
    trap("engine: out of memory");
}

/// The engine over sink type `Sink`. One per process: its state is container-level.
pub fn Engine(comptime Sink: type) type {
    return struct {
        var SINK: *Sink = undefined;

        /// The shared engine (hostlib/engine/engine.zig) with the desktop's parameters.
        pub const Core = shared.Engine(Desk);
        pub const Kind = Core.Kind;
        pub const Write = Core.Write;
        const blk = Core.blk;
        const handleOf = Core.handleOf;
        pub const liveBlock = Core.liveBlock;
        pub const refreshAll = Core.refreshAll;

        const Desk = struct {
            pub const RocStr = abi.RocStr;
            pub const Callable = abi.RocErasedCallable;
            pub const EnvList = abi.RocListWith(u64, false);
            pub const KeyList = abi.RocList(abi.RocStr);
            pub const BoolList = abi.RocListWith(bool, false);
            pub const CallArg = abi.__AnonStruct_67bc5834d04a4014;
            pub const PairArg = abi.__AnonStruct_e035cbf1eb8ca6c7;
            pub const RocTemplate = abi.Template;
            pub const Op = std.meta.Child(std.meta.Child(@FieldType(@FieldType(abi.Template, "ops"), "elements_ptr")));
            pub const Model = abi.RocBox;
            pub const no_model: abi.RocBox = null;
            pub const no_ev = abi.RocStr.empty();
            pub const roc_host = &roc.host;
            pub const gpa = std.heap.c_allocator;

            pub const output = compile.Output.tree;
            /// The handlers carry the `|capture`, samples and `|lock` flags (EV8, `Options.pointer`).
            pub const pointer_flags = true;
            pub const gates = true;
            /// The read and write sets of a template (docs/TEMPLATES_DESIGN.md 5.11; C4b): the
            /// labels of `Dvui.scope` and `.writes`; unlabelled holes and handlers are all.
            pub const sets = true;
            pub const debug = true;
            /// The reactivity counters (RT1a): the spec hosts only (root `spec_steps`:
            /// `main_spec.zig`, `main_walk_spec.zig`), so the release hosts pay 0 B for them.
            pub const counters = @hasDecl(@import("root"), "spec_steps");
            pub const check_default = true;
            pub const style_groups = false;
            pub const mount_writes_false = true;
            pub const empty_str = &EMPTY_STR;
            pub const hint_shape = "a .keeps_items() hint";
            pub const hint_gate = "each_any or focus_any";
            /// Dev mode level 2 (`devSwap`, host `dev.zig`): reached only through `roc_dev`.
            pub const dev = true;

            pub inline fn box(m: abi.RocBox) abi.RocBox {
                return m;
            }
            pub inline fn increfModel(m: abi.RocBox) void {
                abi.increfBox(m, 1);
            }
            pub inline fn slice(s: *const abi.RocStr) []const u8 {
                return s.asSlice();
            }
            pub const strOf = file.strOf;
            pub fn rocStr(key: []const u8) abi.RocStr {
                return roc.str(key);
            }
            pub fn dropStr(s: abi.RocStr) void {
                s.decref(&roc.host);
            }
            pub fn dropKeys(ks: abi.RocList(abi.RocStr)) void {
                abi.decrefListOfStr(ks, &roc.host);
            }
            pub const callErased = roc.callErased;
            pub fn oom() noreturn {
                trap("engine: out of memory");
            }
            pub fn fail(comptime msg: []const u8) noreturn {
                trap(msg);
            }

            pub fn lowered(t: abi.Template) void {
                LOWERED.append(std.heap.c_allocator, t) catch file.oom();
            }
            /// Only the root op list of a dev swap goes before the end (`devSwap`); every other
            /// lowered template stays in LOWERED until `deinit`, as without dev mode.
            pub fn dropLowered(t: abi.Template) void {
                const v = DEV_VIEW orelse return;
                if (v.ops.elements_ptr != t.ops.elements_ptr) return;
                DEV_VIEW = null;
                t.decref(&roc.host);
            }

            pub fn sendTemplate(ti: u32, t: *const Core.Tmpl) void {
                const d = t.describe(std.heap.c_allocator) catch file.oom();
                SINK.template(ti, d.descs, d.attrs);
            }
            pub fn clone(ti: u32, base: u32, before: u32) void {
                SINK.clone(ti, base, before);
            }
            pub fn writeHole(node: u32, h: *const Core.Hole, value: []const u8, flag: bool) void {
                if (h.kind == HOLE_TEXT) {
                    SINK.text(node, value);
                } else {
                    SINK.attr(node, h.attr, h.kind, h.name.asSlice(), value, flag);
                }
            }
            pub fn on(i: u32, hd: *const Core.Compiler.Handler, k: u32) void {
                SINK.on(blk(i).base + hd.ref, hd.name, handleOf(i), k, .{ .capture = hd.capture, .samples = hd.samples, .lock = hd.lock });
            }
            pub fn sub(i: u32, sb: *const Core.Compiler.Sub, k: u32) void {
                SINK.sub(blk(i).base + sb.ref, handleOf(i), k, sb.kind.asSlice(), sb.arg.asSlice());
                // DV3: the router's port (`nav.zig`); DV4's leave guards go there too.
                navhost.mounted(handleOf(i), k, sb.kind.asSlice(), sb.arg.asSlice());
            }
            pub fn unsub(i: u32, k: u32) void {
                SINK.unsub(handleOf(i), k);
                const sb = &Core.tmpl(blk(i).tmpl).subs[k];
                navhost.unmounted(handleOf(i), k, sb.kind.asSlice(), sb.arg.asSlice());
            }
            pub fn move(id: u32, before: u32) void {
                SINK.move(Core.firstNode(id), Core.lastNode(id), before);
            }
            pub fn remove(i: u32) void {
                SINK.remove(Core.firstNode(i), Core.lastNode(i));
            }

            /// E8: a block mounted by a refresh plays its intros (the sink's player).
            pub fn intro(i: u32) void {
                SINK.intro(Core.firstNode(i), Core.lastNode(i), blk(i).base);
            }
            /// E8: a removed block with an outro leaves: its nodes stay until `on_left`.
            pub fn leave(i: u32) void {
                SINK.leave(handleOf(i), Core.firstNode(i), Core.lastNode(i), blk(i).base);
            }
            /// E8: leaving block `i` was mounted again; its outros reverse.
            pub fn revive(i: u32) void {
                SINK.revive(handleOf(i), Core.firstNode(i), Core.lastNode(i), blk(i).base);
            }
            /// E8e: an each with `animate` is about to insert, remove or move items.
            pub fn flip(anchor: u32) void {
                SINK.flip(anchor);
            }
            /// E8: each block of a leaving subtree, as it freezes (still live): the scheduler
            /// cancels its tasks now, as for a block freed by the refresh (R6, R7, R9).
            pub fn onLeave(i: u32) void {
                if (on_free) |f| f(handleOf(i));
            }

            /// The scheduler first (its tasks are canceled, R6/R7; R9 keeps the env), while
            /// the block and its parents are intact. A frozen block (not live) had its call
            /// at `onLeave`.
            pub fn onFree(i: u32) void {
                if (!blk(i).live) return;
                if (on_free) |f| f(handleOf(i));
            }
            pub fn onWriteFrom(_: u64) void {}
            /// WN6: the LAZY record of a lazy each (the places the engine mounts, its length);
            /// the host's walk sizes the rest of the list from it (`cull.zig`). Having this hook
            /// is what makes the engine know op LAZY.
            pub fn lazy(r: *const Core.LazyOp) void {
                SINK.lazy(r.*);
            }
            /// The dev warning (WG): the text for an `{#each}` that is not lazy and mounted 1000 rows or more. `boink dev`
            /// asks for it with `devBigEach` (the host's poll); the same text as the web host.
            pub fn bigEachLate(text: []const u8) void {
                std.debug.print("[host] {s}\n", .{text});
            }
            /// The start of an await's task (docs/BOINK_TASK_WRITES.md 4.3, AW2): while it
            /// runs, `ACT` is the pending block `bh` (index NONE), so `Host.start!` makes that
            /// block the task's owner (a freed block cancels it, R6); the engine sets
            /// `ACT_DEPS` (`actWrites`) to the empty set around it.
            pub fn startAwait(bh: u64, f: abi.RocErasedCallable, arg: *abi.__AnonStruct_67bc5834d04a4014) void {
                const before = ACT;
                ACT = .{ .block = bh, .sub = false, .index = NONE, .event = "await" };
                defer ACT = before;
                roc.callErased(f, @ptrCast(&Core.MODEL), arg);
            }
            /// The timer of a delayed await (RT14, `{#await}` `delay={ms}`): the scheduler
            /// calls `delayFire(bh)` after `ms` (`delay_timer`, tasks.zig).
            pub fn delayTimer(bh: u64, ms: u32) void {
                if (delay_timer) |f| f(bh, ms);
            }
            pub fn gateReady() bool {
                return GATE_OK;
            }
            pub fn increfBefore() void {
                abi.increfBox(BEFORE orelse trap("engine: a gate without the model before the write"), 1);
            }
            pub fn beforeModel() abi.RocBox {
                return BEFORE;
            }
            pub fn actStart(_: u64, _: u8) void {}
            pub fn actEnd(_: void) void {
                ACT = null;
            }
            pub fn refreshed() void {}
            pub fn checked() void {
                GATE_OK = false;
                flushReport();
            }
        };

        /// Every lowered template (the root and each switch branch), dropped at the end.
        var LOWERED: std.ArrayList(RocTemplate) = .empty;
        /// The root op list of the last dev swap (`devSwap`), whose functions the new ops borrow.
        var DEV_VIEW: ?RocTemplate = null;
        /// `Core.devDeinit` once a swap ran, for `deinit`: a call through it is no reference to
        /// the dev code, which only `roc_dev` reaches.
        var DEV_DEINIT: ?*const fn () void = null;

        /// Dev mode level 2 (host `dev.zig`): new markup from `boink dev` (the bytes of
        /// zig/boink/src/markup.zig `encode`): a new root op list of this build from `roc_view`,
        /// the specs compiled with its functions, the root mounted again with the model. True
        /// when it swapped; false: no change.
        pub fn devSwap(s: []const u8) bool {
            Core.DBG_EVENT = "dev swap";
            DEV_DEINIT = &Core.devDeinit;
            const view = abi.roc_view();
            if (!Core.devSwap(s, view)) {
                view.decref(&roc.host);
                return false;
            }
            DEV_VIEW = view;
            flushReport();
            return true;
        }

        // -------------------------------------------------------------------
        // Entry points
        // -------------------------------------------------------------------

        /// `roc_init` with the flags, compile the view, mount the root block before
        /// the end of the sink's root.
        pub fn start(sink: *Sink, flags: []const u8) void {
            SINK = sink;
            sink.on_left = &leftBlock;
            compile.misplaced = &misplaced;
            compile.refused = &refused;
            Core.DBG_EVENT = "init";
            // DV3: the history before `init!` (its `Router.start!` is a command of the port).
            navhost.start(flags);
            // A dev build: the model kept over a rebuild in place of `init!`'s (host `dev.zig`).
            Core.MODEL = devmod.kept(abi.roc_init(roc.str(flags)));
            const root = Core.addTemplates(abi.roc_view());
            Core.EPOCH = 1;
            Core.STAT_CALLS = 0;
            _ = Core.mountBlock(root, NONE, .root, "", 0, NONE);
            flushReport();
            deliverNav();
        }

        /// E8: the outro of leaving block `bh` ended (the sink's player): its nodes go and
        /// it is freed. A block that revived or went with a block around it: no op.
        fn leftBlock(bh: u64) void {
            _ = Core.left(bh);
            flushReport();
        }

        /// Run handler `hi` of block handle `bh` with event data `ev`. False when the
        /// block is gone (the event is dropped).
        pub fn dispatch(bh: u64, hi: u32, ev: []const u8) bool {
            return outerAct(bh, hi, ev, false);
        }

        /// Run subscription `si` of block handle `bh` (a task node's starter, a timer, a key).
        pub fn fire(bh: u64, si: u32, ev: []const u8) bool {
            return outerAct(bh, si, ev, true);
        }

        /// The acts that run now (an act inside an act: the router's events after the outer one).
        var ACT_DEPTH: u32 = 0;

        fn outerAct(bh: u64, n: u32, ev: []const u8, sub: bool) bool {
            ACT_DEPTH += 1;
            const ok = runAct(bh, n, ev, sub);
            ACT_DEPTH -= 1;
            if (ACT_DEPTH == 0) deliverNav();
            return ok;
        }

        /// DV3 (`nav.zig`): the events of the router's history go to each mounted
        /// `<boink:port name="boink.nav">`, in mount order, after the outermost act that sent the
        /// command (never inside its handler), until none is left. `STAT_CALLS` is the sum of
        /// the act's calls and the events' calls.
        fn deliverNav() void {
            var calls = Core.STAT_CALLS;
            var any = false;
            var rounds: u32 = 0;
            while (navhost.next()) |e| : (rounds += 1) {
                defer navhost.free(e.ev, e.subs);
                if (rounds == 10_000) trap("engine: router events do not end (a port handler that navigates at each event)");
                for (e.subs) |s| {
                    ACT_DEPTH += 1;
                    defer ACT_DEPTH -= 1;
                    if (runAct(s.block, s.index, e.ev, true)) {
                        calls += Core.STAT_CALLS;
                        any = true;
                    }
                }
            }
            if (any) Core.STAT_CALLS = calls;
            navhost.afterTurn();
        }

        /// DV3: the host's own Back and Forward (`n` entries along the history: the gestures,
        /// the spec steps `back` and `forward`). True when the history moved (the app gets a `pop`).
        pub fn navGo(n: i64) bool {
            Core.STAT_CALLS = 0;
            const moved = navhost.core.go(n);
            deliverNav();
            return moved;
        }

        /// DV3: the host's own push (the spec step `navigate`: a link opened while the app runs).
        pub fn navPush(url: []const u8) void {
            Core.STAT_CALLS = 0;
            navhost.core.hostPush(url);
            deliverNav();
        }

        fn runAct(bh: u64, n: u32, ev_bytes: []const u8, sub: bool) bool {
            const i = liveBlock(bh) orelse return false;
            const before = ACT;
            ACT = .{ .block = bh, .sub = sub, .index = n, .event = if (sub) strOf(Core.tmpl(blk(i).tmpl).subs[n].arg) else Core.tmpl(blk(i).tmpl).handlers[n].name };
            defer ACT = before;
            const t = Core.tmpl(blk(i).tmpl);
            if (n >= (if (sub) t.subs.len else t.handlers.len)) trap("engine: no such handler");
            const mode: u8 = if (sub) 0 else t.handlers[n].mode;
            const full = mode & (compile.MODE_QUIET | compile.MODE_SHAPE) == 0;
            GATE_OK = keepBefore(full) and full and Core.HAS_GATE;
            defer dropBefore();
            // Writes the env and origin, runs the acts (`ACT` is cleared after them), refreshes.
            Core.runActs(i, n, roc.str(ev_bytes), sub);
            return true;
        }

        // -------------------------------------------------------------------
        // The scheduler's API (phase 10, DESIGN.md 6.5): task writes, the model and
        // the env of a block, anchors, the handler or starter that runs now, and the
        // block-free callback.
        // -------------------------------------------------------------------

        /// The handler or subscription (a task node's starter) whose acts run now:
        /// `Host.start!` gives the task that owner (5.1). `event` is the handler's
        /// event, or the subscription's argument ("name key" of a task node).
        pub const Act = struct { block: u64, sub: bool, index: u32, event: []const u8 };
        pub var ACT: ?Act = null;

        /// Called with the handle of each block about to be freed (children first
        /// within a removal is not promised; the block's parents are still intact).
        pub var on_free: ?*const fn (bh: u64) void = null;
        /// The scheduler's timer for a delayed await (RT14): it calls `delayFire` when due.
        pub var delay_timer: ?*const fn (bh: u64, ms: u32) void = null;

        /// The timer of a delayed await's pending block `bh` is due (RT14): the pending part
        /// shows, or its minimum ends. True when the tree changed.
        pub fn delayFire(bh: u64) bool {
            Core.DBG_EVENT = "delay";
            const ok = Core.delayFire(bh);
            flushReport();
            return ok;
        }

        /// Keep the model as it was before each write while this is set (R9: the
        /// scheduler snapshots the part of a freed anchor from it). It costs the
        /// in-place update, so the scheduler sets it only while a task reads
        /// through an item block.
        pub var KEEP_BEFORE: bool = false;
        var BEFORE: abi.RocBox = null;
        /// Set by a write path when BEFORE is the model from just before this write.
        var GATE_OK: bool = false;

        /// Keep the model before a write, for R9 (`KEEP_BEFORE`) or for the gates of a
        /// full write (`gate`). True when BEFORE is now the model from just before this write.
        fn keepBefore(gate: bool) bool {
            if (BEFORE != null) return false;
            if (!KEEP_BEFORE and !(gate and Core.HAS_GATE)) return false;
            abi.increfBox(Core.MODEL, 1);
            BEFORE = Core.MODEL;
            return true;
        }

        fn dropBefore() void {
            const b = BEFORE orelse return;
            BEFORE = null;
            abi.roc_drop_model(b);
        }

        /// The model before the running write (when kept), else the model now. Borrowed.
        pub fn beforeModel() abi.RocBox {
            return BEFORE orelse Core.MODEL;
        }

        /// The model now, with one more reference for the caller.
        pub fn modelRef() abi.RocBox {
            abi.increfBox(Core.MODEL, 1);
            return Core.MODEL;
        }

        /// The env of live block `bh` (item indexes, root first) into `out`.
        pub fn envOf(bh: u64, out: *std.ArrayList(u64)) bool {
            const i = liveBlock(bh) orelse return false;
            out.clearRetainingCapacity();
            var at = i;
            while (at != NONE) : (at = blk(at).parent) {
                if (blk(at).kind == .item) out.append(gpa, blk(at).index) catch oom();
            }
            std.mem.reverse(u64, out.items);
            return true;
        }

        /// The anchor of live block `bh` (5.1): its nearest `each` item block at or
        /// above it, or the root block.
        pub fn taskAnchor(bh: u64) ?u64 {
            var at = liveBlock(bh) orelse return null;
            while (blk(at).kind != .item and blk(at).parent != NONE) at = blk(at).parent;
            return handleOf(at);
        }

        /// The kind of live block `bh`.
        pub fn kindOf(bh: u64) ?Kind {
            const i = liveBlock(bh) orelse return null;
            return blk(i).kind;
        }

        /// An edit report of the running handler (`Host.edit!`; WRITES W5, 3.4): `op`
        /// (`append`, `remove`, ...) and its numbers split by a space, or `arm <mask>` (V1),
        /// kept for the refresh after the handler's acts. Outside a handler it changes
        /// nothing. The strings are borrowed.
        pub fn addEdit(op: []const u8, nums: []const u8) void {
            Core.addEdit(op, nums);
        }

        /// The write set (paths) that a task or write started now keeps (WRITES W2, 3.5):
        /// in a handler's acts its label scope (`Handler.reply`), in a subscription's its
        /// own set; ALL outside an act. The scheduler keeps it with the task.
        pub fn actWrites() u64 {
            return Core.ACT_DEPS;
        }

        /// The write set of one write through writer tag `tag` (the bits from 8 up of the
        /// `Host.write!` mode; 0: no writer) of a task that keeps `writes` (`actWrites`):
        /// its writer's set when `writes` is a writer list, else `writes` (X2b).
        pub fn writerSet(writes: u64, tag: u32) u64 {
            return Core.Compiler.writerSet(writes, tag);
        }

        /// The read bits that write set `writes` (paths) wakes, for the refresh after a
        /// task write, made now: a read path that a branch brought in the meantime is woken too.
        fn writeDeps(writes: u64) void {
            Core.DEPS = Core.Compiler.writeMask(writes);
        }

        /// Apply a task's write now: call `f` (borrowed, `{ model, env } -> model`)
        /// with the model and the env of block `bh`, keep the result as the model,
        /// then refresh from the root with the block's scope path as the origin, as
        /// after a handler (R3); `writes` is the task's write set (`actWrites`). False
        /// (and nothing written) when the block is gone.
        pub fn taskWrite(bh: u64, f: Callable, writes: u64) bool {
            const i = liveBlock(bh) orelse return false;
            var env: std.ArrayList(u64) = .empty;
            defer env.deinit(gpa);
            _ = envOf(bh, &env);
            GATE_OK = keepBefore(true) and Core.HAS_GATE;
            defer dropBefore();
            const WriteArg = abi.__AnonStruct_64f74e7884c6c089;
            comptime {
                if (@FieldType(WriteArg, "env") != EnvList or @FieldType(WriteArg, "model") != abi.RocBox) @compileError("write arg layout");
            }
            var arg = WriteArg{ .env = if (env.items.len == 0) EnvList.empty() else EnvList.fromSlice(env.items, &roc.host), .model = Core.MODEL };
            var out: abi.RocBox = null;
            roc.callErased(f, @ptrCast(&out), &arg);
            Core.MODEL = out;
            Core.DBG_EVENT = "task write";
            Core.writeFrom(i);
            writeDeps(writes);
            refreshAll(.full);
            return true;
        }

        /// A task's write in two halves (phase 11, R14): `taskWriteCompute` runs
        /// the write function on the task's fiber, so a `crash` or a stack overflow
        /// in it abandons the task, not the app. The function gets the model with
        /// one more reference, so it never updates it in place and the engine's
        /// model stays whole if it crashes (the cost of R14 for task writes: Roc
        /// copies the path to the change). Null (nothing called) when the block is
        /// gone. Then, on the main stack with nothing run in between,
        /// `taskWriteCommit` makes the result the model and refreshes.
        pub fn taskWriteCompute(bh: u64, f: Callable) ?abi.RocBox {
            _ = liveBlock(bh) orelse return null;
            var env: std.ArrayList(u64) = .empty;
            defer env.deinit(gpa);
            _ = envOf(bh, &env);
            const WriteArg = abi.__AnonStruct_64f74e7884c6c089;
            var arg = WriteArg{ .env = if (env.items.len == 0) EnvList.empty() else EnvList.fromSlice(env.items, &roc.host), .model = Core.MODEL };
            abi.increfBox(Core.MODEL, 1);
            var out: abi.RocBox = null;
            // Roc code, not host code: a guard hit in it abandons the task.
            const h = roc.guard.saveHost();
            roc.callErased(f, @ptrCast(&out), &arg);
            roc.guard.restoreHost(h);
            return out;
        }

        /// The second half (main stack): `out` (owned) becomes the model; the old
        /// one is kept for R9 while `KEEP_BEFORE`, else dropped; refresh as after a
        /// handler, with write set `writes`. When the block went in between (it cannot), `out` is dropped.
        pub fn taskWriteCommit(bh: u64, out: abi.RocBox, writes: u64) bool {
            const i = liveBlock(bh) orelse {
                abi.roc_drop_model(out);
                return false;
            };
            const old = Core.MODEL;
            if ((KEEP_BEFORE or Core.HAS_GATE) and BEFORE == null) {
                BEFORE = old;
                GATE_OK = Core.HAS_GATE;
            } else abi.roc_drop_model(old);
            defer dropBefore();
            Core.MODEL = out;
            Core.DBG_EVENT = "task write";
            Core.writeFrom(i);
            writeDeps(writes);
            refreshAll(.full);
            return true;
        }

        /// Bumped by every refresh (a write of the model by a handler or a task).
        pub fn epoch() u64 {
            return Core.EPOCH;
        }

        /// The static render of the current model for the render law (`View.render_in` in
        /// law mode), with each settled await part replaced by the render of its op 0
        /// (`Core.lawPage`) and the rows of each lazy each cut to the places the engine mounts
        /// (`View.ranged`). The caller frees it with `gpa`.
        pub fn render() []u8 {
            abi.increfBox(Core.MODEL, 1);
            const s = abi.roc_render(Core.MODEL);
            defer s.decref(&roc.host);
            var page: std.ArrayList(u8) = .empty;
            Core.lawPage(s.asSlice(), &page);
            var rows: std.ArrayList([3]u64) = .empty;
            defer rows.deinit(gpa);
            if (Core.BLOCKS.items.len > 0 and blk(0).live) lazyRows(0, &rows);
            return ranged(&page, rows.items);
        }

        /// The places of each lazy each under live block `i` in document order (`View.Rows`:
        /// start, end, pinned place + 1 or 0). A lazy each comes before the lazy eaches in its rows.
        fn lazyRows(i: u32, out: *std.ArrayList([3]u64)) void {
            for (blk(i).slots, Core.tmpl(blk(i).tmpl).slots) |*st, *sl| {
                if (sl.kind == compile.SLOT_LAZY) {
                    if (st.lazy) |lz| out.append(gpa, .{ lz.at, lz.to, if (lz.pin == NONE) 0 else @as(u64, lz.pin) + 1 }) catch oom();
                }
                for (st.kids.items) |kid| lazyRows(kid, out);
            }
        }

        /// `View.ranged` (packages/core/View.roc): a page in law mode has each lazy each between
        /// the bytes 0x16 and 0x18 and each of its rows after a byte 0x17; keep the rows at the
        /// places of the next range (one range for each lazy each, in document order; a lazy each
        /// in a row that is cut has none) and drop the marks. Consumes `page`.
        fn ranged(page: *std.ArrayList(u8), rows: []const [3]u64) []u8 {
            defer page.deinit(gpa);
            if (std.mem.indexOfScalar(u8, page.items, 0x16) == null) return page.toOwnedSlice(gpa) catch oom();
            const Frame = struct { r: [3]u64, at: u64, keep: bool };
            var open: std.ArrayList(Frame) = .empty;
            defer open.deinit(gpa);
            var out: std.ArrayList(u8) = .empty;
            var k: usize = 0;
            for (page.items) |b| {
                if (b == 0x16) {
                    var all = true;
                    for (open.items) |f| all = all and f.keep;
                    var r: [3]u64 = .{ 0, 0, 0 };
                    if (all) {
                        if (k < rows.len) r = rows[k];
                        k += 1;
                    }
                    open.append(gpa, .{ .r = r, .at = 0, .keep = false }) catch oom();
                } else if (b == 0x17) {
                    if (open.items.len > 0) {
                        const f = &open.items[open.items.len - 1];
                        f.keep = (f.at >= f.r[0] and f.at < f.r[1]) or f.at + 1 == f.r[2];
                        f.at += 1;
                    }
                } else if (b == 0x18) {
                    if (open.items.len > 0) _ = open.pop();
                } else {
                    var all = true;
                    for (open.items) |f| all = all and f.keep;
                    if (all) out.append(gpa, b) catch oom();
                }
            }
            return out.toOwnedSlice(gpa) catch oom();
        }

        // -------------------------------------------------------------------
        // Lazy eaches (WN6; docs/dvui/TEMPLATES.md): the host's range, pin and find.
        // -------------------------------------------------------------------

        /// The host's range of lazy slot `si` of block handle `bh`: places `[start, end)`, `view`
        /// the place of the first row in view. A window move: no Roc update, no model write.
        pub fn lazyRange(bh: u64, si: u32, from: u32, to: u32, view: u32) void {
            Core.DBG_EVENT = "lazy range";
            Core.lazyRange(bh, si, from, to, view);
            flushReport();
        }

        /// The row of lazy slot `si` of block `bh` that holds the focus (`row` a block handle in
        /// it, or NONE): it stays mounted out of the places. A handle is 64 bits (BL1).
        pub fn lazyPin(bh: u64, si: u32, row: u64) void {
            Core.DBG_EVENT = "lazy pin";
            Core.lazyPin(bh, si, row);
            flushReport();
        }

        /// The place of the row with key `key` in lazy slot `si` of block `bh`, or null.
        pub fn lazyFind(bh: u64, si: u32, key: []const u8) ?u32 {
            return Core.lazyFind(bh, si, key);
        }

        /// The end of an await's task (`Host.settle!`, on the main stack): the table of the
        /// settled part, in a box this takes, for the await whose pending part is block
        /// handle `bh` (docs/BOINK_TASK_WRITES.md 4.3). The part replaces the pending part;
        /// false (the table dropped; the check reports it) when `bh` is not a live pending
        /// block. `drop`: the task was canceled, so the table is only dropped (R6).
        pub fn settle(bh: u64, table: *RocTemplate, drop: bool) bool {
            const t = table.*;
            if (!abi.isUniqueBox(table)) t.incref(1);
            abi.decrefBoxWith(table, @alignOf(RocTemplate), true, null, &roc.host);
            if (drop) {
                t.decref(&roc.host);
                return false;
            }
            Core.DBG_EVENT = "settle";
            const ok = Core.settle(bh, t);
            flushReport();
            return ok;
        }

        /// Live blocks.
        pub fn liveBlocks() u32 {
            return Core.LIVE;
        }

        /// Unmount everything and drop every Roc value the engine holds: the model,
        /// the env list and the lowered templates. Afterwards no Roc allocation of the
        /// engine is live, and `start` may follow.
        pub fn deinit() void {
            if (Core.BLOCKS.items.len > 0 and blk(0).live) Core.removeBlock(0);
            abi.roc_drop_model(Core.MODEL);
            Core.MODEL = null;
            if (Core.ENV_LIST.elements_ptr != null) Core.ENV_LIST.decref(&roc.host);
            Core.ENV_LIST = EnvList.empty();
            Core.ENV_OK = false;
            // The engine may have freed some templates (E8): it frees the rest.
            Core.freeAllTemplates();
            // After a swap: its op list, its strings and its view.
            if (DEV_DEINIT) |f| f();
            DEV_DEINIT = null;
            for (LOWERED.items) |t| t.decref(&roc.host);
            LOWERED.deinit(gpa);
            Core.BLOCKS.deinit(gpa);
            Core.FREE_BLOCKS.deinit(gpa);
            Core.ENV.deinit(gpa);
            Core.STEPS.deinit(gpa);
            Core.STEP_BYTES.deinit(gpa);
            Core.SEL_OLD.deinit(gpa);
            Core.REPORT.deinit(gpa);
            Core.freeCounters();
            PRINTED.deinit(gpa);
            PRINTED = .empty;
            // Empty again (a deinit leaves them undefined), so a start can follow: the spec
            // step `reload` (ST1b) starts the engine again in the same process.
            LOWERED = .empty;
            Core.BLOCKS = .empty;
            Core.FREE_BLOCKS = .empty;
            Core.ENV = .empty;
            Core.STEPS = .empty;
            Core.STEP_BYTES = .empty;
            Core.SEL_OLD = .empty;
            Core.REPORT = .empty;
            navhost.deinit();
        }

        // -------------------------------------------------------------------
        // Reports of the debug check (the shared engine's; it writes nothing to the
        // sink), and misplaced item actions.
        // -------------------------------------------------------------------

        /// Set by a host whose driver never takes the report (a run without
        /// `--boink-check`): each new report line goes to standard error instead, the
        /// first time it is seen, at most `PRINT_MAX` lines. The checks run in every
        /// build (`CHECK`), so a release run is loud about broken promises too: a wrong
        /// `.keeps_items()` hint, duplicate keys, a misplaced item action.
        pub var print_reports: bool = false;
        const PRINT_MAX = 20;
        var PRINTED: std.ArrayList(u64) = .empty;

        fn flushReport() void {
            const REPORT = &Core.REPORT;
            if (!print_reports or REPORT.items.len == 0) return;
            defer REPORT.clearRetainingCapacity();
            var it = std.mem.splitScalar(u8, REPORT.items, '\n');
            while (it.next()) |line| {
                if (line.len == 0) continue;
                if (PRINTED.items.len > PRINT_MAX) return;
                const h = std.hash.Wyhash.hash(0, line);
                if (std.mem.indexOfScalar(u64, PRINTED.items, h) != null) continue;
                if (PRINTED.items.len == PRINT_MAX) {
                    std.debug.print("[host] check: more reports are not shown (run with --boink-check)\n", .{});
                } else if (PRINTED.items.len < PRINT_MAX) {
                    std.debug.print("[host] {s}\n", .{line});
                }
                PRINTED.append(gpa, h) catch oom();
            }
        }

        /// The broken promises reported since the last call (valid until the next refresh).
        pub fn takeReport(out: *std.ArrayList(u8)) void {
            out.appendSlice(gpa, Core.REPORT.items) catch oom();
            Core.REPORT.clearRetainingCapacity();
        }

        /// A name or declaration that the compiler leaves out (compile.zig `tell`: D8, D15): a
        /// report line in the check, as the web check host prints it.
        fn refused(what: []const u8, name: []const u8, value: []const u8) void {
            if (!Core.CHECK) return;
            Core.say("refused ");
            Core.say(what);
            Core.say(" `");
            Core.say(name[0..@min(name.len, 60)]);
            Core.say("` (docs/RECIPES.md, \"XSS\")");
            if (value.len > 0) {
                Core.say(": ");
                Core.say(value[0..@min(value.len, 60)]);
            }
            Core.say("\n");
        }

        /// An item action outside its list (`compile.MISPLACED`): a report line, at
        /// startup (or when a switch branch first shows), in every build.
        fn misplaced(event: []const u8, what: []const u8) void {
            if (!Core.CHECK) return;
            Core.say(what);
            Core.say(" (event ");
            Core.sayQ(event);
            Core.say(") is not in an each item (on_select: an each_sel item), so it does nothing\n");
        }
    };
}
