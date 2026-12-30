//! The Roc runtime of the desktop host (docs/gpu/DESIGN.md 6.4, 6.6; phase 5): the
//! symbols compiled Roc code calls (`roc_alloc`, `roc_realloc`, `roc_dealloc`,
//! `roc_dbg`, `roc_expect_failed`, `roc_crashed`), the `RocHost` context the glue's
//! helpers take, and calls of boxed Roc functions (`callErased`).
//!
//! - **Allocator.** glibc's `malloc` family. `live` counts the allocations that are
//!   not freed (a leak check at exit), `total` all of them.
//! - **Guard hooks.** Every entry runs `guard.enterHost()` first: on a fiber that is
//!   the canary (abandon the task before any host state is touched) and the `in_host`
//!   mark (a guard hit inside host code is fatal). Hosted functions do the same
//!   (`hosted.zig`). The model is `tests/dvui/fiberpf/host.zig`.
//! - **`roc_crashed`.** On a fiber: abandon the task (R14). On the main stack: fatal.
//! - Job threads (`core.Worker`, hostlib/jobs): `roc_job` runs on them, so `live` and
//!   `total` are atomic. In a job, an allocation is a stop point, a crash or a lack of memory
//!   loses the job only, and `dbg` and `expect` write to standard error. A job and a service
//!   allocate in a heap of their own (hostlib/jobs/heap.zig, `jobs.heapAlloc`): its blocks are
//!   not in `live` or `total`, and the heap goes whole when the job ends.
//! - **Boxed functions** are called with `callErased` (the same ABI as the wasm host)
//!   and dropped with `abi.decrefErasedCallable`. The callee borrows the function and
//!   consumes its argument.
const std = @import("std");
pub const abi = @import("roc_platform_abi.zig");
pub const sched = @import("sched.zig");
pub const guard = sched.guard;
pub const jobs = @import("worker_jobs");

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;

/// Roc allocations not freed yet (atomic: job threads allocate).
pub var live: std.atomic.Value(isize) = .init(0);
/// Roc allocations made (atomic).
pub var total: std.atomic.Value(usize) = .init(0);
/// The allocations and bytes of this thread, for the frame counters: the spec hosts only.
pub threadlocal var frame_allocs: usize = 0;
pub threadlocal var frame_bytes: usize = 0;
const counting = @hasDecl(@import("root"), "spec_steps");

inline fn count(len: usize) void {
    if (!counting) return;
    frame_allocs += 1;
    frame_bytes += len;
    @import("framestats").note(len);
}

/// The spec hosts: every live Roc allocation, its start and length, so the frame counters can
/// find the heap parts of the model (perf-010 T5, `allocOf`). Job threads allocate too.
const Live = struct {
    var busy: std.atomic.Value(bool) = .init(false);
    var map: std.AutoHashMapUnmanaged(usize, usize) = .empty;

    /// A spin lock: held for one map operation.
    fn lock() void {
        while (busy.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    }

    fn unlock() void {
        busy.store(false, .release);
    }

    fn add(p: ?*anyopaque, len: usize) void {
        if (!counting) return;
        const a = p orelse return;
        lock();
        defer unlock();
        map.put(std.heap.page_allocator, @intFromPtr(a), len) catch {};
    }

    fn drop(p: ?*anyopaque) void {
        if (!counting) return;
        const a = p orelse return;
        lock();
        defer unlock();
        _ = map.remove(@intFromPtr(a));
    }
};

/// The Roc allocation whose data starts at `data` (its reference count in the word before):
/// its start and length; null for anything else (the spec hosts only).
pub fn allocOf(data: usize) ?struct { start: usize, len: usize } {
    if (!counting or data < 16 or data % @sizeOf(usize) != 0) return null;
    Live.lock();
    defer Live.unlock();
    // The data of an allocation follows its reference count, at 8 or 16 (16-byte alignment).
    inline for (.{ 8, 16 }) |d| if (Live.map.get(data - d)) |len| if (len > d) return .{ .start = data - d, .len = len };
    return null;
}

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) ?*anyopaque {
    guard.enterHost();
    defer guard.leaveHost();
    const job = jobs.onJob();
    if (job) |t| jobs.check(t);
    // glibc's malloc aligns to 16, the largest alignment Roc asks for on x86_64.
    if (alignment > 16) {
        if (job) |t| jobs.lost(t, "roc_alloc: alignment > 16");
        guard.fatal("roc_alloc: alignment > 16");
    }
    // A job's own heap (hostlib/jobs/heap.zig): not in `live`, it goes whole with the job.
    if (job) |t| if (jobs.heapAlloc(t, len)) |p| {
        count(len);
        return p;
    };
    const p = malloc(len) orelse {
        if (job) |t| jobs.lost(t, "out of memory");
        guard.fatal("out of memory");
    };
    _ = live.fetchAdd(1, .monotonic);
    _ = total.fetchAdd(1, .monotonic);
    count(len);
    Live.add(p, len);
    return p;
}

export fn roc_dealloc(p: ?*anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    guard.enterHost();
    defer guard.leaveHost();
    if (p) |q| if (jobs.heapFree(q)) return;
    _ = live.fetchSub(1, .monotonic);
    Live.drop(p);
    free(p);
}

