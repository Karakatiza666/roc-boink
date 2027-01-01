//! Real IO off the main thread (milestone M4, docs/gpu/blitz-design.md 6): every
//! blocking operation runs on a thread and ends with one completion on the queue
//! (`completion.rs`), which wakes the loop; the main thread copies the bytes into Roc
//! values. No IO thread ever touches Roc memory, and there is no async runtime.
//!
//! - `pool`: worker threads for one-shot jobs (HTTP requests, file operations, `run`,
//!   file dialogs), started on demand and joined at the end.
//! - `http`: kind 1 over ureq + rustls; `stream`: the HTTP transfers (kinds 105 to 109, one
//!   thread each); `ws`: kinds 20 to 28 over tungstenite, one
//!   thread per connection; `files`, `procs`, `watch`: kinds 30 to 38 and 50 to 56;
//!   `stdio`: kinds 10 and 11 (a stdin reader thread, a stdout and stderr writer
//!   thread); `desktop`: the clipboard (kinds 40 and 41, and Blitz's copy and paste),
//!   the file chooser (35), open and notify (45, 46), whose tools are children on their own
//!   (`detached`); `notify`: core `Notify` (kinds 180 to 182), the posts that wait for
//!   their time.
//! - `Cancel`: the handle of one operation in flight. The task that waits for it cancels
//!   it when its wait is canceled (or the task ends): the flag is set and the hook runs
//!   (shut a socket down, kill a child's process group), so a blocked thread returns.
//!
//! `start` happens with the real host (`tasks::enable_real_with`), `stop` after the
//! tasks were shut down (R17): it closes what is left, waits up to 2 s for the
//! connection threads to finish their closing handshakes and joins every thread.

pub mod desktop;
// The spec host starts no tool (`desktop.rs`).
#[cfg(not(feature = "spec"))]
pub mod detached;
pub mod files;
pub mod http;
pub mod jar;
#[cfg(test)]
mod net_tests;
pub mod notify;
pub mod os;
pub mod pool;
#[cfg(unix)]
pub mod procs;
// Milestone M7: Windows runs children on std threads (procs_portable.rs); the module is
// also built and unit-tested on Linux.
#[cfg(windows)]
#[path = "procs_portable.rs"]
pub mod procs;
#[cfg(all(test, unix))]
#[allow(dead_code)]
mod procs_portable;
pub mod stdio;
pub mod stream;
pub mod tls;
pub mod watch;
pub mod ws;

use crate::completion::{Completion, Queue, Waiter};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// The handle of one operation in flight; shared by the waiting task and the thread.
pub struct Cancel {
    flag: AtomicBool,
    hook: Mutex<Option<Box<dyn FnOnce() + Send>>>,
}

impl Cancel {
    pub fn new() -> Arc<Cancel> {
        Arc::new(Cancel { flag: AtomicBool::new(false), hook: Mutex::new(None) })
    }

    pub fn is_canceled(&self) -> bool {
        self.flag.load(Ordering::Acquire)
    }

    /// Cancel: set the flag, run the hook (once).
    pub fn cancel(&self) {
        self.flag.store(true, Ordering::Release);
        let h = self.hook.lock().unwrap_or_else(|e| e.into_inner()).take();
        if let Some(h) = h {
            h();
        }
    }

    /// What a cancel must do (at once when already canceled). Replaces an earlier hook.
    pub fn on_cancel(&self, f: impl FnOnce() + Send + 'static) {
        let mut g = self.hook.lock().unwrap_or_else(|e| e.into_inner());
        if self.is_canceled() {
            drop(g);
            f();
            return;
        }
        *g = Some(Box::new(f));
    }

    /// Drop the hook (the operation is past the point a cancel could interrupt).
    pub fn clear(&self) {
        self.hook.lock().unwrap_or_else(|e| e.into_inner()).take();
    }
}

/// Status codes shared by the kinds (docs/gpu/DESIGN.md 5.3).
pub mod status {
    pub const OK: u16 = 200;
    pub const NETWORK: u16 = 0;
    pub const TIMEOUT: u16 = 1;
    pub const CANCELED: u16 = 2;
    pub const GONE: u16 = 3;
    pub const NOT_FOUND: u16 = 4;
    pub const DENIED: u16 = 5;
    pub const FAILED: u16 = 6;
    pub const EMPTY: u16 = 7;
    pub const TOO_LARGE: u16 = 8;
}

