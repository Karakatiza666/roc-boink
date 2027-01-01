//! Dev mode, levels 1 and 3 (docs/TEMPLATES_DESIGN.md 12.1, steps D3 and D4c;
//! docs/gpu/blitz-design.md 12, "Sets and dev mode", "Dev mode level 3";
//! docs/DEV-MODEL-KEEP.md): the host's half of `boink dev --host=blitz app.roc`.
//!
//! boink builds the app after each change; when the build is good it sends SIGTERM to
//! the running app, waits at most 5 s (then SIGKILL), and starts the new executable with
//! `BOINK_DEV_STATE=<app dir>/.boink/<app>/dev-state`. When a build fails it writes the
//! report (the text `boink check` prints, no colours) to `dev-error` next to the state
//! file, and empties or deletes it after the next good build; the old app keeps running.
//!
//! With `BOINK_DEV_STATE` unset nothing here runs. With it set:
//!
//! - **Start.** The state file is read: one record per line, `key value...`, unknown keys
//!   ignored. `window KEY X Y W H [maximized]` restores a window when it opens: KEY is
//!   the `id` of its `boink-window` element (else `main` for the main window, `window<K>`
//!   for another), X and Y its outer position in logical px or `-` (Wayland places
//!   windows itself: then only the size), W and H the size of its content area in
//!   logical px. A missing or unreadable file is a fresh start (boink may delete it).
//! - **SIGTERM.** The handler only sets a flag and pokes a wakeup (async-signal-safe);
//!   the watch thread wakes the loop, and the loop's turn writes the state file and
//!   ends the app through the normal shutdown, exit 0. No Roc runs on the signal.
//! - **The quit file** (the fallback where there is no SIGTERM: Windows; it works on
//!   every OS). When a file named as the state file plus `.quit` (`dev-state.quit`)
//!   appears next to it, the host does what SIGTERM does: the loop's turn writes the
//!   state and the app ends through the normal shutdown, exit 0. The watch thread looks
//!   for it at each poll (`POLL_MS`). After writing the state the host deletes the quit
//!   file, so its going away tells boink that the state is written; the process exit
//!   follows. A quit file that is there when the app starts is stale: deleted, ignored.
//! - **Errors.** The watch thread polls the stamp of `dev-error` (`POLL_MS`); when it
//!   changed, the loop reads it. Text in it is shown over every window as an element the
//!   host adds to each window's document next to `<body>` (`blitzview` `set_overlay`):
//!   not in the app's DOM (the render law and `canon` read `<body>` only), not in the op
//!   list, no Roc. An empty or missing file removes it.
//! - **The model (level 3).** Before the state file, the loop's turn saves the model with
//!   `roc_keep_save` (the app's `keep.save`; the `keep` flavor of the platform) to
//!   `<state>.model` (a temporary file renamed over it), and the state file gets
//!   `model <bytes>`. A flavor without `keep` says `no keep`: no model file (an old one
//!   is deleted). At the start, when `<state>.model` is there, `init!` runs as on a fresh
//!   start and `roc_keep_load(text, fresh)` gives the model the view mounts with
//!   (`kept_model`, called by the engine between `roc_init` and the mount). stderr:
//!   `[host] dev: model kept (N bytes)` or `[host] dev: model not kept: <reason>`; a
//!   "not kept" also shows a notice over every window for `NOTICE_MS` (a banner that
//!   takes no pointer, `blitzview` `set_notice`). Tasks `init!` started run after the
//!   mount (they are recorded until the real host starts), so their writes reach the
//!   kept model.
//!
//! - **New markup (level 2; the dev host only: cargo feature `dev`, whose engine has
//!   `devSwap`).** The watch thread polls the stamp of `dev-specs` next to the state file
//!   (`POLL_MS`, 50 ms in the dev host). boink writes it (a `.tmp` renamed over it) when only
//!   the root template's markup changed: the line `specs <build> <seq>`, then the bytes of
//!   zig/boink/src/markup.zig `encode`, always against the build's first spec. The watch
//!   compares the stamp and the first line (`specs_key`): a write of the same length in
//!   one mtime tick, on a reused inode, still has a new `<seq>`. When either changed, the
//!   loop reads it; `<build>` must equal `BOINK_DEV_BUILD` (any build
//!   when that is unset). The engine swaps the root op list and mounts it with the model
//!   it holds: the windows, their places and the model stay. The render law stops after a
//!   swap (its static render is the build's). A poll with no change asks for no frame.
//!   The first frame of a window after a swap prints its save-to-paint time: from the
//!   file's mtime to the end of that frame's render (`painted`).
//!
//! - **Assets.** A new first line `assets <seq>` of `dev-assets` next to the state file: the other
//!   lines are paths of `assets/` that changed. The tasks that watch them hear of it, and
//!   `<seq> 1`, or `<seq> 0` when no task took them, goes into `dev-assets-taken`.
//!
//! - **`boink ask`.** `dev-ask` next to the state file: `ask N WORDS` (zig/boink/src/ask.zig). The answer goes into
//!   `dev-answer`: `N ok` or `N error`, a line end, and the bytes: a text, or the PNG of the main window, painted on
//!   the CPU with the pixels of its GPU surfaces.
//!
//! The headless harness (`--boink-ui`) runs the same code: the windows are its documents
//! (sizes only), its `wait` and `until` steps take the signal and the error file.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

