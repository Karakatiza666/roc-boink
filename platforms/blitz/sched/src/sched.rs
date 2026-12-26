//! A task scheduler on fibers (docs/gpu/DESIGN.md 6.4, 6.5; docs/gpu/blitz-design.md 4).
//! The Rust port of the DVUI host's `sched.zig`, with corosensei for the switch.
//!
//! What is here: the task table (ids with generations), a FIFO run queue, a timer heap
//! ordered by (deadline, tie), `spawn`/`join`/`take`/`first` with erased result thunks,
//! parking and waking, abandoning a task (crash, guard hit, canary), cancellation, wait
//! tokens (a waker of an older wait is stale), cancelable sleeps, the turn budget (R13:
//! `yield_turn`), the next-turn queue, `call_on_main` (a fiber asks the main stack to
//! run host code, e.g. the engine refresh after a model write), detached tasks, scopes
//! with children, defers and connections, the watchdog (R15) and the busy detector.
//! Owners, anchors, keys and the Roc side are the host's (`tasks.rs` of the Blitz host).
//!
//! **Time.** `clock` gives ns; the simulation host swaps in a virtual clock. Timers with
//! the same deadline are ordered by `tie`: their start order, or a hash of `seed` and
//! the start order when `seed` is not 0 (R5).
//!
//! **Ownership of the generic spawn ABI** (`spawn! : Box(({} => Box(({} -> a)))) => U64`,
//! `take! : U64 => Box(({} -> a))`): the scheduler owns the spawn closure and decrefs it
//! once the child has called it (or when the child is abandoned, since no frame on the
//! dead stack runs again). The child's result is an erased thunk that the scheduler
//! owns; `take` increfs it before handing it out, so a future can be awaited twice.
//!
//! **Scopes.** A task has a stack of scopes; the body's is the first (made on demand),
//! `scope_open`/`scope_close` push and pop narrower ones. `spawn` makes a child of the
//! running task's innermost scope; `add_defer` adds a defer to it. Closing a scope (on
//! the task's fiber; the body's when the body returns) cancels its children that still
//! run, waits until they have ended (a wait that cancel does not cut short), releases
//! them, releases its connections (last first), then runs its defers last first on the
//! main stack (`run_defer`). A task ends only after its body scope closed.
//!
//! **Cancel** marks the task and its descendants, bottom-up (`on_cancel` for each); a
//! waiting task becomes runnable and its wait gives "canceled". `join` and `first` are
//! cancellation points.
//!
//! **Abandon** (crash, guard hit, canary, watchdog): no frame of the task runs again
//! (corosensei's `force_reset`; nothing unwinds, the heap its frames held leaks); its
//! stack goes back to the pool; on the main stack its scopes are torn down. With
//! `propagate_crash` (R14) every ancestor up to the root of the tree is abandoned too
//! (`ChildCrashed`). The watchdog abandons a canceled task that waits `watch_waits`
//! more times, or makes `watch_hosts` more host calls (or runs `watch_ns`) without
//! ending; it does not propagate.
//!
//! **Rust rules.** One scheduler per process, on one thread. The state is a global and
//! every operation is a free function that fetches it (`st()`) anew: no `&mut` to the
//! state lives across a fiber switch or a hook call (a hook may call back in). A task is
//! a `Box` behind a raw pointer, freed only from the main stack. A queue that can outlive
//! a task holds its id, not the pointer.

use crate::fiber::{Config, FiberStack, Pool};
use crate::guard::{self, Reason, Ret};
use corosensei::{Coroutine, CoroutineResult, Yielder};
use std::cell::{Cell, UnsafeCell};
use std::cmp::Reverse;
use std::collections::BinaryHeap;
use std::ffi::c_void;

pub type TaskId = u64;
/// An erased boxed Roc function (`RocErasedCallable`); null for none.
pub type Callable = *mut u8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Runnable,
    Waiting,
    Done,
    Crashed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum JoinResult {
    Done,
    Crashed,
    Canceled,
}

impl JoinResult {
    pub fn name(self) -> &'static str {
        match self {
            JoinResult::Done => "done",
            JoinResult::Crashed => "crashed",
            JoinResult::Canceled => "canceled",
        }
    }
}

/// The Roc side of erased callables.
#[derive(Clone, Copy)]
pub struct Glue {
    /// Call `f` (borrowed) with `{}`; the result goes to `ret`.
    pub call_unit: unsafe fn(f: Callable, ret: *mut u8),
    pub incref: unsafe fn(f: Callable),
    pub decref: unsafe fn(f: Callable),
}

/// Work that is not a Roc closure (a root task, a test). `on_drop` runs instead of
/// finishing `run` when the task is abandoned (or never ran).
pub struct Native {
    pub run: Option<Box<dyn FnOnce()>>,
    pub on_drop: Option<Box<dyn FnOnce()>>,
}

impl Native {
    pub fn new(run: impl FnOnce() + 'static) -> Native {
        Native { run: Some(Box::new(run)), on_drop: None }
    }
}

pub enum Body {
    /// `{} => Box({} -> a)`: the result thunk is kept for `take`.
    Thunk(Callable),
    /// `{} => {}`: no result.
    Unit(Callable),
    Native(Native),
}

/// A write applied when its scope ends; `tag` is the host's (a block), and so is `writes`
/// (the write set it refreshes: of its task, or of its writer).
#[derive(Clone, Copy)]
pub struct Defer {
    pub tag: u64,
    pub f: Callable,
    pub writes: u64,
}

pub struct Scope {
    pub id: u64,
    children: Vec<TaskId>,
    defers: Vec<Defer>,
    /// The host's connections opened in this scope.
    conns: Vec<u64>,
}

impl Scope {
    fn new(id: u64) -> Scope {
        Scope { id, children: Vec::new(), defers: Vec::new(), conns: Vec::new() }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Waker {
    pub id: TaskId,
    pub seq: u32,
}

/// What a fiber asks of the main stack when it suspends.
enum Yield {
    /// Park until woken.
    Park,
    /// Run this host code on the main stack, then resume.
    Main(*mut dyn FnMut()),
    /// Never resume (crash, canary, watchdog).
    Abandon(Reason),
}

type Co = Coroutine<(), Yield, Ret, FiberStack>;

pub struct Task {
    pub id: TaskId,
    co: Option<Co>,
    guard: (usize, usize),
    yielder: *const Yielder<(), Yield>,
    pub state: State,
    body: Option<Body>,
    result: Callable,
    pub parent: Option<TaskId>,
    /// Innermost last; empty until the body spawns, defers or opens one.
    scopes: Vec<Scope>,
    joiners: Vec<Waker>,
    /// Detached from an ended parent: released when it ends.
    orphan: bool,
    pub why: Option<Reason>,
    /// Canceled: the current wait and every later wait give "canceled".
    pub canceled: bool,
    /// Bumped when a wait begins; a waker of an older wait is stale.
    pub wait_seq: u32,
    /// Waiting in a scope close, or in a host's shielded wait: a cancel does not end
    /// this wait.
    shielded: bool,
    /// Watchdog (R15): waits and host entries since the cancel, and its time.
    pub canceled_waits: u32,
    cancel_hosts: u32,
    cancel_at: u64,
    /// Host entries since the last wait or resume, and its time (busy detector).
    run_hosts: u32,
    run_start: u64,
    /// The host's label (a serial number), kept after `info` is gone.
    pub label: u32,
    /// The host's data for this task.
    pub info: *mut c_void,
}

#[derive(Default, Clone, Copy, Debug)]
pub struct Stats {
    pub spawned: usize,
    pub abandoned: usize,
    /// Abandoned by the watchdog (also counted in `abandoned`).
    pub watchdog: usize,
    pub resumes: usize,
    /// The deepest resident stack seen when a task ended (bytes).
    pub deepest: usize,
}

pub struct Sched {
    glue: Glue,
    pub pool: Pool,
    current: *mut Task,
    /// Slot i holds the task with id `gen << 32 | (i + 1)`.
    slots: Vec<*mut Task>,
    gens: Vec<u32>,
    free_slots: Vec<u32>,
    /// Ids, not pointers: a task in the queue can be released before its turn (R14: a child's crash wakes it, then it is abandoned).
    runq: Vec<TaskId>,
    runq_head: usize,
    /// Min-heap by (at, tie). Entries of canceled waits stay until popped.
    timers: BinaryHeap<Reverse<(u64, u64, TaskId, u32)>>,
    timer_count: u64,
    /// Tasks that yielded without budget: runnable at the start of the next turn.
    next_turn: Vec<Waker>,
    pub clock: fn() -> u64,
    /// Tie order of same-deadline timers: 0 start order, else a hash with this seed.
    pub seed: u64,
    /// The turn budget (R13): resumes plus at-once yields per turn when not 0
    /// (deterministic, the simulation host), else `budget_ns` of wall time.
    pub budget_units: u32,
    pub budget_ns: u64,
    turn_start: u64,
    turn_units: u32,
    scope_serial: u64,
    /// The task whose `call_on_main` runs now.
    on_main_for: *mut Task,
    /// Called on the main stack when a task has ended, before a detached task is released.
    pub on_end: Option<fn(*mut Task)>,
    /// Called when a task is marked canceled (descendants first).
    pub on_cancel: Option<fn(*mut Task, &str)>,
    /// Apply a defer, on the main stack (the scheduler drops `d.f` after).
    pub run_defer: Option<fn(*mut Task, Defer)>,
    /// Release a connection of an ending scope, on the stack that ends the scope.
    pub release_conn: Option<fn(*mut Task, u64)>,
    /// R14: a crash abandons the ancestors up to the root of the tree.
    pub propagate_crash: bool,
    /// R15, the watchdog of canceled tasks (0: off).
    pub watch_waits: u32,
    pub watch_hosts: u32,
    pub watch_ns: u64,
    /// A task that runs this long without a wait is canceled (0: off).
    pub busy_hosts: u32,
    pub busy_ns: u64,
    pub stats: Stats,
    pub measure_depth: bool,
}

/// The monotonic clock, ns.
#[cfg(unix)]
pub fn now() -> u64 {
    let mut ts = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut ts) };
    ts.tv_sec as u64 * 1_000_000_000 + ts.tv_nsec as u64
}

