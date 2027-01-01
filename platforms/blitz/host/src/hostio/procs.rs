//! Child processes (`Process.*`, call kinds 50 to 56; DESIGN.md 5.3 "Batch 3C").
//!
//! - **`run`** (50): a pool job. The child gets the job's bytes on stdin (none: /dev/null),
//!   its stdout and stderr are captured, bounded by `max` together (more: the child is
//!   killed, status 8). A cancel kills it: SIGTERM to its process group, SIGKILL after
//!   2 s, then it is reaped; the canceled task waits for that completion (`tasks.rs`
//!   `io_wait_join`, Q10). Every child runs in its own process group (`sh -c`
//!   grandchildren die with it) and gets only fds 0, 1, 2 (std opens everything else
//!   close-on-exec).
//! - **`Proc`** (51, `spawn!`): a pump thread keeps the pipes and a pidfd: stdout bytes are
//!   buffered (at most `PROC_BUFFER`; then the pump stops reading, so a fast child blocks
//!   instead of growing memory), queued stdin bytes go out as the child takes them, the
//!   exit is noticed on the pidfd. `read_line` (52) and `wait` (55) are receive-type waits:
//!   with nothing to give, the waiter is kept and the pump posts `ready` when there is, so
//!   a canceled read loses nothing. `release` (the scope ended) kills it as a canceled
//!   `run` does; stderr goes to the app's.
//!
//! Unix (milestone M7): the wakeups are `os::Wake` (an eventfd on Linux, a pipe on macOS);
//! macOS has no pidfd, so the exit is noticed by `try_wait` every few ms (the code path
//! Linux takes on kernels before 5.3). Windows has its own module (`procs_portable.rs`).

use super::{Cancel, post, status};
use crate::completion::{Queue, Waiter};
use std::collections::HashMap;
use std::io::{ErrorKind, Read, Write};
use super::os::Wake;
#[cfg(target_os = "linux")]
use std::os::fd::FromRawFd;
use std::os::fd::{AsRawFd, OwnedFd, RawFd};
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

/// Default bound of `run`'s output (`num` 0), stdout and stderr together.
pub const RUN_MAX: u64 = 16 << 20;
/// Buffered stdout of a spawned child before the pump stops reading.
pub const PROC_BUFFER: usize = 1 << 20;
/// SIGTERM, then SIGKILL after this.
pub const KILL_GRACE: Duration = Duration::from_secs(2);

pub type Answer = (u16, u64, Vec<u8>, Vec<u8>);

fn nonblock(fd: RawFd) {
    unsafe {
        let fl = libc::fcntl(fd, libc::F_GETFL);
        libc::fcntl(fd, libc::F_SETFL, fl | libc::O_NONBLOCK);
    }
}

fn signal_group(pid: u32, sig: i32) {
    unsafe { libc::kill(-(pid as i32), sig) };
}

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

/// A pollable fd that becomes readable when process `pid` exits (Linux 5.3+).
#[cfg(target_os = "linux")]
pub(super) fn pidfd_of(pid: u32) -> Option<OwnedFd> {
    let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, pid as libc::c_int, 0) } as RawFd;
    if fd >= 0 { Some(unsafe { OwnedFd::from_raw_fd(fd) }) } else { None }
}

/// No pidfd outside Linux: the callers poll `try_wait`.
#[cfg(not(target_os = "linux"))]
pub(super) fn pidfd_of(_pid: u32) -> Option<OwnedFd> {
    None
}

