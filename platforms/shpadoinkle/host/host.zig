//! Block host for the Shpadoinkle platform (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 6 and 8.2).
//! The view is lowered to ops (packages/core/Template.roc) and compiled
//! one time into templates (compile.zig).
//! A block is one mounted template: node handles, one cell for each hole, and
//! the child blocks of its slots. A handler writes the model in place. Then
//! the host calls the holes of the dirty scopes again (rule 6.6) and writes
//! only the cells that changed. JS applies the ops by node handle (www/runtime.js).

const std = @import("std");
const abi = @import("roc_platform_abi.zig");
const lib = @import("hostlib");
const ops = @import("ops.zig");
const keyed = @import("keyed.zig");
const compile = @import("compile.zig");
/// The debug check of the conventions (docs 6.7). False in the release host.
const DEBUG = @import("shp_options").debug;
/// The gate engine (`Lift.each_eq`, `focus_eq`): only in the gates hosts (platforms/shpadoinkle/
/// gates.roc). The default hosts compile a gate as its child, so a gated scope refreshes as an
/// ungated one, and carry none of the code below (docs/gpu/DESIGN.md, "Batch 1: size and copy
/// follow-up").
const GATES = @import("shp_options").gates;

comptime {
    _ = lib.exports;
}

pub const panic = std.debug.no_panic;

const mem = lib.mem;
const gpa = lib.alloc.allocator;
const trap = mem.trap;
const RocStr = abi.RocStr;
const Callable = abi.RocErasedCallable;
const EnvList = abi.RocListWith(u64, false);
const ROC_HOST = &lib.roc.RocHostOf(abi.RocHost).host;
const StrOps = lib.roc.StrOf(RocStr);

// Op layout, derived from the entry point types, so a change in Template.roc fails here.
const RocTemplate = @typeInfo(@TypeOf(abi.roc_view)).@"fn".return_type.?;
const Op = mem.ListElem(@FieldType(RocTemplate, "ops"));
const KeyList = @typeInfo(@TypeOf(abi.roc_drop_keys)).@"fn".param_types[0].?;
// The one argument of a boxed hole, handler or subscription (Template.Call), and of all replies.
const CallArg = abi.__AnonStruct_68bb6c7b15edbf44;
// The argument of a gate (Template.Pair) and its result.
const PairArg = abi.__AnonStruct_e035cbf1eb8ca6c7;
const BoolList = abi.RocListWith(bool, false);
const ReplyArg = abi.__AnonStruct_b8e8ab7c4654697;
// Experimental direct-style task (docs 5.3): the reply argument, and the response of a wait.
const TaskArg = abi.__AnonStruct_64f74e7884c6c089;
const AwaitRet = abi.__AnonStruct_b2089083ec4d1f54;
comptime {
    mem.checkStr(RocStr);
    _ = mem.fieldOff(Op, "code", u8);
    _ = mem.fieldOff(Op, "n", u32);
    _ = mem.fieldOff(Op, "a", RocStr);
    _ = mem.fieldOff(Op, "b", RocStr);
    _ = mem.fieldOff(Op, "text", Callable);
    _ = mem.fieldOff(Op, "keys", Callable);
    _ = mem.fieldOff(Op, "act", Callable);
    _ = mem.fieldOff(Op, "branch", Callable);
    if (mem.ListElem(@FieldType(RocTemplate, "gates")) != Callable) @compileError("Template.gates is not a list of boxed functions");
    _ = mem.fieldOff(PairArg, "old", abi.RocBox);
    _ = mem.fieldOff(PairArg, "new", abi.RocBox);
    _ = mem.fieldOff(PairArg, "env", EnvList);
    _ = mem.fieldOff(PairArg, "map", EnvList);
    if (@typeInfo(@TypeOf(abi.roc_drop_diff)).@"fn".param_types[0].? != Callable) @compileError("roc_drop_diff");
    _ = mem.fieldOff(CallArg, "model", abi.RocBox);
    _ = mem.fieldOff(CallArg, "env", EnvList);
    _ = mem.fieldOff(CallArg, "ev", RocStr);
    _ = mem.fieldOff(CallArg, "block", u32);
    _ = mem.fieldOff(ReplyArg, "status", u16);
    _ = mem.fieldOff(ReplyArg, "headers", HeaderList);
    _ = mem.fieldOff(ReplyArg, "body", abi.RocListWith(u8, false));
    _ = mem.fieldOff(ReplyArg, "time", i64);
    _ = mem.fieldOff(ReplyArg, "value", RocStr);
    _ = mem.fieldOff(AwaitRet, "status", u16);
    _ = mem.fieldOff(AwaitRet, "body", abi.RocListWith(u8, false));
    for (.{ ReplyArg, TaskArg }) |T| {
        _ = mem.fieldOff(T, "model", abi.RocBox);
        _ = mem.fieldOff(T, "env", EnvList);
    }
    if (mem.ListElem(KeyList) != RocStr) @compileError("keys are not a List(Str)");
}

const HOLE_TEXT = compile.HOLE_TEXT;
const HOLE_ATTR = compile.HOLE_ATTR;
const HOLE_PROP = compile.HOLE_PROP;
const HOLE_BOOL = compile.HOLE_BOOL;
const HOLE_STYLE = compile.HOLE_STYLE;
const SLOT_EACH = compile.SLOT_EACH;
const SLOT_SHOW = compile.SLOT_SHOW;
const SLOT_SWITCH = compile.SLOT_SWITCH;
const SLOT_KEYED = compile.SLOT_KEYED;
const SLOT_EACH_SEL = compile.SLOT_EACH_SEL;
const SLOT_EACH_DEPS = compile.SLOT_EACH_DEPS;
const SLOT_GATE = compile.SLOT_GATE;

const NONE: u32 = 0xFFFF_FFFF;

inline fn slice(s: *const RocStr) []const u8 {
    const sp = mem.strAt(@intFromPtr(s));
    return @as([*]const u8, @ptrFromInt(sp.p))[0..sp.l];
}

fn strOf(s: *const RocStr) []const u8 {
    return slice(s);
}
const Compiler = compile.Compiler(Op, RocStr, Callable, strOf, GATES);
const Tmpl = Compiler.Template;
const Hole = Compiler.Hole;
const Slot = Compiler.Slot;

// ---------------------------------------------------------------------------
// Templates. The Roc op lists are kept for the whole run, so the names in
// the templates stay valid.
// ---------------------------------------------------------------------------

const TInfo = struct {
    t: *const Tmpl,
    sent: bool = false,
    /// Node handle bases of freed blocks of this template, for reuse.
    free: std.ArrayList(u32) = .empty,
};

var TMPLS: std.ArrayList(TInfo) = .empty;

fn addTemplate(_: *anyopaque, t: Tmpl) std.mem.Allocator.Error!u32 {
    if (GATES) for (t.slots) |sl| {
        HAS_GATE = HAS_GATE or sl.gated;
    };
    const p = try gpa.create(Tmpl);
    p.* = t;
    try TMPLS.append(gpa, .{ .t = p });
    return @intCast(TMPLS.items.len - 1);
}

/// Compile lowered ops. Returns the index of the root template.
fn addTemplates(t: RocTemplate) u32 {
    const items = t.ops.items();
    if (items.len == 0) trap();
    return Compiler.compile(gpa, items, t.gates.items(), &TMPLS, addTemplate) catch trap();
}

inline fn tmpl(ti: u32) *const Tmpl {
    return TMPLS.items[ti].t;
}

fn sendTemplate(ti: u32) void {
    const info = &TMPLS.items[ti];
    if (info.sent) return;
    info.sent = true;
    const t = info.t;
    ops.op(ops.TEMPLATE);
    ops.push(ti);
    ops.push(@intCast(@intFromPtr(t.html.ptr)));
    ops.push(@intCast(t.html.len));
    ops.push(t.nrefs);
    for (t.refs) |w| ops.push(w);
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
    var arg = StrOps.copied(@intFromPtr(key.ptr), key.len);
    callErased(sl.branch, &lowered, &arg);
    const child = addTemplates(lowered);
    SWITCH.append(gpa, .{ .tmpl = ti, .slot = si, .key = gpa.dupe(u8, key) catch trap(), .child = child }) catch trap();
    return child;
}

// ---------------------------------------------------------------------------
// Blocks. A handle is the index plus a generation, so a late event or reply
// for a removed block is dropped.
// ---------------------------------------------------------------------------

const Kind = enum(u8) { root, item, part, keyed };

const Cell = struct { text: std.ArrayList(u8) = .empty, flag: bool = false };

const SlotState = struct {
    kids: std.ArrayList(u32) = .empty,
    /// The current key of a switch, the selected key of an each with a selection,
    /// or the fingerprint of the shared state of an `each_shared`.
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
    /// Dispatch number of the mount. A block mounted in this dispatch is not refreshed again.
    epoch: u32 = 0,
    /// Dispatch number of the last change of `index` (the item moved): gates in it do not apply then.
    moved: u32 = 0,
    /// Dispatch number of the last skip of this block by a gate (for the debug check).
    skipped: u32 = 0,
    live: bool = false,
    cells: []Cell = &.{},
    slots: []SlotState = &.{},
};

const GEN_SHIFT: u5 = 20;
const IDX_MASK: u32 = (1 << GEN_SHIFT) - 1;

var BLOCKS: std.ArrayList(Block) = .empty;
var FREE_BLOCKS: std.ArrayList(u32) = .empty;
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
    if (i > IDX_MASK) trap();
    BLOCKS.append(gpa, .{}) catch trap();
    return i;
}

fn takeBase(ti: u32) u32 {
    if (TMPLS.items[ti].free.pop()) |b| return b;
    const b = NEXT_HANDLE;
    NEXT_HANDLE += tmpl(ti).nrefs;
    return b;
}

/// First DOM node of a block. A lead slot puts its children before its anchor.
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

/// Free a block and its children, and stop their subscriptions. The caller removes the DOM nodes.
fn freeBlock(i: u32) void {
    const b = blk(i);
    for (0..tmpl(b.tmpl).subs.len) |si| {
        ops.op(ops.UNSUB);
        ops.push(handleOf(i));
        ops.push(@intCast(si));
    }
    for (b.slots) |*s| {
        for (s.kids.items) |k| freeBlock(k);
        s.kids.deinit(gpa);
        s.key.deinit(gpa);
    }
    for (b.cells) |*c| c.text.deinit(gpa);
    gpa.free(b.cells);
    gpa.free(b.slots);
    b.key.deinit(gpa);
    TMPLS.items[b.tmpl].free.append(gpa, b.base) catch trap();
    const gen = (b.gen + 1) & (NONE >> GEN_SHIFT);
    b.* = .{ .gen = gen };
    LIVE -= 1;
    // A slot whose generation wraps is not used again, so an old handle never names a new block.
    if (gen != 0) FREE_BLOCKS.append(gpa, i) catch trap();
}

