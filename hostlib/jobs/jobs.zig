//! Byte jobs of `core.Worker` on the native hosts (docs/design/gpu-worker-design.md 7.2 and 7.5,
//! row GPU4): Io kinds 140 (submit), 141 (wait) and 142 (cancel) over a pool of threads. A job is
//! a message: its name, a 0 byte, its input. A thread runs it through the host's `run` (the app's
//! `roc_job`) on a fiber of its own and gives back a `Ran`: the output or why, with the status out
//! of band (perf-010 P13). The message is a copy in `gpa`; the output is the job's own Roc list,
//! moved to the main thread with no copy (`Ran.hold`) and freed there (`Config.drop`).
//!
//! The module imports the host's `sched` (the host root on DVUI, a module on the engine hosts),
//! so its threads share the stack guard with the tasks. The host gives the heap, `run`, the wake and its clock
//! (`Config`), and calls the hooks of its Roc runtime symbols (`onJob`, `check`, `lost`, `crashed`).
//! macOS, iOS and Android use it from platforms/macos/engine; DVUI (Linux, macOS, Windows) from
//! platforms/dvui/host/tasks.zig. The threads and their lock are pthreads, on Windows `std.Thread`
//! with an SRW lock and condition variables.
//!
//! | Part | Rule |
//! | --- | --- |
//! | Pool | at most `limit` lanes (the cores less one, 1 to 16; `BOINK_WORKERS`); one FIFO of tickets (a job, or a fork with chunks left) under `M`; idle lanes wait on `WORK` and take the first ticket; only the main thread starts lanes (`pump`) |
//! | Forks | docs/design/perf/worker-fork-join.md 5.1: a service step that forks puts a `Run` ticket in the queue and runs chunks too; a lane takes chunks with one atomic add, on a context of its own for each port and kernel; the results go to the join in chunk order; `BOINK_FORK_SHUFFLE=SEED` runs each fork on its service thread in a seeded random order |
//! | Guard | a thread calls `guard.adoptThread` (its own abandon hook, abandon stack and alternate signal stack) and runs each job on a fiber that the guard knows (`enterFiber`): the canary, a guard hit and `roc_crashed` lose only that job |
//! | Stop | a cancel (`Stop`) or a timeout sets the stop flag and calls `guard.interrupt` (a signal; on Windows the suspended thread's context is moved): Roc code is left at once, host code when it ends; the thread then ends, and the job's heap goes with it |
//! | Finish | a canceled `Finish` job runs on (at most `FINISH_NS` with no timeout); its answer is dropped |
//! | Answers | a thread queues its reply and calls `wake` (none in test builds: `waitReply`); the main thread calls `deliver` |
//! | Deadlines | from the request, on the host's clock: the host calls `expire` and merges `nextDeadline` into its wake |
//! | Heap | `gpa` must be thread-safe: a thread allocates its answer there |
//! | Roc heaps | each job and each service has a heap of its own (`heap.zig`): the host's `roc_alloc`, `roc_realloc` and `roc_dealloc` call `heapAlloc`, `heapRealloc` and `heapFree`. `MEMORY_MIB` of kinds 140 and 150 is its limit: past it the work is lost with `memory limit`. The heap ends with the job: at once when it is stopped, crashes or has no answer list, else when its answer list is freed (`heap.retire`). A service's heap ends with its thread. Fork lanes use the shared heap: chunks of a service heap are copied out before lanes can take them, and a service thread waits for the lanes of a fork it left before its heap ends. With no arena (`heap.on`), all goes to the shared heap and what a stopped job held leaks (`leaks`) |
//!
//! | Services | `core.Worker.Service` (kinds 150, 151): a thread and a `Run` box of its own per port, outside the pool. Messages and answers are copies in `gpa`; the answers come in message order. A crash or a failed start loses the service; `close` drops what was not stepped and lets a running step end (`CLOSE_NS`), then interrupts it |
//!
//! Everything but the thread code and the runtime hooks is for the main thread.
const std = @import("std");
const builtin = @import("builtin");
const sched_mod = @import("sched");
pub const heap = @import("heap.zig");

const fiber = sched_mod.fiber;
const guard = sched_mod.guard;
const os = sched_mod.os;
const c = std.c;
const is_windows = builtin.os.tag == .windows;

/// A job's fiber stack: reserved, committed as it is used.
const JOB_STACK = 16 * 1024 * 1024;
const JOB_GUARD = 256 * 1024;
/// The thread's own stack: it waits and switches; Roc runs on the fiber.
const THREAD_STACK = 512 * 1024;
/// The abandon stack (a guard hit, a stop) and the alternate signal stack of a thread.
const SIDE_STACK = 64 * 1024;
/// How long a canceled `Finish` job may run on with no timeout.
const FINISH_NS: u64 = 600 * std.time.ns_per_s;
const MSG_MAX = 512;
/// How long a closed service may run its current step before it is stopped.
const CLOSE_NS: u64 = std.time.ns_per_s;
/// A port with more messages than this waiting is reported behind, once.
const BEHIND: usize = 8;

/// A Roc list as the pool holds it (a chunk, a result, the shared or the constant bytes of a
/// fork): three words that only the host's hooks read. Each one is owned by one holder.
pub const List = extern struct { a: usize = 0, b: usize = 0, c: usize = 0 };

/// A fork of a service step (docs/design/perf/worker-fork-join.md 5.1): the pool runs kernel
/// `kernel` on each chunk, then gives the results in chunk order to `join`. The pool owns all of
/// it: `chunks` is in `Config.gpa`, each list and the `join` box go to the hooks.
pub const Fork = struct {
    join: *anyopaque,
    kernel: u32,
    stamp: u64,
    consts: List,
    shared: List,
    chunks: []List,
};

/// What a service thread gives back for one message or one join: the next `Run` (null: the
/// start failed, or a fork) and the answer (in `Config.gpa`), or a fork. `service` is the index
/// of the service in `main.services` (from a start).
pub const Served = struct { run: ?*anyopaque, out: []u8, fork: ?Fork = null, service: u32 = 0 };

/// What a job gives back (`Config.run`): its output, or why it failed (`ok` false). With no `hold`
/// the bytes are a block of `gpa`; with `hold` they are the bytes of a host buffer (the job's Roc
/// list), which moves to the main thread with no copy and goes with `Config.drop` (perf-010 P13).
pub const Ran = struct { ok: bool, body: []u8, hold: ?List = null };

/// What one kernel call gives back: the lane's next context and the result.
pub const Kerneled = struct { lane: *anyopaque, out: List };

/// The host's side of the services, given to `enableServices`. All but `event` run on a service
/// thread or a lane, on its fiber, and mark their Roc calls as `run` does. `RocHooks` makes them
/// from the platform glue.
pub const Hooks = struct {
    /// The app's `roc_service`. With no `run`, `msg` is the name, a 0 byte and the start bytes.
    serve: *const fn (run: ?*anyopaque, msg: []const u8) Served,
    /// Drop the `Run` of a closed service.
    unserve: *const fn (run: *anyopaque) void,
    /// The app's `roc_fork_join`: consumes `join`, the results and `shared`.
    join: *const fn (join: *anyopaque, results: []const List, shared: List) Served,
    /// The setup of kernel `kernel` of service `service` on a copy of `consts` (borrowed): a lane.
    setup: *const fn (service: u32, kernel: u32, consts: List) *anyopaque,
    /// One chunk on `lane` (consumed) with `shared` (borrowed) and `chunk` (consumed).
    kernel: *const fn (service: u32, kernel: u32, lane: *anyopaque, shared: List, chunk: List) Kerneled,
    /// A copy of `l` (borrowed) for a lane: the shared bytes of a fork.
    copy: *const fn (l: List) List,
    /// Drop a lane, a join box, a list.
    unlane: *const fn (lane: *anyopaque) void,
    unjoin: *const fn (join: *anyopaque) void,
    drop: *const fn (l: List) void,
    /// The answers of `post` and the reports of the ports (the frame path).
    event: ?*const fn (e: Event) void = null,
};

/// The service code is reached only through this table, and the table only from
/// `enableServices`: the final link of an app that never calls it drops them all.
const Table = struct {
    open: *const fn (asker: u64, text: []const u8, input: []const u8) u64,
    ask: *const fn (asker: u64, id: u64, bytes: []const u8) ?u64,
    post: *const fn (id: u32, stamp: u64, frame: u64, bytes: []const u8) void,
    close: *const fn (id: u64) void,
    reply: *const fn (r: Reply) void,
    deadline: *const fn () ?u64,
    expire: *const fn (now: u64) void,
    end: *const fn () void,
    loop: *const fn (t: *Thread) ?*anyopaque,
    body: *const fn (t: *Thread) void,
};
const table: Table = .{ .open = &openService, .ask = &askService, .post = &postService, .close = &closeService, .reply = &serviceReply, .deadline = &stopDeadline, .expire = &haltDue, .end = &endServices, .loop = &serviceLoop, .body = &serviceBody };
var table_set: ?*const Table = null;
var hooks: Hooks = undefined;

/// Volatile: else LLVM sees the one value of the pointer and calls the functions direct.
fn services_() ?*const Table {
    return @as(*const volatile ?*const Table, &table_set).*;
}

/// The app has services (the hosted function `roc_services`, called before `init!`).
pub fn enableServices(h: Hooks) void {
    hooks = h;
    @as(*volatile ?*const Table, &table_set).* = &table;
}

pub fn servicesOn() bool {
    return services_() != null;
}

/// What the frame path of the host hears of the services (main thread; slices are borrowed).
pub const Event = union(enum) {
    mail: struct { port: u32, stamp: u64, frame: u64, status: u32, data: []const u8 },
    lost: struct { port: u32, text: []const u8 },
    behind: struct { port: u32, depth: u32 },
};

pub const Waiter = struct { task: u64, seq: u32 };

pub const Config = struct {
    /// Thread-safe: the threads allocate their answers in it.
    gpa: std.mem.Allocator,
    /// On a job thread, on its fiber: the answer of the app's `roc_job` for `msg`. It marks its
    /// Roc call with `roc(true)` and `roc(false)`.
    run: *const fn (msg: []const u8) Ran,
    /// Free the `hold` of a `Ran` (the main thread, or a job thread at its end). Null: `run`
    /// gives no `hold`.
    drop: ?*const fn (l: List) void = null,
    /// On a job thread: a reply waits; the host calls `deliver` soon on the main thread. Null in
    /// test builds (`waitReply`).
    wake: ?*const fn () void = null,
    /// The host's clock in ns (a fake clock in step runs).
    clock: *const fn () u64,
    /// The asking task waits no more (`setWaiter`): wake it.
    notify: *const fn (w: Waiter) void,
    /// A trace line, or null. Only a root that declares `boink_test_entries` traces.
    note: ?*const fn (msg: []const u8) void = null,
    /// Fatal: no memory on the main thread.
    fatal: *const fn (msg: []const u8) noreturn,
};

var cfg: Config = undefined;
var ON = false;

// kernel32 (Windows only).
const SrwLock = extern struct { p: ?*anyopaque = null };
const WinCond = extern struct { p: ?*anyopaque = null };
extern "kernel32" fn AcquireSRWLockExclusive(l: *SrwLock) callconv(.winapi) void;
extern "kernel32" fn ReleaseSRWLockExclusive(l: *SrwLock) callconv(.winapi) void;
extern "kernel32" fn SleepConditionVariableSRW(cv: *WinCond, l: *SrwLock, ms: u32, flags: u32) callconv(.winapi) i32;
extern "kernel32" fn WakeConditionVariable(cv: *WinCond) callconv(.winapi) void;
extern "kernel32" fn WakeAllConditionVariable(cv: *WinCond) callconv(.winapi) void;

const Mutex = if (is_windows) SrwLock else c.pthread_mutex_t;
const Cond = if (is_windows) WinCond else c.pthread_cond_t;

// libc (libSystem, bionic, glibc), declared here so the module needs no libc module.
const Timespec = extern struct { sec: i64, nsec: i64 };
const CLOCK_REALTIME: c_int = 0;
extern fn sysconf(name: c_int) c_long;
extern fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern fn write(fd: c_int, p: [*]const u8, n: usize) isize;
extern fn clock_gettime(id: c_int, ts: *Timespec) c_int;
extern fn pthread_create(t: *usize, attr: ?*const c.pthread_attr_t, f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) c_int;
extern fn pthread_detach(t: usize) c_int;
extern fn pthread_attr_init(a: *c.pthread_attr_t) c_int;
extern fn pthread_attr_destroy(a: *c.pthread_attr_t) c_int;
extern fn pthread_attr_setstacksize(a: *c.pthread_attr_t, n: usize) c_int;
extern fn pthread_mutex_lock(m: *c.pthread_mutex_t) c_int;
extern fn pthread_mutex_unlock(m: *c.pthread_mutex_t) c_int;
extern fn pthread_cond_wait(cv: *c.pthread_cond_t, m: *c.pthread_mutex_t) c_int;
extern fn pthread_cond_timedwait(cv: *c.pthread_cond_t, m: *c.pthread_mutex_t, abs: *const Timespec) c_int;
extern fn pthread_cond_signal(cv: *c.pthread_cond_t) c_int;
extern fn pthread_cond_broadcast(cv: *c.pthread_cond_t) c_int;

// ---------------------------------------------------------------- the state

/// `ended`: not an answer; a thread out of the pool has ended.
const Outcome = enum(u8) { none, done, lost, stopped, ended };

pub const Thread = struct {
    serial: u32,
    // Under `M`: the job it runs (0: none), the fork whose chunks it runs, whether it waits.
    job: u64 = 0,
    fork: ?*Run = null,
    idle: bool = false,
    quit: bool = false,
    /// Out of the pool: the thread frees this when it ends.
    detached: bool = false,
    /// `tid` is set: `interrupt` may reach the thread.
    ready: bool = false,
    /// The thread left its loop: no signal goes to it any more.
    ended: bool = false,
    tid: guard.ThreadId = undefined,
    cond: Cond = .{},
    /// Set by the main thread; read at each allocation and before the Roc call.
    stop: std.atomic.Value(bool) = .init(false),
    // The thread only (mapped by the main thread before it starts).
    stack: fiber.Stack,
    side: []align(16) u8,
    alt: []align(16) u8,
    base: fiber.Context = undefined,
    fib: fiber.Fiber = undefined,
    run_msg: []const u8 = &.{},
    in_job: bool = false,
    what: enum { job, serve, drop, chunk, setup, unlane } = .job,
    /// A lane: its contexts, one for each port and kernel (the thread only), and the chunk it
    /// runs now (`chunk`, `lane_box`, `lane_shared`).
    contexts: std.ArrayList(Context) = .empty,
    chunk: usize = 0,
    lane_box: ?*anyopaque = null,
    lane_shared: List = .{},
    lane_consts: List = .{},
    lane_kernel_now: u32 = 0,
    lane_sindex: u32 = 0,
    // A service thread: its port, its `Run`, its messages (under `M`), whether it steps one
    // (under `M`) and when a closed one is stopped (under `M`; 0: not closed).
    service: bool = false,
    port: u32 = 0,
    /// A service thread: its index in `main.services` (from its start), and the lane context of
    /// the forks it runs itself, for kernel `lane_kernel` at stamp `lane_stamp`.
    sindex: u32 = 0,
    lane: ?*anyopaque = null,
    lane_kernel: u32 = 0,
    lane_stamp: u64 = 0,
    /// A service thread: the fork it waits for (under `M`), and the forks it ran so far (the
    /// seed of shuffle mode).
    forking: ?*Run = null,
    forks: u64 = 0,
    state: ?*anyopaque = null,
    inbox: std.ArrayList([]u8) = .empty,
    busy: bool = false,
    stop_at: u64 = 0,
    outcome: Outcome = .none,
    out: []u8 = &.{},
    /// A job's answer: the buffer that holds `out`, and its status (`Ran`).
    out_hold: ?List = null,
    out_ok: bool = true,
    why: [MSG_MAX]u8 = undefined,
    why_len: usize = 0,
    /// The heap of the Roc code that runs now (null: the shared heap).
    roc_heap: ?*heap.Heap = null,
    /// The heap of the service thread, or of the job that runs on the lane.
    own_heap: ?*heap.Heap = null,
    /// The limit of `own_heap` in bytes (0: none).
    memory: usize = 0,
};

