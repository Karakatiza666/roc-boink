//! Block host for the Boink platform (docs/BOINK_SIGNALS.md, 6 and 8.2).
//! The view is lowered to ops (packages/core/Template.roc) and compiled
//! one time into templates (hostlib/engine/compile.zig, HTML output).
//! A block is one mounted template: node handles, one cell for each hole, and
//! the child blocks of its slots. A handler writes the model in place. Then
//! the host calls the holes of the dirty scopes again (rule 6.6) and writes
//! only the cells that changed. JS applies the ops by node handle (www/runtime.js).
//! The engine is the one the desktop host uses too (hostlib/engine/engine.zig);
//! this file gives it its web parameters (`Web`: wasm32 Roc ABI, DOM op stream,
//! style groups, the gate and check options) and has the rest of the block host:
//! effects, replies, tasks over JSPI, the model before a gated write, the capture check.
//! Parts adapted from Joy's host (niclas-ahden/joy, Apache-2.0; licenses/joy/), ported to Zig, changed.

const std = @import("std");
const abi = @import("roc_platform_abi.zig");
const lib = @import("hostlib");
const ops = @import("ops.zig");
const compile = lib.engine.compile;
/// The debug check of the conventions (docs 6.7). False in the release host.
const DEBUG = @import("boink_options").debug;
/// The gate engine (`Lift.each_eq`, `focus_eq`): false in every web host since C3
/// (docs/BOINK_CONSOLIDATE.md, build.zig sets `gates` to false), so none of the code below
/// is compiled. A gate op compiles as its child, so a gated scope refreshes as an ungated one.
/// The option stays until the gate engine is decided (C4).
const GATES = @import("boink_options").gates;
/// The read and write sets of a template (docs/TEMPLATES_DESIGN.md 5.11): only the hosts of the ops flavors.
const SETS = @import("boink_options").sets;
/// Dev mode level 2 (docs/TEMPLATES_DESIGN.md 12.1): only the dev host (root dev_host.zig, for
/// `boink dev`, which exports `dev_specs`) has it.
const DEV = @hasDecl(@import("boink_options"), "dev");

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
const CallArg = abi.__AnonStruct_67bc5834d04a4014;
// The argument of a gate (Template.Pair). The web platform has no gates since C3 (`GATES`),
// so the glue has no such record: this layout is for the engine's type only.
const PairArg = extern struct { env: EnvList, map: EnvList, new: abi.RocBox, old: abi.RocBox };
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
    _ = mem.fieldOff(CallArg, "model", abi.RocBox);
    _ = mem.fieldOff(CallArg, "env", EnvList);
    _ = mem.fieldOff(CallArg, "ev", RocStr);
    _ = mem.fieldOff(CallArg, "block", u64);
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

const host_ = @This();
const NONE: u32 = 0xFFFF_FFFF;
const HOLE_TEXT = compile.HOLE_TEXT;
const HOLE_ATTR = compile.HOLE_ATTR;
const HOLE_PROP = compile.HOLE_PROP;
const HOLE_MEDIA = compile.HOLE_MEDIA;

inline fn slice(s: *const RocStr) []const u8 {
    const sp = mem.strAt(@intFromPtr(s));
    return @as([*]const u8, @ptrFromInt(sp.p))[0..sp.l];
}

// ---------------------------------------------------------------------------
// The engine (hostlib/engine/engine.zig: templates, blocks, mount, refresh,
// keyed reconcile, gates, the debug check, dispatch), with its output as the DOM
// op stream that JS applies by node handle (ops.zig, www/runtime.js).
// ---------------------------------------------------------------------------

const Web = struct {
    pub const RocStr = abi.RocStr;
    pub const Callable = abi.RocErasedCallable;
    pub const EnvList = abi.RocListWith(u64, false);
    pub const KeyList = host_.KeyList;
    pub const BoolList = abi.RocListWith(bool, false);
    pub const CallArg = host_.CallArg;
    pub const PairArg = host_.PairArg;
    pub const RocTemplate = host_.RocTemplate;
    pub const Op = host_.Op;
    /// The model: an opaque Box(Model), as an address.
    pub const Model = usize;
    pub const no_model: usize = 0;
    pub const no_ev = abi.RocStr{ .bytes = null, .capacity_or_alloc_ptr = 0, .length = 0 };
    pub const roc_host = ROC_HOST;
    pub const gpa = lib.alloc.allocator;

    pub const output = compile.Output.html;
    /// The ON op's handler word carries `|capture`, samples, `|lock` and `|outside` (EV2,
    /// `Handler.wire`).
    pub const pointer_flags = true;
    pub const gates = GATES;
    pub const sets = SETS;
    pub const debug = DEBUG;
    /// The reactivity counters (RT1a): the check host only (they need `debug`).
    pub const counters = true;
    pub const dev = DEV;
    /// JS turns the check on (`debug_on`, check mode).
    pub const check_default = false;
    pub const style_groups = true;
    /// A mount writes a false boolean hole too: the runtime then knows the element has the
    /// hole and that false is the model's value, which it shows again after an edit that the
    /// element's own handler answered (JF1, B1: a refused checkbox the model never checked).
    pub const mount_writes_false = true;
    pub const hint_shape = ".keeps_items(), on_shape or on_click_shape";
    pub const hint_gate = "each or focus";

    pub inline fn box(m: usize) abi.RocBox {
        return @ptrFromInt(m);
    }
    pub inline fn increfModel(m: usize) void {
        mem.incref(m);
    }
    pub const slice = host_.slice;
    pub fn strOf(s: *const abi.RocStr) []const u8 {
        return host_.slice(s);
    }
    pub inline fn rocStr(key: []const u8) abi.RocStr {
        return StrOps.copied(@intFromPtr(key.ptr), key.len);
    }
    pub inline fn dropStr(s: abi.RocStr) void {
        abi.roc_drop_str(s);
    }
    pub inline fn dropKeys(ks: host_.KeyList) void {
        abi.roc_drop_keys(ks);
    }
    pub const callErased = host_.callErased;
    pub inline fn oom() noreturn {
        trap();
    }
    pub inline fn fail(comptime _: []const u8) noreturn {
        trap();
    }

    pub inline fn lowered(_: host_.RocTemplate) void {}
    /// A freed switch branch (E8): its op list.
    pub fn dropLowered(t: host_.RocTemplate) void {
        t.decref(ROC_HOST);
    }
    pub inline fn opsGen() u32 {
        return ops.GEN;
    }

    pub fn sendTemplate(ti: u32, t: *const E.Tmpl) void {
        ops.op(ops.TEMPLATE);
        ops.push(ti);
        ops.push(@intCast(@intFromPtr(t.html.ptr)));
        ops.push(@intCast(t.html.len));
        ops.push(t.nrefs);
        for (t.refs) |w| ops.push(w);
        if (DEBUG and E.CHECK) {
            var it = lib.urls.attributes(t.html);
            while (it.next()) |a| tellRefused(a.name, a.tag, a.name, a.value);
        }
    }
    pub inline fn clone(ti: u32, base: u32, before: u32) void {
        ops.op(ops.CLONE);
        ops.push(ti);
        ops.push(base);
        ops.push(before);
    }
    pub inline fn writeHole(node: u32, h: *const E.Hole, value: []const u8, flag: bool) void {
        switch (h.kind) {
            HOLE_TEXT => {
                ops.op(ops.TEXT);
                ops.push(node);
                ops.pushInline(value);
            },
            HOLE_ATTR, HOLE_PROP, HOLE_MEDIA => {
                ops.op(switch (h.kind) {
                    HOLE_ATTR => ops.ATTR,
                    HOLE_PROP => ops.PROP,
                    else => ops.MEDIA,
                });
                ops.push(node);
                ops.pushName(h.name);
                ops.pushInline(value);
                if (DEBUG and E.CHECK) tellRefused(host_.slice(h.name), tagOf(h), host_.slice(h.name), value);
            },
            else => {
                ops.op(ops.BOOL);
                ops.push(node);
                ops.pushName(h.name);
                ops.push(@intFromBool(flag));
                if (DEBUG and E.CHECK) tellRefused(host_.slice(h.name), "", host_.slice(h.name), "");
            },
        }
    }
    pub inline fn writeStyle(i: u32, ref: u32, value: *const std.ArrayList(u8)) void {
        ops.op(ops.ATTR);
        ops.push(blk(i).base + ref);
        ops.pushNameBytes("style");
        ops.pushInline(value.items);
    }
    pub inline fn on(i: u32, hd: *const E.Compiler.Handler, k: u32) void {
        ops.op(ops.ON);
        ops.push(blk(i).base + hd.ref);
        // The event alone: write labels may follow it in the op (W2).
        ops.pushNameBytes(hd.name);
        pushHandle(i);
        // The index, with the modifiers in its top six bits (JF4, EV2, `Handler.wire`).
        ops.push(hd.wire(k));
    }
    pub inline fn sub(i: u32, sb: *const E.Compiler.Sub, k: u32) void {
        ops.op(ops.SUB);
        pushHandle(i);
        ops.push(k);
        ops.pushName(sb.kind);
        ops.pushInline(host_.slice(sb.arg));
    }
    pub inline fn unsub(i: u32, k: u32) void {
        ops.op(ops.UNSUB);
        pushHandle(i);
        ops.push(k);
    }
    pub inline fn move(id: u32, before: u32) void {
        ops.op(ops.MOVE);
        ops.push(E.firstNode(id));
        ops.push(E.lastNode(id));
        ops.push(before);
    }
    pub inline fn remove(i: u32) void {
        ops.op(ops.REMOVE);
        pushRange(i);
    }

    /// Animation (docs/ANIMATION_DESIGN.md 4.2 to 4.4): JS runs the phases of the marked
    /// elements of the range and calls `boink_left` when an outro ended.
    pub inline fn intro(i: u32) void {
        ops.op(ops.INTRO);
        pushRange(i);
    }
    pub inline fn leave(i: u32) void {
        ops.op(ops.LEAVE);
        pushHandle(i);
        pushRange(i);
    }
    /// Revival (4.4): leaving block `i` came back; JS cancels its leave and reverses it to the enter phase.
    pub inline fn revive(i: u32) void {
        ops.op(ops.REVIVE);
        pushRange(i);
    }
    /// FLIP (4.5): an each with `animate` is about to insert, remove or move items; JS records
    /// the places of the marked items before `anchor` and plays their moves after the ops.
    pub inline fn flip(anchor: u32) void {
        ops.op(ops.FLIP);
        ops.push(anchor);
    }

    /// A lazy each refreshed (WN3): the runtime (www/runtime.js) sizes its spacers from this
    /// record: the block handle and slot (for `lazy_range` and `lazy_pin`), the anchor node, the
    /// length, the places and the pinned place, the anchor shift, the range subscription, the
    /// options, then the first node of each row of the slot.
    pub fn lazy(r: *const E.LazyOp) void {
        ops.op(ops.LAZY);
        ops.push(13 + @as(u32, @intCast(blk(liveBlock(r.block).?).slots[r.slot].kids.items.len)));
        for ([_]u32{ @truncate(r.block), @intCast(r.block >> 32), r.slot, r.anchor, r.len, r.start, r.end, r.pin, @bitCast(r.shift), r.range, r.initial, r.overscan, r.stripe }) |w| ops.push(w);
        const kids = blk(liveBlock(r.block).?).slots[r.slot].kids.items;
        for (kids) |k| ops.push(E.firstNode(k));
    }

    /// The dev warning (WN): an `{#each}` that is not lazy mounted `n` rows (dev host only).
    pub fn bigEach(i: u32, si: u32, n: u32) void {
        var buf: [160]u8 = undefined;
        const t = std.fmt.bufPrint(&buf, "boink: the {{#each}} of template {d} (slot {d}) mounted {d} rows. Add lazy to mount only the rows in view (GUIDE, Lazy lists).", .{ blk(i).tmpl, si, n }) catch return;
        lib.roc.logPushCopy(@intFromPtr(t.ptr), t.len, lib.roc.LOG_LEVEL_LOG);
    }

    pub inline fn onFree(_: u32) void {}
    /// The start of an await's task (docs/BOINK_TASK_WRITES.md 4.3, AW2): the pending block
    /// `bh` owns it, so a new key or a freed block cancels it and its `io.run!` children
    /// (`taskLive`). Not a child of a running task: a task write or a settle can mount an await.
    pub const startAwait = host_.startAwait;
    /// The timers of the delayed await (RT14, `delayTimer`).
    pub const delayTimer = host_.delayTimer;
    /// A handler's block owns the tasks it starts (5.1). A reply or a task write
    /// starts none, so their blocks do no harm here.
    pub inline fn onWriteFrom(bh: E.Handle) void {
        CUR_OWNER = bh;
    }
    pub inline fn gateReady() bool {
        return BEFORE != 0;
    }
    pub inline fn increfBefore() void {
        mem.incref(BEFORE);
    }
    pub inline fn beforeModel() abi.RocBox {
        return @ptrFromInt(BEFORE);
    }
    /// Before the acts of a handler: its scope gets the replies of the Ctx; a full
    /// write keeps the model before it for the gates.
    pub inline fn actStart(scope: E.Handle, mode: u8) usize {
        CUR_SCOPE = scope;
        keepBefore(mode & (compile.MODE_QUIET | compile.MODE_SHAPE) == 0);
        return lib.alloc.ROC_BYTES;
    }
    pub inline fn actEnd(bytes0: usize) void {
        STAT_WRITE = lib.alloc.ROC_BYTES - bytes0;
    }
    /// No reset of the op list: JS empties it when it applied it (`stat_ops`), so the
    /// ops of task writes that JS did not apply yet stay before these.
    pub inline fn refreshed() void {
        dropBefore();
        STAT_OPS = ops.count();
        if (DEBUG) updateEnd();
    }
    pub inline fn checked() void {
        if (DEBUG and E.CHECK) dbgCapture(true);
    }
};

