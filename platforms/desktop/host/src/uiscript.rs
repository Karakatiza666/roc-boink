//! The headless Blitz driver (milestone M2; the start of M3's harness, docs/gpu/
//! blitz-design.md 9.1): the app on a real `blitz-dom` document with no window, driven by
//! synthetic `UiEvent`s through Blitz's `EventDriver` and our router, so the events the
//! app gets are the ones a window would deliver (hit testing, focus, the text editor,
//! IME, checkbox toggling, the synthesised `submit` and `change`).
//!
//! ```text
//! app --shp-ui FILE [--shp-check]
//! ```
//!
//! Lines are tokens as in the task scripts (`script::tokenize`: words, double-quoted
//! strings, `@n` for the nth match). The first line may be `args "..."`. Commands:
//!
//! ```text
//! size W H [SCALE]           the viewport (logical px; default 480 640 1); a `resize`
//! click SEL [@n]             pointer move, down, up at the centre of the element (it must
//!                            be what the hit test finds there, or one of its children)
//! dblclick SEL | hover SEL   two clicks; a pointer move
//! type SEL "text"            click SEL unless it has the focus, then a key press per char
//! key SPEC                   a key press at the focused element: Enter, Backspace, Tab,
//!                            a, shift+Tab, ctrl+a, ...
//! ime enable | disable | preedit "text" [CURSOR] | commit "text"
//! wheel SEL DY               a wheel event over the element (pixels; DY > 0 scrolls down)
//! wait MS                    run the real loop for MS of wall time (timers, `every`)
//! expect text SEL "t" | value SEL "t" | checked SEL true|false | attr SEL NAME "v"
//! expect noattr SEL NAME | count SEL N | focus SEL | nofocus | model "m" | law
//! expect dom "canon" | title "t" | ime on|off | ime-area | visible SEL | hidden SEL
//! screenshot PATH            the document painted with vello_cpu (PNG)
//! ```
//!
//! SEL is a CSS selector (Blitz's `query_selector_all`). Output: `> LINE` per step, an
//! indented line per event the engine got (`event "data" (K ops)`), `FAIL ...` lines, and
//! the exit line. The render law (Blitz DOM and text DOM against `View.render`) is
//! checked after every step. Steps are limited (`MAX_STEPS`, `MAX_SECONDS`). Exit status
//! 1 when anything failed.

use crate::blitzview::BlitzView;
use crate::engine;
use crate::roc;
use crate::router::Pending;
use crate::script::{Tokens, tokenize};
use crate::tasks;
use crate::ui;
use crate::view;
use blitz_dom::NodeId;
use blitz_traits::events::{
    BlitzImeEvent, BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, KeyState, MouseEventButton, MouseEventButtons,
    PointerCoords, PointerDetails, UiEvent,
};
use keyboard_types::{Code, Key, Location, Modifiers};
use std::io::Write;
use std::str::FromStr;
use std::time::{Duration, Instant};

const MAX_STEPS: usize = 10_000;
const MAX_SECONDS: u64 = 120;

struct Run {
    failures: usize,
    out: String,
    log: Vec<String>,
}

fn b() -> &'static mut BlitzView {
    ui::blitz()
}

fn coords(b: &BlitzView, x: f32, y: f32) -> PointerCoords {
    let s = b.doc.viewport_scroll();
    PointerCoords { page_x: x + s.x as f32, page_y: y + s.y as f32, screen_x: x, screen_y: y, client_x: x, client_y: y }
}

fn pointer(b: &BlitzView, x: f32, y: f32, buttons: MouseEventButtons) -> BlitzPointerEvent {
    BlitzPointerEvent {
        id: BlitzPointerId::Mouse,
        is_primary: true,
        coords: coords(b, x, y),
        button: MouseEventButton::Main,
        buttons,
        mods: Modifiers::default(),
        details: PointerDetails::default(),
        element: Default::default(),
        active_pointers: Default::default(),
    }
}

