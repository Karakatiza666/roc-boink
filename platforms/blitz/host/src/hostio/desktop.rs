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
//! - **Open and notify** (45, 46): `xdg-open TARGET` and `notify-send -- TITLE BODY`, each a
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
//! (`links::testing::STARTED`).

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
        Ok(argv) => {
            let tool = argv[0].clone();
            TOOLS.start(argv, (!notify).then_some(OPEN_LIMIT), move |end| {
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
    }
    c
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
                TOOLS.start(argv.clone(), Some(OPEN_LIMIT), move |end| match end {
                    End::Exit(st) if !st.success() => crate::links::report(format!("link not opened: {} ({}: {st})", argv[1], argv[0])),
                    End::Failed(e) => crate::links::report(format!("link not opened: {} ({}: {})", argv[1], argv[0], super::kind_name(&e))),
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
