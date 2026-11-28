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
//!   field d. The engine calls `H.on` once per handler per mounted block: the adapter
//!   writes nothing for it (it only fills in the CLONE's block handle).
//! - C2: TEMPLATE also carries its slots (SLOT: anchor, kind, child template, list
//!   flag), so a list row is the CLONE of a list's child template, with the handle
//!   range base .. base + n protos - 1 (ops.zig).
//! - Effects stage 1 (platforms/macos/Host.roc): timers and failed replies. A timer is a
//!   TIMER record (id, ms) in the op buffer; the host calls `timer(id, time)` when it is
//!   due. A new timer with the same key replaces the old one (TIMER_CANCEL of its id).
//!   A failed reply (HTTP, digest, URL until T17) runs at the end of the entry that made
//!   it, with status 0.
//!
//! Engine options: sets on (the labels of `.boink` output), gates off (as the web since
//! C3), the debug check a runtime flag, no style groups (each style hole is its own
//! attribute), the animation hooks (T18a: INTRO, LEAVE, REVIVE and FLIP records, and
//! `left`), and a mount does not write a false boolean
//! hole (a node starts with every boolean false: one write fewer per row, C1).
const std = @import("std");
const shared = @import("boink_engine");
const ops = @import("ops.zig");
pub const compile = shared.compile;

pub const NONE = compile.NONE;

