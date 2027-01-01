//! The task layer of the macOS engine adapter (step M9, decision D6): `Io` tasks on the
//! fibers of the DVUI scheduler (`platforms/dvui/host/sched.zig`, shared unchanged, with
//! `fiber.zig` and `guard.zig`), on the main thread only. Swift performs I/O only; the
//! scheduler, the owners, the keys and the Roc calls are here.
//!
//! - **Starting** (`Host.start!`): a detached fiber task. Its owner is the block whose
//!   acts run now (`A.ACT_BLOCK`: the handler's own block, so a task started in a `show`
//!   part goes with the part), or the running task's owner (a child task is a sibling),
//!   or the root at init. Its anchor (the owner's nearest `each` item block, or the root)
//!   holds the key table. A block that goes (`A.on_free`, also a leaving block) cancels
//!   every task it owns (R6, R7) and drops its key table.
//!   A start after kind 65 with a text (`Ctx.top`) is also a top task: its writes, its
//!   defers, `model`, `env` and `partGone` use the root block, not its own (`topBlock`).
//! - **Writes** (`Host.write!`): mode 0 now, 1 when the running task's current scope
//!   ends (`Io.defer!`), the bits from 8 up a writer tag (docs/BOINK_TASK_WRITES.md 3.3):
//!   the write has that writer's set (`A.writerSet` of the task's kept set). On a fiber
//!   the write function runs on the fiber (a crash abandons the task, R14) and the
//!   refresh on the main stack (`callOnMain`). A canceled task's write is dropped.
//! - **Waits** are cancellation points (status 2 when canceled): kind 2 sleep, 3 yield
//!   (R13, a budget of 64 resumes or at-once yields per turn), 13 park until the next
//!   model write (`when!`). Kinds 12 and 17 cancel and take keys, 5 is the time, 11 and
//!   14 go to the host log. Kind 1 (HTTP, M12) is a waiting kind that registers a wait
//!   under the task's wait token (`beginWait`), hands the request to Swift
//!   (`boink_host_http_start`) and gets the answer through a C entry
//!   (`boink_engine_http_done`, `wakeIf`), the way the DVUI real host's completions do;
//!   its timeout is a scheduler timer (the fake clock in step runs), and a canceled task
//!   cancels its request (`boink_host_http_cancel`). Storage and picked files (kinds 70 to
//!   77, 80 to 84; M11, M13) are the store's (hostlib/store.zig), at once; on macOS and the
//!   Linux test host the reads and digests of a file on disk (80, 81) and the copy of a
//!   picked file (82) run on the IO pool (`svc_io.zig`). A save (82) waits for the save panel
//!   the same way as HTTP (`boink_host_save`, `boink_engine_save_done`).
//!   Kinds 78 and 79 (`io.exclusive!`, ST10) take and end a lock file under `flock`
//!   (hostlib/locks.zig): the task tries every 10 ms on its scheduler, and its end ends its holds.
//!   Every other kind answers status 0 at once.
//! - **Running**: the adapter calls `run` at the end of every entry. It runs turns while
//!   a task is runnable now (at most `MAX_TURNS`), then asks for its next wake: a TIMER
//!   record with the id `TASK_TIMER` (0 ms when a task yielded into the next turn).
//! - **Time**: `boink_host_now` (ms since the Unix epoch; the fake clock in step runs).
//!   The scheduler's clock is ns since the first start.
//! - **Workers** (step M18, `workers.zig`): `Host.work!` hands a pure job to a worker
//!   thread; kind 240 waits for its answer (a cancellation point), and a canceled or ended
//!   task cancels its jobs. Job timeouts are deadlines of `workers.zig` on this clock,
//!   merged into the wake; an answer comes through the entry `boink_engine_work_done`.
//! - **`core.Worker`** (kinds 140 to 142, hostlib/jobs): byte jobs on the job threads of
//!   `jobs.zig`, the same way: 141 waits, the asker's cancel or end cancels its jobs, the
//!   deadlines merge into the wake, and `boink_engine_work_done` delivers both pools.
//!   Services (150 opens and waits, 151 closes, 152 one message and its answer) run the app's
//!   `roc_service` on threads of their own.
//! - **GPU kinds** (120 to 138; GPU14, GPU15; docs/design/gpu-worker-design.md 6.5): on Android,
//!   macOS and iOS (and the recording sinks) the shared GPU service of hostlib/gpu (`gpu.zig`, one
//!   GPU thread, wgpu-native loaded at the first kind), reached through the table
//!   `boink_gpu_api`: Android links `libboink_gpu.a` (a weak reference), iOS links it and its
//!   host gives the table (parts.zig), macOS loads
//!   `libboink_gpu.dylib` from the app at the first GPU kind (`boink_gpu_load`). An app without
//!   it answers status 3. A kind waits as 141 does: the GPU thread wakes the host
//!   (`boink_host_work_wake`), `boink_engine_work_done` delivers the answer. A task's `Task`
//!   resources go at its end.
//! - **Files, sounds, saves and text** (kinds 143 to 149, 153 to 156 and 159): `libboink_media`
//!   (media.zig), loaded or linked as the GPU library, and the text engine of the system (text.zig).
//! - **Web APIs** (design 0010 web-apis 3.1): kind 4 random bytes (the OS CSPRNG), 40 and 41
//!   the clipboard through `boink_host_clipboard` (it answers at once, or later through
//!   `boink_engine_clipboard_done`: then the task waits as for a save), the ranges of kind 81
//!   (`ALG\tSTART\tLEN`) and of `boink-file`. Media kinds 160 to 179 (`svc_media.zig`) on macOS
//!   and the Linux test host; iOS and Android answer status 3.
//! - **System services** (design 0010): open and environment (45, 47; `svc_desktop.zig`),
//!   reveal, preview and open of a file handle (183 to 185; `svc_desktop.zig`),
//!   child processes (50 to 56; `svc_io.zig`), folders, remembered files and app files (190 to
//!   198; `svc_folders.zig`), notifications (180 to 182, to the host through `svc_desktop.zig`,
//!   which may answer later: `boink_engine_desktop_done`), TCP and TLS (210 to 213; `svc_tcp.zig`
//!   on hostlib/net), and the other kinds 186 to 209 (`svc_desktop.zig`, `svc_region.zig`),
//!   status 3 now; SQLite (220 to 226) is `svc_sqlite.zig`, on macOS and the Linux test host.
//! - **Not here** (later steps): spawn, join, first and scopes (`Task` module), R9
//!   snapshots of a freed block's model (a canceled task that reads through a block
//!   that went reads the model now).
//! - **Task nodes** (`View.task`, `View.effect`, `<boink:effect>`): the adapter queues the
//!   start of each one that mounts and runs its starter at the end of the entry, with
//!   `A.ACT_BLOCK` its block and `A.actWrites()` its subscription's reply set, so it
//!   starts here like a handler's task, owned by that block (a removed row, a closed
//!   `{#if}` or a new key cancels it through `A.on_free`).
//! - **Awaits** (step M10): an await's task is a task like any other; the adapter's
//!   `startAwait` makes the pending part's block its owner, so a new key (the pending part
//!   goes) or a hidden await cancels it. Its end is `Host.settle!` (`settle`): the engine
//!   swaps the settled part in, on the main stack.
//!
//! Test runs (a root that declares `boink_test_entries`): a trace of task events (`tN
//! start`, `sleep`, `write (calls N)`, `cancel`, `end`), read by `boink_engine_test_trace`.
//! The release library has none of it.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("roc_platform_abi.zig");
const sched_mod = @import("sched");
const engine = @import("root.zig");
const adapter = @import("adapter.zig");
const workers = @import("workers.zig");
const conn_ids = @import("conn_ids.zig");
const call_kinds = @import("call_kinds.zig");
const svc_desktop = @import("svc_desktop.zig");
const svc_folders = @import("svc_folders.zig");
const svc_region = @import("svc_region.zig");
const svc_sqlite = @import("svc_sqlite.zig");
const svc_tcp = @import("svc_tcp.zig");
const svc_media = @import("svc_media.zig");
const svc_io = @import("svc_io.zig");
const spec_host = @import("spec_host.zig");
const jobs = @import("jobs");
/// The GPU kinds have a path where the root says so (`boink_gpu`): the Android and macOS
/// libraries and their recording sinks, and iOS. Every other root answers status 3.
pub const gpu_on = @hasDecl(@import("root"), "boink_gpu") and @import("root").boink_gpu;
/// The macOS roots (`boink_gpu_load`): the table is in `libboink_gpu.dylib`, loaded at run time.
const gpu_load = @hasDecl(@import("root"), "boink_gpu_load") and @import("root").boink_gpu_load;
const gpu_api = if (gpu_on) @import("gpu_api") else struct {
    pub const Answer = void;
};
const media_api = @import("media_api");
const media = @import("media.zig");
const parts = @import("parts.zig");
const sockets_mod = @import("sockets.zig");
const text_mod = @import("text.zig");
const nav = @import("nav.zig");
const Store = @import("store");
const store = &engine.store;
/// The exclusive sections of `io.exclusive!` (kinds 78 and 79, ST10; hostlib/locks.zig).
var locks: Store.Locks = .init(engine.heap);
extern fn getenv(name: [*:0]const u8) ?[*:0]u8;

pub const guard = sched_mod.guard;
const A = engine.A;
const S = sched_mod.Sched(Glue);
const TaskId = sched_mod.TaskId;
const Callable = abi.RocErasedCallable;
const RocStr = abi.RocStr;
const Bytes = abi.RocListWith(u8, false);
const EnvList = abi.RocListWith(u64, false);
pub const Answer = abi.__AnonStruct_9106d6e78a7e5106;
const NONE = adapter.NONE;
const Handle = adapter.Handle;
const NO_HANDLE = adapter.NO_HANDLE;
const ALL = std.math.maxInt(u64);
const ns_per_ms = std.time.ns_per_ms;
const gpa = engine.heap;

const TRACE = @hasDecl(@import("root"), "boink_test_entries");
const tape = if (TRACE) @import("tape.zig") else struct {};

/// Turns per entry while tasks are runnable now (then the next turn is a wake of 0 ms).
const MAX_TURNS = 64;
/// Budget units (resumes plus at-once yields) per turn (R13), as the DVUI simulation.
const BUDGET = 64;
/// A task that makes this many host calls without a wait is canceled (R15).
const BUSY_HOSTS = 100_000;

/// ms since the Unix epoch: the wall clock, or the fake clock of a step run.
extern fn boink_host_now() i64;

/// The glue `sched.Sched` needs: call a `{} => a` box, count references.
const Glue = struct {
    pub const Callable = abi.RocErasedCallable;
    const Unit = extern struct { _: u8 = 0 };
    pub fn callUnit(f: abi.RocErasedCallable, ret: *anyopaque) void {
        var unit: Unit = .{};
        engine.callErased(f, ret, &unit);
    }
    pub fn incref(f: abi.RocErasedCallable) void {
        abi.increfErasedCallable(f, 1);
    }
    pub fn decref(f: abi.RocErasedCallable) void {
        abi.decrefErasedCallable(f, &engine.HOST);
    }
};

pub const Info = struct {
    serial: u32,
    id: TaskId = 0,
    /// The block that owns it (a freed block cancels it).
    owner: Handle,
    /// The owner's anchor: the key table.
    anchor: Handle,
    key: ?[]u8 = null,
    canceled: bool = false,
    /// `Ctx.top`: it reads and writes at the root block (`topBlock`).
    top: bool = false,
    /// The write set its writes keep (`A.actWrites` at its start, or its parent's).
    writes: u64,
    /// A replay: the sheet of the tape for the kind 149 that runs.
    taped_sheet: []const u8 = "",
};

pub var sched: S = undefined;
pub const Task = S.Task;
var ON = false;
var T0: i64 = 0;
var live: std.ArrayList(*Info) = .empty;
var serial: u32 = 0;
const KeyEntry = struct { anchor: Handle, key: []u8, id: TaskId };
var keys: std.ArrayList(KeyEntry) = .empty;
/// Kind 65 (`Ctx.root`, F4): the next `Host.start!` is owned by the root block.
var root_next = false;
/// Kind 65 with a text (`Ctx.top`): the next `Host.start!` also reads and writes at the root.
var top_next = false;
/// Tasks parked until the next model write (kind 13).
var parked: std.ArrayList(S.Waker) = .empty;
/// The refreshes of the engine at the last wake of `parked`.
var woke_epoch: u32 = 0;

fn oom() noreturn {
    guard.fatal("tasks: out of memory");
}

// ---------------------------------------------------------------- the trace (test runs)

var TRACE_BUF: std.ArrayList(u8) = .empty;

pub fn note(comptime f: []const u8, args: anytype) void {
    if (!TRACE) return;
    TRACE_BUF.print(gpa, "  @{d} ", .{nowMs() - T0}) catch oom();
    TRACE_BUF.print(gpa, f ++ "\n", args) catch oom();
}

/// The trace since the last call (test runs), valid until the next entry.
pub fn takeTrace() []const u8 {
    if (!TRACE) return "";
    std.mem.swap(std.ArrayList(u8), &TRACE_BUF, &TRACE_OUT);
    TRACE_BUF.clearRetainingCapacity();
    return TRACE_OUT.items;
}
var TRACE_OUT: std.ArrayList(u8) = .empty;

