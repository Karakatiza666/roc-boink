//! Local storage and picked files on the Blitz host (call kinds 70 to 77 and 80 to 84: core's
//! `Ctx.load!`, `Ctx.read_file!` and the rest; docs/BOINK_SPECS.md 6.13). The Blitz host
//! follows the web host (`runtime.js`) where the hosts differ: an unknown handle answers 4 to
//! a release (83), a canceled task's set, remove or save (71, 72, 82) answers 2 and writes
//! nothing (`tasks.rs`), an area `num` other than 0 is the session area, and a digest (81)
//! streams the file with no size bound.
//!
//! - **Areas.** Area 0 is local storage, kept across starts; any other `num` is the session
//!   area, kept in memory until the app quits. Values are strings; keys are listed in byte
//!   order. The bytes kinds (74 get, 75 set) keep a value as standard padded base64 text in
//!   the same string maps, so the file stays one JSON object of strings (the DVUI host and
//!   the other kinds read it as it is); 76 clears an area; 77 answers granted (a file is
//!   durable).
//! - **The local area's file.** `<data dir>/boink-storage.json` (`hostio::files::data_dir`:
//!   `$XDG_DATA_HOME/<BOINK_APP_NAME or the executable's name>`), one JSON object of string
//!   values with its keys sorted; the DVUI host of the same app reads and writes the same
//!   file. It is read at the first storage call of the real host. A file that is not such an
//!   object is renamed `boink-storage.json.bad` (logged) and the area starts empty. A set or
//!   remove marks the area dirty; at the end of a loop turn (`end_turn`) one snapshot goes to
//!   the IO pool as an atomic write (`hostio::files`: a temporary file, fsync, rename, the
//!   directory's fsync), one write in flight at a time, the newest snapshot last. The quit
//!   writes what is left at once (`flush`, after the IO threads ended). A set, remove or
//!   clear of the local area on the real host answers when that atomic write is done: the
//!   task waits for the flush (`await_flush`), and the answer is 200, 8 (the disk is full or
//!   over its quota) or 6 (any other failure of the write); it is logged too. The simulation
//!   (`seed`) and spec mode keep the local area in memory only and answer at once.
//! - **Other windows and processes (ST9).** The file is the shared state, so a change by
//!   another process (the same app in another window, or another app of the same name) is
//!   noticed by a watcher thread that looks at the file's signature (inode, size, mtime:
//!   a write is a rename, so the inode moves too) every `WATCH_MS`, from the first storage
//!   call, and posts a note to the completion queue (which wakes the loop) when it moved.
//!   A poll is the cheaper design here: a file watcher (the `notify` crate, about 100 KB,
//!   and a different backend on each OS) would add a dependency for no gain, and the poll
//!   is bounded and correct on a network disk or a container mount, where inotify is not.
//!   The note makes the loop (`external_changed`) read the file and compare it with the
//!   area: the keys whose value differs are the changed ones (`take_external`; the drivers
//!   fire the `storage` subscriptions of those keys). The process's own writes leave the
//!   file equal to the area, so they change no key and fire nothing. While a write is
//!   waiting or in flight the compare waits, so the area's newer values are not taken for
//!   another process's. Two processes that write at once keep the last whole file (last
//!   writer wins).
//! - **Picked files.** A handle per file the user picked (a click on `<input type=file>`:
//!   the file chooser on its own thread, one file as the web reads one) or dropped on a file
//!   input in a window: ids from 1, never reused in the process, at most `MAX_FILES` live (a
//!   pick past that is refused). The input's `change` gets `ID\tSIZE\tMIME\tNAME` (`ui.rs`),
//!   MIME from the file's extension (`mime_of`). Reads (80, whole or a `START\tLEN` range;
//!   8 over `MAX_READ` for a whole read, with the size) and digests (81) run on the IO pool;
//!   a save (82) asks the save chooser where, then writes the bytes or copies the file; a URL
//!   (84) is `file://PATH`.
//! - **Spec mode** (cargo feature `spec`, the spec driver `specsteps.rs` only): the store is
//!   seeded by `local-storage` and `session-storage`, has no file, picks come from the
//!   setup's `file` items by bytes (`files` and `drop` steps; URL `file://<spec>/NAME`), and a
//!   save is recorded under its suggested name (no dialog) for `expect-saved`. Without the
//!   feature `spec_mode` is the constant false and none of that code is built: the release
//!   host pays 0 B for it. Spec mode also has the gate's host mutants (`mutant`,
//!   `BOINK_SPEC_MUTANT`; scripts/spec-driver.sh).

use crate::completion::{Completion, Waiter};
use crate::hostio::{self, Cancel, files, post, status};
use blitz_dom::NodeId;
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

/// The answer of a write the disk or the quota refused (core's `Quota`).
pub const QUOTA: u16 = 8;

/// Live picked files at most (as the web runner's and macOS's bound).
pub const MAX_FILES: usize = 64;
/// The largest whole read (80 with `text` ""); a range reads any part of a larger file.
pub const MAX_READ: u64 = 256 << 20;
/// The local area's file in the data directory.
pub const FILE_NAME: &str = "boink-storage.json";
/// The task id of a pick dialog's completion (no task waits for it: `tasks::drain` hands it
/// here).
pub const PICK_TASK: u64 = u64::MAX;
/// The task id of the end of a store write on the IO pool.
pub const WRITE_TASK: u64 = u64::MAX - 1;
/// The task id of the watcher's note that the local area's file changed (ST9).
pub const WATCH_TASK: u64 = u64::MAX - 2;
/// How often the watcher looks at the file (ms). One `stat` each: the file is small and an
/// idle app pays no more than that.
const WATCH_MS: u64 = 200;

#[cfg(feature = "spec")]
static SPEC: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Spec mode: the spec driver runs (cargo feature `spec`).
#[cfg(feature = "spec")]
pub fn spec_mode() -> bool {
    SPEC.load(std::sync::atomic::Ordering::Relaxed)
}

/// Spec mode: never without the cargo feature `spec`.
#[cfg(not(feature = "spec"))]
#[inline(always)]
pub const fn spec_mode() -> bool {
    false
}

/// The spec driver starts: spec mode from now on.
#[cfg(feature = "spec")]
pub fn enter_spec_mode() {
    SPEC.store(true, std::sync::atomic::Ordering::Relaxed);
}

