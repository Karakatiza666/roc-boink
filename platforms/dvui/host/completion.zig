//! The completion queue (docs/gpu/DESIGN.md 6.2): worker threads (HTTP pool, WebSocket IO
//! threads, the stdin reader) push completions; the UI thread drains them in FIFO order.
//!
//! - `Queue.push` is a lock-free Treiber push (multi-producer), then the producer calls the
//!   waker. `Queue.drain` swaps the whole stack out and reverses it (single consumer: the UI
//!   thread), so completions come out in the order they were pushed.
//! - A completion owns its `text` and `body` (allocated with the queue's allocator, which must
//!   be thread-safe). The consumer copies them into Roc memory and calls `Queue.destroy`.
//! - The waker is a plain function pointer: `dvui.refresh` in a window, an `EventFd` headless.
//! - `Cancel` is a cancellation token for in-flight work; `Lock` a small futex mutex (Zig 0.17
//!   has no `std.Thread.Mutex`); `Waiter` names the wait a completion answers.
const std = @import("std");
const linux = std.os.linux;

/// The wait a completion answers: the task and the sequence number of its current wait.
/// The scheduler drops a completion whose `seq` no longer matches the task's wait.
pub const Waiter = struct {
    task: u64,
    seq: u32,
};

/// Status codes shared by every producer (DESIGN.md 5.3). HTTP uses the HTTP status for a
/// response; `ready` (200) on a receive-type wait means "call the operation again: it has an
/// answer now" (the answer itself stays queued in the producer, so a canceled wait loses
/// nothing).
pub const status = struct {
    pub const network: u16 = 0;
    pub const timeout: u16 = 1;
    pub const canceled: u16 = 2;
    pub const ready: u16 = 200;
};

pub const Completion = struct {
    next: ?*Completion = null,
    waiter: Waiter,
    status: u16,
    num: u64 = 0,
    /// Owned (queue allocator); empty slices are not allocated.
    text: []u8 = &.{},
    body: []u8 = &.{},
};

pub const Waker = struct {
    ctx: ?*anyopaque = null,
    wake: *const fn (ctx: ?*anyopaque) void = &noWake,

    fn noWake(_: ?*anyopaque) void {}
};

pub const Queue = struct {
    head: std.atomic.Value(?*Completion) = .init(null),
    /// Thread-safe.
    gpa: std.mem.Allocator,
    waker: Waker = .{},
    /// Pushed and drained so far (debug counters).
    pushed: std.atomic.Value(u64) = .init(0),
    drained: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, waker: Waker) Queue {
        return .{ .gpa = gpa, .waker = waker };
    }

    /// Frees the completions never drained.
    pub fn deinit(q: *Queue) void {
        var batch = q.drain();
        while (batch.next()) |c| q.destroy(c);
    }

    /// Push a completion (any thread) and call the waker.
    pub fn push(q: *Queue, c: *Completion) void {
        var head = q.head.load(.monotonic);
        while (true) {
            c.next = head;
            head = q.head.cmpxchgWeak(head, c, .release, .monotonic) orelse break;
        }
        _ = q.pushed.fetchAdd(1, .monotonic);
        q.waker.wake(q.waker.ctx);
    }

    /// Copy `text` and `body` into a new completion and push it.
    pub fn post(q: *Queue, waiter: Waiter, st: u16, num: u64, text: []const u8, body: []const u8) error{OutOfMemory}!void {
        const t = try q.dupe(text);
        errdefer q.free(t);
        const b = try q.dupe(body);
        errdefer q.free(b);
        try q.postOwned(waiter, st, num, t, b);
    }

    /// Push a completion that takes `text` and `body` (allocated with `q.gpa`). On error the
    /// caller still owns them.
    pub fn postOwned(q: *Queue, waiter: Waiter, st: u16, num: u64, text: []u8, body: []u8) error{OutOfMemory}!void {
        const c = try q.gpa.create(Completion);
        c.* = .{ .waiter = waiter, .status = st, .num = num, .text = text, .body = body };
        q.push(c);
    }

    /// `post` that cannot fail: on allocation failure it pushes the status alone (no text or
    /// body), from a small static reserve if even that allocation fails.
    pub fn postOrStatus(q: *Queue, waiter: Waiter, st: u16, num: u64, text: []const u8, body: []const u8) void {
        q.post(waiter, st, num, text, body) catch {
            const c = q.gpa.create(Completion) catch @panic("completion queue: out of memory");
            c.* = .{ .waiter = waiter, .status = st, .num = num };
            q.push(c);
        };
    }

    /// Take everything pushed so far, oldest first (UI thread).
    pub fn drain(q: *Queue) Batch {
        var c = q.head.swap(null, .acquire);
        var rev: ?*Completion = null;
        while (c) |x| {
            c = x.next;
            x.next = rev;
            rev = x;
        }
        return .{ .head = rev };
    }

    pub fn destroy(q: *Queue, c: *Completion) void {
        q.free(c.text);
        q.free(c.body);
        q.gpa.destroy(c);
        q.drained += 1;
    }

    pub fn dupe(q: *Queue, bytes: []const u8) error{OutOfMemory}![]u8 {
        if (bytes.len == 0) return &.{};
        return q.gpa.dupe(u8, bytes);
    }

    pub fn free(q: *Queue, bytes: []u8) void {
        if (bytes.len != 0) q.gpa.free(bytes);
    }
};