/// How often the watch thread looks at the stamp of `dev-error` (and `dev-specs`).
/// The dev host polls `dev-specs` often: a level-2 edit should paint in about 50 ms.
pub const POLL_MS: i32 = 50;

/// How long the "model not kept" notice stays over the windows.
pub const NOTICE_MS: u64 = 4000;

pub use crate::dev::Geo;

struct Dev {
    state: PathBuf,
    error: PathBuf,
    /// `<state>.quit`: its appearance ends the app as SIGTERM does.
    quit: PathBuf,
    /// `<state>.model`: the model the last app saved (level 3).
    model: PathBuf,
    /// The state file's `model <bytes>`: the length of the model file it was written with.
    model_len: Option<usize>,
    restore: HashMap<String, Geo>,
    /// `dev-specs`: new markup from boink (level 2, the dev host).
    specs: PathBuf,
    /// `dev-assets`: the changed files of `assets/`.
    assets: PathBuf,
    /// `BOINK_DEV_BUILD`: the build number boink gave this app (None: any).
    build: Option<String>,
}

static DEV: OnceLock<Dev> = OnceLock::new();
/// SIGTERM came (set by the handler).
static TERM: AtomicBool = AtomicBool::new(false);
/// The stamp of `dev-error` changed since the loop last read it (set by the watch thread).
static ERROR_CHANGED: AtomicBool = AtomicBool::new(true);
/// The stamp of `dev-specs` changed since the loop last read it (level 2).
static SPECS_CHANGED: AtomicBool = AtomicBool::new(false);
/// The stamp of `dev-assets` changed, or no task took the last paths yet.
static ASSETS_CHANGED: AtomicBool = AtomicBool::new(false);
/// The last message of `dev-assets`: its number, when it came, and whether it has its answer.
static ASSETS: Mutex<Option<(u32, Instant, bool)>> = Mutex::new(None);
/// How long a message waits for the watch of a task, which an app at its start may not have yet.
const ASSETS_WAIT: Duration = Duration::from_secs(1);
/// The last `dev-ask`, until the loop takes it, and the number of the last one it took.
static ASK: Mutex<Option<String>> = Mutex::new(None);
static ASKED: Mutex<u32> = Mutex::new(0);
/// The ask that waits for the frames of a `step`, and when it ends without the rest.
static STEP: Mutex<Option<(u32, Instant)>> = Mutex::new(None);
/// `boink ask picture` paints now.
static PICTURE: AtomicBool = AtomicBool::new(false);
/// The last swap not painted yet: its seq and the mtime of its `dev-specs` (level 2).
static SWAPPED: Mutex<Option<(String, std::time::SystemTime)>> = Mutex::new(None);
/// The quit file was seen: SIGTERM's path runs, and `save` deletes the file.
static QUIT: AtomicBool = AtomicBool::new(false);
/// The watch thread should end.
static STOP: AtomicBool = AtomicBool::new(false);
/// The handler's wakeup: the watch thread waits on it.
static WAKE: OnceLock<crate::hostio::os::Wake> = OnceLock::new();
static THREAD: Mutex<Option<std::thread::JoinHandle<()>>> = Mutex::new(None);
/// The overlay's text now (None: none shown).
static SHOWN: Mutex<Option<String>> = Mutex::new(None);
/// The "model not kept" notice: its text, and when it goes (None: not shown yet).
static NOTICE: Mutex<Option<(String, Option<Instant>)>> = Mutex::new(None);

fn num(v: f64) -> String {
    if v.fract() == 0.0 { format!("{}", v as i64) } else { format!("{v:.2}") }
}

/// The state file's text for these windows and the length of the model file (None: no
/// model saved).
pub fn format(geos: &[Geo], model: Option<usize>) -> String {
    let mut out = String::from("# boink dev: the Blitz host's state (docs/gpu/blitz-design.md 12)\n");
    if let Some(n) = model {
        out.push_str(&format!("model {n}\n"));
    }
    for g in geos {
        let (x, y) = g.pos.map_or(("-".to_string(), "-".to_string()), |(x, y)| (num(x), num(y)));
        out.push_str(&format!("window {} {x} {y} {} {}{}\n", g.key, num(g.size.0), num(g.size.1), if g.maximized { " maximized" } else { "" }));
    }
    out
}

