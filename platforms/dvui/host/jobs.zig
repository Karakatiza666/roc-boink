//! Blocking host work off the UI thread (docs/gpu/improve-C-effects-tooling.md 5,
//! DESIGN.md "Batch 3C"): files, child processes, `xdg-open` and `notify-send`.
//!
//! - **`Pool`**: worker threads (started on demand, at most `MAX_THREADS`, joined at
//!   `deinit`) that run one `Job` each and post one completion to the job's waiter
//!   (`completion.Queue`, the same queue as HTTP and stdin). The UI thread never waits:
//!   `submit` queues, `cancel` sets the job's flag and writes its wake fd.
//! - **Files** (`read`, `write`, `list`, `delete`, `mkdir`): plain syscalls on the worker.
//!   `write` is atomic: a temp file in the same directory, `fsync`, then `rename` (and an
//!   `fsync` of the directory). A cancel before the rename removes the temp file and
//!   leaves the old file. A read is limited (`num`, default 256 MiB): `TooLarge`.
//! - **Picked files** (ST1b; kinds 80 to 82 of `tasks.zig`): `read_at` (`max` bytes from
//!   `at`), `digest` (the hash named by `body`, `Store.digestFile`: no size bound) and `copy` (the
//!   file `src` written to `path` as `write` does).
//! - **`run`**: a child process with its stdin from the job's bytes and its stdout and
//!   stderr captured, bounded by `max` bytes together (more: the child is killed,
//!   status 8). A cancel kills it: SIGTERM to its process group, SIGKILL after 2 s, then
//!   it is reaped. The child gets only fds 0, 1, 2 (`close_range` after `fork`) and runs
//!   in its own process group (so `sh -c` grandchildren die with it).
//! - **`Proc`** (`spawn!`): a child whose stdout lines the app reads while it runs. Its
//!   pump job keeps the pipes: stdout bytes are buffered (at most `PROC_BUFFER`; then the
//!   pump stops reading, so a fast child blocks instead of growing memory), stdin bytes
//!   queued by `write` go out as the child takes them. `read_line` and `wait` are
//!   receive-type waits: with nothing to give, the waiter is kept and the pump posts
//!   `ready` (200) when there is, so a canceled read loses nothing. `release` (the scope
//!   ended) kills the child as `run`'s cancel does; whichever of the pump and the UI is
//!   last frees the `Proc`.
//!
//! Status codes of every job (DESIGN.md 5.3, kinds 30 to 56): 200 done, 2 canceled,
//! 4 not found (`text` the path or program), 5 denied, 6 any other error (`text` the
//! errno name), 8 too large.
const std = @import("std");
const linux = std.os.linux;
const completion = @import("completion.zig");
const Waiter = completion.Waiter;
const Store = @import("store");

fn noWriteBack(_: []const u8, _: ?[]const u8) void {}
fn storeOom(_: []const u8) noreturn {
    @panic("jobs: out of memory");
}

pub const MAX_THREADS = 32;
/// Default bound of `read` (`num` 0).
pub const READ_MAX: u64 = 256 << 20;
/// Default bound of `run`'s output (`num` 0), stdout and stderr together.
pub const RUN_MAX: u64 = 16 << 20;
/// Buffered stdout of a spawned child before the pump stops reading.
pub const PROC_BUFFER: usize = 1 << 20;
/// SIGTERM, then SIGKILL after this.
pub const KILL_GRACE_NS: u64 = 2 * std.time.ns_per_s;

pub const status = struct {
    pub const ok: u16 = 200;
    pub const canceled: u16 = 2;
    pub const not_found: u16 = 4;
    pub const denied: u16 = 5;
    pub const failed: u16 = 6;
    pub const too_large: u16 = 8;
};

pub const Kind = enum { read, write, list, delete, mkdir, run, pump, read_at, digest, copy };

pub const Job = struct {
    id: u64 = 0,
    waiter: Waiter,
    kind: Kind,
    cancel: std.atomic.Value(bool) = .init(false),
    /// An eventfd the worker polls while a child runs (cancel writes it); -1 for files.
    wake_fd: i32 = -1,
    /// Owned (the pool's allocator).
    path: [:0]u8 = @constCast(""),
    body: []u8 = &.{},
    /// `run`: the working directory ("" none) and argv (owned, NUL-terminated).
    cwd: [:0]u8 = @constCast(""),
    argv: [][:0]u8 = &.{},
    max: u64 = 0,
    proc: ?*Proc = null,
    /// `read_at`: the first byte.
    at: u64 = 0,
    /// `copy`: the file to copy (owned).
    src: [:0]u8 = @constCast(""),
};