/// The handle of block `i`: two words, low then high (the high word is below 2^21).
noinline fn pushHandle(i: u32) void {
    const h = handleOf(i);
    ops.push(@truncate(h));
    ops.push(@intCast(h >> 32));
}

/// The node range of block `i`: its first and last node.
noinline fn pushRange(i: u32) void {
    ops.push(E.firstNode(i));
    ops.push(E.lastNode(i));
}

pub const E = lib.engine.Engine(Web);
const blk = E.blk;
const handleOf = E.handleOf;
const liveBlock = E.liveBlock;
const writeFrom = E.writeFrom;
const envArg = E.envArg;
const refreshAll = E.refreshAll;
const say = E.say;
const sayNum = E.sayNum;
const sayQ = E.sayQ;

// ---------------------------------------------------------------------------
// Calls into Roc. Holes, handlers, branches and replies are boxed functions
// that the host calls directly (Template.roc). The host borrows the function.
// The callee consumes its one argument, so the host adds a reference to the
// model when it keeps it. The model is an opaque Box(Model).
// ---------------------------------------------------------------------------

fn startAwait(bh: E.Handle, f: Callable, arg: *CallArg) void {
    const owner = CUR_OWNER;
    const task = CUR_TASK;
    CUR_OWNER = bh;
    CUR_TASK = NONE;
    const sc = if (DEBUG) dbgStartBegin("await") else {};
    callErased(f, @ptrCast(&E.MODEL), arg);
    if (DEBUG) dbgStartEnd(sc);
    CUR_OWNER = owner;
    CUR_TASK = task;
}

/// Call boxed function `f` with the argument at `arg`. The result goes to `ret`.
fn callErased(f: Callable, ret: *anyopaque, arg: *anyopaque) void {
    const payload: *const abi.RocErasedCallablePayload = @ptrCast(@alignCast(f.?));
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(ROC_HOST, @ptrCast(ret), @ptrCast(arg), f.? + abi.roc_erased_callable_capture_offset, null, &ret_desc);
}

// ---------------------------------------------------------------------------
// The model before a full write, for the gates (only the gates hosts). Apps
// without a gate keep no model and pay nothing.
// ---------------------------------------------------------------------------

/// The model before the running full write (0: none). Dropped after the refresh.
var BEFORE: usize = 0;

/// Before a write: keep the model as it is, when a gate can use it.
noinline fn keepBefore(full: bool) void {
    if (!GATES or !full or !E.HAS_GATE or BEFORE != 0) return;
    mem.incref(E.MODEL);
    BEFORE = E.MODEL;
}

noinline fn dropBefore() void {
    if (!GATES or BEFORE == 0) return;
    const b = BEFORE;
    BEFORE = 0;
    abi.roc_drop_model(@ptrFromInt(b));
}

// ---------------------------------------------------------------------------
// Entry points
// ---------------------------------------------------------------------------

pub var STAT_OPS: u32 = 0;
/// Bytes Roc allocated in the last handler or reply call. A write in place
/// allocates almost nothing; a copied model or list shows here.
var STAT_WRITE: usize = 0;

/// Roc allocation calls and requested bytes of the last update (check host): from the
/// start of its handler, reply or task write to the end of its refresh, before the
/// debug check (docs/TEMPLATES_DESIGN.md 12.3). `UPD_ALLOCS` is maxInt between updates.
var STAT_ALLOCS: usize = 0;
var STAT_ALLOC_BYTES: usize = 0;
var UPD_ALLOCS: usize = std.math.maxInt(usize);
var UPD_BYTES: usize = 0;

inline fn updateStart() void {
    UPD_ALLOCS = lib.alloc.ROC_ALLOCS;
    UPD_BYTES = lib.alloc.ROC_BYTES;
}

fn updateEnd() void {
    if (UPD_ALLOCS == std.math.maxInt(usize)) return;
    STAT_ALLOCS = lib.alloc.ROC_ALLOCS - UPD_ALLOCS;
    STAT_ALLOC_BYTES = lib.alloc.ROC_BYTES - UPD_BYTES;
    UPD_ALLOCS = std.math.maxInt(usize);
}

/// Initialise the app with the flags string JS wrote via js_alloc, then mount the view.
/// `hydrate` 1: the mount adopts a server render (a delayed await shows its pending part at
/// once, RT14).
export fn start(flags_ptr: usize, flags_len: usize, hydrate: u32) void {
    E.HYDRATE = hydrate != 0;
    lib.canary.writeStackCanary();
    lib.roc.LOG_CRASH = true;
    if (DEBUG) E.DBG_EVENT = "init";
    E.MODEL = @intFromPtr(abi.roc_init(StrOps.fromParts(flags_ptr, flags_len)));
    if (DEBUG) keepLoad();
    const root = E.addTemplates(abi.roc_view());
    ops.reset();
    E.EPOCH = 1;
    E.STAT_CALLS = 0;
    E.STAT_KEYS = 0;
    _ = E.mountBlock(root, NONE, .root, "", 0, NONE);
    STAT_OPS = ops.count();
    if (DEBUG and E.CHECK) dbgCapture(true);
}

/// The answer of `run_job`, `service` and `lane_run`: [box, bytes ptr, bytes len, more words
/// of `service`]. `run_job` gives the address of word 1.
var OUT: [14]u32 = undefined;
/// The bytes of the last answer of those entries: JS copies them before the next call, which
/// frees them.
var LAST: Bytes = Bytes.empty();

/// The start of each of those entries: the canary (the allocator checks the stack against it),
/// crashes to the log, and the bytes of the answer before are freed.
noinline fn enter() void {
    lib.canary.writeStackCanary();
    lib.roc.LOG_CRASH = true;
    drop(LAST);
    LAST = Bytes.empty();
}

/// `l` is the answer: words 1 and 2 of `OUT`.
noinline fn give(l: Bytes) void {
    LAST = l;
    const out = l.items();
    OUT[1] = word(out.ptr);
    OUT[2] = @intCast(out.len);
}

/// A `core.Worker` job (design 7.4), in a lane's own instance that never ran `start` (the
/// allocator starts itself) and that the lane keeps (www/jobs.js): Roc takes the input, and the
/// answer of the job before is freed here. The canary comes first: the allocator checks the stack
/// against it. The answer: [1, ptr, len] of the job's own output list, or [0, ptr, len] of why it
/// failed; the status is out of band, so JS copies the output once (perf-010 P13).
export fn run_job(ptr: usize, len: usize) *const [3]u32 {
    enter();
    const r = abi.roc_job(bytesFrom(ptr, len));
    const ok = r.tag == .Ok;
    if (ok) give(r.payload_ok()) else {
        const why = r.payload_err();
        give(Bytes.fromSlice(why.asSlice(), ROC_HOST));
        why.decref(ROC_HOST);
    }
    OUT[0] = @intFromBool(ok);
    return OUT[0..3];
}

/// A `core.Worker` service (jobs.js), in a worker's own instance that the host keeps and that
/// never ran `start`. `run` 0: start, the bytes are the name, a 0 byte and the start bytes, and
/// a box of 0 back means the start failed (the bytes are why). `run` 1 (never a box): the join
/// of the fork in progress, with its results in chunk order. Else one step: `run` is consumed
/// and the next one comes back with the answer. A turn can give a fork in place of an answer:
/// JS runs its chunks here or on lanes (`fork_run`), then calls the join. The answer: [run box
/// (0: none), bytes ptr, bytes len, 0]; for a fork [0, 0, 0, 1, chunks n, the chunk table (n
/// lists of 3 words), kernel, stamp low, stamp high, consts ptr, consts len, shared ptr, shared
/// len, service index].
export fn service(run: usize, ptr: usize, len: usize) *const [14]u32 {
    enter();
    // The check host counts the Roc allocations of the call (`stat_allocs`, perf-010 T4); the
    // input list was made before it.
    if (DEBUG) updateStart();
    defer if (DEBUG) updateEnd();
    const f = FORK;
    const t = if (run == 1) join: {
        drop(f.consts);
        break :join abi.roc_fork_join(@ptrFromInt(f.join), f.results, f.shared);
    } else step: {
        var arg: abi.Service_for_hostArg0Result = undefined;
        arg.tag = if (run == 0) .Err else .Ok;
        if (run != 0) @as(*usize, @ptrCast(@alignCast(&arg.payload))).* = run;
        break :step abi.roc_service(arg, bytesFrom(ptr, len));
    };
    if (run == 0) SERVICE_INDEX = t.service;
    // A fork: the chunks are moved out of their list into `results` (a reference for each item,
    // then the outer list goes with its reference to each). 0 copies.
    const n = t.chunks.len();
    var results = Outer.empty();
    if (t.join.tag == .Ok) {
        results = Outer.allocate(n, ROC_HOST);
        for (t.chunks.items(), 0..) |c, i| {
            keep(c);
            results.elements_ptr.?[i] = c;
        }
    }
    t.chunks.deinit(ROC_HOST);
    if (t.join.tag != .Ok) {
        drop(t.consts);
        drop(t.shared);
        give(t.answer);
        OUT[0] = if (t.run.tag == .Ok) word(t.run.payload_ok()) else 0;
        OUT[3] = 0;
        return &OUT;
    }
    drop(t.answer);
    FORK = .{ .join = @intFromPtr(t.join.payload_ok()), .results = results, .consts = t.consts, .shared = t.shared, .kernel = t.kernel };
    const c = t.consts.items();
    const s = t.shared.items();
    OUT = .{ 0, 0, 0, 1, @intCast(n), if (results.elements_ptr) |e| word(e) else 0, t.kernel, @truncate(t.stamp), @truncate(t.stamp >> 32), word(c.ptr), @intCast(c.len), word(s.ptr), @intCast(s.len), SERVICE_INDEX };
    return &OUT;
}

/// The index of the service of this instance in `main.services` (from its start).
var SERVICE_INDEX: u32 = 0;
/// The lane of the forks of this instance: its `Lane` box (0: none). JS asks for a new one
/// (`fork_run` mode 1) when the kernel or the stamp changes.
var LANE: usize = 0;
/// The fork in progress (docs/design/perf/worker-fork-join.md 8.2): the chunks were moved into
/// `results`, and slot `i` holds chunk `i` until its result takes its place.
var FORK: struct { join: usize = 0, results: Outer = undefined, consts: Bytes = undefined, shared: Bytes = undefined, kernel: u32 = 0 } = .{};

const LaneTry = @typeInfo(@TypeOf(abi.roc_kernel)).@"fn".param_types[2].?;
const Outer = @typeInfo(@TypeOf(abi.roc_fork_join)).@"fn".param_types[1].?;
const Bytes = abi.RocListWith(u8, false);

fn laneArg(box: usize) LaneTry {
    var a: LaneTry = undefined;
    a.tag = if (box == 0) .Err else .Ok;
    if (box != 0) @as(*usize, @ptrCast(@alignCast(&a.payload))).* = box;
    return a;
}

