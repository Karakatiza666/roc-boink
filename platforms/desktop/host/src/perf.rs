//! The resolve benchmark and its regression tests (performance pass D1 and D2:
//! `docs/gpu/PERF-PASS.md`, `docs/ROC_SHPADOINKLE_WITH_SIGNALS.md` 8.1). Documents are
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
}

pub const CSS: &str = "body{margin:0;font:14px sans-serif}\
.list{height:600px;overflow-y:auto}\
.row{display:flex;gap:8px;min-height:20px}.row.sel{background:#ddf;padding-left:3px}\
.id{width:60px}.label{flex:none}.row.sel .label{font-weight:bold}\
.hide{display:none}\
p.sel{color:red;font-weight:bold}\
td{padding:2px 4px}tr.sel{background:#ddf}tr.sel td{padding-left:9px}";

fn row_template(shape: Shape) -> &'static str {
    match shape {
        Shape::List => "<div class=\"row\"><span class=\"id\"><!----></span><span class=\"label\"><!----></span></div>",
        Shape::Doc => "<p><!----> some words of a paragraph that wraps <b>bold</b> and more words after it, to fill the line</p>",
        Shape::Table => "<tr><td><!----></td><td><!----></td><td>cell</td></tr>",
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

#[cfg(test)]
mod tests {
    use super::*;
    use blitz_dom::{NodeData, NodeId};

    /// The benchmark (`tests/desktop/perf/run.sh`): median and p90 resolve times per update.
    /// `SHP_PERF_SIZES` (rows, comma-separated; default 200,2000,10000), `SHP_PERF_STEPS`
    /// (updates per case; default 15), `SHP_PERF_SHAPES` (default List,Doc,Table).
    #[test]
    #[ignore]
    fn resolve_bench() {
        let env = |k: &str| std::env::var(k).ok();
        let sizes: Vec<usize> = env("SHP_PERF_SIZES").map(|s| s.split(',').filter_map(|x| x.trim().parse().ok()).collect()).unwrap_or(vec![200, 2000, 10000]);
        let steps: usize = env("SHP_PERF_STEPS").and_then(|s| s.parse().ok()).unwrap_or(15).clamp(1, 1000);
        let shapes = env("SHP_PERF_SHAPES").unwrap_or("List,Doc,Table".into());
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
        let seeds: u64 = std::env::var("SHP_PERF_SEEDS").ok().and_then(|s| s.parse().ok()).unwrap_or(4).clamp(1, 200);
        for seed in 0..seeds * 3 {
            let shape = [Shape::List, Shape::Doc, Shape::Table][seed as usize % 3];
            // Every other run with rows of a fractional height.
            let css = if seed % 2 == 1 { FRACTIONAL } else { "" };
            let mut d = if matches!(seed % 12, 3 | 6) { build_grouped(5, 8, css) } else { build_with(shape, 40, css) };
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
}