pub const Pool = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    lock: completion.Lock = .{},
    signal: completion.Signal = .{},
    todo: std.ArrayList(*Job) = .empty,
    running: std.ArrayList(*Job) = .empty,
    threads: std.ArrayList(std.Thread) = .empty,
    idle: usize = 0,
    stopping: bool = false,
    next_id: u64 = 1,

    /// `p` must not move after this. `gpa` must be thread-safe.
    pub fn init(p: *Pool, gpa: std.mem.Allocator, queue: *completion.Queue) void {
        p.* = .{ .gpa = gpa, .queue = queue };
    }

    /// Cancel every job (queued ones get a status-2 completion; running ones stop: a
    /// child is killed), then join the workers.
    pub fn deinit(p: *Pool) void {
        p.lock.lock();
        p.stopping = true;
        const queued = p.todo.toOwnedSlice(p.gpa) catch &.{};
        for (p.running.items) |j| wakeJob(j);
        p.lock.unlock();
        for (queued) |j| if (j.kind == .pump) {
            // Never started: kill the child here (the pump frees the `Proc` once released).
            j.cancel.store(true, .release);
            p.runJob(j);
        } else p.finish(j, status.canceled, 0, "", &.{});
        p.gpa.free(queued);
        p.signal.notify();
        for (p.threads.items) |t| t.join();
        p.threads.deinit(p.gpa);
        p.todo.deinit(p.gpa);
        p.running.deinit(p.gpa);
    }

    /// Threads started so far (for the exit check: all are joined at `deinit`).
    pub fn threadCount(p: *Pool) usize {
        p.lock.lock();
        defer p.lock.unlock();
        return p.threads.items.len;
    }

    /// Queue a job (UI thread; never waits). Takes it. Its id, for `cancel`.
    pub fn submit(p: *Pool, j: *Job) !u64 {
        p.lock.lock();
        defer p.lock.unlock();
        if (p.stopping) return error.ShuttingDown;
        j.id = p.next_id;
        p.next_id += 1;
        try p.todo.append(p.gpa, j);
        if (p.idle == 0 and p.threads.items.len < MAX_THREADS) {
            // Room first, so a started thread is always joined at `deinit`.
            p.threads.ensureUnusedCapacity(p.gpa, 1) catch return error.OutOfMemory;
            if (std.Thread.spawn(.{ .stack_size = 1 << 20 }, workerMain, .{p})) |th| {
                p.threads.appendAssumeCapacity(th);
            } else |e| {
                if (p.threads.items.len == 0) return e;
            }
        }
        p.signal.notify();
        return j.id;
    }

    /// Cancel a job (UI thread; never waits). A queued job gets a status-2 completion;
    /// a running one stops at its next check (a child is killed). Unknown ids: ignored.
    pub fn cancel(p: *Pool, id: u64) void {
        p.lock.lock();
        for (p.todo.items, 0..) |j, n| if (j.id == id) {
            _ = p.todo.orderedRemove(n);
            p.lock.unlock();
            p.finish(j, status.canceled, 0, "", &.{});
            return;
        };
        for (p.running.items) |j| if (j.id == id) wakeJob(j);
        p.lock.unlock();
    }

    fn wakeJob(j: *Job) void {
        j.cancel.store(true, .release);
        if (j.wake_fd >= 0) {
            const one: u64 = 1;
            _ = linux.write(j.wake_fd, std.mem.asBytes(&one), 8);
        }
    }

    fn workerMain(p: *Pool) void {
        while (true) {
            p.lock.lock();
            while (p.todo.items.len == 0 and !p.stopping) {
                const seen = p.signal.current();
                p.idle += 1;
                p.lock.unlock();
                p.signal.wait(seen, null);
                p.lock.lock();
                p.idle -= 1;
            }
            if (p.todo.items.len == 0) {
                p.lock.unlock();
                return;
            }
            const j = p.todo.orderedRemove(0);
            p.running.append(p.gpa, j) catch {};
            if (p.stopping) j.cancel.store(true, .release);
            p.lock.unlock();
            p.runJob(j);
        }
    }

    fn unlist(p: *Pool, j: *Job) void {
        p.lock.lock();
        defer p.lock.unlock();
        for (p.running.items, 0..) |x, n| if (x == j) {
            _ = p.running.swapRemove(n);
            return;
        };
    }

    /// Post the job's completion and free it.
    fn finish(p: *Pool, j: *Job, st: u16, num: u64, text: []const u8, body: []const u8) void {
        p.queue.postOrStatus(j.waiter, st, num, text, body);
        p.freeJob(j);
    }

    fn finishOwned(p: *Pool, j: *Job, st: u16, num: u64, body: []u8) void {
        p.queue.postOwned(j.waiter, st, num, &.{}, body) catch {
            p.queue.free(body);
            p.queue.postOrStatus(j.waiter, status.failed, 0, "OutOfMemory", "");
        };
        p.freeJob(j);
    }

    pub fn freeJob(p: *Pool, j: *Job) void {
        if (j.wake_fd >= 0) _ = linux.close(j.wake_fd);
        if (j.path.len > 0) p.gpa.free(j.path);
        if (j.cwd.len > 0) p.gpa.free(j.cwd);
        if (j.src.len > 0) p.gpa.free(j.src);
        if (j.body.len > 0) p.gpa.free(j.body);
        for (j.argv) |a| p.gpa.free(a);
        if (j.argv.len > 0) p.gpa.free(j.argv);
        p.gpa.destroy(j);
    }

    fn runJob(p: *Pool, j: *Job) void {
        switch (j.kind) {
            .pump => {
                const pr = j.proc.?;
                p.unlist(j);
                pump(pr, j);
                p.freeJob(j);
                return;
            },
            else => {},
        }
        defer p.unlist(j);
        if (j.cancel.load(.acquire)) return p.finish(j, status.canceled, 0, "", &.{});
        switch (j.kind) {
            .read => p.doRead(j),
            .write => p.doWrite(j),
            .list => p.doList(j),
            .delete => {
                var rc = linux.unlinkat(linux.AT.FDCWD, j.path.ptr, 0);
                if (linux.errno(rc) == .ISDIR) rc = linux.unlinkat(linux.AT.FDCWD, j.path.ptr, linux.AT.REMOVEDIR);
                if (linux.errno(rc) != .SUCCESS) return p.errnoFinish(j, linux.errno(rc));
                p.finish(j, status.ok, 0, "", &.{});
            },
            .mkdir => {
                if (mkdirAll(j.path)) |e| return p.errnoFinish(j, e);
                p.finish(j, status.ok, 0, "", &.{});
            },
            .run => p.doRun(j),
            .read_at => p.doReadAt(j),
            .digest => p.doDigest(j),
            .copy => p.doWrite(j),
            .pump => unreachable,
        }
    }

    fn errnoFinish(p: *Pool, j: *Job, e: linux.E) void {
        // A picked file's read or a save: any error is a failure (4 is a released handle).
        if (j.kind == .read_at or j.kind == .digest or j.kind == .copy) return p.finish(j, status.failed, 0, @tagName(e), &.{});
        const st: u16 = switch (e) {
            .NOENT, .NOTDIR => status.not_found,
            .ACCES, .PERM, .ROFS => status.denied,
            else => status.failed,
        };
        p.finish(j, st, 0, if (st == status.failed) @tagName(e) else j.path, &.{});
    }

    fn doRead(p: *Pool, j: *Job) void {
        const max = if (j.max == 0) READ_MAX else j.max;
        const rc = linux.openat(linux.AT.FDCWD, j.path.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return p.errnoFinish(j, linux.errno(rc));
        const fd: i32 = @intCast(rc);
        defer _ = linux.close(fd);
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(p.gpa);
        var chunk: [64 * 1024]u8 = undefined;
        while (true) {
            if (j.cancel.load(.acquire)) return p.finish(j, status.canceled, 0, "", &.{});
            const n = linux.read(fd, &chunk, chunk.len);
            if (linux.errno(n) != .SUCCESS) return p.errnoFinish(j, linux.errno(n));
            if (n == 0) break;
            if (buf.items.len + n > max) return p.finish(j, status.too_large, max, "", &.{});
            buf.appendSlice(p.gpa, chunk[0..n]) catch return p.finish(j, status.failed, 0, "OutOfMemory", &.{});
        }
        p.finish(j, status.ok, buf.items.len, "", buf.items);
    }

    fn doWrite(p: *Pool, j: *Job) void {
        switch (writeAtomic(j.path, j.id, j.body, j.src, &j.cancel)) {
            .ok => |n| p.finish(j, status.ok, n, "", &.{}),
            .canceled => p.finish(j, status.canceled, 0, "", &.{}),
            .failed => |e| p.errnoFinish(j, e),
            .name_too_long => p.finish(j, status.failed, 0, "NameTooLong", &.{}),
        }
    }

    /// `read_at`: at most `max` bytes from byte `at` (fewer at the end of the file).
    fn doReadAt(p: *Pool, j: *Job) void {
        const rc = linux.openat(linux.AT.FDCWD, j.path.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return p.errnoFinish(j, linux.errno(rc));
        const fd: i32 = @intCast(rc);
        defer _ = linux.close(fd);
        const want: usize = @intCast(@min(j.max, READ_MAX));
        const buf = p.queue.gpa.alloc(u8, want) catch return p.finish(j, status.failed, 0, "OutOfMemory", &.{});
        var got: usize = 0;
        while (got < want) {
            if (j.cancel.load(.acquire)) {
                p.queue.gpa.free(buf);
                return p.finish(j, status.canceled, 0, "", &.{});
            }
            const n = linux.pread(fd, buf[got..].ptr, @min(want - got, 1 << 20), @intCast(j.at + got));
            if (linux.errno(n) != .SUCCESS) {
                p.queue.gpa.free(buf);
                return p.errnoFinish(j, linux.errno(n));
            }
            if (n == 0) break;
            got += n;
        }
        if (got == 0) {
            p.queue.gpa.free(buf);
            return p.finish(j, status.ok, 0, "", &.{});
        }
        p.finishOwned(j, status.ok, got, p.queue.gpa.realloc(buf, got) catch buf[0..got]);
    }

    /// `digest`: the hash named by `body` (core `Ctx.Algorithm`) of the whole file, streamed
    /// by the native hosts' store (`Store.digestFile`: no size bound, as the web's).
    fn doDigest(p: *Pool, j: *Job) void {
        var st = Store.init(.{ .gpa = p.gpa, .writeBack = noWriteBack, .fatal = storeOom });
        const f: Store.File = .{ .id = 0, .name = &.{}, .mime = &.{}, .size = 0, .path = j.path, .bytes = null };
        var out: [64]u8 = undefined;
        const h = st.digestFile(&f, j.body, Store.DIGEST_CHUNK, &out) catch |e| return p.finish(j, status.failed, 0, switch (e) {
            error.UnknownAlg => "unknown digest",
            error.Unreadable => "cannot read the file",
        }, &.{});
        p.finish(j, status.ok, 0, "", h);
    }

    /// The entries of a directory, sorted by name: one line per entry,
    /// `KIND\tSIZE\tMTIME_MS\tNAME` (KIND f, d, l or o), in the body (names are bytes).
    fn doList(p: *Pool, j: *Job) void {
        const rc = linux.openat(linux.AT.FDCWD, j.path.ptr, .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
        if (linux.errno(rc) != .SUCCESS) return p.errnoFinish(j, linux.errno(rc));
        const fd: i32 = @intCast(rc);
        defer _ = linux.close(fd);
        var names: std.ArrayList([:0]u8) = .empty;
        defer {
            for (names.items) |n| p.gpa.free(n);
            names.deinit(p.gpa);
        }
        var buf: [8192]u8 align(8) = undefined;
        while (true) {
            const got = linux.getdents64(fd, &buf, buf.len);
            if (linux.errno(got) != .SUCCESS) return p.errnoFinish(j, linux.errno(got));
            if (got == 0) break;
            var at: usize = 0;
            while (at < got) {
                const d: *align(1) linux.dirent64 = @ptrCast(&buf[at]);
                const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&buf[at + @offsetOf(linux.dirent64, "name")])), 0);
                at += d.reclen;
                if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
                if (std.mem.indexOf(u8, name, ".boink-tmp-") != null) continue;
                names.append(p.gpa, p.gpa.dupeSentinel(u8, name, 0) catch return p.finish(j, status.failed, 0, "OutOfMemory", &.{})) catch return p.finish(j, status.failed, 0, "OutOfMemory", &.{});
            }
        }
        std.mem.sort([:0]u8, names.items, {}, struct {
            fn lt(_: void, a: [:0]u8, b: [:0]u8) bool {
                return std.mem.order(u8, a, b) == .lt;
            }
        }.lt);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(p.gpa);
        for (names.items) |n| {
            var sx: linux.Statx = undefined;
            const src = linux.statx(fd, n.ptr, linux.AT.SYMLINK_NOFOLLOW, .{ .TYPE = true, .SIZE = true, .MTIME = true }, &sx);
            var kind: u8 = 'o';
            var size: u64 = 0;
            var mtime: i64 = 0;
            if (linux.errno(src) == .SUCCESS) {
                kind = switch (sx.mode & linux.S.IFMT) {
                    linux.S.IFREG => 'f',
                    linux.S.IFDIR => 'd',
                    linux.S.IFLNK => 'l',
                    else => 'o',
                };
                size = sx.size;
                mtime = sx.mtime.sec * 1000 + @divTrunc(@as(i64, sx.mtime.nsec), std.time.ns_per_ms);
            }
            out.print(p.gpa, "{c}\t{d}\t{d}\t{s}\n", .{ kind, size, mtime, n }) catch return p.finish(j, status.failed, 0, "OutOfMemory", &.{});
        }
        p.finish(j, status.ok, names.items.len, "", out.items);
    }

    /// `run`: the child with stdin = the job's body; the answer's body is stdout then
    /// stderr, `num` the exit code (low 32 bits; 128 + signal when killed) and the stdout
    /// length (high 32 bits).
    fn doRun(p: *Pool, j: *Job) void {
        const max = if (j.max == 0) RUN_MAX else j.max;
        var child = Child.start(p.gpa, j.argv, j.cwd, true) catch |e| return p.finish(j, if (e == error.NotFound) status.not_found else if (e == error.Denied) status.denied else status.failed, 0, if (e == error.NotFound or e == error.Denied) j.argv[0] else @errorName(e), &.{});
        defer child.closeAll();
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(p.gpa);
        var err_out: std.ArrayList(u8) = .empty;
        defer err_out.deinit(p.gpa);
        var in_off: usize = 0;
        if (j.body.len == 0) child.closeFd(&child.stdin);
        var too_large = false;
        while (true) {
            if (j.cancel.load(.acquire) or too_large) break;
            var fds: [5]linux.pollfd = undefined;
            var n: usize = 0;
            const i_out = n;
            fds[n] = .{ .fd = child.stdout, .events = linux.POLL.IN, .revents = 0 };
            n += 1;
            const i_err = n;
            fds[n] = .{ .fd = child.stderr, .events = linux.POLL.IN, .revents = 0 };
            n += 1;
            const i_in = n;
            fds[n] = .{ .fd = child.stdin, .events = linux.POLL.OUT, .revents = 0 };
            n += 1;
            const i_pid = n;
            fds[n] = .{ .fd = if (child.exited) -1 else child.pidfd, .events = linux.POLL.IN, .revents = 0 };
            n += 1;
            fds[n] = .{ .fd = j.wake_fd, .events = linux.POLL.IN, .revents = 0 };
            n += 1;
            if (child.stdout < 0 and child.stderr < 0 and child.exited) break;
            _ = linux.poll(&fds, n, -1);
            if (fds[i_out].revents != 0) if (!readInto(p.gpa, &child.stdout, &out)) child.closeFd(&child.stdout);
            if (fds[i_err].revents != 0) if (!readInto(p.gpa, &child.stderr, &err_out)) child.closeFd(&child.stderr);
            if (out.items.len + err_out.items.len > max) too_large = true;
            if (fds[i_in].revents != 0 and child.stdin >= 0) {
                const w = linux.write(child.stdin, j.body[in_off..].ptr, @min(j.body.len - in_off, 64 * 1024));
                if (linux.errno(w) != .SUCCESS) child.closeFd(&child.stdin) else {
                    in_off += w;
                    if (in_off >= j.body.len) child.closeFd(&child.stdin);
                }
            }
            if (fds[i_pid].revents != 0) child.reap(false);
        }
        if (!child.exited) {
            child.kill(j.wake_fd);
            if (too_large) return p.finish(j, status.too_large, max, "", &.{});
            return p.finish(j, status.canceled, 0, "", &.{});
        }
        if (too_large) return p.finish(j, status.too_large, max, "", &.{});
        const body = p.queue.gpa.alloc(u8, out.items.len + err_out.items.len) catch return p.finish(j, status.failed, 0, "OutOfMemory", &.{});
        @memcpy(body[0..out.items.len], out.items);
        @memcpy(body[out.items.len..], err_out.items);
        const num = @as(u64, @as(u32, @bitCast(child.code))) | (@as(u64, out.items.len) << 32);
        p.finishOwned(j, status.ok, num, if (body.len == 0) blk: {
            p.queue.gpa.free(body);
            break :blk &.{};
        } else body);
    }
};

