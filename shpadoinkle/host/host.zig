//! Block host for the Shpadoinkle platform (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 6 and 8.2).
//! The view is lowered to ops (shpadoinkle/platform/Template.roc) and compiled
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
// The one argument of a boxed hole, handler or subscription (Template.Call), and of each reply kind.
const CallArg = abi.__AnonStruct_68bb6c7b15edbf44;
const HttpArg = abi.__AnonStruct_30f86cbb45ad5520;
const TimeArg = abi.__AnonStruct_8f87c61a609553e2;
const BytesArg = abi.__AnonStruct_9fbc6a14bf073684;
const StrArg = abi.__AnonStruct_fe0bb8cd103fe83f;
// Experimental direct-style task (docs 11.8): the reply argument, and the response of a wait.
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
    _ = mem.fieldOff(CallArg, "model", abi.RocBox);
    _ = mem.fieldOff(CallArg, "env", EnvList);
    _ = mem.fieldOff(CallArg, "ev", RocStr);
    _ = mem.fieldOff(CallArg, "block", u32);
    _ = mem.fieldOff(HttpArg, "status", u16);
    _ = mem.fieldOff(HttpArg, "headers", RocStr);
    _ = mem.fieldOff(HttpArg, "body", abi.RocListWith(u8, false));
    _ = mem.fieldOff(TimeArg, "time", i64);
    _ = mem.fieldOff(BytesArg, "bytes", abi.RocListWith(u8, false));
    _ = mem.fieldOff(StrArg, "value", RocStr);
    _ = mem.fieldOff(AwaitRet, "status", u16);
    _ = mem.fieldOff(AwaitRet, "body", abi.RocListWith(u8, false));
    for (.{ HttpArg, TimeArg, BytesArg, StrArg, TaskArg }) |T| {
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

const NONE: u32 = 0xFFFF_FFFF;

inline fn slice(s: *const RocStr) []const u8 {
    const sp = mem.strAt(@intFromPtr(s));
    return @as([*]const u8, @ptrFromInt(sp.p))[0..sp.l];
}

fn strOf(s: *const RocStr) []const u8 {
    return slice(s);
}
const Compiler = compile.Compiler(Op, RocStr, Callable, strOf);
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
    const p = try gpa.create(Tmpl);
    p.* = t;
    try TMPLS.append(gpa, .{ .t = p });
    return @intCast(TMPLS.items.len - 1);
}

