//! Stackful fibers for Roc tasks (docs/gpu/DESIGN.md 6.4), x86_64 Linux, aarch64 Linux (Android, A5) and aarch64 macOS.
//!
//! A fiber is a saved CPU context (`rsp`, `rbp`, `rip`; on aarch64 `sp`, `fp`, `pc`) plus
//! a stack. Only those three registers are saved by the switch: the asm of
//! `std.Io.fiber.contextSwitch` declares every other register clobbered (on aarch64
//! x19 to x28, lr and d8 to d15 included), so the compiler spills what it needs around
//! the call. The switch is the same code the standard library's evented I/O uses. Every switch
//! goes through the one `noinline` function `switchTo`: with an inlined switch LLVM
//! kept a pointer in `rsi` across it (round 1). A new fiber starts in the naked
//! trampoline `entry`, which calls the fiber's `start` function with the fiber; that
//! function must never return (it switches away for good when its work ends).
//!
//! Stacks are `mmap`ed `guard + size` bytes, `PROT_NONE`, `MAP_NORESERVE`; the top
//! `size` bytes are made read-write and the bottom `guard` bytes stay the guard. They
//! commit lazily. A `Pool` keeps up to `max_free` released stacks; a released stack
//! gives its pages back (`MADV_DONTNEED`) except the top `keep` bytes.
//!
//! This file knows nothing of Roc or of the scheduler.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;

const is_linux = builtin.os.tag == .linux;

comptime {
    const ok = (builtin.cpu.arch == .x86_64 and builtin.os.tag == .linux) or
        (builtin.cpu.arch == .aarch64 and (builtin.os.tag.isDarwin() or builtin.os.tag == .linux));
    if (!ok) @compileError("fiber.zig: x86_64 Linux, aarch64 Linux (Android) and aarch64 macOS only (Windows later: CreateFiber/SwitchToFiber)");
}

pub const Context = std.Io.fiber.Context;

const page = std.heap.page_size_min;

pub const Config = struct {
    /// Usable stack per fiber (the platform option `BOINK_TASK_STACK_MB`).
    stack_size: usize = 8 * 1024 * 1024,
    /// `PROT_NONE` bytes below the stack. Zig's compiler_rt and glibc do not probe
    /// their frames (up to 16 KiB seen), so keep it well above that.
    guard_size: usize = 256 * 1024,
    /// Released stacks kept for reuse.
    max_free: usize = 64,
    /// Bytes at the top of a released stack that stay committed (the hot part).
    keep: usize = 64 * 1024,
};

/// One mapping: `[base, base + guard)` is the guard, `[base + guard, base + len)` the stack.
pub const Stack = struct {
    base: [*]align(page) u8,
    len: usize,
    guard: usize,

    /// The lowest usable address (the top of the guard).
    pub fn limit(s: Stack) usize {
        return @intFromPtr(s.base) + s.guard;
    }
    /// One past the highest usable address.
    pub fn top(s: Stack) usize {
        return @intFromPtr(s.base) + s.len;
    }
    pub fn inGuard(s: Stack, addr: usize) bool {
        const lo = @intFromPtr(s.base);
        return addr >= lo and addr < lo + s.guard;
    }
    pub fn contains(s: Stack, addr: usize) bool {
        return addr >= @intFromPtr(s.base) and addr < s.top();
    }

    pub fn map(size: usize, guard: usize) error{OutOfMemory}!Stack {
        const sz = std.mem.alignForward(usize, size, page);
        const gd = std.mem.alignForward(usize, guard, page);
        const mem = std.posix.mmap(null, sz + gd, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .NORESERVE = true }, -1, 0) catch return error.OutOfMemory;
        const ok = if (is_linux)
            linux.errno(linux.mprotect(mem.ptr + gd, sz, .{ .READ = true, .WRITE = true })) == .SUCCESS
        else
            std.c.mprotect(@ptrCast(@alignCast(mem.ptr + gd)), sz, .{ .READ = true, .WRITE = true }) == 0;
        if (!ok) {
            std.posix.munmap(mem);
            return error.OutOfMemory;
        }
        return .{ .base = mem.ptr, .len = mem.len, .guard = gd };
    }
    pub fn unmap(s: Stack) void {
        std.posix.munmap(s.base[0..s.len]);
    }
    /// Give back every committed page below the top `keep` bytes.
    pub fn trim(s: Stack, keep: usize) void {
        const k = std.mem.alignForward(usize, keep, page);
        const usable = s.len - s.guard;
        if (usable <= k) return;
        if (is_linux) {
            _ = linux.madvise(s.base + s.guard, usable - k, linux.MADV.DONTNEED);
        } else {
            // Darwin: MADV_FREE lets the kernel reclaim the pages; MADV_DONTNEED does not.
            _ = std.c.madvise(@ptrCast(@alignCast(s.base + s.guard)), usable - k, std.c.MADV.FREE);
        }
    }
    /// Bytes of the stack that are resident (`mincore`), from the lowest resident
    /// page to the top: the deepest the fiber went since the last `trim`.
    pub fn residentDepth(s: Stack) usize {
        if (!is_linux) return 0;
        const usable = s.len - s.guard;
        const pages = usable / page;
        var vec: [4096]u8 = undefined;
        // Check in chunks of 4096 pages, from the bottom up.
        var done: usize = 0;
        while (done < pages) {
            const n = @min(pages - done, vec.len);
            if (linux.errno(linux.mincore(s.base + s.guard + done * page, n * page, &vec)) != .SUCCESS) return 0;
            for (vec[0..n], 0..) |v, i| if (v & 1 != 0) return (pages - done - i) * page;
            done += n;
        }
        return 0;
    }
};

