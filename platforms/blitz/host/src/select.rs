//! The list of a `<select>` (BOINK_CONSOLIDATE DF1): Blitz (patch 0065) has the box, its
//! selected option, its keys and its accessible combo box, and asks for the list
//! (`ShellProvider::open_select`, recorded by `shell.rs`) on a press, Space, Enter,
//! Alt+ArrowDown, Alt+ArrowUp or F4. The host draws the list as its own element after `<body>`
//! (as dev mode's overlay: the engine's ops and the render law see `<body>` only), a
//! `role="listbox"` of `role="option"` rows, on Blitz's top layer as a popover (`show_popover`):
//! painted above the page and the modal dialogs, hit first, and not inert under the modal
//! dialog the select is in. Each rule is Chromium 156's on Linux, measured
//! (`docs/gpu/blitz-design.md` 12 "DF1"):
//!
//! - It opens below the box, as wide as the box at least; when the rows do not fit below and
//!   there is more room above, above; its height is the room on that side at most (the rows
//!   scroll); it moves left to stay in the window ([`place`]).
//! - The active row starts at the selected option. ArrowDown and ArrowUp move it past disabled
//!   options and group labels, Home and End to the first and the last, Page Down and Page Up a
//!   page of rows on; letters search the labels (Blitz's `Typeahead`); a move of the pointer
//!   makes the row under it active. Every key goes to the list (no `keydown` reaches the page).
//! - Enter, Tab (the focus stays on the select) or a click on a row chooses the active row and
//!   closes the list: `input`, then `change` at the select when its option changed.
//! - Escape, Alt+ArrowDown or Alt+ArrowUp, a press outside the list (it reaches the page), a
//!   wheel outside it, a resize, the window or the select losing the focus close it: the row
//!   the keys moved to is chosen then (Chromium), none when the keys moved nothing.
//! - It closes with no event when its select leaves the document or is disabled, and follows
//!   the options while it is open.
//!
//! Limits: `<select multiple>` and `size` over 1 are drawn as a drop-down list (logged once);
//! Chromium's `click` at the select after a choice by key is not sent.

use crate::blitzview::BlitzView;
use crate::router::Pending;
use crate::ui;
use blitz_dom::{BaseDocument, LocalName, NodeId, QualName, Typeahead, ns, select_next_index};
use blitz_traits::events::{BlitzInputEvent, BlitzKeyEvent, DomEvent, DomEventData, EventDispatchSource, KeyState, UiEvent};
use blitz_traits::shell::{SelectItem, SelectRequest};
use keyboard_types::{Key, NamedKey};

/// The list element's id.
pub const LIST_ID: &str = "boink-select-list";

/// The list's own style: the app's CSS may style `div`, so the box is set in full.
const LIST_CSS: &str = "position: fixed; display: block; box-sizing: border-box; margin: 0; padding: 0; border: 1px solid #767676; border-radius: 0; background-color: white; color: black; overflow-x: hidden; overflow-y: auto; white-space: pre; text-align: start; line-height: normal; letter-spacing: normal; word-spacing: normal; font-weight: normal; font-style: normal; text-transform: none; text-indent: 0; user-select: none; cursor: default; outline: none; transform: none; opacity: 1; visibility: visible";

/// An open list: the select, the list element and its rows (one per item of the select).
pub struct List {
    pub select: NodeId,
    pub layer: NodeId,
    items: Vec<SelectItem>,
    rows: Vec<NodeId>,
    /// The selected row when the list opened.
    chosen: Option<usize>,
    /// The highlighted row.
    active: Option<usize>,
    /// The row the keys moved to: a close chooses it.
    keyed: Option<usize>,
    typeahead: Typeahead,
    /// The select's box (viewport px): x, y, width, height.
    anchor: (f64, f64, f64, f64),
    /// The select's `font-family` and `font-size`.
    font: (String, String),
    /// The rows a page key moves.
    page: usize,
}