/// A host mutant of the spec gate is on (`BOINK_SPEC_MUTANT=NAME`, scripts/spec-driver.sh):
/// `set-noop` (71 writes nothing), `bytes-raw` (75 keeps the bytes as they are, not as base64
/// text), `reload-keeps-engine` (`reload` drops the handles only),
/// `files-no-handle` (`files` and `drop` send the lines but keep no handle),
/// `save-unrecorded` (82 records nothing), `digest-sha1` (81's SHA-256 is SHA-1),
/// `files-unshown` (a file input does not show its files), `textarea-from-content` (a bound
/// textarea's editor is made from the text in it); the answer mark of `ui::run` (UR1):
/// `undo-keydown-answers`, `undo-no-end`, `undo-no-begin`; what a field shows after an
/// edit (JF1d, `fields.rs`): `bool-hole-no-ref` (the engine's HOLE ops are dropped),
/// `refused-caret-at-offset` (a refused edit leaves the caret at its offset in the edited
/// text), `refused-delete-selection-lost` (no selection from before the key after a forward
/// delete or a replaced selection), `held-shows-at-clear` (a held value shows at a cleared
/// preedit, before the commit), `no-refused-edit-goes` (no field shows the model's value after
/// its answered edit), `wrapper-answers` (a handler around the field answers its edit);
/// `details-open-compared` (the render law compares a `details`' `open`, KB1); `file-value-kept`
/// (a file input keeps its files after `value=""`); `range-raw-value` (`router::value_of` gives a
/// range's raw `value` attribute, DF3); the modal dialogs (DF6, `ui::modal_step`):
/// `modal-ignored` (`show_modal!` and `close_modal!` do nothing, as before DF6),
/// `modal-close-guard` (`close_modal!` closes only a dialog that still has `open`); the
/// handler modifiers (JF4, `router::Router::record`): `modifier-prevent-dropped` (a `|prevent`
/// handler does not cancel the default action), `modifier-stop-dropped` (a `|stop` handler
/// does not end the chain); the key rule (KE1, `router::key_data` and `handle_event`):
/// `key-composing-kept` (a key of a composition reaches the handlers),
/// `key-composing-window-kept` (it reaches the window subscriptions), `key-altgraph-kept`
/// (AltGraph does not clear primary and alt), `key-latin-kept` (a non-Latin letter under
/// Primary stays), `key-digit-kept` (the digit row under Primary gives the layout's character);
/// the composition at the blur (IM2, `ui::commit_composition`): `compose-blur-kept` (the blur
/// does not commit the preedit), `compose-preedit-kept` (the commit keeps the preedit);
/// the lazy each (WN4, `lazy.rs`): `lazy-first-row-height` (every row has the height of the
/// first measured row, the measured ones too); the sent lists (`game.rs`):
/// `game-wait-oldest`, `game-send-error-dropped`, `game-send-silent`, `game-ticket-kept`,
/// `game-sent-all-kept`, `game-sent-drops-read`.
#[cfg(feature = "spec")]
pub fn mutant(name: &str) -> bool {
    static M: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    spec_mode() && M.get_or_init(|| std::env::var("BOINK_SPEC_MUTANT").unwrap_or_default()) == name
}

#[cfg(not(feature = "spec"))]
#[inline(always)]
pub const fn mutant(_name: &str) -> bool {
    false
}

/// Where a picked file's bytes are.
#[derive(Clone)]
pub enum Source {
    /// A file the user picked or dropped.
    Path(String),
    /// A file of a spec's setup.
    #[cfg(feature = "spec")]
    Bytes(Vec<u8>),
}

struct Picked {
    id: u32,
    /// The file's name (a spec file's URL).
    #[cfg_attr(not(feature = "spec"), allow(dead_code))]
    name: String,
    src: Source,
}

/// A file dialog of a click on a file input, open now.
struct PickWait {
    seq: u32,
    win: usize,
    node: NodeId,
}

struct Store {
    local: BTreeMap<String, String>,
    session: BTreeMap<String, String>,
    /// The local area's file: None until the first storage call decides, then None inside
    /// for memory only (the simulation, spec mode, or no data directory).
    file: Option<Option<String>>,
    dirty: bool,
    writing: bool,
    /// The tasks that wait for the next write of the local area to end (`await_flush`).
    flushers: Vec<Waiter>,
    /// The file moved since the last compare with the area (ST9).
    check: bool,
    /// The keys another process changed, not yet handed to a driver (`take_external`).
    external: Vec<String>,
    picked: Vec<Picked>,
    next_id: u32,
    waits: Vec<PickWait>,
    next_pick: u32,
    done: Vec<Completion>,
    /// Spec mode: the setup's files (name, MIME, bytes) and the saves (name, bytes).
    #[cfg(feature = "spec")]
    setup: Vec<(String, String, Vec<u8>)>,
    #[cfg(feature = "spec")]
    saves: Vec<(String, Vec<u8>)>,
}

static STORE: Mutex<Option<Store>> = Mutex::new(None);

impl Store {
    fn new() -> Store {
        Store {
            local: BTreeMap::new(),
            session: BTreeMap::new(),
            file: None,
            dirty: false,
            writing: false,
            flushers: Vec::new(),
            check: false,
            external: Vec::new(),
            picked: Vec::new(),
            next_id: 1,
            waits: Vec::new(),
            next_pick: 0,
            done: Vec::new(),
            #[cfg(feature = "spec")]
            setup: Vec::new(),
            #[cfg(feature = "spec")]
            saves: Vec::new(),
        }
    }
}

fn with<R>(f: impl FnOnce(&mut Store) -> R) -> R {
    let mut g = STORE.lock().unwrap_or_else(|e| e.into_inner());
    let s = g.get_or_insert_with(Store::new);
    f(s)
}

// ---------------------------------------------------------------- the areas

/// The local area kept in a file: the real host outside spec mode.
fn persists() -> bool {
    !spec_mode() && crate::tasks::mode() == crate::tasks::Mode::Real
}

/// Decide where the local area lives (once) and read its file.
fn load(s: &mut Store) {
    if s.file.is_some() {
        return;
    }
    if !persists() {
        s.file = Some(None);
        return;
    }
    let dir = files::data_dir();
    if dir.0 != status::OK {
        eprintln!("[host] storage: no data directory ({}); the local area is kept in memory", String::from_utf8_lossy(&dir.2));
        s.file = Some(None);
        return;
    }
    let path = format!("{}/{FILE_NAME}", String::from_utf8_lossy(&dir.2));
    // The watcher starts from the file as it was before this read, so a write between the
    // read and the thread's first look is not missed.
    let first = sig(&path);
    s.local = read_file(&path);
    watch(path.clone(), first);
    s.file = Some(Some(path));
}

/// The file's identity as the watcher sees it: it moves at every write by another process (a
/// write is a rename onto the file: the inode and the mtime change).
#[derive(PartialEq)]
struct Sig(Option<(u64, u64, Option<std::time::SystemTime>)>);

#[cfg(unix)]
fn sig(path: &str) -> Sig {
    use std::os::unix::fs::MetadataExt;
    Sig(std::fs::metadata(path).ok().map(|m| (m.ino(), m.len(), m.modified().ok())))
}

#[cfg(not(unix))]
fn sig(path: &str) -> Sig {
    Sig(std::fs::metadata(path).ok().map(|m| (0, m.len(), m.modified().ok())))
}

/// Ends the watcher (the quit).
static WATCH_STOP: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// The watcher's thread, joined at the quit (the exit checks count threads).
static WATCHER: Mutex<Option<std::thread::JoinHandle<()>>> = Mutex::new(None);

/// Start the watcher of the file: a thread that looks at its signature every `WATCH_MS` and,
/// when it moved, posts `WATCH_TASK` (which wakes the loop). It ends at the quit (`flush`).
fn watch(path: String, first: Sig) {
    let q = hostio::queue();
    let spawned = std::thread::Builder::new().name("boink-storage-watch".into()).spawn(move || {
        let mut last = first;
        while !WATCH_STOP.load(std::sync::atomic::Ordering::Relaxed) {
            std::thread::park_timeout(std::time::Duration::from_millis(WATCH_MS));
            let now = sig(&path);
            if now != last {
                last = now;
                post(&q, Waiter { task: WATCH_TASK, seq: 0 }, status::OK, 0, Vec::new(), Vec::new());
            }
        }
    });
    match spawned {
        Ok(h) => *WATCHER.lock().unwrap_or_else(|e| e.into_inner()) = Some(h),
        Err(e) => eprintln!("[host] storage: cannot watch the file for other processes' writes ({e})"),
    }
}

