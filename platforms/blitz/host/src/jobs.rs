//! Byte jobs of `core.Worker` on the Blitz host (docs/design/gpu-worker-design.md 7.3, row
//! GPU8): call kinds 140 (submit), 141 (wait) and 142 (cancel) over a pool of threads. The Rust
//! port of `hostlib/jobs/jobs.zig` (macOS, iOS, Android): the same rules, statuses and texts.
//! A job is a message: its name, a 0 byte, its input. A thread runs it through the host's `run`
//! (the app's `roc_job`) on a fiber of its own and gives back a `Ran`: the output or why, with the
//! status out of band (perf-010 P13). The message is a host copy; the output is the job's own Roc
//! list, moved to the main thread with no copy (`Held`) and dropped there.
//!
//! | Part | Rule |
//! | --- | --- |
//! | Pool | at most `limit` lanes (the cores less one, 1 to 16; `BOINK_WORKERS`; the spec step `worker-pool N`); one FIFO of tickets (a job, or a fork with chunks left) under `M`; idle lanes wait on `WORK` and take the first ticket; only the main thread starts lanes (`pump`) |
//! | Forks | docs/design/perf/worker-fork-join.md 5.1 (`jobs/fork.rs`): a service step that forks puts a `Run` ticket in the queue and runs chunks too; a lane takes chunks with one atomic add, on a context of its own for each port and kernel; the results go to the join in chunk order; `BOINK_FORK_SHUFFLE=SEED` runs each fork on its service thread in a seeded random order |
//! | Guard | a thread calls `guard::adopt_job_thread` (its own guard state and alternate signal stack) and runs each job with `sched::run_on_stack`: the canary, a guard hit and `roc_crashed` lose only that job |
//! | Stop | a cancel (`Stop`) or a timeout sets the stop flag and calls `guard::interrupt` (SIGUSR2; on Windows a suspend and a new context): Roc code is left at once, host code when it ends; the thread then ends, and what the job held leaks |
//! | Finish | a canceled `Finish` job runs on (at most `FINISH_NS` with no timeout); its answer is dropped |
//! | Answers | a thread queues its reply and calls `wake` (real mode: a completion `JOB_TASK`); the simulation has no wake: the spec step `await-work` delivers |
//! | Deadlines | from the request, on the scheduler's clock: the task layer calls `expire` and merges `next_deadline` into its waits |
//! | Heap | a job's Roc allocations are not in the host's counters (`roc.rs`): a stopped job leaks them |
//!
//! | Services | `core.Worker.Service` (kinds 150 to 152): a thread and a `Run` box of its own per port, outside the pool (`jobs/services.rs`) |
//!
//! Everything but the thread code and the runtime hooks (`roc`, `check`, `lost`, `on_thread`,
//! `on_job`) is for the main thread.

use boink_sched::fiber::FiberStack;
use boink_sched::guard::{self, Reason};
use boink_sched::sched;
use std::cell::{Cell, RefCell, UnsafeCell};
use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::Duration;

mod fork;
mod services;
pub use services::{Event, ROC_HOOKS, ask, close, enable, enabled, open, post};

/// A job's fiber stack: reserved, committed as it is used.
const JOB_STACK: usize = 16 * 1024 * 1024;
const JOB_GUARD: usize = 256 * 1024;
/// The thread's own stack: it waits and switches; Roc runs on the fiber.
const THREAD_STACK: usize = 512 * 1024;
/// The alternate signal stack of a thread.
const ALT_STACK: usize = 64 * 1024;
/// How long a canceled `Finish` job may run on with no timeout.
const FINISH_NS: u64 = 600 * 1_000_000_000;
const MS: u64 = 1_000_000;

/// The completion that a reply waits (real mode): `drain` calls `deliver`.
pub const JOB_TASK: u64 = u64::MAX - 3;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Waiter {
    pub task: u64,
    pub seq: u32,
}

/// A job's output that the pool holds with no copy: the job's own Roc list (`roc_run`), dropped
/// with `drop` when the job goes (on the main thread, or on the job thread at its end).
pub struct Held {
    list: RList,
    drop: fn(RList),
}

impl Held {
    pub fn new(list: RList, drop: fn(RList)) -> Held {
        Held { list, drop }
    }

    /// The bytes: a Roc list's data pointer and length.
    pub fn bytes(&self) -> &[u8] {
        if self.list.b == 0 {
            return &[];
        }
        // SAFETY: a Roc list of bytes that this holder keeps alive.
        unsafe { std::slice::from_raw_parts(self.list.a as *const u8, self.list.b) }
    }

    /// The list, still owned by this holder.
    pub fn list(&self) -> RList {
        self.list
    }
}

impl Drop for Held {
    fn drop(&mut self) {
        (self.drop)(self.list);
    }
}

// SAFETY: a unique Roc list (or static data) whose holder moves it from the job thread to the main
// thread; only the holder touches its refcount.
unsafe impl Send for Held {}

/// What a job gives back (`Config::run`): its output, or why it failed (`ok` false). With `hold`
/// the output is the job's own list, moved with no copy (perf-010 P13); else it is `body`.
pub struct Ran {
    pub ok: bool,
    pub body: Vec<u8>,
    pub hold: Option<Held>,
}

impl Ran {
    pub fn ok(body: Vec<u8>) -> Ran {
        Ran { ok: true, body, hold: None }
    }
    pub fn err(why: Vec<u8>) -> Ran {
        Ran { ok: false, body: why, hold: None }
    }
}

pub struct Config {
    /// On a job thread, on its fiber: the answer of the app's `roc_job` for the message. It
    /// marks its Roc call with `roc(true)` and `roc(false)`.
    pub run: fn(&[u8]) -> Ran,
    /// On a job thread: a reply waits; the host calls `deliver` soon on the main thread. None
    /// in the simulation (`wait_reply`).
    pub wake: Option<Arc<dyn Fn() + Send + Sync>>,
    /// The scheduler's clock in ns (the virtual clock in the simulation).
    pub clock: fn() -> u64,
    /// The asking task waits no more (`set_waiter`): wake it.
    pub notify: fn(Waiter),
}

/// A Roc list as the pool holds it (a chunk, a result, the shared or the constant bytes of a
/// fork): three words that only the hooks read. Each one is owned by one holder.
#[derive(Clone, Copy, Default, Debug)]
#[repr(C)]
pub struct RList {
    pub a: usize,
    pub b: usize,
    pub c: usize,
}

/// A fork of a service step (docs/design/perf/worker-fork-join.md 5.1): the pool runs kernel
/// `kernel` on each chunk, then gives the results in chunk order to `join`. The pool owns all of it.
pub struct Fork {
    pub join: usize,
    pub kernel: u32,
    pub stamp: u64,
    pub consts: RList,
    pub shared: RList,
    pub chunks: Vec<RList>,
}

/// What a service thread gives back for one message or one join: the next `Run` (None: the
/// start failed, or a fork) and the answer, or a fork. `service` is the index of the service in
/// `main.services` (from a start).
pub struct Served {
    pub run: Option<usize>,
    pub out: Vec<u8>,
    pub fork: Option<Fork>,
    pub service: u32,
}

/// The host's side of the services. All but `event` run on a service thread or a lane, on its
/// fiber, and mark their Roc calls as `run` does. `ROC_HOOKS` (services.rs) is the app's.
#[derive(Clone, Copy)]
pub struct Hooks {
    /// The app's `roc_service` (`roc_serve`).
    pub serve: fn(Option<usize>, &[u8]) -> Served,
    /// Drop the `Run` of a closed service.
    pub unserve: fn(usize),
    /// The app's `roc_fork_join`: consumes the join box, the results and the shared bytes.
    pub join: fn(usize, &[RList], RList) -> Served,
    /// The setup of kernel `kernel` of service `service` on a copy of the constant bytes
    /// (borrowed): a lane.
    pub setup: fn(u32, u32, RList) -> usize,
    /// One chunk on a lane (consumed) with the shared bytes (borrowed) and the chunk (consumed).
    pub kernel: fn(u32, u32, usize, RList, RList) -> (usize, RList),
    /// A copy of the list (borrowed) for a lane: the shared bytes of a fork.
    pub copy: fn(RList) -> RList,
    /// Drop a lane, a join box, a list.
    pub unlane: fn(usize),
    pub unjoin: fn(usize),
    pub drop: fn(RList),
    /// Main thread: the answers of `post` and the reports of the ports (the frame path).
    pub event: fn(Event),
}