/// Live tasks (test runs).
pub fn liveCount() u32 {
    return @intCast(live.items.len);
}

// ---------------------------------------------------------------- setup

fn nowMs() i64 {
    return boink_host_now();
}

/// The scheduler's clock: ns since the first start.
fn clockNs() u64 {
    const d = nowMs() - T0;
    return if (d <= 0) 0 else @as(u64, @intCast(d)) *| ns_per_ms;
}

/// Start the scheduler before `roc_init` (init! may start tasks).
pub fn init() void {
    if (ON) return;
    ON = true;
    T0 = nowMs();
    sched.init(gpa, .{ .stack_size = 1024 * 1024, .guard_size = 256 * 1024, .max_free = 8 });
    sched.clock = &clockNs;
    sched.budget_units = BUDGET;
    sched.busy_hosts = BUSY_HOSTS;
    sched.propagate_crash = true;
    sched.on_end = &onEnd;
    sched.on_cancel = &onCancel;
    sched.run_defer = &runDefer;
    if (svc_io.on) sched.release_conn = &releaseConn;
    A.on_free = &onFree;
    A.run_tasks = &run;
    workers.clock = &clockNs;
    workers.wake = &workWake;
    workers.note = &workNote;
    jobs.init(.{ .gpa = gpa, .run = &engine.runJob, .drop = &engine.JobGlue.drop, .wake = if (TRACE) null else &jobWake, .clock = &clockNs, .notify = &jobNotify, .note = if (TRACE) &workNote else null, .fatal = &guard.fatal });
}

/// Cancel every task, run them until they end (their defers apply), drop the rest.
pub fn deinit() void {
    if (!ON) return;
    for (live.items) |i| cancelTask(i, "exit");
    var turns: usize = 0;
    while (sched.runnable() > 0 and turns < MAX_TURNS) : (turns += 1) _ = sched.turn();
    if (svc_io.on) svc_tcp.deinit();
    svc_sqlite.deinit();
    if (svc_io.on) svc_io.deinit();
    workers.deinit();
    jobs.deinit();
    media.stop();
    text_mod.stop(gpa);
    lib_waits.clearAndFree(gpa);
    if (gpu_on) gpuStop();
    if (TRACE) tape.stop();
    A.on_free = null;
    A.run_tasks = null;
    sched.deinit();
    for (live.items) |i| {
        if (i.key) |k| gpa.free(k);
        gpa.destroy(i);
    }
    live.deinit(gpa);
    locks.deinit();
    locks = .init(engine.heap);
    for (keys.items) |k| gpa.free(k.key);
    keys.deinit(gpa);
    parked.deinit(gpa);
    for (http_waits.items) |w| {
        gpa.free(w.head);
        w.body.decref(&engine.HOST);
    }
    http_waits.deinit(gpa);
    if (socketCalls()) |s| s.reset();
    for (save_waits.items) |w| gpa.free(w.where);
    save_waits.deinit(gpa);
    for (clip_waits.items) |w| gpa.free(w.text);
    clip_waits.deinit(gpa);
    // A fresh start drops the picked files; the storage maps stay (a spec's `reload`).
    store.dropFiles();
    if (TRACE) simDeinit();
    TRACE_BUF.deinit(gpa);
    TRACE_OUT.deinit(gpa);
    // Empty again, so `init` can follow (the spec step `reload`, M11).
    live = .empty;
    keys = .empty;
    parked = .empty;
    http_waits = .empty;
    save_waits = .empty;
    clip_waits = .empty;
    TRACE_BUF = .empty;
    TRACE_OUT = .empty;
    if (TRACE) {
        sim_reqs = .empty;
        sim_stubs = .empty;
    }
    ON = false;
}

// ---------------------------------------------------------------- the turns

/// The end of an engine entry (`A.run_tasks`): run the runnable tasks, then the next wake.
fn run() adapter.Wake {
    // A write of a handler, of a reply or of the frame loop.
    if (A.E.EPOCH != woke_epoch) afterWrite();
    var turns: usize = 0;
    while (turns < MAX_TURNS) : (turns += 1) {
        // Worker jobs past their timeout (M18) wake their askers first.
        workers.expire(clockNs());
        jobs.expire(clockNs());
        sched.wakeDue(clockNs());
        if (sched.runnable() == 0 and (turns > 0 or sched.yielded() == 0) and !(TRACE and sched.yielded() == 0 and tapeWake())) break;
        _ = sched.turn();
    }
    if (sched.runnable() > 0 or sched.yielded() > 0) return .{ .after = .{ .at = ALL, .ms = 0 } };
    const sd = sched.nextDeadline();
    const wd = minDeadline(workers.nextDeadline(), jobs.nextDeadline());
    const d = minDeadline(sd, wd) orelse return .none;
    const now = clockNs();
    return .{ .after = .{ .at = d, .ms = if (d <= now) 0 else (d - now + ns_per_ms - 1) / ns_per_ms } };
}

fn minDeadline(a: ?u64, b: ?u64) ?u64 {
    return if (a != null and b != null) @min(a.?, b.?) else a orelse b;
}

// ---------------------------------------------------------------- owners and keys

fn infoOf(t: *S.Task) *Info {
    return @ptrCast(@alignCast(t.info.?));
}

pub fn current() ?*Info {
    const t = sched.current orelse return null;
    return if (t.info) |p| @ptrCast(@alignCast(p)) else null;
}

fn cancelTask(i: *Info, why: []const u8) void {
    if (i.canceled) return;
    sched.cancel(i.id, why);
}

fn onCancel(t: *S.Task, why: []const u8) void {
    const i = infoOf(t);
    i.canceled = true;
    note("t{d} cancel ({s})", .{ i.serial, why });
    // Its worker jobs go with it (M18 and `core.Worker`: `on_cancel`).
    workers.askerGone(t.id);
    jobs.askerGone(t.id);
    svc_sqlite.release(t.id);
}

fn findKey(anchor: Handle, key: []const u8) ?usize {
    for (keys.items, 0..) |k, n| {
        if (k.anchor == anchor and std.mem.eql(u8, k.key, key)) return n;
    }
    return null;
}

/// Cancel the task under `key` in `anchor`'s table (not `except`) and drop the entry.
fn cancelKey(anchor: Handle, key: []const u8, except: ?*Info) void {
    const n = findKey(anchor, key) orelse return;
    const id = keys.items[n].id;
    if (except) |e| if (e.id == id) return;
    gpa.free(keys.items[n].key);
    _ = keys.swapRemove(n);
    for (live.items) |i| if (i.id == id) return cancelTask(i, "key");
}

fn enterKey(i: *Info, key: []const u8) void {
    cancelKey(i.anchor, key, i);
    if (findKey(i.anchor, key) == null) keys.append(gpa, .{ .anchor = i.anchor, .key = gpa.dupe(u8, key) catch oom(), .id = i.id }) catch oom();
    if (i.key) |k| gpa.free(k);
    i.key = gpa.dupe(u8, key) catch oom();
}

/// A block goes: its tasks are canceled, its key table dropped.
fn onFree(bh: Handle) void {
    for (live.items) |i| if (i.owner == bh) cancelTask(i, "block gone");
    var n: usize = 0;
    while (n < keys.items.len) {
        if (keys.items[n].anchor == bh) {
            gpa.free(keys.items[n].key);
            _ = keys.swapRemove(n);
        } else n += 1;
    }
}

/// A scope ended (`sched.release_conn`): its database, TCP connection or media capture closes,
/// its unfinished recording is dropped, or its child process is killed.
fn releaseConn(t: *S.Task, conn: u64) void {
    const held = conn_ids.split(conn);
    switch (held.owner) {
        .child => svc_io.release(t, held.id),
        .database => svc_sqlite.close(held.id),
        .tcp => svc_tcp.release(held.id),
        .media => svc_media.release(held.id),
    }
}

fn onEnd(t: *S.Task) void {
    const i = infoOf(t);
    t.info = null;
    workers.askerGone(t.id);
    jobs.askerGone(t.id);
    if (socketCalls()) |s| s.end(t.id);
    if (svc_io.on) svc_io.taskEnded(t.id);
    if (svc_io.on) svc_tcp.taskEnded(t.id);
    svc_sqlite.release(t.id);
    // Its `Task` GPU resources go (design 6.3).
    if (gpu_on) gpuEndScope(t.id);
    if (media.running()) |m| m.table.end_scope(m.svc, t.id);
    if (locks.releaseTask(i.serial) > 0) note("t{d} locks released (task end)", .{i.serial});
    if (t.state == .crashed and i.canceled and (t.why orelse .crash) == .crash) {
        // R9 as on the web (this host keeps no snapshot of a freed block): a canceled task
        // that reads through an `each` item that went traps there ("stale each index"); it
        // was canceled, so it ends quietly, as if its read had been its last wait.
        note("t{d} end (canceled) at: {s}", .{ i.serial, engine.crash_msg[0..engine.crash_len] });
    } else if (t.state == .crashed) {
        const msg: []const u8 = switch (t.why orelse .crash) {
            .crash => engine.crash_msg[0..engine.crash_len],
            .guard_hit => "stack overflow (the stack guard)",
            .canary => "stack overflow (the canary)",
            .no_stack => "no stack",
            .watchdog => "canceled, it did not end in time (R15)",
            .child_crashed => "a child crashed",
            .pure_loop => "a pure loop",
        };
        note("t{d} crashed: {s}", .{ i.serial, msg });
        var buf: [600]u8 = undefined;
        engine.log(std.fmt.bufPrint(&buf, "task t{d} crashed: {s}", .{ i.serial, msg }) catch "task crashed");
    } else note("t{d} {s}", .{ i.serial, if (i.canceled) "end (canceled)" else "end" });
    if (i.key) |k| {
        if (findKey(i.anchor, k)) |n| if (keys.items[n].id == i.id) {
            gpa.free(keys.items[n].key);
            _ = keys.swapRemove(n);
        };
        gpa.free(k);
    }
    for (live.items, 0..) |x, n| if (x == i) {
        _ = live.orderedRemove(n);
        break;
    };
    gpa.destroy(i);
}

// ---------------------------------------------------------------- the hosted functions

/// `Host.start!`. Takes the box.
pub fn start(block: Handle, key: []const u8, box: Callable) void {
    // `Ctx.root` (kind 65 just before): the root block owns it and keeps its key.
    const root = root_next;
    root_next = false;
    const top = top_next;
    top_next = false;
    var owner: Handle = 0;
    var writes: u64 = A.actWrites();
    if (A.ACT_BLOCK != NO_HANDLE) {
        owner = A.ACT_BLOCK;
    } else if (current()) |cur| {
        if (cur.canceled) {
            note("t{d} start dropped (canceled)", .{cur.serial});
            Glue.decref(box);
            return;
        }
        owner = cur.owner;
        writes = cur.writes;
    } else owner = block;
    if (root) owner = 0;
    const at_init = A.E.liveBlock(0) == null;
    const anchor = if (at_init) 0 else A.taskAnchor(owner) orelse {
        note("start dropped (owner gone)", .{});
        Glue.decref(box);
        return;
    };
    serial += 1;
    const i = gpa.create(Info) catch oom();
    i.* = .{ .serial = serial, .owner = owner, .anchor = anchor, .writes = writes, .top = top };
    live.append(gpa, i) catch oom();
    i.id = sched.spawnDetached(.{ .unit = box }, i);
    sched.get(i.id).?.label = i.serial;
    note("t{d} start{s}{s}{s}", .{ i.serial, if (key.len > 0) " key " else "", key, if (top) " top" else if (root) " root" else "" });
    if (key.len > 0) enterKey(i, key);
}

/// `Host.cancel_key!`: the key table of the block's anchor (or the running task's).
pub fn cancelKeyOf(block: Handle, key: []const u8) void {
    const anchor = if (current()) |i| i.anchor else A.taskAnchor(block) orelse return;
    cancelKey(anchor, key, null);
}

/// A defer of an ended scope, on the main stack (R8): through its block; dropped when
/// the block went.
fn runDefer(t: *S.Task, d: S.Defer) void {
    if (A.taskWrite(d.tag, d.f, d.writes)) {
        note("t{d} defer applied (calls {d})", .{ t.label, A.statCalls() });
        afterWrite();
    } else note("t{d} defer dropped (block gone)", .{t.label});
}

const Commit = struct { block: Handle, out: abi.RocBox, info: *Info, writes: u64 };
fn doCommit(ctx: *anyopaque) void {
    const c: *Commit = @ptrCast(@alignCast(ctx));
    if (A.taskWriteCommit(c.block, c.out, c.writes)) {
        note("t{d} write (calls {d})", .{ c.info.serial, A.statCalls() });
        afterWrite();
    } else note("t{d} write dropped (block gone)", .{c.info.serial});
}

const MainWrite = struct { block: Handle, box: Callable, writes: u64 };
fn doWrite(ctx: *anyopaque) void {
    const c: *MainWrite = @ptrCast(@alignCast(ctx));
    if (A.taskWrite(c.block, c.box, c.writes)) afterWrite();
}