/// The `model <bytes>` record of a state file's text (the last one wins).
pub fn parse_model(text: &str) -> Option<usize> {
    text.lines().filter_map(|l| l.strip_prefix("model ")).filter_map(|v| v.trim().parse().ok()).last()
}

/// The windows of a state file's text. Unknown keys, comments and malformed records
/// are skipped.
pub fn parse(text: &str) -> Vec<Geo> {
    let mut out = Vec::new();
    for line in text.lines() {
        let w: Vec<&str> = line.split_whitespace().collect();
        if w.len() < 6 || w[0] != "window" {
            continue;
        }
        let f = |s: &str| s.parse::<f64>().ok().filter(|v| v.is_finite());
        let pos = match (f(w[2]), f(w[3])) {
            (Some(x), Some(y)) => Some((x, y)),
            _ => None,
        };
        let (Some(wd), Some(ht)) = (f(w[4]), f(w[5])) else { continue };
        if wd < 1.0 || ht < 1.0 {
            continue;
        }
        out.push(Geo { key: w[1].to_string(), pos, size: (wd, ht), maximized: w[6..].contains(&"maximized") });
    }
    out
}

/// Turn dev mode on when `BOINK_DEV_STATE` is set: read the state file and install the
/// SIGTERM handler. `main` calls it before the window or the harness starts (a SIGTERM
/// before it ends the process as by default; the state is not written then); the other
/// modes (`--boink-run`, `--script`, `--boink-script`) do not, so SIGTERM ends them as before.
/// True when on.
pub fn init() -> bool {
    let Some(state) = std::env::var_os("BOINK_DEV_STATE").filter(|v| !v.is_empty()).map(PathBuf::from) else { return false };
    let error = state.parent().unwrap_or(Path::new(".")).join("dev-error");
    let mut quit = state.clone().into_os_string();
    quit.push(".quit");
    let quit = PathBuf::from(quit);
    if quit.exists() {
        let _ = std::fs::remove_file(&quit);
        eprintln!("[host] dev: removed a stale {}", quit.display());
    }
    let text = std::fs::read_to_string(&state).unwrap_or_default();
    let restore: HashMap<String, Geo> = parse(&text).into_iter().map(|g| (g.key.clone(), g)).collect();
    let model_len = parse_model(&text);
    let mut model = state.clone().into_os_string();
    model.push(".model");
    let model = PathBuf::from(model);
    let _ = WAKE.set(crate::hostio::os::Wake::new());
    install_term();
    eprintln!("[host] dev: state {} ({} windows), errors from {}, quit file {}", state.display(), restore.len(), error.display(), quit.display());
    let specs = state.parent().unwrap_or(Path::new(".")).join("dev-specs");
    let assets = state.parent().unwrap_or(Path::new(".")).join("dev-assets");
    let build = std::env::var("BOINK_DEV_BUILD").ok().filter(|v| !v.is_empty());
    eprintln!("[host] dev: markup from {} (build {})", specs.display(), build.as_deref().unwrap_or("any"));
    let _ = DEV.set(Dev {
        state,
        error,
        quit,
        model,
        model_len,
        restore,
        specs,
        assets,
        build,
    });
    true
}

pub fn on() -> bool {
    DEV.get().is_some()
}

#[cfg(unix)]
extern "C" fn on_term(_sig: libc::c_int) {
    TERM.store(true, Ordering::SeqCst);
    if let Some(w) = WAKE.get() {
        w.poke();
    }
}

#[cfg(unix)]
fn install_term() {
    unsafe {
        let mut sa: libc::sigaction = std::mem::zeroed();
        sa.sa_sigaction = on_term as *const () as usize;
        sa.sa_flags = libc::SA_RESTART;
        libc::sigemptyset(&mut sa.sa_mask);
        libc::sigaction(libc::SIGTERM, &sa, std::ptr::null_mut());
    }
}

/// No SIGTERM on Windows (boink ends the process there); the error overlay works.
#[cfg(not(unix))]
fn install_term() {}