fn no_serve(_: Option<usize>, _: &[u8]) -> Served {
    Served { run: None, out: Vec::new(), fork: None, service: 0 }
}
fn no_unserve(_: usize) {}
fn no_join(_: usize, _: &[RList], _: RList) -> Served {
    no_serve(None, &[])
}
fn no_setup(_: u32, _: u32, _: RList) -> usize {
    0
}
fn no_kernel(_: u32, _: u32, l: usize, _: RList, c: RList) -> (usize, RList) {
    (l, c)
}
fn no_list(_: RList) {}
fn no_copy(_: RList) -> RList {
    RList::default()
}
fn no_event(_: Event) {}
pub const NO_HOOKS: Hooks = Hooks { serve: no_serve, unserve: no_unserve, join: no_join, setup: no_setup, kernel: no_kernel, copy: no_copy, unlane: no_unserve, unjoin: no_unserve, drop: no_list, event: no_event };

// ---------------------------------------------------------------- the shared state

/// `Ended`: not an answer; a thread out of the pool has ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Outcome {
    Done,
    Lost,
    Stopped,
    Ended,
}

/// What the main thread and one job thread share (the rest is under `M`).
struct Ctl {
    serial: u32,
    cond: Condvar,
    /// Set by the main thread; read at each allocation and before the Roc call.
    stop: AtomicBool,
}

/// One job thread, under `M`. The thread removes it when it ends.
struct Slot {
    ctl: Arc<Ctl>,
    /// The job it runs (0: none), the fork whose chunks it runs, whether it waits on `WORK`.
    job: u64,
    fork: Option<Arc<fork::Run>>,
    idle: bool,
    quit: bool,
    /// Out of the pool: its answers are not delivered.
    detached: bool,
    /// `tid` is set: `interrupt` may reach the thread.
    ready: bool,
    tid: guard::ThreadId,
}

/// `service`: `job` is the port; `failed`: the start gave no `Run`.
struct Reply {
    thread: u32,
    job: u64,
    outcome: Outcome,
    out: Vec<u8>,
    why: String,
    service: bool,
    failed: bool,
    /// A job's answer: its output with no copy, and its status (`Ran`).
    hold: Option<Held>,
    ok: bool,
}

struct Shared {
    slots: Vec<Slot>,
    replies: Vec<Reply>,
    services: Vec<services::Sv>,
    closed: bool,
    wake_asked: bool,
    wake: Option<Arc<dyn Fn() + Send + Sync>>,
    tickets: VecDeque<Ticket>,
    /// Lanes that wait on `WORK`: for the wakes of a service thread only. `pump` counts the
    /// slots that wait or did not start yet.
    idle_lanes: u32,
    /// A service thread wants more lanes: the main thread starts them at its next `pump`.
    spawn_wanted: bool,
    /// Tests: each service thread runs its forks itself, the chunks in a seeded random order, on
    /// a fresh or a used lane context at random (`BOINK_FORK_SHUFFLE=SEED`).
    shuffle: Option<u64>,
}

/// The FIFO of work for lanes: a job (its id and message), or a fork with chunks that no thread
/// took yet.
enum Ticket {
    Job { id: u64, msg: Vec<u8> },
    Fork(Arc<fork::Run>),
}

/// Chunks and results that the platform glue copied because they were not unique (all builds).
pub static FORK_COPIES: AtomicU32 = AtomicU32::new(0);
/// Job answers that `roc_run` copied because they were not unique; 0 when every answer moves.
pub static JOB_COPIES: AtomicU32 = AtomicU32::new(0);

static M: Mutex<Shared> = Mutex::new(Shared { slots: Vec::new(), replies: Vec::new(), services: Vec::new(), closed: false, wake_asked: false, wake: None, tickets: VecDeque::new(), idle_lanes: 0, spawn_wanted: false, shuffle: None });
/// Signaled when a reply is queued (`wait_reply`).
static DONE: Condvar = Condvar::new();
/// Lanes wait on it for a ticket.
static WORK: Condvar = Condvar::new();

fn lock() -> MutexGuard<'static, Shared> {
    M.lock().unwrap_or_else(|e| e.into_inner())
}

impl Shared {
    fn slot(&mut self, serial: u32) -> Option<&mut Slot> {
        self.slots.iter_mut().find(|s| s.ctl.serial == serial)
    }
}

// ---------------------------------------------------------------- the main thread's state

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum State {
    /// Until it ends: a job that is not in `tickets` runs on the thread whose `job` is its id
    /// (`where_is`).
    Pending,
    Finishing,
    Done,
}

struct Job {
    id: u64,
    asker: u64,
    finish: bool,
    /// Clock ns; 0: none.
    deadline: u64,
    state: State,
    waiter: Option<Waiter>,
    /// 0 while pending; then 200, 7 timed out, 11 lost.
    status: u16,
    /// 200: the output; 11: why. `hold` holds the output with no copy when set (`Ran`).
    body: Vec<u8>,
    hold: Option<Held>,
    /// Kinds 150 and 152: the port (else 0); `opens`: the job of the start (answered with `num`
    /// the port).
    port: u32,
    opens: bool,
}

struct PoolThread {
    ctl: Arc<Ctl>,
}

struct Main {
    on: bool,
    run: fn(&[u8]) -> Ran,
    clock: fn() -> u64,
    notify: fn(Waiter),
    pool: Vec<PoolThread>,
    jobs: Vec<Job>,
    job_serial: u64,
    thread_serial: u32,
    limit_set: u32,
    /// Threads out of the pool that have not ended yet, as far as the main thread knows.
    zombies: u32,
    /// Set by `enable`: the only way into the service code, so the linker drops it from an app
    /// that never calls `enable`.
    services: Option<&'static services::Table>,
    hooks: Hooks,
    ports: Vec<services::Port>,
    port_serial: u32,
}

fn no_run(_: &[u8]) -> Ran {
    Ran::ok(Vec::new())
}
fn no_clock() -> u64 {
    0
}
fn no_notify(_: Waiter) {}

struct MainCell(UnsafeCell<Main>);
// The main thread only.
unsafe impl Sync for MainCell {}
static MAIN: MainCell = MainCell(UnsafeCell::new(Main {
    on: false,
    run: no_run,
    clock: no_clock,
    notify: no_notify,
    pool: Vec::new(),
    jobs: Vec::new(),
    job_serial: 0,
    thread_serial: 0,
    limit_set: 0,
    zombies: 0,
    services: None,
    hooks: NO_HOOKS,
    ports: Vec::new(),
    port_serial: 0,
}));

#[allow(clippy::mut_from_ref)]
fn st() -> &'static mut Main {
    unsafe { &mut *MAIN.0.get() }
}

// ---------------------------------------------------------------- start and end

/// Before the first job, on the main thread.
pub fn init(cfg: Config) {
    let m = st();
    m.run = cfg.run;
    m.clock = cfg.clock;
    m.notify = cfg.notify;
    let mut g = lock();
    g.closed = false;
    g.wake = cfg.wake;
    if let Some(n) = std::env::var("BOINK_FORK_SHUFFLE").ok().and_then(|v| v.parse::<u64>().ok()) {
        g.shuffle = Some(n);
    }
    drop(g);
    guard::install_stop();
    m.on = true;
}

pub fn is_on() -> bool {
    st().on
}

/// Teardown: every thread stops and ends; nothing it answers afterwards is delivered.
pub fn deinit() {
    let m = st();
    if !m.on {
        return;
    }
    let mut g = lock();
    g.closed = true;
    g.wake = None;
    // A job's output list goes here, on the main thread.
    g.replies.iter().filter(|r| r.hold.is_some()).for_each(|_| crate::roc::adopt());
    g.replies.clear();
    // The jobs that wait go; a fork's ticket goes with its service (what it held leaks).
    g.tickets.clear();
    g.spawn_wanted = false;
    drop(g);
    if let Some(s) = m.services {
        (s.end)();
    }
    while let Some(t) = m.pool.first() {
        let serial = t.ctl.serial;
        stop_thread(serial);
    }
    m.jobs.clear();
    m.zombies = 0;
    m.on = false;
}

