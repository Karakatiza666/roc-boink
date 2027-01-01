//! The op applier on `blitz-dom` documents (docs/gpu/blitz-design.md 2.4, 5.3): the
//! engine's op buffer applied to Blitz, a port of `runtime.js`'s `apply` with the same
//! handle table semantics as the text DOM (`opdom`, which stays beside it as the engine's
//! renderer-free test bed; `view::flush` feeds both).
//!
//! **One document per window** (milestone M6). `Blitz` holds the windows' documents
//! (`BlitzView`, index 0 is the main window) and one handle table for all of them: a
//! handle is `(window, NodeId)`, since Blitz node ids are per document. An op lands in
//! the document of the handle it names (CLONE and MOVE: of `before`; the end of the
//! root, `before = NONE`, is the main window's `<body>`).
//!
//! - **Windows** are `boink-window` elements (`Window.window` in `platforms/blitz`).
//!   The first one mounted in the main document is the main window: its content stays in
//!   place. Every other one gets a new document: its element stays where the view put
//!   it (it is the window's attribute holder, never painted), and its content moves to the
//!   new document's `<body>`: what a template writes in it, and the anchor of the
//!   `View.show` slot that `Window.window` wraps its content in, so every block the engine
//!   clones before that anchor lands in the window. Removing the element closes the window
//!   (and the windows inside it); removing the main window's element ends the app (the
//!   window loop's rule).
//! - TEMPLATE: the HTML is kept and built once per document and namespace that clones it,
//!   by the host's one reader of the engine's grammar (`fragment::build` into `BlitzSink`:
//!   `create_element`, `create_text_node`, `create_comment_node`, `append_children`; XS1d).
//!   No HTML parser: the reader makes exactly the nodes the engine printed, so markup a
//!   parser would move (text or a `span` in a `table`, `p` in `p`, `a` in `a`) keeps the
//!   view's nesting and the engine's ref paths, as on the web (`runtime.js` `build`) and in
//!   opdom, the reader's other sink. Its detached top-level nodes are the prototype. The
//!   namespace is the one a child of the insertion parent gets (`fragment::Ns::child_of`,
//!   `runtime.js` `childNs`): a part cloned into an `svg` is SVG (desktop work queue Q0), into
//!   `math` MathML, anywhere else and into an HTML integration point (`foreignObject`,
//!   `desc`, `title`, MathML's text elements) HTML. Names follow `runtime.js`: folded to
//!   lowercase on HTML elements, kept on foreign ones, `xlink:NAME` in the xlink namespace
//!   (also for ATTR, PROP and BOOL).
//! - CLONE: `deep_clone_node` of each top-level node, refs resolved as paths from them (the
//!   first step picks the top-level node) by a checked walk (`fragment::resolve`): a ref that
//!   names no node (a name outside the grammar, XS1 (f), or an engine bug) is a fatal error
//!   with the template id, never an index panic. The clones are inserted before the `before`
//!   handle or at the end of the main `<body>`.
//! - TEXT on a comment (a text hole starts as `<!---->`) replaces it with a text node.
//! - PROP `value` on a text input keeps the editor (its caret and an IME composition in
//!   progress) when the value is already the editor's committed text, as `runtime.js` only
//!   sets the property when it differs.
//! - PROP `value` on a `<textarea>` with no editor makes its editor with that text. Blitz makes
//!   a textarea's editor at its first layout, from the text in it, which a bound textarea has
//!   not (the engine writes the `value` attribute; the DOM's `value` is not a child).
//! - BOOL `checked` also sets the checkbox state (Blitz parses only "true"/"false").
//! - PROP and BOOL also note the model's value of the hole, and HOLE (a false boolean hole
//!   whose mount write was skipped) notes false, for `fields.rs` (what a field shows after an
//!   answered edit). A PROP `value` on a field that composes sets the attribute only: the
//!   value is held until the composition ends (I1).
//! - REMOVE drops the nodes (the engine never reinserts a removed block: its handles go
//!   back to the template's free list) and forgets their listeners.
//! - `<style>` and `<script>`: the engine writes their text raw (no escapes), and the reader
//!   reads it so (milestone M3; `View.render` and `runtime.js` agree).
//!
//! - INTRO and LEAVE (docs/ANIMATION_DESIGN.md 4.2, 4.3, 5.1, 5.2, 8.3; the `css` kind of
//!   `Html.transition`, `intro`, `outro`): the elements that play are the marked ones
//!   (`data-boink-t`, `data-boink-in`, `data-boink-out`) of the block's own clone (the
//!   handles from the op's base handle) and those whose spec says `global`. Enter: Headless
//!   UI v2's `data-closed data-enter data-transition`, a style pass after the batch
//!   (`phases`), then no `data-closed` and a second style pass, which starts the
//!   transitions; when their animations end (`finished_leaves`), no `data-enter
//!   data-transition`. Leave: `data-leave data-transition` (no `data-enter`), a style pass,
//!   `data-closed`, a style pass; the range is `inert` (Blitz hit-tests an inert node as
//!   with `pointer-events: none`; patch 0050) and its events reach no handler (the router,
//!   `LEAVING`). The elements of a block that already leaves in the range (an item that
//!   left first) do not play in the new leave, so a REVIVE leaves them in their own. When
//!   no animation that is not finished runs under the range (an infinite
//!   one aside; patch 0052), or after `GUARD_S`, `finished_leaves` gives the block to the
//!   host, which calls the engine's `left`.
//!
//! - REVIVE (docs/ANIMATION_DESIGN.md 4.4, 8.4): a leaving block came back. Its leave (found
//!   by the base handle of its clone) ends without `left`; its own nodes lose `inert` and
//!   `LEAVING` (a leaving block under it keeps its own); its playing elements lose
//!   `data-leave` and get `data-enter data-transition`, and `phases` takes `data-closed`
//!   away after a style pass: the transitions reverse from their current value. They are
//!   then entering elements.
//!
//! - Frames kinds (docs/ANIMATION_DESIGN.md 8.5, docs/ANIMATION_ENGINES.md 3.1; `keyframes`
//!   and `custom`, `motion.rs`): no phase attributes. Each spec is registered once (at its
//!   TEMPLATE op, or at its first play for a spec from an attribute hole): its two `@keyframes`
//!   rules (intro: the frames, outro: the frames mirrored) go into one host `<style>` element in
//!   each document's `<head>`. `phases` stops the element's old play, resolves, sets an inline
//!   `--boink-m-PROP` for each `var(--boink-m-PROP)` of the frames (the computed PROP), then
//!   an inline `animation`. A play that takes over from one of the other side starts at the
//!   progress that one had reached (a negative delay). Under reduced motion (the document's
//!   viewport) a play does not start unless its spec says `always`. An intro that ended loses
//!   its inline animation (`finished_leaves`), so no fill stays; an outro is part of its
//!   leave's end check. The host reads no kind name: a spec with `frames=` plays, one without
//!   is `css` (as `runtime.js` `spec()`). A spec with no frames that is not `css` (`fade ...`
//!   from before E5) plays no animation (on t, in and out the `css` phases, which no CSS of the
//!   app styles; on `data-boink-animate` nothing); `Blitz::take_reports` gives one line per
//!   spec text.
//!
//! - FLIP (docs/ANIMATION_DESIGN.md 8.6, docs/ANIMATION_ENGINES.md 12.3; `animate:`,
//!   `Anim.flip`, `Anim.move`): at a FLIP op the border boxes (client px, with a running
//!   FLIP's translate) of the `data-boink-animate` elements before the anchor are kept, from a
//!   style pass made before the batch's first op. After the batch, before `phases`
//!   (`flip_play`): a kept element that leaves leaves the flow at its place (inline `position:
//!   absolute`, width, height, `left`, `top`; a REVIVE takes them away). Each other one that
//!   moved or changed size gets inline `--boink-dx`, `--boink-dy` (`Npx`, old - new), `--boink-sx`,
//!   `--boink-sy` (old size / new size, 1 when the new size is 0), and its spec's intro rule as
//!   an inline `animation` with `animation-composition: add` (on the element's own transform),
//!   fill `backwards` (for its delay). A new FLIP of the element removes the running one before
//!   the new places are read; at its end on the host clock the element loses its inline values.
//!   One element can have a frames play and a FLIP at once (a REVIVE that moves): the inline
//!   `animation` is the list of both (`write_anim`), so a change of one does not restart the
//!   other (Stylo keeps an animation whose name stays in the list). Under reduced motion no
//!   element moves unless its spec says `always`. All inline values go through
//!   `set_style_property`, so no attribute changes and the render law does not see them.
//!
//! The render law compares `canon()` of the main `<body>` with the static render; a
//! secondary window's element gets its document's `<body>` as its content there, so the
//! law sees the view the engine made, whatever window each part is shown in. Leaving nodes
//! and the four phase attributes are not part of it.

use crate::engine::{NONE, Op};
use crate::fields::{Fields, Model};
use crate::fonts::Fonts;
use crate::motion::{Side, Spec};
use crate::shell::{AssetNet, BASE_URL, HostShell};
use crate::fragment::{self, AttrName, Ns, Sink};
use blitz_dom::node::{SpecialElementData, TextInputData};
use blitz_dom::{AnimationPlayState, BaseDocument, DocumentConfig, DocumentMutator, LocalName, Namespace, Node, NodeData, NodeId, Prefix, QualName, UserAgentStylesheet, local_name, ns};
use blitz_html::HtmlDocument;
use blitz_traits::shell::{ColorScheme, Viewport};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;
use std::sync::Arc;

/// The `id` of dev mode's error overlay (`BlitzView::set_overlay`).
pub const OVERLAY_ID: &str = "boink-dev-error";
const OVERLAY_CSS: &str = "position: fixed; left: 0; top: 0; right: 0; bottom: 0; z-index: 2147483647; margin: 0; padding: 16px; overflow: auto; background: #18181b; color: #fafafa; font-family: monospace; font-size: 13px; line-height: 1.4; text-align: left;";
const OVERLAY_TITLE_CSS: &str = "color: #f87171; font-weight: bold; margin: 0 0 12px 0;";
const OVERLAY_TEXT_CSS: &str = "margin: 0; white-space: pre-wrap; font-family: monospace;";
/// The `id` of dev mode's notice (`BlitzView::set_notice`): "model not kept" after a reload.
pub const NOTICE_ID: &str = "boink-dev-notice";
/// A banner at the bottom that takes no pointer: the app under it runs (with a fresh model)
/// and keeps its input; one below the error overlay's z-index.
const NOTICE_CSS: &str = "position: fixed; left: 16px; right: 16px; bottom: 16px; z-index: 2147483646; pointer-events: none; margin: 0; padding: 8px 12px; border-radius: 6px; background: #27272a; color: #fafafa; border-left: 4px solid #fbbf24; font-family: sans-serif; font-size: 13px; line-height: 1.4; text-align: left; white-space: pre-wrap; box-shadow: 0 2px 8px rgba(0, 0, 0, 0.3);";

/// The host's additions to Blitz's user-agent sheet (with `fileinput::UA_CSS`).
const HOST_UA_CSS: &str = "boink-window { display: block; }\n";

/// The size of a secondary window that names none (logical px).
pub const DEFAULT_CHILD_SIZE: (f64, f64) = (480.0, 360.0);

/// A handler a node listens with: (event, block handle, handler index).
/// (event, block, handler, flags): `flags` the handler modifiers (JF4, `router::PREVENT`, `router::STOP`).
pub type Listener = (String, u64, u32, u8);

/// The event name of the mark a LEAVE puts on each top node of its range: the router
/// gives the events under it to no handler (`runtime.js` `onEvent`, `__boinkLeaving`).
pub const LEAVING: &str = "\u{1}leaving";

/// The phase attributes of an animation, which the render law ignores.
const PHASE: [&str; 4] = ["data-closed", "data-enter", "data-leave", "data-transition"];

/// A leave ends after this time (s, the animation clock) even when an animation still
/// runs under it (a paused one): the guard of docs/ANIMATION_DESIGN.md 5.2.
pub const GUARD_S: f64 = 10.0;

/// A leaving block that waits for the end of its outro.
struct Leave {
    block: u64,
    /// The base handle of the block's clone: a REVIVE finds its leave by it.
    base: u32,
    /// The window whose document holds its nodes.
    k: usize,
    /// The top nodes of its range.
    nodes: Vec<NodeId>,
    /// Its playing elements: a REVIVE sends them to the enter phase.
    els: Vec<NodeId>,
    /// The animation clock at its LEAVE (s).
    since: f64,
}

/// A frames play on an element (8.5): its inline animation runs from `start`.
struct Motion {
    k: usize,
    el: NodeId,
    side: Side,
    spec: Rc<Spec>,
    /// The animation clock when it started (s).
    start: f64,
    /// Its `animation-delay` (ms; negative for a restart at the progress of another).
    delay: f64,
    /// Its inline `animation` value.
    css: String,
}

impl Motion {
    /// The progress at `now` (s): elapsed active time / duration, 0 to 1.
    fn progress(&self, now: f64) -> f64 {
        if self.spec.duration <= 0.0 {
            return 1.0;
        }
        (((now - self.start) * 1000.0 - self.delay) / self.spec.duration).clamp(0.0, 1.0)
    }

    /// It ended at `now` (s): ms on the host's clock, so the exact end time counts.
    fn ended(&self, now: f64) -> bool {
        (now - self.start) * 1000.0 + 1e-6 >= self.delay + self.spec.duration
    }
}

/// A FLIP that plays (docs/ANIMATION_DESIGN.md 8.6): its element's inline animation and
/// delta variables go at its end.
struct FlipPlay {
    k: usize,
    el: NodeId,
    /// The animation clock when it started (s).
    start: f64,
    /// Its delay and duration (ms).
    end_ms: f64,
    /// Its inline `animation` value.
    css: String,
}

/// A frames play to start in this batch's `phases`: (window, element, side, spec number, spec).
type Fresh = (usize, NodeId, Side, usize, Rc<Spec>);

/// The state of INTRO, LEAVE and REVIVE (docs/ANIMATION_DESIGN.md 8.3, 8.4).
#[derive(Default)]
struct Anim {
    /// The base handle of a clone of a template with animation marks -> its number of refs
    /// (the handles of the block's own elements).
    clones: HashMap<u32, u32>,
    /// The playing elements of this batch's INTRO and LEAVE ops, for the second step.
    fresh_in: Vec<(usize, NodeId)>,
    fresh_out: Vec<(usize, NodeId)>,
    /// Elements whose intro runs: they lose `data-enter` and `data-transition` at its end.
    entering: Vec<(usize, NodeId)>,
    leaves: Vec<Leave>,
    /// Spec text -> its number and parse (None: no frames: `css`, or a spec it does not play),
    /// parsed once (8.5).
    specs: HashMap<String, Option<(usize, Rc<Spec>)>>,
    /// A line per spec text the host does not play, until `Blitz::take_reports`.
    reports: Vec<String>,
    /// The `@keyframes` rules of every frames spec registered (the host `<style>` text).
    rules: String,
    /// The frames specs registered (`expect keyframes N`).
    registered: usize,
    /// The frames plays of this batch's ops, for `phases`.
    fresh_motion: Vec<Fresh>,
    /// The frames plays that run (or ended and keep their fill: outros, until their leave ends).
    motions: Vec<Motion>,
    /// The marked elements this batch's FLIP ops recorded (8.6): (window, element, x, y,
    /// width, height), their first border box in client px, the first record of each.
    first: Vec<(usize, NodeId, f64, f64, f64, f64)>,
    /// The FLIPs that play.
    flips: Vec<FlipPlay>,
    /// The leaving elements that left the flow (8.6) -> their `style` attribute before.
    fixed: HashMap<(usize, NodeId), Option<String>>,
}

impl Anim {
    fn any(&self) -> bool {
        !(self.fresh_in.is_empty() && self.fresh_out.is_empty() && self.entering.is_empty() && self.leaves.is_empty() && self.fresh_motion.is_empty() && self.motions.is_empty() && self.first.is_empty() && self.flips.is_empty() && self.fixed.is_empty())
    }

    /// The parsed spec of `text` when it has frames, registered (its rules added) the first
    /// time a spec text is seen. A spec with no frames that is not `css` is reported once per
    /// spec text.
    fn spec(&mut self, text: &str) -> Option<(usize, Rc<Spec>)> {
        if let Some(s) = self.specs.get(text) {
            return s.clone();
        }
        if let Some(kind) = crate::motion::not_played(text) {
            self.reports.push(format!("animation: spec \"{text}\" of kind `{kind}` has no frames= and is not css: it does not play (an app built before html.Anim, docs/ANIMATION_ENGINES.md E4?)"));
        }
        let s = Spec::parse(text).map(|s| {
            let n = self.registered;
            self.registered += 1;
            self.rules.push_str(&s.rules(n));
            (n, Rc::new(s))
        });
        self.specs.insert(text.to_string(), s.clone());
        s
    }