/// A key spec: `Enter`, `a`, `shift+Tab`, `ctrl+a`.
fn parse_key(spec: &str) -> Option<(Key, Code, Modifiers)> {
    let mut mods = Modifiers::empty();
    let parts: Vec<&str> = spec.split('+').collect();
    let (last, pre) = parts.split_last()?;
    for m in pre {
        mods |= match m.to_ascii_lowercase().as_str() {
            "ctrl" | "control" => Modifiers::CONTROL,
            "shift" => Modifiers::SHIFT,
            "alt" => Modifiers::ALT,
            "meta" | "super" => Modifiers::META,
            _ => return None,
        };
    }
    let key = if last.chars().count() == 1 { Key::Character(last.to_string()) } else { Key::from_str(last).ok()? };
    let code = match &key {
        Key::Character(c) => {
            let ch = c.chars().next().unwrap_or(' ');
            if ch.is_ascii_alphabetic() {
                Code::from_str(&format!("Key{}", ch.to_ascii_uppercase())).unwrap_or(Code::Unidentified)
            } else if ch.is_ascii_digit() {
                Code::from_str(&format!("Digit{ch}")).unwrap_or(Code::Unidentified)
            } else if ch == ' ' {
                Code::Space
            } else {
                Code::Unidentified
            }
        }
        Key::Named(n) => Code::from_str(&n.to_string()).unwrap_or(Code::Unidentified),
    };
    Some((key, code, mods))
}

fn key_event(key: Key, code: Code, mods: Modifiers, state: KeyState) -> BlitzKeyEvent {
    let text = match (&key, state) {
        (Key::Character(t), KeyState::Pressed) if !mods.intersects(Modifiers::CONTROL | Modifiers::META | Modifiers::ALT) => Some(smol_str::SmolStr::new(t)),
        _ => None,
    };
    BlitzKeyEvent { key, code, modifiers: mods, location: Location::Standard, is_auto_repeating: false, is_composing: false, state, text }
}

impl Run {
    fn say(&mut self, line: &str) {
        self.out.push_str(line);
        self.out.push('\n');
    }

    fn fail(&mut self, msg: &str) {
        self.failures += 1;
        self.say(&format!("FAIL {msg}"));
        eprintln!("[host] FAIL {msg}");
    }

    /// Hand events to Blitz one at a time, running what each recorded before the next
    /// (as the window loop does between winit events), then settle the tasks.
    fn send(&mut self, events: Vec<UiEvent>) {
        for ev in events {
            b().resolve();
            let pending: Vec<Pending> = ui::deliver(ev);
            ui::run(pending, &mut self.log);
        }
        self.settle();
    }

    fn settle(&mut self) {
        tasks::after_event();
        view::flush();
        for l in std::mem::take(&mut self.log) {
            self.say(&l);
        }
        if let Some(m) = tasks::take_failure() {
            self.fail(&format!("tasks: {m}"));
        }
        for line in engine::check_report() {
            self.say(&format!("  check: {line}"));
        }
        if let Some((got, want)) = view::law() {
            self.fail(&format!("render law: the DOM is {got:?}, the static render is {want:?}"));
        }
    }

    fn pick(&mut self, sel: &str, t: &Tokens) -> Option<NodeId> {
        view::flush();
        match b().query_all(sel) {
            Ok(list) if t.nth < list.len() => Some(list[t.nth]),
            Ok(list) => {
                self.fail(&format!("{} match(es) for {sel}, wanted @{}", list.len(), t.nth));
                None
            }
            Err(e) => {
                self.fail(&e);
                None
            }
        }
    }

    /// The centre of an element (client px), after checking that a pointer there hits it.
    fn centre(&mut self, sel: &str, n: NodeId) -> Option<(f32, f32)> {
        let bv = b();
        bv.resolve();
        let Some(r) = bv.doc.get_client_bounding_rect(n) else {
            self.fail(&format!("{sel} has no box"));
            return None;
        };
        if r.width <= 0.0 || r.height <= 0.0 {
            self.fail(&format!("{sel} has an empty box [{:.1},{:.1} {:.1}x{:.1}]", r.x, r.y, r.width, r.height));
            return None;
        }
        let (x, y) = ((r.x + r.width / 2.0) as f32, (r.y + r.height / 2.0) as f32);
        let c = coords(bv, x, y);
        let hit = bv.doc.hit(c.page_x, c.page_y).map(|h| h.node_id);
        let inside = hit.is_some_and(|h| {
            let mut at = Some(h);
            while let Some(a) = at {
                if a == n {
                    return true;
                }
                at = bv.doc.get_node(a).unwrap().parent;
            }
            false
        });
        if !inside {
            let what = hit.map(|h| describe(bv, h)).unwrap_or_else(|| "nothing".into());
            self.fail(&format!("a pointer at the centre of {sel} ({x:.1},{y:.1}) hits {what}"));
            return None;
        }
        Some((x, y))
    }

