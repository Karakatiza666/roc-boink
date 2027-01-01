//! The facts of core `Controls` for the frame loop (`game.rs`): the port of `controls` of
//! platforms/web/www/game.js and of devices.js. `ui::deliver` gives each event of the main window
//! here, before the element's handlers, which still run. Word `i` of `Frame.Raw.fixed` is as in
//! tests/unit/input_block.txt.
//!
//! Keys are the window's, except while a text field has the focus and the keys of a composition.
//! A button counts when it was pressed on the surface element or under the pointer lock. A lost
//! focus releases every key, button, virtual button, touch and gamepad. The edges and the motion
//! go to a vsync turn only. A key label is learned from its `keydown`, as in browsers with no
//! Keyboard Map.

use crate::gamepad::{Change as PadChange, Devices, Pad, Pads};
use crate::store::mutant;
use blitz_traits::events::{BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, UiEvent};
use keyboard_types::Modifiers;
use std::cell::RefCell;

/// The words of `Frame.Raw.fixed`.
pub const FIXED_WORDS: usize = 200;
const FLAGS: usize = 36;
const KEYS_RELEASED: usize = 37;
const BUTTONS_RELEASED: usize = 41;
const WHEEL: usize = 42;
const NOTCHES: usize = 45;
const SURFACE: usize = 46;
const VIRTUAL: usize = 49;
const ROTATION: usize = 52;
const PADS: usize = 54;
const TOUCHES: usize = 86;
const CHANGES: usize = 166;
const TOUCH_SLOTS: usize = 10;
const CHANGE_LIMIT: usize = 16;
/// Source codes of a change. The code of a key is its bit.
const MOUSE_CODE: u32 = 128;
const PAD_CODE: u32 = 160;
const VIRTUAL_CODE: u32 = 192;
/// The focus action that presses the element with the focus.
const PRESS_ACTION: u32 = 6;
/// The longest rumble of one record.
const RUMBLE_MAX_MS: u32 = 5000;
/// One notch of the wheel is 100 px, or one line.
const NOTCH_PX: f64 = 100.0;
/// The `code`s whose labels `Controls.labels!` learns.
const WRITING: [&str; 10] = ["Key", "Digit", "Minus", "Equal", "Bracket", "Backslash", "Semicolon", "Quote", "Backquote", "Comma"];

/// The keys in the order of the bits of core `Controls` (the W3C `code` names).
const KEYS: &str = "KeyA KeyB KeyC KeyD KeyE KeyF KeyG KeyH KeyI KeyJ KeyK KeyL KeyM KeyN KeyO KeyP KeyQ KeyR KeyS KeyT KeyU KeyV KeyW KeyX KeyY KeyZ \
Digit0 Digit1 Digit2 Digit3 Digit4 Digit5 Digit6 Digit7 Digit8 Digit9 Numpad0 Numpad1 Numpad2 Numpad3 Numpad4 Numpad5 Numpad6 Numpad7 Numpad8 Numpad9 \
F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Space Enter Escape Tab Backspace ArrowUp ArrowDown ArrowLeft ArrowRight ShiftLeft ShiftRight ControlLeft ControlRight AltLeft AltRight MetaLeft MetaRight \
Minus Equal BracketLeft BracketRight Backslash Semicolon Quote Backquote Comma Period Slash CapsLock Insert Delete Home End PageUp PageDown NumpadAdd NumpadSubtract NumpadMultiply NumpadDivide NumpadDecimal NumpadEnter \
F13 F14 F15 F16 F17 F18 F19 F20 F21 F22 F23 F24 IntlBackslash IntlRo IntlYen ContextMenu NumLock";

#[derive(Default)]
struct State {
    down: [u32; 8],
    pressed: [u32; 8],
    /// The last place in the window in CSS px; None before the first pointer event.
    at: Option<(f32, f32)>,
    /// `at` gives the motion of the next move.
    seen: bool,
    delta: (f32, f32),
    /// The buttons of the last event.
    raw: u32,
    held: u32,
    clicked: u32,
    released: [u32; 4],
    buttons_released: u32,
    /// The window has no focus (a new one has it).
    blurred: bool,
    /// Pointer ids on a `data-control` element, with its number.
    virtuals: Vec<(u64, u32)>,
    virtual_pressed: u32,
    virtual_released: u32,
    wheel: (f64, f64, f64),
    notches: (i32, i32),
    /// The part of a notch.
    rest: (f64, f64),
    touches: [Option<Touch>; TOUCH_SLOTS],
    changes: Vec<Change>,
    learned: Vec<(String, String)>,
    label_count: u32,
    pads: Pads,
    devices: Devices,
    /// The focus moves that wait for the end of the turn.
    moves: Vec<u32>,
    /// Yaw and pitch of the device in radians: 0, as no desktop has the sensor.
    rotation: (f32, f32),
    /// The time of the events of a test.
    #[cfg(test)]
    clock: Option<u64>,
}