    /// Element `el` plays its frames spec on `side` in this batch (it replaces an earlier one of
    /// the same batch); it leaves the `css` phases.
    fn play(&mut self, m: &mut DocumentMutator, k: usize, el: NodeId, side: Side, (n, spec): (usize, Rc<Spec>)) {
        for a in PHASE {
            m.clear_attribute(el, attr_name(a));
        }
        self.fresh_in.retain(|&e| e != (k, el));
        self.fresh_out.retain(|&e| e != (k, el));
        self.entering.retain(|&e| e != (k, el));
        self.fresh_motion.retain(|f| (f.0, f.1) != (k, el));
        self.fresh_motion.push((k, el, side, n, spec));
    }

    /// A `css` phase takes over on `el`: its frames play stops.
    fn stop(&mut self, m: &mut DocumentMutator, k: usize, el: NodeId) {
        self.fresh_motion.retain(|f| (f.0, f.1) != (k, el));
        if let Some(at) = self.motions.iter().position(|p| (p.k, p.el) == (k, el)) {
            let p = self.motions.remove(at);
            clear_motion(m, el, &p.spec, flip_css(&self.flips, k, el));
        }
    }

    /// The nodes `tops` of window `k`'s document go: forget what is at or under them.
    fn forget(&mut self, doc: &BaseDocument, k: usize, tops: &[NodeId]) {
        let gone = |w: usize, n: NodeId| w == k && under(doc, n, tops);
        self.fresh_in.retain(|&(w, n)| !gone(w, n));
        self.fresh_out.retain(|&(w, n)| !gone(w, n));
        self.entering.retain(|&(w, n)| !gone(w, n));
        self.leaves.retain(|l| !gone(l.k, l.nodes[0]));
        self.fresh_motion.retain(|f| !gone(f.0, f.1));
        self.motions.retain(|p| !gone(p.k, p.el));
        self.first.retain(|f| !gone(f.0, f.1));
        self.flips.retain(|f| !gone(f.k, f.el));
        self.fixed.retain(|&(w, n), _| !gone(w, n));
    }
}

/// The inline properties of a FLIP and of a fix (8.6).
const FIX: [&str; 5] = ["position", "width", "height", "left", "top"];

/// The custom properties of a FLIP (E2): the delta, old - new.
const FLIP_VARS: [&str; 4] = ["--boink-dx", "--boink-dy", "--boink-sx", "--boink-sy"];

/// Stop the FLIP of `el` when one plays: it loses its animation and variables (the frames
/// play `motion` stays) and the next style pass cancels it (an animation stops when its name
/// leaves the `animation` list).
fn stop_flip(m: &mut DocumentMutator, flips: &mut Vec<FlipPlay>, motion: Option<&str>, k: usize, el: NodeId) {
    if let Some(at) = flips.iter().position(|f| (f.k, f.el) == (k, el)) {
        flips.remove(at);
        end_flip(m, el, motion);
    }
}

/// The FLIP of `el` stops or ends: its inline values go; `motion` (the inline animation of a
/// frames play) stays.
fn end_flip(m: &mut DocumentMutator, el: NodeId, motion: Option<&str>) {
    write_anim(m, el, motion, None);
    for v in FLIP_VARS {
        m.remove_style_property(el, v);
    }
}

/// The inline `animation` of `el`: the frames play that runs (`motion`) and the FLIP
/// (`flip`, composited on the element's own transform), a list when both play. An animation
/// whose name stays in the list keeps running (Stylo `maybe_start_animations` updates it), so
/// one of them can start or stop while the other plays on.
fn write_anim(m: &mut DocumentMutator, el: NodeId, motion: Option<&str>, flip: Option<&str>) {
    match (motion, flip) {
        (None, None) => {
            m.remove_style_property(el, "animation");
            m.remove_style_property(el, "animation-composition");
        }
        (Some(a), None) => {
            m.set_style_property(el, "animation", a);
            m.remove_style_property(el, "animation-composition");
        }
        (None, Some(f)) => {
            m.set_style_property(el, "animation", f);
            m.set_style_property(el, "animation-composition", "add");
        }
        (Some(a), Some(f)) => {
            m.set_style_property(el, "animation", &format!("{a}, {f}"));
            m.set_style_property(el, "animation-composition", "replace, add");
        }
    }
}

/// The inline animation of the FLIP that plays on `el`, if one does.
fn flip_css(flips: &[FlipPlay], k: usize, el: NodeId) -> Option<&str> {
    flips.iter().find(|f| (f.k, f.el) == (k, el)).map(|f| f.css.as_str())
}

/// The inline animation of the frames play that runs on `el`, if one does.
fn motion_css(motions: &[Motion], k: usize, el: NodeId) -> Option<&str> {
    motions.iter().find(|p| (p.k, p.el) == (k, el)).map(|p| p.css.as_str())
}

/// A REVIVE: a fixed element goes back into the flow (`runtime.js` `unfix`). Its own inline
/// values of the fix's properties come back from its `style` attribute.
fn unfix(m: &mut DocumentMutator, el: NodeId, keep: Option<String>) {
    for p in FIX {
        m.remove_style_property(el, p);
    }
    if let Some(s) = keep.filter(|s| FIX.iter().any(|p| s.contains(p))) {
        m.set_attribute(el, attr_name("style"), &s);
    }
}

/// The value of attribute `name` of element `el`.
fn attr_of(doc: &BaseDocument, el: NodeId, name: &str) -> Option<String> {
    doc.get_node(el)?.element_data()?.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.clone())
}

/// Remove a frames play's inline animation (and its measured values) from `el`; the
/// FLIP that plays on it (`flip`) stays.
fn clear_motion(m: &mut DocumentMutator, el: NodeId, spec: &Spec, flip: Option<&str>) {
    if m.doc.get_node(el).is_none() {
        return;
    }
    write_anim(m, el, None, flip);
    for (_, v) in spec.measures() {
        m.remove_style_property(el, v);
    }
}

/// The spec of `el` on side `side` (`runtime.js` `specOf`): `data-boink-SIDE`, else
/// `data-boink-t`, else (a REVIVE with no intro spec) `data-boink-out`, played as an intro.
fn spec_text(doc: &BaseDocument, el: NodeId, side: Side) -> Option<String> {
    let e = doc.get_node(el)?.element_data()?;
    let get = |name: &str| e.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.clone());
    let own = if side == Side::In { "data-boink-in" } else { "data-boink-out" };
    get(own).or_else(|| get("data-boink-t")).or_else(|| get("data-boink-out"))
}

/// `n` is one of `tops` or under one of them.
fn under(doc: &BaseDocument, n: NodeId, tops: &[NodeId]) -> bool {
    let mut at = Some(n);
    while let Some(x) = at {
        if tops.contains(&x) {
            return true;
        }
        at = doc.get_node(x).and_then(|y| y.parent);
    }
    false
}

/// `n` or a node above it has the `LEAVING` mark of a leave: `n` plays in that leave.
fn in_leave(doc: &BaseDocument, listeners: &HashMap<NodeId, Vec<Listener>>, n: NodeId) -> bool {
    let mut at = Some(n);
    while let Some(x) = at {
        if listeners.get(&x).is_some_and(|ls| ls.iter().any(|(e, ..)| e == LEAVING)) {
            return true;
        }
        at = doc.get_node(x).and_then(|y| y.parent);
    }
    false
}

/// An animation that is not finished runs under one of `nodes`: pending, running or paused,
/// an infinite one aside (`runtime.js` `settle`; the end time of Blitz patch 0052).
fn runs(doc: &BaseDocument, nodes: &[NodeId]) -> bool {
    nodes.iter().any(|&n| doc.get_node(n).is_some() && doc.get_animations(n, true).iter().any(|a| a.state != AnimationPlayState::Finished && a.end_time.is_finite()))
}

/// As `runs`, but a pending or running animation that started at `since` (s; the leave's
/// transitions start in its `phases` pass) ends on the host's clock in ms at `now`: Stylo's
/// own end can be a rounding step later (0.2 s + 0.1 s in f64 is after 0.3 s). A paused one
/// runs until it is finished.
fn runs_at(doc: &BaseDocument, nodes: &[NodeId], since: f64, now: f64) -> bool {
    let left = (now - since) * 1000.0 + 1e-6;
    nodes.iter().any(|&n| {
        doc.get_node(n).is_some()
            && doc.get_animations(n, true).iter().any(|a| {
                a.state != AnimationPlayState::Finished && a.end_time.is_finite() && (a.state == AnimationPlayState::Paused || a.end_time * 1000.0 > left)
            })
    })
}

/// The elements of `range` (and under it) that play on side `side` ("in" or "out"): those
/// with a spec (`data-boink-SIDE`, else `data-boink-t`) that are refs of the clone at
/// `base` in window `k`, or whose spec says `global` (`runtime.js` `playing`).
fn playing(doc: &BaseDocument, handles: &[Option<(usize, NodeId)>], clones: &HashMap<u32, u32>, k: usize, base: u32, range: &[NodeId], side: &str) -> Vec<NodeId> {
    let own: HashSet<NodeId> = match clones.get(&base) {
        Some(&n) => (base..base + n).filter_map(|h| handles.get(h as usize).copied().flatten()).filter(|&(w, _)| w == k).map(|(_, x)| x).collect(),
        None => HashSet::new(),
    };
    let side = format!("data-boink-{side}");
    let mut out = Vec::new();
    let mut stack: Vec<NodeId> = range.iter().rev().copied().collect();
    while let Some(n) = stack.pop() {
        let Some(node) = doc.get_node(n) else { continue };
        if let Some(e) = node.element_data() {
            let get = |name: &str| e.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.clone());
            if let Some(spec) = get(&side).or_else(|| get("data-boink-t")) {
                if own.contains(&n) || spec.split(' ').any(|t| t == "global") {
                    out.push(n);
                }
            }
        }
        stack.extend(node.children.iter().rev());
    }
    out
}

/// What a `boink-window` element asks of its OS window (logical px). Read again whenever
/// one of its attributes changes; the window loop applies what differs.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WinAttrs {
    pub title: Option<String>,
    pub size: Option<(f64, f64)>,
    pub min: Option<(f64, f64)>,
    pub max: Option<(f64, f64)>,
    /// The outer position (X11 and Windows; Wayland lets the compositor place windows).
    pub pos: Option<(f64, f64)>,
    pub resizable: bool,
}

/// The `Ns` of an element's name.
pub(crate) fn ns_of(q: &QualName) -> Ns {
    if q.ns == ns!(svg) {
        Ns::Svg
    } else if q.ns == ns!(mathml) {
        Ns::Math
    } else {
        Ns::Html
    }
}

fn ns_url(ns: Ns) -> Namespace {
    match ns {
        Ns::Html => ns!(html),
        Ns::Svg => ns!(svg),
        Ns::Math => ns!(mathml),
    }
}

/// The namespace a template part cloned into `parent` gets: the one of a child element of the
/// insertion parent (desktop work queue Q0; `runtime.js` `childNs`).
fn child_ns(parent: Option<&QualName>) -> Ns {
    parent.map_or(Ns::Html, |q| ns_of(q).child_of(&q.local))
}

/// An attribute's name in Blitz: no namespace, or `xlink:` in the xlink one (as html5ever's
/// `adjust_foreign_attributes` made it; Blitz's `svg_source` writes the prefix back).
fn attr_qual(a: &AttrName<'_>) -> QualName {
    if a.xlink {
        QualName::new(Some(Prefix::from("xlink")), ns!(xlink), LocalName::from(&*a.local))
    } else {
        QualName::new(None, ns!(), LocalName::from(&*a.local))
    }
}

/// The name an ATTR, PROP or BOOL op's `name` gets on the element `el` (`fragment::attr_name`).
fn op_attr(el: Option<&QualName>, name: &str) -> QualName {
    attr_qual(&fragment::attr_name(el.map_or(Ns::Html, ns_of), name))
}

/// The reader's Blitz sink: a template's nodes made with the mutator's own calls, so
/// everything an element sets up (`ElementData::new`: id, classes, form states; on insertion
/// into the document: stylesheets, images, text editors, the id map) runs as for any node.
struct BlitzSink<'a, 'd> {
    m: &'a mut DocumentMutator<'d>,
}

impl Sink for BlitzSink<'_, '_> {
    type Node = NodeId;
    fn element(&mut self, ns: Ns, name: &str, attrs: Vec<(AttrName<'_>, String)>) -> NodeId {
        let attrs = attrs.into_iter().map(|(a, value)| blitz_dom::Attribute { name: attr_qual(&a), value }).collect();
        self.m.create_element(QualName::new(None, ns_url(ns), LocalName::from(name)), attrs)
    }
    fn text(&mut self, text: &str) -> NodeId {
        self.m.create_text_node(text)
    }
    fn comment(&mut self, text: &str) -> NodeId {
        self.m.create_comment_node(text)
    }
    fn append(&mut self, parent: NodeId, child: NodeId) {
        self.m.append_children(parent, &[child]);
    }
}

/// A template's prototype in a document: its top-level nodes, detached, built in `ns` by the
/// host's reader.
fn prototype(m: &mut DocumentMutator, html: &str, ns: Ns) -> Vec<NodeId> {
    #[cfg(feature = "spec")]
    if crate::store::mutant("parser-protos") {
        return parser_prototype(m, html, ns);
    }
    fragment::build(&mut BlitzSink { m }, html, ns)
}

/// The spec gate's host mutant `parser-protos` (`BOINK_SPEC_MUTANT`, spec host only; XS1d):
/// the prototype parsed by html5ever as before XS1d (the HTML fragment parsing algorithm with
/// a detached `template`, `svg` or `math` context element). The misplaced-markup specs must
/// fail with it (scripts/spec-driver.sh).
#[cfg(feature = "spec")]
fn parser_prototype(m: &mut DocumentMutator, html: &str, ns: Ns) -> Vec<NodeId> {
    let context = match ns {
        Ns::Html => QualName::new(None, ns!(html), local_name!("template")),
        Ns::Svg => QualName::new(None, ns!(svg), local_name!("svg")),
        Ns::Math => QualName::new(None, ns!(mathml), local_name!("math")),
    };
    let t = m.create_element(context, Vec::new());
    blitz_html::DocumentHtmlParser::parse_inner_html_into_mutator(m, t, html);
    let kids = m.child_ids(t).to_vec();
    match m.try_template_contents(t) {
        Some(c) if kids.is_empty() => m.child_ids(c).to_vec(),
        _ => kids,
    }
}

/// A template's prototype in a document (its detached top-level nodes, which each CLONE
/// copies), dropped when the id gets another template.
struct Proto {
    kids: Vec<NodeId>,
}

/// One window's document.
pub struct BlitzView {
    pub doc: HtmlDocument,
    pub shell: Arc<HostShell>,
    pub body: NodeId,
    pub listeners: HashMap<NodeId, Vec<Listener>>,
    /// The file inputs with chosen files -> those files (`fileinput.rs`).
    files: HashMap<NodeId, crate::fileinput::Chosen>,
    /// The model's values of the fields' holes, and their compositions (`fields.rs`).
    pub fields: Fields,
    /// (Template id, namespace) -> the prototype built in this document (detached).
    protos: HashMap<(u32, Ns), Proto>,
    /// This window's `boink-window` element: (the window whose document holds it, node).
    pub el: Option<(usize, NodeId)>,
    /// What the element asks for.
    pub attrs: WinAttrs,
    /// The words of `<boink:status>`: the OS window has the focus, and shows (not minimized
    /// or covered). Both true with no OS window.
    pub focused: bool,
    pub visible: bool,
    /// Ops were applied since the last `take_dirty`.
    dirty: bool,
    /// The dev mode's error overlay (`set_overlay`): an element after `<body>`.
    overlay: Option<NodeId>,
    /// The open list of a select (`select.rs`): an element after `<body>`.
    pub list: Option<crate::select::List>,
    /// The dev mode's notice (`set_notice`): an element after `<body>`.
    notice: Option<NodeId>,
    /// The text node of the host `<style>` element of the frames specs' `@keyframes` (8.5) and
    /// the length of the text it has.
    keyframes: Option<(NodeId, usize)>,
}

/// Every window's document and the handle table they share.
pub struct Blitz {
    pub wins: Vec<Option<BlitzView>>,
    handles: Vec<Option<(usize, NodeId)>>,
    /// Template id -> (HTML, refs, has a `boink-window`).
    templates: HashMap<u32, (String, Vec<Vec<u32>>, bool)>,
    /// `boink-window` elements: (window of the document holding it, node) -> its window.
    win_of_el: HashMap<(usize, NodeId), usize>,
    fonts: Fonts,
    /// Windows made since the last `take_opened` (the window loop opens OS windows).
    opened: Vec<usize>,
    /// Windows closed since the last `take_closed`.
    closed: Vec<usize>,
    /// Windows whose element's attributes changed since the last `take_changed`.
    changed: Vec<usize>,
    /// The main window had an element, and lost it (the app ends in a window).
    pub main_gone: bool,
    /// Dev mode's error overlay text, shown in every window (also the ones opened later).
    overlay: Option<String>,
    /// Dev mode's notice text, as the overlay's.
    notice: Option<String>,
    /// INTRO and LEAVE.
    anim: Anim,
}

fn attr_name(name: &str) -> QualName {
    QualName::new(None, ns!(), LocalName::from(name))
}

fn esc(t: &str) -> String {
    t.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn esc_attr(t: &str) -> String {
    esc(t).replace('"', "&quot;")
}

/// The app's own stylesheets (`shell::app_css`) as the first `<style>` of the head.
fn add_app_css(doc: &mut HtmlDocument) {
    let css = crate::shell::app_css();
    if css.is_empty() {
        return;
    }
    let Some(head) = doc.query_selector("head").ok().flatten() else { return };
    let mut m = doc.mutate();
    let style = m.create_element(QualName::new(None, ns!(html), local_name!("style")), vec![]);
    let text = m.create_text_node(css);
    m.append_children(style, &[text]);
    m.append_children(head, &[style]);
}

/// The document config every host document gets (embedded assets, our shell, the links, the
/// fonts).
pub fn config(shell: &Arc<HostShell>, w: u32, h: u32, scale: f32, fonts: Fonts) -> DocumentConfig {
    DocumentConfig {
        font_ctx: Some(crate::fonts::context(fonts)),
        viewport: Some(Viewport { reduced_motion: crate::anim::reduced_motion(), ..Viewport::new((w as f32 * scale) as u32, (h as f32 * scale) as u32, scale, ColorScheme::Light) }),
        base_url: Some(BASE_URL.into()),
        ua_stylesheets: vec![UserAgentStylesheet::default_sheet(), UserAgentStylesheet::parse(HOST_UA_CSS), UserAgentStylesheet::parse(crate::fileinput::UA_CSS)],
        net_provider: Some(Arc::new(AssetNet)),
        shell_provider: Some(shell.clone()),
        navigation_provider: Some(Arc::new(crate::links::Links)),
        html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)),
        ..Default::default()
    }
}