/// The quit: end the watcher and wait for its thread.
fn stop_watch() {
    WATCH_STOP.store(true, std::sync::atomic::Ordering::Relaxed);
    if let Some(h) = WATCHER.lock().unwrap_or_else(|e| e.into_inner()).take() {
        h.thread().unpark();
        let _ = h.join();
    }
}

/// The local area in `path` as a quiet read: None for a file that is not an object of
/// strings (`read_file` owns a bad file at the next start); a missing file is empty.
fn read_quiet(path: &str) -> Option<BTreeMap<String, String>> {
    match std::fs::read(path) {
        Ok(b) => decode(&b).ok(),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Some(BTreeMap::new()),
        Err(_) => None,
    }
}

/// The keys whose value differs between two states of the area (added, changed, removed), in
/// byte order.
pub fn changed_keys(old: &BTreeMap<String, String>, new: &BTreeMap<String, String>) -> Vec<String> {
    let mut out: Vec<String> = new.iter().filter(|(k, v)| old.get(*k) != Some(*v)).map(|(k, _)| k.clone()).collect();
    out.extend(old.keys().filter(|k| !new.contains_key(*k)).cloned());
    out.sort();
    out
}

/// The watcher saw the file move (`tasks::drain`).
pub fn external_changed() {
    with(|s| {
        s.check = true;
        compare(s);
    })
}

/// Take the file's state into the area when a note says it moved and no write of ours is
/// waiting or in flight; the keys that differ are kept for the drivers.
fn compare(s: &mut Store) {
    if !s.check || s.dirty || s.writing {
        return;
    }
    let Some(Some(path)) = &s.file else { return };
    s.check = false;
    let Some(new) = read_quiet(path) else { return };
    let keys = changed_keys(&s.local, &new);
    s.local = new;
    s.external.extend(keys);
}

/// The keys of the local area that another process changed since the last call: each is
/// a `storage` event for the subscriptions of `0<TAB>KEY` in every window.
pub fn take_external() -> Vec<String> {
    with(|s| std::mem::take(&mut s.external))
}

/// The local area in `path`: empty when there is no file; a bad file is kept as `.bad`.
pub fn read_file(path: &str) -> BTreeMap<String, String> {
    let bytes = match std::fs::read(path) {
        Ok(b) => b,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return BTreeMap::new(),
        Err(e) => {
            eprintln!("[host] storage: cannot read {path} ({e}); the local area starts empty");
            return BTreeMap::new();
        }
    };
    match decode(&bytes) {
        Ok(m) => m,
        Err(why) => {
            let bad = format!("{path}.bad");
            match std::fs::rename(path, &bad) {
                Ok(()) => eprintln!("[host] storage: {path} is not a JSON object of strings ({why}); kept as {bad}, the local area starts empty"),
                Err(e) => eprintln!("[host] storage: {path} is not a JSON object of strings ({why}) and cannot be renamed ({e}); the local area starts empty"),
            }
            BTreeMap::new()
        }
    }
}

fn area(s: &mut Store, num: u64) -> &mut BTreeMap<String, String> {
    if num == 0 {
        load(s);
        &mut s.local
    } else {
        &mut s.session
    }
}

/// Kind 70.
pub fn get(num: u64, key: &str) -> Option<String> {
    with(|s| area(s, num).get(key).cloned())
}

/// Kinds 71 (`value` Some) and 72 (None). True when the local area changed and lives in a
/// file: the caller waits for the write (`await_flush`) before it answers.
pub fn set(num: u64, key: String, value: Option<String>) -> bool {
    if value.is_some() && mutant("set-noop") {
        return false;
    }
    with(|s| {
        let a = area(s, num);
        let changed = match value {
            Some(v) => a.insert(key, v.clone()).as_ref() != Some(&v),
            None => a.remove(&key).is_some(),
        };
        mark(s, num, changed)
    })
}

/// A change of area `num` was made: the local area is dirty. True when a write of the file
/// follows, so the answer waits for it.
fn mark(s: &mut Store, num: u64, changed: bool) -> bool {
    if num == 0 && changed {
        s.dirty = true;
        return matches!(s.file, Some(Some(_)));
    }
    false
}

/// Kind 74: the bytes of the base64 text under `key`. `None` is missing, `Some(Err)` text
/// that is not base64.
pub fn get_bytes(num: u64, key: &str) -> Option<Result<Vec<u8>, ()>> {
    with(|s| area(s, num).get(key).map(|v| b64_decode(v).ok_or(())))
}

/// Kind 75: keep `bytes` under `key` as base64 text. True as for `set`.
pub fn set_bytes(num: u64, key: String, bytes: &[u8]) -> bool {
    let text = if mutant("bytes-raw") { String::from_utf8_lossy(bytes).into_owned() } else { b64_encode(bytes) };
    set(num, key, Some(text))
}

/// Kind 76: remove every key of the area. True as for `set`.
pub fn clear(num: u64) -> bool {
    with(|s| {
        let a = area(s, num);
        let changed = !a.is_empty();
        a.clear();
        mark(s, num, changed)
    })
}

/// A task waits for the next write of the local area to end: `w` is answered then (200, or
/// 8 and 6 as `finish_write` says).
pub fn await_flush(w: Waiter) -> Arc<Cancel> {
    with(|s| s.flushers.push(w));
    Cancel::new()
}

/// Kind 73: the keys of the area, `\n`-joined in byte order.
pub fn keys(num: u64) -> (u64, String) {
    with(|s| {
        let a = area(s, num);
        (a.len() as u64, a.keys().cloned().collect::<Vec<_>>().join("\n"))
    })
}

/// The end of a loop turn of the real host: a dirty local area goes to the IO pool as one
/// atomic write, unless one is in flight (its end, `write_done`, wakes the loop, whose
/// next turn writes the newer snapshot). The tasks that wait for a write (`await_flush`)
/// are answered when this write has ended.
pub fn end_turn() {
    let job = with(|s| {
        if !s.dirty || s.writing {
            return None;
        }
        let Some(Some(path)) = &s.file else { return None };
        s.dirty = false;
        s.writing = true;
        Some((path.clone(), encode(&s.local), std::mem::take(&mut s.flushers)))
    });
    let Some((path, text, waiters)) = job else {
        with(compare);
        return;
    };
    let q = hostio::queue();
    hostio::submit(move || {
        finish_write(&path, text.into_bytes(), waiters, |w, st, why| post(&q, w, st, 0, why, Vec::new()));
        post(&q, Waiter { task: WRITE_TASK, seq: 0 }, status::OK, 0, Vec::new(), Vec::new());
    });
}

/// Write `bytes` to `path`, and only then answer each waiting task: 200, or 8 when the disk
/// is full or over its quota, else 6, with the reason as the text.
fn finish_write(path: &str, bytes: Vec<u8>, waiters: Vec<Waiter>, mut answer: impl FnMut(Waiter, u16, Vec<u8>)) {
    let (st, why) = write_logged(path, bytes);
    for w in waiters {
        answer(w, st, why.clone());
    }
}

/// A store write ended (`tasks::drain`).
pub fn write_done() {
    with(|s| {
        s.writing = false;
        compare(s);
    });
}

