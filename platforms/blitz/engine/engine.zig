//! The native adapter of the shared engine for the Blitz platform
//! (docs/gpu/blitz-design.md 2): `hostlib/engine` (module `boink_engine`, the engine the
//! web host uses too) instantiated for 64-bit native code with `.html` output, built
//! as the static library `libboink_engine.a` that the Rust host links (`host/build.rs`).
//!
//! Split (2.2): the engine calls Roc itself (holes, handlers, branches, gates, task
//! write boxes) through the ZigGlue types in `roc_platform_abi.zig`; the Rust host owns
//! the Roc runtime symbols (`roc_alloc` & co.), every hosted function and the
//! `RocHost` context, whose function pointers it hands over in `boink_engine_init`.
//!
//! Output (2.4): an op buffer (`ops.zig`), never a call into Rust per op. The host reads
//! it after an engine call returned (`boink_engine_ops`, `boink_engine_arena`) and clears it.
//! Calls into Rust: `boink_host_fatal` (OOM, engine failures, Zig panics),
//! `boink_host_on_free` (a block is about to be freed, or freezes as it leaves),
//! `boink_host_log` (reports), `boink_host_delay_timer` (the timer of a delayed await, RT14),
//! `boink_host_roc_allocs` (Roc's allocation counters, for the allocation gate) and
//! `boink_host_kept_model` (dev mode level 3: the kept model in place of `init!`'s).
//!
//! Mutating entries are for the main stack only and are not reentrant: `IN_ENGINE`
//! turns a reentrant call into `boink_host_fatal` (2.5). `boink_engine_write_compute` is
//! the one entry that runs on a task's fiber; it touches no engine state but the model.
const std = @import("std");
const abi = @import("roc_platform_abi.zig");
const shared = @import("boink_engine");
const ops = @import("ops.zig");
const compile = shared.compile;
/// Build options (`host/build.rs` writes the module): `sets`, `gates`, `dev`.
const options = @import("engine_options");
/// The public-suffix lookup of the host's cookie jar (hostlib/psl.zig, F12): this object is the
/// one Zig object the Rust host links, so the C function `boink_psl_suffix_len` lives here.
const psl = @import("psl");
comptime {
    _ = &psl.boink_psl_suffix_len;
}

const RocStr = abi.RocStr;
const Callable = abi.RocErasedCallable;
const EnvList = abi.RocListWith(u64, false);
const RocTemplate = abi.Template;
const Op = std.meta.Child(std.meta.Child(@FieldType(@FieldType(abi.Template, "ops"), "elements_ptr")));
// The one argument of a boxed hole, handler or subscription (Template.Call).
const CallArg = abi.__AnonStruct_67bc5834d04a4014;
// The argument of a gate (Template.Pair).
const PairArg = abi.__AnonStruct_e035cbf1eb8ca6c7;
// The argument of a task's write box (`{ model, env } -> model`).
const WriteArg = abi.__AnonStruct_64f74e7884c6c089;
comptime {
    if (@typeInfo(@TypeOf(abi.roc_view)).@"fn".return_type.? != RocTemplate) @compileError("roc_view does not give a Template");
    if (@FieldType(RocTemplate, "ops") != abi.RocList(Op)) @compileError("Template.ops is not a list of ops");
    for (.{ "a", "b" }) |f| if (@FieldType(Op, f) != RocStr) @compileError("op field " ++ f);
    if (@FieldType(RocTemplate, "gates") != abi.RocList(Callable)) @compileError("Template.gates is not a list of boxed functions");
    for (.{ "text", "keys", "act", "branch" }) |f| if (@FieldType(Op, f) != Callable) @compileError("op field " ++ f);
    if (@FieldType(PairArg, "old") != abi.RocBox or @FieldType(PairArg, "new") != abi.RocBox or
        @FieldType(PairArg, "env") != EnvList or @FieldType(PairArg, "map") != EnvList) @compileError("Template.Pair layout");
    if (@FieldType(Op, "code") != u8 or @FieldType(Op, "n") != u32) @compileError("op code or n");
    if (@FieldType(CallArg, "model") != abi.RocBox or @FieldType(CallArg, "env") != EnvList or
        @FieldType(CallArg, "ev") != RocStr or @FieldType(CallArg, "block") != u64) @compileError("Template.Call layout");
    if (@FieldType(WriteArg, "env") != EnvList or @FieldType(WriteArg, "model") != abi.RocBox) @compileError("write arg layout");
    if (@sizeOf(abi.RocHost) != 7 * @sizeOf(usize)) @compileError("RocHost layout");
}

const NONE = compile.NONE;
const HOLE_TEXT = compile.HOLE_TEXT;
const HOLE_ATTR = compile.HOLE_ATTR;
const HOLE_PROP = compile.HOLE_PROP;
const gpa = counting;

// ---------------------------------------------------------------------------
// The engine's heap: glibc's malloc (`c_allocator`), counted (E8's test: the engine's
// bytes stay flat over thousands of switch keys; `boink_engine_stats`)
// ---------------------------------------------------------------------------

/// Bytes the engine holds (its templates, blocks, switch entries, op buffer).
var HEAP_LIVE: usize = 0;
const counting: std.mem.Allocator = .{ .ptr = undefined, .vtable = &.{
    .alloc = cAlloc,
    .resize = cResize,
    .remap = cRemap,
    .free = cFree,
} };
const C = std.heap.c_allocator;
fn cAlloc(_: *anyopaque, len: usize, a: std.mem.Alignment, ra: usize) ?[*]u8 {
    const p = C.vtable.alloc(C.ptr, len, a, ra) orelse return null;
    HEAP_LIVE += len;
    return p;
}
fn cResize(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) bool {
    if (!C.vtable.resize(C.ptr, m, a, n, ra)) return false;
    HEAP_LIVE = HEAP_LIVE - m.len + n;
    return true;
}
fn cRemap(_: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) ?[*]u8 {
    const p = C.vtable.remap(C.ptr, m, a, n, ra) orelse return null;
    HEAP_LIVE = HEAP_LIVE - m.len + n;
    return p;
}
fn cFree(_: *anyopaque, m: []u8, a: std.mem.Alignment, ra: usize) void {
    HEAP_LIVE -= m.len;
    C.vtable.free(C.ptr, m, a, ra);
}

// ---------------------------------------------------------------------------
// The Rust side
// ---------------------------------------------------------------------------

