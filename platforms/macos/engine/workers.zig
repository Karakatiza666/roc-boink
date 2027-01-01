//! Workers (step M18, the design in .tmp/design/macos-m18.md; upstream host/Workers.swift):
//! pure Roc jobs on a pool of background threads, so a long computation does not stop the
//! main thread. `Worker.submit!` (platforms/macos/Worker.roc) gives the host a boxed thunk
//! (`Host.work!`); a worker thread calls it on a fiber of its own and hands the answer back
//! to the main thread, where the asking task waits in place (`Host.call!` kind 240, the task
//! layer `tasks.zig`) and takes it (`Host.work_take!`).
//!
//! Why a thread is safe here: the Roc runtime counts references atomically for every value
//! a host may see (the thunk, its captures, its answer), and the job is pure (no hosted
//! function), so the thread touches no engine, scheduler or Swift state. The heap is
//! libSystem's `malloc`, which is thread-safe.
//!
//! - **The pool** (main thread): at most `limit` threads (the cores less one, 1 to 8;
//!   `BOINK_WORKERS`; the spec step `worker-pool N`), each one job at a time, a FIFO queue.
//! - **Stop** (`on_cancel: Stop`, and a timeout): the worker's stop flag. The job unwinds at
//!   its next allocation (`roc_alloc`, `roc_realloc` on the worker thread): the thread
//!   switches from the job's fiber back to its own context and never resumes the job's
//!   frames, then ends. The worker leaves the pool at once (`live` drops), but its thread
//!   counts toward the limit until the main thread hears that it ended (a reply with the
//!   outcome `ended`): a job that never allocates cannot be stopped, and the pool must not
//!   start a new thread for each one (deviation W10). What the dead frames held leaks
//!   (deviation W1).
//! - **Finish** (`on_cancel: Finish`): a canceled running job runs on, until its timeout or
//!   ten minutes; its answer is dropped.
//! - **Containment**: `roc_crashed` in a job, an allocation failure and a stack canary hit
//!   unwind the same way and the job is lost (`Lost` with the message); the worker stays.
//!   What the thread itself releases (the thunk of an unwound or unstarted job, an answer
//!   nobody takes) is released on the job's fiber too (`dropOnFiber`): a deep value would
//!   overflow the thread's own small stack (`THREAD_STACK`).
//! - **No thread**: when no thread can be started (`pthread_create`, or the fiber stack's
//!   `mmap`) and the pool has none that could take a job, the queued jobs are lost with
//!   the reason, so no asker waits for ever.
//! - **Answers**: a worker thread queues its reply under the lock and calls
//!   `boink_host_work_wake` (Swift: an async turn on the main thread that calls
//!   `boink_engine_work_done`). Test builds never call it: the step `await-work` delivers
//!   (`waitReply`), so a spec run is the same each time.
//! - **Deadlines**: the timeout counts from the request on the scheduler's clock (the fake
//!   clock of a step run): `tasks.zig` calls `expire` and merges `nextDeadline` into its wake.
//!
//! Counters for `expect-workers` (upstream's): limit, live (threads in the pool), running
//! (threads with a job, until its answer is delivered), queued, started (threads started),
//! answered, lost, stopped (threads stopped), timed out, dropped.
const std = @import("std");
const builtin = @import("builtin");
const abi = @import("roc_platform_abi.zig");
const sched_mod = @import("sched");
const engine = @import("root.zig");

const fiber = sched_mod.fiber;
const Callable = abi.RocErasedCallable;
const c = std.c;
const gpa = engine.heap;

const TRACE = @hasDecl(@import("root"), "boink_test_entries");

/// A job's fiber stack: reserved, committed as it is used.
const JOB_STACK = 16 * 1024 * 1024;
/// The worker thread's own stack (libSystem's default for a secondary thread; the same on
/// the Linux test host): it only waits and switches, every Roc call runs on the fiber.
const THREAD_STACK = 512 * 1024;
const JOB_GUARD = 256 * 1024;
/// A job with less stack than this left is lost at its next allocation (the canary).
const CANARY = 64 * 1024;
/// How long a canceled `Finish` job may run on without a timeout (upstream: ten minutes).
const FINISH_NS: u64 = 600 * std.time.ns_per_s;
const MSG_MAX = 512;

