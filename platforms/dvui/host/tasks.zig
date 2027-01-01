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
//!   (`sim SEED`, or `BOINK_SIM_SEED`), a deterministic budget (64 resumes or at-once
//!   yields per turn), and a trace of task events for golden files. After each
//!   driver step the host runs turns until no task is runnable (`settle`), checking
//!   the render law after each turn.
//!
//! - **Real mode** (phase 12; `real` in a script, or the headless runner `<app> --run`,
//!   `main.zig`): the same scheduler on the wall clock (`sched.now`), the R13 budget in
//!   time (8 ms, `budget_units` 0), the R15 watchdog in time (`watch_ns` 100 ms) and the
//!   busy detector (`busy_ns`, `REAL_BUSY_NS`). Kind 1 goes to `http.zig`'s pool, kind 10
//!   to `stdio.zig`'s reader, kind 11 to its writer, kind 14 to standard error, kind 15
//!   asks for the exit (R17). Each waiting kind registers a `Pending` wait under the
//!   task with the token of `sched.beginWait` (`completion.Waiter`); the loop drains the
//!   completion queue (`drain`, woken by an eventfd) and wakes the task with `wakeIf`.
//!   A completion whose wait was canceled (or that comes after its task ended) is
//!   dropped (`stale`). A waiting task frees its Roc arguments before it parks (`Args`),
//!   so an abandoned task leaks nothing the host gave it. HTTP and stdio start at their
//!   first use; `shutdown` cancels every task, runs the loop up to 2 s (defers apply),
//!   then flushes and stops the IO threads.
//!
//! - `core.Worker` (kinds 140 to 142, hostlib/jobs): byte jobs on job threads, which run
//!   the app's `roc_job` and never touch a fiber or the tree. 140 submits, 141 waits (a
//!   cancellation point), 142 cancels; the asker's cancel or end cancels its jobs. A job's
//!   timeout is a deadline on the host's clock. A thread's answer comes in through the
//!   completion queue (real mode) or at the script step `await-work` (the simulation).
//!   Services (150 opens and waits, 151 closes, 152 sends one message and waits) run the app's
//!   `roc_service` on a thread of their own; `Post` records of a frame list send to them, and
//!   their answers are `Frame.Raw.mail` (`serviceEvent`).
//!
//! - `core.Sqlite` (kinds 220 to 226, hostlib/sqlite), real host only (the simulation
//!   answers 3): each database has a thread, and belongs to the scope that opened it
//!   (`sched.addConn`). A canceled or ended task's statement stops and its transaction
//!   rolls back. `data\tNAME` is the file NAME of the app's data folder.
//!
//! - **`every` subscriptions** (DL1) tick at the multiples of their period on the
//!   host's clock, which starts at 0 (BOINK_SPECS 5, as the native runner): in the
//!   simulation `advance` ticks them in time order with the timers (a tick before the
//!   timers due at the same time), in real mode each turn ticks those whose multiple
//!   passed since the last turn (once, when it fell behind) and the wait bounds count
//!   the next tick. Ticks at the same time go in document order; the data is the
//!   tick's time in ms (the virtual clock; the wall clock in real mode, as the web's
//!   `Date.now()`). A tick is a model write (R10), then the render law.
//!
//! Without `sim` or `real` (the phase-7 scripts) nothing runs: `Host.start!` only records
//! the box (`hosted.started`), as before.
//!
//! Script commands (`script.zig` passes unknown ones here):
//!
//!     sim [SEED]                         start the simulation host (BOINK_SIM_SEED overrides SEED)
//!     advance MS                         move the virtual clock, firing timers and `every` ticks in order
//!     route METHOD URL STATUS "body" [MS]   kind 1 answers for "METHOD URL", after MS
//!     expect running N                   live tasks
//!     expect now MS                      the virtual clock
//!     max_tasks N                        lower the live-task limit (R15)
//!     worker-pool N                      at most N job threads (before the first job)
//!     await-work                         deliver job and GPU answers until none is in flight
//!     gpu-surface NAME W H|size W H|gone  a GPU surface with no walk (its size in device pixels)
//!     expect picture NAME W H            the last picture read back for the surface NAME
//!     expect abandoned N                 tasks abandoned so far (crash, overflow, watchdog)
//!     expect call KIND STATUS            the answer's status to kind KIND asked off a task (99 unknown: 3)
//!     real                               start the real host (wall clock, HTTP, stdio)
//!     wait MS                            (real) run the loop for MS ms of wall time
//!
//! `route` also works in real mode (`--boink-test`, improve-C T1): a request whose
//! "METHOD URL" has a route is answered by the host after MS ms of wall time and never
//! reaches the network; other requests go out as before. Every request (both hosts) is
//! logged for `expect requests`, and the counters of `expect counters` are `counters()`.
//!
//! Trace lines (after each step's `ok` line, `  @<ms> ...`): `tN start [path] key K`,
//! `sleep MS`, `request ...`, `response ...`, `when: park`, `write`, `write dropped
//! (canceled|block gone)`, `take key K`, `cancel key K`, `cancel (key|node gone|block
//! gone|exit)`, `<wait>: canceled`, `failed: <err>`, `defer applied|dropped`, `end`,
//! `end (canceled)`, `crashed: <msg>`, `abandoned (a child crashed|watchdog)`, `scope sK
//! open|closed`, `await tM: done|canceled|crashed`, `first of N: tM|canceled`, `spawn
//! dropped|refused`, `busy: ...`, `frame (turn N)` when a step needs more than one turn.
const std = @import("std");
const builtin = @import("builtin");
const os = @import("os.zig");
const sys = os.sys;
const roc = @import("roc.zig");
const abi = roc.abi;
const guard = roc.guard;
const applog = @import("applog.zig");
const tree_mod = @import("tree.zig");
const nav = @import("nav.zig");
const notify = @import("notify.zig");
const controls = @import("controls.zig");
const host_frame = @import("host_frame");
const engine_mod = @import("engine/engine.zig");

const completion = @import("hostio").completion;
const http_mod = @import("http.zig");
const platform = @import("platform.zig");
const stdio_mod = @import("stdio.zig");
const ws_mod = @import("ws.zig");
const sqlite = @import("hostsqlite");

pub const E = engine_mod.Engine(tree_mod.Tree);
const S = roc.sched.Sched(roc.Glue);
const jobs = roc.jobs;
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

/// Real mode: a task that runs this long without a wait is canceled (then the
/// watchdog applies, R15). A long computation must `yield!` (R13).
pub const REAL_BUSY_NS: u64 = 5 * std.time.ns_per_s;
/// R17: how long the exit runs the loop for the canceled tasks to end.
const EXIT_NS: u64 = 2 * std.time.ns_per_s;

pub const Mode = enum { record, sim, real };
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
const Owner = struct { block: u64, sub: u32 };

