//! Child processes on std alone (milestone M7): the `procs` module on Windows, and
//! unit-tested on Linux (`cargo test`, `procs_portable::tests`). The kinds and their
//! answers are those of `procs.rs` (call kinds 50 to 56); what differs is how a child is
//! watched and stopped:
//!
//! - No poll on pipes: one thread per pipe (stdout, stderr, stdin) and a monitor that
//!   checks the child every `TICK`. Stdout of a spawned child is still bounded by
//!   `PROC_BUFFER` (the reader waits while the buffer is full).
//! - No process groups or signals: a cancel, `kill` (56) and the end of the scope
//!   terminate the child itself (`Child::kill`, TerminateProcess on Windows) at once, no
//!   grace period; grandchildren of a `cmd /c` are not reached (a job object would be).
//!   The exit code of a terminated child is what the OS gives (1 on Windows).

use super::{Cancel, post, status};
use crate::completion::{Queue, Waiter};
use std::collections::HashMap;
use std::io::{ErrorKind, Read, Write};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::Duration;

/// Default bound of `run`'s output (`num` 0), stdout and stderr together.
pub const RUN_MAX: u64 = 16 << 20;
/// Buffered stdout of a spawned child before the reader stops reading.
pub const PROC_BUFFER: usize = 1 << 20;
/// How often the monitors look at a child and at a cancel.
pub const TICK: Duration = Duration::from_millis(10);

pub type Answer = (u16, u64, Vec<u8>, Vec<u8>);

/// `cwd\0program\0args...` of kinds 50 and 51.
pub fn command(text: &str) -> Result<(String, Vec<String>), Answer> {
    let f: Vec<String> = text.split('\0').map(String::from).collect();
    if f.len() < 2 || f[1].is_empty() {
        return Err((status::NOT_FOUND, 0, Vec::new(), Vec::new()));
    }
    Ok((f[0].clone(), f[1..].to_vec()))
}

pub(super) fn spawn_err(program: &str, e: &std::io::Error) -> Answer {
    match e.kind() {
        ErrorKind::NotFound => (status::NOT_FOUND, 0, program.as_bytes().to_vec(), Vec::new()),
        ErrorKind::PermissionDenied => (status::DENIED, 0, program.as_bytes().to_vec(), Vec::new()),
        _ => (status::FAILED, 0, super::kind_name(e).into_bytes(), Vec::new()),
    }
}

pub(super) fn exit_code(st: std::process::ExitStatus) -> i32 {
    #[cfg(unix)]
    {
        use std::os::unix::process::ExitStatusExt;
        st.code().unwrap_or_else(|| 128 + st.signal().unwrap_or(0))
    }
    #[cfg(not(unix))]
    {
        st.code().unwrap_or(-1)
    }
}

fn reader(mut r: impl Read + Send + 'static, tag: u8, tx: mpsc::Sender<(u8, Option<Vec<u8>>)>) {
    std::thread::spawn(move || {
        let mut buf = vec![0u8; 64 << 10];
        loop {
            match r.read(&mut buf) {
                Ok(0) => break,
                Ok(n) => {
                    if tx.send((tag, Some(buf[..n].to_vec()))).is_err() {
                        return;
                    }
                }
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                Err(_) => break,
            }
        }
        let _ = tx.send((tag, None));
    });
}

// ---------------------------------------------------------------- run

/// Kind 50: run a child to its end; the completion goes to `w`.
pub fn submit_run(w: Waiter, cwd: String, argv: Vec<String>, stdin: Vec<u8>, max: u64) -> Arc<Cancel> {
    let c = Cancel::new();
    let cc = c.clone();
    let q = super::queue();
    super::submit(move || {
        let (st, num, text, body) = if cc.is_canceled() { (status::CANCELED, 0, Vec::new(), Vec::new()) } else { run(&cwd, &argv, stdin, if max == 0 { RUN_MAX } else { max }, &cc) };
        post(&q, w, st, num, text, body);
    });
    c
}

