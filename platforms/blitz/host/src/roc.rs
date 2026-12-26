//! The Roc runtime (docs/gpu/blitz-design.md 2.2, 2.6): the symbols compiled Roc code
//! calls (`roc_alloc`, `roc_realloc`, `roc_dealloc`, `roc_dbg`, `roc_expect_failed`,
//! `roc_crashed`), the `RocHost` context the glue helpers take (the Zig engine gets its
//! address in `boink_engine_init`), and `boink_host_fatal`, the one way to die.
//!
//! - **Allocator.** glibc's `malloc` family, as the engine's `c_allocator`. `LIVE`
//!   counts the Roc allocations not freed (0 at exit, M0's exit criterion). `ALLOC_CALLS`
//!   and `ALLOC_BYTES` count Roc's allocation calls and requested bytes: every allocation
//!   and every reallocation, with its new length, as the web's `ROC_ALLOCS` and
//!   `ROC_BYTES` (`hostlib/alloc.zig`): whether a `realloc` moves depends on the heap's
//!   layout, so every request counts and the numbers are the same in every run. The engine reads them
//!   around an update (the allocation gate, docs/TEMPLATES_DESIGN.md 12.3; `boink_host_roc_allocs`).
//! - **Threads.** Roc runs on the main thread (tasks on fibers of it, M1) and on the job
//!   threads of `core.Worker` (`jobs.rs`, GPU8), each job on a fiber of its thread. A job's
//!   allocations are not in the counters (a stopped job leaks them, and the allocation gate
//!   reads the main thread's); at each one a stop asked for leaves the job (`jobs::check`).
//! - **`roc_crashed`.** Fatal on the main stack (a hole, a handler, a commit). On a
//!   fiber it abandons the task (R14): the message is kept for the task's end line.
//! - **The guard** (`boink_sched::guard`): the allocator entries are host code on a fiber
//!   (`enter_host`, which runs the canary first).

use crate::roc_platform_abi::{RocErasedCallable, RocErasedCallablePayload, RocHost, RocStr, ROC_ERASED_CALLABLE_CAPTURE_OFFSET, decref_erased_callable, incref_erased_callable};
use boink_sched::guard;
use std::cell::UnsafeCell;
use std::ffi::c_void;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicIsize, AtomicU64, AtomicUsize, Ordering};

unsafe extern "C" {
    fn malloc(n: usize) -> *mut c_void;
    fn realloc(p: *mut c_void, n: usize) -> *mut c_void;
    fn free(p: *mut c_void);
}

/// Roc allocations not freed yet.
pub static LIVE: AtomicIsize = AtomicIsize::new(0);
/// Roc allocations made.
pub static TOTAL: AtomicUsize = AtomicUsize::new(0);
/// Roc allocation calls since the start: allocations and reallocations.
pub static ALLOC_CALLS: AtomicU64 = AtomicU64::new(0);
/// Bytes those calls asked for.
pub static ALLOC_BYTES: AtomicU64 = AtomicU64::new(0);
/// Inline `expect`s that failed.
pub static EXPECTS_FAILED: AtomicUsize = AtomicUsize::new(0);
/// The spec host: the largest single request since the frame counters set it to 0
/// (framestats.rs; a copy of a store is one large request).
#[cfg(feature = "spec")]
pub static LARGEST: AtomicU64 = AtomicU64::new(0);

pub fn live() -> isize {
    LIVE.load(Ordering::Relaxed)
}