fn parse_pair(v: Option<&str>) -> Option<(f64, f64)> {
    let v = v?;
    let (a, b) = v.split_once(|c| c == 'x' || c == ' ' || c == ',')?;
    Some((a.trim().parse().ok()?, b.trim().parse().ok()?))
}

impl BlitzView {
    /// An empty document (`<html><head></head><body></body></html>`) with a viewport of
    /// `w` x `h` logical px at `scale`.
    pub fn new(shell: Arc<HostShell>, w: u32, h: u32, scale: f32, fonts: Fonts) -> BlitzView {
        let doc = HtmlDocument::from_html("<!DOCTYPE html><html><head></head><body></body></html>", config(&shell, w, h, scale, fonts));
        let body = doc.query_selector("body").ok().flatten().expect("the document has a body");
        let mut doc = doc;
        add_app_css(&mut doc);
        BlitzView {
            doc,
            shell,
            body,
            listeners: HashMap::new(),
            files: HashMap::new(),
            fields: Fields::default(),
            protos: HashMap::new(),
            el: None,
            attrs: WinAttrs { resizable: true, ..Default::default() },
            focused: true,
            visible: true,
            dirty: true,
            overlay: None,
            list: None,
            notice: None,
            keyframes: None,
        }
    }

    /// The host `<style>` element in `<head>` has the frames specs' rules `css` (made at the
    /// first rule; the rules only grow, so a length tells a change).
    fn set_keyframes(&mut self, css: &str) {
        if css.len() == self.keyframes.map_or(0, |(_, n)| n) {
            return;
        }
        let head = self.doc.query_selector("head").ok().flatten();
        let mut m = self.doc.mutate();
        let text = match self.keyframes {
            Some((t, _)) => {
                m.set_node_text(t, css);
                t
            }
            None => {
                let style = m.create_element(QualName::new(None, ns!(html), local_name!("style")), vec![]);
                let t = m.create_text_node(css);
                m.append_children(style, &[t]);
                match head {
                    Some(h) => m.append_children(h, &[style]),
                    None => m.insert_nodes_before(self.body, &[style]),
                }
                t
            }
        };
        drop(m);
        self.keyframes = Some((text, css.len()));
        self.dirty = true;
    }

    /// Show `text` over the window (dev mode's build error, `dev.rs`), or remove the
    /// overlay (None). The element goes after `<body>`, as the last child of `<html>`:
    /// the engine's ops write only under `<body>` and the render law reads `<body>`
    /// only, so the app's DOM does not change. Inline style (the app's CSS may style
    /// `div`); `position: fixed` over the viewport.
    pub fn set_overlay(&mut self, text: Option<&str>) {
        let body = self.body;
        let old = self.overlay.take();
        let mut m = self.doc.mutate();
        if let Some(n) = old {
            if m.doc.get_node(n).is_some() {
                m.remove_and_drop_node_with(n, &mut |_| {});
            }
        }
        if let Some(t) = text {
            let attr = |k: &str, v: &str| blitz_dom::Attribute { name: attr_name(k), value: v.to_string() };
            let pre = m.create_element(QualName::new(None, ns!(html), LocalName::from("pre")), vec![attr("style", OVERLAY_TEXT_CSS)]);
            let txt = m.create_text_node(t);
            m.append_children(pre, &[txt]);
            let title = m.create_element(QualName::new(None, ns!(html), LocalName::from("div")), vec![attr("style", OVERLAY_TITLE_CSS)]);
            let tt = m.create_text_node("Build failed: the app runs its last good build");
            m.append_children(title, &[tt]);
            let div = m.create_element(
                QualName::new(None, ns!(html), LocalName::from("div")),
                vec![attr("id", OVERLAY_ID), attr("role", "alert"), attr("style", OVERLAY_CSS)],
            );
            m.append_children(div, &[title, pre]);
            m.insert_nodes_after(body, &[div]);
            self.overlay = Some(div);
        }
        drop(m);
        self.dirty = true;
    }

    /// Show dev mode's notice over the window (`dev.rs`: the model was not kept), or
    /// remove it (None). After `<body>` as the overlay, so the app's DOM does not change;
    /// `role="status"` (read politely, unlike the overlay's alert) and
    /// `pointer-events: none`, so the app under it takes its input.
    pub fn set_notice(&mut self, text: Option<&str>) {
        let body = self.body;
        let old = self.notice.take();
        let mut m = self.doc.mutate();
        if let Some(n) = old {
            if m.doc.get_node(n).is_some() {
                m.remove_and_drop_node_with(n, &mut |_| {});
            }
        }
        if let Some(t) = text {
            let attr = |k: &str, v: &str| blitz_dom::Attribute { name: attr_name(k), value: v.to_string() };
            let txt = m.create_text_node(t);
            let div = m.create_element(
                QualName::new(None, ns!(html), LocalName::from("div")),
                vec![attr("id", NOTICE_ID), attr("role", "status"), attr("style", NOTICE_CSS)],
            );
            m.append_children(div, &[txt]);
            // The overlay's z-index is one higher: a build error covers the notice.
            m.insert_nodes_after(body, &[div]);
            self.notice = Some(div);
        }
        drop(m);
        self.dirty = true;
    }

    /// The notice's text (None: no notice).
    pub fn notice_text(&self) -> Option<String> {
        self.notice.map(|n| self.text_content(n))
    }

    /// The overlay's text (None: no overlay).
    pub fn overlay_text(&self) -> Option<String> {
        self.overlay.map(|n| self.text_content(n))
    }

    /// The file input `n` holds the files of the `change` lines `lines` (`store.rs`): it shows
    /// their name or number (`fileinput.rs`), and the accessibility tree gets it.
    pub fn set_files(&mut self, n: NodeId, lines: &[String]) {
        if crate::store::mutant("files-unshown") {
            return;
        }
        let chosen = crate::fileinput::chosen(lines);
        let mut m = self.doc.mutate();
        crate::fileinput::show(&mut m, n, chosen.as_ref().map(|c| c.shown.as_str()));
        m.doc.mark_accessibility_node(n);
        drop(m);
        match chosen {
            Some(c) => self.files.insert(n, c),
            None => self.files.remove(&n),
        };
        self.dirty = true;
    }

    /// The text the file input `n` shows after its button.
    pub fn files_text(&self, n: NodeId) -> &str {
        self.files.get(&n).map_or(crate::fileinput::NONE, |c| c.shown.as_str())
    }

    /// The `value` of the file input `n` (`fileinput::value`).
    pub fn file_value(&self, n: NodeId) -> String {
        crate::fileinput::value(self.files.get(&n))
    }

    pub fn base(&self) -> &BaseDocument {
        &self.doc
    }

    /// Template `id` was sent again: the engine freed the template that had this id and
    /// compiled another one into it (a switch branch no block used, E8). Drop the old
    /// prototype, so the next CLONE builds the new HTML.
    fn forget_proto(&mut self, id: u32) {
        let gone: Vec<(u32, Ns)> = self.protos.keys().filter(|(t, _)| *t == id).copied().collect();
        if gone.is_empty() {
            return;
        }
        let mut m = self.doc.mutate();
        for key in gone {
            let Some(p) = self.protos.remove(&key) else { continue };
            for n in p.kids {
                if m.doc.get_node(n).is_some() {
                    m.remove_and_drop_node_with(n, &mut |_| {});
                }
            }
        }
    }

    /// Ops were applied since the last call.
    pub fn take_dirty(&mut self) -> bool {
        std::mem::replace(&mut self.dirty, false)
    }

    pub fn mark_dirty(&mut self) {
        self.dirty = true;
    }

    pub fn get(&self, n: NodeId) -> &Node {
        self.doc.get_node(n).unwrap()
    }

    /// The editor data of node `n` when it is a text field.
    pub fn text_input(&mut self, n: NodeId) -> Option<&mut blitz_dom::node::TextInputData> {
        self.doc.get_node_mut(n)?.element_data_mut()?.text_input_data_mut()
    }

    pub fn text_content(&self, n: NodeId) -> String {
        self.doc.get_node(n).unwrap().text_content()
    }

    pub fn attr(&self, n: NodeId, name: &str) -> Option<String> {
        self.doc.get_node(n).unwrap().element_data().and_then(|e| e.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.clone()))
    }

    pub fn tag(&self, n: NodeId) -> Option<String> {
        self.doc.get_node(n).unwrap().element_data().map(|e| e.name.local.to_string())
    }

    /// The elements matching a CSS selector, in document order.
    pub fn query_all(&self, sel: &str) -> Result<Vec<NodeId>, String> {
        self.doc.query_selector_all(sel).map(|v| v.to_vec()).map_err(|_| format!("not a selector: {sel}"))
    }

    /// Resolve style and layout now (before reading rects or hit testing), at the host's
    /// animation clock (`anim::now`; desktop work queue Q8: it was always 0, so no CSS
    /// transition or animation moved).
    pub fn resolve(&mut self) {
        self.doc.handle_messages();
        self.doc.resolve(crate::anim::now());
        if self.fit_files() {
            self.doc.resolve(crate::anim::now());
        }
    }

    /// Give `n` the focus from code (an AccessKit Focus action, `Ctx.focus!`, the spec step
    /// `focus`); false when it is not a focusable area. Style and layout are resolved first: a
    /// text field gets its editor at layout, and the focus records the editor's value for the
    /// `change` at the blur, so a field focused before any layout (a document's first focus,
    /// from code) would fire no `change` (FC1). A click resolved already, for its hit test.
    pub fn focus(&mut self, n: NodeId) -> bool {
        self.resolve();
        self.doc.set_focus_to(n)
    }

    /// DF10: each file input with chosen files draws their text elided to its width
    /// (`fileinput::fit`); true when one changed, for another layout. The text depends on the
    /// input's width and the start of its text, which it does not change, so a second layout
    /// changes nothing.
    fn fit_files(&mut self) -> bool {
        let changed: Vec<(NodeId, String)> = self
            .files
            .iter()
            .filter_map(|(&n, c)| crate::fileinput::fit(&self.doc, n, &c.shown).filter(|t| *t != c.drawn).map(|t| (n, t)))
            .collect();
        if changed.is_empty() {
            return false;
        }
        let mut m = self.doc.mutate();
        for (n, t) in &changed {
            crate::fileinput::show(&mut m, *n, Some(t));
        }
        drop(m);
        for (n, t) in &changed {
            if let Some(c) = self.files.get_mut(n) {
                c.drawn = t.clone();
            }
        }
        true
    }

    pub fn set_viewport(&mut self, w: u32, h: u32, scale: f32) {
        let old = self.doc.viewport();
        let (scheme, reduced_motion) = (old.color_scheme, old.reduced_motion);
        self.doc.set_viewport(Viewport { reduced_motion, ..Viewport::new(w, h, scale, scheme) });
        self.dirty = true;
    }

    /// `prefers-reduced-motion` of this document (Blitz patch 0035).
    pub fn set_reduced_motion(&mut self, on: bool) {
        if self.doc.viewport().reduced_motion != on {
            self.doc.viewport_mut().reduced_motion = on;
            self.dirty = true;
        }
    }

    /// Transitions or animations run (or another of Blitz's animations: a smooth scroll,
    /// a scrollbar fade): the document needs frames.
    pub fn is_animating(&self) -> bool {
        self.doc.is_animating()
    }

    /// The viewport in logical px.
    pub fn logical_size(&self) -> (f64, f64) {
        let vp = self.doc.viewport();
        let s = vp.scale_f64();
        (vp.window_size.0 as f64 / s, vp.window_size.1 as f64 / s)
    }
}

/// The document an op writes to (None: an op with no node).
fn target(handles: &[Option<(usize, NodeId)>], op: &Op) -> Option<usize> {
    let doc = |h: u32| -> usize {
        match handles.get(h as usize).copied().flatten() {
            Some((w, _)) => w,
            None => crate::roc::fatal(&format!("blitz applier: no node for handle {h}")),
        }
    };
    match op {
        Op::Template { .. } | Op::Sub { .. } | Op::Unsub { .. } | Op::Lazy(_) => None,
        Op::Clone { before, .. } | Op::Move { before, .. } => Some(if *before == NONE { 0 } else { doc(*before) }),
        Op::Text { h, .. } | Op::Attr { h, .. } | Op::Prop { h, .. } | Op::Bool { h, .. } | Op::On { h, .. } | Op::Hole { h, .. } => Some(doc(*h)),
        Op::Remove { first, .. } | Op::Intro { first, .. } | Op::Leave { first, .. } | Op::Revive { first, .. } => Some(doc(*first)),
        Op::Flip { anchor } => Some(doc(*anchor)),
    }
}

/// A window element found in a clone: (document, element, the clone's base handle, refs).
type Found = (usize, NodeId, u32, usize);

impl Blitz {
    /// The main window's document, with a viewport of `w` x `h` logical px at `scale`.
    pub fn new(w: u32, h: u32, scale: f32, fonts: Fonts) -> Blitz {
        Blitz {
            wins: vec![Some(BlitzView::new(HostShell::new(), w, h, scale, fonts))],
            handles: Vec::new(),
            templates: HashMap::new(),
            win_of_el: HashMap::new(),
            fonts,
            opened: Vec::new(),
            closed: Vec::new(),
            changed: Vec::new(),
            main_gone: false,
            overlay: None,
            notice: None,
            anim: Anim::default(),
        }
    }

    /// The user's motion preference changed (`anim::set_reduced_motion` first): every
    /// window's document follows (`prefers-reduced-motion`).
    pub fn set_reduced_motion(&mut self, on: bool) {
        for w in self.wins.iter_mut().flatten() {
            w.set_reduced_motion(on);
        }
    }

    /// Any open document has a running transition or animation, or a leaving block waits
    /// for the end of its outro.
    pub fn is_animating(&self) -> bool {
        self.wins.iter().flatten().any(|w| w.is_animating()) || !self.anim.leaves.is_empty() || !self.anim.flips.is_empty()
    }