extern fn boink_host_fatal(ptr: [*]const u8, len: usize) noreturn;
extern fn boink_host_on_free(block: u64) void;
extern fn boink_host_log(ptr: [*]const u8, len: usize) void;
/// The timer of a delayed await's pending block `block` (RT14): the host calls
/// `boink_engine_delay_fire` after `ms`.
extern fn boink_host_delay_timer(block: u64, ms: u32) void;
extern fn boink_host_roc_allocs(out: *[2]u64) void;
/// Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.2): the model `init!` gave (owned) in,
/// the model to mount with out: the kept one when the host loaded it with
/// `roc_keep_load`, else the same. The host calls no engine entry from it.
extern fn boink_host_kept_model(fresh: abi.RocBox) abi.RocBox;

fn fatal(msg: []const u8) noreturn {
    boink_host_fatal(msg.ptr, msg.len);
}
fn panicFatal(msg: []const u8, _: ?usize) noreturn {
    var buf: [600]u8 = undefined;
    fatal(std.fmt.bufPrint(&buf, "engine panic: {s}", .{msg[0..@min(msg.len, 512)]}) catch "engine panic");
}
/// Zig panics (bounds, overflow, unreachable in ReleaseSafe) go to the host (2.6).
pub const panic = std.debug.FullPanic(panicFatal);

fn oom() noreturn {
    fatal("engine: out of memory");
}

/// The host's `RocHost` (allocator and crash callbacks of the glue helpers). Set by
/// `boink_engine_init`; both glues assert the layout.
var ROC_HOST: *abi.RocHost = undefined;
var INIT = false;

fn str(bytes: []const u8) RocStr {
    return RocStr.fromSlice(bytes, ROC_HOST);
}

/// Call boxed function `f` (borrowed) with the argument at `arg` (consumed by the
/// callee); the result goes to `ret`.
fn callErased(f: Callable, ret: *anyopaque, arg: *anyopaque) void {
    const payload: *const abi.RocErasedCallablePayload = @ptrCast(@alignCast(f.?));
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(ROC_HOST, @ptrCast(ret), @ptrCast(arg), f.? + abi.roc_erased_callable_capture_offset, null, &ret_desc);
}

/// A small (inline) empty string.
const EMPTY_STR = RocStr.empty();

// ---------------------------------------------------------------------------
// The engine with its native parameters
// ---------------------------------------------------------------------------

var BUF: ops.Buf = .{};

fn bstr(v: []const u8) ops.Str {
    return BUF.str(gpa, v) catch oom();
}
fn emit(code: u32, n: [4]u32, s1: ops.Str, s2: ops.Str) void {
    BUF.push(gpa, code, n, 0, s1, s2) catch oom();
}
/// A record that names block `bh` (64 bits, in the record's `block`).
fn emitBlock(code: u32, n: [4]u32, bh: E.Handle, s1: ops.Str, s2: ops.Str) void {
    BUF.push(gpa, code, n, bh, s1, s2) catch oom();
}