/// The monotonic clock, ns (QueryPerformanceCounter).
#[cfg(windows)]
pub fn now() -> u64 {
    use windows_sys::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};
    static FREQ: std::sync::OnceLock<u64> = std::sync::OnceLock::new();
    let f = *FREQ.get_or_init(|| {
        let mut f = 0i64;
        unsafe { QueryPerformanceFrequency(&mut f) };
        f.max(1) as u64
    });
    let mut c = 0i64;
    unsafe { QueryPerformanceCounter(&mut c) };
    let c = c as u64;
    (c / f) * 1_000_000_000 + (c % f) * 1_000_000_000 / f
}

const MS: u64 = 1_000_000;

struct Global(UnsafeCell<*mut Sched>);
unsafe impl Sync for Global {}
static INSTANCE: Global = Global(UnsafeCell::new(std::ptr::null_mut()));

/// The scheduler. Never hold the reference across a fiber switch or a hook call.
#[inline(always)]
#[allow(clippy::mut_from_ref)]
pub fn st() -> &'static mut Sched {
    unsafe {
        let p = *INSTANCE.0.get();
        if p.is_null() {
            guard::fatal("no scheduler");
        }
        &mut *p
    }
}

pub fn running() -> bool {
    unsafe { !(*INSTANCE.0.get()).is_null() }
}

#[inline(always)]
fn tk(t: *mut Task) -> &'static mut Task {
    unsafe { &mut *t }
}

/// Start the scheduler on the calling thread (the one that runs fibers).
pub fn init(glue: Glue, cfg: Config) {
    if running() {
        guard::fatal("one scheduler per process");
    }
    let s = Box::new(Sched {
        glue,
        pool: Pool::new(cfg),
        current: std::ptr::null_mut(),
        slots: Vec::new(),
        gens: Vec::new(),
        free_slots: Vec::new(),
        runq: Vec::new(),
        runq_head: 0,
        timers: BinaryHeap::new(),
        timer_count: 0,
        next_turn: Vec::new(),
        clock: now,
        seed: 0,
        budget_units: 0,
        budget_ns: 8 * MS,
        turn_start: 0,
        turn_units: 0,
        scope_serial: 0,
        on_main_for: std::ptr::null_mut(),
        on_end: None,
        on_cancel: None,
        run_defer: None,
        release_conn: None,
        propagate_crash: false,
        watch_waits: 100,
        watch_hosts: 1000,
        watch_ns: 100 * MS,
        busy_hosts: 0,
        busy_ns: 0,
        stats: Stats::default(),
        measure_depth: false,
    });
    unsafe { *INSTANCE.0.get() = Box::into_raw(s) };
    guard::set_abandon_hook(abandon_hook);
    guard::install();
}

/// Release every task left (dropping bodies, results and defers; a parked task's
/// frames and what they hold leak) and the stacks.
pub fn deinit() {
    let slots: Vec<*mut Task> = st().slots.clone();
    for t in slots {
        if !t.is_null() {
            destroy(t);
        }
    }
    unsafe {
        let p = *INSTANCE.0.get();
        *INSTANCE.0.get() = std::ptr::null_mut();
        drop(Box::from_raw(p));
    }
}

// ------------------------------------------------------------ table

pub fn get(id: TaskId) -> Option<*mut Task> {
    let s = st();
    let idx = (id & 0xFFFF_FFFF) as usize;
    if idx == 0 || idx > s.slots.len() {
        return None;
    }
    if s.gens[idx - 1] != (id >> 32) as u32 {
        return None;
    }
    let t = s.slots[idx - 1];
    if t.is_null() { None } else { Some(t) }
}

fn alloc(body: Body, parent: Option<TaskId>) -> *mut Task {
    let s = st();
    let idx = match s.free_slots.pop() {
        Some(i) => i as usize,
        None => {
            s.slots.push(std::ptr::null_mut());
            s.gens.push(0);
            s.slots.len() - 1
        }
    };
    let t = Box::into_raw(Box::new(Task {
        id: ((s.gens[idx] as u64) << 32) | (idx as u64 + 1),
        co: None,
        guard: (0, 0),
        yielder: std::ptr::null(),
        state: State::Runnable,
        body: Some(body),
        result: std::ptr::null_mut(),
        parent,
        scopes: Vec::new(),
        joiners: Vec::new(),
        orphan: false,
        why: None,
        canceled: false,
        wait_seq: 0,
        shielded: false,
        canceled_waits: 0,
        cancel_hosts: 0,
        cancel_at: 0,
        run_hosts: 0,
        run_start: 0,
        label: 0,
        info: std::ptr::null_mut(),
    }));
    s.slots[idx] = t;
    t
}

/// Free a task that is not running: drop its body, its result, what is left of its
/// scopes (defers unapplied) and its stack; the id goes stale.
fn destroy(t: *mut Task) {
    let task = tk(t);
    if let Some(b) = task.body.take() {
        drop_body(b);
    }
    if !task.result.is_null() {
        unsafe { (st().glue.decref)(task.result) };
        task.result = std::ptr::null_mut();
    }
    release_stack(t);
    let scopes = std::mem::take(&mut task.scopes);
    for mut sc in scopes {
        for d in sc.defers.drain(..) {
            unsafe { (st().glue.decref)(d.f) };
        }
        release_conns(t, &mut sc);
    }
    let idx = (task.id & 0xFFFF_FFFF) as usize - 1;
    let s = st();
    s.slots[idx] = std::ptr::null_mut();
    s.gens[idx] = s.gens[idx].wrapping_add(1);
    s.free_slots.push(idx as u32);
    unsafe { drop(Box::from_raw(t)) };
}

/// Give the stack of a task that will not run again back to the pool.
fn release_stack(t: *mut Task) {
    let task = tk(t);
    if let Some(mut co) = task.co.take() {
        if !co.done() {
            // A parked or abandoned task: its frames are never run again (no unwinding).
            unsafe { co.force_reset() };
        }
        let stack = co.into_stack();
        let s = st();
        if s.measure_depth {
            s.stats.deepest = s.stats.deepest.max(stack.resident_depth());
        }
        s.pool.release(stack);
    }
}

fn drop_body(b: Body) {
    match b {
        Body::Thunk(c) | Body::Unit(c) => unsafe { (st().glue.decref)(c) },
        Body::Native(n) => {
            if let Some(d) = n.on_drop {
                d();
            }
        }
    }
}

fn is_ended(t: *mut Task) -> bool {
    matches!(tk(t).state, State::Done | State::Crashed)
}

// ------------------------------------------------------------ scopes

/// The innermost scope of `t` (the body's is made on demand).
fn innermost(t: *mut Task) -> &'static mut Scope {
    let task = tk(t);
    if task.scopes.is_empty() {
        let s = st();
        s.scope_serial += 1;
        task.scopes.push(Scope::new(s.scope_serial));
    }
    task.scopes.last_mut().unwrap()
}

fn current_or(what: &str) -> *mut Task {
    let c = st().current;
    if c.is_null() {
        guard::fatal(&format!("{what} on the main stack"));
    }
    c
}