fn removeBlock(i: u32) void {
    ops.op(ops.REMOVE);
    ops.push(firstNode(i));
    ops.push(lastNode(i));
    freeBlock(i);
}

// ---------------------------------------------------------------------------
// Calls into Roc. Holes, handlers, branches and replies are boxed functions
// that the host calls directly (Template.roc). The host borrows the function.
// The callee consumes its one argument, so the host adds a reference to the
// model when it keeps it. The model is an opaque Box(Model).
// ---------------------------------------------------------------------------

/// Call boxed function `f` with the argument at `arg`. The result goes to `ret`.
fn callErased(f: Callable, ret: *anyopaque, arg: *anyopaque) void {
    const payload: *const abi.RocErasedCallablePayload = @ptrCast(@alignCast(f.?));
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(ROC_HOST, @ptrCast(ret), @ptrCast(arg), f.? + abi.roc_erased_callable_capture_offset, null, &ret_desc);
}

var MODEL: usize = 0;

// The env of the current block: the item indexes of the `each` blocks around it.
var ENV: std.ArrayList(u64) = .empty;
var ENV_LIST: EnvList = .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
var ENV_OK: bool = true;

fn envPush(i: u64) void {
    ENV.append(gpa, i) catch trap();
    ENV_OK = false;
}
fn envPop() void {
    _ = ENV.pop();
    ENV_OK = false;
}

/// The env as a Roc list, with one reference for the callee.
fn envArg() EnvList {
    if (!ENV_OK) {
        if (ENV_LIST.elements_ptr != null) ENV_LIST.decref(ROC_HOST);
        ENV_LIST = if (ENV.items.len == 0) .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 } else EnvList.fromSlice(ENV.items, ROC_HOST);
        ENV_OK = true;
    }
    if (ENV_LIST.elements_ptr != null) ENV_LIST.incref(1);
    return ENV_LIST;
}

const NO_EV = RocStr{ .bytes = null, .capacity_or_alloc_ptr = 0, .length = 0 };

/// The argument of a hole call: one more reference to the model, which the host keeps.
fn holeArg() CallArg {
    mem.incref(MODEL);
    return .{ .model = @ptrFromInt(MODEL), .env = envArg(), .ev = NO_EV, .block = 0 };
}

var STAT_CALLS: u32 = 0;

fn callText(f: Callable) RocStr {
    STAT_CALLS += 1;
    var arg = holeArg();
    var s: RocStr = undefined;
    callErased(f, &s, &arg);
    return s;
}

/// A boolean hole gives "" for false.
fn callFlag(f: Callable) bool {
    const s = callText(f);
    const v = s.len() > 0;
    abi.roc_drop_str(s);
    return v;
}

fn callKeys(f: Callable) KeyList {
    STAT_CALLS += 1;
    var arg = holeArg();
    var ks: KeyList = undefined;
    callErased(f, &ks, &arg);
    return ks;
}

// ---------------------------------------------------------------------------
// Mount
// ---------------------------------------------------------------------------

fn writeHole(i: u32, hi: usize, h: *const Hole, value: []const u8, flag: bool) void {
    const node = blk(i).base + h.ref;
    switch (h.kind) {
        HOLE_TEXT => {
            ops.op(ops.TEXT);
            ops.push(node);
            ops.pushInline(value);
        },
        HOLE_ATTR, HOLE_PROP => {
            ops.op(if (h.kind == HOLE_ATTR) ops.ATTR else ops.PROP);
            ops.push(node);
            ops.pushName(h.name);
            ops.pushInline(value);
        },
        else => {
            ops.op(ops.BOOL);
            ops.push(node);
            ops.pushName(h.name);
            ops.push(@intFromBool(flag));
        },
    }
    _ = hi;
}

// A style hole changed in the current group of style holes of one element.
var STYLE_DIRTY: bool = false;
var STYLE_BUF: std.ArrayList(u8) = .empty;

/// Write the `style` attribute of the element of style hole `hi`, the last of
/// its group: "name: value" of each style hole of the element, joined by "; ".
fn writeStyle(i: u32, hi: usize) void {
    const holes = tmpl(blk(i).tmpl).holes;
    const ref = holes[hi].ref;
    var first = hi;
    while (first > 0 and holes[first - 1].kind == HOLE_STYLE and holes[first - 1].ref == ref) first -= 1;
    STYLE_BUF.clearRetainingCapacity();
    for (first..hi + 1) |k| {
        if (k > first) STYLE_BUF.appendSlice(gpa, "; ") catch trap();
        STYLE_BUF.appendSlice(gpa, slice(holes[k].name)) catch trap();
        STYLE_BUF.appendSlice(gpa, ": ") catch trap();
        STYLE_BUF.appendSlice(gpa, blk(i).cells[k].text.items) catch trap();
    }
    ops.op(ops.ATTR);
    ops.push(blk(i).base + ref);
    ops.pushNameBytes("style");
    ops.pushInline(STYLE_BUF.items);
}

/// Call a hole and update its cell. `force` writes the DOM even when the value is the same (mount).
fn runHole(i: u32, hi: usize, force: bool) void {
    const holes = tmpl(blk(i).tmpl).holes;
    const h = &holes[hi];
    if (h.kind == HOLE_BOOL) {
        const v = callFlag(h.f);
        const cell = &blk(i).cells[hi];
        if (v != cell.flag or (force and v)) {
            cell.flag = v;
            writeHole(i, hi, h, "", v);
        }
        return;
    }
    const s = callText(h.f);
    const v = slice(&s);
    const cell = &blk(i).cells[hi];
    const changed = force or !std.mem.eql(u8, cell.text.items, v);
    if (changed) {
        cell.text.clearRetainingCapacity();
        cell.text.appendSlice(gpa, v) catch trap();
    }
    abi.roc_drop_str(s);
    if (h.kind == HOLE_STYLE) {
        // One `style` write for the group, after its last hole.
        STYLE_DIRTY = STYLE_DIRTY or changed;
        const last = hi + 1 == holes.len or holes[hi + 1].kind != HOLE_STYLE or holes[hi + 1].ref != h.ref;
        if (last and STYLE_DIRTY) writeStyle(i, hi);
        if (last) STYLE_DIRTY = false;
    } else if (changed) {
        writeHole(i, hi, h, cell.text.items, false);
    }
}

/// Mount template `ti` before node `before` (NONE: at the end of the root).
fn mountBlock(ti: u32, parent: u32, kind: Kind, key: []const u8, index: u32, before: u32) u32 {
    sendTemplate(ti);
    const t = tmpl(ti);
    const i = newBlock();
    const cells = gpa.alloc(Cell, t.holes.len) catch trap();
    @memset(cells, .{});
    const slots = gpa.alloc(SlotState, t.slots.len) catch trap();
    @memset(slots, .{});
    const b = blk(i);
    b.* = .{ .gen = b.gen, .tmpl = ti, .parent = parent, .kind = kind, .index = index, .base = takeBase(ti), .epoch = EPOCH, .live = true, .cells = cells, .slots = slots };
    b.key.appendSlice(gpa, key) catch trap();
    LIVE += 1;
    ops.op(ops.CLONE);
    ops.push(ti);
    ops.push(b.base);
    ops.push(before);
    if (kind == .item) envPush(index);
    defer if (kind == .item) envPop();
    for (0..t.holes.len) |hi| runHole(i, hi, true);
    for (t.handlers, 0..) |*hd, k| {
        ops.op(ops.ON);
        ops.push(blk(i).base + hd.ref);
        ops.pushName(hd.event);
        ops.push(handleOf(i));
        ops.push(@intCast(k));
    }
    for (t.subs, 0..) |*sb, k| {
        ops.op(ops.SUB);
        ops.push(handleOf(i));
        ops.push(@intCast(k));
        ops.pushName(sb.kind);
        ops.pushInline(slice(sb.arg));
    }
    for (0..t.slots.len) |si| mountSlot(i, @intCast(si));
    return i;
}

inline fn anchorOf(i: u32, sl: *const Slot) u32 {
    return blk(i).base + sl.ref;
}

inline fn childTemplate(i: u32, sl: *const Slot) u32 {
    _ = i;
    return sl.child;
}

fn appendKid(i: u32, si: u32, kid: u32) void {
    blk(i).slots[si].kids.append(gpa, kid) catch trap();
}

fn mountSlot(i: u32, si: u32) void {
    const ti = blk(i).tmpl;
    const sl = &tmpl(ti).slots[si];
    const anchor = anchorOf(i, sl);
    switch (sl.kind) {
        SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => {
            const keys = callKeys(sl.keys);
            if (DEBUG) dbgKeys(keys.items());
            const ct = childTemplate(i, sl);
            for (keys.items(), 0..) |*k, n| appendKid(i, si, mountBlock(ct, i, .item, slice(k), @intCast(n), anchor));
            abi.roc_drop_keys(keys);
            _ = watchChanged(i, si, sl);
        },
        SLOT_SHOW => {
            if (callFlag(sl.text)) appendKid(i, si, mountBlock(childTemplate(i, sl), i, .part, "", 0, anchor));
        },
        SLOT_SWITCH => {
            const s = callText(sl.text);
            const key = slice(&s);
            blk(i).slots[si].key.appendSlice(gpa, key) catch trap();
            const ct = branchTemplate(ti, si, key);
            abi.roc_drop_str(s);
            appendKid(i, si, mountBlock(ct, i, .part, "", 0, anchor));
        },
        SLOT_KEYED => appendKid(i, si, mountBlock(childTemplate(i, sl), i, .keyed, slice(sl.key), 0, anchor)),
        SLOT_GATE => if (GATES) appendKid(i, si, mountBlock(childTemplate(i, sl), i, .part, "", 0, anchor)),
        else => {},
    }
}

