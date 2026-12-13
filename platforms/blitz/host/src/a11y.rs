//! Accessibility (milestone M6, docs/gpu/blitz-design.md 9.2): one AccessKit adapter per
//! OS window, over `accesskit_xplat` (AT-SPI on Linux through `accesskit_unix`, which runs
//! its D-Bus work on a thread of its own). Blitz builds each document's tree
//! (`BaseDocument::build_accessibility_tree`, with our patches 0010 and 0011 for ARIA
//! states, native control state, actions and bounds); the host adds what only it knows:
//!
//! - the window node's name is the window's title, as the host last set it
//!   (`HostShell::title`; winit does not tell it on X11);
//! - a node with a `click` handler (any element the app made clickable, not only the
//!   roles Blitz knows) offers the Click action;
//! - an `<a>` with no `href` and a `click` handler is a link named from its content
//!   (`clickable_anchor`), as Chromium and Firefox expose it (AX3);
//! - `aria-invalid` is the node's invalid state (`invalid`, FM5: Blitz's tree has the other
//!   states of patch 0010 but not this one). `aria-describedby` is Blitz's own: the nodes the ids
//!   name are the node's `described_by`.
//!
//! The adapter stays dormant until an assistive technology asks for the tree
//! (`InitialTreeRequested`, the whole tree); from then on the window loop sends, after a
//! frame that may have changed it (`frame`, desktop work queue Q5), the nodes that changed
//! (Q5a, Blitz patch 0042: `accessibility_update`, each node's box relative to its
//! parent's, so a scroll sends the scrolled node and a one-row change a few nodes). The
//! frame gate: Blitz's `has_changes` or recorded changes, or the host's own reasons (ops
//! applied; an input event other than a plain pointer move or wheel step; an action; the
//! window's title). The nodes whose listeners change are marked for Blitz
//! (`mark_accessibility_node`, the Click action). A frame that only restyles colours
//! (`:hover`), repaints or animates paint-only properties builds nothing. When the
//! assistive technology leaves, Blitz stops recording. Action requests arrive on the adapter's thread; they
//! are queued, the loop is woken, and the turn runs them on the main stack (`action`):
//!
//! - Click: a `click` event at the node (as Blitz's own keyboard activation makes it), so
//!   its default action runs too (a checkbox toggles, a submit button submits);
//! - Focus: the focus moves to the node (focus and blur events, as a click would);
//! - Increment and Decrement (sliders): the node takes the focus, then ArrowRight or
//!   ArrowLeft, the keys the `packages/ui` slider and spin buttons handle (and Blitz's
//!   `<input type=range>`, patch 0063); SetValue with a number (AT-SPI Value
//!   `SetCurrentValue`) presses them until `aria-valuenow` is the value; on an
//!   `<input type=range>` with no `aria-valuenow` it is the range's value (clamped, on a
//!   step), then `input` and `change`, as Chromium sets it;
//! - SetValue with a text (AT-SPI EditableText `SetTextContents`) on a text field: the
//!   field's value, then an `input` event with it, as typing would end.
//!
//! `BOINK_A11Y=0` turns the adapters off.

use crate::blitzview::BlitzView;
use crate::router::Pending;
use crate::ui;
use accesskit::{Action, ActionRequest, NodeId as AkId, TreeUpdate};
use accesskit_xplat::{Adapter, EventHandler, WindowEvent as AkEvent};
use blitz_dom::NodeId;
use blitz_traits::events::{BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, DomEvent, DomEventData, EventDispatchSource, KeyState, MouseEventButton, MouseEventButtons, PointerCoords};
use keyboard_types::{Code, Key, Location, Modifiers, NamedKey};
use std::sync::{Arc, Mutex};
use winit::event::WindowEvent;
use winit::raw_window_handle::HasWindowHandle;
use winit::window::Window;

/// The adapters are on unless `BOINK_A11Y=0`.
pub fn enabled() -> bool {
    std::env::var("BOINK_A11Y").map_or(true, |v| v != "0")
}

/// Events from the adapters' thread: (window, event).
static EVENTS: Mutex<Vec<(usize, AkEvent)>> = Mutex::new(Vec::new());

struct Handler {
    win: usize,
    wake: Arc<dyn Fn() + Send + Sync>,
}

