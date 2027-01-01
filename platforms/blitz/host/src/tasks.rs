//! The Blitz host's task layer (docs/gpu/DESIGN.md 5.1, 5.2, 5.3, 6.3, 6.5, 8.2;
//! docs/gpu/blitz-design.md 4): `Io` tasks on the fibers of `boink_sched`, wired to the
//! engine. The Rust port of the DVUI host's `tasks.zig`; the trace lines, statuses and
//! script commands are the same, so the DVUI scheduler suites keep their meaning.
//!
//! - **Starting.** `Host.start!` makes a detached fiber task. Its owner (5.1): the task
//!   node whose starter runs now (the engine's acting subscription), the block of the
//!   handler that runs now, or, from a running task, the owner of that task (an
//!   `io.run!`/`io.latest!` child is a sibling, not a child). At init (no block yet) the
//!   owner is the root block. Its **anchor** is the owner block's nearest `each` item
//!   block or the root: the anchor holds the key table.
//! - **Task nodes.** A `task` subscription mounted by the engine (a SUB op of kind
//!   "task") has its starter called (`engine::fire(block, index, "")`) on the main stack
//!   after the ops that mounted it were applied; a freed block (`boink_host_on_free`)
//!   cancels every task it owns (R6, R7), drops its key table, and keeps a snapshot of
//!   the model and the env for the stale reads of tasks that read through it (R9).
//! - **Writes** (`Host.write!` mode 0) apply through the block's env now and refresh the
//!   engine as after a handler (R3). The write function runs on the task's fiber
//!   (`engine::write_compute`, so a crash in it abandons the task, R14); the refresh runs
//!   on the main stack (`sched::call_on_main`, `engine::write_commit`). A canceled task's
//!   write is dropped (R6); a write that frees the writer's own block cancels it at that
//!   write (R7). Mode 1 (`defer!`) goes to the innermost scope of the running task and is
//!   applied on the main stack when that scope ends, last first, through its block, or
//!   the block's anchor when the block went (R8, `engine::defer_apply`). A write made on
//!   the main stack while the engine runs (a handler's `access!`) is queued and applied
//!   right after that engine call returned. Each write refreshes with the write set its
//!   task keeps (WRITES W2, 3.5): the labels of the label scope around the handler that
//!   started it (`engine::act_writes`), inherited by the tasks a task starts or spawns;
//!   "all" for a task node, a task started at init, or a write whose set is unknown.
//! - **Children and scopes** (4.4): `Host.spawn!` makes a child of the running task's
//!   innermost scope (same owner, anchor and env block; path "<parent> > spawn");
//!   `join!`/`first!` wait (cancellation points); `take!` gives the result thunk;
//!   `scope_open!`/`scope_close!` push and pop scopes. A cancel cascades to descendants
//!   (R6). A crash abandons the task and its ancestors up to the root task (R14). R15:
//!   `max_tasks` live tasks, the watchdog and the busy detector; `when!` wakes only after
//!   a model write, and a task that writes then yields into the next turn 100 times in a
//!   row is named (R10).
//! - **Keys** (R11): `start!` with a key cancels the task under that key in the anchor's
//!   table and enters the new one; kind 17 does that for the running task; kind 12 and
//!   `Host.cancel_key!` cancel by key.
//! - **Waits** are cancellation points: kinds 2 (sleep), 3 (yield, R13 budget), 13 (park
//!   until the next write, `when!`) and the simulated IO kinds. A canceled task's waits
//!   give status 2 at once.
//! - **Simulation** (`sim` in a script): a virtual clock that moves only by `advance`,
//!   same-time timers ordered by a seed (`sim SEED` or `BOINK_SIM_SEED`), a deterministic
//!   budget (64 resumes or at-once yields per turn), and a trace of task events for
//!   golden files. After each driver step the host runs turns until no task is runnable
//!   (`settle`), checking the render law after each turn.
//! - **Real mode** (`real` in a script, `--boink-run`, later the window loop): the wall
//!   clock, the R13 budget in time (8 ms), the watchdog and busy detector in time, the
//!   completion queue (`completion.rs`) drained each turn, `wait_bound` for the loop.
//!   Milestone M4 makes the IO real (`hostio`): HTTP(S), WebSockets, files, watches,
//!   processes, stdin and stdout, the clipboard, the chooser, open and notify. An
//!   operation with one completion waits in `io_wait`, a receive-type wait (a socket's
//!   messages, stdin lines, a child's lines and exit, watch changes) in `ready_wait`; a
//!   canceled wait cancels its operation; a canceled `run` (kind 50) then waits, shielded,
//!   until its child was reaped, and so does a scope's end for its spawned children (Q10:
//!   the code after the cancel never sees the child alive). A script's `route` lines still answer requests
//!   in both modes (no network then).
//! - **Storage and picked files** (kinds 70 to 77 and 80 to 84, `store.rs`): the areas, the
//!   release (83), the URL (84) and the reads answer at once in any mode; a write (71, 72,
//!   75, 76) of the local area waits for the file's atomic write on the real host; a read or digest (80, 81) of a
//!   file the user picked waits for the IO pool as kind 30, a save (82) for the save chooser
//!   then the write (the simulation: the script's next `chooser` answer); a canceled task's
//!   set, remove or save answers 2 and writes nothing. The store's file is written at the end
//!   of a real turn (`store::end_turn`) and at the exit (`store::flush`).
//! - **`core.Worker`** (kinds 140 to 142, `jobs.rs`): byte jobs on the job threads. 140
//!   submits (`text` `NAME\tTIMEOUT_MS\tON_CANCEL`, `body` the input; `num` the id), 141 waits
//!   (200 and the output; 2 canceled, 7 timed out, 11 lost with why), 142 cancels. The wait is a
//!   cancellation point; the asker's cancel or end cancels its jobs. Deadlines are on the
//!   scheduler's clock (`advance` in the simulation). Real mode: a reply wakes the loop (a
//!   completion `jobs::JOB_TASK`); the simulation has no wake: `await-work` delivers.
//! - **Record mode** (a script with neither): `Host.start!` keeps the box; `sim` or
//!   `real` starts the recorded tasks.
//!
//! Script commands (the driver passes the ones it does not know here):
//!
//!     sim [SEED]                         start the simulation host (BOINK_SIM_SEED overrides SEED)
//!     advance MS                         move the virtual clock, firing timers in order
//!     route METHOD URL STATUS "body" [MS]   kind 1 answers for "METHOD URL", after MS
//!     expect running N                   live tasks
//!     expect now MS                      the virtual clock
//!     max_tasks N                        lower the live-task limit (R15)
//!     expect abandoned N                 tasks abandoned so far (crash, overflow, watchdog)
//!     expect call KIND STATUS            the answer's status to kind KIND asked off a task (99 unknown: 3)
//!     real                               start the real host (wall clock)
//!     wait MS                            (real) run the loop for MS ms of wall time
//!     ws URL accept|refuse|fail|send|close|drop ...   the scripted WebSocket peer
//!     expect sent URL "text"|close CODE|none, expect conns N
//!     file PATH "content"|none, expect file PATH "content"|none, process PROGRAM CODE
//!     "stdout" [MS], chooser "PATH"|dismiss, env NAME "value", clipboard "text",
//!     expect clipboard "text"
//!
//! Trace lines (`  @<ms> ...`): `tN start [path] key K`, `sleep MS`, `request ...`,
//! `response ...`, `when: park`, `write`, `write dropped (canceled|block gone)`, `take key
//! K`, `cancel key K`, `cancel (key|node gone|block gone|exit|...)`, `<wait>: canceled`,
//! `failed: <err>`, `defer applied|dropped`, `end`, `end (canceled)`, `crashed: <msg>`,
//! `abandoned (a child crashed|watchdog)`, `scope sK open|closed`, `await tM:
//! done|canceled|crashed`, `first of N: tM|canceled`, `spawn dropped|refused`, `busy: ...`,
//! `frame (turn N)` when a step needs more than one turn.

use crate::completion::{self, Completion};
use crate::engine;
use crate::hostio::{self, Cancel};
use crate::locks;
use crate::roc::{self, host};
use crate::store;
use crate::roc_platform_abi::{AnonStruct9106d6e78a7e5106 as Answer, RocBox, RocErasedCallable, RocListWith, RocStr, Template, incref_box, roc_drop_model};
use crate::view;
use boink_sched::fiber::Config;
use boink_sched::guard::{self, Reason};
use boink_sched::sched::{self, Body, Defer, Task, TaskId};
use std::cell::UnsafeCell;
use std::ffi::c_void;
use std::fmt::Write as _;
use std::sync::Arc;

type Bytes = RocListWith<u8, false>;
const NONE: u32 = engine::NONE;
const MS: u64 = 1_000_000;

/// Turns per `settle` before the run fails (a task that never waits for time).
const MAX_TURNS: usize = 10_000;
/// Budget units (resumes plus at-once yields) per turn in the simulation (R13).
pub const SIM_BUDGET: u32 = 64;
/// A task that makes this many host calls without a wait is canceled (the simulation's
/// stand-in for "runs too long"; then the watchdog, R15, applies).
const BUSY_HOSTS: u32 = 100_000;
/// Turns of `yield!` after a write, with no other wait, before the busy `when!`
/// detector names the task (R10).
const BUSY_TURNS: u32 = 100;
/// Real mode: a task that runs this long without a wait is canceled (R15).
pub const REAL_BUSY_NS: u64 = 5_000_000_000;
/// R17: how long the exit runs the loop for the canceled tasks to end.
const EXIT_NS: u64 = 2_000_000_000;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    Record,
    Sim,
    Real,
}

/// The owner of a task: block handle, and the subscription index of a task node (NONE
/// for a handler's block, the root, or init).
#[derive(Clone, Copy, PartialEq, Eq)]
struct Owner {
    block: u64,
    sub: u32,
}

struct Info {
    serial: u32,
    id: TaskId,
    owner: Owner,
    anchor: u64,
    /// The block whose env and model the task's `Io` reads (`block` of `start!`).
    env_block: u64,
    key: Option<String>,
    path: String,
    /// Canceled (set by the scheduler's `on_cancel`, also for a cascade).
    canceled: bool,
    /// The busy `when!` detector (R10).
    busy_turns: u32,
    wrote: bool,
    busy_named: bool,
    /// The write set of its writes (WRITES W2, 3.5): the label scope of the handler that
    /// started it, its starter's for a task a task started, else all (`engine::ALL_WRITES`).
    writes: u64,
    /// `Ctx.top`: reads and writes at the root block (`env_block` 0); its children too.
    top: bool,
    /// The task of a `Cmd` reply (kind 66): its writes are dropped, with no refresh.
    quiet: bool,
    /// The spec host with a tape: the sheet of the tape for the kind 149 that runs.
    #[cfg(feature = "spec")]
    taped_sheet: Vec<u8>,
}

struct KeyEntry {
    anchor: u64,
    key: String,
    id: TaskId,
}

/// R9: the model and env of a freed block, while tasks that read through it run.
struct Snap {
    block: u64,
    model: RocBox,
    env: Vec<u64>,
    refs: u32,
}

struct Route {
    method: String,
    url: String,
    status: u16,
    body: String,
    delay_ms: u64,
}

/// A task waiting for an IO completion (real mode; at most one wait per task).
struct Pending {
    task: TaskId,
    seq: u32,
    /// The token that wakes the task: `seq`, or the shielded wait's (`join_completion`).
    wake: u32,
    done: Option<Completion>,
    /// The operation in flight (M4): canceled when the task's wait is canceled or the
    /// task ends in it (abandoned).
    cancel: Option<Arc<Cancel>>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum WsWhat {
    Accept,
    Refuse,
    Fail,
}
struct WsRule {
    url: String,
    what: WsWhat,
    why: String,
    delay_ms: u64,
    used: bool,
}
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum By {
    Us,
    Peer,
    Transport,
}
impl By {
    fn code(self) -> u8 {
        match self {
            By::Peer => 0,
            By::Us => 1,
            By::Transport => 2,
        }
    }
    fn name(self) -> &'static str {
        match self {
            By::Us => "us",
            By::Peer => "peer",
            By::Transport => "transport",
        }
    }
}
struct SimClosure {
    code: u16,
    reason: String,
    clean: bool,
    by: By,
}
struct SimConn {
    id: u64,
    url: String,
    max: u64,
    /// (text?, data)
    inbox: std::collections::VecDeque<(bool, Vec<u8>)>,
    closure: Option<SimClosure>,
    released: bool,
    /// A receive parked on this connection.
    waiter: Option<(TaskId, u32)>,
}
struct Sent {
    url: String,
    close: Option<u16>,
    data: Vec<u8>,
}

struct SimFile {
    path: String,
    data: Vec<u8>,
}
struct SimProc {
    program: String,
    code: i32,
    out: String,
    delay_ms: u64,
    used: bool,
}
struct SimWatch {
    id: u64,
    path: String,
    dir: bool,
    changes: std::collections::VecDeque<(u8, String)>,
    waiter: Option<(TaskId, u32)>,
}
struct SimSpawn {
    id: u64,
    lines: std::collections::VecDeque<Vec<u8>>,
    exit_at: u64,
    code: i32,
    waiters: Vec<(TaskId, u32)>,
}

const TAG_WATCH: u64 = 1 << 62;
const TAG_PROC: u64 = 1 << 61;
/// An HTTP transfer (`Http.open!`, `hostio::stream`).
const TAG_XFER: u64 = 1 << 60;
/// An exclusive section's hold (`io.exclusive!`, `locks.rs`).
const TAG_LOCK: u64 = 1 << 59;
/// A GPU handle of owner `Task` (kinds 122, 123, 131; `gpu_compute.rs`).
const TAG_GPU: u64 = 1 << 58;
/// The watch of changed assets of a scope (kind 146, `media.rs`).
const TAG_MEDIA: u64 = 1 << 56;
const TAG_MASK: u64 = TAG_WATCH | TAG_PROC | TAG_XFER | TAG_LOCK | TAG_GPU | TAG_MEDIA;
// Each bit, and each owner of completions below `u64::MAX`, is used once.
const _: () = {
    assert!((TAG_MASK | crate::gpu_compute::SENT).count_ones() == 7);
    let owners = [crate::store::PICK_TASK, crate::store::WRITE_TASK, crate::store::WATCH_TASK, crate::jobs::JOB_TASK, crate::game::TASK, crate::media::GPU_TASK];
    let (mut i, mut seen) = (0, 0u64);
    while i < owners.len() {
        seen |= 1 << (u64::MAX - owners[i]);
        i += 1;
    }
    assert!(seen.count_ones() as usize == owners.len());
};

/// The counters of the run (cumulative).
#[derive(Default, Clone, Copy)]
pub struct Counters {
    pub started: usize,
    pub canceled: usize,
    pub ended: usize,
    pub writes: usize,
    pub dropped: usize,
    pub defers: usize,
    pub requests: usize,
    pub applied: u64,
    pub stale: u64,
}

struct State {
    mode: Mode,
    /// The virtual clock (ns since the start of the run).
    vnow: u64,
    max_tasks: usize,
    turn_no: u64,
    /// The engine's epoch at the last wake of parked `when!`s (R10: wake on writes only).
    woke_epoch: u32,
    live: Vec<*mut Info>,
    serial: u32,
    keys: Vec<KeyEntry>,
    /// Kind 65 (`Ctx.root`, F4): the next `Host.start!` is owned by the root block.
    root_next: bool,
    /// Kind 65 with a text (`Ctx.top`): the next `Host.start!` also reads and writes at the root.
    top_next: bool,
    /// Kind 66 (`Cmd`, the `do` of `<boink:effect>`): the next `Host.start!` is a quiet reply.
    quiet_next: bool,
    snaps: Vec<Snap>,
    /// Live tasks whose env block is not the root (`engine::keep_before` while > 0).
    item_tasks: usize,
    /// Tasks parked until the next model write (kind 13).
    parked: Vec<(TaskId, u32)>,
    routes: Vec<Route>,
    request_log: Vec<String>,
    counts: Counters,
    trace: String,
    failure: Option<String>,
    /// The anchor of each block a defer was registered for (the block may go first).
    defer_anchors: Vec<(u64, u64)>,
    /// Tasks `Host.start!` gave before `sim`/`real` (record mode): block, key, box, and
    /// the act that started it with its write set (an await's task: its pending block), top, quiet.
    recorded: Vec<(u64, String, RocErasedCallable, Option<(engine::Act, u64)>, bool, bool)>,
    /// Main-stack writes made while the engine ran: block, box, writer's serial (0: none),
    /// write set (`engine::act_writes`).
    queued: Vec<(u64, RocErasedCallable, u32, u64)>,
    // Real mode.
    t0: u64,
    real_trace: bool,
    exit_code: Option<u8>,
    queue: Option<completion::Queue>,
    pending: Vec<Pending>,
    misuse: u64,
    /// Prints go through the writer thread (`--boink-run`, the window; R16), not straight
    /// to stdout (the script drivers, whose own output is on stdout).
    async_print: bool,
    /// A window app: it has a pointer to lock.
    windowed: bool,
    /// The scopes that watch for changed assets (kind 146).
    media_scopes: std::collections::HashSet<u64>,
    // WebSockets (simulation).
    ws_rules: Vec<WsRule>,
    sim_conns: Vec<SimConn>,
    sim_next: u64,
    sim_sent: Vec<Sent>,
    conns_held: usize,
    // Files, processes, desktop (simulation).
    res_next: u64,
    env_vars: Vec<(String, String)>,
    sim_files: Vec<SimFile>,
    sim_procs: Vec<SimProc>,
    sim_choosers: std::collections::VecDeque<Option<String>>,
    sim_watches: Vec<SimWatch>,
    sim_spawns: Vec<SimSpawn>,
    /// The timers of delayed awaits (RT14): the pending block and its time on the
    /// scheduler's clock (ns; 0 before the scheduler runs).
    delays: Vec<(u64, u64)>,
    /// The `Notify` posts that wait for their time, on the same clock.
    notifications: hostio::notify::Schedule,
}

struct Global(UnsafeCell<Option<State>>);
unsafe impl Sync for Global {}
static STATE: Global = Global(UnsafeCell::new(None));

/// The state. Never hold the reference across a fiber switch, an engine call or a
/// scheduler call that may run a hook.
#[inline(always)]
#[allow(clippy::mut_from_ref)]
fn ts() -> &'static mut State {
    unsafe {
        let s = &mut *STATE.0.get();
        if s.is_none() {
            *s = Some(State::new());
        }
        s.as_mut().unwrap()
    }
}

impl State {
    fn new() -> State {
        State {
            mode: Mode::Record,
            vnow: 0,
            max_tasks: 10_000,
            turn_no: 0,
            woke_epoch: 0,
            live: Vec::new(),
            serial: 0,
            keys: Vec::new(),
            root_next: false,
            top_next: false,
            quiet_next: false,
            snaps: Vec::new(),
            item_tasks: 0,
            parked: Vec::new(),
            routes: Vec::new(),
            request_log: Vec::new(),
            counts: Counters::default(),
            trace: String::new(),
            failure: None,
            defer_anchors: Vec::new(),
            recorded: Vec::new(),
            queued: Vec::new(),
            t0: 0,
            real_trace: false,
            exit_code: None,
            queue: None,
            pending: Vec::new(),
            misuse: 0,
            async_print: false,
            windowed: false,
            media_scopes: Default::default(),
            ws_rules: Vec::new(),
            sim_conns: Vec::new(),
            sim_next: 1,
            sim_sent: Vec::new(),
            conns_held: 0,
            res_next: 1,
            env_vars: Vec::new(),
            sim_files: Vec::new(),
            sim_procs: Vec::new(),
            sim_choosers: std::collections::VecDeque::new(),
            sim_watches: Vec::new(),
            sim_spawns: Vec::new(),
            delays: Vec::new(),
            notifications: Default::default(),
        }
    }
}

