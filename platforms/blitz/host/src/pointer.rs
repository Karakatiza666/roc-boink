//! The pointer state of the Blitz host (row EV3, .tmp/design/v004/ev-events.md 6.3; the web's is
//! `runtime.js` and `pointer.js`): what the router needs between events to give the handlers the
//! typed pointer events of `core.Input`.
//!
//! - The wire of `Input.pointer` (ev-events 7): `X Y LX LY LW LH MX MY B BS F K ID CL T P TP TX TY
//!   TW CW CH`, whole numbers (hundredths of a CSS px for points, sizes, movement and contact,
//!   thousandths for pressure, microseconds for time, hundredths of a degree for tilt and twist),
//!   then for a handler that reads the samples `;` and a group `X Y LX LY P T` per sample.
//!   `local` (LX LY LW LH) is in the border box of the element whose handler runs (`Ev::data`).
//!   The wheel's wire is `X Y DX DY DZ Z F` (`wheel_data`).
//! - Pointer ids: the mouse 1, a pen 2 (a spec step's `:id` may name another), a finger its id.
//! - Capture (`|capture`, G7): a pointer id to the node that took it; the router sends the
//!   pointer's moves, its up and its cancel to that node until the up or the cancel, and the
//!   click of that up too. A capturing node that is gone drops the capture; a window that loses
//!   the OS focus cancels it (`ui::pointer_blur`).
//! - The click count (`e.clicks`): Blitz's rule (a press within 500 ms and 2 px of the last one,
//!   with the same pointer and button, counts one more).
//! - Hover (`onhover`): the chain under the mouse or a pen, the app's own (a finger has none), so
//!   that a leave goes innermost first and an enter outermost first, each element once.
//! - Long press: a finger held 500 ms within 10 px gives the context menu, and its up no click.
//! - Coalescing (one pass of the loop): the moves of a pointer are held and one `pointermove`
//!   goes with all of them as its samples; the wheel turns are summed (`hold_move`,
//!   `hold_wheel`, `take_held`).
//! - Pointer lock (`|lock`): the node that has it; the moves go to it with the raw motion as
//!   `movement`; Escape, `ctx.unlock_pointer!()` and a window blur end it. The window grabs the
//!   cursor (`take_grabs`); the spec host has no grab, the state machine is the same.

use blitz_dom::{BaseDocument, NodeId};
use blitz_traits::events::{BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, MouseEventButton, UiEvent};
use keyboard_types::Modifiers;
use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, Instant};

/// How long a finger stays down for a long press, and how far it may move.
pub const LONG_PRESS: Duration = Duration::from_millis(500);
const LONG_SLOP: f32 = 10.0;
/// Blitz's double-click rule (blitz-dom `record_pointerdown`).
const DOUBLE_CLICK: Duration = Duration::from_millis(500);
const CLICK_SLOP: f32 = 2.0;
/// A wheel line in px (Blitz's `WHEEL_LINE_PX`).
pub const LINE_PX: f64 = 20.0;

/// A held move: client point, pressure (0 to 1), time (ms).
#[derive(Clone, Copy, Debug)]
pub struct Sample {
    pub x: f32,
    pub y: f32,
    pub p: f64,
    pub t: f64,
}

struct Down {
    win: usize,
    node: NodeId,
    x: f32,
    y: f32,
    at: Instant,
    /// The long press fired (`long`), or the finger moved past the slop (`still` false).
    long: bool,
    still: bool,
    event: BlitzPointerEvent,
}

#[derive(Default)]
struct State {
    capture: HashMap<u64, (usize, NodeId)>,
    released: Option<NodeId>,
    last: HashMap<u64, (f32, f32)>,
    down: HashMap<u64, Down>,
    clicks: u64,
    last_down: Option<(Instant, f32, f32, MouseEventButton, u64)>,
    hover: HashMap<usize, Vec<NodeId>>,
    samples: Vec<Sample>,
    movement: Option<(f64, f64)>,
    zoom: bool,
    pen_id: u64,
    lock: Option<(usize, NodeId)>,
    unlock: Option<(usize, NodeId)>,
    grabs: Vec<(usize, bool)>,
    key_input: bool,
    held_moves: Vec<(usize, BlitzPointerEvent, Sample)>,
    held_wheel: Option<(usize, BlitzWheelEvent)>,
}

static ST: Mutex<Option<State>> = Mutex::new(None);
static T0: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();

