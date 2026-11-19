//! The desktop host's task layer (docs/gpu/DESIGN.md 5.1, 5.2, 5.3, 6.3, 6.5, 8.2;
//! phases 10 and 11): `Io` tasks on the fibers of `sched.zig`, wired to the engine.
//!
//! - **Starting.** `Host.start!` makes a detached fiber task. Its owner (5.1): the
//!   task node whose starter runs now (`E.ACT` of a subscription), the block of the
//!   handler that runs now (`E.ACT` of a handler), or, from a running task, the owner
//!   of that task (an `io.run!`/`io.latest!` child is a sibling, not a child). At
//!   init (no block yet) the owner is the root block. Its **anchor** is the owner
//!   block's nearest `each` item block or the root: the anchor holds the key table.
//! - **Task nodes.** Mounts recorded in `Tree.task_events` have their starter called
//!   (`E.fire(block, index, "")`) on the main stack after the refresh that mounted
//!   them; a freed block (`E.on_free`) cancels every task it owns (R6, R7), drops its
//!   key table, and keeps a snapshot of the model and the env for the stale reads of
//!   tasks that read through it (R9).
//! - **Writes** (`Host.write!` mode 0) apply through the block's env now and refresh
//!   the engine as after a handler (R3). The write function runs on the task's fiber
//!   (`E.taskWriteCompute`, so a crash in it abandons the task, R14); the refresh
//!   runs on the main stack (`sched.callOnMain`, `E.taskWriteCommit`). A canceled
//!   task's write is dropped (R6); a write that frees the writer's own block cancels
//!   it at that write (R7). Mode 1 (`defer!`) goes to the innermost scope of the
//!   running task and is applied on the main stack when that scope ends (return,
//!   cancel, crash), last first, through its block, or the block's anchor when the
//!   block went (R8).
//! - **Children and scopes** (phase 11, 4.4): `Host.spawn!` makes a child of the
//!   running task's innermost scope (same owner, anchor and env block; path
//!   "<parent> > spawn"); `join!`/`first!` wait (cancellation points); `take!` gives
//!   the result thunk; `scope_open!`/`scope_close!` push and pop scopes (the close
//!   cancels the children that still run, waits for them, applies the defers). A
//!   cancel cascades to descendants (R6). A crash abandons the task and its
//!   ancestors up to the root task (R14: siblings canceled, defers applied, one
//!   stderr line with the path, the message and the live-allocation count). R15:
//!   `max_tasks` live tasks (a refused start or spawn is a task canceled at once),
//!   the watchdog (a canceled task that waits 100 more times or makes 1,000 more
//!   host calls is abandoned) and the busy detector (100,000 host calls without a
//!   wait: canceled); `when!` wakes only after a model write, and a task that
//!   writes then yields into the next turn 100 times in a row is named (R10).
//! - **Keys** (R11): `start!` with a key cancels the task under that key in the
//!   anchor's table and enters the new one; kind 17 (take a key) does that for the
//!   running task; kind 12 and `Host.cancel_key!` cancel by key.
//! - **Waits** are cancellation points: kinds 2 (sleep), 3 (yield, R13 budget), 13
//!   (park until the next write, `when!`) and, in the simulation, 1 (HTTP from the
//!   script's `route` lines). A canceled task's waits give status 2 at once.
//! - **Simulation** (the only mode that runs tasks so far; `sim` in a script): a
//!   virtual clock that moves only by `advance`, same-time timers ordered by a seed
//!   (`sim SEED`, or `SHP_SIM_SEED`), a deterministic budget (64 resumes or at-once
//!   yields per turn), and a trace of task events for golden files. After each
//!   driver step the host runs turns until no task is runnable (`settle`), checking
//!   the render law after each turn.
//!
//! Without `sim` (the phase-7 scripts) nothing runs: `Host.start!` only records the
//! box (`hosted.started`), as before.
//!
//! Script commands (`script.zig` passes unknown ones here):
//!
//!     sim [SEED]                         start the simulation host (SHP_SIM_SEED overrides SEED)
//!     advance MS                         move the virtual clock, firing timers in order
//!     route METHOD URL STATUS "body" [MS]   kind 1 answers for "METHOD URL", after MS
//!     expect running N                   live tasks
//!     expect now MS                      the virtual clock
//!     max_tasks N                        lower the live-task limit (R15)
//!     expect abandoned N                 tasks abandoned so far (crash, overflow, watchdog)
//!
//! Trace lines (after each step's `ok` line, `  @<ms> ...`): `tN start [path] key K`,
//! `sleep MS`, `request ...`, `response ...`, `when: park`, `write`, `write dropped
//! (canceled|block gone)`, `take key K`, `cancel key K`, `cancel (key|node gone|block
//! gone|exit)`, `<wait>: canceled`, `failed: <err>`, `defer applied|dropped`, `end`,
//! `end (canceled)`, `crashed: <msg>`, `abandoned (a child crashed|watchdog)`, `scope sK
//! open|closed`, `await tM: done|canceled|crashed`, `first of N: tM|canceled`, `spawn
//! dropped|refused`, `busy: ...`, `frame (turn N)` when a step needs more than one turn.
const std = @import("std");
const roc = @import("roc.zig");
const abi = roc.abi;
const guard = roc.guard;
const tree_mod = @import("tree.zig");
const engine_mod = @import("engine/engine.zig");

