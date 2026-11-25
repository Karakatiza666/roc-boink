//! The resolve benchmark and its regression tests (performance pass D1 and D2:
//! `docs/gpu/PERF-PASS.md`, `docs/BOINK_SIGNALS.md` 8.1). Documents are
//! built with the op applier (`blitzview`) from the ops the engine emits, so a case is
//! exactly what an app's update hands Blitz: no Roc, no window, the bundled font.
//!
//! - `resolve_bench` (ignored; `tests/desktop/perf/run.sh` runs it): the median resolve
//!   time per update for a list of rows, a long document and a table, for no change, one
//!   text change, one class change, one `style` attribute change and one row inserted.
//! - `resolve_visits_follow_the_change`: a resolve after a change of one row visits a few
//!   hundred nodes of a 50,000-node document (Blitz's counters, patch 0015).
//! - `incremental_matches_fresh`: after random updates, every element's box and the
//!   painted pixels equal those of a document built from scratch with the same ops.

use crate::blitzview::Blitz;
use crate::engine::{NONE, Op};
use crate::fonts::Fonts;
use std::time::Instant;

/// The viewport of every case (logical px, scale 1), as the M5 numbers (`bench wheel`).
pub const W: u32 = 640;
pub const H: u32 = 720;

/// A document shape.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Shape {
    /// Rows of `<div class=row><span class=id>N</span><span class=label>...</span></div>`
    /// (flex) in a scrolling list: 5 nodes each.
    List,
    /// A long document: `<p>` paragraphs of wrapping text with an inline `<b>`: 5 nodes each.
    Doc,
    /// A table: `<tr>` rows of 3 `<td>` cells with text: 7 nodes each.
    Table,
    /// An ordered list: `<li>` items with a number marker, text and a `<span>` (Q5).
    Items,
}

pub const CSS: &str = "body{margin:0;font:14px sans-serif}\
.list{height:600px;overflow-y:auto}\
.row{display:flex;gap:8px;min-height:20px}.row.sel{background:#ddf;padding-left:3px}\
.id{width:60px}.label{flex:none}.row.sel .label{font-weight:bold}\
.hide{display:none}\
p.sel{color:red;font-weight:bold}\
td{padding:2px 4px}tr.sel{background:#ddf}tr.sel td{padding-left:9px}\
li.sel{color:red;font-weight:bold}";

fn row_template(shape: Shape) -> &'static str {
    match shape {
        Shape::List => "<div class=\"row\"><span class=\"id\"><!----></span><span class=\"label\"><!----></span></div>",
        Shape::Doc => "<p><!----> some words of a paragraph that wraps <b>bold</b> and more words after it, to fill the line</p>",
        Shape::Table => "<tr><td><!----></td><td><!----></td><td>cell</td></tr>",
        Shape::Items => "<li><!----> item <span class=\"label\"><!----></span></li>",
    }
}

/// The CSS the random tests add: rows of a fractional height, so that boxes move by
/// fractions of a pixel.
const FRACTIONAL: &str = ".row{padding:0.3px 0}";

fn shell_template(shape: Shape, extra_css: &str) -> String {
    let body = match shape {
        Shape::List => "<div class=\"list\"><!----></div>",
        Shape::Doc => "<article><!----></article>",
        Shape::Table => "<table><tbody><!----></tbody></table>",
        Shape::Items => "<ol><!----></ol>",
    };
    format!("<style>{CSS}{extra_css}</style><header><!----></header>{body}")
}

/// A document built from ops, with the op log (to build the same document from scratch)
/// and the handles of its rows: (element, label text).
pub struct Doc {
    pub b: Blitz,
    pub shape: Shape,
    pub rows: Vec<(u32, u32)>,
    pub log: Vec<Op>,
    next: u32,
}

/// The anchor rows are appended before (the end comment of the list's container).
const END: u32 = 1;

/// Build a document of `rows` rows (one op batch, as a mount) and resolve it.
pub fn build(shape: Shape, rows: usize) -> Doc {
    build_with(shape, rows, "")
}

pub fn build_with(shape: Shape, rows: usize, extra_css: &str) -> Doc {
    let mut ops = vec![
        Op::Template { id: 0, html: shell_template(shape, extra_css), refs: vec![vec![1, 0], vec![2, 0]] },
        Op::Template {
            id: 1,
            html: row_template(shape).into(),
            refs: match shape {
                Shape::List | Shape::Table => vec![vec![0], vec![0, 0, 0], vec![0, 1, 0]],
                Shape::Doc => vec![vec![0], vec![0, 0], vec![0, 0]],
                Shape::Items => vec![vec![0], vec![0, 0], vec![0, 2, 0]],
            },
        },
        Op::Clone { tmpl: 0, base: 0, before: NONE },
        Op::Text { h: 0, value: format!("{rows} rows") },
    ];
    let mut next = 2;
    let mut handles = Vec::with_capacity(rows);
    for i in 0..rows {
        handles.push(row_ops(shape, &mut ops, &mut next, END, i));
    }
    let mut b = Blitz::new(W, H, 1.0, Fonts::Bundled);
    b.apply_all(&ops);
    b.main().resolve();
    Doc { b, shape, rows: handles, log: ops, next }
}

/// A list of `groups` groups of `per` rows each (`<div class=group>` around the rows of
/// `Shape::List`), so that no element has many children: the document of the counter tests.
pub fn build_grouped(groups: usize, per: usize, extra_css: &str) -> Doc {
    let mut ops = vec![
        Op::Template { id: 0, html: shell_template(Shape::List, extra_css), refs: vec![vec![1, 0], vec![2, 0]] },
        Op::Template { id: 1, html: row_template(Shape::List).into(), refs: vec![vec![0], vec![0, 0, 0], vec![0, 1, 0]] },
        Op::Template { id: 2, html: "<div class=\"group\"><h2>group</h2><!----></div>".into(), refs: vec![vec![0], vec![0, 1]] },
        Op::Clone { tmpl: 0, base: 0, before: NONE },
        Op::Text { h: 0, value: format!("{groups} groups of {per}") },
    ];
    let mut next = 2;
    let mut rows = Vec::with_capacity(groups * per);
    for g in 0..groups {
        let base = next;
        next += 2;
        ops.push(Op::Clone { tmpl: 2, base, before: END });
        for i in 0..per {
            rows.push(row_ops(Shape::List, &mut ops, &mut next, base + 1, g * per + i));
        }
    }
    let mut b = Blitz::new(W, H, 1.0, Fonts::Bundled);
    b.apply_all(&ops);
    b.main().resolve();
    Doc { b, shape: Shape::List, rows, log: ops, next }
}

/// The ops of one row cloned before `before`: (element, label text).
fn row_ops(shape: Shape, ops: &mut Vec<Op>, next: &mut u32, before: u32, i: usize) -> (u32, u32) {
    let base = *next;
    *next += 3;
    ops.push(Op::Clone { tmpl: 1, base, before });
    ops.push(Op::Text { h: base + 1, value: format!("{i}") });
    if shape == Shape::Doc {
        return (base, base + 1);
    }
    ops.push(Op::Text { h: base + 2, value: format!("label {i}") });
    (base, base + 2)
}

/// One update of the benchmark.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Change {
    None,
    Text,
    Class,
    /// The inline `style` attribute (D4: the engine writes a style hole as the whole attribute).
    Style,
    Insert,
}

impl Doc {
    /// Apply ops (and log them).
    pub fn apply(&mut self, ops: Vec<Op>) {
        if ops.is_empty() {
            return;
        }
        self.b.apply_all(&ops);
        self.log.extend(ops);
    }