#[inline(always)]
fn inf(i: *mut Info) -> &'static mut Info {
    unsafe { &mut *i }
}

pub fn mode() -> Mode {
    ts().mode
}

fn sim_clock() -> u64 {
    ts().vnow
}

fn vms() -> u64 {
    ts().vnow / MS
}

fn note(line: String) {
    let s = ts();
    if s.mode == Mode::Real {
        // Wall-clock times are not golden: the trace goes to stderr, on request.
        if s.real_trace {
            eprintln!("  @{} {line}", (sched::now() - s.t0) / MS);
        }
        return;
    }
    let _ = writeln!(s.trace, "  @{} {line}", s.vnow / MS);
}

fn fail(msg: String) {
    let s = ts();
    if s.failure.is_none() {
        s.failure = Some(msg);
    }
}

fn info_of(t: *mut Task) -> Option<*mut Info> {
    let p = unsafe { (*t).info };
    if p.is_null() { None } else { Some(p as *mut Info) }
}

/// The running task's info (on its fiber, or in its `call_on_main`).
fn current_info() -> Option<*mut Info> {
    if !sched::running() {
        return None;
    }
    sched::current().and_then(info_of)
}

// ---------------------------------------------------------------- the driver's API

/// A script command of the simulation host, or false when `w[0]` is not one.
/// Failures go to `take_failure`.
pub fn command(w: &[String]) -> bool {
    let cmd = w[0].as_str();
    if ws_command(w) || res_command(w) {
        return true;
    }
    let num = |i: usize| -> Option<u64> { w.get(i).and_then(|x| x.parse().ok()) };
    match cmd {
        "real" => {
            if w.len() != 1 {
                return bad_usage("real");
            }
            if mode() != Mode::Record {
                fail("the host runs already".into());
                return true;
            }
            enable_real();
            true
        }
        "wait" => {
            let Some(n) = num(1).filter(|_| w.len() == 2) else { return bad_usage("wait MS") };
            if mode() != Mode::Real {
                fail("wait needs `real` first".into());
                return true;
            }
            run_for(n * MS);
            true
        }
        "sim" => {
            if mode() != Mode::Record {
                fail("sim twice".into());
                return true;
            }
            let mut seed = 0u64;
            if w.len() == 2 {
                let Some(s) = num(1) else { return bad_usage("sim [SEED]") };
                seed = s;
            }
            if let Ok(e) = std::env::var("BOINK_SIM_SEED") {
                seed = e.parse().unwrap_or(seed);
            }
            enable_sim(seed);
            true
        }
        #[cfg(feature = "spec")]
        "upload-room" => {
            let Some(n) = num(1).filter(|_| w.len() == 2) else { return bad_usage("upload-room BYTES") };
            crate::media::spec_room(n as i64);
            true
        }
        "advance" => {
            let Some(n) = num(1).filter(|_| w.len() == 2) else { return bad_usage("advance MS") };
            if need_sim() {
                advance(n * MS);
            }
            true
        }
        "route" => {
            if w.len() != 5 && w.len() != 6 {
                return bad_usage("route METHOD URL STATUS \"body\" [MS]");
            }
            let Ok(status) = w[3].parse::<u16>() else { return bad_usage("route: STATUS") };
            let delay = if w.len() == 6 {
                match w[5].parse::<u64>() {
                    Ok(d) => d,
                    Err(_) => return bad_usage("route: MS"),
                }
            } else {
                0
            };
            ts().routes.push(Route { method: w[1].clone(), url: w[2].clone(), status, body: w[4].clone(), delay_ms: delay });
            true
        }
        "max_tasks" => {
            let Some(n) = num(1).filter(|_| w.len() == 2) else { return bad_usage("max_tasks N") };
            ts().max_tasks = n as usize;
            true
        }
        "expect" if w.len() == 3 && w[1] == "running" => {
            let Some(n) = num(2) else { return bad_usage("expect running N") };
            let got = ts().live.len();
            if n as usize != got {
                fail(format!("running tasks: expected {n}, got {got}"));
            }
            true
        }
        // Spec hosts only: `call` from the script would keep every kind (the HTTP client
        // included) linked into a release host that never calls it (+2.3 MB in a counter).
        #[cfg(feature = "spec")]
        "expect" if w.len() == 4 && w[1] == "call" => {
            // The answer's status to kind KIND asked off a task (the script runs outside one).
            let (Some(k), Some(want)) = (num(2), num(3)) else { return bad_usage("expect call KIND STATUS") };
            if need_sim() {
                let mut a = Args::new(RocStr::empty(), Bytes::empty());
                let r = call(k as u32, 0, &mut a);
                unsafe {
                    r.text.decref(host());
                    r.body.decref(host());
                }
                if u64::from(r.status) != want {
                    fail(format!("call {k} off a task: expected status {want}, got {}", r.status));
                }
            }
            true
        }
        "expect" if w.len() == 3 && w[1] == "abandoned" => {
            let Some(n) = num(2) else { return bad_usage("expect abandoned N") };
            let got = abandoned();
            if n as usize != got {
                fail(format!("abandoned tasks: expected {n}, got {got}"));
            }
            true
        }
        "expect" if w.len() == 3 && w[1] == "now" => {
            let Some(n) = num(2) else { return bad_usage("expect now MS") };
            if need_sim() && n != vms() {
                fail(format!("virtual time: expected {n} ms, got {}", vms()));
            }
            true
        }
        _ => false,
    }
}

fn bad_usage(u: &str) -> bool {
    fail(format!("usage: {u}"));
    true
}

fn need_sim() -> bool {
    if mode() == Mode::Sim {
        return true;
    }
    fail("needs `sim` first".into());
    false
}

fn init_sched(cfg: Config) {
    sched::init(roc::glue::GLUE, cfg);
    let s = sched::st();
    s.on_end = Some(on_end);
    s.on_cancel = Some(on_cancel);
    s.run_defer = Some(run_defer);
    s.release_conn = Some(release_conn);
    // R14 and R15.
    s.propagate_crash = true;
}

/// The fiber stacks: `BOINK_TASK_STACK_MB` (default 8 MiB, as the DVUI host), guard 256 KiB.
pub fn stack_config() -> Config {
    let mut cfg = Config::default();
    if let Some(mb) = std::env::var("BOINK_TASK_STACK_MB").ok().and_then(|v| v.parse::<usize>().ok()) {
        cfg.stack_size = mb.clamp(1, 1024) * 1024 * 1024;
    }
    cfg
}

fn enable_sim(seed: u64) {
    ts().mode = Mode::Sim;
    init_sched(stack_config());
    let s = sched::st();
    s.clock = sim_clock;
    s.seed = seed;
    s.budget_units = SIM_BUDGET;
    s.busy_hosts = BUSY_HOSTS;
    ts().vnow = 0;
    ts().woke_epoch = engine::epoch();
    start_recorded();
    settle();
}

/// Tasks that `init!` (or a step) started while nothing ran: owned by the root, or by
/// the act that started them (an await mounted before `sim`: its pending block).
fn start_recorded() {
    let rec = std::mem::take(&mut ts().recorded);
    for (block, key, task, act, top, quiet) in rec {
        start_task_as(block, &key, task, act, false, top, quiet);
    }
}

/// Start the real host on the mounted app: the wall clock, the time budget (R13), the
/// watchdog and busy detector in time (R15), the completion queue with `waker`, the IO
/// threads (`hostio`; headless: the in-memory clipboard, no dialogs).
pub fn enable_real_with(waker: completion::Waker) {
    enable_real_as(waker, false, false);
}

/// `enable_real_with` for the window (`window`: the system clipboard and dialogs) and
/// `--boink-run` (`async_print`: prints through the writer thread, R16).
pub fn enable_real_as(waker: completion::Waker, window: bool, async_print: bool) {
    let s = ts();
    s.mode = Mode::Real;
    s.t0 = sched::now();
    s.real_trace = std::env::var("BOINK_TRACE").is_ok_and(|v| !v.is_empty() && v != "0");
    s.async_print = async_print;
    s.windowed = window;
    let q = completion::Queue::new(waker);
    hostio::start(q.clone(), window);
    s.queue = Some(q);
    init_sched(stack_config());
    let sc = sched::st();
    sc.budget_units = 0;
    sc.busy_ns = REAL_BUSY_NS;
    ts().woke_epoch = engine::epoch();
    start_recorded();
}

fn enable_real() {
    enable_real_with(completion::Waker::headless());
    real_settle();
}

/// The counters of the run so far.
pub fn counts() -> Counters {
    ts().counts
}

/// Tasks running now (the spec driver's `expect-react` gauge `running`, RT1b; the harness's
/// `expect running N`).
#[cfg(feature = "spec")]
pub fn running() -> usize {
    ts().live.len()
}

/// Completions that answered a wait they did not belong to (always 0).
pub fn misuse() -> u64 {
    ts().misuse
}

/// The completion queue of the real task layer.
pub fn queue() -> Option<completion::Queue> {
    ts().queue.clone()
}

/// The code of `io.exit!`, if it was called.
pub fn exit_code() -> Option<u8> {
    ts().exit_code
}

/// Idle: nothing can happen any more without an outside event: no task runnable or
/// yielded, no timer, no IO wait, no task node to start, no completion queued.
pub fn idle() -> bool {
    if mode() == Mode::Record || !sched::running() {
        return true;
    }
    if sched::runnable() > 0 || sched::yielded() > 0 || sched::next_deadline().is_some() || !ts().delays.is_empty() {
        return false;
    }
    if !ts().pending.is_empty() {
        return false;
    }
    if ts().queue.as_ref().is_some_and(|q| q.has_items()) || crate::jobs::busy() {
        return false;
    }
    !view::task_starts_pending()
}

/// The window loop's bound on its wait, in ns (6.3 step 1): 0 while a task is runnable
/// or yielded, a task node waits for its starter or a completion is queued; else the
/// time to the next timer; None when no timer is set (wait for an event).
pub fn wait_bound() -> Option<u64> {
    if mode() != Mode::Real {
        return None;
    }
    if sched::runnable() > 0 || sched::yielded() > 0 {
        return Some(0);
    }
    if ts().queue.as_ref().is_some_and(|q| q.has_items()) || view::task_starts_pending() {
        return Some(0);
    }
    [sched::next_deadline(), next_delay(), ts().notifications.next(), crate::jobs::next_deadline()].into_iter().flatten().min().map(|d| d.saturating_sub(sched::now()))
}

/// One loop turn of the real host: start mounted task nodes, wait at most `max_ns` for
/// a completion or the next timer (not at all while a task is runnable), drain the
/// completions, run the runnable tasks under the budget.
pub fn real_turn(max_ns: u64) {
    start_mounted();
    let mut wait = max_ns;
    if let Some(b) = wait_bound() {
        wait = wait.min(b);
    }
    if wait > 0 {
        if let Some(q) = ts().queue.as_ref() {
            q.wait(wait);
        }
    }
    drain();
    crate::jobs::expire(sched::now());
    fire_delays(sched::now());
    fire_notifications(sched::now());
    sched::turn();
    ts().turn_no += 1;
    crate::gpu_compute::end_turn();
    crate::game::pump();
    law();
    store::end_turn();
}

/// Run turns until no task is runnable now (a script step; no waiting for IO or time).
fn real_settle() {
    let mut turns = 0;
    loop {
        start_mounted();
        drain();
        if sched::runnable() == 0 && sched::yielded() == 0 {
            if view::task_starts_pending() || tape_wake() {
                continue;
            }
            break;
        }
        if turns >= MAX_TURNS {
            fail(format!("tasks still runnable after {MAX_TURNS} turns"));
            break;
        }
        real_turn(0);
        turns += 1;
    }
}

/// Run the loop for `ns` of wall time (a script's `wait`), or until idle when `ns` is
/// None (`--boink-run`); stops early once `io.exit!` was called.
pub fn run_for(ns: u64) {
    let until = sched::now() + ns;
    loop {
        let n = sched::now();
        if n >= until || exit_code().is_some() {
            break;
        }
        real_turn(until - n);
    }
    real_settle();
}

/// `--boink-run`: the real loop until idle or `exit!`, at most `limit_ns`. False on the limit.
pub fn run_until_idle(limit_ns: u64) -> bool {
    let until = sched::now() + limit_ns;
    loop {
        if exit_code().is_some() || idle() {
            return true;
        }
        let n = sched::now();
        if n >= until {
            return false;
        }
        real_turn(until - n);
    }
}

/// Take the completions pushed so far (FIFO): each goes to the task whose wait it
/// answers, which becomes runnable; a completion whose wait is gone is dropped (stale).
fn drain() {
    let Some(q) = ts().queue.as_ref() else { return };
    for c in q.drain() {
        // A pick dialog's answer and a store write's end wait in no task (`store.rs`).
        if c.task == store::PICK_TASK {
            store::pick_done(c);
            continue;
        }
        if c.task == store::WRITE_TASK {
            store::write_done();
            continue;
        }
        if c.task == store::WATCH_TASK {
            store::external_changed();
            continue;
        }
        // Parts of uploads wait for the GPU.
        if c.task == crate::media::GPU_TASK {
            if let Some(m) = crate::media::loaded() {
                m.pump(crate::gpu_compute::upload);
            }
            continue;
        }
        // A mapped slab of the frame loop: `game::pump` takes it.
        if c.task == crate::game::TASK {
            continue;
        }
        if c.task == crate::jobs::JOB_TASK {
            crate::jobs::deliver();
            continue;
        }
        let s = ts();
        match s.pending.iter_mut().find(|p| p.task == c.task) {
            Some(p) if p.seq == c.seq && p.done.is_none() => {
                let (task, wake) = (p.task, p.wake);
                p.done = Some(c);
                sched::wake_if(task, wake);
            }
            _ => s.counts.stale += 1,
        }
    }
}

/// Park until the pending wait of `i` is answered or canceled; the completion, or None
/// when canceled. (Real mode; the M4 IO kinds register their waits through it.)
fn await_completion(i: *mut Info) -> Option<Completion> {
    let ok = sched::end_wait();
    take_completion(i, ok)
}

/// The end of a pending wait of `i` (`ok`: not canceled): its entry goes, and its
/// completion is given (None when canceled).
fn take_completion(i: *mut Info, ok: bool) -> Option<Completion> {
    let id = inf(i).id;
    let s = ts();
    let k = s.pending.iter().position(|p| p.task == id).unwrap_or_else(|| guard::fatal("tasks: a pending wait went missing"));
    let p = s.pending.swap_remove(k);
    if !ok {
        if p.done.is_some() {
            s.counts.stale += 1;
        }
        return None;
    }
    match p.done {
        Some(c) => {
            if c.seq != p.seq {
                s.misuse += 1;
            }
            s.counts.applied += 1;
            Some(c)
        }
        None => {
            s.misuse += 1;
            None
        }
    }
}

/// Register a wait for a completion of the running task (real mode); its waiter.
fn register_wait(i: *mut Info, seq: u32) -> completion::Waiter {
    let id = inf(i).id;
    ts().pending.push(Pending { task: id, seq, wake: seq, done: None, cancel: None });
    completion::Waiter { task: id, seq }
}

/// Real mode: start an operation that ends with one completion (`start` gets its waiter
/// and gives its cancel handle) and wait for it. None when the task was canceled (the
/// operation is canceled then too).
fn io_wait(i: *mut Info, start: impl FnOnce(completion::Waiter) -> Arc<Cancel>) -> Option<Completion> {
    let seq = sched::begin_wait()?;
    let w = register_wait(i, seq);
    let c = start(w);
    if let Some(p) = ts().pending.iter_mut().find(|p| p.task == w.task) {
        p.cancel = Some(c.clone());
    }
    let r = await_completion(i);
    if r.is_none() {
        c.cancel();
    }
    r
}

/// Real mode: as `io_wait`, for an operation that owns something outside the host (a
/// child process). When the wait is canceled the operation is canceled and the task then
/// waits, shielded, for the operation's own completion, so the canceled call returns
/// only after the operation ended: a canceled `run` returns once its child is reaped,
/// never while the child runs or is a zombie (Q10; at most the SIGKILL grace, 2 s).
fn io_wait_join(i: *mut Info, start: impl FnOnce(completion::Waiter) -> Arc<Cancel>) -> Option<Completion> {
    let seq = sched::begin_wait()?;
    let w = register_wait(i, seq);
    let c = start(w);
    if let Some(p) = ts().pending.iter_mut().find(|p| p.task == w.task) {
        p.cancel = Some(c.clone());
    }
    let ok = sched::end_wait();
    if !ok {
        c.cancel();
        join_completion(w.task);
    }
    take_completion(i, ok)
}

/// Wait, shielded from cancels, until the pending wait of task `id` has its completion.
fn join_completion(id: TaskId) {
    loop {
        let Some(p) = ts().pending.iter_mut().find(|p| p.task == id) else { return };
        if p.done.is_some() {
            return;
        }
        p.wake = sched::begin_shielded_wait();
        sched::end_shielded_wait();
    }
}

