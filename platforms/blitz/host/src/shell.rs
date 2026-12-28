//! Our implementations of Blitz's provider traits (docs/gpu/blitz-design.md 3.2):
//!
//! - `HostShell` (`ShellProvider`): redraw requests, the cursor, the window title, IME
//!   enable and cursor area, the clipboard of copy and paste in text fields (M4). With a window it forwards to winit; headless it only
//!   records, so the tests read what Blitz asked for (the IME state above all).
//! - `AssetNet` (`NetProvider`): `asset:` and relative URLs served synchronously from
//!   the app's embedded assets (`Desktop.add_assets!`, call kind 48); anything else is
//!   refused (no file system, no network from HTML or CSS) [decided: embedded only; M4:
//!   remote `<img>` URLs are not downloaded either, each refusal is reported once].
//!
//! Blitz needs `Send + Sync` providers; everything here is used from the main thread,
//! the locks only make the types `Sync`.

use blitz_traits::net::{Bytes, NetHandler, NetProvider, Request};
use blitz_traits::shell::{ClipboardError, SelectRequest, ShellProvider};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use winit::cursor::{Cursor, CursorIcon};
use winit::dpi::{LogicalPosition, LogicalSize};
use winit::window::{ImeCapabilities, ImeEnableRequest, ImeHint, ImePurpose, ImeRequest, ImeRequestData, Window};

/// The title of a window the view gives none.
const DEFAULT_TITLE: &str = "Boink";

/// What Blitz asked of the shell, for tests and for the loop.
#[derive(Default, Debug, Clone)]
pub struct ShellState {
    pub ime_enabled: bool,
    /// Whether the text field that last got the focus holds a password.
    pub ime_password: bool,
    /// The last IME cursor area (logical px): x, y, width, height.
    pub ime_area: Option<(f32, f32, f32, f32)>,
    pub title: Option<String>,
    pub cursor: Option<CursorIcon>,
}

/// `BOINK_LOG_IME=1`: log the IME requests Blitz makes and the IME events the window gets
/// (the manual check `tests/blitz/manual/ime.sh` reads them).
pub static LOG_IME: AtomicBool = AtomicBool::new(false);

/// The hint and purpose of a text field for the input method. Of winit's backends, Wayland's
/// sends them to the system; those of X11, Windows and macOS ignore them.
fn ime_content(is_password: bool) -> (ImeHint, ImePurpose) {
    match is_password {
        true => (ImeHint::HIDDEN_TEXT | ImeHint::SENSITIVE_DATA, ImePurpose::Password),
        false => (ImeHint::NONE, ImePurpose::Normal),
    }
}

fn log_ime(line: &str) {
    if LOG_IME.load(Ordering::Relaxed) {
        eprintln!("[ime] {line}");
    }
}

#[derive(Default)]
pub struct HostShell {
    window: Mutex<Option<Arc<dyn Window>>>,
    redraw: AtomicBool,
    state: Mutex<ShellState>,
    /// Clipboard text Blitz asked for (a paste), delivered as `UiEvent::Paste` right after
    /// the event that asked (`ui::deliver`).
    pastes: Mutex<Vec<String>>,
    /// The lists of selects Blitz asked to open (`select.rs`), opened right after the event.
    selects: Mutex<Vec<SelectRequest>>,
}

impl HostShell {
    pub fn new() -> Arc<HostShell> {
        Arc::new(HostShell::default())
    }

    /// Attach the window (after it was created); from then on requests go to winit.
    pub fn attach(&self, w: Arc<dyn Window>) {
        let st = self.state();
        if let Some(t) = &st.title {
            w.set_title(t);
        }
        *self.window.lock().unwrap_or_else(|e| e.into_inner()) = Some(w);
    }

    pub fn detach(&self) {
        *self.window.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }

    fn window(&self) -> Option<Arc<dyn Window>> {
        self.window.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn state(&self) -> ShellState {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    /// The OS window's title: the one last set, else the default. Read this, not winit's
    /// `title()`, which winit-x11 (0.31.0-beta.4) does not implement (it returns "").
    pub fn title(&self) -> String {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).title.clone().unwrap_or_else(|| DEFAULT_TITLE.into())
    }

    /// The pastes Blitz asked for since the last call.
    pub fn take_pastes(&self) -> Vec<String> {
        std::mem::take(&mut *self.pastes.lock().unwrap_or_else(|e| e.into_inner()))
    }

    /// The select lists Blitz asked for since the last call.
    pub fn take_select_requests(&self) -> Vec<SelectRequest> {
        std::mem::take(&mut *self.selects.lock().unwrap_or_else(|e| e.into_inner()))
    }

    /// A redraw was requested since the last call.
    pub fn take_redraw(&self) -> bool {
        self.redraw.swap(false, Ordering::Relaxed)
    }

    /// Set the title (from `boink-window`'s `title` or the host); Blitz sets it from `<title>`.
    pub fn set_title(&self, title: &str) {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).title = Some(title.to_string());
        if let Some(w) = self.window() {
            w.set_title(title);
        }
    }
}