/// After each applied write: tasks parked on kind 13 run again (R10).
fn afterWrite() void {
    woke_epoch = A.E.EPOCH;
    const ps = parked.toOwnedSlice(gpa) catch oom();
    defer gpa.free(ps);
    for (ps) |p| sched.wakeIf(p.id, p.seq);
}

/// `Host.write!`. Takes the box.
pub fn write(block_: Handle, tagged: u32, box: Callable) void {
    const block = topBlock(block_);
    partGone(block);
    const cur = current();
    const wmode = tagged & 0xff;
    const writes = A.writerSet(if (cur) |i| i.writes else A.actWrites(), tagged >> 8);
    if (wmode == 1 and sched.current != null) {
        sched.addDefer(.{ .tag = block, .f = box, .writes = if (cur != null) writes else ALL });
        return;
    }
    if (cur) |i| if (i.canceled) {
        note("t{d} write dropped (canceled)", .{i.serial});
        Glue.decref(box);
        return;
    };
    if (cur) |i| {
        // The write function runs on the fiber (R14); the refresh on the main stack.
        const h = guard.saveHost();
        const out = A.taskWriteCompute(block, box);
        guard.restoreHost(h);
        Glue.decref(box);
        const o = out orelse return note("t{d} write dropped (block gone)", .{i.serial});
        var c = Commit{ .block = block, .out = o, .info = i, .writes = writes };
        sched.callOnMain(&doCommit, &c);
        return;
    }
    var c = MainWrite{ .block = block, .box = box, .writes = writes };
    sched.callOnMain(&doWrite, &c);
    Glue.decref(box);
}

/// `Host.settle!` (step M10, docs/BOINK_TASK_WRITES.md 4.3): the end of an await's task.
/// Takes the box of the settled part's table. A canceled task settles nothing: its table is
/// dropped (R6). Else, on the main stack, the engine swaps the part in for the pending part
/// of `block`; a block that is no longer the pending part drops the table.
pub fn settle(block: Handle, table: *abi.Template) void {
    const t = table.*;
    if (!abi.isUniqueBox(table)) t.incref(1);
    abi.decrefBoxWith(table, @alignOf(abi.Template), true, null, &engine.HOST);
    var c = Settle{ .block = block, .table = t, .info = current() };
    if (c.info) |i| if (i.canceled) {
        note("t{d} settle dropped (canceled)", .{i.serial});
        t.decref(&engine.HOST);
        return;
    };
    if (sched.current != null) sched.callOnMain(&doSettle, &c) else doSettle(&c);
}

const Settle = struct { block: Handle, table: abi.Template, info: ?*Info };
fn doSettle(ctx: *anyopaque) void {
    const c: *Settle = @ptrCast(@alignCast(ctx));
    const who = if (c.info) |i| i.serial else 0;
    if (A.settle(c.block, c.table)) {
        note("t{d} settle (calls {d})", .{ who, A.statCalls() });
    } else note("t{d} settle dropped (not a pending block)", .{who});
}

/// `Ctx.top`: the block that the running task reads and writes at (its writes, the tag of its
/// defers, `model`, `env` and `partGone`): the root for a top task, else `block`.
fn topBlock(block: Handle) Handle {
    const i = current() orelse return block;
    return if (i.top) 0 else block;
}

/// F4: a task of `Ctx.root` (owned by the root block) that reads or writes its part after
/// the part went is canceled at that touch: the write is dropped, its next wait gives
/// `Canceled` (as on the web and the other desktop hosts).
fn partGone(block: Handle) void {
    const i = current() orelse return;
    if (!i.canceled and i.owner == 0 and !A.live(block)) cancelTask(i, "part gone");
}

/// `Host.model!`: the model now, one reference for Roc.
pub fn model(block: Handle) abi.RocBox {
    partGone(topBlock(block));
    return A.modelRef();
}

/// `Host.env!`: the block's env now (empty when it went).
pub fn env(block_: Handle) EnvList {
    const block = topBlock(block_);
    partGone(block);
    var e: std.ArrayList(u64) = .empty;
    defer e.deinit(gpa);
    _ = A.envOf(block, &e);
    return if (e.items.len == 0) EnvList.empty() else EnvList.fromSlice(e.items, &engine.HOST);
}

/// The entry of a hosted function on a fiber: the canary and the watchdog.
pub fn enter() void {
    guard.enterHost();
    if (ON) sched.hostTick();
}
pub fn leave() void {
    guard.leaveHost();
}

pub fn answer(status: u16, num: u64, text: []const u8) Answer {
    return .{ .status = status, .num = num, .text = if (text.len == 0) RocStr.empty() else RocStr.fromSlice(text, &engine.HOST), .body = Bytes.empty() };
}

/// An answer with bytes (copied into a Roc list).
pub fn answerBytes(status: u16, num: u64, text: []const u8, body: []const u8) Answer {
    var a = answer(status, num, text);
    if (body.len > 0) a.body = Bytes.fromSlice(body, &engine.HOST);
    return a;
}

/// The labels of the keys, the lines of kind 157. Owned.
var key_labels: []u8 = &.{};

/// `boink_engine_key_labels`. Takes `lines`.
pub fn setKeyLabels(lines: []u8) void {
    gpa.free(key_labels);
    key_labels = lines;
}

/// Kind 158, core `Facts`: what the host can do. A fact that is 0 is left out.
fn facts() Answer {
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    const p = &parts.given;
    const has_media = media.table() != null;
    const mobile = builtin.abi.isAndroid() or builtin.os.tag == .ios;
    w.print("cores {d}", .{@max(sysconf(if (builtin.os.tag.isDarwin()) 58 else 84), 0)}) catch unreachable;
    for ([_]struct { bool, []const u8 }{
        .{ mobile, "touch-first" },
        .{ !mobile, "pointer-lock" },
        .{ has_media and p.hasFiles(), "assets" },
        .{ has_media, "audio" },
        .{ has_media and p.saves != null, "saves" },
        .{ has_media and p.text != null, "text-glyphs" },
        .{ has_media and p.text != null, "text-shaping" },
        .{ p.flags & parts.flag_pads != 0, "pads" },
        .{ p.rumble != null, "rumble" },
        .{ key_labels.len > 0, "key-labels" },
    }) |fact| {
        const has, const name = fact;
        if (has) w.print("\n{s} 1", .{name}) catch unreachable;
    }
    return answer(200, 0, w.buffered());
}

pub fn rocStr(s: []const u8) RocStr {
    return RocStr.fromSlice(s, &engine.HOST);
}

/// True when the task making this call was canceled.
fn canceledTask() bool {
    return if (current()) |i| i.canceled else false;
}

fn waitStatus(ok: bool) Answer {
    return answer(if (ok) 200 else 2, 0, "");
}

extern fn sysconf(name: c_int) c_long;
extern fn boink_host_pointer(what: u32, id: u64) void;

/// `Host.call!` (DESIGN 5.3). Borrows `text` and `body`; the caller drops both arguments.
pub fn call(kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (TRACE) if (tape.player()) |p| if (tape.Player.has(kind)) return tapedCall(p, kind, num, text, body);
    return hostCall(kind, num, text, body);
}

/// A call with a tape: the answer that a replay gives (hostlib/tape), in its order.
fn tapedCall(p: *tape.Player, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    const i = current();
    const number = p.ask(kind);
    const form = p.form(number);
    var own = waitStatus(false);
    if (form != .taped) {
        if (i) |x| x.taped_sheet = if (kind == 149) p.answer(number).?.body else "";
        own = hostCall(kind, num, text, body);
        p.own(number, kind, num, text, own.status, own.num, own.text.asSlice(), own.body.items());
    }
    const taped = p.now(number) orelse late: {
        if (i == null) p.differ("call {d} of the game, of kind {d}, is not at its place on the tape", .{ number, kind });
        if (i == null or !tapeWait(p, i.?, number)) {
            p.forget(number);
            return own;
        }
        break :late p.answer(number).?;
    };
    if (form == .own) return own;
    if (kind == 137 and !tape.within(taped.text, own.text.asSlice())) {
        p.note("this GPU has lower limits or fewer formats than that of the recording", .{});
        return own;
    }
    // Its file is of this host, and `textCall` gave it the boxes of the tape.
    if (kind == 149 and own.status == 200 and taped.status == 200) return own;
    dropAnswer(own);
    return answerBytes(taped.status, taped.num, taped.text, taped.body);
}

/// Park until the tape is at the answer to call `number`. False: the task was canceled.
fn tapeWait(p: *tape.Player, i: *Info, number: u32) bool {
    const seq = sched.beginWait() orelse return false;
    p.wait(number, .{ .task = i.id, .seq = seq });
    return sched.endWait();
}

/// No task can run: the next answer of the tape goes to its task. False: the tape waits for a turn,
/// for a call, or for an answer of this host.
fn tapeWake() bool {
    const p = tape.player() orelse return false;
    const w = p.wake() orelse return false;
    sched.wakeIf(w.task, w.seq);
    return true;
}

/// The flags for `init!` of the page of the recording. Null with no tape.
pub fn tapeFlags() ?[]const u8 {
    if (!TRACE) return null;
    return if (tape.player()) |p| p.tape.flags else null;
}