const E = engine_mod.Engine(tree_mod.Tree);
const S = roc.sched.Sched(roc.Glue);
const TaskId = roc.sched.TaskId;
const Callable = abi.RocErasedCallable;
const RocStr = abi.RocStr;
const Bytes = abi.RocListWith(u8, false);
const EnvList = abi.RocListWith(u64, false);
pub const Answer = abi.__AnonStruct_9106d6e78a7e5106;
const gpa = std.heap.c_allocator;
const NONE = tree_mod.NONE;
const ms = std.time.ns_per_ms;

/// Turns per `settle` before the run fails (a task that never waits for time).
const MAX_TURNS = 10_000;
/// Budget units (resumes plus at-once yields) per turn in the simulation (R13).
pub const SIM_BUDGET = 64;
/// A task that makes this many host calls without a wait is canceled (the
/// simulation's stand-in for "runs too long"; then the watchdog, R15, applies).
const BUSY_HOSTS = 100_000;
/// Turns of `yield!` after a write, with no other wait, before the busy `when!`
/// detector names the task (R10).
const BUSY_TURNS = 100;

pub const Mode = enum { record, sim };
pub var mode: Mode = .record;

var sched: S = undefined;
var tree: ?*tree_mod.Tree = null;
/// The virtual clock (ns since the start of the run).
var vnow: u64 = 0;

fn simClock() u64 {
    return vnow;
}

/// The owner of a task: block handle, and the subscription index of a task node
/// (NONE for a handler's block, the root, or init).
const Owner = struct { block: u32, sub: u32 };

const Info = struct {
    serial: u32,
    id: TaskId = 0,
    owner: Owner,
    anchor: u32,
    /// The block whose env and model the task's `Io` reads (`block` of `start!`).
    env_block: u32,
    key: ?[]u8 = null,
    path: []u8,
    /// Canceled (set by the scheduler's `on_cancel`, also for a cascade).
    canceled: bool = false,
    /// The busy `when!` detector (R10): turns that ended in a `yield!` without
    /// budget after a write, with no other wait between.
    busy_turns: u32 = 0,
    wrote: bool = false,
    busy_named: bool = false,
};

/// R15: at most this many live tasks (`max_tasks N` in a script lowers it).
var max_tasks: usize = 10_000;
/// Turns run so far (the busy detector).
var turn_no: u64 = 0;
/// The engine's epoch at the last wake of parked `when!`s (R10: wake on writes only).
var woke_epoch: u64 = 0;

var live: std.ArrayList(*Info) = .empty;
var serial: u32 = 0;
var started_count: usize = 0;

const KeyEntry = struct { anchor: u32, key: []u8, id: TaskId };
var keys: std.ArrayList(KeyEntry) = .empty;

/// R9: the model and env of a freed block, while tasks that read through it run.
const Snap = struct { block: u32, model: abi.RocBox, env: []u64, refs: u32 };
var snaps: std.ArrayList(Snap) = .empty;
/// Live tasks whose env block is not the root (`E.KEEP_BEFORE` while > 0).
var item_tasks: usize = 0;

/// Tasks parked until the next model write (kind 13).
const Waker = struct { id: TaskId, seq: u32 };
var parked: std.ArrayList(Waker) = .empty;

/// Simulated HTTP (`route METHOD URL STATUS "body" [MS]`).
const Route = struct { method: []u8, url: []u8, status: u16, body: []u8, delay_ms: u64 };
var routes: std.ArrayList(Route) = .empty;

/// Task-node mount events already handled.
var events_seen: usize = 0;

var trace: std.ArrayList(u8) = .empty;
var failure: std.ArrayList(u8) = .empty;

fn oom() noreturn {
    guard.fatal("tasks: out of memory");
}

fn note(comptime fmt: []const u8, args: anytype) void {
    trace.print(gpa, "  @{d} ", .{vnow / ms}) catch oom();
    trace.print(gpa, fmt, args) catch oom();
    trace.append(gpa, '\n') catch oom();
}

fn fail(comptime fmt: []const u8, args: anytype) void {
    if (failure.items.len > 0) return;
    failure.print(gpa, fmt, args) catch oom();
}

fn infoOf(t: *S.Task) *Info {
    return @ptrCast(@alignCast(t.info.?));
}

/// The running task's info (on its fiber, or in its `callOnMain`).
fn currentInfo() ?*Info {
    if (sched.current) |t| return if (t.info != null) infoOf(t) else null;
    if (S.on_main_for) |t| return if (t.info != null) infoOf(t) else null;
    return null;
}

// ---------------------------------------------------------------- the driver's API