// ---------------------------------------------------------------- the pool size

fn default_limit() -> u32 {
    if let Some(n) = std::env::var("BOINK_WORKERS").ok().and_then(|v| v.parse::<u32>().ok()).filter(|n| *n >= 1) {
        return n.min(64);
    }
    let n = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2) as u32;
    n.saturating_sub(1).clamp(1, 16)
}

pub fn limit() -> u32 {
    let m = st();
    if m.limit_set == 0 {
        m.limit_set = default_limit();
    }
    m.limit_set
}

/// At most `n` threads (the spec step `worker-pool N`).
pub fn set_limit(n: u32) {
    st().limit_set = n.max(1);
}

// ---------------------------------------------------------------- kinds 140 to 142

/// Kind 140 from task `asker`: `spec` is `NAME\tTIMEOUT_MS\tON_CANCEL[\t...]`, `input` the bytes
/// (copied). The job's id.
pub fn submit(asker: u64, spec: &str, input: &[u8]) -> u64 {
    let m = st();
    let mut it = spec.split('\t');
    let name = it.next().unwrap_or("");
    let timeout = it.next().and_then(|t| t.parse::<u64>().ok()).unwrap_or(0);
    let finish = it.next() == Some("1");
    let mut msg = Vec::with_capacity(name.len() + 1 + input.len());
    msg.extend_from_slice(name.as_bytes());
    msg.push(0);
    msg.extend_from_slice(input);
    m.job_serial += 1;
    let id = m.job_serial;
    let deadline = if timeout == 0 { 0 } else { (m.clock)().saturating_add(timeout.saturating_mul(MS)).max(1) };
    m.jobs.push(Job { id, asker, finish, deadline, state: State::Pending, waiter: None, status: 0, body: Vec::new(), hold: None, port: 0, opens: false });
    let mut g = lock();
    g.tickets.push_back(Ticket::Job { id, msg });
    if g.idle_lanes > 0 {
        WORK.notify_one();
    }
    drop(g);
    pump();
    id
}

fn find(id: u64) -> Option<&'static mut Job> {
    st().jobs.iter_mut().find(|j| j.id == id)
}

/// An answer of kind 141, borrowed until `release`. `hold`: the Roc list of `body` (a `Ran`),
/// which the host may take a reference of to give the output on with no copy.
pub struct Answer {
    pub status: u16,
    /// The port of an open.
    pub num: u64,
    pub body: &'static [u8],
    pub text: &'static [u8],
    pub hold: Option<RList>,
}

/// Kind 141: the answer of job `id`, if it has one (a job that went: canceled).
pub fn answer_of(id: u64) -> Option<Answer> {
    let Some(j) = find(id) else { return Some(Answer { status: 2, num: 0, body: &[], text: &[], hold: None }) };
    let held = j.hold.as_ref().map(Held::bytes).unwrap_or(&j.body);
    let b: &'static [u8] = unsafe { std::slice::from_raw_parts(held.as_ptr(), held.len()) };
    match j.status {
        0 => None,
        200 => Some(Answer { status: 200, num: if j.opens { j.port.into() } else { 0 }, body: b, text: &[], hold: j.hold.as_ref().map(Held::list) }),
        s => Some(Answer { status: s, num: 0, body: &[], text: b, hold: None }),
    }
}

/// The asking task waits for job `id` in `w` (None: no more).
pub fn set_waiter(id: u64, w: Option<Waiter>) {
    if let Some(j) = find(id) {
        j.waiter = w;
    }
}

/// After the asker read the answer of job `id`: the job goes.
pub fn release(id: u64) {
    if find(id).is_some_and(|j| j.status != 0) {
        free_job(id);
    }
}

/// Kind 142, or the asker stopped waiting: job `id` is canceled.
pub fn cancel(id: u64) {
    if find(id).is_some() {
        cancel_job(id);
    }
    pump();
}

/// Task `task` was canceled or ended: its jobs go (`on_cancel`).
pub fn asker_gone(task: u64) {
    if !st().on {
        return;
    }
    let ids: Vec<u64> = st().jobs.iter().filter(|j| j.asker == task && j.state != State::Finishing).map(|j| j.id).collect();
    for id in ids {
        cancel_job(id);
    }
    pump();
}

fn cancel_job(id: u64) {
    let Some(j) = find(id) else { return };
    j.waiter = None;
    if j.port != 0 {
        // A canceled open closes the port, also one whose answer was not read. A canceled ask
        // drops its answer: the message stays in the service's queue.
        let (opens, port) = (j.opens, j.port);
        free_job(id);
        if opens {
            close(port.into());
        }
        return;
    }
    match j.state {
        State::Pending => match where_is(id) {
            Where::Queued => free_job(id),
            Where::Running(t) => {
                if j.finish {
                    j.state = State::Finishing;
                    if j.deadline == 0 {
                        j.deadline = (st().clock)().saturating_add(FINISH_NS);
                    }
                    return;
                }
                stop_thread(t);
                free_job(id);
            }
            // It ended; its reply is not delivered yet, and finds no job.
            Where::Gone => free_job(id),
        },
        State::Finishing => {}
        State::Done => free_job(id),
    }
}

enum Where {
    Queued,
    Running(u32),
    Gone,
}

/// Where job `id` is now: in `tickets` (taken out: `Queued`), on a thread, or gone.
fn where_is(id: u64) -> Where {
    let m = st();
    let mut g = lock();
    if let Some(k) = g.tickets.iter().position(|t| matches!(t, Ticket::Job { id: x, .. } if *x == id)) {
        g.tickets.remove(k);
        return Where::Queued;
    }
    match m.pool.iter().map(|p| p.ctl.serial).find(|&s| g.slot(s).is_some_and(|s| s.job == id)) {
        Some(s) => Where::Running(s),
        None => Where::Gone,
    }
}

fn free_job(id: u64) {
    let m = st();
    let Some(k) = m.jobs.iter().position(|j| j.id == id) else { return };
    m.jobs.swap_remove(k);
}

fn settle(id: u64, status: u16) {
    let Some(j) = find(id) else { return };
    j.status = status;
    j.state = State::Done;
    if let Some(w) = j.waiter.take() {
        (st().notify)(w);
    }
}

// ---------------------------------------------------------------- placement

/// Main thread: start lanes for the tickets that no idle lane can take, up to `limit`.
fn pump() {
    let m = st();
    let (mut want, mut jobs_queued) = (0usize, false);
    {
        let mut g = lock();
        g.spawn_wanted = false;
        for t in &g.tickets {
            match t {
                Ticket::Job { .. } => {
                    want += 1;
                    jobs_queued = true;
                }
                Ticket::Fork(r) => want += r.left_to_take(),
            }
        }
    }
    loop {
        let free = lock().slots.iter().filter(|s| !s.detached && (s.idle || !s.ready)).count();
        if want <= free || m.pool.len() as u32 + m.zombies >= limit() {
            break;
        }
        if spawn().is_none() {
            break;
        }
    }
    if jobs_queued && m.pool.is_empty() && m.zombies == 0 {
        lose_queue("no job thread could be started");
    }
}

fn lose_queue(why: &str) {
    let mut ids = Vec::new();
    lock().tickets.retain(|t| match t {
        Ticket::Job { id, .. } => {
            ids.push(*id);
            false
        }
        Ticket::Fork(_) => true,
    });
    for id in ids {
        if let Some(j) = find(id) {
            j.body = why.as_bytes().to_vec();
        }
        settle(id, 11);
    }
}

fn spawn() -> Option<u32> {
    let m = st();
    let stack = FiberStack::map(JOB_STACK, JOB_GUARD)?;
    m.thread_serial += 1;
    let serial = m.thread_serial;
    let ctl = Arc::new(Ctl { serial, cond: Condvar::new(), stop: AtomicBool::new(false) });
    lock().slots.push(Slot { ctl: ctl.clone(), job: 0, fork: None, idle: false, quit: false, detached: false, ready: false, tid: guard::ThreadId::default() });
    let run = m.run;
    let c2 = ctl.clone();
    let started = std::thread::Builder::new()
        .name(format!("boink-job-{serial}"))
        .stack_size(THREAD_STACK)
        .spawn(move || thread_main(c2, run, stack));
    if started.is_err() {
        lock().slots.retain(|s| s.ctl.serial != serial);
        return None;
    }
    m.pool.push(PoolThread { ctl });
    Some(serial)
}

