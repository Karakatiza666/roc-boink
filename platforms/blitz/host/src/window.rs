//! The windows (docs/gpu/blitz-design.md 5): winit 0.31 with our own `ApplicationHandler`
//! (no `blitz-shell`), Vello on wgpu, one OS window per window document of `ui` (the
//! main one, and one per secondary `boink-window`, milestone M6).
//!
//! One loop turn (5.2):
//!
//! - `window_event`: convert the winit event to a Blitz `UiEvent` (the converters are
//!   blitz-shell's, which are `pub(crate)` there) and run the `EventDriver` of the
//!   window's document with the router, which records; resize, scale, theme, close, focus.
//! - `proxy_wake_up`: nothing (an IO completion or an AccessKit request; the turn drains
//!   the queues).
//! - `about_to_wait`: the turn: dispatch the recorded events (Roc handlers on the main
//!   stack), the due `every` timers, AccessKit actions, the task writes, one scheduler
//!   turn (`tasks::real_turn`: completions, timers, fibers under the 8 ms budget), apply
//!   the ops; then open the windows the view mounted, close the ones it unmounted, apply
//!   changed window attributes (title, size, limits, position, resizable), raise the ones
//!   a focus move went to; `request_redraw` only where ops were applied or Blitz asked
//!   for it; then `ControlFlow::Poll` while tasks are runnable, `WaitUntil` the next
//!   timer, else `Wait`.
//! - `RedrawRequested`: resolve and paint that window at the animation clock (`anim.rs`;
//!   desktop work queue Q8); send its AccessKit tree; no Roc. While a CSS transition or
//!   animation runs (`is_animating`), or a `frame` subscription of the window is mounted
//!   (A9), the next frame is asked for; when they end the loop waits again. The turn after
//!   a frame fires each `frame` subscription once (`ui::run_frames`). The transition and animation events those resolves queue run in the
//!   next turn (`ui::run_queued_events`), and so do the leaving blocks whose outro ended
//!   (`ui::run_leaves`, docs/ANIMATION_DESIGN.md 4.2); the loop also wakes at the 10 s
//!   guard of a leave.
//!
//! Closing: the window manager's close runs the window's `on_close` (`ui::close_request`);
//! without one, the main window ends the app and another window stays. Unmounting a
//! window closes it; unmounting the main window's `boink-window` ends the app (exit 0).
//!
//! Idle is zero CPU: no turn and no frame without input, a timer or a completion.
//! Client-side decorations on Wayland come from winit (`wayland-csd-adwaita`), per window.
//!
//! The colour scheme (`prefers-color-scheme`): on Linux and the BSDs the XDG desktop
//! portal's `color-scheme` (portal.rs; winit reports no system theme there), read before
//! the windows open (waiting at most `SCHEME_WAIT` from the start) and followed while the
//! app runs; every window document gets it, and every OS window as its theme (the
//! decorations; sctk-adwaita then does not ask the portal itself). Elsewhere, and without
//! a portal, winit's `theme()` and `ThemeChanged` as before.

use crate::a11y::{self, A11y};
use crate::blitzview::{DEFAULT_CHILD_SIZE, WinAttrs};
use crate::completion::Waker;
use crate::engine;
use crate::roc;
use crate::reentry::{Deferred, Gate};
use crate::router::Pending;
use crate::tasks;
use crate::ui;
use crate::view;
use anyrender::{RenderContext, WindowRenderer};
use anyrender_vello::{VelloRendererOptions, VelloSharedContext, VelloWindowRenderer};
use blitz_traits::events::{
    BlitzImeEvent, BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, BlitzWheelPhase, BlitzWheelSource, KeyState,
    MouseEventButton, MouseEventButtons, PointerCoords, PointerDetails, UiEvent,
};
use blitz_traits::shell::ColorScheme;
use keyboard_types::{Code, Key, Modifiers, NamedKey};
use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant};
use winit::application::ApplicationHandler;
use winit::dpi::{LogicalPosition, LogicalSize, PhysicalPosition, Size};
use winit::event::{ButtonSource, DeviceEvent, DeviceId, ElementState, Ime, MouseButton, PointerSource, TabletToolData, WindowEvent};
use winit::data_transfer::{DataTransferId, TypeHint};
use winit::event_loop::{ActiveEventLoop, AsyncRequestSerial, ControlFlow, DndAction, EventLoop};
use winit::keyboard::{Key as WinitKey, ModifiersState, PhysicalKey};
use winit::window::{CursorGrabMode, Theme, Window, WindowAttributes, WindowId};

/// The longest the window loop waits for the portal's colour scheme before it opens the
/// windows, from the start of `run` (the portal answers in 5-10 ms, 110-130 ms to a
/// snap-confined process; a later answer still applies, as a change).
const SCHEME_WAIT: Duration = Duration::from_millis(200);

/// The system's colour scheme where winit does not report it (portal.rs): dark or not.
#[cfg(any(target_os = "linux", target_os = "dragonfly", target_os = "freebsd", target_os = "openbsd", target_os = "netbsd"))]
mod scheme {
    use crate::portal;
    use std::sync::Arc;
    use std::time::Instant;
    pub fn start() {
        portal::start();
    }
    pub fn set_wake(f: Arc<dyn Fn() + Send + Sync>) {
        portal::set_wake(f);
    }
    pub fn first(deadline: Instant) -> Option<bool> {
        portal::wait_first(deadline).map(|s| s.dark())
    }
    pub fn change() -> Option<bool> {
        portal::take_change().map(|s| s.dark())
    }
    /// The motion preference known after `first` (reduced or not).
    pub fn first_motion() -> Option<bool> {
        portal::first_motion()
    }
    pub fn motion_change() -> Option<bool> {
        portal::take_motion_change()
    }
}

#[cfg(not(any(target_os = "linux", target_os = "dragonfly", target_os = "freebsd", target_os = "openbsd", target_os = "netbsd")))]
mod scheme {
    use std::sync::Arc;
    use std::time::Instant;
    pub fn start() {}
    pub fn set_wake(_f: Arc<dyn Fn() + Send + Sync>) {}
    pub fn first(_deadline: Instant) -> Option<bool> {
        None
    }
    pub fn change() -> Option<bool> {
        None
    }
    pub fn first_motion() -> Option<bool> {
        None
    }
    pub fn motion_change() -> Option<bool> {
        None
    }
}

fn color_scheme(dark: bool) -> ColorScheme {
    if dark { ColorScheme::Dark } else { ColorScheme::Light }
}

fn theme(dark: bool) -> Theme {
    if dark { Theme::Dark } else { Theme::Light }
}

/// Window options from the command line.
#[derive(Default, Clone)]
pub struct Options {
    /// `--boink-size WxH`: the main window's size (logical px) unless `boink-window` sets one.
    pub size: Option<(f64, f64)>,
    /// `--boink-exit-after MS`: close MS after the first frame and report the frames (all,
    /// and those the host asked for with no event before them) and the CPU time of that
    /// idle period, and every window's title and size (the idle check; nothing is injected).
    pub exit_after: Option<u64>,
    /// `--boink-screenshot PATH`: after the first frame, paint the main window's document
    /// with `vello_cpu` at the window's size and scale into a PNG.
    pub screenshot: Option<String>,
    /// `--boink-screenshot-end PATH`: the same at the end of `--boink-exit-after`.
    pub screenshot_end: Option<String>,
}

/// One OS window and what belongs to it.
struct OsWin {
    window: Arc<dyn Window>,
    renderer: VelloWindowRenderer,
    pointer: PhysicalPosition<f64>,
    buttons: MouseEventButtons,
    /// The attributes applied to the OS window.
    applied: WinAttrs,
    a11y: Option<A11y>,
    /// Something Blitz does not track may have changed the AccessKit tree since the last
    /// frame (`a11y::needs_tree`).
    a11y_stale: bool,
    frames: u64,
    /// The host asked for this window's next frame (Q16: the idle check tells it from a
    /// frame the system asked for, such as winit's decorations on Wayland).
    asked: bool,
    /// Its document animated at its last frame.
    animating: bool,
    /// Another window or the screen covers it whole (winit's `Occluded`; not on every system).
    occluded: bool,
}

