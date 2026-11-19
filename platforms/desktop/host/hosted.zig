//! The hosted functions of the desktop platform (docs/gpu/DESIGN.md 6.6), with the
//! exact C signatures of the glue (`roc_platform_abi.zig`). Phase 5: stubs that stop
//! the process with the symbol's name, so the app archive links and a call that the
//! smoke run does not expect is loud. Phases 10 to 13 replace them (scheduler, host
//! operations, WebSockets). Each one starts with `guard.enterHost()` (the canary on a
//! fiber), as the real ones must.
//!
//! Phase 7: `roc_start` and `roc_cancel_key` record their calls instead (a handler with
//! a `Ctx` starts tasks, e.g. a reply effect): `started` keeps each task box (owned)
//! with its block and key, `canceled` counts the key cancels. Nothing runs them;
//! `dropStarted` drops the boxes at exit. The scheduler (phase 10) replaces both.
const std = @import("std");
const roc = @import("roc.zig");
const abi = roc.abi;
const guard = roc.guard;

/// The answer record of `Host.call!` and `Host.ws!`.
pub const Answer = abi.__AnonStruct_9106d6e78a7e5106;

fn missing(comptime name: []const u8) noreturn {
    guard.enterHost();
    guard.fatal("hosted function " ++ name ++ " is not implemented yet");
}

export fn roc_call(kind: u32, num: u64, text: abi.RocStr, body: abi.RocListWith(u8, false)) callconv(.c) Answer {
    _ = .{ kind, num, text, body };
    missing("roc_call");
}
/// A task start recorded by the phase-7 stub: its block, key and box (owned).
pub const Start = struct { block: u32, key: []u8, task: abi.RocErasedCallable };
pub var started: std.ArrayList(Start) = .empty;
pub var canceled: u32 = 0;

/// Drop the recorded task boxes.
pub fn dropStarted() void {
    for (started.items) |s| {
        roc.decref(s.task);
        std.heap.c_allocator.free(s.key);
    }
    started.deinit(std.heap.c_allocator);
    started = .empty;
}

export fn roc_cancel_key(block: u32, key: abi.RocStr) callconv(.c) void {
    guard.enterHost();
    defer guard.leaveHost();
    _ = block;
    key.decref(&roc.host);
    canceled += 1;
}
export fn roc_env(block: u32) callconv(.c) abi.RocListWith(u64, false) {
    _ = block;
    missing("roc_env");
}
export fn roc_first(ids: abi.RocListWith(u64, false)) callconv(.c) u64 {
    _ = ids;
    missing("roc_first");
}
export fn roc_join(id: u64) callconv(.c) u16 {
    _ = id;
    missing("roc_join");
}
export fn roc_model(block: u32) callconv(.c) abi.RocBox {
    _ = block;
    missing("roc_model");
}
export fn roc_scope_close(id: u64) callconv(.c) void {
    _ = id;
    missing("roc_scope_close");
}
export fn roc_scope_open() callconv(.c) u64 {
    missing("roc_scope_open");
}
export fn roc_spawn(body: abi.RocErasedCallable) callconv(.c) u64 {
    _ = body;
    missing("roc_spawn");
}
export fn roc_start(block: u32, key: abi.RocStr, task: abi.RocErasedCallable) callconv(.c) void {
    guard.enterHost();
    defer guard.leaveHost();
    const k = std.heap.c_allocator.dupe(u8, key.asSlice()) catch guard.fatal("out of memory");
    key.decref(&roc.host);
    started.append(std.heap.c_allocator, .{ .block = block, .key = k, .task = task }) catch guard.fatal("out of memory");
}
export fn roc_take(id: u64) callconv(.c) abi.RocErasedCallable {
    _ = id;
    missing("roc_take");
}
export fn roc_write(block: u32, mode: u32, write: abi.RocErasedCallable) callconv(.c) void {
    _ = .{ block, mode, write };
    missing("roc_write");
}
export fn roc_ws(kind: u32, conn: u64, num: u64, bytes: abi.RocListWith(u8, false)) callconv(.c) Answer {
    _ = .{ kind, conn, num, bytes };
    missing("roc_ws");
}