// ---------------------------------------------------------------------------
// Refresh (rule 6.6). `on` is the number of origin steps the current scope
// path matches, or null when the path is not a prefix of the origin path.
// A step is an `each` item (by key) or a `focus_keyed` scope.
// ---------------------------------------------------------------------------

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
            STEP_BYTES.appendSlice(gpa, b.key.items) catch trap();
            STEPS.append(gpa, .{ .kind = b.kind, .off = off, .len = @intCast(b.key.items.len) }) catch trap();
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
                appendKid(i, si, mountBlock(childTemplate(i, sl), i, .part, "", 0, anchorOf(i, sl)));
            } else if (kids.len > 0) {
                removeBlock(kids[0]);
                blk(i).slots[si].kids.clearRetainingCapacity();
            }
        },
        SLOT_SWITCH => {
            const s = callText(sl.text);
            const key = slice(&s);
            const st = &blk(i).slots[si];
            if (std.mem.eql(u8, st.key.items, key)) {
                if (st.kids.items.len > 0) refreshBlock(st.kids.items[0], on);
            } else {
                if (st.kids.items.len > 0) removeBlock(st.kids.items[0]);
                const st2 = &blk(i).slots[si];
                st2.kids.clearRetainingCapacity();
                st2.key.clearRetainingCapacity();
                st2.key.appendSlice(gpa, key) catch trap();
                const ct = branchTemplate(ti, si, key);
                appendKid(i, si, mountBlock(ct, i, .part, "", 0, anchorOf(i, sl)));
            }
            abi.roc_drop_str(s);
        },
        SLOT_KEYED => {
            const kid = blk(i).slots[si].kids.items[0];
            const key = slice(sl.key);
            // A sibling keyed scope wrote. The user states the lenses are disjoint.
            if (nextStep(on)) |s| {
                if (s.kind == .keyed and !std.mem.eql(u8, stepKey(s), key)) {
                    if (DEBUG) DBG_SKIP = true;
                    return;
                }
            }
            refreshBlock(kid, childOn(on, .keyed, key));
        },
        SLOT_GATE => if (GATES) {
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

// ---------------------------------------------------------------------------
// Gates (docs/gpu/improve-A-model.md 1.4; the desktop engine has the same code).
// After a full write, with the model from before the write kept in BEFORE, a
// gated each compares its list in the old and the new model: an equal list is
// not reconciled (no keys call), and a changed one refreshes only the kept
// items that changed. A gated part refreshes only when it changed. Not in a
// moved item (`GATE_OFF`). Apps without a gate keep no model and pay nothing.
// ---------------------------------------------------------------------------

/// True when some template has a gate: then a full write keeps the model before it.
var HAS_GATE: bool = false;
/// The model before the running full write (0: none). Dropped after the refresh.
var BEFORE: usize = 0;
/// Moved items around the block being refreshed.
var GATE_OFF: u32 = 0;

/// Before a write: keep the model as it is, when a gate can use it.
noinline fn keepBefore(full: bool) void {
    if (!GATES or !full or !HAS_GATE or BEFORE != 0) return;
    mem.incref(MODEL);
    BEFORE = MODEL;
}

noinline fn dropBefore() void {
    if (!GATES or BEFORE == 0) return;
    const b = BEFORE;
    BEFORE = 0;
    abi.roc_drop_model(@ptrFromInt(b));
}

fn gateOn() bool {
    return GATES and BEFORE != 0 and WRITE == .full and GATE_OFF == 0;
}

/// Call gate `f` with the model before and after the write, the env and `map`
/// (the old index of each new item, or empty). The caller drops the result.
fn callDiff(f: Callable, map: []const u64) BoolList {
    mem.incref(BEFORE);
    mem.incref(MODEL);
    const m: EnvList = if (map.len == 0) .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 } else EnvList.fromSlice(map, ROC_HOST);
    var arg = PairArg{ .old = @ptrFromInt(BEFORE), .new = @ptrFromInt(MODEL), .env = envArg(), .map = m };
    var out: BoolList = undefined;
    callErased(f, &out, &arg);
    return out;
}

/// The part of a gate is equal in the old and the new model.
fn partEqual(f: Callable) bool {
    const r = callDiff(f, &.{});
    defer r.decref(ROC_HOST);
    return r.len() == 0;
}

/// A gate skipped block `i`: the debug check verifies it.
fn gateSkip(i: u32) void {
    if (!DEBUG or !GATES) return;
    blk(i).skipped = EPOCH;
    DBG_SKIP = true;
}

/// The kind of the last write (rule 4.6). `quiet`: it changed no list an `each`
/// shows (`on_at`, `on_select`), so the refresh skips the keys holes and the
/// items off the origin path. `shape`: it changed no item that stays in a list
/// (`on_shape`), so the refresh reconciles each list and skips the kept items
/// off the origin path.
const Write = enum { full, quiet, shape };
var WRITE: Write = .full;

// The old selected key, while `watchChanged` reports a change of a selection.
var SEL_OLD: std.ArrayList(u8) = .empty;

/// Call the watched hole of an each: the selected key of an each with a
/// selection, or the fingerprint of the shared state of an `each_shared`.
/// Keep the new value. True when it changed: then SEL_OLD has the old value.
fn watchChanged(i: u32, si: u32, sl: *const Slot) bool {
    if (sl.kind != SLOT_EACH_SEL and sl.kind != SLOT_EACH_DEPS) return false;
    const s = callText(sl.text);
    defer abi.roc_drop_str(s);
    const st = &blk(i).slots[si];
    if (std.mem.eql(u8, st.key.items, slice(&s))) return false;
    SEL_OLD.clearRetainingCapacity();
    SEL_OLD.appendSlice(gpa, st.key.items) catch trap();
    st.key.clearRetainingCapacity();
    st.key.appendSlice(gpa, slice(&s)) catch trap();
    return true;
}

/// True when item key `k` is the old or the new selected key. These items refresh fully.
fn inFan(fan: bool, old: []const u8, i: u32, si: u32, k: []const u8) bool {
    return fan and (std.mem.eql(u8, k, old) or std.mem.eql(u8, k, blk(i).slots[si].key.items));
}

/// Keyed reconcile of an `each`: remove gone keys, mount new keys, move the
/// items that are not on the LIS, then refresh the items the rule selects.
/// A quiet write did not change the list: only the hot item and the old and
/// new selected items refresh, and the keys hole is not called. A shape write
/// did not change the kept items: they refresh only when hot or selected.
/// When the shared state of an `each_shared` changed, all items refresh, after
/// any kind of write: the items read it.
fn reconcile(i: u32, si: u32, sl: *const Slot, on: ?u32) void {
    const changed = watchChanged(i, si, sl);
    const all = changed and sl.kind == SLOT_EACH_DEPS;
    const fan = changed and sl.kind == SLOT_EACH_SEL;
    // A nested `each_sel` sets SEL_OLD again, so keep the old key of this one.
    const sel_old: []u8 = if (fan) gpa.dupe(u8, SEL_OLD.items) catch trap() else &.{};
    defer if (fan) gpa.free(sel_old);
    // Only the item that holds the write can have changed. Other items read only their own item.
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
    const gated = GATES and sl.gated and gateOn();
    // A wide gate (`each_policy`, `each_with_eq`: an item can change other items)
    // gives two Bools when the list changed: the kept items are compared after an
    // item write too.
    const wide = if (gated) w: {
        const first = callDiff(sl.diff, &.{});
        defer first.decref(ROC_HOST);
        if (first.len() == 0) {
            // The list is equal to its old value: no keys call, no item visited.
            for (blk(i).slots[si].kids.items) |id| gateSkip(id);
            return;
        }
        break :w first.len() >= 2;
    } else false;
    const keys = callKeys(sl.keys);
    defer abi.roc_drop_keys(keys);
    const ks = keys.items();
    if (DEBUG) dbgKeys(ks);
    const old = blk(i).slots[si].kids.toOwnedSlice(gpa) catch trap();
    defer gpa.free(old);
    const old_keys = gpa.alloc([]const u8, old.len) catch trap();
    defer gpa.free(old_keys);
    for (old, 0..) |o, j| old_keys[j] = blk(o).key.items;
    const new_keys = gpa.alloc([]const u8, ks.len) catch trap();
    defer gpa.free(new_keys);
    for (ks, 0..) |*k, n| new_keys[n] = slice(k);

    const plan = keyed.plan(gpa, old_keys, new_keys) catch trap();
    defer plan.deinit(gpa);

    // A gated list after a write from outside its items: which kept items changed.
    // After an item write the other items cannot have changed (4.6).
    const mask: ?BoolList = if (gated and (hot == null or wide)) blk: {
        const map = gpa.alloc(u64, ks.len) catch trap();
        defer gpa.free(map);
        for (plan.m4n, map) |m, *x| x.* = if (m == keyed.NO_MATCH) std.math.maxInt(u64) else m;
        break :blk callDiff(sl.diff, map);
    } else null;
    defer if (mask) |m| m.decref(ROC_HOST);

    for (old, 0..) |o, j| {
        if (!plan.used[j]) removeBlock(o);
    }
    const kids = gpa.alloc(u32, ks.len) catch trap();
    defer gpa.free(kids);
    const ct = childTemplate(i, sl);
    var before = anchorOf(i, sl);
    var k = ks.len;
    while (k > 0) {
        k -= 1;
        const m = plan.m4n[k];
        var id: u32 = undefined;
        if (m == keyed.NO_MATCH) {
            id = mountBlock(ct, i, .item, new_keys[k], @intCast(k), before);
        } else {
            id = old[m];
            if (GATES and blk(id).index != k) blk(id).moved = EPOCH;
            blk(id).index = @intCast(k);
            if (!plan.stay[k]) {
                ops.op(ops.MOVE);
                ops.push(firstNode(id));
                ops.push(lastNode(id));
                ops.push(before);
            }
        }
        kids[k] = id;
        before = firstNode(id);
    }
    const st = &blk(i).slots[si];
    st.kids.appendSlice(gpa, kids) catch trap();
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
            if (DEBUG) DBG_SKIP = true;
        } else if (mask) |bits| {
            const b = bits.items();
            if (n >= b.len or b[n]) refreshBlock(id, null) else gateSkip(id);
        } else {
            refreshBlock(id, null);
        }
    }
}

// ---------------------------------------------------------------------------
// Entry points
// ---------------------------------------------------------------------------

var STAT_OPS: u32 = 0;
/// Bytes Roc allocated in the last handler or reply call. A write in place
/// allocates almost nothing; a copied model or list shows here.
var STAT_WRITE: usize = 0;

/// Initialise the app with the flags string JS wrote via js_alloc, then mount the view.
export fn start(flags_ptr: usize, flags_len: usize) void {
    lib.canary.writeStackCanary();
    lib.roc.LOG_CRASH = true;
    if (DEBUG) DBG_EVENT = "init";
    MODEL = @intFromPtr(abi.roc_init(StrOps.fromParts(flags_ptr, flags_len)));
    const root = addTemplates(abi.roc_view());
    ops.reset();
    EPOCH = 1;
    STAT_CALLS = 0;
    _ = mountBlock(root, NONE, .root, "", 0, NONE);
    STAT_OPS = ops.count();
    if (DEBUG and DBG_ON) dbgCapture();
}

