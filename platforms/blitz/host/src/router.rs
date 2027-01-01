//! The event router (docs/gpu/blitz-design.md 2.5): Blitz's `EventDriver` calls our
//! `EventHandler` for every DOM event while it holds the document; the router only
//! **records** `(block, handler, data)` for the listeners (`ON` ops) on the event's
//! chain, and the subscriptions an event feeds. Dispatch to the engine happens after
//! the driver has returned (`ui::run`), with no Blitz borrow, on the main stack.
//!
//! Data, as `runtime.js` `onEvent` builds it: the key name for key events, `"true"` /
//! `"false"` for a checkbox or radio, the field value for fields, the wire of `Input.pointer`
//! and `Input.wheel` for the pointer events, `click`, `auxclick`, `contextmenu` and `wheel`
//! (EV3, `pointer.rs`), else `""`.
//!
//! `submit` and `change` come from Blitz with our patches (platforms/blitz/patches/blitz,
//! 0001 and 0002; the focus moves on pointerdown with 0003, so a field's `change` and
//! `blur` come before a button's `click` and `submit`, as in browsers; no `click` reaches a
//! disabled form control or what is inside it with 0022):
//!
//! - `submit` (at a form, from a submit button, or from Enter in a field: HTML's implicit
//!   submission, which clicks the form's default button, patch 0058) gets the value of the
//!   form's first text field (`runtime.js` `submitData`), and its default action (a
//!   navigation) is always prevented: a desktop app never loads a page. An empty `required`
//!   field blocks it in Blitz (0058). The `dialog` method's default action closes the form's
//!   dialog (Blitz patch 0064): it is prevented only when a handler takes the `submit`, as
//!   `runtime.js` does for every form.
//! - `change` gets the checked state of a checkbox or radio, the value of a text field.
//!
//! What the router still adds:
//!
//! - Enter in a single-line text input **outside any form** gives that input a `submit`
//!   with its own value (the DVUI `text_input` meaning, which the DVUI ports use:
//!   `el("input", [Html.on_submit(..)])`; a Blitz extension, the web has no such event).
//! - `focus` gets `"true"`, and the field's `focus` handler also runs with `"false"` when
//!   it loses the focus (the DVUI meaning the html ports rely on; the web gives the field
//!   value on focus and nothing on blur). `blur` gets the field value.
//!
//! Subscriptions fed here: `key` (document key events: `key\tcode\tflags`, the `prevent`
//! flag prevents Blitz's default from static data, so no Roc runs inside the driver) and
//! `window` (an event of that name reaching the document: the key name or `""`).
//!
//! The handler modifiers (JF4): a `|prevent` handler on the chain cancels the event's default
//! action (a checkbox toggle, a link, a submit; `runtime.js` calls `preventDefault`), and a
//! `|stop` handler is the last on the chain (as the DOM's `stopPropagation`; the
//! subscriptions still get the event, as on the web).
//!
//! A leaving block (docs/ANIMATION_DESIGN.md 4.2) is inert: an event whose chain has a node
//! with the `LEAVING` mark of the applier reaches no handler (`runtime.js` `onEvent`); the
//! subscriptions still get it.
//!
//! `BOINK_DEBUG_EVENTS=1` prints every DOM event Blitz hands the router, with its chain.

use blitz_dom::{BaseDocument, Document, EventHandler, NodeId, local_name};
use blitz_traits::events::{BlitzKeyEvent, DomEvent, DomEventData, EventState};
use keyboard_types::{Key, Modifiers, NamedKey};
use std::collections::HashMap;

use crate::blitzview::{LEAVING, Listener};
use crate::fields::Edit;

/// The file inputs (`<input type=file>`) a `click` reached while the driver ran: `ui::deliver`
/// opens their file chooser after it returned (`store::pick`). Blitz's own file input (its
/// cargo feature `file-input`) is off: it would block the main thread in a modal dialog.
static FILE_CLICKS: std::sync::Mutex<Vec<NodeId>> = std::sync::Mutex::new(Vec::new());

/// The file inputs clicked since the last call.
pub fn take_file_clicks() -> Vec<NodeId> {
    std::mem::take(&mut *FILE_CLICKS.lock().unwrap_or_else(|e| e.into_inner()))
}

/// `<input type=file>`.
pub fn is_file_input(d: &BaseDocument, n: NodeId) -> bool {
    d.get_node(n).and_then(|x| x.element_data()).is_some_and(|e| &*e.name.local == "input" && e.attr(local_name!("type")).is_some_and(|t| t.eq_ignore_ascii_case("file")))
}

/// A recorded event: a handler to dispatch, a subscription to fire, or an edit of a field.
/// `answers`: the field (window, node) whose edit an `input` or `change` handler answers for
/// its undo history (`ui::run`); `at`: the element whose listener the handler is (rule B: a
/// handler of the field itself answers its edit, `fields.rs`).
#[derive(Clone, Debug, PartialEq)]
pub enum Pending {
    Dispatch { event: String, block: u64, handler: u32, data: String, answers: Option<(usize, NodeId)>, at: Option<NodeId> },
    Fire { kind: String, block: u64, sub: u32, data: String },
    /// The user edited a field of the batch's window (an `input` or `change` event, the toggle
    /// of a `details`): nothing to dispatch; `ui::run` shows the model's value in it after the
    /// batch when a handler of the field ran.
    Edited(Edit),
    /// The router's port has events to deliver (`nav::take_events`): a link or a gesture made
    /// them while Blitz handled the input, with no Roc run (`ui::run` delivers them).
    Nav,
}

pub struct Router<'a> {
    /// The window of the document.
    pub win: usize,
    pub listeners: &'a HashMap<NodeId, Vec<Listener>>,
    /// Live subscriptions: (block, index) -> (kind, arg).
    pub subs: &'a HashMap<(u64, u32), (String, String)>,
    pub out: &'a mut Vec<Pending>,
    /// G4: the click handlers of a toggle's click, held until its `change` (`held_for`, the
    /// checkbox or radio button), else until the end of the UI event (`Drop`).
    held: Vec<Pending>,
    held_for: Option<NodeId>,
    /// The spec gate's host mutant `change-before-input`: a toggle's `input` handlers held.
    late_input: Vec<Pending>,
}

impl<'a> Router<'a> {
    pub fn new(win: usize, listeners: &'a HashMap<NodeId, Vec<Listener>>, subs: &'a HashMap<(u64, u32), (String, String)>, out: &'a mut Vec<Pending>) -> Self {
        Router { win, listeners, subs, out, held: Vec::new(), held_for: None, late_input: Vec::new() }
    }
}