/// A script command of the simulation host, or false when `w[0]` is not one.
/// Failures go to `takeFailure`.
pub fn command(t: *tree_mod.Tree, w: []const []const u8) bool {
    const eq = std.mem.eql;
    const cmd = w[0];
    if (eq(u8, cmd, "sim")) {
        if (mode == .sim) {
            fail("sim twice", .{});
            return true;
        }
        var seed: u64 = 0;
        if (w.len == 2) seed = std.fmt.parseInt(u64, w[1], 10) catch return badUsage("sim [SEED]");
        if (std.c.getenv("SHP_SIM_SEED")) |e| seed = std.fmt.parseInt(u64, std.mem.span(e), 10) catch seed;
        enable(t, seed);
        return true;
    }
    if (eq(u8, cmd, "advance")) {
        if (w.len != 2) return badUsage("advance MS");
        const n = std.fmt.parseInt(u64, w[1], 10) catch return badUsage("advance MS");
        if (!needSim()) return true;
        advance(n * ms);
        return true;
    }
    if (eq(u8, cmd, "route")) {
        if (w.len != 5 and w.len != 6) return badUsage("route METHOD URL STATUS \"body\" [MS]");
        const status = std.fmt.parseInt(u16, w[3], 10) catch return badUsage("route: STATUS");
        const delay = if (w.len == 6) std.fmt.parseInt(u64, w[5], 10) catch return badUsage("route: MS") else 0;
        routes.append(gpa, .{
            .method = gpa.dupe(u8, w[1]) catch oom(),
            .url = gpa.dupe(u8, w[2]) catch oom(),
            .status = status,
            .body = gpa.dupe(u8, w[4]) catch oom(),
            .delay_ms = delay,
        }) catch oom();
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 3 and eq(u8, w[1], "running")) {
        const n = std.fmt.parseInt(usize, w[2], 10) catch return badUsage("expect running N");
        if (n != live.items.len) fail("running tasks: expected {d}, got {d}", .{ n, live.items.len });
        return true;
    }
    if (eq(u8, cmd, "max_tasks")) {
        if (w.len != 2) return badUsage("max_tasks N");
        max_tasks = std.fmt.parseInt(usize, w[1], 10) catch return badUsage("max_tasks N");
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 3 and eq(u8, w[1], "abandoned")) {
        const n = std.fmt.parseInt(usize, w[2], 10) catch return badUsage("expect abandoned N");
        const got = if (mode == .sim) sched.stats.abandoned else 0;
        if (n != got) fail("abandoned tasks: expected {d}, got {d}", .{ n, got });
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 3 and eq(u8, w[1], "now")) {
        const n = std.fmt.parseInt(u64, w[2], 10) catch return badUsage("expect now MS");
        if (n != vnow / ms) fail("virtual time: expected {d} ms, got {d}", .{ n, vnow / ms });
        return true;
    }
    return false;
}

fn badUsage(u: []const u8) bool {
    fail("usage: {s}", .{u});
    return true;
}

fn needSim() bool {
    if (mode == .sim) return true;
    fail("needs `sim` first", .{});
    return false;
}

fn enable(t: *tree_mod.Tree, seed: u64) void {
    tree = t;
    mode = .sim;
    sched.init(gpa, .{});
    sched.clock = &simClock;
    sched.seed = seed;
    sched.budget_units = SIM_BUDGET;
    sched.on_end = &onEnd;
    sched.on_cancel = &onCancel;
    sched.run_defer = &runDefer;
    // R14 and R15 (phase 11).
    sched.propagate_crash = true;
    sched.busy_hosts = BUSY_HOSTS;
    roc.log_crash_itself = true;
    E.on_free = &onFree;
    vnow = 0;
    woke_epoch = E.epoch();
    // Tasks that init! started while nothing ran (recorded): owned by the root.
    const hosted = @import("hosted.zig");
    const rec = hosted.started.toOwnedSlice(gpa) catch oom();
    defer gpa.free(rec);
    for (rec) |r| {
        startTask(r.block, r.key, r.task);
        gpa.free(r.key);
    }
    settle();
}

/// After a driver step (an event): start mounted task nodes and run turns until no
/// task is runnable. Time does not move.
pub fn afterEvent() void {
    if (mode != .sim) return;
    // A handler's write is a model write too (R10); a step that wrote nothing
    // (an `advance`, an `expect`) wakes nobody.
    if (E.epoch() != woke_epoch) afterWrite();
    settle();
}

/// The failure since the last call, if any (owned by this module until the next call).
pub fn takeFailure() ?[]const u8 {
    if (failure.items.len == 0) return null;
    return failure.items;
}

/// Append the trace lines since the last call to `out`.
pub fn takeTrace(out: *std.ArrayList(u8)) void {
    out.appendSlice(gpa, trace.items) catch oom();
    trace.clearRetainingCapacity();
}