/// The quit, after the IO threads ended: write the local area now if it changed since the
/// last write.
pub fn flush() {
    stop_watch();
    let job = with(|s| {
        let Some(Some(path)) = &s.file else { return None };
        if !s.dirty {
            return None;
        }
        s.dirty = false;
        Some((path.clone(), encode(&s.local)))
    });
    if let Some((path, text)) = job {
        write_logged(&path, text.into_bytes());
    }
}

/// The answer of a write of the file: (200, nothing), or (8 or 6, the reason); logged.
fn write_logged(path: &str, bytes: Vec<u8>) -> (u16, Vec<u8>) {
    let r = files::run(files::Op::Write, path, bytes, 0, &Cancel::new());
    if r.0 == status::OK {
        return (status::OK, Vec::new());
    }
    eprintln!("[host] storage: cannot write {path} (status {}: {})", r.0, String::from_utf8_lossy(&r.2));
    let why = String::from_utf8_lossy(&r.2).into_owned();
    let st = if why.contains("NoSpaceLeft") || why.contains("QuotaExceeded") { QUOTA } else { status::FAILED };
    (st, r.2)
}

// ---------------------------------------------------------------- base64

const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/// Standard padded base64 (RFC 4648), as the web host keeps bytes.
pub fn b64_encode(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for c in bytes.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        out.push(B64[(n >> 18) as usize & 63] as char);
        out.push(B64[(n >> 12) as usize & 63] as char);
        out.push(if c.len() > 1 { B64[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if c.len() > 2 { B64[n as usize & 63] as char } else { '=' });
    }
    out
}

/// Standard padded base64, strictly: a length that is not a multiple of 4, another
/// character, padding anywhere but the end, or bits left over in the last group is `None`.
pub fn b64_decode(text: &str) -> Option<Vec<u8>> {
    let t = text.as_bytes();
    if t.len() % 4 != 0 {
        return None;
    }
    let val = |c: u8| B64.iter().position(|x| *x == c).map(|i| i as u32);
    let mut out = Vec::with_capacity(t.len() / 4 * 3);
    for (i, g) in t.chunks(4).enumerate() {
        let last = (i + 1) * 4 == t.len();
        let pad = g.iter().rev().take_while(|c| **c == b'=').count();
        if pad > 2 || (pad > 0 && !last) {
            return None;
        }
        let mut n = 0u32;
        for c in &g[..4 - pad] {
            n = n << 6 | val(*c)?;
        }
        n <<= 6 * pad as u32;
        if (pad == 1 && n & 0xff != 0) || (pad == 2 && n & 0xffff != 0) {
            return None;
        }
        out.push((n >> 16) as u8);
        if pad < 2 {
            out.push((n >> 8) as u8);
        }
        if pad < 1 {
            out.push(n as u8);
        }
    }
    Some(out)
}

// ---------------------------------------------------------------- JSON

/// The local area as its file holds it: one JSON object, keys sorted (the map's order).
pub fn encode(m: &BTreeMap<String, String>) -> String {
    fn quote(out: &mut String, s: &str) {
        out.push('"');
        for c in s.chars() {
            match c {
                '"' => out.push_str("\\\""),
                '\\' => out.push_str("\\\\"),
                '\n' => out.push_str("\\n"),
                '\r' => out.push_str("\\r"),
                '\t' => out.push_str("\\t"),
                '\u{8}' => out.push_str("\\b"),
                '\u{c}' => out.push_str("\\f"),
                c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
                c => out.push(c),
            }
        }
        out.push('"');
    }
    let mut out = String::from("{");
    for (i, (k, v)) in m.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        quote(&mut out, k);
        out.push(':');
        quote(&mut out, v);
    }
    out.push('}');
    out
}

/// A JSON object whose values are strings (any JSON whitespace and escapes; a key given
/// twice keeps its last value).
pub fn decode(bytes: &[u8]) -> Result<BTreeMap<String, String>, String> {
    let text = std::str::from_utf8(bytes).map_err(|_| "not UTF-8".to_string())?;
    let mut p = Json { s: text.as_bytes(), at: 0 };
    let mut out = BTreeMap::new();
    p.ws();
    p.eat(b'{')?;
    p.ws();
    if p.peek() == Some(b'}') {
        p.at += 1;
    } else {
        loop {
            p.ws();
            let k = p.string()?;
            p.ws();
            p.eat(b':')?;
            p.ws();
            let v = p.string().map_err(|e| format!("the value of {k:?}: {e}"))?;
            out.insert(k, v);
            p.ws();
            match p.peek() {
                Some(b',') => p.at += 1,
                Some(b'}') => {
                    p.at += 1;
                    break;
                }
                _ => return Err(format!("expected , or }} at byte {}", p.at)),
            }
        }
    }
    p.ws();
    if p.at != p.s.len() {
        return Err(format!("text after the object at byte {}", p.at));
    }
    Ok(out)
}

struct Json<'a> {
    s: &'a [u8],
    at: usize,
}

impl Json<'_> {
    fn peek(&self) -> Option<u8> {
        self.s.get(self.at).copied()
    }

    fn ws(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.at += 1;
        }
    }

    fn eat(&mut self, c: u8) -> Result<(), String> {
        if self.peek() == Some(c) {
            self.at += 1;
            Ok(())
        } else {
            Err(format!("expected {} at byte {}", c as char, self.at))
        }
    }

    fn hex4(&mut self) -> Result<u32, String> {
        let h = self.s.get(self.at..self.at + 4).ok_or("a short \\u escape")?;
        let h = std::str::from_utf8(h).map_err(|_| "a bad \\u escape")?;
        let n = u32::from_str_radix(h, 16).map_err(|_| format!("a bad \\u escape at byte {}", self.at))?;
        self.at += 4;
        Ok(n)
    }

    fn string(&mut self) -> Result<String, String> {
        if self.peek() != Some(b'"') {
            return Err(format!("expected a string at byte {}", self.at));
        }
        self.at += 1;
        let mut out = String::new();
        loop {
            let start = self.at;
            while let Some(c) = self.peek() {
                if c == b'"' || c == b'\\' || c < 0x20 {
                    break;
                }
                self.at += 1;
            }
            // The input is UTF-8 and the run stops only at ASCII bytes.
            out.push_str(std::str::from_utf8(&self.s[start..self.at]).map_err(|_| "not UTF-8")?);
            match self.peek() {
                None => return Err("an unterminated string".into()),
                Some(b'"') => {
                    self.at += 1;
                    return Ok(out);
                }
                Some(b'\\') => {
                    self.at += 1;
                    let e = self.peek().ok_or("an unterminated escape")?;
                    self.at += 1;
                    match e {
                        b'"' => out.push('"'),
                        b'\\' => out.push('\\'),
                        b'/' => out.push('/'),
                        b'b' => out.push('\u{8}'),
                        b'f' => out.push('\u{c}'),
                        b'n' => out.push('\n'),
                        b'r' => out.push('\r'),
                        b't' => out.push('\t'),
                        b'u' => {
                            let mut c = self.hex4()?;
                            if (0xD800..0xDC00).contains(&c) {
                                if self.s.get(self.at..self.at + 2) != Some(b"\\u") {
                                    return Err("a lone surrogate".into());
                                }
                                self.at += 2;
                                let lo = self.hex4()?;
                                if !(0xDC00..0xE000).contains(&lo) {
                                    return Err("a lone surrogate".into());
                                }
                                c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00);
                            }
                            out.push(char::from_u32(c).ok_or("a lone surrogate")?);
                        }
                        _ => return Err(format!("a bad escape at byte {}", self.at - 1)),
                    }
                }
                Some(_) => return Err(format!("a control character in a string at byte {}", self.at)),
            }
        }
    }
}

