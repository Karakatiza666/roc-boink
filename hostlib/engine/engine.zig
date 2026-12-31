//! The engine shared by the block host (platforms/web/host/host.zig, the web)
//! and the desktop engine (platforms/dvui/host/engine/engine.zig): rule 6.6 and 4.6
//! of docs/BOINK_SIGNALS.md, docs/gpu/DESIGN.md 6.10.
//!
//! Templates are compiled once (`compile.zig`). A block is one mounted template: node
//! handles, one cell for each hole, and the child blocks of its slots. Handles carry a
//! generation, so a late event or reply for a removed block is dropped. A handler
//! writes the model in place; then the engine calls the holes of the dirty scopes again
//! and writes only the cells that changed. Keyed reconcile with one LIS (`keyed.zig`),
//! handler modes (`up`, select, `shape`), the equality gates of `each_eq`/`focus_eq`
//! with the wide gate (docs/gpu/improve-A-model.md 1.4) and the debug check of the
//! conventions (unique keys, the select write, shape hints, gates).
//!
//! Everything a host differs in comes from the comptime parameter `H`, so a host pays
//! only for its own code (the web hosts' size must not grow):
//!
//! - Roc: `RocStr`, `Callable`, `EnvList`, `KeyList`, `BoolList`, `CallArg`, `PairArg`,
//!   `RocTemplate`, `Op`, `Model` (the model handle: `usize` on wasm32, a box natively),
//!   `no_model`, `no_ev`, `roc_host`, `gpa`; `box`, `increfModel`, `slice` (inline),
//!   `strOf` (for the compiler), `rocStr`, `dropStr`, `dropKeys`, `callErased`.
//! - Errors: `oom()`, `fail(msg)` (both noreturn).
//! - Options: `output` (compile.Output), `gates` (the gate engine; false compiles a gate
//!   as its child), `debug` (the debug check is compiled in), `check_default` (`CHECK`
//!   at start), `style_groups` (the style holes of an element are one `style` write),
//!   `mount_writes_false` (a mount writes a false boolean hole; a host without it may have
//!   `falseHole(node, hole)`, called instead of that write: the Blitz host learns that the
//!   element has the hole, whose model value is false), `empty_str` (`.tree`
//!   only: a stub string), `hint_shape`, `hint_gate` (the words of the broken-promise
//!   lines).
//! - Output, by block index `i` (a block's nodes are `blk(i).base + ref`; the host reads
//!   `blk`, `handleOf`, `firstNode`, `lastNode` itself, so the op stream keeps its order):
//!   `sendTemplate(ti, t)` once before the first clone, `clone(ti, base, before)`,
//!   `writeHole(node, hole, value, flag)`, `writeStyle(i, ref, buf)` (style groups only),
//!   `on(i, handler, k)`, `sub(i, sub, k)`, `unsub(i, k)`, `move(i, before)` and
//!   `remove(i)` (the node range `firstNode(i)`..`lastNode(i)`). `before` NONE is the end
//!   of the root.
//! - Animation (optional; docs/ANIMATION_DESIGN.md 4.2, 4.3): a host with `leave` has
//!   leaving blocks. `intro(i)`: block `i` was mounted by a refresh and plays its intro
//!   (the range `firstNode(i)`..`lastNode(i)`, after its whole mount). `leave(i)`: block
//!   `i` was removed, but it has an outro: it is frozen and its nodes stay until the host
//!   calls `left(handle)`. `onLeave(i)` (optional): each block of a leaving subtree, as it
//!   freezes. A host without `leave` (the macOS adapter until T18) removes every block at once.
//!   `revive(i)` (optional; 4.4, step A5): a refresh mounted leaving block `i` again (the
//!   same `show` part, `switch` branch and key, or `each` key). It is live again and its
//!   holes are up to date; the host reverses its outro to the enter phase from the current
//!   value. A host without `revive` mounts a new block, as before.
//!   `flip(anchor)` (optional; 4.5, step A8): a refresh of an `each` whose item template
//!   has the `ANIM_FLIP` mark is about to insert, remove or move items. It comes before the
//!   first such op of the each; `anchor` is the each's anchor node. The host records the
//!   places of the marked items before the anchor, and after the batch plays each moved
//!   item from its old place to its new one. A host without `flip` gets no such call.
//! - Hooks: `lowered(t)` (a lowered template, which the host may keep), `onFree(i)` (a
//!   block is about to be freed), `onWriteFrom(handle)` (the block of a write),
//!   `gateReady()` (the model before this write is kept), `increfBefore()` and
//!   `beforeModel()` (that model, for a gate call), `actStart(scope, mode)` and
//!   `actEnd(token)` around the acts of a handler, `refreshed()` after a refresh,
//!   `checked()` after its check. The write paths around `runActs` (keeping the model
//!   before a write, replies, task writes) are the host's.
//! - Await blocks (optional; docs/BOINK_TASK_WRITES.md 4.3, step AW2): `startAwait(bh, f,
//!   arg)` calls the start box `f` of an await (it gives the model back) with `arg`, whose
//!   `block` is the handle `bh` of the pending part: the host makes that block the owner of
//!   the task it starts, so freeing the block cancels the task. A host without it calls `f`
//!   as it is. The host hands a settled table to `settle`.
//!
//! Hooks that are empty or inline cost nothing; the web build of this file is the same
//! code, byte for byte in size, as the block host's engine before the extraction.
//!
//! The state is container-level: one engine per process.

const std = @import("std");
pub const compile = @import("compile.zig");
const style = @import("style.zig");
pub const keyed = @import("keyed.zig");

pub const NONE = compile.NONE;

