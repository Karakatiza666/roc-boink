//! Stackful fibers for Roc tasks (docs/gpu/DESIGN.md 6.4), x86_64 Linux, aarch64 Linux (Android, A5), aarch64 macOS and x86_64 Windows.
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
//! **x86_64 Windows** (docs/DVUI_PARITY_DESIGN.md 8.2): the same switch (its clobber list also
//! makes the compiler keep the Windows callee-saved rsi, rdi and xmm6 to xmm15), plus the
//! thread's stack bounds in the TEB (`StackBase`, `StackLimit`, `DeallocationStack`), which
//! `switchTo` saves and loads as `SwitchToFiber` does. A stack is reserved, its top `win_commit`
//! bytes committed read-write and the page below them `PAGE_GUARD`: as on a thread stack, the
//! kernel moves that page down on each touch and raises `STATUS_STACK_OVERFLOW` near the
//! bottom of the guard (`guard.zig` handles it). `trim` asks for the protection of that page
//! (one `VirtualQuery`); only when the fiber went below it does it decommit and arm the stack
//! again. A decommit and a commit of the whole stack at each release cost about 40 us a task.
//! `entry` passes the slot in `rcx` and leaves the 32-byte home area of `begin` free.
//!
//! This file knows nothing of Roc or of the scheduler.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;

const is_linux = builtin.os.tag == .linux;
const is_windows = builtin.os.tag == .windows;
const win = std.os.windows;

comptime {
    const ok = (builtin.cpu.arch == .x86_64 and (builtin.os.tag == .linux or is_windows)) or
        (builtin.cpu.arch == .aarch64 and (builtin.os.tag.isDarwin() or builtin.os.tag == .linux));
    if (!ok) @compileError("fiber.zig: x86_64 Linux and Windows, aarch64 Linux (Android) and aarch64 macOS only");
}

/// A saved context. Windows: `std.Io.fiber.Context` (same offsets) plus the TEB stack bounds.
pub const Context = if (is_windows) WinContext else std.Io.fiber.Context;

pub const WinContext = extern struct {
    rsp: u64,
    rbp: u64,
    rip: u64,
    stack_base: usize = 0,
    stack_limit: usize = 0,
    dealloc: usize = 0,
};