/// A spawned child's scope ended on the task's own fiber: release it (SIGTERM, SIGKILL
/// after 2 s) and wait, shielded, until it was reaped, so the code after the scope never
/// sees it still running (Q10). Elsewhere (a task torn down on the main stack) it is
/// released only.
fn release_proc_joined(t: *mut Task, n: u64) {
    if !sched::is_current(t) {
        hostio::procs::release(n);
        return;
    }
    let id = unsafe { (*t).id };
    if ts().pending.iter().any(|p| p.task == id) {
        hostio::procs::release(n);
        return;
    }
    let seq = sched::begin_shielded_wait();
    let w = completion::Waiter { task: id, seq };
    ts().pending.push(Pending { task: id, seq, wake: seq, done: None, cancel: None });
    if hostio::procs::release_join(n, w) {
        join_completion(id);
    }
    let s = ts();
    if let Some(k) = s.pending.iter().position(|p| p.task == id) {
        s.pending.swap_remove(k);
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Ready {
    Ready,
    Timeout,
    Canceled,
}

/// Real mode, a receive-type wait: `arm` registers the waiter with the resource unless
/// its answer is there already (then at once `Ready`); the resource posts a `ready`
/// completion when something arrives. `deadline` (ns on the scheduler's clock) bounds it.
/// The caller looks at the resource again after `Ready`.
fn ready_wait(i: *mut Info, deadline: Option<u64>, arm: impl FnOnce(completion::Waiter) -> bool, disarm: impl FnOnce(completion::Waiter)) -> Ready {
    let Some(seq) = sched::begin_wait() else { return Ready::Canceled };
    let id = inf(i).id;
    let w = completion::Waiter { task: id, seq };
    if let Some(d) = deadline {
        if d <= sched::now() {
            return Ready::Timeout;
        }
    }
    if !arm(w) {
        return Ready::Ready;
    }
    ts().pending.push(Pending { task: id, seq, wake: seq, done: None, cancel: None });
    if let Some(d) = deadline {
        sched::timer_in(d.saturating_sub(sched::now()), seq);
    }
    let ok = sched::end_wait();
    let s = ts();
    let done = match s.pending.iter().position(|p| p.task == id) {
        Some(k) => s.pending.swap_remove(k).done.is_some(),
        None => false,
    };
    disarm(w);
    if !ok {
        if done {
            ts().counts.stale += 1;
        }
        return Ready::Canceled;
    }
    if done {
        ts().counts.applied += 1;
        return Ready::Ready;
    }
    match deadline {
        Some(d) if sched::now() >= d => Ready::Timeout,
        _ => Ready::Ready,
    }
}

/// After a driver step (an event): start mounted task nodes and run turns until no
/// task is runnable. Time does not move.
pub fn after_event() {
    apply_queued();
    if mode() == Mode::Record {
        return;
    }
    // A handler's write is a model write too (R10); a step that wrote nothing wakes nobody.
    if engine::epoch() != ts().woke_epoch {
        after_write();
    }
    if mode() == Mode::Real { real_settle() } else { settle() }
}

/// After the window loop dispatched an event (M2): apply the writes queued by its
/// handlers and wake the `when!` waiters of a model write. No turn runs here: the loop
/// runs one with `real_turn` (tasks never starve the window).
pub fn after_dispatch() {
    apply_queued();
    if mode() == Mode::Record {
        return;
    }
    if engine::epoch() != ts().woke_epoch {
        after_write();
    }
}

/// The failure since the last call, if any.
pub fn take_failure() -> Option<String> {
    ts().failure.take()
}

/// The trace lines since the last call.
pub fn take_trace() -> String {
    std::mem::take(&mut ts().trace)
}

/// Before the engine is torn down: cancel every task and run them to their end (R17,
/// bounded). True when no task and no fiber stack is left.
pub fn shutdown() -> bool {
    match mode() {
        Mode::Record => true,
        Mode::Real => {
            let n = ts().live.len();
            if n > 0 {
                note(format!("exit: cancel {n} task(s)"));
            }
            for i in ts().live.clone() {
                cancel_task(i, "exit");
            }
            let until = sched::now() + EXIT_NS;
            while !ts().live.is_empty() && sched::now() < until {
                real_turn(10 * MS);
            }
            let left = ts().live.len();
            if left > 0 {
                eprintln!("[host] exit: {left} task(s) did not end within 2 s");
            }
            // The IO threads: connections finish their closing handshakes, children are
            // killed, output is flushed, every thread is joined.
            if !hostio::stop(std::time::Duration::from_secs(2)) {
                eprintln!("[host] exit: an IO thread did not end within 2 s");
            }
            // The local storage written since the last write (the IO pool ended).
            store::flush();
            left == 0 && sched::st().pool.in_use == 0 && sched::live() == 0
        }
        Mode::Sim => {
            let n = ts().live.len();
            if n > 0 {
                note(format!("exit: cancel {n} task(s)"));
            }
            for i in ts().live.clone() {
                cancel_task(i, "exit");
            }
            settle();
            let left = ts().live.len();
            let stacks = sched::st().pool.in_use;
            let started = ts().counts.started;
            note(format!("exit: {started} task(s) started, {left} left, {stacks} fiber stack(s) in use"));
            left == 0 && stacks == 0 && sched::live() == 0
        }
    }
}

/// The spec step `reload` (an in-process restart of the app, before the engine is torn
/// down): cancel every task and run them to their end as `shutdown` does, but the task
/// layer stays in its mode (the IO threads run on, the simulation's clock goes on). Recorded
/// and queued boxes of the old app are dropped. True when no task is left.
#[cfg(feature = "spec")]
pub fn reset() -> bool {
    let s = ts();
    for (_, _, task, ..) in std::mem::take(&mut s.recorded) {
        roc::decref_fn(task);
    }
    for (_, f, _, _) in std::mem::take(&mut ts().queued) {
        roc::decref_fn(f);
    }
    if mode() == Mode::Record {
        return true;
    }
    for i in ts().live.clone() {
        cancel_task(i, "reload");
    }
    if mode() == Mode::Real {
        let until = sched::now() + EXIT_NS;
        while !ts().live.is_empty() && sched::now() < until {
            real_turn(10 * MS);
        }
    } else {
        settle();
    }
    let s = ts();
    s.parked.clear();
    s.keys.clear();
    s.defer_anchors.clear();
    s.live.is_empty()
}

/// Tasks abandoned so far (crash, stack overflow, watchdog): their heap leaks (R14).
pub fn abandoned() -> usize {
    if mode() != Mode::Record && sched::running() { sched::st().stats.abandoned } else { 0 }
}

/// After the engine is torn down: drop what is left (recorded boxes, snapshots).
pub fn deinit() {
    let s = ts();
    for (_, _, task, ..) in std::mem::take(&mut s.recorded) {
        roc::decref_fn(task);
    }
    for (_, f, _, _) in std::mem::take(&mut s.queued) {
        roc::decref_fn(f);
    }
    s.delays.clear();
    s.notifications.clear();
    if mode() == Mode::Record {
        return;
    }
    if sched::running() {
        sched::deinit();
    }
    crate::jobs::deinit();
    // Before the GPU goes: the saves that were asked for are finished.
    crate::media::shutdown();
    crate::game::shutdown();
    crate::gpu_compute::shutdown();
    let s = ts();
    for sn in std::mem::take(&mut s.snaps) {
        unsafe { roc_drop_model(sn.model) };
    }
    s.mode = Mode::Record;
}

// ---------------------------------------------------------------- turns and time

fn settle() {
    let mut turns = 0;
    loop {
        start_mounted();
        let due = sched::next_deadline().is_some_and(|d| d <= ts().vnow);
        if sched::runnable() == 0 && sched::yielded() == 0 && !due {
            if tape_wake() {
                continue;
            }
            break;
        }
        if turns >= MAX_TURNS {
            fail(format!("tasks still runnable after {MAX_TURNS} turns"));
            break;
        }
        if turns > 0 {
            note(format!("frame (turn {})", turns + 1));
        }
        sched::turn();
        turns += 1;
        ts().turn_no += 1;
        law();
    }
}

fn advance(by: u64) {
    let target = ts().vnow + by;
    settle();
    loop {
        let d_delay = next_delay();
        let d_job = crate::jobs::next_deadline();
        let d_notify = ts().notifications.next();
        let Some(d) = [sched::next_deadline(), d_delay, d_job, d_notify].into_iter().flatten().min() else { break };
        if d > target {
            break;
        }
        let s = ts();
        s.vnow = s.vnow.max(d);
        if d_delay == Some(d) {
            fire_delays(d);
        }
        if d_job == Some(d) {
            crate::jobs::expire(d);
        }
        if d_notify == Some(d) {
            fire_notifications(d);
        }
        settle();
    }
    ts().vnow = target;
    settle();
}

// ---------------------------------------------------------------- delayed awaits (RT14)

/// `boink_host_delay_timer`: the engine's timer of a delayed await's pending block `bh`
/// (`{#await}` `delay={ms}`), due `ms` from now on the scheduler's clock.
pub fn delay_timer(bh: u64, ms: u32) {
    let now = if mode() == Mode::Record || !sched::running() { 0 } else { (sched::st().clock)() };
    ts().delays.push((bh, now.saturating_add(ms as u64 * MS)));
}

/// The time of the first delay timer.
fn next_delay() -> Option<u64> {
    ts().delays.iter().map(|d| d.1).min()
}

/// Fire the delay timers due at clock time `now`, in time order (`engine::delay_fire`).
fn fire_delays(now: u64) {
    loop {
        let due = ts().delays.iter().enumerate().filter(|(_, d)| d.1 <= now).min_by_key(|(_, d)| d.1).map(|(k, _)| k);
        let Some(k) = due else { return };
        let (bh, _) = ts().delays.remove(k);
        if engine::delay_fire(bh) {
            view::flush();
            note(format!("delay: the await of block {} changed", bh & 0xFFFFF));
            law();
        }
    }
}

/// The render law after a turn: the DOM equals `View.render` of the model.
fn law() {
    if let Some(m) = view::law() {
        fail(format!("render law broken after a task turn\n  dom:    {}\n  render: {}", m.0, m.1));
    }
}

/// Call the starter of every task node mounted since the last call (on the main stack).
pub fn start_mounted() {
    view::flush();
    while let Some((block, index)) = view::next_task_start() {
        // A starter writes nothing (its refresh is not a model write, R10).
        let quiet = engine::epoch() == ts().woke_epoch;
        engine::fire(block, index, "");
        apply_queued();
        if quiet {
            ts().woke_epoch = engine::epoch();
        }
        view::flush();
    }
}

// ---------------------------------------------------------------- owners, keys, cancel

fn cancel_task(i: *mut Info, why: &str) {
    if inf(i).canceled {
        return;
    }
    sched::cancel(inf(i).id, why);
}

/// The scheduler marked a task canceled (R6: descendants first).
fn on_cancel(t: *mut Task, why: &str) {
    let Some(i) = info_of(t) else { return };
    inf(i).canceled = true;
    ts().counts.canceled += 1;
    // Its `core.Worker` jobs go (`on_cancel: Stop`), but for a finishing one.
    crate::jobs::asker_gone(inf(i).id);
    note(format!("t{} cancel ({why})", inf(i).serial));
}

fn find_key(anchor: u64, key: &str) -> Option<usize> {
    ts().keys.iter().position(|k| k.anchor == anchor && k.key == key)
}

fn info_by_id(id: TaskId) -> Option<*mut Info> {
    ts().live.iter().copied().find(|&i| inf(i).id == id)
}

/// Cancel the task under `key` in `anchor`'s table (not `except`) and drop the entry.
fn cancel_key(anchor: u64, key: &str, except: Option<*mut Info>) {
    let Some(n) = find_key(anchor, key) else { return };
    let id = ts().keys[n].id;
    if let Some(e) = except {
        if inf(e).id == id {
            return;
        }
    }
    ts().keys.swap_remove(n);
    if let Some(i) = info_by_id(id) {
        cancel_task(i, "key");
    }
}

fn enter_key(i: *mut Info, key: &str) {
    cancel_key(inf(i).anchor, key, Some(i));
    if find_key(inf(i).anchor, key).is_none() {
        let (anchor, id) = (inf(i).anchor, inf(i).id);
        ts().keys.push(KeyEntry { anchor, key: key.to_string(), id });
    }
    inf(i).key = Some(key.to_string());
}

/// A block is about to be freed (`boink_host_on_free`, inside the engine): cancel the
/// tasks it owns, keep the R9 snapshot, drop its key table.
pub fn on_free(bh: u64) {
    if mode() == Mode::Record {
        return;
    }
    let mut refs = 0;
    for i in ts().live.clone() {
        if inf(i).owner.block == bh {
            cancel_task(i, if inf(i).owner.sub != NONE { "node gone" } else { "block gone" });
        }
        if inf(i).env_block == bh {
            refs += 1;
        }
    }
    if refs > 0 {
        // R9: the part as it was when its block went.
        let env = engine::env_vec(bh);
        let model = engine::before_model();
        ts().snaps.push(Snap { block: bh, model, env, refs });
    }
    ts().keys.retain(|k| k.anchor != bh);
}

fn snap_of(bh: u64) -> Option<usize> {
    ts().snaps.iter().position(|s| s.block == bh)
}

/// Start a task (`Host.start!`). Takes the box.
pub fn start_task(block: u64, key: &str, task: RocErasedCallable) {
    // `Ctx.root` (kind 65 just before): the root block owns the task.
    let root = std::mem::take(&mut ts().root_next);
    let top = std::mem::take(&mut ts().top_next);
    // `Cmd` (kind 66 just before): a quiet reply.
    let quiet = std::mem::take(&mut ts().quiet_next);
    let act = engine::act().map(|a| (a, engine::act_writes()));
    if mode() == Mode::Record {
        // Started with no act, a recorded task is the root's.
        ts().recorded.push((block, key.to_string(), task, if root { None } else { act }, top, quiet));
        return;
    }
    start_task_as(block, key, task, act, root, top, quiet);
}

/// `start_task` with the act that started the task (None: a task or `init!` did); `root`:
/// owned by the root block, which keeps its key table (`Ctx.root`); `top`: it also reads and
/// writes at the root block (`Ctx.top`; the tasks it starts come with kind 65 too); `quiet`: a `Cmd` reply.
fn start_task_as(block: u64, key: &str, task: RocErasedCallable, act: Option<(engine::Act, u64)>, root: bool, top: bool, quiet: bool) {
    let block = if top { 0 } else { block };
    let mut owner = Owner { block: 0, sub: NONE };
    let mut path = String::new();
    let mut writes = engine::ALL_WRITES;
    if let Some((a, w)) = act {
        owner = Owner { block: a.block, sub: if a.sub { a.index } else { NONE } };
        writes = w;
        if a.sub {
            // Named by the nearest `id` around the task node.
            if let Some(id) = view::nearest_id(a.block) {
                let _ = write!(path, "#{id} ");
            }
            let p = a.event.trim_matches(' ');
            path.push_str(if p.is_empty() { "task" } else { p });
        } else {
            let _ = write!(path, "on {}", a.event);
        }
    } else if let Some(cur) = current_info() {
        if inf(cur).canceled {
            note(format!("t{} start dropped (canceled)", inf(cur).serial));
            roc::decref_fn(task);
            return;
        }
        owner = inf(cur).owner;
        writes = inf(cur).writes;
        path = format!("{} > {}", inf(cur).path, if key.is_empty() { "run" } else { key });
    } else {
        path.push_str("init");
    }
    if root {
        owner = Owner { block: 0, sub: NONE };
    }
    if ts().live.len() >= ts().max_tasks {
        // R15: a refused start is a task canceled at once.
        note(format!("start refused (max_tasks {}) [{path}]", ts().max_tasks));
        roc::decref_fn(task);
        return;
    }
    // The root at init has no block yet.
    let at_init = owner.block == 0 && owner.sub == NONE && !engine::live(0);
    let anchor = if at_init {
        0
    } else {
        match engine::anchor(owner.block) {
            Some(a) => a,
            None => {
                note("start dropped (owner gone)".into());
                roc::decref_fn(task);
                return;
            }
        }
    };
    let s = ts();
    s.serial += 1;
    s.counts.started += 1;
    let i = Box::into_raw(Box::new(Info {
        serial: s.serial,
        id: 0,
        owner,
        anchor,
        env_block: block,
        key: None,
        path,
        canceled: false,
        busy_turns: 0,
        wrote: false,
        busy_named: false,
        writes,
        top,
        quiet,
        #[cfg(feature = "spec")]
        taped_sheet: Vec::new(),
    }));
    s.live.push(i);
    if block != 0 {
        s.item_tasks += 1;
        engine::keep_before(true);
    }
    let id = sched::spawn_detached(Body::Unit(task), i as *mut c_void);
    inf(i).id = id;
    unsafe { (*sched::get(id).unwrap()).label = inf(i).serial };
    note(format!("t{} start [{}]{}{}{}", inf(i).serial, inf(i).path, if key.is_empty() { "" } else { " key " }, key, if top { " top" } else if root { " root" } else { "" }));
    if !key.is_empty() {
        enter_key(i, key);
    }
}

// ---------------------------------------------------------------- scopes and children

fn need_task(what: &str) -> *mut Info {
    if mode() == Mode::Record {
        guard::fatal(&format!("{what} with no scheduler running (a script needs `sim`)"));
    }
    if !sched::on_task() {
        guard::fatal(&format!("{what} runs in a task"));
    }
    current_info().unwrap_or_else(|| guard::fatal(&format!("{what} runs in a task")))
}

fn label_of(id: TaskId) -> u32 {
    sched::get(id).map(|t| unsafe { (*t).label }).unwrap_or(0)
}

/// `Host.spawn!`: a child of the running task's current scope (4.4). Takes the box. 0 (a
/// child that is canceled at once: `join` gives canceled) when the task is canceled (R6)
/// or `max_tasks` are live (R15).
pub fn spawn_child(task: RocErasedCallable) -> u64 {
    let cur = need_task("Task.spawn!");
    if inf(cur).canceled || ts().live.len() >= ts().max_tasks {
        if inf(cur).canceled {
            note(format!("t{} spawn dropped (canceled)", inf(cur).serial));
        } else {
            note(format!("t{} spawn refused (max_tasks {})", inf(cur).serial, ts().max_tasks));
        }
        roc::decref_fn(task);
        return 0;
    }
    let s = ts();
    s.serial += 1;
    s.counts.started += 1;
    let c = inf(cur);
    let i = Box::into_raw(Box::new(Info {
        serial: s.serial,
        id: 0,
        owner: c.owner,
        anchor: c.anchor,
        env_block: c.env_block,
        key: None,
        path: format!("{} > spawn", c.path),
        canceled: false,
        busy_turns: 0,
        wrote: false,
        busy_named: false,
        writes: c.writes,
        top: c.top,
        quiet: false,
        #[cfg(feature = "spec")]
        taped_sheet: Vec::new(),
    }));
    s.live.push(i);
    if inf(i).env_block != 0 {
        s.item_tasks += 1;
        engine::keep_before(true);
    }
    let id = sched::spawn_info(Body::Thunk(task), i as *mut c_void);
    inf(i).id = id;
    unsafe { (*sched::get(id).unwrap()).label = inf(i).serial };
    note(format!("t{} start [{}]", inf(i).serial, inf(i).path));
    id
}

/// `Host.join!`: 3 done, 2 canceled (the child, or this task: a cancellation point).
pub fn join_child(id: u64) -> u16 {
    let cur = need_task("Task.await!");
    let child = label_of(id);
    inf(cur).busy_turns = 0;
    let r = sched::join(id);
    note(format!("t{} await t{child}: {}", inf(cur).serial, r.name()));
    if r == sched::JoinResult::Done { 3 } else { 2 }
}

/// `Host.take!`: the result thunk of a done child, one more reference.
pub fn take_child(id: u64) -> RocErasedCallable {
    need_task("Task.await!");
    sched::take(id).unwrap_or_else(|| guard::fatal("Task: take! of a child that is not done"))
}

/// `Host.first!`: wait until one of the children has ended; its index. When this task
/// is canceled: 0 (the caller's `await!` then gives `Canceled`).
pub fn first_of(ids: &[u64]) -> u64 {
    let cur = need_task("Task.first!");
    inf(cur).busy_turns = 0;
    let k = sched::first(ids);
    match k {
        Some(n) => {
            let l = if n < ids.len() { label_of(ids[n]) } else { 0 };
            note(format!("t{} first of {}: t{l}", inf(cur).serial, ids.len()));
        }
        None => note(format!("t{} first of {}: canceled", inf(cur).serial, ids.len())),
    }
    k.unwrap_or(0) as u64
}

/// `Host.scope_open!`.
pub fn scope_open() -> u64 {
    let cur = need_task("Task.scope!");
    let id = sched::scope_open();
    note(format!("t{} scope s{id} open", inf(cur).serial));
    id
}

/// `Host.scope_close!`: cancel the scope's children that still run, wait for them,
/// release its connections, apply its defers (last first).
pub fn scope_close(id: u64) {
    let cur = need_task("Task.scope!");
    inf(cur).busy_turns = 0;
    if !sched::scope_close(id) {
        guard::fatal("Task: scope_close! of a scope that is not open");
    }
    note(format!("t{} scope s{id} closed", inf(cur).serial));
}

/// At the entry of every hosted function: the watchdog and the busy detector (R15).
pub fn tick() {
    if mode() != Mode::Record && sched::running() {
        sched::host_tick();
    }
}

/// A defer of an ended scope, on the main stack (R8): through its block, or the block's
/// anchor when the block went (same env); dropped when both are gone.
fn run_defer(t: *mut Task, d: Defer) {
    let block = d.tag;
    let who = unsafe { (*t).label };
    let at = if engine::live(block) {
        block
    } else {
        ts().defer_anchors.iter().find(|a| a.0 == block).map(|a| a.1).unwrap_or(block)
    };
    if engine::defer_apply(at, d.f, d.writes) {
        ts().counts.defers += 1;
        note(format!("t{who} defer applied"));
        after_write();
    } else {
        note(format!("t{who} defer dropped (block gone)"));
    }
}

fn remember_anchor(block: u64) {
    if ts().defer_anchors.iter().any(|a| a.0 == block) {
        return;
    }
    let Some(anchor) = engine::anchor(block) else { return };
    if anchor == block {
        return;
    }
    ts().defer_anchors.push((block, anchor));
}

/// On the main stack, when a task has ended.
fn on_end(t: *mut Task) {
    let Some(i) = info_of(t) else { return };
    unsafe { (*t).info = std::ptr::null_mut() };
    ts().counts.ended += 1;
    let task_id = unsafe { (*t).id };
    // A task abandoned in an IO wait: its wait goes, and the operation is canceled.
    let gone: Vec<Arc<Cancel>> = ts().pending.iter().filter(|p| p.task == task_id).filter_map(|p| p.cancel.clone()).collect();
    ts().pending.retain(|p| p.task != task_id);
    for c in gone {
        c.cancel();
    }
    // Its `core.Worker` jobs go with it, but for a finishing one.
    crate::jobs::asker_gone(task_id);
    let (state, why) = unsafe { ((*t).state, (*t).why) };
    let ii = inf(i);
    if state == sched::State::Crashed {
        let why = why.unwrap_or(Reason::Crash);
        let msg = match why {
            Reason::Crash => roc::crash_msg(),
            Reason::GuardHit | Reason::Canary => "stack overflow".into(),
            Reason::NoStack => "no stack".into(),
            Reason::Watchdog => "canceled, it did not end in time (R15)".into(),
            Reason::ChildCrashed => "a child crashed".into(),
        };
        match why {
            Reason::Watchdog => note(format!("t{} abandoned (watchdog)", ii.serial)),
            Reason::ChildCrashed => note(format!("t{} abandoned (a child crashed)", ii.serial)),
            _ => note(format!("t{} crashed: {msg}", ii.serial)),
        }
        // R14: one log line with the path, the message and the live-allocation count.
        if why != Reason::ChildCrashed {
            eprintln!(
                "[host] task {} [{}]: {msg} (live allocations {})",
                if why == Reason::Watchdog { "abandoned by the watchdog" } else { "crashed" },
                ii.path,
                roc::live()
            );
        }
    } else {
        note(format!("t{} {}", ii.serial, if ii.canceled { "end (canceled)" } else { "end" }));
    }
    if let Some(k) = ii.key.take() {
        if let Some(n) = find_key(ii.anchor, &k) {
            if ts().keys[n].id == ii.id {
                ts().keys.swap_remove(n);
            }
        }
    }
    if let Some(n) = snap_of(ii.env_block) {
        let s = ts();
        s.snaps[n].refs -= 1;
        if s.snaps[n].refs == 0 {
            let sn = s.snaps.swap_remove(n);
            unsafe { roc_drop_model(sn.model) };
        }
    }
    if ii.env_block != 0 {
        let s = ts();
        s.item_tasks -= 1;
        if s.item_tasks == 0 {
            engine::keep_before(false);
        }
    }
    ts().live.retain(|&x| x != i);
    unsafe { drop(Box::from_raw(i)) };
}

// ---------------------------------------------------------------- writes, model, env

/// A write on the main stack, outside the engine.
fn do_write(block: u64, f: RocErasedCallable, who: u32, writes: u64) {
    if !engine::live(block) {
        ts().counts.dropped += 1;
        note(format!("t{who} write dropped (block gone)"));
        return;
    }
    ts().counts.writes += 1;
    note(format!("t{who} write"));
    engine::defer_apply(block, f, writes);
    after_write();
}

/// The main-stack writes queued while the engine ran (each box dropped after).
pub fn apply_queued() {
    while !ts().queued.is_empty() {
        let (block, f, who, writes) = ts().queued.remove(0);
        do_write(block, f, who, writes);
        roc::decref_fn(f);
    }
}

/// After each applied write: tasks parked on kind 13 run again (R10).
fn after_write() {
    let s = ts();
    s.woke_epoch = engine::epoch();
    wake_parked();
}

fn wake_parked() {
    let ps = std::mem::take(&mut ts().parked);
    for (id, seq) in ps {
        sched::wake_if(id, seq);
    }
}

/// `Ctx.top`: the block that the running task reads and writes at (its `write`, the tag of
/// its defers, `model`, `env` and `part_gone`): the root for a top task, else `block`.
pub fn top_block(block: u64) -> u64 {
    match current_info() {
        Some(i) if inf(i).top => 0,
        _ => block,
    }
}

/// `Host.write!`. Takes the box. `tagged`: the mode (0 now, 1 at the end of the scope) in
/// bits 0 to 7, a writer tag (core `Writer`) from bit 8: the write has that writer's set
/// (`engine::writer_set`, X2b).
pub fn write(block: u64, tagged: u32, f: RocErasedCallable) {
    if mode() == Mode::Record {
        guard::fatal("Host.write! with no scheduler running (a script needs `sim`)");
    }
    part_gone(block);
    let cur = current_info();
    let wmode = tagged & 0xff;
    // The reply of a `Cmd` writes nothing: no write, no refresh.
    if let Some(i) = cur {
        if inf(i).quiet {
            note(format!("t{} write dropped (quiet)", inf(i).serial));
            roc::decref_fn(f);
            return;
        }
    }
    // The running task's set; else a handler's (its label scope) while its acts run; else all.
    let writes = engine::writer_set(
        match cur {
            Some(i) => inf(i).writes,
            None => engine::act_writes(),
        },
        tagged >> 8,
    );
    if wmode == 1 && sched::on_task() {
        // R8: applied when the current scope of the running task ends. The task is still
        // there then: a task ends only after its body scope closed.
        remember_anchor(block);
        sched::add_defer(Defer {
            tag: block,
            f,
            writes: if cur.is_some() { writes } else { engine::ALL_WRITES },
        });
        return;
    }
    if let Some(i) = cur {
        if inf(i).canceled {
            ts().counts.dropped += 1;
            note(format!("t{} write dropped (canceled)", inf(i).serial));
            roc::decref_fn(f);
            return;
        }
    }
    if sched::on_task() {
        // On the task's fiber: the write function runs here (a crash in it abandons the
        // task, R14); the engine refresh runs on the main stack. Roc code, not host code.
        let i = cur.unwrap();
        inf(i).wrote = true;
        let h = guard::save_host();
        let out = engine::write_compute(block, f);
        guard::restore_host(h);
        roc::decref_fn(f);
        let Some(out) = out else {
            ts().counts.dropped += 1;
            note(format!("t{} write dropped (block gone)", inf(i).serial));
            return;
        };
        let serial = inf(i).serial;
        let mut commit = move || {
            ts().counts.writes += 1;
            note(format!("t{serial} write"));
            engine::write_commit(block, out, writes);
            after_write();
        };
        sched::call_on_main(&mut commit);
        return;
    }
    let who = cur.map(|i| inf(i).serial).unwrap_or(0);
    if engine::running() {
        // A handler's `access!` (inside `boink_engine_dispatch`): after the handler returned.
        ts().queued.push((block, f, who, writes));
        return;
    }
    do_write(block, f, who, writes);
    roc::decref_fn(f);
}

/// `Host.settle!`: the end of an await's task (docs/BOINK_TASK_WRITES.md 4.3). Takes the box
/// of the settled part's table. A canceled task settles nothing: its table is dropped (R6).
/// Else, on the main stack, the engine swaps the part in for the pending part of `block`.
pub fn settle_await(block: u64, table: *mut Template) {
    if mode() == Mode::Record {
        guard::fatal("Host.settle! with no scheduler running (a script needs `sim`)");
    }
    let cur = current_info();
    let who = cur.map(|i| inf(i).serial).unwrap_or(0);
    let drop = cur.is_some_and(|i| inf(i).canceled);
    if drop {
        ts().counts.dropped += 1;
        note(format!("t{who} settle dropped (canceled)"));
    }
    let mut on_main = move || {
        if engine::settle(block, table, drop) {
            note(format!("t{who} settle ({} hole calls)", engine::stats().last_calls));
        } else if !drop {
            ts().counts.dropped += 1;
            note(format!("t{who} settle dropped (not a pending block)"));
        }
    };
    sched::call_on_main(&mut on_main);
}

/// F4: a task of `Ctx.root` (owned by the root block) that reads or writes its part after
/// the part went is canceled at that touch: the write is dropped, its next wait gives
/// `Canceled` (as on the web, which has no snapshot for the read).
fn part_gone(block: u64) {
    if let Some(i) = current_info() {
        if !inf(i).canceled && inf(i).owner.block == 0 && !engine::live(block) {
            cancel_task(i, "part gone");
        }
    }
}

/// `Host.model!`: the model now, or the snapshot of a freed block (R9).
pub fn model(block: u64) -> RocBox {
    if mode() == Mode::Record {
        guard::fatal("Host.model! with no scheduler running");
    }
    part_gone(block);
    if !engine::live(block) {
        if let Some(n) = snap_of(block) {
            let m = ts().snaps[n].model;
            unsafe { incref_box(m, 1) };
            return m;
        }
    }
    engine::model_ref(block)
}

/// `Host.env!`: the block's env now, or the snapshot's (R9).
pub fn env(block: u64) -> RocListWith<u64, false> {
    if mode() == Mode::Record {
        guard::fatal("Host.env! with no scheduler running");
    }
    part_gone(block);
    let e: Vec<u64> = if engine::live(block) {
        engine::env_vec(block)
    } else if let Some(n) = snap_of(block) {
        ts().snaps[n].env.clone()
    } else {
        Vec::new()
    };
    if e.is_empty() { RocListWith::empty() } else { unsafe { RocListWith::from_slice(&e, host()) } }
}

/// `Host.cancel_key!` from a handler: the key table of the block's anchor.
pub fn cancel_key_of(block: u64, key: &str) {
    if mode() == Mode::Record {
        return;
    }
    let anchor = match current_info() {
        Some(i) => inf(i).anchor,
        None => match engine::anchor(block) {
            Some(a) => a,
            None => return,
        },
    };
    note(format!("cancel key {key}"));
    cancel_key(anchor, key, None);
}

// ---------------------------------------------------------------- host operations

/// The Roc arguments of `Host.call!` (`text`, `body`): borrowed until `release`. A kind
/// that waits releases them before it parks, so an abandoned task leaks nothing.
pub struct Args {
    text: RocStr,
    pub(crate) body: Bytes,
    released: bool,
}

impl Args {
    pub fn new(text: RocStr, body: Bytes) -> Args {
        Args { text, body, released: false }
    }
    fn text(&self) -> String {
        String::from_utf8_lossy(self.text.as_slice()).into_owned()
    }
    fn body(&self) -> Vec<u8> {
        self.body.as_slice().to_vec()
    }
    pub fn release(&mut self) {
        if self.released {
            return;
        }
        self.released = true;
        unsafe {
            self.text.decref(host());
            self.body.decref(host());
        }
    }
}

fn answer(status: u16, num: u64, text: &[u8], body: &[u8]) -> Answer {
    Answer {
        status,
        num,
        text: if text.is_empty() { RocStr::empty() } else { RocStr::from_slice(text, host()) },
        body: if body.is_empty() { RocListWith::empty() } else { unsafe { RocListWith::from_slice(body, host()) } },
    }
}

fn wait_status(ok: bool) -> Answer {
    answer(if ok { 200 } else { 2 }, 0, b"", b"")
}

fn wall_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// Print a line of kind 11 in real mode: through the writer thread (R16) when the
/// host runs one, else at once.
fn print_out(stderr: bool, text: &str) {
    if ts().async_print {
        hostio::stdio::print(stderr, text);
    } else {
        print_real(stderr, text);
    }
}

/// Kind 16: the digest of the bytes (`SHA-1`, `SHA-256`, `SHA-384`, `SHA-512`).
fn digest(alg: &str, bytes: &[u8]) -> Answer {
    use sha2::Digest;
    let out: Vec<u8> = match alg {
        "SHA-1" => sha1::Sha1::digest(bytes).to_vec(),
        "SHA-256" => sha2::Sha256::digest(bytes).to_vec(),
        "SHA-384" => sha2::Sha384::digest(bytes).to_vec(),
        "SHA-512" => sha2::Sha512::digest(bytes).to_vec(),
        _ => return answer(0, 0, b"unknown digest", b""),
    };
    answer(200, out.len() as u64, b"", &out)
}

/// The largest count of kind 4.
const RANDOM_MAX: u64 = 65536;

/// Kind 4 (`Io.random_bytes!`): `num` bytes of the operating system's random source, real ones
/// in the simulation too.
fn random_bytes(num: u64) -> hostio::files::Answer {
    let failed = |why: &str| (6, 0, why.into(), Vec::new());
    if num > RANDOM_MAX {
        return failed("more than 65536 random bytes");
    }
    let mut out = vec![0; num as usize];
    match getrandom::fill(&mut out) {
        Ok(()) => (200, num, Vec::new(), out),
        Err(_) => failed("no random source"),
    }
}

/// Kinds 70 to 77, 83 and 84 (`store.rs`). A read answers at once. A write (71, 72, 75, 76)
/// of the local area on the real host answers when its file is written (the task waits for
/// the turn's flush: 200, 8 for a full disk or quota, 6 for any other failure); elsewhere
/// (a spec, the simulation, session storage, a call off a task) at once. A canceled task's
/// write answers 2 and changes nothing (the web rule).
fn store_call(kind: u32, num: u64, a: &mut Args) -> Answer {
    let info = current_info();
    let canceled = info.is_some_and(|i| inf(i).canceled);
    match kind {
        70 => match store::get(num, &a.text()) {
            Some(v) => answer(200, 0, v.as_bytes(), b""),
            None => answer(7, 0, b"", b""),
        },
        74 => match store::get_bytes(num, &a.text()) {
            Some(Ok(b)) => answer(200, 0, b"", &b),
            Some(Err(())) => answer(6, 0, b"not base64", b""),
            None => answer(7, 0, b"", b""),
        },
        71 | 72 | 75 | 76 => {
            if canceled {
                return answer(2, 0, b"", b"");
            }
            let key = a.text();
            let wait = match kind {
                71 => store::set(num, key, Some(String::from_utf8_lossy(a.body.as_slice()).into_owned())),
                72 => store::set(num, key, None),
                75 => store::set_bytes(num, key, a.body.as_slice()),
                _ => store::clear(num),
            };
            match info {
                Some(i) if wait => done_answer(io_wait(i, |w| store::await_flush(w))),
                _ => answer(200, 0, b"", b""),
            }
        }
        73 => {
            let (n, keys) = store::keys(num);
            answer(200, n, b"", keys.as_bytes())
        }
        // Durable: the area is a file.
        77 => answer(200, 1, b"", b""),
        83 => answer(if store::release(num) { 200 } else { 4 }, 0, b"", b""),
        _ => match store::url(num) {
            Some(u) => answer(200, 0, u.as_bytes(), b""),
            None => answer(4, 0, b"", b""),
        },
    }
}

/// Kinds 80 (read), 81 (digest) and 82 (save) of picked files (`store.rs`). A file the user
/// picked is read on the IO pool (a wait, as kind 30); a spec's bytes at once. A canceled
/// task gets 2 and nothing is saved.
fn picked_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    let text = a.text();
    let body = a.body();
    a.release();
    inf(i).busy_turns = 0;
    if inf(i).canceled {
        sched::begin_wait();
        return wait_status(false);
    }
    if kind == 82 {
        return save_call(i, num, text, body);
    }
    note(format!("t{serial} file {} h{num}", if kind == 80 { "read" } else { "digest" }));
    let Some(src) = store::source(num) else { return answer(4, 0, b"", b"") };
    match src {
        store::Source::Path(p) if mode() == Mode::Real => done_answer(io_wait(i, |w| store::submit(w, kind, p, text))),
        src => file_answer(store::answer_now(kind, &src, &text)),
    }
}

/// Kind 82: save `body` (`num` 0) or a copy of picked file `num` as a file the user places,
/// `name` the suggested name: 200 with where it went, 7 dismissed. Spec mode records it
/// under `name` (no dialog); the simulation takes the script's next `chooser` answer and
/// writes the simulated file; the real host asks the save chooser, then writes on the IO
/// pool.
fn save_call(i: *mut Info, num: u64, name: String, body: Vec<u8>) -> Answer {
    let serial = inf(i).serial;
    note(format!("t{serial} file save {name}{}", if num == 0 { String::new() } else { format!(" h{num}") }));
    let src = if num == 0 {
        None
    } else {
        match store::source(num) {
            Some(s) => Some(s),
            None => return answer(4, 0, b"", b""),
        }
    };
    #[cfg(feature = "spec")]
    if store::spec_mode() {
        let bytes = match &src {
            None => body,
            Some(s) => match store::bytes_of(s) {
                Ok(b) => b,
                Err(e) => return file_answer(e),
            },
        };
        store::record_save(name.clone(), bytes);
        return answer(200, 0, name.as_bytes(), b"");
    }
    if mode() != Mode::Real {
        if !sched::sleep_for(0) {
            return wait_status(false);
        }
        return match ts().sim_choosers.pop_front() {
            None => answer(6, 0, b"no chooser answer in the script", b""),
            Some(None) => {
                note(format!("t{serial} file save: dismissed"));
                answer(7, 0, b"", b"")
            }
            Some(Some(p)) => {
                let bytes = match &src {
                    None => body,
                    Some(s) => match store::bytes_of(s) {
                        Ok(b) => b,
                        Err(e) => return file_answer(e),
                    },
                };
                note(format!("t{serial} file save: {p}"));
                sim_set_file(&p, Some(&bytes));
                answer(200, 0, p.as_bytes(), b"")
            }
        };
    }
    // The save chooser (`title\0default`: the suggested name as its default).
    let Some(c) = io_wait(i, |w| hostio::desktop::choose(w, 1, &format!("\0{name}"))) else { return wait_status(false) };
    if c.status != 200 {
        return answer(c.status, c.num, &c.text, &c.body);
    }
    let to = String::from_utf8_lossy(&c.text).into_owned();
    note(format!("t{serial} file save to {to}"));
    let done = match src {
        None => io_wait(i, |w| hostio::files::submit(w, hostio::files::Op::Write, to.clone(), body, 0)),
        Some(s) => io_wait(i, |w| store::copy(w, s, to.clone())),
    };
    match done {
        None => wait_status(false),
        Some(c) if c.status == 200 => answer(200, 0, to.as_bytes(), b""),
        // Not 4 (`Gone`: the handle): the write's own failure.
        Some(c) => answer(6, 0, format!("cannot write {to}: {}", String::from_utf8_lossy(&c.text)).as_bytes(), b""),
    }
}

/// Kind 10 in real mode: the next line of standard input (a receive-type wait).
fn read_stdin(i: *mut Info) -> Answer {
    loop {
        match hostio::stdio::read_line() {
            hostio::stdio::Line::Line(l) => return answer(200, 0, &l, b""),
            hostio::stdio::Line::Eof => return answer(0, 0, b"", b""),
            hostio::stdio::Line::Empty => {}
        }
        if ready_wait(i, None, hostio::stdio::arm, hostio::stdio::disarm) == Ready::Canceled {
            note(format!("t{} read_line: canceled", inf(i).serial));
            return wait_status(false);
        }
    }
}

/// Print a line of kind 11 (or the host's own) in real mode.
fn print_real(stderr: bool, text: &str) {
    use std::io::Write;
    if stderr {
        let mut e = std::io::stderr().lock();
        let _ = writeln!(e, "{text}");
    } else {
        let mut o = std::io::stdout().lock();
        let _ = writeln!(o, "{text}");
        let _ = o.flush();
    }
}

/// `Host.call!` (5.3). Borrows the arguments; a kind that waits releases them first.
pub fn call(kind: u32, num: u64, a: &mut Args) -> Answer {
    #[cfg(feature = "spec")]
    if mode() != Mode::Record && crate::tape::has(kind) && crate::tape::present() {
        return taped_call(kind, num, a);
    }
    host_call(kind, num, a)
}

/// A call of the spec host with a tape: the answer that a replay gives (tape.rs), in its order.
#[cfg(feature = "spec")]
fn taped_call(kind: u32, num: u64, a: &mut Args) -> Answer {
    use crate::tape::{self, Form};
    let play = |f: &mut dyn FnMut(&mut tape::Player<tape::Wait>)| tape::with(f).expect("a tape plays");
    let i = current_info();
    let (mut number, mut form, mut given) = (0, Form::Taped, None);
    play(&mut |p| {
        number = p.ask(kind);
        (form, given) = (p.form(number), p.answer(number));
    });
    let mut own = wait_status(false);
    if form == Form::Taped {
        a.release();
    } else {
        let text = if kind == 143 { a.text() } else { String::new() };
        if let Some(i) = i {
            inf(i).taped_sheet = given.as_ref().filter(|_| kind == 149).map_or(Vec::new(), |t| t.body.clone());
        }
        own = host_call(kind, num, a);
        play(&mut |p| p.own(number, kind, num, &text, (own.status, own.num, own.text.as_slice(), own.body.as_slice())));
    }
    let mut now = None;
    play(&mut |p| now = p.now(number));
    if now.is_none() {
        if i.is_none() {
            play(&mut |p| p.differ(format!("call {number} of the game, of kind {kind}, is not at its place on the tape")));
        }
        // Park until the tape is at the answer.
        let waited = i.is_some_and(|i| {
            let Some(seq) = sched::begin_wait() else { return false };
            play(&mut |p| p.wait(number, (inf(i).id, seq)));
            sched::end_wait()
        });
        if !waited {
            play(&mut |p| p.forget(number));
            return own;
        }
    }
    let taped = given.expect("the tape has the answer that it gave");
    if form == Form::Own {
        return own;
    }
    if kind == 137 && !tape::within(&taped.text, own.text.as_slice()) {
        play(&mut |p| p.note("this GPU has lower limits or fewer formats than that of the recording".into()));
        return own;
    }
    // Its file is of this host, and `text_call` gave it the boxes of the tape.
    if kind == 149 && own.status == 200 && taped.status == 200 {
        return own;
    }
    unsafe {
        own.text.decref(host());
        own.body.decref(host());
    }
    answer(taped.status, taped.num, &taped.text, &taped.body)
}

/// No task can run: the next answer of the tape goes to its task. False: the tape waits for a turn,
/// for a call, or for an answer of this host.
fn tape_wake() -> bool {
    #[cfg(feature = "spec")]
    if let Some(Some((task, seq))) = crate::tape::with(|p| p.wake()) {
        sched::wake_if(task, seq);
        return true;
    }
    #[cfg(feature = "spec")]
    if !ts().parked.is_empty() && crate::tape::with(|p| p.looks()) == Some(true) {
        wake_parked();
        return true;
    }
    false
}

fn host_call(kind: u32, num: u64, a: &mut Args) -> Answer {
    if kind == 0 {
        return answer(0, 0, b"", b"");
    }
    // Embedded assets (`Desktop.add_assets!`): served to Blitz by `shell::AssetNet`; any mode.
    if kind == 48 {
        crate::shell::add_asset(&a.text(), a.body());
        return answer(200, 0, b"", b"");
    }
    // `Ctx.focus!` (M5): `num` 1 for the last match; applied after the update (`ui::run`).
    if kind == 49 {
        crate::ui::request_focus(a.text(), num == 1);
        return answer(200, 0, b"", b"");
    }
    // `Ctx.show_modal!` (`num` 0) and `close_modal!` (1) (DF6): applied after the update, as
    // the focus (`ui::run`).
    if kind == 59 {
        if !crate::store::mutant("modal-ignored") {
            crate::ui::request_modal(a.text(), num == 0);
        }
        return answer(200, 0, b"", b"");
    }
    // `Ctx.root` (F4): the next `Host.start!` is owned by the root block; any mode.
    if kind == 65 {
        ts().root_next = true;
        ts().top_next = !a.text().is_empty();
        return answer(200, 0, b"", b"");
    }
    // `Cmd` (say kind 15): the next `Host.start!` is a quiet reply; any mode.
    if kind == 66 {
        ts().quiet_next = true;
        return answer(200, 0, b"", b"");
    }
    // `Window.focus!` (M6): raise the window showing the first match of a selector.
    if kind == 57 {
        let ok = crate::ui::request_raise(&a.text());
        return answer(if ok { 200 } else { 7 }, 0, b"", b"");
    }
    // `Ctx.port_send!`: the router's port `boink.nav` moves the host's history (RT5, `nav.rs`);
    // any other port is a line, no effect (NV1).
    if kind == 58 {
        if num == 6 && a.text() == "boink.nav" {
            crate::nav::command(&String::from_utf8_lossy(&a.body()), crate::ui::scroll_y());
        } else if num == 6 && a.text() == "boink.pointer" {
            // `Ctx.release_pointer!(id)` (say kind 13: the pointer id) and `unlock_pointer!()`
            // (14: "") (EV3): the capture goes with no event; the lock ends after the update.
            match String::from_utf8_lossy(&a.body()).trim().parse::<u64>() {
                Ok(id) => crate::pointer::release(id),
                Err(_) => crate::pointer::request_unlock(),
            }
        } else if num == 6 && a.text() == "boink.scroll" {
            // `Ctx.scroll_to!` (say kind 3, WN4): "SELECTOR\nk KEY ALIGN" or "SELECTOR\ni INDEX ALIGN";
            // the lazy each scrolls after the update (`ui::run`, `lazy::scroll_to`).
            crate::ui::request_scroll(String::from_utf8_lossy(&a.body()).into_owned());
        } else if num == 6 && a.text() == "boink.tell" {
            crate::game::tell_game(&a.body());
        } else {
            crate::ignored::call(num);
        }
        return answer(200, 0, b"", b"");
    }
    // `Ctx.current_url!`: the URL of the history entry (RT5).
    if kind == 6 {
        return answer(200, 0, crate::nav::current().as_bytes(), b"");
    }
    // Storage and the picked files' release and URL (`store.rs`): at once, any mode, on or
    // off a task.
    if matches!(kind, 70..=77 | 83 | 84) {
        return store_call(kind, num, a);
    }
    let m = mode();
    if m == Mode::Record {
        guard::fatal("Host.call! with no scheduler running (a script needs `sim`)");
    }
    match kind {
        4 => return file_answer(random_bytes(num)),
        // Core `Media` (kinds 160 to 179): Blitz has no microphone, camera or sound.
        160..=179 => return answer(3, 0, b"media: not on Blitz", b""),
        5 => return answer(200, if m == Mode::Real { wall_ms() } else { vms() }, b"", b""),
        16 => return digest(&a.text(), a.body.as_slice()),
        18 => return answer(200, if m == Mode::Real { sched::now() / MS } else { vms() }, b"", b""),
        19 => return answer(200, 0, b"", b""),
        47 => {
            return match env_value(&a.text()) {
                Some(v) => answer(200, 0, v.as_bytes(), b""),
                None => answer(7, 0, b"", b""),
            };
        }
        _ => {}
    }
    let Some(i) = current_info() else {
        // Off a task: only the kinds that never wait.
        if kind == 11 {
            if m == Mode::Real {
                print_out(num == 2, &a.text());
            } else {
                note(format!("{} \"{}\"", if num == 2 { "eprint" } else { "print" }, a.text()));
            }
            return answer(200, 0, b"", b"");
        }
        // A kind that runs in a task has no business off one; any other kind is unknown, which
        // an answer says (3), as the DVUI host does.
        if matches!(kind, 1 | 2 | 3 | 10 | 12 | 13 | 14 | 15 | 17 | 30..=41 | 45 | 46 | 50..=56 | 105..=109 | 180..=182) {
            guard::fatal("Host.call!: this kind runs in a task");
        }
        note(format!("kind {kind}: unknown off a task"));
        return answer(3, 0, b"unknown host operation", b"");
    };
    if matches!(kind, 1 | 2 | 10 | 13 | 180) {
        inf(i).busy_turns = 0;
    }
    let serial = inf(i).serial;
    match kind {
        2 => {
            a.release();
            let quiet = repeat_canceled(i);
            if !quiet {
                note(format!("t{serial} sleep {num}"));
            }
            let ok = sched::sleep_for(num * MS);
            if !ok && !quiet {
                note(format!("t{serial} sleep: canceled"));
            }
            wait_status(ok)
        }
        3 => {
            a.release();
            let turn0 = ts().turn_no;
            let quiet = repeat_canceled(i);
            let ok = sched::yield_turn();
            if !ok && !quiet {
                note(format!("t{serial} yield: canceled"));
            }
            busy_check(i, turn0);
            wait_status(ok)
        }
        13 => {
            a.release();
            let Some(seq) = sched::begin_wait() else { return wait_status(false) };
            let id = inf(i).id;
            ts().parked.push((id, seq));
            note(format!("t{serial} when: park"));
            let ok = sched::end_wait();
            if !ok {
                note(format!("t{serial} when: canceled"));
            }
            wait_status(ok)
        }
        1 => request(i, num, a),
        78 => lock_take(i, a),
        79 => {
            a.release();
            answer(if locks::release(num & !TAG_MASK) { 200 } else { 4 }, 0, b"", b"")
        }
        10 => {
            a.release();
            if m == Mode::Real {
                return read_stdin(i);
            }
            note(format!("t{serial} read_line: no stdin in the simulation"));
            answer(0, 0, b"", b"")
        }
        11 => {
            if !inf(i).canceled {
                if m == Mode::Real {
                    print_out(num == 2, &a.text());
                } else {
                    note(format!("t{serial} {} \"{}\"", if num == 2 { "eprint" } else { "print" }, a.text()));
                }
            }
            answer(200, 0, b"", b"")
        }
        12 => {
            let k = a.text();
            note(format!("t{serial} cancel key {k}"));
            cancel_key(inf(i).anchor, &k, None);
            answer(200, 0, b"", b"")
        }
        14 => {
            note(format!("t{serial} failed: {}", a.text()));
            if m == Mode::Real {
                // R12: one line on standard error.
                print_out(true, &format!("task failed [{}]: {}", inf(i).path, a.text()));
            }
            answer(200, 0, b"", b"")
        }
        15 => {
            if !inf(i).canceled {
                request_exit(num as u8);
            }
            answer(200, 0, b"", b"")
        }
        17 => {
            if inf(i).canceled {
                return answer(200, 0, b"", b"");
            }
            let k = a.text();
            // `num` 1 (`first!`): a live task that holds the key keeps it; this one gets 7.
            if num & 1 != 0 {
                if let Some(n) = find_key(inf(i).anchor, &k) {
                    let id = ts().keys[n].id;
                    if id != inf(i).id && info_by_id(id).is_some_and(|o| !inf(o).canceled) {
                        note(format!("t{serial} key {k} held"));
                        return answer(7, 0, b"", b"");
                    }
                }
            }
            note(format!("t{serial} take key {k}"));
            enter_key(i, &k);
            answer(200, 0, b"", b"")
        }
        64 => {
            // `Fut.cancel!`: the child `num` and its descendants (R6).
            if let Some(c) = info_by_id(num) {
                note(format!("t{serial} cancel t{}", inf(c).serial));
                cancel_task(c, "fut");
            }
            answer(200, 0, b"", b"")
        }
        30..=41 | 45 | 46 | 50..=56 => {
            if m == Mode::Real {
                return real_res_call(i, kind, num, a);
            }
            res_call(i, kind, num, a)
        }
        80..=82 => picked_call(i, kind, num, a),
        180..=182 => notify_call(i, kind, a),
        105..=109 => xfer_call(i, kind, num, a),
        140..=142 => job_call(i, kind, num, a),
        120..=138 => gpu_call(i, kind, num, a),
        150..=152 => service_call(i, kind, num, a),
        // `core.Facts`: a fact that is 0 is left out, and this host has only its processors.
        157 => answer(200, 0, crate::controls::labels().as_bytes(), b""),
        158 => answer(200, 0, facts().as_bytes(), b""),
        143..=146 | 153 | 154 | 159 => media_call(i, kind, num, a),
        147 | 155 | 156 => media_tell(kind, num, a),
        149 => text_call(i, num, a),
        // The free kinds.
        139 | 148 => answer(3, 0, b"not on blitz", b""),
        // Core `Print`.
        186 | 187 => answer(3, 0, b"print: not on Blitz", b""),
        _ => {
            // A kind with no service here answers 3 (`NotHere`), never 0.
            note(format!("t{serial} kind {kind}: unknown"));
            answer(3, 0, b"not on blitz", b"")
        }
    }
}

/// `core.Facts`: a fact that is 0 is left out. The files, sounds and saves are those of
/// `libboink_media`, and text needs it for its pixels.
fn facts() -> String {
    let cores = std::thread::available_parallelism().map_or(0, |n| n.get());
    let mut lines = format!("cores {cores}");
    let mut add = |name: &str| {
        lines.push('\n');
        lines.push_str(name);
        lines.push_str(" 1");
    };
    if mode() == Mode::Real && crate::media::available() {
        for name in ["assets", "audio", "saves", "text-glyphs", "text-shaping"] {
            add(name);
        }
    }
    if crate::gamepad::supported() {
        add("pads");
        add("rumble");
    }
    if ts().windowed {
        add("pointer-lock");
    }
    lines
}

/// `libboink_media` in the real task layer, or the answer that says why not.
fn media() -> Result<(&'static crate::media::Media, completion::Queue), Answer> {
    let q = ts().queue.clone().filter(|_| mode() == Mode::Real);
    let Some(q) = q else { return Err(answer(3, 0, b"files and sounds need the real task layer (a spec with no seed)", b"")) };
    let m = crate::gpu_compute::on_main(|| crate::media::get(&q));
    m.map(|m| (m, q)).ok_or_else(|| answer(3, 0, b"no libboink_media beside the program", b""))
}

/// Start `kind` in the library and wait for its answer (a cancellation point).
fn media_wait(i: *mut Info, m: &'static crate::media::Media, q: &completion::Queue, kind: u32, num: u64, text: &[u8], body: &[u8]) -> Option<crate::media::Answer> {
    inf(i).busy_turns = 0;
    // The library names a watcher of changed files (kind 146) by this, and `release_conn` ends it.
    let scope = if kind == 146 { sched::scope_id() } else { inf(i).id };
    let mut ticket = 0;
    let done = io_wait(i, |w| {
        ticket = m.submit(kind, num, text, body, scope, w, q);
        if ticket == 0 {
            q.push(Completion::new(w, 8, 0, Vec::new(), Vec::new()));
        }
        hostio::Cancel::new()
    });
    let Some(done) = done else {
        m.cancel(ticket);
        return None;
    };
    if ticket == 0 {
        return Some(crate::media::Answer { status: done.status, num: 0, text: Vec::new(), body: Vec::new() });
    }
    m.take(ticket)
}

fn media_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let (text, body) = (a.text(), a.body());
    a.release();
    let (m, q) = match media() {
        Ok(x) => x,
        Err(r) => return r,
    };
    // A canceled task starts nothing, also no write of a save.
    if inf(i).canceled {
        return answer(2, 0, b"", b"");
    }
    // The watch of changed files ends with the scope of the task.
    if kind == 146 {
        let scope = sched::scope_id();
        if ts().media_scopes.insert(scope) {
            sched::add_conn(TAG_MEDIA | scope);
        }
    }
    match media_wait(i, m, &q, kind, num, text.as_bytes(), &body) {
        Some(r) => answer(r.status, r.num, &r.text, &r.body),
        None => answer(2, 0, b"", b""),
    }
}

