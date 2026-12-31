//! The headless test harness (milestone M3, docs/gpu/blitz-design.md 9.1; started in M2):
//! the app on a real `blitz-dom` document with no window, driven by synthetic `UiEvent`s
//! through Blitz's `EventDriver` and our router, so the events the app gets are the ones a
//! window would deliver (hit testing, focus, the text editor, IME, checkbox toggling,
//! `submit` and `change` from our Blitz patches). Deterministic: the bundled font only
//! (`fonts.rs`, system fonts off), scale 1 and a 480x640 viewport unless the script says
//! otherwise, `vello_cpu` for pixels.
//!
//! ```text
//! app --boink-ui FILE [--boink-check]
//! ```
//!
//! Lines are tokens as in the task scripts (`script::tokenize`: words, double-quoted
//! strings, `@n` for the nth match, `# ` comments). The first line may be `args "..."`.
//! A line `web: STEP` is a step of the web runner only (tests/parity): the harness skips it.
//!
//! ```text
//! size W H [SCALE] | resize W H [SCALE]   the viewport (logical px, default 480 640 1); the
//!                            app's `window` subscriptions get `resize`
//! click SEL [@n]             pointer move, down, up at the centre of the element (it must
//!                            be what the hit test finds there, or one of its children)
//! dblclick SEL | hover SEL   two clicks; a pointer move
//! pointer SEL FX FY          pointer down and up at a point of the element's box (FX, FY:
//!                            fractions of its width and height; no hit check) (M5)
//! drag SEL FX FY TX TY       pointer down at (FX, FY) of the box, four moves to (TX, TY) of
//!                            the same box (fractions, may be outside 0..1), up (M5)
//! toggle SEL                 a click on a checkbox or radio button (its state must flip)
//! focus SEL                  a click unless SEL has the focus; then SEL must have it
//! type SEL "text"            focus SEL, then a key press per character at the caret
//! submit SEL                 focus SEL, then Enter
//! key SPEC [N]               N key presses (default 1) at the focused element: Enter,
//!                            Backspace, Tab, ArrowLeft, a, Space, shift+Tab, ctrl+a, ...
//! keydown SPEC | keyup SPEC  only the key's down or up event, at the focused element (the
//!                            focus may move in between: patch 0009's Space activation)
//! scheme light|dark          the system colour scheme (`prefers-color-scheme`); `media`
//!                            subscriptions get it as a window does (`sub media "dark"`)
//! paste "text"               a paste into the focused field (Blitz's `UiEvent::Paste`)
//! ime enable | disable | preedit "text" [CURSOR] | commit "text"
//! ime clear-commit "text"    a cleared preedit and the commit of "text" in one pass of the
//!                            loop, as Linux input methods send them (behavior I5)
//! wheel SEL DY | scroll SEL DY   a wheel event over the element (px; DY > 0 scrolls down)
//! moves SEL FX FY [FX FY]...  mouse moves held in one pass of the loop: one `pointermove`
//!                            with all of them as its samples (EV3)
//! wheels SEL DY [DY]...      wheel turns in one pass: one `wheel` with their sum (EV3)
//! pinch SEL DELTA            a trackpad pinch: a `wheel` with `zoom` (EV3)
//! raw-motion DX DY           the mouse's raw motion under the pointer lock (EV3)
//! pen SEL P TX TY TW         a pen pressed and lifted with that pressure, tilt, twist (EV3)
//! wait MS                    run the real loop for MS of wall time (timers, `every`, tasks),
//!                            then move the animation clock by MS as `advance` does
//! advance MS                 move the virtual animation clock by MS (it starts at 0 and
//!                            moves only with `advance` and `wait`; Q8), fire each `frame`
//!                            subscription once with the virtual time in ms (A9; in SUB
//!                            order; `advance 0` is a frame at the same time), resolve every
//!                            document (CSS transitions and animations move), then run the
//!                            transition and animation events that queued (`transitionend`...)
//! motion reduce|no-preference   the user's motion preference (`prefers-reduced-motion`;
//!                            `media` subscriptions get it too)
//!                            (Blitz's own animations on real time, a smooth scroll: the
//!                            harness waits for their end after the step that started them;
//!                            `finish_blitz_animations`, Q8c)
//! bench wheel SEL DY N       N wheel frames over SEL (events and ops, resolve, a vello_cpu
//!                            paint each); times to stderr as `[bench]` lines (M5)
//! until MS expect ...        run the loop until the expectation holds, at most MS; the
//!                            animation clock moves with the loop's wall time (Q8c); while
//!                            a `frame` subscription is mounted, in frames of 16 ms (A9)
//! screenshot PATH            the document painted with vello_cpu (PNG)
//! dump rects                 print the rect dump (no check; for writing tests)
//! expect text SEL "t" | texts SEL "t"... | value SEL "t" | checked SEL true|false
//! expect entry SEL "t"       "t" is one entry of the element's ", "-joined text (a log)
//! expect attr SEL NAME "v" | noattr SEL NAME | count SEL N | focus SEL | nofocus
//! expect ns SEL html|svg|math   the element's namespace (Q0: parts cloned into an `svg`)
//! expect model "m" | model-has "part" | law | dom "canon" | title "t" | ime on|off
//! expect ime-area | visible SEL | hidden SEL | css SEL PROP "value"
//! expect animating true|false   a document has a running transition or animation (it
//!                            needs frames; Blitz's `is_animating`), after a resolve, or a
//!                            leaving block waits for the end of its outro (A4), or a
//!                            `frame` subscription is mounted (A9)
//! expect animations SEL N [subtree]   N relevant transitions and animations of SEL
//!                            (pending, running, paused, or finished with a forwards fill;
//!                            with `subtree` also its pseudo-elements' and descendants'):
//!                            Blitz's `get_animations`, as `getAnimations({ subtree })`
//! expect selection SEL A B   the field's selection (characters; A = B: the caret)
//! expect composing SEL true|false   the field has an IME preedit (spec host only, IM2)
//! expect rect SEL X Y W H    the element's border box (client px, to 0.5 px)
//! expect scroll SEL|viewport X Y   the scroll offset (px, to 0.5 px)
//! expect rects FILE          the rect golden FILE (next to the script; goldens.rs)
//! expect refused URL        the asset provider refused URL (not embedded; never fetched)
//! expect clipboard "t" | running N | conns N   the task layer's (M4); `clipboard "t"`
//!                            sets the in-memory clipboard Ctrl+V pastes from
//! expect ime-purpose password|normal   the purpose Blitz gave the input method
//! expect a11y-value SEL ROLE "v"   the accessibility node's role (AccessKit's name) and value
//! expect a11y-lacks "t"      no node of the accessibility tree has "t" in its value or label
//! expect numeric SEL VALUE MIN MAX   the accessibility node's numbers (`none` without one)
//! expect pixels FILE [TOL] [PERMILLE]   the pixel golden FILE (PNG; goldens.rs)
//! expect ink SEL MIN [MAX]   MIN to MAX pixels (device px, vello_cpu) of the element's
//!                            content box differ by more than 32 from the box's most common
//!                            colour, its background (a placeholder painted, patch 0004)
//! close [SEL]                the window manager's close of the window SEL shows (a
//!                            `boink-window` element names its window; default: the main
//!                            one): its `on_close` runs; without one the main window ends
//!                            the app (`exit` line) and another window stays (M6)
//! quit                       the app-level quit (Cmd+Q on macOS): the main window's
//!                            close, whichever window is current (M7)
//! repeat N LINE...           the rest of the line N times (at most 5000; perf pass, E8);
//!                            prints `repeated N times` instead of the iterations' events
//! mark NAME                  note the engine's counters (`engine::stats`: live templates,
//!                            switch compiles and probes, unused entries, engine heap bytes)
//!                            and the live Roc allocations
//! exit-heap MAX              at exit, after the engine's deinit, at most MAX bytes of its
//!                            heap may be left (perf pass, E8); default 0, so every script
//!                            checks that the engine frees all it allocated
//! expect delta NAME FIELD MIN MAX   FIELD (tmpls, compiles, probes, unused, heap, calls:
//!                            hole and keys calls, roc) grew by MIN to MAX since `mark NAME`
//!                            (values on stderr, `[stats]`)
//! labels                     print the "all" report of the live templates (WRITES 3.2,
//!                            `boink_engine_stats`): `labels: holes H, reading all A;
//!                            handlers and subscriptions N, writing all W`
//! allocs NAME                the allocation gate (docs/TEMPLATES_DESIGN.md 12.3): Roc's
//!                            allocation calls and requested bytes of the last update of
//!                            the step before must be within the limits of key
//!                            `[TAG/]SCRIPT.NAME` in the limits file (SCRIPT: the script's
//!                            path from the file's directory, no `.txt`; TAG:
//!                            `BOINK_ALLOC_TAG`, the flavor). The file is `BOINK_ALLOC_LIMITS`,
//!                            else the nearest `alloc_limits.txt` at or above the script's
//!                            directory (tests/blitz/alloc_limits.txt). Over a limit, no
//!                            line or no update in that step fails. `ALLOC_RECORD=1` checks
//!                            nothing and prints `alloc-limit KEY CALLS BYTES` to stderr
//! dev save | dev error "t"  dev mode (`BOINK_DEV_STATE` set, dev.rs): write the model file
//!                            (level 3, `roc_keep_save`) and the state file as SIGTERM does; write the error file as a failed build does
//!                            ("" empties it). A SIGTERM (or the quit file, dev.rs) ends the script after the step
//!                            running then (a `wait` stops at once), with the state written
//! expect subs N              N subscriptions are live (the web's `app.subs()`)
//! expect calls N             N hole and keys calls in the last update (`STAT_CALLS`; the
//!                            web's `app.stats.calls`)
//! expect frames N            N `frame` fires since the start (A9)
//! expect keyframes N         N built-in animation specs are registered, one per spec text
//!                            (docs/ANIMATION_DESIGN.md 8.5; the web's `app.keyframes()`)
//! expect windows N           N windows are open (M6)
//! expect title SEL "t"       the title of the window SEL shows (M6)
//! expect winsize SEL W H     the size of the window SEL shows (logical px) (M6)
//! ```
//!
//! Several windows (M6): each has its own document. A selector is looked up in every
//! open window, the main one first; the window of the element found becomes the current
//! one, and the steps without a selector (`key`, `paste`, `ime`, `size`, `scheme`,
//! `screenshot`, `dump rects`, `expect rects|pixels|focus|nofocus|ime`) go to it.
//!
//! SEL is a CSS selector (Blitz's `query_selector_all`). Output: `> LINE` per step, an
//! indented line per event the engine got (`event "data" (K ops)`), `FAIL ...` lines, and
//! the exit line. `BOINK_UI_TRACE=FILE` writes the canonical DOM and the hole calls after
//! each step to FILE (the sets test). The render law (Blitz DOM and text DOM against `View.render`) is
//! checked after every step. Steps are limited (`MAX_STEPS`, `MAX_SECONDS`). Exit status
//! 1 when anything failed. `BOINK_BLESS=1` writes the rect and pixel goldens instead of
//! comparing them. `BOINK_UI_TIMES=1` (desktop work queue Q5, `tests/blitz/perf/q5.sh`)
//! prints a `[time]` line per step on stderr (Roc and the engine, op apply, resolve with
//! Blitz's counters, a paint into a recording scene, the AccessKit tree) and turns the
//! render law off.

