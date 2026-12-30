//! The host's view of the app: the text DOM (`opdom`) the engine's op buffer is applied
//! to, and from milestone M2 the Blitz document of the main window (`blitzview`) beside
//! it; the live subscriptions (and the host timers of `every`, the `frame` clock), the task nodes waiting
//! for their starter, the render law and the names of task nodes. One per process, on
//! the main stack only (the engine's mutating entries are main-stack only too).

use crate::blitzview::Blitz;
use crate::engine::{self, Op};
use crate::opdom::Dom;
use std::cell::UnsafeCell;
use std::collections::HashMap;
use std::time::{Duration, Instant};

pub struct View {
    pub dom: Dom,
    /// Task nodes mounted whose starter has not run yet: (block, index).
    starts: Vec<(u64, u32)>,
    /// Ops applied (cumulative), for the driver's step lines.
    pub applied: usize,
    /// Print every op applied (`--boink-ops`, the M0 driver).
    pub print_ops: bool,
    /// The ops of the last flushes, as text, when `print_ops` is set.
    pub op_lines: Vec<String>,
    /// The Blitz documents, one per window (the window loop and the `--boink-ui` driver; M2,
    /// several windows from M6).
    pub blitz: Option<Blitz>,
    /// Check the render law (`law`); the window loop turns it on with `--boink-check` only.
    pub law_on: bool,
    /// The `every` subscriptions: (block, index) -> (period, next time).
    pub every: HashMap<(u64, u32), (Duration, Instant)>,
    /// The `media` subscriptions (docs/COLOR_SCHEME_DESIGN.md 6.3) and the `status` ones
    /// (`<boink:status>`): (block, index) -> state.
    pub media: HashMap<(u64, u32), Media>,
    /// The order of the next `media` SUB, so that mount values go out in op order.
    media_seq: u64,
    /// The `title` subscriptions (`<boink:title>`) in SUB order: the last one is the main window's
    /// title, and the title before the first one is `title_base`.
    titles: Vec<((u64, u32), String, bool)>,
    title_base: String,
    /// The `frame` subscriptions (docs/ANIMATION_DESIGN.md 8.7) in SUB order.
    pub frame: Vec<Frame>,
    /// The order of the next `frame` SUB (a SUB again after an UNSUB is a new subscription).
    frame_seq: u64,
    /// Frames since the start: a window's drawn frames, or the harness's `advance` steps.
    pub frame_no: u64,
    /// The last frame whose `frame` fires ran (each frame fires them once).
    pub frame_fired: u64,
    /// `frame` fires since the start (the harness's `expect frames`).
    pub frame_fires: u64,
}

/// A `frame` subscription: its (block, index), its place in SUB order and the frame at
/// its mount (it fires first at a later frame).
pub struct Frame {
    pub key: (u64, u32),
    pub seq: u64,
    pub at: u64,
}

/// A `frame` SUB or UNSUB at frame `now`: a SUB goes last in SUB order; an UNSUB stops it
/// at once.
fn frame_op(frame: &mut Vec<Frame>, seq: &mut u64, now: u64, op: &Op) {
    match op {
        Op::Sub { block, index, kind, .. } if kind == "frame" => {
            *seq += 1;
            frame.retain(|f| f.key != (*block, *index));
            frame.push(Frame { key: (*block, *index), seq: *seq, at: now });
        }
        Op::Unsub { block, index } => frame.retain(|f| f.key != (*block, *index)),
        _ => {}
    }
}

/// The `frame` subscriptions that fire at frame `now`, in SUB order: those mounted before it.
pub fn due_frames(frame: &[Frame], now: u64) -> Vec<((u64, u32), u64)> {
    frame.iter().filter(|f| f.at < now).map(|f| (f.key, f.seq)).collect()
}

/// A `media` or `status` subscription: its feature (`status`: `focused` or `visible`), its
/// keywords (the last is the default; `status` has none), the last value sent to it (None
/// until its mount value went out) and its place in op order.
pub struct Media {
    /// `media` or `status`: the kind of its fires.
    pub kind: &'static str,
    pub feature: String,
    pub values: Vec<String>,
    pub sent: Option<String>,
    pub seq: u64,
}

