//! Host of the fiber test platform on the desktop platform's fibers (the Rust port of
//! `tests/dvui/fiberpf/host.zig`, docs/gpu/blitz-design.md 4). It links the app archive
//! (`roc build --target=x64glibc` of `../app.roc`) and runs the app's `main!(mode)` as
//! the root task on `boink_sched`'s corosensei fibers.
//!
//! Modes (app.roc): 1 generic spawn!/take! at several types, 2 deep recursion overflow
//! in a child, 3 big-frame recursion overflow, 4 `crash` in a child, 5 a recursion that
//! allocates at every level (needs the canary), 6 a never-taken `Box(a)` result (leaks)
//! next to a never-taken thunk (dropped), 7 10,000 children.
//!
//! usage: fiberpf <mode> [canary 0|1 (1)] [max_ms (0: no limit)] [stack KiB] [guard KiB] [host KiB (0)]
//! (`-` for an argument: its default). `host KiB`: the stack the allocator path uses below
//! its frame (`use_host_stack`), as a malloc with deep frames.
//! Prints a report and a verdict line; exits 0 when the mode's expectations hold, 1 when
//! not, 3 on a fatal guard hit in host code (mode 5 without the canary).

#[allow(non_camel_case_types, non_snake_case, unsafe_op_in_unsafe_fn, dead_code, clippy::all)]
mod roc_platform_abi;

use roc_platform_abi::{
    RocBox, RocErasedCallable, RocErasedCallablePayload, RocHost, RocStr, ROC_ERASED_CALLABLE_CAPTURE_OFFSET,
    decref_erased_callable, incref_erased_callable, roc_main,
};
use boink_sched::fiber::Config;
use boink_sched::guard;
use boink_sched::sched::{self, Body, Glue, JoinResult, Native, State};
use std::cell::{Cell, RefCell, UnsafeCell};
use std::collections::HashMap;
use std::ffi::c_void;
use std::ptr::NonNull;
use std::rc::Rc;
use std::sync::atomic::{AtomicIsize, AtomicUsize, Ordering::Relaxed};

// ---------------------------------------------------------------- Roc runtime

unsafe extern "C" {
    fn malloc(n: usize) -> *mut c_void;
    fn realloc(p: *mut c_void, n: usize) -> *mut c_void;
    fn free(p: *mut c_void);
}

static LIVE: AtomicIsize = AtomicIsize::new(0);
static TOTAL: AtomicUsize = AtomicUsize::new(0);

/// The stack `roc_alloc` and `roc_realloc` use below their frame (`host KiB`; 0: none).
static HOST_STACK: AtomicUsize = AtomicUsize::new(0);

#[inline(never)]
fn stack_pointer() -> usize {
    let x = 0u8;
    std::hint::black_box(&x) as *const u8 as usize
}

