//! Stack overflow in a task (docs/gpu/DESIGN.md 6.4, R14).
//!
//! - **Guard.** Each fiber stack has a `PROT_NONE` guard below it. Both Roc backends
//!   probe every frame over 4 KiB, so an overflow in Roc code always faults inside the
//!   guard. The SIGSEGV handler (on a `sigaltstack`) checks that the fault address is
//!   in the running fiber's guard and that no host code is running on the fiber; then
//!   it rewrites the saved context so that `sigreturn` lands in `abandonTrampoline`
//!   on a static abandon stack, which calls the abandon hook (the scheduler's). The
//!   dead stack is never resumed. Any other fault goes to the handler that was there
//!   before (A6: ART's sigchain, debuggerd); with none, it restores `SIG_DFL` and
//!   returns, so the fault repeats and the process dies with a core.
//! - Android (A6). The handler chains as above and keeps the thread's alternate stack
//!   (bionic sets one); the pure-loop stop (SIGALRM) is off. The ART checks need an app
//!   (A7, A9): a Java null check after the start still throws, a guard hit still abandons.
//! - **`in_host`.** Host code that runs on a fiber (the allocator, hosted functions)
//!   is bracketed by `enterHost`/`leaveHost`. A guard hit while it is set is fatal:
//!   malloc or the host's tables may be half-updated.
//! - **Canary.** At the entry of `roc_alloc`, `roc_realloc` and every hosted function:
//!   if the fiber has less than `canary_margin` of stack left, abandon the task before
//!   touching any host state. Without it, a recursion that allocates at every level
//!   hits the guard inside `malloc` (5 of 5 runs in the round-3 spike).
//!
//! The scheduler tells this file which stack is running (`enterFiber`/`leaveFiber`)
//! and gives the abandon hook (`setAbandonHook`). `ucontext_t` is declared by hand
//! (Zig 0.17's std has none). Only the UI thread runs fibers; the state is
//! thread-local so a fault on another thread is never taken for a guard hit.
//!
//! **aarch64 macOS** (the macOS platform's scheduler, plan M9): the same guard through
//! libSystem. A guard hit comes as SIGBUS (a `PROT_NONE` page) or SIGSEGV; the handler
//! rewrites `pc` and `sp` of the Darwin `mcontext64`. `fatal` writes with libSystem and
//! calls `_exit(3)`. The pure-loop stop is Linux only (a no-op on macOS and Windows).
//!
//! **x86_64 Windows**: a vectored exception handler, first in the chain. `fiber.zig` makes each
//! fiber stack grow into its guard as a thread stack does, so an overflow comes as
//! `STATUS_STACK_OVERFLOW` (or an access or guard page violation) with `rsp` or the fault
//! address in the guard. The handler sets `rip` and `rsp` of the saved context to the trampoline
//! on the abandon stack, moves the TEB stack bounds to that stack and continues the execution.
//! With `in_host` set it goes to a trampoline that calls `fatal` there (not on the used-up stack).
//!
//! **Job threads** (`core.Worker`, hostlib/jobs/jobs.zig): a thread of the byte-job pool runs Roc
//! on a fiber of its own and calls `adoptThread`. It gets its own abandon hook, abandon stack and
//! alternate signal stack, so a guard hit, the canary or a stop leaves only its job. A stop is the
//! signal `stop_signal` to that thread (`interrupt`): in Roc code (`stoppable`, no host code) the
//! job is left at once as `.watchdog`; in host code it is left when the host code ends (`leaveHost`).
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const fiber = @import("fiber.zig");
const os = @import("os.zig");

const is_darwin = builtin.os.tag.isDarwin();
const is_linux = builtin.os.tag == .linux;
const is_windows = builtin.os.tag == .windows;

pub const Reason = enum {
    /// The fault was in the guard of the running fiber.
    guard_hit,
    /// The canary found less than `canary_margin` of stack left.
    canary,
    /// Roc called `roc_crashed` on the fiber.
    crash,
    /// No stack could be mapped for the task (it never ran).
    no_stack,
    /// The watchdog (R15): a canceled task that did not end in time.
    watchdog,
    /// An ancestor of a crashed task (R14: the tree is abandoned up to its root).
    child_crashed,
    /// Batch 3C: the pure-loop stop (`startPureLoopStop`): Roc code ran for the limit
    /// without one host call.
    pure_loop,
};

pub const canary_margin: usize = 64 * 1024;

/// Off only in tests (mode 5 of the fiber test platform shows why it is required).
pub var canary_enabled: bool = true;

/// Counters for reports and tests.
pub var guard_hits: usize = 0;
pub var canary_hits: usize = 0;

/// The running fiber's stack, null on the main stack.
threadlocal var running: ?fiber.Stack = null;
/// Nesting depth of host code on the running fiber.
threadlocal var in_host: u32 = 0;

/// The scheduler's hook: mark the running task abandoned and switch away for good.
/// Runs on the fiber's own stack (canary, crash) or on the abandon stack (guard hit).
var abandon_hook: ?*const fn (Reason) noreturn = null;

pub fn setAbandonHook(hook: *const fn (Reason) noreturn) void {
    abandon_hook = hook;
}