use crate::blitzview::BlitzView;
use crate::engine;
use crate::roc;
use crate::router::Pending;
use crate::script::{Tokens, tokenize};
use crate::tasks;
use crate::ui;
use crate::view;
use blitz_dom::NodeId;
use blitz_traits::shell::ColorScheme;
use std::collections::HashMap;
use blitz_traits::events::{
    BlitzImeEvent, BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, BlitzWheelDelta, BlitzWheelEvent, KeyState, MouseEventButton, MouseEventButtons,
    PointerCoords, PointerDetails, UiEvent,
};
use keyboard_types::{Code, Key, Location, Modifiers};
use std::io::Write;
use std::str::FromStr;
use std::time::{Duration, Instant};

/// The spec driver (`--boink-spec`, docs/BOINK_SPECS.md 6.2): test-only, cargo feature `spec`.
#[cfg(feature = "spec")]
#[path = "specsteps.rs"]
mod spec;
#[cfg(feature = "spec")]
pub use spec::run as run_spec;

const MAX_STEPS: usize = 10_000;
const MAX_SECONDS: u64 = 120;
/// The longest the harness waits for one of Blitz's animations on real time (a smooth
/// scroll: 300 ms; `finish_blitz_animations`).
const BLITZ_ANIM_MS: u64 = 2000;

struct Run {
    /// `exit-heap MAX`: the engine's heap after its deinit, checked at exit (default 0).
    exit_heap: Option<u64>,
    /// `mark NAME`: the engine's counters and the live Roc allocations then (E8).
    marks: HashMap<String, (engine::Stats, isize)>,
    failures: usize,
    out: String,
    log: Vec<String>,
    /// The script's directory (golden paths are relative to it).
    dir: std::path::PathBuf,
    /// `BOINK_BLESS=1`: write goldens instead of comparing.
    bless: bool,
    /// The main window's element was unmounted (reported once).
    main_gone: bool,
    /// The engine's update count at the start of the last step that is not `allocs`.
    updates0: u64,
    /// The script's path (the allocation gate's keys).
    script: std::path::PathBuf,
    /// The allocation limits file (read at the first `allocs` line).
    limits: Option<Result<AllocLimits, String>>,
}

/// The allocation limits file of the harness (`allocs NAME`): `KEY CALLS BYTES` lines,
/// `#` comments.
struct AllocLimits {
    path: std::path::PathBuf,
    /// The script's key prefix: `[TAG/]SCRIPT`.
    prefix: String,
    lines: HashMap<String, (u64, u64)>,
}

impl AllocLimits {
    fn load(script: &std::path::Path) -> Result<AllocLimits, String> {
        let script = std::fs::canonicalize(script).map_err(|e| format!("allocs: {}: {e}", script.display()))?;
        let path = match std::env::var_os("BOINK_ALLOC_LIMITS").filter(|v| !v.is_empty()) {
            Some(p) => std::path::PathBuf::from(p),
            None => script.ancestors().skip(1).map(|d| d.join("alloc_limits.txt")).find(|p| p.is_file()).ok_or("allocs: no alloc_limits.txt at or above the script's directory (BOINK_ALLOC_LIMITS names one)")?,
        };
        let text = std::fs::read_to_string(&path).map_err(|e| format!("allocs: {}: {e}", path.display()))?;
        let mut lines = HashMap::new();
        for (i, l) in text.lines().enumerate() {
            let l = l.split('#').next().unwrap_or("").trim();
            if l.is_empty() {
                continue;
            }
            let w: Vec<&str> = l.split_whitespace().collect();
            match (w.len(), w.get(1).and_then(|v| v.parse::<u64>().ok()), w.get(2).and_then(|v| v.parse::<u64>().ok())) {
                (3, Some(c), Some(b)) => {
                    lines.insert(w[0].to_string(), (c, b));
                }
                _ => return Err(format!("allocs: {} line {}: expected `KEY CALLS BYTES`", path.display(), i + 1)),
            }
        }
        let base = std::fs::canonicalize(&path).ok().and_then(|p| p.parent().map(|d| d.to_path_buf())).unwrap_or_default();
        let rel = script.strip_prefix(&base).unwrap_or(&script).with_extension("");
        let mut prefix = rel.to_string_lossy().replace('\\', "/");
        if let Some(tag) = std::env::var("BOINK_ALLOC_TAG").ok().filter(|t| !t.is_empty()) {
            prefix = format!("{tag}/{prefix}");
        }
        Ok(AllocLimits { path, prefix, lines })
    }
}

/// The current window (the window of the last element a selector found).
static CUR: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

fn cur() -> usize {
    CUR.load(std::sync::atomic::Ordering::Relaxed)
}

fn set_cur(k: usize) {
    CUR.store(k, std::sync::atomic::Ordering::Relaxed);
}

/// The current window's document (the main one when the current window has closed).
fn b() -> &'static mut BlitzView {
    match ui::win(cur()) {
        Some(v) => v,
        None => {
            set_cur(0);
            ui::blitz()
        }
    }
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

/// The modifier `primary` names (a spec chord's `Primary+`, row KE0): Command (`META`) on
/// macOS, Control elsewhere, as the platform's shortcut key.
fn primary() -> Modifiers {
    if cfg!(target_os = "macos") { Modifiers::META } else { Modifiers::CONTROL }
}

/// A key spec: `Enter`, `a`, `shift+Tab`, `ctrl+a`, `primary+s`.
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
            "primary" => primary(),
            _ => return None,
        };
    }
    let key = if last.chars().count() == 1 {
        Key::Character(last.to_string())
    } else if *last == "Space" {
        Key::Character(" ".into())
    } else {
        Key::from_str(last).ok()?
    };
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
    key_event_of(key, code, mods, false, state)
}

/// A key event; `composing`: a key of an IME composition (`is_composing`), which types no text.
fn key_event_of(key: Key, code: Code, mods: Modifiers, composing: bool, state: KeyState) -> BlitzKeyEvent {
    let text = match (&key, state) {
        (Key::Character(t), KeyState::Pressed) if !composing && !mods.intersects(Modifiers::CONTROL | Modifiers::META | Modifiers::ALT) => Some(smol_str::SmolStr::new(t)),
        _ => None,
    };
    BlitzKeyEvent { key, code, modifiers: mods, location: Location::Standard, is_auto_repeating: false, is_composing: composing, state, text }
}

impl Run {
    fn say(&mut self, line: &str) {
        self.out.push_str(line);
        self.out.push('\n');
    }

    /// RT11: the leave question of each guarded window (`ui::Close::Ask`), with the harness's
    /// answer (`ui::ask_discard`, headless: no dialog); a Cancel keeps the app running.
    fn asked(&mut self, ws: &[usize], exit: &str) {
        for &w in ws {
            let discard = ui::ask_discard(w, true);
            self.say(&format!("  asked: Discard unsaved changes? (window {w}): {}", if discard { "Discard" } else { "Cancel" }));
            if !discard {
                self.say("  the app stays (a leave guard)");
                return;
            }
        }
        self.say(&format!("  exit ({exit})"));
    }

    fn fail(&mut self, msg: &str) {
        self.failures += 1;
        self.say(&format!("FAIL {msg}"));
        eprintln!("[host] FAIL {msg}");
    }

    /// `allocs NAME`: the last update of the step before against its limits (or recorded).
    fn allocs(&mut self, name: &str) {
        let s = engine::stats();
        if s.updates == self.updates0 {
            return self.fail(&format!("allocs {name}: the step before made no update"));
        }
        if self.limits.is_none() {
            self.limits = Some(AllocLimits::load(&self.script));
        }
        let l = match self.limits.as_ref().unwrap() {
            Ok(l) => l,
            Err(e) => {
                let e = e.clone();
                return self.fail(&e);
            }
        };
        let key = format!("{}.{name}", l.prefix);
        let limit = l.lines.get(&key).copied();
        eprintln!("[alloc] {key}: {} calls, {} bytes (limit {})", s.allocs, s.alloc_bytes, limit.map_or("none".into(), |(c, b)| format!("{c} {b}")));
        if std::env::var_os("ALLOC_RECORD").is_some_and(|v| v == "1") {
            eprintln!("alloc-limit {key} {} {}", s.allocs, s.alloc_bytes);
            return;
        }
        let path = l.path.display().to_string();
        match limit {
            None => self.fail(&format!("allocs {name}: no line {key} in {path} (ALLOC_RECORD=1 prints it: {key} {} {})", s.allocs, s.alloc_bytes)),
            Some((c, b)) if s.allocs > c || s.alloc_bytes > b => {
                self.fail(&format!("allocs {name}: {} allocation calls, {} bytes; the limit of {key} is {c} calls, {b} bytes ({path})", s.allocs, s.alloc_bytes))
            }
            Some(_) => {}
        }
    }

    /// Hand events to Blitz one at a time, running what each recorded before the next
    /// (as the window loop does between winit events), then settle the tasks.
    fn send(&mut self, events: Vec<UiEvent>) {
        for ev in events {
            b().resolve();
            let k = cur();
            let pending: Vec<Pending> = ui::deliver(k, ev);
            ui::run(k, pending, &mut self.log);
        }
        // The events of a step are one pass of the loop (a cleared preedit and a commit, I5).
        ui::end_pass();
        self.settle();
    }

    /// The events held in this pass (EV3, `ui::deliver_held`), run as the window's turn runs them.
    fn run_held(&mut self) {
        b().resolve();
        for (k, pending) in ui::deliver_held() {
            ui::run(k, pending, &mut self.log);
        }
        ui::end_pass();
        self.settle();
    }

    fn settle(&mut self) {
        tasks::after_event();
        view::flush();
        // The focus a task asked for (the focus effect of a form, MR3), and the tasks its
        // focus events start.
        if ui::run_after(&mut self.log) {
            tasks::after_event();
            view::flush();
        }
        // A file input whose file chooser ended (`BOINK_CHOOSER` headless) gets its `change`,
        // and the tasks its handlers started run.
        if ui::run_picks(&mut self.log) {
            tasks::after_event();
            view::flush();
        }
        // `media` mount values and changes (`scheme`, `motion`), as the window's turn sends.
        ui::run_media(&mut self.log);
        // Transition and animation events an earlier resolve queued (Q8).
        ui::run_queued_events(&mut self.log);
        // The leaving blocks whose outro ended (A4).
        ui::run_leaves(&mut self.log);
        // The lazy eaches: spacers, the places in view, the range events (WN4).
        crate::lazy::pump(&mut self.log);
        for l in std::mem::take(&mut self.log) {
            self.say(&l);
        }
        self.note_windows();
        if let Some(m) = tasks::take_failure() {
            self.fail(&format!("tasks: {m}"));
        }
        // A broken promise the debug check found (a stale cell: a wrong read set or item
        // label, an `on_select` or shape hint, a keyed scope, a gate) fails the script.
        for line in engine::check_report().into_iter().chain(ui::all().take_reports()) {
            self.fail(&format!("check: {line}"));
        }
        if let Some((got, want)) = view::law() {
            self.fail(&format!("render law: the DOM is {got:?}, the static render is {want:?}"));
        }
    }

    /// Resolve every open document at the animation clock.
    fn resolve_all(&mut self) {
        view::flush();
        for k in ui::all().open() {
            if let Some(v) = ui::win(k) {
                v.resolve();
            }
        }
    }