/// Kinds 147, 155 and 156: no answer, no wait.
fn media_tell(kind: u32, num: u64, a: &mut Args) -> Answer {
    let body = a.body();
    a.release();
    if let Some(m) = crate::media::loaded() {
        m.tell(kind, num, &body);
    }
    answer(200, 0, b"", b"")
}

/// Kind 149: `num` 0 draws a sheet (`text` "FAMILY TAB WEIGHT PX SPREAD INK TAB MARK", the texts
/// in `body`), 1 gives a font a name ("FAMILY TAB SLICE TAB MARK").
fn text_call(i: *mut Info, num: u64, a: &mut Args) -> Answer {
    let (text, body) = (a.text(), a.body());
    a.release();
    let (m, q) = match media() {
        Ok(x) => x,
        Err(r) => return r,
    };
    let canceled = || answer(2, 0, b"", b"");
    if inf(i).canceled {
        return canceled();
    }
    let mut fields = text.split('\t');
    let (family, spec) = (fields.next().unwrap_or("").to_string(), fields.next().unwrap_or(""));
    let job = if num == 1 {
        let (file, slice) = spec.split_once(' ').unwrap_or((spec, ""));
        match media_wait(i, m, &q, 144, file.parse().unwrap_or(0), slice.as_bytes(), b"") {
            Some(r) if r.status == 200 => crate::text::Job::Font { family, bytes: r.body },
            Some(r) => return answer(r.status, 0, &r.text, b""),
            None => return canceled(),
        }
    } else {
        let mut words = spec.split(' ');
        let mut number = || words.next().and_then(|w| w.parse::<u32>().ok());
        let (weight, px, spread) = (number(), number(), number());
        let colour = spec.ends_with(" colour");
        match (weight, px, spread) {
            (Some(weight @ 1..=1000), Some(px @ 1..=8192), Some(spread @ 0..=8192)) => {
                let texts = String::from_utf8_lossy(&body).split('\0').map(str::to_string).collect();
                crate::text::Job::Raster { family, weight: weight as f32, px, spread, colour, texts }
            }
            _ => return answer(9, 0, format!("font {spec}").as_bytes(), b""),
        }
    };
    let task = inf(i).id;
    let mut started = false;
    let done = io_wait(i, |w| {
        started = crate::text::start(job, w, q.clone());
        if !started {
            q.push(Completion::new(w, 8, 0, Vec::new(), Vec::new()));
        }
        hostio::Cancel::new()
    });
    // A canceled request is drawn all the same, and its result is dropped at the task's next one.
    if done.is_none() {
        return canceled();
    }
    match crate::text::take(task) {
        Some(crate::text::Done::Status(status, why)) => answer(status, 0, why.as_bytes(), b""),
        Some(crate::text::Done::Sheet { sheet, pixels }) => {
            #[cfg(feature = "spec")]
            let (sheet, pixels) = in_taped_boxes(i, sheet, pixels, if spec.ends_with(" colour") { 4 } else { 1 });
            match media_wait(i, m, &q, 143, 1, b"\tboink:core.TextRaster", &pixels) {
                Some(r) if r.status == 200 => answer(200, r.num, b"", &sheet),
                Some(r) => answer(r.status, 0, &r.text, b""),
                None => canceled(),
            }
        }
        None => answer(8, 0, b"no thread to draw text", b""),
    }
}