/// The scheduler calls this right before switching into a fiber, and `leaveFiber`
/// right after the fiber switched back.
pub fn enterFiber(s: fiber.Stack) void {
    running = s;
    in_host = 0;
    stop_pending = false;
    fiber_entries +%= 1;
}
pub fn leaveFiber() void {
    running = null;
    in_host = 0;
}
pub fn onFiber() bool {
    return running != null;
}

/// Host code that may park the fiber saves and clears the flag around the switch.
pub fn saveHost() u32 {
    const h = in_host;
    in_host = 0;
    return h;
}
pub fn restoreHost(h: u32) void {
    in_host = h;
}

/// Abandon the running task now if the fiber is nearly out of stack.
pub inline fn canary() void {
    if (!canary_enabled) return;
    const s = running orelse return;
    if (fiber.stackPointer() < s.limit() + canary_margin) {
        canary_hits += 1;
        abandon(.canary);
    }
}

/// Entry of host code on a fiber: the canary first (no host state touched yet),
/// then mark host code as running.
pub inline fn enterHost() void {
    canary();
    in_host += 1;
}
pub inline fn leaveHost() void {
    in_host -= 1;
    if (stop_pending and in_host == 0) stopNow();
}

/// Leave the running task for good (called by `roc_crashed` on a fiber, by the
/// canary and by the trampoline). Fatal on the main stack.
pub fn abandon(why: Reason) noreturn {
    if (running == null) fatal("abandon outside a task");
    // From here on the code runs as the scheduler's (the hook drops the task's
    // closure, which may free): no canary, and a fault is no longer a guard hit.
    running = null;
    in_host = 0;
    const hook = thread_hook orelse abandon_hook orelse fatal("abandon without a scheduler");
    hook(why);
}

// ---------------------------------------------------------------- job threads

/// A job thread's own abandon hook and the top of its abandon stack (0: the UI thread's).
threadlocal var thread_hook: ?*const fn (Reason) noreturn = null;
threadlocal var thread_top: usize = 0;
/// Windows: the base of that abandon stack (the TEB limits of a fault's trampoline) and the thread's handle.
threadlocal var thread_base: usize = 0;
threadlocal var thread_handle: if (is_windows) ?std.os.windows.HANDLE else void = if (is_windows) null else {};
/// Set by the job pool while Roc code of a job runs: a stop may leave it there.
pub threadlocal var stoppable: bool = false;
/// A stop came while host code ran: leave the job when the host code ends.
threadlocal var stop_pending: bool = false;

/// The signal that stops a job thread's Roc code (`interrupt`). Windows has none: `interrupt`
/// suspends the thread and moves it to `stopTrampoline` (`windows.stop`).
pub const stop_signal: u6 = if (is_darwin) 31 else 12;

/// What `interrupt` needs to reach a thread.
pub const ThreadId = if (is_darwin) std.c.pthread_t else if (is_windows) windows.Target else i32;

/// The calling thread runs jobs: `hook` leaves its job, `stack` is its abandon stack and `alt` its
/// alternate signal stack (kept when the thread has one of at least `min_altstack`: bionic).
pub fn adoptThread(hook: *const fn (Reason) noreturn, stack: []align(16) u8, alt: []align(16) u8) ThreadId {
    thread_hook = hook;
    thread_top = (@intFromPtr(stack.ptr) + stack.len) & ~@as(usize, 15);
    if (is_windows) {
        thread_base = @intFromPtr(stack.ptr);
        return windows.adopt();
    }
    if (is_darwin) {
        const ss: std.c.stack_t = .{ .sp = alt.ptr, .flags = 0, .size = @intCast(alt.len) };
        _ = std.c.sigaltstack(&ss, null);
        return std.c.pthread_self();
    }
    if (is_linux) {
        var cur: linux.stack_t = undefined;
        _ = linux.sigaltstack(null, &cur);
        if (cur.flags & linux.SS.DISABLE != 0 or cur.size < min_altstack) {
            const ss: linux.stack_t = .{ .sp = alt.ptr, .flags = 0, .size = alt.len };
            _ = linux.sigaltstack(&ss, null);
        }
        return linux.gettid();
    }
    return 0;
}

/// The job thread ends: its alternate stack goes back to none (its memory is freed after).
pub fn leaveThread(alt: []align(16) u8) void {
    thread_hook = null;
    thread_top = 0;
    if (is_windows) {
        windows.leave();
    } else if (is_darwin) {
        var cur: std.c.stack_t = undefined;
        if (std.c.sigaltstack(null, &cur) == 0 and @intFromPtr(cur.sp) == @intFromPtr(alt.ptr)) {
            const off: std.c.stack_t = .{ .sp = alt.ptr, .flags = std.c.SS.DISABLE, .size = @intCast(alt.len) };
            _ = std.c.sigaltstack(&off, null);
        }
    } else if (is_linux) {
        var cur: linux.stack_t = undefined;
        if (linux.errno(linux.sigaltstack(null, &cur)) == .SUCCESS and @intFromPtr(cur.sp) == @intFromPtr(alt.ptr)) {
            const off: linux.stack_t = .{ .sp = alt.ptr, .flags = linux.SS.DISABLE, .size = alt.len };
            _ = linux.sigaltstack(&off, null);
        }
    }
}

extern "c" fn pthread_kill(t: std.c.pthread_t, sig: c_int) c_int;

