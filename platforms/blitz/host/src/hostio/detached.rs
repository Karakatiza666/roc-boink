//! Children that are on their own (`desktop.rs`: the OS opener, `notify-send`): what the app
//! starts here it never signals, and it waits for nothing of it. xdg-open may become the
//! browser and run on (xdg-open(1), "Exit Codes"), and a browser that it only started is in its
//! process group and has its stdin, stdout and stderr. So the child has /dev/null for the three
//! and a process group of its own, and ends when it likes, after the app too.
//!
//! `start` gives its answer (`End`) once: the child ended, or could not be started, or still
//! runs after the caller's `limit`. Nobody has to wait for it: a canceled task, a removed view
//! or a quit leaves the child alone and drops the answer.
//!
//! One thread (`boink-open`) starts the children and waits for all of them, so no pool thread
//! is held however many run. It runs while one of them does, with one file descriptor for each
//! (a pidfd, Linux 5.3 and later: no polling, and an ended child is reaped at once). Without
//! pidfds (other systems) it looks at them every `TICK` while an answer is due and every
//! `LATE_TICK` after that. `stop` ends it at the app's exit; its children run on.

use super::os::Wake;
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

const TICK: Duration = Duration::from_millis(10);
const LATE_TICK: Duration = Duration::from_secs(1);

pub enum End {
    /// The child ended.
    Exit(ExitStatus),
    /// It runs on after the limit.
    Running,
    /// It could not be started (or waited for).
    Failed(std::io::Error),
}

type Answer = Box<dyn FnOnce(End) + Send>;

struct Job {
    argv: Vec<String>,
    limit: Option<Duration>,
    answer: Answer,
}

#[derive(Default)]
struct State {
    todo: Vec<Job>,
    /// The thread's wakeup, while it runs.
    wake: Option<Arc<Wake>>,
}

pub struct Detached(Mutex<State>);

impl Detached {
    pub const fn new() -> Detached {
        Detached(Mutex::new(State { todo: Vec::new(), wake: None }))
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Start `argv`; `answer` gets its end, on another thread, at most `limit` after the start
    /// (None: when it ends).
    pub fn start(&'static self, argv: Vec<String>, limit: Option<Duration>, answer: impl FnOnce(End) + Send + 'static) {
        let mut st = self.lock();
        let job = Job { argv, limit, answer: Box::new(answer) };
        if let Some(w) = &st.wake {
            w.poke();
            st.todo.push(job);
            return;
        }
        let wake = Arc::new(Wake::new());
        let w = wake.clone();
        match std::thread::Builder::new().name("boink-open".into()).stack_size(256 << 10).spawn(move || self.run(&w)) {
            Ok(_) => {
                st.wake = Some(wake);
                st.todo.push(job);
            }
            Err(e) => {
                drop(st);
                (job.answer)(End::Failed(e));
            }
        }
    }

    /// End the thread, after it started what it was given, and drop the answers that are due;
    /// the children run on. Does not wait.
    pub fn stop(&self) {
        if let Some(w) = self.lock().wake.take() {
            w.poke();
        }
    }

    fn run(&self, wake: &Arc<Wake>) {
        let mut live: Vec<Live> = Vec::new();
        loop {
            let (todo, stopped) = {
                let mut st = self.lock();
                let stopped = !st.wake.as_ref().is_some_and(|w| Arc::ptr_eq(w, wake));
                if st.todo.is_empty() && live.is_empty() && !stopped {
                    st.wake = None;
                    return;
                }
                (std::mem::take(&mut st.todo), stopped)
            };
            for j in todo {
                match command(&j.argv).spawn() {
                    Ok(child) => live.push(Live::new(child, j)),
                    Err(e) => (j.answer)(End::Failed(e)),
                }
            }
            if stopped {
                return;
            }
            live.retain_mut(|l| !l.ended());
            if !live.is_empty() {
                sleep(&live, wake);
            }
        }
    }
}

fn command(argv: &[String]) -> Command {
    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..]).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    #[cfg(unix)]
    std::os::unix::process::CommandExt::process_group(&mut cmd, 0);
    #[cfg(windows)]
    std::os::windows::process::CommandExt::creation_flags(&mut cmd, 0x200 | crate::console::child_flags()); // CREATE_NEW_PROCESS_GROUP
    cmd
}

