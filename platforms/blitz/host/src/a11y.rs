//! Accessibility (milestone M6, docs/gpu/blitz-design.md 9.2): one AccessKit adapter per
//! OS window, over `accesskit_xplat` (AT-SPI on Linux through `accesskit_unix`, which runs
//! its D-Bus work on a thread of its own). Blitz builds each document's tree
//! (`BaseDocument::build_accessibility_tree`, with our patches 0010 and 0011 for ARIA
//! states, native control state, actions and bounds); the host adds what only it knows:
//!
//! - the window node's name is the window's title;
//! - a node with a `click` handler (any element the app made clickable, not only the
//!   roles Blitz knows) offers the Click action.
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
//!   ArrowLeft, the keys the `packages/ui` slider and spin buttons handle; SetValue with
//!   a number (AT-SPI Value `SetCurrentValue`) presses them until `aria-valuenow` is
//!   the value;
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
    /// The window title of the last tree sent.
    title: String,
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
        Some(A11y { adapter, active: false, title: String::new() })
    }

    /// Send the whole tree of `view` (an assistive technology asked for it); `title` is
    /// the OS window's title (the window node's name when the view sets none).
    pub fn update(&mut self, view: &mut BlitzView, title: &str) {
        self.title = title.to_string();
        view.doc.invalidate_accessibility_tree();
        if let Some(t) = update_tree(view, title, false) {
            self.adapter.update_if_active(|| t);
        }
    }

    /// After a frame: send the nodes that changed if an assistive technology listens and
    /// the tree may have changed (`needs_tree`, or a new title). `stale`: the host's reasons.
    pub fn frame(&mut self, view: &mut BlitzView, title: &str, stale: bool) {
        let retitled = title != self.title;
        if self.active && (needs_tree(view, stale) || retitled) {
            self.title = title.to_string();
            if let Some(t) = update_tree(view, title, retitled) {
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
pub fn tree(view: &BlitzView, window_title: &str) -> TreeUpdate {
    let mut t = view.doc.build_accessibility_tree();
    complete(view, window_title, &mut t);
    t
}

/// The nodes of a window's document that changed since the last update (all of them the
/// first time), `complete`d; with the window node when `retitled`. None: no change.
pub fn update_tree(view: &mut BlitzView, window_title: &str, retitled: bool) -> Option<TreeUpdate> {
    let mut t = view.doc.accessibility_update();
    if retitled && !t.as_ref().is_some_and(|t| t.nodes.iter().any(|(id, _)| id.0 == u64::MAX)) {
        let t = t.get_or_insert_with(|| TreeUpdate { nodes: Vec::new(), tree: None, tree_id: accesskit::TreeId::ROOT, focus: AkId(view.doc.get_focussed_node_id().map_or(u64::MAX, |n| n.as_u64())) });
        let mut w = accesskit::Node::new(accesskit::Role::Window);
        w.push_child(AkId(view.doc.root_node().id.as_u64()));
        t.nodes.push((AkId(u64::MAX), w));
    }
    let mut t = t?;
    complete(view, window_title, &mut t);
    Some(t)
}

/// What the host adds to Blitz's nodes: the window named by its title, the Click action on
/// every node with a `click` handler, SetValue on text fields.
fn complete(view: &BlitzView, window_title: &str, t: &mut TreeUpdate) {
    let title = view.shell.state().title.unwrap_or_else(|| window_title.to_string());
    for (id, node) in t.nodes.iter_mut() {
        if id.0 == u64::MAX {
            if !title.is_empty() {
                node.set_label(title.as_str());
            }
            continue;
        }
        let n = NodeId::from_u64(id.0);
        let clickable = view.listeners.get(&n).is_some_and(|ls| ls.iter().any(|(e, _, _)| e == "click"));
        if clickable && !node.is_disabled() && !node.supports_action(Action::Click) {
            node.add_action(Action::Click);
        }
        let text_field = view.doc.get_node(n).and_then(|d| d.element_data()).is_some_and(|e| e.text_input_data().is_some() && e.attr(blitz_dom::local_name!("readonly")).is_none());
        if text_field && !node.is_disabled() {
            node.add_action(Action::SetValue);
        }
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
            {
                let mut m = view.doc.mutate();
                m.set_attribute(n, blitz_dom::QualName::new(None, blitz_dom::ns!(), blitz_dom::LocalName::from("value")), text);
            }
            let ev = DomEventData::Input(blitz_traits::events::BlitzInputEvent { value: text.to_string() });
            ui::deliver_dom(win, DomEvent::new(n, ev, EventDispatchSource::UserAgent))
        }
        _ => Vec::new(),
    }
}