var stop_installed = false;

/// The handler of `stop_signal`, once per process (the UI thread, before the first job thread).
pub fn installStop() void {
    if (stop_installed) return;
    if (is_darwin) {
        const act: std.c.Sigaction = .{
            .handler = .{ .sigaction = &darwin.onStop },
            .mask = std.mem.zeroes(std.c.sigset_t),
            .flags = std.c.SA.SIGINFO | std.c.SA.ONSTACK | std.c.SA.RESTART,
        };
        if (std.c.sigaction(@fromBackingInt(@intCast(stop_signal)), &act, null) != 0) return;
    } else if (is_linux) {
        const act: linux.Sigaction = .{
            .handler = .{ .sigaction = &onStop },
            .mask = linux.sigemptyset(),
            .flags = linux.SA.SIGINFO | linux.SA.ONSTACK | linux.SA.RESTART,
        };
        if (linux.errno(linux.sigaction(@fromBackingInt(@intCast(stop_signal)), &act, null)) != .SUCCESS) return;
    } else return;
    stop_installed = true;
}

/// Ask job thread `t` to leave its Roc code. The caller knows that `t` has not ended.
pub fn interrupt(t: ThreadId) void {
    if (is_windows) return windows.stop(t);
    if (!stop_installed) return;
    if (is_darwin) {
        _ = pthread_kill(t, stop_signal);
    } else if (is_linux) {
        _ = linux.tgkill(linux.getpid(), t, @fromBackingInt(@intCast(stop_signal)));
    }
}

/// In the stop handler: true when the interrupted code may be left now.
fn stopHere() bool {
    if (thread_hook == null or running == null) return false;
    if (in_host != 0) {
        stop_pending = true;
        return false;
    }
    return @atomicLoad(bool, &stoppable, .seq_cst);
}

fn onStop(_: linux.SIG, _: *const linux.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
    if (!stopHere()) return;
    redirect(@ptrCast(@alignCast(uctx_raw.?)), thread_top, @intFromPtr(&stopTrampoline));
}

fn stopTrampoline() callconv(.c) noreturn {
    abandon(.watchdog);
}

/// `leaveHost` of the last host frame after a stop came in host code.
fn stopNow() void {
    stop_pending = false;
    if (thread_hook == null or running == null) return;
    abandon(.watchdog);
}

/// Where a fault's trampoline runs: the job thread's abandon stack, or the UI thread's.
fn abandonTopHere() usize {
    return if (thread_top != 0) thread_top else abandonTop();
}

/// Called with the message before a fatal exit (batch 3C: the crash file, `applog.zig`).
pub var on_fatal: ?*const fn (msg: []const u8) void = null;

pub fn fatal(msg: []const u8) noreturn {
    if (on_fatal) |f| {
        on_fatal = null;
        f(msg);
    }
    writeErr("[host] FATAL: ");
    writeErr(msg);
    writeErr("\n");
    os.exitNow(3);
}

fn writeErr(s: []const u8) void {
    os.writeStderr(s);
}

// ---------------------------------------------------------------- SIGSEGV

/// Linux `ucontext_t` (x86_64, and aarch64 for Android): uc_flags, uc_link, uc_stack (24 bytes),
/// then the machine context. Only the prefix is declared. x86_64: gregs[23] (REG_RSP 15, REG_RIP 16).
const UContext = if (builtin.cpu.arch == .aarch64) extern struct {
    // aarch64: uc_sigmask is 128 bytes and mcontext is 16-aligned (offset 176): fault_address, regs[31], sp, pc.
    flags: u64,
    link: ?*anyopaque,
    stack: linux.stack_t,
    sigmask: [128]u8,
    mc_pad: [8]u8,
    fault_address: u64,
    regs: [31]u64,
    sp: u64,
    pc: u64,
} else extern struct {
    flags: u64,
    link: ?*anyopaque,
    stack: linux.stack_t,
    gregs: [23]u64,
};
comptime {
    if (builtin.cpu.arch == .aarch64 and builtin.os.tag == .linux and @offsetOf(UContext, "pc") != 440) @compileError("aarch64 ucontext layout");
}
const REG_RSP = 15;
const REG_RIP = 16;

/// Make `sigreturn` land in `pc` on the stack whose top is `top` (16-aligned).
fn redirect(uc: *UContext, top: usize, pc: usize) void {
    if (builtin.cpu.arch == .aarch64) {
        uc.sp = top;
        uc.pc = pc;
        uc.regs[29] = 0;
    } else {
        uc.gregs[REG_RSP] = top - 8; // as right after a call
        uc.gregs[REG_RIP] = pc;
    }
}
fn ucPc(uc: *UContext) u64 {
    return if (builtin.cpu.arch == .aarch64) uc.pc else uc.gregs[REG_RIP];
}

var altstack: [64 * 1024]u8 align(16) = undefined;
var abandon_stack: [64 * 1024]u8 align(16) = undefined;
var installed = false;

/// The SIGSEGV action before `install` (A6, ART coexistence): a fault that is not a guard hit
/// goes to it. In an Android app that is ART's sigchain handler (implicit null checks, stack
/// overflow of Java code), else the crash reporter (debuggerd), else `SIG_DFL`.
var prev_segv: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.DFL }, .mask = linux.sigemptyset(), .flags = 0 };