impl OsWin {
    /// The host asks for the next frame.
    fn ask(&mut self) {
        self.asked = true;
        self.window.request_redraw();
    }
}

struct App {
    opts: Options,
    t0: Instant,
    started: bool,
    /// Window index (`ui`'s) -> its OS window.
    wins: HashMap<usize, OsWin>,
    ids: HashMap<WindowId, usize>,
    pending: Vec<(usize, Vec<Pending>)>,
    mods: ModifiersState,
    frames: u64,
    first_frame: Option<Instant>,
    /// The last frame of any window (the idle check reports when frames stopped).
    last_frame: Option<Instant>,
    idle_from: Option<(Instant, f64, u64, u64)>,
    /// The frame at which the last window that animated stopped (its time, and the
    /// frame and host frame counts then); None while one animates or when none ever did.
    /// The idle check reports it and the frames after it (Q13: frames stop at the
    /// animations' end).
    anim_end: Option<(Instant, u64, u64)>,
    /// The frames the host asked for with no event since the frame before (Q16): the
    /// idle check counts these. A frame after input (the user's pointer over the window),
    /// after another window or system event, or that only the system asked for, is not one.
    host_frames: u64,
    /// A window event other than `RedrawRequested`, or a system setting change, came since
    /// the last frame.
    event_seen: bool,
    /// A document animated at some frame.
    animated: bool,
    /// The time of each frame (resolve, paint and present), ms; kept with `BOINK_LOG_TIMING`.
    frame_ms: Vec<f64>,
    log: Vec<String>,
    exit: Option<i32>,
    /// A window's renderer could not be made (GP1, gpu.rs): the app ends with status 1, and
    /// no turn runs any more.
    no_gpu: bool,
    /// Wakes the loop from the AccessKit thread.
    wake: Arc<dyn Fn() + Send + Sync>,
    /// One wgpu device and vello renderer for every window (M7; patches/anyrender 0001);
    /// None with `BOINK_SHARED_GPU=0` (one each, as before).
    gpu: Option<VelloSharedContext>,
    /// The system's colour scheme from the portal (dark or not); None where it is not
    /// known (no portal, macOS, Windows).
    system_dark: Option<bool>,
    /// A drag from the OS over a window: its window and the file input under it (`store.rs`:
    /// a drop on a file input picks the file).
    drag: Option<(DataTransferId, usize, Option<blitz_dom::NodeId>)>,
    /// The URI lists asked for at a drop on a file input, until they arrive.
    fetches: Vec<(AsyncRequestSerial, usize, blitz_dom::NodeId)>,
}

/// The frame times of a `BOINK_LOG_TIMING` run, without the first 5 frames (shaders and the
/// texture are made at them).
fn frame_times(ms: &[f64]) {
    let mut t = ms.get(5..).unwrap_or_default().to_vec();
    if t.is_empty() {
        return;
    }
    t.sort_by(|a, b| a.total_cmp(b));
    let mean = t.iter().sum::<f64>() / t.len() as f64;
    eprintln!("[host] frame time: {} frames, mean {mean:.2} ms, median {:.2} ms, p95 {:.2} ms", t.len(), t[t.len() / 2], t[t.len() * 95 / 100]);
}

/// Process CPU time (user + system), ms.
fn cpu_ms() -> f64 {
    let Ok(s) = std::fs::read_to_string("/proc/self/stat") else { return 0.0 };
    let Some(i) = s.rfind(')') else { return 0.0 };
    let f: Vec<&str> = s[i + 2..].split(' ').collect();
    let t: f64 = f.get(11).and_then(|x| x.parse().ok()).unwrap_or(0.0) + f.get(12).and_then(|x| x.parse().ok()).unwrap_or(0.0);
    t * 1000.0 / 100.0
}

fn kbt_mods(m: ModifiersState) -> Modifiers {
    let mut out = Modifiers::default();
    if m.control_key() {
        out.insert(Modifiers::CONTROL);
    }
    if m.alt_key() {
        out.insert(Modifiers::ALT);
    }
    if m.shift_key() {
        out.insert(Modifiers::SHIFT);
    }
    if m.meta_key() {
        out.insert(Modifiers::META);
    }
    out
}

fn kbt_key(k: &WinitKey) -> Key {
    match k {
        WinitKey::Named(n) => Key::Named(*n),
        WinitKey::Character(c) => Key::Character(c.to_string()),
        WinitKey::Unidentified(_) => Key::Named(NamedKey::Unidentified),
        WinitKey::Dead(_) => Key::Named(NamedKey::Dead),
    }
}

fn ime_to_blitz(e: Ime) -> BlitzImeEvent {
    match e {
        Ime::Enabled => BlitzImeEvent::Enabled,
        Ime::Disabled => BlitzImeEvent::Disabled,
        Ime::Preedit(t, c) => BlitzImeEvent::Preedit(t, c),
        Ime::Commit(t) => BlitzImeEvent::Commit(t),
        Ime::DeleteSurrounding { before_bytes, after_bytes } => BlitzImeEvent::DeleteSurrounding { before_bytes, after_bytes },
    }
}

fn logical(p: (f64, f64)) -> Size {
    LogicalSize::new(p.0, p.1).into()
}

/// The windowing system an OS window is on, from its raw handle (the `opened` line names it, so
/// a log shows that a window on Wayland did not fall back to X11, WL1).
fn window_system(window: &dyn Window) -> &'static str {
    use winit::raw_window_handle::{HasWindowHandle, RawWindowHandle as R};
    match window.window_handle().map(|h| h.as_raw()) {
        Ok(R::Wayland(_)) => "wayland",
        Ok(R::Xlib(_) | R::Xcb(_)) => "x11",
        Ok(R::AppKit(_)) => "appkit",
        Ok(R::Win32(_)) => "win32",
        _ => "other",
    }
}

impl App {
    fn coords(&self, k: usize, p: PhysicalPosition<f64>) -> PointerCoords {
        let s = self.wins.get(&k).map_or(1.0, |w| w.window.scale_factor());
        let (x, y) = ((p.x / s) as f32, (p.y / s) as f32);
        let (sx, sy) = ui::win(k).map(|v| v.doc.viewport_scroll()).map_or((0.0, 0.0), |p| (p.x, p.y));
        PointerCoords { screen_x: x, screen_y: y, client_x: x, client_y: y, page_x: x + sx as f32, page_y: y + sy as f32 }
    }

    fn pointer_event(&self, k: usize, p: PhysicalPosition<f64>, button: MouseEventButton) -> BlitzPointerEvent {
        BlitzPointerEvent {
            id: BlitzPointerId::Mouse,
            is_primary: true,
            coords: self.coords(k, p),
            button,
            buttons: self.wins.get(&k).map_or(MouseEventButtons::empty(), |w| w.buttons),
            mods: kbt_mods(self.mods),
            details: PointerDetails::default(),
            element: Default::default(),
            active_pointers: Default::default(),
        }
    }

    /// EV3: the event of a finger (its force as the pressure) or a pen (winit's tablet tool
    /// data: force, tangential force, tilt, twist), else the mouse's.
    fn source_event(&self, k: usize, p: PhysicalPosition<f64>, button: MouseEventButton, primary: bool, finger: Option<(u64, Option<f64>)>, pen: Option<&TabletToolData>, down: bool) -> BlitzPointerEvent {
        let mut e = self.pointer_event(k, p, button);
        e.is_primary = primary;
        if let Some((id, force)) = finger {
            e.id = BlitzPointerId::Finger(id);
            e.buttons = if down { MouseEventButtons::Primary } else { MouseEventButtons::empty() };
            e.details.pressure = force.unwrap_or(if down { 0.5 } else { 0.0 });
        } else if let Some(d) = pen {
            e.id = BlitzPointerId::Pen;
            let angle = d.clone().angle();
            e.details.pressure = d.force.map_or(if down { 0.5 } else { 0.0 }, |f| f.normalized(angle));
            e.details.tangential_pressure = d.tangential_force.unwrap_or(0.0);
            if let Some(t) = d.clone().tilt() {
                e.details.tilt_x = t.x;
                e.details.tilt_y = t.y;
            }
            e.details.twist = d.twist.unwrap_or(0);
        }
        e
    }