impl EventHandler for Handler {
    fn handle_accesskit_event(&self, event: AkEvent) {
        EVENTS.lock().unwrap_or_else(|e| e.into_inner()).push((self.win, event));
        (self.wake)();
    }
}

/// The adapter of one OS window.
pub struct A11y {
    adapter: Adapter,
    /// An assistive technology asked for the tree (and has not deactivated it).
    pub active: bool,
    updates: Updates,
}

/// The tree updates of one window (what `A11y` gives its adapter).
#[derive(Default)]
struct Updates {
    /// The window title of the last tree sent.
    title: String,
}

impl Updates {
    /// The whole tree of `view`.
    fn whole(&mut self, view: &mut BlitzView) -> Option<TreeUpdate> {
        self.title = view.shell.title();
        view.doc.invalidate_accessibility_tree();
        update_tree(view, false)
    }

    /// The nodes that changed, after a frame, when the tree may have changed (`needs_tree`,
    /// or a new title). `stale`: the host's reasons.
    fn frame(&mut self, view: &mut BlitzView, stale: bool) -> Option<TreeUpdate> {
        let title = view.shell.title();
        let retitled = title != self.title;
        if !retitled && !needs_tree(view, stale) {
            return None;
        }
        self.title = title;
        update_tree(view, retitled)
    }
}

/// Whether a frame's tree may differ from the last one sent: Blitz's `has_changes` or its
/// recorded changes, or `stale`, the host's own reasons (see the module docs).
pub fn needs_tree(view: &BlitzView, stale: bool) -> bool {
    stale || view.doc.has_changes() || view.doc.has_accessibility_changes()
}

/// Whether an input event can change the tree without Blitz knowing it changed (its
/// text fields' editors and checkboxes change inside Blitz): every event but a plain
/// pointer move or leave (hover, which Blitz tracks: a restyle that changes the tree
/// changes a layout or a visibility) and a wheel step (a scroll, which Blitz tracks).
pub fn event_may_change_tree(ev: &blitz_traits::events::UiEvent) -> bool {
    use blitz_traits::events::UiEvent;
    match ev {
        UiEvent::PointerMove(p) | UiEvent::PointerLeave(p) => !p.buttons.is_empty(),
        UiEvent::Wheel(_) => false,
        _ => true,
    }
}

impl A11y {
    /// Make the adapter of window `win` (before the window is shown: macOS and Windows
    /// need that).
    pub fn new(win: usize, window: &dyn Window, wake: Arc<dyn Fn() + Send + Sync>) -> Option<A11y> {
        let handle = window.window_handle().ok()?.as_raw();
        let adapter = Adapter::with_combined_handler(handle, Arc::new(Handler { win, wake }));
        Some(A11y { adapter, active: false, updates: Updates::default() })
    }

    /// Send the whole tree of `view` (an assistive technology asked for it).
    pub fn update(&mut self, view: &mut BlitzView) {
        if let Some(t) = self.updates.whole(view) {
            self.adapter.update_if_active(|| t);
        }
    }

    /// After a frame: send the nodes that changed (`Updates::frame`) if an assistive
    /// technology listens.
    pub fn frame(&mut self, view: &mut BlitzView, stale: bool) {
        if self.active {
            if let Some(t) = self.updates.frame(view, stale) {
                self.adapter.update_if_active(|| t);
            }
        }
    }

    /// Window state the adapter needs: focus, bounds.
    pub fn window_event(&mut self, window: &dyn Window, event: &WindowEvent) {
        match event {
            WindowEvent::Focused(on) => self.adapter.set_focus(*on),
            WindowEvent::Moved(_) | WindowEvent::SurfaceResized(_) => {
                let outer: (f64, f64) = window.outer_position().unwrap_or_default().cast::<f64>().into();
                let outer_size: (f64, f64) = window.outer_size().cast::<f64>().into();
                let inner: (f64, f64) = window.surface_position().cast::<f64>().into();
                let inner_size: (f64, f64) = window.surface_size().cast::<f64>().into();
                self.adapter.set_window_bounds(
                    accesskit::Rect::from_origin_size(outer, outer_size),
                    accesskit::Rect::from_origin_size((outer.0 + inner.0, outer.1 + inner.1), inner_size),
                );
            }
            _ => {}
        }
    }
}