// ---------------------------------------------------------------- picked files

/// The MIME type of a file name by its extension (Q9), "" for any other (as the web for a
/// type it does not know).
pub fn mime_of(name: &str) -> &'static str {
    let ext = name.rsplit_once('.').map(|(_, e)| e.to_ascii_lowercase()).unwrap_or_default();
    match ext.as_str() {
        "txt" => "text/plain",
        "md" => "text/markdown",
        "html" | "htm" => "text/html",
        "css" => "text/css",
        "js" => "text/javascript",
        "json" => "application/json",
        "csv" => "text/csv",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "svg" => "image/svg+xml",
        "pdf" => "application/pdf",
        "zip" => "application/zip",
        _ => "",
    }
}

/// A new handle, or None past `MAX_FILES` live ones.
fn add(s: &mut Store, name: String, src: Source) -> Option<u32> {
    if s.picked.len() >= MAX_FILES {
        return None;
    }
    let id = s.next_id;
    s.next_id += 1;
    if !mutant("files-no-handle") {
        s.picked.push(Picked { id, name, src });
    }
    Some(id)
}

/// The `change` line of a file the user picked or dropped (a new handle), or None when it
/// was refused (logged): `ID\tSIZE\tMIME\tNAME`.
pub fn add_path(path: &str) -> Option<String> {
    let size = match std::fs::metadata(path) {
        Ok(m) if m.is_file() => m.len(),
        Ok(_) => {
            eprintln!("[host] picked file {path}: not a file");
            return None;
        }
        Err(e) => {
            eprintln!("[host] picked file {path}: {e}");
            return None;
        }
    };
    let name = std::path::Path::new(path).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| path.to_string());
    let mime = mime_of(&name);
    match with(|s| add(s, name.clone(), Source::Path(path.to_string()))) {
        Some(id) => Some(format!("{id}\t{size}\t{mime}\t{name}")),
        None => {
            eprintln!("[host] picked file {path} refused: {MAX_FILES} picked files are held (release_file! frees one)");
            None
        }
    }
}

/// The name of handle `num` and where its bytes are.
pub fn named_source(num: u64) -> Option<(String, Source)> {
    let id = u32::try_from(num).ok()?;
    with(|s| s.picked.iter().find(|p| p.id == id).map(|p| (p.name.clone(), p.src.clone())))
}

/// Where the bytes of handle `num` are.
pub fn source(num: u64) -> Option<Source> {
    let id = u32::try_from(num).ok()?;
    with(|s| s.picked.iter().find(|p| p.id == id).map(|p| p.src.clone()))
}

/// Kind 83: false for an unknown handle.
pub fn release(num: u64) -> bool {
    let Ok(id) = u32::try_from(num) else { return false };
    with(|s| match s.picked.iter().position(|p| p.id == id) {
        Some(k) => {
            s.picked.remove(k);
            true
        }
        None => false,
    })
}

/// Kind 84: `file://PATH`, a spec's file `file://<spec>/NAME`.
pub fn url(num: u64) -> Option<String> {
    let id = u32::try_from(num).ok()?;
    with(|s| {
        let p = s.picked.iter().find(|p| p.id == id)?;
        Some(match &p.src {
            Source::Path(path) => format!("file://{path}"),
            #[cfg(feature = "spec")]
            Source::Bytes(_) => format!("file://<spec>/{}", p.name),
        })
    })
}

/// A reload of the app (the spec step `reload`): the handles and open dialogs go (ids go
/// on), the store stays.
#[cfg(feature = "spec")]
pub fn drop_handles() {
    with(|s| {
        s.picked.clear();
        s.waits.clear();
        s.done.clear();
    })
}

/// A click on the file input `node` of window `win` (`ui.rs`): the file chooser on its own
/// thread (`BOINK_CHOOSER` headless); its answer comes back as a completion (`pick_done`).
/// Not in spec mode (the `files` step picks there), nor without the real host.
pub fn pick(win: usize, node: NodeId) {
    if spec_mode() {
        return;
    }
    if !hostio::started() {
        eprintln!("[host] a file input was clicked, but the real host does not run: no file chooser");
        return;
    }
    let seq = with(|s| {
        s.next_pick += 1;
        s.waits.push(PickWait { seq: s.next_pick, win, node });
        s.next_pick
    });
    let _ = hostio::desktop::choose(Waiter { task: PICK_TASK, seq }, 0, "");
}

/// A pick dialog ended (`tasks::drain`).
pub fn pick_done(c: Completion) {
    with(|s| s.done.push(c));
}

/// The picks whose dialog ended: the window, the file input and its `change` data (the
/// new handle's line, or "" when the file was refused). A dismissed dialog gives nothing.
pub fn take_picks() -> Vec<(usize, NodeId, String)> {
    let done: Vec<(Completion, Option<(usize, NodeId)>)> = with(|s| {
        let cs = std::mem::take(&mut s.done);
        cs.into_iter()
            .map(|c| {
                let w = s.waits.iter().position(|w| w.seq == c.seq).map(|k| s.waits.remove(k)).map(|w| (w.win, w.node));
                (c, w)
            })
            .collect()
    });
    let mut out = Vec::new();
    for (c, w) in done {
        let Some((win, node)) = w else { continue };
        match c.status {
            status::OK => {
                let path = String::from_utf8_lossy(&c.text).into_owned();
                out.push((win, node, add_path(&path).unwrap_or_default()));
            }
            status::EMPTY | status::CANCELED => {}
            _ => eprintln!("[host] file chooser: {}", String::from_utf8_lossy(&c.text)),
        }
    }
    out
}

// ---------------------------------------------------------------- reads, digests, copies

/// The range of a read: "" the whole file, else `START\tLEN`.
fn range_of(text: &str) -> Result<Option<(u64, u64)>, String> {
    if text.is_empty() {
        return Ok(None);
    }
    let (a, b) = text.split_once('\t').ok_or_else(|| format!("a bad range {text:?}"))?;
    match (a.parse::<u64>(), b.parse::<u64>()) {
        (Ok(a), Ok(b)) => Ok(Some((a, b))),
        _ => Err(format!("a bad range {text:?}")),
    }
}

fn failed(why: impl Into<Vec<u8>>) -> files::Answer {
    (status::FAILED, 0, why.into(), Vec::new())
}