/// `service`: `job` is the port; `failed`: the start gave no `Run`.
/// A job's `out` is held by `hold` when it is set (`Ran`), and `ok` is its status.
/// `heaped`: the job ran on a heap of its own, so a stop or a crash leaks nothing.
const Reply = struct { thread: u32, job: u64, outcome: Outcome, out: []u8, why: []u8, service: bool = false, failed: bool = false, hold: ?List = null, ok: bool = true, heaped: bool = false };

/// Where the answer of a message goes.
const Origin = union(enum) {
    /// The job of `open` or `ask`.
    job: u64,
    post: struct { stamp: u64, frame: u64 },
};

const Port = struct {
    id: u32,
    thread: u32,
    pending: std.ArrayList(Origin) = .empty,
    /// `ON_QUIT` is `Finish`: the port holds a quit while it is open (`quitWork`).
    holds_quit: bool = false,
    /// The start was answered.
    open: bool = false,
    told: bool = false,
};

/// A lane's context for the kernel `kernel` of port `port` at stamp `stamp` (a `Lane` box).
const Context = struct { port: u32, kernel: u32, stamp: u64, box: *anyopaque };

/// A fork that lanes help with (docs/design/perf/worker-fork-join.md 5.1): a thread takes chunk
/// `i` with one atomic add on `next` and writes its result to `results[i]`; the one that makes
/// `left` 0 wakes the service thread. Under `M`: `lanes` (lanes in it now), `failed`, `why`,
/// `abandoned` (the service thread left it: the last lane out frees it).
pub const Run = struct {
    fork: Fork,
    port: u32,
    sindex: u32,
    next: std.atomic.Value(usize) = .init(0),
    left: std.atomic.Value(usize),
    results: []List,
    lanes: u32 = 0,
    failed: bool = false,
    abandoned: bool = false,
    /// Its service thread ended while lanes were in it, so the last lane out frees it.
    orphan: bool = false,
    why: [MSG_MAX]u8 = undefined,
    why_len: usize = 0,
    cond: Cond = .{},
};

/// The FIFO of work for lanes (under `M`): a job (its id and message), or a fork with chunks
/// that no thread took yet.
/// A job's `memory` is the limit of its heap in bytes (0: none).
const Ticket = union(enum) { job: struct { id: u64, msg: []u8, memory: usize }, fork: *Run };

const State = enum { queued, running, finishing, done };

const Job = struct {
    id: u64,
    asker: u64,
    name: []u8,
    finish: bool,
    /// `ON_QUIT` is `Finish` (`quitWork`).
    holds_quit: bool = false,
    /// Clock ns; 0: none.
    deadline: u64,
    /// Unused: the message is in its ticket until a thread takes it.
    msg: []u8,
    /// `queued` until it ends: a job that is not in `tickets` runs on the thread whose `job` is
    /// its id (`whereIs`).
    state: State = .queued,
    waiter: ?Waiter = null,
    /// 0 while pending; then 200, 7 timed out, 11 lost.
    status: u16 = 0,
    /// 200: the output; 11: why. `hold` holds the output when set (`Ran`).
    body: []u8 = &.{},
    hold: ?List = null,
    /// Kinds 150 and 152: the port; `opens`: the job of the start (answered with `num` the port).
    port: u32 = 0,
    opens: bool = false,
};

/// An answer of kind 141, borrowed until `release`. `hold`: the host buffer of `body` (a `Ran`),
/// which the host may take a reference of to give the output on with no copy.
pub const Answer = struct { status: u16, num: u64 = 0, body: []const u8 = &.{}, text: []const u8 = &.{}, hold: ?List = null };

var M: Mutex = .{};
/// Signaled when a reply is queued (`waitReply`).
var DONE: Cond = .{};
/// Lanes wait on it for a ticket (under `M`).
var WORK: Cond = .{};
var tickets: std.ArrayList(Ticket) = .empty;
/// Lanes that wait on `WORK` (under `M`): for the wakes of a service thread only. `pump` counts
/// the lanes of `pool` that wait or did not start yet (`Thread.idle`, `ready`).
var idle_lanes: u32 = 0;
/// A service thread wants more lanes: the main thread starts them at its next `pump`.
var spawn_wanted = false;
/// Check builds and tests: each service thread runs its forks itself, the chunks in a seeded
/// random order, on a fresh or a used lane context at random (`BOINK_FORK_SHUFFLE=SEED`).
pub var shuffle_seed: ?u64 = null;
/// Chunks and results that the platform glue copied because they were not unique (check builds
/// count them; `RocHooks`).
pub var fork_copies = std.atomic.Value(u32).init(0);
/// Job answers that the platform glue copied because they were not unique (`RocHooks.ran`); 0
/// when every answer moves (perf-010 P13).
pub var job_copies = std.atomic.Value(u32).init(0);
/// Check hosts (perf-010 T4): the Roc allocations and requested bytes of this thread so far
/// (DVUI's spec host: `roc.frame_allocs`, `frame_bytes`). Null: service steps are not counted.
pub var roc_counts: ?*const fn () [2]usize = null;

/// The service steps since the last `reset` (perf-010 T4; with `roc_counts`): their number, and
/// the most Roc allocations and requested bytes of one step. A step counts its Roc calls only
/// (`roc_service` and the joins of its forks), not the lists the host makes for them, nor the
/// lanes' kernels. Specs: `(host expect service-stats NAME [max] N)`.
pub const ServiceStats = struct {
    steps: std.atomic.Value(u32) = .init(0),
    allocs: std.atomic.Value(u32) = .init(0),
    bytes: std.atomic.Value(u32) = .init(0),

    pub fn add(s: *ServiceStats, allocs: usize, bytes_: usize) void {
        _ = s.steps.fetchAdd(1, .monotonic);
        _ = s.allocs.fetchMax(@truncate(allocs), .monotonic);
        _ = s.bytes.fetchMax(@truncate(bytes_), .monotonic);
    }

    /// `steps`, `allocs` or `bytes`; null for another name.
    pub fn get(s: *const ServiceStats, name: []const u8) ?u32 {
        if (std.mem.eql(u8, name, "steps")) return s.steps.load(.monotonic);
        if (std.mem.eql(u8, name, "allocs")) return s.allocs.load(.monotonic);
        if (std.mem.eql(u8, name, "bytes")) return s.bytes.load(.monotonic);
        return null;
    }

    pub fn reset(s: *ServiceStats) void {
        s.steps.store(0, .monotonic);
        s.allocs.store(0, .monotonic);
        s.bytes.store(0, .monotonic);
    }
};
pub var service_stats: ServiceStats = .{};
/// The Roc allocations and bytes of the step that runs on this thread (`counted`).
threadlocal var step_roc: [2]usize = .{ 0, 0 };

/// Around a Roc call of a service step: `before` is `roc_counts` before it.
fn counted(before: ?[2]usize) void {
    const b = before orelse return;
    const now = roc_counts.?();
    step_roc[0] += now[0] - b[0];
    step_roc[1] += now[1] - b[1];
}

fn countsNow() ?[2]usize {
    return if (roc_counts) |f| f() else null;
}

var replies: std.ArrayList(Reply) = .empty;
var closed = false;
var wake_asked = false;

// The main thread only.
var pool: std.ArrayList(*Thread) = .empty;
var jobs: std.ArrayList(*Job) = .empty;
var job_serial: u64 = 0;
var thread_serial: u32 = 0;
var limit_set: u32 = 0;
/// Threads out of the pool that have not ended yet, as far as the main thread knows.
var zombies: u32 = 0;
/// Jobs that were stopped or lost: what they held leaks.
var leaked: u32 = 0;
var ports: std.ArrayList(*Port) = .empty;
var port_serial: u32 = 0;
/// Service threads that live (under `M`; a thread takes itself out before it ends).
var services: std.ArrayList(*Thread) = .empty;
/// Some job thread was started: the runtime hooks look at the thread-local state.
var ANY: bool = false;

threadlocal var T: ?*Thread = null;

fn gpa() std.mem.Allocator {
    return cfg.gpa;
}

fn oom() noreturn {
    cfg.fatal("jobs: out of memory");
}

fn lock() void {
    if (is_windows) return AcquireSRWLockExclusive(&M);
    _ = pthread_mutex_lock(&M);
}
fn unlock() void {
    if (is_windows) return ReleaseSRWLockExclusive(&M);
    _ = pthread_mutex_unlock(&M);
}
fn condWait(cv: *Cond) void {
    if (is_windows) {
        _ = SleepConditionVariableSRW(cv, &M, std.math.maxInt(u32), 0);
        return;
    }
    _ = pthread_cond_wait(cv, &M);
}
fn condSignal(cv: *Cond) void {
    if (is_windows) return WakeConditionVariable(cv);
    _ = pthread_cond_signal(cv);
}
fn condBroadcast(cv: *Cond) void {
    if (is_windows) return WakeAllConditionVariable(cv);
    _ = pthread_cond_broadcast(cv);
}
/// Under `M`: wait on `cv` at most `ms` of real time.
fn condWaitMs(cv: *Cond, ms: u64) void {
    if (is_windows) {
        _ = SleepConditionVariableSRW(cv, &M, @intCast(ms), 0);
        return;
    }
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_REALTIME, &ts);
    const end_ns = @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec)) + ms * std.time.ns_per_ms;
    const abs: Timespec = .{ .sec = @intCast(end_ns / std.time.ns_per_s), .nsec = @intCast(end_ns % std.time.ns_per_s) };
    _ = pthread_cond_timedwait(cv, &M, &abs);
}

/// Trace lines only in a test build (a root that declares `boink_test_entries`): 0 B in a release.
const TRACE = @hasDecl(@import("root"), "boink_test_entries");

fn trace(comptime f: []const u8, args: anytype) void {
    if (!TRACE) return;
    const n = cfg.note orelse return;
    var buf: [300]u8 = undefined;
    n(std.fmt.bufPrint(&buf, f, args) catch "job: (trace too long)");
}

// ---------------------------------------------------------------- start and end

/// Before the first job, on the main thread (after the guard is installed).
pub fn init(config: Config) void {
    cfg = config;
    closed = false;
    if (getenv("BOINK_FORK_SHUFFLE")) |v| shuffle_seed = std.fmt.parseInt(u64, std.mem.sliceTo(v, 0), 10) catch null;
    if (!ON) guard.installStop();
    ON = true;
}

/// Teardown: every thread stops and ends; nothing it answers afterwards is delivered.
pub fn deinit() void {
    if (!ON) return;
    lock();
    closed = true;
    const rs = replies.toOwnedSlice(gpa()) catch oom();
    // The jobs that wait go; a fork's ticket goes with its service (what it held leaks).
    for (tickets.items) |k| switch (k) {
        .job => |j| gpa().free(j.msg),
        .fork => {},
    };
    tickets.clearAndFree(gpa());
    spawn_wanted = false;
    unlock();
    for (rs) |r| freeReply(r);
    gpa().free(rs);
    if (services_()) |s| s.end();
    while (pool.items.len > 0) stopThread(pool.items[0], "teardown");
    while (jobs.items.len > 0) freeJob(jobs.items[0]);
    jobs.deinit(gpa());
    pool.deinit(gpa());
    jobs = .empty;
    pool = .empty;
    zombies = 0;
}

fn freeReply(r: Reply) void {
    freeOut(r.out, r.hold);
    gpa().free(r.why);
}

/// Free a job's answer: its host buffer, or its block of `gpa`.
fn freeOut(out: []u8, hold: ?List) void {
    if (hold) |h| return cfg.drop.?(h);
    gpa().free(out);
}

// ---------------------------------------------------------------- the pool size

fn defaultLimit() u32 {
    if (getenv("BOINK_WORKERS")) |v| {
        if (std.fmt.parseInt(u32, std.mem.sliceTo(v, 0), 10)) |n| {
            if (n >= 1) return @min(n, 64);
        } else |_| {}
    }
    // _SC_NPROCESSORS_ONLN: 58 in libSystem, 84 in glibc and bionic.
    const n: i64 = if (is_windows) @intCast(std.Thread.getCpuCount() catch 2) else sysconf(if (builtin.os.tag.isDarwin()) 58 else 84);
    return @intCast(std.math.clamp(n - 1, 1, 16));
}

pub fn limit() u32 {
    if (limit_set == 0) limit_set = defaultLimit();
    return limit_set;
}

/// At most `n` threads (the spec step `worker-pool N`).
pub fn setLimit(n: u32) void {
    limit_set = @max(n, 1);
}

// ---------------------------------------------------------------- kinds 140 to 142

/// Kind 140 from task `asker`: `spec` is `NAME\tTIMEOUT_MS\tON_CANCEL\tMEMORY_MIB\tON_QUIT[\t...]`,
/// `input` the bytes (copied). The job's id.
pub fn submit(asker: u64, spec: []const u8, input: []const u8) u64 {
    var it = std.mem.splitScalar(u8, spec, '\t');
    const name = it.next() orelse "";
    const timeout = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
    const finish = std.mem.eql(u8, it.next() orelse "0", "1");
    const memory = memoryOf(it.next() orelse "0");
    const holds_quit = std.mem.eql(u8, it.next() orelse "0", "1");
    const msg = gpa().alloc(u8, name.len + 1 + input.len) catch oom();
    @memcpy(msg[0..name.len], name);
    msg[name.len] = 0;
    @memcpy(msg[name.len + 1 ..], input);
    job_serial += 1;
    const j = gpa().create(Job) catch oom();
    j.* = .{
        .id = job_serial,
        .asker = asker,
        .name = gpa().dupe(u8, name) catch oom(),
        .finish = finish,
        .holds_quit = holds_quit,
        .deadline = if (timeout == 0) 0 else cfg.clock() +| timeout *| std.time.ns_per_ms,
        .msg = msg,
    };
    j.msg = &.{};
    jobs.append(gpa(), j) catch oom();
    lock();
    tickets.append(gpa(), .{ .job = .{ .id = j.id, .msg = msg, .memory = memory } }) catch oom();
    if (idle_lanes > 0) condSignal(&WORK);
    unlock();
    trace("job {d} {s}: asked", .{ j.id, j.name });
    pump();
    return j.id;
}

