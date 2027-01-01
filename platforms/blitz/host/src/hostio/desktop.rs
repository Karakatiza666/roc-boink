//! The desktop around the app (call kinds 35, 40, 41, 45, 46; blitz-design.md 6.4).
//!
//! - **Clipboard.** In a window, the system clipboard through arboard (X11, or Wayland's
//!   data-control protocol; XWayland's clipboard on compositors without it). Everywhere
//!   else (`--boink-run`, the script drivers, the harness) an in-memory clipboard of the
//!   app's own, so tests never touch the user's clipboard. Kinds 40 and 41 and Blitz's
//!   copy and paste in text fields (`ShellProvider`) use the same one.
//! - **File chooser** (kind 35): `BOINK_CHOOSER` answers when it is set (a path, or
//!   `dismiss`), headless or not; else, in a window, rfd's dialog (the xdg desktop portal,
//!   zenity as rfd's fallback) on a thread of its own, so the main thread never blocks in
//!   a modal call. Headless without `BOINK_CHOOSER`: status 6.
//! - **Open and notify** (45, 46): `xdg-open TARGET` and `notify-send -- TITLE BODY` on Linux,
//!   `open TARGET` and `osascript` on macOS, `ShellExecuteW` for an open on Windows, which has no
//!   notifications (`on_system`). Each is a
//!   child on its own (`detached.rs`): no cancel, leave or quit ends it, it holds no pool thread
//!   and its output is not read. The answer has the exit code. An opener that still runs after
//!   `OPEN_LIMIT` has handed the target over: 200 with code 0; a notification's answer is its
//!   tool's end. No shell: each text is one argument. And no text is an option (OP2): notify-send
//!   takes `--` (GOption); xdg-open takes none, so a target with a leading `-` starts nothing
//!   (status 6). The target's scheme is not checked: the app's code chose it.
//! - **Links** (`open_link`): the URL of a clicked link that `links.rs` lets through, opened the
//!   same way, only in a window.
//!
//! The unit tests and the spec host start none of these tools: they record the arguments
//! (`links::testing::STARTED`), with the names of the Linux tools on every system.

use super::{Cancel, post, status};
use crate::completion::Waiter;
use std::sync::{Arc, Mutex};
#[cfg(not(any(test, feature = "spec")))]
use super::detached::{Detached, End};

/// How long `Desktop.open!` waits for the opener's exit code. xdg-open ends once it handed the
/// target over, or with an error, also when a cold disk or a desktop service that has to start
/// takes it seconds; one that is still there then became the browser and runs until the user
/// closes it. A shorter limit calls a slow error a success; a longer one only keeps the app's
/// task waiting.
#[cfg(not(any(test, feature = "spec")))]
const OPEN_LIMIT: std::time::Duration = std::time::Duration::from_secs(5);

#[cfg(not(any(test, feature = "spec")))]
static TOOLS: Detached = Detached::new();

enum Clip {
    Memory(String),
    System(arboard::Clipboard),
}

static CLIP: Mutex<Option<Clip>> = Mutex::new(None);
static SYSTEM: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Use the system clipboard from now on (the window). It is opened at its first use; the
/// in-memory one when arboard cannot reach a clipboard.
pub fn use_system_clipboard() {
    SYSTEM.store(true, std::sync::atomic::Ordering::Relaxed);
}

fn clip_of(g: &mut Option<Clip>) -> &mut Clip {
    g.get_or_insert_with(|| {
        if SYSTEM.load(std::sync::atomic::Ordering::Relaxed) {
            match arboard::Clipboard::new() {
                Ok(c) => return Clip::System(c),
                Err(e) => eprintln!("[host] no system clipboard ({e}); the app gets a clipboard of its own"),
            }
        }
        Clip::Memory(String::new())
    })
}

/// The clipboard's text; None when it holds none.
pub fn clipboard_text() -> Option<String> {
    let mut g = CLIP.lock().unwrap_or_else(|e| e.into_inner());
    match clip_of(&mut g) {
        Clip::Memory(s) => (!s.is_empty()).then(|| s.clone()),
        Clip::System(c) => c.get_text().ok().filter(|s| !s.is_empty()),
    }
}

pub fn set_clipboard_text(text: &str) {
    let mut g = CLIP.lock().unwrap_or_else(|e| e.into_inner());
    match clip_of(&mut g) {
        Clip::Memory(s) => *s = text.to_string(),
        Clip::System(c) => {
            if let Err(e) = c.set_text(text.to_string()) {
                eprintln!("[host] clipboard: {e}");
            }
        }
    }
}