pub fn run(cwd: &str, argv: &[String], stdin: Vec<u8>, max: u64, c: &Cancel) -> Answer {
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..]).stdin(if stdin.is_empty() { Stdio::null() } else { Stdio::piped() }).stdout(Stdio::piped()).stderr(Stdio::piped());
    if !cwd.is_empty() {
        cmd.current_dir(cwd);
    }
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut cmd, crate::console::child_flags());
    let mut child = match cmd.spawn() {
        Ok(ch) => ch,
        Err(e) => return spawn_err(&argv[0], &e),
    };
    let (tx, rx) = mpsc::channel();
    if let Some(p) = child.stdout.take() {
        reader(p, b'o', tx.clone());
    }
    if let Some(p) = child.stderr.take() {
        reader(p, b'e', tx.clone());
    }
    drop(tx);
    if let Some(mut p) = child.stdin.take() {
        std::thread::spawn(move || {
            let _ = p.write_all(&stdin);
        });
    }
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let mut open = 2;
    let mut too_large = false;
    let mut killed = false;
    while open > 0 {
        if (c.is_canceled() || too_large) && !killed {
            let _ = child.kill();
            killed = true;
        }
        match rx.recv_timeout(TICK) {
            Ok((tag, Some(bytes))) => {
                if tag == b'o' {
                    out.extend_from_slice(&bytes);
                } else {
                    err.extend_from_slice(&bytes);
                }
                if (out.len() + err.len()) as u64 > max {
                    too_large = true;
                }
            }
            Ok((_, None)) => open -= 1,
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
    }
    let st = loop {
        if (c.is_canceled() || too_large) && !killed {
            let _ = child.kill();
            killed = true;
        }
        match child.try_wait() {
            Ok(Some(st)) => break Some(st),
            Ok(None) => std::thread::sleep(TICK),
            Err(_) => break None,
        }
    };
    c.clear();
    if c.is_canceled() {
        return (status::CANCELED, 0, Vec::new(), Vec::new());
    }
    if too_large {
        return (status::TOO_LARGE, max, Vec::new(), Vec::new());
    }
    let code = st.map(exit_code).unwrap_or(-1);
    let num = (code as u32 as u64) | ((out.len() as u64) << 32);
    out.extend_from_slice(&err);
    (status::OK, num, Vec::new(), out)
}

// ---------------------------------------------------------------- spawn

#[derive(Default)]
struct PShared {
    /// Stdout bytes not yet given as lines.
    buf: Vec<u8>,
    eof: bool,
    exited: Option<i32>,
    stdin: Vec<u8>,
    close_stdin: bool,
    stdin_closed: bool,
    waiters: Vec<Waiter>,
    /// The ended scope (`release_join`): only the exit wakes it, the end of the output can come before.
    joiner: Option<Waiter>,
    released: bool,
    kill: bool,
}

struct Proc {
    sh: Mutex<PShared>,
    /// Wakes the reader (room in the buffer), the writer (bytes or close) and the monitor.
    cv: Condvar,
    q: Queue,
}

impl Proc {
    fn lock(&self) -> MutexGuard<'_, PShared> {
        self.sh.lock().unwrap_or_else(|e| e.into_inner())
    }
    fn notify(&self, sh: &mut PShared) {
        for w in sh.waiters.drain(..) {
            post(&self.q, w, status::OK, 0, Vec::new(), Vec::new());
        }
    }
    /// The child was reaped.
    fn ended(&self, sh: &mut PShared, code: i32) {
        sh.exited = Some(code);
        sh.waiters.extend(sh.joiner.take());
        self.notify(sh);
    }
    fn wait<'a>(&self, g: MutexGuard<'a, PShared>) -> MutexGuard<'a, PShared> {
        self.cv.wait_timeout(g, TICK * 10).map(|(g, _)| g).unwrap_or_else(|e| e.into_inner().0)
    }
}

static NEXT: AtomicU64 = AtomicU64::new(1);
static PROCS: Mutex<Option<HashMap<u64, Arc<Proc>>>> = Mutex::new(None);

fn procs() -> MutexGuard<'static, Option<HashMap<u64, Arc<Proc>>>> {
    PROCS.lock().unwrap_or_else(|e| e.into_inner())
}

fn get(id: u64) -> Option<Arc<Proc>> {
    procs().as_ref().and_then(|m| m.get(&id).cloned())
}