/// Where the list goes in a viewport of `vw` x `vh` px: x, y, width, height. Below the box
/// `(x, y, w, h)`; above it when the list (`lw` x `lh`) does not fit below and there is more
/// room above; its height the room on that side at most; as wide as the box at least and the
/// viewport at most; moved left to end in the viewport, and right to start in it.
pub fn place(anchor: (f64, f64, f64, f64), list: (f64, f64), viewport: (f64, f64)) -> (f64, f64, f64, f64) {
    let (x, y, w, h) = anchor;
    let (lw, lh) = list;
    let (vw, vh) = viewport;
    let width = lw.max(w).min(vw);
    let left = x.min(vw - width).max(0.0);
    let below = (vh - (y + h)).max(0.0);
    let above = y.clamp(0.0, vh);
    if lh <= below || below >= above {
        (left, y + h, width, lh.min(below))
    } else {
        let height = lh.min(above);
        (left, y - height, width, height)
    }
}

fn attr(name: &str, value: &str) -> blitz_dom::Attribute {
    blitz_dom::Attribute { name: QualName::new(None, ns!(), LocalName::from(name)), value: value.to_string() }
}

/// A row's style: a group's label bold, an option in a group indented, a disabled one gray, the
/// active one highlighted.
fn row_css(item: &SelectItem, active: bool) -> String {
    let mut css = String::from("display: block; margin: 0; border: 0; padding-block: 0; padding-inline: 4px 6px; min-height: 1lh");
    if item.is_group {
        css.push_str("; font-weight: bold");
    }
    if item.in_group {
        css.push_str("; padding-inline-start: 20px");
    }
    if active {
        css.push_str("; background-color: rgb(30, 144, 255); color: white");
    } else if item.disabled {
        css.push_str("; color: rgb(109, 109, 109)");
    }
    css
}

static WARNED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// The stated limit: a `<select multiple>` or `size` over 1 (a list box) is drawn as a drop-down
/// list. Said once, the first time the app's view has one (`blitzview.rs`).
pub fn note_list_box(doc: &BaseDocument, n: NodeId) {
    let Some(node) = doc.get_node(n) else { return };
    if node.data.is_element_with_tag_name(&blitz_dom::local_name!("select")) && blitz_dom::is_list_box_select(node) && !WARNED.swap(true, std::sync::atomic::Ordering::Relaxed) {
        eprintln!("[host] <select multiple> and <select size> over 1 are not supported on the desktop: they are drawn as a drop-down list of one choice");
    }
}

/// [`note_list_box`] for each element in the subtrees of `roots` (a template's prototype).
pub fn note_list_boxes(doc: &BaseDocument, roots: &[NodeId]) {
    let mut stack = roots.to_vec();
    while let Some(n) = stack.pop() {
        note_list_box(doc, n);
        if let Some(node) = doc.get_node(n) {
            stack.extend(node.children.iter().copied());
        }
    }
}

/// The lists Blitz asked for while window `k` handled an event: the last one opens (a press
/// on the select of the list that the same press closed opens nothing).
pub fn open_requested(k: usize, closed_by_press: Option<NodeId>) {
    let Some(v) = ui::win(k) else { return };
    let Some(req) = v.shell.take_select_requests().pop() else { return };
    if closed_by_press == Some(req.node) {
        return;
    }
    open(v, req);
}

fn open(v: &mut BlitzView, req: SelectRequest) {
    close_now(v);
    note_list_box(&v.doc, req.node);
    let font = (v.doc.resolved_style_value(req.node, "font-family"), v.doc.resolved_style_value(req.node, "font-size"));
    let mut list = List {
        select: req.node,
        layer: NodeId::default(),
        items: req.items,
        rows: Vec::new(),
        chosen: req.selected,
        active: req.selected,
        keyed: None,
        typeahead: Typeahead::default(),
        anchor: req.rect,
        font,
        page: 1,
    };
    let body = v.body;
    {
        let mut m = v.doc.mutate();
        let layer = m.create_element(QualName::new(None, ns!(html), LocalName::from("div")), vec![attr("id", LIST_ID), attr("role", "listbox")]);
        m.insert_nodes_after(body, &[layer]);
        list.layer = layer;
    }
    fill(v, &mut list);
    v.doc.show_popover(list.layer);
    v.doc.set_select_open(list.select, true);
    v.list = Some(list);
    lay_out(v);
}