pub(super) fn exit_code(st: std::process::ExitStatus) -> i32 {
    st.code().unwrap_or_else(|| 128 + st.signal().unwrap_or(0))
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
    cmd.args(&argv[1..]).stdin(if stdin.is_empty() { Stdio::null() } else { Stdio::piped() }).stdout(Stdio::piped()).stderr(Stdio::piped()).process_group(0);
    if !cwd.is_empty() {
        cmd.current_dir(cwd);
    }
    let mut child = match cmd.spawn() {
        Ok(ch) => ch,
        Err(e) => return spawn_err(&argv[0], &e),
    };
    let pid = child.id();
    let wake = Arc::new(Wake::new());
    let wfd = wake.fd();
    let w2 = wake.clone();
    c.on_cancel(move || {
        signal_group(pid, libc::SIGTERM);
        w2.poke();
    });
    let mut out_pipe = child.stdout.take();
    let mut err_pipe = child.stderr.take();
    let mut in_pipe = child.stdin.take();
    for fd in [out_pipe.as_ref().map(|p| p.as_raw_fd()), err_pipe.as_ref().map(|p| p.as_raw_fd()), in_pipe.as_ref().map(|p| p.as_raw_fd())].into_iter().flatten() {
        nonblock(fd);
    }
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let mut written = 0usize;
    let mut too_large = false;
    let mut term_at: Option<Instant> = None;
    let mut buf = vec![0u8; 64 << 10];
    while out_pipe.is_some() || err_pipe.is_some() {
        if c.is_canceled() && term_at.is_none() {
            signal_group(pid, libc::SIGTERM);
            term_at = Some(Instant::now());
        }
        if let Some(t) = term_at {
            if t.elapsed() >= KILL_GRACE {
                signal_group(pid, libc::SIGKILL);
            }
        }
        let mut fds: Vec<libc::pollfd> = Vec::new();
        let mut who: Vec<u8> = Vec::new();
        if let Some(p) = &out_pipe {
            fds.push(libc::pollfd { fd: p.as_raw_fd(), events: libc::POLLIN, revents: 0 });
            who.push(b'o');
        }
        if let Some(p) = &err_pipe {
            fds.push(libc::pollfd { fd: p.as_raw_fd(), events: libc::POLLIN, revents: 0 });
            who.push(b'e');
        }
        if let Some(p) = &in_pipe {
            fds.push(libc::pollfd { fd: p.as_raw_fd(), events: libc::POLLOUT, revents: 0 });
            who.push(b'i');
        }
        fds.push(libc::pollfd { fd: wfd, events: libc::POLLIN, revents: 0 });
        who.push(b'w');
        let ms = match term_at {
            Some(t) => KILL_GRACE.saturating_sub(t.elapsed()).as_millis() as i32 + 1,
            None => -1,
        };
        unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, ms) };
        for (k, f) in fds.iter().enumerate() {
            if f.revents == 0 {
                continue;
            }
            match who[k] {
                b'o' | b'e' => {
                    let (pipe, dst): (&mut dyn Read, &mut Vec<u8>) = if who[k] == b'o' { (out_pipe.as_mut().unwrap(), &mut out) } else { (err_pipe.as_mut().unwrap(), &mut err) };
                    match pipe.read(&mut buf) {
                        Ok(0) => {
                            if who[k] == b'o' {
                                out_pipe = None;
                            } else {
                                err_pipe = None;
                            }
                        }
                        Ok(n) => {
                            dst.extend_from_slice(&buf[..n]);
                            if (out.len() + err.len()) as u64 > max && !too_large {
                                too_large = true;
                                signal_group(pid, libc::SIGKILL);
                            }
                        }
                        Err(e) if e.kind() == ErrorKind::WouldBlock || e.kind() == ErrorKind::Interrupted => {}
                        Err(_) => {
                            if who[k] == b'o' {
                                out_pipe = None;
                            } else {
                                err_pipe = None;
                            }
                        }
                    }
                }
                b'i' => {
                    let p = in_pipe.as_mut().unwrap();
                    match p.write(&stdin[written..]) {
                        Ok(n) => {
                            written += n;
                            if written >= stdin.len() {
                                in_pipe = None;
                            }
                        }
                        Err(e) if e.kind() == ErrorKind::WouldBlock || e.kind() == ErrorKind::Interrupted => {}
                        Err(_) => in_pipe = None,
                    }
                }
                _ => wake.drain(),
            }
        }
    }
    drop(in_pipe);
    // Both outputs closed: the child ended, or it closed them; a canceled one is killed.
    // Reaped as soon as it exits (its pidfd), so a canceled child is gone, not a zombie,
    // by the time the app could look for it.
    let pidfd = pidfd_of(pid);
    let st = loop {
        match child.try_wait() {
            Ok(Some(st)) => break Some(st),
            Ok(None) => {}
            Err(_) => break None,
        }
        if c.is_canceled() || too_large {
            match term_at {
                None => {
                    signal_group(pid, libc::SIGTERM);
                    term_at = Some(Instant::now());
                }
                Some(t) if t.elapsed() >= KILL_GRACE => signal_group(pid, libc::SIGKILL),
                _ => {}
            }
        }
        match &pidfd {
            Some(fd) => {
                let ms = match term_at {
                    Some(t) => KILL_GRACE.saturating_sub(t.elapsed()).as_millis() as i32 + 1,
                    None => 100,
                };
                let mut fds = [libc::pollfd { fd: fd.as_raw_fd(), events: libc::POLLIN, revents: 0 }, libc::pollfd { fd: wfd, events: libc::POLLIN, revents: 0 }];
                unsafe { libc::poll(fds.as_mut_ptr(), 2, ms) };
                if fds[1].revents != 0 {
                    wake.drain();
                }
            }
            None => std::thread::sleep(Duration::from_millis(1)),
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
    term_at: Option<Instant>,
}

struct Proc {
    pid: u32,
    sh: Mutex<PShared>,
    wake: Wake,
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
}

static NEXT: AtomicU64 = AtomicU64::new(1);
static PROCS: Mutex<Option<HashMap<u64, Arc<Proc>>>> = Mutex::new(None);

fn procs() -> MutexGuard<'static, Option<HashMap<u64, Arc<Proc>>>> {
    PROCS.lock().unwrap_or_else(|e| e.into_inner())
}

