//! Standard input and output off the main thread (call kinds 10 and 11; DESIGN.md R16).
//!
//! - **stdin**: a reader thread (started by the first `read_line!`) reads ahead into a
//!   bounded queue of lines (`MAX_LINES` or `MAX_BYTES`; at the limit it stops reading).
//!   `read_line` never waits: it gives a queued line, the end, or nothing (the task then
//!   registers its waiter, which gets a `ready` completion when a line or the end
//!   arrives). A canceled `read_line!` loses nothing. Lines come without their line end
//!   (`\n` or `\r\n`); a last line without `\n` still counts.
//! - **stdout and stderr** (`--boink-run` and the window): `print` appends the text and `\n`
//!   to one queue, so lines of both streams keep their order, and the writer thread writes
//!   them; a blocked pipe stalls only that thread. `stop` gives it until the deadline to
//!   finish (R17). The script drivers print synchronously (their own output is on stdout).

use super::{post, status};
use crate::completion::{Queue, Waiter};
use std::collections::VecDeque;
use std::io::{BufRead, Write};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::Instant;

pub const MAX_LINES: usize = 1024;
pub const MAX_BYTES: usize = 1 << 20;

#[derive(Default)]
struct In {
    lines: VecDeque<Vec<u8>>,
    bytes: usize,
    eof: bool,
    started: bool,
    waiter: Option<Waiter>,
    q: Option<Queue>,
}

struct Reader {
    st: Mutex<In>,
    room: Condvar,
}

static READER: Reader = Reader { st: Mutex::new(In { lines: VecDeque::new(), bytes: 0, eof: false, started: false, waiter: None, q: None }), room: Condvar::new() };

fn rd() -> MutexGuard<'static, In> {
    READER.st.lock().unwrap_or_else(|e| e.into_inner())
}

pub enum Line {
    Line(Vec<u8>),
    Eof,
    Empty,
}

fn start_reader() {
    let mut st = rd();
    if st.started {
        return;
    }
    st.started = true;
    st.q = Some(super::queue());
    drop(st);
    // Not joined: it may stay blocked in a read of an open terminal. It ends at the
    // end of the input.
    let t = std::thread::Builder::new().name("boink-stdin".into()).stack_size(256 << 10).spawn(|| {
        let stdin = std::io::stdin();
        let mut lock = stdin.lock();
        loop {
            {
                let mut st = rd();
                while st.lines.len() >= MAX_LINES || st.bytes >= MAX_BYTES {
                    st = READER.room.wait(st).unwrap_or_else(|e| e.into_inner());
                }
            }
            let mut l = Vec::new();
            let n = lock.read_until(b'\n', &mut l).unwrap_or(0);
            let mut st = rd();
            if n == 0 {
                st.eof = true;
            } else {
                if l.last() == Some(&b'\n') {
                    l.pop();
                    if l.last() == Some(&b'\r') {
                        l.pop();
                    }
                }
                st.bytes += l.len();
                st.lines.push_back(l);
            }
            if let (Some(w), Some(q)) = (st.waiter.take(), st.q.clone()) {
                post(&q, w, status::OK, 0, Vec::new(), Vec::new());
            }
            if n == 0 {
                return;
            }
        }
    });
    if let Err(e) = t {
        crate::roc::fatal(&format!("hostio: cannot start the stdin thread: {e}"));
    }
}

/// Kind 10's check.
pub fn read_line() -> Line {
    start_reader();
    let mut st = rd();
    if let Some(l) = st.lines.pop_front() {
        st.bytes -= l.len();
        READER.room.notify_one();
        return Line::Line(l);
    }
    if st.eof { Line::Eof } else { Line::Empty }
}

pub fn arm(w: Waiter) -> bool {
    let mut st = rd();
    if !st.lines.is_empty() || st.eof {
        return false;
    }
    st.waiter = Some(w);
    true
}

pub fn disarm(w: Waiter) {
    let mut st = rd();
    if st.waiter == Some(w) {
        st.waiter = None;
    }
}

// ---------------------------------------------------------------- the writer

#[derive(Default)]
struct Out {
    chunks: VecDeque<(bool, Vec<u8>)>,
    bytes: usize,
    warned: bool,
    stop: bool,
    busy: bool,
}

struct Writer {
    st: Mutex<Out>,
    cv: Condvar,
}

static WRITER: Mutex<Option<(Arc<Writer>, std::thread::JoinHandle<()>)>> = Mutex::new(None);

fn writer() -> Arc<Writer> {
    let mut g = WRITER.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((w, _)) = g.as_ref() {
        return w.clone();
    }
    let w = Arc::new(Writer { st: Mutex::new(Out::default()), cv: Condvar::new() });
    let w2 = w.clone();
    let t = std::thread::Builder::new()
        .name("boink-stdout".into())
        .stack_size(256 << 10)
        .spawn(move || {
            loop {
                let batch: Vec<(bool, Vec<u8>)> = {
                    let mut st = w2.st.lock().unwrap_or_else(|e| e.into_inner());
                    while st.chunks.is_empty() && !st.stop {
                        st = w2.cv.wait(st).unwrap_or_else(|e| e.into_inner());
                    }
                    if st.chunks.is_empty() && st.stop {
                        return;
                    }
                    st.bytes = 0;
                    st.busy = true;
                    st.chunks.drain(..).collect()
                };
                {
                    let mut o = std::io::stdout().lock();
                    let mut e = std::io::stderr().lock();
                    for (err, b) in batch {
                        if err {
                            let _ = o.flush();
                            let _ = e.write_all(&b);
                        } else {
                            let _ = o.write_all(&b);
                        }
                    }
                    let _ = o.flush();
                }
                let mut st = w2.st.lock().unwrap_or_else(|e| e.into_inner());
                st.busy = false;
                w2.cv.notify_all();
            }
        })
        .unwrap_or_else(|e| crate::roc::fatal(&format!("hostio: cannot start the stdout thread: {e}")));
    *g = Some((w.clone(), t));
    w
}

/// Kind 11 through the writer thread: `text` and a line end, never waits.
pub fn print(stderr: bool, text: &str) {
    let w = writer();
    let mut st = w.st.lock().unwrap_or_else(|e| e.into_inner());
    let mut b = Vec::with_capacity(text.len() + 1);
    b.extend_from_slice(text.as_bytes());
    b.push(b'\n');
    st.bytes += b.len();
    if st.bytes > 16 << 20 && !st.warned {
        st.warned = true;
        eprintln!("[host] more than 16 MiB of output queued (is the reader of standard output gone?)");
    }
    st.chunks.push_back((stderr, b));
    drop(st);
    w.cv.notify_all();
}

/// Wait until the queued output is written (at most until `until`), then end the writer.
pub fn stop(until: Instant) {
    let Some((w, t)) = WRITER.lock().unwrap_or_else(|e| e.into_inner()).take() else { return };
    let mut st = w.st.lock().unwrap_or_else(|e| e.into_inner());
    st.stop = true;
    w.cv.notify_all();
    while (!st.chunks.is_empty() || st.busy) && Instant::now() < until {
        let left = until.saturating_duration_since(Instant::now());
        st = w.cv.wait_timeout(st, left).unwrap_or_else(|e| e.into_inner()).0;
    }
    let done = st.chunks.is_empty() && !st.busy;
    drop(st);
    if done {
        let _ = t.join();
    }
}

/// Flush what is queued (the window loop's exit, before the process ends).
pub fn flush(until: Instant) {
    stop(until);
}
