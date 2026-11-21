//! The Roc runtime (docs/gpu/blitz-design.md 2.2, 2.6): the symbols compiled Roc code
//! calls (`roc_alloc`, `roc_realloc`, `roc_dealloc`, `roc_dbg`, `roc_expect_failed`,
//! `roc_crashed`), the `RocHost` context the glue helpers take (the Zig engine gets its
//! address in `shp_engine_init`), and `shp_host_fatal`, the one way to die.
//!
//! - **Allocator.** glibc's `malloc` family, as the engine's `c_allocator`. `LIVE`
//!   counts the Roc allocations not freed (0 at exit, M0's exit criterion).
//! - **Threads.** Roc runs on the main thread only (tasks on fibers of it, M1); the
//!   counters are atomics only so the statics are `Sync`.
//! - **`roc_crashed`.** Fatal on the main stack (a hole, a handler, a commit). On a
//!   fiber it will abandon the task (R14, M1).

use crate::roc_platform_abi::{RocHost, RocStr};
use std::cell::UnsafeCell;
use std::ffi::c_void;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicIsize, AtomicUsize, Ordering};

unsafe extern "C" {
    fn malloc(n: usize) -> *mut c_void;
    fn realloc(p: *mut c_void, n: usize) -> *mut c_void;
    fn free(p: *mut c_void);
}

/// Roc allocations not freed yet.
pub static LIVE: AtomicIsize = AtomicIsize::new(0);
/// Roc allocations made.
pub static TOTAL: AtomicUsize = AtomicUsize::new(0);
/// Inline `expect`s that failed.
pub static EXPECTS_FAILED: AtomicUsize = AtomicUsize::new(0);

pub fn live() -> isize {
    LIVE.load(Ordering::Relaxed)
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_alloc(length: usize, alignment: usize) -> NonNull<c_void> {
    // glibc's malloc aligns to 16, the largest alignment Roc asks for on x86_64 and AArch64.
    if alignment > 16 {
        fatal("roc_alloc: alignment > 16");
    }
    LIVE.fetch_add(1, Ordering::Relaxed);
    TOTAL.fetch_add(1, Ordering::Relaxed);
    NonNull::new(unsafe { malloc(length.max(1)) }).unwrap_or_else(|| fatal("out of memory"))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dealloc(ptr: *mut c_void, _alignment: usize) {
    LIVE.fetch_sub(1, Ordering::Relaxed);
    unsafe { free(ptr) }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_realloc(ptr: *mut c_void, new_length: usize, _alignment: usize) -> NonNull<c_void> {
    NonNull::new(unsafe { realloc(ptr, new_length.max(1)) }).unwrap_or_else(|| fatal("out of memory"))
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dbg(bytes: *const u8, len: usize) {
    eprintln!("[roc] dbg: {}", text(bytes, len));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_expect_failed(bytes: *const u8, len: usize) {
    EXPECTS_FAILED.fetch_add(1, Ordering::Relaxed);
    eprintln!("[roc] expect failed: {}", text(bytes, len));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_crashed(bytes: *const u8, len: usize) {
    eprintln!("[host] crashed on the main stack: {} (live allocations {})", text(bytes, len), live());
    fatal("roc_crashed on the main stack");
}

fn text<'a>(bytes: *const u8, len: usize) -> std::borrow::Cow<'a, str> {
    if bytes.is_null() || len == 0 {
        return "".into();
    }
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(bytes, len) })
}

/// Print and abort. No unwinding (`panic = "abort"`), so it is safe on any stack.
pub fn fatal(msg: &str) -> ! {
    eprintln!("[host] fatal: {msg}");
    std::process::abort()
}

/// The engine's way to die: OOM, an engine failure (`H.fail`), a Zig panic.
#[unsafe(no_mangle)]
pub extern "C" fn shp_host_fatal(ptr: *const u8, len: usize) -> ! {
    eprintln!("[host] fatal in engine: {}", text(ptr, len));
    std::process::abort()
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

/// The `RocHost`, for the engine (`shp_engine_init`).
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