/// Take thread `serial` out of the pool and stop it: its Roc code is left, then it ends. The
/// main thread never waits for it.
fn stop_thread(serial: u32) {
    let m = st();
    let Some(k) = m.pool.iter().position(|p| p.ctl.serial == serial) else { return };
    m.pool.remove(k);
    m.zombies += 1;
    let mut g = lock();
    let mut tid = None;
    if let Some(s) = g.slot(serial) {
        s.detached = true;
        s.quit = true;
        s.ctl.stop.store(true, Ordering::SeqCst);
        WORK.notify_all();
        if s.ready {
            tid = Some(s.tid);
        }
    } else {
        // It ended already (deinit of a closed run).
        m.zombies -= 1;
    }
    // Under the lock: the thread removes its slot under it before it ends.
    if let Some(t) = tid {
        guard::interrupt(t);
    }
    drop(g);
}

// ---------------------------------------------------------------- deadlines

/// The earliest deadline of a job in flight (clock ns).
pub fn next_deadline() -> Option<u64> {
    let jobs = st().jobs.iter().filter(|j| j.deadline != 0 && j.state != State::Done).map(|j| j.deadline).min();
    [jobs, st().services.and_then(|s| (s.next_stop)())].into_iter().flatten().min()
}

/// Jobs past their deadline are answered 7 (a running one is stopped); a finishing one stops.
pub fn expire(now: u64) {
    if !st().on {
        return;
    }
    if let Some(s) = st().services {
        (s.halt_due)(now);
    }
    let due: Vec<u64> = st().jobs.iter().filter(|j| j.deadline != 0 && j.deadline <= now && j.state != State::Done).map(|j| j.id).collect();
    for id in due {
        let Some(j) = find(id) else { continue };
        j.deadline = 0;
        match j.state {
            State::Pending => {
                if let Where::Running(t) = where_is(id) {
                    stop_thread(t);
                }
                settle(id, 7);
            }
            State::Finishing => {
                if let Where::Running(t) = where_is(id) {
                    stop_thread(t);
                }
                free_job(id);
            }
            State::Done => {}
        }
    }
    pump();
}

// ---------------------------------------------------------------- answers (main thread)

/// After `wake` (or `wait_reply`): every queued reply is delivered.
pub fn deliver() {
    let m = st();
    if !m.on {
        return;
    }
    let rs = {
        let mut g = lock();
        g.wake_asked = false;
        std::mem::take(&mut g.replies)
    };
    for r in rs {
        // A job's output list is the main thread's from here on.
        if r.hold.is_some() {
            crate::roc::adopt();
        }
        if r.service {
            if let Some(s) = m.services {
                (s.reply)(r);
            }
            continue;
        }
        if r.outcome == Outcome::Ended {
            m.zombies = m.zombies.saturating_sub(1);
            continue;
        }
        let Some(job) = find(r.job) else { continue };
        if job.status != 0 {
            continue;
        }
        match job.state {
            State::Pending => {
                if r.outcome == Outcome::Done {
                    answered(r.job, r.out, r.hold, r.ok);
                } else {
                    job.body = r.why.into_bytes();
                    settle(r.job, 11);
                }
            }
            State::Finishing => free_job(r.job),
            State::Done => {}
        }
    }
    pump();
}

/// The `Ran` of a job: the job keeps its output as its body, with no copy (perf-010 P13).
fn answered(id: u64, out: Vec<u8>, hold: Option<Held>, ok: bool) {
    let Some(job) = find(id) else { return };
    job.body = out;
    job.hold = hold;
    settle(id, if ok { 200 } else { 11 });
}

/// Jobs or forks in flight, stopped threads that have not ended, or messages of services with no
/// answer.
pub fn busy() -> bool {
    st().on && busy_locked(&mut lock())
}

fn busy_locked(g: &mut Shared) -> bool {
    let m = st();
    !g.tickets.is_empty() || m.zombies > 0 || m.services.is_some_and(|s| (s.waiting)()) || m.pool.iter().any(|p| g.slot(p.ctl.serial).is_some_and(|s| s.job != 0))
}

/// The simulation (`await-work`): 1 a reply or a wish for lanes waits (call `deliver`), 0 nothing in flight, 2 none
/// came within `ms` of real time.
pub fn wait_reply(ms: u64) -> u32 {
    if !st().on {
        return 0;
    }
    let end = std::time::Instant::now() + Duration::from_millis(ms);
    let mut g = lock();
    loop {
        if !g.replies.is_empty() || g.spawn_wanted {
            return 1;
        }
        if !busy_locked(&mut g) {
            return 0;
        }
        let now = std::time::Instant::now();
        if now >= end {
            return 2;
        }
        g = DONE.wait_timeout(g, end - now).unwrap_or_else(|e| e.into_inner()).0;
    }
}

/// Threads and jobs now, for tests: the pool, the stopped threads not ended, queued, running.
pub fn counts() -> (usize, u32, usize, usize) {
    let m = st();
    let mut g = lock();
    let queued = g.tickets.iter().filter(|t| matches!(t, Ticket::Job { .. })).count();
    let running = m.pool.iter().filter(|p| g.slot(p.ctl.serial).is_some_and(|s| s.job != 0)).count();
    (m.pool.len(), m.zombies, queued, running)
}

// ---------------------------------------------------------------- the thread

thread_local! {
    /// This thread's control (null: not a job thread).
    static CTL: Cell<*const Ctl> = const { Cell::new(std::ptr::null()) };
    /// A job runs on this thread's fiber now.
    static IN_JOB: Cell<bool> = const { Cell::new(false) };
    /// How the host left the job (`leave`), before the fiber ends.
    static LEFT: RefCell<Option<(Outcome, String)>> = const { RefCell::new(None) };
}

fn thread_main(ctl: Arc<Ctl>, run: fn(&[u8]) -> Ran, mut stack: FiberStack) {
    let serial = ctl.serial;
    CTL.with(|c| c.set(Arc::as_ptr(&ctl)));
    let mut alt = vec![0u8; ALT_STACK];
    let tid = guard::adopt_job_thread(&mut alt);
    let mut g = lock();
    if let Some(s) = g.slot(serial) {
        s.tid = tid;
        s.ready = true;
    }
    let mut contexts: Vec<fork::Context> = Vec::new();
    loop {
        let s = g.slot(serial).expect("jobs: a slot went");
        if s.quit {
            break;
        }
        match g.tickets.front() {
            None => {
                g.slot(serial).expect("jobs: a slot went").idle = true;
                g.idle_lanes += 1;
                g = WORK.wait(g).unwrap_or_else(|e| e.into_inner());
                g.idle_lanes -= 1;
                g.slot(serial).expect("jobs: a slot went").idle = false;
                continue;
            }
            Some(Ticket::Fork(r)) => {
                if r.left_to_take() == 0 {
                    g.tickets.pop_front();
                    continue;
                }
                let r = r.clone();
                r.lanes.fetch_add(1, Ordering::SeqCst);
                g.slot(serial).expect("jobs: a slot went").fork = Some(r.clone());
                let dead = fork::dead_contexts(&g, &mut contexts);
                drop(g);
                stack = fork::drop_contexts(stack, dead);
                stack = fork::lane_fork(stack, &r, &mut contexts);
                g = lock();
                if let Some(s) = g.slot(serial) {
                    s.fork = None;
                }
                if r.left_to_take() == 0 {
                    fork::remove_ticket(&mut g, &r);
                }
                if r.lanes.fetch_sub(1, Ordering::SeqCst) == 1 {
                    r.cond.notify_all();
                }
            }
            Some(Ticket::Job { .. }) => {
                let Some(Ticket::Job { id, msg }) = g.tickets.pop_front() else { unreachable!() };
                g.slot(serial).expect("jobs: a slot went").job = id;
                drop(g);
                let (back, outcome, ran, why) = run_job(stack, run, &msg);
                stack = back;
                drop(msg);
                g = lock();
                let detached = g.slot(serial).is_none_or(|s| s.detached);
                if g.closed || detached {
                    break;
                }
                g.slot(serial).expect("jobs: a slot went").job = 0;
                g.replies.push(Reply { thread: serial, job: id, outcome, out: ran.body, why, service: false, failed: false, hold: ran.hold, ok: ran.ok });
                DONE.notify_all();
                let ask = if g.wake_asked { None } else { g.wake.clone() };
                g.wake_asked = true;
                drop(g);
                if let Some(w) = ask {
                    w();
                }
                g = lock();
            }
        }
        if g.closed || g.slot(serial).is_none_or(|s| s.detached) {
            break;
        }
    }
    // The end: a stopped thread says so (it counts toward the limit until then).
    let detached = g.slot(serial).is_some_and(|s| s.detached);
    let mut ask = None;
    if detached && !g.closed {
        g.replies.push(Reply { thread: serial, job: 0, outcome: Outcome::Ended, out: Vec::new(), why: String::new(), service: false, failed: false, hold: None, ok: true });
        DONE.notify_all();
        ask = if g.wake_asked { None } else { g.wake.clone() };
        g.wake_asked = true;
    }
    g.slots.retain(|s| s.ctl.serial != serial);
    drop(g);
    if let Some(w) = ask {
        w();
    }
    guard::leave_job_thread();
    CTL.with(|c| c.set(std::ptr::null()));
    drop(stack);
    drop(alt);
}