    /// One benchmark update of kind `c` to the row in the middle (`k` varies the value).
    pub fn change(&mut self, c: Change, k: usize) {
        let mid = self.rows.len() / 2;
        let (el, label) = self.rows[mid];
        let class = |on: bool| match (self.shape, on) {
            (Shape::List, true) => "row sel",
            (Shape::List, false) => "row",
            (_, true) => "sel",
            (_, false) => "",
        };
        let ops = match c {
            Change::None => vec![],
            Change::Text => vec![Op::Text { h: label, value: format!("changed {k}") }],
            Change::Class => vec![Op::Attr { h: el, name: "class".into(), value: class(k % 2 == 0).into() }],
            Change::Style => vec![Op::Attr { h: el, name: "style".into(), value: format!("padding-left: {}px; color: #333", k % 7) }],
            Change::Insert => {
                let mut ops = Vec::new();
                let row = row_ops(self.shape, &mut ops, &mut self.next, el, 100_000 + k);
                self.rows.insert(mid, row);
                ops
            }
        };
        self.apply(ops);
    }

    pub fn resolve(&mut self) {
        self.b.main().resolve();
    }

    /// The nodes in the main document (elements, texts, comments, anonymous boxes).
    pub fn node_count(&mut self) -> usize {
        self.b.main().doc.tree().len()
    }
}

/// The median and the 90th percentile of `v` (ms).
pub fn stats(v: &mut [f64]) -> (f64, f64) {
    v.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let at = |q: f64| v[((v.len() - 1) as f64 * q).round() as usize];
    (at(0.5), at(0.9))
}

/// The resolve times (ms) of `steps` updates of kind `c`, each applied and resolved.
pub fn time_case(d: &mut Doc, c: Change, steps: usize) -> Vec<f64> {
    let mut out = Vec::with_capacity(steps);
    for k in 0..steps {
        d.change(c, k);
        let t = Instant::now();
        d.resolve();
        out.push(t.elapsed().as_secs_f64() * 1e3);
    }
    out
}

/// Desktop work queue Q5: what one frame of a large document costs, phase by phase.
pub mod frame {
    use super::*;
    use crate::blitzview::BlitzView;
    use blitz_dom::{EventDriver, NodeId, NoopEventHandler, ResolveStats};
    use blitz_traits::events::{BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, KeyState, MouseEventButton, MouseEventButtons, PointerCoords, PointerDetails, UiEvent};
    use keyboard_types::{Code, Key, Location, Modifiers};

    /// The CSS the frame cases add: hover styles and a text field.
    pub const FRAME_CSS: &str = ".row:hover{background:#eef}tr:hover{background:#eef}p:hover{color:#335}\
input.field{width:200px}";

    /// One update of a frame case.
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub enum Act {
        /// Nothing changed (a redraw with no update).
        Idle,
        /// One row's text.
        Text,
        /// Two rows swap places.
        Swap,
        /// A row appended at the end.
        Append,
        /// The pointer moves onto another row (`:hover` styles).
        Hover,
        /// One wheel step of 24 px over the scrolling box (the list, else the viewport).
        Scroll,
        /// A character typed into the text field.
        Type,
    }

    pub const ACTS: [Act; 7] = [Act::Idle, Act::Text, Act::Swap, Act::Append, Act::Hover, Act::Scroll, Act::Type];

    /// The cost of one frame: ms per phase, Blitz's counters, the paint commands recorded and
    /// the nodes of the AccessKit tree.
    #[derive(Clone, Debug, Default)]
    pub struct Frame {
        pub event: f64,
        pub apply: f64,
        pub resolve: f64,
        pub paint: f64,
        /// The AccessKit update the window sends (Q5a: the changed nodes).
        pub a11y: f64,
        /// The whole AccessKit tree (what the window sent before Q5a).
        pub a11y_whole: f64,
        pub stats: ResolveStats,
        pub commands: usize,
        /// Nodes in the update sent, and in the whole tree.
        pub ak_sent: usize,
        pub ak_nodes: usize,
        /// The window would send the AccessKit tree after this frame (`a11y::needs_tree`
        /// with the host's reasons: ops applied, a key event).
        pub needs_tree: bool,
    }

    /// A document of `rows` rows with the frame CSS and a text field (appended to `<body>`);
    /// with `BOINK_PERF_FIELD=labelled` the field has an id and a `<label for>` (Q5c).
    pub fn build_frame_doc(shape: Shape, rows: usize) -> (Doc, NodeId) {
        let labelled = std::env::var("BOINK_PERF_FIELD").is_ok_and(|v| v == "labelled");
        build_frame_doc_with(shape, rows, labelled)
    }

    /// `build_frame_doc` with the field named by a `<label for>` before it, or not.
    pub fn build_frame_doc_with(shape: Shape, rows: usize, labelled: bool) -> (Doc, NodeId) {
        let mut d = build_with(shape, rows, FRAME_CSS);
        let base = d.next;
        d.next += 1;
        let html = if labelled {
            "<span><label for=\"f\">Field</label><input id=\"f\" class=\"field\" value=\"abc\"></span>"
        } else {
            "<input class=\"field\" value=\"abc\">"
        };
        d.apply(vec![
            Op::Template { id: 9, html: html.into(), refs: vec![vec![0]] },
            Op::Clone { tmpl: 9, base, before: NONE },
        ]);
        d.resolve();
        let field = d.b.main().query_all("input.field").unwrap()[0];
        (d, field)
    }

    pub(crate) fn coords(v: &BlitzView, x: f32, y: f32) -> PointerCoords {
        let s = v.doc.viewport_scroll();
        PointerCoords { page_x: x + s.x as f32, page_y: y + s.y as f32, screen_x: x, screen_y: y, client_x: x, client_y: y }
    }

    pub(crate) fn send(v: &mut BlitzView, ev: UiEvent) {
        EventDriver::new(&mut v.doc, NoopEventHandler).handle_ui_event(ev);
    }

    pub(crate) fn pointer_move(v: &mut BlitzView, x: f32, y: f32) {
        let c = coords(v, x, y);
        send(v, UiEvent::PointerMove(BlitzPointerEvent { id: BlitzPointerId::Mouse, is_primary: true, coords: c, button: MouseEventButton::Main, buttons: MouseEventButtons::empty(), mods: Modifiers::default(), details: PointerDetails::default(), element: Default::default(), active_pointers: Default::default() }));
    }

    /// The centre of a node's box in client px, if it has one on screen.
    pub(crate) fn centre(v: &BlitzView, n: NodeId) -> Option<(f32, f32)> {
        let r = v.doc.get_client_bounding_rect(n)?;
        let (x, y) = ((r.x + r.width / 2.0) as f32, (r.y + r.height / 2.0) as f32);
        (y > 0.0 && y < H as f32).then_some((x, y))
    }