/// Kind 80 on a file: the whole file (8 over `MAX_READ`, `num` its size) or a range.
pub fn read_path(path: &str, text: &str) -> files::Answer {
    use std::io::{Read, Seek, SeekFrom};
    let range = match range_of(text) {
        Ok(r) => r,
        Err(e) => return failed(e),
    };
    let mut f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(e) => return failed(format!("{path}: {}", hostio::kind_name(&e))),
    };
    let size = match f.metadata() {
        Ok(m) => m.len(),
        Err(e) => return failed(format!("{path}: {}", hostio::kind_name(&e))),
    };
    let (at, len) = match range {
        None if size > MAX_READ => return (status::TOO_LARGE, size, Vec::new(), Vec::new()),
        None => (0, size),
        Some((a, l)) => (a.min(size), l.min(size.saturating_sub(a))),
    };
    if len > MAX_READ {
        return (status::TOO_LARGE, size, Vec::new(), Vec::new());
    }
    let mut data = Vec::with_capacity(len as usize);
    let r = f.seek(SeekFrom::Start(at)).and_then(|_| f.take(len).read_to_end(&mut data));
    match r {
        Ok(_) => (status::OK, data.len() as u64, Vec::new(), data),
        Err(e) => failed(format!("{path}: {}", hostio::kind_name(&e))),
    }
}

/// Kind 80 on bytes.
#[cfg(any(feature = "spec", test))]
fn read_bytes(b: &[u8], text: &str) -> files::Answer {
    let (at, len) = match range_of(text) {
        Ok(None) => (0, b.len() as u64),
        Ok(Some((a, l))) => (a.min(b.len() as u64), l.min((b.len() as u64).saturating_sub(a))),
        Err(e) => return failed(e),
    };
    let data = b[at as usize..(at + len) as usize].to_vec();
    (status::OK, data.len() as u64, Vec::new(), data)
}

/// Kind 81 on bytes.
#[cfg(any(feature = "spec", test))]
fn digest_bytes(b: &[u8], text: &str) -> files::Answer {
    let (alg, range) = digest_text(text);
    let Some(mut h) = Hash::new(alg) else { return failed(format!("unknown digest {alg}")) };
    let part = read_bytes(b, range);
    if part.0 != status::OK {
        return part;
    }
    h.update(&part.3);
    h.answer()
}

enum Hash {
    Sha1(sha1::Sha1),
    Sha256(sha2::Sha256),
    Sha384(sha2::Sha384),
    Sha512(sha2::Sha512),
}

impl Hash {
    fn new(alg: &str) -> Option<Hash> {
        use sha2::Digest;
        let alg = if alg == "SHA-256" && mutant("digest-sha1") { "SHA-1" } else { alg };
        Some(match alg {
            "SHA-1" => Hash::Sha1(sha1::Sha1::new()),
            "SHA-256" => Hash::Sha256(sha2::Sha256::new()),
            "SHA-384" => Hash::Sha384(sha2::Sha384::new()),
            "SHA-512" => Hash::Sha512(sha2::Sha512::new()),
            _ => return None,
        })
    }

    fn update(&mut self, b: &[u8]) {
        use sha2::Digest;
        match self {
            Hash::Sha1(h) => h.update(b),
            Hash::Sha256(h) => h.update(b),
            Hash::Sha384(h) => h.update(b),
            Hash::Sha512(h) => h.update(b),
        }
    }

    fn answer(self) -> files::Answer {
        use sha2::Digest;
        let out = match self {
            Hash::Sha1(h) => h.finalize().to_vec(),
            Hash::Sha256(h) => h.finalize().to_vec(),
            Hash::Sha384(h) => h.finalize().to_vec(),
            Hash::Sha512(h) => h.finalize().to_vec(),
        };
        (status::OK, out.len() as u64, Vec::new(), out)
    }
}

/// The text of kind 81: `ALG`, or `ALG\tSTART\tLEN` for a part.
fn digest_text(text: &str) -> (&str, &str) {
    text.split_once('\t').unwrap_or((text, ""))
}

/// Kind 81 on a file or its part: streamed in 64 KiB parts, any size; 2 when canceled on the
/// way. A part ends at the end of the file.
pub fn digest_path(path: &str, text: &str, c: &Cancel) -> files::Answer {
    use std::io::{Read, Seek, SeekFrom};
    let (alg, range) = digest_text(text);
    let Some(mut h) = Hash::new(alg) else { return failed(format!("unknown digest {alg}")) };
    let (at, len) = match range_of(range) {
        Ok(r) => r.unwrap_or((0, u64::MAX)),
        Err(e) => return failed(e),
    };
    let mut f = match std::fs::File::open(path) {
        Ok(f) => f,
        Err(e) => return failed(format!("{path}: {}", hostio::kind_name(&e))),
    };
    // A start past the end reads nothing; a read at an offset near `u64::MAX` would fail.
    if at > 0 {
        let sought = f.metadata().and_then(|m| f.seek(SeekFrom::Start(at.min(m.len()))));
        if let Err(e) = sought {
            return failed(format!("{path}: {}", hostio::kind_name(&e)));
        }
    }
    let mut f = f.take(len);
    let mut buf = vec![0u8; 64 << 10];
    loop {
        if c.is_canceled() {
            return (status::CANCELED, 0, Vec::new(), Vec::new());
        }
        match f.read(&mut buf) {
            Ok(0) => return h.answer(),
            Ok(n) => h.update(&buf[..n]),
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(e) => return failed(format!("{path}: {}", hostio::kind_name(&e))),
        }
    }
}

/// Kinds 80 and 81 answered at once (a spec's bytes; a file in the simulation).
pub fn answer_now(kind: u32, src: &Source, text: &str) -> files::Answer {
    match src {
        Source::Path(p) if kind == 80 => read_path(p, text),
        Source::Path(p) => digest_path(p, text, &Cancel::new()),
        #[cfg(feature = "spec")]
        Source::Bytes(b) if kind == 80 => read_bytes(b, text),
        #[cfg(feature = "spec")]
        Source::Bytes(b) => digest_bytes(b, text),
    }
}

/// Kinds 80 and 81 on a file, on the IO pool; the answer goes to `w`.
pub fn submit(w: Waiter, kind: u32, path: String, text: String) -> Arc<Cancel> {
    let c = Cancel::new();
    let cc = c.clone();
    let q = hostio::queue();
    hostio::submit(move || {
        let (st, num, t, body) = if cc.is_canceled() {
            (status::CANCELED, 0, Vec::new(), Vec::new())
        } else if kind == 80 {
            read_path(&path, &text)
        } else {
            digest_path(&path, &text, &cc)
        };
        post(&q, w, st, num, t, body);
    });
    c
}

/// The bytes of a handle's file (a save's copy in spec mode or the simulation).
pub fn bytes_of(src: &Source) -> Result<Vec<u8>, files::Answer> {
    match src {
        Source::Path(p) => std::fs::read(p).map_err(|e| failed(format!("{p}: {}", hostio::kind_name(&e)))),
        #[cfg(feature = "spec")]
        Source::Bytes(b) => Ok(b.clone()),
    }
}

/// Kind 82's copy of a picked file to `to` (the save chooser's answer), on the IO pool.
pub fn copy(w: Waiter, src: Source, to: String) -> Arc<Cancel> {
    let c = Cancel::new();
    let cc = c.clone();
    let q = hostio::queue();
    hostio::submit(move || {
        let r = match bytes_of(&src) {
            Ok(b) => files::run(files::Op::Write, &to, b, 0, &cc),
            Err(e) => e,
        };
        post(&q, w, r.0, r.1, r.2, r.3);
    });
    c
}

// ---------------------------------------------------------------- spec mode

/// `(local-storage K V)`, `(session-storage K V)`: the store before the start.
#[cfg(feature = "spec")]
pub fn seed(session: bool, key: &str, value: &str) {
    with(|s| {
        s.file = Some(None);
        let a = if session { &mut s.session } else { &mut s.local };
        a.insert(key.to_string(), value.to_string());
    })
}