/// Run handler `hi` of block handle `bh` with the event data JS wrote via js_alloc.
/// Returns 1 when there are ops to apply.
export fn dispatch(bh: u32, hi: u32, ptr: usize, len: usize) u32 {
    return runAct(bh, hi, ptr, len, false);
}

/// Run subscription `si` of block handle `bh`, as `dispatch` runs a handler.
export fn fire(bh: u32, si: u32, ptr: usize, len: usize) u32 {
    return runAct(bh, si, ptr, len, true);
}

fn runAct(bh: u32, n: u32, ptr: usize, len: usize, sub: bool) u32 {
    const ev = StrOps.fromParts(ptr, len);
    const i = liveBlock(bh) orelse {
        abi.roc_drop_str(ev);
        return 0;
    };
    const t = tmpl(blk(i).tmpl);
    if (n >= (if (sub) t.subs.len else t.handlers.len)) trap();
    writeFrom(i);
    // An `on_list` or `on_select` handler writes at the list around its item: the origin is the scope of the list.
    const mode: u8 = if (sub) 0 else t.handlers[n].mode;
    if (DEBUG) DBG_EVENT = slice(if (sub) t.subs[n].kind else t.handlers[n].event);
    if (mode & compile.MODE_UP != 0) setOrigin(listScope(i));
    const acts: []const Callable = if (sub) (&t.subs[n].act)[0..1] else t.acts[t.handlers[n].off..][0..t.handlers[n].len];
    // The replies of the Ctx go to the scope of the handler, not to a `show` or `switch` part.
    const scope = handleOf(scopeOf(i));
    CUR_SCOPE = scope;
    keepBefore(mode & (compile.MODE_QUIET | compile.MODE_SHAPE) == 0);
    const bytes0 = lib.alloc.ROC_BYTES;
    // The handlers of one event run in order. Each call consumes its argument.
    // The model goes without an extra reference, so it is written in place.
    for (acts, 0..) |act, k| {
        if (k + 1 < acts.len) ev.incref(1);
        var arg = CallArg{ .model = @ptrFromInt(MODEL), .env = envArg(), .ev = ev, .block = scope };
        callErased(act, &MODEL, &arg);
    }
    STAT_WRITE = lib.alloc.ROC_BYTES - bytes0;
    refreshAll(if (mode & compile.MODE_QUIET != 0) .quiet else if (mode & compile.MODE_SHAPE != 0) .shape else .full);
    return 1;
}

// ---------------------------------------------------------------------------
// Effects (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 7). Each hosted function of
// platforms/shpadoinkle/Host.roc writes one entry to the effect queue. JS runs
// it and, for an effect with a reply, calls the `reply_*` export of its payload
// type. The reply carries the handle of the block that started it, so it is
// dropped when that block is gone.
// Entry: code, then fields. A string or bytes field is inline (length, words).
//   HTTP 1: id, method, url, n headers, (name, value)*, timeout lo, hi, body
//   HTTP_FILE 2: id, method, url, n headers, (name, value)*, file id
//   TIMER 3: id, key, ms lo, hi | CANCEL 4: key, scope (the key table of the handler)
//   DIGEST 5: id, algorithm, bytes | DIGEST_FILE 6: id, algorithm, file id
//   URL 7: id | LOG 8, NAVIGATE 9, PUSH_URL 10, REPLACE_URL 11: text
//   PORT 12: name, value | SHOW_MODAL 13, CLOSE_MODAL 14: selector
//   TASK 15: id, starter (a direct-style task; the task that started it, or NONE)
//   DEFER 16: id, task (an `Io.defer!` write of the task, a `task` reply)
//   SPAWN 17: id, parent (a `Task.spawn!` child of the running task; pf.Task)
//   WROTE 18: (a task wrote the model: tasks in `when!` look again, also when the
//   write changed no DOM)
// ---------------------------------------------------------------------------

const E_HTTP: u32 = 1;
const E_HTTP_FILE: u32 = 2;
const E_TIMER: u32 = 3;
const E_CANCEL: u32 = 4;
const E_DIGEST: u32 = 5;
const E_DIGEST_FILE: u32 = 6;
const E_URL: u32 = 7;
const E_LOG: u32 = 8;
const E_NAVIGATE: u32 = 9;
const E_PUSH_URL: u32 = 10;
const E_REPLACE_URL: u32 = 11;
const E_PORT: u32 = 12;
const E_SHOW_MODAL: u32 = 13;
const E_CLOSE_MODAL: u32 = 14;
const E_TASK: u32 = 15;
const E_DEFER: u32 = 16;
const E_SPAWN: u32 = 17;
const E_WROTE: u32 = 18;

/// The payload type of a reply. Each one has its own argument record.
/// `task_fn`: a direct-style task that did not run yet; `task`: the reply it gave.
const ReplyKind = enum(u8) { http, time, bytes, str, task_fn, task };
/// A task also has an owner (its block, or NONE once canceled: then its waits
/// give status 2 and its writes are dropped), and `io` once it read or wrote the model.
const Reply = struct { block: u32, f: Callable, kind: ReplyKind, owner: u32 = NONE, io: bool = false };
var REPLIES: std.ArrayList(Reply) = .empty;
var FREE_REPLIES: std.ArrayList(u32) = .empty;
var EFFECTS = lib.wordbuf.WordBuf{};
var STAT_DROPPED: u32 = 0;

const HeaderList = @typeInfo(@TypeOf(abi.roc_http)).@"fn".param_types[3].?;
const Header = mem.ListElem(HeaderList);
comptime {
    _ = mem.fieldOff(Header, "name", RocStr);
    _ = mem.fieldOff(Header, "value", RocStr);
}

inline fn epush(w: u32) void {
    EFFECTS.push(lib.wordbuf.EFFECTS_INITIAL, w);
}

fn eBytes(v: []const u8) void {
    EFFECTS.pushInline(lib.wordbuf.EFFECTS_INITIAL, @intFromPtr(v.ptr), v.len);
}

/// Push a string field and release the Roc string.
fn eStr(s: RocStr) void {
    eBytes(slice(&s));
    s.decref(ROC_HOST);
}

fn eU64(v: u64) void {
    epush(@truncate(v));
    epush(@truncate(v >> 32));
}

fn eHeaders(hs: HeaderList) void {
    const items = hs.items();
    epush(@intCast(items.len));
    for (items) |*h| {
        eBytes(slice(&h.name));
        eBytes(slice(&h.value));
    }
    hs.deinit(ROC_HOST);
}

/// Keep a reply and push the head of its entry: code, reply id. Returns the id.
fn eReply(code: u32, block: u32, f: Callable, kind: ReplyKind) u32 {
    const r = Reply{ .block = block, .f = f, .kind = kind };
    const id: u32 = if (FREE_REPLIES.pop()) |free| blk: {
        REPLIES.items[free] = r;
        break :blk free;
    } else blk: {
        REPLIES.append(gpa, r) catch trap();
        break :blk @intCast(REPLIES.items.len - 1);
    };
    if (DEBUG) dbgReply(id);
    epush(code);
    epush(id);
    return id;
}

export fn roc_http(block: u32, method: RocStr, url: RocStr, headers: HeaderList, body: abi.RocListWith(u8, false), timeout: u64, f: Callable) callconv(.c) void {
    _ = eReply(E_HTTP, block, f, .http);
    eStr(method);
    eStr(url);
    eHeaders(headers);
    eU64(timeout);
    eBytes(body.items());
    body.decref(ROC_HOST);
}

export fn roc_http_file(block: u32, method: RocStr, url: RocStr, headers: HeaderList, file: u32, f: Callable) callconv(.c) void {
    _ = eReply(E_HTTP_FILE, block, f, .http);
    eStr(method);
    eStr(url);
    eHeaders(headers);
    epush(file);
}

export fn roc_timer(block: u32, key: RocStr, ms: u64, f: Callable) callconv(.c) void {
    _ = eReply(E_TIMER, block, f, .time);
    eStr(key);
    eU64(ms);
}

export fn roc_cancel(key: RocStr) callconv(.c) void {
    epush(E_CANCEL);
    eStr(key);
    epush(CUR_SCOPE);
}

export fn roc_digest(block: u32, algorithm: RocStr, bytes: abi.RocListWith(u8, false), f: Callable) callconv(.c) void {
    _ = eReply(E_DIGEST, block, f, .bytes);
    eStr(algorithm);
    eBytes(bytes.items());
    bytes.decref(ROC_HOST);
}

export fn roc_digest_file(block: u32, algorithm: RocStr, file: u32, f: Callable) callconv(.c) void {
    _ = eReply(E_DIGEST_FILE, block, f, .bytes);
    eStr(algorithm);
    epush(file);
}

export fn roc_url(block: u32, f: Callable) callconv(.c) void {
    _ = eReply(E_URL, block, f, .str);
}

fn eText(code: u32, s: RocStr) void {
    epush(code);
    eStr(s);
}

export fn roc_log(s: RocStr) callconv(.c) void {
    eText(E_LOG, s);
}
export fn roc_navigate(s: RocStr) callconv(.c) void {
    eText(E_NAVIGATE, s);
}
export fn roc_push_url(s: RocStr) callconv(.c) void {
    eText(E_PUSH_URL, s);
}
export fn roc_replace_url(s: RocStr) callconv(.c) void {
    eText(E_REPLACE_URL, s);
}
export fn roc_port(name: RocStr, value: RocStr) callconv(.c) void {
    eText(E_PORT, name);
    eStr(value);
}
export fn roc_show_modal(s: RocStr) callconv(.c) void {
    eText(E_SHOW_MODAL, s);
}
export fn roc_close_modal(s: RocStr) callconv(.c) void {
    eText(E_CLOSE_MODAL, s);
}

// ---------------------------------------------------------------------------
// Experimental: direct-style tasks with JSPI (docs 5.3). `roc_task` keeps a
// task like a reply. JS calls `run_task` through `WebAssembly.promising`. A
// wait (`roc_wait`) calls the JS import `js_wait`, a `WebAssembly.Suspending`
// function, so the wasm stack of the task stops until the result is here.
// Then JS calls `finish_task`, which applies the reply of the task to the
// model of that time.
//
// Many tasks can wait at the same time. JSPI keeps the wasm stack of a task,
// but not the shadow stack in linear memory (`__stack_pointer`). So all tasks
// run on the one shadow stack, below TOP (the stack pointer when wasm is
// idle). A wait copies the used part [sp, TOP) of the task to the heap and
// sets the stack pointer to TOP. Other calls run meanwhile. On resume, the wait
// copies the bytes back to the same addresses, so pointers into the frames
// stay valid. The canary and the stack-first layout guard each task as they
// guard any call. A wait costs a copy of the stack depth of the task.
// ---------------------------------------------------------------------------