struct Guard(MutexGuard<'static, Option<State>>);
impl std::ops::Deref for Guard {
    type Target = State;
    fn deref(&self) -> &State {
        self.0.as_ref().unwrap()
    }
}
impl std::ops::DerefMut for Guard {
    fn deref_mut(&mut self) -> &mut State {
        self.0.as_mut().unwrap()
    }
}

fn st() -> Guard {
    let mut g = ST.lock().unwrap_or_else(|e| e.into_inner());
    if g.is_none() {
        *g = Some(State::default());
    }
    Guard(g)
}

/// The harness's clock (`--boink-ui`, `--boink-spec`): `e.time` starts at 0 and moves only with
/// `advance`, so a script's log is the same on every run.
static VIRTUAL: Mutex<Option<f64>> = Mutex::new(None);

/// The harness's clock instead of the host's (`VIRTUAL`).
pub fn use_virtual_clock() {
    *VIRTUAL.lock().unwrap_or_else(|e| e.into_inner()) = Some(0.0);
}

/// The harness's clock moves MS ms (its `advance`).
pub fn advance_clock(ms: f64) {
    if let Some(t) = VIRTUAL.lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
        *t += ms;
    }
}

/// The host's monotonic clock in ms (`e.time`), or the harness's (`VIRTUAL`).
pub fn now_ms() -> f64 {
    if let Some(t) = *VIRTUAL.lock().unwrap_or_else(|e| e.into_inner()) {
        return t;
    }
    T0.get_or_init(Instant::now).elapsed().as_secs_f64() * 1e3
}

/// The pointer id of the wire.
pub fn pointer_id(p: &BlitzPointerEvent) -> u64 {
    match p.id {
        BlitzPointerId::Mouse => 1,
        BlitzPointerId::Pen => {
            let id = st().pen_id;
            if id == 0 { 2 } else { id }
        }
        BlitzPointerId::Finger(n) => n,
    }
}

/// The id a pen's events have (a spec step's `:id`; 0: the default, 2).
pub fn set_pen_id(id: u64) {
    st().pen_id = id;
}

/// The modifier bits of the wire with the KE1 rule (Command is primary on macOS, Control
/// elsewhere): 1 primary, 2 shift, 4 alt, 8 secondary.
pub fn mods_bits(m: Modifiers) -> i64 {
    let apple = cfg!(target_os = "macos");
    let (ctrl, meta) = (m.contains(Modifiers::CONTROL), m.contains(Modifiers::META));
    let primary = if apple { meta } else { ctrl };
    let secondary = if apple { ctrl } else { meta };
    primary as i64 | (m.contains(Modifiers::SHIFT) as i64) << 1 | (m.contains(Modifiers::ALT) as i64) << 2 | (secondary as i64) << 3
}

/// The W3C button number + 1 (the wire's `B`).
pub fn button_b(b: MouseEventButton) -> i64 {
    match b {
        MouseEventButton::Main => 1,
        MouseEventButton::Auxiliary => 2,
        MouseEventButton::Secondary => 3,
        MouseEventButton::Fourth => 4,
        MouseEventButton::Fifth => 5,
    }
}

/// One pointer event's numbers but its `local` (the same for each handler of the event).
#[derive(Clone, Debug)]
pub struct Ev {
    pub x: f64,
    pub y: f64,
    pub mx: f64,
    pub my: f64,
    pub b: i64,
    pub bs: i64,
    pub f: i64,
    pub k: i64,
    pub id: u64,
    pub cl: u64,
    pub t: f64,
    pub p: f64,
    pub tp: f64,
    pub tx: i64,
    pub ty: i64,
    pub tw: i64,
    pub samples: Vec<Sample>,
}