pub fn Engine(comptime H: type) type {
    return struct {
        const gpa = H.gpa;
        const RocStr = H.RocStr;
        const Callable = H.Callable;
        const EnvList = H.EnvList;
        const KeyList = H.KeyList;
        const BoolList = H.BoolList;
        const CallArg = H.CallArg;
        const PairArg = H.PairArg;
        const RocTemplate = H.RocTemplate;
        const Model = H.Model;
        const DEBUG = H.debug;
        const GATES = H.gates;
        const slice = H.slice;

        const HOLE_TEXT = compile.HOLE_TEXT;
        const HOLE_BOOL = compile.HOLE_BOOL;
        const HOLE_STYLE = compile.HOLE_STYLE;
        const SLOT_EACH = compile.SLOT_EACH;
        const SLOT_SHOW = compile.SLOT_SHOW;
        const SLOT_SWITCH = compile.SLOT_SWITCH;
        const SLOT_EACH_SEL = compile.SLOT_EACH_SEL;
        const SLOT_EACH_DEPS = compile.SLOT_EACH_DEPS;
        const SLOT_GATE = compile.SLOT_GATE;
        const SLOT_AWAIT = compile.AWAIT;
        const SLOT_LAZY = compile.SLOT_LAZY;
        /// The lazy slot (WN, `View.EachBy` kind 3): a host with the hook `lazy` (the LAZY record) has
        /// it; any other host does not know op LAZY and carries none of its code.
        const LAZY = @hasDecl(H, "lazy");
        /// The delayed await (`delay={ms}`, RT14; `compile.DELAY_MARK`): a host with a timer
        /// (the hook `delayTimer`) has it. Every host has one, but not the engine's unit-test hosts.
        const DELAY = @hasDecl(H, "delayTimer");

        /// The read and write sets of a template (docs/TEMPLATES_DESIGN.md 5.11); a host without `sets` has none.
        const SETS = @hasDecl(H, "sets") and H.sets;
        /// Leaving blocks and intros (docs/ANIMATION_DESIGN.md 4.2, 4.3): a host with the hooks `intro` and `leave`.
        const ANIM = @hasDecl(H, "leave");
        const ANIM_IN = compile.ANIM_IN;
        const ANIM_OUT = compile.ANIM_OUT;
        const ANIM_GLOBAL = compile.ANIM_GLOBAL_IN | compile.ANIM_GLOBAL_OUT;
        /// Revival (docs/ANIMATION_DESIGN.md 4.4): a host with leaving blocks and the hook `revive`.
        const REVIVE = ANIM and @hasDecl(H, "revive");
        /// FLIP (docs/ANIMATION_DESIGN.md 4.5): a host with the hook `flip`.
        const FLIP = @hasDecl(H, "flip");
        pub const Compiler = compile.Compiler(H.Op, RocStr, Callable, H.strOf, .{ .output = H.output, .gates = GATES, .sets = SETS, .debug = DEBUG, .misplaced = @hasDecl(H, "misplaced_report"), .pointer = @hasDecl(H, "pointer_flags"), .lazy = LAZY });
        pub const Tmpl = Compiler.Template;
        pub const Hole = Compiler.Hole;
        pub const Slot = Compiler.Slot;

        // -------------------------------------------------------------------
        // Templates. A template's names point into its Roc op list, which stays as
        // long as the template: the root's for the whole run, a switch branch's until
        // the engine frees the branch (E8, `freeEntry`; `H.dropLowered`).
        // -------------------------------------------------------------------

        pub const TInfo = struct {
            /// Undefined when `freed`.
            t: *Tmpl,
            /// The engine freed this template (E8); its index waits in FREE_TMPLS.
            freed: bool = false,
            sent: bool = false,
            /// Node handle bases of freed blocks of this template, for reuse.
            free: std.ArrayList(u32) = .empty,
            /// Live blocks of this template.
            live: u32 = 0,
            /// The switch entry whose branch this template is, or NONE.
            entry: u32 = NONE,
        };

        pub var TMPLS: std.ArrayList(TInfo) = .empty;
        /// Indexes of freed templates, for the next compile.
        var FREE_TMPLS: std.ArrayList(u32) = .empty;
        /// Templates in use (not freed): the root's and the switch branches' (E8).
        pub var LIVE_TMPLS: u32 = 0;
        /// The templates the current compile made, when a switch branch compiles.
        var CREATED: ?*std.ArrayList(u32) = null;

        fn addTemplate(_: *anyopaque, t: Tmpl) std.mem.Allocator.Error!u32 {
            if (GATES) for (t.slots) |sl| {
                HAS_GATE = HAS_GATE or sl.gated;
            };
            if (ANIM) GLOBAL_ANIM |= t.anim & ANIM_GLOBAL;
            if (SETS and DEBUG) deriveOrder(t.slots[0..t.nderives]);
            const p = try gpa.create(Tmpl);
            p.* = t;
            const ti: u32 = if (FREE_TMPLS.pop()) |f| f else blk: {
                try TMPLS.append(gpa, undefined);
                break :blk @intCast(TMPLS.items.len - 1);
            };
            TMPLS.items[ti] = .{ .t = p };
            LIVE_TMPLS += 1;
            if (CREATED) |c| try c.append(gpa, ti);
            return ti;
        }

        /// Compile lowered ops. Returns the index of the root template.
        pub fn addTemplates(t: RocTemplate) u32 {
            H.lowered(t);
            return compileOps(t.ops.items(), t.gates.items());
        }

        /// Dev mode: compile ops that are not a Roc op list (`devSwap`).
        fn compileOps(items: []const H.Op, gates: []const Callable) u32 {
            if (items.len == 0) H.fail("engine: a template without ops");
            const ti = (if (H.output == .html)
                Compiler.compile(gpa, items, gates, &TMPLS, addTemplate)
            else
                Compiler.compile(gpa, items, gates, H.empty_str, &TMPLS, addTemplate)) catch H.fail("engine: a malformed template");
            if (DEBUG and SETS) dbgNoTable();
            return ti;
        }

        /// The masks of the compile with no label table around them (EM1): they read all,
        /// so nothing goes stale, but boink always writes the table, so the op list is
        /// malformed (or hand-written) and its holes rerun on every write.
        fn dbgNoTable() void {
            const n = Compiler.NO_TABLE;
            if (n == 0) return;
            Compiler.NO_TABLE = 0;
            if (!CHECK or !begin()) return;
            say("label table: ");
            sayNum(n);
            say(" mask(s) with no label table around them on the op list: they read all\n");
        }

        pub inline fn tmpl(ti: u32) *const Tmpl {
            return TMPLS.items[ti].t;
        }

        fn nrefsOf(t: *const Tmpl) u32 {
            return if (H.output == .html) t.nrefs else t.nrefs();
        }

        fn sendTemplate(ti: u32) void {
            const info = &TMPLS.items[ti];
            if (info.sent) return;
            info.sent = true;
            H.sendTemplate(ti, info.t);
        }

        // Switch branches (docs/BOINK_SIGNALS.md 8.1, E8). One entry for each
        // template slot and key, shared by all blocks of the slot, found by hash; a `Key`
        // slot (`once`) has one entry for every key. An entry whose branch no live block
        // uses stays (a toggle between a few keys compiles each branch one time); past
        // UNUSED_MAX unused entries the oldest is freed: its templates, the entries of
        // the switches in them, and its Roc op list. Only an entry that went unused in
        // an earlier op list is freed: the web host reads a template's HTML when it
        // applies the op list that sends it.
        pub const SwitchEntry = struct {
            tmpl: u32 = NONE,
            slot: u32 = 0,
            key: []u8 = &.{},
            child: u32 = NONE,
            /// The templates its compile made (the branch and its parts).
            tmpls: []u32 = &.{},
            lowered: RocTemplate = undefined,
            unused: bool = false,
            /// When it went unused: a count, and the host's op list (`opsGen`).
            tick: u32 = 0,
            gen: u32 = 0,
            /// The next entry + 1 in its bucket.
            next: u32 = 0,
        };
        pub var SWITCH: std.ArrayList(SwitchEntry) = .empty;
        var FREE_ENTRIES: std.ArrayList(u32) = .empty;
        /// Hash buckets over SWITCH: the first entry + 1 (0: none), then `next`. As many
        /// buckets as entries at most (std's hash maps cost 13 KB of wasm).
        var BUCKETS: []u32 = &.{};

        fn hashOf(ti: u32, si: u32, key: []const u8) u32 {
            var h: u32 = 2166136261 ^ ti *% 16777619 ^ si *% 2246822519;
            for (key) |c| h = (h ^ c) *% 16777619;
            return h;
        }

        fn bucketOf(e: *const SwitchEntry) *u32 {
            return &BUCKETS[hashOf(e.tmpl, e.slot, e.key) & (BUCKETS.len - 1)];
        }

        fn findEntry(ti: u32, si: u32, key: []const u8) ?u32 {
            if (BUCKETS.len == 0) return null;
            var v = BUCKETS[hashOf(ti, si, key) & (BUCKETS.len - 1)];
            while (v != 0) : (v = SWITCH.items[v - 1].next) {
                if (DEBUG) STAT_PROBES += 1;
                const e = &SWITCH.items[v - 1];
                if (e.tmpl == ti and e.slot == si and std.mem.eql(u8, e.key, key)) return v - 1;
            }
            return null;
        }

        /// Link entry `id`; with more entries than buckets, twice the buckets first.
        fn link(id: u32) void {
            if (SWITCH.items.len > BUCKETS.len) {
                gpa.free(BUCKETS);
                BUCKETS = gpa.alloc(u32, @max(16, BUCKETS.len * 2)) catch H.oom();
                @memset(BUCKETS, 0);
                for (SWITCH.items, 0..) |*x, k| if (x.child != NONE and k != id) {
                    const b = bucketOf(x);
                    x.next = b.*;
                    b.* = @intCast(k + 1);
                };
            }
            const e = &SWITCH.items[id];
            const b = bucketOf(e);
            e.next = b.*;
            b.* = id + 1;
        }

        fn unlink(id: u32) void {
            var p = bucketOf(&SWITCH.items[id]);
            while (p.* != id + 1) p = &SWITCH.items[p.* - 1].next;
            p.* = SWITCH.items[id].next;
        }
        pub var N_UNUSED: u32 = 0;
        pub const UNUSED_MAX = 16;
        var TICK: u32 = 0;
        /// Branch compiles, and entries a lookup looked at (debug), for the lookup cost check.
        pub var STAT_COMPILES: u32 = 0;
        pub var STAT_PROBES: u32 = 0;

        fn branchTemplate(ti: u32, si: u32, key_in: []const u8) u32 {
            const sl = &tmpl(ti).slots[si];
            const key = if (sl.once) "" else key_in;
            if (findEntry(ti, si, key)) |e| return SWITCH.items[e].child;
            evict();
            var lowered: RocTemplate = undefined;
            // A branch gets a `Template.Call` with its key in `ev` (K1, the call layout of a derive).
            var arg = holeArg();
            arg.ev = H.rocStr(key);
            H.callErased(sl.branch, &lowered, &arg);
            return addEntry(ti, si, key, lowered, 0);
        }

        /// A new entry for slot `si` of template `ti` and `key`: the templates of the ops of
        /// `lowered` from op `from` on (a derive's child: from 1, after its next derive). They
        /// compile in the label context of the slot (LC1: a switch branch, a settled await
        /// part and a derive child resolve their labels as they would inline).
        fn addEntry(ti: u32, si: u32, key: []const u8, lowered: RocTemplate, from: usize) u32 {
            var made: std.ArrayList(u32) = .empty;
            CREATED = &made;
            H.lowered(lowered);
            if (SETS) Compiler.SEED = tmpl(ti).slots[si].ctx;
            Compiler.NS_SEED = tmpl(ti).slots[si].ns;
            const child = compileOps(lowered.ops.items()[from..], lowered.gates.items());
            CREATED = null;
            STAT_COMPILES += 1;
            // MC4c: the FLIP mark of a part counts for the template that holds it, so an each
            // whose item is a switch flips. A local intro or outro in a part plays only when
            // the part itself mounts or goes.
            if (FLIP) TMPLS.items[ti].t.anim |= tmpl(child).anim & compile.ANIM_FLIP;
            const id: u32 = FREE_ENTRIES.pop() orelse blk: {
                SWITCH.append(gpa, .{}) catch H.oom();
                break :blk @intCast(SWITCH.items.len - 1);
            };
            const e = &SWITCH.items[id];
            e.* = .{ .tmpl = ti, .slot = si, .key = gpa.dupe(u8, key) catch H.oom(), .child = child, .tmpls = made.toOwnedSlice(gpa) catch H.oom(), .lowered = lowered };
            TMPLS.items[child].entry = id;
            link(id);
            return child;
        }

        /// A block of template `ti` mounts (`up`) or is freed.
        fn useTemplate(ti: u32, up: bool) void {
            const info = &TMPLS.items[ti];
            if (up) {
                info.live += 1;
                if (info.live == 1 and info.entry != NONE) {
                    const e = &SWITCH.items[info.entry];
                    if (e.unused) {
                        e.unused = false;
                        N_UNUSED -= 1;
                    }
                }
                return;
            }
            info.live -= 1;
            if (info.live != 0 or info.entry == NONE) return;
            const e = &SWITCH.items[info.entry];
            e.unused = true;
            TICK +%= 1;
            e.tick = TICK;
            if (@hasDecl(H, "opsGen")) e.gen = H.opsGen();
            N_UNUSED += 1;
            evict();
        }

        /// Free the oldest unused entries past UNUSED_MAX, of those from an earlier op list.
        noinline fn evict() void {
            while (N_UNUSED > UNUSED_MAX) {
                var best: u32 = NONE;
                var tick: u32 = NONE;
                for (SWITCH.items, 0..) |x, k| {
                    if (x.child != NONE and x.unused and x.tick < tick and (!@hasDecl(H, "opsGen") or x.gen != H.opsGen())) {
                        best = @intCast(k);
                        tick = x.tick;
                    }
                }
                if (best == NONE) return;
                freeEntry(best);
            }
        }

        /// Free switch entry `id` (no live block uses it), the entries of the
        /// switches in its templates, its templates and its Roc op list.
        noinline fn freeEntry(id: u32) void {
            unlink(id);
            const e = SWITCH.items[id];
            if (e.unused) N_UNUSED -= 1;
            SWITCH.items[id] = .{};
            FREE_ENTRIES.append(gpa, id) catch H.oom();
            for (e.tmpls) |t| {
                // A switch in this branch: its entries go too (their blocks are gone).
                for (SWITCH.items, 0..) |x, k| if (x.child != NONE and x.tmpl == t) freeEntry(@intCast(k));
            }
            for (e.tmpls) |t| freeTemplate(t);
            gpa.free(e.tmpls);
            gpa.free(e.key);
            if (@hasDecl(H, "dropLowered")) H.dropLowered(e.lowered);
        }

        /// Node handle bases of freed templates: their node count, the base.
        const FreeBase = struct { n: u32, base: u32 };
        var FREE_BASES: std.ArrayList(FreeBase) = .empty;

        fn freeTemplate(ti: u32) void {
            const info = &TMPLS.items[ti];
            const n = nrefsOf(info.t);
            for (info.free.items) |b| FREE_BASES.append(gpa, .{ .n = n, .base = b }) catch H.oom();
            info.free.deinit(gpa);
            info.t.deinit(gpa);
            gpa.destroy(info.t);
            info.* = .{ .t = undefined, .freed = true };
            FREE_TMPLS.append(gpa, ti) catch H.oom();
            LIVE_TMPLS -= 1;
        }

        /// Whether TMPLS slot `ti` holds a template (false after the engine freed it).
        pub fn templateLive(ti: u32) bool {
            return !TMPLS.items[ti].freed;
        }

        /// For a host that frees everything at exit, after it removed every block: free
        /// the templates, the switch entries with their lists, and the engine's private
        /// scratch (the joined style value). The Roc op lists stay the host's
        /// (`H.lowered`, `H.dropLowered`).
        /// The "all" report (docs/BOINK_WRITES.md 3.2): over the live templates,
        /// [holes, holes that read all, handlers and subscriptions, those that write all].
        /// Without sets every one is all.
        pub fn allReport() [4]u32 {
            var r = [4]u32{ 0, 0, 0, 0 };
            for (TMPLS.items) |info| if (!info.freed) {
                r[0] += @intCast(info.t.holes.len);
                r[2] += @intCast(info.t.handlers.len + info.t.subs.len);
                if (!SETS) continue;
                for (info.t.holes) |h| r[1] += @intFromBool(h.deps == compile.ALL);
                for (info.t.handlers) |h| r[3] += @intFromBool(h.deps == compile.ALL);
                for (info.t.subs) |h| r[3] += @intFromBool(h.deps == compile.ALL);
            };
            if (!SETS) {
                r[1] = r[0];
                r[3] = r[2];
            }
            return r;
        }

        /// Free the templates and the engine's tables, also the paths and write sets (the
        /// host's exit).
        pub fn freeAllTemplates() void {
            freeTemplates();
            // The buffers of the lazy slot (WN): a host that keeps no dev swap frees them here.
            if (LAZY) inline for (.{ &LAZY_EDGES, &LAZY_SEL }) |l| {
                l.deinit(gpa);
                l.* = .empty;
            };
            // The paths of the read and write sets (W1), and the edit report lists (W5).
            if (SETS) {
                Compiler.freePaths(gpa);
                EDIT_NUMS.deinit(gpa);
                EDIT_NUMS = .empty;
                EDIT_UPDATED.deinit(gpa);
                EDIT_UPDATED = .empty;
            }
        }

        /// Free the templates, the switch entries and their tables. The paths and write sets
        /// stay: a pending reply or task keeps a write set id over a dev swap (H1).
        fn freeTemplates() void {
            for (TMPLS.items) |*info| {
                if (!info.freed) {
                    info.t.deinit(gpa);
                    gpa.destroy(info.t);
                }
                info.free.deinit(gpa);
            }
            TMPLS.clearAndFree(gpa);
            FREE_TMPLS.clearAndFree(gpa);
            LIVE_TMPLS = 0;
            for (SWITCH.items) |e| if (e.child != NONE) {
                gpa.free(e.key);
                gpa.free(e.tmpls);
            };
            SWITCH.clearAndFree(gpa);
            FREE_ENTRIES.clearAndFree(gpa);
            gpa.free(BUCKETS);
            BUCKETS = &.{};
            FREE_BASES.clearAndFree(gpa);
            N_UNUSED = 0;
            if (ANIM) GLOBAL_ANIM = 0;
            STYLE_BUF.clearAndFree(gpa);
        }

        // -------------------------------------------------------------------
        // Blocks. A handle is the index plus a generation, so a late event or reply
        // for a removed block is dropped.
        // -------------------------------------------------------------------

        /// `settled`: a part that keeps its own table in `key` (a settled await part, `settle`).
        pub const Kind = enum(u8) { root, item, part, settled };

        const Cell = struct { text: std.ArrayList(u8) = .empty, flag: bool = false };

        const Gone = if (ANIM) std.ArrayList(u32) else void;

        const SlotState = struct {
            kids: std.ArrayList(u32) = .empty,
            /// The current key of a switch, or the selected key of an each with a selection.
            key: std.ArrayList(u8) = .empty,
            /// Leaving blocks of the slot (4.2): removed from `kids`, their nodes still in
            /// place (in no order).
            gone: Gone = if (ANIM) .empty else {},
            /// A lazy slot's state (WN); its `key` is the selected key (flag 2). A host without
            /// the lazy slot has no field.
            lazy: if (LAZY) ?*LazyState else void = if (LAZY) null else {},
            /// A delayed await's start (RT14). A host without the delayed await has no field.
            delay: if (DELAY) Delay else void = if (DELAY) .{} else {},
        };

        /// The state of a delayed await slot (RT14, `delayAwaitKey`). `cur` is the pending block
        /// of the running start. In phase 1 it is dormant: allocated and live (it owns the task),
        /// but out of `kids`, with no nodes, holes, handlers or subscriptions; the part shown
        /// before stays in `kids`. Its first timer fills it in (phase 2, the pending part shows),
        /// its second ends the minimum (phase 3). A settle in phase 2 waits in `table`.
        const Delay = struct {
            cur: u32 = NONE,
            phase: u8 = 0,
            ms: u32 = 0,
            table: ?RocTemplate = null,
        };

        pub const Block = struct {
            gen: u32 = 0,
            tmpl: u32 = 0,
            parent: u32 = NONE,
            kind: Kind = .root,
            /// Position in the parent `each`: the env entry of this block.
            index: u32 = 0,
            /// Item key.
            key: std.ArrayList(u8) = .empty,
            base: u32 = 0,
            /// Refresh number of the mount. A block mounted in this refresh is not refreshed again.
            epoch: u32 = 0,
            /// Refresh number of the last change of `index` (the item moved). The full keyed
            /// placement sets it in every each; a drop self and the edit reports set it only in
            /// an each with an index mark (`Slot.ix`, IX1). Gates in a moved item do not apply,
            /// and an each whose items read its index refreshes their index holes (`refreshIndex`).
            moved: u32 = 0,
            /// Refresh number of the last skip of this block by a gate (for the debug check).
            skipped: u32 = 0,
            live: bool = false,
            /// A delayed await's pending block before its delay ended (RT14): no nodes yet.
            dormant: if (DELAY) bool else void = if (DELAY) false else {},
            cells: []Cell = &.{},
            slots: []SlotState = &.{},
        };

        /// A block handle (docs/design BL, option B): the block index in the low 32 bits and
        /// the slot's generation in the next `GEN_BITS`, so a handle is below 2^53 and is one
        /// exact JS Number. Index NONE is never a block.
        pub const Handle = u64;
        pub const GEN_BITS: u6 = 21;
        /// The last generation of a slot: a slot that frees at it is retired (`freeBlock`).
        pub const GEN_MAX: u32 = (1 << GEN_BITS) - 1;
        /// No block: index NONE, which no block has, so no live handle equals it.
        pub const NO_HANDLE: Handle = NONE;

        pub var BLOCKS: std.ArrayList(Block) = .empty;
        pub var FREE_BLOCKS: std.ArrayList(u32) = .empty;
        /// Node handle 0 is the root container (the sink's, or the DOM root's).
        pub var NEXT_HANDLE: u32 = 1;
        pub var EPOCH: u32 = 0;
        /// The start's render hydrates a server render (the web host's `start` sets it from
        /// runtime.js): a delayed await shows its pending part at once, as the server render
        /// did. Any other first mount gets the delay. Native hosts never hydrate.
        pub var HYDRATE: bool = false;
        pub var LIVE: u32 = 0;

        pub inline fn blk(i: u32) *Block {
            return &BLOCKS.items[i];
        }

        pub fn handleOf(i: u32) Handle {
            return pack(i, blk(i).gen);
        }

        /// The handle of index `i` with generation `gen` (at most GEN_MAX).
        pub inline fn pack(i: u32, gen: u32) Handle {
            return @as(Handle, gen) << 32 | i;
        }

        /// The index part of handle `bh`.
        pub inline fn indexOf(bh: Handle) u32 {
            return @truncate(bh);
        }

        /// The generation part of handle `bh`.
        pub inline fn genOf(bh: Handle) u32 {
            return @truncate(bh >> 32);
        }

        /// The index of handle `bh`, or null when the index is past the blocks or the slot has
        /// another generation now (a late handle of a freed block).
        pub fn unpack(bh: Handle) ?u32 {
            const i = indexOf(bh);
            if (i >= BLOCKS.items.len or blk(i).gen != genOf(bh)) return null;
            return i;
        }

        fn newBlock() u32 {
            if (FREE_BLOCKS.pop()) |i| return i;
            if (BLOCKS.items.len >= NONE) H.fail("engine: too many blocks");
            const i: u32 = @intCast(BLOCKS.items.len);
            BLOCKS.append(gpa, .{}) catch H.oom();
            return i;
        }

        fn takeBase(ti: u32) u32 {
            if (TMPLS.items[ti].free.pop()) |b| return b;
            const n = nrefsOf(tmpl(ti));
            // A freed template's bases: few, since at most UNUSED_MAX branches wait unused.
            for (FREE_BASES.items, 0..) |f, k| if (f.n == n) {
                _ = FREE_BASES.swapRemove(k);
                return f.base;
            };
            return takeNodes(n) orelse H.fail("engine: too many nodes");
        }

        /// `n` new node handles from `NEXT_HANDLE`: the first of them, or null when they do not
        /// fit. Node handles are u32 and NONE is no node, so about 2^32 / nodes per row rows fit.
        pub fn takeNodes(n: u32) ?u32 {
            const b = NEXT_HANDLE;
            if (n > NONE - b) return null;
            NEXT_HANDLE += n;
            return b;
        }

        /// The anchor handle and the slot kind of each slot of the live blocks, two words each,
        /// appended to `out`: the web host's hydration reads a region's server markers by
        /// the kind of its slot (runtime.js `hydrateFrom`, M9).
        pub fn anchorKinds(out: *std.ArrayList(u32)) void {
            for (BLOCKS.items, 0..) |*b, i| {
                if (!b.live) continue;
                for (tmpl(b.tmpl).slots) |*sl| {
                    out.append(gpa, anchorOf(@intCast(i), sl)) catch H.oom();
                    out.append(gpa, sl.kind) catch H.oom();
                }
            }
        }

        /// The data start of the op list of each table that a derive of the child form (`n` 0)
        /// holds: the table in its state (its key and its view from data, `View.value`) and the
        /// table of each switch entry compiled for its child (`partEntry`, kept for a later
        /// table of the same shape), which can be an earlier one. The check host's capture check
        /// counts the references these tables hold (docs/RENDER_VALUE_DESIGN.md D7).
        pub fn valueTables(out: *std.ArrayList(usize)) void {
            for (BLOCKS.items) |*b| {
                if (!b.live) continue;
                for (b.slots, tmpl(b.tmpl).slots) |*s, *sl| {
                    if (sl.kind != compile.DERIVE or opOf(sl.key).n & compile.OWN_N != 0 or s.key.items.len == 0) continue;
                    const ops = tableOf(s.key.items).ops.items();
                    if (ops.len > 0) out.append(gpa, @intFromPtr(ops.ptr)) catch H.oom();
                }
            }
            for (SWITCH.items) |*e| {
                if (e.tmpl == NONE) continue;
                const sl = &tmpl(e.tmpl).slots[e.slot];
                if (sl.kind != compile.DERIVE or opOf(sl.key).n & compile.OWN_N != 0) continue;
                const ops = e.lowered.ops.items();
                if (ops.len > 0) out.append(gpa, @intFromPtr(ops.ptr)) catch H.oom();
            }
        }

        /// The anchor handle, then the pointer and the length of the place (`a` of the op), of each
        /// derive slot of the child form (`n` 0) of the live blocks whose place is not empty,
        /// three words each, appended to `out`: the check host's hydration repair line names
        /// the `{@render}` place (runtime.js `hydrateFrom`). Only the check host calls it.
        pub fn anchorPlaces(out: *std.ArrayList(usize)) void {
            for (BLOCKS.items, 0..) |*b, i| {
                if (!b.live) continue;
                for (tmpl(b.tmpl).slots) |*sl| {
                    if (sl.kind != compile.DERIVE or opOf(sl.key).n & compile.OWN_N != 0) continue;
                    const place = H.strOf(sl.key);
                    if (place.len == 0) continue;
                    out.append(gpa, anchorOf(@intCast(i), sl)) catch H.oom();
                    out.append(gpa, @intFromPtr(place.ptr)) catch H.oom();
                    out.append(gpa, place.len) catch H.oom();
                }
            }
        }

        /// First node of a block. A lead slot puts its children before its anchor.
        pub fn firstNode(i: u32) u32 {
            const b = blk(i);
            const t = tmpl(b.tmpl);
            if (t.lead > 0) {
                const kids = b.slots[t.lead - 1].kids.items;
                if (kids.len > 0) return firstNode(kids[0]);
            }
            return b.base + t.first;
        }

        pub fn lastNode(i: u32) u32 {
            const b = blk(i);
            return b.base + tmpl(b.tmpl).last;
        }

        /// Free a block and its children, and stop their subscriptions. The caller removes the nodes.
        fn freeBlock(i: u32) void {
            H.onFree(i);
            const b = blk(i);
            // A leaving block stopped its subscriptions when it left.
            const live = b.live;
            if ((!ANIM or live) and !(DELAY and b.dormant)) stopSubs(i);
            // A derive keeps its table in `key` (`tableOf`).
            for (b.slots, tmpl(b.tmpl).slots) |*s, *sl| if (sl.kind == compile.DERIVE and s.key.items.len > 0) dropTable(tableOf(s.key.items));
            if (b.kind == .settled) dropTable(tableOf(b.key.items));
            for (b.slots) |*s| {
                for (s.kids.items) |k| freeBlock(k);
                s.kids.deinit(gpa);
                s.key.deinit(gpa);
                if (LAZY) if (s.lazy) |lz| lz.free();
                if (DELAY) delayStop(s);
                // Empty: `removeBlock` removed and freed the leaving blocks first.
                if (ANIM) s.gone.deinit(gpa);
            }
            for (b.cells) |*c| c.text.deinit(gpa);
            gpa.free(b.cells);
            gpa.free(b.slots);
            b.key.deinit(gpa);
            TMPLS.items[b.tmpl].free.append(gpa, b.base) catch H.oom();
            useTemplate(b.tmpl, false);
            const gen = (b.gen + 1) & GEN_MAX;
            b.* = .{ .gen = gen };
            if (!ANIM or live) LIVE -= 1 else LEAVING -= 1;
            // A slot whose generation wraps is not used again, so an old handle never names a new block.
            if (gen != 0) FREE_BLOCKS.append(gpa, i) catch H.oom();
        }

        noinline fn stopSubs(i: u32) void {
            for (0..tmpl(blk(i).tmpl).subs.len) |si| H.unsub(i, @intCast(si));
        }

        /// Remove block `i` and its nodes now, with the leaving blocks under it.
        pub fn removeBlock(i: u32) void {
            if (ANIM and LEAVING > 0) removeGone(i);
            H.remove(i);
            freeBlock(i);
        }

        // -------------------------------------------------------------------
        // Leaving blocks (docs/ANIMATION_DESIGN.md 4.2). A removed block whose template
        // has an outro (or that holds a block with a global outro) leaves: the host
        // gets `leave`, the block and its children are frozen (not live: no refresh, no
        // handler, no reply; their subscriptions stop), and it moves from its slot's
        // `kids` to its `gone`. Its handles stay reserved. When the host says the outro
        // ended (`left`), its nodes go and it is freed. A block removed while blocks
        // under it are leaving removes their nodes first (a leaving block's nodes can lie
        // before the block's range, in a slot at its start), then frees them with it.
        // -------------------------------------------------------------------

        /// Blocks in leaving subtrees (frozen, not counted in LIVE).
        pub var LEAVING: u32 = 0;
        /// The refresh of a range move (`rangeMove`, a lazy each): the rows it mounts or
        /// unmounts play no intro, outro or FLIP (docs/ANIMATION_DESIGN.md 4.7). A row that a
        /// model write inserts or removes inside the range plays as in any each.
        pub var WINDOW_MOVE: bool = false;
        /// The ANIM_GLOBAL_* bits of all templates: a mount or a removal then looks at its subtree.
        var GLOBAL_ANIM: u8 = 0;

        /// Some block of the live subtree of `i` has a template with animation bit `bit`.
        fn hasAnim(i: u32, bit: u8) bool {
            const b = blk(i);
            if (tmpl(b.tmpl).anim & bit != 0) return true;
            for (b.slots) |s| for (s.kids.items) |k| if (hasAnim(k, bit)) return true;
            return false;
        }

        /// Removed block `i` plays an outro: its own, or a global one under it.
        fn hasOutro(i: u32) bool {
            return tmpl(blk(i).tmpl).anim & ANIM_OUT != 0 or (GLOBAL_ANIM & compile.ANIM_GLOBAL_OUT != 0 and hasAnim(i, compile.ANIM_GLOBAL_OUT));
        }

        /// Remove child `kid` of slot `si` of block `i` (the caller took it out of the
        /// kids): with an outro it leaves, else its nodes go now.
        /// The part of slot `si` of block `i` (a `show`, `switch` or derive child) leaves, if
        /// it has one.
        noinline fn dropPart(i: u32, si: u32) void {
            const kids = &blk(i).slots[si].kids;
            if (kids.items.len == 0) return;
            const kid = kids.items[0];
            kids.clearRetainingCapacity();
            removeIn(i, si, kid);
        }

        /// At a refresh, slot `si` of block `i` (template slot `sl`) gets a new part of
        /// template `ct` at its anchor.
        noinline fn mountPart(i: u32, si: u32, sl: *const Slot, ct: u32, key: []const u8) void {
            appendKid(i, si, mountNew(ct, i, si, .part, key, 0, anchorOf(i, sl), false));
        }

        fn removeIn(i: u32, si: u32, kid: u32) void {
            if (ANIM and !WINDOW_MOVE and hasOutro(kid)) {
                H.leave(kid);
                freeze(kid);
                blk(i).slots[si].gone.append(gpa, kid) catch H.oom();
                return;
            }
            removeBlock(kid);
        }

        /// Freeze the subtree of leaving block `i`: not live, its subscriptions stopped.
        fn freeze(i: u32) void {
            if (@hasDecl(H, "onLeave")) H.onLeave(i);
            stopSubs(i);
            const b = blk(i);
            b.live = false;
            LIVE -= 1;
            LEAVING += 1;
            // A delayed start in the subtree ends: its dormant block goes, so its task is canceled.
            if (DELAY) for (b.slots) |*s| delayStop(s);
            for (b.slots) |s| for (s.kids.items) |k| freeze(k);
        }

        /// Remove the nodes of the leaving blocks under block `i` and free them.
        fn removeGone(i: u32) void {
            for (blk(i).slots) |*s| {
                for (s.kids.items) |k| removeGone(k);
                for (s.gone.items) |g| {
                    removeGone(g);
                    H.remove(g);
                    freeBlock(g);
                }
                s.gone.clearRetainingCapacity();
            }
        }

        /// The host's outro of leaving block `bh` ended: its nodes go and it is freed.
        /// False (and no op) for any other handle: a live block, a block under a
        /// leaving one, or a block freed already (with a block around it).
        pub fn left(bh: Handle) bool {
            if (!ANIM) @compileError("left: a host without `leave`");
            const i = unpack(bh) orelse return false;
            if (blk(i).live or blk(i).parent == NONE) return false;
            for (blk(blk(i).parent).slots) |*s| for (s.gone.items, 0..) |g, n| if (g == i) {
                _ = s.gone.swapRemove(n);
                removeBlock(i);
                return true;
            };
            return false;
        }

        /// A refresh mounts a block in slot `si` of `parent` (`refreshSlot`, `reconcile`, an
        /// edit report): it plays its intro (4.3), or one of the global intros under it. A
        /// mount in a new parent (`mountSlot`) and the first mount play none. With revival
        /// (4.4), a leaving block of the slot with the same template and key comes back instead.
        /// `quiet`: a row that came into the range only through its edge plays no intro (MC4b).
        fn mountNew(ti: u32, parent: u32, si: u32, kind: Kind, key: []const u8, index: u32, before: u32, quiet: bool) u32 {
            if (REVIVE and LEAVING > 0) if (takeGone(parent, si, ti, key)) |id| {
                blk(id).index = index;
                // An item goes to its new place; a part's nodes are before the anchor already.
                if (kind == .item) H.move(id, before);
                revive(id);
                return id;
            };
            const id = mountBlock(ti, parent, kind, key, index, before);
            return if (quiet) id else introOf(id);
        }

        /// Block `id`, mounted by a refresh, plays its intro (4.3), or one of the global
        /// intros under it.
        fn introOf(id: u32) u32 {
            if (!ANIM or WINDOW_MOVE) return id;
            if (tmpl(blk(id).tmpl).anim & ANIM_IN != 0 or (GLOBAL_ANIM & compile.ANIM_GLOBAL_IN != 0 and hasAnim(id, compile.ANIM_GLOBAL_IN))) H.intro(id);
            return id;
        }

        /// FLIP (docs/ANIMATION_DESIGN.md 4.5, step A8): the each in slot `sl` of block `i` is
        /// about to insert, remove or move items. When its item template has the mark, the
        /// host records the places of the marked items before its anchor (`H.flip`).
        fn flipFirst(i: u32, sl: *const Slot) void {
            if (FLIP and !WINDOW_MOVE and tmpl(sl.child).anim & compile.ANIM_FLIP != 0) H.flip(anchorOf(i, sl));
        }

        // -------------------------------------------------------------------
        // Crossing rows of a lazy each (docs/ANIMATION_DESIGN.md 4.7, MC4b). A row that
        // leaves or comes into the range only through its edge plays nothing. The state is
        // the edge keys of the last refresh, A (the row just above the range) and Z (the row
        // just below), in the lazy state's `edges`. A leaver that is the new edge row, or lies beyond
        // it, plays no outro; an enterer that is the old edge row, or lies beyond it, plays no
        // intro. Exact for every single insert, removal and range move, and for batches at
        // one place; the known differences are in 4.7.
        // -------------------------------------------------------------------

        /// A `bot` place that no row reaches: no crosser at that edge.
        const NO_EDGE: u32 = std.math.maxInt(u32);

        /// Edge keys as the edges hole gives them: "<len A> <len Z> A Z", "-" for none.
        const Edges = struct {
            a: ?[]const u8 = null,
            z: ?[]const u8 = null,
            fn parse(s: []const u8) Edges {
                var at: usize = 0;
                const la = len(s, &at);
                const lz = len(s, &at);
                const na = la orelse 0;
                if (at + na + 1 + (lz orelse 0) > s.len) return .{};
                const a: ?[]const u8 = if (la != null) s[at .. at + na] else null;
                at += na + 1;
                return .{ .a = a, .z = if (lz) |n| s[at .. at + n] else null };
            }
            /// A length and its space: null for "-". Plain loops: no `std.fmt` in the wasm.
            fn len(s: []const u8, at: *usize) ?usize {
                if (at.* < s.len and s[at.*] == '-') {
                    at.* += 2;
                    return null;
                }
                var n: usize = 0;
                while (at.* < s.len and s[at.*] >= '0' and s[at.*] <= '9') : (at.* += 1) n = n * 10 + (s[at.*] - '0');
                at.* += 1;
                return n;
            }
            fn is(k: ?[]const u8, key: []const u8) bool {
                return if (k) |x| std.mem.eql(u8, x, key) else false;
            }
        };

        /// The places that bound the crossers of one refresh (indexes in the list). A leaver
        /// before `top_old` (at or before the old index of A') or at or after `bot_old` (Z')
        /// crossed; so did an enterer before `top_new` (A) or at or after `bot_new` (Z).
        /// NO_EDGE for `bot`: no crosser at that edge.
        const Cross = struct {
            top_old: u32 = 0,
            bot_old: u32 = NO_EDGE,
            top_new: u32 = 0,
            bot_new: u32 = NO_EDGE,
            fn out(c: Cross, at: u32) bool {
                return at < c.top_old or (at >= c.bot_old);
            }
            fn in(c: Cross, at: u32) bool {
                return at < c.top_new or (at >= c.bot_new);
            }
        };

        /// The rows of lazy each `sl` can play an intro or an outro: the edges matter.
        fn rowsAnimate(sl: *const Slot) bool {
            return ANIM and LAZY and sl.kind == SLOT_LAZY and (tmpl(sl.child).anim & (ANIM_IN | ANIM_OUT) != 0 or GLOBAL_ANIM & (compile.ANIM_GLOBAL_IN | compile.ANIM_GLOBAL_OUT) != 0);
        }

        /// Keep the edges of lazy each in slot `si` of block `i` (the edges its header gave,
        /// `lazyHead`); gives the old ones' crossers against them (none after a range move).
        noinline fn crossers(i: u32, si: u32, old: []const u32, plan: keyed.Plan, ks: []const RocStr, new_keys: []const []const u8) Cross {
            const e = LAZY_EDGES.items;
            const kept = &blk(i).slots[si].lazy.?.edges;
            var c: Cross = .{};
            if (!WINDOW_MOVE) {
                const o = Edges.parse(kept.items);
                const n = Edges.parse(e);
                for (old, 0..) |id, j| if (!plan.used[j]) {
                    const k = blk(id).key.items;
                    if (Edges.is(n.z, k)) c.bot_old = blk(id).index;
                    if (Edges.is(n.a, k)) c.top_old = blk(id).index + 1;
                };
                for (plan.m4n, 0..) |m, k| if (m == keyed.NO_MATCH) {
                    var at: u32 = @intCast(k);
                    _ = splitKey(slice(&ks[k]), &at);
                    if (Edges.is(o.a, new_keys[k])) c.top_new = at + 1;
                    if (Edges.is(o.z, new_keys[k])) c.bot_new = at;
                };
            }
            keepEdges(kept, e);
            return c;
        }

        fn keepEdges(k: *std.ArrayList(u8), e: []const u8) void {
            k.clearRetainingCapacity();
            k.appendSlice(gpa, e) catch H.oom();
        }

        /// The plan inserts, removes or moves an item.
        fn reorders(p: keyed.Plan) bool {
            for (p.used) |u| if (!u) return true;
            for (p.m4n, p.stay) |m, st| if (m == keyed.NO_MATCH or !st) return true;
            return false;
        }

        // -------------------------------------------------------------------
        // Revival (docs/ANIMATION_DESIGN.md 4.4, step A5). A refresh mounts a block while
        // the same block is still leaving: the same `show` part, the same `switch` branch
        // and key (a switch part keeps its key), or the same `each` key. The leaving block
        // comes back instead of a new clone: out of `gone`, live again with its
        // subscriptions, its holes and slots refreshed with every hole called (it missed
        // the writes while frozen), then `H.revive`: the host reverses the outro. A later
        // `left` for it is a no-op (it is live).
        // -------------------------------------------------------------------

        /// Take the leaving block of template `ti` and key `key` out of slot `si` of block `i`.
        fn takeGone(i: u32, si: u32, ti: u32, key: []const u8) ?u32 {
            const g = &blk(i).slots[si].gone;
            for (g.items, 0..) |id, n| if (blk(id).tmpl == ti and std.mem.eql(u8, blk(id).key.items, key)) {
                _ = g.swapRemove(n);
                return id;
            };
            return null;
        }

        /// Bring leaving block `i` back (the caller put it in the kids).
        fn revive(i: u32) void {
            thaw(i);
            refreshEvery(i);
            H.revive(i);
        }

        /// A refresh of block `i` with everything called: no read set, gate, select or shape
        /// skip, no edit report (a revived block; the child of a derive whose value changed).
        noinline fn refreshEvery(i: u32) void {
            const deps = DEPS;
            const kdeps = KDEPS;
            const edits = EDITS;
            const write = WRITE;
            DEPS = compile.ALL;
            KDEPS = compile.ALL;
            EDITS = 0;
            WRITE = .full;
            if (GATES) GATE_OFF += 1;
            refreshBlock(i, null);
            if (GATES) GATE_OFF -= 1;
            DEPS = deps;
            KDEPS = kdeps;
            EDITS = edits;
            WRITE = write;
            // As a mount: this refresh does not visit it again.
            blk(i).epoch = EPOCH;
        }

        /// Undo `freeze` on the subtree of block `i` (not on the leaving blocks under it).
        fn thaw(i: u32) void {
            const b = blk(i);
            b.live = true;
            LIVE += 1;
            LEAVING -= 1;
            for (tmpl(b.tmpl).subs, 0..) |*sb, k| H.sub(i, sb, @intCast(k));
            for (b.slots) |s| for (s.kids.items) |k| thaw(k);
        }

        /// The live root block, or null (none mounted, or the host removed it). The root is
        /// block 0, the first block a host mounts; `devSwap` mounts its new root there too.
        pub fn rootBlock() ?u32 {
            return if (BLOCKS.items.len > 0 and blk(0).live) 0 else null;
        }

        /// A host's unmount: remove the live root block, its children and their nodes.
        pub fn removeRoot() void {
            if (rootBlock()) |i| removeBlock(i);
        }

        // -------------------------------------------------------------------
        // Calls into Roc. Holes, handlers and branches are boxed functions that
        // the host calls directly (Template.roc). The host borrows the function.
        // The callee consumes its one argument, so the host adds a reference to the
        // model when it keeps it.
        // -------------------------------------------------------------------

        pub var MODEL: Model = H.no_model;

        // The env of the current block: the item indexes of the `each` blocks around it.
        pub var ENV: std.ArrayList(u64) = .empty;
        pub var ENV_LIST: EnvList = .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
        pub var ENV_OK: bool = true;

        fn envPush(i: u64) void {
            ENV.append(gpa, i) catch H.oom();
            ENV_OK = false;
        }
        fn envPop() void {
            _ = ENV.pop();
            ENV_OK = false;
        }

        /// The env as a Roc list, with one reference for the callee.
        pub fn envArg() EnvList {
            if (!ENV_OK) {
                if (ENV_LIST.elements_ptr != null) ENV_LIST.decref(H.roc_host);
                ENV_LIST = if (ENV.items.len == 0) .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 } else EnvList.fromSlice(ENV.items, H.roc_host);
                ENV_OK = true;
            }
            if (ENV_LIST.elements_ptr != null) ENV_LIST.incref(1);
            return ENV_LIST;
        }

        /// The argument of a hole call: one more reference to the model, which the host keeps.
        fn holeArg() CallArg {
            H.increfModel(MODEL);
            return .{ .model = H.box(MODEL), .env = envArg(), .ev = H.no_ev, .block = 0 };
        }

        /// Holes and keys holes called in the last mount or refresh (`TestHost.evals`
        /// counts the same). The debug check does not count.
        pub var STAT_CALLS: u32 = 0;
        /// Keys that the keys holes gave in the last mount or refresh: a full keys call
        /// gives the whole list, the range call of a drop self one key (W4). Check hosts only.
        pub var STAT_KEYS: u32 = 0;
        /// The calls and keys of a drop self, which runs before the refresh resets the stats.
        var PRE_CALLS: u32 = 0;
        var PRE_KEYS: u32 = 0;
        /// Blocks the index pass of `applyEdits` visited (LC1). Check hosts only: release adds 0 B.
        pub var STAT_REINDEX: u32 = 0;

        /// `at`: what the call counts as (`site`; RT1a): the hole's kind and read set.
        fn callText(f: Callable, at: Site) RocStr {
            STAT_CALLS += 1;
            if (COUNTERS) tally(at, 0);
            var arg = holeArg();
            var s: RocStr = undefined;
            H.callErased(f, &s, &arg);
            return s;
        }

        /// A boolean hole gives "" for false.
        fn callFlag(f: Callable, at: Site) bool {
            const s = callText(f, at);
            const v = s.len() > 0;
            H.dropStr(s);
            return v;
        }

        fn callKeys(f: Callable, at: Site) KeyList {
            STAT_CALLS += 1;
            var arg = holeArg();
            var ks: KeyList = undefined;
            H.callErased(f, &ks, &arg);
            if (DEBUG) STAT_KEYS += @intCast(ks.len());
            if (COUNTERS) tally(at, ks.len());
            return ks;
        }

        // -------------------------------------------------------------------
        // Reactivity counters (RT1a; .tmp/design/rt1.md 3.2): cumulative totals of the work
        // the engine did, and the hole calls per bucket (the kind of the call and the read
        // set of what it called, as `boink explain` names them). They never reset: a reader
        // takes the difference over its window (`counts`, `holeCounts`). The debug check and
        // the render law do not count (site `.none`). Compiled in only for a host that asks
        // (`H.counters`, with the debug check): the check and spec hosts. A release host has
        // none of it (`Site` is zero-size and every use is comptime false).
        // -------------------------------------------------------------------

        pub const COUNTERS = DEBUG and @hasDecl(H, "counters") and H.counters;

        /// The kind of a counted call: a hole of kind `compile.HOLE_*` (the first five, in
        /// that order), the keys of an each (its full keys call, a range call of new items or
        /// of a drop self), the flag of a `show`, the key of a `switch`, the key of an await,
        /// the selected key of an each with a selection. `none`: not counted (the debug check,
        /// the render law).
        pub const CallKind = enum(u8) { text, attr, prop, bool, style, keys, show, @"switch", @"await-key", select, none };

        /// What a call counts as: zero-size without the counters.
        pub const Site = if (COUNTERS) struct { kind: CallKind, deps: u64 } else void;

        inline fn site(kind: CallKind, deps: anytype) Site {
            return if (COUNTERS) .{ .kind = kind, .deps = if (SETS) deps else compile.ALL } else {};
        }
        inline fn holeSite(h: *const Hole) Site {
            if (!COUNTERS) return {};
            // A media hole counts as a property (CallKind has no media).
            return site(if (h.kind == compile.HOLE_MEDIA) .prop else @fromBackingInt(@intCast(h.kind)), h.deps);
        }
        const NO_SITE: Site = if (COUNTERS) .{ .kind = .none, .deps = 0 } else {};

        /// The totals, each since the start. Deltas: `calls` (holes and keys holes, what
        /// STAT_CALLS counts per update), `keys` (keys the keys holes gave, STAT_KEYS),
        /// `ix` (index passes, STAT_IX), `awaits` (tasks started by awaits), `settles` (await
        /// parts swapped in), `updates` (refreshes and settles; a host's mount is not one).
        /// Gauges, which `counts` reads now: `blocks` (live blocks).
        pub const Counts = struct { calls: u64 = 0, keys: u64 = 0, ix: u64 = 0, awaits: u64 = 0, settles: u64 = 0, updates: u64 = 0, blocks: u64 = 0 };
        /// The kinds of `Counts` that are gauges (a value now, not a difference).
        pub const GAUGES = [_][]const u8{"blocks"};
        var TOTALS: Counts = .{};
        /// The totals at the start of the last update (a drop self's keys call included, as
        /// STAT_CALLS): `counts().calls - LAST.calls` is the last update's STAT_CALLS.
        pub var LAST: Counts = .{};

        /// One hole bucket: calls of kind `kind` whose read set is `deps` (ALL without sets).
        pub const HoleBucket = struct { kind: CallKind, deps: u64, n: u64 = 0 };
        /// The buckets in the order of their first call. A bucket stays, so its index is
        /// stable: a reader keeps the `n` of each as its snapshot. A fixed table, not the
        /// heap: counting must not move what the app allocates (the allocation gates of the
        /// check hosts count Roc's reallocations that move). Past MAX_BUCKETS kinds and read
        /// sets, the calls go to the last bucket, named `(more)`.
        pub var HOLE_BUCKETS: [if (COUNTERS) MAX_BUCKETS else 0]HoleBucket = undefined;
        pub var N_BUCKETS: usize = 0;
        const MAX_BUCKETS = 256;

        fn tally(at: Site, nkeys: usize) void {
            if (at.kind == .none) return;
            TOTALS.calls += 1;
            TOTALS.keys += nkeys;
            for (HOLE_BUCKETS[0..N_BUCKETS]) |*b| if (b.kind == at.kind and b.deps == at.deps) {
                b.n += 1;
                return;
            };
            if (N_BUCKETS == MAX_BUCKETS) {
                HOLE_BUCKETS[MAX_BUCKETS - 1].kind = .none;
                HOLE_BUCKETS[MAX_BUCKETS - 1].n += 1;
                return;
            }
            HOLE_BUCKETS[N_BUCKETS] = .{ .kind = at.kind, .deps = at.deps, .n = 1 };
            N_BUCKETS += 1;
        }

        /// The totals now, with the gauges.
        pub fn counts() Counts {
            if (!COUNTERS) @compileError("counts: a host without `counters`");
            var c = TOTALS;
            c.blocks = LIVE;
            return c;
        }

        /// The name of bucket `b`: its kind and its read set, `text rows#` (`compile.readText`).
        pub fn bucketName(b: *const HoleBucket, out: *std.ArrayList(u8)) void {
            bucketNameIn(gpa, b, out);
        }

        /// `bucketName` with the allocator `a` (`holeCountsIn`).
        fn bucketNameIn(a: std.mem.Allocator, b: *const HoleBucket, out: *std.ArrayList(u8)) void {
            if (b.kind == .none) return out.appendSlice(a, "(more)") catch H.oom();
            out.appendSlice(a, @tagName(b.kind)) catch H.oom();
            out.append(a, ' ') catch H.oom();
            if (SETS) Compiler.readText(a, b.deps, out) catch H.oom() else out.appendSlice(a, "all") catch H.oom();
        }

        /// The hole calls per bucket since snapshot `since` (the `n` of each bucket then, as
        /// `snapshot` gave; a bucket past its end is new): one line per bucket name with calls,
        /// `KIND READS\tN\n`, sorted by name; two buckets of one name (paths past bit 63) add up.
        pub fn holeCounts(since: []const u64, out: *std.ArrayList(u8)) void {
            holeCountsIn(gpa, since, out, gpa);
        }

        /// `holeCounts` with the allocator `a` for its work and `into` for `out`: the web
        /// check host passes fixed buffers, so a reading moves nothing on the app's heap (RT1b).
        /// `out` grows once, by the whole text, before the first byte goes in; an allocation
        /// that fails calls `H.oom()` (noreturn), so the text is whole or there is none.
        pub fn holeCountsIn(a: std.mem.Allocator, since: []const u64, out: *std.ArrayList(u8), into: std.mem.Allocator) void {
            if (!COUNTERS) @compileError("holeCounts: a host without `counters`");
            var lines: std.ArrayList([]u8) = .empty;
            defer {
                for (lines.items) |l| a.free(l);
                lines.deinit(a);
            }
            var name: std.ArrayList(u8) = .empty;
            defer name.deinit(a);
            for (HOLE_BUCKETS[0..N_BUCKETS], 0..) |*b, k| {
                const n = b.n - if (k < since.len) since[k] else 0;
                if (n == 0) continue;
                name.clearRetainingCapacity();
                bucketNameIn(a, b, &name);
                for (lines.items) |*l| {
                    const tab = std.mem.indexOfScalar(u8, l.*, '\t').?;
                    if (!std.mem.eql(u8, l.*[0..tab], name.items)) continue;
                    const m = std.fmt.parseInt(u64, l.*[tab + 1 ..], 10) catch unreachable;
                    const nl = std.fmt.allocPrint(a, "{s}\t{d}", .{ name.items, m + n }) catch H.oom();
                    a.free(l.*);
                    l.* = nl;
                    break;
                } else lines.append(a, std.fmt.allocPrint(a, "{s}\t{d}", .{ name.items, n }) catch H.oom()) catch H.oom();
            }
            std.mem.sort([]u8, lines.items, {}, struct {
                fn lt(_: void, x: []u8, y: []u8) bool {
                    return std.mem.lessThan(u8, x, y);
                }
            }.lt);
            var total: usize = 0;
            for (lines.items) |l| total += l.len + 1;
            out.ensureUnusedCapacity(into, total) catch H.oom();
            for (lines.items) |l| {
                out.appendSliceAssumeCapacity(l);
                out.appendAssumeCapacity('\n');
            }
        }

        /// The `n` of every bucket now, for a later `holeCounts` (the caller owns the slice).
        pub fn snapshot() []u64 {
            if (!COUNTERS) @compileError("snapshot: a host without `counters`");
            const s = gpa.alloc(u64, N_BUCKETS) catch H.oom();
            for (HOLE_BUCKETS[0..N_BUCKETS], s) |b, *x| x.* = b.n;
            return s;
        }

        /// Empty the buckets (a host's end; they are a fixed table, nothing to free).
        pub fn freeCounters() void {
            if (COUNTERS) N_BUCKETS = 0;
        }

        // -------------------------------------------------------------------
        // Mount
        // -------------------------------------------------------------------

        fn writeHole(i: u32, h: *const Hole, value: []const u8, flag: bool) void {
            // A text hole in a raw text element: a value that would end the element is not written.
            if (H.output == .html) if (compile.endsRaw(h.raw, value)) {
                if (DEBUG) if (compile.refused) |f| f("the raw text", @tagName(h.raw), value);
                return H.writeHole(blk(i).base + h.ref, h, "", flag);
            };
            H.writeHole(blk(i).base + h.ref, h, value, flag);
        }

        // A style hole changed in the current group of style holes of one element.
        var STYLE_DIRTY: bool = false;
        var STYLE_BUF: std.ArrayList(u8) = .empty;

        /// Write the `style` attribute of the element of style hole `hi`, the last of
        /// its group: "name: value" of each style hole of the element, joined by "; ", without
        /// those that are not one declaration (style.zig).
        fn writeStyle(i: u32, hi: usize) void {
            const holes = tmpl(blk(i).tmpl).holes;
            const ref = holes[hi].ref;
            var first = hi;
            while (first > 0 and holes[first - 1].kind == HOLE_STYLE and holes[first - 1].ref == ref) first -= 1;
            STYLE_BUF.clearRetainingCapacity();
            for (first..hi + 1) |k| {
                const name = slice(holes[k].name);
                const value = blk(i).cells[k].text.items;
                if (!style.keeps(name, value)) {
                    if (DEBUG) if (compile.refused) |f| f("the style declaration", name, value);
                    continue;
                }
                if (STYLE_BUF.items.len > 0) STYLE_BUF.appendSlice(gpa, "; ") catch H.oom();
                STYLE_BUF.appendSlice(gpa, name) catch H.oom();
                STYLE_BUF.appendSlice(gpa, ": ") catch H.oom();
                STYLE_BUF.appendSlice(gpa, value) catch H.oom();
            }
            H.writeStyle(i, ref, &STYLE_BUF);
        }

        // A hole changed in the current raw text group.
        var RAW_DIRTY: bool = false;

        /// Write the text of the raw text group of hole `hi`, its last hole: the texts of the
        /// group's child ops in order, static text from its op, a hole's from its cell
        /// (compile.zig `rawGroup`; docs/BOINK_SPECS.md "Raw text"). `writeHole` checks the
        /// whole text (`endsRaw`).
        fn writeRaw(i: u32, hi: usize) void {
            const holes = tmpl(blk(i).tmpl).holes;
            const h = &holes[hi];
            const own: *const H.Op = @alignCast(@fieldParentPtr("a", h.name));
            const ops = (@as([*]const H.Op, @ptrCast(own)) - h.raw_at)[0..h.raw_n];
            var k = hi + 1;
            for (ops) |*o| k -= @intFromBool(o.code == compile.TEXT_OF);
            STYLE_BUF.clearRetainingCapacity();
            for (ops) |*o| {
                const t = if (o.code == compile.TEXT_OF) cell: {
                    k += 1;
                    break :cell blk(i).cells[k - 1].text.items;
                } else H.strOf(&o.a);
                STYLE_BUF.appendSlice(gpa, t) catch H.oom();
            }
            writeHole(i, h, STYLE_BUF.items, false);
        }

        /// Call a hole and update its cell. `force` writes the output even when the value is the same (mount).
        fn runHole(i: u32, hi: usize, force: bool) void {
            const holes = tmpl(blk(i).tmpl).holes;
            const h = &holes[hi];
            // The hole reads no field the write wrote (read and write sets): its value is the same.
            const skip = SETS and !force and h.deps & DEPS == 0;
            if (DEBUG and skip) DBG_SKIP = true;
            if (h.kind == HOLE_BOOL) {
                if (skip) return;
                const v = callFlag(holeFn(i, h.f, h.name), holeSite(h));
                const cell = &blk(i).cells[hi];
                if (v != cell.flag or (force and (H.mount_writes_false or v))) {
                    cell.flag = v;
                    writeHole(i, h, "", v);
                } else if (@hasDecl(H, "falseHole") and force) {
                    H.falseHole(blk(i).base + h.ref, h);
                }
                return;
            }
            const cell = &blk(i).cells[hi];
            var changed = false;
            if (!skip) {
                const s = callText(holeFn(i, h.f, h.name), holeSite(h));
                const v = slice(&s);
                changed = force or !std.mem.eql(u8, cell.text.items, v);
                if (changed) {
                    cell.text.clearRetainingCapacity();
                    cell.text.appendSlice(gpa, v) catch H.oom();
                }
                H.dropStr(s);
            }
            if (H.style_groups and h.kind == HOLE_STYLE) {
                // One `style` write for the group, after its last hole.
                STYLE_DIRTY = STYLE_DIRTY or changed;
                const last = hi + 1 == holes.len or holes[hi + 1].kind != HOLE_STYLE or holes[hi + 1].ref != h.ref;
                if (last and STYLE_DIRTY) writeStyle(i, hi);
                if (last) STYLE_DIRTY = false;
            } else if (H.output == .html and h.raw_n != 0) {
                // A raw text group: one text write, after its last hole.
                RAW_DIRTY = RAW_DIRTY or changed;
                const last = hi + 1 == holes.len or holes[hi + 1].raw_n == 0 or holes[hi + 1].ref != h.ref;
                if (last and RAW_DIRTY) writeRaw(i, hi);
                if (last) RAW_DIRTY = false;
            } else if (changed) {
                writeHole(i, h, cell.text.items, false);
            }
        }

        /// Mount template `ti` before node `before` (NONE: at the end of the root).
        pub fn mountBlock(ti: u32, parent: u32, kind: Kind, key: []const u8, index: u32, before: u32) u32 {
            sendTemplate(ti);
            const t = tmpl(ti);
            const i = newBlock();
            const cells = gpa.alloc(Cell, t.holes.len) catch H.oom();
            @memset(cells, .{});
            const slots = gpa.alloc(SlotState, t.slots.len) catch H.oom();
            @memset(slots, .{});
            const b = blk(i);
            b.* = .{ .gen = b.gen, .tmpl = ti, .parent = parent, .kind = kind, .index = index, .base = takeBase(ti), .epoch = EPOCH, .live = true, .cells = cells, .slots = slots };
            b.key.appendSlice(gpa, key) catch H.oom();
            LIVE += 1;
            useTemplate(ti, true);
            H.clone(ti, b.base, before);
            if (kind == .item) envPush(index);
            defer if (kind == .item) envPop();
            // The derives first: the holes of the block and its parts read their tables.
            if (t.nderives > 0) runDerives(i, t, true);
            for (0..t.holes.len) |hi| runHole(i, hi, true);
            for (t.handlers, 0..) |*hd, k| H.on(i, hd, @intCast(k));
            for (t.subs, 0..) |*sb, k| H.sub(i, sb, @intCast(k));
            for (0..t.slots.len) |si| mountSlot(i, @intCast(si));
            return i;
        }

        inline fn anchorOf(i: u32, sl: *const Slot) u32 {
            return blk(i).base + sl.ref;
        }

        fn appendKid(i: u32, si: u32, kid: u32) void {
            blk(i).slots[si].kids.append(gpa, kid) catch H.oom();
        }

        fn mountSlot(i: u32, si: u32) void {
            const ti = blk(i).tmpl;
            const sl = &tmpl(ti).slots[si];
            const anchor = anchorOf(i, sl);
            switch (sl.kind) {
                SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => {
                    const keys = callKeys(keysFn(i, sl), site(.keys, sl.keys_deps));
                    if (DEBUG) dbgKeys(keys.items());
                    for (keys.items(), 0..) |*k, n| {
                        var at: u32 = @intCast(n);
                        const key = splitKey(slice(k), &at);
                        appendKid(i, si, mountBlock(sl.child, i, .item, key, at, anchor));
                    }
                    H.dropKeys(keys);
                    _ = watchChanged(i, si, sl);
                    if (BIG) bigEach(i, si);
                },
                SLOT_LAZY => if (LAZY) lazyMount(i, si, sl),
                SLOT_SHOW => {
                    if (callFlag(holeFn(i, sl.text, sl.key), site(.show, sl.deps))) appendKid(i, si, mountBlock(sl.child, i, .part, "", 0, anchor));
                },
                SLOT_SWITCH => {
                    const s = callText(holeFn(i, sl.text, sl.key), site(.@"switch", sl.deps));
                    const key = slice(&s);
                    blk(i).slots[si].key.appendSlice(gpa, key) catch H.oom();
                    const ct = branchTemplate(ti, si, key);
                    H.dropStr(s);
                    // With revival a switch part keeps its key (`mountNew`).
                    appendKid(i, si, mountBlock(ct, i, .part, if (REVIVE) blk(i).slots[si].key.items else "", 0, anchor));
                },
                SLOT_GATE => if (GATES) appendKid(i, si, mountBlock(sl.child, i, .part, "", 0, anchor)),
                // The child form of a derive (`n` 0): its first table, and its child from it.
                compile.DERIVE => if (si >= tmpl(ti).nderives) deriveChild(i, si, null, true),
                SLOT_AWAIT => awaitKey(i, si, sl, false),
                else => {},
            }
        }

        // -------------------------------------------------------------------
        // Await blocks (docs/BOINK_TASK_WRITES.md 4.3, step AW2). An await is a slot, like a
        // remount switch: its state keeps its key, its one kid is the pending part (the
        // slot's child template) or the settled part (an entry of the slot, compiled from the
        // table the task's end gave). At its mount and at each key change the old kid goes
        // (freeing it cancels its task and the task's children: the pending block is their
        // owner), the pending part mounts, and the start box (`branch`) is called with the
        // pending block's handle and the key. The task's end hands the host a table, and the
        // host calls `settle`: only for the live pending block of an await is it compiled and
        // mounted in place of the pending part; any other block means a task that was not
        // canceled, which the check host reports. A part never revives (4.4): a revived
        // pending block would bring its canceled task back.
        // -------------------------------------------------------------------

        /// The key hole of await slot `si` (template slot `sl`) of block `i`: at its mount
        /// (`refresh` false) and when the key changed, the pending part mounts and its task starts.
        noinline fn awaitKey(i: u32, si: u32, sl: *const Slot, refresh: bool) void {
            const s = callText(holeFn(i, sl.text, sl.key), site(.@"await-key", sl.deps));
            defer H.dropStr(s);
            if (DELAY) return delayAwaitKey(i, si, sl, refresh, slice(&s));
            const key = slice(&s);
            const st = &blk(i).slots[si];
            if (refresh and std.mem.eql(u8, st.key.items, key)) {
                if (st.kids.items.len > 0) refreshBlock(st.kids.items[0], null);
                return;
            }
            st.key.clearRetainingCapacity();
            st.key.appendSlice(gpa, key) catch H.oom();
            if (refresh) dropPart(i, si);
            const kid = awaitPart(i, si, sl.child, "", refresh);
            // The task writes nothing (`Io.effects`): the replies and tasks it starts get the
            // empty write set (X2b).
            if (SETS) ACT_DEPS = 0;
            defer if (SETS) {
                ACT_DEPS = compile.ALL;
            };
            var arg = CallArg{ .model = H.box(MODEL), .env = envArg(), .ev = H.rocStr(key), .block = handleOf(kid) };
            // A host with no `startAwait` (the engine's test hosts with no task owners) calls the start box as it is.
            if (@hasDecl(H, "startAwait")) H.startAwait(handleOf(kid), sl.branch, &arg) else H.callErased(sl.branch, @as(*anyopaque, @ptrCast(&MODEL)), &arg);
            if (DEBUG) STAT_AWAITS += 1;
            if (COUNTERS) TOTALS.awaits += 1;
        }

        // -------------------------------------------------------------------
        // Delayed awaits (`delay={ms}`, `View.await_delayed`, RT14; docs/TEMPLATES_DESIGN.md 4.3).
        // In the first `ms` after a start the await shows what it showed before: nothing on its
        // first mount, the part it showed on a restart. The pending block is made at the start
        // and owns the task, but stays dormant (no nodes) out of the slot's `kids`. A settle in
        // that time swaps the part in at once. Else the host's timer (`H.delayTimer`) fills the
        // pending block in at `ms`, in place of the part shown before, and it stays at least
        // `ms` more: a settle in that time waits for the second timer. Each timer names the
        // pending block, so a timer of a block that went, or of an older start, does nothing.
        // -------------------------------------------------------------------

        /// The key of key hole text `s`, and its delay in `ms` (0: none). A delayed await's text
        /// is `DELAY_MARK`, the delay in decimal, `DELAY_MARK`, the key (`compile.DELAY_MARK`).
        fn delayKey(s: []const u8, ms: *u32) []const u8 {
            if (s.len == 0 or s[0] != compile.DELAY_MARK) return s;
            const end = std.mem.indexOfScalarPos(u8, s, 1, compile.DELAY_MARK) orelse return s;
            var v: u64 = 0;
            for (s[1..end]) |c| {
                if (c < '0' or c > '9') break;
                v = @min(v * 10 + (c - '0'), std.math.maxInt(u32));
            }
            ms.* = @intCast(v);
            return s[end + 1 ..];
        }

        /// `awaitKey` on a host with the delayed await, from key hole text `text`.
        fn delayAwaitKey(i: u32, si: u32, sl: *const Slot, refresh: bool, text: []const u8) void {
            var ms: u32 = 0;
            const key = delayKey(text, &ms);
            const st = &blk(i).slots[si];
            if (refresh and std.mem.eql(u8, st.key.items, key)) {
                if (st.kids.items.len > 0) refreshBlock(st.kids.items[0], null);
                return;
            }
            st.key.clearRetainingCapacity();
            st.key.appendSlice(gpa, key) catch H.oom();
            // A new start ends the delayed one before it: its dormant block (and so its task)
            // and a settle that waited for the minimum go; what shows stays.
            delayStop(st);
            var kid: u32 = undefined;
            // A hydration (the start's render of a server page) shows the pending part at once,
            // as the server render did.
            if (ms > 0 and !(HYDRATE and EPOCH <= 1)) {
                // The pending block, dormant: `mountBlock` without its nodes (`wakePending` adds them).
                sendTemplate(sl.child);
                const t = tmpl(sl.child);
                kid = newBlock();
                const cells = gpa.alloc(Cell, t.holes.len) catch H.oom();
                @memset(cells, .{});
                const slots = gpa.alloc(SlotState, t.slots.len) catch H.oom();
                @memset(slots, .{});
                const b = blk(kid);
                b.* = .{ .gen = b.gen, .tmpl = sl.child, .parent = i, .kind = .part, .base = takeBase(sl.child), .epoch = EPOCH, .live = true, .dormant = true, .cells = cells, .slots = slots };
                LIVE += 1;
                useTemplate(sl.child, true);
                st.delay = .{ .cur = kid, .phase = 1, .ms = ms };
                H.delayTimer(handleOf(kid), ms);
            } else {
                if (refresh) dropPart(i, si);
                kid = awaitPart(i, si, sl.child, "", refresh);
            }
            // As `awaitKey`: the task writes nothing, its replies and tasks get the empty write set.
            if (SETS) ACT_DEPS = 0;
            defer if (SETS) {
                ACT_DEPS = compile.ALL;
            };
            var arg = CallArg{ .model = H.box(MODEL), .env = envArg(), .ev = H.rocStr(key), .block = handleOf(kid) };
            if (@hasDecl(H, "startAwait")) H.startAwait(handleOf(kid), sl.branch, &arg) else H.callErased(sl.branch, @as(*anyopaque, @ptrCast(&MODEL)), &arg);
            if (DEBUG) STAT_AWAITS += 1;
            if (COUNTERS) TOTALS.awaits += 1;
        }

        /// Fill dormant pending block `i` of await slot `sl` of block `p` in: its nodes before
        /// the slot's anchor, its holes, handlers, subscriptions and slots (`mountBlock`'s rest).
        fn wakePending(p: u32, sl: *const Slot, i: u32) void {
            const t = tmpl(sl.child);
            const b = blk(i);
            b.dormant = false;
            b.epoch = EPOCH;
            H.clone(sl.child, b.base, anchorOf(p, sl));
            // The part reads with the env of the await's block.
            setEnv(p);
            if (t.nderives > 0) runDerives(i, t, true);
            for (0..t.holes.len) |hi| runHole(i, hi, true);
            for (t.handlers, 0..) |*hd, k| H.on(i, hd, @intCast(k));
            for (t.subs, 0..) |*sb, k| H.sub(i, sb, @intCast(k));
            for (0..t.slots.len) |si| mountSlot(i, @intCast(si));
        }

        /// The delayed start of slot state `st` ends: its dormant block and a waiting table go.
        fn delayStop(st: *SlotState) void {
            const d = st.delay;
            st.delay = .{};
            if (d.phase == 1) freeBlock(d.cur);
            if (d.table) |t| dropTable(t);
        }

        /// The await slot of block `p` whose running delayed start has pending block `i`.
        fn delaySlot(p: u32, i: u32) ?u32 {
            for (blk(p).slots, tmpl(blk(p).tmpl).slots, 0..) |*st, *sl, k| {
                if (sl.kind == SLOT_AWAIT and st.delay.phase != 0 and st.delay.cur == i) return @intCast(k);
            }
            return null;
        }

        /// The host's timer of a delayed await (`H.delayTimer`) for pending block handle `bh`
        /// is due. The delay ended: the pending part shows in place of the part shown before,
        /// and the minimum starts. The minimum ended: a settle that waited mounts now. True
        /// when there are ops to apply; false for a block that went or an older start.
        pub fn delayFire(bh: Handle) bool {
            if (!DELAY) @compileError("delayFire: a host without `delayTimer`");
            const i = liveBlock(bh) orelse return false;
            const p = blk(i).parent;
            if (p == NONE) return false;
            const si = delaySlot(p, i) orelse return false;
            const st = &blk(p).slots[si];
            switch (st.delay.phase) {
                1 => {
                    STAT_CALLS = 0;
                    if (COUNTERS) {
                        TOTALS.updates += 1;
                        LAST = TOTALS;
                    }
                    dropPart(p, si);
                    wakePending(p, &tmpl(blk(p).tmpl).slots[si], i);
                    appendKid(p, si, introOf(i));
                    st.delay.phase = 2;
                    H.delayTimer(bh, st.delay.ms);
                    return true;
                },
                2 => {
                    const t = st.delay.table orelse {
                        st.delay.phase = 3;
                        return false;
                    };
                    st.delay = .{};
                    settleIn(p, si, t);
                    return true;
                },
                else => return false,
            }
        }

        /// `settle` on a host with the delayed await. The pending block of a delayed start is
        /// dormant (phase 1: it goes, the part replaces what shows), shows in its minimum
        /// (phase 2: the part waits for `delayFire`), or showed `ms` (phase 3: as `settle`).
        fn delaySettle(bh: Handle, t: RocTemplate) bool {
            const i = liveBlock(bh) orelse return staleSettle(t);
            const p = blk(i).parent;
            if (blk(i).kind != .part or p == NONE) return staleSettle(t);
            const si: u32 = for (blk(p).slots, tmpl(blk(p).tmpl).slots, 0..) |*st, *sl, k| {
                if (sl.kind == SLOT_AWAIT and sl.child == blk(i).tmpl and ((st.kids.items.len > 0 and st.kids.items[0] == i) or (st.delay.phase != 0 and st.delay.cur == i))) break @intCast(k);
            } else return staleSettle(t);
            if (t.ops.items().len < 2) H.fail("engine: a settled table without its part");
            const st = &blk(p).slots[si];
            if (st.delay.phase != 0 and st.delay.cur == i) switch (st.delay.phase) {
                1 => delayStop(st),
                2 => {
                    if (st.delay.table) |old| dropTable(old);
                    st.delay.table = t;
                    return true;
                },
                else => st.delay = .{},
            };
            settleIn(p, si, t);
            return true;
        }

        /// The end of `settle`: settled table `t` replaces the part of await slot `si` of block `p`.
        fn settleIn(p: u32, si: u32, t: RocTemplate) void {
            STAT_CALLS = 0;
            if (DEBUG) STAT_SETTLES += 1;
            if (COUNTERS) {
                TOTALS.settles += 1;
                TOTALS.updates += 1;
                LAST = TOTALS;
            }
            dropPart(p, si);
            const ct = settledPart(blk(p).tmpl, si, t);
            setEnv(p);
            _ = awaitPart(p, si, ct, std.mem.asBytes(&t), true);
            if (DEBUG) STAT_SETTLE_CALLS = STAT_CALLS;
        }

        /// Mount template `ct` as the part of await slot `si` of block `i`: the pending part
        /// (`key` empty) or a settled part (`key` its table); a mount by a refresh or a settle
        /// plays its intro, and none revives.
        fn awaitPart(i: u32, si: u32, ct: u32, key: []const u8, intro: bool) u32 {
            const id = mountBlock(ct, i, if (key.len > 0) .settled else .part, key, 0, anchorOf(i, &tmpl(blk(i).tmpl).slots[si]));
            appendKid(i, si, id);
            return if (intro) introOf(id) else id;
        }

        /// Await starts and settles that the engine took, for the check host's tests.
        pub var STAT_AWAITS: u32 = 0;
        pub var STAT_SETTLES: u32 = 0;
        /// The hole calls of the last settle (debug): the holes of the settled part only.
        pub var STAT_SETTLE_CALLS: u32 = 0;

        /// The end of an await's task (`roc_settle`): table `t` (owned) of the settled part,
        /// for the await whose pending part is block handle `bh`. When `bh` is the live
        /// pending block of an await, the pending block is freed and the part mounts in its
        /// place, from an entry of the slot (`settledPart`; its op 0, the render closure, is
        /// not mounted): only its holes are called. The part's block keeps `t` in its `key`
        /// (`tableOf`): its holes call the ops of `t` (`childOp`), and its free drops `t`.
        /// Else `t` is dropped and the check host reports it: a task whose block went was not
        /// canceled. False then.
        pub noinline fn settle(bh: Handle, t: RocTemplate) bool {
            if (DELAY) return delaySettle(bh, t);
            const i = liveBlock(bh) orelse return staleSettle(t);
            const p = blk(i).parent;
            if (blk(i).kind != .part or p == NONE) return staleSettle(t);
            const ti = blk(p).tmpl;
            const si = for (blk(p).slots, tmpl(ti).slots, 0..) |*st, *sl, k| {
                if (sl.kind == SLOT_AWAIT and sl.child == blk(i).tmpl and st.kids.items.len > 0 and st.kids.items[0] == i) break k;
            } else return staleSettle(t);
            if (t.ops.items().len < 2) H.fail("engine: a settled table without its part");
            STAT_CALLS = 0;
            if (DEBUG) STAT_SETTLES += 1;
            if (COUNTERS) {
                TOTALS.settles += 1;
                TOTALS.updates += 1;
                LAST = TOTALS;
            }
            // The pending part goes first: its free can evict an unused entry, maybe the one
            // this settle finds.
            dropPart(p, @intCast(si));
            const ct = settledPart(ti, @intCast(si), t);
            // The part reads with the env of the await's block.
            setEnv(p);
            _ = awaitPart(p, @intCast(si), ct, std.mem.asBytes(&t), true);
            if (DEBUG) STAT_SETTLE_CALLS = STAT_CALLS;
            return true;
        }

        /// The template of the part of settled table `t` in await slot `si` of template `ti`
        /// (AW2c): the entry of the slot compiled from a table of the same shape (op codes and
        /// static texts, `sameShape`), else a new one (`partEntry`). The key of the entry is a
        /// hash of the shape, so the parts of one slot (in each item, say) spread over the
        /// buckets. An entry lives as a switch branch's: unused when no block shows it, freed
        /// past UNUSED_MAX unused entries (`evict`). It keeps its own reference to the table it
        /// was compiled from, so the free of that table's block does not free it.
        fn settledPart(ti: u32, si: u32, t: RocTemplate) u32 {
            const ops = t.ops.items();
            var h: u32 = 2166136261;
            for (ops[1..]) |*o| {
                h = (h ^ o.code) *% 16777619;
                for (slice(&o.a)) |c| h = (h ^ c) *% 16777619;
                for (slice(&o.b)) |c| h = (h ^ c) *% 16777619;
            }
            const key = std.mem.asBytes(&h);
            // The entries of the slot with this key, as `findEntry`: one of the same shape.
            if (BUCKETS.len > 0) {
                var v = BUCKETS[hashOf(ti, si, key) & (BUCKETS.len - 1)];
                while (v != 0) : (v = SWITCH.items[v - 1].next) {
                    const e = &SWITCH.items[v - 1];
                    if (e.tmpl == ti and e.slot == si and std.mem.eql(u8, e.key, key) and sameShape(e.lowered.ops.items(), ops)) return e.child;
                }
            }
            return partEntry(ti, si, key, t);
        }

        noinline fn staleSettle(t: RocTemplate) bool {
            dropTable(t);
            if (DEBUG and CHECK and begin()) say("await: a settle reached a block that is not the pending part of an await: its task was not canceled when the block went or its key changed\n");
            return false;
        }

        /// The render law of a page with await blocks (BOINK_TASK_WRITES 4.3, Q5), for a
        /// check host: `static` is the static render in law mode (each await part between the
        /// bytes 2 and 3, the pending part). Each such part is the next await of the live
        /// tree (in document order): a settled one is replaced by the render of its table's
        /// op 0 at its env (the part as of the model now), a pending one keeps its render;
        /// the awaits inside either are the ones after it. The marks go. The host compares
        /// the live view with `out`, so a settled block is checked against its op 0.
        pub fn lawPage(static: []const u8, out: *std.ArrayList(u8)) void {
            if (!DEBUG) @compileError("lawPage: a host without `debug`");
            var kids: std.ArrayList(u32) = .empty;
            defer kids.deinit(gpa);
            if (rootBlock()) |r| awaitsOf(r, &kids);
            const calls = STAT_CALLS;
            defer STAT_CALLS = calls;
            var at: usize = 0;
            var k: usize = 0;
            lawSpan(static, &at, kids.items, &k, out);
        }

        /// The render law of a page with lazy eaches (WN3), for a check host: `page` is the law
        /// render, in which every place of each lazy each is between the bytes 0x16 and 0x18, a
        /// row after each 0x17 (`View.render_law`). The rows that the live lazy slots do not
        /// mount go, and the marks go: what `View.ranged` does with the hosts' ranges, in place.
        pub fn lawLazy(page: *std.ArrayList(u8)) void {
            if (!DEBUG or !LAZY) @compileError("lawLazy: a host without `debug` and `lazy`");
            var ranges: std.ArrayList([3]u64) = .empty;
            defer ranges.deinit(gpa);
            if (rootBlock()) |r| lawRanges(r, &ranges);
            // For each open lazy each: its range ({0, 0, 0} when it is in a row that is cut), the
            // places seen, whether the row at hand is kept.
            const Open = struct { r: [3]u64, at: u64, keep: bool };
            var open: std.ArrayList(Open) = .empty;
            defer open.deinit(gpa);
            var k: usize = 0;
            var all = true;
            const b = page.items;
            var w: usize = 0;
            for (b) |c| {
                switch (c) {
                    0x16 => {
                        const r = if (all and k < ranges.items.len) ranges.items[k] else [3]u64{ 0, 0, 0 };
                        if (all) k += 1;
                        open.append(gpa, .{ .r = r, .at = 0, .keep = false }) catch H.oom();
                        all = false;
                    },
                    0x17 => if (open.items.len > 0) {
                        const f = &open.items[open.items.len - 1];
                        f.keep = (f.at >= f.r[0] and f.at < f.r[1]) or f.at + 1 == f.r[2];
                        f.at += 1;
                        all = lawKept(open.items);
                    },
                    0x18 => if (open.items.len > 0) {
                        _ = open.pop();
                        all = lawKept(open.items);
                    },
                    else => if (all) {
                        b[w] = c;
                        w += 1;
                    },
                }
            }
            page.shrinkRetainingCapacity(w);
        }

        fn lawKept(open: anytype) bool {
            for (open) |f| if (!f.keep) return false;
            return true;
        }

        /// The places `{start, end, pin + 1}` of each lazy slot under block `i`, in document order.
        fn lawRanges(i: u32, out: *std.ArrayList([3]u64)) void {
            for (blk(i).slots, tmpl(blk(i).tmpl).slots) |*st, *sl| {
                if (sl.kind == SLOT_LAZY) if (st.lazy) |lz| out.append(gpa, .{ lz.at, lz.to, if (lz.pin == NONE) 0 else @as(u64, lz.pin) + 1 }) catch H.oom();
                for (st.kids.items) |kid| lawRanges(kid, out);
            }
        }

        /// The kids of the await slots under block `i`, in document order.
        fn awaitsOf(i: u32, out: *std.ArrayList(u32)) void {
            for (blk(i).slots, tmpl(blk(i).tmpl).slots) |*st, *sl| {
                // A delayed await that shows nothing yet (RT14): its span renders nothing.
                if (DELAY and sl.kind == SLOT_AWAIT and st.kids.items.len == 0) out.append(gpa, NONE) catch H.oom();
                for (st.kids.items) |kid| {
                    if (sl.kind == SLOT_AWAIT) out.append(gpa, kid) catch H.oom();
                    awaitsOf(kid, out);
                }
            }
        }

        /// Move `at.*` past the byte 3 that closes the span it is in.
        inline fn lawSkip(s: []const u8, at: *usize) void {
            var depth: usize = 1;
            while (at.* < s.len and depth > 0) : (at.* += 1) {
                if (s[at.*] == 2) depth += 1;
                if (s[at.*] == 3) depth -= 1;
            }
        }

        /// Copy `s` from `at.*` to its end or to the byte 3 that closes the span it is in.
        fn lawSpan(s: []const u8, at: *usize, kids: []const u32, k: *usize, out: *std.ArrayList(u8)) void {
            while (at.* < s.len) {
                const c = s[at.*];
                at.* += 1;
                if (c == 3) return;
                if (c != 2) {
                    out.append(gpa, c) catch H.oom();
                    continue;
                }
                const kid: ?u32 = if (k.* < kids.len) kids[k.*] else null;
                k.* += 1;
                if (DELAY and kid != null and kid.? == NONE) {
                    lawSkip(s, at);
                    continue;
                }
                const entry = if (kid) |x| TMPLS.items[blk(x).tmpl].entry else NONE;
                if (entry == NONE) {
                    lawSpan(s, at, kids, k, out);
                    continue;
                }
                // A settled part: skip the pending render, put the render of op 0 in its place.
                lawSkip(s, at);
                setEnv(kid.?);
                const r = callText(tableOf(blk(kid.?).key.items).ops.items()[0].text, NO_SITE);
                defer H.dropStr(r);
                var j: usize = 0;
                lawSpan(slice(&r), &j, kids, k, out);
            }
        }

        // -------------------------------------------------------------------
        // Derived values (docs/BOINK_CONSOLIDATE.md 11.2, step K1). A derive (op DERIVE,
        // `n` 1) is a function of the model with a cached value. Its block keeps its
        // table: op 0 the next derive (it holds the value), ops 1.. its readers (closures
        // over the value). At mount, and at each refresh whose write meets its read set
        // (before any hole of the block), the engine calls `branch` of op 0: `[]` means the
        // same value (the old table stays, no allocation); a new table replaces the old one,
        // and the place of the derive joins the write (`joinWrite`), so only its readers
        // wake. A reader is a hole or `show` flag with the mark (derive, reader) in `n`.
        // -------------------------------------------------------------------

        /// Call derive function `f` with the model: a table, which the caller owns.
        fn callTable(f: Callable) RocTemplate {
            var arg = holeArg();
            var t: RocTemplate = undefined;
            H.callErased(f, &t, &arg);
            return t;
        }

        /// Drop a table (on replace and on block free): the op list and, through each op's
        /// `on_drop`, the value its closures hold.
        fn dropTable(t: RocTemplate) void {
            if (@hasDecl(H, "dropTable")) H.dropTable(t) else if (@hasDecl(RocTemplate, "decref")) t.decref(H.roc_host) else H.fail("engine: a host with no table drop");
        }

        /// A table kept as the bytes of a `key` (no allocation type of its own: smaller
        /// wasm): a derive slot's in its state (a derive has no key), a settled await part's
        /// in its block (a part has no key; `settle`).
        fn tableOf(key: []const u8) RocTemplate {
            return std.mem.bytesToValue(RocTemplate, key[0..@sizeOf(RocTemplate)]);
        }

        fn setTable(st: *SlotState, t: RocTemplate) void {
            st.key.clearRetainingCapacity();
            st.key.appendSlice(gpa, std.mem.asBytes(&t)) catch H.oom();
        }

        /// A malformed derive: a table that is not `[]` and does not start with the next
        /// derive, or a reader with no derive above it, of a derive that is not there, or
        /// past the table of its derive. One message (each string is wasm data).
        noinline fn badDerive() noreturn {
            H.fail("engine: a bad derive table or reader");
        }

        /// The derives `ds` of block `i`, in op order. At its mount (`mount`): every table.
        /// At a refresh: those whose read set the write meets; `[]` keeps the old table, a new
        /// one replaces it and the place joins the write.
        noinline fn runDerives(i: u32, t: *const Tmpl, mount: bool) void {
            for (t.slots[0..t.nderives], 0..) |*d, si| {
                if (!mount and SETS and d.deps & DEPS == 0) {
                    // The check host calls it again after the refresh (`verifyDerive`).
                    if (DEBUG) DBG_SKIP = true;
                    continue;
                }
                if (!nextTable(i, &blk(i).slots[si], d, mount)) continue;
                if (SETS and !mount) joinWrite(d.keys_deps);
            }
        }

        /// A derive changed: its place (a write set) joins the write of this refresh. The
        /// one place where a write grows during a refresh. `DEPS` and `KDEPS` are read bits
        /// here, so this is a `|` of masks; with H3's set ids in `DEPS`
        /// (docs/BOINK_CONSOLIDATE.md 12.6) it becomes `Compiler.joinSets`.
        fn joinWrite(place: u64) void {
            const m = Compiler.writeMask(place);
            DEPS |= m;
            KDEPS |= m;
        }

        /// The op whose `a` is `name` (`Hole.name` and `Slot.key` point into their op).
        inline fn opOf(name: *const RocStr) *const H.Op {
            return @alignCast(@fieldParentPtr("a", name));
        }

        /// The text function of a hole, a `show` flag, or the key of a switch, an await or a
        /// selection: its own `f`, or, when its op (`name` is the op's `a`) has a reader mark, the
        /// text of its reader in its derive's table.
        inline fn holeFn(i: u32, f: Callable, name: *const RocStr) Callable {
            const n = opOf(name).n;
            return if (n >> compile.READER_SHIFT == 0) f else readerOp(i, n, name).text;
        }

        /// The keys function of each slot `sl` of block `i`: its own, or its reader's (IT2).
        fn keysFn(i: u32, sl: *const Slot) Callable {
            const n = opOf(sl.key).n;
            return if (n >> compile.READER_SHIFT == 0) sl.keys else readerOp(i, n, sl.key).keys;
        }

        /// The reader op of the op with `n` (its mark, `compile.READER_SHIFT`) and `a` `name`, in
        /// block `i`. CHILD_READER: a hole of the child of a derive (`childOp`). Else op `reader`
        /// of the table of derive `derive` of the block with derives that is `level` such blocks
        /// above the first one at or above `i`.
        noinline fn readerOp(i: u32, n: u32, name: *const RocStr) *const H.Op {
            if (n == compile.CHILD_READER) return childOp(i, name);
            const m = n >> compile.READER_SHIFT;
            var level = m >> 12;
            var at = i;
            while (true) : (at = blk(at).parent) {
                if (tmpl(blk(at).tmpl).nderives > 0) {
                    if (level == 0) break;
                    level -= 1;
                }
                if (blk(at).parent == NONE) badDerive();
            }
            // Derive `d` is slot `d` (the derives are the first slots); 0 in the mark is none.
            const d = (m >> 8 & 0xF) -% 1;
            if (d >= tmpl(blk(at).tmpl).nderives) badDerive();
            const ops = tableOf(blk(at).slots[d].key.items).ops.items();
            const j = m & 0xFF;
            if (j == 0 or j >= ops.len) badDerive();
            return &ops[j];
        }

        // The child form (`View.computed`, op DERIVE with `n` 0, step K2). The derive is a slot;
        // its child is the ops of its table after op 0, compiled at run time as a switch
        // branch is, into an entry of the slot (`childTemplate`): at the mount of the slot,
        // and for a table with a new shape. The engine marks the reader ops of the table it
        // compiles from (CHILD_READER), so a hole of the child calls the same op of the
        // current table (`childOp`), and the child of a later table with the same shape
        // (`sameShape`) keeps its nodes. A changed value refreshes the child with every hole
        // called (`refreshEvery`); its holes that name no labels read DERIVE_PLACE, so a write
        // that does not change the value calls none of them. A new shape mounts the child again.

        /// The next table of derive slot `sl` of block `i` with state `st`: at its mount its
        /// first table; at a refresh the table that op 0 of the current one gives, `[]` (false:
        /// the old table stays) or a new one, which replaces the old. A table that is not `[]`
        /// has op 0 the next derive, then its readers (`n` 1) or child (`n` 0). A derive with
        /// DERIVE_NEW (IT2) calls its own function at each run, and a derive with a reader mark
        /// its reader's `branch` (an inner list made from an outer item). The one place both
        /// derive forms step their table (`runDerives`, `deriveChild`).
        noinline fn nextTable(i: u32, st: *SlotState, sl: *const Slot, mount: bool) bool {
            const n = opOf(sl.key).n;
            const own = if (n >> compile.READER_SHIFT == 0) sl.branch else readerOp(i, n, sl.key).branch;
            const nt = callTable(if (mount or n & compile.DERIVE_NEW != 0) own else tableOf(st.key.items).ops.items()[0].branch);
            const ops = nt.ops.items();
            if (!mount and ops.len == 0) {
                dropTable(nt);
                return false;
            }
            if (ops.len < 2 or ops[0].code != compile.DERIVE) badDerive();
            if (!mount) dropTable(tableOf(st.key.items));
            setTable(st, nt);
            return true;
        }

        /// The child of table `y` keeps the template compiled from table `x` (`childTemplate`):
        /// the same ops after op 0 (code, `a`, `b`, and `n` but for a reader op marked in `x`),
        /// and each one an element, a text, a hole, a `show` flag or a scope, whose functions
        /// `childOp` looks up in the current table. A list, switch, handler, subscription or
        /// derive keeps functions of the table it was compiled from: a new table mounts it again.
        fn sameShape(x: []const H.Op, y: []const H.Op) bool {
            if (x.len != y.len) return false;
            for (x[1..], y[1..]) |*p, *q| {
                const c = q.code;
                if (!keepsShape(c)) return false;
                if (p.code != c or (p.n != q.n and p.n != compile.CHILD_READER) or !compile.sameStr(slice(&p.a), slice(&q.a)) or !compile.sameStr(slice(&p.b), slice(&q.b))) return false;
            }
            return true;
        }

        /// The template of the child of table `t` (ops 1..) of derive slot `si` of template
        /// `ti`: a new entry, which keeps a reference to `t` (`partEntry`).
        noinline fn childTemplate(ti: u32, si: u32, t: RocTemplate) u32 {
            evict();
            if (SETS) Compiler.IN_DERIVE = true;
            defer if (SETS) {
                Compiler.IN_DERIVE = false;
            };
            return partEntry(ti, si, "", t);
        }

        /// A new entry of slot `si` of template `ti` and `key` for the part of table `t` (ops
        /// 1..: a derive child, a settled await part), which keeps a reference to `t`. Its
        /// reader ops get the mark CHILD_READER, so a hole calls the same op of the table of
        /// its block (`childOp`), and a later table of the same shape (`sameShape`) can use
        /// the entry.
        noinline fn partEntry(ti: u32, si: u32, key: []const u8, t: RocTemplate) u32 {
            for (t.ops.items()) |*o| {
                if (isChildReader(o.code)) @constCast(o).n = compile.CHILD_READER;
            }
            if (@hasDecl(RocTemplate, "incref")) t.incref(1);
            return addEntry(ti, si, key, t, 1);
        }

        /// The reader op of op `name` of a part compiled from a table (`partEntry`), for block
        /// `i` of the part: the same op of the current table of the part. The root block
        /// of the part is the one whose template is an entry of a derive or await slot. A
        /// derive child's table is its derive's, in the block above; a settled await part
        /// keeps its own (`settle`).
        noinline fn childOp(i: u32, name: *const RocStr) *const H.Op {
            var at = i;
            while (true) : (at = blk(at).parent) {
                const id = TMPLS.items[blk(at).tmpl].entry;
                if (blk(at).kind == .settled or (id != NONE and tmpl(SWITCH.items[id].tmpl).slots[SWITCH.items[id].slot].kind == compile.DERIVE)) break;
                if (blk(at).parent == NONE) badDerive();
            }
            const e = &SWITCH.items[TMPLS.items[blk(at).tmpl].entry];
            const j = (@intFromPtr(opOf(name)) - @intFromPtr(e.lowered.ops.items().ptr)) / @sizeOf(H.Op);
            const ops = tableOf(if (blk(at).kind == .settled) blk(at).key.items else blk(blk(at).parent).slots[e.slot].key.items).ops.items();
            if (j >= ops.len) badDerive();
            return &ops[j];
        }

        /// The child form of derive slot `si` of block `i`: at its mount (`mount`), its first
        /// table and its child; at a refresh whose write met its read set, the same value
        /// refreshes the child as any part, and a new value gives the new table and its child:
        /// with every hole called when it has the same shape, else mounted again.
        noinline fn deriveChild(i: u32, si: u32, on: ?u32, mount: bool) void {
            const ti = blk(i).tmpl;
            const sl = &tmpl(ti).slots[si];
            // The slot states of a block are their own allocation: a mount does not move them.
            const st = &blk(i).slots[si];
            if (!nextTable(i, st, sl, mount)) return refreshBlock(st.kids.items[0], on);
            const nt = tableOf(st.key.items);
            if (!mount) {
                const kid = st.kids.items[0];
                // The same shape: the child keeps its nodes, and its holes call the new table.
                if (sameShape(SWITCH.items[TMPLS.items[blk(kid).tmpl].entry].lowered.ops.items(), nt.ops.items())) return refreshEvery(kid);
                dropPart(i, si);
            }
            const ct = childTemplate(ti, si, nt);
            if (mount) appendKid(i, si, mountBlock(ct, i, .part, "", 0, anchorOf(i, sl))) else mountPart(i, si, sl, ct, "");
        }

        /// Load error on the check host: a derive reads the place of a later derive (they run
        /// in op order). A release host trusts the order (boink sorts them, K3).
        noinline fn deriveOrder(ds: []const Slot) void {
            for (ds, 0..) |d, k| for (ds[k + 1 ..]) |later| {
                if (d.deps != compile.ALL and d.deps & Compiler.writeMask(later.keys_deps) & ~(@as(u64, 1) << 63) != 0)
                    H.fail("engine: a derive reads the place of a later derive");
            };
        }

        /// Check host: derive slot `k` (state `st`) has a new value after the refresh: the write missed it.
        noinline fn verifyDerive(st: *const SlotState, k: usize) void {
            const n = callTable(tableOf(st.key.items).ops.items()[0].branch);
            const changed = n.ops.items().len != 0;
            dropTable(n);
            if (!changed or !begin()) return;
            say("derived: after the ");
            sayQ(DBG_EVENT);
            say(" write, derive ");
            sayNum(k);
            say(" has a new value, but the write missed its read set: its labels must name each field it reads\n");
        }

        // -------------------------------------------------------------------
        // Refresh (rule 6.6). `on` is the number of origin steps the current scope
        // path matches, or null when the path is not a prefix of the origin path.
        // A step is an `each` item: its key and the handle of its block (index and
        // generation), so an item of another each with the same key, or a new block at
        // the index of a freed one, is not the step (SE1).
        // -------------------------------------------------------------------

        const Step = struct { off: u32, len: u32, id: Handle };
        pub var STEPS: std.ArrayList(Step) = .empty;
        pub var STEP_BYTES: std.ArrayList(u8) = .empty;

        fn stepKey(s: Step) []const u8 {
            return STEP_BYTES.items[s.off .. s.off + s.len];
        }

        /// The scope path of block `i`, root first.
        fn setOrigin(i: u32) void {
            STEPS.clearRetainingCapacity();
            STEP_BYTES.clearRetainingCapacity();
            var at = i;
            while (at != NONE) : (at = blk(at).parent) {
                const b = blk(at);
                if (b.kind == .item) {
                    const off: u32 = @intCast(STEP_BYTES.items.len);
                    STEP_BYTES.appendSlice(gpa, b.key.items) catch H.oom();
                    STEPS.append(gpa, .{ .off = off, .len = @intCast(b.key.items.len), .id = handleOf(at) }) catch H.oom();
                }
            }
            std.mem.reverse(Step, STEPS.items);
        }

        /// The next origin step below the current scope, when the scope is on the origin path.
        fn nextStep(on: ?u32) ?Step {
            const n = on orelse return null;
            return if (n < STEPS.items.len) STEPS.items[n] else null;
        }

        /// The key of the hot item of each `si` of block `i`: the next origin step, when its
        /// block is an item of this each. A sibling each over the same list (other keys or
        /// the same) has none, and refreshes as for a write from outside its items (SE1).
        fn hotKey(i: u32, si: usize, on: ?u32) ?[]const u8 {
            const s = nextStep(on) orelse return null;
            for (blk(i).slots[si].kids.items) |id| if (handleOf(id) == s.id) return stepKey(s);
            return null;
        }

        fn refreshBlock(i: u32, on: ?u32) void {
            if (blk(i).epoch == EPOCH) return;
            const ti = blk(i).tmpl;
            const t = tmpl(ti);
            const item = blk(i).kind == .item;
            if (item) envPush(blk(i).index);
            defer if (item) envPop();
            // A moved item reads with a new env: a gate compares the old model with the
            // same env, so no gate in it applies.
            const moved = GATES and item and blk(i).moved == EPOCH;
            if (moved) GATE_OFF += 1;
            defer if (moved) {
                GATE_OFF -= 1;
            };
            // Before any hole (glitch freedom, 4.1): a changed derive adds its place to the write.
            if (t.nderives > 0) runDerives(i, t, false);
            for (0..t.holes.len) |hi| runHole(i, hi, false);
            for (0..t.slots.len) |si| refreshSlot(i, @intCast(si), on);
        }

        fn refreshSlot(i: u32, si: u32, on: ?u32) void {
            const ti = blk(i).tmpl;
            const sl = &tmpl(ti).slots[si];
            if (SETS and (sl.kind == SLOT_SHOW or sl.kind == SLOT_SWITCH or sl.kind == compile.DERIVE or sl.kind == SLOT_AWAIT) and sl.deps & DEPS == 0) {
                // The flag, key or derive reads no written field: the part, branch or value stays as it is.
                if (DEBUG) DBG_SKIP = true;
                const kids = blk(i).slots[si].kids.items;
                if (kids.len > 0) refreshBlock(kids[0], on);
                return;
            }
            switch (sl.kind) {
                SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => reconcile(i, si, sl, on),
                SLOT_LAZY => if (LAZY) reconcile(i, si, sl, on),
                SLOT_SHOW => {
                    const kids = blk(i).slots[si].kids.items;
                    const v = callFlag(holeFn(i, sl.text, sl.key), site(.show, sl.deps));
                    if (v and kids.len > 0) {
                        refreshBlock(kids[0], on);
                    } else if (v) {
                        mountPart(i, si, sl, sl.child, "");
                    } else dropPart(i, si);
                },
                SLOT_SWITCH => {
                    const s = callText(holeFn(i, sl.text, sl.key), site(.@"switch", sl.deps));
                    const key = slice(&s);
                    const st = &blk(i).slots[si];
                    if (std.mem.eql(u8, st.key.items, key)) {
                        if (st.kids.items.len > 0) refreshBlock(st.kids.items[0], on);
                    } else {
                        dropPart(i, si);
                        const st2 = &blk(i).slots[si];
                        st2.key.clearRetainingCapacity();
                        st2.key.appendSlice(gpa, key) catch H.oom();
                        const ct = branchTemplate(ti, si, key);
                        // With revival a switch part keeps its key: a branch comes back only for its own key.
                        mountPart(i, si, sl, ct, if (REVIVE) key else "");
                    }
                    H.dropStr(s);
                },
                SLOT_GATE => if (GATES) {
                    const kid = blk(i).slots[si].kids.items[0];
                    if (gateOn() and partEqual(sl.diff)) {
                        gateSkip(kid);
                        return;
                    }
                    refreshBlock(kid, on);
                },
                compile.DERIVE => if (si >= tmpl(ti).nderives) deriveChild(i, si, on, false),
                SLOT_AWAIT => awaitKey(i, si, sl, true),
                else => {},
            }
        }

        // -------------------------------------------------------------------
        // Gates (docs/gpu/improve-A-model.md 1.4). After a full write, with the model
        // from before the write kept by the host (`H.gateReady`, `H.beforeRef`), a gated
        // each compares its list in the old and the new model: an equal list is not
        // reconciled (no keys call), and a changed one refreshes only the kept items that
        // changed. A gated part refreshes only when it changed. Not in a moved item
        // (`GATE_OFF`). Apps without a gate keep no model and pay nothing.
        // -------------------------------------------------------------------

        /// True when some template has a gate: then a full write keeps the model before it.
        pub var HAS_GATE: bool = false;
        /// Moved items around the block being refreshed.
        pub var GATE_OFF: u32 = 0;

        fn gateOn() bool {
            return GATES and H.gateReady() and WRITE == .full and GATE_OFF == 0;
        }

        /// Call gate `f` with the model before and after the write, the env and `map`
        /// (the old index of each new item, or empty). The caller drops the result.
        fn callDiff(f: Callable, map: []const u64) BoolList {
            H.increfBefore();
            H.increfModel(MODEL);
            const m: EnvList = if (map.len == 0) .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 } else EnvList.fromSlice(map, H.roc_host);
            var arg = PairArg{ .old = H.beforeModel(), .new = H.box(MODEL), .env = envArg(), .map = m };
            var out: BoolList = undefined;
            H.callErased(f, &out, &arg);
            return out;
        }

        /// The part of a gate is equal in the old and the new model.
        fn partEqual(f: Callable) bool {
            const r = callDiff(f, &.{});
            defer r.decref(H.roc_host);
            return r.len() == 0;
        }

        /// A gate skipped block `i`: the debug check verifies it (`.gate`).
        fn gateSkip(i: u32) void {
            if (!DEBUG or !GATES) return;
            blk(i).skipped = EPOCH;
            DBG_SKIP = true;
        }

        /// The kind of the last write (rule 4.6). `select`: the select mode of `on_select`
        /// (it writes the selection, so it changed no list an `each` shows): the refresh
        /// skips the keys holes and the items off the origin path (`compile.zig` clears
        /// the quiet bit of every other handler, W7, C4c). `shape`: it changed no item that stays in a list
        /// (`on_shape`), so the refresh reconciles each list and skips the kept items
        /// off the origin path.
        pub const Write = enum { full, select, shape };
        pub var WRITE: Write = .full;

        /// The fields the write of this refresh wrote (read and write sets, docs/TEMPLATES_DESIGN.md
        /// 5.11): a hole, flag, key or keys hole whose read set misses them is not called.
        /// ALL for a reply, a task write, a subscription and a template without sets.
        pub var DEPS: u64 = compile.ALL;
        /// The write set (a set id, not read bits) of the replies and tasks that the running
        /// acts start: the label scope of the handler (`Handler.reply`), or all. A host
        /// keeps it with each pending reply and makes the mask when the reply is applied
        /// (`Compiler.writeMask`), so a read path that a branch brought in the meantime
        /// is woken too (W2).
        pub var ACT_DEPS: u64 = compile.ALL;
        /// W6: the write set (a set id) of the running handler (0 for a subscription, a reply or
        /// a task write). `refreshAll` makes `KDEPS` from it.
        pub var WPATHS: u64 = 0;
        /// W6: the read bits a write wakes in the keys of a stored each: those of `WPATHS`
        /// less the lists its item labels keep, at any item depth (W7). `DEPS` itself when
        /// the write has no item path.
        pub var KDEPS: u64 = compile.ALL;

        /// The read bits that wake the keys of each `sl`: `KDEPS` for a stored each (an
        /// item label keeps its list, W6), else `DEPS`.
        fn keysDeps(sl: *const Slot) u64 {
            return if (sl.stored) KDEPS else DEPS;
        }

        // The old selected key, while `watchChanged` reports a change of a selection.
        pub var SEL_OLD: std.ArrayList(u8) = .empty;

        /// True when the watch of an each changed. An each with a selection: call its
        /// selected key hole and keep the new value; SEL_OLD has the old value.
        fn watchChanged(i: u32, si: u32, sl: *const Slot) bool {
            if (LAZY and sl.kind == SLOT_LAZY) return lazyWatch(i, si, sl);
            if (sl.kind != SLOT_EACH_SEL and sl.kind != SLOT_EACH_DEPS) return false;
            if (SETS and sl.deps & DEPS == 0) return false;
            // An `each_with`: the write reaches the shared state its items read (all when
            // unlabelled), so every item refreshes, after an item write too (C2). No hole call.
            if (sl.kind == SLOT_EACH_DEPS) return true;
            const s = callText(holeFn(i, sl.text, sl.key), site(.select, sl.deps));
            defer H.dropStr(s);
            const st = &blk(i).slots[si];
            if (std.mem.eql(u8, st.key.items, slice(&s))) return false;
            SEL_OLD.clearRetainingCapacity();
            SEL_OLD.appendSlice(gpa, st.key.items) catch H.oom();
            st.key.clearRetainingCapacity();
            st.key.appendSlice(gpa, slice(&s)) catch H.oom();
            return true;
        }

        /// True when item key `k` is the old or the new selected key. These items refresh fully.
        fn inFan(fan: bool, old: []const u8, i: u32, si: u32, k: []const u8) bool {
            return fan and (std.mem.eql(u8, k, old) or std.mem.eql(u8, k, blk(i).slots[si].key.items));
        }

        /// Keyed reconcile of an `each`: remove gone keys, mount new keys, move the
        /// items that are not on the LIS, then refresh the items the rule selects.
        /// A select write did not change the list: only the hot item and the old and
        /// new selected items refresh, and the keys hole is not called. A shape write
        /// did not change the kept items: they refresh only when hot or selected.
        /// When a write reaches the shared state of an `each_with`, all items refresh,
        /// after any kind of write: the items read it.
        fn reconcileKeys(i: u32, si: u32, sl: *const Slot, on: ?u32) void {
            const apply = editsApply(sl);
            // The reports are of the outermost each that shows the list: the eaches in its
            // items whose keys read it (an inner list of its items) refresh as for any write.
            const outer_edits = EDITS;
            if (nestsEdits(sl)) EDITS = 0;
            defer EDITS = outer_edits;
            // A lazy each (WN): its header first (the length, the edges, the key at the pinned
            // place and the selection), when the write can reach it or the range moved.
            const lazy = LAZY and sl.kind == SLOT_LAZY;
            const moved_range = lazy and RANGE_MOVE;
            if (lazy) LAZY_HEADED = moved_range or !SETS or sl.deps & DEPS != 0 or sl.keys_deps & keysDeps(sl) != 0;
            if (lazy and LAZY_HEADED) lazyHead(i, si, sl);
            const changed = watchChanged(i, si, sl);
            const all = changed and (sl.kind == SLOT_EACH_DEPS or (lazy and blk(i).slots[si].lazy.?.flags & 1 != 0));
            const fan = changed and (sl.kind == SLOT_EACH_SEL or (lazy and blk(i).slots[si].lazy.?.flags & 1 == 0));
            // A nested `each_sel` sets SEL_OLD again, so keep the old key of this one.
            const sel_old: []u8 = if (fan) gpa.dupe(u8, SEL_OLD.items) catch H.oom() else &.{};
            defer if (fan) gpa.free(sel_old);
            // Only the item that holds the write can have changed. Other items read only their own item.
            // After a drop self none changed: the writer is gone, or it removed nothing.
            const hot: ?[]const u8 = if (DROP_BLK == i and DROP_SLOT == si) null else hotKey(i, si, on);
            // A drop-self handler wrote this list: `dropSelf` freed its item, or it removed nothing.
            const dropped = DROP_BLK == i and DROP_SLOT == si;
            // A handler that changes this list only by edit reports (W5): apply them, no keys call.
            // Then the updated items refresh, and the kept items as after a select write.
            // A lazy each: the reports mark the rows they update (`lazyEdits`); a report that
            // inserts, removes or moves reconciles the range, and then only the marked rows refresh.
            var lazy_moved = false;
            const edited = apply and WRITE != .select and if (lazy) e: {
                const r = lazyEdits(i, si, sl, outer_edits);
                lazy_moved = r == 2;
                break :e r == 1;
            } else applyEdits(i, si, sl, outer_edits);
            // A new item mounted with the new model; `refreshBlock` skips it (its epoch).
            if (edited) {
                const deps = DEPS;
                DEPS = EDIT_DEPS;
                defer DEPS = deps;
                for (EDIT_UPDATED.items) |id| if (blk(id).live and blk(id).parent == i) refreshBlock(id, null);
            }
            // The keys read no written field: the list is the same, as after a select write.
            // Also when an item label keeps the list (`rows[].n`, W6: `keysDeps`).
            const lazy_only = lazy and lazy_moved;
            const same_list = !moved_range and !lazy_only and (edited or dropped or (SETS and sl.keys_deps & keysDeps(sl) == 0));
            if (DEBUG and same_list) DBG_SKIP = true;
            if (!moved_range and (WRITE == .select or same_list)) {
                // W6: an item write from outside the items (a root handler writes `rows[].n`):
                // the list is the same, but any item may have changed. Each item skips its
                // holes by their read sets.
                // An index pass (IX1) over an item whose inner list reads its index: its keys
                // were not woken, but every inner item reads the index that changed.
                // SE1: a select write from an item of a sibling each (a step past this level whose
                // block is not in this slot) can write a field of an item of this list
                // (`select={x.name}`): every item refreshes, each skips its holes by their read sets.
                const sibling = WRITE == .select and hot == null and nextStep(on) != null;
                const every = all or sibling or (IX_PASS and sl.ix & compile.IX_OUTER != 0) or (SETS and WRITE != .select and !edited and !dropped and hot == null and sl.keys_deps & DEPS != 0);
                if (!fan and !every and hot == null) return;
                for (blk(i).slots[si].kids.items) |id| {
                    const k = blk(id).key.items;
                    if (every or inFan(fan, sel_old, i, si, k)) {
                        refreshBlock(id, null);
                    } else if (hot) |h| {
                        if (std.mem.eql(u8, k, h)) refreshBlock(id, on.? + 1);
                    }
                }
                return;
            }
            const gated = GATES and sl.gated and gateOn();
            // A wide gate (`each_policy`, `each_with_eq`: an item can change other items)
            // gives two Bools when the list changed: the kept items are compared after an
            // item write too.
            const wide = if (gated) w: {
                const first = callDiff(sl.diff, &.{});
                defer first.decref(H.roc_host);
                if (first.len() == 0) {
                    // The list is equal to its old value: no keys call, no item visited.
                    for (blk(i).slots[si].kids.items) |id| gateSkip(id);
                    return;
                }
                break :w first.len() >= 2;
            } else false;
            const keys = if (lazy) lazyKeys(blk(i).slots[si].lazy.?, sl, site(.keys, sl.keys_deps)) else callKeys(keysFn(i, sl), site(.keys, sl.keys_deps));
            defer H.dropKeys(keys);
            const ks = keys.items();
            if (DEBUG) dbgKeys(ks);
            const old = blk(i).slots[si].kids.toOwnedSlice(gpa) catch H.oom();
            defer gpa.free(old);
            const old_keys = gpa.alloc([]const u8, old.len) catch H.oom();
            defer gpa.free(old_keys);
            for (old, 0..) |o, j| old_keys[j] = blk(o).key.items;
            const new_keys = gpa.alloc([]const u8, ks.len) catch H.oom();
            defer gpa.free(new_keys);
            var dummy: u32 = 0;
            for (ks, 0..) |*k, n| new_keys[n] = splitKey(slice(k), &dummy);

            const plan = keyed.plan(gpa, old_keys, new_keys) catch H.oom();
            defer plan.deinit(gpa);

            // A gated list after a write from outside its items: which kept items changed.
            // After an item write the other items cannot have changed (4.6).
            const mask: ?BoolList = if (gated and (hot == null or wide)) blk: {
                const map = gpa.alloc(u64, ks.len) catch H.oom();
                defer gpa.free(map);
                for (plan.m4n, map) |m, *x| x.* = if (m == keyed.NO_MATCH) std.math.maxInt(u64) else m;
                break :blk callDiff(sl.diff, map);
            } else null;
            defer if (mask) |m| m.decref(H.roc_host);

            // A lazy each: the rows that crossed its edge play nothing (MC4b).
            const cross: Cross = if (LAZY and rowsAnimate(sl)) crossers(i, si, old, plan, ks, new_keys) else .{};
            // FLIP: the places before the first insert, removal or move.
            if (FLIP and tmpl(sl.child).anim & compile.ANIM_FLIP != 0 and reorders(plan)) flipFirst(i, sl);
            for (old, 0..) |o, j| {
                if (!plan.used[j]) {
                    if (cross.out(blk(o).index)) removeBlock(o) else removeIn(i, si, o);
                }
            }
            const kids = gpa.alloc(u32, ks.len) catch H.oom();
            defer gpa.free(kids);
            const ct = sl.child;
            var before = anchorOf(i, sl);
            var k = ks.len;
            while (k > 0) {
                k -= 1;
                const m = plan.m4n[k];
                var id: u32 = undefined;
                // The env entry of the item: its position, or its source index (an indexed key).
                var at: u32 = @intCast(k);
                _ = splitKey(slice(&ks[k]), &at);
                if (m == keyed.NO_MATCH) {
                    id = mountNew(ct, i, si, .item, new_keys[k], at, before, cross.in(at));
                } else {
                    id = old[m];
                    // Every each: only gates and an index mark read it (`Block.moved`).
                    if (blk(id).index != at) blk(id).moved = EPOCH;
                    blk(id).index = at;
                    if (!plan.stay[k]) H.move(id, before);
                }
                kids[k] = id;
                before = firstNode(id);
            }
            const st = &blk(i).slots[si];
            st.kids.appendSlice(gpa, kids) catch H.oom();
            if (lazy) lazyDone(i, si, sl, lazy_only, hot, on);
            if (BIG and !lazy) bigEach(i, si);
            for (kids, 0..) |id, n| {
                if (plan.m4n[n] == keyed.NO_MATCH or lazy_only) continue;
                if (all or inFan(fan, sel_old, i, si, new_keys[n])) {
                    refreshBlock(id, null);
                } else if (hot) |h| {
                    if (std.mem.eql(u8, new_keys[n], h)) {
                        refreshBlock(id, on.? + 1);
                    } else if (mask) |bits| {
                        // A wide gate after an item write: the other items that changed.
                        const b = bits.items();
                        if (n >= b.len or b[n]) refreshBlock(id, null) else gateSkip(id);
                    }
                } else if (WRITE == .shape) {
                    if (DEBUG) DBG_SKIP = true;
                } else if (mask) |bits| {
                    const b = bits.items();
                    if (n >= b.len or b[n]) refreshBlock(id, null) else gateSkip(id);
                } else {
                    refreshBlock(id, null);
                }
            }
        }

        /// Reconcile an `each` (`reconcileKeys`). IX1: when its items read its index, then
        /// refresh the index holes of each item whose index changed in this refresh, on any
        /// path: a drop self, edit reports, a full or shape reconcile, a hot item write that
        /// reorders. An each without the mark pays one test.
        fn reconcile(i: u32, si: u32, sl: *const Slot, on: ?u32) void {
            reconcileKeys(i, si, sl, on);
            if (sl.ix & compile.IX_SELF != 0) refreshMoved(i, si, sl);
        }

        noinline fn refreshMoved(i: u32, si: u32, sl: *const Slot) void {
            for (blk(i).slots[si].kids.items) |id| if (blk(id).moved == EPOCH) refreshIndex(id, sl);
        }

        /// An index pass (IX1): the items being refreshed by `refreshIndex`. A block mounted in
        /// this refresh is skipped, as by any refresh: no later report moves it (ED1).
        var IX_PASS: bool = false;
        /// Index passes in the last refresh (debug hosts; the unit tests read it).
        pub var STAT_IX: u32 = 0;

        /// Item `id` moved: call only the holes that read the index of its each (`DEPS` and
        /// `KDEPS` are its read bit; all without sets), in the item, its parts and the items
        /// of inner eaches that read it (IX_OUTER), as a full write of that bit: no gate, no
        /// edit report, no kept item skipped.
        noinline fn refreshIndex(id: u32, sl: *const Slot) void {
            const saved = .{ DEPS, KDEPS, EDITS, WRITE, IX_PASS };
            if (SETS) {
                DEPS = sl.ixDeps();
                KDEPS = DEPS;
                EDITS = 0;
            }
            WRITE = .full;
            IX_PASS = true;
            if (DEBUG) STAT_IX += 1;
            if (COUNTERS) TOTALS.ix += 1;
            refreshBlock(id, null);
            DEPS, KDEPS, EDITS, WRITE, IX_PASS = saved;
        }

        // -------------------------------------------------------------------
        // Dispatch and the write paths
        // -------------------------------------------------------------------

        /// Run handler (or subscription, `sub`) `n` of live block `i` with event data `ev`
        /// (consumed), then refresh. The host checked the block and set up its side of
        /// the write (`H.actStart`, `H.actEnd` run around the acts).
        pub inline fn runActs(i: u32, n: u32, ev: RocStr, sub: bool) void {
            const t = tmpl(blk(i).tmpl);
            if (n >= (if (sub) t.subs.len else t.handlers.len)) H.fail("engine: no such handler");
            writeFrom(i);
            // An `on_list` or `on_select` handler writes at the list around its item: the origin is the scope of the list.
            // A subscription has its handler's mode and write set too (E2).
            const mode: u8 = if (sub) t.subs[n].mode else t.handlers[n].mode;
            if (DEBUG) DBG_EVENT = if (sub) slice(t.subs[n].kind) else t.handlers[n].name;
            if (mode & compile.MODE_UP != 0) setOrigin(listScope(i));
            const acts: []const Callable = if (sub) (&t.subs[n].act)[0..1] else t.acts[t.handlers[n].off..][0..t.handlers[n].len];
            // The replies of the Ctx go to the scope of the handler, not to a `show` or `switch` part.
            const scope = handleOf(scopeOf(i));
            // Its replies and task writes write in its label scope (its zoom), or all, or
            // through its writer list; not only what its own statements write.
            if (SETS) ACT_DEPS = if (sub) t.subs[n].reply else t.handlers[n].reply;
            // Its edit reports arrive while it runs (`addEdit`); the refresh applies them.
            if (SETS) {
                EDIT_NUMS.clearRetainingCapacity();
                EDITS = if (!sub and t.handlers[n].edits != 0) Compiler.writeMask(t.handlers[n].edits) else 0;
            }
            const token = H.actStart(scope, mode);
            // The handlers of one event run in order. Each call consumes its argument.
            // The model goes without an extra reference, so it is written in place.
            // V1 (docs/BOINK_RUN_WRITES.md 3.3, 3.4): a handler with arm tables (`o`, the
            // place of the running act's table in `WIDS`) narrows its write to the join of
            // the sets of the entries its acts reported (`ARMS`: bit 0 the base, bit k + 1
            // arm k). An act with no base report (a host that drops kind 10) or a report
            // past its table gives the static set, and "no edit report" is not trusted:
            // the lists refresh in full.
            var o: usize = if (SETS and !sub) t.handlers[n].arms else 0;
            var part: u64 = 0;
            for (acts, 0..) |act, k| {
                if (k + 1 < acts.len) ev.incref(1);
                ARMS = 0;
                var arg = CallArg{ .model = H.box(MODEL), .env = envArg(), .ev = ev, .block = scope };
                H.callErased(act, @ptrCast(&MODEL), &arg);
                if (o == 0) continue;
                const cnt: u6 = @intCast(Compiler.wid(o));
                if (ARMS & 1 == 0 or ARMS >> cnt != 0) {
                    o = 0;
                    EDITS = 0;
                    continue;
                }
                part = Compiler.joinArms(gpa, part, o + 1, ARMS);
                o += 1 + cnt;
            }
            H.actEnd(token);
            if (SETS) {
                ACT_DEPS = compile.ALL;
                const w = if (o != 0) part else if (sub) t.subs[n].deps else t.handlers[n].deps;
                DEPS = Compiler.writeMask(w);
                // W6: a write set with no item path gives a `KDEPS` equal to `DEPS` (W7: no test here).
                WPATHS = if (sub) 0 else w;
            }
            if (!sub and t.handlers[n].drop_self) dropSelf(i);
            defer DROP_BLK = NONE;
            defer if (SETS) {
                EDITS = 0;
                EDIT_NUMS.clearRetainingCapacity();
            };
            refreshAll(if (mode & compile.MODE_QUIET != 0) .select else if (mode & compile.MODE_SHAPE != 0) .shape else .full);
        }

        // -------------------------------------------------------------------
        // Edit reports (docs/BOINK_WRITES.md 3.4, W5). A handler that changes a list
        // only by edits it reports names it with `=` among its labels (`Handler.edits`);
        // while it runs, `addEdit` keeps each report (`Ctx.say!` kind 10, which the host
        // passes on). The refresh applies them to every stored each that shows that list:
        // no keys call for the list, only the items named refresh or mount.
        // -------------------------------------------------------------------

        pub const EditOp = enum(u8) { append, prepend, insert, remove, swap, move, update, clear, patch, keep };
        /// The read bits of the lists the running handler edits by report (0: none).
        pub var EDITS: u64 = 0;
        /// The reports, each a head (its count of numbers shifted left 4, or its `EditOp`)
        /// and its numbers. One list of u64, so no list type of its own (smaller wasm, W6).
        var EDIT_NUMS: std.ArrayList(u64) = .empty;
        /// The items the `update` reports of this list name.
        var EDIT_UPDATED: std.ArrayList(u32) = .empty;
        /// PF1: the read bits the items of `EDIT_UPDATED` refresh with: the handler's `DEPS`
        /// with the bits of the list's own write replaced by those of the `patch` fields.
        var EDIT_DEPS: u64 = 0;
        /// DEBUG: the blocks `remove` and `keep` visit (one compaction pass: the list's length).
        pub var STAT_COMPACT: u32 = 0;

        /// The arm table entries the running act reported (`arm <mask>`, the masks OR-ed;
        /// V1, docs/BOINK_RUN_WRITES.md 3.3); bit 63: a bad report, past every table.
        var ARMS: u64 = 0;
        const BAD_ARM: u64 = 1 << 63;

        /// A report not understood: the lists refresh in full, the act takes its static set.
        fn bad() void {
            EDITS = 0;
            ARMS = BAD_ARM;
        }

        /// A report: `op` its name (`append`, `remove`, ..., or `arm`), `nums` its numbers
        /// split by a space (a count, indexes, `i j`, an arm mask). An unknown name or
        /// number makes the list refresh in full (the report is kept as `clear` of nothing:
        /// see `applyEdits`) and the act take its static set.
        pub fn addEdit(op: []const u8, nums: []const u8) void {
            if (!SETS) return;
            // Plain loops, no `std.mem.eql` or `tokenizeScalar`: smaller wasm (W6).
            var kind: u8 = 0;
            while (true) : (kind += 1) {
                const nm = compile.tokenOf("append prepend insert remove swap move update clear patch keep arm", kind);
                if (nm.len == 0) return bad();
                if (compile.sameStr(op, nm)) break;
            }
            const arm = kind == 10;
            if (!arm and EDITS == 0) return;
            const off = EDIT_NUMS.items.len;
            if (!arm) EDIT_NUMS.append(gpa, kind) catch H.oom();
            // The numbers, split by spaces: digits only, at most 18 (no 128-bit overflow
            // check: wasm32 has no `__multi3`).
            var v: u64 = 0;
            var nd: u32 = 0;
            for (0..nums.len + 1) |at| {
                const ch = if (at < nums.len) nums[at] else ' ';
                if (ch == ' ') {
                    if (nd > 0) {
                        if (arm) ARMS |= v else EDIT_NUMS.append(gpa, v) catch H.oom();
                    }
                    v = 0;
                    nd = 0;
                } else if (ch < '0' or ch > '9' or nd == 18) {
                    return bad();
                } else {
                    v = v * 10 + (ch - '0');
                    nd += 1;
                }
            }
            if (!arm) EDIT_NUMS.items[off] |= (EDIT_NUMS.items.len - off - 1) << 4;
        }

        /// The reports of the running handler apply to this each.
        fn editsApply(sl: *const Slot) bool {
            return SETS and EDITS != 0 and sl.stored and !sl.gated and sl.keys_deps & EDITS != 0;
        }

        /// The keys of this each read a list the reports name: the reports are not of the
        /// eaches in its items (`reconcile` and `verify` clear `EDITS` there). An inner
        /// each's keys read the lists around it, so an outer list's report would else be
        /// applied to each inner list of its items too.
        fn nestsEdits(sl: *const Slot) bool {
            return SETS and EDITS != 0 and sl.keys_deps & EDITS != 0;
        }

        /// Apply the reports to the each in slot `si` of block `i`, in order: mount the
        /// new items (their keys by a range), free the removed ones, move blocks, mark the
        /// updated items (`EDIT_UPDATED`). `edits`: the read bits of the lists the handler edits by
        /// report (`EDITS`, which `reconcileKeys` has cleared by now). False when a report does not fit the list (an
        /// index past the end, a range call that gives another count) or comes after a
        /// report that mounts (ED1): the caller then reconciles in full, from the blocks as
        /// they are now.
        fn applyEdits(i: u32, si: u32, sl: *const Slot, edits: u64) bool {
            EDIT_UPDATED.clearRetainingCapacity();
            // ED1: an item mounts with the model after the handler, which has only the final
            // list, at its report's place. A later report that inserts, removes or moves
            // would leave another row there, so the mount must be the last such report (an
            // `update` after it may follow). Checked before any change: the full reconcile
            // then starts from the old blocks. Rare: two edit statements in one handler.
            var mounts = false;
            var moves = false;
            var p: usize = 0;
            while (p < EDIT_NUMS.items.len) : (p += 1 + @as(usize, @intCast(EDIT_NUMS.items[p] >> 4))) {
                const op: EditOp = @fromBackingInt(@intCast(@as(u4, @truncate(EDIT_NUMS.items[p]))));
                if (op == .update or op == .patch) continue;
                if (mounts) return false;
                mounts = @backingInt(op) <= @backingInt(EditOp.insert);
                moves = true;
            }
            // FLIP: the places before the first report that inserts, removes or moves.
            if (FLIP and moves and tmpl(sl.child).anim & compile.ANIM_FLIP != 0) flipFirst(i, sl);
            p = 0;
            // LC1: the lowest place a report changed, in the list as it was then. An item
            // before it is before every place any report touched, so its index is still its
            // place. `update` and `append` change no place (`mountRange` sets the new indexes).
            var lo: usize = std.math.maxInt(usize);
            // PF1: `patch` reports narrow the refresh of the items they name to the fields
            // they name (and what the handler wrote outside the list); an `update` report
            // in the run, or no `patch`, leaves the full set.
            var patched: u64 = 0;
            while (p < EDIT_NUMS.items.len) {
                const head = EDIT_NUMS.items[p];
                const nums = EDIT_NUMS.items[p + 1 ..][0..@intCast(head >> 4)];
                p += 1 + nums.len;
                const kids = &blk(i).slots[si].kids;
                const len = kids.items.len;
                const op: EditOp = @fromBackingInt(@intCast(@as(u4, @truncate(head))));
                // The checks the reports share (smaller wasm, W6): the indexes of `remove`,
                // `update`, `swap` and `move` are in the list; `swap`, `move` and `insert` have two.
                // `patch` has its mask first; `keep` may keep nothing (no index).
                if (@backingInt(op) >= @backingInt(EditOp.remove) and op != .clear) {
                    for (nums[@intFromBool(op == .patch)..]) |x| if (x >= len) return false;
                }
                const two = op == .swap or op == .move or op == .insert;
                if (two and nums.len != 2) return false;
                switch (op) {
                    .swap, .move => for (nums) |x| {
                        lo = @min(lo, @as(usize, @intCast(x)));
                    },
                    .insert => lo = @min(lo, @as(usize, @intCast(nums[0]))),
                    .prepend => lo = 0,
                    // `remove`, `keep` and `clear` lower it in their pass; the others move nothing.
                    else => {},
                }
                switch (op) {
                    .append, .prepend, .insert => {
                        const at = if (two) nums[0] else if (op == .append) len else 0;
                        if (!two and nums.len != 1) return false;
                        if (at > len or !mountRange(i, si, sl, at, nums[nums.len - 1])) return false;
                    },
                    .remove, .keep, .clear => {
                        // One pass over the kids (F1): mark the listed places, free the blocks
                        // that go and move the others down. Any order, a repeated index is
                        // one. `keep` frees the others, and every block when it has no index: that is `clear`.
                        // The mark is the top bit of the block id (no copy of the list).
                        const gone: u32 = 1 << 31;
                        for (nums) |x| kids.items[@intCast(x)] |= gone;
                        var w: usize = 0;
                        for (kids.items, 0..) |m, r| {
                            if (DEBUG) STAT_COMPACT += 1;
                            if ((m & gone != 0) != (op != .remove)) {
                                lo = @min(lo, r);
                                removeIn(i, si, m & ~gone);
                            } else {
                                kids.items[w] = m & ~gone;
                                w += 1;
                            }
                        }
                        kids.items.len = w;
                    },
                    .swap => {
                        const a: usize = @intCast(@min(nums[0], nums[1]));
                        const b: usize = @intCast(@max(nums[0], nums[1]));
                        if (a == b) continue;
                        // Two moves, the same two DOM moves as a swap in place: item `b`
                        // before item `a`, then item `a` (now at `a + 1`) to place `b`.
                        moveKid(i, si, sl, b, a);
                        moveKid(i, si, sl, a + 1, b);
                    },
                    .move => moveKid(i, si, sl, @intCast(nums[0]), @intCast(nums[1])),
                    .update, .patch => {
                        // PF1: a `patch` has the fields of its mask first: its items (or every
                        // item, with no index) refresh with the read bits of those fields. A key
                        // field, or a mask bit past the each's table (it wakes ALL), makes the each reconcile in full.
                        const patch = op == .patch;
                        if (patch) {
                            if (!SETS) return false;
                            if (nums.len == 0) return false;
                            const wake = Compiler.fieldsWake(gpa, sl.fields, nums[0]);
                            if (wake & sl.keys_deps != 0) return false;
                            patched |= wake;
                        } else patched |= edits;
                        const ix = nums[@intFromBool(patch)..];
                        const all = patch and ix.len == 0;
                        for (0..if (all) kids.items.len else ix.len) |n| {
                            EDIT_UPDATED.append(gpa, kids.items[if (all) n else @intCast(ix[n])]) catch H.oom();
                        }
                    },
                }
            }
            // The indexes of the items are their places again. Only when all reports fit: else
            // the full reconcile compares the indexes from before this refresh with the places.
            const all = blk(i).slots[si].kids.items;
            if (lo < all.len) for (all[lo..], lo..) |id, n| {
                if (DEBUG) STAT_REINDEX += 1;
                if (blk(id).index != n) {
                    if (sl.ix != 0) blk(id).moved = EPOCH;
                    blk(id).index = @intCast(n);
                }
            };
            EDIT_DEPS = if (patched != 0 and DEPS != compile.ALL) (DEPS & ~edits) | patched else DEPS;
            return true;
        }

        /// Mount `k` new items at place `at` of the each: their keys by one keys call for
        /// the range (`at`, `k`) after the env entries of the each.
        fn mountRange(i: u32, si: u32, sl: *const Slot, at: u64, k: u64) bool {
            if (k == 0) return true;
            ENV.append(gpa, at) catch H.oom();
            ENV.append(gpa, k) catch H.oom();
            ENV_OK = false;
            const keys = callKeys(keysFn(i, sl), site(.keys, sl.keys_deps));
            defer H.dropKeys(keys);
            _ = ENV.pop();
            _ = ENV.pop();
            ENV_OK = false;
            const ks = keys.items();
            if (ks.len != k) return false;
            const kids = &blk(i).slots[si].kids;
            const pos: usize = @intCast(at);
            const before = placeAt(i, si, sl, pos);
            const ids = gpa.alloc(u32, ks.len) catch H.oom();
            defer gpa.free(ids);
            for (ks, 0..) |*key, n| {
                var idx: u32 = @intCast(pos + n);
                const kk = splitKey(slice(key), &idx);
                ids[n] = mountNew(sl.child, i, si, .item, kk, idx, before, false);
            }
            // Insert at `pos`: append, then move the items after `pos` up `k` places. Plain
            // loops: `insertSlice` brings `addManyAt`, about 0.5 KB of wasm (W6).
            const old_len = kids.items.len;
            kids.appendSlice(gpa, ids) catch H.oom();
            const it = kids.items;
            var n = old_len;
            while (n > pos) {
                n -= 1;
                it[n + ids.len] = it[n];
            }
            for (ids, 0..) |id, j| it[pos + j] = id;
            return true;
        }

        /// The node before which item `pos` of the each in slot `si` of block `i` starts:
        /// its first node, or the anchor of the each past its last item.
        fn placeAt(i: u32, si: u32, sl: *const Slot, pos: usize) u32 {
            const kids = blk(i).slots[si].kids.items;
            return if (pos < kids.len) firstNode(kids[pos]) else anchorOf(i, sl);
        }

        /// Move item `from` of the each in slot `si` of block `i` to place `to`, in the
        /// kids and in the DOM.
        fn moveKid(i: u32, si: u32, sl: *const Slot, from: usize, to: usize) void {
            const kids = blk(i).slots[si].kids.items;
            const id = kids[from];
            shiftKid(kids, from, to);
            H.move(id, placeAt(i, si, sl, to + 1));
        }

        /// Move the item at place `from` of `items` to place `to`; those between shift one place.
        fn shiftKid(items: []u32, from: usize, to: usize) void {
            const id = items[from];
            var n = from;
            while (n < to) : (n += 1) items[n] = items[n + 1];
            while (n > to) : (n -= 1) items[n] = items[n - 1];
            items[to] = id;
        }

        /// The each slot whose drop-self handler ran (`dropSelf`): the refresh calls
        /// no keys hole there and visits none of its items. NONE: no drop.
        pub var DROP_BLK: u32 = NONE;
        var DROP_SLOT: usize = 0;

        /// After a drop-self handler in block `i` (docs/BOINK_WRITES.md 3.3): the
        /// handler removed its own item from a stored list, or nothing. Ask the keys hole
        /// of the list for one key, at the writer's index (a range: the index and 1 after
        /// the env entries of the each). The writer's key: nothing was removed. Another
        /// key, or none: free the writer's block and shift the indexes after it. No
        /// keys call for the list, and the refresh does not reconcile it (`DROP_BLK`).
        /// A gated each and a list that is not a plain, selected or shared each keep
        /// the full reconcile.
        fn dropSelf(i: u32) void {
            var it = i;
            while (blk(it).kind != .item) : (it = blk(it).parent) {
                if (blk(it).parent == NONE) return;
            }
            const l = blk(it).parent;
            // The slot and the place of the writer in it: by the item's index (LC1), checked
            // against the kids; else a plain loop (`indexOfScalar` is vector code, about 1.5 KB
            // of wasm for this one use).
            var si: usize = 0;
            var pos: usize = 0;
            const ix: usize = blk(it).index;
            find: for (blk(l).slots, 0..) |*st, k| {
                if (ix < st.kids.items.len and st.kids.items[ix] == it) {
                    si = k;
                    pos = ix;
                    break :find;
                }
            } else find2: for (blk(l).slots, 0..) |*st, k| {
                for (st.kids.items, 0..) |id, n| if (id == it) {
                    si = k;
                    pos = n;
                    break :find2;
                };
            } else return;
            const sl = &tmpl(blk(l).tmpl).slots[si];
            if (sl.gated or (sl.kind != SLOT_EACH and sl.kind != SLOT_EACH_SEL and sl.kind != SLOT_EACH_DEPS)) return;
            // The env of block `i` is the env of the list and the writer's index: add the count.
            ENV.append(gpa, 1) catch H.oom();
            ENV_OK = false;
            const calls = STAT_CALLS;
            const nkeys = STAT_KEYS;
            const keys = callKeys(keysFn(l, sl), site(.keys, sl.keys_deps));
            PRE_CALLS = STAT_CALLS - calls;
            PRE_KEYS = STAT_KEYS - nkeys;
            defer H.dropKeys(keys);
            _ = ENV.pop();
            ENV_OK = false;
            const ks = keys.items();
            var at: u32 = 0;
            const kept = ks.len == 1 and std.mem.eql(u8, splitKey(slice(&ks[0]), &at), blk(it).key.items);
            DROP_BLK = l;
            DROP_SLOT = si;
            if (kept) return;
            // Take the writer out of the kids; the items after it move up one index.
            const kids = &blk(l).slots[si].kids;
            var n = pos;
            while (n + 1 < kids.items.len) : (n += 1) {
                const id = kids.items[n + 1];
                kids.items[n] = id;
                blk(id).index -= 1;
                // Moved in the refresh to come: `refreshAll` adds 1 to EPOCH (as PRE_CALLS).
                if (sl.ix != 0) blk(id).moved = EPOCH + 1;
            }
            kids.items.len -= 1;
            flipFirst(l, sl);
            removeIn(l, @intCast(si), it);
        }

        /// Set the env of block `i` and the origin of the write, before a handler, a
        /// reply or a task write runs.
        pub noinline fn writeFrom(i: u32) void {
            setEnv(i);
            H.onWriteFrom(handleOf(i));
            setOrigin(i);
        }

        /// The env of block `i`: the item indexes of the `each` blocks around it.
        fn setEnv(i: u32) void {
            ENV.clearRetainingCapacity();
            var at = i;
            while (at != NONE) : (at = blk(at).parent) {
                if (blk(at).kind == .item) ENV.append(gpa, blk(at).index) catch H.oom();
            }
            std.mem.reverse(u64, ENV.items);
            ENV_OK = false;
        }

        /// The nearest item or root at or above block `i`. A
        /// `show` or `switch` part adds no env entry and no zoom, so a reply of a
        /// handler in the part has the same target, also after the part goes.
        pub fn scopeOf(i: u32) u32 {
            var at = i;
            while (blk(at).kind == .part or blk(at).kind == .settled) at = blk(at).parent;
            return at;
        }

        /// The block that holds the `each` of the nearest item at or above block `i`.
        pub fn listScope(i: u32) u32 {
            var at = i;
            while (blk(at).kind != .item) : (at = blk(at).parent) {
                if (blk(at).parent == NONE) return at;
            }
            return blk(at).parent;
        }

        // -------------------------------------------------------------------
        // The frame loop of `main.game` (docs/design/gpu-game-design.md 4.5). The step reports
        // what it wrote in `Out.changed`; a labeled refresh shows it, with no handler and no gate.
        // -------------------------------------------------------------------

        /// The ids of the paths `at.label` (bit i), and of `at` (bit 63).
        var FRAME_IDS: [64]u32 = undefined;
        var FRAME_LABELS: u32 = 0;
        /// `at`, cut at its size. No allocation, so a host's exit heap check needs no deinit.
        var FRAME_AT: [128]u8 = undefined;
        var FRAME_AT_LEN: usize = 0;
        /// The bits of `changed` that no refresh showed yet.
        var FRAME_PENDING: u64 = 0;
        /// The time of the last refresh that frames caused; null before the first.
        var FRAME_SHOWN: ?u64 = null;
        var FRAME_TURNS: u32 = 0;
        /// The refresh or check that runs is of the frame loop (the stale-hole report).
        var FRAME_REFRESH: bool = false;
        /// A check host looks for a stale hole at least every this many turns with nothing pending.
        const FRAME_CHECK_TURNS = 60;

        /// The loop starts: its part is at path `at` (`Frame.Spec.at`).
        pub fn frameInit(at: []const u8) void {
            FRAME_LABELS = 0;
            FRAME_PENDING = 0;
            FRAME_SHOWN = null;
            FRAME_TURNS = 0;
            FRAME_AT_LEN = @min(at.len, FRAME_AT.len);
            @memcpy(FRAME_AT[0..FRAME_AT_LEN], at[0..FRAME_AT_LEN]);
            if (SETS and at.len > 0) FRAME_IDS[63] = Compiler.framePath(gpa, at);
        }

        /// The next label of `Frame.Spec.labels`, a path under `at`.
        pub fn frameLabel(label: []const u8) void {
            if (!SETS or FRAME_LABELS >= 63) return;
            var path: [256]u8 = undefined;
            var n = FRAME_AT_LEN;
            @memcpy(path[0..n], FRAME_AT[0..n]);
            if (n > 0) {
                path[n] = '.';
                n += 1;
            }
            const len = @min(label.len, path.len - n);
            @memcpy(path[n..][0..len], label[0..len]);
            FRAME_IDS[FRAME_LABELS] = Compiler.framePath(gpa, path[0 .. n + len]);
            FRAME_LABELS += 1;
        }

        /// Writes of the frames that no refresh showed yet: the view is behind the model until the
        /// next one, so a check host skips its render law.
        pub fn framePending() bool {
            return FRAME_PENDING != 0;
        }

        /// The write set of the bits of `changed`. Bit 63, or a bit with no label, is all under `at`.
        fn frameWrites(bits: u64) u64 {
            if (bits >> @intCast(FRAME_LABELS) != 0) {
                return if (FRAME_AT_LEN == 0) compile.ALL else Compiler.frameSet(gpa, FRAME_IDS[63..]);
            }
            var ids: [63]u32 = undefined;
            var n: usize = 0;
            var x = bits;
            while (x != 0) : (x &= x - 1) {
                ids[n] = FRAME_IDS[@ctz(x)];
                n += 1;
            }
            return Compiler.frameSet(gpa, ids[0..n]);
        }

        /// After a turn of the loop at `now_ns`: show what `changed` and the turns before it wrote,
        /// when `every_ns` passed since the last such refresh, or the loop goes idle. True when
        /// the host has work: the ops of a refresh, or (check host) a report.
        pub fn frameTurn(changed: u64, now_ns: u64, every_ns: u64, idle: bool) bool {
            FRAME_PENDING |= changed;
            FRAME_TURNS +%= 1;
            if (FRAME_PENDING == 0) return frameCheck();
            if (FRAME_SHOWN) |at| if (!idle and now_ns -| at < every_ns) return false;
            FRAME_SHOWN = now_ns;
            const bits = FRAME_PENDING;
            FRAME_PENDING = 0;
            if (SETS) {
                const w = frameWrites(bits);
                DEPS = Compiler.writeMask(w);
                WPATHS = w;
                EDITS = 0;
            }
            if (DEBUG) DBG_EVENT = "frame";
            FRAME_REFRESH = true;
            defer FRAME_REFRESH = false;
            refreshAll(.full);
            return true;
        }

        /// A check host, in a turn that changed nothing: a hole whose text differs from its cell
        /// was written with no bit of `changed` (all bits left out, so no refresh looks).
        fn frameCheck() bool {
            if (!DEBUG or !CHECK or FRAME_TURNS % FRAME_CHECK_TURNS != 0) return false;
            DBG_EVENT = "frame";
            FRAME_REFRESH = true;
            defer FRAME_REFRESH = false;
            DEPS = 0;
            verify();
            DEPS = compile.ALL;
            H.checked();
            return REPORT.items.len > 0;
        }

        /// A check host: a refresh of another write shows the pending writes of the frames too,
        /// so the render law and the debug check hold between two refreshes of the loop.
        fn frameMerge() void {
            if (SETS) {
                const w = frameWrites(FRAME_PENDING);
                DEPS |= Compiler.writeMask(w);
                if (WPATHS != 0) WPATHS = Compiler.joinSets(gpa, WPATHS, w);
                EDITS = 0;
            }
            FRAME_PENDING = 0;
        }

        /// Refresh from the root after a write (rule 4.6).
        pub fn refreshAll(write: Write) void {
            ENV.clearRetainingCapacity();
            ENV_OK = false;
            EPOCH += 1;
            // The keys call of a drop self (`dropSelf`) ran just before: count it.
            STAT_CALLS = PRE_CALLS;
            STAT_KEYS = PRE_KEYS;
            if (COUNTERS) {
                TOTALS.updates += 1;
                LAST = TOTALS;
                LAST.calls -= PRE_CALLS;
                LAST.keys -= PRE_KEYS;
            }
            PRE_CALLS = 0;
            PRE_KEYS = 0;
            if (DEBUG) STAT_IX = 0;
            var merged = false;
            if (DEBUG and CHECK and FRAME_PENDING != 0) {
                merged = true;
                frameMerge();
            }
            // A merged write is full: the frames may have changed any list under `at`.
            WRITE = if (merged) .full else write;
            defer WRITE = .full;
            // Each refresh sets it, so it needs no reset.
            if (SETS) KDEPS = if (WPATHS != 0) Compiler.keysMask(WPATHS) else DEPS;
            defer if (SETS) {
                DEPS = compile.ALL;
                WPATHS = 0;
            };
            if (DEBUG) DBG_SKIP = false;
            // No gate after a merge: the model before the write has the frames' writes already.
            if (GATES) GATE_OFF = @intFromBool(merged);
            refreshBlock(0, 0);
            H.refreshed();
            if (DEBUG and CHECK and (write == .select or DBG_SKIP)) verify();
            H.checked();
        }

        /// The block of handle `bh` if it is still mounted.
        pub fn liveBlock(bh: Handle) ?u32 {
            const i = unpack(bh) orelse return null;
            if (!blk(i).live) return null;
            return i;
        }

        // -------------------------------------------------------------------
        // Debug check of the conventions the types do not enforce (docs 4.7): the lens
        // of a select handler, the kept items of a shape handler, and unique keys of an
        // `each`. After a select refresh or one that skipped a kept item or a gated scope, `verify` calls each
        // hole again and compares it with its cell. A difference in a skipped scope
        // names the broken promise. Compiled in when `H.debug`, run while `CHECK`.
        // It writes no output and keeps the stats.
        // -------------------------------------------------------------------

        /// Run the debug check after each refresh.
        pub var CHECK: bool = H.check_default;
        /// The refresh skipped a kept item of a shape write or a gated scope.
        pub var DBG_SKIP: bool = false;
        /// The event of the last handler.
        pub var DBG_EVENT: []const u8 = "";
        /// Broken promises of the last update, one line each.
        pub var REPORT: std.ArrayList(u8) = .empty;

        /// Why the refresh did not visit a scope. `shape` keeps the kept item key.
        const Why = union(enum) { none, select, shape: []const u8, gate, deps, drop, edit, items };

        pub fn say(v: []const u8) void {
            REPORT.appendSlice(gpa, v) catch H.oom();
        }

        pub fn sayNum(v: usize) void {
            var buf: [20]u8 = undefined;
            say(numText(&buf, v));
        }

        /// A quoted value, cut at 40 bytes.
        pub fn sayQ(v: []const u8) void {
            say("\"");
            say(v[0..@min(v.len, 40)]);
            if (v.len > 40) say("...");
            say("\"");
        }

        pub fn numText(buf: *[20]u8, v: usize) []const u8 {
            var n = v;
            var at: usize = buf.len;
            while (true) {
                at -= 1;
                buf[at] = '0' + @as(u8, @intCast(n % 10));
                n /= 10;
                if (n == 0) break;
            }
            return buf[at..];
        }

        /// Start one line. Only the first broken promise of an update is told.
        pub fn begin() bool {
            if (REPORT.items.len > 0) return false;
            say("broken promise: ");
            return true;
        }

        /// Duplicate keys of an `each`: reconcile matches items by key.
        fn dbgKeys(ks: []const RocStr) void {
            if (!CHECK or ks.len < 2) return;
            const view = gpa.alloc([]const u8, ks.len) catch H.oom();
            defer gpa.free(view);
            var dummy: u32 = 0;
            for (ks, 0..) |*k, n| view[n] = splitKey(slice(k), &dummy);
            const d = (keyed.firstDuplicate(gpa, view) catch H.oom()) orelse return;
            if (!begin()) return;
            say("each keys: key ");
            sayQ(view[d[0]]);
            say(" is at items ");
            sayNum(d[0]);
            say(" and ");
            sayNum(d[1]);
            say(". The keys of an each must be unique among its items\n");
        }

        /// A cell or slot differs from a fresh call in a scope the refresh skipped for `why`.
        fn stale(why: Why, what: []const u8, old: []const u8, new: []const u8) void {
            if (!begin()) return;
            switch (why) {
                .select => {
                    // Only `on_select` refreshes this way (W7, C4c): it writes the selection.
                    say("select handler: the ");
                    sayQ(DBG_EVENT);
                    say(" handler (on_select) wrote a list that an each shows: ");
                },
                .shape => |k| {
                    say("shape handler: the ");
                    sayQ(DBG_EVENT);
                    say(" handler (" ++ H.hint_shape ++ ") changed the item ");
                    sayQ(k);
                    say(" that stays in an each: ");
                },
                .gate => if (GATES) {
                    say("gate: after the ");
                    sayQ(DBG_EVENT);
                    say(" write an each item or a focus part was == to its old value, so it was not refreshed, but ");
                },
                .deps => if (FRAME_REFRESH) {
                    say("frame loop: `Frame.Out.changed` left out a label: ");
                } else {
                    say("read set: after the ");
                    sayQ(DBG_EVENT);
                    say(" handler, whose write set the template states, ");
                },
                .items => {
                    say("item label: the ");
                    sayQ(DBG_EVENT);
                    say(" handler, whose labels keep the lists of their items (");
                    var first = true;
                    for (Compiler.setIds(WPATHS)) |k| {
                        const path = Compiler.pathAt(k);
                        if (!compile.hasItem(path)) continue;
                        if (!first) say(" ");
                        say(path);
                        first = false;
                    }
                    say("), changed one: ");
                },
                .edit => {
                    say("edit report: the ");
                    sayQ(DBG_EVENT);
                    say(" handler changed a list it names with `=` other than by the edits it reported: ");
                },
                .drop => {
                    say("drop self: the ");
                    sayQ(DBG_EVENT);
                    say(" handler (remove_if) changed its list other than by removing its own item: ");
                },
                .none => say("host: a refreshed scope is stale: "),
            }
            say(what);
            say(" changed from ");
            sayQ(old);
            say(" to ");
            sayQ(new);
            // An `==` that misses a change: 0.0 and -0.0, or a lens that breaks its laws.
            if (GATES and why == .gate) say(" (0.0 vs -0.0? use " ++ H.hint_gate ++ " there; or a lens that breaks the lens laws)");
            say("\n");
        }

        fn verify() void {
            const calls = STAT_CALLS;
            defer STAT_CALLS = calls;
            const nkeys = STAT_KEYS;
            defer STAT_KEYS = nkeys;
            ENV.clearRetainingCapacity();
            ENV_OK = false;
            verifyBlock(0, 0, if (SETS and DEPS != compile.ALL) .deps else .none);
        }

        fn verifyBlock(i: u32, on: ?u32, why0: Why) void {
            const why: Why = if (GATES and why0 == .none and blk(i).skipped == EPOCH) .gate else why0;
            const t = tmpl(blk(i).tmpl);
            const item = blk(i).kind == .item;
            if (item) envPush(blk(i).index);
            defer if (item) envPop();
            for (t.holes, 0..) |*h, hi| {
                const cell = &blk(i).cells[hi];
                if (h.kind == HOLE_BOOL) {
                    const v = callFlag(holeFn(i, h.f, h.name), NO_SITE);
                    if (v != cell.flag) stale(why, "a boolean hole", if (cell.flag) "true" else "false", if (v) "true" else "false");
                    continue;
                }
                const s = callText(holeFn(i, h.f, h.name), NO_SITE);
                defer H.dropStr(s);
                if (!std.mem.eql(u8, cell.text.items, slice(&s))) stale(why, "a hole", cell.text.items, slice(&s));
            }
            for (t.slots, 0..) |*sl, si| verifySlot(i, si, sl, on, why);
        }

        fn verifySlot(i: u32, si: usize, sl: *const Slot, on: ?u32, why: Why) void {
            const st = &blk(i).slots[si];
            switch (sl.kind) {
                SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS, SLOT_LAZY => {
                    // A select refresh did not call the keys and skipped the items off the origin path.
                    const dropped = DROP_BLK == i and DROP_SLOT == si;
                    const edited = editsApply(sl);
                    const outer_edits = EDITS;
                    if (nestsEdits(sl)) EDITS = 0;
                    defer EDITS = outer_edits;
                    // An item label kept the list (W6): its keys `DEPS` woke and `keysDeps` did not.
                    const kept = SETS and WPATHS != 0 and sl.keys_deps & DEPS != 0 and sl.keys_deps & keysDeps(sl) == 0;
                    const qwhy: Why = if (edited and why == .none) .edit else if (dropped and why == .none) .drop else if (WRITE == .select and why == .none) .select else why;
                    const keys_why: Why = if (kept and !edited and !dropped and (why == .none or why == .deps)) .items else qwhy;
                    const keys = if (LAZY and sl.kind == SLOT_LAZY) lazyKeys(st.lazy.?, sl, NO_SITE) else callKeys(keysFn(i, sl), NO_SITE);
                    defer H.dropKeys(keys);
                    const ks = keys.items();
                    var same = ks.len == st.kids.items.len;
                    if (same) {
                        for (ks, st.kids.items, 0..) |*k, kid, n| {
                            var at: u32 = @intCast(n);
                            const key = splitKey(slice(k), &at);
                            same = same and std.mem.eql(u8, key, blk(kid).key.items) and blk(kid).index == at;
                        }
                    }
                    if (!same and ks.len == st.kids.items.len) {
                        // The same count: the first key (or index) that changed.
                        for (ks, st.kids.items, 0..) |*k, kid, n| {
                            var at: u32 = @intCast(n);
                            const key = splitKey(slice(k), &at);
                            if (std.mem.eql(u8, key, blk(kid).key.items) and blk(kid).index == at) continue;
                            stale(keys_why, "a key of an each", blk(kid).key.items, key);
                            break;
                        }
                    } else if (!same) {
                        var a: [20]u8 = undefined;
                        var b: [20]u8 = undefined;
                        stale(keys_why, "the item count of an each", numText(&a, st.kids.items.len), numText(&b, ks.len));
                        return;
                    }
                    if (sl.kind == SLOT_EACH_SEL) {
                        const s = callText(holeFn(i, sl.text, sl.key), NO_SITE);
                        defer H.dropStr(s);
                        if (!std.mem.eql(u8, st.key.items, slice(&s))) stale(why, "the selected key", st.key.items, slice(&s));
                    }
                    const hot: ?[]const u8 = hotKey(i, si, on);
                    for (blk(i).slots[si].kids.items) |kid| {
                        const k = blk(kid).key.items;
                        const on_path = if (hot) |h| std.mem.eql(u8, k, h) else false;
                        // A shape refresh skipped the kept items off the origin path.
                        const kwhy: Why = if (on_path and !dropped and !edited) why else if (WRITE == .shape and why == .none) .{ .shape = k } else qwhy;
                        verifyBlock(kid, if (on_path) on.? + 1 else null, kwhy);
                    }
                },
                SLOT_SHOW => {
                    const v = callFlag(holeFn(i, sl.text, sl.key), NO_SITE);
                    if (v != (st.kids.items.len > 0)) stale(why, "the flag of a show", if (v) "false" else "true", if (v) "true" else "false");
                    // A hidden part is not called: its holes can crash on the new model (`focus_try`).
                    if (v and st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
                },
                SLOT_SWITCH => {
                    const s = callText(holeFn(i, sl.text, sl.key), NO_SITE);
                    defer H.dropStr(s);
                    const same = std.mem.eql(u8, st.key.items, slice(&s));
                    if (!same) stale(why, "the key of a switch", st.key.items, slice(&s));
                    if (same and st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
                },
                SLOT_GATE => if (GATES) verifyBlock(st.kids.items[0], on, why),
                compile.DERIVE => {
                    verifyDerive(st, si);
                    if (st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
                },
                SLOT_AWAIT => {
                    const s = callText(holeFn(i, sl.text, sl.key), NO_SITE);
                    defer H.dropStr(s);
                    var ms: u32 = 0;
                    const key = if (DELAY) delayKey(slice(&s), &ms) else slice(&s);
                    if (!std.mem.eql(u8, st.key.items, key)) stale(why, "the key of an await", st.key.items, key);
                    if (st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
                },
                else => {},
            }
        }

        // -------------------------------------------------------------------
        // Lazy eaches (WN, `View.EachBy` kind 3; .tmp/design/v005/wn.md 3.2). A lazy slot mounts the
        // rows at places `[start, end)` of its list, plus the pinned row. The host owns the
        // window: it moves the places (`lazyRange`, a window move: no intro, outro or FLIP),
        // pins the row that holds the focus (`lazyPin`) and finds the place of a key
        // (`lazyFind`, for `scroll_to!`). After each refresh of the slot it gets one LAZY
        // record (`H.lazy`), from which it sizes its spacers. The holes of the slot read three
        // env entries after the slot's own: `start`, `end` and `pin` (the pinned place + 1, or
        // 0). The header hole gives the length, the edge keys (MC4b) and the key at the pinned
        // place (`Lift.lazy_header`), then the selected key with flag 2. Only a host with the
        // hook `lazy` has this code (`LAZY`).
        // -------------------------------------------------------------------

        /// The state of a lazy slot instance. `start` and `end`: the places the host asked
        /// for, not clamped (a list that grows again shows them); `at` and `to`: the clamped
        /// places of the last keys call. `pin`: the pinned place (NONE: none) and its key; the
        /// row stays mounted out of the places while the key at its place is the same.
        /// `anchor`: the place of the first row in view (NONE: none) and its key; a list
        /// write that moves that row reports the move in `shift` (scroll anchoring).
        /// `edges`: the edge keys of the last refresh (MC4b, `Edges`). The options: `initial`,
        /// `overscan`, `stripe` and `flags` (1: the items read outer fields; 2: a selection).
        pub const LazyState = struct {
            start: u32 = 0,
            end: u32 = 0,
            at: u32 = 0,
            to: u32 = 0,
            len: u32 = 0,
            pin: u32 = NONE,
            pin_key: std.ArrayList(u8) = .empty,
            anchor: u32 = NONE,
            anchor_key: std.ArrayList(u8) = .empty,
            shift: i32 = 0,
            initial: u32 = 50,
            overscan: u32 = 4,
            stripe: u32 = 2,
            flags: u32 = 0,
            edges: std.ArrayList(u8) = .empty,

            fn free(lz: *LazyState) void {
                lz.pin_key.deinit(gpa);
                lz.anchor_key.deinit(gpa);
                lz.edges.deinit(gpa);
                gpa.destroy(lz);
            }
        };

        /// The LAZY record, after each refresh of a lazy slot (its mount, a list write, a range
        /// move, a pin). `block` (a handle) and `slot` name it for `lazyRange`, `lazyPin` and
        /// `lazyFind`; `anchor` is its anchor node. `start` and `end`: its places, clamped to
        /// `len`; `pin`: the pinned place (NONE: none). `shift`: how many places the first row
        /// in view moved in this write; the host moves the range by it, as a window move, so that
        /// the row keeps its place on the screen. `range`: the subscription of its range handler
        /// (NONE: none), which the host fires with `Lazy.data`. Then its options.
        pub const LazyOp = struct { block: Handle, slot: u32, anchor: u32, len: u32, start: u32, end: u32, pin: u32, shift: i32, range: u32, initial: u32, overscan: u32, stripe: u32, first: u32 };

        /// A range move is being refreshed (`lazyRange`, `lazyPin`): the header and the keys of
        /// the slot are called, though the model did not change.
        var RANGE_MOVE: bool = false;
        /// The header of the refresh at hand was called (`lazyHead`): its edges as `Edges` reads
        /// them, and its selected key. Read before the rows of the slot refresh.
        var LAZY_HEADED: bool = false;
        pub var LAZY_EDGES: std.ArrayList(u8) = .empty;
        pub var LAZY_SEL: std.ArrayList(u8) = .empty;

        /// A header: "<len> <la> <lz> <lp> A Z P", then " S" with a selection.
        const Head = struct {
            len: u32 = 0,
            a: ?[]const u8 = null,
            z: ?[]const u8 = null,
            p: ?[]const u8 = null,
            sel: []const u8 = "",

            fn parse(s: []const u8) Head {
                var at: usize = 0;
                const n = Edges.len(s, &at) orelse 0;
                const len: u32 = @intCast(@min(n, NONE - 1));
                const ls = [3]?usize{ Edges.len(s, &at), Edges.len(s, &at), Edges.len(s, &at) };
                var ks: [3]?[]const u8 = .{ null, null, null };
                for (ls, &ks) |l, *k| {
                    const m = l orelse 0;
                    if (at + m > s.len) return .{ .len = len };
                    if (l != null) k.* = s[at .. at + m];
                    at += m + 1;
                }
                return .{ .len = len, .a = ks[0], .z = ks[1], .p = ks[2], .sel = if (at <= s.len) s[at..] else "" };
            }
        };

        /// Push (`push`) or pop the range of `lz` on the env: the entries its holes read.
        fn lazyEnv(lz: *const LazyState, push: bool) void {
            if (push) {
                for ([3]u64{ lz.start, lz.end, if (lz.pin == NONE) 0 else @as(u64, lz.pin) + 1 }) |v| ENV.append(gpa, v) catch H.oom();
            } else ENV.shrinkRetainingCapacity(ENV.items.len - 3);
            ENV_OK = false;
        }

        /// Call the header of lazy slot `sl` (slot `si` of block `i`): its length, its edges
        /// (`LAZY_EDGES`) and its selected key (`LAZY_SEL`). The pinned row is unpinned when
        /// the key at its place is not its key (it moved, or the list is shorter).
        noinline fn lazyHead(i: u32, si: u32, sl: *const Slot) void {
            const lz = blk(i).slots[si].lazy.?;
            lazyEnv(lz, true);
            const s = callText(sl.text, site(.keys, sl.deps));
            lazyEnv(lz, false);
            defer H.dropStr(s);
            const h = Head.parse(slice(&s));
            LAZY_HEADED = true;
            lz.len = h.len;
            if (lz.pin != NONE and !Edges.is(h.p, lz.pin_key.items)) {
                lz.pin = NONE;
                lz.pin_key.clearRetainingCapacity();
            }
            LAZY_EDGES.clearRetainingCapacity();
            var buf: [20]u8 = undefined;
            for ([2]?[]const u8{ h.a, h.z }) |k| {
                LAZY_EDGES.appendSlice(gpa, if (k) |x| numText(&buf, x.len) else "-") catch H.oom();
                LAZY_EDGES.append(gpa, ' ') catch H.oom();
            }
            LAZY_EDGES.appendSlice(gpa, h.a orelse "") catch H.oom();
            LAZY_EDGES.append(gpa, ' ') catch H.oom();
            LAZY_EDGES.appendSlice(gpa, h.z orelse "") catch H.oom();
            LAZY_SEL.clearRetainingCapacity();
            LAZY_SEL.appendSlice(gpa, h.sel) catch H.oom();
        }

        /// The keys of lazy slot `sl` with state `lz`: its places clamped to its length (kept in
        /// `at` and `to`), then the pinned place. The caller drops them.
        fn lazyKeys(lz: *LazyState, sl: *const Slot, at: Site) KeyList {
            lz.to = @min(lz.end, lz.len);
            lz.at = @min(lz.start, lz.to);
            lazyEnv(lz, true);
            defer lazyEnv(lz, false);
            return callKeys(sl.keys, at);
        }

        /// The watch of a lazy slot (`watchChanged`): flag 1, every row refreshes after a write
        /// that reaches it; flag 2, the selected key changed (its old one in SEL_OLD). Not on
        /// a range move.
        fn lazyWatch(i: u32, si: u32, sl: *const Slot) bool {
            const st = &blk(i).slots[si];
            const lz = st.lazy.?;
            if (RANGE_MOVE or (SETS and sl.deps & DEPS == 0)) return false;
            if (lz.flags & 1 != 0) return true;
            if (lz.flags & 2 == 0 or !LAZY_HEADED or std.mem.eql(u8, st.key.items, LAZY_SEL.items)) return false;
            SEL_OLD.clearRetainingCapacity();
            SEL_OLD.appendSlice(gpa, st.key.items) catch H.oom();
            st.key.clearRetainingCapacity();
            st.key.appendSlice(gpa, LAZY_SEL.items) catch H.oom();
            return true;
        }

        /// Mount lazy slot `si` of block `i`: places `[0, initial)` (a dev swap keeps the
        /// places of the view before it, `keepRanges`), its header, then its rows.
        noinline fn lazyMount(i: u32, si: u32, sl: *const Slot) void {
            const lz = gpa.create(LazyState) catch H.oom();
            lz.* = .{};
            // The options: "<initial> <overscan> <stripe> <flags>".
            const o = slice(sl.key);
            var at: usize = 0;
            for ([_]*u32{ &lz.initial, &lz.overscan, &lz.stripe, &lz.flags }) |f| {
                if (at < o.len) f.* = @intCast(@min(Edges.len(o, &at) orelse 0, NONE - 1));
            }
            lz.end = lz.initial;
            if (DEV and DEV_RANGE_AT < DEV_RANGES.items.len) {
                lz.start, lz.end = DEV_RANGES.items[DEV_RANGE_AT];
                DEV_RANGE_AT += 1;
            }
            blk(i).slots[si].lazy = lz;
            lazyHead(i, si, sl);
            // The selection and the edges before the rows: a lazy slot in a row calls its own header.
            if (lz.flags & 2 != 0) keepEdges(&blk(i).slots[si].key, LAZY_SEL.items);
            keepEdges(&lz.edges, LAZY_EDGES.items);
            const keys = lazyKeys(lz, sl, site(.keys, sl.keys_deps));
            defer H.dropKeys(keys);
            if (DEBUG) dbgKeys(keys.items());
            for (keys.items(), 0..) |*k, n| {
                var idx: u32 = @intCast(n);
                const key = splitKey(slice(k), &idx);
                appendKid(i, si, mountBlock(sl.child, i, .item, key, idx, anchorOf(i, sl)));
            }
            lazyRecord(i, si, sl);
        }

        /// The row of lazy slot `si` of block `i` at place `p` (in its places, not the pinned
        /// row), or null. The kids are in place order: the pinned row first when it is above the places.
        fn lazyKidAt(i: u32, si: u32, p: u32) ?u32 {
            const lz = blk(i).slots[si].lazy.?;
            const kids = blk(i).slots[si].kids.items;
            if (p < lz.at or p >= lz.to) return null;
            const k = p - lz.at + @intFromBool(lz.pin != NONE and lz.pin < lz.at);
            return if (k < kids.len) kids[k] else null;
        }

        /// The place of the row with key `key` in the places of lazy slot `si` of block `i`, or null.
        fn lazyPlaceOf(i: u32, si: u32, key: []const u8) ?u32 {
            const lz = blk(i).slots[si].lazy.?;
            var p = lz.at;
            while (p < lz.to) : (p += 1) {
                const id = lazyKidAt(i, si, p) orelse return null;
                if (std.mem.eql(u8, blk(id).key.items, key)) return p;
            }
            return null;
        }

        /// After the keys of lazy slot `si` of block `i` reconciled: the anchor shift (the first
        /// row in view moved by a list write), the rows that edit reports marked (`only`: then the
        /// kept rows refresh only when marked or hot), and the LAZY record.
        noinline fn lazyDone(i: u32, si: u32, sl: *const Slot, only: bool, hot: ?[]const u8, on: ?u32) void {
            const lz = blk(i).slots[si].lazy.?;
            lz.shift = 0;
            if (lz.anchor != NONE and !RANGE_MOVE) {
                if (lazyPlaceOf(i, si, lz.anchor_key.items)) |p| {
                    lz.shift = @as(i32, @intCast(p)) - @as(i32, @intCast(lz.anchor));
                    lz.anchor = p;
                }
            }
            if (only) {
                const deps = DEPS;
                DEPS = EDIT_DEPS;
                for (EDIT_UPDATED.items) |id| if (blk(id).live and blk(id).parent == i) refreshBlock(id, null);
                DEPS = deps;
                if (hot) |h| for (blk(i).slots[si].kids.items) |id| {
                    if (std.mem.eql(u8, blk(id).key.items, h)) refreshBlock(id, on.? + 1);
                };
            }
            lazyRecord(i, si, sl);
        }

        fn lazyRecord(i: u32, si: u32, sl: *const Slot) void {
            const lz = blk(i).slots[si].lazy.?;
            H.lazy(&.{ .block = handleOf(i), .slot = si, .anchor = anchorOf(i, sl), .len = lz.len, .start = lz.at, .end = lz.to, .pin = lz.pin, .shift = lz.shift, .range = rangeSub(blk(i).tmpl, sl), .initial = lz.initial, .overscan = lz.overscan, .stripe = lz.stripe, .first = firstRowNode(i, si) });
        }

        /// The first node of the first mounted row of lazy slot `si` of block `i`, or NONE: the
        /// rows stand before the anchor, and what stands before them is not of the list.
        fn firstRowNode(i: u32, si: u32) u32 {
            const kids = blk(i).slots[si].kids.items;
            return if (kids.len > 0) blk(kids[0]).base else NONE;
        }

        /// The subscription of the range handler of lazy slot `sl` in template `ti`: the SUB op
        /// right after its carrier (whose `a` is `sl.key`), or after the label scope that holds the
        /// handler's write labels (the op right after the carrier, `compile.isLabelScope`), or NONE.
        fn rangeSub(ti: u32, sl: *const Slot) u32 {
            const carrier: *const H.Op = @alignCast(@fieldParentPtr("a", sl.key));
            if (carrier.n != 2) return NONE;
            const next: *const H.Op = @ptrFromInt(@intFromPtr(carrier) + @sizeOf(H.Op));
            const scoped = compile.isLabelScope(next.code, next.n, slice(&next.a));
            const skip: usize = if (scoped) @sizeOf(H.Op) else 0;
            const at = @intFromPtr(next) + skip;
            for (tmpl(ti).subs, 0..) |*sb, k| {
                if (@intFromPtr(@as(*const H.Op, @alignCast(@fieldParentPtr("a", sb.kind)))) == at) return @intCast(k);
            }
            return NONE;
        }

        /// The edit reports of the running handler on lazy slot `si` of block `i`, a stored list
        /// (a row's index is its place). They mark the rows they update (`EDIT_UPDATED`, with
        /// `EDIT_DEPS`); a row at a place outside the slot's places is not called. 1: updates
        /// only (the rows stay); 2: a report inserts, removes or moves (the places reconcile,
        /// then only the marked and the hot rows refresh); 0: a report it cannot read (a full
        /// reconcile).
        noinline fn lazyEdits(i: u32, si: u32, sl: *const Slot, edits: u64) u8 {
            EDIT_UPDATED.clearRetainingCapacity();
            const kids = blk(i).slots[si].kids.items;
            const at = gpa.alloc(u64, kids.len) catch H.oom();
            defer gpa.free(at);
            const gone = std.math.maxInt(u64);
            for (kids, at) |id, *x| x.* = blk(id).index;
            var moves = false;
            var patched: u64 = 0;
            var p: usize = 0;
            while (p < EDIT_NUMS.items.len) {
                const head = EDIT_NUMS.items[p];
                const nums = EDIT_NUMS.items[p + 1 ..][0..@intCast(head >> 4)];
                p += 1 + nums.len;
                const op: EditOp = @fromBackingInt(@intCast(@as(u4, @truncate(head))));
                if ((op == .swap or op == .move or op == .insert) and nums.len != 2) return 0;
                if (op == .prepend and nums.len != 1) return 0;
                if (op == .update or op == .patch) {
                    const patch = op == .patch;
                    if (patch) {
                        if (!SETS) return 0;
                        if (nums.len == 0) return 0;
                        const wake = Compiler.fieldsWake(gpa, sl.fields, nums[0]);
                        if (wake & sl.keys_deps != 0) return 0;
                        patched |= wake;
                    } else patched |= edits;
                    const ix = nums[@intFromBool(patch)..];
                    for (kids, at) |id, x| {
                        if (x != gone and ((patch and ix.len == 0) or std.mem.indexOfScalar(u64, ix, x) != null)) EDIT_UPDATED.append(gpa, id) catch H.oom();
                    }
                    continue;
                }
                moves = true;
                for (at) |*x| {
                    if (x.* == gone) continue;
                    const v = x.*;
                    x.* = switch (op) {
                        .append => v,
                        .prepend => v + nums[0],
                        .insert => if (v >= nums[0]) v + nums[1] else v,
                        .remove => if (std.mem.indexOfScalar(u64, nums, v) != null) gone else v - distinctBelow(nums, v),
                        .keep => if (std.mem.indexOfScalar(u64, nums, v) != null) distinctBelow(nums, v) else gone,
                        .swap => if (v == nums[0]) nums[1] else if (v == nums[1]) nums[0] else v,
                        .move => if (v == nums[0]) nums[1] else if (nums[0] < nums[1] and v > nums[0] and v <= nums[1]) v - 1 else if (nums[1] < nums[0] and v >= nums[1] and v < nums[0]) v + 1 else v,
                        else => gone,
                    };
                }
            }
            EDIT_DEPS = if (patched != 0 and DEPS != compile.ALL) (DEPS & ~edits) | patched else DEPS;
            return if (moves) 2 else 1;
        }

        /// How many distinct numbers of `nums` are below `v` (a repeated index is one).
        fn distinctBelow(nums: []const u64, v: u64) u64 {
            var n: u64 = 0;
            for (nums, 0..) |x, k| {
                if (x < v and std.mem.indexOfScalar(u64, nums[0..k], x) == null) n += 1;
            }
            return n;
        }

        /// The block of lazy slot `si` of live block handle `bh`, or null.
        fn lazySlot(bh: Handle, si: u32) ?u32 {
            const i = liveBlock(bh) orelse return null;
            if (si >= blk(i).slots.len or tmpl(blk(i).tmpl).slots[si].kind != SLOT_LAZY) return null;
            return i;
        }

        /// Refresh lazy slot `si` of block `i` only, as a window move: the rows it mounts or
        /// unmounts play no intro, outro or FLIP, and the rows that stay are not refreshed.
        noinline fn rangeMove(i: u32, si: u32) void {
            setEnv(i);
            EPOCH += 1;
            STAT_CALLS = 0;
            if (DEBUG) STAT_KEYS = 0;
            if (DEBUG) DBG_SKIP = false;
            WRITE = .shape;
            WINDOW_MOVE = true;
            RANGE_MOVE = true;
            refreshSlot(i, si, null);
            WRITE = .full;
            WINDOW_MOVE = false;
            RANGE_MOVE = false;
            H.refreshed();
            if (DEBUG and CHECK and DBG_SKIP) verify();
            H.checked();
        }

        /// The host's range (a scroll, a resize, its first measure, `scroll_to!`): lazy slot `si`
        /// of block handle `bh` mounts places `[start, end)` (clamped to its length), as a window
        /// move; `view` is the place of the first row in view, its anchor. It calls no Roc update
        /// and writes no model.
        pub fn lazyRange(bh: Handle, si: u32, start: u32, end: u32, view: u32) void {
            if (!LAZY) @compileError("lazyRange: a host without `lazy`");
            const i = lazySlot(bh, si) orelse return;
            const lz = blk(i).slots[si].lazy.?;
            lz.start = start;
            lz.end = @max(start, end);
            rangeMove(i, si);
            lz.anchor = NONE;
            lz.anchor_key.clearRetainingCapacity();
            if (lazyKidAt(i, si, view)) |id| {
                lz.anchor = view;
                lz.anchor_key.appendSlice(gpa, blk(id).key.items) catch H.oom();
            }
        }

        /// The row that holds the focus in lazy slot `si` of block handle `bh`: the block handle
        /// of the row or of a block in it (NO_HANDLE: no row holds it). The pinned row stays mounted
        /// out of the places while the key at its place is its key. A pin out of the places
        /// that goes unmounts its row (a window move); else only the LAZY record.
        pub fn lazyPin(bh: Handle, si: u32, row: Handle) void {
            if (!LAZY) @compileError("lazyPin: a host without `lazy`");
            const i = lazySlot(bh, si) orelse return;
            const lz = blk(i).slots[si].lazy.?;
            const sl = &tmpl(blk(i).tmpl).slots[si];
            const was_out = lz.pin != NONE and (lz.pin < lz.at or lz.pin >= lz.to);
            var place: u32 = NONE;
            if (row != NO_HANDLE) {
                var r = liveBlock(row) orelse return;
                while (blk(r).parent != i) r = if (blk(r).parent == NONE) return else blk(r).parent;
                const key = blk(r).key.items;
                place = lazyPlaceOf(i, si, key) orelse return;
                if (place == lz.pin) return;
                lz.pin_key.clearRetainingCapacity();
                lz.pin_key.appendSlice(gpa, key) catch H.oom();
            } else if (lz.pin == NONE) return;
            lz.pin = place;
            if (place == NONE) lz.pin_key.clearRetainingCapacity();
            if (was_out) rangeMove(i, si) else lazyRecord(i, si, sl);
        }

        /// The place of the row with key `key` in the list that lazy slot `si` of block handle
        /// `bh` shows, or null (`scroll_to!` with `Key`): one keys call over every place, O(n).
        pub fn lazyFind(bh: Handle, si: u32, key: []const u8) ?u32 {
            if (!LAZY) @compileError("lazyFind: a host without `lazy`");
            const i = lazySlot(bh, si) orelse return null;
            const sl = &tmpl(blk(i).tmpl).slots[si];
            setEnv(i);
            for ([3]u64{ 0, NONE, 0 }) |v| ENV.append(gpa, v) catch H.oom();
            ENV_OK = false;
            const keys = callKeys(sl.keys, site(.keys, sl.keys_deps));
            defer H.dropKeys(keys);
            ENV.shrinkRetainingCapacity(ENV.items.len - 3);
            ENV_OK = false;
            for (keys.items(), 0..) |*k, n| {
                var idx: u32 = 0;
                if (std.mem.eql(u8, splitKey(slice(k), &idx), key)) return @intCast(n);
            }
            return null;
        }

        /// Level 2 dev swap: the places of each lazy slot under block `i` (document order),
        /// which the new mount takes in the same order (`lazyMount`).
        var DEV_RANGES: std.ArrayList([2]u32) = .empty;
        var DEV_RANGE_AT: usize = 0;

        fn keepRanges(i: u32) void {
            for (blk(i).slots) |*st| {
                if (st.lazy) |lz| DEV_RANGES.append(gpa, .{ lz.start, lz.end }) catch H.oom();
                for (st.kids.items) |k| keepRanges(k);
            }
        }

        /// The dev warning (WN): a host built with `dev` and the hook `bigEach(i, si, n)` hears,
        /// once for each `{#each}` of a template in the session, of an each that is not lazy
        /// with BIG_ROWS rows or more mounted. A release host has none of it.
        const BIG = DEV and @hasDecl(H, "bigEach");
        pub const BIG_ROWS = 1000;
        pub var BIG_SEEN: std.ArrayList(u64) = .empty;

        noinline fn bigEach(i: u32, si: u32) void {
            const n = blk(i).slots[si].kids.items.len;
            if (n < BIG_ROWS) return;
            if (!bigNew(i, si)) return;
            H.bigEach(i, si, @intCast(n));
        }

        /// True once for each `{#each}` (template and slot) of the session.
        fn bigNew(i: u32, si: u32) bool {
            const id = @as(u64, blk(i).tmpl) << 32 | si;
            if (std.mem.indexOfScalar(u64, BIG_SEEN.items, id) != null) return false;
            BIG_SEEN.append(gpa, id) catch H.oom();
            return true;
        }

        /// The same warning for a host whose release build has no hook at the mount (DVUI,
        /// macOS): the host's dev poll (`boink dev`) calls `devBigEach`, which looks at the live
        /// blocks for an each that is not lazy with BIG_ROWS rows or more, and the host hook
        /// `bigEachLate(text)` hears the text of each of them once. A release build never calls it.
        pub fn devBigEach() void {
            if (!(DEV and @hasDecl(H, "bigEachLate"))) return;
            for (BLOCKS.items, 0..) |*b, i| {
                if (!b.live) continue;
                for (b.slots, 0..) |*st, si| {
                    if (st.kids.items.len < BIG_ROWS or tmpl(b.tmpl).slots[si].kind == SLOT_LAZY) continue;
                    if (!bigNew(@intCast(i), @intCast(si))) continue;
                    // The text of the web host's warning, with no `fmt` (a release host has this code).
                    var buf: [160]u8 = undefined;
                    var n: usize = 0;
                    const parts = [_][]const u8{ "boink: the {#each} of template ", "", " (slot ", "", ") mounted ", "", " rows. Add lazy to mount only the rows in view (GUIDE, Lazy lists)." };
                    const nums = [_]u32{ b.tmpl, @intCast(si), @intCast(st.kids.items.len) };
                    for (parts, 0..) |t, k| {
                        if (k % 2 == 1) {
                            n += std.fmt.printInt(buf[n..], nums[k / 2], 10, .lower, .{});
                        } else {
                            @memcpy(buf[n..][0..t.len], t);
                            n += t.len;
                        }
                    }
                    H.bigEachLate(buf[0..n]);
                }
            }
        }

        // -------------------------------------------------------------------
        // Dev mode, level 2 (docs/TEMPLATES_DESIGN.md 12.1): new specs of the root op list,
        // with no build. Only a host with `H.dev` has this code; a release host has none.
        // -------------------------------------------------------------------

        const DEV = @hasDecl(H, "dev") and H.dev;
        /// The root op list whose functions the ops of the last swap borrow.
        var DEV_VIEW: ?RocTemplate = null;
        /// The op list of the last swap (the strings are ours, the functions are borrowed).
        var DEV_OPS: []H.Op = &.{};

        /// One op of a spec: as a `boink_spec_K` record of the generated module.
        const DevSpec = struct { c: u8, n: u32, i: u64, j: u64, a: []const u8, b: []const u8 };

        /// Read the specs from boink dev: "B<count>;" and the base ops (the spec of the
        /// first root op list), then "N<count>;" and the new ops. One op is
        /// "c,n,i,j,alen,blen;" and then the bytes of `a` and `b`.
        fn devRead(s: []const u8, p: *usize, tag: u8) ?[]DevSpec {
            if (p.* >= s.len or s[p.*] != tag) return null;
            p.* += 1;
            const count = devNum(s, p, ';') orelse return null;
            if (count > s.len) return null;
            const out = gpa.alloc(DevSpec, @intCast(count)) catch H.oom();
            for (out) |*o| {
                var f: [6]u64 = undefined;
                for (&f, 0..) |*x, k| x.* = devNum(s, p, if (k == 5) ';' else ',') orelse return devFree(out);
                if (f[0] > 255 or f[1] > NONE or f[4] > s.len or f[5] > s.len or p.* + f[4] + f[5] > s.len) return devFree(out);
                const la: usize = @intCast(f[4]);
                const lb: usize = @intCast(f[5]);
                o.* = .{ .c = @intCast(f[0]), .n = @intCast(f[1]), .i = f[2], .j = f[3], .a = s[p.*..][0..la], .b = s[p.* + la ..][0..lb] };
                p.* += la + lb;
            }
            return out;
        }

        fn devFree(x: []DevSpec) ?[]DevSpec {
            gpa.free(x);
            return null;
        }

        fn devNum(s: []const u8, p: *usize, end: u8) ?u64 {
            var v: u64 = 0;
            const start = p.*;
            while (p.* < s.len and s[p.*] != end) : (p.* += 1) {
                const d = s[p.*] -% '0';
                if (d > 9) return null;
                v = v *% 10 +% d;
            }
            if (p.* == start or p.* == s.len) return null;
            p.* += 1;
            return v;
        }

        fn isTextCode(c: u8) bool {
            return c == compile.TEXT_OF or c == OP_SHOW or c == OP_SWITCH or (c >= compile.ATTR and c <= compile.STYLE);
        }

        fn isActCode(c: u8) bool {
            return c == compile.SUB or (c >= compile.ON and c <= compile.ON + 7);
        }

        /// The op of the first list whose function of kind `f` has number `num` (and `j`
        /// for a handler), from the base spec; null when the base has none.
        fn devFind(base: []const DevSpec, comptime f: enum { text, keys, act, branch, derive, await_ }, num: u64, j: u64) ?usize {
            for (base, 0..) |o, k| {
                const hit = switch (f) {
                    .text => (isTextCode(o.c) and o.i == num) or ((o.c == OP_EACH_SEL or o.c == compile.LAZY) and o.j == num) or (o.c == compile.AWAIT and o.i == num),
                    .keys => (o.c == OP_EACH or o.c == OP_EACH_SEL or o.c == compile.LAZY) and o.i == num,
                    .act => isActCode(o.c) and o.i == num and o.j == j,
                    .branch => o.c == OP_SWITCH and o.j == num,
                    .derive => o.c == compile.DERIVE and o.i == num,
                    // An await (AW3): `j` is boink's await number, `act` its start box.
                    .await_ => o.c == compile.AWAIT and o.j == num,
                };
                if (hit) return k;
            }
            return null;
        }

        const OP_EACH = compile.EACH;
        const OP_EACH_SEL = compile.EACH_SEL;
        const OP_SHOW = compile.SHOW;
        const OP_SWITCH = compile.SWITCH;

        /// Level 2: build the ops of the new spec from the boxed functions of the first
        /// root op list (by kind and number, through the base spec), compile them, and
        /// mount the view again with the model the engine holds. False, and no change,
        /// when the base spec is not the first op list or a number has no function there.
        /// `view` is a new root op list of the running build (the host calls its view again):
        /// the same functions as the first one, by kind and number. The engine keeps it while
        /// the new ops borrow its functions, and drops it with `H.dropLowered` after.
        pub fn devSwap(s: []const u8, view: RocTemplate) bool {
            if (!DEV) @compileError("devSwap: a host without `dev`");
            const first = view.ops.items();
            var p: usize = 0;
            const base = devRead(s, &p, 'B') orelse return false;
            defer gpa.free(base);
            const new = devRead(s, &p, 'N') orelse return false;
            defer gpa.free(new);
            if (base.len != first.len or new.len == 0) return false;
            for (base, first) |b, o| {
                if (b.c != o.code or b.n != o.n or !std.mem.eql(u8, b.a, slice(&o.a)) or !std.mem.eql(u8, b.b, slice(&o.b))) return false;
            }
            const out = gpa.alloc(H.Op, new.len) catch H.oom();
            for (new, out) |x, *o| {
                // The fields an op of this code does not use keep the first op's functions.
                o.* = first[0];
                if (isTextCode(x.c)) o.text = first[devFind(base, .text, x.i, 0) orelse return devUndo(out)].text;
                // A lazy each (WN): `i` its keys, `j` its header, as an each with a selection.
                if (x.c == OP_EACH or x.c == OP_EACH_SEL or x.c == compile.LAZY) o.keys = first[devFind(base, .keys, x.i, 0) orelse return devUndo(out)].keys;
                if (x.c == OP_EACH_SEL or x.c == compile.LAZY) o.text = first[devFind(base, .text, x.j, 0) orelse return devUndo(out)].text;
                if (isActCode(x.c)) o.act = first[devFind(base, .act, x.i, x.j) orelse return devUndo(out)].act;
                if (x.c == OP_SWITCH) o.branch = first[devFind(base, .branch, x.j, 0) orelse return devUndo(out)].branch;
                if (x.c == compile.DERIVE) o.branch = first[devFind(base, .derive, x.i, 0) orelse return devUndo(out)].branch;
                if (x.c == compile.AWAIT) {
                    o.text = first[devFind(base, .text, x.i, 0) orelse return devUndo(out)].text;
                    o.act = first[devFind(base, .await_, x.j, 0) orelse return devUndo(out)].act;
                }
                o.code = x.c;
                o.n = x.n;
            }
            // Only now the strings: a failed lookup above leaves nothing to drop.
            for (new, out) |x, *o| {
                o.a = H.rocStr(x.a);
                o.b = H.rocStr(x.b);
            }
            // The new root must be block 0 again, where `refreshAll`, `verify` and `rootBlock`
            // start. The old root is freed last, so `newBlock` takes its index first. But a
            // block whose generation wraps is not used again (`freeBlock`): the root's index is,
            // after 2^21 swaps (dev mode only: a handle of its first generation is that old).
            const wraps = BLOCKS.items.len > 0 and blk(0).gen == GEN_MAX;
            // The lazy eaches keep their places over the swap (WN, level 2): the new mount takes
            // them in the same order (`lazyMount`).
            if (LAZY) if (rootBlock()) |r| keepRanges(r);
            // The old view goes: its blocks (with their nodes and subscriptions), the switch
            // branches with their Roc op lists, and the templates.
            for (BLOCKS.items, 0..) |b, k| if (b.live and b.kind == .root and b.parent == NONE) removeBlock(@intCast(k));
            if (wraps and !blk(0).live) FREE_BLOCKS.append(gpa, 0) catch H.oom();
            for (SWITCH.items, 0..) |e, k| if (e.child != NONE) freeEntry(@intCast(k));
            freeTemplates();
            for (DEV_OPS) |o| {
                H.dropStr(o.a);
                H.dropStr(o.b);
            }
            gpa.free(DEV_OPS);
            DEV_OPS = out;
            // The first root op list (from the start) stays, as without dev mode.
            if (DEV_VIEW) |v| H.dropLowered(v);
            DEV_VIEW = view;
            const root = compileOps(out, &.{});
            EPOCH += 1;
            if (mountBlock(root, NONE, .root, "", 0, NONE) != 0) H.fail("engine: the root of a dev swap is not block 0");
            if (LAZY) {
                DEV_RANGES.clearRetainingCapacity();
                DEV_RANGE_AT = 0;
            }
            return true;
        }

        /// Free what `devSwap` keeps to the end: the templates (`freeAllTemplates`), the op
        /// list of the last swap with its strings, and the root op list whose functions it
        /// borrows (`H.dropLowered`). At exit, after the host removed every block
        /// (`removeRoot`). A host without a swap may call it too: it then frees the templates.
        pub fn devDeinit() void {
            if (!DEV) @compileError("devDeinit: a host without `dev`");
            // The templates point into the strings of DEV_OPS: they go first.
            freeAllTemplates();
            for (DEV_OPS) |o| {
                H.dropStr(o.a);
                H.dropStr(o.b);
            }
            gpa.free(DEV_OPS);
            DEV_OPS = &.{};
            if (DEV_VIEW) |v| H.dropLowered(v);
            DEV_VIEW = null;
            // The buffers of the lazy slot and of the dev warning (WN).
            if (LAZY) {
                DEV_RANGES.deinit(gpa);
                DEV_RANGES = .empty;
            }
            if (BIG) {
                BIG_SEEN.deinit(gpa);
                BIG_SEEN = .empty;
            }
        }

        fn devUndo(out: []H.Op) bool {
            gpa.free(out);
            return false;
        }
    };
}

/// An indexed key of an `each` over a derived index list (docs/TEMPLATES_DESIGN.md 5.12):
/// "\x01<index> <key>". The item's env entry is the index into the source list,
/// not its position, so the item reads and writes its source element. Gives the
/// key, and sets `at.*` to the index (left as it is for a plain key). A key with
/// \x01 and no digits before the space is plain.
pub noinline fn splitKey(k: []const u8, at: *u32) []const u8 {
    if (k.len == 0 or k[0] != 1) return k;
    var v: u32 = 0;
    var p: usize = 1;
    while (p < k.len and k[p] != ' ') : (p += 1) {
        const d = k[p] -% '0';
        if (d > 9) return k;
        v = v *% 10 +% d;
    }
    if (p == 1 or p == k.len) return k;
    at.* = v;
    return k[p + 1 ..];
}

test "splitKey: an indexed key gives its source index; Lift's filler keys stay plain" {
    var at: u32 = 7;
    try std.testing.expectEqualStrings("k9", splitKey("\x0112 k9", &at));
    try std.testing.expectEqual(@as(u32, 12), at);
    at = 7;
    for ([_][]const u8{ "\x01gap 3", "\x01fill 2", "\x01 x", "\x0112", "plain", "" }) |k| {
        try std.testing.expectEqualStrings(k, splitKey(k, &at));
        try std.testing.expectEqual(@as(u32, 7), at);
    }
}

// The derive child form (K2), by op code. Below DERIVE a list, switch, subscription or select
// list keeps the functions of the table it was compiled from, so a child with one cannot keep
// its nodes for a new table; nor can one with a derive or a handler (DERIVE and up). Its
// reader ops are its holes and `show` flags. One bit per code: smaller wasm than a chain of
// compares.
const NEW_SHAPE: u16 = 1 << compile.EACH | 1 << compile.SWITCH | 1 << compile.SUB | 1 << compile.EACH_SEL;
const CHILD_READERS: u16 = 1 << compile.TEXT_OF | 1 << compile.SHOW | 1 << compile.ATTR | 1 << compile.PROP | 1 << compile.BOOL | 1 << compile.STYLE;

fn keepsShape(c: u8) bool {
    return c < compile.DERIVE and NEW_SHAPE >> @as(u4, @intCast(c)) & 1 == 0;
}

fn isChildReader(c: u8) bool {
    return c < compile.DERIVE and CHILD_READERS >> @as(u4, @intCast(c)) & 1 != 0;
}

test "derive child form: the ops that keep its shape for a new table, and its reader ops (K2)" {
    for (0..256) |k| {
        const c: u8 = @intCast(k);
        const keeps = c < compile.DERIVE and c != compile.EACH and c != compile.SWITCH and c != compile.SUB and c != compile.EACH_SEL;
        try std.testing.expectEqual(keeps, keepsShape(c));
        const reader = c == compile.TEXT_OF or c == compile.SHOW or (c >= compile.ATTR and c <= compile.STYLE);
        try std.testing.expectEqual(reader, isChildReader(c));
    }
    try std.testing.expect(!keepsShape(compile.DERIVE) and !keepsShape(compile.ON) and !keepsShape(compile.SWITCH));
}
test {
    _ = @import("engine_scope_test.zig");
    _ = @import("engine_style_test.zig");
    _ = @import("engine_raw_test.zig");
    _ = @import("engine_each_with_test.zig");
    _ = @import("engine_anim_test.zig");
    _ = @import("engine_derive_test.zig");
    _ = @import("engine_derive_tree_test.zig");
    _ = @import("engine_writers_test.zig");
    _ = @import("engine_arms_test.zig");
    _ = @import("engine_await_test.zig");
    _ = @import("engine_lazy_test.zig");
    _ = @import("engine_index_test.zig");
    _ = @import("engine_origin_test.zig");
    _ = @import("engine_context_test.zig");
    _ = @import("engine_edits_test.zig");
}