    /// One frame of case `act` (`k` varies it): the event or ops, a resolve, a paint into a
    /// recording scene, and the AccessKit tree, each timed.
    pub fn frame(d: &mut Doc, field: NodeId, act: Act, k: usize) -> Frame {
        let mut f = Frame::default();
        let n = d.rows.len();
        let t = Instant::now();
        let ops = match act {
            Act::Idle | Act::Hover | Act::Scroll | Act::Type => vec![],
            Act::Text => {
                let label = d.rows[n / 2].1;
                vec![Op::Text { h: label, value: format!("changed {k}") }]
            }
            Act::Swap => {
                // Rows n/2 and n/2+2 change places: two moves (a keyed list's swap).
                let (i, j) = (n / 2, n / 2 + 2);
                let (a, b) = (d.rows[i].0, d.rows[j].0);
                let after_b = d.rows[j + 1].0;
                let next_a = d.rows[i + 1].0;
                d.rows.swap(i, j);
                vec![Op::Move { first: b, last: b, before: next_a }, Op::Move { first: a, last: a, before: after_b }]
            }
            Act::Append => {
                let mut ops = Vec::new();
                let row = row_ops(d.shape, &mut ops, &mut d.next, END, 200_000 + k);
                d.rows.push(row);
                ops
            }
        };
        let v = d.b.main();
        match act {
            Act::Hover => {
                // Rows near the top of the viewport (the list, the table or the page).
                let y = 40.0 + 21.0 * (k % 20) as f32;
                pointer_move(v, 100.0, y);
            }
            Act::Scroll => {
                let (x, y) = (100.0, 300.0);
                pointer_move(v, x, y);
                let c = coords(v, x, y);
                let dy = if k % 2 == 0 { -24.0 } else { 24.0 };
                send(v, UiEvent::Wheel(BlitzWheelEvent { delta: BlitzWheelDelta::Pixels(0.0, dy), phase: Default::default(), source: Default::default(), coords: c, buttons: MouseEventButtons::empty(), mods: Modifiers::default(), element: Default::default() }));
            }
            Act::Type => {
                if v.doc.get_focussed_node_id() != Some(field) {
                    v.doc.set_focus_to(field);
                }
                let s = ["a", "b", "c"][k % 3];
                for state in [KeyState::Pressed, KeyState::Released] {
                    let text = (state == KeyState::Pressed).then(|| smol_str::SmolStr::new(s));
                    let key = BlitzKeyEvent { key: Key::Character(s.into()), code: Code::KeyA, modifiers: Modifiers::empty(), location: Location::Standard, is_auto_repeating: false, is_composing: false, state, text };
                    send(v, if state == KeyState::Pressed { UiEvent::KeyDown(key) } else { UiEvent::KeyUp(key) });
                }
            }
            _ => {}
        }
        f.event = t.elapsed().as_secs_f64() * 1e3;
        let t = Instant::now();
        d.apply(ops);
        f.apply = t.elapsed().as_secs_f64() * 1e3;
        let v = d.b.main();
        let t = Instant::now();
        v.resolve();
        f.resolve = t.elapsed().as_secs_f64() * 1e3;
        f.stats = v.doc.resolve_stats();
        let (w, h) = v.doc.viewport().window_size;
        let scale = v.doc.viewport().scale_f64();
        let t = Instant::now();
        let mut scene = anyrender::recording::Scene::new();
        {
            let base: &mut blitz_dom::BaseDocument = &mut v.doc;
            blitz_paint::paint_scene(&mut scene, base, scale, w, h, 0, 0);
        }
        f.paint = t.elapsed().as_secs_f64() * 1e3;
        f.commands = scene.commands.len();
        let host_stale = matches!(act, Act::Text | Act::Swap | Act::Append | Act::Type);
        f.needs_tree = crate::a11y::needs_tree(v, host_stale);
        let t = Instant::now();
        f.ak_sent = crate::a11y::update_tree(v, "bench", false).map_or(0, |t| t.nodes.len());
        f.a11y = t.elapsed().as_secs_f64() * 1e3;
        let t = Instant::now();
        let tree = crate::a11y::tree(v, "bench");
        f.a11y_whole = t.elapsed().as_secs_f64() * 1e3;
        f.ak_nodes = tree.nodes.len();
        v.doc.clear_changes();
        f
    }

    /// Move the pointer to the centre of node `n` and resolve: whether the AccessKit tree
    /// is out of date afterwards (Blitz's `has_changes`, no host reason).
    pub fn hover_changes_tree(d: &mut Doc, h: u32) -> bool {
        let n = d.b.node_of(h).expect("a row's handle").1;
        let v = d.b.main();
        let (x, y) = centre(v, n).expect("the row is on screen");
        v.doc.clear_changes();
        pointer_move(v, x, y);
        v.resolve();
        let out = v.doc.has_changes();
        v.doc.clear_changes();
        out
    }