/// Run the message on the thread's fiber; back here when it returns or is left.
fn run_job(stack: FiberStack, run: fn(&[u8]) -> Ran, msg: &[u8]) -> (FiberStack, Outcome, Ran, String) {
    let mut out: Option<Ran> = None;
    let (stack, left) = run_fiber(stack, &mut || out = Some(run(msg)));
    match left {
        Ok(()) => (stack, Outcome::Done, out.unwrap_or_else(|| Ran::ok(Vec::new())), String::new()),
        Err((outcome, why)) => (stack, outcome, Ran::ok(Vec::new()), why),
    }
}

/// Run `f` on the thread's fiber; back here when it returns or is left (how, and why).
fn run_fiber(stack: FiberStack, f: &mut dyn FnMut()) -> (FiberStack, Result<(), (Outcome, String)>) {
    LEFT.with(|l| *l.borrow_mut() = None);
    IN_JOB.with(|j| j.set(true));
    let (r, mut stack) = sched::run_on_stack(stack, &mut || f());
    IN_JOB.with(|j| j.set(false));
    guard::set_stoppable(false);
    // The stack's pages go back, but for the top.
    stack.trim(64 * 1024);
    let left = LEFT.with(|l| l.borrow_mut().take());
    let lost = match (r, left) {
        (Ok(()), _) => return (stack, Ok(())),
        (Err(_), Some(l)) => l,
        (Err(Reason::GuardHit), None) => (Outcome::Lost, "stack overflow (the stack guard)".to_string()),
        (Err(Reason::Canary), None) => (Outcome::Lost, "stack overflow (the canary)".to_string()),
        (Err(Reason::Crash), None) => (Outcome::Lost, crate::roc::crash_msg()),
        (Err(Reason::Watchdog), None) => (Outcome::Stopped, "stopped".to_string()),
        (Err(_), None) => (Outcome::Lost, "lost".to_string()),
    };
    (stack, Err(lost))
}

/// Leave the running job for good: back to the thread's own context.
fn leave(o: Outcome, m: &str) -> ! {
    guard::set_stoppable(false);
    LEFT.with(|l| *l.borrow_mut() = Some((o, m.to_string())));
    guard::abandon(Reason::Watchdog)
}

fn ctl() -> Option<&'static Ctl> {
    let p = CTL.with(|c| c.get());
    if p.is_null() { None } else { Some(unsafe { &*p }) }
}

// ---------------------------------------------------------------- the hooks of the host

/// `run`: `on` before the Roc call (a stop asked for already leaves the job here), off after it.
/// While on, a stop leaves the Roc code at once.
pub fn roc(on: bool) {
    let Some(c) = ctl() else { return };
    guard::set_stoppable(on);
    if on && c.stop.load(Ordering::SeqCst) {
        leave(Outcome::Stopped, "stopped");
    }
}

/// On a job thread (in a job or not): not the host's counters, log or engine state.
#[inline]
pub fn on_thread() -> bool {
    !CTL.with(|c| c.get()).is_null()
}

/// A job runs here now.
#[inline]
pub fn on_job() -> bool {
    IN_JOB.with(|j| j.get())
}

/// At each allocation of a job: a stop asked for leaves it.
#[inline]
pub fn check() {
    if let Some(c) = ctl() {
        if c.stop.load(Ordering::SeqCst) && on_job() {
            leave(Outcome::Stopped, "stopped");
        }
    }
}

/// The job is lost with `why` (no memory, an alignment the heap cannot give).
pub fn lost(why: &str) -> ! {
    leave(Outcome::Lost, why)
}

// ---------------------------------------------------------------- the host's `run`

/// The host's `run`: `roc_job` of the app on a copy of the message. The output list moves to the
/// main thread (`Held`), copied only when it is not unique (counted in `JOB_COPIES`); an error
/// text is copied out (perf-010 P13).
pub fn roc_run(msg: &[u8]) -> Ran {
    use crate::roc_platform_abi::{JobForHostResultTag as Tag, RocListWith, roc_job};
    type Bytes = RocListWith<u8, false>;
    let host = crate::roc::host();
    let input = unsafe { Bytes::from_slice(msg, host) };
    roc(true);
    let out = unsafe { roc_job(input) };
    roc(false);
    if out.tag != Tag::Ok {
        let e = unsafe { *out.borrow_payload_err_unchecked() };
        let why = e.as_slice().to_vec();
        unsafe { e.decref(host) };
        return Ran::err(why);
    }
    let mut b: Bytes = unsafe { *out.borrow_payload_ok_unchecked() };
    if b.is_empty() {
        unsafe { b.decref(host) };
        return Ran::ok(Vec::new());
    }
    if !b.is_unique() {
        JOB_COPIES.fetch_add(1, Ordering::Relaxed);
        let copy = unsafe { Bytes::from_slice(b.as_slice(), host) };
        unsafe { b.decref(host) };
        b = copy;
    }
    // SAFETY: a list of bytes is three words, as `RList`.
    let list = unsafe { std::mem::transmute::<Bytes, RList>(b) };
    Ran { ok: true, body: Vec::new(), hold: Some(Held::new(list, drop_list)) }
}

/// Drop a job's output list (`Held`).
fn drop_list(l: RList) {
    use crate::roc_platform_abi::RocListWith;
    // SAFETY: made by `roc_run` from a list of bytes.
    let b = unsafe { std::mem::transmute::<RList, RocListWith<u8, false>>(l) };
    unsafe { b.decref(crate::roc::host()) };
}

/// A reference of the caller's own to a list that the pool holds (an answer's `hold`): the
/// asking task gets the job's output with no copy.
pub fn take(l: RList) -> crate::roc_platform_abi::RocListWith<u8, false> {
    // SAFETY: made by `roc_run` from a list of bytes.
    let b = unsafe { std::mem::transmute::<RList, crate::roc_platform_abi::RocListWith<u8, false>>(l) };
    unsafe { b.incref(1) };
    b
}