/// Before the engine is torn down: cancel every task and run them to their end
/// (R17, bounded). True when no task and no fiber stack is left.
pub fn shutdown() bool {
    if (mode != .sim) return true;
    if (live.items.len > 0) note("exit: cancel {d} task(s)", .{live.items.len});
    for (live.items) |i| cancelTask(i, "exit");
    settle();
    const left = live.items.len;
    const stacks = sched.pool.in_use;
    note("exit: {d} task(s) started, {d} left, {d} fiber stack(s) in use", .{ started_count, left, stacks });
    return left == 0 and stacks == 0 and sched.live() == 0;
}

/// Tasks abandoned so far (crash, stack overflow, watchdog): their heap leaks (R14).
pub fn abandoned() usize {
    return if (mode == .sim) sched.stats.abandoned else 0;
}

/// After the engine is torn down.
pub fn deinit() void {
    if (mode != .sim) return;
    roc.log_crash_itself = false;
    E.on_free = null;
    sched.deinit();
    for (snaps.items) |sn| {
        abi.roc_drop_model(sn.model);
        gpa.free(sn.env);
    }
    snaps.deinit(gpa);
    for (keys.items) |k| gpa.free(k.key);
    keys.deinit(gpa);
    for (routes.items) |r| {
        gpa.free(r.method);
        gpa.free(r.url);
        gpa.free(r.body);
    }
    routes.deinit(gpa);
    live.deinit(gpa);
    parked.deinit(gpa);
    defer_anchors.deinit(gpa);
    trace.deinit(gpa);
    failure.deinit(gpa);
    mode = .record;
}

// ---------------------------------------------------------------- turns and time

fn settle() void {
    var turns: usize = 0;
    while (true) {
        startMounted();
        const due = if (sched.nextDeadline()) |d| d <= vnow else false;
        if (sched.runnable() == 0 and sched.yielded() == 0 and !due) break;
        if (turns >= MAX_TURNS) {
            fail("tasks still runnable after {d} turns", .{MAX_TURNS});
            break;
        }
        if (turns > 0) note("frame (turn {d})", .{turns + 1});
        _ = sched.turn();
        turns += 1;
        turn_no += 1;
        law();
    }
}

fn advance(by: u64) void {
    const target = vnow + by;
    settle();
    while (sched.nextDeadline()) |d| {
        if (d > target) break;
        vnow = @max(vnow, d);
        settle();
    }
    vnow = target;
    settle();
}

/// The render law after a turn: the tree's dump equals `View.render` of the model.
fn law() void {
    const t = tree orelse return;
    var dump: std.ArrayList(u8) = .empty;
    defer dump.deinit(gpa);
    t.dump(&dump);
    const want = E.render();
    defer gpa.free(want);
    if (!std.mem.eql(u8, dump.items, want)) fail("render law broken after a task turn\n  tree:   {s}\n  render: {s}", .{ dump.items, want });
}

/// Call the starter of every task node mounted since the last call (on the main stack).
fn startMounted() void {
    const t = tree orelse return;
    while (events_seen < t.task_events.items.len) {
        const ev = t.task_events.items[events_seen];
        events_seen += 1;
        if (ev.what != .mount) continue;
        // A starter writes nothing (its refresh is not a model write, R10).
        const quiet = E.epoch() == woke_epoch;
        _ = E.fire(ev.block, ev.index, "");
        if (quiet) woke_epoch = E.epoch();
    }
}

// ---------------------------------------------------------------- owners, keys, cancel

fn cancelTask(i: *Info, why: []const u8) void {
    if (i.canceled) return;
    sched.cancel(i.id, why);
}

/// The scheduler marked a task canceled (R6: descendants first).
fn onCancel(t: *S.Task, why: []const u8) void {
    const i = infoOf(t);
    i.canceled = true;
    note("t{d} cancel ({s})", .{ i.serial, why });
}

fn findKey(anchor: u32, key: []const u8) ?usize {
    for (keys.items, 0..) |k, n| {
        if (k.anchor == anchor and std.mem.eql(u8, k.key, key)) return n;
    }
    return null;
}

fn infoById(id: TaskId) ?*Info {
    for (live.items) |i| if (i.id == id) return i;
    return null;
}

/// Cancel the task under `key` in `anchor`'s table (not `except`) and drop the entry.
fn cancelKey(anchor: u32, key: []const u8, except: ?*Info) void {
    const n = findKey(anchor, key) orelse return;
    const id = keys.items[n].id;
    if (except) |e| if (e.id == id) return;
    gpa.free(keys.items[n].key);
    _ = keys.swapRemove(n);
    if (infoById(id)) |i| cancelTask(i, "key");
}

fn enterKey(i: *Info, key: []const u8) void {
    cancelKey(i.anchor, key, i);
    if (findKey(i.anchor, key) == null) keys.append(gpa, .{ .anchor = i.anchor, .key = gpa.dupe(u8, key) catch oom(), .id = i.id }) catch oom();
    if (i.key) |k| gpa.free(k);
    i.key = gpa.dupe(u8, key) catch oom();
}