fn hostCall(kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    switch (kind) {
        0 => return answer(0, 0, ""),
        5 => return answer(200, @bitCast(nowMs()), ""),
        // The current URL: none on macOS.
        6 => return answer(200, 0, ""),
        // Core `Http.open!` and its `Transfer` (F10, kinds 105 to 109): macOS and Android have no HTTP
        // transfers yet (0.0.5), so each answers a network error that says so (on or off a task).
        105...109 => return answer(3, 0, if (builtin.abi.isAndroid()) "HTTP transfers (Http.open!): not on Android yet" else "HTTP transfers (Http.open!): not on macOS yet"),
        4 => return randomBytes(num),
        16 => return digest(text, body),
        70 => return if (store.get(num, text)) |v| answer(200, 0, v) else answer(7, 0, ""),
        // A canceled task writes nothing (status 2), as on the web.
        71 => {
            if (canceledTask()) return answer(2, 0, "");
            store.set(num, text, body);
            return answer(200, 0, "");
        },
        72 => {
            if (canceledTask()) return answer(2, 0, "");
            store.remove(num, text);
            return answer(200, 0, "");
        },
        73 => {
            const ks = store.keysText(num);
            defer gpa.free(ks);
            return answerBytes(200, 0, "", ks);
        },
        74 => return getBytes(num, text),
        75 => {
            if (canceledTask()) return answer(2, 0, "");
            setBytes(num, text, body);
            return answer(200, 0, "");
        },
        76 => {
            if (canceledTask()) return answer(2, 0, "");
            clearArea(num);
            return answer(200, 0, "");
        },
        // Durable storage: UserDefaults persists itself, so it is always granted (`num` 1).
        77 => return answer(200, 1, ""),
        84 => return fileCall(kind, num, text),
        // The pointer (EV7): `Ctx.release_pointer!` (say kind 13) and `Ctx.unlock_pointer!` (14) as
        // call kinds 90 and 91, `text` the pointer id; the host sets its state, no wait.
        90 => {
            boink_host_pointer(1, std.fmt.parseInt(u64, text, 10) catch 0);
            return answer(200, 0, "");
        },
        91 => {
            boink_host_pointer(2, 0);
            return answer(200, 0, "");
        },
        // The router (RT6): a command of the port `boink.nav` (say kind 6, `nav.zig`); its event
        // is delivered after the handler. And `ctx.focus!` (say kind 9): the host moves the
        // first responder after the turn (`boink_engine_ask`).
        92 => {
            nav.command(text);
            return answer(200, 0, "");
        },
        93 => {
            nav.askFocus(text);
            return answer(200, 0, "");
        },
        // `ctx.scroll_to!` (WN, say kind 3): the host scrolls a lazy list after the turn.
        94 => {
            nav.askScroll(text);
            return answer(200, 0, "");
        },
        // `Frame.tell!` (say kind 6, the port `boink.tell`). An app with no game drops the text.
        95 => {
            if (tell_game) |f| f(text);
            return answer(200, 0, "");
        },
        83 => return answer(if (store.release(num)) 200 else 4, 0, ""),
        // `io.exclusive!` ends a hold (the task's end does too, `onEnd`).
        79 => return answer(if (locks.release(num)) 200 else 4, 0, ""),
        11, 14 => {
            if (current()) |i| if (i.canceled) return answer(200, 0, "");
            engine.log(text);
            return answer(200, 0, "");
        },
        // `GpuDevice.free!` (no wait): the GPU thread frees the handle in order.
        127 => if (gpu_on) {
            gpuFree(num);
            return answer(200, 0, "");
        },
        // `Asset.close!`, `Audio.play!` and a pack: no wait and no answer. A file and the sound device
        // are there only after a call that started the library.
        147, 155, 156 => {
            const m = media.running() orelse return answer(3, 0, no_media);
            m.table.tell(m.svc, kind, num, body.ptr, body.len);
            return answer(200, 0, "");
        },
        21, 22, 25, 28 => if (socketCalls()) |s| return s.now(kind, num, text, body),
        // `Ctx.root` (F4): the next `Host.start!` is owned by the root block.
        65 => {
            root_next = true;
            top_next = text.len > 0;
            return answer(200, 0, "");
        },
        // `Cmd` (say kind 15): the next reply (`Host.timer!`) is quiet.
        66 => {
            A.QUIET_NEXT = true;
            return answer(200, 0, "");
        },
        else => {},
    }
    const i = current() orelse {
        if (call_kinds.runsInTask(kind)) guard.fatal("Host.call!: this kind runs in a task");
        return answer(3, 0, not_here);
    };
    if (@hasDecl(@import("root"), "boink_test_entries")) {
        if (stagedAnswer(i, kind, text)) |a| return a;
    }
    switch (kind) {
        2 => {
            note("t{d} sleep {d}", .{ i.serial, num });
            const ok = sched.sleepFor(num *| ns_per_ms);
            if (!ok) note("t{d} sleep: canceled", .{i.serial});
            return waitStatus(ok);
        },
        3 => return waitStatus(sched.yieldTurn()),
        13 => {
            const seq = sched.beginWait() orelse return waitStatus(false);
            parked.append(gpa, .{ .id = i.id, .seq = seq }) catch oom();
            return waitStatus(sched.endWait());
        },
        12 => {
            cancelKey(i.anchor, text, null);
            return answer(200, 0, "");
        },
        17 => {
            if (i.canceled) return answer(200, 0, "");
            // `num` 1 (`first!`): a live task that holds the key keeps it; this one gets 7.
            if (num & 1 != 0) {
                if (findKey(i.anchor, text)) |n| {
                    const id = keys.items[n].id;
                    for (live.items) |o| {
                        if (o.id == id and o != i and !o.canceled) {
                            note("t{d} key {s} held", .{ i.serial, text });
                            return answer(7, 0, "");
                        }
                    }
                }
            }
            enterKey(i, text);
            return answer(200, 0, "");
        },
        1 => return http(i, num, text, body),
        // An `Io.restrict` without `net` answers this one itself.
        19 => return answer(200, 0, ""),
        20, 23, 24 => return if (socketCalls()) |s| s.wait(i, kind, num, text) else answer(0, 0, not_here),
        45, 47 => return svc_desktop.call(kind, num, text, body),
        50...56 => return if (svc_io.on) svc_io.process(i, kind, num, text, body) else answer(3, 0, "processes: " ++ not_here ++ " yet"),
        80, 81 => return fileCall(kind, num, text),
        78 => return lockTake(i, text),
        82 => return save(i, num, text, body),
        40, 41 => return clipboard(i, kind, text),
        140 => return jobSubmit(i, text, body),
        141 => return jobWait(i, num),
        142 => {
            jobs.cancel(num);
            return answer(200, 0, "");
        },
        // `core.Worker` services (hostlib/jobs).
        150 => {
            if (i.canceled) return answer(2, 0, "");
            if (!jobs.servicesOn()) return answer(11, 0, "no services in main");
            return jobWait(i, jobs.open(i.id, text, body));
        },
        151 => {
            if (TRACE) spec_host.record("worker close");
            jobs.close(num);
            return answer(200, 0, "");
        },
        152 => {
            if (i.canceled) return answer(2, 0, "");
            const id = jobs.askPort(i.id, num, body) orelse return answer(12, 0, "");
            return jobWait(i, id);
        },
        240 => return workWait(i, num),
        // The kinds of core `GpuDevice`, `Gpu` and `Render` (hostlib/gpu/api.zig).
        120...138 => return if (gpu_on) gpuCall(i, kind, num, text, body) else answer(3, 0, not_here),
        143...146, 153, 154, 159 => return mediaCall(i, kind, num, text, body),
        149 => return textCall(i, num, text, body),
        // Free numbers.
        139, 148 => return answer(3, 0, not_here),
        // `Controls.labels!`.
        157 => return if (key_labels.len > 0) answer(200, 0, key_labels) else answer(3, 0, not_here),
        158 => return facts(),
        // Media (core `Media`, design 0010 web-apis 3.3): macOS and the Linux test host.
        160...179 => return if (svc_media.on) svc_media.call(i, kind, num, text, body) else answer(3, 0, media_not_here),
        // System services (design 0010): a file each, all status 3 until their step.
        180...189 => return svc_desktop.call(kind, num, text, body),
        190...199 => return svc_folders.call(kind, num, text, body),
        200...209 => return svc_region.call(kind, num, text, body),
        210...219 => return svc_tcp.call(i, kind, num, text, body),
        220...226 => return svc_sqlite.call(i, kind, num, text, body),
        // No standard input in an app: end of input (status 0, as on the web).
        10 => return answer(0, 0, ""),
        else => {
            // A kind with no service here answers 3 (`NotHere`), never 0.
            note("t{d} kind {d}: not on this host", .{ i.serial, kind });
            return answer(3, 0, not_here);
        },
    }
}

// A test run: a spec's `(host-answer "io KIND" ...)` answers the call, and the host records
// `io KIND "TEXT"`. A held answer waits until the task is canceled.
fn stagedAnswer(i: *Info, kind: u32, text: []const u8) ?Answer {
    var buf: [16]u8 = undefined;
    const name = std.fmt.bufPrint(&buf, "io {d}", .{kind}) catch unreachable;
    const staged = spec_host.take(name) orelse return null;
    const line = std.fmt.allocPrint(gpa, "{s} \"{s}\"", .{ name, text }) catch oom();
    defer gpa.free(line);
    spec_host.record(line);
    if (!staged.hold) return answer(staged.status, 0, staged.text);
    note("t{d} {s}: held", .{ i.serial, name });
    while (sched.sleepFor(std.time.ns_per_hour)) {}
    return waitStatus(false);
}

/// `$HOME/Library/Application Support/<$BOINK_APP_NAME or boink-app>` in `buf`; null without
/// a home folder. The sandbox of macOS puts `HOME` in the app's container.
pub fn appSupportDir(buf: []u8) ?[]const u8 {
    const home = getenv("HOME") orelse return null;
    const app = if (getenv("BOINK_APP_NAME")) |n| std.mem.span(n) else "boink-app";
    return std.fmt.bufPrint(buf, "{s}/Library/Application Support/{s}", .{ std.mem.span(home), app }) catch null;
}

// Kind 78 (`io.exclusive!` takes a lock, ST10): the file `<dir>/<name>.lock` under `flock`, tried
// every `Locks.POLL_MS` on the task's scheduler, so a canceled task stops waiting at once and
// the main thread never blocks. `<dir>` (made with its missing parents) is `$BOINK_LOCK_DIR`, else
// on macOS and iOS `$HOME/Library/Application Support/<$BOINK_APP_NAME or boink-app>/boink-locks`; a test
// run (and a process with neither, and every Android process without the variable) holds names only. The hold belongs to the task: `onEnd` ends it.
// 200 and the hold's number; 6 when this task holds the name already or the file fails; 2
// when canceled.
fn lockTake(i: *Info, name: []const u8) Answer {
    if (i.canceled) {
        _ = sched.beginWait();
        return waitStatus(false);
    }
    var buf: [1024]u8 = undefined;
    const dir: ?[]const u8 = if (TRACE) null else if (getenv("BOINK_LOCK_DIR")) |d| std.mem.span(d) else if (!builtin.os.tag.isDarwin()) null else if (appSupportDir(&buf)) |app_dir| blk: {
        const sub = std.fmt.bufPrint(buf[app_dir.len..], "/boink-locks", .{}) catch break :blk null;
        break :blk buf[0 .. app_dir.len + sub.len];
    } else null;
    while (true) {
        switch (locks.tryTake(dir, i.serial, name)) {
            .held => |n| {
                note("t{d} lock l{d} {s}", .{ i.serial, n, name });
                return answer(200, n, "");
            },
            .nested => return answer(6, 0, "exclusive: already held by this task"),
            .failed => |why| return answer(6, 0, why),
            .busy => if (!sched.sleepFor(Store.Locks.POLL_MS *| ns_per_ms)) {
                note("t{d} lock {s}: canceled", .{ i.serial, name });
                return waitStatus(false);
            },
        }
    }
}

// Kinds 74 to 76: bytes are kept as standard padded base64 text in the same maps (and the
// `boinkStorage` dictionary) as kinds 70 and 71, so one key reads either way. There is no
// quota on this host (UserDefaults), so no write answers 8.

/// Kind 74: the bytes of a key; 7 missing, 6 when the stored text is not base64.
fn getBytes(num: u64, key: []const u8) Answer {
    const v = store.get(num, key) orelse return answer(7, 0, "");
    const dec = std.base64.standard.Decoder;
    const n = dec.calcSizeForSlice(v) catch return answer(6, 0, "not base64");
    const buf = gpa.alloc(u8, n) catch oom();
    defer gpa.free(buf);
    dec.decode(buf, v) catch return answer(6, 0, "not base64");
    return answerBytes(200, 0, "", buf);
}

/// Kind 75: store `bytes` as base64 text.
fn setBytes(num: u64, key: []const u8, bytes: []const u8) void {
    const enc = std.base64.standard.Encoder;
    const buf = gpa.alloc(u8, enc.calcSize(bytes.len)) catch oom();
    defer gpa.free(buf);
    store.set(num, key, enc.encode(buf, bytes));
}

/// Kind 76: remove every key of the area (each removal is written back).
fn clearArea(num: u64) void {
    const m = &store.areas[if (num == 0) 0 else 1];
    const ks = gpa.alloc([]u8, m.count()) catch oom();
    defer gpa.free(ks);
    for (m.keys(), 0..) |k, n| ks[n] = gpa.dupe(u8, k) catch oom();
    for (ks) |k| {
        store.remove(num, k);
        gpa.free(k);
    }
}

/// Kind 16: the hash of `bytes` by the algorithm named in `alg` (status 0: unknown).
fn digest(alg: []const u8, bytes: []const u8) Answer {
    var out: [64]u8 = undefined;
    const h = Store.digest(alg, bytes, &out) orelse return answer(0, 0, "unknown digest");
    return answerBytes(200, 0, "", h);
}

// ---------------------------------------------------------------- picked files (M13)
//
// Kinds 80 (read: `text` "" the whole file, or "START\tLEN"), 81 (digest: `text` the
// algorithm) and 84 (URL) of a handle `num`: 4 when it went, 8 a whole read over 256 MiB
// (`num` the size; kind 81 has no bound), 6 unreadable (`text` why).

fn fileCall(kind: u32, num: u64, text: []const u8) Answer {
    const f = store.find(num) orelse return answer(4, 0, "");
    if (f.folder and kind != 84) return answer(6, 0, "cannot read a folder");
    if (kind == 84) {
        const u = store.url(f);
        defer gpa.free(u);
        return answer(200, 0, u);
    }
    var at: u64 = 0;
    var len: u64 = std.math.maxInt(u64);
    const ranged = kind == 80 and text.len > 0;
    if (ranged) {
        var it = std.mem.splitScalar(u8, text, '\t');
        at = std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
        len = std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
    }
    // A file on disk is read on the IO pool; a spec's file (bytes in memory) and the hosts
    // without a pool read here, at once.
    if (svc_io.on and f.bytes == null) {
        const i = current() orelse {
        if (call_kinds.runsInTask(kind)) guard.fatal("Host.call!: this kind runs in a task");
        return answer(3, 0, not_here);
    };
        if (kind == 81) return svc_io.digest(i, f.path, text);
        if (!ranged and f.size > Store.MAX_READ) return answer(8, f.size, "");
        return svc_io.read(i, f.path, at, if (ranged) len else f.size);
    }
    if (kind == 81) {
        // Streamed in chunks: no size bound, never the whole file in memory (MC7). `text` is
        // `ALG`, or `ALG\tSTART\tLEN` for a part (`Store.DigestSpec`).
        var out: [64]u8 = undefined;
        const h = store.digestFile(f, text, Store.DIGEST_CHUNK, &out) catch |e| return switch (e) {
            error.UnknownAlg => answer(6, 0, "unknown digest"),
            error.Unreadable => answer(6, 0, "cannot read the file"),
        };
        return answerBytes(200, 0, "", h);
    }
    const bytes = store.read(f, at, len, !ranged) catch |e| return switch (e) {
        error.TooLarge => answer(8, f.size, ""),
        error.Unreadable => answer(6, 0, "cannot read the file"),
    };
    defer gpa.free(bytes);
    return answerBytes(200, 0, "", bytes);
}

// Kind 82, a save: `num` 0 saves `body`, a handle saves a copy of that file; `text` the
// suggested name. Swift shows the save panel (`boink_host_save`) and answers with
// `boink_engine_save_done`: 200 and where it went, 7 dismissed, 6 failed. A test run
// records the save under its suggested name and answers at once (`store.record`).

/// Swift: show the save panel for save `id` with the suggested name; write `body`, or copy
/// the file at `path` when `path_len` > 0 (all borrowed for the call).
extern fn boink_host_save(id: u32, name: [*]const u8, name_len: usize, body: [*]const u8, body_len: usize, path: [*]const u8, path_len: usize) void;

