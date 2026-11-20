//! The desktop engine (docs/gpu/DESIGN.md 6.10, phase 7): the block host's engine
//! (`platforms/shpadoinkle/host/host.zig`, rule 6.6 and 4.6 of
//! docs/ROC_SHPADOINKLE_WITH_SIGNALS.md) forked for 64-bit native code, with its DOM
//! op stream replaced by calls on a comptime `Sink` (the retained tree, `tree.zig`).
//!
//! What is the same as the block host: templates compiled once (`compile.zig`, here
//! node prototypes), blocks with a cell per hole and the child blocks of their slots,
//! handles with generations, the env of `each` items, the refresh after a write (only
//! the cells that changed are written), the keyed reconcile with one LIS
//! (`keyed.zig`), the handler modes (`up`, `quiet`, `shape`), the equality gates of
//! `each_eq`/`focus_eq` (docs/gpu/improve-A-model.md 1.4) and the debug check of the
//! conventions (unique keys, quiet and shape handlers, `focus_keyed`, gates).
//!
//! What differs: no wasm exports, no JS effect queue (replies and tasks are the
//! scheduler's, phase 10), no style-attribute groups (the tree keeps each style hole),
//! subscriptions are nodes (`compile.zig`), no model capture check yet (needs
//! allocator headers; DESIGN.md 6.14 puts it last). Roc is called through `roc.zig`.
//!
//! Sink calls (each with node handles; a block's nodes are `base + proto index`):
//! `template(ti, descs, attrs)` once per template before its first clone,
//! `clone(ti, base, before)`, `text(node, bytes)`, `attr(node, attr, hole kind, name,
//! bytes, flag)`, `on(node, event, block, handler)`, `sub(node, block, index, kind,
//! arg)`, `unsub(block, index)`, `move(first, last, before)`, `remove(first, last)`.
//! `before` NONE means the end of the root container.
const std = @import("std");
const roc = @import("../roc.zig");
const abi = roc.abi;
const keyed = @import("keyed.zig");
pub const compile = @import("compile.zig");

const RocStr = abi.RocStr;
const Callable = abi.RocErasedCallable;
const EnvList = abi.RocListWith(u64, false);
const KeyList = abi.RocList(RocStr);
// Op layout, derived from the entry point types, so a change in Template.roc fails here.
const RocTemplate = abi.Template;
const Op = abi.TemplateOps;
// The one argument of a boxed hole, handler or subscription (Template.Call).
const CallArg = abi.__AnonStruct_68bb6c7b15edbf44;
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
        @FieldType(CallArg, "ev") != RocStr or @FieldType(CallArg, "block") != u32) @compileError("Template.Call layout");
}

const HOLE_BOOL = compile.HOLE_BOOL;
const HOLE_TEXT = compile.HOLE_TEXT;
const SLOT_EACH = compile.SLOT_EACH;
const SLOT_SHOW = compile.SLOT_SHOW;
const SLOT_SWITCH = compile.SLOT_SWITCH;
const SLOT_KEYED = compile.SLOT_KEYED;
const SLOT_EACH_SEL = compile.SLOT_EACH_SEL;
const SLOT_EACH_DEPS = compile.SLOT_EACH_DEPS;
const SLOT_GATE = compile.SLOT_GATE;

pub const NONE = compile.NONE;

fn strOf(s: *const RocStr) []const u8 {
    return s.asSlice();
}