pub const Pool = struct {
    cfg: Config,
    gpa: std.mem.Allocator,
    free: std.ArrayList(Stack) = .empty,
    /// Stacks handed out and not released.
    in_use: usize = 0,
    /// Every `mmap` so far (reuse does not count).
    mapped: usize = 0,

    pub fn init(gpa: std.mem.Allocator, cfg: Config) Pool {
        return .{ .cfg = cfg, .gpa = gpa };
    }

    pub fn acquire(p: *Pool) error{OutOfMemory}!Stack {
        const s = p.free.pop() orelse blk: {
            p.mapped += 1;
            break :blk try Stack.map(p.cfg.stack_size, p.cfg.guard_size);
        };
        p.in_use += 1;
        return s;
    }

    /// Never call it on the stack being released: release from the scheduler's stack.
    pub fn release(p: *Pool, s: Stack) void {
        p.in_use -= 1;
        if (p.free.items.len < p.cfg.max_free) {
            s.trim(p.cfg.keep);
            p.free.append(p.gpa, s) catch return s.unmap();
        } else s.unmap();
    }

    pub fn deinit(p: *Pool) void {
        for (p.free.items) |s| s.unmap();
        p.free.deinit(p.gpa);
        p.* = undefined;
    }
};

pub const Fiber = struct {
    ctx: Context = undefined,
    stack: Stack,
    /// Runs on the fiber; must switch away for good instead of returning.
    start: *const fn (*Fiber) noreturn,

    /// Make `f` ready to run `start(f)` from the top of `stack` at the next `switchTo`
    /// into `f.ctx`. A stack may be prepared again once its fiber has switched away
    /// for good.
    pub fn prepare(f: *Fiber, stack: Stack, start: *const fn (*Fiber) noreturn) void {
        f.stack = stack;
        f.start = start;
        const t = (stack.top() - 16) & ~@as(usize, 15);
        @as(**Fiber, @ptrFromInt(t)).* = f;
        switch (builtin.cpu.arch) {
            // [t] holds the fiber pointer, [t - 8] a zero return address (ends backtraces).
            // rsp = t - 8 is 8 mod 16, as right after a `call`.
            .x86_64 => {
                @as(*usize, @ptrFromInt(t - 8)).* = 0;
                f.ctx = .{ .rsp = t - 8, .rbp = 0, .rip = @intFromPtr(&entry) };
            },
            // [t] holds the fiber pointer; sp = t is 16-aligned as aarch64 requires; `entry`
            // zeroes lr (ends backtraces).
            .aarch64 => f.ctx = .{ .sp = t, .fp = 0, .pc = @intFromPtr(&entry) },
            else => unreachable,
        }
    }
};