    fn click_at(&mut self, x: f32, y: f32) {
        let bv = b();
        let evs = vec![
            UiEvent::PointerMove(pointer(bv, x, y, MouseEventButtons::empty())),
            UiEvent::PointerDown(pointer(bv, x, y, MouseEventButtons::from(MouseEventButton::Main))),
            UiEvent::PointerUp(pointer(bv, x, y, MouseEventButtons::empty())),
        ];
        self.send(evs);
    }

    fn key(&mut self, key: Key, code: Code, mods: Modifiers) {
        let evs = vec![UiEvent::KeyDown(key_event(key.clone(), code, mods, KeyState::Pressed)), UiEvent::KeyUp(key_event(key, code, mods, KeyState::Released))];
        self.send(evs);
    }

    fn step(&mut self, t: &Tokens) {
        let w = &t.w;
        let cmd = w[0].as_str();
        match (cmd, w.len()) {
            ("args", 2) => {}
            ("size", 3) | ("size", 4) => {
                let (Ok(x), Ok(y)) = (w[1].parse::<f32>(), w[2].parse::<f32>()) else { return self.fail("usage: size W H [SCALE]") };
                let s = w.get(3).and_then(|s| s.parse::<f32>().ok()).unwrap_or(1.0);
                b().set_viewport((x * s) as u32, (y * s) as u32, s);
                // As the window does on a resize: the `window` subscriptions to `resize`.
                let p = ui::window_event("resize", "");
                ui::run(p, &mut self.log);
                self.settle();
            }
            ("click", 2) | ("dblclick", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let Some((x, y)) = self.centre(&w[1], n) else { return };
                self.click_at(x, y);
                if cmd == "dblclick" {
                    self.click_at(x, y);
                }
            }
            ("hover", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let Some((x, y)) = self.centre(&w[1], n) else { return };
                let ev = UiEvent::PointerMove(pointer(b(), x, y, MouseEventButtons::empty()));
                self.send(vec![ev]);
            }
            ("type", 3) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                if b().doc.get_focussed_node_id() != Some(n) {
                    let Some((x, y)) = self.centre(&w[1], n) else { return };
                    self.click_at(x, y);
                }
                if b().doc.get_focussed_node_id() != Some(n) {
                    return self.fail(&format!("{} did not take the focus", w[1]));
                }
                for c in w[2].chars() {
                    let s = c.to_string();
                    let (key, code, _) = parse_key(&s).unwrap_or((Key::Character(s.clone()), Code::Unidentified, Modifiers::empty()));
                    self.key(key, code, Modifiers::empty());
                }
            }
            ("key", 2) => match parse_key(&w[1]) {
                Some((key, code, mods)) => self.key(key, code, mods),
                None => self.fail(&format!("not a key: {}", w[1])),
            },
            ("ime", _) => {
                let ev = match (w.get(1).map(String::as_str), w.len()) {
                    (Some("enable"), 2) => BlitzImeEvent::Enabled,
                    (Some("disable"), 2) => BlitzImeEvent::Disabled,
                    (Some("commit"), 3) => BlitzImeEvent::Commit(w[2].clone()),
                    (Some("preedit"), 3) | (Some("preedit"), 4) => {
                        let c = w.get(3).and_then(|c| c.parse::<usize>().ok()).unwrap_or(w[2].len());
                        BlitzImeEvent::Preedit(w[2].clone(), Some((c, c)))
                    }
                    _ => return self.fail("usage: ime enable | disable | preedit \"text\" [CURSOR] | commit \"text\""),
                };
                self.send(vec![UiEvent::Ime(ev)]);
            }
            ("wheel", 3) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let Ok(dy) = w[2].parse::<f64>() else { return self.fail("usage: wheel SEL DY") };
                let Some((x, y)) = self.centre(&w[1], n) else { return };
                let bv = b();
                let ev = BlitzWheelEvent {
                    // winit's sign: a positive delta moves the content down (scrolls up).
                    delta: BlitzWheelDelta::Pixels(0.0, -dy),
                    phase: Default::default(),
                    source: Default::default(),
                    coords: coords(bv, x, y),
                    buttons: MouseEventButtons::empty(),
                    mods: Modifiers::default(),
                    element: Default::default(),
                };
                self.send(vec![UiEvent::PointerMove(pointer(bv, x, y, MouseEventButtons::empty())), UiEvent::Wheel(ev)]);
            }
            ("wait", 2) => {
                let Ok(ms) = w[1].parse::<u64>() else { return self.fail("usage: wait MS") };
                let until = Instant::now() + Duration::from_millis(ms);
                loop {
                    let now = Instant::now();
                    let due = ui::due_timers(now);
                    ui::run(due, &mut self.log);
                    tasks::real_turn(0);
                    view::flush();
                    if now >= until {
                        break;
                    }
                    let next = ui::next_timer().unwrap_or(until).min(until);
                    let mut ns = next.saturating_duration_since(Instant::now()).as_nanos() as u64;
                    if let Some(bound) = tasks::wait_bound() {
                        ns = ns.min(bound);
                    }
                    tasks::real_turn(ns.min(50_000_000));
                }
                self.settle();
            }
            ("screenshot", 2) => {
                let (buf, pw, ph) = ui::paint_cpu(b());
                match ui::write_png(&w[1], &buf, pw, ph) {
                    Ok(()) => eprintln!("[host] screenshot {} ({pw}x{ph})", w[1]),
                    Err(e) => self.fail(&format!("screenshot: {e}")),
                }
            }
            ("expect", _) => self.expect(t),
            _ => self.fail(&format!("unknown step {:?}", w.join(" "))),
        }
    }

    fn expect(&mut self, t: &Tokens) {
        let w = &t.w[1..];
        if w.is_empty() {
            return self.fail("expect what?");
        }
        match (w[0].as_str(), w.len()) {
            ("text", 3) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let got = b().text_content(n);
                if got != w[2] {
                    self.fail(&format!("text of {}: {got:?}, expected {:?}", w[1], w[2]));
                }
            }
            ("value", 3) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let got = crate::router::value_of(b().base(), n);
                if got != w[2] {
                    self.fail(&format!("value of {}: {got:?}, expected {:?}", w[1], w[2]));
                }
            }
            ("checked", 3) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let got = b().get(n).element_data().and_then(|e| e.checkbox_input_checked());
                if got.map(|g| g.to_string()).as_deref() != Some(w[2].as_str()) {
                    self.fail(&format!("checked of {}: {got:?}, expected {}", w[1], w[2]));
                }
            }
            ("attr", 4) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let got = b().attr(n, &w[2]);
                if got.as_deref() != Some(w[3].as_str()) {
                    self.fail(&format!("attribute {} of {}: {got:?}, expected {:?}", w[2], w[1], w[3]));
                }
            }
            ("noattr", 3) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                if let Some(v) = b().attr(n, &w[2]) {
                    self.fail(&format!("{} of {} is {v:?}, expected none", w[2], w[1]));
                }
            }
            ("count", 3) => {
                view::flush();
                let got = b().query_all(&w[1]).map(|l| l.len()).unwrap_or(usize::MAX);
                if w[2].parse::<usize>().ok() != Some(got) {
                    self.fail(&format!("count of {}: {got}, expected {}", w[1], w[2]));
                }
            }
            ("focus", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let f = b().doc.get_focussed_node_id();
                if f != Some(n) {
                    let what = f.map(|f| describe(b(), f)).unwrap_or_else(|| "nothing".into());
                    self.fail(&format!("the focus is on {what}, expected {}", w[1]));
                }
            }
            ("nofocus", 1) => {
                if let Some(f) = b().doc.get_focussed_node_id() {
                    let what = describe(b(), f);
                    self.fail(&format!("the focus is on {what}, expected none"));
                }
            }
            ("hidden", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let bv = b();
                bv.resolve();
                if let Some(r) = bv.doc.get_client_bounding_rect(n).filter(|r| r.width > 0.0 && r.height > 0.0) {
                    self.fail(&format!("{} has a box [{:.1},{:.1} {:.1}x{:.1}], expected none", w[1], r.x, r.y, r.width, r.height));
                }
            }
            ("visible", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let _ = self.centre(&w[1], n);
            }
            ("model", 2) => {
                let got = engine::inspect();
                if got != w[1] {
                    self.fail(&format!("model: {got:?}, expected {:?}", w[1]));
                }
            }
            ("dom", 2) => {
                view::flush();
                let got = b().canon();
                if got != w[1] {
                    self.fail(&format!("dom: {got:?}, expected {:?}", w[1]));
                }
            }
            ("law", 1) => {
                if let Some((got, want)) = view::law() {
                    self.fail(&format!("render law: the DOM is {got:?}, the static render is {want:?}"));
                }
            }
            ("title", 2) => {
                let got = b().shell.state().title;
                if got.as_deref() != Some(w[1].as_str()) {
                    self.fail(&format!("title: {got:?}, expected {:?}", w[1]));
                }
            }
            ("ime", 2) => {
                let on = b().shell.state().ime_enabled;
                if (w[1] == "on") != on {
                    self.fail(&format!("IME enabled: {on}, expected {}", w[1]));
                }
            }
            ("ime-area", 1) => match b().shell.state().ime_area {
                Some((_, _, w, h)) if w > 0.0 && h > 0.0 => {}
                other => self.fail(&format!("IME cursor area: {other:?}, expected a non-empty area")),
            },
            _ => self.fail(&format!("unknown expectation {:?}", w.join(" "))),
        }
    }
}