/// The `MEMORY_MIB` field of kinds 140 and 150 in bytes (0, or not a number: no limit).
fn memoryOf(field: []const u8) usize {
    const mib = std.fmt.parseInt(usize, field, 10) catch return 0;
    return std.math.mul(usize, mib, 1 << 20) catch 0;
}

fn find(id: u64) ?*Job {
    for (jobs.items) |j| if (j.id == id) return j;
    return null;
}

/// Kind 141: the answer of job `id`, if it has one (a job that went: canceled).
pub fn answerOf(id: u64) ?Answer {
    const j = find(id) orelse return .{ .status = 2 };
    return switch (j.status) {
        0 => null,
        200 => .{ .status = 200, .num = if (j.opens) j.port else 0, .body = j.body, .hold = j.hold },
        else => .{ .status = j.status, .text = j.body },
    };
}

/// The asking task waits for job `id` in `w` (null: no more).
pub fn setWaiter(id: u64, w: ?Waiter) void {
    if (find(id)) |j| j.waiter = w;
}

/// After the asker read the answer of job `id`: the job goes.
pub fn release(id: u64) void {
    if (find(id)) |j| if (j.status != 0) freeJob(j);
}

/// Kind 142, or the asker stopped waiting: job `id` is canceled.
pub fn cancel(id: u64) void {
    if (find(id)) |j| _ = cancelJob(j);
    pump();
}

/// Task `task` was canceled or ended: its jobs go (`on_cancel`).
pub fn askerGone(task: u64) void {
    var n: usize = 0;
    while (n < jobs.items.len) {
        const j = jobs.items[n];
        if (j.asker == task and j.state != .finishing) {
            if (cancelJob(j)) continue;
        }
        n += 1;
    }
    pump();
}

/// True when the job was freed (the list shrank). The caller pumps.
fn cancelJob(j: *Job) bool {
    j.waiter = null;
    if (j.port != 0) {
        // A canceled open closes the port, also one whose answer was not read. A canceled
        // ask drops its answer: the message stays in the service's queue.
        const id = j.port;
        const opens = j.opens;
        freeJob(j);
        if (opens) close(id);
        return true;
    }
    switch (j.state) {
        .queued, .running => switch (whereIs(j.id)) {
            .queued => {
                trace("job {d} {s}: canceled while queued", .{ j.id, j.name });
                freeJob(j);
                return true;
            },
            .running => |t| {
                if (j.finish) {
                    j.state = .finishing;
                    if (j.deadline == 0) j.deadline = cfg.clock() +| FINISH_NS;
                    trace("job {d} {s}: canceled; finishing", .{ j.id, j.name });
                    return false;
                }
                stopThread(t, "canceled");
                freeJob(j);
                return true;
            },
            // It ended; its reply is not delivered yet, and finds no job.
            .gone => {
                freeJob(j);
                return true;
            },
        },
        .finishing => return false,
        .done => {
            freeJob(j);
            return true;
        },
    }
}

/// Where job `id` is now (main thread): in `tickets` (taken out: `queued`), on a thread, or gone.
fn whereIs(id: u64) union(enum) { queued, running: *Thread, gone } {
    lock();
    defer unlock();
    for (tickets.items, 0..) |k, n| switch (k) {
        .job => |x| if (x.id == id) {
            gpa().free(x.msg);
            _ = tickets.orderedRemove(n);
            return .queued;
        },
        .fork => {},
    };
    for (pool.items) |t| if (t.job == id) return .{ .running = t };
    return .gone;
}

fn freeJob(j: *Job) void {
    for (jobs.items, 0..) |x, k| if (x == j) {
        _ = jobs.swapRemove(k);
        break;
    };
    gpa().free(j.name);
    gpa().free(j.msg);
    freeOut(j.body, j.hold);
    gpa().destroy(j);
}

fn settle(j: *Job, status: u16) void {
    j.status = status;
    j.state = .done;
    if (j.waiter) |w| {
        j.waiter = null;
        cfg.notify(w);
    }
}

// ---------------------------------------------------------------- services (kinds 150 and 151)

fn portOf(id: u32) ?*Port {
    for (ports.items) |p| if (p.id == id) return p;
    return null;
}

fn newJob(asker: u64, port: u32, opens: bool) *Job {
    job_serial += 1;
    const j = gpa().create(Job) catch oom();
    j.* = .{ .id = job_serial, .asker = asker, .name = &.{}, .finish = false, .deadline = 0, .msg = &.{}, .state = .running, .port = port, .opens = opens };
    jobs.append(gpa(), j) catch oom();
    return j;
}

pub fn open(asker: u64, text: []const u8, input: []const u8) u64 {
    return services_().?.open(asker, text, input);
}

/// One message to port `id` from task `asker` (`Worker.call!`, kind 152): the job that waits for
/// its answer, or null when the port is closed or lost.
pub fn askPort(asker: u64, id: u64, bytes: []const u8) ?u64 {
    return (services_() orelse return null).ask(asker, id, bytes);
}

/// One message of a frame list (`Post`): its answer comes as one `mail` event.
pub fn post(id: u32, stamp: u64, frame: u64, bytes: []const u8) void {
    if (services_()) |s| s.post(id, stamp, frame, bytes);
}

/// Kind 151: the messages with no answer yet are refused, and the thread drops the `Run`.
pub fn close(id: u64) void {
    if (services_()) |s| s.close(id);
}

/// Kind 150 from task `asker`: `text` is `NAME\tTIMEOUT_MS\tON_CANCEL\tMEMORY_MIB\tON_QUIT[\t...]`
/// (the timeout and `ON_CANCEL` do not count), `input` the start bytes (copied). The id of the job that
/// answers it: 200 with `num` the port, 11 why the start failed. Only when `servicesOn`.
fn openService(asker: u64, text: []const u8, input: []const u8) u64 {
    port_serial += 1;
    const j = newJob(asker, port_serial, true);
    var it = std.mem.splitScalar(u8, text, '\t');
    const name = it.next().?;
    _ = it.next();
    _ = it.next();
    const memory = memoryOf(it.next() orelse "0");
    const holds_quit = std.mem.eql(u8, it.next() orelse "0", "1");
    const msg = gpa().alloc(u8, name.len + 1 + input.len) catch oom();
    @memcpy(msg[0..name.len], name);
    msg[name.len] = 0;
    @memcpy(msg[name.len + 1 ..], input);
    const t = spawnService(port_serial, msg, memory) orelse {
        gpa().free(msg);
        j.body = gpa().dupe(u8, "no service thread could be started") catch oom();
        settle(j, 11);
        return j.id;
    };
    const p = gpa().create(Port) catch oom();
    p.* = .{ .id = port_serial, .thread = t, .holds_quit = holds_quit };
    p.pending.append(gpa(), .{ .job = j.id }) catch oom();
    ports.append(gpa(), p) catch oom();
    trace("service {d} {s}: opening", .{ p.id, name });
    return j.id;
}

fn askService(asker: u64, id: u64, bytes: []const u8) ?u64 {
    const p = portOf(std.math.cast(u32, id) orelse return null) orelse return null;
    const j = newJob(asker, p.id, false);
    send(p, .{ .job = j.id }, bytes);
    return j.id;
}

fn postService(id: u32, stamp: u64, frame: u64, bytes: []const u8) void {
    const p = portOf(id) orelse return mail(id, stamp, frame, 12, "");
    send(p, .{ .post = .{ .stamp = stamp, .frame = frame } }, bytes);
}

fn mail(port: u32, stamp: u64, frame: u64, status: u32, data: []const u8) void {
    if (hooks.event) |f| f(.{ .mail = .{ .port = port, .stamp = stamp, .frame = frame, .status = status, .data = data } });
}

fn send(p: *Port, o: Origin, bytes: []const u8) void {
    p.pending.append(gpa(), o) catch oom();
    const msg = gpa().dupe(u8, bytes) catch oom();
    lock();
    // A thread that is gone left a reply that loses the port and answers the rest.
    if (serviceThread(p.thread)) |t| {
        t.inbox.append(gpa(), msg) catch oom();
        condSignal(&t.cond);
    } else gpa().free(msg);
    unlock();
    if (p.pending.items.len > BEHIND and !p.told) {
        p.told = true;
        if (hooks.event) |f| f(.{ .behind = .{ .port = p.id, .depth = @intCast(p.pending.items.len) } });
    }
}

/// Under `M`.
fn serviceThread(serial: u32) ?*Thread {
    for (services.items) |t| if (t.serial == serial) return t;
    return null;
}

/// The answer of a message that gets none from the service.
fn refuse(port: u32, o: Origin, status: u16, why: []const u8) void {
    switch (o) {
        .job => |id| if (find(id)) |j| {
            j.body = gpa().dupe(u8, why) catch oom();
            settle(j, status);
        },
        .post => |m| mail(port, m.stamp, m.frame, status, why),
    }
}

fn freePort(p: *Port) void {
    for (ports.items, 0..) |x, k| if (x == p) {
        _ = ports.orderedRemove(k);
        break;
    };
    p.pending.deinit(gpa());
    gpa().destroy(p);
}

/// The port goes: the first waiting message is answered `status` and `why`, the rest 12.
fn endPort(p: *Port, status: u16, why: []const u8) void {
    for (p.pending.items, 0..) |o, n| refuse(p.id, o, if (n == 0) status else 12, if (n == 0) why else "");
    freePort(p);
}

fn closeService(id: u64) void {
    const p = portOf(std.math.cast(u32, id) orelse return) orelse return;
    lock();
    if (serviceThread(p.thread)) |t| quit(t, cfg.clock() +| CLOSE_NS);
    unlock();
    trace("service {d}: closed", .{p.id});
    endPort(p, 12, "");
}

/// Under `M`: the messages not stepped go, and the thread ends after its step.
fn quit(t: *Thread, stop_at: u64) void {
    for (t.inbox.items) |m| gpa().free(m);
    t.inbox.clearRetainingCapacity();
    t.quit = true;
    t.stop_at = stop_at;
    condSignal(&t.cond);
}

/// Under `M`: stop the step of a closed service; its `Run` leaks.
fn halt(t: *Thread) void {
    t.stop_at = 0;
    if (!t.busy) return;
    leaked += 1;
    t.stop.store(true, .release);
    if (t.ready) guard.interrupt(t.tid);
}

fn serviceReply(r: Reply) void {
    const p = portOf(@intCast(r.job)) orelse return gpa().free(r.out);
    if (p.thread != r.thread or p.pending.items.len == 0) return gpa().free(r.out);
    if (r.outcome != .done) {
        leaked += 1;
        gpa().free(r.out);
        trace("service {d}: lost ({s})", .{ p.id, r.why });
        if (p.open) if (hooks.event) |f| f(.{ .lost = .{ .port = p.id, .text = r.why } });
        return endPort(p, 11, r.why);
    }
    if (r.failed) {
        defer gpa().free(r.out);
        trace("service {d}: start failed ({s})", .{ p.id, r.out });
        return endPort(p, 11, if (r.out.len == 0) "no services in main" else r.out);
    }
    const o = p.pending.orderedRemove(0);
    p.open = true;
    switch (o) {
        .job => |id| if (find(id)) |j| {
            j.body = r.out;
            settle(j, 200);
        } else gpa().free(r.out),
        .post => |m| {
            mail(p.id, m.stamp, m.frame, 200, r.out);
            gpa().free(r.out);
        },
    }
}

fn spawnService(port: u32, msg: []u8, memory: usize) ?u32 {
    const t = newThread() orelse return null;
    t.service = true;
    t.port = port;
    t.memory = memory;
    t.inbox.append(gpa(), msg) catch oom();
    lock();
    services.append(gpa(), t) catch oom();
    unlock();
    if (!startThread(t)) {
        lock();
        _ = services.pop();
        unlock();
        t.inbox.clearRetainingCapacity();
        freeThread(t);
        return null;
    }
    trace("service thread {d}: started", .{t.serial});
    return t.serial;
}

/// Teardown: every port goes with no answer; a service that waits drops its `Run` before this
/// returns, one that steps is stopped.
fn endServices() void {
    while (ports.items.len > 0) freePort(ports.items[0]);
    lock();
    for (services.items) |t| {
        quit(t, 0);
        halt(t);
    }
    // At most 2 s for the threads to end.
    var n: usize = 0;
    while (services.items.len > 0 and n < 200) : (n += 1) doneWait(10);
    unlock();
    ports.deinit(gpa());
    ports = .empty;
}

/// Under `M`: wait until a thread signals, at most `ms` of real time.
fn doneWait(ms: u64) void {
    if (is_windows) {
        _ = SleepConditionVariableSRW(&DONE, &M, @intCast(ms), 0);
        return;
    }
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_REALTIME, &ts);
    const end_ns = @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec)) + ms * std.time.ns_per_ms;
    const abs: Timespec = .{ .sec = @intCast(end_ns / std.time.ns_per_s), .nsec = @intCast(end_ns % std.time.ns_per_s) };
    _ = pthread_cond_timedwait(&DONE, &M, &abs);
}

// ---------------------------------------------------------------- placement

/// Main thread: start lanes for the tickets that no idle lane can take, up to `limit`.
fn pump() void {
    lock();
    spawn_wanted = false;
    var want: usize = 0;
    var jobs_queued = false;
    for (tickets.items) |k| switch (k) {
        .job => {
            want += 1;
            jobs_queued = true;
        },
        .fork => |r| want += r.fork.chunks.len -| r.next.load(.acquire),
    };
    unlock();
    while (true) {
        var free: usize = 0;
        lock();
        for (pool.items) |t| {
            if (t.idle or !t.ready) free += 1;
        }
        unlock();
        if (want <= free or pool.items.len + zombies >= limit()) break;
        if (spawn() == null) break;
    }
    if (jobs_queued and pool.items.len == 0 and zombies == 0) loseQueue("no job thread could be started");
}

fn loseQueue(why: []const u8) void {
    var lost_ids: std.ArrayList(u64) = .empty;
    defer lost_ids.deinit(gpa());
    lock();
    var n: usize = 0;
    while (n < tickets.items.len) switch (tickets.items[n]) {
        .job => |x| {
            gpa().free(x.msg);
            lost_ids.append(gpa(), x.id) catch oom();
            _ = tickets.orderedRemove(n);
        },
        .fork => n += 1,
    };
    unlock();
    for (lost_ids.items) |id| if (find(id)) |j| {
        j.body = gpa().dupe(u8, why) catch oom();
        trace("job {d} {s}: lost ({s})", .{ j.id, j.name, why });
        settle(j, 11);
    };
}

fn spawn() ?*Thread {
    const t = newThread() orelse return null;
    if (!startThread(t)) {
        freeThread(t);
        return null;
    }
    pool.append(gpa(), t) catch oom();
    trace("job thread {d}: started", .{t.serial});
    return t;
}