    /// The moves and wheel turns held since the last event (EV3, `pointer::hold_move`): one
    /// `pointermove` per pointer with its moves as samples, one summed wheel.
    fn flush_held(&mut self) {
        if crate::pointer::holding() {
            for (k, p) in ui::deliver_held() {
                self.push(k, p);
            }
        }
    }

    /// The pointer lock's grabs (EV3, `|lock`): the cursor locked (confined where the OS has no
    /// lock) and hidden, or released and shown; a lock no grab can give ends at once.
    fn apply_grabs(&mut self) {
        for (k, on) in crate::pointer::take_grabs() {
            let Some(w) = self.wins.get(&k) else { continue };
            if on {
                let ok = w.window.set_cursor_grab(CursorGrabMode::Locked).or_else(|_| w.window.set_cursor_grab(CursorGrabMode::Confined)).is_ok();
                w.window.set_cursor_visible(!ok);
                if !ok {
                    eprintln!("[host] pointer lock: the window system gives no cursor grab");
                    let p = ui::pointer_blur_lock(k);
                    self.push(k, p);
                }
            } else {
                let _ = w.window.set_cursor_grab(CursorGrabMode::None);
                w.window.set_cursor_visible(true);
            }
        }
    }

    fn ui(&mut self, k: usize, ev: UiEvent) {
        if a11y::event_may_change_tree(&ev) {
            if let Some(w) = self.wins.get_mut(&k) {
                w.a11y_stale = true;
            }
        }
        let p = ui::deliver(k, ev);
        self.push(k, p);
    }

    fn push(&mut self, k: usize, p: Vec<Pending>) {
        if !p.is_empty() {
            self.pending.push((k, p));
        }
    }

    /// The file input under the physical point `p` of window `k`.
    fn file_input_at(&self, k: usize, p: PhysicalPosition<f64>) -> Option<blitz_dom::NodeId> {
        let c = self.coords(k, p);
        ui::file_input_at(k, c.client_x, c.client_y)
    }

    /// Accept a drag from the OS over a file input (a copy), refuse it elsewhere.
    fn accept_drag(&mut self, el: &dyn ActiveEventLoop, id: DataTransferId, k: usize, at: Option<blitz_dom::NodeId>) {
        let actions: &[DndAction] = if at.is_some() { &[DndAction::Copy] } else { &[] };
        let _ = el.set_valid_dnd_actions(id, actions);
        self.drag = Some((id, k, at));
    }

    /// Open the OS window of window `k` (its document exists).
    fn open_os(&mut self, el: &dyn ActiveEventLoop, k: usize) {
        if self.wins.contains_key(&k) {
            return;
        }
        let Some(v) = ui::win(k) else { return };
        let mut attrs = v.attrs.clone();
        // The element's attributes as the batches so far left them: a dynamic `size`
        // (`attr_of`) is written after the clone that opened the window (WS1).
        let mut size = attrs.size.or(if k == 0 { self.opts.size } else { None }).unwrap_or(if k == 0 { (800.0, 600.0) } else { DEFAULT_CHILD_SIZE });
        // Dev mode (dev.rs): the place this window had in the last build. The applied
        // attributes stay the element's, so only a change of them moves the window again.
        let restore = crate::dev::restored_window(&crate::dev::key_of(ui::all(), k));
        let mut maximized = false;
        if let Some(g) = &restore {
            size = g.size;
            maximized = g.maximized;
        }
        let v = ui::win(k).expect("the window's document");
        // Hidden until the AccessKit adapter exists (macOS and Windows need that order).
        let mut wa = WindowAttributes::default().with_title(v.shell.title()).with_surface_size(logical(size)).with_resizable(attrs.resizable).with_visible(false);
        if let Some(dark) = self.system_dark {
            wa = wa.with_theme(Some(theme(dark)));
        }
        if let Some(m) = attrs.min {
            wa = wa.with_min_surface_size(logical(m));
        }
        if let Some(m) = attrs.max {
            wa = wa.with_max_surface_size(logical(m));
        }
        let applied = attrs.clone();
        if let Some(p) = restore.as_ref().and_then(|g| g.pos) {
            attrs.pos = Some(p);
        }
        if let Some((x, y)) = attrs.pos {
            wa = wa.with_position(LogicalPosition::new(x, y));
        }
        if maximized {
            wa = wa.with_maximized(true);
        }
        let tw = Instant::now();
        let window: Arc<dyn Window> = match el.create_window(wa) {
            Ok(w) => Arc::from(w),
            Err(e) => {
                eprintln!("[host] cannot create window {k}: {e}");
                if k == 0 {
                    self.exit = Some(1);
                    el.exit();
                }
                return;
            }
        };
        let tw1 = tw.elapsed();
        let a11y = if a11y::enabled() { A11y::new(k, window.as_ref(), self.wake.clone()) } else { None };
        let tw2 = tw.elapsed();
        window.set_visible(true);
        let tw3 = tw.elapsed();
        if std::env::var_os("BOINK_LOG_TIMING").is_some() {
            eprintln!("[host] window {k}: created in {:.0} ms, a11y {:.0} ms, shown {:.0} ms", tw1.as_secs_f64() * 1e3, (tw2 - tw1).as_secs_f64() * 1e3, (tw3 - tw2).as_secs_f64() * 1e3);
        }
        let Some(v) = ui::win(k) else { return };
        v.shell.attach(window.clone());
        if v.shell.state().ime_enabled {
            use blitz_traits::shell::ShellProvider;
            v.shell.set_ime_enabled(true);
        }
        let surface = window.surface_size();
        v.set_viewport(surface.width.max(1), surface.height.max(1), window.scale_factor() as f32);
        v.focused = window.has_focus();
        if let Some(dark) = self.system_dark.or_else(|| window.theme().map(|t| t == Theme::Dark)) {
            v.doc.viewport_mut().color_scheme = color_scheme(dark);
        }
        let tr = Instant::now();
        // The GPU kinds run on the window's device too: it asks for their features.
        let options = VelloRendererOptions::default().features(crate::gpu_compute::features());
        let mut renderer = match &self.gpu {
            Some(g) => VelloWindowRenderer::with_shared_context(options, g),
            None => VelloWindowRenderer::with_options(options),
        };
        renderer.resume(Arc::new(window.clone()), surface.width, surface.height, || {});
        if !renderer.complete_resume() && let Some(e) = renderer.take_resume_error() {
            eprintln!("[host] {}", crate::gpu::line(k, &e));
            v.shell.detach();
            self.no_gpu = true;
            self.exit = Some(1);
            el.exit();
            return;
        }
        if std::env::var_os("BOINK_LOG_TIMING").is_some() {
            eprintln!("[host] window {k}: renderer ready in {:.0} ms (at {:.0} ms)", tr.elapsed().as_secs_f64() * 1e3, self.t0.elapsed().as_secs_f64() * 1e3);
        }
        self.ids.insert(window.id(), k);
        window.request_redraw();
        eprintln!("[host] window {k}: opened {:?} {}x{} (logical {}x{}) on {}", v.shell.state().title.unwrap_or_default(), surface.width, surface.height, size.0, size.1, window_system(window.as_ref()));
        self.wins.insert(k, OsWin { window, renderer, pointer: PhysicalPosition::new(0.0, 0.0), buttons: MouseEventButtons::empty(), applied, a11y, a11y_stale: true, frames: 0, asked: true, animating: false, occluded: false });
    }