/// Start the watch thread: it wakes the loop with `wake` on SIGTERM, when the stamp
/// of `dev-error` changed and when the quit file appeared. Nothing when dev mode is off.
pub fn watch(wake: Arc<dyn Fn() + Send + Sync>) {
    let Some(d) = DEV.get() else { return };
    let path = d.error.clone();
    let quit = d.quit.clone();
    let specs = d.specs.clone();
    let assets = d.assets.clone();
    let t = std::thread::Builder::new()
        .name("boink-dev".into())
        .spawn(move || {
            let mut last = stamp_of(&path);
            // None: a file there at the start is read once (its build number decides).
            let mut last_specs = None;
            let mut last_assets = None;
            let mut last_ask = String::new();
            loop {
                let poked = match WAKE.get() {
                    Some(w) => w.wait(POLL_MS),
                    None => {
                        std::thread::sleep(Duration::from_millis(POLL_MS as u64));
                        false
                    }
                };
                if STOP.load(Ordering::SeqCst) {
                    return;
                }
                let now = stamp_of(&path);
                let changed = now != last;
                last = now;
                if changed {
                    ERROR_CHANGED.store(true, Ordering::SeqCst);
                }
                let changed = {
                    let now = specs_key(&specs);
                    let c = specs_changed(&last_specs, &now);
                    last_specs = now;
                    if c {
                        SPECS_CHANGED.store(true, Ordering::SeqCst);
                    }
                    changed || c
                };
                let changed = {
                    let now = specs_key(&assets);
                    if specs_changed(&last_assets, &now) {
                        ASSETS_CHANGED.store(true, Ordering::SeqCst);
                    }
                    last_assets = now;
                    changed || ASSETS_CHANGED.load(Ordering::SeqCst)
                };
                let changed = {
                    let now = std::fs::read_to_string(specs.with_file_name("dev-ask")).unwrap_or_default();
                    let new = now != last_ask && !now.is_empty();
                    if new {
                        *ASK.lock().unwrap_or_else(|e| e.into_inner()) = Some(now.clone());
                    }
                    last_ask = now;
                    changed || new || STEP.lock().unwrap_or_else(|e| e.into_inner()).is_some()
                };
                // The quit file: as SIGTERM (once).
                let quit_now = !QUIT.load(Ordering::SeqCst) && quit.exists();
                if quit_now {
                    eprintln!("[host] dev: {} appeared: quitting as on SIGTERM", quit.display());
                    QUIT.store(true, Ordering::SeqCst);
                    TERM.store(true, Ordering::SeqCst);
                }
                if changed || quit_now || (poked && TERM.load(Ordering::SeqCst)) || notice_due() {
                    wake();
                }
            }
        })
        .expect("the dev watch thread");
    *THREAD.lock().unwrap_or_else(|e| e.into_inner()) = Some(t);
}

/// End the watch thread (before the process ends, so the exit checks see one thread).
/// A quit file still there (the state could not be written) is deleted.
pub fn stop() {
    let t = THREAD.lock().unwrap_or_else(|e| e.into_inner()).take();
    if let Some(t) = t {
        STOP.store(true, Ordering::SeqCst);
        if let Some(w) = WAKE.get() {
            w.poke();
        }
        let _ = t.join();
    }
    remove_quit();
}

/// Delete the quit file once it was seen (after the state is written).
fn remove_quit() {
    if let Some(d) = DEV.get() {
        if QUIT.swap(false, Ordering::SeqCst) {
            match std::fs::remove_file(&d.quit) {
                Ok(()) => eprintln!("[host] dev: removed {}", d.quit.display()),
                Err(e) => eprintln!("[host] dev: cannot remove {}: {e}", d.quit.display()),
            }
        }
    }
}

/// The quit file was seen and the state not written yet (the harness says which).
pub fn quit_seen() -> bool {
    QUIT.load(Ordering::SeqCst)
}

/// (mtime, inode, length) of a file; None when it is missing.
fn stamp_of(p: &Path) -> Option<(i128, u64, u64)> {
    let md = std::fs::metadata(p).ok()?;
    let (t, ino) = crate::hostio::os::stamp(&md);
    Some((t, ino, md.len()))
}

/// What the watch compares for `dev-specs`: its stamp and its first line (`specs <build>
/// <seq>`), so a new write with the same stamp is seen by its seq. None when it is missing.
type SpecsKey = ((i128, u64, u64), Vec<u8>);
fn specs_key(p: &Path) -> Option<SpecsKey> {
    use std::io::Read;
    let stamp = stamp_of(p)?;
    let mut buf = [0u8; 64];
    let n = std::fs::File::open(p).ok()?.read(&mut buf).ok()?;
    let line = buf[..n].split(|&c| c == b'\n').next().unwrap_or(&[]);
    Some((stamp, line.to_vec()))
}
/// The loop must read `dev-specs`: it is there and its key is not the last one.
fn specs_changed(last: &Option<SpecsKey>, now: &Option<SpecsKey>) -> bool {
    now.is_some() && now != last
}

/// SIGTERM came and was not taken yet (the harness's `wait` stops for it).
pub fn term_pending() -> bool {
    on() && TERM.load(Ordering::SeqCst)
}

/// SIGTERM came: write the state and end (true once).
pub fn take_term() -> bool {
    on() && TERM.swap(false, Ordering::SeqCst)
}

/// The error overlay's text after a change of `dev-error`: Some(Some(text)) to show
/// (the file has text), Some(None) to remove (empty or missing), None when nothing
/// changed since the last call. The first call reads the file.
pub fn error_change() -> Option<Option<String>> {
    let d = DEV.get()?;
    if !ERROR_CHANGED.swap(false, Ordering::SeqCst) {
        return None;
    }
    let text = std::fs::read(&d.error).map(|b| String::from_utf8_lossy(&b).into_owned()).unwrap_or_default();
    let text = text.trim_end().to_string();
    Some(if text.trim().is_empty() { None } else { Some(text) })
}