const Native = struct {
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
    /// A var, set by `boink_engine_init` (the engine reads it as `H.roc_host`).
    pub var roc_host: *abi.RocHost = undefined;
    pub const gpa = counting;

    /// The web's output: the DOM a template makes is the browser's (2.4).
    pub const output = compile.Output.html;
    /// The ON op's handler word carries `|capture`, samples and `|lock` (EV3, `Handler.wire`).
    pub const pointer_flags = true;
    /// The gates (`Lift.each_eq`, `focus_eq`, `memo`; the `each_with` fingerprint went in C2): off by
    /// default since C3 (`BOINK_ENGINE_GATES=1` in `host/build.rs` builds with them; without
    /// them a gate op compiles as its child, docs/gpu/blitz-design.md 12, "Q11").
    pub const gates = options.gates;
    /// The read and write sets of a template (docs/TEMPLATES_DESIGN.md 5.11; WRITES W1): on by
    /// default (`BOINK_ENGINE_SETS=0` in `host/build.rs` builds without them). An op list
    /// from `Template.lower` has "" (all) everywhere, so only an app built with its
    /// generated `ops` (the Blitz `ops` flavor, scripts/blitz.sh) skips holes.
    pub const sets = options.sets;
    /// Dev mode level 2 (`devSwap`): on in the host's build; linked only where `roc_dev` is.
    pub const dev = options.dev;
    pub const debug = true;
    /// The HTML compiler tells `misplaced` for an item action outside its list (MP1).
    pub const misplaced_report = true;
    /// The reactivity counters (RT1a): the spec host only (cargo feature `spec`), so a
    /// release or check host has none of their code.
    pub const counters = options.counters;
    /// The check is a runtime flag (`boink_engine_init`, flag 1).
    pub const check_default = false;
    pub const style_groups = true;
    /// The template HTML starts with every boolean attribute false, as on the web.
    pub const mount_writes_false = false;
    pub const empty_str = &EMPTY_STR;
    pub const hint_shape = ".keeps_items(), on_shape or on_click_shape";
    pub const hint_gate = "each or focus";

    pub inline fn box(m: abi.RocBox) abi.RocBox {
        return m;
    }
    pub inline fn increfModel(m: abi.RocBox) void {
        abi.increfBox(m, 1);
    }
    pub inline fn slice(s: *const abi.RocStr) []const u8 {
        return s.asSlice();
    }
    pub fn strOf(s: *const abi.RocStr) []const u8 {
        return s.asSlice();
    }
    pub fn rocStr(key: []const u8) abi.RocStr {
        const s = str(key);
        return s;
    }
    pub fn dropStr(s: abi.RocStr) void {
        s.decref(ROC_HOST);
    }
    pub fn dropKeys(ks: abi.RocList(abi.RocStr)) void {
        abi.decrefListOfStr(ks, ROC_HOST);
    }
    pub const callErased = file.callErased;
    pub fn oom() noreturn {
        fatal("engine: out of memory");
    }
    pub fn fail(comptime msg: []const u8) noreturn {
        fatal(msg);
    }

    pub fn lowered(t: abi.Template) void {
        LOWERED.append(counting, t) catch file.oom();
    }
    /// The engine freed a switch branch no block used (E8): its templates are gone, so
    /// its Roc op list (the names they pointed into) goes too, not at exit. No `opsGen`:
    /// the engine frees at once, which is safe here because `emit` copies every string
    /// (the HTML of TEMPLATE, hole and event names) into the op buffer's arena.
    pub fn dropLowered(t: abi.Template) void {
        for (LOWERED.items, 0..) |x, k| {
            if (x.ops.elements_ptr == t.ops.elements_ptr and x.gates.elements_ptr == t.gates.elements_ptr) {
                _ = LOWERED.swapRemove(k);
                t.decref(ROC_HOST);
                return;
            }
        }
        fatal("engine: dropLowered of an op list that is not kept");
    }

    pub fn sendTemplate(ti: u32, t: *const E.Tmpl) void {
        emit(ops.TEMPLATE, .{ ti, t.nrefs, 0, 0 }, bstr(t.html), BUF.words(counting, t.refs) catch file.oom());
    }
    pub fn clone(ti: u32, base: u32, before: u32) void {
        emit(ops.CLONE, .{ ti, base, before, 0 }, .{}, .{});
    }
    pub fn writeHole(node: u32, h: *const E.Hole, value: []const u8, flag: bool) void {
        switch (h.kind) {
            HOLE_TEXT => emit(ops.TEXT, .{ node, 0, 0, 0 }, .{}, bstr(value)),
            HOLE_ATTR, HOLE_PROP => emit(if (h.kind == HOLE_ATTR) ops.ATTR else ops.PROP, .{ node, 0, 0, 0 }, bstr(h.name.asSlice()), bstr(value)),
            else => emit(ops.BOOL, .{ node, @intFromBool(flag), 0, 0 }, bstr(h.name.asSlice()), .{}),
        }
    }
    /// A mount skipped the write of a false boolean hole (`mount_writes_false`): a HOLE op,
    /// which writes nothing.
    pub fn falseHole(node: u32, h: *const E.Hole) void {
        emit(ops.HOLE, .{ node, 0, 0, 0 }, bstr(h.name.asSlice()), .{});
    }
    pub fn writeStyle(i: u32, ref: u32, value: *const std.ArrayList(u8)) void {
        emit(ops.ATTR, .{ E.blk(i).base + ref, 0, 0, 0 }, bstr("style"), bstr(value.items));
    }
    pub fn on(i: u32, hd: *const E.Compiler.Handler, k: u32) void {
        emitBlock(ops.ON, .{ E.blk(i).base + hd.ref, 0, hd.wire(k), 0 }, E.handleOf(i), bstr(hd.name), .{});
    }
    pub fn sub(i: u32, sb: *const E.Compiler.Sub, k: u32) void {
        emitBlock(ops.SUB, .{ 0, k, 0, 0 }, E.handleOf(i), bstr(sb.kind.asSlice()), bstr(sb.arg.asSlice()));
    }
    pub fn unsub(i: u32, k: u32) void {
        emitBlock(ops.UNSUB, .{ 0, k, 0, 0 }, E.handleOf(i), .{}, .{});
    }
    pub fn move(id: u32, before: u32) void {
        emit(ops.MOVE, .{ E.firstNode(id), E.lastNode(id), before, 0 }, .{}, .{});
    }
    pub fn remove(i: u32) void {
        emit(ops.REMOVE, .{ E.firstNode(i), E.lastNode(i), 0, 0 }, .{}, .{});
    }

    /// Animation (docs/ANIMATION_DESIGN.md 4.2 to 4.4, 8.3, 8.4): the host runs the phases of the
    /// marked elements of the range (those of the clone at `base`, and the global ones) and
    /// calls `boink_engine_left` when an outro ended.
    pub fn intro(i: u32) void {
        emit(ops.INTRO, .{ E.firstNode(i), E.lastNode(i), E.blk(i).base, 0 }, .{}, .{});
    }
    pub fn leave(i: u32) void {
        emitBlock(ops.LEAVE, .{ 0, E.firstNode(i), E.lastNode(i), E.blk(i).base }, E.handleOf(i), .{}, .{});
    }
    /// Revival (docs/ANIMATION_DESIGN.md 4.4, 8.4): a refresh mounted leaving block `i` again.
    /// The host cancels its leave and reverses its elements to the enter phase. A late
    /// `boink_engine_left` for it gives 0 (the block is live).
    pub fn revive(i: u32) void {
        emit(ops.REVIVE, .{ E.firstNode(i), E.lastNode(i), E.blk(i).base, 0 }, .{}, .{});
    }
    /// FLIP (docs/ANIMATION_DESIGN.md 4.5, 8.6): an each with `animate` is about to insert,
    /// remove or move items. The host records the places of the marked items before
    /// `anchor`, and after the batch plays each moved item from its old place.
    pub fn flip(anchor: u32) void {
        emit(ops.FLIP, .{ anchor, 0, 0, 0 }, .{}, .{});
    }
    /// A lazy each refreshed (WN4): the host sizes its spacers from this record and asks the
    /// engine for the places in view (`boink_engine_lazy_range`, `_pin`, `_find`). `block` is
    /// the block handle, `s1` has eleven words, `s2` the first node of each kid of the slot.
    pub fn lazy(r: *const E.LazyOp) void {
        const head = BUF.words(counting, &.{ r.slot, r.anchor, r.len, r.start, r.end, r.pin, @bitCast(r.shift), r.range, r.initial, r.overscan, r.stripe }) catch file.oom();
        var kids: std.ArrayList(u32) = .empty;
        defer kids.deinit(counting);
        for (E.blk(E.liveBlock(r.block).?).slots[r.slot].kids.items) |k| kids.append(counting, E.firstNode(k)) catch file.oom();
        emitBlock(ops.LAZY, .{ 0, 0, 0, 0 }, r.block, head, BUF.words(counting, kids.items) catch file.oom());
    }
    /// A block of a leaving subtree freezes: the host cancels its tasks now, as `onFree`
    /// does (the block is still live here). Its `onFree` at `left` then has nothing to do.
    pub fn onLeave(i: u32) void {
        IN_ON_FREE = true;
        defer IN_ON_FREE = false;
        boink_host_on_free(E.handleOf(i));
    }

    /// The host first (it cancels the block's tasks, R7), while the block and its
    /// parents are intact. The host may call only the read entries here. A frozen block
    /// (not live) had its call at `onLeave`.
    pub fn onFree(i: u32) void {
        if (!E.blk(i).live) return;
        IN_ON_FREE = true;
        defer IN_ON_FREE = false;
        boink_host_on_free(E.handleOf(i));
    }
    pub fn onWriteFrom(_: E.Handle) void {}
    /// The start of an await's task (docs/BOINK_TASK_WRITES.md 4.3, AW2): while it runs,
    /// the acting "handler" is the pending block `bh` (index NONE), so `Host.start!` makes
    /// that block the task's owner (a freed block cancels it, R6) with the empty write set.
    pub fn startAwait(bh: E.Handle, f: file.Callable, arg: *file.CallArg) void {
        const before = ACT;
        ACT = .{ .block = bh, .sub = false, .index = NONE, .event = "await" };
        defer ACT = before;
        file.callErased(f, @ptrCast(&E.MODEL), arg);
    }
    /// The timer of a delayed await (RT14, `{#await}` `delay={ms}`).
    pub fn delayTimer(bh: E.Handle, ms: u32) void {
        boink_host_delay_timer(bh, ms);
    }
    pub fn gateReady() bool {
        return GATE_OK;
    }
    pub fn increfBefore() void {
        abi.increfBox(BEFORE orelse fatal("engine: a gate without the model before the write"), 1);
    }
    pub fn beforeModel() abi.RocBox {
        return BEFORE;
    }
    pub fn actStart(_: E.Handle, _: u8) void {}
    /// The acts ran: a `Host.start!` from the refresh after them has no acting handler.
    pub fn actEnd(_: void) void {
        ACT = null;
    }
    /// Every hole and keys call of the refresh that just ended (the debug check's calls
    /// are not counted): the running total and the last refresh of `boink_engine_stats`.
    pub fn refreshed() void {
        TOTAL_CALLS += E.STAT_CALLS;
        LAST_CALLS = E.STAT_CALLS;
        updateEnd();
    }
    pub fn checked() void {
        GATE_OK = false;
    }
};