const SaveWait = struct { id: u32, task: TaskId, seq: u32, done: bool = false, status: u16 = 0, where: []u8 = &.{} };
var save_waits: std.ArrayList(SaveWait) = .empty;
var save_serial: u32 = 0;
var files_sim = false;

/// Test runs: saves are recorded, no panel (`boink_engine_test_files_sim`).
pub fn filesSim(on: bool) void {
    if (TRACE) files_sim = on;
}

fn save(i: *Info, num: u64, name: []const u8, body: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    // Owned: the handle may go while the panel is open.
    var path: []u8 = &.{};
    defer gpa.free(path);
    var copy: []const u8 = body;
    var owned: ?[]u8 = null;
    defer if (owned) |o| gpa.free(o);
    if (num != 0) {
        const f = store.find(num) orelse return answer(4, 0, "");
        path = gpa.dupe(u8, f.path) catch oom();
        if (TRACE and files_sim and svc_io.on and f.bytes == null) return saveDiskCopy(i, path, name);
        if (TRACE and files_sim) {
            owned = store.read(f, 0, f.size, true) catch return answer(6, 0, "cannot read the file");
            copy = owned.?;
        }
    }
    if (TRACE and files_sim) {
        note("t{d} save {s}", .{ i.serial, name });
        store.record(name, copy);
        return answer(200, 0, name);
    }
    const seq = sched.beginWait() orelse return answer(2, 0, "");
    save_serial += 1;
    const id = save_serial;
    save_waits.append(gpa, .{ .id = id, .task = i.id, .seq = seq }) catch oom();
    boink_host_save(id, name.ptr, name.len, copy.ptr, if (num != 0) 0 else copy.len, path.ptr, path.len);
    const ok = sched.endWait();
    const n = for (save_waits.items, 0..) |w, k| {
        if (w.id == id) break k;
    } else guard.fatal("save: a wait without its entry");
    const w = save_waits.swapRemove(n);
    defer gpa.free(w.where);
    if (!ok or !w.done) return answer(2, 0, "");
    // macOS: the panel gave the place, and the copy of a picked file is made on the IO pool.
    if (svc_io.on and w.status == 200 and path.len > 0) {
        var copied = svc_io.copy(i, path, w.where);
        if (copied.status == 200) {
            copied.text.decref(&engine.HOST);
            copied.text = rocStr(w.where);
        }
        return copied;
    }
    return answer(w.status, 0, w.where);
}

/// A test run's save of a file on disk: the copy and its read run on the IO pool, and the
/// bytes of the copy are recorded under `name`.
fn saveDiskCopy(i: *Info, src: []const u8, name: []const u8) Answer {
    const dest = std.fmt.allocPrint(gpa, "{s}.saved", .{src}) catch oom();
    defer gpa.free(dest);
    const copied = svc_io.copy(i, src, dest);
    if (copied.status != 200) return copied;
    var got = svc_io.readWhole(i, dest);
    defer got.body.decref(&engine.HOST);
    if (got.status != 200) return got;
    note("t{d} save {s}", .{ i.serial, name });
    store.record(name, got.body.items());
    return answer(200, 0, name);
}

fn saveDoneMain(id: u32, status: u16, where: []const u8) void {
    for (save_waits.items) |*w| if (w.id == id and !w.done) {
        w.done = true;
        w.status = status;
        w.where = gpa.dupe(u8, where) catch oom();
        sched.wakeIf(w.task, w.seq);
        return;
    };
}

const SaveArgs = struct { id: u32, status: u16, where: []const u8 };
fn doSaveDone(ctx: *anyopaque) void {
    const a: *SaveArgs = @ptrCast(@alignCast(ctx));
    saveDoneMain(a.id, a.status, a.where);
}

/// `boink_engine_save_done`: an entry of the main thread, then the tasks run.
pub fn saveDone(id: u32, status: u16, where: []const u8) void {
    var a = SaveArgs{ .id = id, .status = status, .where = where };
    A.external("boink_engine_save_done", &doSaveDone, &a);
}

// ---------------------------------------------------------------- web APIs (design 0010 web-apis 3.1)

/// Kind 4 (`Io.random_bytes!`): `num` bytes of the OS CSPRNG; 6 for more than `MAX_RANDOM`.
const MAX_RANDOM = 65536;

// Darwin and bionic have `arc4random_buf`; glibc (the Linux test host) has `getrandom`.
extern fn arc4random_buf(buf: [*]u8, n: usize) void;
extern fn getrandom(buf: [*]u8, n: usize, flags: c_uint) isize;

fn randomBytes(num: u64) Answer {
    if (num > MAX_RANDOM) return answer(6, 0, "random bytes: at most 65536");
    const out = gpa.alloc(u8, @intCast(num)) catch oom();
    defer gpa.free(out);
    if (builtin.os.tag.isDarwin() or builtin.abi.isAndroid()) {
        arc4random_buf(out.ptr, out.len);
    } else {
        var got: usize = 0;
        while (got < out.len) {
            const r = getrandom(out.ptr + got, out.len - got, 0);
            if (r < 0) return answer(6, 0, "random bytes: getrandom failed");
            got += @intCast(r);
        }
    }
    return answerBytes(200, 0, "", out);
}

/// The text of the media kinds 160 to 179 (core `Media`) where `svc_media.zig` is off.
const media_not_here = if (builtin.abi.isAndroid() or @hasDecl(@import("root"), "boink_no_media")) "the microphone and camera: not on Android yet" else "the microphone and camera: not on iOS yet";

// Kinds 40 (`Clipboard.text!`) and 41 (`Clipboard.set_text!`): the host's clipboard
// (`boink_host_clipboard`, op 0 reads, 1 writes `text`). The host answers at once (200 and
// the text, 7 empty, 5 denied, 3 not here with the reason), or with 0 and later through
// `boink_engine_clipboard_done` (Android and iOS); then the task waits as a save does. A
// canceled task reads nothing and writes nothing (status 2). A failed write is also a log line
// (`Clipboard.copy!` drops its answer).

/// The host: `id` names a later answer; a read sets `out` and `out_len` (valid until the next call).
extern fn boink_host_clipboard(id: u32, op: u32, text: [*]const u8, text_len: usize, out: *?[*]const u8, out_len: *usize) u32;

const ClipWait = struct { id: u32, task: TaskId, seq: u32, done: bool = false, status: u16 = 0, text: []u8 = &.{} };
var clip_waits: std.ArrayList(ClipWait) = .empty;
var clip_serial: u32 = 0;

/// A call of the host's clipboard and its answer.
const ClipCall = struct { id: u32, op: u32, text: []const u8, out: ?[*]const u8 = null, out_len: usize = 0, status: u32 = 0 };
fn clipCallOnMain(ctx: *anyopaque) void {
    const c: *ClipCall = @ptrCast(@alignCast(ctx));
    c.status = boink_host_clipboard(c.id, c.op, c.text.ptr, c.text.len, &c.out, &c.out_len);
}

fn clipboard(i: *Info, kind: u32, text: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    clip_serial += 1;
    const id = clip_serial;
    var request: ClipCall = .{ .id = id, .op = if (kind == 41) 1 else 0, .text = text };
    // AppKit runs on the main stack, not the task's fiber.
    sched.callOnMain(&clipCallOnMain, &request);
    if (request.status != 0) return clipAnswer(i, kind, @intCast(@min(request.status, std.math.maxInt(u16))), if (request.out) |p| p[0..request.out_len] else "");
    // The host answers in a later turn, so the wait is in place before its answer.
    const seq = sched.beginWait() orelse return answer(2, 0, "");
    clip_waits.append(gpa, .{ .id = id, .task = i.id, .seq = seq }) catch oom();
    const ok = sched.endWait();
    const n = for (clip_waits.items, 0..) |w, k| {
        if (w.id == id) break k;
    } else guard.fatal("clipboard: a wait without its entry");
    const w = clip_waits.swapRemove(n);
    defer gpa.free(w.text);
    if (!ok or !w.done) return answer(2, 0, "");
    return clipAnswer(i, kind, w.status, w.text);
}

fn clipAnswer(i: *Info, kind: u32, status: u16, text: []const u8) Answer {
    note("t{d} clipboard {s} {d}", .{ i.serial, if (kind == 41) "write" else "read", status });
    if (kind == 41 and status != 200) {
        var buf: [256]u8 = undefined;
        engine.log(std.fmt.bufPrint(&buf, "clipboard: the write failed (status {d}) {s}", .{ status, text[0..@min(text.len, 160)] }) catch "clipboard: the write failed");
    }
    // A write answers no text but a reason.
    return answer(status, 0, if (kind == 41 and status == 200) "" else text);
}

fn clipDoneMain(id: u32, status: u16, text: []const u8) void {
    for (clip_waits.items) |*w| if (w.id == id and !w.done) {
        w.done = true;
        w.status = status;
        w.text = gpa.dupe(u8, text) catch oom();
        sched.wakeIf(w.task, w.seq);
        return;
    };
}

const ClipArgs = struct { id: u32, status: u16, text: []const u8 };
fn doClipDone(ctx: *anyopaque) void {
    const a: *ClipArgs = @ptrCast(@alignCast(ctx));
    clipDoneMain(a.id, a.status, a.text);
}

/// `boink_engine_clipboard_done`: an entry of the main thread, then the tasks run. An answer
/// for a task that was canceled, or a second answer, is dropped.
pub fn clipboardDone(id: u32, status: u16, text: []const u8) void {
    var a = ClipArgs{ .id = id, .status = status, .text = text };
    A.external("boink_engine_clipboard_done", &doClipDone, &a);
}

// ---------------------------------------------------------------- workers (kind 240, M18)
//
// `Worker.submit!` hands a pure job to `workers.zig` (`Host.work!`), which runs it on a
// worker thread; `Worker.await!` waits for its answer here (`Host.call!` kind 240, num the
// job's id): status 3 done (then `Host.work_take!`), 2 canceled, 7 timed out, 11 lost (the
// text says why), 12 refused. The wait is a cancellation point: a canceled asker cancels its
// jobs (`onCancel`), and so does an asker that ends (`onEnd`).

/// `Host.work!`: from a task only (its jobs go with it). Takes the thunk.
pub fn work(spec: []const u8, thunk: Callable) u64 {
    const i = current() orelse {
        Glue.decref(thunk);
        return 0;
    };
    if (i.canceled) {
        note("t{d} work dropped (canceled)", .{i.serial});
        Glue.decref(thunk);
        return 0;
    }
    return workers.submit(i.id, spec, thunk);
}

fn workWait(i: *Info, id: u64) Answer {
    if (id == 0) return answer(if (i.canceled) 2 else 12, 0, "");
    while (true) {
        if (workers.answerOf(id)) |a| {
            const r = answer(a.status, 0, a.msg);
            workers.release(id);
            return r;
        }
        const seq = sched.beginWait() orelse {
            workers.cancel(id);
            return answer(2, 0, "");
        };
        workers.setWaiter(id, .{ .task = i.id, .seq = seq });
        if (!sched.endWait()) {
            workers.cancel(id);
            return answer(2, 0, "");
        }
    }
}

fn workWake(w: workers.Waiter) void {
    sched.wakeIf(w.task, w.seq);
}

fn workNote(msg: []const u8) void {
    note("{s}", .{msg});
}

fn doWorkDone(_: *anyopaque) void {
    workers.deliver();
    jobs.deliver();
    if (svc_io.on) svc_io.deliver();
    deliverLibraries();
    if (after_work) |f| f();
}

/// `await-work` of a test run, for the IO pool: 1 a completion waits, 0 no wait, 2 timed out.
pub fn ioWaitReply(ms: u64) u32 {
    return if (svc_io.on) svc_io.waitReply(ms) else 0;
}

/// A setup file of a spec written to disk (`host-answer "file-on-disk"`): its path in `buf`.
pub fn diskFile(buf: []u8, name: []const u8, bytes: []const u8) ?[]const u8 {
    return if (svc_io.on) svc_io.diskFile(buf, name, bytes) else null;
}

/// Called at the end of `boink_engine_work_done` (the arrival turn of `frame_loop.zig`).
pub var after_work: ?*const fn () void = null;
/// Takes the text of a `Frame.tell!` (frame_loop.zig).
pub var tell_game: ?*const fn (text: []const u8) void = null;

// ---------------------------------------------------------------- core.Worker (kinds 140 to 142)
//
// `core.Worker` jobs are bytes (hostlib/jobs): 140 submits (`text` `NAME\tTIMEOUT_MS\tON_CANCEL\t...`,
// `body` the input; `num` the id), 141 waits (200 and the output; 2 canceled, 7 timed out, 11
// lost with why), 142 cancels. The wait is a cancellation point; the asker's cancel or end
// cancels its jobs (`onCancel`, `onEnd`).

fn jobSubmit(i: *Info, text: []const u8, body: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    return answer(200, jobs.submit(i.id, text, body), "");
}

fn jobWait(i: *Info, id: u64) Answer {
    while (true) {
        if (jobs.answerOf(id)) |a| {
            var r = answerBytes(a.status, a.num, a.text, if (a.hold == null) a.body else "");
            // The job's own list, with a reference of the task's: no copy (perf-010 P13).
            if (a.hold) |h| r.body = engine.JobGlue.take(h);
            jobs.release(id);
            return r;
        }
        const seq = sched.beginWait() orelse {
            jobs.cancel(id);
            return answer(2, 0, "");
        };
        jobs.setWaiter(id, .{ .task = i.id, .seq = seq });
        if (!sched.endWait()) {
            jobs.cancel(id);
            return answer(2, 0, "");
        }
    }
}