/// Read the error file now on the next `error_change` (the harness, which does not
/// wait for the watch thread's next look).
pub fn error_dirty() {
    ERROR_CHANGED.store(true, Ordering::SeqCst);
}

/// The place window KEY had when the last app wrote the state.
pub fn restored(key: &str) -> Option<Geo> {
    DEV.get()?.restore.get(key).cloned()
}

/// Write the model file and then the state file (each atomically: a temporary file
/// renamed over it). Main stack, outside the engine (the loop's turn, a harness step).
pub fn save(geos: &[Geo]) -> std::io::Result<()> {
    let Some(d) = DEV.get() else { return Ok(()) };
    if let Some(dir) = d.state.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let model = save_model(d)?;
    let tmp = d.state.with_extension("tmp");
    std::fs::write(&tmp, format(geos, model))?;
    std::fs::rename(&tmp, &d.state)?;
    eprintln!("[host] dev: wrote {} ({} windows)", d.state.display(), geos.len());
    // A quit by file: the file goes after the state is written (boink waits for that).
    remove_quit();
    Ok(())
}

/// Level 3: the model through `roc_keep_save` to `<state>.model`; its length, or None
/// when the app has no `keep` or its `save` failed (then no model file stays, so the next
/// build cannot load an older model).
fn save_model(d: &Dev) -> std::io::Result<Option<usize>> {
    match crate::engine::keep_save() {
        Ok(text) => {
            let mut tmp = d.model.clone().into_os_string();
            tmp.push(".tmp");
            let tmp = PathBuf::from(tmp);
            std::fs::write(&tmp, text.as_bytes())?;
            std::fs::rename(&tmp, &d.model)?;
            eprintln!("[host] dev: wrote {} ({} bytes)", d.model.display(), text.len());
            Ok(Some(text.len()))
        }
        Err(why) => {
            let _ = std::fs::remove_file(&d.model);
            eprintln!("[host] dev: model not saved: {why}");
            Ok(None)
        }
    }
}

/// Level 3, at the start (the engine, between `roc_init` and the mount): the model to
/// mount with. With `<state>.model` there: `roc_keep_load(text, fresh)`; the loaded model
/// when it reads the text (`fresh` is dropped), else `fresh` and the reason (stderr and
/// the notice). Without dev mode or a model file: `fresh`.
pub fn kept_model(fresh: crate::roc_platform_abi::RocBox) -> crate::roc_platform_abi::RocBox {
    let Some(d) = DEV.get() else { return fresh };
    let bytes = match std::fs::read(&d.model) {
        Ok(b) => b,
        Err(_) => return fresh,
    };
    let loaded = match (String::from_utf8(bytes), d.model_len) {
        (Err(_), _) => Err("the model file is not UTF-8".to_string()),
        (Ok(t), Some(n)) if n != t.len() => Err(format!("the model file has {} bytes, the state file says {n}", t.len())),
        (Ok(t), _) => crate::engine::keep_load(&t, fresh).map(|m| (m, t.len())),
    };
    match loaded {
        Ok((m, n)) => {
            crate::engine::drop_model(fresh);
            eprintln!("[host] dev: model kept ({n} bytes)");
            m
        }
        Err(why) => {
            let why = why.replace('\n', " ");
            eprintln!("[host] dev: model not kept: {why}");
            *NOTICE.lock().unwrap_or_else(|e| e.into_inner()) = Some((format!("Model not kept: {why}. The app started fresh."), None));
            fresh
        }
    }
}

/// The notice is shown and its time is up (the watch thread wakes the loop).
fn notice_due() -> bool {
    matches!(&*NOTICE.lock().unwrap_or_else(|e| e.into_inner()), Some((_, Some(until))) if Instant::now() >= *until)
}

/// Show the "model not kept" notice over every window once there are documents, and
/// remove it after `NOTICE_MS`. True when something changed (the windows need a frame).
pub fn apply_notice() -> bool {
    let mut n = NOTICE.lock().unwrap_or_else(|e| e.into_inner());
    let Some((text, until)) = n.as_mut() else { return false };
    let Some(all) = crate::view::v().blitz.as_mut() else { return false };
    match until {
        None => {
            all.set_notice(Some(text));
            *until = Some(Instant::now() + Duration::from_millis(NOTICE_MS));
            eprintln!("[host] dev: notice shown for {NOTICE_MS} ms");
            true
        }
        Some(t) if Instant::now() >= *t => {
            all.set_notice(None);
            *n = None;
            eprintln!("[host] dev: notice removed");
            true
        }
        Some(_) => false,
    }
}

