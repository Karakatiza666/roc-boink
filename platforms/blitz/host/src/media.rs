//! Files, pictures, uploads, sounds and saves: `libboink_media` (hostlib/media/api.zig has the
//! contract of its C table, mirrored here). The library is loaded at the first call that needs it,
//! so an app without `Asset`, `TextRaster`, `Audio` and `Saves` never loads it, and `boink build`
//! need not put it beside such an app. Without it the calls answer 3.
//!
//! The library has its own threads. Two things come back from them:
//! - `wake` says that a ticket has its answer: a completion for the task that waits.
//! - An upload (kind 145) writes to the GPU, which this host's main thread owns. `submit_owned`
//!   queues the part and pushes a completion for `GPU_TASK`; `pump` writes it and tells the
//!   library.
//!
//! The library is `$BOINK_MEDIA_LIB`, else beside the program (`boink build` puts it there,
//! zig/boink/src/media.zig). The files of the app are in `$BOINK_ASSETS`, else `assets/` beside
//! the program, else `.boink/<program>/assets` (a build in the app's folder). The saves are in
//! `<data dir>/saves`.

use crate::completion::{Completion, Queue, Waiter};
use std::collections::{HashMap, VecDeque};
use std::ffi::c_void;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};

/// The `task` of the completion that says the GPU has a part to write.
pub const GPU_TASK: u64 = u64::MAX - 8;

/// The ticket 0 of the library means out of memory.
const NO_TICKET: u64 = 0;

#[repr(C)]
struct Reply {
    status: u16,
    num: u64,
    text: *mut u8,
    text_len: usize,
    body: *mut u8,
    body_len: usize,
}

impl Default for Reply {
    fn default() -> Reply {
        Reply { status: 0, num: 0, text: std::ptr::null_mut(), text_len: 0, body: std::ptr::null_mut(), body_len: 0 }
    }
}

unsafe fn bytes<'a>(p: *const u8, len: usize) -> &'a [u8] {
    if p.is_null() || len == 0 { &[] } else { unsafe { std::slice::from_raw_parts(p, len) } }
}

type Release = unsafe extern "C" fn(*mut c_void, u64);

#[repr(C)]
struct GpuTable {
    ctx: *mut c_void,
    submit_owned: unsafe extern "C" fn(*mut c_void, u32, u64, *const u8, usize, *const u8, usize, u64, Release, *mut c_void, u64) -> u64,
    take: unsafe extern "C" fn(*mut c_void, u64, *mut Reply) -> u32,
    drop: unsafe extern "C" fn(*mut c_void, *mut Reply),
}

#[repr(C)]
struct Options {
    wake: unsafe extern "C" fn(*mut c_void, u64),
    ctx: *mut c_void,
    assets: *const u8,
    assets_len: usize,
    opener: *const c_void,
    saves: *const u8,
    saves_len: usize,
    silent: u32,
    unpaced: u32,
}

#[repr(C)]
struct Table {
    version: u32,
    start: unsafe extern "C" fn(*const Options) -> *mut c_void,
    stop: unsafe extern "C" fn(*mut c_void),
    submit: unsafe extern "C" fn(*mut c_void, u32, u64, *const u8, usize, *const u8, usize, u64) -> u64,
    take: unsafe extern "C" fn(*mut c_void, u64, *mut Reply) -> u32,
    drop: unsafe extern "C" fn(*mut c_void, *mut Reply),
    cancel: unsafe extern "C" fn(*mut c_void, u64),
    end_scope: unsafe extern "C" fn(*mut c_void, u64),
    tell: unsafe extern "C" fn(*mut c_void, u32, u64, *const u8, usize),
    gpu: unsafe extern "C" fn(*mut c_void, *const GpuTable),
    gpu_answer: unsafe extern "C" fn(*mut c_void, u64) -> u32,
    frame: unsafe extern "C" fn(*mut c_void, u64),
    audio_state: unsafe extern "C" fn(*mut c_void, u64, *mut [u32; 5]),
    hide: unsafe extern "C" fn(*mut c_void, u32),
    audio: unsafe extern "C" fn(*mut c_void, u32),
    flush: unsafe extern "C" fn(*mut c_void, u32) -> u32,
    changed: unsafe extern "C" fn(*mut c_void, *const u8, usize) -> u32,
    hold: unsafe extern "C" fn(*mut c_void, u32),
}

