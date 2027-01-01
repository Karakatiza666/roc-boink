//! What the window loop and the headless Blitz driver share (docs/gpu/blitz-design.md
//! 5.2): the Blitz documents of the windows (in `view`), handing a `UiEvent` of one window
//! to Blitz's `EventDriver` with the router (records only), running what was recorded
//! through the engine, the host timers of `every` subscriptions, the `frame` clock, and painting with
//! `vello_cpu` for screenshots.
//!
//! Several windows (M6): an event belongs to the window it happened in. A handler's
//! `Ctx.focus!` looks in that window first, then in the others (the main one first), and
//! a match in another window raises it (`raise_requests`). The `key` and `window`
//! subscriptions of a block fire for events of the window the block is shown in.

use crate::blitzview::{Blitz, BlitzView};
use crate::engine;
use crate::nav;
use crate::router::{self, Pending, Router};
use crate::view;
use blitz_dom::EventDriver;
use blitz_traits::events::{BlitzImeEvent, UiEvent};
use std::collections::HashMap;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// Create the main window's Blitz document (a viewport of `w` x `h` logical px at
/// `scale`); before `engine::start`, so it gets every op.
pub fn start_blitz(w: u32, h: u32, scale: f32, fonts: crate::fonts::Fonts) {
    view::v().blitz = Some(Blitz::new(w, h, scale, fonts));
}

/// Every window's document.
pub fn all() -> &'static mut Blitz {
    view::v().blitz.as_mut().unwrap_or_else(|| crate::roc::fatal("ui: no Blitz document"))
}

/// The main window's document.
pub fn blitz() -> &'static mut BlitzView {
    all().main()
}

/// Window `k`'s document (None once it closed).
pub fn win(k: usize) -> Option<&'static mut BlitzView> {
    view::v().blitz.as_mut().and_then(|b| b.win(k))
}

/// The window a block is shown in (its first node's), the main one when it has none.
pub fn block_window(b: &Blitz, block: u64) -> usize {
    engine::first_node(block).and_then(|h| b.node_of(h)).map_or(0, |(k, _)| k)
}

/// The live subscriptions of blocks shown in window `k` (all of them with one window).
fn subs_of(k: usize) -> Option<HashMap<(u64, u32), (String, String)>> {
    let v = view::v();
    let b = v.blitz.as_ref()?;
    if b.open().len() <= 1 {
        return None;
    }
    Some(v.dom.subs.iter().filter(|((blk, _), _)| block_window(b, *blk) == k).map(|(a, c)| (*a, c.clone())).collect())
}

/// The scroll of the main window's document (what a history entry keeps).
pub fn scroll_y() -> f64 {
    view::v().blitz.as_mut().and_then(|b| b.win(0)).map_or(0.0, |v| v.doc.viewport_scroll().y)
}

/// The scroll the router's last navigation asks for, and the focus of a new page's first
/// `[autofocus]` (`nav::take_scroll`).
fn after_navigation() {
    let (to, new_page) = nav::take_scroll();
    if let (Some(y), Some(v)) = (to, view::v().blitz.as_mut().and_then(|b| b.win(0))) {
        let mut s = v.doc.viewport_scroll();
        s.y = y;
        v.doc.set_viewport_scroll(s);
        v.mark_dirty();
    }
    if new_page {
        request_focus("[autofocus]".to_string(), false);
    }
}

/// Hand one event of window `k` to Blitz; what the router recorded (no Roc ran). A Tab or a
/// press outside the focused field that composes commits its composition first (IM2,
/// `commit_composition`).
pub fn deliver(k: usize, ev: UiEvent) -> Vec<Pending> {
    crate::controls::event(k, &ev);
    if late_commit(k, &ev) {
        return Vec::new();
    }
    // Back and forward (RT5: Alt+Left, Alt+Right, the mouse buttons 4 and 5), for an app that
    // listens to the router's port.
    if nav::active() {
        if let Some(d) = nav::gesture(&ev) {
            nav::go(d, scroll_y());
            return vec![Pending::Nav];
        }
    }
    let mut out = if leaves_field(k, &ev) { commit_composition(k) } else { Vec::new() };
    out.extend(deliver_one(k, ev));
    out
}

/// IM2b: what IM2 committed at the last blur (window, field, text), while no other key or IME
/// event came after it.
static BLUR_COMMIT: std::sync::Mutex<Option<(usize, blitz_dom::NodeId, String)>> = std::sync::Mutex::new(None);

/// IM2b: event `ev` of window `k` is the late commit of a composition that IM2 already committed
/// at the blur, so it is dropped. On Windows, IMM/TSF can send a composition's result after the
/// focus moved (the field's IME is disabled on blur), and it reaches the field focused by then.
/// Dropped: exactly one `Commit` of the same text, in the same window, at a field other than the
/// one IM2 committed into, before any other key or IME event (a cleared preedit, an IME enable
/// or disable do not count: an IME can send them around its commit). Any other key, paste,
/// preedit or commit ends the wait, so a bare commit with no preedit (dictation, some Linux
/// IMEs) always inserts.
fn late_commit(k: usize, ev: &UiEvent) -> bool {
    let mut held = BLUR_COMMIT.lock().unwrap();
    match ev {
        UiEvent::KeyDown(_) | UiEvent::Paste(_) => *held = None,
        UiEvent::Ime(BlitzImeEvent::Preedit(t, _)) if !t.is_empty() => *held = None,
        UiEvent::Ime(BlitzImeEvent::Commit(t)) => {
            let Some((w, from, text)) = held.take() else { return false };
            // The spec gate's host mutant: the late commit is not dropped.
            if crate::store::mutant("compose-late-commit-kept") {
                return false;
            }
            let at = win(k).and_then(|v| v.doc.get_focussed_node_id());
            return w == k && *t == text && at.is_some_and(|f| f != from);
        }
        _ => {}
    }
    false
}

/// The text of the IME preedit of window `k`'s focused field, while it composes.
fn preedit(k: usize) -> Option<String> {
    let doc = &win(k)?.doc;
    let t = doc.get_node(doc.get_focussed_node_id()?)?.element_data()?.text_input_data()?;
    let r = t.editor.raw_compose().clone()?;
    t.editor.raw_text().get(r).map(str::to_string)
}