fn jobNotify(w: jobs.Waiter) void {
    sched.wakeIf(w.task, w.seq);
}

extern fn boink_host_work_wake() void;
fn jobWake() void {
    boink_host_work_wake();
}

/// `boink_engine_work_done`: an entry of the main thread; then the tasks run.
pub fn workDone() void {
    var unit: u8 = 0;
    A.external("boink_engine_work_done", &doWorkDone, &unit);
}

// ---------------------------------------------------------------- GPU kinds 120 to 131 (GPU14)
//
// One `gpu.Service` (hostlib/gpu) per run, started at the first GPU kind or surface event; it
// makes the device at the first kind (design 6.2: one device per app). A waiting kind submits
// the request with the task as its scope, then waits as 141 does. The GPU thread wakes the host
// (`gpuWake`); `boink_engine_work_done` takes the answers (`gpuDeliver`) and wakes their tasks.
// A canceled wait cancels the request; a late answer is dropped. Kind 127 is in `call`.

const GpuWait = struct { ticket: u64, task: TaskId, seq: u32 = 0, answer: ?gpu_api.Answer = null, dropped: bool = false };
/// The service of `libboink_gpu.a` (null: not started).
var gpu_svc: ?*anyopaque = null;
var gpu_waits: std.ArrayList(GpuWait) = .empty;
/// Set when a wake went to the host and `boink_engine_work_done` has not run yet. For the answers of the
/// GPU service, of `libboink_media` and of the text thread.
var gpu_woken = std.atomic.Value(bool).init(false);
/// Their answers since the last delivery (`gpu_m`): the wait of a test run.
var gpu_ready: u32 = 0;
var gpu_m: std.c.pthread_mutex_t = .{};
var gpu_cv: std.c.pthread_cond_t = .{};
extern fn pthread_mutex_lock(m: *std.c.pthread_mutex_t) c_int;
extern fn pthread_mutex_unlock(m: *std.c.pthread_mutex_t) c_int;
extern fn pthread_cond_broadcast(cv: *std.c.pthread_cond_t) c_int;
extern fn pthread_cond_timedwait(cv: *std.c.pthread_cond_t, m: *std.c.pthread_mutex_t, abs: *const GpuTimespec) c_int;
extern fn clock_gettime(id: c_int, ts: *GpuTimespec) c_int;
const GpuTimespec = extern struct { sec: i64, nsec: i64 };

/// The text of status 3 for the GPU range.
pub const not_here = if (builtin.abi.isAndroid()) "not on android" else if (builtin.os.tag == .ios) "not on ios" else "not on macos";

/// The loaded table of `libboink_gpu.dylib` (macOS); null until a load succeeds.
var gpu_loaded: ?*const gpu_api.Api = null;
extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
extern fn dlsym(lib: *anyopaque, name: [*:0]const u8) ?*anyopaque;
/// Where an app keeps the library: the bundle's Frameworks (scripts/macos.sh bundle), else beside
/// the program.
const gpu_paths = [_][*:0]const u8{ "@executable_path/../Frameworks/libboink_gpu.dylib", "@executable_path/libboink_gpu.dylib" };

fn gpuOpen() ?*anyopaque {
    // A test host takes the library of `$BOINK_GPU_LIB` alone (the Linux sink has no other).
    if (@hasDecl(@import("root"), "boink_test_entries")) {
        if (getenv("BOINK_GPU_LIB")) |p| return dlopen(p, 2); // RTLD_NOW
    }
    for (gpu_paths) |p| if (dlopen(p, 2)) |h| return h;
    return null;
}

/// The table of `libboink_gpu`: linked (Android, a weak reference) or loaded (macOS).
fn gpuTable() ?*const gpu_api.Api {
    if (parts.given.gpu_api) |p| {
        const t: *const gpu_api.Api = @ptrCast(@alignCast(p));
        return if (t.version == gpu_api.version) t else null;
    }
    if (gpu_load) {
        if (gpu_loaded) |t| return t;
        const h = gpuOpen() orelse return null;
        const t: *const gpu_api.Api = @ptrCast(@alignCast(dlsym(h, "boink_gpu_api") orelse return null));
        if (t.version != gpu_api.version) return null;
        gpu_loaded = t;
        return t;
    }
    // iOS has no weak names for a static library: its host gives the table.
    if (builtin.os.tag.isDarwin()) return null;
    // Hidden: the link resolves it (to null without the archive), so the .so has no dynamic name for it.
    var weak = @extern(?*const gpu_api.Api, .{ .name = "boink_gpu_api", .linkage = .weak, .visibility = .hidden });
    // Volatile: else the optimizer takes the extern for readable and reads it before the null check.
    const t = @as(*volatile ?*const gpu_api.Api, &weak).* orelse return null;
    return if (t.version == gpu_api.version) t else null;
}

/// The host's name in the service's texts.
const gpu_host = if (gpu_load) "macos" else if (builtin.os.tag == .ios) "ios" else "android";

fn gpuService() ?*anyopaque {
    if (gpu_svc) |g| return g;
    const t = gpuTable() orelse return null;
    gpu_svc = t.start(&gpuWake, null, gpu_host, gpu_host.len);
    media.setGpu(gpuForMedia());
    return gpu_svc;
}

/// The GPU service for the uploads of `libboink_media`, or null when it does not run.
fn gpuForMedia() ?media_api.Gpu {
    if (!gpu_on) return null;
    const g = gpu_svc orelse return null;
    const t = gpuTable().?;
    return .{ .ctx = g, .submit_owned = t.submit_owned, .take = @ptrCast(t.take), .drop = @ptrCast(t.drop) };
}

/// The GPU thread: an answer is ready. The host gets one wake until the next delivery.
fn gpuWake(_: ?*anyopaque, ticket: u64) callconv(.c) void {
    if (ticket != 0 and media.tookGpu(ticket)) return;
    libraryWake();
}

fn mediaWake(_: ?*anyopaque, _: u64) callconv(.c) void {
    libraryWake();
}

/// Any thread: an answer is ready.
fn libraryWake() void {
    _ = pthread_mutex_lock(&gpu_m);
    gpu_ready += 1;
    _ = pthread_cond_broadcast(&gpu_cv);
    _ = pthread_mutex_unlock(&gpu_m);
    if (!TRACE and !gpu_woken.swap(true, .acq_rel)) boink_host_work_wake();
}

fn gpuFind(ticket: u64) ?usize {
    for (gpu_waits.items, 0..) |w, n| if (w.ticket == ticket) return n;
    return null;
}

fn gpuCall(i: *Info, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    const t = gpuTable() orelse return answer(3, 0, if (gpu_load) "core GpuDevice: libboink_gpu.dylib is not in this app" else "core GpuDevice is not linked into this app (libboink_gpu.a)");
    const g = gpuService() orelse return answer(8, 0, "the GPU thread did not start");
    const ticket = t.submit(g, kind, num, text.ptr, text.len, body.ptr, body.len, i.id);
    if (ticket == 0) return answer(8, 0, "out of memory");
    gpu_waits.append(gpa, .{ .ticket = ticket, .task = i.id }) catch oom();
    note("t{d} gpu {d}: asked", .{ i.serial, kind });
    while (true) {
        const n = gpuFind(ticket).?;
        if (gpu_waits.items[n].answer) |a| {
            var x = a;
            defer t.drop(g, &x);
            _ = gpu_waits.swapRemove(n);
            note("t{d} gpu {d}: {d}", .{ i.serial, kind, x.status });
            if (kind == 120 and x.status == 200 and !TRACE) gpuNoteDevice(if (x.text) |p| p[0..x.text_len] else "");
            return answerBytes(x.status, x.num, if (x.text) |p| p[0..x.text_len] else "", if (x.body) |p| p[0..x.body_len] else "");
        }
        const seq = sched.beginWait() orelse return gpuDrop(t, g, n);
        gpu_waits.items[n].seq = seq;
        if (!sched.endWait()) return gpuDrop(t, g, gpuFind(ticket).?);
    }
}

/// The adapter of the device, once, to the host log (the device items of tests/android/device.py).
var gpu_noted = false;
fn gpuNoteDevice(name: []const u8) void {
    if (gpu_noted) return;
    gpu_noted = true;
    var buf: [300]u8 = undefined;
    engine.log(std.fmt.bufPrint(&buf, "gpu: device {s}", .{name}) catch "gpu: device");
}

/// A canceled wait: the request is canceled, its answer dropped when it comes.
fn gpuDrop(t: *const gpu_api.Api, g: *anyopaque, n: usize) Answer {
    gpu_waits.items[n].dropped = true;
    t.cancel(g, gpu_waits.items[n].ticket);
    return answer(2, 0, "");
}

/// `boink_engine_work_done`: take the answers that are ready and wake their tasks.
fn deliverLibraries() void {
    gpu_woken.store(false, .release);
    _ = pthread_mutex_lock(&gpu_m);
    gpu_ready = 0;
    _ = pthread_mutex_unlock(&gpu_m);
    if (gpu_on) gpuDeliver();
    libraryDeliver();
}

fn gpuDeliver() void {
    const g = gpu_svc orelse return;
    const t = gpuTable().?;
    var n: usize = 0;
    while (n < gpu_waits.items.len) {
        const w = &gpu_waits.items[n];
        var a: gpu_api.Answer = .{};
        if (w.answer == null and t.take(g, w.ticket, &a) != 0) {
            if (w.dropped) {
                t.drop(g, &a);
                _ = gpu_waits.swapRemove(n);
                continue;
            }
            w.answer = a;
            sched.wakeIf(w.task, w.seq);
        }
        n += 1;
    }
}

/// The command list of one turn of the frame loop, to the GPU thread in order with the
/// kinds; false: the app has no GPU library, or no memory.
pub fn gpuFrame(list: []const u8, frame: u64, arrival: bool) bool {
    const g = gpuService() orelse return false;
    return gpuTable().?.frame_list(g, list.ptr, list.len, frame, @intFromBool(arrival)) != 0;
}

/// The lists of `gpuFrame` that the GPU thread has not begun.
pub fn gpuListsWaiting() u32 {
    const g = gpu_svc orelse return 0;
    return gpuTable().?.lists_waiting(g);
}

/// The GPU thread, 0 before its first frame list, and its work for the last one.
pub fn gpuListWork() struct { thread: i32, work_ns: u64 } {
    const g = gpu_svc orelse return .{ .thread = 0, .work_ns = 0 };
    var ns: u64 = 0;
    const thread = gpuTable().?.list_work(g, &ns);
    return .{ .thread = thread, .work_ns = ns };
}

/// The readbacks and reports of the frame lists since the last take; false: none. Drop with
/// `gpuDropFrame`.
pub fn gpuTakeFrame(out: *gpu_api.Answer) bool {
    const g = gpu_svc orelse return false;
    return gpuTable().?.take_frame(g, out) != 0;
}

pub fn gpuDropFrame(a: *gpu_api.Answer) void {
    gpuTable().?.drop(gpu_svc.?, a);
}

/// A task ended: its `Task` resources go (design 6.3).
fn gpuEndScope(id: TaskId) void {
    const g = gpu_svc orelse return;
    gpuTable().?.end_scope(g, id);
}

fn gpuFree(handle: u64) void {
    const g = gpuService() orelse return;
    gpuTable().?.free(g, handle);
}

fn gpuStop() void {
    if (gpu_svc) |g| {
        const t = gpuTable().?;
        for (gpu_waits.items) |*w| if (w.answer) |*a| t.drop(g, a);
        t.stop(g);
    }
    gpu_svc = null;
    gpu_waits.deinit(gpa);
    gpu_waits = .empty;
}

/// A test run's wait for the answers of the libraries (`await-work`): 0 none in flight, 1 an answer is ready,
/// 2 none came in `ms`.
pub fn gpuWaitReply(ms: u64) u32 {
    if ((!gpu_on or gpu_waits.items.len == 0) and !libraryBusy()) return 0;
    return gpuWaitWake(ms);
}

/// A test run's wait for the next wake of the GPU thread (`await-frame`): 1 it came (or one
/// is not delivered yet), 2 none in `ms`.
pub fn gpuWaitWake(ms: u64) u32 {
    var ts: GpuTimespec = undefined;
    _ = clock_gettime(0, &ts);
    const end_ns = @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec)) + ms * std.time.ns_per_ms;
    const abs: GpuTimespec = .{ .sec = @intCast(end_ns / std.time.ns_per_s), .nsec = @intCast(end_ns % std.time.ns_per_s) };
    _ = pthread_mutex_lock(&gpu_m);
    defer _ = pthread_mutex_unlock(&gpu_m);
    while (gpu_ready == 0) {
        if (pthread_cond_timedwait(&gpu_cv, &gpu_m, &abs) != 0) return if (gpu_ready > 0) 1 else 2;
    }
    return 1;
}