fn onFree(bh: u32) void {
    var refs: u32 = 0;
    for (live.items) |i| {
        if (i.owner.block == bh) cancelTask(i, if (i.owner.sub != NONE) "node gone" else "block gone");
        if (i.env_block == bh) refs += 1;
    }
    if (refs > 0) {
        // R9: the part as it was when its block went.
        var e: std.ArrayList(u64) = .empty;
        _ = E.envOf(bh, &e);
        const m = E.beforeModel();
        abi.increfBox(m, 1);
        snaps.append(gpa, .{ .block = bh, .model = m, .env = e.toOwnedSlice(gpa) catch oom(), .refs = refs }) catch oom();
    }
    var n: usize = 0;
    while (n < keys.items.len) {
        if (keys.items[n].anchor == bh) {
            gpa.free(keys.items[n].key);
            _ = keys.swapRemove(n);
        } else n += 1;
    }
}

fn snapOf(bh: u32) ?*Snap {
    for (snaps.items) |*sn| if (sn.block == bh) return sn;
    return null;
}

/// Start a task (`Host.start!`). Takes the key and the box.
pub fn startTask(block: u32, key: []const u8, box: Callable) void {
    var owner: Owner = .{ .block = 0, .sub = NONE };
    var path: std.ArrayList(u8) = .empty;
    if (E.ACT) |a| {
        owner = .{ .block = a.block, .sub = if (a.sub) a.index else NONE };
        if (a.sub) {
            const p = std.mem.trim(u8, a.event, " ");
            path.appendSlice(gpa, if (p.len == 0) "task" else p) catch oom();
        } else path.print(gpa, "on {s}", .{a.event}) catch oom();
    } else if (currentInfo()) |cur| {
        if (cur.canceled) {
            note("t{d} start dropped (canceled)", .{cur.serial});
            roc.decref(box);
            return;
        }
        owner = cur.owner;
        path.print(gpa, "{s} > {s}", .{ cur.path, if (key.len > 0) key else "run" }) catch oom();
    } else {
        path.appendSlice(gpa, "init") catch oom();
    }
    if (live.items.len >= max_tasks) {
        // R15: a refused start is a task canceled at once.
        note("start refused (max_tasks {d}) [{s}]", .{ max_tasks, path.items });
        path.deinit(gpa);
        roc.decref(box);
        return;
    }
    // The root at init has no block yet.
    const at_init = owner.block == 0 and owner.sub == NONE and E.liveBlock(0) == null;
    const anchor = if (at_init) 0 else E.taskAnchor(owner.block) orelse {
        note("start dropped (owner gone)", .{});
        path.deinit(gpa);
        roc.decref(box);
        return;
    };
    serial += 1;
    started_count += 1;
    const i = gpa.create(Info) catch oom();
    i.* = .{ .serial = serial, .owner = owner, .anchor = anchor, .env_block = block, .path = path.toOwnedSlice(gpa) catch oom() };
    live.append(gpa, i) catch oom();
    if (block != 0) {
        item_tasks += 1;
        E.KEEP_BEFORE = true;
    }
    i.id = sched.spawnDetached(.{ .unit = box }, i);
    sched.get(i.id).?.label = i.serial;
    note("t{d} start [{s}]{s}{s}", .{ i.serial, i.path, if (key.len > 0) " key " else "", key });
    if (key.len > 0) enterKey(i, key);
}

// ---------------------------------------------------------------- scopes and children (phase 11)

fn needTask(comptime what: []const u8) *Info {
    if (mode != .sim) guard.fatal(what ++ " with no scheduler running (a script needs `sim`)");
    if (sched.current == null) guard.fatal(what ++ " runs in a task");
    return currentInfo() orelse guard.fatal(what ++ " runs in a task");
}

fn labelOf(id: TaskId) u32 {
    return if (sched.get(id)) |t| t.label else 0;
}

/// `Host.spawn!`: a child of the running task's current scope (4.4). Takes the box.
/// 0 (a child that is canceled at once: `join` gives canceled) when the task is
/// canceled (R6) or `max_tasks` are live (R15).
pub fn spawnChild(box: Callable) u64 {
    const cur = needTask("Task.spawn!");
    if (cur.canceled or live.items.len >= max_tasks) {
        if (cur.canceled) note("t{d} spawn dropped (canceled)", .{cur.serial}) else note("t{d} spawn refused (max_tasks {d})", .{ cur.serial, max_tasks });
        roc.decref(box);
        return 0;
    }
    serial += 1;
    started_count += 1;
    const i = gpa.create(Info) catch oom();
    i.* = .{
        .serial = serial,
        .owner = cur.owner,
        .anchor = cur.anchor,
        .env_block = cur.env_block,
        .path = std.fmt.allocPrint(gpa, "{s} > spawn", .{cur.path}) catch oom(),
    };
    live.append(gpa, i) catch oom();
    if (i.env_block != 0) {
        item_tasks += 1;
        E.KEEP_BEFORE = true;
    }
    i.id = sched.spawnInfo(.{ .thunk = box }, i);
    sched.get(i.id).?.label = i.serial;
    note("t{d} start [{s}]", .{ i.serial, i.path });
    return i.id;
}