/// The numbers of pointer event `p`: `b` the wire's button (0 none), `clicks`, a click of the
/// keyboard (`keyboard`: kind 3 at the point given), `moved` a move (its samples: the held
/// moves, else the event itself; it moves the pointer's last point).
pub fn event(p: &BlitzPointerEvent, b: i64, clicks: u64, keyboard: bool, moved: bool) -> Ev {
    let id = if keyboard { 0 } else { pointer_id(p) };
    let (x, y) = (p.coords.client_x, p.coords.client_y);
    let t = now_ms();
    let mut s = st();
    let raw = if moved { s.movement.take() } else { None };
    let (mx, my) = match raw {
        Some(m) => m,
        None => match s.last.get(&id) {
            Some(&(lx, ly)) if !keyboard => ((x - lx) as f64, (y - ly) as f64),
            _ => (0.0, 0.0),
        },
    };
    if !keyboard {
        s.last.insert(id, (x, y));
    }
    let mouse = p.is_mouse();
    let pressure = if mouse { if p.buttons.is_empty() { 0.0 } else { 0.5 } } else { p.details.pressure };
    let samples = if moved {
        let held = std::mem::take(&mut s.samples);
        if held.is_empty() { vec![Sample { x, y, p: pressure, t }] } else { held }
    } else {
        Vec::new()
    };
    drop(s);
    let k = if keyboard {
        3
    } else {
        match p.id {
            BlitzPointerId::Mouse => 0,
            // The spec gate's host mutant: a pen's events with kind Mouse.
            BlitzPointerId::Pen if crate::store::mutant("pen-as-mouse") => 0,
            BlitzPointerId::Pen => 1,
            BlitzPointerId::Finger(_) => 2,
        }
    };
    Ev {
        x: x as f64,
        y: y as f64,
        mx,
        my,
        b,
        bs: p.buttons.bits() as i64,
        f: mods_bits(p.mods) + if p.is_primary || keyboard { 16 } else { 0 },
        k,
        id,
        cl: clicks,
        t,
        p: pressure,
        tp: p.details.tangential_pressure as f64,
        tx: p.details.tilt_x as i64,
        ty: p.details.tilt_y as i64,
        tw: p.details.twist as i64,
        samples,
    }
}

/// The `pointercancel` of pointer `id` that the host makes (a lost capture): its last point.
pub fn cancel_event(id: u64) -> Ev {
    let (x, y) = st().last.get(&id).copied().unwrap_or((0.0, 0.0));
    let k = if id == 1 { 0 } else { 2 };
    Ev { x: x as f64, y: y as f64, mx: 0.0, my: 0.0, b: 0, bs: 0, f: 16, k, id, cl: 0, t: now_ms(), p: 0.0, tp: 0.0, tx: 0, ty: 0, tw: 0, samples: Vec::new() }
}

fn c(v: f64) -> i64 {
    (v * 100.0).round() as i64
}

fn rect(d: &BaseDocument, at: NodeId) -> (f64, f64, f64, f64) {
    d.get_client_bounding_rect(at).map(|r| (r.x, r.y, r.width, r.height)).unwrap_or((0.0, 0.0, 0.0, 0.0))
}

impl Ev {
    /// The wire for the handler of node `at`; `samples`: its handler reads them.
    pub fn data(&self, d: &BaseDocument, at: NodeId, samples: bool) -> String {
        let (rx, ry, w, h) = rect(d, at);
        let nums = [
            c(self.x),
            c(self.y),
            c(self.x - rx),
            c(self.y - ry),
            c(w),
            c(h),
            c(self.mx),
            c(self.my),
            self.b,
            self.bs,
            self.f,
            self.k,
            self.id as i64,
            self.cl as i64,
            (self.t * 1000.0).round() as i64,
            (self.p * 1000.0).round() as i64,
            (self.tp * 1000.0).round() as i64,
            self.tx * 100,
            self.ty * 100,
            self.tw * 100,
            100,
            100,
        ];
        let mut out = nums.iter().map(|n| n.to_string()).collect::<Vec<_>>().join(" ");
        if samples && !self.samples.is_empty() {
            out.push(';');
            let groups: Vec<String> = self.samples.iter().map(|s| format!("{} {} {} {} {} {}", c(s.x as f64), c(s.y as f64), c(s.x as f64 - rx), c(s.y as f64 - ry), (s.p * 1000.0).round() as i64, (s.t * 1000.0).round() as i64)).collect();
            out.push_str(&groups.join(" "));
        }
        out
    }
}

/// The wire of a wheel event (`Input.wheel`): `X Y DX DY DZ Z F`; the deltas in px, positive
/// right and down (winit's sign is the other way); `Z` a pinch (`hold_zoom`) or Control.
pub fn wheel_data(w: &BlitzWheelEvent) -> String {
    let (dx, dy) = match w.delta {
        BlitzWheelDelta::Pixels(x, y) => (-x, -y),
        BlitzWheelDelta::Lines(x, y) => (-x * LINE_PX, -y * LINE_PX),
    };
    let zoom = std::mem::take(&mut st().zoom) || w.mods.contains(Modifiers::CONTROL);
    format!("{} {} {} {} 0 {} {}", c(w.coords.client_x as f64), c(w.coords.client_y as f64), c(dx), c(dy), zoom as i64, mods_bits(w.mods))
}

/// The next wheel event is a pinch (`e.zoom`).
pub fn set_zoom() {
    st().zoom = true;
}

/// The raw motion that waits for its move (controls.rs reads it before).
pub fn movement() -> Option<(f64, f64)> {
    st().movement
}