/// A click held for a `change` that did not come (a prevent that is not the app's) runs at the
/// end of its UI event.
impl Drop for Router<'_> {
    fn drop(&mut self) {
        self.out.append(&mut self.late_input);
        self.out.append(&mut self.held);
    }
}

/// The flags of a listener (`Listener`): its handler's modifiers, from the top bits of the ON
/// op's handler word (compile.zig `Handler.wire`): `|prevent` and `|stop` (JF4, bits 30 and 31),
/// `|lock`, a samples reader and `|capture` (EV3, bits 27 to 29), `|outside` (bit 26).
pub const PREVENT: u8 = 1;
pub const STOP: u8 = 2;
pub const LOCK: u8 = 4;
pub const SAMPLES: u8 = 8;
pub const CAPTURE: u8 = 16;
pub const OUTSIDE: u8 = 32;

/// The listener flags of an ON op's handler word.
pub fn listener_flags(word: u32) -> u8 {
    (word >> 30) as u8 | (((word >> 27) & 7) as u8) << 2 | (((word >> 26) & 1) as u8) << 5
}

const TEXT_TYPES: [&str; 13] = ["text", "search", "email", "url", "tel", "password", "number", "date", "month", "week", "time", "datetime-local", "color"];

fn is_check(d: &BaseDocument, n: NodeId) -> bool {
    d.get_node(n).unwrap().element_data().is_some_and(|e| &*e.name.local == "input" && matches!(e.attr(local_name!("type")), Some("checkbox" | "radio")))
}

/// The value of a field: the editor's text for a text input (without an IME preedit in
/// progress: the composition is not the value until it is committed), a range's value as
/// HTML sanitizes its `value` attribute (Blitz patch 0063: clamped, on a step, the middle
/// with none), a select's selected option's value, else its `value` attribute.
pub fn value_of(d: &BaseDocument, n: NodeId) -> String {
    let Some(e) = d.get_node(n).unwrap().element_data() else { return String::new() };
    if let Some(t) = e.text_input_data() {
        return t.editor.text().to_string();
    }
    // A select's value: its selected option's (Blitz patch 0065)
    if let Some(value) = d.select_value(n).filter(|_| !crate::store::mutant("select-value-attribute")) {
        return value;
    }
    // The spec gate's mutant: a range's raw `value` attribute.
    if let Some(range) = e.range_input().filter(|_| !crate::store::mutant("range-raw-value")) {
        return blitz_dom::format_range_value(range.value);
    }
    e.attr(local_name!("value")).unwrap_or("").to_string()
}

/// The edit of field `n` that an `input` or `change` event with `data` reports, with the
/// selection it left in a text field.
fn edit(d: &BaseDocument, n: NodeId, data: &str) -> Edit {
    let sel = d.get_node(n).and_then(|x| x.element_data()).and_then(|e| e.text_input_data()).map(crate::fields::selection);
    Edit { node: n, data: data.to_string(), sel }
}

/// The `details` whose first `summary` is on a click's chain (Blitz toggles its `open` as the
/// click's default action), if any.
fn toggled_details(d: &BaseDocument, chain: &[NodeId]) -> Option<NodeId> {
    let is = |n: NodeId, tag: &str| d.get_node(n).and_then(|x| x.element_data()).is_some_and(|e| &*e.name.local == tag);
    chain.windows(2).find_map(|w| {
        let (s, det) = (w[0], w[1]);
        let first = d.get_node(det)?.children.iter().copied().find(|&c| is(c, "summary"));
        (is(s, "summary") && is(det, "details") && first == Some(s)).then_some(det)
    })
}

/// The data of a non-key event at `target` (`runtime.js`): checked state, field value, or "".
fn target_data(d: &BaseDocument, target: NodeId) -> String {
    let Some(e) = d.get_node(target).unwrap().element_data() else { return String::new() };
    if is_check(d, target) {
        return e.checkbox_input_checked().unwrap_or(false).to_string();
    }
    if e.text_input_data().is_some() || matches!(&*e.name.local, "input" | "textarea" | "button" | "select" | "option" | "output" | "data") {
        return value_of(d, target);
    }
    String::new()
}

/// The checkbox or radio button whose value a click on `chain` (nearest first) changes: the
/// target itself, or the control of a `label` on the way up (G4, G6); none for a radio
/// button already selected (its click changes nothing).
fn toggle_of(d: &BaseDocument, chain: &[NodeId]) -> Option<NodeId> {
    let first = *chain.first()?;
    let t = if is_check(d, first) {
        first
    } else {
        let label = chain.iter().copied().find(|&n| d.get_node(n).and_then(|x| x.element_data()).is_some_and(|e| &*e.name.local == "label"))?;
        d.label_bound_input_element(label).map(|x| x.id).filter(|&c| is_check(d, c))?
    };
    let e = d.get_node(t)?.element_data()?;
    let radio = e.attr(local_name!("type")) == Some("radio");
    (!(radio && e.checkbox_input_checked() == Some(true))).then_some(t)
}

/// The nearest `form` at or above `n`.
fn form_of(d: &BaseDocument, n: NodeId) -> Option<NodeId> {
    let mut at = Some(n);
    while let Some(id) = at {
        if d.get_node(id).unwrap().element_data().is_some_and(|e| &*e.name.local == "form") {
            return Some(id);
        }
        at = d.get_node(id).unwrap().parent;
    }
    None
}

/// The value of the first text field of a form ("" when it has none).
fn submit_data(d: &BaseDocument, form: NodeId) -> String {
    fn walk(d: &BaseDocument, n: NodeId) -> Option<String> {
        for &c in d.get_node(n).unwrap().children.iter() {
            if let Some(e) = d.get_node(c).unwrap().element_data() {
                let text_input = &*e.name.local == "input" && e.attr(local_name!("type")).is_none_or(|t| TEXT_TYPES.contains(&t));
                if &*e.name.local == "textarea" || text_input {
                    return Some(value_of(d, c));
                }
            }
            if let Some(v) = walk(d, c) {
                return Some(v);
            }
        }
        None
    }
    walk(d, form).unwrap_or_default()
}

/// The key name (`KeyboardEvent.key`).
pub fn key_name(k: &BlitzKeyEvent) -> String {
    k.key.to_string()
}

