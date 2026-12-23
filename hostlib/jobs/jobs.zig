//! Byte jobs of `core.Worker` on the native hosts (docs/design/gpu-worker-design.md 7.2 and 7.5,
//! row GPU4): Io kinds 140 (submit), 141 (wait) and 142 (cancel) over a pool of threads. A job is
//! a message: its name, a 0 byte, its input. A thread runs it through the host's `run` (the app's
//! `roc_job`) on a fiber of its own and gives back the list of `Worker.run_message`: 1 and the
//! output, 0 and the error text, or nothing when `main` has no jobs. No Roc value crosses threads:
//! the message and the answer are copies in `gpa`.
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
//! | Pool | at most `limit` threads (the cores less one, 1 to 8; `BOINK_WORKERS`); a FIFO queue; one job a thread |
//! | Guard | a thread calls `guard.adoptThread` (its own abandon hook, abandon stack and alternate signal stack) and runs each job on a fiber that the guard knows (`enterFiber`): the canary, a guard hit and `roc_crashed` lose only that job |
//! | Stop | a cancel (`Stop`) or a timeout sets the stop flag and calls `guard.interrupt` (a signal; on Windows the suspended thread's context is moved): Roc code is left at once, host code when it ends; the thread then ends, and what the job held leaks (`leaks`) |
//! | Finish | a canceled `Finish` job runs on (at most `FINISH_NS` with no timeout); its answer is dropped |
//! | Answers | a thread queues its reply and calls `wake` (none in test builds: `waitReply`); the main thread calls `deliver` |
//! | Deadlines | from the request, on the host's clock: the host calls `expire` and merges `nextDeadline` into its wake |
//! | Heap | `gpa` must be thread-safe: a thread allocates its answer there |
//!
//! Everything but the thread code and the runtime hooks is for the main thread.
const std = @import("std");
const builtin = @import("builtin");
const sched_mod = @import("sched");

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

pub const Waiter = struct { task: u64, seq: u32 };

pub const Config = struct {
    /// Thread-safe: the threads allocate their answers in it.
    gpa: std.mem.Allocator,
    /// On a job thread, on its fiber: the list of the app's `roc_job` for `msg`, copied into
    /// `gpa`. It marks its Roc call with `roc(true)` and `roc(false)`.
    run: *const fn (msg: []const u8) []u8,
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

// ---------------------------------------------------------------- the state

/// `ended`: not an answer; a thread out of the pool has ended.
const Outcome = enum(u8) { none, done, lost, stopped, ended };

pub const Thread = struct {
    serial: u32,
    // Under `M`.
    msg: ?[]u8 = null,
    job: u64 = 0,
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
    // The main thread only.
    current: ?*Job = null,
    // The thread only (mapped by the main thread before it starts).
    stack: fiber.Stack,
    side: []align(16) u8,
    alt: []align(16) u8,
    base: fiber.Context = undefined,
    fib: fiber.Fiber = undefined,
    run_msg: []const u8 = &.{},
    in_job: bool = false,
    outcome: Outcome = .none,
    out: []u8 = &.{},
    why: [MSG_MAX]u8 = undefined,
    why_len: usize = 0,
};

const Reply = struct { thread: u32, job: u64, outcome: Outcome, out: []u8, why: []u8 };

const State = enum { queued, running, finishing, done };

const Job = struct {
    id: u64,
    asker: u64,
    name: []u8,
    finish: bool,
    /// Clock ns; 0: none.
    deadline: u64,
    /// The message, until a thread takes it.
    msg: []u8,
    state: State = .queued,
    thread: ?*Thread = null,
    waiter: ?Waiter = null,
    /// 0 while pending; then 200, 7 timed out, 11 lost.
    status: u16 = 0,
    /// 200: the output; 11: why.
    body: []u8 = &.{},
};

/// An answer of kind 141, borrowed until `release`.
pub const Answer = struct { status: u16, body: []const u8 = &.{}, text: []const u8 = &.{} };

var M: Mutex = .{};
/// Signaled when a reply is queued (`waitReply`).
var DONE: Cond = .{};
var replies: std.ArrayList(Reply) = .empty;
var closed = false;
var wake_asked = false;

// The main thread only.
var pool: std.ArrayList(*Thread) = .empty;
var queue: std.ArrayList(*Job) = .empty;
var jobs: std.ArrayList(*Job) = .empty;
var job_serial: u64 = 0;
var thread_serial: u32 = 0;
var limit_set: u32 = 0;
/// Threads out of the pool that have not ended yet, as far as the main thread knows.
var zombies: u32 = 0;
/// Jobs that were stopped or lost: what they held leaks.
var leaked: u32 = 0;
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
    if (!ON) guard.installStop();
    ON = true;
}