/// Out of line: a drop or a keep of a byte list is one call.
noinline fn drop(l: Bytes) void {
    l.decref(ROC_HOST);
}

noinline fn keep(l: Bytes) void {
    l.incref(1);
}

/// Drop a `Lane` box (0: none).
noinline fn dropLane(box: usize) void {
    if (box != 0) laneArg(box).decref(ROC_HOST);
}

fn word(p: anytype) u32 {
    return @intCast(@intFromPtr(p));
}

/// One `roc_kernel` call: `box` 0 runs the setup on `bytes` (the constant bytes) and gives the
/// new `Lane` box; else one chunk on `box` (consumed) with `bytes` (the shared bytes) gives the
/// next box, and the result in place of the chunk. Both lists are taken.
noinline fn kernelCall(svc: u32, kernel: u32, box: usize, bytes: *const Bytes, chunk: *Bytes) usize {
    const r = abi.roc_kernel(svc, kernel, laneArg(box), bytes.*, chunk.*);
    if (r._0.tag != .Ok) {
        const m = "no lane";
        ROC_HOST.roc_crashed(ROC_HOST, m.ptr, m.len);
        unreachable;
    }
    chunk.* = r._1;
    return @intFromPtr(r._0.payload_ok());
}

/// Chunk `i` of the fork in progress. `mode` 0: run it on this instance's lane, in place of the
/// chunk (0 copies); `mode` 1 (a new kernel or stamp, or shuffle mode) makes the lane again from
/// the constant bytes first. `mode` 2: its result from a lane (a js_alloc block, which the slot
/// takes) in place of the chunk.
export fn fork_run(i: usize, mode: u32, ptr: usize, len: usize) void {
    const f = &FORK;
    const slot = &f.results.elements_ptr.?[i];
    if (mode == 2) {
        drop(slot.*);
        slot.* = bytesFrom(ptr, len);
        return;
    }
    if (mode == 1 or LANE == 0) {
        dropLane(LANE);
        LANE = 0;
        keep(f.consts);
        var none = Bytes.empty();
        LANE = kernelCall(SERVICE_INDEX, f.kernel, 0, &f.consts, &none);
    }
    keep(f.shared);
    const box = LANE;
    LANE = 0;
    LANE = kernelCall(SERVICE_INDEX, f.kernel, box, &f.shared, slot);
}

/// A fork chunk in a lane's kept instance (www/jobs.js). `box` 0: the setup of kernel `kernel`
/// of service `svc` on the constant bytes `sp`, `sl` (a js_alloc block, taken), and the new
/// `Lane` box back. Else one chunk `cp`, `cl` (taken) on `box` (consumed; the next comes back)
/// with the shared bytes, which the lane keeps for the chunks of its fork. `svc` maxInt: drop
/// `box` (not 0) and kept shared bytes (`sl` not 0). The answer: [lane box, result ptr, result
/// len].
export fn lane_run(svc: u32, kernel: u32, box: usize, sp: usize, sl: usize, cp: usize, cl: usize) *const [3]u32 {
    enter();
    const bytes = bytesFrom(sp, sl);
    if (svc == std.math.maxInt(u32)) {
        dropLane(box);
        drop(bytes);
        return OUT[0..3];
    }
    if (box != 0) keep(bytes);
    var chunk = bytesFrom(cp, cl);
    OUT[0] = @intCast(kernelCall(svc, kernel, box, &bytes, &chunk));
    give(chunk);
    return OUT[0..3];
}

// ---------------------------------------------------------------------------
// The frame loop of `main.game` (core `Frame`, docs/design/gpu-game-design.md 4.4), run by
// www/game.js. Only `roc_game` sets `boink_game`, and only an app with a `game` calls it
// (main.roc `init_for_host!`), so the loop code is not in the wasm of another app: it pays
// the `frame` stub alone. `export` keeps the pointer opaque to the optimizer.
// ---------------------------------------------------------------------------

export var boink_game: ?*const fn (usize) callconv(.c) usize = null;

/// JS calls the loop (www/game.js): 0 for an app with no `game`, else `gameCall(p)`.
export fn frame(p: usize) usize {
    const f = boink_game orelse return 0;
    // A turn of the loop counts as an update (`stat_allocs`, check host).
    if (DEBUG and p > 1) {
        updateStart();
        defer updateEnd();
        return f(p);
    }
    return f(p);
}

export fn roc_game(mark: RocStr) callconv(.c) void {
    mark.decref(ROC_HOST);
    boink_game = &gameCall;
}

/// `roc_frame_spec`, kept for the life of the instance (JS reads the surface name in it).
var GAME_SPEC: abi.__AnonStruct_7671c1f55cb118a9 = undefined;
/// The command list of the last turn: JS replays it before the next call, which frees it.
var GAME_CMDS: abi.RocListWith(u8, false) = .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
/// The words that `gameCall` gives JS, and the refresh number when the loop went idle.
var GAME_OUT: [5]u32 = undefined;
var GAME_EPOCH: u32 = 0;
/// The frame counters (check host, hostlib/framestats.zig): `stat_all(18 + k)`, `(100)` zeroes them.
var STATS: lib.framestats.Stats = .{};

/// The heap parts of the model after each turn (check host, perf-010 T5): `stat_list(k)`.
var WATCH: lib.framestats.Watch = .{};

/// The model's box and each allocation that a word of it points to, but the command list
/// `cmds` (the host holds it too).
fn watchModel(cmds: usize) void {
    var parts: [lib.framestats.max_parts]lib.framestats.Part = undefined;
    var n: usize = 0;
    const box = heapSpan(E.MODEL);
    if (box != 0) {
        parts[0] = .{ .ptr = E.MODEL, .cap = mem.rdUsize(box + 12), .refs = refcount(E.MODEL) };
        n = 1;
        for (wordsOf(E.MODEL)) |w| {
            const c = pointerOf(w);
            const span = heapSpan(c);
            if (span == 0 or c == cmds or n == parts.len) continue;
            parts[n] = .{ .ptr = c, .cap = mem.rdUsize(span + 12), .refs = refcount(c) };
            n += 1;
        }
    }
    WATCH.turn(parts[0..n]);
}

/// The list `old` (a js_alloc block, consumed; empty: no block) with `more` at its end; an empty
/// list has no contract word, so it gets one. Check host.
fn appended(old: abi.RocListWith(u8, false), more: []const u8) abi.RocListWith(u8, false) {
    const s = old.items();
    const head = if (s.len == 0) 4 else s.len;
    const p = lib.alloc.allocOrTrap(4 + head + more.len, 4);
    mem.wr32(p, 1);
    if (s.len == 0) mem.wr32(p + 4, 1) else {
        mem.copyBytes(p + 4, @intFromPtr(s.ptr), s.len);
        lib.alloc.hostDealloc(@intFromPtr(s.ptr) - 4);
    }
    mem.copyBytes(p + 4 + head, @intFromPtr(more.ptr), more.len);
    return bytesFrom(p + 4, head + more.len);
}

/// p 0: the spec, as [surface ptr, surface len]. p 1: 1 when an update ran since the last
/// turn (an idle loop starts again). Else p is the address of 10 words, [ptr, len] of the
/// js_alloc blocks of `fixed`, `events`, `readbacks` and `mail`, then the ns that the last call
/// took (2 words, for the `FrameStats` report): one turn. The call takes the last three lists
/// ([0, 0]: an empty list). `fixed` stays JS's block.
/// The answer: [commands ptr, commands len, 1 Continue or 0 Idle, on_arrival, 1 when there are
/// ops to apply (a labeled refresh) or a report to read].
fn gameCall(p: usize) callconv(.c) usize {
    if (p == 0) {
        GAME_SPEC = abi.roc_frame_spec();
        E.frameInit(slice(&GAME_SPEC.spec.at));
        for (GAME_SPEC.spec.labels.items()) |*l| E.frameLabel(slice(l));
        const name = slice(&GAME_SPEC.spec.surface);
        GAME_OUT[0] = @intCast(@intFromPtr(name.ptr));
        GAME_OUT[1] = @intCast(name.len);
        return @intFromPtr(&GAME_OUT);
    }
    if (p == 1) return @intFromBool(GAME_EPOCH != E.EPOCH);
    const w: [*]const u32 = @ptrFromInt(p);
    GAME_CMDS.decref(ROC_HOST);
    const fixed = bytesFrom(w[0], w[1]);
    // JS keeps the block of `fixed` for the life of the loop and writes it before each turn, so
    // Roc gets it as constant data (refcount 0): it never writes or frees it. `Frame.decode` takes
    // numbers out of it, so no app can hold it after the call.
    mem.wrUsize(w[0] - 4, 0);
    // Words 4 and 5 of `fixed`: `now_ns`. The call takes the list, so read it first.
    const now = mem.rdUsize(@intFromPtr(fixed.elements_ptr) + 16) | @as(u64, mem.rdUsize(@intFromPtr(fixed.elements_ptr) + 20)) << 32;
    var events = bytesFrom(w[2], w[3]);
    const readbacks = bytesFrom(w[4], w[5]);
    const mail = bytesFrom(w[6], w[7]);
    const counted = DEBUG and E.CHECK;
    var allocs: usize = 0;
    var bytes: usize = 0;
    if (counted) {
        // Word 13 of `fixed`: the arrival number (0: a vsync turn).
        STATS.cpu_ns = w[8] | @as(u64, w[9]) << 32;
        STATS.given(mem.rdUsize(@intFromPtr(fixed.elements_ptr) + 52) != 0, readbacks.items(), events.items());
        if (STATS.report()) |rec| events = appended(events, &rec);
        allocs = lib.alloc.ROC_ALLOCS;
        bytes = lib.alloc.ROC_BYTES;
    }
    const r = abi.roc_frame(@ptrFromInt(E.MODEL), .{ .fixed = fixed, .events = events, .readbacks = readbacks, .mail = mail });
    E.MODEL = @intFromPtr(r.model);
    GAME_CMDS = r.out.commands;
    const c = r.out.commands.items();
    if (counted) {
        const holders = if (c.len > 0) refcount(lib.framestats.allocation(@intFromPtr(c.ptr), r.out.commands.capacity_or_alloc_ptr)) else 0;
        STATS.done(lib.alloc.ROC_ALLOCS - allocs, lib.alloc.ROC_BYTES - bytes, c.len, @intFromPtr(c.ptr), r.out.commands.capacity_or_alloc_ptr, holders);
        watchModel(if (c.len > 0) lib.framestats.allocation(@intFromPtr(c.ptr), r.out.commands.capacity_or_alloc_ptr) else 0);
        // After each frame, as after an action (design 4.7); `GAME_CMDS` is a holder of the host's.
        // The walk of a large model takes milliseconds, so a turn has only the quick look. A refresh
        // walks, and so does every 60th turn with nothing to show (engine.zig `frameCheck`).
        dbgCapture(false);
    }
    // The counters of the update end here: the refresh below is not part of the frame's.
    if (DEBUG) updateEnd();
    const drew = E.frameTurn(r.out.changed, now, GAME_SPEC.spec.ui_every_ns, r.out.run != .@"continue");
    if (counted and drew) STATS.refreshed();
    const told = counted and E.REPORT.items.len > 0;
    GAME_EPOCH = E.EPOCH;
    GAME_OUT = .{ @intCast(@intFromPtr(c.ptr)), @intCast(c.len), @intFromBool(r.out.run != .idle), @intFromBool(r.out.on_arrival), @intFromBool(drew or told) };
    return @intFromPtr(&GAME_OUT);
}

/// A block handle from JS: its low and high words (runtime.js `two`).
inline fn handle(lo: u32, hi: u32) E.Handle {
    return @as(E.Handle, hi) << 32 | lo;
}

/// Run handler `n` of block handle `lo`, `hi` with the event data JS wrote via js_alloc.
/// Returns 1 when there are ops to apply.
export fn dispatch(lo: u32, hi: u32, n: u32, ptr: usize, len: usize) u32 {
    return runAct(handle(lo, hi), n, ptr, len, false);
}

/// Run subscription `si` of block handle `lo`, `hi`, as `dispatch` runs a handler.
export fn fire(lo: u32, hi: u32, si: u32, ptr: usize, len: usize) u32 {
    return runAct(handle(lo, hi), si, ptr, len, true);
}