/// The path of the error file (the harness's `dev error` line writes it).
pub fn error_path() -> Option<PathBuf> {
    DEV.get().map(|d| d.error.clone())
}

/// The key of window `k` of `all`: its `boink-window` element's `id`, else `main` or `window<K>`.
pub fn key_of(all: &crate::blitzview::Blitz, k: usize) -> String {
    let id = all.wins.get(k).and_then(|w| w.as_ref()).and_then(|v| v.el).and_then(|(d, n)| {
        let doc = all.wins.get(d)?.as_ref()?;
        doc.attr(n, "id").filter(|s| !s.is_empty() && !s.chars().any(char::is_whitespace))
    });
    id.unwrap_or_else(|| if k == 0 { "main".into() } else { format!("window{k}") })
}

/// The header and the specs of a `dev-specs` file: (build, seq, the bytes of `encode`).
pub fn parse_specs(bytes: &[u8]) -> Option<(&str, &str, &[u8])> {
    let nl = bytes.iter().position(|&c| c == b'\n')?;
    let head = std::str::from_utf8(&bytes[..nl]).ok()?;
    let mut w = head.split(' ');
    let (Some("specs"), Some(build), Some(seq), None) = (w.next(), w.next(), w.next(), w.next()) else { return None };
    Some((build, seq, &bytes[nl + 1..]))
}

/// Level 2, after a change of `dev-specs`: swap the root op list for the new markup and
/// apply its ops. True when the documents changed (the windows need a frame).
pub fn apply_specs() -> bool {
    let Some(d) = DEV.get() else { return false };
    if !SPECS_CHANGED.swap(false, Ordering::SeqCst) {
        return false;
    }
    let t = Instant::now();
    let mtime = std::fs::metadata(&d.specs).and_then(|m| m.modified()).ok();
    let Ok(bytes) = std::fs::read(&d.specs) else { return false };
    let Some((build, seq, data)) = parse_specs(&bytes) else {
        eprintln!("[host] dev: {} has no `specs <build> <seq>` line: ignored", d.specs.display());
        return false;
    };
    if d.build.as_deref().is_some_and(|b| b != build) {
        eprintln!("[host] dev: markup {seq} is for build {build}, this app is build {}: ignored", d.build.as_deref().unwrap_or(""));
        return false;
    }
    if !crate::engine::dev_swap(data) {
        eprintln!("[host] dev: markup {seq} does not fit this build: the view stays");
        return false;
    }
    let n0 = crate::view::v().applied;
    crate::view::flush();
    let ops = crate::view::v().applied - n0;
    // The static render (`View.render_in`) is the build's markup, not the new one.
    crate::view::v().law_on = false;
    eprintln!("[host] dev: markup {seq} swapped ({ops} ops) in {} us", t.elapsed().as_micros());
    if let Some(m) = mtime {
        *SWAPPED.lock().unwrap_or_else(|e| e.into_inner()) = Some((seq.to_string(), m));
    }
    true
}

/// After a change of `dev-assets`: its paths go to the tasks that watch them, and the answer to boink.
pub fn apply_assets() {
    let Some(d) = DEV.get() else { return };
    if !ASSETS_CHANGED.load(Ordering::SeqCst) {
        return;
    }
    ASSETS_CHANGED.store(false, Ordering::SeqCst);
    let Ok(text) = std::fs::read_to_string(&d.assets) else { return };
    let Some((seq, paths)) = parse_assets(&text) else { return };
    let mut last = ASSETS.lock().unwrap_or_else(|e| e.into_inner());
    let since = match *last {
        Some((n, _, true)) if n == seq => return,
        Some((n, since, false)) if n == seq => since,
        _ => Instant::now(),
    };
    let taken = crate::media::loaded().is_some_and(|m| m.changed(paths));
    let answered = taken || since.elapsed() >= ASSETS_WAIT;
    *last = Some((seq, since, answered));
    if !answered {
        // The next turn of the watch thread asks again.
        ASSETS_CHANGED.store(true, Ordering::SeqCst);
        return;
    }
    let to = d.assets.with_file_name("dev-assets-taken");
    let new = d.assets.with_file_name("dev-assets-taken.tmp");
    if let Err(e) = std::fs::write(&new, format!("{seq} {}", taken as u8)).and_then(|()| std::fs::rename(&new, &to)) {
        eprintln!("[host] dev: cannot write {}: {e}", to.display());
    }
    eprintln!("[host] dev: changed assets {seq} {}", if taken { "taken" } else { "not taken" });
}