/// The stack pointer when wasm is idle, while a task runs. 0: no task runs.
var TASK_TOP: usize = 0;
/// Waiting tasks and the bytes of their stacks on the heap.
var TASK_WAITING: u32 = 0;
var TASK_SAVED: usize = 0;

/// The stack of a waiting task, and the result that JS writes: [body ptr, body len].
const Wait = struct { low: usize, top: usize, buf: []u8, out: [2]u32 };

inline fn getSP() usize {
    return asm volatile (
        \\.globaltype __stack_pointer, i32
        \\global.get __stack_pointer
        \\local.set %[ret]
        : [ret] "=r" (-> usize),
        :
        : .{ .memory = true });
}

inline fn setSP(v: usize) void {
    asm volatile (
        \\.globaltype __stack_pointer, i32
        \\local.get %[v]
        \\global.set __stack_pointer
        :
        : [v] "r" (v),
        : .{ .memory = true });
}

/// Start a wait: copy the stack of the task to the heap, give the stack to
/// other calls. Inline: the stack pointer must stay at TOP until the JS call.
inline fn waitBegin() *Wait {
    const top = TASK_TOP;
    if (top == 0) trap(); // a wait outside a task
    const low = getSP();
    const w = gpa.create(Wait) catch trap();
    const buf = gpa.alloc(u8, top - low) catch trap();
    @memcpy(buf, @as([*]const u8, @ptrFromInt(low))[0..buf.len]);
    w.* = .{ .low = low, .top = top, .buf = buf, .out = .{ 0, 0 } };
    TASK_TOP = 0;
    TASK_WAITING += 1;
    TASK_SAVED += buf.len;
    setSP(top);
    return w;
}

/// End a wait: the stack is idle (at TOP), so put the task back on it.
/// Returns what JS wrote at `out`.
inline fn waitEnd(w: *Wait) [2]u32 {
    // A resume inside another call would put the task on its frames.
    if (getSP() != w.top) trap();
    setSP(w.low);
    @memcpy(@as([*]u8, @ptrFromInt(w.low))[0..w.buf.len], w.buf);
    TASK_TOP = w.top;
    TASK_WAITING -= 1;
    TASK_SAVED -= w.buf.len;
    const out = w.out;
    gpa.free(w.buf);
    gpa.destroy(w);
    return out;
}

// `Io` tasks (docs/gpu/DESIGN.md 4.1, 5.1, 5.2; phase 18, Html task handlers) are
// direct-style tasks too: core `Ctx.run!`/`latest!` and task nodes send a `Task`
// whose `Await` reaches `Io.call!` kind k as wait kind 100 + k (`Io.of_task`), and
// `Ctx.access!` is `Host.access!` (`roc_access`). The host keeps, for each task,
// its owner (5.1): the block whose handler or task node started it (`CUR_OWNER`),
// or, for a task a task starts (`io.run!`), the owner of that task. A task is
// canceled when its owner is freed (a hidden `show`, a removed item, a new
// `task_of` key) or when JS cancels it by key (`task_cancel`; the key tables are
// in JS, runtime.js; `task_ctl`). A canceled task's waits give status 2 at once, its writes
// and starts are dropped (R6); a write that frees its own owner cancels it at
// that write (R7). A read or a write is one host call (`roc_access` gives the
// model and the env), so a read and the write after it stay atomic (R1); the
// kinds that do not wait go through the plain import `js_io` (no suspension, R1),
// the others through `js_wait`, which always suspends (JSPI), also when JS
// answers at once. `pf.Task` children are tasks too (`roc_spawn`, `roc_take`);
// JS keeps the tree, the scopes and the WebSocket connections.
// A write applies now and refreshes (R3); refreshes add to the op list until JS
// applies it (`stat_ops`), so several writes between two waits all reach the DOM.

/// The task that runs now (between two waits), or NONE.
var CUR_TASK: u32 = NONE;
/// The block of the last write (`writeFrom`): in `runAct`, the block whose handler
/// or task node runs; the root (handle 0) for `init!`. Outside a task only handlers
/// and `init!` start tasks.
var CUR_OWNER: u32 = 0;
/// The scope of the handler that runs now (`runAct`): the key table of `ctx.cancel!`.
var CUR_SCOPE: u32 = 0;
/// `Io` tasks that read or wrote the model and did not end (check host). They can hold
/// model parts on their saved stacks, so the capture check waits until there are none.
var IO_TASKS: u32 = 0;

export fn roc_task(block: u32, f: Callable) callconv(.c) void {
    var owner = CUR_OWNER;
    if (CUR_TASK != NONE) {
        // R6: a canceled task starts nothing. A task's child belongs to the task's owner.
        if (!taskLive(CUR_TASK)) {
            abi.decrefErasedCallable(f, ROC_HOST);
            return;
        }
        owner = REPLIES.items[CUR_TASK].owner;
    }
    const id = eReply(E_TASK, block, f, .task_fn);
    REPLIES.items[id].owner = owner;
    // The starter, for the task path in errors (R12).
    epush(CUR_TASK);
}

/// `Task.spawn!` (pf.Task): a child of the running task, with its block and owner, so
/// a freed owner cancels the whole tree; JS keeps the tree (scopes, joins, R6). The
/// child runs as a task (`run_task`); its result, a thunk, stays under its id for
/// `roc_take` until the scope that owns it closes (JS calls `drop_reply`). A canceled
/// task spawns nothing: NONE, which JS answers as a canceled child.
export fn roc_spawn(f: Callable) callconv(.c) u64 {
    const p = CUR_TASK;
    if (p == NONE) trap();
    if (!taskLive(p)) {
        abi.decrefErasedCallable(f, ROC_HOST);
        return NONE;
    }
    const r = REPLIES.items[p];
    const id = eReply(E_SPAWN, r.block, f, .task_fn);
    REPLIES.items[id].owner = r.owner;
    epush(p);
    return id;
}

/// The result thunk of a child that ended (`Task.await!`), with one more reference.
export fn roc_take(id: u64) callconv(.c) Callable {
    if (id >= REPLIES.items.len) trap();
    const r = REPLIES.items[@intCast(id)];
    if (r.f == null or r.kind != .task) trap();
    abi.increfErasedCallable(r.f, 1);
    return r.f;
}

/// True while task `id` is not canceled: its owner is mounted.
noinline fn taskLive(id: u32) bool {
    const o = REPLIES.items[id].owner;
    return o != NONE and liveBlock(o) != null;
}

/// JS asks or tells about task `id` (one export, so an app pays one entry). op 0:
/// 1 while it is not canceled (JS aborts the wait of one that is); 1: cancel it (a
/// key; its next wait gives status 2); 2: its anchor, the block of its key table.
export fn task_ctl(id: u32, op: u32) u32 {
    if (id >= REPLIES.items.len or REPLIES.items[id].f == null) return 0;
    const r = &REPLIES.items[id];
    switch (op) {
        1 => r.owner = NONE,
        2 => return r.block,
        else => {},
    }
    return @intFromBool(taskLive(id));
}

/// Task `id` ended.
fn endIo(id: u32) void {
    if (!DEBUG) return;
    if (REPLIES.items[id].io) IO_TASKS -= 1;
    REPLIES.items[id].io = false;
}

/// `Ctx.access!` of an `Io` task (core `Io.of_task`): mode 0 applies `f` now
/// (dropped when the task is canceled), 1 keeps it for the task's end (`defer!`,
/// applied by JS through `finish_task` while the env block is mounted, R8), 2
/// only reads. Gives the model after it and the env of the task's block now (none
/// once the block is gone: a read through an `each` item then traps in the task,
/// "stale each index"; it was canceled, so JS ends it quietly; R9 on the web).
export fn roc_access(mode: u32, f: Callable) callconv(.c) TaskArg {
    const id = CUR_TASK;
    if (id == NONE) trap(); // an `Io` call outside a task
    if (DEBUG and !REPLIES.items[id].io) {
        REPLIES.items[id].io = true;
        IO_TASKS += 1;
    }
    if (mode == 0 and taskLive(id)) {
        if (liveBlock(REPLIES.items[id].block)) |i| {
            writeFrom(i);
            var arg = TaskArg{ .model = @ptrFromInt(MODEL), .env = envArg() };
            applyReply(f, &arg);
            epush(E_WROTE);
        } else abi.decrefErasedCallable(f, ROC_HOST);
    } else if (mode == 1) {
        _ = eReply(E_DEFER, REPLIES.items[id].block, f, .task);
        epush(id);
    } else abi.decrefErasedCallable(f, ROC_HOST);
    // The env of the block now (the write may have moved or freed it).
    if (liveBlock(REPLIES.items[id].block)) |i| writeFrom(i) else {
        ENV.clearRetainingCapacity();
        ENV_OK = false;
    }
    mem.incref(MODEL);
    return .{ .model = @ptrFromInt(MODEL), .env = envArg() };
}

/// kind, number, text a, text b, bytes c, the address of [body ptr, body len]
/// that JS fills, the task. Returns the status. Kinds and fields: `packages/core/Await.roc`;
/// 100 + k: `Io.call!` kind k (JS gives status 2 for a canceled task).
extern "env" fn js_wait(kind: u32, num: f64, ap: usize, al: usize, bp: usize, bl: usize, cp: usize, cl: usize, out: usize, task: u32) u32;

/// The same for the `Io` kinds that do not wait (`NO_WAIT`): a plain import, so the
/// task does not suspend (R1: no other task runs between, say, a `now!` and the
/// `write!` after it) and it also works outside a task (`WebSocket.send!` in a handler).
extern "env" fn js_io(kind: u32, num: f64, ap: usize, al: usize, cp: usize, cl: usize, out: usize, task: u32) u32;

/// Bit k: `Io` kind k (wait kind 100 + k) answers at once (docs/gpu/DESIGN.md 5.3):
/// mode probe 0, now 5, stdin 10, print 11, cancel a key 12, task error 14, exit 15,
/// take a key 17, monotonic 18, network probe 19, WebSocket send 21, 22, close 25,
/// buffered amount 28, scope open 62.
const NO_WAIT: u64 = 1 << 0 | 1 << 5 | 1 << 10 | 1 << 11 | 1 << 12 | 1 << 14 | 1 << 15 | 1 << 17 | 1 << 18 | 1 << 19 | 1 << 21 | 1 << 22 | 1 << 25 | 1 << 28 | 1 << 62;