/// A job's allocation moves to the main thread (a job's output list, `jobs::Held`): it is not
/// in the counters yet, and the main thread frees it, so it counts from now on.
pub fn adopt() {
    LIVE.fetch_add(1, Ordering::Relaxed);
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_alloc(length: usize, alignment: usize) -> NonNull<c_void> {
    guard::enter_host();
    // A `core.Worker` job: the canary ran above; a stop or no memory leaves the job.
    if crate::jobs::on_thread() {
        crate::jobs::check();
        if alignment > 16 {
            crate::jobs::lost("roc_alloc: alignment > 16");
        }
        let p = NonNull::new(unsafe { malloc(length.max(1)) }).unwrap_or_else(|| crate::jobs::lost("out of memory"));
        guard::leave_host();
        return p;
    }
    // glibc's malloc aligns to 16, the largest alignment Roc asks for on x86_64 and AArch64.
    if alignment > 16 {
        fatal("roc_alloc: alignment > 16");
    }
    LIVE.fetch_add(1, Ordering::Relaxed);
    TOTAL.fetch_add(1, Ordering::Relaxed);
    ALLOC_CALLS.fetch_add(1, Ordering::Relaxed);
    ALLOC_BYTES.fetch_add(length as u64, Ordering::Relaxed);
    #[cfg(feature = "spec")]
    LARGEST.fetch_max(length as u64, Ordering::Relaxed);
    let p = NonNull::new(unsafe { malloc(length.max(1)) }).unwrap_or_else(|| fatal("out of memory"));
    guard::leave_host();
    p
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dealloc(ptr: *mut c_void, _alignment: usize) {
    guard::enter_host();
    if !crate::jobs::on_thread() {
        LIVE.fetch_sub(1, Ordering::Relaxed);
    }
    unsafe { free(ptr) }
    guard::leave_host();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_realloc(ptr: *mut c_void, new_length: usize, _alignment: usize) -> NonNull<c_void> {
    guard::enter_host();
    if crate::jobs::on_thread() {
        crate::jobs::check();
        let p = NonNull::new(unsafe { realloc(ptr, new_length.max(1)) }).unwrap_or_else(|| crate::jobs::lost("out of memory"));
        guard::leave_host();
        return p;
    }
    let p = NonNull::new(unsafe { realloc(ptr, new_length.max(1)) }).unwrap_or_else(|| fatal("out of memory"));
    // Every request, moved or not (glibc's choice depends on the heap's layout).
    ALLOC_CALLS.fetch_add(1, Ordering::Relaxed);
    ALLOC_BYTES.fetch_add(new_length as u64, Ordering::Relaxed);
    #[cfg(feature = "spec")]
    LARGEST.fetch_max(new_length as u64, Ordering::Relaxed);
    guard::leave_host();
    p
}

/// The engine's read of the allocation counters (`engine.zig` `updateStart`, `updateEnd`):
/// Roc's allocation calls and requested bytes since the start.
#[unsafe(no_mangle)]
pub extern "C" fn boink_host_roc_allocs(out: *mut [u64; 2]) {
    unsafe { *out = [ALLOC_CALLS.load(Ordering::Relaxed), ALLOC_BYTES.load(Ordering::Relaxed)] };
}

// The print is host code (the stderr lock): a job's stop waits for its end.
#[unsafe(no_mangle)]
pub extern "C" fn roc_dbg(bytes: *const u8, len: usize) {
    guard::enter_host();
    eprintln!("[roc] dbg{}: {}", if crate::jobs::on_thread() { " (job)" } else { "" }, text(bytes, len));
    guard::leave_host();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_expect_failed(bytes: *const u8, len: usize) {
    guard::enter_host();
    EXPECTS_FAILED.fetch_add(1, Ordering::Relaxed);
    eprintln!("[roc] expect failed{}: {}", if crate::jobs::on_thread() { " (job)" } else { "" }, text(bytes, len));
    guard::leave_host();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_crashed(bytes: *const u8, len: usize) {
    if guard::on_fiber() {
        // A job: host code until the abandon (the message's copy), so a stop does not cut it.
        if crate::jobs::on_thread() {
            guard::enter_host();
        }
        // R14: the task is abandoned; `tasks` prints the line with its path.
        CRASH_MSG.with(|m| *m.borrow_mut() = text(bytes, len).into_owned());
        guard::abandon(guard::Reason::Crash);
    }
    eprintln!("[host] crashed on the main stack: {} (live allocations {})", text(bytes, len), live());
    fatal("roc_crashed on the main stack");
}

thread_local! {
    static CRASH_MSG: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) };
}

/// The message of the last `roc_crashed` on a fiber.
pub fn crash_msg() -> String {
    CRASH_MSG.with(|m| m.borrow().clone())
}

fn text<'a>(bytes: *const u8, len: usize) -> std::borrow::Cow<'a, str> {
    if bytes.is_null() || len == 0 {
        return "".into();
    }
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(bytes, len) })
}

/// Print and exit with status 3. No unwinding (`panic = "abort"`), so it is safe on
/// any stack.
pub fn fatal(msg: &str) -> ! {
    guard::fatal(msg)
}

/// The engine's way to die: OOM, an engine failure (`H.fail`), a Zig panic.
#[unsafe(no_mangle)]
pub extern "C" fn boink_host_fatal(ptr: *const u8, len: usize) -> ! {
    guard::fatal(&format!("in engine: {}", text(ptr, len)))
}

// The context the glue helpers take (`RocStr::from_slice`, decref, the erased call).
extern "C" fn h_alloc(_: *mut RocHost, n: usize, a: usize) -> NonNull<c_void> {
    roc_alloc(n, a)
}
extern "C" fn h_dealloc(_: *mut RocHost, p: *mut c_void, a: usize) {
    roc_dealloc(p, a)
}
extern "C" fn h_realloc(_: *mut RocHost, p: *mut c_void, n: usize, a: usize) -> NonNull<c_void> {
    roc_realloc(p, n, a)
}
extern "C" fn h_dbg(_: *mut RocHost, b: *const u8, l: usize) {
    roc_dbg(b, l)
}
extern "C" fn h_expect_failed(_: *mut RocHost, b: *const u8, l: usize) {
    roc_expect_failed(b, l)
}
extern "C" fn h_crashed(_: *mut RocHost, b: *const u8, l: usize) {
    roc_crashed(b, l)
}

struct HostCell(UnsafeCell<RocHost>);
// Roc runs on the main thread only; the cell is never written after start.
unsafe impl Sync for HostCell {}

static HOST: HostCell = HostCell(UnsafeCell::new(RocHost {
    env: std::ptr::null_mut(),
    roc_alloc: h_alloc,
    roc_dealloc: h_dealloc,
    roc_realloc: h_realloc,
    roc_dbg: h_dbg,
    roc_expect_failed: h_expect_failed,
    roc_crashed: h_crashed,
}));

/// The `RocHost`, for the engine (`boink_engine_init`).
pub fn host_ptr() -> *mut RocHost {
    HOST.0.get()
}

/// The `RocHost`, for the glue helpers.
pub fn host() -> &'static RocHost {
    unsafe { &*HOST.0.get() }
}

