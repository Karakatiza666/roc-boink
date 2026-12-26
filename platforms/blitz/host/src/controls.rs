//! The facts of core `Controls` for the frame loop (`game.rs`): the port of `controls` of
//! platforms/web/www/game.js. `ui::deliver` gives each event of the main window here, before the
//! element's handlers, which still run.
//!
//! Keys are the window's, except while a text field has the focus and the keys of a composition.
//! A button counts when it was pressed on the surface element or under the pointer lock. A lost
//! focus releases every key and button. The edges and the motion go to a vsync turn only.

use crate::store::mutant;
use blitz_traits::events::{BlitzPointerEvent, UiEvent};
use std::cell::RefCell;

/// The keys in the order of the bits of core `Controls` (the W3C `code` names).
const KEYS: &str = "KeyA KeyB KeyC KeyD KeyE KeyF KeyG KeyH KeyI KeyJ KeyK KeyL KeyM KeyN KeyO KeyP KeyQ KeyR KeyS KeyT KeyU KeyV KeyW KeyX KeyY KeyZ \
Digit0 Digit1 Digit2 Digit3 Digit4 Digit5 Digit6 Digit7 Digit8 Digit9 Numpad0 Numpad1 Numpad2 Numpad3 Numpad4 Numpad5 Numpad6 Numpad7 Numpad8 Numpad9 \
F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Space Enter Escape Tab Backspace ArrowUp ArrowDown ArrowLeft ArrowRight ShiftLeft ShiftRight ControlLeft ControlRight AltLeft AltRight MetaLeft MetaRight \
Minus Equal BracketLeft BracketRight Backslash Semicolon Quote Backquote Comma Period Slash CapsLock Insert Delete Home End PageUp PageDown NumpadAdd NumpadSubtract NumpadMultiply NumpadDivide NumpadDecimal NumpadEnter";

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
}

thread_local! {
    static S: RefCell<State> = RefCell::new(State::default());
}

/// The end of the run or a restart.
pub fn reset() {
    S.with(|s| *s.borrow_mut() = State::default());
}

/// The window lost the focus.
pub fn blur() {
    if !mutant("controls-blur-kept") {
        S.with(|s| {
            let s = &mut *s.borrow_mut();
            (s.down, s.held, s.raw) = ([0; 8], 0, 0);
        });
    }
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
            if let Some(i) = bit(&e.code.to_string()) {
                S.with(|s| {
                    let s = &mut *s.borrow_mut();
                    if !e.is_auto_repeating {
                        s.pressed[i / 32] |= 1 << (i % 32);
                    }
                    s.down[i / 32] |= 1 << (i % 32);
                });
            }
        }
        UiEvent::KeyUp(e) => {
            if let Some(i) = bit(&e.code.to_string()) {
                S.with(|s| s.borrow_mut().down[i / 32] &= !(1 << (i % 32)));
            }
        }
        UiEvent::PointerDown(e) | UiEvent::PointerUp(e) | UiEvent::PointerMove(e) => pointer(e, matches!(ev, UiEvent::PointerUp(_))),
        UiEvent::PointerLeave(_) => S.with(|s| s.borrow_mut().seen = false),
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

fn pointer(p: &BlitzPointerEvent, up: bool) {
    if !p.is_primary {
        return;
    }
    let locked = crate::pointer::locked().is_some();
    let raw = locked.then(crate::pointer::movement).flatten().filter(|_| !mutant("controls-no-raw-motion"));
    let buttons = u32::from(p.buttons.bits()) & 7;
    let (x, y) = (p.coords.client_x, p.coords.client_y);
    let fresh = S.with(|s| buttons & !s.borrow().raw);
    let counts = fresh != 0 && (locked || mutant("controls-button-anywhere") || on_surface(x, y));
    S.with(|s| {
        let s = &mut *s.borrow_mut();
        if locked {
            if let Some((dx, dy)) = raw {
                s.delta = (s.delta.0 + dx as f32, s.delta.1 + dy as f32);
            }
        } else {
            if let Some((lx, ly)) = s.at.filter(|_| s.seen) {
                s.delta = (s.delta.0 + x - lx, s.delta.1 + y - ly);
            }
            (s.at, s.seen) = (Some((x, y)), true);
        }
        s.raw = buttons;
        if counts {
            s.held |= fresh;
            s.clicked |= fresh;
        }
        s.held &= buttons;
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

/// Words 14 to 36 of `Frame.Raw.fixed`; `width`: the surface's in device pixels, `scale`: the
/// device pixels of a CSS px.
pub fn put(fixed: &mut Vec<u8>, vsync: bool, surface: &str, width: u32, height: u32, scale: f32) {
    let rect = crate::gpu_compute::find(surface)
        .filter(|_| !surface.is_empty())
        .and_then(|(k, n)| crate::ui::win(k)?.doc.get_client_bounding_rect(n))
        .filter(|r| r.width > 0.0 && r.height > 0.0);
    let (sx, sy, left, top) = match rect {
        Some(r) => (width as f32 / r.width as f32, height as f32 / r.height as f32, r.x as f32, r.y as f32),
        None => (scale, scale, 0.0, 0.0),
    };
    let locked = crate::pointer::locked().is_some();
    S.with(|s| {
        let s = &mut *s.borrow_mut();
        let none = [0; 8];
        let pressed = if vsync { &s.pressed } else { &none };
        let (dx, dy) = if vsync { s.delta } else { (0.0, 0.0) };
        let (x, y) = s.at.map_or((0.0, 0.0), |(x, y)| ((x - left) * sx, (y - top) * sy));
        let clicked = if vsync { s.clicked } else { 0 };
        let words = s.down.iter().chain(pressed).copied().chain([x.to_bits(), y.to_bits(), dx.to_bits(), dy.to_bits(), s.held, clicked, u32::from(locked)]);
        words.for_each(|w| fixed.extend_from_slice(&w.to_le_bytes()));
        if vsync {
            if !mutant("controls-edges-kept") {
                (s.pressed, s.clicked) = ([0; 8], 0);
            }
            if !mutant("controls-delta-kept") {
                s.delta = (0.0, 0.0);
            }
        }
    });
}