struct Hub {
    queue: Queue,
    pool: pool::Pool,
    /// Dedicated threads (connections, child pumps, the watcher, stdin, the writer).
    threads: Vec<JoinHandle<()>>,
    /// A window runs the app: the system clipboard and file dialogs (else in-memory
    /// clipboard, `BOINK_CHOOSER`).
    window: bool,
}

static HUB: Mutex<Option<Hub>> = Mutex::new(None);

fn hub<R>(f: impl FnOnce(&mut Hub) -> R) -> R {
    let mut g = HUB.lock().unwrap_or_else(|e| e.into_inner());
    let h = g.as_mut().unwrap_or_else(|| crate::roc::fatal("hostio: the real host has not started"));
    f(h)
}

/// Start the IO layer with the real host's completion queue.
pub fn start(queue: Queue, window: bool) {
    *HUB.lock().unwrap_or_else(|e| e.into_inner()) = Some(Hub { queue, pool: pool::Pool::new(), threads: Vec::new(), window });
}

pub fn started() -> bool {
    HUB.lock().unwrap_or_else(|e| e.into_inner()).is_some()
}

pub fn in_window() -> bool {
    HUB.lock().unwrap_or_else(|e| e.into_inner()).as_ref().is_some_and(|h| h.window)
}

/// The completion queue (a clone for a thread).
pub fn queue() -> Queue {
    hub(|h| h.queue.clone())
}

/// Run `job` on a pool thread.
pub fn submit(job: impl FnOnce() + Send + 'static) {
    hub(|h| h.pool.submit(Box::new(job)));
}

/// Start a dedicated thread (joined by `stop`).
pub fn spawn_thread(name: &str, f: impl FnOnce() + Send + 'static) {
    let t = std::thread::Builder::new().name(name.to_string()).stack_size(1 << 20).spawn(f);
    match t {
        Ok(t) => hub(|h| {
            h.threads.retain(|t| !t.is_finished());
            h.threads.push(t);
        }),
        Err(e) => crate::roc::fatal(&format!("hostio: cannot start a thread: {e}")),
    }
}

/// Post the completion of a wait (from any thread).
pub fn post(q: &Queue, w: Waiter, status: u16, num: u64, text: impl Into<Vec<u8>>, body: impl Into<Vec<u8>>) {
    q.push(Completion::new(w, status, num, text.into(), body.into()));
}

/// R17, after the tasks were shut down: close the connections and children left, give
/// their threads up to `grace` to end, then join everything. True when every thread
/// ended (the stdin reader may stay blocked in a read of an open terminal: it is left).
pub fn stop(grace: Duration) -> bool {
    let Some(mut h) = HUB.lock().unwrap_or_else(|e| e.into_inner()).take() else { return true };
    ws::stop_all();
    stream::stop_all();
    procs::stop_all();
    watch::stop();
    let until = Instant::now() + grace;
    h.pool.stop();
    stdio::stop(until);
    let mut all = true;
    for t in h.threads.drain(..) {
        while !t.is_finished() && Instant::now() < until {
            std::thread::sleep(Duration::from_millis(5));
        }
        if t.is_finished() {
            let _ = t.join();
        } else {
            all = false;
        }
    }
    desktop::stop();
    all
}

/// The name of an IO error kind, as the apps see it in `Network(...)` and `FileIo(...)`.
pub fn kind_name(e: &std::io::Error) -> String {
    match e.raw_os_error() {
        Some(libc::ECONNREFUSED) => "ConnectionRefused".into(),
        Some(libc::ECONNRESET) => "ConnectionResetByPeer".into(),
        Some(libc::ENETUNREACH) => "NetworkUnreachable".into(),
        Some(libc::EHOSTUNREACH) => "HostUnreachable".into(),
        Some(libc::EISDIR) => "IsDir".into(),
        Some(libc::ENOTDIR) => "NotDir".into(),
        Some(libc::ENOTEMPTY) => "DirNotEmpty".into(),
        Some(libc::ENOSPC) => "NoSpaceLeft".into(),
        _ => format!("{:?}", e.kind()),
    }
}
