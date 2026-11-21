//! Stack overflow in a task, the canary, and the one way to die (docs/gpu/DESIGN.md
//! 6.4, R14; the Rust port of the DVUI host's `guard.zig`).
//!
//! - **Guard.** Each fiber stack has a `PROT_NONE` guard below it (`fiber.rs`). Roc
//!   (both backends) and Rust probe every frame over 4 KiB, so an overflow in Roc code
//!   faults inside the guard. The SIGSEGV handler (on a `sigaltstack`) checks that the
//!   fault is on the fiber thread, in the running fiber's guard, and that no host code
//!   runs on the fiber; then it uses corosensei's trap support
//!   (`CoroutineTrapHandler::setup_trap_handler`): the saved context is rewritten so
//!   that `sigreturn` lands on a fresh frame at the top of the dead stack, which
//!   switches back to the scheduler with `Ret::Abandoned(GuardHit)`. The dead frames
//!   are never resumed. Any other fault restores `SIG_DFL` and returns, so the fault
//!   repeats and the process dies with a core. The register context is per OS and
//!   architecture (milestone M7): x86_64 and AArch64 on Linux and macOS. macOS reports
//!   a `PROT_NONE` page as SIGBUS, so the handler takes SIGBUS there too.
//! - **Windows** (M7): a vectored exception handler, first in the chain, takes
//!   `STATUS_STACK_OVERFLOW` (and an access violation in the guard) on the fiber
//!   thread while a fiber runs and its stack pointer is in that fiber's stack, and
//!   rewrites the `CONTEXT` the same way (x86_64 only: corosensei has no AArch64
//!   Windows). The handler runs on the fiber's own stack, in the guarantee pages the
//!   kernel left for it (`fiber.rs`); corosensei's trap frame calls `_resetstkoflw`
//!   so the guard pages are back before the scheduler runs.
//! - **`in_host`.** Host code that runs on a fiber (the allocator, hosted functions) is
//!   bracketed by `enter_host`/`leave_host`. A guard hit while it is set is fatal:
//!   malloc or the host's tables may be half-updated.
//! - **Canary.** At the entry of `roc_alloc`, `roc_realloc` and every hosted function:
//!   if the fiber has less than `CANARY_MARGIN` of stack left, abandon the task before
//!   touching any host state. Without it a recursion that allocates at every level hits
//!   the guard inside `malloc`.
//!
//! The scheduler tells this file which stack runs (`enter_fiber`/`leave_fiber`, with
//! the coroutine's trap handler) and gives the abandon hook. Only one thread runs
//! fibers (the one that called `install`); a fault on another thread is never taken
//! for a guard hit. Everything here is a static: a signal handler reads it.

use corosensei::trap::CoroutineTrapHandler;
use std::cell::UnsafeCell;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicUsize, Ordering::Relaxed};

/// Why a task was abandoned (it never runs again).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    /// The fault was in the guard of the running fiber.
    GuardHit,
    /// The canary found less than `CANARY_MARGIN` of stack left.
    Canary,
    /// Roc called `roc_crashed` on the fiber.
    Crash,
    /// No stack could be mapped for the task (it never ran).
    NoStack,
    /// The watchdog (R15): a canceled task that did not end in time.
    Watchdog,
    /// An ancestor of a crashed task (R14: the tree is abandoned up to its root).
    ChildCrashed,
}

/// How a task's coroutine ends: its body returned, or the trap handler ended it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Ret {
    Done,
    Abandoned(Reason),
}

pub const CANARY_MARGIN: usize = 64 * 1024;

/// Off only in tests (mode 5 of the fiber test platform shows why it is required).
pub static CANARY_ENABLED: AtomicBool = AtomicBool::new(true);
/// Counters for reports and tests.
pub static GUARD_HITS: AtomicUsize = AtomicUsize::new(0);
pub static CANARY_HITS: AtomicUsize = AtomicUsize::new(0);
/// Hosted calls made on a task (the scheduler's `host_tick` counts them).
pub static TASK_CALLS: AtomicUsize = AtomicUsize::new(0);