/// Kind 51: start a child; its id.
pub fn spawn(cwd: &str, argv: &[String]) -> Result<u64, Answer> {
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..]).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::inherit());
    if !cwd.is_empty() {
        cmd.current_dir(cwd);
    }
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut cmd, crate::console::child_flags());
    let mut child = cmd.spawn().map_err(|e| spawn_err(&argv[0], &e))?;
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let p = Arc::new(Proc { sh: Mutex::new(PShared::default()), cv: Condvar::new(), q: super::queue() });
    procs().get_or_insert_with(HashMap::new).insert(id, p.clone());
    if let Some(mut out) = child.stdout.take() {
        let p = p.clone();
        super::spawn_thread(&format!("boink-proc-{id}-out"), move || {
            let mut buf = vec![0u8; 64 << 10];
            loop {
                {
                    let mut sh = p.lock();
                    while sh.buf.len() >= PROC_BUFFER && !sh.released {
                        sh = p.wait(sh);
                    }
                    if sh.released {
                        return;
                    }
                }
                match out.read(&mut buf) {
                    Ok(n) if n > 0 => {
                        let mut sh = p.lock();
                        sh.buf.extend_from_slice(&buf[..n]);
                        p.notify(&mut sh);
                    }
                    Err(e) if e.kind() == ErrorKind::Interrupted => {}
                    _ => {
                        let mut sh = p.lock();
                        sh.eof = true;
                        p.notify(&mut sh);
                        return;
                    }
                }
            }
        });
    }
    if let Some(mut inp) = child.stdin.take() {
        let p = p.clone();
        super::spawn_thread(&format!("boink-proc-{id}-in"), move || {
            loop {
                let bytes = {
                    let mut sh = p.lock();
                    while sh.stdin.is_empty() && !sh.close_stdin && !sh.released && sh.exited.is_none() {
                        sh = p.wait(sh);
                    }
                    if sh.stdin.is_empty() {
                        sh.stdin_closed = true;
                        return; // closed, released or exited: drop the pipe
                    }
                    std::mem::take(&mut sh.stdin)
                };
                if inp.write_all(&bytes).is_err() {
                    let mut sh = p.lock();
                    sh.stdin.clear();
                    sh.stdin_closed = true;
                    return;
                }
            }
        });
    }
    let pm = p.clone();
    super::spawn_thread(&format!("boink-proc-{id}"), move || {
        loop {
            let kill = pm.lock().kill;
            if kill {
                let _ = child.kill();
            }
            if let Ok(Some(st)) = child.try_wait() {
                let mut sh = pm.lock();
                pm.ended(&mut sh, exit_code(st));
                pm.cv.notify_all();
                return;
            }
            let sh = pm.lock();
            drop(pm.wait(sh));
        }
    });
    Ok(id)
}

pub enum Line {
    Line(Vec<u8>),
    Eof,
    Empty,
}

/// Kind 52's check: the next line, the end of the output, or nothing yet.
pub fn read_line(id: u64) -> Line {
    let Some(p) = get(id) else { return Line::Eof };
    let mut sh = p.lock();
    if let Some(k) = sh.buf.iter().position(|&b| b == b'\n') {
        let mut l: Vec<u8> = sh.buf.drain(..=k).collect();
        l.pop();
        drop(sh);
        p.cv.notify_all();
        return Line::Line(l);
    }
    if sh.eof {
        if sh.buf.is_empty() {
            return Line::Eof;
        }
        return Line::Line(std::mem::take(&mut sh.buf));
    }
    Line::Empty
}

/// Kind 55's check: the exit code, or None while it runs; Err when the id is gone.
pub fn exit_of(id: u64) -> Result<Option<i32>, ()> {
    let Some(p) = get(id) else { return Err(()) };
    let sh = p.lock();
    Ok(sh.exited)
}

/// Register a waiter for kind 52 (`line`) or 55; false when the answer is there already.
pub fn arm(id: u64, line: bool, w: Waiter) -> bool {
    let Some(p) = get(id) else { return false };
    let mut sh = p.lock();
    let ready = if line { sh.eof || sh.buf.contains(&b'\n') } else { sh.exited.is_some() };
    if ready {
        return false;
    }
    sh.waiters.push(w);
    true
}