export fn roc_realloc(p: ?*anyopaque, n: usize, alignment: usize) callconv(.c) ?*anyopaque {
    _ = alignment;
    guard.enterHost();
    defer guard.leaveHost();
    const job = jobs.onJob();
    if (job) |t| jobs.check(t);
    count(n);
    if (p) |old| if (jobs.heapRealloc(old, n, &malloc)) |m| {
        // The answer list of an ended job moved to the shared heap.
        if (m.shared) {
            _ = live.fetchAdd(1, .monotonic);
            Live.add(m.p, n);
        }
        return m.p;
    };
    Live.drop(p);
    const q = realloc(p, n) orelse {
        if (job) |t| jobs.lost(t, "out of memory");
        guard.fatal("out of memory");
    };
    Live.add(q, n);
    return q;
}

export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    if (jobs.onThread()) return jobNote("[roc] dbg: ", b[0..l]);
    std.debug.print("[roc] dbg: {s}\n", .{b[0..l]});
}

/// Inline `expect`s that failed so far (a `--boink-test` step fails on a new one).
pub var expects_failed: usize = 0;

/// A line of a job thread on standard error, as host code (a stop waits for its end).
fn jobNote(prefix: []const u8, m: []const u8) void {
    guard.enterHost();
    defer guard.leaveHost();
    jobs.stderr(prefix, m);
}

export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    _ = @atomicRmw(usize, &expects_failed, .Add, 1, .monotonic);
    if (jobs.onThread()) return jobNote("[roc] expect failed: ", b[0..l]);
    std.debug.print("[roc] expect failed: {s}\n", .{b[0..l]});
}

/// The message of the last `roc_crashed` on a fiber (the task layer logs it with
/// the task's path when it set `log_crash_itself`).
pub var crash_msg: [512]u8 = undefined;
pub var crash_len: usize = 0;
pub var log_crash_itself: bool = false;

export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    if (jobs.onJob()) |t| jobs.crashed(t, b[0..l]);
    if (guard.onFiber()) {
        crash_len = @min(l, crash_msg.len);
        @memcpy(crash_msg[0..crash_len], b[0..crash_len]);
        if (!log_crash_itself) std.debug.print("[host] task crashed: {s} (live allocations {d})\n", .{ b[0..l], live.load(.monotonic) });
        guard.abandon(.crash);
    }
    std.debug.print("[host] crashed on the main stack: {s} (live allocations {d})\n", .{ b[0..l], live.load(.monotonic) });
    var buf: [600]u8 = undefined;
    guard.fatal(std.fmt.bufPrint(&buf, "roc_crashed on the main stack: {s}", .{b[0..@min(l, 512)]}) catch "roc_crashed on the main stack");
}

// The context the glue's helpers take (decref, fromSlice, callable_fn_ptr).
fn hAlloc(_: *abi.RocHost, n: usize, a: usize) callconv(.c) *anyopaque {
    return roc_alloc(n, a).?;
}
fn hDealloc(_: *abi.RocHost, p: *anyopaque, a: usize) callconv(.c) void {
    roc_dealloc(p, a);
}
fn hRealloc(_: *abi.RocHost, p: *anyopaque, n: usize, a: usize) callconv(.c) *anyopaque {
    return roc_realloc(p, n, a).?;
}
fn hDbg(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_dbg(b, l);
}
fn hExpectFailed(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_expect_failed(b, l);
}
fn hCrashed(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_crashed(b, l);
}
var env_byte: u8 = 0;
pub var host = abi.RocHost{
    .env = @ptrCast(&env_byte),
    .roc_alloc = &hAlloc,
    .roc_dealloc = &hDealloc,
    .roc_realloc = &hRealloc,
    .roc_dbg = &hDbg,
    .roc_expect_failed = &hExpectFailed,
    .roc_crashed = &hCrashed,
};

pub const Callable = abi.RocErasedCallable;
pub const RocStr = abi.RocStr;
pub fn RocList(comptime T: type) type {
    return abi.RocList(T);
}

/// The `{}` argument of a boxed `{} => a`.
pub const Unit = extern struct { _: u8 = 0 };

/// Call boxed function `f` (borrowed) with the argument at `arg` (consumed by the
/// callee); the result goes to `ret`.
pub fn callErased(f: Callable, ret: *anyopaque, arg: *anyopaque) void {
    const payload: *const abi.RocErasedCallablePayload = @ptrCast(@alignCast(f.?));
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(&host, @ptrCast(ret), @ptrCast(arg), f.? + abi.roc_erased_callable_capture_offset, null, &ret_desc);
}

pub fn incref(f: Callable) void {
    abi.increfErasedCallable(f, 1);
}
pub fn decref(f: Callable) void {
    abi.decrefErasedCallable(f, &host);
}

/// A Roc `Str` copied from host bytes (one owned reference).
pub fn str(bytes: []const u8) RocStr {
    return RocStr.fromSlice(bytes, &host);
}

/// The glue `sched.Sched` needs (`sched.zig`): call a `{} => a` box, count references.
pub const Glue = struct {
    pub const Callable = abi.RocErasedCallable;
    pub fn callUnit(f: abi.RocErasedCallable, ret: *anyopaque) void {
        var unit: Unit = .{};
        callErased(f, ret, &unit);
    }
    pub fn incref(f: abi.RocErasedCallable) void {
        abi.increfErasedCallable(f, 1);
    }
    pub fn decref(f: abi.RocErasedCallable) void {
        abi.decrefErasedCallable(f, &host);
    }
};