/// The Latin blocks at or above U+0370 (Unicode Blocks.txt); below it every letter is Latin or IPA.
fn latin(c: u32) -> bool {
    matches!(c, 0x1E00..=0x1EFF | 0x2C60..=0x2C7F | 0xA720..=0xA7FF | 0xAB30..=0xAB6F | 0xFF00..=0xFFEF | 0x10780..=0x107BF | 0x1DF00..=0x1DFFF)
}

/// The event data of a key event, the wire KE1, as `runtime.js` `keyData`: key, a tab, code, a
/// tab, one flag byte '@' plus the bits 1 primary, 2 shift, 4 alt, 8 secondary, 16 repeat
/// (`Html.key_data`). The key rule: the platform map (Command is primary on macOS, Control
/// elsewhere); AltGraph (off macOS) clears primary and alt; while primary or secondary is
/// down, a non-Latin letter on a letter key gives the US letter of `code`, the digit row with
/// Shift up gives its digit, and a Latin letter is lower case. Otherwise `key` is the W3C value.
pub fn key_data(k: &BlitzKeyEvent) -> String {
    let m = k.modifiers;
    let apple = cfg!(target_os = "macos");
    let altgraph = !apple && m.contains(Modifiers::ALT_GRAPH) && !crate::store::mutant("key-altgraph-kept");
    let (ctrl, meta, shift) = (m.contains(Modifiers::CONTROL), m.contains(Modifiers::META), m.contains(Modifiers::SHIFT));
    let primary = !altgraph && if apple { meta } else { ctrl };
    let secondary = if apple { ctrl } else { meta };
    let alt = !altgraph && m.contains(Modifiers::ALT);
    let code = k.code.to_string();
    let mut key = k.key.to_string();
    if primary || secondary {
        let mut it = key.chars();
        let one = match (it.next(), it.next()) {
            (Some(c), None) => Some(c),
            _ => None,
        };
        let letter = code.strip_prefix("Key").filter(|l| l.len() == 1 && l.as_bytes()[0].is_ascii_uppercase() && !crate::store::mutant("key-latin-kept"));
        let digit = code.strip_prefix("Digit").filter(|d| d.len() == 1 && d.as_bytes()[0].is_ascii_digit() && !crate::store::mutant("key-digit-kept"));
        if let Some(l) = letter.filter(|_| one.is_some_and(|c| c as u32 >= 0x370 && !latin(c as u32))) {
            key = l.to_ascii_lowercase();
        } else if let (false, Some(d)) = (shift, digit) {
            key = d.to_string();
        } else if let Some(c) = one.filter(|c| (*c as u32) < 0x370) {
            let mut l = c.to_lowercase();
            if let (Some(x), None) = (l.next(), l.next()) {
                key = x.to_string();
            }
        }
    }
    let flags = primary as u8 | (shift as u8) << 1 | (alt as u8) << 2 | (secondary as u8) << 3 | (k.is_auto_repeating as u8) << 4;
    format!("{key}\t{code}\t{}", (64 + flags) as char)
}