/// `(file NAME TYPE TEXT)`: a file the `files` and `drop` steps can pick.
#[cfg(feature = "spec")]
pub fn add_setup_file(name: &str, mime: &str, text: &str) {
    with(|s| s.setup.push((name.to_string(), mime.to_string(), text.as_bytes().to_vec())))
}

/// `files` and `drop`: handles for the setup's files `names`, in order; the lines of the
/// files given handles (`ID\tSIZE\tMIME\tNAME`), and how many were refused (past
/// `MAX_FILES`). An error names a file the setup does not have.
#[cfg(feature = "spec")]
pub fn pick_setup(names: &[String]) -> Result<(Vec<String>, u64), String> {
    with(|s| {
        let mut lines = Vec::new();
        let mut refused = 0;
        for n in names {
            let Some((name, mime, bytes)) = s.setup.iter().find(|f| f.0 == *n).cloned() else { return Err(format!("no file {n:?} in the setup")) };
            let size = bytes.len();
            match add(s, name.clone(), Source::Bytes(bytes)) {
                Some(id) => lines.push(format!("{id}\t{size}\t{mime}\t{name}")),
                None => refused += 1,
            }
        }
        Ok((lines, refused))
    })
}

/// Kind 82 in spec mode: the save, recorded under its suggested name.
#[cfg(feature = "spec")]
pub fn record_save(name: String, bytes: Vec<u8>) {
    if mutant("save-unrecorded") {
        return;
    }
    with(|s| s.saves.push((name, bytes)))
}

/// `expect-saved`: the bytes of the last save to `name`, else the names saved.
#[cfg(feature = "spec")]
pub fn saved(name: &str) -> Result<Vec<u8>, Vec<String>> {
    with(|s| match s.saves.iter().rev().find(|x| x.0 == name) {
        Some(x) => Ok(x.1.clone()),
        None => Err(s.saves.iter().map(|x| x.0.clone()).collect()),
    })
}

/// `(storage-changed KEY VALUE)`, `(storage-changed KEY)`: another window changed the local
/// area's `key` (set to `value`, or removed). The app's own writes go through the kinds 71 and 75.
#[cfg(feature = "spec")]
pub fn changed_local(key: &str, value: Option<&str>) {
    with(|s| {
        match value {
            Some(v) => s.local.insert(key.to_string(), v.to_string()),
            None => s.local.remove(key),
        };
    })
}