    /// Every open OS window's place (dev mode's state file): the content size and the
    /// outer position in logical px (no position where the OS does not tell: Wayland).
    fn dev_geos(&self) -> Vec<crate::dev::Geo> {
        let mut ks: Vec<usize> = self.wins.keys().copied().collect();
        ks.sort();
        ks.into_iter()
            .map(|k| {
                let w = &self.wins[&k];
                let s = w.window.scale_factor();
                let size = w.window.surface_size().to_logical::<f64>(s);
                let pos = w.window.outer_position().ok().map(|p| p.to_logical::<f64>(s)).map(|p| (p.x.round(), p.y.round()));
                crate::dev::Geo { key: crate::dev::key_of(ui::all(), k), pos, size: (size.width.round(), size.height.round()), maximized: w.window.is_maximized() }
            })
            .collect()
    }

    /// Close the OS window of window `k` (its element was unmounted).
    fn close_os(&mut self, k: usize) {
        if let Some(mut w) = self.wins.remove(&k) {
            self.ids.remove(&w.window.id());
            // The adapter and the renderer go before the window they belong to.
            w.a11y = None;
            w.renderer.suspend();
            eprintln!("[host] window {k}: closed");
        }
    }

    /// Bring the OS windows in line with the documents (5.3).
    fn sync_windows(&mut self, el: &dyn ActiveEventLoop) {
        let Some(all) = view::v().blitz.as_mut() else { return };
        let opened = all.take_opened();
        let closed = all.take_closed();
        let changed = all.take_changed();
        for k in closed {
            self.close_os(k);
        }
        for k in opened {
            self.open_os(el, k);
            if self.no_gpu {
                return;
            }
        }
        for k in changed {
            let (Some(v), Some(w)) = (ui::win(k), self.wins.get_mut(&k)) else { continue };
            let a = v.attrs.clone();
            if a.size != w.applied.size {
                if let Some(s) = a.size {
                    let _ = w.window.request_surface_size(logical(s));
                }
            }
            if a.min != w.applied.min {
                w.window.set_min_surface_size(a.min.map(logical));
            }
            if a.max != w.applied.max {
                w.window.set_max_surface_size(a.max.map(logical));
            }
            if a.resizable != w.applied.resizable {
                w.window.set_resizable(a.resizable);
            }
            if a.pos != w.applied.pos {
                if let Some((x, y)) = a.pos {
                    w.window.set_outer_position(LogicalPosition::new(x, y).into());
                }
            }
            // The title names the AccessKit window node, which a frame sends; a secondary
            // window's `title` is an attribute in another document, so its own document
            // asks for no frame.
            if a.title != w.applied.title && w.a11y.as_ref().is_some_and(|a11y| a11y.active) {
                w.ask();
            }
            w.applied = a;
        }
        for k in ui::raise_requests() {
            if let Some(w) = self.wins.get(&k) {
                w.window.focus_window();
            }
        }
    }

    /// The system's colour scheme changed (the portal's `SettingChanged`): every window
    /// document and OS window follows.
    fn system_scheme(&mut self, dark: bool) {
        self.system_dark = Some(dark);
        let open = view::v().blitz.as_ref().map(|b| b.open()).unwrap_or_default();
        for k in open {
            if let Some(v) = ui::win(k) {
                if v.doc.viewport().color_scheme != color_scheme(dark) {
                    v.doc.viewport_mut().color_scheme = color_scheme(dark);
                    v.mark_dirty();
                }
            }
        }
        for w in self.wins.values() {
            w.window.set_theme(Some(theme(dark)));
        }
    }

    /// `<boink:status of="visible">` of window `k`: it is not covered and not minimized.
    fn note_visible(&mut self, k: usize) {
        let Some(w) = self.wins.get(&k) else { return };
        let visible = !w.occluded && w.window.is_minimized() != Some(true);
        if let Some(v) = ui::win(k) {
            v.visible = visible;
        }
    }

    fn set_viewport(&mut self, el: &dyn ActiveEventLoop, k: usize) {
        let Some(w) = self.wins.get_mut(&k) else { return };
        let size = w.window.surface_size();
        if size.width == 0 || size.height == 0 {
            return;
        }
        if let Some(v) = ui::win(k) {
            v.set_viewport(size.width, size.height, w.window.scale_factor() as f32);
        }
        w.renderer.set_size(size.width, size.height);
        // A swapchain that fails at the resize ends the app as one at the start (GR1).
        if let Some(e) = w.renderer.take_resume_error() {
            eprintln!("[host] {}", crate::gpu::line(k, &e));
            self.no_gpu = true;
            self.exit = Some(1);
            el.exit();
            return;
        }
        w.ask();
    }

    fn redraw(&mut self, k: usize) {
        let Some(w) = self.wins.get_mut(&k) else { return };
        if w.renderer.is_pending() && !w.renderer.complete_resume() {
            w.ask();
            return;
        }
        crate::gpu_compute::note_window(k, w.renderer.current_device_handle());
        // The frame loop of `main.game`: one vsync turn before the main window paints.
        if k == 0 {
            crate::game::vsync();
        }
        let Some(b) = ui::win(k) else { return };
        // This frame shows the ops and Blitz's changes up to now: the turn must not ask
        // for one more frame for them (Q16: the second frame at the start was such a one).
        let ops = b.take_dirty();
        let asked = std::mem::replace(&mut w.asked, false) | b.shell.take_redraw();
        w.a11y_stale |= ops;
        if !std::mem::replace(&mut self.event_seen, false) && asked {
            self.host_frames += 1;
        }
        let t_frame = Instant::now();
        b.resolve();
        // The textures of the `data-gpu` canvases that left the document (gpu_surface.rs).
        for id in b.doc.take_pending_resource_deallocations() {
            w.renderer.unregister_resource(id);
        }
        let (width, height) = b.doc.viewport().window_size;
        let scale = b.doc.viewport().scale_f64();
        {
            let base: &mut blitz_dom::BaseDocument = &mut b.doc;
            w.renderer.render(|scene| blitz_paint::paint_scene(scene, base, scale, width, height, 0, 0));
        }
        if std::env::var_os("BOINK_LOG_TIMING").is_some() {
            self.frame_ms.push(t_frame.elapsed().as_secs_f64() * 1e3);
        }
        // The tree when it may have changed (Q5): Blitz's changes or the host's reasons.
        if let Some(a) = w.a11y.as_mut() {
            a.frame(b, w.a11y_stale);
        }
        b.doc.clear_changes();
        // Level 2: the first frame after a swap gives its save-to-paint time.
        crate::dev::painted();
        w.a11y_stale = false;
        w.frames += 1;
        self.frames += 1;
        self.last_frame = Some(Instant::now());
        if w.frames == 1 && std::env::var_os("BOINK_LOG_TIMING").is_some() {
            eprintln!("[host] window {k}: first frame at {:.0} ms", self.t0.elapsed().as_secs_f64() * 1e3);
        }
        // A transition or animation runs, or a `frame` subscription of this window is
        // mounted (A9): the next frame. With the clock moving (Q8) they end, and the loop
        // goes back to waiting.
        ui::frame_drawn();
        let animating = b.is_animating() || ui::frame_windows().contains(&k);
        if animating {
            w.ask();
        }
        if animating != w.animating {
            w.animating = animating;
            if animating {
                self.animated = true;
                self.anim_end = None;
            } else if !self.wins.values().any(|o| o.animating) {
                self.anim_end = Some((Instant::now(), self.frames, self.host_frames));
            }
        }
        if k == 0 && self.first_frame.is_none() {
            let now = Instant::now();
            self.first_frame = Some(now);
            eprintln!("[host] window: first frame at {:.0} ms ({width}x{height} @{scale})", (now - self.t0).as_secs_f64() * 1e3);
            if let Some(path) = self.opts.screenshot.clone() {
                let (buf, pw, ph) = ui::paint_cpu(b);
                match ui::write_png(&path, &buf, pw, ph) {
                    Ok(()) => eprintln!("[host] screenshot {path} ({pw}x{ph})"),
                    Err(e) => eprintln!("[host] screenshot failed: {e}"),
                }
            }
        }
    }