impl Router<'_> {
    /// Record the handlers for `event` on `chain` (nearest first) with `data`.
    fn dispatch(&mut self, chain: &[NodeId], event: &str, data: &str, st: &mut EventState) {
        self.record(chain, event, data, None, st);
    }

    /// `dispatch` of an `input` or `change` event: its handlers answer the edit of the text
    /// field `target`, the event's own or one under theirs (Blitz patch 0056).
    fn answer(&mut self, chain: &[NodeId], event: &str, data: &str, target: NodeId, st: &mut EventState) {
        self.record(chain, event, data, Some((self.win, target)), st);
    }

    /// The handler modifiers (JF4), from the listener's flags (static, so they act while the
    /// driver runs, before the engine does): a `|prevent` handler cancels the event's default
    /// action (`st.prevent_default()`: Blitz runs a click's toggle, link and submit after the
    /// handlers, when not canceled), and a `|stop` handler is the last on the chain.
    fn record(&mut self, chain: &[NodeId], event: &str, data: &str, answers: Option<(usize, NodeId)>, st: &mut EventState) {
        self.record_by(chain, event, &|_, _| data.to_string(), answers, st);
    }

    /// `record` with the data of each listener: `data(node, flags)` (a pointer event's `local`
    /// is in its own element's box, its samples only for a handler that reads them).
    fn record_by(&mut self, chain: &[NodeId], event: &str, data: &dyn Fn(NodeId, u8) -> String, answers: Option<(usize, NodeId)>, st: &mut EventState) {
        for n in chain {
            let Some(ls) = self.listeners.get(n) else { continue };
            let Some(&(_, b, h, flags)) = ls.iter().find(|(e, ..)| e == event) else { continue };
            // A `|outside` handler runs for the events elsewhere only (`record_outside`).
            if flags & OUTSIDE != 0 {
                continue;
            }
            self.out.push(Pending::Dispatch { event: event.to_string(), block: b, handler: h, data: data(*n, flags), answers, at: Some(*n) });
            // The spec gate's host mutant `click-prevent-ignored`: a `|prevent` click handler that
            // lets the toggle happen all the same.
            if flags & PREVENT != 0 && !crate::store::mutant("modifier-prevent-dropped") && !(event == "click" && crate::store::mutant("click-prevent-ignored")) {
                st.prevent_default();
            }
            if flags & STOP != 0 && !crate::store::mutant("modifier-stop-dropped") {
                break;
            }
        }
    }

    /// The nearest node on `chain` whose `event` handler has `flag` (`|capture`, `|lock`).
    fn flagged(&self, chain: &[NodeId], event: &str, flag: u8) -> Option<NodeId> {
        chain.iter().copied().find(|n| self.listeners.get(n).is_some_and(|ls| ls.iter().any(|(e, _, _, f)| e == event && f & flag != 0)))
    }

    /// Record a pointer event's handlers on `chain` with the wire of `ev`.
    fn record_pointer(&mut self, d: &BaseDocument, chain: &[NodeId], event: &str, ev: &crate::pointer::Ev, st: &mut EventState) {
        self.record_by(chain, event, &|n, f| ev.data(d, n, f & SAMPLES != 0), None, st);
    }

    /// The `|outside` handlers of `event` (`pointerdown`, `click`): those of the elements that
    /// are not on `chain`. They run before the chain's own, as the web's capture listener on
    /// `document`. An element of a leaving block is inert.
    fn record_outside(&mut self, d: &BaseDocument, chain: &[NodeId], event: &str, ev: &crate::pointer::Ev, st: &mut EventState) {
        let hits = outside_listeners(self.listeners, chain, event);
        for (n, block, handler, flags) in hits {
            let leaving = d.node_chain(n).iter().any(|x| self.listeners.get(x).is_some_and(|ls| ls.iter().any(|(e, ..)| e == LEAVING)));
            if leaving || !d.get_node(n).is_some_and(|x| x.flags.is_in_document()) {
                continue;
            }
            self.out.push(Pending::Dispatch { event: event.to_string(), block, handler, data: ev.data(d, n, flags & SAMPLES != 0), answers: None, at: Some(n) });
            if flags & PREVENT != 0 {
                st.prevent_default();
            }
        }
    }

    /// The hover chain of the mouse or a pen moves to `chain` (EV3, `onhover`): `hover` false to
    /// each element it left, innermost first, then true to each it entered, outermost first;
    /// it does not bubble.
    pub fn hover(&mut self, d: &BaseDocument, chain: &[NodeId], st: &mut EventState) {
        let (left, entered) = crate::pointer::hover_to(d, self.win, chain);
        for n in left {
            self.record(&[n], "hover", "false", None, st);
        }
        for n in entered {
            self.record(&[n], "hover", "true", None, st);
        }
    }

    /// `pointerdown`, `pointermove`, `pointerup`, `pointercancel` (EV3, ev-events 6.3): the wire
    /// of `Input.pointer`; the hover chain; capture and lock send the moves, the up and the
    /// cancel to their node; a press of the secondary button gives `contextmenu` (as Chromium
    /// on Linux and the native runner: down, menu, up, auxclick), the up of a button other than
    /// the main one on the node it went down on `auxclick`; the up of a long press is no tap.
    fn pointer(&mut self, d: &BaseDocument, chain: &[NodeId], target: NodeId, name: &str, p: &blitz_traits::events::BlitzPointerEvent, st: &mut EventState) {
        use crate::pointer as ptr;
        use blitz_traits::events::MouseEventButton;
        let id = ptr::pointer_id(p);
        let finger = p.is_finger();
        // A finger has no hover (the spec gate's host mutant `hover-finger-kept` gives it one).
        if !finger || crate::store::mutant("hover-finger-kept") {
            self.hover(d, chain, st);
        }
        let locked = ptr::locked().filter(|(w, _)| *w == self.win && !finger).map(|(_, n)| n);
        // The spec gate's host mutant `capture-not-retargeted`: the moves go where the pointer is.
        let routed = if name == "pointerdown" || crate::store::mutant("capture-not-retargeted") { None } else { ptr::captured(d, self.win, id) };
        let routed = routed.or(locked.filter(|_| name != "pointerdown"));
        let own: Vec<NodeId>;
        let chain: &[NodeId] = match routed {
            Some(n) => {
                own = d.node_chain(n);
                &own
            }
            None => chain,
        };
        match name {
            "pointerdown" => {
                ptr::note_down(self.win, target, p);
                let ev = ptr::event(p, ptr::button_b(p.button), 0, false, false);
                self.record_outside(d, chain, name, &ev, st);
                self.record_pointer(d, chain, name, &ev, st);
                if let Some(n) = self.flagged(chain, name, CAPTURE) {
                    ptr::set_capture(id, self.win, n);
                }
                if let Some(n) = self.flagged(chain, name, LOCK).filter(|_| ptr::locked().is_none()) {
                    ptr::lock(self.win, n);
                    self.record(&[n], "lock", "true", None, st);
                }
                if p.button == MouseEventButton::Secondary {
                    let menu = ptr::Ev { b: 3, bs: 0, p: 0.0, ..ev };
                    self.record_pointer(d, chain, "contextmenu", &menu, st);
                }
            }
            "pointermove" => {
                if finger {
                    ptr::moved(id, p.coords.client_x, p.coords.client_y);
                }
                let ev = ptr::event(p, 0, 0, false, true);
                self.record_pointer(d, chain, name, &ev, st);
            }
            "pointerup" => {
                let ev = ptr::event(p, ptr::button_b(p.button), 0, false, false);
                self.record_pointer(d, chain, name, &ev, st);
                let down = ptr::down_node(id);
                if ptr::end_down(id) {
                    // A long press gave the menu: its up is no tap (Blitz clicks for a finger
                    // only when the up is not canceled).
                    st.prevent_default();
                }
                ptr::end_capture(id);
                if p.button != MouseEventButton::Main && (routed.is_some() || down == Some(target)) {
                    let aux = ptr::Ev { bs: 0, p: 0.0, cl: 1, ..ev };
                    self.record_pointer(d, chain, "auxclick", &aux, st);
                }
            }
            _ => {
                let ev = ptr::event(p, 0, 0, false, false);
                self.record_pointer(d, chain, name, &ev, st);
                ptr::end_down(id);
                ptr::end_capture(id);
                ptr::take_released();
            }
        }
    }

    /// A `click` (EV3): the wire of `Input.pointer` (`e.clicks`; a click of the keyboard is kind
    /// Keyboard at the centre of its element), at the node that captured the pointer when its
    /// up released it. G4: the click handlers of a toggle (a checkbox, a radio button, or one
    /// through its label) run after its `input` and `change` handlers when one listens on its
    /// way up and no `|prevent` handler canceled it; G6: a click on a label is one click (Blitz
    /// toggles the label's control with no click of its own).
    fn click(&mut self, d: &BaseDocument, chain: &[NodeId], target: NodeId, p: &blitz_traits::events::BlitzPointerEvent, st: &mut EventState) {
        use crate::pointer as ptr;
        let keyboard = ptr::key_input();
        let released = if keyboard { None } else { ptr::take_released().filter(|&n| n != target && d.get_node(n).is_some_and(|x| x.flags.is_in_document())) };
        let own: Vec<NodeId>;
        let chain: &[NodeId] = match released {
            Some(n) => {
                own = d.node_chain(n);
                &own
            }
            None => chain,
        };
        let mut ev = ptr::event(p, 1, if keyboard { 1 } else { ptr::clicks() }, keyboard, false);
        ev.bs = 0;
        ev.p = 0.0;
        if keyboard {
            if let Some(r) = d.get_client_bounding_rect(target) {
                ev.x = r.x + r.width / 2.0;
                ev.y = r.y + r.height / 2.0;
            }
        }
        // Before `n0`: they are not the toggle's own handlers, so a `change` does not hold them.
        self.record_outside(d, chain, "click", &ev, st);
        let n0 = self.out.len();
        self.record_pointer(d, chain, "click", &ev, st);
        let toggle = toggle_of(d, chain);
        // The spec gate's host mutant `label-click-twice`: the label's click reaches the handlers
        // again as its control's.
        if let Some(t) = toggle.filter(|&t| t != target && crate::store::mutant("label-click-twice")) {
            let up = d.node_chain(t);
            self.record_pointer(d, &up, "click", &ev, st);
        }
        // The spec gate's host mutant `click-before-change`: no click held.
        if st.is_cancelled() || crate::store::mutant("click-before-change") {
            return;
        }
        let Some(t) = toggle else { return };
        let listens = d.node_chain(t).iter().any(|n| self.listeners.get(n).is_some_and(|ls| ls.iter().any(|(e, ..)| e == "input" || e == "change")));
        if listens {
            let mut held = self.out.split_off(n0);
            self.held.append(&mut held);
            self.held_for = Some(t);
        }
    }

    /// Fire the subscriptions of `kind` whose arg is `name` (`window`).
    fn fire_window(&mut self, name: &str, data: &str) {
        fire_window_subs(self.subs, self.out, name, data);
    }

    /// The shortcut subscriptions (`<boink:key event="shortcut">`) for a key press; true when a
    /// shortcut matched, so the default action is prevented. `typing`: a text field or an
    /// editable element has the focus.
    fn shortcut_subs(&mut self, k: &BlitzKeyEvent, typing: bool) -> bool {
        let data = key_data(k);
        let mut hits: Vec<(u64, u32, String)> = Vec::new();
        let mut matched = false;
        for (&(b, i), (kind, arg)) in self.subs.iter() {
            if kind != "key" {
                continue;
            }
            // `shortcut\nREPEAT\nKEYS...`, each shortcut in canonical form.
            let mut parts = arg.split('\n');
            if parts.next() != Some("shortcut") {
                continue;
            }
            let repeat = parts.next() == Some("1");
            let Some(keys) = parts.find(|keys| shortcut_matches(keys, &data) && !(typing && is_plain(keys))) else { continue };
            matched = true;
            if repeat || !k.is_auto_repeating {
                hits.push((b, i, keys.to_string()));
            }
        }
        hits.sort();
        for (b, i, keys) in hits {
            self.out.push(Pending::Fire { kind: "key".into(), block: b, sub: i, data: keys });
        }
        matched
    }

    /// The `key` subscriptions for a key event; true when one of them prevents the default.
    fn key_subs(&mut self, name: &str, k: &BlitzKeyEvent) -> bool {
        let data = key_data(k);
        let key = data.split('\t').next().unwrap_or_default().to_string();
        let mut prevent = false;
        let mut hits: Vec<(u64, u32)> = Vec::new();
        for (&(b, i), (kind, arg)) in self.subs.iter() {
            if kind != "key" {
                continue;
            }
            let mut parts = arg.split('\n');
            let (Some(ev), Some(p)) = (parts.next(), parts.next()) else { continue };
            let keys: Vec<&str> = parts.collect();
            if ev == name && (keys.is_empty() || keys.contains(&key.as_str())) {
                hits.push((b, i));
                prevent |= p == "1";
            }
        }
        hits.sort();
        for (b, i) in hits {
            self.out.push(Pending::Fire { kind: "key".into(), block: b, sub: i, data: data.clone() });
        }
        prevent
    }
}