/// Swift: a reply is waiting; call `boink_engine_work_done` on the main thread, as a turn.
/// Called on a worker thread. Release builds only.
extern fn boink_host_work_wake() void;

// libSystem (glibc on the Linux test host), declared here so the library needs no libc
// module (the native build of `zig build macos-engine-test` has none).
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

// ---------------------------------------------------------------- the state

/// `ended`: not an answer; a thread out of the pool has ended (`zombies` drops).
const Outcome = enum(u8) { none, done, lost, stopped, ended };

const Worker = struct {
    serial: u32,
    // Under `M`: the mailbox from the main thread.
    thunk: Callable = null,
    job: u64 = 0,
    quit: bool = false,
    /// Out of the pool: the thread frees this when it ends; the main thread no longer
    /// touches it.
    detached: bool = false,
    cond: c.pthread_cond_t = .{},
    /// Set by the main thread; read at each allocation of the job.
    stop: std.atomic.Value(bool) = .init(false),
    // Main thread only: the job it runs, until its reply is delivered.
    current: ?*Job = null,
    // The worker thread only (the stack is mapped by the main thread before it starts).
    stack: fiber.Stack,
    base: fiber.Context = undefined,
    fib: fiber.Fiber = undefined,
    run_thunk: Callable = null,
    /// What `dropOnFiber` releases.
    drop: Callable = null,
    in_job: bool = false,
    outcome: Outcome = .none,
    result: Callable = null,
    msg: [MSG_MAX]u8 = undefined,
    msg_len: usize = 0,
};

const Reply = struct { worker: u32, job: u64, outcome: Outcome, result: Callable, msg: []u8 };

pub const Waiter = struct { task: u64, seq: u32 };

const State = enum { queued, running, finishing, done };

const Job = struct {
    id: u64,
    asker: u64,
    name: []u8,
    finish: bool,
    /// `on_quit: Finish` (`quitWork`).
    holds_quit: bool,
    /// Scheduler ns; 0: none.
    deadline: u64,
    thunk: Callable,
    state: State = .queued,
    worker: ?*Worker = null,
    waiter: ?Waiter = null,
    /// 0 while pending; then 3 done, 7 timed out, 11 lost.
    status: u16 = 0,
    result: Callable = null,
    msg: []u8 = &.{},
};

var M: c.pthread_mutex_t = .{};
/// Signaled when a reply is queued (the step `await-work` waits on it).
var DONE: c.pthread_cond_t = .{};
var replies: std.ArrayList(Reply) = .empty;
var closed = false;
/// A wake is already asked for (release builds): the next delivery clears it.
var wake_asked = false;

// Main thread only.
var pool: std.ArrayList(*Worker) = .empty;
var queue: std.ArrayList(*Job) = .empty;
var jobs: std.ArrayList(*Job) = .empty;
var job_serial: u64 = 0;
var worker_serial: u32 = 0;
var limit_set: u32 = 0;
/// Threads out of the pool (stopped) that have not ended yet, as far as the main thread
/// knows: they count toward the limit. A thread that ended says so with an `ended` reply,
/// so in a test build the count changes only at `await-work`.
var zombies: u32 = 0;
/// Some worker thread was started: the runtime symbols look at the thread-local worker.
pub var ANY: bool = false;

pub const Counts = struct { limit: u64 = 0, live: u64 = 0, running: u64 = 0, queued: u64 = 0, started: u64 = 0, answered: u64 = 0, lost: u64 = 0, stopped: u64 = 0, timed_out: u64 = 0, dropped: u64 = 0 };
var counts: Counts = .{};

/// The hooks of the task layer: the scheduler's clock and the wake of a waiting task.
pub var clock: *const fn () u64 = &zero;
pub var wake: *const fn (w: Waiter) void = &noWake;
pub var note: *const fn (msg: []const u8) void = &noNote;
fn zero() u64 {
    return 0;
}
fn noWake(_: Waiter) void {}
fn noNote(_: []const u8) void {}