/// Drop the system clipboard (arboard hands its contents to a clipboard manager), and stop
/// waiting for the tools (they run on).
pub fn stop() {
    #[cfg(not(any(test, feature = "spec")))]
    TOOLS.stop();
    let mut g = CLIP.lock().unwrap_or_else(|e| e.into_inner());
    if matches!(g.as_ref(), Some(Clip::System(_))) {
        *g = None;
    }
}

/// Kind 35: `text` is `title\0default\0label\0exts,...` (pairs repeat); `what` 0 open,
/// 1 save, 2 a directory. 200 with the path, 7 dismissed, 6 no chooser.
pub fn choose(w: Waiter, what: u64, text: &str) -> Arc<Cancel> {
    let c = Cancel::new();
    let q = super::queue();
    if let Ok(v) = std::env::var("BOINK_CHOOSER") {
        if v == "dismiss" {
            post(&q, w, status::EMPTY, 0, Vec::new(), Vec::new());
        } else {
            post(&q, w, status::OK, 0, v, Vec::new());
        }
        return c;
    }
    if !super::in_window() {
        post(&q, w, status::FAILED, 0, "no file chooser without a window (set BOINK_CHOOSER)", Vec::new());
        return c;
    }
    let f: Vec<String> = text.split('\0').map(String::from).collect();
    let title = f.first().cloned().unwrap_or_default();
    let default = f.get(1).cloned().unwrap_or_default();
    let filters: Vec<(String, Vec<String>)> = f.get(2..).unwrap_or(&[]).chunks(2).filter(|p| p.len() == 2).map(|p| (p[0].clone(), p[1].split(',').filter(|e| !e.is_empty()).map(String::from).collect())).collect();
    let cc = c.clone();
    // Its own thread, never joined: a dialog cannot be interrupted (the answer of a
    // canceled one is dropped as stale).
    let r = std::thread::Builder::new().name("boink-dialog".into()).spawn(move || {
        let mut d = rfd::FileDialog::new();
        if !title.is_empty() {
            d = d.set_title(&title);
        }
        if !default.is_empty() {
            d = d.set_file_name(&default);
        }
        for (label, exts) in &filters {
            d = d.add_filter(label, exts);
        }
        let picked = match what {
            1 => d.save_file(),
            2 => d.pick_folder(),
            _ => d.pick_file(),
        };
        if cc.is_canceled() {
            return post(&q, w, status::CANCELED, 0, Vec::new(), Vec::new());
        }
        match picked {
            Some(p) => post(&q, w, status::OK, 0, p.to_string_lossy().into_owned(), Vec::new()),
            None => post(&q, w, status::EMPTY, 0, Vec::new(), Vec::new()),
        }
    });
    if r.is_err() {
        post(&super::queue(), w, status::FAILED, 0, "cannot start the dialog thread", Vec::new());
    }
    c
}

/// The command that opens `target`: one argument, never an option (xdg-open reads any leading
/// `-` as one and has no `--`). Err: why nothing is started.
fn open_argv(target: &str) -> Result<Vec<String>, &'static str> {
    if target.starts_with('-') && !crate::store::mutant("open-option") {
        return Err("a target with a leading - is not opened (xdg-open reads it as an option)");
    }
    Ok(vec!["xdg-open".into(), target.into()])
}

/// The command of kind 45 (`text`: the target) or 46 (`text`: `title\0body`).
pub fn argv(notify: bool, text: &str) -> Result<Vec<String>, &'static str> {
    if !notify {
        return open_argv(text);
    }
    let (t, b) = text.split_once('\0').unwrap_or((text, ""));
    Ok(vec!["notify-send".into(), "--".into(), t.into(), b.into()])
}

/// The first word of the command that `run` hands to `ShellExecuteW` and not to a process.
const SHELL_EXECUTE: &str = "ShellExecuteW";

const NO_NOTIFY: &str = "desktop notifications are not supported on Windows";

/// The script of a macOS notification: the title and the body are arguments of the script, so
/// no text of the app is part of its source.
const MAC_NOTIFY: &str = "on run argv\ndisplay notification (item 2 of argv) with title (item 1 of argv)\nend run";