/// Event `ev` may take the focus from a field of window `k` that composes (IM2): a Tab key
/// (a key of the composition, `is_composing`, moves nothing), or a press whose target is not
/// in that field.
fn leaves_field(k: usize, ev: &UiEvent) -> bool {
    let tab = |e: &blitz_traits::events::BlitzKeyEvent| !e.is_composing && e.key == keyboard_types::Key::Named(keyboard_types::NamedKey::Tab);
    if !matches!(ev, UiEvent::KeyDown(e) if tab(e)) && !matches!(ev, UiEvent::PointerDown(_)) {
        return false;
    }
    view::flush();
    let Some(v) = win(k) else { return false };
    let Some(f) = v.doc.get_focussed_node_id() else { return false };
    if !v.doc.get_node(f).and_then(|n| n.element_data()).and_then(|e| e.text_input_data()).is_some_and(|t| t.editor.is_composing()) {
        return false;
    }
    let UiEvent::PointerDown(p) = ev else { return true };
    v.resolve();
    let mut at = v.doc.hit(p.page_x(), p.page_y()).map(|h| h.node_id);
    while let Some(n) = at {
        if n == f {
            return false;
        }
        at = v.doc.get_node(n).and_then(|n| n.parent);
    }
    true
}

/// IM2: the composition of window `k`'s focused field ends as Chromium ends it on blur, before
/// the focus leaves the field (a Tab, a press elsewhere, `focus_node`, `blur_node`, `Ctx.focus!`):
/// its preedit is committed as an input method commits it (a cleared preedit and the commit of
/// its text in one pass, `deliver`: the field's `input`, and the `change` its blur then
/// fires), and nothing composing stays painted in it. What the router recorded; nothing when
/// the field does not compose.
pub fn commit_composition(k: usize) -> Vec<Pending> {
    view::flush();
    let Some(text) = preedit(k) else { return Vec::new() };
    // The spec gate's host mutants: the blur does not commit; the commit keeps the preedit.
    if crate::store::mutant("compose-blur-kept") {
        return Vec::new();
    }
    if let Some(f) = win(k).and_then(|v| v.doc.get_focussed_node_id()) {
        *BLUR_COMMIT.lock().unwrap() = Some((k, f, text.clone()));
    }
    let mut out = deliver_one(k, UiEvent::Ime(BlitzImeEvent::Preedit(String::new(), None)));
    out.extend(deliver_one(k, UiEvent::Ime(BlitzImeEvent::Commit(text.clone()))));
    if crate::store::mutant("compose-preedit-kept") {
        out.extend(deliver_one(k, UiEvent::Ime(BlitzImeEvent::Preedit(text, None))));
    }
    out
}

/// One event of window `k` to Blitz (`deliver`).
fn deliver_one(k: usize, ev: UiEvent) -> Vec<Pending> {
    view::flush();
    let own = subs_of(k);
    let v = view::v();
    let subs = own.as_ref().unwrap_or(&v.dom.subs);
    // An open select list takes the keys, and the pointer over it (`select.rs`); a press
    // outside closes it and reaches the page
    let mut closed_by_press = None;
    let (before, pass) = crate::select::intercept(k, &ev, &mut closed_by_press);
    if !pass {
        return before;
    }
    let v = view::v();
    let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { return before };
    let BlitzView { doc, listeners, shell, fields, .. } = b;
    // The focused field's text and selection before a key, a paste or a composition: what a
    // refused edit goes back to (`fields::show`).
    if matches!(ev, UiEvent::KeyDown(_) | UiEvent::Ime(_) | UiEvent::Paste(_)) {
        crate::fields::note_before(doc, fields);
    }
    // The focused field of an IME event, and whether it composed before it.
    let ime = match &ev {
        UiEvent::Ime(e) => doc.get_focussed_node_id().map(|f| {
            let composing = doc.get_node(f).and_then(|n| n.element_data()).and_then(|e| e.text_input_data()).is_some_and(|t| fields.composing(f, t));
            (f, e.clone(), composing)
        }),
        _ => None,
    };
    let mut out = before;
    // A click Blitz makes during a key event is the keyboard's (EV3, `Router::click`).
    crate::pointer::set_key_input(matches!(ev, UiEvent::KeyDown(_) | UiEvent::KeyUp(_)));
    {
        let r = Router::new(k, listeners, subs, &mut out);
        let mut driver = EventDriver::new(doc, r);
        driver.handle_ui_event(ev);
    }
    // A paste the event asked for (Ctrl+V): the clipboard's text, at once.
    for text in shell.take_pastes() {
        let r = Router::new(k, listeners, subs, &mut out);
        EventDriver::new(doc, r).handle_ui_event(UiEvent::Paste(text));
    }
    // Where a composition ends (I5): a cleared preedit is a cancel only when no commit comes
    // in the same pass of the loop (`end_pass`).
    if let Some((f, e, composing)) = ime {
        match e {
            BlitzImeEvent::Preedit(t, _) if t.is_empty() && composing => {
                // The spec gate's host mutant: the held value shows at the clear, before the commit.
                if crate::store::mutant("held-shows-at-clear") {
                    crate::fields::end_pass(doc, fields);
                } else {
                    fields.cleared.insert(f);
                }
            }
            BlitzImeEvent::Preedit(..) => {
                fields.cleared.remove(&f);
            }
            BlitzImeEvent::Commit(_) => {
                fields.cleared.remove(&f);
                fields.committed.insert(f);
            }
            _ => {}
        }
    }
    open_choosers(k);
    crate::select::open_requested(k, closed_by_press);
    if nav::waiting() {
        out.push(Pending::Nav);
    }
    out
}

/// The end of a pass of the event loop (the window's turn, a harness step), after its
/// batches ran: the compositions that ended in it (`fields::end_pass`).
pub fn end_pass() {
    view::flush();
    let Some(all) = view::v().blitz.as_mut() else { return };
    // An open select list follows its select (`select.rs`)
    for k in all.open() {
        let p = crate::select::refresh(k);
        if !p.is_empty() {
            run(k, p, &mut Vec::new());
        }
    }
    let Some(all) = view::v().blitz.as_mut() else { return };
    for k in all.open() {
        if let Some(v) = all.win(k) {
            let BlitzView { doc, fields, .. } = &mut *v;
            if crate::fields::end_pass(doc, fields) {
                v.mark_dirty();
            }
        }
    }
}

/// The file chooser of each file input a click reached (`store::pick`).
fn open_choosers(k: usize) {
    for n in router::take_file_clicks() {
        crate::store::pick(k, n);
    }
}

/// Hand a DOM event at a node of window `k` to Blitz (AccessKit actions); what the
/// router recorded.
pub fn deliver_dom(k: usize, ev: blitz_traits::events::DomEvent) -> Vec<Pending> {
    view::flush();
    let own = subs_of(k);
    let v = view::v();
    let subs = own.as_ref().unwrap_or(&v.dom.subs);
    let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { return Vec::new() };
    let BlitzView { doc, listeners, .. } = b;
    let mut out = Vec::new();
    let r = Router::new(k, listeners, subs, &mut out);
    EventDriver::new(doc, r).handle_dom_event(ev);
    open_choosers(k);
    crate::select::open_requested(k, None);
    if nav::waiting() {
        out.push(Pending::Nav);
    }
    out
}

