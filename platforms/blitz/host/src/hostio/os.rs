//! What the IO threads need from the OS, per OS (milestone M7, docs/gpu/blitz-design.md
//! 12): a `Wake` that one thread pokes and another waits on together with a socket or
//! alone, the wait itself, and file stamps.
//!
//! - **Linux:** an eventfd and `poll` (as before M7).
//! - **macOS and other Unix:** a non-blocking pipe and `poll`.
//! - **Windows:** a loopback UDP socket connected to itself (a socket, so `WSAPoll` waits
//!   on it and on a TCP socket in one call) and `WSAPoll`.

use std::net::TcpStream;
#[cfg(not(unix))]
use std::time::SystemTime;

#[cfg(unix)]
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};

/// A wakeup another thread can wait on.
pub struct Wake {
    #[cfg(target_os = "linux")]
    fd: OwnedFd,
    #[cfg(all(unix, not(target_os = "linux")))]
    rx: OwnedFd,
    #[cfg(all(unix, not(target_os = "linux")))]
    tx: OwnedFd,
    #[cfg(windows)]
    sock: std::net::UdpSocket,
}

impl Wake {
    #[cfg(target_os = "linux")]
    pub fn new() -> Wake {
        let fd = unsafe { libc::eventfd(0, libc::EFD_CLOEXEC | libc::EFD_NONBLOCK) };
        if fd < 0 {
            crate::roc::fatal("hostio: eventfd failed");
        }
        Wake { fd: unsafe { OwnedFd::from_raw_fd(fd) } }
    }

    #[cfg(all(unix, not(target_os = "linux")))]
    pub fn new() -> Wake {
        let mut fds = [0 as libc::c_int; 2];
        if unsafe { libc::pipe(fds.as_mut_ptr()) } != 0 {
            crate::roc::fatal("hostio: pipe failed");
        }
        for fd in fds {
            unsafe {
                libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC);
                let fl = libc::fcntl(fd, libc::F_GETFL);
                libc::fcntl(fd, libc::F_SETFL, fl | libc::O_NONBLOCK);
            }
        }
        Wake { rx: unsafe { OwnedFd::from_raw_fd(fds[0]) }, tx: unsafe { OwnedFd::from_raw_fd(fds[1]) } }
    }

    #[cfg(windows)]
    pub fn new() -> Wake {
        let sock = std::net::UdpSocket::bind("127.0.0.1:0")
            .and_then(|s| {
                s.connect(s.local_addr()?)?;
                s.set_nonblocking(true)?;
                Ok(s)
            })
            .unwrap_or_else(|e| crate::roc::fatal(&format!("hostio: no loopback socket for wakeups: {e}")));
        Wake { sock }
    }

    /// Wake the waiter (any thread; never blocks).
    pub fn poke(&self) {
        #[cfg(target_os = "linux")]
        {
            let one: u64 = 1;
            unsafe { libc::write(self.fd.as_raw_fd(), &one as *const u64 as *const libc::c_void, 8) };
        }
        #[cfg(all(unix, not(target_os = "linux")))]
        {
            let one: u8 = 1;
            unsafe { libc::write(self.tx.as_raw_fd(), &one as *const u8 as *const libc::c_void, 1) };
        }
        #[cfg(windows)]
        {
            let _ = self.sock.send(&[1]);
        }
    }

    /// Take the pokes so far (the waiter, after its wait saw them).
    pub fn drain(&self) {
        #[cfg(target_os = "linux")]
        {
            let mut v: u64 = 0;
            unsafe { libc::read(self.fd.as_raw_fd(), &mut v as *mut u64 as *mut libc::c_void, 8) };
        }
        #[cfg(all(unix, not(target_os = "linux")))]
        {
            let mut buf = [0u8; 64];
            while unsafe { libc::read(self.rx.as_raw_fd(), buf.as_mut_ptr() as *mut libc::c_void, buf.len()) } > 0 {}
        }
        #[cfg(windows)]
        {
            let mut buf = [0u8; 64];
            while self.sock.recv(&mut buf).is_ok() {}
        }
    }

    /// The fd that becomes readable on a poke (for a `poll` with other fds).
    #[cfg(unix)]
    pub fn fd(&self) -> RawFd {
        #[cfg(target_os = "linux")]
        return self.fd.as_raw_fd();
        #[cfg(not(target_os = "linux"))]
        return self.rx.as_raw_fd();
    }

    /// Wait at most `ms` (-1: no limit) for a poke; true when there was one (taken).
    pub fn wait(&self, ms: i32) -> bool {
        #[cfg(unix)]
        {
            let mut fds = [libc::pollfd { fd: self.fd(), events: libc::POLLIN, revents: 0 }];
            unsafe { libc::poll(fds.as_mut_ptr(), 1, ms) };
            let hit = fds[0].revents != 0;
            if hit {
                self.drain();
            }
            hit
        }
        #[cfg(windows)]
        {
            let (_, hit) = win::poll(None, false, false, &self.sock, ms);
            if hit {
                self.drain();
            }
            hit
        }
    }
}