/// The command on the system `os` (`std::env::consts::OS`) that does what the Linux command
/// `argv` (of `argv()`) does. Err: the system cannot do it.
#[cfg_attr(feature = "spec", allow(dead_code))]
fn on_system(mut argv: Vec<String>, os: &str) -> Result<Vec<String>, &'static str> {
    let notify = argv[0] == "notify-send";
    match os {
        "macos" if notify => {
            argv.splice(0..1, ["osascript".into(), "-e".into(), MAC_NOTIFY.into()]);
        }
        "macos" => argv[0] = "open".into(),
        "windows" if notify => return Err(NO_NOTIFY),
        "windows" => argv[0] = SHELL_EXECUTE.into(),
        _ => {}
    }
    Ok(argv)
}

/// Run a command of `on_system`; `answer` as for `Detached::start`.
#[cfg(not(any(test, feature = "spec")))]
fn run(argv: Vec<String>, limit: Option<std::time::Duration>, answer: impl FnOnce(End) + Send + 'static) {
    #[cfg(windows)]
    if argv[0] == SHELL_EXECUTE {
        return shell_execute(argv[1].clone(), answer);
    }
    TOOLS.start(argv, limit, answer);
}

/// Open `target` in its default app, on a thread of its own: the call can block while the
/// system starts that app. A success is an exit code 0.
#[cfg(all(windows, not(any(test, feature = "spec"))))]
fn shell_execute(target: String, answer: impl FnOnce(End) + Send + 'static) {
    use std::os::windows::process::ExitStatusExt;
    use windows_sys::Win32::UI::Shell::ShellExecuteW;
    use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

    // The thread gets `answer` by a channel, so that a thread that cannot start leaves it here.
    let (tx, rx) = std::sync::mpsc::channel::<Box<dyn FnOnce(End) + Send>>();
    let spawned = std::thread::Builder::new().name("boink-open".into()).spawn(move || {
        let Ok(answer) = rx.recv() else { return };
        let wide: Vec<u16> = target.encode_utf16().chain([0]).collect();
        let null = std::ptr::null();
        // A null verb is the default verb of the file type. A result over 32 is a success.
        let r = unsafe { ShellExecuteW(std::ptr::null_mut(), null, wide.as_ptr(), null, null, SW_SHOWNORMAL) };
        answer(if r as usize > 32 { End::Exit(std::process::ExitStatus::from_raw(0)) } else { End::Failed(std::io::Error::last_os_error()) });
    });
    match spawned {
        Ok(_) => drop(tx.send(Box::new(answer))),
        Err(e) => answer(End::Failed(e)),
    }
}

/// Kinds 45 and 46: 200 with the exit code in `num`; 6 with the reason when the text would
/// be an option. A cancel only drops the answer (it is stale then): the tool is on its own.
pub fn launch(w: Waiter, notify: bool, text: &str) -> Arc<Cancel> {
    let c = Cancel::new();
    let q = super::queue();
    match argv(notify, text) {
        Err(why) => post(&q, w, status::FAILED, 0, why, Vec::new()),
        #[cfg(any(test, feature = "spec"))]
        Ok(argv) => {
            record(argv);
            post(&q, w, status::OK, 0, Vec::new(), Vec::new());
        }
        #[cfg(not(any(test, feature = "spec")))]
        Ok(argv) => match on_system(argv, std::env::consts::OS) {
            Err(why) => post(&q, w, status::FAILED, 0, why, Vec::new()),
            Ok(argv) => {
                let tool = argv[0].clone();
                run(argv, (!notify).then_some(OPEN_LIMIT), move |end| {
                    let (st, code, why) = match end {
                        End::Exit(st) => (status::OK, super::procs::exit_code(st) as u32, Vec::new()),
                        End::Running => (status::OK, 0, Vec::new()),
                        End::Failed(e) => {
                            let (st, _, why, _) = super::procs::spawn_err(&tool, &e);
                            (st, 0, why)
                        }
                    };
                    post(&q, w, st, code as u64, why, Vec::new());
                });
            }
        },
    }
    c
}

/// A notification that no task waits for (a `Notify` post at its time). A tool that cannot show
/// it is one log line.
pub fn notify_unwaited(title: &str, body: &str) {
    let Ok(argv) = argv(true, &format!("{title}\0{body}")) else { return };
    #[cfg(any(test, feature = "spec"))]
    record(argv);
    #[cfg(not(any(test, feature = "spec")))]
    {
        let failed = |why: String| crate::links::report(format!("a waiting notification was not shown: {why}"));
        match on_system(argv, std::env::consts::OS) {
            Err(why) => failed(why.into()),
            Ok(argv) => run(argv, None, move |end| match end {
                End::Exit(st) if !st.success() => failed(format!("the notification program failed ({st})")),
                End::Failed(e) => failed(super::kind_name(&e)),
                End::Exit(_) | End::Running => {}
            }),
        }
    }
}