/// The `|outside` listeners of `event` on elements that are not on `chain`, in the order of
/// their handlers: (node, block, handler, flags).
fn outside_listeners(listeners: &HashMap<NodeId, Vec<Listener>>, chain: &[NodeId], event: &str) -> Vec<(NodeId, u64, u32, u8)> {
    let mut hits: Vec<(NodeId, u64, u32, u8)> = listeners
        .iter()
        .filter(|(n, _)| !chain.contains(n))
        .filter_map(|(&n, ls)| ls.iter().find(|(e, _, _, f)| e == event && f & OUTSIDE != 0).map(|&(_, b, h, f)| (n, b, h, f)))
        .collect();
    hits.sort_by_key(|&(n, b, h, _)| (b, h, n));
    hits
}

/// Whether the canonical shortcut `keys` (`mod+shift+k`, zig/boink/src/shortcut.zig) is the
/// key of `data`, the wire of `key_data`. `mod` is the primary modifier; `ctrl` and `cmd`
/// are primary or secondary by the platform. The modifiers must match exactly.
fn shortcut_matches(keys: &str, data: &str) -> bool {
    let mut fields = data.split('\t');
    let (Some(key), Some(code), Some(flags)) = (fields.next(), fields.next(), fields.next().and_then(|f| f.bytes().next())) else { return false };
    let flags = flags.wrapping_sub(64);
    let apple = cfg!(target_os = "macos");
    let mut parts: Vec<&str> = keys.split('+').collect();
    let Some(want) = parts.pop() else { return false };
    let has = |m: &str| parts.contains(&m);
    let primary = has("mod") || has(if apple { "cmd" } else { "ctrl" });
    let secondary = has(if apple { "ctrl" } else { "cmd" });
    let modifiers = primary as u8 | (has("shift") as u8) << 1 | (has("alt") as u8) << 2 | (secondary as u8) << 3;
    // Bit 16 is the repeat.
    if flags & 15 != modifiers {
        return false;
    }
    key_word(key, code, has("alt")) == want
}

/// The key of a key event as shortcut.zig names it (`runtime.js` `keyWord`): a Latin letter by
/// the key it types; a digit, space and punctuation by `code`, so on every layout.
fn key_word(key: &str, code: &str, alt: bool) -> String {
    if let [l] = key.as_bytes() {
        if l.is_ascii_alphabetic() {
            return key.to_ascii_lowercase();
        }
    }
    if let Some(digit) = code.strip_prefix("Digit").filter(|d| d.len() == 1) {
        return digit.to_string();
    }
    let by_code = match code {
        "Space" => Some("space"),
        "Minus" => Some("minus"),
        "Equal" => Some("equal"),
        "Comma" => Some("comma"),
        "Period" => Some("period"),
        "Slash" => Some("slash"),
        "Semicolon" => Some("semicolon"),
        "Quote" => Some("quote"),
        "Backquote" => Some("backquote"),
        "Backslash" => Some("backslash"),
        "BracketLeft" => Some("bracket_left"),
        "BracketRight" => Some("bracket_right"),
        _ => None,
    };
    if let Some(word) = by_code {
        return word.to_string();
    }
    // Alt (Option on a Mac) types another character: the letter is that of `code`.
    if let Some(letter) = code.strip_prefix("Key").filter(|l| alt && l.len() == 1) {
        return letter.to_ascii_lowercase();
    }
    // The W3C name: `ArrowUp` is `up`, `PageDown` is `page_down`, `Escape` is `escape`.
    let name = key.strip_prefix("Arrow").unwrap_or(key);
    match name {
        "PageUp" => "page_up".to_string(),
        "PageDown" => "page_down".to_string(),
        _ => name.to_ascii_lowercase(),
    }
}