fn newThread() ?*Thread {
    const stack = fiber.Stack.map(JOB_STACK, JOB_GUARD) catch return null;
    const side = gpa().alignedAlloc(u8, .@"16", SIDE_STACK) catch oom();
    const alt = gpa().alignedAlloc(u8, .@"16", SIDE_STACK) catch oom();
    thread_serial += 1;
    const t = gpa().create(Thread) catch oom();
    t.* = .{ .serial = thread_serial, .stack = stack, .side = side, .alt = alt };
    ANY = true;
    return t;
}

fn freeThread(t: *Thread) void {
    t.inbox.deinit(gpa());
    t.contexts.deinit(gpa());
    t.stack.unmap();
    gpa().free(t.side);
    gpa().free(t.alt);
    gpa().destroy(t);
}

/// Start a detached thread on `threadMain`.
fn startThread(t: *Thread) bool {
    if (is_windows) {
        const Win = struct {
            fn run(a: *Thread) void {
                _ = threadMain(a);
            }
        };
        const th = std.Thread.spawn(.{ .stack_size = THREAD_STACK }, Win.run, .{t}) catch return false;
        th.detach();
        return true;
    }
    var attr: c.pthread_attr_t = undefined;
    _ = pthread_attr_init(&attr);
    _ = pthread_attr_setstacksize(&attr, THREAD_STACK);
    var id: usize = 0;
    const rc = pthread_create(&id, &attr, &threadMain, t);
    _ = pthread_attr_destroy(&attr);
    if (rc != 0) return false;
    _ = pthread_detach(id);
    return true;
}

/// Take `t` out of the pool and stop it: its Roc code is left, then it ends. The main thread
/// never touches it again (the thread frees it).
fn stopThread(t: *Thread, why: []const u8) void {
    for (pool.items, 0..) |x, k| if (x == t) {
        _ = pool.orderedRemove(k);
        break;
    };
    zombies += 1;
    trace("job thread {d}: stopped ({s})", .{ t.serial, why });
    lock();
    // A job's heap goes with the job. A lane's chunk allocated in the shared heap, which keeps those blocks.
    if (t.job == 0 or !heap.on()) leaked += 1;
    t.detached = true;
    t.quit = true;
    t.stop.store(true, .release);
    condSignal(&t.cond);
    condBroadcast(&WORK);
    if (t.ready and !t.ended) guard.interrupt(t.tid);
    unlock();
}

// ---------------------------------------------------------------- deadlines

/// The earliest deadline of a job in flight (clock ns).
pub fn nextDeadline() ?u64 {
    var d: ?u64 = null;
    for (jobs.items) |j| {
        if (j.deadline == 0 or j.state == .done) continue;
        d = if (d) |x| @min(x, j.deadline) else j.deadline;
    }
    if (services_()) |s| if (s.deadline()) |x| {
        d = if (d) |y| @min(x, y) else x;
    };
    return d;
}

fn stopDeadline() ?u64 {
    var d: ?u64 = null;
    lock();
    defer unlock();
    for (services.items) |t| {
        if (t.stop_at != 0) d = if (d) |x| @min(x, t.stop_at) else t.stop_at;
    }
    return d;
}

fn haltDue(now: u64) void {
    var lanes: std.ArrayList(*Thread) = .empty;
    defer lanes.deinit(gpa());
    lock();
    for (services.items) |t| {
        if (t.stop_at != 0 and t.stop_at <= now) {
            // The lanes that still run chunks of its fork are stopped too.
            if (t.forking) |r| for (pool.items) |p| if (p.fork == r) lanes.append(gpa(), p) catch oom();
            halt(t);
        }
    }
    unlock();
    for (lanes.items) |p| stopThread(p, "a closed service's chunk overran");
}

/// Jobs past their deadline are answered 7 (a running one is stopped); a finishing one stops.
pub fn expire(now: u64) void {
    if (services_()) |s| s.expire(now);
    var n: usize = 0;
    while (n < jobs.items.len) {
        const j = jobs.items[n];
        if (j.deadline == 0 or j.deadline > now or j.state == .done) {
            n += 1;
            continue;
        }
        j.deadline = 0;
        switch (j.state) {
            .queued, .running => {
                switch (whereIs(j.id)) {
                    .running => |t| stopThread(t, "timed out"),
                    else => {},
                }
                trace("job {d} {s}: timed out", .{ j.id, j.name });
                settle(j, 7);
                pump();
            },
            .finishing => {
                switch (whereIs(j.id)) {
                    .running => |t| stopThread(t, "finishing job overran"),
                    else => {},
                }
                freeJob(j);
                pump();
                continue;
            },
            .done => {},
        }
        n += 1;
    }
}

// ---------------------------------------------------------------- answers (main thread)

/// After `wake` (or `waitReply`): every queued reply is delivered.
pub fn deliver() void {
    if (!ON) return;
    lock();
    const rs = replies.toOwnedSlice(gpa()) catch oom();
    wake_asked = false;
    unlock();
    defer gpa().free(rs);
    for (rs) |r| {
        defer gpa().free(r.why);
        if (r.service) {
            services_().?.reply(r);
            continue;
        }
        if (r.outcome == .ended) {
            // A thread of a run before `deinit` may end after the next `init`.
            zombies -|= 1;
            trace("job thread {d}: ended", .{r.thread});
            continue;
        }
        const job = find(r.job) orelse {
            freeOut(r.out, r.hold);
            continue;
        };
        if (job.status != 0) {
            freeOut(r.out, r.hold);
            continue;
        }
        if (r.outcome != .done and !r.heaped) leaked += 1;
        switch (job.state) {
            .queued, .running => if (r.outcome == .done) answered(job, r) else {
                freeOut(r.out, r.hold);
                job.body = gpa().dupe(u8, r.why) catch oom();
                trace("job {d} {s}: lost ({s})", .{ job.id, job.name, r.why });
                settle(job, 11);
            },
            .finishing => {
                trace("job {d} {s}: {s} after its cancel; dropped", .{ job.id, job.name, if (r.outcome == .done) "answered" else "lost" });
                freeOut(r.out, r.hold);
                freeJob(job);
            },
            else => freeOut(r.out, r.hold),
        }
    }
    pump();
}

/// The `Ran` of a job: the job keeps its buffer as its body, with no copy (perf-010 P13).
fn answered(job: *Job, r: Reply) void {
    job.body = r.out;
    job.hold = r.hold;
    if (r.ok) {
        trace("job {d} {s}: answered", .{ job.id, job.name });
        return settle(job, 200);
    }
    trace("job {d} {s}: lost ({s})", .{ job.id, job.name, job.body });
    settle(job, 11);
}

/// Jobs in flight, or stopped threads that have not ended.
/// Under `M`.
fn busy() bool {
    if (tickets.items.len > 0 or zombies > 0 or waitingPorts()) return true;
    for (pool.items) |t| if (t.job != 0) return true;
    return false;
}

/// Test builds (`await-work`): 1 a reply waits (call `deliver`), 0 nothing in flight, 2 none
/// came within `ms` of real time.
pub fn waitReply(ms: u64) u32 {
    if (!ON) return 0;
    if (is_windows) return winWaitReply(ms);
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_REALTIME, &ts);
    const end_ns = @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec)) + ms * std.time.ns_per_ms;
    const abs: Timespec = .{ .sec = @intCast(end_ns / std.time.ns_per_s), .nsec = @intCast(end_ns % std.time.ns_per_s) };
    lock();
    defer unlock();
    while (true) {
        if (replies.items.len > 0 or spawn_wanted) return 1;
        if (!busy()) return 0;
        if (pthread_cond_timedwait(&DONE, &M, &abs) != 0) return if (replies.items.len > 0 or spawn_wanted) 1 else if (busy()) 2 else 0;
    }
}

fn winWaitReply(ms: u64) u32 {
    const end_ns = os.monoNs() + ms * std.time.ns_per_ms;
    lock();
    defer unlock();
    while (true) {
        if (replies.items.len > 0 or spawn_wanted) return 1;
        if (!busy()) return 0;
        const now = os.monoNs();
        const left: u32 = if (now >= end_ns) 0 else @intCast(@min((end_ns - now) / std.time.ns_per_ms + 1, std.math.maxInt(u32) - 1));
        if (left == 0 or SleepConditionVariableSRW(&DONE, &M, left, 0) == 0) return if (replies.items.len > 0) 1 else if (busy()) 2 else 0;
    }
}

/// Jobs stopped or lost so far: an end check allows leaked Roc memory when not 0.
pub fn leaks() u32 {
    return leaked;
}

/// Some port waits for an answer.
fn waitingPorts() bool {
    for (ports.items) |p| if (p.pending.items.len > 0) return true;
    return false;
}

/// Jobs in flight (queued or running), or messages of services with no answer.
pub fn inFlight() bool {
    for (jobs.items) |j| if (j.state != .done) return true;
    return waitingPorts();
}

/// The work with `on_quit: Finish` that a quit waits for: jobs with no answer yet (also a
/// canceled one that finishes), and open ports.
pub fn quitWork() u32 {
    var n: u32 = 0;
    for (jobs.items) |j| n += @intFromBool(j.holds_quit and j.state != .done);
    for (ports.items) |p| n += @intFromBool(p.holds_quit);
    return n;
}

/// Threads and jobs now, for tests: the pool, the stopped threads not ended, queued, running.
pub fn counts() struct { live: usize, zombies: u32, queued: usize, running: usize } {
    var running: usize = 0;
    var queued: usize = 0;
    lock();
    defer unlock();
    for (pool.items) |t| {
        if (t.job != 0) running += 1;
    }
    for (tickets.items) |k| if (k == .job) {
        queued += 1;
    };
    return .{ .live = pool.items.len, .zombies = zombies, .queued = queued, .running = running };
}

// ---------------------------------------------------------------- the thread

fn threadMain(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const t: *Thread = @ptrCast(@alignCast(arg.?));
    T = t;
    const tid = guard.adoptThread(&onAbandon, t.side, t.alt);
    lock();
    t.tid = tid;
    t.ready = true;
    if (t.service) return services_().?.loop(t);
    while (true) {
        if (t.quit) break;
        if (tickets.items.len == 0) {
            idle_lanes += 1;
            t.idle = true;
            condWait(&WORK);
            t.idle = false;
            idle_lanes -= 1;
            continue;
        }
        switch (tickets.items[0]) {
            .job => |x| {
                _ = tickets.orderedRemove(0);
                t.job = x.id;
                unlock();
                t.what = .job;
                t.memory = x.memory;
                const heaped = runJobOnHeap(t, x.msg);
                gpa().free(x.msg);
                lock();
                if (closed or t.detached) break;
                const why = gpa().dupe(u8, t.why[0..t.why_len]) catch oom();
                replies.append(gpa(), .{ .thread = t.serial, .job = x.id, .outcome = t.outcome, .out = t.out, .why = why, .hold = t.out_hold, .ok = t.out_ok, .heaped = heaped }) catch oom();
                t.out = &.{};
                t.out_hold = null;
                t.job = 0;
                condSignal(&DONE);
                const ask = cfg.wake != null and !wake_asked;
                wake_asked = true;
                unlock();
                if (ask) cfg.wake.?();
                lock();
            },
            .fork => |r| {
                if (r.next.load(.acquire) >= r.fork.chunks.len) {
                    _ = tickets.orderedRemove(0);
                    continue;
                }
                r.lanes += 1;
                t.fork = r;
                const dead = deadContexts(t);
                unlock();
                for (dead) |box| dropContext(t, box);
                gpa().free(dead);
                laneFork(t, r);
                lock();
                t.fork = null;
                r.lanes -= 1;
                if (r.next.load(.acquire) >= r.fork.chunks.len) removeTicket(r);
                if (r.lanes == 0) {
                    if (r.orphan) freeRun(r) else condSignal(&r.cond);
                }
                if (closed or t.detached) break;
            },
        }
    }
    t.job = 0;
    freeOut(t.out, t.out_hold);
    t.out_hold = null;
    var ask = false;
    if (t.detached and !closed) {
        replies.append(gpa(), .{ .thread = t.serial, .job = 0, .outcome = .ended, .out = &.{}, .why = &.{} }) catch oom();
        condSignal(&DONE);
        ask = cfg.wake != null and !wake_asked;
        wake_asked = true;
    }
    t.ended = true;
    unlock();
    if (ask) cfg.wake.?();
    guard.leaveThread(t.alt);
    T = null;
    // What the contexts of a lane hold leaks: the app ends, or the lane was stopped.
    t.contexts.deinit(gpa());
    t.stack.unmap();
    gpa().free(t.side);
    gpa().free(t.alt);
    gpa().destroy(t);
    return null;
}

/// On the fiber of a service thread.
fn serviceBody(t: *Thread) void {
    if (t.what == .drop) {
        if (t.state) |s| hooks.unserve(s);
        t.state = null;
        if (t.lane) |l| hooks.unlane(l);
        t.lane = null;
        return;
    }
    // The step consumes the box: a step that is left leaks it.
    const state = t.state;
    t.state = null;
    step_roc = .{ 0, 0 };
    var r = hooks.serve(state, t.run_msg);
    if (state == null) t.sindex = r.service;
    while (r.fork) |f| {
        gpa().free(r.out);
        r = runFork(t, f);
    }
    t.state = r.run;
    t.out = r.out;
    // A step of a started service (not its start) counts.
    if (roc_counts != null and state != null) service_stats.add(step_roc[0], step_roc[1]);
}

/// One fork on the service thread (docs/design/perf/worker-fork-join.md 5.1): with 2 chunks or
/// more its ticket goes in the queue for the lanes, and the service thread takes chunks too
/// (it helps) until none is left; then it waits for the lanes, and calls the join with the
/// results in chunk order. A crash in a chunk, here or on a lane, loses the service, as a crash
/// in a step does (what the fork held leaks).
fn runFork(t: *Thread, f: Fork) Served {
    const n = f.chunks.len;
    if (n <= 1 or shuffle_seed != null) return runForkHere(t, f);
    shareChunks(t, f);
    const r = gpa().create(Run) catch lost(t, "out of memory");
    r.* = .{ .fork = f, .port = t.port, .sindex = t.sindex, .left = .init(n), .results = gpa().alloc(List, n) catch lost(t, "out of memory") };
    lock();
    t.forking = r;
    tickets.append(gpa(), .{ .fork = r }) catch oom();
    var woken: usize = 0;
    while (woken < @min(n - 1, idle_lanes)) : (woken += 1) condSignal(&WORK);
    var ask = false;
    if (idle_lanes < n - 1 and !spawn_wanted) {
        // More lanes: the main thread starts them at its next `pump`.
        spawn_wanted = true;
        condSignal(&DONE);
        ask = cfg.wake != null and !wake_asked;
        wake_asked = true;
    }
    unlock();
    if (ask) cfg.wake.?();
    while (true) {
        const i = r.next.fetchAdd(1, .acq_rel);
        if (i >= n) break;
        laneFor(t, f);
        // The call consumes the lane: a chunk that is left leaks it.
        const lane = t.lane.?;
        t.lane = null;
        const k = hooks.kernel(t.sindex, f.kernel, lane, f.shared, f.chunks[i]);
        t.lane = k.lane;
        r.results[i] = k.out;
        _ = r.left.fetchSub(1, .acq_rel);
    }
    lock();
    while (!r.failed and (r.left.load(.acquire) != 0 or r.lanes != 0)) {
        if (t.stop.load(.acquire)) {
            unlock();
            leave(t, .stopped, "stopped");
        }
        condWaitMs(&r.cond, 10);
    }
    removeTicket(r);
    if (r.failed) {
        var why: [MSG_MAX]u8 = undefined;
        const len = r.why_len;
        @memcpy(why[0..len], r.why[0..len]);
        unlock();
        lost(t, why[0..len]);
    }
    t.forking = null;
    unlock();
    const results = r.results;
    gpa().destroy(r);
    defer gpa().free(results);
    defer gpa().free(f.chunks);
    hooks.drop(f.consts);
    return hooks.join(f.join, results, f.shared);
}