/// A clicked link's URL (`links.rs`), in its default app. Without a window nothing is opened
/// (as the clipboard and the file chooser, a headless run stays off the user's desktop); what
/// does not work is one log line.
pub fn open_link(url: &str) {
    match open_argv(url) {
        Err(why) => crate::links::report(format!("link not opened: {url} ({why})")),
        #[cfg(any(test, feature = "spec"))]
        Ok(argv) => record(argv),
        #[cfg(not(any(test, feature = "spec")))]
        Ok(argv) => {
            if super::in_window() {
                // An open is possible on every system.
                let Ok(argv) = on_system(argv, std::env::consts::OS) else { return };
                run(argv.clone(), Some(OPEN_LIMIT), move |end| match end {
                    End::Exit(st) if !st.success() => crate::links::report(format!("link not opened: {} ({}: {st})", argv[argv.len() - 1], argv[0])),
                    End::Failed(e) => crate::links::report(format!("link not opened: {} ({}: {})", argv[argv.len() - 1], argv[0], super::kind_name(&e))),
                    End::Exit(_) | End::Running => {}
                });
            } else {
                crate::links::report(format!("link not opened: {url} (no window)"));
            }
        }
    }
}

#[cfg(any(test, feature = "spec"))]
fn record(argv: Vec<String>) {
    crate::links::testing::STARTED.with_borrow_mut(|s| s.push(argv));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(w: &[&str]) -> Result<Vec<String>, &'static str> {
        Ok(w.iter().map(|s| s.to_string()).collect())
    }

    /// OP2: a target is xdg-open's one argument, any scheme, or starts nothing.
    #[test]
    fn a_target_is_never_an_option() {
        for t in ["https://a.example/?q=b c&d;$(touch x)`touch y`|z", "my-app:run", "file:///a", "/home/a b", "./-x", " -x", "\u{2212}x", "", "a -x", "a\n-x"] {
            assert_eq!(argv(false, t), words(&["xdg-open", t]), "{t:?}");
        }
        for t in ["-", "--", "-x", "--help", "--version", "--manual", "-https://a.example/", "--\n"] {
            assert!(argv(false, t).is_err(), "{t:?}");
        }
    }

    /// OP2: the title and the body come after `--`, each one argument.
    #[test]
    fn a_notification_is_never_an_option() {
        for (t, b) in [("Saved", "notes.txt"), ("--help", "-b"), ("-t", "5"), ("--", "--"), ("-", ""), ("", "-x"), ("a; touch x", "$(touch y)"), ("a b", "c\nd")] {
            assert_eq!(argv(true, &format!("{t}\0{b}")), words(&["notify-send", "--", t, b]), "{t:?} {b:?}");
        }
        assert_eq!(argv(true, "--help"), words(&["notify-send", "--", "--help", ""]));
    }

    #[test]
    fn each_system_gets_its_own_tools() {
        let open = argv(false, "https://a.example/").unwrap();
        let note = argv(true, "Saved\0-b").unwrap();
        for (os, got_open, got_note) in [
            ("linux", words(&["xdg-open", "https://a.example/"]), words(&["notify-send", "--", "Saved", "-b"])),
            ("macos", words(&["open", "https://a.example/"]), words(&["osascript", "-e", MAC_NOTIFY, "--", "Saved", "-b"])),
            ("windows", words(&[SHELL_EXECUTE, "https://a.example/"]), Err(NO_NOTIFY)),
        ] {
            assert_eq!(on_system(open.clone(), os), got_open, "{os}");
            assert_eq!(on_system(note.clone(), os), got_note, "{os}");
        }
    }

    /// `open_link` goes through the same command, so a URL that starts with `-` (no parsed
    /// URL does) would start nothing either.
    #[test]
    fn a_link_is_never_an_option() {
        open_link("--help");
        open_link("https://a.example/");
        assert_eq!(crate::links::testing::STARTED.take(), [["xdg-open", "https://a.example/"]]);
        assert_eq!(crate::links::testing::REPORTS.take().len(), 1);
    }
}
