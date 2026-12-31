//! Dev mode's entry points (docs/gpu/blitz-design.md 12; FL1b). The code is in `devimpl`; this module reaches
//! it only through `TABLE`, which only `roc_dev` (the hosted `Host.dev!`) sets. An app whose
//! `main` has no `dev` field never names `roc_dev`, so the linker drops `roc_dev`, `IMPL`
//! and all of `devimpl` from its executable; each function here is then its `None` arm.

use crate::devimpl as d;
use crate::roc_platform_abi::RocBox;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicPtr, Ordering};

pub struct Table {
    on: fn() -> bool,
    watch: fn(Arc<dyn Fn() + Send + Sync>),
    stop: fn(),
    quit_seen: fn() -> bool,
    term_pending: fn() -> bool,
    take_term: fn() -> bool,
    restored: fn(&str) -> Option<Geo>,
    save: fn(&[Geo]) -> std::io::Result<()>,
    kept_model: fn(RocBox) -> RocBox,
    apply_notice: fn() -> bool,
    apply_error: fn() -> bool,
    apply_specs: fn() -> bool,
    apply_assets: fn(),
    apply_ask: fn(),
    surface_image: fn(&str) -> Option<peniko::ImageData>,
    painted: fn(),
    error_path: fn() -> Option<PathBuf>,
    key_of: fn(&crate::blitzview::Blitz, usize) -> String,
    docs_geos: fn() -> Vec<Geo>,
    restore_doc: fn(usize) -> bool,
    restored_window: fn(&str) -> Option<Geo>,
    save_term: fn(&[Geo]),
    harness_turn: fn() -> Vec<String>,
    harness_restore: fn() -> Option<String>,
    harness_notice: fn() -> Option<String>,
}

/// One window's place (the callers gather it; devimpl keeps it in the state file).
#[derive(Clone, Debug, PartialEq)]
pub struct Geo {
    pub key: String,
    /// The outer position; None where the OS does not tell or place (Wayland).
    pub pos: Option<(f64, f64)>,
    /// The size of the content area.
    pub size: (f64, f64),
    pub maximized: bool,
}

static IMPL: Table = Table {
    on: d::on,
    watch: d::watch,
    stop: d::stop,
    quit_seen: d::quit_seen,
    term_pending: d::term_pending,
    take_term: d::take_term,
    restored: d::restored,
    save: d::save,
    kept_model: d::kept_model,
    apply_notice: d::apply_notice,
    apply_error: d::apply_error,
    apply_specs: d::apply_specs,
    apply_assets: d::apply_assets,
    apply_ask: d::apply_ask,
    surface_image: d::surface_image,
    painted: d::painted,
    error_path: d::error_path,
    key_of: d::key_of,
    docs_geos: d::docs_geos,
    restore_doc: d::restore_doc,
    restored_window: d::restored_window,
    save_term: d::save_term,
    harness_turn: d::harness_turn,
    harness_restore: d::harness_restore,
    harness_notice: d::harness_notice,
};

/// An exported symbol, so the compiler cannot know what is stored in it. As a private static
/// it has one possible value besides null, and fat LTO then turns every call through the
/// table into a direct call of `devimpl` (measured: proto1, all of `devimpl` stayed linked).
#[unsafe(no_mangle)]
pub static BOINK_DEV_TABLE: AtomicPtr<Table> = AtomicPtr::new(std::ptr::null_mut());
/// `main` runs the window or the `--boink-ui` harness: the modes that have dev mode.
static ARMED: AtomicBool = AtomicBool::new(false);

fn t() -> Option<&'static Table> {
    unsafe { BOINK_DEV_TABLE.load(Ordering::Relaxed).as_ref() }
}

/// `main`, before the window or the harness starts (where it called `init`).
pub fn arm() {
    ARMED.store(true, Ordering::Relaxed);
}

/// `Host.dev!`: the app was built by `boink dev` (its `main` has `dev`). The platform calls
/// it at the start of `roc_init`, before the kept model is asked for and before a window opens.
#[unsafe(no_mangle)]
pub extern "C" fn roc_dev() {
    if ARMED.load(Ordering::Relaxed) && t().is_none() {
        BOINK_DEV_TABLE.store(&IMPL as *const Table as *mut Table, Ordering::Relaxed);
        d::init();
    }
}

pub fn on() -> bool {
    t().is_some_and(|t| (t.on)())
}
pub fn watch(wake: Arc<dyn Fn() + Send + Sync>) {
    if let Some(t) = t() {
        (t.watch)(wake)
    }
}
pub fn stop() {
    if let Some(t) = t() {
        (t.stop)()
    }
}
pub fn quit_seen() -> bool {
    t().is_some_and(|t| (t.quit_seen)())
}
pub fn term_pending() -> bool {
    t().is_some_and(|t| (t.term_pending)())
}
pub fn take_term() -> bool {
    t().is_some_and(|t| (t.take_term)())
}
pub fn restored(key: &str) -> Option<Geo> {
    (t()?.restored)(key)
}
pub fn save(geos: &[Geo]) -> std::io::Result<()> {
    match t() {
        Some(t) => (t.save)(geos),
        None => Ok(()),
    }
}
pub fn kept_model(fresh: RocBox) -> RocBox {
    match t() {
        Some(t) => (t.kept_model)(fresh),
        None => fresh,
    }
}
pub fn apply_notice() -> bool {
    t().is_some_and(|t| (t.apply_notice)())
}
pub fn apply_error() -> bool {
    t().is_some_and(|t| (t.apply_error)())
}
pub fn apply_specs() -> bool {
    t().is_some_and(|t| (t.apply_specs)())
}
pub fn apply_assets() {
    if let Some(t) = t() {
        (t.apply_assets)()
    }
}
pub fn apply_ask() {
    if let Some(t) = t() {
        (t.apply_ask)()
    }
}
/// The pixels of the GPU surface `name` while `boink ask` takes a picture.
pub fn surface_image(name: &str) -> Option<peniko::ImageData> {
    t().and_then(|t| (t.surface_image)(name))
}
pub fn painted() {
    if let Some(t) = t() {
        (t.painted)()
    }
}
pub fn error_path() -> Option<PathBuf> {
    (t()?.error_path)()
}
pub fn key_of(all: &crate::blitzview::Blitz, k: usize) -> String {
    match t() {
        Some(t) => (t.key_of)(all, k),
        None => String::new(),
    }
}
pub fn docs_geos() -> Vec<Geo> {
    match t() {
        Some(t) => (t.docs_geos)(),
        None => Vec::new(),
    }
}
pub fn restore_doc(k: usize) -> bool {
    t().is_some_and(|t| (t.restore_doc)(k))
}
pub fn restored_window(key: &str) -> Option<Geo> {
    (t()?.restored_window)(key)
}
pub fn save_term(geos: &[Geo]) {
    if let Some(t) = t() {
        (t.save_term)(geos)
    }
}
pub fn harness_turn() -> Vec<String> {
    t().map_or_else(Vec::new, |t| (t.harness_turn)())
}
pub fn harness_restore() -> Option<String> {
    (t()?.harness_restore)()
}
pub fn harness_notice() -> Option<String> {
    (t()?.harness_notice)()
}