const file = @This();
const E = shared.Engine(Native);
const blk = E.blk;
const liveBlock = E.liveBlock;

/// Hole and keys calls since the start, the mount included (`boink_engine_stats`).
var TOTAL_CALLS: u64 = 0;
/// Hole and keys calls of the last mount or refresh (DVUI's `E.Core.STAT_CALLS`).
var LAST_CALLS: u64 = 0;

// ---------------------------------------------------------------------------
// The allocation gate (docs/TEMPLATES_DESIGN.md 12.3, as the web's check host): Roc's
// allocation calls and requested bytes of the last update, from the start of its
// handler (`runAct`), task write (`boink_engine_write_compute`) or deferred write
// (`boink_engine_defer_apply`) to the end of its refresh (`refreshed`), before the debug
// check, which calls holes again. The counters are the Rust host's (`roc.rs`).
// ---------------------------------------------------------------------------

/// The counters at the start of the update that runs now; null between updates.
var UPD: ?[2]u64 = null;
var STAT_ALLOCS: u64 = 0;
var STAT_ALLOC_BYTES: u64 = 0;
/// Updates measured since the start (the harness checks that a step made one).
var STAT_UPDATES: u64 = 0;

fn updateStart() void {
    var c: [2]u64 = undefined;
    boink_host_roc_allocs(&c);
    UPD = c;
}

fn updateEnd() void {
    const s = UPD orelse return;
    var c: [2]u64 = undefined;
    boink_host_roc_allocs(&c);
    STAT_ALLOCS = c[0] - s[0];
    STAT_ALLOC_BYTES = c[1] - s[1];
    STAT_UPDATES += 1;
    UPD = null;
}

/// Every lowered template (the root and each switch branch), dropped at the end.
var LOWERED: std.ArrayList(RocTemplate) = .empty;

// ---------------------------------------------------------------------------
// The model before a write (the gates), as the DVUI engine keeps it
// ---------------------------------------------------------------------------

var BEFORE: abi.RocBox = null;
var GATE_OK: bool = false;
/// Keep the model as it was before each write while set (R9: the host snapshots the
/// part of a freed block from it). The host sets it while a task reads through an
/// item block (`boink_engine_keep_before`).
var KEEP_BEFORE: bool = false;

fn keepBefore(gate: bool) bool {
    if (BEFORE != null) return false;
    if (!KEEP_BEFORE and !(gate and E.HAS_GATE)) return false;
    abi.increfBox(E.MODEL, 1);
    BEFORE = E.MODEL;
    return true;
}

fn dropBefore() void {
    const b = BEFORE orelse return;
    BEFORE = null;
    abi.roc_drop_model(b);
}

// ---------------------------------------------------------------------------
// Reentrancy (2.5)
// ---------------------------------------------------------------------------

var IN_ENGINE = false;
var IN_ON_FREE = false;

fn enter(comptime what: []const u8) void {
    if (!INIT) fatal("engine: " ++ what ++ " before boink_engine_init");
    if (IN_ENGINE) fatal("engine: " ++ what ++ " called while the engine runs (not reentrant)");
    IN_ENGINE = true;
}
fn leave() void {
    IN_ENGINE = false;
}

// ---------------------------------------------------------------------------
// The C surface (2.3)
// ---------------------------------------------------------------------------

/// Flag bits of `boink_engine_init`.
pub const FLAG_CHECK: u32 = 1;

/// Take the host's `RocHost` and the flags (bit 0: the debug convention check).
export fn boink_engine_init(roc_host: *abi.RocHost, flags: u32) void {
    if (INIT) fatal("engine: boink_engine_init twice");
    ROC_HOST = roc_host;
    Native.roc_host = roc_host;
    E.CHECK = flags & FLAG_CHECK != 0;
    compile.misplaced = &misplaced;
    INIT = true;
}

/// An item action outside its list (`compile.MISPLACED`, from the checked lowering): a report
/// line while the check runs, the text of every host (the DVUI engine's `misplaced`).
fn misplaced(event: []const u8, what: []const u8) void {
    if (!E.CHECK) return;
    E.say(what);
    E.say(" (event ");
    E.sayQ(event);
    E.say(") is not in an each item (on_select: an each_sel item), so it does nothing\n");
}