/// From a task: open a scope; its id for `scope_close`.
pub fn scope_open() -> u64 {
    let me = current_or("scope_open!");
    innermost(me); // the body's scope comes first
    let s = st();
    s.scope_serial += 1;
    let id = s.scope_serial;
    tk(me).scopes.push(Scope::new(id));
    id
}

/// From a task: close scope `id` (and any narrower one left open): cancel its children
/// that still run, wait until they have ended, release them, run its defers. Not cut
/// short by a cancel of the task. False when `id` is not an open scope of the running
/// task (nothing happens).
pub fn scope_close(id: u64) -> bool {
    let me = current_or("scope_close!");
    if !tk(me).scopes.iter().any(|sc| sc.id == id) {
        return false;
    }
    while let Some(top) = tk(me).scopes.last().map(|sc| sc.id) {
        close_top(me);
        if top == id {
            break;
        }
    }
    true
}

/// Close the innermost scope of the running task (on its fiber).
fn close_top(me: *mut Task) {
    // Cancel what still runs (a child's own scope closes first, bottom-up).
    let kids: Vec<TaskId> = tk(me).scopes.last().unwrap().children.clone();
    for &cid in &kids {
        cancel(cid, "scope end");
    }
    // Wait for each (children cannot be added while the owner waits).
    tk(me).shielded = true;
    for &cid in &kids {
        while let Some(c) = get(cid) {
            if is_ended(c) {
                break;
            }
            let task = tk(me);
            task.wait_seq = task.wait_seq.wrapping_add(1);
            let seq = task.wait_seq;
            add_joiner(c, tk(me).id, seq);
            park();
        }
    }
    tk(me).shielded = false;
    let mut sc = tk(me).scopes.pop().unwrap();
    release_children(&mut sc);
    release_conns(me, &mut sc);
    if !sc.defers.is_empty() {
        let scp: *mut Scope = &mut sc;
        let mut run = move || run_defers(me, unsafe { &mut *scp });
        call_on_main(&mut run);
    }
}

/// Release the ended children of a closed scope; detach the others (they are released
/// when they end).
fn release_children(sc: &mut Scope) {
    for cid in std::mem::take(&mut sc.children) {
        if let Some(c) = get(cid) {
            if is_ended(c) {
                destroy(c);
            } else {
                tk(c).orphan = true;
            }
        }
    }
}

/// The connections of an ending scope, last first.
fn release_conns(t: *mut Task, sc: &mut Scope) {
    while let Some(c) = sc.conns.pop() {
        if let Some(f) = st().release_conn {
            f(t, c);
        }
    }
}

/// From a task: the id of its innermost scope.
pub fn scope_id() -> u64 {
    innermost(current_or("a scope")).id
}

/// From a task: the host opened connection `conn` in its innermost scope.
pub fn add_conn(conn: u64) {
    let me = current_or("a connection");
    innermost(me).conns.push(conn);
}

/// On the main stack: the defers of `sc`, last first; each is dropped after.
fn run_defers(t: *mut Task, sc: &mut Scope) {
    while let Some(d) = sc.defers.pop() {
        if let Some(f) = st().run_defer {
            f(t, d);
        }
        unsafe { (st().glue.decref)(d.f) };
    }
}

/// On the main stack, for a task that will not run again: every scope from the
/// innermost, its children canceled and detached, its defers run.
fn drop_scopes(t: *mut Task) {
    while let Some(mut sc) = tk(t).scopes.pop() {
        for cid in sc.children.clone() {
            cancel(cid, "parent crashed");
        }
        release_children(&mut sc);
        release_conns(t, &mut sc);
        run_defers(t, &mut sc);
    }
}

/// From a task: add a defer (owned) to its innermost scope.
pub fn add_defer(d: Defer) {
    let me = current_or("a defer");
    innermost(me).defers.push(d);
}

fn add_joiner(t: *mut Task, id: TaskId, seq: u32) {
    let task = tk(t);
    if let Some(j) = task.joiners.iter_mut().find(|j| j.id == id) {
        j.seq = seq;
        return;
    }
    task.joiners.push(Waker { id, seq });
}

// ------------------------------------------------------------ API

/// A new task, runnable. From a task it is a child of that task's innermost scope;
/// from the main stack it has no parent (its owner calls `release`). The body is owned.
pub fn spawn(body: Body) -> TaskId {
    spawn_info(body, std::ptr::null_mut())
}

pub fn spawn_info(body: Body, info: *mut c_void) -> TaskId {
    let parent = st().current;
    let t = alloc(body, if parent.is_null() { None } else { Some(tk(parent).id) });
    tk(t).info = info;
    if !parent.is_null() {
        let id = tk(t).id;
        innermost(parent).children.push(id);
    }
    st().stats.spawned += 1;
    push_runnable(t);
    tk(t).id
}

/// A new runnable task with no parent, released when it ends (after `on_end`).
pub fn spawn_detached(body: Body, info: *mut c_void) -> TaskId {
    let t = alloc(body, None);
    let task = tk(t);
    task.orphan = true;
    task.info = info;
    st().stats.spawned += 1;
    push_runnable(t);
    task.id
}

/// Wait (on a task) until `id` ends. A cancellation point: `Canceled` when the waiter
/// is canceled (or `id` is stale).
pub fn join(id: TaskId) -> JoinResult {
    let me = current_or("join");
    loop {
        let Some(t) = get(id) else { return JoinResult::Canceled };
        match tk(t).state {
            State::Done => return JoinResult::Done,
            State::Crashed => return JoinResult::Crashed,
            State::Runnable | State::Waiting => {
                if t == me {
                    guard::fatal("a task joined itself");
                }
                let Some(seq) = begin_wait() else { return JoinResult::Canceled };
                add_joiner(t, tk(me).id, seq);
                if !end_wait() {
                    return JoinResult::Canceled;
                }
            }
        }
    }
}

/// Wait (on a task) until one of `ids` has ended (a stale id has): its index (0 for
/// none). A cancellation point: None when the waiter is canceled.
pub fn first(ids: &[TaskId]) -> Option<usize> {
    let me = current_or("first");
    if ids.is_empty() {
        return Some(0);
    }
    loop {
        for (k, &id) in ids.iter().enumerate() {
            let Some(t) = get(id) else { return Some(k) };
            if is_ended(t) {
                return Some(k);
            }
            if t == me {
                guard::fatal("a task waited for itself");
            }
        }
        let seq = begin_wait()?;
        for &id in ids {
            add_joiner(get(id).unwrap(), tk(me).id, seq);
        }
        if !end_wait() {
            return None;
        }
    }
}

/// The result thunk of a done task, with one more reference for the caller.
pub fn take(id: TaskId) -> Option<Callable> {
    let t = get(id)?;
    let task = tk(t);
    if task.state != State::Done || task.result.is_null() {
        return None;
    }
    unsafe { (st().glue.incref)(task.result) };
    Some(task.result)
}

/// Wait (on a task) for `ns` nanoseconds. False when the task is canceled (at once if
/// it already was).
pub fn sleep_for(ns: u64) -> bool {
    let me = current_or("sleep");
    let Some(seq) = begin_wait() else { return false };
    let s = st();
    let at = (s.clock)().saturating_add(ns);
    let tie = next_tie();
    add_timer(at, tie, tk(me).id, seq);
    end_wait()
}

/// Begin a wait of the running task: its token for `wake_if`, or None when the task is
/// canceled (the wait gives "canceled" at once; the watchdog counts it). Then `end_wait`.
pub fn begin_wait() -> Option<u32> {
    let me = current_or("a wait");
    let task = tk(me);
    task.run_hosts = 0;
    if task.canceled {
        canceled_wait(me);
        return None;
    }
    task.wait_seq = task.wait_seq.wrapping_add(1);
    Some(task.wait_seq)
}

/// A wait of a canceled task: the watchdog abandons it after `watch_waits`.
fn canceled_wait(me: *mut Task) {
    let task = tk(me);
    task.canceled_waits += 1;
    let w = st().watch_waits;
    if w != 0 && task.canceled_waits > w {
        guard::abandon(Reason::Watchdog);
    }
}

/// Park until woken; false when the task was canceled.
pub fn end_wait() -> bool {
    let me = st().current;
    park();
    !tk(me).canceled
}

/// Begin a wait that a cancel does not cut short: the host finishing what a cancel
/// started (a canceled `run` waits until its child is reaped, a scope's end until its
/// spawned child is). Works on a canceled task too. Its token for `wake_if`; then
/// `end_shielded_wait` (a token that is not waited for is harmless).
pub fn begin_shielded_wait() -> u32 {
    let me = current_or("a shielded wait");
    let task = tk(me);
    task.run_hosts = 0;
    task.wait_seq = task.wait_seq.wrapping_add(1);
    task.wait_seq
}