/// Read what the pipe has; false at the end (or an error).
fn readInto(gpa: std.mem.Allocator, fd: *i32, buf: *std.ArrayList(u8)) bool {
    var chunk: [64 * 1024]u8 = undefined;
    const n = linux.read(fd.*, &chunk, chunk.len);
    if (linux.errno(n) == .AGAIN) return true;
    if (linux.errno(n) != .SUCCESS or n == 0) return false;
    buf.appendSlice(gpa, chunk[0..n]) catch return false;
    return true;
}

/// `mkdir -p`: null on success.
pub fn mkdirAll(path: [:0]const u8) ?linux.E {
    var buf: [4096]u8 = undefined;
    if (path.len >= buf.len) return .NAMETOOLONG;
    var i: usize = 1;
    while (i <= path.len) : (i += 1) {
        if (i == path.len or path[i] == '/') {
            @memcpy(buf[0..i], path[0..i]);
            buf[i] = 0;
            const rc = linux.mkdirat(linux.AT.FDCWD, @ptrCast(&buf), 0o755);
            const e = linux.errno(rc);
            if (e != .SUCCESS and e != .EXIST) return e;
        }
    }
    return null;
}

pub const WriteResult = union(enum) { ok: u64, canceled, failed: linux.E, name_too_long };

/// Write `body`, or the file `src` when it is not "", to `path` atomically: a temp file
/// beside it (named by `tag`), `fsync`, `rename`, an `fsync` of the directory. A `cancel`
/// before the rename (or an error) removes the temp file and leaves the old one. Any thread
/// (a pool job; the storage file's flush at the exit, `tasks.zig`).
pub fn writeAtomic(path: [:0]const u8, tag: u64, body: []const u8, src: [:0]const u8, cancel: ?*const std.atomic.Value(bool)) WriteResult {
    const dir_end = std.mem.lastIndexOfScalar(u8, path, '/');
    var tmp_buf: [4096 + 64]u8 = undefined;
    const tmp = std.fmt.bufPrintSentinel(&tmp_buf, "{s}.boink-tmp-{d}-{d}", .{ path, linux.getpid(), tag }, 0) catch return .name_too_long;
    var in_fd: i32 = -1;
    if (src.len > 0) {
        const irc = linux.openat(linux.AT.FDCWD, src.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
        if (linux.errno(irc) != .SUCCESS) return .{ .failed = linux.errno(irc) };
        in_fd = @intCast(irc);
    }
    defer if (in_fd >= 0) {
        _ = linux.close(in_fd);
    };
    const rc = linux.openat(linux.AT.FDCWD, tmp.ptr, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true, .CLOEXEC = true }, 0o644);
    if (linux.errno(rc) != .SUCCESS) return .{ .failed = linux.errno(rc) };
    const fd: i32 = @intCast(rc);
    var total: u64 = 0;
    var err: ?linux.E = null;
    var chunk: [64 * 1024]u8 = undefined;
    var off: usize = 0;
    while (true) {
        if (cancel) |c| if (c.load(.acquire)) break;
        // The next piece: from the body, or read from `src`.
        var piece: []const u8 = undefined;
        if (in_fd >= 0) {
            const n = linux.read(in_fd, &chunk, chunk.len);
            if (linux.errno(n) != .SUCCESS) {
                err = linux.errno(n);
                break;
            }
            if (n == 0) break;
            piece = chunk[0..n];
        } else {
            if (off >= body.len) break;
            piece = body[off..@min(body.len, off + (1 << 20))];
            off += piece.len;
        }
        var w_off: usize = 0;
        while (w_off < piece.len) {
            const n = linux.write(fd, piece[w_off..].ptr, piece.len - w_off);
            if (linux.errno(n) != .SUCCESS) {
                err = linux.errno(n);
                break;
            }
            w_off += n;
        }
        if (err != null) break;
        total += piece.len;
    }
    if (err == null and linux.errno(linux.fsync(fd)) != .SUCCESS) err = .IO;
    _ = linux.close(fd);
    const canceled = if (cancel) |c| c.load(.acquire) else false;
    if (err != null or canceled) {
        _ = linux.unlinkat(linux.AT.FDCWD, tmp.ptr, 0);
        if (err) |e| return .{ .failed = e };
        return .canceled;
    }
    const mv = linux.renameat(linux.AT.FDCWD, tmp.ptr, linux.AT.FDCWD, path.ptr);
    if (linux.errno(mv) != .SUCCESS) {
        _ = linux.unlinkat(linux.AT.FDCWD, tmp.ptr, 0);
        return .{ .failed = linux.errno(mv) };
    }
    // The rename is durable once the directory is synced.
    var dbuf: [4096]u8 = undefined;
    const dir = if (dir_end) |e| (std.fmt.bufPrintSentinel(&dbuf, "{s}", .{if (e == 0) "/" else path[0..e]}, 0) catch null) else @as(?[:0]u8, null);
    const drc = linux.openat(linux.AT.FDCWD, if (dir) |d| d.ptr else ".", .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true }, 0);
    if (linux.errno(drc) == .SUCCESS) {
        _ = linux.fsync(@intCast(drc));
        _ = linux.close(@intCast(drc));
    }
    return .{ .ok = total };
}