export fn roc_wait(kind: u32, num: u64, a: RocStr, b: RocStr, c: abi.RocListWith(u8, false)) callconv(.c) AwaitRet {
    const as = slice(&a);
    const bs = slice(&b);
    const cs = c.items();
    const task = CUR_TASK;
    if (kind -% 100 < 64 and NO_WAIT >> @intCast(kind - 100) & 1 != 0) {
        var out = [2]u32{ 0, 0 };
        const status = js_io(kind, @floatFromInt(num), @intFromPtr(as.ptr), as.len, @intFromPtr(cs.ptr), cs.len, @intFromPtr(&out), task);
        a.decref(ROC_HOST);
        b.decref(ROC_HOST);
        c.decref(ROC_HOST);
        return .{ .status = @truncate(status), .body = bytesFrom(out[0], out[1]) };
    }
    const w = waitBegin();
    CUR_TASK = NONE;
    // JS reads the arguments before it waits: they can be on the stack of the task.
    const status = js_wait(kind, @floatFromInt(num), @intFromPtr(as.ptr), as.len, @intFromPtr(bs.ptr), bs.len, @intFromPtr(cs.ptr), cs.len, @intFromPtr(&w.out), task);
    const out = waitEnd(w);
    CUR_TASK = task;
    a.decref(ROC_HOST);
    b.decref(ROC_HOST);
    c.decref(ROC_HOST);
    return .{ .status = @truncate(status), .body = bytesFrom(out[0], out[1]) };
}

/// Run task `id`. Its reply stays under the same id for `finish_task`.
/// Returns 0 when the block of the task is gone: then the task is dropped.
/// No frame of its own: TOP is the stack pointer of the JS call.
export fn run_task(id: u32) u32 {
    TASK_TOP = getSP();
    const ok = @call(.never_inline, runTask, .{id});
    TASK_TOP = 0;
    return ok;
}

fn runTask(id: u32) u32 {
    if (id >= REPLIES.items.len) trap();
    const r = REPLIES.items[id];
    if (r.f == null or r.kind != .task_fn) trap();
    if (liveBlock(r.block) == null) {
        drop_reply(id);
        STAT_DROPPED += 1;
        return 0;
    }
    var arg: u32 = r.block;
    var reply: Callable = null;
    CUR_TASK = id;
    // Other calls can run while the task waits. Read REPLIES again after it.
    callErased(r.f, @ptrCast(&reply), &arg);
    CUR_TASK = NONE;
    abi.decrefErasedCallable(r.f, ROC_HOST);
    endIo(id);
    REPLIES.items[id].f = reply;
    REPLIES.items[id].kind = .task;
    return 1;
}

/// After a trap in task `id` (stack overflow, crash): give the stack back,
/// write the canary again and drop the task. Its allocations stay (a leak).
export fn task_abort(id: u32) void {
    if (TASK_TOP != 0) setSP(TASK_TOP);
    TASK_TOP = 0;
    CUR_TASK = NONE;
    @call(.never_inline, abortTask, .{id});
}

fn abortTask(id: u32) void {
    lib.canary.repair();
    if (id < REPLIES.items.len and REPLIES.items[id].f != null) {
        // No `endIo`: the leaked heap of a task that touched the model can hold model
        // parts for good, so the capture check (check host) stays off after it.
        drop_reply(id);
        STAT_DROPPED += 1;
    }
}

/// Waiting tasks, and the bytes of their stacks on the heap.
export fn task_waiting() u32 {
    return TASK_WAITING;
}
export fn task_saved() usize {
    return TASK_SAVED;
}

/// Apply the reply of task `id` (or a defer), as `reply_*` does. Returns 1 when there are ops to apply.
export fn finish_task(id: u32) u32 {
    const r = takeReply(id, .task) orelse return 0;
    var arg = TaskArg{ .model = @ptrFromInt(MODEL), .env = envArg() };
    applyReply(r.f, &arg);
    return 1;
}

export fn effects_ptr() usize {
    return EFFECTS.ptr;
}
export fn effects_len() usize {
    return EFFECTS.len;
}
/// JS calls this after it reads the queue. The fields are inline, so there is nothing to free.
export fn effects_clear() void {
    EFFECTS.len = 0;
}

/// Set the env of block `i` and the origin of the write, before a handler or reply runs.
noinline fn writeFrom(i: u32) void {
    ENV.clearRetainingCapacity();
    var at = i;
    while (at != NONE) : (at = blk(at).parent) {
        if (blk(at).kind == .item) ENV.append(gpa, blk(at).index) catch trap();
    }
    std.mem.reverse(u64, ENV.items);
    ENV_OK = false;
    // A handler's block owns the tasks it starts (5.1). A reply or a task write
    // starts none, so their blocks do no harm here.
    CUR_OWNER = handleOf(i);
    setOrigin(i);
}

/// The nearest item, `focus_keyed` scope or root at or above block `i`. A
/// `show` or `switch` part adds no env entry and no zoom, so a reply of a
/// handler in the part has the same target, also after the part goes.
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
fn refreshAll(write: Write) void {
    ENV.clearRetainingCapacity();
    ENV_OK = false;
    // No reset: JS empties the op list when it applied it (`stat_ops`), so the
    // ops of task writes that JS did not apply yet stay before these.
    EPOCH += 1;
    STAT_CALLS = 0;
    WRITE = write;
    defer WRITE = .full;
    if (DEBUG) DBG_SKIP = false;
    if (GATES) GATE_OFF = 0;
    refreshBlock(0, 0);
    dropBefore();
    STAT_OPS = ops.count();
    if (DEBUG and DBG_ON and (write == .quiet or DBG_SKIP)) verify();
    if (DEBUG and DBG_ON) dbgCapture();
}

fn liveBlock(bh: u32) ?u32 {
    const i = bh & IDX_MASK;
    if (i >= BLOCKS.items.len or !blk(i).live or handleOf(i) != bh) return null;
    return i;
}

/// Take reply `id`. Returns its function, with the env and origin of its block
/// set for the write, or null when the block is gone: then the reply is dropped.
fn takeReply(id: u32, kind: ReplyKind) ?struct { f: Callable } {
    if (id >= REPLIES.items.len) trap();
    const r = REPLIES.items[id];
    if (r.f == null or r.kind != kind) trap();
    REPLIES.items[id].f = null;
    FREE_REPLIES.append(gpa, id) catch trap();
    const i = liveBlock(r.block) orelse {
        STAT_DROPPED += 1;
        abi.decrefErasedCallable(r.f, ROC_HOST);
        return null;
    };
    writeFrom(i);
    // A reply that a reply starts tells the event of the first handler.
    if (DEBUG) DBG_EVENT = REPLY_EVENT.items[id];
    return .{ .f = r.f };
}

/// A List(U8) over the js_alloc block at `ptr`, which it takes.
fn bytesFrom(ptr: usize, len: usize) abi.RocListWith(u8, false) {
    if (len == 0) {
        if (ptr != 0) lib.alloc.hostDealloc(ptr - 4);
        return .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
    }
    return .{ .elements_ptr = @ptrFromInt(ptr), .length = len, .capacity_or_alloc_ptr = len << 1 };
}

/// The response headers from JS, "name\tvalue" lines in the js_alloc block at
/// `ptr` (which it frees), as a Roc list. A line without a tab is not a header;
/// a value can hold a tab. The host splits them, so Roc has no parse code (docs 7.2).
fn headerList(ptr: usize, len: usize) HeaderList {
    // Pass 1 counts the headers, pass 2 fills the list.
    var list = HeaderList.empty();
    var pass: u32 = 0;
    while (pass < 2) : (pass += 1) {
        var n: usize = 0;
        var line: usize = 0;
        var tab: usize = 0;
        var i: usize = 0;
        while (i <= len) : (i += 1) {
            const c: u8 = if (i == len) '\n' else mem.rd8(ptr + i);
            if (c == '\t' and tab == 0) tab = i + 1;
            if (c != '\n') continue;
            if (tab != 0) {
                if (pass == 1) list.elements_ptr.?[n] = .{
                    .name = StrOps.copied(ptr + line, tab - 1 - line),
                    .value = StrOps.copied(ptr + tab, i - tab),
                };
                n += 1;
            }
            line = i + 1;
            tab = 0;
        }
        if (pass == 0) list = HeaderList.allocate(n, ROC_HOST);
    }
    if (ptr != 0) lib.alloc.hostDealloc(ptr - 4);
    return list;
}

/// An HTTP response: status, headers as "name\tvalue" lines, body. Returns 1 when there are ops to apply.
export fn reply_http(id: u32, status: u32, hp: usize, hl: usize, bp: usize, bl: usize) u32 {
    const body = bytesFrom(bp, bl);
    const r = takeReply(id, .http) orelse {
        if (hp != 0) lib.alloc.hostDealloc(hp - 4);
        body.decref(ROC_HOST);
        return 0;
    };
    var arg = replyArg();
    arg.status = @truncate(status);
    arg.headers = headerList(hp, hl);
    arg.body = body;
    applyReply(r.f, &arg);
    return 1;
}

/// A timer: the time in ms since the Unix epoch.
export fn reply_time(id: u32, now: f64) u32 {
    const r = takeReply(id, .time) orelse return 0;
    var arg = replyArg();
    arg.time = @intFromFloat(now);
    applyReply(r.f, &arg);
    return 1;
}

/// A digest: the hash bytes JS wrote via js_alloc.
export fn reply_bytes(id: u32, ptr: usize, len: usize) u32 {
    const bytes = bytesFrom(ptr, len);
    const r = takeReply(id, .bytes) orelse {
        bytes.decref(ROC_HOST);
        return 0;
    };
    var arg = replyArg();
    arg.body = bytes;
    applyReply(r.f, &arg);
    return 1;
}

/// A string reply (the current URL).
export fn reply_str(id: u32, ptr: usize, len: usize) u32 {
    const v = StrOps.fromParts(ptr, len);
    const r = takeReply(id, .str) orelse {
        abi.roc_drop_str(v);
        return 0;
    };
    var arg = replyArg();
    arg.value = v;
    applyReply(r.f, &arg);
    return 1;
}

/// The argument of a reply: the model, the env, and empty payload fields.
/// Each reply kind sets its own fields (Host.roc).
fn replyArg() ReplyArg {
    const empty = StrOps.fromParts(0, 0);
    return .{ .model = @ptrFromInt(MODEL), .env = envArg(), .status = 0, .headers = HeaderList.empty(), .body = bytesFrom(0, 0), .time = 0, .value = empty };
}

/// Call a reply with its argument (the model and payload), free it, and refresh.
fn applyReply(f: Callable, arg: *anyopaque) void {
    // The argument holds the model without an extra reference: keep one for the gates.
    keepBefore(true);
    const bytes0 = lib.alloc.ROC_BYTES;
    callErased(f, &MODEL, arg);
    STAT_WRITE = lib.alloc.ROC_BYTES - bytes0;
    abi.decrefErasedCallable(f, ROC_HOST);
    refreshAll(.full);
}