/// The chunks of `f` in the service's heap are copied to the shared heap: a lane frees them
/// (a heap is for its own thread only).
fn shareChunks(t: *Thread, f: Fork) void {
    const h = t.roc_heap orelse return;
    defer t.roc_heap = h;
    for (f.chunks) |*ch| {
        if (!heap.owns(ch.a)) continue;
        const mine = ch.*;
        t.roc_heap = null;
        ch.* = hooks.copy(mine);
        t.roc_heap = h;
        hooks.drop(mine);
    }
}

/// The service thread's own lane for the kernel and stamp of `f`.
fn laneFor(t: *Thread, f: Fork) void {
    if (t.lane != null and t.lane_kernel == f.kernel and t.lane_stamp == f.stamp) return;
    if (t.lane) |l| hooks.unlane(l);
    t.lane = null;
    t.lane = hooks.setup(t.sindex, f.kernel, f.consts);
    t.lane_kernel = f.kernel;
    t.lane_stamp = f.stamp;
}

/// A fork with no lanes: each chunk on the service thread's own lane, in order. In shuffle mode
/// in a seeded random order, and on a fresh lane context at random (tests: order independence).
fn runForkHere(t: *Thread, f: Fork) Served {
    defer gpa().free(f.chunks);
    const n = f.chunks.len;
    const results = gpa().alloc(List, n) catch lost(t, "out of memory");
    defer gpa().free(results);
    const order = gpa().alloc(usize, n) catch lost(t, "out of memory");
    defer gpa().free(order);
    for (order, 0..) |*o, i| o.* = i;
    var prng = std.Random.DefaultPrng.init((shuffle_seed orelse 0) ^ (@as(u64, t.port) << 32) ^ t.forks);
    t.forks += 1;
    const shuffle = shuffle_seed != null;
    if (shuffle) prng.random().shuffle(usize, order);
    for (order) |i| {
        if (shuffle and prng.random().boolean()) {
            if (t.lane) |l| hooks.unlane(l);
            t.lane = null;
        }
        laneFor(t, f);
        // The call consumes the lane: a chunk that is left leaks it.
        const lane = t.lane.?;
        t.lane = null;
        const k = hooks.kernel(t.sindex, f.kernel, lane, f.shared, f.chunks[i]);
        t.lane = k.lane;
        results[i] = k.out;
    }
    hooks.drop(f.consts);
    return hooks.join(f.join, results, f.shared);
}

/// Under `M`: the ticket of `r` leaves the queue.
fn removeTicket(r: *Run) void {
    for (tickets.items, 0..) |k, n| switch (k) {
        .fork => |x| if (x == r) {
            _ = tickets.orderedRemove(n);
            return;
        },
        .job => {},
    };
}

/// Under `M`: the service thread left fork `r` (a crash, a stop): no lane takes a chunk of it
/// again. The lanes in it read its constant and shared bytes, which are in the service's heap:
/// the thread waits for them, but not at the teardown (then the last lane frees `r`, and the
/// heap stays: false). What it held leaks or goes with the heap.
fn abandon(r: *Run) bool {
    r.abandoned = true;
    r.next.store(r.fork.chunks.len, .release);
    removeTicket(r);
    while (r.lanes != 0 and !closed) condWaitMs(&r.cond, 10);
    if (r.lanes != 0) {
        r.orphan = true;
        return false;
    }
    freeRun(r);
    return true;
}

/// Under `M`.
fn freeRun(r: *Run) void {
    gpa().free(r.results);
    gpa().free(r.fork.chunks);
    gpa().destroy(r);
}

/// Under `M`: the first failure of a chunk of `r` (the text of `t`) ends the fork.
fn failRun(r: *Run, t: *Thread) void {
    if (!r.failed) {
        r.failed = true;
        r.why_len = t.why_len;
        @memcpy(r.why[0..t.why_len], t.why[0..t.why_len]);
    }
    r.next.store(r.fork.chunks.len, .release);
    condSignal(&r.cond);
}

/// A lane in fork `r`: chunks until none is left, on its context for the port and kernel (made
/// by `setup` at the first chunk, and again for a new stamp), with a copy of the shared bytes of
/// its own (Roc refcounts are not atomic, so lanes never share a list).
fn laneFork(t: *Thread, r: *Run) void {
    const f = r.fork;
    var i = r.next.fetchAdd(1, .acq_rel);
    if (i >= f.chunks.len) return;
    var ci: ?usize = null;
    for (t.contexts.items, 0..) |x, n| {
        if (x.port == r.port and x.kernel == f.kernel) ci = n;
    }
    if (ci) |n| if (t.contexts.items[n].stamp != f.stamp) {
        dropContext(t, t.contexts.items[n].box);
        _ = t.contexts.swapRemove(n);
        ci = null;
    };
    if (ci == null) {
        t.lane_sindex = r.sindex;
        t.lane_kernel_now = f.kernel;
        t.lane_consts = f.consts;
        t.what = .setup;
        runJob(t, "");
        if (t.outcome != .done) {
            lock();
            failRun(r, t);
            unlock();
            return;
        }
        t.contexts.append(gpa(), .{ .port = r.port, .kernel = f.kernel, .stamp = f.stamp, .box = t.lane_box.? }) catch oom();
        t.lane_box = null;
        ci = t.contexts.items.len - 1;
    }
    t.lane_shared = hooks.copy(f.shared);
    defer {
        hooks.drop(t.lane_shared);
        t.lane_shared = .{};
    }
    while (i < f.chunks.len) : (i = r.next.fetchAdd(1, .acq_rel)) {
        t.lane_box = t.contexts.items[ci.?].box;
        t.chunk = i;
        t.what = .chunk;
        runJob(t, "");
        if (t.outcome != .done) {
            // The call consumed the context: it leaks.
            _ = t.contexts.swapRemove(ci.?);
            lock();
            failRun(r, t);
            unlock();
            return;
        }
        t.contexts.items[ci.?].box = t.lane_box.?;
        t.lane_box = null;
        if (r.left.fetchSub(1, .acq_rel) == 1) {
            lock();
            condSignal(&r.cond);
            unlock();
        }
    }
}

/// Under `M`: the contexts of lane `t` for ports with no service thread now, taken out.
fn deadContexts(t: *Thread) []*anyopaque {
    var dead: std.ArrayList(*anyopaque) = .empty;
    var n: usize = 0;
    while (n < t.contexts.items.len) {
        const port = t.contexts.items[n].port;
        const live = for (services.items) |sv| {
            if (sv.port == port) break true;
        } else false;
        if (live) {
            n += 1;
            continue;
        }
        dead.append(gpa(), t.contexts.items[n].box) catch oom();
        _ = t.contexts.swapRemove(n);
    }
    return dead.toOwnedSlice(gpa()) catch oom();
}

/// Drop a lane context on the lane's fiber.
fn dropContext(t: *Thread, box: *anyopaque) void {
    t.lane_box = box;
    t.what = .unlane;
    runJob(t, "");
    t.lane_box = null;
}

/// A service thread (`M` held): one message a step, until a close or a lost step. Its heap
/// lives as long as the thread.
fn serviceLoop(t: *Thread) ?*anyopaque {
    unlock();
    t.own_heap = heap.create(t.memory);
    lock();
    // At the teardown, a lane of a fork that the thread left may still read its heap, so the heap stays.
    var heap_kept = false;
    while (true) {
        while (t.inbox.items.len == 0 and !t.quit) condWait(&t.cond);
        if (t.quit) break;
        const msg = t.inbox.orderedRemove(0);
        t.busy = true;
        unlock();
        const starts = t.state == null;
        t.what = .serve;
        runJob(t, msg);
        gpa().free(msg);
        lock();
        t.busy = false;
        if (t.forking) |r| {
            if (!abandon(r)) heap_kept = true;
            t.forking = null;
        }
        const failed = starts and t.state == null and t.outcome == .done;
        if (closed or t.quit) {
            gpa().free(t.out);
            t.out = &.{};
            break;
        }
        const why = gpa().dupe(u8, t.why[0..t.why_len]) catch oom();
        const reply: Reply = .{ .thread = t.serial, .job = t.port, .outcome = t.outcome, .out = t.out, .why = why, .service = true, .failed = failed };
        t.out = &.{};
        const over = failed or t.outcome != .done;
        if (over) {
            // The memory goes before the answer: when the port is lost, its heap is back.
            t.stop_at = 0;
            t.stop.store(false, .release);
            unlock();
            dropService(t, heap_kept);
            lock();
        }
        replies.append(gpa(), reply) catch oom();
        condSignal(&DONE);
        const ask_wake = cfg.wake != null and !wake_asked;
        wake_asked = true;
        unlock();
        if (ask_wake) cfg.wake.?();
        lock();
        if (over) break;
    }
    // No signal reaches the thread from here on: it is not busy.
    t.stop_at = 0;
    t.stop.store(false, .release);
    unlock();
    dropService(t, heap_kept);
    guard.leaveThread(t.alt);
    lock();
    for (services.items, 0..) |x, k| if (x == t) {
        _ = services.orderedRemove(k);
        break;
    };
    for (t.inbox.items) |m| gpa().free(m);
    condSignal(&DONE);
    unlock();
    T = null;
    freeThread(t);
    return null;
}

/// On a service thread (`M` not held): its state and its lane go, then its heap (not when a
/// lane may still read it: `keep_heap`).
fn dropService(t: *Thread, keep_heap: bool) void {
    if (t.state != null or t.lane != null) {
        t.what = .drop;
        runJob(t, "");
    }
    if (t.own_heap) |h| if (!keep_heap) heap.release(h);
    t.own_heap = null;
}

/// A job on a heap of its own, made for it: true when there was one. The heap ends here, or with
/// the answer list when the job gives one in it.
fn runJobOnHeap(t: *Thread, msg: []const u8) bool {
    const h = heap.create(t.memory) orelse {
        runJob(t, msg);
        return false;
    };
    t.own_heap = h;
    runJob(t, msg);
    t.own_heap = null;
    const held = if (t.outcome == .done) t.out_hold else null;
    if (held != null and heap.owns(held.?.a) and heap.ownerOf(held.?.a) == h) heap.retire(h) else heap.release(h);
    return true;
}

/// Run the message on the job's fiber; back here when it returns or is left. A job and a service
/// step use the thread's own heap, a lane the shared heap.
fn runJob(t: *Thread, msg: []const u8) void {
    t.roc_heap = switch (t.what) {
        .job, .serve, .drop => t.own_heap,
        .chunk, .setup, .unlane => null,
    };
    defer t.roc_heap = null;
    t.outcome = .none;
    t.out = &.{};
    t.out_hold = null;
    t.out_ok = true;
    t.why_len = 0;
    t.run_msg = msg;
    t.fib.prepare(t.stack, &fiberMain);
    t.in_job = true;
    guard.enterFiber(t.stack);
    fiber.switchTo(&t.base, &t.fib.ctx);
    guard.leaveFiber();
    @atomicStore(bool, &guard.stoppable, false, .seq_cst);
    t.in_job = false;
    t.run_msg = &.{};
    // The stack's pages go back, but for the top.
    t.stack.trim(64 * 1024);
}

fn fiberMain(f: *fiber.Fiber) noreturn {
    const t: *Thread = @fieldParentPtr("fib", f);
    switch (t.what) {
        .job => {
            const r = cfg.run(t.run_msg);
            t.out = r.body;
            t.out_hold = r.hold;
            t.out_ok = r.ok;
        },
        .serve, .drop => services_().?.body(t),
        .chunk => {
            const r = t.fork.?;
            const box = t.lane_box.?;
            t.lane_box = null;
            const k = hooks.kernel(r.sindex, r.fork.kernel, box, t.lane_shared, r.fork.chunks[t.chunk]);
            t.lane_box = k.lane;
            r.results[t.chunk] = k.out;
        },
        .setup => t.lane_box = hooks.setup(t.lane_sindex, t.lane_kernel_now, t.lane_consts),
        .unlane => {
            hooks.unlane(t.lane_box.?);
            t.lane_box = null;
        },
    }
    roc(false);
    t.outcome = .done;
    fiber.switchTo(&t.fib.ctx, &t.base);
    unreachable;
}

/// The guard left the job (`guard.abandon` on this thread).
fn onAbandon(why: guard.Reason) noreturn {
    const t = T.?;
    leave(t, if (why == .watchdog) .stopped else .lost, switch (why) {
        .guard_hit => "stack overflow (the stack guard)",
        .canary => "stack overflow (the canary)",
        .watchdog => "stopped",
        else => "lost",
    });
}

/// Leave the running job for good: back to the thread's own context.
fn leave(t: *Thread, o: Outcome, m: []const u8) noreturn {
    @atomicStore(bool, &guard.stoppable, false, .seq_cst);
    t.why_len = @min(m.len, MSG_MAX);
    @memcpy(t.why[0..t.why_len], m[0..t.why_len]);
    t.outcome = o;
    t.in_job = false;
    fiber.switchTo(&t.fib.ctx, &t.base);
    unreachable;
}

// ---------------------------------------------------------------- the hooks of the host

/// `run`: `on` before the Roc call (a stop asked for already leaves the job here), off after it.
/// While on, a stop leaves the Roc code at once.
pub fn roc(on: bool) void {
    const t = T orelse return;
    @atomicStore(bool, &guard.stoppable, on, .seq_cst);
    if (on and t.stop.load(.acquire)) leave(t, .stopped, "stopped");
}

/// The thread whose job runs here now, or null (the main thread, a job thread between jobs).
pub inline fn onJob() ?*Thread {
    if (!ANY) return null;
    const t = T orelse return null;
    return if (t.in_job) t else null;
}

/// On a job thread (in a job or not): no host log, no engine state.
pub inline fn onThread() bool {
    return ANY and T != null;
}

/// At each allocation of a job: a stop asked for leaves it.
pub fn check(t: *Thread) void {
    if (t.stop.load(.acquire)) leave(t, .stopped, "stopped");
}