/// A count for `expect-workers`: test builds only (0 B in the release library).
inline fn bump(comptime field: []const u8) void {
    if (TRACE) @field(counts, field) += 1;
}

threadlocal var WT: ?*Worker = null;

fn oom() noreturn {
    engine.fatalMsg("workers: out of memory");
}

fn lock() void {
    _ = pthread_mutex_lock(&M);
}
fn unlock() void {
    _ = pthread_mutex_unlock(&M);
}

fn trace(comptime f: []const u8, args: anytype) void {
    if (!TRACE) return;
    var buf: [300]u8 = undefined;
    note(std.fmt.bufPrint(&buf, f, args) catch "work: (trace too long)");
}

// ---------------------------------------------------------------- the pool size

/// The cores less one (the main thread keeps one), 1 to 8; `BOINK_WORKERS` sets it.
fn defaultLimit() u32 {
    if (getenv("BOINK_WORKERS")) |v| {
        if (std.fmt.parseInt(u32, std.mem.sliceTo(v, 0), 10)) |n| {
            if (n >= 1) return @min(n, 64);
        } else |_| {}
    }
    // _SC_NPROCESSORS_ONLN: 58 in libSystem, 84 in glibc.
    const n = sysconf(if (builtin.os.tag.isDarwin()) 58 else 84);
    return @intCast(std.math.clamp(n - 1, 1, 8));
}

pub fn limit() u32 {
    if (limit_set == 0) limit_set = defaultLimit();
    return limit_set;
}

/// The spec step `worker-pool N`.
pub fn setLimit(n: u32) void {
    limit_set = @max(n, 1);
}

// ---------------------------------------------------------------- the API of the task layer

/// `Host.work!` from task `asker`: `spec` is `NAME\tTIMEOUT_MS\tON_CANCEL\tON_QUIT`. Takes
/// the thunk.
pub fn submit(asker: u64, spec: []const u8, thunk: Callable) u64 {
    var it = std.mem.splitScalar(u8, spec, '\t');
    const name = it.next() orelse "";
    const timeout = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
    const finish = std.mem.eql(u8, it.next() orelse "0", "1");
    const holds_quit = std.mem.eql(u8, it.next() orelse "0", "1");
    job_serial += 1;
    const j = gpa.create(Job) catch oom();
    j.* = .{
        .id = job_serial,
        .asker = asker,
        .name = gpa.dupe(u8, name) catch oom(),
        .finish = finish,
        .holds_quit = holds_quit,
        .deadline = if (timeout == 0) 0 else clock() +| timeout *| std.time.ns_per_ms,
        .thunk = thunk,
    };
    jobs.append(gpa, j) catch oom();
    queue.append(gpa, j) catch oom();
    trace("work {d} {s}: asked", .{ j.id, j.name });
    pump();
    return j.id;
}

fn find(id: u64) ?*Job {
    for (jobs.items) |j| if (j.id == id) return j;
    return null;
}

/// The answer of job `id`, if it has one: (status, the lost message).
pub fn answerOf(id: u64) ?struct { status: u16, msg: []const u8 } {
    const j = find(id) orelse return .{ .status = 2, .msg = "" };
    if (j.status == 0) return null;
    return .{ .status = j.status, .msg = j.msg };
}

/// The asking task waits for job `id` in the wait `w`.
pub fn setWaiter(id: u64, w: ?Waiter) void {
    if (find(id)) |j| j.waiter = w;
}

/// After the asker read an answer other than done: the job goes.
pub fn release(id: u64) void {
    if (find(id)) |j| if (j.status != 0 and j.status != 3) freeJob(j);
}

/// `Host.work_take!`: the answer's thunk, handed over; the job goes.
pub fn take(id: u64) Callable {
    const j = find(id) orelse engine.fatalMsg("Worker: take of a job that is not done");
    if (j.status != 3) engine.fatalMsg("Worker: take of a job that is not done");
    const r = j.result;
    j.result = null;
    freeJob(j);
    return r;
}