/// Node `n` of window `k` is `<input type=file>`.
pub fn is_file_input(k: usize, n: blitz_dom::NodeId) -> bool {
    view::flush();
    win(k).is_some_and(|v| router::is_file_input(&v.doc, n))
}

/// The file input that takes a drop at the client point (`x`, `y`) of window `k`.
pub fn file_input_at(k: usize, x: f32, y: f32) -> Option<blitz_dom::NodeId> {
    view::flush();
    let v = win(k)?;
    v.resolve();
    let s = v.doc.viewport_scroll();
    let hit = v.doc.hit(x + s.x as f32, y + s.y as f32).map(|h| h.node_id);
    crate::fileinput::drop_target(&v.doc, hit?)
}

/// An event at element `n` of window `k` that the host makes itself (a picked file's
/// `change`, a drop's `drop`): the handlers of `event` from `n` up to the root, as the router
/// records a bubbling event (none under a leaving block), then the `window` subscriptions of
/// that name.
pub fn element_event(k: usize, n: blitz_dom::NodeId, event: &str, data: &str) -> Vec<Pending> {
    view::flush();
    let own = subs_of(k);
    let v = view::v();
    let subs = own.as_ref().unwrap_or(&v.dom.subs);
    let mut out = Vec::new();
    let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { return out };
    let mut chain = Vec::new();
    let mut at = Some(n);
    while let Some(x) = at {
        chain.push(x);
        at = b.doc.get_node(x).and_then(|node| node.parent);
    }
    let inert = chain.iter().any(|x| b.listeners.get(x).is_some_and(|l| l.iter().any(|(e, ..)| e == crate::blitzview::LEAVING)));
    if !inert {
        // A `|stop` handler is the last (JF4), as in `router::Router::record`.
        'chain: for x in &chain {
            for (e, block, handler, flags) in b.listeners.get(x).map(|l| l.as_slice()).unwrap_or(&[]) {
                if e == event {
                    out.push(Pending::Dispatch { event: event.to_string(), block: *block, handler: *handler, data: data.to_string(), answers: None, at: Some(*x) });
                    if flags & router::STOP != 0 {
                        break 'chain;
                    }
                }
            }
        }
    }
    router::fire_window_subs(subs, &mut out, event, "");
    out
}

/// The file input `n` of window `k` gets the picked files of `lines` (a handle's line each:
/// `ID\tSIZE\tMIME\tNAME`): it shows them, and its `change` gets the first one's line ("" when
/// there is none), as the web's file input.
pub fn picked(k: usize, n: blitz_dom::NodeId, lines: &[String]) -> Vec<Pending> {
    view::flush();
    if let Some(v) = win(k) {
        v.set_files(n, lines);
    }
    element_event(k, n, "change", lines.first().map_or("", String::as_str))
}

/// The picks whose file chooser ended (`store::take_picks`): the file input's `change` with
/// the new handle's line (`ID\tSIZE\tMIME\tNAME`), as the web's file input. A line per event
/// in `log`. True when one ran.
pub fn run_picks(log: &mut Vec<String>) -> bool {
    let mut ran = false;
    for (k, n, data) in crate::store::take_picks() {
        if !is_file_input(k, n) {
            log.push("  picked file: its file input is gone".to_string());
            continue;
        }
        let lines: Vec<String> = Some(data).filter(|d| !d.is_empty()).into_iter().collect();
        let p = picked(k, n, &lines);
        run(k, p, log);
        ran = true;
    }
    ran
}

/// Files dropped from the OS on the file input `n` of window `k`: the first gets a handle
/// (one file, as the web's file input reads one), then the input's `drop` handlers run and
/// its `change` gets the handle's line, as a drop on the web's file input picks the file
/// (docs/BOINK_SPECS.md 6.17).
pub fn drop_files(k: usize, n: blitz_dom::NodeId, paths: &[String], log: &mut Vec<String>) {
    let lines: Vec<String> = paths.first().and_then(|p| crate::store::add_path(p)).into_iter().collect();
    let p = element_event(k, n, "drop", "");
    run(k, p, log);
    if is_file_input(k, n) {
        let p = picked(k, n, &lines);
        run(k, p, log);
    }
}

/// The `window` subscriptions of window `k` for a window-level event (`resize`, `focus`, `blur`).
pub fn window_event(k: usize, name: &str, data: &str) -> Vec<Pending> {
    let own = subs_of(k);
    let v = view::v();
    let mut out = Vec::new();
    router::fire_window_subs(own.as_ref().unwrap_or(&v.dom.subs), &mut out, name, data);
    out
}

/// The `storage` subscriptions of window `k` for the key `arg` (`AREA\tKEY`) that another
/// window or process changed (the watcher of `store.rs`, the spec step `storage-changed`).
pub fn storage_event(k: usize, arg: &str) -> Vec<Pending> {
    let own = subs_of(k);
    let v = view::v();
    let mut out = Vec::new();
    router::fire_storage_subs(own.as_ref().unwrap_or(&v.dom.subs), &mut out, arg);
    out
}

/// The time spent in Roc and the engine for the events `run` dispatched (ns), for the
/// harness's `BOINK_UI_TIMES` lines (desktop work queue Q5).
pub static ENGINE_NS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

/// The window whose event runs now (`Ctx.focus!` looks there first).
static ACTING: AtomicUsize = AtomicUsize::new(0);

/// The events whose handlers, on the field itself, answer the user's edit of it (rule B).
const EDIT_EVENTS: [&str; 6] = ["input", "change", "click", "keydown", "keypress", "keyup"];

