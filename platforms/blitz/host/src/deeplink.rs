//! URL schemes for deep links (RT13, `boink build --url-scheme=NAME`): the mapping of a scheme
//! URL to the app's route, and the one running instance that a second launch hands its URL to.
//!
//! The registration (zig/boink/src/urlscheme.zig) makes the system start the app with
//! `--route=NAME://posts/3`. Two things follow:
//!
//! - **The mapping** (`map`). `NAME://posts/3?x#y` is the route `/posts/3?x#y`: the authority is
//!   the first segment. A deep link is untrusted input (any web page can open one), so what is
//!   not a plain scheme URL is dropped with a log line: a user or a port in the authority, a
//!   space, a control character or a replacement character (invalid UTF-8) anywhere, a
//!   backslash, over 2 KB. What is left goes through `Route.parse` like any URL (an unknown
//!   route is the not-found page, a guarded one is redirected); it never reaches
//!   `Router.load!`. The same rules, and the same test vectors (`tests/deeplink/cases.tsv`),
//!   are `platforms/macos/host/Deeplink.swift`.
//! - **One instance** (`forward`, `listen`). A launch whose `--route` is a scheme URL first tries
//!   to hand it to a running instance of the app: on Unix a socket `boink-APPID.sock` in
//!   `$XDG_RUNTIME_DIR` (else a private `boink-UID` directory of the temporary directory), on
//!   Windows the named pipe `\\.\pipe\boink-APPID`; the first instance listens on it for as
//!   long as it runs. The URL is one line, the raw URL (the first instance maps it). The second
//!   process exits 0 when an instance took it; with none it is the first instance. The first
//!   instance raises its window and the app hears a `push` (`window.rs`, `receive`).
//!
//! APPID is the executable's file name and a hash of its canonical path (`app_id`), so two apps do
//! not share an instance. A launch from the menu (no URL) does not forward: it opens another window of the
//! app, as before.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

/// The longest URL taken, in bytes.
pub const MAX_LEN: usize = 2048;

/// The route of the scheme URL `url`, or why it is dropped. A URL that is not `SCHEME://...` is
/// dropped too: the caller keeps `/path` routes apart.
pub fn map(url: &str) -> Result<String, &'static str> {
    if url.len() > MAX_LEN {
        return Err("over 2048 bytes");
    }
    if url.chars().any(|c| c.is_control() || c.is_whitespace() || c == '\u{FFFD}' || c == '\\') {
        return Err("a space, a control character, a backslash or invalid UTF-8");
    }
    let Some((scheme, rest)) = url.split_once("://") else { return Err("not a scheme URL") };
    if !scheme.starts_with(|c: char| c.is_ascii_alphabetic()) || !scheme.chars().all(|c| c.is_ascii_alphanumeric() || "+-.".contains(c)) {
        return Err("not a scheme URL");
    }
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let (authority, tail) = rest.split_at(end);
    if authority.contains('@') || authority.contains(':') || authority.contains('[') {
        return Err("a user, a port or an address in the authority");
    }
    Ok(if authority.is_empty() {
        // `NAME:///about` is `/about`, never the network path `//about`.
        if tail.starts_with('/') { tail.to_string() } else { format!("/{tail}") }
    } else {
        format!("/{authority}{tail}")
    })
}

/// Whether `v` is a scheme URL (`map`'s input) and not a route (`/posts`).
fn is_scheme_url(v: &str) -> bool {
    v.split_once("://").is_some_and(|(s, _)| s.starts_with(|c: char| c.is_ascii_alphabetic()) && s.chars().all(|c| c.is_ascii_alphanumeric() || "+-.".contains(c)))
}

/// The scheme URL of the first `--route=` among the flags (one per line), if it is one.
pub fn launch_url(flags: &str) -> Option<&str> {
    flags.split('\n').find_map(|a| a.strip_prefix("--route=")).filter(|v| is_scheme_url(v))
}

