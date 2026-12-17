//! The lazy `{#each}` on the Blitz host (WN4, docs/GUIDE.md "Lazy lists"). The engine mounts the
//! rows at places `[start, end)` of the list and keeps the row that holds the focus; the host owns
//! the window, and this is the Blitz host of it (the web host is `www/runtime.js`, the same
//! duties over the Blitz DOM and the Taffy layout).
//!
//! The engine sends one LAZY record (`engine::LazyRec`) after each refresh of a lazy slot
//! (`view::flush` gives it to `record`). `pump` runs after the events of a step or of a turn of the
//! window loop: for each lazy each (a "slot": block handle and slot number) it
//!
//! - finds the scroll box: the nearest ancestor of the each's parent (the parent too) whose
//!   `overflow-y` is `auto`, `scroll` or `overlay`, else the document;
//! - measures the rows, by place. A row's height is its distance to the next row (so margins and
//!   gaps count), or its own box for the pinned row. An unmeasured row has the mean of the
//!   measured ones;
//! - sizes the spacers (class `boink-spacer`, `aria-hidden`; they are in the Blitz document only:
//!   the text DOM and the render law do not see them): a top one before the first row, a gap one
//!   beside the pinned row when it is out of the places, a bottom one after the each's anchor, and
//!   zero-height fillers after a spacer so that `:nth-child(An+B)` holds for each `A` that divides
//!   `stripe`;
//! - pins the row that holds the focus;
//! - finds the places in view and, when they are not the mounted ones, asks the engine for them
//!   (`engine::lazy_range`; at most three passes for each call, so the first frame has the right
//!   rows);
//! - keeps the first row in view at its place on the screen when rows come in or go above it;
//! - gives the range event (`onrange`) when the rows in view changed since the last one.
//!
//! `scroll_to` is `Ctx.scroll_to!` and `goto_first` the spec step `scroll`.
//!
//! The state is main-stack only. `pump`, `scroll_to` and the steps take it out of its cell
//! while they run and never call `ui::run` with it, so a range handler that scrolls works.

use crate::blitzview::BlitzView;
use crate::engine::{self, LazyRec, NONE};
use crate::router::Pending;
use crate::{ui, view};
use blitz_dom::{Attribute, LocalName, Node, NodeId, Point, QualName, ScrollBehavior, local_name, ns};
use std::collections::BTreeMap;
use std::sync::Mutex;

/// The class of the host's own elements.
const SPACER: &str = "boink-spacer";
const SPACER_CSS: &str = "flex: none; margin: 0; padding: 0; border: 0; overflow-anchor: none; list-style: none";

/// Whether `n` is a spacer or a filler of a lazy each.
pub fn is_spacer(n: &Node) -> bool {
    // The host's own nodes carry `data-boink-lazy`: a windowed each (`Html.each_window`) has app
    // nodes of the same class, which are part of the render law.
    n.attr(local_name!("class")) == Some(SPACER) && n.attr(LocalName::from("data-boink-lazy")).is_some()
}

/// A spacer, its fillers, and the node whose height is the spacer's (the `td` of a `tr`).
#[derive(Clone)]
struct Group {
    el: NodeId,
    hh: NodeId,
    fill: Vec<NodeId>,
    /// The height last written, as text.
    h: String,
}

struct Slot {
    bh: u32,
    si: u32,
    win: usize,
    anchor: NodeId,
    parent: NodeId,
    /// The scroll box, or the document (`doc_box`).
    box_: NodeId,
    doc_box: bool,
    /// The measured heights by place, their sum, and the sorted places with the running sums.
    map: BTreeMap<u32, f64>,
    sum: f64,
    keys: Vec<u32>,
    pre: Vec<f64>,
    dirty: bool,
    top: Group,
    gap: Group,
    bot: Group,
    /// The first node of each kid.
    kn: Vec<NodeId>,
    len: u32,
    at: u32,
    to: u32,
    pin: u32,
    shift: i32,
    range: u32,
    overscan: u32,
    stripe: u32,
    /// The rows in view: the first place and the last (-1: none).
    va: u32,
    vb: i64,
    /// The last range data sent.
    sent: String,
    /// The box's top below its border, its scroll offset and the height of its view.
    bt: f64,
    st: f64,
    vh: f64,
    /// The scroll offset when the anchor row was kept, that row and its top in the box.
    st0: f64,
    ael: Option<NodeId>,
    atop: f64,
    /// The elements before the top spacer.
    c0: i64,
}