/// Run recorded events of window `k` through the engine in order, applying the ops after
/// each; a line per event in `log` (event, data, ops applied). One batch: the events of one
/// user event and all they cause. After it, each field the user edited in it that a handler
/// of its own answered shows the model's value (`fields::show`, rule B).
pub fn run(k: usize, pending: Vec<Pending>, log: &mut Vec<String>) {
    ACTING.store(k, Ordering::Relaxed);
    let mut queue: std::collections::VecDeque<Pending> = pending.into();
    // A focus move a handler asked for (`Ctx.focus!`) dispatches focus events; a bound
    // keeps two handlers that focus each other from running forever.
    let mut moves = 0;
    // The fields edited in the batch, the elements whose own handlers of an edit event ran,
    // the text fields whose undo answer is open.
    let mut edits: Vec<crate::fields::Edit> = Vec::new();
    let mut own: Vec<blitz_dom::NodeId> = Vec::new();
    let mut open: Vec<(usize, blitz_dom::NodeId)> = Vec::new();
    while let Some(p) = queue.pop_front() {
        if let Pending::Edited(e) = p {
            edits.retain(|x| x.node != e.node);
            edits.push(e);
            continue;
        }
        // The router's events wait for `apply_after`, which delivers them (RT5).
        if matches!(p, Pending::Nav) {
            if moves < 16 {
                moves += 1;
                for (i, m) in apply_after(log).into_iter().enumerate() {
                    queue.insert(i, m);
                }
            }
            continue;
        }
        // The writes of an `input` or `change` handler, of the tasks it starts that run at
        // once, and the showing of the model's value after the batch answer the user's edit
        // of the field: they join its undo step (Blitz patch 0056).
        if let Pending::Dispatch { answers: Some((w, n)), .. } = &p {
            if !open.contains(&(*w, *n)) {
                view::flush();
                if !crate::store::mutant("undo-no-begin") {
                    answer(*w, *n, true);
                }
                open.push((*w, *n));
            }
        }
        // G4: a held click whose element a handler of the change removed does not run.
        if let Pending::Dispatch { event, at: Some(at), data, .. } = &p {
            if event == "click" && win(k).is_some_and(|v| v.doc.get_node(*at).is_none_or(|x| !x.flags.is_in_document())) {
                log.push(format!("  click {data:?} (the element is gone)"));
                continue;
            }
        }
        let ops0 = view::v().applied;
        let t = std::time::Instant::now();
        let (line, live) = match &p {
            Pending::Dispatch { event, block, handler, data, .. } => (format!("{event} {data:?}"), engine::dispatch(*block, *handler, data)),
            // The time an `every` gets is not golden.
            Pending::Fire { kind, block, sub, data } if kind == "every" => ("sub every (time)".to_string(), engine::fire(*block, *sub, data)),
            Pending::Fire { kind, block, sub, data } => (format!("sub {kind} {data:?}"), engine::fire(*block, *sub, data)),
            Pending::Edited(_) | Pending::Nav => unreachable!(),
        };
        ENGINE_NS.fetch_add(t.elapsed().as_nanos() as u64, Ordering::Relaxed);
        view::flush();
        crate::tasks::after_dispatch();
        view::flush();
        // A navigation of the router: the page moved, so the scroll and the focus follow (RT5).
        if matches!(&p, Pending::Fire { kind, .. } if kind == "port") {
            after_navigation();
        }
        if let Pending::Dispatch { event, at: Some(at), answers, .. } = &p {
            if live && EDIT_EVENTS.contains(&event.as_str()) {
                own.push(*at);
                // The spec gate's host mutant: a handler around the field answers its edit (rule A).
                if let Some((_, n)) = answers.filter(|_| crate::store::mutant("wrapper-answers")) {
                    own.push(n);
                }
            }
        }
        let ops = view::v().applied - ops0;
        if live {
            log.push(format!("  {line} ({ops} ops)"));
        } else {
            log.push(format!("  {line} (the block is gone)"));
        }
        if moves < 16 {
            let more = apply_after(log);
            moves += 1;
            for (i, m) in more.into_iter().enumerate() {
                queue.insert(i, m);
            }
            // Events Blitz queued while the ops were applied (the focus fixup's) go after
            // those already queued: a browser runs them at its next rendering update.
            let mut late = Vec::new();
            flush_queued_events(&mut late);
            queue.extend(late);
        }
    }
    // The answered edits show the model's value, inside their undo answer (UR1's point 4).
    for e in edits.iter().filter(|e| own.contains(&e.node) && !crate::store::mutant("no-refused-edit-goes")) {
        view::flush();
        let Some(v) = win(k) else { break };
        if v.doc.get_node(e.node).is_none() {
            continue;
        }
        if !open.contains(&(k, e.node)) && v.text_input(e.node).is_some() {
            answer(k, e.node, true);
            open.push((k, e.node));
        }
        let BlitzView { doc, fields, .. } = &mut *v;
        if crate::fields::show(doc, fields, e) {
            v.mark_dirty();
        }
    }
    if !crate::store::mutant("undo-no-end") {
        for (w, n) in open {
            answer(w, n, false);
        }
    }
    // A focus asked for outside an event (a task's write).
    if moves == 0 {
        let mut more = apply_after(log);
        flush_queued_events(&mut more);
        if !more.is_empty() {
            let w = ACTING.load(Ordering::Relaxed);
            run(w, more, log);
        }
    }
}

/// Begin (`begin`) or end the answer to the user's edit of text field `n` of window `k`
/// (Blitz's `TextInputData::begin_answer`): nothing when the handler removed the field.
fn answer(k: usize, n: blitz_dom::NodeId, begin: bool) {
    if let Some(input) = win(k).and_then(|v| v.text_input(n)) {
        if begin { input.begin_answer() } else { input.end_answer() }
    }
}

/// What a close request on a window (the window manager's close button) does.
pub enum Close {
    /// The window's `boink-window` has an `on_close` handler: run it (the model decides;
    /// unmounting the window closes it, unmounting the main one ends the app).
    Handler(Vec<Pending>),
    /// The main window with no handler: the app ends (R17).
    Exit,
    /// A secondary window with no handler stays open while it is mounted.
    Stays,
    /// RT11: the app would end (as `Exit`), and these windows have a mounted `<boink:leave>`: ask
    /// once for each, "Discard unsaved changes?" (`ask_discard`); Discard for every one ends the
    /// app, a Cancel keeps it running.
    Ask(Vec<usize>),
}

/// The windows with a mounted leave guard (`<boink:leave>`, a `leave` subscription of a block
/// shown there), the main one first.
fn guarded() -> Vec<usize> {
    let v = view::v();
    let Some(b) = v.blitz.as_ref() else { return Vec::new() };
    let ws = b.open();
    let one = ws.len() <= 1;
    ws.into_iter().filter(|&w| v.dom.subs.iter().any(|((blk, _), (kind, _))| kind == "leave" && (one || block_window(b, *blk) == w))).collect()
}

/// The app ends: first ask for the windows with a leave guard (RT11).
fn exit_close() -> Close {
    let ws = guarded();
    if ws.is_empty() { Close::Exit } else { Close::Ask(ws) }
}