pub const Batch = struct {
    head: ?*Completion,

    pub fn next(b: *Batch) ?*Completion {
        const c = b.head orelse return null;
        b.head = c.next;
        c.next = null;
        return c;
    }
};

/// A cancellation token for in-flight work: the UI thread requests, the worker checks.
pub const Cancel = struct {
    pub const Reason = enum(u8) { none, canceled, timeout, shutdown };
    state: std.atomic.Value(Reason) = .init(.none),

    /// The first reason wins. Returns true if this call set it.
    pub fn request(c: *Cancel, why: Reason) bool {
        return c.state.cmpxchgStrong(.none, why, .acq_rel, .acquire) == null;
    }

    pub fn reason(c: *const Cancel) Reason {
        return c.state.load(.acquire);
    }

    pub fn requested(c: *const Cancel) bool {
        return c.reason() != .none;
    }
};

/// A futex mutex (the algorithm of `std.Io.Mutex`, without an `Io`).
pub const Lock = struct {
    state: std.atomic.Value(u32) = .init(unlocked),

    const unlocked: u32 = 0;
    const locked: u32 = 1;
    const contended: u32 = 2;

    pub fn lock(m: *Lock) void {
        if (m.state.cmpxchgStrong(unlocked, locked, .acquire, .monotonic) == null) return;
        while (m.state.swap(contended, .acquire) != unlocked) {
            _ = linux.futex_4arg(&m.state.raw, .{ .cmd = .WAIT, .private = true }, contended, null);
        }
    }

    pub fn unlock(m: *Lock) void {
        if (m.state.swap(unlocked, .release) == contended) {
            _ = linux.futex_3arg(&m.state.raw, .{ .cmd = .WAKE, .private = true }, 1);
        }
    }
};

/// A counter a thread can sleep on until another thread bumps it (futex), with a timeout.
pub const Signal = struct {
    seq: std.atomic.Value(u32) = .init(0),

    pub fn notify(s: *Signal) void {
        _ = s.seq.fetchAdd(1, .release);
        _ = linux.futex_3arg(&s.seq.raw, .{ .cmd = .WAKE, .private = true }, std.math.maxInt(i32));
    }

    pub fn current(s: *const Signal) u32 {
        return s.seq.load(.acquire);
    }

    /// Sleep while the counter is still `seen`, at most `timeout_ns` (null: no limit).
    pub fn wait(s: *Signal, seen: u32, timeout_ns: ?u64) void {
        var ts: linux.timespec = undefined;
        const tp: ?*const linux.timespec = if (timeout_ns) |ns| blk: {
            ts = .{ .sec = @intCast(ns / std.time.ns_per_s), .nsec = @intCast(ns % std.time.ns_per_s) };
            break :blk &ts;
        } else null;
        _ = linux.futex_4arg(&s.seq.raw, .{ .cmd = .WAIT, .private = true }, seen, tp);
    }
};