/// The raw motion of the next move under lock (`e.movement`).
pub fn set_movement(dx: f64, dy: f64) {
    st().movement = Some((dx, dy));
}

/// The UI event being delivered is a key event (a click then is the keyboard's).
pub fn set_key_input(on: bool) {
    st().key_input = on;
}

pub fn key_input() -> bool {
    st().key_input
}

// ---------------------------------------------------------------- capture

/// Pointer `id` of window `win` is captured by `node` (`onpointerdown|capture`).
pub fn set_capture(id: u64, win: usize, node: NodeId) {
    st().capture.insert(id, (win, node));
}

/// The node that captured pointer `id` in window `win`, while it is in the document.
pub fn captured(d: &BaseDocument, win: usize, id: u64) -> Option<NodeId> {
    let mut s = st();
    let &(w, n) = s.capture.get(&id)?;
    if w != win {
        return None;
    }
    if d.get_node(n).is_some_and(|x| x.flags.is_in_document()) {
        return Some(n);
    }
    s.capture.remove(&id);
    None
}

/// The end of a press (up or cancel): the capture goes; the click of an up goes to the node
/// that had it (`take_released`).
pub fn end_capture(id: u64) {
    let mut s = st();
    s.released = s.capture.remove(&id).map(|(_, n)| n);
}

pub fn take_released() -> Option<NodeId> {
    st().released.take()
}

/// `ctx.release_pointer!(id)`: the capture goes, with no event.
pub fn release(id: u64) {
    st().capture.remove(&id);
}

/// The captures of window `win` (a blur cancels them), removed.
pub fn take_captures(win: usize) -> Vec<(u64, NodeId)> {
    let mut s = st();
    let ids: Vec<u64> = s.capture.iter().filter(|(_, (w, _))| *w == win).map(|(id, _)| *id).collect();
    ids.into_iter().filter_map(|id| s.capture.remove(&id).map(|(_, n)| (id, n))).collect()
}

// ---------------------------------------------------------------- presses, clicks, long press

/// A press of pointer `p` on `node`: the click count it makes (`clicks`), the press kept for the
/// auxclick and the long press.
pub fn note_down(win: usize, node: NodeId, p: &BlitzPointerEvent) {
    let id = pointer_id(p);
    let (x, y) = (p.coords.client_x, p.coords.client_y);
    let now = Instant::now();
    let mut s = st();
    let again = s.last_down.is_some_and(|(t, lx, ly, b, i)| now.duration_since(t) < DOUBLE_CLICK && (lx - x).abs() <= CLICK_SLOP && (ly - y).abs() <= CLICK_SLOP && b == p.button && i == id);
    s.clicks = if again { s.clicks + 1 } else { 1 };
    s.last_down = Some((now, x, y, p.button, id));
    s.down.insert(id, Down { win, node, x, y, at: now, long: false, still: true, event: p.clone() });
}

/// The click count of the last press.
pub fn clicks() -> u64 {
    st().clicks.max(1)
}

/// The next press counts 1 (a spec step that is not a double click).
pub fn reset_clicks() {
    let mut s = st();
    s.last_down = None;
    s.clicks = 0;
}

/// The node pointer `id` went down on.
pub fn down_node(id: u64) -> Option<NodeId> {
    st().down.get(&id).map(|d| d.node)
}

/// The press of pointer `id` ends; true when it was a long press (its up clicks nothing).
pub fn end_down(id: u64) -> bool {
    st().down.remove(&id).is_some_and(|d| d.long)
}

/// A finger moved: a move past the slop ends its long press.
pub fn moved(id: u64, x: f32, y: f32) {
    if let Some(d) = st().down.get_mut(&id) {
        if (d.x - x).abs() > LONG_SLOP || (d.y - y).abs() > LONG_SLOP {
            d.still = false;
        }
    }
}

/// The fingers held a long press at `now`: (window, node, the press), each once.
pub fn long_due(now: Instant) -> Vec<(usize, NodeId, BlitzPointerEvent)> {
    let mut s = st();
    let mut out = Vec::new();
    for d in s.down.values_mut() {
        if d.event.is_finger() && d.still && !d.long && now >= d.at + LONG_PRESS {
            d.long = true;
            out.push((d.win, d.node, d.event.clone()));
        }
    }
    out
}

/// When the next long press is due.
pub fn next_long() -> Option<Instant> {
    st().down.values().filter(|d| d.event.is_finger() && d.still && !d.long).map(|d| d.at + LONG_PRESS).min()
}

// ---------------------------------------------------------------- hover

