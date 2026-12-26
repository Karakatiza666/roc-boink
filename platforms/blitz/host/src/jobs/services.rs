//! `core.Worker` services on the Blitz host (kinds 150 to 152, docs/design/gpu-worker-design.md
//! 7.5): the port of the service part of `hostlib/jobs/jobs.zig`. A port is a thread and a `Run`
//! box of its own, outside the pool. Messages and answers are host copies; the answers come in
//! message order. A crash or a failed start loses the service; `close` drops what was not stepped
//! and lets a running step end (`CLOSE_NS`), then interrupts it.

use super::*;

/// How long a closed service may run its current step before it is stopped.
const CLOSE_NS: u64 = 1000 * MS;
/// A port with more messages than this waiting is reported behind, once.
const BEHIND: usize = 8;

/// The entries of the service code (`enable`).
pub(super) struct Table {
    open: fn(u64, &str, &[u8]) -> u64,
    ask: fn(u64, u64, &[u8]) -> Option<u64>,
    post: fn(u32, u64, u64, &[u8]) -> bool,
    close: fn(u64),
    pub(super) reply: fn(Reply),
    pub(super) next_stop: fn() -> Option<u64>,
    pub(super) halt_due: fn(u64),
    pub(super) waiting: fn() -> bool,
    pub(super) end: fn(),
}

static TABLE: Table = Table { open: open_port, ask: ask_port, post: post_port, close: close_port, reply, next_stop, halt_due, waiting, end };

/// The app has services (the hosted `roc_services`, before `init!`).
pub fn enable(hooks: Hooks) {
    let m = st();
    m.hooks = hooks;
    m.services = Some(&TABLE);
}

pub fn enabled() -> bool {
    st().services.is_some()
}

/// Kind 150 from task `asker`: `text` is `NAME[\t...]`, `input` the start bytes (copied). The id
/// of the job that answers it: 200 with `num` the port, 11 why the start failed. Only when
/// `enabled`.
pub fn open(asker: u64, text: &str, input: &[u8]) -> u64 {
    (st().services.expect("services are on").open)(asker, text, input)
}

/// Kind 152 (the test path): one message of task `asker`; the job that waits for its answer, or
/// None when the port is closed or lost.
pub fn ask(asker: u64, id: u64, bytes: &[u8]) -> Option<u64> {
    (st().services?.ask)(asker, id, bytes)
}

/// One message of a frame list (`Post`): its answer comes as one `Event::Mail`. False when the
/// port is not open: nothing was sent, and the caller refuses it.
pub fn post(id: u32, stamp: u64, frame: u64, bytes: &[u8]) -> bool {
    st().services.is_some_and(|s| (s.post)(id, stamp, frame, bytes))
}

/// Kind 151: the messages with no answer yet are refused, and the thread drops the `Run`.
pub fn close(id: u64) {
    if let Some(s) = st().services {
        (s.close)(id);
    }
}

/// What the frame path of the host hears of the services (main thread; slices are borrowed).
pub enum Event<'a> {
    Mail { port: u32, stamp: u64, frame: u64, status: u32, data: &'a [u8] },
    Lost { port: u32, text: &'a str },
    Behind { port: u32, depth: u32 },
}

/// Where the answer of a message goes.
enum Origin {
    /// The job of `open` or `ask`.
    Job(u64),
    Post { stamp: u64, frame: u64 },
}

/// The main thread's side of a service.
pub(super) struct Port {
    id: u32,
    thread: u32,
    pending: VecDeque<Origin>,
    /// The start is answered.
    open: bool,
    told: bool,
}

/// One service thread, under `M`. The thread removes it when it ends.
pub(super) struct Sv {
    ctl: Arc<Ctl>,
    inbox: VecDeque<Vec<u8>>,
    busy: bool,
    quit: bool,
    /// Clock ns at which a closed service's step is stopped (0: not closed, or stopped).
    stop_at: u64,
    ready: bool,
    tid: guard::ThreadId,
}

impl Shared {
    fn service(&mut self, serial: u32) -> Option<&mut Sv> {
        self.services.iter_mut().find(|s| s.ctl.serial == serial)
    }
}

fn port(id: u32) -> Option<&'static mut Port> {
    st().ports.iter_mut().find(|p| p.id == id)
}