/// A new ask, and the `step` that waits.
pub fn apply_ask() {
    use crate::game::{HELD, RAN, STEPS};
    let step = *STEP.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((n, until)) = step {
        if STEPS.load(Ordering::SeqCst) == 0 || Instant::now() >= until {
            STEPS.store(0, Ordering::SeqCst);
            answer(n, Ok(format!("{} frames", RAN.load(Ordering::SeqCst)).into_bytes()));
            *STEP.lock().unwrap_or_else(|e| e.into_inner()) = None;
        }
    }
    let Some(text) = ASK.lock().unwrap_or_else(|e| e.into_inner()).take() else { return };
    let words: Vec<&str> = text.split_whitespace().collect();
    let ["ask", n, what, rest @ ..] = &words[..] else { return };
    let Ok(n) = n.parse::<u32>() else { return };
    if std::mem::replace(&mut *ASKED.lock().unwrap_or_else(|e| e.into_inner()), n) == n {
        return;
    }
    let said = |t: &str| Ok(t.as_bytes().to_vec());
    let has_run = crate::game::has_run();
    let got = match *what {
        "state" => Ok(crate::engine::inspect().into_bytes()),
        "picture" => picture(),
        "tape" => Err("only the web host records a tape".to_string()),
        _ if !has_run => Err("the app has drawn no frame of a game".to_string()),
        "pause" => {
            HELD.store(true, Ordering::SeqCst);
            said("the game stands still")
        }
        "go" => {
            HELD.store(false, Ordering::SeqCst);
            said("the game goes on")
        }
        "step" if HELD.load(Ordering::SeqCst) => {
            let frames = rest.first().and_then(|n| n.parse().ok()).unwrap_or(0);
            RAN.store(0, Ordering::SeqCst);
            STEPS.store(frames, Ordering::SeqCst);
            // Each frame has 20 ms, and a game that waits for input draws none.
            *STEP.lock().unwrap_or_else(|e| e.into_inner()) = Some((n, Instant::now() + Duration::from_millis(1000 + 20 * u64::from(frames))));
            return;
        }
        _ => Err("the game runs: pause it first".to_string()),
    };
    answer(n, got);
}

fn answer(n: u32, got: Result<Vec<u8>, String>) {
    let Some(d) = DEV.get() else { return };
    let (word, bytes) = match got {
        Ok(b) => ("ok", b),
        Err(why) => ("error", why.into_bytes()),
    };
    let (to, new) = (d.assets.with_file_name("dev-answer"), d.assets.with_file_name("dev-answer.tmp"));
    let all = [format!("{n} {word}\n").into_bytes(), bytes].concat();
    if let Err(e) = std::fs::write(&new, all).and_then(|()| std::fs::rename(&new, &to)) {
        eprintln!("[host] dev: cannot write {}: {e}", to.display());
    }
}

/// The main window as a PNG.
fn picture() -> Result<Vec<u8>, String> {
    let view = crate::ui::win(0).ok_or("the app has no window")?;
    PICTURE.store(true, Ordering::SeqCst);
    let (pixels, w, h) = crate::ui::paint_cpu(view);
    PICTURE.store(false, Ordering::SeqCst);
    let mut out = Vec::new();
    crate::ui::png_to(&mut out, &pixels, w, h)?;
    Ok(out)
}

pub fn surface_image(name: &str) -> Option<peniko::ImageData> {
    if !PICTURE.load(Ordering::SeqCst) {
        return None;
    }
    let (width, height, pixels) = crate::gpu_compute::read_surface(name).ok()?;
    Some(peniko::ImageData { data: pixels.into(), format: peniko::ImageFormat::Rgba8, alpha_type: peniko::ImageAlphaType::Alpha, width, height })
}

/// The number and the paths of a `dev-assets` file.
fn parse_assets(text: &str) -> Option<(u32, &str)> {
    let (head, paths) = text.split_once('\n')?;
    Some((head.strip_prefix("assets ")?.parse().ok()?, paths))
}

/// A window rendered a frame: the first one after a swap prints the save-to-paint time.
pub fn painted() {
    let Some((seq, m)) = SWAPPED.lock().unwrap_or_else(|e| e.into_inner()).take() else { return };
    let ms = std::time::SystemTime::now().duration_since(m).map_or(0.0, |d| d.as_secs_f64() * 1e3);
    eprintln!("[host] dev: markup {seq} painted {ms:.1} ms after dev-specs was written");
}

/// After a change of `dev-error`: show its text over every window or remove the
/// overlay. True when something changed (the windows need a frame).
pub fn apply_error() -> bool {
    let Some(t) = error_change() else { return false };
    let mut shown = SHOWN.lock().unwrap_or_else(|e| e.into_inner());
    if *shown == t {
        return false;
    }
    let Some(all) = crate::view::v().blitz.as_mut() else { return false };
    *shown = t.clone();
    match &t {
        Some(text) => eprintln!("[host] dev: error overlay shown ({} lines)", text.lines().count()),
        None => eprintln!("[host] dev: error overlay removed"),
    }
    all.set_overlay(t.as_deref());
    true
}