    /// The resident set of this process in MB (Linux; 0 elsewhere).
    pub fn rss_mb() -> f64 {
        std::fs::read_to_string("/proc/self/statm").ok().and_then(|s| s.split_whitespace().nth(1)?.parse::<f64>().ok()).map_or(0.0, |p| p * 4096.0 / 1e6)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use blitz_dom::{NodeData, NodeId};

    /// The benchmark (`tests/desktop/perf/run.sh`): median and p90 resolve times per update.
    /// `BOINK_PERF_SIZES` (rows, comma-separated; default 200,2000,10000), `BOINK_PERF_STEPS`
    /// (updates per case; default 15), `BOINK_PERF_SHAPES` (default List,Doc,Table).
    #[test]
    #[ignore]
    fn resolve_bench() {
        let env = |k: &str| std::env::var(k).ok();
        let sizes: Vec<usize> = env("BOINK_PERF_SIZES").map(|s| s.split(',').filter_map(|x| x.trim().parse().ok()).collect()).unwrap_or(vec![200, 2000, 10000]);
        let steps: usize = env("BOINK_PERF_STEPS").and_then(|s| s.parse().ok()).unwrap_or(15).clamp(1, 1000);
        let shapes = env("BOINK_PERF_SHAPES").unwrap_or("List,Doc,Table".into());
        eprintln!("[perf] shape rows nodes | none | text | class | style | insert  (resolve ms: median/p90; {steps} updates each)");
        for shape in [Shape::List, Shape::Doc, Shape::Table] {
            if !shapes.contains(&format!("{shape:?}")) {
                continue;
            }
            for &rows in &sizes {
                let t0 = Instant::now();
                let mut d = build(shape, rows);
                let build_ms = t0.elapsed().as_secs_f64() * 1e3;
                let nodes = d.node_count();
                let mut line = format!("[perf] {shape:?} {rows} {nodes}");
                for c in [Change::None, Change::Text, Change::Class, Change::Style, Change::Insert] {
                    let mut v = time_case(&mut d, c, steps);
                    let (m, p) = stats(&mut v);
                    line.push_str(&format!(" | {m:.3}/{p:.3}"));
                }
                line.push_str(&format!(" | mount {build_ms:.0}"));
                eprintln!("{line}");
            }
        }
    }

    /// Q5's measurement (`tests/desktop/perf/frame.sh`): per case, the median of
    /// `BOINK_PERF_STEPS` frames of each phase (ms) and the counters of the last frame.
    #[test]
    #[ignore]
    fn frame_bench() {
        use super::frame::*;
        let env = |k: &str| std::env::var(k).ok();
        let sizes: Vec<usize> = env("BOINK_PERF_SIZES").map(|s| s.split(',').filter_map(|x| x.trim().parse().ok()).collect()).unwrap_or(vec![1000, 10000]);
        let sizes: Vec<usize> = sizes.into_iter().map(|n| n.min(10_000)).collect();
        let steps: usize = env("BOINK_PERF_STEPS").and_then(|s| s.parse().ok()).unwrap_or(15).clamp(1, 200);
        let shapes = env("BOINK_PERF_SHAPES").unwrap_or("List,Doc,Table,Items".into());
        eprintln!("[frame] shape rows nodes act | event apply resolve paint a11y a11y_whole (ms, median) | traversed styled constructed laid_out rounded markers | style damage construct layout transform paint_tree clear (us) | commands ak_sent ak_nodes, the window's tree");
        for shape in [Shape::List, Shape::Doc, Shape::Table, Shape::Items] {
            if !shapes.contains(&format!("{shape:?}")) {
                continue;
            }
            for &rows in &sizes {
                let rss0 = rss_mb();
                let t0 = Instant::now();
                let (mut d, field) = build_frame_doc(shape, rows);
                let mount = t0.elapsed().as_secs_f64() * 1e3;
                let nodes = d.node_count();
                // The first paint and tree (as the first frame).
                let first = frame(&mut d, field, Act::Idle, 0);
                eprintln!("[frame] {shape:?} {rows} {nodes} mount {mount:.1} ms, first paint {:.2} ms, first a11y tree {:.2} ms, rss +{:.0} MB", first.paint, first.a11y, rss_mb() - rss0);
                for act in ACTS {
                    let mut fs: Vec<Frame> = (0..steps).map(|k| frame(&mut d, field, act, k)).collect();
                    let med = |fs: &mut Vec<Frame>, g: fn(&Frame) -> f64| {
                        let mut v: Vec<f64> = fs.iter().map(g).collect();
                        stats(&mut v).0
                    };
                    let (e, a, r, p, y) = (med(&mut fs, |f| f.event), med(&mut fs, |f| f.apply), med(&mut fs, |f| f.resolve), med(&mut fs, |f| f.paint), med(&mut fs, |f| f.a11y));
                    let yw = med(&mut fs, |f| f.a11y_whole);
                    let l = fs.last().unwrap();
                    let s = l.stats;
                    eprintln!(
                        "[frame] {shape:?} {rows} {nodes} {act:?} | {e:.3} {a:.3} {r:.3} {p:.3} {y:.3} {yw:.3} | {} {} {} {} {} {} | {:?} | {} {} {} tree {}",
                        s.style_traversed, s.styled, s.construct_visits, s.laid_out, s.rounded, s.markers_built, s.phase_us, l.commands, l.ak_sent, l.ak_nodes, if l.needs_tree { "sent" } else { "skipped" }
                    );
                }
            }
        }
    }

    /// Q3h: the host enables Blitz's `scrollbars`. A wheel step over the list shows the
    /// list's overlay thumb, one over the long document the viewport's (Blitz patch 0051):
    /// the frame right after the step and the one after the fade differ only at the right
    /// edge. Then the document needs no more frames.
    #[test]
    fn scrollbars_show_on_scroll_and_fade() {
        use super::frame::*;
        use blitz_traits::events::{BlitzWheelDelta, BlitzWheelEvent, MouseEventButtons, UiEvent};
        for shape in [Shape::List, Shape::Doc] {
            let (mut d, _) = build_frame_doc(shape, 200);
            let v = d.b.main();
            let (x, y) = (100.0, 300.0);
            pointer_move(v, x, y);
            let before = v.doc.viewport_scroll();
            let c = coords(v, x, y);
            send(v, UiEvent::Wheel(BlitzWheelEvent { delta: BlitzWheelDelta::Pixels(0.0, -48.0), phase: Default::default(), source: Default::default(), coords: c, buttons: MouseEventButtons::empty(), mods: Default::default(), element: Default::default() }));
            assert_eq!(shape == Shape::Doc, v.doc.viewport_scroll() != before, "{shape:?}: the viewport scrolls only for the document");
            // Hover follows the scroll one resolve late: settle it before the first paint.
            v.resolve();
            let (shown, w, _) = crate::ui::paint_cpu(v);
            assert!(v.is_animating(), "{shape:?}: a shown thumb asks for frames");
            std::thread::sleep(std::time::Duration::from_millis(750));
            v.resolve();
            assert!(!v.is_animating(), "{shape:?}: no frames after the fade");
            let (faded, _, _) = crate::ui::paint_cpu(v);
            let xs: Vec<u32> = (0..shown.len() / 4).filter(|&i| shown[i * 4..i * 4 + 4] != faded[i * 4..i * 4 + 4]).map(|i| i as u32 % w).collect();
            assert!(xs.len() > 100, "{shape:?}: the wheel step shows a thumb ({} pixels differ)", xs.len());
            assert!(xs.iter().all(|&x| x >= w - 14), "{shape:?}: only the thumb at the right edge differs: x from {:?}", xs.iter().min());
        }
    }

    /// D1's regression test: on 10,000 rows (100 groups of 100, about 52,000 nodes) a
    /// resolve with no change visits no node in layout and rounding, and one after a change
    /// of one row visits the nodes on its path and their siblings (a few hundred), not the
    /// document. Counts from Blitz (`resolve_stats`, patch 0015); without patches 0016 and
    /// 0017 construction visits every node and rounding every box on each resolve.
    #[test]
    fn resolve_visits_follow_the_change() {
        let mut d = build_grouped(100, 100, "");
        let nodes = d.node_count();
        assert!(nodes > 50_000, "{nodes} nodes");
        let stats = |d: &mut Doc| d.b.main().doc.resolve_stats();
        d.resolve();
        let s = stats(&mut d);
        assert!(s.construct_visits <= 2 && s.laid_out == 0 && s.rounded == 0, "no change, {nodes} nodes: {s:?}");
        let cases = [Change::Text, Change::Class, Change::Insert, Change::Text];
        for (k, c) in cases.into_iter().enumerate() {
            // Even steps: a class change adds `sel`.
            d.change(c, 2 * k);
            d.resolve();
            let s = stats(&mut d);
            eprintln!("[perf] {c:?} of one row, {nodes} nodes: {s:?}");
            assert!(s.construct_visits <= 400 && s.laid_out <= 400 && s.rounded <= 400, "{c:?} of one row, {nodes} nodes: {s:?}");
            assert!(s.laid_out > 0 && s.rounded > 0, "{c:?}: nothing laid out: {s:?}");
            d.resolve();
            let s = stats(&mut d);
            assert!(s.construct_visits <= 2 && s.laid_out == 0 && s.rounded == 0, "no change after {c:?}: {s:?}");
        }
    }

    /// Q5 (Blitz patch 0040): a change inside a list of 10,000 numbered items builds the
    /// markers of the items it changes, not all of them. The list is constructed again
    /// after any change inside it (construction damage reaches every ancestor), and without
    /// 0040 that shaped every item's marker again (27 ms for the 10,000 rows of
    /// `tests/desktop/sets/edits.roc`).
    #[test]
    fn list_markers_follow_the_change() {
        let mut d = build(Shape::Items, 10_000);
        let stats = |d: &mut Doc| d.b.main().doc.resolve_stats();
        for (k, c) in [Change::Text, Change::Class, Change::Style, Change::Text].into_iter().enumerate() {
            d.change(c, 2 * k);
            d.resolve();
            let s = stats(&mut d);
            eprintln!("[perf] {c:?} of one item of 10,000: {s:?}");
            assert!(s.construct_visits > 0, "{c:?}: the list was not constructed: {s:?}");
            assert!(s.markers_built <= 2, "{c:?} of one item of 10,000 built {} markers", s.markers_built);
        }
        // An insert in the middle numbers the items after it again: those markers change.
        d.change(Change::Insert, 1);
        d.resolve();
        let s = stats(&mut d);
        assert!((4_999..=5_003).contains(&s.markers_built), "an insert built {} markers", s.markers_built);
    }

    /// Q5 (Blitz patch 0041 and the window's frame gate): the AccessKit tree is sent after
    /// a frame that may have changed it, not after every frame. A hover that only changes
    /// colours, an idle redraw and a paint-only change leave it; a scroll, a resize, a
    /// layout, a transform or a visibility change mark it out of date (its bounds are in
    /// viewport coordinates, Blitz patch 0011). Without 0041 a scroll, a resize, a hover
    /// transform or a hover visibility change leave the tree stale (this test fails);
    /// without the gate every frame built the tree (about 25 ms at 10,000 list rows).
    #[test]
    fn a11y_tree_follows_the_change() {
        use super::frame::*;
        use crate::a11y::{event_may_change_tree, needs_tree};
        use blitz_traits::events::{BlitzPointerEvent, BlitzPointerId, MouseEventButton, MouseEventButtons, PointerCoords, PointerDetails, UiEvent};
        let css = ".row:hover{background:#eef}.row.t:hover{transform:translateX(3px)}.row.v:hover .label{visibility:hidden}";
        let mut d = build_with(Shape::List, 60, css);
        d.resolve();
        d.b.main().doc.clear_changes();
        // Idle: a resolve with nothing changed.
        d.resolve();
        assert!(!needs_tree(d.b.main(), false), "idle");
        // A hover that changes a colour.
        let row = d.rows[1].0;
        assert!(!hover_changes_tree(&mut d, row), "a colour-only hover marked the tree out of date");
        let row = d.rows[3].0;
        assert!(!hover_changes_tree(&mut d, row), "a colour-only hover marked the tree out of date");
        // Rows whose hover moves a box or hides a label.
        let (t, v) = (d.rows[5].0, d.rows[7].0);
        d.apply(vec![Op::Attr { h: t, name: "class".into(), value: "row t".into() }, Op::Attr { h: v, name: "class".into(), value: "row v".into() }]);
        d.resolve();
        assert!(d.b.main().doc.has_changes(), "a DOM change");
        d.b.main().doc.clear_changes();
        assert!(hover_changes_tree(&mut d, t), "a hover that transforms a box left the tree");
        assert!(hover_changes_tree(&mut d, v), "a hover that hides a label left the tree");
        let row = d.rows[1].0;
        assert!(hover_changes_tree(&mut d, row), "leaving the hidden label left the tree");
        let row = d.rows[3].0;
        assert!(!hover_changes_tree(&mut d, row), "a colour-only hover marked the tree out of date");
        // A scroll of the list (the window gives the wheel no host reason).
        let list = d.b.main().query_all(".list").unwrap()[0];
        // A negative delta moves the content up (the offset grows).
        d.b.main().doc.scroll_node_by(list, 0.0, -24.0);
        assert!(d.b.main().doc.get_node(list).unwrap().scroll_offset().y > 0.0, "the list did not scroll");
        d.resolve();
        assert!(needs_tree(d.b.main(), false), "a scroll left the tree");
        d.b.main().doc.clear_changes();
        // A resize (the layout changes).
        d.b.main().set_viewport(W - 100, H, 1.0);
        d.resolve();
        assert!(needs_tree(d.b.main(), false), "a resize left the tree");
        d.b.main().doc.clear_changes();
        d.resolve();
        assert!(!needs_tree(d.b.main(), false), "idle after the resize");
        // The host's reasons: input events Blitz handles inside (a text field, a checkbox).
        let p = |buttons| BlitzPointerEvent { id: BlitzPointerId::Mouse, is_primary: true, coords: PointerCoords { page_x: 0.0, page_y: 0.0, screen_x: 0.0, screen_y: 0.0, client_x: 0.0, client_y: 0.0 }, button: MouseEventButton::Main, buttons, mods: Default::default(), details: PointerDetails::default(), element: Default::default(), active_pointers: Default::default() };
        assert!(!event_may_change_tree(&UiEvent::PointerMove(p(MouseEventButtons::empty()))), "a plain pointer move");
        assert!(event_may_change_tree(&UiEvent::PointerMove(p(MouseEventButtons::Primary))), "a drag (a text selection)");
        assert!(event_may_change_tree(&UiEvent::PointerDown(p(MouseEventButtons::Primary))), "a pointer down");
        assert!(needs_tree(d.b.main(), true), "a host reason");
    }

    /// Every element in document order with its border box (client px), and the text of
    /// every text node: what the incremental and the fresh document must agree on.
    fn snapshot(b: &mut Blitz) -> Vec<String> {
        let v = b.main();
        let doc = &v.doc;
        let mut out = Vec::new();
        // (node, inside a `display: none` element: its descendants have no boxes, and
        // Blitz keeps their last ones, from scratch or not, so only their texts count).
        let mut stack: Vec<(NodeId, bool)> = vec![(v.body, false)];
        while let Some((n, hidden)) = stack.pop() {
            let node = doc.get_node(n).unwrap();
            let mut hide = hidden;
            match &node.data {
                NodeData::Element(el) => {
                    let class = el.attrs().iter().find(|a| &*a.name.local == "class").map(|a| a.value.clone()).unwrap_or_default();
                    let r = if hidden { None } else { doc.get_client_bounding_rect(n) };
                    out.push(format!("{}.{class} {:?}", el.name.local, r.map(|r| (r.x, r.y, r.width, r.height))));
                    hide |= class.split(' ').any(|c| c == "hide");
                }
                NodeData::Text(t) => out.push(format!("{:?}", t.content)),
                _ => {}
            }
            for &c in node.children.iter().rev() {
                stack.push((c, hide));
            }
        }
        out
    }

    /// A deterministic pseudo-random sequence (xorshift).
    struct Rng(u64);
    impl Rng {
        fn next(&mut self) -> u64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            self.0
        }
        fn below(&mut self, n: usize) -> usize {
            (self.next() % n.max(1) as u64) as usize
        }
    }