/// Teardown: every thread stops and ends; nothing it answers afterwards is delivered.
pub fn deinit() void {
    if (!ON) return;
    lock();
    closed = true;
    const rs = replies.toOwnedSlice(gpa()) catch oom();
    unlock();
    for (rs) |r| freeReply(r);
    gpa().free(rs);
    while (pool.items.len > 0) stopThread(pool.items[0], "teardown");
    while (jobs.items.len > 0) freeJob(jobs.items[0]);
    jobs.deinit(gpa());
    queue.deinit(gpa());
    pool.deinit(gpa());
    jobs = .empty;
    queue = .empty;
    pool = .empty;
    zombies = 0;
}

fn freeReply(r: Reply) void {
    gpa().free(r.out);
    gpa().free(r.why);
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
    return @intCast(std.math.clamp(n - 1, 1, 8));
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

/// Kind 140 from task `asker`: `spec` is `NAME\tTIMEOUT_MS\tON_CANCEL[\t...]`, `input` the bytes
/// (copied). The job's id.
pub fn submit(asker: u64, spec: []const u8, input: []const u8) u64 {
    var it = std.mem.splitScalar(u8, spec, '\t');
    const name = it.next() orelse "";
    const timeout = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
    const finish = std.mem.eql(u8, it.next() orelse "0", "1");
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
        .deadline = if (timeout == 0) 0 else cfg.clock() +| timeout *| std.time.ns_per_ms,
        .msg = msg,
    };
    jobs.append(gpa(), j) catch oom();
    queue.append(gpa(), j) catch oom();
    trace("job {d} {s}: asked", .{ j.id, j.name });
    pump();
    return j.id;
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
        200 => .{ .status = 200, .body = j.body },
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
    switch (j.state) {
        .queued => {
            for (queue.items, 0..) |q, k| if (q == j) {
                _ = queue.orderedRemove(k);
                break;
            };
            trace("job {d} {s}: canceled while queued", .{ j.id, j.name });
            freeJob(j);
            return true;
        },
        .running => {
            if (j.finish) {
                j.state = .finishing;
                if (j.deadline == 0) j.deadline = cfg.clock() +| FINISH_NS;
                trace("job {d} {s}: canceled; finishing", .{ j.id, j.name });
                return false;
            }
            stopThread(j.thread.?, "canceled");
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
    if (j.thread) |t| if (t.current == j) {
        t.current = null;
    };
    gpa().free(j.name);
    gpa().free(j.msg);
    gpa().free(j.body);
    gpa().destroy(j);
}

fn settle(j: *Job, status: u16) void {
    j.status = status;
    j.state = .done;
    j.thread = null;
    if (j.waiter) |w| {
        j.waiter = null;
        cfg.notify(w);
    }
}

// ---------------------------------------------------------------- placement

fn pump() void {
    while (queue.items.len > 0) {
        const t = idleThread() orelse {
            if (pool.items.len == 0 and zombies == 0) loseQueue("no job thread could be started");
            return;
        };
        const j = queue.orderedRemove(0);
        lock();
        t.msg = j.msg;
        t.job = j.id;
        condSignal(&t.cond);
        unlock();
        j.msg = &.{};
        j.state = .running;
        j.thread = t;
        t.current = j;
        trace("job {d} {s}: on thread {d}", .{ j.id, j.name, t.serial });
    }
}

fn idleThread() ?*Thread {
    for (pool.items) |t| if (t.current == null) return t;
    if (pool.items.len + zombies >= limit()) return null;
    return spawn();
}

fn loseQueue(why: []const u8) void {
    while (queue.items.len > 0) {
        const j = queue.orderedRemove(0);
        j.body = gpa().dupe(u8, why) catch oom();
        trace("job {d} {s}: lost ({s})", .{ j.id, j.name, why });
        settle(j, 11);
    }
}

fn spawn() ?*Thread {
    const stack = fiber.Stack.map(JOB_STACK, JOB_GUARD) catch return null;
    const side = gpa().alignedAlloc(u8, .@"16", SIDE_STACK) catch oom();
    const alt = gpa().alignedAlloc(u8, .@"16", SIDE_STACK) catch oom();
    thread_serial += 1;
    const t = gpa().create(Thread) catch oom();
    t.* = .{ .serial = thread_serial, .stack = stack, .side = side, .alt = alt };
    ANY = true;
    if (!startThread(t)) {
        stack.unmap();
        gpa().free(side);
        gpa().free(alt);
        gpa().destroy(t);
        return null;
    }
    pool.append(gpa(), t) catch oom();
    trace("job thread {d}: started", .{t.serial});
    return t;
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
    if (t.current) |j| j.thread = null;
    t.current = null;
    zombies += 1;
    leaked += 1;
    trace("job thread {d}: stopped ({s})", .{ t.serial, why });
    lock();
    t.detached = true;
    t.quit = true;
    t.stop.store(true, .release);
    condSignal(&t.cond);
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
    return d;
}

/// Jobs past their deadline are answered 7 (a running one is stopped); a finishing one stops.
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
                trace("job {d} {s}: timed out", .{ j.id, j.name });
                settle(j, 7);
            },
            .running => {
                stopThread(j.thread.?, "timed out");
                trace("job {d} {s}: timed out", .{ j.id, j.name });
                settle(j, 7);
                pump();
            },
            .finishing => {
                stopThread(j.thread.?, "finishing job overran");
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
        if (r.outcome == .ended) {
            // A thread of a run before `deinit` may end after the next `init`.
            zombies -|= 1;
            trace("job thread {d}: ended", .{r.thread});
            continue;
        }
        const t = for (pool.items) |x| {
            if (x.serial == r.thread) break x;
        } else null;
        const j = if (t) |x| x.current else null;
        if (j == null or j.?.id != r.job) {
            gpa().free(r.out);
            continue;
        }
        const job = j.?;
        t.?.current = null;
        if (r.outcome != .done) leaked += 1;
        switch (job.state) {
            .running => if (r.outcome == .done) answered(job, r.out) else {
                gpa().free(r.out);
                job.body = gpa().dupe(u8, r.why) catch oom();
                trace("job {d} {s}: lost ({s})", .{ job.id, job.name, r.why });
                settle(job, 11);
            },
            .finishing => {
                trace("job {d} {s}: {s} after its cancel; dropped", .{ job.id, job.name, if (r.outcome == .done) "answered" else "lost" });
                gpa().free(r.out);
                freeJob(job);
            },
            else => gpa().free(r.out),
        }
    }
    pump();
}