/// The job is lost with `why` (no memory, an alignment the heap cannot give).
pub fn lost(t: *Thread, why: []const u8) noreturn {
    leave(t, .lost, why);
}

/// `roc_alloc` in a job (`t` from `onJob`): a block of `n` bytes of its heap, or null when it
/// runs on the shared heap. Past the limit of the heap the job is lost (`memory limit`).
pub fn heapAlloc(t: *Thread, n: usize) ?*anyopaque {
    const h = t.roc_heap orelse return null;
    return heap.alloc(h, n) catch |e| lost(t, if (e == error.Limit) "memory limit" else "out of memory");
}

/// `roc_dealloc` on any thread: true when `p` was a block of a heap (then it is done).
pub fn heapFree(p: *anyopaque) bool {
    const at = @intFromPtr(p);
    if (!heap.owns(at)) return false;
    if (onJob()) |t| if (t.roc_heap) |h| if (heap.ownerOf(at) == h) {
        heap.free(h, at);
        return true;
    };
    heap.freeOutside(at);
    return true;
}

/// A block that `heapRealloc` gave: `shared` when it is a block of the shared heap.
pub const Moved = struct { p: *anyopaque, shared: bool };

/// `roc_realloc` on any thread of a block `p` of a heap (else null): `p` grown to `n` bytes in
/// the heap of the job that runs here, else a block of `shared` (null: no memory) with its
/// bytes, and `p` freed (the answer list of an ended job: its heap goes).
pub fn heapRealloc(p: *anyopaque, n: usize, shared: *const fn (n: usize) callconv(.c) ?*anyopaque) ?Moved {
    const at = @intFromPtr(p);
    if (!heap.owns(at)) return null;
    const job = onJob();
    if (job) |t| if (t.roc_heap) |h| if (heap.ownerOf(at) == h) {
        const q = heap.realloc(h, at, n) catch |e| lost(t, if (e == error.Limit) "memory limit" else "out of memory");
        return .{ .p = q, .shared = false };
    };
    var moved: Moved = undefined;
    if (job != null and job.?.roc_heap != null) {
        moved = .{ .p = heapAlloc(job.?, n).?, .shared = false };
    } else {
        const q = shared(n) orelse if (job) |t| lost(t, "out of memory") else cfg.fatal("roc_realloc: out of memory");
        moved = .{ .p = q, .shared = true };
    }
    const keep = @min(n, heap.sizeOf(at));
    @memcpy(@as([*]u8, @ptrCast(moved.p))[0..keep], @as([*]const u8, @ptrCast(p))[0..keep]);
    heap.freeOutside(at);
    return moved;
}

/// `roc_crashed` in a job: it is lost with the message.
pub fn crashed(t: *Thread, m: []const u8) noreturn {
    leave(t, .lost, m);
}

/// `dbg` and `expect` on a job thread: stderr (the host log is the main thread's).
pub fn stderr(prefix: []const u8, m: []const u8) void {
    if (is_windows) {
        os.writeStderr(prefix);
        os.writeStderr(m);
        return os.writeStderr("\n");
    }
    _ = write(2, prefix.ptr, prefix.len);
    _ = write(2, m.ptr, m.len);
    _ = write(2, "\n", 1);
}

// ---------------------------------------------------------------- the hooks of the platform glue

/// The service hooks over the platform glue `abi` (a generated `roc_platform_abi.zig` with
/// `roc_service`, `roc_fork_join` and `roc_kernel`) and the host's Roc runtime `host`. The heap
/// is `Config.gpa`. DVUI and the engine hosts (macOS, iOS, Android) use it.
pub fn RocHooks(comptime abi: type, comptime host: *abi.RocHost) type {
    return struct {
        const Bytes = abi.RocListWith(u8, false);
        const Turn = @typeInfo(@TypeOf(abi.roc_service)).@"fn".return_type.?;
        const RunTry = @typeInfo(@TypeOf(abi.roc_service)).@"fn".param_types[0].?;
        const JoinBox = @typeInfo(@TypeOf(abi.roc_fork_join)).@"fn".param_types[0].?;
        const Outer = @typeInfo(@TypeOf(abi.roc_fork_join)).@"fn".param_types[1].?;
        const LaneTry = @typeInfo(@TypeOf(abi.roc_kernel)).@"fn".param_types[2].?;
        const JoinTry = @FieldType(Turn, "join");

        comptime {
            if (@sizeOf(Bytes) != @sizeOf(List)) @compileError("jobs.List is not a Roc list");
        }

        pub fn hooks(event: ?*const fn (e: Event) void) Hooks {
            return .{ .serve = &serve, .unserve = &unserve, .join = &join, .setup = &setup, .kernel = &kernel, .copy = &copy, .unlane = &unlane, .unjoin = &unjoin, .drop = &drop, .event = event };
        }

        fn list(b: Bytes) List {
            return @as(*const List, @ptrCast(&b)).*;
        }

        fn bytes(l: List) Bytes {
            return @as(*const Bytes, @ptrCast(&l)).*;
        }

        fn some(comptime Y: type, p: ?*anyopaque) Y {
            var t: Y = undefined;
            t.tag = if (p == null) .Err else .Ok;
            if (p) |x| @as(*usize, @ptrCast(@alignCast(&t.payload))).* = @intFromPtr(x);
            return t;
        }

        /// A turn as the pool takes it: the answer copied into the heap (the Roc list is
        /// dropped here, so the next step can reuse it in place), the chunks moved out.
        fn served(t: Turn) Served {
            const me = onJob().?;
            var out: []u8 = &.{};
            if (t.answer.len() > 0) out = cfg.gpa.dupe(u8, t.answer.items()) catch lost(me, "out of memory");
            t.answer.decref(host);
            var r: Served = .{ .run = if (t.run.tag == .Ok) @ptrCast(t.run.payload_ok()) else null, .out = out, .service = t.service };
            if (t.join.tag == .Ok) {
                const n = t.chunks.len();
                const chunks = cfg.gpa.alloc(List, n) catch lost(me, "out of memory");
                // Each chunk is moved out of the outer list: a reference for the pool, then the
                // outer list goes (with it its reference to each chunk).
                for (t.chunks.items(), 0..) |ch, i| {
                    ch.incref(1);
                    chunks[i] = list(ch);
                }
                t.chunks.deinit(host);
                // A chunk goes to another thread: one that is shared or a slice of another list
                // would share a refcount between threads, so it is copied (counted).
                for (chunks) |*ch| ch.* = owned(ch.*);
                r.fork = .{ .join = @ptrCast(t.join.payload_ok()), .kernel = t.kernel, .stamp = t.stamp, .consts = list(t.consts), .shared = list(t.shared), .chunks = chunks };
            } else {
                t.consts.decref(host);
                t.shared.decref(host);
                t.chunks.deinit(host);
            }
            return r;
        }

        fn serve(run: ?*anyopaque, msg: []const u8) Served {
            const arg = some(RunTry, run);
            const b = Bytes.fromSlice(msg, host);
            roc(true);
            const before = countsNow();
            const t = abi.roc_service(arg, b);
            counted(before);
            roc(false);
            return served(t);
        }

        fn join(j: *anyopaque, results: []const List, shared: List) Served {
            const outer = Outer.fromSlice(@as([*]const @typeInfo(@TypeOf(Outer.empty().items())).pointer.child, @ptrCast(results.ptr))[0..results.len], host);
            roc(true);
            const before = countsNow();
            const t = abi.roc_fork_join(@as(JoinBox, @ptrCast(@alignCast(j))), outer, bytes(shared));
            counted(before);
            roc(false);
            return served(t);
        }

        fn setup(service: u32, k: u32, consts: List) *anyopaque {
            // A copy of its own for each lane: the context may keep it.
            const cs = bytes(consts);
            const mine = if (cs.len() == 0) Bytes.empty() else Bytes.fromSlice(cs.items(), host);
            roc(true);
            const r = abi.roc_kernel(service, k, some(LaneTry, null), mine, Bytes.empty());
            roc(false);
            r._1.decref(host);
            if (r._0.tag != .Ok) lost(onJob().?, "no lane");
            return @ptrCast(r._0.payload_ok());
        }

        fn kernel(service: u32, k: u32, lane: *anyopaque, shared: List, chunk: List) Kerneled {
            const s = bytes(shared);
            s.incref(1);
            roc(true);
            const r = abi.roc_kernel(service, k, some(LaneTry, lane), s, bytes(chunk));
            roc(false);
            if (r._0.tag != .Ok) lost(onJob().?, "no lane");
            // The result goes to the service thread: the context may keep it too.
            return .{ .lane = @ptrCast(r._0.payload_ok()), .out = owned(list(r._1)) };
        }

        /// `l` if it is unique and not a slice; else a copy of it (counted), and `l` dropped.
        fn owned(l: List) List {
            const b = bytes(l);
            if (b.len() == 0 or (b.isUnique() and !b.isSeamlessSlice())) return l;
            _ = fork_copies.fetchAdd(1, .monotonic);
            const dup = Bytes.fromSlice(b.items(), host);
            b.decref(host);
            return list(dup);
        }

        fn copy(l: List) List {
            const b = bytes(l);
            return list(if (b.len() == 0) Bytes.empty() else Bytes.fromSlice(b.items(), host));
        }

        fn unserve(run: *anyopaque) void {
            roc(true);
            some(RunTry, run).decref(host);
            roc(false);
        }

        fn unlane(lane: *anyopaque) void {
            roc(true);
            some(LaneTry, lane).decref(host);
            roc(false);
        }

        fn unjoin(j: *anyopaque) void {
            roc(true);
            some(JoinTry, j).decref(host);
            roc(false);
        }

        pub fn drop(l: List) void {
            bytes(l).decref(host);
        }

        /// `Config.run` over `roc_job`'s answer `r` (a `Try(List(U8), Str)`), on the job thread:
        /// the output list moves (`hold`), copied only when it is not unique (counted in
        /// `job_copies`); an error text is copied into the heap.
        pub fn ran(r: anytype) Ran {
            if (r.tag != .Ok) {
                const e = r.payload_err();
                const why = cfg.gpa.dupe(u8, e.asSlice()) catch lost(onJob().?, "out of memory");
                e.decref(host);
                return .{ .ok = false, .body = why };
            }
            var b = r.payload_ok();
            if (b.len() == 0) {
                b.decref(host);
                return .{ .ok = true, .body = &.{} };
            }
            if (!b.isUnique()) {
                _ = job_copies.fetchAdd(1, .monotonic);
                const dup = Bytes.fromSlice(b.items(), host);
                b.decref(host);
                b = dup;
            }
            return .{ .ok = true, .body = @constCast(b.items()), .hold = list(b) };
        }

        /// A reference of the caller's own to the list `l` that the pool holds (an answer's
        /// `hold`): the asking task gets the job's output with no copy.
        pub fn take(l: List) Bytes {
            const b = bytes(l);
            b.incref(1);
            return b;
        }
    };
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// The test's `run`: `sum N` the sum of 0 to N-1; `spin` a pure loop; `deep N` a recursion of
/// depth N with no allocation; `boom` a crash; `alloc` allocations until stopped; `held` the
/// input back in a held buffer (its address in `test_held_at`); `grow` blocks of its heap until
/// it is lost; `hog` 1 MiB of its heap, then a pure loop; `kept` the input back in a block of its
/// heap.
fn testRun(msg: []const u8) Ran {
    const z = std.mem.indexOfScalar(u8, msg, 0) orelse msg.len;
    const name = msg[0..z];
    const input = if (z < msg.len) msg[z + 1 ..] else "";
    roc(true);
    var out: []const u8 = "";
    var buf: [32]u8 = undefined;
    if (std.mem.eql(u8, name, "sum")) {
        const n = std.fmt.parseInt(u64, input, 10) catch 0;
        var s: u64 = 0;
        var i: u64 = 0;
        while (i < n) : (i += 1) s +%= i;
        out = std.fmt.bufPrint(&buf, "{d}", .{s}) catch unreachable;
    } else if (std.mem.eql(u8, name, "spin")) {
        var i: u64 = 0;
        while (true) {
            i +%= 1;
            std.mem.doNotOptimizeAway(&i);
        }
    } else if (std.mem.eql(u8, name, "deep")) {
        const n = std.fmt.parseInt(u64, input, 10) catch 0;
        out = std.fmt.bufPrint(&buf, "{d}", .{deep(n)}) catch unreachable;
    } else if (std.mem.eql(u8, name, "boom")) {
        crashed(T.?, "boom in a job");
    } else if (std.mem.eql(u8, name, "alloc")) {
        while (true) {
            guard.enterHost();
            check(T.?);
            guard.leaveHost();
        }
    } else if (std.mem.eql(u8, name, "grow")) {
        while (true) testHeapBlock(256 * 1024);
    } else if (std.mem.eql(u8, name, "hog")) {
        testHeapBlock(1 << 20);
        var i: u64 = 0;
        while (true) {
            i +%= 1;
            std.mem.doNotOptimizeAway(&i);
        }
    } else if (std.mem.eql(u8, name, "kept")) {
        guard.enterHost();
        const p: [*]u8 = @ptrCast(heapAlloc(T.?, @max(input.len, 1)) orelse crashed(T.?, "no heap"));
        guard.leaveHost();
        @memcpy(p[0..input.len], input);
        const l: List = .{ .a = @intFromPtr(p), .b = input.len };
        roc(false);
        return .{ .ok = true, .body = testBytes(l), .hold = l };
    } else if (std.mem.eql(u8, name, "held")) {
        // The input back in a buffer that the answer holds (`Ran.hold`), as a Roc list is.
        const l = testList(input);
        test_held_at.store(l.a, .seq_cst);
        roc(false);
        return .{ .ok = true, .body = testBytes(l), .hold = l };
    } else {
        roc(false);
        return .{ .ok = false, .body = gpa().dupe(u8, "no job") catch @panic("oom") };
    }
    roc(false);
    return .{ .ok = true, .body = gpa().dupe(u8, out) catch @panic("oom") };
}

/// A block of `n` bytes of the job's heap, as `roc_alloc` takes it.
fn testHeapBlock(n: usize) void {
    guard.enterHost();
    defer guard.leaveHost();
    check(T.?);
    const p: [*]u8 = @ptrCast(heapAlloc(T.?, n) orelse crashed(T.?, "no heap"));
    p[n - 1] = 1;
}

noinline fn deep(n: u64) u64 {
    if (n == 0) return 0;
    var pad: [64]u8 = undefined;
    std.mem.doNotOptimizeAway(&pad);
    return n -% deep(n - 1);
}

var test_now: u64 = 0;
var test_held_at = std.atomic.Value(usize).init(0);
var test_held_drops = std.atomic.Value(u32).init(0);
/// `Config.drop` of the tests: a held answer (`testList`) goes.
fn testDropHeld(l: List) void {
    _ = test_held_drops.fetchAdd(1, .seq_cst);
    if (heapFree(@ptrFromInt(l.a))) return;
    gpa().free(testBytes(l));
}
var test_woken: u32 = 0;
fn testClock() u64 {
    return test_now;
}
fn testNotify(_: Waiter) void {
    test_woken += 1;
}
fn testFatal(msg: []const u8) noreturn {
    @panic(msg);
}

fn testInit(n: u32) void {
    guard.install();
    init(.{ .gpa = std.heap.c_allocator, .run = &testRun, .drop = &testDropHeld, .clock = &testClock, .notify = &testNotify, .fatal = &testFatal });
    setLimit(n);
}

/// Deliver until job `id` has an answer or nothing is in flight.
fn settleAll(id: u64) !Answer {
    var turns: u32 = 0;
    while (turns < 100) : (turns += 1) {
        if (answerOf(id)) |a| return a;
        switch (waitReply(20_000)) {
            0 => break,
            1 => deliver(),
            else => return error.Timeout,
        }
    }
    return answerOf(id) orelse error.NoAnswer;
}

fn drain() !void {
    while (true) switch (waitReply(20_000)) {
        0 => return,
        1 => deliver(),
        else => return error.Timeout,
    };
}

test "jobs: a sum, a crash, a name main lacks, a timeout of a pure loop and a cancel, then the pool works" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testInit(1);
    defer deinit();

    const a = submit(1, "sum\t0\t0", "1000000");
    const ra = try settleAll(a);
    try testing.expectEqual(@as(u16, 200), ra.status);
    try testing.expectEqualStrings("499999500000", ra.body);
    release(a);

    const b = submit(1, "boom\t0\t0", "");
    const rb = try settleAll(b);
    try testing.expectEqual(@as(u16, 11), rb.status);
    try testing.expectEqualStrings("boom in a job", rb.text);
    release(b);

    const m = submit(1, "missing\t0\t0", "");
    const rm = try settleAll(m);
    try testing.expectEqual(@as(u16, 11), rm.status);
    release(m);

    // A pure loop with a 1 s timeout: answered 7 at the deadline, its thread stopped and ended.
    test_now = 0;
    const s = submit(1, "spin\t1000\t0", "");
    try testing.expect(answerOf(s) == null);
    test_now = 999 * std.time.ns_per_ms;
    expire(test_now);
    try testing.expect(answerOf(s) == null);
    test_now = 1000 * std.time.ns_per_ms;
    expire(test_now);
    try testing.expectEqual(@as(u16, 7), answerOf(s).?.status);
    release(s);
    try drain();
    try testing.expectEqual(@as(u32, 0), counts().zombies);

    // A cancel of a running pure loop: the job goes (a wait answers 2), the thread ends.
    const k = submit(2, "spin\t0\t0", "");
    os.sleepNs(20 * std.time.ns_per_ms);
    cancel(k);
    try testing.expectEqual(@as(u16, 2), answerOf(k).?.status);
    try drain();
    try testing.expectEqual(@as(u32, 0), counts().zombies);

    // A job that allocates in a loop stops at an allocation (the asker went).
    _ = submit(3, "alloc\t0\t0", "");
    os.sleepNs(20 * std.time.ns_per_ms);
    askerGone(3);
    try drain();
    try testing.expectEqual(@as(u32, 0), counts().zombies);

    // The pool of one thread works after all of them.
    const d = submit(1, "sum\t0\t0", "10");
    const rd = try settleAll(d);
    try testing.expectEqual(@as(u16, 200), rd.status);
    try testing.expectEqualStrings("45", rd.body);
    release(d);
}