fn event(e: Event) {
    (st().hooks.event)(e)
}

fn job_of(asker: u64, port: u32, opens: bool) -> u64 {
    let m = st();
    m.job_serial += 1;
    let id = m.job_serial;
    m.jobs.push(Job { id, asker, finish: false, deadline: 0, msg: Vec::new(), state: State::Running, thread: None, waiter: None, status: 0, body: Vec::new(), port, opens });
    id
}

fn open_port(asker: u64, text: &str, input: &[u8]) -> u64 {
    let m = st();
    m.port_serial += 1;
    let id = m.port_serial;
    let job = job_of(asker, id, true);
    let name = text.split('\t').next().unwrap_or("");
    let mut msg = Vec::with_capacity(name.len() + 1 + input.len());
    msg.extend_from_slice(name.as_bytes());
    msg.push(0);
    msg.extend_from_slice(input);
    let Some(thread) = spawn(id, msg) else {
        if let Some(j) = find(job) {
            j.body = b"no service thread could be started".to_vec();
        }
        settle(job, 11);
        return job;
    };
    st().ports.push(Port { id, thread, pending: VecDeque::from([Origin::Job(job)]), open: false, told: false });
    job
}

fn ask_port(asker: u64, id: u64, bytes: &[u8]) -> Option<u64> {
    let p = port(u32::try_from(id).ok()?)?.id;
    let job = job_of(asker, p, false);
    send(p, Origin::Job(job), bytes);
    Some(job)
}

fn post_port(id: u32, stamp: u64, frame: u64, bytes: &[u8]) -> bool {
    let open = port(id).is_some();
    if open {
        send(id, Origin::Post { stamp, frame }, bytes);
    }
    open
}

fn send(id: u32, o: Origin, bytes: &[u8]) {
    let Some(p) = port(id) else { return };
    p.pending.push_back(o);
    // A thread that is gone left a reply that loses the port and answers the rest.
    let mut g = lock();
    if let Some(s) = g.service(p.thread) {
        s.inbox.push_back(bytes.to_vec());
        s.ctl.cond.notify_one();
    }
    drop(g);
    if p.pending.len() > BEHIND && !p.told {
        p.told = true;
        event(Event::Behind { port: id, depth: p.pending.len() as u32 });
    }
}

/// The answer of a message that gets none from the service.
fn refuse(id: u32, o: Origin, status: u16, why: &[u8]) {
    match o {
        Origin::Job(job) => {
            if let Some(j) = find(job) {
                j.body = why.to_vec();
                settle(job, status);
            }
        }
        Origin::Post { stamp, frame } => event(Event::Mail { port: id, stamp, frame, status: status.into(), data: why }),
    }
}

/// The port goes: the first waiting message is answered `status` and `why`, the rest 12.
fn end_port(id: u32, status: u16, why: &[u8]) {
    let m = st();
    let Some(k) = m.ports.iter().position(|p| p.id == id) else { return };
    let p = m.ports.remove(k);
    for (n, o) in p.pending.into_iter().enumerate() {
        refuse(id, o, if n == 0 { status } else { 12 }, if n == 0 { why } else { b"" });
    }
}

fn close_port(id: u64) {
    if !st().on {
        return;
    }
    let Ok(id) = u32::try_from(id) else { return };
    let Some(thread) = port(id).map(|p| p.thread) else { return };
    let stop_at = (st().clock)().saturating_add(CLOSE_NS);
    let mut g = lock();
    if let Some(s) = g.service(thread) {
        quit(s, stop_at);
    }
    drop(g);
    end_port(id, 12, b"");
}