    /// Random updates of one row each: text (of another length), class, a hidden row
    /// (`display: none`), insert, remove, move; `burst` updates per resolve.
    fn random_ops(d: &mut Doc, rng: &mut Rng, step: usize) -> Vec<Op> {
        let i = rng.below(d.rows.len());
        let (el, label) = d.rows[i];
        let class = |extra: &str| match d.shape {
            Shape::List => format!("row {extra}"),
            _ => extra.to_string(),
        };
        match rng.below(8) {
            7 => vec![Op::Attr { h: el, name: "style".into(), value: format!("padding-left: {}.5px", rng.below(4)) }],
            0 | 1 => vec![Op::Text { h: label, value: "w".repeat(1 + rng.below(40)) + &format!(" {step}") }],
            2 => vec![Op::Attr { h: el, name: "class".into(), value: class(["sel", "", "sel"][rng.below(3)]) }],
            3 => vec![Op::Attr { h: el, name: "class".into(), value: class(["hide", ""][rng.below(2)]) }],
            4 => {
                let mut ops = Vec::new();
                let row = row_ops(d.shape, &mut ops, &mut d.next, el, 1000 + step);
                d.rows.insert(i, row);
                ops
            }
            5 if d.rows.len() > 4 => {
                d.rows.remove(i);
                vec![Op::Remove { first: el, last: el }]
            }
            _ => {
                let j = rng.below(d.rows.len());
                if j == i {
                    return vec![];
                }
                let before = d.rows[j].0;
                let row = d.rows.remove(i);
                let at = d.rows.iter().position(|r| r.0 == before).unwrap();
                d.rows.insert(at, row);
                vec![Op::Move { first: el, last: el, before }]
            }
        }
    }

