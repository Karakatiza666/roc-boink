//! Forks of a service step (docs/design/perf/worker-fork-join.md 5.1 to 5.4): the port of the
//! fork part of `hostlib/jobs/jobs.zig`. The service thread and the lanes of the pool take the
//! chunks of a `Run` with one atomic add; chunk `i` writes `results[i]`. A crash in a chunk, on
//! any thread, loses the service (what the fork held leaks).

use super::*;
use std::sync::OnceLock;
use std::sync::atomic::AtomicUsize;

/// A fork that lanes help with. The service thread's `Sv` holds one reference, its ticket one,
/// and each lane in it one.
pub(super) struct Run {
    hooks: Hooks,
    fork: Fork,
    port: u32,
    sindex: u32,
    next: AtomicUsize,
    /// Chunks with no result yet.
    left: AtomicUsize,
    /// Lanes in it now (changed under `M`).
    pub(super) lanes: AtomicU32,
    results: Vec<OnceLock<RList>>,
    /// The text of the first chunk that failed.
    why: OnceLock<String>,
    /// The service thread waits on it (with `M`).
    pub(super) cond: Condvar,
}

impl Run {
    /// Chunks that no thread took.
    pub(super) fn left_to_take(&self) -> usize {
        self.fork.chunks.len().saturating_sub(self.next.load(Ordering::Acquire))
    }

    fn take(&self) -> usize {
        self.next.fetch_add(1, Ordering::AcqRel)
    }

    /// No thread takes a chunk again.
    fn close_chunks(&self) {
        self.next.store(self.fork.chunks.len(), Ordering::Release);
    }
}

/// A lane's context for the kernel `kernel` of port `port` at stamp `stamp` (a `Lane` box).
pub(super) struct Context {
    port: u32,
    kernel: u32,
    stamp: u64,
    lane: usize,
}

/// What a service thread keeps for its forks.
pub(super) struct Own {
    pub serial: u32,
    pub port: u32,
    pub sindex: u32,
    /// Its own lane context: kernel, stamp, box.
    pub lane: Option<(u32, u64, usize)>,
    /// The forks it ran itself so far (the seed of shuffle mode).
    pub forks: u64,
}

/// The ticket of `r` leaves the queue.
pub(super) fn remove_ticket(g: &mut Shared, r: &Arc<Run>) {
    if let Some(k) = g.tickets.iter().position(|t| matches!(t, Ticket::Fork(x) if Arc::ptr_eq(x, r))) {
        g.tickets.remove(k);
    }
}

/// The service thread left fork `r` (a crash, a stop): no lane takes a chunk of it again. What it
/// held leaks.
pub(super) fn abandon(g: &mut Shared, r: &Arc<Run>) {
    r.close_chunks();
    remove_ticket(g, r);
}

/// The first failure of a chunk of `r` ends the fork.
fn fail(r: &Run, why: String) {
    let _g = lock();
    let _ = r.why.set(why);
    r.close_chunks();
    r.cond.notify_all();
}

/// Under `M`: the contexts of a lane for ports with no service thread now, taken out.
pub(super) fn dead_contexts(g: &Shared, contexts: &mut Vec<Context>) -> Vec<(Hooks, usize)> {
    let hooks = match g.tickets.front() {
        Some(Ticket::Fork(r)) => r.hooks,
        _ => return Vec::new(),
    };
    let mut dead = Vec::new();
    contexts.retain(|c| {
        let live = g.services.iter().any(|s| s.port == c.port);
        if !live {
            dead.push((hooks, c.lane));
        }
        live
    });
    dead
}

/// Drop lane contexts on the lane's fiber.
pub(super) fn drop_contexts(mut stack: FiberStack, dead: Vec<(Hooks, usize)>) -> FiberStack {
    for (hooks, lane) in dead {
        stack = run_fiber(stack, &mut || (hooks.unlane)(lane)).0;
    }
    stack
}

/// A lane in fork `r`: chunks until none is left, on its context for the port and kernel (made
/// by `setup` at the first chunk, and again for a new stamp), with a copy of the shared bytes of
/// its own (Roc refcounts are not atomic, so lanes never share a list).
pub(super) fn lane_fork(mut stack: FiberStack, r: &Run, contexts: &mut Vec<Context>) -> FiberStack {
    let (hooks, f) = (r.hooks, &r.fork);
    let n = f.chunks.len();
    let mut i = r.take();
    if i >= n {
        return stack;
    }
    let mut ci = contexts.iter().position(|c| c.port == r.port && c.kernel == f.kernel);
    if let Some(k) = ci.filter(|&k| contexts[k].stamp != f.stamp) {
        let old = contexts.swap_remove(k);
        stack = drop_contexts(stack, vec![(hooks, old.lane)]);
        ci = None;
    }
    let ci = match ci {
        Some(k) => k,
        None => {
            let mut made = 0;
            let (back, left) = run_fiber(stack, &mut || made = (hooks.setup)(r.sindex, f.kernel, f.consts));
            stack = back;
            if let Err((_, why)) = left {
                fail(r, why);
                return stack;
            }
            contexts.push(Context { port: r.port, kernel: f.kernel, stamp: f.stamp, lane: made });
            contexts.len() - 1
        }
    };
    let mut shared = RList::default();
    let (back, left) = run_fiber(stack, &mut || shared = (hooks.copy)(f.shared));
    stack = back;
    if let Err((_, why)) = left {
        fail(r, why);
        return stack;
    }
    while i < n {
        let lane = contexts[ci].lane;
        let mut got = None;
        let (back, left) = run_fiber(stack, &mut || got = Some((hooks.kernel)(r.sindex, f.kernel, lane, shared, f.chunks[i])));
        stack = back;
        if let Err((_, why)) = left {
            // The call consumed the context: it leaks.
            contexts.swap_remove(ci);
            fail(r, why);
            break;
        }
        let (lane, out) = got.expect("jobs: a chunk");
        contexts[ci].lane = lane;
        let _ = r.results[i].set(out);
        if r.left.fetch_sub(1, Ordering::AcqRel) == 1 {
            let _g = lock();
            r.cond.notify_all();
        }
        i = r.take();
    }
    run_fiber(stack, &mut || (hooks.drop)(shared)).0
}

