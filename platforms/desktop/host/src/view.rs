//! The host's view of the app (headless until M2): the text DOM (`opdom`) the engine's
//! op buffer is applied to, the live subscriptions, the task nodes waiting for their
//! starter, the render law and the names of task nodes. One per process, on the main
//! stack only (the engine's mutating entries are main-stack only too).

use crate::engine::{self, Op};
use crate::opdom::Dom;
use std::cell::UnsafeCell;

pub struct View {
    pub dom: Dom,
    /// Task nodes mounted whose starter has not run yet: (block, index).
    starts: Vec<(u32, u32)>,
    /// Ops applied (cumulative), for the driver's step lines.
    pub applied: usize,
    /// Print every op applied (`--shp-ops`, the M0 driver).
    pub print_ops: bool,
    /// The ops of the last flushes, as text, when `print_ops` is set.
    pub op_lines: Vec<String>,
}

struct Global(UnsafeCell<Option<View>>);
unsafe impl Sync for Global {}
static VIEW: Global = Global(UnsafeCell::new(None));

/// The view. Main stack only; never hold the reference across an engine call.
#[allow(clippy::mut_from_ref)]
pub fn v() -> &'static mut View {
    unsafe {
        let s = &mut *VIEW.0.get();
        if s.is_none() {
            *s = Some(View { dom: Dom::new(), starts: Vec::new(), applied: 0, print_ops: false, op_lines: Vec::new() });
        }
        s.as_mut().unwrap()
    }
}

/// Apply the ops of the engine calls since the last flush to the DOM.
pub fn flush() {
    let ops: Vec<Op> = engine::take_ops();
    let v = v();
    for op in &ops {
        if v.print_ops {
            v.op_lines.push(format!("  {op}"));
        }
        v.dom.apply(op);
        v.applied += 1;
        match op {
            Op::Sub { block, index, kind, .. } if kind == "task" => v.starts.push((*block, *index)),
            Op::Unsub { block, index } => v.starts.retain(|s| s != &(*block, *index)),
            _ => {}
        }
    }
}

/// The next task node to start (still mounted), if any.
pub fn next_task_start() -> Option<(u32, u32)> {
    let v = v();
    while !v.starts.is_empty() {
        let (b, i) = v.starts.remove(0);
        if v.dom.subs.contains_key(&(b, i)) && engine::live(b) {
            return Some((b, i));
        }
    }
    None
}

pub fn task_starts_pending() -> bool {
    !v().starts.is_empty()
}

/// The render law: None when the DOM equals `View.render` of the model, else (dom, render).
pub fn law() -> Option<(String, String)> {
    flush();
    let want_html = engine::render();
    let v = v();
    let want = v.dom.canon_html(&want_html);
    let got = v.dom.canon(v.dom.root);
    if want == got { None } else { Some((got, want)) }
}

/// The `id` of the nearest element at or around the first node of `block` (a task node's
/// name in the trace), if any.
pub fn nearest_id(block: u32) -> Option<String> {
    let h = engine::first_node(block)?;
    let v = v();
    let mut at = v.dom.node_of(h)?;
    // The block's first node, then its parents: a block's own nodes come first, so its
    // first element names it when it has an id.
    loop {
        if let Some(id) = v.dom.attr(at, "id") {
            return Some(id);
        }
        at = v.dom.nodes[at].parent?;
        if at == v.dom.root {
            return None;
        }
    }
}

/// The live task nodes in document order (their block's first node, then their index):
/// the args of their SUB ops (`expect tasks`).
pub fn task_nodes() -> Vec<String> {
    let v = v();
    let order = v.dom.order();
    let mut list: Vec<(usize, u32, String)> = v
        .dom
        .subs
        .iter()
        .filter(|(_, (kind, _))| kind == "task")
        .map(|(&(b, i), (_, arg))| {
            let pos = engine::first_node(b).and_then(|h| v.dom.node_of(h)).and_then(|n| order.get(&n).copied()).unwrap_or(usize::MAX);
            (pos, i, arg.clone())
        })
        .collect();
    list.sort();
    list.into_iter().map(|x| x.2).collect()
}