    /// The window manager's close of window `k` (or the app-level quit, for the main one).
    fn close_requested(&mut self, el: &dyn ActiveEventLoop, k: usize) {
        match ui::close_request(k) {
            ui::Close::Handler(p) => self.push(k, p),
            // R17: closing the main window without on_close exits.
            ui::Close::Exit => {
                self.exit.get_or_insert(0);
                el.exit();
            }
            ui::Close::Stays => {}
            // RT11: the platform's dialog for each guarded window; Discard for all ends the app.
            ui::Close::Ask(ws) => {
                if ws.iter().all(|&w| ui::ask_discard(w, false)) {
                    self.exit.get_or_insert(0);
                    el.exit();
                }
            }
        }
    }

    /// AccessKit's requests since the last turn.
    fn a11y_events(&mut self) {
        for (k, e) in a11y::take_events() {
            match e {
                accesskit_xplat::WindowEvent::InitialTreeRequested => {
                    if let Some(w) = self.wins.get_mut(&k) {
                        if let Some(a) = w.a11y.as_mut() {
                            a.active = true;
                            if let Some(v) = ui::win(k) {
                                v.resolve();
                                a.update(v);
                            }
                        }
                    }
                }
                accesskit_xplat::WindowEvent::AccessibilityDeactivated => {
                    if let Some(a) = self.wins.get_mut(&k).and_then(|w| w.a11y.as_mut()) {
                        a.active = false;
                        // Blitz stops recording the tree's changes (Q5a)
                        if let Some(v) = ui::win(k) {
                            v.doc.stop_accessibility_changes();
                        }
                    }
                }
                accesskit_xplat::WindowEvent::ActionRequested(req) => {
                    if std::env::var_os("BOINK_LOG_EVENTS").is_some() {
                        eprintln!("[host] a11y window {k}: {:?} on {:?}", req.action, req.target_node);
                    }
                    a11y::run_action(k, &req, &mut self.log);
                    self.event_seen = true;
                    if let Some(w) = self.wins.get_mut(&k) {
                        w.a11y_stale = true;
                        w.ask();
                    }
                }
            }
        }
    }

    /// Print the event log lines (`BOINK_LOG_EVENTS`), else drop them.
    fn print_log(&mut self) {
        static LOG: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
        if *LOG.get_or_init(|| std::env::var_os("BOINK_LOG_EVENTS").is_some()) {
            for l in self.log.drain(..) {
                eprintln!("[host] event{l}");
            }
        } else {
            self.log.clear();
        }
    }

    /// The loop turn (5.2), after the events of this wakeup.
    fn turn(&mut self, el: &dyn ActiveEventLoop) {
        if self.no_gpu {
            return;
        }
        // Dev mode (dev.rs): SIGTERM from `boink dev` writes the windows' places and ends
        // the app through the normal shutdown, exit 0.
        if crate::dev::take_term() {
            crate::dev::save_term(&self.dev_geos());
            self.exit = Some(0);
            el.exit();
            return;
        }
        crate::dev::apply_error();
        crate::dev::apply_notice();
        // Level 2 (an app built by `boink dev`): new markup from boink, the window and the model kept.
        crate::dev::apply_specs();
        // New files of `assets/` for the tasks that watch them.
        crate::dev::apply_assets();
        crate::dev::apply_ask();
        // The app-level quit (Cmd+Q on macOS, quit.rs): the main window's close.
        if crate::quit::take() {
            self.close_requested(el, 0);
        }
        // RT13: the URLs that second launches forwarded: the app hears a `push` of the route, and the
        // window comes forward (the system may keep it behind: Wayland has no raise of its own).
        for raw in crate::deeplink::take() {
            if crate::deeplink::receive(&raw, ui::scroll_y()).is_some() {
                self.push(0, vec![Pending::Nav]);
            }
            if let Some(w) = self.wins.get(&0) {
                w.window.set_minimized(false);
                w.window.focus_window();
            }
        }
        // EV3: the held moves and wheel turns of this pass, the long presses that are due.
        self.flush_held();
        for (k, p) in ui::long_presses(Instant::now()) {
            self.push(k, p);
        }
        for (k, p) in std::mem::take(&mut self.pending) {
            ui::run(k, p, &mut self.log);
        }
        self.apply_grabs();
        // The compositions that ended in this pass (a cleared preedit and a commit, I5).
        ui::end_pass();
        // Transition and animation events the last frames' resolves queued (Q8).
        ui::run_queued_events(&mut self.log);
        // The leaving blocks whose outro ended at the last frames (A4). The idle check
        // (`--boink-exit-after`) reports when (scripts/blitz.sh guard_window_check).
        let left = ui::run_leaves(&mut self.log);
        if left > 0 && self.opts.exit_after.is_some() {
            let at = self.first_frame.map_or(0.0, |f| f.elapsed().as_secs_f64() * 1e3);
            eprintln!("[host] window: {left} outro(s) ended {at:.0} ms after the first frame");
        }
        let due = ui::due_timers(Instant::now());
        ui::run(0, due, &mut self.log);
        // The `frame` subscriptions (A9, docs/ANIMATION_DESIGN.md 8.7.5): once per drawn
        // frame, with the host clock, before the next frame's resolve.
        ui::run_frames(&ui::frame_time(), &mut self.log);
        self.a11y_events();
        tasks::after_dispatch();
        crate::game::set_queued(self.wins.get(&0).is_some_and(|w| w.asked));
        tasks::real_turn(0);
        // ST9: the keys another process wrote to the storage file reach every window.
        for key in crate::store::take_external() {
            let mut ks: Vec<usize> = self.wins.keys().copied().collect();
            ks.sort();
            for k in ks {
                let p = ui::storage_event(k, &format!("0	{key}"));
                ui::run(k, p, &mut self.log);
            }
        }
        ui::run_after(&mut self.log);
        // The file inputs whose file chooser ended in this turn get their `change`.
        let _ = ui::run_picks(&mut self.log);
        view::flush();
        // The lazy eaches: spacers, the places in view, the range events (WN4).
        crate::lazy::pump(&mut self.log);
        if let Some(m) = tasks::take_failure() {
            eprintln!("[host] {m}");
        }
        for line in engine::check_report().into_iter().chain(ui::all().take_reports()) {
            eprintln!("[host] check: {line}");
        }
        self.print_log();
        self.sync_windows(el);
        if self.no_gpu {
            return;
        }
        if let Some(dark) = scheme::change() {
            self.event_seen = true;
            self.system_scheme(dark);
        }
        if let Some(reduce) = scheme::motion_change() {
            self.event_seen = true;
            crate::anim::set_reduced_motion(reduce);
            if let Some(b) = view::v().blitz.as_mut() {
                b.set_reduced_motion(reduce);
            }
        }
        // `media` subscriptions (docs/COLOR_SCHEME_DESIGN.md 6.3): mount values, and changes
        // of the documents' scheme (portal, ThemeChanged, a window opened) or motion flag.
        if self.started {
            ui::run_media(&mut self.log);
            self.print_log();
        }
        let framed = ui::frame_windows();
        // The next vsync turn of the frame loop, after this turn's arrival turn (T4).
        let game = crate::game::wants_frame();
        for (&k, w) in self.wins.iter_mut() {
            // A `frame` subscription mounted: its window draws the next frame (A9).
            if framed.contains(&k) || (game && k == 0) {
                w.ask();
            }
            if let Some(v) = ui::win(k) {
                let ops = v.take_dirty();
                // Ops can change listeners (the Click action) without changing the DOM.
                w.a11y_stale |= ops;
                if ops | v.shell.take_redraw() {
                    w.ask();
                }
            }
        }
        if let Some(code) = tasks::exit_code() {
            self.exit = Some(code as i32);
            el.exit();
            return;
        }
        // Unmounting the main window's `boink-window` ends the app.
        if view::v().blitz.as_ref().is_some_and(|b| b.main_gone && b.wins[0].as_ref().is_some_and(|m| m.el.is_none())) {
            eprintln!("[host] the main window was unmounted: exit");
            self.exit.get_or_insert(0);
            el.exit();
            return;
        }
        // The idle check: exit some time after the first frame, with the CPU it took.
        if let (Some(ms), Some(first)) = (self.opts.exit_after, self.first_frame) {
            match self.idle_from {
                None => self.idle_from = Some((first, cpu_ms(), self.frames, self.host_frames)),
                Some((since, cpu0, f0, h0)) if since.elapsed() >= Duration::from_millis(ms) => {
                    let anim = match (self.animated, self.anim_end) {
                        (false, _) => String::new(),
                        (true, None) => ", animating still".to_string(),
                        (true, Some((t, f, h))) => format!(
                            ", the animations ended {:.0} ms after the first, {} frames after their end ({} by the host)",
                            t.saturating_duration_since(since).as_secs_f64() * 1e3,
                            self.frames - f,
                            self.host_frames - h
                        ),
                    };
                    eprintln!(
                        "[host] window: idle {ms} ms after the first frame: {:.0} ms CPU, {} frames (of {} total), {} by the host, the last {:.0} ms after the first{anim}",
                        cpu_ms() - cpu0,
                        self.frames - f0,
                        self.frames,
                        self.host_frames - h0,
                        self.last_frame.map_or(0.0, |l| l.saturating_duration_since(since).as_secs_f64() * 1e3)
                    );
                    let mut ks: Vec<usize> = self.wins.keys().copied().collect();
                    ks.sort();
                    for k in ks {
                        let w = &self.wins[&k];
                        let s = w.window.surface_size().to_logical::<f64>(w.window.scale_factor());
                        let title = ui::win(k).and_then(|v| v.shell.state().title).unwrap_or_default();
                        eprintln!("[host] window {k}: {title:?} {}x{} logical, {} frames", s.width.round(), s.height.round(), w.frames);
                    }
                    frame_times(&self.frame_ms);
                    // The GPU devices and vello renderers the window renderers made
                    // (anyrender patch 0002): one of each for all windows when shared
                    // (patch 0001), one per window with BOINK_SHARED_GPU=0.
                    if let (Some(path), Some(v)) = (self.opts.screenshot_end.clone(), ui::win(0)) {
                        v.resolve();
                        let (buf, pw, ph) = ui::paint_cpu(v);
                        match ui::write_png(&path, &buf, pw, ph) {
                            Ok(()) => eprintln!("[host] screenshot {path} ({pw}x{ph})"),
                            Err(e) => eprintln!("[host] screenshot failed: {e}"),
                        }
                    }
                    let (devices, renderers) = anyrender_vello::window_gpu_counts();
                    eprintln!("[host] gpu: {devices} devices, {renderers} vello renderers for {} windows ({})", self.wins.len(), if self.gpu.is_some() { "shared" } else { "BOINK_SHARED_GPU=0" });
                    self.exit = Some(0);
                    el.exit();
                    return;
                }
                Some(_) => {}
            }
        }
        // Wait for what comes next: a timer, or the guard of a leave whose outro does not end
        // (a paused animation draws no frames).
        let mut deadline = ui::next_timer();
        if let Some(g) = crate::pointer::next_long() {
            deadline = Some(deadline.map_or(g, |d| d.min(g)));
        }
        if let Some(g) = ui::next_leave_guard() {
            deadline = Some(deadline.map_or(g, |d| d.min(g)));
        }
        if let Some((since, _, _, _)) = self.idle_from {
            let end = since + Duration::from_millis(self.opts.exit_after.unwrap_or(0));
            deadline = Some(deadline.map_or(end, |d| d.min(end)));
        }
        match tasks::wait_bound() {
            Some(0) => el.set_control_flow(ControlFlow::Poll),
            Some(ns) => {
                let t = Instant::now() + Duration::from_nanos(ns);
                el.set_control_flow(ControlFlow::WaitUntil(deadline.map_or(t, |d| d.min(t))));
            }
            None => el.set_control_flow(deadline.map_or(ControlFlow::Wait, ControlFlow::WaitUntil)),
        }
    }
}