/// The service thread's own lane for the kernel and stamp of `f`.
fn own_lane(hooks: &Hooks, own: &mut Own, f: &Fork) -> usize {
    if let Some((k, s, l)) = own.lane.take() {
        if k == f.kernel && s == f.stamp {
            return l;
        }
        (hooks.unlane)(l);
    }
    (hooks.setup)(own.sindex, f.kernel, f.consts)
}

/// One chunk on the service thread's own lane. The call consumes the lane: a chunk that is left
/// leaks it.
fn own_chunk(hooks: &Hooks, own: &mut Own, f: &Fork, i: usize) -> RList {
    let lane = own_lane(hooks, own, f);
    let (lane, out) = (hooks.kernel)(own.sindex, f.kernel, lane, f.shared, f.chunks[i]);
    own.lane = Some((f.kernel, f.stamp, lane));
    out
}

/// One fork on the service thread (5.1), on its fiber: with 2 chunks or more its ticket goes in
/// the queue for the lanes, and the service thread takes chunks too (it helps) until none is
/// left; then it waits for the lanes, and calls the join with the results in chunk order.
pub(super) fn run_fork(hooks: &Hooks, own: &mut Own, f: Fork) -> Served {
    let n = f.chunks.len();
    let shuffle = lock().shuffle;
    if n <= 1 || shuffle.is_some() {
        return run_here(hooks, own, f, shuffle);
    }
    let run = Arc::new(Run {
        hooks: *hooks,
        fork: f,
        port: own.port,
        sindex: own.sindex,
        next: AtomicUsize::new(0),
        left: AtomicUsize::new(n),
        lanes: AtomicU32::new(0),
        results: (0..n).map(|_| OnceLock::new()).collect(),
        why: OnceLock::new(),
        cond: Condvar::new(),
    });
    // SAFETY: the `Sv` holds the `Arc` until this function or the thread's loop takes it. Nothing
    // that a left step would not drop holds a reference.
    let r: &Run = unsafe { &*Arc::as_ptr(&run) };
    let mut g = lock();
    g.tickets.push_back(Ticket::Fork(run.clone()));
    g.service(own.serial).expect("jobs: a service went").forking = Some(run);
    for _ in 0..(n - 1).min(g.idle_lanes as usize) {
        WORK.notify_one();
    }
    let mut ask = None;
    if (g.idle_lanes as usize) < n - 1 && !g.spawn_wanted {
        // More lanes: the main thread starts them at its next `pump`.
        g.spawn_wanted = true;
        DONE.notify_all();
        if !g.wake_asked {
            ask = g.wake.clone();
        }
        g.wake_asked = true;
    }
    drop(g);
    if let Some(w) = ask.take() {
        w();
    }
    loop {
        let i = r.take();
        if i >= n {
            break;
        }
        let out = own_chunk(hooks, own, &r.fork, i);
        let _ = r.results[i].set(out);
        r.left.fetch_sub(1, Ordering::AcqRel);
    }
    let mut g = lock();
    while r.why.get().is_none() && (r.left.load(Ordering::Acquire) != 0 || r.lanes.load(Ordering::SeqCst) != 0) {
        if ctl().is_some_and(|c| c.stop.load(Ordering::SeqCst)) {
            drop(g);
            leave(Outcome::Stopped, "stopped");
        }
        g = r.cond.wait_timeout(g, Duration::from_millis(10)).unwrap_or_else(|e| e.into_inner()).0;
    }
    if let Some(why) = r.why.get() {
        drop(g);
        lost(why);
    }
    let run = g.service(own.serial).and_then(|s| s.forking.take()).expect("jobs: a fork");
    remove_ticket(&mut g, &run);
    drop(g);
    let results: Vec<RList> = r.results.iter().map(|x| *x.get().expect("jobs: a result")).collect();
    let (join, consts, shared) = (r.fork.join, r.fork.consts, r.fork.shared);
    drop(run);
    (hooks.drop)(consts);
    (hooks.join)(join, &results, shared)
}

/// A fork with no lanes: each chunk on the service thread's own lane, in order. In shuffle mode
/// in a seeded random order, and on a fresh lane context at random (tests: order independence).
fn run_here(hooks: &Hooks, own: &mut Own, f: Fork, shuffle: Option<u64>) -> Served {
    let n = f.chunks.len();
    let mut order: Vec<usize> = (0..n).collect();
    let mut seed = shuffle.unwrap_or(0) ^ (u64::from(own.port) << 32) ^ own.forks;
    own.forks += 1;
    // SplitMix64.
    let mut random = move || {
        seed = seed.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = seed;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    };
    if shuffle.is_some() {
        for i in (1..n).rev() {
            order.swap(i, (random() % (i as u64 + 1)) as usize);
        }
    }
    let mut results = vec![RList::default(); n];
    for i in order {
        if shuffle.is_some() && random() & 1 == 1 {
            if let Some((_, _, l)) = own.lane.take() {
                (hooks.unlane)(l);
            }
        }
        results[i] = own_chunk(hooks, own, &f, i);
    }
    (hooks.drop)(f.consts);
    (hooks.join)(f.join, &results, f.shared)
}