test "jobs: a stack overflow hits the job thread's guard; the job is lost, the thread goes on" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testInit(1);
    defer deinit();
    const o = submit(1, "deep\t0\t0", "100000000");
    const ro = try settleAll(o);
    try testing.expectEqual(@as(u16, 11), ro.status);
    try testing.expectEqualStrings("stack overflow (the stack guard)", ro.text);
    release(o);
    const d = submit(1, "sum\t0\t0", "10");
    const rd = try settleAll(d);
    try testing.expectEqualStrings("45", rd.body);
    release(d);
    // One thread ran both jobs.
    try testing.expectEqual(@as(usize, 1), counts().live);
}

test "jobs: an answer moves with no copy; its buffer goes at the release, and one that nobody reads at the teardown" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testInit(1);
    var down = false;
    defer if (!down) deinit();
    const drops = test_held_drops.load(.seq_cst);
    const h = submit(1, "held\t0\t0", "abc");
    const a = try settleAll(h);
    try testing.expectEqual(@as(u16, 200), a.status);
    try testing.expectEqualStrings("abc", a.body);
    // The body is the job's own buffer (perf-010 P13): no copy on the way.
    try testing.expectEqual(test_held_at.load(.seq_cst), @intFromPtr(a.body.ptr));
    try testing.expect(a.hold != null);
    try testing.expectEqual(drops, test_held_drops.load(.seq_cst));
    release(h);
    try testing.expectEqual(drops + 1, test_held_drops.load(.seq_cst));
    // An answer that is not read goes with the job at the teardown.
    _ = try settleAll(submit(1, "held\t0\t0", "de"));
    deinit();
    down = true;
    try testing.expectEqual(drops + 2, test_held_drops.load(.seq_cst));
}

test "jobs: a heap of its own: past its limit a job is lost, a stopped job's heap goes, an answer's heap goes at its release" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testInit(2);
    defer deinit();
    const probe = heap.create(0) orelse return error.SkipZigTest;
    heap.release(probe);
    const heaps0 = heap.heaps.load(.monotonic);
    const bytes0 = heap.held_bytes.load(.monotonic);
    const leaks0 = leaks();

    // MEMORY_MIB 4: the 17th block of 256 KiB is past it.
    const g = submit(1, "grow\t0\t0\t4", "");
    const rg = try settleAll(g);
    try testing.expectEqual(@as(u16, 11), rg.status);
    try testing.expectEqualStrings("memory limit", rg.text);
    release(g);

    // 100 jobs stopped in their loop: no heap stays, no leak.
    for (0..100) |_| {
        const k = submit(2, "hog\t0\t0\t0", "");
        os.sleepNs(std.time.ns_per_ms);
        cancel(k);
    }
    try drain();
    try testing.expectEqual(heaps0, heap.heaps.load(.monotonic));
    try testing.expectEqual(bytes0, heap.held_bytes.load(.monotonic));
    try testing.expectEqual(leaks0, leaks());

    // An answer in the job's heap: the heap lives until the release frees the answer.
    const drops = test_held_drops.load(.seq_cst);
    const a = submit(1, "kept\t0\t0\t1", "xyz");
    const ra = try settleAll(a);
    try testing.expectEqualStrings("xyz", ra.body);
    try testing.expect(heap.owns(@intFromPtr(ra.body.ptr)));
    try testing.expectEqual(heaps0 + 1, heap.heaps.load(.monotonic));
    try testing.expectEqual(bytes0 + heap.SLAB, heap.held_bytes.load(.monotonic));
    release(a);
    try testing.expectEqual(drops + 1, test_held_drops.load(.seq_cst));
    try testing.expectEqual(heaps0, heap.heaps.load(.monotonic));
    try testing.expectEqual(bytes0, heap.held_bytes.load(.monotonic));
}

/// The test's `serve`: a state of one `u64`. The start bytes "no" refuse; else a message adds its
/// length, `boom` crashes and `spin` never ends.
fn testServe(run: ?*anyopaque, msg: []const u8) Served {
    roc(true);
    defer roc(false);
    if (run == null) {
        const z = std.mem.indexOfScalar(u8, msg, 0).?;
        if (std.mem.eql(u8, msg[z + 1 ..], "no")) return .{ .run = null, .out = gpa().dupe(u8, "refused to start") catch @panic("oom") };
        const n = gpa().create(u64) catch @panic("oom");
        n.* = 0;
        return .{ .run = n, .out = &.{} };
    }
    const n: *u64 = @ptrCast(@alignCast(run.?));
    if (std.mem.eql(u8, msg, "boom")) crashed(T.?, "boom in a service");
    if (std.mem.eql(u8, msg, "grow")) while (true) testHeapBlock(256 * 1024);
    if (std.mem.eql(u8, msg, "spin")) {
        var i: u64 = 0;
        while (true) {
            i +%= 1;
            std.mem.doNotOptimizeAway(&i);
        }
    }
    if (std.mem.startsWith(u8, msg, "fork ")) return testForkOf(n, msg);
    // `alloc N`: the Roc part of the step makes N allocations of 8 bytes (perf-010 T4).
    if (std.mem.startsWith(u8, msg, "alloc ")) {
        const before = countsNow();
        const k = std.fmt.parseInt(usize, msg[6..], 10) catch 0;
        test_roc[0] += k;
        test_roc[1] += 8 * k;
        counted(before);
    }
    n.* += msg.len;
    var buf: [20]u8 = undefined;
    return .{ .run = n, .out = gpa().dupe(u8, std.fmt.bufPrint(&buf, "{d}", .{n.*}) catch unreachable) catch @panic("oom") };
}

// The test's forks. `fork N P STAMP` forks N chunks (chunk i is the byte i) in P phases on the
// kernel 0 (`2 x + consts + shared`, after a spin of `N - i` rounds, so later chunks end first),
// with STAMP; the constant bytes are STAMP bytes long, the shared bytes 1 byte. The results of
// a phase are the chunks of the next. The last join answers the results as text and adds their
// count to the state. At stamp 0 a chunk of the byte 7 crashes; at stamp 3 a chunk of the byte
// 5 never ends; at stamp 4 the chunk of byte b spins (64 - b) rounds of 20000 first, so later
// chunks end first; at stamp 6 the chunk of byte 0 waits on the service thread (at most 5 s)
// until a lane ran a chunk.
// A `List` here is a heap slice: `a` the pointer, `b` the length.

fn testList(b: []const u8) List {
    const d = gpa().dupe(u8, b) catch @panic("oom");
    return .{ .a = @intFromPtr(d.ptr), .b = d.len };
}

fn testBytes(l: List) []u8 {
    if (l.b == 0) return &.{};
    return @as([*]u8, @ptrFromInt(l.a))[0..l.b];
}

const TestJoin = struct { state: *u64, left: u32, stamp: u64 };

fn testFork(state: *u64, left: u32, stamp: u64, chunks: []List) Fork {
    const j = gpa().create(TestJoin) catch @panic("oom");
    j.* = .{ .state = state, .left = left, .stamp = stamp };
    const consts = gpa().alloc(u8, stamp) catch @panic("oom");
    @memset(consts, 1);
    defer gpa().free(consts);
    return .{ .join = j, .kernel = 0, .stamp = stamp, .consts = testList(consts), .shared = testList("s"), .chunks = chunks };
}

fn testForkOf(state: *u64, msg: []const u8) Served {
    var it = std.mem.splitScalar(u8, msg[5..], ' ');
    const n = std.fmt.parseInt(u32, it.next() orelse "0", 10) catch 0;
    const phases = std.fmt.parseInt(u32, it.next() orelse "1", 10) catch 1;
    const stamp = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
    const chunks = gpa().alloc(List, n) catch @panic("oom");
    for (chunks, 0..) |*ch, i| ch.* = testList(&.{@intCast(i)});
    return .{ .run = null, .out = &.{}, .fork = testFork(state, phases - 1, stamp, chunks) };
}

var test_setups = std.atomic.Value(u32).init(0);
var test_lane_chunks = std.atomic.Value(u32).init(0);
var test_joins = std.atomic.Value(u32).init(0);

fn testJoin(join: *anyopaque, results: []const List, shared: List) Served {
    roc(true);
    defer roc(false);
    const j: *TestJoin = @ptrCast(@alignCast(join));
    defer gpa().destroy(j);
    _ = test_joins.fetchAdd(1, .seq_cst);
    gpa().free(testBytes(shared));
    if (j.left > 0) {
        const chunks = gpa().alloc(List, results.len) catch @panic("oom");
        @memcpy(chunks, results);
        return .{ .run = null, .out = &.{}, .fork = testFork(j.state, j.left - 1, j.stamp, chunks) };
    }
    var out: std.ArrayList(u8) = .empty;
    for (results) |r| {
        const b = testBytes(r);
        out.print(gpa(), "{d} ", .{b[0]}) catch @panic("oom");
        gpa().free(b);
    }
    j.state.* += results.len;
    return .{ .run = j.state, .out = out.toOwnedSlice(gpa()) catch @panic("oom") };
}

/// A lane context: the length of the constant bytes, and the chunks it ran.
const TestLane = struct { consts: usize, ran: u32 = 0 };

fn testSetup(_: u32, _: u32, consts: List) *anyopaque {
    roc(true);
    defer roc(false);
    _ = test_setups.fetchAdd(1, .seq_cst);
    const l = gpa().create(TestLane) catch @panic("oom");
    l.* = .{ .consts = consts.b };
    return l;
}

fn testKernel(_: u32, _: u32, lane: *anyopaque, shared: List, chunk: List) Kerneled {
    roc(true);
    defer roc(false);
    const l: *TestLane = @ptrCast(@alignCast(lane));
    const b = testBytes(chunk);
    if (b[0] == 7 and l.consts == 0) crashed(T.?, "boom in a chunk");
    var spin: u64 = if (b[0] == 5 and l.consts == 3) std.math.maxInt(u64) else if (l.consts == 4) (64 -| @as(u64, b[0])) * 20000 else 0;
    while (spin > 0) : (spin -= 1) std.mem.doNotOptimizeAway(&spin);
    // A lane counts itself before the wait: a lane that takes chunk 0 does not wait for itself.
    if (!T.?.service) _ = test_lane_chunks.fetchAdd(1, .seq_cst);
    if (l.consts == 6 and b[0] == 0 and T.?.service) {
        var n: u32 = 0;
        while (test_lane_chunks.load(.seq_cst) == 0 and n < 5000) : (n += 1) os.sleepNs(std.time.ns_per_ms);
    }
    l.ran += 1;
    b[0] = b[0] *% 2 +% @as(u8, @intCast(l.consts)) +% @as(u8, @intCast(shared.b));
    return .{ .lane = l, .out = chunk };
}

var test_lanes_dropped = std.atomic.Value(u32).init(0);

fn testUnlane(lane: *anyopaque) void {
    gpa().destroy(@as(*TestLane, @ptrCast(@alignCast(lane))));
    _ = test_lanes_dropped.fetchAdd(1, .seq_cst);
}

fn testUnjoin(join: *anyopaque) void {
    gpa().destroy(@as(*TestJoin, @ptrCast(@alignCast(join))));
}

fn testDrop(l: List) void {
    gpa().free(testBytes(l));
}

fn testCopy(l: List) List {
    return testList(testBytes(l));
}

var test_drops = std.atomic.Value(u32).init(0);
fn testUnserve(run: *anyopaque) void {
    roc(true);
    gpa().destroy(@as(*u64, @ptrCast(@alignCast(run))));
    _ = test_drops.fetchAdd(1, .seq_cst);
    roc(false);
}