/// An alternate stack smaller than this is replaced (bionic gives each thread about 16 KiB).
const min_altstack: usize = 8 * 1024;

/// Install the handler on the calling (UI) thread, and an alternate stack when the thread has
/// none (bionic and ART already set one for each thread: it is kept).
pub fn install() void {
    if (installed) return;
    if (is_darwin) return darwin.install();
    if (is_windows) return windows.install();
    var cur: linux.stack_t = undefined;
    if (linux.errno(linux.sigaltstack(null, &cur)) != .SUCCESS) fatal("sigaltstack failed");
    if (cur.flags & linux.SS.DISABLE != 0 or cur.size < min_altstack) {
        const ss: linux.stack_t = .{ .sp = &altstack, .flags = 0, .size = altstack.len };
        if (linux.errno(linux.sigaltstack(&ss, null)) != .SUCCESS) fatal("sigaltstack failed");
    }
    const act: linux.Sigaction = .{
        .handler = .{ .sigaction = &onSegv },
        .mask = linux.sigemptyset(),
        .flags = linux.SA.SIGINFO | linux.SA.ONSTACK,
    };
    var old: linux.Sigaction = undefined;
    if (linux.errno(linux.sigaction(.SEGV, &act, &old)) != .SUCCESS) fatal("sigaction failed");
    if (old.handler.sigaction != &onSegv) prev_segv = old;
    installed = true;
}

/// Give a fault that is not a guard hit to the previous action. True when it took it.
fn chainSegv(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque) bool {
    const p = prev_segv;
    const raw = @intFromPtr(p.handler.handler);
    if (raw == @intFromPtr(linux.SIG.DFL) or raw == @intFromPtr(linux.SIG.IGN)) return false;
    if (p.flags & linux.SA.SIGINFO != 0) p.handler.sigaction.?(sig, info, uctx_raw) else p.handler.handler.?(sig);
    return true;
}

fn onSegv(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
    const addr = @intFromPtr(info.fields.sigfault.addr);
    const uc: *UContext = @ptrCast(@alignCast(uctx_raw.?));
    if (running) |s| {
        if (s.inGuard(addr)) {
            if (in_host != 0) fatal("stack overflow inside host code on a task (the canary should have caught it)");
            guard_hits += 1;
            redirect(uc, abandonTopHere(), @intFromPtr(&abandonTrampoline));
            return;
        }
    }
    // Not ours: the previous handler decides (ART resolves its own faults and returns).
    if (chainSegv(sig, info, uctx_raw)) return;
    var buf: [160]u8 = undefined;
    writeErr(std.fmt.bufPrint(&buf, "[host] SIGSEGV at 0x{x} (rip 0x{x}), not in a task's stack guard\n", .{ addr, ucPc(uc) }) catch "[host] SIGSEGV\n");
    const dfl: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.DFL }, .mask = linux.sigemptyset(), .flags = 0 };
    _ = linux.sigaction(.SEGV, &dfl, null);
}

fn abandonTrampoline() callconv(.c) noreturn {
    abandon(.guard_hit);
}

fn hostOverflowTrampoline() callconv(.c) noreturn {
    fatal("stack overflow inside host code on a task (the canary should have caught it)");
}

/// The top of the abandon stack, 16-aligned.
fn abandonTop() usize {
    return (@intFromPtr(&abandon_stack) + abandon_stack.len) & ~@as(usize, 15);
}

// ---------------------------------------------------------------- pure-loop stop (batch 3C)
//
// The busy detector (R15) acts at a host call, so Roc code that calls nothing
// (`while Bool.True {}` in a task) freezes the app with no message (phase 11 notes).
// With `--boink-check` (BOINK_CHECK=1) the real host arms a 1 s timer signal: when the
// same fiber has run for `limit_s` ticks with no hosted call, no fiber switch and no
// host code on it, the handler rewrites the saved context as the guard-hit path does
// and the task is abandoned as a crash (R14) with the reason `pure_loop`. Check runs
// only: a timer signal interrupts system calls of the other threads' code paths that
// do not retry, and an abandoned task leaks its Roc memory.

/// Hosted calls made on a task (the scheduler's `hostTick` counts them).
pub threadlocal var task_calls: u64 = 0;
threadlocal var fiber_entries: u64 = 0;
var alarm_tid: i32 = 0;
var alarm_limit: u32 = 5;
var alarm_ticks: u32 = 0;
var alarm_seen: [2]u64 = .{ 0, 0 };
var alarm_on = false;
/// Tasks stopped by it (for tests).
pub var pure_loop_stops: usize = 0;

/// Arm the pure-loop stop on the calling (UI) thread: a task that runs `limit_s`
/// seconds without a host call is abandoned.
pub fn startPureLoopStop(limit_s: u32) void {
    // Android: no SIGALRM on the UI thread of an ART app (its Looper and binder calls).
    if (!is_linux or builtin.abi.isAndroid()) return;
    if (alarm_on) return;
    install();
    alarm_tid = linux.gettid();
    alarm_limit = @max(limit_s, 1);
    alarm_ticks = 0;
    const act: linux.Sigaction = .{
        .handler = .{ .sigaction = &onAlarm },
        .mask = linux.sigemptyset(),
        .flags = linux.SA.SIGINFO | linux.SA.ONSTACK | linux.SA.RESTART,
    };
    if (linux.errno(linux.sigaction(.ALRM, &act, null)) != .SUCCESS) return;
    setTimer(1);
    alarm_on = true;
}