/// (Re)make the rows of `list` from its items.
fn fill(v: &mut BlitzView, list: &mut List) {
    let mut m = v.doc.mutate();
    m.remove_and_drop_all_children(list.layer);
    let mut rows = Vec::new();
    for (i, item) in list.items.iter().enumerate() {
        let active = list.active == Some(i);
        let mut attrs = vec![attr("style", &row_css(item, active))];
        if !item.is_group {
            attrs.push(attr("role", "option"));
            attrs.push(attr("aria-selected", if active { "true" } else { "false" }));
            if item.disabled {
                attrs.push(attr("aria-disabled", "true"));
            }
        }
        let row = m.create_element(QualName::new(None, ns!(html), LocalName::from("div")), attrs);
        let text = m.create_text_node(&item.label);
        m.append_children(row, &[text]);
        m.append_children(list.layer, &[row]);
        rows.push(row);
    }
    list.rows = rows;
}

/// Place the open list of `v` (its natural size first, then [`place`]) and show its active row.
fn lay_out(v: &mut BlitzView) {
    let Some(list) = v.list.as_ref() else { return };
    let (layer, anchor) = (list.layer, list.anchor);
    let font = format!("; font-family: {}; font-size: {}", list.font.0, list.font.1);
    let natural = format!("{LIST_CSS}{font}; left: 0px; top: 0px; min-width: {}px; width: max-content; height: auto", anchor.2);
    v.doc.mutate().set_attribute(layer, QualName::new(None, ns!(), LocalName::from("style")), &natural);
    v.resolve();
    let size = v.doc.get_node(layer).map(|n| n.final_layout().size).unwrap_or_default();
    let (x, y, w, h) = place(anchor, (size.width as f64, size.height as f64), v.logical_size());
    let css = format!("{LIST_CSS}{font}; left: {x}px; top: {y}px; width: {w}px; height: {h}px");
    v.doc.mutate().set_attribute(layer, QualName::new(None, ns!(), LocalName::from("style")), &css);
    v.resolve();
    let row_h = v.list.as_ref().and_then(|l| l.rows.first()).and_then(|&r| v.doc.get_node(r)).map_or(1.0, |n| n.final_layout().size.height as f64);
    if let Some(list) = v.list.as_mut() {
        list.page = ((h - 2.0) / row_h.max(1.0)).floor().max(1.0) as usize;
    }
    reveal(v);
    v.mark_dirty();
}

/// Scroll the list so that its active row is in view.
fn reveal(v: &mut BlitzView) {
    let Some(list) = v.list.as_ref() else { return };
    let Some(row) = list.active.map(|i| list.rows[i]) else { return };
    let layer = list.layer;
    let (Some(r), Some(l)) = (v.doc.get_node(row), v.doc.get_node(layer)) else { return };
    let (top, bottom) = (r.final_layout().location.y as f64, (r.final_layout().location.y + r.final_layout().size.height) as f64);
    let view = (l.final_layout().size.height - l.final_layout().border.top - l.final_layout().border.bottom) as f64;
    let scroll = l.scroll_offset().y;
    let to = if top < scroll { top } else if bottom > scroll + view { bottom - view } else { return };
    v.doc.scroll_to(layer, 0.0, to, blitz_dom::ScrollBehavior::Instant);
    v.mark_dirty();
}

/// The spec step `select-option` (`specsteps.rs`): the row of the open list of window `k`
/// whose option has the value `want`, else the label `want`, scrolled into view to be clicked.
/// An error when no list is open, no row has it, or its option is disabled.
pub fn row_to_click(k: usize, want: &str) -> Result<NodeId, String> {
    let v = ui::win(k).ok_or("no window")?;
    let list = v.list.as_ref().ok_or("the select's list did not open")?;
    let options = || list.items.iter().enumerate().filter(|(_, item)| !item.is_group);
    let found = options().find(|(_, item)| item.value == want).or_else(|| options().find(|(_, item)| item.label == want));
    let Some((i, item)) = found else { return Err(format!("the select has no option with the value or label {want:?}")) };
    if item.disabled {
        return Err(format!("the option {want:?} is disabled"));
    }
    let (row, layer) = (list.rows[i], list.layer);
    v.resolve();
    let (Some(r), Some(l)) = (v.doc.get_node(row), v.doc.get_node(layer)) else { return Err("the list has no box".into()) };
    let (top, bottom) = (r.final_layout().location.y as f64, (r.final_layout().location.y + r.final_layout().size.height) as f64);
    let view = (l.final_layout().size.height - l.final_layout().border.top - l.final_layout().border.bottom) as f64;
    let scroll = l.scroll_offset().y;
    if top < scroll || bottom > scroll + view {
        v.doc.scroll_to(layer, 0.0, top, blitz_dom::ScrollBehavior::Instant);
        v.resolve();
    }
    Ok(row)
}