/// Drop reply `id` without a call: a timer replaced by a new one with the same key, or canceled.
export fn drop_reply(id: u32) void {
    if (id >= REPLIES.items.len) trap();
    const f = REPLIES.items[id].f;
    if (f == null) trap();
    REPLIES.items[id].f = null;
    FREE_REPLIES.append(gpa, id) catch trap();
    abi.decrefErasedCallable(f, ROC_HOST);
}

/// Replies dropped because their block was removed.
export fn stat_dropped() u32 {
    return STAT_DROPPED;
}

var RENDER_BUF: usize = 0;

/// The static render of the model (`Html.render`), as [len, bytes]. For the render law check.
export fn render_static() usize {
    if (RENDER_BUF != 0) lib.alloc.hostDealloc(RENDER_BUF);
    mem.incref(MODEL);
    const s = abi.roc_render(@ptrFromInt(MODEL));
    const v = slice(&s);
    RENDER_BUF = lib.alloc.allocOrTrap(4 + v.len, 4);
    mem.wr32(RENDER_BUF, @intCast(v.len));
    mem.copyBytes(RENDER_BUF + 4, @intFromPtr(v.ptr), v.len);
    abi.roc_drop_str(s);
    return RENDER_BUF;
}

export fn cmd_ptr() usize {
    return ops.CMDS.ptr;
}
export fn cmd_len() usize {
    return ops.CMDS.len;
}
/// Holes called in the last start or dispatch.
export fn stat_calls() u32 {
    return STAT_CALLS;
}
/// DOM ops in the last start or dispatch.
/// JS calls this after it applied the ops: it also empties the op list, so the
/// refreshes until the next apply (several task writes between two waits) add to it.
export fn stat_ops() u32 {
    ops.reset();
    return STAT_OPS;
}
export fn stat_write() usize {
    return STAT_WRITE;
}
export fn live_blocks() u32 {
    return LIVE;
}

// ---------------------------------------------------------------------------
// Debug check of the conventions the types do not enforce (docs 4.7): keys of
// `focus_keyed`, the lens of a quiet handler, the kept items of a shape
// handler, and unique keys of an `each`. After a quiet refresh or one that
// skipped a keyed scope or a kept item, `verify` calls each
// hole again and compares it with its cell. A difference in a skipped scope
// names the broken promise. Only in the check host, and only when JS turns it
// on (`debug_on`, check mode). It writes no DOM and keeps the stats.
// ---------------------------------------------------------------------------

var DBG_ON: bool = false;
/// The refresh skipped a `focus_keyed` sibling or a kept item of a shape write.
var DBG_SKIP: bool = false;
/// The event of the last handler.
var DBG_EVENT: []const u8 = "";
/// Broken promises of the last update, one line each. JS reads them with `debug_report`.
var REPORT: std.ArrayList(u8) = .empty;
var REPORT_BUF: usize = 0;

/// Why the refresh did not visit a scope. `keyed` keeps the writer and the skipped key, `shape` the kept item key.
const Why = union(enum) { none, quiet, keyed: struct { writer: []const u8, skipped: []const u8 }, shape: []const u8, gate };

fn say(v: []const u8) void {
    REPORT.appendSlice(gpa, v) catch trap();
}

fn sayNum(v: usize) void {
    var buf: [20]u8 = undefined;
    say(numText(&buf, v));
}

/// A quoted value, cut at 40 bytes.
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

/// Duplicate keys of an `each`: reconcile matches items by key.
fn dbgKeys(ks: []const RocStr) void {
    if (!DBG_ON or ks.len < 2) return;
    const view = gpa.alloc([]const u8, ks.len) catch trap();
    defer gpa.free(view);
    for (ks, 0..) |*k, n| view[n] = slice(k);
    const d = (keyed.firstDuplicate(gpa, view) catch trap()) orelse return;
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
        .quiet => {
            say("quiet handler: the ");
            sayQ(DBG_EVENT);
            say(" handler (.quiet(), on_at, on_input_at, on_click_at or on_select) wrote a list that an each shows: ");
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
            say(" handler (.keeps_items(), on_shape or on_click_shape) changed the item ");
            sayQ(k);
            say(" that stays in an each: ");
        },
        .gate => if (GATES) {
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
    if (GATES and why == .gate) say(" (0.0 vs -0.0? use each or focus there; or a lens that breaks the lens laws)");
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
    const why: Why = if (GATES and why0 == .none and blk(i).skipped == EPOCH) .gate else why0;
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
        defer abi.roc_drop_str(s);
        if (!std.mem.eql(u8, cell.text.items, slice(&s))) stale(why, "a hole", cell.text.items, slice(&s));
    }
    for (t.slots, 0..) |*sl, si| verifySlot(i, si, sl, on, why);
}