/// Park in a shielded wait until woken (a cancel does not wake it; the host calls it
/// again until what it waits for happened). The time it took is the host's: the
/// watchdog's clock of a canceled task starts again after it.
pub fn end_shielded_wait() {
    let me = current_or("a shielded wait");
    tk(me).shielded = true;
    park();
    let task = tk(me);
    task.shielded = false;
    task.cancel_at = now();
    task.cancel_hosts = 0;
}

/// The task whose fiber runs now is `t`.
pub fn is_current(t: *mut Task) -> bool {
    running() && st().current == t
}

/// Wake task `id` if it still waits in the wait with token `seq`.
pub fn wake_if(id: TaskId, seq: u32) {
    if let Some(t) = get(id) {
        let task = tk(t);
        if task.state == State::Waiting && task.wait_seq == seq {
            push_runnable(t);
        }
    }
}

/// Let the other tasks and the frame run (R13). Returns at once while the turn has
/// budget; else the task runs again in the next turn. False when canceled.
pub fn yield_turn() -> bool {
    let me = current_or("yield");
    tk(me).run_hosts = 0;
    if tk(me).canceled {
        canceled_wait(me);
        return false;
    }
    if has_budget() {
        st().turn_units += 1;
        return true;
    }
    let seq = begin_wait().unwrap();
    let id = tk(me).id;
    st().next_turn.push(Waker { id, seq });
    end_wait()
}

/// Cancel task `id` and its descendants (bottom-up): mark each, and end its current
/// wait (it becomes runnable; the wait gives "canceled"), except a scope close's wait
/// for its children. A running or runnable task sees it at its next wait. `why` goes to
/// `on_cancel` (descendants get "parent canceled").
pub fn cancel(id: TaskId, why: &str) {
    let Some(t) = get(id) else { return };
    if is_ended(t) || tk(t).canceled {
        return;
    }
    let kids: Vec<TaskId> = tk(t).scopes.iter().flat_map(|sc| sc.children.iter().copied()).collect();
    for cid in kids {
        cancel(cid, "parent canceled");
    }
    let task = tk(t);
    task.canceled = true;
    task.cancel_at = now();
    task.cancel_hosts = 0;
    if let Some(f) = st().on_cancel {
        f(t, why);
    }
    let task = tk(t);
    if task.state == State::Waiting && !task.shielded {
        task.wait_seq = task.wait_seq.wrapping_add(1);
        push_runnable(t);
    }
}

/// At each host entry on a task (hosted functions): the watchdog (R15) and the busy
/// detector. May abandon the running task (before any host state is touched).
pub fn host_tick() {
    let me = st().current;
    if me.is_null() {
        return;
    }
    guard::TASK_CALLS.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let s = st();
    let task = tk(me);
    if !task.canceled {
        task.run_hosts += 1;
        let busy = if s.budget_units != 0 {
            s.busy_hosts != 0 && task.run_hosts > s.busy_hosts
        } else {
            s.busy_ns != 0 && now().saturating_sub(task.run_start) > s.busy_ns
        };
        if busy {
            let id = task.id;
            cancel(id, "watchdog: runs without a wait");
        }
        return;
    }
    task.cancel_hosts += 1;
    let over = if s.budget_units != 0 {
        s.watch_hosts != 0 && task.cancel_hosts > s.watch_hosts
    } else {
        s.watch_ns != 0 && now().saturating_sub(task.cancel_at) > s.watch_ns
    };
    if over {
        guard::abandon(Reason::Watchdog);
    }
}