/// `boink_engine_test_picture` (boink_engine_test.h).
pub fn gpuPicture(name: []const u8, path: [*:0]const u8, colours: *u32) u64 {
    colours.* = 0;
    if (!gpu_on) return 0;
    const g = gpu_svc orelse return 0;
    const t = gpuTable().?;
    const ticket = t.screen(g, name.ptr, name.len);
    if (ticket == 0) return 0;
    var a: gpu_api.Answer = .{};
    var waited: u32 = 0;
    while (t.take(g, ticket, &a) == 0) : (waited += 1) {
        if (waited == 30_000) {
            t.cancel(g, ticket);
            return 0;
        }
        _ = std.c.nanosleep(&.{ .sec = 0, .nsec = std.time.ns_per_ms }, null);
    }
    defer t.drop(g, &a);
    const size: [2]usize = .{ @intCast(a.num >> 32), @intCast(a.num & 0xffff_ffff) };
    if (a.status != 200 or a.body_len != 4 * size[0] * size[1]) return 0;
    const file = std.c.fopen(path, "wb") orelse return 0;
    defer _ = std.c.fclose(file);
    var buf: [64]u8 = undefined;
    const head = std.fmt.bufPrint(&buf, "P6\n{d} {d}\n255\n", .{ size[0], size[1] }) catch unreachable;
    _ = std.c.fwrite(head.ptr, 1, head.len, file);
    var seen: std.StaticBitSet(4096) = .empty;
    var at: usize = 0;
    while (at < a.body_len) : (at += 4) {
        const bgr = a.body.?[at..][0..3];
        _ = std.c.fwrite(&[3]u8{ bgr[2], bgr[1], bgr[0] }, 1, 3, file);
        seen.set(@as(usize, bgr[2] >> 4) << 8 | @as(usize, bgr[1] >> 4) << 4 | bgr[0] >> 4);
    }
    colours.* = @intCast(seen.count());
    return a.num;
}

/// `boink_engine_gpu_surface` (main thread): `what` 0 the element `name` is laid out with
/// `native` (null: no window, an offscreen screen) at `w` x `h` device pixels, 1 its new size,
/// 2 it goes: this returns when the GPU thread has let go of `native`.
pub fn gpuSurface(name: []const u8, native: ?*anyopaque, w: u32, h: u32, what: u32) void {
    if (gpu_on) {
        // A surface that goes starts no service (also after boink_engine_deinit, which stopped it).
        const g = (if (gpu_load and what == 2) gpu_svc else gpuService()) orelse return;
        gpuTable().?.surface(g, name.ptr, name.len, native, w, h, what);
    }
}

// ---------------------------------------------------------------- files, sounds, saves, text
//
// Kinds 143 to 146, 153, 154 and 159 go to `libboink_media` (media.zig), and 149 to the text engine
// (text.zig), whose pixels become a file of the library. A wait is as one of the GPU.

const no_media = "libboink_media is not in this app";

/// A task that waits for `ticket` of the library, or of the text thread.
const LibWait = struct {
    ticket: u64,
    of: enum { media, text },
    watch: bool = false,
    task: TaskId,
    seq: u32 = 0,
    done: bool = false,
    answer: media_api.Answer = .{},
    sheet: text_mod.Done = .{},
};
var lib_waits: std.ArrayList(LibWait) = .empty;

/// `boink_engine_work_done`: take the answers that are ready and wake their tasks.
fn libraryDeliver() void {
    for (lib_waits.items) |*w| {
        if (w.done) continue;
        switch (w.of) {
            .media => if (media.running()) |m| {
                w.done = m.table.take(m.svc, w.ticket, &w.answer) == 1;
            },
            .text => if (text_mod.take(w.ticket)) |d| {
                w.sheet = d;
                w.done = true;
            },
        }
        if (w.done) sched.wakeIf(w.task, w.seq);
    }
}

/// A request that gets an answer. A wait for changed files (kind 146) can have none.
fn libraryBusy() bool {
    for (lib_waits.items) |w| if (!w.watch) return true;
    return false;
}

fn libraryFind(like: LibWait) usize {
    for (lib_waits.items, 0..) |w, n| if (w.ticket == like.ticket and w.of == like.of) return n;
    guard.fatal("a wait of libboink_media without its entry");
}

/// Park the task until `w` is done. Null: it was canceled, and its answer is dropped.
fn libraryPark(w: LibWait) ?LibWait {
    lib_waits.append(gpa, w) catch oom();
    while (true) {
        const n = libraryFind(w);
        if (lib_waits.items[n].done) return lib_waits.swapRemove(n);
        const seq = sched.beginWait();
        if (seq) |s| lib_waits.items[n].seq = s;
        if (seq != null and sched.endWait()) continue;
        var gone = lib_waits.swapRemove(libraryFind(w));
        gone.sheet.deinit(gpa);
        if (w.of == .media) if (media.running()) |m| {
            m.table.cancel(m.svc, w.ticket);
            // The answer frees the request: that of the cancel, or the one that was there.
            if (gone.done or m.table.take(m.svc, w.ticket, &gone.answer) == 1) m.table.drop(m.svc, &gone.answer);
        };
        return null;
    }
}

fn mediaCall(i: *Info, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    if (media.table() == null) return answer(3, 0, no_media);
    if (kind == 153) if (parts.given.audio_open) |f| f();
    const m = media.get(&mediaWake, gpuForMedia()) orelse return answer(8, 0, "libboink_media did not start");
    const ticket = m.table.submit(m.svc, kind, num, text.ptr, text.len, body.ptr, body.len, i.id);
    if (ticket == 0) return answer(8, 0, "out of memory");
    note("t{d} media {d}: asked", .{ i.serial, kind });
    var w = libraryPark(.{ .ticket = ticket, .of = .media, .watch = kind == 146, .task = i.id }) orelse return answer(2, 0, "");
    defer m.table.drop(m.svc, &w.answer);
    const a = w.answer;
    note("t{d} media {d}: {d}", .{ i.serial, kind, a.status });
    return answerBytes(a.status, a.num, if (a.text) |p| p[0..a.text_len] else "", if (a.body) |p| p[0..a.body_len] else "");
}

fn dropAnswer(a: Answer) void {
    a.text.decref(&engine.HOST);
    a.body.decref(&engine.HOST);
}

/// Kind 149, core `TextRaster`.
fn textCall(i: *Info, num: u64, text: []const u8, body: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    if (media.table() == null) return answer(3, 0, no_media);
    const host = parts.given.text orelse return answer(3, 0, "no text engine on this host");
    var fields = std.mem.splitScalar(u8, text, '\t');
    const family = fields.first();
    const spec = fields.next() orelse "";
    _ = fields.next(); // the mark
    const pairs = fields.rest();
    // `font!` names a slice of a file: its bytes come first.
    var bytes: ?Answer = null;
    defer if (bytes) |b| dropAnswer(b);
    if (num == 1) {
        var words = std.mem.splitScalar(u8, spec, ' ');
        const file = std.fmt.parseInt(u64, words.first(), 10) catch 0;
        const r = mediaCall(i, 144, file, words.rest(), "");
        if (r.status != 200) return r;
        bytes = r;
    }
    const job: text_mod.Job = if (bytes) |b|
        .{ .font = .{ .family = family, .bytes = b.body.items() } }
    else
        text_mod.Job.ofRaster(family, spec, pairs, body) orelse return answer(9, 0, spec);
    const ticket = text_mod.start(gpa, host, job, &libraryWake) orelse return answer(8, 0, "no thread to draw text");
    var w = libraryPark(.{ .ticket = ticket, .of = .text, .task = i.id }) orelse return answer(2, 0, "");
    defer w.sheet.deinit(gpa);
    if (w.sheet.status != 200 or num == 1) return answer(w.sheet.status, 0, w.sheet.why);
    var sheet: []const u8 = w.sheet.sheet;
    var pixels: []const u8 = w.sheet.pixels;
    var fitted: ?[]u8 = null;
    defer if (fitted) |f| gpa.free(f);
    if (TRACE and i.taped_sheet.len > 0 and !std.mem.eql(u8, i.taped_sheet, sheet)) {
        if (tape.player()) |p| p.note("the fonts of this device are not those of the recording", .{});
        fitted = tape.fit(gpa, sheet, pixels, i.taped_sheet, if (std.mem.endsWith(u8, spec, " colour")) 4 else 1) catch oom();
        if (fitted) |f| {
            pixels = f;
            sheet = i.taped_sheet;
        }
    }
    const file = mediaCall(i, 143, 1, "\tboink:core.TextRaster", pixels);
    if (file.status != 200) return file;
    defer dropAnswer(file);
    return answerBytes(200, file.num, "", sheet);
}

/// A post of a frame loop to core `Audio.port`.
pub fn soundPost(port: u32, bytes: []const u8) void {
    if (media.running()) |m| m.table.tell(m.svc, 156, port, bytes.ptr, bytes.len);
}

// ---------------------------------------------------------------- HTTP (kind 1, M12)
//
// `Http.send!`: `call!(1, timeout_ms, "METHOD URL\nname\tvalue\n...", body)`. The answer:
// status 0 a network error (text: the message), 1 a timeout, 2 canceled, else the HTTP
// status with the response headers as text (`name\tvalue` lines) and the body. A task waits
// in place; Swift performs the transfer off the main thread and answers on the main thread
// through `boink_engine_http_done`.

/// Swift (`Http.swift`): start request `id` (the text and the body are borrowed for the call).
extern fn boink_host_http_start(id: u32, req: [*]const u8, req_len: usize, body: [*]const u8, body_len: usize) void;
/// Swift: the request is no longer wanted (canceled or timed out): stop it, answer nothing.
extern fn boink_host_http_cancel(id: u32) void;

/// A task waiting for request `id`, until `httpDone` fills it.
const HttpWait = struct { id: u32, task: TaskId, seq: u32, done: bool = false, status: u16 = 0, head: []u8 = &.{}, body: Bytes = Bytes.empty() };
var http_waits: std.ArrayList(HttpWait) = .empty;
var http_serial: u32 = 0;

fn httpFind(id: u32) ?usize {
    for (http_waits.items, 0..) |w, n| if (w.id == id) return n;
    return null;
}

fn firstLine(req: []const u8) []const u8 {
    return req[0 .. std.mem.indexOfScalar(u8, req, '\n') orelse req.len];
}

fn http(i: *Info, timeout_ms: u64, req0: []const u8, body: []const u8) Answer {
    // `boink-file\tID` (core `Http.file_body`), or `ID\tSTART\tLEN` (`Http.file_part_body`):
    // the host gets the picked file's path in its place, and for a part the line
    // `boink-file-range\tSTART\tLEN` after it, and uploads the file (or the part) from disk.
    var req = req0;
    var with_path: []u8 = &.{};
    defer gpa.free(with_path);
    if (std.mem.indexOf(u8, req0, "\nboink-file\t")) |at| {
        const v = at + "\nboink-file\t".len;
        const end = std.mem.indexOfScalarPos(u8, req0, v, '\n') orelse req0.len;
        var it = std.mem.splitScalar(u8, req0[v..end], '\t');
        const id = std.fmt.parseInt(u64, it.next().?, 10) catch 0;
        const f = store.find(id) orelse return answer(0, 0, "files: no such file");
        var range_buf: [64]u8 = undefined;
        var range_line: []const u8 = "";
        if (it.next()) |first_text| {
            const first = std.fmt.parseInt(u64, first_text, 10) catch return answer(0, 0, "files: a part needs START and LEN");
            const len = std.fmt.parseInt(u64, it.next() orelse "", 10) catch return answer(0, 0, "files: a part needs START and LEN");
            range_line = std.fmt.bufPrint(&range_buf, "\nboink-file-range\t{d}\t{d}", .{ first, len }) catch unreachable;
        }
        with_path = std.mem.concat(gpa, u8, &.{ req0[0..v], f.path, range_line, req0[end..] }) catch oom();
        req = with_path;
    }
    const seq = sched.beginWait() orelse return answer(2, 0, "");
    http_serial += 1;
    const id = http_serial;
    http_waits.append(gpa, .{ .id = id, .task = i.id, .seq = seq }) catch oom();
    if (timeout_ms > 0) sched.timerIn(timeout_ms *| ns_per_ms, seq);
    note("t{d} http {d} {s}", .{ i.serial, id, firstLine(req) });
    const sim = TRACE and sim_on;
    if (sim) simStart(id, firstLine(req)) else boink_host_http_start(id, req.ptr, req.len, body.ptr, body.len);
    const ok = sched.endWait();
    const n = httpFind(id) orelse guard.fatal("http: a wait without its entry");
    const w = http_waits.swapRemove(n);
    defer gpa.free(w.head);
    var got = w.body;
    // Handed to the answer when it is used, released otherwise.
    defer got.decref(&engine.HOST);
    if (ok and w.done) {
        note("t{d} http {d} answered {d}", .{ i.serial, id, w.status });
        var a = answer(w.status, 0, w.head);
        a.body = got;
        got = Bytes.empty();
        return a;
    }
    // Canceled, or timed out: the transfer stops and its answer, if it comes, is dropped.
    if (sim) simGone(id) else boink_host_http_cancel(id);
    note("t{d} http {d} {s}", .{ i.serial, id, if (ok) "timed out" else "canceled" });
    return answer(if (ok) 1 else 2, 0, "");
}