#[derive(Clone, Copy)]
struct Touch {
    pointer: u64,
    at: (f32, f32),
    last: (f32, f32),
    start: (f32, f32),
    /// ns.
    time: u64,
    began: bool,
    ended: bool,
    canceled: bool,
}

struct Change {
    code: u32,
    down: bool,
    pad: u32,
    time: u64,
}

thread_local! {
    static S: RefCell<State> = RefCell::new(State::default());
}

fn with<T>(f: impl FnOnce(&mut State) -> T) -> T {
    S.with(|s| f(&mut s.borrow_mut()))
}

fn now_ns() -> u64 {
    (crate::anim::now() * 1e9) as u64
}

/// The surface at a turn: its rectangle in the window (CSS px: left, top, width, height), when it
/// has one, and its size in device pixels.
struct View {
    rect: Option<(f32, f32, f32, f32)>,
    width: u32,
    height: u32,
    scale: f32,
    locked: bool,
}

impl State {
    /// The time of an event.
    fn now(&self) -> u64 {
        #[cfg(test)]
        if let Some(t) = self.clock {
            return t;
        }
        now_ns()
    }

    fn change(&mut self, code: u32, down: bool, pad: u32) {
        let time = self.now();
        self.changes.push(Change { code, down, pad, time });
    }

    /// Key `i` goes down.
    fn press_key(&mut self, i: usize) {
        if self.down[i / 32] & (1 << (i % 32)) != 0 {
            return;
        }
        self.pressed[i / 32] |= 1 << (i % 32);
        self.down[i / 32] |= 1 << (i % 32);
        self.change(i as u32, true, 0);
    }

    /// The primary pointer is at this place of the window.
    fn move_to(&mut self, x: f32, y: f32) {
        if let Some((lx, ly)) = self.at.filter(|_| self.seen) {
            self.delta = (self.delta.0 + x - lx, self.delta.1 + y - ly);
        }
        (self.at, self.seen) = (Some((x, y)), true);
    }

    /// The buttons of the mouse are now `buttons`. A fresh press counts when `counts`.
    fn set_buttons(&mut self, buttons: u32, counts: bool) {
        let fresh = buttons & !self.raw;
        self.raw = buttons;
        if counts {
            self.clicked |= fresh;
        }
        let held = (self.held | if counts { fresh } else { 0 }) & buttons;
        self.set_held(held);
    }

    fn press_virtual(&mut self, pointer: u64, n: u32) {
        if self.virtual_down() & (1 << n) == 0 {
            self.virtual_pressed |= 1 << n;
            self.change(VIRTUAL_CODE + n, true, 0);
        }
        self.virtuals.retain(|(x, _)| *x != pointer);
        self.virtuals.push((pointer, n));
    }

    fn touch_down(&mut self, pointer: u64, x: f32, y: f32) {
        let time = self.now();
        if let Some(free) = self.touches.iter_mut().find(|t| t.is_none()) {
            *free = Some(Touch { pointer, at: (x, y), last: (x, y), start: (x, y), time, began: true, ended: false, canceled: false });
        }
    }

    fn live_touch(&mut self, pointer: u64) -> Option<&mut Touch> {
        self.touches.iter_mut().flatten().find(|t| t.pointer == pointer && !t.ended && !t.canceled)
    }

    /// The wheel: CSS px and notches, which can be parts of one. Right and down are positive.
    fn add_wheel(&mut self, dx: f64, dy: f64, notches_x: f64, notches_y: f64) {
        self.wheel.0 += dx;
        self.wheel.1 += dy;
        // A turn of the other way drops the part of a notch.
        let add = |rest: f64, d: f64| if rest * d < 0.0 { d } else { rest + d };
        self.rest = (add(self.rest.0, notches_x), add(self.rest.1, notches_y));
        self.notches = (self.notches.0 + self.rest.0.trunc() as i32, self.notches.1 + self.rest.1.trunc() as i32);
        self.rest = (self.rest.0 % 1.0, self.rest.1 % 1.0);
    }

    fn pad_changes(&mut self, list: Vec<PadChange>) {
        for c in list {
            self.change(PAD_CODE + c.button as u32, c.down, c.pad as u32);
        }
    }