/// `Host.join!`: 3 done, 2 canceled (the child, or this task: a cancellation point).
pub fn joinChild(id: u64) u16 {
    const cur = needTask("Task.await!");
    const child = labelOf(id);
    cur.busy_turns = 0;
    const r = sched.join(id);
    note("t{d} await t{d}: {t}", .{ cur.serial, child, r });
    return if (r == .done) 3 else 2;
}

/// `Host.take!`: the result thunk of a done child, one more reference.
pub fn takeChild(id: u64) Callable {
    _ = needTask("Task.await!");
    return sched.take(id) orelse guard.fatal("Task: take! of a child that is not done");
}

/// `Host.first!`: wait until one of the children has ended; its index. When this
/// task is canceled: 0 (the caller's `await!` then gives `Canceled`).
pub fn firstOf(ids: []const u64) u64 {
    const cur = needTask("Task.first!");
    cur.busy_turns = 0;
    const k = sched.first(ids);
    if (k) |n| {
        note("t{d} first of {d}: t{d}", .{ cur.serial, ids.len, if (n < ids.len) labelOf(ids[n]) else 0 });
    } else note("t{d} first of {d}: canceled", .{ cur.serial, ids.len });
    return k orelse 0;
}

/// `Host.scope_open!`.
pub fn scopeOpen() u64 {
    const cur = needTask("Task.scope!");
    const id = sched.scopeOpen();
    note("t{d} scope s{d} open", .{ cur.serial, id });
    return id;
}

/// `Host.scope_close!`: cancel the scope's children that still run, wait for them,
/// apply its defers (last first).
pub fn scopeClose(id: u64) void {
    const cur = needTask("Task.scope!");
    cur.busy_turns = 0;
    if (!sched.scopeClose(id)) guard.fatal("Task: scope_close! of a scope that is not open");
    note("t{d} scope s{d} closed", .{ cur.serial, id });
}

/// At the entry of every hosted function: the watchdog and the busy detector (R15).
pub fn tick() void {
    if (mode == .sim) sched.hostTick();
}

/// A defer of an ended scope, on the main stack (R8): through its block, or the
/// block's anchor when the block went (same env); dropped when both are gone.
fn runDefer(t: *S.Task, d: S.Defer) void {
    const block = d.tag;
    const who = t.label;
    const at = if (E.liveBlock(block) != null) block else blk: {
        for (defer_anchors.items) |a| if (a.block == block) break :blk a.anchor;
        break :blk block;
    };
    if (E.taskWrite(at, d.f)) {
        note("t{d} defer applied", .{who});
        afterWrite();
    } else note("t{d} defer dropped (block gone)", .{who});
}

/// The anchor of each block a defer was registered for (the block may go first).
const DeferAnchor = struct { block: u32, anchor: u32 };
var defer_anchors: std.ArrayList(DeferAnchor) = .empty;

fn rememberAnchor(block: u32) void {
    for (defer_anchors.items) |a| if (a.block == block) return;
    const anchor = E.taskAnchor(block) orelse return;
    if (anchor == block) return;
    defer_anchors.append(gpa, .{ .block = block, .anchor = anchor }) catch oom();
}

/// On the main stack, when a task has ended.
fn onEnd(t: *S.Task) void {
    const i = infoOf(t);
    t.info = null;
    if (t.state == .crashed) {
        const msg: []const u8 = switch (t.why orelse .crash) {
            .crash => roc.crash_msg[0..roc.crash_len],
            .guard_hit, .canary => "stack overflow",
            .no_stack => "no stack",
            .watchdog => "canceled, it did not end in time (R15)",
            .child_crashed => "a child crashed",
        };
        switch (t.why orelse .crash) {
            .watchdog => note("t{d} abandoned (watchdog)", .{i.serial}),
            .child_crashed => note("t{d} abandoned (a child crashed)", .{i.serial}),
            else => note("t{d} crashed: {s}", .{ i.serial, msg }),
        }
        // R14: one log line with the path, the message and the live-allocation count.
        if (t.why != .child_crashed) std.debug.print("[host] task {s} [{s}]: {s} (live allocations {d})\n", .{
            if (t.why == .watchdog) "abandoned by the watchdog" else "crashed",
            i.path,
            msg,
            roc.live,
        });
    } else note("t{d} {s}", .{ i.serial, if (i.canceled) "end (canceled)" else "end" });
    if (i.key) |k| {
        if (findKey(i.anchor, k)) |n| if (keys.items[n].id == i.id) {
            gpa.free(keys.items[n].key);
            _ = keys.swapRemove(n);
        };
        gpa.free(k);
    }
    if (snapOf(i.env_block)) |sn| {
        sn.refs -= 1;
        if (sn.refs == 0) {
            abi.roc_drop_model(sn.model);
            gpa.free(sn.env);
            const n = (@intFromPtr(sn) - @intFromPtr(snaps.items.ptr)) / @sizeOf(Snap);
            _ = snaps.swapRemove(n);
        }
    }
    if (i.env_block != 0) {
        item_tasks -= 1;
        if (item_tasks == 0) E.KEEP_BEFORE = false;
    }
    for (live.items, 0..) |x, n| if (x == i) {
        _ = live.orderedRemove(n);
        break;
    };
    gpa.free(i.path);
    gpa.destroy(i);
}