/// The asking task was canceled, or it ended: its jobs go (`on_cancel`).
pub fn askerGone(task: u64) void {
    var n: usize = 0;
    while (n < jobs.items.len) {
        const j = jobs.items[n];
        if (j.asker == task and j.state != .finishing) {
            if (cancelJob(j)) continue;
        }
        n += 1;
    }
    // After every job of the task is out of the queue: a freed worker takes the next.
    pump();
}

/// The asker stopped waiting for job `id` (its wait was canceled).
pub fn cancel(id: u64) void {
    if (find(id)) |j| _ = cancelJob(j);
    pump();
}

/// Cancel one job. True when it was freed (the list shrank). The caller pumps.
fn cancelJob(j: *Job) bool {
    j.waiter = null;
    switch (j.state) {
        .queued => {
            for (queue.items, 0..) |q, k| if (q == j) {
                _ = queue.orderedRemove(k);
                break;
            };
            trace("work {d} {s}: canceled while waiting", .{ j.id, j.name });
            freeJob(j);
            return true;
        },
        .running => {
            if (j.finish) {
                j.state = .finishing;
                if (j.deadline == 0) j.deadline = clock() +| FINISH_NS;
                trace("work {d} {s}: canceled; finishing", .{ j.id, j.name });
                return false;
            }
            stopWorker(j.worker.?, "canceled");
            freeJob(j);
            return true;
        },
        .finishing => return false,
        .done => {
            freeJob(j);
            return true;
        },
    }
}

fn freeJob(j: *Job) void {
    for (jobs.items, 0..) |x, k| if (x == j) {
        _ = jobs.swapRemove(k);
        break;
    };
    if (j.thunk != null) abi.decrefErasedCallable(j.thunk, &engine.HOST);
    if (j.result != null) abi.decrefErasedCallable(j.result, &engine.HOST);
    if (j.worker) |w| if (w.current == j) {
        w.current = null;
    };
    gpa.free(j.name);
    gpa.free(j.msg);
    gpa.destroy(j);
}

/// Answer the job and wake its asker.
fn settle(j: *Job, status: u16) void {
    j.status = status;
    j.state = .done;
    j.worker = null;
    if (j.waiter) |w| {
        j.waiter = null;
        wake(w);
    }
}

// ---------------------------------------------------------------- placement

fn pump() void {
    while (queue.items.len > 0) {
        const w = idleWorker() orelse {
            // No thread could be started and none will take a job: the queue is lost.
            if (pool.items.len == 0 and zombies == 0) loseQueue("no worker thread could be started");
            return;
        };
        const j = queue.orderedRemove(0);
        lock();
        w.thunk = j.thunk;
        w.job = j.id;
        _ = pthread_cond_signal(&w.cond);
        unlock();
        j.thunk = null;
        j.state = .running;
        j.worker = w;
        w.current = j;
        trace("work {d} {s}: on worker {d}", .{ j.id, j.name, w.serial });
    }
}

fn idleWorker() ?*Worker {
    for (pool.items) |w| if (w.current == null) return w;
    if (pool.items.len + zombies >= limit()) return null;
    return spawn();
}

/// Every queued job is answered lost with `why` (no thread can take it).
fn loseQueue(why: []const u8) void {
    while (queue.items.len > 0) {
        const j = queue.orderedRemove(0);
        if (j.thunk != null) abi.decrefErasedCallable(j.thunk, &engine.HOST);
        j.thunk = null;
        bump("lost");
        j.msg = gpa.dupe(u8, why) catch oom();
        trace("work {d} {s}: lost ({s})", .{ j.id, j.name, why });
        settle(j, 11);
    }
}

fn spawn() ?*Worker {
    const stack = fiber.Stack.map(JOB_STACK, JOB_GUARD) catch {
        engine.log("workers: no stack for a worker thread");
        return null;
    };
    worker_serial += 1;
    const w = gpa.create(Worker) catch oom();
    w.* = .{ .serial = worker_serial, .stack = stack };
    ANY = true;
    var attr: c.pthread_attr_t = undefined;
    _ = pthread_attr_init(&attr);
    _ = pthread_attr_setstacksize(&attr, THREAD_STACK);
    var t: usize = 0;
    const rc = pthread_create(&t, &attr, &threadMain, w);
    _ = pthread_attr_destroy(&attr);
    if (rc != 0) {
        stack.unmap();
        gpa.destroy(w);
        engine.log("workers: no thread could be started");
        return null;
    }
    _ = pthread_detach(t);
    pool.append(gpa, w) catch oom();
    bump("started");
    return w;
}