    fn release_key(&mut self, i: usize) {
        if self.down[i / 32] & (1 << (i % 32)) == 0 {
            return;
        }
        self.down[i / 32] &= !(1 << (i % 32));
        self.released[i / 32] |= 1 << (i % 32);
        self.change(i as u32, false, 0);
    }

    fn set_held(&mut self, bits: u32) {
        for i in 0..5 {
            if (self.held ^ bits) & (1 << i) != 0 {
                self.change(MOUSE_CODE + i, bits & (1 << i) != 0, 0);
            }
        }
        self.buttons_released |= self.held & !bits;
        self.held = bits;
    }

    fn virtual_down(&self) -> u32 {
        self.virtuals.iter().fold(0, |bits, (_, n)| bits | (1 << n))
    }

    fn release_virtual(&mut self, pointer: u64) {
        let Some(k) = self.virtuals.iter().position(|(p, _)| *p == pointer) else { return };
        let (_, n) = self.virtuals.remove(k);
        if self.virtual_down() & (1 << n) != 0 {
            return;
        }
        self.virtual_released |= 1 << n;
        self.change(VIRTUAL_CODE + n, false, 0);
    }

    fn release_all(&mut self) {
        for i in 0..self.down.len() * 32 {
            self.release_key(i);
        }
        self.raw = 0;
        self.set_held(0);
        let pointers: Vec<u64> = self.virtuals.iter().map(|(p, _)| *p).collect();
        pointers.into_iter().for_each(|p| self.release_virtual(p));
        self.touches.iter_mut().flatten().filter(|t| !t.ended).for_each(|t| t.canceled = true);
        let mut list = Vec::new();
        self.pads.release_all(&mut list);
        self.pad_changes(list);
    }
}

/// The end of the run or a restart.
pub fn reset() {
    with(|s| *s = State::default());
}

/// The window lost the focus.
pub fn blur() {
    if !mutant("controls-blur-kept") {
        with(|s| {
            s.blurred = true;
            s.release_all();
        });
    }
}

/// The window has the focus again.
pub fn focus() {
    with(|s| s.blurred = false);
}

/// The answer of `Controls.labels!`: lines of `code TAB label`.
pub fn labels() -> String {
    with(|s| s.learned.iter().map(|(c, l)| format!("{c}\t{l}")).collect::<Vec<_>>().join("\n"))
}

/// An event of window `k`.
pub fn event(k: usize, ev: &UiEvent) {
    if k != 0 || crate::game::surface().is_none() {
        return;
    }
    match ev {
        UiEvent::KeyDown(e) => {
            let composing = e.is_composing && !mutant("controls-composing-counted");
            if composing || (typing() && !mutant("controls-typed-counted")) {
                return;
            }
            let code = e.code.to_string();
            learn(&code, &e.key.to_string(), e.modifiers);
            if let Some(i) = bit(&code) {
                if !e.is_auto_repeating {
                    with(|s| s.press_key(i));
                }
            }
        }
        UiEvent::KeyUp(e) => {
            if let Some(i) = bit(&e.code.to_string()) {
                with(|s| s.release_key(i));
            }
        }
        UiEvent::PointerDown(e) => {
            pointer(e, false);
            virtual_down(e);
            touch_start(e);
        }
        UiEvent::PointerMove(e) => {
            pointer(e, false);
            touch_move(e, false);
        }
        UiEvent::PointerUp(e) => {
            pointer(e, true);
            with(|s| s.release_virtual(pointer_id(e)));
            touch_move(e, true);
        }
        UiEvent::PointerCancel(e) => with(|s| {
            if e.is_primary {
                s.raw = 0;
                s.set_held(0);
            }
            s.release_virtual(pointer_id(e));
            if let Some(t) = s.live_touch(pointer_id(e)) {
                t.canceled = true;
            }
        }),
        UiEvent::Wheel(e) => wheel(e),
        UiEvent::PointerLeave(_) => with(|s| s.seen = false),
        _ => {}
    }
}

fn bit(code: &str) -> Option<usize> {
    KEYS.split_ascii_whitespace().position(|k| k == code)
}

/// A text field has the focus: its keys are typing.
fn typing() -> bool {
    crate::ui::win(0).is_some_and(|v| {
        v.doc.get_focussed_node_id().and_then(|n| v.doc.get_node(n)).and_then(|n| n.element_data()).and_then(|e| e.text_input_data()).is_some()
    })
}