    /// Move the virtual animation clock by `ms`, resolve (the transitions and animations
    /// move, and queue their events), run the events, and settle. A resolve at the time
    /// before comes first: the style change of the steps since the last resolve (a click
    /// that changed a class) happens at the time of those steps, as a window's next frame
    /// does, so a transition it starts starts then.
    fn advance(&mut self, ms: f64) {
        crate::pointer::advance_clock(ms);
        self.resolve_all();
        crate::anim::advance(ms);
        self.frame();
        self.resolve_all();
        self.settle();
    }

    /// One frame at the animation clock (A9, docs/ANIMATION_DESIGN.md 8.7.5): each `frame`
    /// subscription mounted before it fires once, with the virtual time in ms.
    fn frame(&mut self) {
        ui::frame_drawn();
        let ms = crate::anim::virtual_ms().unwrap_or(0.0);
        ui::run_frames(&format!("{ms}"), &mut self.log);
        // The frame loop of `main.game`: one vsync turn a frame.
        crate::game::vsync();
    }

    /// Blitz's own animations run on real time, not on the animation clock (Q8c): a smooth
    /// scroll (`scroll-behavior: smooth`, 300 ms) and a touch fling read `SystemTime` in
    /// blitz-dom's scrolling (the overlay scrollbars' fade reads `Instant`, but the host
    /// builds Blitz without its `scrollbars` feature). Blitz takes no clock for them. After
    /// a step that started one (no document animated before the step, one does after it,
    /// and no CSS transition or animation is pending or running), the harness resolves in
    /// real time until it ends, at most `BLITZ_ANIM_MS`: the next step sees it ended,
    /// whatever the machine's speed. One that runs beside a CSS animation is not waited
    /// for (`expect animating` then sees both).
    fn finish_blitz_animations(&mut self) {
        let running = || {
            let mut any = false;
            let mut css = false;
            for k in ui::all().open() {
                if let Some(v) = ui::win(k) {
                    any |= v.is_animating();
                    let root = v.doc.root_node().id;
                    css |= v.doc.get_animations(root, true).iter().any(|a| {
                        matches!(a.state, blitz_dom::AnimationPlayState::Pending | blitz_dom::AnimationPlayState::Running)
                    });
                }
            }
            any && !css
        };
        if !running() {
            return;
        }
        let deadline = Instant::now() + Duration::from_millis(BLITZ_ANIM_MS);
        while running() {
            if Instant::now() >= deadline {
                return self.fail(&format!("a Blitz animation on real time (a smooth scroll) did not end in {BLITZ_ANIM_MS} ms"));
            }
            std::thread::sleep(Duration::from_millis(8));
            self.resolve_all();
        }
        self.settle();
    }

    /// `bench wheel SEL DY N` (milestone M5): N wheel steps of DY px over the element at
    /// (x, y), each one a frame as the window makes it: the events through Blitz and the
    /// engine and the ops applied (`event`), `resolve` (style and layout), then a paint of
    /// the viewport with vello_cpu (`paint`, which resolves again: a resolve with no change).
    /// The times go to stderr (`[bench]` lines: median, p90 and max in ms), so the output
    /// stays deterministic; stdout gets the step count. No render law between the steps.
    fn bench_wheel(&mut self, sel: &str, x: f32, y: f32, dy: f64, count: usize) {
        let (mut ev_t, mut res_t, mut paint_t) = (Vec::new(), Vec::new(), Vec::new());
        for _ in 0..count {
            let bv = b();
            let ev = BlitzWheelEvent {
                delta: BlitzWheelDelta::Pixels(0.0, -dy),
                phase: Default::default(),
                source: Default::default(),
                coords: coords(bv, x, y),
                buttons: MouseEventButtons::empty(),
                mods: Modifiers::default(),
                element: Default::default(),
            };
            let t0 = Instant::now();
            for e in [UiEvent::PointerMove(pointer(bv, x, y, MouseEventButtons::empty())), UiEvent::Wheel(ev)] {
                let pending: Vec<Pending> = ui::deliver(cur(), e);
                ui::run(cur(), pending, &mut self.log);
            }
            tasks::after_event();
            view::flush();
            let t1 = Instant::now();
            b().resolve();
            let t2 = Instant::now();
            let _ = ui::paint_cpu(b());
            let t3 = Instant::now();
            ev_t.push((t1 - t0).as_secs_f64() * 1e3);
            res_t.push((t2 - t1).as_secs_f64() * 1e3);
            paint_t.push((t3 - t2).as_secs_f64() * 1e3);
        }
        self.log.clear();
        fn stats(v: &mut [f64]) -> String {
            v.sort_by(|a, b| a.partial_cmp(b).unwrap());
            let at = |q: f64| v[((v.len() - 1) as f64 * q).round() as usize];
            if v.is_empty() { return "-".into() }
            format!("median {:.2} p90 {:.2} max {:.2}", at(0.5), at(0.9), at(1.0))
        }
        let blocks = engine::live_blocks();
        eprintln!("[bench] wheel {sel} {dy} x{count}: event {}; resolve {}; paint {} (ms); {blocks} blocks", stats(&mut ev_t), stats(&mut res_t), stats(&mut paint_t));
        self.say(&format!("  bench: {count} steps"));
        self.settle();
    }

    /// The `nth` element matching `sel` in any window; its window becomes the current one.
    fn find(&mut self, sel: &str, nth: usize) -> Result<NodeId, String> {
        view::flush();
        match ui::all().query_all(sel) {
            Ok(list) if nth < list.len() => {
                set_cur(list[nth].0);
                Ok(list[nth].1)
            }
            Ok(list) => Err(format!("{} match(es) for {sel}, wanted @{nth}", list.len())),
            Err(e) => Err(e),
        }
    }

    /// The window that the element `sel` matches shows (a `boink-window` element: its window).
    fn find_window(&mut self, sel: &str, nth: usize) -> Result<usize, String> {
        let n = self.find(sel, nth)?;
        Ok(ui::all().window_shown(cur(), n))
    }

    /// The windows opened and closed since the last call, as output lines.
    fn note_windows(&mut self) {
        let all = ui::all();
        let opened = all.take_opened();
        for k in all.take_closed() {
            self.say(&format!("  window {k} closed"));
        }
        // A secondary window's document takes the size its element asks for (the main
        // window's size is the script's `size`); in a window the OS resize does it.
        for k in all.take_changed() {
            if k == 0 {
                continue;
            }
            if let Some(v) = all.win(k) {
                if let Some((w, h)) = v.attrs.size {
                    if v.logical_size() != (w, h) {
                        let s = v.doc.viewport().scale();
                        v.set_viewport((w * s as f64) as u32, (h * s as f64) as u32, s);
                    }
                }
            }
        }
        for k in opened {
            // Dev mode: the size the window had in the last build (dev.rs).
            crate::dev::restore_doc(k);
            let Some(v) = all.win(k) else { continue };
            let (w, h) = v.logical_size();
            let t = v.attrs.title.clone().unwrap_or_default();
            self.say(&format!("  window {k} opened {t:?} {w}x{h}"));
        }
        if all.main_gone && !self.main_gone {
            self.main_gone = true;
            self.say("  the main window's element is gone (a window would exit)");
        }
    }

    fn pick(&mut self, sel: &str, t: &Tokens) -> Option<NodeId> {
        match self.find(sel, t.nth) {
            Ok(n) => Some(n),
            Err(e) => {
                self.fail(&e);
                None
            }
        }
    }

