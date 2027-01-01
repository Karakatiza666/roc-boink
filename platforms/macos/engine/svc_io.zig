//! The work of the macOS engine on the IO pool of the native hosts (hostlib/io, design 0010
//! step MV-SV2): picked-file reads, digests and saved copies (`Io` kinds 80 to 82) and child
//! processes (kinds 50 to 56, as `platforms/dvui/host/tasks.zig` has them). The main thread
//! never blocks: a task waits on its fiber, the worker posts a completion, and
//! `boink_host_work_wake` brings it in through `boink_engine_work_done` (`deliver`). A test
//! run gets no wake: the step `await-work` delivers (`waitReply`).
//!
//! macOS and the Linux test host only (`on`): iOS and Android answer status 3 or keep the
//! main-thread reads, and their libraries link no pool.
const std = @import("std");
const builtin = @import("builtin");
const hostio = @import("hostio");
const tasks = @import("tasks.zig");
const engine = @import("root.zig");
const Store = @import("store");
const sched_mod = @import("sched");

pub const on = !builtin.abi.isAndroid() and !@hasDecl(@import("root"), "boink_android") and (builtin.os.tag == .macos or builtin.os.tag == .linux);
const TRACE = @hasDecl(@import("root"), "boink_test_entries");

const Pool = hostio.pool.Pool;
const Job = hostio.pool.Job;
const Proc = hostio.pool.Proc;
const completion = hostio.completion;
const Answer = tasks.Answer;
const answer = tasks.answer;
const answerBytes = tasks.answerBytes;
const TaskId = sched_mod.TaskId;
const gpa = engine.heap;

extern fn boink_host_work_wake() void;

/// A task waiting for a completion: a job's, the `ready` of a spawned child's pump, or a
/// request of a service with threads of its own (`svc_sqlite.zig`, `svc_tcp.zig`).
/// `job`: the job to cancel when the task goes (0: none). `child`: a wait for a child process.
const Wait = struct { task: TaskId, seq: u32, job: u64 = 0, child: bool = false, done: ?*completion.Completion = null };
var waits: std.ArrayList(Wait) = .empty;
var queue: completion.Queue = undefined;
var pool: Pool = undefined;
var started = false;
/// Test runs: signaled by each completion, for `waitReply`.
var arrived: completion.Signal = .{};
/// The children of `spawn!`, each until its scope ends (`release`).
var procs: std.ArrayList(*Proc) = .empty;
var next_proc: u64 = 1;

fn oom() noreturn {
    tasks.guard.fatal("tasks: out of memory");
}

fn wake(_: ?*anyopaque) void {
    if (TRACE) arrived.notify() else boink_host_work_wake();
}

fn start() void {
    if (started) return;
    started = true;
    queue = completion.Queue.init(gpa, .{ .wake = &wake });
    pool.init(gpa, &queue, &digestOnWorker);
}

/// Stop the pool and the children (after every task ended).
pub fn deinit() void {
    if (!started) return;
    started = false;
    for (procs.items) |pr| pr.release();
    procs.clearAndFree(gpa);
    pool.deinit();
    for (waits.items) |w| if (w.done) |c| queue.destroy(c);
    waits.clearAndFree(gpa);
    queue.deinit();
}

fn noWriteBack(_: []const u8, _: ?[]const u8) void {}
fn storeOom(_: []const u8) noreturn {
    oom();
}

/// The pool's `DigestFn`: the store streams the file with no size bound. A store of its own,
/// as the main thread's `store` is not shared; `digestFile` only reads `path`.
fn digestOnWorker(alloc: std.mem.Allocator, path: [:0]const u8, alg: []const u8, out: *[64]u8) error{ UnknownAlg, Unreadable }![]const u8 {
    var st = Store.init(.{ .gpa = alloc, .writeBack = noWriteBack, .fatal = storeOom });
    const f: Store.File = .{ .id = 0, .name = &.{}, .mime = &.{}, .size = 0, .path = @constCast(path), .bytes = null };
    return st.digestFile(&f, alg, Store.DIGEST_CHUNK, out);
}

// ---------------------------------------------------------------- waits

