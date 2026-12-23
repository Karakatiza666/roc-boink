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
//! the coroutine's trap handler) and gives the abandon hook.
//!
//! - **Per thread** (row GPU8). The state of the running fiber (on it, its guard, the
//!   `in_host` depth, the trap handler, the stop marks) is thread-local, so each thread
//!   that runs fibers (the main thread, and the job threads of `core.Worker`, the host's
//!   `jobs.rs`) has its own. A fault on a thread that runs no fiber now is never taken
//!   for a guard hit. Each thread gets its own alternate signal stack (`install`,
//!   `adopt_job_thread`). The thread-locals have constant initial values and no
//!   destructor, so the signal handlers read them with no lazy set-up.
//! - **Stop** (job threads only, Unix). `interrupt` sends `STOP_SIGNAL` to a job thread.
//!   In Roc code (`set_stoppable`, no host code) the handler ends the fiber at once as
//!   `Reason::Watchdog`, through the same trap redirect as a guard hit; in host code it
//!   marks the stop, and the last `leave_host` ends the fiber. So a pure loop that never
//!   allocates stops too. Windows (x86_64) has no signal: `interrupt` suspends the thread
//!   (`SuspendThread`), reads its thread-local state through the pointers that
//!   `adopt_job_thread` gave, and moves its context to the same trap frame
//!   (`SetThreadContext`), as DVUI's `guard.zig` does; never `TerminateThread`.

use corosensei::trap::CoroutineTrapHandler;
use std::cell::Cell;
#[cfg(unix)]
use std::cell::UnsafeCell;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicUsize, Ordering::Relaxed, Ordering::SeqCst};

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

thread_local! {
    /// The running fiber of this thread: on it, its guard, its lowest usable address.
    static ON_FIBER: AtomicBool = const { AtomicBool::new(false) };
    static GUARD_LO: AtomicUsize = const { AtomicUsize::new(0) };
    static GUARD_HI: AtomicUsize = const { AtomicUsize::new(0) };
    /// Nesting depth of host code on the running fiber.
    static IN_HOST: AtomicU32 = const { AtomicU32::new(0) };
    /// The running coroutine's trap handler (written before a resume, read by this thread's
    /// signal handlers).
    static TRAP: Cell<Option<CoroutineTrapHandler<Ret>>> = const { Cell::new(None) };
    /// A job thread runs Roc code now: a stop may end the fiber there.
    static STOPPABLE: AtomicBool = const { AtomicBool::new(false) };
    /// A stop came while host code ran: the last `leave_host` ends the fiber.
    static STOP_PENDING: AtomicBool = const { AtomicBool::new(false) };
    /// This thread's alternate signal stack is set (`install`, `adopt_job_thread`).
    static ALT_SET: AtomicBool = const { AtomicBool::new(false) };
}

#[inline(always)]
fn tl_bool(k: &'static std::thread::LocalKey<AtomicBool>) -> bool {
    k.with(|v| v.load(Relaxed))
}
#[inline(always)]
fn set_bool(k: &'static std::thread::LocalKey<AtomicBool>, v: bool) {
    k.with(|x| x.store(v, Relaxed))
}
fn trap() -> Option<CoroutineTrapHandler<Ret>> {
    TRAP.with(|t| t.get())
}
fn guard_range() -> (usize, usize) {
    (GUARD_LO.with(|v| v.load(Relaxed)), GUARD_HI.with(|v| v.load(Relaxed)))
}
fn in_host() -> u32 {
    IN_HOST.with(|v| v.load(Relaxed))
}

/// The scheduler's hook: switch away from the running task for good.
static ABANDON_HOOK: AtomicUsize = AtomicUsize::new(0);

pub fn set_abandon_hook(hook: fn(Reason) -> !) {
    ABANDON_HOOK.store(hook as usize, Relaxed);
}

/// Right before the scheduler switches into a fiber (stack guard `[lo, hi)`).
pub fn enter_fiber(guard_lo: usize, guard_hi: usize, trap: CoroutineTrapHandler<Ret>) {
    TRAP.with(|t| t.set(Some(trap)));
    GUARD_LO.with(|v| v.store(guard_lo, Relaxed));
    GUARD_HI.with(|v| v.store(guard_hi, Relaxed));
    IN_HOST.with(|v| v.store(0, Relaxed));
    set_bool(&STOP_PENDING, false);
    set_bool(&ON_FIBER, true);
}

/// Right after the fiber switched back.
pub fn leave_fiber() {
    set_bool(&ON_FIBER, false);
    set_bool(&STOPPABLE, false);
    set_bool(&STOP_PENDING, false);
    IN_HOST.with(|v| v.store(0, Relaxed));
}