/// Take `w` out of the pool and tell its thread to stop and end. The main thread never
/// touches it again (the thread frees it).
fn stopWorker(w: *Worker, why: []const u8) void {
    for (pool.items, 0..) |x, k| if (x == w) {
        _ = pool.orderedRemove(k);
        break;
    };
    if (w.current) |j| j.worker = null;
    w.current = null;
    zombies += 1;
    bump("stopped");
    trace("worker {d}: stopped ({s})", .{ w.serial, why });
    lock();
    w.detached = true;
    w.quit = true;
    w.stop.store(true, .release);
    _ = pthread_cond_signal(&w.cond);
    unlock();
}

// ---------------------------------------------------------------- deadlines

/// The earliest deadline of a job in flight (scheduler ns).
pub fn nextDeadline() ?u64 {
    var d: ?u64 = null;
    for (jobs.items) |j| {
        if (j.deadline == 0 or j.state == .done) continue;
        d = if (d) |x| @min(x, j.deadline) else j.deadline;
    }
    return d;
}

/// Jobs past their deadline: a queued or running one is answered `Timeout` (a running one
/// stopped); a finishing one is stopped.
pub fn expire(now: u64) void {
    var n: usize = 0;
    while (n < jobs.items.len) {
        const j = jobs.items[n];
        if (j.deadline == 0 or j.deadline > now or j.state == .done) {
            n += 1;
            continue;
        }
        j.deadline = 0;
        switch (j.state) {
            .queued => {
                for (queue.items, 0..) |q, k| if (q == j) {
                    _ = queue.orderedRemove(k);
                    break;
                };
                bump("timed_out");
                trace("work {d} {s}: timed out", .{ j.id, j.name });
                settle(j, 7);
            },
            .running => {
                stopWorker(j.worker.?, "timed out");
                bump("timed_out");
                trace("work {d} {s}: timed out", .{ j.id, j.name });
                settle(j, 7);
                pump();
            },
            .finishing => {
                stopWorker(j.worker.?, "finishing job overran");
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

/// `boink_engine_work_done`: deliver every queued reply (an entry of the adapter).
pub fn deliver() void {
    lock();
    const rs = replies.toOwnedSlice(gpa) catch oom();
    wake_asked = false;
    unlock();
    defer gpa.free(rs);
    for (rs) |r| {
        defer gpa.free(r.msg);
        if (r.outcome == .ended) {
            zombies -= 1;
            trace("worker {d}: ended", .{r.worker});
            continue;
        }
        const w = for (pool.items) |x| {
            if (x.serial == r.worker) break x;
        } else null;
        const j = if (w) |x| x.current else null;
        if (j == null or j.?.id != r.job) {
            if (r.result != null) abi.decrefErasedCallable(r.result, &engine.HOST);
            continue;
        }
        const job = j.?;
        w.?.current = null;
        switch (job.state) {
            .running => if (r.outcome == .done) {
                bump("answered");
                job.result = r.result;
                trace("work {d} {s}: answered", .{ job.id, job.name });
                settle(job, 3);
            } else {
                bump("lost");
                job.msg = gpa.dupe(u8, r.msg) catch oom();
                trace("work {d} {s}: lost ({s})", .{ job.id, job.name, r.msg });
                engine.log(r.msg);
                settle(job, 11);
            },
            .finishing => {
                if (r.outcome == .done) bump("dropped") else bump("lost");
                trace("work {d} {s}: {s} after its cancel; dropped", .{ job.id, job.name, if (r.outcome == .done) "answered" else "lost" });
                if (r.result != null) abi.decrefErasedCallable(r.result, &engine.HOST);
                freeJob(job);
            },
            else => if (r.result != null) abi.decrefErasedCallable(r.result, &engine.HOST),
        }
    }
    pump();
}

/// Jobs in flight on the main thread's books (running, finishing or queued).
fn busy() bool {
    if (queue.items.len > 0) return true;
    for (pool.items) |w| if (w.current != null) return true;
    return false;
}

/// The jobs with `on_quit: Finish` that a quit waits for: not answered yet, also a canceled
/// one that finishes.
pub fn quitWork() u32 {
    var n: u32 = 0;
    for (jobs.items) |j| n += @intFromBool(j.holds_quit and j.state != .done);
    return n;
}

/// Test builds (`await-work`): 1 a reply is waiting (call `boink_engine_work_done`), 0
/// no job in flight, 2 none came within `ms` of real time.
pub fn waitReply(ms: u64) u32 {
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_REALTIME, &ts);
    const end_ns = @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec)) + ms * std.time.ns_per_ms;
    const abs: Timespec = .{ .sec = @intCast(end_ns / std.time.ns_per_s), .nsec = @intCast(end_ns % std.time.ns_per_s) };
    lock();
    defer unlock();
    while (true) {
        if (replies.items.len > 0) return 1;
        if (!busy()) return 0;
        // Not 0: the time is up (ETIMEDOUT); 0 may also be a spurious wake.
        if (pthread_cond_timedwait(&DONE, &M, &abs) != 0) return if (replies.items.len > 0) 1 else if (busy()) 2 else 0;
    }
}

pub fn countsNow() Counts {
    var k = counts;
    k.limit = limit();
    k.live = pool.items.len;
    k.queued = queue.items.len;
    k.running = 0;
    for (pool.items) |w| {
        if (w.current != null) k.running += 1;
    }
    return k;
}

/// Teardown: every worker stops and ends; nothing it answers afterwards is delivered.
pub fn deinit() void {
    lock();
    closed = true;
    const rs = replies.toOwnedSlice(gpa) catch oom();
    unlock();
    for (rs) |r| {
        if (r.result != null) abi.decrefErasedCallable(r.result, &engine.HOST);
        gpa.free(r.msg);
    }
    gpa.free(rs);
    while (pool.items.len > 0) stopWorker(pool.items[0], "teardown");
    while (jobs.items.len > 0) freeJob(jobs.items[0]);
    queue.clearRetainingCapacity();
    zombies = 0;
}

// ---------------------------------------------------------------- the worker thread

fn threadMain(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const w: *Worker = @ptrCast(@alignCast(arg.?));
    WT = w;
    lock();
    while (true) {
        while (w.thunk == null and !w.quit) _ = pthread_cond_wait(&w.cond, &M);
        if (w.quit) {
            // Stopped before its job ran, or the pool is closing: the thunk is this
            // thread's since the main thread handed it over.
            const t = w.thunk;
            w.thunk = null;
            unlock();
            dropOnFiber(w, t);
            lock();
            break;
        }
        const thunk = w.thunk;
        const id = w.job;
        w.thunk = null;
        unlock();
        runJob(w, thunk);
        lock();
        if (closed or w.detached) {
            const r = w.result;
            w.result = null;
            unlock();
            dropOnFiber(w, r);
            lock();
            break;
        }
        replies.append(gpa, .{ .worker = w.serial, .job = id, .outcome = w.outcome, .result = w.result, .msg = gpa.dupe(u8, w.msg[0..w.msg_len]) catch oom() }) catch oom();
        w.result = null;
        _ = pthread_cond_signal(&DONE);
        const ask = !TRACE and !wake_asked;
        wake_asked = true;
        unlock();
        if (!TRACE and ask) boink_host_work_wake();
        lock();
    }
    // Out of the pool: the main thread counts this thread until it hears that it ended.
    var ask = false;
    if (w.detached and !closed) {
        replies.append(gpa, .{ .worker = w.serial, .job = 0, .outcome = .ended, .result = null, .msg = &.{} }) catch oom();
        _ = pthread_cond_signal(&DONE);
        ask = !TRACE and !wake_asked;
        wake_asked = true;
    }
    unlock();
    if (!TRACE and ask) boink_host_work_wake();
    w.stack.unmap();
    WT = null;
    gpa.destroy(w);
    return null;
}

/// Run the thunk on the job's fiber; back here when it returns or unwinds.
fn runJob(w: *Worker, thunk: Callable) void {
    w.outcome = .none;
    w.result = null;
    w.msg_len = 0;
    const s = w.stack;
    w.run_thunk = thunk;
    w.fib.prepare(s, &fiberMain);
    w.in_job = true;
    fiber.switchTo(&w.base, &w.fib.ctx);
    w.in_job = false;
    w.run_thunk = null;
    // An unwound job's frames borrowed the thunk; they never run again.
    if (w.outcome != .done) dropOnFiber(w, thunk);
    // The stack's pages go back, but for the top.
    s.trim(64 * 1024);
}

/// Release `v` on the job's fiber, not on the thread's own small stack: the last reference
/// to a deep value (a job's input, an answer nobody takes) may take deep recursion to free.
/// The fiber is free here (no job on it, or an unwound one that never resumes).
fn dropOnFiber(w: *Worker, v: Callable) void {
    if (v == null) return;
    w.drop = v;
    w.fib.prepare(w.stack, &fiberDrop);
    fiber.switchTo(&w.base, &w.fib.ctx);
}

fn fiberDrop(f: *fiber.Fiber) noreturn {
    const w: *Worker = @fieldParentPtr("fib", f);
    abi.decrefErasedCallable(w.drop, &engine.HOST);
    w.drop = null;
    fiber.switchTo(&w.fib.ctx, &w.base);
    unreachable;
}

const Unit = extern struct { _: u8 = 0 };

fn fiberMain(f: *fiber.Fiber) noreturn {
    const w: *Worker = @fieldParentPtr("fib", f);
    var out: Callable = null;
    var unit: Unit = .{};
    engine.callErased(w.run_thunk, @ptrCast(&out), &unit);
    w.in_job = false;
    abi.decrefErasedCallable(w.run_thunk, &engine.HOST);
    w.result = out;
    w.outcome = .done;
    fiber.switchTo(&w.fib.ctx, &w.base);
    unreachable;
}

fn setMsg(w: *Worker, m: []const u8) void {
    w.msg_len = @min(m.len, MSG_MAX);
    @memcpy(w.msg[0..w.msg_len], m[0..w.msg_len]);
}

/// Leave the running job for good: back to the thread's own context.
fn unwind(w: *Worker, o: Outcome, m: []const u8) noreturn {
    setMsg(w, m);
    w.outcome = o;
    w.in_job = false;
    fiber.switchTo(&w.fib.ctx, &w.base);
    unreachable;
}

// ---------------------------------------------------------------- the runtime symbols on a worker

/// The worker whose job runs on this thread now, or null (the main thread, or a worker
/// outside its job).
pub inline fn onJob() ?*Worker {
    if (!ANY) return null;
    const w = WT orelse return null;
    return if (w.in_job) w else null;
}

/// On a worker thread outside a job (its own drops): plain heap calls, no checks.
pub inline fn onWorkerThread() bool {
    return ANY and WT != null;
}

/// At each allocation of a job: a stop request or a canary hit unwinds it.
pub fn check(w: *Worker) void {
    if (w.stop.load(.acquire)) unwind(w, .stopped, "stopped");
    if (fiber.stackPointer() < w.stack.limit() + CANARY) unwind(w, .lost, "stack overflow (the canary)");
}

pub fn outOfMemory(w: *Worker) noreturn {
    unwind(w, .lost, "out of memory");
}

/// `roc_crashed` in a job: it is lost with the message.
pub fn crashed(w: *Worker, m: []const u8) noreturn {
    var buf: [MSG_MAX]u8 = undefined;
    unwind(w, .lost, std.fmt.bufPrint(&buf, "crashed: {s}", .{m[0..@min(m.len, MSG_MAX - 16)]}) catch "crashed");
}

/// `dbg` and `expect` on a worker thread: stderr (the host log is the main thread's).
pub fn stderr(prefix: []const u8, m: []const u8) void {
    _ = write(2, prefix.ptr, prefix.len);
    _ = write(2, m.ptr, m.len);
    _ = write(2, "\n", 1);
}