/// The version of the table that this mirror has.
const VERSION: u32 = 1;

/// A part of an upload that waits for the main thread.
struct Part {
    ticket: u64,
    text: Vec<u8>,
    body: usize,
    body_len: usize,
    release: Release,
    ctx: usize,
    token: u64,
}

impl Part {
    fn release(&self) {
        // The library's promise: `release` can run on any thread, once.
        unsafe { (self.release)(self.ctx as *mut c_void, self.token) };
    }
}

/// The GPU side of the uploads.
#[derive(Default)]
struct Uploads {
    parts: VecDeque<Part>,
    answers: HashMap<u64, (u16, Vec<u8>)>,
    last: u64,
}

/// The frames of the spec host are its `advance` steps, as in a web spec. The library does not
/// pace there (`unpaced`): this host writes `FRAME_BYTES` of parts in one frame.
#[cfg(feature = "spec")]
static ROOM: std::sync::atomic::AtomicI64 = std::sync::atomic::AtomicI64::new(FRAME_BYTES);
#[cfg(feature = "spec")]
const FRAME_BYTES: i64 = 4 << 20;

/// A frame of the spec host: the parts that wait can go on.
#[cfg(feature = "spec")]
pub fn spec_frame() {
    use std::sync::atomic::Ordering::Relaxed;
    ROOM.store((ROOM.load(Relaxed) + FRAME_BYTES).min(FRAME_BYTES), Relaxed);
    pump_later();
}

/// `host upload-room N`: the bytes that the parts of this frame may still take.
#[cfg(feature = "spec")]
pub fn spec_room(bytes: i64) {
    ROOM.store(bytes, std::sync::atomic::Ordering::Relaxed);
}

/// Wake the main loop, which then calls `pump`.
fn pump_later() {
    if let Some(q) = lock(&LOOP).as_ref() {
        q.push(Completion::new(Waiter { task: GPU_TASK, seq: 0 }, 200, 0, Vec::new(), Vec::new()));
    }
}

/// The queue of the main loop; None until the library is loaded and after `shutdown`.
static LOOP: Mutex<Option<Queue>> = Mutex::new(None);
static UPLOADS: Mutex<Option<Uploads>> = Mutex::new(None);
/// The waiting tasks by ticket.
static WAITS: Mutex<Option<HashMap<u64, (Waiter, Queue)>>> = Mutex::new(None);

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

unsafe extern "C" fn wake(_: *mut c_void, ticket: u64) {
    if let Some((w, q)) = lock(&WAITS).as_mut().and_then(|m| m.remove(&ticket)) {
        q.push(Completion::new(w, 200, 0, Vec::new(), Vec::new()));
    }
}

unsafe extern "C" fn submit_owned(_: *mut c_void, _kind: u32, _num: u64, text: *const u8, text_len: usize, body: *const u8, body_len: usize, _scope: u64, release: Release, ctx: *mut c_void, token: u64) -> u64 {
    let ticket = {
        let mut g = lock(&UPLOADS);
        let u = g.get_or_insert_with(Uploads::default);
        u.last += 1;
        let ticket = u.last;
        let text = unsafe { bytes(text, text_len) }.to_vec();
        u.parts.push_back(Part { ticket, text, body: body as usize, body_len, release, ctx: ctx as usize, token });
        ticket
    };
    // Not `wake`: the completion is drained by the main loop, after this call has returned.
    pump_later();
    ticket
}

unsafe extern "C" fn take_upload(_: *mut c_void, ticket: u64, out: *mut Reply) -> u32 {
    let Some((status, text)) = lock(&UPLOADS).as_mut().and_then(|u| u.answers.remove(&ticket)) else { return 0 };
    let text = text.into_boxed_slice();
    let len = text.len();
    unsafe { *out = Reply { status, text: Box::into_raw(text).cast::<u8>(), text_len: len, ..Reply::default() } };
    1
}

unsafe extern "C" fn drop_upload(_: *mut c_void, a: *mut Reply) {
    let a = unsafe { &mut *a };
    if !a.text.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(a.text, a.text_len)) });
    }
    *a = Reply::default();
}

/// An answer of a kind that waits, copied out of the library.
pub struct Answer {
    pub status: u16,
    pub num: u64,
    pub text: Vec<u8>,
    pub body: Vec<u8>,
}