/// A shortcut with no `mod`, `ctrl`, `cmd` or `alt`: what a text field types or moves by.
fn is_plain(keys: &str) -> bool {
    !keys.split('+').any(|m| matches!(m, "mod" | "ctrl" | "cmd" | "alt"))
}

/// Whether the focused node takes typed text: a text field, a text area or an editable element.
fn takes_text(d: &BaseDocument, n: NodeId) -> bool {
    let Some(e) = d.get_node(n).and_then(|x| x.element_data()) else { return false };
    e.text_input_data().is_some() || e.attrs().iter().any(|a| &*a.name.local == "contenteditable" && !a.value.eq_ignore_ascii_case("false"))
}

/// The event data of a transition or animation event: "opacity", "fadein ::before".
fn anim_data(name: &str, pseudo: &str) -> String {
    if pseudo.is_empty() { name.to_string() } else { format!("{name} {pseudo}") }
}

/// Fire the `window` subscriptions for `name` (sorted, so the order is stable).
pub fn fire_window_subs(subs: &HashMap<(u64, u32), (String, String)>, out: &mut Vec<Pending>, name: &str, data: &str) {
    let mut hits: Vec<(u64, u32)> = subs.iter().filter(|(_, (k, a))| k == "window" && a == name).map(|(&k, _)| k).collect();
    hits.sort();
    for (b, i) in hits {
        out.push(Pending::Fire { kind: "window".into(), block: b, sub: i, data: data.to_string() });
    }
}

/// Fire the `port` subscriptions of the router (`boink.nav`) with the event text `data`, in a
/// stable order (RT5).
pub fn fire_nav_subs(subs: &HashMap<(u64, u32), (String, String)>, out: &mut Vec<Pending>, data: &str) {
    let mut hits: Vec<(u64, u32)> = subs.iter().filter(|(_, (k, a))| k == "port" && a == "boink.nav").map(|(&k, _)| k).collect();
    hits.sort();
    for (b, i) in hits {
        out.push(Pending::Fire { kind: "port".into(), block: b, sub: i, data: data.to_string() });
    }
}

/// Whether a click on a link is one the app takes as a navigation (RT5): the main button with no
/// modifier key, on an `<a>` with no `target` other than `_self`, no `download` and no
/// `rel=external` (the rules of `router.js`). The nearest `<a href>` of the chain; true with none.
fn plain_link_click(d: &BaseDocument, chain: &[NodeId], p: &blitz_traits::events::BlitzPointerEvent) -> bool {
    use blitz_traits::events::MouseEventButton;
    let Some(a) = chain.iter().find(|n| d.get_node(**n).and_then(|x| x.element_data()).is_some_and(|e| &*e.name.local == "a" && e.attr(local_name!("href")).is_some())) else { return true };
    let e = d.get_node(*a).unwrap().element_data().unwrap();
    let target_ok = e.attr(local_name!("target")).is_none_or(|t| t.is_empty() || t.eq_ignore_ascii_case("_self"));
    let external = e.attr(local_name!("rel")).is_some_and(|r| r.split_whitespace().any(|w| w.eq_ignore_ascii_case("external")));
    p.button == MouseEventButton::Main && p.mods.is_empty() && target_ok && e.attr(local_name!("download")).is_none() && !external
}

/// The `href` of the first `<a href>` on the way up when it is a fragment of the page (`#id`).
fn fragment_href(d: &BaseDocument, chain: &[NodeId]) -> Option<String> {
    let a = chain.iter().find_map(|n| d.get_node(*n).and_then(|x| x.element_data()).filter(|e| &*e.name.local == "a" && e.attr(local_name!("href")).is_some()))?;
    a.attr(local_name!("href")).filter(|h| h.starts_with('#')).map(str::to_string)
}

/// Fire the `storage` subscriptions whose arg is `arg` (`AREA\tKEY`: a key another window or
/// process changed; `View.persist`), in a stable order.
pub fn fire_storage_subs(subs: &HashMap<(u64, u32), (String, String)>, out: &mut Vec<Pending>, arg: &str) {
    let mut hits: Vec<(u64, u32)> = subs.iter().filter(|(_, (k, a))| k == "storage" && a == arg).map(|(&k, _)| k).collect();
    hits.sort();
    for (b, i) in hits {
        out.push(Pending::Fire { kind: "storage".into(), block: b, sub: i, data: String::new() });
    }
}