impl ShellProvider for HostShell {
    fn request_redraw(&self) {
        self.redraw.store(true, Ordering::Relaxed);
        if let Some(w) = self.window() {
            w.request_redraw();
        }
    }

    fn set_cursor(&self, icon: Option<CursorIcon>) {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).cursor = icon;
        if let Some(w) = self.window() {
            match icon {
                Some(icon) => {
                    w.set_cursor_visible(true);
                    w.set_cursor(Cursor::Icon(icon));
                }
                None => {
                    w.set_cursor(Cursor::Icon(CursorIcon::Default));
                    w.set_cursor_visible(false);
                }
            }
        }
    }

    fn set_window_title(&self, title: String) {
        self.set_title(&title);
    }

    fn set_ime_enabled(&self, is_enabled: bool) {
        log_ime(&format!("request enabled={is_enabled}"));
        let (area, is_password) = {
            let mut st = self.state.lock().unwrap_or_else(|e| e.into_inner());
            st.ime_enabled = is_enabled;
            (st.ime_area.unwrap_or((0.0, 0.0, 1.0, 1.0)), st.ime_password)
        };
        if let Some(w) = self.window() {
            if is_enabled {
                // The cursor area and the purpose are capabilities: enabled with initial
                // values (winit refuses later updates of a capability that was not enabled).
                let (hint, purpose) = ime_content(is_password);
                let data = ImeRequestData::default()
                    .with_cursor_area(LogicalPosition::new(area.0, area.1).into(), LogicalSize::new(area.2, area.3).into())
                    .with_hint_and_purpose(hint, purpose);
                if let Some(req) = ImeEnableRequest::new(ImeCapabilities::new().with_cursor_area().with_hint_and_purpose(), data) {
                    let _ = w.request_ime_update(ImeRequest::Enable(req));
                }
            } else {
                let _ = w.request_ime_update(ImeRequest::Disable);
            }
        }
    }

    /// Ctrl+V in a text field (M4): the clipboard of `hostio::desktop` (the system's in a
    /// window, the app's own headless), delivered as a paste after this event.
    fn request_clipboard_text(&self) -> Result<(), ClipboardError> {
        match crate::hostio::desktop::clipboard_text() {
            Some(t) => {
                self.pastes.lock().unwrap_or_else(|e| e.into_inner()).push(t);
                Ok(())
            }
            None => Err(ClipboardError),
        }
    }

    /// A select's list (DF1): drawn by `select.rs` right after the event.
    fn open_select(&self, request: SelectRequest) {
        self.selects.lock().unwrap_or_else(|e| e.into_inner()).push(request);
    }

    /// Ctrl+C and Ctrl+X in a text field.
    fn set_clipboard_text(&self, text: String) -> Result<(), ClipboardError> {
        crate::hostio::desktop::set_clipboard_text(&text);
        Ok(())
    }

    fn set_ime_password(&self, is_password: bool) {
        log_ime(&format!("request password={is_password}"));
        self.state.lock().unwrap_or_else(|e| e.into_inner()).ime_password = is_password;
        // winit refuses this while the IME is disabled; `set_ime_enabled` sends it then
        if let Some(w) = self.window() {
            let (hint, purpose) = ime_content(is_password);
            let _ = w.request_ime_update(ImeRequest::Update(ImeRequestData::default().with_hint_and_purpose(hint, purpose)));
        }
    }

    fn set_ime_cursor_area(&self, x: f32, y: f32, width: f32, height: f32) {
        log_ime(&format!("request cursor_area {x:.0},{y:.0} {width:.0}x{height:.0}"));
        self.state.lock().unwrap_or_else(|e| e.into_inner()).ime_area = Some((x, y, width, height));
        if let Some(w) = self.window() {
            let _ = w.request_ime_update(ImeRequest::Update(
                ImeRequestData::default().with_cursor_area(LogicalPosition::new(x, y).into(), LogicalSize::new(width, height).into()),
            ));
        }
    }
}

// ---------------------------------------------------------------- embedded assets

static ASSETS: Mutex<Option<HashMap<String, Vec<u8>>>> = Mutex::new(None);