/// A replay: the texts of this host's fonts in the boxes of the tape.
#[cfg(feature = "spec")]
fn in_taped_boxes(i: *mut Info, sheet: Vec<u8>, pixels: Vec<u8>, px: usize) -> (Vec<u8>, Vec<u8>) {
    let taped = std::mem::take(&mut inf(i).taped_sheet);
    if taped.is_empty() || taped == sheet {
        return (sheet, pixels);
    }
    crate::tape::with(|p| p.note("the fonts of this device are not those of the recording".into()));
    match crate::tape::fit(&sheet, &pixels, &taped, px) {
        Some(fitted) => (taped, fitted),
        None => (sheet, pixels),
    }
}

/// `core.Worker` (kinds 140 to 142, `jobs.rs`), in the simulation and the real task layer.
fn job_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let (text, body) = (a.text(), a.body());
    a.release();
    if !crate::jobs::is_on() {
        jobs_start();
    }
    match kind {
        140 => {
            if inf(i).canceled {
                return answer(2, 0, b"", b"");
            }
            let id = crate::jobs::submit(inf(i).id, &text, &body);
            answer(200, id, b"", b"")
        }
        141 => job_wait(i, num),
        _ => {
            crate::jobs::cancel(num);
            answer(200, 0, b"", b"")
        }
    }
}