/// The app's flags with a scheme URL of `--route=` mapped to its route; a URL that is dropped
/// leaves no `--route` (the app starts at `/`), with a log line.
pub fn flags(flags: &str) -> String {
    let mut out: Vec<String> = Vec::new();
    for line in flags.split('\n') {
        match line.strip_prefix("--route=").filter(|v| is_scheme_url(v)) {
            Some(url) => match map(url) {
                Ok(route) => out.push(format!("--route={route}")),
                Err(why) => eprintln!("[host] deep link dropped ({why}): {}", shown(url)),
            },
            None => out.push(line.to_string()),
        }
    }
    out.join("\n")
}

/// At most 80 characters of a URL for a log line.
fn shown(url: &str) -> String {
    url.chars().take(80).map(|c| if c.is_control() { '?' } else { c }).collect()
}

/// The URLs the instance's listener took, to apply (`take`); and the loop's wakeup.
static QUEUE: Mutex<Vec<Vec<u8>>> = Mutex::new(Vec::new());

/// A launch's URLs that wait (at most 16: a flood of links is dropped, not queued).
fn enqueue(msg: Vec<u8>) {
    let mut q = QUEUE.lock().unwrap_or_else(|e| e.into_inner());
    if q.len() < 16 {
        q.push(msg);
    }
}

/// The URLs forwarded to this instance since the last call, raw.
pub fn take() -> Vec<Vec<u8>> {
    std::mem::take(&mut *QUEUE.lock().unwrap_or_else(|e| e.into_inner()))
}

/// The route of a URL that a second launch forwarded, or None (a log line says why it is dropped).
pub fn accept(raw: &[u8]) -> Option<String> {
    let url = match std::str::from_utf8(raw) {
        Ok(u) => u,
        Err(_) => {
            eprintln!("[host] deep link dropped (invalid UTF-8)");
            return None;
        }
    };
    match map(url) {
        Ok(route) => {
            eprintln!("[host] deep link: {} -> {route}{}", shown(url), if crate::nav::active() { "" } else { " (the app has no router)" });
            Some(route)
        }
        Err(why) => {
            eprintln!("[host] deep link dropped ({why}): {}", shown(url));
            None
        }
    }
}

/// What the app does with a URL that a second launch forwarded: the route it is mapped to, made
/// a `push` at the router (the caller delivers the event and raises the window); None when it
/// is dropped.
pub fn receive(raw: &[u8], scroll: f64) -> Option<String> {
    let route = accept(raw)?;
    crate::nav::push(&route, scroll);
    Some(route)
}

/// The id of this app's instance: the executable's file name and a hash of its canonical path
/// (and, on Windows, whose pipe it is: the pipe namespace is the machine's). Two apps of one
/// file name at two places do not share an instance. The URL scheme would be the natural key (the
/// system maps one scheme to one handler), but the first instance cannot know it: a launch from
/// the menu, the Finder or a terminal carries no URL, and the host is one binary with no
/// configuration of its own, so only a link names the scheme. The path is the same for the first
/// instance and for the second launch of the one program the system starts for the link.
pub fn app_id() -> String {
    let exe = std::env::current_exe().ok().map(|p| p.canonicalize().unwrap_or(p));
    instance_id(exe.as_deref().unwrap_or(Path::new("app")), &std::env::var("USERNAME").unwrap_or_default())
}

/// `app_id` of the executable `exe` for the user `user` (the tests').
pub fn instance_id(exe: &Path, user: &str) -> String {
    let stem: String = exe.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default().chars().map(|c| if c.is_ascii_alphanumeric() || "-_.".contains(c) { c } else { '_' }).collect();
    // FNV-1a, 64 bits: the same on every run (std's hasher is not promised to be).
    let mut h: u64 = 0xcbf29ce484222325;
    for b in exe.as_os_str().as_encoded_bytes().iter().chain(b"\0").chain(user.as_bytes()) {
        h = (h ^ *b as u64).wrapping_mul(0x100000001b3);
    }
    format!("{}-{h:016x}", if stem.is_empty() { "app" } else { &stem })
}