    /// The incremental resolve agrees with a resolve from scratch: after each burst of
    /// random updates (resolved incrementally), the boxes of all elements, the texts and
    /// the painted pixels equal those of a new document given the same ops in one batch.
    #[test]
    fn incremental_matches_fresh() {
        let seeds: u64 = std::env::var("BOINK_PERF_SEEDS").ok().and_then(|s| s.parse().ok()).unwrap_or(4).clamp(1, 200);
        for seed in 0..seeds * 4 {
            let shape = [Shape::List, Shape::Doc, Shape::Table, Shape::Items][seed as usize % 4];
            // Every other run with rows of a fractional height.
            let css = if seed % 2 == 1 { FRACTIONAL } else { "" };
            let mut d = if matches!(seed % 16, 4 | 9) { build_grouped(5, 8, css) } else { build_with(shape, 40, css) };
            let mut rng = Rng(0x9E37_79B9_7F4A_7C15 ^ seed);
            for step in 0..40 {
                let burst = 1 + rng.below(3);
                for _ in 0..burst {
                    let ops = random_ops(&mut d, &mut rng, step);
                    d.apply(ops);
                }
                d.resolve();
                let mut fresh = Blitz::new(W, H, 1.0, Fonts::Bundled);
                fresh.apply_all(&d.log);
                fresh.main().resolve();
                let (a, b) = (snapshot(&mut d.b), snapshot(&mut fresh));
                if a != b {
                    let k = a.iter().zip(b.iter()).position(|(x, y)| x != y).unwrap_or(a.len().min(b.len()));
                    panic!("{shape:?} seed {seed} step {step}: the incremental document differs at item {k}:\n  incremental {:?}\n  fresh       {:?}", a.get(k), b.get(k));
                }
                if step % 8 == 7 {
                    let pa = crate::ui::paint_cpu(d.b.main()).0;
                    let pb = crate::ui::paint_cpu(fresh.main()).0;
                    assert!(pa == pb, "{shape:?} seed {seed} step {step}: the painted pixels differ");
                }
            }
        }
    }

    /// Desktop work queue Q5a (Blitz patch 0042): the AccessKit updates a window sends.
    mod a11y_updates {
        use super::super::frame::*;
        use super::*;
        use accesskit::NodeId as AkId;
        use accesskit_consumer::{NodeRef, Tree, TreeChangeHandler as ChangeHandler};
        use crate::blitzview::BlitzView;
        use blitz_traits::events::{BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, KeyState, MouseEventButton, MouseEventButtons, PointerDetails, UiEvent};
        use keyboard_types::{Code, Key, Location, Modifiers, NamedKey};

        struct Quiet;
        impl ChangeHandler for Quiet {
            fn node_added(&mut self, _: &NodeRef) {}
            fn node_updated(&mut self, _: &NodeRef, _: &NodeRef) {}
            fn focus_moved(&mut self, _: Option<&NodeRef>, _: Option<&NodeRef>) {}
            fn node_removed(&mut self, _: &NodeRef) {}
        }

        /// Every node reachable from the root in tree order: its id and its data without its
        /// box (transform, bounds), with its box in window coordinates; the focus last.
        fn flat(t: &Tree) -> Vec<(String, Option<accesskit::Rect>)> {
            let st = t.state();
            let mut out = Vec::new();
            let mut stack = vec![st.root()];
            while let Some(n) = stack.pop() {
                let mut data = n.data().clone();
                data.clear_transform();
                data.clear_bounds();
                out.push((format!("{:?} {data:?}", n.locate().0), n.bounding_box()));
                stack.extend(n.children().rev());
            }
            out.push((format!("focus {:?}", st.focus_in_tree().locate().0), None));
            out
        }

        /// The tree fed the updates equals the whole tree: the same nodes, data and
        /// children, and boxes within 0.05 px (each box is the sum of its ancestors'
        /// offsets, the snapping of client rects to 1/64 px apart).
        fn same(inc: &Tree, whole: &Tree, what: &str) {
            let (a, b) = (flat(inc), flat(whole));
            for (k, (x, y)) in a.iter().zip(b.iter()).enumerate() {
                let close = match (x.1, y.1) {
                    (Some(p), Some(q)) => [p.x0 - q.x0, p.y0 - q.y0, p.x1 - q.x1, p.y1 - q.y1].iter().all(|d| d.abs() < 0.05),
                    (None, None) => true,
                    _ => false,
                };
                assert!(x.0 == y.0 && close, "{what}: node {k} of {} differs:\n  incremental {x:?}\n  whole       {y:?}", b.len());
            }
            assert_eq!(a.len(), b.len(), "{what}: the node counts differ");
        }

        /// Hover styles that move a box or hide a row's children, out-of-flow first children
        /// (`abs`: against the initial containing block, outside the scrolling list; `fix`).
        const A11Y_CSS: &str = ".row:hover{background:#eef}.t:hover{transform:translateX(3px)}.v:hover>*{visibility:hidden}\
.abs>:first-child{position:absolute;left:300px}.fix>:first-child{position:fixed;right:0;top:0}input.field{width:200px}";

        /// A document of `rows` rows with a form: a text field named by a `<label for>`, a
        /// checkbox inside a `<label>`, a button named by its text.
        struct A11yDoc {
            d: Doc,
            field: NodeId,
            cb: NodeId,
            /// The handles of the texts of the two labels and the button, and the first label.
            texts: [u32; 3],
            label: u32,
            /// The handles of the text field, the checkbox and the form's end anchor.
            controls: [u32; 2],
            end: u32,
            /// Labels added by the steps: (element, text).
            extra: Vec<(u32, u32)>,
        }

        fn a11y_doc(shape: Shape, rows: usize) -> A11yDoc {
            let mut d = build_with(shape, rows, A11Y_CSS);
            let base = d.next;
            d.next += 7;
            d.apply(vec![
                Op::Template {
                    id: 8,
                    html: "<div class=\"form\"><label for=\"f1\"><!----></label><input id=\"f1\" class=\"field\" value=\"abc\"><label><!----><input type=\"checkbox\" class=\"cb\"></label><button><!----></button><!----></div>".into(),
                    refs: vec![vec![0, 0, 0], vec![0, 2, 0], vec![0, 3, 0], vec![0, 0], vec![0, 1], vec![0, 2, 1], vec![0, 4]],
                },
                Op::Template { id: 7, html: "<label><!----></label>".into(), refs: vec![vec![0], vec![0, 0]] },
                Op::Clone { tmpl: 8, base, before: NONE },
                Op::Text { h: base, value: "name".into() },
                Op::Text { h: base + 1, value: "agree".into() },
                Op::Text { h: base + 2, value: "go".into() },
            ]);
            d.resolve();
            let v = d.b.main();
            let (field, cb) = (v.query_all("input.field").unwrap()[0], v.query_all("input.cb").unwrap()[0]);
            A11yDoc { d, field, cb, texts: [base, base + 1, base + 2], label: base + 3, controls: [base + 4, base + 5], end: base + 6, extra: Vec::new() }
        }

        fn pointer(v: &BlitzView, x: f32, y: f32, buttons: MouseEventButtons) -> BlitzPointerEvent {
            BlitzPointerEvent { id: BlitzPointerId::Mouse, is_primary: true, coords: coords(v, x, y), button: MouseEventButton::Main, buttons, mods: Modifiers::default(), details: PointerDetails::default(), element: Default::default(), active_pointers: Default::default() }
        }

        fn key(v: &mut BlitzView, key: Key, code: Code) {
            for state in [KeyState::Pressed, KeyState::Released] {
                let text = match (&key, state) {
                    (Key::Character(c), KeyState::Pressed) => Some(smol_str::SmolStr::new(c)),
                    _ => None,
                };
                let ev = BlitzKeyEvent { key: key.clone(), code, modifiers: Modifiers::empty(), location: Location::Standard, is_auto_repeating: false, is_composing: false, state, text };
                send(v, if state == KeyState::Pressed { UiEvent::KeyDown(ev) } else { UiEvent::KeyUp(ev) });
            }
        }

