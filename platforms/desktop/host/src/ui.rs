//! What the window loop and the headless Blitz driver share (docs/gpu/blitz-design.md
//! 5.2): the Blitz document of the main window (in `view`), handing a `UiEvent` to
//! Blitz's `EventDriver` with the router (records only), running what was recorded
//! through the engine, the host timers of `every` subscriptions, and painting with
//! `vello_cpu` for screenshots.

use crate::blitzview::BlitzView;
use crate::engine;
use crate::router::{self, Pending, Router};
use crate::shell::HostShell;
use crate::view;
use blitz_dom::EventDriver;
use blitz_traits::events::UiEvent;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// Create the main window's Blitz document (a viewport of `w` x `h` logical px at
/// `scale`); before `engine::start`, so it gets every op.
pub fn start_blitz(w: u32, h: u32, scale: f32, fonts: crate::fonts::Fonts) {
    view::v().blitz = Some(BlitzView::new(HostShell::new(), w, h, scale, fonts));
}

pub fn blitz() -> &'static mut BlitzView {
    view::v().blitz.as_mut().unwrap_or_else(|| crate::roc::fatal("ui: no Blitz document"))
}

/// Hand one event to Blitz; what the router recorded (no Roc ran).
pub fn deliver(ev: UiEvent) -> Vec<Pending> {
    view::flush();
    let v = view::v();
    let subs = &v.dom.subs;
    let Some(b) = v.blitz.as_mut() else { return Vec::new() };
    let BlitzView { doc, listeners, shell, .. } = b;
    let mut out = Vec::new();
    {
        let r = Router { listeners, subs, out: &mut out };
        let mut driver = EventDriver::new(doc, r);
        driver.handle_ui_event(ev);
    }
    // A paste the event asked for (Ctrl+V): the clipboard's text, at once.
    for text in shell.take_pastes() {
        let r = Router { listeners, subs, out: &mut out };
        EventDriver::new(doc, r).handle_ui_event(UiEvent::Paste(text));
    }
    out
}

/// The `window` subscriptions for a window-level event (`resize`, `focus`, `blur`).
pub fn window_event(name: &str, data: &str) -> Vec<Pending> {
    let mut out = Vec::new();
    router::fire_window_subs(&view::v().dom.subs, &mut out, name, data);
    out
}

/// Run recorded events through the engine in order, applying the ops after each; a
/// line per event in `log` (event, data, ops applied).
pub fn run(pending: Vec<Pending>, log: &mut Vec<String>) {
    let mut queue: std::collections::VecDeque<Pending> = pending.into();
    // A focus move a handler asked for (`Ctx.focus!`) dispatches focus events; a bound
    // keeps two handlers that focus each other from running forever.
    let mut moves = 0;
    while let Some(p) = queue.pop_front() {
        let ops0 = view::v().applied;
        let (line, live) = match &p {
            Pending::Dispatch { event, block, handler, data } => (format!("{event} {data:?}"), engine::dispatch(*block, *handler, data)),
            // The time an `every` gets is not golden.
            Pending::Fire { kind, block, sub, data } if kind == "every" => ("sub every (time)".to_string(), engine::fire(*block, *sub, data)),
            Pending::Fire { kind, block, sub, data } => (format!("sub {kind} {data:?}"), engine::fire(*block, *sub, data)),
        };
        view::flush();
        crate::tasks::after_dispatch();
        view::flush();
        let ops = view::v().applied - ops0;
        if live {
            log.push(format!("  {line} ({ops} ops)"));
        } else {
            log.push(format!("  {line} (the block is gone)"));
        }
        if moves < 16 {
            let more = apply_focus(log);
            moves += 1;
            for (k, m) in more.into_iter().enumerate() {
                queue.insert(k, m);
            }
        }
    }
    // A focus asked for outside an event (a task's write).
    if moves == 0 {
        let more = apply_focus(log);
        if !more.is_empty() {
            run(more, log);
        }
    }
}