/// `roc_init` with the flags, the kept model in its place when dev mode has one
/// (`boink_host_kept_model`), `roc_view`, compile, mount the root block before the end
/// of the root. Ops go to the buffer.
export fn boink_engine_start(flags_ptr: [*]const u8, flags_len: usize) void {
    enter("boink_engine_start");
    defer leave();
    E.DBG_EVENT = "init";
    E.MODEL = boink_host_kept_model(abi.roc_init(str(flags_ptr[0..flags_len])));
    const root = E.addTemplates(abi.roc_view());
    E.EPOCH = 1;
    E.STAT_CALLS = 0;
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    TOTAL_CALLS += E.STAT_CALLS;
    LAST_CALLS = E.STAT_CALLS;
}

/// The outro of leaving block handle `bh` ended (the host, after a LEAVE op;
/// docs/ANIMATION_DESIGN.md 4.2): its nodes go (REMOVE to the buffer) and the engine frees
/// it. 1 when it did, 0 for any other handle (a live block, or a leaving block that went
/// with a block around it).
export fn boink_engine_left(bh: u64) u32 {
    enter("boink_engine_left");
    defer leave();
    return @intFromBool(E.left(bh));
}

/// Run handler `hi` of block handle `bh` with the event data. 1 when it ran (ops may
/// be in the buffer), 0 when the block is gone (the event is dropped).
export fn boink_engine_dispatch(bh: u64, hi: u32, data_ptr: [*]const u8, data_len: usize) u32 {
    enter("boink_engine_dispatch");
    defer leave();
    return @intFromBool(runAct(bh, hi, data_ptr[0..data_len], false));
}

/// Run subscription `si` of block handle `bh` (a timer tick, a key, a task node's start).
export fn boink_engine_fire(bh: u64, si: u32, data_ptr: [*]const u8, data_len: usize) u32 {
    enter("boink_engine_fire");
    defer leave();
    return @intFromBool(runAct(bh, si, data_ptr[0..data_len], true));
}

fn runAct(bh: u64, n: u32, ev: []const u8, sub: bool) bool {
    const i = liveBlock(bh) orelse return false;
    const t = E.tmpl(blk(i).tmpl);
    if (n >= (if (sub) t.subs.len else t.handlers.len)) fatal("engine: no such handler");
    const before = ACT;
    ACT = .{ .block = bh, .sub = sub, .index = n, .event = if (sub) t.subs[n].arg.asSlice() else t.handlers[n].name };
    defer ACT = before;
    const mode: u8 = if (sub) 0 else t.handlers[n].mode;
    const full = mode & (compile.MODE_QUIET | compile.MODE_SHAPE) == 0;
    GATE_OK = keepBefore(full) and full and E.HAS_GATE;
    defer dropBefore();
    // The event's Roc string is the host's, not the update's (as on the web).
    const e = str(ev);
    updateStart();
    E.runActs(i, n, e, sub);
    return true;
}

/// On a task's fiber: call the task's write box `f` (borrowed) with the model (one
/// more reference, so a crash leaves the engine's model whole, R14) and the env of
/// block `bh`. False (nothing called) when the block is gone. Not a mutating entry:
/// it runs while the main stack is outside the engine (the scheduler's turn).
export fn boink_engine_write_compute(bh: u64, f: Callable, out: *abi.RocBox) bool {
    if (IN_ENGINE) fatal("engine: boink_engine_write_compute while the engine runs");
    _ = liveBlock(bh) orelse return false;
    var arg = WriteArg{ .env = envList(bh), .model = E.MODEL };
    abi.increfBox(E.MODEL, 1);
    out.* = null;
    updateStart();
    callErased(f, @ptrCast(out), &arg);
    return true;
}

/// On the main stack, right after `boink_engine_write_compute`: `out` (owned) becomes
/// the model, then a refresh as after a handler (ops to the buffer). `writes`: the write
/// set the task keeps from the handler that started it (`boink_engine_act_writes`; ALL:
/// unknown), so the refresh skips the holes whose labels it misses (WRITES W2, 3.5).
/// False when the block went in between (`out` is dropped).
export fn boink_engine_write_commit(bh: u64, out: abi.RocBox, writes: u64) bool {
    enter("boink_engine_write_commit");
    defer leave();
    const i = liveBlock(bh) orelse {
        abi.roc_drop_model(out);
        UPD = null;
        return false;
    };
    const old = E.MODEL;
    if ((KEEP_BEFORE or E.HAS_GATE) and BEFORE == null) {
        BEFORE = old;
        GATE_OK = E.HAS_GATE;
    } else abi.roc_drop_model(old);
    defer dropBefore();
    E.MODEL = out;
    E.DBG_EVENT = "task write";
    E.writeFrom(i);
    writeDeps(writes);
    E.refreshAll(.full);
    return true;
}

/// On the main stack, outside the engine: apply write box `f` (borrowed, `{ model, env }
/// -> model`) through block `bh` now and refresh as after a handler (R3): an R8 defer
/// at the end of a task's scope, or a write made on the main stack (a handler's
/// `access!`, queued by the host until the handler's engine call returned). `writes` as
/// for `boink_engine_write_commit`. False (and nothing called) when the block is gone.
export fn boink_engine_defer_apply(bh: u64, f: Callable, writes: u64) bool {
    enter("boink_engine_defer_apply");
    defer leave();
    const i = liveBlock(bh) orelse return false;
    GATE_OK = keepBefore(true) and E.HAS_GATE;
    defer dropBefore();
    var arg = WriteArg{ .env = envList(bh), .model = E.MODEL };
    var out: abi.RocBox = null;
    updateStart();
    callErased(f, @ptrCast(&out), &arg);
    E.MODEL = out;
    E.DBG_EVENT = "task write";
    E.writeFrom(i);
    writeDeps(writes);
    E.refreshAll(.full);
    return true;
}

/// The read bits a reply or task write wakes, for the refresh after it: those that write
/// set `writes` overlaps, made now (`writeMask`), so a read path that a switch branch
/// brought after the handler ran is woken too (WRITES 3.1, "Late templates"; the web
/// host does the same since 6f2da3f). `refreshAll` puts DEPS back to ALL.
fn writeDeps(writes: u64) void {
    if (Native.sets) E.DEPS = E.Compiler.writeMask(writes);
}

