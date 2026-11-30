//! Host of the fiber test platform (docs/gpu/DESIGN.md 8.1 "Fiber layer", phase 6).
//! It links `app.a` (`roc build --target=x64glibc` of `app.roc`) and runs the app's
//! `main!(mode)` as the root task on the desktop host's fibers (`sched.zig`).
//!
//! Modes (app.roc): 1 generic spawn!/take! at several types, 2 deep recursion
//! overflow in a child, 3 big-frame recursion overflow, 4 `crash` in a child,
//! 5 a recursion that allocates at every level (needs the canary), 6 a never-taken
//! `Box(a)` result (leaks) next to a never-taken thunk (dropped), 7 10,000 children.
//!
//! usage: host <mode> [canary 0|1 (1)] [max_ms (0: no limit)] [stack KiB] [guard KiB] [host KiB (0)]
//! (`-` for an argument: its default). `host KiB`: the stack the allocator path uses below
//! its frame (`useHostStack`), as a malloc with deep frames.
//! Prints a report and a verdict line; exits 0 when the mode's expectations hold,
//! 1 when not, 3 on a fatal guard hit in host code (mode 5 without the canary).
const std = @import("std");
const abi = @import("glue/roc_platform_abi.zig");
const rt = @import("sched");
const guard = rt.guard;
const linux = std.os.linux;

const Callable = abi.RocErasedCallable;

// ---------------------------------------------------------------- Roc runtime

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;
extern fn realloc(p: ?*anyopaque, n: usize) ?*anyopaque;

/// Live Roc allocations.
var LIVE: isize = 0;
var TOTAL: usize = 0;

/// The stack `roc_alloc` and `roc_realloc` use below their frame (`host KiB`; 0: none).
var host_stack: usize = 0;

/// Touch `host_stack` bytes of stack below the caller's frame, a page at a time from the
/// top as a probed frame does: host code with a deep stack (glibc's malloc and Zig's
/// compiler_rt do not probe their frames, up to 16 KiB seen; fiber.zig `guard_size`).
/// Mode 5 calls `roc_alloc` at every level of its recursion, and a level's Roc frames
/// are far smaller than `host_stack` (48 KiB in build.zig), so each call reaches below
/// every address the next level's Roc code touches: the first guard page touched is
/// always touched here, with `in_host` set. Without the canary that is the controlled
/// fatal exit 3 whatever the frame layout; with it the canary (`canary_margin`, 64 KiB,
/// more than `host_stack`) abandons the task first.
fn useHostStack() void {
    if (host_stack == 0) return;
    const sp = rt.fiber.stackPointer();
    var a = sp & ~@as(usize, 4095);
    while (a + host_stack > sp) : (a -= 4096) {
        const p: *const volatile u8 = @ptrFromInt(a);
        _ = p.*;
    }
}

export fn roc_alloc(len: usize, alignment: usize) callconv(.c) ?*anyopaque {
    guard.enterHost();
    defer guard.leaveHost();
    useHostStack();
    if (alignment > 16) guard.fatal("roc_alloc: alignment > 16");
    LIVE += 1;
    TOTAL += 1;
    return malloc(len) orelse guard.fatal("out of memory");
}
export fn roc_dealloc(p: ?*anyopaque, alignment: usize) callconv(.c) void {
    _ = alignment;
    guard.enterHost();
    defer guard.leaveHost();
    LIVE -= 1;
    free(p);
}
export fn roc_realloc(p: ?*anyopaque, n: usize, alignment: usize) callconv(.c) ?*anyopaque {
    _ = alignment;
    guard.enterHost();
    defer guard.leaveHost();
    useHostStack();
    return realloc(p, n) orelse guard.fatal("out of memory");
}
export fn roc_dbg(b: [*]const u8, l: usize) callconv(.c) void {
    std.debug.print("dbg: {s}\n", .{b[0..l]});
}
export fn roc_expect_failed(b: [*]const u8, l: usize) callconv(.c) void {
    std.debug.print("expect failed: {s}\n", .{b[0..l]});
}
export fn roc_crashed(b: [*]const u8, l: usize) callconv(.c) void {
    if (guard.onFiber()) {
        std.debug.print("[host] task {x} crashed: {s} (live allocations {d})\n", .{ sched.current.?.id, b[0..l], LIVE });
        guard.abandon(.crash);
    }
    std.debug.print("[host] crashed on the main stack: {s}\n", .{b[0..l]});
    linux.exit_group(2);
}