/// The stack bounds of the running thread in its TEB (x64 offsets: `NtTib.StackBase`,
/// `NtTib.StackLimit`, `DeallocationStack`).
pub const teb_stack = struct {
    pub const base_off = 0x08;
    pub const limit_off = 0x10;
    pub const dealloc_off = 0x1478;
    fn slot(off: usize) *usize {
        return @ptrFromInt(@intFromPtr(win.teb()) + off);
    }
    pub fn save(c: *WinContext) void {
        c.stack_base = slot(base_off).*;
        c.stack_limit = slot(limit_off).*;
        c.dealloc = slot(dealloc_off).*;
    }
    pub fn load(base: usize, limit: usize, dealloc: usize) void {
        slot(base_off).* = base;
        slot(limit_off).* = limit;
        slot(dealloc_off).* = dealloc;
    }
};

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
        if (is_windows) return winMap(sz, gd);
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
        if (is_windows) {
            var addr: ?*anyopaque = s.base;
            var len: usize = 0;
            _ = win.ntdll.NtFreeVirtualMemory(win.current_process, @ptrCast(&addr), &len, .{ .RELEASE = true });
            return;
        }
        std.posix.munmap(s.base[0..s.len]);
    }

    fn winMap(sz: usize, gd: usize) error{OutOfMemory}!Stack {
        var addr: ?*anyopaque = null;
        var len: usize = sz + gd;
        if (win.ntdll.NtAllocateVirtualMemory(win.current_process, @ptrCast(&addr), 0, &len, .{ .RESERVE = true }, .{ .NOACCESS = true }) != .SUCCESS)
            return error.OutOfMemory;
        const s: Stack = .{ .base = @ptrCast(@alignCast(addr.?)), .len = sz + gd, .guard = gd };
        const w = winLayout(s.top(), sz, gd);
        winCommit(w.rw_lo, s.top() - w.rw_lo, .{ .READWRITE = true }) catch {
            s.unmap();
            return error.OutOfMemory;
        };
        if (w.guard_page) |g| winCommit(g, page, .{ .READWRITE = true, .GUARD = true }) catch {
            s.unmap();
            return error.OutOfMemory;
        };
        return s;
    }

    /// The lowest committed byte of a Windows stack (`StackLimit` of a fresh fiber).
    pub fn winLow(s: Stack) usize {
        return winLayout(s.top(), s.len - s.guard, s.guard).rw_lo;
    }

    fn winCommit(at: usize, n: usize, prot: win.PAGE) error{OutOfMemory}!void {
        var addr: ?*anyopaque = @ptrFromInt(at);
        var len = n;
        if (win.ntdll.NtAllocateVirtualMemory(win.current_process, @ptrCast(&addr), 0, &len, .{ .COMMIT = true }, prot) != .SUCCESS)
            return error.OutOfMemory;
    }
    /// Give back every committed page below the top `keep` bytes.
    pub fn trim(s: Stack, keep: usize) void {
        const k = std.mem.alignForward(usize, keep, page);
        const usable = s.len - s.guard;
        if (is_windows) {
            // `keep` is `win_commit` here. The guard page still armed: the fiber stayed above it, nothing to give back.
            const w = winLayout(s.top(), usable, s.guard);
            const g = w.guard_page orelse return;
            var prot: win.PAGE = .{};
            if (winQueryProt(g, &prot) and prot.GUARD) return;
            var addr: ?*anyopaque = s.base;
            var len = w.rw_lo - @intFromPtr(s.base);
            _ = win.ntdll.NtFreeVirtualMemory(win.current_process, @ptrCast(&addr), &len, .{ .DECOMMIT = true });
            winCommit(g, page, .{ .READWRITE = true, .GUARD = true }) catch {};
            return;
        }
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
        switch (builtin.cpu.arch) {
            // [rsp] a zero return address (ends backtraces), [slot] the fiber pointer.
            .x86_64 => {
                const e = entryFrame(stack.top(), is_windows);
                @as(**Fiber, @ptrFromInt(e.slot)).* = f;
                @as(*usize, @ptrFromInt(e.rsp)).* = 0;
                f.ctx = .{ .rsp = e.rsp, .rbp = 0, .rip = @intFromPtr(&entry) };
                if (is_windows) {
                    f.ctx.stack_base = stack.top();
                    f.ctx.stack_limit = stack.winLow();
                    f.ctx.dealloc = @intFromPtr(stack.base);
                }
            },
            // [t] holds the fiber pointer; sp = t is 16-aligned as aarch64 requires; `entry`
            // zeroes lr (ends backtraces).
            .aarch64 => {
                const t = (stack.top() - 16) & ~@as(usize, 15);
                @as(**Fiber, @ptrFromInt(t)).* = f;
                f.ctx = .{ .sp = t, .fp = 0, .pc = @intFromPtr(&entry) };
            },
            else => unreachable,
        }
    }
};

/// Windows: bytes committed at the top of a stack when it is mapped and after a `trim` (`Config.keep`).
pub const win_commit: usize = 64 * 1024;

/// Windows stack layout: `[rw_lo, top)` committed read-write, the `PAGE_GUARD` page right below
/// it (none when the stack and its guard are all committed).
pub fn winLayout(top: usize, usable: usize, guard: usize) struct { rw_lo: usize, guard_page: ?usize } {
    const rw_lo = top - @min(win_commit, usable);
    return .{ .rw_lo = rw_lo, .guard_page = if (rw_lo - page >= top - usable - guard) rw_lo - page else null };
}

/// Windows: the protection of the page at `addr` (false when the query fails).
fn winQueryProt(addr: usize, out: *win.PAGE) bool {
    const Info = extern struct { base: usize, alloc_base: usize, alloc_prot: u32, partition: u16, size: usize, state: u32, protect: win.PAGE, type: u32 };
    const Q = struct {
        extern "kernel32" fn VirtualQuery(addr: usize, info: *Info, len: usize) callconv(.winapi) usize;
    };
    var info: Info = undefined;
    if (Q.VirtualQuery(addr, &info, @sizeOf(Info)) == 0) return false;
    out.* = info.protect;
    return true;
}

/// x86_64: where `entry` starts (`rsp`, 8 mod 16 as right after a `call`) and the fiber slot.
/// Windows: the slot is above the 32-byte home area that `begin` may write at `rsp + 8`.
pub fn entryFrame(top: usize, windows: bool) struct { rsp: usize, slot: usize } {
    if (windows) {
        const t = (top - 64) & ~@as(usize, 15);
        return .{ .rsp = t - 8, .slot = t + 32 };
    }
    const t = (top - 16) & ~@as(usize, 15);
    return .{ .rsp = t - 8, .slot = t };
}