pub fn on_fiber() -> bool {
    tl_bool(&ON_FIBER)
}

/// Host code that may park the fiber saves and clears the flag around the switch.
pub fn save_host() -> u32 {
    IN_HOST.with(|v| v.swap(0, Relaxed))
}
pub fn restore_host(h: u32) {
    IN_HOST.with(|v| v.store(h, Relaxed));
}

/// A job thread: its Roc code runs now (`on`), or no more. A stop asked for while it runs
/// ends the fiber (`interrupt`).
pub fn set_stoppable(on: bool) {
    STOPPABLE.with(|v| v.store(on, SeqCst));
}

#[inline(never)]
fn stack_pointer() -> usize {
    let x = 0u8;
    std::hint::black_box(&x) as *const u8 as usize
}

/// Abandon the running task now if the fiber is nearly out of stack.
#[inline]
pub fn canary() {
    if !CANARY_ENABLED.load(Relaxed) || !on_fiber() {
        return;
    }
    if stack_pointer() < guard_range().1 + CANARY_MARGIN {
        CANARY_HITS.fetch_add(1, Relaxed);
        abandon(Reason::Canary);
    }
}

/// Entry of host code on a fiber: the canary first (no host state touched yet), then
/// mark host code as running.
#[inline]
pub fn enter_host() {
    canary();
    IN_HOST.with(|v| v.fetch_add(1, Relaxed));
}
/// The last host frame of a stop that came in host code ends the fiber here.
#[inline]
pub fn leave_host() {
    let left = IN_HOST.with(|v| v.fetch_sub(1, Relaxed)).wrapping_sub(1);
    if left == 0 && STOP_PENDING.with(|v| v.load(SeqCst)) {
        stop_now();
    }
}

#[cold]
fn stop_now() {
    set_bool(&STOP_PENDING, false);
    if on_fiber() && STOPPABLE.with(|v| v.load(SeqCst)) {
        abandon(Reason::Watchdog);
    }
}