/// Touch `HOST_STACK` bytes of stack below the caller's frame, a page at a time from the
/// top as a probed frame does: host code with a deep stack (glibc's malloc does not probe
/// its frames). Mode 5 calls `roc_alloc` at every level of its recursion, and a level's
/// Roc frames are far smaller than `HOST_STACK` (48 KiB in scripts/desktop.sh), so each
/// call reaches below every address the next level's Roc code touches: the first guard
/// page touched is always touched here, with `in_host` set. Without the canary that is
/// the controlled fatal exit 3 whatever the frame layout; with it the canary
/// (`guard::CANARY_MARGIN`, 64 KiB, more than `HOST_STACK`) abandons the task first.
/// The port of `tests/dvui/fiberpf/host.zig` `useHostStack` (FB1).
#[inline(never)]
fn use_host_stack() {
    let n = HOST_STACK.load(Relaxed);
    if n == 0 {
        return;
    }
    let sp = stack_pointer();
    let mut a = sp & !4095;
    while a + n > sp {
        unsafe { std::ptr::read_volatile(a as *const u8) };
        a -= 4096;
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_alloc(len: usize, alignment: usize) -> NonNull<c_void> {
    guard::enter_host();
    use_host_stack();
    if alignment > 16 {
        guard::fatal("roc_alloc: alignment > 16");
    }
    LIVE.fetch_add(1, Relaxed);
    TOTAL.fetch_add(1, Relaxed);
    let p = NonNull::new(unsafe { malloc(len.max(1)) }).unwrap_or_else(|| guard::fatal("out of memory"));
    guard::leave_host();
    p
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dealloc(p: *mut c_void, _alignment: usize) {
    guard::enter_host();
    LIVE.fetch_sub(1, Relaxed);
    unsafe { free(p) };
    guard::leave_host();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_realloc(p: *mut c_void, n: usize, _alignment: usize) -> NonNull<c_void> {
    guard::enter_host();
    use_host_stack();
    let r = NonNull::new(unsafe { realloc(p, n.max(1)) }).unwrap_or_else(|| guard::fatal("out of memory"));
    guard::leave_host();
    r
}

fn text<'a>(b: *const u8, l: usize) -> std::borrow::Cow<'a, str> {
    if b.is_null() || l == 0 {
        return "".into();
    }
    String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(b, l) })
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_dbg(b: *const u8, l: usize) {
    eprintln!("dbg: {}", text(b, l));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_expect_failed(b: *const u8, l: usize) {
    eprintln!("expect failed: {}", text(b, l));
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_crashed(b: *const u8, l: usize) {
    if guard::on_fiber() {
        let id = sched::current().map(|t| unsafe { (*t).id }).unwrap_or(0);
        eprintln!("[host] task {id:x} crashed: {} (live allocations {})", text(b, l), LIVE.load(Relaxed));
        guard::abandon(guard::Reason::Crash);
    }
    eprintln!("[host] crashed on the main stack: {}", text(b, l));
    unsafe { libc_exit(2) }
}

unsafe extern "C" {
    #[link_name = "_exit"]
    fn libc_exit(code: i32) -> !;
}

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
extern "C" fn h_crashed(_: *mut RocHost, b: *const u8, l: usize) {
    roc_crashed(b, l)
}

struct HostCell(UnsafeCell<RocHost>);
unsafe impl Sync for HostCell {}
static HOST: HostCell = HostCell(UnsafeCell::new(RocHost {
    env: std::ptr::null_mut(),
    roc_alloc: h_alloc,
    roc_dealloc: h_dealloc,
    roc_realloc: h_realloc,
    roc_dbg: h_dbg,
    roc_expect_failed: h_dbg,
    roc_crashed: h_crashed,
}));
fn host() -> &'static RocHost {
    unsafe { &*HOST.0.get() }
}

/// Call the boxed function `f` (borrowed) with `{}`; the result goes to `ret`.
unsafe fn call_unit(f: *mut u8, ret: *mut u8) {
    unsafe {
        let payload = f as *const RocErasedCallablePayload;
        let unit = 0u8;
        let mut ret_desc: *const c_void = std::ptr::null();
        ((*payload).callable_fn_ptr)(HOST.0.get(), ret, &unit, f.add(ROC_ERASED_CALLABLE_CAPTURE_OFFSET), std::ptr::null_mut(), &mut ret_desc);
    }
}
unsafe fn incref(f: *mut u8) {
    unsafe { incref_erased_callable(f, 1) }
}
unsafe fn decref(f: *mut u8) {
    unsafe { decref_erased_callable(f, host()) }
}
const GLUE: Glue = Glue { call_unit, incref, decref };

// ---------------------------------------------------------------- hosted

#[unsafe(no_mangle)]
pub extern "C" fn roc_spawn(body: RocErasedCallable) -> u64 {
    guard::enter_host();
    let id = sched::spawn(Body::Thunk(body));
    guard::leave_host();
    id
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_join(id: u64) -> u16 {
    guard::enter_host();
    let r = match sched::join(id) {
        JoinResult::Done => 3,
        JoinResult::Crashed | JoinResult::Canceled => 2,
    };
    guard::leave_host();
    r
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_take(id: u64) -> RocErasedCallable {
    guard::enter_host();
    let r = sched::take(id).unwrap_or_else(|| guard::fatal("take! of a task that is not done"));
    guard::leave_host();
    r
}

/// The Box variant (mode 6 only): the child gives a plain `Box(a)`, which the host
/// cannot drop without knowing `a`. A native task body around the Roc closure.
struct BoxJob {
    body: Cell<RocErasedCallable>,
    out: Cell<RocBox>,
    taken: Cell<bool>,
}

thread_local! {
    static BOX_JOBS: RefCell<HashMap<u64, Rc<BoxJob>>> = RefCell::new(HashMap::new());
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_spawn_box(body: RocErasedCallable) -> u64 {
    guard::enter_host();
    let j = Rc::new(BoxJob { body: Cell::new(body), out: Cell::new(std::ptr::null_mut()), taken: Cell::new(false) });
    let (jr, jd) = (j.clone(), j.clone());
    let native = Native {
        run: Some(Box::new(move || {
            let mut out: RocBox = std::ptr::null_mut();
            unsafe { call_unit(jr.body.get(), &mut out as *mut RocBox as *mut u8) };
            jr.out.set(out);
            let b = jr.body.replace(std::ptr::null_mut());
            unsafe { decref(b) };
        })),
        on_drop: Some(Box::new(move || {
            let b = jd.body.replace(std::ptr::null_mut());
            if !b.is_null() {
                unsafe { decref(b) };
            }
        })),
    };
    let id = sched::spawn(Body::Native(native));
    BOX_JOBS.with(|m| m.borrow_mut().insert(id, j));
    guard::leave_host();
    id
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_take_box(id: u64) -> RocBox {
    guard::enter_host();
    let j = BOX_JOBS.with(|m| m.borrow().get(&id).cloned()).unwrap_or_else(|| guard::fatal("take_box!: no such task"));
    if sched::state(id) != Some(State::Done) || j.taken.get() {
        guard::fatal("take_box!: not done, or taken twice");
    }
    j.taken.set(true);
    let b = j.out.replace(std::ptr::null_mut()); // moved to Roc
    guard::leave_host();
    b
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_sleep(ms: u64) {
    guard::enter_host();
    sched::sleep_for(ms * 1_000_000);
    guard::leave_host();
}

#[unsafe(no_mangle)]
pub extern "C" fn roc_log(s: RocStr) {
    guard::enter_host();
    eprintln!("[roc] {}", String::from_utf8_lossy(s.as_slice()));
    unsafe { s.decref(host()) };
    guard::leave_host();
}

// ---------------------------------------------------------------- driver

/// The next argument; missing or `-`: `default`.
fn arg(it: &mut impl Iterator<Item = String>, default: u64) -> u64 {
    match it.next() {
        Some(a) if a != "-" => a.parse().unwrap_or_else(|_| guard::fatal("arguments: numbers")),
        _ => default,
    }
}

fn main() {
    std::process::exit(run());
}

fn run() -> i32 {
    let mut it = std::env::args().skip(1);
    let mode = arg(&mut it, 1);
    guard::CANARY_ENABLED.store(arg(&mut it, 1) != 0, Relaxed);
    let max_ms = arg(&mut it, 0);
    let mut cfg = Config::default();
    cfg.stack_size = arg(&mut it, (cfg.stack_size / 1024) as u64) as usize * 1024;
    cfg.guard_size = arg(&mut it, (cfg.guard_size / 1024) as u64) as usize * 1024;
    HOST_STACK.store(arg(&mut it, 0) as usize * 1024, Relaxed);

    sched::init(GLUE, cfg);
    sched::st().measure_depth = mode != 7;
    let ret = Rc::new(Cell::new(0u64));
    let r2 = ret.clone();
    let t0 = sched::now();
    let rid = sched::spawn(Body::Native(Native::new(move || r2.set(unsafe { roc_main(mode) }))));
    let mut turns = 0usize;
    loop {
        let st = sched::state(rid).unwrap();
        if st == State::Done || st == State::Crashed {
            break;
        }
        if turns > 100_000 {
            eprintln!("[host] step limit");
            return 1;
        }
        turns += 1;
        match sched::pump(1_000_000) {
            None => {
                let st2 = sched::state(rid).unwrap();
                if st2 == State::Done || st2 == State::Crashed {
                    break;
                }
                eprintln!("[host] deadlock: the root waits and nothing can wake it");
                return 1;
            }
            Some(d) if d > 0 => std::thread::sleep(std::time::Duration::from_nanos(d)),
            _ => {}
        }
    }
    let wall_us = (sched::now() - t0) / 1000;
    let root_state = sched::state(rid).unwrap();

    // End of the root scope: the results nobody took are dropped.
    sched::release(rid);
    let mut box_leaks = 0;
    BOX_JOBS.with(|m| {
        for j in m.borrow().values() {
            if !j.out.get().is_null() {
                box_leaks += 1;
            }
        }
        m.borrow_mut().clear();
    });
    let unfinished = sched::live();
    let stats = sched::st().stats;
    let mapped = sched::st().pool.mapped;
    sched::deinit();

    let live = LIVE.load(Relaxed);
    let guard_hits = guard::GUARD_HITS.load(Relaxed);
    let canary_hits = guard::CANARY_HITS.load(Relaxed);
    let canary = guard::CANARY_ENABLED.load(Relaxed);
    eprintln!("[host] mode {mode}: root {root_state:?}, result {}, wall {wall_us} us", ret.get());
    eprintln!(
        "[host]   tasks {}, resumes {}, stacks mapped {mapped}, abandoned {} (guard hits {guard_hits}, canary hits {canary_hits}), unfinished {unfinished}",
        stats.spawned, stats.resumes, stats.abandoned
    );
    eprintln!("[host]   Box(a) results never taken (leaked) {box_leaks}");
    eprintln!("[host]   Roc allocations: total {}, live at exit {live}", TOTAL.load(Relaxed));
    eprintln!(
        "[host]   deepest resident stack: {} KiB; stack {} KiB + guard {} KiB, canary {}, host stack {} KiB",
        stats.deepest / 1024,
        cfg.stack_size / 1024,
        cfg.guard_size / 1024,
        if canary { "on" } else { "off" },
        HOST_STACK.load(Relaxed) / 1024
    );
    let r = ret.get();
    let ok_root = root_state == State::Done && unfinished == 0;
    let ok = ok_root
        && match mode {
            1 => r == 1 && live == 0 && stats.abandoned == 0,
            2 | 3 => r == 1 && live == 0 && stats.abandoned == 1 && guard_hits == 1,
            4 => r == 1 && live == 0 && stats.abandoned == 1,
            // The dead frames' heap leaks (a bug path): live > 0 is expected.
            5 => r == 1 && stats.abandoned == 1 && (canary_hits == 1 || guard_hits == 1),
            6 => r == 1 && box_leaks == 1 && live > 0,
            7 => r == 168_890 && live == 0 && stats.abandoned == 0,
            _ => false,
        };
    let ok_time = max_ms == 0 || wall_us <= max_ms * 1000;
    eprintln!("[fiberpf] mode {mode}: {}{}", if ok && ok_time { "PASS" } else { "FAIL" }, if ok_time { "" } else { " (too slow)" });
    if ok && ok_time { 0 } else { 1 }
}