/// `Host.services!`: the app has services. Nothing else refers to the hooks, so an app with none
/// links without the service code.
#[unsafe(no_mangle)]
pub extern "C" fn roc_services() {
    crate::jobs::enable(crate::jobs::Hooks { event: crate::game::service_event, ..crate::jobs::ROC_HOOKS });
}

/// `core.Worker` services (kinds 150 to 152, `jobs/services.rs`).
fn service_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let (text, body) = (a.text(), a.body());
    a.release();
    if !crate::jobs::is_on() {
        jobs_start();
    }
    match kind {
        150 if inf(i).canceled => answer(2, 0, b"", b""),
        150 if !crate::jobs::enabled() => answer(11, 0, b"no services in main", b""),
        150 => {
            let id = crate::jobs::open(inf(i).id, &text, &body);
            job_wait(i, id)
        }
        151 => {
            if !store::mutant("service-close-kept") {
                crate::jobs::close(num);
            }
            answer(200, 0, b"", b"")
        }
        _ if inf(i).canceled => answer(2, 0, b"", b""),
        _ => match crate::jobs::ask(inf(i).id, num, &body) {
            Some(id) => job_wait(i, id),
            None => answer(12, 0, b"", b""),
        },
    }
}

/// Kind 141: wait for the answer of job `id` (a cancellation point: the job is canceled too).
fn job_wait(i: *mut Info, id: u64) -> Answer {
    inf(i).busy_turns = 0;
    loop {
        if let Some(a) = crate::jobs::answer_of(id) {
            let mut r = answer(a.status, a.num, a.text, if a.hold.is_some() { b"" } else { a.body });
            // The job's own list, with a reference of the task's: no copy (perf-010 P13).
            if let Some(h) = a.hold {
                r.body = crate::jobs::take(h);
            }
            crate::jobs::release(id);
            return r;
        }
        let Some(seq) = sched::begin_wait() else {
            crate::jobs::cancel(id);
            return answer(2, 0, b"", b"");
        };
        crate::jobs::set_waiter(id, Some(crate::jobs::Waiter { task: inf(i).id, seq }));
        if !sched::end_wait() {
            crate::jobs::cancel(id);
            return answer(2, 0, b"", b"");
        }
    }
}

fn job_clock() -> u64 {
    (sched::st().clock)()
}

fn job_notify(w: crate::jobs::Waiter) {
    sched::wake_if(w.task, w.seq);
}

/// The pool, at the first job: real mode wakes the loop with a completion; the simulation
/// delivers at `await-work` only (its runs are the same every time).
fn jobs_start() {
    let wake: Option<Arc<dyn Fn() + Send + Sync>> = match (mode(), ts().queue.clone()) {
        (Mode::Real, Some(q)) => Some(Arc::new(move || q.push(Completion::new(completion::Waiter { task: crate::jobs::JOB_TASK, seq: 0 }, 200, 0, Vec::new(), Vec::new())))),
        _ => None,
    };
    crate::jobs::init(crate::jobs::Config { run: crate::jobs::roc_run, wake, clock: job_clock, notify: job_notify });
}

/// `await-work` (the spec step; the simulation): deliver the job answers and run the tasks they
/// wake, until no job is in flight (at most 30 s of real time for each answer).
pub fn await_work() -> Result<(), String> {
    if mode() == Mode::Record {
        return Err("await-work needs `sim` or `real` first".into());
    }
    for _ in 0..10_000 {
        match crate::jobs::wait_reply(30_000) {
            // Mail that came in while the loop settled runs its arrival turn now.
            0 => {
                if mode() == Mode::Real {
                    crate::game::pump();
                    real_settle();
                }
                return Ok(());
            }
            1 => {}
            _ => return Err("a worker job is still in flight after 30 s".into()),
        }
        crate::jobs::deliver();
        if mode() == Mode::Real { real_settle() } else { settle() }
    }
    Err("more than 10000 worker answers in one await-work".into())
}

/// The GPU kinds (`gpu_compute.rs`) in the real task layer; the simulation has no
/// GPU.
fn gpu_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let (text, body) = (a.text(), a.body());
    a.release();
    if mode() != Mode::Real {
        return answer(3, 0, b"the GPU kinds need the real task layer (a spec with no seed)", b"");
    }
    let r = crate::gpu_compute::call(kind, num, &text, &body, &mut GpuIo(i));
    answer(r.status, r.num, &r.text, &r.body)
}

struct GpuIo(*mut Info);

impl crate::gpu_compute::TaskIo for GpuIo {
    fn sleep(&mut self, ms: u64) -> bool {
        inf(self.0).busy_turns = 0;
        sched::sleep_for(ms * MS)
    }
    fn wait(&mut self, start: &mut dyn FnMut(completion::Waiter, completion::Queue)) -> Option<Completion> {
        let Some(q) = ts().queue.clone() else { return None };
        inf(self.0).busy_turns = 0;
        io_wait(self.0, |w| {
            start(w, q);
            hostio::Cancel::new()
        })
    }
    fn own(&mut self, id: u64) {
        sched::add_conn(TAG_GPU | id);
    }
    fn scope(&mut self) -> (u64, u64) {
        (inf(self.0).id, sched::scope_id())
    }
    fn canceled(&self) -> bool {
        inf(self.0).canceled
    }
}

/// A wait of a task that already gave "canceled" at least once: not traced.
fn repeat_canceled(i: *mut Info) -> bool {
    let Some(t) = sched::get(inf(i).id) else { return false };
    inf(i).canceled && unsafe { (*t).canceled_waits } > 0
}

/// R10: a task that keeps yielding into the next turn right after a write, with no other
/// wait (a `when!` whose own write keeps its condition true) is named once.
fn busy_check(i: *mut Info, turn0: u64) {
    if ts().turn_no == turn0 {
        return;
    }
    let ii = inf(i);
    if !ii.wrote {
        ii.busy_turns = 0;
        return;
    }
    ii.wrote = false;
    ii.busy_turns += 1;
    if ii.busy_turns == BUSY_TURNS && !ii.busy_named {
        ii.busy_named = true;
        note(format!(
            "t{} busy: {BUSY_TURNS} turns of a write then yield! and no other wait (a when! whose write keeps its own condition true?)",
            ii.serial
        ));
        eprintln!("[host] busy task [{}]: a when! whose write keeps its own condition true runs one turn per frame", ii.path);
    }
}

/// Kind 15 (R17): remember the code, cancel every task (the caller too).
fn request_exit(code: u8) {
    if ts().exit_code.is_none() {
        ts().exit_code = Some(code);
    }
    note(format!("exit {code}: cancel {} task(s)", ts().live.len()));
    for i in ts().live.clone() {
        cancel_task(i, "exit");
    }
}

fn log_request(line: &str) {
    let s = ts();
    s.counts.requests += 1;
    s.request_log.push(line.to_string());
}

/// The route for a request's first line "METHOD URL", if any: (status, body, delay).
fn route_for(line: &str) -> Option<(u16, String, u64)> {
    ts().routes.iter().find(|r| line.len() == r.method.len() + 1 + r.url.len() && line.starts_with(&r.method) && line.as_bytes()[r.method.len()] == b' ' && line.ends_with(&r.url)).map(|r| (r.status, r.body.clone(), r.delay_ms))
}

/// Kind 1: the script's `route` for "METHOD URL", after its delay (or the timeout first,
/// status 1). No route: a network error after 0 ms in the simulation; in real mode the
/// request goes out (`hostio::http`).
fn request(i: *mut Info, timeout_ms: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    let text = a.text();
    let body = a.body();
    let line = text.split('\n').next().unwrap_or("").to_string();
    a.release(); // copies: the wait may never end (R15)
    let route = route_for(&line);
    if mode() == Mode::Real {
        if inf(i).canceled {
            sched::begin_wait();
            return wait_status(false);
        }
        log_request(&line);
        if route.is_none() {
            note(format!("t{serial} request {line}"));
            return match io_wait(i, |w| hostio::http::submit(w, &text, body, timeout_ms)) {
                None => {
                    note(format!("t{serial} response canceled"));
                    wait_status(false)
                }
                Some(c) => {
                    note(format!("t{serial} response {}", c.status));
                    answer(c.status, c.num, &c.text, &c.body)
                }
            };
        }
        note(format!("t{serial} request {line} (routed)"));
    } else {
        note(format!("t{serial} request {line}"));
        log_request(&line);
    }
    let delay = route.as_ref().map(|r| r.2).unwrap_or(0);
    if timeout_ms != 0 && timeout_ms < delay {
        let ok = sched::sleep_for(timeout_ms * MS);
        note(format!("t{serial} response {}", if ok { "timeout" } else { "canceled" }));
        return if ok { answer(1, 0, b"", b"") } else { wait_status(false) };
    }
    if !sched::sleep_for(delay * MS) {
        note(format!("t{serial} response canceled"));
        return wait_status(false);
    }
    let Some((status, body, _)) = route else {
        note(format!("t{serial} response network error (no route)"));
        return answer(0, 0, b"no route", b"");
    };
    note(format!("t{serial} response {status}"));
    answer(status, 0, b"", body.as_bytes())
}

// ---------------------------------------------------------------- WebSockets (simulation)
//
// `Host.ws!` (kinds 20 to 28, DESIGN.md 5.3). A connection belongs to the innermost scope
// of the task that opened it (`sched::add_conn`); the scope's end releases it
// (`release_conn`: Close 1001), after its children ended and before its defers, also when
// the task is canceled or abandoned. Connections go to a scripted peer (`ws URL ...`
// lines): connect answers by the URL's rules (accept, refuse, fail; after MS), messages
// and closes come from the peer when a script line says so, what the app sends is
// recorded for `expect sent`. The peer echoes a Close at once. The real ones are
// `ws_call_real` (`hostio::ws`).

fn ws_command(w: &[String]) -> bool {
    if w[0] == "expect" && w.len() == 3 && w[1] == "conns" {
        let Ok(n) = w[2].parse::<usize>() else { return bad_usage("expect conns N") };
        let got = ts().conns_held;
        if n != got {
            fail(format!("connections: expected {n}, got {got}"));
        }
        return true;
    }
    if w[0] == "expect" && w.len() >= 4 && w[1] == "sent" {
        if need_sim() {
            expect_sent(&w[2], &w[3..]);
        }
        return true;
    }
    if w[0] != "ws" {
        return false;
    }
    if w.len() < 3 {
        return bad_usage("ws URL accept|refuse|fail|send|close|drop ...");
    }
    if mode() == Mode::Real {
        fail("`ws` lines are for the simulation host".into());
        return true;
    }
    let (url, what) = (w[1].as_str(), w[2].as_str());
    if matches!(what, "accept" | "refuse" | "fail") {
        let accept = what == "accept";
        let nwhy = if accept { 0 } else { 1 };
        if w.len() != 3 + nwhy && w.len() != 4 + nwhy {
            return bad_usage("ws URL accept [MS] | ws URL refuse|fail \"why\" [MS]");
        }
        let delay = if w.len() == 4 + nwhy {
            match w[3 + nwhy].parse::<u64>() {
                Ok(d) => d,
                Err(_) => return bad_usage("ws URL ... MS"),
            }
        } else {
            0
        };
        // A rule that stayed after its use gives way to the new ones.
        ts().ws_rules.retain(|r| !(r.used && r.url == url));
        ts().ws_rules.push(WsRule {
            url: url.to_string(),
            what: if accept {
                WsWhat::Accept
            } else if what == "refuse" {
                WsWhat::Refuse
            } else {
                WsWhat::Fail
            },
            why: if accept { String::new() } else { w[3].clone() },
            delay_ms: delay,
            used: false,
        });
        return true;
    }
    if !need_sim() {
        return true;
    }
    let Some(k) = sim_peer(url) else {
        fail(format!("no open connection to {url}"));
        return true;
    };
    let cid = ts().sim_conns[k].id;
    match what {
        "send" => {
            if w.len() != 4 {
                return bad_usage("ws URL send \"text\"");
            }
            note(format!("ws c{cid} peer send \"{}\"", w[3]));
            ts().sim_conns[k].inbox.push_back((true, w[3].as_bytes().to_vec()));
            wake_sim(k);
        }
        "close" => {
            if w.len() != 5 {
                return bad_usage("ws URL close CODE \"reason\"");
            }
            let Ok(code) = w[3].parse::<u16>() else { return bad_usage("ws URL close CODE \"reason\"") };
            note(format!("ws c{cid} peer close {code}"));
            set_sim_closure(k, code, &w[4], true, By::Peer);
        }
        "drop" => {
            if w.len() != 3 {
                return bad_usage("ws URL drop");
            }
            note(format!("ws c{cid} peer drop"));
            set_sim_closure(k, 1006, "", false, By::Transport);
        }
        _ => return bad_usage("ws URL accept|refuse|fail|send|close|drop ..."),
    }
    true
}

fn sim_conn(id: u64) -> Option<usize> {
    ts().sim_conns.iter().position(|c| c.id == id && !c.released)
}

/// The newest connection to `url` that the peer can still talk on.
fn sim_peer(url: &str) -> Option<usize> {
    ts().sim_conns.iter().rposition(|c| !c.released && c.closure.is_none() && c.url == url)
}

fn record_sent(url: &str, close: Option<u16>, data: &[u8]) {
    ts().sim_sent.push(Sent { url: url.to_string(), close, data: data.to_vec() });
}

fn set_sim_closure(k: usize, code: u16, reason: &str, clean: bool, by: By) {
    ts().sim_conns[k].closure = Some(SimClosure { code, reason: reason.to_string(), clean, by });
    wake_sim(k);
}

fn wake_sim(k: usize) {
    if let Some((id, seq)) = ts().sim_conns[k].waiter.take() {
        sched::wake_if(id, seq);
    }
}

fn expect_sent(url: &str, w: &[String]) {
    let found = ts().sim_sent.iter().position(|x| x.url == url);
    if w.len() == 1 && w[0] == "none" {
        if let Some(n) = found {
            let x = &ts().sim_sent[n];
            match x.close {
                Some(code) => fail(format!("sent to {url}: expected nothing, got close {code}")),
                None => fail(format!("sent to {url}: expected nothing, got \"{}\"", String::from_utf8_lossy(&x.data))),
            }
        }
        return;
    }
    let Some(n) = found else {
        fail(format!("sent to {url}: expected {}, got nothing", w[w.len() - 1]));
        return;
    };
    let x = ts().sim_sent.remove(n);
    if w.len() == 2 && w[0] == "close" {
        let Ok(code) = w[1].parse::<u16>() else {
            fail("usage: expect sent URL close CODE".into());
            return;
        };
        if x.close != Some(code) {
            match x.close {
                Some(got) => fail(format!("sent to {url}: expected close {code}, got close {got}")),
                None => fail(format!("sent to {url}: expected close {code}, got \"{}\"", String::from_utf8_lossy(&x.data))),
            }
        }
        return;
    }
    if w.len() != 1 {
        fail("usage: expect sent URL \"text\" | close CODE | none".into());
        return;
    }
    if let Some(got) = x.close {
        fail(format!("sent to {url}: expected \"{}\", got close {got}", w[0]));
        return;
    }
    if x.data != w[0].as_bytes() {
        fail(format!("sent to {url}: expected \"{}\", got \"{}\"", w[0], String::from_utf8_lossy(&x.data)));
    }
}

/// A scope ended (`sched` `release_conn`): Close 1001 (R6, 5.1).
fn release_conn(t: *mut Task, id: u64) {
    let label = unsafe { (*t).label };
    if id & TAG_MEDIA != 0 {
        let scope = id & !TAG_MASK;
        ts().media_scopes.remove(&scope);
        if let Some(m) = crate::media::loaded() {
            m.end_scope(scope);
        }
        return;
    }
    if id & TAG_GPU != 0 {
        let n = id & !TAG_MASK;
        if n & crate::gpu_compute::SENT != 0 {
            note(format!("t{label} gpu sent lists dropped (scope end)"));
            crate::game::end_scope(n & !crate::gpu_compute::SENT);
        } else {
            note(format!("t{label} gpu g{n} released (scope end)"));
            crate::gpu_compute::release(n);
        }
        return;
    }
    if mode() == Mode::Real {
        if id & TAG_WATCH != 0 {
            note(format!("t{label} watch w{} released (scope end)", id & !TAG_MASK));
            hostio::watch::remove(id & !TAG_MASK);
        } else if id & TAG_PROC != 0 {
            note(format!("t{label} process p{} released (scope end)", id & !TAG_MASK));
            release_proc_joined(t, id & !TAG_MASK);
        } else if id & TAG_XFER != 0 {
            note(format!("t{label} transfer x{} released (scope end)", id & !TAG_MASK));
            hostio::stream::remove(id & !TAG_MASK);
        } else if id & TAG_LOCK != 0 {
            release_lock(label, id);
        } else {
            let s = ts();
            s.conns_held = s.conns_held.saturating_sub(1);
            if hostio::ws::release(id) {
                note(format!("t{label} ws c{id} close 1001 (scope end)"));
            } else {
                note(format!("t{label} ws c{id} released (scope end)"));
            }
        }
        return;
    }
    if id & TAG_MASK != 0 {
        release_res(label, id);
        return;
    }
    let s = ts();
    s.conns_held = s.conns_held.saturating_sub(1);
    if let Some(k) = sim_conn(id) {
        if ts().sim_conns[k].closure.is_none() {
            note(format!("t{label} ws c{id} close 1001 (scope end)"));
            let url = ts().sim_conns[k].url.clone();
            record_sent(&url, Some(1001), b"");
            set_sim_closure(k, 1001, "", true, By::Us);
        } else {
            note(format!("t{label} ws c{id} released (scope end)"));
        }
        ts().sim_conns[k].released = true;
    }
}

fn closed_answer(code: u16, reason: &str, clean: bool, by: By) -> Answer {
    answer(3, code as u64, reason.as_bytes(), &[clean as u8, by.code()])
}

fn stale_closed() -> Answer {
    closed_answer(1001, "", true, By::Us)
}

fn message_answer(text: bool, data: &[u8]) -> Answer {
    if text { answer(200, 1, data, b"") } else { answer(200, 2, b"", data) }
}

/// The close codes an endpoint may send (RFC 6455 7.4).
fn sendable_code(code: u16) -> bool {
    code == 1000 || (1001..=1003).contains(&code) || (1007..=1014).contains(&code) || (3000..=4999).contains(&code)
}