pub fn disarm(id: u64, w: Waiter) {
    if let Some(p) = get(id) {
        p.lock().waiters.retain(|x| *x != w);
    }
}

/// Kind 53: queue bytes for stdin; false when it is closed or the child is gone.
pub fn write(id: u64, bytes: &[u8]) -> bool {
    let Some(p) = get(id) else { return false };
    let mut sh = p.lock();
    if sh.close_stdin || sh.stdin_closed || sh.exited.is_some() {
        return false;
    }
    sh.stdin.extend_from_slice(bytes);
    drop(sh);
    p.cv.notify_all();
    true
}

/// Kind 54.
pub fn close_stdin(id: u64) -> bool {
    let Some(p) = get(id) else { return false };
    p.lock().close_stdin = true;
    p.cv.notify_all();
    true
}

/// Kind 56: terminate it.
pub fn kill(id: u64) -> bool {
    let Some(p) = get(id) else { return false };
    p.lock().kill = true;
    p.cv.notify_all();
    true
}

/// The scope that spawned it ended: terminate it; the id is gone.
pub fn release(id: u64) {
    let Some(p) = procs().as_mut().and_then(|m| m.remove(&id)) else { return };
    let mut sh = p.lock();
    sh.released = true;
    if sh.exited.is_none() {
        sh.kill = true;
    }
    p.notify(&mut sh);
    drop(sh);
    p.cv.notify_all();
}

/// `release`, then `w` gets a completion when the child has exited; false when it
/// already had (nothing will come).
pub fn release_join(id: u64, w: Waiter) -> bool {
    let Some(p) = get(id) else { return false };
    release(id);
    let mut sh = p.lock();
    if sh.exited.is_some() {
        return false;
    }
    sh.joiner = Some(w);
    true
}

/// R17: every child left is killed.
pub fn stop_all() {
    let all: Vec<(u64, Arc<Proc>)> = procs().take().map(|m| m.into_iter().collect()).unwrap_or_default();
    for (_, p) in all {
        let mut sh = p.lock();
        sh.released = true;
        if sh.exited.is_none() {
            sh.kill = true;
        }
        drop(sh);
        p.cv.notify_all();
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::time::Instant;

    fn argv(a: &[&str]) -> Vec<String> {
        a.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn a_scope_waits_for_the_exit_not_for_the_end_of_the_output() {
        let q = Queue::new(crate::completion::Waker::headless());
        let p = Arc::new(Proc { sh: Mutex::new(PShared::default()), cv: Condvar::new(), q: q.clone() });
        procs().get_or_insert_with(HashMap::new).insert(u64::MAX, p.clone());
        assert!(release_join(u64::MAX, Waiter { task: 7, seq: 1 }));
        p.notify(&mut p.lock()); // the end of its output
        assert!(!q.has_items());
        p.ended(&mut p.lock(), 0);
        assert_eq!(q.drain().iter().map(|c| c.task).collect::<Vec<_>>(), [7]);
    }

    #[test]
    fn runs_with_stdin_and_both_outputs() {
        let c = Cancel::new();
        let (st, num, _, body) = run("", &argv(&["sh", "-c", "cat; echo err >&2; exit 3"]), b"in put".to_vec(), RUN_MAX, &c);
        assert_eq!(st, 200);
        assert_eq!(num as u32, 3);
        let n = (num >> 32) as usize;
        assert_eq!(&body[..n], b"in put");
        assert_eq!(&body[n..], b"err\n");
        assert_eq!(run("", &argv(&["yes"]), vec![], 1000, &c).0, status::TOO_LARGE);
        assert_eq!(run("", &argv(&["no-such-program-boink"]), vec![], 0, &c).0, status::NOT_FOUND);
    }

    #[test]
    fn a_cancel_kills_the_child() {
        let c = Cancel::new();
        let c2 = c.clone();
        let t = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(100));
            c2.cancel();
        });
        let t0 = Instant::now();
        assert_eq!(run("", &argv(&["sh", "-c", "exec sleep 30"]), vec![], 0, &c).0, status::CANCELED);
        assert!(t0.elapsed() < Duration::from_secs(3));
        t.join().unwrap();
    }
}
