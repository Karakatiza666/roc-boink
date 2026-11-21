//! The window (docs/gpu/blitz-design.md 5): winit 0.31 with our own `ApplicationHandler`
//! (no `blitz-shell`), Vello on wgpu, the main window's Blitz document from `ui`.
//!
//! One loop turn (5.2):
//!
//! - `window_event`: convert the winit event to a Blitz `UiEvent` (the converters are
//!   blitz-shell's, which are `pub(crate)` there), run the `EventDriver` with the router,
//!   which records; resize, scale, theme, close, focus.
//! - `proxy_wake_up`: nothing (an IO completion; the turn drains the queue).
//! - `about_to_wait`: the turn: dispatch the recorded events (Roc handlers on the main
//!   stack), the due `every` timers, the task writes, one scheduler turn
//!   (`tasks::real_turn`: completions, timers, fibers under the 8 ms budget), apply the ops;
//!   `request_redraw` only when ops were applied or Blitz asked for it; then
//!   `ControlFlow::Poll` while tasks are runnable, `WaitUntil` the next timer, else `Wait`.
//! - `RedrawRequested`: resolve and paint; no Roc.
//!
//! Idle is zero CPU: no turn and no frame without input, a timer or a completion.
//! Client-side decorations on Wayland come from winit (`wayland-csd-adwaita`).

use crate::completion::Waker;
use crate::engine;
use crate::roc;
use crate::router::Pending;
use crate::tasks;
use crate::ui;
use crate::view;
use anyrender::WindowRenderer;
use anyrender_vello::VelloWindowRenderer;
use blitz_traits::events::{
    BlitzImeEvent, BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, BlitzWheelPhase, BlitzWheelSource, KeyState,
    MouseEventButton, MouseEventButtons, PointerCoords, PointerDetails, UiEvent,
};
use blitz_traits::shell::ColorScheme;
use keyboard_types::{Code, Key, Modifiers, NamedKey};
use std::sync::Arc;
use std::time::{Duration, Instant};
use winit::application::ApplicationHandler;
use winit::dpi::{LogicalSize, PhysicalPosition};
use winit::event::{ButtonSource, ElementState, Ime, MouseButton, WindowEvent};
use winit::event_loop::{ActiveEventLoop, ControlFlow, EventLoop};
use winit::keyboard::{Key as WinitKey, ModifiersState, PhysicalKey};
use winit::window::{Theme, Window, WindowAttributes, WindowId};

/// Window options from the command line.
#[derive(Default, Clone)]
pub struct Options {
    /// `--shp-size WxH`: the window size (logical px) unless `shp-window` sets one.
    pub size: Option<(f64, f64)>,
    /// `--shp-exit-after MS`: close MS after the first frame and report the frames and the
    /// CPU time of that idle period (the idle check; nothing is injected).
    pub exit_after: Option<u64>,
    /// `--shp-screenshot PATH`: after the first frame, paint the window's document with
    /// `vello_cpu` at the window's size and scale into a PNG.
    pub screenshot: Option<String>,
}

struct App {
    opts: Options,
    t0: Instant,
    window: Option<Arc<dyn Window>>,
    renderer: VelloWindowRenderer,
    pending: Vec<Pending>,
    mods: ModifiersState,
    pointer: PhysicalPosition<f64>,
    buttons: MouseEventButtons,
    frames: u64,
    first_frame: Option<Instant>,
    idle_from: Option<(Instant, f64, u64)>,
    log: Vec<String>,
    exit: Option<i32>,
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

impl App {
    fn scale(&self) -> f64 {
        self.window.as_ref().map_or(1.0, |w| w.scale_factor())
    }

    fn coords(&self, p: PhysicalPosition<f64>) -> PointerCoords {
        let s = self.scale();
        let (x, y) = ((p.x / s) as f32, (p.y / s) as f32);
        let scroll = ui::blitz().doc.viewport_scroll();
        PointerCoords { screen_x: x, screen_y: y, client_x: x, client_y: y, page_x: x + scroll.x as f32, page_y: y + scroll.y as f32 }
    }