/// `slot - rsp` of `entryFrame`, as `entry`'s `leaq` reads it.
const entry_slot_off = if (is_windows) "40" else "8";

/// Save the running context into `from` and continue `to`. Returns when something
/// switches back into `from`.
pub noinline fn switchTo(from: *Context, to: *Context) void {
    if (is_windows) {
        teb_stack.save(from);
        teb_stack.load(to.stack_base, to.stack_limit, to.dealloc);
    }
    const s: std.Io.fiber.Switch = .{ .old = @ptrCast(from), .new = @ptrCast(to) };
    _ = switch (builtin.cpu.arch) {
        .aarch64 => contextSwitchBti(&s),
        // (Zig's own x86_64 backend, Debug on Linux, has no xmm operands in asm; Linux does not need them kept.)
        .x86_64 => if (comptime xmm_asm) contextSwitchXmm(&s) else std.Io.fiber.contextSwitch(&s),
        else => std.Io.fiber.contextSwitch(&s),
    };
}

const xmm_asm = builtin.zig_backend == .stage2_llvm;

// As `std.Io.fiber.contextSwitch` on x86_64, and xmm6 to xmm15 kept on the stack of the context that leaves (Windows: callee-saved, and the clobber list does not save them).
// The 160 bytes go below the 128-byte red zone (SysV), where the compiler may keep `s`.
inline fn contextSwitchXmm(s: *const std.Io.fiber.Switch) *const std.Io.fiber.Switch {
    return asm volatile (
        \\ subq $288, %%rsp
        \\ movdqu %%xmm6, 0(%%rsp)
        \\ movdqu %%xmm7, 16(%%rsp)
        \\ movdqu %%xmm8, 32(%%rsp)
        \\ movdqu %%xmm9, 48(%%rsp)
        \\ movdqu %%xmm10, 64(%%rsp)
        \\ movdqu %%xmm11, 80(%%rsp)
        \\ movdqu %%xmm12, 96(%%rsp)
        \\ movdqu %%xmm13, 112(%%rsp)
        \\ movdqu %%xmm14, 128(%%rsp)
        \\ movdqu %%xmm15, 144(%%rsp)
        \\ movq 0(%%rsi), %%rax
        \\ movq 8(%%rsi), %%rcx
        \\ leaq 0f(%%rip), %%rdx
        \\ movq %%rsp, 0(%%rax)
        \\ movq %%rbp, 8(%%rax)
        \\ movq %%rdx, 16(%%rax)
        \\ movq 0(%%rcx), %%rsp
        \\ movq 8(%%rcx), %%rbp
        \\ jmpq *16(%%rcx)
        \\0:
        \\ movdqu 0(%%rsp), %%xmm6
        \\ movdqu 16(%%rsp), %%xmm7
        \\ movdqu 32(%%rsp), %%xmm8
        \\ movdqu 48(%%rsp), %%xmm9
        \\ movdqu 64(%%rsp), %%xmm10
        \\ movdqu 80(%%rsp), %%xmm11
        \\ movdqu 96(%%rsp), %%xmm12
        \\ movdqu 112(%%rsp), %%xmm13
        \\ movdqu 128(%%rsp), %%xmm14
        \\ movdqu 144(%%rsp), %%xmm15
        \\ addq $288, %%rsp
        : [received_message] "={rsi}" (-> *const std.Io.fiber.Switch),
        : [message_to_send] "{rsi}" (s),
        : .{
          .rax = true,
          .rcx = true,
          .rdx = true,
          .rbx = true,
          .rsi = true,
          .rdi = true,
          .r8 = true,
          .r9 = true,
          .r10 = true,
          .r11 = true,
          .r12 = true,
          .r13 = true,
          .r14 = true,
          .r15 = true,
          .mm0 = true,
          .mm1 = true,
          .mm2 = true,
          .mm3 = true,
          .mm4 = true,
          .mm5 = true,
          .mm6 = true,
          .mm7 = true,
          .zmm0 = true,
          .zmm1 = true,
          .zmm2 = true,
          .zmm3 = true,
          .zmm4 = true,
          .zmm5 = true,
          .zmm6 = true,
          .zmm7 = true,
          .zmm8 = true,
          .zmm9 = true,
          .zmm10 = true,
          .zmm11 = true,
          .zmm12 = true,
          .zmm13 = true,
          .zmm14 = true,
          .zmm15 = true,
          .zmm16 = true,
          .zmm17 = true,
          .zmm18 = true,
          .zmm19 = true,
          .zmm20 = true,
          .zmm21 = true,
          .zmm22 = true,
          .zmm23 = true,
          .zmm24 = true,
          .zmm25 = true,
          .zmm26 = true,
          .zmm27 = true,
          .zmm28 = true,
          .zmm29 = true,
          .zmm30 = true,
          .zmm31 = true,
          .fpsr = true,
          .fpcr = true,
          .mxcsr = true,
          .rflags = true,
          .dirflag = true,
          .memory = true,
        });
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
          .x0 = true,
          .x1 = true,
          .x2 = true,
          .x3 = true,
          .x4 = true,
          .x5 = true,
          .x6 = true,
          .x7 = true,
          .x8 = true,
          .x9 = true,
          .x10 = true,
          .x11 = true,
          .x12 = true,
          .x13 = true,
          .x14 = true,
          .x15 = true,
          .x16 = true,
          .x17 = true,
          .x19 = true,
          .x20 = true,
          .x21 = true,
          .x22 = true,
          .x23 = true,
          .x24 = true,
          .x25 = true,
          .x26 = true,
          .x27 = true,
          .x28 = true,
          .x30 = true,
          .z0 = true,
          .z1 = true,
          .z2 = true,
          .z3 = true,
          .z4 = true,
          .z5 = true,
          .z6 = true,
          .z7 = true,
          .z8 = true,
          .z9 = true,
          .z10 = true,
          .z11 = true,
          .z12 = true,
          .z13 = true,
          .z14 = true,
          .z15 = true,
          .z16 = true,
          .z17 = true,
          .z18 = true,
          .z19 = true,
          .z20 = true,
          .z21 = true,
          .z22 = true,
          .z23 = true,
          .z24 = true,
          .z25 = true,
          .z26 = true,
          .z27 = true,
          .z28 = true,
          .z29 = true,
          .z30 = true,
          .z31 = true,
          .p0 = true,
          .p1 = true,
          .p2 = true,
          .p3 = true,
          .p4 = true,
          .p5 = true,
          .p6 = true,
          .p7 = true,
          .p8 = true,
          .p9 = true,
          .p10 = true,
          .p11 = true,
          .p12 = true,
          .p13 = true,
          .p14 = true,
          .p15 = true,
          .fpcr = true,
          .fpsr = true,
          .ffr = true,
          .memory = true,
        });
}