pub fn stopPureLoopStop() void {
    if (!is_linux) return;
    if (!alarm_on) return;
    setTimer(0);
    const ign: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.IGN }, .mask = linux.sigemptyset(), .flags = 0 };
    _ = linux.sigaction(.ALRM, &ign, null);
    alarm_on = false;
}

/// `struct sigevent` with SIGEV_THREAD_ID: the timer signal goes to one thread only,
/// so no other thread's system call is interrupted.
const SigEvent = extern struct { value: u64 = 0, signo: i32, notify: i32, tid: i32, pad: [44]u8 = @splat(0) };
var alarm_timer: i32 = -1;

/// A 1 s timer signal to the UI thread (`sec` 0: delete it).
fn setTimer(sec: i64) void {
    if (sec == 0) {
        if (alarm_timer >= 0) _ = linux.syscall1(.timer_delete, @as(usize, @intCast(alarm_timer)));
        alarm_timer = -1;
        return;
    }
    var ev: SigEvent = .{ .signo = @backingInt(linux.SIG.ALRM), .notify = 4, .tid = alarm_tid };
    var id: i32 = -1;
    if (linux.errno(linux.syscall3(.timer_create, @backingInt(linux.CLOCK.MONOTONIC), @intFromPtr(&ev), @intFromPtr(&id))) != .SUCCESS) return;
    alarm_timer = id;
    const spec: linux.itimerspec = .{ .it_interval = .{ .sec = sec, .nsec = 0 }, .it_value = .{ .sec = sec, .nsec = 0 } };
    _ = linux.syscall4(.timer_settime, @as(usize, @intCast(id)), 0, @intFromPtr(&spec), 0);
}

fn onAlarm(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
    _ = sig;
    _ = info;
    // A process-directed signal may land on any thread: hand it to the UI thread.
    if (linux.gettid() != alarm_tid) {
        _ = linux.tgkill(linux.getpid(), alarm_tid, .ALRM);
        return;
    }
    if (running == null or in_host != 0) {
        alarm_ticks = 0;
        return;
    }
    const now_seen: [2]u64 = .{ task_calls, fiber_entries };
    if (now_seen[0] != alarm_seen[0] or now_seen[1] != alarm_seen[1]) {
        alarm_seen = now_seen;
        alarm_ticks = 0;
        return;
    }
    alarm_ticks += 1;
    if (alarm_ticks < alarm_limit) return;
    alarm_ticks = 0;
    pure_loop_stops += 1;
    const uc: *UContext = @ptrCast(@alignCast(uctx_raw.?));
    const t = (@intFromPtr(&abandon_stack) + abandon_stack.len) & ~@as(usize, 15);
    redirect(uc, t, @intFromPtr(&pureLoopTrampoline));
}

fn pureLoopTrampoline() callconv(.c) noreturn {
    abandon(.pure_loop);
}

// ---------------------------------------------------------------- aarch64 macOS

const darwin = struct {
    /// `struct __darwin_ucontext` (arm64): only the pointer to the machine context.
    const DarwinUContext = extern struct {
        onstack: c_int,
        sigmask: u32,
        stack: std.c.stack_t,
        link: ?*anyopaque,
        mcsize: usize,
        mcontext: *DarwinMContext,
    };
    /// `struct __darwin_mcontext64` (arm64): the exception state, then the thread state
    /// (x0 to x28, fp, lr, sp, pc, cpsr). The NEON state after it is not declared.
    const DarwinMContext = extern struct {
        far: u64,
        esr: u32,
        exception: u32,
        x: [29]u64,
        fp: u64,
        lr: u64,
        sp: u64,
        pc: u64,
        cpsr: u32,
        pad: u32,
    };
    comptime {
        if (@offsetOf(DarwinUContext, "mcontext") != 48) @compileError("darwin ucontext layout");
        if (@offsetOf(DarwinMContext, "pc") != 272) @compileError("darwin mcontext64 layout");
    }

    fn install() void {
        const ss: std.c.stack_t = .{ .sp = &altstack, .flags = 0, .size = altstack.len };
        if (std.c.sigaltstack(&ss, null) != 0) fatal("sigaltstack failed");
        const act: std.c.Sigaction = .{
            .handler = .{ .sigaction = &onFault },
            .mask = std.mem.zeroes(std.c.sigset_t),
            .flags = std.c.SA.SIGINFO | std.c.SA.ONSTACK,
        };
        if (std.c.sigaction(.SEGV, &act, null) != 0) fatal("sigaction failed");
        if (std.c.sigaction(.BUS, &act, null) != 0) fatal("sigaction failed");
        installed = true;
    }

    fn onStop(_: std.c.SIG, _: *const std.c.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
        if (!stopHere()) return;
        const uc: *DarwinUContext = @ptrCast(@alignCast(uctx_raw.?));
        uc.mcontext.sp = thread_top;
        uc.mcontext.pc = @intFromPtr(&stopTrampoline);
    }

    fn onFault(sig: std.c.SIG, info: *const std.c.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
        const addr = @intFromPtr(info.addr);
        const uc: *DarwinUContext = @ptrCast(@alignCast(uctx_raw.?));
        if (running) |s| {
            if (s.inGuard(addr)) {
                if (in_host != 0) fatal("stack overflow inside host code on a task (the canary should have caught it)");
                guard_hits += 1;
                // aarch64: sp 16-aligned at a call; the trampoline never returns.
                uc.mcontext.sp = abandonTopHere();
                uc.mcontext.pc = @intFromPtr(&abandonTrampoline);
                return;
            }
        }
        var buf: [160]u8 = undefined;
        writeErr(std.fmt.bufPrint(&buf, "[host] {s} at 0x{x} (pc 0x{x}), not in a task's stack guard\n", .{ if (sig == .BUS) "SIGBUS" else "SIGSEGV", addr, uc.mcontext.pc }) catch "[host] fault\n");
        const dfl: std.c.Sigaction = .{ .handler = .{ .handler = std.c.SIG.DFL }, .mask = std.mem.zeroes(std.c.sigset_t), .flags = 0 };
        _ = std.c.sigaction(sig, &dfl, null);
    }
};