        /// One random change: the row changes of `incremental_matches_fresh` (text, class,
        /// `display: none`, insert, remove, move, `style`), a role, a name (`aria-label`,
        /// `aria-labelledby`, a label's text or `for`), a hover class (transform, hidden
        /// children, out-of-flow children), a scroll, the focus, typing, a hover, a checkbox
        /// click, `tabindex`, and the label steps of `label_step`.
        fn a11y_step(a: &mut A11yDoc, rng: &mut Rng, step: usize) {
            if rng.below(4) == 0 {
                return label_step(a, rng, step);
            }
            let d = &mut a.d;
            let n = d.rows.len();
            let i = rng.below(n);
            let el = d.rows[i].0;
            let list = d.shape == Shape::List;
            match rng.below(18) {
                0..=5 => {
                    let ops = random_ops(d, rng, step);
                    d.apply(ops);
                }
                6 => d.apply(vec![Op::Attr { h: el, name: "role".into(), value: ["button", "listitem", "heading", ""][rng.below(4)].into() }]),
                7 => d.apply(vec![Op::Attr { h: el, name: "aria-label".into(), value: ["", "row", "named row"][rng.below(3)].into() }]),
                8 => {
                    let c = ["t", "v", "abs", "fix", ""][rng.below(5)];
                    let value = if list { format!("row {c}") } else { c.to_string() };
                    d.apply(vec![Op::Attr { h: el, name: "class".into(), value }]);
                }
                9 => {
                    let j = rng.below(n);
                    let other = d.rows[j].0;
                    d.apply(vec![Op::Attr { h: other, name: "id".into(), value: format!("r{j}") }, Op::Attr { h: el, name: "aria-labelledby".into(), value: format!("r{j}") }]);
                }
                10 => {
                    let h = a.texts[rng.below(3)];
                    d.apply(vec![Op::Text { h, value: format!("text {step}") }]);
                }
                11 => d.apply(vec![Op::Attr { h: a.label, name: "for".into(), value: ["f1", "x"][rng.below(2)].into() }]),
                12 => {
                    let v = d.b.main();
                    let (x, y) = (100.0, 300.0);
                    pointer_move(v, x, y);
                    let c = coords(v, x, y);
                    let dy = if rng.below(3) == 0 { 24.0 } else { -24.0 };
                    send(v, UiEvent::Wheel(BlitzWheelEvent { delta: BlitzWheelDelta::Pixels(0.0, dy), phase: Default::default(), source: Default::default(), coords: c, buttons: MouseEventButtons::empty(), mods: Modifiers::default(), element: Default::default() }));
                }
                13 => {
                    let row = d.b.node_of(el).map(|x| x.1);
                    let v = d.b.main();
                    match rng.below(4) {
                        0 => drop(v.doc.set_focus_to(a.field)),
                        1 => drop(v.doc.set_focus_to(a.cb)),
                        2 => drop(row.map(|r| v.doc.set_focus_to(r))),
                        _ => v.doc.clear_focus(),
                    }
                }
                14 => {
                    let v = d.b.main();
                    if v.doc.get_focussed_node_id() != Some(a.field) {
                        v.doc.set_focus_to(a.field);
                    }
                    if rng.below(3) == 0 {
                        key(v, Key::Named(NamedKey::ArrowLeft), Code::ArrowLeft);
                    } else {
                        key(v, Key::Character(["a", "b", "c"][rng.below(3)].into()), Code::KeyA);
                    }
                }
                15 => {
                    let v = d.b.main();
                    pointer_move(v, 100.0, 30.0 + rng.below(600) as f32);
                }
                16 => {
                    let v = d.b.main();
                    if let Some((x, y)) = centre(v, a.cb) {
                        let down = pointer(v, x, y, MouseEventButtons::Primary);
                        let up = pointer(v, x, y, MouseEventButtons::empty());
                        send(v, UiEvent::PointerMove(up.clone()));
                        send(v, UiEvent::PointerDown(down));
                        send(v, UiEvent::PointerUp(up));
                    }
                }
                _ => d.apply(vec![Op::Attr { h: el, name: "tabindex".into(), value: "0".into() }]),
            }
        }

        /// The `for` values and control ids of the label steps: the two controls share ids at
        /// times (each takes the label's name), and "" names nothing.
        const LABEL_IDS: [&str; 4] = ["f1", "f2", "x", ""];

        /// One change of the labels (Q5c): a label added (before the form's first label, at
        /// the form's end, or before a row: earlier and later in tree order than the others)
        /// or removed, a label's `for` or text, a control's id.
        fn label_step(a: &mut A11yDoc, rng: &mut Rng, step: usize) {
            let pick = |rng: &mut Rng| LABEL_IDS[rng.below(LABEL_IDS.len())].to_string();
            let d = &mut a.d;
            match rng.below(6) {
                0 | 1 if a.extra.len() < 6 => {
                    let before = match rng.below(3) {
                        0 => a.label,
                        1 => a.end,
                        _ if d.shape != Shape::Table => d.rows[rng.below(d.rows.len())].0,
                        _ => a.end,
                    };
                    let base = d.next;
                    d.next += 2;
                    let value = pick(rng);
                    d.apply(vec![
                        Op::Clone { tmpl: 7, base, before },
                        Op::Text { h: base + 1, value: format!("added {step}") },
                        Op::Attr { h: base, name: "for".into(), value },
                    ]);
                    a.extra.push((base, base + 1));
                }
                2 if !a.extra.is_empty() => {
                    let (h, _) = a.extra.remove(rng.below(a.extra.len()));
                    d.apply(vec![Op::Remove { first: h, last: h }]);
                }
                3 => {
                    let h = if a.extra.is_empty() || rng.below(3) == 0 { a.label } else { a.extra[rng.below(a.extra.len())].0 };
                    d.apply(vec![Op::Attr { h, name: "for".into(), value: pick(rng) }]);
                }
                4 if !a.extra.is_empty() => {
                    let (_, t) = a.extra[rng.below(a.extra.len())];
                    d.apply(vec![Op::Text { h: t, value: format!("label {step}") }]);
                }
                _ => {
                    let h = a.controls[rng.below(2)];
                    d.apply(vec![Op::Attr { h, name: "id".into(), value: pick(rng) }]);
                }
            }
        }

        /// The name a control's `<label for>` gives it, found by `query_selector` (what Blitz
        /// did before Q5c), or `None` when no label has its id.
        fn name_by_query(v: &mut BlitzView, n: NodeId) -> Option<String> {
            let id = v.doc.get_node(n)?.attr(blitz_dom::local_name!("id"))?.to_string();
            if id.is_empty() {
                return None;
            }
            let label = v.doc.query_selector(&format!("label[for=\"{id}\"]")).ok().flatten()?;
            let text = v.doc.get_node(label)?.text_content();
            Some(text.split_whitespace().collect::<Vec<_>>().join(" "))
        }