/// `boink_engine_work_done`: give each completion to its wait and wake the task.
pub fn deliver() void {
    if (!started) return;
    var batch = queue.drain();
    while (batch.next()) |c| {
        const w = findWait(c.waiter.task, c.waiter.seq) orelse {
            queue.destroy(c);
            continue;
        };
        if (w.done != null) {
            queue.destroy(c);
            continue;
        }
        w.done = c;
        tasks.sched.wakeIf(w.task, w.seq);
    }
}

fn findWait(task: TaskId, seq: u32) ?*Wait {
    for (waits.items) |*w| if (w.task == task and w.seq == seq) return w;
    return null;
}

/// Take the wait of `task` with `seq` off the list.
fn takeWait(task: TaskId, seq: u32) ?Wait {
    for (waits.items, 0..) |w, n| if (w.task == task and w.seq == seq) return waits.swapRemove(n);
    return null;
}

/// A task ended: an abandoned one leaves its wait behind.
pub fn taskEnded(task: TaskId) void {
    var n: usize = 0;
    while (n < waits.items.len) {
        const w = waits.items[n];
        if (w.task != task) {
            n += 1;
            continue;
        }
        if (w.done) |c| queue.destroy(c) else if (w.job != 0) pool.cancel(w.job);
        _ = waits.swapRemove(n);
    }
}

/// `await-work` of a test run: 1 a completion is queued (then call `boink_engine_work_done`),
/// 0 no task waits for one, 2 none came within `ms` of real time.
pub fn waitReply(ms: u64) u32 {
    const end = hostio.os.monoNs() + ms * std.time.ns_per_ms;
    while (true) {
        const seen = arrived.current();
        if (started and queue.head.load(.acquire) != null) return 1;
        if (waits.items.len == 0) return 0;
        const now = hostio.os.monoNs();
        if (now >= end) return 2;
        arrived.wait(seen, end - now);
    }
}

// ---------------------------------------------------------------- waits of other services (SQLite, TCP)

/// The queue that `deliver` reads, for a service with threads of its own.
pub fn completions() *completion.Queue {
    start();
    return &queue;
}

/// Begin a wait of `i` for one completion: send the request with this waiter, then `endWait`.
/// Null: the task is canceled.
pub fn beginWait(i: *tasks.Info) ?completion.Waiter {
    start();
    const seq = tasks.sched.beginWait() orelse return null;
    waits.append(gpa, .{ .task = i.id, .seq = seq }) catch oom();
    return .{ .task = i.id, .seq = seq };
}

/// Wait for the completion of `waiter`; free it with `destroy`. Null: the task was canceled.
pub fn endWait(i: *tasks.Info, waiter: completion.Waiter) ?*completion.Completion {
    const ok = tasks.sched.endWait();
    const w = takeWait(i.id, waiter.seq) orelse tasks.guard.fatal("tasks: a service wait went missing");
    if (ok) return w.done;
    if (w.done) |c| queue.destroy(c);
    return null;
}

pub fn destroy(c: *completion.Completion) void {
    queue.destroy(c);
}

// ---------------------------------------------------------------- jobs

fn newJob(kind: hostio.pool.Kind, path: []const u8, body: []const u8, max: u64) *Job {
    const j = gpa.create(Job) catch oom();
    j.* = .{ .waiter = .{ .task = 0, .seq = 0 }, .kind = kind, .max = max };
    if (path.len > 0) j.path = gpa.dupeSentinel(u8, path, 0) catch oom();
    if (body.len > 0) j.body = gpa.dupe(u8, body) catch oom();
    return j;
}

/// Submit a job (takes it) and wait for its completion. A cancel stops the job.
fn runWait(i: *tasks.Info, j: *Job) Answer {
    start();
    if (j.kind == .run) j.wake = hostio.os.EventFd.init() catch null;
    const seq = tasks.sched.beginWait() orelse {
        pool.freeJob(j);
        return answer(2, 0, "");
    };
    j.waiter = .{ .task = i.id, .seq = seq };
    const id = pool.submit(j) catch |e| {
        pool.freeJob(j);
        return answer(6, 0, @errorName(e));
    };
    waits.append(gpa, .{ .task = i.id, .seq = seq, .job = id }) catch oom();
    const ok = tasks.sched.endWait();
    const w = takeWait(i.id, seq) orelse tasks.guard.fatal("tasks: a pool wait went missing");
    const c = w.done orelse {
        pool.cancel(id);
        return answer(2, 0, "");
    };
    defer queue.destroy(c);
    if (!ok) return answer(2, 0, "");
    tasks.note("t{d} job {d}: {d}", .{ i.serial, id, c.status });
    return answerBytes(c.status, c.num, c.text, c.body);
}