/// A label of a writing key, from what it typed.
fn learn(code: &str, key: &str, mods: Modifiers) {
    let plain = !mods.intersects(Modifiers::CONTROL | Modifiers::ALT | Modifiers::META);
    let writing = WRITING.iter().chain(&["Period", "Slash", "Intl"]).any(|p| code.starts_with(p));
    let label = key.to_lowercase();
    let letter = label.chars().all(char::is_alphabetic);
    if !plain || !writing || label.chars().count() != 1 || label == " " || !(letter || !mods.contains(Modifiers::SHIFT)) {
        return;
    }
    with(|s| match s.learned.iter_mut().find(|(c, _)| c == code) {
        Some((_, l)) if *l == label => {}
        found => {
            match found {
                Some((_, l)) => *l = label,
                None => s.learned.push((code.to_string(), label)),
            }
            s.label_count += 1;
        }
    });
}

fn pointer_id(p: &BlitzPointerEvent) -> u64 {
    match p.id {
        BlitzPointerId::Mouse => 0,
        BlitzPointerId::Pen => 1,
        BlitzPointerId::Finger(n) => n.wrapping_add(2),
    }
}

/// The element at a point of the window.
fn hit(x: f32, y: f32) -> Option<blitz_dom::NodeId> {
    let v = crate::ui::win(0)?;
    let s = v.doc.viewport_scroll();
    v.doc.hit(x + s.x as f32, y + s.y as f32).map(|h| h.node_id)
}

/// The value of an attribute, by its name.
fn attribute<'a>(e: &'a blitz_dom::ElementData, name: &str) -> Option<&'a str> {
    e.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.as_str())
}

/// The number of the `data-control` of the element at the point, or of an ancestor.
fn control_at(x: f32, y: f32) -> Option<u32> {
    let mut at = hit(x, y);
    let v = crate::ui::win(0)?;
    while let Some(node) = at.and_then(|n| v.doc.get_node(n)) {
        if let Some(value) = node.element_data().and_then(|e| attribute(e, "data-control")) {
            let digits = !value.is_empty() && value.bytes().all(|b| b.is_ascii_digit());
            return value.parse().ok().filter(|&n| digits && n < 32);
        }
        at = node.parent;
    }
    None
}

fn virtual_down(p: &BlitzPointerEvent) {
    let Some(n) = control_at(p.coords.client_x, p.coords.client_y) else { return };
    with(|s| s.press_virtual(pointer_id(p), n));
}

fn touch_start(p: &BlitzPointerEvent) {
    let (x, y) = (p.coords.client_x, p.coords.client_y);
    if !p.is_finger() || !on_surface(x, y) {
        return;
    }
    with(|s| s.touch_down(pointer_id(p), x, y));
}

fn touch_move(p: &BlitzPointerEvent, up: bool) {
    if !p.is_finger() {
        return;
    }
    let id = pointer_id(p);
    with(|s| {
        if let Some(t) = s.live_touch(id) {
            t.at = (p.coords.client_x, p.coords.client_y);
            t.ended = up;
        }
    });
}

/// Winit's sign is the other one than the web's: a positive delta there scrolls down.
fn wheel(e: &BlitzWheelEvent) {
    let (dx, dy) = match e.delta {
        BlitzWheelDelta::Lines(x, y) => (-x * NOTCH_PX, -y * NOTCH_PX),
        BlitzWheelDelta::Pixels(x, y) => (-x, -y),
    };
    with(|s| {
        if e.mods.contains(Modifiers::CONTROL) {
            s.wheel.2 -= dy / (100.0 * std::f64::consts::LN_2);
            return;
        }
        s.add_wheel(dx, dy, dx / NOTCH_PX, dy / NOTCH_PX);
    });
}

fn pointer(p: &BlitzPointerEvent, up: bool) {
    if !p.is_primary {
        return;
    }
    let locked = crate::pointer::locked().is_some();
    let raw = locked.then(crate::pointer::movement).flatten().filter(|_| !mutant("controls-no-raw-motion"));
    let buttons = u32::from(p.buttons.bits()) & 31;
    let (x, y) = (p.coords.client_x, p.coords.client_y);
    let fresh = with(|s| buttons & !s.raw);
    let counts = fresh != 0 && (locked || mutant("controls-button-anywhere") || on_surface(x, y));
    with(|s| {
        if locked {
            if let Some((dx, dy)) = raw {
                s.delta = (s.delta.0 + dx as f32, s.delta.1 + dy as f32);
            }
        } else {
            s.move_to(x, y);
        }
        s.set_buttons(buttons, counts);
        // A finger that left the screen has no place: the next one moves nothing.
        if up && p.is_finger() {
            s.seen = false;
        }
    });
}

/// Whether the point of the window is on the surface element.
fn on_surface(x: f32, y: f32) -> bool {
    let Some(name) = crate::game::surface() else { return false };
    let Some((0, canvas)) = crate::gpu_compute::find(&name) else { return false };
    crate::ui::win(0).is_some_and(|v| {
        let s = v.doc.viewport_scroll();
        v.doc.hit(x + s.x as f32, y + s.y as f32).is_some_and(|h| h.node_id == canvas)
    })
}