/// Highlight row `to` of the open list of `v` (by the keys: `keyed`).
fn activate(v: &mut BlitzView, to: usize, keyed: bool) {
    let Some(list) = v.list.as_mut() else { return };
    let from = list.active;
    list.active = Some(to);
    if keyed {
        list.keyed = Some(to);
    }
    if from == Some(to) {
        return;
    }
    let mut changes = Vec::new();
    for (i, on) in from.map(|f| (f, false)).into_iter().chain([(to, true)]) {
        let item = &list.items[i];
        changes.push((list.rows[i], row_css(item, on), on, item.is_group));
    }
    {
        let mut m = v.doc.mutate();
        for (row, css, on, group) in changes {
            m.set_attribute(row, QualName::new(None, ns!(), LocalName::from("style")), &css);
            if !group {
                m.set_attribute(row, QualName::new(None, ns!(), LocalName::from("aria-selected")), if on { "true" } else { "false" });
            }
        }
    }
    v.resolve();
    reveal(v);
    v.mark_dirty();
}

/// Take the list of `v` away, with no event.
fn close_now(v: &mut BlitzView) {
    let Some(list) = v.list.take() else { return };
    v.doc.hide_popover(list.layer);
    if v.doc.get_node(list.layer).is_some() {
        v.doc.mutate().remove_and_drop_node(list.layer);
    }
    if v.doc.get_node(list.select).is_some() {
        v.doc.set_select_open(list.select, false);
    }
    v.mark_dirty();
}

/// Close the list of window `k`. `choose`: the row to choose (`input`, then `change` at the
/// select when its option changes); what the router recorded.
fn close(k: usize, choose: Option<usize>) -> Vec<Pending> {
    let Some(v) = ui::win(k) else { return Vec::new() };
    let Some(list) = v.list.as_ref() else { return Vec::new() };
    let (select, option) = (list.select, choose.map(|i| list.items[i].node));
    close_now(v);
    let Some(option) = option else { return Vec::new() };
    let Some(value) = v.doc.choose_select_option(select, option) else { return Vec::new() };
    v.mark_dirty();
    let mut p = ui::deliver_dom(k, DomEvent::new(select, DomEventData::Input(BlitzInputEvent { value: value.clone() }), EventDispatchSource::UserAgent));
    p.extend(ui::deliver_dom(k, DomEvent::new(select, DomEventData::Change(BlitzInputEvent { value }), EventDispatchSource::UserAgent)));
    p
}

/// The row the keys moved to, for a close that chooses it (Chromium).
fn keyed(k: usize) -> Option<usize> {
    ui::win(k).and_then(|v| v.list.as_ref()).and_then(|l| l.keyed.filter(|&i| Some(i) != l.chosen))
}

/// Close the list of window `k` as a resize or the window losing the focus does: the row the
/// keys moved to is chosen. What the router recorded.
pub fn dismiss(k: usize) -> Vec<Pending> {
    let row = keyed(k).filter(|_| !crate::store::mutant("select-dismiss-unchosen"));
    close(k, row)
}

/// Whether window `k` shows a list.
pub fn is_open(k: usize) -> bool {
    ui::win(k).is_some_and(|v| v.list.is_some())
}