const Info = struct {
    serial: u32,
    id: TaskId = 0,
    owner: Owner,
    anchor: u64,
    /// The block whose env and model the task's `Io` reads (`block` of `start!`).
    env_block: u64,
    key: ?[]u8 = null,
    path: []u8,
    /// Canceled (set by the scheduler's `on_cancel`, also for a cascade).
    canceled: bool = false,
    /// `Ctx.top`: reads and writes at the root block (`env_block` 0); its children too.
    top: bool = false,
    /// The busy `when!` detector (R10): turns that ended in a `yield!` without
    /// budget after a write, with no other wait between.
    busy_turns: u32 = 0,
    wrote: bool = false,
    busy_named: bool = false,
    /// The write set (paths) of its writes (C4b): the label scope of the handler or task
    /// node that started it (`E.actWrites`), its parent task's, or all.
    writes: u64 = std.math.maxInt(u64),
    /// The task of a `Cmd` reply (kind 66): its writes are dropped, with no refresh.
    quiet: bool = false,
    /// The spec host with a tape: the sheet of the tape for the kind 149 that runs.
    taped_sheet: []const u8 = "",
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

const KeyEntry = struct { anchor: u64, key: []u8, id: TaskId };
var keys: std.ArrayList(KeyEntry) = .empty;
/// Kind 65 (`Ctx.root`, F4): the next `Host.start!` is owned by the root block.
var root_next: bool = false;

/// Kind 65 with a text (`Ctx.top`): the next `Host.start!` also reads and writes at the root.
var top_next: bool = false;

/// Read and clear the root flag of kind 65 (a recorded start with no act is the root's).
pub fn takeRoot() bool {
    defer root_next = false;
    return root_next;
}

/// Read and clear the top flag of kind 65.
pub fn takeTop() bool {
    defer top_next = false;
    return top_next;
}

/// `Ctx.top`: the block that the running task reads and writes at (its `write`, the tag of
/// its defers, `model`, `env` and `partGone`): the root for a top task, else `block`.
pub fn topBlock(block: u64) u64 {
    if (mode == .record) return block;
    const i = currentInfo() orelse return block;
    return if (i.top) 0 else block;
}

/// Kind 66 (`Cmd`, the `do` of `<boink:effect>`): the next `Host.start!` is a quiet reply.
var quiet_next: bool = false;

/// Read and clear the quiet flag of kind 66.
pub fn takeQuiet() bool {
    defer quiet_next = false;
    return quiet_next;
}

/// R9: the model and env of a freed block, while tasks that read through it run.
const Snap = struct { block: u64, model: abi.RocBox, env: []u64, refs: u32 };
var snaps: std.ArrayList(Snap) = .empty;
/// Live tasks whose env block is not the root (`E.KEEP_BEFORE` while > 0).
var item_tasks: usize = 0;

/// Tasks parked until the next model write (kind 13).
const Waker = struct { id: TaskId, seq: u32 };
var parked: std.ArrayList(Waker) = .empty;

/// Simulated HTTP (`route METHOD URL STATUS "body" [MS]`); in real mode an intercept.
const Route = struct { method: []u8, url: []u8, status: u16, body: []u8, delay_ms: u64 };
var routes: std.ArrayList(Route) = .empty;

/// `--boink-seeds` / `--boink-test`: the seed of `sim`, over the script's and BOINK_SIM_SEED.
pub var seed_override: ?u64 = null;
/// `--boink-trace`: the real host's task trace on standard error (as BOINK_TRACE=1).
pub var trace_flag: bool = false;
/// `--boink-trace=FILE.json` (batch 3C): the real host's trace in Chrome's trace event
/// format (Perfetto, chrome://tracing): one track per task (its path), a span per task's
/// life and per wait, the other trace lines as instant events.
pub var json_trace_path: ?[]const u8 = null;

/// Every request the app made ("METHOD URL"), in order (`expect requests`).
var request_log: std.ArrayList([]u8) = .empty;

/// The counters of `expect counters` (cumulative over the run).
pub const Counters = struct {
    /// Tasks started (`start!`, `spawn!` children included).
    started: usize = 0,
    /// Tasks canceled (once each; a cascade counts every task it reaches).
    canceled: usize = 0,
    /// Tasks that ended (returned, canceled, crashed or abandoned).
    ended: usize = 0,
    /// Model writes applied, and writes dropped (canceled task or block gone).
    writes: usize = 0,
    dropped: usize = 0,
    /// Defers applied.
    defers: usize = 0,
    /// HTTP requests made (also the routed ones).
    requests: usize = 0,
    /// Real mode: completions applied, and dropped as stale.
    applied: u64 = 0,
    stale: u64 = 0,
    /// Tasks abandoned (crash, stack overflow, watchdog).
    abandoned: usize = 0,
    /// Live tasks now.
    running: usize = 0,
};
var counts: Counters = .{};

pub fn counters() Counters {
    var c = counts;
    c.started = started_count;
    c.applied = real.applied;
    c.stale = real.stale;
    c.abandoned = abandoned();
    c.running = live.items.len;
    return c;
}

/// The requests made so far ("METHOD URL").
pub fn requests() []const []u8 {
    return request_log.items;
}

fn logRequest(line: []const u8) void {
    counts.requests += 1;
    request_log.append(gpa, gpa.dupe(u8, line) catch oom()) catch oom();
}

/// The route for a request's first line "METHOD URL", if any.
fn routeFor(line: []const u8) ?Route {
    for (routes.items) |r| {
        if (line.len == r.method.len + 1 + r.url.len and std.mem.startsWith(u8, line, r.method) and line[r.method.len] == ' ' and std.mem.endsWith(u8, line, r.url)) return r;
    }
    return null;
}

/// Task-node mount events already handled.
var events_seen: usize = 0;

var trace: std.ArrayList(u8) = .empty;
var failure: std.ArrayList(u8) = .empty;

fn oom() noreturn {
    guard.fatal("tasks: out of memory");
}

fn note(comptime fmt: []const u8, args: anytype) void {
    if (mode == .real) {
        // Batch 3C: the crash file's ring and the JSON trace see every event.
        applog.event(fmt, args);
        if (json_trace) |_| jsonNote(fmt, args);
        // Wall-clock times are not golden: the trace goes to stderr, on request.
        if (real.trace) std.debug.print("  @{d} " ++ fmt ++ "\n", .{(roc.sched.now() - real.t0) / ms} ++ args);
        return;
    }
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
    // `core.Worker`: the job threads.
    if (eq(u8, cmd, "worker-pool") and w.len == 2) {
        jobs.setLimit(std.fmt.parseInt(u32, w[1], 10) catch return badUsage("worker-pool N"));
        return true;
    }
    if (eq(u8, cmd, "await-work") and w.len == 1) {
        if (mode != .record) awaitWork();
        return true;
    }
    // `expect fork-copies N`, `expect job-copies N`: lists that the job glue copied because they
    // were not unique (hostlib/jobs; perf-010 P13, F8).
    if (eq(u8, cmd, "expect") and w.len == 3 and (eq(u8, w[1], "fork-copies") or eq(u8, w[1], "job-copies"))) {
        const want = std.fmt.parseInt(u32, w[2], 10) catch return badUsage("expect fork-copies N");
        const got = if (eq(u8, w[1], "fork-copies")) jobs.fork_copies.load(.monotonic) else jobs.job_copies.load(.monotonic);
        if (got != want) fail("{s}: expected {d}, got {d}", .{ w[1], want, got });
        return true;
    }
    if (spec_host and eq(u8, cmd, "upload-room") and w.len == 2) {
        spec_uploads.setRoom(std.fmt.parseInt(i64, w[1], 10) catch return badUsage("upload-room BYTES"));
        return true;
    }
    // A tape of core `Tape` (tape.zig).
    if (eq(u8, cmd, "tape-play") and w.len == 1) {
        tapePlay(null);
        return true;
    }
    // `tape-to TURN`: the tape up to that turn. Then the page and the picture stand still.
    if (eq(u8, cmd, "tape-to") and w.len == 2) {
        tapePlay(std.fmt.parseInt(usize, w[1], 10) catch return badUsage("tape-to TURN"));
        return true;
    }
    if (eq(u8, cmd, "tape-turns") and w.len == 2) {
        const want = std.fmt.parseInt(usize, w[1], 10) catch return badUsage("tape-turns N");
        const p = tape.player() orelse return badUsage("tape-turns N, with a tape in BOINK_TAPE");
        if (p.why(want)) |why| fail("{s}", .{why});
        return true;
    }
    // The page scripts of tests/spec/specs/asset_files.scm (tests/spec/asset/www/test-page.html).
    if (eq(u8, cmd, "page-script") and w.len == 2) {
        pageScript(w[1]);
        return true;
    }
    // `picture-save NAME PATH`: the last picture of the GPU surface NAME as a PPM file.
    if (eq(u8, cmd, "picture-save") and w.len == 3) {
        // The turns of a frame loop read no picture back.
        if (gpu_screen and gpu_svc != null) {
            gpuShoot(w[1]);
            // A software GPU first draws the turns of a tape that it has left.
            awaitAnswers(120_000);
        }
        const p = gpuPicture(w[1]) orelse {
            fail("no picture of {s}", .{w[1]});
            return true;
        };
        savePicture(p, w[2]);
        return true;
    }
    // GPU surfaces with no walk: `gpu-surface NAME W H`, `NAME size W H`, `NAME gone`.
    if (eq(u8, cmd, "gpu-surface")) {
        const usage = "gpu-surface NAME W H | NAME size W H | NAME gone";
        if (w.len == 3 and eq(u8, w[2], "gone")) {
            gpuSurface(w[1], 0, 0, 2);
            return true;
        }
        const resize = w.len == 5 and eq(u8, w[2], "size");
        if (w.len != 4 and !resize) return badUsage(usage);
        const sw = std.fmt.parseInt(u32, w[w.len - 2], 10) catch return badUsage(usage);
        const sh = std.fmt.parseInt(u32, w[w.len - 1], 10) catch return badUsage(usage);
        gpuSurface(w[1], sw, sh, if (resize) 1 else 0);
        return true;
    }
    // The frame counters: `frame-stats reset`, `expect frame-stats NAME N` or `NAME max N`.
    // The reset zeroes the state list counters and the boundary copies too (perf-010 T5, T7).
    if (spec_host and eq(u8, cmd, "frame-stats") and w.len == 2 and eq(u8, w[1], "reset")) {
        if (!gpuMutant("dvui-frame-stats-kept")) frame_stats.reset();
        state_watch.reset();
        copies.reset();
        return true;
    }
    // perf-010: `expect state-lists NAME [max] N` (T5, `framestats.Watch`), `expect copies NAME
    // [max] N` (T7, `framestats.Copies`), `service-stats reset` and `expect service-stats NAME
    // [max] N` (T4, hostlib/jobs `service_stats`).
    if (spec_host and eq(u8, cmd, "service-stats") and w.len == 2 and eq(u8, w[1], "reset")) {
        jobs.service_stats.reset();
        return true;
    }
    if (spec_host and eq(u8, cmd, "expect") and w.len >= 4 and w.len <= 5 and (eq(u8, w[1], "state-lists") or eq(u8, w[1], "copies") or eq(u8, w[1], "service-stats"))) {
        const usage = "expect state-lists|copies|service-stats NAME [max] N";
        const atMost = w.len == 5;
        if (atMost and !eq(u8, w[3], "max")) return badUsage(usage);
        const want = std.fmt.parseInt(u64, w[w.len - 1], 10) catch return badUsage(usage);
        const got: u64 = if (eq(u8, w[1], "state-lists"))
            state_watch.get(@backingInt(std.meta.stringToEnum(framestats.WatchName, w[2]) orelse return badUsage(usage)))
        else if (eq(u8, w[1], "copies"))
            copies.get(std.meta.stringToEnum(framestats.CopyName, w[2]) orelse return badUsage(usage))
        else
            jobs.service_stats.get(w[2]) orelse return badUsage(usage);
        if (if (atMost) got > want else got != want) fail("{s} {s}: expected {s}{d}, got {d}", .{ w[1], w[2], if (atMost) "at most " else "", want, got });
        return true;
    }
    if (spec_host and eq(u8, cmd, "expect") and w.len >= 4 and w.len <= 5 and eq(u8, w[1], "frame-stats")) {
        const usage = "expect frame-stats NAME [max] N";
        const k = std.meta.stringToEnum(framestats.Name, w[2]) orelse return badUsage(usage);
        const atMost = w.len == 5;
        if (atMost and !eq(u8, w[3], "max")) return badUsage(usage);
        const want = std.fmt.parseInt(u32, w[w.len - 1], 10) catch return badUsage(usage);
        const got = frame_stats.get(@backingInt(k));
        if (if (atMost) got > want else got != want) fail("frame-stats {s}: expected {s}{d}, got {d}", .{ w[2], if (atMost) "at most " else "", want, got });
        return true;
    }
    // The window of the frame loop: `frame-window shown|hidden|throttled`.
    if (eq(u8, cmd, "frame-window") and w.len == 2) {
        game.vsync.throttled = eq(u8, w[1], "throttled") and !gpuMutant("dvui-frame-throttled");
        gameWindow(!eq(u8, w[1], "hidden"), 1, game.vsync.period_ns);
        return true;
    }
    // `expect picture NAME W H`: the last picture that the host read back for NAME.
    // `expect picture NAME W H [RRGGBBAA]`: the size, and the color of the center pixel.
    if (eq(u8, cmd, "expect") and (w.len == 5 or w.len == 6) and eq(u8, w[1], "picture")) {
        const usage = "expect picture NAME W H [RRGGBBAA]";
        const pw = std.fmt.parseInt(u32, w[3], 10) catch return badUsage(usage);
        const ph = std.fmt.parseInt(u32, w[4], 10) catch return badUsage(usage);
        const p = gpuPicture(w[2]) orelse {
            fail("no picture of {s}", .{w[2]});
            return true;
        };
        if (p.w != pw or p.h != ph) {
            fail("the picture of {s} is {d}x{d}", .{ w[2], p.w, p.h });
        } else if (w.len == 6) {
            const want = std.fmt.parseInt(u32, w[5], 16) catch return badUsage(usage);
            const got = std.mem.readInt(u32, p.rgba[(@as(usize, ph / 2) * pw + pw / 2) * 4 ..][0..4], .big);
            if (got != want) fail("the picture of {s} is {x:0>8} at its center", .{ w[2], got });
        }
        return true;
    }
    // WebSockets (phase 13): `ws ...`, `expect sent ...`, `expect conns N`.
    if (wsCommand(w)) return true;
    // Batch 3C: files, children, choosers, env, clipboard.
    if (resCommand(w)) return true;
    if (eq(u8, cmd, "real")) {
        if (w.len != 1) return badUsage("real");
        if (mode != .record) {
            fail("the host runs already", .{});
            return true;
        }
        enableReal(t);
        return true;
    }
    if (eq(u8, cmd, "wait")) {
        if (w.len != 2) return badUsage("wait MS");
        const n = std.fmt.parseInt(u64, w[1], 10) catch return badUsage("wait MS");
        if (mode != .real) {
            fail("wait needs `real` first", .{});
            return true;
        }
        runFor(n * ms);
        return true;
    }
    if (eq(u8, cmd, "sim")) {
        if (mode != .record) {
            fail("sim twice", .{});
            return true;
        }
        var seed: u64 = 0;
        if (w.len == 2) seed = std.fmt.parseInt(u64, w[1], 10) catch return badUsage("sim [SEED]");
        if (std.c.getenv("BOINK_SIM_SEED")) |e| seed = std.fmt.parseInt(u64, std.mem.span(e), 10) catch seed;
        if (seed_override) |o| seed = o;
        enable(t, seed);
        return true;
    }
    if (eq(u8, cmd, "advance")) {
        if (spec_host) spec_uploads.frame();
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
    if (eq(u8, cmd, "expect") and w.len == 4 and eq(u8, w[1], "call")) {
        // The host's answer to kind KIND asked off any task (the script runs outside one).
        const k = std.fmt.parseInt(u32, w[2], 10) catch return badUsage("expect call KIND STATUS");
        const want = std.fmt.parseInt(u16, w[3], 10) catch return badUsage("expect call KIND STATUS");
        if (!needSim()) return true;
        var args = Args{ .text_ = RocStr.empty(), .body_ = Bytes.empty() };
        var r = call(k, 0, &args);
        r.text.decref(&roc.host);
        r.body.decref(&roc.host);
        if (r.status != want) fail("call {d} off a task: expected status {d}, got {d}", .{ k, want, r.status });
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 3 and eq(u8, w[1], "abandoned")) {
        const n = std.fmt.parseInt(usize, w[2], 10) catch return badUsage("expect abandoned N");
        const got = if (mode != .record) sched.stats.abandoned else 0;
        if (n != got) fail("abandoned tasks: expected {d}, got {d}", .{ n, got });
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 3 and eq(u8, w[1], "now")) {
        const n = std.fmt.parseInt(u64, w[2], 10) catch return badUsage("expect now MS");
        if (!needSim()) return true;
        if (n != vnow / ms) fail("virtual time: expected {d} ms, got {d}", .{ n, vnow / ms });
        return true;
    }
    return false;
}

/// `until`: whether `expect running N` or `expect abandoned N` (the words after
/// `expect`) holds now; null for other expectations.
pub fn probe(w: []const []const u8) ?bool {
    if (w.len != 2) return null;
    const n = std.fmt.parseInt(usize, w[1], 10) catch return null;
    if (std.mem.eql(u8, w[0], "running")) return n == live.items.len;
    if (std.mem.eql(u8, w[0], "abandoned")) return n == abandoned();
    if (std.mem.eql(u8, w[0], "conns")) return n == liveConns();
    return null;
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
    sched.release_conn = &releaseConn;
    // R14 and R15 (phase 11).
    sched.propagate_crash = true;
    sched.busy_hosts = BUSY_HOSTS;
    roc.log_crash_itself = true;
    E.on_free = &onFree;
    // The simulation's thread answers wait for `await-work`: no wake.
    initJobs(null);
    E.delay_timer = &delayTimer;
    vnow = 0;
    woke_epoch = E.epoch();
    // Tasks that init! started while nothing ran (recorded): owned by the root, or by
    // the act that started them (an await mounted before `sim`: its pending block).
    const hosted = @import("hosted.zig");
    const rec = hosted.started.toOwnedSlice(gpa) catch oom();
    defer gpa.free(rec);
    for (rec) |r| {
        startTaskAs(r.block, r.key, r.task, r.act, r.top, r.top, r.quiet);
        gpa.free(r.key);
        if (r.act) |x| gpa.free(x.act.event);
    }
    settle();
}

// ---------------------------------------------------------------- real mode (phase 12)

/// The IO layer of the real host: the completion queue with its eventfd waker (the
/// window loop of phase 14 swaps in `dvui.refresh`), HTTP and stdio (started at their
/// first use), and the counters of the run.
const Real = struct {
    efd: completion.EventFd = undefined,
    queue: completion.Queue = undefined,
    http: ?*http_mod.Http = null,
    stdio: ?*stdio_mod.Stdio = null,
    /// Started at the first open.
    sqlite: ?*sqlite.Service = null,
    /// Where the trace's times count from.
    t0: u64 = 0,
    /// `BOINK_TRACE=1`: the task trace on standard error.
    trace: bool = false,
    /// The render law after every turn (always in a script; `BOINK_CHECK=1` in `--run`).
    check_law: bool = false,
    /// `io.exit!(code)` was called (R17).
    exit_code: ?u8 = null,
    /// Completions applied to their wait, and dropped because their wait had been
    /// canceled or their task had ended (never applied: the wait token differs).
    applied: u64 = 0,
    stale: u64 = 0,
    /// Completions that matched a wait that was no longer current: must stay 0.
    misuse: u64 = 0,
};
var real: Real = .{};

/// A task waiting for an IO completion (at most one wait per task).
const Pending = struct {
    kind: enum { http, stdin, ws_connect, ws_receive, job, watch, proc_read, proc_wait, chooser, store, sqlite },
    /// The HTTP op (`Http.submit`), to cancel it; the connection of a WebSocket wait.
    op: u64 = 0,
    /// The wait token (`sched.beginWait`).
    seq: u32,
    /// The completion, once drained.
    done: ?*completion.Completion = null,
};
var pending: std.AutoHashMapUnmanaged(TaskId, Pending) = .empty;
/// The waiter that `stdio.readLine` keeps: one for every stdin reader (task ids
/// start at 1). Its `ready` completion wakes every task waiting for a line.
const STDIN_WAITER: completion.Waiter = .{ .task = 0, .seq = 0 };

fn envFlag(name: [*:0]const u8) bool {
    const v = std.c.getenv(name) orelse return false;
    return std.mem.span(v).len > 0 and !std.mem.eql(u8, std.mem.span(v), "0");
}

/// Start the real host on the mounted app: the wall clock, the time budget (R13), the
/// watchdog and busy detector in time (R15), the completion queue.
pub fn enableReal(t: *tree_mod.Tree) void {
    tree = t;
    mode = .real;
    real = .{};
    real.t0 = roc.sched.now();
    every_done = 0;
    real.trace = envFlag("BOINK_TRACE") or trace_flag;
    // Batch 3C: the log file, the crash file, the JSON trace.
    applog.open();
    applog.dump_tasks = &dumpTasks;
    guard.on_fatal = &applog.crash;
    jsonTraceOpen();
    real.check_law = check_wanted;
    // The pure-loop stop, in check runs only (guard.zig).
    if (check_wanted) guard.startPureLoopStop(5);
    real.efd = completion.EventFd.init() catch guard.fatal("eventfd failed");
    real.queue = completion.Queue.init(gpa, window_waker orelse completion.eventWaker(&real.efd));
    sched.init(gpa, .{});
    sched.budget_units = 0;
    sched.busy_ns = REAL_BUSY_NS;
    sched.on_end = &onEnd;
    sched.on_cancel = &onCancel;
    sched.run_defer = &runDefer;
    sched.release_conn = &releaseConn;
    sched.propagate_crash = true;
    roc.log_crash_itself = true;
    E.on_free = &onFree;
    E.delay_timer = &delayTimer;
    woke_epoch = E.epoch();
    job_wake.queue = &real.queue;
    initJobs(&jobWake);
    const hosted = @import("hosted.zig");
    const rec = hosted.started.toOwnedSlice(gpa) catch oom();
    defer gpa.free(rec);
    for (rec) |r| {
        startTaskAs(r.block, r.key, r.task, r.act, r.top, r.top, r.quiet);
        gpa.free(r.key);
        if (r.act) |x| gpa.free(x.act.event);
    }
    realSettle();
}

/// `--run`: the render law after every turn.
pub fn setCheckLaw(on: bool) void {
    // Kept across `enableReal` (which resets `real`; both hosts call this first).
    check_wanted = on;
    real.check_law = on;
}
var check_wanted = false;

/// The code of `io.exit!`, if it was called.
pub fn exitCode() ?u8 {
    return real.exit_code;
}

pub const RealStats = struct { applied: u64, stale: u64, misuse: u64, started: usize, abandoned: usize };
pub fn realStats() RealStats {
    return .{ .applied = real.applied, .stale = real.stale, .misuse = real.misuse, .started = started_count, .abandoned = sched.stats.abandoned };
}

/// Idle: nothing can happen any more without an outside event: no task runnable or
/// yielded, no timer, no IO wait, no task node to start, no completion queued. In the
/// headless runner that is the end (a task parked in `when!` has nobody to write; an
/// `every` subscription does not keep it running, it would tick forever).
pub fn idle() bool {
    if (sched.runnable() > 0 or sched.yielded() > 0) return false;
    if (sched.nextDeadline() != null) return false;
    if (pending.count() > 0 or jobs.inFlight() or gpuInFlight() or mediaInFlight()) return false;
    if (real.queue.head.load(.acquire) != null) return false;
    if (tree) |t| if (events_seen < t.task_events.items.len) return false;
    return true;
}

/// One loop turn of the real host (6.3 without the frame): start mounted task nodes,
/// wait at most `max_ns` for a completion or the next timer (not at all while a task
/// is runnable), drain the completions, run the runnable tasks under the budget.
pub fn realTurn(max_ns: u64) void {
    startMounted();
    var wait = max_ns;
    if (sched.runnable() > 0 or sched.yielded() > 0) wait = 0 else {
        if (sched.nextDeadline()) |d| wait = @min(wait, d -| roc.sched.now());
        if (realEveryBound()) |b| wait = @min(wait, b);
        if (nextDelay()) |d| wait = @min(wait, d -| sched.clock());
        if (notifications.next()) |d| wait = @min(wait, d -| sched.clock());
        if (jobs.nextDeadline()) |d| wait = @min(wait, d -| sched.clock());
    }
    if (wait > 0) {
        const wms: i32 = @intCast(@min((wait + ms - 1) / ms, std.math.maxInt(i32)));
        _ = real.efd.wait(wms);
    } else real.efd.consume();
    drain();
    jobs.expire(sched.clock());
    realStorage();
    realEvery();
    fireDelays(sched.clock());
    fireNotifications(sched.clock());
    _ = sched.turn();
    turn_no += 1;
    if (real.check_law) law();
    storeTurnEnd();
}

// ---------------------------------------------------------------- the window loop (phase 14)

/// The completion queue's waker for the next `enableReal` (the window's `dvui.refresh`);
/// null: the eventfd (headless).
var window_waker: ?completion.Waker = null;

/// Before `enableReal`: wake the window loop instead of the eventfd (set before any IO
/// thread exists, so no producer sees a half-written waker).
pub fn setWaker(w: completion.Waker) void {
    window_waker = w;
}

/// The window loop's bound on its wait, in ns (6.3 step 1): 0 while a task is runnable
/// or yielded, a task node waits for its starter or a completion is queued; else the
/// time to the next timer; null when no timer is set (wait for an event).
pub fn waitBound() ?u64 {
    if (mode != .real) return null;
    if (sched.runnable() > 0 or sched.yielded() > 0) return 0;
    if (real.queue.head.load(.acquire) != null) return 0;
    if (tree) |t| if (events_seen < t.task_events.items.len) return 0;
    var deadline: ?u64 = if (sched.nextDeadline()) |d| @min(d, nextDelay() orelse d) else nextDelay();
    if (jobs.nextDeadline()) |d| deadline = @min(d, deadline orelse d);
    if (notifications.next()) |d| deadline = @min(d, deadline orelse d);
    const timer: ?u64 = if (deadline) |d| d -| sched.clock() else null;
    const next_tick = realEveryBound();
    if (timer == null) return next_tick;
    if (next_tick == null) return timer;
    return @min(timer.?, next_tick.?);
}

/// The window loop, after the frame's handlers ran (6.3 step 5): a handler's write
/// wakes `when!` (R10, as `afterEvent`), the task nodes it mounted start; the tasks
/// then run in the next turn, under the budget (no settle here).
pub fn afterHandlers() void {
    if (mode != .real) return;
    if (E.epoch() != woke_epoch) afterWrite();
    startMounted();
}

/// Run turns until no task is runnable now (a script step; no waiting for IO or time).
fn realSettle() void {
    var turns: usize = 0;
    while (true) {
        startMounted();
        drain();
        if (sched.runnable() == 0 and sched.yielded() == 0) {
            if (tree) |t| if (events_seen < t.task_events.items.len) continue;
            if (spec_host and tapeWake()) continue;
            break;
        }
        if (turns >= MAX_TURNS) {
            fail("tasks still runnable after {d} turns", .{MAX_TURNS});
            break;
        }
        realTurn(0);
        turns += 1;
    }
}

/// Run the loop for `ns` of wall time (a script's `wait`, `until`).
pub fn runFor(ns: u64) void {
    const until = roc.sched.now() + ns;
    while (true) {
        const n = roc.sched.now();
        if (n >= until) break;
        realTurn(until - n);
    }
    realSettle();
}

/// Take the completions pushed so far (FIFO): each goes to the task whose wait it
/// answers, which becomes runnable; a stdin `ready` wakes every stdin reader; a
/// completion whose wait is gone is dropped.
fn drain() void {
    var b = real.queue.drain();
    while (b.next()) |c| {
        if (c.waiter.task == JOB_TASK) {
            real.queue.destroy(c);
            jobs.deliver();
            gameArrival();
            continue;
        }
        if (c.waiter.task == MEDIA_TASK) {
            real.queue.destroy(c);
            mediaDeliver();
            continue;
        }
        if (c.waiter.task == NOTIFY_TASK) {
            if (c.status != 200 or c.num != 0) applog.line("a waiting notification was not shown: the notification program failed");
            real.queue.destroy(c);
            continue;
        }
        if (c.waiter.task == GPU_TASK) {
            real.queue.destroy(c);
            gpuDeliver();
            continue;
        }
        if (c.waiter.task == WATCH_TASK) {
            storeExternal();
            real.queue.destroy(c);
            continue;
        }
        if (c.waiter.task == STORE_TASK or c.waiter.task == PICK_TASK) {
            if (c.waiter.task == STORE_TASK) storeWritten(c) else pickAnswered(c);
            real.queue.destroy(c);
            continue;
        }
        if (c.waiter.task == STDIN_WAITER.task) {
            var it = pending.iterator();
            while (it.next()) |e| if (e.value_ptr.kind == .stdin) sched.wakeIf(e.key_ptr.*, e.value_ptr.seq);
            real.applied += 1;
            real.queue.destroy(c);
            continue;
        }
        const p = pending.getPtr(c.waiter.task) orelse {
            real.stale += 1;
            real.queue.destroy(c);
            continue;
        };
        if (p.seq != c.waiter.seq or p.done != null) {
            real.stale += 1;
            real.queue.destroy(c);
            continue;
        }
        p.done = c;
        sched.wakeIf(c.waiter.task, c.waiter.seq);
    }
}

fn httpClient() !*http_mod.Http {
    if (real.http) |h| return h;
    const h = try gpa.create(http_mod.Http);
    errdefer gpa.destroy(h);
    try h.init(gpa, &real.queue, http_mod.Options.fromEnv());
    real.http = h;
    return h;
}

fn stdioOf() !*stdio_mod.Stdio {
    if (real.stdio) |s| return s;
    const s = try gpa.create(stdio_mod.Stdio);
    errdefer gpa.destroy(s);
    try s.init(gpa, &real.queue, .{ .flush_timeout_ms = EXIT_NS / ms });
    real.stdio = s;
    return s;
}

/// Kind 11 (and the host's own lines, R12): queued for the writer thread (R16).
fn printReal(stream: stdio_mod.Stream, text: []const u8) void {
    const s = stdioOf() catch {
        std.debug.print("{s}\n", .{text});
        return;
    };
    s.print(stream, text) catch std.debug.print("{s}\n", .{text});
}

/// Run turns until each task that exists now has taken its first step. A handler's `ctx.store!`
/// is a task whose first step is the store, so the exit keeps it. Runnable tasks resume first in,
/// first out, and each turn resumes at least one: the number of turns has a bound.
fn beginAll() void {
    const newest = serial;
    while (hasUnbegun(newest)) realTurn(0);
}

/// Whether a task up to the serial number `newest` has not taken its first step.
fn hasUnbegun(newest: u32) bool {
    for (live.items) |i| {
        if (i.serial > newest or i.canceled) continue;
        const t = sched.get(i.id) orelse continue;
        if (!t.has_stack) return true;
    }
    return false;
}

/// R17: every task takes its first step, then cancel every task, run the loop until they have
/// ended (at most 2 s: their defers apply), then flush standard output and error and stop the IO threads.
/// True when no task and no fiber stack is left.
fn shutdownReal() bool {
    beginAll();
    if (live.items.len > 0) note("exit: cancel {d} task(s)", .{live.items.len});
    for (live.items) |i| cancelTask(i, "exit");
    const until = roc.sched.now() + EXIT_NS;
    while (live.items.len > 0 and roc.sched.now() < until) realTurn(10 * ms);
    const left = live.items.len;
    if (left > 0) std.debug.print("[host] exit: {d} task(s) did not end within 2 s\n", .{left});
    stopIo();
    note("exit: {d} task(s) started, {d} left, {d} fiber stack(s) in use", .{ started_count, left, sched.pool.in_use });
    return left == 0 and sched.pool.in_use == 0 and sched.live() == 0;
}

/// Flush and stop stdio and HTTP (their threads end), drop what is still queued.
fn stopIo() void {
    // The job threads first: none wakes the queue after this.
    stopJobs();
    // The database threads: each closes its database.
    if (real.sqlite) |s| {
        s.deinit();
        gpa.destroy(s);
        real.sqlite = null;
    }
    // The WebSocket IO threads first (they use the HTTP client's `Io`).
    stopWs();
    // Batch 3C: children killed, the job pool and the watch thread joined.
    stopRes();
    // ST1b: the storage file's last change, written now (Q3).
    storeFlush();
    jsonTraceClose();
    guard.stopPureLoopStop();
    guard.on_fatal = null;
    applog.close();
    if (real.stdio) |s| {
        s.deinit();
        gpa.destroy(s);
        real.stdio = null;
    }
    if (real.http) |h| {
        h.deinit();
        gpa.destroy(h);
        real.http = null;
    }
    var it = pending.valueIterator();
    while (it.next()) |p| if (p.done) |c| real.queue.destroy(c);
    pending.clearRetainingCapacity();
    var b = real.queue.drain();
    while (b.next()) |c| {
        real.stale += 1;
        real.queue.destroy(c);
    }
}

fn deinitReal() void {
    stopIo();
    pending.deinit(gpa);
    pending = .empty;
    real.queue.deinit();
    real.efd.deinit();
}

/// The Roc arguments of `Host.call!` (`text`, `body`): borrowed until `release`. A
/// kind that waits releases them before it parks, so an abandoned task leaks nothing.
pub const Args = struct {
    text_: RocStr,
    body_: Bytes,
    released: bool = false,

    pub fn text(a: *const Args) []const u8 {
        return a.text_.asSlice();
    }
    pub fn body(a: *const Args) []const u8 {
        return a.body_.items();
    }
    pub fn release(a: *Args) void {
        if (a.released) return;
        a.released = true;
        a.text_.decref(&roc.host);
        a.body_.decref(&roc.host);
    }
};

/// A wait of a canceled task: status 2 at once (the watchdog counts it).
fn canceledAnswer() Answer {
    _ = sched.beginWait();
    return waitStatus(false);
}

/// Park until the pending wait of `i` is answered or canceled; the completion (owned
/// by the caller, `real.queue.destroy`), or null when canceled.
fn awaitCompletion(i: *Info) ?*completion.Completion {
    const ok = sched.endWait();
    const p = (pending.fetchRemove(i.id) orelse guard.fatal("tasks: a pending wait went missing")).value;
    if (!ok) {
        if (p.done) |c| {
            real.stale += 1;
            real.queue.destroy(c);
        }
        if (p.kind == .http) if (real.http) |h| h.cancel(p.op);
        if (p.kind == .ws_connect) wsAbort(p.op);
        if (p.kind == .job) if (pool) |pl| pl.cancel(p.op);
        return null;
    }
    const c = p.done orelse {
        // Woken without a completion: not a path the host takes.
        real.misuse += 1;
        return null;
    };
    if (c.waiter.seq != p.seq) real.misuse += 1;
    real.applied += 1;
    return c;
}

/// Kind 1 in the real host: the request goes to the HTTP pool; the task waits for its
/// completion. Canceling the task cancels the request (the server sees the connection
/// close); its late completion is dropped.
fn requestReal(i: *Info, timeout_ms: u64, a: *Args) Answer {
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    {
        const text = a.text();
        const line = text[0 .. std.mem.indexOfScalar(u8, text, '\n') orelse text.len];
        logRequest(line);
        if (routeFor(line)) |r| {
            // A `route` line of the script: answered here, the network is not asked.
            note("t{d} request {s} (routed)", .{ i.serial, line });
            a.release();
            if (timeout_ms != 0 and timeout_ms < r.delay_ms) {
                const ok = sched.sleepFor(timeout_ms * ms);
                note("t{d} response {s}", .{ i.serial, if (ok) "timeout" else "canceled" });
                return if (ok) answer(1, 0, "", "") else waitStatus(false);
            }
            if (!sched.sleepFor(r.delay_ms * ms)) {
                note("t{d} response canceled", .{i.serial});
                return waitStatus(false);
            }
            note("t{d} response {d}", .{ i.serial, r.status });
            return answer(r.status, 0, "", r.body);
        }
    }
    var hb: [64]http_mod.Header = undefined;
    var req = http_mod.Request.parse(a.text(), a.body(), timeout_ms, &hb) catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    if (req.file) |part| {
        const f = store.find(part.id) orelse {
            a.release();
            return answer(0, 0, "no such file", "");
        };
        attachFile(&req, part, f, &hb);
    }
    const h = httpClient() catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    note("t{d} request {s} {s}", .{ i.serial, req.method, req.url });
    const seq = sched.beginWait() orelse unreachable; // not canceled (checked above)
    const op = h.submit(.{ .task = i.id, .seq = seq }, req) catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    a.release(); // `submit` copied the request
    pending.put(gpa, i.id, .{ .kind = .http, .op = op, .seq = seq }) catch oom();
    const c = awaitCompletion(i) orelse {
        note("t{d} response canceled", .{i.serial});
        return waitStatus(false);
    };
    defer real.queue.destroy(c);
    note("t{d} response {d}", .{ i.serial, c.status });
    return answer(c.status, c.num, c.text, c.body);
}

/// The picked file `f`, or its `part`, as the body of `req`: the bytes of a spec's file, or
/// the path that the worker reads. A whole file brings its `content-type`, as on the web.
fn attachFile(req: *http_mod.Request, part: http_mod.FilePart, f: *const Store.File, header_buf: []http_mod.Header) void {
    const range = part.within(f.size);
    if (f.bytes) |b| {
        req.body = b[@intCast(range.start)..][0..@intCast(range.len)];
    } else {
        req.body = &.{};
        req.body_file = .{ .path = f.path, .start = range.start, .len = range.len };
    }
    const n = req.headers.len;
    if (part.len != null or f.mime.len == 0 or n == header_buf.len) return;
    for (req.headers) |hd| if (std.ascii.eqlIgnoreCase(hd.name, "content-type")) return;
    header_buf[n] = .{ .name = "content-type", .value = f.mime };
    req.headers = header_buf[0 .. n + 1];
}

/// Kind 10 in the real host: the next line of standard input (200), the end (0), or
/// canceled (2). A canceled read loses nothing: the line stays queued in `stdio`.
fn readLineReal(i: *Info) Answer {
    const s = stdioOf() catch |e| return answer(0, 0, @errorName(e), "");
    while (true) {
        const seq = sched.beginWait() orelse return waitStatus(false);
        switch (s.readLine(STDIN_WAITER) catch |e| return answer(0, 0, @errorName(e), "")) {
            .line => |l| {
                defer s.freeLine(l);
                return answer(200, 0, l, "");
            },
            .eof => return answer(0, 0, "", ""),
            .wait => {},
        }
        pending.put(gpa, i.id, .{ .kind = .stdin, .seq = seq }) catch oom();
        note("t{d} read_line: wait", .{i.serial});
        const ok = sched.endWait();
        const p = pending.fetchRemove(i.id).?.value;
        if (p.done) |c| real.queue.destroy(c);
        if (!ok) {
            note("t{d} read_line: canceled", .{i.serial});
            return waitStatus(false);
        }
        // Ready: ask again (another reader may have taken the line).
    }
}

/// Kind 16: the hash of `body` by the algorithm named in `text` (status 0: unknown).
fn digest(alg: []const u8, bytes: []const u8) Answer {
    const H = std.crypto.hash;
    inline for (.{
        .{ "SHA-1", H.Sha1 },
        .{ "SHA-256", H.sha2.Sha256 },
        .{ "SHA-384", H.sha2.Sha384 },
        .{ "SHA-512", H.sha2.Sha512 },
    }) |e| {
        if (std.ascii.eqlIgnoreCase(alg, e[0])) {
            var out: [e[1].digest_length]u8 = undefined;
            e[1].hash(bytes, &out, .{});
            return answer(200, 0, "", &out);
        }
    }
    return answer(0, 0, "unknown digest", "");
}

/// Kind 4: `num` random bytes (6: more than 65536, or no random source).
fn randomCall(num: u64) Answer {
    const bytes = platform.randomBytes(gpa, num) catch |e| switch (e) {
        error.TooMany => return answer(6, 0, "more than 65536 random bytes", ""),
        error.NoSource => return answer(6, 0, "no random source", ""),
        error.OutOfMemory => oom(),
    };
    defer gpa.free(bytes);
    return answer(200, 0, "", bytes);
}

/// Kind 15 (R17): remember the code, cancel every task (the caller too). The loop
/// of the headless runner then ends; a script goes on with no task running.
fn requestExit(code: u8) void {
    if (real.exit_code == null) real.exit_code = code;
    note("exit {d}: cancel {d} task(s)", .{ code, live.items.len });
    for (live.items) |x| cancelTask(x, "exit");
}

/// After a driver step (an event): start mounted task nodes and run turns until no
/// task is runnable. Time does not move.
pub fn afterEvent() void {
    if (mode == .record) return;
    // A handler's write is a model write too (R10); a step that wrote nothing
    // (an `advance`, an `expect`) wakes nobody.
    if (E.epoch() != woke_epoch) afterWrite();
    if (mode == .real) realSettle() else settle();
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
    if (mode == .record) return true;
    if (mode == .real) return shutdownReal();
    if (live.items.len > 0) note("exit: cancel {d} task(s)", .{live.items.len});
    for (live.items) |i| cancelTask(i, "exit");
    settle();
    const left = live.items.len;
    const stacks = sched.pool.in_use;
    note("exit: {d} task(s) started, {d} left, {d} fiber stack(s) in use", .{ started_count, left, stacks });
    return left == 0 and stacks == 0 and sched.live() == 0;
}

/// E8: the clock of the headless host's tween plays (ns): the virtual clock in the
/// simulation (it moves only by `advance`), the monotonic clock in the real host, 0 before
/// `sim` or `real`. The DVUI walk plays on DVUI's frame time instead.
pub fn clockNs() i64 {
    return switch (mode) {
        .record => 0,
        .sim => @intCast(vnow),
        .real => @intCast(roc.sched.now()),
    };
}

/// Tasks abandoned so far (crash, stack overflow, watchdog): their heap leaks (R14).
pub fn abandoned() usize {
    return if (mode != .record) sched.stats.abandoned else 0;
}

/// After the engine is torn down.
pub fn deinit() void {
    storeDeinit();
    if (mode == .record) return;
    if (mode == .real) deinitReal();
    roc.log_crash_itself = false;
    E.on_free = null;
    E.delay_timer = null;
    delays.clearAndFree(gpa);
    notifications.deinit(gpa);
    stopJobs();
    gpuStop();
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
    for (request_log.items) |l| gpa.free(l);
    request_log.deinit(gpa);
    live.deinit(gpa);
    parked.deinit(gpa);
    defer_anchors.deinit(gpa);
    deinitWs();
    deinitRes();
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
        if (sched.runnable() == 0 and sched.yielded() == 0 and !due) {
            if (spec_host and tapeWake()) continue;
            break;
        }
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
    while (true) {
        // The next timer or `every` tick, whichever is first (a tick before the timers
        // due at the same time, BOINK_SPECS 5).
        const d_timer = sched.nextDeadline();
        const d_every = nextEvery(vnow);
        const d_delay = nextDelay();
        const d_job = jobs.nextDeadline();
        const d_frame: ?u64 = if (gameRunning()) game.vsync.following(vnow) else null;
        const d_notify = notifications.next();
        const d = @min(d_timer orelse std.math.maxInt(u64), d_every orelse std.math.maxInt(u64), d_delay orelse std.math.maxInt(u64), d_job orelse std.math.maxInt(u64), d_frame orelse std.math.maxInt(u64), d_notify orelse std.math.maxInt(u64));
        if (d > target) break;
        const before = vnow;
        vnow = @max(vnow, d);
        if (d_every == d) tickEvery(before, vnow, vnow / ms);
        if (d_delay == d) fireDelays(vnow);
        if (d_job == d) jobs.expire(vnow);
        if (d_notify == d) fireNotifications(vnow);
        if (d_frame == d) gameTurn(vnow, false);
        settle();
    }
    vnow = target;
    settle();
}

// ---------------------------------------------------------------- delayed awaits (RT14)

/// The timers of delayed awaits (`{#await}` `delay={ms}`, `E.delay_timer`): the pending block
/// and its time on the scheduler's clock (ns). Before the scheduler runs, the clock is 0.
const DelayTimer = struct { bh: u64, at: u64 };
var delays: std.ArrayList(DelayTimer) = .empty;

fn delayTimer(bh: u64, after_ms: u32) void {
    const now: u64 = if (mode == .record) 0 else sched.clock();
    delays.append(gpa, .{ .bh = bh, .at = now +| @as(u64, after_ms) * ms }) catch oom();
}

/// The time of the first delay timer, or null without one.
fn nextDelay() ?u64 {
    var best: ?u64 = null;
    for (delays.items) |d| if (best == null or d.at < best.?) {
        best = d.at;
    };
    return best;
}

/// Fire the delay timers due at clock time `now`, in time order (`E.delayFire`).
fn fireDelays(now: u64) void {
    while (true) {
        var k: ?usize = null;
        for (delays.items, 0..) |d, n| if (d.at <= now and (k == null or d.at < delays.items[k.?].at)) {
            k = n;
        };
        const d = delays.orderedRemove(k orelse return);
        if (!E.delayFire(d.bh)) continue;
        note("delay: the await of block {d} changed", .{E.Core.indexOf(d.bh)});
        law();
    }
}

// ---------------------------------------------------------------- `every` subscriptions

/// The period in ns of `every` subscription node `h` (its argument is in ms), or null
/// for another node or a period of 0.
fn everyPeriod(t: *tree_mod.Tree, h: u32) ?u64 {
    if (t.node(h).kind != .sub or !std.mem.eql(u8, t.tagOf(h), "every")) return null;
    const rec = t.subs.get(.{ .block = t.node(h).sub_block, .index = t.node(h).sub_index }) orelse return null;
    const p = std.fmt.parseInt(u64, rec.arg, 10) catch return null;
    if (p == 0) return null;
    return p *| ms;
}

/// The first tick after clock time `after` (ns) of the mounted `every` subscriptions:
/// the least multiple of a period above `after` (the clock starts at 0, so a
/// subscription that mounts between ticks first fires at the next multiple). Null
/// without one.
fn nextEvery(after: u64) ?u64 {
    const t = tree orelse return null;
    var best: ?u64 = null;
    var it = t.subs.valueIterator();
    while (it.next()) |rec| {
        if (rec.task) continue;
        const p = everyPeriod(t, rec.node) orelse continue;
        const at = (after / p +| 1) *| p;
        if (best == null or at < best.?) best = at;
    }
    return best;
}

/// Tick, in document order, each `every` subscription with a multiple of its period in
/// `(from, to]` (clock ns; once, when the loop fell behind by more than a period): its
/// handler gets `data_ms` (the tick's time in ms, as the web's `Date.now()`). A tick
/// is a model write (R10: it wakes `when!`); the render law holds after each.
fn tickEvery(from: u64, to: u64, data_ms: u64) void {
    const t = tree orelse return;
    var nodes: std.ArrayList(u32) = .empty;
    defer nodes.deinit(t.gpa);
    t.select("every", &nodes);
    // The subscriptions first: a tick may unmount others (their block is then gone).
    const Due = struct { block: u64, index: u32, period: u64 };
    var due: std.ArrayList(Due) = .empty;
    defer due.deinit(gpa);
    for (nodes.items) |h| {
        const p = everyPeriod(t, h) orelse continue;
        if (to / p > from / p) due.append(gpa, .{ .block = t.node(h).sub_block, .index = t.node(h).sub_index, .period = p / ms }) catch oom();
    }
    var buf: [24]u8 = undefined;
    const data = std.fmt.bufPrint(&buf, "{d}", .{data_ms}) catch unreachable;
    for (due.items) |s| {
        if (!E.fire(s.block, s.index, data)) continue;
        note("every {d}: tick", .{s.period});
        law();
    }
    if (E.epoch() != woke_epoch) afterWrite();
}

/// Real mode: the `every` ticks are done up to this clock time (ns since `real.t0`).
var every_done: u64 = 0;

/// Real mode, each turn: tick the `every` subscriptions with a multiple of their period
/// since the last turn (on the clock since `real.t0`).
fn realEvery() void {
    const now = roc.sched.now() -| real.t0;
    defer every_done = now;
    const d = nextEvery(every_done) orelse return;
    if (d <= now) tickEvery(every_done, now, wallMs());
}

/// Real mode: ns until the next `every` tick, or null without one.
fn realEveryBound() ?u64 {
    const d = nextEvery(every_done) orelse return null;
    return d -| (roc.sched.now() -| real.t0);
}

/// The render law after a turn: the tree's dump equals `View.render` of the model. It renders
/// the whole view (every row of a list), so a real run does it only when it checks
/// (`check_law`); the record and sim hosts are test hosts and always do.
fn law() void {
    if (mode == .real and !real.check_law) return;
    const t = tree orelse return;
    var dump: std.ArrayList(u8) = .empty;
    defer dump.deinit(gpa);
    t.dump(&dump);
    if (E.Core.framePending()) return;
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
    counts.canceled += 1;
    note("t{d} cancel ({s})", .{ i.serial, why });
    // Its worker jobs go with it (`on_cancel`).
    jobs.askerGone(t.id);
    sqliteRelease(t.id);
}

fn findKey(anchor: u64, key: []const u8) ?usize {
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
fn cancelKey(anchor: u64, key: []const u8, except: ?*Info) void {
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

fn onFree(bh: u64) void {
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

fn snapOf(bh: u64) ?*Snap {
    for (snaps.items) |*sn| if (sn.block == bh) return sn;
    return null;
}

/// The `id` attribute of the nearest element around subscription `index` of `block`
/// (the task node itself has none), for task paths: `#search load roc`.
fn nearestId(block: u64, index: u32) ?[]const u8 {
    const t = tree orelse return null;
    const rec = t.subs.get(.{ .block = block, .index = index }) orelse return null;
    var h = t.node(rec.node).parent;
    while (h != NONE and h != 0) : (h = t.node(h).parent) {
        if (t.attrOf(h, "id")) |id| if (id.len > 0) return id;
    }
    return null;
}

/// Start a task (`Host.start!`). Takes the key and the box.
pub fn startTask(block: u64, key: []const u8, box: Callable) void {
    const top = takeTop();
    const root = takeRoot();
    startTaskAs(block, key, box, if (E.ACT) |a| .{ .act = a, .writes = E.actWrites() } else null, root, top, takeQuiet());
}

/// The act a start had (record mode keeps it until `sim` or `real`), with its write set.
pub const RecordedAct = struct { act: E.Act, writes: u64 };

/// The act that runs now, for a start that record mode keeps (its event copied).
pub fn recordAct() ?RecordedAct {
    const a = E.ACT orelse return null;
    var r: RecordedAct = .{ .act = a, .writes = E.actWrites() };
    r.act.event = gpa.dupe(u8, a.event) catch oom();
    return r;
}

/// `startTask` with the act that started the task (null: a task or `init!` did); `root`:
/// owned by the root block, which keeps its key table (`Ctx.root`); `top`: it also reads
/// and writes at the root block (`Ctx.top`; a top task starts its tasks through its top `Ctx`,
/// so they come with kind 65 too); `quiet`: a `Cmd` reply.
fn startTaskAs(block_: u64, key: []const u8, box: Callable, act: ?RecordedAct, root: bool, top: bool, quiet: bool) void {
    var owner: Owner = .{ .block = 0, .sub = NONE };
    var path: std.ArrayList(u8) = .empty;
    var writes: u64 = E.actWrites();
    if (act) |r| {
        const a = r.act;
        writes = r.writes;
        owner = .{ .block = a.block, .sub = if (a.sub) a.index else NONE };
        if (a.sub) {
            // Batch 3C: named by the nearest `Dvui.id` around the task node.
            if (nearestId(a.block, a.index)) |id| path.print(gpa, "#{s} ", .{id}) catch oom();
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
        writes = cur.writes;
        path.print(gpa, "{s} > {s}", .{ cur.path, if (key.len > 0) key else "run" }) catch oom();
    } else {
        path.appendSlice(gpa, "init") catch oom();
    }
    const block: u64 = if (top) 0 else block_;
    if (root) owner = .{ .block = 0, .sub = NONE };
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
    i.* = .{ .serial = serial, .owner = owner, .anchor = anchor, .env_block = block, .path = path.toOwnedSlice(gpa) catch oom(), .writes = writes, .top = top, .quiet = quiet };
    live.append(gpa, i) catch oom();
    if (block != 0) {
        item_tasks += 1;
        E.KEEP_BEFORE = true;
    }
    i.id = sched.spawnDetached(.{ .unit = box }, i);
    sched.get(i.id).?.label = i.serial;
    note("t{d} start [{s}]{s}{s}{s}", .{ i.serial, i.path, if (key.len > 0) " key " else "", key, if (top) " top" else if (root) " root" else "" });
    jsonStart(i);
    if (key.len > 0) enterKey(i, key);
}

// ---------------------------------------------------------------- scopes and children (phase 11)

fn needTask(comptime what: []const u8) *Info {
    if (mode == .record) guard.fatal(what ++ " with no scheduler running (a script needs `sim`)");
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
        .top = cur.top,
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
    jsonStart(i);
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
    if (mode != .record) sched.hostTick();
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
    if (E.taskWrite(at, d.f, d.writes)) {
        counts.defers += 1;
        note("t{d} defer applied", .{who});
        afterWrite();
    } else note("t{d} defer dropped (block gone)", .{who});
}

/// The anchor of each block a defer was registered for (the block may go first).
const DeferAnchor = struct { block: u64, anchor: u64 };
var defer_anchors: std.ArrayList(DeferAnchor) = .empty;

fn rememberAnchor(block: u64) void {
    for (defer_anchors.items) |a| if (a.block == block) return;
    const anchor = E.taskAnchor(block) orelse return;
    if (anchor == block) return;
    defer_anchors.append(gpa, .{ .block = block, .anchor = anchor }) catch oom();
}

/// On the main stack, when a task has ended.
fn onEnd(t: *S.Task) void {
    const i = infoOf(t);
    t.info = null;
    if (json_trace != null) jsonEvent("E", i.serial, "task", 0, if (t.state == .crashed) "crashed" else if (i.canceled) "canceled" else "end");
    counts.ended += 1;
    jobs.askerGone(t.id);
    sqliteRelease(t.id);
    gpuEndScope(t.id);
    // A task abandoned in an IO wait (a crash of a child, R14): its wait goes.
    if (pending.fetchRemove(t.id)) |kv| {
        if (kv.value.done) |c| real.queue.destroy(c);
        if (kv.value.kind == .http) if (real.http) |h| h.cancel(kv.value.op);
        if (kv.value.kind == .ws_connect) wsAbort(kv.value.op);
        if (kv.value.kind == .job) if (pool) |pl| pl.cancel(kv.value.op);
    }
    if (t.state == .crashed) {
        const msg: []const u8 = switch (t.why orelse .crash) {
            .crash => roc.crash_msg[0..roc.crash_len],
            .guard_hit, .canary => "stack overflow",
            .no_stack => "no stack",
            .watchdog => "canceled, it did not end in time (R15)",
            .child_crashed => "a child crashed",
            .pure_loop => "ran 5 s without a host call (a pure loop; the --boink-check stop)",
        };
        switch (t.why orelse .crash) {
            .watchdog => note("t{d} abandoned (watchdog)", .{i.serial}),
            .child_crashed => note("t{d} abandoned (a child crashed)", .{i.serial}),
            else => note("t{d} crashed: {s}", .{ i.serial, msg }),
        }
        // R14: one log line with the path, the message and the live-allocation count.
        if (t.why != .child_crashed) {
            var lbuf: [1024]u8 = undefined;
            const l = std.fmt.bufPrint(&lbuf, "[host] task {s} [{s}]: {s} (live allocations {d})", .{
                if (t.why == .watchdog) "abandoned by the watchdog" else "crashed",
                i.path,
                msg,
                roc.live.load(.monotonic),
            }) catch "[host] task crashed";
            std.debug.print("{s}\n", .{l});
            applog.line(l);
        }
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

const WriteCall = struct { block: u64, box: Callable, info: ?*Info, writes: u64 };

/// A write on the main stack (a handler's `access!`, a task with no fiber).
fn doWrite(ctx: *anyopaque) void {
    const c: *WriteCall = @ptrCast(@alignCast(ctx));
    const who = if (c.info) |i| i.serial else 0;
    if (E.liveBlock(c.block) == null) {
        counts.dropped += 1;
        return note("t{d} write dropped (block gone)", .{who});
    }
    counts.writes += 1;
    note("t{d} write", .{who});
    _ = E.taskWrite(c.block, c.box, c.writes);
    afterWrite();
}

/// The second half of a task's write, on the main stack: the new model, the refresh
/// with the write's set (`writes`).
const Commit = struct { block: u64, out: abi.RocBox, info: *Info, writes: u64 };
fn doCommit(ctx: *anyopaque) void {
    const c: *Commit = @ptrCast(@alignCast(ctx));
    counts.writes += 1;
    note("t{d} write", .{c.info.serial});
    _ = E.taskWriteCommit(c.block, c.out, c.writes);
    afterWrite();
}

/// After each applied write: tasks parked on kind 13 run again (R10).
fn afterWrite() void {
    woke_epoch = E.epoch();
    wakeParked();
}

fn wakeParked() void {
    const ps = parked.toOwnedSlice(gpa) catch oom();
    defer gpa.free(ps);
    for (ps) |p| sched.wakeIf(p.id, p.seq);
}

/// `Host.write!`. Takes the box. `tagged`: the mode (0 now, 1 at the end of the scope)
/// in bits 0 to 7, a writer tag (core `Writer`) from bit 8: the write has that writer's
/// set (`E.writerSet`, X2b).
pub fn write(block: u64, tagged: u32, box: Callable) void {
    if (mode == .record) guard.fatal("Host.write! with no scheduler running (a script needs `sim`)");
    partGone(block);
    const cur = currentInfo();
    const wmode = tagged & 0xff;
    // The reply of a `Cmd` writes nothing: no write, no refresh.
    if (cur) |i| if (i.quiet) {
        note("t{d} write dropped (quiet)", .{i.serial});
        roc.decref(box);
        return;
    };
    // The running task's set; else a handler's (its label scope) while its acts run; else all.
    const writes = E.writerSet(if (cur) |i| i.writes else E.actWrites(), tagged >> 8);
    if (wmode == 1 and sched.current != null) {
        // R8: applied when the current scope of the running task ends.
        rememberAnchor(block);
        sched.addDefer(.{ .tag = block, .f = box, .writes = if (cur != null) writes else std.math.maxInt(u64) });
        return;
    }
    if (cur) |i| if (i.canceled) {
        counts.dropped += 1;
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
            counts.dropped += 1;
            note("t{d} write dropped (block gone)", .{i.serial});
            roc.decref(box);
            return;
        };
        roc.decref(box);
        var c = Commit{ .block = block, .out = out, .info = i, .writes = writes };
        sched.callOnMain(&doCommit, &c);
        return;
    }
    // A write from a handler's acts (a Ctx write) keeps the handler's label scope.
    var c = WriteCall{ .block = block, .box = box, .info = cur, .writes = writes };
    sched.callOnMain(&doWrite, &c);
    roc.decref(box);
}

/// `Host.settle!`: the end of an await's task (docs/BOINK_TASK_WRITES.md 4.3). Takes the box
/// of the settled part's table. A canceled task settles nothing: its table is dropped (R6).
/// Else, on the main stack, the engine swaps the part in for the pending part of `block`.
pub fn settleAwait(block: u64, table: *abi.Template) void {
    const cur = currentInfo();
    var c = SettleCall{ .block = block, .table = table, .info = cur, .drop = false };
    if (cur) |i| if (i.canceled) {
        counts.dropped += 1;
        note("t{d} settle dropped (canceled)", .{i.serial});
        c.drop = true;
    };
    sched.callOnMain(&doSettle, &c);
}

const SettleCall = struct { block: u64, table: *abi.Template, info: ?*Info, drop: bool };
fn doSettle(ctx: *anyopaque) void {
    const c: *SettleCall = @ptrCast(@alignCast(ctx));
    const who = if (c.info) |i| i.serial else 0;
    if (E.settle(c.block, c.table, c.drop)) {
        note("t{d} settle ({d} hole calls)", .{ who, E.Core.STAT_CALLS });
    } else if (!c.drop) {
        counts.dropped += 1;
        note("t{d} settle dropped (not a pending block)", .{who});
    }
}

/// F4: a task of `Ctx.root` (owned by the root block) that reads or writes its part after
/// the part went is canceled at that touch: the write is dropped, its next wait gives
/// `Canceled` (as on the web, which has no snapshot for the read).
fn partGone(block: u64) void {
    const i = currentInfo() orelse return;
    if (!i.canceled and i.owner.block == 0 and E.liveBlock(block) == null) cancelTask(i, "part gone");
}

/// `Host.model!`: the model now, or the snapshot of a freed block (R9).
pub fn model(block: u64) abi.RocBox {
    if (mode == .record) guard.fatal("Host.model! with no scheduler running");
    partGone(block);
    if (E.liveBlock(block) == null) if (snapOf(block)) |sn| {
        abi.increfBox(sn.model, 1);
        return sn.model;
    };
    return E.modelRef();
}

/// `Host.env!`: the block's env now, or the snapshot's (R9).
pub fn env(block: u64) EnvList {
    if (mode == .record) guard.fatal("Host.env! with no scheduler running");
    partGone(block);
    var e: std.ArrayList(u64) = .empty;
    defer e.deinit(gpa);
    if (!E.envOf(block, &e)) if (snapOf(block)) |sn| e.appendSlice(gpa, sn.env) catch oom();
    return if (e.items.len == 0) EnvList.empty() else EnvList.fromSlice(e.items, &roc.host);
}

/// `Host.cancel_key!` from a handler: the key table of the block's anchor.
pub fn cancelKeyOf(block: u64, key: []const u8) void {
    if (mode == .record) return;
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

/// `Host.call!` (5.3). Borrows the arguments; a kind that waits releases them first.
pub fn call(kind: u32, num: u64, a: *Args) Answer {
    if (spec_host and mode != .record and tape.Player.has(kind)) if (tape.player()) |p| return tapedCall(p, kind, num, a);
    // Batch 3C: a span per wait in the JSON trace.
    if (json_trace != null and waitingKind(kind)) if (currentInfo()) |i| {
        const sn = i.serial;
        jsonEvent("B", sn, "wait", kind, "");
        const r = callInner(kind, num, a);
        jsonEvent("E", sn, "wait", kind, "");
        return r;
    };
    return callInner(kind, num, a);
}

/// A call of the spec host with a tape: the answer that a replay gives (hostlib/tape), in its order.
fn tapedCall(p: *tape.Player, kind: u32, num: u64, a: *Args) Answer {
    const i = currentInfo();
    const number = p.ask(kind);
    const form = p.form(number);
    const path = if (kind == 143) gpa.dupe(u8, a.text()) catch oom() else "";
    defer gpa.free(path);
    var own = waitStatus(false);
    if (form == .taped) a.release() else {
        if (i) |x| x.taped_sheet = if (kind == 149) p.answer(number).?.body else "";
        own = callInner(kind, num, a);
        p.own(number, kind, num, path, own.status, own.num, own.text.asSlice(), own.body.items());
    }
    const taped = p.now(number) orelse late: {
        if (i == null) p.differ("call {d} of the game, of kind {d}, is not at its place on the tape", .{ number, kind });
        if (i == null or !tapeWait(p, i.?, number)) {
            p.forget(number);
            return if (form == .taped) waitStatus(false) else own;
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
    own.text.decref(&roc.host);
    own.body.decref(&roc.host);
    return answer(taped.status, taped.num, taped.text, taped.body);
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
    const w = p.wake() orelse {
        if (parked.items.len == 0 or !p.looks()) return false;
        wakeParked();
        return true;
    };
    sched.wakeIf(w.task, w.seq);
    return true;
}

/// The flags for `init!` of the page of the recording. Null with no tape.
pub fn tapeFlags() ?[]const u8 {
    return if (tape.player()) |p| p.tape.flags else null;
}

/// `host tape-play`: frames of 16 ms until the tape is at its end, or waits for something that does
/// not come.
fn tapePlay(until: ?usize) void {
    const p = tape.player() orelse return fail("no tape (BOINK_TAPE)", .{});
    p.until = until;
    var still: u32 = 0;
    while (p.differs.len == 0 and still < 100 and failure.items.len == 0 and !p.stands()) {
        const at = p.next;
        awaitWork();
        if (spec_host) spec_uploads.frame();
        if (mode == .real) runFor(ms) else advance(16 * ms);
        still = if (p.next == at) still + 1 else 0;
    }
    if (until) |turn| if (!p.stands()) fail("tape-to {d}: {s}", .{ turn, p.why(turn) orelse "an answer of the tape has no call" });
}

/// The kinds `callInner` handles in a task only (the others off a task: print, storage,
/// assets and the clocks, answered before).
fn taskKind(kind: u32) bool {
    return switch (kind) {
        1, 2, 3, 10, 12, 13, 14, 15, 17, 30...41, 45, 46, 50...56, 78, 79, 180...182, 220...226 => true,
        else => false,
    };
}

fn waitingKind(kind: u32) bool {
    return switch (kind) {
        1, 2, 3, 10, 13, 30...35, 37, 38, 45, 46, 50, 52, 55, 78, 141, 150, 152, 180, 220...225 => true,
        else => false,
    };
}

const transfers_unsupported = "HTTP transfers (Http.open!): not on DVUI yet";

fn callInner(kind: u32, num: u64, a: *Args) Answer {
    if (kind == 0) return answer(0, 0, "", "");
    // Embedded assets (`Desktop.add_assets!`): any mode, on or off a task (init!).
    if (kind == 48) {
        assets_mod.put(a.text(), a.body());
        return answer(200, 0, "", "");
    }
    // `Ctx.root` (F4): the next `Host.start!` is owned by the root block; any mode.
    if (kind == 65) {
        root_next = true;
        top_next = a.text().len > 0;
        return answer(200, 0, "", "");
    }
    // `Cmd` (say kind 15): the next `Host.start!` is a quiet reply; any mode.
    if (kind == 66) {
        quiet_next = true;
        return answer(200, 0, "", "");
    }
    // EV8: a pointer effect of a handler (`Ctx.release_pointer!`, `Ctx.unlock_pointer!`): any
    // mode, on or off a task; the walk applies it at its next frame.
    if (kind == 85) {
        pointerEffect(num, a.text());
        return answer(200, 0, "", "");
    }
    // WN6: `Ctx.scroll_to!` (say kind 3): `text` the selector, `body` "k <key> <align>" or
    // "i <index> <align>"; the walk takes it at its next frame (`cull.zig`). Any mode.
    if (kind == 86) {
        scrollToCall(a.text(), a.body());
        return answer(200, 0, "", "");
    }
    // `Ctx.focus!` and `focus_last!` (say kind 9): `text` the selector, `body` "first" or
    // "last"; the walk (or the engine driver) takes it after the act. Any mode.
    if (kind == 87) {
        focusCall(a.text(), a.body());
        return answer(200, 0, "", "");
    }
    // DV3: a command of the router's port `boink.nav` (`Ctx.port_send!`, say kind 6): the history
    // moves now, its event goes to the app after the act (`nav.zig`, `engine.zig` `deliverNav`). Any mode.
    if (kind == 92) {
        nav.core.command(a.text());
        return answer(200, 0, "", "");
    }
    // `Frame.tell!` (the port `boink.tell`). Any mode.
    if (kind == 93) {
        tellGame(a.text());
        return answer(200, 0, "", "");
    }
    // Core `Http.open!` and its `Transfer` (F10, kinds 105 to 109): DVUI has no HTTP transfers
    // yet (0.0.5), so each answers a network error that says so (any mode, on or off a task).
    if (kind >= 105 and kind <= 109) return answer(3, 0, transfers_unsupported, "");
    // Core `Media` (kinds 160 to 179): DVUI has no microphone, camera or sound (any mode).
    if (kind >= 160 and kind <= 179) return answer(3, 0, "media: not on DVUI", "");
    // `Io.random_bytes!`: no wait, on or off a task, real bytes in the simulation too.
    if (kind == 4) return randomCall(num);
    if (mode == .record) guard.fatal("Host.call! with no scheduler running (a script needs `sim`)");
    // Kind 127, a GPU free: no wait, on or off a task.
    if (kind == 127) {
        gpuFree(num);
        return answer(200, 0, "", "");
    }
    // The posts to `libboink_media` with no answer (147 `close!`, 155, 156): no wait.
    if (kind == 147 or kind == 155 or kind == 156) {
        if (media_mod.loaded()) |m| m.table.tell(m.svc, kind, num, a.body().ptr, a.body().len);
        return answer(200, 0, "", "");
    }
    if (kind == 5) return answer(200, if (mode == .real) wallMs() else vnow / ms, "", "");
    if (kind == 16) return digest(a.text(), a.body());
    // Batch 3C: the monotonic clock, the network probe, environment variables.
    if (kind == 18) return answer(200, if (mode == .real) roc.sched.now() / ms else vnow / ms, "", "");
    if (kind == 19) return answer(200, 0, "", "");
    if (kind == 47) return if (envValue(a.text())) |v| answer(200, 0, v, "") else answer(7, 0, "", "");
    // Storage and picked files (kinds 70 to 77, 80 to 84; core `Ctx.load!`, `Ctx.read_file!`).
    if ((kind >= 70 and kind <= 77) or (kind >= 80 and kind <= 84)) return storeCall(kind, num, a);
    const i = currentInfo() orelse {
        // Off a task: only the kinds that never wait.
        switch (kind) {
            11 => {
                if (mode == .real) printReal(if (num == 2) .stderr else .stdout, a.text()) else note("{s} \"{s}\"", .{ if (num == 2) "eprint" else "print", a.text() });
                return answer(200, 0, "", "");
            },
            // A kind that runs in a task has no business off one; any other kind is unknown,
            // which an answer says (3), as the in-task `else` does (a fatal ended the app).
            else => {
                if (taskKind(kind)) guard.fatal("Host.call!: this kind runs in a task");
                note("kind {d}: unknown off a task", .{kind});
                return answer(3, 0, "unknown host operation", "");
            },
        }
    };
    if (kind != 3 and (kind == 1 or kind == 2 or kind == 10 or kind == 13 or kind == 141)) i.busy_turns = 0;
    switch (kind) {
        2 => {
            a.release();
            const quiet_ = repeatCanceled(i);
            if (!quiet_) note("t{d} sleep {d}", .{ i.serial, num });
            const ok = sched.sleepFor(num * ms);
            if (!ok and !quiet_) note("t{d} sleep: canceled", .{i.serial});
            return waitStatus(ok);
        },
        3 => {
            a.release();
            const turn0 = turn_no;
            const quiet_ = repeatCanceled(i);
            const ok = sched.yieldTurn();
            if (!ok and !quiet_) note("t{d} yield: canceled", .{i.serial});
            busyCheck(i, turn0);
            return waitStatus(ok);
        },
        13 => {
            a.release();
            const seq = sched.beginWait() orelse return waitStatus(false);
            parked.append(gpa, .{ .id = i.id, .seq = seq }) catch oom();
            note("t{d} when: park", .{i.serial});
            const ok = sched.endWait();
            if (!ok) note("t{d} when: canceled", .{i.serial});
            return waitStatus(ok);
        },
        1 => return if (mode == .real) requestReal(i, num, a) else request(i, num, a),
        78 => return lockTake(i, a),
        79 => {
            a.release();
            return answer(if (locks.release(num & ~TAG_MASK)) 200 else 4, 0, "", "");
        },
        10 => {
            a.release();
            if (mode == .real) return readLineReal(i);
            note("t{d} read_line: no stdin in the simulation", .{i.serial});
            return answer(0, 0, "", "");
        },
        11 => {
            if (!i.canceled) {
                if (mode == .real) printReal(if (num == 2) .stderr else .stdout, a.text()) else note("t{d} {s} \"{s}\"", .{ i.serial, if (num == 2) "eprint" else "print", a.text() });
            }
            return answer(200, 0, "", "");
        },
        12 => {
            note("t{d} cancel key {s}", .{ i.serial, a.text() });
            cancelKey(i.anchor, a.text(), null);
            return answer(200, 0, "", "");
        },
        14 => {
            note("t{d} failed: {s}", .{ i.serial, a.text() });
            if (mode == .real) {
                // R12: one line on standard error, in order with the app's own lines.
                const line = std.fmt.allocPrint(gpa, "task failed [{s}]: {s}", .{ i.path, a.text() }) catch oom();
                defer gpa.free(line);
                printReal(.stderr, line);
                applog.line(line);
            }
            return answer(200, 0, "", "");
        },
        15 => {
            if (!i.canceled) requestExit(@truncate(num));
            return answer(200, 0, "", "");
        },
        30...41, 45, 46, 50...56 => return resCall(i, kind, num, a),
        180...182 => return notifyCall(i, kind, a),
        220...226 => return sqliteCall(i, kind, num, a),
        17 => {
            if (i.canceled) return answer(200, 0, "", "");
            // `num` 1 (`first!`): a live task that holds the key keeps it; this one gets 7.
            if (num & 1 != 0) {
                if (findKey(i.anchor, a.text())) |n| {
                    const id = keys.items[n].id;
                    if (infoById(id)) |o| if (o != i and !o.canceled) {
                        note("t{d} key {s} held", .{ i.serial, a.text() });
                        return answer(7, 0, "", "");
                    };
                }
            }
            note("t{d} take key {s}", .{ i.serial, a.text() });
            enterKey(i, a.text());
            return answer(200, 0, "", "");
        },
        64 => {
            // `Fut.cancel!`: the child `num` and its descendants (R6).
            if (infoById(num)) |c| {
                note("t{d} cancel t{d}", .{ i.serial, c.serial });
                cancelTask(c, "fut");
            }
            return answer(200, 0, "", "");
        },
        // `core.Worker` (hostlib/jobs).
        140 => {
            if (i.canceled) {
                a.release();
                return answer(2, 0, "", "");
            }
            const id = jobs.submit(i.id, a.text(), a.body());
            a.release();
            return answer(200, id, "", "");
        },
        141 => {
            a.release();
            return workerWait(i, num);
        },
        142 => {
            a.release();
            jobs.cancel(num);
            return answer(200, 0, "", "");
        },
        // `core.Worker` services (hostlib/jobs).
        150 => {
            if (i.canceled) {
                a.release();
                return answer(2, 0, "", "");
            }
            if (!jobs.servicesOn()) {
                a.release();
                return answer(11, 0, "no services in main", "");
            }
            const id = jobs.open(i.id, a.text(), a.body());
            a.release();
            return workerWait(i, id);
        },
        151 => {
            a.release();
            if (!gpuMutant("dvui-service-close-kept")) jobs.close(num);
            return answer(200, 0, "", "");
        },
        152 => {
            const id = if (i.canceled) null else jobs.askPort(i.id, num, a.body());
            a.release();
            if (id) |x| return workerWait(i, x);
            return answer(if (i.canceled) 2 else 12, 0, "", "");
        },
        // The GPU kinds of stage 1, render (132 to 135), a command list (136) and the limits
        // (137) (hostlib/gpu, `gpuCall`); the others are not on DVUI (status 3).
        120...126, 128...135 => return gpuCall(i, kind, num, a),
        136, 137 => return if (gpuMutant("dvui-frame-no-submit")) answer(3, 0, "not on dvui", "") else gpuCall(i, kind, num, a),
        // 138 `Gpu.wait!` of a list that `Gpu.send!` (136 with `num` 1 to 4) sent.
        138 => return if (gpuMutant("dvui-gpu-no-wait")) answer(3, 0, "not on dvui", "") else gpuCall(i, kind, num, a),
        // core `Facts`: what this host can do. A fact that is 0 is left out.
        158 => {
            a.release();
            var buf: [256]u8 = undefined;
            const cores = std.Thread.getCpuCount() catch 0;
            // Only a window has a pointer to lock (`oshooks_sdl.zig`) and gamepads.
            const window = if (with_window) "\npointer-lock 1\npads 1\nrumble 1" else "";
            const files = if (media_mod.available()) "\nassets 1\naudio 1\nsaves 1" else "";
            const glyphs = if (media_mod.available() and text_mod.available()) "\ntext-glyphs 1\ntext-shaping 1" else "";
            return answer(200, 0, std.fmt.bufPrint(&buf, "cores {d}{s}{s}{s}", .{ cores, window, files, glyphs }) catch unreachable, "");
        },
        143...146, 153, 154, 159 => return mediaCall(i, kind, num, a),
        149 => return textCall(i, num, a),
        157 => {
            a.release();
            return answer(200, 0, controls.labels(), "");
        },
        139, 148 => return answer(3, 0, "not on dvui", ""),
        // Core `Print`.
        186, 187 => return answer(3, 0, "print: not on DVUI", ""),
        else => {
            // A kind with no service here answers 3 (`NotHere`), never 0.
            note("t{d} kind {d}: unknown", .{ i.serial, kind });
            return answer(3, 0, "not on dvui", "");
        },
    }
}

// ---------------------------------------------------------------- core.Worker (kinds 140 to 142)

/// Completions of the job threads: `drain` delivers the jobs' answers.
const JOB_TASK: u64 = std.math.maxInt(u64) - 16;

/// The completion queue that a job thread wakes: null after the real host stopped its jobs.
var job_wake: struct { lock: completion.Lock = .{}, queue: ?*completion.Queue = null } = .{};

fn jobWake() void {
    job_wake.lock.lock();
    defer job_wake.lock.unlock();
    if (job_wake.queue) |q| q.postOrStatus(.{ .task = JOB_TASK, .seq = 0 }, completion.status.ready, 0, "", "");
}

fn jobClock() u64 {
    return @intCast(clockNs());
}

fn jobNotify(w: jobs.Waiter) void {
    sched.wakeIf(w.task, w.seq);
}

fn initJobs(wake: ?*const fn () void) void {
    jobs.init(.{ .gpa = gpa, .run = &workerRun, .drop = &JobGlue.drop, .wake = wake, .clock = &jobClock, .notify = &jobNotify, .fatal = &guard.fatal });
}

fn stopJobs() void {
    jobs.deinit();
    job_wake.lock.lock();
    defer job_wake.lock.unlock();
    job_wake.queue = null;
}

/// The job and service glue of hostlib/jobs over this platform's `abi`.
const JobGlue = jobs.RocHooks(abi, &roc.host);

/// `run` of the job pool: the app's `roc_job` on a job thread, on its fiber. The message is
/// consumed by Roc; the answer list moves to the main thread with no copy (perf-010 P13).
fn workerRun(msg: []const u8) jobs.Ran {
    const arg = Bytes.fromSlice(msg, &roc.host);
    jobs.roc(true);
    const r = abi.roc_job(arg);
    jobs.roc(false);
    return JobGlue.ran(r);
}

/// The hosted `roc_services`: the app lists services. Nothing else refers to the hooks, so an
/// app with none links without them (hostlib/jobs `RocHooks`: `roc_service`, `roc_fork_join`,
/// `roc_kernel`).
pub fn servicesOn() void {
    // The spec hosts count the Roc allocations of each service step (perf-010 T4).
    if (spec_host) jobs.roc_counts = &rocCounts;
    jobs.enableServices(JobGlue.hooks(&serviceEvent));
}

/// The answers of posts and the reports of ports, for the next turn of the frame loop (dropped
/// with no `game`: nothing reads them).
fn serviceEvent(e: jobs.Event) void {
    if (game_spec == null or !game_spec.?.present) return;
    switch (e) {
        .mail => |m| if (!gpuMutant("dvui-service-mail-dropped")) {
            if (spec_host) copies.add(.raw_copied, m.data.len);
            commands.putReadback(&game.mail, roc_block, m.port, m.stamp, m.frame, m.status, m.data) catch oom();
        },
        .lost => |l| if (!gpuMutant("dvui-service-no-report")) commands.putReport(&game.events, roc_block, commands.service_lost, l.port, l.text) catch oom(),
        .behind => |b| commands.putBehind(&game.events, roc_block, b.port, b.depth) catch oom(),
    }
}

/// `Frame.tell!` of core: a text of the page is mail of the next turn, and wakes an idle loop.
fn tellGame(text: []const u8) void {
    if (game_spec == null or !game_spec.?.present or gpuMutant("dvui-tell-dropped")) return;
    commands.putReadback(&game.mail, roc_block, page_port, 0, game.frame, 200, text) catch oom();
    game.idle_epoch = null;
}
const page_port = 0x8000_0003;

/// Kind 141: park until job `id` has an answer; a canceled wait cancels the job.
fn workerWait(i: *Info, id: u64) Answer {
    while (true) {
        if (jobs.answerOf(id)) |x| {
            var r = answer(x.status, x.num, x.text, if (x.hold == null) x.body else "");
            // The job's own list, with a reference of the task's: no copy (perf-010 P13).
            if (x.hold) |h| r.body = JobGlue.take(h);
            jobs.release(id);
            return r;
        }
        const seq = sched.beginWait() orelse {
            jobs.cancel(id);
            return waitStatus(false);
        };
        jobs.setWaiter(id, .{ .task = i.id, .seq = seq });
        if (!sched.endWait()) {
            jobs.cancel(id);
            return waitStatus(false);
        }
    }
}

/// `await-work`: deliver job and GPU answers and run the tasks until no job and no GPU
/// request is in flight. A wait for another size of a surface (129) has no end of its own, so
/// it does not count.
pub fn awaitWork() void {
    awaitAnswers(20_000);
}

/// `gpu_ms`: how long one answer of the GPU may take.
fn awaitAnswers(gpu_ms: u32) void {
    // Mail of the host's own (a post with no services) has no job in flight.
    gameArrival();
    if (mode == .sim) gpuFlush(gpu_ms);
    var turns: usize = 0;
    while (turns < MAX_TURNS) : (turns += 1) {
        if (mediaInFlight()) {
            if (!mediaWaitReply(20_000)) return fail("await-work: no answer of libboink_media in 20 s", .{});
            mediaDeliver();
            if (mode == .real) realSettle() else settle();
            continue;
        }
        if (gpuAnswerDue()) {
            // GPU answers first; a job in flight is polled between them.
            const r = gpuWaitReply(if (jobs.inFlight()) 10 else gpu_ms);
            if (r == 1) {
                gpuDeliver();
                if (mode == .real) realSettle() else settle();
                continue;
            }
            if (!jobs.inFlight()) return fail("await-work: no GPU answer in {d} s", .{gpu_ms / 1000});
        }
        switch (jobs.waitReply(if (gpuAnswerDue()) 10 else 20_000)) {
            0 => if (!gpuAnswerDue()) {
                if (mode != .sim or !gpu_unflushed) return;
                gpuFlush(gpu_ms);
            },
            1 => {
                jobs.deliver();
                gameArrival();
                if (mode == .real) realSettle() else settle();
            },
            else => if (!gpuAnswerDue()) return fail("await-work: no job answered in 20 s", .{}),
        }
    }
    fail("await-work: more than {d} answers", .{MAX_TURNS});
}

// ---------------------------------------------------------------- GPU kinds (120 to 131)
//
// The shared GPU service of hostlib/gpu (docs/design/gpu-worker-design.md 6.8), as on macOS:
// `libboink_gpu` (gpu.zig behind the table of hostlib/gpu/api.zig) is loaded at the first GPU
// kind from beside the program (`$BOINK_GPU_LIB` first), and it loads wgpu-native. An app
// without the library answers status 3. A waiting kind submits the request with the task as
// its scope and waits as 141 does; the GPU thread wakes the host (`gpuWake`: the completion
// queue in real mode, `await-work` in the simulation) and `gpuDeliver` wakes the tasks.
//
// Display (6.11): a `canvas` with a `gpu` name is a surface with no native window; its widget
// gives the size in device pixels (`gpuSurface`). Which host shows it:
//
// | Host | Display |
// | --- | --- |
// | `window-gpu` (DVUI through wgpu) | the canvas draws the surface's texture in DVUI's pass; `frame!` answers after P presented it (`gpuHanded`, `gpuPresented`) |
// | `window` (SDL_Renderer) | no GPU: every kind answers status 3 |
// | headless and spec hosts | `libboink_gpu`; after each `frame!` the picture is read back (`screen`) for `expect picture` |

const gpu_api = @import("gpu_api");
const media_mod = @import("media.zig");
const text_mod = @import("text.zig");
const tape = @import("tape.zig");
const spec_uploads = @import("spec_uploads.zig");
const media_api = @import("media_api");
const dl = @import("dl.zig");

/// The completion that the GPU thread posts in real mode: `drain` delivers the GPU answers.
const GPU_TASK: u64 = std.math.maxInt(u64) - 17;

/// `held`: a `frame!` that G answered and that waits for P; `barrier`: the records that P must be
/// done with (null: no frame since).
const GpuWait = struct { ticket: u64, task: TaskId, seq: u32 = 0, kind: u32, num: u64 = 0, name: []u8 = &.{}, answer: ?gpu_api.Answer = null, dropped: bool = false, held: bool = false, barrier: ?u64 = null };
/// A frame list went to G in the GPU host: the canvases changed, the window draws.
var gpu_redraw = false;
var gpu_waits: std.ArrayList(GpuWait) = .empty;
/// The service (null: not started) and its table (null: not loaded yet).
var gpu_svc: ?*anyopaque = null;
var gpu_table: ?*const gpu_api.Api = null;
/// Set when a load failed: the text of status 3.
var gpu_missing: bool = false;
/// Answers that the GPU thread posted since the last delivery (the futex of `gpuWaitReply`).
var gpu_ready = std.atomic.Value(u32).init(0);

/// A surface's name for its handle (from the answers of 128 and 129).
const GpuName = struct { id: u64, name: []u8, target: bool = false };
var gpu_names: std.ArrayList(GpuName) = .empty;
/// A read-back in flight: its ticket and the surface's name.
const GpuShot = struct { ticket: u64, name: []u8 };
var gpu_shots: std.ArrayList(GpuShot) = .empty;

/// The picture of a surface for its canvas: RGBA rows, `serial` new at each read-back.
pub const GpuPicture = struct { w: u32, h: u32, rgba: []u8, serial: u64 };
var gpu_pictures: std.StringHashMapUnmanaged(GpuPicture) = .empty;
var gpu_picture_serial: u64 = 0;

/// The surfaces that the walk gave a size: the name and the size in device pixels.
const GpuKnown = struct { name: []u8, w: u32, h: u32, seen: bool = true };
var gpu_known: std.ArrayList(GpuKnown) = .empty;

const gpu_lib_name = switch (builtin.os.tag) {
    .windows => "boink_gpu.dll",
    .macos => "libboink_gpu.dylib",
    else => "libboink_gpu.so",
};

/// The text of status 3: the library is not beside the program, or the window host has no GPU. It is
/// the same on every OS (the specs check it): no file name.
const gpu_not_in_app = if (gpu_none) "core GpuDevice: this program has no GPU host (boink build gives it to an app that uses GpuDevice)" else "core GpuDevice: the boink_gpu library is not in this app";

/// `libboink_gpu` from `$BOINK_GPU_LIB`, else beside the program (on macOS also in the bundle's
/// Frameworks).
fn gpuOpen() ?*anyopaque {
    if (std.c.getenv("BOINK_GPU_LIB")) |p| return dl.open(p);
    var exe: [4096]u8 = undefined;
    const self = os.selfExe(&exe) orelse return null;
    const dir = std.fs.path.dirname(self) orelse return null;
    var buf: [4200]u8 = undefined;
    const sep = if (builtin.os.tag == .windows) "\\" else "/";
    for ([_][]const u8{ "", "../Frameworks/" }) |sub| {
        if (sub.len > 0 and builtin.os.tag != .macos) continue;
        const p = std.fmt.bufPrintSentinel(&buf, "{s}{s}{s}{s}", .{ dir, sep, sub, gpu_lib_name }, 0) catch return null;
        if (dl.open(p.ptr)) |h| return h;
    }
    return null;
}

const with_window = @hasDecl(@import("root"), "has_window") and @import("root").has_window;

/// The DVUI GPU host (`main_dvui_gpu.zig`): gpu.zig is in the program, P draws the windows.
const gpu_inproc = @hasDecl(@import("root"), "gpu_host");

/// The plain window host (`window`): no GPU code, no `libboink_gpu`.
const gpu_none = !gpu_inproc and with_window;
/// The hosts that read pictures back for display (headless, spec): never the window hosts.
const gpu_screen = !gpu_inproc and !gpu_none;

fn gpuTable() ?*const gpu_api.Api {
    if (comptime gpu_none) return null;
    if (comptime gpu_inproc) {
        gpu_table = @import("root").gpu_host.table();
        return gpu_table;
    }
    if (gpu_table) |t| return t;
    if (gpu_missing) return null;
    const t: ?*const gpu_api.Api = blk: {
        const h = gpuOpen() orelse break :blk null;
        const p = dl.sym(h, "boink_gpu_api") orelse break :blk null;
        const t: *const gpu_api.Api = @ptrCast(@alignCast(p));
        break :blk if (t.version == gpu_api.version) t else null;
    };
    if (t == null) gpu_missing = true;
    gpu_table = t;
    return t;
}

/// The GPU host starts the GPU thread before its window (gpu_backend.zig `startGpu`).
pub fn gpuBoot() ?*anyopaque {
    return gpuService();
}

fn gpuService() ?*anyopaque {
    if (comptime gpu_none) return null;
    if (gpu_svc) |g| return g;
    const t = gpuTable() orelse return null;
    // The GPU host starts it before `enableReal`.
    if (comptime gpu_inproc and os.xdg) if (mode != .sim) keepPipelines() catch {};
    gpu_svc = t.start(&gpuWake, null, "dvui", 4);
    // The surfaces laid out before the service started.
    if (gpu_svc) |g| for (gpu_known.items) |k| t.surface(g, k.name.ptr, k.name.len, null, k.w, k.h, 0);
    if (media_mod.loaded()) |m| if (mediaGpu()) |service| m.table.gpu(m.svc, &service);
    return gpu_svc;
}

var pipelines_dir: [4096]u8 = undefined;

/// The pipelines of the app in `$XDG_CACHE_HOME/<app>` (or `~/.cache/<app>`), for this build of the program.
fn keepPipelines() !void {
    const dir = try userDir(&pipelines_dir, &envValue, "XDG_CACHE_HOME", ".cache");
    var st: os.Stat = undefined;
    if (sys.errno(os.statAt(sys.AT.FDCWD, "/proc/self/exe", true, &st)) != .SUCCESS) return error.NoProgram;
    @import("root").gpu_host.keepPipelines(dir, st.size ^ @as(u64, @truncate(@as(u128, @bitCast(st.mtime_ns)))));
}

/// The GPU thread: an answer is ready.
fn gpuWake(_: ?*anyopaque, ticket: u64) callconv(.c) void {
    if (mediaTookGpu(ticket)) return;
    _ = gpu_ready.fetchAdd(1, .release);
    os.futexWake(&gpu_ready.raw, true);
    job_wake.lock.lock();
    defer job_wake.lock.unlock();
    if (job_wake.queue) |q| q.postOrStatus(.{ .task = GPU_TASK, .seq = 0 }, completion.status.ready, 0, "", "");
}

fn gpuFind(ticket: u64) ?usize {
    for (gpu_waits.items, 0..) |w, n| if (w.ticket == ticket) return n;
    return null;
}

/// A waiting GPU kind of task `i`.
fn gpuCall(i: *Info, kind: u32, num: u64, a: *Args) Answer {
    if (i.canceled) {
        a.release();
        return answer(2, 0, "", "");
    }
    if (comptime gpu_none) {
        a.release();
        return answer(3, 0, gpu_not_in_app, "");
    }
    const t = gpuTable() orelse {
        a.release();
        return answer(3, 0, gpu_not_in_app, "");
    };
    const g = gpuService() orelse {
        a.release();
        return answer(8, 0, "the GPU thread did not start", "");
    };
    const text = a.text();
    const body = a.body();
    const ticket = t.submit(g, kind, num, text.ptr, text.len, body.ptr, body.len, i.id);
    // Kind 133: "NAME\tMARK".
    const name: []u8 = if ((kind == 128 or kind == 133) and ticket != 0) gpa.dupe(u8, text[0 .. std.mem.indexOfScalar(u8, text, '\t') orelse text.len]) catch oom() else &.{};
    a.release();
    if (ticket == 0) return answer(8, 0, "out of memory", "");
    gpu_waits.append(gpa, .{ .ticket = ticket, .task = i.id, .kind = kind, .num = num, .name = name }) catch oom();
    if (kind == 129) gpu_unflushed = true;
    note("t{d} gpu {d}: asked", .{ i.serial, kind });
    while (true) {
        const n = gpuFind(ticket).?;
        if (!gpu_waits.items[n].held) if (gpu_waits.items[n].answer) |ans| {
            var x = ans;
            defer t.drop(g, &x);
            const w = gpu_waits.swapRemove(n);
            defer gpa.free(w.name);
            note("t{d} gpu {d}: {d}", .{ i.serial, kind, x.status });
            const xt = if (x.text) |p| p[0..x.text_len] else "";
            const xb = if (x.body) |p| p[0..x.body_len] else "";
            if (x.status == 200) gpuAnswered(kind, num, w.name, x.num);
            return answer(x.status, x.num, xt, xb);
        };
        const seq = sched.beginWait() orelse return gpuDrop(t, g, n);
        gpu_waits.items[n].seq = seq;
        if (!sched.endWait()) return gpuDrop(t, g, gpuFind(ticket).?);
    }
}

/// After a 200: 128 and 133 name their surface, 130 asks for the picture of its surface, and 136
/// and 138 (the wait of a sent list) for those of the `Target` surfaces (the passes draw with no
/// `frame!`).
fn gpuAnswered(kind: u32, num: u64, name: []const u8, id: u64) void {
    if (kind == 128 or kind == 133) {
        for (gpu_names.items) |nm| if (nm.id == id) return;
        gpu_names.append(gpa, .{ .id = id, .name = gpa.dupe(u8, name) catch oom(), .target = kind == 133 }) catch oom();
        return;
    }
    // The GPU host: the canvas shows the surface at its next frame.
    if (comptime gpu_inproc) if (kind == 136 or kind == 138) {
        gpu_redraw = true;
    };
    if (!gpu_screen) return;
    if (kind == 130 and !gpuMutant("dvui-gpu-unread")) {
        for (gpu_names.items) |nm| if (nm.id == num) return gpuShoot(nm.name);
    } else if ((kind == 136 or kind == 138) and !gpuMutant("dvui-gpu-target-unread")) {
        for (gpu_names.items) |nm| if (nm.target) gpuShoot(nm.name);
    }
}

fn gpuShoot(name: []const u8) void {
    const ticket = gpu_table.?.screen(gpu_svc.?, name.ptr, name.len);
    if (ticket != 0) gpu_shots.append(gpa, .{ .ticket = ticket, .name = gpa.dupe(u8, name) catch oom() }) catch oom();
}

/// A canceled wait: the request is canceled, its answer dropped when it comes.
fn gpuDrop(t: *const gpu_api.Api, g: *anyopaque, n: usize) Answer {
    const w = &gpu_waits.items[n];
    if (w.answer) |*x| {
        // The answer came before the cancel: it goes now.
        t.drop(g, x);
        gpa.free(w.name);
        _ = gpu_waits.swapRemove(n);
        return answer(2, 0, "", "");
    }
    w.dropped = true;
    t.cancel(g, w.ticket);
    return answer(2, 0, "", "");
}

/// A test-only host mutant of the spec host (`BOINK_SPEC_MUTANT`, scripts/spec-driver.sh):
/// `dvui-gpu-unread` reads no picture after `frame!`, `dvui-gpu-scope-kept` keeps the `Task`
/// resources of an ended task, `dvui-gpu-free-ignored` frees nothing at kind 127,
/// `dvui-gpu-no-wait` refuses kind 138 (`Gpu.wait!`), and
/// `dvui-frame-*` break one rule of the frame loop.
fn gpuMutant(name: []const u8) bool {
    if (!spec_host) return false;
    return std.mem.eql(u8, std.mem.span(std.c.getenv("BOINK_SPEC_MUTANT") orelse ""), name);
}

/// Take the answers that are ready: wake their tasks, keep the pictures.
fn gpuDeliver() void {
    if (comptime gpu_none) return;
    const g = gpu_svc orelse return;
    const t = gpu_table.?;
    gpu_ready.store(0, .release);
    var n: usize = 0;
    while (n < gpu_waits.items.len) {
        const w = &gpu_waits.items[n];
        var x: gpu_api.Answer = .{};
        if (w.answer == null and t.take(g, w.ticket, &x) != 0) {
            if (w.dropped) {
                t.drop(g, &x);
                gpa.free(w.name);
                _ = gpu_waits.swapRemove(n);
                continue;
            }
            w.answer = x;
            // The GPU host: a `frame!` waits for the present that shows it.
            if (gpu_inproc and w.kind == 130 and x.status == 200) w.held = true else sched.wakeIf(w.task, w.seq);
        }
        n += 1;
    }
    gameTake(t, g);
    n = 0;
    while (gpu_screen and n < gpu_shots.items.len) {
        const s = gpu_shots.items[n];
        var x: gpu_api.Answer = .{};
        if (t.take(g, s.ticket, &x) == 0) {
            n += 1;
            continue;
        }
        _ = gpu_shots.swapRemove(n);
        defer gpa.free(s.name);
        defer t.drop(g, &x);
        if (x.status != 200) {
            // The read failed: an older picture is not the answer, so the step that asks for it fails.
            if (x.status == 8 or x.status == 11) {
                std.debug.print("[host] gpu: no picture of {s}: {s}\n", .{ s.name, if (x.text) |p| p[0..x.text_len] else "no memory" });
                if (gpu_pictures.fetchRemove(s.name)) |old| {
                    gpa.free(old.key);
                    gpa.free(old.value.rgba);
                }
            }
            continue;
        }
        const bgra = if (x.body) |p| p[0..x.body_len] else continue;
        gpuKeepPicture(s.name, @intCast(x.num >> 32), @truncate(x.num), bgra);
    }
    gameArrival();
}

// The GPU host only (the window loop calls these): a `frame!` answers after P presented a record
// handed after G's answer. P samples the surface as it encodes, so that record shows the frame.

/// A `frame!` or a frame list waits for a frame of the window.
pub fn gpuFrameWanted() bool {
    if (gpu_redraw) return true;
    for (gpu_waits.items) |w| if (w.held and w.barrier == null) return true;
    return false;
}

/// A frame was drawn: `barrier` records were handed to P so far.
pub fn gpuHanded(barrier: u64) void {
    gpu_redraw = false;
    for (gpu_waits.items) |*w| if (w.held and w.barrier == null) {
        w.barrier = barrier;
    };
}

/// A `frame!` is held until P is done with a record.
pub fn gpuHeld() bool {
    for (gpu_waits.items) |w| if (w.held) return true;
    return false;
}

/// A held `frame!` whose record P is done with.
pub fn gpuPresentable(done: u64) bool {
    for (gpu_waits.items) |w| if (w.held) if (w.barrier) |b| if (done >= b) return true;
    return false;
}

/// P is done with `done` records: the `frame!` calls shown by them answer. `log`: a check line.
pub fn gpuPresented(done: u64, log: bool) void {
    for (gpu_waits.items) |*w| if (w.held) if (w.barrier) |b| if (done >= b) {
        if (log) std.debug.print("[host] gpu: frame! {d} answered after record {d} (presented {d})\n", .{ w.num, b, done });
        w.held = false;
        sched.wakeIf(w.task, w.seq);
    };
}

/// The window does not show: nothing is presented, a `frame!` answers at once.
pub fn gpuUnshown() void {
    for (gpu_waits.items) |*w| if (w.held) {
        w.held = false;
        sched.wakeIf(w.task, w.seq);
    };
}

/// The handle of the surface `name`, once a `surface!` has answered it.
pub fn gpuHandle(name: []const u8) ?u64 {
    var i = gpu_names.items.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, gpu_names.items[i].name, name)) return gpu_names.items[i].id;
    }
    return null;
}

/// The picture of `name` as RGBA (the screen is BGRA).
fn gpuKeepPicture(name: []const u8, w: u32, h: u32, bgra: []const u8) void {
    if (bgra.len != @as(usize, w) * h * 4) return;
    const rgba = gpa.alloc(u8, bgra.len) catch oom();
    var k: usize = 0;
    while (k < bgra.len) : (k += 4) {
        rgba[k] = bgra[k + 2];
        rgba[k + 1] = bgra[k + 1];
        rgba[k + 2] = bgra[k];
        rgba[k + 3] = bgra[k + 3];
    }
    gpu_picture_serial += 1;
    const gop = gpu_pictures.getOrPut(gpa, name) catch oom();
    if (gop.found_existing) gpa.free(gop.value_ptr.rgba) else gop.key_ptr.* = gpa.dupe(u8, name) catch oom();
    gop.value_ptr.* = .{ .w = w, .h = h, .rgba = rgba, .serial = gpu_picture_serial };
}

/// The last picture of the surface `name` (its canvas draws it), or null.
pub fn gpuPicture(name: []const u8) ?GpuPicture {
    return gpu_pictures.get(name);
}

/// A task ended: its `Task` resources go (design 6.3).
fn gpuEndScope(id: TaskId) void {
    if (comptime gpu_none) return;
    const g = gpu_svc orelse return;
    if (gpuMutant("dvui-gpu-scope-kept")) return;
    gpu_table.?.end_scope(g, id);
}

fn gpuFree(handle: u64) void {
    if (comptime gpu_none) return;
    const g = gpu_svc orelse return;
    if (gpuMutant("dvui-gpu-free-ignored")) return;
    gpu_table.?.free(g, handle);
}

fn gpuStop() void {
    mediaStop();
    gameStop();
    if (!gpu_none) if (gpu_svc) |g| {
        const t = gpu_table.?;
        for (gpu_waits.items) |*w| if (w.answer) |*x| t.drop(g, x);
        // P draws with G's device: it stops first.
        if (comptime gpu_inproc) @import("root").gpu_host.stopPresent();
        t.stop(g);
        // The service released every list it held (`stop` drops its queue).
        if (comptime gpu_inproc) {
            held_lists.drain();
            std.debug.assert(held_lists.count() == 0);
        }
    };
    gpu_svc = null;
    for (gpu_waits.items) |w| gpa.free(w.name);
    gpu_waits.clearAndFree(gpa);
    for (gpu_names.items) |nm| gpa.free(nm.name);
    gpu_names.clearAndFree(gpa);
    for (gpu_shots.items) |s| gpa.free(s.name);
    gpu_shots.clearAndFree(gpa);
    var it = gpu_pictures.iterator();
    while (it.next()) |e| {
        gpa.free(e.key_ptr.*);
        gpa.free(e.value_ptr.rgba);
    }
    gpu_pictures.clearAndFree(gpa);
    for (gpu_known.items) |k| gpa.free(k.name);
    gpu_known.clearAndFree(gpa);
}

/// A GPU request or a read-back has no answer yet.
fn gpuInFlight() bool {
    return gpu_waits.items.len > 0 or gpu_shots.items.len > 0 or game.reads_out > 0;
}

/// `gpuInFlight` but for the waits for another size of a surface.
fn gpuAnswerDue() bool {
    for (gpu_waits.items) |w| if (w.kind != 129 or w.answer != null) return true;
    return gpu_shots.items.len > 0 or game.reads_out > 0;
}

/// A frame list, a wait for a size or a new size went to the GPU thread since the last
/// `gpuFlush`.
var gpu_unflushed = false;

/// A list with no read gives no answer, and its reports come when the thread ran it: a request
/// after it (137) answers then (the thread takes them in order).
fn gpuFlush(gpu_ms: u32) void {
    if (!gpu_unflushed) return;
    gpu_unflushed = false;
    const t = gpu_table orelse return;
    const g = gpu_svc orelse return;
    const ticket = t.submit(g, 137, 0, "", 0, "", 0, 0);
    if (ticket == 0) return;
    var x: gpu_api.Answer = .{};
    const end = os.monoNs() + @as(u64, gpu_ms) * std.time.ns_per_ms;
    while (t.take(g, ticket, &x) == 0) {
        if (os.monoNs() >= end) return fail("await-work: no GPU answer in {d} s", .{gpu_ms / 1000});
        _ = gpuWaitReply(10);
    }
    t.drop(g, &x);
    gpuDeliver();
    settle();
}

/// `await-work`: 1 a GPU answer is ready, 2 none came in `ms`.
fn gpuWaitReply(wait_ms: u64) u32 {
    const end = os.monoNs() + wait_ms * std.time.ns_per_ms;
    while (true) {
        const v = gpu_ready.load(.acquire);
        if (v > 0) return 1;
        const now = os.monoNs();
        if (now >= end) return 2;
        os.futexWait(&gpu_ready.raw, 0, end - now);
    }
}

/// The surface `name` is laid out at `w` x `h` device pixels (`what` 0, or 1 a new size), or it
/// went (2). The walk calls it for a canvas with a `gpu` name; the spec host by `gpu-surface`.
pub fn gpuSurface(name: []const u8, w: u32, h: u32, what: u32) void {
    // `name` can be this one (`gpuFrameEnd`), so it stays until the end.
    var known: ?[]const u8 = null;
    defer if (known) |k| gpa.free(k);
    if (what == 2) {
        for (gpu_known.items, 0..) |k, n| if (std.mem.eql(u8, k.name, name)) {
            known = k.name;
            _ = gpu_known.swapRemove(n);
            break;
        };
        if (gpu_pictures.fetchRemove(name)) |kv| {
            gpa.free(kv.key);
            gpa.free(kv.value.rgba);
        }
    } else {
        var found = false;
        for (gpu_known.items) |*k| if (std.mem.eql(u8, k.name, name)) {
            k.* = .{ .name = k.name, .w = w, .h = h };
            found = true;
        };
        if (!found) gpu_known.append(gpa, .{ .name = gpa.dupe(u8, name) catch oom(), .w = w, .h = h }) catch oom();
        // An idle loop drew its last frame in the old size.
        if (gameSurface()) |mine| if (std.mem.eql(u8, mine, name) and !gpuMutant("dvui-frame-size-ignored")) {
            game.idle_epoch = null;
        };
    }
    // No service yet: `gpuService` sends the known surfaces when it starts.
    if (comptime gpu_none) return;
    const g = gpu_svc orelse return;
    gpu_table.?.surface(g, name.ptr, name.len, null, w, h, what);
    gpu_unflushed = true;
}

/// After a walk: a known surface with no live canvas of its name in `t` goes.
pub fn gpuFrameEnd(t: *tree_mod.Tree) void {
    var n: usize = gpu_known.items.len;
    while (n > 0) {
        n -= 1;
        const name = gpu_known.items[n].name;
        const here = for (t.nodes.items) |*nd| {
            if (nd.live and nd.kind == .canvas and std.mem.eql(u8, nd.style.gpu, name)) break true;
        } else false;
        if (!here) gpuSurface(name, 0, 0, 2);
    }
}

/// The size that the walk last gave the surface `name`, or null.
pub fn gpuKnownSize(name: []const u8) ?[2]u32 {
    for (gpu_known.items) |k| if (std.mem.eql(u8, k.name, name)) return .{ k.w, k.h };
    return null;
}

// ---------------------------------------------------------------- `libboink_media` (media.zig)

// Files, pictures, uploads, sounds and saves (kinds 143 to 147, 153 to 156, 159) and the text of
// kind 149. The library and the text thread answer on threads of their own: `mediaWake` posts a
// completion (real mode) and wakes `await-work` (the simulation), `mediaDeliver` takes the answers.

const MEDIA_TASK: u64 = std.math.maxInt(u64) - 18;
/// The bit of a connection of a scope (`sched.addConn`) that watches changed files (kind 146).
const TAG_MEDIA: u64 = 1 << 58;

/// A task that waits: for a ticket of the library, or of the text thread (`text`).
const MediaWait = struct { ticket: u64, text: bool = false, watch: bool = false, task: TaskId, seq: u32 = 0, done: bool = false, answer: media_mod.Answer = .{}, sheet: ?text_mod.Done = null };
var media_waits: std.ArrayList(MediaWait) = .empty;
var media_ready = std.atomic.Value(u32).init(0);
/// The GPU thread and `mediaStop`. No lock that `submit_owned` takes.
var media_gpu_lock: completion.Lock = .{};

fn mediaWake(_: ?*anyopaque, _: u64) callconv(.c) void {
    _ = media_ready.fetchAdd(1, .release);
    os.futexWake(&media_ready.raw, true);
    job_wake.lock.lock();
    defer job_wake.lock.unlock();
    if (job_wake.queue) |q| q.postOrStatus(.{ .task = MEDIA_TASK, .seq = 0 }, completion.status.ready, 0, "", "");
}

/// The spec host: a part of an upload waits for `spec_uploads.pump`.
fn mediaPartQueued() void {
    mediaWake(null, 0);
}

/// The GPU service for uploads, or null with none.
fn mediaGpu() ?media_api.Gpu {
    if (comptime gpu_none) return null;
    const t = gpu_table orelse return null;
    const g = gpu_svc orelse return null;
    const service: media_api.Gpu = .{ .ctx = g, .submit_owned = @ptrCast(t.submit_owned), .take = @ptrCast(t.take), .drop = @ptrCast(t.drop) };
    return if (spec_host) spec_uploads.wrap(service, &mediaPartQueued) else service;
}

/// The GPU thread: true when the ticket was a part of an upload of the library.
fn mediaTookGpu(ticket: u64) bool {
    media_gpu_lock.lock();
    defer media_gpu_lock.unlock();
    const m = media_mod.loaded() orelse return false;
    return m.table.gpu_answer(m.svc, if (spec_host) spec_uploads.mine(ticket) else ticket) == 1;
}

fn mediaStart() ?media_mod.Media {
    var buf: [4096]u8 = undefined;
    var saves: [4200]u8 = undefined;
    const dir = userDataDir(&buf, &processEnv) catch null;
    return media_mod.get(.{
        .wake = &mediaWake,
        .saves = if (dir) |d| std.fmt.bufPrint(&saves, "{s}" ++ os.sep ++ "saves", .{d}) catch null else null,
        .spec = spec_host,
        .gpu = mediaGpu(),
    });
}

fn mediaStop() void {
    media_gpu_lock.lock();
    defer media_gpu_lock.unlock();
    media_mod.stop();
    for (media_waits.items) |*w| if (w.sheet) |*d| d.deinit();
    media_waits.clearAndFree(gpa);
}

fn mediaFind(ticket: u64, text: bool) usize {
    for (media_waits.items, 0..) |w, n| if (w.ticket == ticket and w.text == text) return n;
    guard.fatal("tasks: a wait of libboink_media went missing");
}

/// A request that an answer is still due for. A watch of changed files has no end of its own.
fn mediaInFlight() bool {
    if (media_held or (spec_host and spec_uploads.stalled())) return false;
    for (media_waits.items) |w| if (!w.done and !w.watch) return true;
    return false;
}

/// Wait at most `wait_ms` for an answer that is not yet taken.
fn mediaWaitReply(wait_ms: u64) bool {
    const end = os.monoNs() + wait_ms * std.time.ns_per_ms;
    while (true) {
        const seen = media_ready.load(.acquire);
        if (spec_host) spec_uploads.pump();
        if (mediaPoll() or (spec_host and spec_uploads.stalled())) return true;
        const now = os.monoNs();
        if (now >= end) return false;
        os.futexWait(&media_ready.raw, seen, end - now);
    }
}

/// Take the answers that are there. True when a wait has one.
fn mediaPoll() bool {
    var found = false;
    for (media_waits.items) |*w| {
        if (!w.done) {
            if (w.text) {
                if (text_mod.take(w.ticket)) |d| {
                    w.sheet = d;
                    w.done = true;
                }
            } else if (media_mod.loaded()) |m| w.done = m.table.take(m.svc, w.ticket, &w.answer) == 1;
        }
        if (w.done) found = true;
    }
    return found;
}

fn mediaDeliver() void {
    if (spec_host) spec_uploads.pump();
    _ = mediaPoll();
    for (media_waits.items) |w| if (w.done) sched.wakeIf(w.task, w.seq);
}

/// Park until the wait of `ticket` is done. Null: the task was canceled, and the wait is gone.
fn mediaPark(ticket: u64, text: bool) ?MediaWait {
    while (true) {
        const n = mediaFind(ticket, text);
        if (media_waits.items[n].done) return media_waits.swapRemove(n);
        const seq = sched.beginWait();
        if (seq) |s| media_waits.items[n].seq = s;
        if (seq == null or !sched.endWait()) {
            var w = media_waits.swapRemove(mediaFind(ticket, text));
            if (w.sheet) |*d| d.deinit();
            if (!text) if (media_mod.loaded()) |m| {
                m.table.cancel(m.svc, ticket);
                // The answer (status 2, or the one that was there) frees the request.
                var x: media_mod.Answer = .{};
                if (w.done) m.table.drop(m.svc, &w.answer) else if (m.table.take(m.svc, ticket, &x) == 1) m.table.drop(m.svc, &x);
            };
            return null;
        }
    }
}

fn mediaMissing() Answer {
    return answer(3, 0, "no libboink_media beside the program", "");
}

/// A request of the library: its answer, or status 2 for a canceled task.
fn mediaAsk(i: *Info, m: media_mod.Media, kind: u32, num: u64, text: []const u8, body: []const u8, scope: u64) Answer {
    const ticket = m.table.submit(m.svc, kind, num, text.ptr, text.len, body.ptr, body.len, scope);
    if (ticket == 0) return answer(8, 0, "out of memory", "");
    media_waits.append(gpa, .{ .ticket = ticket, .watch = kind == 146, .task = i.id }) catch oom();
    const w = mediaPark(ticket, false) orelse return answer(2, 0, "", "");
    var x = w.answer;
    defer m.table.drop(m.svc, &x);
    return answer(x.status, x.num, if (x.text) |p| p[0..x.text_len] else "", if (x.body) |p| p[0..x.body_len] else "");
}

/// Kinds 143 to 146, 153, 154 and 159. A canceled task starts nothing, also no write of a save.
fn mediaCall(i: *Info, kind: u32, num: u64, a: *Args) Answer {
    if (i.canceled) {
        a.release();
        return answer(2, 0, "", "");
    }
    const m = mediaStart() orelse {
        a.release();
        return mediaMissing();
    };
    // The watch of changed files ends with the scope of the task.
    var scope: u64 = i.id;
    if (kind == 146) {
        scope = TAG_MEDIA | sched.scopeId();
        sched.addConn(scope);
    }
    const text = gpa.dupe(u8, a.text()) catch oom();
    defer gpa.free(text);
    const body = gpa.dupe(u8, a.body()) catch oom();
    defer gpa.free(body);
    a.release();
    return mediaAsk(i, m, kind, num, text, body, scope);
}

/// Kind 149: `num` 0 draws a sheet (`text` "FAMILY TAB WEIGHT PX SPREAD INK TAB MARK[ TAB PAIRS]",
/// the texts in `body`), 1 gives a font a name ("FAMILY TAB SLICE TAB MARK"). The pixels of a sheet become a
/// file of the library.
fn textCall(i: *Info, num: u64, a: *Args) Answer {
    const text = gpa.dupe(u8, a.text()) catch oom();
    defer gpa.free(text);
    const body = gpa.dupe(u8, a.body()) catch oom();
    defer gpa.free(body);
    a.release();
    if (i.canceled) return answer(2, 0, "", "");
    const m = mediaStart() orelse return mediaMissing();
    if (!text_mod.available()) return answer(3, 0, "no text engine (FreeType, HarfBuzz and fontconfig)", "");
    var fields_it = std.mem.splitScalar(u8, text, '\t');
    const family = fields_it.next() orelse "";
    const spec = fields_it.next() orelse "";
    _ = fields_it.next(); // MARK
    const pairs = fields_it.rest();
    var font_bytes: []u8 = &.{};
    defer gpa.free(font_bytes);
    if (num == 1) {
        var words = std.mem.splitScalar(u8, spec, ' ');
        const file = std.fmt.parseInt(u64, words.first(), 10) catch 0;
        var r = mediaAsk(i, m, 144, file, words.rest(), "", i.id);
        if (r.status != 200) return r;
        font_bytes = gpa.dupe(u8, r.body.items()) catch oom();
        r.text.decref(&roc.host);
        r.body.decref(&roc.host);
    }
    const job = text_mod.Job.parse(num, family, spec, pairs, if (num == 1) font_bytes else body) orelse return answer(9, 0, spec, "");
    const ticket = text_mod.start(job, &mediaWake) orelse return answer(8, 0, "no thread to draw text", "");
    media_waits.append(gpa, .{ .ticket = ticket, .text = true, .task = i.id }) catch oom();
    const w = mediaPark(ticket, true) orelse return answer(2, 0, "", "");
    var done = w.sheet.?;
    defer done.deinit();
    if (done.status != 200 or num == 1) return answer(done.status, 0, done.why, "");
    var pixels: []const u8 = done.pixels;
    var sheet: []const u8 = done.sheet;
    var fitted: ?[]u8 = null;
    defer if (fitted) |f| gpa.free(f);
    // A replay: the texts of this host's fonts in the boxes of the tape.
    if (spec_host and i.taped_sheet.len > 0 and !std.mem.eql(u8, i.taped_sheet, sheet)) {
        if (tape.player()) |p| p.note("the fonts of this device are not those of the recording", .{});
        fitted = tape.fit(gpa, sheet, pixels, i.taped_sheet, if (std.mem.endsWith(u8, spec, " colour")) 4 else 1) catch oom();
        if (fitted) |f| {
            pixels = f;
            sheet = i.taped_sheet;
        }
    }
    var file = mediaAsk(i, m, 143, 1, "\tboink:core.TextRaster", pixels, i.id);
    if (file.status != 200) return file;
    file.text.decref(&roc.host);
    return answer(200, file.num, "", sheet);
}

/// A post to core `Controls.port`: rumble and the menu focus.
fn devicePosted(data: []const u8) void {
    host_frame.input.devicePost(data, DeviceSink{});
}

const DeviceSink = struct {
    pub fn rumble(_: DeviceSink, pad: u32, low: f32, high: f32, ms_: u32) void {
        if (controls.rumble_hook) |f| f(pad, low, high, ms_);
    }
    pub fn focus(_: DeviceSink, action: host_frame.input.FocusAction) void {
        if (controls.focus_hook) |f| f(action);
    }
};

/// The files at `paths` (one on each line) changed, as `boink dev` says on the web. True: a task
/// of the app takes them.
pub fn assetsChanged(paths: []const u8) bool {
    const m = media_mod.loaded() orelse return false;
    var taken = m.table.changed(m.svc, paths.ptr, paths.len) != 0;
    // The simulation does not wait for a watch (`mediaInFlight`), so the library may not have the
    // one that a task just asked for.
    const end = os.monoNs() + std.time.ns_per_s;
    while (!taken and spec_host and watchAsked() and os.monoNs() < end) {
        os.futexWait(&media_ready.raw, media_ready.load(.acquire), std.time.ns_per_ms);
        taken = m.table.changed(m.svc, paths.ptr, paths.len) != 0;
    }
    mediaDeliver();
    if (mode == .real) realSettle() else settle();
    return taken;
}

fn watchAsked() bool {
    for (media_waits.items) |w| if (w.watch and !w.done) return true;
    return false;
}

/// The spec host: requests of the library wait and do not start, until `held` is false.
pub fn assetsHold(held: bool) void {
    const m = mediaStart() orelse return;
    m.table.hold(m.svc, @intFromBool(held));
    media_held = held;
}
var media_held = false;

fn pageScript(name: []const u8) void {
    const eq = std.mem.eql;
    if (eq(u8, name, "hold-files") or eq(u8, name, "release-files")) return assetsHold(eq(u8, name, "hold-files"));
    const Change = struct { name: []const u8, paths: []const u8, taken: bool };
    for ([_]Change{
        .{ .name = "change-one", .paths = "digits.txt", .taken = true },
        .{ .name = "change-more", .paths = "pics/four.png\ndigits.txt", .taken = true },
        .{ .name = "change-for-nobody", .paths = "digits.txt", .taken = false },
    }) |x| if (eq(u8, name, x.name)) {
        if (assetsChanged(x.paths) != x.taken) fail("the change of {s} is {s}taken", .{ x.paths, if (x.taken) "not " else "" });
        return;
    };
    fail("no page script {s}", .{name});
}

fn savePicture(p: GpuPicture, path: []const u8) void {
    const z = gpa.dupeSentinel(u8, path, 0) catch oom();
    defer gpa.free(z);
    const file = std.c.fopen(z, "wb") orelse return fail("cannot write {s}", .{path});
    defer _ = std.c.fclose(file);
    var head: [64]u8 = undefined;
    const h = std.fmt.bufPrint(&head, "P6\n{d} {d}\n255\n", .{ p.w, p.h }) catch unreachable;
    _ = std.c.fwrite(h.ptr, 1, h.len, file);
    var i: usize = 0;
    while (i < p.rgba.len) : (i += 4) _ = std.c.fwrite(p.rgba[i..].ptr, 1, 3, file);
}

// ---------------------------------------------------------------- the frame loop (`main.game`)

// The decisions are in game.zig; here are the calls: `roc_frame`, and the command list to the
// GPU thread (`frame_list`, `take_frame`). Vsync turns come from the window loop (`gameTick`)
// or the test clock (`advance`); arrival turns from `gpuDeliver`. Nothing here waits.

const game_mod = @import("game.zig");
// The GPU host has commands.zig inside gpu.zig (one file, one module), as in game.zig.
const commands = blk: {
    const m = @import("gpu_commands");
    break :blk if (@hasDecl(m, "commands")) m.commands else m;
};
var game: game_mod.State = .{};
const framestats = @import("framestats");
/// The frame counters (the spec hosts): `frame-stats reset`, `expect frame-stats NAME [max] N`.
var frame_stats: framestats.Stats = .{};
/// The heap parts of the model after each turn (the spec hosts, perf-010 T5).
var state_watch: framestats.Watch = .{};
/// The bytes at the frame boundary (the spec hosts, perf-010 T7).
var copies: framestats.Copies = .{};

/// The model's box and each Roc allocation that a word of it points to, but the command list
/// `cmds` (the turn's `out` holds it too): the spec host's table of live allocations
/// (`roc.allocOf`) gives their starts and lengths.
fn watchModel(m: usize, cmds: usize) void {
    var parts: [framestats.max_parts]framestats.Part = undefined;
    var n: usize = 0;
    if (roc.allocOf(m)) |box| {
        parts[0] = .{ .ptr = m, .cap = box.len, .refs = holdersOf(m) };
        n = 1;
        const words: [*]const usize = @ptrFromInt(m);
        for (words[0 .. (box.start + box.len - m) / @sizeOf(usize)]) |p| {
            if (p == cmds or n == parts.len) continue;
            const a = roc.allocOf(p) orelse continue;
            parts[n] = .{ .ptr = p, .cap = a.len, .refs = holdersOf(p) };
            n += 1;
        }
    }
    state_watch.turn(parts[0..n]);
}

/// The reference count of the Roc allocation of data `p`: in the word before the data.
fn holdersOf(p: usize) isize {
    return @as(*const isize, @ptrFromInt(p - @sizeOf(isize))).*;
}

/// The Roc allocations and bytes of this thread (`jobs.roc_counts` of the spec hosts).
fn rocCounts() [2]usize {
    return .{ roc.frame_allocs, roc.frame_bytes };
}
/// What `roc_frame_spec` said, read once: whether `main` has a `game`, and its surface name.
const GameSpec = struct { present: bool, surface: []u8, every_ns: u64 };
var game_spec: ?GameSpec = null;

fn gameStop() void {
    game.deinit(roc_block);
    game_fixed.deinit(roc_block);
    game_fixed = .empty;
    if (game_spec) |s| gpa.free(s.surface);
    game_spec = null;
    controls.surface = null;
}

/// The size of the loop's surface in device pixels: null with no `game` or while the surface
/// is not laid out.
fn gameSize() ?game_mod.Size {
    const s = gameSpec();
    if (!s.present) return null;
    if (s.surface.len == 0) return .{ .w = 0, .h = 0 };
    const k = gpuKnownSize(s.surface) orelse return null;
    return .{ .w = k[0], .h = k[1] };
}

/// The name of the loop's surface; null with no `game`.
pub fn gameSurface() ?[]const u8 {
    const s = gameSpec();
    return if (s.present) s.surface else null;
}

fn gameSpec() GameSpec {
    if (game_spec == null) {
        const r = abi.roc_frame_spec();
        defer r.decref(&roc.host);
        game_spec = .{ .present = r.present, .surface = gpa.dupe(u8, r.spec.surface.asSlice()) catch oom(), .every_ns = r.spec.ui_every_ns };
        E.Core.frameInit(r.spec.at.asSlice());
        for (r.spec.labels.items()) |*l| E.Core.frameLabel(l.asSlice());
    }
    return game_spec.?;
}

fn gameRunning() bool {
    return game.running(gameSize() != null, E.epoch());
}

/// The window of the loop: whether it shows (not occluded, minimized or hidden), the device
/// pixels of a CSS pixel, and the period of the vsync source.
pub fn gameWindow(visible: bool, scale: f32, period_ns: u64) void {
    if (visible != game.vsync.visible) {
        if (media_mod.loaded()) |m| m.table.hide(m.svc, @intFromBool(!visible));
        if (!visible) controls.devices.releaseAll(@intCast(clockNs()));
    }
    game.vsync.visible = visible or gpuMutant("dvui-frame-hidden");
    game.scale = scale;
    game.vsync.period_ns = @max(period_ns, 1);
}

/// `boink ask` (dev.zig): the frame loop stands still, but for `steps` turns of 1/60 s.
pub const Hold = struct { on: bool = false, steps: u32 = 0, ran: u32 = 0 };
pub var hold: Hold = .{};

/// The window loop: run the vsync turn when it is due.
pub fn gameTick() void {
    const now: u64 = @intCast(clockNs());
    if (game.vsync.retry(now) and check_wanted) std.debug.print("[host] gpu: frame loop: retry after throttled\n", .{});
    if (hold.on) {
        if (hold.steps == 0 or !gameRunning() or !game.vsync.due(now)) return;
        hold.steps -= 1;
        hold.ran += 1;
        return gameTurn(game.clock.last_ns + std.time.ns_per_s / 60, false);
    }
    if (gameRunning() and game.vsync.due(now)) return gameTurn(now, false);
    gameArrival();
}

/// The window loop's bound on its wait, in ns: null while nothing but an event moves the loop.
pub fn gameWait() ?u64 {
    if (hold.on and hold.steps == 0) return null;
    const now: u64 = @intCast(clockNs());
    if (game.vsync.retry_ns) |at| if (game.vsync.visible) return at -| now;
    if (game.mail.items.len > 0 and game.arrivalDue(gameSize() != null)) return 0;
    if (!gameRunning()) return null;
    return game.vsync.wait(now);
}

// The GPU host only: the vsync source is the record slots of the present thread.

/// The frame loop of `main.game` runs now.
pub fn gameLoops() bool {
    return gameRunning();
}

/// `free`: the main window has a free record slot (read once per loop iteration).
pub fn gameSlot(free: bool) void {
    game.vsync.slot = free;
}

/// The window drew and handed its frame.
pub fn gameDrawn() void {
    game.vsync.pending = false;
}

/// The present thread held a frame back.
pub fn gameThrottled() void {
    if (gameSize() == null) return;
    if (check_wanted) std.debug.print("[host] gpu: frame loop: throttled, stopped\n", .{});
    game.vsync.throttle(@intCast(clockNs()));
}

/// The window shows again.
pub fn gameExposed() void {
    game.vsync.resumed();
}

/// The check line of the run: vsync turns and arrival turns (null with no turn).
pub fn gameCounts() ?[2]u64 {
    return if (game.frame == 0) null else .{ game.frame, game.arrival_turns };
}

/// The frames of the GPU thread since the last take, for the next turn.
fn gameTake(t: *const gpu_api.Api, g: *anyopaque) void {
    var x: gpu_api.Answer = .{};
    if (t.take_frame(g, &x) == 0) return;
    defer t.drop(g, &x);
    // The answers and reports are copied into the lists of the next turn.
    if (spec_host) copies.add(.raw_copied, x.body_len + x.text_len);
    game.take(roc_block, if (x.body) |p| p[0..x.body_len] else "", if (x.text) |p| p[0..x.text_len] else "") catch oom();
}

/// An arrival turn when one is due; not while a vsync turn is due (it takes the reads).
fn gameArrival() void {
    if (hold.on) return;
    if (game.readbacks.items.len + game.mail.items.len == 0 or !game.arrivalDue(gameSize() != null)) return;
    if (gpuMutant("dvui-frame-no-arrival")) return;
    if (gpuMutant("dvui-service-mail-no-arrival") and game.readbacks.items.len == 0) return;
    const now: u64 = @intCast(clockNs());
    if (mode == .real and gameRunning() and game.vsync.due(now)) return;
    gameTurn(now, true);
}

/// One call of `roc_frame`: the model goes in with no extra reference and comes back.
fn gameTurn(now: u64, arrival: bool) void {
    const size = gameSize() orelse return;
    // The spec host with a tape: no turn while the tape has another record next, or is at its end.
    const taped = if (spec_host) if (tape.player()) |p| p.turn() orelse return else null else null;
    const t = game.begin(now, arrival);
    // The slot source: each vsync turn takes a record slot, also with an empty list.
    if (comptime gpu_inproc) if (!arrival and game.vsync.slot != null and !gpuMutant("dvui-slot-no-frame")) {
        gpu_redraw = true;
    };
    // The lists that the GPU thread no longer reads.
    if (comptime gpu_inproc) held_lists.drain();
    // `Frame.Raw.fixed`, written in place in its kept block (perf-010 P12).
    const n_fixed = 56 + controls.WORDS * 4;
    game_fixed.resize(roc_block, n_fixed) catch oom();
    const words = game_fixed.items[0..n_fixed];
    words[0..56].* = game_mod.fixed(t, size, game.scale);
    std.mem.writeInt(u32, words[4..8], n_fixed / 4, .little);
    controls.now_ns = t.now_ns;
    controls.put(words[56..], !arrival, size.w, size.h, game.scale);
    // Words 192 to 196 of the block: the state of the sound, after `put`, which writes them as 0.
    if (media_mod.loaded()) |m| {
        var state: [5]u32 = undefined;
        m.table.audio_state(m.svc, t.now_ns, &state);
        @memcpy(words[4 * 192 ..][0..20], std.mem.asBytes(&state));
    }
    if (taped) |turn| {
        game_fixed.clearRetainingCapacity();
        game_fixed.appendSlice(roc_block, std.mem.sliceAsBytes(turn.fixed[0..turn.words])) catch oom();
        for ([_]*std.ArrayList(u8){ &game.events, &game.readbacks, &game.mail }, turn.lists) |list, bytes| {
            list.clearRetainingCapacity();
            list.appendSlice(roc_block, bytes) catch oom();
        }
    }
    if (spec_host) {
        copies.add(.raw_bytes, game.events.items.len + game.readbacks.items.len + game.mail.items.len);
        frame_stats.given(arrival, game.readbacks.items, game.events.items);
        // A turn of a tape has only the reports of the tape: one more changes what the game shows.
        if (frame_stats.report()) |rec| if (taped == null and !gpuMutant("dvui-frame-no-stats")) {
            if (game.events.items.len == 0) game.events.appendSlice(roc_block, &.{ 1, 0, 0, 0 }) catch oom();
            game.events.appendSlice(roc_block, &rec) catch oom();
        };
    }
    // Before the arguments of the call: they are Roc lists of the host's, not of the frame. The
    // four lists are lent with no copy: their blocks are Roc allocations (`roc_block`), and Roc
    // gets a reference of its own (perf-010 P12).
    var args: @typeInfo(@TypeOf(abi.roc_frame)).@"fn".param_types[1].? = undefined;
    args = .{
        .events = lend(&game.events),
        .fixed = lend(&game_fixed),
        .mail = lend(&game.mail),
        .readbacks = lend(&game.readbacks),
    };
    const allocs = roc.frame_allocs;
    const bytes = roc.frame_bytes;
    const start = if (spec_host) os.monoNs() else 0;
    const r = abi.roc_frame(E.Core.MODEL, args);
    if (spec_host) frame_stats.cpu_ns = os.monoNs() - start;
    E.Core.MODEL = r.model;
    reclaim(&game.events, args.events);
    reclaim(&game_fixed, args.fixed);
    reclaim(&game.mail, args.mail);
    reclaim(&game.readbacks, args.readbacks);
    const out = r.out;
    defer out.decref(&roc.host);
    if (spec_host) {
        const c = out.commands;
        // The count of an allocation is in the word before its data.
        const holders: isize = if (c.len() > 0) @as(*const isize, @ptrFromInt(framestats.allocation(@intFromPtr(c.elements_ptr), c.capacity_or_alloc_ptr) - @sizeOf(isize))).* else 0;
        frame_stats.done(roc.frame_allocs - allocs, roc.frame_bytes - bytes, c.len(), @intFromPtr(c.elements_ptr), c.capacity_or_alloc_ptr, holders);
        watchModel(@intFromPtr(E.Core.MODEL), if (c.len() > 0) framestats.allocation(@intFromPtr(c.elements_ptr), c.capacity_or_alloc_ptr) else 0);
    }
    if (taped) |turn| tape.check(tape.player().?, out.commands.items(), turn.hash);
    // The labeled refresh of what the turn wrote (design 4.5): before `end` takes the epoch.
    const goes_idle = out.run == .idle and !gpuMutant("dvui-frame-idle");
    // A replay takes the time of the tape, so a refresh wakes the tasks after the same turn.
    const shown_ns = if (taped) |turn| turn.fixed[4] | @as(u64, turn.fixed[5]) << 32 else t.now_ns;
    if (!gpuMutant("dvui-frame-no-refresh") and E.Core.frameTurn(out.changed, shown_ns, game_spec.?.every_ns, goes_idle or (out.run == .wake and !gpuMutant("dvui-wake-late")))) {
        if (spec_host) frame_stats.refreshed();
        afterWrite();
    }
    // A tape says of which kind each turn was, and holds no update that wakes an idle loop.
    game.end(out.on_arrival, goes_idle and taped == null, E.epoch());
    // A list of the contract word alone has nothing to run.
    if (out.commands.len() > 4) gameSend(out.commands, t.frame, if (taped) |turn| turn.arrival else arrival);
}

/// The allocator of the host's lists that go to Roc (`Frame.Raw`): each block is a Roc list
/// allocation (a reference count of 1 in the word before the data), so `lend` gives it to Roc
/// with no copy. Its blocks are freed only while the host holds the one reference.
const roc_block: std.mem.Allocator = .{ .ptr = undefined, .vtable = &.{
    .alloc = rocBlockAlloc,
    .resize = rocBlockResize,
    .remap = rocBlockRemap,
    .free = rocBlockFree,
} };

/// The word of the reference count before the data (`RocListWith(u8, false)`).
const roc_header = @sizeOf(usize);

fn rocBlockAlloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
    if (alignment.toByteUnits() > roc_header) return null;
    const base: [*]u8 = @ptrCast(roc.host.roc_alloc(&roc.host, len + roc_header, roc_header));
    @as(*isize, @ptrCast(@alignCast(base))).* = 1;
    return base + roc_header;
}

fn rocBlockResize(_: *anyopaque, memory: []u8, _: std.mem.Alignment, new_len: usize, _: usize) bool {
    return new_len <= memory.len;
}

fn rocBlockRemap(_: *anyopaque, memory: []u8, _: std.mem.Alignment, new_len: usize, _: usize) ?[*]u8 {
    return if (new_len <= memory.len) memory.ptr else null;
}

fn rocBlockFree(_: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
    roc.host.roc_dealloc(&roc.host, memory.ptr - roc_header, roc_header);
}

/// A host list in a `roc_block` block for one `roc_frame`: Roc gets a reference of its own, the
/// host keeps its one. Roc sees a shared list, so it never writes the block in place. Empty:
/// the empty list.
fn lend(l: *std.ArrayList(u8)) Bytes {
    if (l.items.len == 0) return Bytes.empty();
    // The capacity Roc sees is the length: the bytes after it are the host's.
    const b: Bytes = .{ .elements_ptr = l.items.ptr, .length = l.items.len, .capacity_or_alloc_ptr = l.items.len << 1 };
    b.incref(1);
    return b;
}

/// After `roc_frame`: the block of `l` is the host's again when Roc dropped its reference.
/// Else Roc keeps the list (in the model): the host drops its own reference and takes a new
/// block next time.
fn reclaim(l: *std.ArrayList(u8), lent: Bytes) void {
    if (lent.length == 0) return;
    if (lent.isUnique()) return;
    lent.decref(&roc.host);
    l.* = .empty;
}

/// `Frame.Raw.fixed` in its kept `roc_block` block.
var game_fixed: std.ArrayList(u8) = .empty;

/// The command lists of turns that the GPU thread holds by reference (perf-010 P5): one
/// reference each, taken on this thread and dropped on this thread (`drain`) once the GPU thread
/// says that it no longer reads the bytes (`release`, on any thread). No copy of the list.
const HeldLists = struct {
    const max = 64;
    lists: [max]Bytes = @splat(Bytes.empty()),
    used: [max]bool = @splat(false),
    done: [max]std.atomic.Value(bool) = @splat(.init(false)),

    /// A slot for `list`, with a reference of its own; null when all are in use.
    fn hold(h: *HeldLists, list: Bytes) ?u64 {
        for (&h.used, 0..) |*u, i| {
            if (u.*) continue;
            u.* = true;
            h.done[i].store(false, .release);
            list.incref(1);
            h.lists[i] = list;
            return i;
        }
        return null;
    }

    fn release(ctx: ?*anyopaque, token: u64) void {
        const h: *HeldLists = @ptrCast(@alignCast(ctx.?));
        h.done[@intCast(token)].store(true, .release);
    }

    /// Drop the lists that the GPU thread released, or one that it never took (`token`).
    fn drop(h: *HeldLists, i: usize) void {
        h.lists[i].decref(&roc.host);
        h.lists[i] = Bytes.empty();
        h.used[i] = false;
    }

    fn drain(h: *HeldLists) void {
        for (&h.used, 0..) |u, i| if (u and h.done[i].load(.acquire)) h.drop(i);
    }

    fn count(h: *const HeldLists) usize {
        var n: usize = 0;
        for (h.used) |u| n += @intFromBool(u);
        return n;
    }
};
var held_lists: HeldLists = .{};

/// The posts of the list go to their services, then the rest to the GPU thread.
fn gameSend(commands_list: Bytes, frame: u64, arrival: bool) void {
    const list = commands_list.items();
    if (spec_host) copies.add(.list_bytes, list.len);
    // Uploads share the frame's budget with the list.
    if (media_mod.loaded()) |m| if (!arrival) m.table.frame(m.svc, list.len);
    var posts: PostSink = .{ .frame = frame };
    if (!game_mod.route(list, arrival and !gpuMutant("dvui-service-pass-posts"), &posts)) return;
    const why: []const u8 = blk: {
        const t = gpuTable() orelse break :blk gpu_not_in_app;
        const g = gpuService() orelse break :blk "the GPU thread did not start";
        const flag: u32 = @intFromBool(arrival and !gpuMutant("dvui-frame-arrival-flag"));
        // The GPU host: through P's gate, so the UI pass of a turn stays before the next turn's work.
        // The GPU thread reads the Roc list itself, with no copy (P5); with no free slot, a copy.
        if (comptime gpu_inproc) {
            const gh = @import("root").gpu_host;
            const slot = held_lists.hold(commands_list);
            if (slot) |i| {
                gh.frameListHeld(list, frame, flag != 0, gh.Held{ .ctx = &held_lists, .release = HeldLists.release, .token = i }) catch {
                    held_lists.drop(i);
                    break :blk "out of memory";
                };
            } else {
                gh.frameList(list, frame, flag != 0) catch break :blk "out of memory";
                if (spec_host) copies.add(.list_copied, list.len);
            }
            gpu_redraw = true;
            return game.sent(list);
        }
        // The library's entry copies the list (hostlib/gpu/export.zig `frameList`). The host
        // mutant `dvui-list-copied` copies it once more first, as a host that kept a copy would.
        const sent = if (spec_host and gpuMutant("dvui-list-copied")) gpa.dupe(u8, list) catch oom() else list;
        defer if (sent.ptr != list.ptr) gpa.free(sent);
        if (sent.ptr != list.ptr) copies.add(.list_copied, sent.len);
        if (t.frame_list(g, sent.ptr, sent.len, frame, flag) == 0) break :blk "out of memory";
        if (spec_host) copies.add(.list_copied, list.len);
        gpu_unflushed = true;
        return game.sent(list);
    };
    game.refused(roc_block, why) catch oom();
}

const PostSink = struct {
    frame: u64,
    /// A post to a port from 0x80000000: a service of the host.
    pub fn hostPost(_: *PostSink, port: u32, data: []const u8) void {
        // Core `Audio.port`, the mixer, and `Controls.port`, the devices.
        if (port == host_frame.host_port + 1) if (media_mod.loaded()) |m| m.table.tell(m.svc, 156, port, data.ptr, data.len);
        if (port == host_frame.host_port + 2) devicePosted(data);
    }
    pub fn post(s: *PostSink, port: u32, stamp: u64, data: []const u8) void {
        if (gpuMutant("dvui-service-no-post")) return;
        // The bytes of a post are copied for its service.
        if (spec_host) copies.add(.list_copied, data.len);
        // With no services no port is open: status 12, as Blitz.
        if (jobs.servicesOn()) return jobs.post(port, stamp, s.frame, data);
        if (!gpuMutant("dvui-post-closed-dropped")) serviceEvent(.{ .mail = .{ .port = port, .stamp = stamp, .frame = s.frame, .status = 12, .data = "" } });
    }
};

/// Some task or job was abandoned, so Roc memory it held is leaked on purpose.
pub fn leaking() bool {
    return abandoned() > 0 or jobs.leaks() > 0;
}

/// Milliseconds since the Unix epoch (kind 5 in the real host).
fn wallMs() u64 {
    const ts = os.wallClock();
    const v: i64 = @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), std.time.ns_per_ms);
    return @bitCast(v);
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
        var lbuf: [1024]u8 = undefined;
        const l = std.fmt.bufPrint(&lbuf, "[host] busy task [{s}]: a when! whose write keeps its own condition true runs one turn per frame", .{i.path}) catch "[host] busy task";
        std.debug.print("{s}\n", .{l});
        applog.line(l);
    }
}

/// Kind 1 in the simulation: the script's `route` for "METHOD URL", after its delay
/// (or the timeout first, status 1). No route: a network error, after 0 ms.
fn request(i: *Info, timeout_ms: u64, a: *Args) Answer {
    const text = a.text();
    const line = text[0 .. std.mem.indexOfScalar(u8, text, '\n') orelse text.len];
    note("t{d} request {s}", .{ i.serial, line });
    logRequest(line);
    const route = routeFor(line);
    const delay = if (route) |r| r.delay_ms else 0;
    a.release(); // `line` is not used after this: the wait may never end (R15)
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

// ---------------------------------------------------------------- WebSockets (phase 13)
//
// `Host.ws!` (kinds 20 to 28, DESIGN.md 5.3) on both hosts. A connection belongs to the
// innermost scope of the task that opened it (`sched.addConn`); the scope's end releases
// it (`releaseConn`: Close 1001), after its children ended and before its defers, also
// when the task is canceled (its scopes close as it unwinds) or abandoned (teardown).
//
// - **Real:** `ws.zig`, one IO thread per connection (TLS through `tls-records` for
//   `wss://`). Connect waits for its completion (`Pending.ws_connect`; a canceled connect
//   releases the connection, which aborts it). `receive` is a receive-type wait: with
//   nothing queued the task registers `Pending.ws_receive` and parks; the `ready`
//   completion wakes it and it asks again, so a canceled receive loses nothing (the
//   message stays queued in `ws.zig`). `receive_within` adds a timer to the same wait.
// - **Simulation:** connections to a scripted peer (`ws URL ...` lines). Connect answers
//   by the URL's rules (accept, refuse, fail; after MS), messages and closes come from the
//   peer when a script line says so, and what the app sends is recorded for `expect sent`.
//   The peer echoes a Close at once, so after `close!` the app gets the messages still
//   queued and then `Closed { by: Us, clean: True }`.
//
// Script lines:
//
//     ws URL accept [MS]                 connect answers: accepted after MS (default 0)
//     ws URL refuse "why" [MS]           ... refused (status 5)
//     ws URL fail "why" [MS]             ... a network error (status 0)
//                                        (each connect to URL takes the next rule; the last one
//                                        stays until a new rule for URL comes)
//     ws URL send "text"                 the peer sends a text message on the newest open connection to URL
//     ws URL close CODE "reason"         the peer closes it (clean, by the peer)
//     ws URL drop                        the transport breaks (1006, not clean)
//     expect sent URL "text"             the oldest unchecked thing the app sent to URL is this text
//     expect sent URL close CODE         ... is a Close with CODE (1001: a scope ended)
//     expect sent URL none               nothing unchecked was sent to URL
//     expect conns N                     connections opened and not released yet (both hosts)

const WsRule = struct { url: []u8, what: enum { accept, refuse, fail }, why: []u8, delay_ms: u64, used: bool = false };
var ws_rules: std.ArrayList(WsRule) = .empty;

const SimMsg = struct { kind: ws_mod.Kind, data: []u8 };
const SimClosure = struct { code: u16, reason: []u8, clean: bool, by: ws_mod.By };
const SimConn = struct {
    id: u64,
    url: []u8,
    max: u64,
    inbox: std.ArrayList(SimMsg) = .empty,
    head: usize = 0,
    closure: ?SimClosure = null,
    released: bool = false,
    /// A receive parked on this connection.
    waiter: ?struct { id: TaskId, seq: u32 } = null,
};
var sim_conns: std.ArrayList(*SimConn) = .empty;
var sim_next: u64 = 1;

const Sent = struct { url: []u8, close: ?u16, data: []u8 };
var sim_sent: std.ArrayList(Sent) = .empty;

/// The real host's connections (started at the first connect).
var wsr: ?*ws_mod.Ws = null;
/// Connections opened and not released yet (`expect conns`).
var conns_held: usize = 0;

fn wsClient() !*ws_mod.Ws {
    if (wsr) |w| return w;
    const h = try httpClient();
    const w = try gpa.create(ws_mod.Ws);
    w.* = ws_mod.Ws.init(gpa, &real.queue, h, .{});
    wsr = w;
    return w;
}

/// R17: release every connection (Close 1001) and wait for the IO threads (each bounded
/// by the closing handshake's timeout).
fn stopWs() void {
    if (wsr) |w| {
        w.deinit();
        gpa.destroy(w);
        wsr = null;
    }
}

/// A connect that was canceled or whose task went: release (abort) the connection.
fn wsAbort(id: u64) void {
    if (wsr) |w| w.release(id);
}

fn deinitWs() void {
    stopWs();
    for (ws_rules.items) |r| {
        gpa.free(r.url);
        gpa.free(r.why);
    }
    ws_rules.deinit(gpa);
    ws_rules = .empty;
    for (sim_conns.items) |c| freeSimConn(c);
    sim_conns.deinit(gpa);
    sim_conns = .empty;
    sim_next = 1;
    conns_held = 0;
    for (sim_sent.items) |x| {
        gpa.free(x.url);
        gpa.free(x.data);
    }
    sim_sent.deinit(gpa);
    sim_sent = .empty;
}

fn freeSimConn(c: *SimConn) void {
    for (c.inbox.items[c.head..]) |m| gpa.free(m.data);
    c.inbox.deinit(gpa);
    if (c.closure) |cl| gpa.free(cl.reason);
    gpa.free(c.url);
    gpa.destroy(c);
}

/// A scope ended (`sched.release_conn`): Close 1001 (R6, 5.1).
fn releaseConn(t: *S.Task, id: u64) void {
    // Batch 3C: watches and spawned children are scope-owned the same way.
    if (id & TAG_MEDIA != 0) {
        if (media_mod.loaded()) |m| m.table.end_scope(m.svc, id);
        return;
    }
    if (id & TAG_MASK != 0) return releaseRes(t, id);
    conns_held -|= 1;
    if (mode == .real) {
        note("t{d} ws c{d} release (scope end)", .{ t.label, id });
        if (wsr) |w| w.release(id);
    } else if (simConn(id)) |c| {
        if (c.closure == null) {
            note("t{d} ws c{d} close 1001 (scope end)", .{ t.label, id });
            recordSent(c.url, 1001, "");
            setSimClosure(c, 1001, "", true, .us);
        } else note("t{d} ws c{d} released (scope end)", .{ t.label, id });
        c.released = true;
    }
    // A receive of another task on this handle (a handle kept in the model) must not
    // wait forever: it asks again and gets `Closed`.
    var it = pending.iterator();
    while (it.next()) |e| if (e.value_ptr.kind == .ws_receive and e.value_ptr.op == id) sched.wakeIf(e.key_ptr.*, e.value_ptr.seq);
}

fn simConn(id: u64) ?*SimConn {
    for (sim_conns.items) |c| if (c.id == id and !c.released) return c;
    return null;
}

fn recordSent(url: []const u8, close: ?u16, data: []const u8) void {
    sim_sent.append(gpa, .{ .url = gpa.dupe(u8, url) catch oom(), .close = close, .data = gpa.dupe(u8, data) catch oom() }) catch oom();
}

fn setSimClosure(c: *SimConn, code: u16, reason: []const u8, clean: bool, by: ws_mod.By) void {
    c.closure = .{ .code = code, .reason = gpa.dupe(u8, reason) catch oom(), .clean = clean, .by = by };
    wakeSim(c);
}

fn wakeSim(c: *SimConn) void {
    if (c.waiter) |wt| {
        c.waiter = null;
        sched.wakeIf(wt.id, wt.seq);
    }
}

/// The newest connection to `url` that the peer can still talk on.
fn simPeer(url: []const u8) ?*SimConn {
    var k = sim_conns.items.len;
    while (k > 0) {
        k -= 1;
        const c = sim_conns.items[k];
        if (!c.released and c.closure == null and std.mem.eql(u8, c.url, url)) return c;
    }
    return null;
}

fn wsCommand(w: []const []const u8) bool {
    const eq = std.mem.eql;
    if (eq(u8, w[0], "expect") and w.len == 3 and eq(u8, w[1], "conns")) {
        const n = std.fmt.parseInt(usize, w[2], 10) catch return badUsage("expect conns N");
        const got = liveConns();
        if (n != got) fail("connections: expected {d}, got {d}", .{ n, got });
        return true;
    }
    if (eq(u8, w[0], "expect") and w.len >= 4 and eq(u8, w[1], "sent")) {
        if (!needSim()) return true;
        expectSent(w[2], w[3..]);
        return true;
    }
    if (!eq(u8, w[0], "ws")) return false;
    if (w.len < 3) return badUsage("ws URL accept|refuse|fail|send|close|drop ...");
    if (mode == .real) {
        fail("`ws` lines are for the simulation host (real mode talks to a server)", .{});
        return true;
    }
    const url = w[1];
    const what = w[2];
    if (eq(u8, what, "accept") or eq(u8, what, "refuse") or eq(u8, what, "fail")) {
        const accept = eq(u8, what, "accept");
        const nwhy: usize = if (accept) 0 else 1;
        if (w.len != 3 + nwhy and w.len != 4 + nwhy) return badUsage("ws URL accept [MS] | ws URL refuse|fail \"why\" [MS]");
        const delay = if (w.len == 4 + nwhy) std.fmt.parseInt(u64, w[3 + nwhy], 10) catch return badUsage("ws URL ... MS") else 0;
        // A rule that stayed after its use gives way to the new ones.
        var k: usize = 0;
        while (k < ws_rules.items.len) {
            const r = ws_rules.items[k];
            if (r.used and std.mem.eql(u8, r.url, url)) {
                gpa.free(r.url);
                gpa.free(r.why);
                _ = ws_rules.orderedRemove(k);
            } else k += 1;
        }
        ws_rules.append(gpa, .{
            .url = gpa.dupe(u8, url) catch oom(),
            .what = if (accept) .accept else if (eq(u8, what, "refuse")) .refuse else .fail,
            .why = gpa.dupe(u8, if (accept) "" else w[3]) catch oom(),
            .delay_ms = delay,
        }) catch oom();
        return true;
    }
    if (!needSim()) return true;
    const c = simPeer(url) orelse {
        fail("no open connection to {s}", .{url});
        return true;
    };
    if (eq(u8, what, "send")) {
        if (w.len != 4) return badUsage("ws URL send \"text\"");
        note("ws c{d} peer send \"{s}\"", .{ c.id, w[3] });
        c.inbox.append(gpa, .{ .kind = .text, .data = gpa.dupe(u8, w[3]) catch oom() }) catch oom();
        wakeSim(c);
    } else if (eq(u8, what, "close")) {
        if (w.len != 5) return badUsage("ws URL close CODE \"reason\"");
        const code = std.fmt.parseInt(u16, w[3], 10) catch return badUsage("ws URL close CODE \"reason\"");
        note("ws c{d} peer close {d}", .{ c.id, code });
        setSimClosure(c, code, w[4], true, .peer);
    } else if (eq(u8, what, "drop")) {
        if (w.len != 3) return badUsage("ws URL drop");
        note("ws c{d} peer drop", .{c.id});
        setSimClosure(c, 1006, "", false, .transport);
    } else return badUsage("ws URL accept|refuse|fail|send|close|drop ...");
    return true;
}

/// Open connections that a scope holds (a connect in flight does not count).
fn liveConns() usize {
    return conns_held;
}

fn expectSent(url: []const u8, w: []const []const u8) void {
    const eq = std.mem.eql;
    var k: usize = 0;
    const found: ?usize = while (k < sim_sent.items.len) : (k += 1) {
        if (eq(u8, sim_sent.items[k].url, url)) break k;
    } else null;
    if (w.len == 1 and eq(u8, w[0], "none")) {
        if (found) |n| {
            const x = sim_sent.items[n];
            if (x.close) |code| fail("sent to {s}: expected nothing, got close {d}", .{ url, code }) else fail("sent to {s}: expected nothing, got \"{s}\"", .{ url, x.data });
        }
        return;
    }
    const n = found orelse return fail("sent to {s}: expected {s}, got nothing", .{ url, w[w.len - 1] });
    const x = sim_sent.orderedRemove(n);
    defer {
        gpa.free(x.url);
        gpa.free(x.data);
    }
    if (w.len == 2 and eq(u8, w[0], "close")) {
        const code = std.fmt.parseInt(u16, w[1], 10) catch return fail("usage: expect sent URL close CODE", .{});
        if (x.close != code) {
            if (x.close) |got| fail("sent to {s}: expected close {d}, got close {d}", .{ url, code, got }) else fail("sent to {s}: expected close {d}, got \"{s}\"", .{ url, code, x.data });
        }
        return;
    }
    if (w.len != 1) return fail("usage: expect sent URL \"text\" | close CODE | none", .{});
    if (x.close) |got| return fail("sent to {s}: expected \"{s}\", got close {d}", .{ url, w[0], got });
    if (!eq(u8, x.data, w[0])) fail("sent to {s}: expected \"{s}\", got \"{s}\"", .{ url, w[0], x.data });
}

// ---- answers

fn closedAnswer(code: u16, reason: []const u8, clean: bool, by: ws_mod.By) Answer {
    return answer(3, code, reason, &[_]u8{ @intFromBool(clean), @backingInt(by) });
}

fn failAnswer(f: ws_mod.Fail) Answer {
    return switch (f) {
        .closed => |cl| closedAnswer(cl.code, cl.reason, cl.clean, cl.by),
        .closing => answer(4, 0, "", ""),
        .too_large => |n| answer(6, n, "", ""),
        .invalid_close => |why| answer(8, 0, why, ""),
        .control_too_long => |n| answer(9, n, "", ""),
    };
}

fn messageAnswer(kind: ws_mod.Kind, data: []const u8) Answer {
    return if (kind == .text) answer(200, 1, data, "") else answer(200, 2, "", data);
}

const stale_closed: ws_mod.Fail = .{ .closed = .{ .code = 1001, .reason = "", .clean = true, .by = .us } };

/// `Host.ws!` (5.3). Borrows `a` (its body is the bytes); a kind that waits releases it first.
pub fn wsCall(kind: u32, conn: u64, num: u64, a: *Args) Answer {
    if (mode == .record) guard.fatal("Host.ws! with no scheduler running (a script needs `sim` or `real`)");
    // Its kinds and answers are those of the web, so a tape has them for each host.
    if (spec_host) if (tape.player()) |p| return tapedCall(p, kind, conn, a);
    const i = currentInfo();
    if (sched.current == null and (kind == 20 or kind == 23 or kind == 24)) {
        guard.fatal(switch (kind) {
            20 => "WebSocket.connect! waits: call it in a task",
            else => "WebSocket.receive! waits: call it in a task",
        });
    }
    const who: u32 = if (i) |x| x.serial else 0;
    switch (kind) {
        20 => {
            const t = i.?;
            t.busy_turns = 0;
            return if (mode == .real) wsConnectReal(t, num, a) else wsConnectSim(t, num, a);
        },
        23, 24 => {
            a.release();
            const t = i.?;
            t.busy_turns = 0;
            const within: ?u64 = if (kind == 24) num else null;
            return if (mode == .real) wsReceiveReal(t, conn, within) else wsReceiveSim(t, conn, within);
        },
        21, 22 => {
            const k: ws_mod.Kind = if (kind == 21) .text else .binary;
            if (mode == .real) {
                const w = wsr orelse return failAnswer(stale_closed);
                const f = w.send(conn, k, a.body()) catch oom();
                return if (f) |x| failAnswer(x) else answer(200, 0, "", "");
            }
            const c = simConn(conn) orelse return failAnswer(stale_closed);
            if (c.closure) |cl| return closedAnswer(cl.code, cl.reason, cl.clean, cl.by);
            if (a.body().len > c.max) return answer(6, a.body().len, "", "");
            if (k == .text) note("t{d} ws c{d} send \"{s}\"", .{ who, conn, a.body() }) else note("t{d} ws c{d} send binary {d} bytes", .{ who, conn, a.body().len });
            recordSent(c.url, null, a.body());
            return answer(200, 0, "", "");
        },
        25 => {
            const code: u16 = std.math.cast(u16, num) orelse 0;
            if (mode == .real) {
                const w = wsr orelse return failAnswer(stale_closed);
                note("t{d} ws c{d} close {d}", .{ who, conn, code });
                const f = w.close(conn, code, a.body()) catch oom();
                return if (f) |x| failAnswer(x) else answer(200, 0, "", "");
            }
            const c = simConn(conn) orelse return failAnswer(stale_closed);
            if (!ws_mod.isSendableCode(code)) return answer(8, 0, "this close code may not be sent", "");
            if (a.body().len > 123) return answer(8, 0, "the reason is over 123 bytes", "");
            if (!std.unicode.utf8ValidateSlice(a.body())) return answer(8, 0, "the reason is not UTF-8", "");
            if (c.closure) |cl| return closedAnswer(cl.code, cl.reason, cl.clean, cl.by);
            note("t{d} ws c{d} close {d}", .{ who, conn, code });
            recordSent(c.url, code, a.body());
            // The peer echoes at once.
            setSimClosure(c, code, a.body(), true, .us);
            return answer(200, 0, "", "");
        },
        26, 27 => {
            if (mode == .real) {
                const w = wsr orelse return failAnswer(stale_closed);
                const f = (if (kind == 26) w.ping(conn, a.body()) else w.pong(conn, a.body())) catch oom();
                return if (f) |x| failAnswer(x) else answer(200, 0, "", "");
            }
            const c = simConn(conn) orelse return failAnswer(stale_closed);
            if (a.body().len > 125) return answer(9, a.body().len, "", "");
            if (c.closure) |cl| return closedAnswer(cl.code, cl.reason, cl.clean, cl.by);
            return answer(200, 0, "", "");
        },
        28 => {
            if (mode == .real) {
                const w = wsr orelse return failAnswer(stale_closed);
                return switch (w.bufferedAmount(conn)) {
                    .amount => |n| answer(200, n, "", ""),
                    .fail => |f| failAnswer(f),
                };
            }
            const c = simConn(conn) orelse return failAnswer(stale_closed);
            if (c.closure) |cl| if (c.head == c.inbox.items.len) return closedAnswer(cl.code, cl.reason, cl.clean, cl.by);
            return answer(200, 0, "", "");
        },
        else => return answer(3, 0, "unknown WebSocket operation", ""),
    }
}

/// Kind 20's bytes: "url\nprotocols,csv\nname\tvalue\n...".
const ConnectArgs = struct {
    url: []const u8,
    protocols: []const []const u8,
    headers: []const http_mod.Header,
};

fn parseConnect(bytes: []const u8, pbuf: [][]const u8, hbuf: []http_mod.Header) !ConnectArgs {
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    const url = lines.next() orelse return error.BadRequest;
    var np: usize = 0;
    if (lines.next()) |ps| {
        var it = std.mem.splitScalar(u8, ps, ',');
        while (it.next()) |p| {
            if (p.len == 0) continue;
            if (np == pbuf.len) return error.TooManyProtocols;
            pbuf[np] = p;
            np += 1;
        }
    }
    var nh: usize = 0;
    while (lines.next()) |l| {
        if (l.len == 0) continue;
        const tab = std.mem.indexOfScalar(u8, l, '\t') orelse return error.BadHeader;
        if (nh == hbuf.len) return error.TooManyHeaders;
        hbuf[nh] = .{ .name = l[0..tab], .value = l[tab + 1 ..] };
        nh += 1;
    }
    return .{ .url = url, .protocols = pbuf[0..np], .headers = hbuf[0..nh] };
}

fn wsConnectReal(i: *Info, max: u64, a: *Args) Answer {
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    var pbuf: [16][]const u8 = undefined;
    var hbuf: [64]http_mod.Header = undefined;
    const req = parseConnect(a.body(), &pbuf, &hbuf) catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    const w = wsClient() catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    note("t{d} ws connect {s}", .{ i.serial, req.url });
    const seq = sched.beginWait() orelse unreachable; // not canceled (checked above)
    const id = w.connect(.{ .task = i.id, .seq = seq }, .{ .url = req.url, .protocols = req.protocols, .headers = req.headers, .max_message = max }) catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    a.release(); // `connect` copied the request
    pending.put(gpa, i.id, .{ .kind = .ws_connect, .op = id, .seq = seq }) catch oom();
    const c = awaitCompletion(i) orelse {
        note("t{d} ws connect: canceled", .{i.serial});
        return waitStatus(false);
    };
    defer real.queue.destroy(c);
    if (c.status != ws_mod.connect_status.ok) {
        note("t{d} ws connect: status {d} {s}", .{ i.serial, c.status, c.text });
        w.release(id);
        return answer(c.status, 0, c.text, "");
    }
    sched.addConn(id);
    conns_held += 1;
    note("t{d} ws c{d} open", .{ i.serial, id });
    return answer(200, id, c.text, "");
}

fn wsConnectSim(i: *Info, max: u64, a: *Args) Answer {
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    var pbuf: [16][]const u8 = undefined;
    var hbuf: [64]http_mod.Header = undefined;
    const req = parseConnect(a.body(), &pbuf, &hbuf) catch |e| {
        a.release();
        return answer(0, 0, @errorName(e), "");
    };
    note("t{d} ws connect {s}", .{ i.serial, req.url });
    // The URL's next rule (the last one stays).
    var rule: ?WsRule = null;
    var nrules: usize = 0;
    var first: usize = 0;
    for (ws_rules.items, 0..) |r, k| if (std.mem.eql(u8, r.url, req.url)) {
        if (nrules == 0) first = k;
        nrules += 1;
    };
    if (nrules > 0) {
        ws_rules.items[first].used = true;
        rule = ws_rules.items[first];
        if (nrules > 1) _ = ws_rules.orderedRemove(first);
    }
    const url = gpa.dupe(u8, req.url) catch oom();
    a.release(); // the wait may never end (R15)
    const r = rule orelse {
        gpa.free(url);
        note("t{d} ws connect: network error (no ws line)", .{i.serial});
        return answer(0, 0, "no ws line for this URL", "");
    };
    defer if (nrules > 1) {
        gpa.free(r.url);
        gpa.free(r.why);
    };
    if (!sched.sleepFor(r.delay_ms * ms)) {
        gpa.free(url);
        note("t{d} ws connect: canceled", .{i.serial});
        return waitStatus(false);
    }
    switch (r.what) {
        .refuse, .fail => {
            gpa.free(url);
            note("t{d} ws connect: {s} \"{s}\"", .{ i.serial, if (r.what == .refuse) "refused" else "network error", r.why });
            return answer(if (r.what == .refuse) 5 else 0, 0, r.why, "");
        },
        .accept => {},
    }
    const c = gpa.create(SimConn) catch oom();
    c.* = .{ .id = sim_next, .url = url, .max = if (max == 0) 16 << 20 else max };
    sim_next += 1;
    sim_conns.append(gpa, c) catch oom();
    sched.addConn(c.id);
    conns_held += 1;
    note("t{d} ws c{d} open", .{ i.serial, c.id });
    return answer(200, c.id, "", "");
}

fn wsReceiveReal(i: *Info, id: u64, within: ?u64) Answer {
    const deadline = if (within) |n| sched.clock() +| n * ms else 0;
    while (true) {
        const w = wsr orelse return failAnswer(stale_closed);
        const seq = sched.beginWait() orelse return waitStatus(false);
        switch (w.receive(id, .{ .task = i.id, .seq = seq })) {
            .message => |m| {
                defer w.freeMessage(m);
                return messageAnswer(m.kind, m.data);
            },
            .closed => |cl| {
                note("t{d} ws c{d} receive: closed {d}", .{ i.serial, id, cl.code });
                return closedAnswer(cl.code, cl.reason, cl.clean, cl.by);
            },
            .wait => {},
        }
        if (within != null) {
            const t_now = sched.clock();
            if (t_now >= deadline) {
                w.cancelReceive(id);
                return answer(7, 0, "", "");
            }
            sched.timerIn(deadline - t_now, seq);
        }
        pending.put(gpa, i.id, .{ .kind = .ws_receive, .op = id, .seq = seq }) catch oom();
        const ok = sched.endWait();
        const p = pending.fetchRemove(i.id).?.value;
        if (p.done) |c| {
            real.applied += 1;
            real.queue.destroy(c);
        }
        if (!ok) {
            if (wsr) |w2| w2.cancelReceive(id);
            note("t{d} ws c{d} receive: canceled", .{ i.serial, id });
            return waitStatus(false);
        }
        // Ready (or the timer): ask again.
    }
}

fn wsReceiveSim(i: *Info, id: u64, within: ?u64) Answer {
    const deadline = if (within) |n| vnow +| n * ms else 0;
    while (true) {
        const seq = sched.beginWait() orelse return waitStatus(false);
        const c = simConn(id) orelse return failAnswer(stale_closed);
        if (c.head < c.inbox.items.len) {
            const m = c.inbox.items[c.head];
            c.head += 1;
            if (c.head == c.inbox.items.len) {
                c.inbox.clearRetainingCapacity();
                c.head = 0;
            }
            defer gpa.free(m.data);
            if (m.kind == .text) note("t{d} ws c{d} receive \"{s}\"", .{ i.serial, id, m.data }) else note("t{d} ws c{d} receive binary {d} bytes", .{ i.serial, id, m.data.len });
            return messageAnswer(m.kind, m.data);
        }
        if (c.closure) |cl| {
            note("t{d} ws c{d} receive: closed {d} by {t}", .{ i.serial, id, cl.code, cl.by });
            return closedAnswer(cl.code, cl.reason, cl.clean, cl.by);
        }
        if (within != null) {
            if (vnow >= deadline) {
                note("t{d} ws c{d} receive: timed out", .{ i.serial, id });
                return answer(7, 0, "", "");
            }
            sched.timerIn(deadline - vnow, seq);
        }
        c.waiter = .{ .id = i.id, .seq = seq };
        note("t{d} ws c{d} receive: wait", .{ i.serial, id });
        const ok = sched.endWait();
        if (simConn(id)) |c2| {
            if (c2.waiter) |wt| if (wt.id == i.id) {
                c2.waiter = null;
            };
        }
        if (!ok) {
            note("t{d} ws c{d} receive: canceled", .{ i.serial, id });
            return waitStatus(false);
        }
    }
}

// ---------------------------------------------------------------- files, processes, timers, desktop (batch 3C)
//
// `Io.call!` kinds 18, 19, 30 to 47 and 50 to 56 (DESIGN.md 5.3, "Batch 3C"):
//
//   18 monotonic ms (`num`; the virtual clock in the simulation)   19 network probe (200;
//   `Io.restrict` denies it, so `WebSocket.connect!` honours a restriction)
//   30 read `text` path (`num` max bytes, 0: 256 MiB) -> body     31 atomic write `text` path, body
//   32 list `text` dir -> body `KIND\tSIZE\tMTIME_MS\tNAME\n`...   33 watch `text` path -> `num` id (owned by
//   the current scope)   34 next change of watch `num` -> text `KIND\tNAME` (c, m, r; o overflow)
//   35 chooser: `num` 0 open, 1 save, 2 directory; text `title\0default\0label\0ext,ext\0...`
//   -> 200 text path, 7 dismissed   36 the app's data directory (created)   37 delete `text`
//   38 make directory `text` (with its parents)
//   40 clipboard text -> 200 text, 7 empty   41 set clipboard `text`
//   45 open `text` in its default app (`xdg-open`)   46 notify `text` = `title\0body` (`notify-send`)
//   47 environment variable `text` -> 200 text, 7 not set
//   180 to 182 core `Notify`: post, cancel, permission (`notify.zig`)
//   48 add embedded asset: `text` name, `body` bytes (`Desktop.add_assets!`, `assets.zig`;
//   any mode, also off a task)
//   50 run: text `cwd\0program\0arg\0...`, body stdin, `num` max output -> body stdout ++ stderr,
//   `num` = exit code (low 32 bits) | stdout length << 32   51 spawn (as 50, no stdin) -> `num` id
//   (owned by the current scope)   52 read a stdout line of `num` -> body, 0 end   53 write body to
//   `num`'s stdin   54 close `num`'s stdin   55 wait for `num`'s exit -> `num` code   56 kill `num`
//
// Statuses: 200 done, 2 canceled, 4 not found (`text`), 5 denied, 6 failed (`text`), 7 empty
// or dismissed, 8 too large. Every wait is a cancellation point and releases the call's Roc
// arguments first. Real host: files and `run!` on the IO pool (hostlib/io/pool.zig), watches on `watch.zig`'s
// thread, spawned children pumped by a pool job; a canceled `run!` kills its child (SIGTERM,
// SIGKILL after 2 s). A watch or a spawned child belongs to the innermost scope of the task
// that made it (released at the scope's end like a WebSocket: the watch is removed, the child
// killed). Simulation: a virtual file system and scripted children (script lines below).
//
//     file PATH "content" | file PATH none     the virtual file system, before or after `sim` (a change wakes watches)
//     expect file PATH "content" | none        what the app wrote
//     process PROGRAM CODE "stdout" [MS]       `run!`/`spawn!` of PROGRAM: exits with CODE after MS
//                                              (each run takes the next rule; the last one stays)
//     chooser "PATH" | chooser dismiss         the next file chooser's answer
//     env NAME "value"                         an environment variable (both hosts)
//     clipboard "text" | expect clipboard "text"
//
// The real host's chooser is the window's (`os_hooks.choose`, SDL3's file dialogs); headless,
// `BOINK_CHOOSER` answers (a path, or `dismiss`). The clipboard is SDL's in a window, else a host
// buffer.

const jobs_mod = @import("hostio").pool;
const assets_mod = @import("assets.zig");
const watch_mod = @import("watch.zig");

/// Desktop services the window host provides (`oshooks_sdl.zig`); null: the headless ones.
pub const OsHooks = struct {
    /// The clipboard's text (owned by the caller, `gpa`), or null when empty.
    clipboard_get: ?*const fn () ?[]u8 = null,
    clipboard_set: ?*const fn (text: [:0]const u8) void = null,
    /// Show a file chooser; its answer is a completion to `waiter` (200 text path, 7 dismissed).
    /// False when no chooser could be shown.
    choose: ?*const fn (queue: *completion.Queue, waiter: completion.Waiter, what: u64, spec: []const u8) bool = null,
};
pub var os_hooks: OsHooks = .{};

/// EV8: the pointer effects of the handlers since the walk's last frame (`Ctx.release_pointer!`,
/// say kind 13, and `Ctx.unlock_pointer!`, say kind 14; the platform sends them as call kind 85
/// with `num` 1 and the pointer id, or `num` 2). The walk takes them at its next frame
/// (`pointer.begin`), after the update, as a browser does.
pub const PointerEffects = struct { release: [16]u64 = @splat(0), n: usize = 0, unlock: bool = false };
var pointer_effects: PointerEffects = .{};

pub fn takePointerEffects() PointerEffects {
    const fx = pointer_effects;
    pointer_effects = .{};
    return fx;
}

/// WN6: a `scroll_to!` of a handler: the selector and the target, as the platform gave them.
pub const ScrollTo = struct { sel: []u8, spec: []u8 };
var scroll_tos: std.ArrayList(ScrollTo) = .empty;
const SCROLL_TOS_MAX = 16;

fn scrollToCall(sel: []const u8, spec: []const u8) void {
    // A host with no walk takes none: the oldest call goes first.
    if (scroll_tos.items.len == SCROLL_TOS_MAX) freeScrollTo(scroll_tos.orderedRemove(0));
    scroll_tos.append(gpa, .{ .sel = gpa.dupe(u8, sel) catch oom(), .spec = gpa.dupe(u8, spec) catch oom() }) catch oom();
}

/// The oldest `scroll_to!` not taken yet (the caller frees it with `freeScrollTo`).
pub fn takeScrollTo() ?ScrollTo {
    return if (scroll_tos.items.len == 0) null else scroll_tos.orderedRemove(0);
}

pub fn freeScrollTo(r: ScrollTo) void {
    gpa.free(r.sel);
    gpa.free(r.spec);
}

/// A focus request of a handler or a task (`Ctx.focus!`): the selector, and the last match
/// in place of the first. The last request wins: one focus at a time.
pub const FocusAsk = struct { sel: []u8, last: bool };
var focus_ask: ?FocusAsk = null;

fn focusCall(sel: []const u8, which: []const u8) void {
    if (focus_ask) |old| gpa.free(old.sel);
    focus_ask = .{ .sel = gpa.dupe(u8, sel) catch oom(), .last = std.mem.eql(u8, which, "last") };
}

/// The focus request not taken yet (the caller frees `sel` with `gpa`, `freeFocusAsk`).
pub fn takeFocusAsk() ?FocusAsk {
    const r = focus_ask;
    focus_ask = null;
    return r;
}

pub fn freeFocusAsk(r: FocusAsk) void {
    gpa.free(r.sel);
}

fn pointerEffect(num: u64, text: []const u8) void {
    if (num == 2) {
        pointer_effects.unlock = true;
        return;
    }
    const id = std.fmt.parseInt(u64, text, 10) catch return;
    if (pointer_effects.n == pointer_effects.release.len) return;
    pointer_effects.release[pointer_effects.n] = id;
    pointer_effects.n += 1;
}

const TAG_WATCH: u64 = 1 << 62;
const TAG_PROC: u64 = 1 << 61;
/// An exclusive section's hold (`io.exclusive!`, `hostlib/locks.zig`).
const TAG_LOCK: u64 = 1 << 59;
/// An open database (`sqliteCall`).
const TAG_DB: u64 = 1 << 57;
const TAG_MASK: u64 = TAG_WATCH | TAG_PROC | TAG_LOCK | TAG_DB;
comptime {
    if (@popCount(TAG_MASK | TAG_MEDIA) != 5) @compileError("two tags of a scope's resources have the same bit");
}

var res_next: u64 = 1;
var pool: ?*jobs_mod.Pool = null;
var watcher: ?*watch_mod.Watcher = null;
var procs: std.ArrayList(*jobs_mod.Proc) = .empty;
/// The headless clipboard (and the simulation's).
var clip: std.ArrayList(u8) = .empty;
/// `env NAME "value"` lines (both hosts; over the process environment).
const EnvVar = struct { name: []u8, value: []u8 };
var env_vars: std.ArrayList(EnvVar) = .empty;
/// Simulation: the virtual file system, children, choosers, watches.
const SimFile = struct { path: []u8, data: []u8 };
var sim_files: std.ArrayList(SimFile) = .empty;
const SimProc = struct { program: []u8, code: i32, out: []u8, delay_ms: u64, used: bool = false };
var sim_procs: std.ArrayList(SimProc) = .empty;
var sim_choosers: std.ArrayList(?[]u8) = .empty;
const SimWatch = struct { id: u64, path: []u8, dir: bool, changes: std.ArrayList(watch_mod.Change) = .empty, waiter: ?Waker = null };
var sim_watches: std.ArrayList(*SimWatch) = .empty;
/// A spawned child in the simulation: its lines, then its exit at `exit_at` (virtual ns).
const SimSpawn = struct { id: u64, lines: std.ArrayList([]u8) = .empty, exit_at: u64, code: i32, killed: bool = false, waiters: std.ArrayList(Waker) = .empty };
var sim_spawns: std.ArrayList(*SimSpawn) = .empty;

fn poolOf() !*jobs_mod.Pool {
    if (pool) |p| return p;
    const p = try gpa.create(jobs_mod.Pool);
    p.init(gpa, &real.queue, digestOnWorker);
    pool = p;
    return p;
}

fn noWriteBack(_: []const u8, _: ?[]const u8) void {}
fn workerStoreOom(_: []const u8) noreturn {
    @panic("jobs: out of memory");
}

/// The pool's `DigestFn` (kind 81 on a worker thread): the native hosts' store streams the
/// file, with no size bound. A store of its own: the main thread's `store` is not shared. `digestFile` only reads `path`.
fn digestOnWorker(alloc: std.mem.Allocator, path: [:0]const u8, alg: []const u8, out: *[64]u8) error{ UnknownAlg, Unreadable }![]const u8 {
    var st = Store.init(.{ .gpa = alloc, .writeBack = noWriteBack, .fatal = workerStoreOom });
    const f: Store.File = .{ .id = 0, .name = &.{}, .mime = &.{}, .size = 0, .path = @constCast(path), .bytes = null };
    return st.digestFile(&f, alg, Store.DIGEST_CHUNK, out);
}

fn watcherOf() !*watch_mod.Watcher {
    if (watcher) |w| return w;
    const w = try gpa.create(watch_mod.Watcher);
    errdefer gpa.destroy(w);
    try w.init(gpa, &real.queue);
    watcher = w;
    return w;
}

/// Stop the pool, the watcher and the children (from `stopIo`, after every task ended).
fn stopRes() void {
    for (procs.items) |pr| pr.release();
    procs.clearRetainingCapacity();
    if (pool) |p| {
        p.deinit();
        gpa.destroy(p);
        pool = null;
    }
    if (watcher) |w| {
        w.deinit();
        gpa.destroy(w);
        watcher = null;
    }
}

fn deinitRes() void {
    procs.deinit(gpa);
    clip.deinit(gpa);
    for (env_vars.items) |e| {
        gpa.free(e.name);
        gpa.free(e.value);
    }
    env_vars.deinit(gpa);
    for (sim_files.items) |f| {
        gpa.free(f.path);
        gpa.free(f.data);
    }
    sim_files.deinit(gpa);
    for (sim_procs.items) |p| {
        gpa.free(p.program);
        gpa.free(p.out);
    }
    sim_procs.deinit(gpa);
    for (sim_choosers.items) |c| if (c) |s| gpa.free(s);
    sim_choosers.deinit(gpa);
    for (sim_watches.items) |w| freeSimWatch(w);
    sim_watches.deinit(gpa);
    for (sim_spawns.items) |s| freeSimSpawn(s);
    sim_spawns.deinit(gpa);
}

fn freeSimWatch(w: *SimWatch) void {
    for (w.changes.items) |c| gpa.free(c.name);
    w.changes.deinit(gpa);
    gpa.free(w.path);
    gpa.destroy(w);
}

fn freeSimSpawn(s: *SimSpawn) void {
    for (s.lines.items) |l| gpa.free(l);
    s.lines.deinit(gpa);
    s.waiters.deinit(gpa);
    gpa.destroy(s);
}

/// A scope released a watch or a child (`releaseConn` for the tagged ids).
fn releaseRes(t: *S.Task, id: u64) void {
    if (id & TAG_LOCK != 0) {
        if (locks.release(id & ~TAG_MASK)) note("t{d} lock l{d} released (scope end)", .{ t.label, id & ~TAG_MASK });
    } else if (id & TAG_DB != 0) {
        // Also after `close!`: the service ignores a database that is closed.
        if (real.sqlite) |s| s.close(null, id & ~TAG_MASK);
    } else if (id & TAG_WATCH != 0) {
        note("t{d} watch w{d} released (scope end)", .{ t.label, id & ~TAG_MASK });
        if (mode == .real) {
            if (watcher) |w| w.remove(id);
        } else for (sim_watches.items, 0..) |w, n| if (w.id == id) {
            if (w.waiter) |wk| sched.wakeIf(wk.id, wk.seq);
            _ = sim_watches.swapRemove(n);
            freeSimWatch(w);
            break;
        };
    } else {
        note("t{d} process p{d} released (scope end)", .{ t.label, id & ~TAG_MASK });
        if (mode == .real) {
            for (procs.items, 0..) |pr, n| if (pr.id == id) {
                _ = procs.swapRemove(n);
                pr.release();
                break;
            };
        } else for (sim_spawns.items, 0..) |s, n| if (s.id == id) {
            for (s.waiters.items) |wk| sched.wakeIf(wk.id, wk.seq);
            _ = sim_spawns.swapRemove(n);
            freeSimSpawn(s);
            break;
        };
    }
    // Waits of other tasks on this id (a handle kept in the model) ask again and end.
    var it = pending.iterator();
    while (it.next()) |e| if ((e.value_ptr.kind == .watch or e.value_ptr.kind == .proc_read or e.value_ptr.kind == .proc_wait) and e.value_ptr.op == id) sched.wakeIf(e.key_ptr.*, e.value_ptr.seq);
}

/// The value of an environment variable: `env` lines first, then the process's.
fn envValue(name: []const u8) ?[]const u8 {
    for (env_vars.items) |e| if (std.mem.eql(u8, e.name, name)) return e.value;
    if (mode == .sim) return null;
    var buf: [256]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{name}, 0) catch return null;
    return if (std.c.getenv(z.ptr)) |v| std.mem.span(v) else null;
}

/// `$XDG_DATA_HOME/<app>` (or `~/.local/share/<app>`; macOS `~/Library/Application Support/<app>`; Windows
/// `%LOCALAPPDATA%\<app>`); `<app>` is `BOINK_APP_NAME` or the
/// executable's name.
fn dataDir(buf: []u8) ![]const u8 {
    if (mode == .sim) return "/sim/data";
    return userDataDir(buf, &envValue);
}

fn processEnv(name: []const u8) ?[]const u8 {
    var buf: [256]u8 = undefined;
    const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{name}, 0) catch return null;
    return if (std.c.getenv(z.ptr)) |v| std.mem.span(v) else null;
}

/// `dataDir` with the variables that `lookup` gives: the saves of `libboink_media` are files of the
/// user also in the simulation.
fn userDataDir(buf: []u8, lookup: *const fn ([]const u8) ?[]const u8) ![]const u8 {
    return userDir(buf, lookup, "XDG_DATA_HOME", os.data_home);
}

/// `$<xdg>/<app>`, or `<home>/<app>` under `$HOME`; it is made when it is missing.
fn userDir(buf: []u8, lookup: *const fn ([]const u8) ?[]const u8, xdg: []const u8, comptime home: []const u8) ![]const u8 {
    var nbuf: [1024]u8 = undefined;
    const app = if (lookup("BOINK_APP_NAME")) |n| n else blk: {
        const full = os.selfExe(&nbuf) orelse break :blk "boink-app";
        break :blk os.baseName(full);
    };
    const xdg_dir = if (os.xdg) lookup(xdg) else null;
    const dir = if (os.is_windows) os.appDir(buf, app, false) orelse return error.NoHome else if (xdg_dir) |x| try std.fmt.bufPrintSentinel(buf, "{s}/{s}", .{ x, app }, 0) else if (lookup("HOME")) |h| try std.fmt.bufPrintSentinel(buf, "{s}/" ++ home ++ "/{s}", .{ h, app }, 0) else return error.NoHome;
    if (jobs_mod.mkdirAll(dir)) |_| return error.CannotCreate;
    return dir;
}

/// Fields of a `\0`-separated argument text.
fn fields(text: []const u8, buf: [][]const u8) [][]const u8 {
    var n: usize = 0;
    var it = std.mem.splitScalar(u8, text, 0);
    while (it.next()) |f| {
        if (n == buf.len) break;
        buf[n] = f;
        n += 1;
    }
    return buf[0..n];
}

fn resCall(i: *Info, kind: u32, num: u64, a: *Args) Answer {
    return switch (kind) {
        30, 31, 32, 37, 38 => fileCall(i, kind, num, a),
        33 => watchOpen(i, a),
        34 => watchNext(i, num, a),
        35 => chooser(i, num, a),
        36 => blk: {
            var buf: [4096]u8 = undefined;
            const d = dataDir(&buf) catch |e| break :blk answer(6, 0, @errorName(e), "");
            break :blk answer(200, 0, d, "");
        },
        40 => blk: {
            if (mode == .real) if (os_hooks.clipboard_get) |g| {
                const t = g() orelse break :blk answer(7, 0, "", "");
                defer gpa.free(t);
                break :blk answer(200, 0, t, "");
            };
            break :blk if (clip.items.len == 0) answer(7, 0, "", "") else answer(200, 0, clip.items, "");
        },
        41 => blk: {
            if (i.canceled) break :blk answer(200, 0, "", "");
            note("t{d} clipboard set", .{i.serial});
            if (mode == .real) if (os_hooks.clipboard_set) |s| {
                const z = gpa.dupeSentinel(u8, a.text(), 0) catch oom();
                defer gpa.free(z);
                s(z);
                break :blk answer(200, 0, "", "");
            };
            clip.clearRetainingCapacity();
            clip.appendSlice(gpa, a.text()) catch oom();
            break :blk answer(200, 0, "", "");
        },
        45, 46 => launch(i, kind, a),
        47 => if (envValue(a.text())) |v| answer(200, 0, v, "") else answer(7, 0, "", ""),
        50 => runCall(i, num, a),
        51 => spawnCall(i, a),
        52, 55 => procWait(i, kind, num, a),
        53, 54, 56 => procCtl(i, kind, num, a),
        else => answer(3, 0, "not on dvui", ""),
    };
}

fn sqliteService() error{OutOfMemory}!*sqlite.Service {
    if (real.sqlite) |s| return s;
    const s = try gpa.create(sqlite.Service);
    s.* = sqlite.Service.init(gpa, &real.queue, .{ .library = sqliteLibrary() });
    real.sqlite = s;
    return s;
}

var sqlite_path: [4200]u8 = undefined;

/// `libboink_sqlite` from `$BOINK_SQLITE_LIB`, else beside the program. Null on macOS: the
/// library of the system (hostlib/sqlite `c.zig`). `boink build` finds the file name in the
/// program of an app that uses `Sqlite` (media.zig).
fn sqliteLibrary() ?[*:0]const u8 {
    if (builtin.os.tag.isDarwin()) return null;
    if (std.c.getenv("BOINK_SQLITE_LIB")) |p| return p;
    var exe: [4096]u8 = undefined;
    const self = os.selfExe(&exe) orelse return null;
    const dir = std.fs.path.dirname(self) orelse return null;
    const name = if (builtin.os.tag == .windows) "\\boink_sqlite.dll" else "/libboink_sqlite.so";
    const path = std.fmt.bufPrintSentinel(&sqlite_path, "{s}{s}", .{ dir, name }, 0) catch return null;
    return path.ptr;
}

/// The task `owner` was canceled or ended (hostlib/sqlite `release`).
fn sqliteRelease(owner: TaskId) void {
    if (mode == .real) if (real.sqlite) |s| s.release(owner);
}

/// Kinds 220 to 226 (core `Sqlite`): `num` the database (220: the picked file), `text` and
/// `body` as core `Sqlite` sends them. Releases `a`.
fn sqliteCall(i: *Info, kind: u32, num: u64, a: *Args) Answer {
    defer a.release();
    if (mode != .real) return answer(3, 0, "SQLite: not in the simulation (the spec step `real` has it)", "");
    const s = sqliteService() catch return answer(6, 0, "failed\tout of memory", "");
    // A close also runs for a canceled task (its defers), and nothing waits for it.
    if (kind == 226) {
        s.close(null, num);
        return answer(200, 0, "", "");
    }
    if (i.canceled) return canceledAnswer();

    var path_buf: [4200]u8 = undefined;
    var place: sqlite.Place = .memory;
    if (kind == 220 and !std.mem.eql(u8, a.text(), "memory")) {
        if (std.mem.eql(u8, a.text(), "picked")) {
            const f = store.find(num) orelse return answer(4, 0, "", "");
            if (f.bytes != null) return answer(6, 0, "failed\ta spec's file is not on the disk", "");
            place = .{ .file = f.path };
        } else {
            const name = dataName(a.text()) orelse return answer(6, 0, "failed\tAppData takes a file name, not a path", "");
            var dir_buf: [4096]u8 = undefined;
            const dir = dataDir(&dir_buf) catch |e| return answer(6, 0, @errorName(e), "");
            const path = std.fmt.bufPrint(&path_buf, "{s}/{s}", .{ dir, name }) catch return answer(6, 0, "failed\tthe file name is too long", "");
            place = .{ .file = path };
        }
    }

    const seq = sched.beginWait() orelse return waitStatus(false);
    const waiter: completion.Waiter = .{ .task = i.id, .seq = seq };
    pending.put(gpa, i.id, .{ .kind = .sqlite, .seq = seq }) catch oom();
    switch (kind) {
        220 => {
            // The scope owns it from here, so a canceled open closes it too.
            const db = s.open(waiter, place);
            if (db != 0) sched.addConn(TAG_DB | db);
        },
        221 => _ = s.exec(waiter, num, a.text(), a.body()),
        222 => _ = s.query(waiter, num, a.text(), a.body()),
        223 => _ = s.next(waiter, num, std.fmt.parseInt(u64, a.text(), 10) catch 0),
        224 => _ = s.begin(waiter, num),
        225 => _ = s.end(waiter, num, std.mem.eql(u8, a.text(), "commit")),
        else => unreachable,
    }
    a.release();
    // A canceled wait needs no `cancel` here: `onCancel` released the task.
    const c = awaitCompletion(i) orelse return waitStatus(false);
    defer real.queue.destroy(c);
    note("t{d} sqlite {d}: {d}", .{ i.serial, kind, c.status });
    return answer(c.status, c.num, c.text, c.body);
}

/// NAME of `data\tNAME`, if it names a file of the data folder and cannot leave it.
fn dataName(text: []const u8) ?[]const u8 {
    const prefix = "data\t";
    if (!std.mem.startsWith(u8, text, prefix)) return null;
    const name = text[prefix.len..];
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return null;
    if (std.mem.indexOfAny(u8, name, "/\\\x00") != null) return null;
    return name;
}

/// Submit a job and wait for its completion (real host). Takes the job; releases `a`.
fn jobWait(i: *Info, j: *jobs_mod.Job, a: *Args, what: []const u8) Answer {
    return jobWaitAs(i, j, a, what, null);
}

/// `jobWait`; a 200 answers `ok_text` with no body when it is given (a save: where it went).
fn jobWaitAs(i: *Info, j: *jobs_mod.Job, a: *Args, what: []const u8, ok_text: ?[]const u8) Answer {
    a.release();
    const p = poolOf() catch |e| {
        gpa.destroy(j);
        return answer(6, 0, @errorName(e), "");
    };
    if (j.kind == .run) {
        j.wake = os.EventFd.init() catch null;
    }
    const seq = sched.beginWait() orelse {
        p.freeJob(j);
        return waitStatus(false);
    };
    j.waiter = .{ .task = i.id, .seq = seq };
    const id = p.submit(j) catch |e| {
        p.freeJob(j);
        return answer(6, 0, @errorName(e), "");
    };
    pending.put(gpa, i.id, .{ .kind = .job, .op = id, .seq = seq }) catch oom();
    const c = awaitCompletion(i) orelse {
        note("t{d} {s}: canceled", .{ i.serial, what });
        return waitStatus(false);
    };
    defer real.queue.destroy(c);
    note("t{d} {s}: {d}", .{ i.serial, what, c.status });
    if (c.status == 200) if (ok_text) |t| return answer(200, 0, t, "");
    return answer(c.status, c.num, c.text, c.body);
}

fn newJob(kind: jobs_mod.Kind, path: []const u8, body: []const u8, max: u64) *jobs_mod.Job {
    const j = gpa.create(jobs_mod.Job) catch oom();
    j.* = .{ .waiter = .{ .task = 0, .seq = 0 }, .kind = kind, .max = max };
    if (path.len > 0) j.path = gpa.dupeSentinel(u8, path, 0) catch oom();
    if (body.len > 0) j.body = gpa.dupe(u8, body) catch oom();
    return j;
}

fn simFile(path: []const u8) ?*SimFile {
    for (sim_files.items) |*f| if (std.mem.eql(u8, f.path, path)) return f;
    return null;
}

/// Simulation: a file changed (`c` created, `m` modified, `r` removed): wake the watches.
fn simChanged(path: []const u8, kind: u8) void {
    for (sim_watches.items) |w| {
        const name: ?[]const u8 = if (w.dir) blk: {
            if (path.len > w.path.len and std.mem.startsWith(u8, path, w.path) and path[w.path.len] == '/' and std.mem.indexOfScalar(u8, path[w.path.len + 1 ..], '/') == null) break :blk path[w.path.len + 1 ..];
            break :blk null;
        } else if (std.mem.eql(u8, path, w.path)) path[(std.mem.lastIndexOfScalar(u8, path, '/') orelse 0) + @intFromBool(std.mem.indexOfScalar(u8, path, '/') != null) ..] else null;
        const nm = name orelse continue;
        w.changes.append(gpa, .{ .kind = kind, .name = gpa.dupe(u8, nm) catch oom() }) catch oom();
        if (w.waiter) |wk| {
            w.waiter = null;
            sched.wakeIf(wk.id, wk.seq);
        }
    }
}

fn simSetFile(path: []const u8, data: ?[]const u8) void {
    if (simFile(path)) |f| {
        if (data) |d| {
            gpa.free(f.data);
            f.data = gpa.dupe(u8, d) catch oom();
            simChanged(path, 'm');
        } else {
            gpa.free(f.path);
            gpa.free(f.data);
            const n = (@intFromPtr(f) - @intFromPtr(sim_files.items.ptr)) / @sizeOf(SimFile);
            _ = sim_files.orderedRemove(n);
            simChanged(path, 'r');
        }
    } else if (data) |d| {
        sim_files.append(gpa, .{ .path = gpa.dupe(u8, path) catch oom(), .data = gpa.dupe(u8, d) catch oom() }) catch oom();
        simChanged(path, 'c');
    }
}

/// Kinds 30, 31, 32, 37, 38.
fn fileCall(i: *Info, kind: u32, num: u64, a: *Args) Answer {
    const what: []const u8 = switch (kind) {
        30 => "read",
        31 => "write",
        32 => "list",
        37 => "delete",
        else => "mkdir",
    };
    if (mode == .real) {
        note("t{d} file {s} {s}", .{ i.serial, what, a.text() });
        if (i.canceled) {
            a.release();
            return canceledAnswer();
        }
        const jk: jobs_mod.Kind = switch (kind) {
            30 => .read,
            31 => .write,
            32 => .list,
            37 => .delete,
            else => .mkdir,
        };
        return jobWait(i, newJob(jk, a.text(), if (kind == 31) a.body() else "", num), a, what);
    }
    // Simulation: the virtual file system, answered after 0 virtual ms (a cancellation point).
    const path = gpa.dupe(u8, a.text()) catch oom();
    defer gpa.free(path);
    const body = gpa.dupe(u8, a.body()) catch oom();
    defer gpa.free(body);
    a.release();
    note("t{d} file {s} {s}", .{ i.serial, what, path });
    if (!sched.sleepFor(0)) {
        note("t{d} file {s}: canceled", .{ i.serial, what });
        return waitStatus(false);
    }
    switch (kind) {
        30 => {
            const f = simFile(path) orelse return answer(4, 0, path, "");
            if (num != 0 and f.data.len > num) return answer(8, num, "", "");
            return answer(200, f.data.len, "", f.data);
        },
        31 => {
            simSetFile(path, body);
            return answer(200, body.len, "", "");
        },
        32 => {
            var out: std.ArrayList(u8) = .empty;
            defer out.deinit(gpa);
            var names: std.ArrayList([]const u8) = .empty;
            defer names.deinit(gpa);
            for (sim_files.items) |f| {
                if (f.path.len > path.len and std.mem.startsWith(u8, f.path, path) and f.path[path.len] == '/') {
                    const rest = f.path[path.len + 1 ..];
                    const top = rest[0 .. std.mem.indexOfScalar(u8, rest, '/') orelse rest.len];
                    var seen = false;
                    for (names.items) |nm| if (std.mem.eql(u8, nm, top)) {
                        seen = true;
                    };
                    if (!seen) names.append(gpa, top) catch oom();
                }
            }
            if (names.items.len == 0) return answer(4, 0, path, "");
            std.mem.sort([]const u8, names.items, {}, struct {
                fn lt(_: void, x: []const u8, y: []const u8) bool {
                    return std.mem.order(u8, x, y) == .lt;
                }
            }.lt);
            for (names.items) |nm| {
                var full_buf: [4096]u8 = undefined;
                const full = std.fmt.bufPrint(&full_buf, "{s}/{s}", .{ path, nm }) catch nm;
                if (simFile(full)) |f| out.print(gpa, "f\t{d}\t0\t{s}\n", .{ f.data.len, nm }) catch oom() else out.print(gpa, "d\t0\t0\t{s}\n", .{nm}) catch oom();
            }
            return answer(200, names.items.len, "", out.items);
        },
        37 => {
            if (simFile(path) == null) return answer(4, 0, path, "");
            simSetFile(path, null);
            return answer(200, 0, "", "");
        },
        else => return answer(200, 0, "", ""),
    }
}

/// Kind 33: watch a path; the watch belongs to the innermost scope of the task.
fn watchOpen(i: *Info, a: *Args) Answer {
    if (i.canceled) return answer(2, 0, "", "");
    const id = TAG_WATCH | res_next;
    res_next += 1;
    if (mode == .real) {
        const w = watcherOf() catch |e| return answer(6, 0, @errorName(e), "");
        const z = gpa.dupeSentinel(u8, a.text(), 0) catch oom();
        defer gpa.free(z);
        if (w.add(id, z)) |e| return answer(switch (e) {
            .NOENT, .NOTDIR => 4,
            .ACCES, .PERM => 5,
            else => 6,
        }, 0, if (e == .NOENT or e == .ACCES) a.text() else @tagName(e), "");
    } else {
        const p = a.text();
        const is_dir = simFile(p) == null;
        if (is_dir) {
            var any = false;
            for (sim_files.items) |f| if (f.path.len > p.len and std.mem.startsWith(u8, f.path, p) and f.path[p.len] == '/') {
                any = true;
            };
            if (!any) return answer(4, 0, p, "");
        }
        const w = gpa.create(SimWatch) catch oom();
        w.* = .{ .id = id, .path = gpa.dupe(u8, p) catch oom(), .dir = is_dir };
        sim_watches.append(gpa, w) catch oom();
    }
    sched.addConn(id);
    note("t{d} watch w{d} {s}", .{ i.serial, id & ~TAG_MASK, a.text() });
    return answer(200, id, "", "");
}

fn changeAnswer(c: watch_mod.Change) Answer {
    var buf: [4200]u8 = undefined;
    const t = std.fmt.bufPrint(&buf, "{c}\t{s}", .{ c.kind, c.name }) catch "o\t";
    return answer(200, 0, t, "");
}

/// Kind 34: the next change of watch `id` (a receive-type wait).
fn watchNext(i: *Info, id: u64, a: *Args) Answer {
    a.release();
    if (mode == .sim) {
        while (true) {
            var w: ?*SimWatch = null;
            for (sim_watches.items) |x| if (x.id == id) {
                w = x;
            };
            const sw = w orelse return answer(3, 0, "", "");
            if (sw.changes.items.len > 0) {
                const c = sw.changes.orderedRemove(0);
                defer gpa.free(c.name);
                note("t{d} watch w{d}: {c} {s}", .{ i.serial, id & ~TAG_MASK, c.kind, c.name });
                return changeAnswer(c);
            }
            const seq = sched.beginWait() orelse return waitStatus(false);
            sw.waiter = .{ .id = i.id, .seq = seq };
            note("t{d} watch w{d}: wait", .{ i.serial, id & ~TAG_MASK });
            if (!sched.endWait()) {
                for (sim_watches.items) |x| if (x.id == id) {
                    x.waiter = null;
                };
                note("t{d} watch w{d}: canceled", .{ i.serial, id & ~TAG_MASK });
                return waitStatus(false);
            }
        }
    }
    const w = watcher orelse return answer(3, 0, "", "");
    while (true) {
        const seq = sched.beginWait() orelse return waitStatus(false);
        switch (w.next(id, .{ .task = i.id, .seq = seq })) {
            .change => |c| {
                defer gpa.free(c.name);
                note("t{d} watch w{d}: {c} {s}", .{ i.serial, id & ~TAG_MASK, c.kind, c.name });
                return changeAnswer(c);
            },
            .overflow => return answer(200, 0, "o\t", ""),
            .gone => return answer(3, 0, "", ""),
            .wait => {},
        }
        pending.put(gpa, i.id, .{ .kind = .watch, .op = id, .seq = seq }) catch oom();
        const ok = sched.endWait();
        const p = pending.fetchRemove(i.id).?.value;
        if (p.done) |c| real.queue.destroy(c);
        if (!ok) {
            w.dropWaiter(id);
            return waitStatus(false);
        }
    }
}

/// Kind 35: a file chooser.
fn chooser(i: *Info, what: u64, a: *Args) Answer {
    if (mode == .sim) {
        a.release();
        note("t{d} chooser", .{i.serial});
        if (!sched.sleepFor(0)) return waitStatus(false);
        if (sim_choosers.items.len == 0) return answer(6, 0, "no chooser answer in the script", "");
        const c = sim_choosers.orderedRemove(0);
        if (c) |p| {
            defer gpa.free(p);
            note("t{d} chooser: {s}", .{ i.serial, p });
            return answer(200, 0, p, "");
        }
        note("t{d} chooser: dismissed", .{i.serial});
        return answer(7, 0, "", "");
    }
    if (os_hooks.choose) |choose| {
        if (i.canceled) {
            a.release();
            return canceledAnswer();
        }
        const spec = gpa.dupe(u8, a.text()) catch oom();
        defer gpa.free(spec);
        a.release();
        const seq = sched.beginWait() orelse return waitStatus(false);
        if (!choose(&real.queue, .{ .task = i.id, .seq = seq }, what, spec)) return answer(6, 0, "no file chooser", "");
        pending.put(gpa, i.id, .{ .kind = .chooser, .seq = seq }) catch oom();
        const c = awaitCompletion(i) orelse return waitStatus(false);
        defer real.queue.destroy(c);
        return answer(c.status, 0, c.text, "");
    }
    a.release();
    const ans = envValue("BOINK_CHOOSER") orelse return answer(6, 0, "no file chooser (headless: set BOINK_CHOOSER)", "");
    if (std.mem.eql(u8, ans, "dismiss")) return answer(7, 0, "", "");
    return answer(200, 0, ans, "");
}

// ---------------------------------------------------------------- storage and picked files (ST1b)
//
// Kinds 70 to 73 (storage) and 80 to 84 (picked files) of core `Ctx` and `Io` (DESIGN.md 5.3,
// docs/BOINK_SPECS.md 6.13): the native hosts' store (hostlib/store.zig) with the web's rules
// (ST1 Q7, the store's since MC7): `num` 0 the local area, any other `num` the session area;
// 83 of an unknown handle answers 4; a digest (81) streams the whole file, with no size bound
// (`Store.digestFile`); and here a canceled task's set, remove or save answers 2 and changes
// nothing.
//
//   70 get `text` key -> 200 text, 7 missing   71 set `text` key, body value   72 remove `text`
//   73 keys -> body, one key a line, byte order
//   80 read handle `num`, `text` "" whole (8 over 256 MiB, `num` the size) or `START\tLEN`
//   81 digest of handle `num`, `text` the algorithm (SHA-1 ... SHA-512; 6 another), or
//   `ALG\tSTART\tLEN` for a part
//   82 save: `num` 0 the body, else a copy of handle `num`; `text` the suggested name ->
//   200 text where, 7 dismissed   83 release handle `num`   84 URL of handle `num`
//   (`file://PATH`; a spec's file `file://<spec>/NAME`). 4: no such handle.
//
// The local area is kept in `<dataDir>/boink-storage.json` (one JSON object of strings, keys
// sorted; shared with the desktop host's build of the same app): read at the first storage
// call, written after each turn that changed it (atomic, on the job pool, one write at a
// time, the newest wins) and at the exit. A file that does not parse is renamed
// `boink-storage.json.bad` (a line on standard error and in the log) and the area starts
// empty. The simulation and the spec hosts keep the store in memory.
//
// Picked files get handles from a file button (`Dvui.file_button`: the window's chooser of
// several files, `what` 3; headless, `BOINK_CHOOSER`), a drop on an `on_picked` node
// (`widgets.dropFiles`) or a spec's `files` and `drop` steps (`specsteps.zig`, the setup's
// bytes). They answer the node's `picked` event (`Ctx.picked`): the refused count, then a
// line `ID\tSIZE\tMIME\tNAME` per file. Real reads, digests and saves run on the job pool;
// the simulation's and a spec's (bytes) at once; a spec records its saves (`expect-saved`).

const Store = @import("store");

/// The spec hosts (`main_spec.zig`, `main_walk_spec.zig`): the setup's storage and files,
/// recorded saves, no storage file. The release hosts do not compile those paths.
const spec_host = @hasDecl(@import("root"), "spec_steps");

var store: Store = .init(.{ .gpa = gpa, .writeBack = storeChanged, .fatal = storeFatal });

/// The local area's file (real mode, not a spec host).
const StoreFile = struct {
    /// The first storage call read it (or found there is none to read).
    loaded: bool = false,
    path: ?[:0]u8 = null,
    /// Changed since the last write started.
    dirty: bool = false,
    /// A write job runs.
    writing: bool = false,
    serial: u64 = 0,
    /// The tasks that wait for the next write to end (a changed area, answered after the
    /// write), and those of the write that runs now.
    waiters: std.ArrayList(completion.Waiter) = .empty,
    flight: std.ArrayList(completion.Waiter) = .empty,
    /// ST9: the watcher thread (see `storeWatchMain`), its stop flag and the signal that
    /// ends its sleep.
    watcher: ?std.Thread = null,
    watch_stop: std.atomic.Value(bool) = .init(false),
    wake: completion.Signal = .{},
    /// The file's signature before the first read (the watcher's first `last`).
    first_sig: StoreSig = .{},
    /// The file moved since the last compare with the area.
    check: bool = false,
    /// The keys another process changed, not yet fired (owned).
    external: std.ArrayList([]u8) = .empty,
};
var store_file: StoreFile = .{};

/// ST9: how often the watcher looks at the file (ms): one `stat` each.
const STORE_WATCH_MS = 200;

/// The completion waiters of the storage file's writes and of a file button's chooser
/// (no task waits for them; task ids are smaller).
const STORE_TASK: u64 = std.math.maxInt(u64);
const PICK_TASK: u64 = std.math.maxInt(u64) - 1;
/// The watcher's note that the storage file moved (ST9).
const WATCH_TASK: u64 = std.math.maxInt(u64) - 2;

fn storeChanged(_: []const u8, _: ?[]const u8) void {
    if (store_file.path != null) store_file.dirty = true;
}

fn storeFatal(msg: []const u8) noreturn {
    guard.fatal(msg);
}

/// A line on standard error and in the log (a storage problem).
fn storeLog(comptime fmt: []const u8, args: anytype) void {
    var buf: [1024]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "[host] storage: " ++ fmt, args) catch "[host] storage: (line too long)";
    std.debug.print("{s}\n", .{line});
    applog.line(line);
}

/// Read the storage file into the local area (once, at the first storage call; real mode).
fn storeLoad() void {
    if (store_file.loaded) return;
    store_file.loaded = true;
    if (spec_host or mode != .real) return;
    var buf: [4096]u8 = undefined;
    const dir = dataDir(&buf) catch |e| return storeLog("no data directory ({s}): the local storage is not kept", .{@errorName(e)});
    const path = std.fmt.allocPrintSentinel(gpa, "{s}/boink-storage.json", .{dir}, 0) catch oom();
    store_file.path = path;
    // The watcher starts from the file as it was before this read, so a write between the
    // read and the thread's first look is not missed.
    const first = storeSig(path);
    defer storeWatchStart(first);
    const rc = sys.openat(sys.AT.FDCWD, path.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (sys.errno(rc) == .NOENT) return;
    if (sys.errno(rc) != .SUCCESS) return storeLog("cannot read {s} ({s})", .{ path, @tagName(sys.errno(rc)) });
    const fd: i32 = @intCast(rc);
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var chunk: [64 * 1024]u8 = undefined;
    while (true) {
        const n = sys.read(fd, &chunk, chunk.len);
        if (sys.errno(n) != .SUCCESS or n == 0) break;
        text.appendSlice(gpa, chunk[0..n]) catch oom();
    }
    _ = sys.close(fd);
    var parsed = std.json.parseFromSlice(std.json.ArrayHashMap([]const u8), gpa, text.items, .{}) catch {
        var bad_buf: [4200]u8 = undefined;
        const bad = std.fmt.bufPrintSentinel(&bad_buf, "{s}.bad", .{path}, 0) catch return;
        _ = sys.renameat(sys.AT.FDCWD, path.ptr, sys.AT.FDCWD, bad.ptr);
        return storeLog("{s} is not a JSON object of strings: renamed to {s}; the local storage starts empty", .{ path, bad });
    };
    defer parsed.deinit();
    var it = parsed.value.map.iterator();
    while (it.next()) |e| store.put(0, e.key_ptr.*, e.value_ptr.*);
}

// ST9: other windows and processes. The file is the shared state; a thread looks at its
// signature (inode, size, mtime: a write is a rename, so the inode moves too) every
// `STORE_WATCH_MS` from the first storage call and posts `WATCH_TASK` to the completion queue
// (which wakes the loop) when it moved. A poll costs no inotify instance (a per-user limit
// the app shares with every other program, as `watch.zig` notes) and is correct on a
// network disk or a container mount. The loop then reads the file and compares it with the
// area (`storeCompare`): the keys whose value differs fire the `storage` subscriptions of
// `0\tKEY` (`realStorage`). The process's own writes leave the file equal to the area, so
// they change no key and fire nothing; while a write waits or runs the compare waits too,
// so the area's newer values are not taken for another process's.

const StoreSig = struct { exists: bool = false, ino: u64 = 0, size: u64 = 0, mtime_ns: i128 = 0 };

fn storeSig(path: [:0]const u8) StoreSig {
    var st: os.Stat = undefined;
    const rc = os.statAt(sys.AT.FDCWD, path.ptr, true, &st);
    if (sys.errno(rc) != .SUCCESS) return .{};
    return .{ .exists = true, .ino = st.ino, .size = st.size, .mtime_ns = st.mtime_ns };
}

fn storeWatchMain() void {
    const path = store_file.path orelse return;
    var last = store_file.first_sig;
    while (!store_file.watch_stop.load(.acquire)) {
        const seen = store_file.wake.current();
        store_file.wake.wait(seen, STORE_WATCH_MS * ms);
        if (store_file.watch_stop.load(.acquire)) return;
        const now = storeSig(path);
        if (!std.meta.eql(now, last)) {
            last = now;
            real.queue.postOrStatus(.{ .task = WATCH_TASK, .seq = 0 }, 200, 0, "", "");
        }
    }
}

fn storeWatchStart(first: StoreSig) void {
    const path = store_file.path orelse return;
    store_file.first_sig = first;
    store_file.watcher = std.Thread.spawn(.{ .stack_size = 1 << 20 }, storeWatchMain, .{}) catch |e| {
        storeLog("cannot watch {s} for other processes' writes ({s})", .{ path, @errorName(e) });
        return;
    };
}

/// The quit: end the watcher and wait for its thread.
fn storeWatchStop() void {
    const t = store_file.watcher orelse return;
    store_file.watch_stop.store(true, .release);
    store_file.wake.notify();
    t.join();
    store_file.watcher = null;
}

/// The watcher saw the file move (`drain`).
fn storeExternal() void {
    store_file.check = true;
    storeCompare();
}

/// Take the file's state into the area when a note says it moved and no write of ours waits
/// or runs; the keys that differ are kept for `realStorage`. A file that is not an object of
/// strings changes nothing (the next start renames it); a missing file is an empty area.
fn storeCompare() void {
    if (!store_file.check or store_file.dirty or store_file.writing) return;
    const path = store_file.path orelse return;
    store_file.check = false;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    const rc = sys.openat(sys.AT.FDCWD, path.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (sys.errno(rc) == .SUCCESS) {
        const fd: i32 = @intCast(rc);
        var chunk: [64 * 1024]u8 = undefined;
        while (true) {
            const n = sys.read(fd, &chunk, chunk.len);
            if (sys.errno(n) != .SUCCESS or n == 0) break;
            text.appendSlice(gpa, chunk[0..n]) catch oom();
        }
        _ = sys.close(fd);
    } else if (sys.errno(rc) != .NOENT) return;
    const body: []const u8 = if (text.items.len == 0 and sys.errno(rc) == .NOENT) "{}" else text.items;
    var parsed = std.json.parseFromSlice(std.json.ArrayHashMap([]const u8), gpa, body, .{}) catch return;
    defer parsed.deinit();
    store.adopt(parsed.value.map.keys(), parsed.value.map.values(), &store_file.external);
}

/// The window loop and the script's turns: fire the `storage` subscriptions of the keys
/// another process changed (`storeCompare`), in each window.
fn realStorage() void {
    if (store_file.external.items.len == 0) return;
    const ext_keys = store_file.external.toOwnedSlice(gpa) catch oom();
    defer {
        for (ext_keys) |k| gpa.free(k);
        gpa.free(ext_keys);
    }
    const t = tree orelse return;
    for (ext_keys) |key| {
        const arg = std.fmt.allocPrint(gpa, "0\t{s}", .{key}) catch oom();
        defer gpa.free(arg);
        var nodes: std.ArrayList(u32) = .empty;
        defer nodes.deinit(gpa);
        t.select("storage", &nodes);
        // The subscriptions first: a handler may unmount others (their block is then gone).
        const Hit = struct { block: u64, index: u32 };
        var hits: std.ArrayList(Hit) = .empty;
        defer hits.deinit(gpa);
        for (nodes.items) |h| {
            const rec = t.subs.get(.{ .block = t.node(h).sub_block, .index = t.node(h).sub_index }) orelse continue;
            if (std.mem.eql(u8, rec.arg, arg)) hits.append(gpa, .{ .block = t.node(h).sub_block, .index = t.node(h).sub_index }) catch oom();
        }
        for (hits.items) |s| {
            if (!E.fire(s.block, s.index, "")) continue;
            note("storage {s}: changed by another process", .{key});
            law();
        }
    }
    if (E.epoch() != woke_epoch) afterWrite();
}

/// The local area as the storage file keeps it: a JSON object, keys sorted. Owned.
fn storeJson() []u8 {
    const keys_text = store.keysText(0);
    defer gpa.free(keys_text);
    var out: std.ArrayList(u8) = .empty;
    out.append(gpa, '{') catch oom();
    var it = std.mem.splitScalar(u8, keys_text, '\n');
    var first = true;
    while (it.next()) |k| {
        const v = store.get(0, k) orelse continue;
        out.appendSlice(gpa, if (first) "\n  " else ",\n  ") catch oom();
        first = false;
        jsonString(&out, k);
        out.appendSlice(gpa, ": ") catch oom();
        jsonString(&out, v);
    }
    out.appendSlice(gpa, if (first) "}\n" else "\n}\n") catch oom();
    return out.toOwnedSlice(gpa) catch oom();
}

fn jsonString(out: *std.ArrayList(u8), text: []const u8) void {
    out.append(gpa, '"') catch oom();
    for (text) |ch| switch (ch) {
        '"' => out.appendSlice(gpa, "\\\"") catch oom(),
        '\\' => out.appendSlice(gpa, "\\\\") catch oom(),
        '\n' => out.appendSlice(gpa, "\\n") catch oom(),
        '\r' => out.appendSlice(gpa, "\\r") catch oom(),
        '\t' => out.appendSlice(gpa, "\\t") catch oom(),
        0...8, 11, 12, 14...0x1f, 0x7f => out.print(gpa, "\\u{x:0>4}", .{ch}) catch oom(),
        else => out.append(gpa, ch) catch oom(),
    };
    out.append(gpa, '"') catch oom();
}

/// After a turn of the real host: a changed local area goes to the job pool as one atomic
/// write, unless a write runs (its end starts the next one).
fn storeTurnEnd() void {
    if (!store_file.dirty or store_file.writing) return storeCompare();
    const path = store_file.path orelse return;
    const p = poolOf() catch |e| return storeLog("no job pool ({s})", .{@errorName(e)});
    const body = storeJson();
    defer gpa.free(body);
    const j = newJob(.write, path, body, 0);
    j.waiter = .{ .task = STORE_TASK, .seq = 0 };
    _ = p.submit(j) catch |e| {
        p.freeJob(j);
        return storeLog("the write of {s} was not started ({s})", .{ path, @errorName(e) });
    };
    store_file.dirty = false;
    store_file.writing = true;
    store_file.flight.appendSlice(gpa, store_file.waiters.items) catch oom();
    store_file.waiters.clearRetainingCapacity();
}

fn storeWritten(c: *completion.Completion) void {
    store_file.writing = false;
    defer storeCompare();
    // A write canceled at the exit: the flush writes the area.
    if (c.status == 2) store_file.dirty = true else if (c.status != 200) storeLog("the write of {s} failed ({s})", .{ store_file.path orelse "", c.text });
    // The tasks that waited for this write: 200, 8 when the disk is full or over its quota,
    // else 6 with the reason (a write canceled at the exit leaves them to their own end).
    if (c.status != 2) {
        const st: u16 = if (c.status == 200) 200 else if (std.mem.indexOf(u8, c.text, "NoSpaceLeft") != null or std.mem.indexOf(u8, c.text, "DiskQuota") != null) 8 else 6;
        for (store_file.flight.items) |w| real.queue.post(w, st, 0, if (st == 200) "" else c.text, "") catch oom();
    }
    store_file.flight.clearRetainingCapacity();
}

/// A write of the local area (`num` 0) changed it and the area lives in a file: park the
/// task until the write that carries the change has ended, then answer 200, 8 or 6 (the
/// answer of `storeWritten`). Any other write answers at once.
fn storeAnswerWrite(i: ?*Info, num: u64) Answer {
    const ti = i orelse return answer(200, 0, "", "");
    if (num != 0 or !store_file.dirty or store_file.path == null) return answer(200, 0, "", "");
    const seq = sched.beginWait() orelse return waitStatus(false);
    store_file.waiters.append(gpa, .{ .task = ti.id, .seq = seq }) catch oom();
    pending.put(gpa, ti.id, .{ .kind = .store, .seq = seq }) catch oom();
    const c = awaitCompletion(ti) orelse return waitStatus(false);
    defer real.queue.destroy(c);
    return answer(c.status, 0, c.text, "");
}

/// The exit (after the job pool stopped): the local area's last change, written now.
fn storeFlush() void {
    storeWatchStop();
    if (!store_file.dirty and !store_file.writing) return;
    store_file.dirty = false;
    store_file.writing = false;
    const path = store_file.path orelse return;
    const body = storeJson();
    defer gpa.free(body);
    store_file.serial += 1;
    switch (jobs_mod.writeAtomic(path, store_file.serial, body, "", null)) {
        .ok => {},
        .failed => |e| storeLog("the write of {s} failed ({s})", .{ path, @tagName(e) }),
        else => storeLog("the write of {s} failed", .{path}),
    }
}

var locks: Store.Locks = .init(gpa);

/// Kind 78 (`io.exclusive!` takes a lock): try for it every `Locks.POLL_MS` on the task's
/// scheduler, so a canceled task stops waiting at once and the loop never blocks in `flock`.
/// 200 and the hold's number (the hold goes to the task's scope, which ends it); 6 when this
/// task holds the name already or the lock file cannot be taken; 2 when canceled.
fn lockTake(i: *Info, a: *Args) Answer {
    const name = gpa.dupe(u8, a.text()) catch oom();
    defer gpa.free(name);
    a.release();
    if (i.canceled) {
        _ = sched.beginWait();
        return waitStatus(false);
    }
    var buf: [4096]u8 = undefined;
    var dirbuf: [4200]u8 = undefined;
    const dir: ?[]const u8 = if (mode == .real) blk: {
        const d = dataDir(&buf) catch |e| return answer(6, 0, @errorName(e), "");
        break :blk std.fmt.bufPrint(&dirbuf, "{s}/boink-locks", .{d}) catch return answer(6, 0, "the data directory's name is too long", "");
    } else null;
    while (true) {
        switch (locks.tryTake(dir, i.serial, name)) {
            .held => |n| {
                const id = TAG_LOCK | n;
                sched.addConn(id);
                note("t{d} lock l{d} {s}", .{ i.serial, n, name });
                return answer(200, id, "", "");
            },
            .nested => return answer(6, 0, "exclusive: already held by this task", ""),
            .failed => |why| return answer(6, 0, why, ""),
            .busy => {
                i.busy_turns = 0;
                if (!sched.sleepFor(Store.Locks.POLL_MS * ms)) {
                    note("t{d} lock {s}: canceled", .{ i.serial, name });
                    return waitStatus(false);
                }
            },
        }
    }
}

fn storeDeinit() void {
    locks.deinit();
    locks = .init(gpa);
    storeWatchStop();
    for (store_file.external.items) |k| gpa.free(k);
    store_file.external.deinit(gpa);
    store.deinit();
    if (store_file.path) |pth| gpa.free(pth);
    store_file.waiters.deinit(gpa);
    store_file.flight.deinit(gpa);
    store_file = .{};
    picks.clearAndFree(gpa);
    for (picked_ready.items) |pr| gpa.free(pr.text);
    picked_ready.clearAndFree(gpa);
}

/// Kind 75: `bytes` kept as standard padded base64 text, so the file stays one object of
/// strings (the Blitz host reads it as it is).
fn storeSetBytes(num: u64, key: []const u8, bytes: []const u8) void {
    const enc = std.base64.standard.Encoder;
    const text = gpa.alloc(u8, enc.calcSize(bytes.len)) catch oom();
    defer gpa.free(text);
    store.set(num, key, enc.encode(text, bytes));
}

/// Kind 76: every key of the area goes.
fn storeClear(num: u64) void {
    const m = &store.areas[if (num == 0) 0 else 1];
    while (m.count() > 0) {
        const k = gpa.dupe(u8, m.keys()[m.count() - 1]) catch oom();
        defer gpa.free(k);
        store.remove(num, k);
    }
}

fn storeCall(kind: u32, num: u64, a: *Args) Answer {
    const i = currentInfo();
    const canceled = if (i) |x| x.canceled else false;
    switch (kind) {
        70 => {
            storeLoad();
            return if (store.get(num, a.text())) |v| answer(200, 0, v, "") else answer(7, 0, "", "");
        },
        71, 72, 75, 76 => {
            storeLoad();
            if (canceled) return answer(2, 0, "", "");
            switch (kind) {
                71 => store.set(num, a.text(), a.body()),
                72 => store.remove(num, a.text()),
                75 => storeSetBytes(num, a.text(), a.body()),
                else => storeClear(num),
            }
            return storeAnswerWrite(i, num);
        },
        74 => {
            storeLoad();
            const v = store.get(num, a.text()) orelse return answer(7, 0, "", "");
            const dec = std.base64.standard.Decoder;
            const n = dec.calcSizeForSlice(v) catch return answer(6, 0, "not base64", "");
            const buf = gpa.alloc(u8, n) catch oom();
            defer gpa.free(buf);
            dec.decode(buf, v) catch return answer(6, 0, "not base64", "");
            return answer(200, 0, "", buf);
        },
        // Durable: the area is a file.
        77 => return answer(200, 1, "", ""),
        73 => {
            storeLoad();
            const ks = store.keysText(num);
            defer gpa.free(ks);
            return answer(200, 0, "", ks);
        },
        83 => return answer(if (store.release(num)) 200 else 4, 0, "", ""),
        84 => {
            const f = store.find(num) orelse return answer(4, 0, "", "");
            const u = store.url(f);
            defer gpa.free(u);
            return answer(200, 0, u, "");
        },
        else => {},
    }
    const ti = i orelse guard.fatal("Host.call!: this kind runs in a task");
    return if (kind == 82) fileSave(ti, num, a) else fileRead(ti, kind, num, a);
}

/// Kinds 80 (read) and 81 (digest) of handle `num`.
fn fileRead(i: *Info, kind: u32, num: u64, a: *Args) Answer {
    const f = store.find(num) orelse return answer(4, 0, "", "");
    const what: []const u8 = if (kind == 80) "read" else "digest";
    var at: u64 = 0;
    var len: u64 = f.size;
    const ranged = kind == 80 and a.text().len > 0;
    if (ranged) {
        var it = std.mem.splitScalar(u8, a.text(), '\t');
        at = std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
        len = std.fmt.parseInt(u64, it.next() orelse "", 10) catch 0;
    }
    if (kind == 80 and !ranged and f.size > Store.MAX_READ) return answer(8, f.size, "", "");
    note("t{d} file {s} h{d}", .{ i.serial, what, num });
    if (f.bytes != null or mode != .real) {
        // A spec's file (bytes), or the simulation: at once.
        if (kind == 81) {
            var out: [64]u8 = undefined;
            const h = store.digestFile(f, a.text(), Store.DIGEST_CHUNK, &out) catch |e| return switch (e) {
                error.UnknownAlg => answer(6, 0, "unknown digest", ""),
                error.Unreadable => answer(6, 0, "cannot read the file", ""),
            };
            return answer(200, 0, "", h);
        }
        const bytes = store.read(f, at, len, !ranged) catch |e| return switch (e) {
            error.TooLarge => answer(8, f.size, "", ""),
            error.Unreadable => answer(6, 0, "cannot read the file", ""),
        };
        defer gpa.free(bytes);
        return answer(200, 0, "", bytes);
    }
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    var out: [64]u8 = undefined;
    if (kind == 81 and Store.digest(Store.DigestSpec.parse(a.text()).alg, "", &out) == null) return answer(6, 0, "unknown digest", "");
    const j = newJob(if (kind == 80) .read_at else .digest, f.path, if (kind == 81) a.text() else "", len);
    j.at = at;
    return jobWait(i, j, a, what);
}

/// Kind 82: save the body (`num` 0) or a copy of handle `num` under a name the user picks
/// (`text` the suggested one).
fn fileSave(i: *Info, num: u64, a: *Args) Answer {
    if (i.canceled) return answer(2, 0, "", "");
    const src: ?*Store.File = if (num == 0) null else store.find(num) orelse return answer(4, 0, "", "");
    const name = a.text();
    if (spec_host) {
        // A spec: recorded under the suggested name (`expect-saved`), no dialog.
        note("t{d} save {s}", .{ i.serial, name });
        if (src) |f| {
            const bytes = store.read(f, 0, f.size, true) catch return answer(6, 0, "cannot read the file", "");
            defer gpa.free(bytes);
            store.record(name, bytes);
        } else store.record(name, a.body());
        return answer(200, 0, name, "");
    }
    if (mode != .real) {
        // The simulation: nothing is written.
        note("t{d} save {s}", .{ i.serial, name });
        return answer(200, 0, name, "");
    }
    const from: [:0]u8 = if (src) |f| gpa.dupeSentinel(u8, f.path, 0) catch oom() else @constCast("");
    var owned_from = from.len > 0;
    defer if (owned_from) gpa.free(from);
    var where: []u8 = undefined;
    if (os_hooks.choose) |choose| {
        // The window's save dialog, the name suggested.
        const what = std.fmt.allocPrint(gpa, "Save\x00{s}", .{name}) catch oom();
        defer gpa.free(what);
        const seq = sched.beginWait() orelse return waitStatus(false);
        if (!choose(&real.queue, .{ .task = i.id, .seq = seq }, 1, what)) return answer(6, 0, "no file chooser", "");
        pending.put(gpa, i.id, .{ .kind = .chooser, .seq = seq }) catch oom();
        const c = awaitCompletion(i) orelse return waitStatus(false);
        defer real.queue.destroy(c);
        if (c.status != 200) return answer(c.status, 0, c.text, "");
        where = gpa.dupe(u8, c.text) catch oom();
    } else {
        const ans = envValue("BOINK_CHOOSER") orelse return answer(6, 0, "no file chooser (headless: set BOINK_CHOOSER)", "");
        if (std.mem.eql(u8, ans, "dismiss")) return answer(7, 0, "", "");
        where = gpa.dupe(u8, ans) catch oom();
    }
    defer gpa.free(where);
    note("t{d} save {s}", .{ i.serial, where });
    const j = newJob(.copy, where, if (src == null) a.body() else "", 0);
    if (owned_from) {
        j.src = from;
        owned_from = false;
    }
    return jobWaitAs(i, j, a, "save", where);
}

/// The media type of a picked file by its name's extension (ST1 Q9), "" when unknown.
fn mimeOf(name: []const u8) []const u8 {
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return "";
    const ext = name[dot + 1 ..];
    const table = [_][2][]const u8{
        .{ "txt", "text/plain" },      .{ "md", "text/markdown" },    .{ "html", "text/html" },
        .{ "css", "text/css" },        .{ "js", "text/javascript" },  .{ "json", "application/json" },
        .{ "csv", "text/csv" },        .{ "png", "image/png" },       .{ "jpg", "image/jpeg" },
        .{ "jpeg", "image/jpeg" },     .{ "gif", "image/gif" },       .{ "svg", "image/svg+xml" },
        .{ "pdf", "application/pdf" }, .{ "zip", "application/zip" },
    };
    for (table) |e| if (std.ascii.eqlIgnoreCase(ext, e[0])) return e[1];
    return "";
}

/// The `picked` event's text for files the user picked or dropped (`paths`, one a line):
/// a handle each (refused past `Store.MAX_FILES`), size from the file system. Owned.
pub fn pickPaths(paths: []const u8) []u8 {
    var lines: std.ArrayList(u8) = .empty;
    defer lines.deinit(gpa);
    var refused: usize = 0;
    var it = std.mem.splitScalar(u8, paths, '\n');
    while (it.next()) |p| {
        if (p.len == 0) continue;
        const z = gpa.dupeSentinel(u8, p, 0) catch oom();
        defer gpa.free(z);
        var st: os.Stat = undefined;
        const rc = os.statAt(sys.AT.FDCWD, z.ptr, true, &st);
        const size: u64 = if (sys.errno(rc) == .SUCCESS) st.size else 0;
        const name = if (std.mem.lastIndexOfScalar(u8, p, '/')) |sl| p[sl + 1 ..] else p;
        const mime = mimeOf(name);
        const id = store.addPath(p, name, mime, size);
        if (id == 0) {
            refused += 1;
            continue;
        }
        lines.print(gpa, "\n{d}\t{d}\t{s}\t{s}", .{ id, size, mime, name }) catch oom();
    }
    return std.fmt.allocPrint(gpa, "{d}{s}", .{ refused, lines.items }) catch oom();
}

/// A file button's chooser that is open, and the picks it answered (for the window loop).
const Pick = struct { seq: u32, node: u32, gen: u32 };
var picks: std.ArrayList(Pick) = .empty;
var pick_seq: u32 = 0;
pub const Picked = struct { node: u32, gen: u32, text: []u8 };
var picked_ready: std.ArrayList(Picked) = .empty;

/// A click on a file button (`Dvui.file_button`, node `h` of generation `gen`): the window's
/// chooser of several files (`what` 3); headless, `BOINK_CHOOSER` (one path, or `dismiss`).
/// Its answer is the node's `picked` event (`takePicked`).
pub fn chooseFiles(h: u32, gen: u32) void {
    if (mode != .real) return;
    if (os_hooks.choose) |choose| {
        pick_seq += 1;
        if (choose(&real.queue, .{ .task = PICK_TASK, .seq = pick_seq }, 3, "Open\x00")) picks.append(gpa, .{ .seq = pick_seq, .node = h, .gen = gen }) catch oom();
        return;
    }
    const p = envValue("BOINK_CHOOSER") orelse return;
    if (std.mem.eql(u8, p, "dismiss")) return;
    picked_ready.append(gpa, .{ .node = h, .gen = gen, .text = pickPaths(p) }) catch oom();
}

fn pickAnswered(c: *completion.Completion) void {
    for (picks.items, 0..) |pk, n| if (pk.seq == c.waiter.seq) {
        _ = picks.swapRemove(n);
        if (c.status == 200) picked_ready.append(gpa, .{ .node = pk.node, .gen = pk.gen, .text = pickPaths(c.text) }) catch oom();
        return;
    };
}

/// The next answered file button (its node, generation and `picked` text, owned), or null.
pub fn takePicked() ?Picked {
    if (picked_ready.items.len == 0) return null;
    return picked_ready.orderedRemove(0);
}

/// Spec hosts only (`specsteps.zig`): the setup's storage, its files, the checks, `reload`.
pub const spec_run = struct {
    /// `local-storage KEY VALUE` (`area` 0), `session-storage` (1): before the start.
    pub fn seed(area: u64, key: []const u8, value: []const u8) void {
        store.put(area, key, value);
    }

    /// A file of the setup picked by a `files` or `drop` step: its handle, 0 refused.
    pub fn addFile(name: []const u8, mime: []const u8, bytes: []const u8) u32 {
        return store.addBytes(name, mime, bytes);
    }

    pub fn stored(key: []const u8) ?[]const u8 {
        return store.get(0, key);
    }

    /// `storage-changed KEY [VALUE]`: another window changed (or, with no value, removed) a key
    /// of the local area.
    pub fn changed(key: []const u8, value: ?[]const u8) void {
        if (value) |v| store.put(0, key, v) else store.remove(0, key);
    }

    pub fn saved(name: []const u8) ?[]const u8 {
        return store.savedAs(name);
    }

    /// The names saved so far (owned).
    pub fn savedNames() []u8 {
        return store.savedNames();
    }

    /// `reload`, before the engine's deinit: every task canceled and run to its end (as
    /// the exit, bounded), the picked files dropped (their ids go on, so an old handle
    /// answers 4). The store, the task mode and the clock stay. False when a task is left.
    pub fn reloadBegin() bool {
        store.dropFiles();
        notifications.clear(gpa);
        switch (mode) {
            .record => {
                @import("hosted.zig").dropStarted();
                return true;
            },
            .sim => {
                for (live.items) |i| cancelTask(i, "reload");
                settle();
            },
            .real => {
                for (live.items) |i| cancelTask(i, "reload");
                const until = roc.sched.now() + EXIT_NS;
                while (live.items.len > 0 and roc.sched.now() < until) realTurn(10 * ms);
            },
        }
        if (live.items.len > 0) fail("reload: {d} task(s) did not end", .{live.items.len});
        return live.items.len == 0;
    }

    /// `reload`, after the engine started again: the tasks of the new mount run.
    pub fn reloadEnd() void {
        woke_epoch = E.epoch();
    }
};

/// The command of kind 45 (`xdg-open TARGET`; macOS `open TARGET`; Windows `rundll32
/// url.dll,FileProtocolHandler TARGET`) or 46 (`notify-send -- TITLE BODY`; macOS `osascript`,
/// `os.notifyArgv`), each text one argument, no shell. A target with a leading `-` is refused (the
/// reason is the error): xdg-open 1.2.1 reads any leading `-` as an option and refuses `--`.
/// `notify-send` takes `--`. Windows has no notify program: `NoNotify`.
fn launchArgv(kind: u32, f: []const []const u8, out: *[6][]const u8) error{ LeadingDash, NoNotify }![]const []const u8 {
    if (kind == 45) {
        if (f[0].len > 0 and f[0][0] == '-') return error.LeadingDash;
        for (os.open_argv, 0..) |a, k| out[k] = a;
        out[os.open_argv.len] = f[0];
        return out[0 .. os.open_argv.len + 1];
    }
    return os.notifyArgv(f[0], if (f.len > 1) f[1] else "", out) orelse error.NoNotify;
}

const dash_why = "a target with a leading - is not opened (xdg-open reads it as an option)";

/// Kinds 45 (open) and 46 (notify): `xdg-open URL`, `notify-send -- TITLE BODY` (a `run`).
/// An open of a target with a leading `-` starts nothing: status 6 with the reason (`OpenFailed`),
/// in the simulation too. A notify on Windows (real mode): status 6 with `os.notify_why`.
fn launch(i: *Info, kind: u32, a: *Args) Answer {
    var fb: [3][]const u8 = undefined;
    return launchFields(i, kind, fields(a.text(), &fb), a, false);
}

/// `launch` of the fields `f` (slices of `a`'s text or body); with `must_exit_0`, a tool that
/// ends with another code answers status 6.
fn launchFields(i: *Info, kind: u32, f: []const []const u8, a: *Args, must_exit_0: bool) Answer {
    var ab: [6][]const u8 = undefined;
    const argv_or = launchArgv(kind, f, &ab);
    if (argv_or) |_| {} else |e| if (e == error.LeadingDash) {
        a.release();
        return answer(6, 0, dash_why, "");
    }
    if (mode == .sim) {
        if (kind == 45) note("t{d} open {s}", .{ i.serial, f[0] }) else note("t{d} notify {s}\x00{s}", .{ i.serial, f[0], if (f.len > 1) f[1] else "" });
        a.release();
        return answer(200, 0, "", "");
    }
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    const argv = argv_or catch {
        a.release();
        return answer(6, 0, os.notify_why, "");
    };
    const r = jobWait(i, argvJob(argv), a, if (kind == 45) "open" else "notify");
    if (must_exit_0 and r.status == 200 and r.num != 0) return answer(6, 0, "the notification program failed", "");
    return r;
}

fn argvJob(argv: []const []const u8) *jobs_mod.Job {
    const j = newJob(.run, "", "", 64 * 1024);
    j.argv = gpa.alloc([:0]u8, argv.len) catch oom();
    for (argv, 0..) |s, k| j.argv[k] = gpa.dupeSentinel(u8, s, 0) catch oom();
    return j;
}

// ---------------------------------------------------------------- core.Notify (kinds 180 to 182)

var notifications: notify.Schedule = .{};

/// The completions of the notification tools that no task waits for.
const NOTIFY_TASK: u64 = std.math.maxInt(u64) - 19;
comptime {
    const owners = [_]u64{ STDIN_WAITER.task, STORE_TASK, JOB_TASK, GPU_TASK, MEDIA_TASK, PICK_TASK, WATCH_TASK, NOTIFY_TASK };
    for (owners, 0..) |x, n| for (owners[n + 1 ..]) |y| if (x == y) @compileError("two owners of completions have the same id");
}

/// Kinds 180 (post), 181 (cancel: only a waiting post can go) and 182 (permission: a desktop
/// notification needs none).
fn notifyCall(i: *Info, kind: u32, a: *Args) Answer {
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    if (kind == 181) {
        notifications.remove(gpa, a.text());
        a.release();
        return answer(200, 0, "", "");
    }
    // The simulation shows nothing, so it has notifications on every system.
    if (os.is_windows and mode == .real) {
        a.release();
        return answer(3, 0, os.notify_why, "");
    }
    if (kind == 182) {
        a.release();
        return answer(200, 0, "", "");
    }
    const post = notify.parse(a.text()) orelse {
        a.release();
        return answer(6, 0, "a notification post is malformed", "");
    };
    if (post.has_actions) {
        a.release();
        return answer(3, 0, "actions", "");
    }
    const now_ms: i64 = @intCast(if (mode == .real) wallMs() else vnow / ms);
    if (post.at_ms > now_ms) {
        const due = sched.clock() +| @as(u64, @intCast(post.at_ms - now_ms)) *| ms;
        notifications.put(gpa, post, due) catch oom();
        a.release();
        return answer(200, 0, "", "");
    }
    notifications.remove(gpa, post.id);
    return launchFields(i, 46, &.{ post.title, post.body }, a, true);
}

/// Show the waiting posts due at clock time `now`, in time order. No task waits for them.
fn fireNotifications(now: u64) void {
    while (notifications.takeDue(now)) |w| {
        defer w.deinit(gpa);
        if (mode == .sim) {
            note("notify {s}\x00{s}", .{ w.title, w.body });
            continue;
        }
        var ab: [6][]const u8 = undefined;
        const argv = os.notifyArgv(w.title, w.body, &ab) orelse continue;
        const p = poolOf() catch |e| {
            applog.line(@errorName(e));
            continue;
        };
        const j = argvJob(argv);
        j.wake = os.EventFd.init() catch null;
        j.waiter = .{ .task = NOTIFY_TASK, .seq = 0 };
        _ = p.submit(j) catch |e| {
            p.freeJob(j);
            applog.line(@errorName(e));
        };
    }
}

fn runJob(text: []const u8, body: []const u8, max: u64) ?*jobs_mod.Job {
    var fb: [256][]const u8 = undefined;
    const f = fields(text, &fb);
    if (f.len < 2 or f[1].len == 0) return null;
    const j = newJob(.run, "", body, max);
    if (f[0].len > 0) j.cwd = gpa.dupeSentinel(u8, f[0], 0) catch oom();
    j.argv = gpa.alloc([:0]u8, f.len - 1) catch oom();
    for (f[1..], 0..) |s, k| j.argv[k] = gpa.dupeSentinel(u8, s, 0) catch oom();
    return j;
}

fn simProcRule(program: []const u8) ?*SimProc {
    var last: ?*SimProc = null;
    for (sim_procs.items) |*r| if (std.mem.eql(u8, r.program, program)) {
        if (!r.used) {
            r.used = true;
            return r;
        }
        last = r;
    };
    return last;
}

/// Kind 50: run a child to its end.
fn runCall(i: *Info, max: u64, a: *Args) Answer {
    var fb: [3][]const u8 = undefined;
    const f = fields(a.text(), &fb);
    const program = if (f.len > 1) f[1] else "";
    if (mode == .sim) {
        const prog = gpa.dupe(u8, program) catch oom();
        defer gpa.free(prog);
        a.release();
        note("t{d} run {s}", .{ i.serial, prog });
        const r = simProcRule(prog) orelse {
            if (!sched.sleepFor(0)) return waitStatus(false);
            return answer(4, 0, prog, "");
        };
        if (!sched.sleepFor(r.delay_ms * ms)) {
            note("t{d} run {s}: killed (canceled)", .{ i.serial, prog });
            return waitStatus(false);
        }
        note("t{d} run {s}: exit {d}", .{ i.serial, prog, r.code });
        if (max != 0 and r.out.len > max) return answer(8, max, "", "");
        return answer(200, @as(u64, @as(u32, @bitCast(r.code))) | (@as(u64, r.out.len) << 32), "", r.out);
    }
    note("t{d} run {s}", .{ i.serial, program });
    if (i.canceled) {
        a.release();
        return canceledAnswer();
    }
    const j = runJob(a.text(), a.body(), max) orelse {
        a.release();
        return answer(4, 0, program, "");
    };
    return jobWait(i, j, a, "run");
}

/// Kind 51: spawn a child owned by the innermost scope.
fn spawnCall(i: *Info, a: *Args) Answer {
    if (i.canceled) return answer(2, 0, "", "");
    const id = TAG_PROC | res_next;
    res_next += 1;
    var fb: [256][]const u8 = undefined;
    const f = fields(a.text(), &fb);
    if (f.len < 2 or f[1].len == 0) return answer(4, 0, "", "");
    if (mode == .sim) {
        const r = simProcRule(f[1]) orelse return answer(4, 0, f[1], "");
        const s = gpa.create(SimSpawn) catch oom();
        s.* = .{ .id = id, .exit_at = vnow + r.delay_ms * ms, .code = r.code };
        var it = std.mem.splitScalar(u8, r.out, '\n');
        while (it.next()) |l| {
            if (l.len == 0 and it.peek() == null) break;
            s.lines.append(gpa, gpa.dupe(u8, l) catch oom()) catch oom();
        }
        sim_spawns.append(gpa, s) catch oom();
    } else {
        const p = poolOf() catch |e| return answer(6, 0, @errorName(e), "");
        var argv = gpa.alloc([:0]u8, f.len - 1) catch oom();
        defer {
            for (argv) |x| gpa.free(x);
            gpa.free(argv);
        }
        for (f[1..], 0..) |s, k| argv[k] = gpa.dupeSentinel(u8, s, 0) catch oom();
        const cwd = gpa.dupeSentinel(u8, f[0], 0) catch oom();
        defer gpa.free(cwd);
        const pr = jobs_mod.spawnProc(p, id, argv, cwd) catch |e| return answer(switch (e) {
            error.NotFound => 4,
            error.Denied => 5,
            else => 6,
        }, 0, if (e == error.NotFound or e == error.Denied) f[1] else @errorName(e), "");
        procs.append(gpa, pr) catch oom();
    }
    sched.addConn(id);
    note("t{d} spawn {s}: p{d}", .{ i.serial, f[1], id & ~TAG_MASK });
    return answer(200, id, "", "");
}

fn procOf(id: u64) ?*jobs_mod.Proc {
    for (procs.items) |pr| if (pr.id == id) return pr;
    return null;
}

fn simSpawnOf(id: u64) ?*SimSpawn {
    for (sim_spawns.items) |s| if (s.id == id) return s;
    return null;
}

/// Kinds 52 (read a line) and 55 (wait for the exit): receive-type waits.
fn procWait(i: *Info, kind: u32, id: u64, a: *Args) Answer {
    a.release();
    if (mode == .sim) {
        const s = simSpawnOf(id) orelse return answer(if (kind == 52) 0 else 3, 0, "", "");
        if (kind == 52 and s.lines.items.len > 0) {
            const l = s.lines.orderedRemove(0);
            defer gpa.free(l);
            note("t{d} p{d} line", .{ i.serial, id & ~TAG_MASK });
            return answer(200, 0, "", l);
        }
        // The lines are out: wait until the exit time.
        if (!sched.sleepFor(s.exit_at -| vnow)) return waitStatus(false);
        const s2 = simSpawnOf(id) orelse return answer(if (kind == 52) 0 else 3, 0, "", "");
        if (kind == 52) return answer(0, 0, "", "");
        note("t{d} p{d} exit {d}", .{ i.serial, id & ~TAG_MASK, s2.code });
        return answer(200, @as(u32, @bitCast(s2.code)), "", "");
    }
    while (true) {
        const pr = procOf(id) orelse return answer(if (kind == 52) 0 else 3, 0, "", "");
        const seq = sched.beginWait() orelse return waitStatus(false);
        const w: completion.Waiter = .{ .task = i.id, .seq = seq };
        if (kind == 52) {
            switch (pr.readLine(w) catch return answer(6, 0, "OutOfMemory", "")) {
                .line => |l| {
                    defer gpa.free(l);
                    return answer(200, 0, "", l);
                },
                .eof => return answer(0, 0, "", ""),
                .wait => {},
            }
        } else if (pr.waitExit(w)) |code| {
            note("t{d} p{d} exit {d}", .{ i.serial, id & ~TAG_MASK, code });
            return answer(200, @as(u32, @bitCast(code)), "", "");
        }
        pending.put(gpa, i.id, .{ .kind = if (kind == 52) .proc_read else .proc_wait, .op = id, .seq = seq }) catch oom();
        const ok = sched.endWait();
        const p = pending.fetchRemove(i.id).?.value;
        if (p.done) |c| real.queue.destroy(c);
        if (!ok) {
            if (procOf(id)) |x| x.dropWaiters();
            return waitStatus(false);
        }
    }
}

/// Kinds 53 (write stdin), 54 (close stdin), 56 (kill): never wait.
fn procCtl(i: *Info, kind: u32, id: u64, a: *Args) Answer {
    if (i.canceled) return answer(2, 0, "", "");
    if (mode == .sim) {
        const s = simSpawnOf(id) orelse return answer(3, 0, "", "");
        note("t{d} p{d} {s}", .{ i.serial, id & ~TAG_MASK, switch (kind) {
            53 => "write",
            54 => "close stdin",
            else => "kill",
        } });
        if (kind == 56) {
            s.exit_at = vnow;
            s.code = 128 + 15;
            for (s.lines.items) |l| gpa.free(l);
            s.lines.clearRetainingCapacity();
        }
        return answer(200, 0, "", "");
    }
    const pr = procOf(id) orelse return answer(3, 0, "", "");
    switch (kind) {
        53 => pr.write(a.body()) catch return answer(3, 0, "", ""),
        54 => pr.closeStdin(),
        else => pr.child.term(),
    }
    return answer(200, 0, "", "");
}

/// Script lines of batch 3C (see the section comment). False when `w` is not one.
fn resCommand(w: []const []const u8) bool {
    const eq = std.mem.eql;
    const cmd = w[0];
    if (eq(u8, cmd, "file") and w.len == 3) {
        if (mode == .real) {
            fail("file is for the simulation (before or after `sim`); real mode uses real files", .{});
            return true;
        }
        simSetFile(w[1], if (eq(u8, w[2], "none")) null else w[2]);
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 4 and eq(u8, w[1], "file")) {
        const got: ?[]const u8 = if (simFile(w[2])) |f| f.data else null;
        if (eq(u8, w[3], "none")) {
            if (got != null) fail("file {s}: expected none, got \"{s}\"", .{ w[2], got.? });
        } else if (got == null or !eq(u8, got.?, w[3])) fail("file {s}: expected \"{s}\", got {s}{s}{s}", .{ w[2], w[3], if (got == null) "none" else "\"", got orelse "", if (got == null) "" else "\"" });
        return true;
    }
    if (eq(u8, cmd, "process") and (w.len == 4 or w.len == 5)) {
        const code = std.fmt.parseInt(i32, w[2], 10) catch return badUsage("process PROGRAM CODE \"stdout\" [MS]");
        const delay = if (w.len == 5) std.fmt.parseInt(u64, w[4], 10) catch return badUsage("process: MS") else 0;
        sim_procs.append(gpa, .{ .program = gpa.dupe(u8, w[1]) catch oom(), .code = code, .out = gpa.dupe(u8, w[3]) catch oom(), .delay_ms = delay }) catch oom();
        return true;
    }
    if (eq(u8, cmd, "chooser") and w.len == 2) {
        sim_choosers.append(gpa, if (eq(u8, w[1], "dismiss")) null else gpa.dupe(u8, w[1]) catch oom()) catch oom();
        return true;
    }
    if (eq(u8, cmd, "env") and w.len == 3) {
        env_vars.append(gpa, .{ .name = gpa.dupe(u8, w[1]) catch oom(), .value = gpa.dupe(u8, w[2]) catch oom() }) catch oom();
        return true;
    }
    if (eq(u8, cmd, "clipboard") and w.len == 2) {
        clip.clearRetainingCapacity();
        clip.appendSlice(gpa, w[1]) catch oom();
        return true;
    }
    if (eq(u8, cmd, "expect") and w.len == 3 and eq(u8, w[1], "clipboard")) {
        if (!eq(u8, clip.items, w[2])) fail("clipboard: expected \"{s}\", got \"{s}\"", .{ w[2], clip.items });
        return true;
    }
    return false;
}

// ---------------------------------------------------------------- crash file, JSON trace (batch 3C)

/// The live tasks for the crash file (fixed buffer, no allocation).
fn dumpTasks(buf: []u8) []const u8 {
    var n: usize = 0;
    for (live.items) |i| {
        const l = std.fmt.bufPrint(buf[n..], "  t{d} [{s}]{s}\n", .{ i.serial, i.path, if (i.canceled) " (canceled)" else "" }) catch break;
        n += l.len;
    }
    if (n == 0) {
        const l = std.fmt.bufPrint(buf, "  (none)\n", .{}) catch return "";
        n = l.len;
    }
    return buf[0..n];
}

var json_trace: ?i32 = null;
var json_first = true;

fn jsonTraceOpen() void {
    const path = json_trace_path orelse return;
    if (json_trace != null) return;
    const z = gpa.dupeSentinel(u8, path, 0) catch oom();
    defer gpa.free(z);
    const rc = sys.openat(sys.AT.FDCWD, z.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
    if (sys.errno(rc) != .SUCCESS) {
        std.debug.print("[host] --boink-trace={s}: cannot open ({s})\n", .{ path, @tagName(sys.errno(rc)) });
        return;
    }
    json_trace = @intCast(rc);
    json_first = true;
    jsonRaw("{\"traceEvents\":[\n");
    jsonRaw("{\"name\":\"process_name\",\"ph\":\"M\",\"pid\":1,\"tid\":0,\"args\":{\"name\":\"boink tasks\"}}");
    json_first = false;
}

fn jsonTraceClose() void {
    const f = json_trace orelse return;
    jsonRaw("\n],\"displayTimeUnit\":\"ms\"}\n");
    _ = sys.close(f);
    json_trace = null;
}

fn jsonRaw(bytes: []const u8) void {
    const f = json_trace orelse return;
    var rest = bytes;
    while (rest.len > 0) {
        const n = sys.write(f, rest.ptr, rest.len);
        if (sys.errno(n) != .SUCCESS or n == 0) return;
        rest = rest[n..];
    }
}

/// `s` as JSON string content.
fn jsonEsc(out: *std.ArrayList(u8), s: []const u8) void {
    for (s) |c| switch (c) {
        '"' => out.appendSlice(gpa, "\\\"") catch oom(),
        '\\' => out.appendSlice(gpa, "\\\\") catch oom(),
        0...0x1f => out.print(gpa, "\\u{x:0>4}", .{c}) catch oom(),
        else => out.append(gpa, c) catch oom(),
    };
}

fn jsonUs() u64 {
    return (roc.sched.now() -| real.t0) / std.time.ns_per_us;
}

fn jsonPut(out: *std.ArrayList(u8)) void {
    if (!json_first) jsonRaw(",\n");
    json_first = false;
    jsonRaw(out.items);
}

fn jsonStart(i: *Info) void {
    if (json_trace == null) return;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    out.print(gpa, "{{\"name\":\"thread_name\",\"ph\":\"M\",\"pid\":1,\"tid\":{d},\"args\":{{\"name\":\"t{d} ", .{ i.serial, i.serial }) catch oom();
    jsonEsc(&out, i.path);
    out.appendSlice(gpa, "\"}}") catch oom();
    jsonPut(&out);
    out.clearRetainingCapacity();
    out.print(gpa, "{{\"name\":\"", .{}) catch oom();
    jsonEsc(&out, i.path);
    out.print(gpa, "\",\"cat\":\"task\",\"ph\":\"B\",\"ts\":{d},\"pid\":1,\"tid\":{d}}}", .{ jsonUs(), i.serial }) catch oom();
    jsonPut(&out);
}

/// A span edge: `ph` B or E; `what` "task" or "wait" (with the kind).
fn jsonEvent(ph: []const u8, tid: u64, what: []const u8, kind: u32, end: []const u8) void {
    if (json_trace == null) return;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    if (std.mem.eql(u8, what, "wait")) {
        out.print(gpa, "{{\"name\":\"wait kind {d}\",\"cat\":\"wait\",\"ph\":\"{s}\",\"ts\":{d},\"pid\":1,\"tid\":{d}}}", .{ kind, ph, jsonUs(), tid }) catch oom();
    } else {
        out.print(gpa, "{{\"cat\":\"task\",\"ph\":\"{s}\",\"ts\":{d},\"pid\":1,\"tid\":{d},\"args\":{{\"end\":\"{s}\"}}}}", .{ ph, jsonUs(), tid, end }) catch oom();
    }
    jsonPut(&out);
}

/// A trace line as an instant event on its task's track (`tN ...`), else on track 0.
fn jsonNote(comptime fmt: []const u8, args: anytype) void {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    text.print(gpa, fmt, args) catch oom();
    var tid: u64 = 0;
    if (text.items.len > 1 and text.items[0] == 't') {
        const end = std.mem.indexOfScalar(u8, text.items, ' ') orelse text.items.len;
        tid = std.fmt.parseInt(u64, text.items[1..end], 10) catch 0;
    }
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    out.appendSlice(gpa, "{\"name\":\"") catch oom();
    jsonEsc(&out, text.items);
    out.print(gpa, "\",\"cat\":\"trace\",\"ph\":\"i\",\"s\":\"t\",\"ts\":{d},\"pid\":1,\"tid\":{d}}}", .{ jsonUs(), tid }) catch oom();
    jsonPut(&out);
}