/// The hover chain of window `win` becomes `chain` (nearest first): the nodes it left,
/// innermost first, and those it entered, outermost first.
pub fn hover_to(d: &BaseDocument, win: usize, chain: &[NodeId]) -> (Vec<NodeId>, Vec<NodeId>) {
    let mut s = st();
    let old = s.hover.insert(win, chain.to_vec()).unwrap_or_default();
    let live = |n: &NodeId| d.get_node(*n).is_some_and(|x| x.flags.is_in_document());
    let left = old.iter().filter(|n| !chain.contains(n) && live(n)).copied().collect();
    let entered = chain.iter().rev().filter(|n| !old.contains(n)).copied().collect();
    (left, entered)
}

// ---------------------------------------------------------------- lock

/// `onpointerdown|lock` on `node`: the pointer lock of window `win` (the window grabs).
pub fn lock(win: usize, node: NodeId) {
    let mut s = st();
    s.lock = Some((win, node));
    s.grabs.push((win, true));
}

pub fn locked() -> Option<(usize, NodeId)> {
    st().lock
}

/// The lock ends (Escape, a blur, the grab refused): the node that had it.
pub fn unlock() -> Option<(usize, NodeId)> {
    let mut s = st();
    let l = s.lock.take()?;
    s.grabs.push((l.0, false));
    Some(l)
}

/// `ctx.unlock_pointer!()`: the lock ends after the update (`take_unlock`).
pub fn request_unlock() {
    let l = unlock();
    st().unlock = l;
}

pub fn take_unlock() -> Option<(usize, NodeId)> {
    st().unlock.take()
}

/// The grabs the window applies: (window, true to grab, false to release).
pub fn take_grabs() -> Vec<(usize, bool)> {
    std::mem::take(&mut st().grabs)
}

// ---------------------------------------------------------------- coalescing

/// Hold a move of window `win` until the end of the pass (`take_held`).
pub fn hold_move(win: usize, p: BlitzPointerEvent) {
    let t = now_ms();
    let s0 = Sample { x: p.coords.client_x, y: p.coords.client_y, p: if p.is_mouse() { if p.buttons.is_empty() { 0.0 } else { 0.5 } } else { p.details.pressure }, t };
    st().held_moves.push((win, p, s0));
}

/// Hold a wheel turn of window `win`: the turns of a pass are summed.
pub fn hold_wheel(win: usize, w: BlitzWheelEvent) {
    let mut s = st();
    // The spec gate's host mutant: the last turn of a pass alone, not the sum.
    let summed = !crate::store::mutant("wheel-last-not-summed");
    match &mut s.held_wheel {
        Some((k, held)) if *k == win && summed => {
            let add = |a: &BlitzWheelDelta| match *a {
                BlitzWheelDelta::Pixels(x, y) => (x, y),
                BlitzWheelDelta::Lines(x, y) => (x * LINE_PX, y * LINE_PX),
            };
            let (ax, ay) = add(&held.delta);
            let (bx, by) = add(&w.delta);
            let mut w = w;
            w.delta = BlitzWheelDelta::Pixels(ax + bx, ay + by);
            *held = w;
        }
        _ => s.held_wheel = Some((win, w)),
    }
}

/// The held events, in order: per window and pointer one move with its samples (the last
/// point; `set_samples` before its delivery), then the summed wheel. Each item is the window,
/// the event and the samples of a move.
pub fn take_held() -> Vec<(usize, UiEvent, Vec<Sample>)> {
    let mut s = st();
    let moves = std::mem::take(&mut s.held_moves);
    let wheel = s.held_wheel.take();
    drop(s);
    let mut out: Vec<(usize, UiEvent, Vec<Sample>)> = Vec::new();
    // The spec gate's host mutant: every move its own event.
    let one_each = crate::store::mutant("move-not-coalesced");
    for (k, p, sample) in moves {
        let same = out.iter_mut().rev().find(|(w, e, _)| *w == k && matches!(e, UiEvent::PointerMove(q) if q.id == p.id));
        match same {
            Some((_, e, samples)) if !one_each => {
                samples.push(sample);
                *e = UiEvent::PointerMove(p);
            }
            _ => out.push((k, UiEvent::PointerMove(p), vec![sample])),
        }
    }
    if let Some((k, w)) = wheel {
        out.push((k, UiEvent::Wheel(w), Vec::new()));
    }
    out
}

/// Whether events are held.
pub fn holding() -> bool {
    let s = st();
    !s.held_moves.is_empty() || s.held_wheel.is_some()
}

/// The samples of the next move's delivery.
pub fn set_samples(samples: Vec<Sample>) {
    st().samples = samples;
}