    /// The second step of this batch's INTRO and LEAVE ops (`runtime.js` `phases`): a style
    /// pass gives each element its before-change style, then the entering elements lose
    /// `data-closed` and the leaving ones get it, and a second style pass starts their
    /// transitions (at the animation clock), so that the end check sees them.
    ///
    /// The frames plays (8.5) of the batch: the old frames play of each element stops first (its
    /// progress read, for a restart on the other side), so the first style pass has the
    /// element's own style (the open size a `var(--boink-m-PROP)` measures); the inline animation is set
    /// before the second pass, which starts it.
    fn phases(&mut self) {
        let ins = std::mem::take(&mut self.anim.fresh_in);
        let outs = std::mem::take(&mut self.anim.fresh_out);
        let fresh = std::mem::take(&mut self.anim.fresh_motion);
        let mut docs: Vec<usize> = ins.iter().chain(outs.iter()).map(|&(k, _)| k).chain(fresh.iter().map(|f| f.0)).collect();
        docs.sort();
        docs.dedup();
        let now = crate::anim::now();
        // (window, element, side, spec number, spec, delay ms)
        let mut starts: Vec<(usize, NodeId, Side, usize, Rc<Spec>, f64)> = Vec::new();
        {
            let Blitz { wins, anim, .. } = self;
            for (k, el, side, n, spec) in fresh {
                let Some(v) = wins.get_mut(k).and_then(|w| w.as_mut()) else { continue };
                if v.doc.get_node(el).is_none() {
                    continue;
                }
                let mut delay = spec.delay;
                if let Some(at) = anim.motions.iter().position(|p| (p.k, p.el) == (k, el)) {
                    let old = anim.motions.remove(at);
                    if old.side != side {
                        delay = -(1.0 - old.progress(now)) * spec.duration;
                    }
                    clear_motion(&mut v.doc.mutate(), el, &old.spec, flip_css(&anim.flips, k, el));
                }
                starts.push((k, el, side, n, spec, delay));
            }
        }
        for &k in &docs {
            if let Some(v) = self.win(k) {
                v.resolve();
            }
        }
        for &k in &docs {
            let Blitz { wins, anim, .. } = self;
            let Some(v) = wins.get_mut(k).and_then(|w| w.as_mut()) else { continue };
            let reduced = v.doc.viewport().reduced_motion;
            // `var(--boink-m-PROP)`: the values, measured after the first pass
            // (no animation on it).
            let mut sizes: Vec<Vec<String>> = Vec::new();
            for (w, el, _, _, spec, _) in &starts {
                sizes.push(if *w == k { spec.measures().iter().map(|(p, _)| v.doc.resolved_style_value(*el, p)).collect() } else { Vec::new() });
            }
            let mut m = v.doc.mutate();
            for ((w, el, side, n, spec, delay), size) in starts.iter().zip(&sizes) {
                if *w != k || (reduced && !spec.always) {
                    continue;
                }
                for ((_, var), val) in spec.measures().iter().zip(size) {
                    m.set_style_property(*el, var, val);
                }
                let css = spec.animation(&Spec::rule_name(*n, *side), *delay);
                write_anim(&mut m, *el, Some(&css), flip_css(&anim.flips, k, *el));
                anim.motions.push(Motion { k, el: *el, side: *side, spec: spec.clone(), start: now, delay: *delay, css });
            }
            for &(w, el) in &ins {
                if w == k && m.doc.get_node(el).is_some() {
                    m.clear_attribute(el, attr_name("data-closed"));
                }
            }
            for &(w, el) in &outs {
                if w == k && m.doc.get_node(el).is_some() {
                    m.set_attribute(el, attr_name("data-closed"), "");
                }
            }
            drop(m);
            v.dirty = true;
            v.resolve();
        }
        self.anim.entering.extend(ins);
    }

    /// FLIP after the batch's ops, before `phases` (docs/ANIMATION_DESIGN.md 8.6, `runtime.js`
    /// `flipPlay`). 1: a recorded element that leaves leaves the flow at its first place
    /// (Svelte's `fix_position`): inline `position: absolute`, its width and height, and
    /// `left`/`top` from a style pass at 0. 2: each other recorded element loses its running
    /// FLIP; after that style pass all new places are read; each element that moved or changed
    /// size gets the delta variables and its spec's intro rule (docs/ANIMATION_ENGINES.md 12.3),
    /// and a style pass starts them. Under reduced motion no element moves unless its spec says
    /// `always`. A spec with no frames (`css`, an old `flip ...`) does not play.
    fn flip_play(&mut self) {
        let recs = std::mem::take(&mut self.anim.first);
        let mut docs: Vec<usize> = recs.iter().map(|r| r.0).collect();
        docs.sort();
        docs.dedup();
        let now = crate::anim::now();
        for k in docs {
            let Blitz { wins, anim, .. } = self;
            let Some(v) = wins.get_mut(k).and_then(|w| w.as_mut()) else { continue };
            // (element, first x, first y, its style attribute)
            let mut fixing: Vec<(NodeId, f64, f64, Option<String>)> = Vec::new();
            let mut moving: Vec<(NodeId, f64, f64, f64, f64)> = Vec::new();
            {
                let BlitzView { doc, listeners, .. } = &mut *v;
                let mut m = doc.mutate();
                for &(_, el, x, y, w0, h0) in recs.iter().filter(|r| r.0 == k) {
                    if !m.doc.get_node(el).is_some_and(|n| n.flags.is_in_document()) {
                        continue;
                    }
                    let leaving = in_leave(m.doc, listeners, el);
                    if leaving && anim.fixed.contains_key(&(k, el)) {
                        continue;
                    }
                    stop_flip(&mut m, &mut anim.flips, motion_css(&anim.motions, k, el), k, el);
                    if !leaving {
                        moving.push((el, x, y, w0, h0));
                        continue;
                    }
                    let pos = m.doc.resolved_style_value(el, "position");
                    if pos == "absolute" || pos == "fixed" {
                        continue;
                    }
                    let (w, h) = (m.doc.resolved_style_value(el, "width"), m.doc.resolved_style_value(el, "height"));
                    let keep = attr_of(m.doc, el, "style");
                    for (p, val) in FIX.iter().zip([String::from("absolute"), w, h, "0px".into(), "0px".into()]) {
                        m.set_style_property(el, p, &val);
                    }
                    fixing.push((el, x, y, keep));
                }
            }
            if fixing.is_empty() && moving.is_empty() {
                continue;
            }
            v.dirty = true;
            v.resolve();
            let reduced = v.doc.viewport().reduced_motion;
            {
                let mut m = v.doc.mutate();
                for (el, x, y, keep) in fixing {
                    if let Some(b) = m.doc.get_client_bounding_rect(el) {
                        m.set_style_property(el, "left", &format!("{}px", x - b.x));
                        m.set_style_property(el, "top", &format!("{}px", y - b.y));
                    }
                    anim.fixed.insert((k, el), keep);
                }
                // All the new places first (one layout), then the plays.
                let lasts: Vec<Option<(f64, f64, f64, f64)>> = moving.iter().map(|&(el, ..)| m.doc.get_client_bounding_rect(el).map(|r| (r.x, r.y, r.width, r.height))).collect();
                for (&(el, x, y, w0, h0), last) in moving.iter().zip(lasts) {
                    let Some((lx, ly, lw, lh)) = last else { continue };
                    let text = attr_of(m.doc, el, "data-boink-animate").unwrap_or_default();
                    let Some((n, spec)) = anim.spec(&text) else { continue };
                    let (dx, dy) = (x - lx, y - ly);
                    let sx = if lw != 0.0 { w0 / lw } else { 1.0 };
                    let sy = if lh != 0.0 { h0 / lh } else { 1.0 };
                    let still = dx.abs() < 1e-3 && dy.abs() < 1e-3 && (sx - 1.0).abs() < 1e-6 && (sy - 1.0).abs() < 1e-6;
                    if still || (reduced && !spec.always) {
                        continue;
                    }
                    for (var, val) in FLIP_VARS.iter().zip([format!("{dx}px"), format!("{dy}px"), format!("{sx}"), format!("{sy}")]) {
                        m.set_style_property(el, var, &val);
                    }
                    let css = spec.flip_animation(&Spec::rule_name(n, Side::In));
                    write_anim(&mut m, el, motion_css(&anim.motions, k, el), Some(&css));
                    anim.flips.push(FlipPlay { k, el, start: now, end_ms: spec.delay + spec.duration, css });
                }
            }
            v.resolve();
        }
    }

    /// The leaving blocks whose outro ended (no animation that is not finished runs under
    /// their range, an infinite one aside; `runs_at`: the end on the host's clock in ms) or
    /// that passed `GUARD_S`, in LEAVE order: the
    /// host calls the engine's `left` for each. The intros that ended lose `data-enter` and
    /// `data-transition`. Reads the animation state of the last style pass.
    pub fn finished_leaves(&mut self) -> Vec<u64> {
        if self.anim.entering.is_empty() && self.anim.leaves.is_empty() && self.anim.motions.is_empty() && self.anim.flips.is_empty() {
            return Vec::new();
        }
        let now = crate::anim::now();
        // The FLIPs that ended (on the host's clock in ms, 8.6.6: Stylo's own end can be a
        // rounding step later) lose their inline values; the next style pass cancels them.
        for f in std::mem::take(&mut self.anim.flips) {
            let Some(v) = self.wins.get_mut(f.k).and_then(|w| w.as_mut()) else { continue };
            if v.doc.get_node(f.el).is_none() {
                continue;
            }
            if (now - f.start) * 1000.0 + 1e-6 < f.end_ms {
                self.anim.flips.push(f);
                continue;
            }
            end_flip(&mut v.doc.mutate(), f.el, motion_css(&self.anim.motions, f.k, f.el));
            v.dirty = true;
        }
        // The frames intros that ended lose their inline animation (no fill stays).
        for p in std::mem::take(&mut self.anim.motions) {
            let Some(v) = self.wins.get_mut(p.k).and_then(|w| w.as_mut()) else { continue };
            if v.doc.get_node(p.el).is_none() {
                continue;
            }
            if p.side == Side::Out || !p.ended(now) {
                self.anim.motions.push(p);
                continue;
            }
            clear_motion(&mut v.doc.mutate(), p.el, &p.spec, flip_css(&self.anim.flips, p.k, p.el));
            v.dirty = true;
        }
        for (k, el) in std::mem::take(&mut self.anim.entering) {
            let Some(v) = self.wins.get_mut(k).and_then(|w| w.as_mut()) else { continue };
            if v.doc.get_node(el).is_none() {
                continue;
            }
            if runs(&v.doc, &[el]) {
                self.anim.entering.push((k, el));
                continue;
            }
            let mut m = v.doc.mutate();
            m.clear_attribute(el, attr_name("data-enter"));
            m.clear_attribute(el, attr_name("data-transition"));
            drop(m);
            v.dirty = true;
        }
        let mut done = Vec::new();
        for l in std::mem::take(&mut self.anim.leaves) {
            let over = match self.wins.get(l.k).and_then(|w| w.as_ref()) {
                Some(v) => !runs_at(&v.doc, &l.nodes, l.since, now) || now - l.since >= GUARD_S,
                None => true,
            };
            if over {
                done.push(l.block);
            } else {
                self.anim.leaves.push(l);
            }
        }
        done
    }

    /// The frames specs registered so far: one per spec text (8.5; `expect keyframes N`).
    pub fn keyframes(&self) -> usize {
        self.anim.registered
    }

    /// The host's report lines since the last call: one per spec text with no frames that is
    /// not `css` (step E4). The harness fails on them as on the engine's check lines; a window
    /// prints them.
    pub fn take_reports(&mut self) -> Vec<String> {
        std::mem::take(&mut self.anim.reports)
    }

    /// Every open document's host `<style>` has the frames specs' rules.
    fn sync_keyframes(&mut self) {
        if self.anim.rules.is_empty() {
            return;
        }
        let Blitz { wins, anim, .. } = self;
        for v in wins.iter_mut().flatten() {
            v.set_keyframes(&anim.rules);
        }
    }

    /// When the guard of the first waiting leave ends (s, the animation clock).
    pub fn leave_deadline(&self) -> Option<f64> {
        self.anim.leaves.iter().map(|l| l.since + GUARD_S).reduce(f64::min)
    }

    /// Show dev mode's error over every window, or remove it (None; `BlitzView::set_overlay`).
    pub fn set_overlay(&mut self, text: Option<&str>) {
        self.overlay = text.map(String::from);
        for w in self.wins.iter_mut().flatten() {
            w.set_overlay(text);
        }
    }

    /// Show dev mode's notice over every window, or remove it (None; `BlitzView::set_notice`).
    pub fn set_notice(&mut self, text: Option<&str>) {
        self.notice = text.map(String::from);
        for w in self.wins.iter_mut().flatten() {
            w.set_notice(text);
        }
    }

    /// The main window's document.
    pub fn main(&mut self) -> &mut BlitzView {
        self.wins[0].as_mut().expect("the main document")
    }

    pub fn win(&mut self, k: usize) -> Option<&mut BlitzView> {
        self.wins.get_mut(k).and_then(|w| w.as_mut())
    }

    /// The open windows' indexes, the main one first.
    pub fn open(&self) -> Vec<usize> {
        self.wins.iter().enumerate().filter(|(_, w)| w.is_some()).map(|(k, _)| k).collect()
    }

    pub fn take_opened(&mut self) -> Vec<usize> {
        std::mem::take(&mut self.opened)
    }

    pub fn take_closed(&mut self) -> Vec<usize> {
        std::mem::take(&mut self.closed)
    }

    pub fn take_changed(&mut self) -> Vec<usize> {
        let mut v = std::mem::take(&mut self.changed);
        v.sort();
        v.dedup();
        v
    }

    /// The node of a handle and its window.
    pub fn node_of(&self, h: u32) -> Option<(usize, NodeId)> {
        self.handles.get(h as usize).copied().flatten()
    }

    /// The window of a `boink-window` element (in the document of window `doc`).
    pub fn window_of_element(&self, doc: usize, n: NodeId) -> Option<usize> {
        self.win_of_el.get(&(doc, n)).copied()
    }

    /// Any document changed since the last call (and forget it).
    pub fn take_dirty(&mut self) -> bool {
        let mut any = false;
        for w in self.wins.iter_mut().flatten() {
            any |= w.take_dirty();
        }
        any
    }

    /// Apply a batch of ops: runs of ops on one document in one `mutate()` each (the
    /// mutator's drop processes `<style>` elements and form owners), then the documents
    /// load what they linked (stylesheets).
    pub fn apply_all(&mut self, ops: &[Op]) {
        if ops.is_empty() {
            return;
        }
        // FLIP (8.6): the first places come from a layout at the animation clock now, before
        // any op of the batch (a running FLIP's translate is part of a place).
        let mut flip_docs: Vec<usize> = ops.iter().filter_map(|op| if let Op::Flip { anchor } = op { self.node_of(*anchor).map(|(k, _)| k) } else { None }).collect();
        flip_docs.sort();
        flip_docs.dedup();
        for k in flip_docs {
            if let Some(v) = self.win(k) {
                v.resolve();
            }
        }
        let mut i = 0;
        let mut touched: Vec<usize> = Vec::new();
        while i < ops.len() {
            match &ops[i] {
                Op::Template { id, html, refs } => {
                    // The frames specs of its marks are registered once, when it arrives (8.5).
                    if html.contains(" data-boink-") {
                        for t in crate::motion::specs_in(html) {
                            self.anim.spec(&t);
                        }
                    }
                    if self.templates.insert(*id, (html.clone(), refs.clone(), html.contains("<boink-window"))).is_some() {
                        for v in self.wins.iter_mut().flatten() {
                            v.forget_proto(*id);
                        }
                    }
                    i += 1;
                    continue;
                }
                Op::Sub { .. } | Op::Unsub { .. } | Op::Lazy(_) => {
                    i += 1;
                    continue;
                }
                _ => {}
            }
            let k = target(&self.handles, &ops[i]).unwrap_or(0);
            if !touched.contains(&k) {
                touched.push(k);
            }
            let (next, found, gone) = self.apply_run(k, ops, i);
            i = next;
            for w in gone {
                self.close_window(w);
            }
            let mut found = found;
            for j in 0..found.len() {
                let (first, later) = found.split_at_mut(j + 1);
                self.open_window(first[j], later);
            }
        }
        for k in touched {
            if let Some(v) = self.win(k) {
                // Linked stylesheets and fonts were fetched synchronously from the embedded
                // assets; install them now.
                v.doc.handle_messages();
            }
        }
        self.sync_keyframes();
        if !self.anim.first.is_empty() {
            self.flip_play();
        }
        if !(self.anim.fresh_in.is_empty() && self.anim.fresh_out.is_empty() && self.anim.fresh_motion.is_empty()) {
            self.phases();
        }
        let changed = self.changed.clone();
        for k in changed {
            self.read_window_attrs(k);
        }
    }