/// The window manager asks to close window `k`.
pub fn close_request(k: usize) -> Close {
    view::flush();
    let Some(all) = view::v().blitz.as_mut() else { return Close::Exit };
    let el = all.win(k).and_then(|v| v.el);
    let Some((d, n)) = el else { return if k == 0 { exit_close() } else { Close::Stays } };
    let handlers: Vec<Pending> = all
        .win(d)
        .and_then(|v| v.listeners.get(&n))
        .map(|ls| ls.iter().filter(|(e, ..)| e == "close").map(|(e, b, h, _)| Pending::Dispatch { event: e.clone(), block: *b, handler: *h, data: String::new(), answers: None, at: Some(n) }).collect())
        .unwrap_or_default();
    if !handlers.is_empty() {
        Close::Handler(handlers)
    } else if k == 0 {
        exit_close()
    } else {
        static WARNED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
        if !WARNED.swap(true, Ordering::Relaxed) {
            eprintln!("[host] a window was closed by the user, but its boink-window has no on_close: it stays open while it is mounted (Window.on_close)");
        }
        Close::Stays
    }
}

/// The app-level quit (Cmd+Q, the Dock's Quit and logout on macOS; `quit.rs`; the
/// harness's `quit`): the main window's close, whichever window has the focus.
pub fn quit_request() -> Close {
    close_request(0)
}

/// RT11: the question of a guarded window when the app would end. The headless harness and the
/// spec driver never show a dialog: their answer is `harness_answer` (Cancel, unless a spec's
/// `(host dialog discard)` said Discard). A real window asks with the platform's dialog
/// (`rfd::MessageDialog`: the xdg portal's zenity on Linux, native elsewhere); a dialog that could
/// not be shown lets the window close, as the user asked, with one log line.
pub fn ask_discard(k: usize, headless: bool) -> bool {
    if headless {
        return harness_answer();
    }
    let title = win(k).map(|v| v.shell.title()).unwrap_or_default();
    let discard = "Discard".to_string();
    match rfd::MessageDialog::new()
        .set_level(rfd::MessageLevel::Warning)
        .set_title(&title)
        .set_description("Discard unsaved changes?")
        .set_buttons(rfd::MessageButtons::OkCancelCustom(discard.clone(), "Cancel".to_string()))
        .show()
    {
        rfd::MessageDialogResult::Custom(c) => c == discard,
        _ => {
            eprintln!("[host] the window has unsaved changes (<boink:leave>), but no dialog could ask: it closes");
            true
        }
    }
}

/// The harness's answer to the leave question: Cancel (the window stays), or what a spec set
/// (`(host dialog discard)`); and the questions asked (`(host expect asked N)`).
#[cfg(feature = "spec")]
pub static DIALOG_DISCARD: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
#[cfg(feature = "spec")]
pub static DIALOG_ASKED: AtomicUsize = AtomicUsize::new(0);

fn harness_answer() -> bool {
    #[cfg(feature = "spec")]
    DIALOG_ASKED.fetch_add(1, Ordering::Relaxed);
    #[cfg(feature = "spec")]
    return DIALOG_DISCARD.load(Ordering::Relaxed);
    #[cfg(not(feature = "spec"))]
    false
}

// ------------------------------- focus and modals (`Ctx.focus!`, `show_modal!`, `close_modal!`)

/// What a handler asked the host to do once its update is applied (`run`), in the order
/// it asked: move the focus, or show or close a modal dialog.
enum After {
    /// `Ctx.focus!` (false) or `focus_last!` (true)
    Focus(String, bool),
    /// `Ctx.show_modal!` (true) or `close_modal!` (false)
    Modal(String, bool),
    /// `Ctx.scroll_to!` (WN4): "SELECTOR\nk KEY ALIGN" or "SELECTOR\ni INDEX ALIGN"
    Scroll(String),
}

static AFTER: std::sync::Mutex<Vec<After>> = std::sync::Mutex::new(Vec::new());
static RAISE: std::sync::Mutex<Vec<usize>> = std::sync::Mutex::new(Vec::new());

/// `Ctx.focus!` / `focus_last!` (`Host.call!` kind 49): move the focus to the first
/// (last) element matching `sel` once the update that asked is applied (`run`).
pub fn request_focus(sel: String, last: bool) {
    AFTER.lock().unwrap().push(After::Focus(sel, last));
}

/// `Ctx.scroll_to!` (`Host.call!` kind 58, port `boink.scroll`): scroll the first lazy each at or in
/// the first element matching the selector, once the update that asked is applied (`run`).
pub fn request_scroll(text: String) {
    AFTER.lock().unwrap().push(After::Scroll(text));
}

/// MR3: the focus moves and modals a task asked for (a `Ctx.focus!` in a task body: the
/// focus effect boink writes for a form, a `<boink:effect>`) are applied as a handler's are.
/// The task layer runs a task after the event that started it, so no `run` is left to
/// apply them: run the pending requests now. True when there were some.
pub fn run_after(log: &mut Vec<String>) -> bool {
    if AFTER.lock().unwrap().is_empty() || crate::store::mutant("task-focus-waits") {
        return false;
    }
    run(ACTING.load(Ordering::Relaxed), vec![Pending::Nav], log);
    true
}

/// `Ctx.show_modal!` / `close_modal!` (`Host.call!` kind 59, DF6): show the first `dialog`
/// matching `sel` as a modal, or close it, once the update that asked is applied (`run`).
pub fn request_modal(sel: String, show: bool) {
    AFTER.lock().unwrap().push(After::Modal(sel, show));
}

/// The modal dialog steps of `runtime.js` (TC4), on Blitz's dialog (Blitz patch 0064): a
/// show on a dialog that is not modal removes an `open` the view set (no `close` event) and
/// shows it; a close on a dialog that is open or modal sets `open` again when the view
/// removed it, then closes it, so the close always runs.
fn modal_step(doc: &mut blitz_dom::BaseDocument, n: blitz_dom::NodeId, show: bool) {
    use blitz_dom::{QualName, local_name, ns};
    let Some(node) = doc.get_node(n) else { return };
    if !node.data.is_element_with_tag_name(&local_name!("dialog")) {
        return;
    }
    let open = node.attr(local_name!("open")).is_some();
    let name = QualName::new(None, ns!(), local_name!("open"));
    if show {
        if !doc.is_modal(n) {
            if open {
                doc.mutate().clear_attribute(n, name);
            }
            let _ = doc.show_modal(n);
        }
    } else if open || doc.is_modal(n) {
        if !open && !crate::store::mutant("modal-close-guard") {
            doc.mutate().set_attribute(n, name, "");
        }
        doc.close_dialog(n);
    }
}

