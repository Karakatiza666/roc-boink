//! The headless real runner (milestone M4; the DVUI host's `--run`): `app --boink-run
//! [ARGS...]` mounts the app on the text DOM with no window and runs its tasks on the
//! real host (wall clock, HTTP, WebSockets, files, processes, stdin and stdout threads)
//! until `io.exit!(code)` or until nothing can happen any more (no runnable task, no
//! timer, no IO wait: a window would wait for the user here, a headless run ends). Then
//! R17: every task is canceled, the loop runs up to 2 s (defers apply, sockets close),
//! the IO threads end, standard output is flushed, and the process exits with the code (0
//! without `exit!`). Tool-mode apps (`lines`, `stdio`) are CLI programs this way.
//!
//! `BOINK_CHECK=1` (or `--boink-check`) adds the render law after every turn and the exit
//! check on standard error (`[host] exit check: ...`): 0 live Roc allocations (the leak of
//! abandoned tasks allowed), 0 tasks, one thread, the file descriptors of the start, no
//! misused completion; a failed check makes the exit code 70. `BOINK_TRACE=1` prints the
//! task trace on standard error.

use crate::engine;
use crate::roc;
use crate::tasks;
use crate::view;
use std::time::{Duration, Instant};

fn count_dir(path: &str) -> usize {
    std::fs::read_dir(path).map(|d| d.count()).unwrap_or(0)
}

fn env_on(name: &str) -> bool {
    std::env::var(name).is_ok_and(|v| !v.is_empty() && v != "0")
}

/// Run the app headless; the process's exit code.
pub fn run(args: &[String], check_flag: bool) -> i32 {
    let check = check_flag || env_on("BOINK_CHECK");
    let fds0 = count_dir("/proc/self/fd");
    engine::init(check);
    engine::start(&args.join("\n"));
    view::flush();
    tasks::enable_real_as(crate::completion::Waker::headless(), false, true);
    while tasks::exit_code().is_none() && !tasks::idle() {
        tasks::real_turn(1_000_000_000);
    }
    let failure = tasks::take_failure();
    let clean = tasks::shutdown();
    let code = tasks::exit_code().unwrap_or(0) as i32;
    let counts = tasks::counts();
    let misuse = tasks::misuse();
    let abandoned = tasks::abandoned() + engine::keep_abandoned();
    let failure = failure.or_else(tasks::take_failure);
    engine::unmount();
    view::flush();
    let nodes = view::v().dom.order().len() - 1;
    engine::deinit();
    tasks::deinit();
    if let Some(m) = &failure {
        eprintln!("[host] {m}");
    }
    if !check {
        return code;
    }
    // Pool and connection threads were joined; the stdin reader ends at the end of input.
    let until = Instant::now() + Duration::from_secs(3);
    let mut threads = count_dir("/proc/self/task");
    while threads > 1 && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(10));
        threads = count_dir("/proc/self/task");
    }
    let fds = count_dir("/proc/self/fd");
    let live = roc::live();
    let live_ok = live == 0 || abandoned > 0;
    eprintln!(
        "[host] exit check: code {code}, live {live}{}, tasks {}, tree nodes {nodes}, threads {threads}, fds {fds} (start {fds0}); {} tasks started, {} completions applied, {} stale dropped, {misuse} misused",
        if abandoned > 0 { " (abandoned tasks leak)" } else { "" },
        if clean { "0" } else { "left" },
        counts.started,
        counts.applied,
        counts.stale,
    );
    let ok = failure.is_none() && live_ok && clean && nodes == 0 && threads == 1 && fds == fds0 && misuse == 0;
    if !ok {
        eprintln!("[host] exit check FAILED");
        return 70;
    }
    code
}
