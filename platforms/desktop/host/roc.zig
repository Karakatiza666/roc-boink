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
//!   (`hosted.zig`). The model is `tests/desktop/fiberpf/host.zig`.
//! - **`roc_crashed`.** On a fiber: abandon the task (R14). On the main stack: fatal.
//! - **Boxed functions** are called with `callErased` (the same ABI as the wasm host)
//!   and dropped with `abi.decrefErasedCallable`. The callee borrows the function and
//!   consumes its argument.
const std = @import("std");
pub const abi = @import("roc_platform_abi.zig");
pub const sched = @import("sched.zig");
pub const guard = sched.guard;

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;

/// Roc allocations not freed yet.
pub var live: isize = 0;
/// Roc allocations made.
pub var total: usize = 0;

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) ?*anyopaque {
    guard.enterHost();
    defer guard.leaveHost();
    // glibc's malloc aligns to 16, the largest alignment Roc asks for on x86_64.
    if (alignment > 16) guard.fatal("roc_alloc: alignment > 16");
    live += 1;
    total += 1;
    return malloc(len) orelse guard.fatal("out of memory");
}

export fn roc_dealloc(p: ?*anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    guard.enterHost();
    defer guard.leaveHost();
    live -= 1;
    free(p);
}

export fn roc_realloc(p: ?*anyopaque, n: usize, alignment: usize) callconv(.c) ?*anyopaque {
    _ = alignment;
    guard.enterHost();
    defer guard.leaveHost();
    return realloc(p, n) orelse guard.fatal("out of memory");
}

export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    std.debug.print("[roc] dbg: {s}\n", .{b[0..l]});
}

/// Inline `expect`s that failed so far (a `--shp-test` step fails on a new one).
pub var expects_failed: usize = 0;

export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    expects_failed += 1;
    std.debug.print("[roc] expect failed: {s}\n", .{b[0..l]});
}

/// The message of the last `roc_crashed` on a fiber (the task layer logs it with
/// the task's path when it set `log_crash_itself`).
pub var crash_msg: [512]u8 = undefined;
pub var crash_len: usize = 0;
pub var log_crash_itself: bool = false;

export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    if (guard.onFiber()) {
        crash_len = @min(l, crash_msg.len);
        @memcpy(crash_msg[0..crash_len], b[0..crash_len]);
        if (!log_crash_itself) std.debug.print("[host] task crashed: {s} (live allocations {d})\n", .{ b[0..l], live });
        guard.abandon(.crash);
    }
    std.debug.print("[host] crashed on the main stack: {s} (live allocations {d})\n", .{ b[0..l], live });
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