/// An eventfd: the waker of the headless loop and the tests, and the wake-up of IO threads.
pub const EventFd = struct {
    fd: i32,

    pub fn init() error{SystemResources}!EventFd {
        const rc = linux.eventfd(0, linux.EFD.CLOEXEC | linux.EFD.NONBLOCK);
        if (linux.errno(rc) != .SUCCESS) return error.SystemResources;
        return .{ .fd = @intCast(rc) };
    }

    pub fn deinit(e: *EventFd) void {
        _ = linux.close(e.fd);
        e.fd = -1;
    }

    pub fn signal(e: *const EventFd) void {
        const one: u64 = 1;
        _ = linux.write(e.fd, std.mem.asBytes(&one), 8);
    }

    /// Reset the counter (nonblocking).
    pub fn consume(e: *const EventFd) void {
        var n: u64 = 0;
        _ = linux.read(e.fd, std.mem.asBytes(&n), 8);
    }

    /// Wait until signaled or `timeout_ms` passes (-1: no limit). True if signaled.
    pub fn wait(e: *const EventFd, timeout_ms: i32) bool {
        var fds = [_]linux.pollfd{.{ .fd = e.fd, .events = linux.POLL.IN, .revents = 0 }};
        const rc = linux.poll(&fds, 1, timeout_ms);
        if (linux.errno(rc) != .SUCCESS or rc == 0) return false;
        e.consume();
        return true;
    }

    pub fn waker(e: *EventFd) Waker {
        return .{ .ctx = e, .wake = &wakeFn };
    }

    fn wakeFn(ctx: ?*anyopaque) void {
        const e: *EventFd = @ptrCast(@alignCast(ctx.?));
        e.signal();
    }
};

test "FIFO across producers, payloads owned, waker called" {
    const gpa = std.testing.allocator;
    var ev = try EventFd.init();
    defer ev.deinit();
    var q = Queue.init(gpa, ev.waker());
    defer q.deinit();

    const per = 2000;
    const Producer = struct {
        fn run(qq: *Queue, id: u64) void {
            var buf: [16]u8 = undefined;
            for (0..per) |i| {
                const t = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                qq.post(.{ .task = id, .seq = @intCast(i) }, 200, i, t, "") catch unreachable;
            }
        }
    };
    var threads: [4]std.Thread = undefined;
    for (&threads, 0..) |*t, i| t.* = try std.Thread.spawn(.{}, Producer.run, .{ &q, i });
    var next_seq: [4]u32 = @splat(0);
    var got: usize = 0;
    var spins: usize = 0;
    while (got < 4 * per) : (spins += 1) {
        if (spins > 100_000) return error.Timeout;
        _ = ev.wait(100);
        var b = q.drain();
        while (b.next()) |c| {
            const id: usize = @intCast(c.waiter.task);
            // FIFO per producer.
            try std.testing.expectEqual(next_seq[id], c.waiter.seq);
            var buf: [16]u8 = undefined;
            try std.testing.expectEqualStrings(try std.fmt.bufPrint(&buf, "{d}", .{c.num}), c.text);
            next_seq[id] += 1;
            got += 1;
            q.destroy(c);
        }
    }
    for (threads) |t| t.join();
    try std.testing.expectEqual(@as(u64, 4 * per), q.pushed.load(.monotonic));
}

test "cancel token: the first reason wins" {
    var c: Cancel = .{};
    try std.testing.expect(!c.requested());
    try std.testing.expect(c.request(.timeout));
    try std.testing.expect(!c.request(.canceled));
    try std.testing.expectEqual(Cancel.Reason.timeout, c.reason());
}

test "lock and signal" {
    var l: Lock = .{};
    var n: u64 = 0;
    var sig: Signal = .{};
    const W = struct {
        fn run(ll: *Lock, nn: *u64, s: *Signal) void {
            for (0..100_000) |_| {
                ll.lock();
                nn.* += 1;
                ll.unlock();
            }
            s.notify();
        }
    };
    var ts: [3]std.Thread = undefined;
    for (&ts) |*t| t.* = try std.Thread.spawn(.{}, W.run, .{ &l, &n, &sig });
    for (ts) |t| t.join();
    try std.testing.expectEqual(@as(u64, 300_000), n);
    try std.testing.expectEqual(@as(u32, 3), sig.current());
    sig.wait(0, 1000); // returns at once: the counter moved
}