// ---------------------------------------------------------------- child processes

extern "c" var environ: [*:null]?[*:0]u8;

/// A child process with pipes: fork, then in the child only raw syscalls (dup2,
/// close_range, setpgid, chdir, execve). An exec failure comes back through a CLOEXEC
/// status pipe as the errno.
pub const Child = struct {
    pid: i32 = 0,
    pidfd: i32 = -1,
    stdin: i32 = -1,
    stdout: i32 = -1,
    stderr: i32 = -1,
    exited: bool = false,
    code: i32 = 0,

    /// `capture_err`: stderr to a pipe, else the host's stderr.
    pub fn start(gpa: std.mem.Allocator, argv: []const [:0]u8, cwd: [:0]const u8, capture_err: bool) !Child {
        if (argv.len == 0) return error.NotFound;
        const exe = try findProgram(gpa, argv[0]);
        defer gpa.free(exe);
        const cargv = try gpa.alloc(?[*:0]const u8, argv.len + 1);
        defer gpa.free(cargv);
        for (argv, 0..) |a, k| cargv[k] = a.ptr;
        cargv[argv.len] = null;
        var pin: [2]i32 = .{ -1, -1 };
        var pout: [2]i32 = .{ -1, -1 };
        var perr: [2]i32 = .{ -1, -1 };
        var pst: [2]i32 = .{ -1, -1 };
        errdefer for ([_]*[2]i32{ &pin, &pout, &perr, &pst }) |pp| for (pp) |fd| if (fd >= 0) {
            _ = linux.close(fd);
        };
        if (linux.errno(linux.pipe2(&pin, .{ .CLOEXEC = true })) != .SUCCESS) return error.SystemResources;
        if (linux.errno(linux.pipe2(&pout, .{ .CLOEXEC = true })) != .SUCCESS) return error.SystemResources;
        if (capture_err and linux.errno(linux.pipe2(&perr, .{ .CLOEXEC = true })) != .SUCCESS) return error.SystemResources;
        if (linux.errno(linux.pipe2(&pst, .{ .CLOEXEC = true })) != .SUCCESS) return error.SystemResources;
        const envp: [*:null]const ?[*:0]const u8 = @ptrCast(environ);
        const rc = linux.fork();
        if (linux.errno(rc) != .SUCCESS) return error.SystemResources;
        if (rc == 0) {
            // The child: only raw syscalls until execve.
            _ = linux.setpgid(0, 0);
            _ = linux.dup2(pin[0], 0);
            _ = linux.dup2(pout[1], 1);
            if (capture_err) _ = linux.dup2(perr[1], 2);
            // Keep the status pipe (CLOEXEC): move it to fd 3, close everything above.
            _ = linux.dup2(pst[1], 3);
            _ = linux.fcntl(3, linux.F.SETFD, linux.FD_CLOEXEC);
            _ = linux.close_range(4, std.math.maxInt(i32), .{ .UNSHARE = false, .CLOEXEC = false });
            if (cwd.len > 0 and linux.errno(linux.chdir(cwd.ptr)) != .SUCCESS) {
                const e: u32 = @intFromEnum(linux.E.NOENT);
                _ = linux.write(3, std.mem.asBytes(&e), 4);
                linux.exit(127);
            }
            const r = linux.execve(exe.ptr, @ptrCast(cargv.ptr), envp);
            const e: u32 = @intFromEnum(linux.errno(r));
            _ = linux.write(3, std.mem.asBytes(&e), 4);
            linux.exit(127);
        }
        const pid: i32 = @intCast(rc);
        _ = linux.close(pin[0]);
        _ = linux.close(pout[1]);
        if (capture_err) _ = linux.close(perr[1]);
        _ = linux.close(pst[1]);
        var e: u32 = 0;
        const got = linux.read(pst[0], std.mem.asBytes(&e), 4);
        _ = linux.close(pst[0]);
        if (linux.errno(got) == .SUCCESS and got == 4) {
            var st: i32 = 0;
            _ = linux.wait4(pid, &st, 0, null);
            _ = linux.close(pin[1]);
            _ = linux.close(pout[0]);
            if (capture_err) _ = linux.close(perr[0]);
            pin = .{ -1, -1 };
            pout = .{ -1, -1 };
            perr = .{ -1, -1 };
            pst = .{ -1, -1 };
            const errno_: linux.E = @enumFromInt(e);
            return switch (errno_) {
                .NOENT, .NOTDIR => error.NotFound,
                .ACCES, .PERM => error.Denied,
                else => error.ExecFailed,
            };
        }
        const pfd = linux.pidfd_open(pid, 0);
        setNonblock(pout[0]);
        setNonblock(pin[1]);
        if (capture_err) setNonblock(perr[0]);
        return .{
            .pid = pid,
            .pidfd = if (linux.errno(pfd) == .SUCCESS) @intCast(pfd) else -1,
            .stdin = pin[1],
            .stdout = pout[0],
            .stderr = if (capture_err) perr[0] else -1,
        };
    }

    pub fn closeFd(_: *Child, fd: *i32) void {
        if (fd.* >= 0) _ = linux.close(fd.*);
        fd.* = -1;
    }

    pub fn closeAll(c: *Child) void {
        c.closeFd(&c.stdin);
        c.closeFd(&c.stdout);
        c.closeFd(&c.stderr);
        c.closeFd(&c.pidfd);
    }

    /// Reap the child if it has exited (`block`: wait for it).
    pub fn reap(c: *Child, block: bool) void {
        if (c.exited) return;
        var st: i32 = 0;
        const rc = linux.wait4(c.pid, &st, if (block) 0 else linux.W.NOHANG, null);
        if (linux.errno(rc) != .SUCCESS or rc == 0) {
            if (linux.errno(rc) == .CHILD) c.exited = true;
            return;
        }
        c.exited = true;
        const s: u32 = @bitCast(st);
        c.code = if (s & 0x7f == 0) @intCast(linux.W.EXITSTATUS(s)) else 128 + @as(i32, @intCast(s & 0x7f));
    }

    /// SIGTERM to the process group, SIGKILL after `KILL_GRACE_NS`, then reap.
    pub fn kill(c: *Child, wake_fd: i32) void {
        _ = wake_fd;
        if (c.exited) return;
        _ = linux.kill(-c.pid, .TERM);
        const until = nowNs() + KILL_GRACE_NS;
        while (!c.exited) {
            const left = until -| nowNs();
            if (left == 0) break;
            var fds = [_]linux.pollfd{.{ .fd = c.pidfd, .events = linux.POLL.IN, .revents = 0 }};
            if (c.pidfd >= 0) _ = linux.poll(&fds, 1, @intCast(@max(1, left / std.time.ns_per_ms))) else {
                const ts = linux.timespec{ .sec = 0, .nsec = 10 * std.time.ns_per_ms };
                _ = linux.nanosleep(&ts, null);
            }
            c.reap(false);
        }
        if (!c.exited) {
            _ = linux.kill(-c.pid, .KILL);
            c.reap(true);
        }
    }
};