/// The records of `Controls.port`: rumble and focus moves.
pub fn post(bytes: &[u8]) {
    let words: Vec<u32> = bytes.chunks_exact(4).map(|w| u32::from_le_bytes([w[0], w[1], w[2], w[3]])).collect();
    if words.first() != Some(&1) {
        return;
    }
    let mut at = 1;
    with(|s| {
        let first = s.moves.len();
        while at < words.len() {
            let (op, len) = (words[at] & 0xffff, (words[at] >> 16) as usize);
            if len == 0 || at + len > words.len() {
                break;
            }
            match (op, len) {
                (1, 5) => {
                    let (pad, ms) = (words[at + 1] as usize, words[at + 4].min(RUMBLE_MAX_MS));
                    let level = |i: usize| f32::from_bits(words[at + i]).clamp(0.0, 1.0);
                    if let Some(index) = s.pads.index_of(pad) {
                        s.devices.rumble(index, level(2), level(3), ms);
                    }
                }
                (2, 2) => s.moves.push(words[at + 1]),
                _ => {}
            }
            at += len;
        }
        // A press acts on the element that has the focus before the moves of its post.
        s.moves[first..].sort_by_key(|&m| m != PRESS_ACTION);
    });
}

/// Focus moves of the last posts: 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right, 6 press.
/// Run at the end of a turn, so that the handlers of a press can change the model.
pub fn run_moves() {
    for m in with(|s| std::mem::take(&mut s.moves)) {
        focus_action(m);
    }
}

const FOCUSABLE: &str = "a[href],area[href],button,input,select,textarea,summary,[tabindex]";

/// The elements that menu focus moves among, with their rectangles: those of an open modal
/// dialog, else of the page. A text field is left out: no move leaves it. So is the canvas of the
/// game, which often has the focus when a menu opens.
fn focusables() -> Vec<(blitz_dom::NodeId, (f64, f64, f64, f64))> {
    let Some(v) = crate::ui::win(0) else { return Vec::new() };
    let found = v.doc.query_selector_all(FOCUSABLE).unwrap_or_default();
    found
        .iter()
        .copied()
        .filter(|&n| {
            v.doc.get_node(n).and_then(|node| node.element_data()).is_some_and(|e| {
                e.text_input_data().is_none()
                    && attribute(e, "disabled").is_none()
                    && attribute(e, "data-gpu").is_none()
                    && attribute(e, "tabindex").is_none_or(|t| t.parse::<i32>().is_ok_and(|t| t >= 0))
            })
        })
        .filter_map(|n| {
            let r = v.doc.get_client_bounding_rect(n)?;
            (r.width > 0.0 && r.height > 0.0).then_some((n, (r.x, r.y, r.x + r.width, r.y + r.height)))
        })
        .collect()
}

/// The nearest of `list` from `from` in direction `way` (2 up, 3 down, 4 left, 5 right): the gap
/// along the direction plus twice the gap across it. Rectangles are left, top, right, bottom.
fn nearest(list: &[(blitz_dom::NodeId, (f64, f64, f64, f64))], from: (f64, f64, f64, f64), way: u32) -> Option<blitz_dom::NodeId> {
    let vertical = way < 4;
    let sign = if way == 2 || way == 4 { -1.0 } else { 1.0 };
    // (start, end) along the direction, then across it.
    let span = |r: (f64, f64, f64, f64)| if vertical { ((r.1, r.3), (r.0, r.2)) } else { ((r.0, r.2), (r.1, r.3)) };
    let centre = |(a, b): (f64, f64)| (a + b) / 2.0;
    let (along_a, across_a) = span(from);
    list.iter()
        .filter_map(|&(n, r)| {
            let (along_b, across_b) = span(r);
            if sign * (centre(along_b) - centre(along_a)) <= 0.0 {
                return None;
            }
            let along = if sign > 0.0 { along_b.0 - along_a.1 } else { along_a.0 - along_b.1 }.max(0.0);
            let across = (across_b.0 - across_a.1).max(across_a.0 - across_b.1).max(0.0);
            // The last term only breaks a tie between elements in line.
            Some((along + 2.0 * across + (centre(across_b) - centre(across_a)).abs() / 1000.0, n))
        })
        .min_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, n)| n)
}