    /// Apply ops from `start` while they write to document `k`. Returns the next op, the
    /// window elements a clone made (the run ends after that clone, so the content cloned
    /// next finds the window's anchor in its new document) and the windows whose element
    /// was removed.
    fn apply_run(&mut self, k: usize, ops: &[Op], start: usize) -> (usize, Vec<Found>, Vec<usize>) {
        let Blitz { wins, handles, templates, win_of_el, changed, anim, .. } = self;
        let Some(view) = wins.get_mut(k).and_then(|w| w.as_mut()) else {
            crate::roc::fatal(&format!("blitz applier: an op for window {k}, which is closed"));
        };
        view.dirty = true;
        let BlitzView { doc, body, listeners, files, fields, protos, .. } = view;
        let body = *body;
        let mut m = doc.mutate();
        let mut found: Vec<Found> = Vec::new();
        let mut gone: Vec<usize> = Vec::new();
        let node = |handles: &Vec<Option<(usize, NodeId)>>, h: u32| -> NodeId {
            match handles.get(h as usize).copied().flatten() {
                Some((w, n)) if w == k => n,
                Some((w, _)) => crate::roc::fatal(&format!("blitz applier: handle {h} is in window {w}, the op is for window {k}")),
                None => crate::roc::fatal(&format!("blitz applier: no node for handle {h}")),
            }
        };
        let set_handle = |handles: &mut Vec<Option<(usize, NodeId)>>, h: u32, n: NodeId| {
            let h = h as usize;
            if handles.len() <= h {
                handles.resize(h + 1, None);
            }
            handles[h] = Some((k, n));
        };
        let mut i = start;
        while i < ops.len() {
            let op = &ops[i];
            match target(handles, op) {
                Some(t) if t != k => break,
                None if !matches!(op, Op::Sub { .. } | Op::Unsub { .. }) => break,
                _ => {}
            }
            i += 1;
            match op {
                Op::Template { .. } | Op::Sub { .. } | Op::Unsub { .. } | Op::Lazy(_) => {}
                Op::Clone { tmpl, base, before } => {
                    let Some((html, refs, has_window)) = templates.get(tmpl) else { crate::roc::fatal(&format!("blitz applier: no template {tmpl}")) };
                    // The insertion parent: `before`'s parent, or the main `<body>`.
                    let b = if *before == NONE { None } else { Some(node(handles, *before)) };
                    let parent = match b {
                        None => Some(body),
                        Some(b) => m.doc.get_node(b).unwrap().parent,
                    };
                    let ns = child_ns(parent.and_then(|p| m.element_name(p)));
                    let key = (*tmpl, ns);
                    if !protos.contains_key(&key) {
                        let kids = prototype(&mut m, html, ns);
                        if html.contains("<select") {
                            crate::select::note_list_boxes(m.doc, &kids);
                        }
                        protos.insert(key, Proto { kids });
                    }
                    let clones: Vec<NodeId> = protos[&key].kids.iter().map(|&c| m.deep_clone_node(c)).collect();
                    for (r, path) in refs.iter().enumerate() {
                        let Some(n) = fragment::resolve(&clones, path, |n| m.doc.get_node(n).map(|x| &x.children[..])) else {
                            crate::roc::fatal(&fragment::ref_miss("blitz applier", *tmpl, r, path, html, clones.len()));
                        };
                        set_handle(handles, base + r as u32, n);
                    }
                    match b {
                        None => m.append_children(body, &clones),
                        Some(b) => m.insert_nodes_before(b, &clones),
                    }
                    // A clone of a template with animation marks: its refs are the block's own
                    // elements (INTRO, LEAVE).
                    if html.contains(" data-boink-") {
                        anim.clones.insert(*base, refs.len() as u32);
                    } else if !anim.clones.is_empty() {
                        anim.clones.remove(base);
                    }
                    if html.contains("data-gpu") {
                        crate::gpu_surface::sync_tree(&mut m, &clones);
                    }
                    if *has_window {
                        let mut stack: Vec<NodeId> = clones.iter().rev().copied().collect();
                        while let Some(n) = stack.pop() {
                            if m.element_name(n).is_some_and(|q| &*q.local == "boink-window") {
                                found.push((k, n, *base, refs.len()));
                            }
                            for &c in m.doc.get_node(n).unwrap().children.iter().rev() {
                                stack.push(c);
                            }
                        }
                        if !found.is_empty() {
                            break;
                        }
                    }
                }
                Op::Text { h, value } => {
                    let n = node(handles, *h);
                    match &m.doc.get_node(n).unwrap().data {
                        NodeData::Comment { .. } => {
                            let t = m.create_text_node(value);
                            if m.doc.get_node(n).unwrap().parent.is_some() {
                                m.insert_nodes_before(n, &[t]);
                            }
                            m.remove_and_drop_node_with(n, &mut |d| {
                                listeners.remove(&d);
                            });
                            set_handle(handles, *h, t);
                        }
                        NodeData::Text(_) => m.set_node_text(n, value),
                        _ => crate::roc::fatal("blitz applier: TEXT on an element"),
                    }
                }
                Op::Attr { h, name, value } => {
                    let n = node(handles, *h);
                    let q = op_attr(m.element_name(n), name);
                    let style = q.ns == ns!() && &*q.local == "style";
                    let list_box = matches!(&*q.local, "multiple" | "size");
                    let gpu = &*q.local == "data-gpu";
                    m.set_attribute(n, q, value);
                    if gpu {
                        crate::gpu_surface::sync(&mut m, n);
                    }
                    if list_box {
                        crate::select::note_list_box(m.doc, n);
                    }
                    // A write of the style attribute replaces a fix (8.6): a REVIVE keeps it.
                    if style && !anim.fixed.is_empty() {
                        anim.fixed.remove(&(k, n));
                    }
                    if style {
                        keep_files(&mut m, files, n);
                    }
                    if let Some(&w) = win_of_el.get(&(k, n)) {
                        changed.push(w);
                    }
                }
                Op::Prop { h, name, value } => {
                    let n = node(handles, *h);
                    let q = op_attr(m.element_name(n), name);
                    let is_value = q.ns == ns!() && &*q.local == "value";
                    if is_value {
                        textarea_editor(&mut m, n, value);
                    }
                    if q.ns == ns!() {
                        fields.set(n, q.local.clone(), Model::Text(value.clone()));
                    }
                    let input = if is_value { m.doc.get_node(n).unwrap().element_data().and_then(|e| e.text_input_data()) } else { None };
                    let keep_editor = input.is_some_and(|t| t.editor.text() == value.as_str());
                    // I1: nothing is written to a field that composes; the value is held until
                    // its composition ends (`fields::end_pass`).
                    let hold = !keep_editor && input.is_some_and(|t| fields.composing(n, t));
                    if hold {
                        fields.held.insert(n);
                    }
                    if keep_editor || hold {
                        if let Some(el) = m.doc.get_node_mut(n).unwrap().element_data_mut() {
                            el.attrs.set(q, value);
                        }
                    } else {
                        m.set_attribute(n, q, value);
                    }
                    // A file input's `value` set to the empty string empties its list of selected
                    // files (HTML 4.10.5.4, the "filename" mode); another value only sets the
                    // attribute, where a browser throws.
                    if is_value && value.is_empty() && crate::router::is_file_input(m.doc, n) && !crate::store::mutant("file-value-kept") && files.remove(&n).is_some() {
                        crate::fileinput::show(&mut m, n, None);
                        m.doc.mark_accessibility_node(n);
                    }
                }
                Op::Hole { h, name } => {
                    let n = node(handles, *h);
                    let q = op_attr(m.element_name(n), name);
                    if q.ns == ns!() {
                        fields.set(n, q.local, Model::Flag(false));
                    }
                }
                Op::Bool { h, name, on } => {
                    let n = node(handles, *h);
                    let q = op_attr(m.element_name(n), name);
                    if q.ns == ns!() {
                        fields.set(n, q.local.clone(), Model::Flag(*on));
                    }
                    let checked = q.ns == ns!() && &*q.local == "checked";
                    let style = q.ns == ns!() && &*q.local == "style";
                    let list_box = *on && &*q.local == "multiple";
                    let gpu = &*q.local == "data-gpu";
                    if *on {
                        m.set_attribute(n, q, "");
                    } else {
                        m.clear_attribute(n, q);
                    }
                    if gpu {
                        crate::gpu_surface::sync(&mut m, n);
                    }
                    if list_box {
                        crate::select::note_list_box(m.doc, n);
                    }
                    if style {
                        keep_files(&mut m, files, n);
                    }
                    if checked {
                        if let Some(el) = m.doc.get_node_mut(n).unwrap().element_data_mut() {
                            if el.checkbox_input_checked().is_some() {
                                el.set_checkbox_input_checked(*on);
                            }
                        }
                    }
                    if let Some(&w) = win_of_el.get(&(k, n)) {
                        changed.push(w);
                    }
                }
                Op::On { h, event, block, handler, flags } => {
                    let n = node(handles, *h);
                    let l = listeners.entry(n).or_default();
                    l.retain(|(e, ..)| e != event);
                    l.push((event.clone(), *block, *handler, *flags));
                    // The accessibility tree's Click action follows the `click` listeners
                    // (a11y.rs); the node is sent again (Q5a)
                    m.doc.mark_accessibility_node(n);
                }
                Op::Move { first, last, before } => {
                    let list = range(m.doc, node(handles, *first), node(handles, *last));
                    if *before == NONE {
                        m.append_children(body, &list);
                    } else {
                        let b = node(handles, *before);
                        m.insert_nodes_before(b, &list);
                    }
                }
                Op::Remove { first, last } => {
                    let list = range(m.doc, node(handles, *first), node(handles, *last));
                    if anim.any() {
                        anim.forget(m.doc, k, &list);
                    }
                    for n in list {
                        remove(&mut m, n, k, listeners, files, fields, win_of_el, &mut gone);
                    }
                }
                Op::Intro { first, last, base } => {
                    let list = range(m.doc, node(handles, *first), node(handles, *last));
                    for el in playing(m.doc, handles, &anim.clones, k, *base, &list, "in") {
                        if let Some(s) = spec_text(m.doc, el, Side::In).and_then(|t| anim.spec(&t)) {
                            anim.play(&mut m, k, el, Side::In, s);
                            continue;
                        }
                        anim.stop(&mut m, k, el);
                        for a in ["data-closed", "data-enter", "data-transition"] {
                            m.set_attribute(el, attr_name(a), "");
                        }
                        anim.fresh_in.push((k, el));
                    }
                }
                Op::Leave { block, first, last, base } => {
                    let list = range(m.doc, node(handles, *first), node(handles, *last));
                    // Not the elements of a leaving block in the range (an item that left
                    // first): they stay in their own leave, also when this block comes back.
                    let els: Vec<NodeId> = playing(m.doc, handles, &anim.clones, k, *base, &list, "out").into_iter().filter(|&el| !in_leave(m.doc, listeners, el)).collect();
                    for &el in &els {
                        if let Some(s) = spec_text(m.doc, el, Side::Out).and_then(|t| anim.spec(&t)) {
                            anim.play(&mut m, k, el, Side::Out, s);
                            continue;
                        }
                        anim.stop(&mut m, k, el);
                        m.clear_attribute(el, attr_name("data-enter"));
                        m.set_attribute(el, attr_name("data-leave"), "");
                        m.set_attribute(el, attr_name("data-transition"), "");
                        anim.fresh_in.retain(|&e| e != (k, el));
                        anim.entering.retain(|&e| e != (k, el));
                        anim.fresh_out.push((k, el));
                    }
                    // Inert: no hit, no focus, and the router gives its events to no handler.
                    for &n in &list {
                        if m.element_name(n).is_some() {
                            m.set_attribute(n, attr_name("inert"), "");
                        }
                        listeners.entry(n).or_default().push((LEAVING.to_string(), *block, 0, 0));
                    }
                    anim.leaves.push(Leave { block: *block, base: *base, k, nodes: list, els, since: crate::anim::now() });
                }
                Op::Revive { base, .. } => {
                    // The leave of this block (its clone's base) ends without `left`.
                    let Some(at) = anim.leaves.iter().position(|l| l.k == k && l.base == *base) else { continue };
                    let l = anim.leaves.remove(at);
                    // Its own nodes take input again; a leaving block under it keeps its mark.
                    for &n in &l.nodes {
                        if m.doc.get_node(n).is_none() {
                            continue;
                        }
                        let still = match listeners.get_mut(&n) {
                            Some(ls) => {
                                ls.retain(|(e, b, ..)| !(e == LEAVING && *b == l.block));
                                ls.iter().any(|(e, ..)| e == LEAVING)
                            }
                            None => false,
                        };
                        if !still && m.element_name(n).is_some() {
                            m.clear_attribute(n, attr_name("inert"));
                            // Back into the flow (8.6).
                            if let Some(keep) = anim.fixed.remove(&(k, n)) {
                                unfix(&mut m, n, keep);
                                keep_files(&mut m, files, n);
                            }
                        }
                    }
                    // Its elements go to the enter phase; `phases` takes `data-closed` away
                    // after a style pass, so their transitions reverse from the current value.
                    for &el in &l.els {
                        if m.doc.get_node(el).is_none() {
                            continue;
                        }
                        if let Some(s) = spec_text(m.doc, el, Side::In).and_then(|t| anim.spec(&t)) {
                            anim.play(&mut m, k, el, Side::In, s);
                            continue;
                        }
                        anim.stop(&mut m, k, el);
                        m.clear_attribute(el, attr_name("data-leave"));
                        m.set_attribute(el, attr_name("data-enter"), "");
                        m.set_attribute(el, attr_name("data-transition"), "");
                        anim.fresh_out.retain(|&e| e != (k, el));
                        anim.fresh_in.push((k, el));
                    }
                }
                Op::Flip { anchor } => {
                    // The places of the marked elements before the anchor, before the ops move
                    // them; the first record of an element in the batch counts (8.6).
                    let a = node(handles, *anchor);
                    let Some(p) = m.doc.get_node(a).and_then(|x| x.parent) else { continue };
                    let kids = m.doc.get_node(p).unwrap().children.clone();
                    let at = kids.iter().position(|&c| c == a).unwrap_or(0);
                    for &n in kids[..at].iter().rev() {
                        let Some(text) = attr_of(m.doc, n, "data-boink-animate") else { continue };
                        if anim.first.iter().any(|f| (f.0, f.1) == (k, n)) {
                            continue;
                        }
                        // A `keyframes` spec from an attribute hole is registered here, before
                        // the batch's rules go to the documents (E2; one per spec text).
                        anim.spec(&text);
                        if let Some(r) = m.doc.get_client_bounding_rect(n) {
                            anim.first.push((k, n, r.x, r.y, r.width, r.height));
                        }
                    }
                }
            }
        }
        (i, found, gone)
    }

    /// A `boink-window` element was cloned into window `d`'s document: the main window's
    /// element, or a new window with its own document (5.3).
    fn open_window(&mut self, (d, el, base, nrefs): Found, later: &mut [Found]) {
        if d == 0 && self.wins[0].as_ref().is_some_and(|w| w.el.is_none()) {
            self.win_of_el.insert((0, el), 0);
            self.main().el = Some((0, el));
            self.read_window_attrs(0);
            return;
        }
        let Some(parent) = self.win(d) else { return };
        let scale = parent.doc.viewport().scale();
        let scheme = parent.doc.viewport().color_scheme;
        let attrs = read_attrs(parent, el);
        let (w, h) = attrs.size.unwrap_or(DEFAULT_CHILD_SIZE);
        let kids: Vec<NodeId> = parent.get(el).children.to_vec();
        let k = self.wins.len();
        let mut view = BlitzView::new(HostShell::new(), w as u32, h as u32, scale, self.fonts);
        view.set_keyframes(&self.anim.rules);
        view.doc.viewport_mut().color_scheme = scheme;
        view.el = Some((d, el));
        if let Some(t) = &attrs.title {
            view.shell.set_title(t);
        }
        view.attrs = attrs;
        // The content moves to the window's document: (node here, its copy there).
        let mut moved: Vec<(NodeId, NodeId)> = Vec::new();
        {
            let body = view.body;
            let parent = &self.wins[d].as_ref().unwrap().doc;
            let mut m = view.doc.mutate();
            let copies: Vec<NodeId> = kids.iter().map(|&c| copy_node(parent, c, &mut m, &mut moved)).collect();
            m.append_children(body, &copies);
            crate::gpu_surface::sync_tree(&mut m, &copies);
        }
        for h in base as usize..(base as usize + nrefs).min(self.handles.len()) {
            if let Some((hw, hn)) = self.handles[h] {
                if hw == d {
                    if let Some(&(_, a)) = moved.iter().find(|(c, _)| *c == hn) {
                        self.handles[h] = Some((k, a));
                    }
                }
            }
        }
        {
            let parent = self.wins[d].as_mut().unwrap();
            let mut m = parent.doc.mutate();
            // The other entries of `moved` are descendants of these.
            for c in kids {
                m.remove_and_drop_node_with(c, &mut |_| {});
            }
        }
        if let Some(t) = &self.overlay {
            view.set_overlay(Some(t));
        }
        if let Some(t) = &self.notice {
            view.set_notice(Some(t));
        }
        self.wins.push(Some(view));
        self.win_of_el.insert((d, el), k);
        self.opened.push(k);
        // A window element written inside this content moved with it.
        for f in later {
            if f.0 == d {
                if let Some(&(_, a)) = moved.iter().find(|(c, _)| *c == f.1) {
                    (f.0, f.1) = (k, a);
                }
            }
        }
    }