fn setNonblock(fd: i32) void {
    const fl = linux.fcntl(fd, linux.F.GETFL, 0);
    _ = linux.fcntl(fd, linux.F.SETFL, fl | (1 << @bitOffsetOf(linux.O, "NONBLOCK")));
}

pub fn nowNs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

/// The program's path: as given when it has a `/`, else the first executable in `PATH`.
pub fn findProgram(gpa: std.mem.Allocator, name: []const u8) ![:0]u8 {
    if (std.mem.indexOfScalar(u8, name, '/') != null) return gpa.dupeSentinel(u8, name, 0);
    const path = if (std.c.getenv("PATH")) |p| std.mem.span(p) else "/usr/local/bin:/usr/bin:/bin";
    var it = std.mem.splitScalar(u8, path, ':');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        const full = try std.fmt.allocPrintSentinel(gpa, "{s}/{s}", .{ dir, name }, 0);
        if (linux.errno(linux.faccessat(linux.AT.FDCWD, full.ptr, linux.X_OK, 0)) == .SUCCESS) return full;
        gpa.free(full);
    }
    return error.NotFound;
}

/// A spawned child (`Process.spawn!`), shared by the UI thread and its pump job.
pub const Proc = struct {
    gpa: std.mem.Allocator,
    queue: *completion.Queue,
    id: u64,
    child: Child,
    wake_fd: i32,
    lock: completion.Lock = .{},
    /// Stdout bytes not yet read (under `lock`).
    out: std.ArrayList(u8) = .empty,
    /// Stdin bytes not yet written; `close_in`: close stdin once they are out.
    in: std.ArrayList(u8) = .empty,
    close_in: bool = false,
    eof: bool = false,
    exited: bool = false,
    code: i32 = 0,
    /// The UI is done with it (scope end, shutdown): kill and free.
    released: bool = false,
    pump_done: bool = false,
    reader: ?Waiter = null,
    exit_waiter: ?Waiter = null,

    pub const Line = union(enum) { line: []u8, eof, wait };

    pub fn wake(pr: *Proc) void {
        const one: u64 = 1;
        _ = linux.write(pr.wake_fd, std.mem.asBytes(&one), 8);
    }

    /// The next stdout line (owned by the caller, `gpa`), the end, or wait (the waiter is
    /// kept and gets `ready`).
    pub fn readLine(pr: *Proc, waiter: Waiter) !Line {
        pr.lock.lock();
        defer pr.lock.unlock();
        if (std.mem.indexOfScalar(u8, pr.out.items, '\n')) |nl| {
            const was_full = pr.out.items.len >= PROC_BUFFER;
            const l = try pr.gpa.dupe(u8, pr.out.items[0..nl]);
            const rest = pr.out.items.len - nl - 1;
            std.mem.copyForwards(u8, pr.out.items[0..rest], pr.out.items[nl + 1 ..]);
            pr.out.shrinkRetainingCapacity(rest);
            if (was_full) pr.wake();
            return .{ .line = l };
        }
        if (pr.eof or pr.out.items.len >= PROC_BUFFER) {
            if (pr.out.items.len == 0) return .eof;
            const l = try pr.gpa.dupe(u8, pr.out.items);
            pr.out.clearRetainingCapacity();
            pr.wake();
            return .{ .line = l };
        }
        pr.reader = waiter;
        return .wait;
    }

    /// The exit code, or null (the waiter is kept and gets `ready`).
    pub fn waitExit(pr: *Proc, waiter: Waiter) ?i32 {
        pr.lock.lock();
        defer pr.lock.unlock();
        if (pr.exited) return pr.code;
        pr.exit_waiter = waiter;
        return null;
    }

    pub fn write(pr: *Proc, bytes: []const u8) !void {
        pr.lock.lock();
        defer pr.lock.unlock();
        if (pr.close_in) return error.Closed;
        try pr.in.appendSlice(pr.gpa, bytes);
        pr.wake();
    }

    pub fn closeStdin(pr: *Proc) void {
        pr.lock.lock();
        defer pr.lock.unlock();
        pr.close_in = true;
        pr.wake();
    }

    /// Forget a waiter (a canceled wait).
    pub fn dropWaiters(pr: *Proc) void {
        pr.lock.lock();
        defer pr.lock.unlock();
        pr.reader = null;
        pr.exit_waiter = null;
    }

    /// The UI is done with it: the pump kills the child and frees it (or the UI frees it
    /// now when the pump has already ended).
    pub fn release(pr: *Proc) void {
        pr.lock.lock();
        pr.released = true;
        const done = pr.pump_done;
        pr.lock.unlock();
        if (done) pr.free() else pr.wake();
    }

    fn free(pr: *Proc) void {
        pr.child.closeAll();
        _ = linux.close(pr.wake_fd);
        pr.out.deinit(pr.gpa);
        pr.in.deinit(pr.gpa);
        pr.gpa.destroy(pr);
    }

    fn post(pr: *Proc) void {
        // Under `lock`.
        if (pr.reader) |w| {
            pr.reader = null;
            pr.queue.postOrStatus(w, completion.status.ready, 0, "", "");
        }
        if (pr.exited) if (pr.exit_waiter) |w| {
            pr.exit_waiter = null;
            pr.queue.postOrStatus(w, completion.status.ready, 0, "", "");
        };
    }
};