/// The directory of the instance socket: `$BOINK_INSTANCE_DIR` (a test's own; it must exist),
/// else `$XDG_RUNTIME_DIR` (the user's own, mode 0700), else a directory of the temporary
/// directory that only the user can enter.
pub fn runtime_dir() -> PathBuf {
    if let Some(d) = std::env::var_os("BOINK_INSTANCE_DIR").filter(|d| !d.is_empty()) {
        return PathBuf::from(d);
    }
    if let Some(d) = std::env::var_os("XDG_RUNTIME_DIR").filter(|d| !d.is_empty()) {
        return PathBuf::from(d);
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
        let d = std::env::temp_dir().join(format!("boink-{}", unsafe { libc::getuid() }));
        let _ = std::fs::DirBuilder::new().mode(0o700).create(&d);
        let _ = std::fs::set_permissions(&d, std::fs::Permissions::from_mode(0o700));
        return d;
    }
    #[allow(unreachable_code)]
    std::env::temp_dir()
}

/// Hand `url` to the running instance of this app: true when one took it.
pub fn forward(url: &str) -> bool {
    forward_in(&runtime_dir(), &app_id(), url)
}

/// Listen for the URLs that second launches forward; `wake` runs after each (the event loop's
/// wakeup). An error (another instance listens, no socket possible) leaves the app without
/// the hand-off: its links still work from the first launch.
pub fn listen(wake: Arc<dyn Fn() + Send + Sync>) {
    match listen_in(&runtime_dir(), &app_id(), wake) {
        Ok(()) => OWNS.store(true, std::sync::atomic::Ordering::SeqCst),
        // Another instance of the app runs: this one is another window of it.
        Err(e) if e.kind() == std::io::ErrorKind::AddrInUse => {}
        Err(e) => eprintln!("[host] deep links: no instance socket ({e}); a second launch opens another window"),
    }
}

/// This process listens (`listen` made the socket): only its end removes it.
static OWNS: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// `forward` with the directory and the id given (the tests'; a test-owned directory).
pub fn forward_in(dir: &Path, id: &str, url: &str) -> bool {
    os::forward(dir, id, url.as_bytes())
}

/// `listen` with the directory and the id given.
pub fn listen_in(dir: &Path, id: &str, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<()> {
    os::listen(dir, id, wake)
}

/// The instance socket goes (the app ends).
pub fn stop() {
    if OWNS.swap(false, std::sync::atomic::Ordering::SeqCst) {
        os::stop(&runtime_dir(), &app_id());
    }
}

#[cfg(unix)]
mod os {
    use super::{MAX_LEN, enqueue};
    use std::io::{Read, Write};
    use std::os::unix::fs::PermissionsExt;
    use std::os::unix::net::{UnixListener, UnixStream};
    use std::path::{Path, PathBuf};
    use std::sync::Arc;
    use std::time::Duration;

    /// The socket's path. A Unix socket path is at most 107 bytes: a longer one (a directory deep in
    /// a checkout) is reached through the directory's open descriptor, which stays open (Linux).
    fn sock_path(dir: &Path, id: &str) -> std::io::Result<PathBuf> {
        let name = format!("boink-{id}.sock");
        let direct = dir.join(&name);
        if direct.as_os_str().len() < 100 {
            return Ok(direct);
        }
        #[cfg(target_os = "linux")]
        {
            use std::os::fd::AsRawFd;
            let d = std::fs::File::open(dir)?;
            let p = PathBuf::from(format!("/proc/self/fd/{}/{name}", d.as_raw_fd()));
            std::mem::forget(d);
            Ok(p)
        }
        #[cfg(not(target_os = "linux"))]
        Err(std::io::Error::new(std::io::ErrorKind::InvalidInput, "the socket path is too long"))
    }

    pub fn forward(dir: &Path, id: &str, msg: &[u8]) -> bool {
        let Ok(p) = sock_path(dir, id) else { return false };
        let Ok(mut s) = UnixStream::connect(&p) else { return false };
        let _ = s.set_write_timeout(Some(Duration::from_secs(2)));
        s.write_all(msg).and_then(|_| s.write_all(b"\n")).is_ok()
    }

    pub fn listen(dir: &Path, id: &str, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<()> {
        let p = sock_path(dir, id)?;
        let l = match UnixListener::bind(&p) {
            Ok(l) => l,
            Err(e) if e.kind() == std::io::ErrorKind::AddrInUse => {
                // A live instance owns it; a socket that nobody listens on is a crashed one's.
                if UnixStream::connect(&p).is_ok() {
                    return Err(e);
                }
                std::fs::remove_file(&p)?;
                UnixListener::bind(&p)?
            }
            Err(e) => return Err(e),
        };
        std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600))?;
        std::thread::Builder::new().name("deeplink".into()).spawn(move || {
            for s in l.incoming() {
                let Ok(mut s) = s else { continue };
                let _ = s.set_read_timeout(Some(Duration::from_secs(1)));
                let mut buf = Vec::new();
                // One URL, a line: read to its end, at most a little over the longest.
                let _ = (&mut s).take(MAX_LEN as u64 + 64).read_to_end(&mut buf);
                if let Some(end) = buf.iter().position(|&b| b == b'\n') {
                    buf.truncate(end);
                }
                if !buf.is_empty() {
                    enqueue(buf);
                    wake();
                }
            }
        })?;
        Ok(())
    }

    pub fn stop(dir: &Path, id: &str) {
        if let Ok(p) = sock_path(dir, id) {
            let _ = std::fs::remove_file(p);
        }
    }
}