/// A child that runs.
struct Live {
    child: Child,
    #[cfg(target_os = "linux")]
    pidfd: Option<std::os::fd::OwnedFd>,
    /// When the answer is due at the latest.
    due: Option<Instant>,
    /// None once it was given.
    answer: Option<Answer>,
}

impl Live {
    fn new(child: Child, j: Job) -> Live {
        Live {
            #[cfg(target_os = "linux")]
            pidfd: super::procs::pidfd_of(child.id()),
            child,
            due: j.limit.map(|l| Instant::now() + l),
            answer: Some(j.answer),
        }
    }

    /// Give the answer if it is due; true when the child ended (it is reaped).
    fn ended(&mut self) -> bool {
        let end = match self.child.try_wait() {
            Ok(None) if self.due.is_some_and(|d| d <= Instant::now()) => End::Running,
            Ok(None) => return false,
            Ok(Some(st)) => End::Exit(st),
            Err(e) => End::Failed(e),
        };
        let runs = matches!(end, End::Running);
        self.due = None;
        if let Some(a) = self.answer.take() {
            a(end);
        }
        !runs
    }
}

/// Until a child ended, an answer is due or the thread is woken.
fn sleep(live: &[Live], wake: &Wake) {
    let left = live.iter().filter_map(|l| l.due).min().map(|d| d.saturating_duration_since(Instant::now()));
    // Rounded up, so the limit has passed after it.
    let ms = |d: Duration| d.as_millis().min(60_000) as i32 + 1;
    #[cfg(target_os = "linux")]
    if live.iter().all(|l| l.pidfd.is_some()) {
        use std::os::fd::AsRawFd;
        let fds = live.iter().filter_map(|l| l.pidfd.as_ref()).map(|p| p.as_raw_fd());
        let mut fds: Vec<libc::pollfd> = std::iter::once(wake.fd()).chain(fds).map(|fd| libc::pollfd { fd, events: libc::POLLIN, revents: 0 }).collect();
        unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, left.map_or(-1, ms)) };
        if fds[0].revents != 0 {
            wake.drain();
        }
        return;
    }
    let tick = if live.iter().any(|l| l.answer.is_some()) { TICK } else { LATE_TICK };
    wake.wait(ms(left.map_or(tick, |l| l.min(tick))));
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::sync::mpsc::{Receiver, channel};

    const SOON: Duration = Duration::from_secs(20);

    fn detached() -> &'static Detached {
        Box::leak(Box::new(Detached::new()))
    }

    fn start(d: &'static Detached, argv: &[&str], limit: Option<Duration>) -> Receiver<End> {
        let (tx, rx) = channel();
        d.start(argv.iter().map(|s| s.to_string()).collect(), limit, move |e| {
            let _ = tx.send(e);
        });
        rx
    }

    fn sh(d: &'static Detached, script: &str, limit: Option<Duration>) -> Receiver<End> {
        start(d, &["/bin/sh", "-c", script], limit)
    }

    /// The thread ended (bounded).
    fn idle(d: &Detached) -> bool {
        let end = Instant::now() + SOON;
        while d.lock().wake.is_some() && Instant::now() < end {
            std::thread::sleep(Duration::from_millis(5));
        }
        d.lock().wake.is_none()
    }

    fn file(name: &str) -> std::path::PathBuf {
        std::env::temp_dir().join(format!("boink-detached-{name}.{}", std::process::id()))
    }

    /// Shell: until the file is there (30 s at most).
    fn until(go: &std::path::Path) -> String {
        format!("i=0; while [ ! -e {} ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done", go.display())
    }

    /// The file's text once it ends with a newline (bounded).
    fn read(p: &std::path::Path) -> String {
        let end = Instant::now() + SOON;
        loop {
            let t = std::fs::read_to_string(p).unwrap_or_default();
            if t.ends_with('\n') || Instant::now() > end {
                let _ = std::fs::remove_file(p);
                return t;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    #[test]
    fn an_end_is_the_exit_code() {
        let d = detached();
        for (script, code) in [("exit 0", Some(0)), ("exit 3", Some(3)), ("kill -9 $$", None)] {
            for limit in [None, Some(SOON)] {
                match sh(d, script, limit).recv_timeout(SOON) {
                    Ok(End::Exit(st)) => assert_eq!(st.code(), code, "{script}"),
                    _ => panic!("{script}: no exit"),
                }
            }
        }
        assert!(idle(d));
    }

    #[test]
    fn what_cannot_start_says_so() {
        let d = detached();
        match start(d, &["/nonexistent/opener", "x"], Some(SOON)).recv_timeout(SOON) {
            Ok(End::Failed(e)) => assert_eq!(e.kind(), std::io::ErrorKind::NotFound),
            _ => panic!("no failure"),
        }
        assert!(idle(d));
    }

    /// Still there after the limit: an answer, and the thread keeps the child, which runs on to
    /// its own end and is reaped (the thread ends with its last child).
    #[test]
    fn a_child_outlives_the_limit() {
        let (d, go, p) = (detached(), file("limit-go"), file("limit"));
        let t0 = Instant::now();
        let rx = sh(d, &format!("{}; echo end > {}", until(&go), p.display()), Some(Duration::from_millis(200)));
        assert!(matches!(rx.recv_timeout(SOON), Ok(End::Running)));
        assert!(t0.elapsed() >= Duration::from_millis(200));
        assert!(d.lock().wake.is_some(), "the thread waits for the child");
        std::fs::write(&go, "go").unwrap();
        assert_eq!(read(&p), "end\n");
        let _ = std::fs::remove_file(&go);
        assert!(idle(d));
        assert!(rx.try_recv().is_err(), "one answer only");
    }

    #[test]
    fn with_no_limit_the_answer_is_the_end() {
        let d = detached();
        let rx = sh(d, "sleep 0.5; exit 4", None);
        assert!(matches!(rx.recv_timeout(SOON), Ok(End::Exit(st)) if st.code() == Some(4)));
        assert!(idle(d));
    }

    /// Many children: one thread for all, and one that ends at once is answered at once.
    #[test]
    fn one_thread_for_all() {
        let (d, p) = (detached(), file("many"));
        let many: Vec<_> = (0..100).map(|_| sh(d, &until(&p), None)).collect();
        let quick = sh(d, "exit 0", Some(SOON));
        let got = quick.recv_timeout(SOON);
        let waiting = many.iter().all(|rx| rx.try_recv().is_err());
        std::fs::write(&p, "go\n").unwrap();
        for rx in &many {
            assert!(matches!(rx.recv_timeout(SOON), Ok(End::Exit(_))));
        }
        let _ = std::fs::remove_file(&p);
        assert!(matches!(got, Ok(End::Exit(st)) if st.success()));
        assert!(waiting, "the 100 ran when the quick one was answered");
        assert!(idle(d));
    }

    /// /dev/null on 0, 1 and 2, the head of its own process group, not in the app's.
    #[test]
    #[cfg(target_os = "linux")]
    fn a_child_shares_nothing_with_the_app() {
        let (d, p) = (detached(), file("own"));
        // Each read before the redirection, which the shell makes its own while it lasts.
        let script = "n=$(for n in 0 1 2; do readlink /proc/$$/fd/$n; done); read -r s < /proc/$$/stat; set -- ${s##*) }; echo $n $(($3 - $$))";
        let rx = sh(d, &format!("{script} > {}", p.display()), Some(SOON));
        assert!(matches!(rx.recv_timeout(SOON), Ok(End::Exit(_))));
        assert_eq!(read(&p), "/dev/null /dev/null /dev/null 0\n");
    }

    /// `stop` ends the thread at once, drops the answers and leaves the children alone; a
    /// child given just before it is still started.
    #[test]
    fn stop_leaves_the_children() {
        let (d, go, p) = (detached(), file("stop-go"), file("stop"));
        let a = sh(d, &until(&go), None);
        let b = sh(d, &format!("{}; echo end > {}", until(&go), p.display()), None);
        d.stop();
        // No answer, while both run.
        for rx in [a, b] {
            assert!(matches!(rx.recv_timeout(SOON), Err(std::sync::mpsc::RecvTimeoutError::Disconnected)));
        }
        std::fs::write(&go, "go").unwrap();
        assert_eq!(read(&p), "end\n");
        let _ = std::fs::remove_file(&go);
        // And it can be used again.
        assert!(matches!(sh(d, "exit 0", None).recv_timeout(SOON), Ok(End::Exit(_))));
    }
}