/// A small (inline) empty string: `asSlice` of a heap string with no bytes would cast null.
const EMPTY_STR = RocStr.empty();
const Compiler = compile.Compiler(Op, RocStr, Callable, strOf);
pub const Tmpl = Compiler.Template;
const Hole = Compiler.Hole;
const Slot = Compiler.Slot;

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

        // -------------------------------------------------------------------
        // Templates. The Roc op lists are kept for the whole run (names in the
        // templates point into them) and dropped by `deinit`.
        // -------------------------------------------------------------------

        const TInfo = struct {
            t: *Tmpl,
            sent: bool = false,
            /// Node handle bases of freed blocks of this template, for reuse.
            free: std.ArrayList(u32) = .empty,
        };

        var TMPLS: std.ArrayList(TInfo) = .empty;
        /// Every lowered template (the root and each switch branch), dropped at the end.
        var LOWERED: std.ArrayList(RocTemplate) = .empty;

        fn addTemplate(_: *anyopaque, t: Tmpl) std.mem.Allocator.Error!u32 {
            for (t.slots) |sl| HAS_GATE = HAS_GATE or sl.gated;
            const p = try gpa.create(Tmpl);
            p.* = t;
            try TMPLS.append(gpa, .{ .t = p });
            return @intCast(TMPLS.items.len - 1);
        }

        /// Compile lowered ops. Returns the index of the root template.
        fn addTemplates(t: RocTemplate) u32 {
            LOWERED.append(gpa, t) catch oom();
            const items = t.ops.items();
            if (items.len == 0) trap("engine: a template without ops");
            var unused: u8 = 0;
            return Compiler.compile(gpa, items, t.gates.items(), &EMPTY_STR, &unused, addTemplate) catch trap("engine: a malformed template");
        }

        inline fn tmpl(ti: u32) *const Tmpl {
            return TMPLS.items[ti].t;
        }

        fn sendTemplate(ti: u32) void {
            const info = &TMPLS.items[ti];
            if (info.sent) return;
            info.sent = true;
            const d = info.t.describe(gpa) catch oom();
            SINK.template(ti, d.descs, d.attrs);
        }

        // One template for each switch key, shared by all blocks of a template slot.
        const SwitchEntry = struct { tmpl: u32, slot: u32, key: []u8, child: u32 };
        var SWITCH: std.ArrayList(SwitchEntry) = .empty;

        fn branchTemplate(ti: u32, si: u32, key: []const u8) u32 {
            for (SWITCH.items) |e| {
                if (e.tmpl == ti and e.slot == si and std.mem.eql(u8, e.key, key)) return e.child;
            }
            const sl = &tmpl(ti).slots[si];
            var lowered: RocTemplate = undefined;
            var arg = roc.str(key);
            roc.callErased(sl.branch, &lowered, &arg);
            const child = addTemplates(lowered);
            SWITCH.append(gpa, .{ .tmpl = ti, .slot = si, .key = gpa.dupe(u8, key) catch oom(), .child = child }) catch oom();
            return child;
        }

        // -------------------------------------------------------------------
        // Blocks. A handle is the index plus a generation, so a late event for a
        // removed block is dropped.
        // -------------------------------------------------------------------

        pub const Kind = enum(u8) { root, item, part, keyed };

        const Cell = struct { text: std.ArrayList(u8) = .empty, flag: bool = false };

        const SlotState = struct {
            kids: std.ArrayList(u32) = .empty,
            /// The current key of a switch, the selected key of an each with a
            /// selection, or the fingerprint of the shared state of an `each_shared`.
            key: std.ArrayList(u8) = .empty,
        };

        const Block = struct {
            gen: u32 = 0,
            tmpl: u32 = 0,
            parent: u32 = NONE,
            kind: Kind = .root,
            /// Position in the parent `each`: the env entry of this block.
            index: u32 = 0,
            /// Item key or `focus_keyed` key.
            key: std.ArrayList(u8) = .empty,
            base: u32 = 0,
            /// Refresh number of the mount. A block mounted in this refresh is not refreshed again.
            epoch: u32 = 0,
            /// Refresh number of the last change of `index` (the item moved): gates in it do not apply then.
            moved: u32 = 0,
            /// Refresh number of the last skip of this block by a gate (for the debug check).
            skipped: u32 = 0,
            live: bool = false,
            cells: []Cell = &.{},
            slots: []SlotState = &.{},
        };

        const GEN_SHIFT: u5 = 20;
        const IDX_MASK: u32 = (1 << GEN_SHIFT) - 1;

        var BLOCKS: std.ArrayList(Block) = .empty;
        var FREE_BLOCKS: std.ArrayList(u32) = .empty;
        /// Node handle 0 is the sink's root container.
        var NEXT_HANDLE: u32 = 1;
        var EPOCH: u32 = 0;
        var LIVE: u32 = 0;

        inline fn blk(i: u32) *Block {
            return &BLOCKS.items[i];
        }

        fn handleOf(i: u32) u32 {
            return i | (blk(i).gen << GEN_SHIFT);
        }

        fn newBlock() u32 {
            if (FREE_BLOCKS.pop()) |i| return i;
            const i: u32 = @intCast(BLOCKS.items.len);
            if (i > IDX_MASK) trap("engine: too many blocks");
            BLOCKS.append(gpa, .{}) catch oom();
            return i;
        }

        fn takeBase(ti: u32) u32 {
            if (TMPLS.items[ti].free.pop()) |b| return b;
            const b = NEXT_HANDLE;
            NEXT_HANDLE += tmpl(ti).nrefs();
            return b;
        }

        /// First node of a block. A lead slot puts its children before its anchor.
        fn firstNode(i: u32) u32 {
            const b = blk(i);
            const t = tmpl(b.tmpl);
            if (t.lead > 0) {
                const kids = b.slots[t.lead - 1].kids.items;
                if (kids.len > 0) return firstNode(kids[0]);
            }
            return b.base + t.first;
        }

        fn lastNode(i: u32) u32 {
            const b = blk(i);
            return b.base + tmpl(b.tmpl).last;
        }

        /// Free a block and its children, and stop their subscriptions. The caller removes the nodes.
        fn freeBlock(i: u32) void {
            // The scheduler first (its tasks are canceled, R6/R7; R9 keeps the env), while
            // the block and its parents are intact.
            if (on_free) |f| f(handleOf(i));
            const b = blk(i);
            for (0..tmpl(b.tmpl).subs.len) |si| SINK.unsub(handleOf(i), @intCast(si));
            for (b.slots) |*s| {
                for (s.kids.items) |k| freeBlock(k);
                s.kids.deinit(gpa);
                s.key.deinit(gpa);
            }
            for (b.cells) |*c| c.text.deinit(gpa);
            gpa.free(b.cells);
            gpa.free(b.slots);
            b.key.deinit(gpa);
            TMPLS.items[b.tmpl].free.append(gpa, b.base) catch oom();
            const gen = (b.gen + 1) & (NONE >> GEN_SHIFT);
            b.* = .{ .gen = gen };
            LIVE -= 1;
            // A slot whose generation wraps is not used again, so an old handle never names a new block.
            if (gen != 0) FREE_BLOCKS.append(gpa, i) catch oom();
        }

        fn removeBlock(i: u32) void {
            SINK.remove(firstNode(i), lastNode(i));
            freeBlock(i);
        }

        // -------------------------------------------------------------------
        // Calls into Roc. Holes, handlers and branches are boxed functions that
        // the host calls directly (Template.roc). The host borrows the function;
        // the callee consumes its one argument, so the host adds a reference to
        // the model when it keeps it.
        // -------------------------------------------------------------------

        var MODEL: abi.RocBox = null;

        // The env of the current block: the item indexes of the `each` blocks around it.
        var ENV: std.ArrayList(u64) = .empty;
        var ENV_LIST: EnvList = EnvList.empty();
        var ENV_OK: bool = true;

        fn envPush(i: u64) void {
            ENV.append(gpa, i) catch oom();
            ENV_OK = false;
        }
        fn envPop() void {
            _ = ENV.pop();
            ENV_OK = false;
        }

        /// The env as a Roc list, with one reference for the callee.
        fn envArg() EnvList {
            if (!ENV_OK) {
                if (ENV_LIST.elements_ptr != null) ENV_LIST.decref(&roc.host);
                ENV_LIST = if (ENV.items.len == 0) EnvList.empty() else EnvList.fromSlice(ENV.items, &roc.host);
                ENV_OK = true;
            }
            if (ENV_LIST.elements_ptr != null) ENV_LIST.incref(1);
            return ENV_LIST;
        }

        /// The argument of a hole call: one more reference to the model, which the host keeps.
        fn holeArg() CallArg {
            abi.increfBox(MODEL, 1);
            return .{ .model = MODEL, .env = envArg(), .ev = RocStr.empty(), .block = 0 };
        }

        /// Holes and keys holes called in the last mount or refresh: `TestHost.evals`
        /// counts the same (tests/unit/desktop/Todos.roc). The debug check does not count.
        pub var STAT_CALLS: u32 = 0;

        fn callText(f: Callable) RocStr {
            STAT_CALLS += 1;
            var arg = holeArg();
            var s: RocStr = undefined;
            roc.callErased(f, &s, &arg);
            return s;
        }

        /// A boolean hole gives "" for false.
        fn callFlag(f: Callable) bool {
            const s = callText(f);
            const v = s.len() > 0;
            s.decref(&roc.host);
            return v;
        }

        fn callKeys(f: Callable) KeyList {
            STAT_CALLS += 1;
            var arg = holeArg();
            var ks: KeyList = undefined;
            roc.callErased(f, &ks, &arg);
            return ks;
        }

        fn dropKeys(ks: KeyList) void {
            abi.decrefListOfStr(ks, &roc.host);
        }

        // -------------------------------------------------------------------
        // Mount
        // -------------------------------------------------------------------

        fn writeHole(i: u32, h: *const Hole, value: []const u8, flag: bool) void {
            const node = blk(i).base + h.ref;
            if (h.kind == HOLE_TEXT) {
                SINK.text(node, value);
            } else {
                SINK.attr(node, h.attr, h.kind, strOf(h.name), value, flag);
            }
        }

        /// Call a hole and update its cell. `force` writes the sink even when the value is the same (mount).
        fn runHole(i: u32, hi: usize, force: bool) void {
            const holes = tmpl(blk(i).tmpl).holes;
            const h = &holes[hi];
            if (h.kind == HOLE_BOOL) {
                const v = callFlag(h.f);
                const cell = &blk(i).cells[hi];
                if (v != cell.flag or force) {
                    cell.flag = v;
                    writeHole(i, h, "", v);
                }
                return;
            }
            const s = callText(h.f);
            defer s.decref(&roc.host);
            const v = s.asSlice();
            const cell = &blk(i).cells[hi];
            if (force or !std.mem.eql(u8, cell.text.items, v)) {
                cell.text.clearRetainingCapacity();
                cell.text.appendSlice(gpa, v) catch oom();
                writeHole(i, h, cell.text.items, false);
            }
        }

        /// Mount template `ti` before node `before` (NONE: at the end of the root).
        fn mountBlock(ti: u32, parent: u32, kind: Kind, key: []const u8, index: u32, before: u32) u32 {
            sendTemplate(ti);
            const t = tmpl(ti);
            const i = newBlock();
            const cells = gpa.alloc(Cell, t.holes.len) catch oom();
            @memset(cells, .{});
            const slots = gpa.alloc(SlotState, t.slots.len) catch oom();
            @memset(slots, .{});
            const b = blk(i);
            b.* = .{ .gen = b.gen, .tmpl = ti, .parent = parent, .kind = kind, .index = index, .base = takeBase(ti), .epoch = EPOCH, .live = true, .cells = cells, .slots = slots };
            b.key.appendSlice(gpa, key) catch oom();
            LIVE += 1;
            SINK.clone(ti, b.base, before);
            if (kind == .item) envPush(index);
            defer if (kind == .item) envPop();
            for (0..t.holes.len) |hi| runHole(i, hi, true);
            for (t.handlers, 0..) |*hd, k| SINK.on(blk(i).base + hd.ref, strOf(hd.event), handleOf(i), @intCast(k));
            for (t.subs, 0..) |*sb, k| SINK.sub(blk(i).base + sb.ref, handleOf(i), @intCast(k), strOf(sb.kind), strOf(sb.arg));
            for (0..t.slots.len) |si| mountSlot(i, @intCast(si));
            return i;
        }

        inline fn anchorOf(i: u32, sl: *const Slot) u32 {
            return blk(i).base + sl.ref;
        }

        fn appendKid(i: u32, si: u32, kid: u32) void {
            blk(i).slots[si].kids.append(gpa, kid) catch oom();
        }

        fn mountSlot(i: u32, si: u32) void {
            const ti = blk(i).tmpl;
            const sl = &tmpl(ti).slots[si];
            const anchor = anchorOf(i, sl);
            switch (sl.kind) {
                SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => {
                    const keys = callKeys(sl.keys);
                    defer dropKeys(keys);
                    if (CHECK) dbgKeys(keys.items());
                    for (keys.items(), 0..) |*k, n| appendKid(i, si, mountBlock(sl.child, i, .item, strOf(k), @intCast(n), anchor));
                    _ = watchChanged(i, si, sl);
                },
                SLOT_SHOW => {
                    if (callFlag(sl.text)) appendKid(i, si, mountBlock(sl.child, i, .part, "", 0, anchor));
                },
                SLOT_SWITCH => {
                    const s = callText(sl.text);
                    defer s.decref(&roc.host);
                    const key = s.asSlice();
                    blk(i).slots[si].key.appendSlice(gpa, key) catch oom();
                    const ct = branchTemplate(ti, si, key);
                    appendKid(i, si, mountBlock(ct, i, .part, "", 0, anchor));
                },
                SLOT_KEYED => appendKid(i, si, mountBlock(sl.child, i, .keyed, strOf(sl.key), 0, anchor)),
                SLOT_GATE => appendKid(i, si, mountBlock(sl.child, i, .part, "", 0, anchor)),
                else => {},
            }
        }

        // -------------------------------------------------------------------
        // Refresh (rule 6.6). `on` is the number of origin steps the current scope
        // path matches, or null when the path is not a prefix of the origin path.
        // A step is an `each` item (by key) or a `focus_keyed` scope.
        // -------------------------------------------------------------------

        const Step = struct { kind: Kind, off: u32, len: u32 };
        var STEPS: std.ArrayList(Step) = .empty;
        var STEP_BYTES: std.ArrayList(u8) = .empty;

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
                if (b.kind == .item or b.kind == .keyed) {
                    const off: u32 = @intCast(STEP_BYTES.items.len);
                    STEP_BYTES.appendSlice(gpa, b.key.items) catch oom();
                    STEPS.append(gpa, .{ .kind = b.kind, .off = off, .len = @intCast(b.key.items.len) }) catch oom();
                }
            }
            std.mem.reverse(Step, STEPS.items);
        }

        /// The next origin step below the current scope, when the scope is on the origin path.
        fn nextStep(on: ?u32) ?Step {
            const n = on orelse return null;
            return if (n < STEPS.items.len) STEPS.items[n] else null;
        }

        /// The `on` of a child scope with this step.
        fn childOn(on: ?u32, kind: Kind, key: []const u8) ?u32 {
            const s = nextStep(on) orelse return null;
            return if (s.kind == kind and std.mem.eql(u8, stepKey(s), key)) on.? + 1 else null;
        }

        fn refreshBlock(i: u32, on: ?u32) void {
            if (blk(i).epoch == EPOCH) return;
            const t = tmpl(blk(i).tmpl);
            const item = blk(i).kind == .item;
            if (item) envPush(blk(i).index);
            defer if (item) envPop();
            // A moved item reads with a new env: a gate compares the old model with the
            // same env, so no gate in it applies.
            const moved = item and blk(i).moved == EPOCH;
            if (moved) GATE_OFF += 1;
            defer if (moved) {
                GATE_OFF -= 1;
            };
            for (0..t.holes.len) |hi| runHole(i, hi, false);
            for (0..t.slots.len) |si| refreshSlot(i, @intCast(si), on);
        }

        fn refreshSlot(i: u32, si: u32, on: ?u32) void {
            const ti = blk(i).tmpl;
            const sl = &tmpl(ti).slots[si];
            switch (sl.kind) {
                SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => reconcile(i, si, sl, on),
                SLOT_SHOW => {
                    const v = callFlag(sl.text);
                    const kids = blk(i).slots[si].kids.items;
                    if (v and kids.len > 0) {
                        refreshBlock(kids[0], on);
                    } else if (v) {
                        appendKid(i, si, mountBlock(sl.child, i, .part, "", 0, anchorOf(i, sl)));
                    } else if (kids.len > 0) {
                        removeBlock(kids[0]);
                        blk(i).slots[si].kids.clearRetainingCapacity();
                    }
                },
                SLOT_SWITCH => {
                    const s = callText(sl.text);
                    defer s.decref(&roc.host);
                    const key = s.asSlice();
                    const st = &blk(i).slots[si];
                    if (std.mem.eql(u8, st.key.items, key)) {
                        if (st.kids.items.len > 0) refreshBlock(st.kids.items[0], on);
                    } else {
                        if (st.kids.items.len > 0) removeBlock(st.kids.items[0]);
                        const st2 = &blk(i).slots[si];
                        st2.kids.clearRetainingCapacity();
                        st2.key.clearRetainingCapacity();
                        st2.key.appendSlice(gpa, key) catch oom();
                        const ct = branchTemplate(ti, si, key);
                        appendKid(i, si, mountBlock(ct, i, .part, "", 0, anchorOf(i, sl)));
                    }
                },
                SLOT_KEYED => {
                    const kid = blk(i).slots[si].kids.items[0];
                    const key = strOf(sl.key);
                    // A sibling keyed scope wrote. The user states the lenses are disjoint.
                    if (nextStep(on)) |s| {
                        if (s.kind == .keyed and !std.mem.eql(u8, stepKey(s), key)) {
                            DBG_SKIP = true;
                            return;
                        }
                    }
                    refreshBlock(kid, childOn(on, .keyed, key));
                },
                SLOT_GATE => {
                    const kid = blk(i).slots[si].kids.items[0];
                    if (gateOn() and partEqual(sl.diff)) {
                        gateSkip(kid);
                        return;
                    }
                    refreshBlock(kid, on);
                },
                else => {},
            }
        }

        // -------------------------------------------------------------------
        // Gates (docs/gpu/improve-A-model.md 1.4). After a full write, with the model
        // from before the write kept in BEFORE, a gated each compares its list in the
        // old and the new model: an equal list is not reconciled (no keys call), and
        // a changed one refreshes only the kept items that changed. A gated part
        // refreshes only when it changed. Not in a moved item (`GATE_OFF`).
        // -------------------------------------------------------------------

        /// True when some template has a gate: then a full write keeps the model before it.
        pub var HAS_GATE: bool = false;
        /// Set by a write path when BEFORE is the model from just before this write.
        var GATE_OK: bool = false;
        /// Moved items around the block being refreshed.
        var GATE_OFF: u32 = 0;

        fn gateOn() bool {
            return GATE_OK and WRITE == .full and GATE_OFF == 0;
        }

        /// Call gate `f` with the model before and after the write, the env and `map`
        /// (the old index of each new item, or empty). The caller drops the result.
        fn callDiff(f: Callable, map: []const u64) BoolList {
            const old = BEFORE orelse trap("engine: a gate without the model before the write");
            abi.increfBox(old, 1);
            abi.increfBox(MODEL, 1);
            var arg = PairArg{ .old = old, .new = MODEL, .env = envArg(), .map = if (map.len == 0) EnvList.empty() else EnvList.fromSlice(map, &roc.host) };
            var out: BoolList = undefined;
            roc.callErased(f, &out, &arg);
            return out;
        }

        /// The part of a gate is equal in the old and the new model.
        fn partEqual(f: Callable) bool {
            const r = callDiff(f, &.{});
            defer r.decref(&roc.host);
            return r.len() == 0;
        }

        /// A gate skipped block `i`: the debug check verifies it (`.gate`).
        fn gateSkip(i: u32) void {
            if (!CHECK) return;
            blk(i).skipped = EPOCH;
            DBG_SKIP = true;
        }

        /// The kind of the last write (rule 4.6), as the block host.
        pub const Write = enum { full, quiet, shape };
        var WRITE: Write = .full;

        // The old selected key, while `watchChanged` reports a change of a selection.
        var SEL_OLD: std.ArrayList(u8) = .empty;

        /// Call the watched hole of an each; keep the new value. True when it changed:
        /// then SEL_OLD has the old value.
        fn watchChanged(i: u32, si: u32, sl: *const Slot) bool {
            if (sl.kind != SLOT_EACH_SEL and sl.kind != SLOT_EACH_DEPS) return false;
            const s = callText(sl.text);
            defer s.decref(&roc.host);
            const st = &blk(i).slots[si];
            if (std.mem.eql(u8, st.key.items, s.asSlice())) return false;
            SEL_OLD.clearRetainingCapacity();
            SEL_OLD.appendSlice(gpa, st.key.items) catch oom();
            st.key.clearRetainingCapacity();
            st.key.appendSlice(gpa, s.asSlice()) catch oom();
            return true;
        }

        fn inFan(fan: bool, old: []const u8, i: u32, si: u32, k: []const u8) bool {
            return fan and (std.mem.eql(u8, k, old) or std.mem.eql(u8, k, blk(i).slots[si].key.items));
        }

        /// Keyed reconcile of an `each` (as the block host): remove gone keys, mount new
        /// keys, move the items that are not on the LIS (one sibling-range splice each),
        /// then refresh the items the rule selects.
        fn reconcile(i: u32, si: u32, sl: *const Slot, on: ?u32) void {
            const changed = watchChanged(i, si, sl);
            const all = changed and sl.kind == SLOT_EACH_DEPS;
            const fan = changed and sl.kind == SLOT_EACH_SEL;
            const sel_old: []u8 = if (fan) gpa.dupe(u8, SEL_OLD.items) catch oom() else &.{};
            defer if (fan) gpa.free(sel_old);
            const hot: ?[]const u8 = if (nextStep(on)) |s| (if (s.kind == .item) stepKey(s) else null) else null;
            if (WRITE == .quiet) {
                if (!fan and !all and hot == null) return;
                for (blk(i).slots[si].kids.items) |id| {
                    const k = blk(id).key.items;
                    if (all or inFan(fan, sel_old, i, si, k)) {
                        refreshBlock(id, null);
                    } else if (hot) |h| {
                        if (std.mem.eql(u8, k, h)) refreshBlock(id, on.? + 1);
                    }
                }
                return;
            }
            const gated = sl.gated and gateOn();
            // A wide gate (`each_policy`, `each_with_eq`: an item can change other items)
            // gives two Bools when the list changed: the kept items are compared after an
            // item write too.
            const wide = if (gated) w: {
                const first = callDiff(sl.diff, &.{});
                defer first.decref(&roc.host);
                if (first.len() == 0) {
                    // The list is equal to its old value: no keys call, no item visited.
                    for (blk(i).slots[si].kids.items) |id| gateSkip(id);
                    return;
                }
                break :w first.len() >= 2;
            } else false;
            const keys = callKeys(sl.keys);
            defer dropKeys(keys);
            const ks = keys.items();
            if (CHECK) dbgKeys(ks);
            const old = blk(i).slots[si].kids.toOwnedSlice(gpa) catch oom();
            defer gpa.free(old);
            const old_keys = gpa.alloc([]const u8, old.len) catch oom();
            defer gpa.free(old_keys);
            for (old, 0..) |o, j| old_keys[j] = blk(o).key.items;
            const new_keys = gpa.alloc([]const u8, ks.len) catch oom();
            defer gpa.free(new_keys);
            for (ks, 0..) |*k, n| new_keys[n] = strOf(k);

            const plan = keyed.plan(gpa, old_keys, new_keys) catch oom();
            defer plan.deinit(gpa);

            // A gated list after a write from outside its items: which kept items changed.
            // After an item write the other items cannot have changed (4.6).
            const mask: ?BoolList = if (gated and (hot == null or wide)) blk: {
                const map = gpa.alloc(u64, ks.len) catch oom();
                defer gpa.free(map);
                for (plan.m4n, map) |m, *x| x.* = if (m == keyed.NO_MATCH) std.math.maxInt(u64) else m;
                break :blk callDiff(sl.diff, map);
            } else null;
            defer if (mask) |m| m.decref(&roc.host);

            for (old, 0..) |o, j| {
                if (!plan.used[j]) removeBlock(o);
            }
            const kids = gpa.alloc(u32, ks.len) catch oom();
            defer gpa.free(kids);
            var before = anchorOf(i, sl);
            var k = ks.len;
            while (k > 0) {
                k -= 1;
                const m = plan.m4n[k];
                var id: u32 = undefined;
                if (m == keyed.NO_MATCH) {
                    id = mountBlock(sl.child, i, .item, new_keys[k], @intCast(k), before);
                } else {
                    id = old[m];
                    if (blk(id).index != k) blk(id).moved = EPOCH;
                    blk(id).index = @intCast(k);
                    if (!plan.stay[k]) SINK.move(firstNode(id), lastNode(id), before);
                }
                kids[k] = id;
                before = firstNode(id);
            }
            const st = &blk(i).slots[si];
            st.kids.appendSlice(gpa, kids) catch oom();
            for (kids, 0..) |id, n| {
                if (plan.m4n[n] == keyed.NO_MATCH) continue;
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
                    DBG_SKIP = true;
                } else if (mask) |bits| {
                    const b = bits.items();
                    if (n >= b.len or b[n]) refreshBlock(id, null) else gateSkip(id);
                } else {
                    refreshBlock(id, null);
                }
            }
        }

        // -------------------------------------------------------------------
        // Entry points
        // -------------------------------------------------------------------

        /// Run the debug check of the conventions after each refresh (DESIGN.md 6.14).
        pub var CHECK: bool = true;

        /// `roc_init` with the flags, compile the view, mount the root block before
        /// the end of the sink's root.
        pub fn start(sink: *Sink, flags: []const u8) void {
            SINK = sink;
            compile.misplaced = &misplaced;
            DBG_EVENT = "init";
            MODEL = abi.roc_init(roc.str(flags));
            const root = addTemplates(abi.roc_view());
            EPOCH = 1;
            STAT_CALLS = 0;
            _ = mountBlock(root, NONE, .root, "", 0, NONE);
            flushReport();
        }

        /// Run handler `hi` of block handle `bh` with event data `ev`. False when the
        /// block is gone (the event is dropped).
        pub fn dispatch(bh: u32, hi: u32, ev: []const u8) bool {
            return runAct(bh, hi, ev, false);
        }

        /// Run subscription `si` of block handle `bh` (a task node's starter, a timer, a key).
        pub fn fire(bh: u32, si: u32, ev: []const u8) bool {
            return runAct(bh, si, ev, true);
        }

        /// The block of handle `bh` if it is still mounted.
        pub fn liveBlock(bh: u32) ?u32 {
            const i = bh & IDX_MASK;
            if (i >= BLOCKS.items.len or !blk(i).live or handleOf(i) != bh) return null;
            return i;
        }

        fn runAct(bh: u32, n: u32, ev_bytes: []const u8, sub: bool) bool {
            const i = liveBlock(bh) orelse return false;
            const before = ACT;
            ACT = .{ .block = bh, .sub = sub, .index = n, .event = strOf(if (sub) tmpl(blk(i).tmpl).subs[n].arg else tmpl(blk(i).tmpl).handlers[n].event) };
            defer ACT = before;
            const t = tmpl(blk(i).tmpl);
            if (n >= (if (sub) t.subs.len else t.handlers.len)) trap("engine: no such handler");
            const mode: u8 = if (sub) 0 else t.handlers[n].mode;
            const full = mode & (compile.MODE_QUIET | compile.MODE_SHAPE) == 0;
            GATE_OK = keepBefore(full) and full and HAS_GATE;
            defer dropBefore();
            const ev = roc.str(ev_bytes);
            writeFrom(i);
            // An `on_list` or `on_select` handler writes at the list around its item: the origin is the scope of the list.
            DBG_EVENT = strOf(if (sub) t.subs[n].kind else t.handlers[n].event);
            if (mode & compile.MODE_UP != 0) setOrigin(listScope(i));
            const acts: []const Callable = if (sub) (&t.subs[n].act)[0..1] else t.acts[t.handlers[n].off..][0..t.handlers[n].len];
            // The replies of the Ctx go to the scope of the handler, not to a `show` or `switch` part.
            const scope = handleOf(scopeOf(i));
            // The handlers of one event run in order. Each call consumes its argument.
            // The model goes without an extra reference, so it is written in place.
            for (acts, 0..) |act, k| {
                if (k + 1 < acts.len) ev.incref(1);
                var arg = CallArg{ .model = MODEL, .env = envArg(), .ev = ev, .block = scope };
                roc.callErased(act, @ptrCast(&MODEL), &arg);
            }
            ACT = null;
            refreshAll(if (mode & compile.MODE_QUIET != 0) .quiet else if (mode & compile.MODE_SHAPE != 0) .shape else .full);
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
        pub const Act = struct { block: u32, sub: bool, index: u32, event: []const u8 };
        pub var ACT: ?Act = null;

        /// Called with the handle of each block about to be freed (children first
        /// within a removal is not promised; the block's parents are still intact).
        pub var on_free: ?*const fn (bh: u32) void = null;

        /// Keep the model as it was before each write while this is set (R9: the
        /// scheduler snapshots the part of a freed anchor from it). It costs the
        /// in-place update, so the scheduler sets it only while a task reads
        /// through an item block.
        pub var KEEP_BEFORE: bool = false;
        var BEFORE: abi.RocBox = null;

        /// Keep the model before a write, for R9 (`KEEP_BEFORE`) or for the gates of a
        /// full write (`gate`). True when BEFORE is now the model from just before this write.
        fn keepBefore(gate: bool) bool {
            if (BEFORE != null) return false;
            if (!KEEP_BEFORE and !(gate and HAS_GATE)) return false;
            abi.increfBox(MODEL, 1);
            BEFORE = MODEL;
            return true;
        }

        fn dropBefore() void {
            const b = BEFORE orelse return;
            BEFORE = null;
            abi.roc_drop_model(b);
        }

        /// The model before the running write (when kept), else the model now. Borrowed.
        pub fn beforeModel() abi.RocBox {
            return BEFORE orelse MODEL;
        }

        /// The model now, with one more reference for the caller.
        pub fn modelRef() abi.RocBox {
            abi.increfBox(MODEL, 1);
            return MODEL;
        }

        /// The env of live block `bh` (item indexes, root first) into `out`.
        pub fn envOf(bh: u32, out: *std.ArrayList(u64)) bool {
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
        pub fn taskAnchor(bh: u32) ?u32 {
            var at = liveBlock(bh) orelse return null;
            while (blk(at).kind != .item and blk(at).parent != NONE) at = blk(at).parent;
            return handleOf(at);
        }

        /// The kind of live block `bh`.
        pub fn kindOf(bh: u32) ?Kind {
            const i = liveBlock(bh) orelse return null;
            return blk(i).kind;
        }

        /// Apply a task's write now: call `f` (borrowed, `{ model, env } -> model`)
        /// with the model and the env of block `bh`, keep the result as the model,
        /// then refresh from the root with the block's scope path as the origin, as
        /// after a handler (R3). False (and nothing written) when the block is gone.
        pub fn taskWrite(bh: u32, f: Callable) bool {
            const i = liveBlock(bh) orelse return false;
            var env: std.ArrayList(u64) = .empty;
            defer env.deinit(gpa);
            _ = envOf(bh, &env);
            GATE_OK = keepBefore(true) and HAS_GATE;
            defer dropBefore();
            const WriteArg = abi.__AnonStruct_64f74e7884c6c089;
            comptime {
                if (@FieldType(WriteArg, "env") != EnvList or @FieldType(WriteArg, "model") != abi.RocBox) @compileError("write arg layout");
            }
            var arg = WriteArg{ .env = if (env.items.len == 0) EnvList.empty() else EnvList.fromSlice(env.items, &roc.host), .model = MODEL };
            var out: abi.RocBox = null;
            roc.callErased(f, @ptrCast(&out), &arg);
            MODEL = out;
            DBG_EVENT = "task write";
            writeFrom(i);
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
        pub fn taskWriteCompute(bh: u32, f: Callable) ?abi.RocBox {
            _ = liveBlock(bh) orelse return null;
            var env: std.ArrayList(u64) = .empty;
            defer env.deinit(gpa);
            _ = envOf(bh, &env);
            const WriteArg = abi.__AnonStruct_64f74e7884c6c089;
            var arg = WriteArg{ .env = if (env.items.len == 0) EnvList.empty() else EnvList.fromSlice(env.items, &roc.host), .model = MODEL };
            abi.increfBox(MODEL, 1);
            var out: abi.RocBox = null;
            // Roc code, not host code: a guard hit in it abandons the task.
            const h = roc.guard.saveHost();
            roc.callErased(f, @ptrCast(&out), &arg);
            roc.guard.restoreHost(h);
            return out;
        }

        /// The second half (main stack): `out` (owned) becomes the model; the old
        /// one is kept for R9 while `KEEP_BEFORE`, else dropped; refresh as after a
        /// handler. When the block went in between (it cannot), `out` is dropped.
        pub fn taskWriteCommit(bh: u32, out: abi.RocBox) bool {
            const i = liveBlock(bh) orelse {
                abi.roc_drop_model(out);
                return false;
            };
            const old = MODEL;
            if ((KEEP_BEFORE or HAS_GATE) and BEFORE == null) {
                BEFORE = old;
                GATE_OK = HAS_GATE;
            } else abi.roc_drop_model(old);
            defer dropBefore();
            MODEL = out;
            DBG_EVENT = "task write";
            writeFrom(i);
            refreshAll(.full);
            return true;
        }

        /// Bumped by every refresh (a write of the model by a handler or a task).
        pub fn epoch() u64 {
            return EPOCH;
        }

        /// Set the env of block `i` and the origin of the write, before a handler runs.
        fn writeFrom(i: u32) void {
            ENV.clearRetainingCapacity();
            var at = i;
            while (at != NONE) : (at = blk(at).parent) {
                if (blk(at).kind == .item) ENV.append(gpa, blk(at).index) catch oom();
            }
            std.mem.reverse(u64, ENV.items);
            ENV_OK = false;
            setOrigin(i);
        }

        /// The nearest item, `focus_keyed` scope or root at or above block `i`.
        fn scopeOf(i: u32) u32 {
            var at = i;
            while (blk(at).kind == .part) at = blk(at).parent;
            return at;
        }

        /// The block that holds the `each` of the nearest item at or above block `i`.
        fn listScope(i: u32) u32 {
            var at = i;
            while (blk(at).kind != .item) : (at = blk(at).parent) {
                if (blk(at).parent == NONE) return at;
            }
            return blk(at).parent;
        }

        /// Refresh from the root after a write (rule 4.6).
        pub fn refreshAll(write: Write) void {
            ENV.clearRetainingCapacity();
            ENV_OK = false;
            EPOCH += 1;
            STAT_CALLS = 0;
            WRITE = write;
            defer WRITE = .full;
            defer GATE_OK = false;
            GATE_OFF = 0;
            DBG_SKIP = false;
            refreshBlock(0, 0);
            if (CHECK and (write == .quiet or DBG_SKIP)) verify();
            flushReport();
        }

        /// The static render of the current model (`View.render`), for the render law.
        /// The caller frees it with `gpa`.
        pub fn render() []u8 {
            abi.increfBox(MODEL, 1);
            const s = abi.roc_render(MODEL);
            defer s.decref(&roc.host);
            return gpa.dupe(u8, s.asSlice()) catch oom();
        }

        /// Live blocks.
        pub fn liveBlocks() u32 {
            return LIVE;
        }

        /// Unmount everything and drop every Roc value the engine holds: the model,
        /// the env list and the lowered templates. Afterwards no Roc allocation of the
        /// engine is live.
        pub fn deinit() void {
            if (BLOCKS.items.len > 0 and blk(0).live) removeBlock(0);
            abi.roc_drop_model(MODEL);
            MODEL = null;
            if (ENV_LIST.elements_ptr != null) ENV_LIST.decref(&roc.host);
            ENV_LIST = EnvList.empty();
            ENV_OK = false;
            for (TMPLS.items) |*info| {
                info.t.deinit(gpa);
                gpa.destroy(info.t);
                info.free.deinit(gpa);
            }
            TMPLS.deinit(gpa);
            for (LOWERED.items) |t| t.decref(&roc.host);
            LOWERED.deinit(gpa);
            for (SWITCH.items) |e| gpa.free(e.key);
            SWITCH.deinit(gpa);
            BLOCKS.deinit(gpa);
            FREE_BLOCKS.deinit(gpa);
            ENV.deinit(gpa);
            STEPS.deinit(gpa);
            STEP_BYTES.deinit(gpa);
            SEL_OLD.deinit(gpa);
            REPORT.deinit(gpa);
            PRINTED.deinit(gpa);
            PRINTED = .empty;
        }

        // -------------------------------------------------------------------
        // Debug check of the conventions the types do not enforce (as the block
        // host): keys of `focus_keyed`, the lens of a quiet handler, the kept items
        // of a shape handler, unique keys of an `each`. After a quiet refresh or one
        // that skipped a keyed scope or a kept item, `verify` calls each hole again
        // and compares it with its cell. It writes nothing to the sink.
        // -------------------------------------------------------------------

        /// The refresh skipped a `focus_keyed` sibling or a kept item of a shape write.
        var DBG_SKIP: bool = false;
        /// The event of the last handler.
        var DBG_EVENT: []const u8 = "";
        /// Broken promises since `takeReport`, one line each.
        var REPORT: std.ArrayList(u8) = .empty;

        /// Set by a host whose driver never takes the report (a run without
        /// `--shp-check`): each new report line goes to standard error instead, the
        /// first time it is seen, at most `PRINT_MAX` lines. The checks run in every
        /// build (`CHECK`), so a release run is loud about broken promises too: a wrong
        /// `.quiet()`/`.keeps_items()` hint, duplicate keys, a misplaced item action.
        pub var print_reports: bool = false;
        const PRINT_MAX = 20;
        var PRINTED: std.ArrayList(u64) = .empty;

        fn flushReport() void {
            if (!print_reports or REPORT.items.len == 0) return;
            defer REPORT.clearRetainingCapacity();
            var it = std.mem.splitScalar(u8, REPORT.items, '\n');
            while (it.next()) |line| {
                if (line.len == 0) continue;
                if (PRINTED.items.len > PRINT_MAX) return;
                const h = std.hash.Wyhash.hash(0, line);
                if (std.mem.indexOfScalar(u64, PRINTED.items, h) != null) continue;
                if (PRINTED.items.len == PRINT_MAX) {
                    std.debug.print("[host] check: more reports are not shown (run with --shp-check)\n", .{});
                } else if (PRINTED.items.len < PRINT_MAX) {
                    std.debug.print("[host] {s}\n", .{line});
                }
                PRINTED.append(gpa, h) catch oom();
            }
        }

        /// The broken promises reported since the last call (valid until the next refresh).
        pub fn takeReport(out: *std.ArrayList(u8)) void {
            out.appendSlice(gpa, REPORT.items) catch oom();
            REPORT.clearRetainingCapacity();
        }

        const Why = union(enum) { none, quiet, keyed: struct { writer: []const u8, skipped: []const u8 }, shape: []const u8, gate };

        fn say(v: []const u8) void {
            REPORT.appendSlice(gpa, v) catch oom();
        }

        fn sayNum(v: usize) void {
            REPORT.print(gpa, "{d}", .{v}) catch oom();
        }

        fn sayQ(v: []const u8) void {
            say("\"");
            say(v[0..@min(v.len, 40)]);
            if (v.len > 40) say("...");
            say("\"");
        }

        /// Start one line. Only the first broken promise of an update is told.
        fn begin() bool {
            if (REPORT.items.len > 0) return false;
            say("broken promise: ");
            return true;
        }

        /// An item action outside its list (`compile.MISPLACED`): a report line, at
        /// startup (or when a switch branch first shows), in every build.
        fn misplaced(event: []const u8, what: []const u8) void {
            if (!CHECK) return;
            say("check: ");
            say(what);
            say(" (event ");
            sayQ(event);
            say(") is not in an each item (on_select: an each_sel item), so it does nothing\n");
        }

        fn dbgKeys(ks: []const RocStr) void {
            if (ks.len < 2) return;
            const view = gpa.alloc([]const u8, ks.len) catch oom();
            defer gpa.free(view);
            for (ks, 0..) |*k, n| view[n] = strOf(k);
            const d = (keyed.firstDuplicate(gpa, view) catch oom()) orelse return;
            if (!begin()) return;
            say("each keys: key ");
            sayQ(view[d[0]]);
            say(" is at items ");
            sayNum(d[0]);
            say(" and ");
            sayNum(d[1]);
            say(". The keys of an each must be unique among its items\n");
        }

        fn stale(why: Why, what: []const u8, old: []const u8, new: []const u8) void {
            if (!begin()) return;
            switch (why) {
                .quiet => {
                    say("quiet handler: the ");
                    sayQ(DBG_EVENT);
                    say(" handler (a .quiet() hint, or on_select) wrote a list that an each shows: ");
                },
                .keyed => |k| {
                    say("focus_keyed: a write in scope ");
                    sayQ(k.writer);
                    say(" skipped scope ");
                    sayQ(k.skipped);
                    say(", but it changed. The keys must name disjoint lenses: ");
                },
                .shape => |k| {
                    say("shape handler: the ");
                    sayQ(DBG_EVENT);
                    say(" handler (a .keeps_items() hint) changed the item ");
                    sayQ(k);
                    say(" that stays in an each: ");
                },
                .gate => {
                    say("gate: after the ");
                    sayQ(DBG_EVENT);
                    say(" write an each item or a focus part was == to its old value, so it was not refreshed, but ");
                },
                .none => say("host: a refreshed scope is stale: "),
            }
            say(what);
            say(" changed from ");
            sayQ(old);
            say(" to ");
            sayQ(new);
            // An `==` that misses a change: 0.0 and -0.0, or a lens that breaks its laws.
            if (why == .gate) say(" (0.0 vs -0.0? use each_any or focus_any there; or a lens that breaks the lens laws)");
            say("\n");
        }

        fn verify() void {
            const calls = STAT_CALLS;
            defer STAT_CALLS = calls;
            ENV.clearRetainingCapacity();
            ENV_OK = false;
            verifyBlock(0, 0, .none);
        }

        fn verifyBlock(i: u32, on: ?u32, why0: Why) void {
            const why: Why = if (why0 == .none and blk(i).skipped == EPOCH) .gate else why0;
            const t = tmpl(blk(i).tmpl);
            const item = blk(i).kind == .item;
            if (item) envPush(blk(i).index);
            defer if (item) envPop();
            for (t.holes, 0..) |*h, hi| {
                const cell = &blk(i).cells[hi];
                if (h.kind == HOLE_BOOL) {
                    const v = callFlag(h.f);
                    if (v != cell.flag) stale(why, "a boolean hole", if (cell.flag) "true" else "false", if (v) "true" else "false");
                    continue;
                }
                const s = callText(h.f);
                defer s.decref(&roc.host);
                if (!std.mem.eql(u8, cell.text.items, s.asSlice())) stale(why, "a hole", cell.text.items, s.asSlice());
            }
            for (t.slots, 0..) |*sl, si| verifySlot(i, si, sl, on, why);
        }

        fn numText(buf: *[20]u8, v: usize) []const u8 {
            return std.fmt.bufPrint(buf, "{d}", .{v}) catch unreachable;
        }

        fn verifySlot(i: u32, si: usize, sl: *const Slot, on: ?u32, why: Why) void {
            const st = &blk(i).slots[si];
            switch (sl.kind) {
                SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => {
                    const qwhy: Why = if (WRITE == .quiet and why == .none) .quiet else why;
                    const keys = callKeys(sl.keys);
                    defer dropKeys(keys);
                    const ks = keys.items();
                    var same = ks.len == st.kids.items.len;
                    if (same) {
                        for (ks, st.kids.items) |*k, kid| same = same and std.mem.eql(u8, strOf(k), blk(kid).key.items);
                    }
                    if (!same) {
                        var a: [20]u8 = undefined;
                        var b: [20]u8 = undefined;
                        stale(qwhy, "the item count of an each", numText(&a, st.kids.items.len), numText(&b, ks.len));
                        if (ks.len != st.kids.items.len) return;
                    }
                    if (sl.kind == SLOT_EACH_SEL or sl.kind == SLOT_EACH_DEPS) {
                        const s = callText(sl.text);
                        defer s.decref(&roc.host);
                        const what = if (sl.kind == SLOT_EACH_SEL) "the selected key" else "the shared state of an each_shared";
                        if (!std.mem.eql(u8, st.key.items, s.asSlice())) stale(why, what, st.key.items, s.asSlice());
                    }
                    const hot: ?[]const u8 = if (nextStep(on)) |s| (if (s.kind == .item) stepKey(s) else null) else null;
                    for (blk(i).slots[si].kids.items) |kid| {
                        const k = blk(kid).key.items;
                        const on_path = if (hot) |h| std.mem.eql(u8, k, h) else false;
                        const kwhy: Why = if (on_path) why else if (WRITE == .shape and why == .none) .{ .shape = k } else qwhy;
                        verifyBlock(kid, if (on_path) on.? + 1 else null, kwhy);
                    }
                },
                SLOT_SHOW => {
                    const v = callFlag(sl.text);
                    if (v != (st.kids.items.len > 0)) stale(why, "the flag of a show", if (v) "false" else "true", if (v) "true" else "false");
                    // A hidden part is not called: its holes can crash on the new model (`focus_try`).
                    if (v and st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
                },
                SLOT_SWITCH => {
                    const s = callText(sl.text);
                    defer s.decref(&roc.host);
                    const same = std.mem.eql(u8, st.key.items, s.asSlice());
                    if (!same) stale(why, "the key of a switch", st.key.items, s.asSlice());
                    if (same and st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
                },
                SLOT_KEYED => {
                    const key = strOf(sl.key);
                    var kwhy = why;
                    if (nextStep(on)) |s| {
                        if (s.kind == .keyed and !std.mem.eql(u8, stepKey(s), key) and why == .none) kwhy = .{ .keyed = .{ .writer = stepKey(s), .skipped = key } };
                    }
                    verifyBlock(st.kids.items[0], childOn(on, .keyed, key), kwhy);
                },
                SLOT_GATE => verifyBlock(st.kids.items[0], on, why),
                else => {},
            }
        }
    };
}