/// The loaded library and its service.
pub struct Media {
    table: &'static Table,
    service: *mut c_void,
}

// The service is thread safe (hostlib/media/api.zig), and the pointer never changes.
unsafe impl Send for Media {}
unsafe impl Sync for Media {}

static MEDIA: OnceLock<Option<Media>> = OnceLock::new();

/// Beside the program, unless `$BOINK_name` names another place.
fn beside(var: &str, name: &str) -> Option<PathBuf> {
    if let Some(p) = std::env::var_os(var).filter(|p| !p.is_empty()) {
        return Some(p.into());
    }
    let exe = std::env::current_exe().ok()?;
    Some(exe.parent()?.join(name))
}

const LIBRARY: &str = if cfg!(windows) {
    "boink_media.dll"
} else if cfg!(target_os = "macos") {
    "libboink_media.dylib"
} else {
    "libboink_media.so"
};

fn library_path() -> Option<PathBuf> {
    beside("BOINK_MEDIA_LIB", LIBRARY)
}

fn assets_path() -> Option<PathBuf> {
    let beside_program = beside("BOINK_ASSETS", "assets")?;
    if beside_program.is_dir() {
        return Some(beside_program);
    }
    // What the plugins of the app made, for a program that was built into the app's folder.
    let exe = std::env::current_exe().ok()?;
    let made = exe.parent()?.join(".boink").join(exe.file_stem()?).join("assets");
    Some(if made.is_dir() { made } else { beside_program })
}

/// Whether the library is there, without loading it: the facts `assets`, `audio` and `saves`.
pub fn available() -> bool {
    library_path().is_some_and(|p| p.is_file())
}

unsafe fn open_table(path: &std::path::Path) -> Result<&'static Table, String> {
    let library = unsafe { libloading::Library::new(path) }.map_err(|e| e.to_string())?;
    let table: *const Table = *unsafe { library.get::<*const Table>(b"boink_media_api\0") }.map_err(|e| e.to_string())?;
    // The library stays loaded for the life of the process.
    std::mem::forget(library);
    let table = unsafe { table.as_ref() }.ok_or("no symbol boink_media_api")?;
    if table.version != VERSION {
        return Err(format!("libboink_media has version {}, this host {VERSION}", table.version));
    }
    Ok(table)
}

fn load() -> Option<Media> {
    let path = library_path().filter(|p| p.is_file())?;
    let table = match unsafe { open_table(&path) } {
        Ok(t) => t,
        Err(why) => {
            eprintln!("[host] {why}");
            return None;
        }
    };
    let assets = assets_path().unwrap_or_default();
    let assets = assets.as_os_str().as_encoded_bytes();
    let (status, _, data, _) = crate::hostio::files::data_dir();
    let saves = if status == 200 { [&data[..], b"/saves"].concat() } else { Vec::new() };
    let spec = cfg!(feature = "spec");
    let options = Options {
        wake,
        ctx: std::ptr::null_mut(),
        assets: assets.as_ptr(),
        assets_len: assets.len(),
        opener: std::ptr::null(),
        saves: if saves.is_empty() { std::ptr::null() } else { saves.as_ptr() },
        saves_len: saves.len(),
        silent: spec as u32,
        unpaced: spec as u32,
    };
    let service = unsafe { (table.start)(&options) };
    if service.is_null() {
        eprintln!("[host] libboink_media: out of memory");
        return None;
    }
    let gpu = GpuTable { ctx: service, submit_owned, take: take_upload, drop: drop_upload };
    // The library copies the table.
    unsafe { (table.gpu)(service, &gpu) };
    Some(Media { table, service })
}

/// The service, loaded at the first call. None: no library.
pub fn get(queue: &Queue) -> Option<&'static Media> {
    let m = MEDIA.get_or_init(load).as_ref();
    if m.is_some() {
        *lock(&LOOP) = Some(queue.clone());
    }
    m
}

/// The service if it was loaded.
pub fn loaded() -> Option<&'static Media> {
    MEDIA.get().and_then(Option::as_ref)
}