/// The outro of leaving block handle `lo`, `hi` ended (JS, after a LEAVE op;
/// docs/ANIMATION_DESIGN.md 4.2): its nodes go and the engine frees it. Returns 1 when there
/// are ops to apply (0: the block is gone already, with a block around it).
export fn boink_left(lo: u32, hi: u32) u32 {
    if (!E.left(handle(lo, hi))) return 0;
    E.STAT_CALLS = 0;
    STAT_OPS = ops.count();
    return 1;
}

/// The add-on moves lazy slot `si` of block handle `lo`, `hi` to places `[first, end)` (a
/// scroll, a resize, its first measure; `view` is the place of the first row in view): the
/// engine mounts and unmounts rows as a window move and writes a LAZY record. Returns 1 (ops to apply).
fn lazy_range(lo: u32, hi: u32, si: u32, first: u32, end: u32, view: u32) callconv(.c) u32 {
    if (DEBUG) updateStart();
    E.lazyRange(handle(lo, hi), si, first, end, view);
    return 1;
}

/// The row of lazy slot `si` of block handle `lo`, `hi` that holds the focus is its kid number
/// `kid` (NONE: none): it stays mounted out of the places.
fn lazy_pin(lo: u32, hi: u32, si: u32, kid: u32) callconv(.c) u32 {
    const bh = handle(lo, hi);
    const i = liveBlock(bh) orelse return 0;
    const kids = blk(i).slots[si].kids.items;
    if (DEBUG) updateStart();
    E.lazyPin(bh, si, if (kid < kids.len) handleOf(kids[kid]) else E.NO_HANDLE);
    return 1;
}

/// The place of the row with key `key` (JS wrote it via js_alloc) in the list that lazy slot
/// `si` of block handle `lo`, `hi` shows, or NONE (`Ctx.scroll_to!` with `Key`).
fn lazy_find(lo: u32, hi: u32, si: u32, ptr: usize, len: usize) callconv(.c) u32 {
    const k = StrOps.fromParts(ptr, len);
    defer abi.roc_drop_str(k);
    return E.lazyFind(handle(lo, hi), si, slice(&k)) orelse NONE;
}

comptime {
    @export(&lazy_range, .{ .name = "lazy_range" });
    @export(&lazy_pin, .{ .name = "lazy_pin" });
    @export(&lazy_find, .{ .name = "lazy_find" });
}

fn runAct(bh: E.Handle, n: u32, ptr: usize, len: usize, sub: bool) u32 {
    const ev = StrOps.fromParts(ptr, len);
    const i = liveBlock(bh) orelse {
        abi.roc_drop_str(ev);
        return 0;
    };
    if (DEBUG) updateStart();
    // A task node (an effect, a load; not a handler with the name "task") starts its task as an await does (EF4d).
    const node = DEBUG and sub and n < E.tmpl(blk(i).tmpl).subs.len and std.mem.eql(u8, slice(E.tmpl(blk(i).tmpl).subs[n].kind), "task");
    var sc: StartCheck = undefined;
    if (DEBUG and node) sc = dbgStartBegin("task");
    E.runActs(i, n, ev, sub);
    if (DEBUG and node) dbgStartEnd(sc);
    return 1;
}

// ---------------------------------------------------------------------------
// Effects (docs/BOINK_SIGNALS.md, 7). Each hosted function of
// platforms/web/Host.roc writes one entry to the effect queue. JS runs
// it and, for an effect with a reply, calls the `reply_*` export of its payload
// type. The reply carries the handle of the block that started it, so it is
// dropped when that block is gone.
// Entry: code, then fields. A string or bytes field is inline (length, words).
//   TIMER 3: id, key, ms lo, hi | CANCEL 4: key, scope (the key table of the handler)
//   CALL 5: id, kind, num lo, hi, text, bytes (a `Ctx.Effect` `Call`; 1, 2, 6 and 7 are free)
//   LOG 8, NAVIGATE 9, PUSH_URL 10, REPLACE_URL 11: text
//   PORT 12: name, value | SHOW_MODAL 13, CLOSE_MODAL 14: selector
//   TASK 15: id, starter (a direct-style task; the task that started it, or NONE)
//   DEFER 16: id, task (an `Io.defer!` write of the task, a `task` reply)
//   SPAWN 17: id, parent (a `Task.spawn!` child of the running task; pf.Task)
//   WROTE 18: (a task wrote the model: tasks in `when!` look again, also when the
//   write changed no DOM)
// ---------------------------------------------------------------------------

const E_TIMER: u32 = 3;
const E_CANCEL: u32 = 4;
const E_CALL: u32 = 5;
const E_LOG: u32 = 8;
const E_PORT: u32 = 12;
const E_SHOW_MODAL: u32 = 13;
const E_CLOSE_MODAL: u32 = 14;
const E_TASK: u32 = 15;
const E_DEFER: u32 = 16;
const E_SPAWN: u32 = 17;
const E_WROTE: u32 = 18;

/// The payload type of a reply. Each one has its own argument record.
/// `call`: the answer of a `Call` (status, number, text, bytes); `task_fn`: a
/// direct-style task that did not run yet; `task`: the reply it gave (its end write);
/// `deferred`: an `io.defer!` write, applied when its scope ends (R8).
/// `delay`: the timer of a delayed await (RT14), whose reply is the engine's (`delayTimer`).
const ReplyKind = enum(u8) { time, call, task_fn, task, deferred, delay };
/// A task also has an owner (its block, or NO_HANDLE once canceled: then its waits
/// give status 2 and its writes are dropped), and `io` once it read or wrote the model.
/// `deps`: the write set of the handler that started it (`E.ACT_DEPS`, paths, or its
/// writer list, `Compiler.writerSet`), made a mask when the reply is applied (a host with
/// sets; nothing on the others). A task's child keeps its parent's. `root`: a task of
/// `Ctx.root` (F4): the root block owns it, its key table is the root's (anchor 0), and
/// it runs when its block went before it started; its children and the tasks it starts
/// are root tasks too. `quiet`: a reply of a `Cmd` (`Io` kind 66, `QUIET_NEXT`): when it is
/// due the host drops it, with no call and no refresh (docs/EFFECT_DESIGN.md 6).
const Deps = if (SETS) u64 else void;
const ALL_DEPS: Deps = if (SETS) std.math.maxInt(u64) else {};
const Reply = struct { block: E.Handle, f: Callable, kind: ReplyKind, owner: E.Handle = E.NO_HANDLE, io: bool = false, root: bool = false, quiet: bool = false, deps: Deps = ALL_DEPS };
var REPLIES: std.ArrayList(Reply) = .empty;
var FREE_REPLIES: std.ArrayList(u32) = .empty;
var EFFECTS = lib.wordbuf.WordBuf{};
var STAT_DROPPED: u32 = 0;

const HeaderList = abi.RocList(abi.__AnonStruct_82a96c5d55d63488);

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