/// A `media` or `status` SUB or UNSUB: a SUB is a new subscription with nothing sent yet, also when
/// the same (block, index) was removed in the same update (no stale value).
fn media_op(media: &mut HashMap<(u64, u32), Media>, seq: &mut u64, op: &Op) {
    match op {
        Op::Sub { block, index, kind, arg } if kind == "media" || kind == "status" => {
            let kind = if kind == "status" { "status" } else { "media" };
            let mut parts = arg.split('\n');
            let feature = parts.next().unwrap_or("").to_string();
            let values: Vec<String> = parts.map(str::to_string).collect();
            *seq += 1;
            media.insert((*block, *index), Media { kind, feature, values, sent: None, seq: *seq });
        }
        Op::Unsub { block, index } => {
            media.remove(&(*block, *index));
        }
        _ => {}
    }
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
            *s = Some(View {
                dom: Dom::new(),
                starts: Vec::new(),
                applied: 0,
                print_ops: false,
                op_lines: Vec::new(),
                blitz: None,
                law_on: true,
                every: HashMap::new(),
                media: HashMap::new(),
                media_seq: 0,
                titles: Vec::new(),
                title_base: String::new(),
                frame: Vec::new(),
                frame_seq: 0,
                frame_no: 0,
                frame_fired: 0,
                frame_fires: 0,
            });
        }
        s.as_mut().unwrap()
    }
}

/// The time spent applying ops to the Blitz documents (ns), for the harness's
/// `BOINK_UI_TIMES` lines (desktop work queue Q5).
pub static APPLY_NS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

/// Apply the ops of the engine calls since the last flush to the DOM (and the Blitz
/// document, in one batch).
pub fn flush() {
    let ops: Vec<Op> = engine::take_ops();
    if ops.is_empty() {
        return;
    }
    let v = v();
    let t = Instant::now();
    if let Some(b) = v.blitz.as_mut() {
        b.apply_all(&ops);
    }
    APPLY_NS.fetch_add(t.elapsed().as_nanos() as u64, std::sync::atomic::Ordering::Relaxed);
    let mut retitle = false;
    // The title that stopped last in this flush keeps its place: the one that starts next takes it.
    let mut title_gone: Option<usize> = None;
    for op in &ops {
        // A HOLE writes nothing: not an op of the dumps or the step lines' counts.
        if matches!(op, Op::Hole { .. }) {
            continue;
        }
        // A lazy each refreshed (WN4): `lazy::pump` sizes its spacers from the record.
        if let Op::Lazy(r) = op {
            if v.blitz.is_some() {
                crate::lazy::record(r);
            }
            continue;
        }
        if v.print_ops {
            v.op_lines.push(format!("  {op}"));
        }
        v.dom.apply(op);
        v.applied += 1;
        media_op(&mut v.media, &mut v.media_seq, op);
        frame_op(&mut v.frame, &mut v.frame_seq, v.frame_no, op);
        match op {
            Op::Sub { block, index, kind, .. } if kind == "task" => v.starts.push((*block, *index)),
            Op::Sub { block, index, kind, arg } if kind == "every" => {
                let period = crate::ui::every_period(arg);
                v.every.insert((*block, *index), (period, Instant::now() + period));
            }
            Op::Sub { block, index, kind, arg } if kind == "title" => {
                if v.titles.is_empty() {
                    v.title_base = v.blitz.as_mut().map(|b| b.main().shell.title()).unwrap_or_default();
                }
                let t = ((*block, *index), arg.clone(), true);
                match title_gone.take() {
                    Some(i) => v.titles[i] = t,
                    None => v.titles.push(t),
                }
                retitle = true;
            }
            Op::Unsub { block, index } => {
                v.starts.retain(|s| s != &(*block, *index));
                v.every.remove(&(*block, *index));
                if let Some(i) = v.titles.iter().position(|t| t.2 && t.0 == (*block, *index)) {
                    v.titles[i].2 = false;
                    title_gone = Some(i);
                    retitle = true;
                }
            }
            _ => {}
        }
    }
    // RT10: the main window shows the last mounted title, else the title it had before the first.
    if retitle {
        v.titles.retain(|t| t.2);
        let t = v.titles.last().map(|t| t.1.clone()).unwrap_or_else(|| v.title_base.clone());
        if let Some(b) = v.blitz.as_mut() {
            b.main().shell.set_title(&t);
        }
    }
    // With no Blitz document (the M0 driver) nothing plays: every leave ends at once
    // (docs/ANIMATION_DESIGN.md 4.2), and the engine's REMOVE ops are applied now.
    if v.blitz.is_none() {
        let gone: Vec<u64> = ops.iter().filter_map(|op| if let Op::Leave { block, .. } = op { Some(*block) } else { None }).collect();
        if !gone.is_empty() {
            for b in gone {
                engine::left(b);
            }
            flush();
        }
    }
}