/// A Roc `Str` copied out, and the reference released.
pub fn take_str(s: RocStr) -> String {
    let out = String::from_utf8_lossy(s.as_slice()).into_owned();
    unsafe { s.decref(host()) };
    out
}

/// A new Roc `Str` (one owned reference).
pub fn new_str(s: &str) -> RocStr {
    RocStr::from_slice(s.as_bytes(), host())
}

const _: () = assert!(std::mem::size_of::<RocHost>() == 7 * std::mem::size_of::<usize>());

/// Call the boxed function `f` (borrowed) with the argument at `arg` (consumed by the
/// callee); the result goes to `ret`.
pub unsafe fn call_erased(f: RocErasedCallable, ret: *mut u8, arg: *const u8) {
    unsafe {
        let payload = f as *const RocErasedCallablePayload;
        let mut ret_desc: *const c_void = std::ptr::null();
        ((*payload).callable_fn_ptr)(host_ptr(), ret, arg, f.add(ROC_ERASED_CALLABLE_CAPTURE_OFFSET), std::ptr::null_mut(), &mut ret_desc);
    }
}

/// The scheduler's glue: erased callables called with `{}`.
pub mod glue {
    use super::*;
    unsafe fn call_unit(f: *mut u8, ret: *mut u8) {
        let unit = 0u8;
        unsafe { call_erased(f, ret, &unit) }
    }
    unsafe fn incref(f: *mut u8) {
        unsafe { incref_erased_callable(f, 1) }
    }
    unsafe fn decref(f: *mut u8) {
        unsafe { decref_erased_callable(f, host()) }
    }
    pub const GLUE: boink_sched::sched::Glue = boink_sched::sched::Glue { call_unit, incref, decref };
}

/// Drop one reference of an erased callable.
pub fn decref_fn(f: RocErasedCallable) {
    unsafe { decref_erased_callable(f, host()) }
}
