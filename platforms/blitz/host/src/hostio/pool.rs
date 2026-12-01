//! Worker threads for one-shot jobs (blitz-design.md 6.1): started on demand while the
//! queued jobs outnumber the idle workers, at most `MAX_THREADS` (more jobs wait in FIFO
//! order), 1 MiB stacks, joined by `stop`. A job never touches Roc memory; it posts its
//! completion itself.

use std::collections::VecDeque;
use std::sync::{Arc, Condvar, Mutex};
use std::thread::JoinHandle;

pub const MAX_THREADS: usize = 64;

pub type Job = Box<dyn FnOnce() + Send>;

#[derive(Default)]
struct State {
    todo: VecDeque<Job>,
    idle: usize,
    threads: Vec<JoinHandle<()>>,
    stopping: bool,
}

#[derive(Default)]
struct Inner {
    st: Mutex<State>,
    cv: Condvar,
}

pub struct Pool(Arc<Inner>);

impl Default for Pool {
    fn default() -> Self {
        Pool::new()
    }
}

impl Pool {
    pub fn new() -> Pool {
        Pool(Arc::new(Inner::default()))
    }

    pub fn submit(&self, job: Job) {
        let mut st = self.0.st.lock().unwrap_or_else(|e| e.into_inner());
        st.todo.push_back(job);
        // Idle workers that were notified but have not taken their job yet still count as
        // idle: start a worker whenever the queued jobs outnumber them.
        if st.todo.len() > st.idle && st.threads.len() < MAX_THREADS {
            let inner = self.0.clone();
            let n = st.threads.len();
            match std::thread::Builder::new().name(format!("boink-io-{n}")).stack_size(1 << 20).spawn(move || worker(inner)) {
                Ok(t) => st.threads.push(t),
                Err(e) => crate::roc::fatal(&format!("hostio: cannot start a pool thread: {e}")),
            }
        }
        drop(st);
        self.0.cv.notify_one();
    }

    /// Run the queued jobs (each sees its cancel flag), then join the workers.
    pub fn stop(&self) {
        let threads = {
            let mut st = self.0.st.lock().unwrap_or_else(|e| e.into_inner());
            st.stopping = true;
            std::mem::take(&mut st.threads)
        };
        self.0.cv.notify_all();
        for t in threads {
            let _ = t.join();
        }
    }
}

fn worker(inner: Arc<Inner>) {
    loop {
        let job = {
            let mut st = inner.st.lock().unwrap_or_else(|e| e.into_inner());
            loop {
                if let Some(j) = st.todo.pop_front() {
                    break Some(j);
                }
                if st.stopping {
                    break None;
                }
                st.idle += 1;
                st = inner.cv.wait(st).unwrap_or_else(|e| e.into_inner());
                st.idle -= 1;
            }
        };
        match job {
            Some(j) => j(),
            None => return,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn runs_every_job_and_joins() {
        let p = Pool::new();
        let n = Arc::new(AtomicUsize::new(0));
        for _ in 0..200 {
            let n = n.clone();
            p.submit(Box::new(move || {
                std::thread::sleep(std::time::Duration::from_micros(200));
                n.fetch_add(1, Ordering::Relaxed);
            }));
        }
        p.stop();
        assert_eq!(n.load(Ordering::Relaxed), 200);
    }
}