/// The next task node to start (still mounted), if any.
pub fn next_task_start() -> Option<(u64, u32)> {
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
/// Both DOMs are checked: the text DOM and, when there is one, the Blitz document.
pub fn law() -> Option<(String, String)> {
    flush();
    if !v().law_on || engine::frame_pending() {
        return None;
    }
    let want_html = engine::render();
    let v = v();
    let want = v.dom.canon_html(&want_html);
    let got = v.dom.canon(v.dom.root);
    if want != got {
        return Some((got, want));
    }
    if let Some(b) = v.blitz.as_ref() {
        let got = b.canon();
        if want != got {
            return Some((format!("(blitz) {got}"), want));
        }
    }
    None
}

/// The `id` of the nearest element at or around the first node of `block` (a task node's
/// name in the trace), if any.
pub fn nearest_id(block: u64) -> Option<String> {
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

#[cfg(test)]
mod tests {
    use super::*;

    fn sub(block: u64, arg: &str) -> Op {
        Op::Sub { block, index: 0, kind: "media".into(), arg: arg.into() }
    }

    /// Removed and added again in one update: a new subscription, its mount value not sent.
    #[test]
    fn media_resub_is_fresh() {
        let (mut m, mut seq) = (HashMap::new(), 0);
        media_op(&mut m, &mut seq, &sub(3, "prefers-color-scheme\ndark\nlight"));
        m.get_mut(&(3, 0)).unwrap().sent = Some("dark".into());
        for op in [Op::Unsub { block: 3, index: 0 }, sub(3, "prefers-color-scheme\ndark\nlight"), Op::Unsub { block: 3, index: 0 }, sub(3, "prefers-color-scheme\ndark\nlight")] {
            media_op(&mut m, &mut seq, &op);
        }
        let e = &m[&(3, 0)];
        assert_eq!((e.feature.as_str(), e.values.clone(), e.sent.clone(), e.seq), ("prefers-color-scheme", vec!["dark".to_string(), "light".to_string()], None, 3));
        media_op(&mut m, &mut seq, &Op::Unsub { block: 3, index: 0 });
        assert!(m.is_empty());
    }

    #[test]
    fn status_sub_keeps_its_kind() {
        let (mut m, mut seq) = (HashMap::new(), 0);
        media_op(&mut m, &mut seq, &Op::Sub { block: 1, index: 0, kind: "status".into(), arg: "visible".into() });
        let e = &m[&(1, 0)];
        assert_eq!((e.kind, e.feature.as_str(), e.values.len()), ("status", "visible", 0));
    }

    fn fsub(block: u64) -> Op {
        Op::Sub { block, index: 0, kind: "frame".into(), arg: String::new() }
    }

    /// A9: `frame` subscriptions fire in SUB order, only at a frame after their mount; an
    /// UNSUB stops one at once, and a SUB again is a new one at the end of the order.
    #[test]
    fn frame_order_and_mount_frame() {
        let (mut f, mut seq) = (Vec::new(), 0);
        frame_op(&mut f, &mut seq, 4, &fsub(9));
        frame_op(&mut f, &mut seq, 4, &fsub(2));
        frame_op(&mut f, &mut seq, 4, &sub(5, "prefers-color-scheme\ndark\nlight"));
        assert_eq!(due_frames(&f, 4), vec![], "mounted at this frame: waits for the next");
        assert_eq!(due_frames(&f, 5), vec![((9, 0), 1), ((2, 0), 2)], "SUB order, not block order");
        frame_op(&mut f, &mut seq, 5, &Op::Unsub { block: 9, index: 0 });
        assert_eq!(due_frames(&f, 6), vec![((2, 0), 2)]);
        frame_op(&mut f, &mut seq, 6, &fsub(9));
        frame_op(&mut f, &mut seq, 6, &Op::Unsub { block: 2, index: 0 });
        frame_op(&mut f, &mut seq, 6, &fsub(2));
        assert_eq!(due_frames(&f, 6), vec![]);
        assert_eq!(due_frames(&f, 7), vec![((9, 0), 3), ((2, 0), 4)]);
    }
}