/// The events the adapters queued since the last call.
pub fn take_events() -> Vec<(usize, AkEvent)> {
    std::mem::take(&mut *EVENTS.lock().unwrap_or_else(|e| e.into_inner()))
}

/// The whole tree of a window's document (`complete`).
pub fn tree(view: &BlitzView) -> TreeUpdate {
    let mut t = view.doc.build_accessibility_tree();
    complete(view, &mut t);
    t
}

/// The nodes of a window's document that changed since the last update (all of them the
/// first time), `complete`d; with the window node when `retitled`. None: no change.
pub fn update_tree(view: &mut BlitzView, retitled: bool) -> Option<TreeUpdate> {
    // Blitz sends a generic `<a>` again when its own attributes change, not when its text
    // does: with changes to send, each clickable anchor goes along, so its name follows.
    if view.doc.has_accessibility_changes() {
        let anchors: Vec<NodeId> = view.listeners.keys().copied().filter(|&n| clickable_anchor(view, n)).collect();
        for n in anchors {
            view.doc.mark_accessibility_node(n);
        }
    }
    let mut t = view.doc.accessibility_update();
    if retitled && !t.as_ref().is_some_and(|t| t.nodes.iter().any(|(id, _)| id.0 == u64::MAX)) {
        let t = t.get_or_insert_with(|| TreeUpdate { nodes: Vec::new(), tree: None, tree_id: accesskit::TreeId::ROOT, focus: AkId(view.doc.get_focussed_node_id().map_or(u64::MAX, |n| n.as_u64())) });
        let mut w = accesskit::Node::new(accesskit::Role::Window);
        w.push_child(AkId(view.doc.root_node().id.as_u64()));
        t.nodes.push((AkId(u64::MAX), w));
    }
    let mut t = t?;
    complete(view, &mut t);
    Some(t)
}

/// What the host adds to Blitz's nodes: the window named by its title, the Click action on
/// every node with a `click` handler, SetValue on text fields, a file input as a button
/// (`file_input`), and the invalid state (`invalid`).
fn complete(view: &BlitzView, t: &mut TreeUpdate) {
    let title = view.shell.title();
    for (id, node) in t.nodes.iter_mut() {
        if id.0 == u64::MAX {
            if !title.is_empty() {
                node.set_label(title.as_str());
            }
            continue;
        }
        let n = NodeId::from_u64(id.0);
        let clickable = view.listeners.get(&n).is_some_and(|ls| ls.iter().any(|(e, ..)| e == "click"));
        if clickable && !node.is_disabled() && !node.supports_action(Action::Click) {
            node.add_action(Action::Click);
        }
        if clickable && clickable_anchor(view, n) {
            anchor_link(view, n, node);
        }
        if crate::router::is_file_input(&view.doc, n) {
            file_input(view, n, node);
        }
        invalid(view, n, node);
        let text_field = view.doc.get_node(n).and_then(|d| d.element_data()).is_some_and(|e| e.text_input_data().is_some() && e.attr(blitz_dom::local_name!("readonly")).is_none());
        if text_field && !node.is_disabled() {
            node.add_action(Action::SetValue);
        }
    }
}

/// FM5: `aria-invalid` (`true`, `grammar` or `spelling`; `false` and a missing attribute are valid,
/// as are the values ARIA does not know) is the node's invalid state, which AT-SPI, UIA and
/// NSAccessibility read from it. A form's generated wiring writes it (a `Bool` hint, `"true"` or
/// `"false"` on the wire) once the field's issue shows.
fn invalid(view: &BlitzView, n: NodeId, node: &mut accesskit::Node) {
    if crate::store::mutant("a11y-no-invalid") {
        return;
    }
    // Not every node of the tree is an element of the document (text runs).
    let Some(v) = view.doc.get_node(n).and_then(|d| d.element_data()).and_then(|e| e.attr(blitz_dom::local_name!("aria-invalid"))) else { return };
    match v.trim().to_ascii_lowercase().as_str() {
        "true" => node.set_invalid(accesskit::Invalid::True),
        "grammar" => node.set_invalid(accesskit::Invalid::Grammar),
        "spelling" => node.set_invalid(accesskit::Invalid::Spelling),
        _ => {}
    }
}

