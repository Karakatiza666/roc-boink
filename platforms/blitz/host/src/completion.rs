//! The completion queue (docs/gpu/DESIGN.md 6.3, docs/gpu/blitz-design.md 4.3): IO
//! threads push the result of a wait here, from any thread; the main loop drains it
//! once per turn and wakes the waiting tasks. A push wakes the loop through its
//! `Waker` (the headless driver's condition variable now; winit's
//! `EventLoopProxy::wake_up` in the window). The producers are the IO threads of
//! `hostio` (M4: HTTP, WebSockets, files, processes, stdin, dialogs).

use std::collections::VecDeque;
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

/// Which wait a completion answers: the task and the sequence number of its wait (a
/// completion of an older wait is stale and dropped).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Waiter {
    pub task: u64,
    pub seq: u32,
}

/// The result of an IO wait, made off the main stack: plain data, no Roc values.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Completion {
    pub task: u64,
    pub seq: u32,
    pub status: u16,
    pub num: u64,
    pub text: Vec<u8>,
    pub body: Vec<u8>,
}

impl Completion {
    pub fn new(w: Waiter, status: u16, num: u64, text: Vec<u8>, body: Vec<u8>) -> Completion {
        Completion { task: w.task, seq: w.seq, status, num, text, body }
    }
}

/// Wakes the main loop after a push (called on the pushing thread).
#[derive(Clone)]
pub enum Waker {
    /// No loop to wake: the headless driver waits on the queue's condition variable.
    Headless,
    /// A loop with its own wakeup (winit's proxy in M2).
    Func(Arc<dyn Fn() + Send + Sync>),
}

impl Waker {
    pub fn headless() -> Waker {
        Waker::Headless
    }
}

struct Inner {
    items: Mutex<VecDeque<Completion>>,
    cv: Condvar,
    waker: Waker,
}

/// The queue; clones share it (one per IO thread, one for the loop).
#[derive(Clone)]
pub struct Queue(Arc<Inner>);

impl Queue {
    pub fn new(waker: Waker) -> Queue {
        Queue(Arc::new(Inner { items: Mutex::new(VecDeque::new()), cv: Condvar::new(), waker }))
    }

    /// From any thread.
    pub fn push(&self, c: Completion) {
        self.0.items.lock().unwrap_or_else(|e| e.into_inner()).push_back(c);
        self.0.cv.notify_one();
        if let Waker::Func(f) = &self.0.waker {
            f();
        }
    }

    pub fn has_items(&self) -> bool {
        !self.0.items.lock().unwrap_or_else(|e| e.into_inner()).is_empty()
    }

    /// Everything pushed so far, in push order.
    pub fn drain(&self) -> Vec<Completion> {
        self.0.items.lock().unwrap_or_else(|e| e.into_inner()).drain(..).collect()
    }

    /// Block at most `ns` until something was pushed (the headless loop's wait).
    pub fn wait(&self, ns: u64) {
        let g = self.0.items.lock().unwrap_or_else(|e| e.into_inner());
        if !g.is_empty() {
            return;
        }
        let _ = self.0.cv.wait_timeout_while(g, Duration::from_nanos(ns), |q| q.is_empty());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn push_from_threads_wakes_and_keeps_order_per_thread() {
        let woke = Arc::new(AtomicUsize::new(0));
        let w2 = woke.clone();
        let q = Queue::new(Waker::Func(Arc::new(move || {
            w2.fetch_add(1, Ordering::Relaxed);
        })));
        let mut hs = Vec::new();
        for t in 0..4u64 {
            let q = q.clone();
            hs.push(std::thread::spawn(move || {
                for s in 0..100u32 {
                    q.push(Completion::new(Waiter { task: t, seq: s }, 200, 0, Vec::new(), Vec::new()));
                }
            }));
        }
        for h in hs {
            h.join().unwrap();
        }
        let all = q.drain();
        assert_eq!(all.len(), 400);
        assert_eq!(woke.load(Ordering::Relaxed), 400);
        for t in 0..4u64 {
            let seqs: Vec<u32> = all.iter().filter(|c| c.task == t).map(|c| c.seq).collect();
            assert_eq!(seqs, (0..100).collect::<Vec<_>>());
        }
        assert!(!q.has_items());
    }

    #[test]
    fn wait_returns_on_push_and_on_timeout() {
        let q = Queue::new(Waker::headless());
        let t0 = std::time::Instant::now();
        q.wait(20_000_000);
        assert!(t0.elapsed() >= Duration::from_millis(15));
        let q2 = q.clone();
        let h = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(10));
            q2.push(Completion::new(Waiter { task: 1, seq: 1 }, 200, 7, Vec::new(), Vec::new()));
        });
        let t1 = std::time::Instant::now();
        q.wait(5_000_000_000);
        assert!(t1.elapsed() < Duration::from_secs(4));
        h.join().unwrap();
        assert_eq!(q.drain()[0].num, 7);
    }
}