// ---------------------------------------------------------------- focus (`Ctx.focus!`)

static FOCUS: std::sync::Mutex<Vec<(String, bool)>> = std::sync::Mutex::new(Vec::new());

/// `Ctx.focus!` / `focus_last!` (`Host.call!` kind 49): move the focus to the first
/// (last) element matching `sel` once the update that asked is applied (`run`).
pub fn request_focus(sel: String, last: bool) {
    FOCUS.lock().unwrap().push((sel, last));
}

/// Move the focus as asked and record the focus events it dispatches (Blitz queues
/// blur, focusout, focus, focusin on the document; the driver hands them to the router).
fn apply_focus(log: &mut Vec<String>) -> Vec<Pending> {
    let reqs: Vec<(String, bool)> = std::mem::take(&mut *FOCUS.lock().unwrap());
    let mut out = Vec::new();
    for (sel, last) in reqs {
        view::flush();
        let v = view::v();
        let Some(b) = v.blitz.as_mut() else { continue };
        let found = match b.query_all(&sel) {
            Ok(list) => if last { list.last().copied() } else { list.first().copied() },
            Err(e) => {
                log.push(format!("  focus {sel:?}: {e}"));
                None
            }
        };
        let Some(n) = found else { continue };
        if b.doc.get_focussed_node_id() == Some(n) {
            continue;
        }
        b.doc.set_focus_to(n);
        let subs = &v.dom.subs;
        let BlitzView { doc, listeners, .. } = b;
        let r = Router { listeners, subs, out: &mut out };
        EventDriver::new(doc, r).flush_pending_events();
    }
    out
}

// ---------------------------------------------------------------- every

fn epoch_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// The `every` subscriptions that are due now (each gets the time in ms since the epoch).
pub fn due_timers(now: Instant) -> Vec<Pending> {
    let v = view::v();
    let mut due: Vec<(u32, u32)> = Vec::new();
    for (&k, t) in v.every.iter_mut() {
        if t.1 <= now {
            due.push(k);
            // A late timer skips the periods it missed (setInterval's behaviour).
            t.1 += t.0;
            if t.1 <= now {
                t.1 = now + t.0;
            }
        }
    }
    due.sort();
    let ms = epoch_ms().to_string();
    due.into_iter().map(|(b, i)| Pending::Fire { kind: "every".into(), block: b, sub: i, data: ms.clone() }).collect()
}

/// When the next `every` subscription is due.
pub fn next_timer() -> Option<Instant> {
    view::v().every.values().map(|t| t.1).min()
}

pub fn every_period(arg: &str) -> Duration {
    Duration::from_millis(arg.trim().parse::<u64>().unwrap_or(1000).max(1))
}

// ---------------------------------------------------------------- painting

/// Paint the document with `vello_cpu` into RGBA8 at its viewport size and scale.
pub fn paint_cpu(b: &mut BlitzView) -> (Vec<u8>, u32, u32) {
    use anyrender::render_to_buffer;
    use anyrender_vello_cpu::VelloCpuImageRenderer;
    b.resolve();
    let (w, h) = b.doc.viewport().window_size;
    let scale = b.doc.viewport().scale_f64();
    let base: &mut blitz_dom::BaseDocument = &mut b.doc;
    let buf = render_to_buffer::<VelloCpuImageRenderer, _>(|scene| blitz_paint::paint_scene(scene, base, scale, w, h, 0, 0), w, h);
    (buf, w, h)
}

pub fn write_png(path: &str, buf: &[u8], w: u32, h: u32) -> Result<(), String> {
    if let Some(dir) = std::path::Path::new(path).parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let f = std::fs::File::create(path).map_err(|e| format!("{path}: {e}"))?;
    let mut enc = png::Encoder::new(std::io::BufWriter::new(f), w, h);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    let mut wr = enc.write_header().map_err(|e| e.to_string())?;
    wr.write_image_data(buf).map_err(|e| e.to_string())?;
    wr.finish().map_err(|e| e.to_string())
}