impl ApplicationHandler for App {
    fn can_create_surfaces(&mut self, el: &dyn ActiveEventLoop) {
        if self.started {
            return;
        }
        self.started = true;
        // The system's colour scheme, before the first window is made.
        let tw = Instant::now();
        self.system_dark = scheme::first(self.t0 + SCHEME_WAIT);
        // The motion preference, read with it (Q8): every document follows.
        if let Some(reduce) = scheme::first_motion() {
            crate::anim::set_reduced_motion(reduce);
            if let Some(b) = view::v().blitz.as_mut() {
                b.set_reduced_motion(reduce);
            }
        }
        if std::env::var_os("BOINK_LOG_TIMING").is_some() {
            eprintln!("[host] colour scheme: waited {:.0} ms for the portal (at {:.0} ms): {:?}", tw.elapsed().as_secs_f64() * 1e3, self.t0.elapsed().as_secs_f64() * 1e3, self.system_dark);
        }
        // The windows the first view mounted (the main one first).
        let open = ui::all().open();
        let _ = ui::all().take_opened();
        for k in open {
            self.open_os(el, k);
            if self.no_gpu {
                return;
            }
        }
        // The `media` mount values, with the portal's first answer applied: before the
        // first frame, one turn each.
        ui::run_media(&mut self.log);
        self.print_log();
    }

    fn destroy_surfaces(&mut self, _el: &dyn ActiveEventLoop) {
        for (&k, w) in self.wins.iter_mut() {
            w.renderer.suspend();
            if let Some(v) = ui::win(k) {
                v.doc.destroy_surfaces();
            }
        }
    }

    fn proxy_wake_up(&mut self, _el: &dyn ActiveEventLoop) {}

    fn about_to_wait(&mut self, el: &dyn ActiveEventLoop) {
        self.turn(el);
    }