// ---------------------------------------------------------------- tests

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;
    use std::sync::atomic::{AtomicU64, AtomicUsize};

    /// The test's `run`: `sum N` the sum of 0 to N-1; `spin` a pure loop; `deep` a recursion
    /// with no allocation; `boom` a crash; `alloc` allocations until stopped.
    fn test_run(msg: &[u8]) -> Ran {
        // `held`: the input back in a buffer that the answer holds (`Held`), as a Roc list is.
        if let Some(input) = msg.strip_prefix(b"held\0") {
            let mut v = input.to_vec();
            let list = RList { a: v.as_mut_ptr() as usize, b: v.len(), c: v.capacity() };
            std::mem::forget(v);
            HELD_AT.store(list.a, Ordering::SeqCst);
            return Ran { ok: true, body: Vec::new(), hold: Some(Held::new(list, drop_held)) };
        }
        let out = test_out(msg);
        if out.first() == Some(&1) { Ran::ok(out[1..].to_vec()) } else { Ran::err(out[1..].to_vec()) }
    }

    /// The answer of a test job: 1 and the output, 0 and why.
    fn test_out(msg: &[u8]) -> Vec<u8> {
        let z = msg.iter().position(|&b| b == 0).unwrap_or(msg.len());
        let name = &msg[..z];
        let input = std::str::from_utf8(if z < msg.len() { &msg[z + 1..] } else { b"" }).unwrap_or("");
        roc(true);
        let out: Vec<u8> = match name {
            b"sum" => {
                let n: u64 = input.parse().unwrap_or(0);
                let s = (0..n).fold(0u64, |a, i| a.wrapping_add(std::hint::black_box(i)));
                let mut v = vec![1];
                v.extend_from_slice(s.to_string().as_bytes());
                v
            }
            // No allocation: only `guard::interrupt` can leave it. SPINS says it runs.
            b"spin" => loop {
                SPINS.fetch_add(1, Ordering::Relaxed);
            },
            b"deep" => {
                let mut v = vec![1];
                v.extend_from_slice(deep(0).to_string().as_bytes());
                v
            }
            b"boom" => {
                let m = b"boom in a job";
                crate::roc::roc_crashed(m.as_ptr(), m.len());
                unreachable!()
            }
            b"alloc" => loop {
                let p = crate::roc::roc_alloc(64, 8);
                crate::roc::roc_dealloc(p.as_ptr(), 8);
            },
            _ => b"\x00no job".to_vec(),
        };
        roc(false);
        out
    }

    #[inline(never)]
    #[allow(unconditional_recursion)]
    fn deep(n: u64) -> u64 {
        let mut pad = [0u64; 32];
        pad[(n % 32) as usize] = n;
        std::hint::black_box(&mut pad);
        pad[(n % 32) as usize].wrapping_add(deep(n.wrapping_add(1)))
    }

    static SPINS: AtomicU64 = AtomicU64::new(0);
    static HELD_AT: AtomicUsize = AtomicUsize::new(0);
    static HELD_DROPS: AtomicU64 = AtomicU64::new(0);

    fn drop_held(l: RList) {
        HELD_DROPS.fetch_add(1, Ordering::SeqCst);
        // SAFETY: made by `test_run` from a `Vec` it forgot.
        drop(unsafe { Vec::from_raw_parts(l.a as *mut u8, l.b, l.c) });
    }
    static NOW: AtomicU64 = AtomicU64::new(0);
    fn clock() -> u64 {
        NOW.load(Ordering::SeqCst)
    }

    fn settle_all(id: u64) -> (u16, Vec<u8>) {
        for _ in 0..100 {
            if let Some(a) = answer_of(id) {
                let body = if a.status == 200 { a.body.to_vec() } else { a.text.to_vec() };
                return (a.status, body);
            }
            match wait_reply(20_000) {
                0 => break,
                1 => deliver(),
                _ => panic!("no answer in 20 s"),
            }
        }
        let a = answer_of(id).expect("an answer");
        (a.status, if a.status == 200 { a.body.to_vec() } else { a.text.to_vec() })
    }

    fn drain() {
        loop {
            match wait_reply(20_000) {
                0 => return,
                1 => deliver(),
                _ => panic!("still in flight after 20 s"),
            }
        }
    }

    /// Wait until a `spin` job loops: a stop before that only meets the flag, not Roc code.
    fn spinning(from: u64) {
        let end = std::time::Instant::now() + Duration::from_secs(20);
        while SPINS.load(Ordering::Relaxed) < from + 1000 {
            assert!(std::time::Instant::now() < end, "the spin job did not start in 20 s");
            std::thread::yield_now();
        }
    }

    /// A pool of `limit` threads for one test: the pool's state is the process's, so one test
    /// at a time; its threads stop when the test ends, passed or not.
    struct Pool(#[allow(dead_code)] MutexGuard<'static, ()>);

    impl Pool {
        fn new(limit: u32) -> Pool {
            static ONE: Mutex<()> = Mutex::new(());
            let g = ONE.lock().unwrap_or_else(|e| e.into_inner());
            guard::install();
            NOW.store(0, Ordering::SeqCst);
            init(Config { run: test_run, wake: None, clock, notify: |_| {} });
            enable(Hooks { serve: test_serve, unserve: test_unserve, join: test_join, setup: test_setup, kernel: test_kernel, copy: test_copy, unlane: test_unlane, unjoin: test_unjoin, drop: test_drop, event: test_event });
            SETUPS.store(0, Ordering::SeqCst);
            JOINS.store(0, Ordering::SeqCst);
            LANE_CHUNKS.store(0, Ordering::SeqCst);
            lock().shuffle = None;
            set_limit(limit);
            Pool(g)
        }
    }

    impl Drop for Pool {
        fn drop(&mut self) {
            deinit();
        }
    }

    /// A new job gets its result, and no stopped thread is left.
    fn pool_works() {
        let d = submit(1, "sum\t0\t0", b"10");
        assert_eq!(settle_all(d), (200, b"45".to_vec()));
        release(d);
        drain();
        assert_eq!(counts(), (counts().0, 0, 0, 0));
        assert!(counts().0 >= 1);
    }

    // The names below are in tests/blitz/jobs/run.sh, which runs each by itself.

    #[test]
    fn a_job_gives_its_result() {
        let _p = Pool::new(1);
        let a = submit(1, "sum\t0\t0", b"1000000");
        assert_eq!(settle_all(a), (200, b"499999500000".to_vec()));
        release(a);
        pool_works();
        assert_eq!(counts().0, 1);
    }

    /// The answer is the job's own buffer (perf-010 P13): no copy on the way; it goes at the
    /// release, and one that nobody reads goes at the teardown.
    #[test]
    fn a_job_answer_moves_with_no_copy() {
        let p = Pool::new(1);
        let drops = HELD_DROPS.load(Ordering::SeqCst);
        let h = submit(1, "held\t0\t0", b"abc");
        assert_eq!(settle_all(h), (200, b"abc".to_vec()));
        let a = answer_of(h).expect("an answer");
        assert_eq!(a.body.as_ptr() as usize, HELD_AT.load(Ordering::SeqCst));
        assert!(a.hold.is_some());
        assert_eq!(HELD_DROPS.load(Ordering::SeqCst), drops);
        release(h);
        assert_eq!(HELD_DROPS.load(Ordering::SeqCst), drops + 1);
        let k = submit(1, "held\t0\t0", b"de");
        settle_all(k);
        drop(p);
        assert_eq!(HELD_DROPS.load(Ordering::SeqCst), drops + 2);
    }

    #[test]
    fn a_crash_and_a_missing_name_lose_their_job() {
        let _p = Pool::new(1);
        let b = submit(1, "boom\t0\t0", b"");
        assert_eq!(settle_all(b), (11, b"boom in a job".to_vec()));
        release(b);
        let m = submit(1, "missing\t0\t0", b"");
        assert_eq!(settle_all(m), (11, b"no job".to_vec()));
        release(m);
        pool_works();
    }

    /// A pure loop with a 1 s timeout: answered 7 at the deadline, its thread stopped and ended.
    #[test]
    fn a_timeout_stops_a_pure_loop() {
        let _p = Pool::new(1);
        let from = SPINS.load(Ordering::Relaxed);
        let s = submit(1, "spin\t1000\t0", b"");
        spinning(from);
        NOW.store(999 * MS, Ordering::SeqCst);
        expire(clock());
        assert!(answer_of(s).is_none());
        NOW.store(1000 * MS, Ordering::SeqCst);
        expire(clock());
        assert_eq!(answer_of(s).map(|a| a.status), Some(7));
        release(s);
        // Ends only when the stopped thread says it ended.
        drain();
        assert_eq!(counts().1, 0);
        pool_works();
    }

    /// A cancel of a running pure loop: the job goes (a wait answers 2), the thread ends.
    #[test]
    fn a_cancel_stops_a_pure_loop() {
        let _p = Pool::new(1);
        let from = SPINS.load(Ordering::Relaxed);
        let k = submit(2, "spin\t0\t0", b"");
        spinning(from);
        cancel(k);
        assert_eq!(answer_of(k).map(|a| a.status), Some(2));
        drain();
        assert_eq!(counts().1, 0);
        pool_works();
    }

    /// A job that allocates in a loop stops at an allocation (the asker went).
    #[test]
    fn a_stop_at_an_allocation() {
        let _p = Pool::new(1);
        let live0 = crate::roc::live();
        let _ = submit(3, "alloc\t0\t0", b"");
        std::thread::sleep(Duration::from_millis(20));
        asker_gone(3);
        drain();
        assert_eq!(counts().1, 0);
        // A job's allocations are not the host's.
        assert_eq!(crate::roc::live(), live0);
        pool_works();
    }

    /// A stack overflow hits the job thread's guard: that job is lost; a job that runs on the
    /// other thread runs on, and the pool works.
    #[test]
    fn a_stack_overflow_loses_only_that_job() {
        let _p = Pool::new(2);
        let from = SPINS.load(Ordering::Relaxed);
        let s = submit(1, "spin\t0\t0", b"");
        spinning(from);
        let o = submit(1, "deep\t0\t0", b"");
        assert_eq!(settle_all(o), (11, b"stack overflow (the stack guard)".to_vec()));
        release(o);
        assert!(answer_of(s).is_none());
        spinning(SPINS.load(Ordering::Relaxed));
        // The thread that overflowed takes the next job.
        let d = submit(1, "sum\t0\t0", b"10");
        assert_eq!(settle_all(d), (200, b"45".to_vec()));
        release(d);
        assert_eq!(counts(), (2, 0, 0, 1));
        cancel(s);
        drain();
        pool_works();
    }

    /// The test's service: it answers the sum of the bytes so far as text; `boom` at the start
    /// name; the byte 7 crashes; the byte 200 loops. The `Run` is the sum plus 1.
    fn test_serve(run: Option<usize>, msg: &[u8]) -> Served {
        roc(true);
        if let (Some(n), Some(rest)) = (run, msg.strip_prefix(b"fork ")) {
            let r = test_fork_of(n, rest);
            roc(false);
            return r;
        }
        let r = match run {
            None if msg.starts_with(b"no\0") => (None, b"no start".to_vec()),
            None => (Some(1), Vec::new()),
            Some(n) => {
                if msg == [7] {
                    let m = b"boom in a service";
                    crate::roc::roc_crashed(m.as_ptr(), m.len());
                }
                if msg == [200] {
                    loop {
                        SPINS.fetch_add(1, Ordering::Relaxed);
                    }
                }
                let next = n + msg.iter().map(|&b| b as usize).sum::<usize>();
                (Some(next), (next - 1).to_string().into_bytes())
            }
        };
        roc(false);
        Served { run: r.0, out: r.1, fork: None, service: 0 }
    }

    // The test's forks, as in hostlib/jobs/jobs.zig. `fork N P STAMP` forks N chunks (chunk i is
    // the byte i) in P phases on the kernel 0 (`2 x + consts + shared`), with STAMP; the constant
    // bytes are STAMP bytes long, the shared bytes 1 byte. The results of a phase are the chunks
    // of the next. The last join answers the results as text and adds their count to the `Run`.
    // At stamp 0 a chunk of the byte 7 crashes; at stamp 3 a chunk of the byte 5 never ends; at
    // stamp 4 chunk i spins about 64 - i, so later chunks end first; at stamp 6 chunk 0 waits until
    // a lane ran a chunk. An `RList` here is a leaked `Vec<u8>`: `a` the pointer, `b` the length,
    // `c` the capacity.
    fn tl(b: &[u8]) -> RList {
        let mut v = std::mem::ManuallyDrop::new(b.to_vec());
        RList { a: v.as_mut_ptr() as usize, b: v.len(), c: v.capacity() }
    }
    fn tv(l: RList) -> Vec<u8> {
        unsafe { Vec::from_raw_parts(l.a as *mut u8, l.b, l.c) }
    }
    struct TJoin {
        run: usize,
        left: u32,
        stamp: u64,
    }
    fn test_fork(run: usize, left: u32, stamp: u64, chunks: Vec<RList>) -> Fork {
        let join = Box::into_raw(Box::new(TJoin { run, left, stamp })) as usize;
        Fork { join, kernel: 0, stamp, consts: tl(&vec![1; stamp as usize]), shared: tl(b"s"), chunks }
    }
    fn test_fork_of(run: usize, rest: &[u8]) -> Served {
        let text = String::from_utf8_lossy(rest);
        let mut it = text.split(' ').map(|w| w.parse::<u64>().unwrap_or(0));
        let (n, phases, stamp) = (it.next().unwrap_or(0), it.next().unwrap_or(1), it.next().unwrap_or(0));
        let chunks = (0..n).map(|i| tl(&[i as u8])).collect();
        Served { run: None, out: Vec::new(), fork: Some(test_fork(run, phases as u32 - 1, stamp, chunks)), service: 0 }
    }
    static SETUPS: AtomicU64 = AtomicU64::new(0);
    static JOINS: AtomicU64 = AtomicU64::new(0);
    fn test_join(join: usize, results: &[RList], shared: RList) -> Served {
        roc(true);
        let j = unsafe { Box::from_raw(join as *mut TJoin) };
        JOINS.fetch_add(1, Ordering::SeqCst);
        drop(tv(shared));
        let r = if j.left > 0 {
            Served { run: None, out: Vec::new(), fork: Some(test_fork(j.run, j.left - 1, j.stamp, results.to_vec())), service: 0 }
        } else {
            let mut out = String::new();
            for &l in results {
                out.push_str(&format!("{} ", tv(l)[0]));
            }
            Served { run: Some(j.run + results.len()), out: out.into_bytes(), fork: None, service: 0 }
        };
        roc(false);
        r
    }
    /// A lane context: the length of the constant bytes.
    fn test_setup(_: u32, _: u32, consts: RList) -> usize {
        SETUPS.fetch_add(1, Ordering::SeqCst);
        Box::into_raw(Box::new(consts.b)) as usize
    }
    fn test_kernel(_: u32, _: u32, lane: usize, shared: RList, chunk: RList) -> (usize, RList) {
        roc(true);
        let consts = unsafe { *(lane as *const usize) };
        let mut v = tv(chunk);
        let lane_thread = std::thread::current().name().is_some_and(|n| n.starts_with("boink-job-"));
        if consts == 4 {
            for i in 0..u64::from(64u8.saturating_sub(v[0])) * 20000 {
                std::hint::black_box(i);
            }
        }
        if lane_thread {
            LANE_CHUNKS.fetch_add(1, Ordering::SeqCst);
        }
        if consts == 6 && v[0] == 0 {
            let end = std::time::Instant::now() + Duration::from_secs(20);
            while LANE_CHUNKS.load(Ordering::SeqCst) == 0 && std::time::Instant::now() < end {
                std::thread::yield_now();
            }
        }
        if v[0] == 7 && consts == 0 {
            let m = b"boom in a chunk";
            crate::roc::roc_crashed(m.as_ptr(), m.len());
        }
        if v[0] == 5 && consts == 3 {
            loop {
                SPINS.fetch_add(1, Ordering::Relaxed);
            }
        }
        v[0] = v[0].wrapping_mul(2).wrapping_add(consts as u8).wrapping_add(shared.b as u8);
        roc(false);
        (lane, tl(&v))
    }
    static LANE_CHUNKS: AtomicU64 = AtomicU64::new(0);
    fn test_copy(l: RList) -> RList {
        // SAFETY: an `RList` of `tl`, borrowed.
        tl(unsafe { std::slice::from_raw_parts(l.a as *const u8, l.b) })
    }
    fn test_unlane(lane: usize) {
        drop(unsafe { Box::from_raw(lane as *mut usize) });
    }
    fn test_unjoin(join: usize) {
        drop(unsafe { Box::from_raw(join as *mut TJoin) });
    }
    fn test_drop(l: RList) {
        drop(tv(l));
    }
    static DROPPED: AtomicU64 = AtomicU64::new(0);
    fn test_unserve(_: usize) {
        DROPPED.fetch_add(1, Ordering::SeqCst);
    }
    static EVENTS: Mutex<Vec<String>> = Mutex::new(Vec::new());
    fn test_event(e: Event) {
        let line = match e {
            Event::Mail { port: _, stamp, status, data, .. } => format!("mail {stamp} {status} {}", String::from_utf8_lossy(data)),
            Event::Lost { text, .. } => format!("lost {text}"),
            Event::Behind { depth, .. } => format!("behind {depth}"),
        };
        EVENTS.lock().unwrap().push(line);
    }
    fn events() -> Vec<String> {
        std::mem::take(&mut EVENTS.lock().unwrap())
    }

    /// An open port, its start answered.
    fn opened(name: &str) -> u32 {
        let j = open(1, name, b"");
        assert_eq!(settle_all(j).0, 200);
        let p = answer_of(j).unwrap().num as u32;
        release(j);
        p
    }

    #[test]
    fn a_service_keeps_its_state_and_answers_in_order() {
        let _p = Pool::new(1);
        events();
        let p = opened("sum");
        post(p, 1, 0, &[2]);
        post(p, 2, 0, &[3]);
        drain();
        assert_eq!(events(), ["mail 1 200 2", "mail 2 200 5"]);
        let j = ask(1, p.into(), &[1]).unwrap();
        assert_eq!(settle_all(j), (200, b"6".to_vec()));
        release(j);
        let dropped = DROPPED.load(Ordering::SeqCst);
        close(p.into());
        assert!(!post(p, 3, 0, &[1]));
        assert!(ask(1, p.into(), &[1]).is_none());
        deinit();
        assert_eq!(DROPPED.load(Ordering::SeqCst), dropped + 1);
    }

    #[test]
    fn a_crash_loses_a_service_and_a_failed_start_opens_none() {
        let _p = Pool::new(1);
        events();
        let p = opened("sum");
        post(p, 1, 0, &[7]);
        post(p, 2, 0, &[1]);
        drain();
        assert_eq!(events(), ["lost boom in a service", "mail 1 11 boom in a service", "mail 2 12 "]);
        let j = open(1, "no", b"");
        assert_eq!(settle_all(j), (11, b"no start".to_vec()));
        release(j);
        assert!(events().is_empty());
    }

    #[test]
    fn a_port_is_behind_once_and_a_close_stops_a_step() {
        let _p = Pool::new(1);
        events();
        let p = opened("sum");
        let from = SPINS.load(Ordering::Relaxed);
        post(p, 1, 0, &[200]);
        spinning(from);
        for n in 2..12 {
            post(p, n, 0, &[1]);
        }
        assert_eq!(events(), ["behind 9"]);
        close(p.into());
        assert_eq!(events().iter().filter(|e| e.contains(" 12 ")).count(), 11);
        let at = next_deadline().expect("a stop time");
        NOW.store(at, Ordering::SeqCst);
        expire(at);
        let end = std::time::Instant::now() + Duration::from_secs(20);
        while !lock().services.is_empty() {
            assert!(std::time::Instant::now() < end, "the closed service did not stop");
            std::thread::yield_now();
        }
    }

    fn asked(p: u32, msg: &[u8]) -> (u16, Vec<u8>) {
        let j = ask(1, p.into(), msg).unwrap();
        let r = settle_all(j);
        release(j);
        r
    }

    /// Forks: chunk order, phases, no chunks, a new stamp, a crash in a chunk, a close in a fork.
    /// The count of setups depends on which threads ran chunks.
    #[test]
    fn a_fork_gives_its_results_in_chunk_order() {
        let _p = Pool::new(1);
        events();
        let p = opened("sum");
        assert_eq!(asked(p, b"fork 5 1 0"), (200, b"1 3 5 7 9 ".to_vec()));
        let s1 = SETUPS.load(Ordering::SeqCst);
        assert!(s1 >= 1);
        assert_eq!(asked(p, b"fork 3 2 2"), (200, b"9 13 17 ".to_vec()));
        let s2 = SETUPS.load(Ordering::SeqCst);
        assert!(s2 > s1);
        assert_eq!(asked(p, b"fork 0 1 5"), (200, b"".to_vec()));
        assert_eq!(SETUPS.load(Ordering::SeqCst), s2);
        // The `Run` counted 5 + 3 + 0 results: 1 + 8, and a plain step goes on from it.
        assert_eq!(asked(p, &[1]), (200, b"9".to_vec()));
        assert_eq!(asked(p, b"fork 9 1 0"), (11, b"boom in a chunk".to_vec()));
        assert!(ask(1, p.into(), &[1]).is_none());
        events();
        // A close while a chunk never ends: the join does not run; the step is stopped.
        let q = opened("sum");
        let joins = JOINS.load(Ordering::SeqCst);
        let from = SPINS.load(Ordering::Relaxed);
        post(q, 1, 0, b"fork 9 1 3");
        spinning(from);
        close(q.into());
        assert_eq!(events(), ["mail 1 12 "]);
        let at = next_deadline().expect("a stop time");
        NOW.store(at, Ordering::SeqCst);
        expire(at);
        let end = std::time::Instant::now() + Duration::from_secs(20);
        while !lock().services.is_empty() {
            assert!(std::time::Instant::now() < end, "the closed service did not stop");
            std::thread::yield_now();
        }
        // The lane that runs the endless chunk is stopped too.
        drain();
        assert_eq!(counts().1, 0);
        assert_eq!(JOINS.load(Ordering::SeqCst), joins);
    }

    /// The answer of `fork 64 2 4`: (2 x + 5) * 2 + 5 for x = 0 to 63, as text.
    fn want64() -> Vec<u8> {
        (0..64u8).map(|x| format!("{} ", x.wrapping_mul(2).wrapping_add(5).wrapping_mul(2).wrapping_add(5))).collect::<String>().into_bytes()
    }

    #[test]
    fn a_fork_on_lanes_keeps_chunk_order_with_any_limit() {
        for limit in [8, 1] {
            let _p = Pool::new(limit);
            events();
            let p = opened("sum");
            assert_eq!(asked(p, b"fork 64 2 4"), (200, want64()));
            // One context for each thread and stamp at most: never one for each chunk.
            assert!(SETUPS.load(Ordering::SeqCst) <= 2 * (u64::from(limit) + 1));
        }
    }

    #[test]
    fn a_shuffled_fork_gives_the_same_answer() {
        let _p = Pool::new(8);
        lock().shuffle = Some(7);
        events();
        let p = opened("sum");
        assert_eq!(asked(p, b"fork 64 2 4"), (200, want64()));
        assert_eq!(asked(p, b"fork 7 1 0"), (200, b"1 3 5 7 9 11 13 ".to_vec()));
        assert_eq!(LANE_CHUNKS.load(Ordering::SeqCst), 0);
    }

    #[test]
    fn lanes_run_forks_of_two_services_and_a_job() {
        let _p = Pool::new(4);
        events();
        let (a, b) = (opened("sum"), opened("sum"));
        // The chunk of byte 0 waits until a lane ran a chunk: the fork ends only with lanes.
        assert_eq!(asked(a, b"fork 2 1 6"), (200, b"7 9 ".to_vec()));
        assert!(LANE_CHUNKS.load(Ordering::SeqCst) > 0);
        post(a, 1, 0, b"fork 64 2 4");
        post(b, 2, 0, b"fork 64 2 4");
        let j = submit(1, "sum\t0\t0", b"1000");
        drain();
        let want = String::from_utf8(want64()).unwrap();
        let mut got = events();
        got.sort();
        assert_eq!(got, [format!("mail 1 200 {want}"), format!("mail 2 200 {want}")]);
        assert_eq!(settle_all(j), (200, b"499500".to_vec()));
        release(j);
    }

    #[test]
    fn a_service_runs_its_fork_when_every_lane_is_busy() {
        let _p = Pool::new(1);
        events();
        let p = opened("sum");
        let from = SPINS.load(Ordering::Relaxed);
        let k = submit(2, "spin\t0\t0", b"");
        spinning(from);
        assert_eq!(asked(p, b"fork 4 1 0"), (200, b"1 3 5 7 ".to_vec()));
        assert_eq!(LANE_CHUNKS.load(Ordering::SeqCst), 0);
        cancel(k);
        drain();
    }
}