/// The write set (paths, not read bits) that a reply or task started now keeps (WRITES
/// W2, 3.5): while a handler's or subscription's acts run, the labels of the label scope
/// around it, its zoom, or its writer list (`Handler.reply`, `Sub.reply`; not its own
/// write set, which covers its statements only); ALL outside an act or without sets. The host stores it with the task and gives it back to
/// `boink_engine_write_commit` and `boink_engine_defer_apply`. A read entry.
export fn boink_engine_act_writes() u64 {
    if (!Native.sets) return compile.ALL;
    const a = ACT orelse return compile.ALL;
    // An await's start: its task writes nothing (X2b).
    if (!a.sub and a.index == NONE) return 0;
    const i = liveBlock(a.block) orelse return compile.ALL;
    const t = E.tmpl(blk(i).tmpl);
    if (a.sub) return if (a.index < t.subs.len) t.subs[a.index].reply else compile.ALL;
    if (a.index >= t.handlers.len) return compile.ALL;
    return t.handlers[a.index].reply;
}

/// The write set of one write through writer tag `tag` (the bits from 8 up of the
/// `Host.write!` mode; 0: no writer) of a task that keeps `writes` (`boink_engine_act_writes`):
/// its writer's set when `writes` is a writer list, else `writes` (docs/BOINK_TASK_WRITES.md
/// 3.3, X2b). ALL without sets. A read entry.
export fn boink_engine_writer_set(writes: u64, tag: u32) u64 {
    if (!Native.sets) return compile.ALL;
    return E.Compiler.writerSet(writes, tag);
}

/// An edit report of the running handler (`Ctx.edit!`, `Host.edit!`; WRITES W5, 3.4):
/// `op` (`append`, `remove`, ...) and its numbers split by a space, kept by the engine
/// for the refresh after the handler's acts (`E.addEdit`: only while a handler that
/// names a list with `=` runs, and only with the sets; else ignored), or `arm <mask>`, the
/// arms of the running act (docs/BOINK_RUN_WRITES.md 3.3, V1). The host calls it
/// from the hosted function, during the act, never after: `runActs` sets and clears the
/// reports around the acts. Allowed while the engine runs (that is when it is called);
/// from outside a handler it changes nothing. The strings are borrowed.
export fn boink_engine_add_edit(op_ptr: [*]const u8, op_len: usize, nums_ptr: [*]const u8, nums_len: usize) void {
    if (!INIT) return;
    E.addEdit(op_ptr[0..op_len], nums_ptr[0..nums_len]);
}

/// The handler or subscription whose acts run now (a read entry): block handle,
/// whether it is a subscription, its index, and its event (a handler's event name, or
/// a subscription's argument: "name key" of a task node). Null when none runs:
/// `Host.start!` then belongs to the running task's owner, or to the root at init.
export fn boink_engine_act(block: *u64, sub: *u32, index: *u32, ev_len: *usize) ?[*]const u8 {
    const a = ACT orelse return null;
    block.* = a.block;
    sub.* = @intFromBool(a.sub);
    index.* = a.index;
    ev_len.* = a.event.len;
    return a.event.ptr;
}
const Act = struct { block: u64, sub: bool, index: u32, event: []const u8 };
var ACT: ?Act = null;

/// The anchor of live block `bh` (DESIGN.md 5.1): its nearest `each` item block at or
/// above it, or the root block; NONE when `bh` is gone. A read entry.
export fn boink_engine_anchor(bh: u64) u64 {
    var at = liveBlock(bh) orelse return E.NO_HANDLE;
    while (blk(at).kind != .item and blk(at).parent != NONE) at = blk(at).parent;
    return E.handleOf(at);
}

/// The first node handle of live block `bh` (NONE when gone), for task names. A read entry.
export fn boink_engine_first_node(bh: u64) u32 {
    const i = liveBlock(bh) orelse return NONE;
    return E.firstNode(i);
}

/// The engine runs now (a hosted function called from a hole, a handler or a commit):
/// a write made then is queued by the host and applied after the engine returned.
export fn boink_engine_running() bool {
    return IN_ENGINE;
}

/// R9: keep the model before each write while `on` (see `KEEP_BEFORE`).
export fn boink_engine_keep_before(on: bool) void {
    KEEP_BEFORE = on;
}

/// The model before the running write when kept, else the model now, with one more
/// reference for the caller. A read entry (the host calls it from `boink_host_on_free`).
export fn boink_engine_before_model() abi.RocBox {
    const m = BEFORE orelse E.MODEL;
    abi.increfBox(m, 1);
    return m;
}

/// The frame loop (`roc_frame`): the engine's only reference to the model, so the step changes
/// it in place. The host gives the new one back with `boink_engine_frame_put` before any other
/// entry; no refresh runs.
export fn boink_engine_frame_take() abi.RocBox {
    enter("boink_engine_frame_take");
    return E.MODEL;
}

export fn boink_engine_frame_put(model: abi.RocBox) void {
    E.MODEL = model;
    leave();
}

/// The labeled refresh of the frame loop (design 4.5): its part is at path `at`, then one call
/// of `boink_engine_frame_label` for each label.
export fn boink_engine_frame_init(at: [*]const u8, len: usize) void {
    E.frameInit(at[0..len]);
}

export fn boink_engine_frame_label(label: [*]const u8, len: usize) void {
    E.frameLabel(label[0..len]);
}

/// After a turn: 1 when the view refreshed (ops in the buffer) or a check found a stale hole.
export fn boink_engine_frame_write(changed: u64, now_ns: u64, every_ns: u64, at_once: bool) bool {
    enter("boink_engine_frame_write");
    defer leave();
    return E.frameTurn(changed, now_ns, every_ns, at_once);
}

/// The view is behind the writes of the frames (no render law until the next refresh).
export fn boink_engine_frame_pending() bool {
    return E.framePending();
}

/// The model now, with one more reference for the caller (`Host.model!`). A read
/// entry: allowed from `boink_host_on_free`.
export fn boink_engine_model(bh: u64) abi.RocBox {
    _ = bh;
    abi.increfBox(E.MODEL, 1);
    return E.MODEL;
}

/// The env of block `bh` (item indexes, root first), owned by the caller
/// (`Host.env!`). Empty when the block is gone. A read entry.
export fn boink_engine_env(bh: u64) EnvList {
    return envList(bh);
}

fn envList(bh: u64) EnvList {
    const i = liveBlock(bh) orelse return EnvList.empty();
    var buf: [64]u64 = undefined;
    var n: usize = 0;
    var at = i;
    while (at != NONE) : (at = blk(at).parent) {
        if (blk(at).kind == .item) {
            if (n == buf.len) fatal("engine: env deeper than 64 items");
            buf[n] = blk(at).index;
            n += 1;
        }
    }
    if (n == 0) return EnvList.empty();
    std.mem.reverse(u64, buf[0..n]);
    return EnvList.fromSlice(buf[0..n], ROC_HOST);
}