    fn window_event(&mut self, el: &dyn ActiveEventLoop, id: WindowId, event: WindowEvent) {
        let Some(&k) = self.ids.get(&id) else { return };
        if !matches!(event, WindowEvent::RedrawRequested) {
            self.event_seen = true;
        }
        if let Some(w) = self.wins.get_mut(&k) {
            if let Some(a) = w.a11y.as_mut() {
                a.window_event(w.window.as_ref(), &event);
            }
        }
        // EV3: the moves and wheel turns held so far go before any other event.
        if !matches!(event, WindowEvent::PointerMoved { .. } | WindowEvent::MouseWheel { .. } | WindowEvent::RedrawRequested) {
            self.flush_held();
        }
        match event {
            WindowEvent::CloseRequested => self.close_requested(el, k),
            WindowEvent::RedrawRequested => self.redraw(k),
            WindowEvent::SurfaceResized(_) => {
                // A select's list closes (DF1)
                let p = crate::select::dismiss(k);
                self.push(k, p);
                self.set_viewport(el, k);
                self.note_visible(k);
                let p = ui::window_event(k, "resize", "");
                self.push(k, p);
            }
            WindowEvent::ScaleFactorChanged { .. } => self.set_viewport(el, k),
            WindowEvent::ThemeChanged(theme) => {
                if let Some(v) = ui::win(k) {
                    v.doc.viewport_mut().color_scheme = if theme == Theme::Dark { ColorScheme::Dark } else { ColorScheme::Light };
                    v.mark_dirty();
                }
            }
            WindowEvent::Focused(on) => {
                if on && k == 0 {
                    crate::controls::focus();
                }
                if let Some(v) = ui::win(k) {
                    v.focused = on;
                }
                self.note_visible(k);
                if !on {
                    let p = crate::select::dismiss(k);
                    self.push(k, p);
                    // EV3: a lost capture ends with `pointercancel` (G7); the lock ends.
                    let p = ui::pointer_blur(k);
                    self.push(k, p);
                    self.apply_grabs();
                }
                let p = ui::window_event(k, if on { "focus" } else { "blur" }, "");
                self.push(k, p);
            }
            WindowEvent::Occluded(covered) => {
                if k == 0 && let Some(m) = crate::media::loaded() {
                    m.hide(covered);
                }
                if let Some(w) = self.wins.get_mut(&k) {
                    w.occluded = covered;
                    if !covered {
                        w.window.request_redraw();
                    }
                }
                self.note_visible(k);
            }
            WindowEvent::Ime(e) => {
                if crate::shell::LOG_IME.load(std::sync::atomic::Ordering::Relaxed) {
                    eprintln!("[ime] event {e:?}");
                }
                self.ui(k, UiEvent::Ime(ime_to_blitz(e)));
            }
            WindowEvent::ModifiersChanged(m) => self.mods = m.state(),
            WindowEvent::KeyboardInput { event, .. } => {
                let ke = BlitzKeyEvent {
                    key: kbt_key(&event.logical_key),
                    code: match event.physical_key {
                        PhysicalKey::Code(c) => c,
                        PhysicalKey::Unidentified(_) => Code::Unidentified,
                    },
                    modifiers: kbt_mods(self.mods),
                    location: event.location,
                    is_auto_repeating: event.repeat,
                    is_composing: false,
                    state: if event.state.is_pressed() { KeyState::Pressed } else { KeyState::Released },
                    text: event.text.clone(),
                };
                self.ui(k, if event.state.is_pressed() { UiEvent::KeyDown(ke) } else { UiEvent::KeyUp(ke) });
            }
            WindowEvent::PointerMoved { position, primary, source, .. } => {
                // Under the pointer lock the mouse's moves are the raw motion (`device_event`).
                if matches!(source, PointerSource::Mouse) && crate::pointer::locked().is_some_and(|(w, _)| w == k) {
                    return;
                }
                if matches!(source, PointerSource::Mouse) {
                    if let Some(w) = self.wins.get_mut(&k) {
                        w.pointer = position;
                    }
                }
                let e = match &source {
                    PointerSource::Touch { finger_id, force } => self.source_event(k, position, MouseEventButton::Main, primary, Some((finger_id.into_raw() as u64, force.map(|f| f.normalized(None)))), None, true),
                    PointerSource::TabletTool { data, .. } => self.source_event(k, position, MouseEventButton::Main, primary, None, Some(data), false),
                    _ => self.pointer_event(k, position, MouseEventButton::Main),
                };
                // EV3: held until the end of the pass (`flush_held`): one move with its samples.
                if a11y::event_may_change_tree(&UiEvent::PointerMove(e.clone())) {
                    if let Some(w) = self.wins.get_mut(&k) {
                        w.a11y_stale = true;
                    }
                }
                crate::pointer::hold_move(k, e);
            }
            WindowEvent::PointerLeft { position, .. } => {
                let p = position.unwrap_or_else(|| self.wins.get(&k).map_or(PhysicalPosition::new(0.0, 0.0), |w| w.pointer));
                let e = self.pointer_event(k, p, MouseEventButton::Main);
                self.ui(k, UiEvent::PointerLeave(e));
            }
            WindowEvent::PointerButton { button: ButtonSource::Touch { finger_id, force }, state, position, primary, .. } => {
                let down = state == ElementState::Pressed;
                let e = self.source_event(k, position, MouseEventButton::Main, primary, Some((finger_id.into_raw() as u64, force.map(|f| f.normalized(None)))), None, down);
                self.ui(k, if down { UiEvent::PointerDown(e) } else { UiEvent::PointerUp(e) });
            }
            WindowEvent::PointerButton { button: ButtonSource::TabletTool { data, .. }, state, position, primary, .. } => {
                let down = state == ElementState::Pressed;
                let mut e = self.source_event(k, position, MouseEventButton::Main, primary, None, Some(&data), down);
                e.buttons = if down { MouseEventButtons::Primary } else { MouseEventButtons::empty() };
                self.ui(k, if down { UiEvent::PointerDown(e) } else { UiEvent::PointerUp(e) });
            }
            WindowEvent::PointerButton { button, state, position, .. } => {
                let b = match &button {
                    ButtonSource::Mouse(MouseButton::Left) => MouseEventButton::Main,
                    ButtonSource::Mouse(MouseButton::Right) => MouseEventButton::Secondary,
                    // The browser's Back and Forward buttons (RT5: `nav::gesture`).
                    ButtonSource::Mouse(MouseButton::Back) => MouseEventButton::Fourth,
                    ButtonSource::Mouse(MouseButton::Forward) => MouseEventButton::Fifth,
                    ButtonSource::Mouse(_) => MouseEventButton::Auxiliary,
                    _ => MouseEventButton::Main,
                };
                if let Some(w) = self.wins.get_mut(&k) {
                    w.pointer = position;
                    match state {
                        ElementState::Pressed => w.buttons |= b.into(),
                        ElementState::Released => w.buttons.remove(b.into()),
                    }
                }
                let e = self.pointer_event(k, position, b);
                self.ui(k, if state == ElementState::Pressed { UiEvent::PointerDown(e) } else { UiEvent::PointerUp(e) });
            }
            // Files dragged from the OS (`store.rs`): only a file input takes them, a drop there
            // picks the first file (its `drop` handlers, then its `change`).
            WindowEvent::DragEntered { id, position } => {
                let at = position.and_then(|p| self.file_input_at(k, p));
                self.accept_drag(el, id, k, at);
            }
            WindowEvent::DragPosition { id, position, .. } => {
                let at = self.file_input_at(k, position);
                self.accept_drag(el, id, k, at);
            }
            WindowEvent::DragLeft { .. } => self.drag = None,
            WindowEvent::DragDropped { id, .. } => {
                if let Some((d, dk, Some(n))) = self.drag.take() {
                    if d == id && dk == k {
                        match el.fetch_data_transfer(id, &TypeHint::UriList) {
                            Ok(serial) => self.fetches.push((serial, k, n)),
                            Err(e) => eprintln!("[host] drop: the dropped files cannot be read ({e:?})"),
                        }
                    }
                }
            }
            WindowEvent::DataTransferReceived { serial, value, .. } => {
                if let Some(at) = self.fetches.iter().position(|f| f.0 == serial) {
                    let (_, dk, n) = self.fetches.remove(at);
                    match value.try_as_uris() {
                        Ok(uris) => {
                            let paths: Vec<String> = uris.iter().filter_map(|u| file_path_of(u)).collect();
                            ui::drop_files(dk, n, &paths, &mut self.log);
                        }
                        Err(e) => eprintln!("[host] drop: the dropped files cannot be read ({e})"),
                    }
                }
            }
            // EV3: a trackpad pinch is a wheel with `zoom` (`e.zoom`), its magnification as px.
            WindowEvent::PinchGesture { delta, .. } if delta.is_finite() => {
                let pointer = self.wins.get(&k).map_or(PhysicalPosition::new(0.0, 0.0), |w| w.pointer);
                let e = BlitzWheelEvent {
                    delta: BlitzWheelDelta::Pixels(0.0, delta * 100.0),
                    phase: BlitzWheelPhase::Moved,
                    source: BlitzWheelSource::Unknown,
                    coords: self.coords(k, pointer),
                    buttons: self.wins.get(&k).map_or(MouseEventButtons::empty(), |w| w.buttons),
                    mods: kbt_mods(self.mods),
                    element: Default::default(),
                };
                crate::pointer::set_zoom();
                self.ui(k, UiEvent::Wheel(e));
            }
            WindowEvent::MouseWheel { delta, phase, .. } => {
                let delta = match delta {
                    winit::event::MouseScrollDelta::LineDelta(x, y) => BlitzWheelDelta::Lines(x as f64, y as f64),
                    winit::event::MouseScrollDelta::PixelDelta(p) => BlitzWheelDelta::Pixels(p.x, p.y),
                    _ => return,
                };
                let pointer = self.wins.get(&k).map_or(PhysicalPosition::new(0.0, 0.0), |w| w.pointer);
                let e = BlitzWheelEvent {
                    delta,
                    phase: match phase {
                        winit::event::TouchPhase::Started => BlitzWheelPhase::Started,
                        winit::event::TouchPhase::Moved => BlitzWheelPhase::Moved,
                        winit::event::TouchPhase::Ended => BlitzWheelPhase::Ended,
                        winit::event::TouchPhase::Cancelled => BlitzWheelPhase::Cancelled,
                    },
                    source: BlitzWheelSource::Unknown,
                    coords: self.coords(k, pointer),
                    buttons: self.wins.get(&k).map_or(MouseEventButtons::empty(), |w| w.buttons),
                    mods: kbt_mods(self.mods),
                    element: Default::default(),
                };
                // EV3: summed with the other turns of the pass (`flush_held`).
                crate::pointer::hold_wheel(k, e);
            }
            _ => {}
        }
    }