struct State {
    slots: Vec<Slot>,
}

static STATE: Mutex<Option<State>> = Mutex::new(None);
static RECS: Mutex<Vec<LazyRec>> = Mutex::new(Vec::new());

/// A LAZY record (`view::flush`): `pump` takes it.
pub fn record(r: &LazyRec) {
    RECS.lock().unwrap().push(r.clone());
}

/// Whether the host has a lazy each (or has a record that makes one): an app with none does no
/// lazy work.
fn active() -> bool {
    !RECS.lock().unwrap().is_empty() || STATE.lock().unwrap().as_ref().is_some_and(|s| !s.slots.is_empty())
}

fn take() -> State {
    STATE.lock().unwrap().take().unwrap_or(State { slots: Vec::new() })
}

fn put_back(st: State) {
    *STATE.lock().unwrap() = Some(st);
}

// ---------------------------------------------------------------------------------------------
// Heights
// ---------------------------------------------------------------------------------------------

impl Slot {
    fn set_h(&mut self, p: u32, h: f64) {
        let o = self.map.insert(p, h);
        if o == Some(h) {
            return;
        }
        self.sum += h - o.unwrap_or(0.0);
        self.dirty = true;
    }

    fn mean(&self) -> f64 {
        if self.map.is_empty() { 24.0 } else { self.sum / self.map.len() as f64 }
    }

    /// The offset of place `p` from the first place: measured rows by their height, the others by the mean.
    fn off(&mut self, p: u32) -> f64 {
        // The spec gate's host mutant (M13, scripts/spec-driver.sh): every row has the height of the
        // first measured row, the measured ones too.
        if crate::store::mutant("lazy-first-row-height") {
            return p as f64 * self.map.values().next().copied().unwrap_or(24.0);
        }
        if self.dirty {
            self.keys = self.map.keys().copied().collect();
            self.pre = Vec::with_capacity(self.keys.len() + 1);
            let mut acc = 0.0;
            self.pre.push(acc);
            for k in &self.keys {
                acc += self.map[k];
                self.pre.push(acc);
            }
            self.dirty = false;
        }
        let lo = self.keys.partition_point(|&k| k < p);
        self.pre[lo] + (p as f64 - lo as f64) * self.mean()
    }

    /// The place that holds the offset `y`.
    fn place_at(&mut self, y: f64) -> u32 {
        let (mut lo, mut hi) = (0u32, self.len.saturating_sub(1));
        while lo < hi {
            let m = (lo + hi).div_ceil(2);
            if self.off(m) <= y {
                lo = m;
            } else {
                hi = m - 1;
            }
        }
        lo
    }

    /// The rows moved by `by` places (a list write that moved the first row in view).
    fn rekey(&mut self, by: i32) {
        let old = std::mem::take(&mut self.map);
        self.sum = 0.0;
        for (p, h) in old {
            let q = p as i64 + by as i64;
            if q >= 0 {
                self.set_h(q as u32, h);
            }
        }
        self.dirty = true;
    }

    fn above(&self) -> bool {
        self.pin != NONE && self.pin < self.at
    }

    fn below(&self) -> bool {
        self.pin != NONE && self.pin >= self.to
    }