// The context the glue's helpers (callErased, decref) take; compiled Roc code
// calls the exported symbols above.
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
fn hCrashed(_: *abi.RocHost, b: [*]const u8, l: usize) callconv(.c) void {
    roc_crashed(b, l);
}
var env_byte: u8 = 0;
var HOST = abi.RocHost{ .env = @ptrCast(&env_byte), .roc_alloc = &hAlloc, .roc_dealloc = &hDealloc, .roc_realloc = &hRealloc, .roc_dbg = &hDbg, .roc_expect_failed = &hDbg, .roc_crashed = &hCrashed };

const Unit = extern struct { _: u8 = 0 };

/// Call the boxed function `f` (borrowed) with `{}`; the result goes to `ret`.
fn callErased(f: Callable, ret: *anyopaque) void {
    var unit: Unit = .{};
    const payload: *const abi.RocErasedCallablePayload = @ptrCast(@alignCast(f.?));
    var ret_desc: ?*const anyopaque = null;
    payload.callable_fn_ptr(&HOST, @ptrCast(ret), @ptrCast(&unit), f.? + abi.roc_erased_callable_capture_offset, null, &ret_desc);
}

const Glue = struct {
    pub const Callable = abi.RocErasedCallable;
    pub fn callUnit(f: abi.RocErasedCallable, ret: *anyopaque) void {
        callErased(f, ret);
    }
    pub fn incref(f: abi.RocErasedCallable) void {
        abi.increfErasedCallable(f, 1);
    }
    pub fn decref(f: abi.RocErasedCallable) void {
        abi.decrefErasedCallable(f, &HOST);
    }
};

const S = rt.Sched(Glue);
var sched: S = undefined;

// ---------------------------------------------------------------- hosted

export fn roc_spawn(body: Callable) callconv(.c) u64 {
    guard.enterHost();
    defer guard.leaveHost();
    return sched.spawn(.{ .thunk = body });
}
export fn roc_join(id: u64) callconv(.c) u16 {
    guard.enterHost();
    defer guard.leaveHost();
    return switch (sched.join(id)) {
        .done => 3,
        .crashed, .canceled => 2,
    };
}
export fn roc_take(id: u64) callconv(.c) Callable {
    guard.enterHost();
    defer guard.leaveHost();
    return sched.take(id) orelse guard.fatal("take! of a task that is not done");
}

/// The Box variant (mode 6 only): the child gives a plain `Box(a)`, which the host
/// cannot drop without knowing `a`. A native task body around the Roc closure.
const BoxJob = struct {
    body: Callable,
    out: abi.RocBox = null,
    taken: bool = false,

    fn run(ctx: *anyopaque) void {
        const j: *BoxJob = @ptrCast(@alignCast(ctx));
        callErased(j.body, @ptrCast(&j.out));
        const b = j.body;
        j.body = null;
        abi.decrefErasedCallable(b, &HOST);
    }
    fn drop(ctx: *anyopaque) void {
        const j: *BoxJob = @ptrCast(@alignCast(ctx));
        if (j.body != null) abi.decrefErasedCallable(j.body, &HOST);
        j.body = null;
    }
};
var box_jobs: std.AutoHashMapUnmanaged(u64, *BoxJob) = .empty;
const gpa = std.heap.c_allocator;

export fn roc_spawn_box(body: Callable) callconv(.c) u64 {
    guard.enterHost();
    defer guard.leaveHost();
    const j = gpa.create(BoxJob) catch guard.fatal("oom");
    j.* = .{ .body = body };
    const id = sched.spawn(.{ .native = .{ .run = &BoxJob.run, .drop = &BoxJob.drop, .ctx = j } });
    box_jobs.put(gpa, id, j) catch guard.fatal("oom");
    return id;
}
export fn roc_take_box(id: u64) callconv(.c) abi.RocBox {
    guard.enterHost();
    defer guard.leaveHost();
    const j = box_jobs.get(id) orelse guard.fatal("take_box!: no such task");
    if (sched.state(id) != .done or j.taken) guard.fatal("take_box!: not done, or taken twice");
    j.taken = true;
    const b = j.out;
    j.out = null; // moved to Roc
    return b;
}
export fn roc_sleep(ms: u64) callconv(.c) void {
    guard.enterHost();
    defer guard.leaveHost();
    sched.sleep(ms * std.time.ns_per_ms);
}
export fn roc_log(s: abi.RocStr) callconv(.c) void {
    guard.enterHost();
    defer guard.leaveHost();
    std.debug.print("[roc] {s}\n", .{s.asSlice()});
    s.decref(&HOST);
}

// ---------------------------------------------------------------- driver

const Root = struct {
    mode: u64,
    ret: u64 = 0,
    fn run(ctx: *anyopaque) void {
        const r: *Root = @ptrCast(@alignCast(ctx));
        r.ret = abi.roc_main(r.mode);
    }
};