    /// Window `k`'s element was removed: close it and the windows inside it. The main
    /// window keeps its document (content outside any window stays there).
    fn close_window(&mut self, k: usize) {
        self.win_of_el.retain(|_, w| *w != k);
        if k == 0 {
            if let Some(m) = self.wins[0].as_mut() {
                m.el = None;
            }
            self.main_gone = true;
            return;
        }
        if self.wins.get(k).is_none_or(|w| w.is_none()) {
            return;
        }
        // Windows whose element is in this document go with it.
        let inner: Vec<usize> = self.win_of_el.iter().filter(|((d, _), _)| *d == k).map(|(_, &w)| w).collect();
        for w in inner {
            self.close_window(w);
        }
        if let Some(v) = self.wins[k].take() {
            v.shell.detach();
        }
        self.closed.push(k);
    }

    /// Read window `k`'s element's attributes (title, size, limits, position, resizable).
    fn read_window_attrs(&mut self, k: usize) {
        let Some((d, el)) = self.win(k).and_then(|v| v.el) else { return };
        let Some(holder) = self.win(d) else { return };
        let a = read_attrs(holder, el);
        let Some(v) = self.win(k) else { return };
        if let Some(t) = &a.title {
            if v.attrs.title.as_ref() != Some(t) {
                v.shell.set_title(t);
            }
        }
        if v.attrs != a {
            v.attrs = a;
            if !self.changed.contains(&k) {
                self.changed.push(k);
            }
        }
    }

    // ------------------------------------------------------------ reading the DOM

    /// The canonical form of the main `<body>` (`runtime.js` `canon`): comments dropped,
    /// adjacent texts joined, attributes sorted, without leaving nodes and the phase
    /// attributes of an animation; the children Blitz adds to void elements
    /// (the label text of `<input type=submit>`) are not part of the DOM the engine made;
    /// a secondary window's element holds its document's `<body>`.
    pub fn canon(&self) -> String {
        match self.wins[0].as_ref() {
            Some(v) => self.canon_of(0, v.body),
            None => String::new(),
        }
    }

    pub fn canon_of(&self, k: usize, n: NodeId) -> String {
        let Some(v) = self.wins.get(k).and_then(|w| w.as_ref()) else { return String::new() };
        let mut out = String::new();
        let mut text = String::new();
        let node = v.doc.get_node(n).unwrap();
        for &c in node.children.iter() {
            // A leaving block's nodes are not the view's any more.
            if self.anim.leaves.iter().any(|l| l.k == k && l.nodes.contains(&c)) {
                continue;
            }
            let cn = v.doc.get_node(c).unwrap();
            // The spacers and fillers of a lazy each (`lazy.rs`) are the host's, not the view's.
            if crate::lazy::is_spacer(cn) {
                continue;
            }
            match &cn.data {
                NodeData::Text(t) => text.push_str(&t.content),
                NodeData::Element(el) => {
                    out.push_str(&esc(&text));
                    text.clear();
                    let tag = el.name.local.to_string();
                    let xlink = |at: &blitz_dom::Attribute| if at.name.ns == ns!(xlink) { "xlink:" } else { "" };
                    let mut a: Vec<String> = el.attrs().iter().filter(|at| !PHASE.contains(&&*at.name.local) && crate::opdom::law_attr(&tag, &at.name.local)).map(|at| format!("{}{}=\"{}\"", xlink(at), at.name.local, esc_attr(&at.value))).collect();
                    a.sort();
                    let mut open = vec![tag.clone()];
                    open.extend(a);
                    let inner = match self.win_of_el.get(&(k, c)) {
                        Some(&w) if w != 0 => match self.wins.get(w).and_then(|x| x.as_ref()) {
                            Some(wv) => self.canon_of(w, wv.body),
                            None => String::new(),
                        },
                        _ if fragment::is_void(ns_of(&el.name), &tag) => String::new(),
                        _ => self.canon_of(k, c),
                    };
                    out.push_str(&format!("<{}>{inner}</{tag}>", open.join(" ")));
                }
                _ => {}
            }
        }
        out.push_str(&esc(&text));
        out
    }

    /// The top nodes of the leaving blocks of window `k` (their outro runs): not rows of a lazy
    /// each any more, so `lazy.rs` leaves their height out of the row before them.
    pub fn leaving_nodes(&self, k: usize) -> Vec<NodeId> {
        self.anim.leaves.iter().filter(|l| l.k == k).flat_map(|l| l.nodes.iter().copied()).collect()
    }

    /// The elements matching a CSS selector in every open window (the main window first),
    /// each in document order.
    pub fn query_all(&self, sel: &str) -> Result<Vec<(usize, NodeId)>, String> {
        let mut out = Vec::new();
        for (k, w) in self.wins.iter().enumerate() {
            if let Some(v) = w {
                out.extend(v.query_all(sel)?.into_iter().map(|n| (k, n)));
            }
        }
        Ok(out)
    }

    /// The window an element is shown in: its document's, or for a `boink-window`
    /// element, the window it makes.
    pub fn window_shown(&self, k: usize, n: NodeId) -> usize {
        self.win_of_el.get(&(k, n)).copied().unwrap_or(k)
    }
}

/// Remove `n` from window `k`'s document; note the windows whose element goes with it.
#[allow(clippy::too_many_arguments)]
fn remove(m: &mut DocumentMutator, n: NodeId, k: usize, listeners: &mut HashMap<NodeId, Vec<Listener>>, files: &mut HashMap<NodeId, crate::fileinput::Chosen>, fields: &mut Fields, win_of_el: &HashMap<(usize, NodeId), usize>, gone: &mut Vec<usize>) {
    m.remove_and_drop_node_with(n, &mut |d| {
        listeners.remove(&d);
        files.remove(&d);
        fields.forget(d);
        if let Some(&w) = win_of_el.get(&(k, d)) {
            gone.push(w);
        }
    });
}

/// A copy of node `n` of `from` and of its subtree in the document of `m`, detached; `copied`
/// gets each node with its copy. Only for nodes of a fresh clone: it copies names, attributes
/// and text, not what ops or layout add to a node later.
fn copy_node(from: &BaseDocument, n: NodeId, m: &mut DocumentMutator, copied: &mut Vec<(NodeId, NodeId)>) -> NodeId {
    let node = from.get_node(n).unwrap();
    let copy = match &node.data {
        NodeData::Element(el) => m.create_element(el.name.clone(), el.attrs().to_vec()),
        NodeData::Text(t) => m.create_text_node(&t.content),
        _ => m.create_comment_node(""),
    };
    copied.push((n, copy));
    let kids: Vec<NodeId> = node.children.iter().map(|&c| copy_node(from, c, m, copied)).collect();
    m.append_children(copy, &kids);
    copy
}

/// The `style` attribute of `n` was written, which replaced its inline style: a file input with
/// chosen files shows them again.
fn keep_files(m: &mut DocumentMutator, files: &HashMap<NodeId, crate::fileinput::Chosen>, n: NodeId) {
    if let Some(c) = files.get(&n) {
        crate::fileinput::show(m, n, Some(&c.drawn));
    }
}

/// A `value` is written to `n`: a `<textarea>` with no editor yet gets its editor with that
/// text (DF2). Layout keeps an editor it finds (Blitz `create_text_editor`) and gives it the
/// element's style; without one it would make one from the text in the element.
fn textarea_editor(m: &mut DocumentMutator, n: NodeId, value: &str) {
    if crate::store::mutant("textarea-from-content") {
        return;
    }
    let Some(el) = m.doc.get_node_mut(n).and_then(|x| x.element_data_mut()) else { return };
    if el.name.ns != ns!(html) || &*el.name.local != "textarea" || el.text_input_data().is_some() {
        return;
    }
    let mut input = TextInputData::new(true);
    input.editor.set_text(value);
    el.special_data = SpecialElementData::TextInput(input);
}

/// A `boink-window` element's attributes.
fn read_attrs(v: &BlitzView, el: NodeId) -> WinAttrs {
    let Some(e) = v.doc.get_node(el).and_then(|n| n.element_data()) else { return WinAttrs::default() };
    let num = |name: &str| e.attrs().iter().find(|a| &*a.name.local == name).and_then(|a| a.value.trim().parse::<f64>().ok());
    let get = |name: &str| e.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.clone());
    let pair = |a: &str, b: &str| match (num(a), num(b)) {
        (Some(x), Some(y)) => Some((x, y)),
        _ => None,
    };
    WinAttrs {
        title: get("title"),
        size: pair("width", "height").or_else(|| parse_pair(get("size").as_deref())),
        min: pair("min-width", "min-height"),
        max: pair("max-width", "max-height"),
        pos: pair("x", "y"),
        resizable: get("resizable").is_none_or(|v| v != "false"),
    }
}