// ---------------------------------------------------------------- picked files and saves

/// Kind 80: `len` bytes from `at` of the file at `path` (fewer at its end).
pub fn read(i: *tasks.Info, path: []const u8, at: u64, len: u64) Answer {
    if (i.canceled) return answer(2, 0, "");
    const j = newJob(.read_at, path, "", len);
    j.at = at;
    var a = runWait(i, j);
    // The pool names the errno; the app sees the text of the main-thread read.
    if (a.status == 6) {
        a.text.decref(&engine.HOST);
        a.text = tasks.rocStr("cannot read the file");
    }
    if (a.status == 200) a.num = 0;
    return a;
}

/// Kind 81: the digest of the file at `path` by the algorithm `alg`.
pub fn digest(i: *tasks.Info, path: []const u8, alg: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    var out: [64]u8 = undefined;
    if (Store.digest(alg, "", &out) == null) return answer(6, 0, "unknown digest");
    return runWait(i, newJob(.digest, path, alg, 0));
}

/// Copy `src` to `dest`, atomically where the directory allows it: a sandboxed app may write
/// the file a save panel gave it and nothing beside it.
pub fn copy(i: *tasks.Info, src: []const u8, dest: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    // The source itself: nothing to write, and an in-place write would empty it.
    if (std.mem.eql(u8, src, dest)) return answer(200, 0, "");
    const j = newJob(.copy, dest, "", 0);
    j.src = gpa.dupeSentinel(u8, src, 0) catch oom();
    j.or_in_place = true;
    return runWait(i, j);
}

/// A whole file, for a test run that records a saved copy.
pub fn readWhole(i: *tasks.Info, path: []const u8) Answer {
    return runWait(i, newJob(.read, path, "", 0));
}

/// A setup file of a spec as a real file (`host-answer "file-on-disk"`), so its reads go
/// through the pool. The path, or null when it cannot be written.
pub fn diskFile(buf: []u8, name: []const u8, bytes: []const u8) ?[]const u8 {
    const dir = if (std.c.getenv("TMPDIR")) |d| std.mem.span(d) else "/tmp";
    var tag: u64 = next_proc;
    next_proc += 1;
    tag +%= hostio.os.monoNs();
    const path = std.fmt.bufPrintSentinel(buf, "{s}/boink-spec-{d}-{s}", .{ dir, tag, name }, 0) catch return null;
    return switch (hostio.pool.writeAtomic(path, tag, bytes, "", null)) {
        .ok => path,
        else => null,
    };
}

// ---------------------------------------------------------------- folders (kinds 190 to 198)

/// One operation of `hostlib/io/folder.zig` in the folder `root` (`svc_folders.zig`).
pub fn folder(i: *tasks.Info, op: hostio.folder.Op, root: []const u8, rel: []const u8, body: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    const j = newJob(.folder, root, body, 0);
    j.folder_op = op;
    if (rel.len > 0) j.src = gpa.dupeSentinel(u8, rel, 0) catch oom();
    return runWait(i, j);
}

// ---------------------------------------------------------------- child processes (kinds 50 to 56)

/// The `\0`-separated `cwd\0program\0arg...` of kinds 50 and 51, as owned argv (empty: no program).
const Command = struct {
    cwd: [:0]u8,
    argv: [][:0]u8,

    fn parse(text: []const u8) ?Command {
        var it = std.mem.splitScalar(u8, text, 0);
        const cwd = it.first();
        var argv: std.ArrayList([:0]u8) = .empty;
        while (it.next()) |arg| argv.append(gpa, gpa.dupeSentinel(u8, arg, 0) catch oom()) catch oom();
        const args = argv.toOwnedSlice(gpa) catch oom();
        const c: Command = .{ .cwd = gpa.dupeSentinel(u8, cwd, 0) catch oom(), .argv = args };
        if (args.len > 0 and args[0].len > 0) return c;
        c.deinit();
        return null;
    }

    fn deinit(c: Command) void {
        for (c.argv) |a| gpa.free(a);
        gpa.free(c.argv);
        gpa.free(c.cwd);
    }
};