/// The AccessKit node of element `n` of a window's document (the whole tree, for the spec step
/// `expect invalid`).
pub fn node_of(view: &BlitzView, n: NodeId) -> Option<accesskit::Node> {
    let t = tree(view);
    t.nodes.into_iter().find(|(id, _)| id.0 == n.as_u64()).map(|(_, node)| node)
}

/// An `<a>` with no `href` and no `role` that has a `click` handler. HTML-AAM maps an `a`
/// with no `href` to `generic` (which Blitz does), but Chromium (`AXNodeObject::NativeRoleIgnoringAria`:
/// a mouse button listener) and Firefox (`HTMLMarkupMap.h`: a click listener) both expose it
/// as a link, so a screen reader announces it.
fn clickable_anchor(view: &BlitzView, n: NodeId) -> bool {
    let Some(e) = view.doc.get_node(n).and_then(|d| d.element_data()) else { return false };
    &*e.name.local == "a"
        && e.attr(blitz_dom::local_name!("href")).is_none()
        && e.attr(blitz_dom::local_name!("role")).is_none()
        && view.listeners.get(&n).is_some_and(|ls| ls.iter().any(|(ev, ..)| ev == "click"))
}

/// A clickable anchor is a link, named from its content (a link's name, accname 2F) unless
/// the app names it (`aria-label`, `aria-labelledby`); with no text, Blitz's name stays.
fn anchor_link(view: &BlitzView, n: NodeId, node: &mut accesskit::Node) {
    node.set_role(accesskit::Role::Link);
    if ["aria-label", "aria-labelledby"].iter().any(|a| view.attr(n, a).is_some_and(|l| !l.trim().is_empty())) {
        return;
    }
    let text = view.doc.get_node(n).unwrap().text_content();
    let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if !text.is_empty() {
        node.set_label(text);
    }
}

/// A file input is a button (Blitz has no role for it: a text field) that opens the file
/// chooser, named by its label, its `title` or, with neither, "Choose file" (HTML-AAM). The text
/// it shows after the button is its value and, when the app gives it no description, its
/// description (AT-SPI has no value of a button).
fn file_input(view: &BlitzView, n: NodeId, node: &mut accesskit::Node) {
    if view.attr(n, "role").is_none() {
        node.set_role(accesskit::Role::Button);
        if !node.is_disabled() {
            node.add_action(Action::Click);
        }
    }
    if node.label().is_none_or(|l| l.trim().is_empty()) {
        node.set_label(crate::fileinput::BUTTON);
    }
    let files = view.files_text(n);
    node.set_value(files);
    if node.description().is_none() && node.described_by().is_empty() {
        node.set_description(files);
    }
}

fn key(key: Key, code: Code, state: KeyState) -> BlitzKeyEvent {
    BlitzKeyEvent { key, code, modifiers: Modifiers::empty(), location: Location::Standard, is_auto_repeating: false, is_composing: false, state, text: None }
}

/// Run an action an assistive technology asked for on window `win` (its events through
/// the engine, a line per event in `log`).
pub fn run_action(win: usize, req: &ActionRequest, log: &mut Vec<String>) {
    if let (Action::SetValue, Some(accesskit::ActionData::NumericValue(v))) = (req.action, &req.data) {
        set_number(win, NodeId::from_u64(req.target_node.0), *v, log);
        return;
    }
    let p = action(win, req);
    ui::run(win, p, log);
}

/// SetValue with a number (AT-SPI Value `SetCurrentValue`) on a slider or spin button:
/// it takes the focus, then arrow keys move it until its `aria-valuenow` reaches the
/// value or stops moving (at most 1000 keys; the widget's own step and bounds apply).
fn set_number(win: usize, n: NodeId, want: f64, log: &mut Vec<String>) {
    let now = |n: NodeId| -> Option<f64> { ui::win(win)?.attr(n, "aria-valuenow")?.trim().parse::<f64>().ok() };
    if now(n).is_none() && ui::win(win).is_some_and(|v| v.doc.range_input(n).is_some()) {
        let p = set_range(win, n, want);
        ui::run(win, p, log);
        return;
    }
    if ui::win(win).and_then(|v| v.doc.get_node(n)).is_none() || now(n).is_none() {
        return;
    }
    let p = ui::focus_node(win, n);
    ui::run(win, p, log);
    let mut last = f64::NAN;
    for _ in 0..1000 {
        let Some(v) = now(n) else { return };
        if v == want || v == last {
            return;
        }
        let up = want > v;
        // Past the value: one step back would undershoot, stop at the nearest side.
        if !last.is_nan() && (last < want) != up {
            return;
        }
        last = v;
        let (k, c) = if up { (NamedKey::ArrowRight, Code::ArrowRight) } else { (NamedKey::ArrowLeft, Code::ArrowLeft) };
        let mut p = ui::deliver(win, blitz_traits::events::UiEvent::KeyDown(key(Key::Named(k), c, KeyState::Pressed)));
        p.extend(ui::deliver(win, blitz_traits::events::UiEvent::KeyUp(key(Key::Named(k), c, KeyState::Released))));
        ui::run(win, p, log);
        crate::view::flush();
    }
}