/// Compile lowered ops. Returns the index of the root template.
fn addTemplates(t: RocTemplate) u32 {
    const items = t.ops.items();
    if (items.len == 0) trap();
    return Compiler.compile(gpa, items, &TMPLS, addTemplate) catch trap();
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
    /// The current key of a switch, or the selected key of an each with a selection.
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
        SLOT_EACH, SLOT_EACH_SEL => {
            const keys = callKeys(sl.keys);
            if (DEBUG) dbgKeys(keys.items());
            const ct = childTemplate(i, sl);
            for (keys.items(), 0..) |*k, n| appendKid(i, si, mountBlock(ct, i, .item, slice(k), @intCast(n), anchor));
            abi.roc_drop_keys(keys);
            _ = selChanged(i, si, sl);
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
    for (0..t.holes.len) |hi| runHole(i, hi, false);
    for (0..t.slots.len) |si| refreshSlot(i, @intCast(si), on);
}

fn refreshSlot(i: u32, si: u32, on: ?u32) void {
    const ti = blk(i).tmpl;
    const sl = &tmpl(ti).slots[si];
    switch (sl.kind) {
        SLOT_EACH, SLOT_EACH_SEL => reconcile(i, si, sl, on),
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
        else => {},
    }
}

/// A write that changes no list an `each` shows (a handler made with `at` or
/// `on_select`). The refresh skips the keys holes and the items off the origin path.
var QUIET: bool = false;

// The old selected key, while `selChanged` reports a change.
var SEL_OLD: std.ArrayList(u8) = .empty;

/// Call the selected key hole of an each with a selection, and keep the new key.
/// True when the key changed: then SEL_OLD has the old key.
fn selChanged(i: u32, si: u32, sl: *const Slot) bool {
    if (sl.kind != SLOT_EACH_SEL) return false;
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
/// new selected items refresh, and the keys hole is not called.
fn reconcile(i: u32, si: u32, sl: *const Slot, on: ?u32) void {
    const fan = selChanged(i, si, sl);
    // A nested `each_sel` sets SEL_OLD again, so keep the old key of this one.
    const sel_old: []u8 = if (fan) gpa.dupe(u8, SEL_OLD.items) catch trap() else &.{};
    defer if (fan) gpa.free(sel_old);
    // Only the item that holds the write can have changed. Other items read only their own item.
    const hot: ?[]const u8 = if (nextStep(on)) |s| (if (s.kind == .item) stepKey(s) else null) else null;
    if (QUIET) {
        if (!fan and hot == null) return;
        for (blk(i).slots[si].kids.items) |id| {
            const k = blk(id).key.items;
            if (inFan(fan, sel_old, i, si, k)) {
                refreshBlock(id, null);
            } else if (hot) |h| {
                if (std.mem.eql(u8, k, h)) refreshBlock(id, on.? + 1);
            }
        }
        return;
    }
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
        if (inFan(fan, sel_old, i, si, new_keys[n])) {
            refreshBlock(id, null);
        } else if (hot) |h| {
            if (std.mem.eql(u8, new_keys[n], h)) refreshBlock(id, on.? + 1);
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
    const bytes0 = lib.alloc.ROC_BYTES;
    // The handlers of one event run in order. Each call consumes its argument.
    // The model goes without an extra reference, so it is written in place.
    for (acts, 0..) |act, k| {
        if (k + 1 < acts.len) ev.incref(1);
        var arg = CallArg{ .model = @ptrFromInt(MODEL), .env = envArg(), .ev = ev, .block = scope };
        callErased(act, &MODEL, &arg);
    }
    STAT_WRITE = lib.alloc.ROC_BYTES - bytes0;
    refreshAll(mode & compile.MODE_QUIET != 0);
    return 1;
}

// ---------------------------------------------------------------------------
// Effects (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 7). Each hosted function of
// shpadoinkle/platform/Host.roc writes one entry to the effect queue. JS runs
// it and, for an effect with a reply, calls the `reply_*` export of its payload
// type. The reply carries the handle of the block that started it, so it is
// dropped when that block is gone.
// Entry: code, then fields. A string or bytes field is inline (length, words).
//   HTTP 1: id, method, url, n headers, (name, value)*, timeout lo, hi, body
//   HTTP_FILE 2: id, method, url, n headers, (name, value)*, file id
//   TIMER 3: id, key, ms lo, hi | CANCEL 4: key
//   DIGEST 5: id, algorithm, bytes | DIGEST_FILE 6: id, algorithm, file id
//   URL 7: id | LOG 8, NAVIGATE 9, PUSH_URL 10, REPLACE_URL 11: text
//   PORT 12: name, value | SHOW_MODAL 13, CLOSE_MODAL 14: selector
//   TASK 15: id (experimental, a direct-style task)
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

/// The payload type of a reply. Each one has its own argument record.
/// `task_fn`: a direct-style task that did not run yet; `task`: the reply it gave.
const ReplyKind = enum(u8) { http, time, bytes, str, task_fn, task };
const Reply = struct { block: u32, f: Callable, kind: ReplyKind };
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

/// Keep a reply and push the head of its entry: code, reply id.
fn eReply(code: u32, block: u32, f: Callable, kind: ReplyKind) void {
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
}

export fn roc_http(block: u32, method: RocStr, url: RocStr, headers: HeaderList, body: abi.RocListWith(u8, false), timeout: u64, f: Callable) callconv(.c) void {
    eReply(E_HTTP, block, f, .http);
    eStr(method);
    eStr(url);
    eHeaders(headers);
    eU64(timeout);
    eBytes(body.items());
    body.decref(ROC_HOST);
}

export fn roc_http_file(block: u32, method: RocStr, url: RocStr, headers: HeaderList, file: u32, f: Callable) callconv(.c) void {
    eReply(E_HTTP_FILE, block, f, .http);
    eStr(method);
    eStr(url);
    eHeaders(headers);
    epush(file);
}

export fn roc_timer(block: u32, key: RocStr, ms: u64, f: Callable) callconv(.c) void {
    eReply(E_TIMER, block, f, .time);
    eStr(key);
    eU64(ms);
}

export fn roc_cancel(key: RocStr) callconv(.c) void {
    epush(E_CANCEL);
    eStr(key);
}

export fn roc_digest(block: u32, algorithm: RocStr, bytes: abi.RocListWith(u8, false), f: Callable) callconv(.c) void {
    eReply(E_DIGEST, block, f, .bytes);
    eStr(algorithm);
    eBytes(bytes.items());
    bytes.decref(ROC_HOST);
}

export fn roc_digest_file(block: u32, algorithm: RocStr, file: u32, f: Callable) callconv(.c) void {
    eReply(E_DIGEST_FILE, block, f, .bytes);
    eStr(algorithm);
    epush(file);
}

export fn roc_url(block: u32, f: Callable) callconv(.c) void {
    eReply(E_URL, block, f, .str);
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
// Experimental: direct-style tasks with JSPI (docs 9 and 11.8). `roc_task`
// keeps a task like a reply. JS calls `run_task` through
// `WebAssembly.promising`. A wait (`roc_await_http`) calls the JS import
// `js_await_http`, a `WebAssembly.Suspending` function, so the wasm stack
// stops until the response is here. The task does not hold the model, so
// other events run meanwhile. Then JS calls `finish_task`, which applies the
// reply of the task to the model of that time. JS runs one task at a time:
// the frames of a waiting task stay on the shadow stack in linear memory.
// ---------------------------------------------------------------------------

export fn roc_task(block: u32, f: Callable) callconv(.c) void {
    eReply(E_TASK, block, f, .task_fn);
}

/// method, url, body, the address of [body ptr, body len] that JS fills. Returns the status.
extern "env" fn js_await_http(mp: usize, ml: usize, up: usize, ul: usize, bp: usize, bl: usize, out: usize) u32;

export fn roc_await_http(method: RocStr, url: RocStr, body: abi.RocListWith(u8, false)) callconv(.c) AwaitRet {
    const m = slice(&method);
    const u = slice(&url);
    const b = body.items();
    var out: [2]u32 = .{ 0, 0 };
    const status = js_await_http(@intFromPtr(m.ptr), m.len, @intFromPtr(u.ptr), u.len, @intFromPtr(b.ptr), b.len, @intFromPtr(&out));
    method.decref(ROC_HOST);
    url.decref(ROC_HOST);
    body.decref(ROC_HOST);
    return .{ .status = @truncate(status), .body = bytesFrom(out[0], out[1]) };
}

/// Milliseconds. JS resolves it with a timer.
extern "env" fn js_await_sleep(ms: f64) void;

export fn roc_await_sleep(ms: u64) callconv(.c) void {
    js_await_sleep(@floatFromInt(ms));
}

/// Run task `id`. Its reply stays under the same id for `finish_task`.
/// Returns 0 when the block of the task is gone: then the task is dropped.
export fn run_task(id: u32) u32 {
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
    // Other calls can run while the task waits. Read REPLIES again after it.
    callErased(r.f, @ptrCast(&reply), &arg);
    abi.decrefErasedCallable(r.f, ROC_HOST);
    REPLIES.items[id] = .{ .block = r.block, .f = reply, .kind = .task };
    return 1;
}

/// Apply the reply of task `id`, as `reply_*` does. Returns 1 when there are ops to apply.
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
fn writeFrom(i: u32) void {
    ENV.clearRetainingCapacity();
    var at = i;
    while (at != NONE) : (at = blk(at).parent) {
        if (blk(at).kind == .item) ENV.append(gpa, blk(at).index) catch trap();
    }
    std.mem.reverse(u64, ENV.items);
    ENV_OK = false;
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

/// Refresh from the root after a write (rule 6.6). `quiet`: the write changed no list.
fn refreshAll(quiet: bool) void {
    ENV.clearRetainingCapacity();
    ENV_OK = false;
    ops.reset();
    EPOCH += 1;
    STAT_CALLS = 0;
    QUIET = quiet;
    defer QUIET = false;
    if (DEBUG) DBG_SKIP = false;
    refreshBlock(0, 0);
    STAT_OPS = ops.count();
    if (DEBUG and DBG_ON and (quiet or DBG_SKIP)) verify();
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

/// An HTTP response: status, headers as "name\tvalue" lines, body. Returns 1 when there are ops to apply.
export fn reply_http(id: u32, status: u32, hp: usize, hl: usize, bp: usize, bl: usize) u32 {
    const headers = StrOps.fromParts(hp, hl);
    const body = bytesFrom(bp, bl);
    const r = takeReply(id, .http) orelse {
        abi.roc_drop_str(headers);
        body.decref(ROC_HOST);
        return 0;
    };
    var arg = HttpArg{ .model = @ptrFromInt(MODEL), .env = envArg(), .status = @truncate(status), .headers = headers, .body = body };
    applyReply(r.f, &arg);
    return 1;
}

/// A timer: the time in ms since the Unix epoch.
export fn reply_time(id: u32, now: f64) u32 {
    const r = takeReply(id, .time) orelse return 0;
    var arg = TimeArg{ .model = @ptrFromInt(MODEL), .env = envArg(), .time = @intFromFloat(now) };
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
    var arg = BytesArg{ .model = @ptrFromInt(MODEL), .env = envArg(), .bytes = bytes };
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
    var arg = StrArg{ .model = @ptrFromInt(MODEL), .env = envArg(), .value = v };
    applyReply(r.f, &arg);
    return 1;
}

/// Call a reply with its argument (the model and payload), free it, and refresh.
fn applyReply(f: Callable, arg: *anyopaque) void {
    const bytes0 = lib.alloc.ROC_BYTES;
    callErased(f, &MODEL, arg);
    STAT_WRITE = lib.alloc.ROC_BYTES - bytes0;
    abi.decrefErasedCallable(f, ROC_HOST);
    refreshAll(false);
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
export fn stat_ops() u32 {
    return STAT_OPS;
}
export fn stat_write() usize {
    return STAT_WRITE;
}
export fn live_blocks() u32 {
    return LIVE;
}

// ---------------------------------------------------------------------------
// Debug check of the conventions the types do not enforce (docs 6.7): keys of
// `focus_keyed`, the lens of a quiet handler, and unique keys of an `each`.
// After a quiet refresh or one that skipped a keyed scope, `verify` calls each
// hole again and compares it with its cell. A difference in a skipped scope
// names the broken promise. Only in the check host, and only when JS turns it
// on (`debug_on`, check mode). It writes no DOM and keeps the stats.
// ---------------------------------------------------------------------------

var DBG_ON: bool = false;
/// The refresh skipped a `focus_keyed` sibling.
var DBG_SKIP: bool = false;
/// The event of the last handler.
var DBG_EVENT: []const u8 = "";
/// Broken promises of the last update, one line each. JS reads them with `debug_report`.
var REPORT: std.ArrayList(u8) = .empty;
var REPORT_BUF: usize = 0;

/// Why the refresh did not visit a scope. `keyed` keeps the writer and the skipped key.
const Why = union(enum) { none, quiet, keyed: struct { writer: []const u8, skipped: []const u8 } };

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
            say(" handler (on_at, on_input_at, on_click_at or on_select) wrote a list that an each shows: ");
        },
        .keyed => |k| {
            say("focus_keyed: a write in scope ");
            sayQ(k.writer);
            say(" skipped scope ");
            sayQ(k.skipped);
            say(", but it changed. The keys must name disjoint lenses: ");
        },
        .none => say("host: a refreshed scope is stale: "),
    }
    say(what);
    say(" changed from ");
    sayQ(old);
    say(" to ");
    sayQ(new);
    say("\n");
}

fn verify() void {
    const calls = STAT_CALLS;
    defer STAT_CALLS = calls;
    ENV.clearRetainingCapacity();
    ENV_OK = false;
    verifyBlock(0, 0, .none);
}

fn verifyBlock(i: u32, on: ?u32, why: Why) void {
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
        SLOT_EACH, SLOT_EACH_SEL => {
            // A quiet refresh did not call the keys and skipped the items off the origin path.
            const qwhy: Why = if (QUIET and why == .none) .quiet else why;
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
            if (sl.kind == SLOT_EACH_SEL) {
                const s = callText(sl.text);
                defer abi.roc_drop_str(s);
                if (!std.mem.eql(u8, st.key.items, slice(&s))) stale(why, "the selected key", st.key.items, slice(&s));
            }
            const hot: ?[]const u8 = if (nextStep(on)) |s| (if (s.kind == .item) stepKey(s) else null) else null;
            for (blk(i).slots[si].kids.items) |kid| {
                const k = blk(kid).key.items;
                const on_path = if (hot) |h| std.mem.eql(u8, k, h) else false;
                verifyBlock(kid, if (on_path) on.? + 1 else null, if (on_path) why else qwhy);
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
        else => {},
    }
}

// Model capture (docs 6.7, 11.9). The host holds the one reference to the
// model, so after an update each heap block the model box points to must
// have no more references than the model has to it. One more reference means
// that something else holds that part of the model, for example a reply that
// captured the model in its closure: then the next write to that part copies
// it (5.1). The check reads the refcount word before the data of each pointer
// in the model box. It counts the references in the model with a scan of
// each block the model reaches, so sharing inside the model is not a capture.
// The scan treats each word as a pointer when it is the data start of a
// sealed span (hostlib/alloc.zig), so it is conservative: an extra count
// hides a capture, it does not make a false one.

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

/// The pointers word `w` can be: itself, and the allocation of a seamless slice (high bit set).
fn candidates(w: usize) [2]usize {
    return .{ w, if (w & 0x8000_0000 != 0) (w & 0x7FFF_FFFF) << 1 else 0 };
}

/// The words of the allocation of data pointer `p`, from `p` to its requested end.
fn wordsOf(p: usize) []align(1) const usize {
    const span = heapSpan(p);
    if (span == 0) return &.{};
    const end = span + mem.rdUsize(span + 12);
    return @as([*]align(1) const usize, @ptrFromInt(p))[0 .. (end - p) / 4];
}

const MAX_TOP = 64;
var TOP_PTR: [MAX_TOP]usize = undefined;
var TOP_COUNT: [MAX_TOP]u32 = undefined;
var TOP_N: usize = 0;

fn topIndex(p: usize) ?usize {
    for (TOP_PTR[0..TOP_N], 0..) |q, k| if (q == p) return k;
    return null;
}

/// A set of pointers: open addressing with linear probing. No std hash map:
/// its hash needs a 128-bit multiply, which the app link does not have.
const PtrSet = struct {
    slots: []usize = &.{},
    n: usize = 0,

    /// Add `p` (not 0). True when it was there already.
    fn put(set: *PtrSet, p: usize) bool {
        if (set.n * 2 >= set.slots.len) set.grow();
        const mask = set.slots.len - 1;
        var at = ((p >> 2) *% 0x9E37_79B1) & mask;
        while (set.slots[at] != 0) : (at = (at + 1) & mask) {
            if (set.slots[at] == p) return true;
        }
        set.slots[at] = p;
        set.n += 1;
        return false;
    }

    fn grow(set: *PtrSet) void {
        const old = set.slots;
        set.slots = gpa.alloc(usize, @max(64, old.len * 2)) catch trap();
        @memset(set.slots, 0);
        set.n = 0;
        for (old) |p| if (p != 0) {
            _ = set.put(p);
        };
        gpa.free(old);
    }

    fn deinit(set: *PtrSet) void {
        gpa.free(set.slots);
    }
};

/// Count the references to the top pointers in the blocks the model reaches.
fn countInside(seen: *PtrSet, p: usize, budget: *u32) void {
    for (wordsOf(p)) |w| {
        for (candidates(w)) |c| {
            if (c == 0 or heapSpan(c) == 0) continue;
            if (topIndex(c)) |k| TOP_COUNT[k] += 1;
            if (budget.* == 0) return;
            budget.* -= 1;
            if (!seen.put(c)) countInside(seen, c, budget);
        }
    }
}

fn refcount(p: usize) isize {
    return @bitCast(mem.rdUsize(p - 4));
}

fn dbgCapture() void {
    if (REPORT.items.len > 0 or heapSpan(MODEL) == 0) return;
    TOP_N = 0;
    for (wordsOf(MODEL)) |w| {
        for (candidates(w)) |c| {
            if (c == 0 or heapSpan(c) == 0) continue;
            if (topIndex(c)) |k| {
                TOP_COUNT[k] += 1;
            } else if (TOP_N < MAX_TOP) {
                TOP_PTR[TOP_N] = c;
                TOP_COUNT[TOP_N] = 1;
                TOP_N += 1;
            }
        }
    }
    // Most models have no shared block: then there is no need for the deep count.
    const suspect = for (TOP_PTR[0..TOP_N], TOP_COUNT[0..TOP_N]) |p, n| {
        const rc = refcount(p);
        if (rc > n and rc < 1 << 16) break true;
    } else false;
    if (!suspect) return;
    var seen = PtrSet{};
    defer seen.deinit();
    var budget: u32 = 1 << 20;
    for (TOP_PTR[0..TOP_N]) |p| {
        if (!seen.put(p)) countInside(&seen, p, &budget);
    }
    for (TOP_PTR[0..TOP_N], TOP_COUNT[0..TOP_N]) |p, n| {
        const rc = refcount(p);
        if (rc > n and rc < 1 << 16) {
            tellCapture(p, @intCast(rc), n);
            return;
        }
    }
}

/// True when the blocks that `p` reaches hold `target`. Few levels: a reply wraps the closure of the app.
fn holds(p: usize, target: usize, depth: u32, budget: *u32) bool {
    for (wordsOf(p)) |w| {
        for (candidates(w)) |c| {
            if (c == target) return true;
            if (c == 0 or c == p or depth == 0 or budget.* == 0 or heapSpan(c) == 0) continue;
            budget.* -= 1;
            if (holds(c, target, depth - 1, budget)) return true;
        }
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
    var a: [20]u8 = undefined;
    var b: [20]u8 = undefined;
    say("model capture: ");
    if (holder) |id| {
        const kind = REPLIES.items[id].kind;
        say("a reply (");
        say(if (kind == .task_fn or kind == .task) "task" else @tagName(kind));
        say(") of the ");
        sayQ(REPLY_EVENT.items[id]);
        say(" handler holds a part of the model");
    } else say("something outside the model holds a part of the model");
    say(" (refcount ");
    say(numText(&a, rc));
    say(", ");
    say(numText(&b, n));
    say(" in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs\n");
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