/// The running fiber: on it, its guard, its lowest usable address.
static ON_FIBER: AtomicBool = AtomicBool::new(false);
static GUARD_LO: AtomicUsize = AtomicUsize::new(0);
static GUARD_HI: AtomicUsize = AtomicUsize::new(0);
/// Nesting depth of host code on the running fiber.
static IN_HOST: AtomicU32 = AtomicU32::new(0);
/// The thread that runs fibers.
static FIBER_TID: AtomicUsize = AtomicUsize::new(0);

struct TrapCell(UnsafeCell<Option<CoroutineTrapHandler<Ret>>>);
// Written by the fiber thread before a resume, read by its own signal handler.
unsafe impl Sync for TrapCell {}
static TRAP: TrapCell = TrapCell(UnsafeCell::new(None));

/// The scheduler's hook: switch away from the running task for good.
static ABANDON_HOOK: AtomicUsize = AtomicUsize::new(0);

pub fn set_abandon_hook(hook: fn(Reason) -> !) {
    ABANDON_HOOK.store(hook as usize, Relaxed);
}

/// Right before the scheduler switches into a fiber (stack guard `[lo, hi)`).
pub fn enter_fiber(guard_lo: usize, guard_hi: usize, trap: CoroutineTrapHandler<Ret>) {
    unsafe { *TRAP.0.get() = Some(trap) };
    GUARD_LO.store(guard_lo, Relaxed);
    GUARD_HI.store(guard_hi, Relaxed);
    IN_HOST.store(0, Relaxed);
    ON_FIBER.store(true, Relaxed);
}

/// Right after the fiber switched back.
pub fn leave_fiber() {
    ON_FIBER.store(false, Relaxed);
    IN_HOST.store(0, Relaxed);
}

pub fn on_fiber() -> bool {
    ON_FIBER.load(Relaxed)
}

/// Host code that may park the fiber saves and clears the flag around the switch.
pub fn save_host() -> u32 {
    IN_HOST.swap(0, Relaxed)
}
pub fn restore_host(h: u32) {
    IN_HOST.store(h, Relaxed);
}

#[inline(never)]
fn stack_pointer() -> usize {
    let x = 0u8;
    std::hint::black_box(&x) as *const u8 as usize
}

/// Abandon the running task now if the fiber is nearly out of stack.
#[inline]
pub fn canary() {
    if !CANARY_ENABLED.load(Relaxed) || !ON_FIBER.load(Relaxed) {
        return;
    }
    if stack_pointer() < GUARD_HI.load(Relaxed) + CANARY_MARGIN {
        CANARY_HITS.fetch_add(1, Relaxed);
        abandon(Reason::Canary);
    }
}

/// Entry of host code on a fiber: the canary first (no host state touched yet), then
/// mark host code as running.
#[inline]
pub fn enter_host() {
    canary();
    IN_HOST.fetch_add(1, Relaxed);
}
#[inline]
pub fn leave_host() {
    IN_HOST.fetch_sub(1, Relaxed);
}

/// Leave the running task for good (`roc_crashed` on a fiber, the canary, the
/// watchdog). Fatal on the main stack.
pub fn abandon(why: Reason) -> ! {
    if !ON_FIBER.load(Relaxed) {
        fatal("abandon outside a task");
    }
    // From here on the code runs as the scheduler's: no canary, and a fault is no
    // longer a guard hit.
    ON_FIBER.store(false, Relaxed);
    IN_HOST.store(0, Relaxed);
    let h = ABANDON_HOOK.load(Relaxed);
    if h == 0 {
        fatal("abandon without a scheduler");
    }
    let hook: fn(Reason) -> ! = unsafe { std::mem::transmute(h) };
    hook(why)
}

/// Called with the message before a fatal exit (a crash file, later).
static ON_FATAL: AtomicUsize = AtomicUsize::new(0);

pub fn set_on_fatal(f: Option<fn(&str)>) {
    ON_FATAL.store(f.map(|f| f as usize).unwrap_or(0), Relaxed);
}

/// Print and exit with status 3 (the host's controlled fatal exit). No unwinding, so
/// it is safe on any stack.
pub fn fatal(msg: &str) -> ! {
    let f = ON_FATAL.swap(0, Relaxed);
    if f != 0 {
        let f: fn(&str) = unsafe { std::mem::transmute(f) };
        f(msg);
    }
    write_err(b"[host] FATAL: ");
    write_err(msg.as_bytes());
    write_err(b"\n");
    exit_now(3)
}