/// SetValue with a number on an `<input type=range>` (no `aria-valuenow`): the range's value,
/// sanitized as Blitz reads it (Blitz patch 0063, `set_range_value`), then `input` and
/// `change`; nothing on a disabled range or when the value stays.
fn set_range(win: usize, n: NodeId, want: f64) -> Vec<Pending> {
    let Some(view) = ui::win(win) else { return Vec::new() };
    let disabled = view.doc.get_node(n).and_then(|d| d.element_data()).is_some_and(|e| e.is_actually_disabled());
    let text = if disabled { None } else { view.doc.set_range_value(n, want) };
    let Some(text) = text else { return Vec::new() };
    let input = DomEventData::Input(blitz_traits::events::BlitzInputEvent { value: text.clone() });
    let mut p = ui::deliver_dom(win, DomEvent::new(n, input, EventDispatchSource::UserAgent));
    let change = DomEventData::Change(blitz_traits::events::BlitzInputEvent { value: text });
    p.extend(ui::deliver_dom(win, DomEvent::new(n, change, EventDispatchSource::UserAgent)));
    p
}

/// The events of an action, recorded by the router.
fn action(win: usize, req: &ActionRequest) -> Vec<Pending> {
    if req.target_node == AkId(u64::MAX) {
        return Vec::new();
    }
    let n = NodeId::from_u64(req.target_node.0);
    let Some(view) = ui::win(win) else { return Vec::new() };
    if view.doc.get_node(n).is_none() {
        return Vec::new();
    }
    match req.action {
        Action::Click => {
            let click = BlitzPointerEvent {
                id: BlitzPointerId::Mouse,
                is_primary: true,
                coords: PointerCoords { page_x: 0.0, page_y: 0.0, screen_x: 0.0, screen_y: 0.0, client_x: 0.0, client_y: 0.0 },
                button: MouseEventButton::Main,
                buttons: MouseEventButtons::empty(),
                mods: Modifiers::empty(),
                details: Default::default(),
                element: Default::default(),
                active_pointers: Default::default(),
            };
            ui::deliver_dom(win, DomEvent::new(n, DomEventData::Click(click), EventDispatchSource::UserAgent))
        }
        Action::Focus => ui::focus_node(win, n),
        // A select's list (DF1): the select takes the focus, then its list opens; Collapse
        // closes it as Escape does.
        Action::Expand => {
            let out = ui::focus_node(win, n);
            if let Some(v) = ui::win(win) {
                v.doc.show_picker(n);
            }
            crate::select::open_requested(win, None);
            out
        }
        Action::Collapse => crate::select::dismiss(win),
        Action::Increment | Action::Decrement => {
            let mut out = ui::focus_node(win, n);
            let (k, c) = if req.action == Action::Increment { (NamedKey::ArrowRight, Code::ArrowRight) } else { (NamedKey::ArrowLeft, Code::ArrowLeft) };
            out.extend(ui::deliver(win, blitz_traits::events::UiEvent::KeyDown(key(Key::Named(k), c, KeyState::Pressed))));
            out.extend(ui::deliver(win, blitz_traits::events::UiEvent::KeyUp(key(Key::Named(k), c, KeyState::Released))));
            out
        }
        Action::SetValue => {
            let Some(accesskit::ActionData::Value(text)) = &req.data else { return Vec::new() };
            let is_field = view.doc.get_node(n).and_then(|d| d.element_data()).is_some_and(|e| e.text_input_data().is_some());
            if !is_field {
                return Vec::new();
            }
            // An edit of the field's text (KT7b): Blitz patch 0068 records it as one undo step,
            // where a write of the `value` attribute would end the field's history
            view.doc.with_text_input(n, |mut d| {
                d.select_all();
                d.insert_or_replace_selection(text);
            });
            view.doc.mark_accessibility_node(n);
            let ev = DomEventData::Input(blitz_traits::events::BlitzInputEvent { value: text.to_string() });
            ui::deliver_dom(win, DomEvent::new(n, ev, EventDispatchSource::UserAgent))
        }
        _ => Vec::new(),
    }
}

