//! File watches (`File.watch!`, call kinds 33 and 34; DESIGN.md "Batch 3C"): one thread
//! and one inotify fd for every watch of the app, started at the first watch.
//!
//! A watch of a directory reports its entries by name; a watch of a file watches the
//! file's directory and keeps only that name, so an editor's atomic save (a temp file
//! renamed over the file) is one `modified`, not the end of the watch. Each watch keeps
//! the names it knows with their size, mtime and inode (listed when it starts); after an
//! inotify event on its directory it lists the directory again and reports the
//! differences: a name that appears is `created` (also when it appears by a rename, as an
//! atomic write of a new file does), a known name whose stamp changed is `modified`, a
//! name that goes is `removed`. Temporary names of `File.write!` are skipped.
//!
//! **Polling fallback.** When the system has no inotify instance left (the per-user
//! limit is used up by other programs) the thread lists every watched directory each
//! `POLL_MS`, with the same meaning; changes between two lists are merged. Off Linux
//! (macOS, Windows: milestone M7) polling is the only mode: no FSEvents or
//! ReadDirectoryChangesW yet, so a change shows within `POLL_MS`.
//!
//! Changes queue per watch (at most `MAX_QUEUED`, then one `overflow`; a change equal to
//! the last queued one is dropped). `next` is a receive-type wait (a canceled wait loses
//! nothing); `remove` (the scope ended) drops the watch.

use super::{post, status};
use crate::completion::{Queue, Waiter};
use std::collections::{HashMap, VecDeque};
#[cfg(target_os = "linux")]
use std::ffi::CString;
#[cfg(target_os = "linux")]
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
#[cfg(target_os = "linux")]
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

pub const MAX_QUEUED: usize = 256;
pub const POLL_MS: i32 = 100;

#[derive(Clone, Copy, PartialEq, Eq)]
struct Stamp {
    size: u64,
    mtime_ns: i128,
    ino: u64,
}

struct W {
    id: u64,
    wd: i32,
    dir: PathBuf,
    only: Option<String>,
    known: HashMap<String, Stamp>,
    changes: VecDeque<(u8, String)>,
    overflow: bool,
    waiter: Option<Waiter>,
}

/// No inotify outside Linux: the watches poll there (milestone M7).
#[cfg(not(target_os = "linux"))]
type OwnedFd = std::convert::Infallible;

struct Watcher {
    ifd: Option<OwnedFd>,
    efd: super::os::Wake,
    ws: Mutex<Vec<W>>,
    stopping: AtomicBool,
    q: Queue,
}

impl Watcher {
    fn lock(&self) -> MutexGuard<'_, Vec<W>> {
        self.ws.lock().unwrap_or_else(|e| e.into_inner())
    }
    fn poke(&self) {
        self.efd.poke();
    }
}

static WATCHER: Mutex<Option<Arc<Watcher>>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);

fn scan(dir: &Path, only: &Option<String>) -> HashMap<String, Stamp> {
    let mut m = HashMap::new();
    let Ok(rd) = std::fs::read_dir(dir) else { return m };
    for e in rd.flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        if name.contains(super::files::TMP_MARK) {
            continue;
        }
        if let Some(o) = only {
            if &name != o {
                continue;
            }
        }
        if let Ok(md) = std::fs::symlink_metadata(e.path()) {
            let (mtime_ns, ino) = super::os::stamp(&md);
            m.insert(name, Stamp { size: md.len(), mtime_ns, ino });
        }
    }
    m
}

#[cfg(not(target_os = "linux"))]
fn add_watch(_ifd: &Option<OwnedFd>, _dir: &Path) -> i32 {
    -1
}

#[cfg(target_os = "linux")]
fn add_watch(ifd: &Option<OwnedFd>, dir: &Path) -> i32 {
    let Some(fd) = ifd else { return -1 };
    let Ok(c) = CString::new(dir.as_os_str().as_bytes()) else { return -1 };
    let mask = libc::IN_CREATE | libc::IN_DELETE | libc::IN_MODIFY | libc::IN_MOVED_FROM | libc::IN_MOVED_TO | libc::IN_CLOSE_WRITE | libc::IN_ATTRIB | libc::IN_DELETE_SELF | libc::IN_MOVE_SELF;
    unsafe { libc::inotify_add_watch(fd.as_raw_fd(), c.as_ptr(), mask) }
}