#[cfg(unix)]
fn exit_now(code: i32) -> ! {
    unsafe { libc::_exit(code) }
}

#[cfg(windows)]
fn exit_now(code: i32) -> ! {
    unsafe { windows_sys::Win32::System::Threading::ExitProcess(code as u32) };
    #[allow(unreachable_code)]
    loop {}
}

#[cfg(unix)]
fn write_err(s: &[u8]) {
    let mut rest = s;
    while !rest.is_empty() {
        let n = unsafe { libc::write(2, rest.as_ptr() as *const libc::c_void, rest.len()) };
        if n <= 0 {
            return;
        }
        rest = &rest[n as usize..];
    }
}

#[cfg(windows)]
fn write_err(s: &[u8]) {
    use windows_sys::Win32::Storage::FileSystem::WriteFile;
    use windows_sys::Win32::System::Console::{GetStdHandle, STD_ERROR_HANDLE};
    let h = unsafe { GetStdHandle(STD_ERROR_HANDLE) };
    let mut rest = s;
    while !rest.is_empty() {
        let mut n: u32 = 0;
        let len = rest.len().min(u32::MAX as usize) as u32;
        if unsafe { WriteFile(h, rest.as_ptr(), len, &mut n, std::ptr::null_mut()) } == 0 || n == 0 {
            return;
        }
        rest = &rest[n as usize..];
    }
}

// ---------------------------------------------------------------- SIGSEGV (Unix)

#[cfg(unix)]
pub use unix::{adopt_thread, install};

#[cfg(unix)]
mod unix {
    use super::*;

    const ALTSTACK_SIZE: usize = 64 * 1024;
    struct AltStack(UnsafeCell<[u8; ALTSTACK_SIZE]>);
    unsafe impl Sync for AltStack {}
    static ALTSTACK: AltStack = AltStack(UnsafeCell::new([0; ALTSTACK_SIZE]));
    static INSTALLED: AtomicBool = AtomicBool::new(false);

    #[cfg(target_os = "linux")]
    fn gettid() -> usize {
        unsafe { libc::syscall(libc::SYS_gettid) as i32 as usize }
    }
    /// The calling thread (async-signal-safe: a read of the thread pointer).
    #[cfg(not(target_os = "linux"))]
    fn gettid() -> usize {
        unsafe { libc::pthread_self() as usize }
    }

    /// The signals a guard hit raises: SIGSEGV, and SIGBUS on macOS (a `PROT_NONE` page).
    #[cfg(target_vendor = "apple")]
    const SIGNALS: &[libc::c_int] = &[libc::SIGSEGV, libc::SIGBUS];
    #[cfg(not(target_vendor = "apple"))]
    const SIGNALS: &[libc::c_int] = &[libc::SIGSEGV];

    /// Install the handler and the alternate stack on the calling thread, the one that
    /// runs fibers.
    pub fn install() {
        FIBER_TID.store(gettid(), Relaxed);
        if INSTALLED.swap(true, Relaxed) {
            return;
        }
        unsafe {
            let ss = libc::stack_t { ss_sp: ALTSTACK.0.get() as *mut libc::c_void, ss_flags: 0, ss_size: ALTSTACK_SIZE };
            if libc::sigaltstack(&ss, std::ptr::null_mut()) != 0 {
                fatal("sigaltstack failed");
            }
            let mut act: libc::sigaction = std::mem::zeroed();
            act.sa_sigaction = on_segv as *const () as usize;
            act.sa_flags = libc::SA_SIGINFO | libc::SA_ONSTACK;
            libc::sigemptyset(&mut act.sa_mask);
            for &sig in SIGNALS {
                if libc::sigaction(sig, &act, std::ptr::null_mut()) != 0 {
                    fatal("sigaction failed");
                }
            }
        }
    }

    /// A test thread that runs fibers after another one installed the handler: the
    /// alternate stack is per thread.
    pub fn adopt_thread() {
        install();
        unsafe {
            let ss = libc::stack_t { ss_sp: ALTSTACK.0.get() as *mut libc::c_void, ss_flags: 0, ss_size: ALTSTACK_SIZE };
            libc::sigaltstack(&ss, std::ptr::null_mut());
        }
    }