fn verifySlot(i: u32, si: usize, sl: *const Slot, on: ?u32, why: Why) void {
    const st = &blk(i).slots[si];
    switch (sl.kind) {
        SLOT_EACH, SLOT_EACH_SEL, SLOT_EACH_DEPS => {
            // A quiet refresh did not call the keys and skipped the items off the origin path.
            const qwhy: Why = if (WRITE == .quiet and why == .none) .quiet else why;
            const keys = callKeys(sl.keys);
            defer abi.roc_drop_keys(keys);
            const ks = keys.items();
            var same = ks.len == st.kids.items.len;
            if (same) {
                for (ks, st.kids.items) |*k, kid| same = same and std.mem.eql(u8, slice(k), blk(kid).key.items);
            }
            if (!same) {
                var a: [20]u8 = undefined;
                var b: [20]u8 = undefined;
                stale(qwhy, "the item count of an each", numText(&a, st.kids.items.len), numText(&b, ks.len));
                if (ks.len != st.kids.items.len) return;
            }
            if (sl.kind == SLOT_EACH_SEL or sl.kind == SLOT_EACH_DEPS) {
                const s = callText(sl.text);
                defer abi.roc_drop_str(s);
                const what = if (sl.kind == SLOT_EACH_SEL) "the selected key" else "the shared state of an each_shared";
                if (!std.mem.eql(u8, st.key.items, slice(&s))) stale(why, what, st.key.items, slice(&s));
            }
            const hot: ?[]const u8 = if (nextStep(on)) |s| (if (s.kind == .item) stepKey(s) else null) else null;
            for (blk(i).slots[si].kids.items) |kid| {
                const k = blk(kid).key.items;
                const on_path = if (hot) |h| std.mem.eql(u8, k, h) else false;
                // A shape refresh skipped the kept items off the origin path.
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
            defer abi.roc_drop_str(s);
            const same = std.mem.eql(u8, st.key.items, slice(&s));
            if (!same) stale(why, "the key of a switch", st.key.items, slice(&s));
            if (same and st.kids.items.len > 0) verifyBlock(st.kids.items[0], on, why);
        },
        SLOT_KEYED => {
            const key = slice(sl.key);
            var kwhy = why;
            if (nextStep(on)) |s| {
                if (s.kind == .keyed and !std.mem.eql(u8, stepKey(s), key) and why == .none) kwhy = .{ .keyed = .{ .writer = stepKey(s), .skipped = key } };
            }
            verifyBlock(st.kids.items[0], childOn(on, .keyed, key), kwhy);
        },
        SLOT_GATE => if (GATES) verifyBlock(st.kids.items[0], on, why),
        else => {},
    }
}

// Model capture (docs 6.7). The host holds the one reference to the model,
// so after an update no part of the model may have a reference from outside
// the model, for example from a reply that captured the model, one item of a
// list or a string of an item: then the next write to that part copies it
// (5.1). Both checks are conservative: each word that is the data start of a
// sealed span (hostlib/alloc.zig) counts as a pointer, so an extra count
// hides a capture, it does not make a false one.
//   deep (`dbgDeep`): when a reply or task waits that was not told, walk the
//     spans that the replies reach, then the model graph from the box, and
//     count the references inside the model to each span. A span that a reply
//     reaches and that has more references than the model gives it is held
//     by the reply. The first in walk order (nearest to the box) is told.
//   top: the spans the model box points to. It also finds a holder that is
//     not a reply.
// Constant data (refcount 0, not in a span) is not checked: the first write
// to it copies it one time, also with no capture (docs 8).

/// The handler event that started each reply, by reply id, and whether the capture line of the reply was told.
var REPLY_EVENT: std.ArrayList([]const u8) = .empty;
var REPLY_TOLD: std.ArrayList(bool) = .empty;
/// A capture with no reply that holds it was told.
var TOLD_OTHER: bool = false;

fn dbgReply(id: u32) void {
    while (REPLY_EVENT.items.len <= id) {
        REPLY_EVENT.append(gpa, "") catch trap();
        REPLY_TOLD.append(gpa, false) catch trap();
    }
    REPLY_EVENT.items[id] = DBG_EVENT;
    REPLY_TOLD.items[id] = false;
}

/// The span of `p` when `p` is the data start of a Roc allocation, else 0.
/// The data is 4 to 16 bytes after the span header (16 for a boxed function).
fn heapSpan(p: usize) usize {
    if (p % 4 != 0 or p < 64 or p >= @wasmMemorySize(0) * 65536) return 0;
    inline for (.{ 16, 32 }) |d| {
        const c = (p - d) & ~@as(usize, 15);
        if (lib.alloc.spanIsSealed(c) and p >= c + 20 and p < c + mem.rdUsize(c + 12)) return c;
    }
    return 0;
}

/// The pointer word `w` can hold: a data start, the allocation of a seamless slice (`alloc | 1`), or a tagged pointer.
fn pointerOf(w: usize) usize {
    return w & ~@as(usize, 3);
}

/// The words of span `span` from `from` to its requested end.
fn wordsFrom(span: usize, from: usize) []align(1) const usize {
    const end = span + mem.rdUsize(span + 12);
    return @as([*]align(1) const usize, @ptrFromInt(from))[0 .. (end - from) / 4];
}

/// The words of the allocation of data pointer `p`, from `p` to its requested end.
fn wordsOf(p: usize) []align(1) const usize {
    const span = heapSpan(p);
    return if (span == 0) &.{} else wordsFrom(span, p);
}

const MAX_TOP = 64;
var TOP_PTR: [MAX_TOP]usize = undefined;
var TOP_COUNT: [MAX_TOP]u32 = undefined;
var TOP_N: usize = 0;

fn topIndex(p: usize) ?usize {
    for (TOP_PTR[0..TOP_N], 0..) |q, k| if (q == p) return k;
    return null;
}

/// A map from pointers (not 0) to u32: open addressing with linear probing.
/// No std hash map: its hash needs a 128-bit multiply, which the app link does not have.
const PtrMap = struct {
    keys: []usize = &.{},
    vals: []u32 = &.{},
    n: usize = 0,

    fn slot(set: *const PtrMap, p: usize) usize {
        return ((p >> 2) *% 0x9E37_79B1) & (set.keys.len - 1);
    }

    fn get(set: *const PtrMap, p: usize) ?u32 {
        if (set.keys.len == 0) return null;
        var at = set.slot(p);
        while (set.keys[at] != 0) : (at = (at + 1) & (set.keys.len - 1)) {
            if (set.keys[at] == p) return set.vals[at];
        }
        return null;
    }

    /// Add `p` (not 0) with value `v`. True when it was there already: then the value stays.
    fn put(set: *PtrMap, p: usize, v: u32) bool {
        if (set.n * 2 >= set.keys.len) set.grow();
        var at = set.slot(p);
        while (set.keys[at] != 0) : (at = (at + 1) & (set.keys.len - 1)) {
            if (set.keys[at] == p) return true;
        }
        set.keys[at] = p;
        set.vals[at] = v;
        set.n += 1;
        return false;
    }

    fn grow(set: *PtrMap) void {
        const old = set.*;
        const len = @max(64, old.keys.len * 2);
        set.* = .{ .keys = gpa.alloc(usize, len) catch trap(), .vals = gpa.alloc(u32, len) catch trap() };
        @memset(set.keys, 0);
        for (old.keys, old.vals) |p, v| if (p != 0) {
            _ = set.put(p, v);
        };
        gpa.free(old.keys);
        gpa.free(old.vals);
    }

    fn deinit(set: *PtrMap) void {
        gpa.free(set.keys);
        gpa.free(set.vals);
    }
};

/// Count the references to the top pointers in the blocks the model reaches.
fn countInside(seen: *PtrMap, p: usize, budget: *u32) void {
    for (wordsOf(p)) |w| {
        const c = pointerOf(w);
        if (heapSpan(c) == 0) continue;
        if (topIndex(c)) |k| TOP_COUNT[k] += 1;
        if (budget.* == 0) return;
        budget.* -= 1;
        if (!seen.put(c, 0)) countInside(seen, c, budget);
    }
}

fn refcount(p: usize) isize {
    return @bitCast(mem.rdUsize(p - 4));
}

fn dbgCapture() void {
    // A running `Io` task can hold model parts on its saved stack (a `read!` before a wait).
    if (REPORT.items.len > 0 or heapSpan(MODEL) == 0 or IO_TASKS > 0) return;
    if (dbgDeep()) return;
    TOP_N = 0;
    for (wordsOf(MODEL)) |w| {
        const c = pointerOf(w);
        if (heapSpan(c) == 0) continue;
        if (topIndex(c)) |k| {
            TOP_COUNT[k] += 1;
        } else if (TOP_N < MAX_TOP) {
            TOP_PTR[TOP_N] = c;
            TOP_COUNT[TOP_N] = 1;
            TOP_N += 1;
        }
    }
    // Most models have no shared block: then there is no need for the deep count.
    const suspect = for (TOP_PTR[0..TOP_N], TOP_COUNT[0..TOP_N]) |p, n| {
        const rc = refcount(p);
        if (rc > n and rc < 1 << 16) break true;
    } else false;
    if (!suspect) return;
    var seen = PtrMap{};
    defer seen.deinit();
    var budget: u32 = 1 << 20;
    for (TOP_PTR[0..TOP_N]) |p| {
        if (!seen.put(p, 0)) countInside(&seen, p, &budget);
    }
    for (TOP_PTR[0..TOP_N], TOP_COUNT[0..TOP_N]) |p, n| {
        const rc = refcount(p);
        if (rc > n and rc < 1 << 16) {
            tellCapture(p, @intCast(rc), n);
            return;
        }
    }
}

/// A span of the model graph: its data start (the lowest pointer to it), the
/// part that points to it first and the byte offset of that pointer, its
/// depth (1: the model box points to it), and the references from the model.
const Part = struct { span: usize, data: usize, parent: u32, off: u32, depth: u32, refs: u32 };

/// Words the deep check reads at most. More: no check (an incomplete count could make a false line).
const DEEP_BUDGET: u32 = 1 << 23;

/// The deep check. True when it told a capture.
fn dbgDeep() bool {
    var budget: u32 = DEEP_BUDGET;
    // Each span that a waiting reply reaches, with the reply id.
    var held = PtrMap{};
    defer held.deinit();
    var stack: std.ArrayList(usize) = .empty;
    defer stack.deinit(gpa);
    for (REPLIES.items, 0..) |r, id| {
        if (r.f == null or REPLY_TOLD.items[id]) continue;
        const s = heapSpan(@intFromPtr(r.f.?));
        if (s == 0 or held.put(s, @intCast(id))) continue;
        stack.append(gpa, s) catch trap();
        while (stack.pop()) |at| {
            for (wordsFrom(at, at + 16)) |w| {
                if (budget == 0) return false;
                budget -= 1;
                const c = heapSpan(pointerOf(w));
                if (c != 0 and !held.put(c, @intCast(id))) stack.append(gpa, c) catch trap();
            }
        }
    }
    if (held.n == 0) return false;
    // The model graph in walk order (breadth first), with the references inside the model.
    const root = heapSpan(MODEL);
    var parts: std.ArrayList(Part) = .empty;
    defer parts.deinit(gpa);
    var index = PtrMap{};
    defer index.deinit();
    parts.append(gpa, .{ .span = root, .data = MODEL, .parent = 0, .off = 0, .depth = 0, .refs = 0 }) catch trap();
    var q: usize = 0;
    while (q < parts.items.len) : (q += 1) {
        const at = parts.items[q];
        for (wordsFrom(at.span, at.data), 0..) |w, k| {
            if (budget == 0) return false;
            budget -= 1;
            const p = pointerOf(w);
            const s = heapSpan(p);
            if (s == 0 or s == root) continue;
            if (index.get(s)) |n| {
                const part = &parts.items[n];
                part.refs += 1;
                // A seamless slice points into the data; the allocation pointer of the slice is the data start.
                if (n > q and p < part.data) part.data = p;
            } else {
                _ = index.put(s, @intCast(parts.items.len));
                parts.append(gpa, .{ .span = s, .data = p, .parent = @intCast(q), .off = @intCast(k * 4), .depth = at.depth + 1, .refs = 1 }) catch trap();
            }
        }
    }
    for (parts.items[1..]) |part| {
        const id = held.get(part.span) orelse continue;
        const rc = refcount(part.data);
        if (rc <= part.refs or rc >= 1 << 16) continue;
        REPLY_TOLD.items[id] = true;
        if (!begin()) return true;
        say("model capture: ");
        sayReply(id);
        say(" holds a part of the model at depth ");
        sayNum(part.depth);
        say(" (path");
        sayPath(parts.items, part);
        say("; refcount ");
        sayNum(@intCast(rc));
        say(", ");
        sayNum(part.refs);
        say(" in the model)");
        sayCopies();
        return true;
    }
    return false;
}

/// The byte offsets of the pointers from the model box to `part`, as " +8 > +0".
fn sayPath(parts: []const Part, part: Part) void {
    var offs: [8]u32 = undefined;
    var n: usize = 0;
    var at = part;
    while (at.depth > 0 and n < offs.len) : (at = parts[at.parent]) {
        offs[n] = at.off;
        n += 1;
    }
    if (at.depth > 0) say(" ... >");
    while (n > 0) {
        n -= 1;
        say(" +");
        sayNum(offs[n]);
        if (n > 0) say(" >");
    }
}

/// "a reply (kind) of the "event" handler".
fn sayReply(id: usize) void {
    const kind = REPLIES.items[id].kind;
    say("a reply (");
    say(if (kind == .task_fn or kind == .task) "task" else @tagName(kind));
    say(") of the ");
    sayQ(REPLY_EVENT.items[id]);
    say(" handler");
}

fn sayCopies() void {
    say(", so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs\n");
}

/// True when the blocks that `p` reaches hold `target`. Few levels: a reply wraps the closure of the app.
fn holds(p: usize, target: usize, depth: u32, budget: *u32) bool {
    for (wordsOf(p)) |w| {
        const c = pointerOf(w);
        if (c == target) return true;
        if (c == p or depth == 0 or budget.* == 0 or heapSpan(c) == 0) continue;
        budget.* -= 1;
        if (holds(c, target, depth - 1, budget)) return true;
    }
    return false;
}

fn tellCapture(p: usize, rc: usize, n: u32) void {
    var budget: u32 = 100_000;
    const holder: ?usize = for (REPLIES.items, 0..) |r, id| {
        if (r.f != null and holds(@intFromPtr(r.f.?), p, 6, &budget)) break id;
    } else null;
    if (holder) |id| {
        if (REPLY_TOLD.items[id]) return;
        REPLY_TOLD.items[id] = true;
    } else {
        if (TOLD_OTHER) return;
        TOLD_OTHER = true;
    }
    if (!begin()) return;
    say("model capture: ");
    if (holder) |id| {
        sayReply(id);
        say(" holds a part of the model");
    } else say("something outside the model holds a part of the model");
    say(" (refcount ");
    sayNum(rc);
    say(", ");
    sayNum(n);
    say(" in the model)");
    sayCopies();
}

fn numText(buf: *[20]u8, v: usize) []const u8 {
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

// Exported only by the check host: the release platform does not list them.
comptime {
    if (DEBUG) {
        @export(&debugOn, .{ .name = "debug_on" });
        @export(&debugReport, .{ .name = "debug_report" });
        @export(&heapLive, .{ .name = "heap_live" });
    }
}

/// Bytes of the heap in use, for the leak checks of the tests.
fn heapLive() callconv(.c) usize {
    return lib.alloc.LIVE_BYTES;
}

/// Turn the debug check on (JS check mode).
fn debugOn() callconv(.c) void {
    DBG_ON = true;
}

/// Broken promises since the last call, as [len, bytes], then cleared. Len 0 when none.
fn debugReport() callconv(.c) usize {
    if (REPORT_BUF != 0) lib.alloc.hostDealloc(REPORT_BUF);
    REPORT_BUF = lib.alloc.allocOrTrap(4 + REPORT.items.len, 4);
    mem.wr32(REPORT_BUF, @intCast(REPORT.items.len));
    mem.copyBytes(REPORT_BUF + 4, @intFromPtr(REPORT.items.ptr), REPORT.items.len);
    REPORT.clearRetainingCapacity();
    return REPORT_BUF;
}