/// From a task: run `f` on the main stack now, then go on. Not a wait (no cancel
/// point, the turn goes on). For host code that must not run on a fiber (the engine
/// refresh, defers). On the main stack it just calls `f`.
pub fn call_on_main(f: &mut dyn FnMut()) {
    let me = st().current;
    if me.is_null() {
        return f();
    }
    // The pointer stays valid: this frame is suspended until the main stack ran it.
    let p: *mut (dyn FnMut() + '_) = f;
    let p: *mut (dyn FnMut() + 'static) = unsafe { std::mem::transmute(p) };
    suspend(me, Yield::Main(p));
}

/// The running task (its fiber), else the task whose `call_on_main` runs now.
pub fn current() -> Option<*mut Task> {
    let s = st();
    if !s.current.is_null() {
        Some(s.current)
    } else if !s.on_main_for.is_null() {
        Some(s.on_main_for)
    } else {
        None
    }
}

/// On a task's fiber now (not in its `call_on_main`).
pub fn on_task() -> bool {
    running() && !st().current.is_null()
}

fn has_budget() -> bool {
    let s = st();
    if s.budget_units != 0 {
        return s.turn_units < s.budget_units;
    }
    now().saturating_sub(s.turn_start) < s.budget_ns
}

fn next_tie() -> u64 {
    let s = st();
    s.timer_count += 1;
    if s.seed == 0 {
        return s.timer_count;
    }
    // splitmix64 of the seed and the start order.
    let mut z = s.seed.wrapping_mul(0x9E3779B97F4A7C15).wrapping_add(s.timer_count.wrapping_mul(0xBF58476D1CE4E5B9));
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
    z ^ (z >> 31)
}

fn add_timer(at: u64, tie: u64, id: TaskId, seq: u32) {
    st().timers.push(Reverse((at, tie, id, seq)));
}

/// A timer for the running task's wait `seq`, `ns` from now.
pub fn timer_in(ns: u64, seq: u32) {
    let me = current_or("a timer");
    let at = (st().clock)().saturating_add(ns);
    let tie = next_tie();
    add_timer(at, tie, tk(me).id, seq);
}

fn live_timer(id: TaskId, seq: u32) -> bool {
    match get(id) {
        Some(t) => tk(t).state == State::Waiting && tk(t).wait_seq == seq,
        None => false,
    }
}

/// Drop stale timers at the top of the heap.
fn prune_timers() {
    while let Some(&Reverse((_, _, id, seq))) = st().timers.peek() {
        if live_timer(id, seq) {
            break;
        }
        st().timers.pop();
    }
}

/// The deadline of the next live timer.
pub fn next_deadline() -> Option<u64> {
    prune_timers();
    st().timers.peek().map(|Reverse((at, ..))| *at)
}

/// Make runnable every task whose timer is due at `t_now`, in (deadline, tie) order.
pub fn wake_due(t_now: u64) {
    while let Some(&Reverse((at, _, id, seq))) = st().timers.peek() {
        if at > t_now {
            break;
        }
        st().timers.pop();
        if live_timer(id, seq) {
            push_runnable(get(id).unwrap());
        }
    }
}

/// Tasks runnable now (in the run queue).
pub fn runnable() -> usize {
    let s = st();
    s.runq.len() - s.runq_head
}

/// Tasks waiting for the next turn (`yield_turn` without budget).
pub fn yielded() -> usize {
    st().next_turn.len()
}

/// Switch from the running task to the scheduler until something wakes it. Host code
/// that parks keeps its `in_host` state across the switch.
pub fn park() {
    let me = current_or("park");
    tk(me).state = State::Waiting;
    suspend(me, Yield::Park);
}

fn suspend(me: *mut Task, y: Yield) {
    let h = guard::save_host();
    let yielder = tk(me).yielder;
    unsafe { (*yielder).suspend(y) };
    guard::restore_host(h);
}

/// Make a waiting task runnable (no effect on others).
pub fn wake(id: TaskId) {
    if let Some(t) = get(id) {
        if tk(t).state == State::Waiting {
            push_runnable(t);
        }
    }
}

pub fn state(id: TaskId) -> Option<State> {
    get(id).map(|t| tk(t).state)
}

/// Release a parentless task that has ended (or mark one that runs to be released).
pub fn release(id: TaskId) {
    if let Some(t) = get(id) {
        match tk(t).state {
            State::Done | State::Crashed => destroy(t),
            State::Runnable | State::Waiting => tk(t).orphan = true,
        }
    }
}

pub fn live() -> usize {
    st().slots.iter().filter(|t| !t.is_null()).count()
}

pub fn idle() -> bool {
    prune_timers();
    let s = st();
    s.runq_head == s.runq.len() && s.timers.is_empty() && s.next_turn.is_empty()
}

/// One loop turn of task work: wake due timers, resume every runnable task in FIFO
/// order until each waits or ends (at most `max_resumes`). Never blocks. Gives the ns
/// until the next timer, or None when no timer is set.
pub fn pump(max_resumes: usize) -> Option<u64> {
    if !st().current.is_null() {
        guard::fatal("pump on a task");
    }
    begin_turn();
    let mut n = 0;
    while runnable() > 0 && n < max_resumes {
        resume_next();
        n += 1;
    }
    end_turn()
}

/// One loop turn under the budget (R13): the tasks that yielded last turn and the due
/// timers become runnable, then runnable tasks resume in FIFO order while the turn has
/// budget. Gives what `pump` gives.
pub fn turn() -> Option<u64> {
    if !st().current.is_null() {
        guard::fatal("turn on a task");
    }
    begin_turn();
    while runnable() > 0 && has_budget() {
        st().turn_units += 1;
        resume_next();
    }
    end_turn()
}

fn begin_turn() {
    let s = st();
    s.turn_start = now();
    s.turn_units = 0;
    // Swap out first: a task that yields during this turn waits for the next.
    let nt = std::mem::take(&mut s.next_turn);
    for w in nt {
        wake_if(w.id, w.seq);
    }
    let t = (st().clock)();
    wake_due(t);
}

fn resume_next() {
    let s = st();
    let id = s.runq[s.runq_head];
    s.runq_head += 1;
    if let Some(t) = get(id) {
        resume_task(t);
    }
}

fn end_turn() -> Option<u64> {
    let s = st();
    if s.runq_head == s.runq.len() {
        s.runq.clear();
        s.runq_head = 0;
    } else if s.runq_head > 1024 && s.runq_head * 2 > s.runq.len() {
        s.runq.drain(..s.runq_head);
        s.runq_head = 0;
    }
    if s.runq_head < s.runq.len() || !s.next_turn.is_empty() {
        return Some(0);
    }
    let soon = next_deadline()?;
    Some(soon.saturating_sub((st().clock)()))
}

fn push_runnable(t: *mut Task) {
    tk(t).state = State::Runnable;
    st().runq.push(tk(t).id);
}

fn resume_task(t: *mut Task) {
    if tk(t).state != State::Runnable {
        return;
    }
    if tk(t).co.is_none() {
        let Some(stack) = st().pool.acquire() else {
            // No address space for a stack: the task crashes without running.
            let task = tk(t);
            task.why = Some(Reason::NoStack);
            st().stats.abandoned += 1;
            if let Some(b) = task.body.take() {
                drop_body(b);
            }
            finish(t, State::Crashed);
            ended(t);
            return;
        };
        let task = tk(t);
        task.guard = stack.guard_range();
        let tp = t as usize;
        task.co = Some(Coroutine::with_stack(stack, move |y: &Yielder<(), Yield>, ()| task_main(tp as *mut Task, y)));
    }
    st().stats.resumes += 1;
    let task = tk(t);
    task.run_hosts = 0;
    if st().busy_ns != 0 {
        task.run_start = now();
    }
    loop {
        st().current = t;
        let task = tk(t);
        let co = task.co.as_mut().unwrap();
        guard::enter_fiber(task.guard.0, task.guard.1, co.trap_handler());
        let r = co.resume(());
        guard::leave_fiber();
        st().current = std::ptr::null_mut();
        match r {
            CoroutineResult::Yield(Yield::Park) => break,
            CoroutineResult::Yield(Yield::Main(f)) => {
                // The task asked for host code on the main stack: run it, go back.
                st().on_main_for = t;
                unsafe { (*f)() };
                st().on_main_for = std::ptr::null_mut();
            }
            CoroutineResult::Yield(Yield::Abandon(why)) => {
                abandoned(t, why);
                break;
            }
            CoroutineResult::Return(Ret::Done) => break,
            CoroutineResult::Return(Ret::Abandoned(why)) => {
                abandoned(t, why);
                break;
            }
        }
    }
    if is_ended(t) {
        ended(t);
    }
}

/// The running task left for good (on its fiber, or a guard hit): no frame of it runs
/// again; the spawn closure goes (the dead frames borrowed it).
fn abandoned(t: *mut Task, why: Reason) {
    let task = tk(t);
    task.why = Some(why);
    task.shielded = false;
    let s = st();
    s.stats.abandoned += 1;
    if why == Reason::Watchdog {
        s.stats.watchdog += 1;
    }
    if let Some(b) = task.body.take() {
        drop_body(b);
    }
    finish(t, State::Crashed);
}

/// Back on the main stack after `t` ended: give its stack back, tear down what is left
/// of its scopes (an abandoned task), tell the host, release it if nobody can join it
/// any more, and (R14) abandon its parent.
fn ended(t: *mut Task) {
    release_stack(t);
    drop_scopes(t);
    if let Some(f) = st().on_end {
        f(t);
    }
    let task = tk(t);
    let pid = task.parent;
    let propagate = st().propagate_crash && task.state == State::Crashed && task.why != Some(Reason::Watchdog);
    let parent_gone = match pid {
        Some(p) => get(p).is_none(),
        None => false,
    };
    if task.orphan || parent_gone {
        destroy(t);
    }
    if propagate {
        if let Some(p) = pid.and_then(get) {
            if !is_ended(p) {
                abandon_parked(p, Reason::ChildCrashed);
            }
        }
    }
}

/// Abandon a task that is not running (parked or runnable): it never runs again; its
/// joiners wake; `ended` does the rest.
fn abandon_parked(t: *mut Task, why: Reason) {
    let task = tk(t);
    task.why = Some(why);
    st().stats.abandoned += 1;
    if let Some(b) = task.body.take() {
        drop_body(b);
    }
    finish(t, State::Crashed);
    ended(t);
}

/// Mark `t` ended and wake its joiners (in the order they joined).
fn finish(t: *mut Task, state: State) {
    let task = tk(t);
    task.state = state;
    let joiners = std::mem::take(&mut task.joiners);
    for j in joiners {
        wake_if(j.id, j.seq);
    }
}

fn task_main(t: *mut Task, y: &Yielder<(), Yield>) -> Ret {
    tk(t).yielder = y;
    let glue = st().glue;
    // The body stays in place while it runs: an abandon drops it (`drop_body`).
    match tk(t).body.as_mut().unwrap() {
        Body::Thunk(c) => {
            let c = *c;
            let mut out: Callable = std::ptr::null_mut();
            unsafe { (glue.call_unit)(c, &mut out as *mut Callable as *mut u8) };
            tk(t).body = None;
            unsafe { (glue.decref)(c) };
            tk(t).result = out;
        }
        Body::Unit(c) => {
            let c = *c;
            let mut out = [0u8; 16];
            unsafe { (glue.call_unit)(c, out.as_mut_ptr()) };
            tk(t).body = None;
            unsafe { (glue.decref)(c) };
        }
        Body::Native(n) => {
            let run = n.run.take().unwrap();
            run();
            tk(t).body = None;
        }
    }
    // The body's scope (and any left open) ends before the task does.
    while !tk(t).scopes.is_empty() {
        close_top(t);
    }
    finish(t, State::Done);
    Ret::Done
}

// ------------------------------------------------------------ a call alone on a fiber

thread_local! {
    /// The yielder of the fiber `run_on_stack` runs now on this thread (null: none). Per
    /// thread: the job threads of `core.Worker` (the host's `jobs.rs`) run fibers too.
    static ALONE: Cell<*const Yielder<(), Yield>> = const { Cell::new(std::ptr::null()) };
}

/// Run `f` now on a fiber stack of its own (`cfg`'s sizes), from the main stack, and come
/// back: not a task (no scheduler state, no turn, no other task runs, no wait). With or
/// without a scheduler (`init`). For a Roc call that must not end the process when it
/// crashes (dev mode's `keep.save` and `keep.load`, docs/DEV-MODEL-KEEP.md D4c-1): a crash
/// (`guard::abandon`), the canary or a guard hit ends `f` with `Err(reason)`; its frames
/// never run again, and what they held leaks, as an abandoned task's does (R14). The
/// fiber rules hold: only Roc and the code that calls it run in `f`; it must not wait,
/// call `call_on_main` or start tasks (fatal).
pub fn run_alone(cfg: Config, f: &mut dyn FnMut()) -> Result<(), Reason> {
    if guard::on_fiber() || !ALONE.with(|a| a.get()).is_null() || (running() && !st().current.is_null()) {
        guard::fatal("run_alone on a fiber");
    }
    // The guard's handler on this thread and the hook `abandon` switches away with
    // (both set again by `init`, to the same).
    guard::install();
    let Some(stack) = FiberStack::map(cfg.stack_size, cfg.guard_size) else { return Err(Reason::NoStack) };
    run_on_stack(stack, f).0
}

/// `run_alone` on a stack the caller keeps (given back with the result), on any thread whose
/// guard is set up (`guard::install` or `guard::adopt_job_thread`): the job threads of
/// `core.Worker` run each job so. The thread's own guard state is used; a stop
/// (`guard::interrupt`) ends `f` with `Err(Reason::Watchdog)`.
pub fn run_on_stack(stack: FiberStack, f: &mut dyn FnMut()) -> (Result<(), Reason>, FiberStack) {
    if guard::on_fiber() || !ALONE.with(|a| a.get()).is_null() {
        guard::fatal("run_on_stack on a fiber");
    }
    guard::set_abandon_hook(abandon_hook);
    let (lo, hi) = stack.guard_range();
    // The pointer stays valid: this frame waits until the fiber is done or abandoned.
    let fp: *mut (dyn FnMut() + '_) = f;
    let fp: *mut (dyn FnMut() + 'static) = unsafe { std::mem::transmute(fp) };
    let mut co: Co = Coroutine::with_stack(stack, move |y: &Yielder<(), Yield>, ()| {
        ALONE.with(|a| a.set(y));
        unsafe { (*fp)() };
        Ret::Done
    });
    guard::enter_fiber(lo, hi, co.trap_handler());
    let r = co.resume(());
    guard::leave_fiber();
    ALONE.with(|a| a.set(std::ptr::null()));
    let out = match r {
        CoroutineResult::Return(Ret::Done) => Ok(()),
        CoroutineResult::Return(Ret::Abandoned(why)) | CoroutineResult::Yield(Yield::Abandon(why)) => Err(why),
        CoroutineResult::Yield(_) => guard::fatal("run_alone: the call waited or asked for the main stack"),
    };
    if !co.done() {
        // Abandoned: its frames are never run again (no unwinding).
        unsafe { co.force_reset() };
    }
    (out, co.into_stack())
}

/// The guard's hook (crash, canary, watchdog on the fiber's own stack): switch away
/// for good; the main stack marks the task abandoned (or `run_alone` returns).
fn abandon_hook(why: Reason) -> ! {
    let alone = ALONE.with(|a| a.get());
    if !alone.is_null() {
        unsafe { (*alone).suspend(Yield::Abandon(why)) };
        guard::fatal("an abandoned call was resumed")
    }
    let me = st().current;
    if me.is_null() {
        guard::fatal("abandon with no running task");
    }
    let yielder = tk(me).yielder;
    unsafe { (*yielder).suspend(Yield::Abandon(why)) };
    guard::fatal("an abandoned task was resumed")
}

// ------------------------------------------------------------ tests

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;
    use std::sync::atomic::{AtomicIsize, Ordering};

    static LOCK: Mutex<()> = Mutex::new(());
    static FAKE_LIVE: AtomicIsize = AtomicIsize::new(0);
    thread_local! {
        static TRACE: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) };
        static DEFERS: std::cell::RefCell<Vec<u64>> = const { std::cell::RefCell::new(Vec::new()) };
    }
    static mut VCLOCK: u64 = 0;

    thread_local! {
        static HOLD_FREED: Cell<bool> = const { Cell::new(false) };
    }

    /// While `HOLD_FREED` is set on a thread, a block it frees is zeroed and never reused, so a read of a freed task sees zeros (runnable).
    struct ZeroOnFree;
    unsafe impl std::alloc::GlobalAlloc for ZeroOnFree {
        unsafe fn alloc(&self, l: std::alloc::Layout) -> *mut u8 {
            unsafe { std::alloc::System.alloc(l) }
        }
        unsafe fn dealloc(&self, p: *mut u8, l: std::alloc::Layout) {
            if HOLD_FREED.try_with(Cell::get).unwrap_or(false) {
                unsafe { p.write_bytes(0, l.size()) }
            } else {
                unsafe { std::alloc::System.dealloc(p, l) }
            }
        }
    }
    #[global_allocator]
    static ALLOC: ZeroOnFree = ZeroOnFree;

    fn vclock() -> u64 {
        unsafe { VCLOCK }
    }
    fn set_vclock(v: u64) {
        unsafe { VCLOCK = v }
    }

    fn note(c: char) {
        TRACE.with(|t| t.borrow_mut().push(c));
    }
    fn trace() -> String {
        TRACE.with(|t| t.borrow().clone())
    }

    /// A stand-in for erased Roc closures: a refcounted record with a native function.
    struct Fake {
        rc: isize,
        run: fn(*mut u8),
    }
    fn fake(run: fn(*mut u8)) -> Callable {
        FAKE_LIVE.fetch_add(1, Ordering::SeqCst);
        Box::into_raw(Box::new(Fake { rc: 1, run })) as Callable
    }
    unsafe fn f_call(f: Callable, ret: *mut u8) {
        unsafe { ((*(f as *mut Fake)).run)(ret) }
    }
    unsafe fn f_incref(f: Callable) {
        unsafe { (*(f as *mut Fake)).rc += 1 }
    }
    unsafe fn f_decref(f: Callable) {
        unsafe {
            let p = f as *mut Fake;
            (*p).rc -= 1;
            if (*p).rc == 0 {
                FAKE_LIVE.fetch_sub(1, Ordering::SeqCst);
                drop(Box::from_raw(p));
            }
        }
    }
    const GLUE: Glue = Glue { call_unit: f_call, incref: f_incref, decref: f_decref };

    fn setup(stack_kib: usize) -> std::sync::MutexGuard<'static, ()> {
        let g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
        guard::adopt_thread();
        init(GLUE, Config { stack_size: stack_kib * 1024, guard_size: 64 * 1024, ..Config::default() });
        TRACE.with(|t| t.borrow_mut().clear());
        DEFERS.with(|t| t.borrow_mut().clear());
        set_vclock(0);
        g
    }

    fn drain(max_turns: usize) {
        let mut turns = 0;
        while !idle() {
            assert!(turns <= max_turns, "step limit");
            turns += 1;
            match pump(10_000) {
                None => break,
                Some(d) if d > 0 => std::thread::sleep(std::time::Duration::from_nanos(d)),
                _ => {}
            }
        }
    }

    fn noop(_: *mut u8) {}
    fn result_seven(ret: *mut u8) {
        unsafe { *(ret as *mut Callable) = fake(noop) };
        note('c');
    }
    fn sleepy(ret: *mut u8) {
        note('s');
        sleep_for(2 * MS);
        note('S');
        unsafe { *(ret as *mut Callable) = fake(noop) };
    }

    #[test]
    fn spawn_sleep_join_twice_take() {
        let _g = setup(256);
        let out = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
        let o = out.clone();
        let rid = spawn(Body::Native(Native::new(move || {
            note('r');
            let a = spawn(Body::Thunk(fake(result_seven)));
            let b = spawn(Body::Thunk(fake(sleepy)));
            let _never = spawn(Body::Thunk(fake(result_seven)));
            for id in [b, a, a] {
                let r = join(id);
                o.borrow_mut().push(r);
            }
            let th = take(a).unwrap();
            unsafe { f_decref(th) };
            let r = join(0xdead_0000_0001);
            o.borrow_mut().push(r);
            note('R');
        })));
        drain(100);
        assert_eq!(state(rid), Some(State::Done));
        assert_eq!(trace(), "rcscSR");
        assert_eq!(*out.borrow(), vec![JoinResult::Done, JoinResult::Done, JoinResult::Done, JoinResult::Canceled]);
        assert_eq!(live(), 1);
        release(rid);
        assert_eq!(live(), 0);
        assert_eq!(FAKE_LIVE.load(Ordering::SeqCst), 0);
        assert_eq!(st().pool.in_use, 0);
        deinit();
    }

    #[inline(never)]
    #[allow(unconditional_recursion)]
    fn deep(n: u64) -> u64 {
        let mut pad = [0u64; 32];
        pad[(n % 32) as usize] = n;
        std::hint::black_box(&mut pad);
        pad[(n % 32) as usize].wrapping_add(deep(n.wrapping_add(1)))
    }
    #[inline(never)]
    #[allow(unconditional_recursion)]
    fn allocates_deep(n: u64) -> u64 {
        let mut pad = [0u64; 32];
        pad[(n % 32) as usize] = n;
        guard::canary(); // what roc_alloc does first
        std::hint::black_box(&mut pad);
        pad[(n % 32) as usize].wrapping_add(allocates_deep(n.wrapping_add(1)))
    }

    /// `run_alone` (dev mode's keep calls, D4c-1): a call that returns, a crash, a guard
    /// hit and the canary each come back to the caller, with and without a scheduler;
    /// with one, its tasks are untouched and run on afterwards.
    #[test]
    fn run_alone_returns_or_abandons() {
        let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
        guard::adopt_thread();
        let cfg = Config { stack_size: 512 * 1024, guard_size: 64 * 1024, ..Config::default() };
        let mut n = 0;
        assert_eq!(run_alone(cfg, &mut || n += 1), Ok(()));
        assert_eq!(n, 1);
        assert!(!guard::on_fiber());
        assert_eq!(run_alone(cfg, &mut || guard::abandon(Reason::Crash)), Err(Reason::Crash));
        assert_eq!(run_alone(cfg, &mut || { std::hint::black_box(deep(0)); }), Err(Reason::GuardHit));
        assert_eq!(run_alone(cfg, &mut || { std::hint::black_box(allocates_deep(0)); }), Err(Reason::Canary));
        assert!(!guard::on_fiber());
        // With a scheduler and a parked task: the task is not run by the call, and runs on.
        drop(_g);
        let _g = setup(256);
        let t = spawn(Body::Native(Native::new(|| {
            note('a');
            sleep_for(MS);
            note('b');
        })));
        pump(10);
        assert_eq!(trace(), "a");
        assert_eq!(run_alone(cfg, &mut || guard::abandon(Reason::Crash)), Err(Reason::Crash));
        assert_eq!(run_alone(cfg, &mut || note('x')), Ok(()));
        assert_eq!(trace(), "ax");
        drain(100);
        assert_eq!(trace(), "axb");
        assert_eq!(state(t), Some(State::Done));
        release(t);
        assert_eq!(st().stats.abandoned, 0);
        assert_eq!(st().pool.in_use, 0);
        deinit();
    }

    /// The guard is per thread (GPU8): thread B is on a fiber when thread A enters one of its
    /// own; then B overflows its stack. B's guard hit ends only B's call, and A's call goes on.
    /// With one guard state per process, A's entry would replace B's guard and B's fault would
    /// kill the process.
    #[test]
    fn guard_is_per_thread() {
        use std::sync::mpsc::channel;
        // The guard counters are the process's: no other fiber test runs meanwhile.
        let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let cfg = Config { stack_size: 512 * 1024, guard_size: 64 * 1024, ..Config::default() };
        let (b_in, b_in_rx) = channel::<()>();
        let (a_in, a_in_rx) = channel::<()>();
        let (b_done, b_done_rx) = channel::<Result<(), Reason>>();
        let b = std::thread::spawn(move || {
            guard::adopt_thread();
            let stack = FiberStack::map(cfg.stack_size, cfg.guard_size).unwrap();
            let (r, _) = run_on_stack(stack, &mut || {
                b_in.send(()).unwrap();
                a_in_rx.recv().unwrap();
                std::hint::black_box(deep(0));
            });
            assert!(!guard::on_fiber());
            b_done.send(r).unwrap();
        });
        b_in_rx.recv().unwrap();
        guard::adopt_thread();
        let stack = FiberStack::map(cfg.stack_size, cfg.guard_size).unwrap();
        let mut got = None;
        let (r, _) = run_on_stack(stack, &mut || {
            a_in.send(()).unwrap();
            got = Some(b_done_rx.recv().unwrap());
            assert!(guard::on_fiber());
        });
        assert_eq!(r, Ok(()));
        assert_eq!(got, Some(Err(Reason::GuardHit)));
        b.join().unwrap();
    }

    /// A stop (`guard::interrupt`) ends a pure loop on a job thread's fiber, and a stop that
    /// comes in host code ends the fiber at the last `leave_host`.
    #[test]
    fn interrupt_stops_a_pure_loop() {
        use std::sync::atomic::AtomicUsize;
        use std::sync::mpsc::channel;
        let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
        guard::install_stop();
        let cfg = Config { stack_size: 512 * 1024, guard_size: 64 * 1024, ..Config::default() };
        for in_host in [false, true] {
            let (tid_tx, tid_rx) = channel::<(guard::ThreadId, &'static AtomicUsize)>();
            let h = std::thread::spawn(move || {
                let mut alt = vec![0u8; 64 * 1024];
                let tid = guard::adopt_job_thread(&mut alt);
                let spins: &'static AtomicUsize = Box::leak(Box::new(AtomicUsize::new(0)));
                let stack = FiberStack::map(cfg.stack_size, cfg.guard_size).unwrap();
                let (r, _) = run_on_stack(stack, &mut || {
                    guard::set_stoppable(true);
                    tid_tx.send((tid, spins)).unwrap();
                    if in_host {
                        // Host code: the stop waits for the end of it.
                        guard::enter_host();
                        while !STOPPED_IN_HOST.load(Ordering::Relaxed) {
                            spins.fetch_add(1, Ordering::Relaxed);
                        }
                        guard::leave_host();
                        return;
                    }
                    loop {
                        spins.fetch_add(1, Ordering::Relaxed);
                    }
                });
                guard::leave_job_thread();
                drop(alt);
                r
            });
            let (tid, spins) = tid_rx.recv().unwrap();
            while spins.load(Ordering::Relaxed) < 2000 {
                std::thread::yield_now();
            }
            guard::interrupt(tid);
            if in_host {
                std::thread::sleep(std::time::Duration::from_millis(20));
                STOPPED_IN_HOST.store(true, Ordering::Relaxed);
            }
            // A stop that does nothing fails here in 20 s, not by a hang.
            let end = std::time::Instant::now() + std::time::Duration::from_secs(20);
            while !h.is_finished() {
                assert!(std::time::Instant::now() < end, "the fiber did not stop in 20 s");
                std::thread::yield_now();
            }
            assert_eq!(h.join().unwrap(), Err(Reason::Watchdog));
            STOPPED_IN_HOST.store(false, Ordering::Relaxed);
        }
    }
    static STOPPED_IN_HOST: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

    #[test]
    fn crash_guard_hit_and_canary_abandon_only_their_tasks() {
        let _g = setup(512);
        let g0 = guard::GUARD_HITS.load(Ordering::Relaxed);
        let c0 = guard::CANARY_HITS.load(Ordering::Relaxed);
        let out = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
        let o = out.clone();
        let rid = spawn(Body::Native(Native::new(move || {
            let v = spawn(Body::Native(Native::new(|| {
                sleep_for(MS);
                note('v');
            })));
            let x = spawn(Body::Native(Native::new(|| {
                note('x');
                guard::abandon(Reason::Crash);
            })));
            let ov = spawn(Body::Native(Native::new(|| {
                note('o');
                std::hint::black_box(deep(0));
            })));
            let k = spawn(Body::Native(Native::new(|| {
                note('k');
                std::hint::black_box(allocates_deep(0));
            })));
            for id in [x, ov, k, v] {
                let r = join(id);
                o.borrow_mut().push(r);
            }
        })));
        drain(100);
        assert_eq!(state(rid), Some(State::Done));
        assert_eq!(*out.borrow(), vec![JoinResult::Crashed, JoinResult::Crashed, JoinResult::Crashed, JoinResult::Done]);
        assert_eq!(trace(), "xokv");
        assert_eq!(guard::GUARD_HITS.load(Ordering::Relaxed), g0 + 1);
        assert_eq!(guard::CANARY_HITS.load(Ordering::Relaxed), c0 + 1);
        assert_eq!(st().stats.abandoned, 3);
        release(rid);
        assert_eq!(st().pool.in_use, 0);
        deinit();
    }

    #[test]
    fn cancel_ends_the_wait_and_later_waits_give_canceled() {
        let _g = setup(256);
        st().clock = vclock;
        let id = spawn_detached(
            Body::Native(Native::new(|| {
                note('a');
                if !sleep_for(1000 * MS) {
                    note('A');
                }
                if !sleep_for(1) {
                    note('B');
                }
                if !yield_turn() {
                    note('C');
                }
            })),
            std::ptr::null_mut(),
        );
        turn();
        assert_eq!(trace(), "a");
        assert!(next_deadline().is_some());
        cancel(id, "test");
        turn();
        assert_eq!(trace(), "aABC");
        assert_eq!(live(), 0);
        assert!(next_deadline().is_none());
        assert!(idle());
        deinit();
    }

    #[test]
    fn a_shielded_wait_outlasts_a_cancel() {
        let _g = setup(256);
        st().clock = vclock;
        static TOKEN: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        let id = spawn_detached(
            Body::Native(Native::new(|| {
                note('a');
                if !sleep_for(1000 * MS) {
                    note('A');
                }
                // Canceled now: an ordinary wait gives "canceled" at once, a shielded one
                // waits until the host wakes it.
                TOKEN.store(begin_shielded_wait(), std::sync::atomic::Ordering::Relaxed);
                end_shielded_wait();
                note('S');
                if !sleep_for(1) {
                    note('B');
                }
            })),
            std::ptr::null_mut(),
        );
        turn();
        cancel(id, "test");
        turn();
        assert_eq!(trace(), "aA");
        assert_eq!(live(), 1);
        cancel(id, "again"); // no effect on the shielded wait
        turn();
        assert_eq!(trace(), "aA");
        wake_if(id, TOKEN.load(std::sync::atomic::Ordering::Relaxed));
        turn();
        assert_eq!(trace(), "aASB");
        assert_eq!(live(), 0);
        deinit();
    }

    #[test]
    fn turn_budget() {
        let _g = setup(256);
        st().budget_units = 4;
        for c in ['a', 'b'] {
            spawn_detached(
                Body::Native(Native::new(move || {
                    for _ in 0..3 {
                        note(c);
                        yield_turn();
                    }
                })),
                std::ptr::null_mut(),
            );
        }
        turn();
        assert_eq!(trace(), "aaa");
        assert_eq!(runnable(), 1);
        turn();
        assert_eq!(trace(), "aaabbb");
        assert!(idle());
        assert_eq!(live(), 0);
        deinit();
    }

    fn tie_order(seed: u64) -> String {
        let _g = setup(256);
        st().clock = vclock;
        st().seed = seed;
        for c in ['a', 'b', 'c', 'd'] {
            spawn_detached(
                Body::Native(Native::new(move || {
                    sleep_for(10);
                    note(c);
                })),
                std::ptr::null_mut(),
            );
        }
        turn();
        set_vclock(10);
        turn();
        assert!(idle());
        let t = trace();
        deinit();
        t
    }

    #[test]
    fn same_time_timers_order() {
        assert_eq!(tie_order(0), "abcd");
        let s1 = tie_order(1);
        assert_eq!(s1, tie_order(1));
        assert!((2..12).any(|s| tie_order(s) != "abcd"));
    }

    #[test]
    fn call_on_main_runs_on_the_main_stack() {
        let _g = setup(256);
        let flag = std::rc::Rc::new(std::cell::Cell::new(false));
        let f = flag.clone();
        spawn_detached(
            Body::Native(Native::new(move || {
                note('x');
                let mut on = || f.set(!guard::on_fiber());
                call_on_main(&mut on);
                note(if guard::on_fiber() { 'y' } else { 'n' });
            })),
            std::ptr::null_mut(),
        );
        turn();
        assert!(flag.get());
        assert_eq!(trace(), "xy");
        assert_eq!(live(), 0);
        deinit();
    }

    fn record_defer(_: *mut Task, d: Defer) {
        DEFERS.with(|v| v.borrow_mut().push(d.tag));
    }
    fn fake_defer(tag: u64) -> Defer {
        Defer { tag, f: fake(noop), writes: u64::MAX }
    }
    fn long_sleeper() {
        note('l');
        if !sleep_for(1000) {
            note('L');
        }
    }

    #[test]
    fn scope_close_cancels_waits_and_runs_defers_last_first() {
        let _g = setup(256);
        st().clock = vclock;
        st().run_defer = Some(record_defer);
        spawn_detached(
            Body::Native(Native::new(|| {
                add_defer(fake_defer(1));
                let id = scope_open();
                add_defer(fake_defer(2));
                add_defer(fake_defer(3));
                let a = spawn(Body::Native(Native::new(long_sleeper)));
                yield_turn();
                note('c');
                scope_close(id);
                note(if get(a).is_none() { 'r' } else { 'R' });
            })),
            std::ptr::null_mut(),
        );
        for _ in 0..4 {
            turn();
        }
        assert_eq!(trace(), "clLr");
        assert_eq!(DEFERS.with(|v| v.borrow().clone()), vec![3, 2, 1]);
        assert_eq!(live(), 0);
        assert_eq!(FAKE_LIVE.load(Ordering::SeqCst), 0);
        deinit();
    }

    fn record_conn(_: *mut Task, c: u64) {
        note(char::from(b'0' + c as u8));
    }
    fn conn_defer(_: *mut Task, _: Defer) {
        note('d');
    }

    #[test]
    fn a_scope_releases_connections_after_children_before_defers() {
        let _g = setup(256);
        st().clock = vclock;
        st().run_defer = Some(conn_defer);
        st().release_conn = Some(record_conn);
        let root = spawn_detached(
            Body::Native(Native::new(|| {
                add_conn(8);
                let id = scope_open();
                add_conn(6);
                add_conn(7);
                add_defer(fake_defer(1));
                spawn(Body::Native(Native::new(long_sleeper)));
                yield_turn();
                scope_close(id);
                note('c');
                if !sleep_for(1000) {
                    note('C');
                }
            })),
            std::ptr::null_mut(),
        );
        for _ in 0..4 {
            turn();
        }
        assert_eq!(trace(), "lL76dc");
        cancel(root, "test");
        for _ in 0..2 {
            turn();
        }
        assert_eq!(trace(), "lL76dcC8");
        assert_eq!(live(), 0);
        assert_eq!(FAKE_LIVE.load(Ordering::SeqCst), 0);
        deinit();
    }

    #[test]
    fn first_and_join_are_cancellation_points() {
        let _g = setup(256);
        st().clock = vclock;
        let out = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
        let o = out.clone();
        let id = spawn_detached(
            Body::Native(Native::new(move || {
                let slow = spawn(Body::Native(Native::new(|| {
                    sleep_for(10);
                    note('a');
                })));
                let fast = spawn(Body::Native(Native::new(|| note('b'))));
                let k = first(&[slow, fast]).unwrap();
                o.borrow_mut().push(k);
                let k = first(&[slow]).unwrap_or(99);
                o.borrow_mut().push(k);
                let j = join(slow) as usize;
                o.borrow_mut().push(j);
            })),
            std::ptr::null_mut(),
        );
        turn();
        turn();
        assert_eq!(out.borrow()[0], 1);
        cancel(id, "test");
        for _ in 0..3 {
            turn();
        }
        assert_eq!(out.borrow()[1], 99);
        assert_eq!(out.borrow()[2], JoinResult::Done as usize);
        assert_eq!(live(), 0);
        deinit();
    }

    #[test]
    fn r14_a_crash_abandons_its_ancestors() {
        let _g = setup(256);
        st().clock = vclock;
        st().propagate_crash = true;
        st().run_defer = Some(record_defer);
        spawn_detached(
            Body::Native(Native::new(|| {
                let m = spawn(Body::Native(Native::new(|| {
                    add_defer(fake_defer(7));
                    let c = spawn(Body::Native(Native::new(|| {
                        sleep_for(5);
                        note('x');
                        guard::abandon(Reason::Crash);
                    })));
                    spawn(Body::Native(Native::new(|| {
                        sleep_for(10);
                        note('s');
                    })));
                    join(c);
                    note('M');
                })));
                join(m);
                note('T');
            })),
            std::ptr::null_mut(),
        );
        spawn_detached(
            Body::Native(Native::new(|| {
                sleep_for(20);
                note('v');
            })),
            std::ptr::null_mut(),
        );
        turn();
        set_vclock(5);
        turn();
        turn();
        set_vclock(20);
        turn();
        turn();
        assert_eq!(trace(), "xsv");
        assert_eq!(DEFERS.with(|v| v.borrow().clone()), vec![7]);
        assert_eq!(st().stats.abandoned, 3);
        assert_eq!(live(), 0);
        assert_eq!(st().pool.in_use, 0);
        assert_eq!(FAKE_LIVE.load(Ordering::SeqCst), 0);
        deinit();
    }

    #[test]
    fn r14_a_root_woken_by_its_crashed_child_and_then_released_is_not_resumed() {
        let _g = setup(256);
        st().clock = vclock;
        st().propagate_crash = true;
        HOLD_FREED.with(|h| h.set(true));
        spawn_detached(
            Body::Native(Native::new(|| {
                let c = spawn(Body::Native(Native::new(|| {
                    sleep_for(5);
                    note('x');
                    guard::abandon(Reason::Crash);
                })));
                join(c);
                note('J'); // never: abandoned with its child
            })),
            std::ptr::null_mut(),
        );
        turn();
        set_vclock(5);
        // The crash wakes the root (its join), then the root is abandoned and released in the same turn: the run queue still names it.
        turn();
        turn();
        HOLD_FREED.with(|h| h.set(false));
        assert_eq!(trace(), "x");
        assert_eq!(st().stats.abandoned, 2);
        assert_eq!(st().stats.resumes, 3); // the root once, the child twice
        assert_eq!(live(), 0);
        assert_eq!(st().pool.in_use, 0);
        deinit();
    }

    #[test]
    fn r15_the_watchdog_abandons_a_canceled_task_that_keeps_waiting() {
        let _g = setup(256);
        st().budget_units = 4;
        let id = spawn_detached(
            Body::Native(Native::new(|| {
                loop {
                    yield_turn(); // swallows "canceled"
                }
            })),
            std::ptr::null_mut(),
        );
        for _ in 0..3 {
            turn();
        }
        assert!(get(id).is_some());
        cancel(id, "test");
        turn();
        assert_eq!(live(), 0);
        assert_eq!(st().stats.watchdog, 1);
        deinit();
    }
}