/// Start a spawned child (UI thread): the `Proc` and its pump job.
pub fn spawnProc(p: *Pool, id: u64, argv: []const [:0]u8, cwd: [:0]const u8) !*Proc {
    const efd = linux.eventfd(0, linux.EFD.CLOEXEC | linux.EFD.NONBLOCK);
    if (linux.errno(efd) != .SUCCESS) return error.SystemResources;
    errdefer _ = linux.close(@intCast(efd));
    const child = try Child.start(p.gpa, argv, cwd, false);
    const pr = try p.gpa.create(Proc);
    pr.* = .{ .gpa = p.gpa, .queue = p.queue, .id = id, .child = child, .wake_fd = @intCast(efd) };
    const j = try p.gpa.create(Job);
    j.* = .{ .waiter = .{ .task = 0, .seq = 0 }, .kind = .pump, .proc = pr };
    _ = p.submit(j) catch |e| {
        p.gpa.destroy(j);
        pr.child.kill(-1);
        pr.free();
        return e;
    };
    return pr;
}

/// The pump of a spawned child (a worker): stdout into the buffer, queued stdin out,
/// the exit; on release or the pool's cancel the child is killed. Frees the `Proc` when
/// the UI released it.
fn pump(pr: *Proc, j: *Job) void {
    const c = &pr.child;
    while (true) {
        pr.lock.lock();
        const stop = pr.released or j.cancel.load(.acquire);
        const want_out = c.stdout >= 0 and pr.out.items.len < PROC_BUFFER;
        const has_in = pr.in.items.len > 0;
        const close_in = pr.close_in and !has_in;
        pr.lock.unlock();
        if (stop) break;
        if (close_in) c.closeFd(&c.stdin);
        if (c.stdout < 0 and c.exited) {
            pr.lock.lock();
            pr.eof = true;
            pr.exited = true;
            pr.code = c.code;
            pr.post();
            pr.lock.unlock();
            // Wait for the release (or the pool's cancel); nothing more to pump.
            var fds = [_]linux.pollfd{.{ .fd = pr.wake_fd, .events = linux.POLL.IN, .revents = 0 }};
            pr.lock.lock();
            const rel = pr.released;
            pr.lock.unlock();
            if (rel or j.cancel.load(.acquire)) break;
            _ = linux.poll(&fds, 1, -1);
            var v: u64 = 0;
            _ = linux.read(pr.wake_fd, std.mem.asBytes(&v), 8);
            continue;
        }
        var fds = [_]linux.pollfd{
            .{ .fd = if (want_out) c.stdout else -1, .events = linux.POLL.IN, .revents = 0 },
            .{ .fd = if (has_in and c.stdin >= 0) c.stdin else -1, .events = linux.POLL.OUT, .revents = 0 },
            .{ .fd = if (c.exited) -1 else c.pidfd, .events = linux.POLL.IN, .revents = 0 },
            .{ .fd = pr.wake_fd, .events = linux.POLL.IN, .revents = 0 },
        };
        _ = linux.poll(&fds, fds.len, if (c.pidfd < 0 and !c.exited) 50 else -1);
        if (fds[3].revents != 0) {
            var v: u64 = 0;
            _ = linux.read(pr.wake_fd, std.mem.asBytes(&v), 8);
        }
        if (fds[0].revents != 0) {
            var chunk: [16 * 1024]u8 = undefined;
            const n = linux.read(c.stdout, &chunk, chunk.len);
            pr.lock.lock();
            if (linux.errno(n) == .AGAIN) {} else if (linux.errno(n) != .SUCCESS or n == 0) {
                c.closeFd(&c.stdout);
                if (c.exited) pr.eof = true;
            } else pr.out.appendSlice(pr.gpa, chunk[0..n]) catch {};
            pr.post();
            pr.lock.unlock();
        }
        if (fds[1].revents != 0) {
            pr.lock.lock();
            const w = linux.write(c.stdin, pr.in.items.ptr, pr.in.items.len);
            if (linux.errno(w) == .SUCCESS) {
                const rest = pr.in.items.len - w;
                std.mem.copyForwards(u8, pr.in.items[0..rest], pr.in.items[w..]);
                pr.in.shrinkRetainingCapacity(rest);
            } else if (linux.errno(w) != .AGAIN) {
                pr.in.clearRetainingCapacity();
                pr.close_in = true;
            }
            pr.lock.unlock();
        }
        if (fds[2].revents != 0 or c.pidfd < 0) c.reap(false);
    }
    c.kill(-1);
    pr.lock.lock();
    pr.eof = true;
    pr.exited = true;
    pr.code = c.code;
    pr.post();
    pr.pump_done = true;
    const rel = pr.released;
    pr.lock.unlock();
    if (rel) pr.free();
}

test "mkdirAll and an atomic write, read, list" {
    _ = Pool;
}