    fn pointer_event(&self, p: PhysicalPosition<f64>, button: MouseEventButton) -> BlitzPointerEvent {
        BlitzPointerEvent {
            id: BlitzPointerId::Mouse,
            is_primary: true,
            coords: self.coords(p),
            button,
            buttons: self.buttons,
            mods: kbt_mods(self.mods),
            details: PointerDetails::default(),
            element: Default::default(),
            active_pointers: Default::default(),
        }
    }

    fn ui(&mut self, ev: UiEvent) {
        let p = ui::deliver(ev);
        self.pending.extend(p);
    }

    fn set_viewport(&mut self) {
        let Some(w) = self.window.clone() else { return };
        let size = w.surface_size();
        if size.width == 0 || size.height == 0 {
            return;
        }
        ui::blitz().set_viewport(size.width, size.height, w.scale_factor() as f32);
        self.renderer.set_size(size.width, size.height);
        w.request_redraw();
    }

    fn redraw(&mut self) {
        let Some(w) = self.window.clone() else { return };
        if self.renderer.is_pending() && !self.renderer.complete_resume() {
            w.request_redraw();
            return;
        }
        let b = ui::blitz();
        b.resolve();
        let (width, height) = b.doc.viewport().window_size;
        let scale = b.doc.viewport().scale_f64();
        let base: &mut blitz_dom::BaseDocument = &mut b.doc;
        self.renderer.render(|scene| blitz_paint::paint_scene(scene, base, scale, width, height, 0, 0));
        b.doc.clear_changes();
        self.frames += 1;
        if self.first_frame.is_none() {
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
        if b.doc.is_animating() {
            w.request_redraw();
        }
    }

    /// The loop turn (5.2), after the events of this wakeup.
    fn turn(&mut self, el: &dyn ActiveEventLoop) {
        let pending = std::mem::take(&mut self.pending);
        ui::run(pending, &mut self.log);
        let due = ui::due_timers(Instant::now());
        ui::run(due, &mut self.log);
        tasks::after_dispatch();
        tasks::real_turn(0);
        view::flush();
        if let Some(m) = tasks::take_failure() {
            eprintln!("[host] {m}");
        }
        for line in engine::check_report() {
            eprintln!("[host] check: {line}");
        }
        static LOG: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
        if *LOG.get_or_init(|| std::env::var_os("SHP_LOG_EVENTS").is_some()) {
            for l in self.log.drain(..) {
                eprintln!("[host] event{l}");
            }
        } else {
            self.log.clear();
        }
        let b = ui::blitz();
        let changed = b.take_dirty() | b.shell.take_redraw();
        if changed {
            if let Some(w) = &self.window {
                w.request_redraw();
            }
        }
        if let Some(code) = tasks::exit_code() {
            self.exit = Some(code as i32);
            el.exit();
            return;
        }
        // The idle check: exit some time after the first frame, with the CPU it took.
        if let (Some(ms), Some(first)) = (self.opts.exit_after, self.first_frame) {
            match self.idle_from {
                None => self.idle_from = Some((first, cpu_ms(), self.frames)),
                Some((since, cpu0, f0)) if since.elapsed() >= Duration::from_millis(ms) => {
                    eprintln!(
                        "[host] window: idle {ms} ms after the first frame: {:.0} ms CPU, {} frames (of {} total)",
                        cpu_ms() - cpu0,
                        self.frames - f0,
                        self.frames
                    );
                    self.exit = Some(0);
                    el.exit();
                    return;
                }
                Some(_) => {}
            }
        }
        // Wait for what comes next.
        let mut deadline = ui::next_timer();
        if let Some((since, _, _)) = self.idle_from {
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
        if self.window.is_some() {
            return;
        }
        let b = ui::blitz();
        let (w, h) = b.window_size.or(self.opts.size).unwrap_or((800.0, 600.0));
        let title = b.shell.state().title.unwrap_or_else(|| "Shpadoinkle".into());
        let attrs = WindowAttributes::default().with_title(title).with_surface_size(LogicalSize::new(w, h));
        let window: Arc<dyn Window> = match el.create_window(attrs) {
            Ok(w) => Arc::from(w),
            Err(e) => {
                eprintln!("[host] cannot create a window: {e}");
                self.exit = Some(1);
                el.exit();
                return;
            }
        };
        b.shell.attach(window.clone());
        let st = b.shell.state();
        if st.ime_enabled {
            use blitz_traits::shell::ShellProvider;
            b.shell.set_ime_enabled(true);
        }
        let size = window.surface_size();
        b.set_viewport(size.width, size.height, window.scale_factor() as f32);
        if let Some(theme) = window.theme() {
            b.doc.viewport_mut().color_scheme = if theme == Theme::Dark { ColorScheme::Dark } else { ColorScheme::Light };
        }
        self.renderer.resume(Arc::new(window.clone()), size.width, size.height, || {});
        self.renderer.complete_resume();
        self.window = Some(window.clone());
        window.request_redraw();
    }

    fn destroy_surfaces(&mut self, _el: &dyn ActiveEventLoop) {
        self.renderer.suspend();
    }

    fn proxy_wake_up(&mut self, _el: &dyn ActiveEventLoop) {}

    fn about_to_wait(&mut self, el: &dyn ActiveEventLoop) {
        self.turn(el);
    }

    fn window_event(&mut self, el: &dyn ActiveEventLoop, _id: WindowId, event: WindowEvent) {
        match event {
            WindowEvent::CloseRequested => {
                // R17: closing the main window exits.
                self.exit.get_or_insert(0);
                el.exit();
            }
            WindowEvent::RedrawRequested => self.redraw(),
            WindowEvent::SurfaceResized(_) => {
                self.set_viewport();
                let p = ui::window_event("resize", "");
                self.pending.extend(p);
            }
            WindowEvent::ScaleFactorChanged { .. } => self.set_viewport(),
            WindowEvent::ThemeChanged(theme) => {
                ui::blitz().doc.viewport_mut().color_scheme = if theme == Theme::Dark { ColorScheme::Dark } else { ColorScheme::Light };
                ui::blitz().mark_dirty();
            }
            WindowEvent::Focused(on) => {
                let p = ui::window_event(if on { "focus" } else { "blur" }, "");
                self.pending.extend(p);
            }
            WindowEvent::Occluded(false) => {
                if let Some(w) = &self.window {
                    w.request_redraw();
                }
            }
            WindowEvent::Ime(e) => {
                if crate::shell::LOG_IME.load(std::sync::atomic::Ordering::Relaxed) {
                    eprintln!("[ime] event {e:?}");
                }
                self.ui(UiEvent::Ime(ime_to_blitz(e)));
            }
            WindowEvent::ModifiersChanged(m) => self.mods = m.state(),
            WindowEvent::KeyboardInput { event, .. } => {
                let k = BlitzKeyEvent {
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
                self.ui(if event.state.is_pressed() { UiEvent::KeyDown(k) } else { UiEvent::KeyUp(k) });
            }
            WindowEvent::PointerMoved { position, .. } => {
                self.pointer = position;
                let e = self.pointer_event(position, MouseEventButton::Main);
                self.ui(UiEvent::PointerMove(e));
            }
            WindowEvent::PointerLeft { position, .. } => {
                let p = position.unwrap_or(self.pointer);
                let e = self.pointer_event(p, MouseEventButton::Main);
                self.ui(UiEvent::PointerLeave(e));
            }
            WindowEvent::PointerButton { button, state, position, .. } => {
                self.pointer = position;
                let b = match &button {
                    ButtonSource::Mouse(MouseButton::Left) => MouseEventButton::Main,
                    ButtonSource::Mouse(MouseButton::Right) => MouseEventButton::Secondary,
                    ButtonSource::Mouse(_) => MouseEventButton::Auxiliary,
                    _ => MouseEventButton::Main,
                };
                match state {
                    ElementState::Pressed => self.buttons |= b.into(),
                    ElementState::Released => self.buttons.remove(b.into()),
                }
                let e = self.pointer_event(position, b);
                self.ui(if state == ElementState::Pressed { UiEvent::PointerDown(e) } else { UiEvent::PointerUp(e) });
            }
            WindowEvent::MouseWheel { delta, phase, .. } => {
                let delta = match delta {
                    winit::event::MouseScrollDelta::LineDelta(x, y) => BlitzWheelDelta::Lines(x as f64, y as f64),
                    winit::event::MouseScrollDelta::PixelDelta(p) => BlitzWheelDelta::Pixels(p.x, p.y),
                    _ => return,
                };
                let e = BlitzWheelEvent {
                    delta,
                    phase: match phase {
                        winit::event::TouchPhase::Started => BlitzWheelPhase::Started,
                        winit::event::TouchPhase::Moved => BlitzWheelPhase::Moved,
                        winit::event::TouchPhase::Ended => BlitzWheelPhase::Ended,
                        winit::event::TouchPhase::Cancelled => BlitzWheelPhase::Cancelled,
                    },
                    source: BlitzWheelSource::Unknown,
                    coords: self.coords(self.pointer),
                    buttons: self.buttons,
                    mods: kbt_mods(self.mods),
                    element: Default::default(),
                };
                self.ui(UiEvent::Wheel(e));
            }
            _ => {}
        }
    }
}

/// Run the app in a window until it closes or calls `exit!`; the exit status.
pub fn run(flags: &str, check: bool, opts: Options) -> i32 {
    let t0 = Instant::now();
    if std::env::var_os("SHP_LOG_IME").is_some_and(|v| v != "0") {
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
    // The system clipboard and file dialogs; prints through the writer thread (R16).
    crate::hostio::desktop::use_system_clipboard();
    tasks::enable_real_as(Waker::Func(Arc::new(move || proxy.wake_up())), true, true);
    let code = Arc::new(std::sync::Mutex::new(0));
    let app = App {
        opts,
        t0,
        window: None,
        renderer: VelloWindowRenderer::new(),
        pending: Vec::new(),
        mods: ModifiersState::default(),
        pointer: PhysicalPosition::new(0.0, 0.0),
        buttons: MouseEventButtons::empty(),
        frames: 0,
        first_frame: None,
        idle_from: None,
        log: Vec::new(),
        exit: None,
    };
    let holder = ExitHolder { app, code: code.clone() };
    if let Err(e) = event_loop.run_app(holder) {
        eprintln!("[host] event loop: {e}");
        return 1;
    }
    let mut status = *code.lock().unwrap_or_else(|e| e.into_inner());
    // The app's last state: tasks end, the engine frees everything (R17).
    if !tasks::shutdown() {
        eprintln!("[host] tasks left at exit");
    }
    engine::unmount();
    view::flush();
    if let Some(b) = view::v().blitz.as_ref() {
        b.shell.detach();
    }
    view::v().blitz = None;
    engine::deinit();
    tasks::deinit();
    let live = roc::live();
    if live != 0 && tasks::abandoned() == 0 {
        eprintln!("[host] live Roc allocations at exit: {live}");
        if check && status == 0 {
            status = 1;
        }
    }
    status
}

/// Keeps the exit status when winit drops the app at the end of `run_app`.
struct ExitHolder {
    app: App,
    code: Arc<std::sync::Mutex<i32>>,
}

impl Drop for ExitHolder {
    fn drop(&mut self) {
        // The renderer and the window go before the document they painted.
        self.app.renderer.suspend();
        self.app.window = None;
        *self.code.lock().unwrap_or_else(|e| e.into_inner()) = self.app.exit.unwrap_or(0);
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
        self.app.about_to_wait(el)
    }
    fn window_event(&mut self, el: &dyn ActiveEventLoop, id: WindowId, event: WindowEvent) {
        self.app.window_event(el, id, event)
    }
}