pub type Answer = (u16, u64, Vec<u8>, Vec<u8>);

/// Kind 33: watch `path` (a file or a directory); the watch's id.
pub fn open(path: &str) -> Result<u64, Answer> {
    let md = match std::fs::metadata(path) {
        Ok(m) => m,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Err((status::NOT_FOUND, 0, path.as_bytes().to_vec(), Vec::new())),
        Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => return Err((status::DENIED, 0, path.as_bytes().to_vec(), Vec::new())),
        Err(e) => return Err((status::FAILED, 0, super::kind_name(&e).into_bytes(), Vec::new())),
    };
    let p = Path::new(path);
    let (dir, only) = if md.is_dir() {
        (p.to_path_buf(), None)
    } else {
        let d = match p.parent() {
            Some(d) if !d.as_os_str().is_empty() => d.to_path_buf(),
            _ => PathBuf::from("."),
        };
        (d, p.file_name().map(|n| n.to_string_lossy().into_owned()))
    };
    let w = watcher();
    let known = scan(&dir, &only);
    let wd = add_watch(&w.ifd, &dir);
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    w.lock().push(W { id, wd, dir, only, known, changes: VecDeque::new(), overflow: false, waiter: None });
    w.poke();
    Ok(id)
}

fn watcher() -> Arc<Watcher> {
    let mut g = WATCHER.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(w) = g.as_ref() {
        return w.clone();
    }
    let ifd = inotify();
    if ifd.is_none() && std::env::var_os("BOINK_TRACE").is_some() {
        eprintln!("[host] watch: no inotify instance; polling every {POLL_MS} ms");
    }
    let w = Arc::new(Watcher { ifd, efd: super::os::Wake::new(), ws: Mutex::new(Vec::new()), stopping: AtomicBool::new(false), q: super::queue() });
    let w2 = w.clone();
    super::spawn_thread("boink-watch", move || thread_main(w2));
    *g = Some(w.clone());
    w
}

#[cfg(target_os = "linux")]
fn inotify() -> Option<OwnedFd> {
    let ifd = unsafe { libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK) };
    if ifd >= 0 { Some(unsafe { OwnedFd::from_raw_fd(ifd) }) } else { None }
}

#[cfg(not(target_os = "linux"))]
fn inotify() -> Option<OwnedFd> {
    None
}

/// Wait for a poke, an inotify event or the poll period.
#[cfg(target_os = "linux")]
fn wait(w: &Watcher) {
    let mut fds = vec![libc::pollfd { fd: w.efd.fd(), events: libc::POLLIN, revents: 0 }];
    if let Some(i) = &w.ifd {
        fds.push(libc::pollfd { fd: i.as_raw_fd(), events: libc::POLLIN, revents: 0 });
    }
    let ms = if w.ifd.is_some() { -1 } else { POLL_MS };
    unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, ms) };
    if fds[0].revents != 0 {
        w.efd.drain();
    }
}

#[cfg(not(target_os = "linux"))]
fn wait(w: &Watcher) {
    w.efd.wait(POLL_MS);
}