/// The events as text, one a line.
var test_events: std.ArrayList(u8) = .empty;
fn testEvent(e: Event) void {
    var buf: [600]u8 = undefined;
    const line = switch (e) {
        .mail => |m| std.fmt.bufPrint(&buf, "mail {d}:{d}@{d} {d} {s}\n", .{ m.port, m.stamp, m.frame, m.status, m.data }),
        .lost => |l| std.fmt.bufPrint(&buf, "lost {d} {s}\n", .{ l.port, l.text }),
        .behind => |b| std.fmt.bufPrint(&buf, "behind {d} {d}\n", .{ b.port, b.depth }),
    } catch unreachable;
    test_events.appendSlice(testing.allocator, line) catch @panic("oom");
}

fn testServices() void {
    guard.install();
    test_now = 0;
    test_drops.store(0, .seq_cst);
    test_setups.store(0, .seq_cst);
    test_joins.store(0, .seq_cst);
    test_lanes_dropped.store(0, .seq_cst);
    test_lane_chunks.store(0, .seq_cst);
    shuffle_seed = null;
    port_serial = 0;
    init(.{ .gpa = std.heap.c_allocator, .run = &testRun, .drop = &testDropHeld, .clock = &testClock, .notify = &testNotify, .fatal = &testFatal });
    enableServices(.{ .serve = &testServe, .unserve = &testUnserve, .join = &testJoin, .setup = &testSetup, .kernel = &testKernel, .copy = &testCopy, .unlane = &testUnlane, .unjoin = &testUnjoin, .drop = &testDrop, .event = &testEvent });
}

/// Events so far, then none.
fn expectEvents(want: []const u8) !void {
    try testing.expectEqualStrings(want, test_events.items);
    test_events.clearRetainingCapacity();
}

fn opened(text: []const u8, input: []const u8) !u64 {
    const id = open(1, text, input);
    const a = try settleAll(id);
    try testing.expectEqual(@as(u16, 200), a.status);
    release(id);
    return a.num;
}

test "services: a kept state, answers in order, behind once, refused after close, drop at close and teardown" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    var down = false;
    defer {
        if (!down) deinit();
        test_events.clearAndFree(testing.allocator);
    }

    const a = try opened("add\tmark", "");
    const b = try opened("add", "");
    for (0..10) |n| post(@intCast(a), n, 7, "xx");
    try drain();
    // One report, and ten answers in order from one state.
    try testing.expect(std.mem.startsWith(u8, test_events.items, "behind 1 9\nmail 1:0@7 200 2\nmail 1:1@7 200 4\n"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, test_events.items, "behind"));
    try testing.expect(std.mem.endsWith(u8, test_events.items, "mail 1:9@7 200 20\n"));
    test_events.clearRetainingCapacity();

    const q = askPort(1, b, "abc").?;
    const ans = try settleAll(q);
    try testing.expectEqualStrings("3", ans.body);
    release(q);

    // Messages with no answer yet are refused by a close, in order; later ones too.
    post(@intCast(a), 10, 8, "x");
    post(@intCast(a), 11, 8, "x");
    close(a);
    try expectEvents("mail 1:10@8 12 \nmail 1:11@8 12 \n");
    post(@intCast(a), 12, 9, "x");
    try expectEvents("mail 1:12@9 12 \n");
    try testing.expect(askPort(1, a, "x") == null);
    try drain();
    try testing.expectEqual(@as(usize, 0), test_events.items.len);
    var n: u32 = 0;
    while (test_drops.load(.seq_cst) < 1 and n < 500) : (n += 1) os.sleepNs(std.time.ns_per_ms);
    try testing.expectEqual(@as(u32, 1), test_drops.load(.seq_cst));

    // The other port drops its state before the teardown returns.
    deinit();
    down = true;
    try testing.expectEqual(@as(u32, 2), test_drops.load(.seq_cst));
}

test "quit work: Finish jobs with no answer and Finish ports count, the others do not" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    defer {
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    setLimit(1);
    const stop = submit(1, "sum\t0\t0\t0\t0", "3");
    try testing.expectEqual(@as(u32, 0), quitWork());
    // Queued, then answered: the answer that is not read yet holds no quit.
    const done = submit(1, "sum\t0\t0\t0\t1", "3");
    try testing.expectEqual(@as(u32, 1), quitWork());
    try drain();
    try testing.expectEqual(@as(u32, 0), quitWork());
    release(stop);
    release(done);

    // A canceled job that finishes counts until it ends.
    test_now = 0;
    const spins = submit(2, "spin\t1000\t1\t0\t1", "");
    os.sleepNs(20 * std.time.ns_per_ms);
    cancel(spins);
    try testing.expectEqual(@as(u32, 1), quitWork());
    test_now = 1000 * std.time.ns_per_ms;
    expire(test_now);
    try testing.expectEqual(@as(u32, 0), quitWork());
    try drain();

    // A port counts from its open to its close.
    const plain_port = try opened("add\t0\t0\t0\t0", "");
    try testing.expectEqual(@as(u32, 0), quitWork());
    const port = try opened("add\t0\t0\t0\t1", "");
    try testing.expectEqual(@as(u32, 1), quitWork());
    close(port);
    try testing.expectEqual(@as(u32, 0), quitWork());
    close(plain_port);
    try drain();
}

threadlocal var test_roc: [2]usize = .{ 0, 0 };
fn testRocCounts() [2]usize {
    return test_roc;
}

test "services: the Roc allocations of a step are counted (perf-010 T4)" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    roc_counts = &testRocCounts;
    service_stats.reset();
    defer {
        roc_counts = null;
        service_stats.reset();
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    const a = try opened("add", "");
    for ([_][]const u8{ "xx", "alloc 5", "xx", "alloc 2" }) |m| {
        const q = askPort(1, a, m).?;
        _ = try settleAll(q);
        release(q);
    }
    // The start does not count; the most allocations and bytes of one step.
    try testing.expectEqual(@as(?u32, 4), service_stats.get("steps"));
    try testing.expectEqual(@as(?u32, 5), service_stats.get("allocs"));
    try testing.expectEqual(@as(?u32, 40), service_stats.get("bytes"));
    try testing.expectEqual(@as(?u32, null), service_stats.get("largest"));
    service_stats.reset();
    const q = askPort(1, a, "xx").?;
    _ = try settleAll(q);
    release(q);
    try testing.expectEqual(@as(?u32, 1), service_stats.get("steps"));
    try testing.expectEqual(@as(?u32, 0), service_stats.get("allocs"));
}

test "services: a failed start, a crash, a canceled open, a closed spinning service" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    defer {
        deinit();
        test_events.clearAndFree(testing.allocator);
    }

    const f = open(1, "add", "no");
    const rf = try settleAll(f);
    try testing.expectEqual(@as(u16, 11), rf.status);
    try testing.expectEqualStrings("refused to start", rf.text);
    release(f);

    const a = try opened("add", "");
    post(@intCast(a), 1, 1, "boom");
    post(@intCast(a), 2, 1, "x");
    try drain();
    try expectEvents("lost 2 boom in a service\nmail 2:1@1 11 boom in a service\nmail 2:2@1 12 \n");
    post(@intCast(a), 3, 2, "x");
    try expectEvents("mail 2:3@2 12 \n");

    // A canceled open closes its port.
    _ = open(5, "add", "");
    askerGone(5);
    try testing.expect(askPort(5, 3, "x") == null);

    // A closed service that does not end is stopped at its deadline, not before.
    const s = try opened("add", "");
    post(@intCast(s), 4, 3, "spin");
    os.sleepNs(20 * std.time.ns_per_ms);
    close(s);
    try expectEvents("mail 4:4@3 12 \n");
    const leaks_before = leaks();
    test_now = CLOSE_NS - 1;
    expire(test_now);
    try testing.expectEqual(leaks_before, leaks());
    try testing.expectEqual(@as(?u64, CLOSE_NS), nextDeadline());
    test_now = CLOSE_NS;
    expire(test_now);
    try testing.expectEqual(leaks_before + 1, leaks());
}

test "services: a heap of its own, its limit, and it goes when the service is lost or closed" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    defer {
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    const probe = heap.create(0) orelse return error.SkipZigTest;
    heap.release(probe);
    const heaps0 = heap.heaps.load(.monotonic);
    const bytes0 = heap.held_bytes.load(.monotonic);

    // MEMORY_MIB 1: the fifth block of 256 KiB loses the service. The heap is back before the answer.
    const a = try opened("add\t0\t0\t1", "");
    try testing.expectEqual(heaps0 + 1, heap.heaps.load(.monotonic));
    const r = try asked(a, "grow");
    try testing.expectEqual(@as(u16, 11), r.status);
    try testing.expectEqualStrings("memory limit", r.text);
    try testing.expectEqual(heaps0, heap.heaps.load(.monotonic));
    try testing.expectEqual(bytes0, heap.held_bytes.load(.monotonic));

    // A crash after a fork, while the service thread holds its own lane: the drop of the lane
    // before the answer keeps the answer.
    shuffle_seed = 7;
    defer shuffle_seed = null;
    const cr = try opened("add", "");
    try testing.expectEqualStrings("1 3 5 7 9 ", (try asked(cr, "fork 5 1 0")).body);
    const rc = try asked(cr, "boom");
    try testing.expectEqual(@as(u16, 11), rc.status);
    try testing.expectEqualStrings("boom in a service", rc.text);
    try testing.expectEqual(heaps0, heap.heaps.load(.monotonic));
    shuffle_seed = null;
    test_events.clearRetainingCapacity();

    // A closed service: its heap goes when its thread ends.
    const b = try opened("add\t0\t0\t0", "");
    try testing.expectEqualStrings("1", (try asked(b, "x")).body);
    close(b);
    try drain();
    var n: u32 = 0;
    while (heap.heaps.load(.monotonic) != heaps0 and n < 2000) : (n += 1) os.sleepNs(std.time.ns_per_ms);
    try testing.expectEqual(heaps0, heap.heaps.load(.monotonic));
}

/// The answer of one message to port `p` (its texts copied: they leak).
fn asked(p: u64, msg: []const u8) !Answer {
    const q = askPort(1, p, msg).?;
    var a = try settleAll(q);
    a.body = try gpa().dupe(u8, a.body);
    a.text = try gpa().dupe(u8, a.text);
    release(q);
    return a;
}

test "forks: chunk order, phases, no chunks, a new stamp, a crash in a chunk, a close in a fork" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    defer {
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    const a = try opened("add", "");
    // One phase of 5 chunks: 2 x + 0 + 1, in chunk order.
    try testing.expectEqualStrings("1 3 5 7 9 ", (try asked(a, "fork 5 1 0")).body);
    const s1 = test_setups.load(.seq_cst);
    try testing.expect(s1 >= 1);
    // Two phases at stamp 2: (2 x + 3) then 2 y + 3; a new stamp runs the setup again.
    try testing.expectEqualStrings("9 13 17 ", (try asked(a, "fork 3 2 2")).body);
    const s2 = test_setups.load(.seq_cst);
    try testing.expect(s2 > s1);
    // No chunks: the join runs at once, no setup.
    try testing.expectEqualStrings("", (try asked(a, "fork 0 1 5")).body);
    try testing.expectEqual(s2, test_setups.load(.seq_cst));
    // The state counted 5 + 3 + 0 results; a plain step goes on from it.
    try testing.expectEqualStrings("10", (try asked(a, "xx")).body);

    // A crash in a chunk loses the service, as a crash in a step does.
    const r = try asked(a, "fork 9 1 0");
    try testing.expectEqual(@as(u16, 11), r.status);
    try testing.expectEqualStrings("boom in a chunk", r.text);
    try testing.expect(askPort(1, a, "x") == null);
    test_events.clearRetainingCapacity();

    // A close while a chunk never ends: the join does not run; the step is stopped at the deadline.
    const b = try opened("add", "");
    const joins = test_joins.load(.seq_cst);
    post(@intCast(b), 1, 1, "fork 9 1 3");
    os.sleepNs(20 * std.time.ns_per_ms);
    close(b);
    try expectEvents("mail 2:1@1 12 \n");
    const leaks_before = leaks();
    test_now = CLOSE_NS;
    expire(test_now);
    // The service thread, and a lane that runs the endless chunk, are stopped.
    try testing.expect(leaks() >= leaks_before + 1);
    try drain();
    try testing.expectEqual(joins, test_joins.load(.seq_cst));
}

/// The answer of `fork 64 2 4`: (2 x + 5) * 2 + 5 for x = 0 to 63, as text.
fn want64() ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (0..64) |x| {
        const y: u8 = @intCast(x);
        try out.print(gpa(), "{d} ", .{(y *% 2 +% 5) *% 2 +% 5});
    }
    return out.toOwnedSlice(gpa());
}

test "forks on lanes: results in chunk order when later chunks end first, lanes 1 and 8, shuffle mode" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    const want = try want64();
    for ([_]u32{ 8, 1 }) |n| {
        testServices();
        setLimit(n);
        defer {
            deinit();
            test_events.clearAndFree(testing.allocator);
        }
        const a = try opened("add", "");
        try testing.expectEqualStrings(want, (try asked(a, "fork 64 2 4")).body);
        // The lanes made their contexts once each at most per phase: never one a chunk.
        try testing.expect(test_setups.load(.seq_cst) <= 2 * (n + 1));
    }
    // Shuffle mode: the service thread runs the chunks in a random order, on fresh contexts at
    // random; the same answer.
    testServices();
    shuffle_seed = 7;
    defer {
        shuffle_seed = null;
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    const a = try opened("add", "");
    try testing.expectEqualStrings(want, (try asked(a, "fork 64 2 4")).body);
    try testing.expectEqualStrings("1 3 5 7 9 11 13 ", (try asked(a, "fork 7 1 0")).body);
    try testing.expectEqual(@as(u32, 0), test_lane_chunks.load(.seq_cst));
}

test "forks on lanes: a lane runs chunks, two services fork at once, a job and a fork both end" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    setLimit(4);
    defer {
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    const a = try opened("add", "");
    const b = try opened("add", "");
    // The chunk of byte 0 waits until a lane ran a chunk: the fork ends only with lanes.
    try testing.expectEqualStrings("7 9 ", (try asked(a, "fork 2 1 6")).body);
    try testing.expect(test_lane_chunks.load(.seq_cst) > 0);
    const want = try want64();
    post(@intCast(a), 1, 1, "fork 64 2 4");
    post(@intCast(b), 2, 1, "fork 64 2 4");
    const j = submit(1, "sum\t0\t0", "1000");
    try drain();
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, test_events.items, want));
    try testing.expectEqualStrings("499500", (try settleAll(j)).body);
    release(j);
}

test "forks on lanes: with one lane busy on a job, the service thread runs the fork itself" {
    if (builtin.os.tag != .linux and !builtin.os.tag.isDarwin() and !is_windows) return error.SkipZigTest;
    testServices();
    setLimit(1);
    defer {
        deinit();
        test_events.clearAndFree(testing.allocator);
    }
    const a = try opened("add", "");
    const k = submit(2, "spin\t0\t0", "");
    os.sleepNs(20 * std.time.ns_per_ms);
    try testing.expectEqualStrings("1 3 5 7 ", (try asked(a, "fork 4 1 0")).body);
    try testing.expectEqual(@as(u32, 0), test_lane_chunks.load(.seq_cst));
    cancel(k);
    try drain();
}