/// Effect records in the op buffer (after the view ops; `boink_engine.h`).
///   TIMER        a=timer id, b=ms low 32 bits, c=ms high 32 bits: call
///                `boink_engine_timer(id, time)` after that delay
///   TIMER_CANCEL a=timer id: the timer will not be called (canceled, or replaced by key)
pub const TIMER: u32 = 32;
pub const TIMER_CANCEL: u32 = 33;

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
            return BUF.push(gpa, code, n, s1, s2) catch oom();
        }

        // -------------------------------------------------------------------
        // C5: the block handle of a CLONE. The engine's `H.clone` has no block index,
        // so the CLONE is written with d = NONE and filled in by the first hook that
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
                    BUF.ops.items[PENDING.items[k].op].d = E.handleOf(i);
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
                if (by_base.get(b.base)) |op| BUF.ops.items[op].d = E.handleOf(@intCast(i));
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
            pub const gates = false;
            pub const sets = true;
            pub const debug = true;
            pub const check_default = false;
            pub const style_groups = false;
            pub const mount_writes_false = false;
            pub const empty_str = R.empty_str;
            pub const hint_shape = "a .keeps_items() hint";
            pub const hint_gate = "each or focus";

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
                    _ = emit(ops.PROTO, .{ @intFromEnum(p.kind), p.parent, p.attr_len, 0 }, bstr(R.slice(p.name)), bstr(R.slice(p.arg)));
                    for (t.attrs[p.attr_off..][0..p.attr_len], 0..) |a, k| {
                        _ = emit(ops.ATTRDEF, .{ a.code, @intCast(k), 0, 0 }, bstr(R.slice(a.name)), bstr(if (a.code == compile.STATIC) R.slice(a.value) else ""));
                    }
                }
                for (t.handlers, 0..) |hd, k| _ = emit(ops.HANDLER, .{ hd.ref, @intCast(k), hd.mode, 0 }, bstr(hd.name), .{});
                for (t.slots) |sl| _ = emit(ops.SLOT, .{ sl.ref, sl.kind, sl.child, @intFromBool(isList(sl.kind)) }, .{}, .{});
            }
            pub fn clone(ti: u32, base: u32, before: u32) void {
                const k = emit(ops.CLONE, .{ ti, base, before, NONE }, .{}, .{});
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
                _ = emit(ops.SUB, .{ E.blk(i).base + sb.ref, E.handleOf(i), k, 0 }, bstr(R.slice(sb.kind)), bstr(R.slice(sb.arg)));
            }
            pub fn unsub(i: u32, k: u32) void {
                _ = emit(ops.UNSUB, .{ 0, E.handleOf(i), k, 0 }, .{}, .{});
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
            }
            pub fn onWriteFrom(_: u32) void {}

            // Animation (T18a, docs/ANIMATION_DESIGN.md 4.6; the DVUI adapter's hooks).
            /// A block mounted by a refresh with an intro.
            pub fn intro(i: u32) void {
                _ = emit(ops.INTRO, .{ E.firstNode(i), E.lastNode(i), 0, E.blk(i).base }, .{}, .{});
            }
            /// A removed block with an outro leaves: no REMOVE until `left`.
            pub fn leave(i: u32) void {
                _ = emit(ops.LEAVE, .{ E.handleOf(i), E.firstNode(i), E.lastNode(i), E.blk(i).base }, .{}, .{});
            }
            /// A leaving block was mounted again.
            pub fn revive(i: u32) void {
                _ = emit(ops.REVIVE, .{ E.firstNode(i), E.lastNode(i), E.handleOf(i), E.blk(i).base }, .{}, .{});
            }
            /// A keyed each with `animate` is about to insert, remove or move items.
            pub fn flip(anchor: u32) void {
                _ = emit(ops.FLIP, .{ anchor, 0, 0, 0 }, .{}, .{});
            }
            /// Each block of a leaving subtree, as it freezes. It is not live any more, so
            /// `resolveAll` would skip it: its CLONE gets its handle now. (The DVUI adapter
            /// cancels the block's tasks here; macOS has none until M9.)
            pub fn onLeave(i: u32) void {
                if (PENDING.items.len > 0) resolve(i);
            }

            pub fn gateReady() bool {
                return false;
            }
            pub fn increfBefore() void {}
            pub fn beforeModel() R.Model {
                return R.no_model;
            }
            pub fn actStart(_: u32, _: u8) void {}
            pub fn actEnd(_: void) void {}
            pub fn refreshed() void {}
            pub fn checked() void {}
        };

        pub const E = shared.Engine(H);

        fn isList(kind: u8) bool {
            return kind == compile.SLOT_EACH or kind == compile.SLOT_EACH_SEL or kind == compile.SLOT_EACH_DEPS;
        }

        /// Every lowered template (the root and each switch branch), dropped at `deinit`.
        var LOWERED: std.ArrayList(R.RocTemplate) = .empty;

        // -------------------------------------------------------------------
        // Entries. Each one runs on the main thread, is not reentrant, and leaves
        // its ops in BUF.
        // -------------------------------------------------------------------

        var IN_ENGINE = false;
        var STARTED = false;

        fn enter(comptime what: []const u8) void {
            if (IN_ENGINE) R.fatal("engine: " ++ what ++ " called while the engine runs (not reentrant)");
            IN_ENGINE = true;
        }

        /// The end of an entry: the failed replies it made run now (they may make more),
        /// then every CLONE gets its block handle.
        fn finish() void {
            var rounds: u32 = 0;
            while (FAILS.items.len > 0) : (rounds += 1) {
                if (rounds == 10_000) R.fatal("engine: failed replies do not end (a reply that makes a failed effect each time)");
                const i = FAILS.orderedRemove(0);
                _ = runReply(i, 0);
            }
            resolveAll();
            IN_ENGINE = false;
        }

        /// `roc_init` with the flags, `roc_view`, compile, mount the root block. `check`:
        /// the debug check of the conventions (its reports: `report`).
        pub fn start(flags: []const u8, check: bool) void {
            enter("boink_engine_start");
            defer finish();
            if (STARTED) R.fatal("engine: boink_engine_start twice");
            STARTED = true;
            E.CHECK = check;
            E.DBG_EVENT = "init";
            E.MODEL = R.init(flags);
            const root = E.addTemplates(R.view());
            E.EPOCH = 1;
            E.STAT_CALLS = 0;
            _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
        }

        /// Run handler `hi` of block handle `bh` with event data `ev`. False when the
        /// block is gone (the event is dropped).
        pub fn dispatch(bh: u32, hi: u32, ev: []const u8) bool {
            enter("boink_engine_dispatch");
            defer finish();
            return runAct(bh, hi, ev, false);
        }

        /// Run subscription `si` of block handle `bh` (a SUB record's block and index).
        pub fn fire(bh: u32, si: u32, ev: []const u8) bool {
            enter("boink_engine_fire");
            defer finish();
            return runAct(bh, si, ev, true);
        }

        fn runAct(bh: u32, n: u32, ev: []const u8, sub: bool) bool {
            const i = E.liveBlock(bh) orelse return false;
            const t = E.tmpl(E.blk(i).tmpl);
            if (n >= (if (sub) t.subs.len else t.handlers.len)) R.fatal("engine: no such handler");
            E.runActs(i, n, R.rocStr(ev), sub);
            return true;
        }

        /// The outro of leaving block `bh` (a LEAVE record) ended: its nodes go (a REMOVE
        /// record) and it is freed. False, with no record, for any other handle: a live
        /// block, a block under a leaving one, a block that revived, or one freed with a
        /// block around it.
        pub fn left(bh: u32) bool {
            enter("boink_engine_left");
            defer finish();
            return E.left(bh);
        }

        /// Timer `id` (a TIMER record) is due: its reply runs with `time` (ms since the
        /// Unix epoch). False when it was canceled or its block is gone.
        pub fn timer(id: u32, time: i64) bool {
            enter("boink_engine_timer");
            defer finish();
            const i = entry(id) orelse return false;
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

        const Kind = enum(u8) { timer, fail };
        /// `gen` counts the uses of a table entry: a reply id is `index | gen << ID_BITS`,
        /// so the id of a canceled or replaced timer never names the entry's next reply.
        const Reply = struct { block: u32, f: R.Callable, kind: Kind, key: []u8 = &.{}, deps: u64, gen: u32 = 0, live: bool = true };
        const ID_BITS = 20;
        const ID_MASK: u32 = (1 << ID_BITS) - 1;
        const GEN_MASK: u32 = (1 << (32 - ID_BITS)) - 1;
        var REPLIES: std.ArrayList(Reply) = .empty;
        var FREE_REPLIES: std.ArrayList(u32) = .empty;
        var FAILS: std.ArrayList(u32) = .empty;
        /// Replies dropped because their block went.
        pub var STAT_DROPPED: u32 = 0;

        fn keep(r: Reply) u32 {
            var x = r;
            if (FREE_REPLIES.pop()) |i| {
                x.gen = (REPLIES.items[i].gen + 1) & GEN_MASK;
                REPLIES.items[i] = x;
                return i | (x.gen << ID_BITS);
            }
            if (REPLIES.items.len > ID_MASK) R.fatal("engine: too many replies");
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
            R.dropCallable(r.f);
        }

        /// `Host.timer!`: block, key ("": none), delay, reply (owned).
        pub fn hostTimer(block: u32, key: []const u8, ms: u64, f: R.Callable) void {
            if (key.len > 0) cancelKey(key);
            const id = keep(.{ .block = block, .f = f, .kind = .timer, .key = gpa.dupe(u8, key) catch oom(), .deps = E.ACT_DEPS });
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
        pub fn hostFail(block: u32, f: R.Callable) void {
            const id = keep(.{ .block = block, .f = f, .kind = .fail, .deps = E.ACT_DEPS });
            FAILS.append(gpa, id & ID_MASK) catch oom();
        }

        /// Call reply entry `i` and refresh, as the web host does (`applyReply`).
        fn runReply(i_reply: u32, time: i64) bool {
            const r = take(i_reply);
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
            return true;
        }

        // -------------------------------------------------------------------
        // Read entries and the end
        // -------------------------------------------------------------------

        pub fn live(bh: u32) bool {
            return E.liveBlock(bh) != null;
        }

        /// The static render of the model (`View.render`), owned by the caller.
        pub fn render() R.RocStr {
            enter("boink_engine_render");
            defer IN_ENGINE = false;
            R.increfModel(E.MODEL);
            return R.render(E.MODEL);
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

        /// Unmount everything (REMOVE records) and drop every Roc value the adapter holds.
        pub fn deinit() void {
            enter("boink_engine_deinit");
            defer IN_ENGINE = false;
            E.removeRoot();
            for (REPLIES.items, 0..) |r, i| if (r.live) drop(@intCast(i));
            REPLIES.deinit(gpa);
            FREE_REPLIES.deinit(gpa);
            FAILS.deinit(gpa);
            R.dropModel(E.MODEL);
            E.MODEL = R.no_model;
            if (E.ENV_LIST.elements_ptr != null) E.ENV_LIST.decref(R.roc_host);
            E.ENV_LIST = .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
            E.ENV_OK = false;
            E.freeAllTemplates();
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
            STARTED = false;
        }
    };
}