/// `Window.focus!` (`Host.call!` kind 57): raise the window that shows the first element
/// matching `sel` (a `boink-window` element names its window). False when none matches.
pub fn request_raise(sel: &str) -> bool {
    // No flush: a handler may call it while the engine runs; the documents are as the
    // last flush left them.
    let Some(b) = view::v().blitz.as_ref() else { return false };
    let Ok(list) = b.query_all(sel) else { return false };
    let Some(&(k, n)) = list.first() else { return false };
    RAISE.lock().unwrap().push(b.window_shown(k, n));
    true
}

/// The windows to raise (`Ctx.focus!` into another window, `Window.focus!`).
pub fn raise_requests() -> Vec<usize> {
    std::mem::take(&mut *RAISE.lock().unwrap())
}

/// Give node `n` of window `k` the focus (an AccessKit Focus action); the focus events
/// it dispatched.
pub fn focus_node(k: usize, n: blitz_dom::NodeId) -> Vec<Pending> {
    view::flush();
    if win(k).is_none_or(|b| b.doc.get_focussed_node_id() == Some(n)) {
        return Vec::new();
    }
    let mut out = commit_composition(k);
    let own = subs_of(k);
    let v = view::v();
    let subs = own.as_ref().unwrap_or(&v.dom.subs);
    let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { return out };
    b.focus(n);
    let BlitzView { doc, listeners, .. } = b;
    let r = Router::new(k, listeners, subs, &mut out);
    EventDriver::new(doc, r).flush_pending_events();
    out
}

/// Take the focus from node `n` of window `k` when it has it (the spec step `blur`); the
/// blur events it dispatched. Blitz's `clear_focus` queues blur and focusout.
pub fn blur_node(k: usize, n: blitz_dom::NodeId) -> Vec<Pending> {
    view::flush();
    if win(k).is_none_or(|b| b.doc.get_focussed_node_id() != Some(n)) {
        return Vec::new();
    }
    let mut out = commit_composition(k);
    let own = subs_of(k);
    let v = view::v();
    let subs = own.as_ref().unwrap_or(&v.dom.subs);
    let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { return out };
    b.doc.clear_focus();
    let BlitzView { doc, listeners, .. } = b;
    let r = Router::new(k, listeners, subs, &mut out);
    EventDriver::new(doc, r).flush_pending_events();
    out
}

/// Move the focus and show or close the modal dialogs as asked, and record the events it
/// dispatches (Blitz queues blur, focusout, focus, focusin and a dialog's close on the
/// document; the driver hands them to the router).
fn apply_after(log: &mut Vec<String>) -> Vec<Pending> {
    let reqs: Vec<After> = std::mem::take(&mut *AFTER.lock().unwrap());
    let mut out = Vec::new();
    // The router's events, to the subscriptions of its port (RT5).
    for text in nav::take_events() {
        router::fire_nav_subs(&view::v().dom.subs, &mut out, &text);
    }
    out.extend(unlock_requested());
    let acting = ACTING.load(Ordering::Relaxed);
    for req in reqs {
        let (sel, last, modal) = match req {
            After::Focus(sel, last) => (sel, last, None),
            After::Modal(sel, show) => (sel, false, Some(show)),
            After::Scroll(text) => {
                view::flush();
                crate::lazy::scroll_to(&text);
                continue;
            }
        };
        view::flush();
        let Some(all) = view::v().blitz.as_ref() else { continue };
        let found = match all.query_all(&sel) {
            Ok(list) => {
                // The acting window first, then the others in order.
                let here: Vec<(usize, blitz_dom::NodeId)> = list.iter().copied().filter(|(k, _)| *k == acting).collect();
                let pool = if here.is_empty() { list } else { here };
                if last || crate::store::mutant("focus-picks-last") { pool.last().copied() } else { pool.first().copied() }
            }
            Err(e) => {
                log.push(format!("  {} {sel:?}: {e}", if modal.is_some() { "modal" } else { "focus" }));
                None
            }
        };
        let Some((k, n)) = found else { continue };
        if k != acting {
            RAISE.lock().unwrap().push(k);
        }
        let own = subs_of(k);
        let v = view::v();
        let subs = own.as_ref().unwrap_or(&v.dom.subs);
        let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { continue };
        if let Some(show) = modal {
            modal_step(&mut b.doc, n, show);
            let BlitzView { doc, listeners, .. } = b;
            let r = Router::new(k, listeners, subs, &mut out);
            EventDriver::new(doc, r).flush_pending_events();
            continue;
        }
        if b.doc.get_focussed_node_id() == Some(n) {
            continue;
        }
        out.extend(commit_composition(k));
        let v = view::v();
        let subs = own.as_ref().unwrap_or(&v.dom.subs);
        let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { continue };
        // Refused (no change, no events) when the target is not a focusable area: a
        // disabled control (Blitz patch 0031, HTML's focusing steps). `Ctx.focus!` has no
        // reply, as `focus()` returns nothing on the web.
        b.focus(n);
        let BlitzView { doc, listeners, .. } = b;
        let r = Router::new(k, listeners, subs, &mut out);
        EventDriver::new(doc, r).flush_pending_events();
    }
    out
}

/// Dispatch the events Blitz queued while the ops were applied: the focus fixup's
/// `change`, `blur` and `focusout` for a focused control the update disabled (Blitz patch
/// 0032, run when the mutator is flushed). Without this they would wait for the next
/// input event of that window. Bounded as the focus moves are (`run`).
fn flush_queued_events(out: &mut Vec<Pending>) {
    let Some(all) = view::v().blitz.as_ref() else { return };
    for k in all.open() {
        let own = subs_of(k);
        let v = view::v();
        let subs = own.as_ref().unwrap_or(&v.dom.subs);
        let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { continue };
        if !b.doc.has_pending_events() {
            continue;
        }
        let BlitzView { doc, listeners, .. } = b;
        let r = Router::new(k, listeners, subs, &mut *out);
        EventDriver::new(doc, r).flush_pending_events();
    }
}

/// Run the events Blitz queued on the documents outside an input event: the transition
/// and animation events a `resolve` queues (Blitz patch 0037; desktop work queue Q8), so
/// that an app's `transitionend` or `animationend` handler runs in the next loop turn
/// (the window) or step (the harness). A line per event in `log`. Bounded: at most 16
/// rounds (a handler whose update starts another transition queues more at the next
/// resolve, not in this call).
pub fn run_queued_events(log: &mut Vec<String>) {
    for _ in 0..16 {
        let Some(all) = view::v().blitz.as_ref() else { return };
        let mut any = false;
        for k in all.open() {
            let own = subs_of(k);
            let v = view::v();
            let subs = own.as_ref().unwrap_or(&v.dom.subs);
            let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { continue };
            if !b.doc.has_pending_events() {
                continue;
            }
            let mut out = Vec::new();
            let BlitzView { doc, listeners, .. } = b;
            let r = Router::new(k, listeners, subs, &mut out);
            EventDriver::new(doc, r).flush_pending_events();
            if !out.is_empty() {
                any = true;
                run(k, out, log);
            }
        }
        if !any {
            return;
        }
    }
}