/// `Host.ws!` (5.3). Borrows `a` (its body is the bytes); a kind that waits releases it first.
pub fn ws_call(kind: u32, conn: u64, num: u64, a: &mut Args) -> Answer {
    if mode() == Mode::Record {
        guard::fatal("Host.ws! with no scheduler running (a script needs `sim` or `real`)");
    }
    // Its kinds and answers are those of the web, so a tape has them for each host.
    #[cfg(feature = "spec")]
    if crate::tape::present() {
        return taped_call(kind, conn, a);
    }
    if mode() == Mode::Real {
        return ws_call_real(kind, conn, num, a);
    }
    let i = current_info();
    if !sched::on_task() && matches!(kind, 20 | 23 | 24) {
        guard::fatal(if kind == 20 { "WebSocket.connect! waits: call it in a task" } else { "WebSocket.receive! waits: call it in a task" });
    }
    let who = i.map(|x| inf(x).serial).unwrap_or(0);
    match kind {
        20 => {
            let t = i.unwrap();
            inf(t).busy_turns = 0;
            ws_connect_sim(t, num, a)
        }
        23 | 24 => {
            a.release();
            let t = i.unwrap();
            inf(t).busy_turns = 0;
            ws_receive_sim(t, conn, if kind == 24 { Some(num) } else { None })
        }
        21 | 22 => {
            let Some(k) = sim_conn(conn) else { return stale_closed() };
            if let Some(cl) = &ts().sim_conns[k].closure {
                return closed_answer(cl.code, &cl.reason, cl.clean, cl.by);
            }
            let body = a.body();
            if body.len() as u64 > ts().sim_conns[k].max {
                return answer(6, body.len() as u64, b"", b"");
            }
            if kind == 21 {
                note(format!("t{who} ws c{conn} send \"{}\"", String::from_utf8_lossy(&body)));
            } else {
                note(format!("t{who} ws c{conn} send binary {} bytes", body.len()));
            }
            let url = ts().sim_conns[k].url.clone();
            record_sent(&url, None, &body);
            answer(200, 0, b"", b"")
        }
        25 => {
            let code = u16::try_from(num).unwrap_or(0);
            let Some(k) = sim_conn(conn) else { return stale_closed() };
            let body = a.body();
            if !sendable_code(code) {
                return answer(8, 0, b"this close code may not be sent", b"");
            }
            if body.len() > 123 {
                return answer(8, 0, b"the reason is over 123 bytes", b"");
            }
            let Ok(reason) = std::str::from_utf8(&body) else { return answer(8, 0, b"the reason is not UTF-8", b"") };
            if let Some(cl) = &ts().sim_conns[k].closure {
                return closed_answer(cl.code, &cl.reason, cl.clean, cl.by);
            }
            note(format!("t{who} ws c{conn} close {code}"));
            let url = ts().sim_conns[k].url.clone();
            record_sent(&url, Some(code), &body);
            // The peer echoes at once.
            set_sim_closure(k, code, reason, true, By::Us);
            answer(200, 0, b"", b"")
        }
        26 | 27 => {
            let Some(k) = sim_conn(conn) else { return stale_closed() };
            let n = a.body().len();
            if n > 125 {
                return answer(9, n as u64, b"", b"");
            }
            if let Some(cl) = &ts().sim_conns[k].closure {
                return closed_answer(cl.code, &cl.reason, cl.clean, cl.by);
            }
            answer(200, 0, b"", b"")
        }
        28 => {
            let Some(k) = sim_conn(conn) else { return stale_closed() };
            let c = &ts().sim_conns[k];
            if let Some(cl) = &c.closure {
                if c.inbox.is_empty() {
                    return closed_answer(cl.code, &cl.reason, cl.clean, cl.by);
                }
            }
            answer(200, 0, b"", b"")
        }
        _ => answer(3, 0, b"unknown WebSocket operation", b""),
    }
}

fn res_answer(r: hostio::ws::Res) -> Answer {
    match r {
        Ok(n) => answer(200, n, b"", b""),
        Err((st, num, text, body)) => answer(st, num, &text, &body),
    }
}

/// `Host.ws!` on the real host (`hostio::ws`).
fn ws_call_real(kind: u32, conn: u64, num: u64, a: &mut Args) -> Answer {
    let i = current_info();
    if !sched::on_task() && matches!(kind, 20 | 23 | 24) {
        a.release();
        guard::fatal(if kind == 20 { "WebSocket.connect! waits: call it in a task" } else { "WebSocket.receive! waits: call it in a task" });
    }
    let who = i.map(|x| inf(x).serial).unwrap_or(0);
    match kind {
        20 => {
            let t = i.unwrap();
            inf(t).busy_turns = 0;
            let body = a.body();
            a.release();
            if inf(t).canceled {
                sched::begin_wait();
                return wait_status(false);
            }
            // "url\nprotocols,csv\nname\tvalue\n...".
            let text = String::from_utf8_lossy(&body).into_owned();
            let mut lines = text.split('\n');
            let url = lines.next().unwrap_or("").to_string();
            let protocols = lines.next().unwrap_or("").to_string();
            let mut headers = Vec::new();
            for l in lines {
                if l.is_empty() {
                    continue;
                }
                match l.split_once('\t') {
                    Some((n, v)) => headers.push((n.to_string(), v.to_string())),
                    None => return answer(0, 0, b"BadHeader", b""),
                }
            }
            note(format!("t{who} ws connect {url}"));
            let mut id = 0;
            let r = io_wait(t, |w| {
                let (n, c) = hostio::ws::connect(w, &url, &protocols, headers, num);
                id = n;
                c
            });
            match r {
                None => {
                    hostio::ws::release(id);
                    note(format!("t{who} ws connect: canceled"));
                    wait_status(false)
                }
                Some(c) if c.status == 200 => {
                    sched::add_conn(c.num);
                    ts().conns_held += 1;
                    note(format!("t{who} ws c{} open", c.num));
                    answer(200, c.num, &c.text, b"")
                }
                Some(c) => {
                    note(format!("t{who} ws connect: status {} {}", c.status, String::from_utf8_lossy(&c.text)));
                    answer(c.status, c.num, &c.text, &c.body)
                }
            }
        }
        23 | 24 => {
            a.release();
            let t = i.unwrap();
            inf(t).busy_turns = 0;
            let deadline = (kind == 24).then(|| sched::now().saturating_add(num.saturating_mul(MS)));
            loop {
                match hostio::ws::try_receive(conn) {
                    hostio::ws::Recv::Message(text, data) => return message_answer(text, &data),
                    hostio::ws::Recv::Closed(cl) => {
                        let e = hostio::ws::closed_err(&cl);
                        return answer(e.0, e.1, &e.2, &e.3);
                    }
                    hostio::ws::Recv::Gone => return stale_closed(),
                    hostio::ws::Recv::Empty => {}
                }
                match ready_wait(t, deadline, |w| hostio::ws::arm(conn, w), |w| hostio::ws::disarm(conn, w)) {
                    Ready::Ready => {}
                    Ready::Timeout => return answer(7, 0, b"", b""),
                    Ready::Canceled => {
                        note(format!("t{who} ws c{conn} receive: canceled"));
                        return wait_status(false);
                    }
                }
            }
        }
        21 | 22 => res_answer(hostio::ws::send(conn, kind == 21, a.body())),
        25 => res_answer(hostio::ws::close(conn, u16::try_from(num).unwrap_or(0), &a.body())),
        26 | 27 => res_answer(hostio::ws::ping(conn, kind == 27, a.body())),
        28 => res_answer(hostio::ws::buffered(conn)),
        _ => answer(3, 0, b"unknown WebSocket operation", b""),
    }
}

fn ws_connect_sim(i: *mut Info, max: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    if inf(i).canceled {
        a.release();
        sched::begin_wait();
        return wait_status(false);
    }
    // Kind 20's bytes: "url\nprotocols,csv\nname\tvalue\n...".
    let body = a.body();
    let text = String::from_utf8_lossy(&body).into_owned();
    let mut lines = text.split('\n');
    let url = lines.next().unwrap_or("").to_string();
    lines.next();
    for l in lines {
        if !l.is_empty() && !l.contains('\t') {
            a.release();
            return answer(0, 0, b"BadHeader", b"");
        }
    }
    note(format!("t{serial} ws connect {url}"));
    // The URL's next rule (the last one stays).
    let s = ts();
    let idxs: Vec<usize> = s.ws_rules.iter().enumerate().filter(|(_, r)| r.url == url).map(|(k, _)| k).collect();
    let rule = if let Some(&first) = idxs.first() {
        s.ws_rules[first].used = true;
        let r = &s.ws_rules[first];
        let copy = (r.what, r.why.clone(), r.delay_ms);
        if idxs.len() > 1 {
            s.ws_rules.remove(first);
        }
        Some(copy)
    } else {
        None
    };
    a.release(); // the wait may never end (R15)
    let Some((what, why, delay)) = rule else {
        note(format!("t{serial} ws connect: network error (no ws line)"));
        return answer(0, 0, b"no ws line for this URL", b"");
    };
    if !sched::sleep_for(delay * MS) {
        note(format!("t{serial} ws connect: canceled"));
        return wait_status(false);
    }
    match what {
        WsWhat::Refuse | WsWhat::Fail => {
            note(format!("t{serial} ws connect: {} \"{why}\"", if what == WsWhat::Refuse { "refused" } else { "network error" }));
            return answer(if what == WsWhat::Refuse { 5 } else { 0 }, 0, why.as_bytes(), b"");
        }
        WsWhat::Accept => {}
    }
    let s = ts();
    let id = s.sim_next;
    s.sim_next += 1;
    s.sim_conns.push(SimConn {
        id,
        url,
        max: if max == 0 { 16 << 20 } else { max },
        inbox: Default::default(),
        closure: None,
        released: false,
        waiter: None,
    });
    sched::add_conn(id);
    ts().conns_held += 1;
    note(format!("t{serial} ws c{id} open"));
    answer(200, id, b"", b"")
}

fn ws_receive_sim(i: *mut Info, id: u64, within: Option<u64>) -> Answer {
    let serial = inf(i).serial;
    let deadline = within.map(|n| ts().vnow.saturating_add(n * MS)).unwrap_or(0);
    loop {
        let Some(seq) = sched::begin_wait() else { return wait_status(false) };
        let Some(k) = sim_conn(id) else { return stale_closed() };
        if let Some((text, data)) = ts().sim_conns[k].inbox.pop_front() {
            if text {
                note(format!("t{serial} ws c{id} receive \"{}\"", String::from_utf8_lossy(&data)));
            } else {
                note(format!("t{serial} ws c{id} receive binary {} bytes", data.len()));
            }
            return message_answer(text, &data);
        }
        if let Some(cl) = &ts().sim_conns[k].closure {
            note(format!("t{serial} ws c{id} receive: closed {} by {}", cl.code, cl.by.name()));
            return closed_answer(cl.code, &cl.reason, cl.clean, cl.by);
        }
        if within.is_some() {
            let now = ts().vnow;
            if now >= deadline {
                note(format!("t{serial} ws c{id} receive: timed out"));
                return answer(7, 0, b"", b"");
            }
            sched::timer_in(deadline - now, seq);
        }
        let tid = inf(i).id;
        ts().sim_conns[k].waiter = Some((tid, seq));
        note(format!("t{serial} ws c{id} receive: wait"));
        let ok = sched::end_wait();
        if let Some(k2) = sim_conn(id) {
            if ts().sim_conns[k2].waiter.is_some_and(|w| w.0 == tid) {
                ts().sim_conns[k2].waiter = None;
            }
        }
        if !ok {
            note(format!("t{serial} ws c{id} receive: canceled"));
            return wait_status(false);
        }
    }
}

// ---------------------------------------------------------------- files, processes, desktop (simulation)
//
// `Io.call!` kinds 30 to 41, 45, 46 and 50 to 56 (DESIGN.md 5.3, "Batch 3C") in the
// simulation: a virtual file system and scripted children (script lines in the module
// comment). Statuses: 200 done, 2 canceled, 4 not found, 6 failed, 7 empty or dismissed,
// 8 too large. A watch or a spawned child belongs to the innermost scope of the task that
// made it (released at the scope's end like a WebSocket). The real ones are
// `real_res_call` (`hostio`).

fn release_res(label: u32, id: u64) {
    if id & TAG_LOCK != 0 {
        release_lock(label, id);
    } else if id & TAG_WATCH != 0 {
        note(format!("t{label} watch w{} released (scope end)", id & !TAG_MASK));
        if let Some(n) = ts().sim_watches.iter().position(|w| w.id == id) {
            let w = ts().sim_watches.swap_remove(n);
            if let Some((tid, seq)) = w.waiter {
                sched::wake_if(tid, seq);
            }
        }
    } else {
        note(format!("t{label} process p{} released (scope end)", id & !TAG_MASK));
        if let Some(n) = ts().sim_spawns.iter().position(|s| s.id == id) {
            let s = ts().sim_spawns.swap_remove(n);
            for (tid, seq) in s.waiters {
                sched::wake_if(tid, seq);
            }
        }
    }
}

/// A scope ended: end the hold `id` (`TAG_LOCK`), if kind 79 has not ended it already.
fn release_lock(label: u32, id: u64) {
    if locks::release(id & !TAG_MASK) {
        note(format!("t{label} lock l{} released (scope end)", id & !TAG_MASK));
    }
}

/// Kind 78 (`io.exclusive!` takes a lock): poll for it until it is free, on the scheduler's
/// clock, so a canceled task stops waiting at once. 200 and the hold's number (the hold goes
/// to the task's scope); 6 when this task holds the name already or the lock file cannot be
/// opened; 2 when canceled.
fn lock_take(i: *mut Info, a: &mut Args) -> Answer {
    let name = a.text();
    a.release();
    let serial = inf(i).serial;
    if inf(i).canceled {
        sched::begin_wait();
        return wait_status(false);
    }
    let dir = if mode() == Mode::Real {
        let d = hostio::files::data_dir();
        if d.0 != crate::hostio::status::OK {
            return answer(6, 0, &d.2, b"");
        }
        Some(format!("{}/boink-locks", String::from_utf8_lossy(&d.2)))
    } else {
        None
    };
    loop {
        match locks::try_take(dir.as_deref(), serial as u64, &name) {
            locks::Take::Held(n) => {
                sched::add_conn(TAG_LOCK | n);
                note(format!("t{serial} lock l{n} {name}"));
                return answer(200, TAG_LOCK | n, b"", b"");
            }
            locks::Take::Nested => return answer(6, 0, b"exclusive: already held by this task", b""),
            locks::Take::Failed(why) => return answer(6, 0, why.as_bytes(), b""),
            locks::Take::Busy => {
                inf(i).busy_turns = 0;
                if !sched::sleep_for(locks::POLL_MS * MS) {
                    note(format!("t{serial} lock {name}: canceled"));
                    return wait_status(false);
                }
            }
        }
    }
}

/// The value of an environment variable: `env` lines first, then the process's (real mode).
fn env_value(name: &str) -> Option<String> {
    if let Some((_, v)) = ts().env_vars.iter().find(|(n, _)| n == name) {
        return Some(v.clone());
    }
    if mode() == Mode::Sim {
        return None;
    }
    std::env::var(name).ok()
}

fn file_answer(r: (u16, u64, Vec<u8>, Vec<u8>)) -> Answer {
    answer(r.0, r.1, &r.2, &r.3)
}

fn done_answer(r: Option<Completion>) -> Answer {
    match r {
        None => wait_status(false),
        Some(c) => answer(c.status, c.num, &c.text, &c.body),
    }
}

/// Core `Http.open!` and its `Transfer` (F10, kinds 105 to 109, `hostio::stream`), on the real
/// host only (the specs' stubs of transfers are the runner's, packages/spec/Native.roc). A
/// transfer belongs to the innermost scope of the task that opened it (`sched::add_conn`); the
/// scope's end aborts it (`release_conn`).
fn xfer_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    if mode() != Mode::Real {
        a.release();
        note(format!("t{serial} kind {kind}: HTTP transfers run on the real host only"));
        return answer(0, 0, b"HTTP transfers: not in the simulation", b"");
    }
    let id = num & !TAG_MASK;
    match kind {
        105 => {
            let text = a.text();
            let body = a.body();
            a.release();
            if inf(i).canceled {
                sched::begin_wait();
                return wait_status(false);
            }
            let line = text.split('\n').next().unwrap_or("").to_string();
            log_request(&line);
            match hostio::stream::open(&text, body, num) {
                Ok(n) => {
                    sched::add_conn(TAG_XFER | n);
                    note(format!("t{serial} transfer x{n} {line}"));
                    answer(200, TAG_XFER | n, b"", b"")
                }
                Err((st, why)) => answer(st, 0, &why, b""),
            }
        }
        106 => {
            inf(i).busy_turns = 0;
            loop {
                match hostio::stream::next(id) {
                    Err(()) => return answer(0, 0, b"no such transfer", b""),
                    Ok(Some(e)) => return answer(e.0, e.1, &e.2, &e.3),
                    Ok(None) => {}
                }
                if ready_wait(i, None, |w| hostio::stream::arm(id, w), |w| hostio::stream::disarm(id, w)) == Ready::Canceled {
                    return wait_status(false);
                }
            }
        }
        107 | 108 => {
            let body = a.body();
            a.release();
            match hostio::stream::write(id, if kind == 107 { Some(body) } else { None }) {
                Ok(()) => answer(200, 0, b"", b""),
                Err(why) => answer(0, 0, why.as_bytes(), b""),
            }
        }
        _ => {
            note(format!("t{serial} transfer x{id} canceled"));
            hostio::stream::cancel(id);
            answer(200, 0, b"", b"")
        }
    }
}

/// Core `Notify` (kinds 180 post, 181 cancel: only a waiting post can go, 182 permission: a
/// desktop notification needs none).
fn notify_call(i: *mut Info, kind: u32, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    let text = a.text();
    a.release();
    if inf(i).canceled {
        sched::begin_wait();
        return wait_status(false);
    }
    if kind == 181 {
        ts().notifications.remove(&text);
        return answer(200, 0, b"", b"");
    }
    let real = mode() == Mode::Real;
    // The simulation shows nothing, so it has notifications on every system.
    if cfg!(windows) && real {
        return answer(3, 0, b"desktop notifications are not supported on Windows", b"");
    }
    if kind == 182 {
        return answer(200, 0, b"", b"");
    }
    let Some(post) = hostio::notify::parse(&text) else {
        return answer(6, 0, b"a notification post is malformed", b"");
    };
    if post.has_actions {
        return answer(3, 0, b"actions", b"");
    }
    let now_ms = if real { wall_ms() } else { vms() } as i64;
    if post.at_ms > now_ms {
        let wait_ns = ((post.at_ms - now_ms) as u64).saturating_mul(MS);
        ts().notifications.put(&post, (sched::st().clock)().saturating_add(wait_ns));
        return answer(200, 0, b"", b"");
    }
    ts().notifications.remove(post.id);
    let shown = format!("{}\0{}", post.title, post.body);
    if !real {
        note(format!("t{serial} notify {shown}"));
        return answer(200, 0, b"", b"");
    }
    match io_wait(i, |w| hostio::desktop::launch(w, true, &shown)) {
        Some(c) if c.status == 200 && c.num != 0 => answer(6, 0, b"the notification program failed", b""),
        done => done_answer(done),
    }
}

/// Show the waiting `Notify` posts due at clock time `now`, in time order.
fn fire_notifications(now: u64) {
    loop {
        let Some(w) = ts().notifications.take_due(now) else { return };
        if mode() == Mode::Real {
            hostio::desktop::notify_unwaited(&w.title, &w.body);
        } else {
            note(format!("notify {}\0{}", w.title, w.body));
        }
    }
}