/// The siblings from `first` to `last`, in order.
fn range(doc: &BaseDocument, first: NodeId, last: NodeId) -> Vec<NodeId> {
    let Some(p) = doc.get_node(first).unwrap().parent else { return vec![first] };
    let kids = &doc.get_node(p).unwrap().children;
    let a = kids.iter().position(|&c| c == first).unwrap_or_else(|| crate::roc::fatal("blitz applier: a range start is not under its parent"));
    let b = kids.iter().position(|&c| c == last).unwrap_or_else(|| crate::roc::fatal("blitz applier: a range ends under another parent"));
    kids[a..=b].to_vec()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn view() -> Blitz {
        Blitz::new(400, 300, 1.0, Fonts::Bundled)
    }

    /// The generated text a file input shows, as laid out: its button and what is after it.
    fn shown(b: &mut Blitz, h: u32) -> (String, String) {
        let (_, n) = b.node_of(h).unwrap();
        let v = b.main();
        v.resolve();
        let text = |p: Option<NodeId>| p.map_or(String::new(), |p| v.text_content(p));
        let node = v.get(n);
        (text(node.before()), text(node.after()))
    }

    fn line(name: &str) -> String {
        format!("1\t5\ttext/plain\t{name}")
    }

    /// `<input type=file>` with handle 0, with `attrs`.
    fn file_view(attrs: &str) -> Blitz {
        let mut b = view();
        b.apply_all(&[Op::Template { id: 0, html: format!("<input type=\"file\" {attrs}>"), refs: vec![vec![0]] }, Op::Clone { tmpl: 0, base: 0, before: NONE }]);
        b
    }

    /// DF7: a file input shows "Choose file" and its files, through writes of its `style`.
    #[test]
    fn a_file_input_shows_its_files() {
        let mut b = file_view("style=\"color: red\"");
        let (_, n) = b.node_of(0).unwrap();
        let show = |b: &mut Blitz, lines: &[String]| b.main().set_files(n, lines);
        let button = |t: &str| ("Choose file".to_string(), t.to_string());
        let (canon, _) = (b.canon(), shown(&mut b, 0));
        assert_eq!(shown(&mut b, 0), button("No file chosen"));
        assert_eq!(b.canon(), canon, "no node and no attribute is added");
        show(&mut b, &[line("hello.txt")]);
        assert_eq!(shown(&mut b, 0), button("hello.txt"));
        assert_eq!(b.canon(), canon, "no node and no attribute is added");
        // A name that ends a CSS string or a declaration is text.
        for name in ["a\"; color: blue; b", "a\\", "a'b\n0", "x\u{1}} input { width: 1px }"] {
            show(&mut b, &[line(name)]);
            assert_eq!(shown(&mut b, 0).1, name);
        }
        show(&mut b, &[line("a"), line("b")]);
        assert_eq!(shown(&mut b, 0), button("2 files"));
        b.apply_all(&[Op::Attr { h: 0, name: "style".into(), value: "color: blue".into() }]);
        assert_eq!(shown(&mut b, 0), button("2 files"), "the style attribute was written");
        b.apply_all(&[Op::Bool { h: 0, name: "style".into(), on: false }]);
        assert_eq!(shown(&mut b, 0), button("2 files"), "the style attribute went");
        show(&mut b, &[]);
        assert_eq!(shown(&mut b, 0), button("No file chosen"));
        show(&mut b, &[line("hello.txt")]);
        b.apply_all(&[Op::Prop { h: 0, name: "value".into(), value: "C:\\fakepath\\hello.txt".into() }]);
        assert_eq!((shown(&mut b, 0), b.main().file_value(n)), (button("hello.txt"), "C:\\fakepath\\hello.txt".into()), "a value that is not empty keeps the files");
        b.apply_all(&[Op::Prop { h: 0, name: "value".into(), value: String::new() }]);
        assert_eq!((shown(&mut b, 0), b.main().file_value(n)), (button("No file chosen"), String::new()), "value=\"\" empties the files");
        show(&mut b, &[line("hello.txt")]);
        b.apply_all(&[Op::Remove { first: 0, last: 0 }]);
        assert!(b.main().files.is_empty(), "a removed input is forgotten");
    }

    /// DF10: a name wider than the input ends in an ellipsis and fits the input, as laid out (the
    /// view is 400px wide, and the input has `max-width: 100%`);
    /// the accessibility tree and the value keep the whole name, and a wider input shows it.
    #[test]
    fn a_long_file_name_is_elided() {
        let name = "a long name of a file.txt";
        let mut b = file_view("style=\"width: 200px\"");
        let (_, n) = b.node_of(0).unwrap();
        b.main().set_files(n, &[line(name)]);
        let drawn = shown(&mut b, 0).1;
        assert!(drawn.ends_with('\u{2026}') && name.starts_with(drawn.trim_end_matches('\u{2026}')), "{drawn:?}");
        let v = b.main();
        let node = v.get(n);
        let line = node.element_data().unwrap().inline_layout_data.as_ref().unwrap().layout.lines().next().unwrap();
        let l = node.final_layout();
        let content = l.size.width - l.padding.left - l.padding.right - l.border.left - l.border.right;
        assert!(line.metrics().advance <= content, "the text fits: {} > {content}", line.metrics().advance);
        assert_eq!((v.files_text(n), v.file_value(n)), (name, format!("C:\\fakepath\\{name}")));
        b.apply_all(&[Op::Attr { h: 0, name: "style".into(), value: "width: 380px".into() }]);
        assert_eq!(shown(&mut b, 0).1, name, "a wide input shows the whole name");
    }

    /// DF7: the parts are the input's: a pointer on the button or the text hits the input, and
    /// an app's reset leaves the button its box.
    #[test]
    fn a_file_inputs_parts_hit_the_input() {
        let mut b = file_view("");
        let button = |b: &mut Blitz| {
            let (_, n) = b.node_of(0).unwrap();
            let v = b.main();
            v.resolve();
            let r = v.doc.get_client_bounding_rect(v.get(n).before().unwrap()).unwrap();
            (r.width, r.height)
        };
        let size = button(&mut b);
        b.apply_all(&[
            Op::Template { id: 1, html: "<style>*, *::before, *::after { margin: 0; padding: 0; border: 0 solid; content: none }</style>".into(), refs: vec![vec![0]] },
            Op::Clone { tmpl: 1, base: 1, before: NONE },
        ]);
        assert_eq!(shown(&mut b, 0), ("Choose file".into(), "No file chosen".into()));
        assert_eq!(button(&mut b), size, "the button keeps its box");
        let (_, n) = b.node_of(0).unwrap();
        let v = b.main();
        let r = v.doc.get_client_bounding_rect(n).unwrap();
        let before = v.doc.get_client_bounding_rect(v.get(n).before().unwrap()).unwrap();
        assert!(r.height >= before.height && r.width == 320.0, "the input holds it ({} x {})", r.width, r.height);
        for (x, y) in [(before.x + 5.0, before.y + 5.0), (before.x + before.width + 20.0, r.y + r.height / 2.0), (r.x + r.width - 2.0, r.y + r.height / 2.0)] {
            let hit = v.doc.hit(x as f32, y as f32).map(|h| h.node_id);
            assert_eq!(hit, Some(n), "a pointer at {x}, {y}");
        }
    }

    /// DF7: a disabled file input takes no drop, its own `disabled` or a fieldset's.
    #[test]
    fn a_disabled_file_input_takes_no_drop() {
        let mut b = file_view("");
        let target = |b: &mut Blitz, h: u32| {
            let (_, n) = b.node_of(h).unwrap();
            crate::fileinput::drop_target(&b.main().doc, n) == Some(n)
        };
        assert!(target(&mut b, 0));
        b.apply_all(&[Op::Bool { h: 0, name: "disabled".into(), on: true }]);
        assert!(!target(&mut b, 0), "disabled");
        b.apply_all(&[Op::Bool { h: 0, name: "disabled".into(), on: false }]);
        assert!(target(&mut b, 0), "enabled again");
        b.apply_all(&[Op::Template { id: 1, html: "<fieldset disabled><input type=\"file\"></fieldset><p>x</p>".into(), refs: vec![vec![0, 0], vec![1]] }, Op::Clone { tmpl: 1, base: 1, before: NONE }]);
        assert!(!target(&mut b, 1), "in a disabled fieldset");
        assert!(!target(&mut b, 2), "not a file input");
    }

    /// DF2: a textarea's `value` written before its first layout is its editor's text, and
    /// stays it through the layouts after.
    #[test]
    fn a_textareas_value_is_its_editors_text() {
        let text = |b: &mut Blitz| {
            let (_, n) = b.node_of(0).unwrap();
            let v = b.main();
            v.resolve();
            let input = v.get(n).element_data().unwrap().text_input_data().expect("an editor");
            (input.editor.text().to_string(), input.is_multiline)
        };
        let set = |v: &str| Op::Prop { h: 0, name: "value".into(), value: v.into() };
        let mount = |html: &str| {
            let mut b = view();
            b.apply_all(&[Op::Template { id: 0, html: html.into(), refs: vec![vec![0]] }, Op::Clone { tmpl: 0, base: 0, before: NONE }]);
            b
        };
        let mut b = mount("<textarea></textarea>");
        b.apply_all(&[set("hello\nworld")]);
        assert_eq!(text(&mut b), ("hello\nworld".into(), true));
        b.apply_all(&[set("reset")]);
        assert_eq!(text(&mut b), ("reset".into(), true));
        // Two writes before the first layout, and an empty one.
        let mut b = mount("<textarea></textarea>");
        b.apply_all(&[set("one"), set("two")]);
        assert_eq!(text(&mut b), ("two".into(), true));
        let mut b = mount("<textarea></textarea>");
        b.apply_all(&[set("one"), set("")]);
        assert_eq!(text(&mut b), (String::new(), true));
        // A static text is still the text of a textarea with no `value` write.
        let mut b = mount("<textarea>static</textarea>");
        assert_eq!(text(&mut b), ("static".into(), true));
        // A single-line field keeps its own way.
        let mut b = mount("<input>");
        b.apply_all(&[set("one")]);
        assert_eq!(text(&mut b), ("one".into(), false));
    }

    use crate::fragment::testing::{self, Gen, Lcg, View};

    /// A Blitz node as the reader's test dump sees it.
    fn bview(doc: &BaseDocument) -> impl Fn(NodeId) -> View<NodeId> + '_ {
        |n| {
            let node = doc.get_node(n).unwrap();
            match &node.data {
                NodeData::Element(el) => View::Element {
                    ns: ns_of(&el.name),
                    name: el.name.local.to_string(),
                    attrs: el.attrs().iter().map(|a| (format!("{}{}", if a.name.ns == ns!(xlink) { "xlink:" } else { "" }, a.name.local), a.value.clone())).collect(),
                    kids: node.children.to_vec(),
                },
                NodeData::Text(t) => View::Text(t.content.clone()),
                NodeData::Comment { contents } => View::Comment(contents.clone()),
                _ => View::Comment("not an element, text or comment".into()),
            }
        }
    }

    /// `html` built by the reader into a Blitz document (in `ns`), dumped; the built nodes are
    /// dropped after.
    fn blitz_dump(v: &mut Blitz, html: &str, ns: Ns) -> String {
        let doc = &mut v.main().doc;
        let tops = {
            let mut m = doc.mutate();
            fragment::build(&mut BlitzSink { m: &mut m }, html, ns)
        };
        let out = testing::dump(&tops, &bview(doc));
        let mut m = doc.mutate();
        for t in tops {
            m.remove_and_drop_node_with(t, &mut |_| {});
        }
        out
    }

    /// XS1d: the Blitz sink builds the printed cases as the reader's own tests have them (the
    /// html5ever parse of these moved or dropped nodes: foster parenting, implied end tags,
    /// the adoption agency, RCDATA, `<template>` contents, the leading newline of `pre`), and
    /// the XS1 (d) vectors and XS1 (f) payloads.
    #[test]
    fn printed_cases_on_blitz() {
        let mut v = view();
        for c in testing::CASES {
            let doc = &mut v.main().doc;
            let tops = fragment::build(&mut BlitzSink { m: &mut doc.mutate() }, c.html, c.ns);
            assert_eq!(testing::dump(&tops, &bview(doc)), c.tree, "case {}", c.name);
            for (path, want) in c.refs {
                let n = fragment::resolve(&tops, path, |n| doc.get_node(n).map(|x| &x.children[..])).unwrap_or_else(|| panic!("case {}: ref {path:?}", c.name));
                assert_eq!(testing::named(&bview(doc), n), *want, "case {}: ref {path:?}", c.name);
            }
        }
        for (ns, html, want) in testing::XS1D_VECTORS {
            assert_eq!(blitz_dump(&mut v, html, *ns), *want, "{html:?}");
        }
        for (html, want) in testing::PAYLOADS {
            assert_eq!(blitz_dump(&mut v, html, Ns::Html), *want, "{html:?}");
        }
    }

    /// The XS1 (f) probe's 18,720 inputs and the totality search, on the Blitz sink: every
    /// build returns.
    #[test]
    fn total_on_blitz() {
        let mut v = view();
        let mut n = 0;
        // The 10,000-deep nesting is the reader's own test (no recursion in `build`); Blitz's
        // node drop recurses.
        let inputs: Vec<String> = testing::totality_inputs(200_000).into_iter().filter(|h| h.len() < 1_000).collect();
        for html in testing::names_search().iter().chain(inputs.iter()) {
            // Dropped after the build's mutator is flushed: a flush processes the `<style>`
            // elements it saw get children (detached ones too).
            let doc = &mut v.main().doc;
            let tops = fragment::build(&mut BlitzSink { m: &mut doc.mutate() }, html, Ns::Html);
            let mut m = doc.mutate();
            for t in tops {
                m.remove_and_drop_node_with(t, &mut |_| {});
            }
            n += 1;
        }
        assert_eq!(n, 18_720 + 200_000 + 17);
    }

    /// Markup a parser moves, through the applier: every ref of each case names its node in
    /// the clone, and the Blitz DOM equals opdom's static-render canon (the render law).
    #[test]
    fn misplaced_markup_keeps_the_views_nesting() {
        for c in testing::CASES.iter().filter(|c| c.ns == Ns::Html) {
            let mut v = view();
            let refs: Vec<Vec<u32>> = c.refs.iter().map(|(p, _)| p.to_vec()).collect();
            v.apply_all(&[Op::Template { id: 0, html: c.html.into(), refs }, Op::Clone { tmpl: 0, base: 0, before: NONE }]);
            for (k, (path, want)) in c.refs.iter().enumerate() {
                let (_, n) = v.node_of(k as u32).unwrap();
                assert_eq!(testing::named(&bview(&v.main().doc), n), *want, "case {}: ref {path:?}", c.name);
            }
            let mut d = crate::opdom::Dom::new();
            assert_eq!(v.canon(), d.canon_html(c.html), "case {}", c.name);
        }
    }

    /// ATTR names follow the element's namespace, as on the web: `xlink:href` in the xlink
    /// namespace, SVG names as written, HTML names folded to lowercase.
    #[test]
    fn op_attribute_names() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<svg><use></use></svg><DIV></DIV>".into(), refs: vec![vec![0, 0], vec![1]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Attr { h: 0, name: "xlink:href".into(), value: "#a".into() },
            Op::Attr { h: 0, name: "viewBox".into(), value: "0 0 1 1".into() },
            Op::Attr { h: 1, name: "tabIndex".into(), value: "1".into() },
            Op::Attr { h: 1, name: "TABINDEX".into(), value: "2".into() },
        ]);
        assert_eq!(v.canon(), "<svg><use viewBox=\"0 0 1 1\" xlink:href=\"#a\"></use></svg><div tabindex=\"2\"></div>");
        let (_, u) = v.node_of(0).unwrap();
        let el = v.main().get(u).element_data().unwrap();
        assert!(el.attrs().iter().any(|a| a.name.ns == ns!(xlink) && &*a.name.local == "href"), "xlink:href in the xlink namespace");
        let mut d = crate::opdom::Dom::new();
        assert_eq!(v.canon(), d.canon_html("<svg><use viewBox=\"0 0 1 1\" xlink:href=\"#a\"></use></svg><DIV tabIndex=\"2\"></DIV>"));
    }

    /// What html5ever's parse did and the builder's path still does (design 2.3): the
    /// element set-up of `ElementData::new` (`checked` on a checkbox) and of the insertion into
    /// the document (a `<style>` styles it).
    #[test]
    fn clone_sets_up_elements() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<style>#p{color:rgb(1, 2, 3)}</style><p id=\"p\">x</p><input type=\"checkbox\" checked=\"\">".into(), refs: vec![vec![1], vec![2]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
        ]);
        let (_, c) = v.node_of(1).unwrap();
        assert_eq!(v.main().get(c).element_data().unwrap().checkbox_input_checked(), Some(true));
        let (_, p) = v.node_of(0).unwrap();
        v.main().resolve();
        assert_eq!(v.main().doc.resolved_style_value(p, "color"), "rgb(1, 2, 3)");
    }

    /// A well-formed view tree: content an HTML parser leaves as it is (no table, no `p` with a
    /// block in it, no `a` in `a`, no RCDATA or raw text, SVG holding only SVG elements, no CR).
    fn well_formed(r: &mut Lcg, depth: usize, ctx: &str, in_a: bool) -> Gen {
        let text = |r: &mut Lcg| {
            let parts = ["a", "b", " ", "&", "<", ">", "\"", "é", "x;"];
            (0..1 + r.below(4)).map(|_| parts[r.below(parts.len())]).collect::<String>()
        };
        let pick = r.below(if depth == 0 { 2 } else { 5 });
        if pick == 0 {
            return Gen::Text(text(r));
        }
        if pick == 1 {
            return Gen::Hole;
        }
        let tags: &[&str] = match ctx {
            "svg" | "g" => &["g", "circle", "use"],
            "ul" => &["li"],
            "p" | "span" | "b" | "i" | "a" => if in_a { &["span", "b", "i"] } else { &["span", "b", "i", "a"] },
            _ => if in_a { &["div", "ul", "p", "span", "svg"] } else { &["div", "ul", "p", "span", "a", "svg"] },
        };
        let tag = tags[r.below(tags.len())];
        let mut attrs = Vec::new();
        if r.below(2) == 0 {
            attrs.push(("id".to_string(), text(r)));
        }
        match tag {
            "svg" => attrs.push(("viewBox".to_string(), "0 0 1 1".to_string())),
            "use" => attrs.push(("xlink:href".to_string(), "#a".to_string())),
            "circle" | "g" => {}
            _ if r.below(2) == 0 => attrs.push(("data-x".to_string(), text(r))),
            _ => {}
        }
        let svg = matches!(ctx, "svg" | "g") || tag == "svg";
        let kids = (0..r.below(4))
            .map(|_| if svg && tag != "svg" && tag != "g" { Gen::Hole } else { well_formed(r, depth - 1, tag, in_a || tag == "a") })
            .collect();
        Gen::El(tag.to_string(), attrs, kids)
    }

    /// The builder is the browser's tree for well-formed views: on 2,000 random well-formed
    /// trees, html5ever's fragment parse (in a `div`) and the builder make the same Blitz nodes.
    #[test]
    fn builder_agrees_with_html5ever_on_well_formed_views() {
        let mut v = view();
        let mut r = Lcg(11);
        for k in 0..2_000 {
            let g: Vec<Gen> = (0..1 + r.below(3)).map(|_| well_formed(&mut r, 4, "div", false)).collect();
            let mut html = String::new();
            testing::print(&g, Ns::Html, false, &mut html);
            let built = blitz_dump(&mut v, &html, Ns::Html);
            let doc = &mut v.main().doc;
            let parsed = {
                let mut m = doc.mutate();
                let ctx = m.create_element(QualName::new(None, ns!(html), local_name!("div")), Vec::new());
                blitz_html::DocumentHtmlParser::parse_inner_html_into_mutator(&mut m, ctx, &html);
                let ids = m.child_ids(ctx);
                let out = testing::dump(&ids, &bview(&*m.doc));
                m.remove_and_drop_node_with(ctx, &mut |_| {});
                out
            };
            assert_eq!(built, parsed, "tree {k}: {html:?}");
        }
    }

    #[test]
    fn clone_text_attr_remove() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<p class=\"a\"><!----></p><ul><li>x</li></ul>".into(), refs: vec![vec![0], vec![0, 0], vec![1]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Text { h: 1, value: "5 < 6".into() },
            Op::Attr { h: 0, name: "id".into(), value: "p".into() },
        ]);
        assert_eq!(v.canon(), "<p class=\"a\" id=\"p\">5 &lt; 6</p><ul><li>x</li></ul>");
        v.apply_all(&[Op::Remove { first: 0, last: 0 }]);
        assert_eq!(v.canon(), "<ul><li>x</li></ul>");
    }

    #[test]
    fn table_rows_and_style_text() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<tr><td>a</td></tr>".into(), refs: vec![vec![0]] },
            Op::Template { id: 1, html: "<style>a>b{color:red}</style><table><tbody><!----></tbody></table>".into(), refs: vec![vec![1, 0, 0]] },
            Op::Clone { tmpl: 1, base: 0, before: NONE },
            Op::Clone { tmpl: 0, base: 1, before: 0 },
        ]);
        assert_eq!(v.canon(), "<style>a&gt;b{color:red}</style><table><tbody><tr><td>a</td></tr></tbody></table>");
        let s = v.main().query_all("style").unwrap()[0];
        assert_eq!(v.main().text_content(s), "a>b{color:red}");
    }

    /// Kinds mixed on one element (8.5.5): a frames outro that takes over from a `css`
    /// intro removes the four phase attributes and sets the inline animation; a `css`
    /// intro that takes over from the frames play (a REVIVE) removes the inline animation.
    #[test]
    fn builtin_takes_over_from_css_and_back() {
        let mut v = view();
        let html = "<div><p id=\"p\" data-boink-in=\"css\" data-boink-out=\"keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}\"></p></div>";
        v.apply_all(&[Op::Template { id: 0, html: html.into(), refs: vec![vec![0], vec![0, 0]] }, Op::Clone { tmpl: 0, base: 0, before: NONE }, Op::Intro { first: 0, last: 0, base: 0 }]);
        let p = v.main().query_all("#p").unwrap()[0];
        assert_eq!(v.main().attr(p, "data-enter").as_deref(), Some(""), "the css intro");
        v.apply_all(&[Op::Leave { block: 0, first: 0, last: 0, base: 0 }]);
        for a in PHASE {
            assert_eq!(v.main().attr(p, a), None, "{a} after the built-in outro");
        }
        v.main().resolve();
        assert_eq!(v.main().doc.resolved_style_value(p, "animation-name"), "boink-k0-out");
        v.apply_all(&[Op::Revive { first: 0, last: 0, base: 0 }]);
        assert_eq!(v.main().attr(p, "data-enter").as_deref(), Some(""), "the css intro again");
        v.main().resolve();
        assert_eq!(v.main().doc.resolved_style_value(p, "animation-name"), "none");
    }

    /// FLIP (docs/ANIMATION_DESIGN.md 8.6): the first places come from a layout made before
    /// the batch, also when the batch before had no style pass after it (two batches in one
    /// turn): the item moved up starts 20 px lower, the other one 20 px higher.
    #[test]
    fn flip_reads_places_after_the_batch_before() {
        let mut v = view();
        let item = "<p class=\"it\" data-boink-animate=\"keyframes duration=1000000 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))}\"></p>";
        v.apply_all(&[
            Op::Template { id: 0, html: "<style>.it{display:block;height:20px;margin:0}</style><div><!----></div>".into(), refs: vec![vec![1, 0]] },
            Op::Template { id: 1, html: item.into(), refs: vec![vec![0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 1, before: 0 },
            Op::Clone { tmpl: 1, base: 2, before: 0 },
        ]);
        v.apply_all(&[Op::Flip { anchor: 0 }, Op::Move { first: 2, last: 2, before: 1 }]);
        assert_eq!(v.anim.flips.len(), 2, "both items moved");
        let ty = |v: &mut Blitz, h: u32| -> f64 {
            let (_, n) = v.node_of(h).unwrap();
            v.main().resolve();
            let t = v.main().doc.resolved_style_value(n, "transform");
            t.trim_end_matches(')').rsplit(", ").next().and_then(|x| x.parse().ok()).unwrap_or_else(|| panic!("transform {t:?}"))
        };
        assert!((ty(&mut v, 2) - 20.0).abs() < 0.1, "the moved item starts at its old place");
        assert!((ty(&mut v, 1) + 20.0).abs() < 0.1, "the other item starts at its old place");
    }

    /// A `keyframes` FLIP (docs/ANIMATION_ENGINES.md 12.3, E2): its intro rule plays with the
    /// delta bound (`--boink-dy`) and `animation-composition: add` on the element's own
    /// transform (`translateX(5px)`); an element that did not move but changed size plays
    /// with `--boink-sy` = old height / new height. The spec registers once, at TEMPLATE.
    #[test]
    fn keyframes_flip_adds_and_scales() {
        let mut v = view();
        let spec = "keyframes duration=1000000 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}";
        let item = format!("<p class=\"it\" data-boink-animate=\"{spec}\"></p>");
        // The unit tests run on the real clock: a few ms of the long play pass.
        let near = |t: String, want: [f64; 6]| {
            let got: Vec<f64> = t.trim_start_matches("matrix(").trim_end_matches(')').split(", ").filter_map(|x| x.parse().ok()).collect();
            assert!(got.len() == 6 && got.iter().zip(want).all(|(g, w)| (g - w).abs() < 0.01), "transform {t:?}, want {want:?}");
        };
        v.apply_all(&[
            Op::Template { id: 0, html: "<style>.it{display:block;height:20px;width:100px;margin:0;transform:translateX(5px)}.big{height:40px}</style><div><!----></div>".into(), refs: vec![vec![1, 0]] },
            Op::Template { id: 1, html: item, refs: vec![vec![0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 1, before: 0 },
            Op::Clone { tmpl: 1, base: 2, before: 0 },
        ]);
        assert_eq!(v.keyframes(), 1, "the FLIP spec, at TEMPLATE");
        v.apply_all(&[Op::Flip { anchor: 0 }, Op::Move { first: 2, last: 2, before: 1 }]);
        assert_eq!(v.anim.flips.len(), 2, "both items moved");
        let (_, moved) = v.node_of(2).unwrap();
        v.main().resolve();
        // translate(0, 20) added to its own translateX(5px).
        near(v.main().doc.resolved_style_value(moved, "transform"), [1.0, 0.0, 0.0, 1.0, 5.0, 20.0]);
        assert!(v.main().doc.resolved_style_value(moved, "animation-name").starts_with("boink-k0-in"));
        assert_eq!(v.keyframes(), 1);
        // One item that does not move but grows from 20 to 40 px high.
        let mut w = view();
        w.apply_all(&[
            Op::Template { id: 0, html: "<style>.it{display:block;height:20px;width:100px;margin:0;transform:translateX(5px)}.big{height:40px}</style><div><!----></div>".into(), refs: vec![vec![1, 0]] },
            Op::Template { id: 1, html: format!("<p class=\"it\" data-boink-animate=\"{spec}\"></p>"), refs: vec![vec![0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 1, before: 0 },
        ]);
        w.apply_all(&[Op::Flip { anchor: 0 }, Op::Attr { h: 1, name: "class".into(), value: "it big".into() }]);
        let (_, top) = w.node_of(1).unwrap();
        w.main().resolve();
        // scale(1, 0.5) from its old height, on its own translateX(5px).
        near(w.main().doc.resolved_style_value(top, "transform"), [1.0, 0.0, 0.0, 0.5, 5.0, 0.0]);
    }

    /// The frames specs (docs/ANIMATION_DESIGN.md 8.5) are registered when their template
    /// arrives, before any clone: one per spec text, a `css` spec none; their rules go into
    /// one host `<style>` in `<head>`, not into the view (the render law reads `<body>`).
    #[test]
    fn builtin_specs_register_at_template() {
        let mut v = view();
        let f = "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}";
        v.apply_all(&[
            Op::Template { id: 0, html: format!("<div data-boink-t=\"{f}\"></div><p data-boink-in=\"{f}\" data-boink-out=\"css\"></p>"), refs: vec![vec![0], vec![1]] },
            Op::Template { id: 1, html: format!("<i data-boink-out=\"{f} global\"></i>"), refs: vec![vec![0]] },
        ]);
        assert_eq!(v.keyframes(), 2, "two built-in spec texts");
        let styles = v.main().query_all("head style").unwrap();
        assert_eq!(styles.len(), 1);
        let css = v.main().text_content(styles[0]);
        assert!(css.contains("@keyframes boink-k0-in { 0% { opacity:0 } }"), "{css}");
        assert!(css.contains("@keyframes boink-k1-out { 100% { opacity:0 } }"), "{css}");
        assert_eq!(v.canon(), "");
    }

    /// Step E4: a spec with no frames that is not `css` (an old `fade` or `flip`) is not
    /// played or registered; one report line per spec text. A FLIP with such a spec does not
    /// move; an outro with one ends its leave at once.
    #[test]
    fn frameless_specs_are_reported_not_played() {
        let mut v = view();
        let html = "<style>.it{display:block;height:20px;margin:0}</style><div><!----></div>";
        let item = "<p class=\"it\" data-boink-animate=\"flip duration=200 delay=0 easing=linear\" data-boink-out=\"fade duration=200\"></p>";
        v.apply_all(&[
            Op::Template { id: 0, html: html.into(), refs: vec![vec![1, 0]] },
            Op::Template { id: 1, html: item.into(), refs: vec![vec![0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 1, before: 0 },
            Op::Clone { tmpl: 1, base: 2, before: 0 },
        ]);
        assert_eq!(v.keyframes(), 0);
        let r = v.take_reports();
        assert_eq!(r.len(), 2, "{r:?}");
        assert!(r[0].contains("of kind `flip` has no frames=") && r[1].contains("of kind `fade` has no frames="), "{r:?}");
        v.apply_all(&[Op::Flip { anchor: 0 }, Op::Move { first: 2, last: 2, before: 1 }]);
        assert!(v.anim.flips.is_empty(), "no FLIP plays");
        assert!(v.take_reports().is_empty(), "once per spec text");
        v.apply_all(&[Op::Leave { block: 7, first: 1, last: 1, base: 1 }]);
        let (_, p) = v.node_of(1).unwrap();
        v.main().resolve();
        assert_eq!(v.main().doc.resolved_style_value(p, "animation-name"), "none");
        assert_eq!(v.finished_leaves(), vec![7]);
    }

    /// The engine frees an unused switch branch's template and compiles another into its id
    /// (E8): the id is sent again, and the next clone makes the new HTML, not the old
    /// prototype; the old prototype's nodes are dropped.
    #[test]
    fn template_id_sent_again() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<b>old</b>".into(), refs: vec![vec![0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Remove { first: 0, last: 0 },
        ]);
        let nodes = v.main().doc.tree().len();
        v.apply_all(&[
            Op::Template { id: 0, html: "<i>new</i><u><!----></u>".into(), refs: vec![vec![0], vec![1], vec![1, 0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Text { h: 2, value: "x".into() },
        ]);
        assert_eq!(v.canon(), "<i>new</i><u>x</u>");
        v.apply_all(&[Op::Remove { first: 0, last: 1 }]);
        // The old prototype (<b>, its text, the holder) went; the new one stays.
        assert!(v.main().doc.tree().len() <= nodes + 2, "{} nodes, {nodes} before", v.main().doc.tree().len());
    }

    /// Desktop work queue Q0: a part is parsed in the namespace of its insertion parent's
    /// children, once per (template, namespace): the same template is SVG in an `svg` and
    /// HTML in a `div`; a `foreignObject` part is SVG, and a part in it HTML again; MathML
    /// likewise. The canon (the render law) keeps SVG's camel case (`foreignObject`).
    #[test]
    fn parts_take_the_parents_namespace() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<svg><!----></svg><div><!----></div><math><!----></math>".into(), refs: vec![vec![0, 0], vec![1, 0], vec![2, 0]] },
            Op::Template { id: 1, html: "<path d=\"M0 0h1v1Z\"></path>".into(), refs: vec![vec![0]] },
            Op::Template { id: 2, html: "<foreignObject><!----></foreignObject>".into(), refs: vec![vec![0], vec![0, 0]] },
            Op::Template { id: 3, html: "<p>x</p>".into(), refs: vec![vec![0]] },
            Op::Template { id: 4, html: "<mi><!----></mi>".into(), refs: vec![vec![0], vec![0, 0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 3, before: 0 },
            Op::Clone { tmpl: 1, base: 4, before: 0 },
            Op::Clone { tmpl: 1, base: 5, before: 1 },
            Op::Clone { tmpl: 2, base: 6, before: 0 },
            Op::Clone { tmpl: 3, base: 8, before: 7 },
            Op::Clone { tmpl: 4, base: 9, before: 2 },
            Op::Clone { tmpl: 3, base: 11, before: 10 },
        ]);
        let ns_of = |v: &mut Blitz, h: u32| {
            let (_, n) = v.node_of(h).unwrap();
            v.main().get(n).element_data().unwrap().name.ns.to_string()
        };
        let (svg, html, math) = ("http://www.w3.org/2000/svg", "http://www.w3.org/1999/xhtml", "http://www.w3.org/1998/Math/MathML");
        assert_eq!(ns_of(&mut v, 3), svg);
        assert_eq!(ns_of(&mut v, 4), svg);
        assert_eq!(ns_of(&mut v, 5), html);
        assert_eq!(ns_of(&mut v, 6), svg);
        assert_eq!(ns_of(&mut v, 8), html);
        assert_eq!(ns_of(&mut v, 9), math);
        assert_eq!(ns_of(&mut v, 11), html);
        assert_eq!(v.main().protos.len(), 6, "one prototype per (template, namespace)");
        assert_eq!(
            v.canon(),
            "<svg><path d=\"M0 0h1v1Z\"></path><path d=\"M0 0h1v1Z\"></path><foreignObject><p>x</p></foreignObject></svg><div><path d=\"M0 0h1v1Z\"></path></div><math><mi><p>x</p></mi></math>"
        );
        // The id sent again drops the prototypes of every namespace.
        v.apply_all(&[Op::Template { id: 1, html: "<circle r=\"1\"></circle>".into(), refs: vec![vec![0]] }]);
        assert_eq!(v.main().protos.len(), 4);
        v.apply_all(&[Op::Clone { tmpl: 1, base: 13, before: 0 }]);
        assert_eq!(ns_of(&mut v, 13), svg);
    }

    #[test]
    fn move_and_bool_checked() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<input type=\"checkbox\"><b>1</b><i>2</i>".into(), refs: vec![vec![0], vec![1], vec![2]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Bool { h: 0, name: "checked".into(), on: true },
            Op::Move { first: 2, last: 2, before: 1 },
        ]);
        assert_eq!(v.canon(), "<input checked=\"\" type=\"checkbox\"></input><i>2</i><b>1</b>");
        let (_, n) = v.node_of(0).unwrap();
        assert_eq!(v.main().get(n).element_data().unwrap().checkbox_input_checked(), Some(true));
        v.apply_all(&[Op::Bool { h: 0, name: "checked".into(), on: false }]);
        assert_eq!(v.main().get(n).element_data().unwrap().checkbox_input_checked(), Some(false));
    }

    /// Two windows: the first `boink-window` is the main one (content in place); the second
    /// gets a document of its own, and the content cloned before its anchor lands there.
    /// Removing its element closes it; the law's canon puts its body back in place.
    #[test]
    fn secondary_window() {
        let mut v = view();
        v.apply_all(&[
            Op::Template {
                id: 0,
                html: "<boink-window title=\"Main\"><p>m</p></boink-window><boink-window title=\"Two\" width=\"300\" height=\"200\"><!----></boink-window>".into(),
                refs: vec![vec![0], vec![1], vec![1, 0]],
            },
            Op::Template { id: 1, html: "<b id=\"x\"><!----></b>".into(), refs: vec![vec![0], vec![0, 0]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Clone { tmpl: 1, base: 3, before: 2 },
            Op::Text { h: 4, value: "hi".into() },
        ]);
        assert_eq!(v.open(), vec![0, 1]);
        assert_eq!(v.take_opened(), vec![1]);
        assert_eq!(v.main().attrs.title.as_deref(), Some("Main"));
        let two = v.win(1).unwrap();
        assert_eq!(two.attrs.size, Some((300.0, 200.0)));
        assert_eq!(two.logical_size(), (300.0, 200.0));
        assert_eq!(two.query_all("#x").unwrap().len(), 1);
        assert_eq!(v.main().query_all("#x").unwrap().len(), 0);
        assert_eq!(
            v.canon(),
            "<boink-window title=\"Main\"><p>m</p></boink-window><boink-window height=\"200\" title=\"Two\" width=\"300\"><b id=\"x\">hi</b></boink-window>"
        );
        let _ = v.take_changed();
        v.apply_all(&[Op::Attr { h: 1, name: "title".into(), value: "Deux".into() }]);
        assert_eq!(v.take_changed(), vec![1]);
        assert_eq!(v.win(1).unwrap().shell.state().title.as_deref(), Some("Deux"));
        v.apply_all(&[Op::Remove { first: 1, last: 1 }]);
        assert_eq!(v.take_closed(), vec![1]);
        assert_eq!(v.open(), vec![0]);
        assert!(!v.main_gone);
        v.apply_all(&[Op::Remove { first: 0, last: 0 }]);
        assert!(v.main_gone);
    }

    /// Dev mode's error overlay (dev.rs): in every window, also one opened while it shows;
    /// outside `<body>`, so the canon (the render law) and the app's ops do not see it;
    /// gone again with None.
    #[test]
    fn dev_overlay() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<boink-window title=\"Main\"><p>m</p></boink-window><!---->".into(), refs: vec![vec![0], vec![1]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
        ]);
        let canon = v.canon();
        v.set_overlay(Some("App.roc:3:1: type mismatch"));
        assert_eq!(v.canon(), canon);
        assert_eq!(v.main().query_all("#boink-dev-error").unwrap().len(), 1);
        assert!(v.main().overlay_text().unwrap().ends_with("App.roc:3:1: type mismatch"));
        // A window opened while the error shows gets it too; ops still land in <body>.
        v.apply_all(&[
            Op::Template { id: 1, html: "<boink-window title=\"Two\"><!----></boink-window>".into(), refs: vec![vec![0], vec![0, 0]] },
            Op::Clone { tmpl: 1, base: 2, before: 1 },
            Op::Text { h: 1, value: "x".into() },
        ]);
        assert_eq!(v.open(), vec![0, 1]);
        assert_eq!(v.win(1).unwrap().query_all("#boink-dev-error").unwrap().len(), 1);
        v.set_overlay(Some("second"));
        assert_eq!(v.main().query_all("#boink-dev-error").unwrap().len(), 1);
        assert!(v.win(1).unwrap().overlay_text().unwrap().ends_with("second"));
        v.set_overlay(None);
        assert_eq!(v.main().query_all("#boink-dev-error").unwrap().len(), 0);
        assert_eq!(v.win(1).unwrap().query_all("#boink-dev-error").unwrap().len(), 0);
        assert!(v.canon().starts_with("<boink-window title=\"Main\">"));
    }

    /// Dev mode's notice (dev.rs: the model was not kept): in every window, also one
    /// opened while it shows; outside `<body>`; next to the overlay; gone with None.
    #[test]
    fn dev_notice() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<boink-window title=\"Main\"><p>m</p></boink-window><!---->".into(), refs: vec![vec![0], vec![1]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
        ]);
        let canon = v.canon();
        v.set_notice(Some("Model not kept: Missing field: text. The app started fresh."));
        v.set_overlay(Some("App.roc:3:1: type mismatch"));
        assert_eq!(v.canon(), canon);
        assert_eq!(v.main().query_all("#boink-dev-notice[role=status]").unwrap().len(), 1);
        assert_eq!(v.main().notice_text().as_deref(), Some("Model not kept: Missing field: text. The app started fresh."));
        v.apply_all(&[
            Op::Template { id: 1, html: "<boink-window title=\"Two\"><!----></boink-window>".into(), refs: vec![vec![0], vec![0, 0]] },
            Op::Clone { tmpl: 1, base: 2, before: 1 },
        ]);
        assert_eq!(v.win(1).unwrap().query_all("#boink-dev-notice").unwrap().len(), 1);
        v.set_notice(None);
        assert_eq!(v.main().query_all("#boink-dev-notice").unwrap().len(), 0);
        assert_eq!(v.win(1).unwrap().query_all("#boink-dev-notice").unwrap().len(), 0);
        assert_eq!(v.main().query_all("#boink-dev-error").unwrap().len(), 1);
        v.set_overlay(None);
    }
}
