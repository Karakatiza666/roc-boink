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
//! `dropStarted` drops the boxes at exit.
//!
//! Phase 10: when the scheduler runs (`tasks.mode` is not `.record`), `roc_call`, `roc_write`,
//! `roc_model`, `roc_env`, `roc_start` and `roc_cancel_key` are the real ones
//! (`tasks.zig`); without it the phase-7 recorders above stay.
//!
//! Phase 11: `roc_spawn`, `roc_join`, `roc_take`, `roc_first`, `roc_scope_open` and
//! `roc_scope_close` are real (scopes and children, `tasks.zig`). Every hosted
//! function calls `enter()`: the canary, the `in_host` mark, then the watchdog and
//! the busy detector (R15), which may abandon the running task before any host
//! state is touched.
//!
//! Phase 12: the same functions in the real host (`tasks.mode == .real`: wall clock,
//! HTTP, stdio). `roc_call` hands its arguments over as `tasks.Args`, so a kind that
//! waits can drop them before it parks.
//!
//! Phase 13: `roc_ws` is real (`tasks.wsCall`: `ws.zig` in the real host, a scripted
//! peer in the simulation).
const std = @import("std");
const roc = @import("roc.zig");
const tasks = @import("tasks.zig");
comptime {
    _ = @import("dev.zig");
}
const E = @import("engine/engine.zig").Engine(@import("tree.zig").Tree);
const abi = roc.abi;
const guard = roc.guard;

/// The answer record of `Host.call!` and `Host.ws!`.
pub const Answer = abi.__AnonStruct_9106d6e78a7e5106;

/// The entry of a hosted function: `guard.enterHost()`, then the watchdog.
fn enter() void {
    guard.enterHost();
    tasks.tick();
}

fn missing(comptime name: []const u8) noreturn {
    guard.enterHost();
    guard.fatal("hosted function " ++ name ++ " is not implemented yet");
}

export fn roc_call(kind: u32, num: u64, text: abi.RocStr, body: abi.RocListWith(u8, false)) callconv(.c) Answer {
    enter();
    defer guard.leaveHost();
    // A kind that waits drops `text` and `body` before it parks (phase 12): a task
    // abandoned in that wait then holds no Roc memory of this call.
    var args = tasks.Args{ .text_ = text, .body_ = body };
    defer args.release();
    return tasks.call(kind, num, &args);
}
/// A task start recorded by the phase-7 stub: its block, key and box (owned), and the act
/// that started it with its write set (an await's task: its pending block; the event
/// owned). `quiet`: a reply of a `Cmd` (`tasks.takeQuiet`).
pub const Start = struct { block: u64, key: []u8, task: abi.RocErasedCallable, act: ?tasks.RecordedAct, top: bool = false, quiet: bool = false };
pub var started: std.ArrayList(Start) = .empty;
pub var canceled: u32 = 0;

/// Drop the recorded task boxes.
pub fn dropStarted() void {
    for (started.items) |s| {
        roc.decref(s.task);
        std.heap.c_allocator.free(s.key);
        if (s.act) |a| std.heap.c_allocator.free(a.act.event);
    }
    started.deinit(std.heap.c_allocator);
    started = .empty;
}

export fn roc_services() callconv(.c) void {
    enter();
    defer guard.leaveHost();
    tasks.servicesOn();
}

/// `Host.editor!`: `main` has the field `editor`. The only reference to editor.zig.
export fn roc_editor() callconv(.c) void {
    enter();
    defer guard.leaveHost();
    if (comptime @hasDecl(@import("root"), "use_dvui")) @import("walk.zig").editor = &@import("editor.zig").walkEditor;
}