fn parseArg(it: *std.process.Args.Iterator, default: u64) !u64 {
    const a = it.next() orelse return default;
    if (std.mem.eql(u8, a, "-")) return default;
    return std.fmt.parseInt(u64, a, 10);
}

pub fn main(init: std.process.Init.Minimal) !u8 {
    var it = init.args.iterate();
    _ = it.next();
    const mode = try parseArg(&it, 1);
    guard.canary_enabled = (try parseArg(&it, 1)) != 0;
    const max_ms = try parseArg(&it, 0);
    var cfg: rt.fiber.Config = .{};
    cfg.stack_size = (try parseArg(&it, cfg.stack_size / 1024)) * 1024;
    cfg.guard_size = (try parseArg(&it, cfg.guard_size / 1024)) * 1024;
    host_stack = (try parseArg(&it, 0)) * 1024;

    sched.init(gpa, cfg);
    sched.measure_depth = mode != 7;
    var root: Root = .{ .mode = mode };
    const t0 = rt.now();
    const rid = sched.spawn(.{ .native = .{ .run = &Root.run, .ctx = &root } });
    var turns: usize = 0;
    while (true) : (turns += 1) {
        const st = sched.state(rid).?;
        if (st == .done or st == .crashed) break;
        if (turns > 100_000) {
            std.debug.print("[host] step limit\n", .{});
            return 1;
        }
        const d = sched.pump(1_000_000) orelse {
            const st2 = sched.state(rid).?;
            if (st2 == .done or st2 == .crashed) break;
            std.debug.print("[host] deadlock: the root waits and nothing can wake it\n", .{});
            return 1;
        };
        if (d > 0) {
            const ts: linux.timespec = .{ .sec = @intCast(d / std.time.ns_per_s), .nsec = @intCast(d % std.time.ns_per_s) };
            _ = linux.nanosleep(&ts, null);
        }
    }
    const wall_us = (rt.now() - t0) / std.time.ns_per_us;
    const root_state = sched.state(rid).?;

    // End of the root scope: the results nobody took are dropped.
    sched.release(rid);
    var box_leaks: usize = 0;
    var it_j = box_jobs.iterator();
    while (it_j.next()) |e| {
        if (e.value_ptr.*.out != null) box_leaks += 1;
        gpa.destroy(e.value_ptr.*);
    }
    box_jobs.deinit(gpa);
    const unfinished = sched.live();
    const stats = sched.stats;
    const mapped = sched.pool.mapped;
    sched.deinit();

    std.debug.print(
        \\[host] mode {d}: root {t}, result {d}, wall {d} us
        \\[host]   tasks {d}, resumes {d}, stacks mapped {d}, abandoned {d} (guard hits {d}, canary hits {d}), unfinished {d}
        \\[host]   Box(a) results never taken (leaked) {d}
        \\[host]   Roc allocations: total {d}, live at exit {d}
        \\[host]   deepest resident stack: {d} KiB; stack {d} KiB + guard {d} KiB, canary {s}, host stack {d} KiB
        \\
    , .{ mode, root_state, root.ret, wall_us, stats.spawned, stats.resumes, mapped, stats.abandoned, guard.guard_hits, guard.canary_hits, unfinished, box_leaks, TOTAL, LIVE, stats.deepest / 1024, cfg.stack_size / 1024, cfg.guard_size / 1024, if (guard.canary_enabled) "on" else "off", host_stack / 1024 });

    const ok_root = root_state == .done and unfinished == 0;
    const ok = ok_root and switch (mode) {
        1 => root.ret == 1 and LIVE == 0 and stats.abandoned == 0,
        2, 3 => root.ret == 1 and LIVE == 0 and stats.abandoned == 1 and guard.guard_hits == 1,
        4 => root.ret == 1 and LIVE == 0 and stats.abandoned == 1,
        // The dead frames' heap leaks (a bug path): live > 0 is expected.
        5 => root.ret == 1 and stats.abandoned == 1 and (guard.canary_hits == 1 or guard.guard_hits == 1),
        6 => root.ret == 1 and box_leaks == 1 and LIVE > 0,
        7 => root.ret == 168_890 and LIVE == 0 and stats.abandoned == 0,
        else => false,
    };
    const ok_time = max_ms == 0 or wall_us <= max_ms * 1000;
    std.debug.print("[fiberpf] mode {d}: {s}{s}\n", .{ mode, if (ok and ok_time) "PASS" else "FAIL", if (!ok_time) " (too slow)" else "" });
    return if (ok and ok_time) 0 else 1;
}