/// Leave the running task for good (`roc_crashed` on a fiber, the canary, the
/// watchdog). Fatal on the main stack.
pub fn abandon(why: Reason) -> ! {
    if !on_fiber() {
        fatal("abandon outside a task");
    }
    // From here on the code runs as the scheduler's: no canary, and a fault is no
    // longer a guard hit.
    set_bool(&ON_FIBER, false);
    set_bool(&STOPPABLE, false);
    set_bool(&STOP_PENDING, false);
    IN_HOST.with(|v| v.store(0, Relaxed));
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
pub use unix::{ThreadId, adopt_job_thread, adopt_thread, install, install_stop, interrupt, leave_job_thread};

#[cfg(unix)]
mod unix {
    use super::*;

    pub const ALTSTACK_SIZE: usize = 64 * 1024;
    struct AltStack(UnsafeCell<[u8; ALTSTACK_SIZE]>);
    unsafe impl Sync for AltStack {}
    /// The alternate stack of the first thread that installs (the main thread).
    static ALTSTACK: AltStack = AltStack(UnsafeCell::new([0; ALTSTACK_SIZE]));
    static ALTSTACK_TAKEN: AtomicBool = AtomicBool::new(false);
    static INSTALLED: AtomicBool = AtomicBool::new(false);
    static STOP_INSTALLED: AtomicBool = AtomicBool::new(false);

    /// The signal that stops a job thread's Roc code (`interrupt`): SIGUSR2.
    pub const STOP_SIGNAL: libc::c_int = libc::SIGUSR2;

    /// What `interrupt` needs to reach a thread: the kernel's thread id on Linux, the
    /// `pthread_t` elsewhere.
    pub type ThreadId = usize;

    #[cfg(target_os = "linux")]
    fn gettid() -> usize {
        unsafe { libc::syscall(libc::SYS_gettid) as i32 as usize }
    }
    #[cfg(not(target_os = "linux"))]
    fn gettid() -> usize {
        unsafe { libc::pthread_self() as usize }
    }

    /// The signals a guard hit raises: SIGSEGV, and SIGBUS on macOS (a `PROT_NONE` page).
    #[cfg(target_vendor = "apple")]
    const SIGNALS: &[libc::c_int] = &[libc::SIGSEGV, libc::SIGBUS];
    #[cfg(not(target_vendor = "apple"))]
    const SIGNALS: &[libc::c_int] = &[libc::SIGSEGV];

    fn set_altstack(sp: *mut u8, len: usize) {
        let ss = libc::stack_t { ss_sp: sp as *mut libc::c_void, ss_flags: 0, ss_size: len };
        if unsafe { libc::sigaltstack(&ss, std::ptr::null_mut()) } != 0 {
            fatal("sigaltstack failed");
        }
        set_bool(&ALT_SET, true);
    }

    fn install_handler() {
        if INSTALLED.swap(true, Relaxed) {
            return;
        }
        unsafe {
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

    /// Install the handler (once per process) and give the calling thread, which runs
    /// fibers, an alternate stack of its own (once per thread): the first thread the static
    /// one, a later thread (a test's) one that it keeps for its life.
    pub fn install() {
        if !tl_bool(&ALT_SET) {
            if !ALTSTACK_TAKEN.swap(true, Relaxed) {
                set_altstack(ALTSTACK.0.get() as *mut u8, ALTSTACK_SIZE);
            } else {
                let mem: &'static mut [u8] = Box::leak(vec![0u8; ALTSTACK_SIZE].into_boxed_slice());
                set_altstack(mem.as_mut_ptr(), ALTSTACK_SIZE);
            }
        }
        install_handler();
    }

    /// A test thread that runs fibers after another one installed the handler.
    pub fn adopt_thread() {
        install();
    }

    /// A job thread (the host's `jobs.rs`): the handlers, and `alt` (at least
    /// `ALTSTACK_SIZE` bytes, the thread's until `leave_job_thread`) as its alternate stack.
    /// Its id for `interrupt`.
    pub fn adopt_job_thread(alt: &mut [u8]) -> ThreadId {
        install_handler();
        set_altstack(alt.as_mut_ptr(), alt.len());
        gettid()
    }

    /// The job thread ends: no alternate stack any more (its memory is freed after).
    pub fn leave_job_thread() {
        let off = libc::stack_t { ss_sp: std::ptr::null_mut(), ss_flags: libc::SS_DISABLE, ss_size: 0 };
        unsafe { libc::sigaltstack(&off, std::ptr::null_mut()) };
        set_bool(&ALT_SET, false);
    }

    /// The handler of `STOP_SIGNAL`, once per process (on the main thread, before the first
    /// job thread starts).
    pub fn install_stop() {
        if STOP_INSTALLED.swap(true, Relaxed) {
            return;
        }
        unsafe {
            let mut act: libc::sigaction = std::mem::zeroed();
            act.sa_sigaction = on_stop as *const () as usize;
            act.sa_flags = libc::SA_SIGINFO | libc::SA_ONSTACK | libc::SA_RESTART;
            libc::sigemptyset(&mut act.sa_mask);
            if libc::sigaction(STOP_SIGNAL, &act, std::ptr::null_mut()) != 0 {
                STOP_INSTALLED.store(false, Relaxed);
            }
        }
    }

    /// Ask job thread `t` to leave its Roc code. The caller knows that `t` has not ended.
    pub fn interrupt(t: ThreadId) {
        if !STOP_INSTALLED.load(Relaxed) {
            return;
        }
        #[cfg(target_os = "linux")]
        unsafe {
            libc::syscall(libc::SYS_tgkill, libc::getpid(), t as libc::pid_t, STOP_SIGNAL);
        }
        #[cfg(not(target_os = "linux"))]
        unsafe {
            libc::pthread_kill(t as libc::pthread_t, STOP_SIGNAL);
        }
    }

    extern "C" fn on_stop(_sig: libc::c_int, _info: *mut libc::siginfo_t, uctx: *mut libc::c_void) {
        if !on_fiber() || !STOPPABLE.with(|v| v.load(SeqCst)) {
            return;
        }
        if in_host() != 0 {
            STOP_PENDING.with(|v| v.store(true, SeqCst));
            return;
        }
        let Some(th) = trap() else { return };
        set_bool(&ON_FIBER, false);
        set_stoppable(false);
        if !redirect(&th, uctx, Reason::Watchdog) {
            // The stack pointer is not on the fiber: nothing to stop here.
            set_bool(&ON_FIBER, true);
            set_stoppable(true);
        }
    }

    extern "C" fn on_segv(sig: libc::c_int, info: *mut libc::siginfo_t, uctx: *mut libc::c_void) {
        let addr = unsafe { (*info).si_addr() } as usize;
        let (lo, hi) = guard_range();
        if on_fiber() && addr >= lo && addr < hi {
            if in_host() != 0 {
                fatal("stack overflow inside host code on a task (the canary should have caught it)");
            }
            if let Some(th) = trap() {
                GUARD_HITS.fetch_add(1, Relaxed);
                set_bool(&ON_FIBER, false);
                set_stoppable(false);
                if redirect(&th, uctx, Reason::GuardHit) {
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
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void, why: Reason) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let gregs = &mut (*uc).uc_mcontext.gregs;
            if !th.stack_ptr_in_bounds(gregs[libc::REG_RSP as usize] as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(move || Ret::Abandoned(why));
            gregs[libc::REG_RIP as usize] = regs.rip as i64;
            gregs[libc::REG_RSP as usize] = regs.rsp as i64;
            gregs[libc::REG_RBP as usize] = regs.rbp as i64;
            gregs[libc::REG_RDI as usize] = regs.rdi as i64;
            gregs[libc::REG_RSI as usize] = regs.rsi as i64;
        }
        true
    }

    #[cfg(all(target_arch = "aarch64", target_os = "linux"))]
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void, why: Reason) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let mc = &mut (*uc).uc_mcontext;
            if !th.stack_ptr_in_bounds(mc.sp as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(move || Ret::Abandoned(why));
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
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void, why: Reason) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let ss = &mut (*(*uc).uc_mcontext).__ss;
            if !th.stack_ptr_in_bounds(ss.__rsp as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(move || Ret::Abandoned(why));
            ss.__rip = regs.rip;
            ss.__rsp = regs.rsp;
            ss.__rbp = regs.rbp;
            ss.__rdi = regs.rdi;
            ss.__rsi = regs.rsi;
        }
        true
    }

    #[cfg(all(target_arch = "aarch64", target_vendor = "apple"))]
    fn redirect(th: &CoroutineTrapHandler<Ret>, uctx: *mut libc::c_void, why: Reason) -> bool {
        let uc = uctx as *mut libc::ucontext_t;
        unsafe {
            let ss = &mut (*(*uc).uc_mcontext).__ss;
            if !th.stack_ptr_in_bounds(ss.__sp as usize) {
                return false;
            }
            let regs = th.setup_trap_handler(move || Ret::Abandoned(why));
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
    fn redirect(_th: &CoroutineTrapHandler<Ret>, _uctx: *mut libc::c_void, _why: Reason) -> bool {
        // No register context for this target: an overflow is fatal.
        false
    }
}

// ---------------------------------------------------------------- Windows

#[cfg(windows)]
pub use win::{ThreadId, adopt_job_thread, adopt_thread, install, install_stop, interrupt, leave_job_thread};

#[cfg(windows)]
mod win {
    use super::*;
    use windows_sys::Win32::Foundation::{EXCEPTION_ACCESS_VIOLATION, EXCEPTION_STACK_OVERFLOW};
    use windows_sys::Win32::System::Diagnostics::Debug::{AddVectoredExceptionHandler, EXCEPTION_POINTERS};
    use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
    use windows_sys::Win32::System::Threading::{GetCurrentThreadId, OpenThread, ResumeThread, SuspendThread, THREAD_GET_CONTEXT, THREAD_SET_CONTEXT, THREAD_SUSPEND_RESUME};

    static INSTALLED: AtomicBool = AtomicBool::new(false);
    const CONTINUE_EXECUTION: i32 = -1;
    const CONTINUE_SEARCH: i32 = 0;

    /// A job thread for `interrupt`: its handle and its thread-local guard state (read and
    /// written only while the thread is suspended).
    #[derive(Clone, Copy)]
    pub struct ThreadId {
        handle: HANDLE,
        on_fiber: *const AtomicBool,
        in_host: *const AtomicU32,
        stoppable: *const AtomicBool,
        stop_pending: *const AtomicBool,
        trap: *const Cell<Option<CoroutineTrapHandler<Ret>>>,
    }
    // The pointers are the job thread's thread-locals; the pool uses them only while the
    // thread lives (under its lock).
    unsafe impl Send for ThreadId {}
    unsafe impl Sync for ThreadId {}
    impl Default for ThreadId {
        fn default() -> ThreadId {
            ThreadId {
                handle: std::ptr::null_mut(),
                on_fiber: std::ptr::null(),
                in_host: std::ptr::null(),
                stoppable: std::ptr::null(),
                stop_pending: std::ptr::null(),
                trap: std::ptr::null(),
            }
        }
    }

    thread_local! {
        /// The job thread's own handle (`adopt_job_thread` to `leave_job_thread`).
        static HANDLE_OF: Cell<HANDLE> = const { Cell::new(std::ptr::null_mut()) };
    }

    /// Install the handler (first in the chain, before Rust's own overflow report). The
    /// state it reads is the calling thread's.
    pub fn install() {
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
    }

    /// A job thread: the handler (the exception runs on the fiber's own stack: no alternate
    /// stack), and a handle of itself that `interrupt` suspends.
    pub fn adopt_job_thread(_alt: &mut [u8]) -> ThreadId {
        install();
        let h = unsafe { OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_SET_CONTEXT, 0, GetCurrentThreadId()) };
        HANDLE_OF.with(|c| c.set(h));
        ThreadId {
            handle: h,
            on_fiber: ON_FIBER.with(|v| v as *const AtomicBool),
            in_host: IN_HOST.with(|v| v as *const AtomicU32),
            stoppable: STOPPABLE.with(|v| v as *const AtomicBool),
            stop_pending: STOP_PENDING.with(|v| v as *const AtomicBool),
            trap: TRAP.with(|v| v as *const Cell<Option<CoroutineTrapHandler<Ret>>>),
        }
    }

    pub fn leave_job_thread() {
        let h = HANDLE_OF.with(|c| c.replace(std::ptr::null_mut()));
        if !h.is_null() {
            unsafe { CloseHandle(h) };
        }
    }

    /// No signal on Windows: `interrupt` suspends the thread.
    pub fn install_stop() {}

    /// What the stop signal does on Unix: suspend job thread `t`; in Roc code of a job move it
    /// to the coroutine's trap frame (`Reason::Watchdog`, as a guard hit is moved); in host
    /// code mark the stop, so the last `leave_host` ends the fiber. Nothing is allocated while
    /// it is suspended (it may hold the heap lock), and `TerminateThread` is never used.
    #[cfg(target_arch = "x86_64")]
    pub fn interrupt(t: ThreadId) {
        use windows_sys::Win32::System::Diagnostics::Debug::{CONTEXT, CONTEXT_CONTROL_AMD64, CONTEXT_INTEGER_AMD64, GetThreadContext, SetThreadContext};
        if t.handle.is_null() {
            return;
        }
        unsafe {
            if SuspendThread(t.handle) == u32::MAX {
                return;
            }
            let mut cx: CONTEXT = std::mem::zeroed();
            cx.ContextFlags = CONTEXT_CONTROL_AMD64 | CONTEXT_INTEGER_AMD64;
            // It also waits until the thread is suspended.
            if GetThreadContext(t.handle, &mut cx) != 0 && (*t.on_fiber).load(Relaxed) && (*t.stoppable).load(SeqCst) {
                if (*t.in_host).load(Relaxed) != 0 {
                    (*t.stop_pending).store(true, SeqCst);
                } else if let Some(th) = (*t.trap).get() {
                    if th.stack_ptr_in_bounds(cx.Rsp as usize) {
                        (*t.on_fiber).store(false, Relaxed);
                        (*t.stoppable).store(false, SeqCst);
                        set_trap_regs(&th, &mut cx, Reason::Watchdog);
                        SetThreadContext(t.handle, &cx);
                    }
                }
            }
            ResumeThread(t.handle);
        }
    }

    /// No register context for this target: a job stops at its next allocation.
    #[cfg(not(target_arch = "x86_64"))]
    pub fn interrupt(_t: ThreadId) {}

    unsafe extern "system" fn on_exception(info: *mut EXCEPTION_POINTERS) -> i32 {
        let rec = unsafe { &*(*info).ExceptionRecord };
        let ours = match rec.ExceptionCode {
            EXCEPTION_STACK_OVERFLOW => true,
            // ExceptionInformation[1]: the address of the access.
            EXCEPTION_ACCESS_VIOLATION => {
                let addr = rec.ExceptionInformation[1];
                let (lo, hi) = guard_range();
                addr >= lo && addr < hi
            }
            _ => false,
        };
        if !ours || !on_fiber() {
            return CONTINUE_SEARCH;
        }
        let Some(th) = trap() else { return CONTINUE_SEARCH };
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
            if in_host() != 0 {
                fatal("stack overflow inside host code on a task (the canary should have caught it)");
            }
            GUARD_HITS.fetch_add(1, Relaxed);
            set_bool(&ON_FIBER, false);
            set_stoppable(false);
            set_trap_regs(th, cx, Reason::GuardHit);
        }
        true
    }

    /// The saved context goes to a fresh frame at the top of the coroutine's stack, which
    /// ends the coroutine with `Ret::Abandoned(why)`.
    #[cfg(target_arch = "x86_64")]
    fn set_trap_regs(th: &CoroutineTrapHandler<Ret>, cx: &mut windows_sys::Win32::System::Diagnostics::Debug::CONTEXT, why: Reason) {
        let regs = unsafe { th.setup_trap_handler(move || Ret::Abandoned(why)) };
        cx.Rip = regs.rip;
        cx.Rsp = regs.rsp;
        cx.Rbp = regs.rbp;
        cx.Rdi = regs.rdi;
        cx.Rsi = regs.rsi;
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