#[cfg(windows)]
mod os {
    use super::{MAX_LEN, enqueue};
    use std::io::{Read, Write};
    use std::os::windows::io::FromRawHandle;
    use std::path::Path;
    use std::sync::Arc;
    use windows_sys::Win32::Foundation::{ERROR_PIPE_CONNECTED, GetLastError, HANDLE, INVALID_HANDLE_VALUE};
    use windows_sys::Win32::Storage::FileSystem::{FILE_FLAG_FIRST_PIPE_INSTANCE, PIPE_ACCESS_INBOUND};
    use windows_sys::Win32::System::Pipes::{ConnectNamedPipe, CreateNamedPipeW, PIPE_READMODE_BYTE, PIPE_REJECT_REMOTE_CLIENTS, PIPE_TYPE_BYTE, PIPE_UNLIMITED_INSTANCES, PIPE_WAIT};

    fn name(id: &str) -> Vec<u16> {
        format!(r"\\.\pipe\boink-{id}").encode_utf16().chain(std::iter::once(0)).collect()
    }

    /// One instance of the pipe; `first` fails when the pipe exists (an instance runs).
    fn create(id: &str, first: bool) -> std::io::Result<HANDLE> {
        let open = PIPE_ACCESS_INBOUND | if first { FILE_FLAG_FIRST_PIPE_INSTANCE } else { 0 };
        let h = unsafe { CreateNamedPipeW(name(id).as_ptr(), open, PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, PIPE_UNLIMITED_INSTANCES, 0, 4096, 0, std::ptr::null()) };
        if h == INVALID_HANDLE_VALUE { Err(std::io::Error::last_os_error()) } else { Ok(h) }
    }

    pub fn forward(_dir: &Path, id: &str, msg: &[u8]) -> bool {
        let path = format!(r"\\.\pipe\boink-{id}");
        // ERROR_PIPE_BUSY (231): the instance serves another client; try again briefly.
        for _ in 0..20 {
            match std::fs::OpenOptions::new().write(true).open(&path) {
                Ok(mut f) => return f.write_all(msg).and_then(|_| f.write_all(b"\n")).is_ok(),
                Err(e) if e.raw_os_error() == Some(231) => std::thread::sleep(std::time::Duration::from_millis(50)),
                Err(_) => return false,
            }
        }
        false
    }