impl Media {
    /// Start a kind that waits for `w`. `wake` can come before the library's `submit` returns, so
    /// the lock is held until the ticket is noted. Returns `NO_TICKET` when out of memory, and
    /// then nothing will wake `w`.
    pub fn submit(&self, kind: u32, num: u64, text: &[u8], body: &[u8], scope: u64, w: Waiter, q: &Queue) -> u64 {
        let mut waits = lock(&WAITS);
        let ticket = unsafe { (self.table.submit)(self.service, kind, num, text.as_ptr(), text.len(), body.as_ptr(), body.len(), scope) };
        if ticket != NO_TICKET {
            waits.get_or_insert_with(HashMap::new).insert(ticket, (w, q.clone()));
        }
        ticket
    }

    /// The answer of `ticket`, None when it is not ready.
    pub fn take(&self, ticket: u64) -> Option<Answer> {
        let mut r = Reply::default();
        if ticket == NO_TICKET || unsafe { (self.table.take)(self.service, ticket, &mut r) } == 0 {
            return None;
        }
        let a = Answer { status: r.status, num: r.num, text: unsafe { bytes(r.text, r.text_len) }.to_vec(), body: unsafe { bytes(r.body, r.body_len) }.to_vec() };
        unsafe { (self.table.drop)(self.service, &mut r) };
        Some(a)
    }

    /// The task that waited for `ticket` was canceled.
    pub fn cancel(&self, ticket: u64) {
        if ticket == NO_TICKET {
            return;
        }
        lock(&WAITS).as_mut().map(|m| m.remove(&ticket));
        unsafe { (self.table.cancel)(self.service, ticket) };
        // The answer (status 2) is there at once. `take` frees the job.
        self.take(ticket);
    }

    pub fn end_scope(&self, scope: u64) {
        unsafe { (self.table.end_scope)(self.service, scope) };
    }

    /// The kinds with no answer: 147, 155 and 156.
    pub fn tell(&self, kind: u32, num: u64, body: &[u8]) {
        unsafe { (self.table.tell)(self.service, kind, num, body.as_ptr(), body.len()) };
    }

    /// A frame is shown, with a command list of `list_bytes`.
    pub fn frame(&self, list_bytes: u64) {
        unsafe { (self.table.frame)(self.service, list_bytes) };
    }

    /// Words 192 to 196 of the fixed block.
    pub fn audio_state(&self, now_ns: u64) -> [u32; 5] {
        let mut out = [0; 5];
        unsafe { (self.table.audio_state)(self.service, now_ns, &mut out) };
        out
    }

    pub fn hide(&self, hidden: bool) {
        unsafe { (self.table.hide)(self.service, hidden as u32) };
    }

    /// The spec host: jobs wait and do not start, until `held` is false.
    #[cfg(feature = "spec")]
    pub fn hold(&self, held: bool) {
        unsafe { (self.table.hold)(self.service, held as u32) };
    }

    /// The spec host: files of `assets/` changed, a path on each line. True: a task takes them.
    #[cfg(feature = "spec")]
    pub fn changed(&self, paths: &str) -> bool {
        unsafe { (self.table.changed)(self.service, paths.as_ptr(), paths.len()) != 0 }
    }

    /// The main thread: write the parts that wait, and tell the library.
    pub fn pump(&self, write: impl Fn(&[u8], &[u8]) -> (u16, Vec<u8>)) {
        loop {
            #[cfg(feature = "spec")]
            if ROOM.load(std::sync::atomic::Ordering::Relaxed) <= 0 {
                return;
            }
            let Some(part) = lock(&UPLOADS).as_mut().and_then(|u| u.parts.pop_front()) else { return };
            // The bytes live until `release`.
            let (status, text) = write(&part.text, unsafe { bytes(part.body as *const u8, part.body_len) });
            #[cfg(feature = "spec")]
            ROOM.fetch_sub(part.body_len as i64, std::sync::atomic::Ordering::Relaxed);
            part.release();
            lock(&UPLOADS).get_or_insert_with(Uploads::default).answers.insert(part.ticket, (status, text));
            unsafe { (self.table.gpu_answer)(self.service, part.ticket) };
        }
    }
}

/// The end of the run, before the GPU service stops: finish the saves and stop the threads.
pub fn shutdown() {
    let Some(m) = loaded() else { return };
    unsafe { (m.table.gpu)(m.service, std::ptr::null()) };
    lock(&LOOP).take();
    lock(&UPLOADS).take().into_iter().flat_map(|u| u.parts).for_each(|p| p.release());
    unsafe { (m.table.stop)(m.service) };
    lock(&WAITS).take();
}