    /// The place of kid `k`: the pinned row first when it is above the places, last when below.
    fn place_of_kid(&self, k: usize) -> u32 {
        if self.above() {
            if k == 0 { self.pin } else { self.at + k as u32 - 1 }
        } else if self.below() && k + 1 == self.kn.len() {
            self.pin
        } else {
            self.at + k as u32
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Geometry
// ---------------------------------------------------------------------------------------------

fn kids_of(v: &BlitzView, p: NodeId) -> Vec<NodeId> {
    v.doc.get_node(p).map(|n| n.children.iter().copied().collect()).unwrap_or_default()
}

fn is_el(v: &BlitzView, n: NodeId) -> bool {
    v.doc.get_node(n).is_some_and(|x| x.is_element())
}

fn is_spacer_at(v: &BlitzView, n: NodeId) -> bool {
    v.doc.get_node(n).is_some_and(is_spacer)
}

fn rect(v: &BlitzView, n: NodeId) -> (f64, f64) {
    v.doc.get_client_bounding_rect(n).map_or((0.0, 0.0), |r| (r.y, r.height))
}

/// The box's top (below its border) and scroll offset, and the height of its view.
fn geo(v: &mut BlitzView, s: &mut Slot) {
    v.resolve();
    let lh = v.logical_size().1;
    if s.doc_box {
        s.bt = 0.0;
        s.st = v.doc.viewport_scroll().y;
        s.vh = lh;
    } else if let Some(n) = v.doc.get_node(s.box_) {
        s.bt = rect(v, s.box_).0 + n.final_layout().border.top as f64;
        s.st = n.scroll_offset().y;
        s.vh = (n.client_height() as f64).min(lh);
    }
}

/// The position of `el` in the box's scrolled content.
fn ypos(v: &BlitzView, s: &Slot, el: NodeId) -> f64 {
    rect(v, el).0 - s.bt + s.st
}

/// The first element at or after `n` among the siblings `sib` that is not a spacer.
fn first_el(v: &BlitzView, sib: &[NodeId], n: NodeId) -> Option<NodeId> {
    let at = sib.iter().position(|&c| c == n)?;
    sib[at..].iter().copied().find(|&c| is_el(v, c) && !is_spacer_at(v, c))
}

fn in_tree(v: &BlitzView, n: NodeId) -> bool {
    v.doc.get_node(n).is_some_and(|x| x.parent.is_some())
}

fn measure(v: &mut BlitzView, s: &mut Slot) {
    geo(v, s);
    let sib = kids_of(v, s.parent);
    let leaving = ui::all().leaving_nodes(s.win);
    let last = s.kn.len();
    for k in 0..last {
        let Some(el) = first_el(v, &sib, s.kn[k]) else { continue };
        let pinned = (s.above() && k == 0) || (s.below() && k + 1 == last);
        let el_at = sib.iter().position(|&c| c == el).unwrap_or(0);
        let h;
        if pinned {
            let mut end = el;
            for &n in &sib[el_at + 1..] {
                if Some(n) == s.kn.get(k + 1).copied() || n == s.anchor || is_spacer_at(v, n) {
                    break;
                }
                if is_el(v, n) {
                    end = n;
                }
            }
            let (t, _) = rect(v, el);
            let (et, eh) = rect(v, end);
            h = et + eh - t;
        } else {
            let next = if k + 1 < last && !(s.below() && k + 2 == last) {
                first_el(v, &sib, s.kn[k + 1])
            } else if s.below() {
                Some(s.gap.el)
            } else {
                Some(s.bot.el)
            };
            match next.filter(|&x| in_tree(v, x)) {
                Some(x) => {
                    let mut d = ypos(v, s, x) - ypos(v, s, el);
                    // The rows that are leaving (an outro) between this row and the next are not its height.
                    let x_at = sib.iter().position(|&c| c == x).unwrap_or(sib.len());
                    if x_at > el_at {
                        for &n in &sib[el_at + 1..x_at] {
                            if is_el(v, n) && leaving.contains(&n) && !is_spacer_at(v, n) {
                                d -= rect(v, n).1;
                            }
                        }
                    }
                    h = d;
                }
                // No spacer after the last row yet (the first pass): its own box.
                None => h = rect(v, el).1,
            }
        }
        if h > 0.0 {
            let p = s.place_of_kid(k);
            s.set_h(p, h);
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Spacers and fillers
// ---------------------------------------------------------------------------------------------

fn attr(name: &str, value: &str) -> Attribute {
    Attribute { name: QualName::new(None, ns!(), LocalName::from(name)), value: value.to_string() }
}

/// A new spacer (or, with `filler`, a filler) for a list in `parent`: a `tr` in a table, an `li` in a
/// list, else a `div`. The second node is the one that has the height.
fn spacer(v: &mut BlitzView, parent: NodeId, filler: bool) -> (NodeId, NodeId) {
    let tag = match v.doc.get_node(parent).and_then(|n| n.element_data()).map(|e| e.name.local.to_string()).as_deref() {
        Some("table" | "tbody" | "thead" | "tfoot") => "tr",
        Some("ul" | "ol") => "li",
        _ => "div",
    };
    let css = if filler { "display: none" } else { SPACER_CSS };
    let mut m = v.doc.mutate();
    let el = m.create_element(QualName::new(None, ns!(html), LocalName::from(tag)), vec![attr("class", SPACER), attr("aria-hidden", "true"), attr("data-boink-lazy", ""), attr("style", css)]);
    if tag == "tr" && !filler {
        let td = m.create_element(QualName::new(None, ns!(html), LocalName::from("td")), vec![attr("style", "padding: 0; border: 0")]);
        m.append_children(el, &[td]);
        return (el, td);
    }
    (el, el)
}

fn group(v: &mut BlitzView, parent: NodeId) -> Group {
    let (el, hh) = spacer(v, parent, false);
    Group { el, hh, fill: Vec::new(), h: String::new() }
}

fn high(v: &mut BlitzView, g: &mut Group, h: f64) {
    let text = format!("{}px", (h.max(0.0) * 100.0).round() / 100.0);
    if g.h != text {
        v.doc.mutate().set_style_property(g.hh, "height", &text);
        g.h = text;
    }
}

fn detach(v: &mut BlitzView, n: NodeId) {
    if in_tree(v, n) {
        v.doc.mutate().remove_node(n);
    }
}

fn next_of(v: &BlitzView, parent: NodeId, n: NodeId) -> Option<NodeId> {
    let kids = kids_of(v, parent);
    let at = kids.iter().position(|&c| c == n)?;
    kids.get(at + 1).copied()
}

#[derive(Clone, Copy, PartialEq)]
enum Which {
    Top,
    Gap,
}

/// `Which` group, and its fillers, right before `reference`; the fillers make the row at `place` the
/// child that the same row has in the list with no spacer, modulo `stripe`.
fn put(v: &mut BlitzView, s: &mut Slot, which: Which, reference: NodeId, place: u32) {
    let sib = kids_of(v, s.parent);
    let mut g = if which == Which::Top { s.top.clone() } else { s.gap.clone() };
    let mut c = 0i64;
    for &n in &sib {
        if n == reference {
            break;
        }
        if is_el(v, n) && n != g.el && !g.fill.contains(&n) {
            c += 1;
        }
    }
    // The elements before the top spacer: the same in the list with no spacer.
    if which == Which::Top {
        s.c0 = c;
    }
    let stripe = s.stripe as i64;
    let want = if stripe > 1 { (((s.c0 + place as i64 - 1 - c) % stripe) + stripe) % stripe } else { 0 } as usize;
    while g.fill.len() > want {
        let f = g.fill.pop().unwrap();
        detach(v, f);
    }
    while g.fill.len() < want {
        g.fill.push(spacer(v, s.parent, true).0);
    }
    let seq: Vec<NodeId> = std::iter::once(g.el).chain(g.fill.iter().copied()).collect();
    let mut r = reference;
    for &n in seq.iter().rev() {
        let placed = v.doc.get_node(n).is_some_and(|x| x.parent == Some(s.parent)) && next_of(v, s.parent, n) == Some(r);
        if !placed {
            v.doc.mutate().insert_nodes_before(r, &[n]);
        }
        r = n;
    }
    *(if which == Which::Top { &mut s.top } else { &mut s.gap }) = g;
}

fn layout(v: &mut BlitzView, s: &mut Slot) {
    let (at, to, pin, len) = (s.at, s.to, s.pin, s.len);
    let (top, gap, bot);
    if s.above() {
        top = s.off(pin);
        gap = s.off(at) - s.off(pin + 1);
        bot = s.off(len) - s.off(to);
    } else if s.below() {
        top = s.off(at);
        gap = s.off(pin) - s.off(to);
        bot = s.off(len) - s.off(pin + 1);
    } else {
        top = s.off(at);
        gap = 0.0;
        bot = s.off(len) - s.off(to);
    }
    let (mut tg, mut gg, mut bg) = (s.top.clone(), s.gap.clone(), s.bot.clone());
    high(v, &mut tg, top);
    high(v, &mut gg, gap);
    high(v, &mut bg, bot);
    s.top = tg;
    s.gap = gg;
    s.bot = bg;
    let first = s.kn.first().copied().unwrap_or(s.anchor);
    put(v, s, Which::Top, first, if s.above() { pin } else { at });
    if s.above() {
        let r = s.kn.get(1).copied().unwrap_or(s.anchor);
        put(v, s, Which::Gap, r, at);
    } else if s.below() {
        let r = s.kn.last().copied().unwrap_or(s.anchor);
        put(v, s, Which::Gap, r, pin);
    } else {
        let els: Vec<NodeId> = std::iter::once(s.gap.el).chain(s.gap.fill.iter().copied()).collect();
        for n in els {
            detach(v, n);
        }
        s.gap.fill.clear();
    }
    let after = next_of(v, s.parent, s.anchor);
    let at_anchor = v.doc.get_node(s.bot.el).is_some_and(|x| x.parent == Some(s.parent));
    if !at_anchor || next_of(v, s.parent, s.anchor) != Some(s.bot.el) {
        match after {
            Some(n) => v.doc.mutate().insert_nodes_before(n, &[s.bot.el]),
            None => v.doc.mutate().append_children(s.parent, &[s.bot.el]),
        }
    }
    v.mark_dirty();
}

// ---------------------------------------------------------------------------------------------
// The places in view, scrolling
// ---------------------------------------------------------------------------------------------

fn view_places(v: &mut BlitzView, s: &mut Slot) -> (u32, i64) {
    geo(v, s);
    if s.len == 0 {
        return (0, -1);
    }
    let y = s.st - ypos(v, s, s.top.el);
    // A row is in view when more than half a pixel of it is.
    let a = s.place_at(y.max(0.0) + 0.5);
    let b = s.place_at((y + s.vh - 0.5).max(0.0));
    (a, b as i64)
}

fn scroll_at(v: &mut BlitzView, s: &mut Slot, to: f64) {
    v.resolve();
    if s.doc_box {
        let p = v.doc.viewport_scroll();
        v.doc.set_viewport_scroll(Point { x: p.x, y: to });
        s.st = v.doc.viewport_scroll().y;
    } else {
        let x = v.doc.get_node(s.box_).map_or(0.0, |n| n.scroll_offset().x);
        v.doc.scroll_to(s.box_, x, to, ScrollBehavior::Instant);
        s.st = v.doc.get_node(s.box_).map_or(0.0, |n| n.scroll_offset().y);
    }
    s.st0 = s.st;
    s.ael = None;
    v.mark_dirty();
}

/// Keep the first row in view at its place on the screen (CSS scroll anchoring, in this host: the
/// places that the spacers estimate move). Only when nothing scrolled.
fn restore(v: &mut BlitzView, s: &mut Slot) {
    let Some(el) = s.ael else { return };
    if !in_tree(v, el) {
        return;
    }
    geo(v, s);
    if s.st != s.st0 {
        return;
    }
    let d = rect(v, el).0 - s.bt - s.atop;
    if d.abs() >= 1.0 {
        let to = s.st + d;
        scroll_at(v, s, to);
    }
}

fn keep(v: &mut BlitzView, s: &mut Slot) {
    geo(v, s);
    s.st0 = s.st;
    s.ael = None;
    // At the top of the box nothing is anchored (as CSS scroll anchoring): a row inserted above shows.
    if s.st <= 0.0 {
        return;
    }
    let sib = kids_of(v, s.parent);
    for k in 0..s.kn.len() {
        if let Some(el) = first_el(v, &sib, s.kn[k]) {
            let (t, h) = rect(v, el);
            if t + h > s.bt + 0.5 {
                s.ael = Some(el);
                s.atop = t - s.bt;
                break;
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// A pass
// ---------------------------------------------------------------------------------------------

/// Apply a LAZY record to its slot.
fn apply(s: &mut Slot, r: &LazyRec) {
    s.len = r.len;
    s.at = r.start;
    s.to = r.end;
    s.pin = r.pin;
    s.shift += r.shift;
    s.range = r.range;
    s.overscan = r.overscan;
    s.stripe = r.stripe;
    s.kn = r.kids.iter().filter_map(|&h| ui::all().node_of(h).map(|(_, n)| n)).collect();
}

/// The records of slot `s` since the last time, in order.
fn absorb_into(s: &mut Slot) {
    let mine: Vec<LazyRec> = {
        let mut q = RECS.lock().unwrap();
        let (mine, rest): (Vec<LazyRec>, Vec<LazyRec>) = std::mem::take(&mut *q).into_iter().partition(|r| r.block == s.bh && r.slot == s.si);
        *q = rest;
        mine
    };
    for r in mine {
        apply(s, &r);
    }
}

/// Ask the engine for places `[start, end)`; `a` is the place of the first row in view.
fn ask(v: &mut BlitzView, s: &mut Slot, start: u32, end: u32, a: u32) {
    engine::lazy_range(s.bh, s.si, start, end, a);
    view::flush();
    absorb_into(s);
    // The spacers for the new places before any layout: with the old ones the content would be
    // shorter for a moment, and the box would clamp its scroll offset to it.
    layout(v, s);
}

/// The kid that holds the focus (its number), or None.
fn kid_of(v: &BlitzView, s: &Slot) -> Option<usize> {
    let mut n = v.doc.get_focussed_node_id()?;
    loop {
        let node = v.doc.get_node(n)?;
        if node.parent == Some(s.parent) {
            break;
        }
        n = node.parent?;
    }
    if is_spacer_at(v, n) || n == s.anchor {
        return None;
    }
    let sib = kids_of(v, s.parent);
    let at = sib.iter().position(|&c| c == n)?;
    // The row precedes the anchor.
    if at >= sib.iter().position(|&c| c == s.anchor)? {
        return None;
    }
    (0..s.kn.len()).rev().find(|&k| sib.iter().position(|&c| c == s.kn[k]).is_some_and(|p| p <= at))
}

fn pin(v: &mut BlitzView, s: &mut Slot) {
    let k = kid_of(v, s);
    let place = k.map_or(NONE, |k| s.place_of_kid(k));
    if place == s.pin {
        return;
    }
    if engine::lazy_pin(s.bh, s.si, k.map_or(NONE, |k| k as u32)) {
        view::flush();
        absorb_into(s);
        layout(v, s);
    }
}

fn settle(s: &mut Slot) {
    let Some(v) = ui::win(s.win) else { return };
    absorb_into(s);
    pin(v, s);
    if s.shift != 0 {
        s.rekey(s.shift);
        s.shift = 0;
    }
    restore(v, s);
    for _ in 0..3 {
        measure(v, s);
        layout(v, s);
        let (a, b) = view_places(v, s);
        s.va = a;
        s.vb = b;
        let (start, end) = if s.len > 0 { (a.saturating_sub(s.overscan), s.len.min((b + 1) as u32 + s.overscan)) } else { (0, 0) };
        if start == s.at && end == s.to {
            break;
        }
        ask(v, s, start, end, a);
    }
    keep(v, s);
}

/// The range event: the rows in view, when they changed since the last one.
fn emit(s: &mut Slot, out: &mut Vec<Pending>) {
    if s.range == NONE {
        return;
    }
    let data = if s.len > 0 { format!("{} {} {} {}", s.va, s.vb + 1, s.len, if s.pin == NONE { "-".to_string() } else { s.pin.to_string() }) } else { "0 0 0 -".to_string() };
    if data == s.sent {
        return;
    }
    s.sent = data.clone();
    out.push(Pending::Fire { kind: "range".into(), block: s.bh, sub: s.range, data });
}

// ---------------------------------------------------------------------------------------------
// Slots
// ---------------------------------------------------------------------------------------------

/// The nearest ancestor of `from` (itself too) with `overflow-y` `auto`, `scroll` or `overlay`.
fn box_of(v: &BlitzView, from: NodeId) -> Option<NodeId> {
    let mut at = Some(from);
    while let Some(n) = at {
        let node = v.doc.get_node(n)?;
        if !node.is_element() || matches!(node.element_data().map(|e| &*e.name.local), Some("body" | "html")) {
            return None;
        }
        if node.primary_styles().is_some_and(|st| matches!(format!("{:?}", st.get_box().overflow_y).as_str(), "Auto" | "Scroll")) {
            return Some(n);
        }
        at = node.parent;
    }
    None
}

fn create(r: &LazyRec) -> Option<Slot> {
    let (win, anchor) = ui::all().node_of(r.anchor)?;
    let v = ui::win(win)?;
    v.resolve();
    let parent = v.doc.get_node(anchor)?.parent?;
    let box_ = box_of(v, parent);
    let (top, gap, bot) = (group(v, parent), group(v, parent), group(v, parent));
    Some(Slot {
        bh: r.block,
        si: r.slot,
        win,
        anchor,
        parent,
        box_: box_.unwrap_or(v.body),
        doc_box: box_.is_none(),
        map: BTreeMap::new(),
        sum: 0.0,
        keys: Vec::new(),
        pre: Vec::new(),
        dirty: true,
        top,
        gap,
        bot,
        kn: Vec::new(),
        len: 0,
        at: 0,
        to: 0,
        pin: NONE,
        shift: 0,
        range: NONE,
        overscan: 4,
        stripe: 2,
        va: 0,
        vb: -1,
        sent: String::new(),
        bt: 0.0,
        st: 0.0,
        vh: 0.0,
        st0: 0.0,
        ael: None,
        atop: 0.0,
        c0: 0,
    })
}

/// The spacers and the fillers of a slot that is gone leave the document.
fn drop_slot(mut s: Slot) {
    let Some(v) = ui::win(s.win) else { return };
    let mut all = vec![s.top.el, s.gap.el, s.bot.el];
    all.extend(s.top.fill.drain(..));
    all.extend(s.gap.fill.drain(..));
    for n in all {
        detach(v, n);
    }
}

fn gone(s: &Slot) -> bool {
    ui::win(s.win).is_none_or(|v| v.doc.get_node(s.anchor).is_none_or(|n| !n.flags.is_in_document()))
}

/// Make a slot of each new record and give the others theirs; the slots whose each is gone go.
fn absorb(st: &mut State) {
    let recs: Vec<LazyRec> = RECS.lock().unwrap().clone();
    let (dead, live): (Vec<Slot>, Vec<Slot>) = std::mem::take(&mut st.slots).into_iter().partition(gone);
    st.slots = live;
    for s in dead {
        drop_slot(s);
    }
    for r in &recs {
        let Some((_, anchor)) = ui::all().node_of(r.anchor) else { continue };
        let at = st.slots.iter().position(|s| s.bh == r.block && s.si == r.slot);
        match at {
            Some(i) if st.slots[i].anchor != anchor => {
                let old = st.slots.remove(i);
                drop_slot(old);
                if let Some(n) = create(r) {
                    st.slots.push(n);
                }
            }
            Some(_) => {}
            None => {
                if let Some(n) = create(r) {
                    st.slots.push(n);
                }
            }
        }
    }
    for s in st.slots.iter_mut() {
        absorb_into(s);
    }
    // A record for no slot (its anchor is not in a document): dropped.
    RECS.lock().unwrap().clear();
}

/// Size the spacers and ask the engine for the places in view, for every lazy each, after the events
/// of a step or of a turn; the range events go to their handlers. Cheap when the app has no lazy each.
pub fn pump(log: &mut Vec<String>) {
    if !active() || view::v().blitz.is_none() {
        return;
    }
    for _ in 0..16 {
        view::flush();
        let mut fires: Vec<Pending> = Vec::new();
        let mut win = 0;
        let mut st = take();
        absorb(&mut st);
        for s in st.slots.iter_mut() {
            settle(s);
            win = s.win;
            emit(s, &mut fires);
        }
        put_back(st);
        if fires.is_empty() {
            break;
        }
        ui::run(win, fires, log);
    }
    view::flush();
}

// ---------------------------------------------------------------------------------------------
// Scrolling from code
// ---------------------------------------------------------------------------------------------

/// Move the box so that place `p` is at the given alignment (`start`, `center`, `end`, `nearest`):
/// measure and correct, at most three times.
fn goto(s: &mut Slot, p: u32, align: &str) {
    if s.len == 0 {
        return;
    }
    let Some(v) = ui::win(s.win) else { return };
    let p = p.min(s.len - 1);
    for i in 0..3 {
        geo(v, s);
        let r = ypos(v, s, s.top.el);
        let v0 = s.st - r;
        let a = s.off(p);
        let z = s.off(p + 1);
        let y = match align {
            "start" => a,
            "center" => (a + z) / 2.0 - s.vh / 2.0,
            "end" => z - s.vh,
            _ if a < v0 => a,
            _ if z > v0 + s.vh => z - s.vh,
            _ => return,
        };
        let target = (r + y).max(0.0);
        if i > 0 && (target - s.st).abs() < 1.0 {
            return;
        }
        scroll_at(v, s, target);
        settle(s);
    }
}

/// The first lazy each at or in `el` of window `win`: its index in the slots.
fn find(st: &State, win: usize, el: NodeId) -> Option<usize> {
    let v = ui::win(win)?;
    let under = |a: NodeId| {
        let mut at = Some(a);
        while let Some(n) = at {
            if n == el {
                return true;
            }
            at = v.doc.get_node(n).and_then(|x| x.parent);
        }
        false
    };
    // Document order: the path of child numbers from the root.
    let path = |a: NodeId| {
        let mut p = Vec::new();
        let mut at = a;
        while let Some(parent) = v.doc.get_node(at).and_then(|x| x.parent) {
            p.push(v.doc.get_node(parent).and_then(|x| x.children.iter().position(|&c| c == at)).unwrap_or(0));
            at = parent;
        }
        p.reverse();
        p
    };
    (0..st.slots.len()).filter(|&i| st.slots[i].win == win && under(st.slots[i].anchor)).min_by_key(|&i| path(st.slots[i].anchor))
}

/// `Ctx.scroll_to!`: "SELECTOR\nk KEY ALIGN" or "SELECTOR\ni INDEX ALIGN".
pub fn scroll_to(text: &str) {
    let Some((sel, b)) = text.split_once('\n') else { return };
    let Some(sp) = b.rfind(' ') else { return };
    let (arg, align) = (&b[2..sp], &b[sp + 1..]);
    let Ok(list) = ui::all().query_all(sel) else { return };
    let Some(&(win, el)) = list.first() else { return };
    pump_quiet();
    let mut st = take();
    if let Some(i) = find(&st, win, el) {
        let place = if b.starts_with('i') { arg.parse::<u32>().ok() } else { engine::lazy_find(st.slots[i].bh, st.slots[i].si, arg) };
        if let Some(p) = place {
            goto(&mut st.slots[i], p, align);
        }
    }
    put_back(st);
}

/// The slots of the records so far, with no events (a `scroll_to` before the first pump).
fn pump_quiet() {
    view::flush();
    let mut st = take();
    absorb(&mut st);
    for s in st.slots.iter_mut() {
        settle(s);
    }
    put_back(st);
}

/// The spec step `scroll LOC FIRST COUNT`: the box scrolls so that place `first` is at its top; the
/// rows in view are then `[a, e)`.
pub fn goto_first(win: usize, el: NodeId, first: u32) -> Result<(u32, u32), String> {
    pump_quiet();
    let mut st = take();
    let r = match find(&st, win, el) {
        Some(i) => {
            goto(&mut st.slots[i], first, "start");
            let s = &st.slots[i];
            Ok((s.va, (s.vb + 1) as u32))
        }
        None => Err("no lazy each in the element".to_string()),
    };
    put_back(st);
    r
}

/// The spec step `expect-range LOC`: the rows in view `[start, end)` and the length of the list.
pub fn range_of(win: usize, el: NodeId) -> Result<(u32, u32, u32), String> {
    let st = take();
    let r = match find(&st, win, el) {
        Some(i) => {
            let s = &st.slots[i];
            if s.len == 0 { Ok((0, 0, 0)) } else { Ok((s.va, (s.vb + 1) as u32, s.len)) }
        }
        None => Err("no lazy each in the element".to_string()),
    };
    put_back(st);
    r
}