/// With the focus on none of the elements, a press gives it to the first one.
fn focus_action(action: u32) {
    if typing() {
        return;
    }
    let list = focusables();
    let now = crate::ui::win(0).and_then(|v| v.doc.get_focussed_node_id());
    let at = now.and_then(|n| list.iter().position(|x| x.0 == n));
    if action == 6 {
        if let Some(k) = at {
            press(list[k].1);
            return;
        }
    }
    let forward = matches!(action, 6 | 0 | 3 | 5);
    let to = match at {
        None => if forward { list.first() } else { list.last() }.map(|x| x.0),
        Some(k) if action < 2 => Some(list[(k + if forward { 1 } else { list.len() - 1 }) % list.len()].0),
        Some(k) => nearest(&list, list[k].1, action),
    };
    if let (Some(n), Some(v)) = (to, crate::ui::win(0)) {
        v.doc.set_focus_to(n);
    }
}

/// Click the middle of a rectangle.
fn press((l, t, r, b): (f64, f64, f64, f64)) {
    let (x, y) = (((l + r) / 2.0) as f32, ((t + b) / 2.0) as f32);
    let coords = blitz_traits::events::PointerCoords { page_x: x, page_y: y, screen_x: x, screen_y: y, client_x: x, client_y: y };
    let event = |buttons| BlitzPointerEvent {
        id: BlitzPointerId::Mouse,
        is_primary: true,
        coords,
        button: blitz_traits::events::MouseEventButton::Main,
        buttons,
        mods: Modifiers::default(),
        details: Default::default(),
        element: Default::default(),
        active_pointers: Default::default(),
    };
    let main = blitz_traits::events::MouseEventButtons::from(blitz_traits::events::MouseEventButton::Main);
    let mut log = Vec::new();
    for e in [UiEvent::PointerDown(event(main)), UiEvent::PointerUp(event(Default::default()))] {
        let pending = crate::ui::deliver(0, e);
        crate::ui::run(0, pending, &mut log);
    }
}

/// Words 14 to 182 of `fixed`, without the audio words; `width`, `height`: the surface's in device
/// pixels, `scale`: the device pixels of a CSS px. `now`: ns, the time of the turn.
#[allow(clippy::too_many_arguments)]
pub fn put(f: &mut [u32; FIXED_WORDS], vsync: bool, surface: &str, width: u32, height: u32, scale: f32, now: u64) {
    let rect = crate::gpu_compute::find(surface)
        .filter(|_| !surface.is_empty())
        .and_then(|(k, n)| crate::ui::win(k)?.doc.get_client_bounding_rect(n))
        .filter(|r| r.width > 0.0 && r.height > 0.0);
    let view = View { rect: rect.map(|r| (r.x as f32, r.y as f32, r.width as f32, r.height as f32)), width, height, scale, locked: crate::pointer::locked().is_some() };
    with(|s| {
        if vsync {
            let list = s.devices.read();
            s.read_pads(&list);
        }
        s.fill(f, vsync, &view, now);
    });
}

impl State {
    /// The gamepads of a vsync turn.
    fn read_pads(&mut self, list: &[Pad]) {
        let mut changes = Vec::new();
        self.pads.read(list, !self.blurred, &mut changes);
        self.pad_changes(changes);
    }