/// `tag#id.class` of a node, for messages.
fn describe(bv: &BlitzView, n: NodeId) -> String {
    let Some(tag) = bv.tag(n) else { return "#text".into() };
    let mut s = tag;
    if let Some(id) = bv.attr(n, "id") {
        s.push_str(&format!("#{id}"));
    }
    if let Some(cl) = bv.attr(n, "class") {
        for c in cl.split_whitespace().take(3) {
            s.push_str(&format!(".{c}"));
        }
    }
    s
}

/// Run `path` on the linked app with a Blitz document and no window.
pub fn run(path: &str, check: bool) -> i32 {
    let src = match std::fs::read_to_string(path) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("[host] cannot read the script {path}: {e}");
            return 2;
        }
    };
    let flags = src.lines().next().and_then(tokenize).filter(|t| t.w.len() == 2 && t.w[0] == "args").map(|t| t.w[1].clone()).unwrap_or_default();
    let mut stdout = std::io::stdout().lock();
    engine::init(check);
    ui::start_blitz(480, 640, 1.0);
    engine::start(&flags);
    tasks::enable_real_with(crate::completion::Waker::headless());
    let mut r = Run { failures: 0, out: String::new(), log: Vec::new() };
    r.say("> start");
    r.settle();
    let deadline = Instant::now() + Duration::from_secs(MAX_SECONDS);
    let mut n = 0;
    for line in src.lines() {
        let Some(t) = tokenize(line) else {
            r.fail(&format!("syntax error: {line}"));
            break;
        };
        if t.w.is_empty() {
            continue;
        }
        n += 1;
        if n > MAX_STEPS || Instant::now() > deadline {
            r.fail(&format!("the script is over its limit ({MAX_STEPS} steps, {MAX_SECONDS} s)"));
            break;
        }
        r.say(&format!("> {}", line.trim()));
        r.step(&t);
        let _ = stdout.write_all(std::mem::take(&mut r.out).as_bytes());
        let _ = stdout.flush();
    }
    let mut failures = r.failures;
    if !tasks::shutdown() {
        r.say("FAIL tasks left at exit");
        failures += 1;
    }
    let blocks = engine::live_blocks();
    engine::unmount();
    view::flush();
    let left = b().canon();
    if !left.is_empty() {
        r.say(&format!("FAIL nodes left in <body> after unmount: {left:?}"));
        failures += 1;
    }
    view::v().blitz = None;
    engine::deinit();
    tasks::deinit();
    let live = roc::live();
    r.say(&format!("> exit: blocks {blocks}, live Roc allocations after deinit {live}"));
    if live != 0 {
        r.say(&format!("FAIL live Roc allocations at exit: {live}"));
        failures += 1;
    }
    if roc::EXPECTS_FAILED.load(std::sync::atomic::Ordering::Relaxed) > 0 {
        failures += 1;
    }
    let _ = stdout.write_all(r.out.as_bytes());
    let _ = stdout.flush();
    if failures > 0 { 1 } else { 0 }
}