/// Save the running context into `from` and continue `to`. Returns when something
/// switches back into `from`.
pub noinline fn switchTo(from: *Context, to: *Context) void {
    const s: std.Io.fiber.Switch = .{ .old = from, .new = to };
    _ = switch (builtin.cpu.arch) {
        .aarch64 => contextSwitchBti(&s),
        else => std.Io.fiber.contextSwitch(&s),
    };
}

// As `std.Io.fiber.contextSwitch` on aarch64, but `br x16` (the compiler's `bti c` at `entry` accepts only x16/x17) and a `bti j` (hint #36) at the return label.
inline fn contextSwitchBti(s: *const std.Io.fiber.Switch) *const std.Io.fiber.Switch {
    return asm volatile (
        \\ ldp x0, x2, [x1]
        \\ ldr x16, [x2, #16]
        \\ mov x4, sp
        \\ stp x4, fp, [x0]
        \\ adr x5, 0f
        \\ ldp x4, fp, [x2]
        \\ str x5, [x0, #16]
        \\ mov sp, x4
        \\ br x16
        \\0:
        \\ hint #36
        : [received_message] "={x1}" (-> *const std.Io.fiber.Switch),
        : [message_to_send] "{x1}" (s),
        : .{
          .x0 = true, .x1 = true, .x2 = true, .x3 = true, .x4 = true, .x5 = true, .x6 = true, .x7 = true,
          .x8 = true, .x9 = true, .x10 = true, .x11 = true, .x12 = true, .x13 = true, .x14 = true, .x15 = true,
          .x16 = true, .x17 = true, .x19 = true, .x20 = true, .x21 = true, .x22 = true, .x23 = true, .x24 = true,
          .x25 = true, .x26 = true, .x27 = true, .x28 = true, .x30 = true,
          .z0 = true, .z1 = true, .z2 = true, .z3 = true, .z4 = true, .z5 = true, .z6 = true, .z7 = true,
          .z8 = true, .z9 = true, .z10 = true, .z11 = true, .z12 = true, .z13 = true, .z14 = true, .z15 = true,
          .z16 = true, .z17 = true, .z18 = true, .z19 = true, .z20 = true, .z21 = true, .z22 = true, .z23 = true,
          .z24 = true, .z25 = true, .z26 = true, .z27 = true, .z28 = true, .z29 = true, .z30 = true, .z31 = true,
          .p0 = true, .p1 = true, .p2 = true, .p3 = true, .p4 = true, .p5 = true, .p6 = true, .p7 = true,
          .p8 = true, .p9 = true, .p10 = true, .p11 = true, .p12 = true, .p13 = true, .p14 = true, .p15 = true,
          .fpcr = true, .fpsr = true, .ffr = true, .memory = true,
        });
}

/// The first instruction of every fiber: pass the address of the fiber slot to `begin`.
fn entry() callconv(.naked) noreturn {
    switch (builtin.cpu.arch) {
        .x86_64 => asm volatile (
            \\ leaq 8(%%rsp), %%rdi
            \\ jmp %[begin:P]
            :
            : [begin] "X" (&begin),
        ),
        .aarch64 => asm volatile (
            \\ mov x0, sp
            \\ mov x30, xzr
            \\ b %[begin]
            :
            : [begin] "X" (&begin),
        ),
        else => unreachable,
    }
}

fn begin(slot: *const *Fiber) callconv(.c) noreturn {
    const f = slot.*;
    f.start(f);
}

pub inline fn stackPointer() usize {
    return switch (builtin.cpu.arch) {
        .x86_64 => asm volatile ("movq %%rsp, %[r]"
            : [r] "=r" (-> usize),
        ),
        .aarch64 => asm volatile ("mov %[r], sp"
            : [r] "=r" (-> usize),
        ),
        else => unreachable,
    };
}

// ---------------------------------------------------------------- tests

const testing = std.testing;

const Ping = struct {
    main: Context = undefined,
    f: Fiber = undefined,
    log: [64]u8 = undefined,
    n: usize = 0,
    deep_ok: bool = false,

    fn put(p: *Ping, c: u8) void {
        p.log[p.n] = c;
        p.n += 1;
    }
    fn yield(p: *Ping) void {
        switchTo(&p.f.ctx, &p.main);
    }
};
var ping: Ping = .{};

/// Switches out from several call sites in one function, with live locals across
/// each switch, and from a nested call.
fn pingBody(f: *Fiber) noreturn {
    const p: *Ping = @fieldParentPtr("f", f);
    var a: u64 = 7;
    var buf: [3]u64 = .{ 1, 2, 3 };
    p.put('a');
    p.yield();
    a *%= 3;
    buf[1] += a;
    p.put('b');
    p.yield();
    nested(p, &buf);
    p.put(if (a == 21 and buf[1] == 23 and buf[2] == 4) 'c' else 'X');
    // A deep frame chain on the fiber stack (about 1 MiB in Debug).
    p.deep_ok = recurse(2000, p) == 2000 * 2001 / 2;
    p.put('d');
    p.yield();
    unreachable; // never resumed again
}

noinline fn nested(p: *Ping, buf: *[3]u64) void {
    var local: u64 = buf[2];
    p.yield();
    local += 1;
    buf[2] = local;
}

noinline fn recurse(n: u64, p: *Ping) u64 {
    var pad: [64]u64 = undefined;
    pad[n % 64] = n;
    if (n == 0) return 0;
    if (n == 1000) p.yield();
    std.mem.doNotOptimizeAway(&pad);
    return pad[n % 64] + recurse(n - 1, p);
}

test "switch from several call sites in one function" {
    var pool = Pool.init(testing.allocator, .{ .stack_size = 4 * 1024 * 1024, .guard_size = 64 * 1024 });
    defer pool.deinit();
    const s = try pool.acquire();
    ping = .{};
    ping.f.prepare(s, &pingBody);
    var resumes: usize = 0;
    while (ping.n == 0 or ping.log[ping.n - 1] != 'd') : (resumes += 1) {
        if (resumes > 10) return error.TooManyResumes;
        switchTo(&ping.main, &ping.f.ctx);
    }
    try testing.expectEqualStrings("abcd", ping.log[0..ping.n]);
    try testing.expect(ping.deep_ok);
    try testing.expectEqual(@as(usize, 5), resumes);
    if (is_linux) try testing.expect(s.residentDepth() > 64 * 1024);
    pool.release(s);
    try testing.expectEqual(@as(usize, 0), pool.in_use);
}

const Counter = struct {
    main: *Context,
    f: Fiber = undefined,
    turns: u64 = 0,
    sum: u64 = 0,
};

fn counterBody(f: *Fiber) noreturn {
    const c: *Counter = @fieldParentPtr("f", f);
    var i: u64 = 0;
    while (true) : (i += 1) {
        c.turns += 1;
        c.sum +%= i;
        switchTo(&c.f.ctx, c.main);
    }
}

test "many fibers interleave; the pool reuses stacks" {
    var pool = Pool.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 16 * 1024, .max_free = 4 });
    defer pool.deinit();
    var main: Context = undefined;
    var cs: [16]Counter = undefined;
    for (&cs) |*c| {
        c.* = .{ .main = &main };
        c.f.prepare(try pool.acquire(), &counterBody);
    }
    for (0..100) |_| for (&cs) |*c| switchTo(&main, &c.f.ctx);
    for (&cs) |*c| {
        try testing.expectEqual(@as(u64, 100), c.turns);
        try testing.expectEqual(@as(u64, 99 * 100 / 2), c.sum);
        pool.release(c.f.stack);
    }
    try testing.expectEqual(@as(usize, 4), pool.free.items.len);
    const again = try pool.acquire();
    try testing.expectEqual(@as(usize, 16), pool.mapped);
    pool.release(again);
}

test "stack geometry" {
    const s = try Stack.map(100 * 1024, 5000);
    defer s.unmap();
    try testing.expectEqual(@as(usize, 8192), s.guard);
    try testing.expect(s.inGuard(@intFromPtr(s.base)));
    try testing.expect(!s.inGuard(s.limit()));
    try testing.expectEqual(s.limit() + 100 * 1024, s.top());
}