    /// Words 14 to 182. After a vsync turn the edges and the motion are gone.
    fn fill(&mut self, f: &mut [u32; FIXED_WORDS], vsync: bool, view: &View, now: u64) {
        let (width, height, scale, locked) = (view.width, view.height, view.scale, view.locked);
        let (sx, sy, left, top) = match view.rect {
            Some((x, y, w, h)) => (width as f32 / w, height as f32 / h, x, y),
            None => (scale, scale, 0.0, 0.0),
        };
        let s = self;
        let none = [0; 8];
        let pressed = if vsync { &s.pressed } else { &none };
        let (dx, dy) = if vsync { s.delta } else { (0.0, 0.0) };
        let (x, y) = s.at.map_or((0.0, 0.0), |(x, y)| ((x - left) * sx, (y - top) * sy));
        let clicked = if vsync { s.clicked } else { 0 };
        for (i, &w) in s.down.iter().chain(pressed).enumerate() {
            f[14 + i] = w;
        }
        f[30..36].copy_from_slice(&[x.to_bits(), y.to_bits(), dx.to_bits(), dy.to_bits(), s.held, clicked]);
        f[FLAGS] = u32::from(locked) | if s.blurred { 0 } else { 2 } | if s.seen { 8 } else { 0 } | ((s.label_count & 255) << 8);
        f[SURFACE..SURFACE + 3].copy_from_slice(&[width, height, scale.to_bits()]);
        f[VIRTUAL] = s.virtual_down();
        f[ROTATION..ROTATION + 2].copy_from_slice(&[s.rotation.0.to_bits(), s.rotation.1.to_bits()]);
        for (n, pad) in s.pads.slots.iter().enumerate() {
            let at = PADS + 8 * n;
            let edges = |v| if vsync { v } else { 0 };
            f[at..at + 7].copy_from_slice(&[pad.info, pad.down, edges(pad.pressed), edges(pad.released), pad.left, pad.right, pad.triggers]);
        }
        for (slot, held) in s.touches.iter_mut().enumerate() {
            // An arrival turn has the levels only.
            let Some(t) = held.as_mut().filter(|t| vsync || !(t.ended || t.canceled)) else { continue };
            let at = TOUCHES + 8 * slot;
            let phase = if vsync { u32::from(t.began) * 2 | u32::from(t.ended) * 4 | u32::from(t.canceled) * 8 } else { 0 };
            f[at] = 1 | phase | (((t.pointer.wrapping_sub(2) & 0xff_ffff) as u32) << 8);
            let delta = if vsync { ((t.at.0 - t.last.0) * sx, (t.at.1 - t.last.1) * sy) } else { (0.0, 0.0) };
            let values = [(t.at.0 - left) * sx, (t.at.1 - top) * sy, delta.0, delta.1, (t.start.0 - left) * sx, (t.start.1 - top) * sy];
            for (i, v) in values.into_iter().enumerate() {
                f[at + 1 + i] = v.to_bits();
            }
            f[at + 7] = rounded(now.saturating_sub(t.time), 1_000_000) as u32;
            if vsync {
                (t.began, t.last) = (false, t.at);
                if t.ended || t.canceled {
                    *held = None;
                }
            }
        }
        if !vsync {
            return;
        }
        f[KEYS_RELEASED..KEYS_RELEASED + 4].copy_from_slice(&s.released);
        f[BUTTONS_RELEASED] = s.buttons_released;
        f[WHEEL..WHEEL + 3].copy_from_slice(&[(s.wheel.0 as f32).to_bits(), (s.wheel.1 as f32).to_bits(), (s.wheel.2 as f32).to_bits()]);
        let notch = |n: i32| u32::from(n.clamp(-32768, 32767) as i16 as u16);
        f[NOTCHES] = notch(s.notches.0) | (notch(s.notches.1) << 16);
        f[VIRTUAL + 1] = s.virtual_pressed;
        f[VIRTUAL + 2] = s.virtual_released;
        // Oldest first. The oldest go when there are more than the limit.
        s.changes.sort_by_key(|c| c.time);
        let last = &s.changes[s.changes.len().saturating_sub(CHANGE_LIMIT)..];
        f[CHANGES] = last.len() as u32;
        for (i, c) in last.iter().enumerate() {
            let age = rounded(now.saturating_sub(c.time), 100_000).min(0x7ffff) as u32;
            f[CHANGES + 1 + i] = c.code | (u32::from(c.down) << 10) | (c.pad << 11) | (age << 13);
        }
        s.changes.clear();
        for pad in &mut s.pads.slots {
            (pad.pressed, pad.released) = (0, 0);
        }
        (s.released, s.buttons_released, s.virtual_pressed, s.virtual_released) = ([0; 4], 0, 0, 0);
        (s.wheel, s.notches) = ((0.0, 0.0, 0.0), (0, 0));
        if !mutant("controls-edges-kept") {
            (s.pressed, s.clicked) = ([0; 8], 0);
        }
        if !mutant("controls-delta-kept") {
            s.delta = (0.0, 0.0);
        }
    }
}

/// `ns` in units of `unit` ns, to the nearest one.
fn rounded(ns: u64, unit: u64) -> u64 {
    ns.saturating_add(unit / 2) / unit
}

#[cfg(test)]
mod tests {
    use super::*;

    const MS: u64 = 1_000_000;
    const NOW: u64 = 1_000_000_000;

    /// The words of tests/unit/input_block.txt, the shared vector of core and the hosts.
    fn vector() -> [u32; FIXED_WORDS] {
        let mut words = [0; FIXED_WORDS];
        for line in include_str!("../../../../tests/unit/input_block.txt").lines() {
            let fields: Vec<&str> = line.split('\t').collect();
            if fields[0] == "word" {
                let value = fields[2].strip_prefix("0x").map_or_else(|| fields[2].parse(), |h| u32::from_str_radix(h, 16));
                words[fields[1].parse::<usize>().unwrap()] = value.unwrap();
            }
        }
        words
    }

    fn pad(id: &str, index: u32, family: u32, rumble: bool, held: &[usize]) -> Pad {
        let mut p = Pad { id: id.into(), index, family, rumble, ..Pad::default() };
        for &b in held {
            p.buttons[b] = 1.0;
        }
        p
    }