/// Under `M`: the messages not stepped go, and the thread ends after its step.
fn quit(s: &mut Sv, stop_at: u64) {
    s.inbox.clear();
    s.quit = true;
    s.stop_at = stop_at;
    s.ctl.cond.notify_one();
}

/// Under `M`: stop the step of a closed service; its `Run` leaks.
fn halt(s: &mut Sv) {
    s.stop_at = 0;
    if !s.busy {
        return;
    }
    s.ctl.stop.store(true, Ordering::SeqCst);
    if s.ready {
        guard::interrupt(s.tid);
    }
}

/// The earliest time to stop a closed service (clock ns).
fn next_stop() -> Option<u64> {
    lock().services.iter().filter(|s| s.stop_at != 0).map(|s| s.stop_at).min()
}

fn halt_due(now: u64) {
    for s in lock().services.iter_mut().filter(|s| s.stop_at != 0 && s.stop_at <= now) {
        halt(s);
    }
}

/// Some port waits for an answer.
fn waiting() -> bool {
    st().ports.iter().any(|p| !p.pending.is_empty())
}

/// A reply of a service thread (main thread): `job` is the port.
fn reply(r: Reply) {
    let Ok(id) = u32::try_from(r.job) else { return };
    let Some(p) = port(id) else { return };
    if p.thread != r.thread || p.pending.is_empty() {
        return;
    }
    if r.outcome != Outcome::Done {
        if p.open {
            event(Event::Lost { port: id, text: &r.why });
        }
        return end_port(id, 11, r.why.as_bytes());
    }
    if r.failed {
        let why = if r.out.is_empty() { &b"no services in main"[..] } else { &r.out };
        return end_port(id, 11, why);
    }
    let Some(o) = p.pending.pop_front() else { return };
    p.open = true;
    match o {
        Origin::Job(job) => {
            if let Some(j) = find(job) {
                j.body = r.out;
                settle(job, 200);
            }
        }
        Origin::Post { stamp, frame } => event(Event::Mail { port: id, stamp, frame, status: 200, data: &r.out }),
    }
}

/// Teardown: every port goes with no answer; a service that waits drops its `Run` before this
/// returns, one that steps is stopped.
fn end() {
    st().ports.clear();
    let mut g = lock();
    for s in g.services.iter_mut() {
        quit(s, 0);
        halt(s);
    }
    // At most 2 s for the threads to end.
    let end = std::time::Instant::now() + Duration::from_secs(2);
    while !g.services.is_empty() && std::time::Instant::now() < end {
        g = DONE.wait_timeout(g, Duration::from_millis(10)).unwrap_or_else(|e| e.into_inner()).0;
    }
}

fn spawn(port: u32, msg: Vec<u8>) -> Option<u32> {
    let m = st();
    let stack = FiberStack::map(JOB_STACK, JOB_GUARD)?;
    m.thread_serial += 1;
    let serial = m.thread_serial;
    let ctl = Arc::new(Ctl { serial, cond: Condvar::new(), stop: AtomicBool::new(false) });
    lock().services.push(Sv { ctl: ctl.clone(), inbox: VecDeque::from([msg]), busy: false, quit: false, stop_at: 0, ready: false, tid: guard::ThreadId::default() });
    let hooks = m.hooks;
    let started = std::thread::Builder::new()
        .name(format!("boink-service-{serial}"))
        .stack_size(THREAD_STACK)
        .spawn(move || thread_main(ctl, port, hooks, stack));
    if started.is_err() {
        lock().services.retain(|s| s.ctl.serial != serial);
        return None;
    }
    Some(serial)
}