/// Block handle `bh` is still mounted (stale replies, stale events).
export fn boink_engine_live(bh: u64) bool {
    return liveBlock(bh) != null;
}

/// Bumped by every refresh (`when!` wakeups, R10).
export fn boink_engine_epoch() u32 {
    return E.EPOCH;
}

/// Mounted blocks.
export fn boink_engine_live_blocks() u32 {
    return E.LIVE;
}

/// The switch template cache's counters (E8), the engine's heap and the hole calls:
/// live templates, compiles of switch branches, entries looked at by switch lookups,
/// entries no block uses, bytes the engine holds, hole and keys calls since the start
/// (the mount included, the debug check not), whether the engine reads the sets (1),
/// Roc's allocation calls and requested bytes of the last update, updates measured, and
/// the "all" report over the live templates (WRITES 3.2, `E.allReport`): holes, holes
/// that read all, handlers and subscriptions, those that write all, and the hole and
/// keys calls of the last mount or refresh.
export fn boink_engine_stats(out: *[15]u64) void {
    const r = E.allReport();
    out.* = .{ E.LIVE_TMPLS, E.STAT_COMPILES, E.STAT_PROBES, E.N_UNUSED, HEAP_LIVE, TOTAL_CALLS, @intFromBool(Native.sets), STAT_ALLOCS, STAT_ALLOC_BYTES, STAT_UPDATES, r[0], r[1], r[2], r[3], LAST_CALLS };
}

// The reactivity counters (RT1a, `E.counts`, `E.holeCounts`), exported by the spec host only.
comptime {
    if (E.COUNTERS) {
        @export(&boinkEngineCounts, .{ .name = "boink_engine_counts" });
        @export(&boinkEngineHoles, .{ .name = "boink_engine_holes" });
    }
}

/// The counters since the start, `E.Counts` in field order: hole and keys calls, keys
/// given, index passes, await starts, settles, updates; then the live blocks (a gauge).
fn boinkEngineCounts(out: *[7]u64) callconv(.c) void {
    const c = E.counts();
    out.* = .{ c.calls, c.keys, c.ix, c.awaits, c.settles, c.updates, c.blocks };
}

var HOLES_TEXT: std.ArrayList(u8) = .empty;

/// The hole calls per bucket since the start (`E.holeCounts`): `KIND READS\tN` lines, `len`
/// bytes, good until the next call.
fn boinkEngineHoles(len: *usize) callconv(.c) [*]const u8 {
    HOLES_TEXT.clearRetainingCapacity();
    E.holeCounts(&.{}, &HOLES_TEXT);
    len.* = HOLES_TEXT.items.len;
    return HOLES_TEXT.items.ptr;
}

/// The op buffer: `len` records. Valid until `boink_engine_ops_clear` or the next
/// mutating entry.
export fn boink_engine_ops(len: *usize) [*]const ops.Op {
    len.* = BUF.ops.items.len;
    return BUF.ops.items.ptr;
}

/// The byte arena the ops' strings point into (offsets).
export fn boink_engine_arena(len: *usize) [*]const u8 {
    len.* = BUF.arena.items.len;
    return BUF.arena.items.ptr;
}

export fn boink_engine_ops_clear() void {
    if (IN_ENGINE) fatal("engine: boink_engine_ops_clear while the engine runs");
    BUF.clear();
}

/// The static render of the model for the render law (`View.render_in` in law mode), with
/// each settled await part replaced by the render of its op 0 (`E.lawPage`). The caller
/// owns the result.
export fn boink_engine_render() RocStr {
    enter("boink_engine_render");
    defer leave();
    abi.increfBox(E.MODEL, 1);
    const s = abi.roc_render(E.MODEL);
    defer s.decref(ROC_HOST);
    var page: std.ArrayList(u8) = .empty;
    defer page.deinit(gpa);
    E.lawPage(s.asSlice(), &page);
    E.lawLazy(&page);
    return str(page.items);
}

/// The host's places for lazy slot `si` of block handle `bh` (a scroll, a resize, its first
/// measure, `scroll_to!`): the engine mounts places `[start, end)` as a window move (ops to the
/// buffer); `view` is the place of the first row in view. No Roc update runs.
export fn boink_engine_lazy_range(bh: u64, si: u32, start: u32, end: u32, view: u32) void {
    enter("boink_engine_lazy_range");
    defer leave();
    E.DBG_EVENT = "range";
    E.STAT_CALLS = 0;
    updateStart();
    E.lazyRange(bh, si, start, end, view);
    LAST_CALLS = E.STAT_CALLS;
    TOTAL_CALLS += E.STAT_CALLS;
}

/// The row of lazy slot `si` of block handle `bh` that holds the focus is its kid number `kid`
/// (NONE: no row). 1 when it ran.
export fn boink_engine_lazy_pin(bh: u64, si: u32, kid: u32) u32 {
    enter("boink_engine_lazy_pin");
    defer leave();
    const i = liveBlock(bh) orelse return 0;
    const kids = blk(i).slots[si].kids.items;
    E.DBG_EVENT = "pin";
    E.STAT_CALLS = 0;
    updateStart();
    E.lazyPin(bh, si, if (kid < kids.len) E.handleOf(kids[kid]) else E.NO_HANDLE);
    LAST_CALLS = E.STAT_CALLS;
    TOTAL_CALLS += E.STAT_CALLS;
    return 1;
}

/// The place of the row with key `key` in the list that lazy slot `si` of block handle `bh`
/// shows, or NONE (`Ctx.scroll_to!` with `Key`).
export fn boink_engine_lazy_find(bh: u64, si: u32, key_ptr: [*]const u8, key_len: usize) u32 {
    enter("boink_engine_lazy_find");
    defer leave();
    return E.lazyFind(bh, si, key_ptr[0..key_len]) orelse NONE;
}

/// The timer of delayed await pending block `bh` is due (RT14, `boink_host_delay_timer`): the
/// pending part shows (ops to the buffer), or its minimum ends and a settle that waited mounts.
/// False when nothing changed (the block went, or an older start's timer).
export fn boink_engine_delay_fire(bh: u64) bool {
    enter("boink_engine_delay_fire");
    defer leave();
    E.DBG_EVENT = "delay";
    E.STAT_CALLS = 0;
    const ok = E.delayFire(bh);
    LAST_CALLS = E.STAT_CALLS;
    TOTAL_CALLS += E.STAT_CALLS;
    return ok;
}