/// AX1: the window node's name is the title the host last set. No window is attached here, so
/// winit's `title()` cannot be read (on X11 it is there and returns "").
#[cfg(test)]
mod tests {
    use super::*;
    use crate::blitzview::Blitz;
    use crate::engine::{NONE, Op};
    use crate::fonts::Fonts;

    const WINDOW: AkId = AkId(u64::MAX);

    /// The window node's name in an update: None when the update has no window node,
    /// Some("") for a window node with no name.
    fn name(t: Option<TreeUpdate>) -> Option<String> {
        let t = t?;
        let (_, n) = t.nodes.iter().find(|(id, _)| *id == WINDOW)?;
        Some(n.label().unwrap_or("").to_string())
    }

    /// A main window with `main` as its attributes, and a second one (handle 1) with `second`.
    fn two(main: &str, second: &str) -> Blitz {
        let mut b = Blitz::new(400, 300, 1.0, Fonts::Bundled);
        b.apply_all(&[
            Op::Template {
                id: 0,
                html: format!("<boink-window {main}><p>m</p></boink-window><boink-window {second}><!----></boink-window>"),
                refs: vec![vec![0], vec![1], vec![1, 0]],
            },
            Op::Template { id: 1, html: "<b>two</b>".into(), refs: vec![] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 3, before: 2 },
        ]);
        b
    }

    fn whole(b: &mut Blitz, k: usize, u: &mut Updates) -> Option<String> {
        let v = b.win(k).unwrap();
        v.resolve();
        name(u.whole(v))
    }

    /// A frame with no reason of the host's own (`stale`) but the title.
    fn frame(b: &mut Blitz, k: usize, u: &mut Updates) -> Option<String> {
        let v = b.win(k).unwrap();
        v.resolve();
        let n = name(u.frame(v, false));
        v.doc.clear_changes();
        n
    }