/// A service thread: one message a step, until a close or a lost step.
fn thread_main(ctl: Arc<Ctl>, port: u32, hooks: Hooks, mut stack: FiberStack) {
    let serial = ctl.serial;
    CTL.with(|c| c.set(Arc::as_ptr(&ctl)));
    let mut alt = vec![0u8; ALT_STACK];
    let tid = guard::adopt_job_thread(&mut alt);
    let mut run: Option<usize> = None;
    // The index of the service in `main.services`, and the lane context of the forks this thread
    // runs itself (kernel, stamp, box).
    let mut sindex = 0u32;
    let mut lane: Option<(u32, u64, usize)> = None;
    let mut g = lock();
    if let Some(s) = g.service(serial) {
        s.tid = tid;
        s.ready = true;
    }
    loop {
        loop {
            let s = g.service(serial).expect("jobs: a service went");
            if !s.inbox.is_empty() || s.quit {
                break;
            }
            g = ctl.cond.wait(g).unwrap_or_else(|e| e.into_inner());
        }
        let s = g.service(serial).expect("jobs: a service went");
        if s.quit {
            break;
        }
        let msg = s.inbox.pop_front().unwrap_or_default();
        s.busy = true;
        drop(g);
        let starts = run.is_none();
        // The step consumes the box: a step that is left leaks it.
        let held = run.take();
        let mut out = Vec::new();
        let (back, left) = run_fiber(stack, &mut || {
            let mut r = (hooks.serve)(held, &msg);
            if starts {
                sindex = r.service;
            }
            while let Some(f) = r.fork.take() {
                r = run_fork(&hooks, sindex, &mut lane, f);
            }
            (run, out) = (r.run, r.out);
        });
        stack = back;
        let (outcome, why) = left.err().unwrap_or((Outcome::Done, String::new()));
        g = lock();
        let closed = g.closed;
        let quit = g.service(serial).is_none_or(|s| {
            s.busy = false;
            s.quit
        });
        if closed || quit {
            break;
        }
        let failed = starts && run.is_none() && outcome == Outcome::Done;
        let over = failed || outcome != Outcome::Done;
        g.replies.push(Reply { thread: serial, job: port.into(), outcome, out, why, service: true, failed });
        DONE.notify_all();
        let ask = if g.wake_asked { None } else { g.wake.clone() };
        g.wake_asked = true;
        drop(g);
        if let Some(w) = ask {
            w();
        }
        g = lock();
        if over {
            break;
        }
    }
    // No signal reaches the thread from here on: it is not busy.
    if let Some(s) = g.service(serial) {
        s.stop_at = 0;
    }
    ctl.stop.store(false, Ordering::SeqCst);
    drop(g);
    if run.is_some() || lane.is_some() {
        stack = run_fiber(stack, &mut || {
            if let Some(r) = run.take() {
                (hooks.unserve)(r);
            }
            if let Some((_, _, l)) = lane.take() {
                (hooks.unlane)(l);
            }
        })
        .0;
    }
    guard::leave_job_thread();
    CTL.with(|c| c.set(std::ptr::null()));
    let mut g = lock();
    g.services.retain(|s| s.ctl.serial != serial);
    DONE.notify_all();
    drop(g);
    drop(stack);
    drop(alt);
}

/// One fork, on the service thread: each chunk in order on the thread's own lane, then the join.
/// A crash in a chunk leaves the step, as a crash in a step does (what the fork held leaks).
fn run_fork(hooks: &Hooks, sindex: u32, lane: &mut Option<(u32, u64, usize)>, f: Fork) -> Served {
    let mut results = Vec::with_capacity(f.chunks.len());
    if !f.chunks.is_empty() && !matches!(*lane, Some((k, s, _)) if k == f.kernel && s == f.stamp) {
        if let Some((_, _, l)) = lane.take() {
            (hooks.unlane)(l);
        }
        *lane = Some((f.kernel, f.stamp, (hooks.setup)(sindex, f.kernel, f.consts)));
    }
    (hooks.drop)(f.consts);
    for chunk in f.chunks {
        // The call consumes the lane: a chunk that is left leaks it.
        let (k, s, l) = lane.take().expect("jobs: a lane");
        let (l2, out) = (hooks.kernel)(sindex, f.kernel, l, f.shared, chunk);
        *lane = Some((k, s, l2));
        results.push(out);
    }
    (hooks.join)(f.join, &results, f.shared)
}