/// The documents' windows as the headless harness has them (sizes only).
pub fn docs_geos() -> Vec<Geo> {
    let Some(all) = crate::view::v().blitz.as_ref() else { return Vec::new() };
    all.open().into_iter().filter_map(|k| Some(Geo { key: key_of(all, k), pos: None, size: all.wins.get(k)?.as_ref()?.logical_size(), maximized: false })).collect()
}

/// Give window `k`'s document the size its window had (the headless harness; the window
/// loop restores the OS window, `window.rs`). True when there was a record.
pub fn restore_doc(k: usize) -> bool {
    let Some(all) = crate::view::v().blitz.as_mut() else { return false };
    let Some(g) = restored(&key_of(all, k)) else { return false };
    let Some(v) = all.win(k) else { return false };
    let s = v.doc.viewport().scale();
    v.set_viewport((g.size.0 * s as f64).round() as u32, (g.size.1 * s as f64).round() as u32, s);
    eprintln!("[host] dev: window {} restored at {}x{}", g.key, num(g.size.0), num(g.size.1));
    true
}

// The callers' dev steps, with their messages, so that no dev text is in a production
// executable (dev.rs reaches these only through its table).

/// The window loop: the place window `key` had in the last build, said on stderr.
pub fn restored_window(key: &str) -> Option<Geo> {
    let g = restored(key)?;
    eprintln!("[host] dev: window {} restored at {}x{}{}", g.key, g.size.0, g.size.1, g.pos.map_or(String::new(), |(x, y)| format!(" +{x}+{y}")));
    Some(g)
}

/// The window loop on SIGTERM: write the state (a failure is said on stderr).
pub fn save_term(geos: &[Geo]) {
    if let Err(e) = save(geos) {
        eprintln!("[host] dev: cannot write the state: {e}");
    }
}

/// The harness's turn: the error overlay, the notice and new markup; the lines it says.
pub fn harness_turn() -> Vec<String> {
    let mut out = Vec::new();
    if apply_error() {
        out.push("  dev: the error overlay changed".to_string());
    }
    if apply_notice() {
        out.push("  dev: the notice changed".to_string());
    }
    apply_assets();
    apply_ask();
    if apply_specs() {
        out.push("  dev: new markup swapped in".to_string());
    }
    out
}

/// The harness's start: the main window's size from the state file; the line it says.
pub fn harness_restore() -> Option<String> {
    if !restore_doc(0) {
        return None;
    }
    let all = crate::view::v().blitz.as_ref()?;
    let (w, h) = all.wins.get(0)?.as_ref()?.logical_size();
    Some(format!("  dev: main window restored at {w}x{h}"))
}

/// The harness's start after the watch: the "model not kept" notice; the line it says.
pub fn harness_notice() -> Option<String> {
    apply_notice().then(|| "  dev: the notice changed".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn state_round_trip() {
        let geos = vec![
            Geo { key: "main_window".into(), pos: Some((10.0, 20.5)), size: (420.0, 320.0), maximized: false },
            Geo { key: "prefs".into(), pos: None, size: (300.0, 200.0), maximized: true },
        ];
        assert_eq!(parse(&format(&geos, None)), geos);
        assert_eq!(parse_model(&format(&geos, None)), None);
        let text = format(&geos, Some(1234));
        assert_eq!(parse(&text), geos);
        assert_eq!(parse_model(&text), Some(1234));
    }

    #[test]
    fn unknown_keys_and_bad_records_are_skipped() {
        let text = "scroll main 0 120\nwindow a - - 100 50\nwindow b 1 2 x 4\nwindow c 1 2 0 4\nfocus #x\nwindow d - 5 30 40 maximized extra\n";
        let g = parse(text);
        assert_eq!(g.len(), 2);
        assert_eq!(g[0], Geo { key: "a".into(), pos: None, size: (100.0, 50.0), maximized: false });
        assert_eq!(g[1], Geo { key: "d".into(), pos: None, size: (30.0, 40.0), maximized: true });
    }

    #[test]
    fn specs_seq_seen() {
        // The same stamp (a write of the same length in one mtime tick, on a reused inode)
        // with a new seq is a change; the same key is not.
        let st = (1_000_000_007i128, 42u64, 300u64);
        let a = Some((st, b"specs 1 1".to_vec()));
        let b = Some((st, b"specs 1 2".to_vec()));
        assert!(specs_changed(&a, &b));
        assert!(!specs_changed(&b, &b.clone()));
        assert!(specs_changed(&None, &a));
        assert!(!specs_changed(&a, &None));
    }

    #[test]
    fn specs_header() {
        assert_eq!(parse_specs(b"specs 3 7\nB1;x"), Some(("3", "7", &b"B1;x"[..])));
        assert_eq!(parse_specs(b"specs 3 7 8\nB1;"), None);
        assert_eq!(parse_specs(b"specs 3 7"), None);
        assert_eq!(parse_specs(b"reload 3\n"), None);
    }
}