// ---------------------------------------------------------------- leaving blocks

/// End the leaves whose outro ended (`Blitz::finished_leaves`; docs/ANIMATION_DESIGN.md 4.2):
/// the engine frees each block, and its REMOVE ops are applied. A line per block in `log`.
/// Reads the animation state of the last style pass (a frame's, or the harness's `advance`).
/// The number of blocks it freed.
pub fn run_leaves(log: &mut Vec<String>) -> usize {
    view::flush();
    let Some(b) = view::v().blitz.as_mut() else { return 0 };
    let mut n = 0;
    for block in b.finished_leaves() {
        let ops0 = view::v().applied;
        let freed = engine::left(block);
        view::flush();
        if freed {
            n += 1;
            log.push(format!("  outro ended ({} ops)", view::v().applied - ops0));
        }
    }
    n
}

/// When the guard of the first waiting leave ends (the window loop wakes then).
pub fn next_leave_guard() -> Option<Instant> {
    let t = view::v().blitz.as_ref()?.leave_deadline()?;
    Some(Instant::now() + Duration::from_secs_f64((t - crate::anim::now()).max(0.0)))
}

// ---------------------------------------------------------------- media

/// The value of a `media` or `status` subscription now, from its window. `status`: `true` or
/// `false`. `media`: the keyword from the document's viewport, so that Roc reads what CSS
/// reads (docs/COLOR_SCHEME_DESIGN.md 6.3); the default (the last keyword) for a feature the
/// host has no source for, or a keyword not in the list.
fn media_now(m: &view::Media, w: &BlitzView) -> String {
    if m.kind == "status" {
        let on = if m.feature == "focused" { w.focused } else { w.visible };
        return on.to_string();
    }
    let vp = w.doc.viewport();
    let now = match m.feature.as_str() {
        "prefers-color-scheme" => Some(if vp.color_scheme == blitz_traits::shell::ColorScheme::Dark { "dark" } else { "light" }),
        "prefers-reduced-motion" => Some(if vp.reduced_motion { "reduce" } else { "no-preference" }),
        _ => None,
    };
    match now {
        Some(k) if m.values.iter().any(|v| v == k) => k.to_string(),
        _ => m.values.last().cloned().unwrap_or_default(),
    }
}

/// The `media` and `status` fires due now, in op order, each with its window: a mount value for a new
/// subscription, else a change. Only a keyword that differs from the last one sent to
/// that subscription is sent (and noted as sent).
pub fn media_fires() -> Vec<(usize, Pending)> {
    view::flush();
    let v = view::v();
    let Some(b) = v.blitz.as_ref() else { return Vec::new() };
    let mut due: Vec<(u64, usize, (u64, u32), &str, String)> = Vec::new();
    for (&(blk, i), m) in v.media.iter_mut() {
        let k = block_window(b, blk);
        let Some(doc) = b.wins.get(k).and_then(|w| w.as_ref()) else { continue };
        let now = media_now(m, doc);
        if m.sent.as_deref() != Some(now.as_str()) {
            m.sent = Some(now.clone());
            due.push((m.seq, k, (blk, i), m.kind, now));
        }
    }
    due.sort();
    due.into_iter().map(|(_, k, (block, sub), kind, data)| (k, Pending::Fire { kind: kind.into(), block, sub, data })).collect()
}

/// Send the `media` values due now (`media_fires`) and run them, until none is due (a
/// handler may mount more); at most 16 rounds. A line per event in `log`.
pub fn run_media(log: &mut Vec<String>) {
    for _ in 0..16 {
        let fires = media_fires();
        if fires.is_empty() {
            return;
        }
        for (k, p) in fires {
            run(k, vec![p], log);
        }
    }
}

// ---------------------------------------------------------------- frame

/// A frame was drawn (a window) or stepped (the harness's `advance`): the `frame`
/// subscriptions mounted before it may fire once (`run_frames`).
pub fn frame_drawn() {
    view::v().frame_no += 1;
}

/// A `frame` subscription is mounted: the loop runs at the frame rate, and the harness's
/// `expect animating` is true.
pub fn frames_mounted() -> bool {
    view::flush();
    !view::v().frame.is_empty()
}

/// The windows of the mounted `frame` subscriptions (their blocks' windows), as the last
/// flush left them, so that the loop asks for their next frame.
pub fn frame_windows() -> Vec<usize> {
    let v = view::v();
    let Some(b) = v.blitz.as_ref() else { return Vec::new() };
    let mut ks: Vec<usize> = v.frame.iter().map(|f| block_window(b, f.key.0)).collect();
    ks.sort();
    ks.dedup();
    ks
}

/// Fire each `frame` subscription once for the last frame (docs/ANIMATION_DESIGN.md 8.7.5),
/// in SUB order, with the frame time `ms` as text. Only those mounted before that frame
/// fire (one that a fire mounts waits for the next frame); one that an UNSUB stopped, also
/// one in the update of its own fire, does not fire. Nothing when the frame already fired.
pub fn run_frames(ms: &str, log: &mut Vec<String>) {
    view::flush();
    let v = view::v();
    if v.frame_no <= v.frame_fired {
        return;
    }
    v.frame_fired = v.frame_no;
    let now = v.frame_no;
    let due = view::due_frames(&v.frame, now);
    for ((block, sub), seq) in due {
        view::flush();
        let v = view::v();
        if !v.frame.iter().any(|f| f.seq == seq) {
            continue;
        }
        v.frame_fires += 1;
        let k = v.blitz.as_ref().map_or(0, |b| block_window(b, block));
        run(k, vec![Pending::Fire { kind: "frame".into(), block, sub, data: ms.to_string() }], log);
    }
}

/// The host clock (anim.rs) in ms as text, for a window's `frame` fires.
pub fn frame_time() -> String {
    format!("{}", crate::anim::now() * 1000.0)
}

// ---------------------------------------------------------------- every