    pub fn listen(_dir: &Path, id: &str, wake: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<()> {
        let first = create(id, true)?;
        let id = id.to_string();
        // A HANDLE is a pointer: the thread takes it as an address.
        let mut h = first as usize;
        std::thread::Builder::new().name("deeplink".into()).spawn(move || {
            loop {
                let cur = h as HANDLE;
                let ok = unsafe { ConnectNamedPipe(cur, std::ptr::null_mut()) } != 0 || unsafe { GetLastError() } == ERROR_PIPE_CONNECTED;
                // The next instance exists before this client is served: no gap for a launch.
                let next = create(&id, false);
                if ok {
                    let mut f = unsafe { std::fs::File::from_raw_handle(cur as _) };
                    let mut buf = Vec::new();
                    let _ = (&mut f).take(MAX_LEN as u64 + 64).read_to_end(&mut buf);
                    if let Some(end) = buf.iter().position(|&b| b == b'\n') {
                        buf.truncate(end);
                    }
                    if !buf.is_empty() {
                        enqueue(buf);
                        wake();
                    }
                } else {
                    unsafe { std::fs::File::from_raw_handle(cur as _) };
                }
                match next {
                    Ok(n) => h = n as usize,
                    Err(_) => return,
                }
            }
        })?;
        Ok(())
    }

    pub fn stop(_dir: &Path, _id: &str) {}
}

#[cfg(not(any(unix, windows)))]
mod os {
    use std::path::Path;
    use std::sync::Arc;
    pub fn forward(_: &Path, _: &str, _: &[u8]) -> bool {
        false
    }
    pub fn listen(_: &Path, _: &str, _: Arc<dyn Fn() + Send + Sync>) -> std::io::Result<()> {
        Err(std::io::Error::new(std::io::ErrorKind::Unsupported, "no instance socket on this system"))
    }
    pub fn stop(_: &Path, _: &str) {}
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The shared vectors (`tests/deeplink/cases.tsv`, also the Swift side's): `INPUT<TAB>RESULT` (the last tab ends the input),
    /// the result a route or `-` (dropped); `\n` in an input is a newline.
    #[test]
    fn the_shared_vectors_map_as_the_swift_side_does() {
        let cases = include_str!("../../../../tests/deeplink/cases.tsv");
        let mut n = 0;
        for line in cases.lines().filter(|l| !l.is_empty() && !l.starts_with('#')) {
            let (input, want) = line.rsplit_once('\t').unwrap_or_else(|| panic!("no tab in {line:?}"));
            let input = input.replace("\\n", "\n");
            let got = map(&input).ok();
            let want = if want == "-" { None } else { Some(want.to_string()) };
            assert_eq!(got, want, "map({input:?})");
            n += 1;
        }
        assert!(n >= 25, "{n} vectors");
    }

    #[test]
    fn two_instance_ids_do_not_forward_to_each_other() {
        let _one = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        let a = instance_id(Path::new("/opt/a/notes"), "u");
        let b = instance_id(Path::new("/opt/b/notes"), "u");
        assert_ne!(a, b, "one file name at two places");
        assert_ne!(a, instance_id(Path::new("/opt/a/notes"), "v"), "one program, two users");
        assert_eq!(a, instance_id(Path::new("/opt/a/notes"), "u"), "stable");
        assert!(a.starts_with("notes-"));
        #[cfg(unix)]
        {
            let dir = own_dir("ids");
            listen_in(&dir, &a, Arc::new(|| {})).unwrap();
            assert!(!forward_in(&dir, &b, "notes://posts/1"), "the other app's URL goes nowhere");
            assert!(take().is_empty());
            assert!(forward_in(&dir, &a, "notes://posts/1"));
            for _ in 0..200 {
                if !QUEUE.lock().unwrap_or_else(|e| e.into_inner()).is_empty() {
                    break;
                }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            assert_eq!(take(), [b"notes://posts/1".to_vec()]);
            stop_in(&dir, &a);
            let _ = std::fs::remove_dir_all(&dir);
        }
    }

    #[test]
    fn the_length_is_bounded() {
        let long = format!("notes://posts/{}", "a".repeat(MAX_LEN));
        assert!(map(&long).is_err());
        let ok = format!("notes://p/{}", "a".repeat(MAX_LEN - "notes://p/".len()));
        assert_eq!(map(&ok).map(|r| r.len()), Ok(MAX_LEN - "notes:/".len()));
    }

    #[test]
    fn the_flags_carry_the_route_not_the_url() {
        assert_eq!(flags("--x\n--route=notes://posts/3?q=1#h\n--y"), "--x\n--route=/posts/3?q=1#h\n--y");
        assert_eq!(flags("--route=/a/b"), "--route=/a/b", "a route stays");
        assert_eq!(flags("--route=notes://u@host/x\n--y"), "--y", "a dropped URL leaves no --route");
        assert_eq!(launch_url("--x\n--route=notes://posts"), Some("notes://posts"));
        assert_eq!(launch_url("--route=/posts"), None);
        assert_eq!(crate::nav::route_of(&flags("--route=notes://posts/3")), "/posts/3");
    }

    /// A directory of this test's own, under the temporary directory the runner set (`TMPDIR`:
    /// `.tmp/tmp` in this checkout; never `/tmp` here).
    fn own_dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("boink-deeplink-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    /// The hand-off, in one test (the queue and the nav stack are the process's): a second
    /// launch's URL reaches the first instance, which maps it (the push is `receive`, covered by the window check).
    #[cfg(unix)]
    #[test]
    fn a_second_launch_hands_its_url_to_the_first_instance() {
        let _one = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        use std::sync::atomic::{AtomicUsize, Ordering};
        let dir = own_dir("handoff");
        assert!(!forward_in(&dir, "notes", "notes://posts/3"), "no instance: nothing took it");
        let woke = Arc::new(AtomicUsize::new(0));
        let w = woke.clone();
        listen_in(&dir, "notes", Arc::new(move || {
            w.fetch_add(1, Ordering::SeqCst);
        }))
        .unwrap();
        assert!(listen_in(&dir, "notes", Arc::new(|| {})).is_err(), "a live instance owns the socket");
        assert!(forward_in(&dir, "notes", "notes://posts/3?x#y"));
        assert!(forward_in(&dir, "notes", "notes://u@evil/x"));
        for _ in 0..200 {
            if woke.load(Ordering::SeqCst) == 2 {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        let got: Vec<Option<String>> = take().iter().map(|m| accept(m)).collect();
        assert_eq!(got, [Some("/posts/3?x#y".to_string()), None], "the second URL is dropped by the mapping");
        stop_in(&dir, "notes");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// A socket that a crashed instance left is taken over, and a path over the 107 bytes of a
    /// Unix socket (a deep test directory) works.
    #[cfg(target_os = "linux")]
    #[test]
    fn a_stale_socket_is_replaced_and_a_long_path_works() {
        let _one = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        let short = own_dir("stale");
        // A bound socket nobody listens on: the listener is dropped, the file stays.
        {
            use std::os::fd::AsRawFd;
            let d = std::fs::File::open(&short).unwrap();
            let l = std::os::unix::net::UnixListener::bind(format!("/proc/self/fd/{}/boink-stale.sock", d.as_raw_fd())).unwrap();
            // Shut down, not only dropped: a child forked by another test holds a copy until its exec.
            std::os::unix::net::UnixStream::from(std::os::fd::OwnedFd::from(l)).shutdown(std::net::Shutdown::Both).unwrap();
        }
        assert!(short.join("boink-stale.sock").exists());
        listen_in(&short, "stale", Arc::new(|| {})).unwrap();
        assert!(forward_in(&short, "stale", "notes://stale"));
        stop_in(&short, "stale");
        let _ = std::fs::remove_dir_all(&short);
        let deep = own_dir("deep").join("a".repeat(60)).join("b".repeat(60));
        std::fs::create_dir_all(&deep).unwrap();
        listen_in(&deep, "deep", Arc::new(|| {})).unwrap();
        assert!(forward_in(&deep, "deep", "notes://deep"));
        for _ in 0..200 {
            if QUEUE.lock().unwrap_or_else(|e| e.into_inner()).len() >= 2 {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        stop_in(&deep, "deep");
        let urls: Vec<String> = take().into_iter().map(|m| String::from_utf8(m).unwrap()).collect();
        let mut urls = urls;
        urls.sort();
        assert_eq!(urls, ["notes://deep", "notes://stale"], "two listeners, two URLs, in either order");
        let _ = std::fs::remove_dir_all(deep.parent().unwrap().parent().unwrap());
    }

    /// The tests that use the queue and the router's stack (the process's) run one at a time.
    static SERIAL: Mutex<()> = Mutex::new(());

    fn stop_in(dir: &Path, id: &str) {
        os::stop(dir, id);
    }
}