/// `Desktop.add_assets!` (call kind 48): keep `bytes` under `name` (a later one replaces it).
pub fn add_asset(name: &str, bytes: Vec<u8>) {
    ASSETS.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_with(HashMap::new).insert(name.to_string(), bytes);
}

pub fn asset(name: &str) -> Option<Vec<u8>> {
    ASSETS.lock().unwrap_or_else(|e| e.into_inner()).as_ref().and_then(|m| m.get(name).cloned())
}

/// The stylesheets of the app, in the order of their names: the top-level `*.css` of `www/` beside
/// the program (`boink build` copies it there), or of `$BOINK_WWW`. Every file of the folder is an
/// asset too, so that a `url()` or a `<link>` finds it by its path. Empty with no folder.
pub fn app_css() -> &'static str {
    static CSS: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    CSS.get_or_init(|| {
        let dir = std::env::var_os("BOINK_WWW").map(std::path::PathBuf::from).or_else(|| Some(std::env::current_exe().ok()?.parent()?.join("www")));
        dir.map(|d| read_www(&d)).unwrap_or_default()
    })
}

fn read_www(root: &std::path::Path) -> String {
    let mut sheets = std::collections::BTreeMap::new();
    let mut folders = vec![root.to_path_buf()];
    while let Some(folder) = folders.pop() {
        for entry in std::fs::read_dir(folder).into_iter().flatten().flatten() {
            let path = entry.path();
            if entry.file_name().to_string_lossy().starts_with('.') {
                continue;
            }
            if path.is_dir() {
                folders.push(path);
                continue;
            }
            let Ok(name) = path.strip_prefix(root).map(|p| p.to_string_lossy().replace('\\', "/")) else { continue };
            let Ok(bytes) = std::fs::read(&path) else { continue };
            if !name.contains('/') && name.ends_with(".css") {
                sheets.insert(name.clone(), String::from_utf8_lossy(&bytes).into_owned());
            }
            add_asset(&name, bytes);
        }
    }
    sheets.into_values().collect::<Vec<_>>().join("\n")
}

/// The base URL of every document: relative URLs (`href="tw.css"`) become `asset:///tw.css`.
pub const BASE_URL: &str = "asset:///";

/// The asset name of a URL: `asset:name`, `asset:///name`; None for other schemes.
pub fn asset_name(url: &blitz_traits::net::Url) -> Option<String> {
    if url.scheme() != "asset" {
        return None;
    }
    let p = url.path().trim_start_matches('/');
    Some(p.to_string())
}

/// URLs refused so far (each is reported once).
static REFUSED: Mutex<Option<std::collections::HashSet<String>>> = Mutex::new(None);

/// The refusal of a URL that is not an embedded asset, once per URL, on standard error
/// (`BOINK_QUIET_ASSETS=1` silences it). The platform never downloads `http(s)` URLs of
/// `<img>`, CSS `url()` or `<link>` at run time [decided, M4]: content is embedded.
fn refused(url: &blitz_traits::net::Url) {
    let u = url.to_string();
    let first = REFUSED.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_with(Default::default).insert(u.clone());
    if !first || std::env::var_os("BOINK_QUIET_ASSETS").is_some_and(|v| v != "0") {
        return;
    }
    if matches!(url.scheme(), "http" | "https") {
        eprintln!(
            "[host] not loaded: {u} (the Blitz platform downloads no remote URLs for <img>, CSS url() or <link>; embed the file and add it with Desktop.add_assets!, then use asset:NAME; bytes the app fetched itself can be added the same way from a task)"
        );
    } else if url.scheme() == "asset" {
        eprintln!("[host] not loaded: {u} (no embedded asset of that name: add it with Desktop.add_assets!)");
    } else {
        eprintln!("[host] not loaded: {u} (only embedded assets, asset:NAME, are served: add the file with Desktop.add_assets!)");
    }
}

/// The refusals reported so far (tests).
pub fn refused_urls() -> Vec<String> {
    let mut v: Vec<String> = REFUSED.lock().unwrap_or_else(|e| e.into_inner()).as_ref().map(|s| s.iter().cloned().collect()).unwrap_or_default();
    v.sort();
    v
}

pub struct AssetNet;

impl NetProvider for AssetNet {
    fn fetch(&self, _doc_id: usize, request: Request, handler: Box<dyn NetHandler>) {
        let url = request.url.to_string();
        match asset_name(&request.url).and_then(|n| asset(&n)) {
            Some(bytes) => handler.bytes(url, Bytes::from(bytes)),
            None => {
                refused(&request.url);
                handler.error(url, "not an embedded asset".into());
            }
        }
    }
}