// ---------------------------------------------------------------- writes, model, env

const WriteCall = struct { block: u32, box: Callable, info: ?*Info };

/// A write on the main stack (a handler's `access!`, a task with no fiber).
fn doWrite(ctx: *anyopaque) void {
    const c: *WriteCall = @ptrCast(@alignCast(ctx));
    const who = if (c.info) |i| i.serial else 0;
    if (E.liveBlock(c.block) == null) return note("t{d} write dropped (block gone)", .{who});
    note("t{d} write", .{who});
    _ = E.taskWrite(c.block, c.box);
    afterWrite();
}

/// The second half of a task's write, on the main stack: the new model, the refresh.
const Commit = struct { block: u32, out: abi.RocBox, info: *Info };
fn doCommit(ctx: *anyopaque) void {
    const c: *Commit = @ptrCast(@alignCast(ctx));
    note("t{d} write", .{c.info.serial});
    _ = E.taskWriteCommit(c.block, c.out);
    afterWrite();
}

/// After each applied write: tasks parked on kind 13 run again (R10).
fn afterWrite() void {
    woke_epoch = E.epoch();
    const ps = parked.toOwnedSlice(gpa) catch oom();
    defer gpa.free(ps);
    for (ps) |p| sched.wakeIf(p.id, p.seq);
}

/// `Host.write!`. Takes the box.
pub fn write(block: u32, wmode: u32, box: Callable) void {
    if (mode != .sim) guard.fatal("Host.write! with no scheduler running (a script needs `sim`)");
    const cur = currentInfo();
    if (wmode == 1 and sched.current != null) {
        // R8: applied when the current scope of the running task ends.
        rememberAnchor(block);
        sched.addDefer(.{ .tag = block, .f = box });
        return;
    }
    if (cur) |i| if (i.canceled) {
        note("t{d} write dropped (canceled)", .{i.serial});
        roc.decref(box);
        return;
    };
    if (sched.current != null) {
        // On the task's fiber: the write function runs here (a crash in it abandons
        // the task, R14); the engine refresh runs on the main stack.
        const i = cur.?;
        i.wrote = true;
        const out = E.taskWriteCompute(block, box) orelse {
            note("t{d} write dropped (block gone)", .{i.serial});
            roc.decref(box);
            return;
        };
        roc.decref(box);
        var c = Commit{ .block = block, .out = out, .info = i };
        sched.callOnMain(&doCommit, &c);
        return;
    }
    var c = WriteCall{ .block = block, .box = box, .info = cur };
    sched.callOnMain(&doWrite, &c);
    roc.decref(box);
}

/// `Host.model!`: the model now, or the snapshot of a freed block (R9).
pub fn model(block: u32) abi.RocBox {
    if (mode != .sim) guard.fatal("Host.model! with no scheduler running");
    if (E.liveBlock(block) == null) if (snapOf(block)) |sn| {
        abi.increfBox(sn.model, 1);
        return sn.model;
    };
    return E.modelRef();
}

/// `Host.env!`: the block's env now, or the snapshot's (R9).
pub fn env(block: u32) EnvList {
    if (mode != .sim) guard.fatal("Host.env! with no scheduler running");
    var e: std.ArrayList(u64) = .empty;
    defer e.deinit(gpa);
    if (!E.envOf(block, &e)) if (snapOf(block)) |sn| e.appendSlice(gpa, sn.env) catch oom();
    return if (e.items.len == 0) EnvList.empty() else EnvList.fromSlice(e.items, &roc.host);
}

/// `Host.cancel_key!` from a handler: the key table of the block's anchor.
pub fn cancelKeyOf(block: u32, key: []const u8) void {
    if (mode != .sim) return;
    const anchor = if (currentInfo()) |i| i.anchor else E.taskAnchor(block) orelse return;
    note("cancel key {s}", .{key});
    cancelKey(anchor, key, null);
}

// ---------------------------------------------------------------- host operations

fn answer(status: u16, num: u64, text: []const u8, body: []const u8) Answer {
    return .{
        .status = status,
        .num = num,
        .text = if (text.len == 0) RocStr.empty() else roc.str(text),
        .body = if (body.len == 0) Bytes.empty() else Bytes.fromSlice(body, &roc.host),
    };
}

fn waitStatus(ok: bool) Answer {
    return answer(if (ok) 200 else 2, 0, "", "");
}