fn get(id: u64) -> Option<Arc<Proc>> {
    procs().as_ref().and_then(|m| m.get(&id).cloned())
}

/// Kind 51: start a child; its id (a small number, tagged by the task layer).
pub fn spawn(cwd: &str, argv: &[String]) -> Result<u64, Answer> {
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..]).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::inherit()).process_group(0);
    if !cwd.is_empty() {
        cmd.current_dir(cwd);
    }
    let child = cmd.spawn().map_err(|e| spawn_err(&argv[0], &e))?;
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let p = Arc::new(Proc { pid: child.id(), sh: Mutex::new(PShared::default()), wake: Wake::new(), q: super::queue() });
    procs().get_or_insert_with(HashMap::new).insert(id, p.clone());
    super::spawn_thread(&format!("boink-proc-{id}"), move || pump(p, child));
    Ok(id)
}

fn pump(p: Arc<Proc>, mut child: Child) {
    let pidfd = pidfd_of(p.pid);
    let mut out = child.stdout.take();
    let mut inp = child.stdin.take();
    for fd in [out.as_ref().map(|x| x.as_raw_fd()), inp.as_ref().map(|x| x.as_raw_fd())].into_iter().flatten() {
        nonblock(fd);
    }
    let mut buf = vec![0u8; 64 << 10];
    loop {
        let (want_out, want_in, term_at, released) = {
            let mut sh = p.lock();
            if sh.close_stdin && sh.stdin.is_empty() && !sh.stdin_closed {
                sh.stdin_closed = true;
                inp = None;
            }
            (out.is_some() && sh.buf.len() < PROC_BUFFER, inp.is_some() && !sh.stdin.is_empty(), sh.term_at, sh.released)
        };
        if let Some(t) = term_at {
            if t.elapsed() >= KILL_GRACE {
                signal_group(p.pid, libc::SIGKILL);
            }
        }
        // The exit.
        if p.lock().exited.is_none() {
            if let Ok(Some(st)) = child.try_wait() {
                let mut sh = p.lock();
                p.ended(&mut sh, exit_code(st));
            }
        }
        {
            let sh = p.lock();
            if sh.exited.is_some() && (out.is_none() || released) {
                return;
            }
        }
        let mut fds: Vec<libc::pollfd> = Vec::new();
        let mut who: Vec<u8> = Vec::new();
        if want_out {
            fds.push(libc::pollfd { fd: out.as_ref().unwrap().as_raw_fd(), events: libc::POLLIN, revents: 0 });
            who.push(b'o');
        }
        if want_in {
            fds.push(libc::pollfd { fd: inp.as_ref().unwrap().as_raw_fd(), events: libc::POLLOUT, revents: 0 });
            who.push(b'i');
        }
        fds.push(libc::pollfd { fd: p.wake.fd(), events: libc::POLLIN, revents: 0 });
        who.push(b'w');
        if let Some(fd) = &pidfd {
            if p.lock().exited.is_none() {
                fds.push(libc::pollfd { fd: fd.as_raw_fd(), events: libc::POLLIN, revents: 0 });
                who.push(b'p');
            }
        }
        let mut ms: i32 = if pidfd.is_none() { 20 } else { -1 };
        if let Some(t) = term_at {
            ms = KILL_GRACE.saturating_sub(t.elapsed()).as_millis() as i32 + 1;
        }
        unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, ms) };
        for (k, f) in fds.iter().enumerate() {
            if f.revents == 0 {
                continue;
            }
            match who[k] {
                b'o' => {
                    let r = out.as_mut().unwrap().read(&mut buf);
                    match r {
                        Ok(n) if n > 0 => {
                            let mut sh = p.lock();
                            sh.buf.extend_from_slice(&buf[..n]);
                            p.notify(&mut sh);
                        }
                        Err(e) if e.kind() == ErrorKind::WouldBlock || e.kind() == ErrorKind::Interrupted => {}
                        _ => {
                            // The end of its output (or a broken pipe): no more lines.
                            out = None;
                            let mut sh = p.lock();
                            sh.eof = true;
                            p.notify(&mut sh);
                        }
                    }
                }
                b'i' => {
                    let mut sh = p.lock();
                    let r = inp.as_mut().unwrap().write(&sh.stdin);
                    match r {
                        Ok(n) => {
                            sh.stdin.drain(..n);
                        }
                        Err(e) if e.kind() == ErrorKind::WouldBlock || e.kind() == ErrorKind::Interrupted => {}
                        Err(_) => {
                            sh.stdin.clear();
                            sh.stdin_closed = true;
                            drop(sh);
                            inp = None;
                        }
                    }
                }
                b'w' => p.wake.drain(),
                _ => {}
            }
        }
    }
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
        p.wake.poke();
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
    p.wake.poke();
    true
}