// ---------------------------------------------------------------- x86_64 Windows

pub const Verdict = enum { not_ours, abandon, fatal_in_host };

/// NTSTATUS codes of a stack overflow on a fiber: the kernel's, a fault in the guard, a guard page touch.
pub const status_stack_overflow: u32 = 0xC00000FD;
pub const status_access_violation: u32 = 0xC0000005;
pub const status_guard_page: u32 = 0x80000001;

/// What the Windows handler does with exception `code` at stack pointer `sp` (fault address
/// `addr` when the record has one) while `run` is the running fiber's stack. Pure: tested on every OS.
pub fn classifyWin(code: u32, sp: usize, addr: ?usize, run: ?fiber.Stack, host: u32) Verdict {
    const s = run orelse return .not_ours;
    if (code != status_stack_overflow and code != status_access_violation and code != status_guard_page) return .not_ours;
    const hit = s.inGuard(sp) or (if (addr) |a| s.inGuard(a) else false);
    if (!hit) return .not_ours;
    return if (host != 0) .fatal_in_host else .abandon;
}

const windows = struct {
    const w = std.os.windows;
    const EXCEPTION_CONTINUE_EXECUTION: c_long = -1;
    const EXCEPTION_CONTINUE_SEARCH: c_long = 0;
    /// Stack the kernel keeps free for the handler at an overflow (`SetThreadStackGuarantee`).
    const guarantee: u32 = 16 * 1024;
    extern "kernel32" fn SetThreadStackGuarantee(size: *u32) callconv(.winapi) w.BOOL;

    extern "kernel32" fn SuspendThread(thread: w.HANDLE) callconv(.winapi) u32;
    extern "kernel32" fn ResumeThread(thread: w.HANDLE) callconv(.winapi) u32;
    extern "kernel32" fn GetThreadContext(thread: w.HANDLE, context: *w.CONTEXT) callconv(.winapi) w.BOOL;
    extern "kernel32" fn SetThreadContext(thread: w.HANDLE, context: *const w.CONTEXT) callconv(.winapi) w.BOOL;
    extern "kernel32" fn OpenThread(access: u32, inherit: w.BOOL, id: u32) callconv(.winapi) ?w.HANDLE;
    extern "kernel32" fn GetCurrentThreadId() callconv(.winapi) u32;
    extern "kernel32" fn CloseHandle(h: w.HANDLE) callconv(.winapi) w.BOOL;

    /// A job thread for `stop`: its handle and its thread-local state (read and written only
    /// while the thread is suspended).
    pub const Target = struct {
        handle: ?w.HANDLE,
        running: *?fiber.Stack,
        in_host: *u32,
        stoppable: *bool,
        stop_pending: *bool,
    };

    fn adopt() Target {
        var g: u32 = guarantee;
        _ = SetThreadStackGuarantee(&g);
        // THREAD_SUSPEND_RESUME, THREAD_GET_CONTEXT, THREAD_SET_CONTEXT.
        thread_handle = OpenThread(0x0002 | 0x0008 | 0x0010, .FALSE, GetCurrentThreadId());
        return .{ .handle = thread_handle, .running = &running, .in_host = &in_host, .stoppable = &stoppable, .stop_pending = &stop_pending };
    }

    fn leave() void {
        if (thread_handle) |h| _ = CloseHandle(h);
        thread_handle = null;
    }

    /// What the signal does elsewhere: suspend the thread, and in Roc code of a job move it to
    /// `stopTrampoline` on its own stack below the interrupted frame (the TEB limits stay); in
    /// host code set `stop_pending`. Nothing is allocated while it is suspended (it may hold the
    /// heap lock), and `TerminateThread` is never used.
    fn stop(t: Target) void {
        const h = t.handle orelse return;
        if (SuspendThread(h) == std.math.maxInt(u32)) return;
        defer _ = ResumeThread(h);
        var ctx: w.CONTEXT = undefined;
        ctx.ContextFlags = 0x0010_0001; // CONTEXT_CONTROL (amd64); it also waits for the suspension.
        if (!GetThreadContext(h, &ctx).toBool()) return;
        if (t.running.* == null) return;
        if (t.in_host.* != 0) {
            t.stop_pending.* = true;
            return;
        }
        if (!@atomicLoad(bool, t.stoppable, .seq_cst)) return;
        ctx.Rsp = ((ctx.Rsp - 512) & ~@as(u64, 15)) - 8; // as right after a call
        ctx.Rip = @intFromPtr(&stopTrampoline);
        _ = SetThreadContext(h, &ctx);
    }

    fn install() void {
        var g: u32 = guarantee;
        _ = SetThreadStackGuarantee(&g);
        if (w.ntdll.RtlAddVectoredExceptionHandler(1, &onException) == null) fatal("AddVectoredExceptionHandler failed");
        installed = true;
    }

    fn onException(info: *w.EXCEPTION_POINTERS) callconv(.winapi) c_long {
        const rec = info.ExceptionRecord;
        const ctx = info.ContextRecord;
        const addr: ?usize = if (rec.NumberParameters >= 2) rec.ExceptionInformation[1] else null;
        const pc: usize = switch (classifyWin(rec.ExceptionCode, ctx.Rsp, addr, running, in_host)) {
            .not_ours => return EXCEPTION_CONTINUE_SEARCH,
            .abandon => blk: {
                guard_hits += 1;
                break :blk @intFromPtr(&abandonTrampoline);
            },
            .fatal_in_host => @intFromPtr(&hostOverflowTrampoline),
        };
        const top = abandonTopHere();
        const base = if (thread_top != 0) thread_base else @intFromPtr(&abandon_stack);
        ctx.Rsp = top - 8; // as right after a call
        ctx.Rip = pc;
        ctx.Rbp = 0;
        fiber.teb_stack.load(top, base, base);
        return EXCEPTION_CONTINUE_EXECUTION;
    }
};