/// The watch descriptors with events since the last call; None for all of them (an
/// overflow, or polling).
#[cfg(target_os = "linux")]
fn events(w: &Watcher, buf: &mut [u8]) -> Option<Vec<i32>> {
    let i = w.ifd.as_ref()?;
    let mut wds = Vec::new();
    let mut all = false;
    loop {
        let n = unsafe { libc::read(i.as_raw_fd(), buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
        if n <= 0 {
            break;
        }
        let mut off = 0usize;
        while off + std::mem::size_of::<libc::inotify_event>() <= n as usize {
            let ev = unsafe { std::ptr::read_unaligned(buf.as_ptr().add(off) as *const libc::inotify_event) };
            if ev.mask & libc::IN_Q_OVERFLOW != 0 {
                all = true;
            }
            wds.push(ev.wd);
            off += std::mem::size_of::<libc::inotify_event>() + ev.len as usize;
        }
    }
    if all { None } else { Some(wds) }
}

#[cfg(not(target_os = "linux"))]
fn events(_w: &Watcher, _buf: &mut [u8]) -> Option<Vec<i32>> {
    None
}

fn thread_main(w: Arc<Watcher>) {
    let mut buf = vec![0u8; 16 << 10];
    loop {
        wait(&w);
        if w.stopping.load(Ordering::Acquire) {
            return;
        }
        // The directories with events (all of them when polling or after an overflow).
        let dirty: Option<Vec<i32>> = events(&w, &mut buf);
        let mut ws = w.lock();
        for x in ws.iter_mut() {
            if let Some(d) = &dirty {
                if !d.contains(&x.wd) {
                    continue;
                }
            }
            let now = scan(&x.dir, &x.only);
            let mut ch: Vec<(u8, String)> = Vec::new();
            for (n, s) in &now {
                match x.known.get(n) {
                    None => ch.push((b'c', n.clone())),
                    Some(old) if old != s => ch.push((b'm', n.clone())),
                    _ => {}
                }
            }
            for n in x.known.keys() {
                if !now.contains_key(n) {
                    ch.push((b'r', n.clone()));
                }
            }
            ch.sort_by(|a, b| a.1.cmp(&b.1));
            x.known = now;
            if ch.is_empty() {
                continue;
            }
            for c in ch {
                if x.changes.back() == Some(&c) {
                    continue;
                }
                if x.changes.len() >= MAX_QUEUED {
                    x.overflow = true;
                    continue;
                }
                x.changes.push_back(c);
            }
            if let Some(wt) = x.waiter.take() {
                post(&w.q, wt, status::OK, 0, Vec::new(), Vec::new());
            }
        }
    }
}

pub enum Next {
    Change(u8, String),
    Overflow,
    Empty,
    Gone,
}

/// Kind 34's check.
pub fn next(id: u64) -> Next {
    let Some(w) = WATCHER.lock().unwrap_or_else(|e| e.into_inner()).clone() else { return Next::Gone };
    let mut ws = w.lock();
    let Some(x) = ws.iter_mut().find(|x| x.id == id) else { return Next::Gone };
    if let Some((k, n)) = x.changes.pop_front() {
        return Next::Change(k, n);
    }
    if x.overflow {
        x.overflow = false;
        return Next::Overflow;
    }
    Next::Empty
}

pub fn arm(id: u64, wt: Waiter) -> bool {
    let Some(w) = WATCHER.lock().unwrap_or_else(|e| e.into_inner()).clone() else { return false };
    let mut ws = w.lock();
    let Some(x) = ws.iter_mut().find(|x| x.id == id) else { return false };
    if !x.changes.is_empty() || x.overflow {
        return false;
    }
    x.waiter = Some(wt);
    true
}

pub fn disarm(id: u64, wt: Waiter) {
    if let Some(w) = WATCHER.lock().unwrap_or_else(|e| e.into_inner()).clone() {
        if let Some(x) = w.lock().iter_mut().find(|x| x.id == id) {
            if x.waiter == Some(wt) {
                x.waiter = None;
            }
        }
    }
}

/// The scope that opened the watch ended.
pub fn remove(id: u64) {
    let Some(w) = WATCHER.lock().unwrap_or_else(|e| e.into_inner()).clone() else { return };
    let mut ws = w.lock();
    let Some(k) = ws.iter().position(|x| x.id == id) else { return };
    let x = ws.remove(k);
    if let Some(wt) = x.waiter {
        post(&w.q, wt, status::OK, 0, Vec::new(), Vec::new());
    }
    #[cfg(target_os = "linux")]
    if x.wd >= 0 && !ws.iter().any(|o| o.wd == x.wd) {
        if let Some(i) = &w.ifd {
            unsafe { libc::inotify_rm_watch(i.as_raw_fd(), x.wd) };
        }
    }
}

/// R17: the watcher thread ends (joined by `hostio::stop`).
pub fn stop() {
    if let Some(w) = WATCHER.lock().unwrap_or_else(|e| e.into_inner()).take() {
        w.stopping.store(true, Ordering::Release);
        w.poke();
    }
}