/// `expect-storage`, `expect-no-storage`: the local area's value of `key`.
#[cfg(feature = "spec")]
pub fn local(key: &str) -> Option<String> {
    with(|s| s.local.get(key).cloned())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dir(name: &str) -> String {
        let root = std::env::var("TMPDIR").unwrap_or_else(|_| ".".into());
        let d = format!("{root}/boink-store-test-{name}-{}", std::process::id());
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn json_round_trip_and_escapes() {
        let mut m = BTreeMap::new();
        m.insert("laps".to_string(), "50\n30".to_string());
        m.insert("q\"uote\\".to_string(), "tab\tcr\r\u{1}\u{8}\u{c}/é😀".to_string());
        m.insert("".to_string(), "".to_string());
        let text = encode(&m);
        assert_eq!(text, "{\"\":\"\",\"laps\":\"50\\n30\",\"q\\\"uote\\\\\":\"tab\\tcr\\r\\u0001\\b\\f/é😀\"}");
        assert_eq!(decode(text.as_bytes()).unwrap(), m);
        // Another writer's spelling: whitespace, `\/`, `\u` escapes with a surrogate pair.
        let other = " {\n  \"b\" : \"x\\/y\\u00e9\\ud83d\\ude00\",\n  \"a\":\"1\", \"a\": \"2\"\n}\n";
        let d = decode(other.as_bytes()).unwrap();
        assert_eq!(d.get("b").map(String::as_str), Some("x/yé😀"));
        assert_eq!(d.get("a").map(String::as_str), Some("2"));
        assert_eq!(decode(b"{}").unwrap().len(), 0);
        for bad in [&b""[..], b"[]", b"{\"a\":1}", b"{\"a\":\"b\"", b"{\"a\":\"b\"} x", b"{\"a\" \"b\"}", b"{\"a\":\"\\ud800\"}", b"{\"a\":\"\x01\"}", b"\xff"] {
            assert!(decode(bad).is_err(), "{:?} decoded", String::from_utf8_lossy(bad));
        }
    }

    #[test]
    fn atomic_write_and_bad_file() {
        let d = dir("file");
        let path = format!("{d}/{FILE_NAME}");
        assert!(read_file(&path).is_empty(), "no file: empty");
        let mut m = BTreeMap::new();
        m.insert("k".to_string(), "v\n\"w\"".to_string());
        assert_eq!(write_logged(&path, encode(&m).into_bytes()).0, 200);
        assert_eq!(read_file(&path), m);
        // The write is atomic: no temporary file is left next to it.
        let names: Vec<String> = std::fs::read_dir(&d).unwrap().map(|e| e.unwrap().file_name().to_string_lossy().into_owned()).collect();
        assert_eq!(names, vec![FILE_NAME.to_string()]);
        // A file that is not an object of strings is kept as `.bad`; the area starts empty.
        std::fs::write(&path, b"{\"k\": 3}").unwrap();
        assert!(read_file(&path).is_empty());
        assert!(!std::path::Path::new(&path).exists());
        assert_eq!(std::fs::read(format!("{path}.bad")).unwrap(), b"{\"k\": 3}");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn reads_ranges_and_digests() {
        let d = dir("read");
        let p = format!("{d}/hello.txt");
        std::fs::write(&p, b"hello from a fixture\n").unwrap();
        assert_eq!(read_path(&p, "").3, b"hello from a fixture\n");
        assert_eq!(read_path(&p, "6\t4").3, b"from");
        assert_eq!(read_path(&p, "18\t100").3, b"re\n");
        assert_eq!(read_path(&p, "99\t1").3, b"");
        assert_eq!(read_path(&p, "x").0, status::FAILED);
        assert_eq!(read_path(&format!("{d}/none"), "").0, status::FAILED);
        let h = digest_path(&p, "SHA-256", &Cancel::new());
        let hex: String = h.3.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(hex, "86501f780e3b0baedf53a16cae80a0defcffb5ce1bb167c09ebf9c4f2e669c87");
        assert_eq!(digest_path(&p, "MD5", &Cancel::new()).0, status::FAILED);
        assert_eq!(read_bytes(b"abcdef", "2\t2").3, b"cd");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn base64_vectors_and_strictness() {
        for (raw, text) in [(&b""[..], ""), (b"f", "Zg=="), (b"fo", "Zm8="), (b"foo", "Zm9v"), (b"foob", "Zm9vYg=="), (&[0, 255, 254, 253], "AP/+/Q=="), (&[0xB1, 5, 0, 0, 0, 0, 0, 0, 0], "sQUAAAAAAAAA")] {
            assert_eq!(b64_encode(raw), text);
            assert_eq!(b64_decode(text).as_deref(), Some(raw));
        }
        for bad in ["Zg=", "Z!==", "Zg==Zg==", "Zh==", "Zm9=", "=Zg=", "Zg\n=", "Zm9vY", "====", "Z==="] {
            assert!(b64_decode(bad).is_none(), "{bad:?} decoded");
        }
    }

    #[test]
    fn bytes_kinds_round_trip_as_base64_text() {
        // 75 then 74 on both areas; the text kinds see the base64 text; 76 clears one area.
        let bytes = [1u8, 2, 3, 250, 0, 255];
        assert!(!set_bytes(0, "st5.bin".into(), &bytes), "memory only: no write to wait for");
        assert!(!set_bytes(1, "st5.sess".into(), &[9]));
        assert_eq!(get_bytes(0, "st5.bin"), Some(Ok(bytes.to_vec())));
        assert_eq!(get(0, "st5.bin").as_deref(), Some("AQID+gD/"));
        assert_eq!(get_bytes(1, "st5.bin"), None);
        set(0, "st5.text".into(), Some("not base64!".into()));
        assert_eq!(get_bytes(0, "st5.text"), Some(Err(())));
        assert!(keys(1).1.split('\n').any(|k| k == "st5.sess"));
        clear(1);
        assert!(!keys(1).1.contains("st5.sess"));
        assert_eq!(get_bytes(0, "st5.bin"), Some(Ok(bytes.to_vec())), "the local area is not cleared");
    }

    #[test]
    fn a_waiting_task_is_answered_after_the_flush() {
        let d = dir("flush");
        let path = format!("{d}/{FILE_NAME}");
        let mut m = BTreeMap::new();
        m.insert("k".to_string(), "v".to_string());
        let mut answered = Vec::new();
        let text = encode(&m);
        finish_write(&path, text.clone().into_bytes(), vec![Waiter { task: 1, seq: 7 }, Waiter { task: 2, seq: 8 }], |w, st, _| {
            // At the answer the file holds the area: the write came first.
            assert_eq!(std::fs::read_to_string(&path).ok().as_deref(), Some(text.as_str()), "answered before the flush");
            answered.push((w.task, st));
        });
        assert_eq!(answered, vec![(1, 200), (2, 200)]);
        // A write that fails (the directory is gone) answers 6 to each, not 200.
        let mut failed = Vec::new();
        finish_write(&format!("{d}/gone/{FILE_NAME}"), Vec::new(), vec![Waiter { task: 3, seq: 1 }], |_, st, _| failed.push(st));
        assert_eq!(failed, vec![status::FAILED]);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn another_process_changes_reach_the_drivers_and_own_writes_do_not() {
        let d = dir("watch");
        let path = format!("{d}/{FILE_NAME}");
        let map = |kv: &[(&str, &str)]| kv.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect::<BTreeMap<_, _>>();
        let mut s = Store::new();
        s.file = Some(Some(path.clone()));
        s.local = map(&[("a", "1"), ("b", "2")]);
        // Our own write: the file equals the area, no key changed.
        assert_eq!(write_logged(&path, encode(&s.local).into_bytes()).0, 200);
        s.check = true;
        compare(&mut s);
        assert!(s.external.is_empty(), "the process's own write fired: {:?}", s.external);
        // Another process: a changed value, an added key, a removed key.
        assert_eq!(write_logged(&path, encode(&map(&[("a", "9"), ("c", "3")])).into_bytes()).0, 200);
        s.check = true;
        compare(&mut s);
        assert_eq!(s.external, vec!["a".to_string(), "b".to_string(), "c".to_string()]);
        assert_eq!(s.local, map(&[("a", "9"), ("c", "3")]), "the area takes the file");
        // The same file again: nothing more.
        s.external.clear();
        s.check = true;
        compare(&mut s);
        assert!(s.external.is_empty());
        // A change of the same length as the value it replaces is a change.
        assert_eq!(write_logged(&path, encode(&map(&[("a", "8"), ("c", "3")])).into_bytes()).0, 200);
        s.check = true;
        compare(&mut s);
        assert_eq!(s.external, vec!["a".to_string()]);
        // Unwritten changes of ours wait: the file is not taken for theirs.
        s.external.clear();
        s.local.insert("z".into(), "mine".into());
        s.dirty = true;
        s.check = true;
        compare(&mut s);
        assert!(s.external.is_empty() && s.local.contains_key("z") && s.check, "compared while dirty");
        // A file that is not an object of strings changes nothing; a missing file empties the area.
        s.dirty = false;
        std::fs::write(&path, b"[1]").unwrap();
        compare(&mut s);
        assert!(s.external.is_empty() && s.local.contains_key("z"));
        s.check = true;
        std::fs::remove_file(&path).unwrap();
        compare(&mut s);
        assert_eq!(s.external, vec!["a".to_string(), "c".to_string(), "z".to_string()]);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn the_watcher_notes_a_write_of_the_same_size() {
        let d = dir("sig");
        let path = format!("{d}/{FILE_NAME}");
        let none = sig(&path);
        assert!(none == sig(&path));
        write_logged(&path, b"{\"k\":\"v1\"}".to_vec());
        let one = sig(&path);
        assert!(one != none, "a new file");
        write_logged(&path, b"{\"k\":\"v2\"}".to_vec());
        assert!(sig(&path) != one, "a write that keeps the size moves the signature");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn mime_by_extension() {
        assert_eq!(mime_of("a.TXT"), "text/plain");
        assert_eq!(mime_of("notes.md"), "text/markdown");
        assert_eq!(mime_of("x.jpeg"), "image/jpeg");
        assert_eq!(mime_of("noext"), "");
        assert_eq!(mime_of("a.bin"), "");
    }
}

#[cfg(test)]
mod range_tests {
    use super::*;

    /// The digest (or the status and text of a failure) of `text` on the file and on the
    /// same bytes of a spec, which must agree.
    fn digest_both(path: &str, bytes: &[u8], text: &str) -> (u16, Vec<u8>) {
        let file = digest_path(path, text, &Cancel::new());
        let spec = digest_bytes(bytes, text);
        assert_eq!((file.0, &file.3), (spec.0, &spec.3), "{text:?}");
        (file.0, file.3)
    }

    #[test]
    fn a_digest_of_a_range_is_the_digest_of_those_bytes() {
        use sha2::Digest;
        let bytes: Vec<u8> = (0..200_000u32).map(|i| (i % 251) as u8).collect();
        let dir = std::env::var("TMPDIR").unwrap_or_else(|_| ".".into());
        let path = format!("{dir}/boink-range-test-{}", std::process::id());
        std::fs::write(&path, &bytes).unwrap();
        let sha = |b: &[u8]| (status::OK, sha2::Sha256::digest(b).to_vec());
        assert_eq!(digest_both(&path, &bytes, "SHA-256"), sha(&bytes));
        // Longer than one 64 KiB part of the stream.
        assert_eq!(digest_both(&path, &bytes, "SHA-256\t10\t70000"), sha(&bytes[10..70_010]));
        assert_eq!(digest_both(&path, &bytes, "SHA-256\t199990\t500"), sha(&bytes[199_990..]));
        assert_eq!(digest_both(&path, &bytes, &format!("SHA-256\t{}\t5", u64::MAX)), sha(b""));
        assert_eq!(digest_both(&path, &bytes, "SHA-256\t0\t0"), sha(b""));
        assert_eq!(digest_both(&path, &bytes, "SHA-256\t10").0, status::FAILED);
        assert_eq!(digest_both(&path, &bytes, "MD5\t0\t1").0, status::FAILED);
        let _ = std::fs::remove_file(&path);
    }
}