// ---------------------------------------------------------------- tests (A5)

test "Windows fault verdict: only a stack fault in the running fiber's guard is ours; host code makes it fatal" {
    const s: fiber.Stack = .{ .base = @ptrFromInt(0x10000), .len = 0x20000, .guard = 0x4000 };
    const in_guard: usize = 0x12000;
    const in_stack: usize = 0x18000;
    const so = status_stack_overflow;
    try testing.expectEqual(Verdict.abandon, classifyWin(so, in_guard, null, s, 0));
    try testing.expectEqual(Verdict.abandon, classifyWin(status_access_violation, in_stack, in_guard, s, 0));
    try testing.expectEqual(Verdict.abandon, classifyWin(status_guard_page, in_stack, 0x10000, s, 0));
    try testing.expectEqual(Verdict.fatal_in_host, classifyWin(so, in_guard, in_guard, s, 1));
    try testing.expectEqual(Verdict.not_ours, classifyWin(so, in_guard, in_guard, null, 0));
    try testing.expectEqual(Verdict.not_ours, classifyWin(status_access_violation, in_stack, 0x8, s, 0));
    try testing.expectEqual(Verdict.not_ours, classifyWin(status_access_violation, in_stack, 0x14000, s, 0));
    try testing.expectEqual(Verdict.not_ours, classifyWin(0xC0000094, in_guard, in_guard, s, 0)); // integer divide by zero
    try testing.expectEqual(Verdict.not_ours, classifyWin(so, in_stack, null, s, 0));
}

const testing = std.testing;

test "ucontext offsets of sp and pc (Linux)" {
    if (!is_linux) return error.SkipZigTest;
    if (builtin.cpu.arch == .aarch64) {
        try testing.expectEqual(@as(usize, 432), @offsetOf(UContext, "sp"));
        try testing.expectEqual(@as(usize, 440), @offsetOf(UContext, "pc"));
        try testing.expectEqual(@as(usize, 29 * 8 + 184), @offsetOf(UContext, "regs") + 29 * 8);
    } else {
        try testing.expectEqual(@as(usize, 160), @offsetOf(UContext, "gregs") + REG_RSP * 8);
        try testing.expectEqual(@as(usize, 168), @offsetOf(UContext, "gregs") + REG_RIP * 8);
    }
}

test "redirect writes sp and pc where sigreturn reads them" {
    if (!is_linux) return error.SkipZigTest;
    var raw: [1024]u8 align(16) = @splat(0xAA);
    const uc: *UContext = @ptrCast(&raw);
    redirect(uc, 0x7000, 0x1234);
    const sp_off: usize = if (builtin.cpu.arch == .aarch64) 432 else 160;
    const pc_off: usize = sp_off + 8;
    // x86_64 pushes a return slot, aarch64 does not.
    const want_sp: u64 = if (builtin.cpu.arch == .aarch64) 0x7000 else 0x7000 - 8;
    try testing.expectEqual(want_sp, std.mem.readInt(u64, raw[sp_off..][0..8], .little));
    try testing.expectEqual(@as(u64, 0x1234), std.mem.readInt(u64, raw[pc_off..][0..8], .little));
    try testing.expectEqual(@as(u64, 0x1234), ucPc(uc));
    // The signal mask (aarch64 bug of A0) stays untouched.
    if (builtin.cpu.arch == .aarch64) for (raw[40..168]) |byte| try testing.expectEqual(@as(u8, 0xAA), byte);
}

var seen_sp: u64 = 0;
var seen_pc: u64 = 0;