    extern "C" fn on_segv(sig: libc::c_int, info: *mut libc::siginfo_t, uctx: *mut libc::c_void) {
        let addr = unsafe { (*info).si_addr() } as usize;
        if gettid() == FIBER_TID.load(Relaxed)
            && ON_FIBER.load(Relaxed)
            && addr >= GUARD_LO.load(Relaxed)
            && addr < GUARD_HI.load(Relaxed)
        {
            if IN_HOST.load(Relaxed) != 0 {
                fatal("stack overflow inside host code on a task (the canary should have caught it)");
            }
            if let Some(th) = unsafe { *TRAP.0.get() } {
                GUARD_HITS.fetch_add(1, Relaxed);
                ON_FIBER.store(false, Relaxed);
                if redirect(&th, uctx) {
                    return;
                }
            }
        }
        let msg = format_fault(if sig == libc::SIGSEGV { "SIGSEGV" } else { "SIGBUS" }, addr);
        write_err(msg.as_bytes());
        unsafe {
            let mut dfl: libc::sigaction = std::mem::zeroed();
            dfl.sa_sigaction = libc::SIG_DFL;
            libc::sigaction(sig, &dfl, std::ptr::null_mut());
        }
    }

    #[cfg(all(target_arch = "x86_64", target_os = "linux"))]
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let gregs = &mut (*uc).uc_mcontext.gregs;
            if !th.stack_ptr_in_bounds(gregs[libc::REG_RSP as usize] as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(|| Ret::Abandoned(Reason::GuardHit));
            gregs[libc::REG_RIP as usize] = regs.rip as i64;
            gregs[libc::REG_RSP as usize] = regs.rsp as i64;
            gregs[libc::REG_RBP as usize] = regs.rbp as i64;
            gregs[libc::REG_RDI as usize] = regs.rdi as i64;
            gregs[libc::REG_RSI as usize] = regs.rsi as i64;
        }
        true
    }

    #[cfg(all(target_arch = "aarch64", target_os = "linux"))]
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let mc = &mut (*uc).uc_mcontext;
            if !th.stack_ptr_in_bounds(mc.sp as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(|| Ret::Abandoned(Reason::GuardHit));
            mc.pc = regs.pc;
            mc.sp = regs.sp;
            mc.regs[0] = regs.x0;
            mc.regs[1] = regs.x1;
            mc.regs[29] = regs.x29;
            mc.regs[30] = regs.lr;
        }
        true
    }

    #[cfg(all(target_arch = "x86_64", target_vendor = "apple"))]
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let ss = &mut (*(*uc).uc_mcontext).__ss;
            if !th.stack_ptr_in_bounds(ss.__rsp as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(|| Ret::Abandoned(Reason::GuardHit));
            ss.__rip = regs.rip;
            ss.__rsp = regs.rsp;
            ss.__rbp = regs.rbp;
            ss.__rdi = regs.rdi;
            ss.__rsi = regs.rsi;
        }
        true
    }

    #[cfg(all(target_arch = "aarch64", target_vendor = "apple"))]
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let ss = &mut (*(*uc).uc_mcontext).__ss;
            if !th.stack_ptr_in_bounds(ss.__sp as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(|| Ret::Abandoned(Reason::GuardHit));
            ss.__pc = regs.pc;
            ss.__sp = regs.sp;
            ss.__x[0] = regs.x0;
            ss.__x[1] = regs.x1;
            ss.__fp = regs.x29;
            ss.__lr = regs.lr;
        }
        true
    }

    #[cfg(not(any(
        all(any(target_arch = "x86_64", target_arch = "aarch64"), target_os = "linux"),
        all(any(target_arch = "x86_64", target_arch = "aarch64"), target_vendor = "apple"),
    )))]
    fn redirect(_th: &CoroutineTrapHandler<Ret>, _uctx: *mut libc::c_void) -> bool {
        // No register context for this target: an overflow is fatal.
        false
    }
}

// ---------------------------------------------------------------- Windows

#[cfg(windows)]
pub use win::{adopt_thread, install};

#[cfg(windows)]
mod win {
    use super::*;
    use windows_sys::Win32::Foundation::{EXCEPTION_ACCESS_VIOLATION, EXCEPTION_STACK_OVERFLOW};
    use windows_sys::Win32::System::Diagnostics::Debug::{AddVectoredExceptionHandler, EXCEPTION_POINTERS};
    use windows_sys::Win32::System::Threading::GetCurrentThreadId;