/// The end of an await's task (`Host.settle!`, on the main stack): the table of the settled
/// part, in a box the engine takes, for the await whose pending part is block handle `bh`
/// (docs/BOINK_TASK_WRITES.md 4.3). The part replaces the pending part (ops to the buffer);
/// false (the table dropped, the check reports it) when `bh` is not a live pending block.
/// `drop`: the task was canceled, so the table is only dropped (R6).
export fn boink_engine_settle(bh: u64, table: *RocTemplate, drop: bool) bool {
    enter("boink_engine_settle");
    defer leave();
    const t = table.*;
    if (!abi.isUniqueBox(table)) t.incref(1);
    abi.decrefBoxWith(table, @alignOf(RocTemplate), true, null, ROC_HOST);
    if (drop) {
        t.decref(ROC_HOST);
        return false;
    }
    E.DBG_EVENT = "settle";
    E.STAT_CALLS = 0;
    const ok = E.settle(bh, t);
    LAST_CALLS = E.STAT_CALLS;
    TOTAL_CALLS += E.STAT_CALLS;
    return ok;
}

/// The broken promises the convention check reported since the last call (lines),
/// valid until the next mutating entry; `len` 0 when none. Also clears them.
export fn boink_engine_check_report(len: *usize) [*]const u8 {
    if (IN_ENGINE) fatal("engine: boink_engine_check_report while the engine runs");
    REPORT_OUT.clearRetainingCapacity();
    REPORT_OUT.appendSlice(gpa, E.REPORT.items) catch oom();
    E.REPORT.clearRetainingCapacity();
    len.* = REPORT_OUT.items.len;
    return REPORT_OUT.items.ptr;
}
var REPORT_OUT: std.ArrayList(u8) = .empty;

/// Unmount everything and drop every Roc value the engine holds (the model, the env
/// list, the lowered templates), so no Roc allocation of the engine is live after it.
/// Unmount the root block (its REMOVE ops go to the buffer), before `boink_engine_deinit`:
/// the host applies them and checks that its DOM is empty.
export fn boink_engine_unmount() void {
    enter("boink_engine_unmount");
    defer leave();
    E.removeRoot();
}

export fn boink_engine_deinit() void {
    enter("boink_engine_deinit");
    defer leave();
    E.removeRoot();
    dropBefore();
    if (E.MODEL != null) abi.roc_drop_model(E.MODEL);
    E.MODEL = null;
    if (E.ENV_LIST.elements_ptr != null) E.ENV_LIST.decref(ROC_HOST);
    E.ENV_LIST = EnvList.empty();
    E.ENV_OK = false;
    // Every template not freed yet, the switch entries with their keys and template lists,
    // the free lists and the hash buckets (the shared engine, E8). The Roc op lists are ours.
    E.freeAllTemplates();
    // The last swap's op list, its strings and its view (it leaves LOWERED by `dropLowered`).
    // Only after a swap: the pointer is the one reference to `devDeinit`.
    if (boink_engine_dev_deinit) |f| f();
    boink_engine_dev_deinit = null;
    for (LOWERED.items) |t| t.decref(ROC_HOST);
    LOWERED.deinit(gpa);
    E.BLOCKS.deinit(gpa);
    E.FREE_BLOCKS.deinit(gpa);
    E.ENV.deinit(gpa);
    E.STEPS.deinit(gpa);
    E.STEP_BYTES.deinit(gpa);
    E.SEL_OLD.deinit(gpa);
    E.REPORT.deinit(gpa);
    REPORT_OUT.deinit(gpa);
    BUF.deinit(gpa);
    E.freeCounters();
    if (E.COUNTERS) HOLES_TEXT.clearAndFree(gpa);
    // Empty again (a deinit leaves them undefined), so a start can follow: the Blitz spec
    // step `reload` starts the app again in the same process (ST1c; the macOS adapter's
    // deinit does the same for its `reload`).
    LOWERED = .empty;
    E.BLOCKS = .empty;
    E.FREE_BLOCKS = .empty;
    E.ENV = .empty;
    E.STEPS = .empty;
    E.STEP_BYTES = .empty;
    E.SEL_OLD = .empty;
    E.REPORT = .empty;
    REPORT_OUT = .empty;
}

// ---------------------------------------------------------------------------
// Dev mode level 2 (docs/gpu/blitz-design.md 12, D3). The host builds the engine with
// `options.dev` and with function and data sections; the host's `roc_dev` (dev.rs) is the
// only way to `boink_engine_dev_swap`, so an executable whose app has no `dev` field links
// none of this code.
// ---------------------------------------------------------------------------

const DEV = options.dev;
/// `devDeinit` once a swap ran, for `boink_engine_deinit`. Exported, so the compiler cannot
/// tell that only a swap sets it: the deinit's call through it is no reference to
/// `devDeinit`, which goes with the swap when the linker drops that.
export var boink_engine_dev_deinit: ?*const fn () callconv(.c) void = null;
fn devDeinitEntry() callconv(.c) void {
    E.devDeinit();
}
/// New markup from `boink dev` (`<state dir>/dev-specs` after its first line, the bytes of
/// zig/boink/src/markup.zig `encode`): a new root op list of this build from `roc_view`,
/// the specs compiled with its functions, the root mounted again with the model. 1 when
/// it swapped (ops in the buffer), 0 when the specs do not fit this build (no change).
fn devSwapEntry(ptr: [*]const u8, len: usize) callconv(.c) u32 {
    enter("boink_engine_dev_swap");
    defer leave();
    E.DBG_EVENT = "dev swap";
    if (DEV) boink_engine_dev_deinit = &devDeinitEntry;
    const view = abi.roc_view();
    const ok = E.devSwap(ptr[0..len], view);
    if (!ok) {
        view.decref(ROC_HOST);
        return 0;
    }
    // The engine drops it with `dropLowered` at the next swap; else `boink_engine_deinit`.
    LOWERED.append(counting, view) catch oom();
    return 1;
}

comptime {
    if (DEV) @export(&devSwapEntry, .{ .name = "boink_engine_dev_swap" });
}

test {
    _ = ops;
}