        /// The gate of Q5a: an AccessKit consumer tree fed the window's updates (the whole
        /// tree, then the changed nodes after each burst of random changes) equals one
        /// built from the whole tree, at every step. Documents of about 1,000 nodes of each
        /// shape, fixed seeds, 60 steps each. The consumer also checks AccessKit's rules
        /// (no node left out of the tree, no unknown child, the focus in the tree).
        #[test]
        fn a11y_updates_match_the_whole_tree() {
            for (seed, shape, rows) in [(1u64, Shape::List, 200), (2, Shape::Doc, 200), (3, Shape::Table, 150), (4, Shape::Items, 200), (5, Shape::List, 200), (6, Shape::Doc, 200)] {
                let mut a = a11y_doc(shape, rows);
                let mut rng = Rng(0x2545_F491_4F6C_DD1D ^ seed);
                let first = crate::a11y::update_tree(a.d.b.main(), "t", false).expect("the first update");
                assert!(first.tree.is_some(), "the first update is the whole tree");
                assert!(first.nodes.len() >= 1000, "{shape:?}: {} nodes", first.nodes.len());
                let mut inc = Tree::new(first, true);
                let mut sent = 0;
                for step in 0..60 {
                    for _ in 0..1 + rng.below(3) {
                        a11y_step(&mut a, &mut rng, step);
                    }
                    a.d.resolve();
                    let v = a.d.b.main();
                    if let Some(u) = crate::a11y::update_tree(v, "t", false) {
                        assert!(u.tree.is_none(), "{shape:?} step {step}: an update sent the whole tree");
                        sent += u.nodes.len();
                        inc.update_and_process_changes(u, &mut Quiet);
                    }
                    let update = crate::a11y::tree(v, "t");
                    // A control named by a `<label for>` has the name of the first such label
                    // in tree order (Q5c: the index of labels agrees with a search).
                    for n in [a.field, a.cb] {
                        if let Some(want) = name_by_query(a.d.b.main(), n) {
                            let got = update.nodes.iter().find(|(id, _)| id.0 == n.as_u64()).and_then(|(_, x)| x.label());
                            assert_eq!(got, Some(want.as_str()), "{shape:?} seed {seed} step {step}: the name of control {n:?}");
                        }
                    }
                    let whole = Tree::new(update, true);
                    same(&inc, &whole, &format!("{shape:?} seed {seed} step {step}"));
                }
                eprintln!("[a11y] {shape:?} seed {seed}: 60 steps, {sent} nodes sent");
            }
        }

        /// Q5c (found by the label steps): an inline element among block siblings is in an
        /// anonymous block, which holds it in its `children` (an inline root has no layout
        /// children). When a row is inserted above, the anonymous block moves, and so does the
        /// inline element within its parent; 0042 looked only at the layout children and kept
        /// the old box.
        #[test]
        fn a11y_inline_box_beside_blocks_moves() {
            let mut a = a11y_doc(Shape::List, 60);
            let first = crate::a11y::update_tree(a.d.b.main(), "t", false).expect("the first update");
            let mut inc = Tree::new(first, true);
            let base = a.d.next;
            a.d.next += 2;
            let row = a.d.rows[30].0;
            let mut ops = Vec::new();
            let r5 = a.d.rows[5].0;
            let _ = row_ops(Shape::List, &mut ops, &mut a.d.next, r5, 999);
            let steps = [vec![Op::Clone { tmpl: 7, base, before: row }, Op::Text { h: base + 1, value: "inline".into() }], ops];
            for (k, ops) in steps.into_iter().enumerate() {
                a.d.apply(ops);
                a.d.resolve();
                let v = a.d.b.main();
                if let Some(u) = crate::a11y::update_tree(v, "t", false) {
                    inc.update_and_process_changes(u, &mut Quiet);
                }
                let whole = Tree::new(crate::a11y::tree(v, "t"), true);
                same(&inc, &whole, &format!("step {k}"));
            }
        }

        /// The ids (and roles) of the nodes the next update sends.
        fn sent(d: &mut Doc) -> Vec<(u64, accesskit::Role)> {
            d.resolve();
            crate::a11y::update_tree(d.b.main(), "t", false).map_or(Vec::new(), |u| u.nodes.iter().map(|(id, n)| (id.0, n.role())).collect())
        }

        /// A local change sends a few nodes of a 50,000-node document, a scroll one node:
        /// boxes are relative to their parents. With the whole tree rebuilt (or absolute
        /// bounds) each sends every node.
        #[test]
        fn a11y_updates_follow_the_change() {
            let (mut d, field) = build_frame_doc(Shape::List, 10_000);
            let whole = crate::a11y::update_tree(d.b.main(), "t", false).expect("the first update");
            assert!(whole.nodes.len() > 50_000, "{} nodes", whole.nodes.len());
            assert!(sent(&mut d).is_empty(), "idle");
            let (el, label) = d.rows[5_000];
            d.apply(vec![Op::Text { h: label, value: "a longer label".into() }]);
            let s = sent(&mut d);
            assert!(!s.is_empty() && s.len() <= 6, "one row's text sent {} nodes: {s:?}", s.len());
            d.apply(vec![Op::Attr { h: el, name: "class".into(), value: "row sel".into() }]);
            let s = sent(&mut d);
            assert!(!s.is_empty() && s.len() <= 6, "one row's class sent {} nodes: {s:?}", s.len());
            let list = d.b.main().query_all(".list").unwrap()[0];
            d.b.main().doc.scroll_node_by(list, 0.0, -24.0);
            let s = sent(&mut d);
            assert_eq!(s, vec![(list.as_u64(), accesskit::Role::GenericContainer)], "a scroll");
            let v = d.b.main();
            v.doc.set_focus_to(field);
            sent(&mut d);
            key(d.b.main(), Key::Character("x".into()), Code::KeyX);
            let s = sent(&mut d);
            assert!(s.len() == 2 && s.iter().any(|x| x.0 == field.as_u64()), "a key typed sent {s:?} (the field and its text run)");
            // Rows swap places: the two rows (and their list) move.
            let n = d.rows.len();
            let (a, b) = (d.rows[n / 2].0, d.rows[n / 2 + 2].0);
            let (after_b, next_a) = (d.rows[n / 2 + 3].0, d.rows[n / 2 + 1].0);
            d.apply(vec![Op::Move { first: b, last: b, before: next_a }, Op::Move { first: a, last: a, before: after_b }]);
            let s = sent(&mut d);
            assert!(s.len() <= 16, "a swap sent {} nodes: {s:?}", s.len());
            let _ = AkId(0);
        }

        /// Q5c: a key typed in a text field named by a `<label for>`, below 10,000 rows (about
        /// 50,000 nodes), sends the field with its label's name and walks no part of the
        /// document: Blitz's count of DOM steps (`dom_steps`, patch 0043) stays near 0. When
        /// the name came from `query_selector("label[for=...]")` (0012 before 0044), each such
        /// update walked the document in tree order up to the label.
        #[test]
        fn a11y_label_lookup_walks_no_document() {
            let (mut d, field) = build_frame_doc_with(Shape::List, 10_000, true);
            let whole = crate::a11y::update_tree(d.b.main(), "t", false).expect("the first update");
            let named = whole.nodes.iter().find(|(id, _)| id.0 == field.as_u64()).and_then(|(_, n)| n.label().map(str::to_string));
            assert_eq!(named.as_deref(), Some("Field"), "the field's name");
            d.b.main().doc.set_focus_to(field);
            sent(&mut d);
            for c in ["x", "y", "z"] {
                key(d.b.main(), Key::Character(c.into()), Code::KeyX);
                d.resolve();
                let steps = blitz_dom::dom_steps();
                let u = crate::a11y::update_tree(d.b.main(), "t", false).expect("a key typed sends the field");
                let walked = blitz_dom::dom_steps() - steps;
                let ids: Vec<u64> = u.nodes.iter().map(|(id, _)| id.0).collect();
                let label = u.nodes.iter().find(|(id, _)| id.0 == field.as_u64()).and_then(|(_, n)| n.label().map(str::to_string));
                assert_eq!(label.as_deref(), Some("Field"), "a key typed sent {ids:?}: the field with its name");
                assert!(walked < 100, "a key typed in a labelled field walked {walked} DOM steps (the document has {} nodes)", d.node_count());
            }
        }
    }
}