fn epoch_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// The `every` subscriptions that are due now (each gets the time in ms since the epoch).
pub fn due_timers(now: Instant) -> Vec<Pending> {
    let v = view::v();
    let mut due: Vec<(u64, u32)> = Vec::new();
    for (&k, t) in v.every.iter_mut() {
        if t.1 <= now {
            due.push(k);
            // A late timer skips the periods it missed (setInterval's behaviour).
            t.1 += t.0;
            if t.1 <= now {
                t.1 = now + t.0;
            }
        }
    }
    due.sort();
    let ms = epoch_ms().to_string();
    due.into_iter().map(|(b, i)| Pending::Fire { kind: "every".into(), block: b, sub: i, data: ms.clone() }).collect()
}

/// When the next `every` subscription is due.
pub fn next_timer() -> Option<Instant> {
    view::v().every.values().map(|t| t.1).min()
}

pub fn every_period(arg: &str) -> Duration {
    Duration::from_millis(arg.trim().parse::<u64>().unwrap_or(1000).max(1))
}

// ---------------------------------------------------------------- painting

/// Paint the document with `vello_cpu` into RGBA8 at its viewport size and scale.
pub fn paint_cpu(b: &mut BlitzView) -> (Vec<u8>, u32, u32) {
    use anyrender::render_to_buffer;
    use anyrender_vello_cpu::VelloCpuImageRenderer;
    b.resolve();
    let (w, h) = b.doc.viewport().window_size;
    let scale = b.doc.viewport().scale_f64();
    let base: &mut blitz_dom::BaseDocument = &mut b.doc;
    let buf = render_to_buffer::<VelloCpuImageRenderer, _>(|scene| blitz_paint::paint_scene(scene, base, scale, w, h, 0, 0), w, h);
    (buf, w, h)
}

pub fn write_png(path: &str, buf: &[u8], w: u32, h: u32) -> Result<(), String> {
    if let Some(dir) = std::path::Path::new(path).parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let f = std::fs::File::create(path).map_err(|e| format!("{path}: {e}"))?;
    png_to(std::io::BufWriter::new(f), buf, w, h)
}

pub fn png_to(to: impl std::io::Write, buf: &[u8], w: u32, h: u32) -> Result<(), String> {
    let mut enc = png::Encoder::new(to, w, h);
    enc.set_color(png::ColorType::Rgba);
    enc.set_depth(png::BitDepth::Eight);
    let mut wr = enc.write_header().map_err(|e| e.to_string())?;
    wr.write_image_data(buf).map_err(|e| e.to_string())?;
    wr.finish().map_err(|e| e.to_string())
}

// ---------------------------------------------------------------- pointer events (EV3)

/// A pointer event the host makes itself at element `n` of window `k` (a long press's
/// `contextmenu`, the `pointercancel` of a lost capture, the edges of `lock`): the handlers of
/// `event` from `n` up (only `n`'s when it does not bubble), each with the wire of `ev` in its
/// own box (`pointer::Ev::data`) or `data`, none under a leaving block.
pub fn pointer_at(k: usize, n: blitz_dom::NodeId, event: &str, ev: Option<&crate::pointer::Ev>, data: &str, bubbles: bool) -> Vec<Pending> {
    view::flush();
    let v = view::v();
    let mut out = Vec::new();
    let Some(b) = v.blitz.as_mut().and_then(|b| b.win(k)) else { return out };
    if b.doc.get_node(n).is_none_or(|x| !x.flags.is_in_document()) {
        return out;
    }
    let up = b.doc.node_chain(n);
    if up.iter().any(|x| b.listeners.get(x).is_some_and(|l| l.iter().any(|(e, ..)| e == crate::blitzview::LEAVING))) {
        return out;
    }
    let chain = if bubbles { up } else { vec![n] };
    'chain: for x in &chain {
        for (e, block, handler, flags) in b.listeners.get(x).map(|l| l.as_slice()).unwrap_or(&[]) {
            if e == event {
                let d = match ev {
                    Some(ev) => ev.data(&b.doc, *x, flags & router::SAMPLES != 0),
                    None => data.to_string(),
                };
                out.push(Pending::Dispatch { event: event.to_string(), block: *block, handler: *handler, data: d, answers: None, at: Some(*x) });
                if flags & router::STOP != 0 {
                    break 'chain;
                }
            }
        }
    }
    out
}

/// The moves and wheel turns held in this pass of the loop (`pointer::hold_move`,
/// `hold_wheel`): one `pointermove` per pointer with all its moves as samples, one summed
/// wheel; what each recorded, by window.
pub fn deliver_held() -> Vec<(usize, Vec<Pending>)> {
    let mut out = Vec::new();
    for (k, ev, samples) in crate::pointer::take_held() {
        crate::pointer::set_samples(samples);
        out.push((k, deliver(k, ev)));
    }
    out
}

/// The long presses due at `now` (a finger held 500 ms within 10 px): the `contextmenu` at the
/// element it went down on, kind Touch, no button (its up then clicks nothing).
pub fn long_presses(now: Instant) -> Vec<(usize, Vec<Pending>)> {
    let mut out = Vec::new();
    for (k, n, p) in crate::pointer::long_due(now) {
        let mut ev = crate::pointer::event(&p, 0, 0, false, false);
        ev.p = 0.0;
        out.push((k, pointer_at(k, n, "contextmenu", Some(&ev), "", true)));
    }
    out
}

/// Window `k` lost the OS focus: each pointer it captured gets `pointercancel` at the
/// capturing element (G7), and its pointer lock ends (`lock` false).
pub fn pointer_blur(k: usize) -> Vec<Pending> {
    crate::controls::blur();
    let mut out = Vec::new();
    for (id, n) in crate::pointer::take_captures(k) {
        let ev = crate::pointer::cancel_event(id);
        crate::pointer::end_down(id);
        out.extend(pointer_at(k, n, "pointercancel", Some(&ev), "", true));
    }
    if let Some((w, n)) = crate::pointer::locked().filter(|(w, _)| *w == k) {
        crate::pointer::unlock();
        out.extend(pointer_at(w, n, "lock", None, "false", false));
    }
    out
}

/// The pointer lock of window `k` ends (the window system gave no grab): `lock` false.
pub fn pointer_blur_lock(k: usize) -> Vec<Pending> {
    match crate::pointer::locked().filter(|(w, _)| *w == k) {
        Some((w, n)) => {
            crate::pointer::unlock();
            pointer_at(w, n, "lock", None, "false", false)
        }
        None => Vec::new(),
    }
}

/// `ctx.unlock_pointer!()` after the update that asked (`lock` false to the node that had it).
fn unlock_requested() -> Vec<Pending> {
    match crate::pointer::take_unlock() {
        Some((k, n)) => pointer_at(k, n, "lock", None, "false", false),
        None => Vec::new(),
    }
}