/// Files, processes and the desktop on the real host (`hostio`).
fn real_res_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    let text = a.text();
    let body = a.body();
    a.release();
    let waits = matches!(kind, 30 | 31 | 32 | 35 | 37 | 38 | 45 | 46 | 50);
    if waits {
        inf(i).busy_turns = 0;
        if inf(i).canceled {
            sched::begin_wait();
            return wait_status(false);
        }
    }
    match kind {
        30 | 31 | 32 | 37 | 38 => {
            let op = match kind {
                30 => hostio::files::Op::Read,
                31 => hostio::files::Op::Write,
                32 => hostio::files::Op::List,
                37 => hostio::files::Op::Delete,
                _ => hostio::files::Op::MakeDir,
            };
            note(format!("t{serial} file {op:?} {text}"));
            done_answer(io_wait(i, |w| hostio::files::submit(w, op, text, body, num)))
        }
        33 => {
            if inf(i).canceled {
                return answer(2, 0, b"", b"");
            }
            match hostio::watch::open(&text) {
                Ok(n) => {
                    let id = TAG_WATCH | n;
                    sched::add_conn(id);
                    note(format!("t{serial} watch w{n} {text}"));
                    answer(200, id, b"", b"")
                }
                Err(e) => file_answer(e),
            }
        }
        34 => {
            let n = num & !TAG_MASK;
            inf(i).busy_turns = 0;
            loop {
                match hostio::watch::next(n) {
                    hostio::watch::Next::Change(k, name) => return answer(200, 0, format!("{}\t{name}", k as char).as_bytes(), b""),
                    hostio::watch::Next::Overflow => return answer(200, 0, b"o\t", b""),
                    hostio::watch::Next::Gone => return answer(3, 0, b"", b""),
                    hostio::watch::Next::Empty => {}
                }
                if ready_wait(i, None, |w| hostio::watch::arm(n, w), |w| hostio::watch::disarm(n, w)) == Ready::Canceled {
                    return wait_status(false);
                }
            }
        }
        35 => {
            note(format!("t{serial} chooser"));
            done_answer(io_wait(i, |w| hostio::desktop::choose(w, num, &text)))
        }
        36 => file_answer(hostio::files::data_dir()),
        40 => match hostio::desktop::clipboard_text() {
            Some(t) => answer(200, 0, t.as_bytes(), b""),
            None => answer(7, 0, b"", b""),
        },
        41 => {
            if !inf(i).canceled {
                hostio::desktop::set_clipboard_text(&text);
            }
            answer(200, 0, b"", b"")
        }
        45 | 46 => done_answer(io_wait(i, |w| hostio::desktop::launch(w, kind == 46, &text))),
        50 => match hostio::procs::command(&text) {
            Err(e) => file_answer(e),
            Ok((cwd, argv)) => {
                note(format!("t{serial} run {}", argv[0]));
                done_answer(io_wait_join(i, |w| hostio::procs::submit_run(w, cwd, argv, body, num)))
            }
        },
        51 => {
            if inf(i).canceled {
                return answer(2, 0, b"", b"");
            }
            match hostio::procs::command(&text).and_then(|(cwd, argv)| hostio::procs::spawn(&cwd, &argv)) {
                Ok(n) => {
                    let id = TAG_PROC | n;
                    sched::add_conn(id);
                    note(format!("t{serial} spawn p{n}"));
                    answer(200, id, b"", b"")
                }
                Err(e) => file_answer(e),
            }
        }
        52 | 55 => {
            let n = num & !TAG_MASK;
            inf(i).busy_turns = 0;
            loop {
                if kind == 52 {
                    match hostio::procs::read_line(n) {
                        hostio::procs::Line::Line(l) => return answer(200, 0, b"", &l),
                        hostio::procs::Line::Eof => return answer(0, 0, b"", b""),
                        hostio::procs::Line::Empty => {}
                    }
                } else {
                    match hostio::procs::exit_of(n) {
                        Err(()) => return answer(3, 0, b"", b""),
                        Ok(Some(code)) => return answer(200, code as u32 as u64, b"", b""),
                        Ok(None) => {}
                    }
                }
                if ready_wait(i, None, |w| hostio::procs::arm(n, kind == 52, w), |w| hostio::procs::disarm(n, w)) == Ready::Canceled {
                    return wait_status(false);
                }
            }
        }
        53 | 54 | 56 => {
            if inf(i).canceled {
                return answer(2, 0, b"", b"");
            }
            let n = num & !TAG_MASK;
            let ok = match kind {
                53 => hostio::procs::write(n, &body),
                54 => hostio::procs::close_stdin(n),
                _ => hostio::procs::kill(n),
            };
            answer(if ok { 200 } else { 3 }, 0, b"", b"")
        }
        _ => answer(3, 0, b"not on blitz", b""),
    }
}

fn res_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    match kind {
        30 | 31 | 32 | 37 | 38 => file_call(i, kind, num, a),
        33 => watch_open(i, a),
        34 => watch_next(i, num, a),
        35 => chooser(i, a),
        36 => answer(200, 0, b"/sim/data", b""),
        40 => match hostio::desktop::clipboard_text() {
            Some(c) => answer(200, 0, c.as_bytes(), b""),
            None => answer(7, 0, b"", b""),
        },
        41 => {
            if inf(i).canceled {
                return answer(200, 0, b"", b"");
            }
            note(format!("t{} clipboard set", inf(i).serial));
            hostio::desktop::set_clipboard_text(&a.text());
            answer(200, 0, b"", b"")
        }
        45 | 46 => {
            let text = a.text();
            note(format!("t{} {} {text}", inf(i).serial, if kind == 45 { "open" } else { "notify" }));
            a.release();
            match hostio::desktop::argv(kind == 46, &text) {
                Ok(_) => answer(200, 0, b"", b""),
                Err(why) => answer(6, 0, why.as_bytes(), b""),
            }
        }
        50 => run_call(i, num, a),
        51 => spawn_call(i, a),
        52 | 55 => proc_wait(i, kind, num, a),
        53 | 54 | 56 => proc_ctl(i, kind, num),
        _ => answer(3, 0, b"not on blitz", b""),
    }
}

fn sim_file(path: &str) -> Option<usize> {
    ts().sim_files.iter().position(|f| f.path == path)
}

/// A file changed (`c` created, `m` modified, `r` removed): wake the watches.
fn sim_changed(path: &str, kind: u8) {
    for k in 0..ts().sim_watches.len() {
        let w = &ts().sim_watches[k];
        let name: Option<String> = if w.dir {
            if path.len() > w.path.len() && path.starts_with(&w.path) && path.as_bytes()[w.path.len()] == b'/' && !path[w.path.len() + 1..].contains('/') {
                Some(path[w.path.len() + 1..].to_string())
            } else {
                None
            }
        } else if path == w.path {
            Some(match path.rfind('/') {
                Some(p) => path[p + 1..].to_string(),
                None => path.to_string(),
            })
        } else {
            None
        };
        let Some(nm) = name else { continue };
        let w = &mut ts().sim_watches[k];
        w.changes.push_back((kind, nm));
        if let Some((tid, seq)) = w.waiter.take() {
            sched::wake_if(tid, seq);
        }
    }
}

fn sim_set_file(path: &str, data: Option<&[u8]>) {
    match (sim_file(path), data) {
        (Some(n), Some(d)) => {
            ts().sim_files[n].data = d.to_vec();
            sim_changed(path, b'm');
        }
        (Some(n), None) => {
            ts().sim_files.remove(n);
            sim_changed(path, b'r');
        }
        (None, Some(d)) => {
            ts().sim_files.push(SimFile { path: path.to_string(), data: d.to_vec() });
            sim_changed(path, b'c');
        }
        (None, None) => {}
    }
}

/// Kinds 30, 31, 32, 37, 38: the virtual file system, answered after 0 virtual ms (a
/// cancellation point).
fn file_call(i: *mut Info, kind: u32, num: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    let what = match kind {
        30 => "read",
        31 => "write",
        32 => "list",
        37 => "delete",
        _ => "mkdir",
    };
    let path = a.text();
    let body = a.body();
    a.release();
    note(format!("t{serial} file {what} {path}"));
    if !sched::sleep_for(0) {
        note(format!("t{serial} file {what}: canceled"));
        return wait_status(false);
    }
    match kind {
        30 => {
            let Some(n) = sim_file(&path) else { return answer(4, 0, path.as_bytes(), b"") };
            let data = ts().sim_files[n].data.clone();
            if num != 0 && data.len() as u64 > num {
                return answer(8, num, b"", b"");
            }
            answer(200, data.len() as u64, b"", &data)
        }
        31 => {
            sim_set_file(&path, Some(&body));
            answer(200, body.len() as u64, b"", b"")
        }
        32 => {
            let mut names: Vec<String> = Vec::new();
            for f in &ts().sim_files {
                if f.path.len() > path.len() && f.path.starts_with(&path) && f.path.as_bytes()[path.len()] == b'/' {
                    let rest = &f.path[path.len() + 1..];
                    let top = rest.split('/').next().unwrap_or(rest).to_string();
                    if !names.contains(&top) {
                        names.push(top);
                    }
                }
            }
            if names.is_empty() {
                return answer(4, 0, path.as_bytes(), b"");
            }
            names.sort();
            let mut out = String::new();
            for nm in &names {
                let full = format!("{path}/{nm}");
                match sim_file(&full) {
                    Some(n) => {
                        let _ = writeln!(out, "f\t{}\t0\t{nm}", ts().sim_files[n].data.len());
                    }
                    None => {
                        let _ = writeln!(out, "d\t0\t0\t{nm}");
                    }
                }
            }
            answer(200, names.len() as u64, b"", out.as_bytes())
        }
        37 => {
            if sim_file(&path).is_none() {
                return answer(4, 0, path.as_bytes(), b"");
            }
            sim_set_file(&path, None);
            answer(200, 0, b"", b"")
        }
        _ => answer(200, 0, b"", b""),
    }
}

/// Kind 33: watch a path; the watch belongs to the innermost scope of the task.
fn watch_open(i: *mut Info, a: &mut Args) -> Answer {
    if inf(i).canceled {
        return answer(2, 0, b"", b"");
    }
    let s = ts();
    let id = TAG_WATCH | s.res_next;
    s.res_next += 1;
    let p = a.text();
    let is_dir = sim_file(&p).is_none();
    if is_dir && !ts().sim_files.iter().any(|f| f.path.len() > p.len() && f.path.starts_with(&p) && f.path.as_bytes()[p.len()] == b'/') {
        return answer(4, 0, p.as_bytes(), b"");
    }
    ts().sim_watches.push(SimWatch { id, path: p.clone(), dir: is_dir, changes: Default::default(), waiter: None });
    sched::add_conn(id);
    note(format!("t{} watch w{} {p}", inf(i).serial, id & !TAG_MASK));
    answer(200, id, b"", b"")
}

/// Kind 34: the next change of watch `id` (a receive-type wait).
fn watch_next(i: *mut Info, id: u64, a: &mut Args) -> Answer {
    a.release();
    let serial = inf(i).serial;
    loop {
        let Some(k) = ts().sim_watches.iter().position(|w| w.id == id) else { return answer(3, 0, b"", b"") };
        if let Some((kind, name)) = ts().sim_watches[k].changes.pop_front() {
            note(format!("t{serial} watch w{}: {} {name}", id & !TAG_MASK, kind as char));
            return answer(200, 0, format!("{}\t{name}", kind as char).as_bytes(), b"");
        }
        let Some(seq) = sched::begin_wait() else { return wait_status(false) };
        let tid = inf(i).id;
        ts().sim_watches[k].waiter = Some((tid, seq));
        note(format!("t{serial} watch w{}: wait", id & !TAG_MASK));
        if !sched::end_wait() {
            if let Some(k2) = ts().sim_watches.iter().position(|w| w.id == id) {
                ts().sim_watches[k2].waiter = None;
            }
            note(format!("t{serial} watch w{}: canceled", id & !TAG_MASK));
            return wait_status(false);
        }
    }
}

/// Kind 35: a file chooser (the script's next `chooser` line).
fn chooser(i: *mut Info, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    a.release();
    note(format!("t{serial} chooser"));
    if !sched::sleep_for(0) {
        return wait_status(false);
    }
    match ts().sim_choosers.pop_front() {
        None => answer(6, 0, b"no chooser answer in the script", b""),
        Some(Some(p)) => {
            note(format!("t{serial} chooser: {p}"));
            answer(200, 0, p.as_bytes(), b"")
        }
        Some(None) => {
            note(format!("t{serial} chooser: dismissed"));
            answer(7, 0, b"", b"")
        }
    }
}

/// Fields of a `\0`-separated argument text.
fn fields(text: &str) -> Vec<String> {
    text.split('\0').map(String::from).collect()
}

/// The next rule for PROGRAM (each run takes the next; the last one stays).
fn sim_proc_rule(program: &str) -> Option<(i32, String, u64)> {
    let s = ts();
    let mut last = None;
    for r in s.sim_procs.iter_mut() {
        if r.program == program {
            if !r.used {
                r.used = true;
                return Some((r.code, r.out.clone(), r.delay_ms));
            }
            last = Some((r.code, r.out.clone(), r.delay_ms));
        }
    }
    last
}

/// Kind 50: run a child to its end.
fn run_call(i: *mut Info, max: u64, a: &mut Args) -> Answer {
    let serial = inf(i).serial;
    let f = fields(&a.text());
    let prog = f.get(1).cloned().unwrap_or_default();
    a.release();
    note(format!("t{serial} run {prog}"));
    let Some((code, out, delay)) = sim_proc_rule(&prog) else {
        if !sched::sleep_for(0) {
            return wait_status(false);
        }
        return answer(4, 0, prog.as_bytes(), b"");
    };
    if !sched::sleep_for(delay * MS) {
        note(format!("t{serial} run {prog}: killed (canceled)"));
        return wait_status(false);
    }
    note(format!("t{serial} run {prog}: exit {code}"));
    if max != 0 && out.len() as u64 > max {
        return answer(8, max, b"", b"");
    }
    answer(200, (code as u32 as u64) | ((out.len() as u64) << 32), b"", out.as_bytes())
}

/// Kind 51: spawn a child owned by the innermost scope.
fn spawn_call(i: *mut Info, a: &mut Args) -> Answer {
    if inf(i).canceled {
        return answer(2, 0, b"", b"");
    }
    let s = ts();
    let id = TAG_PROC | s.res_next;
    s.res_next += 1;
    let f = fields(&a.text());
    if f.len() < 2 || f[1].is_empty() {
        return answer(4, 0, b"", b"");
    }
    let Some((code, out, delay)) = sim_proc_rule(&f[1]) else { return answer(4, 0, f[1].as_bytes(), b"") };
    let mut lines: std::collections::VecDeque<Vec<u8>> = out.split('\n').map(|l| l.as_bytes().to_vec()).collect();
    if lines.back().is_some_and(|l| l.is_empty()) {
        lines.pop_back();
    }
    let exit_at = ts().vnow + delay * MS;
    ts().sim_spawns.push(SimSpawn { id, lines, exit_at, code, waiters: Vec::new() });
    sched::add_conn(id);
    note(format!("t{} spawn {}: p{}", inf(i).serial, f[1], id & !TAG_MASK));
    answer(200, id, b"", b"")
}

fn sim_spawn_of(id: u64) -> Option<usize> {
    ts().sim_spawns.iter().position(|s| s.id == id)
}

/// Kinds 52 (read a line) and 55 (wait for the exit): receive-type waits.
fn proc_wait(i: *mut Info, kind: u32, id: u64, a: &mut Args) -> Answer {
    a.release();
    let serial = inf(i).serial;
    let gone = || answer(if kind == 52 { 0 } else { 3 }, 0, b"", b"");
    let Some(k) = sim_spawn_of(id) else { return gone() };
    if kind == 52 {
        if let Some(l) = ts().sim_spawns[k].lines.pop_front() {
            note(format!("t{serial} p{} line", id & !TAG_MASK));
            return answer(200, 0, b"", &l);
        }
    }
    // The lines are out: wait until the exit time.
    let left = ts().sim_spawns[k].exit_at.saturating_sub(ts().vnow);
    if !sched::sleep_for(left) {
        return wait_status(false);
    }
    let Some(k2) = sim_spawn_of(id) else { return gone() };
    if kind == 52 {
        return answer(0, 0, b"", b"");
    }
    let code = ts().sim_spawns[k2].code;
    note(format!("t{serial} p{} exit {code}", id & !TAG_MASK));
    answer(200, code as u32 as u64, b"", b"")
}

/// Kinds 53 (write stdin), 54 (close stdin), 56 (kill): never wait.
fn proc_ctl(i: *mut Info, kind: u32, id: u64) -> Answer {
    if inf(i).canceled {
        return answer(2, 0, b"", b"");
    }
    let Some(k) = sim_spawn_of(id) else { return answer(3, 0, b"", b"") };
    note(format!(
        "t{} p{} {}",
        inf(i).serial,
        id & !TAG_MASK,
        match kind {
            53 => "write",
            54 => "close stdin",
            _ => "kill",
        }
    ));
    if kind == 56 {
        let now = ts().vnow;
        let s = &mut ts().sim_spawns[k];
        s.exit_at = now;
        s.code = 128 + 15;
        s.lines.clear();
    }
    answer(200, 0, b"", b"")
}

/// Script lines of the files, processes and desktop simulation. False when `w` is not one.
fn res_command(w: &[String]) -> bool {
    let cmd = w[0].as_str();
    if cmd == "file" && w.len() == 3 {
        if mode() == Mode::Real {
            fail("file is for the simulation (before or after `sim`)".into());
            return true;
        }
        sim_set_file(&w[1], if w[2] == "none" { None } else { Some(w[2].as_bytes()) });
        return true;
    }
    if cmd == "expect" && w.len() == 4 && w[1] == "file" {
        let got = sim_file(&w[2]).map(|n| String::from_utf8_lossy(&ts().sim_files[n].data).into_owned());
        if w[3] == "none" {
            if let Some(g) = got {
                fail(format!("file {}: expected none, got \"{g}\"", w[2]));
            }
        } else if got.as_deref() != Some(w[3].as_str()) {
            fail(format!("file {}: expected \"{}\", got {}", w[2], w[3], got.map(|g| format!("\"{g}\"")).unwrap_or("none".into())));
        }
        return true;
    }
    if cmd == "process" && (w.len() == 4 || w.len() == 5) {
        let Ok(code) = w[2].parse::<i32>() else { return bad_usage("process PROGRAM CODE \"stdout\" [MS]") };
        let delay = if w.len() == 5 {
            match w[4].parse::<u64>() {
                Ok(d) => d,
                Err(_) => return bad_usage("process: MS"),
            }
        } else {
            0
        };
        ts().sim_procs.push(SimProc { program: w[1].clone(), code, out: w[3].clone(), delay_ms: delay, used: false });
        return true;
    }
    if cmd == "chooser" && w.len() == 2 {
        ts().sim_choosers.push_back(if w[1] == "dismiss" { None } else { Some(w[1].clone()) });
        return true;
    }
    if cmd == "env" && w.len() == 3 {
        ts().env_vars.push((w[1].clone(), w[2].clone()));
        return true;
    }
    if cmd == "clipboard" && w.len() == 2 {
        hostio::desktop::set_clipboard_text(&w[1]);
        return true;
    }
    // The links and the tools started (DF5, OP2; spec host only).
    #[cfg(feature = "spec")]
    if cmd == "expect" && w.len() >= 2 {
        if let Some(r) = crate::links::testing::check(&w[1..]) {
            if let Err(m) = r {
                fail(m);
            }
            return true;
        }
    }
    if cmd == "expect" && w.len() == 3 && w[1] == "clipboard" {
        let got = hostio::desktop::clipboard_text().unwrap_or_default();
        if got != w[2] {
            fail(format!("clipboard: expected \"{}\", got \"{got}\"", w[2]));
        }
        return true;
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn random_bytes_have_the_asked_length_up_to_65536() {
        for n in [0, 1, 32, 65536] {
            let (status, _, _, bytes) = random_bytes(n);
            assert_eq!((status, bytes.len()), (200, n as usize));
        }
        assert_ne!(random_bytes(32).3, random_bytes(32).3);
        assert_eq!(random_bytes(65537).0, 6);
    }
}