export fn roc_cancel_key(block: u64, key: abi.RocStr) callconv(.c) void {
    enter();
    defer guard.leaveHost();
    defer key.decref(&roc.host);
    canceled += 1;
    tasks.cancelKeyOf(block, key.asSlice());
}
/// `Host.edit!`: an edit report of the running handler (`Ctx.edit!`, `say!` kind 10;
/// docs/BOINK_WRITES.md 3.4, W5), kept by the engine for the refresh after the handler's
/// acts. SW1: before, the platform dropped it, and the engine, which trusts a handler that
/// names a list with `=` to report every edit of it, kept the old items.
export fn roc_edit(op: abi.RocStr, nums: abi.RocStr) callconv(.c) void {
    enter();
    defer guard.leaveHost();
    defer op.decref(&roc.host);
    defer nums.decref(&roc.host);
    E.addEdit(op.asSlice(), nums.asSlice());
}
export fn roc_env(block: u64) callconv(.c) abi.RocListWith(u64, false) {
    enter();
    defer guard.leaveHost();
    return tasks.env(tasks.topBlock(block));
}
export fn roc_first(ids: abi.RocListWith(u64, false)) callconv(.c) u64 {
    enter();
    defer guard.leaveHost();
    // Copied: the list is dropped before the wait.
    var buf: [64]u64 = undefined;
    const items = ids.items();
    const copy: []u64 = if (items.len <= buf.len) buf[0..items.len] else std.heap.c_allocator.alloc(u64, items.len) catch guard.fatal("out of memory");
    defer if (items.len > buf.len) std.heap.c_allocator.free(copy);
    @memcpy(copy, items);
    ids.decref(&roc.host);
    return tasks.firstOf(copy);
}
export fn roc_join(id: u64) callconv(.c) u16 {
    enter();
    defer guard.leaveHost();
    return tasks.joinChild(id);
}
export fn roc_model(block: u64) callconv(.c) abi.RocBox {
    enter();
    defer guard.leaveHost();
    return tasks.model(tasks.topBlock(block));
}
export fn roc_scope_close(id: u64) callconv(.c) void {
    enter();
    defer guard.leaveHost();
    tasks.scopeClose(id);
}
export fn roc_scope_open() callconv(.c) u64 {
    enter();
    defer guard.leaveHost();
    return tasks.scopeOpen();
}
export fn roc_spawn(body: abi.RocErasedCallable) callconv(.c) u64 {
    enter();
    defer guard.leaveHost();
    return tasks.spawnChild(body);
}
export fn roc_start(block: u64, key: abi.RocStr, task: abi.RocErasedCallable) callconv(.c) void {
    enter();
    defer guard.leaveHost();
    if (tasks.mode != .record) {
        defer key.decref(&roc.host);
        return tasks.startTask(block, key.asSlice(), task);
    }
    const k = std.heap.c_allocator.dupe(u8, key.asSlice()) catch guard.fatal("out of memory");
    key.decref(&roc.host);
    const top = tasks.takeTop();
    started.append(std.heap.c_allocator, .{ .block = block, .key = k, .task = task, .act = if (tasks.takeRoot()) null else tasks.recordAct(), .top = top, .quiet = tasks.takeQuiet() }) catch guard.fatal("out of memory");
}
/// `Host.settle!`: the end of an await's task, with the table of its settled part (owned).
export fn roc_settle(block: u64, table: @typeInfo(@TypeOf(abi.roc_settle)).@"fn".param_types[1].?) callconv(.c) void {
    enter();
    defer guard.leaveHost();
    if (tasks.mode == .record) guard.fatal("Host.settle! with no scheduler running (a script needs `sim`)");
    tasks.settleAwait(block, table);
}
export fn roc_take(id: u64) callconv(.c) abi.RocErasedCallable {
    enter();
    defer guard.leaveHost();
    return tasks.takeChild(id);
}
export fn roc_write(block: u64, mode: u32, write: abi.RocErasedCallable) callconv(.c) void {
    enter();
    defer guard.leaveHost();
    tasks.write(tasks.topBlock(block), mode, write);
}
export fn roc_ws(kind: u32, conn: u64, num: u64, bytes: abi.RocListWith(u8, false)) callconv(.c) Answer {
    enter();
    defer guard.leaveHost();
    // As `roc_call`: a kind that waits (connect, receive) drops `bytes` before it parks.
    var args = tasks.Args{ .text_ = abi.RocStr.empty(), .body_ = bytes };
    defer args.release();
    return tasks.wsCall(kind, conn, num, &args);
}