/// The answer of request `id`, on the main thread through the adapter's entry. Dropped when
/// the request is not waited for any more.
fn httpDone(id: u32, status: u16, head: []const u8, body: []const u8) void {
    const n = httpFind(id) orelse return;
    const w = &http_waits.items[n];
    if (w.done) return;
    w.done = true;
    w.status = status;
    w.head = gpa.dupe(u8, head) catch oom();
    // The Roc list is made here, straight from the host's bytes (one copy of the body).
    w.body = if (body.len == 0) Bytes.empty() else Bytes.fromSlice(body, &engine.HOST);
    sched.wakeIf(w.task, w.seq);
}

const DoneArgs = struct { id: u32, status: u16, head: []const u8, body: []const u8 };
fn doDone(ctx: *anyopaque) void {
    const a: *DoneArgs = @ptrCast(@alignCast(ctx));
    httpDone(a.id, a.status, a.head, a.body);
}

/// `boink_engine_http_done`: an entry of the main thread, then the tasks run.
pub fn httpAnswer(id: u32, status: u16, head: []const u8, body: []const u8) void {
    var a = DoneArgs{ .id = id, .status = status, .head = head, .body = body };
    A.external("boink_engine_http_done", &doDone, &a);
}

// ---------------------------------------------------------------- pf.WebSocket (kinds 20 to 28)

const Connections = sockets_mod.Sockets(TaskId, S.Waker);
var sockets: Connections = .{ .gpa = gpa };
var socket_host: sockets_mod.HostFn = undefined;

/// The way from the rest of the engine to the connections. Only `boink_engine_sockets` names the functions,
/// so the linker drops them from an app whose host does not call it.
const SocketCalls = struct {
    now: *const fn (kind: u32, id: u64, text: []const u8, body: []const u8) Answer = &socketNow,
    wait: *const fn (i: *Info, kind: u32, num: u64, text: []const u8) Answer = &socketWait,
    end: *const fn (id: TaskId) void = &socketsEnd,
    reset: *const fn () void = &socketsReset,
};
var socket_calls: ?*const SocketCalls = null;

/// Volatile, because the optimizer puts the functions in place of a pointer that has one value.
fn socketCalls() ?*const SocketCalls {
    return @as(*volatile ?*const SocketCalls, &socket_calls).*;
}

/// `boink_engine_sockets`.
pub fn openSockets(host: sockets_mod.HostFn) void {
    socket_host = host;
    @as(*volatile ?*const SocketCalls, &socket_calls).* = &.{};
}

fn askSocket(id: u32, what: sockets_mod.Ask, num: u64, bytes: []const u8) void {
    socket_host(id, @backingInt(what), num, bytes.ptr, bytes.len);
}

fn socketsReset() void {
    for (sockets.all.items) |x| if (x.state != .ended) askSocket(x.id, .drop, 1001, "");
    sockets.deinit();
    sockets = .{ .gpa = gpa };
}

fn socketWait(i: *Info, kind: u32, num: u64, text: []const u8) Answer {
    return switch (kind) {
        20 => socketOpen(i, num, text),
        23 => socketTake(i, num, null),
        else => socketTake(i, num, std.fmt.parseInt(u64, text, 10) catch 0),
    };
}

/// Kind 20: the longest message, and the text of BOINK_SOCKET_OPEN. 200 with the id and the protocol.
/// The task owns the connection.
fn socketOpen(i: *Info, max: u64, text: []const u8) Answer {
    const seq = sched.beginWait() orelse return answer(2, 0, "");
    const x = sockets.open(i.id, max) catch oom();
    x.waiter = .{ .id = i.id, .seq = seq };
    note("t{d} socket {d} {s}", .{ i.serial, x.id, firstLine(text) });
    askSocket(x.id, .open, max, text);
    const ok = sched.endWait();
    x.waiter = null;
    if (ok and x.state != .ended and x.state != .opening) return answer(200, x.id, x.said);
    const a = answer(if (ok) 0 else 2, 0, if (x.said.len > 0) x.said else "connect failed");
    if (x.state != .ended) askSocket(x.id, .drop, 1001, "");
    sockets.remove(x);
    return a;
}

/// Kinds 23 and 24: the next message (`num` 1 a text, 2 bytes), the end, or 7 after `ms`.
fn socketTake(i: *Info, id: u64, ms: ?u64) Answer {
    if (i.canceled) return answer(2, 0, "");
    const until = if (ms) |n| nowMs() +| (std.math.cast(i64, n) orelse std.math.maxInt(i64)) else null;
    while (true) {
        const x = sockets.find(id) orelse return socketGone();
        if (sockets.take(x)) |m| {
            defer gpa.free(m.bytes);
            return if (m.is_text) answer(200, 1, m.bytes) else answerBytes(200, 2, "", m.bytes);
        }
        if (x.end) |e| return socketEnded(e);
        const left = if (until) |u| u -| nowMs() else 0;
        if (until != null and left <= 0) return answer(7, 0, "");
        if (x.waiter != null) return answer(0, 0, "another task waits for this connection");
        const seq = sched.beginWait() orelse return answer(2, 0, "");
        x.waiter = .{ .id = i.id, .seq = seq };
        if (until != null) sched.timerIn(@as(u64, @intCast(left)) *| ns_per_ms, seq);
        const ok = sched.endWait();
        // Its owner can have ended meanwhile.
        if (sockets.find(id)) |y| if (y.waiter) |w| if (w.id == i.id and w.seq == seq) {
            y.waiter = null;
        };
        if (!ok) return answer(2, 0, "");
    }
}

/// Kinds that do not wait: 21 a text, 22 bytes, 25 a close (`text` the code), 28 the bytes that wait.
fn socketNow(kind: u32, id: u64, text: []const u8, body: []const u8) Answer {
    if (canceledTask()) return answer(2, 0, "");
    const x = sockets.find(id) orelse return socketGone();
    if (x.end) |e| return socketEnded(e);
    if (kind == 28) return answer(200, x.unsent, "");
    if (x.state != .open) return answer(4, 0, "");
    if (kind == 25) {
        const code = std.fmt.parseInt(u64, text, 10) catch 0;
        if (!sockets_mod.mayClose(code, body)) return answer(8, 0, text);
        x.state = .closing;
        askSocket(x.id, .close, code, body);
        return answer(200, 0, "");
    }
    const bytes = if (kind == 21) text else body;
    x.unsent += bytes.len;
    askSocket(x.id, if (kind == 21) .text else .binary, 0, bytes);
    return answer(200, 0, "");
}

/// A connection whose task ended.
fn socketGone() Answer {
    return answerBytes(3, 1001, "", &.{ 1, @backingInt(sockets_mod.By.us) });
}

fn socketEnded(e: sockets_mod.End) Answer {
    return answerBytes(3, e.code, e.reason, &.{ @intFromBool(e.clean), @backingInt(e.by) });
}

/// The connections of a task that ended close. A sibling that waits for one gets the end.
fn socketsEnd(id: TaskId) void {
    while (sockets.ofOwner(id)) |x| {
        if (x.waiter) |w| sched.wakeIf(w.id, w.seq);
        if (x.state != .ended) askSocket(x.id, .drop, 1001, "");
        sockets.remove(x);
    }
}

const SocketArgs = struct { id: u32, what: sockets_mod.Event, num: u64, bytes: []const u8 };
fn doSocket(ctx: *anyopaque) void {
    const a: *SocketArgs = @ptrCast(@alignCast(ctx));
    const got = sockets.hear(a.id, a.what, a.num, a.bytes) catch oom();
    const x = got.socket orelse return;
    if (got.close != 0) askSocket(x.id, .drop, got.close, "");
    if (a.what != .sent) if (x.waiter) |w| sched.wakeIf(w.id, w.seq);
}

/// `boink_engine_socket`: an entry of the main thread, then the tasks run.
pub fn socketEvent(id: u32, what: u32, num: u64, bytes: []const u8) void {
    const event = std.enums.fromInt(sockets_mod.Event, what) orelse return;
    var a = SocketArgs{ .id = id, .what = event, .num = num, .bytes = bytes };
    A.external("boink_engine_socket", &doSocket, &a);
}

// ---------------------------------------------------------------- simulated HTTP (test runs)
//
// The spec steps `stub-http`, `stub-http-reject`, `run-effect` and `expect-pending-effects`
// (packages/spec `Step.macos_runs`; the rules of `Native.roc`): a request waits, in send
// order, until `run-effect N` answers it from the last stub for its URL; a timeout and a
// cancel take it out of the waiting. The Linux host and the Swift test host both call these
// entries (`boink_engine_test_*`), so the two runners cannot differ. Test runs only: the
// release library has none of it.

const SimState = enum { pending, ran, gone };
const SimReq = struct { id: u32, method: []u8, url: []u8, state: SimState = .pending };
/// A stub: `reject` 0 answers `status`, `head` and `body` to `url`; 1 (network) and 2
/// (timeout) are a `stub-http-reject` of the stub labeled `label` (or of `url`), with `head`
/// the detail.
const Stub = struct { label: []u8, url: []u8, reject: u8 = 0, status: u16 = 0, head: []u8 = &.{}, body: []u8 = &.{} };
var sim_on = false;
var sim_reqs: std.ArrayList(SimReq) = .empty;
var sim_stubs: std.ArrayList(Stub) = .empty;
var sim_msg: []u8 = &.{};

pub fn simSet(on: bool) void {
    if (TRACE) sim_on = on;
}

fn simDeinit() void {
    for (sim_reqs.items) |r| {
        gpa.free(r.method);
        gpa.free(r.url);
    }
    sim_reqs.deinit(gpa);
    for (sim_stubs.items) |s| {
        gpa.free(s.label);
        gpa.free(s.url);
        gpa.free(s.head);
        gpa.free(s.body);
    }
    sim_stubs.deinit(gpa);
    gpa.free(sim_msg);
    sim_msg = &.{};
    sim_on = false;
}

fn simStart(id: u32, line: []const u8) void {
    const sp = std.mem.indexOfScalar(u8, line, ' ') orelse line.len;
    const url = if (sp < line.len) line[sp + 1 ..] else "";
    sim_reqs.append(gpa, .{ .id = id, .method = gpa.dupe(u8, line[0..sp]) catch oom(), .url = gpa.dupe(u8, url) catch oom() }) catch oom();
}

fn simGone(id: u32) void {
    for (sim_reqs.items) |*r| if (r.id == id) {
        r.state = .gone;
    };
}

/// `stub-http`: `head` is `name\tvalue\n` lines.
pub fn simStub(label: []const u8, url: []const u8, status: u16, head: []const u8, body: []const u8) void {
    sim_stubs.append(gpa, .{ .label = gpa.dupe(u8, label) catch oom(), .url = gpa.dupe(u8, url) catch oom(), .status = status, .head = gpa.dupe(u8, head) catch oom(), .body = gpa.dupe(u8, body) catch oom() }) catch oom();
}

/// `stub-http-reject`: `kind` 1 network, 2 timeout.
pub fn simReject(label: []const u8, kind: u8, detail: []const u8) void {
    sim_stubs.append(gpa, .{ .label = gpa.dupe(u8, label) catch oom(), .url = &.{}, .reject = kind, .head = gpa.dupe(u8, detail) catch oom() }) catch oom();
}

/// The stub of `url`: the last stub for the URL wins, and a reject names that stub's label
/// or the URL itself (`stub_for` of Native.roc).
fn simStubFor(url: []const u8) ?*const Stub {
    var found: ?*const Stub = null;
    var label = url;
    for (sim_stubs.items) |*s| {
        if (s.reject == 0 and std.mem.eql(u8, s.url, url)) {
            found = s;
            label = s.label;
        } else if (s.reject != 0 and (std.mem.eql(u8, s.label, label) or std.mem.eql(u8, s.label, url))) {
            found = s;
        }
    }
    return found;
}

pub fn simPending() u32 {
    var n: u32 = 0;
    for (sim_reqs.items) |r| {
        if (r.state == .pending) n += 1;
    }
    return n;
}

fn simFail(comptime f: []const u8, args: anytype) []const u8 {
    gpa.free(sim_msg);
    sim_msg = std.fmt.allocPrint(gpa, f, args) catch oom();
    return sim_msg;
}

/// `run-effect N`: request N (one-based, in send order) gets its stub. The reason, or "".
pub fn simRun(n: u64) []const u8 {
    if (n == 0 or n > sim_reqs.items.len) return simFail("no effect {d}: {d} sent", .{ n, sim_reqs.items.len });
    const r = &sim_reqs.items[n - 1];
    if (r.state != .pending) return simFail("effect {d} ({s} {s}) already ran", .{ n, r.method, r.url });
    const s = simStubFor(r.url) orelse return simFail("no stub for {s} {s}", .{ r.method, r.url });
    r.state = .ran;
    switch (s.reject) {
        0 => httpAnswer(r.id, s.status, s.head, s.body),
        1 => httpAnswer(r.id, 0, s.head, ""),
        else => httpAnswer(r.id, 1, "", ""),
    }
    return "";
}