/// The list of `Worker.run_message`: 1 and the output, 0 and why, empty with no `jobs` in main.
fn answered(job: *Job, out: []u8) void {
    if (out.len > 0 and out[0] == 1) {
        job.body = gpa().dupe(u8, out[1..]) catch oom();
        gpa().free(out);
        trace("job {d} {s}: answered", .{ job.id, job.name });
        return settle(job, 200);
    }
    job.body = if (out.len == 0) gpa().dupe(u8, "no jobs in main") catch oom() else gpa().dupe(u8, out[1..]) catch oom();
    gpa().free(out);
    trace("job {d} {s}: lost ({s})", .{ job.id, job.name, job.body });
    settle(job, 11);
}

/// Jobs in flight, or stopped threads that have not ended.
fn busy() bool {
    if (queue.items.len > 0 or zombies > 0) return true;
    for (pool.items) |t| if (t.current != null) return true;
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
        if (replies.items.len > 0) return 1;
        if (!busy()) return 0;
        if (pthread_cond_timedwait(&DONE, &M, &abs) != 0) return if (replies.items.len > 0) 1 else if (busy()) 2 else 0;
    }
}

fn winWaitReply(ms: u64) u32 {
    const end_ns = os.monoNs() + ms * std.time.ns_per_ms;
    lock();
    defer unlock();
    while (true) {
        if (replies.items.len > 0) return 1;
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

/// Jobs in flight (queued or running).
pub fn inFlight() bool {
    for (jobs.items) |j| if (j.state != .done) return true;
    return false;
}

/// Threads and jobs now, for tests: the pool, the stopped threads not ended, queued, running.
pub fn counts() struct { live: usize, zombies: u32, queued: usize, running: usize } {
    var running: usize = 0;
    for (pool.items) |t| {
        if (t.current != null) running += 1;
    }
    return .{ .live = pool.items.len, .zombies = zombies, .queued = queue.items.len, .running = running };
}

// ---------------------------------------------------------------- the thread

fn threadMain(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const t: *Thread = @ptrCast(@alignCast(arg.?));
    T = t;
    const tid = guard.adoptThread(&onAbandon, t.side, t.alt);
    lock();
    t.tid = tid;
    t.ready = true;
    while (true) {
        while (t.msg == null and !t.quit) condWait(&t.cond);
        if (t.quit) break;
        const msg = t.msg.?;
        const id = t.job;
        t.msg = null;
        unlock();
        runJob(t, msg);
        gpa().free(msg);
        lock();
        if (closed or t.detached) break;
        const why = gpa().dupe(u8, t.why[0..t.why_len]) catch oom();
        replies.append(gpa(), .{ .thread = t.serial, .job = id, .outcome = t.outcome, .out = t.out, .why = why }) catch oom();
        t.out = &.{};
        condSignal(&DONE);
        const ask = cfg.wake != null and !wake_asked;
        wake_asked = true;
        unlock();
        if (ask) cfg.wake.?();
        lock();
    }
    // A message handed over but never run is this thread's to free.
    if (t.msg) |m| gpa().free(m);
    t.msg = null;
    gpa().free(t.out);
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
    t.stack.unmap();
    gpa().free(t.side);
    gpa().free(t.alt);
    gpa().destroy(t);
    return null;
}

/// Run the message on the job's fiber; back here when it returns or is left.
fn runJob(t: *Thread, msg: []const u8) void {
    t.outcome = .none;
    t.out = &.{};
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
    const out = cfg.run(t.run_msg);
    roc(false);
    t.out = out;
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

// ---------------------------------------------------------------- tests

const testing = std.testing;

/// The test's `run`: `sum N` the sum of 0 to N-1; `spin` a pure loop; `deep N` a recursion of
/// depth N with no allocation; `boom` a crash; `alloc` allocations until stopped.
fn testRun(msg: []const u8) []u8 {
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
        out = std.fmt.bufPrint(&buf, "\x01{d}", .{s}) catch unreachable;
    } else if (std.mem.eql(u8, name, "spin")) {
        var i: u64 = 0;
        while (true) {
            i +%= 1;
            std.mem.doNotOptimizeAway(&i);
        }
    } else if (std.mem.eql(u8, name, "deep")) {
        const n = std.fmt.parseInt(u64, input, 10) catch 0;
        out = std.fmt.bufPrint(&buf, "\x01{d}", .{deep(n)}) catch unreachable;
    } else if (std.mem.eql(u8, name, "boom")) {
        crashed(T.?, "boom in a job");
    } else if (std.mem.eql(u8, name, "alloc")) {
        while (true) {
            guard.enterHost();
            check(T.?);
            guard.leaveHost();
        }
    } else {
        out = "\x00no job";
    }
    roc(false);
    return gpa().dupe(u8, out) catch @panic("oom");
}

noinline fn deep(n: u64) u64 {
    if (n == 0) return 0;
    var pad: [64]u8 = undefined;
    std.mem.doNotOptimizeAway(&pad);
    return n -% deep(n - 1);
}


var test_now: u64 = 0;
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
    init(.{ .gpa = std.heap.c_allocator, .run = &testRun, .clock = &testClock, .notify = &testNotify, .fatal = &testFatal });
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