/// Keep a reply and push the head of its entry: code, reply id. Returns the id.
fn eReply(code: u32, block: E.Handle, f: Callable, kind: ReplyKind) u32 {
    // A reply or task started while a task runs (a child) keeps the task's set: the writers
    // it captures name the task's writer list (docs/BOINK_TASK_WRITES.md R5).
    const r = Reply{ .block = block, .f = f, .kind = kind, .quiet = QUIET_NEXT, .deps = if (SETS) (if (CUR_TASK != NONE) REPLIES.items[CUR_TASK].deps else E.ACT_DEPS) else {} };
    QUIET_NEXT = false;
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

export fn roc_timer(block: u64, key: RocStr, ms: u64, f: Callable) callconv(.c) void {
    _ = eReply(E_TIMER, block, f, .time);
    eStr(key);
    eU64(ms);
}

export fn roc_cancel(key: RocStr) callconv(.c) void {
    epush(E_CANCEL);
    eStr(key);
    eU64(CUR_SCOPE);
}

/// A `Ctx.Effect` `Call` (docs/gpu/DESIGN.md 5.3): JS answers it by kind with `reply_call`.
export fn roc_call(block: u64, kind: u32, num: u64, text: RocStr, bytes: abi.RocListWith(u8, false), f: Callable) callconv(.c) void {
    _ = eReply(E_CALL, block, f, .call);
    epush(kind);
    eU64(num);
    eStr(text);
    eBytes(bytes.items());
    bytes.decref(ROC_HOST);
}

fn eText(code: u32, s: RocStr) void {
    epush(code);
    eStr(s);
}

export fn roc_log(s: RocStr) callconv(.c) void {
    eText(E_LOG, s);
}
export fn roc_port(name: RocStr, value: RocStr) callconv(.c) void {
    eText(E_PORT, name);
    eStr(value);
}
/// An edit report (`Ctx.say!` kind 10, W5): the engine keeps it for the refresh.
export fn roc_edit(op: RocStr, nums: RocStr) callconv(.c) void {
    if (SETS) E.addEdit(slice(&op), slice(&nums));
    op.decref(ROC_HOST);
    nums.decref(ROC_HOST);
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

/// After a trap in a task (a wasm trap, a Roc crash), TASK_TOP is still set and the stack
/// pointer is still where the task stopped, below TOP, until JS calls `task_abort` in a later
/// promise job (TW1). Tasks do not nest: no import calls `run_task`, and a resume runs from
/// the job queue with no wasm frame under it. So TASK_TOP set when a task starts or resumes
/// means that a task trapped, and it is the idle stack pointer: give the stack back here.
/// Else a task that resumes before the abort fails the check in `waitEnd`, and one that
/// starts before it runs below TOP and keeps the stack pointer there after the abort, so
/// every task that waited from before traps at its resume.
inline fn idleStack() void {
    if (TASK_TOP != 0) setSP(TASK_TOP);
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
    idleStack();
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
// `effect` key) or when JS cancels it by key (`task_cancel`; the key tables are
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
var CUR_OWNER: E.Handle = 0;
/// The scope of the handler that runs now (`runAct`): the key table of `ctx.cancel!`.
var CUR_SCOPE: E.Handle = 0;
/// `Io` tasks that read or wrote the model and did not end (check host). They can hold
/// model parts on their saved stacks, so the capture check waits until there are none.
var IO_TASKS: u32 = 0;

/// `Ctx.root` (F4, `Io` kind 65): the next task started is a root task.
var ROOT_NEXT: bool = false;
/// `Ctx.top` (kind 65 with a text): the next task also reads and writes at the root block.
var TOP_NEXT: bool = false;
/// `Cmd` (`Io` kind 66, `say!` kind 15): the next reply kept is quiet (`Reply.quiet`).
var QUIET_NEXT: bool = false;

export fn roc_task(block_: u64, f: Callable) callconv(.c) void {
    const block: u64 = if (TOP_NEXT) 0 else block_;
    TOP_NEXT = false;
    var owner = CUR_OWNER;
    var root = ROOT_NEXT;
    ROOT_NEXT = false;
    if (CUR_TASK != NONE) {
        // R6: a canceled task starts nothing. A task's child belongs to the task's owner.
        if (!taskLive(CUR_TASK)) {
            abi.decrefErasedCallable(f, ROC_HOST);
            return;
        }
        owner = REPLIES.items[CUR_TASK].owner;
        root = root or REPLIES.items[CUR_TASK].root;
    }
    const id = eReply(E_TASK, block, f, .task_fn);
    REPLIES.items[id].owner = if (root) 0 else owner;
    REPLIES.items[id].root = root;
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
    REPLIES.items[id].root = r.root;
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
    return o != E.NO_HANDLE and liveBlock(o) != null;
}

/// JS asks or tells about task `id` (one export, so an app pays one entry). op 0:
/// 1 while it is not canceled (JS aborts the wait of one that is); 1: cancel it (a
/// key; its next wait gives status 2); 2: its anchor, the block of its key table (0, the
/// root's, for a root task and outside a task). A number, so op 2 gives the whole handle.
export fn task_ctl(id: u32, op: u32) f64 {
    if (id >= REPLIES.items.len or REPLIES.items[id].f == null) return 0;
    const r = &REPLIES.items[id];
    switch (op) {
        1 => r.owner = E.NO_HANDLE,
        2 => return @floatFromInt(if (r.root) 0 else r.block),
        else => {},
    }
    return @floatFromInt(@intFromBool(taskLive(id)));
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
/// only reads. The bits from 8 up are a writer tag (core `Writer`): the write, or the
/// defer, has the set of that writer of the task (`Compiler.writerSet`, X2b). Gives
/// the model after it and the env of the task's block now (none
/// once the block is gone: a read through an `each` item then traps in the task,
/// "stale each index"; it was canceled, so JS ends it quietly; R9 on the web).
export fn roc_access(tagged: u32, f: Callable) callconv(.c) TaskArg {
    const id = CUR_TASK;
    if (id == NONE) trap(); // an `Io` call outside a task
    const mode = tagged & 0xff;
    const deps: Deps = if (SETS) E.Compiler.writerSet(REPLIES.items[id].deps, tagged >> 8) else {};
    if (DEBUG and !REPLIES.items[id].io) {
        REPLIES.items[id].io = true;
        IO_TASKS += 1;
    }
    // A root task (`Ctx.root`) that reads or writes its part after the part went: the write
    // is dropped and the task is canceled here, so the stale read of an `each` item that
    // may follow ends it quietly (R9 on the web), as it ends a canceled task.
    if (REPLIES.items[id].root and liveBlock(REPLIES.items[id].block) == null) REPLIES.items[id].owner = E.NO_HANDLE;
    if (mode == 0 and taskLive(id)) {
        if (liveBlock(REPLIES.items[id].block)) |i| {
            writeFrom(i);
            var arg = TaskArg{ .model = @ptrFromInt(E.MODEL), .env = envArg() };
            applyReply(f, &arg, deps);
            epush(E_WROTE);
        } else abi.decrefErasedCallable(f, ROC_HOST);
    } else if (mode == 1) {
        const d = eReply(E_DEFER, REPLIES.items[id].block, f, .deferred);
        REPLIES.items[d].deps = deps;
        epush(id);
    } else abi.decrefErasedCallable(f, ROC_HOST);
    // The env of the block now (the write may have moved or freed it).
    if (liveBlock(REPLIES.items[id].block)) |i| writeFrom(i) else {
        E.ENV.clearRetainingCapacity();
        E.ENV_OK = false;
    }
    mem.incref(E.MODEL);
    return .{ .model = @ptrFromInt(E.MODEL), .env = envArg() };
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
/// mode probe 0, random bytes 4, now 5, stdin 10, print 11, cancel a key 12, task error 14, exit 15,
/// take a key 17, monotonic 18, network probe 19, WebSocket send 21, 22, close 25,
/// buffered amount 28, scope open 62. `NO_WAIT_HI` bit k: `Io` kind 64 + k (wait kind
/// 164 + k): cancel a child 64 (`Fut.cancel!`) and the root owner 65 (`Ctx.root`), both
/// done here (JS answers 3), storage 70 to 76 (77 waits), save 82, release 83, file URL 84 (one u128
/// mask made examples/shared_l3 575 B bigger).
const NO_WAIT: u64 = 1 << 0 | 1 << 4 | 1 << 5 | 1 << 10 | 1 << 11 | 1 << 12 | 1 << 14 | 1 << 15 | 1 << 17 | 1 << 18 | 1 << 19 | 1 << 21 | 1 << 22 | 1 << 25 | 1 << 28 | 1 << 62;
const NO_WAIT_HI: u32 = 3 | 0x7f << 6 | 7 << 18;
/// Bit k: `Io` kind 127 + k, a kind of an add-on.
const NO_WAIT_ADDONS: u32 = 1 | 1 << 13 | 1 << 15 | 1 << 20 | 1 << 24 | 1 << 28 | 1 << 29;

fn noWait(kind: u32) bool {
    const k = kind -% 100;
    if (k < 64) return NO_WAIT >> @intCast(k) & 1 != 0;
    // GPU free 127, Worker submit 140, cancel 142 and service close 151 (docs/design/gpu-worker-design.md 6.5),
    // `Asset.close!` 147, `Audio.free!` 155 and `send!` 156.
    if (k >= 127 and k < 159) return NO_WAIT_ADDONS >> @intCast(k - 127) & 1 != 0;
    // Announce 188 (core `Os.announce!`), JS handle free 231 and stream stop 234 (core `Js`).
    if (k == 188 or k == 231 or k == 234) return true;
    return k < 96 and NO_WAIT_HI >> @intCast(k - 64) & 1 != 0;
}

export fn roc_wait(kind: u32, num: u64, a: RocStr, b: RocStr, c: abi.RocListWith(u8, false)) callconv(.c) AwaitRet {
    const as = slice(&a);
    const bs = slice(&b);
    const cs = c.items();
    const task = CUR_TASK;
    if (kind == 166) {
        QUIET_NEXT = true;
        a.decref(ROC_HOST);
        b.decref(ROC_HOST);
        c.decref(ROC_HOST);
        return .{ .status = 200, .body = bytesFrom(0, 0) };
    }
    if (noWait(kind)) {
        if (kind == 165) {
            ROOT_NEXT = true;
            TOP_NEXT = as.len > 0;
        }
        // `Fut.cancel!` (kind 64): the child is canceled here; the next update (a WROTE effect
        // asks for one) aborts its wait, and its scopes cancel its own children as it unwinds.
        if (kind == 164) {
            _ = task_ctl(@truncate(num), 1);
            epush(E_WROTE);
        }
        var out = [2]u32{ 0, 0 };
        if (DEBUG) IN_IO = true;
        const status = js_io(kind, @floatFromInt(num), @intFromPtr(as.ptr), as.len, @intFromPtr(cs.ptr), cs.len, @intFromPtr(&out), task);
        if (DEBUG) IN_IO = false;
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
    if (DEBUG and IN_IO) nestedTask();
    idleStack();
    TASK_TOP = getSP();
    const ok = @call(.never_inline, runTask, .{id});
    TASK_TOP = 0;
    return ok;
}

/// Check host: true during a `js_io` call, the one import that runs JS under the frames of a
/// running task (`js_wait` runs after `waitBegin`, with the stack given back; every other
/// import throws). `idleStack` holds only while no task starts there (TW1).
var IN_IO: bool = false;

/// Check host: a task started inside a `js_io` call, under the frames of the task that made
/// it. `idleStack` would set the stack pointer above those frames; trap with a message.
noinline fn nestedTask() noreturn {
    const msg = "boink: a task started inside an Io call of a running task (tasks do not nest, TW1)";
    lib.roc.logPushCopy(@intFromPtr(msg), msg.len, lib.roc.LOG_LEVEL_LOG);
    trap();
}

fn runTask(id: u32) u32 {
    if (id >= REPLIES.items.len) trap();
    const r = REPLIES.items[id];
    if (r.f == null or r.kind != .task_fn) trap();
    // A root task runs also when its block went (its writes through it are dropped).
    if (!r.root and liveBlock(r.block) == null) {
        drop_reply(id);
        STAT_DROPPED += 1;
        return 0;
    }
    // The task's U32 argument (unused by main.roc).
    var arg: u32 = E.indexOf(r.block);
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
    // TASK_TOP is 0 here when a task started or resumed since the trap: then `idleStack`
    // gave the stack back already.
    idleStack();
    TASK_TOP = 0;
    CUR_TASK = NONE;
    // An exception out of `js_io` ends its task like a trap.
    if (DEBUG) IN_IO = false;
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

/// The end of an await's task (`Host.settle!`, docs/BOINK_TASK_WRITES.md 4.3): the table of
/// its settled part, in a box the host takes. A canceled task settles nothing, whatever its
/// result (R6, TC3): its table is dropped here. Else the engine swaps it in for the pending
/// part of block `block`, or drops it when that is not a live pending block (the check host
/// reports it). JS applies the ops when the task's run returns (`endTask`, `flush`).
export fn roc_settle(block: u64, table: SettleBox) callconv(.c) void {
    // Move the table out of its box: the engine keeps it with the compiled part.
    const t = table.*;
    if (!abi.isUniqueBox(table)) {
        t.ops.incref(1);
        t.gates.incref(1);
    }
    abi.decrefBoxWith(table, @alignOf(RocTemplate), true, null, ROC_HOST);
    // A task canceled (its block went, its key changed, or JS canceled its key) that
    // ignores the `Canceled` answer of its wait and ends `Ok` still calls the settle. Its
    // block is gone or no longer its await's pending part, which the engine would report
    // as a task that was not canceled.
    if (CUR_TASK != NONE and !taskLive(CUR_TASK)) return t.decref(ROC_HOST);
    if (DEBUG) E.DBG_EVENT = "settle";
    _ = E.settle(block, t);
    STAT_OPS = ops.count();
}
const SettleBox = @typeInfo(@TypeOf(abi.roc_settle)).@"fn".param_types[1].?;
comptime {
    if (@typeInfo(SettleBox).pointer.child != RocTemplate) @compileError("roc_settle does not take a Box(Template)");
}

/// Apply the reply of task `id` (or a defer), as `reply_*` does. Returns 1 when there are ops to apply.
/// The end write of a canceled task is dropped, as its other writes are (R6, TC3): applied, it
/// cost a refresh that wrote nothing when the task's block outlived its owner (a hidden task
/// node). A defer applies however its task ended (R8).
export fn finish_task(id: u32) u32 {
    if (id >= REPLIES.items.len) trap();
    const kind = REPLIES.items[id].kind;
    // Before `takeReply`: its `writeFrom` is not only a context for the call. It sets the env,
    // the origin steps and `CUR_OWNER` (the owner of the next task a handler or `init!`
    // starts) and allocates, all for a write this drop does not make.
    if (kind == .task and !taskLive(id)) {
        STAT_DROPPED += 1;
        drop_reply(id);
        return 0;
    }
    const r = takeReply(id, if (kind == .deferred) .deferred else .task) orelse return 0;
    var arg = TaskArg{ .model = @ptrFromInt(E.MODEL), .env = envArg() };
    applyReply(r.f, &arg, r.deps);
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

/// Take reply `id`. Returns its function, with the env and origin of its block
/// set for the write, or null when the block is gone: then the reply is dropped.
fn takeReply(id: u32, kind: ReplyKind) ?struct { f: Callable, deps: Deps } {
    if (id >= REPLIES.items.len) trap();
    const r = REPLIES.items[id];
    if (r.f == null or r.kind != kind) trap();
    REPLIES.items[id].f = null;
    FREE_REPLIES.append(gpa, id) catch trap();
    // A reply of a `Cmd` writes nothing: no call, no refresh.
    if (r.quiet) {
        abi.decrefErasedCallable(r.f, ROC_HOST);
        return null;
    }
    const i = liveBlock(r.block) orelse {
        STAT_DROPPED += 1;
        abi.decrefErasedCallable(r.f, ROC_HOST);
        return null;
    };
    writeFrom(i);
    // A reply that a reply starts tells the event of the first handler.
    if (DEBUG) E.DBG_EVENT = REPLY_EVENT.items[id];
    return .{ .f = r.f, .deps = r.deps };
}

/// A List(U8) over the js_alloc block at `ptr`, which it takes.
fn bytesFrom(ptr: usize, len: usize) abi.RocListWith(u8, false) {
    if (len == 0) {
        if (ptr != 0) lib.alloc.hostDealloc(ptr - 4);
        return .{ .elements_ptr = null, .length = 0, .capacity_or_alloc_ptr = 0 };
    }
    return .{ .elements_ptr = @ptrFromInt(ptr), .length = len, .capacity_or_alloc_ptr = len << 1 };
}

/// A timer: the time in ms since the Unix epoch.
export fn reply_time(id: u32, now: f64) u32 {
    if (id < REPLIES.items.len and REPLIES.items[id].kind == .delay) return delayReply(id);
    const r = takeReply(id, .time) orelse return 0;
    var arg = replyArg();
    arg.time = @intFromFloat(now);
    applyReply(r.f, &arg, r.deps);
    return 1;
}

/// The answer of a `Call`: the status, the number (low and high words, the payload's
/// `time`), and the text and bytes JS wrote via js_alloc.
export fn reply_call(id: u32, status: u32, lo: u32, hi: u32, tp: usize, tl: usize, bp: usize, bl: usize) u32 {
    const v = StrOps.fromParts(tp, tl);
    const body = bytesFrom(bp, bl);
    const r = takeReply(id, .call) orelse {
        abi.roc_drop_str(v);
        body.decref(ROC_HOST);
        return 0;
    };
    var arg = replyArg();
    arg.status = @truncate(status);
    arg.time = @bitCast(@as(u64, hi) << 32 | lo);
    arg.value = v;
    arg.body = body;
    applyReply(r.f, &arg, r.deps);
    return 1;
}

/// The timer of a delayed await (RT14): a TIMER effect with no key, as `Host.timer!` writes
/// it (runtime.js needs no code of its own), whose reply (kind `delay`) calls the engine, not Roc.
fn delayTimer(bh: E.Handle, ms: u32) void {
    _ = eReply(E_TIMER, bh, DELAY_F, .delay);
    eBytes("");
    eU64(ms);
}
/// The function of a `delay` reply: never called and never dropped (JS drops only keyed timers).
const DELAY_F: Callable = @ptrFromInt(8);

/// Delayed await timer `id` is due: the engine shows the pending part, or ends its minimum.
noinline fn delayReply(id: u32) u32 {
    const r = REPLIES.items[id];
    REPLIES.items[id].f = null;
    FREE_REPLIES.append(gpa, id) catch trap();
    if (DEBUG) {
        E.DBG_EVENT = "delay";
        updateStart();
    }
    const fired = E.delayFire(r.block);
    STAT_OPS = ops.count();
    if (DEBUG) updateEnd();
    return @intFromBool(fired);
}

/// The argument of a reply: the model, the env, and empty payload fields.
/// Each reply kind sets its own fields (Host.roc).
fn replyArg() ReplyArg {
    const empty = StrOps.fromParts(0, 0);
    return .{ .model = @ptrFromInt(E.MODEL), .env = envArg(), .status = 0, .headers = HeaderList.empty(), .body = bytesFrom(0, 0), .time = 0, .value = empty };
}

/// Call a reply with its argument (the model and payload), free it, and refresh.
/// `deps`: the write set the reply keeps from its handler; a reply it starts keeps it too.
fn applyReply(f: Callable, arg: *anyopaque, deps: Deps) void {
    // The argument holds the model without an extra reference: keep one for the gates.
    keepBefore(true);
    if (DEBUG) updateStart();
    const bytes0 = lib.alloc.ROC_BYTES;
    const outer = if (SETS) E.ACT_DEPS else {};
    if (SETS) E.ACT_DEPS = deps;
    callErased(f, &E.MODEL, arg);
    if (SETS) E.ACT_DEPS = outer;
    STAT_WRITE = lib.alloc.ROC_BYTES - bytes0;
    abi.decrefErasedCallable(f, ROC_HOST);
    // The mask now, not at the handler: a branch may have brought a read path since (W1, Late templates).
    if (SETS) E.DEPS = E.Compiler.writeMask(deps);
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

/// Replies dropped without a call: their block was removed, or they are the end write of a
/// canceled task (`finish_task`, TC3).
export fn stat_dropped() u32 {
    return STAT_DROPPED;
}

var RENDER_BUF: usize = 0;
var LAW_PAGE: std.ArrayList(u8) = .empty;

fn lawPage(static: []const u8) []const u8 {
    LAW_PAGE.clearRetainingCapacity();
    E.lawPage(static, &LAW_PAGE);
    E.lawLazy(&LAW_PAGE);
    takeNotes(&LAW_PAGE);
    return LAW_PAGE.items;
}

/// The lines that a note of the view logged (FM14), each once: a form's orphan issues.
var NOTES_SEEN: std.ArrayList([]u8) = .empty;

/// The notes of the view (`View.note`, between the bytes 6 and 7 of the law render) go out of
/// `page`, and each of their lines not logged before is a console line. Check host only.
fn takeNotes(page: *std.ArrayList(u8)) void {
    const b = page.items;
    var w: usize = 0;
    var i: usize = 0;
    while (i < b.len) {
        if (b[i] != 6) {
            b[w] = b[i];
            w += 1;
            i += 1;
            continue;
        }
        const e = std.mem.indexOfScalarPos(u8, b, i + 1, 7) orelse b.len;
        var lines = std.mem.splitScalar(u8, b[i + 1 .. e], '\n');
        while (lines.next()) |l| logNote(l);
        i = @min(e + 1, b.len);
    }
    page.shrinkRetainingCapacity(w);
}

fn logNote(line: []const u8) void {
    if (line.len == 0) return;
    for (NOTES_SEEN.items) |x| if (std.mem.eql(u8, x, line)) return;
    if (NOTES_SEEN.items.len >= 64) return;
    const own = gpa.dupe(u8, line) catch trap();
    NOTES_SEEN.append(gpa, own) catch trap();
    lib.roc.logPushCopy(@intFromPtr(own.ptr), own.len, lib.roc.LOG_LEVEL_LOG);
}

/// The static render of the model (`Html.render`), as [len, bytes]. For the render law check.
export fn render_static() usize {
    // 0: the view is behind the writes of the frame loop, so there is no law to check.
    if (DEBUG and E.framePending()) return 0;
    if (RENDER_BUF != 0) lib.alloc.hostDealloc(RENDER_BUF);
    mem.incref(E.MODEL);
    const s = abi.roc_render(@ptrFromInt(E.MODEL));
    // The check flavor renders in law mode: each settled await part becomes the render of
    // its op 0 (`E.lawPage`), so JS compares the live page with it as it is.
    const v = if (DEBUG) lawPage(slice(&s)) else slice(&s);
    RENDER_BUF = lib.alloc.allocOrTrap(4 + v.len, 4);
    mem.wr32(RENDER_BUF, @intCast(v.len));
    mem.copyBytes(RENDER_BUF + 4, @intFromPtr(v.ptr), v.len);
    abi.roc_drop_str(s);
    return RENDER_BUF;
}

// ---------------------------------------------------------------------------
// Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.2): the model kept over a rebuild, through
// the app's `keep` (`roc_keep_save`, `roc_keep_load`; "no keep" on a flavor without it).
// Check host only: the release platforms neither provide nor export them.
// ---------------------------------------------------------------------------

/// [code, len, bytes] of the last `keep_save` or `keep_text`.
var KEEP_SAVED: usize = 0;
/// [code, len, bytes] of the load in the last `start`.
var KEEP_LOADED: usize = 0;
/// The saved text from `keep_put`, for the next `start`.
var KEEP_TEXT: ?RocStr = null;

fn keepOut(buf: *usize, code: u32, v: []const u8) usize {
    if (buf.* != 0) lib.alloc.hostDealloc(buf.*);
    buf.* = lib.alloc.allocOrTrap(8 + v.len, 4);
    mem.wr32(buf.*, code);
    mem.wr32(buf.* + 4, @intCast(v.len));
    mem.copyBytes(buf.* + 8, @intFromPtr(v.ptr), v.len);
    return buf.*;
}

/// The model through the app's `keep.save`: [1, len, text], or [0, len, reason].
fn keepSave() callconv(.c) usize {
    mem.incref(E.MODEL);
    const r = abi.roc_keep_save(@ptrFromInt(E.MODEL));
    const s = if (r.tag == .Ok) r.payload_ok() else r.payload_err();
    const out = keepOut(&KEEP_SAVED, @backingInt(r.tag), slice(&s));
    abi.roc_drop_str(s);
    return out;
}

/// The model as text (`boink ask APP state`): [1, len, text].
fn keepText() callconv(.c) usize {
    mem.incref(E.MODEL);
    const s = abi.roc_keep_text(@ptrFromInt(E.MODEL));
    const out = keepOut(&KEEP_SAVED, 1, slice(&s));
    abi.roc_drop_str(s);
    return out;
}

/// The saved text JS wrote via js_alloc. The next `start` runs `init!`, then `keep.load`.
fn keepPut(ptr: usize, len: usize) callconv(.c) void {
    if (KEEP_TEXT) |t| abi.roc_drop_str(t);
    KEEP_TEXT = StrOps.fromParts(ptr, len);
}

/// The load of the last `start`: [0, 0] no text was put, [1, 0] kept, [2, len, reason].
fn keepStatus() callconv(.c) usize {
    if (KEEP_STATE == 2) return KEEP_LOADED;
    return keepOut(&KEEP_LOADED, KEEP_STATE, "");
}

/// The load of the last `start`, as `keep_status` gives it.
var KEEP_STATE: u32 = 0;

/// In `start`, after `init!`: `keep.load(text, fresh)` gives the model, or the reason
/// it cannot (then the model of `init!` stays). No allocation when no text was put.
fn keepLoad() void {
    const text = KEEP_TEXT orelse {
        KEEP_STATE = 0;
        return;
    };
    KEEP_TEXT = null;
    // The call consumes the box: one more reference keeps `fresh` for an `Err`.
    mem.incref(E.MODEL);
    const r = abi.roc_keep_load(text, @ptrFromInt(E.MODEL));
    if (r.tag == .Ok) {
        abi.roc_drop_model(@ptrFromInt(E.MODEL));
        E.MODEL = @intFromPtr(r.payload_ok());
        KEEP_STATE = 1;
    } else {
        const err = r.payload_err();
        KEEP_STATE = 2;
        _ = keepOut(&KEEP_LOADED, 2, slice(&err));
        abi.roc_drop_str(err);
    }
}

export fn cmd_ptr() usize {
    return ops.CMDS.ptr;
}
export fn cmd_len() usize {
    return ops.CMDS.len;
}
/// Holes called in the last start or dispatch.
export fn stat_calls() u32 {
    return E.STAT_CALLS;
}
/// Keys the keys holes gave in the last start or dispatch (a drop self: 1, W4). Check
/// hosts only: the release platforms do not export it.
export fn stat_keys() u32 {
    return E.STAT_KEYS;
}
/// DOM ops in the last start or dispatch.
/// JS calls this after it applied the ops: it also empties the op list, so the
/// refreshes until the next apply (several task writes between two waits) add to it.
export fn stat_ops() u32 {
    // RT1b: the ops of the list JS applied, before it goes.
    if (E.COUNTERS) TOTAL_OPS += ops.count();
    ops.reset();
    return STAT_OPS;
}
/// DOM ops the host emitted since the start (RT1b, `statCount(7)`): the op list's length
/// at each `stat_ops` (after each apply) added. On a hydrating start it counts the ops
/// `hydrateFrom` adopted (the server's nodes kept) as well as those applied. The check host
/// only (`E.COUNTERS`).
var TOTAL_OPS: u64 = 0;
export fn stat_write() usize {
    return STAT_WRITE;
}
export fn live_blocks() u32 {
    return E.LIVE;
}
/// Templates not freed (the root's, and the switch branches the engine keeps, E8). Check host.
fn liveTemplates() callconv(.c) u32 {
    return E.LIVE_TMPLS;
}
/// Switch branches compiled so far. Check host.
fn statCompiles() callconv(.c) u32 {
    return E.STAT_COMPILES;
}
/// Await blocks (check host): `k` 0 the tasks started by awaits so far, 1 the settles
/// that swapped a part in, 2 the hole calls of the last such settle.
fn statAwaits(k: u32) callconv(.c) u32 {
    return switch (k) {
        0 => E.STAT_AWAITS,
        1 => E.STAT_SETTLES,
        else => E.STAT_SETTLE_CALLS,
    };
}
/// Switch cache entries looked at by lookups so far. Check host.
fn statProbes() callconv(.c) u32 {
    return E.STAT_PROBES;
}

/// The page render of the model (`Html.render`, with its region markers; M9), as [len, bytes],
/// for scripts/prerender.mjs: the server HTML of the served examples. Check host.
fn renderPage() callconv(.c) usize {
    if (RENDER_BUF != 0) lib.alloc.hostDealloc(RENDER_BUF);
    mem.incref(E.MODEL);
    const s = abi.roc_render_page(@ptrFromInt(E.MODEL));
    const v = slice(&s);
    RENDER_BUF = lib.alloc.allocOrTrap(4 + v.len, 4);
    mem.wr32(RENDER_BUF, @intCast(v.len));
    mem.copyBytes(RENDER_BUF + 4, @intFromPtr(v.ptr), v.len);
    abi.roc_drop_str(s);
    return RENDER_BUF;
}

/// Hydration (runtime.js `hydrateFrom`, M9): the anchor handle and the slot kind of each slot
/// of the live blocks, as [count, anchor, kind, ...] words; `fill` 0 frees the list again.
var KINDS: std.ArrayList(u32) = .empty;
export fn anchor_kinds(fill: u32) usize {
    KINDS.clearAndFree(gpa);
    if (fill == 0) return 0;
    KINDS.append(gpa, 0) catch trap();
    E.anchorKinds(&KINDS);
    KINDS.items[0] = @intCast((KINDS.items.len - 1) / 2);
    return @intFromPtr(KINDS.items.ptr);
}

/// Hydration, check host only (runtime.js `hydrateFrom`): the anchor handle, the pointer and the
/// length of the `{@render}` place of each value slot of the live blocks, as [count, anchor,
/// ptr, len, ...] words; `fill` 0 frees the list again. Only the check export list names it.
var PLACES: std.ArrayList(usize) = .empty;
export fn anchor_places(fill: u32) usize {
    PLACES.clearAndFree(gpa);
    if (fill == 0) return 0;
    PLACES.append(gpa, 0) catch trap();
    E.anchorPlaces(&PLACES);
    PLACES.items[0] = (PLACES.items.len - 1) / 3;
    return @intFromPtr(PLACES.items.ptr);
}

// ---------------------------------------------------------------------------
// Debug check (the engine's, hostlib/engine/engine.zig): only in the check host,
// and only when JS turns it on (`debug_on`, check mode). JS reads the broken
// promises with `debug_report`.
// ---------------------------------------------------------------------------

var REPORT_BUF: usize = 0;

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
//     The walk reads a list only up to its length (`liveEnd`): a pointer left
//     in its spare capacity can name a block that is free or another value's
//     now, which would make a false line.
//   top: the spans the model box points to. It also finds a holder that is
//     not a reply.
// Constant data (refcount 0, not in a span) is not checked: the first write
// to it copies it one time, also with no capture (docs 8).
//   await (TC2): an await's task binds the names it reads at its start
//     (docs/BOINK_TASK_WRITES.md D3), so while it waits it holds those parts of
//     the model by design: its snapshot. The deep and top checks pass over the
//     replies of an await (its task, the task's children and their writes). For
//     them the start itself is checked (`dbgStartEnd`): it must give the model
//     box back with the references it had. One more is a capture of the model
//     box (the settle or the task holds the call record), told at the start.
//   task node (EF4d): an effect's or a load's task holds what it read at its
//     start (its key, the hoisted reads of `run`), as an await's task does. A
//     subscription of kind "task" is checked as an await's start; a handler's
//     task is not (a handler named "task" is no subscription).

/// The handler event that started each reply, by reply id, and whether the capture line of the reply was told.
var REPLY_EVENT: std.ArrayList([]const u8) = .empty;
var REPLY_TOLD: std.ArrayList(bool) = .empty;
/// The replies of an await or a task node, by reply id: made in its start, or by one of its tasks.
var REPLY_AWAIT: std.ArrayList(bool) = .empty;
/// A capture with no reply that holds it was told.
var TOLD_OTHER: bool = false;
/// An await's start (`startAwait`) or a task node's start (`runAct`) runs, and the last reply it made.
var IN_START: bool = false;
var START_REPLY: u32 = NONE;

fn dbgReply(id: u32) void {
    while (REPLY_EVENT.items.len <= id) {
        REPLY_EVENT.append(gpa, "") catch trap();
        REPLY_TOLD.append(gpa, false) catch trap();
        REPLY_AWAIT.append(gpa, false) catch trap();
    }
    NEW_REPLY = true;
    REPLY_EVENT.items[id] = E.DBG_EVENT;
    REPLY_TOLD.items[id] = false;
    REPLY_AWAIT.items[id] = IN_START or (CUR_TASK != NONE and REPLY_AWAIT.items[CUR_TASK]);
    if (IN_START) START_REPLY = id;
}

const StartCheck = struct { box: usize, rc: isize, in_start: bool, reply: u32, what: []const u8 };

/// Before the start of an await or of a task node (`what`): the model box and its refcount (-1: no check).
fn dbgStartBegin(what: []const u8) StartCheck {
    const s = StartCheck{
        .box = E.MODEL,
        .rc = if (E.CHECK and heapSpan(E.MODEL) != 0) refcount(E.MODEL) else -1,
        .in_start = IN_START,
        .reply = START_REPLY,
        .what = what,
    };
    IN_START = true;
    START_REPLY = NONE;
    return s;
}

/// After the start of an await or a task node: the box it gave back must have the references it had.
fn dbgStartEnd(s: StartCheck) void {
    const id = START_REPLY;
    IN_START = s.in_start;
    START_REPLY = s.reply;
    if (s.rc < 0 or E.MODEL != s.box) return;
    const rc = refcount(s.box);
    if (rc <= s.rc or rc >= 1 << 16) return;
    if (id != NONE) REPLY_TOLD.items[id] = true;
    if (!E.begin()) return;
    say("model capture: ");
    if (id != NONE) sayReply(id) else {
        say("the start of a");
        if (s.what[0] == 'a') say("n");
        say(" ");
        say(s.what);
    }
    say(" holds the model box (refcount ");
    sayNum(@intCast(rc));
    say(", ");
    sayNum(@intCast(s.rc));
    say(" before the start of its ");
    say(s.what);
    say("), so the next write copies the model. The start of a");
    if (s.what[0] == 'a') say("n");
    say(" ");
    say(s.what);
    say(" must not capture the model: its task binds the names it reads\n");
}

/// The span of `p` when `p` is the data start of a Roc allocation, else 0.
/// The data is 4 to 16 bytes after the span header (16 for a boxed function). A number of the
/// model can have the value of an address in the heap (the nanoseconds of a frame loop do). It
/// is rarely the exact data start. The word before another address is an element, not a refcount.
fn heapSpan(p: usize) usize {
    if (p % 4 != 0 or p < 64 or p >= @wasmMemorySize(0) * 65536) return 0;
    inline for (.{ 16, 32 }) |d| {
        const c = (p - d) & ~@as(usize, 15);
        if (lib.alloc.spanIsSealed(c) and p >= c + 20 and p < c + mem.rdUsize(c + 12)) return if (!lib.alloc.spanIsRoc(c) or lib.alloc.isDataStart(c, p)) c else 0;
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

/// A top pointer into the data of an allocation whose data start is a top pointer too: the element
/// pointer of a seamless slice (`.. as rest` in a list pattern), whose capacity word is that start
/// (`alloc | 1`). The word before it is an element, not a refcount, so it is not checked itself.
fn sliceTop(p: usize) bool {
    const s = heapSpan(p);
    for (TOP_PTR[0..TOP_N]) |q| if (q < p and heapSpan(q) == s) return true;
    return false;
}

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

/// A reply started after the last deep check.
var NEW_REPLY: bool = false;
/// The references to each top part past those of the model box: what the last walk allowed, or fewer since.
var TOP_KNOWN: [MAX_TOP]usize = @splat(0);

/// The references to top part `k` that neither the model box nor the host accounts for.
fn topExtra(k: usize) usize {
    const p = TOP_PTR[k];
    const rc = refcount(p);
    // The command list of the last frame has one holder more: `GAME_CMDS`.
    const held: usize = if (p == @intFromPtr(GAME_CMDS.elements_ptr)) 1 else 0;
    const known = TOP_COUNT[k] + held;
    return if (rc > known and rc < 1 << 16 and !sliceTop(p)) @as(usize, @intCast(rc)) - known else 0;
}

/// The capture check. `full` false (a turn of the frame loop): it walks the model only when
/// something new can hold a part of it, a new reply or one more reference to a top part.
fn dbgCapture(full: bool) void {
    // A running `Io` task can hold model parts on its saved stack (a `read!` before a wait).
    if (E.REPORT.items.len > 0 or heapSpan(E.MODEL) == 0 or IO_TASKS > 0) return;
    if (full or NEW_REPLY) {
        NEW_REPLY = false;
        if (dbgDeep()) return;
    }
    TOP_N = 0;
    for (wordsOf(E.MODEL)) |w| {
        const c = pointerOf(w);
        if (heapSpan(c) == 0) continue;
        if (topIndex(c)) |k| {
            TOP_COUNT[k] += 1;
        } else if (TOP_N < MAX_TOP and lib.alloc.spanIsRoc(heapSpan(c))) {
            // A tag union has bytes that its tag does not use, with an old address in them maybe:
            // a block of the host there now has no refcount.
            TOP_PTR[TOP_N] = c;
            TOP_COUNT[TOP_N] = 1;
            TOP_N += 1;
        }
    }
    // Most models have no shared block: then there is no need for the deep count.
    const suspect = for (0..TOP_N) |k| {
        if (topExtra(k) > if (full) 0 else TOP_KNOWN[k]) break true;
    } else false;
    for (0..TOP_N) |k| TOP_KNOWN[k] = topExtra(k);
    if (!suspect) return;
    var seen = PtrMap{};
    defer seen.deinit();
    var budget: u32 = 1 << 20;
    for (TOP_PTR[0..TOP_N]) |p| {
        if (!seen.put(p, 0)) countInside(&seen, p, &budget);
    }
    var tables: std.ArrayList(usize) = .empty;
    defer tables.deinit(gpa);
    E.valueTables(&tables);
    for (TOP_PTR[0..TOP_N], TOP_COUNT[0..TOP_N], 0..) |p, n, k| {
        const extra = topExtra(k);
        if (extra > 0 and extra > derivesHold(tables.items, &seen, p)) {
            tellCapture(p, @intCast(refcount(p)), n);
            return;
        }
    }
}

/// The references to top part `p` that the tables of child derives hold: the key and the view
/// from data of each `{@render e}` value (docs/RENDER_VALUE_DESIGN.md D7). Allowed holders, so
/// the check tells only the references past these. The walk stops at the parts of the model
/// (`model`): their references are counted in the model already.
fn derivesHold(tables: []const usize, model: *const PtrMap, p: usize) usize {
    var n: usize = 0;
    var budget: u32 = DEEP_BUDGET;
    var seen = PtrMap{};
    defer seen.deinit();
    var stack: std.ArrayList(usize) = .empty;
    defer stack.deinit(gpa);
    for (tables) |t| {
        const s = heapSpan(t);
        if (s == 0 or seen.put(s, 0)) continue;
        stack.append(gpa, s) catch trap();
        while (stack.pop()) |at| {
            for (wordsFrom(at, at + 16)) |w| {
                // An incomplete walk counts fewer: the check then tells (no line is lost).
                if (budget == 0) return n;
                budget -= 1;
                const c = pointerOf(w);
                if (c == p) n += 1;
                const cs = heapSpan(c);
                if (cs == 0 or c == p or c == E.MODEL or model.get(c) != null) continue;
                if (!seen.put(cs, 0)) stack.append(gpa, cs) catch trap();
            }
        }
    }
    return n;
}

/// A span of the model graph: its data start (the lowest pointer to it), the
/// part that points to it first and the byte offset of that pointer, its
/// depth (1: the model box points to it), the references from the model, and
/// the end of its live data (0: the whole span; `liveEnd`).
const Part = struct { span: usize, data: usize, parent: u32, off: u32, depth: u32, refs: u32, end: usize };

/// The end of the items of a list (or the bytes of a string) when `ws[k]`, a pointer to
/// the data start `p` of span `s`, begins a list struct (pointer, length, capacity << 1);
/// else 0. The capacity fills the span's requested size, so the item size follows. Past
/// the length, the spare capacity can keep the pointer of a dropped item: its block may be
/// free or another value's now, so it is no part of the model.
fn liveEnd(ws: []align(1) const usize, k: usize, p: usize, s: usize) usize {
    if (ws[k] & 3 == 1) return if (k >= 2) sliceLiveEnd(ws[k - 2], p, s) else 0;
    if (k + 2 >= ws.len or ws[k] != p) return 0;
    const len = ws[k + 1];
    const cw = ws[k + 2];
    // An odd capacity word is a seamless slice (`alloc | 1`): its own length, no item size here.
    if (cw & 1 != 0) return 0;
    const cap = cw >> 1;
    const end = s + mem.rdUsize(s + 12);
    if (cap == 0 or len > cap or end <= p or (end - p) % cap != 0) return 0;
    return p + len * ((end - p) / cap);
}

/// The end of the items in the allocation `p` of span `s`, which a seamless slice from
/// `first` holds; 0 when not known. The slice also keeps the items before it. Roc writes the
/// item count of the allocation two words before the data (`setAllocationElementCount` of its
/// list.zig). The item size divides the bytes before the slice and all bytes, so their
/// divisor is the item size or a multiple of it.
fn sliceLiveEnd(first: usize, p: usize, s: usize) usize {
    const end = s + mem.rdUsize(s + 12);
    if (first <= p or first >= end) return 0;
    const count: u64 = mem.rdUsize(p - 8);
    return @intCast(@min(end, p + count * std.math.gcd(first - p, end - p)));
}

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
        // An await's reply holds the parts its task bound (TC2): its start was checked.
        if (r.f == null or REPLY_TOLD.items[id] or REPLY_AWAIT.items[id]) continue;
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
    const root = heapSpan(E.MODEL);
    var parts: std.ArrayList(Part) = .empty;
    defer parts.deinit(gpa);
    var index = PtrMap{};
    defer index.deinit();
    parts.append(gpa, .{ .span = root, .data = E.MODEL, .parent = 0, .off = 0, .depth = 0, .refs = 0, .end = 0 }) catch trap();
    var q: usize = 0;
    while (q < parts.items.len) : (q += 1) {
        const at = parts.items[q];
        const all = wordsFrom(at.span, at.data);
        const ws = if (at.end != 0) all[0..@min(all.len, (at.end - at.data) / 4)] else all;
        for (ws, 0..) |w, k| {
            if (budget == 0) return false;
            budget -= 1;
            const p = pointerOf(w);
            const s = heapSpan(p);
            if (s == 0 or s == root) continue;
            const end = liveEnd(ws, k, p, s);
            if (index.get(s)) |n| {
                const part = &parts.items[n];
                part.refs += 1;
                // Not walked yet: the longest live end of its references (0, the whole span, the longest).
                if (n > q and part.end != 0 and (end == 0 or end > part.end)) part.end = end;
                // A seamless slice points into the data; the allocation pointer of the slice is the data start.
                if (n > q and p < part.data) {
                    part.data = p;
                    part.end = 0;
                }
            } else {
                _ = index.put(s, @intCast(parts.items.len));
                parts.append(gpa, .{ .span = s, .data = p, .parent = @intCast(q), .off = @intCast(k * 4), .depth = at.depth + 1, .refs = 1, .end = end }) catch trap();
            }
        }
    }
    for (parts.items[1..]) |part| {
        const id = held.get(part.span) orelse continue;
        const rc = refcount(part.data);
        if (rc <= part.refs or rc >= 1 << 16) continue;
        REPLY_TOLD.items[id] = true;
        if (!E.begin()) return true;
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
    say(if (kind == .task_fn or kind == .task or kind == .deferred) "task" else @tagName(kind));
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
        if (r.f != null and !REPLY_AWAIT.items[id] and holds(@intFromPtr(r.f.?), p, 6, &budget)) break id;
    } else null;
    // Held by an await's task only: a part it bound at its start (TC2).
    if (holder == null) for (REPLIES.items, 0..) |r, id| {
        if (r.f != null and REPLY_AWAIT.items[id] and holds(@intFromPtr(r.f.?), p, 6, &budget)) return;
    };
    if (holder) |id| {
        if (REPLY_TOLD.items[id]) return;
        REPLY_TOLD.items[id] = true;
    } else {
        if (TOLD_OTHER) return;
        TOLD_OTHER = true;
    }
    if (!E.begin()) return;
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

/// The tag of an attribute hole's element: the ops of an element's attributes follow its own op.
fn tagOf(h: *const E.Hole) []const u8 {
    var op: [*]const Op = @ptrCast(@as(*const Op, @alignCast(@fieldParentPtr("a", h.name))));
    while (op[0].code != compile.EL) op -= 1;
    return slice(&op[0].a);
}

/// A console line when runtime.js refuses the value of this write (`refuses`), an attribute's.
/// No broken promise: the value can be any user's.
fn tellRefused(place: []const u8, tag: []const u8, name: []const u8, value: []const u8) void {
    if (!lib.urls.refusesIn(tag, name, value)) return;
    const line = std.mem.concat(gpa, u8, &.{ "boink: refused ", if (lib.urls.isHandler(name)) "the handler text of " else "a javascript: URL in ", place, " (docs/RECIPES.md, \"XSS\"): ", value[0..@min(value.len, 60)] }) catch trap();
    defer gpa.free(line);
    lib.roc.logPushCopy(@intFromPtr(line.ptr), line.len, lib.roc.LOG_LEVEL_LOG);
}

/// A console line for what the engine leaves out of the page (hostlib/engine: style.zig, names.zig).
fn tellLeftOut(what: []const u8, name: []const u8, value: []const u8) void {
    const line = std.mem.concat(gpa, u8, &.{ "boink: refused ", what, " `", name[0..@min(name.len, 60)], "` (docs/RECIPES.md, \"XSS\")", if (value.len > 0) ": " else "", value[0..@min(value.len, 60)] }) catch trap();
    defer gpa.free(line);
    lib.roc.logPushCopy(@intFromPtr(line.ptr), line.len, lib.roc.LOG_LEVEL_LOG);
}

// Exported only by the check host: the release platform does not list them.
comptime {
    if (DEBUG) {
        @export(&debugOn, .{ .name = "debug_on" });
        @export(&debugReport, .{ .name = "debug_report" });
        @export(&heapLive, .{ .name = "heap_live" });
        @export(&liveTemplates, .{ .name = "live_templates" });
        @export(&statCompiles, .{ .name = "stat_compiles" });
        @export(&statProbes, .{ .name = "stat_probes" });
        @export(&statAllocs, .{ .name = "stat_allocs" });
        @export(&statAllocBytes, .{ .name = "stat_alloc_bytes" });
        @export(&statAll, .{ .name = "stat_all" });
        @export(&statList, .{ .name = "stat_list" });
        @export(&keepSave, .{ .name = "keep_save" });
        @export(&keepText, .{ .name = "keep_text" });
        @export(&keepPut, .{ .name = "keep_put" });
        @export(&keepStatus, .{ .name = "keep_status" });
        @export(&renderPage, .{ .name = "render_page" });
    }
}

/// The "all" report, field `k` of `E.allReport` (0 holes, 1 holes that read all,
/// 2 handlers, 3 handlers that write all; docs/BOINK_WRITES.md 3.2); `k` 4 to 6 the
/// await counts (`statAwaits`); `k` 8 to 15 the reactivity counters (`statCount`),
/// `k` 16 the hole buckets since the mark (`statHoles`; RT1a) and `k` 17 the mark
/// (`markHoles`, RT1b); `k` 18 on the frame counters (`STATS`, `framestats.Name`), 100 zeroes
/// them. One export for all: a new export name is a new entry in the
/// platform's export list and in boink's flavor anchors.
fn statAll(k: u32) callconv(.c) u32 {
    if (DEBUG and k >= 100) STATS.reset();
    if (DEBUG and k >= 18) return STATS.get(k - 18);
    if (E.COUNTERS and k == 17) return markHoles();
    if (E.COUNTERS and k >= 16) return statHoles();
    if (E.COUNTERS and k >= 8) return statCount(k - 8);
    return if (k >= 4) statAwaits(k - 4) else E.allReport()[k & 3];
}

/// The state list counters of the frame loop (check host, perf-010 T5; `framestats.Watch`):
/// `k` 0 to 3 `watched`, `moved`, `shared`, `turns`; `k` 16 + 3 i + f field `f` (0 data
/// pointer, 1 allocation bytes, 2 holders) of part `i` of the last turn (part 0: the model's
/// box); 100 zeroes the counters. A test hook: the release platform does not export it.
fn statList(k: u32) callconv(.c) u32 {
    if (k >= 100) WATCH.reset();
    if (k >= 16) return @truncate(WATCH.part((k - 16) / 3, (k - 16) % 3));
    return WATCH.get(k);
}

/// Reactivity counter `k` (RT1a, `E.Counts` in field order), each since the start: 0 hole
/// and keys calls, 1 keys given, 2 index passes, 3 await starts, 4 settles, 5 updates; 6
/// the live blocks (a gauge); 7 the DOM ops emitted (RT1b, `TOTAL_OPS`). The low 32 bits.
fn statCount(k: u32) u32 {
    const c = E.counts();
    const v: u64 = switch (k) {
        0 => c.calls,
        1 => c.keys,
        2 => c.ix,
        3 => c.awaits,
        4 => c.settles,
        5 => c.updates,
        6 => c.blocks,
        else => TOTAL_OPS,
    };
    return @truncate(v);
}

/// The `n` of each hole bucket at the mark (`markHoles`; none before the first: since the
/// start). Static, as the two buffers below: a reading of the counters touches nothing on the
/// heap, so the specs that read them at each action step (`expect-react`, RT1b) keep the
/// app's heap use (`heap_live`, `stat_allocs`, `dealloc_miss`) as without them. The check
/// host only (`E.COUNTERS`): a release host has none of them.
/// The mark matches the buckets by index: right because `E.HOLE_BUCKETS` only appends (a
/// bucket keeps its index until `freeCounters` at the host's end), which `statHoles` checks.
var HOLES_MARK: [E.HOLE_BUCKETS.len]u64 = undefined;
var N_MARK: usize = 0;
/// The text of `statHoles`: its 4-byte length, then the lines. The list is given the whole
/// buffer before the first line, so it never moves: the text holds exactly 65,532 bytes, and
/// a longer one traps (`H.oom`), as on a full heap; it is never cut short.
var HOLES_TEXT: [64 * 1024]u8 align(8) = undefined;
/// The work of `E.holeCountsIn` (a `FixedBufferAllocator`, reset at each call): the lines
/// before they are sorted (the text's bytes, and a line per merge of two buckets of one name:
/// a fixed buffer does not reuse what is freed) and the longest bucket name. About three times the
/// text's room; many buckets of one name can fill it first. Either limit traps, never a short text.
var HOLES_WORK: [192 * 1024]u8 align(8) = undefined;

/// Mark the window start: the `n` of each bucket now (RT1b: `expect-react`'s runner on web
/// marks before each action step). Returns 0.
fn markHoles() u32 {
    for (E.HOLE_BUCKETS[0..E.N_BUCKETS], HOLES_MARK[0..E.N_BUCKETS]) |b, *m| m.* = b.n;
    N_MARK = E.N_BUCKETS;
    return 0;
}

/// The hole calls per bucket since the mark (since the start with none; RT1a,
/// `E.holeCountsIn`): `KIND READS\tN` lines, as [len, bytes] in `HOLES_TEXT`, good until the
/// next call.
fn statHoles() u32 {
    // Buckets only append (above): fewer than at the mark is a broken engine, not a count.
    if (E.N_BUCKETS < N_MARK) trap();
    var work = std.heap.FixedBufferAllocator.init(&HOLES_WORK);
    var room = std.heap.FixedBufferAllocator.init(&HOLES_TEXT);
    var text: std.ArrayList(u8) = .empty;
    text.ensureTotalCapacityPrecise(room.allocator(), HOLES_TEXT.len) catch trap();
    text.appendSliceAssumeCapacity(&.{ 0, 0, 0, 0 });
    E.holeCountsIn(work.allocator(), HOLES_MARK[0..N_MARK], &text, room.allocator());
    const at = @intFromPtr(text.items.ptr);
    mem.wr32(at, @intCast(text.items.len - 4));
    return @intCast(at);
}

/// Roc allocation calls of the last update (check host; docs/TEMPLATES_DESIGN.md 12.3).
fn statAllocs() callconv(.c) usize {
    return STAT_ALLOCS;
}

/// Bytes Roc requested in the last update.
fn statAllocBytes() callconv(.c) usize {
    return STAT_ALLOC_BYTES;
}

/// Bytes of the heap in use, for the leak checks of the tests.
fn heapLive() callconv(.c) usize {
    return lib.alloc.LIVE_BYTES;
}

/// Turn the debug check on (JS check mode). `restart` > 0: this instance is restart number
/// `restart` of at most `limit` after a trap (KT6, runtime.js `restartable`): one console
/// line says so. The text is in the check host only.
fn debugOn(restart: u32, limit: u32) callconv(.c) void {
    E.CHECK = true;
    compile.refused = &tellLeftOut;
    if (restart == 0) return;
    const line = std.fmt.allocPrint(gpa, "boink: restarted after a trap ({d} of {d})", .{ restart, limit }) catch trap();
    defer gpa.free(line);
    lib.roc.logPushCopy(@intFromPtr(line.ptr), line.len, lib.roc.LOG_LEVEL_LOG);
}

/// Broken promises since the last call, as [len, bytes], then cleared. Len 0 when none.
fn debugReport() callconv(.c) usize {
    if (REPORT_BUF != 0) lib.alloc.hostDealloc(REPORT_BUF);
    REPORT_BUF = lib.alloc.allocOrTrap(4 + E.REPORT.items.len, 4);
    mem.wr32(REPORT_BUF, @intCast(E.REPORT.items.len));
    mem.copyBytes(REPORT_BUF + 4, @intFromPtr(E.REPORT.items.ptr), E.REPORT.items.len);
    E.REPORT.clearRetainingCapacity();
    return REPORT_BUF;
}