impl EventHandler for Router<'_> {
    fn handle_event(&mut self, chain: &[NodeId], event: &mut DomEvent, doc: &mut dyn Document, st: &mut EventState) {
        let guard = doc.inner();
        let d: &BaseDocument = &guard;
        let target = event.target;
        let name = event.name();
        static DEBUG: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
        if *DEBUG.get_or_init(|| std::env::var_os("BOINK_DEBUG_EVENTS").is_some()) {
            eprintln!("[router] {name} at {target:?} chain {chain:?}");
        }
        // A leaving block is inert: its events reach no handler (no listeners for this event).
        static NO_LISTENERS: std::sync::OnceLock<HashMap<NodeId, Vec<Listener>>> = std::sync::OnceLock::new();
        let listeners = self.listeners;
        if chain.iter().any(|n| listeners.get(n).is_some_and(|l| l.iter().any(|(e, ..)| e == LEAVING))) {
            self.listeners = NO_LISTENERS.get_or_init(HashMap::new);
        }
        match &event.data {
            DomEventData::KeyDown(k) | DomEventData::KeyUp(k) | DomEventData::KeyPress(k) => {
                let key = key_name(k);
                // EV3: Escape ends the pointer lock (as browsers), `lock` false to its node.
                if matches!(event.data, DomEventData::KeyDown(_)) && k.key == Key::Named(NamedKey::Escape) && !crate::store::mutant("lock-escape-kept") {
                    if let Some((_, n)) = crate::pointer::locked().filter(|(w, _)| *w == self.win) {
                        crate::pointer::unlock();
                        self.record(&[n], "lock", "false", None, st);
                    }
                }
                // The spec gate's mutant: a keydown handler's writes answer the field too.
                let answers = crate::store::mutant("undo-keydown-answers").then_some((self.win, target));
                // KE1: a key of an IME composition reaches no key handler, no key subscription and
                // no window subscription;
                // `keydown` and `keyup` handlers get the key event (`key_data`), `keypress` the key name.
                if !k.is_composing || crate::store::mutant("key-composing-kept") {
                    let data = if matches!(event.data, DomEventData::KeyPress(_)) { key.clone() } else { key_data(k) };
                    self.record(chain, name, &data, answers, st);
                    if self.key_subs(name, k) {
                        st.prevent_default();
                    }
                    if matches!(event.data, DomEventData::KeyDown(_)) && self.shortcut_subs(k, takes_text(d, target)) {
                        st.prevent_default();
                    }
                }
                // A window subscription (`<boink:window event="keydown">`) gets no key of a
                // composition either.
                if !k.is_composing || crate::store::mutant("key-composing-kept") || crate::store::mutant("key-composing-window-kept") {
                    self.fire_window(name, &key);
                }
                let single_line = d.get_node(target).unwrap().element_data().and_then(|e| e.text_input_data()).is_some_and(|t| !t.is_multiline);
                // The Blitz extension: Enter in a field outside any form submits the field.
                if matches!(event.data, DomEventData::KeyDown(_)) && k.key == Key::Named(NamedKey::Enter) && single_line && !st.is_cancelled() && form_of(d, target).is_none() {
                    let data = value_of(d, target);
                    self.dispatch(chain, "submit", &data, st);
                }
            }
            DomEventData::Input(i) => {
                let data = if is_check(d, target) { target_data(d, target) } else { i.value.clone() };
                self.out.push(Pending::Edited(edit(d, target, &data)));
                let n0 = self.out.len();
                self.answer(chain, "input", &data, target, st);
                // The spec gate's host mutant: a toggle's `change` handlers before its `input` ones (G3).
                if is_check(d, target) && crate::store::mutant("change-before-input") {
                    let mut late = self.out.split_off(n0);
                    self.late_input.append(&mut late);
                }
                self.fire_window(name, "");
            }
            DomEventData::Change(c) => {
                let data = if is_check(d, target) { target_data(d, target) } else { c.value.clone() };
                self.out.push(Pending::Edited(edit(d, target, &data)));
                self.answer(chain, "change", &data, target, st);
                self.out.append(&mut self.late_input);
                // G4: the clicks held for this toggle run now, after its `change` (R-a).
                if self.held_for == Some(target) {
                    self.held_for = None;
                    self.out.append(&mut self.held);
                }
                self.fire_window(name, "");
            }
            DomEventData::Submit(s) => {
                let data = submit_data(d, target);
                let n = self.out.len();
                self.dispatch(chain, "submit", &data, st);
                let handled = self.out.len() > n;
                self.fire_window(name, "");
                if !d.is_dialog_submission(target, s.submitter) || handled {
                    st.prevent_default();
                }
            }
            // `scroll` does not bubble; its data is "TOP HEIGHT" of the box (px), as `runtime.js`.
            DomEventData::Scroll(e) => {
                let data = format!("{} {}", e.scroll_top.max(0.0).round() as i64, e.client_height.max(0));
                self.dispatch(&[target], "scroll", &data, st);
            }
            // Pointer events (EV3): the wire of `Input.pointer` (`Router::pointer`).
            DomEventData::PointerDown(p) | DomEventData::PointerMove(p) | DomEventData::PointerUp(p) | DomEventData::PointerCancel(p) => {
                self.pointer(d, chain, target, name, p, st);
                if event.bubbles {
                    self.fire_window(name, "");
                }
            }
            // The context menu of a press of the secondary button goes at the press
            // (`Router::pointer`); Blitz's own, at the up, is not the app's.
            DomEventData::ContextMenu(_) => {}
            // The pointer left the window (no node under it any more): the hover chain empties.
            DomEventData::PointerOut(p) if !p.is_finger() && d.get_hover_node_id().is_none() => {
                self.hover(d, &[], st);
                self.dispatch(chain, name, "", st);
            }
            // The wheel (EV3): the wire of `Input.wheel`; `|prevent` stops the scroll.
            DomEventData::Wheel(w) => {
                let data = crate::pointer::wheel_data(w);
                self.dispatch(chain, "wheel", &data, st);
                self.fire_window(name, "");
            }
            // Transition and animation events (Q8g): the property or animation name, then
            // " ::before" or " ::after" when a pseudo-element runs it, as `runtime.js`.
            DomEventData::TransitionRun(e) | DomEventData::TransitionStart(e) | DomEventData::TransitionEnd(e) | DomEventData::TransitionCancel(e) => {
                self.dispatch(chain, name, &anim_data(&e.property_name, &e.pseudo_element), st);
                self.fire_window(name, "");
            }
            DomEventData::AnimationStart(e) | DomEventData::AnimationEnd(e) | DomEventData::AnimationIteration(e) | DomEventData::AnimationCancel(e) => {
                self.dispatch(chain, name, &anim_data(&e.animation_name, &e.pseudo_element), st);
                self.fire_window(name, "");
            }
            DomEventData::Focus(_) => {
                self.dispatch(&[target], "focus", "true", st);
            }
            DomEventData::Blur(_) => {
                let v = target_data(d, target);
                self.dispatch(&[target], "blur", &v, st);
                self.dispatch(&[target], "focus", "false", st);
            }
            _ => {
                if let DomEventData::Click(p) = &event.data {
                    self.click(d, chain, target, p, st);
                } else {
                    let data = target_data(d, target);
                    self.dispatch(chain, name, &data, st);
                }
                if event.bubbles {
                    self.fire_window(name, "");
                }
                // The click's rules for a link inside the app (`nav::take_plain`, `links.rs`).
                if let DomEventData::Click(p) = &event.data {
                    crate::nav::note_click(plain_link_click(d, chain, p));
                    // RT11: under a Fragment leave guard, a plain click on a fragment link is the
                    // router's push, which holds it; Blitz's own scroll to the fragment does not run.
                    if !st.is_cancelled() && crate::nav::holds_fragments() && plain_link_click(d, chain, p) {
                        if let Some(h) = fragment_href(d, chain) {
                            st.prevent_default();
                            crate::nav::push(&h, crate::ui::scroll_y());
                        }
                    }
                }
                // A click on a file input opens the file chooser (its default action).
                if name == "click" && !st.is_cancelled() && is_file_input(d, target) {
                    FILE_CLICKS.lock().unwrap_or_else(|e| e.into_inner()).push(target);
                }
                // A click on the first `summary` of a `details` toggles its `open` (HTML 4.11.1):
                // an edit of the `details`.
                if name == "click" && !st.is_cancelled() {
                    if let Some(det) = toggled_details(d, chain) {
                        self.out.push(Pending::Edited(Edit { node: det, data: String::new(), sel: None }));
                    }
                }
            }
        }
        self.listeners = listeners;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use blitz_traits::events::KeyState;
    use keyboard_types::{Code, Location};

    fn press(key: &str, code: Code, modifiers: Modifiers) -> BlitzKeyEvent {
        let key = key.parse::<NamedKey>().map_or_else(|_| Key::Character(key.into()), Key::Named);
        BlitzKeyEvent { key, code, modifiers, location: Location::Standard, is_auto_repeating: false, is_composing: false, state: KeyState::Pressed, text: None }
    }

    #[test]
    fn a_shortcut_matches_its_modifiers_exactly_and_its_key_by_the_layout_rule() {
        let (ctrl, meta, shift, alt) = (Modifiers::CONTROL, Modifiers::META, Modifiers::SHIFT, Modifiers::ALT);
        let (primary, secondary) = if cfg!(target_os = "macos") { (meta, ctrl) } else { (ctrl, meta) };
        let cases = [
            ("mod+k", "k", Code::KeyK, primary, true),
            ("mod+k", "K", Code::KeyK, primary | shift, false),
            ("mod+k", "k", Code::KeyK, Modifiers::empty(), false),
            ("mod+k", "k", Code::KeyK, primary | alt, false),
            ("mod+k", "k", Code::KeyK, secondary, false),
            ("mod+shift+p", "P", Code::KeyP, primary | shift, true),
            ("cmd+k", "k", Code::KeyK, meta, true),
            ("ctrl+k", "k", Code::KeyK, ctrl, true),
            // A letter is the layout's (AZERTY `a` is on KeyQ); a non-Latin one is the US letter.
            ("mod+a", "a", Code::KeyQ, primary, true),
            ("mod+q", "a", Code::KeyQ, primary, false),
            ("mod+s", "ы", Code::KeyS, primary, true),
            ("alt+k", "˚", Code::KeyK, alt, true),
            // A dead key of Option on a Mac.
            ("alt+e", "Dead", Code::KeyE, alt, true),
            ("k", "л", Code::KeyK, Modifiers::empty(), false),
            // Digits and punctuation go by `code`, on every layout.
            ("mod+1", "&", Code::Digit1, primary, true),
            ("mod+shift+1", "!", Code::Digit1, primary | shift, true),
            ("mod+minus", "ß", Code::Minus, primary, true),
            ("mod+bracket_left", "ü", Code::BracketLeft, primary, true),
            ("mod+slash", "/", Code::Minus, primary, false),
            // AZERTY: the key at `Semicolon` types `m`, which is what matches.
            ("mod+m", "m", Code::Semicolon, primary, true),
            ("mod+semicolon", "m", Code::Semicolon, primary, false),
            ("escape", "Escape", Code::Escape, Modifiers::empty(), true),
            ("shift+tab", "Tab", Code::Tab, shift, true),
            ("space", " ", Code::Space, Modifiers::empty(), true),
            ("page_down", "PageDown", Code::PageDown, Modifiers::empty(), true),
            ("up", "ArrowUp", Code::ArrowUp, Modifiers::empty(), true),
            ("f5", "F5", Code::F5, Modifiers::empty(), true),
            ("f1", "F11", Code::F11, Modifiers::empty(), false),
        ];
        for (keys, key, code, mods, want) in cases {
            let data = key_data(&press(key, code, mods));
            assert_eq!(shortcut_matches(keys, &data), want, "{keys} on {data:?}");
        }
    }

    fn fired(arg: &str, k: &BlitzKeyEvent, typing: bool) -> (bool, Vec<String>) {
        let listeners = HashMap::new();
        let subs = HashMap::from([((1, 0), ("key".to_string(), arg.to_string()))]);
        let mut out = Vec::new();
        let matched = Router::new(0, &listeners, &subs, &mut out).shortcut_subs(k, typing);
        let data = out.into_iter().map(|p| if let Pending::Fire { data, .. } = p { data } else { panic!("not a fire") }).collect();
        (matched, data)
    }

    #[test]
    fn a_shortcut_subscription_gets_the_shortcut_and_takes_repeats_and_typing_into_account() {
        let k = press("k", Code::KeyK, Modifiers::empty());
        let mut held = press("k", Code::KeyK, if cfg!(target_os = "macos") { Modifiers::META } else { Modifiers::CONTROL });
        assert_eq!(fired("shortcut\n0\nmod+p\nmod+k", &held, true), (true, vec!["mod+k".to_string()]), "a modifier: fires while typing");
        held.is_auto_repeating = true;
        assert_eq!(fired("shortcut\n0\nmod+k", &held, false), (true, vec![]), "a repeat still prevents");
        assert_eq!(fired("shortcut\n1\nmod+k", &held, false), (true, vec!["mod+k".to_string()]));
        assert_eq!(fired("shortcut\n0\nk", &k, false), (true, vec!["k".to_string()]));
        assert_eq!(fired("shortcut\n0\nk", &k, true), (false, vec![]), "a plain key types");
        assert_eq!(fired("keydown\n0", &k, false), (false, vec![]), "a key subscription is no shortcut");
    }

    #[test]
    fn outside_listeners_are_those_of_the_event_off_the_chain() {
        let id = |n: u64| NodeId::from_u64(n);
        let on = |event: &str, handler: u32, flags: u8| vec![(event.to_string(), 7u64, handler, flags)];
        let listeners = HashMap::from([
            (id(1), on("click", 1, OUTSIDE)),
            (id(2), on("click", 2, OUTSIDE | PREVENT)),
            (id(3), on("click", 3, 0)),
            (id(4), on("pointerdown", 4, OUTSIDE)),
            (id(5), on("click", 5, OUTSIDE)),
        ]);
        // The press is on node 5 or inside it.
        let got = outside_listeners(&listeners, &[id(9), id(5)], "click");
        assert_eq!(got, vec![(id(1), 7, 1, OUTSIDE), (id(2), 7, 2, OUTSIDE | PREVENT)]);
    }

    #[test]
    fn bit_26_of_the_handler_word_is_outside() {
        assert_eq!(listener_flags(1 << 26), OUTSIDE);
        assert_eq!(listener_flags((1 << 26) - 1), 0, "the handler index");
        assert_eq!(listener_flags(0xFC00_0000), PREVENT | STOP | LOCK | SAMPLES | CAPTURE | OUTSIDE);
    }
}