fn probeHandler(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
    _ = sig;
    _ = info;
    const uc: *UContext = @ptrCast(@alignCast(uctx_raw.?));
    seen_pc = ucPc(uc);
    seen_sp = if (builtin.cpu.arch == .aarch64) uc.sp else uc.gregs[REG_RSP];
}

noinline fn raiseProbe() void {
    _ = linux.tgkill(linux.getpid(), linux.gettid(), .USR1);
}

test "the kernel's ucontext has sp and pc at the declared places" {
    if (!is_linux) return error.SkipZigTest;
    const act: linux.Sigaction = .{ .handler = .{ .sigaction = &probeHandler }, .mask = linux.sigemptyset(), .flags = linux.SA.SIGINFO };
    var old: linux.Sigaction = undefined;
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.sigaction(.USR1, &act, &old)));
    defer _ = linux.sigaction(.USR1, &old, null);
    var local: u64 = 0;
    std.mem.doNotOptimizeAway(&local);
    raiseProbe();
    // The interrupted sp is near this frame, the pc is in this binary's code (the syscall stub, near `raiseProbe`).
    const here = @intFromPtr(&local);
    try testing.expect(seen_sp > here - 16 * 1024 and seen_sp < here + 16 * 1024);
    const fpc = @intFromPtr(&raiseProbe);
    try testing.expect(seen_pc > fpc -| 16 * 1024 * 1024 and seen_pc < fpc +| 16 * 1024 * 1024);
}

// ---------------------------------------------------------------- tests (A6: ART coexistence)

var foreign_hits: usize = 0;
var foreign_page: []align(std.heap.page_size_min) u8 = &.{};

/// A handler that was there before `install` (as ART's sigchain): it resolves the fault and returns.
fn foreignHandler(sig: linux.SIG, info: *const linux.siginfo_t, uctx_raw: ?*anyopaque) callconv(.c) void {
    _ = sig;
    _ = info;
    _ = uctx_raw;
    foreign_hits += 1;
    _ = linux.mprotect(foreign_page.ptr, foreign_page.len, .{ .READ = true, .WRITE = true });
}

/// Run `body` with `install` done again over `act`; the SIGSEGV action, the alternate stack
/// and the guard's state are restored after.
fn withInstall(act: ?*const linux.Sigaction, ss: ?*const linux.stack_t, body: *const fn () anyerror!void) !void {
    var saved: linux.Sigaction = undefined;
    _ = linux.sigaction(.SEGV, null, &saved);
    var saved_ss: linux.stack_t = undefined;
    _ = linux.sigaltstack(null, &saved_ss);
    const was_installed = installed;
    const was_prev = prev_segv;
    defer {
        _ = linux.sigaction(.SEGV, &saved, null);
        _ = linux.sigaltstack(&saved_ss, null);
        installed = was_installed;
        prev_segv = was_prev;
    }
    if (act) |a| _ = linux.sigaction(.SEGV, a, null);
    if (ss) |x| _ = linux.sigaltstack(x, null);
    installed = false;
    install();
    try body();
}

fn faultTwice() anyerror!void {
    var now: linux.Sigaction = undefined;
    _ = linux.sigaction(.SEGV, null, &now);
    try testing.expect(now.handler.sigaction == &onSegv);
    const page = std.heap.pageSize();
    const m = linux.mmap(null, page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    try testing.expectEqual(linux.E.SUCCESS, linux.errno(m));
    foreign_page = @as([*]align(std.heap.page_size_min) u8, @ptrFromInt(m))[0..page];
    defer _ = linux.munmap(foreign_page.ptr, page);
    foreign_hits = 0;
    const p: *volatile u8 = @ptrCast(foreign_page.ptr);
    p.* = 7;
    try testing.expectEqual(@as(usize, 1), foreign_hits);
    try testing.expectEqual(@as(u8, 7), p.*);
    // The guard's handler stays in front, and the next fault chains again.
    _ = linux.sigaction(.SEGV, null, &now);
    try testing.expect(now.handler.sigaction == &onSegv);
    _ = linux.mprotect(foreign_page.ptr, page, .{});
    p.* = 8;
    try testing.expectEqual(@as(usize, 2), foreign_hits);
}

test "a fault outside a task's guard goes to the handler that was there before (ART's sigchain, debuggerd)" {
    if (!is_linux) return error.SkipZigTest;
    const act: linux.Sigaction = .{ .handler = .{ .sigaction = &foreignHandler }, .mask = linux.sigemptyset(), .flags = linux.SA.SIGINFO | linux.SA.ONSTACK };
    try withInstall(&act, null, &faultTwice);
}

var thread_altstack: [32 * 1024]u8 align(16) = undefined;

fn altstackKept() anyerror!void {
    var cur: linux.stack_t = undefined;
    _ = linux.sigaltstack(null, &cur);
    try testing.expectEqual(@intFromPtr(&thread_altstack), @intFromPtr(cur.sp));
    try testing.expectEqual(thread_altstack.len, cur.size);
}

test "install keeps the thread's alternate stack (bionic sets one for each thread; ART's handlers run on it)" {
    if (!is_linux) return error.SkipZigTest;
    const ss: linux.stack_t = .{ .sp = &thread_altstack, .flags = 0, .size = thread_altstack.len };
    try withInstall(null, &ss, &altstackKept);
}