    /// DF7: a file input is a button with a name; its files are its description and value, and
    /// a pick sends its node.
    #[test]
    fn a_file_input_is_a_button_with_a_name() {
        let mut b = Blitz::new(400, 300, 1.0, Fonts::Bundled);
        let html = "<input type=\"file\"><input type=\"file\" aria-label=\"Photo\" aria-description=\"PNG only\"><label for=\"f\">Resume</label><input id=\"f\" type=\"file\" disabled><input type=\"file\" title=\"Pick\" role=\"link\">";
        b.apply_all(&[
            Op::Template { id: 0, html: html.into(), refs: vec![vec![0], vec![1], vec![3], vec![4]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
        ]);
        let node = |b: &Blitz, t: &TreeUpdate, h: u32| {
            let id = AkId(b.node_of(h).unwrap().1.as_u64());
            t.nodes.iter().find(|(i, _)| *i == id).map(|(_, n)| n.clone())
        };
        let mut u = Updates::default();
        b.main().resolve();
        let t = u.whole(b.main()).unwrap();
        let of = |h| {
            let n = node(&b, &t, h).unwrap();
            (n.role(), n.label().unwrap_or("").to_string(), n.description().unwrap_or("").to_string(), n.value().unwrap_or("").to_string(), n.supports_action(Action::Click))
        };
        let s = String::from;
        use accesskit::Role::{Button, Link};
        assert_eq!(of(0), (Button, s("Choose file"), s("No file chosen"), s("No file chosen"), true));
        assert_eq!(of(1), (Button, s("Photo"), s("PNG only"), s("No file chosen"), true));
        assert_eq!(of(2), (Button, s("Resume"), s("No file chosen"), s("No file chosen"), false), "disabled");
        assert_eq!(of(3), (Link, s("Pick"), s("No file chosen"), s("No file chosen"), true), "the app's role");
        b.main().doc.clear_changes();
        let (_, n) = b.node_of(0).unwrap();
        // No layout between: the pick itself marks the node, whatever it lays out.
        b.main().set_files(n, &["1\t5\ttext/plain\thello.txt".to_string()]);
        let t = u.frame(b.main(), false).expect("the pick is sent");
        let n = node(&b, &t, 0).expect("the input is sent");
        assert_eq!((n.label(), n.description(), n.value()), (Some("Choose file"), Some("hello.txt"), Some("hello.txt")));
    }

    /// FM5: `aria-invalid` is the node's invalid state (`true`, `grammar`, `spelling`; `false` and
    /// no attribute are valid) and follows a change of the attribute; `aria-describedby` names
    /// the message element (Blitz's own mapping).
    #[test]
    fn aria_invalid_is_the_invalid_state() {
        let mut b = Blitz::new(400, 300, 1.0, Fonts::Bundled);
        let html = "<input aria-invalid=\"true\" aria-describedby=\"m\"><input aria-invalid=\"false\"><input aria-invalid=\"spelling\"><input><small id=\"m\">Name is required</small>";
        b.apply_all(&[
            Op::Template { id: 0, html: html.into(), refs: vec![vec![0], vec![1], vec![2], vec![3], vec![4]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
        ]);
        let node = |b: &Blitz, t: &TreeUpdate, h: u32| {
            let id = AkId(b.node_of(h).unwrap().1.as_u64());
            t.nodes.iter().find(|(i, _)| *i == id).map(|(_, n)| n.clone())
        };
        let mut u = Updates::default();
        b.main().resolve();
        let t = u.whole(b.main()).unwrap();
        let of = |h| node(&b, &t, h).unwrap().invalid();
        use accesskit::Invalid::{Spelling, True};
        assert_eq!((of(0), of(1), of(2), of(3)), (Some(True), None, Some(Spelling), None));
        let msg = AkId(b.node_of(4).unwrap().1.as_u64());
        assert_eq!(node(&b, &t, 0).unwrap().described_by(), [msg], "the message element describes the field");
        b.main().doc.clear_changes();
        b.apply_all(&[Op::Attr { h: 1, name: "aria-invalid".into(), value: "true".into() }, Op::Attr { h: 0, name: "aria-invalid".into(), value: "false".into() }]);
        b.main().resolve();
        let t = u.frame(b.main(), false).expect("the change is sent");
        assert_eq!((node(&b, &t, 1).unwrap().invalid(), node(&b, &t, 0).unwrap().invalid()), (Some(True), None), "follows the attribute");
    }

    /// AX3: an `<a>` with no `href` and a `click` handler is a link named from its content,
    /// as Chromium and Firefox expose it; without a handler it stays generic (HTML-AAM), and
    /// its name follows its text.
    #[test]
    fn a_clickable_anchor_is_a_link() {
        let mut b = Blitz::new(400, 300, 1.0, Fonts::Bundled);
        let html = "<a tabindex=\"0\">Open <b>menu</b></a><a tabindex=\"0\">Plain</a><a tabindex=\"0\" aria-label=\"Shut\">x</a><a tabindex=\"0\" role=\"button\">Act</a>";
        b.apply_all(&[
            Op::Template { id: 0, html: html.into(), refs: vec![vec![0], vec![1], vec![2], vec![3], vec![0, 0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::On { h: 0, event: "click".into(), block: 0, handler: 1, flags: 0 },
            Op::On { h: 2, event: "click".into(), block: 0, handler: 2, flags: 0 },
            Op::On { h: 3, event: "click".into(), block: 0, handler: 3, flags: 0 },
        ]);
        let node = |b: &Blitz, t: &TreeUpdate, h: u32| {
            let id = AkId(b.node_of(h).unwrap().1.as_u64());
            t.nodes.iter().find(|(i, _)| *i == id).map(|(_, n)| (n.role(), n.label().map(String::from)))
        };
        let mut u = Updates::default();
        b.main().resolve();
        let t = u.whole(b.main()).unwrap();
        use accesskit::Role::{Button, GenericContainer, Link};
        assert_eq!(node(&b, &t, 0), Some((Link, Some("Open menu".into()))));
        assert_eq!(node(&b, &t, 1).map(|n| n.0), Some(GenericContainer), "no handler");
        assert_eq!(node(&b, &t, 2), Some((Link, Some("Shut".into()))), "the app's name");
        assert_eq!(node(&b, &t, 3).map(|n| n.0), Some(Button), "the app's role");
        b.main().doc.clear_changes();
        b.apply_all(&[Op::Text { h: 4, value: "Close ".into() }]);
        let v = b.main();
        v.resolve();
        let t = u.frame(v, false).expect("the text change is sent");
        assert_eq!(node(&b, &t, 0), Some((Link, Some("Close menu".into()))), "the name follows the text");
    }

    fn title(b: &mut Blitz, h: u32, t: &str) {
        b.apply_all(&[Op::Attr { h, name: "title".into(), value: t.into() }]);
    }

    #[test]
    fn a_window_with_no_title_is_boink() {
        let mut b = Blitz::new(400, 300, 1.0, Fonts::Bundled);
        let mut u = Updates::default();
        assert_eq!(whole(&mut b, 0, &mut u).as_deref(), Some("Boink"), "the first frame");
        assert_eq!(frame(&mut b, 0, &mut u), None, "nothing changed");
        // An assistive technology that comes back gets the same name.
        assert_eq!(whole(&mut b, 0, &mut u).as_deref(), Some("Boink"), "asked again");
        assert!(tree(b.main()).nodes.iter().any(|(id, n)| *id == WINDOW && n.label() == Some("Boink")));
    }

    #[test]
    fn the_first_frame_has_the_views_title() {
        let mut b = two("title=\"Main\"", "title=\"Two\"");
        assert_eq!(whole(&mut b, 0, &mut Updates::default()).as_deref(), Some("Main"));
        assert_eq!(whole(&mut b, 1, &mut Updates::default()).as_deref(), Some("Two"));
    }

    /// A retitle sends the window node of its own window, and no other window's. The second
    /// window's document does not change with its title: only its window node is sent.
    #[test]
    fn a_retitle_renames_its_own_window() {
        let mut b = two("", "title=\"Two\"");
        let (mut u0, mut u1) = (Updates::default(), Updates::default());
        assert_eq!(whole(&mut b, 0, &mut u0).as_deref(), Some("Boink"));
        assert_eq!(whole(&mut b, 1, &mut u1).as_deref(), Some("Two"));
        frame(&mut b, 0, &mut u0);
        frame(&mut b, 1, &mut u1);
        title(&mut b, 1, "Deux");
        assert_eq!(frame(&mut b, 0, &mut u0), None, "the main window keeps its name");
        let v = b.win(1).unwrap();
        v.resolve();
        let t = u1.frame(v, false).expect("the retitle is sent");
        assert_eq!(t.nodes.iter().map(|(id, _)| *id).collect::<Vec<_>>(), [WINDOW]);
        assert_eq!(name(Some(t)).as_deref(), Some("Deux"));
        assert_eq!(frame(&mut b, 1, &mut u1), None, "sent once");
        title(&mut b, 0, "Main");
        assert_eq!(frame(&mut b, 0, &mut u0).as_deref(), Some("Main"));
        assert_eq!(frame(&mut b, 1, &mut u1), None, "the second window keeps its name");
    }

    /// With the `title` attribute gone the OS window keeps its last title, and so does the
    /// node; an empty title is an empty title on both. After each, a new title is followed.
    #[test]
    fn a_removed_title_keeps_the_os_windows_title() {
        let mut b = two("", "title=\"Two\"");
        let mut u = Updates::default();
        assert_eq!(whole(&mut b, 1, &mut u).as_deref(), Some("Two"));
        frame(&mut b, 1, &mut u);
        b.apply_all(&[Op::Bool { h: 1, name: "title".into(), on: false }]);
        let _ = b.take_changed();
        let v = b.win(1).unwrap();
        assert_eq!(v.attrs.title, None);
        assert_eq!(v.shell.title(), "Two", "the OS window's title");
        assert_eq!(frame(&mut b, 1, &mut u), None);
        assert_eq!(whole(&mut b, 1, &mut u).as_deref(), Some("Two"));
        title(&mut b, 1, "");
        assert_eq!(b.win(1).unwrap().shell.title(), "");
        assert_eq!(frame(&mut b, 1, &mut u).as_deref(), Some(""), "a window node with no name");
        title(&mut b, 1, "Three");
        assert_eq!(frame(&mut b, 1, &mut u).as_deref(), Some("Three"));
    }
}