/// Wait at most `ms` (-1: no limit) until `sock` can be read (`read`) or written
/// (`write`), or `wake` is poked (the poke is taken).
pub fn wait_socket(sock: &TcpStream, read: bool, write: bool, wake: &Wake, ms: i32) {
    #[cfg(unix)]
    {
        let mut ev = 0;
        if read {
            ev |= libc::POLLIN;
        }
        if write {
            ev |= libc::POLLOUT;
        }
        let mut fds = [libc::pollfd { fd: sock.as_raw_fd(), events: ev, revents: 0 }, libc::pollfd { fd: wake.fd(), events: libc::POLLIN, revents: 0 }];
        unsafe { libc::poll(fds.as_mut_ptr(), 2, ms) };
        if fds[1].revents != 0 {
            wake.drain();
        }
    }
    #[cfg(windows)]
    {
        let (_, hit) = win::poll(Some(sock), read, write, &wake.sock, ms);
        if hit {
            wake.drain();
        }
    }
}

#[cfg(windows)]
mod win {
    use std::os::windows::io::AsRawSocket;
    use windows_sys::Win32::Networking::WinSock::{POLLRDNORM, POLLWRNORM, SOCKET, WSAPOLLFD, WSAPoll};

    /// `WSAPoll` on an optional TCP socket and the wake socket: (socket ready, woken).
    pub fn poll(sock: Option<&std::net::TcpStream>, read: bool, write: bool, wake: &std::net::UdpSocket, ms: i32) -> (bool, bool) {
        let mut fds: Vec<WSAPOLLFD> = Vec::with_capacity(2);
        if let Some(s) = sock {
            let mut ev = 0;
            if read {
                ev |= POLLRDNORM;
            }
            if write {
                ev |= POLLWRNORM;
            }
            fds.push(WSAPOLLFD { fd: s.as_raw_socket() as SOCKET, events: ev, revents: 0 });
        }
        fds.push(WSAPOLLFD { fd: wake.as_raw_socket() as SOCKET, events: POLLRDNORM, revents: 0 });
        unsafe { WSAPoll(fds.as_mut_ptr(), fds.len() as u32, ms) };
        let woke = fds.last().is_some_and(|f| f.revents != 0);
        let ready = sock.is_some() && fds[0].revents != 0;
        (ready, woke)
    }
}

/// A file's modification time in ns since the epoch and its inode (0 where the OS has
/// none in std, Windows): the stamp the watches compare.
pub fn stamp(md: &std::fs::Metadata) -> (i128, u64) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        (md.mtime() as i128 * 1_000_000_000 + md.mtime_nsec() as i128, md.ino())
    }
    #[cfg(not(unix))]
    {
        let ns = md.modified().ok().and_then(|t| t.duration_since(SystemTime::UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos() as i128);
        (ns, 0)
    }
}

/// A file's modification time in ms since the epoch.
pub fn mtime_ms(md: &std::fs::Metadata) -> i64 {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        md.mtime() * 1000 + md.mtime_nsec() / 1_000_000
    }
    #[cfg(not(unix))]
    {
        md.modified().ok().and_then(|t| t.duration_since(SystemTime::UNIX_EPOCH).ok()).map_or(0, |d| d.as_millis() as i64)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    /// No poke times out; two pokes before a wait are one wake; another thread's poke wakes
    /// a waiter, each of 200 times (the two threads wake each other in turn, so most waits
    /// block first).
    #[test]
    fn wake_wakes_a_waiter_and_times_out_without_a_poke() {
        let w = std::sync::Arc::new(Wake::new());
        let t0 = Instant::now();
        assert!(!w.wait(30));
        assert!(t0.elapsed() >= Duration::from_millis(25));
        w.poke();
        w.poke();
        assert!(w.wait(5000));
        // Both pokes were taken by the one wait.
        assert!(!w.wait(0));
        let back = std::sync::Arc::new(Wake::new());
        let (w2, back2) = (w.clone(), back.clone());
        let t = std::thread::spawn(move || (0..200).all(|_| w2.wait(5000) && { back2.poke(); true }));
        for _ in 0..200 {
            w.poke();
            assert!(back.wait(5000));
        }
        assert!(t.join().unwrap());
        assert!(!w.wait(0));
        assert!(!back.wait(0));
    }
}