/// The hooks of the app's platform glue: `roc_service`, `roc_fork_join`, `roc_kernel`.
pub const ROC_HOOKS: Hooks = Hooks { serve: roc_serve, unserve: roc_unserve, join: roc_join, setup: roc_setup, kernel: roc_kernel_call, unlane: roc_unlane, unjoin: roc_unjoin, drop: roc_drop, event: |_| {} };

type Bytes = crate::roc_platform_abi::RocListWith<u8, false>;

fn rlist(b: Bytes) -> RList {
    // SAFETY: a Roc list is three words, as `RList`.
    unsafe { std::mem::transmute::<Bytes, RList>(b) }
}

fn bytes(l: RList) -> Bytes {
    // SAFETY: `l` was made by `rlist`.
    unsafe { std::mem::transmute::<RList, Bytes>(l) }
}

const _: () = assert!(std::mem::size_of::<Bytes>() == std::mem::size_of::<RList>());

/// A turn as the pool takes it: the answer copied out (the Roc list is dropped here, so the
/// next step can reuse it in place), the chunks moved out.
fn served(t: crate::roc_platform_abi::AnonStruct22ff8545eaaefe89) -> Served {
    use crate::roc_platform_abi::{RocListSpineRelease, ServiceForHostArg0ResultTag as Tag, TryType73Tag as JTag};
    let host = crate::roc::host();
    let out = t.answer.as_slice().to_vec();
    unsafe { t.answer.decref(host) };
    let run = (t.run.tag == Tag::Ok).then(|| unsafe { *t.run.borrow_payload_ok_unchecked() } as usize);
    let mut r = Served { run, out, fork: None, service: t.service };
    if t.join.tag == JTag::Ok {
        // Each chunk is moved out of the outer list: a reference for the pool, then the outer
        // list goes (with it its reference to each chunk).
        let chunks = t.chunks.as_slice().iter().map(|c| {
            unsafe { c.incref(1) };
            rlist(*c)
        });
        let chunks: Vec<RList> = chunks.collect();
        unsafe { t.chunks.release_with::<RocListSpineRelease>(host) };
        let join = unsafe { *t.join.borrow_payload_ok_unchecked() } as usize;
        r.fork = Some(Fork { join, kernel: t.kernel, stamp: t.stamp, consts: rlist(t.consts), shared: rlist(t.shared), chunks });
    } else {
        unsafe {
            t.consts.decref(host);
            t.shared.decref(host);
            t.chunks.release_with::<RocListSpineRelease>(host);
        }
    }
    r
}

/// The host's `serve`: `roc_service` of the app. With no `run` it starts (name, 0, start bytes);
/// else it steps, which consumes the box. The answer list is copied out.
fn roc_serve(run: Option<usize>, msg: &[u8]) -> Served {
    use crate::roc_platform_abi::{RocListWith, ServiceForHostArg0Result as Arg, ServiceForHostArg0ResultPayload as Payload, ServiceForHostArg0ResultTag as Tag, WorkerRun, roc_service};
    let host = crate::roc::host();
    let arg = match run {
        Some(r) => Arg { payload: Payload { ok: std::mem::ManuallyDrop::new(r as *mut WorkerRun) }, tag: Tag::Ok },
        None => Arg { payload: Payload { err: [] }, tag: Tag::Err },
    };
    let input = unsafe { RocListWith::<u8, false>::from_slice(msg, host) };
    roc(true);
    let r = unsafe { roc_service(arg, input) };
    roc(false);
    served(r)
}