/// The row of the list under the page point (`x`, `y`): `Some(None)` on the list but on no
/// row, `None` off the list.
fn row_at(v: &mut BlitzView, x: f32, y: f32) -> Option<Option<usize>> {
    let list = v.list.as_ref()?;
    let hit = v.doc.hit(x, y)?.node_id;
    let mut at = Some(hit);
    let mut row = None;
    while let Some(n) = at {
        if n == list.layer {
            return Some(row);
        }
        if let Some(i) = list.rows.iter().position(|&r| r == n) {
            row = Some(i);
        }
        at = v.doc.get_node(n).and_then(|node| node.parent);
    }
    None
}

/// What the open list of window `k` does with `ev`, before Blitz sees it: the events it
/// caused, and whether Blitz gets `ev` too (a press or a wheel outside the list, which closes
/// it; any event when no list is open). `pressed`: set to the select a press closed the list
/// of (that press opens no list again).
pub fn intercept(k: usize, ev: &UiEvent, pressed: &mut Option<NodeId>) -> (Vec<Pending>, bool) {
    let Some(v) = ui::win(k) else { return (Vec::new(), true) };
    if v.list.is_none() {
        return (Vec::new(), true);
    }
    v.resolve();
    match ev {
        UiEvent::KeyDown(e) => (key(k, e), false),
        UiEvent::KeyUp(_) | UiEvent::Ime(_) | UiEvent::AppleStandardKeybinding(_) | UiEvent::Paste(_) => (Vec::new(), false),
        UiEvent::PointerMove(e) => match row_at(v, e.page_x(), e.page_y()) {
            Some(Some(i)) => {
                if v.list.as_ref().is_some_and(|l| !l.items[i].is_group && !l.items[i].disabled) {
                    activate(v, i, false);
                }
                (Vec::new(), false)
            }
            Some(None) => (Vec::new(), false),
            None => (Vec::new(), true),
        },
        UiEvent::PointerDown(e) => match row_at(v, e.page_x(), e.page_y()) {
            Some(_) => (Vec::new(), false),
            None => {
                *pressed = v.list.as_ref().map(|l| l.select);
                (dismiss(k), !crate::store::mutant("select-press-kept"))
            }
        },
        UiEvent::PointerUp(e) => match row_at(v, e.page_x(), e.page_y()) {
            Some(Some(i)) => {
                let can = v.list.as_ref().is_some_and(|l| !l.items[i].is_group && !l.items[i].disabled);
                if can { (close(k, Some(i)), false) } else { (Vec::new(), false) }
            }
            Some(None) => (Vec::new(), false),
            None => (Vec::new(), true),
        },
        UiEvent::Wheel(e) => match row_at(v, e.page_x(), e.page_y()) {
            Some(_) => (Vec::new(), true),
            None => (dismiss(k), true),
        },
        UiEvent::PointerCancel(_) | UiEvent::PointerLeave(_) => (Vec::new(), true),
    }
}

/// A key on the open list of window `k`.
fn key(k: usize, e: &BlitzKeyEvent) -> Vec<Pending> {
    if e.state != KeyState::Pressed {
        return Vec::new();
    }
    let Some(v) = ui::win(k) else { return Vec::new() };
    let Some(list) = v.list.as_mut() else { return Vec::new() };
    let mods = e.modifiers;
    let from = list.active.map_or(-1, |i| i as isize);
    let len = list.items.len() as isize;
    let to = match &e.key {
        Key::Named(NamedKey::Enter | NamedKey::Tab) => {
            let row = list.active.filter(|&i| !list.items[i].is_group && !list.items[i].disabled);
            return close(k, row);
        }
        Key::Named(NamedKey::Escape) => return dismiss(k),
        Key::Named(NamedKey::ArrowDown | NamedKey::ArrowUp) if mods.alt() => return dismiss(k),
        Key::Named(_) if mods.alt() || mods.ctrl() || mods.meta() || mods.shift() => return Vec::new(),
        Key::Named(NamedKey::ArrowDown) => select_next_index(&list.items, from, 1, 1),
        Key::Named(NamedKey::ArrowUp) => select_next_index(&list.items, from, -1, 1),
        Key::Named(NamedKey::Home) => select_next_index(&list.items, -1, 1, 1),
        Key::Named(NamedKey::End) => select_next_index(&list.items, len, -1, 1),
        Key::Named(NamedKey::PageDown) => select_next_index(&list.items, from, 1, list.page),
        Key::Named(NamedKey::PageUp) => select_next_index(&list.items, from, -1, list.page),
        Key::Character(text) if !mods.alt() && !mods.ctrl() && !mods.meta() => {
            let mut chars = text.chars();
            let (Some(c), None) = (chars.next(), chars.next()) else { return Vec::new() };
            match list.typeahead.search(&list.items, list.active, c) {
                Some(i) => i as isize,
                None => return Vec::new(),
            }
        }
        _ => return Vec::new(),
    };
    if to >= 0 && to < len && Some(to as usize) != list.active {
        activate(v, to as usize, true);
    }
    Vec::new()
}