/// Kinds 50 to 56 (DESIGN.md 5.3): run, spawn, read a line, write, close stdin, wait, kill.
pub fn process(i: *tasks.Info, kind: u32, num: u64, text: []const u8, body: []const u8) Answer {
    return switch (kind) {
        50 => run(i, num, text, body),
        51 => spawn(i, text),
        52, 55 => procWait(i, kind, num),
        else => procCtl(i, kind, num, body),
    };
}

/// Kind 50: run a child to its end (`max`: the bound of its output).
fn run(i: *tasks.Info, max: u64, text: []const u8, stdin: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    const cmd = Command.parse(text) orelse return answer(4, 0, "");
    const j = newJob(.run, "", stdin, max);
    j.argv = cmd.argv;
    if (cmd.cwd.len > 0) j.cwd = cmd.cwd else gpa.free(cmd.cwd);
    tasks.note("t{d} run {s}", .{ i.serial, j.argv[0] });
    return runWait(i, j);
}

/// Kind 51: spawn a child owned by the task's innermost scope.
fn spawn(i: *tasks.Info, text: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    const cmd = Command.parse(text) orelse return answer(4, 0, "");
    defer cmd.deinit();
    start();
    const id = next_proc;
    next_proc += 1;
    const pr = hostio.pool.spawnProc(&pool, id, cmd.argv, cmd.cwd) catch |e| return switch (e) {
        error.NotFound => answer(4, 0, cmd.argv[0]),
        error.Denied => answer(5, 0, cmd.argv[0]),
        else => answer(6, 0, @errorName(e)),
    };
    procs.append(gpa, pr) catch oom();
    tasks.sched.addConn(id);
    tasks.note("t{d} spawn {s}: p{d}", .{ i.serial, cmd.argv[0], id });
    return answer(200, id, "");
}

fn procOf(id: u64) ?*Proc {
    for (procs.items) |pr| if (pr.id == id) return pr;
    return null;
}

/// Kinds 52 (read a line) and 55 (wait for the exit): receive-type waits, so a canceled read
/// loses nothing.
fn procWait(i: *tasks.Info, kind: u32, id: u64) Answer {
    while (true) {
        const pr = procOf(id) orelse return answer(if (kind == 52) 0 else 3, 0, "");
        const seq = tasks.sched.beginWait() orelse return answer(2, 0, "");
        const waiter: completion.Waiter = .{ .task = i.id, .seq = seq };
        if (kind == 52) {
            switch (pr.readLine(waiter) catch return answer(6, 0, "OutOfMemory")) {
                .line => |line| {
                    defer gpa.free(line);
                    return answerBytes(200, 0, "", line);
                },
                .eof => return answer(0, 0, ""),
                .wait => {},
            }
        } else if (pr.waitExit(waiter)) |code| {
            tasks.note("t{d} p{d} exit {d}", .{ i.serial, id, code });
            return answer(200, @as(u32, @bitCast(code)), "");
        }
        waits.append(gpa, .{ .task = i.id, .seq = seq, .child = true }) catch oom();
        const ok = tasks.sched.endWait();
        const w = takeWait(i.id, seq) orelse tasks.guard.fatal("tasks: a pool wait went missing");
        if (w.done) |c| queue.destroy(c);
        if (!ok) {
            if (procOf(id)) |x| x.dropWaiters();
            return answer(2, 0, "");
        }
    }
}

/// Kinds 53 (write stdin), 54 (close stdin), 56 (kill): never wait.
fn procCtl(i: *tasks.Info, kind: u32, id: u64, bytes: []const u8) Answer {
    if (i.canceled) return answer(2, 0, "");
    const pr = procOf(id) orelse return answer(3, 0, "");
    switch (kind) {
        53 => pr.write(bytes) catch return answer(3, 0, ""),
        54 => pr.closeStdin(),
        else => pr.child.term(),
    }
    return answer(200, 0, "");
}

/// A scope ended (`sched.release_conn`): its child is killed. Waits of other tasks on it
/// (a handle kept in the model) ask again and end.
pub fn release(_: *tasks.Task, id: u64) void {
    for (procs.items, 0..) |pr, n| if (pr.id == id) {
        _ = procs.swapRemove(n);
        pr.release();
        break;
    };
    for (waits.items) |w| if (w.child) tasks.sched.wakeIf(w.task, w.seq);
}