/// The host's `join`: `roc_fork_join` of the app with the results in chunk order.
fn roc_join(join: usize, results: &[RList], shared: RList) -> Served {
    use crate::roc_platform_abi::{RocList, WorkerJoin, roc_fork_join};
    let host = crate::roc::host();
    let items: Vec<Bytes> = results.iter().map(|&l| bytes(l)).collect();
    let outer = unsafe { RocList::<Bytes>::from_slice(&items, host) };
    roc(true);
    let r = unsafe { roc_fork_join(join as *mut WorkerJoin, outer, bytes(shared)) };
    roc(false);
    served(r)
}

fn lane_arg(lane: Option<usize>) -> crate::roc_platform_abi::KernelForHostArg2Result {
    use crate::roc_platform_abi::{KernelForHostArg2Result as Arg, KernelForHostArg2ResultPayload as Payload, KernelForHostArg2ResultTag as Tag, WorkerLane};
    match lane {
        Some(l) => Arg { payload: Payload { ok: std::mem::ManuallyDrop::new(l as *mut WorkerLane) }, tag: Tag::Ok },
        None => Arg { payload: Payload { err: [] }, tag: Tag::Err },
    }
}

fn lane_of(r: &crate::roc_platform_abi::AnonStruct4988f2abacb09b0d) -> usize {
    use crate::roc_platform_abi::KernelForHostArg2ResultTag as Tag;
    if r._0.tag != Tag::Ok {
        let m = b"no lane";
        crate::roc::roc_crashed(m.as_ptr(), m.len());
    }
    unsafe { *r._0.borrow_payload_ok_unchecked() as usize }
}

/// The host's `setup`: `roc_kernel` with no lane, on a copy of the constant bytes of its own (the
/// context may keep it).
fn roc_setup(service: u32, kernel: u32, consts: RList) -> usize {
    let host = crate::roc::host();
    let c = bytes(consts);
    let copy = if c.is_empty() { Bytes::empty() } else { unsafe { Bytes::from_slice(c.as_slice(), host) } };
    roc(true);
    let r = unsafe { crate::roc_platform_abi::roc_kernel(service, kernel, lane_arg(None), copy, Bytes::empty()) };
    roc(false);
    unsafe { r._1.decref(host) };
    lane_of(&r)
}

/// The host's `kernel`: `roc_kernel` of the app on one chunk.
fn roc_kernel_call(service: u32, kernel: u32, lane: usize, shared: RList, chunk: RList) -> (usize, RList) {
    let s = bytes(shared);
    unsafe { s.incref(1) };
    roc(true);
    let r = unsafe { crate::roc_platform_abi::roc_kernel(service, kernel, lane_arg(Some(lane)), s, bytes(chunk)) };
    roc(false);
    (lane_of(&r), rlist(r._1))
}

fn roc_unlane(lane: usize) {
    roc(true);
    unsafe { lane_arg(Some(lane)).decref(crate::roc::host()) };
    roc(false);
}

fn roc_unjoin(join: usize) {
    use crate::roc_platform_abi::{TryType73 as Arg, TryType73Payload as Payload, TryType73Tag as Tag, WorkerJoin};
    let arg = Arg { payload: Payload { ok: std::mem::ManuallyDrop::new(join as *mut WorkerJoin) }, tag: Tag::Ok };
    roc(true);
    unsafe { arg.decref(crate::roc::host()) };
    roc(false);
}

fn roc_drop(l: RList) {
    unsafe { bytes(l).decref(crate::roc::host()) };
}

/// The host's `unserve`: drop the `Run` of a closed service.
fn roc_unserve(run: usize) {
    use crate::roc_platform_abi::{ServiceForHostArg0Result as Arg, ServiceForHostArg0ResultPayload as Payload, ServiceForHostArg0ResultTag as Tag, WorkerRun};
    let arg = Arg { payload: Payload { ok: std::mem::ManuallyDrop::new(run as *mut WorkerRun) }, tag: Tag::Ok };
    roc(true);
    unsafe { arg.decref(crate::roc::host()) };
    roc(false);
}