/// After the app's update (the end of a pass): the open list of each window follows its select.
/// It closes with no event when the select left the document or is disabled; when the focus
/// left the select it closes as a dismiss does; when the options changed, its rows follow
/// them (the active row stays on its option). What the router recorded.
pub fn refresh(k: usize) -> Vec<Pending> {
    let Some(v) = ui::win(k) else { return Vec::new() };
    let Some(list) = v.list.as_ref() else { return Vec::new() };
    let select = list.select;
    let gone = !v.doc.get_node(select).is_some_and(|n| n.flags.is_in_document());
    if gone || v.doc.is_in_disabled_form_control(select) {
        close_now(v);
        return Vec::new();
    }
    if v.doc.get_focussed_node_id() != Some(select) {
        return dismiss(k);
    }
    let items = v.doc.select_items(select);
    if items == list.items {
        return Vec::new();
    }
    let mut list = v.list.take().unwrap();
    let node_of = |i: Option<usize>| i.map(|i| list.items[i].node);
    let index_of = |n: Option<NodeId>| n.and_then(|n| items.iter().position(|item| item.node == n));
    let (active, keyed) = (index_of(node_of(list.active)), index_of(node_of(list.keyed)));
    let chosen = v.doc.selected_option(select);
    list.chosen = items.iter().position(|item| Some(item.node) == chosen);
    list.active = active.or(list.chosen);
    list.keyed = keyed;
    list.items = items;
    fill(v, &mut list);
    v.list = Some(list);
    lay_out(v);
    Vec::new()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The placement at the window's edges (800 x 600): below, flipped above, clamped, moved
    /// left, as wide as the box.
    #[test]
    fn the_list_stays_in_the_window() {
        let vp = (800.0, 600.0);
        // Below the box, as wide as it at least
        assert_eq!(place((10.0, 10.0, 100.0, 20.0), (80.0, 100.0), vp), (10.0, 30.0, 100.0, 100.0));
        assert_eq!(place((10.0, 10.0, 100.0, 20.0), (150.0, 100.0), vp), (10.0, 30.0, 150.0, 100.0));
        // No room below, more above: above the box
        assert_eq!(place((10.0, 550.0, 100.0, 20.0), (80.0, 100.0), vp), (10.0, 450.0, 100.0, 100.0));
        // Too tall for either side: the larger one, clamped
        assert_eq!(place((10.0, 400.0, 100.0, 20.0), (80.0, 500.0), vp), (10.0, 0.0, 100.0, 400.0));
        assert_eq!(place((10.0, 150.0, 100.0, 20.0), (80.0, 500.0), vp), (10.0, 170.0, 100.0, 430.0));
        // As much room below as above: below
        assert_eq!(place((10.0, 290.0, 100.0, 20.0), (80.0, 500.0), vp), (10.0, 310.0, 100.0, 290.0));
        // Near the right edge: moved left to end in the window
        assert_eq!(place((750.0, 10.0, 40.0, 20.0), (120.0, 100.0), vp), (680.0, 30.0, 120.0, 100.0));
        // Wider than the window: the window's width from its left edge
        assert_eq!(place((50.0, 10.0, 40.0, 20.0), (900.0, 100.0), vp), (0.0, 30.0, 800.0, 100.0));
        // A box partly left of the window: the list starts in it
        assert_eq!(place((-30.0, 10.0, 100.0, 20.0), (80.0, 100.0), vp), (0.0, 30.0, 100.0, 100.0));
    }
}