    /// EV3: under the pointer lock the mouse's raw motion is `e.movement` of a `pointermove`
    /// at the node that has the lock.
    fn device_event(&mut self, _el: &dyn ActiveEventLoop, _id: Option<DeviceId>, event: DeviceEvent) {
        let DeviceEvent::PointerMotion { delta } = event else { return };
        let Some((k, _)) = crate::pointer::locked() else { return };
        let pointer = self.wins.get(&k).map_or(PhysicalPosition::new(0.0, 0.0), |w| w.pointer);
        let e = self.pointer_event(k, pointer, MouseEventButton::Main);
        let s = self.wins.get(&k).map_or(1.0, |w| w.window.scale_factor());
        crate::pointer::set_movement(delta.0 / s, delta.1 / s);
        self.ui(k, UiEvent::PointerMove(e));
    }
}

/// The local path of a `file://` URI of a `text/uri-list` (percent-decoded; a host part
/// other than `localhost` is no local file).
fn file_path_of(uri: &str) -> Option<String> {
    let rest = uri.trim().strip_prefix("file://")?;
    let path = if rest.starts_with('/') { rest } else { rest.strip_prefix("localhost")? };
    let b = path.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Ok(v) = u8::from_str_radix(std::str::from_utf8(&b[i + 1..i + 3]).ok()?, 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8(out).ok()
}

/// Run the app in its windows until the main one closes or the app calls `exit!`; the
/// exit status.
pub fn run(flags: &str, check: bool, opts: Options) -> i32 {
    let t0 = Instant::now();
    // The portal's colour scheme, read on its own thread while the app starts.
    scheme::start();
    if std::env::var_os("BOINK_LOG_IME").is_some_and(|v| v != "0") {
        crate::shell::LOG_IME.store(true, std::sync::atomic::Ordering::Relaxed);
    }
    engine::init(check);
    view::v().law_on = check;
    let (w, h) = opts.size.unwrap_or((800.0, 600.0));
    ui::start_blitz(w as u32, h as u32, 1.0, crate::fonts::Fonts::for_window());
    engine::start(flags);
    view::flush();
    let event_loop = match EventLoop::new() {
        Ok(el) => el,
        Err(e) => {
            eprintln!("[host] no event loop (is there a display?): {e}");
            return 1;
        }
    };
    let proxy = event_loop.create_proxy();
    let proxy2 = proxy.clone();
    let proxy3 = proxy.clone();
    let proxy4 = proxy.clone();
    let proxy5 = proxy.clone();
    let proxy6 = proxy.clone();
    scheme::set_wake(Arc::new(move || proxy5.wake_up()));
    crate::quit::install(Arc::new(move || proxy3.wake_up()));
    crate::dev::watch(Arc::new(move || proxy4.wake_up()));
    // RT13: a second launch with a scheme URL hands it to this instance (`deeplink.rs`).
    crate::deeplink::listen(Arc::new(move || proxy6.wake_up()));
    // The system clipboard and file dialogs; prints through the writer thread (R16).
    crate::hostio::desktop::use_system_clipboard();
    tasks::enable_real_as(Waker::Func(Arc::new(move || proxy.wake_up())), true, true);
    crate::gpu_compute::set_windowed();
    let code = Arc::new(std::sync::Mutex::new(0));
    let app = App {
        opts,
        t0,
        started: false,
        wins: HashMap::new(),
        ids: HashMap::new(),
        pending: Vec::new(),
        mods: ModifiersState::default(),
        frames: 0,
        first_frame: None,
        last_frame: None,
        idle_from: None,
        anim_end: None,
        host_frames: 0,
        event_seen: false,
        animated: false,
        frame_ms: Vec::new(),
        log: Vec::new(),
        exit: None,
        no_gpu: false,
        wake: Arc::new(move || proxy2.wake_up()),
        gpu: if std::env::var_os("BOINK_SHARED_GPU").is_some_and(|v| v == "0") { None } else { Some(VelloSharedContext::new()) },
        system_dark: None,
        drag: None,
        fetches: Vec::new(),
    };
    let holder = ExitHolder { app, code: code.clone(), gate: Gate::default() };
    if let Err(e) = event_loop.run_app(holder) {
        eprintln!("[host] event loop: {e}");
        return 1;
    }
    crate::dev::stop();
    crate::deeplink::stop();
    let mut status = *code.lock().unwrap_or_else(|e| e.into_inner());
    // The app's last state: tasks end, the engine frees everything (R17).
    if !tasks::shutdown() {
        eprintln!("[host] tasks left at exit");
    }
    engine::unmount();
    view::flush();
    if let Some(b) = view::v().blitz.as_mut() {
        for k in b.open() {
            if let Some(v) = b.win(k) {
                v.shell.detach();
            }
        }
    }
    view::v().blitz = None;
    engine::deinit();
    tasks::deinit();
    let live = roc::live();
    if live != 0 && tasks::abandoned() + engine::keep_abandoned() == 0 {
        eprintln!("[host] live Roc allocations at exit: {live}");
        if check && status == 0 {
            status = 1;
        }
    }
    status
}

/// Keeps the exit status when winit drops the app at the end of `run_app`, and holds the
/// no-reentrancy gate (`reentry.rs`, 5.2) every call into the app goes through.
struct ExitHolder {
    app: App,
    code: Arc<std::sync::Mutex<i32>>,
    gate: Gate<(WindowId, WindowEvent)>,
}

impl ExitHolder {
    /// After an entry's own work: what nested entries deferred meanwhile.
    fn drain(&mut self, el: &dyn ActiveEventLoop) {
        while let Some(d) = self.gate.next() {
            match d {
                Deferred::Event((id, e)) => self.app.window_event(el, id, e),
                Deferred::Turn => self.app.about_to_wait(el),
            }
        }
    }
}

impl Drop for ExitHolder {
    fn drop(&mut self) {
        // The adapters, renderers and windows go before the documents they painted.
        let ks: Vec<usize> = self.app.wins.keys().copied().collect();
        for k in ks {
            if let Some(mut w) = self.app.wins.remove(&k) {
                w.a11y = None;
                w.renderer.suspend();
            }
        }
        *self.code.lock().unwrap_or_else(|e| e.into_inner()) = self.app.exit.unwrap_or(0);
        if self.gate.nested > 0 {
            eprintln!("[host] {} re-entrant calls into the app were deferred to the end of the call they came in", self.gate.nested);
        }
    }
}

impl ApplicationHandler for ExitHolder {
    fn can_create_surfaces(&mut self, el: &dyn ActiveEventLoop) {
        self.app.can_create_surfaces(el)
    }
    fn destroy_surfaces(&mut self, el: &dyn ActiveEventLoop) {
        self.app.destroy_surfaces(el)
    }
    fn proxy_wake_up(&mut self, el: &dyn ActiveEventLoop) {
        self.app.proxy_wake_up(el)
    }
    fn about_to_wait(&mut self, el: &dyn ActiveEventLoop) {
        if self.gate.turn() {
            self.app.about_to_wait(el);
            self.drain(el);
        }
    }
    fn window_event(&mut self, el: &dyn ActiveEventLoop, id: WindowId, event: WindowEvent) {
        if let Some((id, event)) = self.gate.event((id, event)) {
            self.app.window_event(el, id, event);
            self.drain(el);
        }
    }
    // The raw motion under the pointer lock (EV3); outside a lock it is dropped at once. A
    // re-entrant one is dropped: the next motion carries on.
    fn device_event(&mut self, el: &dyn ActiveEventLoop, id: Option<DeviceId>, event: DeviceEvent) {
        if !self.gate.busy() && crate::pointer::locked().is_some() {
            self.app.device_event(el, id, event);
        }
    }
}