/// The first instruction of every fiber: pass the address of the fiber slot to `begin`.
fn entry() callconv(.naked) noreturn {
    switch (builtin.cpu.arch) {
        .x86_64 => asm volatile ("leaq " ++ entry_slot_off ++ "(%%rsp), " ++ (if (is_windows) "%%rcx" else "%%rdi") ++ "\n" ++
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

const XmmProbe = struct {
    main: Context = undefined,
    f: Fiber = undefined,
};
var xmm_probe: XmmProbe = .{};

/// Writes zeros into xmm6 to xmm15 (as Roc code on another fiber may), then switches back.
fn xmmBody(f: *Fiber) noreturn {
    const p: *XmmProbe = @fieldParentPtr("f", f);
    while (true) {
        asm volatile (
            \\ pxor %%xmm6, %%xmm6
            \\ pxor %%xmm7, %%xmm7
            \\ pxor %%xmm8, %%xmm8
            \\ pxor %%xmm9, %%xmm9
            \\ pxor %%xmm10, %%xmm10
            \\ pxor %%xmm11, %%xmm11
            \\ pxor %%xmm12, %%xmm12
            \\ pxor %%xmm13, %%xmm13
            \\ pxor %%xmm14, %%xmm14
            \\ pxor %%xmm15, %%xmm15
            ::: .{ .xmm6 = true, .xmm7 = true, .xmm8 = true, .xmm9 = true, .xmm10 = true, .xmm11 = true, .xmm12 = true, .xmm13 = true, .xmm14 = true, .xmm15 = true });
        switchTo(&p.f.ctx, &p.main);
    }
}

test "x86_64: xmm6 to xmm15 have their values again after a switch away and back (Windows keeps them across a call)" {
    if (builtin.cpu.arch != .x86_64 or !xmm_asm) return error.SkipZigTest;
    var pool = Pool.init(testing.allocator, .{ .stack_size = 256 * 1024, .guard_size = 16 * 1024 });
    defer pool.deinit();
    xmm_probe = .{};
    xmm_probe.f.prepare(try pool.acquire(), &xmmBody);
    var in: [10][16]u8 = undefined;
    for (&in, 0..) |*v, k| @memset(v, @intCast(0x40 + k));
    var out: [10][16]u8 = @splat(@splat(0));
    // The caller's xmm6 to xmm15 (Windows: callee-saved, so this test gives them back).
    var keep: [10][16]u8 = undefined;
    // Set the registers, switch out and back, read them: no code of this function in between.
    asm volatile (
        \\ movdqu %%xmm6, 0(%[k])
        \\ movdqu %%xmm7, 16(%[k])
        \\ movdqu %%xmm8, 32(%[k])
        \\ movdqu %%xmm9, 48(%[k])
        \\ movdqu %%xmm10, 64(%[k])
        \\ movdqu %%xmm11, 80(%[k])
        \\ movdqu %%xmm12, 96(%[k])
        \\ movdqu %%xmm13, 112(%[k])
        \\ movdqu %%xmm14, 128(%[k])
        \\ movdqu %%xmm15, 144(%[k])
        \\ movdqu 0(%[p]), %%xmm6
        \\ movdqu 16(%[p]), %%xmm7
        \\ movdqu 32(%[p]), %%xmm8
        \\ movdqu 48(%[p]), %%xmm9
        \\ movdqu 64(%[p]), %%xmm10
        \\ movdqu 80(%[p]), %%xmm11
        \\ movdqu 96(%[p]), %%xmm12
        \\ movdqu 112(%[p]), %%xmm13
        \\ movdqu 128(%[p]), %%xmm14
        \\ movdqu 144(%[p]), %%xmm15
        :
        : [p] "r" (&in),
          [k] "r" (&keep),
        : .{ .memory = true });
    switchTo(&xmm_probe.main, &xmm_probe.f.ctx);
    asm volatile (
        \\ movdqu %%xmm6, 0(%[p])
        \\ movdqu %%xmm7, 16(%[p])
        \\ movdqu %%xmm8, 32(%[p])
        \\ movdqu %%xmm9, 48(%[p])
        \\ movdqu %%xmm10, 64(%[p])
        \\ movdqu %%xmm11, 80(%[p])
        \\ movdqu %%xmm12, 96(%[p])
        \\ movdqu %%xmm13, 112(%[p])
        \\ movdqu %%xmm14, 128(%[p])
        \\ movdqu %%xmm15, 144(%[p])
        \\ movdqu 0(%[k]), %%xmm6
        \\ movdqu 16(%[k]), %%xmm7
        \\ movdqu 32(%[k]), %%xmm8
        \\ movdqu 48(%[k]), %%xmm9
        \\ movdqu 64(%[k]), %%xmm10
        \\ movdqu 80(%[k]), %%xmm11
        \\ movdqu 96(%[k]), %%xmm12
        \\ movdqu 112(%[k]), %%xmm13
        \\ movdqu 128(%[k]), %%xmm14
        \\ movdqu 144(%[k]), %%xmm15
        :
        : [p] "r" (&out),
          [k] "r" (&keep),
        : .{ .memory = true });
    for (in, out) |a, b| try testing.expectEqualSlices(u8, &a, &b);
    pool.release(xmm_probe.f.stack);
}

test "stack geometry: the stack and the guard are whole pages (4 KiB, 16 KiB on macOS arm64)" {
    const s = try Stack.map(100 * 1024, 5000);
    defer s.unmap();
    try testing.expectEqual(std.mem.alignForward(usize, 5000, page), s.guard);
    try testing.expect(s.guard >= 5000 and s.guard % page == 0);
    try testing.expect(s.inGuard(@intFromPtr(s.base)));
    try testing.expect(s.inGuard(s.limit() - 1));
    try testing.expect(!s.inGuard(s.limit()));
    try testing.expectEqual(s.limit() + std.mem.alignForward(usize, 100 * 1024, page), s.top());
}

test "x86_64 entry frame: rsp 8 mod 16, the slot inside the stack, Windows home area below the slot" {
    for ([_]usize{ 0x7000_0000, 0x7000_0008, 0x7fff_fff0 }) |top| {
        const l = entryFrame(top, false);
        try testing.expectEqual(@as(usize, 0), (l.rsp + 8) % 16);
        try testing.expectEqual(@as(usize, 8), l.slot - l.rsp);
        try testing.expect(l.slot + 8 <= top);
        const w = entryFrame(top, true);
        try testing.expectEqual(@as(usize, 0), (w.rsp + 8) % 16);
        try testing.expectEqual(@as(usize, 40), w.slot - w.rsp);
        // begin's home area [rsp + 8, rsp + 40) is under the slot, and all of it is under top.
        try testing.expect(w.rsp + 8 + 32 <= w.slot);
        try testing.expect(w.slot + 8 <= top);
    }
    const here = entryFrame(0x7000_0000, is_windows);
    try testing.expectEqualStrings(entry_slot_off, if (here.slot - here.rsp == 40) "40" else "8");
}

const TebProbe = struct {
    main: Context = undefined,
    f: Fiber = undefined,
    seen: [3]usize = .{ 0, 0, 0 },

    fn body(f: *Fiber) noreturn {
        const p: *TebProbe = @fieldParentPtr("f", f);
        var c: WinContext = undefined;
        teb_stack.save(&c);
        p.seen = .{ c.stack_base, c.stack_limit, c.dealloc };
        switchTo(&p.f.ctx, &p.main);
        unreachable;
    }
};

test "Windows: a fiber runs with its own TEB stack bounds; the switch back restores the thread's" {
    if (!is_windows) return error.SkipZigTest;
    var before: WinContext = undefined;
    teb_stack.save(&before);
    const s = try Stack.map(256 * 1024, 64 * 1024);
    defer s.unmap();
    var p: TebProbe = .{};
    p.f.prepare(s, &TebProbe.body);
    switchTo(&p.main, &p.f.ctx);
    try testing.expectEqual(s.top(), p.seen[0]);
    try testing.expectEqual(s.winLow(), p.seen[1]);
    try testing.expectEqual(@intFromPtr(s.base), p.seen[2]);
    var after: WinContext = undefined;
    teb_stack.save(&after);
    try testing.expectEqual(before.stack_base, after.stack_base);
    try testing.expectEqual(before.dealloc, after.dealloc);
    try testing.expect(before.stack_base > @intFromPtr(&after) and before.dealloc < @intFromPtr(&after));
}

test "Windows layout (pure, run on every OS): 64 KiB read-write at the top, the guard page right below" {
    const top: usize = 0x100_0000;
    const a = winLayout(top, 8 * 1024 * 1024, 256 * 1024);
    try testing.expectEqual(top - 64 * 1024, a.rw_lo);
    try testing.expectEqual(top - 64 * 1024 - page, a.guard_page.?);
    // A stack smaller than win_commit: all of it read-write, the guard page is the top page of the guard.
    const b = winLayout(top, 32 * 1024, 16 * 1024);
    try testing.expectEqual(top - 32 * 1024, b.rw_lo);
    try testing.expectEqual(top - 32 * 1024 - page, b.guard_page.?);
    // No guard: no guard page below the base.
    try testing.expectEqual(@as(?usize, null), winLayout(top, 32 * 1024, 0).guard_page);
}

test "Windows: trim does nothing while the guard page is armed, and arms it again after a deep run" {
    if (!is_windows) return error.SkipZigTest;
    const s = try Stack.map(256 * 1024, 16 * 1024);
    defer s.unmap();
    const g = s.top() - win_commit - page;
    var prot: win.PAGE = .{};
    try testing.expect(winQueryProt(g, &prot));
    try testing.expect(prot.GUARD and prot.READWRITE);
    try testing.expect(winQueryProt(g - page, &prot));
    try testing.expect(!prot.READWRITE);
    s.trim(win_commit);
    try testing.expect(winQueryProt(g, &prot));
    try testing.expect(prot.GUARD);
    // As a deep run or a guard hit leaves it: all committed read-write, no PAGE_GUARD.
    try Stack.winCommit(@intFromPtr(s.base), s.len, .{ .READWRITE = true });
    try testing.expect(winQueryProt(g, &prot));
    try testing.expect(!prot.GUARD);
    s.trim(win_commit);
    try testing.expect(winQueryProt(g, &prot));
    try testing.expect(prot.GUARD and prot.READWRITE);
    try testing.expect(winQueryProt(g + page, &prot));
    try testing.expect(prot.READWRITE and !prot.GUARD);
    try testing.expect(winQueryProt(g - page, &prot));
    try testing.expect(!prot.READWRITE);
    try testing.expect(winQueryProt(@intFromPtr(s.base), &prot));
    try testing.expect(!prot.READWRITE);
}