/// `Host.call!` (5.3). Borrows `text` and `body` (the caller drops them).
pub fn call(kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (kind == 0) return answer(0, 0, "", "");
    if (mode != .sim) guard.fatal("Host.call! with no scheduler running (a script needs `sim`)");
    if (kind == 5) return answer(200, vnow / ms, "", "");
    const i = currentInfo() orelse {
        // Off a task: only the kinds that never wait.
        switch (kind) {
            11 => {
                note("{s} \"{s}\"", .{ if (num == 2) "eprint" else "print", text });
                return answer(200, 0, "", "");
            },
            else => guard.fatal("Host.call!: this kind runs in a task"),
        }
    };
    if (kind != 3 and (kind == 1 or kind == 2 or kind == 13)) i.busy_turns = 0;
    switch (kind) {
        2 => {
            const quiet = repeatCanceled(i);
            if (!quiet) note("t{d} sleep {d}", .{ i.serial, num });
            const ok = sched.sleepFor(num * ms);
            if (!ok and !quiet) note("t{d} sleep: canceled", .{i.serial});
            return waitStatus(ok);
        },
        3 => {
            const turn0 = turn_no;
            const quiet = repeatCanceled(i);
            const ok = sched.yieldTurn();
            if (!ok and !quiet) note("t{d} yield: canceled", .{i.serial});
            busyCheck(i, turn0);
            return waitStatus(ok);
        },
        13 => {
            const seq = sched.beginWait() orelse return waitStatus(false);
            parked.append(gpa, .{ .id = i.id, .seq = seq }) catch oom();
            note("t{d} when: park", .{i.serial});
            const ok = sched.endWait();
            if (!ok) note("t{d} when: canceled", .{i.serial});
            return waitStatus(ok);
        },
        1 => return request(i, num, text, body),
        11 => {
            if (!i.canceled) note("t{d} {s} \"{s}\"", .{ i.serial, if (num == 2) "eprint" else "print", text });
            return answer(200, 0, "", "");
        },
        12 => {
            note("t{d} cancel key {s}", .{ i.serial, text });
            cancelKey(i.anchor, text, null);
            return answer(200, 0, "", "");
        },
        14 => {
            note("t{d} failed: {s}", .{ i.serial, text });
            return answer(200, 0, "", "");
        },
        17 => {
            if (i.canceled) return answer(200, 0, "", "");
            note("t{d} take key {s}", .{ i.serial, text });
            enterKey(i, text);
            return answer(200, 0, "", "");
        },
        // Phase 12: read a line (10), exit (15), digest (16).
        else => {
            note("t{d} kind {d}: not in this host yet", .{ i.serial, kind });
            return answer(0, 0, "not in this host yet", "");
        },
    }
}

/// A wait of a task that already gave "canceled" at least once: not traced (a
/// task that swallows `Canceled` would fill the trace until the watchdog).
fn repeatCanceled(i: *Info) bool {
    const t = sched.get(i.id) orelse return false;
    return i.canceled and t.canceled_waits > 0;
}

/// R10: a task that keeps yielding into the next turn right after a write, with no
/// other wait (a `when!` whose own write keeps its condition true) is named once.
fn busyCheck(i: *Info, turn0: u64) void {
    if (turn_no == turn0) return;
    if (!i.wrote) {
        i.busy_turns = 0;
        return;
    }
    i.wrote = false;
    i.busy_turns += 1;
    if (i.busy_turns == BUSY_TURNS and !i.busy_named) {
        i.busy_named = true;
        note("t{d} busy: {d} turns of a write then yield! and no other wait (a when! whose write keeps its own condition true?)", .{ i.serial, BUSY_TURNS });
        std.debug.print("[host] busy task [{s}]: a when! whose write keeps its own condition true runs one turn per frame\n", .{i.path});
    }
}

/// Kind 1 in the simulation: the script's `route` for "METHOD URL", after its delay
/// (or the timeout first, status 1). No route: a network error, after 0 ms.
fn request(i: *Info, timeout_ms: u64, text: []const u8, body: []const u8) Answer {
    _ = body;
    const line = text[0 .. std.mem.indexOfScalar(u8, text, '\n') orelse text.len];
    note("t{d} request {s}", .{ i.serial, line });
    var route: ?Route = null;
    for (routes.items) |r| {
        if (line.len == r.method.len + 1 + r.url.len and std.mem.startsWith(u8, line, r.method) and line[r.method.len] == ' ' and std.mem.endsWith(u8, line, r.url)) {
            route = r;
            break;
        }
    }
    const delay = if (route) |r| r.delay_ms else 0;
    if (timeout_ms != 0 and timeout_ms < delay) {
        const ok = sched.sleepFor(timeout_ms * ms);
        note("t{d} response {s}", .{ i.serial, if (ok) "timeout" else "canceled" });
        return if (ok) answer(1, 0, "", "") else waitStatus(false);
    }
    const ok = sched.sleepFor(delay * ms);
    if (!ok) {
        note("t{d} response canceled", .{i.serial});
        return waitStatus(false);
    }
    const r = route orelse {
        note("t{d} response network error (no route)", .{i.serial});
        return answer(0, 0, "no route", "");
    };
    note("t{d} response {d}", .{ i.serial, r.status });
    return answer(r.status, 0, "", r.body);
}