    /// The events behind input_block.txt, as `playInput` of hostlib/frame/vectors.zig.
    #[test]
    fn a_frame_of_input_fills_the_words_of_the_shared_vector() {
        let key = |code: &str| bit(code).unwrap();
        let view = View { rect: Some((100.0, 100.0, 640.0, 360.0)), width: 1280, height: 720, scale: 2.0, locked: true };
        let mut s = State::default();
        let (south, east, north) = (0, 1, 3);
        s.pads.slots[0].generation = 6;
        let mut pads = vec![pad("a", 1, 1, true, &[east, 7]), pad("b", 2, 4, false, &[]), pad("c", 3, 2, false, &[north])];
        s.clock = Some(NOW - 100 * MS);
        s.read_pads(&pads);

        s.press_key(key("KeyW"));
        s.move_to(257.25, 222.125);
        s.set_buttons(1, true);
        s.set_buttons(3, true);
        s.press_virtual(21, 5);
        s.clock = Some(NOW - 250 * MS);
        s.touch_down(9, 600.0, 120.0);
        s.live_touch(9).unwrap().at = (554.0, 123.0);
        s.fill(&mut [0; FIXED_WORDS], true, &view, NOW - 100 * MS);

        pads[0].buttons = [0.0; 22];
        pads[0].buttons[south] = 1.0;
        pads[0].buttons[7] = 1.0;
        pads[0].axes = [1.0, -1.0, 0.0, 0.25];
        pads[2].buttons = [0.0; 22];
        pads.remove(1);
        s.clock = Some(NOW);
        s.read_pads(&pads);
        s.pads.slots[1] = Default::default();

        let at = |ms: u64, s: &mut State| s.clock = Some(NOW - ms * MS);
        at(10, &mut s);
        s.press_key(key("F13"));
        at(8, &mut s);
        s.press_key(key("KeyE"));
        at(3, &mut s);
        s.release_key(key("KeyE"));
        s.move_to(260.25, 220.125);
        at(2, &mut s);
        s.set_buttons(1, true);
        at(1, &mut s);
        s.set_buttons(17, true);
        s.add_wheel(1.5, -100.0, 1.0, -2.0);
        s.wheel.2 += 0.5;
        at(9, &mut s);
        s.release_virtual(21);
        at(7, &mut s);
        s.press_virtual(22, 3);
        s.live_touch(9).unwrap().at = (550.0, 125.0);
        s.live_touch(9).unwrap().canceled = true;
        at(4, &mut s);
        s.touch_down(2, 150.0, 200.0);
        at(9, &mut s);
        s.touch_down(302, 131.75, 116.5);
        let t = s.live_touch(302).unwrap();
        (t.at, t.ended) = ((132.25, 116.0), true);
        s.label_count = 5;
        s.rotation = (0.25, -0.5);

        let mut got = [0; FIXED_WORDS];
        s.fill(&mut got, true, &view, NOW);
        let want = vector();
        assert_eq!(got[14..TOUCHES], want[14..TOUCHES]);
        // A touch can have another slot than in the file.
        let touches = |words: &[u32; FIXED_WORDS]| {
            let mut list: Vec<[u32; 8]> = words[TOUCHES..CHANGES].chunks_exact(8).filter(|t| t[0] != 0).map(|t| t.try_into().unwrap()).collect();
            list.sort();
            list
        };
        assert_eq!(touches(&got), touches(&want));
        // The file lists five of the ten changes. A gamepad is read, not heard: no time for its change.
        let untimed = |c: u32| if (PAD_CODE..VIRTUAL_CODE).contains(&(c & 0x3ff)) { c & 0x1fff } else { c };
        assert_eq!(got[CHANGES], 10);
        let changes: Vec<u32> = got[CHANGES + 1..CHANGES + 11].iter().map(|&c| untimed(c)).collect();
        for &c in &want[CHANGES + 1..CHANGES + 1 + want[CHANGES] as usize] {
            assert!(changes.contains(&untimed(c)), "no change {c:#010x} in {changes:x?}");
        }
    }

    #[test]
    fn a_press_comes_before_the_moves_of_its_post_and_only_there() {
        let record = |words: &[u32]| words.iter().flat_map(|w| w.to_le_bytes()).collect::<Vec<u8>>();
        reset();
        post(&record(&[1, 0x2_0002, 3]));
        post(&record(&[1, 0x2_0002, 2, 0x2_0002, PRESS_ACTION]));
        assert_eq!(with(|s| std::mem::take(&mut s.moves)), [3, PRESS_ACTION, 2]);
    }
}