    static INSTALLED: AtomicBool = AtomicBool::new(false);
    const CONTINUE_EXECUTION: i32 = -1;
    const CONTINUE_SEARCH: i32 = 0;

    fn gettid() -> usize {
        unsafe { GetCurrentThreadId() as usize }
    }

    /// Install the handler (first in the chain, before Rust's own overflow report) and
    /// name the calling thread as the one that runs fibers.
    pub fn install() {
        FIBER_TID.store(gettid(), Relaxed);
        if INSTALLED.swap(true, Relaxed) {
            return;
        }
        if unsafe { AddVectoredExceptionHandler(1, Some(on_exception)) }.is_null() {
            fatal("AddVectoredExceptionHandler failed");
        }
    }

    /// A test thread that runs fibers after another one installed the handler.
    pub fn adopt_thread() {
        install();
        FIBER_TID.store(gettid(), Relaxed);
    }

    unsafe extern "system" fn on_exception(info: *mut EXCEPTION_POINTERS) -> i32 {
        let rec = unsafe { &*(*info).ExceptionRecord };
        let ours = match rec.ExceptionCode {
            EXCEPTION_STACK_OVERFLOW => true,
            // ExceptionInformation[1]: the address of the access.
            EXCEPTION_ACCESS_VIOLATION => {
                let addr = rec.ExceptionInformation[1];
                addr >= GUARD_LO.load(Relaxed) && addr < GUARD_HI.load(Relaxed)
            }
            _ => false,
        };
        if !ours || gettid() != FIBER_TID.load(Relaxed) || !ON_FIBER.load(Relaxed) {
            return CONTINUE_SEARCH;
        }
        let Some(th) = (unsafe { *TRAP.0.get() }) else { return CONTINUE_SEARCH };
        if !redirect(&th, info) {
            return CONTINUE_SEARCH;
        }
        CONTINUE_EXECUTION
    }

    #[cfg(target_arch = "x86_64")]
    fn redirect(th: &CoroutineTrapHandler<Ret>, info: *mut EXCEPTION_POINTERS) -> bool {
        unsafe {
            let cx = &mut *(*info).ContextRecord;
            if !th.stack_ptr_in_bounds(cx.Rsp as usize) {
                return false;
            }
            if IN_HOST.load(Relaxed) != 0 {
                fatal("stack overflow inside host code on a task (the canary should have caught it)");
            }
            GUARD_HITS.fetch_add(1, Relaxed);
            ON_FIBER.store(false, Relaxed);
            let regs = th.setup_trap_handler(|| Ret::Abandoned(Reason::GuardHit));
            cx.Rip = regs.rip;
            cx.Rsp = regs.rsp;
            cx.Rbp = regs.rbp;
            cx.Rdi = regs.rdi;
            cx.Rsi = regs.rsi;
        }
        true
    }

    #[cfg(not(target_arch = "x86_64"))]
    fn redirect(_th: &CoroutineTrapHandler<Ret>, _info: *mut EXCEPTION_POINTERS) -> bool {
        false
    }
}

/// "[host] SIGSEGV at 0x..., not in a task's stack guard\n" without allocating.
#[cfg(unix)]
fn format_fault(sig: &str, addr: usize) -> FaultMsg {
    let mut m = FaultMsg { buf: [0; 96], len: 0 };
    m.push(b"[host] ");
    m.push(sig.as_bytes());
    m.push(b" at 0x");
    let mut digits = [0u8; 16];
    let mut n = 0;
    let mut v = addr;
    loop {
        digits[n] = b"0123456789abcdef"[v & 15];
        n += 1;
        v >>= 4;
        if v == 0 {
            break;
        }
    }
    for i in (0..n).rev() {
        m.push(&digits[i..i + 1]);
    }
    m.push(b", not in a task's stack guard\n");
    m
}

#[cfg(unix)]
struct FaultMsg {
    buf: [u8; 96],
    len: usize,
}
#[cfg(unix)]
impl FaultMsg {
    fn push(&mut self, s: &[u8]) {
        let n = s.len().min(self.buf.len() - self.len);
        self.buf[self.len..self.len + n].copy_from_slice(&s[..n]);
        self.len += n;
    }
    fn as_bytes(&self) -> &[u8] {
        &self.buf[..self.len]
    }
}