/// Kind 54.
pub fn close_stdin(id: u64) -> bool {
    let Some(p) = get(id) else { return false };
    p.lock().close_stdin = true;
    p.wake.poke();
    true
}

/// Kind 56: SIGTERM to its process group.
pub fn kill(id: u64) -> bool {
    let Some(p) = get(id) else { return false };
    signal_group(p.pid, libc::SIGTERM);
    true
}

/// The scope that spawned it ended: SIGTERM, SIGKILL after 2 s; the id is gone.
pub fn release(id: u64) {
    let Some(p) = procs().as_mut().and_then(|m| m.remove(&id)) else { return };
    let mut sh = p.lock();
    sh.released = true;
    if sh.exited.is_none() {
        signal_group(p.pid, libc::SIGTERM);
        sh.term_at = Some(Instant::now());
    }
    p.notify(&mut sh);
    drop(sh);
    p.wake.poke();
}

/// `release`, then `w` gets a completion when the child has been reaped; false when it
/// already was (nothing will come).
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
            signal_group(p.pid, libc::SIGKILL);
        }
        drop(sh);
        p.wake.poke();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_scope_waits_for_the_exit_not_for_the_end_of_the_output() {
        // Over the highest pid of Linux, so `release` signals no program.
        const GONE: u32 = i32::MAX as u32;
        let q = Queue::new(crate::completion::Waker::headless());
        let p = Arc::new(Proc { pid: GONE, sh: Mutex::new(PShared::default()), wake: Wake::new(), q: q.clone() });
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
        let argv: Vec<String> = ["sh", "-c", "cat; echo err >&2; exit 3"].iter().map(|s| s.to_string()).collect();
        let (st, num, _, body) = run("", &argv, b"in put".to_vec(), RUN_MAX, &c);
        assert_eq!(st, 200);
        assert_eq!(num as u32, 3);
        let n = (num >> 32) as usize;
        assert_eq!(&body[..n], b"in put");
        assert_eq!(&body[n..], b"err\n");
        let argv: Vec<String> = vec!["yes".into()];
        assert_eq!(run("", &argv, vec![], 1000, &c).0, status::TOO_LARGE);
        let argv: Vec<String> = vec!["no-such-program-boink".into()];
        assert_eq!(run("", &argv, vec![], 0, &c).0, status::NOT_FOUND);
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
        let argv: Vec<String> = ["sh", "-c", "exec sleep 30"].iter().map(|s| s.to_string()).collect();
        assert_eq!(run("", &argv, vec![], 0, &c).0, status::CANCELED);
        assert!(t0.elapsed() < Duration::from_secs(3));
        t.join().unwrap();
    }
}