    /// The centre of an element (client px), after checking that a pointer there hits it. An
    /// inline element has a rect on each of its lines, and the centre of the box around them
    /// can lie on other content: its first rect with a size is taken, as browser drivers do.
    fn centre(&mut self, sel: &str, n: NodeId) -> Option<(f32, f32)> {
        let bv = b();
        bv.resolve();
        let first_fragment = bv.doc.inline_fragment_rects(n).and_then(|mut rects| rects.find(|r| r.width > 0.0 && r.height > 0.0));
        let Some(r) = first_fragment.or_else(|| bv.doc.get_client_bounding_rect(n)) else {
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
        self.key_of(key, code, mods, false);
    }

    /// A keydown and a keyup; `composing` as `key_event_of`.
    fn key_of(&mut self, key: Key, code: Code, mods: Modifiers, composing: bool) {
        let evs = vec![UiEvent::KeyDown(key_event_of(key.clone(), code, mods, composing, KeyState::Pressed)), UiEvent::KeyUp(key_event_of(key, code, mods, composing, KeyState::Released))];
        self.send(evs);
    }

    /// Give `n` (matched by `sel`) the focus with a click unless it has it.
    fn focus(&mut self, sel: &str, n: NodeId) -> bool {
        if focused() != Some(n) {
            let Some((x, y)) = self.centre(sel, n) else { return false };
            self.click_at(x, y);
        }
        if focused() != Some(n) {
            self.fail(&format!("{sel} did not take the focus"));
            return false;
        }
        true
    }

    /// One turn of the real loop: due timers, tasks, ops. False once `until` has passed
    /// (after the turn); else it waited for the next timer or task wake, at most 50 ms.
    fn pump(&mut self, until: Instant) -> bool {
        // Dev mode (dev.rs): a new build error, and SIGTERM, which ends the script.
        for line in crate::dev::harness_turn() {
            self.say(&line);
        }
        if crate::dev::term_pending() {
            return false;
        }
        let now = Instant::now();
        let due = ui::due_timers(now);
        ui::run(0, due, &mut self.log);
        tasks::real_turn(0);
        ui::run_after(&mut self.log);
        let _ = ui::run_picks(&mut self.log);
        view::flush();
        if now >= until {
            return false;
        }
        let next = ui::next_timer().unwrap_or(until).min(until);
        let mut ns = next.saturating_duration_since(Instant::now()).as_nanos() as u64;
        if let Some(bound) = tasks::wait_bound() {
            ns = ns.min(bound);
        }
        tasks::real_turn(ns.min(50_000_000));
        ui::run_after(&mut self.log);
        true
    }

    fn step(&mut self, t: &Tokens) {
        let w = &t.w;
        let cmd = w[0].as_str();
        match (cmd, w.len()) {
            ("args", 2) => {}
            // A step of the web runner only (tests/parity, Q14): the Blitz host skips it.
            ("web:", _) => {}
            // RT11, spec flavor only: the answer of the leave question (`ui::ask_discard`).
            #[cfg(feature = "spec")]
            ("dialog", 2) => ui::DIALOG_DISCARD.store(w[1] == "discard", std::sync::atomic::Ordering::Relaxed),
            ("close", 1) | ("close", 2) => {
                let k = if w.len() == 2 {
                    match self.find_window(&w[1], t.nth) {
                        Ok(k) => k,
                        Err(e) => return self.fail(&e),
                    }
                } else {
                    0
                };
                match ui::close_request(k) {
                    ui::Close::Handler(p) => {
                        ui::run(k, p, &mut self.log);
                        self.settle();
                    }
                    ui::Close::Exit => self.say("  exit (the main window closed)"),
                    ui::Close::Stays => self.say(&format!("  window {k} stays (no on_close)")),
                    ui::Close::Ask(ws) => self.asked(&ws, "the main window closed"),
                }
            }
            // Milestone M7: the app-level quit (Cmd+Q on macOS) closes the main window.
            ("quit", 1) => match ui::quit_request() {
                ui::Close::Handler(p) => {
                    ui::run(0, p, &mut self.log);
                    self.settle();
                }
                ui::Close::Exit => self.say("  exit (quit: the main window closed)"),
                ui::Close::Stays => self.say("  the main window stays"),
                ui::Close::Ask(ws) => self.asked(&ws, "quit: the main window closed"),
            },
            ("size" | "resize", 3) | ("size" | "resize", 4) => {
                let (Ok(x), Ok(y)) = (w[1].parse::<f32>(), w[2].parse::<f32>()) else { return self.fail("usage: size W H [SCALE]") };
                let s = w.get(3).and_then(|s| s.parse::<f32>().ok()).unwrap_or(1.0);
                b().set_viewport((x * s) as u32, (y * s) as u32, s);
                // As the window does on a resize: the `window` subscriptions to `resize`.
                let p = ui::window_event(cur(), "resize", "");
                ui::run(cur(), p, &mut self.log);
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
                if !self.focus(&w[1], n) {
                    return;
                }
                for c in w[2].chars() {
                    let s = c.to_string();
                    let (key, code, _) = parse_key(&s).unwrap_or((Key::Character(s.clone()), Code::Unidentified, Modifiers::empty()));
                    self.key(key, code, Modifiers::empty());
                }
            }
            ("focus", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                self.focus(&w[1], n);
            }
            ("submit", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                if self.focus(&w[1], n) {
                    self.key(Key::Named(keyboard_types::NamedKey::Enter), Code::Enter, Modifiers::empty());
                }
            }
            ("toggle", 2) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let before = b().get(n).element_data().and_then(|e| e.checkbox_input_checked());
                let Some(before) = before else { return self.fail(&format!("{} is not a checkbox or radio button", w[1])) };
                let Some((x, y)) = self.centre(&w[1], n) else { return };
                self.click_at(x, y);
                let after = b().get(n).element_data().and_then(|e| e.checkbox_input_checked());
                if after == Some(before) && !(before && b().attr(n, "type").as_deref() == Some("radio")) {
                    self.fail(&format!("{} did not toggle (still {before})", w[1]));
                }
            }
            ("scheme", 2) if w[1] == "light" || w[1] == "dark" => {
                let bv = b();
                let mut vp = bv.doc.viewport().clone();
                vp.color_scheme = if w[1] == "dark" { ColorScheme::Dark } else { ColorScheme::Light };
                bv.doc.set_viewport(vp);
                bv.mark_dirty();
                self.settle();
            }
            ("paste", 2) => self.send(vec![UiEvent::Paste(w[1].clone())]),
            ("key", 3) => {
                let Some((key, code, mods)) = parse_key(&w[1]) else { return self.fail(&format!("not a key: {}", w[1])) };
                let Ok(times) = w[2].parse::<usize>() else { return self.fail("usage: key SPEC [N]") };
                for _ in 0..times.min(1000) {
                    self.key(key.clone(), code, mods);
                }
            }
            ("dump", 2) if w[1] == "rects" => {
                let r = crate::goldens::rects(b());
                for l in r.lines() {
                    self.say(&format!("  | {l}"));
                }
            }
            ("key", 2) => match parse_key(&w[1]) {
                Some((key, code, mods)) => self.key(key, code, mods),
                None => self.fail(&format!("not a key: {}", w[1])),
            },
            ("ime", 3) if w[1] == "clear-commit" => {
                self.send(vec![UiEvent::Ime(BlitzImeEvent::Preedit(String::new(), None)), UiEvent::Ime(BlitzImeEvent::Commit(w[2].clone()))]);
            }
            ("ime", _) => {
                let ev = match (w.get(1).map(String::as_str), w.len()) {
                    (Some("enable"), 2) => BlitzImeEvent::Enabled,
                    (Some("disable"), 2) => BlitzImeEvent::Disabled,
                    (Some("commit"), 3) => BlitzImeEvent::Commit(w[2].clone()),
                    (Some("preedit"), 3) | (Some("preedit"), 4) => {
                        let c = w.get(3).and_then(|c| c.parse::<usize>().ok()).unwrap_or(w[2].len());
                        BlitzImeEvent::Preedit(w[2].clone(), Some((c, c)))
                    }
                    _ => return self.fail("usage: ime enable | disable | preedit \"text\" [CURSOR] | commit \"text\" | clear-commit \"text\""),
                };
                self.send(vec![UiEvent::Ime(ev)]);
            }
            ("wheel" | "scroll", 3) => {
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
            // EV3: one pass of the window loop with held events (`pointer::hold_move`,
            // `hold_wheel`): mouse moves to points of SEL's box (fractions), one `pointermove`
            // with all of them as samples; wheel turns over SEL, one summed `wheel`.
            ("moves", n) if n >= 4 && n % 2 == 0 => {
                let Some(el) = self.pick(&w[1], t) else { return };
                let f: Vec<f32> = w[2..].iter().filter_map(|v| v.parse::<f32>().ok()).collect();
                if f.len() != n - 2 {
                    return self.fail("usage: moves SEL FX FY [FX FY]... (fractions of the box)");
                }
                let bv = b();
                bv.resolve();
                let Some(r) = bv.doc.get_client_bounding_rect(el) else { return self.fail(&format!("{} has no box", w[1])) };
                for xy in f.chunks(2) {
                    crate::pointer::hold_move(cur(), pointer(bv, r.x as f32 + xy[0] * r.width as f32, r.y as f32 + xy[1] * r.height as f32, MouseEventButtons::empty()));
                }
                self.run_held();
            }
            ("wheels", n) if n >= 3 => {
                let Some(el) = self.pick(&w[1], t) else { return };
                let Some((x, y)) = self.centre(&w[1], el) else { return };
                let bv = b();
                self.send(vec![UiEvent::PointerMove(pointer(bv, x, y, MouseEventButtons::empty()))]);
                for dy in &w[2..] {
                    let Ok(dy) = dy.parse::<f64>() else { return self.fail("usage: wheels SEL DY [DY]...") };
                    let ev = BlitzWheelEvent { delta: BlitzWheelDelta::Pixels(0.0, -dy), phase: Default::default(), source: Default::default(), coords: coords(bv, x, y), buttons: MouseEventButtons::empty(), mods: Modifiers::default(), element: Default::default() };
                    crate::pointer::hold_wheel(cur(), ev);
                }
                self.run_held();
            }
            // A trackpad pinch over SEL (winit's `PinchGesture`, magnification DELTA): a wheel
            // with `zoom`, DELTA x 100 px (as the window).
            ("pinch", 3) => {
                let Some(el) = self.pick(&w[1], t) else { return };
                let Ok(delta) = w[2].parse::<f64>() else { return self.fail("usage: pinch SEL DELTA") };
                let Some((x, y)) = self.centre(&w[1], el) else { return };
                let bv = b();
                let ev = BlitzWheelEvent { delta: BlitzWheelDelta::Pixels(0.0, delta * 100.0), phase: Default::default(), source: Default::default(), coords: coords(bv, x, y), buttons: MouseEventButtons::empty(), mods: Modifiers::default(), element: Default::default() };
                self.send(vec![UiEvent::PointerMove(pointer(bv, x, y, MouseEventButtons::empty()))]);
                crate::pointer::set_zoom();
                self.send(vec![UiEvent::Wheel(ev)]);
            }
            // The raw motion of the mouse under the pointer lock (winit's `DeviceEvent::
            // PointerMotion`; the spec host grabs no cursor): a move with DX DY as `movement`.
            ("raw-motion", 3) => {
                let (Ok(dx), Ok(dy)) = (w[1].parse::<f64>(), w[2].parse::<f64>()) else { return self.fail("usage: raw-motion DX DY") };
                if crate::pointer::locked().is_none() {
                    return self.fail("raw-motion: no pointer lock");
                }
                crate::pointer::set_movement(dx, dy);
                self.send(vec![UiEvent::PointerMove(pointer(b(), 1.0, 1.0, MouseEventButtons::empty()))]);
            }
            // The window lost the focus (winit's `Focused(false)`).
            ("window-blur", 1) => {
                let pending = ui::pointer_blur(cur());
                ui::run(cur(), pending, &mut self.log);
                self.settle();
            }
            // A pen (winit's tablet tool) pressed and lifted at the centre of SEL with its
            // pressure, tilt (degrees) and twist (degrees).
            ("pen", 6) => {
                let Some(el) = self.pick(&w[1], t) else { return };
                let (Ok(p), Ok(tx), Ok(ty), Ok(tw)) = (w[2].parse::<f64>(), w[3].parse::<i8>(), w[4].parse::<i8>(), w[5].parse::<u16>()) else { return self.fail("usage: pen SEL PRESSURE TILTX TILTY TWIST") };
                let Some((x, y)) = self.centre(&w[1], el) else { return };
                let bv = b();
                crate::pointer::set_pen_id(0);
                let pen = |down: bool| {
                    let mut e = pointer(bv, x, y, if down { MouseEventButtons::Primary } else { MouseEventButtons::empty() });
                    e.id = BlitzPointerId::Pen;
                    e.details.pressure = if down { p } else { 0.0 };
                    e.details.tilt_x = tx;
                    e.details.tilt_y = ty;
                    e.details.twist = tw;
                    e
                };
                self.send(vec![UiEvent::PointerDown(pen(true)), UiEvent::PointerUp(pen(false))]);
            }
            ("pointer", 4) | ("drag", 6) => {
                let Some(n) = self.pick(&w[1], t) else { return };
                let f: Vec<f32> = w[2..].iter().filter_map(|v| v.parse::<f32>().ok()).collect();
                if f.len() != w.len() - 2 {
                    return self.fail("usage: pointer SEL FX FY | drag SEL FX FY TX TY (fractions of the box)");
                }
                let bv = b();
                bv.resolve();
                let Some(r) = bv.doc.get_client_bounding_rect(n) else { return self.fail(&format!("{} has no box", w[1])) };
                let at = |fx: f32, fy: f32| (r.x as f32 + fx * r.width as f32, r.y as f32 + fy * r.height as f32);
                let (x0, y0) = at(f[0], f[1]);
                let mut evs = vec![
                    UiEvent::PointerMove(pointer(bv, x0, y0, MouseEventButtons::empty())),
                    UiEvent::PointerDown(pointer(bv, x0, y0, MouseEventButtons::from(MouseEventButton::Main))),
                ];
                let (mut x1, mut y1) = (x0, y0);
                if f.len() == 4 {
                    (x1, y1) = at(f[2], f[3]);
                    for k in 1..=4 {
                        let q = k as f32 / 4.0;
                        evs.push(UiEvent::PointerMove(pointer(bv, x0 + (x1 - x0) * q, y0 + (y1 - y0) * q, MouseEventButtons::from(MouseEventButton::Main))));
                    }
                }
                evs.push(UiEvent::PointerUp(pointer(bv, x1, y1, MouseEventButtons::empty())));
                // One event at a time, as `send`: what a pointerdown mounts (a drag layer) gets the moves.
                self.send(evs);
            }
            ("bench", 5) if w[1] == "wheel" => {
                let Some(n) = self.pick(&w[2], t) else { return };
                let (Ok(dy), Ok(count)) = (w[3].parse::<f64>(), w[4].parse::<usize>()) else { return self.fail("usage: bench wheel SEL DY N") };
                let Some((x, y)) = self.centre(&w[2], n) else { return };
                self.bench_wheel(&w[2], x, y, dy, count.min(10_000));
            }
            ("wait", 2) => {
                let Ok(ms) = w[1].parse::<u64>() else { return self.fail("usage: wait MS") };
                let until = Instant::now() + Duration::from_millis(ms);
                while self.pump(until) {}
                self.advance(ms as f64);
            }
            #[cfg(feature = "spec")]
            ("tape-play", 1) | ("tape-to", 2) => {
                // `tape-to TURN`: the tape up to that turn. Then the page and the picture stand still.
                let until = w.get(1).map(|n| n.parse::<usize>());
                if matches!(until, Some(Err(_))) {
                    return self.fail("usage: host tape-to TURN");
                }
                let until = until.and_then(Result::ok);
                if crate::tape::with(|p| p.until = until).is_none() {
                    return self.fail("no tape (BOINK_TAPE)");
                }
                // Frames of 16 ms until the tape is at its end, or for 10 s waits for something that
                // does not come.
                let state = || crate::tape::with(|p| (p.next, p.differs.is_empty())).unwrap_or_default();
                let mut at = state();
                let mut since = Instant::now();
                let stands = || crate::tape::with(|p| p.stands()) == Some(true);
                while at.1 && since.elapsed() < Duration::from_secs(10) && !stands() {
                    self.pump(Instant::now() + Duration::from_millis(1));
                    crate::media::spec_frame();
                    self.advance(16.0);
                    let now = state();
                    if now != at {
                        (at, since) = (now, Instant::now());
                    } else if crate::tape::with(|p| p.ended()) == Some(true) {
                        break;
                    }
                }
                if let Some(turn) = until.filter(|_| !stands()) {
                    let why = crate::tape::with(|p| p.why(turn)).flatten();
                    return self.fail(&format!("tape-to {turn}: {}", why.unwrap_or("an answer of the tape has no call".into())));
                }
            }
            #[cfg(feature = "spec")]
            ("tape-turns", 2) => {
                let Ok(turns) = w[1].parse::<usize>() else { return self.fail("usage: host tape-turns N") };
                match crate::tape::with(|p| p.why(turns)) {
                    None => return self.fail("no tape (BOINK_TAPE)"),
                    Some(Some(why)) => return self.fail(&why),
                    Some(None) => {}
                }
            }
            // `tests/spec/asset/www/test-page.html` has these as scripts of its page: a load that
            // waits, and files that `boink dev` finds changed.
            #[cfg(feature = "spec")]
            ("page-script", 2) => {
                let Some(m) = crate::media::loaded() else { return self.fail("page-script: libboink_media is not loaded") };
                let change = |taken: bool, paths: &str| (m.changed(paths) == taken).then_some(()).ok_or_else(|| format!("the change of {paths:?} is {}taken", if taken { "not " } else { "" }));
                let done = match w[1].as_str() {
                    "hold-files" | "release-files" => {
                        m.hold(w[1] == "hold-files");
                        Ok(())
                    }
                    "change-one" => change(true, "digits.txt"),
                    "change-more" => change(true, "pics/four.png\ndigits.txt"),
                    "change-for-nobody" => change(false, "digits.txt"),
                    other => Err(format!("no page script {other}")),
                };
                if let Err(e) = done {
                    return self.fail(&e);
                }
            }
            ("advance", 2) => {
                let Ok(ms) = w[1].parse::<f64>() else { return self.fail("usage: advance MS") };
                if !(0.0..=3_600_000.0).contains(&ms) {
                    return self.fail("advance: 0 to 3600000 ms");
                }
                #[cfg(feature = "spec")]
                crate::media::spec_frame();
                self.advance(ms);
            }
            ("motion", 2) if w[1] == "reduce" || w[1] == "no-preference" => {
                let on = w[1] == "reduce";
                crate::anim::set_reduced_motion(on);
                ui::all().set_reduced_motion(on);
                self.resolve_all();
                self.settle();
            }
            ("until", _) if w.len() >= 4 && w[2] == "expect" => {
                let Ok(ms) = w[1].parse::<u64>() else { return self.fail("usage: until MS expect ...") };
                let start = Instant::now();
                let until = start + Duration::from_millis(ms);
                let e: Vec<String> = w[3..].to_vec();
                // The animation clock moves with the loop's wall time, as in a window (and
                // as `wait` moves it), at most MS in all (Q8c): a CSS transition or
                // animation can be waited for.
                let mut moved = 0.0;
                // While a `frame` subscription is mounted (A9), the clock moves in frames of
                // 16 ms instead, as the web runner's `until` does: the frames are the same.
                let mut stepped = 0u64;
                loop {
                    if self.check(&e, t.nth).is_ok() {
                        break;
                    }
                    if ui::frames_mounted() {
                        if stepped + 16 > ms {
                            if let Err(m) = self.check(&e, t.nth) {
                                self.fail(&format!("after {ms} ms: {m}"));
                            }
                            break;
                        }
                        self.resolve_all();
                        crate::anim::advance(16.0);
                        self.frame();
                        self.resolve_all();
                        ui::run_queued_events(&mut self.log);
                        ui::run_leaves(&mut self.log);
                        stepped += 16;
                        moved = f64::max(moved, stepped as f64);
                        continue;
                    }
                    let more = self.pump(until);
                    let to = (start.elapsed().as_secs_f64() * 1000.0).min(ms as f64);
                    if to > moved {
                        // `advance` without its settle (the step settles once, at its
                        // end): the transitions move, and their events run.
                        self.resolve_all();
                        crate::anim::advance(to - moved);
                        self.resolve_all();
                        ui::run_queued_events(&mut self.log);
                        ui::run_leaves(&mut self.log);
                        moved = to;
                    }
                    if !more {
                        if let Err(m) = self.check(&e, t.nth) {
                            self.fail(&format!("after {ms} ms: {m}"));
                        }
                        break;
                    }
                }
                self.settle();
            }
            // E8 (perf pass): `repeat N LINE...` runs the rest of the line N times (at most
            // 5000, stopping at a failure); `mark NAME` notes the engine's counters.
            ("repeat", n) if n >= 3 => {
                let Ok(k) = w[1].parse::<usize>() else { return self.fail("usage: repeat N LINE...") };
                if k > 5000 {
                    return self.fail("repeat: at most 5000");
                }
                let inner = Tokens { w: w[2..].to_vec(), nth: t.nth, given: t.given };
                let (before, at) = (self.failures, self.out.len());
                for _ in 0..k {
                    self.step(&inner);
                    if self.failures > before {
                        break;
                    }
                }
                // The iterations' event lines only when one failed; else a count.
                if self.failures == before {
                    self.out.truncate(at);
                    self.say(&format!("  repeated {k} times"));
                }
            }
            // Dev mode (dev.rs; `BOINK_DEV_STATE` set): `dev save` writes the state file as
            // SIGTERM would; `dev error "text"` writes the error file as a failed build
            // does (`""` empties it, as the next good build), then the overlay follows
            // within the watch thread's next look (`until` waits for it).
            ("dev", 2) if w[1] == "save" => {
                if !crate::dev::on() {
                    return self.fail("dev save: BOINK_DEV_STATE is not set");
                }
                if let Err(e) = crate::dev::save(&crate::dev::docs_geos()) {
                    self.fail(&format!("dev save: {e}"));
                }
            }
            ("dev", 3) if w[1] == "error" => {
                let Some(p) = crate::dev::error_path() else { return self.fail("dev error: BOINK_DEV_STATE is not set") };
                if let Some(dir) = p.parent() {
                    let _ = std::fs::create_dir_all(dir);
                }
                if let Err(e) = std::fs::write(&p, &w[2]) {
                    self.fail(&format!("dev error: {e}"));
                }
            }
            ("allocs", 2) => self.allocs(&w[1]),
            ("labels", 1) => {
                let s = engine::stats();
                self.say(&format!(
                    "  labels: holes {}, reading all {}; handlers and subscriptions {}, writing all {}",
                    s.holes, s.holes_all, s.handlers, s.handlers_all
                ));
            }
            ("keydown", 2) | ("keyup", 2) => {
                let Some((key, code, mods)) = parse_key(&w[1]) else { return self.fail(&format!("bad key {:?}", w[1])) };
                let ev = if cmd == "keydown" { UiEvent::KeyDown(key_event(key, code, mods, KeyState::Pressed)) } else { UiEvent::KeyUp(key_event(key, code, mods, KeyState::Released)) };
                self.send(vec![ev]);
            }
            ("exit-heap", 2) => match w[1].parse::<u64>() {
                Ok(m) => self.exit_heap = Some(m),
                Err(_) => self.fail("usage: exit-heap MAX"),
            },
            ("mark", 2) => {
                let s = engine::stats();
                eprintln!("[stats] mark {}: {s:?}, live Roc allocations {}", w[1], roc::live());
                self.marks.insert(w[1].clone(), (s, roc::live()));
            }
            ("screenshot", 2) => {
                let (buf, pw, ph) = ui::paint_cpu(b());
                match ui::write_png(&w[1], &buf, pw, ph) {
                    Ok(()) => eprintln!("[host] screenshot {} ({pw}x{ph})", w[1]),
                    Err(e) => self.fail(&format!("screenshot: {e}")),
                }
            }
            ("expect", _) => {
                if t.w.len() < 2 {
                    return self.fail("expect what?");
                }
                let e: Vec<String> = t.w[1..].to_vec();
                if let Err(m) = self.check(&e, t.nth) {
                    self.fail(&m);
                }
            }
            // The task layer's lines (M4): `clipboard "text"`, `expect clipboard "text"`,
            // `expect running N`, `expect conns N`, `route ...`.
            _ if tasks::command(w) => {
                if let Some(m) = tasks::take_failure() {
                    self.fail(&m);
                }
                self.settle();
            }
            _ => self.fail(&format!("unknown step {:?}", w.join(" "))),
        }
    }

    /// An expectation (the words after `expect`); Err: what is wrong. It leaves the
    /// current window as it was (only the steps that act choose it).
    fn check(&mut self, w: &[String], nth: usize) -> Result<(), String> {
        let saved = cur();
        let r = self.check_in(w, nth);
        set_cur(saved);
        r
    }

    fn check_in(&mut self, w: &[String], nth: usize) -> Result<(), String> {
        let near = |a: f64, b: f64| (a - b).abs() <= 0.5;
        match (w[0].as_str(), w.len()) {
            ("delta", 5) => {
                let Some(&(m, roc0)) = self.marks.get(&w[1]) else { return Err(format!("no mark {}", w[1])) };
                let (Ok(lo), Ok(hi)) = (w[3].parse::<i64>(), w[4].parse::<i64>()) else { return Err("usage: expect delta NAME FIELD MIN MAX".into()) };
                let s = engine::stats();
                let got = match w[2].as_str() {
                    "tmpls" => s.tmpls as i64 - m.tmpls as i64,
                    "compiles" => s.compiles as i64 - m.compiles as i64,
                    "probes" => s.probes as i64 - m.probes as i64,
                    "unused" => s.unused as i64 - m.unused as i64,
                    "heap" => s.heap as i64 - m.heap as i64,
                    "calls" => s.calls as i64 - m.calls as i64,
                    "roc" => (roc::live() - roc0) as i64,
                    f => return Err(format!("expect delta: no counter {f} (tmpls, compiles, probes, unused, heap, calls, roc)")),
                };
                eprintln!("[stats] delta {} {}: {got} (now {s:?}, live Roc allocations {})", w[1], w[2], roc::live());
                if got < lo || got > hi {
                    return Err(format!("{} since mark {}: {got}, expected {lo} to {hi}", w[2], w[1]));
                }
            }
            ("text", 3) => {
                let n = self.find(&w[1], nth)?;
                let got = b().text_content(n);
                if got != w[2] {
                    return Err(format!("text of {}: {got:?}, expected {:?}", w[1], w[2]));
                }
            }
            ("entry", 3) => {
                let n = self.find(&w[1], nth)?;
                let got = b().text_content(n);
                if !got.split(", ").any(|e| e == w[2]) {
                    return Err(format!("entry of {}: no {:?} in {got:?}", w[1], w[2]));
                }
            }
            ("texts", _) if w.len() >= 2 => {
                view::flush();
                let all = ui::all();
                let list = all.query_all(&w[1])?;
                let got: Vec<String> = list.iter().map(|&(k, n)| all.win(k).unwrap().text_content(n)).collect();
                if got != w[2..] {
                    return Err(format!("texts of {}: {got:?}, expected {:?}", w[1], &w[2..]));
                }
            }
            ("value", 3) => {
                let n = self.find(&w[1], nth)?;
                let got = crate::router::value_of(b().base(), n);
                if got != w[2] {
                    return Err(format!("value of {}: {got:?}, expected {:?}", w[1], w[2]));
                }
            }
            ("checked", 3) => {
                let n = self.find(&w[1], nth)?;
                let got = b().get(n).element_data().and_then(|e| e.checkbox_input_checked());
                if got.map(|g| g.to_string()).as_deref() != Some(w[2].as_str()) {
                    return Err(format!("checked of {}: {got:?}, expected {}", w[1], w[2]));
                }
            }
            // FM5: the element's AccessKit node, as an assistive technology reads it: `expect invalid
            // SEL true|false|grammar|spelling` is its invalid state (a missing state is `false`),
            // `expect described-by SEL ID` that the node of the element `#ID` describes it.
            // `expect numeric SEL VALUE MIN MAX`: the node's numeric value (`none` without
            // one), minimum and maximum, as a progress, a meter and a range have them.
            ("numeric", 5) => {
                let n = self.find(&w[1], nth)?;
                view::flush();
                let Some(v) = ui::win(cur()) else { return Err("no window".into()) };
                v.resolve();
                let Some(node) = crate::a11y::node_of(v, n) else { return Err(format!("{} is not in the accessibility tree", w[1])) };
                let got = [node.numeric_value(), node.min_numeric_value(), node.max_numeric_value()].map(|x| x.map_or_else(|| "none".to_string(), |x| x.to_string()));
                if got[..] != w[2..5] {
                    return Err(format!("numeric value, min and max of {}: {got:?}, expected {:?}", w[1], &w[2..5]));
                }
            }
            ("a11y-value", 4) => {
                let n = self.find(&w[1], nth)?;
                view::flush();
                let Some(v) = ui::win(cur()) else { return Err("no window".into()) };
                v.resolve();
                let Some(node) = crate::a11y::node_of(v, n) else { return Err(format!("{} is not in the accessibility tree", w[1])) };
                let got = (format!("{:?}", node.role()), node.value().unwrap_or_default());
                if got.0 != w[2] || got.1 != w[3] {
                    return Err(format!("role and value of {}: {got:?}, expected {:?}", w[1], (&w[2], &w[3])));
                }
            }
            ("a11y-lacks", 2) => {
                view::flush();
                let Some(v) = ui::win(cur()) else { return Err("no window".into()) };
                v.resolve();
                let has = |text: Option<&str>| text.is_some_and(|t| t.contains(w[1].as_str()));
                if let Some((id, node)) = crate::a11y::tree(v).nodes.iter().find(|(_, n)| has(n.value()) || has(n.label())) {
                    return Err(format!("accessibility node {} ({:?}) has {:?}", id.0, node.role(), w[1]));
                }
            }
            ("invalid", 3) | ("described-by", 3) => {
                let n = self.find(&w[1], nth)?;
                view::flush();
                let k = cur();
                let Some(v) = ui::win(k) else { return Err("no window".into()) };
                v.resolve();
                let Some(node) = crate::a11y::node_of(v, n) else { return Err(format!("{} is not in the accessibility tree", w[1])) };
                if w[0] == "invalid" {
                    let got = match node.invalid() {
                        None => "false",
                        Some(accesskit::Invalid::True) => "true",
                        Some(accesskit::Invalid::Grammar) => "grammar",
                        Some(accesskit::Invalid::Spelling) => "spelling",
                    };
                    if got != w[2] {
                        return Err(format!("invalid of {}: {got}, expected {}", w[1], w[2]));
                    }
                } else {
                    let target = ui::all().query_all(&format!("#{}", w[2])).map_err(|e| format!("{e}"))?.first().map(|(_, t)| t.as_u64());
                    if !target.is_some_and(|t| node.described_by().iter().any(|d| d.0 == t)) {
                        return Err(format!("{} is not described by #{}", w[1], w[2]));
                    }
                }
            }
            ("attr", 4) => {
                let n = self.find(&w[1], nth)?;
                let got = b().attr(n, &w[2]);
                if got.as_deref() != Some(w[3].as_str()) {
                    return Err(format!("attribute {} of {}: {got:?}, expected {:?}", w[2], w[1], w[3]));
                }
            }
            // Desktop work queue Q0: the namespace of an element (a part cloned into an
            // `svg` is SVG, into a `foreignObject` HTML again).
            ("ns", 3) => {
                let n = self.find(&w[1], nth)?;
                let got = b().get(n).element_data().map(|e| e.name.ns.clone());
                let want = match w[2].as_str() {
                    "html" => blitz_dom::ns!(html),
                    "svg" => blitz_dom::ns!(svg),
                    "math" => blitz_dom::ns!(mathml),
                    _ => return Err("usage: expect ns SEL html|svg|math".into()),
                };
                if got.as_ref() != Some(&want) {
                    return Err(format!("namespace of {}: {:?}, expected {} ({want})", w[1], got.map(|g| g.to_string()), w[2]));
                }
            }
            ("noattr", 3) => {
                let n = self.find(&w[1], nth)?;
                if let Some(v) = b().attr(n, &w[2]) {
                    return Err(format!("{} of {} is {v:?}, expected none", w[2], w[1]));
                }
            }
            ("count", 3) => {
                view::flush();
                let got = ui::all().query_all(&w[1]).map(|l| l.len()).unwrap_or(usize::MAX);
                if w[2].parse::<usize>().ok() != Some(got) {
                    return Err(format!("count of {}: {got}, expected {}", w[1], w[2]));
                }
            }
            ("focus", 2) => {
                let n = self.find(&w[1], nth)?;
                let f = focused();
                if f != Some(n) {
                    let what = f.map(|f| describe(b(), f)).unwrap_or_else(|| "nothing".into());
                    return Err(format!("the focus is on {what}, expected {}", w[1]));
                }
            }
            ("nofocus", 1) => {
                if let Some(f) = focused() {
                    return Err(format!("the focus is on {}, expected none", describe(b(), f)));
                }
            }
            ("hidden", 2) => {
                let n = self.find(&w[1], nth)?;
                let bv = b();
                bv.resolve();
                if let Some(r) = bv.doc.get_client_bounding_rect(n).filter(|r| r.width > 0.0 && r.height > 0.0) {
                    return Err(format!("{} has a box [{:.1},{:.1} {:.1}x{:.1}], expected none", w[1], r.x, r.y, r.width, r.height));
                }
            }
            ("visible", 2) => {
                let n = self.find(&w[1], nth)?;
                let before = self.failures;
                let _ = self.centre(&w[1], n);
                if self.failures != before {
                    self.failures = before;
                    return Err(format!("{} is not visible (see above)", w[1]));
                }
            }
            ("model", 2) => {
                let got = engine::inspect();
                if got != w[1] {
                    return Err(format!("model: {got:?}, expected {:?}", w[1]));
                }
            }
            ("model-has", 2) => {
                let got = engine::inspect();
                if !got.contains(w[1].as_str()) {
                    return Err(format!("model: {got:?} does not contain {:?}", w[1]));
                }
            }
            ("dom", 2) => {
                view::flush();
                let got = ui::all().canon();
                if got != w[1] {
                    return Err(format!("dom: {got:?}, expected {:?}", w[1]));
                }
            }
            ("law", 1) => {
                if let Some((got, want)) = view::law() {
                    return Err(format!("render law: the DOM is {got:?}, the static render is {want:?}"));
                }
            }
            // The live subscriptions (the web's `app.subs()`; tests/parity/media).
            ("subs", 2) => {
                view::flush();
                let got = view::v().dom.subs.len();
                if w[1].parse::<usize>().ok() != Some(got) {
                    return Err(format!("{got} subscription(s), expected {}", w[1]));
                }
            }
            // The engine's hole calls of the last update (`STAT_CALLS`; the web's
            // `app.stats.calls`; tests/parity/frame).
            ("calls", 2) => {
                view::flush();
                let got = engine::stats().last_calls;
                if w[1].parse::<u64>().ok() != Some(got) {
                    return Err(format!("{got} hole call(s) in the last update, expected {}", w[1]));
                }
            }
            // The `frame` fires since the start (A9; the web runner's `expect frames`).
            ("frames", 2) => {
                view::flush();
                let got = view::v().frame_fires;
                if w[1].parse::<u64>().ok() != Some(got) {
                    return Err(format!("{got} frame fire(s), expected {}", w[1]));
                }
            }
            // The built-in specs the host registered: one per spec text (8.5; the web's
            // `app.keyframes()`; tests/parity/builtin).
            ("keyframes", 2) => {
                view::flush();
                let got = ui::all().keyframes();
                if w[1].parse::<usize>().ok() != Some(got) {
                    return Err(format!("{got} built-in spec(s) registered, expected {}", w[1]));
                }
            }
            // RT11, spec flavor only: the leave questions the harness answered since the start.
            #[cfg(feature = "spec")]
            ("asked", 2) => {
                let got = ui::DIALOG_ASKED.load(std::sync::atomic::Ordering::Relaxed);
                if w[1].parse::<usize>().ok() != Some(got) {
                    return Err(format!("{got} leave question(s) asked, expected {}", w[1]));
                }
            }
            ("windows", 2) => {
                view::flush();
                let got = ui::all().open().len() - usize::from(self.main_gone);
                if w[1].parse::<usize>().ok() != Some(got) {
                    return Err(format!("{got} window(s) open, expected {}", w[1]));
                }
            }
            ("title", 3) => {
                let k = self.find_window(&w[1], nth)?;
                let got = ui::win(k).and_then(|v| v.shell.state().title);
                if got.as_deref() != Some(w[2].as_str()) {
                    return Err(format!("title of the window of {}: {got:?}, expected {:?}", w[1], w[2]));
                }
            }
            ("winsize", 4) => {
                let k = self.find_window(&w[1], nth)?;
                let got = ui::win(k).map(|v| v.logical_size()).unwrap_or_default();
                if (w[2].parse::<f64>().ok(), w[3].parse::<f64>().ok()) != (Some(got.0), Some(got.1)) {
                    return Err(format!("size of the window of {}: {}x{}, expected {}x{}", w[1], got.0, got.1, w[2], w[3]));
                }
            }
            ("title", 2) => {
                let got = ui::blitz().shell.state().title;
                if got.as_deref() != Some(w[1].as_str()) {
                    return Err(format!("title: {got:?}, expected {:?}", w[1]));
                }
            }
            ("ime", 2) => {
                let on = b().shell.state().ime_enabled;
                if (w[1] == "on") != on {
                    return Err(format!("IME enabled: {on}, expected {}", w[1]));
                }
            }
            ("ime-purpose", 2) => {
                let got = if b().shell.state().ime_password { "password" } else { "normal" };
                if got != w[1] {
                    return Err(format!("IME purpose: {got}, expected {}", w[1]));
                }
            }
            ("ime-area", 1) => match b().shell.state().ime_area {
                Some((_, _, w, h)) if w > 0.0 && h > 0.0 => {}
                other => return Err(format!("IME cursor area: {other:?}, expected a non-empty area")),
            },
            ("css", 4) => {
                let n = self.find(&w[1], nth)?;
                let bv = b();
                bv.resolve();
                let got = bv.doc.resolved_style_value(n, &w[2]);
                if got != w[3] && six_digits(&got) != six_digits(&w[3]) {
                    return Err(format!("{} of {}: {got:?}, expected {:?}", w[2], w[1], w[3]));
                }
            }
            ("animating", 2) if w[1] == "true" || w[1] == "false" => {
                self.resolve_all();
                // A mounted `frame` subscription needs frames too (A9).
                let got = ui::all().is_animating() || ui::frames_mounted();
                if got != (w[1] == "true") {
                    return Err(format!("animating: {got}, expected {}", w[1]));
                }
            }
            ("animations", 3) | ("animations", 4) => {
                let n = self.find(&w[1], nth)?;
                let (Ok(want), subtree) = (w[2].parse::<usize>(), w.get(3).map(String::as_str)) else { return Err("usage: expect animations SEL N [subtree]".into()) };
                if !matches!(subtree, None | Some("subtree")) {
                    return Err("usage: expect animations SEL N [subtree]".into());
                }
                let bv = b();
                bv.resolve();
                let list = bv.doc.get_animations(n, subtree.is_some());
                if list.len() != want {
                    let names: Vec<String> = list
                        .iter()
                        .map(|a| match &a.kind {
                            blitz_dom::AnimationKind::Transition { property_name } => format!("transition {property_name}{} {:?}", a.pseudo_element, a.state),
                            blitz_dom::AnimationKind::Animation { animation_name } => format!("animation {animation_name}{} {:?}", a.pseudo_element, a.state),
                        })
                        .collect();
                    return Err(format!("animations of {}: {} ({names:?}), expected {want}", w[1], list.len()));
                }
            }
            // `expect composing SEL true|false` (IM2; the spec host only): the field has an IME
            // preedit, which it paints, or none.
            #[cfg(feature = "spec")]
            ("composing", 3) => {
                let n = self.find(&w[1], nth)?;
                let Some(input) = b().get(n).element_data().and_then(|e| e.text_input_data()) else { return Err(format!("{} is not a text field", w[1])) };
                let got = input.editor.is_composing();
                if got.to_string() != w[2] {
                    return Err(format!("composing of {}: {got}, expected {} (text {:?})", w[1], w[2], input.editor.raw_text()));
                }
            }
            ("selection", 4) => {
                let n = self.find(&w[1], nth)?;
                let (Ok(a), Ok(z)) = (w[2].parse::<usize>(), w[3].parse::<usize>()) else { return Err("usage: expect selection SEL A B".into()) };
                let Some(input) = b().get(n).element_data().and_then(|e| e.text_input_data()) else { return Err(format!("{} is not a text field", w[1])) };
                let text = input.editor.raw_text();
                let r = input.editor.raw_selection().text_range();
                let chars = |i: usize| text[..i.min(text.len())].chars().count();
                let got = (chars(r.start), chars(r.end));
                if got != (a, z) {
                    return Err(format!("selection of {}: {} {}, expected {a} {z} (text {text:?})", w[1], got.0, got.1));
                }
            }
            ("rect", 6) => {
                let n = self.find(&w[1], nth)?;
                let want: Vec<f64> = w[2..].iter().filter_map(|v| v.parse::<f64>().ok()).collect();
                if want.len() != 4 {
                    return Err("usage: expect rect SEL X Y W H".into());
                }
                let bv = b();
                bv.resolve();
                let Some(r) = bv.doc.get_client_bounding_rect(n) else { return Err(format!("{} has no box", w[1])) };
                if !(near(r.x, want[0]) && near(r.y, want[1]) && near(r.width, want[2]) && near(r.height, want[3])) {
                    return Err(format!("rect of {}: {:.1} {:.1} {:.1} {:.1}, expected {} {} {} {}", w[1], r.x, r.y, r.width, r.height, w[2], w[3], w[4], w[5]));
                }
            }
            ("scroll", 4) => {
                let (Ok(x), Ok(y)) = (w[2].parse::<f64>(), w[3].parse::<f64>()) else { return Err("usage: expect scroll SEL|viewport X Y".into()) };
                let bv = b();
                bv.resolve();
                let (gx, gy) = if w[1] == "viewport" {
                    let s = bv.doc.viewport_scroll();
                    (s.x, s.y)
                } else {
                    let n = self.find(&w[1], nth)?;
                    let s = b().get(n).scroll_offset();
                    (s.x, s.y)
                };
                if !(near(gx, x) && near(gy, y)) {
                    return Err(format!("scroll of {}: {gx:.1} {gy:.1}, expected {x} {y}", w[1]));
                }
            }
            ("rects", 2) => {
                let got = crate::goldens::rects(b());
                let path = self.dir.join(&w[1]);
                let note = crate::goldens::check_text(&path, &got, self.bless)?;
                if !note.is_empty() {
                    eprintln!("[host] {note}");
                }
            }
            ("pixels", 2..=4) => {
                let tol = w.get(2).and_then(|v| v.parse::<u8>().ok()).unwrap_or(32);
                let permille = w.get(3).and_then(|v| v.parse::<u32>().ok()).unwrap_or(5);
                let (buf, pw, ph) = ui::paint_cpu(b());
                let path = self.dir.join(&w[1]);
                let note = crate::goldens::check_pixels(&path, &buf, pw, ph, tol, permille, self.bless)?;
                if !note.is_empty() {
                    eprintln!("[host] {note}");
                }
            }
            // Patch 0004 (placeholders): the pixels of the content box that are not its
            // background (the box's most common colour). An empty field without a painted
            // placeholder has none.
            ("ink", 3..=4) => {
                let n = self.find(&w[1], nth)?;
                let (Ok(lo), hi) = (w[2].parse::<u64>(), w.get(3).map(|v| v.parse::<u64>())) else { return Err("usage: expect ink SEL MIN [MAX]".into()) };
                let hi = match hi {
                    None => u64::MAX,
                    Some(Ok(h)) => h,
                    Some(Err(_)) => return Err("usage: expect ink SEL MIN [MAX]".into()),
                };
                let bv = b();
                bv.resolve();
                let r = bv.doc.get_client_bounding_rect(n).ok_or_else(|| format!("{} has no box", w[1]))?;
                let lay = bv.get(n).final_layout();
                let (l, t) = ((lay.border.left + lay.padding.left) as f64, (lay.border.top + lay.padding.top) as f64);
                let (rt, bt) = ((lay.border.right + lay.padding.right) as f64, (lay.border.bottom + lay.padding.bottom) as f64);
                let scale = bv.doc.viewport().scale() as f64;
                let (buf, pw, ph) = ui::paint_cpu(bv);
                let x0 = ((r.x + l) * scale).ceil().max(0.0) as u32;
                let y0 = ((r.y + t) * scale).ceil().max(0.0) as u32;
                let x1 = (((r.x + r.width - rt) * scale).floor().max(0.0) as u32).min(pw);
                let y1 = (((r.y + r.height - bt) * scale).floor().max(0.0) as u32).min(ph);
                if x1 <= x0 || y1 <= y0 {
                    return Err(format!("{} has an empty content box on screen", w[1]));
                }
                let px = |x: u32, y: u32| -> [u8; 4] {
                    let i = ((y * pw + x) * 4) as usize;
                    [buf[i], buf[i + 1], buf[i + 2], buf[i + 3]]
                };
                let mut counts: HashMap<[u8; 4], u64> = HashMap::new();
                for y in y0..y1 {
                    for x in x0..x1 {
                        *counts.entry(px(x, y)).or_default() += 1;
                    }
                }
                let bg = counts.iter().max_by_key(|(_, c)| **c).map(|(p, _)| *p).unwrap_or_default();
                let mut ink = 0u64;
                for y in y0..y1 {
                    for x in x0..x1 {
                        if px(x, y).iter().zip(bg.iter()).any(|(a, b)| a.abs_diff(*b) > 32) {
                            ink += 1;
                        }
                    }
                }
                eprintln!("[host] ink {}: {ink} of {} pixels (background {bg:?})", w[1], (x1 - x0) * (y1 - y0));
                if ink < lo || ink > hi {
                    return Err(format!("ink of {}: {ink} pixels differ from its background {bg:?}, expected {lo} to {}", w[1], if hi == u64::MAX { "any".into() } else { hi.to_string() }));
                }
            }
            // M4: a URL the asset provider refused (not embedded; never downloaded).
            ("refused", 2) => {
                view::flush();
                b().resolve();
                let got = crate::shell::refused_urls();
                if !got.contains(&w[1]) {
                    return Err(format!("{} was not refused (refused: {got:?})", w[1]));
                }
            }
            // The task layer's expectations (`running`, `conns`, `clipboard`; M4).
            _ => {
                let mut line = vec!["expect".to_string()];
                line.extend(w.iter().cloned());
                if !tasks::command(&line) {
                    return Err(format!("unknown expectation {:?}", w.join(" ")));
                }
                if let Some(m) = tasks::take_failure() {
                    return Err(m);
                }
            }
        }
        Ok(())
    }
}

/// The focused element; None when nothing has the focus (Blitz's
/// `get_focussed_node_id` falls back to the root element, as `document.activeElement`).
fn focused() -> Option<NodeId> {
    let bv = b();
    let root = bv.doc.try_root_element().map(|r| r.id);
    bv.doc.get_focussed_node_id().filter(|&f| Some(f) != root)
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

/// The app's flags under `--boink-ui`: the script's `args` line, then the command line's
/// other arguments (`args` without the program name) as in the window, so `--route=/x`
/// starts the app at /x. One flag a line, as `window::run` joins them.
fn app_flags(script: &str, args: &[String]) -> String {
    let mut flags: Vec<&str> = if script.is_empty() { Vec::new() } else { script.split('\n').collect() };
    let mut it = args.iter();
    while let Some(a) = it.next() {
        match a.as_str() {
            "--boink-ui" => {
                it.next();
            }
            "--boink-check" => {}
            _ => flags.push(a),
        }
    }
    flags.join("\n")
}

/// Run `path` on the linked app with a Blitz document and no window. `args`: the command
/// line without the program name (`app_flags`).
pub fn run(path: &str, check: bool, args: &[String]) -> i32 {
    crate::pointer::use_virtual_clock();
    let src = match std::fs::read_to_string(path) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("[host] cannot read the script {path}: {e}");
            return 2;
        }
    };
    let flags = src.lines().next().and_then(tokenize).filter(|t| t.w.len() == 2 && t.w[0] == "args").map(|t| t.w[1].clone()).unwrap_or_default();
    let flags = app_flags(&flags, args);
    #[cfg(feature = "spec")]
    let flags = crate::tape::flags().unwrap_or(flags);
    let mut stdout = std::io::stdout().lock();
    engine::init(check);
    // The virtual animation clock, at 0 (Q8): CSS transitions and animations move only
    // with `advance` and `wait`.
    crate::anim::use_virtual();
    ui::start_blitz(480, 640, 1.0, crate::fonts::Fonts::Bundled);
    engine::start(&flags);
    tasks::enable_real_with(crate::completion::Waker::headless());
    let dir = std::path::Path::new(path).parent().map(|p| p.to_path_buf()).unwrap_or_default();
    let bless = std::env::var_os("BOINK_BLESS").is_some_and(|v| v == "1");
    let mut r = Run {
        exit_heap: Some(0),
        marks: HashMap::new(),
        failures: 0,
        out: String::new(),
        log: Vec::new(),
        dir,
        bless,
        main_gone: false,
        updates0: 0,
        script: std::path::PathBuf::from(path),
        limits: None,
    };
    r.say("> start");
    r.settle();
    // Dev mode (dev.rs): the main window's size from the state file (after the first
    // ops, which name the main window's element), the watch thread.
    if let Some(line) = crate::dev::harness_restore() {
        r.say(&line);
    }
    crate::dev::watch(std::sync::Arc::new(|| {}));
    // Dev mode level 3: the "model not kept" notice of the start.
    if let Some(line) = crate::dev::harness_notice() {
        r.say(&line);
    }
    // `BOINK_UI_TRACE=FILE` (the sets test, tests/blitz/sets): after the start and after
    // each step, the canonical DOM and the hole and keys calls of the step.
    let mut trace = std::env::var_os("BOINK_UI_TRACE").and_then(|p| std::fs::File::create(p).ok());
    let mut calls0 = engine::stats().calls;
    if let Some(f) = trace.as_mut() {
        view::flush();
        let _ = writeln!(f, "> start\ndom {}\ncalls {calls0}", ui::all().canon());
    }
    let deadline = Instant::now() + Duration::from_secs(MAX_SECONDS);
    // Desktop work queue Q5: `BOINK_UI_TIMES=1` prints a `[time]` line per step on stderr.
    let times = std::env::var_os("BOINK_UI_TIMES").is_some_and(|v| v == "1");
    if times {
        // The render law renders the whole view after each step (a check of this
        // harness, and of a window only under --boink-check): not part of a frame's cost.
        view::v().law_on = false;
    }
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
        if t.w[0] != "allocs" {
            r.updates0 = engine::stats().updates;
        }
        let animating = t.w[0] == "expect" || ui::all().is_animating();
        let timed = times && !matches!(t.w[0].as_str(), "expect" | "mark" | "allocs" | "args");
        let before = timed.then(|| (Instant::now(), view::APPLY_NS.load(std::sync::atomic::Ordering::Relaxed), ui::ENGINE_NS.load(std::sync::atomic::Ordering::Relaxed), engine::stats().calls, view::v().applied));
        r.step(&t);
        if let Some(before) = before {
            step_times(line.trim(), before);
        }
        if !animating {
            r.finish_blitz_animations();
        }
        if let Some(f) = trace.as_mut() {
            view::flush();
            let calls = engine::stats().calls;
            let _ = writeln!(f, "> {}\ndom {}\ncalls {}", line.trim(), ui::all().canon(), calls - calls0);
            calls0 = calls;
        }
        let _ = stdout.write_all(std::mem::take(&mut r.out).as_bytes());
        let _ = stdout.flush();
        // Dev mode: SIGTERM writes the state and ends the script; the shutdown below runs
        // as at the end of the script (exit 0 unless a step failed).
        if crate::dev::take_term() {
            let why = if crate::dev::quit_seen() { "quit file" } else { "SIGTERM" };
            match crate::dev::save(&crate::dev::docs_geos()) {
                Ok(()) => r.say(&format!("> {why}: dev state written")),
                Err(e) => r.fail(&format!("{why}: cannot write the dev state: {e}")),
            }
            break;
        }
    }
    crate::dev::stop();
    let mut failures = r.failures;
    if !tasks::shutdown() {
        r.say("FAIL tasks left at exit");
        failures += 1;
    }
    let blocks = engine::live_blocks();
    engine::unmount();
    view::flush();
    let left = ui::all().canon();
    if !left.is_empty() {
        r.say(&format!("FAIL nodes left in <body> after unmount: {left:?}"));
        failures += 1;
    }
    let open = ui::all().open();
    if open.len() > 1 {
        r.say(&format!("FAIL windows open after unmount: {open:?}"));
        failures += 1;
    }
    view::v().blitz = None;
    engine::deinit();
    tasks::deinit();
    // `exit-heap MAX`: at most MAX bytes of the engine's counted heap are left after its
    // deinit (perf pass, E8).
    let heap = engine::stats().heap;
    if let Some(max) = r.exit_heap {
        if heap > max {
            r.say(&format!("FAIL engine heap after deinit: {heap} bytes, at most {max} expected"));
            failures += 1;
        }
    }
    let live = roc::live();
    let abandoned = engine::keep_abandoned();
    if abandoned > 0 {
        // D4c-1: a crashed keep call leaks what its dead frames held (as an abandoned task,
        // R14); the amount differs between builds, so it goes to stderr.
        eprintln!("[host] live {live} at exit, leaked by {abandoned} crashed keep call(s)");
        r.say(&format!("> exit: blocks {blocks}, live Roc allocations after deinit: the leak of {abandoned} crashed keep call(s) allowed"));
    } else {
        r.say(&format!("> exit: blocks {blocks}, live Roc allocations after deinit {live}"));
    }
    if live != 0 && abandoned == 0 {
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

/// `BOINK_UI_TIMES=1` (desktop work queue Q5): what a step cost, as a window frame would pay
/// it: the step (events, Roc and the engine, with the ops applied), then a resolve, a paint
/// into a recording scene and the AccessKit tree of the current window.
fn step_times(line: &str, (t0, apply0, engine0, calls0, ops0): (Instant, u64, u64, u64, usize)) {
    let step = t0.elapsed().as_secs_f64() * 1e3;
    let apply = (view::APPLY_NS.load(std::sync::atomic::Ordering::Relaxed) - apply0) as f64 / 1e6;
    let roc = (ui::ENGINE_NS.load(std::sync::atomic::Ordering::Relaxed) - engine0) as f64 / 1e6;
    let calls = engine::stats().calls - calls0;
    let ops = view::v().applied - ops0;
    let v = b();
    let t = Instant::now();
    v.resolve();
    let resolve = t.elapsed().as_secs_f64() * 1e3;
    let s = v.doc.resolve_stats();
    let (w, h) = v.doc.viewport().window_size;
    let scale = v.doc.viewport().scale_f64();
    let t = Instant::now();
    let mut scene = anyrender::recording::Scene::new();
    {
        let base: &mut blitz_dom::BaseDocument = &mut v.doc;
        blitz_paint::paint_scene(&mut scene, base, scale, w, h, 0, 0);
    }
    let paint = t.elapsed().as_secs_f64() * 1e3;
    // The nodes a window sends (Q5a: the changed ones; the whole tree at the first step),
    // and the whole tree it sent before Q5a.
    let t = Instant::now();
    let sent = crate::a11y::update_tree(v, false).map_or(0, |t| t.nodes.len());
    let a11y = t.elapsed().as_secs_f64() * 1e3;
    let t = Instant::now();
    let tree = crate::a11y::tree(v);
    let whole = t.elapsed().as_secs_f64() * 1e3;
    let nodes = v.doc.tree().len();
    eprintln!(
        "[time] {line} | step {step:.3} (roc+engine {roc:.3}, apply {apply:.3}, the harness and Blitz's event handling {:.3}; {ops} ops, {calls} hole calls) | resolve {resolve:.3} (styled {} constructed {} laid out {} rounded {}; phases {:?} us) | paint {paint:.3} | a11y {a11y:.3} ({sent} nodes sent; the whole tree {whole:.3}, {} nodes) | {nodes} DOM nodes",
        (step - apply - roc).max(0.0),
        s.styled,
        s.construct_visits,
        s.laid_out,
        s.rounded,
        s.phase_us,
        tree.nodes.len()
    );
}

/// `text` with each number written to 6 significant digits (`-14.999999` is `-15`), as browsers
/// serialize a computed value (step E2): Stylo keeps keyframe offsets and lengths as f32 and
/// writes the shortest f32 form, so a value between two sampled keyframes can differ from the
/// web's text in the 7th digit (`engines_glide`).
fn six_digits(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let b = text.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let starts = b[i].is_ascii_digit() || (b[i] == b'-' && b.get(i + 1).is_some_and(|c| c.is_ascii_digit() || *c == b'.')) || (b[i] == b'.' && b.get(i + 1).is_some_and(u8::is_ascii_digit));
        let after_word = i > 0 && (b[i - 1].is_ascii_alphabetic() || b[i - 1] == b'_');
        if starts && !after_word {
            let mut j = i + 1;
            while j < b.len() && (b[j].is_ascii_digit() || b[j] == b'.') {
                j += 1;
            }
            match text[i..j].parse::<f64>() {
                Ok(x) => {
                    let r: f64 = format!("{x:.5e}").parse().unwrap_or(x);
                    out.push_str(&format!("{}", if r == 0.0 { 0.0 } else { r }));
                }
                Err(_) => out.push_str(&text[i..j]),
            }
            i = j;
        } else {
            out.push(b[i] as char);
            i += 1;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::{app_flags, six_digits};

    #[test]
    fn six_significant_digits() {
        assert_eq!(six_digits("matrix(1, 0, 0, 1, 0, -14.999999)"), "matrix(1, 0, 0, 1, 0, -15)");
        assert_eq!(six_digits("matrix(1, 0, 0, 1, 0, 9.999999)"), six_digits("matrix(1, 0, 0, 1, 0, 10)"));
        assert_ne!(six_digits("matrix(1, 0, 0, 1, 0, 14.99)"), six_digits("matrix(1, 0, 0, 1, 0, 15)"));
        assert_eq!(six_digits("rgb(0, 0, 255) h1 12.5px"), "rgb(0, 0, 255) h1 12.5px");
    }

    /// `app --boink-check --boink-ui FILE --route=/x`: the app starts at /x, as in the window,
    /// with the script's own `args` first (the route needs `nav::route_of`'s line).
    #[test]
    fn the_route_reaches_the_app_under_boink_ui() {
        let args: Vec<String> = ["--boink-check", "--boink-ui", "f.txt", "--route=/x?q=1", "--other"].map(String::from).to_vec();
        assert_eq!(app_flags("", &args), "--route=/x?q=1\n--other");
        assert_eq!(app_flags("a b", &args), "a b\n--route=/x?q=1\n--other");
        assert_eq!(crate::nav::route_of(&app_flags("", &args)), "/x?q=1");
        assert_eq!(crate::nav::route_of(&app_flags("", &args[..3])), "/");
    }
}
