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
//! - **Open and notify** (45, 46): `xdg-open TARGET` and `notify-send TITLE BODY` as
//!   children (`procs::run`: a cancel kills them); the answer has the exit code.

use super::{Cancel, post, status};
use crate::completion::Waiter;
use std::sync::{Arc, Mutex};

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

/// Drop the system clipboard (arboard hands its contents to a clipboard manager).
pub fn stop() {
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

/// Kinds 45 and 46: `xdg-open TARGET`, `notify-send TITLE BODY` (`text` is
/// `title\0body`); 200 with the exit code in `num`.
pub fn launch(w: Waiter, notify: bool, text: &str) -> Arc<Cancel> {
    let argv: Vec<String> = if notify {
        let (t, b) = text.split_once('\0').unwrap_or((text, ""));
        vec!["notify-send".into(), t.into(), b.into()]
    } else {
        vec!["xdg-open".into(), text.into()]
    };
    let c = Cancel::new();
    let cc = c.clone();
    let q = super::queue();
    super::submit(move || {
        let (st, num, t, _) = if cc.is_canceled() { (status::CANCELED, 0, Vec::new(), Vec::new()) } else { super::procs::run("", &argv, Vec::new(), 1 << 20, &cc) };
        post(&q, w, st, num & 0xFFFF_FFFF, t, Vec::new());
    });
    c
}
